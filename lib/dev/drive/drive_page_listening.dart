import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';

String _words(ShownPageListening listening) => switch (listening) {
      NoShownPageToListenTo() => 'no page to listen to',
      WaitingForShownPage(
        :final pagePublicId,
        :final failedAttempts,
        :final showsOnChip,
      ) =>
        'waiting for page $pagePublicId to answer, $failedAttempts failed '
            'before, ${showsOnChip ? 'shown' : 'not shown'} on the chip',
      ListeningToShownPage(:final pagePublicId) =>
        'listening to page $pagePublicId',
      ShownPageAnswersWithAnError(
        :final pagePublicId,
        :final failedAttempts,
        :final showsOnChip,
      ) =>
        'page $pagePublicId answers with an error, still live, '
            '$failedAttempts failed before, '
            '${showsOnChip ? 'shown' : 'not shown'} on the chip',
      NotListeningToShownPage(
        :final pagePublicId,
        :final because,
        :final failedAttempts,
        :final showsOnChip,
      ) =>
        'not listening to page $pagePublicId, ${because.name}, '
            '$failedAttempts failed, '
            '${showsOnChip ? 'shown' : 'not shown'} on the chip',
    };

bool _is(ShownPageListening listening, String state) => switch (state) {
      'waiting' => listening is WaitingForShownPage,
      'listening' => listening is ListeningToShownPage,
      'failing' => listening is ShownPageAnswersWithAnError,
      'notListening' => listening is NotListeningToShownPage,
      _ => throw StateError(
          'expectPageListening takes waiting, listening, failing or '
          'notListening, '
          'not $state',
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
        (showsOnChip == null || now.showsOnChip == showsOnChip);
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
