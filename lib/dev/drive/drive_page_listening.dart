import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/live_watch.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';

String _words(LiveWatchState<String> listening) {
  final chip = listening.onChip ? 'shown' : 'not shown';
  return switch (listening) {
    NothingToWatch() => 'no page to listen to',
    WaitingForAnswer(:final key, :final failed) =>
      'waiting for page $key to answer, $failed failed before, $chip on the '
          'chip',
    Listening(:final key) => 'listening to page $key',
    AnswersWithAnError(:final key, :final failed) =>
      'page $key answers with an error, still live, $failed failed before, '
          '$chip on the chip',
    NotListening(:final key, :final because, :final failed) =>
      'not listening to page $key, ${because.name}, $failed failed, $chip on '
          'the chip',
  };
}

bool _is(LiveWatchState<String> listening, String state) => switch (state) {
      'waiting' => listening is WaitingForAnswer<String>,
      'listening' => listening is Listening<String>,
      'failing' => listening is AnswersWithAnError<String>,
      'notListening' => listening is NotListening<String>,
      _ => throw StateError(
          'expectPageListening takes waiting, listening, failing or '
          'notListening, not $state',
        ),
    };

Future<String> expectPageListening(
  ProviderContainer c,
  String state, {
  required bool? showsOnChip,
  required num seconds,
}) async {
  bool matches() {
    final now = c.read(shownPageListeningProvider);
    return _is(now, state) &&
        (showsOnChip == null || now.onChip == showsOnChip);
  }

  final until = DateTime.now().add(
    Duration(milliseconds: (seconds * 1000).round()),
  );
  while (!matches() && DateTime.now().isBefore(until)) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  final words = 'LISTENING ${_words(c.read(shownPageListeningProvider))}';
  if (!matches()) {
    throw StateError('$words; expected $state'
        '${showsOnChip == null ? '' : ', ${showsOnChip ? '' : 'not '}shown on the chip'}');
  }
  return words;
}
