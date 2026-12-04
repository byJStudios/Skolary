import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/data/sync/revision_session_lease.dart';

void main() {
  test(
    'renewal is single flight, cached and verified on change only',
    () async {
      var now = DateTime.utc(2026), calls = 0, verifies = 0;
      var current = 'fixture-token-a';
      final lease = RevisionCredentialLease(
        acquire: () async {
          calls++;
          return current;
        },
        verify: (token) async {
          verifies++;
          expect(token, current);
        },
        active: () => true,
        clock: () => now,
      );
      expect(
        await Future.wait([lease.get(), lease.get(), lease.get()]),
        List.filled(3, current),
      );
      expect(calls, 1);
      expect(verifies, 1);
      expect(await lease.get(), current);
      expect(calls, 1);
      now = now.add(const Duration(seconds: 31));
      expect(await lease.get(), current);
      expect(calls, 2);
      expect(verifies, 1);
      current = 'fixture-token-b';
      now = now.add(const Duration(seconds: 31));
      expect(await lease.get(), current);
      expect(verifies, 2);
    },
  );
  test(
    'revocation during refresh suppresses credentials and waits for provider',
    () async {
      final completion = Completer<String>();
      final lease = RevisionCredentialLease(
        acquire: () => completion.future,
        verify: (_) async => fail('Revoked credential cannot be verified'),
        active: () => true,
      );
      final first = lease.get();
      final second = lease.get();
      final rejected = Future.wait([
        expectLater(first, throwsStateError),
        expectLater(second, throwsStateError),
      ]);
      lease.revoke();
      var drained = false;
      final waiting = lease.drain().then((_) => drained = true);
      await Future<void>.delayed(Duration.zero);
      expect(drained, isFalse);
      completion.complete('late-fixture');
      await rejected;
      await waiting;
      expect(drained, isTrue);
      await expectLater(lease.get(), throwsStateError);
    },
  );
  test('failed scope verification never caches a new credential', () async {
    var calls = 0;
    final lease = RevisionCredentialLease(
      acquire: () async {
        calls++;
        return 'foreign';
      },
      verify: (_) async => throw StateError('wrong account'),
      active: () => true,
    );
    await expectLater(lease.get(), throwsStateError);
    await expectLater(lease.get(), throwsStateError);
    expect(calls, 2);
  });
  test(
    'operation drain rejects new work and waits for all admitted work',
    () async {
      final lease = RevisionOperationLease();
      final a = Completer<int>(), b = Completer<int>();
      final first = lease.run(() => a.future, -1);
      final second = lease.run(() => b.future, -1);
      var drained = false;
      final close = lease.drain().then((_) => drained = true);
      expect(await lease.run(() => Future.value(3), -1), -1);
      a.complete(1);
      expect(await first, 1);
      expect(drained, isFalse);
      b.complete(2);
      expect(await second, 2);
      await close;
      expect(drained, isTrue);
    },
  );
}
