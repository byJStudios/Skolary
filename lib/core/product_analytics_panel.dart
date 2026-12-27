// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'package:material_ui/material_ui.dart';

import 'product_analytics.dart';
import 'diagnostic_copy.dart';

class ProductAnalyticsPanel extends StatelessWidget {
  const ProductAnalyticsPanel({
    super.key,
    required this.summary,
    this.language = 'de',
  });
  final String language;
  final ProductAnalyticsSummary summary;
  int count(ProductMetric metric) => summary.counts[metric] ?? 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final errors =
        count(ProductMetric.syncError) + count(ProductMetric.updateError);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Product Analytics', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 4),
        Text(
          'Letzte ${summary.days} UTC-Kalendertage · Installationen',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, c) {
            final cols = c.maxWidth >= 680 ? 4 : 2;
            final width = (c.maxWidth - (cols - 1) * 8) / cols;
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (label, value, icon) in <(String, String, IconData)>[
                  (
                    'Aktive Nutzer',
                    summary.activeAccounts?.toString() ?? '–',
                    Icons.people_outline,
                  ),
                  (
                    'Aktive Installationen',
                    '${summary.installations}',
                    Icons.devices,
                  ),
                  (
                    'App-Öffnungen',
                    '${count(ProductMetric.opens)}',
                    Icons.open_in_new,
                  ),
                  ('Fehler', '$errors', Icons.error_outline),
                ])
                  SizedBox(
                    width: width,
                    child: Card(
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              icon,
                              size: 18,
                              color: label == 'Fehler' && errors > 0
                                  ? theme.colorScheme.error
                                  : theme.colorScheme.primary,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              value,
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(label, style: theme.textTheme.bodySmall),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        if (summary.daily.isNotEmpty) ...[
          const SizedBox(height: 12),
          _AnalyticsCard(
            title: 'Aktivitätsverlauf',
            child: _Timeline(points: summary.daily, language: language),
          ),
        ],
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, c) {
            final usage = _AnalyticsCard(
              title: 'Funktionsnutzung',
              child: _Bars(
                rows: [
                  ('Kalender', count(ProductMetric.calendar)),
                  ('Noten', count(ProductMetric.grades)),
                  ('Fehlzeiten', count(ProductMetric.absences)),
                ],
              ),
            );
            final platforms = _AnalyticsCard(
              title: 'Plattformen',
              child: _Bars(
                rows: [
                  for (final p in ['android', 'windows', 'web'])
                    (
                      switch (p) {
                        'android' => 'Android',
                        'windows' => 'Windows',
                        _ => 'PWA',
                      },
                      summary.platforms
                          .where((r) => r.label == p)
                          .fold<int>(0, (n, r) => n + r.installations),
                    ),
                ],
              ),
            );
            if (c.maxWidth >= 650) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: usage),
                  const SizedBox(width: 12),
                  Expanded(child: platforms),
                ],
              );
            }
            return Column(
              children: [usage, const SizedBox(height: 12), platforms],
            );
          },
        ),
        const SizedBox(height: 12),
        _AnalyticsCard(
          title: 'Synchronisation & Updates',
          child: Column(
            children: [
              _ResultRow(
                label: 'Schuldaten-Sync',
                ok: count(ProductMetric.syncOk),
                errors: count(ProductMetric.syncError),
              ),
              const Divider(),
              _ResultRow(
                label: 'Update-Prüfung',
                ok: count(ProductMetric.updateOk),
                errors: count(ProductMetric.updateError),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _AnalyticsCard(
          title: 'Gemeldete Builds',
          child: _BuildDistribution(summary: summary),
        ),
      ],
    );
  }
}

class _BuildDistribution extends StatefulWidget {
  const _BuildDistribution({required this.summary});
  final ProductAnalyticsSummary summary;
  @override
  State<_BuildDistribution> createState() => _BuildDistributionState();
}

