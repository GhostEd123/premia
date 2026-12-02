# Project Changelog

All notable changes to the Premia project will be documented in this file.

> **RULE FOR ALL AI AGENTS:** Whenever you modify, add, or refactor code in this repository, you MUST add an entry under the current date (format: `DD/MM/YY`). Each entry must detail:
> 1. **What was added / modified / removed** (files, models, endpoints, widgets).
> 2. **Explanation of the change** (rationale and functional behavior).
> 3. **Impact on the general project** (architectural layering, dependencies, security, data flows).

---

## [02/12/26] - 2026-12-02

### 1. Fix Guest Infinite Loading After Host Pause/Resume (Eliminate Repeated HLS Decoder Flushes)
- **What Was Added / Modified:**
  - `lib/features/parties/data/parties_repository_impl.dart`:
    - Updated `emitHostPlaybackState` so host resume emits a single `videoAction: play` event (and seek emits a single `videoAction: seek`) instead of firing 3 overlapping events (`videoAction: play`, `videoAction: resume`, `timeUpdate`) simultaneously.
  - `lib/features/playback/presentation/player_screen.dart`:
    - Added `_pendingHostSync` queueing in `_applyHostPlaybackSync` so incoming `pause`/`play`/`seek` events are never dropped while a previous sync is executing.
    - Separated handling of `pause`, `play/resume`, `seek`, and periodic `syncTimestamp` heartbeats:
      - On `play/resume`, resumes directly from already-buffered frames without calling `seekTo` unless drift exceeds `2.5s`, and sets a 5-second post-resume cooldown (`_lastGuestSeekAt`) so periodic heartbeats cannot flush ExoPlayer while it resumes.
      - On periodic `syncTimestamp` heartbeats, skips `seekTo` while `controller.value.isBuffering` or within the 5-second post-seek cooldown, uses smooth `setPlaybackSpeed` micro-adjustments (`0.92x` when slightly ahead, `1.08x` when slightly behind) for drifts between `0.6s` and `3.5s`, and only performs a hard `seekTo` if drift exceeds `3.5s`.
    - Reset playback speed to `1.0x` and resumed playback cleanly when `hostChanged` promotes a guest to the new host.
- **Explanation:**
  - In Android ExoPlayer, calling `seekTo` every 2 seconds on HLS streams flushes the H.264/AAC hardware decoders (`Ignoring stale input buffer done callback`) before the previous segment finishes buffering, trapping the guest in an infinite loading state after host pause/resume until the host exited. Eliminating duplicate resume bursts, respecting buffering/cooldown windows, and using playback-speed micro-sync resolves the infinite loading loop completely.
- **General Project Impact:**
  - Makes host pause, resume, seek, and continuous watch-party playback smooth and buffer-free on Android/iOS HLS players.

---

## [30/11/26] - 2026-11-30

### 1. Restore Strict Host-Only Pause/Play Controls, Fix Guest Username Resolution & Lock Guest Timestamp to Host
- **What Was Added / Modified:**
  - **Strict Guest vs Host Role Detection (`player_screen.dart`, `lobby_screen.dart`, `playback_repository_impl.dart`, `parties_repository_impl.dart`, `watch_party_notifier.dart`):**
    - Fixed `PlaybackAuthorizationDto.fromJson` to default `isHost` to `!request.isGuest` (instead of unconditionally defaulting to `true` when the backend omits `isHost` on guest playback authorization).
    - Removed the auto-promotion block in `PlayerScreen._startPlayback` that was setting `_promotedToHost = true` whenever `auth.isHost` defaulted to `true`, and restored `_isGuest` to check `widget.inviteToken`, `session.inviteToken`, and `!session.isHost` first so guests never see active Pause/Play/Seek controls unless an explicit `hostChanged` Socket.IO event promotes their `userId`.
    - Fixed `LobbyScreen` `isHost` check back to `(session?.isHost ?? true) && party.isHost` and preserved `state.party.isHost` in `WatchPartyNotifier.fetchLobby` so guests are never flipped to `isHost: true` when `GET /api/parties/lobby` omits `isHost`.
  - **Guest Username Resolution on Quick Messages & Reactions (`parties_repository_impl.dart`, `watch_party_notifier.dart`):**
    - Passed `userId` alongside `username` on `incomingQuickMessages` and `incomingReactions`, and added `_resolveSenderUsername` in `WatchPartyNotifier` so if the backend emits `"username": "Host"` for a guest message/reaction (`senderUserId != hostUserId`), it resolves the guest's real name from `state.party.guests`.
  - **Guest Timestamp Locked to Host (Never Ahead of Host) (`player_screen.dart`):**
    - Stopped adding `setupLag` to the guest's initial seek position in `_startPlayback` (which was pushing guests several seconds ahead of the host), triggered an immediate `pollSync` upon guest playback start, increased the host `timeUpdate` broadcast frequency to every 2 seconds, and tightened `_applyHostPlaybackSync` to snap the guest back whenever the guest is more than `700ms` ahead of the host's timestamp.
- **Explanation:**
  - Fixes the regression where guests were mistakenly treated as hosts (exposing Pause/Play controls), resolves guest usernames when the socket payload defaults `username` to `"Host"`, and keeps guests strictly at the host's playback timestamp without running ahead.
- **General Project Impact:**
  - Restores strict host-only playback control and accurate watch party synchronization.

---

### 2. Fix Swipeable Guest Card Hit-Testing, Resend Pre-Fill ("Resend Magic Link") & Optimistic Delete with Rollback Toast
- **What Was Added / Modified:**
  - `lib/features/parties/presentation/host_party_screen.dart`:
    - Fixed `_SwipeableGuestCard` hit-testing by moving `Transform.translate(offset: Offset(-_dragOffset, 0))` outside the foreground row's `GestureDetector` (previously `AnimatedContainer.transform` only shifted the painted pixels while leaving the `GestureDetector`'s hit box covering the full width, which intercepted taps meant for the revealed **Resend** and **Delete** buttons).
    - Updated **Resend** action (`_startResendEdit`) to populate the **Guest Name** and **Email** text fields with the selected guest's details, focus the input, and change the primary button label from **`"Send Magic Link"`** to **`"Resend Magic Link"`** (remaining enabled even when passes are full, with a `"Cancel edit"` option).
  - `lib/features/parties/application/watch_party_notifier.dart`:
    - Updated `removeGuestInvite(email, {ticketId})` to immediately remove the guest from `state.party.guests` before any network call, then call `DELETE /api/parties/:partyId/invites`: showing a success toast when the endpoint succeeds, or restoring the guest back to the list and showing an error toast if the endpoint fails.
    - Added `resendOrUpdateGuestInvite` so tapping **`"Resend Magic Link"`** either calls `POST /api/parties/:partyId/invites/resend` (if details are unchanged) or replaces the old invite (`DELETE` + `POST /api/parties/invites`) if the host edited the guest's name or email.
- **Explanation:**
  - Fixes the underlying hit-test bug that prevented taps on the revealed Resend and Delete buttons from firing, implements the form pre-fill + `"Resend Magic Link"` button workflow for resending/editing an invite, and ensures Delete immediately removes the guest from the list with rollback on error.
- **General Project Impact:**
  - Makes Watch Party guest management responsive, editable, and resilient to network failures.

---

### 2. Reset Ticket Session & Route to Marquee ("Get a Ticket") When Leaving the Stream
- **What Was Added / Modified:**
  - `lib/features/playback/presentation/player_screen.dart`:
    - Updated `_confirmExit()` so when the user confirms tapping **"Leave"** while streaming, it calls `_closeAfterPremiereEnded()` (which resets the watch party session, clears the authenticated ticket session via `authNotifier.signOut()`, and routes directly to `RoutePaths.marquee`).
- **Explanation:**
  - Ensures that leaving an active premiere stream clears the single-viewing session and redirects the user to the Marquee screen showing the ticket purchase state (`Get a Ticket`) instead of `Start Premier` / `Go to Lobby`.
- **General Project Impact:**
  - Unifies the post-stream exit behavior across both natural stream completion and manual user exit.

---

### 2. Update Marquee & Upcoming Pass Prompt Copy ("Enter the code from your email") and Font Size
- **What Was Added / Modified:**
  - `lib/features/films/presentation/marquee_screen.dart` & `lib/features/films/presentation/upcoming_film_screen.dart`:
    - Updated `_HavePassLink` text from `"Already have a pass? Open the Link in your email."` to **`"Already have a pass? Enter the code from your email."`** (with `"code"` underlined and bolded in white).
    - Increased the font size from `13` to `15` and made the entire text line tappable to navigate to `RoutePaths.enterLink`.
- **Explanation:**
  - Improves legibility and aligns the Marquee call-to-action with the new default code verification flow.
- **General Project Impact:**
  - Guides returning ticket holders and watch party guests directly to enter their emailed access code.

---

