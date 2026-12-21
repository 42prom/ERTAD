import 'dart:async';

import 'package:dio/dio.dart';
import 'package:ertad_mobile/core/network/mobile_api_client.dart';
import 'package:ertad_mobile/core/shell/org_context_sheet.dart';
import 'package:ertad_mobile/core/state/offline_action_queue.dart';
import 'package:ertad_mobile/core/state/shell_providers.dart';
import 'package:ertad_mobile/core/theme/ertad_theme.dart';
import 'package:ertad_mobile/features/home/presentation/home_tab_screen.dart';
import 'package:ertad_mobile/features/messages/presentation/messages_tab_screen.dart';
import 'package:ertad_mobile/features/polls/presentation/polls_tab_screen.dart';
import 'package:ertad_mobile/features/tasks/presentation/tasks_tab_screen.dart';
import 'package:ertad_mobile/models/poll.dart';
import 'package:ertad_mobile/screens/voting/decision_results_card.dart';
import 'package:ertad_mobile/services/localization_service.dart';
import 'package:ertad_mobile/services/storage_service.dart';
import 'package:ertad_mobile/widgets/territory_admission_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart' as legacy_provider;
import 'package:shared_preferences/shared_preferences.dart';

class _FakeMobileApiClient extends MobileApiClient {
  bool logoutCalled = false;
  bool fetchedNeedsReview = false;
  bool fetchedReviews = false;
  Map<String, dynamic> decisionDetailResponse = const <String, dynamic>{};
  List<Map<String, dynamic>> reviewsResponse = const [
    <String, dynamic>{'id': 'rev-ctx-1', 'name': 'Unit'},
  ];
  Map<String, dynamic> m4StatusResponse = const <String, dynamic>{
    'assuranceLevel': 'biometric_verified',
    'sodCscaVerified': true,
    'deviceTrusted': true,
    'needsSelfieReauth': false,
  };
  List<Map<String, dynamic>> workUnitsResponse = const [];
  List<Map<String, dynamic>> channelUnitsResponse = const [];
  List<Map<String, dynamic>> decisionAudiencesResponse = const [];
  List<Map<String, dynamic>> groupsBootstrap = const [];
  final List<String?> requestedChannelUnitIds = [];
  Completer<List<Map<String, dynamic>>>? pendingChannelFetch;
  List<Map<String, dynamic>> channelsResponse = const [];
  Map<String, dynamic> catalogueResponse = const <String, dynamic>{
    'items': [
      {
        'id': 'GE-TB',
        'parentId': null,
        'kind': 'region',
        'nameKa': 'თბილისი',
        'nameEn': 'Tbilisi',
      },
      {
        'id': 'GE-TB-SABURTALO',
        'parentId': 'GE-TB',
        'kind': 'district',
        'nameKa': 'საბურთალო',
        'nameEn': 'Saburtalo',
      },
    ],
  };
  List<Map<String, dynamic>> publishedGroupsResponse = const [];
  final List<Map<String, dynamic>> submittedAdmissions = [];
  final List<String?> primaryGroupUpdates = [];

  _FakeMobileApiClient() : super(baseUrl: 'http://127.0.0.1:13000/api/v1');

  @override
  Future<void> logout() async {
    logoutCalled = true;
    await clearStoredSession();
  }

  @override
  Future<Map<String, dynamic>> fetchWorkspaceBootstrap() async {
    return <String, dynamic>{
      'units': const [
        <String, dynamic>{
          'id': '11111111-1111-4111-8111-111111111111',
          'name': 'ERTAD Test',
        },
      ],
      'reviews': reviewsResponse,
      'groups': groupsBootstrap,
      'summary': const <String, dynamic>{
        'pendingReviews': 2,
        'upcomingEvents48h': 1,
      },
      'inbox': const <String, dynamic>{'unread': 1},
      'channels': const <Map<String, dynamic>>[],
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
  }) async => const [];

