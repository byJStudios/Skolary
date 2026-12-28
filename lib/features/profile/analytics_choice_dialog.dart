import 'package:material_ui/material_ui.dart';

import '../../core/product_analytics_choice.dart';
import '../../shared/l10n/analytics_strings.dart';

class AnalyticsChoiceDialog extends StatelessWidget {
  const AnalyticsChoiceDialog({
    super.key,
    required this.controller,
    required this.language,
  });
  final ProductAnalyticsChoiceController controller;
  final String language;
  static String label(String language) =>
      AnalyticsStrings(language)(AnalyticsMessage.label);

  static String statusLabel(String language, bool? enabled) =>
      AnalyticsStrings(language)(
        enabled == true
            ? AnalyticsMessage.enabled
            : enabled == false
            ? AnalyticsMessage.off
            : AnalyticsMessage.unavailable,
      );

  @override
  Widget build(BuildContext context) {
    final t = AnalyticsStrings(language);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final choice = controller.choice;
        final canEnable =
            !controller.busy &&
            !controller.unavailable &&
            !controller.pendingWithdrawal &&
            choice?.available == true &&
            choice?.enabled != true;
        return AlertDialog(
          title: Text(label(language)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ...AnalyticsDisclosure.paragraphs(language),
                if (controller.busy) const LinearProgressIndicator(),
                if (controller.pendingWithdrawal)
                  Text(t(AnalyticsMessage.withdrawalPendingLong))
                else if (controller.busy && choice == null)
                  Text(t(AnalyticsMessage.checkingLong))
                else if (controller.unavailable || choice == null)
                  Text(t(AnalyticsMessage.unavailableLong))
                else
                  Text(
                    choice.enabled
                        ? t(AnalyticsMessage.accountActive)
                        : t(AnalyticsMessage.accountOff),
                  ),
              ],
            ),
          ),
          actions: [
            if (controller.unavailable || controller.pendingWithdrawal)
              TextButton(
                onPressed: controller.busy ? null : controller.refresh,
                child: Text(t(AnalyticsMessage.retry)),
              ),
            if (choice?.enabled == true ||
                controller.unavailable ||
                controller.pendingWithdrawal)
              OutlinedButton(
                onPressed: controller.busy
                    ? null
                    : () => controller.change(false),
                child: Text(t(AnalyticsMessage.withdraw)),
              ),
            if (canEnable)
              OutlinedButton(
                onPressed: () => controller.change(true),
                child: Text(t(AnalyticsMessage.enable)),
              ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(t(AnalyticsMessage.close)),
            ),
          ],
        );
      },
    );
  }
}

abstract final class AnalyticsDisclosure {
  static List<Widget> paragraphs(String language) {
    final t = AnalyticsStrings(language);
    return [
      Text(t(AnalyticsMessage.summary)),
      const SizedBox(height: 8),
      Text(t(AnalyticsMessage.retention)),
      const SizedBox(height: 8),
      Text(t(AnalyticsMessage.optional)),
      ExpansionTile(
        key: const ValueKey('analytics-disclosure-details'),
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 8),
        title: Text(t(AnalyticsMessage.details)),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t(AnalyticsMessage.metrics)),
          const SizedBox(height: 8),
          Text(t(AnalyticsMessage.identity)),
          const SizedBox(height: 8),
          Text(t(AnalyticsMessage.withdrawalDetails)),
        ],
      ),
    ];
  }

  static Future<bool?> select(
    BuildContext context,
    String language, {
    bool? current,
    bool allowEnable = true,
  }) => showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(AnalyticsChoiceDialog.label(language)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: paragraphs(language),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(AnalyticsStrings(language)(AnalyticsMessage.disable)),
        ),
        TextButton(
          onPressed: allowEnable ? () => Navigator.pop(context, true) : null,
          child: Text(
            AnalyticsStrings(language)(
              current == true
                  ? AnalyticsMessage.keepEnabled
                  : AnalyticsMessage.enable,
            ),
          ),
        ),
      ],
    ),
  );
}

class AnalyticsSettingsTile extends StatelessWidget {
  const AnalyticsSettingsTile({
    super.key,
    required this.controller,
    required this.language,
  });
  final ProductAnalyticsChoiceController controller;
  final String language;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final choice = controller.choice;
      final enabled = choice?.enabled == true && !controller.pendingWithdrawal;
      return Column(
        children: [
          SwitchListTile(
            key: const ValueKey('about-analytics-switch'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.bar_chart_outlined),
            title: Text(AnalyticsChoiceDialog.label(language)),
            subtitle: Text(
              AnalyticsStrings(language)(
                controller.pendingWithdrawal
                    ? AnalyticsMessage.withdrawalPending
                    : controller.busy &&
                          (choice == null || controller.unavailable)
                    ? AnalyticsMessage.checking
                    : controller.unavailable || choice == null
                    ? AnalyticsMessage.unavailable
                    : enabled
                    ? AnalyticsMessage.enabled
                    : AnalyticsMessage.off,
              ),
            ),
            value: enabled,
            onChanged: controller.busy || controller.pendingWithdrawal
                ? null
                : (value) async {
                    if (!value) {
                      await controller.change(false, toggle: true);
                      return;
                    }
                    if (controller.unavailable || choice?.available != true) {
                      await controller.refresh();
                      return;
                    }
                    await controller.change(true, toggle: true);
                  },
          ),
          ExpansionTile(
            title: Text(AnalyticsStrings(language)(AnalyticsMessage.details)),
            children: [
              for (final message in [
                AnalyticsMessage.summary,
                AnalyticsMessage.retention,
                AnalyticsMessage.metrics,
                AnalyticsMessage.identity,
                AnalyticsMessage.withdrawalDetails,
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(AnalyticsStrings(language)(message)),
                ),
              if (choice?.revision != null)
                TextButton(
                  onPressed:
                      controller.busy ||
                          controller.pendingWithdrawal ||
                          controller.unavailable
                      ? null
                      : () => controller.change(false),
                  child: Text(switch (language) {
                    'de' => 'Freigabe widerrufen und Statistik löschen',
                    'lb' => 'Zoustëmmung zeréckzéien a Statistik läschen',
                    'ru' => 'Отозвать согласие и удалить статистику',
                    'pl' => 'Wycofaj zgodę i usuń statystyki',
                    'tr' => 'Onayı geri çek ve istatistikleri sil',
                    'uk' => 'Відкликати згоду й видалити статистику',
                    _ => 'Withdraw consent and delete analytics',
                  }),
                ),
            ],
          ),
          if (enabled &&
              !controller.detailsAllowed &&
              controller.noticeVersion == 2)
            TextButton(
              onPressed: controller.busy || controller.unavailable
                  ? null
                  : () async {
                      final revision = choice?.revision;
                      final agreed = await AnalyticsDisclosure.select(
                        context,
                        language,
                      );
                      if (context.mounted &&
                          agreed == true &&
                          controller.choice?.revision == revision) {
                        await controller.change(true, allowDetails: true);
                      }
                    },
              child: Text(switch (language) {
                'de' => 'Erweiterte Gerätedaten freigeben',
                'lb' => 'Erweidert Gerätedonnéeë fräiginn',
                'ru' => 'Разрешить расширенные данные об устройстве',
                'pl' => 'Zezwól na rozszerzone dane urządzenia',
                'tr' => 'Ayrıntılı cihaz verilerine izin ver',
                'uk' => 'Дозволити розширені дані про пристрій',
                _ => 'Allow extended device data',
              }),
            ),
        ],
      );
    },
  );
}
