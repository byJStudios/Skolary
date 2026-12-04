import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/backup_strings.dart';
import 'package:schul_manager_2/core/legal_strings.dart';
import 'package:schul_manager_2/core/sync_strings.dart';

void main() {
  test('safety copy has all keys, valid Unicode and matching placeholders', () {
    const languages = ['de', 'en', 'lb', 'ru', 'pl', 'tr', 'uk'];
    List<String> placeholders(String text) =>
        RegExp(r'\{[^}]+\}').allMatches(text).map((m) => m[0]!).toList()
          ..sort();
    void check(String text, String reference, String reason) {
      expect(text, isNotEmpty, reason: reason);
      expect(text, isNot(contains('\uFFFD')), reason: reason);
      expect(placeholders(text), placeholders(reference), reason: reason);
    }

    for (final l in languages) {
      for (final k in SyncMessage.values) {
        check(SyncStrings(l)(k), SyncStrings('de')(k), '$l $k');
      }
      for (final k in LegalMessage.values) {
        check(LegalStrings(l)(k), LegalStrings('de')(k), '$l $k');
      }
      for (final k in BackupMessage.values) {
        check(BackupStrings(l)(k), BackupStrings('de')(k), '$l $k');
      }
    }
  });

  test(
    'Russian upload and receive copy preserve direction and retry semantics',
    () {
      const strings = SyncStrings('ru');
      for (final k in [
        SyncMessage.pendingRetry,
        SyncMessage.pendingRetryConsent,
        SyncMessage.pendingWriteUnconfirmed,
        SyncMessage.epochCarryPending,
        SyncMessage.genesisResumeConsent,
      ]) {
        final s = strings(k).toLowerCase();
        expect(s, contains('отправ'), reason: k.name);
        expect(s, isNot(contains('загруз')), reason: k.name);
      }
      expect(strings(SyncMessage.nativeAwaitDownload), contains('получить'));
      expect(
        strings(SyncMessage.pendingRetryConsent),
        contains('одну повторную отправку'),
      );
      expect(
        strings(SyncMessage.pendingRetryConsent),
        contains('не будут перезаписаны'),
      );
      expect(
        strings(SyncMessage.pendingRetryConsent),
        contains('Дальнейшие попытки недоступны'),
      );
    },
  );

  test('Turkish legal guardian and retry terms match the action', () {
    const legal = LegalStrings('tr');
    const sync = SyncStrings('tr');
    expect(
      legal(LegalMessage.acceptTerms),
      contains('veli veya yasal temsilcinin'),
    );
    expect(legal(LegalMessage.acceptTerms), isNot(contains('vasilerin')));
    expect(
      sync(SyncMessage.pendingRetryConsent),
      contains('yalnızca bir kez daha'),
    );
    expect(
      sync(SyncMessage.pendingRetryConsent),
      contains('revizyonun aynısını'),
    );
    expect(
      sync(SyncMessage.pendingRetryConsent),
      contains('Başka bir deneme yapılamaz'),
    );
    expect(sync(SyncMessage.recoveryConfirmed), startsWith('Geri yükleme'));
    expect(
      const BackupStrings('tr')(BackupMessage.portabilityTitle),
      'Verilerimi yanıma al',
    );
  });
}
