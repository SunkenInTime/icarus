// GENERATED CODE - DO NOT MODIFY BY HAND.
// Generated from convex/function_spec.json by tool/icarus_convex_codegen.
// ignore_for_file: prefer_const_constructors, unused_element, unused_import

import 'dart:typed_data';

import '../convex_payload_codecs.dart';
import '../transport/convex_transport.dart';

final class ConvexOptional<T> {
  const ConvexOptional.absent() : isPresent = false, _value = null;
  const ConvexOptional.present(T value) : isPresent = true, _value = value;

  final bool isPresent;
  final T? _value;

  T get value {
    if (!isPresent) throw StateError('Optional value is absent');
    return _value as T;
  }
}

final class ConvexDecodingException extends FormatException {
  ConvexDecodingException(this.path, String message) : super('$path: $message');
  final String path;
}

final class ConvexEncodingException extends FormatException {
  ConvexEncodingException(this.path, String message) : super('$path: $message');
  final String path;
}

Never _missing(String path, String field) =>
    throw ConvexDecodingException('$path.$field', 'missing required field');

String _fieldPath(String path, String field) => '$path.$field';

String _indexPath(String path, int index) => '$path[$index]';

Null _decodeNull(ConvexValue value, String path) {
  if (value is ConvexNull) return null;
  throw ConvexDecodingException(path, 'expected null');
}

bool _decodeBoolean(ConvexValue value, String path) {
  if (value case ConvexBoolean(:final value)) return value;
  throw ConvexDecodingException(path, 'expected boolean');
}

double _decodeNumber(ConvexValue value, String path) {
  if (value case ConvexFloat(:final value)) return value;
  if (value case ConvexInteger(:final value)) return value.toDouble();
  throw ConvexDecodingException(path, 'expected number');
}

ConvexValue _encodeNumber(double value, String path) {
  return ConvexFloat(value);
}

BigInt _decodeBigInt(ConvexValue value, String path) {
  if (value case ConvexBigInt(:final value)) return value;
  throw ConvexDecodingException(path, 'expected bigint');
}

String _decodeString(ConvexValue value, String path) {
  if (value case ConvexString(:final value)) return value;
  throw ConvexDecodingException(path, 'expected string');
}

Uint8List _decodeBytes(ConvexValue value, String path) {
  if (value case ConvexBytes(:final value)) return Uint8List.fromList(value);
  throw ConvexDecodingException(path, 'expected bytes');
}

ConvexArray _decodeArray(ConvexValue value, String path) {
  if (value is ConvexArray) return value;
  throw ConvexDecodingException(path, 'expected array');
}

ConvexObject _decodeObject(ConvexValue value, String path) {
  if (value is ConvexObject) return value;
  throw ConvexDecodingException(path, 'expected object');
}

T _expectLiteral<T>(T value, T expected, String path) {
  if (value == expected) return value;
  throw ConvexDecodingException(path, 'expected literal $expected');
}

T _decodePayload<T>(T Function() decode, String path) {
  try {
    return decode();
  } on FormatException catch (error) {
    throw ConvexDecodingException(path, error.message);
  }
}

ConvexValue _encodePayload(ConvexValue Function() encode, String path) {
  try {
    return encode();
  } on FormatException catch (error) {
    throw ConvexEncodingException(path, error.message);
  }
}

ConvexValue _decodeRaw(
  ConvexValue value,
  String path,
  bool Function(ConvexValue) accepts,
) {
  if (accepts(value)) return value;
  throw ConvexDecodingException(path, 'value does not satisfy closed union');
}

enum CommunityGetPostResultPostSide {
  attack('attack'),
  defense('defense'),
  mixed('mixed');

  const CommunityGetPostResultPostSide(this.wireName);
  final String wireName;

  static CommunityGetPostResultPostSide fromWireName(
    String wireName,
    String path,
  ) {
    for (final value in values) {
      if (value.wireName == wireName) return value;
    }
    throw ConvexDecodingException(
      path,
      'unknown CommunityGetPostResultPostSide $wireName',
    );
  }
}

enum CommunityGetPostResultStatus {
  hidden('hidden'),
  listed('listed'),
  removed('removed');

  const CommunityGetPostResultStatus(this.wireName);
  final String wireName;

  static CommunityGetPostResultStatus fromWireName(
    String wireName,
    String path,
  ) {
    for (final value in values) {
      if (value.wireName == wireName) return value;
    }
    throw ConvexDecodingException(
      path,
      'unknown CommunityGetPostResultStatus $wireName',
    );
  }
}

enum CommunityGetReportsResultItemReason {
  link('link'),
  offensive('offensive'),
  picture('picture'),
  spam('spam'),
  stolen('stolen');

  const CommunityGetReportsResultItemReason(this.wireName);
  final String wireName;

  static CommunityGetReportsResultItemReason fromWireName(
    String wireName,
    String path,
  ) {
    for (final value in values) {
      if (value.wireName == wireName) return value;
    }
    throw ConvexDecodingException(
      path,
      'unknown CommunityGetReportsResultItemReason $wireName',
    );
  }
}

enum CommunityListPostsArgsSide {
  attack('attack'),
  defense('defense');

  const CommunityListPostsArgsSide(this.wireName);
  final String wireName;

  static CommunityListPostsArgsSide fromWireName(String wireName, String path) {
    for (final value in values) {
      if (value.wireName == wireName) return value;
    }
    throw ConvexDecodingException(
      path,
      'unknown CommunityListPostsArgsSide $wireName',
    );
  }
}

enum CommunityListPostsArgsSort {
  newValue('new'),
  top('top'),
  trending('trending');

  const CommunityListPostsArgsSort(this.wireName);
  final String wireName;

  static CommunityListPostsArgsSort fromWireName(String wireName, String path) {
    for (final value in values) {
      if (value.wireName == wireName) return value;
    }
    throw ConvexDecodingException(
      path,
      'unknown CommunityListPostsArgsSort $wireName',
    );
  }
}

enum CommunityReviewArgsDecision {
  ban('ban'),
  remove('remove'),
  restore('restore');

  const CommunityReviewArgsDecision(this.wireName);
  final String wireName;

  static CommunityReviewArgsDecision fromWireName(
    String wireName,
    String path,
  ) {
    for (final value in values) {
      if (value.wireName == wireName) return value;
    }
    throw ConvexDecodingException(
      path,
      'unknown CommunityReviewArgsDecision $wireName',
    );
  }
}

enum ElementsListForPageResultItemElementType {
  ability('ability'),
  agent('agent'),
  drawing('drawing'),
  image('image'),
  text('text'),
  utility('utility');

  const ElementsListForPageResultItemElementType(this.wireName);
  final String wireName;

  static ElementsListForPageResultItemElementType fromWireName(
    String wireName,
    String path,
  ) {
    for (final value in values) {
      if (value.wireName == wireName) return value;
    }
    throw ConvexDecodingException(
      path,
      'unknown ElementsListForPageResultItemElementType $wireName',
    );
  }
}

enum FoldersListTreeArgsScope {
  all('all'),
  owned('owned'),
  shared('shared');

  const FoldersListTreeArgsScope(this.wireName);
  final String wireName;

  static FoldersListTreeArgsScope fromWireName(String wireName, String path) {
    for (final value in values) {
      if (value.wireName == wireName) return value;
    }
    throw ConvexDecodingException(
      path,
      'unknown FoldersListTreeArgsScope $wireName',
    );
  }
}

enum FoldersListTreeResultItemRole {
  editor('editor'),
  owner('owner'),
  viewer('viewer');

  const FoldersListTreeResultItemRole(this.wireName);
  final String wireName;

  static FoldersListTreeResultItemRole fromWireName(
    String wireName,
    String path,
  ) {
    for (final value in values) {
      if (value.wireName == wireName) return value;
    }
    throw ConvexDecodingException(
      path,
      'unknown FoldersListTreeResultItemRole $wireName',
    );
  }
}

enum HealthPingResult {
  ok('ok');

  const HealthPingResult(this.wireName);
  final String wireName;

  static HealthPingResult fromWireName(String wireName, String path) {
    for (final value in values) {
      if (value.wireName == wireName) return value;
    }
    throw ConvexDecodingException(path, 'unknown HealthPingResult $wireName');
  }
}

enum ImagesCompleteUploadArgsProvider {
  convex('convex'),
  r2('r2');

  const ImagesCompleteUploadArgsProvider(this.wireName);
  final String wireName;

  static ImagesCompleteUploadArgsProvider fromWireName(
    String wireName,
    String path,
  ) {
    for (final value in values) {
      if (value.wireName == wireName) return value;
    }
    throw ConvexDecodingException(
      path,
      'unknown ImagesCompleteUploadArgsProvider $wireName',
    );
  }
}

enum ImagesGenerateUploadUrlResultProvider {
  r2('r2');

  const ImagesGenerateUploadUrlResultProvider(this.wireName);
  final String wireName;

  static ImagesGenerateUploadUrlResultProvider fromWireName(
    String wireName,
    String path,
  ) {
    for (final value in values) {
      if (value.wireName == wireName) return value;
    }
    throw ConvexDecodingException(
      path,
      'unknown ImagesGenerateUploadUrlResultProvider $wireName',
    );
  }
}

enum ImagesListForStrategyResultItemUploadStatus {
  active('active'),
  deleted('deleted'),
  failed('failed'),
  pending('pending');

  const ImagesListForStrategyResultItemUploadStatus(this.wireName);
  final String wireName;

  static ImagesListForStrategyResultItemUploadStatus fromWireName(
    String wireName,
    String path,
  ) {
    for (final value in values) {
      if (value.wireName == wireName) return value;
    }
    throw ConvexDecodingException(
      path,
      'unknown ImagesListForStrategyResultItemUploadStatus $wireName',
    );
  }
}

enum InvitesCreateArgsRole {
  editor('editor'),
  viewer('viewer');

  const InvitesCreateArgsRole(this.wireName);
  final String wireName;

  static InvitesCreateArgsRole fromWireName(String wireName, String path) {
    for (final value in values) {
      if (value.wireName == wireName) return value;
    }
    throw ConvexDecodingException(
      path,
      'unknown InvitesCreateArgsRole $wireName',
    );
  }
}

enum OpsApplyBatchResultResultsItemRejectedReason {
  alreadyExists('already_exists'),
  deleted('deleted'),
  elementStrategyMismatch('element_strategy_mismatch'),
  fieldConflict('field_conflict'),
  lineupStrategyMismatch('lineup_strategy_mismatch'),
  mergeInvalid('merge_invalid'),
  missingExpectedRevision('missing_expected_revision'),
  notFound('not_found'),
  pageStrategyMismatch('page_strategy_mismatch'),
  revisionMismatch('revision_mismatch'),
  rowReplaced('row_replaced');

  const OpsApplyBatchResultResultsItemRejectedReason(this.wireName);
  final String wireName;

  static OpsApplyBatchResultResultsItemRejectedReason fromWireName(
    String wireName,
    String path,
  ) {
    for (final value in values) {
      if (value.wireName == wireName) return value;
    }
    throw ConvexDecodingException(
      path,
      'unknown OpsApplyBatchResultResultsItemRejectedReason $wireName',
    );
  }
}

enum SharesCreateArgsTargetType {
  folder('folder'),
  strategy('strategy');

  const SharesCreateArgsTargetType(this.wireName);
  final String wireName;

  static SharesCreateArgsTargetType fromWireName(String wireName, String path) {
    for (final value in values) {
      if (value.wireName == wireName) return value;
    }
    throw ConvexDecodingException(
      path,
      'unknown SharesCreateArgsTargetType $wireName',
    );
  }
}

enum StrategiesAbandonMoveResultOutcome {
  deleted('deleted'),
  finished('finished'),
  missing('missing');

  const StrategiesAbandonMoveResultOutcome(this.wireName);
  final String wireName;

  static StrategiesAbandonMoveResultOutcome fromWireName(
    String wireName,
    String path,
  ) {
    for (final value in values) {
      if (value.wireName == wireName) return value;
    }
    throw ConvexDecodingException(
      path,
      'unknown StrategiesAbandonMoveResultOutcome $wireName',
    );
  }
}

enum StrategiesListForFolderResultItemAttackLabel {
  attack('Attack'),
  defend('Defend'),
  mixed('Mixed'),
  unknown('Unknown');

  const StrategiesListForFolderResultItemAttackLabel(this.wireName);
  final String wireName;

  static StrategiesListForFolderResultItemAttackLabel fromWireName(
    String wireName,
    String path,
  ) {
    for (final value in values) {
      if (value.wireName == wireName) return value;
    }
    throw ConvexDecodingException(
      path,
      'unknown StrategiesListForFolderResultItemAttackLabel $wireName',
    );
  }
}

sealed class ImagesCompleteUploadResult {
  const ImagesCompleteUploadResult();

  factory ImagesCompleteUploadResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    final discriminator = _decodeString(
      object.value['provider'] ?? _missing(path, 'provider'),
      '$path.provider',
    );
    return switch (discriminator) {
      'convex' => ImagesCompleteUploadResultConvex.decode(value, path),
      'r2' => ImagesCompleteUploadResultR2.decode(value, path),
      _ => throw ConvexDecodingException(
        path,
        'unknown discriminator $discriminator',
      ),
    };
  }

  ConvexObject encode(String path);
}

sealed class OpsApplyBatchArgsOpsItem {
  const OpsApplyBatchArgsOpsItem();

  factory OpsApplyBatchArgsOpsItem.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    final discriminator = _decodeString(
      object.value['type'] ?? _missing(path, 'type'),
      '$path.type',
    );
    return switch (discriminator) {
      'strategy.patch' => OpsApplyBatchArgsOpsItemStrategyPatch.decode(
        value,
        path,
      ),
      'page.add' => OpsApplyBatchArgsOpsItemPageAdd.decode(value, path),
      'page.patch' => OpsApplyBatchArgsOpsItemPagePatch.decode(value, path),
      'page.delete' => OpsApplyBatchArgsOpsItemPageDelete.decode(value, path),
      'page.reorder' => OpsApplyBatchArgsOpsItemPageReorder.decode(value, path),
      'page.restore' => OpsApplyBatchArgsOpsItemPageRestore.decode(value, path),
      'pageContent.patch' => OpsApplyBatchArgsOpsItemPageContentPatch.decode(
        value,
        path,
      ),
      'element.add' => OpsApplyBatchArgsOpsItemElementAdd.decode(value, path),
      'element.patch' => OpsApplyBatchArgsOpsItemElementPatch.decode(
        value,
        path,
      ),
      'element.delete' => OpsApplyBatchArgsOpsItemElementDelete.decode(
        value,
        path,
      ),
      'element.reorder' => OpsApplyBatchArgsOpsItemElementReorder.decode(
        value,
        path,
      ),
      'lineup.add' => OpsApplyBatchArgsOpsItemLineupAdd.decode(value, path),
      'lineup.patch' => OpsApplyBatchArgsOpsItemLineupPatch.decode(value, path),
      'lineup.delete' => OpsApplyBatchArgsOpsItemLineupDelete.decode(
        value,
        path,
      ),
      'lineup.reorder' => OpsApplyBatchArgsOpsItemLineupReorder.decode(
        value,
        path,
      ),
      _ => throw ConvexDecodingException(
        path,
        'unknown discriminator $discriminator',
      ),
    };
  }

  ConvexObject encode(String path);
}

sealed class OpsApplyBatchResultResultsItem {
  const OpsApplyBatchResultResultsItem();

  factory OpsApplyBatchResultResultsItem.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    final discriminator = _decodeString(
      object.value['status'] ?? _missing(path, 'status'),
      '$path.status',
    );
    return switch (discriminator) {
      'applied' => OpsApplyBatchResultResultsItemApplied.decode(value, path),
      'noop' => OpsApplyBatchResultResultsItemNoop.decode(value, path),
      'rejected' => OpsApplyBatchResultResultsItemRejected.decode(value, path),
      'failed' => OpsApplyBatchResultResultsItemFailed.decode(value, path),
      _ => throw ConvexDecodingException(
        path,
        'unknown discriminator $discriminator',
      ),
    };
  }

  ConvexObject encode(String path);
}

sealed class OpsApplyBatchResultResultsItemRejectedCurrent {
  const OpsApplyBatchResultResultsItemRejectedCurrent();

  factory OpsApplyBatchResultResultsItemRejectedCurrent.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    final discriminator = _decodeString(
      object.value['type'] ?? _missing(path, 'type'),
      '$path.type',
    );
    return switch (discriminator) {
      'strategy' =>
        OpsApplyBatchResultResultsItemRejectedCurrentStrategy.decode(
          value,
          path,
        ),
      'page' => OpsApplyBatchResultResultsItemRejectedCurrentPage.decode(
        value,
        path,
      ),
      'pageContent' =>
        OpsApplyBatchResultResultsItemRejectedCurrentPageContent.decode(
          value,
          path,
        ),
      'element' => OpsApplyBatchResultResultsItemRejectedCurrentElement.decode(
        value,
        path,
      ),
      'lineup' => OpsApplyBatchResultResultsItemRejectedCurrentLineup.decode(
        value,
        path,
      ),
      _ => throw ConvexDecodingException(
        path,
        'unknown discriminator $discriminator',
      ),
    };
  }

  ConvexObject encode(String path);
}

sealed class SharesPreviewResult {
  const SharesPreviewResult();

  factory SharesPreviewResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    final discriminator = _decodeString(
      object.value['targetType'] ?? _missing(path, 'targetType'),
      '$path.targetType',
    );
    return switch (discriminator) {
      'strategy' => SharesPreviewResultStrategy.decode(value, path),
      'folder' => SharesPreviewResultFolder.decode(value, path),
      _ => throw ConvexDecodingException(
        path,
        'unknown discriminator $discriminator',
      ),
    };
  }

  ConvexObject encode(String path);
}

sealed class SharesRedeemResult {
  const SharesRedeemResult();

  factory SharesRedeemResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    final discriminator = _decodeString(
      object.value['targetType'] ?? _missing(path, 'targetType'),
      '$path.targetType',
    );
    return switch (discriminator) {
      'strategy' => SharesRedeemResultStrategy.decode(value, path),
      'folder' => SharesRedeemResultFolder.decode(value, path),
      _ => throw ConvexDecodingException(
        path,
        'unknown discriminator $discriminator',
      ),
    };
  }

  ConvexObject encode(String path);
}

sealed class SharesResolveResult {
  const SharesResolveResult();

  factory SharesResolveResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    final discriminator = _decodeString(
      object.value['targetType'] ?? _missing(path, 'targetType'),
      '$path.targetType',
    );
    return switch (discriminator) {
      'strategy' => SharesResolveResultStrategy.decode(value, path),
      'folder' => SharesResolveResultFolder.decode(value, path),
      _ => throw ConvexDecodingException(
        path,
        'unknown discriminator $discriminator',
      ),
    };
  }

  ConvexObject encode(String path);
}

sealed class StrategyListContentVersionsResultItem {
  const StrategyListContentVersionsResultItem();

  factory StrategyListContentVersionsResultItem.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    final discriminator = _decodeString(
      object.value['status'] ?? _missing(path, 'status'),
      '$path.status',
    );
    return switch (discriminator) {
      'found' => StrategyListContentVersionsResultItemFound.decode(value, path),
      'gone' => StrategyListContentVersionsResultItemGone.decode(value, path),
      _ => throw ConvexDecodingException(
        path,
        'unknown discriminator $discriminator',
      ),
    };
  }

  ConvexObject encode(String path);
}

final class CommunityGetPostPreviewResult {
  const CommunityGetPostPreviewResult({
    required this.agentTypes,
    required this.mapData,
    required this.name,
    required this.side,
  });
  final List<String> agentTypes;
  final String mapData;
  final String name;
  final CommunityGetPostResultPostSide side;

  factory CommunityGetPostPreviewResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return CommunityGetPostPreviewResult(
      agentTypes:
          _decodeArray(
                object.value['agentTypes'] ?? _missing(path, 'agentTypes'),
                '$path.agentTypes',
              ).value.indexed
              .map(
                (entry) => _decodeString(
                  entry.$2,
                  _indexPath('$path.agentTypes', entry.$1),
                ),
              )
              .toList(growable: false),
      mapData: _decodeString(
        object.value['mapData'] ?? _missing(path, 'mapData'),
        '$path.mapData',
      ),
      name: _decodeString(
        object.value['name'] ?? _missing(path, 'name'),
        '$path.name',
      ),
      side: CommunityGetPostResultPostSide.fromWireName(
        _decodeString(
          object.value['side'] ?? _missing(path, 'side'),
          '$path.side',
        ),
        '$path.side',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'agentTypes': ConvexArray(
        agentTypes.indexed
            .map((entry) => ConvexString(entry.$2))
            .toList(growable: false),
      ),
      'mapData': ConvexString(mapData),
      'name': ConvexString(name),
      'side': ConvexString(side.wireName),
    });
  }
}

final class CommunityGetPostResult {
  const CommunityGetPostResult({required this.post, required this.status});
  final CommunityGetPostResultPost post;
  final CommunityGetPostResultStatus status;

  factory CommunityGetPostResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return CommunityGetPostResult(
      post: CommunityGetPostResultPost.decode(
        object.value['post'] ?? _missing(path, 'post'),
        '$path.post',
      ),
      status: CommunityGetPostResultStatus.fromWireName(
        _decodeString(
          object.value['status'] ?? _missing(path, 'status'),
          '$path.status',
        ),
        '$path.status',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'post': post.encode('$path.post'),
      'status': ConvexString(status.wireName),
    });
  }
}

final class CommunityGetPostResultPost {
  const CommunityGetPostResultPost({
    required this.agentTypes,
    required this.authorAvatarUrl,
    required this.authorName,
    required this.lineupCount,
    required this.mapData,
    required this.pageCount,
    required this.publicId,
    required this.publishedAt,
    required this.shareToken,
    required this.side,
    required this.starCount,
    required this.strategyPublicId,
    required this.title,
  });
  final List<String> agentTypes;
  final String? authorAvatarUrl;
  final String? authorName;
  final double lineupCount;
  final String mapData;
  final double pageCount;
  final String publicId;
  final double publishedAt;
  final String shareToken;
  final CommunityGetPostResultPostSide side;
  final double starCount;
  final String strategyPublicId;
  final String title;

  factory CommunityGetPostResultPost.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return CommunityGetPostResultPost(
      agentTypes:
          _decodeArray(
                object.value['agentTypes'] ?? _missing(path, 'agentTypes'),
                '$path.agentTypes',
              ).value.indexed
              .map(
                (entry) => _decodeString(
                  entry.$2,
                  _indexPath('$path.agentTypes', entry.$1),
                ),
              )
              .toList(growable: false),
      authorAvatarUrl:
          (object.value['authorAvatarUrl'] ?? _missing(path, 'authorAvatarUrl'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['authorAvatarUrl'] ??
                  _missing(path, 'authorAvatarUrl'),
              '$path.authorAvatarUrl',
            ),
      authorName:
          (object.value['authorName'] ?? _missing(path, 'authorName'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['authorName'] ?? _missing(path, 'authorName'),
              '$path.authorName',
            ),
      lineupCount: _decodeNumber(
        object.value['lineupCount'] ?? _missing(path, 'lineupCount'),
        '$path.lineupCount',
      ),
      mapData: _decodeString(
        object.value['mapData'] ?? _missing(path, 'mapData'),
        '$path.mapData',
      ),
      pageCount: _decodeNumber(
        object.value['pageCount'] ?? _missing(path, 'pageCount'),
        '$path.pageCount',
      ),
      publicId: _decodeString(
        object.value['publicId'] ?? _missing(path, 'publicId'),
        '$path.publicId',
      ),
      publishedAt: _decodeNumber(
        object.value['publishedAt'] ?? _missing(path, 'publishedAt'),
        '$path.publishedAt',
      ),
      shareToken: _decodeString(
        object.value['shareToken'] ?? _missing(path, 'shareToken'),
        '$path.shareToken',
      ),
      side: CommunityGetPostResultPostSide.fromWireName(
        _decodeString(
          object.value['side'] ?? _missing(path, 'side'),
          '$path.side',
        ),
        '$path.side',
      ),
      starCount: _decodeNumber(
        object.value['starCount'] ?? _missing(path, 'starCount'),
        '$path.starCount',
      ),
      strategyPublicId: _decodeString(
        object.value['strategyPublicId'] ?? _missing(path, 'strategyPublicId'),
        '$path.strategyPublicId',
      ),
      title: _decodeString(
        object.value['title'] ?? _missing(path, 'title'),
        '$path.title',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'agentTypes': ConvexArray(
        agentTypes.indexed
            .map((entry) => ConvexString(entry.$2))
            .toList(growable: false),
      ),
      'authorAvatarUrl': authorAvatarUrl == null
          ? const ConvexNull()
          : ConvexString(authorAvatarUrl!),
      'authorName': authorName == null
          ? const ConvexNull()
          : ConvexString(authorName!),
      'lineupCount': _encodeNumber(lineupCount, '$path.lineupCount'),
      'mapData': ConvexString(mapData),
      'pageCount': _encodeNumber(pageCount, '$path.pageCount'),
      'publicId': ConvexString(publicId),
      'publishedAt': _encodeNumber(publishedAt, '$path.publishedAt'),
      'shareToken': ConvexString(shareToken),
      'side': ConvexString(side.wireName),
      'starCount': _encodeNumber(starCount, '$path.starCount'),
      'strategyPublicId': ConvexString(strategyPublicId),
      'title': ConvexString(title),
    });
  }
}

final class CommunityGetReportsResultItem {
  const CommunityGetReportsResultItem({
    required this.count,
    required this.notes,
    required this.reason,
  });
  final double count;
  final List<String> notes;
  final CommunityGetReportsResultItemReason reason;

  factory CommunityGetReportsResultItem.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return CommunityGetReportsResultItem(
      count: _decodeNumber(
        object.value['count'] ?? _missing(path, 'count'),
        '$path.count',
      ),
      notes:
          _decodeArray(
                object.value['notes'] ?? _missing(path, 'notes'),
                '$path.notes',
              ).value.indexed
              .map(
                (entry) => _decodeString(
                  entry.$2,
                  _indexPath('$path.notes', entry.$1),
                ),
              )
              .toList(growable: false),
      reason: CommunityGetReportsResultItemReason.fromWireName(
        _decodeString(
          object.value['reason'] ?? _missing(path, 'reason'),
          '$path.reason',
        ),
        '$path.reason',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'count': _encodeNumber(count, '$path.count'),
      'notes': ConvexArray(
        notes.indexed
            .map((entry) => ConvexString(entry.$2))
            .toList(growable: false),
      ),
      'reason': ConvexString(reason.wireName),
    });
  }
}

final class CommunityGetSourceChangedResult {
  const CommunityGetSourceChangedResult({
    required this.changed,
    required this.sourceExists,
  });
  final bool changed;
  final bool sourceExists;

  factory CommunityGetSourceChangedResult.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return CommunityGetSourceChangedResult(
      changed: _decodeBoolean(
        object.value['changed'] ?? _missing(path, 'changed'),
        '$path.changed',
      ),
      sourceExists: _decodeBoolean(
        object.value['sourceExists'] ?? _missing(path, 'sourceExists'),
        '$path.sourceExists',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'changed': ConvexBoolean(changed),
      'sourceExists': ConvexBoolean(sourceExists),
    });
  }
}

final class CommunityGetViewerResult {
  const CommunityGetViewerResult({
    required this.authorName,
    required this.canPost,
    required this.isReviewer,
  });
  final String? authorName;
  final bool canPost;
  final bool isReviewer;

  factory CommunityGetViewerResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return CommunityGetViewerResult(
      authorName:
          (object.value['authorName'] ?? _missing(path, 'authorName'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['authorName'] ?? _missing(path, 'authorName'),
              '$path.authorName',
            ),
      canPost: _decodeBoolean(
        object.value['canPost'] ?? _missing(path, 'canPost'),
        '$path.canPost',
      ),
      isReviewer: _decodeBoolean(
        object.value['isReviewer'] ?? _missing(path, 'isReviewer'),
        '$path.isReviewer',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'authorName': authorName == null
          ? const ConvexNull()
          : ConvexString(authorName!),
      'canPost': ConvexBoolean(canPost),
      'isReviewer': ConvexBoolean(isReviewer),
    });
  }
}

final class CommunityListForReviewResultItem {
  const CommunityListForReviewResultItem({
    required this.hidden,
    required this.post,
    required this.reportCount,
  });
  final bool hidden;
  final CommunityGetPostResultPost post;
  final double reportCount;

  factory CommunityListForReviewResultItem.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return CommunityListForReviewResultItem(
      hidden: _decodeBoolean(
        object.value['hidden'] ?? _missing(path, 'hidden'),
        '$path.hidden',
      ),
      post: CommunityGetPostResultPost.decode(
        object.value['post'] ?? _missing(path, 'post'),
        '$path.post',
      ),
      reportCount: _decodeNumber(
        object.value['reportCount'] ?? _missing(path, 'reportCount'),
        '$path.reportCount',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'hidden': ConvexBoolean(hidden),
      'post': post.encode('$path.post'),
      'reportCount': _encodeNumber(reportCount, '$path.reportCount'),
    });
  }
}

final class CommunityListMineResultItem {
  const CommunityListMineResultItem({
    required this.copyCount,
    required this.post,
    required this.sourceStrategyPublicId,
    required this.status,
    required this.updatedAt,
  });
  final double copyCount;
  final CommunityGetPostResultPost post;
  final String sourceStrategyPublicId;
  final CommunityGetPostResultStatus status;
  final double updatedAt;

  factory CommunityListMineResultItem.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return CommunityListMineResultItem(
      copyCount: _decodeNumber(
        object.value['copyCount'] ?? _missing(path, 'copyCount'),
        '$path.copyCount',
      ),
      post: CommunityGetPostResultPost.decode(
        object.value['post'] ?? _missing(path, 'post'),
        '$path.post',
      ),
      sourceStrategyPublicId: _decodeString(
        object.value['sourceStrategyPublicId'] ??
            _missing(path, 'sourceStrategyPublicId'),
        '$path.sourceStrategyPublicId',
      ),
      status: CommunityGetPostResultStatus.fromWireName(
        _decodeString(
          object.value['status'] ?? _missing(path, 'status'),
          '$path.status',
        ),
        '$path.status',
      ),
      updatedAt: _decodeNumber(
        object.value['updatedAt'] ?? _missing(path, 'updatedAt'),
        '$path.updatedAt',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'copyCount': _encodeNumber(copyCount, '$path.copyCount'),
      'post': post.encode('$path.post'),
      'sourceStrategyPublicId': ConvexString(sourceStrategyPublicId),
      'status': ConvexString(status.wireName),
      'updatedAt': _encodeNumber(updatedAt, '$path.updatedAt'),
    });
  }
}

final class CommunityListMyCopiesResultItem {
  const CommunityListMyCopiesResultItem({
    required this.postPublicId,
    required this.strategyPublicId,
  });
  final String postPublicId;
  final String strategyPublicId;

  factory CommunityListMyCopiesResultItem.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return CommunityListMyCopiesResultItem(
      postPublicId: _decodeString(
        object.value['postPublicId'] ?? _missing(path, 'postPublicId'),
        '$path.postPublicId',
      ),
      strategyPublicId: _decodeString(
        object.value['strategyPublicId'] ?? _missing(path, 'strategyPublicId'),
        '$path.strategyPublicId',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'postPublicId': ConvexString(postPublicId),
      'strategyPublicId': ConvexString(strategyPublicId),
    });
  }
}

final class CommunityListPostableResultItem {
  const CommunityListPostableResultItem({
    required this.mapData,
    required this.name,
    required this.postPublicId,
    required this.strategyPublicId,
    required this.updatedAt,
  });
  final String mapData;
  final String name;
  final String? postPublicId;
  final String strategyPublicId;
  final double updatedAt;

