import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Explicit save only. No share sheet, temporary plaintext files or uploads
/// initiated by Skolary. The selected OS document provider controls storage.
/// True means the write completed (native) or browser download was requested.
Future<bool> saveDocument({
  required Uint8List bytes,
  required String name,
  required String mimeType,
  required String extension,
  required String label,
  bool Function()? stillAllowed,
  ValueChanged<String>? onSavedPath,
}) async {
  bool allowed() => stillAllowed?.call() ?? true;
  if (!allowed()) return false;
  if (bytes.isEmpty ||
      !RegExp(r'^[A-Za-z0-9._-]{1,180}$').hasMatch(name) ||
      !name.endsWith('.$extension')) {
    throw ArgumentError('Invalid export document');
  }
  final file = XFile.fromData(bytes, name: name, mimeType: mimeType);
  if (kIsWeb) {
    await file.saveTo(name);
    return true;
  }
  if (defaultTargetPlatform == TargetPlatform.android) {
    const channel = MethodChannel('de.julian.schulmanager/save_document');
    final token = await channel.invokeMethod<String>('choose', {
      'name': name,
      'mime': mimeType,
    });
    if (token == null) return false;
    try {
      if (!allowed()) return false;
      final written = await channel.invokeMethod<bool>('write', {
        'token': token,
        'bytes': bytes,
      });
      if (written != true) throw StateError('Document write failed');
      return true;
    } finally {
      // The token is one-shot. Release it if the session changed before write.
      await channel.invokeMethod<void>('discard', {'token': token});
    }
  }
  final destination = await getSaveLocation(
    suggestedName: name,
    acceptedTypeGroups: [
      XTypeGroup(label: label, extensions: [extension]),
    ],
  );
  if (destination == null || !allowed()) return false;
  await file.saveTo(destination.path);
  onSavedPath?.call(destination.path);
  return true;
}
