import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/features/excuses/signature_v3_sync.dart';
import 'package:schul_manager_2/features/excuses/signature_vault_codec.dart';

import 'v082_signature_vault_codec_test.dart' show fixturePng;

const account = 'fixture-tenant_fixture-user';

class MemoryStore implements SignatureV3Store {
  MemoryStore(this.account)
    : value = SignatureV3Record(
        SignatureVaultSnapshot.fromBytes(account, {}),
        null,
      );
  @override
  final String account;
  SignatureV3Record value;
  void edit(Map<String, Uint8List> entries) {
    value = SignatureV3Record(
      SignatureVaultSnapshot.fromBytes(account, entries),
      value.baseline,
      pending: value.pending,
    );
  }

  @override
  Future<SignatureV3Record> read() async => value;
  @override
  Future<void> validate(SignatureVaultSnapshot snapshot) async {}
  @override
  Future<void> accept(
    SignatureV3Record expected,
    SignatureV3Record next, {
    required bool Function() active,
  }) async {
    if (!active() || !value.matches(expected)) throw StateError('Changed');
    value = next;
  }
}

class MemoryCloud implements SignatureV3Transport {
  SignatureV3Remote? value;
  int commits = 0;
  bool lostReply = false;
  void Function()? afterCommit;
  @override
  Future<SignatureV3Remote?> read() async => value;
  @override
  Future<SignatureV3Remote> commit(
    SignatureV3Remote? expected,
    String raw,
  ) async {
    if (expected == null ? value != null : !expected.matches(value)) {
      throw StateError('Concurrent update');
    }
    final result = SignatureV3Remote(version: (++commits).toString(), raw: raw);
    value = result;
    afterCommit?.call();
    if (lostReply) {
      lostReply = false;
      throw StateError('Lost response');
    }
    return result;
  }

  @override
  void close() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Uint8List a, b, c;
  late MemoryStore left, right;
  late MemoryCloud cloud;
  late SignatureV3Sync sl, sr;
  setUpAll(() async {
    a = await fixturePng(40);
    b = await fixturePng(80);
    c = await fixturePng(120);
  });
  setUp(() {
    left = MemoryStore(account);
    right = MemoryStore(account);
    cloud = MemoryCloud();
    sl = SignatureV3Sync(store: left, transport: cloud, active: () => true);
    sr = SignatureV3Sync(store: right, transport: cloud, active: () => true);
  });

  test('empty first login creates no unnecessary cloud file', () async {
    await sl.synchronize();
    expect(cloud.value, isNull);
    expect(left.value.baseline, isNull);
  });
  test('two devices sync without a password, including deletions', () async {
    left.edit({'Unterschrift 1': a});
    await sl.synchronize();
    expect((await sr.synchronize()).localChanged, isTrue);
    expect(right.value.snapshot.bytes('Unterschrift 1'), a);
    left.edit({});
    await sl.synchronize();
    await sr.synchronize();
    expect(right.value.snapshot.count, 0);
    expect(cloud.commits, 2);
  });
  test('disjoint edits merge automatically', () async {
    left.edit({'A': a, 'B': b});
    await sl.synchronize();
    await sr.synchronize();
    left.edit({'A': a, 'B': b, 'C': c});
    right.edit({'B': b});
    await sl.synchronize();
    await sr.synchronize();
    await sl.synchronize();
    expect(left.value.snapshot.entries.keys, ['B', 'C']);
    expect(right.value.snapshot.fingerprint, left.value.snapshot.fingerprint);
  });
  test('same-slot edit versus deletion needs review; stale review cannot overwrite', () async {
    left.edit({'A': a});
    await sl.synchronize();
    await sr.synchronize();
    left.edit({'A': b});
    right.edit({});
    await sl.synchronize();
    final review = (await sr.synchronize()).review!;
    expect(review.merge.conflicts, ['A']);
    expect(right.value.snapshot.count, 0);
    left.edit({'A': c});
    await sl.synchronize();
    await expectLater(sr.resolve(review, useCloud: false), throwsStateError);
    await sr.resolve((await sr.synchronize()).review!, useCloud: true);
    expect(right.value.snapshot.bytes('A'), c);
  });
  test('no silent loss when merged slots exceed fifteen', () async {
    left.edit({for (var i = 1; i <= 8; i++) 'L$i': a});
    right.edit({for (var i = 1; i <= 8; i++) 'R$i': b});
    await sl.synchronize();
    final result = await sr.synchronize();
    expect(result.review!.merge.capacityConflict, isTrue);
    expect(right.value.snapshot.count, 8);
    expect(cloud.commits, 1);
  });
  test('lost upload response reconciled without duplicate write', () async {
    left.edit({'A': a});
    cloud.lostReply = true;
    await expectLater(sl.synchronize(), throwsStateError);
    expect(left.value.baseline, isNull);
    await sl.synchronize();
    expect(cloud.commits, 1);
    expect(left.value.baseline!.entries.keys, ['A']);
  });
  test('local edit during upload is not overwritten', () async {
    left.edit({'A': a});
    cloud.afterCommit = () {
      cloud.afterCommit = null;
      left.edit({'A': a, 'B': b});
    };
    await sl.synchronize();
    expect(left.value.snapshot.count, 2);
    await sl.synchronize();
    await sr.synchronize();
    expect(right.value.snapshot.count, 2);
  });
  test('missing remote after prior sync is not silently recreated', () async {
    left.edit({'A': a});
    await sl.synchronize();
    cloud.value = null;
    await expectLater(sl.synchronize(), throwsStateError);
    expect(left.value.snapshot.count, 1);
    expect(cloud.commits, 1);
  });
  test('foreign account and legacy envelopes rejected', () async {
    final other = SignatureV3Document(
      SignatureVaultSnapshot.fromBytes('other', {'A': a}),
    ).encode();
    cloud.value = SignatureV3Remote(version: 'foreign', raw: other);
    await expectLater(sl.synchronize(), throwsFormatException);
    expect(left.value.snapshot.count, 0);
    expect(
      () => SignatureV3Document.decode('{"version":2,"entries":{}}', account),
      throwsFormatException,
    );
  });
  test('closed session cannot install cloud data', () async {
    right.edit({'A': a});
    await sr.synchronize();
    sl.close();
    await expectLater(sl.synchronize(), throwsStateError);
    expect(left.value.snapshot.count, 0);
  });