  factory CommunityListPostableResultItem.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return CommunityListPostableResultItem(
      mapData: _decodeString(
        object.value['mapData'] ?? _missing(path, 'mapData'),
        '$path.mapData',
      ),
      name: _decodeString(
        object.value['name'] ?? _missing(path, 'name'),
        '$path.name',
      ),
      postPublicId:
          (object.value['postPublicId'] ?? _missing(path, 'postPublicId'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['postPublicId'] ?? _missing(path, 'postPublicId'),
              '$path.postPublicId',
            ),
      strategyPublicId: _decodeString(
        object.value['strategyPublicId'] ?? _missing(path, 'strategyPublicId'),
        '$path.strategyPublicId',
      ),
      updatedAt: _decodeNumber(
        object.value['updatedAt'] ?? _missing(path, 'updatedAt'),
        '$path.updatedAt',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'mapData': ConvexString(mapData),
      'name': ConvexString(name),
      'postPublicId': postPublicId == null
          ? const ConvexNull()
          : ConvexString(postPublicId!),
      'strategyPublicId': ConvexString(strategyPublicId),
      'updatedAt': _encodeNumber(updatedAt, '$path.updatedAt'),
    });
  }
}

final class CommunityListPostsResult {
  const CommunityListPostsResult({
    required this.nextCursor,
    required this.posts,
  });
  final String? nextCursor;
  final List<CommunityGetPostResultPost> posts;

  factory CommunityListPostsResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return CommunityListPostsResult(
      nextCursor:
          (object.value['nextCursor'] ?? _missing(path, 'nextCursor'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['nextCursor'] ?? _missing(path, 'nextCursor'),
              '$path.nextCursor',
            ),
      posts:
          _decodeArray(
                object.value['posts'] ?? _missing(path, 'posts'),
                '$path.posts',
              ).value.indexed
              .map(
                (entry) => CommunityGetPostResultPost.decode(
                  entry.$2,
                  _indexPath('$path.posts', entry.$1),
                ),
              )
              .toList(growable: false),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'nextCursor': nextCursor == null
          ? const ConvexNull()
          : ConvexString(nextCursor!),
      'posts': ConvexArray(
        posts.indexed
            .map(
              (entry) => entry.$2.encode(_indexPath('$path.posts', entry.$1)),
            )
            .toList(growable: false),
      ),
    });
  }
}

final class CommunityPublishResult {
  const CommunityPublishResult({required this.ok, required this.postPublicId});
  final bool ok;
  final String postPublicId;

  factory CommunityPublishResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return CommunityPublishResult(
      ok: _expectLiteral(
        _decodeBoolean(object.value['ok'] ?? _missing(path, 'ok'), '$path.ok'),
        true,
        '$path.ok',
      ),
      postPublicId: _decodeString(
        object.value['postPublicId'] ?? _missing(path, 'postPublicId'),
        '$path.postPublicId',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'ok': ConvexBoolean(_expectLiteral(ok, true, '$path.ok')),
      'postPublicId': ConvexString(postPublicId),
    });
  }
}

final class CommunityReportResult {
  const CommunityReportResult({required this.ok});
  final bool ok;

  factory CommunityReportResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return CommunityReportResult(
      ok: _expectLiteral(
        _decodeBoolean(object.value['ok'] ?? _missing(path, 'ok'), '$path.ok'),
        true,
        '$path.ok',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'ok': ConvexBoolean(_expectLiteral(ok, true, '$path.ok')),
    });
  }
}

final class ElementsListForPageResultItem {
  const ElementsListForPageResultItem({
    required this.createdAt,
    required this.deleted,
    required this.elementType,
    required this.pagePublicId,
    required this.payload,
    required this.publicId,
    required this.revision,
    required this.sortIndex,
    required this.strategyPublicId,
    required this.updatedAt,
  });
  final double createdAt;
  final bool deleted;
  final ElementsListForPageResultItemElementType elementType;
  final String pagePublicId;
  final CloudPayload payload;
  final String publicId;
  final double revision;
  final double sortIndex;
  final String strategyPublicId;
  final double updatedAt;

  factory ElementsListForPageResultItem.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return ElementsListForPageResultItem(
      createdAt: _decodeNumber(
        object.value['createdAt'] ?? _missing(path, 'createdAt'),
        '$path.createdAt',
      ),
      deleted: _decodeBoolean(
        object.value['deleted'] ?? _missing(path, 'deleted'),
        '$path.deleted',
      ),
      elementType: ElementsListForPageResultItemElementType.fromWireName(
        _decodeString(
          object.value['elementType'] ?? _missing(path, 'elementType'),
          '$path.elementType',
        ),
        '$path.elementType',
      ),
      pagePublicId: _decodeString(
        object.value['pagePublicId'] ?? _missing(path, 'pagePublicId'),
        '$path.pagePublicId',
      ),
      payload: _decodeElementsListForPageResultItemPayload(
        object.value['payload'] ?? _missing(path, 'payload'),
        '$path.payload',
      ),
      publicId: _decodeString(
        object.value['publicId'] ?? _missing(path, 'publicId'),
        '$path.publicId',
      ),
      revision: _decodeNumber(
        object.value['revision'] ?? _missing(path, 'revision'),
        '$path.revision',
      ),
      sortIndex: _decodeNumber(
        object.value['sortIndex'] ?? _missing(path, 'sortIndex'),
        '$path.sortIndex',
      ),
      strategyPublicId: _decodeString(
        object.value['strategyPublicId'] ?? _missing(path, 'strategyPublicId'),
        '$path.strategyPublicId',
      ),
      updatedAt: _decodeNumber(
        object.value['updatedAt'] ?? _missing(path, 'updatedAt'),
        '$path.updatedAt',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'createdAt': _encodeNumber(createdAt, '$path.createdAt'),
      'deleted': ConvexBoolean(deleted),
      'elementType': ConvexString(elementType.wireName),
      'pagePublicId': ConvexString(pagePublicId),
      'payload': _encodeElementsListForPageResultItemPayload(
        payload,
        '$path.payload',
      ),
      'publicId': ConvexString(publicId),
      'revision': _encodeNumber(revision, '$path.revision'),
      'sortIndex': _encodeNumber(sortIndex, '$path.sortIndex'),
      'strategyPublicId': ConvexString(strategyPublicId),
      'updatedAt': _encodeNumber(updatedAt, '$path.updatedAt'),
    });
  }
}

final class FoldersListTreeResultItem {
  const FoldersListTreeResultItem({
    required this.agentTypes,
    required this.color,
    required this.createdAt,
    required this.customColorValue,
    required this.iconCodePoint,
    required this.iconFontFamily,
    required this.iconFontPackage,
    required this.iconId,
    required this.mapPeeks,
    required this.name,
    required this.parentFolderPublicId,
    required this.publicId,
    required this.role,
    required this.strategyCount,
    required this.updatedAt,
    this.newestEditAt = const ConvexOptional.absent(),
  });
  final List<String> agentTypes;
  final String? color;
  final double createdAt;
  final double? customColorValue;
  final double? iconCodePoint;
  final String? iconFontFamily;
  final String? iconFontPackage;
  final double? iconId;
  final List<String> mapPeeks;
  final String name;
  final ConvexOptional<double> newestEditAt;
  final String? parentFolderPublicId;
  final String publicId;
  final FoldersListTreeResultItemRole role;
  final double strategyCount;
  final double updatedAt;

  factory FoldersListTreeResultItem.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return FoldersListTreeResultItem(
      agentTypes:
          _decodeArray(
                object.value['agentTypes'] ?? _missing(path, 'agentTypes'),
                '$path.agentTypes',
              ).value.indexed
              .map(
                (entry) => _decodeString(
                  entry.$2,
                  _indexPath('$path.agentTypes', entry.$1),
                ),
              )
              .toList(growable: false),
      color: (object.value['color'] ?? _missing(path, 'color')) is ConvexNull
          ? null
          : _decodeString(
              object.value['color'] ?? _missing(path, 'color'),
              '$path.color',
            ),
      createdAt: _decodeNumber(
        object.value['createdAt'] ?? _missing(path, 'createdAt'),
        '$path.createdAt',
      ),
      customColorValue:
          (object.value['customColorValue'] ??
                  _missing(path, 'customColorValue'))
              is ConvexNull
          ? null
          : _decodeNumber(
              object.value['customColorValue'] ??
                  _missing(path, 'customColorValue'),
              '$path.customColorValue',
            ),
      iconCodePoint:
          (object.value['iconCodePoint'] ?? _missing(path, 'iconCodePoint'))
              is ConvexNull
          ? null
          : _decodeNumber(
              object.value['iconCodePoint'] ?? _missing(path, 'iconCodePoint'),
              '$path.iconCodePoint',
            ),
      iconFontFamily:
          (object.value['iconFontFamily'] ?? _missing(path, 'iconFontFamily'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['iconFontFamily'] ??
                  _missing(path, 'iconFontFamily'),
              '$path.iconFontFamily',
            ),
      iconFontPackage:
          (object.value['iconFontPackage'] ?? _missing(path, 'iconFontPackage'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['iconFontPackage'] ??
                  _missing(path, 'iconFontPackage'),
              '$path.iconFontPackage',
            ),
      iconId: (object.value['iconId'] ?? _missing(path, 'iconId')) is ConvexNull
          ? null
          : _decodeNumber(
              object.value['iconId'] ?? _missing(path, 'iconId'),
              '$path.iconId',
            ),
      mapPeeks:
          _decodeArray(
                object.value['mapPeeks'] ?? _missing(path, 'mapPeeks'),
                '$path.mapPeeks',
              ).value.indexed
              .map(
                (entry) => _decodeString(
                  entry.$2,
                  _indexPath('$path.mapPeeks', entry.$1),
                ),
              )
              .toList(growable: false),
      name: _decodeString(
        object.value['name'] ?? _missing(path, 'name'),
        '$path.name',
      ),
      newestEditAt: object.value.containsKey('newestEditAt')
          ? ConvexOptional.present(
              _decodeNumber(
                object.value['newestEditAt']!,
                '$path.newestEditAt',
              ),
            )
          : const ConvexOptional.absent(),
      parentFolderPublicId:
          (object.value['parentFolderPublicId'] ??
                  _missing(path, 'parentFolderPublicId'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['parentFolderPublicId'] ??
                  _missing(path, 'parentFolderPublicId'),
              '$path.parentFolderPublicId',
            ),
      publicId: _decodeString(
        object.value['publicId'] ?? _missing(path, 'publicId'),
        '$path.publicId',
      ),
      role: FoldersListTreeResultItemRole.fromWireName(
        _decodeString(
          object.value['role'] ?? _missing(path, 'role'),
          '$path.role',
        ),
        '$path.role',
      ),
      strategyCount: _decodeNumber(
        object.value['strategyCount'] ?? _missing(path, 'strategyCount'),
        '$path.strategyCount',
      ),
      updatedAt: _decodeNumber(
        object.value['updatedAt'] ?? _missing(path, 'updatedAt'),
        '$path.updatedAt',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'agentTypes': ConvexArray(
        agentTypes.indexed
            .map((entry) => ConvexString(entry.$2))
            .toList(growable: false),
      ),
      'color': color == null ? const ConvexNull() : ConvexString(color!),
      'createdAt': _encodeNumber(createdAt, '$path.createdAt'),
      'customColorValue': customColorValue == null
          ? const ConvexNull()
          : _encodeNumber(customColorValue!, '$path.customColorValue'),
      'iconCodePoint': iconCodePoint == null
          ? const ConvexNull()
          : _encodeNumber(iconCodePoint!, '$path.iconCodePoint'),
      'iconFontFamily': iconFontFamily == null
          ? const ConvexNull()
          : ConvexString(iconFontFamily!),
      'iconFontPackage': iconFontPackage == null
          ? const ConvexNull()
          : ConvexString(iconFontPackage!),
      'iconId': iconId == null
          ? const ConvexNull()
          : _encodeNumber(iconId!, '$path.iconId'),
      'mapPeeks': ConvexArray(
        mapPeeks.indexed
            .map((entry) => ConvexString(entry.$2))
            .toList(growable: false),
      ),
      'name': ConvexString(name),
      if (newestEditAt.isPresent)
        'newestEditAt': _encodeNumber(newestEditAt.value, '$path.newestEditAt'),
      'parentFolderPublicId': parentFolderPublicId == null
          ? const ConvexNull()
          : ConvexString(parentFolderPublicId!),
      'publicId': ConvexString(publicId),
      'role': ConvexString(role.wireName),
      'strategyCount': _encodeNumber(strategyCount, '$path.strategyCount'),
      'updatedAt': _encodeNumber(updatedAt, '$path.updatedAt'),
    });
  }
}

final class ImagesCompleteUploadResultConvex
    extends ImagesCompleteUploadResult {
  const ImagesCompleteUploadResultConvex({required this.ok});
  final bool ok;

  factory ImagesCompleteUploadResultConvex.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return ImagesCompleteUploadResultConvex(
      ok: _expectLiteral(
        _decodeBoolean(object.value['ok'] ?? _missing(path, 'ok'), '$path.ok'),
        true,
        '$path.ok',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'provider': ConvexString('convex'),
      'ok': ConvexBoolean(_expectLiteral(ok, true, '$path.ok')),
    });
  }
}

final class ImagesCompleteUploadResultR2 extends ImagesCompleteUploadResult {
  const ImagesCompleteUploadResultR2({required this.ok, required this.url});
  final bool ok;
  final String url;

  factory ImagesCompleteUploadResultR2.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return ImagesCompleteUploadResultR2(
      ok: _expectLiteral(
        _decodeBoolean(object.value['ok'] ?? _missing(path, 'ok'), '$path.ok'),
        true,
        '$path.ok',
      ),
      url: _decodeString(
        object.value['url'] ?? _missing(path, 'url'),
        '$path.url',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'provider': ConvexString('r2'),
      'ok': ConvexBoolean(_expectLiteral(ok, true, '$path.ok')),
      'url': ConvexString(url),
    });
  }
}

final class ImagesGenerateUploadUrlResult {
  const ImagesGenerateUploadUrlResult({
    required this.expiresAt,
    required this.maxBytes,
    required this.objectKey,
    required this.provider,
    required this.requiredHeaders,
    required this.uploadId,
    required this.uploadUrl,
  });
  final double expiresAt;
  final double maxBytes;
  final String objectKey;
  final ImagesGenerateUploadUrlResultProvider provider;
  final Map<String, String> requiredHeaders;
  final String uploadId;
  final String uploadUrl;

  factory ImagesGenerateUploadUrlResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return ImagesGenerateUploadUrlResult(
      expiresAt: _decodeNumber(
        object.value['expiresAt'] ?? _missing(path, 'expiresAt'),
        '$path.expiresAt',
      ),
      maxBytes: _decodeNumber(
        object.value['maxBytes'] ?? _missing(path, 'maxBytes'),
        '$path.maxBytes',
      ),
      objectKey: _decodeString(
        object.value['objectKey'] ?? _missing(path, 'objectKey'),
        '$path.objectKey',
      ),
      provider: ImagesGenerateUploadUrlResultProvider.fromWireName(
        _decodeString(
          object.value['provider'] ?? _missing(path, 'provider'),
          '$path.provider',
        ),
        '$path.provider',
      ),
      requiredHeaders: Map.unmodifiable(
        _decodeObject(
          object.value['requiredHeaders'] ?? _missing(path, 'requiredHeaders'),
          '$path.requiredHeaders',
        ).value.map(
          (key, item) => MapEntry(
            key,
            _decodeString(item, _fieldPath('$path.requiredHeaders', key)),
          ),
        ),
      ),
      uploadId: _decodeString(
        object.value['uploadId'] ?? _missing(path, 'uploadId'),
        '$path.uploadId',
      ),
      uploadUrl: _decodeString(
        object.value['uploadUrl'] ?? _missing(path, 'uploadUrl'),
        '$path.uploadUrl',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'expiresAt': _encodeNumber(expiresAt, '$path.expiresAt'),
      'maxBytes': _encodeNumber(maxBytes, '$path.maxBytes'),
      'objectKey': ConvexString(objectKey),
      'provider': ConvexString(provider.wireName),
      'requiredHeaders': ConvexObject(
        requiredHeaders.map((key, item) => MapEntry(key, ConvexString(item))),
      ),
      'uploadId': ConvexString(uploadId),
      'uploadUrl': ConvexString(uploadUrl),
    });
  }
}

final class ImagesGetAssetUrlResult {
  const ImagesGetAssetUrlResult({required this.url});
  final String? url;

  factory ImagesGetAssetUrlResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return ImagesGetAssetUrlResult(
      url: (object.value['url'] ?? _missing(path, 'url')) is ConvexNull
          ? null
          : _decodeString(
              object.value['url'] ?? _missing(path, 'url'),
              '$path.url',
            ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'url': url == null ? const ConvexNull() : ConvexString(url!),
    });
  }
}

final class ImagesListForStrategyResultItem {
  const ImagesListForStrategyResultItem({
    required this.byteSize,
    required this.fileExtension,
    required this.height,
    required this.legacyStoragePath,
    required this.mimeType,
    required this.provider,
    required this.publicId,
    required this.uploadedAt,
    required this.uploadStatus,
    required this.url,
    required this.width,
  });
  final double? byteSize;
  final String fileExtension;
  final double? height;
  final String? legacyStoragePath;
  final String? mimeType;
  final ImagesCompleteUploadArgsProvider provider;
  final String publicId;
  final double? uploadedAt;
  final ImagesListForStrategyResultItemUploadStatus uploadStatus;
  final String? url;
  final double? width;

  factory ImagesListForStrategyResultItem.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return ImagesListForStrategyResultItem(
      byteSize:
          (object.value['byteSize'] ?? _missing(path, 'byteSize')) is ConvexNull
          ? null
          : _decodeNumber(
              object.value['byteSize'] ?? _missing(path, 'byteSize'),
              '$path.byteSize',
            ),
      fileExtension: _decodeString(
        object.value['fileExtension'] ?? _missing(path, 'fileExtension'),
        '$path.fileExtension',
      ),
      height: (object.value['height'] ?? _missing(path, 'height')) is ConvexNull
          ? null
          : _decodeNumber(
              object.value['height'] ?? _missing(path, 'height'),
              '$path.height',
            ),
      legacyStoragePath:
          (object.value['legacyStoragePath'] ??
                  _missing(path, 'legacyStoragePath'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['legacyStoragePath'] ??
                  _missing(path, 'legacyStoragePath'),
              '$path.legacyStoragePath',
            ),
      mimeType:
          (object.value['mimeType'] ?? _missing(path, 'mimeType')) is ConvexNull
          ? null
          : _decodeString(
              object.value['mimeType'] ?? _missing(path, 'mimeType'),
              '$path.mimeType',
            ),
      provider: ImagesCompleteUploadArgsProvider.fromWireName(
        _decodeString(
          object.value['provider'] ?? _missing(path, 'provider'),
          '$path.provider',
        ),
        '$path.provider',
      ),
      publicId: _decodeString(
        object.value['publicId'] ?? _missing(path, 'publicId'),
        '$path.publicId',
      ),
      uploadedAt:
          (object.value['uploadedAt'] ?? _missing(path, 'uploadedAt'))
              is ConvexNull
          ? null
          : _decodeNumber(
              object.value['uploadedAt'] ?? _missing(path, 'uploadedAt'),
              '$path.uploadedAt',
            ),
      uploadStatus: ImagesListForStrategyResultItemUploadStatus.fromWireName(
        _decodeString(
          object.value['uploadStatus'] ?? _missing(path, 'uploadStatus'),
          '$path.uploadStatus',
        ),
        '$path.uploadStatus',
      ),
      url: (object.value['url'] ?? _missing(path, 'url')) is ConvexNull
          ? null
          : _decodeString(
              object.value['url'] ?? _missing(path, 'url'),
              '$path.url',
            ),
      width: (object.value['width'] ?? _missing(path, 'width')) is ConvexNull
          ? null
          : _decodeNumber(
              object.value['width'] ?? _missing(path, 'width'),
              '$path.width',
            ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'byteSize': byteSize == null
          ? const ConvexNull()
          : _encodeNumber(byteSize!, '$path.byteSize'),
      'fileExtension': ConvexString(fileExtension),
      'height': height == null
          ? const ConvexNull()
          : _encodeNumber(height!, '$path.height'),
      'legacyStoragePath': legacyStoragePath == null
          ? const ConvexNull()
          : ConvexString(legacyStoragePath!),
      'mimeType': mimeType == null
          ? const ConvexNull()
          : ConvexString(mimeType!),
      'provider': ConvexString(provider.wireName),
      'publicId': ConvexString(publicId),
      'uploadedAt': uploadedAt == null
          ? const ConvexNull()
          : _encodeNumber(uploadedAt!, '$path.uploadedAt'),
      'uploadStatus': ConvexString(uploadStatus.wireName),
      'url': url == null ? const ConvexNull() : ConvexString(url!),
      'width': width == null
          ? const ConvexNull()
          : _encodeNumber(width!, '$path.width'),
    });
  }
}

final class InvitesRedeemResult {
  const InvitesRedeemResult({
    required this.ok,
    required this.role,
    required this.strategyPublicId,
  });
  final bool ok;
  final FoldersListTreeResultItemRole role;
  final String strategyPublicId;

  factory InvitesRedeemResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return InvitesRedeemResult(
      ok: _expectLiteral(
        _decodeBoolean(object.value['ok'] ?? _missing(path, 'ok'), '$path.ok'),
        true,
        '$path.ok',
      ),
      role: FoldersListTreeResultItemRole.fromWireName(
        _decodeString(
          object.value['role'] ?? _missing(path, 'role'),
          '$path.role',
        ),
        '$path.role',
      ),
      strategyPublicId: _decodeString(
        object.value['strategyPublicId'] ?? _missing(path, 'strategyPublicId'),
        '$path.strategyPublicId',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'ok': ConvexBoolean(_expectLiteral(ok, true, '$path.ok')),
      'role': ConvexString(role.wireName),
      'strategyPublicId': ConvexString(strategyPublicId),
    });
  }
}

final class LineupsListForPageResultItem {
  const LineupsListForPageResultItem({
    required this.createdAt,
    required this.deleted,
    required this.pagePublicId,
    required this.payload,
    required this.publicId,
    required this.revision,
    required this.sortIndex,
    required this.strategyPublicId,
    required this.updatedAt,
  });
  final double createdAt;
  final bool deleted;
  final String pagePublicId;
  final CloudPayload payload;
  final String publicId;
  final double revision;
  final double sortIndex;
  final String strategyPublicId;
  final double updatedAt;

  factory LineupsListForPageResultItem.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return LineupsListForPageResultItem(
      createdAt: _decodeNumber(
        object.value['createdAt'] ?? _missing(path, 'createdAt'),
        '$path.createdAt',
      ),
      deleted: _decodeBoolean(
        object.value['deleted'] ?? _missing(path, 'deleted'),
        '$path.deleted',
      ),
      pagePublicId: _decodeString(
        object.value['pagePublicId'] ?? _missing(path, 'pagePublicId'),
        '$path.pagePublicId',
      ),
      payload: _decodePayload(
        () => const LineupsConvexCodec().decode(
          object.value['payload'] ?? _missing(path, 'payload'),
        ),
        '$path.payload',
      ),
      publicId: _decodeString(
        object.value['publicId'] ?? _missing(path, 'publicId'),
        '$path.publicId',
      ),
      revision: _decodeNumber(
        object.value['revision'] ?? _missing(path, 'revision'),
        '$path.revision',
      ),
      sortIndex: _decodeNumber(
        object.value['sortIndex'] ?? _missing(path, 'sortIndex'),
        '$path.sortIndex',
      ),
      strategyPublicId: _decodeString(
        object.value['strategyPublicId'] ?? _missing(path, 'strategyPublicId'),
        '$path.strategyPublicId',
      ),
      updatedAt: _decodeNumber(
        object.value['updatedAt'] ?? _missing(path, 'updatedAt'),
        '$path.updatedAt',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'createdAt': _encodeNumber(createdAt, '$path.createdAt'),
      'deleted': ConvexBoolean(deleted),
      'pagePublicId': ConvexString(pagePublicId),
      'payload': _encodePayload(
        () => const LineupsConvexCodec().encode(payload),
        '$path.payload',
      ),
      'publicId': ConvexString(publicId),
      'revision': _encodeNumber(revision, '$path.revision'),
      'sortIndex': _encodeNumber(sortIndex, '$path.sortIndex'),
      'strategyPublicId': ConvexString(strategyPublicId),
      'updatedAt': _encodeNumber(updatedAt, '$path.updatedAt'),
    });
  }
}

final class OpsApplyBatchArgsOpsItemElementAdd
    extends OpsApplyBatchArgsOpsItem {
  const OpsApplyBatchArgsOpsItemElementAdd({
    required this.elementPublicId,
    required this.opId,
    required this.pagePublicId,
    required this.payload,
    required this.sortIndex,
    this.expectedElementRevision = const ConvexOptional.absent(),
    this.expectedLife = const ConvexOptional.absent(),
  });
  final String elementPublicId;
  final ConvexOptional<double> expectedElementRevision;
  final ConvexOptional<double> expectedLife;
  final String opId;
  final String pagePublicId;
  final CloudPayload payload;
  final double sortIndex;

  factory OpsApplyBatchArgsOpsItemElementAdd.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchArgsOpsItemElementAdd(
      elementPublicId: _decodeString(
        object.value['elementPublicId'] ?? _missing(path, 'elementPublicId'),
        '$path.elementPublicId',
      ),
      expectedElementRevision:
          object.value.containsKey('expectedElementRevision')
          ? ConvexOptional.present(
              _decodeNumber(
                object.value['expectedElementRevision']!,
                '$path.expectedElementRevision',
              ),
            )
          : const ConvexOptional.absent(),
      expectedLife: object.value.containsKey('expectedLife')
          ? ConvexOptional.present(
              _decodeNumber(
                object.value['expectedLife']!,
                '$path.expectedLife',
              ),
            )
          : const ConvexOptional.absent(),
      opId: _decodeString(
        object.value['opId'] ?? _missing(path, 'opId'),
        '$path.opId',
      ),
      pagePublicId: _decodeString(
        object.value['pagePublicId'] ?? _missing(path, 'pagePublicId'),
        '$path.pagePublicId',
      ),
      payload: _decodeOpsApplyBatchArgsOpsItemElementAddPayload(
        object.value['payload'] ?? _missing(path, 'payload'),
        '$path.payload',
      ),
      sortIndex: _decodeNumber(
        object.value['sortIndex'] ?? _missing(path, 'sortIndex'),
        '$path.sortIndex',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'type': ConvexString('element.add'),
      'elementPublicId': ConvexString(elementPublicId),
      if (expectedElementRevision.isPresent)
        'expectedElementRevision': _encodeNumber(
          expectedElementRevision.value,
          '$path.expectedElementRevision',
        ),
      if (expectedLife.isPresent)
        'expectedLife': _encodeNumber(expectedLife.value, '$path.expectedLife'),
      'opId': ConvexString(opId),
      'pagePublicId': ConvexString(pagePublicId),
      'payload': _encodeOpsApplyBatchArgsOpsItemElementAddPayload(
        payload,
        '$path.payload',
      ),
      'sortIndex': _encodeNumber(sortIndex, '$path.sortIndex'),
    });
  }
}

final class OpsApplyBatchArgsOpsItemElementDelete
    extends OpsApplyBatchArgsOpsItem {
  const OpsApplyBatchArgsOpsItemElementDelete({
    required this.elementPublicId,
    required this.expectedElementRevision,
    required this.opId,
    required this.pagePublicId,
    this.expectedLife = const ConvexOptional.absent(),
    this.lastWriterWins = const ConvexOptional.absent(),
  });
  final String elementPublicId;
  final double expectedElementRevision;
  final ConvexOptional<double> expectedLife;
  final ConvexOptional<bool> lastWriterWins;
  final String opId;
  final String pagePublicId;

  factory OpsApplyBatchArgsOpsItemElementDelete.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchArgsOpsItemElementDelete(
      elementPublicId: _decodeString(
        object.value['elementPublicId'] ?? _missing(path, 'elementPublicId'),
        '$path.elementPublicId',
      ),
      expectedElementRevision: _decodeNumber(
        object.value['expectedElementRevision'] ??
            _missing(path, 'expectedElementRevision'),
        '$path.expectedElementRevision',
      ),
      expectedLife: object.value.containsKey('expectedLife')
          ? ConvexOptional.present(
              _decodeNumber(
                object.value['expectedLife']!,
                '$path.expectedLife',
              ),
            )
          : const ConvexOptional.absent(),
      lastWriterWins: object.value.containsKey('lastWriterWins')
          ? ConvexOptional.present(
              _decodeBoolean(
                object.value['lastWriterWins']!,
                '$path.lastWriterWins',
              ),
            )
          : const ConvexOptional.absent(),
      opId: _decodeString(
        object.value['opId'] ?? _missing(path, 'opId'),
        '$path.opId',
      ),
      pagePublicId: _decodeString(
        object.value['pagePublicId'] ?? _missing(path, 'pagePublicId'),
        '$path.pagePublicId',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'type': ConvexString('element.delete'),
      'elementPublicId': ConvexString(elementPublicId),
      'expectedElementRevision': _encodeNumber(
        expectedElementRevision,
        '$path.expectedElementRevision',
      ),
      if (expectedLife.isPresent)
        'expectedLife': _encodeNumber(expectedLife.value, '$path.expectedLife'),
      if (lastWriterWins.isPresent)
        'lastWriterWins': ConvexBoolean(lastWriterWins.value),
      'opId': ConvexString(opId),
      'pagePublicId': ConvexString(pagePublicId),
    });
  }
}

final class OpsApplyBatchArgsOpsItemElementPatch
    extends OpsApplyBatchArgsOpsItem {
  const OpsApplyBatchArgsOpsItemElementPatch({
    required this.elementPublicId,
    required this.expectedElementRevision,
    required this.opId,
    this.expectedLife = const ConvexOptional.absent(),
    this.merge = const ConvexOptional.absent(),
    this.pagePublicId = const ConvexOptional.absent(),
    this.payload = const ConvexOptional.absent(),
    this.sortIndex = const ConvexOptional.absent(),
  });
  final String elementPublicId;
  final double expectedElementRevision;
  final ConvexOptional<double> expectedLife;
  final ConvexOptional<OpsApplyBatchArgsOpsItemElementPatchMerge> merge;
  final String opId;
  final ConvexOptional<String> pagePublicId;
  final ConvexOptional<CloudPayload> payload;
  final ConvexOptional<double> sortIndex;

  factory OpsApplyBatchArgsOpsItemElementPatch.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchArgsOpsItemElementPatch(
      elementPublicId: _decodeString(
        object.value['elementPublicId'] ?? _missing(path, 'elementPublicId'),
        '$path.elementPublicId',
      ),
      expectedElementRevision: _decodeNumber(
        object.value['expectedElementRevision'] ??
            _missing(path, 'expectedElementRevision'),
        '$path.expectedElementRevision',
      ),
      expectedLife: object.value.containsKey('expectedLife')
          ? ConvexOptional.present(
              _decodeNumber(
                object.value['expectedLife']!,
                '$path.expectedLife',
              ),
            )
          : const ConvexOptional.absent(),
      merge: object.value.containsKey('merge')
          ? ConvexOptional.present(
              OpsApplyBatchArgsOpsItemElementPatchMerge.decode(
                object.value['merge']!,
                '$path.merge',
              ),
            )
          : const ConvexOptional.absent(),
      opId: _decodeString(
        object.value['opId'] ?? _missing(path, 'opId'),
        '$path.opId',
      ),
      pagePublicId: object.value.containsKey('pagePublicId')
          ? ConvexOptional.present(
              _decodeString(
                object.value['pagePublicId']!,
                '$path.pagePublicId',
              ),
            )
          : const ConvexOptional.absent(),
      payload: object.value.containsKey('payload')
          ? ConvexOptional.present(
              _decodeOpsApplyBatchArgsOpsItemElementPatchPayload(
                object.value['payload']!,
                '$path.payload',
              ),
            )
          : const ConvexOptional.absent(),
      sortIndex: object.value.containsKey('sortIndex')
          ? ConvexOptional.present(
              _decodeNumber(object.value['sortIndex']!, '$path.sortIndex'),
            )
          : const ConvexOptional.absent(),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'type': ConvexString('element.patch'),
      'elementPublicId': ConvexString(elementPublicId),
      'expectedElementRevision': _encodeNumber(
        expectedElementRevision,
        '$path.expectedElementRevision',
      ),
      if (expectedLife.isPresent)
        'expectedLife': _encodeNumber(expectedLife.value, '$path.expectedLife'),
      if (merge.isPresent) 'merge': merge.value.encode('$path.merge'),
      'opId': ConvexString(opId),
      if (pagePublicId.isPresent)
        'pagePublicId': ConvexString(pagePublicId.value),
      if (payload.isPresent)
        'payload': _encodeOpsApplyBatchArgsOpsItemElementPatchPayload(
          payload.value,
          '$path.payload',
        ),
      if (sortIndex.isPresent)
        'sortIndex': _encodeNumber(sortIndex.value, '$path.sortIndex'),
    });
  }
}

