import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/widgets/loading_spinner.dart';

class StorePageLoading extends ConsumerWidget {
  const StorePageLoading({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notRead = ref.watch(storePageNotReadProvider);
    final shown = ref.watch(
      strategyPageSessionProvider.select((session) => session.activePageId),
    );
    if (notRead == null || notRead.pagePublicId != shown) {
      return const SizedBox.shrink();
    }
    const theme = Settings.tacticalVioletTheme;
    return Center(
      child: Container(
        key: const ValueKey('store-page-loading'),
        constraints: const BoxConstraints(maxWidth: 360),
        margin: const EdgeInsets.all(16),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: theme.card,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: theme.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!notRead.needsConnection) ...[
              const SizedBox.square(
                dimension: 16,
                child: LoadingSpinner(strokeWidth: 2),
              ),
              const SizedBox(width: 10),
            ],
            Flexible(
              child: Text(
                notRead.needsConnection
                    ? context.l10n.storePageNeedsConnection
                    : context.l10n.storePageLoading,
                softWrap: true,
                style: TextStyle(
                  fontSize: 14,
                  color: theme.mutedForeground,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
