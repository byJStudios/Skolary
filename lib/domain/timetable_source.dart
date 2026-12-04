import 'calendar_models.dart';
import 'timetable_provider.dart';

/// A preference, not a promise that the remote account is connected.
enum TimetableSource { webUntis, local }

enum TimetableOrigin { remote, cached, local, unavailable }

/// Only expected connectivity/session failures may trigger a cached read.
/// Mapping errors and programming errors must surface instead of silently
/// replacing a schedule.
class TimetableUnavailable implements Exception {
  const TimetableUnavailable();
}

/// Account- and school-scoped by the composition root. Dates are school-local
/// civil dates; never convert UTC instants implicitly.
abstract interface class TimetableDayCache {
  Future<TimetableDay?> read(DateTime day);
  Future<void> write(TimetableDay day);
}

class TimetableDay {
  TimetableDay({
    required DateTime day,
    required this.origin,
    required Iterable<JStudiosV070Slot> slots,
    this.fetchedAt,
  }) : day = DateTime(day.year, day.month, day.day),
       slots = List.unmodifiable(slots);

  final DateTime day;
  final TimetableOrigin origin;
  final List<JStudiosV070Slot> slots;
  final DateTime? fetchedAt;

  bool get hasSchedule => origin != TimetableOrigin.unavailable;
}

/// Pure source policy. Does not modify local timetable templates, personal
/// records or historical attendance. Production wiring is a separate gate.
class TimetableSourceResolver {
  TimetableSourceResolver({
    required this.local,
    required this.remote,
    required this.cache,
    required this.clock,
  });

  final TimetableProvider local;
  final TimetableProvider remote;
  final TimetableDayCache cache;
  final DateTime Function() clock;

  Future<TimetableDay> resolve(DateTime date, TimetableSource source) async {
    if (date.isUtc) {
      throw ArgumentError.value(date, 'date', 'Expected school-local date');
    }
    final day = DateTime(date.year, date.month, date.day);
    if (source == TimetableSource.local) {
      return TimetableDay(
        day: day,
        origin: TimetableOrigin.local,
        slots: await local.slotsOn(day),
      );
    }

    final List<JStudiosV070Slot> slots;
    try {
      slots = await remote.slotsOn(day);
    } on TimetableUnavailable {
      final cached = await cache.read(day);
      if (cached != null) {
        if (cached.day != day || cached.origin != TimetableOrigin.remote) {
          throw StateError('Invalid cached timetable day');
        }
        return TimetableDay(
          day: day,
          origin: TimetableOrigin.cached,
          slots: cached.slots,
          fetchedAt: cached.fetchedAt,
        );
      }
      return TimetableDay(
        day: day,
        origin: TimetableOrigin.unavailable,
        slots: const [],
      );
    }
    final result = TimetableDay(
      day: day,
      origin: TimetableOrigin.remote,
      slots: slots,
      fetchedAt: clock().toUtc(),
    );
    await cache.write(result);
    return result;
  }
}
