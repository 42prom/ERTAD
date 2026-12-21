import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/app_config.dart';
import '../../models/poll.dart';
import '../../services/notification_service.dart';
import '../../services/storage_service.dart';
import '../network/media_cache_service.dart';
import '../network/mobile_api_client.dart';
import '../network/mobile_mappers.dart';
import '../network/mobile_realtime_stream.dart';
import 'offline_action_queue.dart';

/// User-controlled profile visibility mode within a visible scope.
/// Private is always the strict V1 default.
enum PrivacyDisclosureLevel { privateHidden, sharedContextOptIn }

/// Dev-only persona switch used during M1-M3 UI/UX construction before M4 auth.
enum DevPersona { member, groupManager }

@immutable
class OrgContextSummary {
  final String id;
  final String name;
  final String unitName;
  final String roleLabel;

  const OrgContextSummary({
    required this.id,
    required this.name,
    required this.unitName,
    required this.roleLabel,
  });
}

@immutable
class GroupContextSummary {
  final String organizationId;
  final String membershipId;
  final String unitId;
  final String unitName;
  final String? geographicAreaId;
  final String? geographyNameKa;
  final String? geographyNameEn;
  final String positionName;
  final String? mainChannelId;
  final bool isPrimary;

  const GroupContextSummary({
    required this.organizationId,
    required this.membershipId,
    required this.unitId,
    required this.unitName,
    this.geographicAreaId,
    this.geographyNameKa,
    this.geographyNameEn,
    required this.positionName,
    this.mainChannelId,
    this.isPrimary = false,
  });

  factory GroupContextSummary.fromJson(Map<String, dynamic> json) {
    final geo = json['geography'] is Map
        ? Map<String, dynamic>.from(json['geography'] as Map)
        : null;
    return GroupContextSummary(
      organizationId: json['organizationId']?.toString() ?? '',
      membershipId: json['membershipId']?.toString() ?? '',
      unitId: json['unitId']?.toString() ?? '',
      unitName: json['unitName']?.toString() ?? '',
      geographicAreaId: json['geographicAreaId']?.toString(),
      geographyNameKa: geo?['nameKa']?.toString(),
      geographyNameEn: geo?['nameEn']?.toString(),
      positionName: json['positionName']?.toString() ?? 'Member',
      mainChannelId: json['mainChannelId']?.toString(),
      isPrimary: json['isPrimary'] == true,
    );
  }
}

@immutable
class ShellSessionState {
  final bool isAuthenticated;
  final bool hasHydratedSession;
  final String memberId;
  final List<OrgContextSummary> organizations;
  final String activeOrgId;
  final List<GroupContextSummary> groups;
  final String? activeGroupUnitId;
  final List<Map<String, dynamic>> pendingAdmissions;
  final PrivacyDisclosureLevel privacyLevel;
  final String? optInDisplayName;
  final DevPersona devPersona;
  final bool hasManagerAuthority;
  final List<MobileDevPersonaInfo> devPersonas;
  final int unreadInboxCount;
  final int unreadMessagesCount;
  final int pendingActionsCount;
  final int openWorkCount;
  final int upcomingEvents48h;
  final int openDecisionsCount;
  final int pendingReviewsCount;
  final int pendingOfflineActionsCount;
  final List<Map<String, dynamic>> urgentItems;
  final List<Poll> livePolls;
  final List<Poll> historyPolls;
  final List<Map<String, dynamic>> liveWorkItems;
  final List<Map<String, dynamic>> myWorkItems;
  final List<Map<String, dynamic>> historyWorkItems;
  final List<Map<String, dynamic>> reviewWorkItems;
  final List<Map<String, dynamic>> pendingReviews;
  final List<Map<String, dynamic>> liveEvents;
  final List<Map<String, dynamic>> liveChannels;
  final List<Map<String, dynamic>> liveInboxItems;
  final String contributionBalance;
  final List<Map<String, dynamic>> contributionEntries;
  final bool isOffline;
  final bool isLiveConnected;
  final bool isLoading;
  final String m4AssuranceLevel;
  final bool m4SodCscaVerified;
  final bool m4RequireDeviceAttestation;
  final bool m4DeviceTrusted;
  final bool m4NeedsSelfieReauth;
  final bool canCreateWork;
  final bool canCreateChannel;
  final bool canCreateDecision;
  final Map<String, dynamic>? referralSummary;
  final List<Map<String, dynamic>> notificationChannels;
  final Map<String, dynamic>? memberProfile;

  const ShellSessionState({
    this.isAuthenticated = false,
    this.hasHydratedSession = false,
    this.memberId = '',
    this.organizations = const [],
    this.activeOrgId = '',
    this.groups = const [],
    this.activeGroupUnitId,
    this.pendingAdmissions = const [],
    this.privacyLevel = PrivacyDisclosureLevel.privateHidden,
    this.optInDisplayName,
    this.devPersona = DevPersona.member,
    this.hasManagerAuthority = false,
    this.devPersonas = const [],
    this.unreadInboxCount = 0,
    this.unreadMessagesCount = 0,
    this.pendingActionsCount = 0,
    this.openWorkCount = 0,
    this.upcomingEvents48h = 0,
    this.openDecisionsCount = 0,
    this.pendingReviewsCount = 0,
    this.pendingOfflineActionsCount = 0,
    this.urgentItems = const [],
    this.livePolls = const [],
    this.historyPolls = const [],
    this.liveWorkItems = const [],
    this.myWorkItems = const [],
    this.historyWorkItems = const [],
    this.reviewWorkItems = const [],
    this.pendingReviews = const [],
    this.liveEvents = const [],
    this.liveChannels = const [],
    this.liveInboxItems = const [],
    this.contributionBalance = '0',
    this.contributionEntries = const [],
    this.isOffline = false,
    this.isLiveConnected = false,
    this.isLoading = false,
    this.m4AssuranceLevel = 'google_scoped',
    this.m4SodCscaVerified = false,
    this.m4RequireDeviceAttestation = true,
    this.m4DeviceTrusted = true,
    this.m4NeedsSelfieReauth = false,
    this.canCreateWork = false,
    this.canCreateChannel = false,
    this.canCreateDecision = false,
    this.referralSummary,
    this.notificationChannels = const [],
    this.memberProfile,
  });

  bool get hasOrganization =>
      activeOrgId.isNotEmpty && organizations.any((o) => o.id == activeOrgId);

  bool get isBiometricGateCleared => m4AssuranceLevel == 'biometric_verified';

  String get memberNamespace => memberId.isNotEmpty ? memberId : 'default';

  OrgContextSummary get activeOrg => organizations.firstWhere(
    (o) => o.id == activeOrgId,
    orElse: () => organizations.isNotEmpty
        ? organizations.first
        : const OrgContextSummary(id: '', name: 'ERTAD', unitName: '', roleLabel: ''),
  );

  bool get isGroupManager =>
      hasManagerAuthority ||
      (!kReleaseMode &&
          devPersona == DevPersona.groupManager &&
          (!isLiveConnected || AppConfig.devWorkspace));

  List<GroupContextSummary> get activeOrgGroups => groups
      .where((g) => g.organizationId == activeOrgId)
      .toList(growable: false);

  GroupContextSummary? get activeGroup {
    final orgGroups = activeOrgGroups;
    if (orgGroups.isEmpty) return null;
    if (activeGroupUnitId != null) {
      for (final g in orgGroups) {
        if (g.unitId == activeGroupUnitId) return g;
      }
    }
    return orgGroups.firstWhere(
      (g) => g.isPrimary,
      orElse: () => orgGroups.first,
    );
  }

  String get activeContextLabel => activeGroup?.unitName ?? activeOrg.unitName;

