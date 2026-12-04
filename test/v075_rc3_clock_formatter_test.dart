import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/shared/widgets/clock_input.dart';

void main() {
  test('numeric keypad auto-inserts colon and validates 24-hour times', () {
    const formatter = JStudiosV075ClockFormatter();
    const old = TextEditingValue.empty;
    TextEditingValue input(String text) => TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    expect(formatter.formatEditUpdate(old, input('0750')).text, '07:50');
    expect(formatter.formatEditUpdate(old, input('075')).text, '07:5');
    expect(formatter.formatEditUpdate(old, input('930')).text, '09:30');
    expect(JStudiosV074ClockInput.parse('0750'), 470);
    expect(JStudiosV074ClockInput.parse('930'), 570);
    expect(JStudiosV074ClockInput.parse('1:23'), 83);
    expect(JStudiosV074ClockInput.parse('24:00'), 1440);
    for (final invalid in ['25:00', '13:60', '10:5', '1:234', '']) {
      expect(JStudiosV074ClockInput.parse(invalid), isNull);
    }
  });
}
