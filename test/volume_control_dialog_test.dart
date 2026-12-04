import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glitch_tv/core/utils/app_theme.dart';
import 'package:glitch_tv/core/view/widgets/volume_control_dialog.dart';
import 'package:glitch_tv/l10n/app_localizations.dart';

Widget _buildTestApp({
  required double initialVolume,
  required ValueChanged<double> onVolumeChanged,
  Locale locale = const Locale('en'),
}) {
  return ScreenUtilInit(
    designSize: const Size(390, 844),
    builder: (context, _) {
      return MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => showVolumeControlDialog(
                  context: ctx,
                  initialVolume: initialVolume,
                  onVolumeChanged: onVolumeChanged,
                ),
                child: const Text('Open Volume'),
              ),
            ),
          ),
        ),
      );
    },
  );
}

void main() {
  group('VolumeControlDialog Tests', () {
    testWidgets('displays initial percentage and updates via preset chips', (
      WidgetTester tester,
    ) async {
      final reportedVolumes = <double>[];

      await tester.pumpWidget(
        _buildTestApp(
          initialVolume: 0.75,
          onVolumeChanged: reportedVolumes.add,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Volume'));
      await tester.pumpAndSettle();

      expect(find.text('Volume Level'), findsOneWidget);
      expect(find.text('75%'), findsWidgets);
      expect(find.byType(Slider), findsOneWidget);

      await tester.tap(find.widgetWithText(ChoiceChip, '25%'));
      await tester.pumpAndSettle();

      expect(reportedVolumes.last, 0.25);

      await tester.tap(find.widgetWithText(ChoiceChip, 'Mute'));
      await tester.pumpAndSettle();

      expect(reportedVolumes.last, 0.0);
      expect(find.text('0%'), findsOneWidget);
      expect(find.byIcon(Icons.volume_off_rounded), findsOneWidget);

      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('renders Arabic localized labels when locale is ar', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        _buildTestApp(
          initialVolume: 0.5,
          onVolumeChanged: (_) {},
          locale: const Locale('ar'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Volume'));
      await tester.pumpAndSettle();

      expect(find.text('مستوى الصوت'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, 'كتم'), findsOneWidget);
      expect(find.text('تم'), findsOneWidget);
    });

    testWidgets('renders compactly without clipping in landscape fullscreen', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(844, 360);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _buildTestApp(
          initialVolume: 1.0,
          onVolumeChanged: (_) {},
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Volume'));
      await tester.pumpAndSettle();

      final dialogBox = tester.getRect(
        find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(Material),
            )
            .first,
      );
      final muteChipBox = tester.getRect(find.widgetWithText(ChoiceChip, 'Mute'));
      final fullChipBox = tester.getRect(find.widgetWithText(ChoiceChip, '100%'));
      final doneBox = tester.getRect(find.text('Done'));

      expect(dialogBox.height, lessThan(260));
      expect(dialogBox.width, lessThan(380));
      expect(muteChipBox.bottom, lessThanOrEqualTo(doneBox.top));
      expect(fullChipBox.bottom, lessThanOrEqualTo(doneBox.top));
      expect(doneBox.bottom, lessThanOrEqualTo(dialogBox.bottom));
    });
  });
}
