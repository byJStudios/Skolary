import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_settings.dart';
import '../../core/app_strings.dart';
import '../../core/navigation_insets.dart';
import '../../shared/design/adaptive_glass.dart';
import '../../shared/design/glass_theme.dart';
import '../../shared/design/workspace_header.dart';
import 'flex_settings.dart';
import 'connected_row_radius.dart';

class SettingsCopy {
  const SettingsCopy(
    this.search,
    this.empty,
    this.theme,
    this.colors,
    this.layout,
    this.sync,
    this.update,
    this.signature,
    this.blur,
    this.analytics,
    this.licenses,
  );
  final String search,
      empty,
      theme,
      colors,
      layout,
      sync,
      update,
      signature,
      blur,
      analytics,
      licenses;
  static SettingsCopy forLanguage(String code) => switch (code) {
    'de' => const SettingsCopy(
      'Einstellungen suchen',
      'Keine passenden Einstellungen',
      'Erscheinungsbild',
      'Farben & Design',
      'Layout & Bedienung',
      'Synchronisation',
      'Aktualisierung Version',
      'Signatur Unterschrift Registrierung unterschreiben',
      'Transparenz Blur Glasstärke',
      'Nutzungsstatistik Analytics',
      'Lizenzen Danksagungen',
    ),
    'lb' => const SettingsCopy(
      'Astellunge sichen',
      'Keng passend Astellungen',
      'Ausgesinn',
      'Faarwen & Design',
      'Layout & Bedéngung',
      'Synchronisatioun',
      'Aktualiséierung Versioun',
      'Ënnerschrëft registréieren',
      'Transparenz Onschäerft',
      'Statistiken Analys',
      'Lizenzen Merci',
    ),
    'pl' => const SettingsCopy(
      'Szukaj w ustawieniach',
      'Brak pasujących ustawień',
      'Wygląd',
      'Kolory i styl',
      'Układ i obsługa',
      'Synchronizacja',
      'Aktualizacja wersja',
      'Podpis rejestracja',
      'Przezroczystość rozmycie',
      'Statystyki analityka',
      'Licencje podziękowania',
    ),
    'tr' => const SettingsCopy(
      'Ayarlarda ara',
      'Eşleşen ayar yok',
      'Görünüm',
      'Renkler ve tasarım',
      'Düzen ve kullanım',
      'Eşitleme',
      'Güncelleme sürüm',
      'İmza kayıt',
      'Saydamlık bulanıklık',
      'İstatistik analiz',
      'Lisanslar teşekkürler',
    ),
    'ru' => const SettingsCopy(
      'Поиск настроек',
      'Настройки не найдены',
      'Внешний вид',
      'Цвета и дизайн',
      'Макет и управление',
      'Синхронизация',
      'Обновление версия',
      'Подпись регистрация',
      'Прозрачность размытие',
      'Статистика аналитика',
      'Лицензии благодарности',
    ),
    'uk' => const SettingsCopy(
      'Пошук налаштувань',
      'Налаштувань не знайдено',
      'Зовнішній вигляд',
      'Кольори й дизайн',
      'Макет і керування',
      'Синхронізація',
      'Оновлення версія',
      'Підпис реєстрація',
      'Прозорість розмиття',
      'Статистика аналітика',
      'Ліцензії подяки',
    ),
    _ => const SettingsCopy(
      'Search settings',
      'No matching settings',
      'Theme',
      'Colors & design',
      'Layout & controls',
      'Synchronization',
      'Upgrade version',
      'Signature registration sign',
      'Transparency blur',
      'Usage statistics analytics',
      'Licenses acknowledgements',
    ),
  };
}

class SettingsEntry {
  const SettingsEntry(
    this.id,
    this.title,
    this.icon,
    this.summary,
    this.controls, {
    this.appearance = false,
    this.terms = const [],
  });
  final String id, title, summary;
  final IconData icon;
  final List<Widget> controls;
  final bool appearance;
  final List<String> terms;

