import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glitch_tv/core/services/data_usage_service.dart';
import 'package:glitch_tv/core/utils/app_theme.dart';
import 'package:glitch_tv/features/settings/presentation/view/widgets/data_usage_card.dart';
import 'package:glitch_tv/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrapWithApp(Widget child, {Locale locale = const Locale('en')}) {
  return ScreenUtilInit(
    designSize: const Size(411, 869),
    builder: (context, _) {
      return MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: AppTheme.darkTheme,
        home: Scaffold(body: Center(child: child)),
      );
    },
  );
}

void main() {
  group('DataUsageService Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('formatMegabytesValue formats MB accurately', () {
      expect(DataUsageService.formatMegabytesValue(0), '0.00');
      expect(DataUsageService.formatMegabytesValue(1024 * 1024), '1.00');
      expect(
        DataUsageService.formatMegabytesValue((2.5 * 1024 * 1024).round()),
        '2.50',
      );
      expect(
        DataUsageService.formatMegabytesValue((150.34 * 1024 * 1024).round()),
        '150.3',
      );
    });

    test('computeUpdatedUsage accumulates deltas and survives reboot reset', () {
      // First launch baseline
      final init = DataUsageService.computeUpdatedUsage(
        currentCounterBytes: 5000,
        previousLastCounterBytes: null,
        previousStoredTotalBytes: 0,
        sessionStartCounterBytes: null,
      );
      expect(init.totalBytes, 0);
      expect(init.sessionBytes, 0);
      expect(init.lastCounterBytes, 5000);
      expect(init.sessionStartBytes, 5000);

      // Normal traffic growth (+2 MB)
      const twoMb = 2 * 1024 * 1024;
      final afterGrowth = DataUsageService.computeUpdatedUsage(
        currentCounterBytes: 5000 + twoMb,
        previousLastCounterBytes: init.lastCounterBytes,
        previousStoredTotalBytes: init.totalBytes,
        sessionStartCounterBytes: init.sessionStartBytes,
      );
      expect(afterGrowth.totalBytes, twoMb);
      expect(afterGrowth.sessionBytes, twoMb);
      expect(afterGrowth.lastCounterBytes, 5000 + twoMb);

      // Device rebooted: OS counter dropped from (5000 + 2MB) to 1MB
      const oneMb = 1024 * 1024;
      final afterReboot = DataUsageService.computeUpdatedUsage(
        currentCounterBytes: oneMb,
        previousLastCounterBytes: afterGrowth.lastCounterBytes,
        previousStoredTotalBytes: afterGrowth.totalBytes,
        sessionStartCounterBytes: null,
      );
      expect(afterReboot.totalBytes, twoMb + oneMb);
      expect(afterReboot.sessionBytes, 0);
      expect(afterReboot.lastCounterBytes, oneMb);
    });

    test('refresh and reset persist via SharedPreferences with fallback bytes', () async {
      await DataUsageService.instance.reset();
      DataUsageService.instance.recordFallbackBytes(3 * 1024 * 1024);

      final snap = await DataUsageService.instance.refresh();
      expect(snap.totalBytes, 3 * 1024 * 1024);
      expect(snap.sessionBytes, 3 * 1024 * 1024);

      await DataUsageService.instance.reset();
      expect(DataUsageService.instance.snapshot.totalBytes, 0);
      expect(DataUsageService.instance.snapshot.sessionBytes, 0);
    });
  });

  group('DataUsageCard Widget Tests', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await DataUsageService.instance.reset();
    });

    testWidgets(
      'displays MB usage and confirms reset in Arabic',
      timeout: const Timeout(Duration(seconds: 10)),
      (WidgetTester tester) async {
        await tester.runAsync(() async {
          DataUsageService.instance.recordFallbackBytes(5 * 1024 * 1024);
          await DataUsageService.instance.refresh();
        });

        await tester.pumpWidget(
          _wrapWithApp(const DataUsageCard(), locale: const Locale('ar')),
        );
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();

        expect(find.text('إجمالي الاستهلاك'), findsOneWidget);
        expect(find.text('5.00 ميجابايت'), findsOneWidget);
        expect(find.text('الجلسة الحالية: 5.00 ميجابايت'), findsOneWidget);

        await tester.tap(find.text('تصفير'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('تصفير عداد البيانات'), findsOneWidget);

        await tester.tap(find.text('تصفير').last);
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('0.00 ميجابايت'), findsOneWidget);
      },
    );
  });
}
