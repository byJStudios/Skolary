import '../../core/legal_acceptance.dart';
import 'sqlite_legal_receipt_store.dart';

Future<LegalReceiptStore> openLegalAccountStore(String scope) =>
    SqliteLegalReceiptStore.openAccount(scope);
Future<void> closeLegalAccountStore(LegalReceiptStore store) =>
    (store as SqliteLegalReceiptStore).close();