  static String normalize(String text) => text
      .toLowerCase()
      .replaceAll('ß', 'ss')
      .replaceAll('ı', 'i')
      .replaceAll('\u0307', '')
      .replaceAll('ä', 'a')
      .replaceAll('ü', 'u')
      .replaceAll('ö', 'o');
  bool matches(String query, String parent) {
    final index = normalize(
      [if (appearance) parent, title, summary, ...terms].join(' '),
    );
    return normalize(query).split(RegExp(r'\s+')).every(index.contains);
  }
}

class SettingsBrowser extends StatefulWidget {
  const SettingsBrowser({
    super.key,
    required this.settings,
    required this.texts,
    required this.entries,
  });
  final AppSettingsController settings;
  final AppStrings texts;
  final List<SettingsEntry> entries;
  @override
  State<SettingsBrowser> createState() => _SettingsBrowserState();
}

class _SettingsBrowserState extends State<SettingsBrowser> {
  final search = TextEditingController();
  final pageFocus = FocusNode(skipTraversal: true);
  final history = <({String id, LocalHistoryEntry entry})>[];
  final bucket = PageStorageBucket();
  AppSettingsController get settings => widget.settings;
  bool get oled => settings.themeMode == AppThemeMode.oled;
  String get query => search.text.trim();
  String get current => history.isEmpty ? 'root' : history.last.id;

  ModalRoute<dynamic>? owner;

  bool returning = false;

  bool splitActive = false;
  void open(String id) {
    if (id == current && id != 'root') return;
    if (id != 'root') pageFocus.requestFocus();
    if (splitActive &&
        current != 'root' &&
        id != 'root' &&
        widget.entries.any((item) => !item.appearance && item.id == id) &&
        widget.entries.any((item) => !item.appearance && item.id == current)) {
      returning = false;
      setState(() => history.last = (id: id, entry: history.last.entry));
      return;
    }
    late final LocalHistoryEntry entry;
    entry = LocalHistoryEntry(
      impliesAppBarDismissal: false,
      onRemove: () {
        if (!mounted) return;
        setState(() {
          if (id == 'root') search.clear();
          returning = true;
          history.removeWhere((item) => item.entry == entry);
        });
      },
    );
    owner = ModalRoute.of(context)!;
    owner!.addLocalHistoryEntry(entry);
    returning = false;
    setState(() => history.add((id: id, entry: entry)));
  }

  void back() {
    if (history.isNotEmpty) history.last.entry.remove();
  }

