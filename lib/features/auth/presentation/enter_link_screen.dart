import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/routing/route_paths.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/validators.dart';
import '../../../core/widgets/app_button.dart';
import '../../parties/application/watch_party_notifier.dart';
import '../../parties/domain/watch_party.dart';
import '../application/auth_notifier.dart';

/// Lets a ticket holder or watch-party guest verify their access code (default)
/// or emailed magic link (`/auth/verify?token=...` / `?inviteToken=...`).
class EnterLinkScreen extends ConsumerStatefulWidget {
  const EnterLinkScreen({this.initialToken, super.key});

  final String? initialToken;

  @override
  ConsumerState<EnterLinkScreen> createState() => _EnterLinkScreenState();
}

class _EnterLinkScreenState extends ConsumerState<EnterLinkScreen> {
  final TextEditingController _input = TextEditingController();
  String? _inputError;
  bool _useCode = true;

  @override
  void initState() {
    super.initState();
    final token = widget.initialToken;
    if (token != null && token.isNotEmpty) {
      _useCode = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(authNotifierProvider.notifier).verifyMagicLink(token);
      });
    }
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _toggleInputMode() {
    setState(() {
      _useCode = !_useCode;
      _input.clear();
      _inputError = null;
    });
  }

  Future<void> _submit() async {
    final raw = _input.text.trim();
    final authNotifier = ref.read(authNotifierProvider.notifier);
    final watchPartyNotifier = ref.read(watchPartyNotifierProvider.notifier);

    if (raw.isEmpty) {
      setState(
        () => _inputError = _useCode
            ? 'Enter the access code from your email.'
            : 'Paste the link from your email.',
      );
      return;
    }

    // 1. If a guest invite link was pasted (in either mode), route via join-lobby
    final inviteToken = Validators.inviteTokenFromUrl(raw);
    if (inviteToken != null) {
      setState(() => _inputError = null);
      final lobby = await watchPartyNotifier.joinGuestLobby(inviteToken);
      if (lobby != null) {
        authNotifier.setGuestSession(
          inviteToken: inviteToken,
          partyId: lobby.partyId,
          userId: lobby.userId,
          filmId: lobby.filmId,
          accessToken: lobby.accessToken,
          guestName: lobby.hostName,
          isHost: lobby.isHost,
        );
        if (mounted) {
          context.go(RoutePaths.lobby, extra: lobby.film);
        }
      } else if (mounted) {
        setState(
          () => _inputError =
              ref.read(watchPartyNotifierProvider).inviteError ??
              'Could not join watch party lobby.',
        );
      }
      return;
    }

    // 2. If in "Use Code" mode (and user didn't paste a full URL), call POST /api/auth/verify-code
    final looksLikeUrl = raw.startsWith('http://') ||
        raw.startsWith('https://') ||
        raw.contains('token=');
    if (_useCode && !looksLikeUrl) {
      setState(() => _inputError = null);
      final result = await authNotifier.verifyCode(raw);
      if (result != null) {
        if (result.isWatchPartyGuest) {
          final session = result.session;
          await watchPartyNotifier.applyVerifiedGuestParty(
            WatchParty(
              partyId: session.partyId ?? '',
              hostName: result.guestName ?? 'Guest',
              filmId: session.filmId ?? result.film?.id ?? '',
              status: result.partyStatus ?? 'waiting',
              userId: session.userId,
              isHost: false,
              hostUserId: result.hostUserId,
              hostOnline: result.hostOnline,
              guests: result.guests,
              socketToken: result.socketToken,
              accessToken: session.accessToken,
              inviteToken: session.inviteToken,
              film: result.film,
            ),
          );
          if (mounted) {
            context.go(RoutePaths.lobby, extra: result.film);
          }
        } else if (mounted) {
          context.go(RoutePaths.marquee);
        }
      }
      return;
    }

    // 3. Link verification mode (`GET /api/auth/verify?token=...`)
    final token = Validators.magicLinkToken(raw);
    setState(
      () => _inputError = token == null
          ? 'Paste the link from your email.'
          : null,
    );
    if (token != null) {
      await authNotifier.verifyMagicLink(token);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authNotifierProvider, (prev, next) {
      if (next.isAuthenticated && prev?.isAuthenticated != true) {
        if (next.magicLinkSession?.isHost == false) {
          return;
        }
        context.go(RoutePaths.marquee);
      }
    });
    final auth = ref.watch(authNotifierProvider);
    final isJoiningLobby =
        ref.watch(watchPartyNotifierProvider.select((s) => s.isSubmittingInvite));

    return Scaffold(
      appBar: AppBar(backgroundColor: Colors.transparent),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text(
              _useCode ? 'Enter your ticket code' : 'Open your ticket link',
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              _useCode
                  ? 'Enter the access code from your ticket or invite email to unlock your premiere.'
                  : 'Paste the link from your ticket email to unlock your premiere.',
              style: const TextStyle(
                color: AppColors.textSecondary,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 18),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _useCode ? 'Ticket Code' : 'Ticket Link',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: _toggleInputMode,
                  child: Text(
                    _useCode ? 'Use Link' : 'Use Code',
                    style: const TextStyle(
                      color: AppColors.primary,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _input,
              keyboardType: _useCode ? TextInputType.text : TextInputType.url,
              textCapitalization: _useCode
                  ? TextCapitalization.characters
                  : TextCapitalization.none,
              autocorrect: false,
              decoration: InputDecoration(
                hintText: _useCode ? 'K7M9-4P2W' : 'https://…',
                errorText: _inputError,
              ),
            ),
            if (_inputError != null || auth.error != null) ...[
              const SizedBox(height: 12),
              Text(
                (_inputError ?? auth.error)!,
                style: const TextStyle(color: AppColors.primary),
              ),
              if ((_inputError ?? auth.error ?? '')
                      .toLowerCase()
                      .contains('ended') ||
                  (_inputError ?? auth.error ?? '')
                      .toLowerCase()
                      .contains('expired') ||
                  Validators.inviteTokenFromUrl(_input.text) != null) ...[
                const SizedBox(height: 12),
                AppButton(
                  label: 'Close',
                  style: AppButtonStyle.outline,
                  onPressed: () => context.go(RoutePaths.marquee),
                ),
              ],
            ],
            const SizedBox(height: 24),
            AppButton(
              label: 'Verify',
              isLoading: auth.isLoading || isJoiningLobby,
              onPressed: _submit,
            ),
            const SizedBox(height: 16),
            Center(
              child: TextButton(
                onPressed: () => _showResendModal(context),
                child: const Text(
                  'Didn’t receive your ticket link? Resend',
                  style: TextStyle(
                    color: AppColors.primary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Links expire after 10 minutes and work once.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }

  void _showResendModal(BuildContext context) {
    final emailCtrl = TextEditingController();
    final filmIdCtrl = TextEditingController();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Consumer(
        builder: (ctx, ref, _) {
          final authState = ref.watch(authNotifierProvider);
          return Padding(
            padding: EdgeInsets.fromLTRB(
              24,
              24,
              24,
              24 + MediaQuery.viewInsetsOf(ctx).bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Resend Ticket Link',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Enter your purchase email and film ID to get a fresh access link.',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: emailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    hintText: 'Email used during purchase',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: filmIdCtrl,
                  decoration: const InputDecoration(
                    hintText: 'Film ID (optional if now-showing)',
                  ),
                ),
                if (authState.resendSuccessMessage != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    authState.resendSuccessMessage!,
                    style: const TextStyle(color: Colors.green, fontSize: 13),
                  ),
                ],
                if (authState.error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    authState.error!,
                    style: const TextStyle(
                      color: AppColors.primary,
                      fontSize: 13,
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                AppButton(
                  label: 'Send Fresh Link',
                  isLoading: authState.isResending,
                  onPressed: () {
                    if (emailCtrl.text.trim().isNotEmpty) {
                      ref
                          .read(authNotifierProvider.notifier)
                          .resendMagicLink(
                            email: emailCtrl.text.trim(),
                            filmId: filmIdCtrl.text.trim(),
                          );
                    }
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
