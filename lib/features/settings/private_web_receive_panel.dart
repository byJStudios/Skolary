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
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: center,
    builder: (context, _) {
      final status = center.result?.status;
      final text = switch (status) {
        PrivateWebReceiveStatus.current => t(SyncMessage.snapshotConfirmed),
        PrivateWebReceiveStatus.received => t(SyncMessage.cloudReceived),
        PrivateWebReceiveStatus.noCloud => t(SyncMessage.noCloud),
        PrivateWebReceiveStatus.localPending => t(SyncMessage.localPending),
        PrivateWebReceiveStatus.conflict => t(SyncMessage.receiveConflict),
        PrivateWebReceiveStatus.paused => t(SyncMessage.receivePaused),
        PrivateWebReceiveStatus.authorizationRequired => t(
          SyncMessage.receiveAuth,
        ),
        PrivateWebReceiveStatus.blocked => t(SyncMessage.receiveBlocked),
        null => t(SyncMessage.notChecked),
      };
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t(SyncMessage.receiveTitle),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            t(
              JStudiosAppVersion.privateWebSilentReceive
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
            title: Text(t(SyncMessage.enableReceive)),
          ),
          if (center.busy) const LinearProgressIndicator(),
          Text(center.enabled ? text : t(SyncMessage.receiveDisabled)),
          if (center.enabled &&
              (status == PrivateWebReceiveStatus.blocked ||
                  status == PrivateWebReceiveStatus.authorizationRequired))
            OutlinedButton(
              onPressed: center.busy
                  ? null
                  : () => center.check(interactive: true),
              child: Text(t(SyncMessage.recheckPermission)),
            ),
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
          ? (Icons.cloud_off_outlined, t(SyncMessage.badgeOff))
          : center.busy
          ? (Icons.sync, t(SyncMessage.badgeChecking))
          : switch (center.result?.status) {
              PrivateWebReceiveStatus.current ||
              PrivateWebReceiveStatus.received => (
                Icons.cloud_done_outlined,
                t(SyncMessage.badgeConfirmed),
              ),
              PrivateWebReceiveStatus.localPending => (
                Icons.cloud_upload_outlined,
                t(SyncMessage.badgePending),
              ),
              PrivateWebReceiveStatus.conflict ||
              PrivateWebReceiveStatus.authorizationRequired ||
              PrivateWebReceiveStatus.blocked => (
                Icons.warning_amber_outlined,
                t(SyncMessage.badgeCheck),
              ),
              _ => (Icons.cloud_outlined, t(SyncMessage.badgeReceive)),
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
      if (!center.busy &&
          (status == PrivateWebReceiveStatus.current ||
              status == PrivateWebReceiveStatus.received ||
              status == PrivateWebReceiveStatus.noCloud)) {
        return const SizedBox.shrink();
      }
      final t = SyncStrings(language);
      final auth = status == PrivateWebReceiveStatus.authorizationRequired;
      final text = center.busy
          ? (t(SyncMessage.noticeChecking))
          : auth
          ? (t(SyncMessage.noticeAuth))
          : status == PrivateWebReceiveStatus.conflict
          ? (t(SyncMessage.noticeConflict))
          : status == PrivateWebReceiveStatus.localPending
          ? (t(SyncMessage.noticePending))
          : (t(SyncMessage.noticeUnconfirmed));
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
                onPressed: () => center.check(interactive: true),
                icon: const Icon(Icons.cloud_sync_outlined),
                label: Text(t(SyncMessage.connect)),
              ),
          ],
        ),
      );
    },
  );
}
