import 'package:material_ui/material_ui.dart';

import '../../core/sync_strings.dart';

import '../../core/app_version.dart';

import '../../data/sync/private_web_receive_coordinator.dart';
import '../../data/sync/private_web_receive_service.dart';

class PrivateWebReceivePanel extends StatelessWidget {
  const PrivateWebReceivePanel({
    super.key,
    required this.center,
    required this.language,
    this.saveEnabled,
  });
  final Future<void> Function(bool)? saveEnabled;
  final PrivateWebReceiveCoordinator center;
  final String language;
  SyncStrings get t => SyncStrings(language);
  String statusLabel() {
    if (!center.enabled) {
      return t(
        JStudiosAppVersion.stableWebRelease
            ? SyncMessage.webSyncDisabled
            : SyncMessage.receiveDisabled,
      );
    }
    if (center.busy) return t(SyncMessage.badgeChecking);
    return switch (center.result?.status) {
      PrivateWebReceiveStatus.current => t(
        JStudiosAppVersion.stableWebRelease
            ? SyncMessage.nativeCurrent
            : SyncMessage.snapshotConfirmed,
      ),
      PrivateWebReceiveStatus.received => t(SyncMessage.cloudReceived),
      PrivateWebReceiveStatus.noCloud => t(SyncMessage.noCloud),
      PrivateWebReceiveStatus.localPending => t(
        JStudiosAppVersion.stableWebRelease
            ? SyncMessage.nativeAwaitUpload
            : SyncMessage.localPending,
      ),
      PrivateWebReceiveStatus.conflict => t(SyncMessage.receiveConflict),
      PrivateWebReceiveStatus.paused => t(
        JStudiosAppVersion.stableWebRelease
            ? SyncMessage.webSyncPaused
            : SyncMessage.receivePaused,
      ),
      PrivateWebReceiveStatus.authorizationRequired => t(
        SyncMessage.receiveAuth,
      ),
      PrivateWebReceiveStatus.blocked => t(
        center.result!.connectionInterrupted
            ? SyncMessage.nativeConnection
            : SyncMessage.receiveBlocked,
      ),
      null => t(SyncMessage.notChecked),
    };
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: center,
    builder: (context, _) {
      final status = center.result?.status;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t(
              JStudiosAppVersion.stableWebRelease
                  ? SyncMessage.webSyncTitle
                  : SyncMessage.receiveTitle,
            ),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            t(
              JStudiosAppVersion.stableWebRelease
                  ? SyncMessage.webSyncHint
                  : JStudiosAppVersion.privateWebSilentReceive
                  ? SyncMessage.silentHint
                  : SyncMessage.sessionHint,
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: center.enabled,
            onChanged: center.busy
                ? null
                : (value) async {
                    if (value) {
                      await center.enable();
                    } else {
                      center.disable();
                    }
                    try {
                      await saveEnabled?.call(center.enabled);
                    } catch (_) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              t(SyncMessage.receivePreferenceFailed),
                            ),
                          ),
                        );
                      }
                    }
                  },
            title: Text(
              t(
                JStudiosAppVersion.stableWebRelease
                    ? SyncMessage.webSyncAuto
                    : SyncMessage.enableReceive,
              ),
            ),
          ),
          if (center.busy) const LinearProgressIndicator(),
          Text(statusLabel()),
          if (center.enabled &&
              (JStudiosAppVersion.stableWebRelease ||
                  status == PrivateWebReceiveStatus.paused ||
                  status == PrivateWebReceiveStatus.blocked ||
                  status == PrivateWebReceiveStatus.authorizationRequired))
            OutlinedButton(
              onPressed: center.busy ? null : () => center.syncNow(),
              child: Text(
                t(
                  status == PrivateWebReceiveStatus.authorizationRequired
                      ? SyncMessage.recheckPermission
                      : JStudiosAppVersion.stableWebRelease
                      ? SyncMessage.syncNow
                      : SyncMessage.refreshStatus,
                ),
              ),
            ),
          if (JStudiosAppVersion.stableWebRelease &&
              !center.busy &&
              status == PrivateWebReceiveStatus.blocked) ...[
            if (center.result?.diagnosticCode case final String code)
              Text(code, style: Theme.of(context).textTheme.bodySmall),
            OutlinedButton(
              onPressed: () => center.syncNow(reconnect: true),
              child: Text(t(SyncMessage.connect)),
            ),
          ],
          const Divider(),
        ],
      );
    },
  );
}

