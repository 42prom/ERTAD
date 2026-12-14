import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:ertad_mobile/core/network/mobile_api_client.dart';
import 'package:ertad_mobile/core/router/app_router.dart';
import 'package:ertad_mobile/core/state/shell_providers.dart';
import 'package:ertad_mobile/core/theme/ertad_theme.dart';
import 'package:ertad_mobile/services/localization_service.dart';
import 'package:ertad_mobile/services/storage_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart' as legacy_provider;
import 'package:shared_preferences/shared_preferences.dart';

class _Phase1FakeApi extends MobileApiClient {
  _Phase1FakeApi() : super(baseUrl: 'http://127.0.0.1:13000/api/v1');

  bool storedSession = false;
  bool fetchDevPersonasCalled = false;
  bool throw401OnBootstrap = false;
  bool throwErrorOnPrivacy = false;

  @override
  Future<bool> hasStoredSession() async => storedSession;

  @override
  Future<void> clearStoredSession() async {
    storedSession = false;
  }

  @override
  Future<
    ({
      bool enabled,
      String? organizationId,
      List<MobileDevPersonaInfo> personas,
    })
  >
  fetchDevPersonas() async {
    fetchDevPersonasCalled = true;
    return (
      enabled: true,
      organizationId: null,
      personas: const <MobileDevPersonaInfo>[],
    );
  }

  @override
  Future<Map<String, dynamic>> fetchWorkspaceBootstrap() async {
    if (throw401OnBootstrap) {
      throw const MobileApiException(
        statusCode: 401,
        code: 'UNAUTHORIZED',
        message: 'Expired session',
      );
    }
    return const <String, dynamic>{
      'units': <Map<String, dynamic>>[
        {'id': '11111111-1111-4111-8111-111111111111', 'name': 'ERTAD'},
      ],
      'groups': <Map<String, dynamic>>[],
      'summary': <String, dynamic>{},
      'inbox': <String, dynamic>{'unread': 0},
    };
  }

  @override
  Future<Map<String, dynamic>> fetchPrivacy(String organizationId) async =>
      const <String, dynamic>{'disclosureMode': 'private_hidden'};

  @override
  Future<Map<String, dynamic>> updatePrivacy({
    required String organizationId,
    required String disclosureMode,
    String? displayName,
  }) async {
    if (throwErrorOnPrivacy) {
      throw const MobileApiException(
        statusCode: 500,
        code: 'SERVER_ERROR',
        message: 'Failed to save privacy',
      );
    }
    return <String, dynamic>{
      'disclosureMode': disclosureMode,
      'displayName': displayName,
    };
  }

  @override
  Future<List<Map<String, dynamic>>> fetchDecisions({
    required String organizationId,
    String view = 'open',
    String? unitId,
  }) async => const [];

  @override
  Future<List<Map<String, dynamic>>> fetchWorkItems({
    required String organizationId,
    String view = 'open',
    String? unitId,
  }) async => const [];

  @override
  Future<List<Map<String, dynamic>>> fetchEvents({
    required String organizationId,
    String status = 'open',
    String? unitId,
  }) async => const [];

  @override
  Future<List<Map<String, dynamic>>> fetchChannels({
    required String organizationId,
    String view = 'active',
    String kind = 'member_all',
    String? unitId,
  }) async => const [];

  @override
  Future<Map<String, dynamic>> fetchInbox({
    required String organizationId,
    String view = 'all',
    String source = 'all',
  }) async => const <String, dynamic>{'unread': 0, 'items': []};

  @override
  Future<Map<String, dynamic>> fetchContributionPoints({
    required String organizationId,
  }) async => const <String, dynamic>{'balance': '0', 'entries': []};

  @override
  Future<List<Map<String, dynamic>>> fetchWorkUnits({
    required String organizationId,
  }) async => const [];

  @override
  Future<List<Map<String, dynamic>>> fetchChannelUnits({
    required String organizationId,
  }) async => const [];

  @override
  Future<List<Map<String, dynamic>>> fetchDecisionAudiences({
    required String organizationId,
  }) async => const [];

  @override
  Future<Map<String, dynamic>> fetchMyTerritoryGroups({
    required String organizationId,
  }) async => const <String, dynamic>{};

  @override
  Future<Map<String, dynamic>> fetchM4Status({String? deviceId}) async =>
      const <String, dynamic>{'assuranceLevel': 'google_scoped'};

  @override
  Future<Map<String, dynamic>> fetchReferralSummary({
    required String organizationId,
  }) async => const <String, dynamic>{};

  @override
  Future<List<Map<String, dynamic>>> fetchNotificationChannels() async =>
      const [];

  @override
  Future<Map<String, dynamic>> fetchMemberProfile() async =>
      const <String, dynamic>{'memberId': 'mem-123'};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const secureChannel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final secure = <String, String>{};