### 2. Watch Party Host Transfer (`hostChanged`), Username on Floating Reactions & Code/Link Ticket Verification (`POST /api/auth/verify-code`)
- **What Was Added / Modified:**
  - **Host Transfer (`hostChanged`) & Identity Fields (`userId`, `isHost`, `hostUserId`):**
    - Updated `PlaybackAuthorization`, `PlaybackAuthorizationDto`, `WatchParty`, and `WatchPartyDto` to parse `userId`, `isHost`, and `hostUserId` from `POST /api/playback/authorize`, `POST /api/parties/join-lobby`, and `GET /api/parties/lobby`.
    - Added `HostChangedEvent` (`{ partyId, newHostUserId, newHostName, previousHostUserId }`) and Socket.IO listener for `hostChanged` in `PartiesRepositoryImpl` (`hostChangedEvents` stream) and `WatchPartyNotifier`.
    - Updated `PlayerScreen` and `LobbyScreen` to listen for `hostChangedEvent`: when `newHostUserId == currentUserId`, the client flips local `isHost = true` (`_promotedToHost = true`, `authNotifier.promoteToHost(true)`), cancels the guest sync poller, unlocks host transport controls, and immediately starts emitting `timeUpdate` and `videoAction` as the new host.
  - **Username on Floating Reactions (`receiveReaction`):**
    - Updated `PartiesRepository.incomingReactions` and `PartiesRepositoryImpl` to extract `username` from `receiveReaction` events.
    - Added `username` to `FloatingReaction` in `WatchPartyNotifier` and rendered a compact username badge directly beneath the floating emoji in `_FloatingReactionItem` (`watch_party_overlay.dart`).
  - **Ticket & Watch Party Code Verification (`POST /api/auth/verify-code`) & "Use Link" / "Use Code" Toggle (`EnterLinkScreen`):**
    - Added `VerifyCodeResult`, `VerifyCodeResultDto`, `AuthRepository.verifyCode(String code)`, `VerifyCode` use case, and `AuthNotifier.verifyCode(String code)` calling `POST /api/auth/verify-code` with `{ "code": "K7M9-4P2W" }`.
    - Handled both `type == "ticket"` (sets `accessToken` Bearer header, stores ticket session, routes to `RoutePaths.marquee`) and `type == "watch_party"` (sets `accessToken` Bearer header, stores guest session with `inviteToken`, `socketToken`, `partyId`, `userId`, `guests`, `film`, connects Socket.IO, and routes to `RoutePaths.lobby`).
    - Updated `EnterLinkScreen` to default to **Code** input mode (`hintText: 'K7M9-4P2W'`) with a **"Use Link" / "Use Code"** toggle button positioned at the top-right above the `TextField`.
- **Explanation:**
  - Enables seamless host handoff when the original host leaves a watch party, attributes floating emoji reactions to the sender's username, and allows both ticket buyers and watch party guests to verify access using a short alphanumeric code by default (or toggle to a magic link).
- **General Project Impact:**
  - Keeps watch party streams running uninterrupted even if the initial host disconnects and streamlines mobile ticket/guest verification without requiring users to copy full URLs.

---

## [27/11/26] - 2026-11-27

### 1. Guest List Delete/Resend Endpoints, Trailer Calendar Action, Floating Message Username, 3-Pause Limit Disable, Remove "Jump to Live", Host Resume Sync & Guest "Invite Ended" Close Action
- **What Was Added / Modified:**
  - **Guest List Delete & Resend Endpoints (`lib/features/parties/application/watch_party_notifier.dart`, `lib/features/parties/presentation/host_party_screen.dart`):**
    - Updated `removeGuestInvite(email, {ticketId})` and `resendGuestInvite(email, {ticketId})` to automatically resolve `partyId` via `fetchLobby(ticketId: ticketId)` if `state.party.partyId` is empty, call `DELETE /api/parties/:partyId/invites` and `POST /api/parties/:partyId/invites/resend`, and surface any server error via `inviteError` (reverting optimistic deletion on failure) instead of silently swallowing errors.
  - **Trailer Screen "Add to Calendar" (`lib/features/films/presentation/film_details_sheet.dart`):**
    - Connected the `"Add to Calendar"` button on `FilmDetailsSheet` to `CalendarLauncher.addPremiereToCalendar(...)` so tapping it opens the user's calendar pre-populated with the movie title, description, and premiere schedule.
  - **Username on Floating Quick Messages (`lib/features/parties/domain/parties_repository.dart`, `lib/features/parties/data/parties_repository_impl.dart`, `lib/features/parties/application/watch_party_notifier.dart`, `lib/features/parties/presentation/widgets/watch_party_overlay.dart`):**
    - Extracted `username` from the `receiveQuickMessage` Socket.IO payload (`{type: quick_message, userId: ..., username: ..., text: ..., timestamp: ...}`), stored it on `FloatingMessage.username`, and rendered the sender's username above the message text inside `_FloatingMessageItem`.
  - **Disable Pause Button at `0` Pauses Left & Remove "Jump to Live" (`lib/features/playback/presentation/player_screen.dart`):**
    - Disabled the pause `IconButton` (`onPressed: canTogglePlay ? widget.onTogglePlay : null`, dimmed icon color) and blocked `_togglePlay()` once `pausesRemaining <= 0` while the stream is playing.
    - Removed the `"Jump to Live"` button from `_Controls` on `PlayerScreen`.
  - **Host Resume Sync on Guest End (`lib/features/parties/data/parties_repository_impl.dart`, `lib/features/parties/application/watch_party_notifier.dart`, `lib/features/playback/presentation/player_screen.dart`):**
    - Emits `videoAction: play`, `videoAction: resume`, and `timeUpdate` when the host resumes playback.
    - Updated `syncTimestamp` handling in `PartiesRepositoryImpl` and `pollSync` in `WatchPartyNotifier` so receiving advancing `syncTimestamp` heartbeats or advancing Redis `/sync` timestamps automatically clears `_lastKnownHostPaused = false` and resumes the guest's video player immediately.
  - **Guest "Invite Ended" Close Button (`lib/features/playback/presentation/player_screen.dart`, `lib/features/auth/presentation/enter_link_screen.dart`):**
    - Updated `_Phase.error` on `PlayerScreen` so when a watch party guest encounters an `"Invite ended"` / `"expired"` error, the primary CTA button is **`"Close"`** and routes the user back to `RoutePaths.marquee` (clearing the ended session).
    - Added a **`"Close"`** button on `EnterLinkScreen` when a guest invite link fails with an ended/expired error so the guest can return directly to the Marquee screen.
- **Explanation:**
  - Addresses all 7 Watch Party, Trailer Calendar, Floating Chat Username, Player Controls, Host Resume Sync, and Guest Error Navigation items.
- **General Project Impact:**
  - Improves end-to-end reliability and UX across guest management, trailer actions, watch party chat attribution, playback pause limits, host-to-guest resume synchronization, and error recovery.

---

## [26/11/26] - 2026-11-26

### 1. Remove Native Flutter Logo Launch Screen & Display Custom Premia Splash Immediately on Launch
- **What Was Added / Modified:**
  - `android/app/src/main/res/drawable/transparent_splash_icon.xml` **(NEW)**, `android/app/src/main/res/values-v31/styles.xml` **(NEW)**, & `android/app/src/main/res/values-night-v31/styles.xml` **(NEW)**:
    - Configured Android 12+ (`API 31+`) `android:windowSplashScreenAnimatedIcon` to `@drawable/transparent_splash_icon` and `android:windowSplashScreenBackground` to `@android:color/black`, eliminating the centered default Flutter launcher icon on app launch.
  - `android/app/src/main/res/drawable/splash_screen.png` **(NEW)**, `android/app/src/main/res/drawable/launch_background.xml`, `android/app/src/main/res/drawable-v21/launch_background.xml`, `android/app/src/main/res/values/styles.xml`, & `android/app/src/main/res/values-night/styles.xml`:
    - Embedded the custom Premia splash artwork (`@drawable/splash_screen`) directly into `@drawable/launch_background` for both `LaunchTheme` and `NormalTheme` so the native Android window immediately displays the custom splash screen while the Flutter engine initializes.
  - `ios/Runner/Assets.xcassets/LaunchImage.imageset/` & `ios/Runner/Base.lproj/LaunchScreen.storyboard`:
    - Replaced the placeholder iOS `LaunchImage` with `splash_screen.png` and pinned the `UIImageView` full-screen (`scaleAspectFill`) over a black background in `LaunchScreen.storyboard`.
  - `lib/features/splash/presentation/splash_screen.dart`:
    - Changed `_fadeAnimation` to start at `1.0` (instead of fading in from `0.0` black) with `gaplessPlayback: true` so the handoff from the native launch screen to the animated Flutter `SplashScreen` is completely seamless with zero black flash.
- **Explanation:**
  - Removes the Android 12+ system splash screen's centered Flutter logo and eliminates the initial black gap before `SplashScreen` mounts so the custom Premia splash screen is the very first visual shown upon app launch.
- **General Project Impact:**
  - Delivers a seamless native-to-Flutter launch experience on both Android and iOS without any intermediate Flutter logo or black screen flash.

---