  @override
  Future<List<Map<String, dynamic>>> fetchWorkItems({
    required String organizationId,
    String view = 'open',
    String? unitId,
  }) async {
    if (view == 'needs_review') {
      fetchedNeedsReview = true;
      return const [
        <String, dynamic>{'id': 'work-review-1', 'title': 'Verify report'},
      ];
    }
    return const [];
  }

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
  }) async {
    requestedChannelUnitIds.add(unitId);
    if (pendingChannelFetch != null) {
      final c = pendingChannelFetch!;
      pendingChannelFetch = null;
      return c.future;
    }
    return channelsResponse;
  }

  @override
  Future<Map<String, dynamic>> fetchTerritoryCatalogue() async =>
      catalogueResponse;

  @override
  Future<List<Map<String, dynamic>>> fetchPublishedTerritoryGroups({
    required String organizationId,
    String? areaId,
  }) async => publishedGroupsResponse;

  @override
  Future<Map<String, dynamic>> fetchMyTerritoryGroups({
    required String organizationId,
  }) async => const <String, dynamic>{'pendingAdmissions': []};

  @override
  Future<Map<String, dynamic>> requestGroupAdmission({
    required String organizationId,
    required String unitId,
    required String reason,
    String? idempotencyKey,
  }) async {
    submittedAdmissions.add({
      'organizationId': organizationId,
      'unitId': unitId,
      'reason': reason,
      'key': idempotencyKey,
    });
    return const {'id': 'adm-1', 'status': 'pending'};
  }

  @override
  Future<Map<String, dynamic>> setPrimaryLocalGroup({
    required String organizationId,
    String? membershipId,
  }) async {
    primaryGroupUpdates.add(membershipId);
    return {
      'organizationId': organizationId,
      'primaryMembershipId': membershipId,
    };
  }

  @override
  Future<Map<String, dynamic>> fetchInbox({
    required String organizationId,
    String view = 'all',
    String source = 'all',
  }) async => const <String, dynamic>{
    'items': <Map<String, dynamic>>[],
    'unread': 0,
  };

  @override
  Future<Map<String, dynamic>> fetchContributionPoints({
    required String organizationId,
  }) async => const <String, dynamic>{
    'balance': '42',
    'entries': <Map<String, dynamic>>[],
  };

  @override
  Future<List<Map<String, dynamic>>> fetchReviews({
    required String organizationId,
    String view = 'pending',
  }) async {
    fetchedReviews = true;
    return const [
      <String, dynamic>{'id': 'rev-1', 'kind': 'membership'},
    ];
  }

  @override
  Future<Map<String, dynamic>> fetchM4Status({String? deviceId}) async =>
      m4StatusResponse;

  @override
  Future<List<Map<String, dynamic>>> fetchWorkUnits({
    required String organizationId,
  }) async => workUnitsResponse;

  @override
  Future<List<Map<String, dynamic>>> fetchChannelUnits({
    required String organizationId,
  }) async => channelUnitsResponse;

  @override
  Future<List<Map<String, dynamic>>> fetchDecisionAudiences({
    required String organizationId,
  }) async => decisionAudiencesResponse;

  @override
  Future<Map<String, dynamic>> fetchReferralSummary({
    required String organizationId,
  }) async => const <String, dynamic>{};

  @override
  Future<List<Map<String, dynamic>>> fetchNotificationChannels() async =>
      const [];

  @override
  Future<Map<String, dynamic>> fetchMemberProfile() async =>
      const <String, dynamic>{};

  @override
  Future<Map<String, dynamic>> fetchDecisionDetail({
    required String organizationId,
    required String decisionId,
  }) async => decisionDetailResponse;

  @override
  Future<Map<String, dynamic>> rsvpEvent({
    required String organizationId,
    required String eventId,
    required String action,
    String? idempotencyKey,
  }) async => const <String, dynamic>{'ok': true};
}

class _LiveConnectedShellNotifier extends ShellSessionNotifier {
  _LiveConnectedShellNotifier(
    super.api, {
    required String orgId,
    bool hasManagerAuthority = false,
    bool canCreateWork = false,
    bool canCreateChannel = false,
    bool canCreateDecision = false,
    String m4AssuranceLevel = 'biometric_verified',
    bool m4DeviceTrusted = true,
    bool m4NeedsSelfieReauth = false,
    Map<String, dynamic>? memberProfile,
  }) {
    state = ShellSessionState(
      organizations: <OrgContextSummary>[
        OrgContextSummary(
          id: orgId,
          name: 'ERTAD Live',
          unitName: 'Unit',
          roleLabel: hasManagerAuthority ? 'Manager' : 'Member',
        ),
      ],
      activeOrgId: orgId,
      isLiveConnected: true,
      hasManagerAuthority: hasManagerAuthority,
      canCreateWork: canCreateWork,
      canCreateChannel: canCreateChannel,
      canCreateDecision: canCreateDecision,
      m4AssuranceLevel: m4AssuranceLevel,
      m4DeviceTrusted: m4DeviceTrusted,
      m4NeedsSelfieReauth: m4NeedsSelfieReauth,
      memberProfile: memberProfile,
    );
  }
}