class _BuildDistributionState extends State<_BuildDistribution> {
  bool history = false;
  @override
  Widget build(BuildContext context) {
    final summary = widget.summary;
    final historical = history || summary.currentBuilds == null;
    final rows = historical ? summary.builds : summary.currentBuilds!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (summary.currentBuilds != null)
          Wrap(
            spacing: 8,
            children: [
              for (final old in [false, true])
                ChoiceChip(
                  label: Text(old ? 'Historisch' : 'Aktuell'),
                  selected: history == old,
                  onSelected: (_) => setState(() => history = old),
                ),
            ],
          ),
        if (rows.isEmpty)
          const Text('Keine Meldungen im Zeitraum.')
        else
          _Bars(
            rows: [
              for (final row in rows) ('b${row.label}', row.installations),
            ],
          ),
        if (historical && summary.otherBuilds > 0)
          Text('Weitere Builds: ${summary.otherBuilds}'),
        const SizedBox(height: 4),
        Text(
          historical
              ? 'Installationen können mehrere Builds gemeldet haben.'
              : 'Zuletzt gemeldeter Build je Installation im Zeitraum.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _AnalyticsCard extends StatelessWidget {
  const _AnalyticsCard({required this.title, required this.child});
  final String title;
  final Widget child;
  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          child,
        ],
      ),
    ),
  );
}

class _Bars extends StatelessWidget {
  const _Bars({required this.rows});
  final List<(String, int)> rows;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final max = rows.fold<int>(1, (n, r) => r.$2 > n ? r.$2 : n);
    return Column(
      children: [
        for (final (label, value) in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(child: Text(label)),
                    Text('$value', style: theme.textTheme.labelLarge),
                  ],
                ),
                const SizedBox(height: 5),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    minHeight: 6,
                    value: value / max,
                    backgroundColor: theme.colorScheme.surfaceContainerHighest,
                    semanticsLabel: label,
                    semanticsValue: '$value',
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({
    required this.label,
    required this.ok,
    required this.errors,
  });
  final String label;
  final int ok, errors;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(label)),
      const Icon(Icons.check_circle_outline, size: 16),
      const SizedBox(width: 4),
      Text('$ok'),
      const SizedBox(width: 14),
      Icon(
        Icons.error_outline,
        size: 16,
        color: errors > 0
            ? Theme.of(context).colorScheme.error
            : Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      const SizedBox(width: 4),
      Text('$errors'),
    ],
  );
}

class _Timeline extends StatefulWidget {
  const _Timeline({required this.points, required this.language});
  final String language;
  final List<ProductAnalyticsPoint> points;
  @override
  State<_Timeline> createState() => _TimelineState();
}

class _TimelineState extends State<_Timeline> {
  int metric = 0;
  List<String> get labels => switch (widget.language) {
    'de' => [
      'Nutzer',
      'Öffnungen',
      'Installationen',
      'Synchronisation',
      'Updates',
      'Fehler',
      'Kalender',
      'Noten',
      'Fehlzeiten',
      'Keine Daten',
      'Balken antippen, um den Wert oben anzuzeigen',
    ],
    'ru' => [
      'Пользователи',
      'Запуски',
      'Установки',
      'Синхронизация',
      'Обновления',
      'Ошибки',
      'Календарь',
      'Оценки',
      'Пропуски',
      'Нет данных',
      'Нажмите на столбец для подробностей',
    ],
    'uk' => [
      'Користувачі',
      'Відкриття',
      'Встановлення',
      'Синхронізація',
      'Оновлення',
      'Помилки',
      'Календар',
      'Оцінки',
      'Пропуски',
      'Немає даних',
      'Натисніть стовпчик для деталей',
    ],
    'tr' => [
      'Kullanıcılar',
      'Açılışlar',
      'Kurulumlar',
      'Eşitleme',
      'Güncellemeler',
      'Hatalar',
      'Takvim',
      'Notlar',
      'Devamsızlık',
      'Veri yok',
      'Ayrıntılar için sütuna dokunun',
    ],
    'pl' => [
      'Użytkownicy',
      'Otwarcia',
      'Instalacje',
      'Synchronizacja',
      'Aktualizacje',
      'Błędy',
      'Kalendarz',
      'Oceny',
      'Nieobecności',
      'Brak danych',
      'Dotknij słupka, aby zobaczyć szczegóły',
    ],
    'lb' => [
      'Benotzer',
      'Ouverturen',
      'Installatiounen',
      'Synchronisatioun',
      'Aktualiséierungen',
      'Feeler',
      'Kalenner',
      'Notten',
      'Absencen',
      'Keng Donnéeën',
      'Fir Detailer op d’Sträif tippen',
    ],
    _ => [
      'Users',
      'Opens',
      'Installations',
      'Sync',
      'Updates',
      'Errors',
      'Calendar',
      'Grades',
      'Absences',
      'No data',
      'Tap a bar for details',
    ],
  };
  int valueOf(ProductAnalyticsPoint point) {
    int count(ProductMetric m) => point.metrics?[m] ?? 0;
    return switch (metric) {
      0 => point.users,
      1 => point.opens,
      2 => point.installations ?? 0,
      3 => count(ProductMetric.syncOk) + count(ProductMetric.syncError),
      4 => count(ProductMetric.updateOk) + count(ProductMetric.updateError),
      5 => count(ProductMetric.syncError) + count(ProductMetric.updateError),
      6 => count(ProductMetric.calendar),
      7 => count(ProductMetric.grades),
      8 => count(ProductMetric.absences),
      _ => point.firstSeen ?? 0,
    };
  }