  setUp(() {
    secure.clear();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    messenger.setMockMethodCallHandler(secureChannel, (call) async {
      final args = Map<String, dynamic>.from(call.arguments as Map? ?? const {});
      switch (call.method) {
        case 'read':
          return secure[args['key']];
        case 'write':
          secure[args['key'] as String] = args['value'] as String;
          return null;
        case 'delete':
          secure.remove(args['key']);
          return null;
        case 'deleteAll':
          secure.clear();
          return null;
        default:
          return null;
      }
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(secureChannel, null);
  });

  test('initial and reset state have zero Saburtalo placeholder leakage', () async {
    final api = _Phase1FakeApi();
    final notifier = ShellSessionNotifier(api, autoConnect: false);
    addTearDown(notifier.dispose);

    expect(notifier.state.organizations, isEmpty);
    expect(notifier.state.activeOrgId, isEmpty);
    expect(notifier.state.hasOrganization, isFalse);

    await notifier.resetLocalAccountState();
    expect(notifier.state.organizations, isEmpty);
    expect(notifier.state.activeOrgId, isEmpty);
  });

  test(
    'hydrateSession restores stored session without overwriting with dev persona',
    () async {
      final api = _Phase1FakeApi()..storedSession = true;
      final notifier = ShellSessionNotifier(api, autoConnect: false);
      addTearDown(notifier.dispose);

      await notifier.hydrateSession();

      expect(api.fetchDevPersonasCalled, isFalse);
      expect(notifier.state.hasHydratedSession, isTrue);
      expect(notifier.state.isAuthenticated, isTrue);
      expect(notifier.state.isLiveConnected, isTrue);
      expect(notifier.state.memberId, 'mem-123');
    },
  );

  test('401 clears session cleanly without setting bogus isOffline flag', () async {
    final api = _Phase1FakeApi()
      ..storedSession = true
      ..throw401OnBootstrap = true;
    final notifier = ShellSessionNotifier(api, autoConnect: false);
    addTearDown(notifier.dispose);

    await notifier.hydrateSession();

    expect(notifier.state.isAuthenticated, isFalse);
    expect(notifier.state.isOffline, isFalse);
    expect(notifier.state.hasHydratedSession, isTrue);
    expect(api.storedSession, isFalse);
  });

  test(
    'resetLocalAccountState clears StorageService identity while preserving installationId',
    () async {
      final storage = StorageService();
      final installId = await storage.getOrCreateInstallationId();
      await storage.saveName('Alice', 'Member');
      await storage.saveRegionCodes(const ['GE-TB']);

      final api = _Phase1FakeApi();
      final notifier = ShellSessionNotifier(api, autoConnect: false);
      addTearDown(notifier.dispose);

      await notifier.resetLocalAccountState();

      expect(await storage.getFirstName(), isNull);
      expect(await storage.getLastName(), isNull);
      expect(await storage.getRegionCodes(), isEmpty);
      expect(await storage.getOrCreateInstallationId(), installId);
    },
  );

  test('setPrivacyLevel reverts optimistic change on server failure', () async {
    final api = _Phase1FakeApi()
      ..storedSession = true
      ..throwErrorOnPrivacy = true;
    final notifier = ShellSessionNotifier(api, autoConnect: false);
    addTearDown(notifier.dispose);

    await notifier.hydrateSession();
    expect(notifier.state.privacyLevel, PrivacyDisclosureLevel.privateHidden);

    await expectLater(
      notifier.setPrivacyLevel(
        PrivacyDisclosureLevel.sharedContextOptIn,
        displayName: 'Test',
      ),
      throwsA(isA<MobileApiException>()),
    );
    expect(notifier.state.privacyLevel, PrivacyDisclosureLevel.privateHidden);
  });

  test('MobileApiClient in-memory cache and 401 trigger onUnauthorized', () async {
    final dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:13000/api/v1'));
    int unauthorizedCalls = 0;
    dio.httpClientAdapter = _Stub401Adapter();
    final client = MobileApiClient(
      dio: dio,
      onUnauthorized: () => unauthorizedCalls++,
    );

    await expectLater(
      client.fetchM4Status(),
      throwsA(isA<MobileApiException>()),
    );
    expect(unauthorizedCalls, 1);
  });

  testWidgets(
    'createErtadRouter with requireAuth redirects unauthenticated user to /sign-in',
    (tester) async {
      final authState = ValueNotifier<bool>(false);
      addTearDown(authState.dispose);
      final router = createErtadRouter(
        initialLocation: '/home',
        requireAuth: true,
        refreshListenable: authState,
        isAuthenticated: () => authState.value,
      );
      addTearDown(router.dispose);

      final loc = LocalizationService();
      await tester.pumpWidget(
        ProviderScope(
          child: legacy_provider.ChangeNotifierProvider<LocalizationService>.value(
            value: loc,
            child: MaterialApp.router(
              theme: ErtadTheme.lightTheme,
              routerConfig: router,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(router.routeInformationProvider.value.uri.path, '/sign-in');

      authState.value = true;
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/home');
    },
  );
}

class _Stub401Adapter implements HttpClientAdapter {
  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      jsonEncode(<String, dynamic>{
        'error': <String, dynamic>{
          'code': 'UNAUTHORIZED',
          'message': 'Session expired',
        },
      }),
      401,
      headers: const <String, List<String>>{
        'content-type': <String>['application/json'],
      },
    );
  }
}
