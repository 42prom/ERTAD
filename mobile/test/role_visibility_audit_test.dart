import 'package:ertad_mobile/core/network/mobile_api_client.dart';
import 'package:ertad_mobile/core/state/feed_providers.dart';
import 'package:ertad_mobile/core/state/shell_providers.dart';
import 'package:ertad_mobile/core/theme/ertad_theme.dart';
import 'package:ertad_mobile/features/home/presentation/home_tab_screen.dart';
import 'package:ertad_mobile/features/messages/presentation/messages_tab_screen.dart';
import 'package:ertad_mobile/features/polls/presentation/polls_tab_screen.dart';
import 'package:ertad_mobile/features/tasks/presentation/tasks_tab_screen.dart';
import 'package:ertad_mobile/models/feed_item.dart';
import 'package:ertad_mobile/models/poll.dart';
import 'package:ertad_mobile/services/localization_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart' as legacy_provider;
import 'package:shared_preferences/shared_preferences.dart';

class _RoleAuditSessionNotifier extends ShellSessionNotifier {
  _RoleAuditSessionNotifier(
    super.api, {
    required String assuranceLevel,
    required bool isManager,
    required bool canCreateWork,
    required bool canCreateChannel,
    required bool canCreateDecision,
  }) {
    state = ShellSessionState(
      organizations: const <OrgContextSummary>[
        OrgContextSummary(
          id: '11111111-1111-4111-8111-111111111111',
          name: 'ERTAD Live',
          unitName: 'Saburtalo',
          roleLabel: 'Member',
        ),
      ],
      activeOrgId: '11111111-1111-4111-8111-111111111111',
      isLiveConnected: true,
      hasManagerAuthority: isManager,
      canCreateWork: canCreateWork,
      canCreateChannel: canCreateChannel,
      canCreateDecision: canCreateDecision,
      m4AssuranceLevel: assuranceLevel,
      m4DeviceTrusted: assuranceLevel == 'biometric_verified',
    );
  }
}

class _StubCivicFeedNotifier extends CivicFeedNotifier {
  _StubCivicFeedNotifier(super.ref, super.api) {
    state = const CivicFeedState(
      units: <FeedUnitOption>[
        FeedUnitOption(
          id: 'u-1',
          name: 'Saburtalo',
          canPostUnit: true,
          canPostDescendants: false,
          canModerate: false,
        ),
      ],
      isLoading: false,
    );
  }

  @override
  void onSessionChanged(ShellSessionState session) {}

  @override
  Future<void> refresh() async {}
}

void main() {
  testWidgets(
    'Unverified member, Verified regular member, and Verified manager see exact role/assurance controls',
    (tester) async {
      TestWidgetsFlutterBinding.ensureInitialized();
      await tester.binding.setSurfaceSize(const Size(1600, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final loc = LocalizationService();
      await loc.setLanguage(AppLanguage.english);
      final api = MobileApiClient(
        baseUrl: 'http://127.0.0.1:13000/api/v1',
        allowDevStepUp: false,
      );

      Widget harness({
        required Key key,
        required String assuranceLevel,
        required bool isManager,
        required bool canCreateWork,
        required bool canCreateChannel,
        required bool canCreateDecision,
      }) {
        return ProviderScope(
          key: key,
          overrides: [
            mobileApiClientProvider.overrideWithValue(api),
            shellSessionProvider.overrideWith(
              (_) => _RoleAuditSessionNotifier(
                api,
                assuranceLevel: assuranceLevel,
                isManager: isManager,
                canCreateWork: canCreateWork,
                canCreateChannel: canCreateChannel,
                canCreateDecision: canCreateDecision,
              ),
            ),
            civicFeedProvider.overrideWith(
              (ref) => _StubCivicFeedNotifier(ref, api),
            ),
          ],
          child: legacy_provider.ChangeNotifierProvider<LocalizationService>.value(
            value: loc,
            child: MaterialApp(
              theme: ErtadTheme.lightTheme,
              home: Scaffold(
                body: Row(
                  children: [
                    const Expanded(child: HomeTabScreen()),
                    const Expanded(child: MessagesTabScreen()),
                    const Expanded(child: TasksTabScreen()),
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

      // 1. Unverified regular member (no biometric assurance)
      await tester.pumpWidget(
        harness(
          key: const ValueKey<String>('unverified-member'),
          assuranceLevel: 'unverified',
          isManager: false,
          canCreateWork: false,
          canCreateChannel: false,
          canCreateDecision: false,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Share an update or idea with your group...'),
        findsNothing,
      );
      expect(find.text('Verify identity'), findsWidgets);
      expect(find.text('New channel'), findsNothing);
      expect(find.text('New private chat'), findsNothing);
      expect(find.text('New task'), findsNothing);
      expect(find.text('Review'), findsNothing);
      expect(find.text('New poll'), findsNothing);

      // 2. Verified regular member (can post feed + start private chat; NO admin creation pills)
      await tester.pumpWidget(
        harness(
          key: const ValueKey<String>('verified-member'),
          assuranceLevel: 'biometric_verified',
          isManager: false,
          canCreateWork: false,
          canCreateChannel: false,
          canCreateDecision: false,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Share an update or idea with your group...'),
        findsOneWidget,
      );
      expect(find.text('Verify identity'), findsNothing);
      expect(find.text('New channel'), findsNothing);
      expect(find.text('New task'), findsNothing);
      expect(find.text('Review'), findsNothing);
      expect(find.text('New poll'), findsNothing);

      // Switch Messages to Private tab (2) -> verified member sees New private chat
      final msgPrivateTab = find.descendant(
        of: find.byType(MessagesTabScreen),
        matching: find.text('Private'),
      );
      await tester.ensureVisible(msgPrivateTab);
      await tester.tap(msgPrivateTab);
      await tester.pumpAndSettle();
      expect(find.text('New private chat'), findsOneWidget);
      expect(find.text('New channel'), findsNothing);

      // 3. Verified manager (sees compact creation pills & Review tab)
      await tester.pumpWidget(
        harness(
          key: const ValueKey<String>('verified-manager'),
          assuranceLevel: 'biometric_verified',
          isManager: true,
          canCreateWork: true,
          canCreateChannel: true,
          canCreateDecision: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('New channel'), findsOneWidget);
      expect(find.text('New task'), findsOneWidget);
      expect(find.text('Review'), findsOneWidget);
      expect(find.text('New poll'), findsOneWidget);
    },
  );
}