  String metricLabel(int i) => i == 9
      ? switch (widget.language) {
          'de' => 'Neu erfasst',
          'tr' => 'İlk kayıt',
          'pl' => 'Pierwsza rejestracja',
          'lb' => 'Nei erfaasst',
          'uk' => 'Вперше',
          'ru' => 'Впервые',
          _ => 'First seen',
        }
      : labels[i];
  int? _selected;
  @override
  void didUpdateWidget(covariant _Timeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.points != widget.points) {
      _selected = null;
      if (widget.points.first.installations == null && metric > 1 ||
          widget.points.first.firstSeen == null && metric == 9) {
        metric = 0;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), points = widget.points;
    final values = [for (final p in points) valueOf(p)];
    final max = values.fold<int>(1, (n, v) => v > n ? v : n);
    final valid = [
      for (final p in points)
        if (p.users > 0) valueOf(p),
    ];
    final last = points.lastIndexWhere((p) => p.users > 0);
    final index = _selected ?? (last < 0 ? points.length - 1 : last);
    final selected = points[index];
    String detail(ProductAnalyticsPoint p) => [
      _activityDay(p.day),
      if (p.span > 1) '– ${_activityDay(p.day + p.span - 1)}',
      'UTC · ${metricLabel(metric)} · ${p.users == 0 ? labels[9] : valueOf(p)}',
    ].join(' ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AnalyticsChoices(
          children: [
            for (
              var i = 0;
              i <
                  (points.first.installations == null
                      ? 2
                      : points.first.firstSeen == null
                      ? 9
                      : 10);
              i++
            )
              ChoiceChip(
                label: Text(metricLabel(i)),
                selected: metric == i,
                onSelected: (_) => setState(() => metric = i),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          points.first.span > 7 ||
                  points.last.span > 7 ||
                  points.any((p) => p.span > 7)
              ? 'Monatlich · UTC'
              : points.first.span > 1
              ? 'Wöchentlich · UTC'
              : 'Täglich · UTC',
          style: theme.textTheme.bodySmall,
        ),
        if (metric == 9)
          const Text(
            'Erste Meldung einer Installation im noch gespeicherten Datenbestand.',
          ),
        if (valid.isNotEmpty)
          Text(
            'Ø ${(valid.reduce((a, b) => a + b) / valid.length).toStringAsFixed(1)} · Max. ${valid.reduce((a, b) => a > b ? a : b)} · Zuletzt ${valid.last}',
          ),
        Text(
          detail(selected),
          key: const ValueKey('bar-details'),
          style: theme.textTheme.labelLarge,
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, c) => GestureDetector(
            key: const ValueKey('analytics-bars'),
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) {
              final position = (d.localPosition.dx / c.maxWidth * points.length)
                  .floor()
                  .clamp(0, points.length - 1);
              setState(() => _selected = position);
            },
            child: Semantics(
              label: '${metricLabel(metric)} · $max',
              child: SizedBox(
                height: 112,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final (i, value) in values.indexed)
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: points.length <= 30 ? 2 : 0.5,
                          ),
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: Container(
                              height: points[i].users == 0
                                  ? 0
                                  : value == 0
                                  ? 2
                                  : ((104 * value / max).clamp(
                                      2,
                                      104,
                                    )).toDouble(),
                              decoration: BoxDecoration(
                                color: i == index
                                    ? theme.colorScheme.primary
                                    : theme.colorScheme.primary.withValues(
                                        alpha: value == 0 ? 0.12 : 0.48,
                                      ),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Text(
              _activityDay(points.first.day),
              style: theme.textTheme.bodySmall,
            ),
            const Spacer(),
            Text(
              _activityDay(points.last.day + points.last.span - 1),
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
        Text('UTC · ${labels[10]}', style: theme.textTheme.bodySmall),
      ],
    );
  }
}

/// Exact model alias only; never infer a device owner or hostname.
String productDeviceDisplayName(String? model, ProductPlatform platform) {
  if (model == null) {
    return switch (platform) {
      ProductPlatform.android => 'Android',
      ProductPlatform.windows => 'Windows',
      ProductPlatform.web => 'PWA',
    };
  }
  final canonical = model.trim().toUpperCase();
  if (platform == ProductPlatform.windows &&
      windowsProductLabel(model) == 'Windows-PC') {
    return 'Windows-PC';
  }
  const names = {
    'SAMSUNG SM-S938B': 'Galaxy S25 Ultra',
    'SAMSUNG SM-F956B': 'Galaxy Z Fold6',
    'SAMSUNG SM-X920': 'Galaxy Tab S10 Ultra (Wi-Fi)',
    'SAMSUNG SM-X926B': 'Galaxy Tab S10 Ultra (5G)',
  };
  if (platform == ProductPlatform.web) {
    final parts = model.split(' / ');
    if (parts.last == 'Installed') {
      return '${parts.take(parts.length - 1).join(' / ')} · Installiert';
    }
    if (parts.last == 'Tab') {
      return '${parts.take(parts.length - 1).join(' / ')} · Browser-Tab';
    }
  }
  return names[canonical] ?? model;
}

IconData productDeviceIcon(String? model, ProductPlatform platform) {
  final canonical = model?.toUpperCase() ?? '';
  return switch (platform) {
    ProductPlatform.android =>
      canonical.startsWith('SAMSUNG SM-X')
          ? Icons.tablet_android
          : Icons.smartphone,
    ProductPlatform.windows => Icons.computer,
    ProductPlatform.web =>
      canonical.contains('IPADOS')
          ? Icons.tablet_mac
          : canonical.contains('IPHONE') || canonical.contains('IPOD')
          ? Icons.phone_iphone
          : canonical.contains('WINDOWS') ||
                canonical.contains('MACOS') ||
                canonical.contains('LINUX')
          ? Icons.computer
          : Icons.language,
  };
}

typedef ProductAccountDetails = ({
  String? name,
  List<ProductAnalyticsDevice> devices,
});

class ProductAnalyticsAccountsPanel extends StatelessWidget {
  const ProductAnalyticsAccountsPanel({
    super.key,
    required this.accounts,
    this.language = 'de',
    required this.load,
    this.days = 7,
  });
  final List<ProductAnalyticsAccount> accounts;
  final String language;
  final int days;
  final Future<ProductAccountDetails> Function(ProductAnalyticsAccount) load;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 16),
      Text('Nutzer und Geräte', style: Theme.of(context).textTheme.titleLarge),
      Text(
        '${accounts.length} ${accounts.length == 1 ? 'aktiver Nutzer' : 'aktive Nutzer'} · $days UTC-Kalendertage',
      ),
      if (accounts.isEmpty) const Text('Keine Nutzermeldungen im Zeitraum.'),
      for (final account in accounts) ...[
        const SizedBox(height: 10),
        _ProductAccountTile(
          key: ValueKey(account.oid),
          account: account,
          language: language,
          load: load,
        ),
      ],
    ],
  );
}

