import '../../core/legal_acceptance.dart';
import 'legal_account_store_native.dart'
    if (dart.library.js_interop) 'legal_account_store_web.dart'
    as platform;

Future<LegalReceiptStore> openLegalAccountStore(String scope) =>
    platform.openLegalAccountStore(scope);
Future<void> closeLegalAccountStore(LegalReceiptStore store) =>
    platform.closeLegalAccountStore(store);