final class OpsApplyBatchArgsOpsItemElementPatchMerge {
  const OpsApplyBatchArgsOpsItemElementPatchMerge({
    required this.fields,
    this.baseValue = const ConvexOptional.absent(),
  });
  final ConvexOptional<List<OpsApplyBatchArgsOpsItemElementPatchMergeBaseItem>>
  baseValue;
  final List<String> fields;

  factory OpsApplyBatchArgsOpsItemElementPatchMerge.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchArgsOpsItemElementPatchMerge(
      baseValue: object.value.containsKey('base')
          ? ConvexOptional.present(
              _decodeArray(object.value['base']!, '$path.base').value.indexed
                  .map(
                    (entry) =>
                        OpsApplyBatchArgsOpsItemElementPatchMergeBaseItem.decode(
                          entry.$2,
                          _indexPath('$path.base', entry.$1),
                        ),
                  )
                  .toList(growable: false),
            )
          : const ConvexOptional.absent(),
      fields:
          _decodeArray(
                object.value['fields'] ?? _missing(path, 'fields'),
                '$path.fields',
              ).value.indexed
              .map(
                (entry) => _decodeString(
                  entry.$2,
                  _indexPath('$path.fields', entry.$1),
                ),
              )
              .toList(growable: false),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      if (baseValue.isPresent)
        'base': ConvexArray(
          baseValue.value.indexed
              .map(
                (entry) => entry.$2.encode(_indexPath('$path.base', entry.$1)),
              )
              .toList(growable: false),
        ),
      'fields': ConvexArray(
        fields.indexed
            .map((entry) => ConvexString(entry.$2))
            .toList(growable: false),
      ),
    });
  }
}

final class OpsApplyBatchArgsOpsItemElementPatchMergeBaseItem {
  const OpsApplyBatchArgsOpsItemElementPatchMergeBaseItem({
    required this.field,
    this.value = const ConvexOptional.absent(),
  });
  final String field;
  final ConvexOptional<ConvexValue> value;

  factory OpsApplyBatchArgsOpsItemElementPatchMergeBaseItem.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchArgsOpsItemElementPatchMergeBaseItem(
      field: _decodeString(
        object.value['field'] ?? _missing(path, 'field'),
        '$path.field',
      ),
      value: object.value.containsKey('value')
          ? ConvexOptional.present(
              _decodeRaw(
                object.value['value']!,
                '$path.value',
                _validateOpsApplyBatchArgsOpsItemElementPatchMergeBaseItemValue,
              ),
            )
          : const ConvexOptional.absent(),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'field': ConvexString(field),
      if (value.isPresent)
        'value': _decodeRaw(
          value.value,
          '$path.value',
          _validateOpsApplyBatchArgsOpsItemElementPatchMergeBaseItemValue,
        ),
    });
  }
}

final class OpsApplyBatchArgsOpsItemElementReorder
    extends OpsApplyBatchArgsOpsItem {
  const OpsApplyBatchArgsOpsItemElementReorder({
    required this.elementPublicId,
    required this.expectedElementRevision,
    required this.opId,
    required this.pagePublicId,
    required this.sortIndex,
    this.expectedLife = const ConvexOptional.absent(),
  });
  final String elementPublicId;
  final double expectedElementRevision;
  final ConvexOptional<double> expectedLife;
  final String opId;
  final String pagePublicId;
  final double sortIndex;

  factory OpsApplyBatchArgsOpsItemElementReorder.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchArgsOpsItemElementReorder(
      elementPublicId: _decodeString(
        object.value['elementPublicId'] ?? _missing(path, 'elementPublicId'),
        '$path.elementPublicId',
      ),
      expectedElementRevision: _decodeNumber(
        object.value['expectedElementRevision'] ??
            _missing(path, 'expectedElementRevision'),
        '$path.expectedElementRevision',
      ),
      expectedLife: object.value.containsKey('expectedLife')
          ? ConvexOptional.present(
              _decodeNumber(
                object.value['expectedLife']!,
                '$path.expectedLife',
              ),
            )
          : const ConvexOptional.absent(),
      opId: _decodeString(
        object.value['opId'] ?? _missing(path, 'opId'),
        '$path.opId',
      ),
      pagePublicId: _decodeString(
        object.value['pagePublicId'] ?? _missing(path, 'pagePublicId'),
        '$path.pagePublicId',
      ),
      sortIndex: _decodeNumber(
        object.value['sortIndex'] ?? _missing(path, 'sortIndex'),
        '$path.sortIndex',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'type': ConvexString('element.reorder'),
      'elementPublicId': ConvexString(elementPublicId),
      'expectedElementRevision': _encodeNumber(
        expectedElementRevision,
        '$path.expectedElementRevision',
      ),
      if (expectedLife.isPresent)
        'expectedLife': _encodeNumber(expectedLife.value, '$path.expectedLife'),
      'opId': ConvexString(opId),
      'pagePublicId': ConvexString(pagePublicId),
      'sortIndex': _encodeNumber(sortIndex, '$path.sortIndex'),
    });
  }
}

final class OpsApplyBatchArgsOpsItemLineupAdd extends OpsApplyBatchArgsOpsItem {
  const OpsApplyBatchArgsOpsItemLineupAdd({
    required this.lineupPublicId,
    required this.opId,
    required this.pagePublicId,
    required this.payload,
    required this.sortIndex,
    this.expectedLife = const ConvexOptional.absent(),
    this.expectedLineupRevision = const ConvexOptional.absent(),
  });
  final ConvexOptional<double> expectedLife;
  final ConvexOptional<double> expectedLineupRevision;
  final String lineupPublicId;
  final String opId;
  final String pagePublicId;
  final CloudPayload payload;
  final double sortIndex;

  factory OpsApplyBatchArgsOpsItemLineupAdd.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchArgsOpsItemLineupAdd(
      expectedLife: object.value.containsKey('expectedLife')
          ? ConvexOptional.present(
              _decodeNumber(
                object.value['expectedLife']!,
                '$path.expectedLife',
              ),
            )
          : const ConvexOptional.absent(),
      expectedLineupRevision: object.value.containsKey('expectedLineupRevision')
          ? ConvexOptional.present(
              _decodeNumber(
                object.value['expectedLineupRevision']!,
                '$path.expectedLineupRevision',
              ),
            )
          : const ConvexOptional.absent(),
      lineupPublicId: _decodeString(
        object.value['lineupPublicId'] ?? _missing(path, 'lineupPublicId'),
        '$path.lineupPublicId',
      ),
      opId: _decodeString(
        object.value['opId'] ?? _missing(path, 'opId'),
        '$path.opId',
      ),
      pagePublicId: _decodeString(
        object.value['pagePublicId'] ?? _missing(path, 'pagePublicId'),
        '$path.pagePublicId',
      ),
      payload: _decodeOpsApplyBatchArgsOpsItemLineupAddPayload(
        object.value['payload'] ?? _missing(path, 'payload'),
        '$path.payload',
      ),
      sortIndex: _decodeNumber(
        object.value['sortIndex'] ?? _missing(path, 'sortIndex'),
        '$path.sortIndex',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'type': ConvexString('lineup.add'),
      if (expectedLife.isPresent)
        'expectedLife': _encodeNumber(expectedLife.value, '$path.expectedLife'),
      if (expectedLineupRevision.isPresent)
        'expectedLineupRevision': _encodeNumber(
          expectedLineupRevision.value,
          '$path.expectedLineupRevision',
        ),
      'lineupPublicId': ConvexString(lineupPublicId),
      'opId': ConvexString(opId),
      'pagePublicId': ConvexString(pagePublicId),
      'payload': _encodeOpsApplyBatchArgsOpsItemLineupAddPayload(
        payload,
        '$path.payload',
      ),
      'sortIndex': _encodeNumber(sortIndex, '$path.sortIndex'),
    });
  }
}

final class OpsApplyBatchArgsOpsItemLineupDelete
    extends OpsApplyBatchArgsOpsItem {
  const OpsApplyBatchArgsOpsItemLineupDelete({
    required this.expectedLineupRevision,
    required this.lineupPublicId,
    required this.opId,
    required this.pagePublicId,
    this.expectedLife = const ConvexOptional.absent(),
    this.lastWriterWins = const ConvexOptional.absent(),
  });
  final ConvexOptional<double> expectedLife;
  final double expectedLineupRevision;
  final ConvexOptional<bool> lastWriterWins;
  final String lineupPublicId;
  final String opId;
  final String pagePublicId;

  factory OpsApplyBatchArgsOpsItemLineupDelete.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchArgsOpsItemLineupDelete(
      expectedLife: object.value.containsKey('expectedLife')
          ? ConvexOptional.present(
              _decodeNumber(
                object.value['expectedLife']!,
                '$path.expectedLife',
              ),
            )
          : const ConvexOptional.absent(),
      expectedLineupRevision: _decodeNumber(
        object.value['expectedLineupRevision'] ??
            _missing(path, 'expectedLineupRevision'),
        '$path.expectedLineupRevision',
      ),
      lastWriterWins: object.value.containsKey('lastWriterWins')
          ? ConvexOptional.present(
              _decodeBoolean(
                object.value['lastWriterWins']!,
                '$path.lastWriterWins',
              ),
            )
          : const ConvexOptional.absent(),
      lineupPublicId: _decodeString(
        object.value['lineupPublicId'] ?? _missing(path, 'lineupPublicId'),
        '$path.lineupPublicId',
      ),
      opId: _decodeString(
        object.value['opId'] ?? _missing(path, 'opId'),
        '$path.opId',
      ),
      pagePublicId: _decodeString(
        object.value['pagePublicId'] ?? _missing(path, 'pagePublicId'),
        '$path.pagePublicId',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'type': ConvexString('lineup.delete'),
      if (expectedLife.isPresent)
        'expectedLife': _encodeNumber(expectedLife.value, '$path.expectedLife'),
      'expectedLineupRevision': _encodeNumber(
        expectedLineupRevision,
        '$path.expectedLineupRevision',
      ),
      if (lastWriterWins.isPresent)
        'lastWriterWins': ConvexBoolean(lastWriterWins.value),
      'lineupPublicId': ConvexString(lineupPublicId),
      'opId': ConvexString(opId),
      'pagePublicId': ConvexString(pagePublicId),
    });
  }
}

final class OpsApplyBatchArgsOpsItemLineupPatch
    extends OpsApplyBatchArgsOpsItem {
  const OpsApplyBatchArgsOpsItemLineupPatch({
    required this.expectedLineupRevision,
    required this.lineupPublicId,
    required this.opId,
    this.expectedLife = const ConvexOptional.absent(),
    this.merge = const ConvexOptional.absent(),
    this.pagePublicId = const ConvexOptional.absent(),
    this.payload = const ConvexOptional.absent(),
    this.sortIndex = const ConvexOptional.absent(),
  });
  final ConvexOptional<double> expectedLife;
  final double expectedLineupRevision;
  final String lineupPublicId;
  final ConvexOptional<OpsApplyBatchArgsOpsItemElementPatchMerge> merge;
  final String opId;
  final ConvexOptional<String> pagePublicId;
  final ConvexOptional<CloudPayload> payload;
  final ConvexOptional<double> sortIndex;

  factory OpsApplyBatchArgsOpsItemLineupPatch.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchArgsOpsItemLineupPatch(
      expectedLife: object.value.containsKey('expectedLife')
          ? ConvexOptional.present(
              _decodeNumber(
                object.value['expectedLife']!,
                '$path.expectedLife',
              ),
            )
          : const ConvexOptional.absent(),
      expectedLineupRevision: _decodeNumber(
        object.value['expectedLineupRevision'] ??
            _missing(path, 'expectedLineupRevision'),
        '$path.expectedLineupRevision',
      ),
      lineupPublicId: _decodeString(
        object.value['lineupPublicId'] ?? _missing(path, 'lineupPublicId'),
        '$path.lineupPublicId',
      ),
      merge: object.value.containsKey('merge')
          ? ConvexOptional.present(
              OpsApplyBatchArgsOpsItemElementPatchMerge.decode(
                object.value['merge']!,
                '$path.merge',
              ),
            )
          : const ConvexOptional.absent(),
      opId: _decodeString(
        object.value['opId'] ?? _missing(path, 'opId'),
        '$path.opId',
      ),
      pagePublicId: object.value.containsKey('pagePublicId')
          ? ConvexOptional.present(
              _decodeString(
                object.value['pagePublicId']!,
                '$path.pagePublicId',
              ),
            )
          : const ConvexOptional.absent(),
      payload: object.value.containsKey('payload')
          ? ConvexOptional.present(
              _decodeOpsApplyBatchArgsOpsItemLineupPatchPayload(
                object.value['payload']!,
                '$path.payload',
              ),
            )
          : const ConvexOptional.absent(),
      sortIndex: object.value.containsKey('sortIndex')
          ? ConvexOptional.present(
              _decodeNumber(object.value['sortIndex']!, '$path.sortIndex'),
            )
          : const ConvexOptional.absent(),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'type': ConvexString('lineup.patch'),
      if (expectedLife.isPresent)
        'expectedLife': _encodeNumber(expectedLife.value, '$path.expectedLife'),
      'expectedLineupRevision': _encodeNumber(
        expectedLineupRevision,
        '$path.expectedLineupRevision',
      ),
      'lineupPublicId': ConvexString(lineupPublicId),
      if (merge.isPresent) 'merge': merge.value.encode('$path.merge'),
      'opId': ConvexString(opId),
      if (pagePublicId.isPresent)
        'pagePublicId': ConvexString(pagePublicId.value),
      if (payload.isPresent)
        'payload': _encodeOpsApplyBatchArgsOpsItemLineupPatchPayload(
          payload.value,
          '$path.payload',
        ),
      if (sortIndex.isPresent)
        'sortIndex': _encodeNumber(sortIndex.value, '$path.sortIndex'),
    });
  }
}

final class OpsApplyBatchArgsOpsItemLineupReorder
    extends OpsApplyBatchArgsOpsItem {
  const OpsApplyBatchArgsOpsItemLineupReorder({
    required this.expectedLineupRevision,
    required this.lineupPublicId,
    required this.opId,
    required this.pagePublicId,
    required this.sortIndex,
    this.expectedLife = const ConvexOptional.absent(),
  });
  final ConvexOptional<double> expectedLife;
  final double expectedLineupRevision;
  final String lineupPublicId;
  final String opId;
  final String pagePublicId;
  final double sortIndex;

  factory OpsApplyBatchArgsOpsItemLineupReorder.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchArgsOpsItemLineupReorder(
      expectedLife: object.value.containsKey('expectedLife')
          ? ConvexOptional.present(
              _decodeNumber(
                object.value['expectedLife']!,
                '$path.expectedLife',
              ),
            )
          : const ConvexOptional.absent(),
      expectedLineupRevision: _decodeNumber(
        object.value['expectedLineupRevision'] ??
            _missing(path, 'expectedLineupRevision'),
        '$path.expectedLineupRevision',
      ),
      lineupPublicId: _decodeString(
        object.value['lineupPublicId'] ?? _missing(path, 'lineupPublicId'),
        '$path.lineupPublicId',
      ),
      opId: _decodeString(
        object.value['opId'] ?? _missing(path, 'opId'),
        '$path.opId',
      ),
      pagePublicId: _decodeString(
        object.value['pagePublicId'] ?? _missing(path, 'pagePublicId'),
        '$path.pagePublicId',
      ),
      sortIndex: _decodeNumber(
        object.value['sortIndex'] ?? _missing(path, 'sortIndex'),
        '$path.sortIndex',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'type': ConvexString('lineup.reorder'),
      if (expectedLife.isPresent)
        'expectedLife': _encodeNumber(expectedLife.value, '$path.expectedLife'),
      'expectedLineupRevision': _encodeNumber(
        expectedLineupRevision,
        '$path.expectedLineupRevision',
      ),
      'lineupPublicId': ConvexString(lineupPublicId),
      'opId': ConvexString(opId),
      'pagePublicId': ConvexString(pagePublicId),
      'sortIndex': _encodeNumber(sortIndex, '$path.sortIndex'),
    });
  }
}

final class OpsApplyBatchArgsOpsItemPageAdd extends OpsApplyBatchArgsOpsItem {
  const OpsApplyBatchArgsOpsItemPageAdd({
    required this.expectedStrategyRevision,
    required this.opId,
    required this.pagePublicId,
    required this.payload,
    required this.sortIndex,
    this.copyContentFromPagePublicId = const ConvexOptional.absent(),
    this.expectedLife = const ConvexOptional.absent(),
  });
  final ConvexOptional<String> copyContentFromPagePublicId;
  final ConvexOptional<double> expectedLife;
  final double expectedStrategyRevision;
  final String opId;
  final String pagePublicId;
  final OpsApplyBatchArgsOpsItemPageAddPayload payload;
  final double sortIndex;

  factory OpsApplyBatchArgsOpsItemPageAdd.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchArgsOpsItemPageAdd(
      copyContentFromPagePublicId:
          object.value.containsKey('copyContentFromPagePublicId')
          ? ConvexOptional.present(
              _decodeString(
                object.value['copyContentFromPagePublicId']!,
                '$path.copyContentFromPagePublicId',
              ),
            )
          : const ConvexOptional.absent(),
      expectedLife: object.value.containsKey('expectedLife')
          ? ConvexOptional.present(
              _decodeNumber(
                object.value['expectedLife']!,
                '$path.expectedLife',
              ),
            )
          : const ConvexOptional.absent(),
      expectedStrategyRevision: _decodeNumber(
        object.value['expectedStrategyRevision'] ??
            _missing(path, 'expectedStrategyRevision'),
        '$path.expectedStrategyRevision',
      ),
      opId: _decodeString(
        object.value['opId'] ?? _missing(path, 'opId'),
        '$path.opId',
      ),
      pagePublicId: _decodeString(
        object.value['pagePublicId'] ?? _missing(path, 'pagePublicId'),
        '$path.pagePublicId',
      ),
      payload: OpsApplyBatchArgsOpsItemPageAddPayload.decode(
        object.value['payload'] ?? _missing(path, 'payload'),
        '$path.payload',
      ),
      sortIndex: _decodeNumber(
        object.value['sortIndex'] ?? _missing(path, 'sortIndex'),
        '$path.sortIndex',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'type': ConvexString('page.add'),
      if (copyContentFromPagePublicId.isPresent)
        'copyContentFromPagePublicId': ConvexString(
          copyContentFromPagePublicId.value,
        ),
      if (expectedLife.isPresent)
        'expectedLife': _encodeNumber(expectedLife.value, '$path.expectedLife'),
      'expectedStrategyRevision': _encodeNumber(
        expectedStrategyRevision,
        '$path.expectedStrategyRevision',
      ),
      'opId': ConvexString(opId),
      'pagePublicId': ConvexString(pagePublicId),
      'payload': payload.encode('$path.payload'),
      'sortIndex': _encodeNumber(sortIndex, '$path.sortIndex'),
    });
  }
}

final class OpsApplyBatchArgsOpsItemPageAddPayload {
  const OpsApplyBatchArgsOpsItemPageAddPayload({
    this.isAttack = const ConvexOptional.absent(),
    this.isAutoNamed = const ConvexOptional.absent(),
    this.name = const ConvexOptional.absent(),
    this.settings = const ConvexOptional.absent(),
  });
  final ConvexOptional<bool> isAttack;
  final ConvexOptional<bool> isAutoNamed;
  final ConvexOptional<String> name;
  final ConvexOptional<OpsApplyBatchArgsOpsItemPageAddPayloadSettings> settings;

  factory OpsApplyBatchArgsOpsItemPageAddPayload.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchArgsOpsItemPageAddPayload(
      isAttack: object.value.containsKey('isAttack')
          ? ConvexOptional.present(
              _decodeBoolean(object.value['isAttack']!, '$path.isAttack'),
            )
          : const ConvexOptional.absent(),
      isAutoNamed: object.value.containsKey('isAutoNamed')
          ? ConvexOptional.present(
              _decodeBoolean(object.value['isAutoNamed']!, '$path.isAutoNamed'),
            )
          : const ConvexOptional.absent(),
      name: object.value.containsKey('name')
          ? ConvexOptional.present(
              _decodeString(object.value['name']!, '$path.name'),
            )
          : const ConvexOptional.absent(),
      settings: object.value.containsKey('settings')
          ? ConvexOptional.present(
              OpsApplyBatchArgsOpsItemPageAddPayloadSettings.decode(
                object.value['settings']!,
                '$path.settings',
              ),
            )
          : const ConvexOptional.absent(),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      if (isAttack.isPresent) 'isAttack': ConvexBoolean(isAttack.value),
      if (isAutoNamed.isPresent)
        'isAutoNamed': ConvexBoolean(isAutoNamed.value),
      if (name.isPresent) 'name': ConvexString(name.value),
      if (settings.isPresent)
        'settings': settings.value.encode('$path.settings'),
    });
  }
}

final class OpsApplyBatchArgsOpsItemPageAddPayloadSettings {
  const OpsApplyBatchArgsOpsItemPageAddPayloadSettings({
    required this.abilitySize,
    required this.agentSize,
    required this.useNeutralTeamColors,
  });
  final double abilitySize;
  final double agentSize;
  final bool useNeutralTeamColors;

  factory OpsApplyBatchArgsOpsItemPageAddPayloadSettings.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchArgsOpsItemPageAddPayloadSettings(
      abilitySize: _decodeNumber(
        object.value['abilitySize'] ?? _missing(path, 'abilitySize'),
        '$path.abilitySize',
      ),
      agentSize: _decodeNumber(
        object.value['agentSize'] ?? _missing(path, 'agentSize'),
        '$path.agentSize',
      ),
      useNeutralTeamColors: _decodeBoolean(
        object.value['useNeutralTeamColors'] ??
            _missing(path, 'useNeutralTeamColors'),
        '$path.useNeutralTeamColors',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'abilitySize': _encodeNumber(abilitySize, '$path.abilitySize'),
      'agentSize': _encodeNumber(agentSize, '$path.agentSize'),
      'useNeutralTeamColors': ConvexBoolean(useNeutralTeamColors),
    });
  }
}

final class OpsApplyBatchArgsOpsItemPageContentPatch
    extends OpsApplyBatchArgsOpsItem {
  const OpsApplyBatchArgsOpsItemPageContentPatch({
    required this.expectedPageContentRevision,
    required this.opId,
    required this.pagePublicId,
    required this.settings,
    this.expectedLife = const ConvexOptional.absent(),
  });
  final ConvexOptional<double> expectedLife;
  final double expectedPageContentRevision;
  final String opId;
  final String pagePublicId;
  final OpsApplyBatchArgsOpsItemPageAddPayloadSettings settings;

  factory OpsApplyBatchArgsOpsItemPageContentPatch.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchArgsOpsItemPageContentPatch(
      expectedLife: object.value.containsKey('expectedLife')
          ? ConvexOptional.present(
              _decodeNumber(
                object.value['expectedLife']!,
                '$path.expectedLife',
              ),
            )
          : const ConvexOptional.absent(),
      expectedPageContentRevision: _decodeNumber(
        object.value['expectedPageContentRevision'] ??
            _missing(path, 'expectedPageContentRevision'),
        '$path.expectedPageContentRevision',
      ),
      opId: _decodeString(
        object.value['opId'] ?? _missing(path, 'opId'),
        '$path.opId',
      ),
      pagePublicId: _decodeString(
        object.value['pagePublicId'] ?? _missing(path, 'pagePublicId'),
        '$path.pagePublicId',
      ),
      settings: OpsApplyBatchArgsOpsItemPageAddPayloadSettings.decode(
        object.value['settings'] ?? _missing(path, 'settings'),
        '$path.settings',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'type': ConvexString('pageContent.patch'),
      if (expectedLife.isPresent)
        'expectedLife': _encodeNumber(expectedLife.value, '$path.expectedLife'),
      'expectedPageContentRevision': _encodeNumber(
        expectedPageContentRevision,
        '$path.expectedPageContentRevision',
      ),
      'opId': ConvexString(opId),
      'pagePublicId': ConvexString(pagePublicId),
      'settings': settings.encode('$path.settings'),
    });
  }
}

final class OpsApplyBatchArgsOpsItemPageDelete
    extends OpsApplyBatchArgsOpsItem {
  const OpsApplyBatchArgsOpsItemPageDelete({
    required this.expectedStrategyRevision,
    required this.opId,
    required this.pagePublicId,
    this.expectedLife = const ConvexOptional.absent(),
  });
  final ConvexOptional<double> expectedLife;
  final double expectedStrategyRevision;
  final String opId;
  final String pagePublicId;

  factory OpsApplyBatchArgsOpsItemPageDelete.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchArgsOpsItemPageDelete(
      expectedLife: object.value.containsKey('expectedLife')
          ? ConvexOptional.present(
              _decodeNumber(
                object.value['expectedLife']!,
                '$path.expectedLife',
              ),
            )
          : const ConvexOptional.absent(),
      expectedStrategyRevision: _decodeNumber(
        object.value['expectedStrategyRevision'] ??
            _missing(path, 'expectedStrategyRevision'),
        '$path.expectedStrategyRevision',
      ),
      opId: _decodeString(
        object.value['opId'] ?? _missing(path, 'opId'),
        '$path.opId',
      ),
      pagePublicId: _decodeString(
        object.value['pagePublicId'] ?? _missing(path, 'pagePublicId'),
        '$path.pagePublicId',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'type': ConvexString('page.delete'),
      if (expectedLife.isPresent)
        'expectedLife': _encodeNumber(expectedLife.value, '$path.expectedLife'),
      'expectedStrategyRevision': _encodeNumber(
        expectedStrategyRevision,
        '$path.expectedStrategyRevision',
      ),
      'opId': ConvexString(opId),
      'pagePublicId': ConvexString(pagePublicId),
    });
  }
}

final class OpsApplyBatchArgsOpsItemPagePatch extends OpsApplyBatchArgsOpsItem {
  const OpsApplyBatchArgsOpsItemPagePatch({
    required this.expectedPageRevision,
    required this.opId,
    required this.pagePublicId,
    required this.payload,
    this.expectedLife = const ConvexOptional.absent(),
  });
  final ConvexOptional<double> expectedLife;
  final double expectedPageRevision;
  final String opId;
  final String pagePublicId;
  final OpsApplyBatchArgsOpsItemPageAddPayload payload;

  factory OpsApplyBatchArgsOpsItemPagePatch.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchArgsOpsItemPagePatch(
      expectedLife: object.value.containsKey('expectedLife')
          ? ConvexOptional.present(
              _decodeNumber(
                object.value['expectedLife']!,
                '$path.expectedLife',
              ),
            )
          : const ConvexOptional.absent(),
      expectedPageRevision: _decodeNumber(
        object.value['expectedPageRevision'] ??
            _missing(path, 'expectedPageRevision'),
        '$path.expectedPageRevision',
      ),
      opId: _decodeString(
        object.value['opId'] ?? _missing(path, 'opId'),
        '$path.opId',
      ),
      pagePublicId: _decodeString(
        object.value['pagePublicId'] ?? _missing(path, 'pagePublicId'),
        '$path.pagePublicId',
      ),
      payload: OpsApplyBatchArgsOpsItemPageAddPayload.decode(
        object.value['payload'] ?? _missing(path, 'payload'),
        '$path.payload',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'type': ConvexString('page.patch'),
      if (expectedLife.isPresent)
        'expectedLife': _encodeNumber(expectedLife.value, '$path.expectedLife'),
      'expectedPageRevision': _encodeNumber(
        expectedPageRevision,
        '$path.expectedPageRevision',
      ),
      'opId': ConvexString(opId),
      'pagePublicId': ConvexString(pagePublicId),
      'payload': payload.encode('$path.payload'),
    });
  }
}

final class OpsApplyBatchArgsOpsItemPageReorder
    extends OpsApplyBatchArgsOpsItem {
  const OpsApplyBatchArgsOpsItemPageReorder({
    required this.expectedStrategyRevision,
    required this.opId,
    required this.pagePublicId,
    required this.sortIndex,
    this.expectedLife = const ConvexOptional.absent(),
  });
  final ConvexOptional<double> expectedLife;
  final double expectedStrategyRevision;
  final String opId;
  final String pagePublicId;
  final double sortIndex;

  factory OpsApplyBatchArgsOpsItemPageReorder.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchArgsOpsItemPageReorder(
      expectedLife: object.value.containsKey('expectedLife')
          ? ConvexOptional.present(
              _decodeNumber(
                object.value['expectedLife']!,
                '$path.expectedLife',
              ),
            )
          : const ConvexOptional.absent(),
      expectedStrategyRevision: _decodeNumber(
        object.value['expectedStrategyRevision'] ??
            _missing(path, 'expectedStrategyRevision'),
        '$path.expectedStrategyRevision',
      ),
      opId: _decodeString(
        object.value['opId'] ?? _missing(path, 'opId'),
        '$path.opId',
      ),
      pagePublicId: _decodeString(
        object.value['pagePublicId'] ?? _missing(path, 'pagePublicId'),
        '$path.pagePublicId',
      ),
      sortIndex: _decodeNumber(
        object.value['sortIndex'] ?? _missing(path, 'sortIndex'),
        '$path.sortIndex',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'type': ConvexString('page.reorder'),
      if (expectedLife.isPresent)
        'expectedLife': _encodeNumber(expectedLife.value, '$path.expectedLife'),
      'expectedStrategyRevision': _encodeNumber(
        expectedStrategyRevision,
        '$path.expectedStrategyRevision',
      ),
      'opId': ConvexString(opId),
      'pagePublicId': ConvexString(pagePublicId),
      'sortIndex': _encodeNumber(sortIndex, '$path.sortIndex'),
    });
  }
}

final class OpsApplyBatchArgsOpsItemPageRestore
    extends OpsApplyBatchArgsOpsItem {
  const OpsApplyBatchArgsOpsItemPageRestore({
    required this.opId,
    required this.pagePublicId,
    this.expectedLife = const ConvexOptional.absent(),
  });
  final ConvexOptional<double> expectedLife;
  final String opId;
  final String pagePublicId;

  factory OpsApplyBatchArgsOpsItemPageRestore.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchArgsOpsItemPageRestore(
      expectedLife: object.value.containsKey('expectedLife')
          ? ConvexOptional.present(
              _decodeNumber(
                object.value['expectedLife']!,
                '$path.expectedLife',
              ),
            )
          : const ConvexOptional.absent(),
      opId: _decodeString(
        object.value['opId'] ?? _missing(path, 'opId'),
        '$path.opId',
      ),
      pagePublicId: _decodeString(
        object.value['pagePublicId'] ?? _missing(path, 'pagePublicId'),
        '$path.pagePublicId',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'type': ConvexString('page.restore'),
      if (expectedLife.isPresent)
        'expectedLife': _encodeNumber(expectedLife.value, '$path.expectedLife'),
      'opId': ConvexString(opId),
      'pagePublicId': ConvexString(pagePublicId),
    });
  }
}