String _activityDay(int day) {
  final date = DateTime.fromMillisecondsSinceEpoch(
    day * Duration.millisecondsPerDay,
    isUtc: true,
  );
  return '${date.day.toString().padLeft(2, '0')}.${date.month.toString().padLeft(2, '0')}.${date.year}';
}

String _channelLabel(ProductChannel? channel) => switch (channel) {
  ProductChannel.owner => 'Owner OTA',
  ProductChannel.public => 'Public OTA',
  ProductChannel.windows => 'Windows',
  ProductChannel.pwa => 'PWA',
  ProductChannel.local => 'Lokal',
  null => 'Kanal unbekannt',
};

class _ProductAccountTile extends StatefulWidget {
  const _ProductAccountTile({
    super.key,
    required this.account,
    required this.language,
    required this.load,
  });
  final ProductAnalyticsAccount account;
  final String language;
  final Future<ProductAccountDetails> Function(ProductAnalyticsAccount) load;
  @override
  State<_ProductAccountTile> createState() => _ProductAccountTileState();
}

class _ProductAccountTileState extends State<_ProductAccountTile> {
  Future<ProductAccountDetails>? _details;
  void _reload() {
    final pending = widget.load(widget.account);
    setState(() {
      _details = pending;
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<ProductAccountDetails>(
    future: _details,
    builder: (context, snapshot) {
      final account = widget.account;
      final data = snapshot.data;
      return Card(
        margin: EdgeInsets.zero,
        child: ExpansionTile(
          shape: const Border(),
          collapsedShape: const Border(),
          title: Text(data?.name ?? account.email),
          subtitle: Text(
            [
              if (data?.name != null) account.email,
              '${account.installations} ${account.installations == 1 ? 'Installation' : 'Installationen'} · ${account.opens} ${account.opens == 1 ? 'Öffnung' : 'Öffnungen'}',
              'Letzter Aktivitätstag: ${_activityDay(account.lastDay)} UTC',
            ].join('\n'),
          ),
          onExpansionChanged: (expanded) {
            if (expanded) {
              _reload();
            }
          },
          tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          children: [
            if (snapshot.connectionState == ConnectionState.waiting)
              const LinearProgressIndicator(),
            if (snapshot.hasError) ...[
              const Text('Gerätedetails nicht verfügbar.'),
              TextButton(
                onPressed: _reload,
                child: const Text('Erneut versuchen'),
              ),
            ],
            if (data != null) ...[
              if (data.devices.isEmpty) const Text('Keine Geräte im Zeitraum.'),
              for (final (index, device) in data.devices.indexed)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            productDeviceIcon(device.device, device.platform),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${index + 1}. ${productDeviceDisplayName(device.device, device.platform)}',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                        ],
                      ),
                      if (device.platform != ProductPlatform.windows &&
                          device.device != null &&
                          productDeviceDisplayName(
                                device.device,
                                device.platform,
                              ) !=
                              device.device)
                        Text(
                          device.device!,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      Text(
                        '${_channelLabel(device.channel)} · Build b${device.build}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      Text(
                        'Letzter Aktivitätstag: ${_activityDay(device.lastDay)} UTC',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      _DeviceMetrics(device: device),
                      DeviceDiagnosticsPanel(
                        device: device,
                        language: widget.language,
                      ),
                      const SizedBox(height: 6),
                      if (index < data.devices.length - 1) const Divider(),
                    ],
                  ),
                ),
            ],
          ],
        ),
      );
    },
  );
}

class _DeviceMetrics extends StatelessWidget {
  const _DeviceMetrics({required this.device});
  final ProductAnalyticsDevice device;
  @override
  Widget build(BuildContext context) {
    int n(ProductMetric metric) => device.counts[metric] ?? 0;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 14,
          runSpacing: 4,
          children: [
            for (final (label, metric) in <(String, ProductMetric)>[
              ('Öffnungen', ProductMetric.opens),
              ('Kalender', ProductMetric.calendar),
              ('Noten', ProductMetric.grades),
              ('Fehlzeiten', ProductMetric.absences),
            ])
              Text('$label: ${n(metric)}', style: theme.textTheme.bodySmall),
          ],
        ),
        const SizedBox(height: 6),
        _ResultRow(
          label: 'Sync',
          ok: n(ProductMetric.syncOk),
          errors: n(ProductMetric.syncError),
        ),
        _ResultRow(
          label: 'Updates',
          ok: n(ProductMetric.updateOk),
          errors: n(ProductMetric.updateError),
        ),
      ],
    );
  }
}

