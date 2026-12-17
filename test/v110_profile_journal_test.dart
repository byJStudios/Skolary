import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/user_profile.dart';
import 'package:schul_manager_2/data/storage/profile_sync_journal.dart';
import 'package:schul_manager_2/domain/sync/profile_document.dart';

ProfileDocument doc({
  String name = 'Original',
  String bio = '',
  String country = 'DE',
  String account = '',
}) => ProfileDocument(
  account: account.isEmpty ? 'a' * 64 : account,
  profile: LocalUserProfile(
    displayName: name,
    biography: bio,
    country: country,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  test(
    'legacy migration and explicit offline draft survive repository restart',
    () async {
      final base = doc();
      final edited = ProfileJournalState.migrate(base)
          .edit(base, doc(bio: 'offline'));
      await ProfileSyncJournal().save(edited);
      final loaded = (await ProfileSyncJournal().load(base.account))!;
      expect(loaded.cloudEstablished, isFalse);
      expect(loaded.base.encode(), base.encode());
      expect(loaded.draft.profile.biography, 'offline');
      expect(await ProfileSyncJournal().load('b' * 64), isNull);
    },
  );
  test(
    'remote receive plus edit during network request retains explicit draft',
    () {
      final original = doc();
      final sent = ProfileJournalState.migrate(original)
          .edit(original, doc(bio: 'first'));
      final latest = sent.edit(sent.draft, doc(bio: 'second'));
      final accepted = latest.accept(sent, doc(bio: 'first', country: 'LU'));
      expect(accepted.cloudEstablished, isTrue);
      expect(accepted.base.profile.biography, 'first');
      expect(accepted.draft.profile.biography, 'second');
      expect(accepted.draft.profile.country, 'LU');
    },
  );
  test('conflicts survive reload and can be resolved per field', () async {
    final original = doc();
    final state = ProfileJournalState(
      base: original,
      draft: doc(name: 'Local', bio: 'draft'),
      cloudEstablished: true,
    ).withConflict(doc(name: 'Cloud', country: 'LU'));
    await ProfileSyncJournal().save(state);
    final loaded = (await ProfileSyncJournal().load(original.account))!;
    expect(loaded.conflicts, {ProfileField.name});
    final local = loaded.resolve({ProfileField.name});
    expect(local.draft.profile.displayName, 'Local');
    expect(local.draft.profile.biography, 'draft');
    expect(local.draft.profile.country, 'LU');
    expect(local.base.profile.displayName, 'Cloud');
    expect(loaded.resolve({}).draft.profile.displayName, 'Cloud');
  });
  test('receive racing same-field edit requires explicit conflict choice', () {
    final original = doc();
    final sent = ProfileJournalState(
      base: original,
      draft: original,
      cloudEstablished: true,
    );
    final latest = sent.edit(original, doc(name: 'Local', bio: 'draft'));
    final accepted = latest.accept(sent, doc(name: 'Remote', country: 'LU'));
    expect(accepted.conflicts, {ProfileField.name});
    expect(accepted.draft.profile.displayName, 'Local');
    expect(accepted.resolve({}).draft.profile.displayName, 'Remote');
    final kept = accepted.resolve({ProfileField.name});
    expect(kept.draft.profile.displayName, 'Local');
    expect(kept.draft.profile.country, 'LU');
    expect(kept.draft.profile.biography, 'draft');
  });

  test('corrupt journal fails closed and preserves original bytes', () async {
    final original = doc();
    final prefs = SharedPreferencesAsync();
    final key = 'jstudios.profile.sync.v1.${original.account}';
    const malformed = '{"schema":1,"incomplete":true}';
    await prefs.setString(key, malformed);
    await expectLater(
      ProfileSyncJournal().load(original.account),
      throwsFormatException,
    );
    expect(await prefs.getString(key), malformed);
    expect(await ProfileSyncJournal().load('b' * 64), isNull);
  });
}
