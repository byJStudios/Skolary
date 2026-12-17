import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/core/user_profile.dart';
import 'package:schul_manager_2/data/sync/profile_sync_service.dart';
import 'package:schul_manager_2/domain/sync/profile_document.dart';

class MemoryProfileCloud implements ProfileTransport {
  ProfileRemote? current;
  int version = 0;
  bool race = false;
  bool loseResponse = false;
  ProfileDocument? competing;
  int writes = 0;

  @override
  Future<ProfileRemote?> read() async => current;

  @override
  void close() {}

  @override
  Future<ProfileRemote> commit(ProfileRemote? expected, String raw) async {
    if (race) {
      race = false;
      current = (version: '${++version}', raw: competing!.encode());
      throw const ProfileConflict();
    }
    if (expected != current) throw const ProfileConflict();
    writes++;
    current = (version: '${++version}', raw: raw);
    if (loseResponse) {
      loseResponse = false;
      throw StateError('Response lost after commit');
    }
    return current!;
  }
}

void main() {
  const user = MicrosoftUser(
    id: 'a',
    tenantId: 't',
    email: 'a@example.invalid',
    displayName: 'Synthetic',
  );
  final account = ProfileDocument.accountFor(user);
  final jpeg = Uint8List.fromList(
    image.encodeJpg(image.Image(width: 256, height: 256)),
  );
  ProfileDocument doc({
    String name = 'Synthetic',
    String bio = '',
    String country = 'DE',
    Uint8List? photo,
  }) => ProfileDocument(
    account: account,
    profile: LocalUserProfile(
      displayName: name,
      biography: bio,
      country: country,
    ),
    photo: photo,
  );
  late MemoryProfileCloud cloud;
  late ProfileSyncService service;
  setUp(() {
    cloud = MemoryProfileCloud();
    service = ProfileSyncService(cloud, active: () => true);
  });
  Future<ProfileDocument> seed(ProfileDocument d) async =>
      (await service.synchronize(
        local: d,
        base: null,
        initialMigration: true,
      )).document!;

  test('first device migrates, second receives and never overwrites existing cloud', () async {
    final original = await seed(doc(bio: 'one', photo: jpeg));
    final received = await seed(doc(name: 'local legacy'));
    expect(received.encode(), original.encode());
    expect(cloud.writes, 1);
    expect(received.photo, jpeg);
  });
  test(
    'explicit offline edits during migration are merged or conflict',
    () async {
      final legacy = doc(name: 'Legacy');
      await seed(doc(name: 'Cloud', country: 'LU'));
      final result = await service.synchronize(
        local: doc(name: 'Legacy', bio: 'offline'),
        base: null,
        initialMigration: true,
        migrationBaseline: legacy,
      );
      expect(result.document!.profile.displayName, 'Cloud');
      expect(result.document!.profile.biography, 'offline');
      expect(result.document!.profile.country, 'LU');
      final conflicting = await service.synchronize(
        local: doc(name: 'Explicit local edit'),
        base: null,
        initialMigration: true,
        migrationBaseline: legacy,
      );
      expect(conflicting.status, ProfileSyncStatus.conflict);
      expect(conflicting.conflicts, {ProfileField.name});
    },
  );
  test('disjoint edits merge after CAS race', () async {
    final base = await seed(doc());
    cloud.race = true;
    cloud.competing = doc(country: 'LU');
    final result = await service.synchronize(
      local: doc(bio: 'offline edit'),
      base: base,
      initialMigration: false,
    );
    expect(result.status, ProfileSyncStatus.synchronized);
    expect(result.document!.profile.biography, 'offline edit');
    expect(result.document!.profile.country, 'LU');
  });
  test('same-field conflict preserves remote and does not commit', () async {
    final base = await seed(doc());
    await service.synchronize(
      local: doc(name: 'Device A'),
      base: base,
      initialMigration: false,
    );
    final result = await service.synchronize(
      local: doc(name: 'Device B'),
      base: base,
      initialMigration: false,
    );
    expect(result.status, ProfileSyncStatus.conflict);
    expect(result.conflicts, {ProfileField.name});
    expect(result.document!.profile.displayName, 'Device A');
    expect(cloud.writes, 2);
  });
  test(
    'photo deletion cannot be resurrected by unedited offline copy',
    () async {
      final base = await seed(doc(photo: jpeg));
      await service.synchronize(
        local: doc(),
        base: base,
        initialMigration: false,
      );
      final result = await service.synchronize(
        local: doc(bio: 'offline', photo: jpeg),
        base: base,
        initialMigration: false,
      );
      expect(result.document!.photo, isNull);
      expect(result.document!.profile.biography, 'offline');
    },
  );
  test(
    'lost response retains retry semantics without duplicate write',
    () async {
      final base = await seed(doc());
      cloud.loseResponse = true;
      final draft = doc(bio: 'pending');
      await expectLater(
        service.synchronize(local: draft, base: base, initialMigration: false),
        throwsStateError,
      );
      final result = await service.synchronize(
        local: draft,
        base: base,
        initialMigration: false,
      );
      expect(result.document!.encode(), draft.encode());
      expect(cloud.writes, 2);
    },
  );
  test('remote deletion, bad schema and closed session fail safe', () async {
    final base = await seed(doc());
    cloud.current = null;
    expect(
      (await service.synchronize(
        local: base,
        base: base,
        initialMigration: false,
      )).status,
      ProfileSyncStatus.remoteMissing,
    );
    cloud.current = (version: 'bad', raw: '{}');
    await expectLater(
      service.synchronize(local: base, base: base, initialMigration: false),
      throwsFormatException,
    );
    final closed = ProfileSyncService(cloud, active: () => false);
    await expectLater(
      closed.synchronize(local: base, base: base, initialMigration: false),
      throwsStateError,
    );
    expect(cloud.writes, 1);
  });
  test('document rejects wrong account and non-normalized image', () {
    final d = doc(photo: jpeg);
    expect(
      () => ProfileDocument.decode(d.encode(), 'b' * 64),
      throwsFormatException,
    );
    expect(
      () => doc(photo: Uint8List.fromList([1, 2, 3])),
      throwsFormatException,
    );
  });
}