class DeviceDiagnosticsPanel extends StatelessWidget {
  const DeviceDiagnosticsPanel({
    super.key,
    required this.device,
    required this.language,
  });
  final ProductAnalyticsDevice device;
  final String language;

  @override
  Widget build(BuildContext context) {
    final t = DiagnosticCopy(language);
    final d = device.diagnostics;
    final web = device.platform == ProductPlatform.web;
    final windows = device.platform == ProductPlatform.windows;
    final theme = Theme.of(context).textTheme;
    String resolution(String w, String h) => d[w] != null && d[h] != null
        ? '${d[w]} × ${d[h]}'
        : t(DiagnosticMessage.unknown);
    String flag(String key) => switch (d[key]) {
      true => t(DiagnosticMessage.yes),
      false => t(DiagnosticMessage.no),
      _ => t(DiagnosticMessage.unknown),
    };
    final width = d['width'] as int?, height = d['height'] as int?;
    final groups = <String, List<String>>{
      t(DiagnosticMessage.device): [
        if (web)
          t(DiagnosticMessage.estimate)
        else if (d['manufacturer'] == null && d['product'] == null)
          device.device ?? t(DiagnosticMessage.unknown),
        for (final key in ['manufacturer', 'product'])
          if (d[key] != null &&
              (!windows ||
                  windowsProductLabel(d[key].toString()) != 'Windows-PC'))
            '${d[key]}',
        if (windows && d['scale100'] is int)
          'DPI: ${((d['scale100'] as int) * 96 / 100).round()} (logisch)',
        if (web) 'Touch: ${flag('touch')}',
      ],
      t(DiagnosticMessage.os): [
        if (web)
          device.device ?? t(DiagnosticMessage.unknown)
        else if (windows)
          'Windows · Build ${d["os"] ?? t(DiagnosticMessage.unknown)}'
        else
          d['os']?.toString() ?? t(DiagnosticMessage.unknown),
        if (d['api'] != null) 'API ${d["api"]}',
        if (d['browserMajor'] != null)
          '${t(DiagnosticMessage.browser)} ${d["browserMajor"]}',
      ],
      t(DiagnosticMessage.hardware): [
        if (d['architecture'] != null) '${d["architecture"]}',
        if (!web) 'CPU / SoC: ${d["cpu"] ?? t(DiagnosticMessage.unknown)}',
        if (windows)
          '${t(DiagnosticMessage.gpu)}: ${d["gpu"] ?? t(DiagnosticMessage.unknown)}',
        if (web && d['cores'] != null)
          '${t(DiagnosticMessage.cores)}: ${d["cores"]}',
        if (d['ramMiB'] != null)
          'RAM: ${web ? "≈ " : ""}${((d["ramMiB"] as int) / 1024).toStringAsFixed(1)} GiB'
        else
          'RAM: ${t(DiagnosticMessage.unknown)}',
      ],
      t(DiagnosticMessage.display): [
        '${t(DiagnosticMessage.screen)}: ${resolution("screenWidth", "screenHeight")} ${web ? "CSS-px" : "px"}',
        '${t(DiagnosticMessage.window)}: ${resolution("width", "height")} ${t(DiagnosticMessage.logical)}',
        if (width != null && height != null && width != height)
          width > height
              ? t(DiagnosticMessage.wide)
              : t(DiagnosticMessage.tall),
        if (d['scale100'] != null)
          '${t(DiagnosticMessage.scale)}: ${(d["scale100"] as int) / 100}×',
        if (d['hz'] != null) '${d["hz"]} Hz',
        if (d['posture'] != null)
          d['posture'] == 'flat'
              ? t(DiagnosticMessage.flat)
              : t(DiagnosticMessage.folded),
      ],
      'Skolary': [
        '${d["version"] ?? t(DiagnosticMessage.unknown)} · b${device.build} · ${_channelLabel(device.channel)}',
        if (web) '${t(DiagnosticMessage.worker)}: ${flag("worker")}',
      ],
    };
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text(t(DiagnosticMessage.details)),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final group in groups.entries) ...[
          Text(group.key, style: theme.titleSmall),
          Text(group.value.join(' · '), style: theme.bodyMedium),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}

class AnalyticsChoices extends StatelessWidget {
  const AnalyticsChoices({super.key, required this.children});
  final List<ChoiceChip> children;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      if (bounds.maxWidth >= 560) {
        return Wrap(spacing: 6, runSpacing: 4, children: children);
      }
      final selected = children.indexWhere((item) => item.selected);
      return DropdownButton<int>(
        isExpanded: true,
        itemHeight: null,
        value: selected < 0 ? null : selected,
        items: [
          for (var i = 0; i < children.length; i++)
            DropdownMenuItem(
              value: i,
              enabled: children[i].onSelected != null,
              child: children[i].label,
            ),
        ],
        onChanged: children.every((item) => item.onSelected == null)
            ? null
            : (index) {
                if (index != null) children[index].onSelected?.call(true);
              },
      );
    },
  );
}
