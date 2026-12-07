import 'package:schul_manager_2/domain/sync/manual_sync_review.dart';
import 'package:schul_manager_2/data/sync/private_web_sync_baseline.dart';

import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/data/sync/graph_client.dart';
import 'package:schul_manager_2/data/sync/private_web_sync_inspector.dart';
import 'package:schul_manager_2/data/sync/private_web_write_recovery.dart';
import 'package:schul_manager_2/data/sync/pending_write.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';
import 'package:schul_manager_2/domain/backup/school_backup_codec.dart';
import 'package:schul_manager_2/features/settings/private_web_sync_inspection_panel.dart';

const account = MicrosoftUser(
  tenantId: 'tenant-fixture',
  id: 'object-fixture',
  email: 'fixture@example.invalid',
  displayName: 'Fixture',
);
JStudiosV080Snapshot snapshot([String? name]) => JStudiosV080Snapshot(
  tables: {
    for (final table in JStudiosSchoolRepository.syncTables)
      table: table == 'subjects' && name != null
          ? [
              {'id': 1, 'name': name},
            ]
          : [],
  },
);
String document(
  JStudiosV080Snapshot value, {
  String userId = 'object-fixture',
}) => JStudiosV080CloudDocument(
  tenantId: account.tenantId,
  userId: userId,
  snapshot: value,
  writer: 'synthetic',
  writtenAt: DateTime.utc(2026, 1, 1),
).toJson();

http.Client fixture(String? body, {void Function(http.Request)? onRequest}) =>
    MockClient((req) async {
      onRequest?.call(req);
      expect(req.method, 'GET');
      expect(req.followRedirects, isFalse);
      if (req.url.host == 'graph.microsoft.com') {
        expect(req.headers['authorization'], 'Bearer fixture');
        if (req.url.path.endsWith('/approot')) {
          return http.Response('{"id":"root"}', 200);
        }
        expect(req.url.path, contains(JStudiosV080GraphAppRoot.fileName));
        if (body == null) return http.Response('', 404);
        if (req.headers['if-none-match'] == '"v1"') {
          return http.Response('', 304);
        }
        return http.Response(
          jsonEncode({
            'id': 'file',
            'eTag': '"v1"',
            'size': utf8.encode(body).length,
            '@microsoft.graph.downloadUrl':
                'https://fixture.files.1drv.com/signed',
          }),
          200,
        );
      }
      expect(req.url.host, 'fixture.files.1drv.com');
      expect(req.headers.containsKey('authorization'), isFalse);
      return http.Response(body!, 200);
    });

