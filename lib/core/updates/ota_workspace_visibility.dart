import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Android can keep an activity resumed while Flutter reports inactive
/// (e.g. transient loss of window focus). Preparation is permitted only
/// while visible. Native handoff independently requires Activity.onResume.
bool otaWorkspaceVisible(
  AppLifecycleState? state, {
  TargetPlatform? platform,
}) =>
    state == null ||
    state == AppLifecycleState.resumed ||
    ((platform ?? defaultTargetPlatform) == TargetPlatform.android &&
        state == AppLifecycleState.inactive);
