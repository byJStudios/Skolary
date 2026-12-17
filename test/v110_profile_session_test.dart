import 'dart:async';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/core/user_profile.dart';
import 'package:schul_manager_2/data/sync/profile_sync_session.dart';
import 'package:schul_manager_2/domain/sync/profile_document.dart';

import 'v110_profile_sync_test.dart' show MemoryProfileCloud;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const user = MicrosoftUser(
    id: 'device-account',
    tenantId: 'tenant',
    email: 'a@example.invalid',
    displayName: 'Legacy',
  );
  final account = ProfileDocument.accountFor(user);
  ProfileDocument doc(String name, {String bio = '', String country = 'DE'}) =>
      ProfileDocument(
        account: account,
        profile: LocalUserProfile(
          displayName: name,
          biography: bio,
          country: country,
        ),
      );
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  test('offline local edit, reconnect, restart and remote update', () async {
    final cloud = MemoryProfileCloud();
    var connected = false;
    Future<ProfileSyncSession> open() => ProfileSyncSession.open(
      user: user,
      legacy: doc('Legacy'),
      workspaceActive: () => true,
      cloudAllowed: () => connected,
      openTransport: (_) async => cloud,
    );
    final first = await open();
    await first.edit(first.state.draft, doc('Local', bio: 'offline'));
    await first.synchronize();
    expect(cloud.writes, 0);
    first.dispose();
    final reopened = await open();
    expect(reopened.state.draft.profile.displayName, 'Local');
    connected = true;
    await reopened.synchronize();
    expect(reopened.state.cloudEstablished, isTrue);
    expect(reopened.pending, isFalse);
    await cloud.commit(
      cloud.current,
      doc('Local', bio: 'offline', country: 'LU').encode(),
    );
    await reopened.synchronize();
    expect(reopened.state.draft.profile.country, 'LU');
    reopened.dispose();
  });
  test('closed workspace cannot commit or edit next account', () async {
    final cloud = MemoryProfileCloud();
    var active = true;
    final session = await ProfileSyncSession.open(
      user: user,
      legacy: doc('Legacy'),
      workspaceActive: () => active,
      cloudAllowed: () => true,
      openTransport: (_) async => cloud,
    );
    active = false;
    await session.synchronize();
    expect(cloud.writes, 0);
    await expectLater(
      session.edit(doc('Legacy'), doc('Other')),
      throwsStateError,
    );
    session.dispose();
  });
  test(
    'edit during an in-flight upload remains pending and is sent next',
    () async {
      final cloud = MemoryProfileCloud();
      final entered = Completer<void>();
      final release = Completer<void>();
      final session = await ProfileSyncSession.open(
        user: user,
        legacy: doc('Legacy'),
        workspaceActive: () => true,
        cloudAllowed: () => true,
        openTransport: (_) async {
          if (!entered.isCompleted) {
            entered.complete();
            await release.future;
          }
          return cloud;
        },
      );
      final first = session.synchronize();
      await entered.future;
      await session.edit(
        session.state.draft,
        doc('Edited', bio: 'while uploading'),
      );
      release.complete();
      await first;
      expect(session.state.base.profile.displayName, 'Legacy');
      expect(session.state.draft.profile.displayName, 'Edited');
      expect(session.pending, isTrue);
      await session.synchronize();
      expect(session.state.base.profile.displayName, 'Edited');
      expect(session.state.draft.profile.biography, 'while uploading');
      expect(session.pending, isFalse);
      expect(cloud.writes, 2);
      session.dispose();
    },
  );
  test(
    'two sessions preserve independent local edits and reject stale edits',
    () async {
      final cloud = MemoryProfileCloud();
      Future<ProfileSyncSession> open() => ProfileSyncSession.open(
        user: user,
        legacy: doc('Legacy'),
        workspaceActive: () => true,
        cloudAllowed: () => true,
        openTransport: (_) async => cloud,
      );
      final a = await open(), b = await open();
      final stale = b.state.draft;
      await a.edit(a.state.draft, doc('A'));
      await b.edit(stale, doc('Legacy', bio: 'B'));
      expect(b.state.draft.profile.displayName, 'A');
      expect(b.state.draft.profile.biography, 'B');
      await expectLater(a.edit(doc('Legacy'), doc('Stale')), throwsStateError);
      await Future.wait([a.synchronize(), b.synchronize()]);
      expect(cloud.writes, 1);
      expect(a.state.draft.profile.biography, 'B');
      expect(b.state.draft.profile.displayName, 'A');
      a.dispose();
      b.dispose();
    },
  );

  test(
    'valid journal takes precedence over invalid legacy migration input',
    () async {
      final cloud = MemoryProfileCloud();
      final a = await ProfileSyncSession.open(
        user: user,
        legacy: doc('Legacy'),
        workspaceActive: () => true,
        cloudAllowed: () => false,
        openTransport: (_) async => cloud,
      );
      await a.edit(a.state.draft, doc('Saved'));
      a.dispose();
      final b = await ProfileSyncSession.open(
        user: user,
        legacyFactory: () => throw const FormatException('legacy'),
        workspaceActive: () => true,
        cloudAllowed: () => false,
        openTransport: (_) async => cloud,
      );
      expect(b.state.draft.profile.displayName, 'Saved');
      b.dispose();
    },
  );
  test(
    'offline deletion survives relogin and older local photo cannot return',
    () async {
      final cloud = MemoryProfileCloud();
      final jpeg = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 256, height: 256)),
      );
      final legacy = ProfileDocument(
        account: account,
        profile: const LocalUserProfile(displayName: 'Legacy'),
        photo: jpeg,
      );
      var online = true;
      Future<ProfileSyncSession> open() => ProfileSyncSession.open(
        user: user,
        legacy: legacy,
        workspaceActive: () => true,
        cloudAllowed: () => online,
        openTransport: (_) async => cloud,
      );
      final first = await open();
      await first.synchronize();
      online = false;
      await first.edit(first.state.draft, doc('Legacy'));
      first.dispose();
      final reopened = await open();
      expect(reopened.state.draft.photo, isNull);
      expect(reopened.pending, isTrue);
      online = true;
      await reopened.synchronize();
      expect(ProfileDocument.decode(cloud.current!.raw, account).photo, isNull);
      expect(reopened.pending, isFalse);
      reopened.dispose();
      final finalSession = await open();
      expect(finalSession.state.draft.photo, isNull);
      finalSession.dispose();
    },
  );

  test('account switch leaves pending local draft isolated', () async {
    final cloud = MemoryProfileCloud();
    final a = await ProfileSyncSession.open(
      user: user,
      legacy: doc('Legacy'),
      workspaceActive: () => true,
      cloudAllowed: () => false,
      openTransport: (_) async => cloud,
    );
    await a.edit(a.state.draft, doc('Private A', bio: 'offline'));
    a.dispose();
    const other = MicrosoftUser(
      id: 'second',
      tenantId: 'tenant',
      email: 'b@example.invalid',
      displayName: 'B',
    );
    final bDoc = ProfileDocument(
      account: ProfileDocument.accountFor(other),
      profile: const LocalUserProfile(displayName: 'B'),
    );
    final b = await ProfileSyncSession.open(
      user: other,
      legacy: bDoc,
      workspaceActive: () => true,
      cloudAllowed: () => false,
      openTransport: (_) async => cloud,
    );
    expect(b.state.draft.encode(), bDoc.encode());
    await expectLater(b.edit(bDoc, doc('Foreign')), throwsFormatException);
    b.dispose();
    final restored = await ProfileSyncSession.open(
      user: user,
      legacy: doc('Legacy'),
      workspaceActive: () => true,
      cloudAllowed: () => false,
      openTransport: (_) async => cloud,
    );
    expect(restored.state.draft.profile.displayName, 'Private A');
    expect(restored.state.draft.profile.biography, 'offline');
    expect(cloud.writes, 0);
    restored.dispose();
  });

  test(
    'remote receive racing a same-field local edit remains a conflict',
    () async {
      final cloud = MemoryProfileCloud();
      final entered = Completer<void>();
      final release = Completer<void>();
      var block = false;
      final session = await ProfileSyncSession.open(
        user: user,
        legacy: doc('Legacy'),
        workspaceActive: () => true,
        cloudAllowed: () => true,
        openTransport: (_) async {
          if (block) {
            entered.complete();
            await release.future;
          }
          return cloud;
        },
      );
      await session.synchronize();
      await cloud.commit(cloud.current, doc('Remote', country: 'LU').encode());
      block = true;
      final flight = session.synchronize();
      await entered.future;
      await session.edit(session.state.draft, doc('Local', bio: 'draft'));
      release.complete();
      await flight;
      expect(session.state.conflicts, {ProfileField.name});
      expect(session.state.draft.profile.displayName, 'Local');
      expect(cloud.writes, 2);
      block = false;
      await session.resolve({ProfileField.name});
      await session.synchronize();
      final actual = ProfileDocument.decode(cloud.current!.raw, account);
      expect(actual.profile.displayName, 'Local');
      expect(actual.profile.country, 'LU');
      expect(actual.profile.biography, 'draft');
      session.dispose();
    },
  );
}
