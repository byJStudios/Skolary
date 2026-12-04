import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../shared/layout/flex_layout.dart';
import '../../shared/layout/flex_mode.dart';

/// Real reported fold geometry, measured in the safe area's coordinate
/// system. The fallback and split are mutually exclusive: no duplicate
/// interactive forms, controllers, or scroll positions are mounted.
class FirstRunSplit extends StatefulWidget {
  const FirstRunSplit({
    super.key,
    required this.information,
    required this.controls,
    required this.fallback,
    this.initialOrigin,
  });
  final Widget information, controls, fallback;
  final Offset? initialOrigin;

  @override
  State<FirstRunSplit> createState() => _FirstRunSplitState();
}

class _FirstRunSplitState extends State<FirstRunSplit> {
  final _origin = GlobalKey(debugLabel: 'first-run-hinge-origin');
  Rect? _lastBounds, _local;
  JStudiosFlexPosture? _lastPosture;

  (ui.DisplayFeature, JStudiosFlexPosture)? _feature(BuildContext context) {
    for (final feature in MediaQuery.displayFeaturesOf(context)) {
      if (feature.type != ui.DisplayFeatureType.fold &&
          feature.type != ui.DisplayFeatureType.hinge) {
        continue;
      }
      final r = feature.bounds;
      if (r.width <= 0 && r.height <= 0) continue;
      final horizontal = r.width >= r.height;
      if (horizontal &&
          feature.state != ui.DisplayFeatureState.postureHalfOpened &&
          feature.type != ui.DisplayFeatureType.hinge) {
        continue;
      }
      return (
        feature,
        horizontal ? JStudiosFlexPosture.tabletop : JStudiosFlexPosture.book,
      );
    }
    return null;
  }

  void _measure(Rect bounds, JStudiosFlexPosture posture) {
    if (!mounted) return;
    final box = _origin.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final local = Rect.fromPoints(
      box.globalToLocal(bounds.topLeft),
      box.globalToLocal(bounds.bottomRight),
    );
    if (_local == local && _lastBounds == bounds && _lastPosture == posture) {
      return;
    }
    setState(() {
      _local = local;
      _lastBounds = bounds;
      _lastPosture = posture;
    });
  }

  @override
  Widget build(BuildContext context) {
    final active = _feature(context);
    if (active != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _measure(active.$1.bounds, active.$2);
      });
    }
    final local =
        active != null &&
            _lastBounds == active.$1.bounds &&
            _lastPosture == active.$2
        ? _local
        : active != null && widget.initialOrigin != null
        ? active.$1.bounds.shift(-widget.initialOrigin!)
        : null;
    return SizedBox.expand(
      key: _origin,
      child: LayoutBuilder(
        builder: (context, c) {
          final geometry = local == null || active == null
              ? null
              : JStudiosV047PaneGeometry.resolve(
                  size: c.biggest,
                  localFold: local,
                  posture: active.$2,
                  padding: 12,
                  foldClearance: 12,
                  minimumPaneExtent: active.$2 == JStudiosFlexPosture.book
                      ? 230
                      : 180,
                );
          if (geometry == null) {
            if (active == null && c.maxWidth >= 600 && c.maxHeight >= 240) {
              return Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1400),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        key: const ValueKey('first-run-information-pane'),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: widget.information,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        key: const ValueKey('first-run-controls-pane'),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: widget.controls,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }
            return widget.fallback;
          }
          return Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fromRect(
                key: const ValueKey('first-run-information-pane'),
                rect: geometry.information,
                child: widget.information,
              ),
              Positioned.fromRect(
                key: const ValueKey('first-run-controls-pane'),
                rect: geometry.controls,
                child: widget.controls,
              ),
            ],
          );
        },
      ),
    );
  }
}
