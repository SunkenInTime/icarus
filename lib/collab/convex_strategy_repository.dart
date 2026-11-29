import 'dart:async';
import 'dart:math' show min;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/cloud_payload_upgrade.dart';
import 'package:icarus/collab/cloud_media_models.dart';
import 'package:icarus/collab/cloud_sync_error_message.dart';
import 'package:icarus/collab/cloud_library_models.dart';
import 'package:icarus/collab/cloud_results.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/copied_version.dart';
import 'package:icarus/collab/convex_client.dart';
import 'package:icarus/collab/generated/generated.dart';
import 'package:icarus/collab/page_slices.dart';
import 'package:icarus/collab/presence/presence_models.dart';
import 'package:icarus/collab/transport/convex_transport.dart';
import 'package:icarus/collab/transport/convex_transport_adapter.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/domain/folder.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/strategy/strategy_models.dart';

final convexStrategyRepositoryProvider = Provider<ConvexStrategyRepository>(
  (ref) => ConvexStrategyRepository.fromClient(ConvexClient.instance),
);

abstract interface class ResultTap {
  Object? heard();

  void pageArrived(
    String strategyId,
    RemotePageSnapshot page,
    Object? heard, {
    required bool throughShareLink,
  });

  void tapFailed(Object error);
}

class ConvexStrategyRepository {
  ConvexStrategyRepository(this._api) : _stamped = null;

  ConvexStrategyRepository.stamped(StampedConvexTransport transport)
      : _api = IcarusConvexApi(transport),
        _stamped = transport;

  final StampedConvexTransport? _stamped;

  StampedConvexTransport get _stampedTransport =>
      _stamped ??
      (throw StateError('this repository was not built with stamped calls'));

  ResultTap? tap;

  void _tell(String strategyId, RemotePageSnapshot page, String? shareToken) {
    final tap = this.tap;
    if (tap == null) return;
    final Object? heard;
    try {
      heard = tap.heard();
    } catch (error) {
      _tapFailed(tap, error);
      return;
    }
    Timer.run(() {
      try {
        tap.pageArrived(
          strategyId,
          page,
          heard,
          throughShareLink: shareToken != null,
        );
      } catch (error) {
        _tapFailed(tap, error);
      }
    });
  }

  void _tapFailed(ResultTap tap, Object error) {
    try {
      tap.tapFailed(error);
    } catch (_) {}
  }

  factory ConvexStrategyRepository.fromClient(ConvexClient client) =>
      ConvexStrategyRepository(
        IcarusConvexApi(PlatformConvexTransport(client)),
      );

  final IcarusConvexApi _api;

  static final _elementFieldLevel = ConvexOptional.present(
    currentElementFieldLevel.toDouble(),
  );

  // This client restores deleted pages, so it sends such a delete again.
  static const _checksTrashedPageDeletes = ConvexOptional.present(true);

  // This client keeps an image's picture id (PlacedImage.assetId).
  static const _acceptsPictureIds = ConvexOptional.present(true);

  // This client moves its waiting work onto the revision a resent op
  // made (StrategyOpQueueNotifier._ownRevision).
  static const _includesWasApplied = ConvexOptional.present(true);

  /// Permission to join [strategyPublicId]'s presence room, or null when this
  /// deployment has no presence service.
  Future<RoomPass?> issueRoomPass(String strategyPublicId) async {
    final result = await _api.presence.issueRoomPass(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      strategyPublicId: strategyPublicId,
    );
    if (result == null) return null;
    return RoomPass(
      url: Uri.parse(result.url),
      pass: result.pass,
      expiresAt: _dateTime(result.expiresAt),
    );
  }

  /// Whether the server accepts this build's cloud protocol: false while it
  /// refuses it. Throws when it cannot tell, offline or from a deployment
  /// that predates the question.
  Future<bool> serverAcceptsCloudProtocol() async {
    try {
      await _api.health
          .ping(
            clientProtocolVersion: ConvexOptional.present(
              currentCloudProtocolVersion.toDouble(),
            ),
          )
          .fetch();
      return true;
    } catch (error) {
      if (isClientUpgradeRequiredError(error)) return false;
      rethrow;
    }
  }

  Future<void> ensureCurrentUser() async {
    await _api.users.ensureCurrentUser(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
    );
  }

  Stream<List<CloudFolderEntry>> watchAllFolders() {
    return _api.folders
        .listTree(
          scope: const ConvexOptional.present(FoldersListTreeArgsScope.all),
        )
        .watch()
        .map(
          (folders) => folders.map(_folderEntry).toList(growable: false),
        );
  }

  Stream<List<CloudStrategyEntry>> watchStrategiesForFolder(
    String? folderPublicId, {
    String scope = 'owned',
  }) {
    return _api.strategies
        .listForFolder(
          folderPublicId: _optional(folderPublicId),
          scope: ConvexOptional.present(_folderScope(scope)),
          includeAgentTypes: const ConvexOptional.present(true),
        )
        .watch()
        .map(_listedStrategyEntries);
  }

  Future<List<CloudFolderEntry>> fetchFolders({String scope = 'owned'}) async {
    final folders = await _api.folders
        .listTree(scope: ConvexOptional.present(_folderScope(scope)))
        .fetch();
    return folders.map(_folderEntry).toList(growable: false);
  }

  /// Where every folder and strategy of the caller's own library sits, read
  /// by the server in one transaction. Null is the top level.
  Future<CloudLibraryInventory> fetchInventory() async {
    final inventory = await _api.strategies.listInventory().fetch();
    return (
      folders: {
        for (final folder in inventory.folders)
          folder.publicId: folder.parentFolderPublicId,
      },
      strategies: {
        for (final strategy in inventory.strategies)
          strategy.publicId: strategy.folderPublicId,
      },
    );
  }

  /// The strategies in one folder (null is the top level), read once.
  Future<List<CloudStrategyEntry>> fetchStrategiesForFolder(
    String? folderPublicId, {
    String scope = 'owned',
  }) async {
    final strategies = await _api.strategies
        .listForFolder(
          folderPublicId: _optional(folderPublicId),
          scope: ConvexOptional.present(_folderScope(scope)),
          includeAgentTypes: const ConvexOptional.present(true),
        )
        .fetch();
    return strategies.map(_strategyEntry).toList(growable: false);
  }

  /// The strategies shared with the signed-in user directly, read once.
  Future<List<CloudStrategyEntry>> fetchSharedStrategies() async {
    final strategies = await _api.strategies
        .listSharedWithMe(includeAgentTypes: const ConvexOptional.present(true))
        .fetch();
    return strategies.map(_strategyEntry).toList(growable: false);
  }

  Stream<List<CloudStrategyEntry>> watchSharedStrategies() {
    return _api.strategies
        .listSharedWithMe(includeAgentTypes: const ConvexOptional.present(true))
        .watch()
        .map(_listedStrategyEntries);
  }

  /// [shareToken] is a share link the reader holds but has not redeemed
  /// (see [resolveSharedStrategy]); with it, a signed-out reader can view.
  Future<RemoteStrategyShell> fetchShell(
    String strategyPublicId, {
    String? shareToken,
  }) async {
    return _strategyShell(
      await _api.strategy
          .getShell(
            clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
            strategyPublicId: strategyPublicId,
            shareToken: _optional(shareToken),
          )
          .fetch(),
    );
  }

  /// Whether the server no longer has [strategyPublicId]: its shell query
  /// fails with NOT_FOUND, which getShell raises only for a missing strategy
  /// (deletion removes the row). Any other failure (offline, auth) is
  /// rethrown, so "could not tell" is never read as "deleted".
  Future<bool> strategyIsDeleted(String strategyPublicId) async {
    try {
      await fetchShell(strategyPublicId);
      return false;
    } catch (error) {
      if (isTypedConvexNotFoundError(error)) return true;
      rethrow;
    }
  }

  Stream<RemoteStrategyShell> watchShell(
    String strategyPublicId, {
    String? shareToken,
  }) =>
      _shellQuery(strategyPublicId, shareToken).watch().map(_strategyShell);

  Future<RemoteStrategyShell> fetchShellOfPageList(
    String strategyPublicId, {
    String? shareToken,
    String? accountSubject,
  }) async =>
      _strategyShell(
        shellResultOfPageList(
          await _api.strategy
              .getPageList(
                clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
                strategyPublicId: strategyPublicId,
                shareToken: _optional(shareToken),
                accountSubject: _optional(accountSubject),
                includeTrashed: const ConvexOptional.present(true),
              )
              .fetch(),
        ),
      );

