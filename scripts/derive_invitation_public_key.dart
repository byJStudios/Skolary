import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';

Future<void> main() async {
  final input = stdin.readLineSync();
  if (input == null) exit(2);
  final bytes = base64Url.decode(base64Url.normalize(input));
  if (bytes.length != 32) exit(2);
  final algorithm = Ed25519();
  final pair = await algorithm.newKeyPairFromSeed(bytes);
  try {
    final public = await pair.extractPublicKey();
    final challenge = utf8.encode('Skolary local key generation self-check');
    final signature = await algorithm.sign(challenge, keyPair: pair);
    if (!await algorithm.verify(challenge, signature: signature)) exit(3);
    stdout.writeln(base64UrlEncode(public.bytes).replaceAll('=', ''));
  } finally {
    pair.destroy();
    bytes.fillRange(0, bytes.length, 0);
  }
}
