// Flutter 3.44 crashes on X11 when a frame is late during a resize: the engine
// uploads the old frame's pixels at the new window size and reads past their
// end (https://github.com/flutter/flutter/issues/190059). It copies a frame
// with glReadPixels and uploads it with glTexImage2D, both through libepoxy's
// function pointers, so the wrappers here remember the size of the copy and
// pad the upload to the size asked for. Delete this file with the upgrade to
// Flutter 3.47, which has the fix.

#include "stale_frame_guard.h"

#include <epoxy/gl.h>

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <mutex>
#include <vector>

namespace {

// A libepoxy pointer starts at a stub. Called while the pointer still holds
// it, the stub puts the driver's function there; called through a wrapper, it
// would call the wrapper again. So the first call puts the stub back.
template <typename Function>
class DriverFunction {
 public:
  void wrap(Function& pointer, Function wrapper) {
    pointer_ = &pointer;
    wrapper_ = wrapper;
    driver_ = pointer;
    pointer = wrapper;
  }

  template <typename... Args>
  void operator()(Args... args) {
    bool called = false;
    std::call_once(resolved_, [&] {
      *pointer_ = driver_;
      driver_(args...);
      driver_ = *pointer_;
      *pointer_ = wrapper_;
      called = true;
    });
    if (!called) driver_(args...);
  }

 private:
  Function* pointer_;
  Function wrapper_;
  Function driver_;
  std::once_flag resolved_;
};

DriverFunction<decltype(epoxy_glReadPixels)> driver_read_pixels;
DriverFunction<decltype(epoxy_glTexImage2D)> driver_tex_image;

std::mutex copy_mutex;
const void* copy_pixels = nullptr;
GLsizei copy_width = 0;
GLsizei copy_height = 0;

void read_pixels(GLint x, GLint y, GLsizei width, GLsizei height,
                 GLenum format, GLenum type, void* pixels) {
  driver_read_pixels(x, y, width, height, format, type, pixels);
  if (format != GL_RGBA || type != GL_UNSIGNED_BYTE) return;
  std::lock_guard<std::mutex> lock(copy_mutex);
  copy_pixels = pixels;
  copy_width = width;
  copy_height = height;
}

void tex_image(GLenum target, GLint level, GLint internal_format,
               GLsizei width, GLsizei height, GLint border, GLenum format,
               GLenum type, const void* pixels) {
  std::vector<uint8_t> padded;
  if (pixels != nullptr && format == GL_RGBA && type == GL_UNSIGNED_BYTE) {
    std::lock_guard<std::mutex> lock(copy_mutex);
    if (pixels == copy_pixels &&
        (width != copy_width || height != copy_height)) {
      padded.resize(static_cast<size_t>(width) * height * 4);
      const size_t row = static_cast<size_t>(std::min(width, copy_width)) * 4;
      for (GLsizei y = 0; y < std::min(height, copy_height); y++) {
        memcpy(padded.data() + static_cast<size_t>(y) * width * 4,
               static_cast<const uint8_t*>(pixels) +
                   static_cast<size_t>(y) * copy_width * 4,
               row);
      }
      pixels = padded.data();
    }
  }
  driver_tex_image(target, level, internal_format, width, height, border,
                   format, type, pixels);
}

}  // namespace

void install_stale_frame_guard() {
  driver_read_pixels.wrap(epoxy_glReadPixels, read_pixels);
  driver_tex_image.wrap(epoxy_glTexImage2D, tex_image);
}
