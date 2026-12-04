import 'legal_acceptance.dart';

enum LegalEntryOutcome { accepted, declined, unavailable }

/// A single authorized account entry attempt. The caller must revoke its
/// session lease on exit. This class never opens a school workspace.
final class LegalWorkspaceGate {
  LegalWorkspaceGate({
    required this.loadBundle,
    required this.openStore,
    required this.closeStore,
    required this.now,
  });
  final Future<LegalDocumentBundle> Function() loadBundle;
  final Future<LegalReceiptStore> Function(String scope) openStore;
  final Future<void> Function(LegalReceiptStore store) closeStore;
  final DateTime Function() now;
  bool _busy = false;

  Future<LegalEntryOutcome> authorize({
    required String scope,
    required String language,
    required bool Function() sessionActive,
    required Future<LegalAcceptanceIntent?> Function(
      LegalDocumentBundle bundle,
      String language,
    )
    prompt,
  }) async {
    if (_busy) return LegalEntryOutcome.unavailable;
    _busy = true;
    LegalReceiptStore? store;
    var revoked = false;
    bool active() {
      if (revoked) return false;
      try {
        revoked = !sessionActive();
      } catch (_) {
        revoked = true;
      }
      return !revoked;
    }

    var outcome = LegalEntryOutcome.unavailable;
    try {
      if (!active()) return outcome;
      final bundle = await loadBundle();
      if (!active()) return outcome;
      store = await openStore(scope);
      if (!active()) return outcome;
      final controller = LegalAcceptanceController(
        scope: scope,
        bundle: bundle,
        store: store,
        sessionActive: active,
        now: now,
      );
      final status = await controller.inspect();
      if (!active()) return outcome;
      if (status == LegalAcceptanceState.accepted) {
        outcome = LegalEntryOutcome.accepted;
      } else if (status == LegalAcceptanceState.required) {
        final intent = await prompt(bundle, language);
        if (!active()) return outcome;
        if (intent == null) {
          outcome = LegalEntryOutcome.declined;
        } else if (intent.uiLanguage == language &&
            await controller.accept(intent) == LegalAcceptanceState.accepted &&
            active()) {
          outcome = LegalEntryOutcome.accepted;
        }
      }
    } catch (_) {
      outcome = LegalEntryOutcome.unavailable;
    } finally {
      try {
        if (store != null) await closeStore(store);
      } catch (_) {
        outcome = LegalEntryOutcome.unavailable;
      }
      _busy = false;
    }
    return active() ? outcome : LegalEntryOutcome.unavailable;
  }
}
