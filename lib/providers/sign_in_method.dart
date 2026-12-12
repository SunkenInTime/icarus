import 'package:icarus/providers/auth_provider.dart';

enum SignInMethod { discord, email }

extension AppAuthSignInMethod on AppAuthState {
  SignInMethod? get signInMethod =>
      SignInMethod.values.asNameMap()[user?.appMetadata['provider']];
}
