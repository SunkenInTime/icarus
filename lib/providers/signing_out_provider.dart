import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/providers/auth_provider.dart';

/// Whether the account is being signed out: from the moment the user confirms
/// until the sign-out is done or has failed. No cloud strategy opens
/// meanwhile, since it would be the account's that is leaving. Local
/// strategies are not the account's, and open and edit as always.
final signingOutProvider = NotifierProvider<SigningOut, bool>(SigningOut.new);

class SigningOut extends Notifier<bool> {
  Completer<void>? _over;

  /// Completes once no sign-out is running.
  Future<void> get over => _over?.future ?? Future.value();

  @override
  bool build() {
    // Supabase reports the sign-out before its request finishes, and the user
    // can sign in again meanwhile. The new session has nothing to wait for.
    ref.listen(authProvider.select((auth) => auth.isAuthenticated), (_, now) {
      if (now) end();
    });
    return false;
  }

  void begin() {
    _over ??= Completer<void>();
    state = true;
  }

  void end() {
    state = false;
    _over?.complete();
    _over = null;
  }
}
