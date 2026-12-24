import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/strategy/store_save_facts.dart';
import 'package:icarus/strategy/store_sync_face.dart';
import 'package:icarus_library/icarus_library.dart';

void main() {
  test('each store answer and each fact around it has one face', () {
    final me = Account('me');
    StoreAheadOfServer stored(Tally tally) =>
        storeAheadOfServerOf(KeptInCloud(OwnedBy(me), tally), SignedInAs(me));
    Tally tally({
      Standing standing = Standing.good,
      Map<Underway, int> waiting = const {},
      Map<Attention, int> attention = const {},
      int setAside = 0,
    }) =>
        Tally(
          standing: standing,
          waiting: waiting,
          attention: attention,
          setAside: setAside,
        );

    final answers = <(String, StoreAheadOfServer, StoreAheadOfServer)>[
      ('nothing waits', stored(tally()), const StoreMatchesServer()),
      (
        'sending and awaiting a result',
        stored(
            tally(waiting: {Underway.unsent: 1, Underway.awaitingResult: 1})),
        const StoreSending(2),
      ),
      (
        'waiting for a read before sending',
        stored(tally(waiting: {Underway.awaitingResult: 2})),
        const StoreSending(2, how: SendingHow.awaitingRead),
      ),
      (
        'an answer lost',
        stored(tally(waiting: {Underway.answerUnknown: 1})),
        const StoreSending(1, how: SendingHow.answerUnknown),
      ),
      (
        'a teammate changed it first',
        stored(tally(attention: {
          Attention.changedUnseen: 1,
          Attention.rejectedByServer: 1,
          Attention.waitingOnRefused: 1,
        })),
        StoreNeedsUser(3, const {
          HeldFor.conflict: 1,
          HeldFor.unsentConflict: 1,
          HeldFor.waitingBehind: 1,
        }),
      ),
      (
        'needing the player with nothing counted',
        storeAheadOf(Outstanding(Face.needsYou, Tally.empty)),
        StoreNeedsUser(0, const {HeldFor.refused: 0}),
      ),
      (
        'only waiting behind a refusal',
        stored(tally(attention: {Attention.waitingOnRefused: 2})),
        StoreNeedsUser(2, const {HeldFor.waitingBehind: 2}),
      ),
      (
        'each attention reason',
        stored(tally(attention: {
          Attention.refusedAsPageDeleted: 1,
          Attention.heldPageDelete: 1,
          Attention.oversized: 1,
          Attention.failedOnServer: 1,
          Attention.retriesExhausted: 1,
          Attention.retiredFormat: 1,
          Attention.serverForgotAnswer: 1,
          Attention.writtenLongAgo: 1,
        })),
        StoreNeedsUser(8, const {
          HeldFor.pageDeleted: 1,
          HeldFor.pageDeleteWaits: 1,
          HeldFor.refused: 4,
          HeldFor.cannotTell: 2,
        }),
      ),
      (
        'edit access lost',
        stored(tally(
          standing: Standing.editAccessLost,
          waiting: {Underway.unsent: 1},
        )),
        StoreNeedsUser(1, const {HeldFor.accessLost: 1}),
      ),
      (
        'deleted on the server',
        stored(tally(
          standing: Standing.deletedOnServer,
          waiting: {Underway.unsent: 2},
        )),
        StoreNeedsUser(2, const {HeldFor.strategyDeleted: 2}),
      ),
      (
        'replaced, with edits set aside',
        stored(tally(setAside: 2)),
        StoreNeedsUser(2, const {HeldFor.replaced: 2}),
      ),
      (
        'upgrade required',
        stored(tally(
          standing: Standing.upgradeRequired,
          waiting: {Underway.unsent: 1},
        )),
        StoreNeedsUser(1, const {HeldFor.upgradeRequired: 1}),
      ),
      (
        'signed out',
        storeAheadOfServerOf(
          KeptInCloud(OwnedBy(me), tally(waiting: {Underway.unsent: 1})),
          const SignedOut(),
        ),
        StoreNeedsUser(1, const {HeldFor.signInAgain: 1}),
      ),
      (
        "another account's work",
        storeAheadOfServerOf(
          KeptInCloud(
              OwnedBy(Account('them')), tally(waiting: {Underway.unsent: 1})),
          SignedInAs(me),
        ),
        StoreNeedsUser(1, const {HeldFor.otherAccount: 1}),
      ),
      (
        'a read refused, with nothing unsent',
        stored(Tally(standing: Standing.good, readsRefused: 1)),
        StoreNeedsUser(0, const {HeldFor.resultRefused: 0}),
      ),
      (
        'a read refused, with a change unsent',
        stored(Tally(
          standing: Standing.good,
          waiting: const {Underway.unsent: 1},
          readsRefused: 1,
        )),
        StoreNeedsUser(1, const {HeldFor.resultRefused: 1}),
      ),
      (
        'a read refused beside unreadable work: the unreadable work leads',
        stored(Tally(standing: Standing.good, unreadable: 1, readsRefused: 1)),
        StoreNeedsUser(1, const {HeldFor.unreadable: 1}),
      ),
      (
        'not read yet',
        storeAheadOfServerOf(CloudUnverified(OwnedBy(me)), SignedInAs(me)),
        const StoreUnverified(),
      ),
    ];
    for (final (name, got, expected) in answers) {
      expect(got, expected, reason: name);
    }

    final conflict = StoreNeedsUser(2, const {HeldFor.conflict: 2});
    final faces = <(String, StoreSyncFacts, StoreSyncFace)>[
      (
        'nothing waits',
        const StoreSyncFacts(open: StoreMatchesServer()),
        const AllOnServer()
      ),
      (
        'a stopped store outranks everything',
        StoreSyncFacts(storeStopped: true, open: conflict, connected: false),
        const SavingStopped(),
      ),
      (
        'sending stopped outranks held work and being offline',
        StoreSyncFacts(sendingStopped: true, open: conflict, connected: false),
        const SendingStopped(),
      ),
      (
        'sending stopped waits while the canvas is ahead of the store',
        const StoreSyncFacts(sendingStopped: true, canvasAheadOfStore: true),
        const SendingWork(0),
      ),
      (
        'sending stopped waits while text is being typed',
        const StoreSyncFacts(sendingStopped: true, typing: true),
        const StillTyping(),
      ),
      (
        'sending stopped waits while a write here is unconfirmed',
        const StoreSyncFacts(sendingStopped: true, writeUnconfirmed: true),
        HeldForYou(const {HeldFor.notConfirmedHere: 0}),
      ),
      (
        'sending stopped waits while the store could not be read',
        const StoreSyncFacts(sendingStopped: true, pageBack: null),
        HeldForYou(const {HeldFor.unreadable: 0}),
      ),
      (
        'sending stopped waits while the queues here are not loaded',
        const StoreSyncFacts(sendingStopped: true, queuesLoaded: false),
        const CannotTellYet(),
      ),
      (
        'a stopped store outranks sending stopped',
        const StoreSyncFacts(storeStopped: true, sendingStopped: true),
        const SavingStopped(),
      ),
      (
        'sending',
        const StoreSyncFacts(open: StoreSending(2)),
        const SendingWork(2)
      ),
      (
        'offline',
        const StoreSyncFacts(open: StoreSending(2), connected: false),
        const WaitingOffline(2),
      ),
      (
        'offline, with pictures waiting to upload',
        const StoreSyncFacts(
          open: StoreSending(2),
          uploadsWaiting: 1,
          connected: false,
        ),
        const WaitingOffline(3),
      ),
      (
        'a session offline',
        const StoreSyncFacts(
            open: StoreSending(2), session: CloudSession.offline),
        const WaitingOffline(2),
      ),
      (
        "drawn from this computer's copy",
        const StoreSyncFacts(open: StoreMatchesServer(), showsCopy: true),
        const WaitingOffline(0),
      ),
      (
        'an answer lost',
        const StoreSyncFacts(
          open: StoreSending(1, how: SendingHow.answerUnknown),
        ),
        const AnswerUnknown(1),
      ),
      (
        'not read yet',
        const StoreSyncFacts(open: StoreUnverified()),
        const CannotTellYet()
      ),
      (
        'queues not read back',
        const StoreSyncFacts(open: StoreMatchesServer(), queuesLoaded: false),
        const CannotTellYet(),
      ),
      (
        'a session starting',
        const StoreSyncFacts(
            open: StoreMatchesServer(), session: CloudSession.starting),
        const CannotTellYet(),
      ),
      (
        'typing',
        const StoreSyncFacts(open: StoreSending(1), typing: true),
        const StillTyping(),
      ),
      (
        'a canvas ahead of the store',
        const StoreSyncFacts(
            open: StoreMatchesServer(), canvasAheadOfStore: true),
        const SendingWork(0),
      ),
      (
        'pictures uploading',
        const StoreSyncFacts(open: StoreSending(1), uploadsWaiting: 2),
        const SendingWork(3),
      ),
      (
        'another strategy sending',
        const StoreSyncFacts(
            open: StoreMatchesServer(), elsewhere: [StoreSending(4)]),
        const SendingWork(0),
      ),
      (
        'held with nothing unsent',
        StoreSyncFacts(open: StoreNeedsUser(0, const {HeldFor.unreadable: 0})),
        HeldForYou(const {HeldFor.unreadable: 0}),
      ),
      (
        'held work',
        StoreSyncFacts(open: conflict),
        HeldForYou(const {HeldFor.conflict: 2})
      ),
      (
        'held work outranks offline and typing',
        StoreSyncFacts(open: conflict, connected: false, typing: true),
        HeldForYou(const {HeldFor.conflict: 2}),
      ),
      (
        'access lost as a viewer',
        StoreSyncFacts(open: StoreNeedsUser(1, const {HeldFor.viewOnly: 1})),
        HeldForYou(const {HeldFor.viewOnly: 1}),
      ),
      (
        'access lost',
        StoreSyncFacts(open: StoreNeedsUser(1, const {HeldFor.accessLost: 1})),
        HeldForYou(const {HeldFor.accessLost: 1}),
      ),
      (
        'every reason at once, in order',
        StoreSyncFacts(
          writeUnconfirmed: true,
          workUnreadable: true,
          upgradeRequired: true,
          open: conflict,
          uploadsFailed: 1,
          elsewhere: [StoreNeedsUser(3, const {})],
        ),
        HeldForYou(const {
          HeldFor.notConfirmedHere: 0,
          HeldFor.unreadable: 0,
          HeldFor.upgradeRequired: 2,
          HeldFor.conflict: 2,
          HeldFor.picturesFailed: 1,
          HeldFor.elsewhere: 3,
        }),
      ),
      (
        'a session to sign in to again',
        const StoreSyncFacts(
            open: StoreSending(1), session: CloudSession.needsSignIn),
        HeldForYou(const {HeldFor.signInAgain: 1}),
      ),
      (
        'offline before a session to sign in to again',
        const StoreSyncFacts(
          open: StoreSending(1),
          session: CloudSession.needsSignIn,
          connected: false,
        ),
        const WaitingOffline(1),
      ),
    ];
    faces.add((
      'held by the store with nothing counted',
      StoreSyncFacts(
          open: storeAheadOf(Outstanding(Face.needsYou, Tally.empty))),
      HeldForYou(const {HeldFor.refused: 0}),
    ));
    faces.addAll([
      (
        'waiting for a read before sending',
        const StoreSyncFacts(
          open: StoreSending(2, how: SendingHow.awaitingRead),
        ),
        const AwaitingRead(2),
      ),
      (
        'waiting for a server that keeps answering from before',
        const StoreSyncFacts(
          open: StoreSending(2, how: SendingHow.awaitingRead),
          serverBehind: true,
        ),
        const ServerBehind(2),
      ),
      (
        'a canvas ahead of a store waiting for a read',
        const StoreSyncFacts(
          open: StoreSending(2, how: SendingHow.awaitingRead),
          canvasAheadOfStore: true,
        ),
        const SendingWork(2),
      ),
    ]);
    for (final (name, facts, expected) in faces) {
      expect(storeSyncFaceOf(facts), expected, reason: name);
    }
    expect(
      (storeSyncFaceOf(StoreSyncFacts(
        open:
            StoreNeedsUser(3, const {HeldFor.replaced: 1, HeldFor.conflict: 2}),
      )) as HeldForYou)
          .leading,
      HeldFor.replaced,
      reason: 'the first reason in HeldFor order leads',
    );
    expect(
      (storeSyncFaceOf(StoreSyncFacts(
        writeUnconfirmed: true,
        open: StoreNeedsUser(1, const {HeldFor.viewOnly: 1}),
      )) as HeldForYou)
          .leading,
      HeldFor.notConfirmedHere,
      reason: 'an unconfirmed write leads over view only, so the tooltip '
          'shows it and keeps the View only prefix',
    );
  });

  test('every held reason keeps its own action next to the others', () {
    for (final (held, actions) in [
      ({HeldFor.conflict: 1}, [HeldAction.discardMine]),
      ({HeldFor.unsentConflict: 1}, [HeldAction.dontSend]),
      (
        {HeldFor.conflict: 1, HeldFor.picturesFailed: 2},
        [HeldAction.discardMine, HeldAction.retryPictures],
      ),
      (
        {HeldFor.unsentConflict: 1, HeldFor.pageBack: 1},
        [HeldAction.dontSend, HeldAction.discardPageBack],
      ),
      (
        {HeldFor.pageBack: 1, HeldFor.picturesFailed: 1},
        [HeldAction.discardPageBack, HeldAction.retryPictures],
      ),
      ({HeldFor.accessLost: 1}, <HeldAction>[]),
    ]) {
      expect(heldActionsOf(held), actions, reason: '$held');
    }
  });

  test(
      'changes on a deleted page, with a store that cannot be read to tell '
      'whether the page came back, show as unreadable work, not as none come '
      'back', () {
    final open = StoreNeedsUser(2, const {HeldFor.pageDeleted: 2});
    expect(
      storeSyncFaceOf(StoreSyncFacts(open: open, pageBack: null)),
      HeldForYou(const {HeldFor.unreadable: 0, HeldFor.pageDeleted: 2}),
    );
    expect(
      storeSyncFaceOf(StoreSyncFacts(open: open, pageBack: 1)),
      HeldForYou(const {HeldFor.pageBack: 1, HeldFor.pageDeleted: 1}),
    );
  });
}