  Stream<Stamped<ShellAndPageList>> watchPageListStamped(
    String strategyPublicId, {
    String? shareToken,
    String? accountSubject,
  }) =>
      _api.strategy
          .getPageList(
            clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
            strategyPublicId: strategyPublicId,
            shareToken: _optional(shareToken),
            accountSubject: _optional(accountSubject),
            includeTrashed: const ConvexOptional.present(true),
          )
          .stampedOn(_stampedTransport)
          .watch()
          .map((stamped) => _mapStamped(stamped, _shellAndPageList));

  ShellAndPageList _shellAndPageList(StrategyGetPageListResult result) => (
        shell: _strategyShell(shellResultOfPageList(result)),
        list: _pageList(result),
      );

  ConvexQuery<StrategyGetShellResult> _shellQuery(
    String strategyPublicId,
    String? shareToken,
  ) =>
      _api.strategy.getShell(
        clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
        strategyPublicId: strategyPublicId,
        shareToken: _optional(shareToken),
      );

  Stream<RemotePageList> watchPageList(
    String strategyPublicId, {
    required String accountSubject,
  }) {
    return _api.strategy
        .getPageList(
          clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
          strategyPublicId: strategyPublicId,
          accountSubject: ConvexOptional.present(accountSubject),
        )
        .watch()
        .map(
          (result) => RemotePageList(
            header: _strategyHeader(result.header),
            pages: result.pages.map(_fullPage).toList(growable: false),
          ),
        );
  }

  ConvexQuery<StrategyGetPageListResult> _pageListQuery(
    String strategyPublicId,
    String accountSubject, {
    bool withTrash = false,
  }) =>
      _api.strategy.getPageList(
        clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
        strategyPublicId: strategyPublicId,
        accountSubject: ConvexOptional.present(accountSubject),
        includeTrashed: withTrash
            ? const ConvexOptional.present(true)
            : const ConvexOptional.absent(),
      );

  RemotePageList _pageList(StrategyGetPageListResult result) => RemotePageList(
        header: _strategyHeader(result.header),
        pages: result.pages.map(_fullPage).toList(growable: false),
        trashedPages: result.trashedPages.isPresent
            ? [for (final page in result.trashedPages.value) _trashedPage(page)]
            : null,
      );

  RemoteTrashedPage _trashedPage(
    StrategyGetPageListResultTrashedPagesItem page,
  ) =>
      RemoteTrashedPage(
        publicId: page.publicId,
        strategyPublicId: page.strategyPublicId,
        name: page.name,
        isAutoNamed: page.isAutoNamed.isPresent ? page.isAutoNamed.value : null,
        sortIndex: page.sortIndex,
        isAttack: page.isAttack,
        revision: page.revision,
        createdAt: page.createdAt,
        deletedAt: page.deletedAt,
        deletedBy: page.deletedBy.toDart(),
        restorableUntil: page.restorableUntil,
      );

  ConvexQuery<PageGetSnapshotResult> _pageQuery(
    String strategyPublicId,
    String pagePublicId,
    String accountSubject,
  ) =>
      _api.page.getSnapshot(
        clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
        strategyPublicId: strategyPublicId,
        pagePublicId: pagePublicId,
        accountSubject: ConvexOptional.present(accountSubject),
        acceptsPictureIds: const ConvexOptional.present(true),
        elementFieldLevel: _elementFieldLevel,
      );

  Future<RemotePageList> readPageListAs(
    String strategyPublicId, {
    required String accountSubject,
  }) async =>
      _pageList(
        await _pageListQuery(strategyPublicId, accountSubject).fetch(),
      );

  Future<RemotePageSnapshot> readPageAs({
    required String strategyPublicId,
    required String pagePublicId,
    required String accountSubject,
  }) async =>
      _pageSnapshot(
        await _pageQuery(strategyPublicId, pagePublicId, accountSubject)
            .fetch(),
      );

  Future<Stamped<RemotePageList>> readPageListStamped(
    String strategyPublicId, {
    required String accountSubject,
  }) async =>
      _mapStamped(
        await _pageListQuery(strategyPublicId, accountSubject, withTrash: true)
            .stampedOn(_stampedTransport)
            .fetch(),
        _pageList,
      );

  Future<Stamped<RemotePageSnapshot>> readPageStamped({
    required String strategyPublicId,
    required String pagePublicId,
    required String accountSubject,
  }) async =>
      _mapStamped(
        await _pageQuery(strategyPublicId, pagePublicId, accountSubject)
            .stampedOn(_stampedTransport)
            .fetch(),
        _pageSnapshot,
      );

  /// The pages watched in slices right now (see [watchPageSnapshot]), by
  /// [_pageKey]: the page the watch last handed on from its slices, or none
  /// while they fail, and how many watch it.
  final _slicedPages = <String, (RemotePageSnapshot?, int)>{};

  String _pageKey(
          String strategyPublicId, String pagePublicId, String? token) =>
      '$strategyPublicId|$pagePublicId|${token ?? ''}';

  /// [pagePublicId], read once. A page watched in slices answers with the
  /// page its watch last handed on, as the web client answers a read of any
  /// query it watches from the live answer: the read costs nothing, where
  /// reading it through every slice would cost a call each. It is that very
  /// answer, so a reader that noted the connection it came on (see
  /// RemoteEditorSnapshotNotifier.answeredOnCurrentConnection) still knows
  /// when it came from before a reconnect.
  Future<RemotePageSnapshot> fetchPageSnapshot({
    required String strategyPublicId,
    required String pagePublicId,
    String? shareToken,
  }) =>
      fetchPageSnapshotAs(
        strategyPublicId: strategyPublicId,
        pagePublicId: pagePublicId,
        shareToken: shareToken,
        accountSubject: null,
      );

  Future<RemotePageSnapshot> fetchPageSnapshotAs({
    required String strategyPublicId,
    required String pagePublicId,
    required String? shareToken,
    required String? accountSubject,
  }) async {
    final (live, _) =
        _slicedPages[_pageKey(strategyPublicId, pagePublicId, shareToken)] ??
            (null, 0);
    if (live != null) return live;
    final page = _pageSnapshot(
      await _wholePage(
        strategyPublicId,
        pagePublicId,
        shareToken,
        accountSubject,
      ).fetch(),
    );
    _tell(strategyPublicId, page, shareToken);
    return page;
  }

  ConvexQuery<PageGetSnapshotResult> _wholePage(
    String strategyPublicId,
    String pagePublicId,
    String? shareToken,
    String? accountSubject,
  ) =>
      _api.page.getSnapshot(
        clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
        strategyPublicId: strategyPublicId,
        pagePublicId: pagePublicId,
        shareToken: _optional(shareToken),
        accountSubject: _optional(accountSubject),
        // This client keeps an image's picture id (PlacedImage.assetId).
        acceptsPictureIds: const ConvexOptional.present(true),
        elementFieldLevel: _elementFieldLevel,
      );

  (
    ConvexQuery<PageGetFrameResult>,
    List<ConvexQuery<PageGetElementSliceResult>>,
  ) _pageParts(
    String strategyPublicId,
    String pagePublicId,
    String? shareToken,
    String? accountSubject,
    List<String> starts,
  ) {
    final protocol = currentCloudProtocolVersion.toDouble();
    final token = _optional(shareToken);
    final subject = _optional(accountSubject);
    return (
      _api.page.getFrame(
        clientProtocolVersion: protocol,
        strategyPublicId: strategyPublicId,
        pagePublicId: pagePublicId,
        shareToken: token,
        accountSubject: subject,
      ),
      [
        for (final (index, start) in starts.indexed)
          _api.page.getElementSlice(
            clientProtocolVersion: protocol,
            strategyPublicId: strategyPublicId,
            pagePublicId: pagePublicId,
            shareToken: token,
            accountSubject: subject,
            fromPublicId: start,
            toPublicId: index + 1 < starts.length
                ? ConvexOptional.present(starts[index + 1])
                : const ConvexOptional.absent(),
            elementFieldLevel: _elementFieldLevel,
          ),
      ],
    );
  }

  /// The whole page, live. Watched whole at first, as reading it once just
  /// before costs nothing more; once it changes while watched (someone is
  /// editing it), watched in slices instead (see page_slices.dart), so each
  /// further edit re-reads one slice rather than the whole page. A page too
  /// small for more than one slice stays whole.
  Stream<RemotePageSnapshot> watchPageSnapshot({
    required String strategyPublicId,
    required String pagePublicId,
    String? shareToken,
  }) =>
      _watchPage(
        strategyPublicId,
        pagePublicId,
        shareToken,
        null,
        whole: (query) => query.watch().map(_unstamped),
        parts: (queries) =>
            assembledPages(ConvexQuery.watchTogether(queries)).map(_unstamped),
      ).map((seen) => seen.value);