final class OpsApplyBatchArgsOpsItemStrategyPatch
    extends OpsApplyBatchArgsOpsItem {
  const OpsApplyBatchArgsOpsItemStrategyPatch({
    required this.expectedStrategyRevision,
    required this.opId,
    required this.payload,
    this.expectedLife = const ConvexOptional.absent(),
  });
  final ConvexOptional<double> expectedLife;
  final double expectedStrategyRevision;
  final String opId;
  final OpsApplyBatchArgsOpsItemStrategyPatchPayload payload;

  factory OpsApplyBatchArgsOpsItemStrategyPatch.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchArgsOpsItemStrategyPatch(
      expectedLife: object.value.containsKey('expectedLife')
          ? ConvexOptional.present(
              _decodeNumber(
                object.value['expectedLife']!,
                '$path.expectedLife',
              ),
            )
          : const ConvexOptional.absent(),
      expectedStrategyRevision: _decodeNumber(
        object.value['expectedStrategyRevision'] ??
            _missing(path, 'expectedStrategyRevision'),
        '$path.expectedStrategyRevision',
      ),
      opId: _decodeString(
        object.value['opId'] ?? _missing(path, 'opId'),
        '$path.opId',
      ),
      payload: OpsApplyBatchArgsOpsItemStrategyPatchPayload.decode(
        object.value['payload'] ?? _missing(path, 'payload'),
        '$path.payload',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'type': ConvexString('strategy.patch'),
      if (expectedLife.isPresent)
        'expectedLife': _encodeNumber(expectedLife.value, '$path.expectedLife'),
      'expectedStrategyRevision': _encodeNumber(
        expectedStrategyRevision,
        '$path.expectedStrategyRevision',
      ),
      'opId': ConvexString(opId),
      'payload': payload.encode('$path.payload'),
    });
  }
}

final class OpsApplyBatchArgsOpsItemStrategyPatchPayload {
  const OpsApplyBatchArgsOpsItemStrategyPatchPayload({
    this.clearThemeOverridePalette = const ConvexOptional.absent(),
    this.clearThemeProfileId = const ConvexOptional.absent(),
    this.mapData = const ConvexOptional.absent(),
    this.name = const ConvexOptional.absent(),
    this.themeOverridePalette = const ConvexOptional.absent(),
    this.themeProfileId = const ConvexOptional.absent(),
  });
  final ConvexOptional<bool> clearThemeOverridePalette;
  final ConvexOptional<bool> clearThemeProfileId;
  final ConvexOptional<String> mapData;
  final ConvexOptional<String> name;
  final ConvexOptional<
    OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette
  >
  themeOverridePalette;
  final ConvexOptional<String> themeProfileId;

  factory OpsApplyBatchArgsOpsItemStrategyPatchPayload.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchArgsOpsItemStrategyPatchPayload(
      clearThemeOverridePalette:
          object.value.containsKey('clearThemeOverridePalette')
          ? ConvexOptional.present(
              _decodeBoolean(
                object.value['clearThemeOverridePalette']!,
                '$path.clearThemeOverridePalette',
              ),
            )
          : const ConvexOptional.absent(),
      clearThemeProfileId: object.value.containsKey('clearThemeProfileId')
          ? ConvexOptional.present(
              _decodeBoolean(
                object.value['clearThemeProfileId']!,
                '$path.clearThemeProfileId',
              ),
            )
          : const ConvexOptional.absent(),
      mapData: object.value.containsKey('mapData')
          ? ConvexOptional.present(
              _decodeString(object.value['mapData']!, '$path.mapData'),
            )
          : const ConvexOptional.absent(),
      name: object.value.containsKey('name')
          ? ConvexOptional.present(
              _decodeString(object.value['name']!, '$path.name'),
            )
          : const ConvexOptional.absent(),
      themeOverridePalette: object.value.containsKey('themeOverridePalette')
          ? ConvexOptional.present(
              OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette.decode(
                object.value['themeOverridePalette']!,
                '$path.themeOverridePalette',
              ),
            )
          : const ConvexOptional.absent(),
      themeProfileId: object.value.containsKey('themeProfileId')
          ? ConvexOptional.present(
              _decodeString(
                object.value['themeProfileId']!,
                '$path.themeProfileId',
              ),
            )
          : const ConvexOptional.absent(),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      if (clearThemeOverridePalette.isPresent)
        'clearThemeOverridePalette': ConvexBoolean(
          clearThemeOverridePalette.value,
        ),
      if (clearThemeProfileId.isPresent)
        'clearThemeProfileId': ConvexBoolean(clearThemeProfileId.value),
      if (mapData.isPresent) 'mapData': ConvexString(mapData.value),
      if (name.isPresent) 'name': ConvexString(name.value),
      if (themeOverridePalette.isPresent)
        'themeOverridePalette': themeOverridePalette.value.encode(
          '$path.themeOverridePalette',
        ),
      if (themeProfileId.isPresent)
        'themeProfileId': ConvexString(themeProfileId.value),
    });
  }
}

final class OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette {
  const OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette({
    required this.baseValue,
    required this.detail,
    required this.highlight,
  });
  final String baseValue;
  final String detail;
  final String highlight;

  factory OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette(
      baseValue: _decodeString(
        object.value['base'] ?? _missing(path, 'base'),
        '$path.base',
      ),
      detail: _decodeString(
        object.value['detail'] ?? _missing(path, 'detail'),
        '$path.detail',
      ),
      highlight: _decodeString(
        object.value['highlight'] ?? _missing(path, 'highlight'),
        '$path.highlight',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'base': ConvexString(baseValue),
      'detail': ConvexString(detail),
      'highlight': ConvexString(highlight),
    });
  }
}

final class OpsApplyBatchResult {
  const OpsApplyBatchResult({
    required this.results,
    required this.strategyPublicId,
    this.serverTime = const ConvexOptional.absent(),
  });
  final List<OpsApplyBatchResultResultsItem> results;
  final ConvexOptional<double> serverTime;
  final String strategyPublicId;

  factory OpsApplyBatchResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchResult(
      results:
          _decodeArray(
                object.value['results'] ?? _missing(path, 'results'),
                '$path.results',
              ).value.indexed
              .map(
                (entry) => OpsApplyBatchResultResultsItem.decode(
                  entry.$2,
                  _indexPath('$path.results', entry.$1),
                ),
              )
              .toList(growable: false),
      serverTime: object.value.containsKey('serverTime')
          ? ConvexOptional.present(
              _decodeNumber(object.value['serverTime']!, '$path.serverTime'),
            )
          : const ConvexOptional.absent(),
      strategyPublicId: _decodeString(
        object.value['strategyPublicId'] ?? _missing(path, 'strategyPublicId'),
        '$path.strategyPublicId',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'results': ConvexArray(
        results.indexed
            .map(
              (entry) => entry.$2.encode(_indexPath('$path.results', entry.$1)),
            )
            .toList(growable: false),
      ),
      if (serverTime.isPresent)
        'serverTime': _encodeNumber(serverTime.value, '$path.serverTime'),
      'strategyPublicId': ConvexString(strategyPublicId),
    });
  }
}

final class OpsApplyBatchResultResultsItemApplied
    extends OpsApplyBatchResultResultsItem {
  const OpsApplyBatchResultResultsItemApplied({
    required this.appliedRevision,
    required this.opId,
    this.appliedLife = const ConvexOptional.absent(),
  });
  final ConvexOptional<double> appliedLife;
  final double appliedRevision;
  final String opId;

  factory OpsApplyBatchResultResultsItemApplied.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchResultResultsItemApplied(
      appliedLife: object.value.containsKey('appliedLife')
          ? ConvexOptional.present(
              _decodeNumber(object.value['appliedLife']!, '$path.appliedLife'),
            )
          : const ConvexOptional.absent(),
      appliedRevision: _decodeNumber(
        object.value['appliedRevision'] ?? _missing(path, 'appliedRevision'),
        '$path.appliedRevision',
      ),
      opId: _decodeString(
        object.value['opId'] ?? _missing(path, 'opId'),
        '$path.opId',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'status': ConvexString('applied'),
      if (appliedLife.isPresent)
        'appliedLife': _encodeNumber(appliedLife.value, '$path.appliedLife'),
      'appliedRevision': _encodeNumber(
        appliedRevision,
        '$path.appliedRevision',
      ),
      'opId': ConvexString(opId),
    });
  }
}

final class OpsApplyBatchResultResultsItemFailed
    extends OpsApplyBatchResultResultsItem {
  const OpsApplyBatchResultResultsItemFailed({
    required this.code,
    required this.message,
    required this.opId,
    required this.rawCode,
  });
  final String code;
  final String message;
  final String opId;
  final String rawCode;

  factory OpsApplyBatchResultResultsItemFailed.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchResultResultsItemFailed(
      code: _decodeString(
        object.value['code'] ?? _missing(path, 'code'),
        '$path.code',
      ),
      message: _decodeString(
        object.value['message'] ?? _missing(path, 'message'),
        '$path.message',
      ),
      opId: _decodeString(
        object.value['opId'] ?? _missing(path, 'opId'),
        '$path.opId',
      ),
      rawCode: _decodeString(
        object.value['rawCode'] ?? _missing(path, 'rawCode'),
        '$path.rawCode',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'status': ConvexString('failed'),
      'code': ConvexString(code),
      'message': ConvexString(message),
      'opId': ConvexString(opId),
      'rawCode': ConvexString(rawCode),
    });
  }
}

final class OpsApplyBatchResultResultsItemNoop
    extends OpsApplyBatchResultResultsItem {
  const OpsApplyBatchResultResultsItemNoop({
    required this.opId,
    this.currentLife = const ConvexOptional.absent(),
    this.currentRevision = const ConvexOptional.absent(),
    this.wasApplied = const ConvexOptional.absent(),
  });
  final ConvexOptional<double> currentLife;
  final ConvexOptional<double> currentRevision;
  final String opId;
  final ConvexOptional<bool> wasApplied;

  factory OpsApplyBatchResultResultsItemNoop.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchResultResultsItemNoop(
      currentLife: object.value.containsKey('currentLife')
          ? ConvexOptional.present(
              _decodeNumber(object.value['currentLife']!, '$path.currentLife'),
            )
          : const ConvexOptional.absent(),
      currentRevision: object.value.containsKey('currentRevision')
          ? ConvexOptional.present(
              _decodeNumber(
                object.value['currentRevision']!,
                '$path.currentRevision',
              ),
            )
          : const ConvexOptional.absent(),
      opId: _decodeString(
        object.value['opId'] ?? _missing(path, 'opId'),
        '$path.opId',
      ),
      wasApplied: object.value.containsKey('wasApplied')
          ? ConvexOptional.present(
              _decodeBoolean(object.value['wasApplied']!, '$path.wasApplied'),
            )
          : const ConvexOptional.absent(),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'status': ConvexString('noop'),
      if (currentLife.isPresent)
        'currentLife': _encodeNumber(currentLife.value, '$path.currentLife'),
      if (currentRevision.isPresent)
        'currentRevision': _encodeNumber(
          currentRevision.value,
          '$path.currentRevision',
        ),
      'opId': ConvexString(opId),
      if (wasApplied.isPresent) 'wasApplied': ConvexBoolean(wasApplied.value),
    });
  }
}

final class OpsApplyBatchResultResultsItemRejected
    extends OpsApplyBatchResultResultsItem {
  const OpsApplyBatchResultResultsItemRejected({
    required this.opId,
    required this.reason,
    this.current = const ConvexOptional.absent(),
  });
  final ConvexOptional<OpsApplyBatchResultResultsItemRejectedCurrent> current;
  final String opId;
  final OpsApplyBatchResultResultsItemRejectedReason reason;

  factory OpsApplyBatchResultResultsItemRejected.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchResultResultsItemRejected(
      current: object.value.containsKey('current')
          ? ConvexOptional.present(
              OpsApplyBatchResultResultsItemRejectedCurrent.decode(
                object.value['current']!,
                '$path.current',
              ),
            )
          : const ConvexOptional.absent(),
      opId: _decodeString(
        object.value['opId'] ?? _missing(path, 'opId'),
        '$path.opId',
      ),
      reason: OpsApplyBatchResultResultsItemRejectedReason.fromWireName(
        _decodeString(
          object.value['reason'] ?? _missing(path, 'reason'),
          '$path.reason',
        ),
        '$path.reason',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'status': ConvexString('rejected'),
      if (current.isPresent) 'current': current.value.encode('$path.current'),
      'opId': ConvexString(opId),
      'reason': ConvexString(reason.wireName),
    });
  }
}

final class OpsApplyBatchResultResultsItemRejectedCurrentElement
    extends OpsApplyBatchResultResultsItemRejectedCurrent {
  const OpsApplyBatchResultResultsItemRejectedCurrentElement({
    required this.revision,
    required this.value,
    this.life = const ConvexOptional.absent(),
  });
  final ConvexOptional<double> life;
  final double revision;
  final CloudPayload value;

  factory OpsApplyBatchResultResultsItemRejectedCurrentElement.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchResultResultsItemRejectedCurrentElement(
      life: object.value.containsKey('life')
          ? ConvexOptional.present(
              _decodeNumber(object.value['life']!, '$path.life'),
            )
          : const ConvexOptional.absent(),
      revision: _decodeNumber(
        object.value['revision'] ?? _missing(path, 'revision'),
        '$path.revision',
      ),
      value: _decodeOpsApplyBatchResultResultsItemRejectedCurrentElementValue(
        object.value['value'] ?? _missing(path, 'value'),
        '$path.value',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'type': ConvexString('element'),
      if (life.isPresent) 'life': _encodeNumber(life.value, '$path.life'),
      'revision': _encodeNumber(revision, '$path.revision'),
      'value': _encodeOpsApplyBatchResultResultsItemRejectedCurrentElementValue(
        value,
        '$path.value',
      ),
    });
  }
}

final class OpsApplyBatchResultResultsItemRejectedCurrentLineup
    extends OpsApplyBatchResultResultsItemRejectedCurrent {
  const OpsApplyBatchResultResultsItemRejectedCurrentLineup({
    required this.revision,
    required this.value,
    this.life = const ConvexOptional.absent(),
  });
  final ConvexOptional<double> life;
  final double revision;
  final CloudPayload value;

  factory OpsApplyBatchResultResultsItemRejectedCurrentLineup.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchResultResultsItemRejectedCurrentLineup(
      life: object.value.containsKey('life')
          ? ConvexOptional.present(
              _decodeNumber(object.value['life']!, '$path.life'),
            )
          : const ConvexOptional.absent(),
      revision: _decodeNumber(
        object.value['revision'] ?? _missing(path, 'revision'),
        '$path.revision',
      ),
      value: _decodePayload(
        () => const LineupsConvexCodec().decode(
          object.value['value'] ?? _missing(path, 'value'),
        ),
        '$path.value',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'type': ConvexString('lineup'),
      if (life.isPresent) 'life': _encodeNumber(life.value, '$path.life'),
      'revision': _encodeNumber(revision, '$path.revision'),
      'value': _encodePayload(
        () => const LineupsConvexCodec().encode(value),
        '$path.value',
      ),
    });
  }
}

final class OpsApplyBatchResultResultsItemRejectedCurrentPage
    extends OpsApplyBatchResultResultsItemRejectedCurrent {
  const OpsApplyBatchResultResultsItemRejectedCurrentPage({
    required this.revision,
    required this.value,
    this.life = const ConvexOptional.absent(),
  });
  final ConvexOptional<double> life;
  final double revision;
  final OpsApplyBatchResultResultsItemRejectedCurrentPageValue value;

  factory OpsApplyBatchResultResultsItemRejectedCurrentPage.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchResultResultsItemRejectedCurrentPage(
      life: object.value.containsKey('life')
          ? ConvexOptional.present(
              _decodeNumber(object.value['life']!, '$path.life'),
            )
          : const ConvexOptional.absent(),
      revision: _decodeNumber(
        object.value['revision'] ?? _missing(path, 'revision'),
        '$path.revision',
      ),
      value: OpsApplyBatchResultResultsItemRejectedCurrentPageValue.decode(
        object.value['value'] ?? _missing(path, 'value'),
        '$path.value',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'type': ConvexString('page'),
      if (life.isPresent) 'life': _encodeNumber(life.value, '$path.life'),
      'revision': _encodeNumber(revision, '$path.revision'),
      'value': value.encode('$path.value'),
    });
  }
}

final class OpsApplyBatchResultResultsItemRejectedCurrentPageContent
    extends OpsApplyBatchResultResultsItemRejectedCurrent {
  const OpsApplyBatchResultResultsItemRejectedCurrentPageContent({
    required this.revision,
    required this.value,
    this.life = const ConvexOptional.absent(),
  });
  final ConvexOptional<double> life;
  final double revision;
  final OpsApplyBatchResultResultsItemRejectedCurrentPageContentValue value;

  factory OpsApplyBatchResultResultsItemRejectedCurrentPageContent.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchResultResultsItemRejectedCurrentPageContent(
      life: object.value.containsKey('life')
          ? ConvexOptional.present(
              _decodeNumber(object.value['life']!, '$path.life'),
            )
          : const ConvexOptional.absent(),
      revision: _decodeNumber(
        object.value['revision'] ?? _missing(path, 'revision'),
        '$path.revision',
      ),
      value:
          OpsApplyBatchResultResultsItemRejectedCurrentPageContentValue.decode(
            object.value['value'] ?? _missing(path, 'value'),
            '$path.value',
          ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'type': ConvexString('pageContent'),
      if (life.isPresent) 'life': _encodeNumber(life.value, '$path.life'),
      'revision': _encodeNumber(revision, '$path.revision'),
      'value': value.encode('$path.value'),
    });
  }
}

final class OpsApplyBatchResultResultsItemRejectedCurrentPageContentValue {
  const OpsApplyBatchResultResultsItemRejectedCurrentPageContentValue({
    required this.settings,
  });
  final OpsApplyBatchArgsOpsItemPageAddPayloadSettings? settings;

  factory OpsApplyBatchResultResultsItemRejectedCurrentPageContentValue.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchResultResultsItemRejectedCurrentPageContentValue(
      settings:
          (object.value['settings'] ?? _missing(path, 'settings')) is ConvexNull
          ? null
          : OpsApplyBatchArgsOpsItemPageAddPayloadSettings.decode(
              object.value['settings'] ?? _missing(path, 'settings'),
              '$path.settings',
            ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'settings': settings == null
          ? const ConvexNull()
          : settings!.encode('$path.settings'),
    });
  }
}

final class OpsApplyBatchResultResultsItemRejectedCurrentPageValue {
  const OpsApplyBatchResultResultsItemRejectedCurrentPageValue({
    required this.isAttack,
    required this.name,
    required this.sortIndex,
    this.isAutoNamed = const ConvexOptional.absent(),
  });
  final bool isAttack;
  final ConvexOptional<bool> isAutoNamed;
  final String name;
  final double sortIndex;

  factory OpsApplyBatchResultResultsItemRejectedCurrentPageValue.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchResultResultsItemRejectedCurrentPageValue(
      isAttack: _decodeBoolean(
        object.value['isAttack'] ?? _missing(path, 'isAttack'),
        '$path.isAttack',
      ),
      isAutoNamed: object.value.containsKey('isAutoNamed')
          ? ConvexOptional.present(
              _decodeBoolean(object.value['isAutoNamed']!, '$path.isAutoNamed'),
            )
          : const ConvexOptional.absent(),
      name: _decodeString(
        object.value['name'] ?? _missing(path, 'name'),
        '$path.name',
      ),
      sortIndex: _decodeNumber(
        object.value['sortIndex'] ?? _missing(path, 'sortIndex'),
        '$path.sortIndex',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'isAttack': ConvexBoolean(isAttack),
      if (isAutoNamed.isPresent)
        'isAutoNamed': ConvexBoolean(isAutoNamed.value),
      'name': ConvexString(name),
      'sortIndex': _encodeNumber(sortIndex, '$path.sortIndex'),
    });
  }
}

final class OpsApplyBatchResultResultsItemRejectedCurrentStrategy
    extends OpsApplyBatchResultResultsItemRejectedCurrent {
  const OpsApplyBatchResultResultsItemRejectedCurrentStrategy({
    required this.revision,
    required this.value,
    this.life = const ConvexOptional.absent(),
  });
  final ConvexOptional<double> life;
  final double revision;
  final OpsApplyBatchResultResultsItemRejectedCurrentStrategyValue value;

  factory OpsApplyBatchResultResultsItemRejectedCurrentStrategy.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchResultResultsItemRejectedCurrentStrategy(
      life: object.value.containsKey('life')
          ? ConvexOptional.present(
              _decodeNumber(object.value['life']!, '$path.life'),
            )
          : const ConvexOptional.absent(),
      revision: _decodeNumber(
        object.value['revision'] ?? _missing(path, 'revision'),
        '$path.revision',
      ),
      value: OpsApplyBatchResultResultsItemRejectedCurrentStrategyValue.decode(
        object.value['value'] ?? _missing(path, 'value'),
        '$path.value',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'type': ConvexString('strategy'),
      if (life.isPresent) 'life': _encodeNumber(life.value, '$path.life'),
      'revision': _encodeNumber(revision, '$path.revision'),
      'value': value.encode('$path.value'),
    });
  }
}

final class OpsApplyBatchResultResultsItemRejectedCurrentStrategyValue {
  const OpsApplyBatchResultResultsItemRejectedCurrentStrategyValue({
    required this.mapData,
    required this.name,
    required this.themeOverridePalette,
    required this.themeProfileId,
  });
  final String mapData;
  final String name;
  final OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette?
  themeOverridePalette;
  final String? themeProfileId;

  factory OpsApplyBatchResultResultsItemRejectedCurrentStrategyValue.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return OpsApplyBatchResultResultsItemRejectedCurrentStrategyValue(
      mapData: _decodeString(
        object.value['mapData'] ?? _missing(path, 'mapData'),
        '$path.mapData',
      ),
      name: _decodeString(
        object.value['name'] ?? _missing(path, 'name'),
        '$path.name',
      ),
      themeOverridePalette:
          (object.value['themeOverridePalette'] ??
                  _missing(path, 'themeOverridePalette'))
              is ConvexNull
          ? null
          : OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette.decode(
              object.value['themeOverridePalette'] ??
                  _missing(path, 'themeOverridePalette'),
              '$path.themeOverridePalette',
            ),
      themeProfileId:
          (object.value['themeProfileId'] ?? _missing(path, 'themeProfileId'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['themeProfileId'] ??
                  _missing(path, 'themeProfileId'),
              '$path.themeProfileId',
            ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'mapData': ConvexString(mapData),
      'name': ConvexString(name),
      'themeOverridePalette': themeOverridePalette == null
          ? const ConvexNull()
          : themeOverridePalette!.encode('$path.themeOverridePalette'),
      'themeProfileId': themeProfileId == null
          ? const ConvexNull()
          : ConvexString(themeProfileId!),
    });
  }
}

final class PageGetElementSliceResult {
  const PageGetElementSliceResult({
    required this.assets,
    required this.elements,
  });
  final List<ImagesListForStrategyResultItem> assets;
  final List<ElementsListForPageResultItem> elements;

  factory PageGetElementSliceResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return PageGetElementSliceResult(
      assets:
          _decodeArray(
                object.value['assets'] ?? _missing(path, 'assets'),
                '$path.assets',
              ).value.indexed
              .map(
                (entry) => ImagesListForStrategyResultItem.decode(
                  entry.$2,
                  _indexPath('$path.assets', entry.$1),
                ),
              )
              .toList(growable: false),
      elements:
          _decodeArray(
                object.value['elements'] ?? _missing(path, 'elements'),
                '$path.elements',
              ).value.indexed
              .map(
                (entry) => ElementsListForPageResultItem.decode(
                  entry.$2,
                  _indexPath('$path.elements', entry.$1),
                ),
              )
              .toList(growable: false),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'assets': ConvexArray(
        assets.indexed
            .map(
              (entry) => entry.$2.encode(_indexPath('$path.assets', entry.$1)),
            )
            .toList(growable: false),
      ),
      'elements': ConvexArray(
        elements.indexed
            .map(
              (entry) =>
                  entry.$2.encode(_indexPath('$path.elements', entry.$1)),
            )
            .toList(growable: false),
      ),
    });
  }
}

final class PageGetFrameResult {
  const PageGetFrameResult({
    required this.assets,
    required this.content,
    required this.lineups,
    required this.page,
  });
  final List<ImagesListForStrategyResultItem> assets;
  final PageGetFrameResultContent content;
  final List<LineupsListForPageResultItem> lineups;
  final PageGetFrameResultPage page;

  factory PageGetFrameResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return PageGetFrameResult(
      assets:
          _decodeArray(
                object.value['assets'] ?? _missing(path, 'assets'),
                '$path.assets',
              ).value.indexed
              .map(
                (entry) => ImagesListForStrategyResultItem.decode(
                  entry.$2,
                  _indexPath('$path.assets', entry.$1),
                ),
              )
              .toList(growable: false),
      content: PageGetFrameResultContent.decode(
        object.value['content'] ?? _missing(path, 'content'),
        '$path.content',
      ),
      lineups:
          _decodeArray(
                object.value['lineups'] ?? _missing(path, 'lineups'),
                '$path.lineups',
              ).value.indexed
              .map(
                (entry) => LineupsListForPageResultItem.decode(
                  entry.$2,
                  _indexPath('$path.lineups', entry.$1),
                ),
              )
              .toList(growable: false),
      page: PageGetFrameResultPage.decode(
        object.value['page'] ?? _missing(path, 'page'),
        '$path.page',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'assets': ConvexArray(
        assets.indexed
            .map(
              (entry) => entry.$2.encode(_indexPath('$path.assets', entry.$1)),
            )
            .toList(growable: false),
      ),
      'content': content.encode('$path.content'),
      'lineups': ConvexArray(
        lineups.indexed
            .map(
              (entry) => entry.$2.encode(_indexPath('$path.lineups', entry.$1)),
            )
            .toList(growable: false),
      ),
      'page': page.encode('$path.page'),
    });
  }
}

final class PageGetFrameResultContent {
  const PageGetFrameResultContent({
    required this.createdAt,
    required this.revision,
    required this.settings,
    required this.updatedAt,
  });
  final double createdAt;
  final double revision;
  final OpsApplyBatchArgsOpsItemPageAddPayloadSettings? settings;
  final double updatedAt;

  factory PageGetFrameResultContent.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return PageGetFrameResultContent(
      createdAt: _decodeNumber(
        object.value['createdAt'] ?? _missing(path, 'createdAt'),
        '$path.createdAt',
      ),
      revision: _decodeNumber(
        object.value['revision'] ?? _missing(path, 'revision'),
        '$path.revision',
      ),
      settings:
          (object.value['settings'] ?? _missing(path, 'settings')) is ConvexNull
          ? null
          : OpsApplyBatchArgsOpsItemPageAddPayloadSettings.decode(
              object.value['settings'] ?? _missing(path, 'settings'),
              '$path.settings',
            ),
      updatedAt: _decodeNumber(
        object.value['updatedAt'] ?? _missing(path, 'updatedAt'),
        '$path.updatedAt',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'createdAt': _encodeNumber(createdAt, '$path.createdAt'),
      'revision': _encodeNumber(revision, '$path.revision'),
      'settings': settings == null
          ? const ConvexNull()
          : settings!.encode('$path.settings'),
      'updatedAt': _encodeNumber(updatedAt, '$path.updatedAt'),
    });
  }
}

final class PageGetFrameResultPage {
  const PageGetFrameResultPage({
    required this.createdAt,
    required this.isAttack,
    required this.name,
    required this.publicId,
    required this.revision,
    required this.sortIndex,
    required this.strategyPublicId,
    required this.updatedAt,
    this.isAutoNamed = const ConvexOptional.absent(),
  });
  final double createdAt;
  final bool isAttack;
  final ConvexOptional<bool> isAutoNamed;
  final String name;
  final String publicId;
  final double revision;
  final double sortIndex;
  final String strategyPublicId;
  final double updatedAt;

  factory PageGetFrameResultPage.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return PageGetFrameResultPage(
      createdAt: _decodeNumber(
        object.value['createdAt'] ?? _missing(path, 'createdAt'),
        '$path.createdAt',
      ),
      isAttack: _decodeBoolean(
        object.value['isAttack'] ?? _missing(path, 'isAttack'),
        '$path.isAttack',
      ),
      isAutoNamed: object.value.containsKey('isAutoNamed')
          ? ConvexOptional.present(
              _decodeBoolean(object.value['isAutoNamed']!, '$path.isAutoNamed'),
            )
          : const ConvexOptional.absent(),
      name: _decodeString(
        object.value['name'] ?? _missing(path, 'name'),
        '$path.name',
      ),
      publicId: _decodeString(
        object.value['publicId'] ?? _missing(path, 'publicId'),
        '$path.publicId',
      ),
      revision: _decodeNumber(
        object.value['revision'] ?? _missing(path, 'revision'),
        '$path.revision',
      ),
      sortIndex: _decodeNumber(
        object.value['sortIndex'] ?? _missing(path, 'sortIndex'),
        '$path.sortIndex',
      ),
      strategyPublicId: _decodeString(
        object.value['strategyPublicId'] ?? _missing(path, 'strategyPublicId'),
        '$path.strategyPublicId',
      ),
      updatedAt: _decodeNumber(
        object.value['updatedAt'] ?? _missing(path, 'updatedAt'),
        '$path.updatedAt',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'createdAt': _encodeNumber(createdAt, '$path.createdAt'),
      'isAttack': ConvexBoolean(isAttack),
      if (isAutoNamed.isPresent)
        'isAutoNamed': ConvexBoolean(isAutoNamed.value),
      'name': ConvexString(name),
      'publicId': ConvexString(publicId),
      'revision': _encodeNumber(revision, '$path.revision'),
      'sortIndex': _encodeNumber(sortIndex, '$path.sortIndex'),
      'strategyPublicId': ConvexString(strategyPublicId),
      'updatedAt': _encodeNumber(updatedAt, '$path.updatedAt'),
    });
  }
}

final class PageGetSnapshotResult {
  const PageGetSnapshotResult({
    required this.assets,
    required this.content,
    required this.elements,
    required this.lineups,
    required this.page,
  });
  final List<ImagesListForStrategyResultItem> assets;
  final PageGetFrameResultContent content;
  final List<ElementsListForPageResultItem> elements;
  final List<LineupsListForPageResultItem> lineups;
  final PageGetFrameResultPage page;

  factory PageGetSnapshotResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return PageGetSnapshotResult(
      assets:
          _decodeArray(
                object.value['assets'] ?? _missing(path, 'assets'),
                '$path.assets',
              ).value.indexed
              .map(
                (entry) => ImagesListForStrategyResultItem.decode(
                  entry.$2,
                  _indexPath('$path.assets', entry.$1),
                ),
              )
              .toList(growable: false),
      content: PageGetFrameResultContent.decode(
        object.value['content'] ?? _missing(path, 'content'),
        '$path.content',
      ),
      elements:
          _decodeArray(
                object.value['elements'] ?? _missing(path, 'elements'),
                '$path.elements',
              ).value.indexed
              .map(
                (entry) => ElementsListForPageResultItem.decode(
                  entry.$2,
                  _indexPath('$path.elements', entry.$1),
                ),
              )
              .toList(growable: false),
      lineups:
          _decodeArray(
                object.value['lineups'] ?? _missing(path, 'lineups'),
                '$path.lineups',
              ).value.indexed
              .map(
                (entry) => LineupsListForPageResultItem.decode(
                  entry.$2,
                  _indexPath('$path.lineups', entry.$1),
                ),
              )
              .toList(growable: false),
      page: PageGetFrameResultPage.decode(
        object.value['page'] ?? _missing(path, 'page'),
        '$path.page',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'assets': ConvexArray(
        assets.indexed
            .map(
              (entry) => entry.$2.encode(_indexPath('$path.assets', entry.$1)),
            )
            .toList(growable: false),
      ),
      'content': content.encode('$path.content'),
      'elements': ConvexArray(
        elements.indexed
            .map(
              (entry) =>
                  entry.$2.encode(_indexPath('$path.elements', entry.$1)),
            )
            .toList(growable: false),
      ),
      'lineups': ConvexArray(
        lineups.indexed
            .map(
              (entry) => entry.$2.encode(_indexPath('$path.lineups', entry.$1)),
            )
            .toList(growable: false),
      ),
      'page': page.encode('$path.page'),
    });
  }
}

