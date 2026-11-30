import '../../films/domain/film.dart';
import '../../parties/domain/party_guest.dart';
import 'magic_link_session.dart';

/// Result returned by `POST /api/auth/verify-code` (`{ "code": "K7M9-4P2W" }`),
/// which handles both ticket buyers (`type == 'ticket'`) and watch party guests
/// (`type == 'watch_party'`).
class VerifyCodeResult {
  const VerifyCodeResult({
    required this.type,
    required this.session,
    this.socketToken,
    this.partyStatus,
    this.guestName,
    this.hostOnline = true,
    this.hostUserId,
    this.guests = const [],
    this.film,
  });

  /// `'ticket'` or `'watch_party'`.
  final String type;

  /// Authenticated session (`isHost: true` for `'ticket'`, `isHost: false` for `'watch_party'`).
  final MagicLinkSession session;

  final String? socketToken;
  final String? partyStatus;
  final String? guestName;
  final bool hostOnline;
  final String? hostUserId;
  final List<PartyGuest> guests;
  final Film? film;

  bool get isWatchPartyGuest => type == 'watch_party';
}

/// Contract for ticket-holder authentication. Implemented in `data/`.
abstract class AuthRepository {
  /// GET /auth/verify?token=...
  Future<MagicLinkSession> verifyMagicLink(String token);

  /// POST /auth/verify-code — `{ "code": "K7M9-4P2W" }`
  Future<VerifyCodeResult> verifyCode(String code);

  /// POST /auth/resend-magic-link
  Future<String> resendMagicLink({
    required String email,
    required String filmId,
  });

  /// POST /auth/logout and clears local session cookies.
  Future<void> signOut();
}