  Stream<Stamped<RemotePageSnapshot>> watchPageSnapshotStamped({
    required String strategyPublicId,
    required String pagePublicId,
    String? shareToken,
    String? accountSubject,
  }) {
    final transport = _stampedTransport;
    return _stampedFrom(
      _watchPage(
        strategyPublicId,
        pagePublicId,
        shareToken,
        accountSubject,
        whole: (query) => _seenEach(query.stampedOn(transport).watch()),
        parts: (queries) => _seenEach(
          StampedConvexQuery.watchTogether(transport, queries),
        ).map(
          (seen) => (
            value: assemblePage(
              seen.value.first! as PageGetFrameResult,
              seen.value.skip(1).cast<PageGetElementSliceResult>().toList(),
            ),
            stamp: seen.stamp,
          ),
        ),
      ),
    );
  }

  Stream<_Seen<RemotePageSnapshot, S>> _watchPage<S>(
    String strategyPublicId,
    String pagePublicId,
    String? shareToken,
    String? accountSubject, {
    required Stream<_Seen<PageGetSnapshotResult, S>> Function(
      ConvexQuery<PageGetSnapshotResult>,
    ) whole,
    required Stream<_Seen<PageGetSnapshotResult, S>> Function(
      List<ConvexQuery<Object?>>,
    ) parts,
  }) {
    final key = _pageKey(strategyPublicId, pagePublicId, shareToken);
    late final StreamController<_Seen<RemotePageSnapshot, S>> controller;
    StreamSubscription<_Seen<PageGetSnapshotResult, S>>? watchedWhole;
    StreamSubscription<_Seen<PageGetSnapshotResult, S>>? sliced;
    var slicing = false;
    var registered = false;
    String? firstVersion;
    _Seen<PageGetSnapshotResult, S>? lastWhole;

    void deliver(RemotePageSnapshot page, S stamp) {
      controller.add((value: page, stamp: stamp));
      _tell(strategyPublicId, page, shareToken);
    }

    /// Until the slices first answer, the whole page is still watched: when
    /// they fail first, it carries the page again from its latest answer,
    /// and the slices are tried again once the page changes after that.
    void giveUpSlices() {
      final stopping = sliced;
      sliced = null;
      slicing = false;
      if (stopping != null) unawaited(stopping.cancel());
      if (lastWhole case (:final value, :final stamp)) {
        firstVersion = _pageVersion(value);
        deliver(_pageSnapshot(value), stamp);
      }
    }

    void watchSlices(PageGetSnapshotResult page) {
      final starts = pageSliceStarts(page.elements.length);
      if (starts.length == 1) return;
      // From here only the slices carry the page. They were asked for after
      // the whole page's last answer arrived, so their first answer is at
      // least as new; a later answer of the whole page could arrive after
      // it, and the page shown would go back.
      slicing = true;
      final (frame, slices) = _pageParts(
        strategyPublicId,
        pagePublicId,
        shareToken,
        accountSubject,
        starts,
      );
      sliced = parts([frame, ...slices]).listen(
        (assembled) {
          final page = _pageSnapshot(assembled.value);
          final (_, watchers) = _slicedPages[key] ?? (null, 0);
          if (watchedWhole case final stopping?) {
            watchedWhole = null;
            unawaited(stopping.cancel());
            _slicedPages[key] = (page, watchers + 1);
            registered = true;
          } else {
            _slicedPages[key] = (page, watchers);
          }
          deliver(page, assembled.stamp);
        },
        onError: (Object error, StackTrace stackTrace) {
          if (!registered) {
            giveUpSlices();
            return;
          }
          // Until the slices answer again, a read goes to the server rather
          // than to a page they no longer stand behind.
          final (_, watchers) = _slicedPages[key]!;
          _slicedPages[key] = (null, watchers);
          controller.addError(error, stackTrace);
        },
        onDone: () {
          if (!registered) {
            giveUpSlices();
          } else {
            unawaited(controller.close());
          }
        },
      );
    }

    controller = StreamController<_Seen<RemotePageSnapshot, S>>(
      onListen: () {
        watchedWhole = whole(_wholePage(
          strategyPublicId,
          pagePublicId,
          shareToken,
          accountSubject,
        )).listen(
          (seen) {
            lastWhole = seen;
            if (slicing) return;
            final page = seen.value;
            deliver(_pageSnapshot(page), seen.stamp);
            // The web client can hand over its cached answer and then the
            // same one from the server: only different rows are a change.
            final version = _pageVersion(page);
            firstVersion ??= version;
            if (version != firstVersion && sliced == null) watchSlices(page);
          },
          onError: controller.addError,
          onDone: () {
            if (registered) return;
            final pending = sliced;
            sliced = null;
            slicing = false;
            if (pending != null) unawaited(pending.cancel());
            unawaited(controller.close());
          },
        );
      },
      onPause: () {
        watchedWhole?.pause();
        sliced?.pause();
      },
      onResume: () {
        watchedWhole?.resume();
        sliced?.resume();
      },
      onCancel: () async {
        if (registered) {
          final (page, watchers) = _slicedPages[key]!;
          if (watchers <= 1) {
            _slicedPages.remove(key);
          } else {
            _slicedPages[key] = (page, watchers - 1);
          }
        }
        await Future.wait([
          if (watchedWhole case final w?) w.cancel(),
          if (sliced case final s?) s.cancel(),
        ]);
      },
    );
    return controller.stream;
  }

  /// Which of [assetPublicIds] the strategy's content shows on the server,
  /// pages in its trash included, or null while the server cannot tell yet.
  /// Asked a batch at a time.
  Future<Set<String>?> fetchReferencedAssetIds(
    String strategyPublicId,
    Iterable<String> assetPublicIds,
  ) async {
    final asked = assetPublicIds.toSet().toList(growable: false);
    final referenced = <String>{};
    for (var start = 0; start < asked.length; start += _referencedIdsBatch) {
      final ids = await _api.images
          .listReferencedAssetIds(
            strategyPublicId: strategyPublicId,
            assetPublicIds: asked.sublist(
              start,
              min(start + _referencedIdsBatch, asked.length),
            ),
          )
          .fetch();
      if (ids == null) return null;
      referenced.addAll(ids);
    }
    return referenced;
  }

  static const _referencedIdsBatch = 100;

  /// [shareToken]: see [fetchShell]. [forOfflineCopy] asks for the
  /// content version too (see CopiedVersion), which only a server that
  /// knows it answers; nothing else sends it.
  Future<RemoteFullStrategySnapshot> fetchFullSnapshot(
    String strategyPublicId, {
    String? shareToken,
    bool forOfflineCopy = false,
  }) async {
    return upgradeRemoteFullSnapshot(_fullSnapshot(
      await _api.strategy
          .getFullSnapshot(
            clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
            strategyPublicId: strategyPublicId,
            shareToken: _optional(shareToken),
            // This client checks image references apart, so it can take a
            // snapshot without the pages in the server's trash.
            acceptsTrashedPagesLeftOut: const ConvexOptional.present(true),
            acceptsPictureIds: const ConvexOptional.present(true),
            elementFieldLevel: _elementFieldLevel,
            includeContentVersion: forOfflineCopy
                ? const ConvexOptional.present(true)
                : const ConvexOptional.absent(),
          )
          .fetch(),
    ));
  }

  /// Most strategies [strategyPublicIds] asks about at once.
  static const contentVersionsBatch = 100;

  /// Each strategy's version now, to compare with an offline copy's (see
  /// [CopiedVersion]); null for one that is gone (deleted, or no longer
  /// readable). At most [contentVersionsBatch] at once; one the server
  /// didn't answer for is left out.
  Future<Map<String, CopiedVersion?>> fetchContentVersions(
    List<String> strategyPublicIds,
  ) async {
    final answers = await _api.strategy
        .listContentVersions(
          clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
          strategyPublicIds: strategyPublicIds,
        )
        .fetch();
    return {
      for (final answer in answers)
        ...switch (answer) {
          StrategyListContentVersionsResultItemFound() => {
              answer.strategyPublicId: copiedVersionFrom(
                answer.header.encode('header'),
                answer.contentVersion.toInt(),
              ),
            },
          StrategyListContentVersionsResultItemGone() => {
              answer.strategyPublicId: null,
            },
        },
    };
  }

  Future<CloudImageUploadIntent> generateImageUploadUrl({
    required String strategyPublicId,
    required String assetPublicId,
    required String mimeType,
    required String fileExtension,
    int? byteSize,
    int? width,
    int? height,
  }) async {
    final result = await _api.images.generateUploadUrl(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      strategyPublicId: strategyPublicId,
      assetPublicId: assetPublicId,
      mimeType: mimeType,
      fileExtension: fileExtension,
      byteSize: _optionalNumber(byteSize),
      width: _optionalNumber(width),
      height: _optionalNumber(height),
    );
    return CloudImageUploadIntent(
      provider: result.provider.wireName,
      uploadId: result.uploadId,
      objectKey: result.objectKey,
      uploadUrl: result.uploadUrl,
      requiredHeaders: result.requiredHeaders,
      expiresAt: _dateTime(result.expiresAt),
      maxBytes: result.maxBytes.toInt(),
    );
  }

