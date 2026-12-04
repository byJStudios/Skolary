import 'dart:async';

import 'calendar_models.dart';
import 'timetable_provider.dart';
import 'timetable_source.dart';

/// One authenticated workspace's effective timetable. Until a remote
/// connection is authorized, existing installations remain local. Once
/// enabled, WebUntis is the initial preference; local stays explicit.
/// No writes to the school repository or attendance history.
class TimetableWorkspace {
  TimetableWorkspace({
    required this._local,
    required this._remote,
    required this._cache,
    required this.accountActive,
    required this.remoteAuthorized,
    required this._clock,
    TimetableSource? initialPreference,
  }) : _source =
           initialPreference ??
           (remoteAuthorized()
               ? TimetableSource.webUntis
               : TimetableSource.local);

  final TimetableProvider _local, _remote;
  final TimetableDayCache _cache;
  final DateTime Function() _clock;
  final bool Function() accountActive, remoteAuthorized;
  TimetableSource _source;
  TimetableSource get source => _source;
  bool _closed = false;
  int _generation = 0;
  bool get active => !_closed && accountActive();
  final _requests = <(int, DateTime), Future<TimetableDay?>>{};

  /// Old in-flight results become unusable when the preference changes.
  void select(TimetableSource source) {
    if (!active) throw StateError('Timetable workspace closed.');
    if (source == _source) return;
    _source = source;
    _generation++;
  }

  /// null indicates superseded or revoked work, not an empty schedule.
  /// Coalesces simultaneous requests for the same day and source.
  Future<TimetableDay?> resolve(DateTime date) {
    if (date.isUtc) throw ArgumentError('Expected school-local date.');
    if (!active) return Future.value(null);
    final day = DateTime(date.year, date.month, date.day);
    final generation = _generation;
    final selected = _source;
    final key = (generation, day);
    final existing = _requests[key];
    if (existing != null) return existing;
    final done = Completer<TimetableDay?>();
    _requests[key] = done.future;
    unawaited(() async {
      try {
        done.complete(await _resolve(day, selected, generation));
      } catch (error, stack) {
        if (!active || generation != _generation) {
          done.complete(null);
        } else {
          done.completeError(error, stack);
        }
      } finally {
        _requests.remove(key);
      }
    }());
    return done.future;
  }

  bool _current(int generation) => active && generation == _generation;
  Future<TimetableDay?> _resolve(
    DateTime day,
    TimetableSource selected,
    int generation,
  ) async {
    if (!_current(generation)) return null;
    if (selected == TimetableSource.local) {
      final slots = await _local.slotsOn(day);
      return _current(generation)
          ? TimetableDay(day: day, origin: TimetableOrigin.local, slots: slots)
          : null;
    }
    // Disconnected/removed authorization is not an ordinary offline error.
    // No cache access without explicit authorization for the bound identity.
    if (!remoteAuthorized()) {
      return TimetableDay(
        day: day,
        origin: TimetableOrigin.unavailable,
        slots: const [],
      );
    }
    final List<JStudiosV070Slot> slots;
    final started = _clock().toUtc();
    try {
      slots = await _remote.slotsOn(day);
    } on TimetableUnavailable {
      if (!_current(generation) || !remoteAuthorized()) return null;
      final cached = await _cache.read(day);
      if (!_current(generation) || !remoteAuthorized()) return null;
      if (cached == null) {
        return TimetableDay(
          day: day,
          origin: TimetableOrigin.unavailable,
          slots: const [],
        );
      }
      if (cached.day != day ||
          cached.origin != TimetableOrigin.remote ||
          cached.fetchedAt == null) {
        throw StateError('Invalid cached timetable day.');
      }
      return TimetableDay(
        day: day,
        origin: TimetableOrigin.cached,
        slots: cached.slots,
        fetchedAt: cached.fetchedAt,
      );
    }
    if (!_current(generation) || !remoteAuthorized()) return null;
    // Timestamp at start, so an older delayed response cannot be newer.
    final result = TimetableDay(
      day: day,
      origin: TimetableOrigin.remote,
      slots: slots,
      fetchedAt: started,
    );
    await _cache.write(result);
    return _current(generation) && remoteAuthorized() ? result : null;
  }

  /// The owner may close the cache only after all admitted work is drained.
  Future<void> revokeAndDrain() async {
    _closed = true;
    _generation++;
    final pending = _requests.values.toList();
    for (final future in pending) {
      try {
        await future;
      } catch (_) {}
    }
  }
}