class _StepUpRetryStubAdapter implements HttpClientAdapter {
  final List<String> paths = <String>[];
  bool _failedOnce = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    paths.add(options.path);
    if (options.path == '/mobile/work/create' && !_failedOnce) {
      _failedOnce = true;
      return ResponseBody.fromString(
        '{"code":"DEV_STEP_UP_REQUIRED","error":{"code":"DEV_STEP_UP_REQUIRED","message":"Step-up required"}}',
        428,
        headers: const <String, List<String>>{
          Headers.contentTypeHeader: <String>[Headers.jsonContentType],
        },
      );
    }
    if (options.path == '/mobile/dev/step-up') {
      return ResponseBody.fromString(
        '{"ok":true}',
        200,
        headers: const <String, List<String>>{
          Headers.contentTypeHeader: <String>[Headers.jsonContentType],
        },
      );
    }
    return ResponseBody.fromString(
      '{"id":"work-created-1","title":"Created after step-up"}',
      200,
      headers: const <String, List<String>>{
        Headers.contentTypeHeader: <String>[Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const secureChannel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final secureMap = <String, String>{};

  setUp(() {
    secureMap.clear();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    messenger.setMockMethodCallHandler(secureChannel, (call) async {
      final args = (call.arguments as Map?) ?? const {};
      switch (call.method) {
        case 'read':
          return secureMap[args['key']];
        case 'write':
          secureMap[args['key'] as String] = args['value'] as String;
          return null;
        case 'delete':
          secureMap.remove(args['key']);
          return null;
        case 'deleteAll':
          secureMap.clear();
          return null;
        default:
          throw PlatformException(code: 'UNSUPPORTED');
      }
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(secureChannel, null);
  });

  test(
    'ShellSessionNotifier derives manager authority from server bootstrap and signOut clears all state',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'ertad_offline_cache_11111111-1111-4111-8111-111111111111':
            '{"work":[]}',
        'ertad_vote_receipt_poll-1': 'A1B2C3D4E5F60718',
      });
      final api = _FakeMobileApiClient();
      final notifier = ShellSessionNotifier(api);

      expect(notifier.state.isGroupManager, isFalse);
      await notifier.refreshWorkspace();

      expect(notifier.state.hasManagerAuthority, isTrue);
      expect(notifier.state.isGroupManager, isTrue);
      expect(api.fetchedNeedsReview, isTrue);
      expect(api.fetchedReviews, isTrue);
      expect(notifier.state.reviewWorkItems, hasLength(1));
      expect(notifier.state.pendingReviews, hasLength(1));

      await notifier.signOut();

      expect(api.logoutCalled, isTrue);
      expect(notifier.state.isLiveConnected, isFalse);
      expect(notifier.state.hasManagerAuthority, isFalse);
      expect(notifier.state.isGroupManager, isFalse);
      expect(notifier.state.pendingReviews, isEmpty);
      expect(notifier.state.reviewWorkItems, isEmpty);

      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString(
          'ertad_offline_cache_11111111-1111-4111-8111-111111111111',
        ),
        isNull,
      );
      expect(prefs.getString('ertad_vote_receipt_poll-1'), isNull);
    },
  );

  testWidgets(
    'DecisionResultsCard does not false-verify empty tallies and renders survey results breakdown',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'ertad_vote_receipt_poll-empty': 'A1B2C3D4E5F60718',
        'ertad_vote_receipt_survey-1': 'A1B2C3D4E5F60718',
      });

      final api = _FakeMobileApiClient()
        ..decisionDetailResponse = <String, dynamic>{
          'resultsSuppressed': false,
          'participation': 4,
          'receiptDigests': const <String>[],
          'results': const [
            <String, dynamic>{'label': 'Approve', 'votes': 4},
          ],
        };

      final loc = LocalizationService();
      await loc.setLanguage(AppLanguage.english);