  Future<void> completeImageUpload({
    required String strategyPublicId,
    required String assetPublicId,
    String? provider,
    String? uploadId,
    String? objectKey,
    String? storageId,
    String? etag,
    String? mimeType,
    String? fileExtension,
    int? byteSize,
    int? width,
    int? height,
  }) async {
    await _api.images.completeUpload(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      strategyPublicId: strategyPublicId,
      assetPublicId: assetPublicId,
      provider: provider == null
          ? const ConvexOptional.absent()
          : ConvexOptional.present(_imageProvider(provider)),
      uploadId: _optional(uploadId),
      objectKey: _optional(objectKey),
      storageId: _optional(storageId),
      etag: _optional(etag),
      mimeType: _optional(mimeType),
      fileExtension: _optional(fileExtension),
      byteSize: _optionalNumber(byteSize),
      width: _optionalNumber(width),
      height: _optionalNumber(height),
    );
  }

  Future<String?> getImageAssetUrl({
    required String strategyPublicId,
    required String assetPublicId,
    String? shareToken,
  }) async {
    final result = await _api.images
        .getAssetUrl(
          strategyPublicId: strategyPublicId,
          assetPublicId: assetPublicId,
          shareToken: _optional(shareToken),
        )
        .fetch();
    return result.url;
  }

  /// Sends [ops] to [strategyPublicId]. With [accountSubject], the account
  /// the ops belong to (its auth user id, as the outbox keys it), the
  /// server refuses the whole batch with FORBIDDEN unless that account is
  /// the one signed in when the batch arrives, which may be later than when
  /// it was sent.
  Future<List<OpAck>> applyBatch({
    required String strategyPublicId,
    required String clientId,
    required List<StrategyOp> ops,
    String? accountSubject,
  }) async {
    if (ops.isEmpty) return const [];
    for (final op in ops) {
      if (cloudOperationExceedsPolicy(op)) {
        throw StateError(cloudOperationTooLargeMessage);
      }
    }
    if (serializedCloudBatchUtf8Bytes(
          strategyPublicId: strategyPublicId,
          clientId: clientId,
          ops: ops,
        ) >
        maxCloudBatchBytes) {
      throw StateError('Cloud operation batch exceeds the payload policy.');
    }

    final result = await _batch(
      strategyPublicId: strategyPublicId,
      clientId: clientId,
      ops: _typedOps(ops),
      accountSubject: accountSubject,
    ).run();
    return result.results.map(_opAck).toList(growable: false);
  }

  Future<Stamped<({List<OpAck> acks, double? serverTime})>>
      applyWireBatchStamped({
    required String strategyPublicId,
    required String clientId,
    required List<Map<String, Object?>> ops,
    required String accountSubject,
    required bool sendsLiveBasis,
    required double? liveBasis,
    required int? strategyLife,
  }) async =>
          _mapStamped(
            await _batch(
              strategyPublicId: strategyPublicId,
              clientId: clientId,
              ops: _typedWire(ops),
              accountSubject: accountSubject,
              readsAccountMismatch: true,
              sendsLiveBasis: sendsLiveBasis,
              liveBasis: liveBasis,
              sendsLives: true,
              strategyLife: strategyLife,
            ).stampedOn(_stampedTransport).run(),
            (result) => (
              acks: result.results.map(_opAck).toList(growable: false),
              serverTime:
                  result.serverTime.isPresent ? result.serverTime.value : null,
            ),
          );

  ConvexMutation<OpsApplyBatchResult> _batch({
    required String strategyPublicId,
    required String clientId,
    required List<OpsApplyBatchArgsOpsItem> ops,
    required String? accountSubject,
    bool readsAccountMismatch = false,
    bool sendsLiveBasis = false,
    double? liveBasis,
    bool sendsLives = false,
    int? strategyLife,
  }) =>
      _api.ops.applyBatchMutation(
        strategyPublicId: strategyPublicId,
        clientId: clientId,
        clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
        ops: ops,
        accountSubject: _optional(accountSubject),
        checkTrashedPageDeletes: _checksTrashedPageDeletes,
        acceptsPictureIds: _acceptsPictureIds,
        elementFieldLevel: _elementFieldLevel,
        includeWasApplied: _includesWasApplied,
        readsAccountMismatch: _presentWhen(readsAccountMismatch),
        sendsLiveBasis: _presentWhen(sendsLiveBasis),
        liveBasis: _optional(liveBasis),
        sendsLives: _presentWhen(sendsLives),
        strategyLife: _optional(strategyLife?.toDouble()),
      );

  static ConvexOptional<bool> _presentWhen(bool flag) =>
      flag ? const ConvexOptional.present(true) : const ConvexOptional.absent();

  Future<void> sendEmptyBatch({
    required String strategyPublicId,
    required String accountSubject,
    required bool readsAccountMismatch,
  }) async {
    await _api.ops.applyBatch(
      strategyPublicId: strategyPublicId,
      clientId: 'empty-batch',
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      ops: const [],
      accountSubject: ConvexOptional.present(accountSubject),
      readsAccountMismatch: ConvexOptional.present(readsAccountMismatch),
    );
  }

  Future<({List<OpAck> acks, double serverTime})> sendWithLiveBasis({
    required String strategyPublicId,
    required String clientId,
    required List<StrategyOp> ops,
    double? liveBasis,
  }) async {
    final result = await _api.ops.applyBatch(
      strategyPublicId: strategyPublicId,
      clientId: clientId,
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      ops: _typedOps(ops),
      elementFieldLevel: _elementFieldLevel,
      sendsLiveBasis: const ConvexOptional.present(true),
      liveBasis: _optional(liveBasis),
    );
    return (
      acks: result.results.map(_opAck).toList(growable: false),
      serverTime: result.serverTime.value,
    );
  }

  List<OpsApplyBatchArgsOpsItem> _typedOps(List<StrategyOp> ops) =>
      _typedWire([for (final op in ops) op.toConvexJson()]);

  List<OpsApplyBatchArgsOpsItem> _typedWire(List<Map<String, Object?>> ops) =>
      ops.indexed
          .map(
            (entry) => OpsApplyBatchArgsOpsItem.decode(
              ConvexValue.fromDart(entry.$2),
              'ops[${entry.$1}]',
            ),
          )
          .toList(growable: false);

  Future<void> createFolder({
    required String publicId,
    required String name,
    String? parentFolderPublicId,
    int? iconId,
    int? iconCodePoint,
    String? iconFontFamily,
    String? iconFontPackage,
    String? color,
    int? customColorValue,
  }) async {
    await _api.folders.create(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      publicId: publicId,
      name: name,
      parentFolderPublicId: _optional(parentFolderPublicId),
      iconId: _optionalNumber(iconId),
      iconCodePoint: _optionalNumber(iconCodePoint),
      iconFontFamily: _optional(iconFontFamily),
      iconFontPackage: _optional(iconFontPackage),
      color: _optional(color),
      customColorValue: _optionalNumber(customColorValue),
    );
  }

  Future<void> updateFolder({
    required String folderPublicId,
    String? name,
    int? iconId,
    int? iconCodePoint,
    String? iconFontFamily,
    String? iconFontPackage,
    bool clearIconFontFamily = false,
    bool clearIconFontPackage = false,
    String? color,
    int? customColorValue,
    bool clearCustomColorValue = false,
  }) async {
    await _api.folders.update(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      folderPublicId: folderPublicId,
      name: _optional(name),
      iconId: _optionalNumber(iconId),
      iconCodePoint: _optionalNumber(iconCodePoint),
      iconFontFamily: _optional(iconFontFamily),
      iconFontPackage: _optional(iconFontPackage),
      clearIconFontFamily: _presentWhenTrue(clearIconFontFamily),
      clearIconFontPackage: _presentWhenTrue(clearIconFontPackage),
      color: _optional(color),
      customColorValue: _optionalNumber(customColorValue),
      clearCustomColorValue: _presentWhenTrue(clearCustomColorValue),
    );
  }

  /// With [withinFolderPublicId], the server deletes the folder only while
  /// it is that folder or lies below it.
  Future<void> deleteFolder(
    String folderPublicId, {
    String? withinFolderPublicId,
  }) async {
    await _api.folders.delete(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      folderPublicId: folderPublicId,
      withinFolderPublicId: _optional(withinFolderPublicId),
    );
  }

  Future<void> moveFolder({
    required String folderPublicId,
    String? parentFolderPublicId,
  }) async {
    await _api.folders.move(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      folderPublicId: folderPublicId,
      parentFolderPublicId: _optional(parentFolderPublicId),
    );
  }

