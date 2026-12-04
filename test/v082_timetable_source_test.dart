import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/domain/calendar_models.dart';
import 'package:schul_manager_2/domain/timetable_provider.dart';
import 'package:schul_manager_2/domain/timetable_source.dart';

class _Provider implements TimetableProvider {
  _Provider(this.slots);
  List<JStudiosV070Slot> slots;
  Object? error;
  int calls = 0;

  @override
  Future<List<JStudiosV070Slot>> slotsOn(DateTime date) async {
    calls++;
    if (error != null) throw error!;
    return slots;
  }
}

class _Cache implements TimetableDayCache {
  final days = <DateTime, TimetableDay>{};

  @override
  Future<TimetableDay?> read(DateTime day) async => days[day];

  @override
  Future<void> write(TimetableDay day) async {
    days[day.day] = day;
  }
}

void main() {
  final day = DateTime(2026, 11, 26);
  final now = DateTime.utc(2026, 11, 26, 10);
  const slot = JStudiosV070Slot(
    id: 'synthetic-1',
    startMinute: 480,
    endMinute: 525,
    subjectId: 1,
  );
  late _Provider local;
  late _Provider remote;
  late _Cache cache;
  late TimetableSourceResolver resolver;

  setUp(() {
    local = _Provider([slot]);
    remote = _Provider([]);
    cache = _Cache();
    resolver = TimetableSourceResolver(
      local: local,
      remote: remote,
      cache: cache,
      clock: () => now,
    );
  });

  test('manual source never queries remote or cache', () async {
    final result = await resolver.resolve(day, TimetableSource.local);
    expect(result.origin, TimetableOrigin.local);
    expect(result.slots, [slot]);
    expect(remote.calls, 0);
    expect(cache.days, isEmpty);
  });

  test('empty remote schedule is authoritative and cacheable', () async {
    final result = await resolver.resolve(day, TimetableSource.webUntis);
    expect(result.origin, TimetableOrigin.remote);
    expect(result.hasSchedule, isTrue);
    expect(result.slots, isEmpty);
    expect(cache.days[day]?.fetchedAt, now);
    expect(local.calls, 0);
  });

  test('offline returns cached day with original timestamp', () async {
    remote.slots = [slot];
    await resolver.resolve(day, TimetableSource.webUntis);
    remote.error = const TimetableUnavailable();
    final result = await resolver.resolve(day, TimetableSource.webUntis);
    expect(result.origin, TimetableOrigin.cached);
    expect(result.slots, [slot]);
    expect(result.fetchedAt, now);
    expect(local.calls, 0);
  });

  test(
    'offline without cache never silently substitutes local schedule',
    () async {
      remote.error = const TimetableUnavailable();
      final result = await resolver.resolve(day, TimetableSource.webUntis);
      expect(result.origin, TimetableOrigin.unavailable);
      expect(result.hasSchedule, isFalse);
      expect(local.calls, 0);
    },
  );

  test('unexpected mapping failure propagates even with cache', () async {
    await resolver.resolve(day, TimetableSource.webUntis);
    remote.error = FormatException('synthetic mapping error');
    await expectLater(
      resolver.resolve(day, TimetableSource.webUntis),
      throwsFormatException,
    );
  });

  test('cache does not substitute a different calendar day', () async {
    await resolver.resolve(day, TimetableSource.webUntis);
    remote.error = const TimetableUnavailable();
    final result = await resolver.resolve(
      DateTime(2026, 11, 27),
      TimetableSource.webUntis,
    );
    expect(result.origin, TimetableOrigin.unavailable);
  });

  test('UTC instants are rejected rather than silently shifted', () async {
    await expectLater(
      resolver.resolve(now, TimetableSource.webUntis),
      throwsArgumentError,
    );
    expect(remote.calls, 0);
  });
}
