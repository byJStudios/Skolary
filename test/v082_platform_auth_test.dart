import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/platform/microsoft_interactive_unsupported.dart'
    as unsupported;
import 'package:schul_manager_2/core/platform/native_errors.dart';

void main() {
  test(
    'unsupported interactive auth cannot create or clear a session',
    () async {
      var callbacks = 0;
      await expectLater(
        unsupported.signInWithPlatform(
          clientId: 'synthetic-client',
          tenantId: 'synthetic-tenant',
          scopes: 'openid profile',
          exchangeCode:
              ({required code, required verifier, required redirectUri}) async {
                callbacks++;
                return {};
              },
          readUser: (token) async {
            callbacks++;
            throw StateError('Unexpected Graph lookup');
          },
          saveSession: ({required user, required refreshToken}) async {
            callbacks++;
          },
          clearSession: () async {
            callbacks++;
          },
        ),
        throwsUnsupportedError,
      );
      expect(callbacks, 0);
    },
  );

  test(
    'native transport and storage error classification remains distinct',
    () {
      expect(isSocketFailure(const SocketException('synthetic')), isTrue);
      expect(isFileSystemFailure(const SocketException('synthetic')), isFalse);
      expect(
        isFileSystemFailure(const FileSystemException('synthetic')),
        isTrue,
      );
      expect(isSocketFailure(StateError('synthetic')), isFalse);
    },
  );
}