  ShellSessionState copyWith({
    bool? isAuthenticated,
    bool? hasHydratedSession,
    String? memberId,
    List<OrgContextSummary>? organizations,
    String? activeOrgId,
    List<GroupContextSummary>? groups,
    String? activeGroupUnitId,
    bool clearActiveGroupUnitId = false,
    List<Map<String, dynamic>>? pendingAdmissions,
    PrivacyDisclosureLevel? privacyLevel,
    String? optInDisplayName,
    bool clearOptInDisplayName = false,
    DevPersona? devPersona,
    bool? hasManagerAuthority,
    List<MobileDevPersonaInfo>? devPersonas,
    int? unreadInboxCount,
    int? unreadMessagesCount,
    int? pendingActionsCount,
    int? openWorkCount,
    int? upcomingEvents48h,
    int? openDecisionsCount,
    int? pendingReviewsCount,
    int? pendingOfflineActionsCount,
    List<Map<String, dynamic>>? urgentItems,
    List<Poll>? livePolls,
    List<Poll>? historyPolls,
    List<Map<String, dynamic>>? liveWorkItems,
    List<Map<String, dynamic>>? myWorkItems,
    List<Map<String, dynamic>>? historyWorkItems,
    List<Map<String, dynamic>>? reviewWorkItems,
    List<Map<String, dynamic>>? pendingReviews,
    List<Map<String, dynamic>>? liveEvents,
    List<Map<String, dynamic>>? liveChannels,
    List<Map<String, dynamic>>? liveInboxItems,
    String? contributionBalance,
    List<Map<String, dynamic>>? contributionEntries,
    bool? isOffline,
    bool? isLiveConnected,
    bool? isLoading,
    String? m4AssuranceLevel,
    bool? m4SodCscaVerified,
    bool? m4RequireDeviceAttestation,
    bool? m4DeviceTrusted,
    bool? m4NeedsSelfieReauth,
    bool? canCreateWork,
    bool? canCreateChannel,
    bool? canCreateDecision,
    Map<String, dynamic>? referralSummary,
    bool clearReferralSummary = false,
    List<Map<String, dynamic>>? notificationChannels,
    Map<String, dynamic>? memberProfile,
  }) {
    return ShellSessionState(
      isAuthenticated: isAuthenticated ?? this.isAuthenticated,
      hasHydratedSession: hasHydratedSession ?? this.hasHydratedSession,
      memberId: memberId ?? this.memberId,
      organizations: organizations ?? this.organizations,
      activeOrgId: activeOrgId ?? this.activeOrgId,
      groups: groups ?? this.groups,
      activeGroupUnitId: clearActiveGroupUnitId
          ? null
          : (activeGroupUnitId ?? this.activeGroupUnitId),
      pendingAdmissions: pendingAdmissions ?? this.pendingAdmissions,
      privacyLevel: privacyLevel ?? this.privacyLevel,
      optInDisplayName: clearOptInDisplayName
          ? null
          : (optInDisplayName ?? this.optInDisplayName),
      devPersona: devPersona ?? this.devPersona,
      hasManagerAuthority: hasManagerAuthority ?? this.hasManagerAuthority,
      devPersonas: devPersonas ?? this.devPersonas,
      unreadInboxCount: unreadInboxCount ?? this.unreadInboxCount,
      unreadMessagesCount: unreadMessagesCount ?? this.unreadMessagesCount,
      pendingActionsCount: pendingActionsCount ?? this.pendingActionsCount,
      openWorkCount: openWorkCount ?? this.openWorkCount,
      upcomingEvents48h: upcomingEvents48h ?? this.upcomingEvents48h,
      openDecisionsCount: openDecisionsCount ?? this.openDecisionsCount,
      pendingReviewsCount: pendingReviewsCount ?? this.pendingReviewsCount,
      pendingOfflineActionsCount:
          pendingOfflineActionsCount ?? this.pendingOfflineActionsCount,
      urgentItems: urgentItems ?? this.urgentItems,
      livePolls: livePolls ?? this.livePolls,
      historyPolls: historyPolls ?? this.historyPolls,
      liveWorkItems: liveWorkItems ?? this.liveWorkItems,
      myWorkItems: myWorkItems ?? this.myWorkItems,
      historyWorkItems: historyWorkItems ?? this.historyWorkItems,
      reviewWorkItems: reviewWorkItems ?? this.reviewWorkItems,
      pendingReviews: pendingReviews ?? this.pendingReviews,
      liveEvents: liveEvents ?? this.liveEvents,
      liveChannels: liveChannels ?? this.liveChannels,
      liveInboxItems: liveInboxItems ?? this.liveInboxItems,
      contributionBalance: contributionBalance ?? this.contributionBalance,
      contributionEntries: contributionEntries ?? this.contributionEntries,
      isOffline: isOffline ?? this.isOffline,
      isLiveConnected: isLiveConnected ?? this.isLiveConnected,
      isLoading: isLoading ?? this.isLoading,
      m4AssuranceLevel: m4AssuranceLevel ?? this.m4AssuranceLevel,
      m4SodCscaVerified: m4SodCscaVerified ?? this.m4SodCscaVerified,
      m4RequireDeviceAttestation:
          m4RequireDeviceAttestation ?? this.m4RequireDeviceAttestation,
      m4DeviceTrusted: m4DeviceTrusted ?? this.m4DeviceTrusted,
      m4NeedsSelfieReauth: m4NeedsSelfieReauth ?? this.m4NeedsSelfieReauth,
      canCreateWork: canCreateWork ?? this.canCreateWork,
      canCreateChannel: canCreateChannel ?? this.canCreateChannel,
      canCreateDecision: canCreateDecision ?? this.canCreateDecision,
      referralSummary: clearReferralSummary
          ? null
          : (referralSummary ?? this.referralSummary),
      notificationChannels: notificationChannels ?? this.notificationChannels,
      memberProfile: memberProfile ?? this.memberProfile,
    );
  }
}

/// Manages light/dark/system theme preference safely in SharedPreferences.
class ThemeModeNotifier extends StateNotifier<ThemeMode> {
  static const String _prefKey = 'app_theme_mode';

  ThemeModeNotifier() : super(ThemeMode.system) {
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefKey);
    if (raw == 'light') {
      state = ThemeMode.light;
    } else if (raw == 'dark') {
      state = ThemeMode.dark;
    } else {
      state = ThemeMode.system;
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    state = mode;
    final prefs = await SharedPreferences.getInstance();
    final value = switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };
    await prefs.setString(_prefKey, value);
  }
}

final themeModeProvider = StateNotifierProvider<ThemeModeNotifier, ThemeMode>(
  (ref) => ThemeModeNotifier(),
);

final mobileApiClientProvider = Provider<MobileApiClient>(
  (ref) => MobileApiClient(),
);

typedef PushTokenResolver =
    Future<String?> Function({bool requestPermissionIfNeeded});

Future<String?> _defaultPushTokenResolver({
  bool requestPermissionIfNeeded = false,
}) => NotificationService().getFcmToken(
  requestPermissionIfNeeded: requestPermissionIfNeeded,
);

/// Manages shared workspace context, privacy disclosure and live server sync.
class ShellSessionNotifier extends StateNotifier<ShellSessionState> {
  static const String _activeOrgPrefPrefix = 'ertad_active_org_id_';
  static const String _activeGroupPrefPrefix = 'ertad_active_group_id_';
  static const String _lastMemberIdPrefKey = 'ertad_last_member_id';
  final MobileApiClient _api;
  final PushTokenResolver _pushTokenResolver;
  late final MobileRealtimeStream _realtime;
  StreamSubscription<String>? _tokenRefreshSub;
  StreamSubscription<MobileRealtimeSignal>? _realtimeSub;
  Timer? _realtimeDebounce;
  final Set<String> _pendingTopics = <String>{};
  DateTime? _lastTabSyncAt;
  bool _refreshing = false;
  bool _pendingRefresh = false;
  int _contextGeneration = 0;
  String? _capabilitiesOrgId;

  Stream<MobileRealtimeSignal> get realtimeSignals => _realtime.signals;

