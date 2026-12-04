import 'dart:async';

/// A session-scoped, bounded bearer cache. Renewal is single-flight; no
/// credential is persisted, returned after revocation, or retried on HTTP 401.
/// The verifier must confirm account and drive using the candidate bearer.
class RevisionCredentialLease {
  RevisionCredentialLease({
    required this.acquire,
    required this.verify,
    required this.active,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;
  final Future<String> Function() acquire;
  final Future<void> Function(String) verify;
  final bool Function() active;
  final DateTime Function() _clock;
  String? _cached;
  DateTime? _until;
  Future<String>? _renewing;
  bool _closed = false;

  void _requireActive() {
    if (_closed || !active()) throw StateError('Credential lease ended.');
  }

  Future<String> get() async {
    _requireActive();
    final cached = _cached;
    if (cached != null && _until != null && _clock().isBefore(_until!)) {
      return cached;
    }
    final running = _renewing;
    if (running != null) return running;
    final renewal = _renew();
    _renewing = renewal;
    try {
      return await renewal;
    } finally {
      if (identical(_renewing, renewal)) _renewing = null;
    }
  }

  Future<String> _renew() async {
    final token = await acquire();
    _requireActive();
    if (token.isEmpty ||
        token.length > 32768 ||
        token.contains(RegExp(r'\s'))) {
      throw StateError('Invalid revision bearer.');
    }
    if (_cached != token) await verify(token);
    _requireActive();
    _cached = token;
    _until = _clock().add(const Duration(seconds: 30));
    return token;
  }

  void revoke() {
    _closed = true;
    _cached = null;
    _until = null;
  }

  Future<void> drain() async {
    final running = _renewing;
    if (running != null) {
      try {
        await running;
      } catch (_) {}
    }
  }
}

/// Track asynchronous operation lifetime so logout cannot close a database
/// while an already dispatched import or journal update still owns it.
class RevisionOperationLease {
  int _count = 0;
  bool _closed = false;
  Completer<void>? _drained;
  bool get active => !_closed;

  Future<T> run<T>(Future<T> Function() work, T blocked) async {
    if (_closed) return blocked;
    _count++;
    try {
      return await work();
    } finally {
      _count--;
      if (_closed && _count == 0) _drained?.complete();
    }
  }

  void revoke() {
    _closed = true;
  }

  Future<void> drain() {
    revoke();
    if (_count == 0) return Future<void>.value();
    return (_drained ??= Completer<void>()).future;
  }
}
