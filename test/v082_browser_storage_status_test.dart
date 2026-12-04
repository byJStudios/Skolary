import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/platform/browser_storage_status.dart';

void main() {
  test('unknown persistence is distinct from denied or granted', () {
    final status = BrowserStorageStatus.parse(
      '{"persisted":null,"canRequest":false,"online":false,"usage":null,"quota":null}',
    );
    expect(status.persisted, isNull);
    expect(status.canRequest, isFalse);
    expect(status.online, isFalse);
    expect(status.usageBytes, isNull);
  });
  test('request outcome is distinct from confirmed persistent storage', () {
    final status = BrowserStorageStatus.parse(
      '{"persisted":false,"canRequest":true,"online":true,"usage":500,"quota":1000,"outcome":"granted"}',
    );
    expect(status.persisted, isFalse);
    expect(status.outcome, BrowserStorageOutcome.granted);
    expect(status.usageBytes, 500);
    expect(status.quotaBytes, 1000);
  });
  test('malformed storage status cannot report persistent success', () {
    expect(
      () => BrowserStorageStatus.parse(
        '{"persisted":"true","canRequest":true,"online":true}',
      ),
      throwsFormatException,
    );
    expect(
      () => BrowserStorageStatus.parse(
        '{"persisted":true,"canRequest":true,"online":true,"usage":-1}',
      ),
      throwsFormatException,
    );
  });
  test('native adapter is explicitly unsupported', () async {
    await expectLater(BrowserStorageStatus.inspect(), throwsUnsupportedError);
    await expectLater(
      BrowserStorageStatus.requestPersistence(),
      throwsUnsupportedError,
    );
  });
}