  Future<void> createStrategy({
    required String publicId,
    required String name,
    required String mapData,
    String? folderPublicId,
    String? themeProfileId,
    Map<String, dynamic>? themeOverridePalette,
  }) async {
    await _api.strategies.create(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      publicId: publicId,
      name: name,
      mapData: mapData,
      folderPublicId: _optional(folderPublicId),
      themeProfileId: _optional(themeProfileId),
      themeOverridePalette: _themePalette(themeOverridePalette),
    );
  }

  Future<void> createStrategyWithInitialPage({
    required String publicId,
    required String name,
    required String mapData,
    required String initialPagePublicId,
    required String initialPageName,
    bool? initialPageIsAutoNamed,
    required bool initialPageIsAttack,
    String? folderPublicId,
    String? themeProfileId,
    Map<String, dynamic>? themeOverridePalette,
    Map<String, dynamic>? initialPageSettings,
    bool unfinishedMove = false,
  }) async {
    await _api.strategies.createWithInitialPage(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      publicId: publicId,
      name: name,
      mapData: mapData,
      initialPagePublicId: initialPagePublicId,
      initialPageName: initialPageName,
      initialPageIsAutoNamed: _optional(initialPageIsAutoNamed),
      initialPageIsAttack: initialPageIsAttack,
      folderPublicId: _optional(folderPublicId),
      themeProfileId: _optional(themeProfileId),
      themeOverridePalette: _themePalette(themeOverridePalette),
      initialPageSettings: _pageSettings(initialPageSettings),
      // Library lists skip the strategy until [finishMove].
      unfinishedMove: unfinishedMove
          ? const ConvexOptional.present(true)
          : const ConvexOptional.absent(),
    );
  }

  /// Deletes [strategyPublicId] only if a move left it unfinished. Says
  /// whether it was deleted, had finished, or was already gone.
  Future<AbandonedMove> abandonMove(String strategyPublicId) async {
    final result = await _api.strategies.abandonMove(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      strategyPublicId: strategyPublicId,
    );
    return switch (result.outcome) {
      StrategiesAbandonMoveResultOutcome.deleted => AbandonedMove.deleted,
      StrategiesAbandonMoveResultOutcome.finished => AbandonedMove.finished,
      StrategiesAbandonMoveResultOutcome.missing => AbandonedMove.missing,
    };
  }

  /// Shows a strategy made with `unfinishedMove` in library lists, once
  /// every part of it has landed. Refused when it is no longer in
  /// [folderPublicId] (null: the top level), the folder the move put it in.
  Future<void> finishMove(
    String strategyPublicId, {
    required String? folderPublicId,
  }) async {
    await _api.strategies.finishMove(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      strategyPublicId: strategyPublicId,
      folderPublicId: _optional(folderPublicId),
    );
  }

  /// Copies [sourceStrategyPublicId] into the signed-in user's library as
  /// [publicId]: pages, content, and images, in one server transaction.
  /// Retrying with the same [publicId] reuses the copy already made.
  Future<void> duplicateStrategy({
    required String sourceStrategyPublicId,
    required String publicId,
    required String name,
    String? folderPublicId,
  }) async {
    await _api.strategies.duplicate(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      sourceStrategyPublicId: sourceStrategyPublicId,
      publicId: publicId,
      name: name,
      folderPublicId: _optional(folderPublicId),
    );
  }

  Future<void> updateStrategyName({
    required String strategyPublicId,
    required String name,
    required int expectedRevision,
  }) async {
    await _api.strategies.update(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      strategyPublicId: strategyPublicId,
      name: ConvexOptional.present(name),
      expectedRevision: expectedRevision.toDouble(),
    );
  }

  /// With [withinFolderPublicId], the server deletes the strategy only while
  /// it lies somewhere below that folder.
  Future<void> deleteStrategy({
    required String strategyPublicId,
    required int expectedRevision,
    String? withinFolderPublicId,
  }) async {
    await _api.strategies.delete(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      strategyPublicId: strategyPublicId,
      expectedRevision: expectedRevision.toDouble(),
      withinFolderPublicId: _optional(withinFolderPublicId),
    );
  }

  Future<void> moveStrategy({
    required String strategyPublicId,
    required String? folderPublicId,
    required int expectedRevision,
  }) async {
    await _api.strategies.move(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      strategyPublicId: strategyPublicId,
      folderPublicId: _optional(folderPublicId),
      expectedRevision: expectedRevision.toDouble(),
    );
  }

  Future<void> addPage({
    required String strategyPublicId,
    required String pagePublicId,
    required String name,
    bool? isAutoNamed,
    required int sortIndex,
    required bool isAttack,
    required int expectedRevision,
    Map<String, dynamic>? settings,
  }) async {
    await _api.pages.add(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      strategyPublicId: strategyPublicId,
      pagePublicId: pagePublicId,
      name: name,
      isAutoNamed: _optional(isAutoNamed),
      sortIndex: sortIndex.toDouble(),
      isAttack: isAttack,
      expectedRevision: expectedRevision.toDouble(),
      settings: _pageSettings(settings),
    );
  }

  /// Brings a deleted page back from the server's trash. Throws NOT_FOUND
  /// (see [isTypedConvexNotFoundError]) once it can no longer be restored.
  Future<void> restorePage({
    required String strategyPublicId,
    required String pagePublicId,
  }) async {
    await _api.pages.restore(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      strategyPublicId: strategyPublicId,
      pagePublicId: pagePublicId,
    );
  }

  /// The strategy's deleted pages that can still be restored, most
  /// recently deleted first.
  Future<List<TrashedPage>> listTrashedPages(String strategyPublicId) async {
    final pages = await _api.pages
        .listTrashed(strategyPublicId: strategyPublicId)
        .fetch();
    return [
      for (final page in pages)
        TrashedPage(
          pageId: page.publicId,
          name: page.name,
          deletedAt: _dateTime(page.deletedAt),
          restorableUntil: _dateTime(page.restorableUntil),
          deletedByName: page.deletedByName,
          deletedByYou: page.deletedByYou,
        ),
    ];
  }

  Future<List<ShareLinkSummary>> listShareLinks({
    required String targetType,
    required String targetPublicId,
  }) async {
    final result = await _api.shares
        .list(
          targetType: _shareTargetType(targetType),
          targetPublicId: targetPublicId,
        )
        .fetch();
    return result
        .map(
          (share) => ShareLinkSummary(
            token: share.token,
            role: share.role.wireName,
            createdAt: _dateTime(share.createdAt),
            revokedAt:
                share.revokedAt == null ? null : _dateTime(share.revokedAt!),
          ),
        )
        .toList(growable: false);
  }

  Future<void> createShareLink({
    required String targetType,
    required String targetPublicId,
    required String token,
    required String role,
  }) async {
    await _api.shares.create(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      targetType: _shareTargetType(targetType),
      targetPublicId: targetPublicId,
      token: token,
      role: _shareRole(role),
    );
  }

  /// Disables a link. With [removeMembers], also removes everyone whose
  /// access came from it.
  Future<void> revokeShareLink({
    required String targetType,
    required String targetPublicId,
    required String token,
    bool removeMembers = false,
  }) async {
    await _api.shares.revoke(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      targetType: _shareTargetType(targetType),
      targetPublicId: targetPublicId,
      token: token,
      removeMembers: removeMembers
          ? const ConvexOptional.present(true)
          : const ConvexOptional.absent(),
    );
  }

  Future<ShareMemberPage> listShareMembers({
    required String targetType,
    required String targetPublicId,
    String? cursor,
  }) async {
    final result = await _api.shares
        .listMembers(
          targetType: _shareTargetType(targetType),
          targetPublicId: targetPublicId,
          cursor: cursor == null
              ? const ConvexOptional.absent()
              : ConvexOptional.present(cursor),
        )
        .fetch();
    return ShareMemberPage(
      members: result.members
          .map(
            (member) => ShareMember(
              memberId: member.memberId,
              displayName: member.displayName,
              avatarUrl: member.avatarUrl,
              role: member.role.wireName,
              joinedAt: _dateTime(member.joinedAt),
              shareLinkToken: member.shareLinkToken,
            ),
          )
          .toList(growable: false),
      nextCursor: result.nextCursor,
    );
  }

  /// The names of the shared folders the target sits in, nearest first:
  /// their people can open it too.
  Future<List<String>> listShareFolderAccess({
    required String targetType,
    required String targetPublicId,
  }) async {
    final result = await _api.shares
        .listFolderAccess(
          targetType: _shareTargetType(targetType),
          targetPublicId: targetPublicId,
        )
        .fetch();
    return result.map((folder) => folder.name).toList(growable: false);
  }