      final pollEmpty = Poll(
        id: 'poll-empty',
        title: 'Test Poll',
        type: 'poll',
        options: [PollOption(id: 'o1', text: 'Approve', displayOrder: 0)],
        tags: const [],
        endAt: '2020-01-01T00:00:00Z',
        hasVoted: true,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            mobileApiClientProvider.overrideWithValue(api),
            shellSessionProvider.overrideWith(
              (ref) => _LiveConnectedShellNotifier(
                api,
                orgId: '11111111-1111-4111-8111-111111111111',
              ),
            ),
          ],
          child:
              legacy_provider.ChangeNotifierProvider<LocalizationService>.value(
                value: loc,
                child: MaterialApp(
                  theme: ErtadTheme.lightTheme,
                  home: Scaffold(
                    body: SingleChildScrollView(
                      child: DecisionResultsCard(
                        key: const ValueKey('poll-empty'),
                        poll: pollEmpty,
                        isClosed: true,
                      ),
                    ),
                  ),
                ),
              ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('A1B2-C3D4-E5F6-0718'), findsOneWidget);
      expect(
        find.text('Your vote code is verified in the final tally'),
        findsNothing,
      );

      api.decisionDetailResponse = <String, dynamic>{
        'resultsSuppressed': false,
        'participation': 4,
        'receiptDigests': const <String>['a1b2c3d4e5f60718'],
        'surveyResults': const [
          <String, dynamic>{
            'id': 'q1',
            'title': 'Priorities',
            'answered': 4,
            'average': 4.5,
            'results': <Map<String, dynamic>>[
              <String, dynamic>{'label': 'Choice A', 'votes': 3},
              <String, dynamic>{'label': 'Choice B', 'votes': 1},
            ],
            'texts': <String>['Synthetic text feedback'],
          },
        ],
      };

