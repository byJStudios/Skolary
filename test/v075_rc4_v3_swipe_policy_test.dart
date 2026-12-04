import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/app/navigation/navigation_gestures.dart';

void main() {
  test('short intentional flick navigates, incidental drag does not', () {
    expect(JStudiosV075SwipePolicy.direction(distance: -28, velocity: -690), 1);
    expect(JStudiosV075SwipePolicy.direction(distance: 31, velocity: 610), -1);
    expect(JStudiosV075SwipePolicy.direction(distance: -70, velocity: -60), 1);
    expect(
      JStudiosV075SwipePolicy.direction(distance: 12, velocity: 90),
      isNull,
    );
    expect(
      JStudiosV075SwipePolicy.direction(distance: double.nan, velocity: 600),
      isNull,
    );
  });
}
