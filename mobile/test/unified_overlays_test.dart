import 'package:ertad_mobile/core/theme/ertad_theme.dart';
import 'package:ertad_mobile/core/widgets/ertad_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'ErtadModalSheetHeader renders long Georgian title in 2 lines at 360px without overflow',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: ErtadTheme.lightTheme,
          home: const Scaffold(
            body: Padding(
              padding: EdgeInsets.all(16),
              child: ErtadModalSheetHeader(
                icon: Icons.location_city_rounded,
                title: 'ადგილობრივი ჯგუფის არჩევა',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final text = tester.widget<Text>(find.text('ადგილობრივი ჯგუფის არჩევა'));
      expect(text.maxLines, 2);
    },
  );

  testWidgets(
    'ErtadSelectField opens unified searchable picker sheet and updates value',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      String? selected = 'r1';
      final options = <ErtadSelectOption<String?>>[
        const ErtadSelectOption<String?>(value: null, label: 'ყველა მუნიციპალიტეტი'),
        for (int i = 1; i <= 10; i++)
          ErtadSelectOption<String?>(
            value: 'r$i',
            label: i == 7 ? 'თბილისი' : 'რეგიონი $i',
          ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: ErtadTheme.lightTheme,
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: ErtadSelectField<String?>(
                  label: 'რეგიონი / ქალაქი',
                  value: selected,
                  hasSelection: true,
                  options: options,
                  onChanged: (v) => setState(() => selected = v),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('რეგიონი 1'));
      await tester.pumpAndSettle();

      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byIcon(Icons.search_rounded), findsOneWidget);

      await tester.enterText(find.byType(TextField).last, 'თბილ');
      await tester.pumpAndSettle();
      expect(find.text('თბილისი'), findsOneWidget);

      await tester.tap(find.text('თბილისი'));
      await tester.pumpAndSettle();
      expect(selected, 'r7');

      // Also verify picking explicit null option works distinctly from cancel
      await tester.tap(find.text('თბილისი'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ყველა მუნიციპალიტეტი'));
      await tester.pumpAndSettle();
      expect(selected, isNull);
    },
  );

  testWidgets(
    'showErtadTextInputDialog presents as a unified bottom sheet and uppercases result',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      String? captured;
      await tester.pumpWidget(
        MaterialApp(
          theme: ErtadTheme.lightTheme,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  captured = await showErtadTextInputDialog(
                    context,
                    title: 'გაქვს მომწვევის კოდი?',
                    hintText: 'ERTAD-P-XXXX-XXXX',
                    cancelLabel: 'გაუქმება',
                    confirmLabel: 'დადასტურება',
                    uppercaseResult: true,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(ErtadModalSheetHeader), findsOneWidget);

      await tester.enterText(find.byType(TextField).last, ' ertad-p-ab12-cd34 ');
      await tester.tap(find.text('დადასტურება'));
      await tester.pumpAndSettle();

      expect(captured, 'ERTAD-P-AB12-CD34');
    },
  );
}
