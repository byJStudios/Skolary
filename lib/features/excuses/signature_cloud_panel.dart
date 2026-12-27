import 'signature_vault_codec.dart';

import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../core/excuse_strings.dart';
import 'signature_cloud_sync.dart';
import 'signature_sync_controller.dart';

class SignatureCloudPanel extends StatelessWidget {
  const SignatureCloudPanel({
    super.key,
    required this.controller,
    required this.language,
  });
  final SignatureSyncController controller;
  final String language;
  String _t(ExcuseMessage message) => ExcuseStrings(language)(message);

  Future<void> _connect(BuildContext context) async {
    final result =
        await showDialog<({String password, bool remember, bool create})>(
          context: context,
          builder: (_) => _SignatureUnlockDialog(language: language),
        );
    if (result == null || !context.mounted) return;
    await controller.connect(
      result.password,
      remember: result.remember,
      interactive: true,
      allowCreate: result.create,
    );
  }

  Future<void> _resolve(
    BuildContext context,
    SignatureSyncConflict conflict,
  ) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_t(ExcuseMessage.signatureCloudConflict)),
        content: SizedBox(
          width: 560,
          height: 420,
          child: ListView(
            children: [
              Text(_t(ExcuseMessage.signatureCloudConflictHint)),
              const SizedBox(height: 12),
              for (final item in [
                (
                  _t(ExcuseMessage.signatureCloudUseLocal),
                  conflict.local.snapshot,
                ),
                (_t(ExcuseMessage.signatureCloudUseCloud), conflict.remote),
              ]) ...[
                Text(
                  '${item.$1} · ${item.$2.count}/${SignatureVaultCodec.capacity}',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
                for (final entry in item.$2.entries.entries)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(entry.key),
                        Container(
                          height: 52,
                          color: Colors.white,
                          child: Image.memory(
                            base64Decode(entry.value),
                            fit: BoxFit.contain,
                            errorBuilder: (_, _, _) =>
                                const Icon(Icons.broken_image),
                          ),
                        ),
                      ],
                    ),
                  ),
                const Divider(),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(_t(ExcuseMessage.cancel)),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(_t(ExcuseMessage.signatureCloudUseLocal)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(_t(ExcuseMessage.signatureCloudUseCloud)),
          ),
        ],
      ),
    );
    if (result != null && context.mounted) {
      await controller.resolve(conflict, useCloud: result);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final status = switch (controller.status) {
        SignatureSyncStatus.locked => ExcuseMessage.signatureCloudConnect,
        SignatureSyncStatus.syncing => ExcuseMessage.signatureCloudSyncing,
        SignatureSyncStatus.ready => ExcuseMessage.signatureCloudReady,
        SignatureSyncStatus.conflict => ExcuseMessage.signatureCloudConflict,
        SignatureSyncStatus.failed => ExcuseMessage.signatureCloudFailed,
      };
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _t(ExcuseMessage.signatureCloudTitle),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          Text(_t(ExcuseMessage.signatureCloudHint)),
          const SizedBox(height: 8),
          if (controller.status != SignatureSyncStatus.locked) Text(_t(status)),
          if (controller.busy) const LinearProgressIndicator(),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!controller.unlocked)
                FilledButton.icon(
                  onPressed: controller.busy ? null : () => _connect(context),
                  icon: const Icon(Icons.cloud_outlined),
                  label: Text(_t(ExcuseMessage.signatureCloudConnect)),
                ),
              if (controller.unlocked) ...[
                OutlinedButton.icon(
                  onPressed: controller.busy ? null : controller.syncNow,
                  icon: const Icon(Icons.sync),
                  label: Text(_t(ExcuseMessage.signatureCloudRefresh)),
                ),
                if (controller.conflict != null)
                  FilledButton(
                    onPressed: controller.busy
                        ? null
                        : () => _resolve(context, controller.conflict!),
                    child: Text(_t(ExcuseMessage.signatureCloudConflict)),
                  ),
                TextButton(
                  onPressed: controller.busy ? null : controller.disconnect,
                  child: Text(_t(ExcuseMessage.signatureCloudDisconnect)),
                ),
              ],
            ],
          ),
        ],
      );
    },
  );
}

class _SignatureUnlockDialog extends StatefulWidget {
  const _SignatureUnlockDialog({required this.language});
  final String language;
  @override
  State<_SignatureUnlockDialog> createState() => _SignatureUnlockDialogState();
}

class _SignatureUnlockDialogState extends State<_SignatureUnlockDialog> {
  final _password = TextEditingController(), _repeat = TextEditingController();
  bool _remember = false, _create = false;
  String _t(ExcuseMessage message) => ExcuseStrings(widget.language)(message);
  bool get _valid =>
      _password.text.runes.length >= 12 &&
      (!_create || _password.text == _repeat.text);
  @override
  void dispose() {
    _password.dispose();
    _repeat.dispose();
    super.dispose();
  }

  Widget _field(TextEditingController c, String label) => TextField(
    controller: c,
    obscureText: true,
    autocorrect: false,
    enableSuggestions: false,
    maxLength: 256,
    onChanged: (_) => setState(() {}),
    decoration: InputDecoration(labelText: label),
  );
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_t(ExcuseMessage.signatureCloudConnect)),
    content: SingleChildScrollView(
      child: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_t(ExcuseMessage.signatureCloudHint)),
            const SizedBox(height: 8),
            CheckboxListTile(
              value: _create,
              onChanged: (value) => setState(() => _create = value ?? false),
              title: Text(_t(ExcuseMessage.signatureCloudCreate)),
              contentPadding: EdgeInsets.zero,
            ),
            _field(_password, _t(ExcuseMessage.signatureCloudPassword)),
            if (_create)
              _field(_repeat, _t(ExcuseMessage.signatureCloudPassword)),
            CheckboxListTile(
              value: _remember,
              onChanged: (value) => setState(() => _remember = value ?? false),
              title: Text(_t(ExcuseMessage.signatureCloudRemember)),
              contentPadding: EdgeInsets.zero,
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_t(ExcuseMessage.cancel)),
      ),
      FilledButton(
        onPressed: _valid
            ? () => Navigator.pop(context, (
                password: _password.text,
                remember: _remember,
                create: _create,
              ))
            : null,
        child: Text(
          _t(
            _create
                ? ExcuseMessage.signatureCloudCreate
                : ExcuseMessage.signatureCloudUnlock,
          ),
        ),
      ),
    ],
  );
}
