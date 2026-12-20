import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/config/local_ops.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/marker_sizes_sync.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/strategy/local_draft.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/open_seen.dart';
import 'package:icarus/strategy/strategy_page_source.dart';
import 'package:icarus_library/icarus_library.dart';

import '../library_rows/generated_strategies.dart';
import '../opens_now_support.dart';
import 'unit_harness.dart';

final class _SignedOut extends AuthProvider {
  @override
  AppAuthState build() => AppAuthState.fromSession(null);
}

const _id = 'strategy-set';

StrategyData _sample() {
  final generated = generatedStrategy(Optionals.set)..folderID = null;
  return generated.copyWith(
    pages: [
      generated.pages[0],
      generatedPage(
        id: 'page-two',
        sortIndex: 1,
        optionals: Optionals.set,
        isAttack: false,
        itemPrefix: 'page-two',
      ),
    ],
  );
}

LibraryStore get _store => const LocalLibrary().store!;

Map<String, String> _rows({bool draft = false}) =>
    storedText(_id, draft: draft);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late String spikeId;

  ProviderContainer fresh() => appProviderContainer = ProviderContainer(
        overrides: [authProvider.overrideWith(_SignedOut.new)],
      );

  setUp(() async {
    await openUnitHive();
    LocalOps.asked = true;
    container = fresh();
    await container
        .read(appPreferencesProvider.notifier)
        .setAutosaveEnabled(false);
  });
  tearDown(() async {
    LocalOps.asked = false;
    container.read(strategyProvider.notifier).cancelPendingSave();
    container.dispose();
    await closeUnitHive();
  });

  Future<void> settled(UnitHarness h) async {
    await h.settle();
    await container.read(storeOwnedProvider.notifier).turnsDone();
    await h.settle();
  }

  Future<UnitHarness> opened() async {
    final h = await openInEditor(container, _sample());
    expect(container.read(storeOwnedProvider)?.strategyId, _id);
    await settled(h);
    spikeId = container.read(utilityProvider).first.id;
    return h;
  }

  StrategyProvider strategies() => container.read(strategyProvider.notifier);
  StrategySaveState saveState() => container.read(strategySaveStateProvider);
  T read<T>(ProviderListenable<T> provider) => container.read(provider);

  Offset spikeAt() => container
      .read(utilityProvider)
      .firstWhere((utility) => utility.id == spikeId)
      .position;

  Future<Offset> moveSpike(
    UnitHarness h, [
    Offset by = const Offset(31, 17),
  ]) async {
    final utilities = container.read(utilityProvider);
    final spike = utilities.firstWhere(
      (utility) => utility.id == spikeId,
      orElse: () => utilities.first,
    );
    final to = spike.position + by;
    container.read(utilityProvider.notifier).updatePosition(to, spike.id);
    await settled(h);
    return to;
  }

  test(
      'with Autosave off the first edit makes a draft, the editor goes on '
      'from it, and the saved strategy stays as it was', () async {
    final h = await opened();
    final saved = _rows();
    expect(_store.hasDraft(_id), isFalse);
    expect(saveState().unsaved, isFalse);

    final to = await moveSpike(h);

    expect(_store.hasDraft(_id), isTrue);
    expect(_rows(), saved);
    expect(_rows(draft: true), isNot(saved));
    expect(spikeAt(), to);
    expect(saveState().unsaved, isTrue);
    expect(saveState().isDirty, isFalse);
  });

  test('Save writes the draft over the strategy and nothing is left unsaved',
      () async {
    final h = await opened();
    final saved = _rows();
    await moveSpike(h);

    await strategies().forceSaveNow(_id);
    await settled(h);

    expect(_rows(), isNot(saved));
    expect(_rows(), _rows(draft: true));
    expect(saveState().unsaved, isFalse);
    expect(
        await _store.draftStanding(_id),
        isA<Done<DraftStanding>>()
            .having((d) => d.value, 'value', DraftStanding.same));
  });

  test(
      "Don't save after edits on two pages, a page added and a page deleted "
      'leaves the strategy as last saved, and closing writes nothing more',
      () async {
    final h = await opened();
    final saved = _rows();
    await moveSpike(h);
    await strategies().setActivePage('page-two');
    await settled(h);
    await moveSpike(h, const Offset(5, 9));
    await strategies().addPage();
    await settled(h);
    await strategies().deletePage(_sample().pages.first.id);
    await settled(h);
    expect(_rows(), saved);

    final onScreen = container.read(utilityProvider).first;
    container.read(utilityProvider.notifier).updatePosition(
          onScreen.position + const Offset(2, 2),
          onScreen.id,
        );
    expect(
      await discardDraftOf(read, read(storeOwnedProvider), leaving: true),
      isTrue,
    );
    expect(
      await container
          .read(strategyPageSessionProvider.notifier)
          .flushCurrentPage(),
      isA<HeldOnCanvas>(),
    );
    await settled(h);

    expect(_store.hasDraft(_id), isFalse);
    expect(_rows(), saved);
    expect(saveState().draftAheadOfSaved, isFalse);
  });

  test(
      'after Save there is nothing to ask about on the way out, and the '
      'equal draft goes when the strategy closes', () async {
    final h = await opened();
    await moveSpike(h);
    expect(await holdsUnsavedDraft(_id), isTrue);
    await strategies().forceSaveNow(_id);
    await settled(h);
    expect(_store.hasDraft(_id), isTrue);
    expect(await holdsUnsavedDraft(_id), isFalse);

    expect(await draftDiffersNow(read, read(storeOwnedProvider)), isFalse);
    expect(
      strategies().closeStrategy(asked: strategies().askedByTheUserNow()),
      isA<Changed>(),
    );
    await h.settle();
    expect(_store.hasDraft(_id), isFalse);
  });

  Future<UnitHarness> reopenedAfterAKill() async {
    container.dispose();
    await reloadStoreLibrary();
    container = fresh();
    await container
        .read(appPreferencesProvider.notifier)
        .setAutosaveEnabled(false);
    final h = UnitHarness.of(container);
    expect(await strategies().loadFromHive(_id), isTrue);
    await settled(h);
    return h;
  }

  test(
      'after a kill the strategy opens as last saved with its unsaved '
      'changes found, and Recover goes on from them, still unsaved', () async {
    var h = await opened();
    final from = spikeAt();
    final to = await moveSpike(h);
    final saved = _rows();

    expect(await holdsUnsavedDraft(_id), isTrue);
    h = await reopenedAfterAKill();

    expect(read(draftFoundProvider), _id);
    expect(spikeAt(), from);
    expect(saveState().unsaved, isFalse);
    expect(await holdsUnsavedDraft(_id), isTrue);

    expect(await recoverFoundDraft(read), isTrue);
    await settled(h);

    expect(read(draftFoundProvider), isNull);
    expect(spikeAt(), to);
    expect(saveState().unsaved, isTrue);
    expect(_rows(), saved);
  });

  test('after a kill, Discard deletes the unsaved changes', () async {
    var h = await opened();
    final from = spikeAt();
    await moveSpike(h);
    final saved = _rows();

    h = await reopenedAfterAKill();
    expect(await discardFoundDraft(read), isTrue);
    await settled(h);

    expect(read(draftFoundProvider), isNull);
    expect(_store.hasDraft(_id), isFalse);
    expect(spikeAt(), from);
    expect(_rows(), saved);
    final to = await moveSpike(h);
    expect(spikeAt(), to);
    expect(_store.hasDraft(_id), isTrue);
  });

  test(
      'while the question is unanswered nothing is written, and leaving '
      'keeps the unsaved changes for next time', () async {
    var h = await opened();
    await moveSpike(h);
    final drafted = _rows(draft: true);

    h = await reopenedAfterAKill();
    final saved = _rows();
    final agent = container.read(agentProvider).first;
    container
        .read(agentProvider.notifier)
        .updatePosition(agent.position + const Offset(3, 3), agent.id);
    await settled(h);
    expect(_rows(draft: true), drafted);
    expect(_rows(), saved);

    expect(
      strategies().closeStrategy(asked: strategies().askedByTheUserNow()),
      isA<Changed>(),
    );
    await h.settle();
    expect(_rows(draft: true), drafted);
    expect(read(draftFoundProvider), isNull);

    expect(await strategies().loadFromHive(_id), isTrue);
    await settled(h);
    expect(read(draftFoundProvider), _id);
    expect(read(storeOwnedProvider)?.draft?.heldBack, isTrue);
  });

  test('with Autosave on, Recover saves what was found', () async {
    var h = await opened();
    final to = await moveSpike(h);
    final drafted = _rows(draft: true);

    h = await reopenedAfterAKill();
    await container
        .read(appPreferencesProvider.notifier)
        .setAutosaveEnabled(true);
    expect(await recoverFoundDraft(read), isTrue);
    await settled(h);

    expect(spikeAt(), to);
    expect(_store.hasDraft(_id), isFalse);
    expect(_rows(), drafted);
    expect(saveState().unsaved, isFalse);
  });

  test('turning Autosave on saves the draft and edits go to the strategy',
      () async {
    final h = await opened();
    await moveSpike(h);
    final drafted = _rows(draft: true);

    await container
        .read(appPreferencesProvider.notifier)
        .setAutosaveEnabled(true);
    await settled(h);
    await settled(h);

    expect(_store.hasDraft(_id), isFalse);
    expect(_rows(), drafted);
    expect(saveState().unsaved, isFalse);
    await moveSpike(h, const Offset(4, 4));
    expect(_store.hasDraft(_id), isFalse);
    expect(_rows(), isNot(drafted));
  });

  test('a draft equal to the strategy, found at open, goes without a question',
      () async {
    var h = await opened();
    await moveSpike(h);
    await strategies().forceSaveNow(_id);
    await settled(h);
    expect(_store.hasDraft(_id), isTrue);

    h = await reopenedAfterAKill();

    expect(read(draftFoundProvider), isNull);
    expect(_store.hasDraft(_id), isFalse);
  });

  test(
      'unsaved changes a build before this one left are saved by Recover, '
      'and the strategy is brought to this build', () async {
    var h = await opened();
    final from = spikeAt();
    final to = await moveSpike(h);
    expect(_store.hasDraft(_id), isTrue);
    final before = '${Settings.versionNumber - 1}';
    writeStoredText(_id, 'written', before);
    writeStoredText(_id, 'written', before, draft: true);

    h = await reopenedAfterAKill();
    expect(read(draftFoundProvider), _id);
    expect(spikeAt(), from);

    expect(await recoverFoundDraft(read), isTrue);
    await settled(h);

    expect(spikeAt(), to);
    expect(_store.hasDraft(_id), isFalse);
    expect(saveState().unsaved, isFalse);
    expect(
      switch (await _store.writtenOf([_id])) {
        Done(:final value) => value[_id],
        final other => fail('$other'),
      },
      isA<WrittenAt>()
          .having((at) => at.version, 'version', Settings.versionNumber),
    );
    final again = await moveSpike(h, const Offset(6, 6));
    expect(spikeAt(), again);
    expect(_store.hasDraft(_id), isTrue);
  });

  test(
      'what the editor has read about the stored pages is read again from '
      'the draft when it is recovered', () async {
    var h = await opened();
    final page = container.read(strategyPageSessionProvider).activePageId!;
    final before = container.read(strategySettingsProvider).agentSize;
    container.read(strategySettingsProvider.notifier).updateAgentSize(
          before + 7,
        );
    await settled(h);
    expect(_store.hasDraft(_id), isTrue);

    h = await reopenedAfterAKill();
    final watching = container.listen(storePageSizesProvider, (_, __) {});
    addTearDown(watching.close);
    await settled(h);
    expect(watching.read().valueOrNull?[page]?.agentSize, before);

    expect(await recoverFoundDraft(read), isTrue);
    await settled(h);
    await settled(h);

    expect(watching.read().valueOrNull?[page]?.agentSize, before + 7);
  });
}
