import 'package:icarus/collab/convex_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the Convex WebSocket is connected right now, for code that checks
/// once before sending. It is the latest value of [convexConnectionProvider],
/// so it follows every change; before the stream's first event it asks the
/// client directly. (A snapshot read once and cached would keep whatever it
/// saw first: on web the socket is still opening at startup, so it said
/// offline forever and no edit was ever sent.) Without a client it is false.
final convexConnectionSnapshotProvider = Provider<bool>((ref) {
  return ref.watch(convexConnectionProvider).valueOrNull ??
      ConvexClient.instanceOrNull?.isConnected ??
      false;
});

/// Reactive view of the Convex WebSocket connection, seeded with the current
/// state so watchers don't flash "offline" while the stream warms up.
final convexConnectionProvider = StreamProvider<bool>((ref) async* {
  final client = ConvexClient.instanceOrNull;
  if (client == null) {
    yield false;
    return;
  }
  yield client.isConnected;
  await for (final state in client.connectionState) {
    yield state == WebSocketConnectionState.connected;
  }
});

/// When a connection that was up dropped, until it is back; null while it
/// holds. What was read live matched the server until then.
final cloudDroppedAtProvider =
    NotifierProvider<CloudDroppedAt, DateTime?>(CloudDroppedAt.new);

class CloudDroppedAt extends Notifier<DateTime?> {
  @override
  DateTime? build() {
    ref.listen(convexConnectionProvider, (was, now) {
      if (now.valueOrNull ?? false) {
        state = null;
      } else if (was?.valueOrNull ?? false) {
        state = DateTime.now();
      }
    });
    return null;
  }
}