  /// Who each of the target's links let in, by token.
  Future<Map<String, ShareLinkJoins>> listShareLinkJoins({
    required String targetType,
    required String targetPublicId,
  }) async {
    final result = await _api.shares
        .listLinkJoins(
          targetType: _shareTargetType(targetType),
          targetPublicId: targetPublicId,
        )
        .fetch();
    return {
      for (final link in result)
        link.token: ShareLinkJoins(
          joined: link.joined.round(),
          more: link.more,
          names: link.names,
        ),
    };
  }

  Future<void> setShareMemberRole({
    required String targetType,
    required String targetPublicId,
    required String memberId,
    required String role,
  }) async {
    await _api.shares.setMemberRole(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      targetType: _shareTargetType(targetType),
      targetPublicId: targetPublicId,
      memberId: memberId,
      role: _shareRole(role),
    );
  }

  Future<void> removeShareMember({
    required String targetType,
    required String targetPublicId,
    required String memberId,
  }) async {
    await _api.shares.removeMember(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      targetType: _shareTargetType(targetType),
      targetPublicId: targetPublicId,
      memberId: memberId,
    );
  }

  Future<void> leaveShared({
    required String targetType,
    required String targetPublicId,
  }) async {
    await _api.shares.leave(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      targetType: _shareTargetType(targetType),
      targetPublicId: targetPublicId,
    );
  }

  /// What [token] opens and the access the signed-in user already has.
  /// Joins nothing. Throws NOT_FOUND or SHARE_LINK_REVOKED like
  /// [resolveSharedStrategy].
  Future<SharePreview> previewShareLink(String token) async {
    return switch (await _api.shares.preview(token: token).fetch()) {
      SharesPreviewResultStrategy(
        :final publicId,
        :final name,
        :final linkRole,
        :final myRole,
      ) =>
        SharePreview(
          targetType: 'strategy',
          publicId: publicId,
          name: name,
          linkRole: linkRole.wireName,
          myRole: myRole?.wireName,
        ),
      SharesPreviewResultFolder(
        :final publicId,
        :final name,
        :final linkRole,
        :final myRole,
      ) =>
        SharePreview(
          targetType: 'folder',
          publicId: publicId,
          name: name,
          linkRole: linkRole.wireName,
          myRole: myRole?.wireName,
        ),
    };
  }

  /// The strategy [token] shares, or null when it shares a folder. Needs no
  /// account. Throws NOT_FOUND for a link that never existed and
  /// SHARE_LINK_REVOKED for one its owner disabled.
  Future<String?> resolveSharedStrategy(String token) async {
    return switch (await _api.shares.resolve(token: token).fetch()) {
      SharesResolveResultStrategy(:final strategyPublicId) => strategyPublicId,
      SharesResolveResultFolder() => null,
    };
  }

  Future<ShareRedemption> redeemShareLink(String token) async {
    final result = await _api.shares.redeem(
      clientProtocolVersion: currentCloudProtocolVersion.toDouble(),
      token: token,
    );
    return switch (result) {
      SharesRedeemResultFolder(
        :final folderPublicId,
        :final role,
        :final alreadyHadAccess,
      ) =>
        ShareRedemption(
          targetType: 'folder',
          folderPublicId: folderPublicId,
          role: role.wireName,
          alreadyHadAccess: _alreadyHadAccess(alreadyHadAccess, role.wireName),
        ),
      SharesRedeemResultStrategy(
        :final folderPublicId,
        :final strategyPublicId,
        :final role,
        :final alreadyHadAccess,
      ) =>
        ShareRedemption(
          targetType: 'strategy',
          folderPublicId: folderPublicId,
          strategyPublicId: strategyPublicId,
          role: role.wireName,
          alreadyHadAccess: _alreadyHadAccess(alreadyHadAccess, role.wireName),
        ),
    };
  }

  /// The server's answer, or, from a deployment that predates the field,
  /// the part it can still tell us: an owner always had access.
  static bool _alreadyHadAccess(ConvexOptional<bool> reported, String role) {
    return reported.isPresent ? reported.value : role == 'owner';
  }
}

/// What abandoning a move found: the unfinished strategy, now deleted; a
/// strategy whose move finished, kept; or nothing.
enum AbandonedMove { deleted, finished, missing }

/// Whether [error] is the server's answer from running a function that
/// threw, so its transaction wrote nothing; not a lost answer (a timeout,
/// the connection), after which the call may still land.
bool isConvexFunctionError(Object error) =>
    error is ConvexFunctionException || error is ConvexClientFunctionError;

/// Whether a read failed without any answer from the server: offline, a
/// timeout, a dropped connection. A refusal or an answer this build can't
/// decode is an answer.
bool isConvexReadUnanswered(Object error) =>
    !isConvexFunctionError(error) &&
    error is! FormatException &&
    error is! ConvexNormalizationError;

bool isTypedConvexUnauthenticatedError(Object error) {
  return (error is ConvexFunctionException &&
          error.code == ConvexErrorCode.unauthenticated) ||
      (error is ConvexClientFunctionError &&
          error.rawCode == ConvexErrorCode.unauthenticated.wireName);
}

bool isTypedConvexNotFoundError(Object error) {
  return (error is ConvexFunctionException &&
          error.code == ConvexErrorCode.notFound) ||
      (error is ConvexClientFunctionError &&
          error.rawCode == ConvexErrorCode.notFound.wireName);
}

bool isShareLinkRevokedError(Object error) {
  return (error is ConvexFunctionException &&
          error.code == ConvexErrorCode.shareLinkRevoked) ||
      (error is ConvexClientFunctionError &&
          error.rawCode == ConvexErrorCode.shareLinkRevoked.wireName);
}

bool isAccountMismatchError(Object error) {
  return (error is ConvexFunctionException &&
          error.code == ConvexErrorCode.accountMismatch) ||
      (error is ConvexClientFunctionError &&
          error.rawCode == ConvexErrorCode.accountMismatch.wireName);
}

bool isStrategyReplacedError(Object error) {
  return (error is ConvexFunctionException &&
          error.code == ConvexErrorCode.strategyReplaced) ||
      (error is ConvexClientFunctionError &&
          error.rawCode == ConvexErrorCode.strategyReplaced.wireName);
}

bool isUncheckedOutsideWindowError(Object error) {
  return (error is ConvexFunctionException &&
          error.code == ConvexErrorCode.uncheckedOutsideWindow) ||
      (error is ConvexClientFunctionError &&
          error.rawCode == ConvexErrorCode.uncheckedOutsideWindow.wireName);
}

bool isTypedConvexForbiddenError(Object error) {
  return (error is ConvexFunctionException &&
          error.code == ConvexErrorCode.forbidden) ||
      (error is ConvexClientFunctionError &&
          error.rawCode == ConvexErrorCode.forbidden.wireName);
}

/// The server refused a duplicate because the strategy holds more content
/// than one copy can move within Convex's per-transaction limits.
bool isStrategyTooLargeToDuplicateError(Object error) {
  return (error is ConvexFunctionException &&
          error.code == ConvexErrorCode.strategyTooLargeToDuplicate) ||
      (error is ConvexClientFunctionError &&
          error.rawCode ==
              ConvexErrorCode.strategyTooLargeToDuplicate.wireName);
}

/// The server refused because the account did this too often lately; the
/// same request can succeed later.
bool isRateLimitedError(Object error) {
  return (error is ConvexFunctionException &&
          error.code == ConvexErrorCode.rateLimited) ||
      (error is ConvexClientFunctionError &&
          error.rawCode == ConvexErrorCode.rateLimited.wireName);
}

bool isMissingImageUploadIntentError(Object error) =>
    error is ConvexFunctionException &&
    error.code == ConvexErrorCode.uploadIntentNotFound;

CloudFolderEntry _folderEntry(FoldersListTreeResultItem folder) {
  return (
    folder: Folder(
      id: folder.publicId,
      name: folder.name,
      dateCreated: _dateTime(folder.createdAt),
      parentID: folder.parentFolderPublicId,
      iconId: folderIconIdFromCloud(
        iconId: folder.iconId?.toInt(),
        codePoint: folder.iconCodePoint?.toInt(),
        fontFamily: folder.iconFontFamily,
        fontPackage: folder.iconFontPackage,
      ),
      color: folderColorFromWireName(folder.color),
      customColor: folderCustomColorFromCloud(folder.customColorValue?.toInt()),
    ),
    role: folder.role.wireName,
    strategyCount: folder.strategyCount.toInt(),
    mapPeeks: [
      for (final wireName in folder.mapPeeks)
        if (_mapValueOrNull(wireName) case final map?) map,
    ],
    agentTypes: [
      for (final name in folder.agentTypes)
        if (_agentTypeOrNull(name) case final type?) type,
    ],
  );
}

/// Unknown wire names are skipped: a peek at a map or agent this build does
/// not know yet must not break the folder list.
MapValue? _mapValueOrNull(String wireName) {
  for (final entry in Maps.mapNames.entries) {
    if (entry.value == wireName) return entry.key;
  }
  return null;
}