final class PagesListTrashedResultItem {
  const PagesListTrashedResultItem({
    required this.deletedAt,
    required this.deletedByName,
    required this.deletedByYou,
    required this.name,
    required this.publicId,
    required this.restorableUntil,
  });
  final double deletedAt;
  final String? deletedByName;
  final bool deletedByYou;
  final String name;
  final String publicId;
  final double restorableUntil;

  factory PagesListTrashedResultItem.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return PagesListTrashedResultItem(
      deletedAt: _decodeNumber(
        object.value['deletedAt'] ?? _missing(path, 'deletedAt'),
        '$path.deletedAt',
      ),
      deletedByName:
          (object.value['deletedByName'] ?? _missing(path, 'deletedByName'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['deletedByName'] ?? _missing(path, 'deletedByName'),
              '$path.deletedByName',
            ),
      deletedByYou: _decodeBoolean(
        object.value['deletedByYou'] ?? _missing(path, 'deletedByYou'),
        '$path.deletedByYou',
      ),
      name: _decodeString(
        object.value['name'] ?? _missing(path, 'name'),
        '$path.name',
      ),
      publicId: _decodeString(
        object.value['publicId'] ?? _missing(path, 'publicId'),
        '$path.publicId',
      ),
      restorableUntil: _decodeNumber(
        object.value['restorableUntil'] ?? _missing(path, 'restorableUntil'),
        '$path.restorableUntil',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'deletedAt': _encodeNumber(deletedAt, '$path.deletedAt'),
      'deletedByName': deletedByName == null
          ? const ConvexNull()
          : ConvexString(deletedByName!),
      'deletedByYou': ConvexBoolean(deletedByYou),
      'name': ConvexString(name),
      'publicId': ConvexString(publicId),
      'restorableUntil': _encodeNumber(
        restorableUntil,
        '$path.restorableUntil',
      ),
    });
  }
}

final class PresenceIssueRoomPassResult {
  const PresenceIssueRoomPassResult({
    required this.expiresAt,
    required this.pass,
    required this.url,
  });
  final double expiresAt;
  final String pass;
  final String url;

  factory PresenceIssueRoomPassResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return PresenceIssueRoomPassResult(
      expiresAt: _decodeNumber(
        object.value['expiresAt'] ?? _missing(path, 'expiresAt'),
        '$path.expiresAt',
      ),
      pass: _decodeString(
        object.value['pass'] ?? _missing(path, 'pass'),
        '$path.pass',
      ),
      url: _decodeString(
        object.value['url'] ?? _missing(path, 'url'),
        '$path.url',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'expiresAt': _encodeNumber(expiresAt, '$path.expiresAt'),
      'pass': ConvexString(pass),
      'url': ConvexString(url),
    });
  }
}

final class SharesListFolderAccessResultItem {
  const SharesListFolderAccessResultItem({
    required this.name,
    required this.publicId,
  });
  final String name;
  final String publicId;

  factory SharesListFolderAccessResultItem.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return SharesListFolderAccessResultItem(
      name: _decodeString(
        object.value['name'] ?? _missing(path, 'name'),
        '$path.name',
      ),
      publicId: _decodeString(
        object.value['publicId'] ?? _missing(path, 'publicId'),
        '$path.publicId',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'name': ConvexString(name),
      'publicId': ConvexString(publicId),
    });
  }
}

final class SharesListLinkJoinsResultItem {
  const SharesListLinkJoinsResultItem({
    required this.joined,
    required this.more,
    required this.names,
    required this.token,
  });
  final double joined;
  final bool more;
  final List<String> names;
  final String token;

  factory SharesListLinkJoinsResultItem.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return SharesListLinkJoinsResultItem(
      joined: _decodeNumber(
        object.value['joined'] ?? _missing(path, 'joined'),
        '$path.joined',
      ),
      more: _decodeBoolean(
        object.value['more'] ?? _missing(path, 'more'),
        '$path.more',
      ),
      names:
          _decodeArray(
                object.value['names'] ?? _missing(path, 'names'),
                '$path.names',
              ).value.indexed
              .map(
                (entry) => _decodeString(
                  entry.$2,
                  _indexPath('$path.names', entry.$1),
                ),
              )
              .toList(growable: false),
      token: _decodeString(
        object.value['token'] ?? _missing(path, 'token'),
        '$path.token',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'joined': _encodeNumber(joined, '$path.joined'),
      'more': ConvexBoolean(more),
      'names': ConvexArray(
        names.indexed
            .map((entry) => ConvexString(entry.$2))
            .toList(growable: false),
      ),
      'token': ConvexString(token),
    });
  }
}

final class SharesListMembersResult {
  const SharesListMembersResult({
    required this.members,
    required this.nextCursor,
  });
  final List<SharesListMembersResultMembersItem> members;
  final String? nextCursor;

  factory SharesListMembersResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return SharesListMembersResult(
      members:
          _decodeArray(
                object.value['members'] ?? _missing(path, 'members'),
                '$path.members',
              ).value.indexed
              .map(
                (entry) => SharesListMembersResultMembersItem.decode(
                  entry.$2,
                  _indexPath('$path.members', entry.$1),
                ),
              )
              .toList(growable: false),
      nextCursor:
          (object.value['nextCursor'] ?? _missing(path, 'nextCursor'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['nextCursor'] ?? _missing(path, 'nextCursor'),
              '$path.nextCursor',
            ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'members': ConvexArray(
        members.indexed
            .map(
              (entry) => entry.$2.encode(_indexPath('$path.members', entry.$1)),
            )
            .toList(growable: false),
      ),
      'nextCursor': nextCursor == null
          ? const ConvexNull()
          : ConvexString(nextCursor!),
    });
  }
}

final class SharesListMembersResultMembersItem {
  const SharesListMembersResultMembersItem({
    required this.avatarUrl,
    required this.displayName,
    required this.joinedAt,
    required this.memberId,
    required this.role,
    required this.shareLinkToken,
  });
  final String? avatarUrl;
  final String? displayName;
  final double joinedAt;
  final String memberId;
  final InvitesCreateArgsRole role;
  final String? shareLinkToken;

  factory SharesListMembersResultMembersItem.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return SharesListMembersResultMembersItem(
      avatarUrl:
          (object.value['avatarUrl'] ?? _missing(path, 'avatarUrl'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['avatarUrl'] ?? _missing(path, 'avatarUrl'),
              '$path.avatarUrl',
            ),
      displayName:
          (object.value['displayName'] ?? _missing(path, 'displayName'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['displayName'] ?? _missing(path, 'displayName'),
              '$path.displayName',
            ),
      joinedAt: _decodeNumber(
        object.value['joinedAt'] ?? _missing(path, 'joinedAt'),
        '$path.joinedAt',
      ),
      memberId: _decodeString(
        object.value['memberId'] ?? _missing(path, 'memberId'),
        '$path.memberId',
      ),
      role: InvitesCreateArgsRole.fromWireName(
        _decodeString(
          object.value['role'] ?? _missing(path, 'role'),
          '$path.role',
        ),
        '$path.role',
      ),
      shareLinkToken:
          (object.value['shareLinkToken'] ?? _missing(path, 'shareLinkToken'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['shareLinkToken'] ??
                  _missing(path, 'shareLinkToken'),
              '$path.shareLinkToken',
            ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'avatarUrl': avatarUrl == null
          ? const ConvexNull()
          : ConvexString(avatarUrl!),
      'displayName': displayName == null
          ? const ConvexNull()
          : ConvexString(displayName!),
      'joinedAt': _encodeNumber(joinedAt, '$path.joinedAt'),
      'memberId': ConvexString(memberId),
      'role': ConvexString(role.wireName),
      'shareLinkToken': shareLinkToken == null
          ? const ConvexNull()
          : ConvexString(shareLinkToken!),
    });
  }
}

final class SharesListResultItem {
  const SharesListResultItem({
    required this.createdAt,
    required this.revokedAt,
    required this.role,
    required this.token,
  });
  final double createdAt;
  final double? revokedAt;
  final InvitesCreateArgsRole role;
  final String token;

  factory SharesListResultItem.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return SharesListResultItem(
      createdAt: _decodeNumber(
        object.value['createdAt'] ?? _missing(path, 'createdAt'),
        '$path.createdAt',
      ),
      revokedAt:
          (object.value['revokedAt'] ?? _missing(path, 'revokedAt'))
              is ConvexNull
          ? null
          : _decodeNumber(
              object.value['revokedAt'] ?? _missing(path, 'revokedAt'),
              '$path.revokedAt',
            ),
      role: InvitesCreateArgsRole.fromWireName(
        _decodeString(
          object.value['role'] ?? _missing(path, 'role'),
          '$path.role',
        ),
        '$path.role',
      ),
      token: _decodeString(
        object.value['token'] ?? _missing(path, 'token'),
        '$path.token',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'createdAt': _encodeNumber(createdAt, '$path.createdAt'),
      'revokedAt': revokedAt == null
          ? const ConvexNull()
          : _encodeNumber(revokedAt!, '$path.revokedAt'),
      'role': ConvexString(role.wireName),
      'token': ConvexString(token),
    });
  }
}

final class SharesPreviewResultFolder extends SharesPreviewResult {
  const SharesPreviewResultFolder({
    required this.linkRole,
    required this.myRole,
    required this.name,
    required this.publicId,
  });
  final InvitesCreateArgsRole linkRole;
  final FoldersListTreeResultItemRole? myRole;
  final String name;
  final String publicId;

  factory SharesPreviewResultFolder.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return SharesPreviewResultFolder(
      linkRole: InvitesCreateArgsRole.fromWireName(
        _decodeString(
          object.value['linkRole'] ?? _missing(path, 'linkRole'),
          '$path.linkRole',
        ),
        '$path.linkRole',
      ),
      myRole: (object.value['myRole'] ?? _missing(path, 'myRole')) is ConvexNull
          ? null
          : FoldersListTreeResultItemRole.fromWireName(
              _decodeString(
                object.value['myRole'] ?? _missing(path, 'myRole'),
                '$path.myRole',
              ),
              '$path.myRole',
            ),
      name: _decodeString(
        object.value['name'] ?? _missing(path, 'name'),
        '$path.name',
      ),
      publicId: _decodeString(
        object.value['publicId'] ?? _missing(path, 'publicId'),
        '$path.publicId',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'targetType': ConvexString('folder'),
      'linkRole': ConvexString(linkRole.wireName),
      'myRole': myRole == null
          ? const ConvexNull()
          : ConvexString(myRole!.wireName),
      'name': ConvexString(name),
      'publicId': ConvexString(publicId),
    });
  }
}

final class SharesPreviewResultStrategy extends SharesPreviewResult {
  const SharesPreviewResultStrategy({
    required this.linkRole,
    required this.myRole,
    required this.name,
    required this.publicId,
  });
  final InvitesCreateArgsRole linkRole;
  final FoldersListTreeResultItemRole? myRole;
  final String name;
  final String publicId;

  factory SharesPreviewResultStrategy.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return SharesPreviewResultStrategy(
      linkRole: InvitesCreateArgsRole.fromWireName(
        _decodeString(
          object.value['linkRole'] ?? _missing(path, 'linkRole'),
          '$path.linkRole',
        ),
        '$path.linkRole',
      ),
      myRole: (object.value['myRole'] ?? _missing(path, 'myRole')) is ConvexNull
          ? null
          : FoldersListTreeResultItemRole.fromWireName(
              _decodeString(
                object.value['myRole'] ?? _missing(path, 'myRole'),
                '$path.myRole',
              ),
              '$path.myRole',
            ),
      name: _decodeString(
        object.value['name'] ?? _missing(path, 'name'),
        '$path.name',
      ),
      publicId: _decodeString(
        object.value['publicId'] ?? _missing(path, 'publicId'),
        '$path.publicId',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'targetType': ConvexString('strategy'),
      'linkRole': ConvexString(linkRole.wireName),
      'myRole': myRole == null
          ? const ConvexNull()
          : ConvexString(myRole!.wireName),
      'name': ConvexString(name),
      'publicId': ConvexString(publicId),
    });
  }
}

final class SharesRedeemResultFolder extends SharesRedeemResult {
  const SharesRedeemResultFolder({
    required this.folderPublicId,
    required this.ok,
    required this.role,
    this.alreadyHadAccess = const ConvexOptional.absent(),
  });
  final ConvexOptional<bool> alreadyHadAccess;
  final String folderPublicId;
  final bool ok;
  final FoldersListTreeResultItemRole role;

  factory SharesRedeemResultFolder.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return SharesRedeemResultFolder(
      alreadyHadAccess: object.value.containsKey('alreadyHadAccess')
          ? ConvexOptional.present(
              _decodeBoolean(
                object.value['alreadyHadAccess']!,
                '$path.alreadyHadAccess',
              ),
            )
          : const ConvexOptional.absent(),
      folderPublicId: _decodeString(
        object.value['folderPublicId'] ?? _missing(path, 'folderPublicId'),
        '$path.folderPublicId',
      ),
      ok: _expectLiteral(
        _decodeBoolean(object.value['ok'] ?? _missing(path, 'ok'), '$path.ok'),
        true,
        '$path.ok',
      ),
      role: FoldersListTreeResultItemRole.fromWireName(
        _decodeString(
          object.value['role'] ?? _missing(path, 'role'),
          '$path.role',
        ),
        '$path.role',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'targetType': ConvexString('folder'),
      if (alreadyHadAccess.isPresent)
        'alreadyHadAccess': ConvexBoolean(alreadyHadAccess.value),
      'folderPublicId': ConvexString(folderPublicId),
      'ok': ConvexBoolean(_expectLiteral(ok, true, '$path.ok')),
      'role': ConvexString(role.wireName),
    });
  }
}

final class SharesRedeemResultStrategy extends SharesRedeemResult {
  const SharesRedeemResultStrategy({
    required this.folderPublicId,
    required this.ok,
    required this.role,
    required this.strategyPublicId,
    this.alreadyHadAccess = const ConvexOptional.absent(),
  });
  final ConvexOptional<bool> alreadyHadAccess;
  final String? folderPublicId;
  final bool ok;
  final FoldersListTreeResultItemRole role;
  final String strategyPublicId;

  factory SharesRedeemResultStrategy.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return SharesRedeemResultStrategy(
      alreadyHadAccess: object.value.containsKey('alreadyHadAccess')
          ? ConvexOptional.present(
              _decodeBoolean(
                object.value['alreadyHadAccess']!,
                '$path.alreadyHadAccess',
              ),
            )
          : const ConvexOptional.absent(),
      folderPublicId:
          (object.value['folderPublicId'] ?? _missing(path, 'folderPublicId'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['folderPublicId'] ??
                  _missing(path, 'folderPublicId'),
              '$path.folderPublicId',
            ),
      ok: _expectLiteral(
        _decodeBoolean(object.value['ok'] ?? _missing(path, 'ok'), '$path.ok'),
        true,
        '$path.ok',
      ),
      role: FoldersListTreeResultItemRole.fromWireName(
        _decodeString(
          object.value['role'] ?? _missing(path, 'role'),
          '$path.role',
        ),
        '$path.role',
      ),
      strategyPublicId: _decodeString(
        object.value['strategyPublicId'] ?? _missing(path, 'strategyPublicId'),
        '$path.strategyPublicId',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'targetType': ConvexString('strategy'),
      if (alreadyHadAccess.isPresent)
        'alreadyHadAccess': ConvexBoolean(alreadyHadAccess.value),
      'folderPublicId': folderPublicId == null
          ? const ConvexNull()
          : ConvexString(folderPublicId!),
      'ok': ConvexBoolean(_expectLiteral(ok, true, '$path.ok')),
      'role': ConvexString(role.wireName),
      'strategyPublicId': ConvexString(strategyPublicId),
    });
  }
}

final class SharesResolveResultFolder extends SharesResolveResult {
  const SharesResolveResultFolder({required this.role});
  final InvitesCreateArgsRole role;

  factory SharesResolveResultFolder.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return SharesResolveResultFolder(
      role: InvitesCreateArgsRole.fromWireName(
        _decodeString(
          object.value['role'] ?? _missing(path, 'role'),
          '$path.role',
        ),
        '$path.role',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'targetType': ConvexString('folder'),
      'role': ConvexString(role.wireName),
    });
  }
}

final class SharesResolveResultStrategy extends SharesResolveResult {
  const SharesResolveResultStrategy({
    required this.role,
    required this.strategyPublicId,
  });
  final InvitesCreateArgsRole role;
  final String strategyPublicId;

  factory SharesResolveResultStrategy.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return SharesResolveResultStrategy(
      role: InvitesCreateArgsRole.fromWireName(
        _decodeString(
          object.value['role'] ?? _missing(path, 'role'),
          '$path.role',
        ),
        '$path.role',
      ),
      strategyPublicId: _decodeString(
        object.value['strategyPublicId'] ?? _missing(path, 'strategyPublicId'),
        '$path.strategyPublicId',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'targetType': ConvexString('strategy'),
      'role': ConvexString(role.wireName),
      'strategyPublicId': ConvexString(strategyPublicId),
    });
  }
}

final class StrategiesAbandonMoveResult {
  const StrategiesAbandonMoveResult({required this.ok, required this.outcome});
  final bool ok;
  final StrategiesAbandonMoveResultOutcome outcome;

  factory StrategiesAbandonMoveResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return StrategiesAbandonMoveResult(
      ok: _expectLiteral(
        _decodeBoolean(object.value['ok'] ?? _missing(path, 'ok'), '$path.ok'),
        true,
        '$path.ok',
      ),
      outcome: StrategiesAbandonMoveResultOutcome.fromWireName(
        _decodeString(
          object.value['outcome'] ?? _missing(path, 'outcome'),
          '$path.outcome',
        ),
        '$path.outcome',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'ok': ConvexBoolean(_expectLiteral(ok, true, '$path.ok')),
      'outcome': ConvexString(outcome.wireName),
    });
  }
}

final class StrategiesGetHeaderResult {
  const StrategiesGetHeaderResult({
    required this.createdAt,
    required this.mapData,
    required this.name,
    required this.publicId,
    required this.revision,
    required this.role,
    required this.themeOverridePalette,
    required this.themeProfileId,
    required this.updatedAt,
  });
  final double createdAt;
  final String mapData;
  final String name;
  final String publicId;
  final double revision;
  final FoldersListTreeResultItemRole role;
  final OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette?
  themeOverridePalette;
  final String? themeProfileId;
  final double updatedAt;

  factory StrategiesGetHeaderResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return StrategiesGetHeaderResult(
      createdAt: _decodeNumber(
        object.value['createdAt'] ?? _missing(path, 'createdAt'),
        '$path.createdAt',
      ),
      mapData: _decodeString(
        object.value['mapData'] ?? _missing(path, 'mapData'),
        '$path.mapData',
      ),
      name: _decodeString(
        object.value['name'] ?? _missing(path, 'name'),
        '$path.name',
      ),
      publicId: _decodeString(
        object.value['publicId'] ?? _missing(path, 'publicId'),
        '$path.publicId',
      ),
      revision: _decodeNumber(
        object.value['revision'] ?? _missing(path, 'revision'),
        '$path.revision',
      ),
      role: FoldersListTreeResultItemRole.fromWireName(
        _decodeString(
          object.value['role'] ?? _missing(path, 'role'),
          '$path.role',
        ),
        '$path.role',
      ),
      themeOverridePalette:
          (object.value['themeOverridePalette'] ??
                  _missing(path, 'themeOverridePalette'))
              is ConvexNull
          ? null
          : OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette.decode(
              object.value['themeOverridePalette'] ??
                  _missing(path, 'themeOverridePalette'),
              '$path.themeOverridePalette',
            ),
      themeProfileId:
          (object.value['themeProfileId'] ?? _missing(path, 'themeProfileId'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['themeProfileId'] ??
                  _missing(path, 'themeProfileId'),
              '$path.themeProfileId',
            ),
      updatedAt: _decodeNumber(
        object.value['updatedAt'] ?? _missing(path, 'updatedAt'),
        '$path.updatedAt',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'createdAt': _encodeNumber(createdAt, '$path.createdAt'),
      'mapData': ConvexString(mapData),
      'name': ConvexString(name),
      'publicId': ConvexString(publicId),
      'revision': _encodeNumber(revision, '$path.revision'),
      'role': ConvexString(role.wireName),
      'themeOverridePalette': themeOverridePalette == null
          ? const ConvexNull()
          : themeOverridePalette!.encode('$path.themeOverridePalette'),
      'themeProfileId': themeProfileId == null
          ? const ConvexNull()
          : ConvexString(themeProfileId!),
      'updatedAt': _encodeNumber(updatedAt, '$path.updatedAt'),
    });
  }
}

final class StrategiesListForFolderResultItem {
  const StrategiesListForFolderResultItem({
    required this.attackLabel,
    required this.createdAt,
    required this.folderPublicId,
    required this.mapData,
    required this.name,
    required this.publicId,
    required this.revision,
    required this.role,
    required this.themeOverridePalette,
    required this.themeProfileId,
    required this.updatedAt,
    this.agentTypes = const ConvexOptional.absent(),
  });
  final ConvexOptional<List<String>> agentTypes;
  final StrategiesListForFolderResultItemAttackLabel attackLabel;
  final double createdAt;
  final String? folderPublicId;
  final String mapData;
  final String name;
  final String publicId;
  final double revision;
  final FoldersListTreeResultItemRole role;
  final OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette?
  themeOverridePalette;
  final String? themeProfileId;
  final double updatedAt;

  factory StrategiesListForFolderResultItem.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return StrategiesListForFolderResultItem(
      agentTypes: object.value.containsKey('agentTypes')
          ? ConvexOptional.present(
              _decodeArray(object.value['agentTypes']!, '$path.agentTypes')
                  .value
                  .indexed
                  .map(
                    (entry) => _decodeString(
                      entry.$2,
                      _indexPath('$path.agentTypes', entry.$1),
                    ),
                  )
                  .toList(growable: false),
            )
          : const ConvexOptional.absent(),
      attackLabel: StrategiesListForFolderResultItemAttackLabel.fromWireName(
        _decodeString(
          object.value['attackLabel'] ?? _missing(path, 'attackLabel'),
          '$path.attackLabel',
        ),
        '$path.attackLabel',
      ),
      createdAt: _decodeNumber(
        object.value['createdAt'] ?? _missing(path, 'createdAt'),
        '$path.createdAt',
      ),
      folderPublicId:
          (object.value['folderPublicId'] ?? _missing(path, 'folderPublicId'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['folderPublicId'] ??
                  _missing(path, 'folderPublicId'),
              '$path.folderPublicId',
            ),
      mapData: _decodeString(
        object.value['mapData'] ?? _missing(path, 'mapData'),
        '$path.mapData',
      ),
      name: _decodeString(
        object.value['name'] ?? _missing(path, 'name'),
        '$path.name',
      ),
      publicId: _decodeString(
        object.value['publicId'] ?? _missing(path, 'publicId'),
        '$path.publicId',
      ),
      revision: _decodeNumber(
        object.value['revision'] ?? _missing(path, 'revision'),
        '$path.revision',
      ),
      role: FoldersListTreeResultItemRole.fromWireName(
        _decodeString(
          object.value['role'] ?? _missing(path, 'role'),
          '$path.role',
        ),
        '$path.role',
      ),
      themeOverridePalette:
          (object.value['themeOverridePalette'] ??
                  _missing(path, 'themeOverridePalette'))
              is ConvexNull
          ? null
          : OpsApplyBatchArgsOpsItemStrategyPatchPayloadThemeOverridePalette.decode(
              object.value['themeOverridePalette'] ??
                  _missing(path, 'themeOverridePalette'),
              '$path.themeOverridePalette',
            ),
      themeProfileId:
          (object.value['themeProfileId'] ?? _missing(path, 'themeProfileId'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['themeProfileId'] ??
                  _missing(path, 'themeProfileId'),
              '$path.themeProfileId',
            ),
      updatedAt: _decodeNumber(
        object.value['updatedAt'] ?? _missing(path, 'updatedAt'),
        '$path.updatedAt',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      if (agentTypes.isPresent)
        'agentTypes': ConvexArray(
          agentTypes.value.indexed
              .map((entry) => ConvexString(entry.$2))
              .toList(growable: false),
        ),
      'attackLabel': ConvexString(attackLabel.wireName),
      'createdAt': _encodeNumber(createdAt, '$path.createdAt'),
      'folderPublicId': folderPublicId == null
          ? const ConvexNull()
          : ConvexString(folderPublicId!),
      'mapData': ConvexString(mapData),
      'name': ConvexString(name),
      'publicId': ConvexString(publicId),
      'revision': _encodeNumber(revision, '$path.revision'),
      'role': ConvexString(role.wireName),
      'themeOverridePalette': themeOverridePalette == null
          ? const ConvexNull()
          : themeOverridePalette!.encode('$path.themeOverridePalette'),
      'themeProfileId': themeProfileId == null
          ? const ConvexNull()
          : ConvexString(themeProfileId!),
      'updatedAt': _encodeNumber(updatedAt, '$path.updatedAt'),
    });
  }
}

final class StrategiesListInventoryResult {
  const StrategiesListInventoryResult({
    required this.folders,
    required this.strategies,
  });
  final List<StrategiesListInventoryResultFoldersItem> folders;
  final List<StrategiesListInventoryResultStrategiesItem> strategies;

  factory StrategiesListInventoryResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return StrategiesListInventoryResult(
      folders:
          _decodeArray(
                object.value['folders'] ?? _missing(path, 'folders'),
                '$path.folders',
              ).value.indexed
              .map(
                (entry) => StrategiesListInventoryResultFoldersItem.decode(
                  entry.$2,
                  _indexPath('$path.folders', entry.$1),
                ),
              )
              .toList(growable: false),
      strategies:
          _decodeArray(
                object.value['strategies'] ?? _missing(path, 'strategies'),
                '$path.strategies',
              ).value.indexed
              .map(
                (entry) => StrategiesListInventoryResultStrategiesItem.decode(
                  entry.$2,
                  _indexPath('$path.strategies', entry.$1),
                ),
              )
              .toList(growable: false),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'folders': ConvexArray(
        folders.indexed
            .map(
              (entry) => entry.$2.encode(_indexPath('$path.folders', entry.$1)),
            )
            .toList(growable: false),
      ),
      'strategies': ConvexArray(
        strategies.indexed
            .map(
              (entry) =>
                  entry.$2.encode(_indexPath('$path.strategies', entry.$1)),
            )
            .toList(growable: false),
      ),
    });
  }
}

final class StrategiesListInventoryResultFoldersItem {
  const StrategiesListInventoryResultFoldersItem({
    required this.parentFolderPublicId,
    required this.publicId,
  });
  final String? parentFolderPublicId;
  final String publicId;

  factory StrategiesListInventoryResultFoldersItem.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return StrategiesListInventoryResultFoldersItem(
      parentFolderPublicId:
          (object.value['parentFolderPublicId'] ??
                  _missing(path, 'parentFolderPublicId'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['parentFolderPublicId'] ??
                  _missing(path, 'parentFolderPublicId'),
              '$path.parentFolderPublicId',
            ),
      publicId: _decodeString(
        object.value['publicId'] ?? _missing(path, 'publicId'),
        '$path.publicId',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'parentFolderPublicId': parentFolderPublicId == null
          ? const ConvexNull()
          : ConvexString(parentFolderPublicId!),
      'publicId': ConvexString(publicId),
    });
  }
}

final class StrategiesListInventoryResultStrategiesItem {
  const StrategiesListInventoryResultStrategiesItem({
    required this.folderPublicId,
    required this.publicId,
  });
  final String? folderPublicId;
  final String publicId;

  factory StrategiesListInventoryResultStrategiesItem.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return StrategiesListInventoryResultStrategiesItem(
      folderPublicId:
          (object.value['folderPublicId'] ?? _missing(path, 'folderPublicId'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['folderPublicId'] ??
                  _missing(path, 'folderPublicId'),
              '$path.folderPublicId',
            ),
      publicId: _decodeString(
        object.value['publicId'] ?? _missing(path, 'publicId'),
        '$path.publicId',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'folderPublicId': folderPublicId == null
          ? const ConvexNull()
          : ConvexString(folderPublicId!),
      'publicId': ConvexString(publicId),
    });
  }
}

final class StrategiesListTrashedResultItem {
  const StrategiesListTrashedResultItem({
    required this.deletedAt,
    required this.deletedBy,
    required this.folderName,
    required this.folderPublicId,
    required this.mapData,
    required this.name,
    required this.publicId,
    required this.restorableUntil,
  });
  final double deletedAt;
  final ConvexValue deletedBy;
  final String? folderName;
  final String? folderPublicId;
  final String mapData;
  final String name;
  final String publicId;
  final double restorableUntil;

  factory StrategiesListTrashedResultItem.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return StrategiesListTrashedResultItem(
      deletedAt: _decodeNumber(
        object.value['deletedAt'] ?? _missing(path, 'deletedAt'),
        '$path.deletedAt',
      ),
      deletedBy: _decodeRaw(
        object.value['deletedBy'] ?? _missing(path, 'deletedBy'),
        '$path.deletedBy',
        _validateStrategiesListTrashedResultItemDeletedBy,
      ),
      folderName:
          (object.value['folderName'] ?? _missing(path, 'folderName'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['folderName'] ?? _missing(path, 'folderName'),
              '$path.folderName',
            ),
      folderPublicId:
          (object.value['folderPublicId'] ?? _missing(path, 'folderPublicId'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['folderPublicId'] ??
                  _missing(path, 'folderPublicId'),
              '$path.folderPublicId',
            ),
      mapData: _decodeString(
        object.value['mapData'] ?? _missing(path, 'mapData'),
        '$path.mapData',
      ),
      name: _decodeString(
        object.value['name'] ?? _missing(path, 'name'),
        '$path.name',
      ),
      publicId: _decodeString(
        object.value['publicId'] ?? _missing(path, 'publicId'),
        '$path.publicId',
      ),
      restorableUntil: _decodeNumber(
        object.value['restorableUntil'] ?? _missing(path, 'restorableUntil'),
        '$path.restorableUntil',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'deletedAt': _encodeNumber(deletedAt, '$path.deletedAt'),
      'deletedBy': _decodeRaw(
        deletedBy,
        '$path.deletedBy',
        _validateStrategiesListTrashedResultItemDeletedBy,
      ),
      'folderName': folderName == null
          ? const ConvexNull()
          : ConvexString(folderName!),
      'folderPublicId': folderPublicId == null
          ? const ConvexNull()
          : ConvexString(folderPublicId!),
      'mapData': ConvexString(mapData),
      'name': ConvexString(name),
      'publicId': ConvexString(publicId),
      'restorableUntil': _encodeNumber(
        restorableUntil,
        '$path.restorableUntil',
      ),
    });
  }
}

final class StrategyGetFullSnapshotResult {
  const StrategyGetFullSnapshotResult({
    required this.assets,
    required this.elements,
    required this.header,
    required this.lineups,
    required this.pages,
    this.contentVersion = const ConvexOptional.absent(),
  });
  final List<ImagesListForStrategyResultItem> assets;
  final ConvexOptional<double> contentVersion;
  final List<ElementsListForPageResultItem> elements;
  final StrategiesGetHeaderResult header;
  final List<LineupsListForPageResultItem> lineups;
  final List<StrategyGetFullSnapshotResultPagesItem> pages;

  factory StrategyGetFullSnapshotResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return StrategyGetFullSnapshotResult(
      assets:
          _decodeArray(
                object.value['assets'] ?? _missing(path, 'assets'),
                '$path.assets',
              ).value.indexed
              .map(
                (entry) => ImagesListForStrategyResultItem.decode(
                  entry.$2,
                  _indexPath('$path.assets', entry.$1),
                ),
              )
              .toList(growable: false),
      contentVersion: object.value.containsKey('contentVersion')
          ? ConvexOptional.present(
              _decodeNumber(
                object.value['contentVersion']!,
                '$path.contentVersion',
              ),
            )
          : const ConvexOptional.absent(),
      elements:
          _decodeArray(
                object.value['elements'] ?? _missing(path, 'elements'),
                '$path.elements',
              ).value.indexed
              .map(
                (entry) => ElementsListForPageResultItem.decode(
                  entry.$2,
                  _indexPath('$path.elements', entry.$1),
                ),
              )
              .toList(growable: false),
      header: StrategiesGetHeaderResult.decode(
        object.value['header'] ?? _missing(path, 'header'),
        '$path.header',
      ),
      lineups:
          _decodeArray(
                object.value['lineups'] ?? _missing(path, 'lineups'),
                '$path.lineups',
              ).value.indexed
              .map(
                (entry) => LineupsListForPageResultItem.decode(
                  entry.$2,
                  _indexPath('$path.lineups', entry.$1),
                ),
              )
              .toList(growable: false),
      pages:
          _decodeArray(
                object.value['pages'] ?? _missing(path, 'pages'),
                '$path.pages',
              ).value.indexed
              .map(
                (entry) => StrategyGetFullSnapshotResultPagesItem.decode(
                  entry.$2,
                  _indexPath('$path.pages', entry.$1),
                ),
              )
              .toList(growable: false),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'assets': ConvexArray(
        assets.indexed
            .map(
              (entry) => entry.$2.encode(_indexPath('$path.assets', entry.$1)),
            )
            .toList(growable: false),
      ),
      if (contentVersion.isPresent)
        'contentVersion': _encodeNumber(
          contentVersion.value,
          '$path.contentVersion',
        ),
      'elements': ConvexArray(
        elements.indexed
            .map(
              (entry) =>
                  entry.$2.encode(_indexPath('$path.elements', entry.$1)),
            )
            .toList(growable: false),
      ),
      'header': header.encode('$path.header'),
      'lineups': ConvexArray(
        lineups.indexed
            .map(
              (entry) => entry.$2.encode(_indexPath('$path.lineups', entry.$1)),
            )
            .toList(growable: false),
      ),
      'pages': ConvexArray(
        pages.indexed
            .map(
              (entry) => entry.$2.encode(_indexPath('$path.pages', entry.$1)),
            )
            .toList(growable: false),
      ),
    });
  }
}

final class StrategyGetFullSnapshotResultPagesItem {
  const StrategyGetFullSnapshotResultPagesItem({
    required this.contentCreatedAt,
    required this.contentRevision,
    required this.contentUpdatedAt,
    required this.createdAt,
    required this.isAttack,
    required this.name,
    required this.publicId,
    required this.revision,
    required this.settings,
    required this.sortIndex,
    required this.strategyPublicId,
    required this.updatedAt,
    this.isAutoNamed = const ConvexOptional.absent(),
  });
  final double contentCreatedAt;
  final double contentRevision;
  final double contentUpdatedAt;
  final double createdAt;
  final bool isAttack;
  final ConvexOptional<bool> isAutoNamed;
  final String name;
  final String publicId;
  final double revision;
  final OpsApplyBatchArgsOpsItemPageAddPayloadSettings? settings;
  final double sortIndex;
  final String strategyPublicId;
  final double updatedAt;

  factory StrategyGetFullSnapshotResultPagesItem.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return StrategyGetFullSnapshotResultPagesItem(
      contentCreatedAt: _decodeNumber(
        object.value['contentCreatedAt'] ?? _missing(path, 'contentCreatedAt'),
        '$path.contentCreatedAt',
      ),
      contentRevision: _decodeNumber(
        object.value['contentRevision'] ?? _missing(path, 'contentRevision'),
        '$path.contentRevision',
      ),
      contentUpdatedAt: _decodeNumber(
        object.value['contentUpdatedAt'] ?? _missing(path, 'contentUpdatedAt'),
        '$path.contentUpdatedAt',
      ),
      createdAt: _decodeNumber(
        object.value['createdAt'] ?? _missing(path, 'createdAt'),
        '$path.createdAt',
      ),
      isAttack: _decodeBoolean(
        object.value['isAttack'] ?? _missing(path, 'isAttack'),
        '$path.isAttack',
      ),
      isAutoNamed: object.value.containsKey('isAutoNamed')
          ? ConvexOptional.present(
              _decodeBoolean(object.value['isAutoNamed']!, '$path.isAutoNamed'),
            )
          : const ConvexOptional.absent(),
      name: _decodeString(
        object.value['name'] ?? _missing(path, 'name'),
        '$path.name',
      ),
      publicId: _decodeString(
        object.value['publicId'] ?? _missing(path, 'publicId'),
        '$path.publicId',
      ),
      revision: _decodeNumber(
        object.value['revision'] ?? _missing(path, 'revision'),
        '$path.revision',
      ),
      settings:
          (object.value['settings'] ?? _missing(path, 'settings')) is ConvexNull
          ? null
          : OpsApplyBatchArgsOpsItemPageAddPayloadSettings.decode(
              object.value['settings'] ?? _missing(path, 'settings'),
              '$path.settings',
            ),
      sortIndex: _decodeNumber(
        object.value['sortIndex'] ?? _missing(path, 'sortIndex'),
        '$path.sortIndex',
      ),
      strategyPublicId: _decodeString(
        object.value['strategyPublicId'] ?? _missing(path, 'strategyPublicId'),
        '$path.strategyPublicId',
      ),
      updatedAt: _decodeNumber(
        object.value['updatedAt'] ?? _missing(path, 'updatedAt'),
        '$path.updatedAt',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'contentCreatedAt': _encodeNumber(
        contentCreatedAt,
        '$path.contentCreatedAt',
      ),
      'contentRevision': _encodeNumber(
        contentRevision,
        '$path.contentRevision',
      ),
      'contentUpdatedAt': _encodeNumber(
        contentUpdatedAt,
        '$path.contentUpdatedAt',
      ),
      'createdAt': _encodeNumber(createdAt, '$path.createdAt'),
      'isAttack': ConvexBoolean(isAttack),
      if (isAutoNamed.isPresent)
        'isAutoNamed': ConvexBoolean(isAutoNamed.value),
      'name': ConvexString(name),
      'publicId': ConvexString(publicId),
      'revision': _encodeNumber(revision, '$path.revision'),
      'settings': settings == null
          ? const ConvexNull()
          : settings!.encode('$path.settings'),
      'sortIndex': _encodeNumber(sortIndex, '$path.sortIndex'),
      'strategyPublicId': ConvexString(strategyPublicId),
      'updatedAt': _encodeNumber(updatedAt, '$path.updatedAt'),
    });
  }
}

final class StrategyGetPageListResult {
  const StrategyGetPageListResult({
    required this.header,
    required this.pages,
    this.trashedPages = const ConvexOptional.absent(),
  });
  final StrategiesGetHeaderResult header;
  final List<StrategyGetFullSnapshotResultPagesItem> pages;
  final ConvexOptional<List<StrategyGetPageListResultTrashedPagesItem>>
  trashedPages;

  factory StrategyGetPageListResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return StrategyGetPageListResult(
      header: StrategiesGetHeaderResult.decode(
        object.value['header'] ?? _missing(path, 'header'),
        '$path.header',
      ),
      pages:
          _decodeArray(
                object.value['pages'] ?? _missing(path, 'pages'),
                '$path.pages',
              ).value.indexed
              .map(
                (entry) => StrategyGetFullSnapshotResultPagesItem.decode(
                  entry.$2,
                  _indexPath('$path.pages', entry.$1),
                ),
              )
              .toList(growable: false),
      trashedPages: object.value.containsKey('trashedPages')
          ? ConvexOptional.present(
              _decodeArray(object.value['trashedPages']!, '$path.trashedPages')
                  .value
                  .indexed
                  .map(
                    (entry) => StrategyGetPageListResultTrashedPagesItem.decode(
                      entry.$2,
                      _indexPath('$path.trashedPages', entry.$1),
                    ),
                  )
                  .toList(growable: false),
            )
          : const ConvexOptional.absent(),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'header': header.encode('$path.header'),
      'pages': ConvexArray(
        pages.indexed
            .map(
              (entry) => entry.$2.encode(_indexPath('$path.pages', entry.$1)),
            )
            .toList(growable: false),
      ),
      if (trashedPages.isPresent)
        'trashedPages': ConvexArray(
          trashedPages.value.indexed
              .map(
                (entry) =>
                    entry.$2.encode(_indexPath('$path.trashedPages', entry.$1)),
              )
              .toList(growable: false),
        ),
    });
  }
}

final class StrategyGetPageListResultTrashedPagesItem {
  const StrategyGetPageListResultTrashedPagesItem({
    required this.createdAt,
    required this.deletedAt,
    required this.deletedBy,
    required this.isAttack,
    required this.name,
    required this.publicId,
    required this.restorableUntil,
    required this.revision,
    required this.sortIndex,
    required this.strategyPublicId,
    this.isAutoNamed = const ConvexOptional.absent(),
  });
  final double createdAt;
  final double deletedAt;
  final ConvexValue deletedBy;
  final bool isAttack;
  final ConvexOptional<bool> isAutoNamed;
  final String name;
  final String publicId;
  final double restorableUntil;
  final double revision;
  final double sortIndex;
  final String strategyPublicId;

  factory StrategyGetPageListResultTrashedPagesItem.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return StrategyGetPageListResultTrashedPagesItem(
      createdAt: _decodeNumber(
        object.value['createdAt'] ?? _missing(path, 'createdAt'),
        '$path.createdAt',
      ),
      deletedAt: _decodeNumber(
        object.value['deletedAt'] ?? _missing(path, 'deletedAt'),
        '$path.deletedAt',
      ),
      deletedBy: _decodeRaw(
        object.value['deletedBy'] ?? _missing(path, 'deletedBy'),
        '$path.deletedBy',
        _validateStrategiesListTrashedResultItemDeletedBy,
      ),
      isAttack: _decodeBoolean(
        object.value['isAttack'] ?? _missing(path, 'isAttack'),
        '$path.isAttack',
      ),
      isAutoNamed: object.value.containsKey('isAutoNamed')
          ? ConvexOptional.present(
              _decodeBoolean(object.value['isAutoNamed']!, '$path.isAutoNamed'),
            )
          : const ConvexOptional.absent(),
      name: _decodeString(
        object.value['name'] ?? _missing(path, 'name'),
        '$path.name',
      ),
      publicId: _decodeString(
        object.value['publicId'] ?? _missing(path, 'publicId'),
        '$path.publicId',
      ),
      restorableUntil: _decodeNumber(
        object.value['restorableUntil'] ?? _missing(path, 'restorableUntil'),
        '$path.restorableUntil',
      ),
      revision: _decodeNumber(
        object.value['revision'] ?? _missing(path, 'revision'),
        '$path.revision',
      ),
      sortIndex: _decodeNumber(
        object.value['sortIndex'] ?? _missing(path, 'sortIndex'),
        '$path.sortIndex',
      ),
      strategyPublicId: _decodeString(
        object.value['strategyPublicId'] ?? _missing(path, 'strategyPublicId'),
        '$path.strategyPublicId',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'createdAt': _encodeNumber(createdAt, '$path.createdAt'),
      'deletedAt': _encodeNumber(deletedAt, '$path.deletedAt'),
      'deletedBy': _decodeRaw(
        deletedBy,
        '$path.deletedBy',
        _validateStrategiesListTrashedResultItemDeletedBy,
      ),
      'isAttack': ConvexBoolean(isAttack),
      if (isAutoNamed.isPresent)
        'isAutoNamed': ConvexBoolean(isAutoNamed.value),
      'name': ConvexString(name),
      'publicId': ConvexString(publicId),
      'restorableUntil': _encodeNumber(
        restorableUntil,
        '$path.restorableUntil',
      ),
      'revision': _encodeNumber(revision, '$path.revision'),
      'sortIndex': _encodeNumber(sortIndex, '$path.sortIndex'),
      'strategyPublicId': ConvexString(strategyPublicId),
    });
  }
}

final class StrategyGetShellResult {
  const StrategyGetShellResult({required this.header, required this.pages});
  final StrategiesGetHeaderResult header;
  final List<PageGetFrameResultPage> pages;

  factory StrategyGetShellResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return StrategyGetShellResult(
      header: StrategiesGetHeaderResult.decode(
        object.value['header'] ?? _missing(path, 'header'),
        '$path.header',
      ),
      pages:
          _decodeArray(
                object.value['pages'] ?? _missing(path, 'pages'),
                '$path.pages',
              ).value.indexed
              .map(
                (entry) => PageGetFrameResultPage.decode(
                  entry.$2,
                  _indexPath('$path.pages', entry.$1),
                ),
              )
              .toList(growable: false),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'header': header.encode('$path.header'),
      'pages': ConvexArray(
        pages.indexed
            .map(
              (entry) => entry.$2.encode(_indexPath('$path.pages', entry.$1)),
            )
            .toList(growable: false),
      ),
    });
  }
}

final class StrategyListContentVersionsResultItemFound
    extends StrategyListContentVersionsResultItem {
  const StrategyListContentVersionsResultItemFound({
    required this.contentVersion,
    required this.header,
    required this.strategyPublicId,
  });
  final double contentVersion;
  final StrategiesGetHeaderResult header;
  final String strategyPublicId;

  factory StrategyListContentVersionsResultItemFound.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return StrategyListContentVersionsResultItemFound(
      contentVersion: _decodeNumber(
        object.value['contentVersion'] ?? _missing(path, 'contentVersion'),
        '$path.contentVersion',
      ),
      header: StrategiesGetHeaderResult.decode(
        object.value['header'] ?? _missing(path, 'header'),
        '$path.header',
      ),
      strategyPublicId: _decodeString(
        object.value['strategyPublicId'] ?? _missing(path, 'strategyPublicId'),
        '$path.strategyPublicId',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'status': ConvexString('found'),
      'contentVersion': _encodeNumber(contentVersion, '$path.contentVersion'),
      'header': header.encode('$path.header'),
      'strategyPublicId': ConvexString(strategyPublicId),
    });
  }
}

final class StrategyListContentVersionsResultItemGone
    extends StrategyListContentVersionsResultItem {
  const StrategyListContentVersionsResultItemGone({
    required this.strategyPublicId,
  });
  final String strategyPublicId;

  factory StrategyListContentVersionsResultItemGone.decode(
    ConvexValue value,
    String path,
  ) {
    final object = _decodeObject(value, path);
    return StrategyListContentVersionsResultItemGone(
      strategyPublicId: _decodeString(
        object.value['strategyPublicId'] ?? _missing(path, 'strategyPublicId'),
        '$path.strategyPublicId',
      ),
    );
  }

  @override
  ConvexObject encode(String path) {
    return ConvexObject({
      'status': ConvexString('gone'),
      'strategyPublicId': ConvexString(strategyPublicId),
    });
  }
}

final class UsersMeResult {
  const UsersMeResult({
    required this.avatarUrl,
    required this.createdAt,
    required this.displayName,
    required this.externalId,
    required this.id,
    required this.updatedAt,
  });
  final String? avatarUrl;
  final double createdAt;
  final String displayName;
  final String externalId;
  final String id;
  final double updatedAt;

  factory UsersMeResult.decode(ConvexValue value, String path) {
    final object = _decodeObject(value, path);
    return UsersMeResult(
      avatarUrl:
          (object.value['avatarUrl'] ?? _missing(path, 'avatarUrl'))
              is ConvexNull
          ? null
          : _decodeString(
              object.value['avatarUrl'] ?? _missing(path, 'avatarUrl'),
              '$path.avatarUrl',
            ),
      createdAt: _decodeNumber(
        object.value['createdAt'] ?? _missing(path, 'createdAt'),
        '$path.createdAt',
      ),
      displayName: _decodeString(
        object.value['displayName'] ?? _missing(path, 'displayName'),
        '$path.displayName',
      ),
      externalId: _decodeString(
        object.value['externalId'] ?? _missing(path, 'externalId'),
        '$path.externalId',
      ),
      id: _decodeString(object.value['id'] ?? _missing(path, 'id'), '$path.id'),
      updatedAt: _decodeNumber(
        object.value['updatedAt'] ?? _missing(path, 'updatedAt'),
        '$path.updatedAt',
      ),
    );
  }

  ConvexObject encode(String path) {
    return ConvexObject({
      'avatarUrl': avatarUrl == null
          ? const ConvexNull()
          : ConvexString(avatarUrl!),
      'createdAt': _encodeNumber(createdAt, '$path.createdAt'),
      'displayName': ConvexString(displayName),
      'externalId': ConvexString(externalId),
      'id': ConvexString(id),
      'updatedAt': _encodeNumber(updatedAt, '$path.updatedAt'),
    });
  }
}

CloudPayload _decodeElementsListForPageResultItemPayload(
  ConvexValue value,
  String path,
) {
  final object = _decodeObject(value, path);
  final tag = _decodeString(
    object.value['kind'] ?? _missing(path, 'kind'),
    '$path.kind',
  );
  return switch (tag) {
    'agent' => _decodePayload(
      () => const AgentConvexCodec().decode(value),
      path,
    ),
    'ability' => _decodePayload(
      () => const AbilityConvexCodec().decode(value),
      path,
    ),
    'drawing' => _decodePayload(
      () => const DrawingConvexCodec().decode(value),
      path,
    ),
    'text' => _decodePayload(() => const TextConvexCodec().decode(value), path),
    'image' => _decodePayload(
      () => const ImageConvexCodec().decode(value),
      path,
    ),
    'utility' => _decodePayload(
      () => const UtilityConvexCodec().decode(value),
      path,
    ),
    _ => throw ConvexDecodingException(
      '$path.kind',
      'unknown payload tag $tag',
    ),
  };
}

ConvexValue _encodeElementsListForPageResultItemPayload(
  CloudPayload value,
  String path,
) {
  final tag = value['kind'];
  return switch (tag) {
    'agent' => _encodePayload(
      () => const AgentConvexCodec().encode(value),
      path,
    ),
    'ability' => _encodePayload(
      () => const AbilityConvexCodec().encode(value),
      path,
    ),
    'drawing' => _encodePayload(
      () => const DrawingConvexCodec().encode(value),
      path,
    ),
    'text' => _encodePayload(() => const TextConvexCodec().encode(value), path),
    'image' => _encodePayload(
      () => const ImageConvexCodec().encode(value),
      path,
    ),
    'utility' => _encodePayload(
      () => const UtilityConvexCodec().encode(value),
      path,
    ),
    _ => throw ConvexEncodingException(
      '$path.kind',
      'unknown payload tag $tag',
    ),
  };
}

CloudPayload _decodeOpsApplyBatchArgsOpsItemElementAddPayload(
  ConvexValue value,
  String path,
) {
  final object = _decodeObject(value, path);
  final tag = _decodeString(
    object.value['kind'] ?? _missing(path, 'kind'),
    '$path.kind',
  );
  return switch (tag) {
    'agent' => _decodePayload(
      () => const AgentConvexCodec().decode(value),
      path,
    ),
    'ability' => _decodePayload(
      () => const AbilityConvexCodec().decode(value),
      path,
    ),
    'drawing' => _decodePayload(
      () => const DrawingConvexCodec().decode(value),
      path,
    ),
    'text' => _decodePayload(() => const TextConvexCodec().decode(value), path),
    'image' => _decodePayload(
      () => const ImageConvexCodec().decode(value),
      path,
    ),
    'utility' => _decodePayload(
      () => const UtilityConvexCodec().decode(value),
      path,
    ),
    _ => throw ConvexDecodingException(
      '$path.kind',
      'unknown payload tag $tag',
    ),
  };
}

ConvexValue _encodeOpsApplyBatchArgsOpsItemElementAddPayload(
  CloudPayload value,
  String path,
) {
  final tag = value['kind'];
  return switch (tag) {
    'agent' => _encodePayload(
      () => const AgentConvexCodec().encode(value),
      path,
    ),
    'ability' => _encodePayload(
      () => const AbilityConvexCodec().encode(value),
      path,
    ),
    'drawing' => _encodePayload(
      () => const DrawingConvexCodec().encode(value),
      path,
    ),
    'text' => _encodePayload(() => const TextConvexCodec().encode(value), path),
    'image' => _encodePayload(
      () => const ImageConvexCodec().encode(value),
      path,
    ),
    'utility' => _encodePayload(
      () => const UtilityConvexCodec().encode(value),
      path,
    ),
    _ => throw ConvexEncodingException(
      '$path.kind',
      'unknown payload tag $tag',
    ),
  };
}

CloudPayload _decodeOpsApplyBatchArgsOpsItemElementPatchPayload(
  ConvexValue value,
  String path,
) {
  final object = _decodeObject(value, path);
  final tag = _decodeString(
    object.value['kind'] ?? _missing(path, 'kind'),
    '$path.kind',
  );
  return switch (tag) {
    'agent' => _decodePayload(
      () => const AgentConvexCodec().decode(value),
      path,
    ),
    'ability' => _decodePayload(
      () => const AbilityConvexCodec().decode(value),
      path,
    ),
    'drawing' => _decodePayload(
      () => const DrawingConvexCodec().decode(value),
      path,
    ),
    'text' => _decodePayload(() => const TextConvexCodec().decode(value), path),
    'image' => _decodePayload(
      () => const ImageConvexCodec().decode(value),
      path,
    ),
    'utility' => _decodePayload(
      () => const UtilityConvexCodec().decode(value),
      path,
    ),
    _ => throw ConvexDecodingException(
      '$path.kind',
      'unknown payload tag $tag',
    ),
  };
}

ConvexValue _encodeOpsApplyBatchArgsOpsItemElementPatchPayload(
  CloudPayload value,
  String path,
) {
  final tag = value['kind'];
  return switch (tag) {
    'agent' => _encodePayload(
      () => const AgentConvexCodec().encode(value),
      path,
    ),
    'ability' => _encodePayload(
      () => const AbilityConvexCodec().encode(value),
      path,
    ),
    'drawing' => _encodePayload(
      () => const DrawingConvexCodec().encode(value),
      path,
    ),
    'text' => _encodePayload(() => const TextConvexCodec().encode(value), path),
    'image' => _encodePayload(
      () => const ImageConvexCodec().encode(value),
      path,
    ),
    'utility' => _encodePayload(
      () => const UtilityConvexCodec().encode(value),
      path,
    ),
    _ => throw ConvexEncodingException(
      '$path.kind',
      'unknown payload tag $tag',
    ),
  };
}

CloudPayload _decodeOpsApplyBatchArgsOpsItemLineupAddPayload(
  ConvexValue value,
  String path,
) {
  final object = _decodeObject(value, path);
  final tag = _decodeString(
    object.value['kind'] ?? _missing(path, 'kind'),
    '$path.kind',
  );
  return switch (tag) {
    'lineups' => _decodePayload(
      () => const LineupsConvexCodec().decode(value),
      path,
    ),
    'lineupOrigin' => _decodePayload(
      () => const LineupOriginConvexCodec().decode(value),
      path,
    ),
    'lineupLanding' => _decodePayload(
      () => const LineupLandingConvexCodec().decode(value),
      path,
    ),
    'lineupLink' => _decodePayload(
      () => const LineupLinkConvexCodec().decode(value),
      path,
    ),
    _ => throw ConvexDecodingException(
      '$path.kind',
      'unknown payload tag $tag',
    ),
  };
}

ConvexValue _encodeOpsApplyBatchArgsOpsItemLineupAddPayload(
  CloudPayload value,
  String path,
) {
  final tag = value['kind'];
  return switch (tag) {
    'lineups' => _encodePayload(
      () => const LineupsConvexCodec().encode(value),
      path,
    ),
    'lineupOrigin' => _encodePayload(
      () => const LineupOriginConvexCodec().encode(value),
      path,
    ),
    'lineupLanding' => _encodePayload(
      () => const LineupLandingConvexCodec().encode(value),
      path,
    ),
    'lineupLink' => _encodePayload(
      () => const LineupLinkConvexCodec().encode(value),
      path,
    ),
    _ => throw ConvexEncodingException(
      '$path.kind',
      'unknown payload tag $tag',
    ),
  };
}

CloudPayload _decodeOpsApplyBatchArgsOpsItemLineupPatchPayload(
  ConvexValue value,
  String path,
) {
  final object = _decodeObject(value, path);
  final tag = _decodeString(
    object.value['kind'] ?? _missing(path, 'kind'),
    '$path.kind',
  );
  return switch (tag) {
    'lineups' => _decodePayload(
      () => const LineupsConvexCodec().decode(value),
      path,
    ),
    'lineupOrigin' => _decodePayload(
      () => const LineupOriginConvexCodec().decode(value),
      path,
    ),
    'lineupLanding' => _decodePayload(
      () => const LineupLandingConvexCodec().decode(value),
      path,
    ),
    'lineupLink' => _decodePayload(
      () => const LineupLinkConvexCodec().decode(value),
      path,
    ),
    _ => throw ConvexDecodingException(
      '$path.kind',
      'unknown payload tag $tag',
    ),
  };
}

ConvexValue _encodeOpsApplyBatchArgsOpsItemLineupPatchPayload(
  CloudPayload value,
  String path,
) {
  final tag = value['kind'];
  return switch (tag) {
    'lineups' => _encodePayload(
      () => const LineupsConvexCodec().encode(value),
      path,
    ),
    'lineupOrigin' => _encodePayload(
      () => const LineupOriginConvexCodec().encode(value),
      path,
    ),
    'lineupLanding' => _encodePayload(
      () => const LineupLandingConvexCodec().encode(value),
      path,
    ),
    'lineupLink' => _encodePayload(
      () => const LineupLinkConvexCodec().encode(value),
      path,
    ),
    _ => throw ConvexEncodingException(
      '$path.kind',
      'unknown payload tag $tag',
    ),
  };
}

CloudPayload _decodeOpsApplyBatchResultResultsItemRejectedCurrentElementValue(
  ConvexValue value,
  String path,
) {
  final object = _decodeObject(value, path);
  final tag = _decodeString(
    object.value['kind'] ?? _missing(path, 'kind'),
    '$path.kind',
  );
  return switch (tag) {
    'agent' => _decodePayload(
      () => const AgentConvexCodec().decode(value),
      path,
    ),
    'ability' => _decodePayload(
      () => const AbilityConvexCodec().decode(value),
      path,
    ),
    'drawing' => _decodePayload(
      () => const DrawingConvexCodec().decode(value),
      path,
    ),
    'text' => _decodePayload(() => const TextConvexCodec().decode(value), path),
    'image' => _decodePayload(
      () => const ImageConvexCodec().decode(value),
      path,
    ),
    'utility' => _decodePayload(
      () => const UtilityConvexCodec().decode(value),
      path,
    ),
    _ => throw ConvexDecodingException(
      '$path.kind',
      'unknown payload tag $tag',
    ),
  };
}

ConvexValue _encodeOpsApplyBatchResultResultsItemRejectedCurrentElementValue(
  CloudPayload value,
  String path,
) {
  final tag = value['kind'];
  return switch (tag) {
    'agent' => _encodePayload(
      () => const AgentConvexCodec().encode(value),
      path,
    ),
    'ability' => _encodePayload(
      () => const AbilityConvexCodec().encode(value),
      path,
    ),
    'drawing' => _encodePayload(
      () => const DrawingConvexCodec().encode(value),
      path,
    ),
    'text' => _encodePayload(() => const TextConvexCodec().encode(value), path),
    'image' => _encodePayload(
      () => const ImageConvexCodec().encode(value),
      path,
    ),
    'utility' => _encodePayload(
      () => const UtilityConvexCodec().encode(value),
      path,
    ),
    _ => throw ConvexEncodingException(
      '$path.kind',
      'unknown payload tag $tag',
    ),
  };
}

bool _validateCommunityCopyPostResult(ConvexValue value) =>
    (_matchesRaw0(value) || _matchesRaw2(value));

bool _matchesRaw0(ConvexValue value) =>
    value is ConvexObject &&
    (value.value['ok'] != null && _matchesRaw1(value.value['ok']!));

bool _matchesRaw1(ConvexValue value) =>
    value is ConvexBoolean && value.value == true;

bool _matchesRaw2(ConvexValue value) =>
    value is ConvexObject &&
    (value.value['ok'] != null && _matchesRaw1(value.value['ok']!)) &&
    (value.value['reused'] != null && _matchesRaw1(value.value['reused']!));

bool _validateInvitesGetResult(ConvexValue value) =>
    (_matchesRaw3(value) || _matchesRaw12(value) || _matchesRaw6(value));

bool _matchesRaw3(ConvexValue value) =>
    value is ConvexObject &&
    (value.value['createdAt'] != null &&
        _matchesRaw4(value.value['createdAt']!)) &&
    (value.value['expiresAt'] != null &&
        _matchesRaw5(value.value['expiresAt']!)) &&
    (value.value['hasAccessAlready'] != null &&
        _matchesRaw7(value.value['hasAccessAlready']!)) &&
    (value.value['inviteRole'] != null &&
        _matchesRaw8(value.value['inviteRole']!)) &&
    (value.value['revoked'] != null && _matchesRaw7(value.value['revoked']!)) &&
    (value.value['strategyPublicId'] != null &&
        _matchesRaw11(value.value['strategyPublicId']!)) &&
    (value.value['token'] != null && _matchesRaw11(value.value['token']!));

bool _matchesRaw4(ConvexValue value) =>
    (value is ConvexFloat || value is ConvexInteger);

bool _matchesRaw5(ConvexValue value) =>
    (_matchesRaw4(value) || _matchesRaw6(value));

bool _matchesRaw6(ConvexValue value) => value is ConvexNull;

bool _matchesRaw7(ConvexValue value) => value is ConvexBoolean;

bool _matchesRaw8(ConvexValue value) =>
    (_matchesRaw9(value) || _matchesRaw10(value));

bool _matchesRaw9(ConvexValue value) =>
    value is ConvexString && value.value == 'editor';

bool _matchesRaw10(ConvexValue value) =>
    value is ConvexString && value.value == 'viewer';

bool _matchesRaw11(ConvexValue value) => value is ConvexString;

bool _matchesRaw12(ConvexValue value) =>
    value is ConvexArray && value.value.every((item) => _matchesRaw13(item));

bool _matchesRaw13(ConvexValue value) =>
    value is ConvexObject &&
    (value.value['createdAt'] != null &&
        _matchesRaw4(value.value['createdAt']!)) &&
    (value.value['expiresAt'] != null &&
        _matchesRaw5(value.value['expiresAt']!)) &&
    (value.value['redeemed'] != null &&
        _matchesRaw7(value.value['redeemed']!)) &&
    (value.value['revokedAt'] != null &&
        _matchesRaw5(value.value['revokedAt']!)) &&
    (value.value['role'] != null && _matchesRaw8(value.value['role']!)) &&
    (value.value['token'] != null && _matchesRaw11(value.value['token']!));

bool _validateOpsApplyBatchArgsOpsItemElementPatchMergeBaseItemValue(
  ConvexValue value,
) => (_matchesRaw14(value) || _matchesRaw15(value) || _matchesRaw31(value));

bool _matchesRaw14(ConvexValue value) =>
    (_matchesRaw6(value) ||
    _matchesRaw7(value) ||
    _matchesRaw4(value) ||
    _matchesRaw11(value));

bool _matchesRaw15(ConvexValue value) =>
    value is ConvexArray && value.value.every((item) => _matchesRaw16(item));

