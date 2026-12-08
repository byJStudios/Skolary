import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/admin_panel.dart';

void main() {
  test('OLED admin theme uses readable text on selected glass colour', () {
    final theme = JStudiosV075AdminTheme.create(
      ThemeData.light(),
      oled: true,
      oledGlass: const Color(0xFF253342),
      oledAccent: const Color(0xFF91B3D5),
    );
    expect(theme.brightness, Brightness.dark);
    expect(theme.scaffoldBackgroundColor, Colors.black);
    expect(theme.cardTheme.color, const Color(0xFF253342));
    expect(theme.colorScheme.onSurface.computeLuminance(), greaterThan(0.6));
    expect(theme.appBarTheme.foregroundColor, theme.colorScheme.onSurface);
    final dialog = theme.dialogTheme.shape! as RoundedRectangleBorder;
    expect(dialog.borderRadius, BorderRadius.circular(28));
    expect(dialog.side.style, BorderStyle.solid);
  });
}
