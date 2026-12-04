import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/shared/widgets/clock_input.dart';

void main() {
  test('HH:mm parses 24h clock including common teaching times', () {
    expect(JStudiosV074ClockInput.parse('07:50'), 470);
    expect(JStudiosV074ClockInput.parse('10:25'), 625);
    expect(JStudiosV074ClockInput.parse('23:59'), 1439);
    expect(JStudiosV074ClockInput.parse('24:00'), 1440);
  });

  test('HH:mm rejects invalid and partial values', () {
    for (final value in ['25:00', '13:60', '24:01', 'abc', '10:5', '']) {
      expect(
        JStudiosV074ClockInput.parse(value),
        isNull,
        reason: 'The invalid input $value was accepted',
      );
    }
  });

  test('clock formats values without a radial picker', () {
    expect(JStudiosV074ClockInput.format(470), '07:50');
    expect(JStudiosV074ClockInput.format(1440), '24:00');
  });
}
