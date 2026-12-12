import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mimori/core/theme/app_theme.dart';

void main() {
  test('OLED affects only dark theme', () {
    ThemeData build(Brightness b, bool oled) =>
        AppTheme.build(brightness: b, seed: Colors.blue, pureBlack: oled);
    expect(build(Brightness.dark, true).scaffoldBackgroundColor, Colors.black);
    expect(
      build(Brightness.light, true).scaffoldBackgroundColor,
      build(Brightness.light, false).scaffoldBackgroundColor,
    );
  });
}
