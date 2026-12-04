import 'calendar_models.dart';

/// Read-only source of the effective schedule for a local calendar day.
///
/// Implementations must preserve the local date, lesson-minute semantics and
/// subject identity. Mutations, source conflicts and external authorization
/// are intentionally outside this contract.
abstract interface class TimetableProvider {
  Future<List<JStudiosV070Slot>> slotsOn(DateTime date);
}