AgentType? _agentTypeOrNull(String name) {
  for (final type in AgentType.values) {
    if (type.name == name) return type;
  }
  return null;
}

/// The library list leaves out a strategy on a map this build does not
/// know, a newer map or whatever a peer with edit access wrote, instead of
/// failing the whole list. This build could not open it anyway.
List<CloudStrategyEntry> _listedStrategyEntries(
  List<StrategiesListForFolderResultItem> strategies,
) {
  return [
    for (final strategy in strategies)
      if (_mapValueOrNull(strategy.mapData) != null) _strategyEntry(strategy),
  ];
}

CloudStrategyEntry _strategyEntry(
  StrategiesListForFolderResultItem strategy,
) {
  return (
    strategy: StrategyData(
      id: strategy.publicId,
      name: strategy.name,
      mapData: _mapValue(strategy.mapData),
      versionNumber: Settings.versionNumber,
      lastEdited: _dateTime(strategy.updatedAt),
      createdAt: _dateTime(strategy.createdAt),
      folderID: strategy.folderPublicId,
      themeProfileId: strategy.themeProfileId,
      themeOverridePalette: _mapThemePalette(strategy.themeOverridePalette),
    ),
    revision: strategy.revision.toInt(),
    role: strategy.role.wireName,
    attackLabel: strategy.attackLabel.wireName,
    agentTypes: [
      if (strategy.agentTypes.isPresent)
        for (final name in strategy.agentTypes.value)
          if (_agentTypeOrNull(name) case final type?) type,
    ],
  );
}

MapValue _mapValue(String wireName) {
  for (final entry in Maps.mapNames.entries) {
    if (entry.value == wireName) return entry.key;
  }
  throw ConvexDecodingException(
    'strategies.listForFolder.result.mapData',
    'unknown Icarus map $wireName',
  );
}

MapThemePalette? _mapThemePalette(
  OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette? palette,
) {
  final value = _themePaletteValue(palette);
  return value == null ? null : MapThemePalette.fromJson(value);
}

/// The shell in [answer], a strategy:getShell answer the copy on this
/// computer kept. Throws when it does not decode.
RemoteStrategyShell strategyShellFromCopy(ConvexValue answer) => _strategyShell(
      StrategyGetShellResult.decode(answer, 'copy.strategy:getShell'),
      fromCopy: true,
    );

/// The page in [answer], a page:getSnapshot answer the copy on this computer
/// kept, last matched with the server at [copiedAt]. Throws when any part
/// of it does not decode.
RemotePageSnapshot pageSnapshotFromCopy(
  ConvexValue answer, {
  DateTime? copiedAt,
}) =>
    _pageSnapshot(
      PageGetSnapshotResult.decode(answer, 'copy.page:getSnapshot'),
      fromCopy: true,
      copiedAt: copiedAt,
    );

typedef ShellAndPageList = ({
  RemoteStrategyShell shell,
  RemotePageList list,
});

StrategyGetShellResult shellResultOfPageList(StrategyGetPageListResult list) =>
    StrategyGetShellResult(
      header: list.header,
      pages: [
        for (final page in list.pages)
          PageGetFrameResultPage(
            createdAt: page.createdAt,
            isAttack: page.isAttack,
            name: page.name,
            publicId: page.publicId,
            revision: page.revision,
            sortIndex: page.sortIndex,
            strategyPublicId: page.strategyPublicId,
            updatedAt: page.updatedAt,
            isAutoNamed: page.isAutoNamed,
          ),
      ],
    );

RemoteStrategyShell _strategyShell(
  StrategyGetShellResult result, {
  bool fromCopy = false,
}) {
  return RemoteStrategyShell(
    header: _strategyHeader(result.header),
    pages: result.pages.map(_page).toList(growable: false),
    fromCopy: fromCopy,
    serverAnswer: fromCopy ? null : result.encode('shell'),
  );
}

RemotePageSnapshot _pageSnapshot(
  PageGetSnapshotResult result, {
  bool fromCopy = false,
  DateTime? copiedAt,
}) {
  final assets = result.assets.map(_imageAsset).toList(growable: false);
  return RemotePageSnapshot(
    page: _page(result.page),
    content: _pageContent(result.content),
    elements: result.elements.map(_element).toList(growable: false),
    lineups: result.lineups.map(_lineup).toList(growable: false),
    assetsById: {for (final asset in assets) asset.publicId: asset},
    fromCopy: fromCopy,
    copiedAt: copiedAt,
    serverAnswer: fromCopy ? null : result.encode('pageSnapshot'),
  );
}

/// What [page] holds, by row and revision: any write to it changes this.
String _pageVersion(PageGetSnapshotResult page) => [
      page.page.revision,
      page.content.revision,
      for (final element in page.elements)
        '${element.publicId}:${element.revision}:${element.deleted}',
      for (final lineup in page.lineups)
        '${lineup.publicId}:${lineup.revision}:${lineup.deleted}',
    ].join('|');

RemoteFullPage _fullPage(StrategyGetFullSnapshotResultPagesItem page) =>
    RemoteFullPage(
      page: RemotePage(
        publicId: page.publicId,
        strategyPublicId: page.strategyPublicId,
        name: page.name,
        isAutoNamed: _optionalValue(page.isAutoNamed),
        sortIndex: page.sortIndex.toInt(),
        isAttack: page.isAttack,
        revision: page.revision.toInt(),
        createdAt: _dateTime(page.createdAt),
        updatedAt: _dateTime(page.updatedAt),
      ),
      content: RemotePageContent(
        settings: _settingsValue(page.settings),
        revision: page.contentRevision.toInt(),
        createdAt: _dateTime(page.contentCreatedAt),
        updatedAt: _dateTime(page.contentUpdatedAt),
      ),
    );

RemoteFullStrategySnapshot _fullSnapshot(StrategyGetFullSnapshotResult result) {
  final pages = result.pages.map(_fullPage).toList(growable: false);
  final elements = result.elements.map(_element).toList(growable: false);
  final lineups = result.lineups.map(_lineup).toList(growable: false);
  final assets = result.assets.map(_imageAsset).toList(growable: false);
  return RemoteFullStrategySnapshot(
    header: _strategyHeader(result.header),
    pages: pages,
    elementsByPage: RemoteFullStrategySnapshot.groupElementsByPage(elements),
    lineupsByPage: RemoteFullStrategySnapshot.groupLineupsByPage(lineups),
    assetsById: {for (final asset in assets) asset.publicId: asset},
    serverAnswer: result.encode('fullSnapshot'),
  );
}

RemoteStrategyHeader _strategyHeader(StrategiesGetHeaderResult header) {
  return RemoteStrategyHeader(
    publicId: header.publicId,
    name: header.name,
    mapData: header.mapData,
    revision: header.revision.toInt(),
    createdAt: _dateTime(header.createdAt),
    updatedAt: _dateTime(header.updatedAt),
    themeProfileId: header.themeProfileId,
    themeOverridePalette: _themePaletteValue(header.themeOverridePalette),
    role: header.role.wireName,
  );
}

RemotePage _page(PageGetFrameResultPage page) {
  return RemotePage(
    publicId: page.publicId,
    strategyPublicId: page.strategyPublicId,
    name: page.name,
    isAutoNamed: _optionalValue(page.isAutoNamed),
    sortIndex: page.sortIndex.toInt(),
    isAttack: page.isAttack,
    revision: page.revision.toInt(),
    createdAt: _dateTime(page.createdAt),
    updatedAt: _dateTime(page.updatedAt),
  );
}

RemotePageContent _pageContent(PageGetFrameResultContent content) {
  return RemotePageContent(
    settings: _settingsValue(content.settings),
    revision: content.revision.toInt(),
    createdAt: _dateTime(content.createdAt),
    updatedAt: _dateTime(content.updatedAt),
  );
}

RemoteElement _element(ElementsListForPageResultItem element) {
  return RemoteElement(
    publicId: element.publicId,
    strategyPublicId: element.strategyPublicId,
    pagePublicId: element.pagePublicId,
    elementType: element.elementType.wireName,
    payload: element.payload,
    sortIndex: element.sortIndex.toInt(),
    revision: element.revision.toInt(),
    deleted: element.deleted,
    createdAt: _dateTime(element.createdAt),
  );
}

RemoteLineup _lineup(LineupsListForPageResultItem lineup) {
  return RemoteLineup(
    publicId: lineup.publicId,
    strategyPublicId: lineup.strategyPublicId,
    pagePublicId: lineup.pagePublicId,
    payload: lineup.payload,
    sortIndex: lineup.sortIndex.toInt(),
    revision: lineup.revision.toInt(),
    deleted: lineup.deleted,
    createdAt: _dateTime(lineup.createdAt),
  );
}

