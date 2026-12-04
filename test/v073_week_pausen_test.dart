import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/features/timetable/week_grid.dart';

void main() {
  JStudiosV070Slot slot(String id, int from, int to) =>
      JStudiosV070Slot(id: id, startMinute: from, endMinute: to);

  test('Monday starting after first pause does not split the shared break', () {
    final monday = [slot('m3', 590, 635), slot('m4', 635, 680)];
    final normal = [
      slot('a1', 470, 515),
      slot('a2', 515, 560),
      slot('a3', 580, 625),
      slot('a4', 625, 670),
    ];
    // The first shared break is 09:20-09:40 (560..580); Monday's
    // first lesson starts 09:50 and cannot occupy that interval.
    final breaks = JStudiosV071WeekGeometry.commonBreaks([
      monday,
      normal,
      normal,
      normal,
      normal,
    ]);
    expect(breaks.any((b) => b.start == 560 && b.end == 580), isTrue);
  });

  test('a scheduled lesson during a break prevents global merging', () {
    final normal = [slot('a', 470, 515), slot('b', 535, 580)];
    final conflict = [slot('a', 470, 535), slot('b', 535, 580)];
    expect(
      JStudiosV071WeekGeometry.commonBreaks([
        normal,
        normal,
        conflict,
        normal,
        normal,
      ]),
      isEmpty,
    );
  });

  test('a missing entire weekday does not invent a common pause', () {
    final day = [slot('a', 470, 515), slot('b', 535, 580)];
    expect(
      JStudiosV071WeekGeometry.commonBreaks([day, day, [], day, day]),
      isEmpty,
    );
  });
}
