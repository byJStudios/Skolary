import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart' as sqlite;
import 'package:schul_manager_2/data/backup/browser_school_recovery.dart';

class FakeDatabase implements sqlite.Database {
  bool closed = false;
  @override
  Future<void> close() async {
    closed = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeFactory implements sqlite.DatabaseFactory {
  int probes = 0, opens = 0;
  bool exists = true;
  String? path;
  sqlite.OpenDatabaseOptions? options;
  final db = FakeDatabase();
  void Function()? afterOpen;
  @override
  Future<bool> databaseExists(String path) async {
    probes++;
    this.path = path;
    return exists;
  }

  @override
  Future<sqlite.Database> openDatabase(
    String path, {
    sqlite.OpenDatabaseOptions? options,
  }) async {
    opens++;
    this.path = path;
    this.options = options;
    afterOpen?.call();
    return db;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final scope = 'school_${'a' * 64}.sqlite';
  late FakeFactory factory;
  late String state;
  late bool active;
  late BrowserSchoolRecovery recovery;
  setUp(() {
    factory = FakeFactory();
    state = 'absent';
    active = true;
    recovery = BrowserSchoolRecovery(
      factory: factory,
      inspect: (id) async {
        expect(id, scope);
        return state;
      },
      active: () => active,
    );
  });
  test('positive absence metadata does not initialize SQLite', () async {
    expect(await recovery.hasNoExistingFiles(scope), isTrue);
    expect(await recovery.openExistingReadOnly(scope), isNull);
    expect(factory.probes, 0);
    expect(factory.opens, 0);
  });
  for (final value in ['unknown', 'related', 'malformed']) {
    test('$value never counts as fresh or opens a DB', () async {
      state = value;
      expect(await recovery.hasNoExistingFiles(scope), isFalse);
      await expectLater(recovery.openExistingReadOnly(scope), throwsStateError);
      expect(factory.probes, 0);
      expect(factory.opens, 0);
    });
  }
  test(
    'positive presence opens only exact existing path with read-only flags',
    () async {
      state = 'present';
      expect(await recovery.hasNoExistingFiles(scope), isFalse);
      expect(await recovery.openExistingReadOnly(scope), same(factory.db));
      expect(factory.path, '/private_preview_v1_$scope');
      expect(factory.options?.readOnly, isTrue);
      expect(factory.options?.singleInstance, isTrue);
      expect(factory.options?.version, isNull);
      expect(factory.options?.onCreate, isNull);
      expect(factory.options?.onUpgrade, isNull);
    },
  );
  test('false databaseExists after positive evidence fails closed', () async {
    state = 'present';
    factory.exists = false;
    await expectLater(recovery.openExistingReadOnly(scope), throwsStateError);
    expect(factory.probes, 1);
    expect(factory.opens, 0);
  });
  test('invalid scope and revoked lease never probe', () async {
    expect(await recovery.hasNoExistingFiles('../other'), isFalse);
    await expectLater(
      recovery.openExistingReadOnly('../other'),
      throwsStateError,
    );
    active = false;
    await expectLater(recovery.openExistingReadOnly(scope), throwsStateError);
    expect(factory.probes, 0);
    expect(factory.opens, 0);
  });
  test(
    'revocation while opening closes the handle without returning data',
    () async {
      state = 'present';
      factory.afterOpen = () => active = false;
      await expectLater(recovery.openExistingReadOnly(scope), throwsStateError);
      expect(factory.db.closed, isTrue);
    },
  );
}
