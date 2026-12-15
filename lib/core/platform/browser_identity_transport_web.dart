import 'dart:js_interop';

import 'browser_identity_session.dart';

@JS('skolaryBrowserAuth.signIn')
external JSPromise<_Grant> _signIn(JSBoolean connectOneDrive);

@JS('skolaryBrowserAuth.restore')
external JSPromise<_Grant?> _restore();

@JS('skolaryBrowserAuth.acquireAppFolderToken')
external JSPromise<_Grant?> _acquireAppFolder(
  JSString tenantId,
  JSString objectId,
  JSBoolean interactive,
);

@JS('skolaryBrowserAuth.acquireAdmissionToken')
external JSPromise<_Grant> _acquireAdmission(
  JSString tenantId,
  JSString objectId,
  JSString scope,
);

@JS('skolaryBrowserAuth.preventRestore')
external JSPromise<JSAny?> _preventRestore();

@JS('skolaryBrowserAuth.clear')
external JSPromise<JSAny?> _clear();

extension type _Grant(JSObject _) implements JSObject {
  external JSString get tenantId;
  external JSString get objectId;
  external JSString get accessToken;
  external JSString? get failureCode;
}

BrowserIdentityTransport createBrowserIdentityTransport() => _Transport();

class _Transport
    implements
        BrowserIdentityTransport,
        BrowserRestoreTransport,
        BrowserCombinedSignInTransport,
        BrowserExitGuardTransport,
        BrowserAppFolderTransport,
        BrowserAdmissionTransport {
  @override
  Future<BrowserIdentityGrant?> restore() async {
    final grant = await _restore().toDart;
    if (grant == null) return null;
    return BrowserIdentityGrant(
      tenantId: grant.tenantId.toDart,
      objectId: grant.objectId.toDart,
      accessToken: grant.accessToken.toDart,
    );
  }

  @override
  Future<BrowserIdentityGrant> signIn() => _login(false);

  @override
  Future<BrowserIdentityGrant> signInWithOneDrive() => _login(true);

  Future<BrowserIdentityGrant> _login(bool connectOneDrive) async {
    final grant = await _signIn(connectOneDrive.toJS).toDart;
    return BrowserIdentityGrant(
      tenantId: grant.tenantId.toDart,
      objectId: grant.objectId.toDart,
      accessToken: grant.accessToken.toDart,
    );
  }

  @override
  Future<BrowserIdentityGrant> acquireAppFolder({
    required String tenantId,
    required String objectId,
    required bool interactive,
  }) async {
    final grant = await _acquireAppFolder(
      tenantId.toJS,
      objectId.toJS,
      interactive.toJS,
    ).toDart;
    if (grant == null) throw const BrowserAppFolderAuthorizationRequired();
    final failure = grant.failureCode;
    if (failure != null) throw BrowserAppFolderFailure(failure.toDart);
    return BrowserIdentityGrant(
      tenantId: grant.tenantId.toDart,
      objectId: grant.objectId.toDart,
      accessToken: grant.accessToken.toDart,
    );
  }

  @override
  Future<BrowserIdentityGrant> acquireAdmission({
    required String tenantId,
    required String objectId,
    required String scope,
  }) async {
    final grant = await _acquireAdmission(
      tenantId.toJS,
      objectId.toJS,
      scope.toJS,
    ).toDart;
    return BrowserIdentityGrant(
      tenantId: grant.tenantId.toDart,
      objectId: grant.objectId.toDart,
      accessToken: grant.accessToken.toDart,
    );
  }

  @override
  Future<void> preventRestore() async {
    await _preventRestore().toDart;
  }

  @override
  Future<void> clear() async {
    await _clear().toDart;
  }
}
