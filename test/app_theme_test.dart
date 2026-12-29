import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zigpower_connect/screens/app_theme.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  test('le clair garde les couleurs d\'origine', () {
    const c = AppColors(dark: false);
    expect(c.background, const Color(0xFFF5F7FA));
    expect(c.card, Colors.white);
    expect(c.accent, const Color(0xFF1B75BC));
    expect(c.grey(600), Colors.grey[600]);
    expect(c.softFill(Colors.orange), Colors.orange.shade50);
    expect(c.softText(Colors.blue, 800), Colors.blue.shade800);
    expect(c.logo, 'assets/logo.png');
  });

  test('le sombre reste lisible', () {
    const c = AppColors(dark: true);
    for (final bg in [c.background, c.card]) {
      for (final fg in [c.text, c.muted, c.accent, c.grey(600), c.grey(800)]) {
        expect(_contrast(fg, bg), greaterThan(4.5));
      }
      for (final m in [Colors.orange, Colors.blue, Colors.green, Colors.red]) {
        final fill = Color.alphaBlend(c.softFill(m), bg);
        expect(_contrast(c.softText(m, 800), fill), greaterThan(4.5));
      }
    }
  });

  for (final b in Brightness.values) {
    testWidgets('la palette suit le téléphone : ${b.name}', (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = b;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      late AppColors colors;
      await tester.pumpWidget(
        MaterialApp(
          theme: lightAppTheme(),
          darkTheme: darkAppTheme(),
          home: Builder(
            builder: (context) {
              colors = context.colors;
              return const SizedBox();
            },
          ),
        ),
      );
      expect(colors.dark, b == Brightness.dark);
    });
  }
}
