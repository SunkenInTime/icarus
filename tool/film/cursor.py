"""Lays a mouse cursor over footage the driver filmed.

The driver films the app with no cursor and writes where the mouse was, and
which buttons it held, for every frame (clip.json beside clip.mp4). This draws
an arrow at those places, a little smaller while a button is down, with a ring
that spreads from each press. It is a preview of the footage as a viewer would
see it; the finished video draws its own cursor from the same file.

  python3 tool/film/cursor.py clip.mp4 clip.json out.mp4 [--height 1080]
"""
import json
import subprocess
import sys

from PIL import Image, ImageDraw, ImageFilter

# The arrow, in window points, with its tip at 0, 0.
ARROW = [(0, 0), (0, 17.5), (4.6, 13.4), (7.6, 20.4), (10.4, 19.2),
         (7.4, 12.4), (13.2, 12.4)]


def arrow(scale):
    """The arrow as an RGBA image, drawn large and shrunk so its edge is smooth."""
    over = 4
    pad = 6
    size = int((24 + pad * 2) * scale * over)
    points = [((x + pad) * scale * over, (y + pad) * scale * over) for x, y in ARROW]
    shadow = Image.new('RGBA', (size, size), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).polygon(
        [(x, y + 1.5 * scale * over) for x, y in points], fill=(0, 0, 0, 110))
    shadow = shadow.filter(ImageFilter.GaussianBlur(2.2 * scale * over))
    image = Image.new('RGBA', (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    draw.polygon(points, fill=(18, 18, 20, 255))
    draw.line(points + [points[0]], fill=(255, 255, 255, 255),
              width=int(1.5 * scale * over), joint='curve')
    image = Image.alpha_composite(shadow, image)
    return image.resize((size // over, size // over), Image.LANCZOS), pad * scale


def main():
    video, log, out = sys.argv[1:4]
    height = int(sys.argv[sys.argv.index('--height') + 1]) if '--height' in sys.argv else None
    data = json.load(open(log))
    fps = data['fps']
    width_in, height_in = data['video']
    scale_in = width_in / data['window'][0]
    if height is None:
        height = height_in
    width = round(width_in * height / height_in / 2) * 2
    scale = scale_in * height / height_in

    idle, pad = arrow(scale)
    held, held_pad = arrow(scale * 0.88)
    reader = subprocess.Popen(
        ['ffmpeg', '-loglevel', 'error', '-i', video, '-vf',
         f'scale={width}:{height}:flags=lanczos', '-f', 'rawvideo',
         '-pix_fmt', 'rgba', '-'], stdout=subprocess.PIPE)
    writer = subprocess.Popen(
        ['ffmpeg', '-y', '-loglevel', 'error', '-f', 'rawvideo', '-pix_fmt',
         'rgba', '-s', f'{width}x{height}', '-r', str(fps), '-i', '-',
         '-c:v', 'libx264', '-preset', 'slow', '-crf', '14', '-pix_fmt',
         'yuv420p', '-movflags', '+faststart', out], stdin=subprocess.PIPE)
    presses = []
    was_down = False
    for index, (x, y, buttons) in enumerate(data['mouse']):
        raw = reader.stdout.read(width * height * 4)
        if len(raw) < width * height * 4:
            break
        frame = Image.frombuffer('RGBA', (width, height), raw, 'raw', 'RGBA', 0, 1).copy()
        down = buttons != 0
        if down and not was_down:
            presses.append((index, x, y))
        was_down = down
        if x >= 0:
            # A ring spreads from where each press landed and fades in a
            # quarter of a second.
            ring = Image.new('RGBA', (width, height), (0, 0, 0, 0))
            draw = ImageDraw.Draw(ring)
            for at, px, py in presses:
                age = (index - at) / fps / 0.25
                if 0 <= age < 1:
                    eased = 1 - (1 - age) ** 3
                    radius = (6 + 16 * eased) * scale
                    alpha = int(170 * (1 - age))
                    draw.ellipse(
                        [px * scale - radius, py * scale - radius,
                         px * scale + radius, py * scale + radius],
                        outline=(255, 255, 255, alpha), width=max(1, int(1.6 * scale)))
            frame = Image.alpha_composite(frame, ring)
            image, offset = (held, held_pad) if down else (idle, pad)
            frame.alpha_composite(
                image, (int(round(x * scale - offset)), int(round(y * scale - offset))))
        writer.stdin.write(frame.tobytes())
    writer.stdin.close()
    writer.wait()
    reader.wait()


if __name__ == '__main__':
    main()