void main() {
  ({String intent, String local, String cloud}) pendingFixture() {
    final local = snapshot('Synthetic recovery local');
    final cloud = document(snapshot('Synthetic recovery cloud'));
    final scope = RegExp(r'^school_([a-f0-9]{64})\.sqlite$')
        .firstMatch(
          JStudiosSchoolRepository.scopedFileName(account.tenantId, account.id),
        )!
        .group(1)!;
    return (
      intent: PendingWriteIntent(
        scope: scope,
        proposed: document(local),
        previousId: 'file',
        previousEtag: '"v1"',
        previousDigest: PendingWriteIntent.digest(cloud),
      ).toJson(),
      local: jsonEncode({
        'fingerprint': local.fingerprint,
        'tables': local.canonicalTables,
      }),
      cloud: cloud,
    );
  }

  test('pending recovery exports exact account-bound encrypted snapshot without writes', () async {
    final saved = pendingFixture();
    final client = fixture(saved.cloud);
    final inspector = PrivateWebSyncInspector(client: client);
    var active = true;
    ({String intent, String local, String cloud})? current = saved;
    var validations = 0;
    try {
      final result = await inspector.inspect(
        user: account,
        token: 'fixture',
        readLocal: () async => snapshot('Newer local data'),
        sessionActive: () => active,
        readBaseline: () async =>
            const PrivateWebBaselineState(raw: null, pending: true),
        readPendingRecovery: () async => current,
        validateRecovery: (value) async {
          validations++;
          expect(
            value.fingerprint,
            snapshot('Synthetic recovery local').fingerprint,
          );
        },
      );
      final decorated = result
          .withCloudBackupExporter((_, _) async => throw StateError('unused'))
          .withInitialBaselineConfirmer(
            (_) async => throw StateError('unused'),
          );
      expect(decorated.canConfirmInitialBaseline, isFalse);
      final recovery = decorated.writeRecovery!;
      expect(recovery.observation, PendingWriteObservation.unchanged);
      expect(recovery.hasPreviousCloud, isTrue);
      const password = 'Synthetic recovery phrase';
      final bytes = await recovery.export(
        PrivateWebRecoverySnapshot.localBefore,
        password,
      );
      expect(validations, 1);
      expect(utf8.decode(bytes), isNot(contains('Synthetic recovery local')));
      final decoded = await SchoolBackupCodec().decode(
        bytes: bytes,
        accountScope: JStudiosSchoolRepository.scopedFileName(
          account.tenantId,
          account.id,
        ),
        password: password,
        expectedTables: JStudiosSchoolRepository.syncTables.toSet(),
      );
      expect(
        decoded.snapshot.fingerprint,
        snapshot('Synthetic recovery local').fingerprint,
      );
      current = null;
      await expectLater(
        recovery.export(PrivateWebRecoverySnapshot.proposed, password),
        throwsStateError,
      );
      current = saved;
      active = false;
      await expectLater(
        recovery.export(PrivateWebRecoverySnapshot.proposed, password),
        throwsStateError,
      );
      expect(validations, 1);
    } finally {
      inspector.dispose();
      client.close();
    }
  });

  test('damaged or stale recovery is never presented as exportable', () async {
    final saved = pendingFixture();
    final client = fixture(saved.cloud);
    final inspector = PrivateWebSyncInspector(client: client);
    try {
      final result = await inspector.inspect(
        user: account,
        token: 'fixture',
        readLocal: () async => snapshot(),
        sessionActive: () => true,
        readBaseline: () async =>
            const PrivateWebBaselineState(raw: null, pending: true),
        readPendingRecovery: () async =>
            (intent: saved.intent, local: '{}', cloud: saved.cloud),
        validateRecovery: (_) async =>
            throw StateError('unexpected validation'),
      );
      expect(result.manualReview?.action, ManualSyncAction.pendingWrite);
      expect(result.writeRecovery, isNull);
      expect(result.canConfirmInitialBaseline, isFalse);
    } finally {
      inspector.dispose();
      client.close();
    }
  });

  testWidgets(
    'pending recovery exposes snapshots only after explicit inspection',
    (tester) async {
      final saved = pendingFixture();
      final client = fixture(saved.cloud);
      final inspector = PrivateWebSyncInspector(client: client);
      try {
        final reviewed = await tester.runAsync(
          () => inspector.inspect(
            user: account,
            token: 'fixture',
            readLocal: () async => snapshot(),
            sessionActive: () => true,
            readBaseline: () async =>
                const PrivateWebBaselineState(raw: null, pending: true),
            readPendingRecovery: () async => saved,
            validateRecovery: (_) async {},
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: PrivateWebSyncInspectionPanel(
                  language: 'en',
                  inspect: () async => reviewed!,
                ),
              ),
            ),
          ),
        );
        const localKey = ValueKey('private-web-recovery-localBefore');
        expect(find.byKey(localKey), findsNothing);
        await tester.tap(find.byType(OutlinedButton).first);
        await tester.pumpAndSettle();
        expect(find.byKey(localKey), findsOneWidget);
        expect(
          find.byKey(const ValueKey('private-web-recovery-cloudBefore')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('private-web-recovery-proposed')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('private-web-write-recovery-download')),
          findsNothing,
        );
        expect(find.text('Synthetic recovery local'), findsNothing);
        await tester.ensureVisible(find.byKey(localKey));
        await tester.tap(find.byKey(localKey));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('private-web-write-recovery-download')),
          findsNothing,
        );
      } finally {
        inspector.dispose();
        client.close();
      }
    },
  );

  for (final state in PrivateWebSyncComparison.values) {
    test('read-only comparison returns aggregate result: $state', () async {
      final local = snapshot('Synthetic local');
      final remote = switch (state) {
        PrivateWebSyncComparison.absent => null,
        PrivateWebSyncComparison.identical => document(local),
        PrivateWebSyncComparison.different => document(
          snapshot('Synthetic cloud'),
        ),
      };
      final requests = <http.Request>[];
      final client = fixture(remote, onRequest: requests.add);
      final inspector = PrivateWebSyncInspector(client: client);
      var localReads = 0;
      try {
        final value = await inspector.inspect(
          user: account,
          token: 'fixture',
          readLocal: () async {
            localReads++;
            return local;
          },
          sessionActive: () => true,
        );
        expect(value.comparison, state);
        expect(value.localRows, 1);
        expect(value.cloudRows, remote == null ? null : 1);
        expect(
          value.cloudWrittenAt,
          remote == null ? null : DateTime.utc(2026, 1, 1),
        );
        expect(localReads, 2);
        expect(requests.every((req) => req.method == 'GET'), isTrue);
      } finally {
        inspector.dispose();
        client.close();
      }
    });
  }
  test('foreign account document is never accepted', () async {
    final local = snapshot();
    final client = fixture(document(local, userId: 'foreign'));
    final inspector = PrivateWebSyncInspector(client: client);
    try {
      await expectLater(
        inspector.inspect(
          user: account,
          token: 'fixture',
          readLocal: () async => local,
          sessionActive: () => true,
        ),
        throwsFormatException,
      );
    } finally {
      inspector.dispose();
      client.close();
    }
  });
  test('local change during inspection invalidates result', () async {
    final client = fixture(document(snapshot()));
    final inspector = PrivateWebSyncInspector(client: client);
    var reads = 0;
    try {
      await expectLater(
        inspector.inspect(
          user: account,
          token: 'fixture',
          readLocal: () async => snapshot(reads++ == 0 ? 'Before' : 'After'),
          sessionActive: () => true,
        ),
        throwsStateError,
      );
    } finally {
      inspector.dispose();
      client.close();
    }
  });
  test('closed workspace aborts before any HTTP request', () async {
    final client = MockClient((_) async => throw StateError('Unexpected HTTP'));
    final inspector = PrivateWebSyncInspector(client: client);
    try {
      await expectLater(
        inspector.inspect(
          user: account,
          token: 'fixture',
          readLocal: () async => throw StateError('Unexpected local read'),
          sessionActive: () => false,
        ),
        throwsStateError,
      );
    } finally {
      inspector.dispose();
      client.close();
    }
  });
  test('logout during cloud request discards result', () async {
    var active = true;
    final client = fixture(
      document(snapshot()),
      onRequest: (_) {
        active = false;
      },
    );
    final inspector = PrivateWebSyncInspector(client: client);
    try {
      await expectLater(
        inspector.inspect(
          user: account,
          token: 'fixture',
          readLocal: () async => snapshot(),
          sessionActive: () => active,
        ),
        throwsStateError,
      );
    } finally {
      inspector.dispose();
      client.close();
    }
  });
  test('read-only Graph client refuses upload before network', () async {
    final client = MockClient((_) async => throw StateError('Unexpected HTTP'));
    final graph = JStudiosV080GraphAppRoot(
      client: client,
      browserSignedUrlsOnly: true,
      readOnly: true,
    );
    try {
      await expectLater(
        graph.upload(
          token: 'fixture',
          rootId: 'root',
          previous: null,
          json: '{}',
        ),
        throwsA(isA<JStudiosV080GraphException>()),
      );
    } finally {
      graph.dispose();
      client.close();
    }
  });
  testWidgets('panel only invokes inspection on explicit click', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PrivateWebSyncInspectionPanel(
              language: 'en',
              inspect: () async {
                calls++;
                return PrivateWebSyncInspection(
                  comparison: PrivateWebSyncComparison.different,
                  localRows: 6,
                  cloudRows: 11,
                  cloudWrittenAt: DateTime.utc(2026, 1, 1),
                  checkedAt: DateTime.utc(2026, 1, 2),
                );
              },
            ),
          ),
        ),
      ),
    );
    expect(calls, 0);
    await tester.tap(find.text('Compare records without changes'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('Records differ. Nothing imported.'), findsOneWidget);
    expect(find.text('Local: 6 rows'), findsOneWidget);
    expect(find.text('OneDrive: 11 rows'), findsOneWidget);
  });
  testWidgets('panel does not expose raw error contents', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PrivateWebSyncInspectionPanel(
              language: 'en',
              inspect: () async => throw StateError('synthetic token or path'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Compare records without changes'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Comparison not confirmed'), findsOneWidget);
    expect(find.textContaining('synthetic token or path'), findsNothing);
  });
  test('cloud backup encrypts only the exact reviewed snapshot in the existing format', () async {
    final remote = snapshot('Synthetic cloud backup');
    final client = fixture(document(remote));
    final inspector = PrivateWebSyncInspector(client: client);
    var validations = 0;
    try {
      final inspection = await inspector.inspect(
        user: account,
        token: 'fixture',
        readLocal: () async => snapshot('Local only'),
        sessionActive: () => true,
      );
      expect(inspection.canExportCloudBackup, isFalse);
      final result = inspection.withCloudBackupExporter(
        (ticket, password) => inspector.exportEncryptedCloudBackup(
          user: account,
          token: 'fixture',
          ticket: ticket,
          password: password,
          sessionActive: () => true,
          validateSnapshot: (value) async {
            validations++;
            expect(value.fingerprint, remote.fingerprint);
          },
        ),
      );
      expect(result.canExportCloudBackup, isTrue);
      const password = 'Synthetic cloud test phrase';
      final bytes = await result.createEncryptedCloudBackup(password);
      expect(validations, 1);
      expect(utf8.decode(bytes), isNot(contains('Synthetic cloud backup')));
      final decoded = await SchoolBackupCodec().decode(
        bytes: bytes,
        accountScope: JStudiosSchoolRepository.scopedFileName(
          account.tenantId,
          account.id,
        ),
        password: password,
        expectedTables: JStudiosSchoolRepository.syncTables.toSet(),
      );
      expect(decoded.snapshot.fingerprint, remote.fingerprint);
      expect(decoded.writtenAt, DateTime.utc(2026, 1, 1));
    } finally {
      inspector.dispose();
      client.close();
    }
  });

  for (final scenario in [
    'changed',
    'closed',
    'other-session',
    'invalid-schema',
  ]) {
    test(
      'encrypted cloud export rejects $scenario before producing a file',
      () async {
        final remote = snapshot('Synthetic cloud');
        final readClient = fixture(document(remote));
        final read = PrivateWebSyncInspector(client: readClient);
        var requests = 0, validations = 0;
        final exportClient = fixture(
          document(scenario == 'changed' ? snapshot('Changed bytes') : remote),
          onRequest: (_) {
            requests++;
          },
        );
        final exporter = PrivateWebSyncInspector(client: exportClient);
        try {
          final inspection = await read.inspect(
            user: account,
            token: 'fixture',
            readLocal: () async => snapshot(),
            sessionActive: () => true,
          );
          final result = inspection.withCloudBackupExporter(
            (ticket, password) => exporter.exportEncryptedCloudBackup(
              user: scenario == 'other-session'
                  ? MicrosoftUser(
                      tenantId: account.tenantId,
                      id: account.id,
                      email: account.email,
                      displayName: account.displayName,
                    )
                  : account,
              token: 'fixture',
              ticket: ticket,
              password: password,
              sessionActive: () => scenario != 'closed',
              validateSnapshot: (_) async {
                validations++;
                throw const FormatException('Invalid fixture schema');
              },
            ),
          );
          await expectLater(
            result.createEncryptedCloudBackup('Synthetic backup phrase'),
            throwsA(anyOf(isA<StateError>(), isA<FormatException>())),
          );
          expect(validations, scenario == 'invalid-schema' ? 1 : 0);
          if (scenario == 'closed' || scenario == 'other-session') {
            expect(requests, 0);
          }
        } finally {
          read.dispose();
          exporter.dispose();
          readClient.close();
          exportClient.close();
        }
      },
    );
  }

  testWidgets('cloud backup asks for confirmed password and can be cancelled', (
    tester,
  ) async {
    final client = fixture(document(snapshot('Synthetic cloud')));
    final inspector = PrivateWebSyncInspector(client: client);
    var exports = 0;
    try {
      final reviewed = await tester.runAsync(
        () => inspector.inspect(
          user: account,
          token: 'fixture',
          readLocal: () async => snapshot(),
          sessionActive: () => true,
        ),
      );
      final result = reviewed!.withCloudBackupExporter((_, password) async {
        exports++;
        expect(password, 'Synthetic backup phrase');
        return Uint8List.fromList([1, 2, 3]);
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PrivateWebSyncInspectionPanel(
                language: 'en',
                inspect: () async => result,
              ),
            ),
          ),
        ),
      );
      expect(find.text('Create OneDrive backup'), findsNothing);
      await tester.tap(find.text('Compare records without changes'));
      await tester.pumpAndSettle();
      final create = find.text('Create OneDrive backup');
      await tester.ensureVisible(create);
      await tester.tap(create);
      await tester.pumpAndSettle();
      expect(find.text('OneDrive backup password'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(exports, 0);
      await tester.tap(create);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).first,
        'Synthetic backup phrase',
      );
      await tester.enterText(
        find.byType(TextField).last,
        'Different backup phrase',
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue'))
            .onPressed,
        isNull,
      );
      await tester.enterText(
        find.byType(TextField).last,
        'Synthetic backup phrase',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(exports, 1);
      expect(find.text('Download OneDrive backup'), findsOneWidget);
    } finally {
      inspector.dispose();
      client.close();
    }
  });

  test(
    'manual review identifies initial cloud import without persisting a base',
    () async {
      final client = fixture(document(snapshot('Cloud')));
      final inspector = PrivateWebSyncInspector(client: client);
      try {
        final result = await inspector.inspect(
          user: account,
          token: 'fixture',
          readLocal: () async => snapshot(),
          sessionActive: () => true,
          readBaseline: () async =>
              const PrivateWebBaselineState(raw: null, pending: false),
        );
        expect(result.manualReview!.action, ManualSyncAction.initialDownload);
        expect(
          result.manualReview!.differences
              .singleWhere((d) => d.table == 'subjects')
              .differs,
          isTrue,
        );
        expect(result.canConfirmInitialBaseline, isFalse);
      } finally {
        inspector.dispose();
        client.close();
      }
    },
  );

  test(
    'initial common base confirmation requires identical fresh reviewed bytes',
    () async {
      final local = snapshot('Same');
      final client = fixture(document(local));
      final inspector = PrivateWebSyncInspector(client: client);
      String? saved;
      try {
        final result = await inspector.inspect(
          user: account,
          token: 'fixture',
          readLocal: () async => local,
          sessionActive: () => true,
          readBaseline: () async =>
              const PrivateWebBaselineState(raw: null, pending: false),
        );
        expect(result.manualReview!.action, ManualSyncAction.identical);
        final confirmed = result.withInitialBaselineConfirmer(
          (ticket) => inspector.confirmInitialBaseline(
            user: account,
            token: 'fixture',
            ticket: ticket,
            sessionActive: () => true,
            readLocal: () async => local,
            validateSnapshot: (value) async {
              expect(value.fingerprint, local.fingerprint);
            },
            persistInitial: (bytes) async {
              saved = utf8.decode(bytes);
            },
          ),
        );
        expect(confirmed.canConfirmInitialBaseline, isTrue);
        expect(saved, isNull);
        await confirmed.confirmInitialBaseline();
        final base = PrivateWebSyncBaseline.decode(saved!, account);
        expect(base.document.snapshot.fingerprint, local.fingerprint);
        final next = await inspector.inspect(
          user: account,
          token: 'fixture',
          readLocal: () async => snapshot('Local change'),
          sessionActive: () => true,
          readBaseline: () async =>
              PrivateWebBaselineState(raw: saved, pending: false),
        );
        expect(next.manualReview!.action, ManualSyncAction.localChanges);
        expect(next.manualReview!.hasVerifiedBase, isTrue);
      } finally {
        inspector.dispose();
        client.close();
      }
    },
  );

  for (final failure in [
    'changed-cloud',
    'changed-local',
    'closed',
    'invalid-base',
    'pending',
  ]) {
    test('manual baseline confirmation rejects $failure', () async {
      final initial = snapshot('Original');
      final read = fixture(document(initial));
      final other = fixture(
        document(failure == 'changed-cloud' ? snapshot('New cloud') : initial),
      );
      final inspector = PrivateWebSyncInspector(client: read);
      final confirm = PrivateWebSyncInspector(client: other);
      var writes = 0;
      try {
        final first = await inspector.inspect(
          user: account,
          token: 'fixture',
          readLocal: () async => initial,
          sessionActive: () => true,
          readBaseline: () async => PrivateWebBaselineState(
            raw: failure == 'invalid-base' ? 'invalid' : null,
            pending: failure == 'pending',
          ),
        );
        final result = first.withInitialBaselineConfirmer(
          (ticket) => confirm.confirmInitialBaseline(
            user: account,
            token: 'fixture',
            ticket: ticket,
            sessionActive: () => failure != 'closed',
            readLocal: () async =>
                failure == 'changed-local' ? snapshot('New local') : initial,
            validateSnapshot: (_) async {},
            persistInitial: (_) async {
              writes++;
            },
          ),
        );
        await expectLater(result.confirmInitialBaseline(), throwsStateError);
        expect(writes, 0);
      } finally {
        inspector.dispose();
        confirm.dispose();
        read.close();
        other.close();
      }
    });
  }
  testWidgets(
    'manual review shows categories and requires explicit base confirmation',
    (tester) async {
      final local = snapshot('Identical synthetic');
      final client = fixture(document(local));
      final inspector = PrivateWebSyncInspector(client: client);
      var confirms = 0;
      try {
        final reviewed = await tester.runAsync(
          () => inspector.inspect(
            user: account,
            token: 'fixture',
            readLocal: () async => local,
            sessionActive: () => true,
            readBaseline: () async =>
                const PrivateWebBaselineState(raw: null, pending: false),
          ),
        );
        final result = reviewed!.withInitialBaselineConfirmer((_) async {
          confirms++;
        });
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: PrivateWebSyncInspectionPanel(
                  language: 'en',
                  inspect: () async => result,
                ),
              ),
            ),
          ),
        );
        expect(find.text('Confirm shared sync base'), findsNothing);
        await tester.tap(find.text('Compare records without changes'));
        await tester.pumpAndSettle();
        expect(find.text('Sync plan (preview)'), findsOneWidget);
        final details = find.text('Compare data categories');
        await tester.ensureVisible(details);
        await tester.tap(details);
        await tester.pumpAndSettle();
        expect(find.text('Subjects'), findsOneWidget);
        final create = find.text('Confirm shared sync base');
        await tester.ensureVisible(create);
        await tester.tap(create);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(confirms, 0);
        await tester.ensureVisible(create);
        await tester.tap(create);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirm base'));
        await tester.pumpAndSettle();
        expect(confirms, 1);
        expect(find.textContaining('Shared sync base saved.'), findsOneWidget);
      } finally {
        inspector.dispose();
        client.close();
      }
    },
  );

  test('baseline format rejects altered content and foreign account', () {
    final base = PrivateWebSyncBaseline.verify(
      user: account,
      itemId: 'file',
      etag: '"v1"',
      rawDocument: document(snapshot('A')),
    );
    final wrong = MicrosoftUser(
      tenantId: account.tenantId,
      id: 'other',
      email: account.email,
      displayName: account.displayName,
    );
    expect(
      () => PrivateWebSyncBaseline.decode(base.encode(), wrong),
      throwsFormatException,
    );
    final raw = jsonDecode(base.encode()) as Map<String, dynamic>;
    raw['document'] = document(snapshot('B'));
    expect(
      () => PrivateWebSyncBaseline.decode(jsonEncode(raw), account),
      throwsFormatException,
    );
  });
}
