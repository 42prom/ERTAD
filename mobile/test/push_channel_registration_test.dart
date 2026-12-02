import 'package:ertad_mobile/core/network/mobile_api_client.dart';
import 'package:ertad_mobile/core/state/shell_providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingPushApiClient extends MobileApiClient {
  _RecordingPushApiClient() : super(baseUrl: 'http://127.0.0.1:13000/api/v1');

  String? lastChannel;
  bool? lastEnabled;
  String? lastHandle;
  int calls = 0;
  int bootstrapCalls = 0;
  int inboxFetchCalls = 0;
  bool channelsCalled = false;
  bool bootstrapThrows429 = false;
  String activeAccount = 'accountA';

  @override
  Future<List<Map<String, dynamic>>> updateNotificationChannel({
    required String channel,
    required bool enabled,
    String? handle,
  }) async {
    calls += 1;
    lastChannel = channel;
    lastEnabled = enabled;
    lastHandle = handle;
    return <Map<String, dynamic>>[
      <String, dynamic>{
        'channel': channel,
        'enabled': enabled,
        'platformEnabled': true,
        'handleHint': handle != null && handle.isNotEmpty ? 'fcm...test' : '',
      },
    ];
  }

  @override
  Future<Map<String, dynamic>> loginWithGoogle(
    String idToken, {
    String? emailHint,
  }) async {
    activeAccount = idToken.contains('user-b') ? 'accountB' : 'accountA';
    return <String, dynamic>{
      'sessionToken': 'tok-$activeAccount',
      'csrfToken': 'csrf-$activeAccount',
      'isNew': true,
    };
  }

  @override
  Future<void> clearStoredSession() async {}

  @override
  Future<void> logout() async {}

  @override
  Future<void> markInboxRead({
    required String organizationId,
    required String source,
    required String id,
    required int version,
  }) async {}

  @override
  Future<Map<String, dynamic>> fetchReferralSummary({
    required String organizationId,
  }) async => activeAccount == 'accountA'
      ? const <String, dynamic>{'referralCode': 'ERTAD-USER-A'}
      : const <String, dynamic>{};

  @override
  Future<Map<String, dynamic>> fetchContributionPoints({
    required String organizationId,
  }) async => activeAccount == 'accountA'
      ? const <String, dynamic>{'balance': '150', 'entries': []}
      : const <String, dynamic>{'balance': '0', 'entries': []};

  @override
  Future<Map<String, dynamic>> fetchWorkspaceBootstrap() async {
    bootstrapCalls += 1;
    if (bootstrapThrows429) {
      throw const MobileApiException(
        statusCode: 429,
        code: 'RATE_LIMITED',
        message: 'Too many requests',
      );
    }
    if (activeAccount == 'accountB') {
      return const <String, dynamic>{
        'units': <Map<String, dynamic>>[],
        'groups': <Map<String, dynamic>>[],
        'summary': <String, dynamic>{},
        'inbox': <String, dynamic>{'unread': 0},
      };
    }
    return <String, dynamic>{
      'units': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': '11111111-1111-4111-8111-111111111111',
          'organizationName': 'ERTAD',
          'unitName': 'Saburtalo',
          'role': 'member',
        },
      ],
      'groups': <Map<String, dynamic>>[
        <String, dynamic>{
          'organizationId': '11111111-1111-4111-8111-111111111111',
          'membershipId': '22222222-2222-4222-8222-222222222222',
          'unitId': '33333333-3333-4333-8333-333333333333',
          'unitName': 'Saburtalo',
          'positionName': 'Member',
          'isPrimary': true,
        },
      ],
      'summary': <String, dynamic>{},
      'inbox': <String, dynamic>{'unread': 0},
    };
  }

  @override
  Future<Map<String, dynamic>> fetchPrivacy(String organizationId) async =>
      const <String, dynamic>{'disclosureMode': 'private_hidden'};

  @override
  Future<List<Map<String, dynamic>>> fetchDecisions({
    required String organizationId,
    String view = 'open',
    String? unitId,
  }) async => const <Map<String, dynamic>>[];

  @override
  Future<List<Map<String, dynamic>>> fetchWorkItems({
    required String organizationId,
    String view = 'open',
    String? unitId,
  }) async => const <Map<String, dynamic>>[];

  @override
  Future<List<Map<String, dynamic>>> fetchEvents({
    required String organizationId,
    String status = 'open',
    String? unitId,
  }) async => const <Map<String, dynamic>>[];

  @override
  Future<List<Map<String, dynamic>>> fetchChannels({
    required String organizationId,
    String view = 'active',
    String kind = 'member_all',
    String? unitId,
  }) async {
    channelsCalled = true;
    throw const MobileApiException(
      statusCode: 403,
      code: 'BIOMETRIC_VERIFICATION_REQUIRED',
      message: 'Biometric verification required',
    );
  }

  @override
  Future<Map<String, dynamic>> fetchInbox({
    required String organizationId,
    String view = 'all',
    String source = 'all',
  }) async {
    inboxFetchCalls += 1;
    return const <String, dynamic>{'unread': 1, 'items': []};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test(
    'enabling push without explicit handle resolves FCM token and forwards it',
    () async {
      final api = _RecordingPushApiClient();
      bool requestedPermission = false;
      final notifier = ShellSessionNotifier(
        api,
        autoConnect: false,
        pushTokenResolver: ({bool requestPermissionIfNeeded = false}) async {
          requestedPermission = requestPermissionIfNeeded;
          return 'synthetic-fcm-token-123';
        },
      );
      addTearDown(notifier.dispose);

      await notifier.updateNotificationChannel(channel: 'push', enabled: true);

      expect(requestedPermission, isTrue);
      expect(api.calls, 1);
      expect(api.lastChannel, 'push');
      expect(api.lastEnabled, isTrue);
      expect(api.lastHandle, 'synthetic-fcm-token-123');
      expect(notifier.state.notificationChannels, hasLength(1));
      expect(notifier.state.notificationChannels.first['enabled'], isTrue);
    },
  );

  test('disabling push skips FCM token resolution', () async {
    final api = _RecordingPushApiClient();
    bool resolverCalled = false;
    final notifier = ShellSessionNotifier(
      api,
      autoConnect: false,
      pushTokenResolver: ({bool requestPermissionIfNeeded = false}) async {
        resolverCalled = true;
        return 'unexpected-token';
      },
    );
    addTearDown(notifier.dispose);

    await notifier.updateNotificationChannel(channel: 'push', enabled: false);

    expect(resolverCalled, isFalse);
    expect(api.calls, 1);
    expect(api.lastEnabled, isFalse);
    expect(api.lastHandle, isNull);
  });

  test(
    'refreshWorkspace stays live and non-offline when channels returns 403 biometric gate',
    () async {
      final api = _RecordingPushApiClient();
      final notifier = ShellSessionNotifier(api, autoConnect: false);
      addTearDown(notifier.dispose);

      await notifier.refreshWorkspace();

      expect(api.channelsCalled, isTrue);
      expect(notifier.state.isLiveConnected, isTrue);
      expect(notifier.state.isOffline, isFalse);
      expect(
        notifier.state.activeOrgId,
        '11111111-1111-4111-8111-111111111111',
      );
      expect(notifier.state.liveChannels, isEmpty);
    },
  );

  test(
    'signInWithGoogleToken wipes previous account data before loading new session',
    () async {
      final api = _RecordingPushApiClient();
      final notifier = ShellSessionNotifier(api, autoConnect: false);
      addTearDown(notifier.dispose);

      await notifier.refreshWorkspace();
      expect(notifier.state.contributionBalance, '150');
      expect(notifier.state.referralSummary?['referralCode'], 'ERTAD-USER-A');

      await notifier.signInWithGoogleToken(
        'dev-google-sub:user-b',
        emailHint: 'second@example.com',
      );

      expect(notifier.state.isLiveConnected, isTrue);
      expect(notifier.state.isOffline, isFalse);
      expect(notifier.state.activeOrgId, isEmpty);
      expect(notifier.state.organizations, isEmpty);
      expect(notifier.state.groups, isEmpty);
      expect(notifier.state.contributionBalance, '0');
      expect(notifier.state.referralSummary, isNull);
    },
  );

  test(
    '429 rate limit during refresh keeps an already-live session online',
    () async {
      final api = _RecordingPushApiClient();
      final notifier = ShellSessionNotifier(api, autoConnect: false);
      addTearDown(notifier.dispose);

      await notifier.refreshWorkspace();
      expect(notifier.state.isLiveConnected, isTrue);
      expect(notifier.state.isOffline, isFalse);

      api.bootstrapThrows429 = true;
      await notifier.refreshWorkspace();

      expect(notifier.state.isLiveConnected, isTrue);
      expect(notifier.state.isOffline, isFalse);
      expect(notifier.state.isLoading, isFalse);
    },
  );

  test(
    'markInboxEntryRead updates inbox count without full bootstrap burst',
    () async {
      final api = _RecordingPushApiClient();
      final notifier = ShellSessionNotifier(api, autoConnect: false);
      addTearDown(notifier.dispose);

      await notifier.refreshWorkspace();
      final initialBootstrapCalls = api.bootstrapCalls;
      final initialInboxCalls = api.inboxFetchCalls;

      await notifier.markInboxEntryRead(
        source: 'work',
        id: '11111111-1111-4111-8111-111111111111',
        version: 1,
      );

      expect(api.bootstrapCalls, initialBootstrapCalls);
      expect(api.inboxFetchCalls, initialInboxCalls + 1);
      expect(notifier.state.unreadInboxCount, 1);
    },
  );
}
