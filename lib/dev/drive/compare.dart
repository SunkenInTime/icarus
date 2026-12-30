part of 'drive.dart';

/// Where the picture [now] differs from the one of the same step at
/// [before]'s path, compared pixel by pixel. Answers its box, or that there is
/// none, or why the two can't be compared.
///
/// How long ago something was changed, as in "2 min ago", depends on when a
/// picture is taken. A difference in nothing but that is no change.
Future<Map<String, Object?>> _changeSince(
  Map<String, dynamic> before,
  ui.Image now,
  List<List<Object?>> ages,
) async {
  ui.Image? was;
  try {
    final codec = await ui.instantiateImageCodec(
      await File(before['path'] as String).readAsBytes(),
    );
    was = (await codec.getNextFrame()).image;
    codec.dispose();
    if (was.width != now.width || was.height != now.height) {
      return {'was': '${was.width}x${was.height}'};
    }
    final (a, b) = (
      (await was.toByteData())!.buffer.asUint32List(),
      (await now.toByteData())!.buffer.asUint32List(),
    );
    final aged = _agedBetween(
        [for (final age in before['ages'] as List) (age as List).cast()], ages);
    var hidden = false;
    final (clear, faint) = (_Box(), _Box());
    for (var i = 0; i < a.length; i++) {
      if (a[i] == b[i]) continue;
      final (x, y) = (i % now.width, i ~/ now.width);
      if (aged.any((rect) => rect.contains(Offset(x + 0.5, y + 0.5)))) {
        hidden = true;
        continue;
      }
      (_oneStep(a[i], b[i]) ? faint : clear).add(x, y);
    }
    // Drawing the same thing twice can round a pixel the other way. A change of
    // one step that somebody made is in more of them.
    if (faint.count >= 20) clear.addAll(faint);
    if (clear.count == 0) return {'box': null, 'onlyAges': hidden};
    return {'box': clear.asList};
  } catch (error) {
    return {'problem': _lines('$error', 1, '')};
  } finally {
    was?.dispose();
  }
}

/// Whether two pixels differ by no more than one of 255 steps in any channel.
bool _oneStep(int one, int other) => [0, 8, 16, 24].every(
    (shift) => ((one >> shift & 0xff) - (other >> shift & 0xff)).abs() <= 1);

/// The pixels added to it, as the box around them.
final class _Box {
  var count = 0;
  var _left = 1 << 30, _top = 1 << 30, _right = -1, _bottom = -1;

  void add(int x, int y) {
    count++;
    _left = math.min(_left, x);
    _top = math.min(_top, y);
    _right = math.max(_right, x);
    _bottom = math.max(_bottom, y);
  }

  void addAll(_Box other) {
    count += other.count;
    _left = math.min(_left, other._left);
    _top = math.min(_top, other._top);
    _right = math.max(_right, other._right);
    _bottom = math.max(_bottom, other._bottom);
  }

  List<int> get asList => [_left, _top, _right - _left + 1, _bottom - _top + 1];
}

/// The places in both pictures where only the age itself is another: the words
/// differ, and not where they are or how they look. Each is what shows of it in
/// both.
List<Rect> _agedBetween(List<List<Object?>> before, List<List<Object?>> now) {
  bool near(Object? a, Object? b) => ((a! as num) - (b! as num)).abs() < 0.1;
  double right(List<Object?> age) =>
      ((age[0]! as num) + (age[2]! as num)).toDouble();
  return [
    for (final was in before)
      for (final age in now)
        if (near(age[1], was[1]) &&
            near(age[3], was[3]) &&
            age[5] == was[5] &&
            age[4] != was[4] &&
            (near(age[0], was[0]) || near(right(age), right(was))))
          // Around both, up to what covers either.
          Rect.fromLTRB(
            [
              math.min(age[0]! as num, was[0]! as num) - 2,
              for (final one in [age, was]) (one[6] ?? 0) as num,
            ].reduce(math.max).toDouble(),
            (was[1]! as num).toDouble(),
            [
              math.max(right(age), right(was)) + 2,
              for (final one in [age, was]) (one[7] ?? double.infinity) as num,
            ].reduce(math.min).toDouble(),
            ((was[1]! as num) + (was[3]! as num)).toDouble(),
          ),
  ];
}
