import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/domain/calendar_models.dart';
import 'package:schul_manager_2/domain/timetable_provider.dart';
import 'package:schul_manager_2/domain/timetable_source.dart';
import 'package:schul_manager_2/domain/timetable_workspace.dart';

class Provider implements TimetableProvider {
  Provider(this.read);
  final Future<List<JStudiosV070Slot>> Function(DateTime) read;
  int calls = 0;
  @override
  Future<List<JStudiosV070Slot>> slotsOn(DateTime day) {
    calls++;
    return read(day);
  }
}

class Cache implements TimetableDayCache {
  TimetableDay? value;
  int reads = 0, writes = 0;
  @override
  Future<TimetableDay?> read(DateTime day) async {
    reads++;
    return value;
  }

  @override
  Future<void> write(TimetableDay day) async {
    writes++;
    value = day;
  }
}

void main() {
  final date = DateTime(2026, 11, 30), now = DateTime.utc(2026, 11, 30, 10);
  const slot = JStudiosV070Slot(
    id: 'untis:1',
    startMinute: 480,
    endMinute: 525,
    subjectId: 42,
  );
  late Cache cache;
  late Provider local;
  late bool account, authorized;
  TimetableWorkspace workspace(
    Provider remote, {
    TimetableSource? preference,
  }) => TimetableWorkspace(
    local: local,
    remote: remote,
    cache: cache,
    accountActive: () => account,
    remoteAuthorized: () => authorized,
    clock: () => now,
    initialPreference: preference,
  );
  setUp(() {
    cache = Cache();
    local = Provider((_) async => [slot]);
    account = authorized = true;
  });
  test('authorized remote default; unauthorized installation local', () async {
    final remote = Provider((_) async => []);
    var w = workspace(remote);
    expect(w.source, TimetableSource.webUntis);
    expect((await w.resolve(date))!.origin, TimetableOrigin.remote);
    authorized = false;
    w = workspace(remote);
    expect(w.source, TimetableSource.local);
    expect((await w.resolve(date))!.origin, TimetableOrigin.local);
    expect(remote.calls, 1);
  });
  test('explicit remote preference without permission never touches remote/cache/local', () async {
    authorized = false;
    final remote = Provider((_) async => []);
    final w = workspace(remote, preference: TimetableSource.webUntis);
    expect((await w.resolve(date))!.origin, TimetableOrigin.unavailable);
    expect([remote.calls, cache.reads, local.calls], [0, 0, 0]);
  });
  test('coalesces overlapping requests for same day', () async {
    final gate = Completer<List<JStudiosV070Slot>>();
    final remote = Provider((_) => gate.future);
    final w = workspace(remote);
    final a = w.resolve(date), b = w.resolve(date);
    expect(identical(a, b), isTrue);
    expect(remote.calls, 1);
    gate.complete([slot]);
    expect((await a)!.slots, [slot]);
    expect((await b)!.slots, [slot]);
    expect(cache.writes, 1);
  });
  test(
    'switch to local discards in-flight remote and does not update cache',
    () async {
      final gate = Completer<List<JStudiosV070Slot>>();
      final w = workspace(Provider((_) => gate.future));
      final pending = w.resolve(date);
      w.select(TimetableSource.local);
      expect((await w.resolve(date))!.origin, TimetableOrigin.local);
      gate.complete([slot]);
      expect(await pending, isNull);
      expect(cache.writes, 0);
    },
  );
  test('offline authorized uses cache; revocation forbids it', () async {
    cache.value = TimetableDay(
      day: date,
      origin: TimetableOrigin.remote,
      slots: [slot],
      fetchedAt: now,
    );
    final remote = Provider((_) async => throw const TimetableUnavailable());
    final w = workspace(remote);
    expect((await w.resolve(date))!.origin, TimetableOrigin.cached);
    authorized = false;
    expect((await w.resolve(date))!.origin, TimetableOrigin.unavailable);
    expect(cache.reads, 1);
  });
  test('revocation drains admitted work and refuses later reads', () async {
    final gate = Completer<List<JStudiosV070Slot>>();
    final w = workspace(Provider((_) => gate.future));
    final pending = w.resolve(date);
    final drained = w.revokeAndDrain();
    expect(await w.resolve(date), isNull);
    gate.complete([slot]);
    expect(await pending, isNull);
    await drained;
    expect(cache.writes, 0);
  });
}
