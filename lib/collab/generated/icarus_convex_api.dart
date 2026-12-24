// GENERATED CODE - DO NOT MODIFY BY HAND.
// Generated from convex/function_spec.json by tool/icarus_convex_codegen.
// ignore_for_file: prefer_const_constructors, unused_element, unused_import

import 'dart:async';
import 'dart:typed_data';

import '../transport/convex_transport.dart';
import 'convex_error_codes.dart';
import 'convex_models.dart';

final class ConvexQuery<T> {
  const ConvexQuery({
    required ConvexTransport transport,
    required String name,
    required ConvexObject args,
    required T Function(ConvexValue) decode,
  }) : _transport = transport,
       _name = name,
       _args = args,
       _decode = decode;

  final ConvexTransport _transport;
  final String _name;
  final ConvexObject _args;
  final T Function(ConvexValue) _decode;

  Future<T> fetch() => _invoke(() => _transport.query(_name, _args), _decode);

  Stream<T> watch() =>
      _watchDecoded(() => _transport.subscribe(_name, _args), _decode);

  StampedConvexQuery<T> stampedOn(StampedConvexTransport transport) =>
      StampedConvexQuery._(transport, this);

  /// Watches [queries] together: each update holds every query's value, in
  /// the order given, all from one server state. Queries watched one by one
  /// can each answer from a different state. The queries share a transport.
  static Stream<List<Object?>> watchTogether(
    List<ConvexQuery<Object?>> queries,
  ) {
    final watched = List.of(queries);
    final transport = watched.first._transport;
    if (watched.any((query) => !identical(query._transport, transport))) {
      throw ArgumentError('Queries watched together share one transport.');
    }
    return _watchDecoded(
      () => transport.subscribeTogether([
        for (final query in watched) (query._name, query._args),
      ]),
      (values) => [
        for (final (index, value) in values.indexed)
          watched[index]._decode(value),
      ],
    );
  }
}

final class StampedConvexQuery<T> {
  const StampedConvexQuery._(this._transport, this._query);

  final StampedConvexTransport _transport;
  final ConvexQuery<T> _query;

  Future<Stamped<T>> fetch() async => _decodeStamped(
    await _transport.queryStamped(_query._name, _query._args),
    _query._decode,
  );

  Stream<Stamped<T>> watch() => _decodeEachStamped(
    _transport.subscribeStamped(_query._name, _query._args),
    _query._decode,
  );

  static Stream<Stamped<List<Object?>>> watchTogether(
    StampedConvexTransport transport,
    List<ConvexQuery<Object?>> queries,
  ) {
    final watched = List.of(queries);
    return _decodeEachStamped(
      transport.subscribeTogetherStamped([
        for (final query in watched) (query._name, query._args),
      ]),
      (values) => [
        for (final (index, value) in values.indexed)
          watched[index]._decode(value),
      ],
    );
  }
}

final class ConvexMutation<T> {
  const ConvexMutation({
    required ConvexTransport transport,
    required String name,
    required ConvexObject args,
    required T Function(ConvexValue) decode,
  }) : _transport = transport,
       _name = name,
       _args = args,
       _decode = decode;

  final ConvexTransport _transport;
  final String _name;
  final ConvexObject _args;
  final T Function(ConvexValue) _decode;

  Future<T> run() => _invoke(() => _transport.mutation(_name, _args), _decode);

  StampedConvexMutation<T> stampedOn(StampedConvexTransport transport) =>
      StampedConvexMutation._(transport, this);
}

final class StampedConvexMutation<T> {
  const StampedConvexMutation._(this._transport, this._mutation);

  final StampedConvexTransport _transport;
  final ConvexMutation<T> _mutation;

  Future<Stamped<T>> run() async => _decodeStamped(
    await _transport.mutationStamped(_mutation._name, _mutation._args),
    _mutation._decode,
  );
}

Stamped<T> _decodeStamped<V, T>(Stamped<V> stamped, T Function(V) decode) =>
    switch (stamped) {
      StampedValue(:final value, :final stamp) => StampedValue(
        decode(value),
        stamp,
      ),
      StampedError(:final error, :final stamp) => StampedError(error, stamp),
    };

Stream<Stamped<T>> _decodeEachStamped<V, T>(
  Stream<Stamped<V>> stamped,
  T Function(V) decode,
) {
  late final StreamController<Stamped<T>> controller;
  StreamSubscription<Stamped<V>>? subscription;
  var active = false;

  void end(Object error, StackTrace stackTrace) {
    if (!active) return;
    active = false;
    controller.addError(error, stackTrace);
    subscription?.cancel();
    controller.close();
  }

  controller = StreamController<Stamped<T>>(
    onListen: () {
      active = true;
      subscription = stamped.listen(
        (each) {
          if (!active) return;
          try {
            controller.add(_decodeStamped(each, decode));
          } catch (error, stackTrace) {
            end(error, stackTrace);
          }
        },
        onError: end,
        onDone: () {
          if (!active) return;
          active = false;
          controller.close();
        },
      );
    },
    onCancel: () {
      active = false;
      return subscription?.cancel();
    },
  );
  return controller.stream;
}

