import 'package:material_ui/material_ui.dart';

import '../../core/sync_strings.dart';

import '../../core/platform/browser_storage_status.dart';

class PrivateWebStoragePanel extends StatefulWidget {
  const PrivateWebStoragePanel({super.key, required this.language});
  final String language;

  @override
  State<PrivateWebStoragePanel> createState() => _PrivateWebStoragePanelState();
}

class _PrivateWebStoragePanelState extends State<PrivateWebStoragePanel> {
  BrowserStorageStatus? _status;
  bool _busy = false;
  bool _failed = false;
  SyncStrings get t => SyncStrings(widget.language);

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh({bool request = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final result = await (request
          ? BrowserStorageStatus.requestPersistence()
          : BrowserStorageStatus.inspect());
      if (mounted) setState(() => _status = result);
    } catch (_) {
      if (mounted) {
        setState(() {
          _status = null;
          _failed = true;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _size(int bytes) => bytes >= 1024 * 1024 * 1024
      ? '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GiB'
      : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final persistence = switch (status?.persisted) {
      true => t(SyncMessage.persistent),
      false => t(SyncMessage.evictable),
      null => t(SyncMessage.storageUnknown),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 36, thickness: 1),
        Text(
          t(SyncMessage.browserStorage),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Text(persistence),
        if (status?.usageBytes != null && status?.quotaBytes != null)
          Text(
            '${t(SyncMessage.originUsage)}'
            '${_size(status!.usageBytes!)} / ${_size(status.quotaBytes!)}',
          ),
        if (status != null)
          Text(status.online ? t(SyncMessage.online) : t(SyncMessage.offline)),
        const SizedBox(height: 6),
        Text(t(SyncMessage.storageWarning)),
        if (_failed) Text(t(SyncMessage.storageFailed)),
        if (status?.outcome == BrowserStorageOutcome.denied)
          Text(t(SyncMessage.storageDenied)),
        if (status?.outcome == BrowserStorageOutcome.error)
          Text(t(SyncMessage.storageRequestFailed)),
        if (status?.outcome == BrowserStorageOutcome.granted &&
            status?.persisted != true)
          Text(t(SyncMessage.storageUnconfirmed)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (status?.canRequest == true && status?.persisted != true)
              OutlinedButton.icon(
                onPressed: _busy ? null : () => _refresh(request: true),
                icon: const Icon(Icons.storage_outlined),
                label: Text(t(SyncMessage.requestPersistent)),
              ),
            TextButton.icon(
              onPressed: _busy ? null : () => _refresh(),
              icon: const Icon(Icons.refresh),
              label: Text(t(SyncMessage.refreshStatus)),
            ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(),
      ],
    );
  }
}