bool _matchesRaw16(ConvexValue value) =>
    (_matchesRaw14(value) || _matchesRaw17(value) || _matchesRaw30(value));

bool _matchesRaw17(ConvexValue value) =>
    value is ConvexArray && value.value.every((item) => _matchesRaw18(item));

bool _matchesRaw18(ConvexValue value) =>
    (_matchesRaw14(value) || _matchesRaw19(value) || _matchesRaw29(value));

bool _matchesRaw19(ConvexValue value) =>
    value is ConvexArray && value.value.every((item) => _matchesRaw20(item));

bool _matchesRaw20(ConvexValue value) =>
    (_matchesRaw14(value) || _matchesRaw21(value) || _matchesRaw28(value));

bool _matchesRaw21(ConvexValue value) =>
    value is ConvexArray && value.value.every((item) => _matchesRaw22(item));

bool _matchesRaw22(ConvexValue value) =>
    (_matchesRaw14(value) || _matchesRaw23(value) || _matchesRaw27(value));

bool _matchesRaw23(ConvexValue value) =>
    value is ConvexArray && value.value.every((item) => _matchesRaw24(item));

bool _matchesRaw24(ConvexValue value) =>
    (_matchesRaw14(value) || _matchesRaw25(value) || _matchesRaw26(value));

bool _matchesRaw25(ConvexValue value) =>
    value is ConvexArray && value.value.every((item) => _matchesRaw14(item));

bool _matchesRaw26(ConvexValue value) =>
    value is ConvexObject &&
    value.value.entries.every(
      (entry) =>
          _matchesRaw11(ConvexString(entry.key)) && _matchesRaw14(entry.value),
    );

bool _matchesRaw27(ConvexValue value) =>
    value is ConvexObject &&
    value.value.entries.every(
      (entry) =>
          _matchesRaw11(ConvexString(entry.key)) && _matchesRaw24(entry.value),
    );

bool _matchesRaw28(ConvexValue value) =>
    value is ConvexObject &&
    value.value.entries.every(
      (entry) =>
          _matchesRaw11(ConvexString(entry.key)) && _matchesRaw22(entry.value),
    );

bool _matchesRaw29(ConvexValue value) =>
    value is ConvexObject &&
    value.value.entries.every(
      (entry) =>
          _matchesRaw11(ConvexString(entry.key)) && _matchesRaw20(entry.value),
    );

bool _matchesRaw30(ConvexValue value) =>
    value is ConvexObject &&
    value.value.entries.every(
      (entry) =>
          _matchesRaw11(ConvexString(entry.key)) && _matchesRaw18(entry.value),
    );

bool _matchesRaw31(ConvexValue value) =>
    value is ConvexObject &&
    value.value.entries.every(
      (entry) =>
          _matchesRaw11(ConvexString(entry.key)) && _matchesRaw16(entry.value),
    );

bool _validatePagesAddResult(ConvexValue value) =>
    (_matchesRaw32(value) || _matchesRaw33(value));

bool _matchesRaw32(ConvexValue value) =>
    value is ConvexObject &&
    (value.value['ok'] != null && _matchesRaw1(value.value['ok']!)) &&
    (value.value['revision'] != null && _matchesRaw4(value.value['revision']!));

bool _matchesRaw33(ConvexValue value) =>
    value is ConvexObject &&
    (value.value['ok'] != null && _matchesRaw1(value.value['ok']!)) &&
    (value.value['reused'] != null && _matchesRaw1(value.value['reused']!)) &&
    (value.value['revision'] != null && _matchesRaw4(value.value['revision']!));

bool _validateStrategiesListTrashedResultItemDeletedBy(ConvexValue value) =>
    (_matchesRaw34(value) || _matchesRaw35(value) || _matchesRaw36(value));

bool _matchesRaw34(ConvexValue value) =>
    value is ConvexString && value.value == 'you';

bool _matchesRaw35(ConvexValue value) =>
    value is ConvexString && value.value == 'unknown';

bool _matchesRaw36(ConvexValue value) =>
    value is ConvexObject &&
    (value.value['name'] != null && _matchesRaw11(value.value['name']!));

bool _validateStrategiesRestoreResult(ConvexValue value) =>
    (_matchesRaw37(value) || _matchesRaw39(value));

bool _matchesRaw37(ConvexValue value) =>
    value is ConvexObject &&
    (value.value['folderPublicId'] != null &&
        _matchesRaw38(value.value['folderPublicId']!)) &&
    (value.value['ok'] != null && _matchesRaw1(value.value['ok']!));

bool _matchesRaw38(ConvexValue value) =>
    (_matchesRaw11(value) || _matchesRaw6(value));

bool _matchesRaw39(ConvexValue value) =>
    value is ConvexObject &&
    (value.value['folderPublicId'] != null &&
        _matchesRaw38(value.value['folderPublicId']!)) &&
    (value.value['ok'] != null && _matchesRaw1(value.value['ok']!)) &&
    (value.value['reused'] != null && _matchesRaw1(value.value['reused']!));

ConvexObject encodeCommunityCopyPostArgs({
  required double clientProtocolVersion,
  ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
  required String postPublicId,
  required String publicId,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'community.js:copyPost.args.clientProtocolVersion',
  ),
  if (folderPublicId.isPresent)
    'folderPublicId': ConvexString(folderPublicId.value),
  'postPublicId': ConvexString(postPublicId),
  'publicId': ConvexString(publicId),
});

ConvexValue decodeCommunityCopyPostResult(ConvexValue value) => _decodeRaw(
  value,
  'community.js:copyPost.returns',
  _validateCommunityCopyPostResult,
);

ConvexObject encodeCommunityGetPostArgs({required String postPublicId}) =>
    ConvexObject({'postPublicId': ConvexString(postPublicId)});

CommunityGetPostResult? decodeCommunityGetPostResult(ConvexValue value) =>
    (value) is ConvexNull
    ? null
    : CommunityGetPostResult.decode(value, 'community.js:getPost.returns');

ConvexObject encodeCommunityGetPostPreviewArgs({
  required String strategyPublicId,
}) => ConvexObject({'strategyPublicId': ConvexString(strategyPublicId)});

CommunityGetPostPreviewResult decodeCommunityGetPostPreviewResult(
  ConvexValue value,
) => CommunityGetPostPreviewResult.decode(
  value,
  'community.js:getPostPreview.returns',
);

ConvexObject encodeCommunityGetReportsArgs({required String postPublicId}) =>
    ConvexObject({'postPublicId': ConvexString(postPublicId)});

List<CommunityGetReportsResultItem> decodeCommunityGetReportsResult(
  ConvexValue value,
) => _decodeArray(value, 'community.js:getReports.returns').value.indexed
    .map(
      (entry) => CommunityGetReportsResultItem.decode(
        entry.$2,
        _indexPath('community.js:getReports.returns', entry.$1),
      ),
    )
    .toList(growable: false);

ConvexObject encodeCommunityGetSourceChangedArgs({
  required String postPublicId,
}) => ConvexObject({'postPublicId': ConvexString(postPublicId)});

CommunityGetSourceChangedResult decodeCommunityGetSourceChangedResult(
  ConvexValue value,
) => CommunityGetSourceChangedResult.decode(
  value,
  'community.js:getSourceChanged.returns',
);

ConvexObject encodeCommunityGetViewerArgs() => ConvexObject({});

CommunityGetViewerResult decodeCommunityGetViewerResult(ConvexValue value) =>
    CommunityGetViewerResult.decode(value, 'community.js:getViewer.returns');

ConvexObject encodeCommunityListForReviewArgs() => ConvexObject({});

List<CommunityListForReviewResultItem> decodeCommunityListForReviewResult(
  ConvexValue value,
) => _decodeArray(value, 'community.js:listForReview.returns').value.indexed
    .map(
      (entry) => CommunityListForReviewResultItem.decode(
        entry.$2,
        _indexPath('community.js:listForReview.returns', entry.$1),
      ),
    )
    .toList(growable: false);

ConvexObject encodeCommunityListMineArgs() => ConvexObject({});

List<CommunityListMineResultItem> decodeCommunityListMineResult(
  ConvexValue value,
) => _decodeArray(value, 'community.js:listMine.returns').value.indexed
    .map(
      (entry) => CommunityListMineResultItem.decode(
        entry.$2,
        _indexPath('community.js:listMine.returns', entry.$1),
      ),
    )
    .toList(growable: false);

ConvexObject encodeCommunityListMyCopiesArgs() => ConvexObject({});

List<CommunityListMyCopiesResultItem> decodeCommunityListMyCopiesResult(
  ConvexValue value,
) => _decodeArray(value, 'community.js:listMyCopies.returns').value.indexed
    .map(
      (entry) => CommunityListMyCopiesResultItem.decode(
        entry.$2,
        _indexPath('community.js:listMyCopies.returns', entry.$1),
      ),
    )
    .toList(growable: false);

ConvexObject encodeCommunityListMyStarsArgs() => ConvexObject({});

List<String> decodeCommunityListMyStarsResult(ConvexValue value) =>
    _decodeArray(value, 'community.js:listMyStars.returns').value.indexed
        .map(
          (entry) => _decodeString(
            entry.$2,
            _indexPath('community.js:listMyStars.returns', entry.$1),
          ),
        )
        .toList(growable: false);

ConvexObject encodeCommunityListPostableArgs() => ConvexObject({});

List<CommunityListPostableResultItem> decodeCommunityListPostableResult(
  ConvexValue value,
) => _decodeArray(value, 'community.js:listPostable.returns').value.indexed
    .map(
      (entry) => CommunityListPostableResultItem.decode(
        entry.$2,
        _indexPath('community.js:listPostable.returns', entry.$1),
      ),
    )
    .toList(growable: false);

ConvexObject encodeCommunityListPostsArgs({
  ConvexOptional<List<String>> agentTypes = const ConvexOptional.absent(),
  ConvexOptional<String> cursor = const ConvexOptional.absent(),
  ConvexOptional<String> mapData = const ConvexOptional.absent(),
  ConvexOptional<CommunityListPostsArgsSide> side =
      const ConvexOptional.absent(),
  required CommunityListPostsArgsSort sort,
  ConvexOptional<String> text = const ConvexOptional.absent(),
}) => ConvexObject({
  if (agentTypes.isPresent)
    'agentTypes': ConvexArray(
      agentTypes.value.indexed
          .map((entry) => ConvexString(entry.$2))
          .toList(growable: false),
    ),
  if (cursor.isPresent) 'cursor': ConvexString(cursor.value),
  if (mapData.isPresent) 'mapData': ConvexString(mapData.value),
  if (side.isPresent) 'side': ConvexString(side.value.wireName),
  'sort': ConvexString(sort.wireName),
  if (text.isPresent) 'text': ConvexString(text.value),
});

CommunityListPostsResult decodeCommunityListPostsResult(ConvexValue value) =>
    CommunityListPostsResult.decode(value, 'community.js:listPosts.returns');

ConvexObject encodeCommunityListStarredArgs({
  ConvexOptional<List<String>> agentTypes = const ConvexOptional.absent(),
  ConvexOptional<String> cursor = const ConvexOptional.absent(),
  ConvexOptional<String> mapData = const ConvexOptional.absent(),
  ConvexOptional<CommunityListPostsArgsSide> side =
      const ConvexOptional.absent(),
  ConvexOptional<String> text = const ConvexOptional.absent(),
}) => ConvexObject({
  if (agentTypes.isPresent)
    'agentTypes': ConvexArray(
      agentTypes.value.indexed
          .map((entry) => ConvexString(entry.$2))
          .toList(growable: false),
    ),
  if (cursor.isPresent) 'cursor': ConvexString(cursor.value),
  if (mapData.isPresent) 'mapData': ConvexString(mapData.value),
  if (side.isPresent) 'side': ConvexString(side.value.wireName),
  if (text.isPresent) 'text': ConvexString(text.value),
});

CommunityListPostsResult decodeCommunityListStarredResult(ConvexValue value) =>
    CommunityListPostsResult.decode(value, 'community.js:listStarred.returns');

ConvexObject encodeCommunityPublishArgs({
  required double clientProtocolVersion,
  required String postPublicId,
  required String strategyPublicId,
  required String title,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'community.js:publish.args.clientProtocolVersion',
  ),
  'postPublicId': ConvexString(postPublicId),
  'strategyPublicId': ConvexString(strategyPublicId),
  'title': ConvexString(title),
});

CommunityPublishResult decodeCommunityPublishResult(ConvexValue value) =>
    CommunityPublishResult.decode(value, 'community.js:publish.returns');

ConvexObject encodeCommunityReportArgs({
  required double clientProtocolVersion,
  ConvexOptional<String> note = const ConvexOptional.absent(),
  required String postPublicId,
  required CommunityGetReportsResultItemReason reason,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'community.js:report.args.clientProtocolVersion',
  ),
  if (note.isPresent) 'note': ConvexString(note.value),
  'postPublicId': ConvexString(postPublicId),
  'reason': ConvexString(reason.wireName),
});

CommunityReportResult decodeCommunityReportResult(ConvexValue value) =>
    CommunityReportResult.decode(value, 'community.js:report.returns');

ConvexObject encodeCommunityReviewArgs({
  required double clientProtocolVersion,
  required CommunityReviewArgsDecision decision,
  required String postPublicId,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'community.js:review.args.clientProtocolVersion',
  ),
  'decision': ConvexString(decision.wireName),
  'postPublicId': ConvexString(postPublicId),
});

CommunityReportResult decodeCommunityReviewResult(ConvexValue value) =>
    CommunityReportResult.decode(value, 'community.js:review.returns');

ConvexObject encodeCommunitySetStarArgs({
  required double clientProtocolVersion,
  required String postPublicId,
  required bool starred,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'community.js:setStar.args.clientProtocolVersion',
  ),
  'postPublicId': ConvexString(postPublicId),
  'starred': ConvexBoolean(starred),
});

CommunityReportResult decodeCommunitySetStarResult(ConvexValue value) =>
    CommunityReportResult.decode(value, 'community.js:setStar.returns');

ConvexObject encodeCommunityTakeDownArgs({
  required double clientProtocolVersion,
  required String postPublicId,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'community.js:takeDown.args.clientProtocolVersion',
  ),
  'postPublicId': ConvexString(postPublicId),
});

CommunityReportResult decodeCommunityTakeDownResult(ConvexValue value) =>
    CommunityReportResult.decode(value, 'community.js:takeDown.returns');

ConvexObject encodeCommunityUpdatePostArgs({
  required double clientProtocolVersion,
  required String postPublicId,
  ConvexOptional<bool> refresh = const ConvexOptional.absent(),
  ConvexOptional<String> title = const ConvexOptional.absent(),
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'community.js:updatePost.args.clientProtocolVersion',
  ),
  'postPublicId': ConvexString(postPublicId),
  if (refresh.isPresent) 'refresh': ConvexBoolean(refresh.value),
  if (title.isPresent) 'title': ConvexString(title.value),
});

CommunityReportResult decodeCommunityUpdatePostResult(ConvexValue value) =>
    CommunityReportResult.decode(value, 'community.js:updatePost.returns');

ConvexObject encodeElementsListForPageArgs({
  required double clientProtocolVersion,
  ConvexOptional<double> elementFieldLevel = const ConvexOptional.absent(),
  required String pagePublicId,
  required String strategyPublicId,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'elements.js:listForPage.args.clientProtocolVersion',
  ),
  if (elementFieldLevel.isPresent)
    'elementFieldLevel': _encodeNumber(
      elementFieldLevel.value,
      'elements.js:listForPage.args.elementFieldLevel',
    ),
  'pagePublicId': ConvexString(pagePublicId),
  'strategyPublicId': ConvexString(strategyPublicId),
});

List<ElementsListForPageResultItem> decodeElementsListForPageResult(
  ConvexValue value,
) => _decodeArray(value, 'elements.js:listForPage.returns').value.indexed
    .map(
      (entry) => ElementsListForPageResultItem.decode(
        entry.$2,
        _indexPath('elements.js:listForPage.returns', entry.$1),
      ),
    )
    .toList(growable: false);

ConvexObject encodeElementsListForStrategyArgs({
  required double clientProtocolVersion,
  ConvexOptional<double> elementFieldLevel = const ConvexOptional.absent(),
  required String strategyPublicId,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'elements.js:listForStrategy.args.clientProtocolVersion',
  ),
  if (elementFieldLevel.isPresent)
    'elementFieldLevel': _encodeNumber(
      elementFieldLevel.value,
      'elements.js:listForStrategy.args.elementFieldLevel',
    ),
  'strategyPublicId': ConvexString(strategyPublicId),
});

List<ElementsListForPageResultItem> decodeElementsListForStrategyResult(
  ConvexValue value,
) => _decodeArray(value, 'elements.js:listForStrategy.returns').value.indexed
    .map(
      (entry) => ElementsListForPageResultItem.decode(
        entry.$2,
        _indexPath('elements.js:listForStrategy.returns', entry.$1),
      ),
    )
    .toList(growable: false);

ConvexObject encodeFoldersCreateArgs({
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
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'folders.js:create.args.clientProtocolVersion',
  ),
  if (color.isPresent) 'color': ConvexString(color.value),
  if (customColorValue.isPresent)
    'customColorValue': _encodeNumber(
      customColorValue.value,
      'folders.js:create.args.customColorValue',
    ),
  if (iconCodePoint.isPresent)
    'iconCodePoint': _encodeNumber(
      iconCodePoint.value,
      'folders.js:create.args.iconCodePoint',
    ),
  if (iconFontFamily.isPresent)
    'iconFontFamily': ConvexString(iconFontFamily.value),
  if (iconFontPackage.isPresent)
    'iconFontPackage': ConvexString(iconFontPackage.value),
  if (iconId.isPresent)
    'iconId': _encodeNumber(iconId.value, 'folders.js:create.args.iconId'),
  'name': ConvexString(name),
  if (parentFolderPublicId.isPresent)
    'parentFolderPublicId': ConvexString(parentFolderPublicId.value),
  'publicId': ConvexString(publicId),
});

ConvexValue decodeFoldersCreateResult(ConvexValue value) => _decodeRaw(
  value,
  'folders.js:create.returns',
  _validateCommunityCopyPostResult,
);

ConvexObject encodeFoldersDeleteArgs({
  required double clientProtocolVersion,
  required String folderPublicId,
  ConvexOptional<String> withinFolderPublicId = const ConvexOptional.absent(),
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'folders.js:delete.args.clientProtocolVersion',
  ),
  'folderPublicId': ConvexString(folderPublicId),
  if (withinFolderPublicId.isPresent)
    'withinFolderPublicId': ConvexString(withinFolderPublicId.value),
});

CommunityReportResult decodeFoldersDeleteResult(ConvexValue value) =>
    CommunityReportResult.decode(value, 'folders.js:delete.returns');

ConvexObject encodeFoldersListTreeArgs({
  ConvexOptional<bool> includeNewestEditAt = const ConvexOptional.absent(),
  ConvexOptional<FoldersListTreeArgsScope> scope =
      const ConvexOptional.absent(),
}) => ConvexObject({
  if (includeNewestEditAt.isPresent)
    'includeNewestEditAt': ConvexBoolean(includeNewestEditAt.value),
  if (scope.isPresent) 'scope': ConvexString(scope.value.wireName),
});

List<FoldersListTreeResultItem> decodeFoldersListTreeResult(
  ConvexValue value,
) => _decodeArray(value, 'folders.js:listTree.returns').value.indexed
    .map(
      (entry) => FoldersListTreeResultItem.decode(
        entry.$2,
        _indexPath('folders.js:listTree.returns', entry.$1),
      ),
    )
    .toList(growable: false);

ConvexObject encodeFoldersMoveArgs({
  required double clientProtocolVersion,
  required String folderPublicId,
  ConvexOptional<String> parentFolderPublicId = const ConvexOptional.absent(),
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'folders.js:move.args.clientProtocolVersion',
  ),
  'folderPublicId': ConvexString(folderPublicId),
  if (parentFolderPublicId.isPresent)
    'parentFolderPublicId': ConvexString(parentFolderPublicId.value),
});

CommunityReportResult decodeFoldersMoveResult(ConvexValue value) =>
    CommunityReportResult.decode(value, 'folders.js:move.returns');

ConvexObject encodeFoldersUpdateArgs({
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
}) => ConvexObject({
  if (clearCustomColorValue.isPresent)
    'clearCustomColorValue': ConvexBoolean(clearCustomColorValue.value),
  if (clearIconFontFamily.isPresent)
    'clearIconFontFamily': ConvexBoolean(clearIconFontFamily.value),
  if (clearIconFontPackage.isPresent)
    'clearIconFontPackage': ConvexBoolean(clearIconFontPackage.value),
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'folders.js:update.args.clientProtocolVersion',
  ),
  if (color.isPresent) 'color': ConvexString(color.value),
  if (customColorValue.isPresent)
    'customColorValue': _encodeNumber(
      customColorValue.value,
      'folders.js:update.args.customColorValue',
    ),
  'folderPublicId': ConvexString(folderPublicId),
  if (iconCodePoint.isPresent)
    'iconCodePoint': _encodeNumber(
      iconCodePoint.value,
      'folders.js:update.args.iconCodePoint',
    ),
  if (iconFontFamily.isPresent)
    'iconFontFamily': ConvexString(iconFontFamily.value),
  if (iconFontPackage.isPresent)
    'iconFontPackage': ConvexString(iconFontPackage.value),
  if (iconId.isPresent)
    'iconId': _encodeNumber(iconId.value, 'folders.js:update.args.iconId'),
  if (name.isPresent) 'name': ConvexString(name.value),
});

CommunityReportResult decodeFoldersUpdateResult(ConvexValue value) =>
    CommunityReportResult.decode(value, 'folders.js:update.returns');

ConvexObject encodeHealthPingArgs({
  ConvexOptional<double> clientProtocolVersion = const ConvexOptional.absent(),
}) => ConvexObject({
  if (clientProtocolVersion.isPresent)
    'clientProtocolVersion': _encodeNumber(
      clientProtocolVersion.value,
      'health.js:ping.args.clientProtocolVersion',
    ),
});

HealthPingResult decodeHealthPingResult(ConvexValue value) =>
    HealthPingResult.fromWireName(
      _decodeString(value, 'health.js:ping.returns'),
      'health.js:ping.returns',
    );

ConvexObject encodeImagesCompleteUploadArgs({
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
}) => ConvexObject({
  'assetPublicId': ConvexString(assetPublicId),
  if (byteSize.isPresent)
    'byteSize': _encodeNumber(
      byteSize.value,
      'images.js:completeUpload.args.byteSize',
    ),
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'images.js:completeUpload.args.clientProtocolVersion',
  ),
  if (etag.isPresent) 'etag': ConvexString(etag.value),
  if (fileExtension.isPresent)
    'fileExtension': ConvexString(fileExtension.value),
  if (height.isPresent)
    'height': _encodeNumber(
      height.value,
      'images.js:completeUpload.args.height',
    ),
  if (mimeType.isPresent) 'mimeType': ConvexString(mimeType.value),
  if (objectKey.isPresent) 'objectKey': ConvexString(objectKey.value),
  if (provider.isPresent) 'provider': ConvexString(provider.value.wireName),
  if (storageId.isPresent) 'storageId': ConvexString(storageId.value),
  'strategyPublicId': ConvexString(strategyPublicId),
  if (uploadId.isPresent) 'uploadId': ConvexString(uploadId.value),
  if (width.isPresent)
    'width': _encodeNumber(width.value, 'images.js:completeUpload.args.width'),
});

ImagesCompleteUploadResult decodeImagesCompleteUploadResult(
  ConvexValue value,
) => ImagesCompleteUploadResult.decode(
  value,
  'images.js:completeUpload.returns',
);

ConvexObject encodeImagesDeleteAssetRefArgs({
  required String assetPublicId,
  required double clientProtocolVersion,
  required String strategyPublicId,
}) => ConvexObject({
  'assetPublicId': ConvexString(assetPublicId),
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'images.js:deleteAssetRef.args.clientProtocolVersion',
  ),
  'strategyPublicId': ConvexString(strategyPublicId),
});

CommunityReportResult decodeImagesDeleteAssetRefResult(ConvexValue value) =>
    CommunityReportResult.decode(value, 'images.js:deleteAssetRef.returns');

ConvexObject encodeImagesGenerateUploadUrlArgs({
  required String assetPublicId,
  ConvexOptional<double> byteSize = const ConvexOptional.absent(),
  required double clientProtocolVersion,
  required String fileExtension,
  ConvexOptional<double> height = const ConvexOptional.absent(),
  required String mimeType,
  required String strategyPublicId,
  ConvexOptional<double> width = const ConvexOptional.absent(),
}) => ConvexObject({
  'assetPublicId': ConvexString(assetPublicId),
  if (byteSize.isPresent)
    'byteSize': _encodeNumber(
      byteSize.value,
      'images.js:generateUploadUrl.args.byteSize',
    ),
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'images.js:generateUploadUrl.args.clientProtocolVersion',
  ),
  'fileExtension': ConvexString(fileExtension),
  if (height.isPresent)
    'height': _encodeNumber(
      height.value,
      'images.js:generateUploadUrl.args.height',
    ),
  'mimeType': ConvexString(mimeType),
  'strategyPublicId': ConvexString(strategyPublicId),
  if (width.isPresent)
    'width': _encodeNumber(
      width.value,
      'images.js:generateUploadUrl.args.width',
    ),
});

ImagesGenerateUploadUrlResult decodeImagesGenerateUploadUrlResult(
  ConvexValue value,
) => ImagesGenerateUploadUrlResult.decode(
  value,
  'images.js:generateUploadUrl.returns',
);

ConvexObject encodeImagesGetAssetUrlArgs({
  required String assetPublicId,
  ConvexOptional<String> shareToken = const ConvexOptional.absent(),
  required String strategyPublicId,
}) => ConvexObject({
  'assetPublicId': ConvexString(assetPublicId),
  if (shareToken.isPresent) 'shareToken': ConvexString(shareToken.value),
  'strategyPublicId': ConvexString(strategyPublicId),
});

ImagesGetAssetUrlResult decodeImagesGetAssetUrlResult(ConvexValue value) =>
    ImagesGetAssetUrlResult.decode(value, 'images.js:getAssetUrl.returns');

ConvexObject encodeImagesListForStrategyArgs({
  required String strategyPublicId,
}) => ConvexObject({'strategyPublicId': ConvexString(strategyPublicId)});

List<ImagesListForStrategyResultItem> decodeImagesListForStrategyResult(
  ConvexValue value,
) => _decodeArray(value, 'images.js:listForStrategy.returns').value.indexed
    .map(
      (entry) => ImagesListForStrategyResultItem.decode(
        entry.$2,
        _indexPath('images.js:listForStrategy.returns', entry.$1),
      ),
    )
    .toList(growable: false);

ConvexObject encodeImagesListReferencedAssetIdsArgs({
  required List<String> assetPublicIds,
  required String strategyPublicId,
}) => ConvexObject({
  'assetPublicIds': ConvexArray(
    assetPublicIds.indexed
        .map((entry) => ConvexString(entry.$2))
        .toList(growable: false),
  ),
  'strategyPublicId': ConvexString(strategyPublicId),
});

List<String>? decodeImagesListReferencedAssetIdsResult(ConvexValue value) =>
    (value) is ConvexNull
    ? null
    : _decodeArray(value, 'images.js:listReferencedAssetIds.returns')
          .value
          .indexed
          .map(
            (entry) => _decodeString(
              entry.$2,
              _indexPath('images.js:listReferencedAssetIds.returns', entry.$1),
            ),
          )
          .toList(growable: false);

ConvexObject encodeInvitesCreateArgs({
  required double clientProtocolVersion,
  ConvexOptional<double> expiresAt = const ConvexOptional.absent(),
  required InvitesCreateArgsRole role,
  required String strategyPublicId,
  required String token,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'invites.js:create.args.clientProtocolVersion',
  ),
  if (expiresAt.isPresent)
    'expiresAt': _encodeNumber(
      expiresAt.value,
      'invites.js:create.args.expiresAt',
    ),
  'role': ConvexString(role.wireName),
  'strategyPublicId': ConvexString(strategyPublicId),
  'token': ConvexString(token),
});

CommunityReportResult decodeInvitesCreateResult(ConvexValue value) =>
    CommunityReportResult.decode(value, 'invites.js:create.returns');

ConvexObject encodeInvitesGetArgs({
  ConvexOptional<String> strategyPublicId = const ConvexOptional.absent(),
  ConvexOptional<String> token = const ConvexOptional.absent(),
}) => ConvexObject({
  if (strategyPublicId.isPresent)
    'strategyPublicId': ConvexString(strategyPublicId.value),
  if (token.isPresent) 'token': ConvexString(token.value),
});

ConvexValue decodeInvitesGetResult(ConvexValue value) =>
    _decodeRaw(value, 'invites.js:get.returns', _validateInvitesGetResult);

ConvexObject encodeInvitesRedeemArgs({
  required double clientProtocolVersion,
  required String token,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'invites.js:redeem.args.clientProtocolVersion',
  ),
  'token': ConvexString(token),
});

InvitesRedeemResult decodeInvitesRedeemResult(ConvexValue value) =>
    InvitesRedeemResult.decode(value, 'invites.js:redeem.returns');

ConvexObject encodeInvitesRevokeArgs({
  required double clientProtocolVersion,
  required String strategyPublicId,
  required String token,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'invites.js:revoke.args.clientProtocolVersion',
  ),
  'strategyPublicId': ConvexString(strategyPublicId),
  'token': ConvexString(token),
});

CommunityReportResult decodeInvitesRevokeResult(ConvexValue value) =>
    CommunityReportResult.decode(value, 'invites.js:revoke.returns');

ConvexObject encodeLineupsListForPageArgs({
  required double clientProtocolVersion,
  required String pagePublicId,
  required String strategyPublicId,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'lineups.js:listForPage.args.clientProtocolVersion',
  ),
  'pagePublicId': ConvexString(pagePublicId),
  'strategyPublicId': ConvexString(strategyPublicId),
});

List<LineupsListForPageResultItem> decodeLineupsListForPageResult(
  ConvexValue value,
) => _decodeArray(value, 'lineups.js:listForPage.returns').value.indexed
    .map(
      (entry) => LineupsListForPageResultItem.decode(
        entry.$2,
        _indexPath('lineups.js:listForPage.returns', entry.$1),
      ),
    )
    .toList(growable: false);

ConvexObject encodeLineupsListForStrategyArgs({
  required double clientProtocolVersion,
  required String strategyPublicId,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'lineups.js:listForStrategy.args.clientProtocolVersion',
  ),
  'strategyPublicId': ConvexString(strategyPublicId),
});

List<LineupsListForPageResultItem> decodeLineupsListForStrategyResult(
  ConvexValue value,
) => _decodeArray(value, 'lineups.js:listForStrategy.returns').value.indexed
    .map(
      (entry) => LineupsListForPageResultItem.decode(
        entry.$2,
        _indexPath('lineups.js:listForStrategy.returns', entry.$1),
      ),
    )
    .toList(growable: false);