RemoteImageAsset _imageAsset(ImagesListForStrategyResultItem asset) {
  return RemoteImageAsset(
    publicId: asset.publicId,
    provider: asset.provider.wireName,
    uploadStatus: asset.uploadStatus.wireName,
    fileExtension: asset.fileExtension,
    mimeType: asset.mimeType,
    width: asset.width?.toInt(),
    height: asset.height?.toInt(),
    byteSize: asset.byteSize?.toInt(),
    uploadedAt: asset.uploadedAt == null ? null : _dateTime(asset.uploadedAt!),
    url: asset.url,
    legacyStoragePath: asset.legacyStoragePath,
  );
}

OpAck _opAck(OpsApplyBatchResultResultsItem result) {
  return switch (result) {
    OpsApplyBatchResultResultsItemApplied(
      :final opId,
      :final appliedRevision,
      :final appliedLife,
    ) =>
      AppliedOpAck(
        opId: opId,
        revision: appliedRevision.toInt(),
        life: _whole(appliedLife),
      ),
    OpsApplyBatchResultResultsItemNoop(
      :final opId,
      :final currentRevision,
      :final currentLife,
      :final wasApplied,
    ) =>
      NoopOpAck(
        opId: opId,
        currentRevision:
            currentRevision.isPresent ? currentRevision.value.toInt() : null,
        currentLife: _whole(currentLife),
        wasApplied: wasApplied.isPresent && wasApplied.value,
      ),
    OpsApplyBatchResultResultsItemRejected(
      :final opId,
      :final reason,
      :final current,
    ) =>
      RejectedOpAck(
        opId: opId,
        rejectionReason: OpRejectionReason.fromWireName(reason.wireName),
        current: current.isPresent ? _currentSnapshot(current.value) : null,
      ),
    OpsApplyBatchResultResultsItemFailed(
      :final opId,
      :final code,
      :final rawCode,
      :final message,
    ) =>
      FailedOpAck(
        opId: opId,
        code: code,
        rawCode: rawCode,
        message: message,
      ),
  };
}

CurrentOpSnapshot _currentSnapshot(
  OpsApplyBatchResultResultsItemRejectedCurrent current,
) {
  return switch (current) {
    OpsApplyBatchResultResultsItemRejectedCurrentStrategy(
      :final revision,
      :final life,
      :final value,
    ) =>
      StrategyCurrentSnapshot(
        revision: revision.toInt(),
        life: _whole(life),
        value: {
          'name': value.name,
          'mapData': value.mapData,
          'themeProfileId': value.themeProfileId,
          'themeOverridePalette': _themePaletteValue(
            value.themeOverridePalette,
          ),
        },
      ),
    OpsApplyBatchResultResultsItemRejectedCurrentPage(
      :final revision,
      :final life,
      :final value,
    ) =>
      PageCurrentSnapshot(
        revision: revision.toInt(),
        life: _whole(life),
        value: {
          'name': value.name,
          if (value.isAutoNamed.isPresent)
            'isAutoNamed': value.isAutoNamed.value,
          'sortIndex': value.sortIndex,
          'isAttack': value.isAttack,
        },
      ),
    OpsApplyBatchResultResultsItemRejectedCurrentPageContent(
      :final revision,
      :final life,
      :final value,
    ) =>
      PageContentCurrentSnapshot(
        revision: revision.toInt(),
        life: _whole(life),
        value: {'settings': _settingsValue(value.settings)},
      ),
    OpsApplyBatchResultResultsItemRejectedCurrentElement(
      :final revision,
      :final life,
      :final value,
    ) =>
      ElementCurrentSnapshot(
        revision: revision.toInt(),
        life: _whole(life),
        value: value,
      ),
    OpsApplyBatchResultResultsItemRejectedCurrentLineup(
      :final revision,
      :final life,
      :final value,
    ) =>
      LineupCurrentSnapshot(
        revision: revision.toInt(),
        life: _whole(life),
        value: value,
      ),
  };
}

CloudPayload? _themePaletteValue(
  OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette? palette,
) {
  return palette == null ? null : _object(palette.encode('theme'));
}

CloudPayload? _settingsValue(
  OpsApplyBatchArgsOpsItemPageAddPayloadSettings? settings,
) {
  return settings == null ? null : _object(settings.encode('settings'));
}

Map<String, dynamic> _object(ConvexObject value) {
  return Map<String, dynamic>.from(value.toDart());
}

int? _whole(ConvexOptional<double> value) =>
    value.isPresent ? value.value.toInt() : null;

DateTime _dateTime(double milliseconds) =>
    DateTime.fromMillisecondsSinceEpoch(milliseconds.toInt());

ConvexOptional<T> _optional<T>(T? value) => value == null
    ? const ConvexOptional.absent()
    : ConvexOptional.present(value);

T? _optionalValue<T>(ConvexOptional<T> value) =>
    value.isPresent ? value.value : null;

ConvexOptional<double> _optionalNumber(num? value) => value == null
    ? const ConvexOptional.absent()
    : ConvexOptional.present(value.toDouble());

ConvexOptional<bool> _presentWhenTrue(bool value) =>
    value ? const ConvexOptional.present(true) : const ConvexOptional.absent();

ConvexOptional<OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette>
    _themePalette(Map<String, dynamic>? value) {
  if (value == null) return const ConvexOptional.absent();
  return ConvexOptional.present(
    OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette.decode(
      ConvexValue.fromDart(value),
      'themeOverridePalette',
    ),
  );
}

ConvexOptional<OpsApplyBatchArgsOpsItemPageAddPayloadSettings> _pageSettings(
  Map<String, dynamic>? value,
) {
  if (value == null) return const ConvexOptional.absent();
  return ConvexOptional.present(
    OpsApplyBatchArgsOpsItemPageAddPayloadSettings.decode(
      ConvexValue.fromDart(value),
      'settings',
    ),
  );
}

FoldersListTreeArgsScope _folderScope(String value) => switch (value) {
      'all' => FoldersListTreeArgsScope.all,
      'owned' => FoldersListTreeArgsScope.owned,
      'shared' => FoldersListTreeArgsScope.shared,
      _ =>
        throw ArgumentError.value(value, 'scope', 'Unsupported folder scope'),
    };

ImagesCompleteUploadArgsProvider _imageProvider(String value) =>
    switch (value) {
      'convex' => ImagesCompleteUploadArgsProvider.convex,
      'r2' => ImagesCompleteUploadArgsProvider.r2,
      _ => throw ArgumentError.value(
          value,
          'provider',
          'Unsupported image provider',
        ),
    };

SharesCreateArgsTargetType _shareTargetType(String value) => switch (value) {
      'folder' => SharesCreateArgsTargetType.folder,
      'strategy' => SharesCreateArgsTargetType.strategy,
      _ => throw ArgumentError.value(
          value,
          'targetType',
          'Unsupported share target type',
        ),
    };

InvitesCreateArgsRole _shareRole(String value) => switch (value) {
      'editor' => InvitesCreateArgsRole.editor,
      'viewer' => InvitesCreateArgsRole.viewer,
      _ => throw ArgumentError.value(value, 'role', 'Unsupported share role'),
    };

Stream<T> asPlainWatch<T>(Stream<Stamped<T>> stamped) => stamped.map(
      (each) => switch (each) {
        StampedValue(:final value) => value,
        StampedError(:final error) =>
          throw ConvexFunctionException.fromTransport(error),
      },
    );

typedef _Seen<T, S> = ({T value, S stamp});

_Seen<T, Null> _unstamped<T>(T value) => (value: value, stamp: null);

final class _RefusedAt {
  const _RefusedAt(this.error, this.stamp);

  final ConvexTransportError error;
  final ResultStamp stamp;
}

Stream<_Seen<T, ResultStamp>> _seenEach<T>(Stream<Stamped<T>> stamped) =>
    stamped.map(
      (each) => switch (each) {
        StampedValue(:final value, :final stamp) => (
            value: value,
            stamp: stamp,
          ),
        StampedError(:final error, :final stamp) =>
          throw _RefusedAt(error, stamp),
      },
    );

Stream<Stamped<T>> _stampedFrom<T>(Stream<_Seen<T, ResultStamp>> seen) =>
    seen.transform(
      StreamTransformer.fromHandlers(
        handleData: (each, sink) =>
            sink.add(StampedValue(each.value, each.stamp)),
        handleError: (error, stackTrace, sink) => switch (error) {
          _RefusedAt(:final error, :final stamp) =>
            sink.add(StampedError(error, stamp)),
          _ => sink.addError(error, stackTrace),
        },
      ),
    );

Stamped<T> _mapStamped<V, T>(Stamped<V> stamped, T Function(V) map) =>
    switch (stamped) {
      StampedValue(:final value, :final stamp) =>
        StampedValue(map(value), stamp),
      StampedError(:final error, :final stamp) => StampedError(error, stamp),
    };
