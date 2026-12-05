import 'package:icarus/collab/collab_models.dart';

enum ActivePageOverlayEntityType {
  pageDescriptor,
  pageContent,
  element,
  lineup
}

enum EntitySyncKeyKind {
  strategy,
  pageDescriptor,
  pageContent,
  element,
  lineup,
  pageChange
}

class EntitySyncKey {
  const EntitySyncKey._({
    required this.kind,
    required this.pageId,
    required this.entityId,
  });

  const EntitySyncKey.pageDescriptor(String pageId)
      : this._(
          kind: EntitySyncKeyKind.pageDescriptor,
          pageId: pageId,
          entityId: null,
        );

  const EntitySyncKey.pageContent(String pageId)
      : this._(
          kind: EntitySyncKeyKind.pageContent,
          pageId: pageId,
          entityId: null,
        );

  const EntitySyncKey.element(String pageId, String elementId)
      : this._(
          kind: EntitySyncKeyKind.element,
          pageId: pageId,
          entityId: elementId,
        );

  const EntitySyncKey.lineup(String pageId, String lineupId)
      : this._(
          kind: EntitySyncKeyKind.lineup,
          pageId: pageId,
          entityId: lineupId,
        );

  const EntitySyncKey.strategy()
      : this._(
          kind: EntitySyncKeyKind.strategy,
          pageId: null,
          entityId: null,
        );

  /// One change in a strategy's ordered list of page changes (an add,
  /// rename, delete or reorder; see page_changes.dart), named by
  /// [changeId]. It belongs to the strategy's list of pages, not to a page's
  /// content, so it has no [pageId]: nothing the canvas reconciles for a
  /// page touches it.
  const EntitySyncKey.pageChange(String changeId)
      : this._(
          kind: EntitySyncKeyKind.pageChange,
          pageId: null,
          entityId: changeId,
        );

  static String _encodeEntityKeyPart(String value) =>
      Uri.encodeComponent(value);

  static EntitySyncKey? forStrategyOp(StrategyOp op) => switch (op) {
        StrategyPatchOp() => const EntitySyncKey.strategy(),
        PageAddOp(:final pagePublicId) ||
        PagePatchOp(:final pagePublicId) ||
        PageDeleteOp(:final pagePublicId) ||
        PageReorderOp(:final pagePublicId) ||
        PageRestoreOp(:final pagePublicId) =>
          EntitySyncKey.pageDescriptor(pagePublicId),
        PageSettingsPatchOp(:final pagePublicId) =>
          EntitySyncKey.pageContent(pagePublicId),
        ElementAddOp(:final pagePublicId, :final elementPublicId) ||
        ElementDeleteOp(:final pagePublicId, :final elementPublicId) ||
        ElementReorderOp(:final pagePublicId, :final elementPublicId) =>
          EntitySyncKey.element(pagePublicId, elementPublicId),
        ElementPatchOp(pagePublicId: final pageId?, :final elementPublicId) =>
          EntitySyncKey.element(pageId, elementPublicId),
        ElementPatchOp() => null,
        LineupGroupAddOp(:final pagePublicId, :final lineupPublicId) ||
        LineupGroupDeleteOp(:final pagePublicId, :final lineupPublicId) ||
        LineupGroupReorderOp(:final pagePublicId, :final lineupPublicId) =>
          EntitySyncKey.lineup(pagePublicId, lineupPublicId),
        LineupGroupPatchOp(
          pagePublicId: final pageId?,
          :final lineupPublicId,
        ) =>
          EntitySyncKey.lineup(pageId, lineupPublicId),
        LineupGroupPatchOp() => null,
      };

  final EntitySyncKeyKind kind;
  final String? pageId;
  final String? entityId;

  ActivePageOverlayEntityType? get overlayType {
    return switch (kind) {
      EntitySyncKeyKind.strategy => null,
      EntitySyncKeyKind.pageDescriptor =>
        ActivePageOverlayEntityType.pageDescriptor,
      EntitySyncKeyKind.pageContent => ActivePageOverlayEntityType.pageContent,
      EntitySyncKeyKind.element => ActivePageOverlayEntityType.element,
      EntitySyncKeyKind.lineup => ActivePageOverlayEntityType.lineup,
      EntitySyncKeyKind.pageChange => null,
    };
  }

  @override
  bool operator ==(Object other) {
    return other is EntitySyncKey &&
        kind == other.kind &&
        pageId == other.pageId &&
        entityId == other.entityId;
  }

  @override
  int get hashCode => Object.hash(kind, pageId, entityId);

  @override
  String toString() {
    final encodedPageId = _encodeEntityKeyPart(pageId ?? '');
    final encodedEntityId = _encodeEntityKeyPart(entityId ?? '');
    return switch (kind) {
      EntitySyncKeyKind.strategy => 'strategy',
      EntitySyncKeyKind.pageDescriptor => 'page:$encodedPageId:descriptor',
      EntitySyncKeyKind.pageContent => 'page:$encodedPageId:content',
      EntitySyncKeyKind.element => 'element:$encodedPageId:$encodedEntityId',
      EntitySyncKeyKind.lineup => 'lineup:$encodedPageId:$encodedEntityId',
      EntitySyncKeyKind.pageChange => 'pagechange:$encodedEntityId',
    };
  }
}

class ActivePageOverlayEntry {
  const ActivePageOverlayEntry({
    required this.entityKey,
    required this.entityType,
    required this.desiredPayload,
    required this.desiredSortIndex,
    required this.deletion,
    required this.baseRevision,
    required this.baseDeleted,
    required this.dirtyAt,
  });

  final EntitySyncKey entityKey;
  final ActivePageOverlayEntityType entityType;
  final Object? desiredPayload;
  final int? desiredSortIndex;
  final bool deletion;
  final int? baseRevision;
  final bool baseDeleted;
  final DateTime dirtyAt;

  ActivePageOverlayEntry copyWith({
    Object? desiredPayload,
    int? desiredSortIndex,
    bool? deletion,
    int? baseRevision,
    bool? baseDeleted,
    DateTime? dirtyAt,
  }) {
    return ActivePageOverlayEntry(
      entityKey: entityKey,
      entityType: entityType,
      desiredPayload: desiredPayload ?? this.desiredPayload,
      desiredSortIndex: desiredSortIndex ?? this.desiredSortIndex,
      deletion: deletion ?? this.deletion,
      baseRevision: baseRevision ?? this.baseRevision,
      baseDeleted: baseDeleted ?? this.baseDeleted,
      dirtyAt: dirtyAt ?? this.dirtyAt,
    );
  }
}

class ProjectedPageElement {
  const ProjectedPageElement({
    required this.publicId,
    required this.elementType,
    required this.payload,
    required this.sortIndex,
  });

  final String publicId;
  final String elementType;
  final CloudPayload payload;
  final int sortIndex;
}