/// What [subscribe] delivers, each value through [decode]. A function error
/// is passed on and the watch goes on; any other error, or a value that
/// can't be decoded, ends it.
Stream<T> _watchDecoded<V, T>(
  Stream<V> Function() subscribe,
  T Function(V) decode,
) {
  late final StreamController<T> controller;
  StreamSubscription<V>? subscription;
  var active = false;

  controller = StreamController<T>(
    onListen: () {
      active = true;
      subscription = subscribe().listen(
        (value) {
          if (!active) return;
          try {
            controller.add(decode(value));
          } catch (error, stackTrace) {
            active = false;
            controller.addError(error, stackTrace);
            subscription?.cancel();
            controller.close();
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          if (!active) return;
          if (error is ConvexTransportError) {
            controller.addError(
              ConvexFunctionException.fromTransport(error),
              stackTrace,
            );
            return;
          }
          active = false;
          controller.addError(error, stackTrace);
          subscription?.cancel();
          controller.close();
        },
        onDone: () {
          if (!active) return;
          active = false;
          controller.close();
        },
      );
    },
    onCancel: () {
      active = false;
      return subscription?.cancel();
    },
  );
  return controller.stream;
}

Future<T> _invoke<T>(
  Future<ConvexValue> Function() invoke,
  T Function(ConvexValue) decode,
) async {
  try {
    return decode(await invoke());
  } on ConvexTransportError catch (error) {
    throw ConvexFunctionException.fromTransport(error);
  }
}

abstract interface class IcarusConvexApi {
  factory IcarusConvexApi(ConvexTransport transport) = _IcarusConvexApi;
  CommunityModule get community;
  ElementsModule get elements;
  FoldersModule get folders;
  HealthModule get health;
  ImagesModule get images;
  InvitesModule get invites;
  LineupsModule get lineups;
  OpsModule get ops;
  PageModule get page;
  PagesModule get pages;
  PresenceModule get presence;
  SharesModule get shares;
  StrategiesModule get strategies;
  StrategyModule get strategy;
  UsersModule get users;
}

final class _IcarusConvexApi implements IcarusConvexApi {
  _IcarusConvexApi(ConvexTransport transport)
    : community = _CommunityModule(transport),
      elements = _ElementsModule(transport),
      folders = _FoldersModule(transport),
      health = _HealthModule(transport),
      images = _ImagesModule(transport),
      invites = _InvitesModule(transport),
      lineups = _LineupsModule(transport),
      ops = _OpsModule(transport),
      page = _PageModule(transport),
      pages = _PagesModule(transport),
      presence = _PresenceModule(transport),
      shares = _SharesModule(transport),
      strategies = _StrategiesModule(transport),
      strategy = _StrategyModule(transport),
      users = _UsersModule(transport);
  @override
  final CommunityModule community;
  @override
  final ElementsModule elements;
  @override
  final FoldersModule folders;
  @override
  final HealthModule health;
  @override
  final ImagesModule images;
  @override
  final InvitesModule invites;
  @override
  final LineupsModule lineups;
  @override
  final OpsModule ops;
  @override
  final PageModule page;
  @override
  final PagesModule pages;
  @override
  final PresenceModule presence;
  @override
  final SharesModule shares;
  @override
  final StrategiesModule strategies;
  @override
  final StrategyModule strategy;
  @override
  final UsersModule users;
}

abstract interface class CommunityModule {
  Future<ConvexValue> copyPost({
    required double clientProtocolVersion,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required String postPublicId,
    required String publicId,
  });
  ConvexMutation<ConvexValue> copyPostMutation({
    required double clientProtocolVersion,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required String postPublicId,
    required String publicId,
  });
  ConvexQuery<CommunityGetPostResult?> getPost({required String postPublicId});
  ConvexQuery<CommunityGetPostPreviewResult> getPostPreview({
    required String strategyPublicId,
  });
  ConvexQuery<List<CommunityGetReportsResultItem>> getReports({
    required String postPublicId,
  });
  ConvexQuery<CommunityGetSourceChangedResult> getSourceChanged({
    required String postPublicId,
  });
  ConvexQuery<CommunityGetViewerResult> getViewer();
  ConvexQuery<List<CommunityListForReviewResultItem>> listForReview();
  ConvexQuery<List<CommunityListMineResultItem>> listMine();
  ConvexQuery<List<CommunityListMyCopiesResultItem>> listMyCopies();
  ConvexQuery<List<String>> listMyStars();
  ConvexQuery<List<CommunityListPostableResultItem>> listPostable();
  ConvexQuery<CommunityListPostsResult> listPosts({
    ConvexOptional<List<String>> agentTypes = const ConvexOptional.absent(),
    ConvexOptional<String> cursor = const ConvexOptional.absent(),
    ConvexOptional<String> mapData = const ConvexOptional.absent(),
    ConvexOptional<CommunityListPostsArgsSide> side =
        const ConvexOptional.absent(),
    required CommunityListPostsArgsSort sort,
    ConvexOptional<String> text = const ConvexOptional.absent(),
  });
  ConvexQuery<CommunityListPostsResult> listStarred({
    ConvexOptional<List<String>> agentTypes = const ConvexOptional.absent(),
    ConvexOptional<String> cursor = const ConvexOptional.absent(),
    ConvexOptional<String> mapData = const ConvexOptional.absent(),
    ConvexOptional<CommunityListPostsArgsSide> side =
        const ConvexOptional.absent(),
    ConvexOptional<String> text = const ConvexOptional.absent(),
  });
  Future<CommunityPublishResult> publish({
    required double clientProtocolVersion,
    required String postPublicId,
    required String strategyPublicId,
    required String title,
  });
  ConvexMutation<CommunityPublishResult> publishMutation({
    required double clientProtocolVersion,
    required String postPublicId,
    required String strategyPublicId,
    required String title,
  });
  Future<CommunityReportResult> report({
    required double clientProtocolVersion,
    ConvexOptional<String> note = const ConvexOptional.absent(),
    required String postPublicId,
    required CommunityGetReportsResultItemReason reason,
  });
  ConvexMutation<CommunityReportResult> reportMutation({
    required double clientProtocolVersion,
    ConvexOptional<String> note = const ConvexOptional.absent(),
    required String postPublicId,
    required CommunityGetReportsResultItemReason reason,
  });
  Future<CommunityReportResult> review({
    required double clientProtocolVersion,
    required CommunityReviewArgsDecision decision,
    required String postPublicId,
  });
  ConvexMutation<CommunityReportResult> reviewMutation({
    required double clientProtocolVersion,
    required CommunityReviewArgsDecision decision,
    required String postPublicId,
  });
  Future<CommunityReportResult> setStar({
    required double clientProtocolVersion,
    required String postPublicId,
    required bool starred,
  });
  ConvexMutation<CommunityReportResult> setStarMutation({
    required double clientProtocolVersion,
    required String postPublicId,
    required bool starred,
  });
  Future<CommunityReportResult> takeDown({
    required double clientProtocolVersion,
    required String postPublicId,
  });
  ConvexMutation<CommunityReportResult> takeDownMutation({
    required double clientProtocolVersion,
    required String postPublicId,
  });
  Future<CommunityReportResult> updatePost({
    required double clientProtocolVersion,
    required String postPublicId,
    ConvexOptional<bool> refresh = const ConvexOptional.absent(),
    ConvexOptional<String> title = const ConvexOptional.absent(),
  });
  ConvexMutation<CommunityReportResult> updatePostMutation({
    required double clientProtocolVersion,
    required String postPublicId,
    ConvexOptional<bool> refresh = const ConvexOptional.absent(),
    ConvexOptional<String> title = const ConvexOptional.absent(),
  });
}

final class _CommunityModule implements CommunityModule {
  const _CommunityModule(this._transport);
  final ConvexTransport _transport;
  @override
  Future<ConvexValue> copyPost({
    required double clientProtocolVersion,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required String postPublicId,
    required String publicId,
  }) => copyPostMutation(
    clientProtocolVersion: clientProtocolVersion,
    folderPublicId: folderPublicId,
    postPublicId: postPublicId,
    publicId: publicId,
  ).run();
  @override
  ConvexMutation<ConvexValue> copyPostMutation({
    required double clientProtocolVersion,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required String postPublicId,
    required String publicId,
  }) {
    final args = encodeCommunityCopyPostArgs(
      clientProtocolVersion: clientProtocolVersion,
      folderPublicId: folderPublicId,
      postPublicId: postPublicId,
      publicId: publicId,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'community:copyPost',
      args: args,
      decode: decodeCommunityCopyPostResult,
    );
  }

  @override
  ConvexQuery<CommunityGetPostResult?> getPost({required String postPublicId}) {
    final args = encodeCommunityGetPostArgs(postPublicId: postPublicId);
    return ConvexQuery(
      transport: _transport,
      name: 'community:getPost',
      args: args,
      decode: decodeCommunityGetPostResult,
    );
  }

  @override
  ConvexQuery<CommunityGetPostPreviewResult> getPostPreview({
    required String strategyPublicId,
  }) {
    final args = encodeCommunityGetPostPreviewArgs(
      strategyPublicId: strategyPublicId,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'community:getPostPreview',
      args: args,
      decode: decodeCommunityGetPostPreviewResult,
    );
  }

  @override
  ConvexQuery<List<CommunityGetReportsResultItem>> getReports({
    required String postPublicId,
  }) {
    final args = encodeCommunityGetReportsArgs(postPublicId: postPublicId);
    return ConvexQuery(
      transport: _transport,
      name: 'community:getReports',
      args: args,
      decode: decodeCommunityGetReportsResult,
    );
  }

  @override
  ConvexQuery<CommunityGetSourceChangedResult> getSourceChanged({
    required String postPublicId,
  }) {
    final args = encodeCommunityGetSourceChangedArgs(
      postPublicId: postPublicId,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'community:getSourceChanged',
      args: args,
      decode: decodeCommunityGetSourceChangedResult,
    );
  }

  @override
  ConvexQuery<CommunityGetViewerResult> getViewer() {
    final args = encodeCommunityGetViewerArgs();
    return ConvexQuery(
      transport: _transport,
      name: 'community:getViewer',
      args: args,
      decode: decodeCommunityGetViewerResult,
    );
  }

  @override
  ConvexQuery<List<CommunityListForReviewResultItem>> listForReview() {
    final args = encodeCommunityListForReviewArgs();
    return ConvexQuery(
      transport: _transport,
      name: 'community:listForReview',
      args: args,
      decode: decodeCommunityListForReviewResult,
    );
  }

  @override
  ConvexQuery<List<CommunityListMineResultItem>> listMine() {
    final args = encodeCommunityListMineArgs();
    return ConvexQuery(
      transport: _transport,
      name: 'community:listMine',
      args: args,
      decode: decodeCommunityListMineResult,
    );
  }

  @override
  ConvexQuery<List<CommunityListMyCopiesResultItem>> listMyCopies() {
    final args = encodeCommunityListMyCopiesArgs();
    return ConvexQuery(
      transport: _transport,
      name: 'community:listMyCopies',
      args: args,
      decode: decodeCommunityListMyCopiesResult,
    );
  }

  @override
  ConvexQuery<List<String>> listMyStars() {
    final args = encodeCommunityListMyStarsArgs();
    return ConvexQuery(
      transport: _transport,
      name: 'community:listMyStars',
      args: args,
      decode: decodeCommunityListMyStarsResult,
    );
  }

  @override
  ConvexQuery<List<CommunityListPostableResultItem>> listPostable() {
    final args = encodeCommunityListPostableArgs();
    return ConvexQuery(
      transport: _transport,
      name: 'community:listPostable',
      args: args,
      decode: decodeCommunityListPostableResult,
    );
  }

  @override
  ConvexQuery<CommunityListPostsResult> listPosts({
    ConvexOptional<List<String>> agentTypes = const ConvexOptional.absent(),
    ConvexOptional<String> cursor = const ConvexOptional.absent(),
    ConvexOptional<String> mapData = const ConvexOptional.absent(),
    ConvexOptional<CommunityListPostsArgsSide> side =
        const ConvexOptional.absent(),
    required CommunityListPostsArgsSort sort,
    ConvexOptional<String> text = const ConvexOptional.absent(),
  }) {
    final args = encodeCommunityListPostsArgs(
      agentTypes: agentTypes,
      cursor: cursor,
      mapData: mapData,
      side: side,
      sort: sort,
      text: text,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'community:listPosts',
      args: args,
      decode: decodeCommunityListPostsResult,
    );
  }

  @override
  ConvexQuery<CommunityListPostsResult> listStarred({
    ConvexOptional<List<String>> agentTypes = const ConvexOptional.absent(),
    ConvexOptional<String> cursor = const ConvexOptional.absent(),
    ConvexOptional<String> mapData = const ConvexOptional.absent(),
    ConvexOptional<CommunityListPostsArgsSide> side =
        const ConvexOptional.absent(),
    ConvexOptional<String> text = const ConvexOptional.absent(),
  }) {
    final args = encodeCommunityListStarredArgs(
      agentTypes: agentTypes,
      cursor: cursor,
      mapData: mapData,
      side: side,
      text: text,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'community:listStarred',
      args: args,
      decode: decodeCommunityListStarredResult,
    );
  }

  @override
  Future<CommunityPublishResult> publish({
    required double clientProtocolVersion,
    required String postPublicId,
    required String strategyPublicId,
    required String title,
  }) => publishMutation(
    clientProtocolVersion: clientProtocolVersion,
    postPublicId: postPublicId,
    strategyPublicId: strategyPublicId,
    title: title,
  ).run();
  @override
  ConvexMutation<CommunityPublishResult> publishMutation({
    required double clientProtocolVersion,
    required String postPublicId,
    required String strategyPublicId,
    required String title,
  }) {
    final args = encodeCommunityPublishArgs(
      clientProtocolVersion: clientProtocolVersion,
      postPublicId: postPublicId,
      strategyPublicId: strategyPublicId,
      title: title,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'community:publish',
      args: args,
      decode: decodeCommunityPublishResult,
    );
  }

  @override
  Future<CommunityReportResult> report({
    required double clientProtocolVersion,
    ConvexOptional<String> note = const ConvexOptional.absent(),
    required String postPublicId,
    required CommunityGetReportsResultItemReason reason,
  }) => reportMutation(
    clientProtocolVersion: clientProtocolVersion,
    note: note,
    postPublicId: postPublicId,
    reason: reason,
  ).run();
  @override
  ConvexMutation<CommunityReportResult> reportMutation({
    required double clientProtocolVersion,
    ConvexOptional<String> note = const ConvexOptional.absent(),
    required String postPublicId,
    required CommunityGetReportsResultItemReason reason,
  }) {
    final args = encodeCommunityReportArgs(
      clientProtocolVersion: clientProtocolVersion,
      note: note,
      postPublicId: postPublicId,
      reason: reason,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'community:report',
      args: args,
      decode: decodeCommunityReportResult,
    );
  }

  @override
  Future<CommunityReportResult> review({
    required double clientProtocolVersion,
    required CommunityReviewArgsDecision decision,
    required String postPublicId,
  }) => reviewMutation(
    clientProtocolVersion: clientProtocolVersion,
    decision: decision,
    postPublicId: postPublicId,
  ).run();
  @override
  ConvexMutation<CommunityReportResult> reviewMutation({
    required double clientProtocolVersion,
    required CommunityReviewArgsDecision decision,
    required String postPublicId,
  }) {
    final args = encodeCommunityReviewArgs(
      clientProtocolVersion: clientProtocolVersion,
      decision: decision,
      postPublicId: postPublicId,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'community:review',
      args: args,
      decode: decodeCommunityReviewResult,
    );
  }

  @override
  Future<CommunityReportResult> setStar({
    required double clientProtocolVersion,
    required String postPublicId,
    required bool starred,
  }) => setStarMutation(
    clientProtocolVersion: clientProtocolVersion,
    postPublicId: postPublicId,
    starred: starred,
  ).run();
  @override
  ConvexMutation<CommunityReportResult> setStarMutation({
    required double clientProtocolVersion,
    required String postPublicId,
    required bool starred,
  }) {
    final args = encodeCommunitySetStarArgs(
      clientProtocolVersion: clientProtocolVersion,
      postPublicId: postPublicId,
      starred: starred,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'community:setStar',
      args: args,
      decode: decodeCommunitySetStarResult,
    );
  }

  @override
  Future<CommunityReportResult> takeDown({
    required double clientProtocolVersion,
    required String postPublicId,
  }) => takeDownMutation(
    clientProtocolVersion: clientProtocolVersion,
    postPublicId: postPublicId,
  ).run();
  @override
  ConvexMutation<CommunityReportResult> takeDownMutation({
    required double clientProtocolVersion,
    required String postPublicId,
  }) {
    final args = encodeCommunityTakeDownArgs(
      clientProtocolVersion: clientProtocolVersion,
      postPublicId: postPublicId,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'community:takeDown',
      args: args,
      decode: decodeCommunityTakeDownResult,
    );
  }

  @override
  Future<CommunityReportResult> updatePost({
    required double clientProtocolVersion,
    required String postPublicId,
    ConvexOptional<bool> refresh = const ConvexOptional.absent(),
    ConvexOptional<String> title = const ConvexOptional.absent(),
  }) => updatePostMutation(
    clientProtocolVersion: clientProtocolVersion,
    postPublicId: postPublicId,
    refresh: refresh,
    title: title,
  ).run();
  @override
  ConvexMutation<CommunityReportResult> updatePostMutation({
    required double clientProtocolVersion,
    required String postPublicId,
    ConvexOptional<bool> refresh = const ConvexOptional.absent(),
    ConvexOptional<String> title = const ConvexOptional.absent(),
  }) {
    final args = encodeCommunityUpdatePostArgs(
      clientProtocolVersion: clientProtocolVersion,
      postPublicId: postPublicId,
      refresh: refresh,
      title: title,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'community:updatePost',
      args: args,
      decode: decodeCommunityUpdatePostResult,
    );
  }
}

abstract interface class ElementsModule {
  ConvexQuery<List<ElementsListForPageResultItem>> listForPage({
    required double clientProtocolVersion,
    ConvexOptional<double> elementFieldLevel = const ConvexOptional.absent(),
    required String pagePublicId,
    required String strategyPublicId,
  });
  ConvexQuery<List<ElementsListForPageResultItem>> listForStrategy({
    required double clientProtocolVersion,
    ConvexOptional<double> elementFieldLevel = const ConvexOptional.absent(),
    required String strategyPublicId,
  });
}

final class _ElementsModule implements ElementsModule {
  const _ElementsModule(this._transport);
  final ConvexTransport _transport;
  @override
  ConvexQuery<List<ElementsListForPageResultItem>> listForPage({
    required double clientProtocolVersion,
    ConvexOptional<double> elementFieldLevel = const ConvexOptional.absent(),
    required String pagePublicId,
    required String strategyPublicId,
  }) {
    final args = encodeElementsListForPageArgs(
      clientProtocolVersion: clientProtocolVersion,
      elementFieldLevel: elementFieldLevel,
      pagePublicId: pagePublicId,
      strategyPublicId: strategyPublicId,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'elements:listForPage',
      args: args,
      decode: decodeElementsListForPageResult,
    );
  }

  @override
  ConvexQuery<List<ElementsListForPageResultItem>> listForStrategy({
    required double clientProtocolVersion,
    ConvexOptional<double> elementFieldLevel = const ConvexOptional.absent(),
    required String strategyPublicId,
  }) {
    final args = encodeElementsListForStrategyArgs(
      clientProtocolVersion: clientProtocolVersion,
      elementFieldLevel: elementFieldLevel,
      strategyPublicId: strategyPublicId,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'elements:listForStrategy',
      args: args,
      decode: decodeElementsListForStrategyResult,
    );
  }
}

abstract interface class FoldersModule {
  Future<ConvexValue> create({
    required double clientProtocolVersion,
    ConvexOptional<String> color = const ConvexOptional.absent(),
    ConvexOptional<double> customColorValue = const ConvexOptional.absent(),
    ConvexOptional<double> iconCodePoint = const ConvexOptional.absent(),
    ConvexOptional<String> iconFontFamily = const ConvexOptional.absent(),
    ConvexOptional<String> iconFontPackage = const ConvexOptional.absent(),
    ConvexOptional<double> iconId = const ConvexOptional.absent(),
    required String name,
    ConvexOptional<String> parentFolderPublicId = const ConvexOptional.absent(),
    required String publicId,
  });
  ConvexMutation<ConvexValue> createMutation({
    required double clientProtocolVersion,
    ConvexOptional<String> color = const ConvexOptional.absent(),
    ConvexOptional<double> customColorValue = const ConvexOptional.absent(),
    ConvexOptional<double> iconCodePoint = const ConvexOptional.absent(),
    ConvexOptional<String> iconFontFamily = const ConvexOptional.absent(),
    ConvexOptional<String> iconFontPackage = const ConvexOptional.absent(),
    ConvexOptional<double> iconId = const ConvexOptional.absent(),
    required String name,
    ConvexOptional<String> parentFolderPublicId = const ConvexOptional.absent(),
    required String publicId,
  });
  Future<CommunityReportResult> delete({
    required double clientProtocolVersion,
    required String folderPublicId,
    ConvexOptional<String> withinFolderPublicId = const ConvexOptional.absent(),
  });
  ConvexMutation<CommunityReportResult> deleteMutation({
    required double clientProtocolVersion,
    required String folderPublicId,
    ConvexOptional<String> withinFolderPublicId = const ConvexOptional.absent(),
  });
  ConvexQuery<List<FoldersListTreeResultItem>> listTree({
    ConvexOptional<bool> includeNewestEditAt = const ConvexOptional.absent(),
    ConvexOptional<FoldersListTreeArgsScope> scope =
        const ConvexOptional.absent(),
  });
  Future<CommunityReportResult> move({
    required double clientProtocolVersion,
    required String folderPublicId,
    ConvexOptional<String> parentFolderPublicId = const ConvexOptional.absent(),
  });
  ConvexMutation<CommunityReportResult> moveMutation({
    required double clientProtocolVersion,
    required String folderPublicId,
    ConvexOptional<String> parentFolderPublicId = const ConvexOptional.absent(),
  });
  Future<CommunityReportResult> update({
    ConvexOptional<bool> clearCustomColorValue = const ConvexOptional.absent(),
    ConvexOptional<bool> clearIconFontFamily = const ConvexOptional.absent(),
    ConvexOptional<bool> clearIconFontPackage = const ConvexOptional.absent(),
    required double clientProtocolVersion,
    ConvexOptional<String> color = const ConvexOptional.absent(),
    ConvexOptional<double> customColorValue = const ConvexOptional.absent(),
    required String folderPublicId,
    ConvexOptional<double> iconCodePoint = const ConvexOptional.absent(),
    ConvexOptional<String> iconFontFamily = const ConvexOptional.absent(),
    ConvexOptional<String> iconFontPackage = const ConvexOptional.absent(),
    ConvexOptional<double> iconId = const ConvexOptional.absent(),
    ConvexOptional<String> name = const ConvexOptional.absent(),
  });
  ConvexMutation<CommunityReportResult> updateMutation({
    ConvexOptional<bool> clearCustomColorValue = const ConvexOptional.absent(),
    ConvexOptional<bool> clearIconFontFamily = const ConvexOptional.absent(),
    ConvexOptional<bool> clearIconFontPackage = const ConvexOptional.absent(),
    required double clientProtocolVersion,
    ConvexOptional<String> color = const ConvexOptional.absent(),
    ConvexOptional<double> customColorValue = const ConvexOptional.absent(),
    required String folderPublicId,
    ConvexOptional<double> iconCodePoint = const ConvexOptional.absent(),
    ConvexOptional<String> iconFontFamily = const ConvexOptional.absent(),
    ConvexOptional<String> iconFontPackage = const ConvexOptional.absent(),
    ConvexOptional<double> iconId = const ConvexOptional.absent(),
    ConvexOptional<String> name = const ConvexOptional.absent(),
  });
}

final class _FoldersModule implements FoldersModule {
  const _FoldersModule(this._transport);
  final ConvexTransport _transport;
  @override
  Future<ConvexValue> create({
    required double clientProtocolVersion,
    ConvexOptional<String> color = const ConvexOptional.absent(),
    ConvexOptional<double> customColorValue = const ConvexOptional.absent(),
    ConvexOptional<double> iconCodePoint = const ConvexOptional.absent(),
    ConvexOptional<String> iconFontFamily = const ConvexOptional.absent(),
    ConvexOptional<String> iconFontPackage = const ConvexOptional.absent(),
    ConvexOptional<double> iconId = const ConvexOptional.absent(),
    required String name,
    ConvexOptional<String> parentFolderPublicId = const ConvexOptional.absent(),
    required String publicId,
  }) => createMutation(
    clientProtocolVersion: clientProtocolVersion,
    color: color,
    customColorValue: customColorValue,
    iconCodePoint: iconCodePoint,
    iconFontFamily: iconFontFamily,
    iconFontPackage: iconFontPackage,
    iconId: iconId,
    name: name,
    parentFolderPublicId: parentFolderPublicId,
    publicId: publicId,
  ).run();
  @override
  ConvexMutation<ConvexValue> createMutation({
    required double clientProtocolVersion,
    ConvexOptional<String> color = const ConvexOptional.absent(),
    ConvexOptional<double> customColorValue = const ConvexOptional.absent(),
    ConvexOptional<double> iconCodePoint = const ConvexOptional.absent(),
    ConvexOptional<String> iconFontFamily = const ConvexOptional.absent(),
    ConvexOptional<String> iconFontPackage = const ConvexOptional.absent(),
    ConvexOptional<double> iconId = const ConvexOptional.absent(),
    required String name,
    ConvexOptional<String> parentFolderPublicId = const ConvexOptional.absent(),
    required String publicId,
  }) {
    final args = encodeFoldersCreateArgs(
      clientProtocolVersion: clientProtocolVersion,
      color: color,
      customColorValue: customColorValue,
      iconCodePoint: iconCodePoint,
      iconFontFamily: iconFontFamily,
      iconFontPackage: iconFontPackage,
      iconId: iconId,
      name: name,
      parentFolderPublicId: parentFolderPublicId,
      publicId: publicId,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'folders:create',
      args: args,
      decode: decodeFoldersCreateResult,
    );
  }

  @override
  Future<CommunityReportResult> delete({
    required double clientProtocolVersion,
    required String folderPublicId,
    ConvexOptional<String> withinFolderPublicId = const ConvexOptional.absent(),
  }) => deleteMutation(
    clientProtocolVersion: clientProtocolVersion,
    folderPublicId: folderPublicId,
    withinFolderPublicId: withinFolderPublicId,
  ).run();
  @override
  ConvexMutation<CommunityReportResult> deleteMutation({
    required double clientProtocolVersion,
    required String folderPublicId,
    ConvexOptional<String> withinFolderPublicId = const ConvexOptional.absent(),
  }) {
    final args = encodeFoldersDeleteArgs(
      clientProtocolVersion: clientProtocolVersion,
      folderPublicId: folderPublicId,
      withinFolderPublicId: withinFolderPublicId,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'folders:delete',
      args: args,
      decode: decodeFoldersDeleteResult,
    );
  }

  @override
  ConvexQuery<List<FoldersListTreeResultItem>> listTree({
    ConvexOptional<bool> includeNewestEditAt = const ConvexOptional.absent(),
    ConvexOptional<FoldersListTreeArgsScope> scope =
        const ConvexOptional.absent(),
  }) {
    final args = encodeFoldersListTreeArgs(
      includeNewestEditAt: includeNewestEditAt,
      scope: scope,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'folders:listTree',
      args: args,
      decode: decodeFoldersListTreeResult,
    );
  }

  @override
  Future<CommunityReportResult> move({
    required double clientProtocolVersion,
    required String folderPublicId,
    ConvexOptional<String> parentFolderPublicId = const ConvexOptional.absent(),
  }) => moveMutation(
    clientProtocolVersion: clientProtocolVersion,
    folderPublicId: folderPublicId,
    parentFolderPublicId: parentFolderPublicId,
  ).run();
  @override
  ConvexMutation<CommunityReportResult> moveMutation({
    required double clientProtocolVersion,
    required String folderPublicId,
    ConvexOptional<String> parentFolderPublicId = const ConvexOptional.absent(),
  }) {
    final args = encodeFoldersMoveArgs(
      clientProtocolVersion: clientProtocolVersion,
      folderPublicId: folderPublicId,
      parentFolderPublicId: parentFolderPublicId,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'folders:move',
      args: args,
      decode: decodeFoldersMoveResult,
    );
  }

  @override
  Future<CommunityReportResult> update({
    ConvexOptional<bool> clearCustomColorValue = const ConvexOptional.absent(),
    ConvexOptional<bool> clearIconFontFamily = const ConvexOptional.absent(),
    ConvexOptional<bool> clearIconFontPackage = const ConvexOptional.absent(),
    required double clientProtocolVersion,
    ConvexOptional<String> color = const ConvexOptional.absent(),
    ConvexOptional<double> customColorValue = const ConvexOptional.absent(),
    required String folderPublicId,
    ConvexOptional<double> iconCodePoint = const ConvexOptional.absent(),
    ConvexOptional<String> iconFontFamily = const ConvexOptional.absent(),
    ConvexOptional<String> iconFontPackage = const ConvexOptional.absent(),
    ConvexOptional<double> iconId = const ConvexOptional.absent(),
    ConvexOptional<String> name = const ConvexOptional.absent(),
  }) => updateMutation(
    clearCustomColorValue: clearCustomColorValue,
    clearIconFontFamily: clearIconFontFamily,
    clearIconFontPackage: clearIconFontPackage,
    clientProtocolVersion: clientProtocolVersion,
    color: color,
    customColorValue: customColorValue,
    folderPublicId: folderPublicId,
    iconCodePoint: iconCodePoint,
    iconFontFamily: iconFontFamily,
    iconFontPackage: iconFontPackage,
    iconId: iconId,
    name: name,
  ).run();
  @override
  ConvexMutation<CommunityReportResult> updateMutation({
    ConvexOptional<bool> clearCustomColorValue = const ConvexOptional.absent(),
    ConvexOptional<bool> clearIconFontFamily = const ConvexOptional.absent(),
    ConvexOptional<bool> clearIconFontPackage = const ConvexOptional.absent(),
    required double clientProtocolVersion,
    ConvexOptional<String> color = const ConvexOptional.absent(),
    ConvexOptional<double> customColorValue = const ConvexOptional.absent(),
    required String folderPublicId,
    ConvexOptional<double> iconCodePoint = const ConvexOptional.absent(),
    ConvexOptional<String> iconFontFamily = const ConvexOptional.absent(),
    ConvexOptional<String> iconFontPackage = const ConvexOptional.absent(),
    ConvexOptional<double> iconId = const ConvexOptional.absent(),
    ConvexOptional<String> name = const ConvexOptional.absent(),
  }) {
    final args = encodeFoldersUpdateArgs(
      clearCustomColorValue: clearCustomColorValue,
      clearIconFontFamily: clearIconFontFamily,
      clearIconFontPackage: clearIconFontPackage,
      clientProtocolVersion: clientProtocolVersion,
      color: color,
      customColorValue: customColorValue,
      folderPublicId: folderPublicId,
      iconCodePoint: iconCodePoint,
      iconFontFamily: iconFontFamily,
      iconFontPackage: iconFontPackage,
      iconId: iconId,
      name: name,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'folders:update',
      args: args,
      decode: decodeFoldersUpdateResult,
    );
  }
}

abstract interface class HealthModule {
  ConvexQuery<HealthPingResult> ping({
    ConvexOptional<double> clientProtocolVersion =
        const ConvexOptional.absent(),
  });
}

final class _HealthModule implements HealthModule {
  const _HealthModule(this._transport);
  final ConvexTransport _transport;
  @override
  ConvexQuery<HealthPingResult> ping({
    ConvexOptional<double> clientProtocolVersion =
        const ConvexOptional.absent(),
  }) {
    final args = encodeHealthPingArgs(
      clientProtocolVersion: clientProtocolVersion,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'health:ping',
      args: args,
      decode: decodeHealthPingResult,
    );
  }
}

abstract interface class ImagesModule {
  Future<ImagesCompleteUploadResult> completeUpload({
    required String assetPublicId,
    ConvexOptional<double> byteSize = const ConvexOptional.absent(),
    required double clientProtocolVersion,
    ConvexOptional<String> etag = const ConvexOptional.absent(),
    ConvexOptional<String> fileExtension = const ConvexOptional.absent(),
    ConvexOptional<double> height = const ConvexOptional.absent(),
    ConvexOptional<String> mimeType = const ConvexOptional.absent(),
    ConvexOptional<String> objectKey = const ConvexOptional.absent(),
    ConvexOptional<ImagesCompleteUploadArgsProvider> provider =
        const ConvexOptional.absent(),
    ConvexOptional<String> storageId = const ConvexOptional.absent(),
    required String strategyPublicId,
    ConvexOptional<String> uploadId = const ConvexOptional.absent(),
    ConvexOptional<double> width = const ConvexOptional.absent(),
  });
  Future<CommunityReportResult> deleteAssetRef({
    required String assetPublicId,
    required double clientProtocolVersion,
    required String strategyPublicId,
  });
  Future<ImagesGenerateUploadUrlResult> generateUploadUrl({
    required String assetPublicId,
    ConvexOptional<double> byteSize = const ConvexOptional.absent(),
    required double clientProtocolVersion,
    required String fileExtension,
    ConvexOptional<double> height = const ConvexOptional.absent(),
    required String mimeType,
    required String strategyPublicId,
    ConvexOptional<double> width = const ConvexOptional.absent(),
  });
  ConvexQuery<ImagesGetAssetUrlResult> getAssetUrl({
    required String assetPublicId,
    ConvexOptional<String> shareToken = const ConvexOptional.absent(),
    required String strategyPublicId,
  });
  ConvexQuery<List<ImagesListForStrategyResultItem>> listForStrategy({
    required String strategyPublicId,
  });
  ConvexQuery<List<String>?> listReferencedAssetIds({
    required List<String> assetPublicIds,
    required String strategyPublicId,
  });
}

final class _ImagesModule implements ImagesModule {
  const _ImagesModule(this._transport);
  final ConvexTransport _transport;
  @override
  Future<ImagesCompleteUploadResult> completeUpload({
    required String assetPublicId,
    ConvexOptional<double> byteSize = const ConvexOptional.absent(),
    required double clientProtocolVersion,
    ConvexOptional<String> etag = const ConvexOptional.absent(),
    ConvexOptional<String> fileExtension = const ConvexOptional.absent(),
    ConvexOptional<double> height = const ConvexOptional.absent(),
    ConvexOptional<String> mimeType = const ConvexOptional.absent(),
    ConvexOptional<String> objectKey = const ConvexOptional.absent(),
    ConvexOptional<ImagesCompleteUploadArgsProvider> provider =
        const ConvexOptional.absent(),
    ConvexOptional<String> storageId = const ConvexOptional.absent(),
    required String strategyPublicId,
    ConvexOptional<String> uploadId = const ConvexOptional.absent(),
    ConvexOptional<double> width = const ConvexOptional.absent(),
  }) {
    final args = encodeImagesCompleteUploadArgs(
      assetPublicId: assetPublicId,
      byteSize: byteSize,
      clientProtocolVersion: clientProtocolVersion,
      etag: etag,
      fileExtension: fileExtension,
      height: height,
      mimeType: mimeType,
      objectKey: objectKey,
      provider: provider,
      storageId: storageId,
      strategyPublicId: strategyPublicId,
      uploadId: uploadId,
      width: width,
    );
    return _invoke(
      () => _transport.action('images:completeUpload', args),
      decodeImagesCompleteUploadResult,
    );
  }

  @override
  Future<CommunityReportResult> deleteAssetRef({
    required String assetPublicId,
    required double clientProtocolVersion,
    required String strategyPublicId,
  }) {
    final args = encodeImagesDeleteAssetRefArgs(
      assetPublicId: assetPublicId,
      clientProtocolVersion: clientProtocolVersion,
      strategyPublicId: strategyPublicId,
    );
    return _invoke(
      () => _transport.action('images:deleteAssetRef', args),
      decodeImagesDeleteAssetRefResult,
    );
  }

  @override
  Future<ImagesGenerateUploadUrlResult> generateUploadUrl({
    required String assetPublicId,
    ConvexOptional<double> byteSize = const ConvexOptional.absent(),
    required double clientProtocolVersion,
    required String fileExtension,
    ConvexOptional<double> height = const ConvexOptional.absent(),
    required String mimeType,
    required String strategyPublicId,
    ConvexOptional<double> width = const ConvexOptional.absent(),
  }) {
    final args = encodeImagesGenerateUploadUrlArgs(
      assetPublicId: assetPublicId,
      byteSize: byteSize,
      clientProtocolVersion: clientProtocolVersion,
      fileExtension: fileExtension,
      height: height,
      mimeType: mimeType,
      strategyPublicId: strategyPublicId,
      width: width,
    );
    return _invoke(
      () => _transport.action('images:generateUploadUrl', args),
      decodeImagesGenerateUploadUrlResult,
    );
  }

  @override
  ConvexQuery<ImagesGetAssetUrlResult> getAssetUrl({
    required String assetPublicId,
    ConvexOptional<String> shareToken = const ConvexOptional.absent(),
    required String strategyPublicId,
  }) {
    final args = encodeImagesGetAssetUrlArgs(
      assetPublicId: assetPublicId,
      shareToken: shareToken,
      strategyPublicId: strategyPublicId,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'images:getAssetUrl',
      args: args,
      decode: decodeImagesGetAssetUrlResult,
    );
  }

  @override
  ConvexQuery<List<ImagesListForStrategyResultItem>> listForStrategy({
    required String strategyPublicId,
  }) {
    final args = encodeImagesListForStrategyArgs(
      strategyPublicId: strategyPublicId,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'images:listForStrategy',
      args: args,
      decode: decodeImagesListForStrategyResult,
    );
  }

  @override
  ConvexQuery<List<String>?> listReferencedAssetIds({
    required List<String> assetPublicIds,
    required String strategyPublicId,
  }) {
    final args = encodeImagesListReferencedAssetIdsArgs(
      assetPublicIds: assetPublicIds,
      strategyPublicId: strategyPublicId,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'images:listReferencedAssetIds',
      args: args,
      decode: decodeImagesListReferencedAssetIdsResult,
    );
  }
}

abstract interface class InvitesModule {
  Future<CommunityReportResult> create({
    required double clientProtocolVersion,
    ConvexOptional<double> expiresAt = const ConvexOptional.absent(),
    required InvitesCreateArgsRole role,
    required String strategyPublicId,
    required String token,
  });
  ConvexMutation<CommunityReportResult> createMutation({
    required double clientProtocolVersion,
    ConvexOptional<double> expiresAt = const ConvexOptional.absent(),
    required InvitesCreateArgsRole role,
    required String strategyPublicId,
    required String token,
  });
  ConvexQuery<ConvexValue> getValue({
    ConvexOptional<String> strategyPublicId = const ConvexOptional.absent(),
    ConvexOptional<String> token = const ConvexOptional.absent(),
  });
  Future<InvitesRedeemResult> redeem({
    required double clientProtocolVersion,
    required String token,
  });
  ConvexMutation<InvitesRedeemResult> redeemMutation({
    required double clientProtocolVersion,
    required String token,
  });
  Future<CommunityReportResult> revoke({
    required double clientProtocolVersion,
    required String strategyPublicId,
    required String token,
  });
  ConvexMutation<CommunityReportResult> revokeMutation({
    required double clientProtocolVersion,
    required String strategyPublicId,
    required String token,
  });
}

final class _InvitesModule implements InvitesModule {
  const _InvitesModule(this._transport);
  final ConvexTransport _transport;
  @override
  Future<CommunityReportResult> create({
    required double clientProtocolVersion,
    ConvexOptional<double> expiresAt = const ConvexOptional.absent(),
    required InvitesCreateArgsRole role,
    required String strategyPublicId,
    required String token,
  }) => createMutation(
    clientProtocolVersion: clientProtocolVersion,
    expiresAt: expiresAt,
    role: role,
    strategyPublicId: strategyPublicId,
    token: token,
  ).run();
  @override
  ConvexMutation<CommunityReportResult> createMutation({
    required double clientProtocolVersion,
    ConvexOptional<double> expiresAt = const ConvexOptional.absent(),
    required InvitesCreateArgsRole role,
    required String strategyPublicId,
    required String token,
  }) {
    final args = encodeInvitesCreateArgs(
      clientProtocolVersion: clientProtocolVersion,
      expiresAt: expiresAt,
      role: role,
      strategyPublicId: strategyPublicId,
      token: token,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'invites:create',
      args: args,
      decode: decodeInvitesCreateResult,
    );
  }

  @override
  ConvexQuery<ConvexValue> getValue({
    ConvexOptional<String> strategyPublicId = const ConvexOptional.absent(),
    ConvexOptional<String> token = const ConvexOptional.absent(),
  }) {
    final args = encodeInvitesGetArgs(
      strategyPublicId: strategyPublicId,
      token: token,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'invites:get',
      args: args,
      decode: decodeInvitesGetResult,
    );
  }

  @override
  Future<InvitesRedeemResult> redeem({
    required double clientProtocolVersion,
    required String token,
  }) => redeemMutation(
    clientProtocolVersion: clientProtocolVersion,
    token: token,
  ).run();
  @override
  ConvexMutation<InvitesRedeemResult> redeemMutation({
    required double clientProtocolVersion,
    required String token,
  }) {
    final args = encodeInvitesRedeemArgs(
      clientProtocolVersion: clientProtocolVersion,
      token: token,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'invites:redeem',
      args: args,
      decode: decodeInvitesRedeemResult,
    );
  }

  @override
  Future<CommunityReportResult> revoke({
    required double clientProtocolVersion,
    required String strategyPublicId,
    required String token,
  }) => revokeMutation(
    clientProtocolVersion: clientProtocolVersion,
    strategyPublicId: strategyPublicId,
    token: token,
  ).run();
  @override
  ConvexMutation<CommunityReportResult> revokeMutation({
    required double clientProtocolVersion,
    required String strategyPublicId,
    required String token,
  }) {
    final args = encodeInvitesRevokeArgs(
      clientProtocolVersion: clientProtocolVersion,
      strategyPublicId: strategyPublicId,
      token: token,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'invites:revoke',
      args: args,
      decode: decodeInvitesRevokeResult,
    );
  }
}

abstract interface class LineupsModule {
  ConvexQuery<List<LineupsListForPageResultItem>> listForPage({
    required double clientProtocolVersion,
    required String pagePublicId,
    required String strategyPublicId,
  });
  ConvexQuery<List<LineupsListForPageResultItem>> listForStrategy({
    required double clientProtocolVersion,
    required String strategyPublicId,
  });
}

final class _LineupsModule implements LineupsModule {
  const _LineupsModule(this._transport);
  final ConvexTransport _transport;
  @override
  ConvexQuery<List<LineupsListForPageResultItem>> listForPage({
    required double clientProtocolVersion,
    required String pagePublicId,
    required String strategyPublicId,
  }) {
    final args = encodeLineupsListForPageArgs(
      clientProtocolVersion: clientProtocolVersion,
      pagePublicId: pagePublicId,
      strategyPublicId: strategyPublicId,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'lineups:listForPage',
      args: args,
      decode: decodeLineupsListForPageResult,
    );
  }

  @override
  ConvexQuery<List<LineupsListForPageResultItem>> listForStrategy({
    required double clientProtocolVersion,
    required String strategyPublicId,
  }) {
    final args = encodeLineupsListForStrategyArgs(
      clientProtocolVersion: clientProtocolVersion,
      strategyPublicId: strategyPublicId,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'lineups:listForStrategy',
      args: args,
      decode: decodeLineupsListForStrategyResult,
    );
  }
}

abstract interface class OpsModule {
  Future<OpsApplyBatchResult> applyBatch({
    ConvexOptional<bool> acceptsPictureIds = const ConvexOptional.absent(),
    ConvexOptional<String> accountSubject = const ConvexOptional.absent(),
    ConvexOptional<bool> checkLineupEndDeletes = const ConvexOptional.absent(),
    ConvexOptional<bool> checkLineupLinkEnds = const ConvexOptional.absent(),
    ConvexOptional<bool> checkTrashedPageDeletes =
        const ConvexOptional.absent(),
    required String clientId,
    required double clientProtocolVersion,
    ConvexOptional<double> elementFieldLevel = const ConvexOptional.absent(),
    ConvexOptional<bool> includeWasApplied = const ConvexOptional.absent(),
    ConvexOptional<double> liveBasis = const ConvexOptional.absent(),
    required List<OpsApplyBatchArgsOpsItem> ops,
    ConvexOptional<bool> readsAccountMismatch = const ConvexOptional.absent(),
    ConvexOptional<bool> sendsLiveBasis = const ConvexOptional.absent(),
    ConvexOptional<bool> sendsLives = const ConvexOptional.absent(),
    ConvexOptional<double> strategyLife = const ConvexOptional.absent(),
    required String strategyPublicId,
  });
  ConvexMutation<OpsApplyBatchResult> applyBatchMutation({
    ConvexOptional<bool> acceptsPictureIds = const ConvexOptional.absent(),
    ConvexOptional<String> accountSubject = const ConvexOptional.absent(),
    ConvexOptional<bool> checkLineupEndDeletes = const ConvexOptional.absent(),
    ConvexOptional<bool> checkLineupLinkEnds = const ConvexOptional.absent(),
    ConvexOptional<bool> checkTrashedPageDeletes =
        const ConvexOptional.absent(),
    required String clientId,
    required double clientProtocolVersion,
    ConvexOptional<double> elementFieldLevel = const ConvexOptional.absent(),
    ConvexOptional<bool> includeWasApplied = const ConvexOptional.absent(),
    ConvexOptional<double> liveBasis = const ConvexOptional.absent(),
    required List<OpsApplyBatchArgsOpsItem> ops,
    ConvexOptional<bool> readsAccountMismatch = const ConvexOptional.absent(),
    ConvexOptional<bool> sendsLiveBasis = const ConvexOptional.absent(),
    ConvexOptional<bool> sendsLives = const ConvexOptional.absent(),
    ConvexOptional<double> strategyLife = const ConvexOptional.absent(),
    required String strategyPublicId,
  });
}

final class _OpsModule implements OpsModule {
  const _OpsModule(this._transport);
  final ConvexTransport _transport;
  @override
  Future<OpsApplyBatchResult> applyBatch({
    ConvexOptional<bool> acceptsPictureIds = const ConvexOptional.absent(),
    ConvexOptional<String> accountSubject = const ConvexOptional.absent(),
    ConvexOptional<bool> checkLineupEndDeletes = const ConvexOptional.absent(),
    ConvexOptional<bool> checkLineupLinkEnds = const ConvexOptional.absent(),
    ConvexOptional<bool> checkTrashedPageDeletes =
        const ConvexOptional.absent(),
    required String clientId,
    required double clientProtocolVersion,
    ConvexOptional<double> elementFieldLevel = const ConvexOptional.absent(),
    ConvexOptional<bool> includeWasApplied = const ConvexOptional.absent(),
    ConvexOptional<double> liveBasis = const ConvexOptional.absent(),
    required List<OpsApplyBatchArgsOpsItem> ops,
    ConvexOptional<bool> readsAccountMismatch = const ConvexOptional.absent(),
    ConvexOptional<bool> sendsLiveBasis = const ConvexOptional.absent(),
    ConvexOptional<bool> sendsLives = const ConvexOptional.absent(),
    ConvexOptional<double> strategyLife = const ConvexOptional.absent(),
    required String strategyPublicId,
  }) => applyBatchMutation(
    acceptsPictureIds: acceptsPictureIds,
    accountSubject: accountSubject,
    checkLineupEndDeletes: checkLineupEndDeletes,
    checkLineupLinkEnds: checkLineupLinkEnds,
    checkTrashedPageDeletes: checkTrashedPageDeletes,
    clientId: clientId,
    clientProtocolVersion: clientProtocolVersion,
    elementFieldLevel: elementFieldLevel,
    includeWasApplied: includeWasApplied,
    liveBasis: liveBasis,
    ops: ops,
    readsAccountMismatch: readsAccountMismatch,
    sendsLiveBasis: sendsLiveBasis,
    sendsLives: sendsLives,
    strategyLife: strategyLife,
    strategyPublicId: strategyPublicId,
  ).run();
  @override
  ConvexMutation<OpsApplyBatchResult> applyBatchMutation({
    ConvexOptional<bool> acceptsPictureIds = const ConvexOptional.absent(),
    ConvexOptional<String> accountSubject = const ConvexOptional.absent(),
    ConvexOptional<bool> checkLineupEndDeletes = const ConvexOptional.absent(),
    ConvexOptional<bool> checkLineupLinkEnds = const ConvexOptional.absent(),
    ConvexOptional<bool> checkTrashedPageDeletes =
        const ConvexOptional.absent(),
    required String clientId,
    required double clientProtocolVersion,
    ConvexOptional<double> elementFieldLevel = const ConvexOptional.absent(),
    ConvexOptional<bool> includeWasApplied = const ConvexOptional.absent(),
    ConvexOptional<double> liveBasis = const ConvexOptional.absent(),
    required List<OpsApplyBatchArgsOpsItem> ops,
    ConvexOptional<bool> readsAccountMismatch = const ConvexOptional.absent(),
    ConvexOptional<bool> sendsLiveBasis = const ConvexOptional.absent(),
    ConvexOptional<bool> sendsLives = const ConvexOptional.absent(),
    ConvexOptional<double> strategyLife = const ConvexOptional.absent(),
    required String strategyPublicId,
  }) {
    final args = encodeOpsApplyBatchArgs(
      acceptsPictureIds: acceptsPictureIds,
      accountSubject: accountSubject,
      checkLineupEndDeletes: checkLineupEndDeletes,
      checkLineupLinkEnds: checkLineupLinkEnds,
      checkTrashedPageDeletes: checkTrashedPageDeletes,
      clientId: clientId,
      clientProtocolVersion: clientProtocolVersion,
      elementFieldLevel: elementFieldLevel,
      includeWasApplied: includeWasApplied,
      liveBasis: liveBasis,
      ops: ops,
      readsAccountMismatch: readsAccountMismatch,
      sendsLiveBasis: sendsLiveBasis,
      sendsLives: sendsLives,
      strategyLife: strategyLife,
      strategyPublicId: strategyPublicId,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'ops:applyBatch',
      args: args,
      decode: decodeOpsApplyBatchResult,
    );
  }
}

abstract interface class PageModule {
  ConvexQuery<PageGetElementSliceResult> getElementSlice({
    ConvexOptional<String> accountSubject = const ConvexOptional.absent(),
    required double clientProtocolVersion,
    ConvexOptional<double> elementFieldLevel = const ConvexOptional.absent(),
    required String fromPublicId,
    required String pagePublicId,
    ConvexOptional<String> shareToken = const ConvexOptional.absent(),
    required String strategyPublicId,
    ConvexOptional<String> toPublicId = const ConvexOptional.absent(),
  });
  ConvexQuery<PageGetFrameResult> getFrame({
    ConvexOptional<String> accountSubject = const ConvexOptional.absent(),
    required double clientProtocolVersion,
    required String pagePublicId,
    ConvexOptional<String> shareToken = const ConvexOptional.absent(),
    required String strategyPublicId,
  });
  ConvexQuery<PageGetSnapshotResult> getSnapshot({
    ConvexOptional<bool> acceptsPictureIds = const ConvexOptional.absent(),
    ConvexOptional<String> accountSubject = const ConvexOptional.absent(),
    required double clientProtocolVersion,
    ConvexOptional<double> elementFieldLevel = const ConvexOptional.absent(),
    required String pagePublicId,
    ConvexOptional<String> shareToken = const ConvexOptional.absent(),
    required String strategyPublicId,
  });
}

final class _PageModule implements PageModule {
  const _PageModule(this._transport);
  final ConvexTransport _transport;
  @override
  ConvexQuery<PageGetElementSliceResult> getElementSlice({
    ConvexOptional<String> accountSubject = const ConvexOptional.absent(),
    required double clientProtocolVersion,
    ConvexOptional<double> elementFieldLevel = const ConvexOptional.absent(),
    required String fromPublicId,
    required String pagePublicId,
    ConvexOptional<String> shareToken = const ConvexOptional.absent(),
    required String strategyPublicId,
    ConvexOptional<String> toPublicId = const ConvexOptional.absent(),
  }) {
    final args = encodePageGetElementSliceArgs(
      accountSubject: accountSubject,
      clientProtocolVersion: clientProtocolVersion,
      elementFieldLevel: elementFieldLevel,
      fromPublicId: fromPublicId,
      pagePublicId: pagePublicId,
      shareToken: shareToken,
      strategyPublicId: strategyPublicId,
      toPublicId: toPublicId,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'page:getElementSlice',
      args: args,
      decode: decodePageGetElementSliceResult,
    );
  }

  @override
  ConvexQuery<PageGetFrameResult> getFrame({
    ConvexOptional<String> accountSubject = const ConvexOptional.absent(),
    required double clientProtocolVersion,
    required String pagePublicId,
    ConvexOptional<String> shareToken = const ConvexOptional.absent(),
    required String strategyPublicId,
  }) {
    final args = encodePageGetFrameArgs(
      accountSubject: accountSubject,
      clientProtocolVersion: clientProtocolVersion,
      pagePublicId: pagePublicId,
      shareToken: shareToken,
      strategyPublicId: strategyPublicId,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'page:getFrame',
      args: args,
      decode: decodePageGetFrameResult,
    );
  }

  @override
  ConvexQuery<PageGetSnapshotResult> getSnapshot({
    ConvexOptional<bool> acceptsPictureIds = const ConvexOptional.absent(),
    ConvexOptional<String> accountSubject = const ConvexOptional.absent(),
    required double clientProtocolVersion,
    ConvexOptional<double> elementFieldLevel = const ConvexOptional.absent(),
    required String pagePublicId,
    ConvexOptional<String> shareToken = const ConvexOptional.absent(),
    required String strategyPublicId,
  }) {
    final args = encodePageGetSnapshotArgs(
      acceptsPictureIds: acceptsPictureIds,
      accountSubject: accountSubject,
      clientProtocolVersion: clientProtocolVersion,
      elementFieldLevel: elementFieldLevel,
      pagePublicId: pagePublicId,
      shareToken: shareToken,
      strategyPublicId: strategyPublicId,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'page:getSnapshot',
      args: args,
      decode: decodePageGetSnapshotResult,
    );
  }
}

abstract interface class PagesModule {
  Future<ConvexValue> add({
    required double clientProtocolVersion,
    required double expectedRevision,
    required bool isAttack,
    ConvexOptional<bool> isAutoNamed = const ConvexOptional.absent(),
    required String name,
    required String pagePublicId,
    ConvexOptional<OpsApplyBatchArgsOpsItemPageAddPayloadSettings> settings =
        const ConvexOptional.absent(),
    required double sortIndex,
    required String strategyPublicId,
  });
  ConvexMutation<ConvexValue> addMutation({
    required double clientProtocolVersion,
    required double expectedRevision,
    required bool isAttack,
    ConvexOptional<bool> isAutoNamed = const ConvexOptional.absent(),
    required String name,
    required String pagePublicId,
    ConvexOptional<OpsApplyBatchArgsOpsItemPageAddPayloadSettings> settings =
        const ConvexOptional.absent(),
    required double sortIndex,
    required String strategyPublicId,
  });
  Future<ConvexValue> delete({
    required double clientProtocolVersion,
    required double expectedRevision,
    required String pagePublicId,
    required String strategyPublicId,
  });
  ConvexMutation<ConvexValue> deleteMutation({
    required double clientProtocolVersion,
    required double expectedRevision,
    required String pagePublicId,
    required String strategyPublicId,
  });
  ConvexQuery<List<PageGetFrameResultPage>> listForStrategy({
    required String strategyPublicId,
  });
  ConvexQuery<List<PagesListTrashedResultItem>> listTrashed({
    required String strategyPublicId,
  });
  Future<ConvexValue> rename({
    required double clientProtocolVersion,
    required double expectedRevision,
    ConvexOptional<bool> isAutoNamed = const ConvexOptional.absent(),
    required String name,
    required String pagePublicId,
    required String strategyPublicId,
  });
  ConvexMutation<ConvexValue> renameMutation({
    required double clientProtocolVersion,
    required double expectedRevision,
    ConvexOptional<bool> isAutoNamed = const ConvexOptional.absent(),
    required String name,
    required String pagePublicId,
    required String strategyPublicId,
  });
  Future<ConvexValue> reorder({
    required double clientProtocolVersion,
    required double expectedRevision,
    required List<String> orderedPagePublicIds,
    required String strategyPublicId,
  });
  ConvexMutation<ConvexValue> reorderMutation({
    required double clientProtocolVersion,
    required double expectedRevision,
    required List<String> orderedPagePublicIds,
    required String strategyPublicId,
  });
  Future<ConvexValue> restore({
    required double clientProtocolVersion,
    required String pagePublicId,
    required String strategyPublicId,
  });
  ConvexMutation<ConvexValue> restoreMutation({
    required double clientProtocolVersion,
    required String pagePublicId,
    required String strategyPublicId,
  });
}

final class _PagesModule implements PagesModule {
  const _PagesModule(this._transport);
  final ConvexTransport _transport;
  @override
  Future<ConvexValue> add({
    required double clientProtocolVersion,
    required double expectedRevision,
    required bool isAttack,
    ConvexOptional<bool> isAutoNamed = const ConvexOptional.absent(),
    required String name,
    required String pagePublicId,
    ConvexOptional<OpsApplyBatchArgsOpsItemPageAddPayloadSettings> settings =
        const ConvexOptional.absent(),
    required double sortIndex,
    required String strategyPublicId,
  }) => addMutation(
    clientProtocolVersion: clientProtocolVersion,
    expectedRevision: expectedRevision,
    isAttack: isAttack,
    isAutoNamed: isAutoNamed,
    name: name,
    pagePublicId: pagePublicId,
    settings: settings,
    sortIndex: sortIndex,
    strategyPublicId: strategyPublicId,
  ).run();
  @override
  ConvexMutation<ConvexValue> addMutation({
    required double clientProtocolVersion,
    required double expectedRevision,
    required bool isAttack,
    ConvexOptional<bool> isAutoNamed = const ConvexOptional.absent(),
    required String name,
    required String pagePublicId,
    ConvexOptional<OpsApplyBatchArgsOpsItemPageAddPayloadSettings> settings =
        const ConvexOptional.absent(),
    required double sortIndex,
    required String strategyPublicId,
  }) {
    final args = encodePagesAddArgs(
      clientProtocolVersion: clientProtocolVersion,
      expectedRevision: expectedRevision,
      isAttack: isAttack,
      isAutoNamed: isAutoNamed,
      name: name,
      pagePublicId: pagePublicId,
      settings: settings,
      sortIndex: sortIndex,
      strategyPublicId: strategyPublicId,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'pages:add',
      args: args,
      decode: decodePagesAddResult,
    );
  }

  @override
  Future<ConvexValue> delete({
    required double clientProtocolVersion,
    required double expectedRevision,
    required String pagePublicId,
    required String strategyPublicId,
  }) => deleteMutation(
    clientProtocolVersion: clientProtocolVersion,
    expectedRevision: expectedRevision,
    pagePublicId: pagePublicId,
    strategyPublicId: strategyPublicId,
  ).run();
  @override
  ConvexMutation<ConvexValue> deleteMutation({
    required double clientProtocolVersion,
    required double expectedRevision,
    required String pagePublicId,
    required String strategyPublicId,
  }) {
    final args = encodePagesDeleteArgs(
      clientProtocolVersion: clientProtocolVersion,
      expectedRevision: expectedRevision,
      pagePublicId: pagePublicId,
      strategyPublicId: strategyPublicId,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'pages:delete',
      args: args,
      decode: decodePagesDeleteResult,
    );
  }

  @override
  ConvexQuery<List<PageGetFrameResultPage>> listForStrategy({
    required String strategyPublicId,
  }) {
    final args = encodePagesListForStrategyArgs(
      strategyPublicId: strategyPublicId,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'pages:listForStrategy',
      args: args,
      decode: decodePagesListForStrategyResult,
    );
  }

  @override
  ConvexQuery<List<PagesListTrashedResultItem>> listTrashed({
    required String strategyPublicId,
  }) {
    final args = encodePagesListTrashedArgs(strategyPublicId: strategyPublicId);
    return ConvexQuery(
      transport: _transport,
      name: 'pages:listTrashed',
      args: args,
      decode: decodePagesListTrashedResult,
    );
  }

  @override
  Future<ConvexValue> rename({
    required double clientProtocolVersion,
    required double expectedRevision,
    ConvexOptional<bool> isAutoNamed = const ConvexOptional.absent(),
    required String name,
    required String pagePublicId,
    required String strategyPublicId,
  }) => renameMutation(
    clientProtocolVersion: clientProtocolVersion,
    expectedRevision: expectedRevision,
    isAutoNamed: isAutoNamed,
    name: name,
    pagePublicId: pagePublicId,
    strategyPublicId: strategyPublicId,
  ).run();
  @override
  ConvexMutation<ConvexValue> renameMutation({
    required double clientProtocolVersion,
    required double expectedRevision,
    ConvexOptional<bool> isAutoNamed = const ConvexOptional.absent(),
    required String name,
    required String pagePublicId,
    required String strategyPublicId,
  }) {
    final args = encodePagesRenameArgs(
      clientProtocolVersion: clientProtocolVersion,
      expectedRevision: expectedRevision,
      isAutoNamed: isAutoNamed,
      name: name,
      pagePublicId: pagePublicId,
      strategyPublicId: strategyPublicId,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'pages:rename',
      args: args,
      decode: decodePagesRenameResult,
    );
  }

  @override
  Future<ConvexValue> reorder({
    required double clientProtocolVersion,
    required double expectedRevision,
    required List<String> orderedPagePublicIds,
    required String strategyPublicId,
  }) => reorderMutation(
    clientProtocolVersion: clientProtocolVersion,
    expectedRevision: expectedRevision,
    orderedPagePublicIds: orderedPagePublicIds,
    strategyPublicId: strategyPublicId,
  ).run();
  @override
  ConvexMutation<ConvexValue> reorderMutation({
    required double clientProtocolVersion,
    required double expectedRevision,
    required List<String> orderedPagePublicIds,
    required String strategyPublicId,
  }) {
    final args = encodePagesReorderArgs(
      clientProtocolVersion: clientProtocolVersion,
      expectedRevision: expectedRevision,
      orderedPagePublicIds: orderedPagePublicIds,
      strategyPublicId: strategyPublicId,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'pages:reorder',
      args: args,
      decode: decodePagesReorderResult,
    );
  }

  @override
  Future<ConvexValue> restore({
    required double clientProtocolVersion,
    required String pagePublicId,
    required String strategyPublicId,
  }) => restoreMutation(
    clientProtocolVersion: clientProtocolVersion,
    pagePublicId: pagePublicId,
    strategyPublicId: strategyPublicId,
  ).run();
  @override
  ConvexMutation<ConvexValue> restoreMutation({
    required double clientProtocolVersion,
    required String pagePublicId,
    required String strategyPublicId,
  }) {
    final args = encodePagesRestoreArgs(
      clientProtocolVersion: clientProtocolVersion,
      pagePublicId: pagePublicId,
      strategyPublicId: strategyPublicId,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'pages:restore',
      args: args,
      decode: decodePagesRestoreResult,
    );
  }
}

abstract interface class PresenceModule {
  Future<PresenceIssueRoomPassResult?> issueRoomPass({
    required double clientProtocolVersion,
    required String strategyPublicId,
  });
  ConvexMutation<PresenceIssueRoomPassResult?> issueRoomPassMutation({
    required double clientProtocolVersion,
    required String strategyPublicId,
  });
}

final class _PresenceModule implements PresenceModule {
  const _PresenceModule(this._transport);
  final ConvexTransport _transport;
  @override
  Future<PresenceIssueRoomPassResult?> issueRoomPass({
    required double clientProtocolVersion,
    required String strategyPublicId,
  }) => issueRoomPassMutation(
    clientProtocolVersion: clientProtocolVersion,
    strategyPublicId: strategyPublicId,
  ).run();
  @override
  ConvexMutation<PresenceIssueRoomPassResult?> issueRoomPassMutation({
    required double clientProtocolVersion,
    required String strategyPublicId,
  }) {
    final args = encodePresenceIssueRoomPassArgs(
      clientProtocolVersion: clientProtocolVersion,
      strategyPublicId: strategyPublicId,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'presence:issueRoomPass',
      args: args,
      decode: decodePresenceIssueRoomPassResult,
    );
  }
}

abstract interface class SharesModule {
  Future<CommunityReportResult> create({
    required double clientProtocolVersion,
    required InvitesCreateArgsRole role,
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
    required String token,
  });
  ConvexMutation<CommunityReportResult> createMutation({
    required double clientProtocolVersion,
    required InvitesCreateArgsRole role,
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
    required String token,
  });
  Future<CommunityReportResult> leave({
    required double clientProtocolVersion,
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
  });
  ConvexMutation<CommunityReportResult> leaveMutation({
    required double clientProtocolVersion,
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
  });
  ConvexQuery<List<SharesListResultItem>> list({
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
  });
  ConvexQuery<List<SharesListFolderAccessResultItem>> listFolderAccess({
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
  });
  ConvexQuery<List<SharesListLinkJoinsResultItem>> listLinkJoins({
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
  });
  ConvexQuery<SharesListMembersResult> listMembers({
    ConvexOptional<String> cursor = const ConvexOptional.absent(),
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
  });
  ConvexQuery<SharesPreviewResult> preview({required String token});
  Future<SharesRedeemResult> redeem({
    required double clientProtocolVersion,
    required String token,
  });
  ConvexMutation<SharesRedeemResult> redeemMutation({
    required double clientProtocolVersion,
    required String token,
  });
  Future<CommunityReportResult> removeMember({
    required double clientProtocolVersion,
    required String memberId,
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
  });
  ConvexMutation<CommunityReportResult> removeMemberMutation({
    required double clientProtocolVersion,
    required String memberId,
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
  });
  ConvexQuery<SharesResolveResult> resolve({required String token});
  Future<CommunityReportResult> revoke({
    required double clientProtocolVersion,
    ConvexOptional<bool> removeMembers = const ConvexOptional.absent(),
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
    required String token,
  });
  ConvexMutation<CommunityReportResult> revokeMutation({
    required double clientProtocolVersion,
    ConvexOptional<bool> removeMembers = const ConvexOptional.absent(),
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
    required String token,
  });
  Future<CommunityReportResult> setMemberRole({
    required double clientProtocolVersion,
    required String memberId,
    required InvitesCreateArgsRole role,
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
  });
  ConvexMutation<CommunityReportResult> setMemberRoleMutation({
    required double clientProtocolVersion,
    required String memberId,
    required InvitesCreateArgsRole role,
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
  });
}

final class _SharesModule implements SharesModule {
  const _SharesModule(this._transport);
  final ConvexTransport _transport;
  @override
  Future<CommunityReportResult> create({
    required double clientProtocolVersion,
    required InvitesCreateArgsRole role,
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
    required String token,
  }) => createMutation(
    clientProtocolVersion: clientProtocolVersion,
    role: role,
    targetPublicId: targetPublicId,
    targetType: targetType,
    token: token,
  ).run();
  @override
  ConvexMutation<CommunityReportResult> createMutation({
    required double clientProtocolVersion,
    required InvitesCreateArgsRole role,
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
    required String token,
  }) {
    final args = encodeSharesCreateArgs(
      clientProtocolVersion: clientProtocolVersion,
      role: role,
      targetPublicId: targetPublicId,
      targetType: targetType,
      token: token,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'shares:create',
      args: args,
      decode: decodeSharesCreateResult,
    );
  }

  @override
  Future<CommunityReportResult> leave({
    required double clientProtocolVersion,
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
  }) => leaveMutation(
    clientProtocolVersion: clientProtocolVersion,
    targetPublicId: targetPublicId,
    targetType: targetType,
  ).run();
  @override
  ConvexMutation<CommunityReportResult> leaveMutation({
    required double clientProtocolVersion,
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
  }) {
    final args = encodeSharesLeaveArgs(
      clientProtocolVersion: clientProtocolVersion,
      targetPublicId: targetPublicId,
      targetType: targetType,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'shares:leave',
      args: args,
      decode: decodeSharesLeaveResult,
    );
  }

  @override
  ConvexQuery<List<SharesListResultItem>> list({
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
  }) {
    final args = encodeSharesListArgs(
      targetPublicId: targetPublicId,
      targetType: targetType,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'shares:list',
      args: args,
      decode: decodeSharesListResult,
    );
  }

  @override
  ConvexQuery<List<SharesListFolderAccessResultItem>> listFolderAccess({
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
  }) {
    final args = encodeSharesListFolderAccessArgs(
      targetPublicId: targetPublicId,
      targetType: targetType,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'shares:listFolderAccess',
      args: args,
      decode: decodeSharesListFolderAccessResult,
    );
  }

  @override
  ConvexQuery<List<SharesListLinkJoinsResultItem>> listLinkJoins({
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
  }) {
    final args = encodeSharesListLinkJoinsArgs(
      targetPublicId: targetPublicId,
      targetType: targetType,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'shares:listLinkJoins',
      args: args,
      decode: decodeSharesListLinkJoinsResult,
    );
  }

  @override
  ConvexQuery<SharesListMembersResult> listMembers({
    ConvexOptional<String> cursor = const ConvexOptional.absent(),
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
  }) {
    final args = encodeSharesListMembersArgs(
      cursor: cursor,
      targetPublicId: targetPublicId,
      targetType: targetType,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'shares:listMembers',
      args: args,
      decode: decodeSharesListMembersResult,
    );
  }

  @override
  ConvexQuery<SharesPreviewResult> preview({required String token}) {
    final args = encodeSharesPreviewArgs(token: token);
    return ConvexQuery(
      transport: _transport,
      name: 'shares:preview',
      args: args,
      decode: decodeSharesPreviewResult,
    );
  }

  @override
  Future<SharesRedeemResult> redeem({
    required double clientProtocolVersion,
    required String token,
  }) => redeemMutation(
    clientProtocolVersion: clientProtocolVersion,
    token: token,
  ).run();
  @override
  ConvexMutation<SharesRedeemResult> redeemMutation({
    required double clientProtocolVersion,
    required String token,
  }) {
    final args = encodeSharesRedeemArgs(
      clientProtocolVersion: clientProtocolVersion,
      token: token,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'shares:redeem',
      args: args,
      decode: decodeSharesRedeemResult,
    );
  }

  @override
  Future<CommunityReportResult> removeMember({
    required double clientProtocolVersion,
    required String memberId,
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
  }) => removeMemberMutation(
    clientProtocolVersion: clientProtocolVersion,
    memberId: memberId,
    targetPublicId: targetPublicId,
    targetType: targetType,
  ).run();
  @override
  ConvexMutation<CommunityReportResult> removeMemberMutation({
    required double clientProtocolVersion,
    required String memberId,
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
  }) {
    final args = encodeSharesRemoveMemberArgs(
      clientProtocolVersion: clientProtocolVersion,
      memberId: memberId,
      targetPublicId: targetPublicId,
      targetType: targetType,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'shares:removeMember',
      args: args,
      decode: decodeSharesRemoveMemberResult,
    );
  }

  @override
  ConvexQuery<SharesResolveResult> resolve({required String token}) {
    final args = encodeSharesResolveArgs(token: token);
    return ConvexQuery(
      transport: _transport,
      name: 'shares:resolve',
      args: args,
      decode: decodeSharesResolveResult,
    );
  }

  @override
  Future<CommunityReportResult> revoke({
    required double clientProtocolVersion,
    ConvexOptional<bool> removeMembers = const ConvexOptional.absent(),
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
    required String token,
  }) => revokeMutation(
    clientProtocolVersion: clientProtocolVersion,
    removeMembers: removeMembers,
    targetPublicId: targetPublicId,
    targetType: targetType,
    token: token,
  ).run();
  @override
  ConvexMutation<CommunityReportResult> revokeMutation({
    required double clientProtocolVersion,
    ConvexOptional<bool> removeMembers = const ConvexOptional.absent(),
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
    required String token,
  }) {
    final args = encodeSharesRevokeArgs(
      clientProtocolVersion: clientProtocolVersion,
      removeMembers: removeMembers,
      targetPublicId: targetPublicId,
      targetType: targetType,
      token: token,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'shares:revoke',
      args: args,
      decode: decodeSharesRevokeResult,
    );
  }

  @override
  Future<CommunityReportResult> setMemberRole({
    required double clientProtocolVersion,
    required String memberId,
    required InvitesCreateArgsRole role,
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
  }) => setMemberRoleMutation(
    clientProtocolVersion: clientProtocolVersion,
    memberId: memberId,
    role: role,
    targetPublicId: targetPublicId,
    targetType: targetType,
  ).run();
  @override
  ConvexMutation<CommunityReportResult> setMemberRoleMutation({
    required double clientProtocolVersion,
    required String memberId,
    required InvitesCreateArgsRole role,
    required String targetPublicId,
    required SharesCreateArgsTargetType targetType,
  }) {
    final args = encodeSharesSetMemberRoleArgs(
      clientProtocolVersion: clientProtocolVersion,
      memberId: memberId,
      role: role,
      targetPublicId: targetPublicId,
      targetType: targetType,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'shares:setMemberRole',
      args: args,
      decode: decodeSharesSetMemberRoleResult,
    );
  }
}

abstract interface class StrategiesModule {
  Future<StrategiesAbandonMoveResult> abandonMove({
    required double clientProtocolVersion,
    required String strategyPublicId,
  });
  ConvexMutation<StrategiesAbandonMoveResult> abandonMoveMutation({
    required double clientProtocolVersion,
    required String strategyPublicId,
  });
  Future<ConvexValue> create({
    required double clientProtocolVersion,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required String mapData,
    required String name,
    required String publicId,
    ConvexOptional<
          OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette
        >
        themeOverridePalette =
        const ConvexOptional.absent(),
    ConvexOptional<String> themeProfileId = const ConvexOptional.absent(),
  });
  ConvexMutation<ConvexValue> createMutation({
    required double clientProtocolVersion,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required String mapData,
    required String name,
    required String publicId,
    ConvexOptional<
          OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette
        >
        themeOverridePalette =
        const ConvexOptional.absent(),
    ConvexOptional<String> themeProfileId = const ConvexOptional.absent(),
  });
  Future<ConvexValue> createWithInitialPage({
    required double clientProtocolVersion,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required bool initialPageIsAttack,
    ConvexOptional<bool> initialPageIsAutoNamed = const ConvexOptional.absent(),
    required String initialPageName,
    required String initialPagePublicId,
    ConvexOptional<OpsApplyBatchArgsOpsItemPageAddPayloadSettings>
        initialPageSettings =
        const ConvexOptional.absent(),
    required String mapData,
    required String name,
    required String publicId,
    ConvexOptional<
          OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette
        >
        themeOverridePalette =
        const ConvexOptional.absent(),
    ConvexOptional<String> themeProfileId = const ConvexOptional.absent(),
    ConvexOptional<bool> unfinishedMove = const ConvexOptional.absent(),
  });
  ConvexMutation<ConvexValue> createWithInitialPageMutation({
    required double clientProtocolVersion,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required bool initialPageIsAttack,
    ConvexOptional<bool> initialPageIsAutoNamed = const ConvexOptional.absent(),
    required String initialPageName,
    required String initialPagePublicId,
    ConvexOptional<OpsApplyBatchArgsOpsItemPageAddPayloadSettings>
        initialPageSettings =
        const ConvexOptional.absent(),
    required String mapData,
    required String name,
    required String publicId,
    ConvexOptional<
          OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette
        >
        themeOverridePalette =
        const ConvexOptional.absent(),
    ConvexOptional<String> themeProfileId = const ConvexOptional.absent(),
    ConvexOptional<bool> unfinishedMove = const ConvexOptional.absent(),
  });
  Future<CommunityReportResult> delete({
    required double clientProtocolVersion,
    required double expectedRevision,
    required String strategyPublicId,
    ConvexOptional<String> withinFolderPublicId = const ConvexOptional.absent(),
  });
  ConvexMutation<CommunityReportResult> deleteMutation({
    required double clientProtocolVersion,
    required double expectedRevision,
    required String strategyPublicId,
    ConvexOptional<String> withinFolderPublicId = const ConvexOptional.absent(),
  });
  Future<ConvexValue> duplicate({
    required double clientProtocolVersion,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required String name,
    required String publicId,
    required String sourceStrategyPublicId,
  });
  ConvexMutation<ConvexValue> duplicateMutation({
    required double clientProtocolVersion,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required String name,
    required String publicId,
    required String sourceStrategyPublicId,
  });
  Future<CommunityReportResult> finishMove({
    required double clientProtocolVersion,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required String strategyPublicId,
  });
  ConvexMutation<CommunityReportResult> finishMoveMutation({
    required double clientProtocolVersion,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required String strategyPublicId,
  });
  ConvexQuery<StrategiesGetHeaderResult> getHeader({
    required String strategyPublicId,
  });
  ConvexQuery<List<StrategiesListForFolderResultItem>> listForFolder({
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    ConvexOptional<bool> includeAgentTypes = const ConvexOptional.absent(),
    ConvexOptional<FoldersListTreeArgsScope> scope =
        const ConvexOptional.absent(),
  });
  ConvexQuery<StrategiesListInventoryResult> listInventory();
  ConvexQuery<List<StrategiesListForFolderResultItem>> listSharedWithMe({
    ConvexOptional<bool> includeAgentTypes = const ConvexOptional.absent(),
  });
  ConvexQuery<List<StrategiesListTrashedResultItem>> listTrashed({
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
  });
  Future<ConvexValue> move({
    required double clientProtocolVersion,
    required double expectedRevision,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required String strategyPublicId,
  });
  ConvexMutation<ConvexValue> moveMutation({
    required double clientProtocolVersion,
    required double expectedRevision,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required String strategyPublicId,
  });
  Future<ConvexValue> restore({
    required double clientProtocolVersion,
    required String strategyPublicId,
  });
  ConvexMutation<ConvexValue> restoreMutation({
    required double clientProtocolVersion,
    required String strategyPublicId,
  });
  Future<ConvexValue> update({
    ConvexOptional<bool> clearThemeOverridePalette =
        const ConvexOptional.absent(),
    ConvexOptional<bool> clearThemeProfileId = const ConvexOptional.absent(),
    required double clientProtocolVersion,
    required double expectedRevision,
    ConvexOptional<String> mapData = const ConvexOptional.absent(),
    ConvexOptional<String> name = const ConvexOptional.absent(),
    required String strategyPublicId,
    ConvexOptional<
          OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette
        >
        themeOverridePalette =
        const ConvexOptional.absent(),
    ConvexOptional<String> themeProfileId = const ConvexOptional.absent(),
  });
  ConvexMutation<ConvexValue> updateMutation({
    ConvexOptional<bool> clearThemeOverridePalette =
        const ConvexOptional.absent(),
    ConvexOptional<bool> clearThemeProfileId = const ConvexOptional.absent(),
    required double clientProtocolVersion,
    required double expectedRevision,
    ConvexOptional<String> mapData = const ConvexOptional.absent(),
    ConvexOptional<String> name = const ConvexOptional.absent(),
    required String strategyPublicId,
    ConvexOptional<
          OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette
        >
        themeOverridePalette =
        const ConvexOptional.absent(),
    ConvexOptional<String> themeProfileId = const ConvexOptional.absent(),
  });
}

final class _StrategiesModule implements StrategiesModule {
  const _StrategiesModule(this._transport);
  final ConvexTransport _transport;
  @override
  Future<StrategiesAbandonMoveResult> abandonMove({
    required double clientProtocolVersion,
    required String strategyPublicId,
  }) => abandonMoveMutation(
    clientProtocolVersion: clientProtocolVersion,
    strategyPublicId: strategyPublicId,
  ).run();
  @override
  ConvexMutation<StrategiesAbandonMoveResult> abandonMoveMutation({
    required double clientProtocolVersion,
    required String strategyPublicId,
  }) {
    final args = encodeStrategiesAbandonMoveArgs(
      clientProtocolVersion: clientProtocolVersion,
      strategyPublicId: strategyPublicId,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'strategies:abandonMove',
      args: args,
      decode: decodeStrategiesAbandonMoveResult,
    );
  }

  @override
  Future<ConvexValue> create({
    required double clientProtocolVersion,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required String mapData,
    required String name,
    required String publicId,
    ConvexOptional<
          OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette
        >
        themeOverridePalette =
        const ConvexOptional.absent(),
    ConvexOptional<String> themeProfileId = const ConvexOptional.absent(),
  }) => createMutation(
    clientProtocolVersion: clientProtocolVersion,
    folderPublicId: folderPublicId,
    mapData: mapData,
    name: name,
    publicId: publicId,
    themeOverridePalette: themeOverridePalette,
    themeProfileId: themeProfileId,
  ).run();
  @override
  ConvexMutation<ConvexValue> createMutation({
    required double clientProtocolVersion,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required String mapData,
    required String name,
    required String publicId,
    ConvexOptional<
          OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette
        >
        themeOverridePalette =
        const ConvexOptional.absent(),
    ConvexOptional<String> themeProfileId = const ConvexOptional.absent(),
  }) {
    final args = encodeStrategiesCreateArgs(
      clientProtocolVersion: clientProtocolVersion,
      folderPublicId: folderPublicId,
      mapData: mapData,
      name: name,
      publicId: publicId,
      themeOverridePalette: themeOverridePalette,
      themeProfileId: themeProfileId,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'strategies:create',
      args: args,
      decode: decodeStrategiesCreateResult,
    );
  }

  @override
  Future<ConvexValue> createWithInitialPage({
    required double clientProtocolVersion,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required bool initialPageIsAttack,
    ConvexOptional<bool> initialPageIsAutoNamed = const ConvexOptional.absent(),
    required String initialPageName,
    required String initialPagePublicId,
    ConvexOptional<OpsApplyBatchArgsOpsItemPageAddPayloadSettings>
        initialPageSettings =
        const ConvexOptional.absent(),
    required String mapData,
    required String name,
    required String publicId,
    ConvexOptional<
          OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette
        >
        themeOverridePalette =
        const ConvexOptional.absent(),
    ConvexOptional<String> themeProfileId = const ConvexOptional.absent(),
    ConvexOptional<bool> unfinishedMove = const ConvexOptional.absent(),
  }) => createWithInitialPageMutation(
    clientProtocolVersion: clientProtocolVersion,
    folderPublicId: folderPublicId,
    initialPageIsAttack: initialPageIsAttack,
    initialPageIsAutoNamed: initialPageIsAutoNamed,
    initialPageName: initialPageName,
    initialPagePublicId: initialPagePublicId,
    initialPageSettings: initialPageSettings,
    mapData: mapData,
    name: name,
    publicId: publicId,
    themeOverridePalette: themeOverridePalette,
    themeProfileId: themeProfileId,
    unfinishedMove: unfinishedMove,
  ).run();
  @override
  ConvexMutation<ConvexValue> createWithInitialPageMutation({
    required double clientProtocolVersion,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required bool initialPageIsAttack,
    ConvexOptional<bool> initialPageIsAutoNamed = const ConvexOptional.absent(),
    required String initialPageName,
    required String initialPagePublicId,
    ConvexOptional<OpsApplyBatchArgsOpsItemPageAddPayloadSettings>
        initialPageSettings =
        const ConvexOptional.absent(),
    required String mapData,
    required String name,
    required String publicId,
    ConvexOptional<
          OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette
        >
        themeOverridePalette =
        const ConvexOptional.absent(),
    ConvexOptional<String> themeProfileId = const ConvexOptional.absent(),
    ConvexOptional<bool> unfinishedMove = const ConvexOptional.absent(),
  }) {
    final args = encodeStrategiesCreateWithInitialPageArgs(
      clientProtocolVersion: clientProtocolVersion,
      folderPublicId: folderPublicId,
      initialPageIsAttack: initialPageIsAttack,
      initialPageIsAutoNamed: initialPageIsAutoNamed,
      initialPageName: initialPageName,
      initialPagePublicId: initialPagePublicId,
      initialPageSettings: initialPageSettings,
      mapData: mapData,
      name: name,
      publicId: publicId,
      themeOverridePalette: themeOverridePalette,
      themeProfileId: themeProfileId,
      unfinishedMove: unfinishedMove,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'strategies:createWithInitialPage',
      args: args,
      decode: decodeStrategiesCreateWithInitialPageResult,
    );
  }

  @override
  Future<CommunityReportResult> delete({
    required double clientProtocolVersion,
    required double expectedRevision,
    required String strategyPublicId,
    ConvexOptional<String> withinFolderPublicId = const ConvexOptional.absent(),
  }) => deleteMutation(
    clientProtocolVersion: clientProtocolVersion,
    expectedRevision: expectedRevision,
    strategyPublicId: strategyPublicId,
    withinFolderPublicId: withinFolderPublicId,
  ).run();
  @override
  ConvexMutation<CommunityReportResult> deleteMutation({
    required double clientProtocolVersion,
    required double expectedRevision,
    required String strategyPublicId,
    ConvexOptional<String> withinFolderPublicId = const ConvexOptional.absent(),
  }) {
    final args = encodeStrategiesDeleteArgs(
      clientProtocolVersion: clientProtocolVersion,
      expectedRevision: expectedRevision,
      strategyPublicId: strategyPublicId,
      withinFolderPublicId: withinFolderPublicId,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'strategies:delete',
      args: args,
      decode: decodeStrategiesDeleteResult,
    );
  }

  @override
  Future<ConvexValue> duplicate({
    required double clientProtocolVersion,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required String name,
    required String publicId,
    required String sourceStrategyPublicId,
  }) => duplicateMutation(
    clientProtocolVersion: clientProtocolVersion,
    folderPublicId: folderPublicId,
    name: name,
    publicId: publicId,
    sourceStrategyPublicId: sourceStrategyPublicId,
  ).run();
  @override
  ConvexMutation<ConvexValue> duplicateMutation({
    required double clientProtocolVersion,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required String name,
    required String publicId,
    required String sourceStrategyPublicId,
  }) {
    final args = encodeStrategiesDuplicateArgs(
      clientProtocolVersion: clientProtocolVersion,
      folderPublicId: folderPublicId,
      name: name,
      publicId: publicId,
      sourceStrategyPublicId: sourceStrategyPublicId,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'strategies:duplicate',
      args: args,
      decode: decodeStrategiesDuplicateResult,
    );
  }

  @override
  Future<CommunityReportResult> finishMove({
    required double clientProtocolVersion,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required String strategyPublicId,
  }) => finishMoveMutation(
    clientProtocolVersion: clientProtocolVersion,
    folderPublicId: folderPublicId,
    strategyPublicId: strategyPublicId,
  ).run();
  @override
  ConvexMutation<CommunityReportResult> finishMoveMutation({
    required double clientProtocolVersion,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required String strategyPublicId,
  }) {
    final args = encodeStrategiesFinishMoveArgs(
      clientProtocolVersion: clientProtocolVersion,
      folderPublicId: folderPublicId,
      strategyPublicId: strategyPublicId,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'strategies:finishMove',
      args: args,
      decode: decodeStrategiesFinishMoveResult,
    );
  }

  @override
  ConvexQuery<StrategiesGetHeaderResult> getHeader({
    required String strategyPublicId,
  }) {
    final args = encodeStrategiesGetHeaderArgs(
      strategyPublicId: strategyPublicId,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'strategies:getHeader',
      args: args,
      decode: decodeStrategiesGetHeaderResult,
    );
  }

  @override
  ConvexQuery<List<StrategiesListForFolderResultItem>> listForFolder({
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    ConvexOptional<bool> includeAgentTypes = const ConvexOptional.absent(),
    ConvexOptional<FoldersListTreeArgsScope> scope =
        const ConvexOptional.absent(),
  }) {
    final args = encodeStrategiesListForFolderArgs(
      folderPublicId: folderPublicId,
      includeAgentTypes: includeAgentTypes,
      scope: scope,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'strategies:listForFolder',
      args: args,
      decode: decodeStrategiesListForFolderResult,
    );
  }

  @override
  ConvexQuery<StrategiesListInventoryResult> listInventory() {
    final args = encodeStrategiesListInventoryArgs();
    return ConvexQuery(
      transport: _transport,
      name: 'strategies:listInventory',
      args: args,
      decode: decodeStrategiesListInventoryResult,
    );
  }

  @override
  ConvexQuery<List<StrategiesListForFolderResultItem>> listSharedWithMe({
    ConvexOptional<bool> includeAgentTypes = const ConvexOptional.absent(),
  }) {
    final args = encodeStrategiesListSharedWithMeArgs(
      includeAgentTypes: includeAgentTypes,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'strategies:listSharedWithMe',
      args: args,
      decode: decodeStrategiesListSharedWithMeResult,
    );
  }

  @override
  ConvexQuery<List<StrategiesListTrashedResultItem>> listTrashed({
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
  }) {
    final args = encodeStrategiesListTrashedArgs(
      folderPublicId: folderPublicId,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'strategies:listTrashed',
      args: args,
      decode: decodeStrategiesListTrashedResult,
    );
  }

  @override
  Future<ConvexValue> move({
    required double clientProtocolVersion,
    required double expectedRevision,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required String strategyPublicId,
  }) => moveMutation(
    clientProtocolVersion: clientProtocolVersion,
    expectedRevision: expectedRevision,
    folderPublicId: folderPublicId,
    strategyPublicId: strategyPublicId,
  ).run();
  @override
  ConvexMutation<ConvexValue> moveMutation({
    required double clientProtocolVersion,
    required double expectedRevision,
    ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
    required String strategyPublicId,
  }) {
    final args = encodeStrategiesMoveArgs(
      clientProtocolVersion: clientProtocolVersion,
      expectedRevision: expectedRevision,
      folderPublicId: folderPublicId,
      strategyPublicId: strategyPublicId,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'strategies:move',
      args: args,
      decode: decodeStrategiesMoveResult,
    );
  }

  @override
  Future<ConvexValue> restore({
    required double clientProtocolVersion,
    required String strategyPublicId,
  }) => restoreMutation(
    clientProtocolVersion: clientProtocolVersion,
    strategyPublicId: strategyPublicId,
  ).run();
  @override
  ConvexMutation<ConvexValue> restoreMutation({
    required double clientProtocolVersion,
    required String strategyPublicId,
  }) {
    final args = encodeStrategiesRestoreArgs(
      clientProtocolVersion: clientProtocolVersion,
      strategyPublicId: strategyPublicId,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'strategies:restore',
      args: args,
      decode: decodeStrategiesRestoreResult,
    );
  }

  @override
  Future<ConvexValue> update({
    ConvexOptional<bool> clearThemeOverridePalette =
        const ConvexOptional.absent(),
    ConvexOptional<bool> clearThemeProfileId = const ConvexOptional.absent(),
    required double clientProtocolVersion,
    required double expectedRevision,
    ConvexOptional<String> mapData = const ConvexOptional.absent(),
    ConvexOptional<String> name = const ConvexOptional.absent(),
    required String strategyPublicId,
    ConvexOptional<
          OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette
        >
        themeOverridePalette =
        const ConvexOptional.absent(),
    ConvexOptional<String> themeProfileId = const ConvexOptional.absent(),
  }) => updateMutation(
    clearThemeOverridePalette: clearThemeOverridePalette,
    clearThemeProfileId: clearThemeProfileId,
    clientProtocolVersion: clientProtocolVersion,
    expectedRevision: expectedRevision,
    mapData: mapData,
    name: name,
    strategyPublicId: strategyPublicId,
    themeOverridePalette: themeOverridePalette,
    themeProfileId: themeProfileId,
  ).run();
  @override
  ConvexMutation<ConvexValue> updateMutation({
    ConvexOptional<bool> clearThemeOverridePalette =
        const ConvexOptional.absent(),
    ConvexOptional<bool> clearThemeProfileId = const ConvexOptional.absent(),
    required double clientProtocolVersion,
    required double expectedRevision,
    ConvexOptional<String> mapData = const ConvexOptional.absent(),
    ConvexOptional<String> name = const ConvexOptional.absent(),
    required String strategyPublicId,
    ConvexOptional<
          OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette
        >
        themeOverridePalette =
        const ConvexOptional.absent(),
    ConvexOptional<String> themeProfileId = const ConvexOptional.absent(),
  }) {
    final args = encodeStrategiesUpdateArgs(
      clearThemeOverridePalette: clearThemeOverridePalette,
      clearThemeProfileId: clearThemeProfileId,
      clientProtocolVersion: clientProtocolVersion,
      expectedRevision: expectedRevision,
      mapData: mapData,
      name: name,
      strategyPublicId: strategyPublicId,
      themeOverridePalette: themeOverridePalette,
      themeProfileId: themeProfileId,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'strategies:update',
      args: args,
      decode: decodeStrategiesUpdateResult,
    );
  }
}

abstract interface class StrategyModule {
  ConvexQuery<StrategyGetFullSnapshotResult> getFullSnapshot({
    ConvexOptional<bool> acceptsPictureIds = const ConvexOptional.absent(),
    ConvexOptional<bool> acceptsTrashedPagesLeftOut =
        const ConvexOptional.absent(),
    required double clientProtocolVersion,
    ConvexOptional<double> elementFieldLevel = const ConvexOptional.absent(),
    ConvexOptional<bool> includeContentVersion = const ConvexOptional.absent(),
    ConvexOptional<String> shareToken = const ConvexOptional.absent(),
    required String strategyPublicId,
  });
  ConvexQuery<StrategyGetPageListResult> getPageList({
    ConvexOptional<String> accountSubject = const ConvexOptional.absent(),
    required double clientProtocolVersion,
    ConvexOptional<bool> includeTrashed = const ConvexOptional.absent(),
    ConvexOptional<String> shareToken = const ConvexOptional.absent(),
    required String strategyPublicId,
  });
  ConvexQuery<StrategyGetShellResult> getShell({
    required double clientProtocolVersion,
    ConvexOptional<String> shareToken = const ConvexOptional.absent(),
    required String strategyPublicId,
  });
  ConvexQuery<List<StrategyListContentVersionsResultItem>> listContentVersions({
    required double clientProtocolVersion,
    required List<String> strategyPublicIds,
  });
}

final class _StrategyModule implements StrategyModule {
  const _StrategyModule(this._transport);
  final ConvexTransport _transport;
  @override
  ConvexQuery<StrategyGetFullSnapshotResult> getFullSnapshot({
    ConvexOptional<bool> acceptsPictureIds = const ConvexOptional.absent(),
    ConvexOptional<bool> acceptsTrashedPagesLeftOut =
        const ConvexOptional.absent(),
    required double clientProtocolVersion,
    ConvexOptional<double> elementFieldLevel = const ConvexOptional.absent(),
    ConvexOptional<bool> includeContentVersion = const ConvexOptional.absent(),
    ConvexOptional<String> shareToken = const ConvexOptional.absent(),
    required String strategyPublicId,
  }) {
    final args = encodeStrategyGetFullSnapshotArgs(
      acceptsPictureIds: acceptsPictureIds,
      acceptsTrashedPagesLeftOut: acceptsTrashedPagesLeftOut,
      clientProtocolVersion: clientProtocolVersion,
      elementFieldLevel: elementFieldLevel,
      includeContentVersion: includeContentVersion,
      shareToken: shareToken,
      strategyPublicId: strategyPublicId,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'strategy:getFullSnapshot',
      args: args,
      decode: decodeStrategyGetFullSnapshotResult,
    );
  }

  @override
  ConvexQuery<StrategyGetPageListResult> getPageList({
    ConvexOptional<String> accountSubject = const ConvexOptional.absent(),
    required double clientProtocolVersion,
    ConvexOptional<bool> includeTrashed = const ConvexOptional.absent(),
    ConvexOptional<String> shareToken = const ConvexOptional.absent(),
    required String strategyPublicId,
  }) {
    final args = encodeStrategyGetPageListArgs(
      accountSubject: accountSubject,
      clientProtocolVersion: clientProtocolVersion,
      includeTrashed: includeTrashed,
      shareToken: shareToken,
      strategyPublicId: strategyPublicId,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'strategy:getPageList',
      args: args,
      decode: decodeStrategyGetPageListResult,
    );
  }

  @override
  ConvexQuery<StrategyGetShellResult> getShell({
    required double clientProtocolVersion,
    ConvexOptional<String> shareToken = const ConvexOptional.absent(),
    required String strategyPublicId,
  }) {
    final args = encodeStrategyGetShellArgs(
      clientProtocolVersion: clientProtocolVersion,
      shareToken: shareToken,
      strategyPublicId: strategyPublicId,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'strategy:getShell',
      args: args,
      decode: decodeStrategyGetShellResult,
    );
  }

  @override
  ConvexQuery<List<StrategyListContentVersionsResultItem>> listContentVersions({
    required double clientProtocolVersion,
    required List<String> strategyPublicIds,
  }) {
    final args = encodeStrategyListContentVersionsArgs(
      clientProtocolVersion: clientProtocolVersion,
      strategyPublicIds: strategyPublicIds,
    );
    return ConvexQuery(
      transport: _transport,
      name: 'strategy:listContentVersions',
      args: args,
      decode: decodeStrategyListContentVersionsResult,
    );
  }
}

abstract interface class UsersModule {
  Future<CommunityReportResult> ensureCurrentUser({
    required double clientProtocolVersion,
  });
  ConvexMutation<CommunityReportResult> ensureCurrentUserMutation({
    required double clientProtocolVersion,
  });
  ConvexQuery<UsersMeResult?> me();
}

final class _UsersModule implements UsersModule {
  const _UsersModule(this._transport);
  final ConvexTransport _transport;
  @override
  Future<CommunityReportResult> ensureCurrentUser({
    required double clientProtocolVersion,
  }) => ensureCurrentUserMutation(
    clientProtocolVersion: clientProtocolVersion,
  ).run();
  @override
  ConvexMutation<CommunityReportResult> ensureCurrentUserMutation({
    required double clientProtocolVersion,
  }) {
    final args = encodeUsersEnsureCurrentUserArgs(
      clientProtocolVersion: clientProtocolVersion,
    );
    return ConvexMutation(
      transport: _transport,
      name: 'users:ensureCurrentUser',
      args: args,
      decode: decodeUsersEnsureCurrentUserResult,
    );
  }

  @override
  ConvexQuery<UsersMeResult?> me() {
    final args = encodeUsersMeArgs();
    return ConvexQuery(
      transport: _transport,
      name: 'users:me',
      args: args,
      decode: decodeUsersMeResult,
    );
  }
}
