import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';

void main() {
  test('slab and Fold cover give pinned items their accessible space', () {
    expect(JStudiosV040Navigation.pinCapacity(360, 8), 5);
    expect(JStudiosV040Navigation.pinCapacity(412, 8), 6);
    expect(JStudiosV040Navigation.pinCapacity(500, 8), 8);
    expect(JStudiosV040Navigation.pinCapacity(360, 0), 0);
  });
}
