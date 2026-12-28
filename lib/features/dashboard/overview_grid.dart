part of 'school_overview.dart';

class _OverviewGrid extends StatefulWidget {
  const _OverviewGrid({
    super.key,
    required this.editing,
    required this.settings,
    required this.cards,
    required this.subjectCount,
    required this.controller,
    required this.startEditing,
    this.onEditStarted,
  });
  final ValueNotifier<bool> editing;
  final AppSettingsController settings;
  final Map<String, (String, IconData, Widget)> cards;
  final int subjectCount;
  final ScrollController controller;
  final bool startEditing;
  final VoidCallback? onEditStarted;
  @override
  State<_OverviewGrid> createState() => _OverviewGridState();
}

class _OverviewGridState extends State<_OverviewGrid>
    with AutomaticKeepAliveClientMixin {
  final drafts = <int, List<xt.GridItem>>{};
  LocalHistoryEntry? entry;
  VoidCallback? release;
  @override
  bool get wantKeepAlive => true;
  @override
  void initState() {
    super.initState();
    if (widget.startEditing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) edit();
      });
    }
  }

  void edit() {
    if (entry != null) return;
    widget.editing.value = true;
    widget.onEditStarted?.call();
    release = WorkspaceEditScope.maybeOf(context)?.holdDraft();
    entry = LocalHistoryEntry(
      impliesAppBarDismissal: false,
      onRemove: () {
        release?.call();
        release = null;
        if (mounted) {
          scrolling?.cancel();
          active = null;
          widget.editing.value = false;
          setState(() {
            selectedForTouch = null;
            entry = null;
            preview = null;
          });
        }
      },
    );
    ModalRoute.of(context)!.addLocalHistoryEntry(entry!);
    setState(() {});
  }

  @override
  void dispose() {
    scrolling?.cancel();
    release?.call();
    final old = entry;
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        old.remove();
      });
    }
    super.dispose();
  }

  xt.GridItem fresh(String id, int n, int row, {int x = 0}) {
    final chart = id == 'bySubject', links = id == 'actions';
    final wide = n >= 8;
    final width = chart
        ? (wide ? n * 2 ~/ 3 : n)
        : links
        ? (wide ? n - n * 2 ~/ 3 : n)
        : n == 8 && x < 6
        ? 3
        : 2;
    return xt.GridItem(
      id: id,
      column: x,
      row: row,
      columnSpan: width,
      rowSpan: minimum(id),
      minColumnSpan: chart
          ? n ~/ 2
          : links
          ? math.min(3, n)
          : 2,
      minRowSpan: minimum(id),
    );
  }

  int minimum(String id) => switch (id) {
    'bySubject' => math.max(3, ((158 + widget.subjectCount * 36) / 66).ceil()),
    'actions' => math.max(
      3,
      ((88 +
                  widget.settings.dashboard.actions
                          .where(widget.settings.isNavigationEnabled)
                          .length *
                      56) /
              66)
          .ceil(),
    ),
    _ => 2,
  };

  List<xt.GridItem> defaults(int n) => pack(n, widget.cards.keys, []);
  List<xt.GridItem> pack(int n, Iterable<String> ids, List<xt.GridItem> saved) {
    final result = <xt.GridItem>[];
    var x = 0, y = 0;
    for (final id in ids) {
      if (!widget.cards.containsKey(id)) continue;
      final old = saved.where((i) => i.id == id).firstOrNull;
      while (true) {
        final candidate = (old ?? fresh(id, n, y, x: x)).copyWith(
          column: x,
          row: y,
        );
        if (candidate.columnEnd > n) {
          x = 0;
          y++;
          continue;
        }
        if (result.any(candidate.overlapsWith)) {
          x++;
          continue;
        }
        result.add(candidate);
        x = candidate.columnEnd;
        break;
      }
    }
    return result;
  }

  List<xt.GridItem> ordered(int n) {
    final existing = restore(n);
    final order = widget.settings.dashboard.cards;
    if (existing != null &&
        AppSettingsController.layoutOrder(widget.settings.dashboardLayouts[n]!)
                .join(',') ==
            order.join(',')) {
      return existing;
    }
    return pack(n, order, existing ?? []);
  }

  @override
  void didUpdateWidget(covariant _OverviewGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.subjectCount != widget.subjectCount) {
      drafts.clear();
    }
  }

  String? _lastOrder;
  List<xt.GridItem>? restore(int n) {
    final raw = widget.settings.dashboardLayouts[n];
    if (raw == null || raw.length > 16384) return null;
    try {
      final result = <xt.GridItem>[];
      for (final m in jsonDecode(raw) as List) {
        if (!widget.cards.containsKey(m['id'])) continue;
        final id = m['id'] as String;
        final min = fresh(id, n, 0);
        final x = m['column'] as int,
            y = m['row'] as int,
            w = m['columnSpan'] as int,
            h = m['rowSpan'] as int;
        if (x < 0 ||
            y < 0 ||
            y > 4096 ||
            w < min.minColumnSpan ||
            w > n ||
            x > n - w ||
            h < 2 ||
            h > 4096) {
          return null;
        }
        final item = xt.GridItem(
          id: id,
          column: x,
          row: y,
          columnSpan: w,
          rowSpan: h,
          minColumnSpan: min.minColumnSpan,
          minRowSpan: min.minRowSpan,
        );
        if (result.any((other) => other.id == id || item.overlapsWith(other))) {
          return null;
        }
        result.add(item);
      }
      return result;
    } catch (_) {
      return null;
    }
  }

  int columns = 4;
  Timer? scrolling;
  List<xt.GridItem>? preview;
  String? active;
  String? selectedForTouch;
  void toggle() {
    if (entry == null) {
      edit();
    } else {
      entry!.remove();
    }
  }

  void reset() => save(columns, defaults(columns));

  final heights = <String, double>{};
  Offset shift = Offset.zero;
  Future<void> choose({bool add = false}) async {
    final settings = widget.settings;
    final labels = switch (settings.effectiveLanguage) {
      'de' => [
        'Kennzahlen ausrichten',
        'Automatische Höhe',
        'Links',
        'Zentriert',
        'Rechts',
      ],
      'lb' => [
        'Kennzuelen',
        'Automatesch Héicht',
        'Lénks',
        'Zentréiert',
        'Riets',
      ],
      'pl' => [
        'Wskaźniki',
        'Automatyczna wysokość',
        'Do lewej',
        'Na środku',
        'Do prawej',
      ],
      'uk' => [
        'Показники',
        'Автоматична висота',
        'Ліворуч',
        'По центру',
        'Праворуч',
      ],
      'ru' => [
        'Показатели',
        'Автоматическая высота',
        'Слева',
        'По центру',
        'Справа',
      ],
      'tr' => ['Göstergeler', 'Otomatik yükseklik', 'Sol', 'Orta', 'Sağ'],
      _ => ['Metrics', 'Automatic height', 'Left', 'Center', 'Right'],
    };
    final n = columns;
    final modes = switch (settings.effectiveLanguage) {
      'de' => ['Geschriebene Noten', 'Dezimalnoten'],
      'lb' => ['Geschriwwen Notten', 'Dezimalnotten'],
      'pl' => ['Oceny z plusami i minusami', 'Oceny dziesiętne'],
      'uk' => ['Оцінки з плюсами й мінусами', 'Десяткові оцінки'],
      'ru' => ['Оценки с плюсами и минусами', 'Десятичные оценки'],
      'tr' => ['Artılı ve eksili notlar', 'Ondalık notlar'],
      _ => ['Written grades', 'Decimal grades'],
    };
    await showSkolaryFloatingSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, refresh) {
          final items = drafts[n] ?? const <xt.GridItem>[];
          Future<void> apply(
            int alignment,
            Set<String> auto, {
            bool? decimal,
          }) async {
            await settings.setGridAppearance(alignment, auto, decimal: decimal);
            if (sheet.mounted) refresh(() {});
            if (mounted) setState(() {});
          }

          return SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: [
                if (!add) ...[
                  SwitchListTile(
                    title: Text(widget.cards['bySubject']!.$1),
                    subtitle: Text(modes[settings.decimalSubjects ? 1 : 0]),
                    value: settings.decimalSubjects,
                    onChanged: (v) => apply(
                      settings.metricAlignment,
                      settings.autoHeightCards,
                      decimal: v,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        Text(labels.first),
                        SegmentedButton<int>(
                          showSelectedIcon: false,
                          segments: [
                            for (var i = 0; i < 3; i++)
                              ButtonSegment(
                                value: i,
                                tooltip: labels[i + 2],
                                icon: Icon(
                                  [
                                    Icons.format_align_left,
                                    Icons.format_align_center,
                                    Icons.format_align_right,
                                  ][i],
                                ),
                              ),
                          ],
                          selected: {settings.metricAlignment},
                          onSelectionChanged: (v) =>
                              apply(v.single, settings.autoHeightCards),
                        ),
                      ],
                    ),
                  ),
                  for (final key in ['bySubject', 'actions'])
                    SwitchListTile(
                      key: ValueKey('auto-$key'),
                      title: Text(widget.cards[key]!.$1),
                      subtitle: Text(labels[1]),
                      value: settings.autoHeightCards.contains(key),
                      onChanged: (v) {
                        final next = {...settings.autoHeightCards};
                        if (v) {
                          next.add(key);
                        } else {
                          next.remove(key);
                        }
                        apply(settings.metricAlignment, next);
                      },
                    ),
                ] else
                  for (final pair in widget.cards.entries)
                    ListTile(
                      leading: Icon(pair.value.$2),
                      title: Text(pair.value.$1),
                      enabled: !items.any((i) => i.id == pair.key),
                      trailing: Icon(
                        items.any((i) => i.id == pair.key)
                            ? Icons.check
                            : Icons.add,
                      ),
                      onTap: () {
                        final current = drafts[n];
                        if (!mounted ||
                            entry == null ||
                            columns != n ||
                            current == null ||
                            current.any((i) => i.id == pair.key)) {
                          return;
                        }
                        save(n, settle(n, [...current, fresh(pair.key, n, 0)]));
                        refresh(() {});
                      },
                    ),
                TextButton(
                  onPressed: () => Navigator.pop(sheet),
                  child: Text(MaterialLocalizations.of(sheet).okButtonLabel),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  // First fit in visual order. Reserve the touched rectangle before
  // distributing other cards. Always start from the committed snapshot.
  List<xt.GridItem> settle(
    int n,
    List<xt.GridItem> source, [
    xt.GridItem? anchor,
  ]) {
    final out = <xt.GridItem>[?anchor];
    for (final item in source) {
      if (item.id == anchor?.id) continue;
      final h = widget.settings.autoHeightCards.contains(item.id)
          ? 2
          : minimum(item.id);
      final sized = item.copyWith(
        rowSpan: math.max(h, item.rowSpan),
        minRowSpan: h,
      );
      search:
      for (var y = 0; ; y++) {
        for (var x = 0; x <= n - sized.columnSpan; x++) {
          final candidate = sized.copyWith(row: y, column: x);
          if (out.any(candidate.overlapsWith)) continue;
          out.add(candidate);
          break search;
        }
      }
    }
    out.sort(
      (a, b) => a.row == b.row
          ? a.column.compareTo(b.column)
          : a.row.compareTo(b.row),
    );
    return out;
  }

  Offset origin = Offset.zero;
  double startScroll = 0;
  bool scaling = false;
  void start(DragStartDetails details, xt.GridItem card, bool resize) {
    shift = Offset.zero;
    origin = details.globalPosition;
    startScroll = widget.controller.offset;
    scaling = resize;
    setState(() => active = card.id);
  }

  void finish(bool commit) {
    scrolling?.cancel();
    final next = preview;
    setState(() {
      preview = null;
      active = null;
    });
    if (commit && next != null && entry != null) {
      save(columns, next);
    }
  }

  Future<void> queue = Future.value();
  void save(int n, List<xt.GridItem> items) {
    final settings = widget.settings;
    final raw = jsonEncode(items.map((e) => e.toJson()).toList());
    setState(() => drafts[n] = items);
    queue = queue.then((_) => settings.saveLayout(n, raw)).catchError((
      Object error,
    ) {
      if (mounted) {
        setState(() => drafts.remove(n));
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(switch (settings.effectiveLanguage) {
              'de' => 'Layout konnte nicht gespeichert werden.',
              'lb' => 'De Layout konnt net gespäichert ginn.',
              'ru' => 'Не удалось сохранить макет.',
              'uk' => 'Не вдалося зберегти макет.',
              'tr' => 'Düzen kaydedilemedi.',
              'pl' => 'Nie udało się zapisać układu.',
              _ => 'Could not save layout.',
            }),
          ),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    final editing = entry != null;
    final material = MaterialLocalizations.of(context);
    return LayoutBuilder(
      builder: (context, bounds) {
        final width = bounds.maxWidth;
        final n = width >= 1240
            ? 12
            : width >= 880
            ? 8
            : width >= 560
            ? 6
            : 4;
        final order = widget.settings.dashboard.cards.join(',');
        if (_lastOrder != order) {
          if (!editing) {
            drafts.clear();
          } else {
            drafts.removeWhere((k, _) => k != n);
          }
          _lastOrder = order;
        }
        if (columns != n) {
          scrolling?.cancel();
          preview = null;
          active = null;
          columns = n;
        }
        final manual = drafts.putIfAbsent(n, () {
          final initial = ordered(n);
          return initial.any((i) => i.rowSpan < minimum(i.id))
              ? settle(n, initial)
              : initial;
        });
        final pitch = (width + 12) / n;
        final step =
            MediaQuery.textScalerOf(context)
                .scale(n >= 8 ? 54 : 62)
                .clamp(54.0, 220.0) +
            12;
        final automatic = widget.settings.autoHeightCards;
        final instant =
            widget.settings.reduceMotion ||
            MediaQuery.disableAnimationsOf(context);
        final items = automatic.isEmpty
            ? manual
            : settle(n, [
                for (final i in manual)
                  if (automatic.contains(i.id) && heights.containsKey(i.id))
                    i.copyWith(
                      rowSpan: math.max(
                        2,
                        ((heights[i.id]! + 44) / step).ceil(),
                      ),
                      minRowSpan: 2,
                    )
                  else
                    i,
              ]);
        final shown = preview ?? items;
        final end = items.fold(0, (int v, i) => math.max(v, i.rowEnd));
        List<xt.GridItem> shifted(
          xt.GridItem card,
          int dx,
          int dy,
          bool resize,
        ) {
          final w = resize
              ? (card.columnSpan + dx).clamp(card.minColumnSpan, n)
              : card.columnSpan;
          final h = resize && !automatic.contains(card.id)
              ? (card.rowSpan + dy).clamp(
                  card.minRowSpan,
                  math.max(card.minRowSpan, 12),
                )
              : card.rowSpan;
          final x = (card.column + (resize ? 0 : dx)).clamp(0, n - w);
          final y = (card.row + (resize ? 0 : dy)).clamp(
            0,
            math.max(0, end - 1),
          );
          var target = card.copyWith(
            column: x,
            row: y.toInt(),
            columnSpan: w,
            rowSpan: h.toInt(),
          );
          if (target == card) return items;
          var result = settle(n, items, target);
          // Collapse empty rows above the user's destination.
          while (target.row > 0) {
            final above = target.copyWith(row: target.row - 1);
            if (result.any(
              (other) => other.id != target.id && above.overlapsWith(other),
            )) {
              break;
            }
            target = above;
            result = settle(n, items, target);
          }
          return result;
        }

        void update(DragUpdateDetails d, xt.GridItem original) {
          if (active != original.id) return;
          final c = widget.controller;
          void move() {
            final delta =
                d.globalPosition - origin + Offset(0, c.offset - startScroll);
            final next = shifted(
              original,
              (delta.dx / pitch).round(),
              (delta.dy / step).round(),
              scaling,
            );
            if (!listEquals(next, preview) || (!scaling && shift != delta)) {
              setState(() {
                shift = delta;
                preview = next;
              });
            }
          }

          move();
          scrolling?.cancel();
          final box =
              c.position.context.storageContext.findRenderObject() as RenderBox;
          final y = box.globalToLocal(d.globalPosition).dy;
          final speed = y < 58
              ? -10.0
              : y > box.size.height - 72
              ? 10.0
              : 0.0;
          if (speed != 0) {
            scrolling = Timer.periodic(const Duration(milliseconds: 20), (
              timer,
            ) {
              if (!mounted || active != original.id || !c.hasClients) {
                timer.cancel();
                return;
              }
              final dest = (c.offset + speed).clamp(
                0.0,
                c.position.maxScrollExtent,
              );
              if (dest == c.offset) {
                timer.cancel();
                return;
              }
              c.jumpTo(dest);
              move();
            });
          }
        }

        Widget cell(xt.GridItem card) {
          final data = widget.cards[card.id]!;
          final original = items.firstWhere((i) => i.id == card.id);
          final big = card.id == 'bySubject' || card.id == 'actions';
          final selected =
              active == card.id ||
              (active == null && selectedForTouch == card.id);
          void remove() =>
              save(n, settle(n, items.where((i) => i.id != card.id).toList()));
          Widget handle(bool resize, Widget child) {
            // A vertical swipe on an unselected card scrolls the page.
            // A tap selects it for a straight vertical move. Diagonal or
            // horizontal drags can start anywhere without a hold.
            final direct = resize
                ? !automatic.contains(card.id)
                : selectedForTouch == card.id;
            return Listener(
              onPointerCancel: (_) {
                if (active == card.id) finish(false);
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                dragStartBehavior: DragStartBehavior.down,
                onTap: resize
                    ? null
                    : () => setState(
                        () => selectedForTouch = selectedForTouch == card.id
                            ? null
                            : card.id,
                      ),
                onVerticalDragStart: direct
                    ? (d) => start(d, original, resize)
                    : null,
                onVerticalDragUpdate: direct
                    ? (d) => update(d, original)
                    : null,
                onVerticalDragEnd: direct ? (_) => finish(true) : null,
                onVerticalDragCancel: direct
                    ? () {
                        if (active == null) scrolling?.cancel();
                      }
                    : null,
                onHorizontalDragStart: (d) => start(d, original, resize),
                onHorizontalDragUpdate: (d) => update(d, original),
                onHorizontalDragEnd: (_) => finish(true),
                onHorizontalDragCancel: () {
                  if (active == null) scrolling?.cancel();
                },
                child: child,
              ),
            );
          }

          final content = big
              ? JStudiosV072GlassPanel(
                  radius: 24,
                  padding: const EdgeInsets.all(16),
                  child: ClipRect(
                    child: automatic.contains(card.id)
                        ? _NaturalHeight(
                            onHeight: (h) {
                              if (mounted &&
                                  active == null &&
                                  heights[card.id] != h) {
                                setState(() => heights[card.id] = h);
                              }
                            },
                            child: data.$3,
                          )
                        : SingleChildScrollView(primary: false, child: data.$3),
                  ),
                )
              : data.$3;
          final local = WidgetsLocalizations.of(context);
          final held = active == card.id && !scaling;
          return AnimatedPositioned(
            duration: instant || held
                ? Duration.zero
                : const Duration(milliseconds: 190),
            curve: Curves.easeOutCubic,
            key: ValueKey(card.id),
            left: held
                ? (original.column * pitch + shift.dx).clamp(
                    0.0,
                    math.max(0.0, width - card.columnSpan * pitch + 12),
                  )
                : card.column * pitch,
            top: held
                ? math.max(0.0, original.row * step + shift.dy)
                : card.row * step,
            width: card.columnSpan * pitch - 12,
            // Keep whole grid rows reserved while sizing the panel to its content.
            height:
                automatic.contains(card.id) &&
                    heights.containsKey(card.id) &&
                    active == null
                ? heights[card.id]! + 32
                : card.rowSpan * step - 12,
            child: !editing
                ? content
                : CallbackShortcuts(
                    bindings: {
                      for (final (key, x, y) in [
                        (LogicalKeyboardKey.arrowLeft, -1, 0),
                        (LogicalKeyboardKey.arrowRight, 1, 0),
                        (LogicalKeyboardKey.arrowUp, 0, -1),
                        (LogicalKeyboardKey.arrowDown, 0, 1),
                      ])
                        for (final resize in [false, true])
                          SingleActivator(key, shift: resize): () =>
                              save(n, shifted(original, x, y, resize)),
                      const SingleActivator(LogicalKeyboardKey.delete): remove,
                    },
                    child: Semantics(
                      label: data.$1,
                      customSemanticsActions: {
                        for (final (label, x, y, resize) in [
                          (local.reorderItemLeft, -1, 0, false),
                          (local.reorderItemRight, 1, 0, false),
                          (local.reorderItemUp, 0, -1, false),
                          (local.reorderItemDown, 0, 1, false),
                          ('↔ +', 1, 0, true),
                          ('↔ −', -1, 0, true),
                          if (!automatic.contains(card.id)) ('↕ +', 0, 1, true),
                          if (!automatic.contains(card.id))
                            ('↕ −', 0, -1, true),
                        ])
                          CustomSemanticsAction(label: label): () =>
                              save(n, shifted(original, x, y, resize)),
                      },
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          handle(false, IgnorePointer(child: content)),
                          IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(
                                  width: selected ? 3 : 1.5,
                                  color: Theme.of(context).colorScheme.primary
                                      .withValues(alpha: selected ? 1 : .48),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            top: 0,
                            right: 0,
                            child: IconButton(
                              key: ValueKey('remove-${card.id}'),
                              tooltip: material.deleteButtonTooltip,
                              onPressed: remove,
                              icon: const Icon(Icons.remove_circle),
                            ),
                          ),
                          Positioned(
                            bottom: 0,
                            right: 0,
                            child: handle(
                              true,
                              MouseRegion(
                                cursor: automatic.contains(card.id)
                                    ? SystemMouseCursors.resizeLeftRight
                                    : SystemMouseCursors.resizeDownRight,
                                child: SizedBox.square(
                                  key: ValueKey('resize-${card.id}'),
                                  dimension: 44,
                                  child: Icon(
                                    automatic.contains(card.id)
                                        ? Icons.swap_horiz
                                        : Icons.open_in_full,
                                    size: 18,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          );
        }

        return SizedBox(
          key: ValueKey('overview-grid-$n-$editing'),
          height: shown.isEmpty
              ? 0
              : shown.fold(0, (int v, i) => math.max(v, i.rowEnd)) * step - 12,
          child: Stack(
            children: [
              if (active != null)
                for (final i in shown.where((i) => i.id == active))
                  Positioned(
                    left: i.column * pitch,
                    top: i.row * step,
                    width: i.columnSpan * pitch - 12,
                    height: i.rowSpan * step - 12,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        key: const ValueKey('grid-target'),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(24),
                          color: Theme.of(context).colorScheme.primary
                              .withValues(alpha: .14),
                          border: Border.all(
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                      ),
                    ),
                  ),
              for (final i in shown)
                if (i.id != active) cell(i),
              for (final i in shown)
                if (i.id == active) cell(i),
            ],
          ),
        );
      },
    );
  }
}

// Measure the actual laid-out column, independent of the animated row height.
class _NaturalHeight extends SingleChildRenderObjectWidget {
  const _NaturalHeight({required this.onHeight, required super.child});
  final ValueChanged<double> onHeight;
  @override
  _HeightBox createRenderObject(BuildContext context) => _HeightBox(onHeight);
  @override
  void updateRenderObject(BuildContext context, _HeightBox renderObject) {
    renderObject.onHeight = onHeight;
  }
}

class _HeightBox extends RenderProxyBox {
  _HeightBox(this.onHeight);
  ValueChanged<double> onHeight;
  @override
  void performLayout() {
    child!.layout(
      BoxConstraints.tightFor(width: constraints.maxWidth),
      parentUsesSize: true,
    );
    size = constraints.biggest;
    final height = child!.size.height;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached && child?.size.height == height) onHeight(height);
    });
  }
}