  test(
    'deletion during acknowledged first upload never resurrects the signature',
    () async {
      left.edit({'A': a});
      cloud.afterCommit = () {
        cloud.afterCommit = null;
        left.edit({});
      };
      await sl.synchronize();
      expect(left.value.snapshot.count, 0);
      expect(left.value.baseline!.entries.keys, ['A']);
      expect(left.value.pending, isNull);
      await sl.synchronize();
      await sr.synchronize();
      expect(right.value.snapshot.count, 0);
      expect(cloud.commits, 2);
    },
  );

  test(
    'lost response plus deletion survives a restarted sync engine',
    () async {
      left.edit({'A': a});
      cloud.lostReply = true;
      cloud.afterCommit = () {
        cloud.afterCommit = null;
        left.edit({});
      };
      await expectLater(sl.synchronize(), throwsStateError);
      expect(left.value.pending, isNotNull);
      sl = SignatureV3Sync(store: left, transport: cloud, active: () => true);
      await sl.synchronize();
      expect(left.value.snapshot.count, 0);
      expect(left.value.pending, isNull);
      await sl.synchronize();
      await sr.synchronize();
      expect(right.value.snapshot.count, 0);
    },
  );

  test(
    'uncertain commit with later remote change requires explicit review',
    () async {
      left.edit({'A': a});
      cloud.lostReply = true;
      await expectLater(sl.synchronize(), throwsStateError);
      await sr.synchronize();
      right.edit({'A': b});
      await sr.synchronize();
      final result = await sl.synchronize();
      expect(result.review!.uncertainPublication, isTrue);
      expect(left.value.snapshot.bytes('A'), a);
      expect(left.value.pending, isNotNull);
      await sl.resolve(result.review!, useCloud: true);
      expect(left.value.snapshot.bytes('A'), b);
      expect(left.value.pending, isNull);
    },
  );

  test(
    'conflict resolution keeps unrelated changes from both devices',
    () async {
      left.edit({'A': a});
      await sl.synchronize();
      await sr.synchronize();
      left.edit({'A': b, 'L': a});
      right.edit({'A': c, 'R': b});
      await sl.synchronize();
      final review = (await sr.synchronize()).review!;
      expect(review.merge.conflicts, ['A']);
      expect(review.fullSetChoice, isFalse);
      expect(review.resolution(useCloud: false)!.entries.keys, ['A', 'L', 'R']);
      expect(review.resolution(useCloud: true)!.entries.keys, ['A', 'L', 'R']);
      expect(review.resolution(useCloud: false)!.bytes('A'), c);
      expect(review.resolution(useCloud: true)!.bytes('A'), b);
      await sr.resolve(review, useCloud: true);
      await sl.synchronize();
      expect(left.value.snapshot.entries.keys, ['A', 'L', 'R']);
      expect(left.value.snapshot.bytes('A'), b);
      expect(left.value.snapshot.fingerprint, right.value.snapshot.fingerprint);
    },
  );

  test('conflicting deletion can keep other new slots', () async {
    left.edit({'A': a});
    await sl.synchronize();
    await sr.synchronize();
    left.edit({'A': b, 'L': a});
    right.edit({'R': c});
    await sl.synchronize();
    final review = (await sr.synchronize()).review!;
    expect(review.resolution(useCloud: false)!.entries.keys, ['L', 'R']);
    await sr.resolve(review, useCloud: false);
    await sl.synchronize();
    expect(left.value.snapshot.entries.keys, ['L', 'R']);
  });

  test(
    'over-capacity conflict preference cannot silently drop unrelated slots',
    () async {
      left.edit({'A': a});
      await sl.synchronize();
      await sr.synchronize();
      left.edit({'A': b, for (var i = 1; i <= 8; i++) 'L$i': a});
      right.edit({'A': c, for (var i = 1; i <= 7; i++) 'R$i': b});
      await sl.synchronize();
      final review = (await sr.synchronize()).review!;
      expect(review.fullSetChoice, isFalse);
      expect(review.resolution(useCloud: false), isNull);
      expect(review.resolution(useCloud: true), isNull);
      await expectLater(sr.resolve(review, useCloud: true), throwsStateError);
      expect(right.value.snapshot.count, 8);
    },
  );
}
