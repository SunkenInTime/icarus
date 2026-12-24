import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/providers/auth_provider.dart';

final signingOutProvider = NotifierProvider<SigningOut, bool>(SigningOut.new);

class SigningOut extends Notifier<bool> {
  Completer<void>? _over;

  Future<void> get over => _over?.future ?? Future.value();

  @override
  bool build() {
    ref.listen(authProvider.select((auth) => auth.isAuthenticated),
        (_, signedIn) {
      if (signedIn) end();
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
