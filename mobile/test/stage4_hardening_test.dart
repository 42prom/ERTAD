import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:ertad_mobile/core/feedback/ertad_feedback.dart';
import 'package:ertad_mobile/core/network/mobile_api_client.dart';
import 'package:ertad_mobile/core/network/mobile_realtime_stream.dart';
import 'package:ertad_mobile/core/shell/inbox_sheet.dart';
import 'package:ertad_mobile/core/shell/org_context_sheet.dart';
import 'package:ertad_mobile/core/shell/shell_l10n.dart';
import 'package:ertad_mobile/services/localization_service.dart';
import 'package:provider/provider.dart' as legacy_provider;
import 'package:ertad_mobile/core/state/feed_providers.dart';
import 'package:ertad_mobile/core/state/shell_providers.dart';
import 'package:ertad_mobile/core/theme/ertad_theme.dart';
import 'package:ertad_mobile/core/widgets/ertad_ui.dart';
import 'package:ertad_mobile/features/tasks/presentation/work_detail_screen.dart';
import 'package:ertad_mobile/widgets/ui_components.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _UploadRetryAdapter implements HttpClientAdapter {
  int uploadCalls = 0;
  bool refreshHadAuthHeader = false;
  final List<int> uploadLengths = <int>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.path.endsWith('/mobile/auth/refresh')) {
      refreshHadAuthHeader = options.headers.containsKey('Authorization');
      return ResponseBody.fromString(
        jsonEncode({
          'sessionToken': 'fresh-tok',
          'csrfToken': 'fresh-csrf',
          'refreshToken': 'fresh-ref',
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }

    if (options.path.endsWith('/mobile/channels/attachment')) {
      uploadCalls++;
      int byteCount = 0;
      if (requestStream != null) {
        await for (final chunk in requestStream) {
          byteCount += chunk.length;
        }
      }
      uploadLengths.add(byteCount);
      if (uploadCalls == 1) {
        return ResponseBody.fromString(
          jsonEncode({'error': {'code': 'UNAUTHORIZED', 'message': 'Expired'}}),
          401,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      }
      return ResponseBody.fromString(
        jsonEncode({'id': 'att-uploaded-1', 'mediaType': 'image/png'}),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }

    return ResponseBody.fromString('{}', 404);
  }

  @override
  void close({bool force = false}) {}
}

class _SilentAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    throw DioException.connectionError(
      requestOptions: options,
      reason: 'Offline',
    );
  }

  @override
  void close({bool force = false}) {}
}

class _BiometricGateRecordingAdapter implements HttpClientAdapter {
  String assuranceLevel;
  bool needsSelfieReauth;
  final List<String> paths = <String>[];

  _BiometricGateRecordingAdapter({
    required this.assuranceLevel,
    required this.needsSelfieReauth,
  });

  ResponseBody _json(Object body, [int status = 200]) => ResponseBody.fromString(
        jsonEncode(body),
        status,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    paths.add(options.path);
    final p = options.path;
    if (p.endsWith('/mobile/workspace/bootstrap')) {
      return _json({
        'units': [
          {
            'id': '00000000-0000-4000-8000-000000000001',
            'name': 'Test Org',
            'unitName': 'Unit A',
            'roleLabel': 'Member',
          },
        ],
        'groups': const [],
        'channels': const [],
        'summary': {'urgent': const [], 'openDecisions': 0, 'openWork': 0},
        'inbox': {'unread': 0, 'items': const []},
      });
    }
    if (p.endsWith('/mobile/privacy') || p.endsWith('/mobile/account/privacy')) {
      return _json({'disclosureMode': 'private_hidden'});
    }
    if (p.endsWith('/mobile/m4/status')) {
      return _json({
        'assuranceLevel': assuranceLevel,
        'sodCscaVerified': assuranceLevel == 'biometric_verified',
        'requireDeviceAttestation': false,
        'deviceTrusted': true,
        'needsSelfieReauth': needsSelfieReauth,
      });
    }
    if (p.endsWith('/mobile/inbox')) {
      return _json({'items': const [], 'unread': 0});
    }
    if (p.endsWith('/mobile/collective/points') ||
        p.endsWith('/mobile/decisions/points')) {
      return _json({'balance': '0', 'entries': const []});
    }
    if (p.endsWith('/mobile/territory/my-groups')) {
      return _json({'pendingAdmissions': const []});
    }
    if (p.endsWith('/mobile/referrals/summary') ||
        p.endsWith('/mobile/m4/profile') ||
        p.endsWith('/mobile/feed/impressions')) {
      return _json({'ok': true, 'memberId': 'm-test-1'});
    }
    if (p.endsWith('/mobile/account/notifications')) {
      return _json({'channels': const <Object>[]});
    }
    if (p.endsWith('/mobile/channels/list')) {
      return _json({
        'items': [
          {'id': 'ch-1', 'name': 'General', 'unreadCount': 2},
        ],
      });
    }
    if (p.endsWith('/mobile/decisions/list') ||
        p.endsWith('/mobile/work/list') ||
        p.endsWith('/mobile/work/event_list') ||
        p.endsWith('/mobile/work/units') ||
        p.endsWith('/mobile/channels/units') ||
        p.endsWith('/mobile/decisions/audiences')) {
      return _json({'items': const <Object>[]});
    }
    if (p.endsWith('/mobile/feed')) {
      return _json({'items': const [], 'units': const [], 'restricted': false});
    }
    return _json(const <Object>[]);
  }

  @override
  void close({bool force = false}) {}
}

class _FixedShellNotifier extends ShellSessionNotifier {
  _FixedShellNotifier(super.api, ShellSessionState initial)
      : super(autoConnect: false) {
    state = initial;
  }

  void setStateForTest(ShellSessionState next) {
    state = next;
  }
}

void main() {
  test(
    'MobileApiClient uploadChannelAttachment retries cleanly after 401 refresh and skips stale Auth header on /refresh',
    () async {
      FlutterSecureStorage.setMockInitialValues(<String, String>{
        'ertad_mobile_session_token': 'stale-tok',
        'ertad_mobile_csrf_token': 'stale-csrf',
        'ertad_mobile_refresh_token': 'ref-tok',
      });
      final adapter = _UploadRetryAdapter();
      final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
        ..httpClientAdapter = adapter;
      final client = MobileApiClient(dio: dio);

      final res = await client.uploadChannelAttachment(
        organizationId: 'org-uuid-1',
        channelId: 'ch-uuid-1',
        bytes: Uint8List.fromList([137, 80, 78, 71, 1, 2, 3, 4]),
        contentType: 'image/png',
      );

      expect(res['id'], 'att-uploaded-1');
      expect(adapter.uploadCalls, 2);
      expect(adapter.uploadLengths, [8, 8]);
      expect(adapter.refreshHadAuthHeader, isFalse);
    },
  );

  test(
    'CivicFeedNotifier isolates state across account switches and does not leak demo feed when live org goes offline',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'ertad_feed_cache_v1_member-a_11111111-1111-1111-1111-111111111111':
            jsonEncode({
          'items': [
            {
              'id': 'real-post-a',
              'kind': 'post',
              'unitId': 'unit-a',
              'unitName': 'Saburtalo',
              'createdAt': '2026-12-15T08:00:00Z',
              'isPinned': false,
              'isOfficial': false,
              'tags': <String>[],
              'score': 1.0,
              'payload': {
                'id': 'real-post-a',
                'unitId': 'unit-a',
                'unitName': 'Saburtalo',
                'audienceScope': 'unit_only',
                'postKind': 'member',
                'isOfficial': false,
                'body': 'Cached real member A post',
                'tags': <String>[],
                'isPinned': false,
                'publicShareable': false,
                'createdAt': '2026-12-15T08:00:00Z',
                'mine': true,
                'author': {
                  'memberId': 'member-a',
                  'memberCode': 'MEMA01',
                  'optIn': false,
                  'roleKind': 'member',
                  'label': 'Member #MEMA01',
                },
                'reactions': <String, int>{},
                'myReactions': <String>[],
                'reactionsCount': 0,
                'commentsCount': 0,
                'acksCount': 0,
                'myAck': false,
                'myBookmarked': false,
                'viewsCount': 1,
                'attachmentIds': <String>[],
                'canManage': false,
                'canModerate': false,
                'canEdit': false,
              },
            },
          ],
          'caughtUpAfterId': null,
        }),
      });
      FlutterSecureStorage.setMockInitialValues(<String, String>{});

      final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
        ..httpClientAdapter = _SilentAdapter();
      final api = MobileApiClient(dio: dio);

      final container = ProviderContainer(
        overrides: [
          mobileApiClientProvider.overrideWithValue(api),
          shellSessionProvider.overrideWith(
            (ref) => _FixedShellNotifier(
              api,
              const ShellSessionState(
                isAuthenticated: true,
                memberId: 'member-a',
                activeOrgId: '11111111-1111-1111-1111-111111111111',
                organizations: [
                  OrgContextSummary(
                    id: '11111111-1111-1111-1111-111111111111',
                    name: 'ERTAD',
                    unitName: 'Saburtalo',
                    roleLabel: 'Member',
                  ),
                ],
                isLiveConnected: false,
                isOffline: true,
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(civicFeedProvider.notifier).refresh();
      final stateA = container.read(civicFeedProvider);
      expect(stateA.items.length, 1);
      expect(stateA.items.first.id, 'real-post-a');
      expect(stateA.items.any((e) => e.id.startsWith('demo-')), isFalse);

      // Switch to Member B (different account namespace -> cache for A is wiped)
      final notifier =
          container.read(shellSessionProvider.notifier) as _FixedShellNotifier;
      notifier.setStateForTest(
        const ShellSessionState(
          isAuthenticated: true,
          memberId: 'member-b',
          activeOrgId: '11111111-1111-1111-1111-111111111111',
          organizations: [
            OrgContextSummary(
              id: '11111111-1111-1111-1111-111111111111',
              name: 'ERTAD',
              unitName: 'Saburtalo',
              roleLabel: 'Member',
            ),
          ],
          isLiveConnected: false,
          isOffline: true,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      final stateB = container.read(civicFeedProvider);
      expect(stateB.items, isEmpty);
    },
  );

  testWidgets(
    'WorkDetailScreen does not claim another member assignment as manager own status',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues(<String, String>{});
      final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
        ..httpClientAdapter = _SilentAdapter();
      final api = MobileApiClient(dio: dio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            mobileApiClientProvider.overrideWithValue(api),
            shellSessionProvider.overrideWith(
              (ref) => _FixedShellNotifier(
                api,
                const ShellSessionState(
                  isAuthenticated: true,
                  memberId: 'manager-self',
                  isLiveConnected: false,
                ),
              ),
            ),
          ],
          child: MaterialApp(
            theme: ErtadTheme.lightTheme,
            home: const WorkDetailScreen(
              organizationId: 'org-1',
              initialWork: <String, dynamic>{
                'id': 'work-1',
                'title': 'Coordinate neighborhood meeting',
                'description': 'Prepare agenda',
                'status': 'open',
                'priority': 'normal',
                'capacity': 2,
                'used': 1,
                'version': 1,
                'canManage': true,
                'assignments': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'memberId': 'volunteer-other',
                    'memberLabel': 'Volunteer #V1',
                    'status': 'applied',
                  },
                ],
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Manager has NOT applied personally -> primary action must remain Apply for task, not Withdraw
      expect(find.text('Withdraw'), findsNothing);
      expect(find.text('Apply for task'), findsOneWidget);
    },
  );

  testWidgets('ERTADErrorDialog renders themed ERTAD Dialog without raw AlertDialog', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ErtadTheme.lightTheme,
        home: const Scaffold(
          body: ERTADErrorDialog(
            title: 'Network Error',
            message: 'Please retry.',
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('ErtadCategoryBar hides badge dot on active selected segment only', (
    tester,
  ) async {
    int selected = 1;
    await tester.pumpWidget(
      MaterialApp(
        theme: ErtadTheme.lightTheme,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              return ErtadCategoryBar(
                items: const [
                  ErtadCategoryItem(label: 'New', badgeCount: 2),
                  ErtadCategoryItem(label: 'Mine', badgeCount: 3),
                  ErtadCategoryItem(label: 'Archive', badgeCount: 0),
                ],
                selectedIndex: selected,
                onSelected: (idx) => setState(() => selected = idx),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();

    Iterable<Container> findDots() {
      return tester.widgetList<Container>(find.byType(Container)).where((c) {
        final dec = c.decoration;
        return dec is BoxDecoration &&
            dec.shape == BoxShape.circle &&
            c.constraints?.maxWidth == 7 &&
            c.constraints?.maxHeight == 7;
      });
    }

    // Only the unselected 'New' tab (badgeCount=2) has a dot; active 'Mine' (badgeCount=3) has none.
    expect(findDots().length, 1);

    await tester.tap(find.text('New'));
    await tester.pump();
    // Now 'New' is active and 'Mine' is unselected -> still 1 dot (now on 'Mine').
    expect(findDots().length, 1);
  });

  testWidgets(
    'OrgContextSheet displays saved phone, pre-fills phone edit without double prefix, and saves region',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues(<String, String>{
        'profile_phone_member-qa-1': '+995599112233',
      });
      SharedPreferences.setMockInitialValues(<String, Object>{
        'member_region_member-qa-1': 'GE-IM',
      });

      final api = MobileApiClient(
        dio: Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
          ..httpClientAdapter = _SilentAdapter(),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            mobileApiClientProvider.overrideWithValue(api),
            shellSessionProvider.overrideWith(
              (ref) => _FixedShellNotifier(
                api,
                const ShellSessionState(
                  isAuthenticated: true,
                  memberId: 'member-qa-1',
                  isLiveConnected: false,
                  memberProfile: <String, dynamic>{
                    'hasPhone': true,
                    'phoneHint': '+9955***33',
                    'regionCode': 'GE-IM',
                  },
                ),
              ),
            ),
          ],
          child: MaterialApp(
            theme: ErtadTheme.lightTheme,
            home: const Scaffold(body: OrgContextSheet()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Displays formatted full saved phone & resolved saved region label.
      expect(find.text('+995 599 11 22 33'), findsOneWidget);
      expect(find.textContaining('იმერეთი'), findsOneWidget);

      // Tap Edit phone -> opens modal pre-filled with '599112233' (not '+995599112233').
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(find.text('599112233'), findsOneWidget);
      expect(find.text('🇬🇪 +995 (GE)'), findsOneWidget);
    },
  );

  testWidgets(
    'ErtadFeedbackOverlay renders toast in MaterialApp.builder without Overlay crash',
    (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: ErtadTheme.lightTheme,
            builder: (_, child) => ErtadFeedbackOverlay(child: child!),
            home: const Scaffold(body: SizedBox()),
          ),
        ),
      );
      await tester.pump();

      container
          .read(ertadFeedbackProvider.notifier)
          .showSuccess('რეგიონი შენახულია');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull);
      expect(find.text('რეგიონი შენახულია'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    },
  );

  test(
    'unverified and selfie-reauth sessions skip /mobile/feed/impressions and /mobile/channels while verified sessions call them',
    () async {
      FlutterSecureStorage.setMockInitialValues(<String, String>{
        'ertad_mobile_session_token': 'tok-1',
        'ertad_mobile_csrf_token': 'csrf-1',
      });
      SharedPreferences.setMockInitialValues(<String, Object>{});

      const orgId = '00000000-0000-4000-8000-000000000001';
      const postUuid = '00000000-0000-4000-8000-000000000011';

      final adapter = _BiometricGateRecordingAdapter(
        assuranceLevel: 'google_scoped',
        needsSelfieReauth: false,
      );
      final api = MobileApiClient(
        dio: Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
          ..httpClientAdapter = adapter,
      );
      final notifier = _FixedShellNotifier(
        api,
        const ShellSessionState(
          isAuthenticated: true,
          isLiveConnected: true,
          activeOrgId: orgId,
          m4AssuranceLevel: 'google_scoped',
          m4NeedsSelfieReauth: false,
        ),
      );
      final container = ProviderContainer(
        overrides: [
          mobileApiClientProvider.overrideWithValue(api),
          shellSessionProvider.overrideWith((ref) => notifier),
        ],
      );
      addTearDown(container.dispose);

      // 1. Unverified session: refreshWorkspace, refreshChannelsAndInbox, impressions all skip gated routes.
      await notifier.refreshWorkspace();
      expect(adapter.paths.where((p) => p == '/mobile/m4/status').length, 1);
      expect(adapter.paths, isNot(contains('/mobile/channels/list')));
      expect(adapter.paths, isNot(contains('/mobile/channels/units')));

      adapter.paths.clear();
      await notifier.refreshChannelsAndInbox();
      expect(adapter.paths, isNot(contains('/mobile/channels/list')));
      expect(adapter.paths, contains('/mobile/inbox'));

      adapter.paths.clear();
      final feed = container.read(civicFeedProvider.notifier);
      feed.markPostSeen(postUuid);
      await feed.flushImpressions();
      expect(adapter.paths, isNot(contains('/mobile/feed/impressions')));

      // 2. Biometric verified WITH needsSelfieReauth=true: matches backend SQL 0078 (assurance_level == biometric_verified).
      adapter.assuranceLevel = 'biometric_verified';
      adapter.needsSelfieReauth = true;
      adapter.paths.clear();
      await notifier.refreshWorkspace();
      expect(adapter.paths, contains('/mobile/channels/list'));
      expect(adapter.paths, contains('/mobile/channels/units'));

      adapter.paths.clear();
      feed.markPostSeen(postUuid);
      await feed.flushImpressions();
      expect(adapter.paths, contains('/mobile/feed/impressions'));

      // 3. Fully verified (biometric_verified & !needsSelfieReauth): both channels and impressions fire.
      adapter.assuranceLevel = 'biometric_verified';
      adapter.needsSelfieReauth = false;
      adapter.paths.clear();
      await notifier.refreshWorkspace();
      expect(adapter.paths, contains('/mobile/channels/list'));
      expect(adapter.paths, contains('/mobile/channels/units'));

      adapter.paths.clear();
      await notifier.refreshChannelsAndInbox();
      expect(adapter.paths, contains('/mobile/channels/list'));

      adapter.paths.clear();
      feed.markPostSeen(postUuid);
      await feed.flushImpressions();
      expect(adapter.paths, contains('/mobile/feed/impressions'));
    },
  );

  test(
    'SseFrameParser and MobileRealtimeSignal handle chunked frames, comments, and malformed payloads safely',
    () {
      final parser = SseFrameParser();
      expect(parser.addChunk(': keepalive\n\n'), isEmpty);

      final part1 = parser.addChunk('event: invalidate\nda');
      expect(part1, isEmpty);

      final part2 = parser.addChunk(
        'ta: {"topic":"channel","organizationId":"org-1","channelId":"ch-9"}\n\n',
      );
      expect(part2, hasLength(1));
      final sig = MobileRealtimeSignal.tryParse(part2.first.event, part2.first.data);
      expect(sig, isNotNull);
      expect(sig!.topic, 'channel');
      expect(sig.organizationId, 'org-1');
      expect(sig.channelId, 'ch-9');

      expect(MobileRealtimeSignal.tryParse('ready', '{}'), isNull);
      expect(MobileRealtimeSignal.tryParse('invalidate', 'not-json'), isNull);
      expect(MobileRealtimeSignal.tryParse('invalidate', '{"topic":""}'), isNull);
    },
  );

  testWidgets(
    'ErtadErrorMapper localizes 429 RATE_LIMITED and shellTr provides closed/session_ended translations',
    (tester) async {
      final err = MobileApiException(
        statusCode: 429,
        code: 'RATE_LIMITED',
        message: 'Too many requests',
      );
      final ka = ErtadErrorMapper.describe(err, georgian: true);
      final en = ErtadErrorMapper.describe(err, georgian: false);
      expect(ka.message, contains('1 წუთში'));
      expect(ka.diagnosticCode, 'ERT-429-RATE_LIMITED');
      expect(en.message.toLowerCase(), contains('too many attempts'));

      final loc = LocalizationService();
      await loc.setLanguage(AppLanguage.georgian);
      await tester.pumpWidget(
        legacy_provider.ChangeNotifierProvider<LocalizationService>.value(
          value: loc,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Column(
                children: [
                  Text(shellTr(context, 'closed_label')),
                  Text(shellTr(context, 'session_ended_signin')),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.text('დასრულებულია'), findsOneWidget);
      expect(find.text('სესია დასრულდა — გთხოვთ ხელახლა შეხვიდეთ.'), findsOneWidget);
    },
  );

  testWidgets(
    'InboxEntryCard localizes contribution_record title and award status in Georgian',
    (tester) async {
      final loc = LocalizationService();
      await loc.setLanguage(AppLanguage.georgian);
      await tester.pumpWidget(
        ProviderScope(
          child: legacy_provider.ChangeNotifierProvider<LocalizationService>.value(
            value: loc,
            child: MaterialApp(
              theme: ErtadTheme.lightTheme,
              home: const Scaffold(
                body: InboxEntryCard(
                  item: {
                    'source': 'contribution',
                    'id': 'c-1',
                    'version': 1,
                    'title': 'contribution_record',
                    'unitName': 'რეგიონი A',
                    'status': 'award',
                    'unread': false,
                    'action': '',
                  },
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('ქულების ჩანაწერი'), findsOneWidget);
      expect(find.text('რეგიონი A · დარიცხვა'), findsOneWidget);
      expect(find.text('contribution_record'), findsNothing);
      expect(find.text('award'), findsNothing);
    },
  );
}