  @override
  void dispose() {
    // A module switch can dispose the panel while its route is rebuilding.
    final stale = history.toList();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (owner?.isActive != true) return;
      for (final item in stale.reversed) {
        item.entry.remove();
      }
    });
    pageFocus.dispose();
    search.dispose();
    super.dispose();
  }

  Color get ink {
    final base = settings.oledGlassColor;
    final foreground = Theme.of(context).colorScheme.onSurface;
    return Color.lerp(base, foreground, .55)!;
  }

  String description(SettingsEntry item) {
    if (query.isEmpty) return item.summary;
    final needle = SettingsEntry.normalize(query);
    if (SettingsEntry.normalize('${item.title} ${item.summary}')
        .contains(needle)) {
      return item.summary;
    }
    return item.terms
            .where((term) => SettingsEntry.normalize(term).contains(needle))
            .firstOrNull ??
        item.summary;
  }

  void editSearch(String value) {
    while (current != 'root') {
      back();
    }
    if (value.isNotEmpty && history.isEmpty) {
      open('root');
    } else if (value.isEmpty && history.isNotEmpty) {
      back();
    } else {
      setState(() {});
    }
  }

  Widget group(List<SettingsEntry> items, {bool navigation = false}) {
    final colors = Theme.of(context).colorScheme;
    final fill = oled
        ? JStudiosV073GlassTheme.of(context).low
        : colors.surfaceContainerLow;
    bool selected(SettingsEntry item) =>
        item.id == current ||
        (query.isEmpty &&
            item.id == 'appearance' &&
            widget.entries.any((e) => e.id == current && e.appearance));
    return RepaintBoundary(
      child: Column(
        children: [
          for (final item in items) ...[
            if (item != items.first) const SizedBox(height: 3),
            Material(
              color: fill,
              // Only connected groups share corners. The persistent index
              // presents independent navigation targets, including search.
              borderRadius: navigation
                  ? BorderRadius.circular(16)
                  : connectedRowRadius(
                      first: item == items.first,
                      last: item == items.last,
                    ),
              clipBehavior: Clip.antiAlias,
              child: Semantics(
                selected: selected(item),
                child: InkWell(
                  key: ValueKey('settings-${item.id}'),
                  onTap: () => open(item.id),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: settings.compactMode ? 9 : 13,
                    ),
                    child: Row(
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: selected(item)
                                ? colors.primaryContainer
                                : settings.oledGlassColor.withValues(
                                    alpha: .12,
                                  ),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Icon(
                              item.icon,
                              size: 20,
                              color: selected(item)
                                  ? colors.onPrimaryContainer
                                  : ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.title,
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              if (item.summary.isNotEmpty)
                                Text(
                                  description(item),
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: colors.onSurfaceVariant,
                                      ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        Icon(
                          selected(item)
                              ? Icons.check_rounded
                              : Icons.chevron_right_rounded,
                          size: 20,
                          color: selected(item)
                              ? colors.primary
                              : colors.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget overview(double width) {
    final copy = SettingsCopy.forLanguage(settings.effectiveLanguage);
    final parent = widget.entries.firstWhere((e) => e.id == 'appearance').title;
    final matches = widget.entries
        .where((e) => e.matches(query, parent))
        .toList();
    // Prefer a matching destination over incidental mentions in help text.
    final exact = matches
        .where(
          (e) =>
              SettingsEntry.normalize('${e.title} ${e.summary}')
                  .contains(SettingsEntry.normalize(query)),
        )
        .toList();
    if (query.isNotEmpty && exact.isNotEmpty) {
      matches.removeWhere(exact.contains);
      matches.insertAll(0, exact);
    }
    final titles = matches
        .where(
          (e) =>
              SettingsEntry.normalize(e.title)
                  .contains(SettingsEntry.normalize(query)),
        )
        .toList();
    if (query.isNotEmpty && titles.isNotEmpty) {
      matches.removeWhere(titles.contains);
      matches.insertAll(0, titles);
    }
    final groups = [
      for (final ids in const [
        ['updates', 'profile', 'excuses'],
        ['appearance', 'dashboard', 'school', 'share'],
        ['sync', 'privacy', 'about'],
      ])
        group(
          widget.entries.where((e) => ids.contains(e.id)).toList(),
          navigation: true,
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('settings-search'),
          controller: search,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) {
            if (query.isNotEmpty &&
                (matches.length == 1 ||
                    exact.length == 1 ||
                    titles.length == 1)) {
              open(matches.first.id);
            }
          },
          onChanged: editSearch,
          decoration: InputDecoration(
            hintText: copy.search,
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: search.text.isEmpty
                ? null
                : IconButton(
                    tooltip: MaterialLocalizations.of(context)
                        .deleteButtonTooltip,
                    onPressed: () {
                      search.clear();
                      editSearch('');
                    },
                    icon: const Icon(Icons.close_rounded),
                  ),
            filled: true,
            fillColor: Theme.of(context).colorScheme.surfaceContainerHigh,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(28),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (query.isNotEmpty)
          if (matches.isEmpty)
            Text(copy.empty)
          else
            group(matches, navigation: true)
        else if (width >= 760 && MediaQuery.sizeOf(context).aspectRatio > 1)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  children: [
                    groups.first,
                    const SizedBox(height: 14),
                    groups.last,
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(child: groups[1]),
            ],
          )
        else
          for (final g in groups) ...[g, const SizedBox(height: 14)],
      ],
    );
  }

  Widget detail(SettingsEntry item) {
    final colors = Theme.of(context).colorScheme;
    if (item.id == 'appearance') {
      return group(widget.entries.where((e) => e.appearance).toList());
    }
    return Material(
      color: oled
          ? item.id == 'theme'
                ? Colors.black
                : JStudiosV073GlassTheme.of(context).low
          : colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(22),
      child: Padding(
        padding: EdgeInsets.all(settings.compactMode ? 12 : 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (['glass', 'layout'].contains(item.id)) ...[
              _SettingsPreview(settings: settings, kind: item.id),
              const SizedBox(height: 14),
            ],
            ...item.controls,
          ],
        ),
      ),
    );
  }

  Widget page(double width, double top, {bool master = false}) {
    final item = master
        ? null
        : widget.entries.where((e) => e.id == current).firstOrNull;
    final bottom = JStudiosNavigationInsets.bottomOf(context);
    // Reserve room for translated titles at the active text scale.
    final headerStyle = Theme.of(context).textTheme.titleLarge!
        .copyWith(fontWeight: FontWeight.w600);
    double heightFor(double size) {
      final painter = TextPainter(
        text: TextSpan(
          text: item?.title ?? widget.texts('settings'),
          style: headerStyle.copyWith(fontSize: size),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: width - 68);
      final height = painter.height.ceilToDouble() + 12;
      painter.dispose();
      return height.clamp(56.0, double.infinity);
    }

    final compact = heightFor(18);
    final expanded = heightFor(item == null ? 28 : 22)
        .clamp(compact + 20, double.infinity);
    return CustomScrollView(
      primary: false,
      // A narrow master column wraps differently from the full overview.
      // Its clamped offset must never overwrite the overview's saved offset.
      key: PageStorageKey(
        'settings-scroll-${master ? 'master' : item?.id ?? 'root'}',
      ),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverAppBar(
          primary: false,
          pinned: true,
          automaticallyImplyLeading: false,
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          toolbarHeight: compact + top,
          expandedHeight: expanded + top,
          flexibleSpace: LayoutBuilder(
            builder: (context, bounds) {
              final t =
                  ((bounds.maxHeight - top - compact) / (expanded - compact))
                      .clamp(0.0, 1.0);
              return Padding(
                padding: EdgeInsets.only(top: top),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Opacity(
                      opacity: Curves.easeInOut.transform(1 - t),
                      child: JStudiosV065GlassSurface(
                        radius: 18,
                        enabled: settings.glassEnabled,
                        opacity: settings.glassOpacity,
                        blur: settings.glassBlur,
                        oled: oled,
                        child: const SizedBox.expand(),
                      ),
                    ),
                    Row(
                      children: [
                        if (item == null) SizedBox(width: 16 * (1 - t)),
                        if (item != null)
                          RepaintBoundary(
                            child: BackButton(
                              key: const ValueKey('settings-back'),
                              onPressed: back,
                            ),
                          ),
                        Expanded(
                          child: Text(
                            item?.title ?? widget.texts('settings'),
                            style: headerStyle.copyWith(
                              fontSize: 18 + (item == null ? 10 : 4) * t,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.only(
            top: item == null ? 0 : 12,
            bottom: bottom + 24,
          ),
          sliver: SliverToBoxAdapter(
            child: item == null ? overview(width) : detail(item),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        if (history.isNotEmpty) ...{
          const SingleActivator(LogicalKeyboardKey.escape): back,
          const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): back,
        },
      },
      child: Focus(
        focusNode: pageFocus,
        autofocus: true,
        child: PageStorage(
          bucket: bucket,
          child: JStudiosV048FlexSettings(
            settings: settings,
            texts: widget.texts,
            content: LayoutBuilder(
              builder: (context, bounds) {
                final flat =
                    context
                        .dependOnInheritedWidgetOfExactType<SettingsIntro>() !=
                    null;
                // A 300% UI scale can leave less width than a single
                // dropdown and its icon. Fit the existing controls as a unit.
                if (bounds.maxWidth < 280 &&
                    bounds.maxWidth > 0 &&
                    bounds.hasBoundedHeight) {
                  return FittedBox(
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: 280,
                      height: bounds.maxHeight * 280 / bounds.maxWidth,
                      child: page(280, 0),
                    ),
                  );
                }
                final wide = bounds.maxWidth >= 740 && flat;
                final split = current != 'root' && wide;
                splitActive = split;
                final duration =
                    settings.reduceMotion ||
                        MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 260);
                final rail = (bounds.maxWidth * .30).clamp(288.0, 440.0);
                final width = split
                    ? (bounds.maxWidth - rail - 24).clamp(
                        0.0,
                        const {
                              'profile',
                              'updates',
                              'school',
                              'about',
                              'dashboard',
                            }.contains(current)
                            ? (bounds.maxWidth * .49).clamp(760.0, 960.0)
                            : 1120.0,
                      )
                    : current == 'root'
                    ? bounds.maxWidth
                    : bounds.maxWidth.clamp(0.0, 740.0);
                final content = TweenAnimationBuilder<double>(
                  key: ValueKey(current),
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  tween: Tween(
                    begin: history.isEmpty && !returning ? 1.0 : 0.0,
                    end: 1.0,
                  ),
                  builder: (_, value, child) => Opacity(
                    opacity: value,
                    child: Transform.translate(
                      offset: Offset((returning ? -22 : 22) * (1 - value), 0),
                      child: child,
                    ),
                  ),
                  child: flat
                      ? HeaderViewport(builder: (top) => page(width, top))
                      : page(width, 0),
                );
                // Keep the detail subtree in the same slot across a fold.
                return TweenAnimationBuilder<double>(
                  duration: duration,
                  curve: Curves.easeInOutCubic,
                  tween: Tween(end: split ? rail : bounds.maxWidth),
                  builder: (_, extent, child) {
                    final masterWidth = extent.clamp(
                      rail.clamp(0.0, bounds.maxWidth),
                      bounds.maxWidth,
                    );
                    final paneWidth = current == 'root' && wide
                        ? masterWidth
                        : width;
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          key: split ? const ValueKey('settings-split') : null,
                          width: split ? masterWidth : 0,
                          child: split
                              ? HeaderViewport(
                                  builder: (top) =>
                                      page(masterWidth, top, master: true),
                                )
                              : null,
                        ),
                        SizedBox(
                          width: !split
                              ? 0
                              : (bounds.maxWidth - masterWidth).clamp(
                                  0.0,
                                  24.0,
                                ),
                        ),
                        Expanded(
                          child: ClipRect(
                            clipper: const _PaneClip(),
                            child: OverflowBox(
                              alignment: split
                                  ? Alignment.center
                                  : current == 'root'
                                  ? Alignment.centerLeft
                                  : Alignment.center,
                              minWidth: paneWidth,
                              maxWidth: paneWidth,
                              child: child,
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                  child: content,
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// The design swatch is independent of the live blur and transparency sample.
class _SettingsPreview extends StatelessWidget {
  const _SettingsPreview({required this.settings, required this.kind});
  final AppSettingsController settings;
  final String kind;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final oled = settings.themeMode == AppThemeMode.oled;
    final base = settings.oledGlassColor;
    final ink = Color.lerp(base, colors.onSurface, .55)!;
    final layout = kind == 'layout';
    final glass = kind == 'glass';
    return ExcludeSemantics(
      child: Container(
        height: glass ? 158 : 86,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          color: oled ? Colors.black : colors.surface,
          border: Border.all(color: colors.outlineVariant),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (glass) ...[
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.school_outlined,
                            key: const ValueKey('settings-swatch'),
                            color: ink,
                            size: 21,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FittedBox(
                              alignment: Alignment.centerLeft,
                              fit: BoxFit.scaleDown,
                              child: Text(
                                AppStrings(settings.effectiveLanguage)(
                                  'grades',
                                ),
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '12 / 15',
                            textScaler: TextScaler.noScaling,
                            style: TextStyle(
                              color: colors.onSurface,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            // Synthetic grade history remains visible above the glass.
                            for (final grade in const [
                              10,
                              13,
                              9,
                              11,
                              14,
                              12,
                              10,
                              13,
                              12,
                            ])
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 3,
                                  ),
                                  child: FractionallySizedBox(
                                    heightFactor: grade / 15,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(6),
                                        color: Color.lerp(
                                          base,
                                          colors.primary,
                                          grade / 18,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: 10,
                right: 10,
                bottom: 10,
                child: JStudiosV065GlassSurface(
                  enabled: settings.glassEnabled,
                  opacity: settings.glassOpacity,
                  blur: settings.glassBlur,
                  oled: oled,
                  radius: 14,
                  child: SizedBox(
                    height: 48,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        for (final icon in [
                          Icons.dashboard_rounded,
                          Icons.calendar_today_rounded,
                          Icons.school_rounded,
                        ])
                          Icon(icon, size: 20, color: colors.onSurface),
                      ],
                    ),
                  ),
                ),
              ),
            ] else
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    if (layout)
                      Text(
                        'Aa',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: settings.boldText
                              ? FontWeight.bold
                              : FontWeight.normal,
                          color: ink,
                        ),
                      )
                    else
                      Icon(
                        oled
                            ? Icons.nights_stay_rounded
                            : Theme.of(context).brightness == Brightness.dark
                            ? Icons.dark_mode_rounded
                            : Icons.light_mode_rounded,
                        color: ink,
                        size: 30,
                      ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final length in [.64, 1.0, .82])
                            FractionallySizedBox(
                              widthFactor: length,
                              child: Container(
                                height: 7,
                                margin: EdgeInsets.symmetric(
                                  vertical: settings.compactMode ? 2 : 4,
                                ),
                                decoration: BoxDecoration(
                                  color: length == .64
                                      ? ink
                                      : Color.lerp(base, colors.surface, .55),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class ThemeSample extends StatelessWidget {
  const ThemeSample({
    super.key,
    required this.mode,
    required this.settings,
    required this.label,
  });
  final AppThemeMode mode;
  final String label;
  final AppSettingsController settings;
  @override
  Widget build(BuildContext context) {
    final selected = settings.themeMode == mode;
    final dark = mode == AppThemeMode.dark || mode == AppThemeMode.oled;
    final palette = ColorScheme.fromSeed(
      seedColor: settings.accentColor,
      brightness: dark ? Brightness.dark : Brightness.light,
    );
    final tint = settings.oledGlassColor;
    final surface = mode == AppThemeMode.oled ? Colors.black : palette.surface;
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        key: ValueKey('theme-${mode.name}'),
        borderRadius: BorderRadius.circular(16),
        onTap: () => settings.setTheme(mode),
        child: Column(
          children: [
            Container(
              height: 102,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: surface,
                gradient: mode == AppThemeMode.system
                    ? LinearGradient(
                        colors: [surface, surface, Colors.black, Colors.black],
                        stops: const [0, .5, .5, 1],
                      )
                    : null,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  width: 2,
                  color: selected
                      ? Color.lerp(
                          tint,
                          Theme.of(context).colorScheme.onSurface,
                          .45,
                        )!
                      : palette.outlineVariant,
                ),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      Icon(
                        switch (mode) {
                          AppThemeMode.light => Icons.light_mode,
                          AppThemeMode.system => Icons.brightness_auto,
                          AppThemeMode.dark => Icons.dark_mode,
                          AppThemeMode.oled => Icons.nights_stay,
                        },
                        size: 18,
                        color: palette.onSurface,
                      ),
                      const Spacer(),
                      if (selected)
                        Icon(
                          Icons.check_circle,
                          size: 18,
                          color: mode == AppThemeMode.system
                              ? Colors.white
                              : palette.onSurface,
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (final width in [1.0, .73])
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: width,
                        child: Container(
                          height: 10,
                          margin: const EdgeInsets.only(bottom: 4),
                          decoration: BoxDecoration(
                            color: Color.lerp(
                              tint,
                              palette.onSurface,
                              .34,
                            )!.withValues(alpha: .5),
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                      ),
                    ),
                  const Spacer(),
                  Container(
                    height: 16,
                    width: 64,
                    decoration: BoxDecoration(
                      color: palette.primaryContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        for (final icon in [
                          Icons.dashboard,
                          Icons.school,
                          Icons.settings,
                        ])
                          Icon(
                            icon,
                            size: 11,
                            color: palette.onPrimaryContainer,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 5),
            Text(label, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

// Keep horizontal reveal inside the detail pane while allowing the existing
// header viewport to paint behind the toolbar.
class _PaneClip extends CustomClipper<Rect> {
  const _PaneClip();
  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(0, -size.height, size.width, size.height);
  @override
  bool shouldReclip(_PaneClip oldClipper) => false;
}
