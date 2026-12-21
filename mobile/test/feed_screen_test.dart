import 'package:ertad_mobile/core/state/shell_providers.dart';
import 'package:ertad_mobile/core/theme/ertad_theme.dart';
import 'package:ertad_mobile/features/home/presentation/home_tab_screen.dart';
import 'package:ertad_mobile/services/localization_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart' as legacy_provider;

Future<void> _pumpHomeFeed(
  WidgetTester tester, {
  required Size size,
  required double textScale,
  required ThemeData theme,
  required LocalizationService loc,
  required ProviderContainer container,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  final errors = <FlutterErrorDetails>[];
  final oldOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    errors.add(details);
  };
  try {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: legacy_provider.ChangeNotifierProvider<LocalizationService>.value(
          value: loc,
          child: MaterialApp(
            theme: theme,
            home: MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: TextScaler.linear(textScale),
              ),
              child: const Scaffold(body: HomeTabScreen()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  } finally {
    FlutterError.onError = oldOnError;
  }

  expect(errors, isEmpty, reason: 'Zero Flutter errors allowed at $size / ${textScale}x');
}

void main() {
  testWidgets('Civic Feed renders with zero overflow at 360px/412px 2x Dark & Light', (
    tester,
  ) async {
    final loc = LocalizationService();
    await loc.setLanguage(AppLanguage.english);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container
        .read(shellSessionProvider.notifier)
        .setDevPersona(DevPersona.member);

    await _pumpHomeFeed(
      tester,
      size: const Size(360, 800),
      textScale: 2.0,
      theme: ErtadTheme.darkTheme,
      loc: loc,
      container: container,
    );
    expect(find.text('For you'), findsOneWidget);
    expect(find.text('Latest'), findsOneWidget);

    await _pumpHomeFeed(
      tester,
      size: const Size(412, 915),
      textScale: 1.0,
      theme: ErtadTheme.lightTheme,
      loc: loc,
      container: container,
    );
    expect(find.textContaining('Welcome to the ERTAD Civic Stream'), findsOneWidget);
  });

  testWidgets('Civic Feed switches modes, scopes, opens composer, reacts & bookmarks', (
    tester,
  ) async {
    final loc = LocalizationService();
    await loc.setLanguage(AppLanguage.english);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container
        .read(shellSessionProvider.notifier)
        .setDevPersona(DevPersona.member);

    await _pumpHomeFeed(
      tester,
      size: const Size(412, 915),
      textScale: 1.0,
      theme: ErtadTheme.darkTheme,
      loc: loc,
      container: container,
    );

    // Toggle Latest mode
    await tester.tap(find.text('Latest'));
    await tester.pumpAndSettle();

    // Filter Action scope via Filter Sheet -> hides demo plain post
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Action'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Welcome to the ERTAD Civic Stream'), findsNothing);

    // Dismiss active filter pill -> returns cleanly to All scope
    await tester.tap(
      find.descendant(
        of: find.byType(InputChip),
        matching: find.byType(Icon),
      ).last,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Welcome to the ERTAD Civic Stream'), findsOneWidget);

    // Optimistic Heart toggle (6 -> 7)
    expect(find.text('6'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.favorite_border_rounded).first);
    await tester.pumpAndSettle();
    expect(find.text('7'), findsOneWidget);

    // Optimistic Bookmark -> visible under Saved scope via Filter Sheet
    await tester.tap(find.byIcon(Icons.bookmark_border_rounded).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Saved'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Welcome to the ERTAD Civic Stream'), findsOneWidget);

    // Open Filter Sheet -> All scope & Composer sheet -> create demo post
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Share an update'));
    await tester.pumpAndSettle();
    expect(find.text('New post'), findsOneWidget);

    await tester.enterText(
      find.byType(TextField).first,
      'Saburtalo civic meetup tomorrow at 18:00',
    );
    await tester.tap(find.text('Publish'));
    await tester.pumpAndSettle();
    expect(find.text('Saburtalo civic meetup tomorrow at 18:00'), findsOneWidget);
    // Flush feedback toast timer cleanly before test teardown.
    await tester.pump(const Duration(seconds: 4));
  });
}
