import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/shared/design/adaptive_glass.dart';

import 'windows_design_preview.dart' as preview;

@JS('probeResult')
external void report(JSString result);

List<Element> matching(bool Function(Widget) predicate) {
  final hits = <Element>[];
  void walk(Element node) {
    if (predicate(node.widget)) hits.add(node);
    node.visitChildren(walk);
  }

  walk(WidgetsBinding.instance.rootElement!);
  return hits;
}

List<Element> keyed(String key) =>
    matching((widget) => widget.key == ValueKey(key));
Rect bounds(Element element) {
  final box = element.renderObject! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

Future<void> frame() => WidgetsBinding.instance.endOfFrame;

Future<void> main() async {
  if (!kDebugMode) throw StateError('Debug only');
  try {
    preview.runGlassFixture();
    FlutterError.onError = (error) =>
        report('FAIL Flutter: ${error.exceptionAsString()}'.toJS);
    await frame();
    await frame();
    for (final mode in ['Dark', 'OLED', 'Light']) {
      final button = matching(
        (w) =>
            w is TextButton &&
            w.child is Text &&
            (w.child as Text).data == mode,
      ).single;
      (button.widget as TextButton).onPressed!();
      await frame();
      await Future<void>.delayed(const Duration(milliseconds: 350));
      final compact = keyed('v0491-settings-compact-scroll').isNotEmpty;
      final scroll =
          keyed(
                compact
                    ? 'v0491-settings-compact-scroll'
                    : 'v0491-settings-scroll',
              ).single.widget
              as SingleChildScrollView;
      final controller = scroll.controller!;
      controller.jumpTo(620);
      await frame();
      await frame();
      final bar = bounds(matching((w) => w is AppBar).single);
      if (bar.height != (bar.width < 600 ? 68 : 64)) {
        throw StateError('unexpected toolbar height $bar');
      }
      for (final strength in [2.0, 10.0, 26.0, 28.0, 30.0, 0.0, 18.0]) {
        (keyed('v044-glass-blur').single.widget as Slider).onChanged!(strength);
        await frame();
        final filters = keyed('workspace-header-blur');
        if (strength == 0) {
          if (filters.isNotEmpty) throw StateError('zero blur');
        } else {
          final filter = filters.single;
          if ((filter.widget as BackdropFilter).filter !=
                  JStudiosBlurFilters.forSigma(strength * .55) ||
              bounds(filter) != bar ||
              controller.offset != 620) {
            throw StateError('geometry or strength');
          }
        }
      }
      for (final enabled in [false, true]) {
        (keyed('v044-glass-enabled').single.widget as SwitchListTile)
            .onChanged!(enabled);
        await frame();
        if (keyed('workspace-header-blur').isNotEmpty != enabled) {
          throw StateError('toggle');
        }
      }
      controller.jumpTo(0);
      await frame();
      await frame();
      if (keyed('workspace-header-blur').isNotEmpty) throw StateError('rest');
    }
    final size = bounds(matching((w) => w is AppBar).single).size;
    report('WEB_GLASS_OK ${size.width.round()} ${size.height.round()}'.toJS);
  } catch (error, stack) {
    report('FAIL $error $stack'.toJS);
  }
}
