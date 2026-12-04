// Smoke tests for the HapticBridge UI on a small phone screen, without
// Firebase and without a vibration motor (the plugins are not available in
// tests, which exercises the "no vibrator" fallback path).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:haptic_bridge/main.dart';
import 'package:haptic_bridge/state/app_state.dart';

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({'hb_onboarded': true});
  });

  testWidgets('first launch shows the introduction, then the app',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(360, 690);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => AppState.instance.init());
    await tester.pumpWidget(const HapticBridgeApp());
    await settle(tester);
    expect(find.text('Feel the message'), findsOneWidget);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('Next'));
      await settle(tester);
      expect(tester.takeException(), isNull);
    }
    await tester.runAsync(() async {
      await tester.tap(find.text('Get started'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await settle(tester);
    expect(find.byType(NavigationBar), findsOneWidget);
  });

  Future<void> boot(WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 690);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => AppState.instance.init());
    await tester.pumpWidget(const HapticBridgeApp());
    await settle(tester);
  }

  testWidgets('all five tabs render on a small screen without overflow',
      (tester) async {
    await boot(tester);
    expect(find.text('HapticBridge'), findsOneWidget);

    for (final tab in ['Create', 'Learn', 'Lab', 'Insights', 'Home']) {
      await tester.tap(find.text(tab).last);
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'tab $tab');
    }
  });

  testWidgets('every Lab section renders without overflow', (tester) async {
    await boot(tester);
    await tester.tap(find.text('Lab').last);
    await settle(tester);
    for (final section in [
      'Profile',
      'Recognise',
      'Connect',
      'GPS',
      'Device',
      'Adaptive',
    ]) {
      await tester.tap(find.text(section).first);
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'section $section');
    }
  });

  testWidgets('recognition answer is recorded in Insights', (tester) async {
    await boot(tester);
    await tester.tap(find.text('Lab').last);
    await settle(tester);
    await tester.tap(find.text('Recognise').first);
    await settle(tester);

    final play = find.text('Play signal');
    await tester.scrollUntilVisible(play, 150,
        scrollable: find.byType(Scrollable).hitTestable().last);
    await settle(tester);
    await tester.runAsync(() async {
      await tester.tap(play);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await settle(tester);

    // Answer the first option shown (right or wrong, it must be counted).
    final options = find.descendant(
      of: find.byType(Card),
      matching: find.byType(ListTile),
    );
    expect(options, findsWidgets);
    await tester.ensureVisible(options.first);
    await settle(tester);
    await tester.runAsync(() async {
      await tester.tap(options.first);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await settle(tester);

    expect(AppState.instance.recognition.total.attempts, 1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('hb_recognition_v1'), isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('semantic message is encoded and verified by the decoder',
      (tester) async {
    await boot(tester);
    await tester.tap(find.text('Create').last);
    await settle(tester);
    final scrollable = find.byType(Scrollable).hitTestable().first;
    final code = find.text('HL1|NAV|DIR:L|URG:H|DST:N|CNF:1');
    await tester.scrollUntilVisible(code, 200, scrollable: scrollable);
    expect(code, findsOneWidget);

    final decodeButton = find.text('Decode this vibration (machine check)');
    await tester.scrollUntilVisible(decodeButton, 200, scrollable: scrollable);
    await settle(tester);
    await tester.tap(decodeButton);
    await settle(tester);
    expect(find.textContaining('Decoded from the vibration timings alone'),
        findsOneWidget);
  });

  testWidgets('quiz answers are saved for Insights', (tester) async {
    await boot(tester);
    await tester.tap(find.text('Learn').last);
    await settle(tester);
    final option = find.text('A navigation instruction');
    await tester.scrollUntilVisible(option, 300,
        scrollable: find.byType(Scrollable).hitTestable().first);
    await settle(tester);
    await tester.runAsync(() async {
      await tester.tap(option);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await settle(tester);
    expect(AppState.instance.quiz.answers.attempts, 1);
    expect(AppState.instance.quiz.answers.correct, 1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('hb_quiz_v1'), isNotNull);
  });
}
