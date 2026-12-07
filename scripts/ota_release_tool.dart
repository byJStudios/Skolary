import 'dart:convert';
import 'dart:io';

import 'package:schul_manager_2/core/updates/ota_manifest.dart';

import 'ota_release_draft.dart';

Map<String, dynamic> object(Object? value, Set<String> keys) {
  if (value is! Map<String, dynamic> ||
      value.length != keys.length ||
      !keys.every(value.containsKey)) {
    throw const FormatException('Unexpected configuration fields');
  }
  return value;
}

Future<String> readSmall(File file, int maximum) async {
  if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file ||
      await file.length() > maximum) {
    throw const FormatException('Invalid input file');
  }
  final bytes = await file.readAsBytes();
  if (bytes.length > maximum) {
    throw const FormatException('Input exceeds limit');
  }
  return utf8.decode(bytes);
}

Future<void> main(List<String> args) async {
  if (args.length != 3 && args.length != 4 ||
      !const {'prepare', 'finalize', 'manual'}.contains(args.firstOrNull) ||
      (args.first == 'prepare' && args.length != 3) ||
      (args.first != 'prepare' && args.length != 4)) {
    stderr.writeln(
      'Usage: dart run scripts/ota_release_tool.dart prepare <config.json> <new-output-directory>',
    );
    stderr.writeln(
      '       dart run scripts/ota_release_tool.dart finalize <config.json> <output-directory> <signature-file>',
    );
    stderr.writeln(
      '       dart run scripts/ota_release_tool.dart manual <config.json> <finalized-output-directory> <new-manual-directory>',
    );
    exitCode = 64;
    return;
  }
  try {
    final decoded = jsonDecode(await readSmall(File(args[1]), 128 * 1024));
    final owner = decoded is Map && decoded['channel'] == 'owner';
    final config = object(decoded, {
      'channel',
      'keyId',
      'publicKey',
      'version',
      'build',
      'sequence',
      'minimumClientBuild',
      'sourceCommit',
      'publishedAt',
      'notes',
      'webStaticVersion',
      'artifacts',
      'previousManifest',
      if (owner) 'ownerOrigin',
    });
    final pin = config['publicKey'] as String;
    if (!RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(pin)) {
      throw const FormatException('Invalid public key');
    }
    final key = base64Url.decode(base64Url.normalize(pin));
    if (base64Url.encode(key).replaceAll('=', '') != pin) {
      throw const FormatException('Noncanonical public key');
    }
    final trust = OtaTrust(
      channel: OtaChannel.values.byName(config['channel'] as String),
      artifactOrigin: owner
          ? config['ownerOrigin'] as String
          : 'https://github.com',
      webOrigin: 'https://skolary-jstudios.pages.dev',
      keys: {config['keyId'] as String: key},
      githubReleases: !owner,
    );
    final input = <ReleaseInput>[];
    for (final item in config['artifacts'] as List) {
      final a = object(item, {'platform', 'architecture', 'file'});
      input.add(
        ReleaseInput(
          OtaPlatform.values.byName(a['platform'] as String),
          OtaArchitecture.values.byName(a['architecture'] as String),
          File(a['file'] as String),
        ),
      );
    }
    final publication = DateTime.parse(config['publishedAt'] as String);
    final now = DateTime.now().toUtc();
    if (publication.isAfter(now.add(const Duration(minutes: 5)))) {
      throw const FormatException('Future publication');
    }
    final draft = await ReleaseDraft.prepare(
      trust: trust,
      keyId: config['keyId'] as String,
      version: config['version'] as String,
      build: config['build'] as int,
      sequence: config['sequence'] as int,
      minimumClientBuild: config['minimumClientBuild'] as int,
      sourceCommit: config['sourceCommit'] as String,
      publishedAt: publication,
      notes: Map<String, String>.from(config['notes'] as Map),
      webStaticVersion: config['webStaticVersion'] as String,
      inputs: input,
    );
    final previousPath = config['previousManifest'];
    final previous = previousPath == null
        ? null
        : await readSmall(File(previousPath as String), 128 * 1024);
    if (previous != null) {
      final old = await OtaManifest.verify(previous, trust, now);
      if (config['build'] as int <= old.build ||
          config['sequence'] as int <= old.sequence) {
        throw const FormatException('Build and sequence must increase');
      }
    } else if (config['sequence'] != 1) {
      throw const FormatException('First manifest requires sequence 1');
    }
    final out = Directory(args[2]);
    File output(String name) =>
        File('${out.path}${Platform.pathSeparator}$name');
    final message = output('signing-message.bin');
    final payload = output('payload.json');
    final previousRecord = output('previous.json');
    final envelope = output('manifest.json');
    final assets = Directory('${out.path}${Platform.pathSeparator}assets');
    final recordedPrevious = jsonEncode({'previous': previous});
    if (args.first == 'prepare') {
      if (await FileSystemEntity.type(out.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw const FormatException('New output directory required');
      }
      await out.create();
      await draft.stageAssets(assets);
      await message.writeAsBytes(draft.signingMessage, flush: true);
      await payload.writeAsString(draft.payload, flush: true);
      await previousRecord.writeAsString(recordedPrevious, flush: true);
      stdout.writeln('PREPARED_UNSIGNED — not approved for distribution');
    } else if (args.first == 'manual') {
      if (await FileSystemEntity.type(out.path, followLinks: false) !=
              FileSystemEntityType.directory ||
          await readSmall(payload, 64 * 1024) != draft.payload ||
          await readSmall(message, 65 * 1024) !=
              utf8.decode(draft.signingMessage) ||
          await readSmall(previousRecord, 256 * 1024) != recordedPrevious) {
        throw const FormatException('Finalized draft changed');
      }
      await draft.stageManualAssets(
        otaFolder: assets,
        manualFolder: Directory(args[3]),
        envelope: await readSmall(envelope, 128 * 1024),
        now: now,
      );
      stdout.writeln(
        'VERIFIED_MANUAL_DOWNLOADS - not approved for distribution',
      );
    } else {
      if (await FileSystemEntity.type(out.path, followLinks: false) !=
              FileSystemEntityType.directory ||
          await readSmall(payload, 64 * 1024) != draft.payload ||
          await readSmall(message, 65 * 1024) !=
              utf8.decode(draft.signingMessage) ||
          await readSmall(previousRecord, 256 * 1024) != recordedPrevious ||
          await FileSystemEntity.type(envelope.path, followLinks: false) !=
              FileSystemEntityType.notFound) {
        throw const FormatException(
          'Prepared draft changed or already finalized',
        );
      }
      final signature = File(args[3]);
      if (await FileSystemEntity.type(signature.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await signature.length() != 64) {
        throw const FormatException('Expected raw 64-byte Ed25519 signature');
      }
      final raw = await draft.finalize(
        await signature.readAsBytes(),
        now: now,
        previousEnvelope: previous,
      );
      await draft.verifyStagedAssets(
        assets,
        await OtaManifest.verify(raw, trust, now),
      );
      await envelope.create(exclusive: true);
      await envelope.writeAsString(raw, flush: true);
      stdout.writeln('VERIFIED_LOCAL_ENVELOPE — not approved for distribution');
    }
    stdout.writeln('Channel: ${trust.channel.name}; build: ${config['build']}');
  } catch (error) {
    // Avoid echoing arbitrary configuration, paths or key material.
    stderr.writeln(
      'Release preparation failed (${error.runtimeType}). No publication attempted.',
    );
    exitCode = 1;
  }
}
