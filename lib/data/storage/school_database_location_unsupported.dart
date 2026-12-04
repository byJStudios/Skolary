import 'package:sqflite/sqflite.dart' as sqlite;

sqlite.DatabaseFactory? _previewFactory;
String? _previewFileName;
sqlite.DatabaseFactory? _privateFactory;
String? _privateFileName;

void configurePrivateBrowserDatabase({
  required sqlite.DatabaseFactory factory,
  required String allowedFileName,
}) {
  if (!const bool.fromEnvironment('SKOLARY_PRIVATE_WEB_PREVIEW') ||
      _previewFactory != null ||
      !RegExp(r'^school_[a-f0-9]{64}\.sqlite$').hasMatch(allowedFileName) ||
      (_privateFactory != null &&
          (!identical(_privateFactory, factory) ||
              _privateFileName != allowedFileName))) {
    throw StateError('Private browser database registration rejected.');
  }
  _privateFactory = factory;
  _privateFileName = allowedFileName;
}

void configureSyntheticBrowserDatabase({
  required sqlite.DatabaseFactory factory,
  required String allowedFileName,
}) {
  if (!const bool.fromEnvironment('SKOLARY_SYNTHETIC_PREVIEW') ||
      _previewFactory != null ||
      _privateFactory != null ||
      !RegExp(r'^school_[a-f0-9]{64}\.sqlite$').hasMatch(allowedFileName)) {
    throw StateError('Synthetic browser database registration rejected.');
  }
  _previewFactory = factory;
  _previewFileName = allowedFileName;
}

/// An explicit factory may be injected by an isolated web storage probe.
/// Production web wiring is not enabled until durable storage is validated.
Future<(sqlite.DatabaseFactory, String, bool)> resolveSchoolDatabaseLocation({
  required String fileName,
  String? rootDirectory,
  sqlite.DatabaseFactory? factory,
}) async {
  // Private accounts never share a database name with synthetic fixtures.
  if (_privateFactory != null) {
    if (fileName != _privateFileName ||
        (factory != null && !identical(factory, _privateFactory))) {
      throw UnsupportedError(
        'Database not registered for this browser session.',
      );
    }
    if (rootDirectory != null) {
      throw ArgumentError('Browser database names are not file system paths');
    }
    return (_privateFactory!, '/private_preview_v1_$fileName', true);
  }
  final selectedFactory =
      factory ?? (fileName == _previewFileName ? _previewFactory : null);
  if (selectedFactory == null) {
    throw UnsupportedError(
      'Durable school database adapter is not available on this platform',
    );
  }
  if (rootDirectory != null) {
    throw ArgumentError('Browser database names are not file system paths');
  }
  return (selectedFactory, '/$fileName', true);
}