ConvexObject encodeOpsApplyBatchArgs({
  ConvexOptional<bool> acceptsPictureIds = const ConvexOptional.absent(),
  ConvexOptional<String> accountSubject = const ConvexOptional.absent(),
  ConvexOptional<bool> checkLineupEndDeletes = const ConvexOptional.absent(),
  ConvexOptional<bool> checkLineupLinkEnds = const ConvexOptional.absent(),
  ConvexOptional<bool> checkTrashedPageDeletes = const ConvexOptional.absent(),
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
}) => ConvexObject({
  if (acceptsPictureIds.isPresent)
    'acceptsPictureIds': ConvexBoolean(acceptsPictureIds.value),
  if (accountSubject.isPresent)
    'accountSubject': ConvexString(accountSubject.value),
  if (checkLineupEndDeletes.isPresent)
    'checkLineupEndDeletes': ConvexBoolean(checkLineupEndDeletes.value),
  if (checkLineupLinkEnds.isPresent)
    'checkLineupLinkEnds': ConvexBoolean(checkLineupLinkEnds.value),
  if (checkTrashedPageDeletes.isPresent)
    'checkTrashedPageDeletes': ConvexBoolean(checkTrashedPageDeletes.value),
  'clientId': ConvexString(clientId),
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'ops.js:applyBatch.args.clientProtocolVersion',
  ),
  if (elementFieldLevel.isPresent)
    'elementFieldLevel': _encodeNumber(
      elementFieldLevel.value,
      'ops.js:applyBatch.args.elementFieldLevel',
    ),
  if (includeWasApplied.isPresent)
    'includeWasApplied': ConvexBoolean(includeWasApplied.value),
  if (liveBasis.isPresent)
    'liveBasis': _encodeNumber(
      liveBasis.value,
      'ops.js:applyBatch.args.liveBasis',
    ),
  'ops': ConvexArray(
    ops.indexed
        .map(
          (entry) => entry.$2.encode(
            _indexPath('ops.js:applyBatch.args.ops', entry.$1),
          ),
        )
        .toList(growable: false),
  ),
  if (readsAccountMismatch.isPresent)
    'readsAccountMismatch': ConvexBoolean(readsAccountMismatch.value),
  if (sendsLiveBasis.isPresent)
    'sendsLiveBasis': ConvexBoolean(sendsLiveBasis.value),
  if (sendsLives.isPresent) 'sendsLives': ConvexBoolean(sendsLives.value),
  if (strategyLife.isPresent)
    'strategyLife': _encodeNumber(
      strategyLife.value,
      'ops.js:applyBatch.args.strategyLife',
    ),
  'strategyPublicId': ConvexString(strategyPublicId),
});

OpsApplyBatchResult decodeOpsApplyBatchResult(ConvexValue value) =>
    OpsApplyBatchResult.decode(value, 'ops.js:applyBatch.returns');

ConvexObject encodePageGetElementSliceArgs({
  ConvexOptional<String> accountSubject = const ConvexOptional.absent(),
  required double clientProtocolVersion,
  ConvexOptional<double> elementFieldLevel = const ConvexOptional.absent(),
  required String fromPublicId,
  required String pagePublicId,
  ConvexOptional<String> shareToken = const ConvexOptional.absent(),
  required String strategyPublicId,
  ConvexOptional<String> toPublicId = const ConvexOptional.absent(),
}) => ConvexObject({
  if (accountSubject.isPresent)
    'accountSubject': ConvexString(accountSubject.value),
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'page.js:getElementSlice.args.clientProtocolVersion',
  ),
  if (elementFieldLevel.isPresent)
    'elementFieldLevel': _encodeNumber(
      elementFieldLevel.value,
      'page.js:getElementSlice.args.elementFieldLevel',
    ),
  'fromPublicId': ConvexString(fromPublicId),
  'pagePublicId': ConvexString(pagePublicId),
  if (shareToken.isPresent) 'shareToken': ConvexString(shareToken.value),
  'strategyPublicId': ConvexString(strategyPublicId),
  if (toPublicId.isPresent) 'toPublicId': ConvexString(toPublicId.value),
});

PageGetElementSliceResult decodePageGetElementSliceResult(ConvexValue value) =>
    PageGetElementSliceResult.decode(value, 'page.js:getElementSlice.returns');

ConvexObject encodePageGetFrameArgs({
  ConvexOptional<String> accountSubject = const ConvexOptional.absent(),
  required double clientProtocolVersion,
  required String pagePublicId,
  ConvexOptional<String> shareToken = const ConvexOptional.absent(),
  required String strategyPublicId,
}) => ConvexObject({
  if (accountSubject.isPresent)
    'accountSubject': ConvexString(accountSubject.value),
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'page.js:getFrame.args.clientProtocolVersion',
  ),
  'pagePublicId': ConvexString(pagePublicId),
  if (shareToken.isPresent) 'shareToken': ConvexString(shareToken.value),
  'strategyPublicId': ConvexString(strategyPublicId),
});

PageGetFrameResult decodePageGetFrameResult(ConvexValue value) =>
    PageGetFrameResult.decode(value, 'page.js:getFrame.returns');

ConvexObject encodePageGetSnapshotArgs({
  ConvexOptional<bool> acceptsPictureIds = const ConvexOptional.absent(),
  ConvexOptional<String> accountSubject = const ConvexOptional.absent(),
  required double clientProtocolVersion,
  ConvexOptional<double> elementFieldLevel = const ConvexOptional.absent(),
  required String pagePublicId,
  ConvexOptional<String> shareToken = const ConvexOptional.absent(),
  required String strategyPublicId,
}) => ConvexObject({
  if (acceptsPictureIds.isPresent)
    'acceptsPictureIds': ConvexBoolean(acceptsPictureIds.value),
  if (accountSubject.isPresent)
    'accountSubject': ConvexString(accountSubject.value),
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'page.js:getSnapshot.args.clientProtocolVersion',
  ),
  if (elementFieldLevel.isPresent)
    'elementFieldLevel': _encodeNumber(
      elementFieldLevel.value,
      'page.js:getSnapshot.args.elementFieldLevel',
    ),
  'pagePublicId': ConvexString(pagePublicId),
  if (shareToken.isPresent) 'shareToken': ConvexString(shareToken.value),
  'strategyPublicId': ConvexString(strategyPublicId),
});

PageGetSnapshotResult decodePageGetSnapshotResult(ConvexValue value) =>
    PageGetSnapshotResult.decode(value, 'page.js:getSnapshot.returns');

ConvexObject encodePagesAddArgs({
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
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'pages.js:add.args.clientProtocolVersion',
  ),
  'expectedRevision': _encodeNumber(
    expectedRevision,
    'pages.js:add.args.expectedRevision',
  ),
  'isAttack': ConvexBoolean(isAttack),
  if (isAutoNamed.isPresent) 'isAutoNamed': ConvexBoolean(isAutoNamed.value),
  'name': ConvexString(name),
  'pagePublicId': ConvexString(pagePublicId),
  if (settings.isPresent)
    'settings': settings.value.encode('pages.js:add.args.settings'),
  'sortIndex': _encodeNumber(sortIndex, 'pages.js:add.args.sortIndex'),
  'strategyPublicId': ConvexString(strategyPublicId),
});

ConvexValue decodePagesAddResult(ConvexValue value) =>
    _decodeRaw(value, 'pages.js:add.returns', _validatePagesAddResult);

ConvexObject encodePagesDeleteArgs({
  required double clientProtocolVersion,
  required double expectedRevision,
  required String pagePublicId,
  required String strategyPublicId,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'pages.js:delete.args.clientProtocolVersion',
  ),
  'expectedRevision': _encodeNumber(
    expectedRevision,
    'pages.js:delete.args.expectedRevision',
  ),
  'pagePublicId': ConvexString(pagePublicId),
  'strategyPublicId': ConvexString(strategyPublicId),
});

ConvexValue decodePagesDeleteResult(ConvexValue value) =>
    _decodeRaw(value, 'pages.js:delete.returns', _validatePagesAddResult);

ConvexObject encodePagesListForStrategyArgs({
  required String strategyPublicId,
}) => ConvexObject({'strategyPublicId': ConvexString(strategyPublicId)});

List<PageGetFrameResultPage> decodePagesListForStrategyResult(
  ConvexValue value,
) => _decodeArray(value, 'pages.js:listForStrategy.returns').value.indexed
    .map(
      (entry) => PageGetFrameResultPage.decode(
        entry.$2,
        _indexPath('pages.js:listForStrategy.returns', entry.$1),
      ),
    )
    .toList(growable: false);

ConvexObject encodePagesListTrashedArgs({required String strategyPublicId}) =>
    ConvexObject({'strategyPublicId': ConvexString(strategyPublicId)});

List<PagesListTrashedResultItem> decodePagesListTrashedResult(
  ConvexValue value,
) => _decodeArray(value, 'pages.js:listTrashed.returns').value.indexed
    .map(
      (entry) => PagesListTrashedResultItem.decode(
        entry.$2,
        _indexPath('pages.js:listTrashed.returns', entry.$1),
      ),
    )
    .toList(growable: false);

ConvexObject encodePagesRenameArgs({
  required double clientProtocolVersion,
  required double expectedRevision,
  ConvexOptional<bool> isAutoNamed = const ConvexOptional.absent(),
  required String name,
  required String pagePublicId,
  required String strategyPublicId,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'pages.js:rename.args.clientProtocolVersion',
  ),
  'expectedRevision': _encodeNumber(
    expectedRevision,
    'pages.js:rename.args.expectedRevision',
  ),
  if (isAutoNamed.isPresent) 'isAutoNamed': ConvexBoolean(isAutoNamed.value),
  'name': ConvexString(name),
  'pagePublicId': ConvexString(pagePublicId),
  'strategyPublicId': ConvexString(strategyPublicId),
});

ConvexValue decodePagesRenameResult(ConvexValue value) =>
    _decodeRaw(value, 'pages.js:rename.returns', _validatePagesAddResult);

ConvexObject encodePagesReorderArgs({
  required double clientProtocolVersion,
  required double expectedRevision,
  required List<String> orderedPagePublicIds,
  required String strategyPublicId,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'pages.js:reorder.args.clientProtocolVersion',
  ),
  'expectedRevision': _encodeNumber(
    expectedRevision,
    'pages.js:reorder.args.expectedRevision',
  ),
  'orderedPagePublicIds': ConvexArray(
    orderedPagePublicIds.indexed
        .map((entry) => ConvexString(entry.$2))
        .toList(growable: false),
  ),
  'strategyPublicId': ConvexString(strategyPublicId),
});

ConvexValue decodePagesReorderResult(ConvexValue value) =>
    _decodeRaw(value, 'pages.js:reorder.returns', _validatePagesAddResult);

ConvexObject encodePagesRestoreArgs({
  required double clientProtocolVersion,
  required String pagePublicId,
  required String strategyPublicId,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'pages.js:restore.args.clientProtocolVersion',
  ),
  'pagePublicId': ConvexString(pagePublicId),
  'strategyPublicId': ConvexString(strategyPublicId),
});

ConvexValue decodePagesRestoreResult(ConvexValue value) =>
    _decodeRaw(value, 'pages.js:restore.returns', _validatePagesAddResult);

ConvexObject encodePresenceIssueRoomPassArgs({
  required double clientProtocolVersion,
  required String strategyPublicId,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'presence.js:issueRoomPass.args.clientProtocolVersion',
  ),
  'strategyPublicId': ConvexString(strategyPublicId),
});

PresenceIssueRoomPassResult? decodePresenceIssueRoomPassResult(
  ConvexValue value,
) => (value) is ConvexNull
    ? null
    : PresenceIssueRoomPassResult.decode(
        value,
        'presence.js:issueRoomPass.returns',
      );

ConvexObject encodeSharesCreateArgs({
  required double clientProtocolVersion,
  required InvitesCreateArgsRole role,
  required String targetPublicId,
  required SharesCreateArgsTargetType targetType,
  required String token,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'shares.js:create.args.clientProtocolVersion',
  ),
  'role': ConvexString(role.wireName),
  'targetPublicId': ConvexString(targetPublicId),
  'targetType': ConvexString(targetType.wireName),
  'token': ConvexString(token),
});

CommunityReportResult decodeSharesCreateResult(ConvexValue value) =>
    CommunityReportResult.decode(value, 'shares.js:create.returns');

ConvexObject encodeSharesLeaveArgs({
  required double clientProtocolVersion,
  required String targetPublicId,
  required SharesCreateArgsTargetType targetType,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'shares.js:leave.args.clientProtocolVersion',
  ),
  'targetPublicId': ConvexString(targetPublicId),
  'targetType': ConvexString(targetType.wireName),
});

CommunityReportResult decodeSharesLeaveResult(ConvexValue value) =>
    CommunityReportResult.decode(value, 'shares.js:leave.returns');

ConvexObject encodeSharesListArgs({
  required String targetPublicId,
  required SharesCreateArgsTargetType targetType,
}) => ConvexObject({
  'targetPublicId': ConvexString(targetPublicId),
  'targetType': ConvexString(targetType.wireName),
});

List<SharesListResultItem> decodeSharesListResult(ConvexValue value) =>
    _decodeArray(value, 'shares.js:list.returns').value.indexed
        .map(
          (entry) => SharesListResultItem.decode(
            entry.$2,
            _indexPath('shares.js:list.returns', entry.$1),
          ),
        )
        .toList(growable: false);

ConvexObject encodeSharesListFolderAccessArgs({
  required String targetPublicId,
  required SharesCreateArgsTargetType targetType,
}) => ConvexObject({
  'targetPublicId': ConvexString(targetPublicId),
  'targetType': ConvexString(targetType.wireName),
});

List<SharesListFolderAccessResultItem> decodeSharesListFolderAccessResult(
  ConvexValue value,
) => _decodeArray(value, 'shares.js:listFolderAccess.returns').value.indexed
    .map(
      (entry) => SharesListFolderAccessResultItem.decode(
        entry.$2,
        _indexPath('shares.js:listFolderAccess.returns', entry.$1),
      ),
    )
    .toList(growable: false);

ConvexObject encodeSharesListLinkJoinsArgs({
  required String targetPublicId,
  required SharesCreateArgsTargetType targetType,
}) => ConvexObject({
  'targetPublicId': ConvexString(targetPublicId),
  'targetType': ConvexString(targetType.wireName),
});

List<SharesListLinkJoinsResultItem> decodeSharesListLinkJoinsResult(
  ConvexValue value,
) => _decodeArray(value, 'shares.js:listLinkJoins.returns').value.indexed
    .map(
      (entry) => SharesListLinkJoinsResultItem.decode(
        entry.$2,
        _indexPath('shares.js:listLinkJoins.returns', entry.$1),
      ),
    )
    .toList(growable: false);

ConvexObject encodeSharesListMembersArgs({
  ConvexOptional<String> cursor = const ConvexOptional.absent(),
  required String targetPublicId,
  required SharesCreateArgsTargetType targetType,
}) => ConvexObject({
  if (cursor.isPresent) 'cursor': ConvexString(cursor.value),
  'targetPublicId': ConvexString(targetPublicId),
  'targetType': ConvexString(targetType.wireName),
});

SharesListMembersResult decodeSharesListMembersResult(ConvexValue value) =>
    SharesListMembersResult.decode(value, 'shares.js:listMembers.returns');

ConvexObject encodeSharesPreviewArgs({required String token}) =>
    ConvexObject({'token': ConvexString(token)});

SharesPreviewResult decodeSharesPreviewResult(ConvexValue value) =>
    SharesPreviewResult.decode(value, 'shares.js:preview.returns');

ConvexObject encodeSharesRedeemArgs({
  required double clientProtocolVersion,
  required String token,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'shares.js:redeem.args.clientProtocolVersion',
  ),
  'token': ConvexString(token),
});

SharesRedeemResult decodeSharesRedeemResult(ConvexValue value) =>
    SharesRedeemResult.decode(value, 'shares.js:redeem.returns');

ConvexObject encodeSharesRemoveMemberArgs({
  required double clientProtocolVersion,
  required String memberId,
  required String targetPublicId,
  required SharesCreateArgsTargetType targetType,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'shares.js:removeMember.args.clientProtocolVersion',
  ),
  'memberId': ConvexString(memberId),
  'targetPublicId': ConvexString(targetPublicId),
  'targetType': ConvexString(targetType.wireName),
});

CommunityReportResult decodeSharesRemoveMemberResult(ConvexValue value) =>
    CommunityReportResult.decode(value, 'shares.js:removeMember.returns');

ConvexObject encodeSharesResolveArgs({required String token}) =>
    ConvexObject({'token': ConvexString(token)});

SharesResolveResult decodeSharesResolveResult(ConvexValue value) =>
    SharesResolveResult.decode(value, 'shares.js:resolve.returns');

ConvexObject encodeSharesRevokeArgs({
  required double clientProtocolVersion,
  ConvexOptional<bool> removeMembers = const ConvexOptional.absent(),
  required String targetPublicId,
  required SharesCreateArgsTargetType targetType,
  required String token,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'shares.js:revoke.args.clientProtocolVersion',
  ),
  if (removeMembers.isPresent)
    'removeMembers': ConvexBoolean(removeMembers.value),
  'targetPublicId': ConvexString(targetPublicId),
  'targetType': ConvexString(targetType.wireName),
  'token': ConvexString(token),
});

CommunityReportResult decodeSharesRevokeResult(ConvexValue value) =>
    CommunityReportResult.decode(value, 'shares.js:revoke.returns');

ConvexObject encodeSharesSetMemberRoleArgs({
  required double clientProtocolVersion,
  required String memberId,
  required InvitesCreateArgsRole role,
  required String targetPublicId,
  required SharesCreateArgsTargetType targetType,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'shares.js:setMemberRole.args.clientProtocolVersion',
  ),
  'memberId': ConvexString(memberId),
  'role': ConvexString(role.wireName),
  'targetPublicId': ConvexString(targetPublicId),
  'targetType': ConvexString(targetType.wireName),
});

CommunityReportResult decodeSharesSetMemberRoleResult(ConvexValue value) =>
    CommunityReportResult.decode(value, 'shares.js:setMemberRole.returns');

ConvexObject encodeStrategiesAbandonMoveArgs({
  required double clientProtocolVersion,
  required String strategyPublicId,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'strategies.js:abandonMove.args.clientProtocolVersion',
  ),
  'strategyPublicId': ConvexString(strategyPublicId),
});

StrategiesAbandonMoveResult decodeStrategiesAbandonMoveResult(
  ConvexValue value,
) => StrategiesAbandonMoveResult.decode(
  value,
  'strategies.js:abandonMove.returns',
);

ConvexObject encodeStrategiesCreateArgs({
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
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'strategies.js:create.args.clientProtocolVersion',
  ),
  if (folderPublicId.isPresent)
    'folderPublicId': ConvexString(folderPublicId.value),
  'mapData': ConvexString(mapData),
  'name': ConvexString(name),
  'publicId': ConvexString(publicId),
  if (themeOverridePalette.isPresent)
    'themeOverridePalette': themeOverridePalette.value.encode(
      'strategies.js:create.args.themeOverridePalette',
    ),
  if (themeProfileId.isPresent)
    'themeProfileId': ConvexString(themeProfileId.value),
});

ConvexValue decodeStrategiesCreateResult(ConvexValue value) => _decodeRaw(
  value,
  'strategies.js:create.returns',
  _validateCommunityCopyPostResult,
);

ConvexObject encodeStrategiesCreateWithInitialPageArgs({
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
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'strategies.js:createWithInitialPage.args.clientProtocolVersion',
  ),
  if (folderPublicId.isPresent)
    'folderPublicId': ConvexString(folderPublicId.value),
  'initialPageIsAttack': ConvexBoolean(initialPageIsAttack),
  if (initialPageIsAutoNamed.isPresent)
    'initialPageIsAutoNamed': ConvexBoolean(initialPageIsAutoNamed.value),
  'initialPageName': ConvexString(initialPageName),
  'initialPagePublicId': ConvexString(initialPagePublicId),
  if (initialPageSettings.isPresent)
    'initialPageSettings': initialPageSettings.value.encode(
      'strategies.js:createWithInitialPage.args.initialPageSettings',
    ),
  'mapData': ConvexString(mapData),
  'name': ConvexString(name),
  'publicId': ConvexString(publicId),
  if (themeOverridePalette.isPresent)
    'themeOverridePalette': themeOverridePalette.value.encode(
      'strategies.js:createWithInitialPage.args.themeOverridePalette',
    ),
  if (themeProfileId.isPresent)
    'themeProfileId': ConvexString(themeProfileId.value),
  if (unfinishedMove.isPresent)
    'unfinishedMove': ConvexBoolean(unfinishedMove.value),
});

ConvexValue decodeStrategiesCreateWithInitialPageResult(ConvexValue value) =>
    _decodeRaw(
      value,
      'strategies.js:createWithInitialPage.returns',
      _validateCommunityCopyPostResult,
    );

ConvexObject encodeStrategiesDeleteArgs({
  required double clientProtocolVersion,
  required double expectedRevision,
  required String strategyPublicId,
  ConvexOptional<String> withinFolderPublicId = const ConvexOptional.absent(),
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'strategies.js:delete.args.clientProtocolVersion',
  ),
  'expectedRevision': _encodeNumber(
    expectedRevision,
    'strategies.js:delete.args.expectedRevision',
  ),
  'strategyPublicId': ConvexString(strategyPublicId),
  if (withinFolderPublicId.isPresent)
    'withinFolderPublicId': ConvexString(withinFolderPublicId.value),
});

CommunityReportResult decodeStrategiesDeleteResult(ConvexValue value) =>
    CommunityReportResult.decode(value, 'strategies.js:delete.returns');

ConvexObject encodeStrategiesDuplicateArgs({
  required double clientProtocolVersion,
  ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
  required String name,
  required String publicId,
  required String sourceStrategyPublicId,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'strategies.js:duplicate.args.clientProtocolVersion',
  ),
  if (folderPublicId.isPresent)
    'folderPublicId': ConvexString(folderPublicId.value),
  'name': ConvexString(name),
  'publicId': ConvexString(publicId),
  'sourceStrategyPublicId': ConvexString(sourceStrategyPublicId),
});

ConvexValue decodeStrategiesDuplicateResult(ConvexValue value) => _decodeRaw(
  value,
  'strategies.js:duplicate.returns',
  _validateCommunityCopyPostResult,
);

ConvexObject encodeStrategiesFinishMoveArgs({
  required double clientProtocolVersion,
  ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
  required String strategyPublicId,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'strategies.js:finishMove.args.clientProtocolVersion',
  ),
  if (folderPublicId.isPresent)
    'folderPublicId': ConvexString(folderPublicId.value),
  'strategyPublicId': ConvexString(strategyPublicId),
});

CommunityReportResult decodeStrategiesFinishMoveResult(ConvexValue value) =>
    CommunityReportResult.decode(value, 'strategies.js:finishMove.returns');

ConvexObject encodeStrategiesGetHeaderArgs({
  required String strategyPublicId,
}) => ConvexObject({'strategyPublicId': ConvexString(strategyPublicId)});

StrategiesGetHeaderResult decodeStrategiesGetHeaderResult(ConvexValue value) =>
    StrategiesGetHeaderResult.decode(value, 'strategies.js:getHeader.returns');

ConvexObject encodeStrategiesListForFolderArgs({
  ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
  ConvexOptional<bool> includeAgentTypes = const ConvexOptional.absent(),
  ConvexOptional<FoldersListTreeArgsScope> scope =
      const ConvexOptional.absent(),
}) => ConvexObject({
  if (folderPublicId.isPresent)
    'folderPublicId': ConvexString(folderPublicId.value),
  if (includeAgentTypes.isPresent)
    'includeAgentTypes': ConvexBoolean(includeAgentTypes.value),
  if (scope.isPresent) 'scope': ConvexString(scope.value.wireName),
});

List<StrategiesListForFolderResultItem> decodeStrategiesListForFolderResult(
  ConvexValue value,
) => _decodeArray(value, 'strategies.js:listForFolder.returns').value.indexed
    .map(
      (entry) => StrategiesListForFolderResultItem.decode(
        entry.$2,
        _indexPath('strategies.js:listForFolder.returns', entry.$1),
      ),
    )
    .toList(growable: false);

ConvexObject encodeStrategiesListInventoryArgs() => ConvexObject({});

StrategiesListInventoryResult decodeStrategiesListInventoryResult(
  ConvexValue value,
) => StrategiesListInventoryResult.decode(
  value,
  'strategies.js:listInventory.returns',
);

ConvexObject encodeStrategiesListSharedWithMeArgs({
  ConvexOptional<bool> includeAgentTypes = const ConvexOptional.absent(),
}) => ConvexObject({
  if (includeAgentTypes.isPresent)
    'includeAgentTypes': ConvexBoolean(includeAgentTypes.value),
});

List<StrategiesListForFolderResultItem> decodeStrategiesListSharedWithMeResult(
  ConvexValue value,
) => _decodeArray(value, 'strategies.js:listSharedWithMe.returns').value.indexed
    .map(
      (entry) => StrategiesListForFolderResultItem.decode(
        entry.$2,
        _indexPath('strategies.js:listSharedWithMe.returns', entry.$1),
      ),
    )
    .toList(growable: false);

ConvexObject encodeStrategiesListTrashedArgs({
  ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
}) => ConvexObject({
  if (folderPublicId.isPresent)
    'folderPublicId': ConvexString(folderPublicId.value),
});

List<StrategiesListTrashedResultItem> decodeStrategiesListTrashedResult(
  ConvexValue value,
) => _decodeArray(value, 'strategies.js:listTrashed.returns').value.indexed
    .map(
      (entry) => StrategiesListTrashedResultItem.decode(
        entry.$2,
        _indexPath('strategies.js:listTrashed.returns', entry.$1),
      ),
    )
    .toList(growable: false);

ConvexObject encodeStrategiesMoveArgs({
  required double clientProtocolVersion,
  required double expectedRevision,
  ConvexOptional<String> folderPublicId = const ConvexOptional.absent(),
  required String strategyPublicId,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'strategies.js:move.args.clientProtocolVersion',
  ),
  'expectedRevision': _encodeNumber(
    expectedRevision,
    'strategies.js:move.args.expectedRevision',
  ),
  if (folderPublicId.isPresent)
    'folderPublicId': ConvexString(folderPublicId.value),
  'strategyPublicId': ConvexString(strategyPublicId),
});

ConvexValue decodeStrategiesMoveResult(ConvexValue value) =>
    _decodeRaw(value, 'strategies.js:move.returns', _validatePagesAddResult);

ConvexObject encodeStrategiesRestoreArgs({
  required double clientProtocolVersion,
  required String strategyPublicId,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'strategies.js:restore.args.clientProtocolVersion',
  ),
  'strategyPublicId': ConvexString(strategyPublicId),
});

ConvexValue decodeStrategiesRestoreResult(ConvexValue value) => _decodeRaw(
  value,
  'strategies.js:restore.returns',
  _validateStrategiesRestoreResult,
);

ConvexObject encodeStrategiesUpdateArgs({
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
}) => ConvexObject({
  if (clearThemeOverridePalette.isPresent)
    'clearThemeOverridePalette': ConvexBoolean(clearThemeOverridePalette.value),
  if (clearThemeProfileId.isPresent)
    'clearThemeProfileId': ConvexBoolean(clearThemeProfileId.value),
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'strategies.js:update.args.clientProtocolVersion',
  ),
  'expectedRevision': _encodeNumber(
    expectedRevision,
    'strategies.js:update.args.expectedRevision',
  ),
  if (mapData.isPresent) 'mapData': ConvexString(mapData.value),
  if (name.isPresent) 'name': ConvexString(name.value),
  'strategyPublicId': ConvexString(strategyPublicId),
  if (themeOverridePalette.isPresent)
    'themeOverridePalette': themeOverridePalette.value.encode(
      'strategies.js:update.args.themeOverridePalette',
    ),
  if (themeProfileId.isPresent)
    'themeProfileId': ConvexString(themeProfileId.value),
});

ConvexValue decodeStrategiesUpdateResult(ConvexValue value) =>
    _decodeRaw(value, 'strategies.js:update.returns', _validatePagesAddResult);

ConvexObject encodeStrategyGetFullSnapshotArgs({
  ConvexOptional<bool> acceptsPictureIds = const ConvexOptional.absent(),
  ConvexOptional<bool> acceptsTrashedPagesLeftOut =
      const ConvexOptional.absent(),
  required double clientProtocolVersion,
  ConvexOptional<double> elementFieldLevel = const ConvexOptional.absent(),
  ConvexOptional<bool> includeContentVersion = const ConvexOptional.absent(),
  ConvexOptional<String> shareToken = const ConvexOptional.absent(),
  required String strategyPublicId,
}) => ConvexObject({
  if (acceptsPictureIds.isPresent)
    'acceptsPictureIds': ConvexBoolean(acceptsPictureIds.value),
  if (acceptsTrashedPagesLeftOut.isPresent)
    'acceptsTrashedPagesLeftOut': ConvexBoolean(
      acceptsTrashedPagesLeftOut.value,
    ),
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'strategy.js:getFullSnapshot.args.clientProtocolVersion',
  ),
  if (elementFieldLevel.isPresent)
    'elementFieldLevel': _encodeNumber(
      elementFieldLevel.value,
      'strategy.js:getFullSnapshot.args.elementFieldLevel',
    ),
  if (includeContentVersion.isPresent)
    'includeContentVersion': ConvexBoolean(includeContentVersion.value),
  if (shareToken.isPresent) 'shareToken': ConvexString(shareToken.value),
  'strategyPublicId': ConvexString(strategyPublicId),
});

StrategyGetFullSnapshotResult decodeStrategyGetFullSnapshotResult(
  ConvexValue value,
) => StrategyGetFullSnapshotResult.decode(
  value,
  'strategy.js:getFullSnapshot.returns',
);

ConvexObject encodeStrategyGetPageListArgs({
  ConvexOptional<String> accountSubject = const ConvexOptional.absent(),
  required double clientProtocolVersion,
  ConvexOptional<bool> includeTrashed = const ConvexOptional.absent(),
  ConvexOptional<String> shareToken = const ConvexOptional.absent(),
  required String strategyPublicId,
}) => ConvexObject({
  if (accountSubject.isPresent)
    'accountSubject': ConvexString(accountSubject.value),
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'strategy.js:getPageList.args.clientProtocolVersion',
  ),
  if (includeTrashed.isPresent)
    'includeTrashed': ConvexBoolean(includeTrashed.value),
  if (shareToken.isPresent) 'shareToken': ConvexString(shareToken.value),
  'strategyPublicId': ConvexString(strategyPublicId),
});

StrategyGetPageListResult decodeStrategyGetPageListResult(ConvexValue value) =>
    StrategyGetPageListResult.decode(value, 'strategy.js:getPageList.returns');

ConvexObject encodeStrategyGetShellArgs({
  required double clientProtocolVersion,
  ConvexOptional<String> shareToken = const ConvexOptional.absent(),
  required String strategyPublicId,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'strategy.js:getShell.args.clientProtocolVersion',
  ),
  if (shareToken.isPresent) 'shareToken': ConvexString(shareToken.value),
  'strategyPublicId': ConvexString(strategyPublicId),
});

StrategyGetShellResult decodeStrategyGetShellResult(ConvexValue value) =>
    StrategyGetShellResult.decode(value, 'strategy.js:getShell.returns');

ConvexObject encodeStrategyListContentVersionsArgs({
  required double clientProtocolVersion,
  required List<String> strategyPublicIds,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'strategy.js:listContentVersions.args.clientProtocolVersion',
  ),
  'strategyPublicIds': ConvexArray(
    strategyPublicIds.indexed
        .map((entry) => ConvexString(entry.$2))
        .toList(growable: false),
  ),
});

List<StrategyListContentVersionsResultItem>
decodeStrategyListContentVersionsResult(ConvexValue value) =>
    _decodeArray(value, 'strategy.js:listContentVersions.returns').value.indexed
        .map(
          (entry) => StrategyListContentVersionsResultItem.decode(
            entry.$2,
            _indexPath('strategy.js:listContentVersions.returns', entry.$1),
          ),
        )
        .toList(growable: false);

ConvexObject encodeUsersEnsureCurrentUserArgs({
  required double clientProtocolVersion,
}) => ConvexObject({
  'clientProtocolVersion': _encodeNumber(
    clientProtocolVersion,
    'users.js:ensureCurrentUser.args.clientProtocolVersion',
  ),
});

CommunityReportResult decodeUsersEnsureCurrentUserResult(ConvexValue value) =>
    CommunityReportResult.decode(value, 'users.js:ensureCurrentUser.returns');

ConvexObject encodeUsersMeArgs() => ConvexObject({});

UsersMeResult? decodeUsersMeResult(ConvexValue value) => (value) is ConvexNull
    ? null
    : UsersMeResult.decode(value, 'users.js:me.returns');
