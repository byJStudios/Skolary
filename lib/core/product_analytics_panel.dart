// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'package:material_ui/material_ui.dart';

import 'product_analytics.dart';

class ProductAnalyticsPanel extends StatelessWidget {
  const ProductAnalyticsPanel({super.key, required this.summary});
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
            child: _Timeline(points: summary.daily),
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
          child: summary.builds.isEmpty
              ? const Text('Keine Meldungen im Zeitraum.')
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Bars(
                      rows: [
                        for (final row in summary.builds)
                          ('b${row.label}', row.installations),
                      ],
                    ),
                    if (summary.otherBuilds > 0)
                      Text('Weitere Builds: ${summary.otherBuilds}'),
                    const SizedBox(height: 4),
                    Text(
                      'Installationen können mehrere Builds gemeldet haben.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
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
  const _Timeline({required this.points});
  final List<ProductAnalyticsPoint> points;
  @override
  State<_Timeline> createState() => _TimelineState();
}

class _TimelineState extends State<_Timeline> {
  bool _users = true;
  int? _selected;
  @override
  void didUpdateWidget(covariant _Timeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.points != widget.points) _selected = null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), points = widget.points;
    final values = [for (final p in points) _users ? p.users : p.opens];
    final max = values.fold<int>(1, (n, v) => v > n ? v : n);
    final selected = points[_selected ?? points.length - 1];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          children: [
            ChoiceChip(
              label: const Text('Nutzer'),
              selected: _users,
              onSelected: (_) => setState(() => _users = true),
            ),
            ChoiceChip(
              label: const Text('Öffnungen'),
              selected: !_users,
              onSelected: (_) => setState(() => _users = false),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          '${_activityDay(selected.day)} · ${_users ? selected.users : selected.opens} ${_users ? 'Nutzer' : 'Öffnungen'}',
          style: theme.textTheme.labelLarge,
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, c) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => setState(
              () =>
                  _selected = (d.localPosition.dx / c.maxWidth * points.length)
                      .floor()
                      .clamp(0, points.length - 1),
            ),
            child: Semantics(
              label:
                  '${_users ? 'Nutzer' : 'Öffnungen'} pro Tag, ${points.length} Tage; Maximum $max',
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
                              height: value == 0
                                  ? 2
                                  : ((104 * value / max).clamp(
                                      2,
                                      104,
                                    )).toDouble(),
                              decoration: BoxDecoration(
                                color: i == (_selected ?? points.length - 1)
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
              _activityDay(points.last.day),
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
        Text(
          'Tageswerte (UTC) · Balken antippen für Details',
          style: theme.textTheme.bodySmall,
        ),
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
    required this.load,
    this.days = 7,
  });
  final List<ProductAnalyticsAccount> accounts;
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
    required this.load,
  });
  final ProductAnalyticsAccount account;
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
                      if (device.device != null &&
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
