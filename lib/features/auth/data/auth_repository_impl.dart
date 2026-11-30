import '../../../core/network/http_service.dart';
import '../../../core/utils/json_utils.dart';
import '../domain/auth_repository.dart';
import '../domain/magic_link_session.dart';
import 'auth_dtos.dart';

/// HTTP implementation of [AuthRepository]. Session cookies are persisted in
/// secure storage by [HttpService]'s cookie jar.
class AuthRepositoryImpl implements AuthRepository {
  AuthRepositoryImpl(this._http);
  final HttpService _http;

  @override
  Future<MagicLinkSession> verifyMagicLink(String token) async {
    final raw = await _http.get('/auth/verify', query: {'token': token});
    final session =
        MagicLinkSessionDto.fromJson(JsonUtils.asMap(raw)).toEntity();
    if (session.accessToken != null && session.accessToken!.isNotEmpty) {
      _http.setBearerToken(session.accessToken);
    }
    return session;
  }

  @override
  Future<VerifyCodeResult> verifyCode(String code) async {
    final raw = await _http.post(
      '/auth/verify-code',
      body: {'code': code.trim().toUpperCase()},
    );
    final result = VerifyCodeResultDto.fromJson(JsonUtils.asMap(raw)).toEntity();
    final accessToken = result.session.accessToken;
    if (accessToken != null && accessToken.isNotEmpty) {
      _http.setBearerToken(accessToken);
    }
    return result;
  }

  @override
  Future<String> resendMagicLink({
    required String email,
    required String filmId,
  }) async {
    final raw = await _http.post(
      '/auth/resend-magic-link',
      body: {
        'email': email.trim().toLowerCase(),
        'filmId': filmId,
      },
    );
    return JsonUtils.string(
      JsonUtils.asMap(raw),
      ['message'],
      fallback: 'A fresh access link is on its way to your inbox.',
    );
  }

  @override
  Future<void> signOut() async {
    try {
      await _http.post('/auth/logout');
    } catch (_) {
      // Local session must be wiped even if network fails or server session expired.
    } finally {
      await _http.clearSession();
    }
  }
}
