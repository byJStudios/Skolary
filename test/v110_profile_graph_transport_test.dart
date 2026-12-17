import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/user_profile.dart';
import 'package:schul_manager_2/data/sync/profile_sync_service.dart';
import 'package:schul_manager_2/data/sync/revision_probe_transport.dart';
import 'package:schul_manager_2/domain/sync/profile_document.dart';

import 'signature_v3_graph_transport_test.dart' show GraphFixture, identity;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  ProfileDocument doc(String name) => ProfileDocument(
    account: ProfileDocument.accountFor(identity),
    profile: LocalUserProfile(displayName: name),
  );
  ProfileGraphTransport transport(GraphFixture f, {bool verified = true}) =>
      ProfileGraphTransport(
        identity: identity,
        client: f.client,
        tokenProvider: () async => 'synthetic-only',
        active: () => f.active,
        conditionalWritesVerified: verified,
      );
  test(
    'separate exact AppFolder file, conditional create and replace',
    () async {
      final f = GraphFixture(name: ProfileDocument.filename);
      final t = transport(f);
      expect(await t.read(), isNull);
      final one = await t.commit(null, doc('one').encode());
      final two = await t.commit(one, doc('two').encode());
      expect(two.version, isNot(one.version));
      expect((await t.read())!.raw, doc('two').encode());
      await expectLater(
        t.commit(one, doc('stale').encode()),
        throwsA(isA<ProfileConflict>()),
      );
      expect(f.writes, 2);
      t.close();
      await expectLater(t.read(), throwsStateError);
    },
  );
  test('provider race rejects conditional replacement', () async {
    final f = GraphFixture(name: ProfileDocument.filename);
    final t = transport(f);
    final one = await t.commit(null, doc('one').encode());
    f.competing = () {
      f.competing = null;
      f.raw = doc('other').encode();
      f.version++;
    };
    await expectLater(
      t.commit(one, doc('two').encode()),
      throwsA(isA<ProfileConflict>()),
    );
    expect(f.writes, 1);
    expect((await t.read())!.raw, doc('other').encode());
  });
  test('unverified CAS and foreign identity never write', () async {
    final f = GraphFixture(name: ProfileDocument.filename);
    await expectLater(
      transport(f, verified: false).commit(null, doc('one').encode()),
      throwsStateError,
    );
    expect(f.requests, 0);
    f.user = 'wrong';
    await expectLater(
      transport(f).commit(null, doc('one').encode()),
      throwsStateError,
    );
    expect(f.writes, 0);
  });
  test('profile diagnostic uses isolated namespace and verifies provider CAS and cleanup', () async {
    const nonce = '1234567890abcdef1234567890abcdef';
    final f = GraphFixture(name: 'skolary-profile-probe-$nonce.json');
    final p = ProfileGraphCapabilityProbe(
      identity: identity,
      client: f.client,
      tokenProvider: () async => 'synthetic-only',
      active: () => f.active,
    );
    final photo = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 256, height: 256)),
    );
    final result = await p.run(nonce: nonce, syntheticPhoto: photo);
    expect(result, (staleRejected: true, raceRejected: true, cleaned: true));
    expect(f.raw, isNull);
    expect(f.deletes, 1);
  });
  test('profile diagnostic detects ignored If-Match', () async {
    const nonce = '1234567890abcdef1234567890abcdef';
    final f = GraphFixture(name: 'skolary-profile-probe-$nonce.json')
      ..ignoreEtag = true;
    final p = ProfileGraphCapabilityProbe(
      identity: identity,
      client: f.client,
      tokenProvider: () async => 'synthetic-only',
      active: () => f.active,
    );
    final photo = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 256, height: 256)),
    );
    final result = await p.run(nonce: nonce, syntheticPhoto: photo);
    expect(result.staleRejected, isFalse);
    expect(result.raceRejected, isFalse);
    expect(result.cleaned, isTrue);
    expect(f.raw, isNull);
  });
}
