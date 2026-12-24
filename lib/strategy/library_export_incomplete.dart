import 'package:icarus/collab/convex_client.dart' show isConvexServerFailure;
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/strategy_page.dart';

class LibraryExportIncomplete implements Exception {
  LibraryExportIncomplete.cloudUnanswered(AppLocalizations l10n, {this.cause})
      : userMessage = l10n.importExportCloudUnreadable;

  LibraryExportIncomplete.cloudSessionExpired(
    AppLocalizations l10n, {
    this.cause,
  }) : userMessage = l10n.authMsgCloudSessionExpired;

  LibraryExportIncomplete.cloudFailed(AppLocalizations l10n, {this.cause})
      : userMessage = l10n.importExportCloudFailed;

  LibraryExportIncomplete.cloudNotSynced(AppLocalizations l10n)
      : userMessage = l10n.importExportCloudNotSynced,
        cause = null;

  LibraryExportIncomplete.cloudWorkUnreadable(AppLocalizations l10n)
      : userMessage = l10n.importExportCloudWorkUnreadable,
        cause = null;

  LibraryExportIncomplete.cloudChanged(AppLocalizations l10n, {this.cause})
      : userMessage = l10n.importExportCloudChanged;

  LibraryExportIncomplete.strategyUnreadable(
    AppLocalizations l10n,
    String name, {
    this.cause,
  }) : userMessage = l10n.importExportLocalUnreadable(name);

  LibraryExportIncomplete.imageMissing(
    AppLocalizations l10n,
    String name, {
    this.cause,
  }) : userMessage = l10n.importExportCloudImageMissing(name);

  LibraryExportIncomplete.unreadableDrawing(
    AppLocalizations l10n,
    UnreadableDrawing this.cause,
  ) : userMessage = l10n.importExportUnreadableDrawing(
          cause.strategyName,
          cause.pageName,
        );

  static Future<LibraryExportIncomplete> ofFailedRead(
    AppLocalizations l10n,
    Object error, {
    Future<String?> Function()? nameOfStrategy,
  }) async {
    if (isTypedConvexNotFoundError(error)) {
      return LibraryExportIncomplete.cloudChanged(l10n, cause: error);
    }
    if (isTypedConvexUnauthenticatedError(error)) {
      return LibraryExportIncomplete.cloudSessionExpired(l10n, cause: error);
    }
    if (_isUnanswered(error)) {
      return LibraryExportIncomplete.cloudUnanswered(l10n, cause: error);
    }
    final name = await nameOfStrategy?.call();
    return name == null
        ? LibraryExportIncomplete.cloudFailed(l10n, cause: error)
        : LibraryExportIncomplete.strategyUnreadable(l10n, name, cause: error);
  }

  static LibraryExportIncomplete ofStrategyRead(
    AppLocalizations l10n,
    Object error, {
    required String name,
  }) =>
      switch (error) {
        UnreadableDrawing() =>
          LibraryExportIncomplete.unreadableDrawing(l10n, error),
        CloudImagesNotCached() =>
          LibraryExportIncomplete.imageMissing(l10n, name, cause: error),
        _ => LibraryExportIncomplete.strategyUnreadable(
            l10n,
            name,
            cause: error,
          ),
      };

  static bool _isUnanswered(Object error) {
    final thrownWhileDecodingTheAnswer = error is Error;
    return isConvexReadUnanswered(error) &&
        !isConvexServerFailure(error) &&
        !thrownWhileDecodingTheAnswer;
  }

  final String userMessage;
  final Object? cause;

  @override
  String toString() => 'LibraryExportIncomplete($userMessage, cause: $cause)';
}

class CloudImagesNotCached implements Exception {
  const CloudImagesNotCached();

  @override
  String toString() => 'Unable to cache all remote images for export.';
}
