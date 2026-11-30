import 'auth_repository.dart';
import 'magic_link_session.dart';

/// Verifies a magic-link token and establishes a ticket-holder session.
class VerifyMagicLink {
  const VerifyMagicLink(this._repository);
  final AuthRepository _repository;

  Future<MagicLinkSession> call(String token) => _repository.verifyMagicLink(token);
}

/// Verifies a short access code (`POST /auth/verify-code`) for a ticket buyer or watch party guest.
class VerifyCode {
  const VerifyCode(this._repository);
  final AuthRepository _repository;

  Future<VerifyCodeResult> call(String code) => _repository.verifyCode(code);
}

/// Requests a fresh access link for an active premiere.
class ResendMagicLink {
  const ResendMagicLink(this._repository);
  final AuthRepository _repository;

  Future<String> call({
    required String email,
    required String filmId,
  }) =>
      _repository.resendMagicLink(email: email, filmId: filmId);
}

/// Invalidates the session on the server and wipes local session cookies.
class SignOut {
  const SignOut(this._repository);
  final AuthRepository _repository;

  Future<void> call() => _repository.signOut();
}
