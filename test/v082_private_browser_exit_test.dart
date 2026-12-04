import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/platform/private_browser_exit.dart';

void main() {
  test('browser exit clears the identity before restarting', () async {
    final events = <String>[];
    await finishPrivateBrowserExit(
      clearSession: () async {
        events.add('clear');
      },
      restartDocument: () {
        events.add('restart');
      },
    );
    expect(events, ['clear', 'restart']);
  });

  test('persistent exit guard is established before cache clear', () async {
    final events = <String>[];
    await finishPrivateBrowserExit(
      preventRestore: () async {
        events.add('guard');
      },
      clearSession: () async {
        events.add('clear');
        throw StateError('synthetic');
      },
      restartDocument: () {
        events.add('restart');
      },
    );
    expect(events, ['guard', 'clear', 'restart']);
  });

  test(
    'unconfirmed persistent exit guard blocks automatic document restart',
    () async {
      var restarted = false, cleared = false;
      await expectLater(
        finishPrivateBrowserExit(
          preventRestore: () async {
            throw StateError('synthetic');
          },
          clearSession: () async {
            cleared = true;
          },
          restartDocument: () {
            restarted = true;
          },
        ),
        throwsStateError,
      );
      expect(restarted, isFalse);
      expect(cleared, isFalse);
    },
  );

  test('failed cache clear cannot prevent document restart', () async {
    var restarted = false;
    await finishPrivateBrowserExit(
      clearSession: () async {
        throw StateError('synthetic failure');
      },
      restartDocument: () {
        restarted = true;
      },
    );
    expect(restarted, isTrue);
  });

  test('stalled cache clear cannot prevent document restart', () async {
    final pending = Completer<void>();
    var restarted = false;
    await finishPrivateBrowserExit(
      clearSession: () => pending.future,
      restartDocument: () {
        restarted = true;
      },
      cleanupTimeout: const Duration(milliseconds: 5),
    );
    expect(restarted, isTrue);
    pending.complete();
  });
}
