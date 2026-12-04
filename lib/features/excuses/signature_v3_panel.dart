import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../core/excuse_strings.dart';
import 'signature_v3_controller.dart';
import 'signature_v3_sync.dart';

class SignatureV3Panel extends StatelessWidget {
  const SignatureV3Panel({
    super.key,
    required this.controller,
    required this.language,
  });
  final SignatureV3Controller controller;
  final String language;
  String _t(ExcuseMessage message) => ExcuseStrings(language)(message);
  Future<void> _review(BuildContext context, SignatureV3Review review) async {
    final localResult = review.resolution(useCloud: false);
    final cloudResult = review.resolution(useCloud: true);
    final choice = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_t(ExcuseMessage.signatureCloudConflict)),
        content: SizedBox(
          width: 560,
          height: 420,
          child: ListView(
            children: [
              Text(
                _t(
                  review.fullSetChoice
                      ? ExcuseMessage.signatureCloudConflictHint
                      : ExcuseMessage.signatureV3MergeHint,
                ),
              ),
              if (!review.fullSetChoice)
                Text(review.merge.conflicts.join(', ')),
              if (localResult == null || cloudResult == null)
                Text(_t(ExcuseMessage.signatureV3MergeCapacity)),
              const SizedBox(height: 12),
              for (final item in [
                (_t(ExcuseMessage.signatureCloudUseLocal), localResult),
                (_t(ExcuseMessage.signatureCloudUseCloud), cloudResult),
              ])
                if (item.$2 != null) ...[
                  Text(item.$1, style: Theme.of(ctx).textTheme.titleMedium),
                  for (final entry in item.$2!.entries.entries)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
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
            onPressed: localResult == null
                ? null
                : () => Navigator.pop(ctx, false),
            child: Text(_t(ExcuseMessage.signatureCloudUseLocal)),
          ),
          FilledButton(
            onPressed: cloudResult == null
                ? null
                : () => Navigator.pop(ctx, true),
            child: Text(_t(ExcuseMessage.signatureCloudUseCloud)),
          ),
        ],
      ),
    );
    if (choice != null && context.mounted) {
      await controller.resolve(review, useCloud: choice);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final status = switch (controller.status) {
        SignatureV3Status.syncing => ExcuseMessage.signatureCloudSyncing,
        SignatureV3Status.ready => ExcuseMessage.signatureCloudReady,
        SignatureV3Status.offline => ExcuseMessage.signatureCloudOffline,
        SignatureV3Status.conflict => ExcuseMessage.signatureCloudConflict,
      };
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.cloud_outlined),
              const SizedBox(width: 8),
              Expanded(child: Text(_t(status))),
              IconButton(
                onPressed: controller.busy ? null : controller.syncNow,
                icon: const Icon(Icons.sync),
                tooltip: _t(ExcuseMessage.signatureCloudRefresh),
              ),
            ],
          ),
          Text(_t(ExcuseMessage.signatureCloudAutomatic)),
          if (controller.busy) const LinearProgressIndicator(),
          if (controller.review != null)
            FilledButton(
              onPressed: controller.busy
                  ? null
                  : () => _review(context, controller.review!),
              child: Text(_t(ExcuseMessage.signatureCloudConflict)),
            ),
        ],
      );
    },
  );
}
