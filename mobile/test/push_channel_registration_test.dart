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
  bool channelsCalled = false;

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
  Future<Map<String, dynamic>> fetchWorkspaceBootstrap() async {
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
  }) async => const <String, dynamic>{'unread': 0, 'items': []};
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
}
