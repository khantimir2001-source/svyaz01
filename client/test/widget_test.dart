import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:svyaz_messenger/core/theme.dart';

void main() {
  test('свяzь uses the dark burgundy theme', () {
    final theme = SvyazTheme.dark();

    expect(theme.brightness, Brightness.dark);
    expect(theme.useMaterial3, isTrue);
    expect(theme.colorScheme.primary, const Color(0xFFE21B62));
  });
}
