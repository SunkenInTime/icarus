import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/live_watch.dart';

final class StorePageNotRead {
  const StorePageNotRead(
    this.pagePublicId, {
    required this.needsConnection,
    this.oldWorkToMove = false,
  });

  final String? pagePublicId;
  final bool needsConnection;
  final bool oldWorkToMove;

  @override
  bool operator ==(Object other) =>
      other is StorePageNotRead &&
      other.pagePublicId == pagePublicId &&
      other.needsConnection == needsConnection &&
      other.oldWorkToMove == oldWorkToMove;

  @override
  int get hashCode => Object.hash(pagePublicId, needsConnection, oldWorkToMove);
}

sealed class EditorOutcome {
  const EditorOutcome(this.stackTrace);

  final StackTrace stackTrace;
}

final class AccessLost extends EditorOutcome {
  const AccessLost(this.strategyPublicId, super.stackTrace);

  final String strategyPublicId;
}

final class NotKeptOffline extends EditorOutcome {
  const NotKeptOffline(this.strategyPublicId, super.stackTrace);

  final String strategyPublicId;
}

final class ReadFailed extends EditorOutcome {
  const ReadFailed(this.error, super.stackTrace);

  final Object error;
}

abstract interface class EditorDrawHost {
  Ref get ref;

  AsyncValue<RemoteEditorSnapshot?> get drawn;

  void loading(EditorDrawSource from);

  void draw(EditorDrawSource from, RemoteEditorSnapshot? snapshot);

  void tell(EditorDrawSource from, EditorOutcome outcome);

  void signInNeeded(
    Object error,
    StackTrace? stackTrace, {
    required String source,
  });

  bool updateRequired(Object error);

  void reconcilePageMedia(String? strategyPublicId, RemotePageSnapshot page);

  void listening(EditorDrawSource from, LiveWatchState<String> state);

  void listeningToStrategy(
    EditorDrawSource from,
    LiveWatchState<String> state,
  );

  void notRead(StorePageNotRead? notRead);
}

abstract interface class EditorDrawSource {
  String? get strategyPublicId;

  String? get pagePublicId;

  Future<void> watch();

  Future<RemotePageSnapshot> fetchPage(String pagePublicId);

  Future<RemotePageSnapshot?> setActivePage(
    String? pagePublicId, {
    RemotePageSnapshot? fetched,
  });

  void showFetchedPage(RemotePageSnapshot fetched);

  Future<void> watchShownPage();

  Future<void> refresh();

  Future<void> showRestoredPage(String pagePublicId);

  void upgradeCleared();

  void incidentCleared();

  void offlineChanged({required bool? before, required bool now});

  void close();
}
