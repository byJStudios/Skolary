import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/updates/ota_manifest.dart';

import '../scripts/ota_release_draft.dart';
import '../scripts/ota_release_tool.dart' show readSmall;
import 'ota_manifest_test.dart' as fixture;

void main() {
  late Directory root;
  late KeyPair key;
  late OtaTrust trust;
  late File apk, exe;
  late List<ReleaseInput> inputs;
  setUpAll(() async {
    key = await Ed25519().newKeyPairFromSeed(List.generate(32, (i) => i));
    final public = await key.extractPublicKey() as SimplePublicKey;
    trust = OtaTrust(
      channel: OtaChannel.pilot,
      artifactOrigin: 'https://github.com',
      webOrigin: fixture.webOrigin,
      keys: {'fixture': public.bytes},
      githubReleases: true,
    );
  });
  setUp(() async {
    root = await Directory.systemTemp.createTemp('ota-offline-draft-');
    apk = await File('${root.path}/fixture.apk')
        .writeAsString('synthetic apk bytes');
    exe = await File('${root.path}/fixture.exe')
        .writeAsString('synthetic exe bytes');
    inputs = [
      ReleaseInput(OtaPlatform.android, OtaArchitecture.universal, apk),
      ReleaseInput(OtaPlatform.windows, OtaArchitecture.x64, exe),
    ];
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });
  Future<ReleaseDraft> prepare({
    int build = 60,
    int sequence = 1,
    String version = '0.9.0',
    List<ReleaseInput>? files,
    Map<String, String>? notes,
    OtaTrust? config,
  }) => ReleaseDraft.prepare(
    trust: config ?? trust,
    keyId: 'fixture',
    version: version,
    build: build,
    sequence: sequence,
    minimumClientBuild: 57,
    sourceCommit: 'a' * 40,
    publishedAt: fixture.now,
    notes: notes ?? {'de': 'Testveröffentlichung', 'en': 'Fixture release'},
    webStaticVersion: 'b' * 64,
    inputs: files ?? inputs,
  );
  Future<String> sign(ReleaseDraft draft, {String? previous}) async {
    final signature = await Ed25519().sign(draft.signingMessage, keyPair: key);
    return draft.finalize(
      signature.bytes,
      now: fixture.now,
      previousEnvelope: previous,
    );
  }

  test(
    'offline output matches actual client verifier and asset bytes',
    () async {
      final draft = await prepare();
      final raw = await sign(draft);
      final manifest = await OtaManifest.verify(raw, trust, fixture.now);
      expect(manifest.build, 60);
      expect(manifest.version, '0.9.0');
      expect(manifest.notes['de'], 'Testveröffentlichung');
      expect(manifest.artifacts.length, 2);
      for (final a in manifest.artifacts) {
        final name = Uri.parse(a.url).pathSegments.last;
        expect(name, contains(a.sha256));
        await verifyOtaArtifact(draft.files[name]!.openRead(), a);
      }
      expect(jsonEncode(jsonDecode(raw)), raw);
    },
  );
  test(
    'UTF-8 release notes survive file read, signing and client verification',
    () async {
      final notes = Map<String, String>.from(
        jsonDecode(
          await readSmall(
            File('test/fixtures/ota-release-notes.json'),
            128 * 1024,
          ),
        ) as Map,
      );
      expect(notes['de'], contains('Übergänge'));
      expect(notes['de'], contains('Geräte'));
      final draft = await prepare(notes: notes);
      final manifest = await OtaManifest.verify(
        await sign(draft),
        trust,
        fixture.now,
      );
      expect(manifest.notes, notes);
    },
  );
  test('input order and note order do not change signed payload', () async {
    final first = await prepare();
    final second = await prepare(
      files: inputs.reversed.toList(),
      notes: {'en': 'Fixture release', 'de': 'Testveröffentlichung'},
    );
    expect(second.payload, first.payload);
    expect(await sign(second), await sign(first));
  });
  test('wrong signer and altered artifact fail finalization', () async {
    final draft = await prepare();
    final other = await Ed25519().newKeyPairFromSeed(List.filled(32, 7));
    final bad = await Ed25519().sign(draft.signingMessage, keyPair: other);
    await expectLater(
      draft.finalize(bad.bytes, now: fixture.now),
      throwsFormatException,
    );
    await apk.writeAsString('changed artifact bytes');
    await expectLater(sign(draft), throwsFormatException);
  });
  test(
    'previous signed catalog requires strictly higher build and sequence',
    () async {
      final initial = await sign(await prepare());
      for (final (build, seq, version) in [
        (60, 2, '0.9.0'),
        (61, 1, '0.9.0'),
        (59, 2, '0.9.0'),
        (61, 2, '0.8.2'),
      ]) {
        await expectLater(
          sign(
            await prepare(build: build, sequence: seq, version: version),
            previous: initial,
          ),
          throwsFormatException,
        );
      }
      final next = await sign(
        await prepare(build: 61, sequence: 2),
        previous: initial,
      );
      expect((await OtaManifest.verify(next, trust, fixture.now)).build, 61);
    },
  );
  test('bad metadata and missing or duplicate target rejected', () async {
    await expectLater(prepare(version: '01.9.0'), throwsFormatException);
    await expectLater(
      prepare(notes: {'de': 'missing English'}),
      throwsFormatException,
    );
    await expectLater(prepare(files: [inputs.first]), throwsFormatException);
    await expectLater(
      prepare(files: [inputs.first, inputs.first, inputs.last]),
      throwsFormatException,
    );
    await expectLater(
      prepare(
        files: [
          inputs.first,
          ReleaseInput(OtaPlatform.android, OtaArchitecture.x64, apk),
        ],
      ),
      throwsFormatException,
    );
    await exe.delete();
    await expectLater(prepare(), throwsFormatException);
  });
  test(
    'finalization requires exact original input and refuses empty artifacts',
    () async {
      final draft = await prepare();
      await exe.delete();
      await expectLater(sign(draft), throwsFormatException);
      await exe.writeAsBytes([]);
      await expectLater(prepare(), throwsFormatException);
    },
  );

  test(
    'staged assets use exact immutable names and retain original bytes',
    () async {
      final draft = await prepare();
      final folder = Directory('${root.path}/staged');
      await draft.stageAssets(folder);
      final manifest = await OtaManifest.verify(
        await sign(draft),
        trust,
        fixture.now,
      );
      await draft.verifyStagedAssets(folder, manifest);
      expect(await folder.list().length, 2);
      for (final a in manifest.artifacts) {
        final name = Uri.parse(a.url).pathSegments.last;
        expect(
          await File('${folder.path}/$name').readAsBytes(),
          await draft.files[name]!.readAsBytes(),
        );
      }
      await expectLater(draft.stageAssets(folder), throwsFormatException);
    },
  );
  test(
    'manual download copies preserve signed OTA inventory and exact bytes',
    () async {
      final old = await sign(await prepare());
      final draft = await prepare(version: '1.0.0', build: 80, sequence: 2);
      final raw = await sign(draft, previous: old);
      final manifest = await OtaManifest.verify(raw, trust, fixture.now);
      final ota = Directory('${root.path}/ota');
      final manual = Directory('${root.path}/manual');
      await draft.stageAssets(ota);
      await draft.stageManualAssets(
        otaFolder: ota,
        manualFolder: manual,
        envelope: raw,
        now: fixture.now,
      );
      expect(await ota.list().length, 2);
      expect(await manual.list().length, 3);
      final sums = await File('${manual.path}/SHA256SUMS.txt').readAsLines();
      for (final a in manifest.artifacts) {
        final name = a.platform == OtaPlatform.android
            ? 'Skolary-v1.0.0-b80-Android-universal.apk'
            : 'Skolary-v1.0.0-b80-Windows-x64-Setup.exe';
        await verifyOtaArtifact(File('${manual.path}/$name').openRead(), a);
        expect(sums, contains('${a.sha256}  $name'));
      }
      await draft.verifyStagedAssets(ota, manifest);
      await expectLater(
        draft.stageManualAssets(
          otaFolder: ota,
          manualFolder: manual,
          envelope: raw,
          now: fixture.now,
        ),
        throwsFormatException,
      );
      final bad = Directory('${root.path}/bad');
      await expectLater(
        draft.stageManualAssets(
          otaFolder: ota,
          manualFolder: bad,
          envelope: old,
          now: fixture.now,
        ),
        throwsFormatException,
      );
      expect(await bad.exists(), isFalse);
      final name = Uri.parse(manifest.artifacts.first.url).pathSegments.last;
      await File('${ota.path}/$name').writeAsString('corrupted');
      await expectLater(
        draft.stageManualAssets(
          otaFolder: ota,
          manualFolder: bad,
          envelope: raw,
          now: fixture.now,
        ),
        throwsFormatException,
      );
      expect(await bad.exists(), isFalse);
    },
  );
  test(
    'private owner signed artifact cannot enter manual public lane',
    () async {
      final owner = OtaTrust(
        channel: OtaChannel.owner,
        artifactOrigin: fixture.origin,
        webOrigin: fixture.webOrigin,
        keys: trust.keys,
      );
      final draft = await prepare(
        config: owner,
        files: [ReleaseInput(OtaPlatform.android, OtaArchitecture.arm64, apk)],
      );
      final raw = await sign(draft);
      final ota = Directory('${root.path}/private');
      final manual = Directory('${root.path}/public');
      await draft.stageAssets(ota);
      await expectLater(
        draft.stageManualAssets(
          otaFolder: ota,
          manualFolder: manual,
          envelope: raw,
          now: fixture.now,
        ),
        throwsFormatException,
      );
      expect(await manual.exists(), isFalse);
    },
  );

  test('modified and unexpected staged files are rejected', () async {
    final draft = await prepare();
    final folder = Directory('${root.path}/staged');
    await draft.stageAssets(folder);
    final manifest = await OtaManifest.verify(
      await sign(draft),
      trust,
      fixture.now,
    );
    final extra = await File('${folder.path}/extra.txt')
        .writeAsString('not an asset');
    await expectLater(
      draft.verifyStagedAssets(folder, manifest),
      throwsFormatException,
    );
    await extra.delete();
    final a = manifest.artifacts.first;
    final file = File('${folder.path}/${Uri.parse(a.url).pathSegments.last}');
    await file.writeAsBytes(List.filled(a.bytes, 0));
    await expectLater(
      draft.verifyStagedAssets(folder, manifest),
      throwsFormatException,
    );
  });
  test(
    'release authoring rejects mojibake before signing but keeps valid Unicode',
    () async {
      for (final broken in [
        'Best\u00c3\u00a4tigung',
        '\u00c3\u201enderungen',
        'gegen\u00c3\u00bcber',
        'Text \uFFFD',
        'Text \u009d',
        'dash \u00e2\u20ac\u201c',
      ]) {
        await expectLater(
          prepare(notes: {'de': broken, 'en': 'Fixture'}),
          throwsFormatException,
        );
      }
      const expected = <String, String>{
        'de': 'Best\u00e4tigung: \u00c4nderungen gegen\u00fcber, gr\u00f6\u00dfer, \u00df',
        'en': 'Unicode \u2013 correct',
        'lb': 'Iwwerpr\u00e9iwung',
        'ru': '\u041e\u0431\u043d\u043e\u0432\u043b\u0435\u043d\u0438\u0435',
        'pl': '\u017b\u00f3\u0142\u0107',
        'tr': '\u0130yile\u015ftirme',
        'uk': '\u041e\u043d\u043e\u0432\u043b\u0435\u043d\u043d\u044f',
      };
      final draft = await prepare(notes: expected);
      final raw = await sign(draft);
      expect(
        (await OtaManifest.verify(raw, trust, fixture.now)).notes,
        expected,
      );
      // Previously issued signed manifests are not modified or invalidated.
    },
  );
}
