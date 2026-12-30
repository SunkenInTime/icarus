part of 'drive.dart';

/// Where the picture [now] differs from the one of the same step at
/// [before]'s path, compared pixel by pixel: any difference counts. Answers its
/// box, or that there is none, or why the two can't be compared.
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
    int? left, top, right, bottom;
    for (var i = 0; i < a.length; i++) {
      if (a[i] == b[i]) continue;
      final (x, y) = (i % now.width, i ~/ now.width);
      if (aged.any((rect) => rect.contains(Offset(x + 0.5, y + 0.5)))) {
        hidden = true;
        continue;
      }
      left = math.min(left ?? x, x);
      right = math.max(right ?? x, x);
      top ??= y;
      bottom = y;
    }
    if (left == null) return {'box': null, 'onlyAges': hidden};
    return {
      'box': [left, top, right! - left + 1, bottom! - top! + 1],
    };
  } catch (error) {
    return {'problem': _lines('$error', 1, '')};
  } finally {
    was?.dispose();
  }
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
              for (final one in [age, was])
                (one[7] ?? double.infinity) as num,
            ].reduce(math.min).toDouble(),
            ((was[1]! as num) + (was[3]! as num)).toDouble(),
          ),
  ];
}