  ShellSessionNotifier(
    this._api, {
    bool autoConnect = false,
    PushTokenResolver? pushTokenResolver,
    Stream<String>? pushTokenRefreshStream,
  }) : _pushTokenResolver = pushTokenResolver ?? _defaultPushTokenResolver,
       super(const ShellSessionState()) {
    _realtime = MobileRealtimeStream(
      baseUrl: AppConfig.apiBaseUrl,
      tokenProvider: _api.getSessionToken,
    );
    _realtimeSub = _realtime.signals.listen(_onRealtimeSignal);
    _api.onUnauthorized = () {
      handleSessionExpired().ignore();
    };
    final tokenStream =
        pushTokenRefreshStream ?? NotificationService().onTokenRefresh;
    _tokenRefreshSub = tokenStream.listen((token) {
      if (token.trim().isNotEmpty && state.isAuthenticated) {
        _api
            .updateNotificationChannel(
              channel: 'push',
              enabled: true,
              handle: token.trim(),
            )
            .then((updated) {
              if (mounted) {
                state = state.copyWith(notificationChannels: updated);
              }
            })
            .catchError((_) {});
      }
    });
    if (autoConnect) {
      connectDevSession();
    }
  }

  @override
  void dispose() {
    _realtimeDebounce?.cancel();
    _realtimeSub?.cancel();
    _realtime.dispose();
    _tokenRefreshSub?.cancel();
    if (_api.onUnauthorized != null) {
      _api.onUnauthorized = null;
    }
    super.dispose();
  }

  void _syncRealtimeConnection() {
    if (state.isAuthenticated &&
        state.isLiveConnected &&
        state.isBiometricGateCleared &&
        !state.isOffline) {
      if (!_realtime.isConnected) {
        _realtime.start();
      }
    } else {
      _realtime.disconnect();
    }
  }

  void pauseRealtime() => _realtime.pause();

  void resumeRealtime() {
    if (state.isAuthenticated &&
        state.isLiveConnected &&
        state.isBiometricGateCleared) {
      _realtime.resume();
      refreshChannelsAndInbox().ignore();
    }
  }

  /// Throttled lightweight sync on tab switch when SSE is unavailable (e.g. unverified hybrid mode).
  void maybeRefreshOnTabSwitch() {
    if (!state.isAuthenticated || !state.isLiveConnected) return;
    if (state.isBiometricGateCleared && _realtime.isConnected) return;
    final now = DateTime.now();
    if (_lastTabSyncAt != null &&
        now.difference(_lastTabSyncAt!) < const Duration(seconds: 15)) {
      return;
    }
    _lastTabSyncAt = now;
    refreshWorkspace().ignore();
  }

  void _onRealtimeSignal(MobileRealtimeSignal signal) {
    if (!mounted || !state.isAuthenticated) return;
    if (signal.organizationId != null &&
        state.activeOrgId.isNotEmpty &&
        signal.organizationId != state.activeOrgId) {
      return;
    }
    _pendingTopics.add(signal.topic);
    _realtimeDebounce?.cancel();
    _realtimeDebounce = Timer(const Duration(milliseconds: 400), () {
      if (!mounted) return;
      final topics = Set<String>.from(_pendingTopics);
      _pendingTopics.clear();
      if (topics.contains('decision') ||
          topics.contains('work') ||
          topics.contains('review') ||
          topics.contains('membership')) {
        refreshWorkspace().ignore();
      } else if (topics.contains('channel') || topics.contains('inbox')) {
        refreshChannelsAndInbox().ignore();
      }
    });
  }

  static String _modeToWire(PrivacyDisclosureLevel level) {
    return switch (level) {
      PrivacyDisclosureLevel.privateHidden => 'private_hidden',
      PrivacyDisclosureLevel.sharedContextOptIn => 'shared_context_opt_in',
    };
  }

  static PrivacyDisclosureLevel _wireToMode(String? raw) {
    return switch (raw) {
      'shared_context_opt_in' => PrivacyDisclosureLevel.sharedContextOptIn,
      _ => PrivacyDisclosureLevel.privateHidden,
    };
  }

