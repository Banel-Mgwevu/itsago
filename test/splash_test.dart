import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/splash_screen.dart';

void main() {
  Future<void> show(WidgetTester t, {bool reduce = false, Size size = const Size(360, 640), double scale = 2}) async {
    t.view.physicalSize = size * 3;
    t.view.devicePixelRatio = 3;
    t.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearAllTestValues);
    await t.pumpWidget(MediaQuery(
      data: MediaQueryData(size: size, disableAnimations: reduce, textScaler: TextScaler.linear(scale)),
      child: const MaterialApp(home: SplashScreen())));
    await t.pump(const Duration(milliseconds: 950));
  }

  testWidgets('tagline from the list, Made in South Africa, fits 360x640 at 2x text', (t) async {
    await show(t);
    final shown = SplashScreen.taglines.where((s) => find.text(s).evaluate().isNotEmpty);
    expect(shown.length, 1);
    expect(find.text('Made in South Africa 🇿🇦'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pump(const Duration(seconds: 2)); // let it navigate away
  });

  testWidgets('reduce motion: fully shown on the first frame', (t) async {
    await show(t, reduce: true);
    final opacities = t.widgetList<Opacity>(find.byType(Opacity)).map((o) => o.opacity);
    expect(opacities.every((o) => o == 1), isTrue);
    expect(t.takeException(), isNull);
    await t.pump(const Duration(seconds: 2));
  });

  test('minimum time is 1.4 s', () {
    expect(SplashScreen.minimumTime, const Duration(milliseconds: 1400));
  });
}