      final surveyPoll = Poll(
        id: 'survey-1',
        title: 'Closed Survey',
        type: 'survey',
        options: const [],
        tags: const [],
        endAt: '2020-01-01T00:00:00Z',
        hasVoted: true,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            mobileApiClientProvider.overrideWithValue(api),
            shellSessionProvider.overrideWith(
              (ref) => _LiveConnectedShellNotifier(
                api,
                orgId: '11111111-1111-4111-8111-111111111111',
              ),
            ),
          ],
          child:
              legacy_provider.ChangeNotifierProvider<LocalizationService>.value(
                value: loc,
                child: MaterialApp(
                  theme: ErtadTheme.lightTheme,
                  home: Scaffold(
                    body: SingleChildScrollView(
                      child: DecisionResultsCard(
                        key: const ValueKey('survey-1'),
                        poll: surveyPoll,
                        isClosed: true,
                      ),
                    ),
                  ),
                ),
              ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Your vote code is verified in the final tally'),
        findsOneWidget,
      );
      expect(find.text('Priorities'), findsOneWidget);
      expect(find.text('Responses: 4 · Average: 4.5'), findsOneWidget);
      expect(find.text('Choice A'), findsOneWidget);
      expect(find.text('75% (3)'), findsOneWidget);
      expect(find.text('• Synthetic text feedback'), findsOneWidget);
    },
  );

  test(
    'StorageService migrates legacy SharedPreferences PII to FlutterSecureStorage and stores new PII only in secure storage',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'first_name': 'Synthetic',
        'last_name': 'Member',
        'birth_date': '1990-01-02T00:00:00.000Z',
        'gender': 'F',
      });
      final storage = StorageService();
      expect(await storage.getFirstName(), 'Synthetic');
      expect(await storage.getLastName(), 'Member');
      expect(await storage.getBirthDate(), DateTime.utc(1990, 1, 2));
      expect(await storage.getGender(), 'F');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('first_name'), isNull);
      expect(prefs.getString('last_name'), isNull);
      expect(prefs.getString('birth_date'), isNull);
      expect(prefs.getString('gender'), isNull);
      expect(secureMap['profile_first_name'], 'Synthetic');
      expect(secureMap['profile_last_name'], 'Member');

      await storage.saveName('Updated', 'User');
      expect(prefs.getString('first_name'), isNull);
      expect(secureMap['profile_first_name'], 'Updated');
      expect(secureMap['profile_last_name'], 'User');
    },
  );

  test(
    'ShellSessionNotifier syncOfflineQueue updates pendingOfflineActionsCount and signOut clears OfflineActionQueue',
    () async {
      final queue = OfflineActionQueue();
      await queue.enqueue(
        const OfflineQueuedAction(
          idempotencyKey: 'sync-key-1',
          kind: 'event_rsvp',
          organizationId: '11111111-1111-4111-8111-111111111111',
          payload: {'eventId': 'ev-1', 'action': 'rsvp'},
          createdAtIso: '2026-11-21T10:00:00Z',
        ),
      );
      final api = _FakeMobileApiClient();
      final notifier = ShellSessionNotifier(api);
      await notifier.refreshOfflineQueueCount();
      expect(notifier.state.pendingOfflineActionsCount, 1);

      final flushRes = await notifier.syncOfflineQueue();
      expect(flushRes.flushed, 1);
      expect(flushRes.remaining, 0);
      expect(notifier.state.pendingOfflineActionsCount, 0);

      await queue.enqueue(
        const OfflineQueuedAction(
          idempotencyKey: 'signout-key-1',
          kind: 'event_rsvp',
          organizationId: '11111111-1111-4111-8111-111111111111',
          payload: {'eventId': 'ev-2', 'action': 'cancel'},
          createdAtIso: '2026-11-21T10:05:00Z',
        ),
      );
      expect(await queue.count(), 1);
      await notifier.signOut();
      expect(await queue.count(), 0);
      expect(notifier.state.pendingOfflineActionsCount, 0);
    },
  );

  test(
    'ShellSessionNotifier tracks m4NeedsSelfieReauth and hierarchy creation capabilities',
    () async {
      final api = _FakeMobileApiClient()
        ..reviewsResponse = const []
        ..m4StatusResponse = const <String, dynamic>{
          'assuranceLevel': 'biometric_verified',
          'sodCscaVerified': true,
          'deviceTrusted': false,
          'needsSelfieReauth': true,
          'permanentVerification': true,
        }
        ..workUnitsResponse = const [
          <String, dynamic>{
            'id': 'u-1',
            'name': 'Saburtalo',
            'canCreate': true,
          },
        ]
        ..channelUnitsResponse = const [
          <String, dynamic>{'id': 'u-1', 'name': 'Saburtalo'},
        ]
        ..decisionAudiencesResponse = const [
          <String, dynamic>{'id': 'u-1', 'name': 'Saburtalo'},
        ];

      final notifier = ShellSessionNotifier(api);
      await notifier.refreshWorkspace();

      expect(notifier.state.m4AssuranceLevel, 'biometric_verified');
      expect(notifier.state.m4DeviceTrusted, isFalse);
      expect(notifier.state.m4NeedsSelfieReauth, isTrue);
      expect(notifier.state.canCreateWork, isTrue);
      expect(notifier.state.canCreateChannel, isTrue);
      expect(notifier.state.canCreateDecision, isTrue);
      expect(notifier.state.hasManagerAuthority, isTrue);
      expect(notifier.state.isGroupManager, isTrue);

      await notifier.signOut();
      expect(notifier.state.m4NeedsSelfieReauth, isFalse);
      expect(notifier.state.m4DeviceTrusted, isTrue);
      expect(notifier.state.canCreateWork, isFalse);
      expect(notifier.state.canCreateChannel, isFalse);
      expect(notifier.state.canCreateDecision, isFalse);
    },
  );

  testWidgets(
    'HomeTabScreen and MessagesTabScreen prompt 3-second selfie without eID rescan when m4NeedsSelfieReauth=true',
    (tester) async {
      final loc = LocalizationService();
      await loc.setLanguage(AppLanguage.english);
      final api = _FakeMobileApiClient()
        ..reviewsResponse = const []
        ..m4StatusResponse = const <String, dynamic>{
          'assuranceLevel': 'biometric_verified',
          'sodCscaVerified': true,
          'deviceTrusted': false,
          'needsSelfieReauth': true,
        };

      Widget buildApp(Widget child) {
        return ProviderScope(
          key: ValueKey<Type>(child.runtimeType),
          overrides: [
            mobileApiClientProvider.overrideWithValue(api),
            shellSessionProvider.overrideWith(
              (ref) => _LiveConnectedShellNotifier(
                api,
                orgId: '11111111-1111-4111-8111-111111111111',
                m4AssuranceLevel: 'biometric_verified',
                m4DeviceTrusted: false,
                m4NeedsSelfieReauth: true,
              ),
            ),
          ],
          child:
              legacy_provider.ChangeNotifierProvider<LocalizationService>.value(
                value: loc,
                child: MaterialApp(
                  theme: ErtadTheme.lightTheme,
                  home: Scaffold(body: child),
                ),
              ),
        );
      }

      await tester.pumpWidget(buildApp(const HomeTabScreen()));
      await tester.pumpAndSettle();
      expect(find.text('Verify with selfie'), findsOneWidget);
      expect(find.text('Verify identity'), findsNothing);

      await tester.pumpWidget(buildApp(const MessagesTabScreen()));
      await tester.pumpAndSettle();
      expect(find.text('Verify with selfie'), findsOneWidget);
      expect(find.text('Chats protected by eID biometrics'), findsNothing);
    },
  );

  testWidgets(
    'Manager vs Member functional parity hides creation buttons for Member and shows them for Manager',
    (tester) async {
      final loc = LocalizationService();
      await loc.setLanguage(AppLanguage.english);

      Widget buildTabs({required bool manager}) {
        final api = _FakeMobileApiClient()
          ..reviewsResponse = manager
              ? const [
                  <String, dynamic>{'id': 'rev-1', 'name': 'Unit'},
                ]
              : const []
          ..workUnitsResponse = manager
              ? const [
                  <String, dynamic>{
                    'id': 'u-1',
                    'name': 'Unit',
                    'canCreate': true,
                  },
                ]
              : const []
          ..channelUnitsResponse = manager
              ? const [
                  <String, dynamic>{'id': 'u-1', 'name': 'Unit'},
                ]
              : const []
          ..decisionAudiencesResponse = manager
              ? const [
                  <String, dynamic>{'id': 'u-1', 'name': 'Unit'},
                ]
              : const [];

        return ProviderScope(
          key: ValueKey<bool>(manager),
          overrides: [
            mobileApiClientProvider.overrideWithValue(api),
            shellSessionProvider.overrideWith(
              (ref) => _LiveConnectedShellNotifier(
                api,
                orgId: '11111111-1111-4111-8111-111111111111',
                hasManagerAuthority: manager,
                canCreateWork: manager,
                canCreateChannel: manager,
                canCreateDecision: manager,
              ),
            ),
          ],
          child:
              legacy_provider.ChangeNotifierProvider<LocalizationService>.value(
                value: loc,
                child: MaterialApp(
                  theme: ErtadTheme.lightTheme,
                  home: Scaffold(
                    body: Column(
                      children: [
                        const Expanded(child: TasksTabScreen()),
                        const Expanded(child: MessagesTabScreen()),
                        Expanded(
                          child: PollsTabScreen(
                            pollsLoader: () async => const <Poll>[],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
        );
      }

      await tester.pumpWidget(buildTabs(manager: false));
      await tester.pumpAndSettle();
      expect(find.text('New task'), findsNothing);
      expect(find.text('New channel'), findsNothing);
      expect(find.text('New poll'), findsNothing);

      await tester.pumpWidget(buildTabs(manager: true));
      await tester.pumpAndSettle();
      expect(find.text('New task'), findsOneWidget);
      expect(find.text('New channel'), findsOneWidget);
      expect(find.text('New poll'), findsOneWidget);
    },
  );

  testWidgets(
    'OrgContextSheet hides re-verify CTA on trusted verified device and shows selfie CTA only when reauth is required',
    (tester) async {
      final loc = LocalizationService();
      await loc.setLanguage(AppLanguage.english);
      final api = _FakeMobileApiClient();

      final profileData = <String, dynamic>{
        'permanentVerification': true,
        'sodCscaVerified': true,
        'citizenshipCountry': 'GEO',
        'documentsCount': 2,
        'googleLinked': true,
        'linkedGoogleAccounts': const [
          <String, dynamic>{
            'id': 'g-1',
            'emailHint': 'p***@gmail.com',
            'isPrimary': true,
          },
          <String, dynamic>{
            'id': 'g-2',
            'emailHint': 's***@gmail.com',
            'isPrimary': false,
          },
        ],
        'identityStats': const <String, dynamic>{
          'pointsBalance': 10,
          'tasksCompleted': 1,
          'votesCast': 2,
          'referralsCount': 0,
        },
      };

      Widget buildSheet({required bool needsSelfie}) {
        return ProviderScope(
          key: ValueKey<bool>(needsSelfie),
          overrides: [
            mobileApiClientProvider.overrideWithValue(api),
            shellSessionProvider.overrideWith(
              (ref) => _LiveConnectedShellNotifier(
                api,
                orgId: '11111111-1111-4111-8111-111111111111',
                m4AssuranceLevel: 'biometric_verified',
                m4DeviceTrusted: !needsSelfie,
                m4NeedsSelfieReauth: needsSelfie,
                memberProfile: profileData,
              ),
            ),
          ],
          child:
              legacy_provider.ChangeNotifierProvider<LocalizationService>.value(
                value: loc,
                child: MaterialApp(
                  theme: ErtadTheme.lightTheme,
                  home: const Scaffold(body: OrgContextSheet()),
                ),
              ),
        );
      }

      await tester.pumpWidget(buildSheet(needsSelfie: false));
      await tester.pumpAndSettle();
      expect(
        find.text('Permanently verified · This device is confirmed'),
        findsOneWidget,
      );
      expect(find.text('Verify with selfie'), findsNothing);
      expect(find.text('Biometric re-check'), findsNothing);
      expect(find.text('Verify identity'), findsNothing);
      expect(find.text('Documents'), findsOneWidget);
      expect(find.text('Primary'), findsOneWidget);
      expect(find.text('Make primary'), findsOneWidget);

      await tester.pumpWidget(buildSheet(needsSelfie: true));
      await tester.pumpAndSettle();
      expect(find.text('Verify with selfie'), findsOneWidget);
    },
  );

  test(
    'MobileApiClient._withDevStepUpRetry catches DioException 428, runs dev step-up, and retries creation once',
    () async {
      final adapter = _StepUpRetryStubAdapter();
      final dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:13000/api/v1'))
        ..httpClientAdapter = adapter;
      final client = MobileApiClient(dio: dio, allowDevStepUp: true);

      final result = await client.createWorkItem(
        organizationId: '11111111-1111-4111-8111-111111111111',
        unitId: '22222222-2222-4222-8222-222222222222',
        title: 'Task after dev step-up',
        description: 'Testing 428 auto-retry',
        roleLabel: 'Member',
        priority: 'medium',
        capacity: 1,
        deadlineIso: '2026-12-31T12:00:00Z',
      );

      expect(result['id'], 'work-created-1');
      expect(adapter.paths, const <String>[
        '/mobile/work/create',
        '/mobile/dev/step-up',
        '/mobile/work/create',
      ]);
    },
  );

  test(
    'ShellSessionNotifier handles group bootstrap, late-response rejection, revocation & cache purge',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final api = _FakeMobileApiClient()
        ..groupsBootstrap = const [
          {
            'organizationId': '11111111-1111-4111-8111-111111111111',
            'membershipId': 'mem-a',
            'unitId': 'group-a',
            'unitName': 'Saburtalo Group A',
            'positionName': 'Member',
            'isPrimary': false,
          },
          {
            'organizationId': '11111111-1111-4111-8111-111111111111',
            'membershipId': 'mem-b',
            'unitId': 'group-b',
            'unitName': 'Didube Group B',
            'positionName': 'Member',
            'isPrimary': true,
          },
        ]
        ..channelsResponse = const [
          {
            'id': 'ch-b',
            'title': 'Didube Main',
            'kind': 'group',
            'unreadCount': 2,
          },
        ];

      final notifier = ShellSessionNotifier(api);
      await notifier.refreshWorkspace();

      expect(notifier.state.activeGroup?.unitId, 'group-b');
      expect(api.requestedChannelUnitIds.last, 'group-b');
      expect(notifier.state.liveChannels.first['id'], 'ch-b');

      // Switch to group-a while a stale fetch is pending
      final stale = Completer<List<Map<String, dynamic>>>();
      api.pendingChannelFetch = stale;
      final staleRefresh = notifier.refreshWorkspace();
      await Future<void>.delayed(Duration.zero);

      api.channelsResponse = const [
        {
          'id': 'ch-a',
          'title': 'Saburtalo Main',
          'kind': 'group',
          'unreadCount': 0,
        },
      ];
      notifier.selectGroup('group-a');
      expect(notifier.state.liveChannels, isEmpty);
      expect(notifier.state.activeGroupUnitId, 'group-a');

      stale.complete(const [
        {
          'id': 'ch-stale',
          'title': 'Stale Group B',
          'kind': 'group',
          'unreadCount': 9,
        },
      ]);
      await staleRefresh;
      await Future<void>.delayed(Duration.zero);
      await notifier.refreshWorkspace();

      expect(notifier.state.activeGroup?.unitId, 'group-a');
      expect(api.requestedChannelUnitIds.last, 'group-a');
      expect(notifier.state.liveChannels.first['id'], 'ch-a');

      // Revoking group-a removes it from bootstrap and falls back to remaining group-b
      api.groupsBootstrap = const [
        {
          'organizationId': '11111111-1111-4111-8111-111111111111',
          'membershipId': 'mem-b',
          'unitId': 'group-b',
          'unitName': 'Didube Group B',
          'positionName': 'Member',
          'isPrimary': true,
        },
      ];
      await notifier.refreshWorkspace();
      expect(notifier.state.activeGroupUnitId, 'group-b');

      // signOut purges persisted group context & group-keyed offline cache
      final prefsBefore = await SharedPreferences.getInstance();
      await prefsBefore.setString(
        'ertad_offline_cache_11111111-1111-4111-8111-111111111111_group-b',
        '{}',
      );
      await notifier.signOut();
      final prefsAfter = await SharedPreferences.getInstance();
      expect(
        prefsAfter.getKeys().where(
          (k) =>
              k.startsWith('ertad_active_group_id_') ||
              k.startsWith('ertad_offline_cache_'),
        ),
        isEmpty,
      );
    },
  );

  testWidgets(
    'TerritoryAdmissionSheet browses shared catalogue, previews published groups & submits admission',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final api = _FakeMobileApiClient()
        ..publishedGroupsResponse = const [
          {
            'id': 'group-a',
            'name': 'Saburtalo Group A',
            'geographicAreaId': 'GE-TB-SABURTALO',
            'geography': {
              'id': 'GE-TB-SABURTALO',
              'nameKa': 'საბურთალო',
              'nameEn': 'Saburtalo',
            },
            'positionName': 'Group Member',
            'alreadyMember': false,
            'pendingRequestId': null,
          },
        ];
      final loc = LocalizationService();
      await loc.setLanguage(AppLanguage.english);
      final notifier = ShellSessionNotifier(api);
      await notifier.refreshWorkspace();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            mobileApiClientProvider.overrideWithValue(api),
            shellSessionProvider.overrideWith((ref) => notifier),
          ],
          child:
              legacy_provider.ChangeNotifierProvider<LocalizationService>.value(
                value: loc,
                child: MaterialApp(
                  theme: ErtadTheme.lightTheme,
                  home: const Scaffold(body: TerritoryAdmissionSheet()),
                ),
              ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Region / city'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tbilisi').last);
      await tester.pumpAndSettle();

      expect(find.text('Saburtalo Group A'), findsOneWidget);
      await tester.tap(find.text('Request admission'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField),
        'I want to join the Saburtalo community group.',
      );
      await tester.pump();
      await tester.tap(find.text('Submit request'));
      await tester.pumpAndSettle();

      expect(api.submittedAdmissions.length, 1);
      expect(api.submittedAdmissions.first['unitId'], 'group-a');
    },
  );

  test(
    'Early-closed or cancelled poll with future endAt reports isClosed=true',
    () {
      final futureEnd = DateTime.now()
          .toUtc()
          .add(const Duration(days: 3))
          .toIso8601String();
      final openPoll = Poll(
        id: 'p-open',
        title: 'Open',
        type: 'poll',
        options: const [],
        tags: const [],
        endAt: futureEnd,
        participationStatus: 'open',
      );
      final closedEarly = Poll(
        id: 'p-closed',
        title: 'Closed early',
        type: 'poll',
        options: const [],
        tags: const [],
        endAt: futureEnd,
        participationStatus: 'closed',
      );
      final cancelledEarly = Poll(
        id: 'p-cancelled',
        title: 'Cancelled',
        type: 'poll',
        options: const [],
        tags: const [],
        endAt: futureEnd,
        participationStatus: 'cancelled',
      );

      expect(openPoll.isClosed, isFalse);
      expect(openPoll.isActive, isTrue);
      expect(closedEarly.isClosed, isTrue);
      expect(closedEarly.isActive, isFalse);
      expect(cancelledEarly.isClosed, isTrue);
      expect(cancelledEarly.isActive, isFalse);
    },
  );
}