### 2. Native Calendar Event Launcher for Upcoming & Live Premieres
- **What Was Added / Modified:**
  - `lib/core/utils/calendar_launcher.dart` **(NEW)**:
    - Created `CalendarLauncher.addPremiereToCalendar` (accepting `num? durationMinutes` to match `Film.durationMinutes`) which computes the event start and end time:
      - For **upcoming premieres** (`premiereStart > now`), sets the event start time to `premiereStart` and duration to `film.durationMinutes` (defaulting to 120 minutes).
      - For **live premieres** (`premiereStart <= now < premiereEnd`), picks a time within the active premiere window (`now + 30 minutes`, clamped so the film's runtime finishes before `premiereEnd`).
    - Launches the device's native Calendar insert screen on Android (`Intent.ACTION_INSERT` with `CalendarContract.Events.CONTENT_URI`) and falls back to Google Calendar's universal event creation template URL (`https://calendar.google.com/calendar/render?action=TEMPLATE...`) on iOS / web.
  - `android/app/src/main/kotlin/com/example/premia/MainActivity.kt`:
    - Added `"addCalendarEvent"` handler on the `premia/screen_protection` `MethodChannel` to launch `Intent(Intent.ACTION_INSERT)` with `CalendarContract.Events.CONTENT_URI`, pre-populating `TITLE`, `DESCRIPTION`, `EVENT_LOCATION`, `EXTRA_EVENT_BEGIN_TIME`, and `EXTRA_EVENT_END_TIME`.
  - `lib/features/films/presentation/marquee_screen.dart`, `lib/features/films/presentation/upcoming_film_screen.dart`, & `lib/features/parties/presentation/lobby_screen.dart`:
    - Wired `_CalendarIconButton` next to the `"Get a Ticket"` button on `MarqueeScreen` and `UpcomingFilmScreen` (as well as `"Add to Calendar"` on `LobbyScreen`) to invoke `CalendarLauncher.addPremiereToCalendar(...)`.
- **Explanation:**
  - Replaces the placeholder snackbar on the calendar icon button with real navigation to the user's calendar app pre-filled with the movie title, description, and premiere time (or an in-window screening time for live premieres).
- **General Project Impact:**
  - Enables viewers to save upcoming or active premieres directly into their device calendar with one tap.

---

### 2. Route to Marquee Screen & Reset Single-Viewing Session on Premiere Ended "Close"
- **What Was Added / Modified:**
  - `lib/features/parties/application/watch_party_notifier.dart`:
    - Added `resetPartySession()` to disconnect the Watch Party Socket.IO session and reset `WatchPartyState` back to its clean uninitialized state.
  - `lib/features/playback/presentation/player_screen.dart`:
    - Added `_closeAfterPremiereEnded()` which resets the watch party session, signs out/clears the consumed ticket/guest session (`authNotifier.signOut()`), and routes both host and guest directly to `RoutePaths.marquee` (`context.go(RoutePaths.marquee)`).
    - Wired `_Phase.ended` (`"The premiere has ended. Thanks for watching!"`) `onPrimary` ("Close" button) and `onClose` (top-left close icon) to `_closeAfterPremiereEnded`.
- **Explanation:**
  - Ensures that when a premiere ends and the user taps **Close**, both hosts and guests are taken directly to the Marquee screen (instead of popping back to the Lobby) with the consumed ticket session cleared so the Marquee screen shows the ticket purchase CTA (`Get a Ticket`) rather than `Start Premiere` / `Go to Lobby`.
- **General Project Impact:**
  - Enforces the single-viewing ticket lifecycle at the end of playback and prevents users from returning to a finished watch party lobby.

---

### 2. Align Watch Party Playback Sync with Backend `videoAction` / `syncVideo` & `timeUpdate` / `syncTimestamp` Specification
- **What Was Added / Modified:**
  - `lib/features/parties/data/parties_repository_impl.dart`:
    - Aligned host Socket.IO emissions with Section 4 of `PREMIA_BACKEND_CHANGES 2.md` (`src/sockets/watchParty.js`):
      - Emits `videoAction` with `{'action': 'pause' | 'play' | 'seek', 'timestamp': safeTimestamp}` when the host pauses, plays/resumes, or rewinds/seeks (`timestamp > 0` enforced per audit `M12`).
      - Emits `timeUpdate` with `{'timestamp': safeTimestamp}` on periodic host heartbeats while playing.
      - Removed the `__PREMIA_SYNC__` marker over `sendQuickMessage` (because the backend rejects any `sendQuickMessage` not in `ALLOWED_QUICK_MESSAGES` and rate-limits `sendQuickMessage` to 5 per 10s per audit `M11`).
    - Added Socket.IO listeners for:
      - `syncVideo` (`{'action': 'pause' | 'play' | 'seek', 'timestamp': ...}` broadcast by the backend when the host emits `videoAction`).
      - `syncTimestamp` (`{'timestamp': ...}` or number broadcast by the backend when the host emits `timeUpdate` or when `joinParty` completes).
      - `partyEnded` / `hostDisconnected` (pauses/ends the guest stream when the host leaves).
    - Removed the synthetic `partyStarted` -> `PartyPlaybackSync(elapsed, isPaused: false)` emission that was storing `currentTimeSeconds: 0` in `hostPlaybackSync` and causing the guest's `pollSync` / initial sync to repeatedly seek back to `0s` every 3 seconds (causing the 3-second loop).
  - `lib/features/playback/presentation/player_screen.dart`:
    - Eliminated the 3-second guest seek loop by ignoring `currentTimeSeconds <= 0`, increasing periodic `syncTimestamp` drift tolerance to `3000ms` (so HLS keyframe rounding doesn't re-trigger `seekTo` every 3s), while keeping a tight `600ms` snap on explicit `syncVideo` (`pause`, `play`, `seek`) actions.
    - When the host confirms leaving the premiere (`_confirmExit`), broadcasts `videoAction: pause` and disconnects the host socket so guests immediately pause and the backend triggers its host teardown.
- **Explanation:**
  - Fixes the guest repeating the first 3 seconds and not following the host by switching to the exact backend Socket.IO event contract (`videoAction` -> `syncVideo` and `timeUpdate` -> `syncTimestamp`) and eliminating the `timestamp: 0` poll/seek loop.
- **General Project Impact:**
  - Ensures 100% compatibility with `src/sockets/watchParty.js` in `PREMIA_BACKEND_CHANGES 2.md` for pause, resume, rewind/seek, continuous time sync, and host exit.

---

## [25/11/26] - 2026-11-25

### 1. Fix Guest Video Frozen Frame (Duplicate Player Instance) & Harden Host-to-Guest Pause/Seek Sync
- **What Was Added / Modified:**
  - `lib/features/parties/presentation/lobby_screen.dart` & `lib/core/routing/app_router.dart`:
    - Guarded the `partyStartedEvent` listener in `LobbyScreen` with `ModalRoute.of(context)?.isCurrent` so when a guest is already on `PlayerScreen` waiting for the host, `LobbyScreen` does not push a duplicate `PlayerScreen` on top of the active `PlayerScreen` (which created two concurrent ExoPlayer instances decoding the same HLS stream and froze the video texture on a single frame while audio kept playing).
    - Updated `app_router.dart` `/player` route builder to accept either `String` or `Film` in `state.extra`.
  - `lib/features/playback/presentation/player_screen.dart`:
    - Added `_isStartingPlayback` re-entrancy guard and `await previousController.dispose()` before creating a new `VideoPlayerController`.
    - Called `await controller.play()` before the initial `await controller.seekTo(...)` so Android ExoPlayer binds its video surface texture cleanly before seeking to the live offset.
    - Added `_startGuestSyncPoller(effectivePartyId)` as a 3-second fallback poller (`GET /api/parties/:partyId/sync`) whenever Socket.IO sync heartbeats are delayed.
  - `lib/features/parties/data/parties_repository_impl.dart`:
    - Added `_connectingFuture` and `_pendingSocketFrames` queue so Socket.IO events (`joinParty`, `syncPlayback`, `pauseParty`, `resumeParty`, `sendQuickMessage`, `sendReaction`) emitted while the WebSocket handshake is still completing are queued and flushed immediately upon namespace connect (`40{"sid":...}`) instead of being dropped.
    - Expanded `emitHostPlaybackState` to emit all common Socket.IO playback sync event names (`syncPlayback`, `playbackSync`, `updatePlayback`, `pauseParty`, `partyPause`, `playbackPause`, `pausePlayback`, `pause`, `resumeParty`, `partyResume`, `playbackResume`, `resumePlayback`, `play`, `resume`, `seekParty`, `seekPlayback`, `seek`) plus the encoded sync marker and implemented `getPartySyncState(partyId)` for `GET /api/parties/:partyId/sync`.
- **Explanation:**
  - Resolves the guest "audio playing with video frozen on one frame" issue caused by duplicate `PlayerScreen` instances/seek-before-play texture binding on Android, and ensures host pause/resume/time sync events are never dropped during socket connection setup.
- **General Project Impact:**
  - Guarantees a single hardware video decoder instance on the guest device and reliable pause/resume/time synchronization with the host.

---

### 2. Animated Top Toast Notification on Magic Link Invite Success in `HostPartyScreen`
- **What Was Added / Modified:**
  - `lib/features/parties/presentation/host_party_screen.dart`:
    - Replaced bottom `SnackBar` notifications with an animated top-floating `_TopToastBanner` (`OverlayEntry`) that slides and fades in at the top of the screen below the status bar.
    - Styled the magic link invite success toast with `AppColors.primary` (red) background, `Colors.black` text, a circular badge icon (`Icons.mark_email_read_rounded`), rounded `16px` pill corners, drop shadow, and tap-to-dismiss support.
- **Explanation:**
  - Moves magic link invite feedback to an appealing top toast banner so it is immediately visible at eye level above the form without being covered by the on-screen keyboard or bottom safe area.
- **General Project Impact:**
  - Enhances the visual polish and responsiveness of guest invitation actions on `HostPartyScreen`.

---

### 2. Fix Lobby Screen Back Button Navigation for Guests (`context.canPop()`)
- **What Was Added / Modified:**
  - `lib/features/parties/presentation/lobby_screen.dart`:
    - Updated the `SliverAppBar` leading back button `onPressed` callback to check `context.canPop()` and fall back to `context.go(RoutePaths.marquee)` when the route stack has nothing to pop (e.g. when a guest enters the lobby via `context.go(RoutePaths.lobby)` from `EnterLinkScreen`).
- **Explanation:**
  - Prevents the `GoError: There is nothing to pop` exception when a guest taps the back button on `LobbyScreen` and navigates them cleanly back to `MarqueeScreen`.
- **General Project Impact:**
  - Ensures safe back navigation from `LobbyScreen` for both pushed host routes and top-level guest routes.

---

### 2. Real-Time Host-to-Guest Playback Time & Pause Sync + Bi-Directional Quick Messages & Reactions
- **What Was Added / Modified:**
  - `lib/features/parties/domain/watch_party.dart`:
    - Added `PartyPlaybackSync` (`currentTimeSeconds`, `isPaused`, `receivedAt`) representing the host's live movie position and play/pause state.
  - `lib/features/parties/domain/parties_repository.dart` & `lib/features/parties/data/parties_repository_impl.dart`:
    - Updated `sendQuickMessage` to emit `{'partyId': partyId, 'message': text, 'text': text}` and `sendReaction` to emit `{'partyId': partyId, 'reaction': emoji, 'emoji': emoji}` so the backend Socket.IO room handler routes both host and guest messages/reactions across all payload key conventions.
    - Updated `_extractString` in `PartiesRepositoryImpl` to inspect `['message', 'text', 'content', 'msg', 'quickMessage']` and `['reaction', 'emoji', 'icon', 'content']`, as well as nested `data`/`payload` maps or lists.
    - Updated `connectWatchParty` to re-emit `joinParty` (`{'partyId': partyId}`) whenever re-invoked on an open socket, ensuring both host and guest remain joined to the party room upon entering `PlayerScreen`.
    - Added `playbackSyncEvents` stream and `emitHostPlaybackState({required double currentTimeSeconds, required bool isPaused, String action})` which broadcasts dedicated Socket.IO sync events (`syncPlayback`, `pauseParty`, `resumeParty`, `seekParty`) AND a silent encoded sync marker (`__PREMIA_SYNC__:...`) over the room's `sendQuickMessage` relay channel so guests stay locked to the host's playback clock and pause state even if custom sync events aren't forwarded by the server.
  - `lib/features/parties/application/watch_party_notifier.dart`:
    - Subscribed to `playbackSyncEvents` to update `hostPlaybackSync` and `isPaused`.
    - Added echo-suppression (`_lastLocallySentMessage` / `_lastLocallySentReaction` within 900ms) so if the server echoes a sender's message/reaction back to the whole room, the sender does not spawn duplicate floating items.
  - `lib/features/playback/presentation/player_screen.dart`:
    - Compensated initial seek position for the network authorization + HLS manifest initialization latency (`setupLag`) so joining guests don't start several seconds behind the host.
    - Connected Socket.IO in `_startPlayback` using fallback `partyState.party.partyId` and `partyState.party.socketToken` when `/api/playback/authorize` omits `partyId` or `socketToken`, and enabled `showChatAndReactions` whenever a watch party is active.
    - Started a 2-second host playback heartbeat (`_startHostSyncBroadcaster`) plus immediate broadcasts on host pause, resume, and seek.
    - Added `_applyHostPlaybackSync` on the guest side so whenever the host pauses, resumes, seeks, or drifts by >1.5s, the guest player immediately pauses, resumes, or seeks to match the host's exact movie position, and made the guest seek bar/transport controls follow the host ("Synced with Host" / "Paused by Host").
- **Explanation:**
  - Fixes guest messages/reactions not appearing on the host's screen and eliminates playback drift between host and guest by continuously synchronizing the guest's video player position and pause state to the host.
- **General Project Impact:**
  - Ensures all watch party participants watch the exact same frame together, stay paused when the host pauses, and see everyone's floating quick messages and reactions in real time.

---

### 2. Fix Unmounted `ref` Access on Guest Invite Link Verification in `EnterLinkScreen`
- **What Was Added / Modified:**
  - `lib/features/auth/presentation/enter_link_screen.dart`:
    - Captured `authNotifier` (`ref.read(authNotifierProvider.notifier)`) and `watchPartyNotifier` (`ref.read(watchPartyNotifierProvider.notifier)`) synchronously before `await watchPartyNotifier.joinGuestLobby(inviteToken)` in `_submit()`, and guarded post-await UI updates with `if (mounted)`.
    - Updated the `ref.listen(authNotifierProvider, ...)` redirect in `build()` to skip navigating to `RoutePaths.marquee` when `next.magicLinkSession?.isHost == false` (since guest sessions navigate directly to `RoutePaths.lobby`).
    - Wired the `Verify` `AppButton`'s `isLoading` state to `auth.isLoading || isJoiningLobby`.
- **Explanation:**
  - Prevents the Riverpod `Bad state: Using "ref" when a widget is about to or has been unmounted is unsafe` exception when `joinGuestLobby` completes after an async gap, and ensures guest invite links navigate cleanly to `LobbyScreen` instead of being intercepted by the host marquee redirect listener.
- **General Project Impact:**
  - Guarantees safe async provider access and smooth guest entry into the watch party lobby.

---

### 2. Clear Hardcoded Guest List & Default Guest Passes to `1/2`
- **What Was Added / Modified:**
  - `lib/features/parties/domain/watch_party.dart`:
    - Changed default `totalPasses` from `4` to `2` and default `status` to `'not_created'`, so `usedPasses / totalPasses` defaults to `1/2` when `guests` is empty.
  - `lib/features/parties/data/parties_repository_impl.dart`:
    - Updated `WatchPartyDto.toEntity` `fallbackTotalPasses` to `2`.
  - `lib/features/parties/application/watch_party_notifier.dart`:
    - Removed the hardcoded mock guest list (`Joshua OG`, `Sam`, `Mirarosue`) in `WatchPartyNotifier.build()`, initializing `guests: const []` and `totalPasses: 2` (`1/2` passes used).
    - Updated `fetchLobby()` to always assign `guests: lobby.guests` directly from `GET /api/parties/lobby` (even when `status == "not_created"` and `guests: []`).
- **Explanation:**
  - Ensures the guest passes ring and counter display `1/2` by default when `guests` is empty (`maxGuests: 1`, `guests: []`) and that the guest list directly reflects the `guests` array returned by `GET /api/parties/lobby`.
- **General Project Impact:**
  - Eliminates stale mock guest entries so the Lobby and Host Party screens accurately mirror live backend lobby data.

---

### 2. Mobile Bearer Auth, Pre-Premiere Watch Party Lobby APIs, Real-Time Lobby Events, Swipeable Guest Actions & Guest vs Host Flows
- **What Was Added / Modified:**
  - **Mobile Bearer Token Auth (`lib/core/network/http_service.dart`, `lib/features/auth/`):**
    - Added `HttpService.setBearerToken(token)` attaching `Authorization: Bearer <accessToken>` on all host, lobby, and playback calls.
    - Updated `MagicLinkSession` and `MagicLinkSessionDto` to parse `accessToken`, `isHost`, `inviteToken`, and `partyId`, and configured `AuthRepositoryImpl.verifyMagicLink` to set the Bearer token on `HttpService`.
    - Added `Validators.inviteTokenFromUrl` and updated `EnterLinkScreen` to support guest invite links via `POST /api/parties/join-lobby`.
  - **Watch Party Lobby & Guest Management Endpoints (`lib/features/parties/`):**
    - `POST /api/parties/invites`: Implemented `PartiesRepository.sendInvites` and wired `WatchPartyNotifier.inviteGuest`.
    - `DELETE /api/parties/:partyId/invites`: Implemented `PartiesRepository.removeInvite` and `WatchPartyNotifier.removeGuestInvite(email)` to delete an invited guest and free their pass slot.
    - `POST /api/parties/:partyId/invites/resend`: Implemented `PartiesRepository.resendInvite` and `WatchPartyNotifier.resendGuestInvite(email)`.
    - `POST /api/parties/join-lobby`: Implemented `PartiesRepository.joinLobby` returning `{ partyId, status, guestName, hostOnline, guests, accessToken, socketToken, film }` and setting the guest's `Authorization: Bearer <accessToken>`.
    - `GET /api/parties/lobby`: Implemented `PartiesRepository.getLobby` (`?ticketId=<id>` or `?partyId=<id>`) and `WatchPartyNotifier.fetchLobby`.
  - **Real-Time Socket.IO Lobby Events (`lib/features/parties/data/parties_repository_impl.dart`):**
    - Added listeners for `lobbyUpdated` (`Stream<WatchParty> lobbyUpdates`) and `partyStarted` (`Stream<PartyStartedEvent> partyStartedEvents`).
  - **Swipe-Left Guest Card Actions (`lib/features/parties/presentation/host_party_screen.dart`):**
    - Replaced static guest rows with `_SwipeableGuestCard` supporting swipe-left (and tap-to-reveal) action buttons for **Resend** (`Icons.send_outlined`) and **Delete** (`Icons.delete_outline`).
  - **Guest vs Host UI & Waiting-for-Host Dialog (`lobby_screen.dart`, `player_screen.dart`, `playback_notifier.dart`):**
    - On `LobbyScreen`, when the viewer is a guest (`!isHost`), the entire Guest Passes card (`Invite to party` / `See guest list`) is hidden and the primary button displays **`Join Premiere`** instead of **`Start Premiere`**.
    - In `PlaybackNotifier`, handled HTTP `409` (`{ partyStatus: "waiting", partyId }`) when a guest attempts playback before the host starts by transitioning `PlayerScreen` to `_WaitingForHostDialog` (an informatory dialog without action buttons telling the guest to wait for the host to start the premiere) and automatically starting playback as soon as Socket.IO `partyStarted` fires.
- **Explanation:**
  - Implements the complete mobile Bearer token flow, pre-premiere Watch Party invitation CRUD, guest wait-lobby entry, real-time `lobbyUpdated` and `partyStarted` Socket.IO synchronization, swipe-left guest management, and guest waiting dialog.
- **General Project Impact:**
  - Enables hosts and guests to coordinate in the Watch Party lobby before and during a premiere with real-time slot management and automatic stream synchronization.

---

### 2. Dynamic Watch Party Guest Passes (`bundle_2` / `bundle_4`), Button State & Snackbar Styling
- **What Was Added / Modified:**
  - `lib/features/auth/domain/magic_link_session.dart`:
    - Added `totalPasses` getter returning `2` for `'bundle_2'`, `4` for `'bundle_4'`, and `1` for `'single'`.
  - `lib/features/parties/domain/watch_party.dart`:
    - Updated `usedPasses` to start at `1` (counting the host: `(1 + guests.length).clamp(1, totalPasses)`) and `hasPassesRemaining` to `usedPasses < totalPasses`.
  - `lib/features/parties/application/watch_party_notifier.dart`:
    - Retained the initial seeded mock guest list (`Joshua OG`, `Sam`, `Mirarosue`) in `WatchPartyNotifier.build()` until the backend guest-list endpoint is provided.
    - Added `configureForTicket({required String ticketType, String? filmId})` to sync `totalPasses` (`2` or `4`) from the verified `MagicLinkSession`.
  - `lib/features/parties/presentation/lobby_screen.dart`:
    - Synced `WatchPartyNotifier.configureForTicket` with the authenticated `MagicLinkSession`.
    - Updated `_GuestPassesCard` button text to change from **`Invite to party`** to **`See guest list`** once all passes for the ticket have been sent (`!party.hasPassesRemaining`).
  - `lib/features/parties/presentation/host_party_screen.dart`:
    - Synced `WatchPartyNotifier.configureForTicket` on init.
    - Wrapped the disabled **`Send Magic Link`** button (`!party.hasPassesRemaining`) so tapping it when disabled triggers a `SnackBar` informing the user that maximum invites have been reached for that ticket.
    - Styled the magic-link sent success `SnackBar` with a red background (`AppColors.primary`) and black text (`Colors.black`).
  - `test/features/parties/host_party_screen_test.dart`:
    - Updated initial guest list assertion to match the default empty guest list (`1/4` host-counted state).
- **Explanation:**
  - Ensures `bundle_2` (`1/2` -> `2/2`) and `bundle_4` (`1/4` -> `4/4`) reflect the verified ticket capacity counting the host first, switches the Lobby CTA to `"See guest list"` when full, notifies the host via snackbar when tapping the disabled `"Send Magic Link"` button at max capacity, and applies the required red/black success snackbar theme.
- **General Project Impact:**
  - Aligns the Watch Party pass counter, Lobby button state, and Host Party invite feedback with the backend's `ticketType` verification payload.

---

## [24/11/26] - 2026-11-24

### 1. Edge-to-Edge Marquee Poster, Persistent Top Border Radius on Scroll & Upcoming Empty State Copy
- **What Was Added / Modified:**
  - Updated `lib/features/films/presentation/marquee_screen.dart`:
    - Removed horizontal padding around the poster in `_NowShowingCard` so the poster image hugs the left and right screen edges while keeping `20px` horizontal padding on the details, countdown, and buttons below it.
    - Wrapped `_NowShowingCard`'s scrollable `ListView` in a `ClipRRect` with `BorderRadius.vertical(top: Radius.circular(AppDimens.radiusCard))` so the top border radius remains curved when scrolling underneath the `"Premiering now"` and `"Upcoming Premiers"` pills.
    - Parameterized `NoActivePremiere(title: ...)` and passed `'No upcoming premiere'` in `_UpcomingList` when there are no upcoming films.
- **Explanation:**
  - Ensures the poster spans edge-to-edge horizontally, retains its rounded top corners as it scrolls under the header tabs, and displays accurate empty-state copy on the Upcoming Premiers tab.
- **General Project Impact:**
  - Polishes the Marquee screen layout and scroll clipping behavior.

---

### 2. Real-Time Socket.IO Watch Party Quick Messages & Reactions with Floating Hover Animations
- **What Was Added / Modified:**
  - `lib/features/parties/domain/parties_repository.dart`:
    - Added Socket.IO watch-party contract: `incomingQuickMessages`, `incomingReactions`, `connectWatchParty(partyId, socketToken)`, `sendQuickMessage(text)`, `sendReaction(emoji)`, and `disconnectWatchParty()`.
  - `lib/features/parties/data/parties_repository_impl.dart`:
    - Implemented Socket.IO v4 (Engine.IO v4 WebSocket transport to `AppConstants.socketBaseUrl`) authenticating with `handshake.auth.token = socketToken`, emitting `joinParty`, `sendQuickMessage`, and `sendReaction`, and listening for `receiveQuickMessage` and `receiveReaction`.
  - `lib/features/parties/application/watch_party_notifier.dart`:
    - Added `FloatingMessage` and `activeMessages` to `WatchPartyState` alongside `FloatingReaction`.
    - Updated predefined quick messages (`['OMG!', 'No way!', "I didn't see that coming...", 'Lol', 'This scene is intense', 'Who is that?!', 'I love this part', 'Boring']`) and reactions (`['🥱', '😱', '😂', '❤️', '🍿']`) to match `GET /api/parties/quick-messages`.
    - Removed persistent chat history storage; both outgoing and incoming `receiveQuickMessage` and `receiveReaction` events spawn transient floating items that drift upward and self-clean after 4 seconds.
  - `lib/features/parties/presentation/widgets/watch_party_overlay.dart`:
    - Created `WatchPartyFloatingLayer` so both quick messages and emoji reactions hover upward over the movie and fade out smoothly (`Curves.easeOut`).
    - Simplified `WatchPartyOverlay` into a compact bottom picker for predefined reactions and quick messages without any stored message list.
  - `lib/features/playback/presentation/player_screen.dart`:
    - Connected Watch Party Socket.IO automatically upon playback authorization (`auth.partyId` & `auth.socketToken`) and mounted `WatchPartyFloatingLayer` over the video player for watch party sessions.
- **Explanation:**
  - Replaces static local chat history with real-time Socket.IO events (`sendQuickMessage` / `receiveQuickMessage` and `sendReaction` / `receiveReaction`) where both predefined messages and reactions float upward over the movie and fade away slowly.
- **General Project Impact:**
  - Delivers the intended ephemeral cinema watch-party experience where reactions and quick comments float over the video without cluttering the screen with a persistent chat log.

---

### 2. Hide Watch Party Chat & Reactions on `PlayerScreen` for Single Tickets (`ticketType == 'single'`)
- **What Was Added / Modified:**
  - `lib/features/playback/domain/playback_authorization.dart`: Added `isWatchParty` getter (`ticketType != 'single' && ticketType.isNotEmpty`).
  - `lib/features/playback/presentation/player_screen.dart`: Checked `ticketType != 'single'` (from `playbackNotifierProvider.authorization` or `authNotifierProvider.magicLinkSession`) to hide both the **`React & Chat`** button in `_Controls` and the `WatchPartyOverlay` when `ticketType == 'single'`.
- **Explanation:**
  - Single-viewer ticket holders do not have an associated Watch Party room, so chat and reaction controls should only appear for Watch Party tickets (`bundle_2`, `bundle_4`, or invited guests).
- **General Project Impact:**
  - Keeps the single-ticket viewing experience distraction-free while preserving full Watch Party chat and reactions for group bundle sessions.

---

### 2. Settings & Legal Screen (`SettingsScreen`) Routed from Marquee Menu Icon
- **What Was Added / Modified:**
  - Created `lib/features/settings/application/settings_notifier.dart` (`SettingsNotifier` and `SettingsState` managing `premierReminders` and `subtitlesByDefault` toggles).
  - Created `lib/features/settings/presentation/settings_screen.dart` matching the design specification:
    - Top back button, rounded dark surface card with `Premier Reminders` and `Subtitles by Defualt` red `CupertinoSwitch` toggles.
    - Second rounded dark surface card with `Email Support`, `Terms of Service`, and `Privacy Policy` rows with leading and trailing icons.
    - Centered bottom footer `Premia by Lumina One · v1.0`.
  - Updated `lib/core/routing/route_paths.dart` and `lib/core/routing/app_router.dart` to register `RoutePaths.settings` (`'/settings'`).
  - Updated `lib/features/films/presentation/marquee_screen.dart` (line 42) so the top-right hamburger menu icon navigates to `RoutePaths.settings`.
- **Explanation:**
  - Implements the Settings/Support/Legal screen and connects it to the Marquee header menu button.
- **General Project Impact:**
  - Provides ticket-holders with quick access to premiere reminder preferences, subtitle defaults, email support, legal terms, and app version info while maintaining strict layer separation.

---

### 2. Mux Video Streaming for Trailer (`trailerStreamId`) & Main Premiere (`streamId` + `playbackToken`)
- **What Was Added / Modified:**
  - `lib/core/constants/app_constants.dart`:
    - Removed `cloudflareCustomerCode` and Cloudflare Stream URL builders.
    - Added `AppConstants.streamBaseUrl = 'https://stream.mux.com'`.
    - Added `AppConstants.trailerManifestUrl(String trailerStreamId)` returning `'https://stream.mux.com/$trailerStreamId.m3u8'`.
    - Updated `AppConstants.streamManifestUrl(String playbackToken, {required String streamId})` returning `'https://stream.mux.com/$streamId.m3u8?token=$playbackToken'`.
  - `lib/features/films/data/film_dto.dart`:
    - Prioritized `'trailerStreamId'` when mapping `Film.trailerUrl` and included `'producerName'` fallback for `Film.directors`.
  - `lib/features/films/presentation/film_details_sheet.dart`:
    - Converted `_TrailerPlayerHeader` to `ConsumerStatefulWidget` and updated `_resolveTrailerUrl()` to build `https://stream.mux.com/<trailerStreamId>.m3u8` via `AppConstants.trailerManifestUrl`, automatically refreshing film data if an older cached `Film` instance in memory predated `trailerStreamId`.
  - `lib/features/playback/presentation/player_screen.dart`:
    - Updated `_startPlayback` to stream `https://stream.mux.com/<streamId>.m3u8?token=<playbackToken>`.
    - Fixed premature `_Phase.ended` exit when the backend's `elapsedTime` (e.g., `648s` calculated against a 95-minute film metadata duration) exceeds the actual duration of a shorter test video asset uploaded to Mux (`controller.value.duration`).
- **Explanation:**
  - Switches video delivery entirely from Cloudflare Stream to Mux Video using the exact Mux HLS URLs for both public trailers (`trailerStreamId`) and signed premiere movies (`streamId` + `playbackToken`), and prevents `elapsedTime` from immediately ending playback when testing with shorter Mux video clips.
- **General Project Impact:**
  - Ensures both the trailer in `FilmDetailsSheet` and the main movie in `PlayerScreen` stream directly from `https://stream.mux.com`.

---

### 2. Remove Fallback Trailer Video, Display Stream Error States & Add Console Error Logging
- **What Was Added / Modified:**
  - `lib/features/films/presentation/film_details_sheet.dart`:
    - Removed `_fallbackTrailerUrl` (`bee.mp4`) from `_TrailerPlayerHeaderState`.
    - When `film.trailerUrl` is missing or fails to initialize/play, displays an in-place error overlay with the failure message and a `Retry trailer` button.
    - Added console logging (`debugPrint('[TrailerStreamError] ...')`) for missing trailer URLs, initialization exceptions, `controller.value.errorDescription`, and asynchronous playback errors.
  - `lib/features/playback/presentation/player_screen.dart`:
    - Added console logging (`debugPrint('[MovieStreamError] ...')`) in `_startPlayback`, `_fail`, and `_onTick` capturing exception details, stack traces, and `controller.value.errorDescription` (without logging raw tokens).
    - Surfaced the underlying player error description on the error view.
  - `lib/features/films/data/film_dto.dart`:
    - Expanded `trailerUrl` key lookup to include `trailerPlaybackId` and `trailerStreamId`.
- **Explanation:**
  - Eliminates the placeholder fallback video so missing or failing trailer streams are immediately visible both in the UI and in the debug console, alongside detailed diagnostics for main movie stream errors.
- **General Project Impact:**
  - Improves stream debugging visibility for both trailer and premiere video playback while keeping sensitive tokens out of logs.

---

### 2. Fix HLS Stream Manifest Resolution for Mux Signed Playback (`/playback/authorize`)
- **What Was Added / Modified:**
  - `lib/core/constants/app_constants.dart`:
    - Updated `AppConstants.streamManifestUrl(playbackToken, {streamId})` to build the Mux Video signed HLS manifest URL (`https://stream.mux.com/$streamId.m3u8?token=$playbackToken`) by default when `CLOUDFLARE_CUSTOMER_CODE` is not set.
  - `lib/features/playback/domain/playback_authorization.dart` & `lib/features/playback/data/playback_repository_impl.dart`:
    - Added optional `drmToken` (`aud: "d"`) and `thumbnailToken` (`aud: "t"`) fields returned by `POST /api/playback/authorize`.
  - `lib/features/playback/presentation/player_screen.dart`:
    - Removed the blocking `AppConstants.cloudflareCustomerCode.isEmpty` error check in `_startPlayback` and passed both `auth.playbackToken` and `auth.streamId` to `AppConstants.streamManifestUrl`.
  - `lib/features/films/presentation/film_details_sheet.dart`:
    - Updated `_resolveTrailerUrl` to resolve non-URL `trailerId` values via `https://stream.mux.com/$raw.m3u8`.
- **Explanation:**
  - The backend `/playback/authorize` endpoint returns Mux Video RS256 JWTs (`playbackToken` with `aud: "v"`, `drmToken` with `aud: "d"`, `thumbnailToken` with `aud: "t"`) and a Mux playback ID (`streamId`). Previously, `PlayerScreen` failed immediately with `"Streaming is not configured (missing CLOUDFLARE_CUSTOMER_CODE)."` when `CLOUDFLARE_CUSTOMER_CODE` was not passed via `--dart-define`.
- **General Project Impact:**
  - Enables immediate HLS premiere streaming on `PlayerScreen` using the signed `streamId` and `playbackToken` from `/playback/authorize` without requiring a Cloudflare customer code `--dart-define`.

---

### 2. Viewing Rights Copy, Auto-Playing Trailer Details Sheet, Marquee Calendar Action & Watch Party Lobby/Host Screens
- **What Was Added / Modified:**
  - `lib/core/theme/app_colors.dart`:
    - Added `AppDimens.buttonHeight = AppDimens.controlHeight` (`52`) alias and updated `_CalendarIconButton` in `marquee_screen.dart` and `upcoming_film_screen.dart` to use `AppDimens.controlHeight`.
  - `lib/features/films/domain/film.dart` & `lib/features/films/data/film_dto.dart`:
    - Added optional `trailerUrl` field to `Film` and parsed `['trailerUrl', 'trailer', 'trailerId']` in `FilmDto`.
  - `lib/features/films/presentation/film_details_sheet.dart`:
    - Updated `_viewingRights` copy to explicitly cover the 48-to-72-hour premiere window, 10-minute rewind limit, 3-pause limit, and Guest Passes Watch Party window rules.
    - Redesigned `FilmDetailsSheet` into a full-screen layout with a top 16:10 `_TrailerPlayerHeader` (`VideoPlayerController`) that auto-plays the film trailer when triggered from the poster Play button or "View details", complete with back arrow, play/pause toggle, elapsed/duration timestamp (`0:35 / 1:05`), and red progress bar.
    - Added primary `Get a Ticket` CTA and stateful `Add to Calendar` / `✓ Added to Calendar` outline button above the metadata sections (`Directors`, `Cast`, `Genre`, `Studio`, `Runtime`, `Viewing Rights`).
  - `lib/features/films/presentation/marquee_screen.dart` & `lib/features/films/presentation/upcoming_film_screen.dart`:
    - Wired the poster Play button and `View details ->` link to open `FilmDetailsSheet` with `autoPlayTrailer: true`.
    - Updated the pre-ticket state (`!hasTicket`) to display the `Hrs : Mins : Secs` countdown box followed by a horizontal action row with an expanded `Get a Ticket` button and a square outlined Calendar icon button (`_CalendarIconButton`).
    - Updated the ticket-holder state (`hasTicket`) to distinguish single tickets from watch party bundles (`MagicLinkSession.isWatchParty`): single-ticket holders see **`Start Premier`** (routing directly to `RoutePaths.player`), while watch-party bundle holders (`bundle_2`, `bundle_4`) see **`Go to Lobby`** (routing to `RoutePaths.lobby`).
  - `lib/features/parties/domain/watch_party.dart`:
    - Updated `usedPasses` to reflect guests currently `inLobby` (`2/4`) while `hasPassesRemaining` checks total invited guests against `totalPasses`.
  - `lib/features/parties/presentation/lobby_screen.dart`:
    - Added stateful `Add to Calendar` / `✓ Added to Calendar` toggle button under the upcoming countdown card.
    - Styled `_GuestPassesCard` with the crimson radial ambient glow and `Invite to party ->` button routing to `RoutePaths.hostParty`.
    - Added horizontal dividers between the three items in `_HouseRulesCard`.
  - `lib/features/parties/presentation/host_party_screen.dart`:
    - Replaced the pill counter with `_GuestPassRing` (circular progress ring around `2/4`) and grouped the guest rows inside a unified surface container with horizontal dividers.
  - `lib/features/tickets/presentation/checkout_screen.dart`:
    - Added ticket tier selection (`Single ticket`, `Watch Party • 2 Passes`, `Watch Party • 4 Passes`) with live price breakdown refresh.
- **Explanation:**
  - Aligns the Marquee, Trailer Details view, Watch Party Lobby (upcoming and active premiere states), and Host Party guest management screens with the UI design specifications and updated viewing rights copy.
- **General Project Impact:**
  - Completes the end-to-end visual and interactive flow from Marquee trailer preview and calendar reminder to Watch Party ticket checkout, Lobby countdown/live entry, and Host Party guest magic-link invitations while strictly maintaining the 4-layer architecture.

---

### 2. Register `Unageo` Brand Font Family & Set as Global App Typography
- **What Was Added / Modified:**
  - Updated `pubspec.yaml` to declare the `Unageo` font family with all 14 font variants in `assets/fonts/` (weights `300` Light through `900` Black, regular and `italic`).
  - Updated `AppTheme` in `lib/core/theme/app_theme.dart` to define `AppTheme.fontFamily = 'Unageo'` and apply it globally on `ThemeData`, `textTheme`, and `primaryTextTheme`.
- **Explanation:**
  - Resolves the `TODO(theme)` in `AppTheme` by registering the local `Unageo` font assets and configuring `Unageo` as the central typeface across the entire application.
- **General Project Impact:**
  - Every screen, dialog, bottom sheet, button, and input field across the app now automatically inherits the `Unageo` brand typography across all font weights (`w300`–`w900`) and styles.

---

### 2. Replace Text-Based `PremiaLogo` with Brand Wordmark Asset
- **What Was Added / Modified:**
  - Updated `PremiaLogo` in `lib/core/widgets/common_widgets.dart` to render `Image.asset('assets/icons/Premia_wordmark.png')` (with configurable `height = 28` and `semanticLabel: 'Premia'`) instead of the placeholder `Row` of `'R'` and `'Premia'` `Text` widgets.
- **Explanation:**
  - Displays the official Premia brand wordmark image (`assets/icons/Premia_wordmark.png`) in app headers rather than styled text.
- **General Project Impact:**
  - Ensures consistent visual branding on the Marquee header and any screen using `PremiaLogo`.

---

## [22/11/26] - 2026-11-22

### Configure Render Backend API & Socket.IO Base URLs (`AppConstants`)
- **What Was Added / Modified:**
  - Updated `lib/core/constants/app_constants.dart`:
    - Set `AppConstants.apiBaseUrl` default value to `'https://premia-frontend-prev.onrender.com/api'`.
    - Added `AppConstants.socketBaseUrl` (`--dart-define=SOCKET_BASE_URL`, default value `'https://premia-frontend-prev.onrender.com'`) for Watch Party WebSockets.
- **Explanation:**
  - Aligns the app's default network configuration with the active Render backend deployment (`premia-frontend-prev.onrender.com`) for both REST API calls (`/api`) and Socket.IO connections.
- **General Project Impact:**
  - Directs all `HttpService` requests and watch party WebSocket connections to the live Render backend instance without requiring manual `--dart-define` overrides during development.

---

## [20/11/26] - 2026-11-20

### Restore Backend API Base URL (`AppConstants.apiBaseUrl`)
- **What Was Added / Modified:**
  - Updated `lib/core/constants/app_constants.dart` to restore the default `apiBaseUrl` from `'https://premia-frontend-prev.vercel.app/api'` back to `'https://premia-backend.onrender.com/api'`.
- **Explanation:**
  - `premia-frontend-prev.vercel.app` is the Next.js web frontend deployment on Vercel, which does not host the `/api/films/*` backend routes and therefore returned Next.js HTML 404 pages on API calls. The Node.js/Express backend API is hosted at `https://premia-backend.onrender.com/api`.
- **General Project Impact:**
  - Restores JSON API communication across all repository endpoints (`/films`, `/films/now-showing`, `/auth/*`, `/tickets/*`, `/playback/*`, `/parties/*`, `/waitlist`).

---

## [18/11/26] - 2026-11-18

### Android Debug Manifest Merger Fix (`android:usesCleartextTraffic`)
- **What Was Added / Modified:**
  - Updated `android/app/src/debug/AndroidManifest.xml` to declare `xmlns:tools="http://schemas.android.com/tools"` on the `<manifest>` root and `tools:replace="android:usesCleartextTraffic"` on the `<application>` element.
- **Explanation:**
  - `android/app/src/main/AndroidManifest.xml` sets `android:usesCleartextTraffic="false"` to enforce HTTPS-only traffic in release and profile builds (Rule 10 of `AI_ARCH_RULES.md`), whereas `android/app/src/debug/AndroidManifest.xml` overrides it to `true` so debug builds can reach a local backend (`http://10.0.2.2:3000`). Without `tools:replace`, Gradle's `:app:processDebugMainManifest` task fails with a manifest merger conflict.
- **General Project Impact:**
  - Unblocks Android debug builds (`assembleDebug` / `flutter run`) while preserving strict `usesCleartextTraffic="false"` security enforcement in profile and release builds.

---

## [11/11/26] - 2026-11-11

### 1. Full Consumer Parity Implementation per PREMIA_BACKEND_CHANGES 2.md (100% Completion)
- **What Was Added / Modified:**
  - **Core Constants & Routing (`lib/core/`):**
    - `core/constants/app_constants.dart`: Added statutory `vatPercentage = 7.5` and `vatMultiplier = 1.075`.
    - `core/routing/route_paths.dart` & `core/routing/app_router.dart`: Added `RoutePaths.watch` (`/watch?inviteToken=...&filmId=...`) linking invited guests directly to synchronized theater playback with `inviteToken`.
    - `core/utils/json_utils.dart`: Added `JsonUtils.numberOrNull(j, keys)` to safely extract optional nullable numeric fields (e.g. `grossAmount`, `vatAmount`) without coercing to a default non-null zero.
  - **Authentication Feature (`lib/features/auth/`):**
    - `domain/magic_link_session.dart`: Added `filmId` returned from updated `GET /api/auth/verify`.
    - `domain/auth_repository.dart` & `domain/auth_use_cases.dart`: Added `resendMagicLink` (`POST /api/auth/resend-magic-link`) and updated `signOut` (`POST /api/auth/logout`).
    - `data/auth_dtos.dart` & `data/auth_repository_impl.dart`: Parsed `filmId`, implemented `resendMagicLink` with email normalization, and implemented server-side `signOut` via `/auth/logout` before wiping local cookies.
    - `application/auth_notifier.dart`: Added `resendMagicLink` action, `isResending`, and `resendSuccessMessage`.
    - `presentation/enter_link_screen.dart`: Added self-service recovery modal to resend ticket links.
  - **Films & Waitlist Feature (`lib/features/films/`):**
    - `domain/film.dart` & `data/film_dto.dart`: Added `ticketPriceUsd` and `detectedCurrency` ('NGN' vs 'USD') support per dual-market pricing.
    - `domain/films_repository.dart`, `domain/films_use_cases.dart`, & `data/films_repository_impl.dart`: Added `getFilmById(id)` (`GET /api/films/:id`) and `GetFilmById` usecase.
    - `application/films_notifier.dart`: Added `filmByIdProvider` family.
    - `domain/waitlist_repository.dart`, `domain/waitlist_use_cases.dart`, & `data/waitlist_repository_impl.dart`: Implemented `submitWaitlist` connecting to `POST /api/waitlist` for email and phone lead capture.
    - `application/waitlist_notifier.dart` & `presentation/waitlist_sheet.dart`: Replaced local mock with real API submission, error handling, phone/email input, and success messaging.
  - **Tickets & Pricing Feature (`lib/features/tickets/`):**
    - `domain/ticket_price_breakdown.dart` & `data/tickets_repository_impl.dart`: Implemented `TicketPriceBreakdown` entity and DTO for `GET /api/tickets/price-breakdown`.
    - `domain/payment_intent.dart` & `data/tickets_repository_impl.dart`: Added `currency`, `grossAmount`, `vatAmount` fields to `PaymentIntent` and parsed from `POST /api/tickets/initiate`.
    - `domain/tickets_repository.dart` & `domain/tickets_use_cases.dart`: Added `getPriceBreakdown` and updated `initiatePayment` to accept `currency`.
    - `application/ticket_purchase_notifier.dart`: Added `loadPriceBreakdown` and updated `purchase` to accept currency.
    - `presentation/checkout_screen.dart`: Added VAT and gross pricing display, wired `loadPriceBreakdown`, and passed currency.
    - `presentation/payment_pending_screen.dart`: Displayed gross amount including 7.5% VAT.
  - **Playback & Cinema Sync Feature (`lib/features/playback/`):**
    - `domain/playback_authorization.dart` & `data/playback_repository_impl.dart`: Added `partyId` and `socketToken` fields from `POST /api/playback/authorize`.
    - `data/playback_repository_impl.dart`: Injected `DeviceIdService` and populated `deviceId` in the request body for anti-piracy session locking.
    - `presentation/player_screen.dart`: Added `inviteToken` support to allow watch party guests to authorize and stream without a ticketId.
  - **Composition Root (`lib/composition_root.dart`):**
    - Bound `waitlistRepositoryProvider` to `WaitlistRepositoryImpl`.
  - **Unit Test Suite (`test/`):**
    - Added unit test suites in `test/features/auth/auth_dtos_test.dart`, `test/features/tickets/tickets_dto_test.dart`, `test/features/playback/playback_dto_test.dart`, and `test/features/films/films_dto_test.dart`.
- **Explanation:**
  - Implements 100% of the updated and new consumer endpoints specified in `PREMIA_BACKEND_CHANGES 2.md`, bringing the consumer Flutter app to full backend parity while strictly preserving the 4-layer architecture, dependency direction, and Rule 0 scope boundary.
- **General Project Impact:**
  - Achieves 100% feature and endpoint completion for the consumer application.
  - Fully connects self-service magic link recovery, lead capture waitlist, 7.5% VAT pricing breakdown, multi-currency GeoIP support, guest deep-link theater authorization, and watch party socket authentication.

---

### 2. Architectural Audit, Flow Completion Ratings & Endpoint Gap Analysis
- **What Was Added / Modified:**
  - Audited full consumer Flutter codebase against `AI_ARCH_RULES.md`, `architecture_template.md`, `Premia Documentation.pdf`, and `Premia PRD Backend.pdf`.
  - Analyzed layers (`domain`, `data`, `application`, `presentation`), state management (`Notifier`, `AsyncNotifier`), routing (`GoRouter`), security (`core/security/`), and composition root (`lib/composition_root.dart`).
  - Documented completion ratings across all core flows: Authentication & Session, Film Discovery & Marquee, Ticketing & TransactPay Checkout, Playback & Cinema Live Sync, and Watch Party / Lobby Interaction.
  - Documented missing screens and backend endpoint gaps (Waitlist registration endpoint, dynamic guest invitation endpoint, real-time sync/reaction WebSocket/SSE, and session/payment status polling).
  - Created persistent standalone documentation file `lib/PROJECT_ANALYSIS_AND_AUDIT.txt` containing the complete codebase analysis, architectural overview, layer breakdown, flow ratings table, missing screens, and missing backend endpoints.
- **Explanation:**
  - Established a formal architectural assessment of project readiness, verifying strict adherence to consumer-only scope (Rule 0) and layered dependency boundaries (presentation → application → data → domain), while pinpointing functional gaps between the mobile frontend implementation and the backend API contract.
- **General Project Impact:**
  - Provides a permanent in-codebase reference document (`lib/PROJECT_ANALYSIS_AND_AUDIT.txt`) and roadmap for future AI agents and team engineers.
  - Confirms zero layer violations, guarantees adherence to the consumer-only mandate (excluding admin tooling from the consumer mobile app), and flags contract dependencies required from the backend team before production deployment.

---

## [22/10/26] - 2026-10-22

### 1. Network Endpoint Logging & Console Pretty Debugger
- **What Was Added / Modified:**
  - Added `pretty_dio_logger: ^1.4.0` dependency in `pubspec.yaml`.
  - Updated `lib/core/network/http_service.dart` to register `PrettyDioLogger` within `HttpService`'s constructor.
  - Guarded the interceptor registration inside an `assert(() { ... return true; }())` block.
  - Configured logging options:
    - `request: true` (logs HTTP method, target URL, and query parameters).
    - `requestBody: true` (logs outgoing JSON/form payload).
    - `responseBody: true` (logs incoming server response body).
    - `error: true` (logs network failure details).
    - `compact: true`, `maxWidth: 90`.
    - `requestHeader: false` and `responseHeader: false` (strictly prevents logging session cookies and sensitive authorization headers).
  - Added unit test suite in `test/core/network/http_service_test.dart` to verify that `PrettyDioLogger` is registered with the correct payload and response logging settings under debug/test environments.
- **Explanation:**
  - Developers and AI agents need real-time, readable visibility into API requests and responses during development without manually placing `print()` calls in repository methods or widgets.
- **General Project Impact:**
  - **Zero Production Overhead / Security:** Because `PrettyDioLogger` is wrapped in an `assert` block, the Dart compiler completely strips the logging code and imports from release builds (`--release`). This prevents performance degradation and ensures session cookies and tokens are never leaked to logs in production (strictly adhering to Rule 10 of `AI_ARCH_RULES.md`).
  - **Centralized Telemetry:** Because all network operations flow exclusively through `HttpService`, every existing and future repository endpoint (`/auth/verify`, `/films`, `/films/now-showing`, `/tickets/initiate`, `/playback/authorize`, `/parties/*`) automatically outputs structured, readable console logs without modifying repository code.

---

### 2. AI Architecture Rules & Mandatory Changelog Tracking
- **What Was Added / Modified:**
  - Modified `AI_ARCH_RULES.md` system instruction banner to mandate changelog logging.
  - Added Rule 11 ("Mandatory Change Tracking in `CHANGELOG.md`") under "Project-specific clarifications".
  - Updated feature checklist in `AI_ARCH_RULES.md` to include step 5: "Document all additions in `CHANGELOG.md`".
  - Created `CHANGELOG.md` (this file) as the single source of truth for chronological project changes.
- **Explanation:**
  - Establishes a permanent, tool-agnostic record of modifications for multi-agent and pair-programming workflows, ensuring changes and their architectural side-effects are clearly documented.
- **General Project Impact:**
  - Prevents regressions, architectural drift, or accidental layer violations by future AI agents.
  - Guarantees project maintainability and seamless transitions between different AI agent sessions.

---

### 3. Core Architecture, Endpoints & Single-Ticket Flow (Baseline Implementation)
- **What Was Added / Modified:**
  - **Core Layer (`lib/core/`):**
    - `core/network/`: `HttpService` (single choke point using Dio), `ApiException` (sanitized user-friendly errors).
    - `core/security/`: `SecureCookieStorage` (keystore-backed cookie jar using `flutter_secure_storage`), `DeviceIdService` (`X-Device-Id` header generation and persistence), `CertificatePinning` (SHA-256 fingerprint verification), `ScreenProtection` (prevents iOS/Android screenshots and screen recording on sensitive viewing screens).
    - `core/constants/`: `AppConstants` (environment variables, endpoints, headers).
    - `core/theme/`: `AppColors`, `AppTheme` (Material 3 dark-first aesthetic tailored for cinematic premiere viewing).
    - `core/routing/`: `RoutePaths`, `appRouterProvider` (`GoRouter` configuration).
    - `core/widgets/`: `AppButton`, `NoticeBanner`, `LoadingIndicator`, `ErrorStateView`.
    - `core/utils/`: `JsonUtils` (type-tolerant deserialization), `Formatters`, `Validators`.
  - **Feature Layers (`lib/features/`):**
    - `splash`: `SplashScreen` with branded animations, auto-transition to marquee, and skip gesture.
    - `auth`: Magic link verification (`/auth/verify`), `MagicLinkSession` domain entity, `AuthRepository` & implementation, `AuthNotifier`.
    - `films`:
      - Endpoints: `GET /films` (active catalog), `GET /films/now-showing` (currently screening film).
      - Domain: `Film` entity with premiere status enum (`upcoming`, `nowShowing`, `ended`).
      - Data: `FilmDto`, `FilmsRepositoryImpl`.
      - Application: `FilmsNotifier` (`AsyncNotifier`), `WaitlistNotifier`.
      - Presentation: `MarqueeScreen`, `UpcomingFilmScreen`, `FilmDetailsSheet`, `WaitlistSheet`.
    - `tickets`:
      - Endpoints: `POST /tickets/initiate` (TransactPay checkout initiation).
      - Domain: `PaymentIntent`, `TicketType` (`single`, `partyPass`), `TicketsRepository`.
      - Data: `PaymentIntentDto`, `TicketsRepositoryImpl`.
      - Application: `TicketPurchaseNotifier`.
      - Presentation: `CheckoutScreen`, `PaymentPendingScreen`.
    - `playback`:
      - Endpoints: `POST /playback/authorize` (playback token, stream ID, elapsed time).
      - Domain: `PlaybackAuthorization`, `PremiereSyncPolicy` (enforcing live clock sync, maximum 10-minute rewind window, anti-skip forward guard).
      - Data: `PlaybackAuthorizationDto`, `PlaybackRepositoryImpl`.
      - Application: `PlaybackNotifier`.
      - Presentation: `PlayerScreen` (HLS/video player, dynamic controls, screen recording guard, live sync status).
    - `parties`:
      - Endpoints: `GET /parties/quick-messages`, `GET /parties/{partyId}/sync`.
      - Domain: `QuickMessages`, `PartiesRepository`.
      - Data: `QuickMessagesDto`, `PartiesRepositoryImpl`.
      - Application: `PartiesProviders`.
  - **Composition Root & Entry Point:**
    - `lib/composition_root.dart`: Riverpod overrides binding concrete repository implementations to domain abstract providers.
    - `lib/main.dart`: Initialization of `WidgetsFlutterBinding`, secure storage, and `ProviderScope`.
    - `lib/app.dart`: `MaterialApp.router` with theme and router bindings.
  - **Automated Tests (`test/`):**
    - `test/widget_test.dart`: `PremiereSyncPolicy` unit tests (live edge advancement, clamp anti-skip, 10-minute rewind restriction, film duration boundary).
    - `test/features/splash/splash_screen_test.dart`: Splash screen rendering, timer navigation, and tap-to-skip.
- **Explanation:**
  - Fulfills the consumer ticket-holder flow for the Premia cinema experience adhering strictly to `AI_ARCH_RULES.md` and `architecture_template.md`.
- **General Project Impact:**
  - Establishes the decoupled four-layer architecture (`domain`, `data`, `application`, `presentation`).
  - Strict boundary enforcement ensures presentation widgets never perform HTTP requests or interact with DTOs directly, guaranteeing maintainability and testability.

---

### 4. Remaining Screens: Lobby, Host Party, and Interactive Watch Party Experience
- **What Was Added / Modified:**
  - **Parties Domain:**
    - Created `PartyGuest` (`lib/features/parties/domain/party_guest.dart`): models guests with status (`inLobby`, `sent`) and email/name.
    - Created `PartyMessage` (`lib/features/parties/domain/party_message.dart`): models live feed messages, system alerts, and host announcements.
    - Created `WatchParty` (`lib/features/parties/domain/watch_party.dart`): models active party state, guest passes usage, and message threads.
  - **Parties Application:**
    - Implemented `WatchPartyNotifier` and `WatchPartyState` (`lib/features/parties/application/watch_party_notifier.dart`): manages guest invitations, party state, live messages, 3-pause limit enforcement, screen locking, floating emoji reactions, and integration with `GET /parties/quick-messages` and `GET /parties/:partyId/sync`.
  - **Parties Presentation:**
    - Created `LobbyScreen` (`lib/features/parties/presentation/lobby_screen.dart`): displays film backdrop, synopsis, genre, duration, countdown box (`48 : 36 : 09`) with "Add to Calendar" button when upcoming, "Doors close in..." indicator with "Start Premiere" button when live, "Guest Passes (2/4)" card with "Invite to party ->" button, and "House Rules" card (watch live, rewind 10m, 3 pauses limit).
    - Created `HostPartyScreen` (`lib/features/parties/presentation/host_party_screen.dart`): "Host party" header, "Each guest gets their own secure Magic Link.", name & email input fields, "Send Magic Link" button, and "Guest list (2/4)" with status badges ("In lobby", "Sent").
    - Created `PausePremiereDialog` (`lib/features/parties/presentation/widgets/pause_premiere_dialog.dart`): "Pause the premiere?", remaining pause counter warning, "Keep Watching" outline button, "Pause" red button, and "Don't show this again" checkbox.
    - Created `WatchPartyOverlay` (`lib/features/parties/presentation/widgets/watch_party_overlay.dart`): Host info bar with participant avatar badges ("Collins' Party • Host"), live message feed and system alerts ("JORDAN JOINED THE LOBBY"), quick reaction emoji bar (😂, 😱, 🔥, 👏, ❤️, 🤯), host announcements pills, quick comments pills, and floating emoji animations.
  - **Routing Updates:**
    - Added `RoutePaths.lobby` (`/lobby`) and `RoutePaths.hostParty` (`/host-party`) in `lib/core/routing/route_paths.dart`.
    - Registered routes in `lib/core/routing/app_router.dart`.
  - **Films Presentation (`MarqueeScreen`):**
    - Added hamburger icon to top bar, center play button overlay to film poster, and connected "Go to lobby" button navigating to `/lobby`.
  - **Playback Presentation (`PlayerScreen`):**
    - Integrated `WatchPartyOverlay` (toggleable with "React & Chat" button), pause confirmation dialog with `PausePremiereDialog`, screen lock button with unlock overlay, and top bar pauses left counter (`|| -- 3 pauses left`).
  - **Automated Tests:**
    - Added `test/features/parties/lobby_screen_test.dart` and `test/features/parties/host_party_screen_test.dart` (all 12 tests passing).
- **Explanation:**
  - Implements the complete cinema watch-party and lobby flow per the UI design wireframes and the Premia Documentation specification.
- **General Project Impact:**
  - Connects the user ticket flow from Marquee -> Lobby -> Host Party -> Player Screen with real-time watch party interaction.
  - Maintains strict 4-layer architecture (`domain` -> `data` -> `application` -> `presentation`).