/// Read-only status, not a claim that local edits have been uploaded.
class PrivateWebReceiveBadge extends StatelessWidget {
  const PrivateWebReceiveBadge({
    super.key,
    required this.center,
    required this.language,
    required this.onPressed,
  });
  final PrivateWebReceiveCoordinator center;
  final String language;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: center,
    builder: (context, _) {
      final t = SyncStrings(language);
      final (icon, text) = !center.enabled
          ? (
              Icons.cloud_off_outlined,
              t(
                JStudiosAppVersion.stableWebRelease
                    ? SyncMessage.webSyncDisabled
                    : SyncMessage.badgeOff,
              ),
            )
          : center.busy
          ? (Icons.sync, t(SyncMessage.badgeChecking))
          : switch (center.result?.status) {
              PrivateWebReceiveStatus.current ||
              PrivateWebReceiveStatus.received => (
                Icons.cloud_done_outlined,
                t(
                  JStudiosAppVersion.stableWebRelease
                      ? SyncMessage.nativeCurrent
                      : SyncMessage.badgeConfirmed,
                ),
              ),
              PrivateWebReceiveStatus.localPending => (
                Icons.cloud_upload_outlined,
                t(
                  JStudiosAppVersion.stableWebRelease
                      ? SyncMessage.nativeLocalPending
                      : SyncMessage.badgePending,
                ),
              ),
              PrivateWebReceiveStatus.conflict ||
              PrivateWebReceiveStatus.authorizationRequired ||
              PrivateWebReceiveStatus.blocked => (
                Icons.warning_amber_outlined,
                t(SyncMessage.badgeCheck),
              ),
              _ => (
                Icons.cloud_outlined,
                t(
                  JStudiosAppVersion.stableWebRelease
                      ? SyncMessage.nativeUnchecked
                      : SyncMessage.badgeReceive,
                ),
              ),
            };
      return IconButton(tooltip: text, onPressed: onPressed, icon: Icon(icon));
    },
  );
}

/// Explicit first-receive state on the overview, not a misleading empty cloud.
class PrivateWebReceiveNotice extends StatelessWidget {
  const PrivateWebReceiveNotice({
    super.key,
    required this.center,
    required this.language,
  });
  final PrivateWebReceiveCoordinator center;
  final String language;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: center,
    builder: (context, _) {
      if (!center.enabled) return const SizedBox.shrink();
      final status = center.result?.status;
      // Normal startup and background checks belong to the header badge.
      // Keep actionable authorization/conflict/local-only states visible.
      if (center.manualBusy) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(SyncStrings(language)(SyncMessage.badgeChecking)),
              const SizedBox(height: 8),
              const LinearProgressIndicator(),
            ],
          ),
        );
      }
      if (center.busy ||
          status == null ||
          status == PrivateWebReceiveStatus.paused ||
          status == PrivateWebReceiveStatus.current ||
          status == PrivateWebReceiveStatus.received ||
          status == PrivateWebReceiveStatus.noCloud) {
        return const SizedBox.shrink();
      }
      final t = SyncStrings(language);
      final auth = status == PrivateWebReceiveStatus.authorizationRequired;
      final text = auth
          ? (t(SyncMessage.noticeAuth))
          : status == PrivateWebReceiveStatus.conflict
          ? (t(SyncMessage.noticeConflict))
          : status == PrivateWebReceiveStatus.localPending
          ? (t(
              JStudiosAppVersion.stableWebRelease
                  ? SyncMessage.nativeAwaitUpload
                  : SyncMessage.noticePending,
            ))
          : (t(
              JStudiosAppVersion.stableWebRelease
                  ? SyncMessage.webSyncUnconfirmed
                  : SyncMessage.noticeUnconfirmed,
            ));
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(text),
            if (center.busy) const LinearProgressIndicator(),
            if (!center.busy &&
                (auth || status == PrivateWebReceiveStatus.blocked))
              OutlinedButton.icon(
                onPressed: () => center.syncNow(),
                icon: const Icon(Icons.cloud_sync_outlined),
                label: Text(
                  t(
                    auth
                        ? SyncMessage.connect
                        : JStudiosAppVersion.stableWebRelease
                        ? SyncMessage.syncNow
                        : SyncMessage.refreshStatus,
                  ),
                ),
              ),
            if (JStudiosAppVersion.stableWebRelease &&
                status == PrivateWebReceiveStatus.blocked) ...[
              if (center.result?.diagnosticCode case final String code)
                Text(code, style: Theme.of(context).textTheme.bodySmall),
              OutlinedButton(
                onPressed: () => center.syncNow(reconnect: true),
                child: Text(t(SyncMessage.connect)),
              ),
            ],
          ],
        ),
      );
    },
  );
}