  Future<void> resetLocalAccountState({bool logoutServer = false}) async {
    _contextGeneration++;
    _capabilitiesOrgId = null;
    _realtimeDebounce?.cancel();
    _pendingTopics.clear();
    _realtime.disconnect();
    if (logoutServer) {
      await _api.logout();
      try {
        await GoogleSignIn().signOut();
      } catch (_) {}
    } else {
      await _api.clearStoredSession();
    }
    try {
      await StorageService().clearAccountIdentity();
      await OfflineActionQueue().clearAllNamespaces();
      await MediaCacheService.instance.clearAll();
      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys().toList()) {
        if (key == 'ertad_active_org_id' ||
            key == _lastMemberIdPrefKey ||
            key.startsWith(_activeOrgPrefPrefix) ||
            key.startsWith(_activeGroupPrefPrefix) ||
            key.startsWith('ertad_offline_cache_') ||
            key.startsWith('ertad_feed_cache_') ||
            key.startsWith('ertad_vote_receipt_')) {
          await prefs.remove(key);
        }
      }
    } catch (_) {}
    state = const ShellSessionState(
      hasHydratedSession: true,
      devPersona: DevPersona.member,
      hasManagerAuthority: false,
      canCreateWork: false,
      canCreateChannel: false,
      canCreateDecision: false,
      m4DeviceTrusted: true,
      m4NeedsSelfieReauth: false,
      isAuthenticated: false,
      isLiveConnected: false,
      isOffline: false,
    );
  }

  /// Restores a stored mobile session on cold launch without overwriting
  /// real Google accounts with dev personas.
  Future<void> hydrateSession() async {
    final hasSession = await _api.hasStoredSession();
    if (!hasSession) {
      state = state.copyWith(
        isAuthenticated: false,
        hasHydratedSession: true,
        isLoading: false,
      );
      return;
    }
    String restoredMemberId = state.memberId;
    if (restoredMemberId.isEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        restoredMemberId =
            prefs.getString(_lastMemberIdPrefKey)?.trim() ?? '';
      } catch (_) {}
    }
    state = state.copyWith(
      isAuthenticated: true,
      isLoading: true,
      isOffline: false,
      memberId: restoredMemberId.isNotEmpty ? restoredMemberId : state.memberId,
    );
    await refreshWorkspace();
    if (mounted) {
      state = state.copyWith(hasHydratedSession: true);
      if (state.isAuthenticated && state.isLiveConnected) {
        _syncPushChannelBestEffort().ignore();
      }
    }
  }

  /// Handles server 401 session expiration cleanly by returning to sign-in.
  Future<void> handleSessionExpired() async {
    await resetLocalAccountState(logoutServer: false);
    if (mounted) {
      state = state.copyWith(
        isAuthenticated: false,
        hasHydratedSession: true,
        isOffline: false,
        isLoading: false,
      );
    }
  }

  Future<void> _syncPushChannelBestEffort() async {
    try {
      if (!state.isAuthenticated) return;
      final existingPush = state.notificationChannels
          .where((c) => c['channel']?.toString() == 'push')
          .toList(growable: false);
      final alreadyRegistered =
          existingPush.isNotEmpty &&
          existingPush.first['enabled'] == true &&
          (existingPush.first['handleHint']?.toString().trim().isNotEmpty ??
              false);
      if (alreadyRegistered) return;
      final token = await _pushTokenResolver(requestPermissionIfNeeded: false);
      if (token == null || token.trim().isEmpty) return;
      final updated = await _api.updateNotificationChannel(
        channel: 'push',
        enabled: true,
        handle: token.trim(),
      );
      if (mounted) {
        state = state.copyWith(notificationChannels: updated);
      }
    } catch (_) {
      // Best-effort registration; user can toggle manually in settings.
    }
  }

  /// Authenticates an isolated member session using a Google OIDC ID token
  /// after wiping any previous account's in-memory state and local caches.
  Future<void> signInWithGoogleToken(
    String idToken, {
    String? emailHint,
  }) async {
    await resetLocalAccountState(logoutServer: false);
    state = state.copyWith(isLoading: true, isOffline: false);
    try {
      final loginRes = await _api.loginWithGoogle(idToken, emailHint: emailHint);
      final memberId = loginRes['memberId']?.toString().trim() ?? '';
      if (memberId.isNotEmpty) {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_lastMemberIdPrefKey, memberId);
        } catch (_) {}
      }
      state = state.copyWith(
        isAuthenticated: true,
        hasHydratedSession: true,
        memberId: memberId,
      );
      await refreshWorkspace();
      _syncPushChannelBestEffort().ignore();
    } catch (_) {
      state = state.copyWith(
        isLoading: false,
        isAuthenticated: false,
        hasHydratedSession: true,
      );
      rethrow;
    }
  }

  /// Connects using a local development persona session and loads real database state.
  Future<void> connectDevSession({
    DevPersona? targetPersona,
    bool rethrowOnError = false,
  }) async {
    final desired = targetPersona ?? state.devPersona;
    await resetLocalAccountState(logoutServer: false);
    state = state.copyWith(
      isLoading: true,
      isOffline: false,
      devPersona: desired,
    );
    try {
      final fetched = await _api.fetchDevPersonas();
      if (!fetched.enabled || fetched.personas.isEmpty) {
        state = state.copyWith(
          isLoading: false,
          isOffline: false,
          isAuthenticated: false,
          hasHydratedSession: true,
          isLiveConnected: false,
        );
        return;
      }

      final wireKind = desired == DevPersona.groupManager
          ? 'group_manager'
          : 'member';
      final chosen = fetched.personas.firstWhere(
        (p) => p.roleKind == wireKind,
        orElse: () => fetched.personas.first,
      );

      await _api.devLogin(chosen.id);
      if (chosen.memberId.isNotEmpty) {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_lastMemberIdPrefKey, chosen.memberId);
        } catch (_) {}
      }
      state = state.copyWith(
        isAuthenticated: true,
        hasHydratedSession: true,
        memberId: chosen.memberId,
        devPersonas: fetched.personas,
        devPersona: chosen.roleKind == 'group_manager'
            ? DevPersona.groupManager
            : DevPersona.member,
      );
      await refreshWorkspace();
      _syncPushChannelBestEffort().ignore();
    } catch (e) {
      debugPrint('[ShellSession] connectDevSession failed: $e');
      state = state.copyWith(
        isLoading: false,
        isOffline: true,
        isAuthenticated: false,
        hasHydratedSession: true,
        isLiveConnected: false,
      );
      if (rethrowOnError) rethrow;
    }
  }

  /// Reloads workspace bootstrap + domain snapshots from the database API.
  Future<void> refreshWorkspace() async {
    if (_refreshing) {
      _pendingRefresh = true;
      return;
    }
    _refreshing = true;
    final int runGeneration = _contextGeneration;
    try {
      String? persistedOrgId;
      final ns = state.memberNamespace;
      if (state.activeOrgId.isEmpty) {
        try {
          final prefs = await SharedPreferences.getInstance();
          persistedOrgId = prefs.getString('$_activeOrgPrefPrefix$ns');
        } catch (_) {}
      }
      final boot = await _api.fetchWorkspaceBootstrap();
      if (runGeneration != _contextGeneration) return;
      final workOrgs = (boot['work'] as List? ?? const []);
      final decOrgs = (boot['decisions'] as List? ?? const []);
      final chOrgs = (boot['channels'] as List? ?? const []);
      final unitsOrgs = (boot['units'] as List? ?? const []);
      final parsedGroups = (boot['groups'] as List? ?? const [])
          .whereType<Map>()
          .map(
            (m) => GroupContextSummary.fromJson(Map<String, dynamic>.from(m)),
          )
          .where((g) => g.organizationId.isNotEmpty && g.unitId.isNotEmpty)
          .toList(growable: false);
      final sourceOrgs = unitsOrgs.isNotEmpty
          ? unitsOrgs
          : workOrgs.isNotEmpty
          ? workOrgs
          : decOrgs.isNotEmpty
          ? decOrgs
          : chOrgs;

      final List<OrgContextSummary> parsedOrgs = sourceOrgs
          .map((raw) {
            final m = Map<String, dynamic>.from(raw as Map);
            final explicitUnit = m['unitName']?.toString().trim();
            return OrgContextSummary(
              id: m['id']?.toString() ?? '',
              name: m['name']?.toString() ?? 'ERTAD',
              unitName: (explicitUnit != null && explicitUnit.isNotEmpty)
                  ? explicitUnit
                  : '',
              roleLabel: state.isGroupManager ? 'Group Manager' : 'Member',
            );
          })
          .where((o) => o.id.isNotEmpty)
          .toList();

      final orgId = parsedOrgs.isNotEmpty
          ? (parsedOrgs.any((o) => o.id == state.activeOrgId)
                ? state.activeOrgId
                : (persistedOrgId != null &&
                      parsedOrgs.any((o) => o.id == persistedOrgId))
                ? persistedOrgId
                : parsedOrgs.first.id)
          : '';

      final orgGroups = parsedGroups
          .where((g) => g.organizationId == orgId)
          .toList(growable: false);
      String? persistedGroupId;
      if (state.activeGroupUnitId == null && orgGroups.isNotEmpty) {
        try {
          final prefs = await SharedPreferences.getInstance();
          persistedGroupId = prefs.getString(
            '$_activeGroupPrefPrefix${ns}_$orgId',
          );
        } catch (_) {}
      }
      final String? resolvedGroupUnitId;
      if (orgGroups.isEmpty) {
        resolvedGroupUnitId = null;
      } else if (state.activeGroupUnitId != null &&
          orgGroups.any((g) => g.unitId == state.activeGroupUnitId)) {
        resolvedGroupUnitId = state.activeGroupUnitId;
      } else if (persistedGroupId != null &&
          orgGroups.any((g) => g.unitId == persistedGroupId)) {
        resolvedGroupUnitId = persistedGroupId;
      } else {
        resolvedGroupUnitId = orgGroups
            .firstWhere((g) => g.isPrimary, orElse: () => orgGroups.first)
            .unitId;
      }
      if (runGeneration != _contextGeneration) return;

      final summary = Map<String, dynamic>.from(
        boot['summary'] as Map? ?? const {},
      );
      final inbox = Map<String, dynamic>.from(
        boot['inbox'] as Map? ?? const {},
      );
      final urgent = (summary['urgent'] as List? ?? const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final bool hasServerManager =
          ((boot['reviews'] as List?)?.isNotEmpty ?? false) ||
          (((summary['pendingReviews'] as num?)?.toInt() ?? 0) > 0);
      final bool effectiveManager =
          hasServerManager ||
          (AppConfig.devWorkspace && state.devPersona == DevPersona.groupManager);

      int unreadCh = 0;
      for (final rawCh in chOrgs) {
        if (rawCh is Map && rawCh['unread'] is num) {
          unreadCh += (rawCh['unread'] as num).toInt();
        }
      }

      PrivacyDisclosureLevel privacyLevel = state.privacyLevel;
      String? displayName = state.optInDisplayName;
      List<Poll> polls = state.livePolls;
      List<Poll> historyPolls = state.historyPolls;
      List<Map<String, dynamic>> workItems = state.liveWorkItems;
      List<Map<String, dynamic>> myWork = state.myWorkItems;
      List<Map<String, dynamic>> historyWork = state.historyWorkItems;
      List<Map<String, dynamic>> reviewWork = effectiveManager
          ? state.reviewWorkItems
          : const [];
      List<Map<String, dynamic>> reviewsList = effectiveManager
          ? state.pendingReviews
          : const [];
      List<Map<String, dynamic>> events = state.liveEvents;
      List<Map<String, dynamic>> channels = state.liveChannels;
      List<Map<String, dynamic>> inboxItems = state.liveInboxItems;
      List<Map<String, dynamic>> pendingAdmissions = state.pendingAdmissions;
      String pointsBalance = state.contributionBalance;
      List<Map<String, dynamic>> pointsEntries = state.contributionEntries;
      bool canCreateWork = false;
      bool canCreateChannel = false;
      bool canCreateDecision = false;
      int liveInboxUnread = (inbox['unread'] as num?)?.toInt() ?? 0;

      Future<Map<String, dynamic>?> fetchM4StatusSafe() async {
        try {
          String? deviceId;
          try {
            deviceId = await StorageService().getOrCreateInstallationId();
          } catch (_) {}
          return await _api.fetchM4Status(deviceId: deviceId);
        } catch (_) {
          return null;
        }
      }

      Map<String, dynamic>? m4;
      String resolvedAssuranceLevel = state.m4AssuranceLevel;
      bool resolvedNeedsSelfieReauth = state.m4NeedsSelfieReauth;

      if (orgId.isNotEmpty && !orgId.startsWith('org-')) {
        final preResults = await Future.wait<Object?>([
          _api.fetchPrivacy(orgId),
          fetchM4StatusSafe(),
        ]);
        if (runGeneration != _contextGeneration) return;
        final priv = preResults[0] as Map<String, dynamic>;
        m4 = preResults[1] as Map<String, dynamic>?;
        privacyLevel = _wireToMode(priv['disclosureMode']?.toString());
        displayName = priv['displayName']?.toString();

        resolvedAssuranceLevel = m4 != null
            ? (m4['assuranceLevel']?.toString() ?? state.m4AssuranceLevel)
            : state.m4AssuranceLevel;
        resolvedNeedsSelfieReauth = m4 != null
            ? m4['needsSelfieReauth'] == true
            : state.m4NeedsSelfieReauth;
        final bool biometricReady =
            m4 == null ||
            resolvedAssuranceLevel == 'biometric_verified' ||
            m4['authProfile']?.toString() == 'google_only';

        Future<List<Map<String, dynamic>>> allowBiometric403List(
          Future<List<Map<String, dynamic>>> request,
        ) => request.catchError(
          (_) => <Map<String, dynamic>>[],
          test: (err) => err is MobileApiException && err.statusCode == 403,
        );

        final String capabilitiesCacheKey =
            '$orgId:${effectiveManager ? 'mgr' : 'mem'}:$resolvedAssuranceLevel';
        final bool loadCapabilities = _capabilitiesOrgId != capabilitiesCacheKey;
        bool capabilitiesSucceeded = true;
        Future<List<Map<String, dynamic>>?> optionalCapability(
          Future<List<Map<String, dynamic>>> request,
        ) => request
            .then<List<Map<String, dynamic>>?>((value) => value)
            .catchError((err) {
              if (err is! MobileApiException || err.statusCode != 403) {
                capabilitiesSucceeded = false;
              }
              return <Map<String, dynamic>>[];
            });

        final results = await Future.wait([
          allowBiometric403List(
            _api.fetchDecisions(
              organizationId: orgId,
              view: 'open',
              unitId: resolvedGroupUnitId,
            ),
          ),
          allowBiometric403List(
            _api.fetchWorkItems(
              organizationId: orgId,
              view: 'open',
              unitId: resolvedGroupUnitId,
            ),
          ),
          allowBiometric403List(
            _api.fetchEvents(
              organizationId: orgId,
              status: 'open',
              unitId: resolvedGroupUnitId,
            ),
          ),
          biometricReady
              ? allowBiometric403List(
                  _api.fetchChannels(
                    organizationId: orgId,
                    view: 'active',
                    kind: 'member_all',
                    unitId: resolvedGroupUnitId,
                  ),
                )
              : Future<List<Map<String, dynamic>>>.value(
                  const <Map<String, dynamic>>[],
                ),
          _api
              .fetchInbox(organizationId: orgId, view: 'all')
              .catchError(
                (_) => const <String, dynamic>{},
                test: (err) =>
                    err is MobileApiException && err.statusCode == 403,
              ),
          _api
              .fetchDecisions(
                organizationId: orgId,
                view: 'closed',
                unitId: resolvedGroupUnitId,
              )
              .catchError((_) => <Map<String, dynamic>>[]),
          _api
              .fetchWorkItems(
                organizationId: orgId,
                view: 'mine',
                unitId: resolvedGroupUnitId,
              )
              .catchError((_) => <Map<String, dynamic>>[]),
          _api
              .fetchWorkItems(
                organizationId: orgId,
                view: 'completed',
                unitId: resolvedGroupUnitId,
              )
              .catchError((_) => <Map<String, dynamic>>[]),
          _api
              .fetchContributionPoints(organizationId: orgId)
              .catchError((_) => const <String, dynamic>{}),
          loadCapabilities
              ? optionalCapability(_api.fetchWorkUnits(organizationId: orgId))
              : Future<List<Map<String, dynamic>>?>.value(null),
          loadCapabilities
              ? (biometricReady
                    ? optionalCapability(
                        _api.fetchChannelUnits(organizationId: orgId),
                      )
                    : Future<List<Map<String, dynamic>>?>.value(
                        const <Map<String, dynamic>>[],
                      ))
              : Future<List<Map<String, dynamic>>?>.value(null),
          loadCapabilities
              ? optionalCapability(
                  _api.fetchDecisionAudiences(organizationId: orgId),
                )
              : Future<List<Map<String, dynamic>>?>.value(null),
          _api
              .fetchMyTerritoryGroups(organizationId: orgId)
              .catchError((_) => const <String, dynamic>{}),
          if (effectiveManager) ...[
            _api
                .fetchWorkItems(
                  organizationId: orgId,
                  view: 'needs_review',
                  unitId: resolvedGroupUnitId,
                )
                .catchError((_) => <Map<String, dynamic>>[]),
            _api
                .fetchReviews(organizationId: orgId, view: 'pending')
                .catchError((_) => <Map<String, dynamic>>[]),
          ],
        ]);
        if (runGeneration != _contextGeneration) return;
        polls = (results[0] as List<Map<String, dynamic>>)
            .map(decisionJsonToPoll)
            .toList();
        workItems = results[1] as List<Map<String, dynamic>>;
        events = results[2] as List<Map<String, dynamic>>;
        channels = results[3] as List<Map<String, dynamic>>;
        final inboxPayload = results[4] as Map<String, dynamic>;
        historyPolls = (results[5] as List<Map<String, dynamic>>)
            .map(decisionJsonToPoll)
            .toList();
        myWork = results[6] as List<Map<String, dynamic>>;
        historyWork = results[7] as List<Map<String, dynamic>>;
        final ptsPayload = results[8] as Map<String, dynamic>;
        final rawWorkUnits = results[9] as List<Map<String, dynamic>>?;
        final rawChannelUnits = results[10] as List<Map<String, dynamic>>?;
        final rawDecisionAudiences = results[11] as List<Map<String, dynamic>>?;
        canCreateWork = rawWorkUnits != null
            ? rawWorkUnits.isNotEmpty
            : state.canCreateWork;
        canCreateChannel = rawChannelUnits != null
            ? rawChannelUnits.isNotEmpty
            : state.canCreateChannel;
        canCreateDecision = rawDecisionAudiences != null
            ? rawDecisionAudiences.isNotEmpty
            : state.canCreateDecision;
        if (loadCapabilities && capabilitiesSucceeded) {
          _capabilitiesOrgId = capabilitiesCacheKey;
        }
        final territoryPayload = results[12] as Map<String, dynamic>;
        pendingAdmissions =
            (territoryPayload['pendingAdmissions'] as List? ?? const [])
                .whereType<Map>()
                .map(Map<String, dynamic>.from)
                .toList(growable: false);
        if (effectiveManager && results.length >= 15) {
          reviewWork = results[13] as List<Map<String, dynamic>>;
          reviewsList = results[14] as List<Map<String, dynamic>>;
        }
        pointsBalance = ptsPayload['balance']?.toString() ?? '0';
        pointsEntries = (ptsPayload['entries'] as List? ?? const [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();

        inboxItems = (inboxPayload['items'] as List? ?? const [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        if (inboxPayload['unread'] is num) {
          liveInboxUnread = (inboxPayload['unread'] as num).toInt();
        }
        int channelUnreadSum = 0;
        for (final ch in channels) {
          final muted = ch['muted'] == true;
          if (!muted) {
            channelUnreadSum +=
                ((ch['unreadCount'] ?? ch['unread']) as num?)?.toInt() ?? 0;
          }
        }
        unreadCh = channelUnreadSum;
      } else {
        m4 = await fetchM4StatusSafe();
        if (runGeneration != _contextGeneration) return;
        resolvedAssuranceLevel = m4 != null
            ? (m4['assuranceLevel']?.toString() ?? state.m4AssuranceLevel)
            : state.m4AssuranceLevel;
        resolvedNeedsSelfieReauth = m4 != null
            ? m4['needsSelfieReauth'] == true
            : state.m4NeedsSelfieReauth;
      }

      final bool hasLiveDomainSnapshot =
          orgId.isNotEmpty && !orgId.startsWith('org-');
      final votedPollIds = <String>{
        for (final poll in polls)
          if (poll.hasVoted) poll.id,
      };
      final actedEventIds = <String>{
        for (final ev in events)
          if (ev['myRsvp'] is Map &&
              const {
                'going',
                'checked_in',
              }.contains((ev['myRsvp'] as Map)['status']?.toString()))
            ev['id']?.toString() ?? '',
      };
      final actedWorkIds = <String>{
        for (final w in myWork)
          if ((w['id']?.toString() ?? '').isNotEmpty) w['id'].toString(),
        for (final w in workItems)
          if (const {
            'applied',
            'reserved',
            'assigned',
            'in_progress',
            'submitted',
            'verified',
          }.contains((w['myStatus']?.toString() ?? '').toLowerCase()))
            w['id']?.toString() ?? '',
      };
      final filteredUrgent = hasLiveDomainSnapshot
          ? urgent
                .where((item) {
                  final kind = (item['kind']?.toString() ?? '').toLowerCase();
                  final id = item['id']?.toString() ?? '';
                  if (kind == 'decision' && votedPollIds.contains(id)) {
                    return false;
                  }
                  if (kind == 'event' && actedEventIds.contains(id)) {
                    return false;
                  }
                  if (kind == 'work' && actedWorkIds.contains(id)) {
                    return false;
                  }
                  return true;
                })
                .toList(growable: false)
          : urgent;

      final int derivedOpenDecisions = hasLiveDomainSnapshot
          ? polls.where((p) => p.isActive && !p.hasVoted).length
          : (summary['openDecisions'] as num?)?.toInt() ?? 0;
      final int derivedOpenWork = hasLiveDomainSnapshot
          ? workItems
                .where((w) => !actedWorkIds.contains(w['id']?.toString() ?? ''))
                .length
          : (summary['openWork'] as num?)?.toInt() ?? 0;

      if (runGeneration != _contextGeneration) return;
      state = state.copyWith(
        organizations: parsedOrgs,
        activeOrgId: orgId,
        groups: parsedGroups,
        activeGroupUnitId: resolvedGroupUnitId,
        clearActiveGroupUnitId: resolvedGroupUnitId == null,
        pendingAdmissions: pendingAdmissions,
        privacyLevel: privacyLevel,
        optInDisplayName: displayName,
        clearOptInDisplayName: displayName == null,
        unreadInboxCount: liveInboxUnread,
        unreadMessagesCount: unreadCh,
        pendingActionsCount: filteredUrgent.length,
        openWorkCount: derivedOpenWork,
        upcomingEvents48h: (summary['upcomingEvents48h'] as num?)?.toInt() ?? 0,
        openDecisionsCount: derivedOpenDecisions,
        pendingReviewsCount: (summary['pendingReviews'] as num?)?.toInt() ?? 0,
        hasManagerAuthority:
            hasServerManager ||
            canCreateWork ||
            canCreateChannel ||
            canCreateDecision,
        canCreateWork: canCreateWork,
        canCreateChannel: canCreateChannel,
        canCreateDecision: canCreateDecision,
        urgentItems: filteredUrgent,
        livePolls: polls,
        historyPolls: historyPolls,
        liveWorkItems: workItems,
        myWorkItems: myWork,
        historyWorkItems: historyWork,
        reviewWorkItems: reviewWork,
        pendingReviews: reviewsList,
        liveEvents: events,
        liveChannels: channels,
        liveInboxItems: inboxItems,
        contributionBalance: pointsBalance,
        contributionEntries: pointsEntries,
        isAuthenticated: true,
        isOffline: false,
        isLiveConnected: true,
        isLoading: false,
      );

      final enrichmentResults = await Future.wait<Object?>([
        orgId.isNotEmpty && !orgId.startsWith('org-')
            ? _api
                  .fetchReferralSummary(organizationId: orgId)
                  .then<Map<String, dynamic>?>((v) => v)
                  .catchError((_) => null)
            : Future<Map<String, dynamic>?>.value(null),
        _api
            .fetchNotificationChannels()
            .then<List<Map<String, dynamic>>?>((v) => v)
            .catchError((_) => null),
        _api
            .fetchMemberProfile()
            .then<Map<String, dynamic>?>((v) => v)
            .catchError((_) => null),
      ]);
      if (runGeneration != _contextGeneration) return;

      final refSum = enrichmentResults[0] as Map<String, dynamic>?;
      final chList = enrichmentResults[1] as List<Map<String, dynamic>>?;
      final prof = enrichmentResults[2] as Map<String, dynamic>?;
      final resolvedMemberId =
          prof?['memberId']?.toString().trim().isNotEmpty == true
          ? prof!['memberId'].toString().trim()
          : (state.memberId.isNotEmpty ? state.memberId : 'default');
      if (resolvedMemberId != 'default') {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_lastMemberIdPrefKey, resolvedMemberId);
        } catch (_) {}
      }
      final queue = OfflineActionQueue(namespace: resolvedMemberId);
      await queue.flushDetailed(_api);
      final qCount = await queue.count();
      if (runGeneration != _contextGeneration) return;

      state = state.copyWith(
        memberId: prof?['memberId']?.toString().trim() ?? state.memberId,
        m4AssuranceLevel: resolvedAssuranceLevel,
        m4SodCscaVerified: m4 != null
            ? m4['sodCscaVerified'] == true
            : state.m4SodCscaVerified,
        m4RequireDeviceAttestation: m4 != null
            ? m4['requireDeviceAttestation'] != false
            : state.m4RequireDeviceAttestation,
        m4DeviceTrusted: m4 != null
            ? m4['deviceTrusted'] != false
            : state.m4DeviceTrusted,
        m4NeedsSelfieReauth: resolvedNeedsSelfieReauth,
        referralSummary: refSum ?? state.referralSummary,
        notificationChannels: chList ?? state.notificationChannels,
        memberProfile: prof ?? state.memberProfile,
        pendingOfflineActionsCount: qCount,
      );
      await _persistOfflineSnapshot(orgId, resolvedGroupUnitId);
      _syncRealtimeConnection();
    } catch (err) {
      if (runGeneration != _contextGeneration) return;
      if (err is MobileApiException && err.statusCode == 401) {
        await handleSessionExpired();
        return;
      }
      if (err is MobileApiException &&
          err.statusCode == 429 &&
          state.isLiveConnected) {
        state = state.copyWith(isLoading: false);
        return;
      }
      await _restoreOfflineSnapshotIfEmpty(
        state.activeOrgId,
        state.activeGroupUnitId,
      );
      final qCount = await OfflineActionQueue(
        namespace: state.memberNamespace,
      ).count().catchError((_) => state.pendingOfflineActionsCount);
      state = state.copyWith(
        isLoading: false,
        isOffline: true,
        pendingOfflineActionsCount: qCount,
      );
    } finally {
      _refreshing = false;
      if (_pendingRefresh) {
        _pendingRefresh = false;
        Future<void>.microtask(refreshWorkspace);
      }
    }
  }

  /// Lightweight channel + unread sync used when closing a message thread
  /// without firing a full workspace refresh storm.
  Future<void> refreshChannelsAndInbox() async {
    final orgId = state.activeOrgId;
    if (!state.isLiveConnected || orgId.isEmpty || orgId.startsWith('org-')) {
      return;
    }
    final int runGeneration = _contextGeneration;
    try {
      final results = await Future.wait<Object?>([
        state.isBiometricGateCleared
            ? _api
                  .fetchChannels(
                    organizationId: orgId,
                    view: 'active',
                    kind: 'member_all',
                    unitId: state.activeGroupUnitId,
                  )
                  .catchError(
                    (_) => state.liveChannels,
                    test: (err) =>
                        err is MobileApiException && err.statusCode == 403,
                  )
            : Future<List<Map<String, dynamic>>>.value(
                const <Map<String, dynamic>>[],
              ),
        _api.fetchInbox(organizationId: orgId, view: 'all').catchError((_) {
          return <String, dynamic>{
            'items': state.liveInboxItems,
            'unread': state.unreadInboxCount,
          };
        }),
      ]);
      if (runGeneration != _contextGeneration) return;
      final channels = results[0] as List<Map<String, dynamic>>;
      final inboxPayload = results[1] as Map<String, dynamic>;
      int unreadCh = 0;
      for (final ch in channels) {
        if (ch['muted'] != true) {
          unreadCh +=
              ((ch['unreadCount'] ?? ch['unread']) as num?)?.toInt() ?? 0;
        }
      }
      final inboxItems = (inboxPayload['items'] as List? ?? const [])
          .whereType<Map>()
          .map(Map<String, dynamic>.from)
          .toList(growable: false);
      final unreadInbox =
          (inboxPayload['unread'] as num?)?.toInt() ?? state.unreadInboxCount;
      state = state.copyWith(
        liveChannels: channels,
        unreadMessagesCount: unreadCh,
        liveInboxItems: inboxItems,
        unreadInboxCount: unreadInbox,
      );
    } catch (_) {}
  }

  Future<void> refreshOfflineQueueCount() async {
    try {
      final count = await OfflineActionQueue(
        namespace: state.memberNamespace,
      ).count();
      state = state.copyWith(pendingOfflineActionsCount: count);
    } catch (_) {}
  }

  Future<OfflineFlushResult> syncOfflineQueue() async {
    final queue = OfflineActionQueue(namespace: state.memberNamespace);
    final res = await queue.flushDetailed(_api);
    state = state.copyWith(pendingOfflineActionsCount: res.remaining);
    if (res.flushed > 0) {
      await refreshWorkspace();
    }
    return res;
  }

  Future<void> _persistOfflineSnapshot(
    String orgId,
    String? groupUnitId,
  ) async {
    if (orgId.isEmpty || orgId.startsWith('org-')) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final groupKey = (groupUnitId != null && groupUnitId.isNotEmpty)
          ? groupUnitId
          : 'all';
      final payload = jsonEncode(<String, dynamic>{
        'work': state.liveWorkItems.take(25).toList(growable: false),
        'myWork': state.myWorkItems.take(25).toList(growable: false),
        'events': state.liveEvents.take(25).toList(growable: false),
        'channels': state.liveChannels.take(25).toList(growable: false),
        'balance': state.contributionBalance,
      });
      await prefs.setString(
        'ertad_offline_cache_${state.memberNamespace}_${orgId}_$groupKey',
        payload,
      );
    } catch (_) {
      // Cache persistence is best-effort only.
    }
  }

  Future<void> _restoreOfflineSnapshotIfEmpty(
    String orgId,
    String? groupUnitId,
  ) async {
    if (orgId.isEmpty) return;
    if (state.liveWorkItems.isNotEmpty ||
        state.liveEvents.isNotEmpty ||
        state.liveChannels.isNotEmpty) {
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final groupKey = (groupUnitId != null && groupUnitId.isNotEmpty)
          ? groupUnitId
          : 'all';
      final raw = prefs.getString(
        'ertad_offline_cache_${state.memberNamespace}_${orgId}_$groupKey',
      );
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      List<Map<String, dynamic>> readList(String k) {
        final v = decoded[k];
        if (v is! List) return const [];
        return v.whereType<Map>().map(Map<String, dynamic>.from).toList();
      }

      state = state.copyWith(
        liveWorkItems: readList('work'),
        myWorkItems: readList('myWork'),
        liveEvents: readList('events'),
        liveChannels: readList('channels'),
        contributionBalance:
            decoded['balance']?.toString() ?? state.contributionBalance,
      );
    } catch (_) {
      // Ignore corrupt cache entries safely.
    }
  }

  void selectOrganization(String orgId) {
    if (state.organizations.any((o) => o.id == orgId) &&
        state.activeOrgId != orgId) {
      _contextGeneration++;
      state = state.copyWith(
        activeOrgId: orgId,
        clearActiveGroupUnitId: true,
        pendingAdmissions: const [],
        unreadMessagesCount: 0,
        isLoading: true,
        urgentItems: const [],
        livePolls: const [],
        historyPolls: const [],
        liveWorkItems: const [],
        myWorkItems: const [],
        historyWorkItems: const [],
        reviewWorkItems: const [],
        pendingReviews: const [],
        liveEvents: const [],
        liveChannels: const [],
        liveInboxItems: const [],
        contributionBalance: '0',
        contributionEntries: const [],
        clearReferralSummary: true,
      );
      SharedPreferences.getInstance()
          .then(
            (prefs) => prefs.setString(
              '$_activeOrgPrefPrefix${state.memberNamespace}',
              orgId,
            ),
          )
          .catchError((_) => false);
      if (state.isLiveConnected) {
        refreshWorkspace();
      }
    }
  }

  void selectGroup(String unitId) {
    if (state.activeOrgGroups.any((g) => g.unitId == unitId) &&
        state.activeGroupUnitId != unitId) {
      _contextGeneration++;
      state = state.copyWith(
        activeGroupUnitId: unitId,
        unreadMessagesCount: 0,
        isLoading: true,
        livePolls: const [],
        historyPolls: const [],
        liveWorkItems: const [],
        myWorkItems: const [],
        historyWorkItems: const [],
        reviewWorkItems: const [],
        liveEvents: const [],
        liveChannels: const [],
      );
      SharedPreferences.getInstance()
          .then(
            (prefs) => prefs.setString(
              '$_activeGroupPrefPrefix${state.memberNamespace}_${state.activeOrgId}',
              unitId,
            ),
          )
          .catchError((_) => false);
      if (state.isLiveConnected) {
        refreshWorkspace();
      }
    }
  }

  Future<void> setPrimaryGroup(String membershipId) async {
    if (!state.isLiveConnected || state.activeOrgId.startsWith('org-')) return;
    await _api.setPrimaryLocalGroup(
      organizationId: state.activeOrgId,
      membershipId: membershipId,
    );
    await refreshWorkspace();
  }

  Future<Map<String, dynamic>> requestGroupAdmission({
    required String unitId,
    required String reason,
    String? organizationId,
    String? idempotencyKey,
  }) async {
    final targetOrgId = (organizationId != null && organizationId.isNotEmpty)
        ? organizationId
        : state.activeOrgId;
    final res = await _api.requestGroupAdmission(
      organizationId: targetOrgId,
      unitId: unitId,
      reason: reason,
      idempotencyKey: idempotencyKey,
    );
    await refreshWorkspace();
    return res;
  }

  Future<void> setPrivacyLevel(
    PrivacyDisclosureLevel level, {
    String? displayName,
  }) async {
    final previousLevel = state.privacyLevel;
    final previousDisplayName = state.optInDisplayName;
    state = state.copyWith(
      privacyLevel: level,
      optInDisplayName: displayName,
      clearOptInDisplayName: level == PrivacyDisclosureLevel.privateHidden,
    );
    if (state.isLiveConnected && !state.activeOrgId.startsWith('org-')) {
      try {
        final updated = await _api.updatePrivacy(
          organizationId: state.activeOrgId,
          disclosureMode: _modeToWire(level),
          displayName: displayName,
        );
        state = state.copyWith(
          privacyLevel: _wireToMode(updated['disclosureMode']?.toString()),
          optInDisplayName: updated['displayName']?.toString(),
          clearOptInDisplayName: updated['displayName'] == null,
        );
      } catch (_) {
        state = state.copyWith(
          privacyLevel: previousLevel,
          optInDisplayName: previousDisplayName,
          clearOptInDisplayName: previousDisplayName == null,
        );
        rethrow;
      }
    }
  }

  Future<void> signOut() => resetLocalAccountState(logoutServer: true);

  Future<void> setDevPersona(DevPersona persona) async {
    state = state.copyWith(devPersona: persona);
    if (AppConfig.devWorkspace) {
      await connectDevSession(targetPersona: persona, rethrowOnError: true);
    }
  }

  Future<void> markInboxEntryRead({
    required String source,
    required String id,
    required int version,
  }) async {
    if (!state.isLiveConnected || state.activeOrgId.startsWith('org-')) return;
    await _api.markInboxRead(
      organizationId: state.activeOrgId,
      source: source,
      id: id,
      version: version,
    );
    try {
      final inboxPayload = await _api.fetchInbox(
        organizationId: state.activeOrgId,
        view: 'all',
      );
      final items = (inboxPayload['items'] as List? ?? const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(growable: false);
      final unread = (inboxPayload['unread'] as num?)?.toInt();
      state = state.copyWith(
        liveInboxItems: items,
        unreadInboxCount: unread ?? state.unreadInboxCount,
      );
    } catch (_) {
      // Avoid burst-refresh storms on single inbox read acknowledgements.
    }
  }

  Future<void> markAllInboxRead() async {
    if (!state.isLiveConnected || state.activeOrgId.startsWith('org-')) return;
    final unreadItems = state.liveInboxItems
        .where((e) => e['unread'] == true)
        .toList(growable: false);
    if (unreadItems.isEmpty) return;
    for (final item in unreadItems) {
      final source = item['source']?.toString() ?? '';
      final id = item['id']?.toString() ?? '';
      final version = (item['version'] as num?)?.toInt() ?? 1;
      if (source.isEmpty || id.isEmpty) continue;
      try {
        await _api.markInboxRead(
          organizationId: state.activeOrgId,
          source: source,
          id: id,
          version: version,
        );
      } catch (_) {}
    }
    await refreshChannelsAndInbox();
  }

  Future<Map<String, dynamic>?> openDirectChat(String peerId) async {
    if (!state.isLiveConnected || state.activeOrgId.startsWith('org-')) {
      return null;
    }
    final ch = await _api.openDirectChannel(
      organizationId: state.activeOrgId,
      peerId: peerId,
    );
    await refreshWorkspace();
    return ch;
  }

  Future<Map<String, dynamic>?> openDirectChatMulti(
    List<String> peerIds, {
    String? title,
  }) async {
    if (!state.isLiveConnected ||
        state.activeOrgId.startsWith('org-') ||
        peerIds.isEmpty) {
      return null;
    }
    if (peerIds.length == 1 && (title == null || title.trim().isEmpty)) {
      return openDirectChat(peerIds.first);
    }
    final ch = await _api.openDirectChannel(
      organizationId: state.activeOrgId,
      peerIds: peerIds,
      title: title,
    );
    await refreshWorkspace();
    return ch;
  }

  Future<Map<String, dynamic>?> addMembersToDirectChat(
    String channelId,
    List<String> peerIds,
  ) async {
    if (!state.isLiveConnected ||
        state.activeOrgId.startsWith('org-') ||
        peerIds.isEmpty) {
      return null;
    }
    final ch = await _api.addDirectChannelMembers(
      organizationId: state.activeOrgId,
      channelId: channelId,
      peerIds: peerIds,
    );
    await refreshWorkspace();
    return ch;
  }

  Future<Map<String, dynamic>> redeemReferralCode(
    String code, {
    String? organizationId,
  }) async {
    final orgId = (organizationId != null && organizationId.isNotEmpty)
        ? organizationId
        : state.activeOrgId;
    final res = await _api.redeemReferralCode(
      organizationId: orgId,
      code: code,
    );
    state = state.copyWith(referralSummary: res);
    await refreshWorkspace();
    return res;
  }

  Future<void> updateNotificationChannel({
    required String channel,
    required bool enabled,
    String? handle,
  }) async {
    String? resolvedHandle = handle;
    if (channel == 'push' &&
        enabled &&
        (resolvedHandle == null || resolvedHandle.trim().isEmpty)) {
      resolvedHandle = await _pushTokenResolver(
        requestPermissionIfNeeded: true,
      );
    }
    final updated = await _api.updateNotificationChannel(
      channel: channel,
      enabled: enabled,
      handle: resolvedHandle,
    );
    state = state.copyWith(notificationChannels: updated);
    if (channel != 'push' &&
        resolvedHandle != null &&
        resolvedHandle.trim().isNotEmpty) {
      try {
        await StorageService().saveNotificationHandle(
          state.memberNamespace,
          channel,
          resolvedHandle.trim(),
        );
      } catch (_) {}
    }
  }

  Future<void> updateMemberPhone({String? phone, bool clear = false}) async {
    final updated = await _api.updateMemberPhone(phone: phone, clear: clear);
    state = state.copyWith(memberProfile: updated);
    try {
      final storage = StorageService();
      final cleanPhone = phone?.trim() ?? '';
      if (clear || cleanPhone.isEmpty) {
        await storage.deleteMemberPhone(state.memberNamespace);
      } else {
        await storage.saveMemberPhone(state.memberNamespace, cleanPhone);
      }
    } catch (_) {}
  }

  Future<void> updateMemberRegion({
    String? regionCode,
    bool clear = false,
  }) async {
    final clean = (clear ? '' : (regionCode ?? '')).trim().toUpperCase();
    if (state.isLiveConnected) {
      final updated = await _api.updateMemberRegion(
        regionCode: clean.isNotEmpty ? clean : null,
        clear: clear || clean.isEmpty,
      );
      state = state.copyWith(memberProfile: updated);
    }
    try {
      await StorageService().saveMemberRegionCode(state.memberNamespace, clean);
    } catch (_) {}
  }

  Future<void> bindGoogleAccount(
    String idToken, {
    String? emailHint,
    bool makePrimary = false,
  }) async {
    await _api.bindGoogleIdentity(
      idToken,
      emailHint: emailHint,
      makePrimary: makePrimary,
    );
    await refreshWorkspace();
  }

  Future<void> setPrimaryGoogleAccount(String accountId) async {
    await _api.setPrimaryGoogleAccount(accountId);
    await refreshWorkspace();
  }

  Future<void> removeGoogleAccount(String accountId) async {
    await _api.removeGoogleAccount(accountId);
    await refreshWorkspace();
  }

  void updateCounts({int? inbox, int? messages, int? pendingActions}) {
    state = state.copyWith(
      unreadInboxCount: inbox ?? state.unreadInboxCount,
      unreadMessagesCount: messages ?? state.unreadMessagesCount,
      pendingActionsCount: pendingActions ?? state.pendingActionsCount,
    );
  }
}

final shellSessionProvider =
    StateNotifierProvider<ShellSessionNotifier, ShellSessionState>(
      (ref) => ShellSessionNotifier(
        ref.read(mobileApiClientProvider),
        autoConnect: false,
      ),
    );

/// One-shot segment requests from Status/Home summary cards to Tasks/Polls tabs.
final tasksSegmentRequestProvider = StateProvider<int?>((ref) => null);
final pollsSegmentRequestProvider = StateProvider<int?>((ref) => null);
