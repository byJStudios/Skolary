typedef WebWorkspaceUpdateHandler = Future<bool> Function(
  Future<bool> Function() verify,
  bool Function() handoff,
);

void Function() bindWebWorkspaceUpdate(WebWorkspaceUpdateHandler handler) =>
    () {};

void Function() bindWebUpdateCheckResult(void Function(bool) handler) => () {};
