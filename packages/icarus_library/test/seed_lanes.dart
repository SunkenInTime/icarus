import 'dart:io';
import 'dart:isolate';
import 'dart:math';

typedef SeedRuns =
    Future<Map<String, int>> Function(List<int> seeds, int steps);

/// Runs [seeds] on up to four cores and adds up what the runs counted.
///
/// [run] must be a top-level function that reports a problem with `fail`:
/// `expect` only works in the isolate the test itself runs in.
Future<Map<String, int>> runSeedsOnAllCores(
  List<int> seeds,
  int steps,
  SeedRuns run,
) async {
  final lanes = min(4, min(Platform.numberOfProcessors, max(1, seeds.length)));
  final counts = await Future.wait([
    for (var lane = 0; lane < lanes; lane++)
      _runLane(
        [for (var at = lane; at < seeds.length; at += lanes) seeds[at]],
        steps,
        run,
      ),
  ]);
  final total = <String, int>{};
  for (final lane in counts) {
    for (final MapEntry(:key, :value) in lane.entries) {
      total[key] = (total[key] ?? 0) + value;
    }
  }
  return total;
}

Future<Map<String, int>> _runLane(List<int> seeds, int steps, SeedRuns run) =>
    Isolate.run(() => run(seeds, steps));
