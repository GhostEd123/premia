import '../../../core/utils/json_utils.dart';
import '../../films/data/film_dto.dart';
import '../../parties/domain/party_guest.dart';
import '../domain/auth_repository.dart';
import '../domain/magic_link_session.dart';

/// Wire shape of the magic-link verification response.
class MagicLinkSessionDto {
  const MagicLinkSessionDto({
    required this.userId,
    required this.claimedTicketId,
    required this.ticketType,
    this.filmId,
    this.accessToken,
    this.isHost = true,
  });

  factory MagicLinkSessionDto.fromJson(Map<String, dynamic> json) =>
      MagicLinkSessionDto(
        userId: JsonUtils.string(json, ['userId', 'user_id']),
        claimedTicketId: JsonUtils.string(json, ['claimedTicketId']),
        ticketType: JsonUtils.string(json, ['ticketType']),
        filmId: JsonUtils.stringOrNull(json, ['filmId', 'film_id']),
        accessToken: JsonUtils.stringOrNull(json, ['accessToken', 'token']),
        isHost: json['isHost'] is bool ? json['isHost'] as bool : true,
      );

  final String userId;
  final String claimedTicketId;
  final String ticketType;
  final String? filmId;
  final String? accessToken;
  final bool isHost;

  MagicLinkSession toEntity() => MagicLinkSession(
        userId: userId,
        claimedTicketId: claimedTicketId,
        ticketType: ticketType,
        filmId: filmId,
        accessToken: accessToken,
        isHost: isHost,
      );
}

/// Wire shape of `POST /api/auth/verify-code`.
class VerifyCodeResultDto {
  const VerifyCodeResultDto(this._json);

  factory VerifyCodeResultDto.fromJson(Map<String, dynamic> json) =>
      VerifyCodeResultDto(json);

  final Map<String, dynamic> _json;

  VerifyCodeResult toEntity() {
    final type = JsonUtils.string(_json, ['type'], fallback: 'ticket');
    final isGuest = type == 'watch_party';
    final rawFilm = _json['film'];
    final film = rawFilm is Map
        ? FilmDto.fromJson(Map<String, dynamic>.from(rawFilm)).toEntity()
        : null;

    final userId = JsonUtils.string(
      _json,
      ['userId', 'user_id'],
      fallback: JsonUtils.string(_json, ['guestName'], fallback: 'guest'),
    );
    final accessToken = JsonUtils.stringOrNull(_json, ['accessToken', 'token']);
    final filmId =
        JsonUtils.stringOrNull(_json, ['filmId', 'film_id']) ?? film?.id;

    final session = isGuest
        ? MagicLinkSession(
            userId: userId,
            claimedTicketId: '',
            ticketType: JsonUtils.string(
              _json,
              ['ticketType'],
              fallback: 'bundle_4',
            ),
            filmId: filmId,
            accessToken: accessToken,
            isHost: _json['isHost'] is bool ? _json['isHost'] as bool : false,
            inviteToken: JsonUtils.stringOrNull(_json, ['inviteToken']),
            partyId: JsonUtils.stringOrNull(_json, ['partyId']),
          )
        : MagicLinkSession(
            userId: userId,
            claimedTicketId: JsonUtils.string(_json, ['claimedTicketId']),
            ticketType: JsonUtils.string(
              _json,
              ['ticketType'],
              fallback: 'single',
            ),
            filmId: filmId,
            accessToken: accessToken,
            isHost: _json['isHost'] is bool ? _json['isHost'] as bool : true,
          );

    final rawGuests = _json['guests'];
    final guests = rawGuests is List
        ? rawGuests.whereType<Map>().map((g) {
            final map = Map<String, dynamic>.from(g);
            return PartyGuest(
              name: JsonUtils.string(map, ['name'], fallback: 'Guest'),
              email: JsonUtils.string(map, ['email']),
              status: PartyGuestStatus.fromApi(
                JsonUtils.stringOrNull(map, ['status']),
              ),
              invitedAt:
                  JsonUtils.dateTime(map, ['invitedAt']) ?? DateTime.now(),
              joinedAt: JsonUtils.dateTime(map, ['joinedAt']),
            );
          }).toList()
        : const <PartyGuest>[];

    return VerifyCodeResult(
      type: type,
      session: session,
      socketToken: JsonUtils.stringOrNull(_json, ['socketToken']),
      partyStatus: JsonUtils.stringOrNull(_json, ['status']),
      guestName: JsonUtils.stringOrNull(_json, ['guestName']),
      hostOnline:
          _json['hostOnline'] is bool ? _json['hostOnline'] as bool : true,
      hostUserId: JsonUtils.stringOrNull(_json, ['hostUserId']),
      guests: guests,
      film: film,
    );
  }
}
