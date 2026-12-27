// SPDX-License-Identifier: LGPL-3.0-only
// Mornye settings_group.dart a9aeac6. Skolary card radius. See docs/unit04.md.
import 'package:material_ui/material_ui.dart';

BorderRadius connectedRowRadius({required bool first, required bool last}) {
  const outer = Radius.circular(22);
  const inner = Radius.circular(4);
  return BorderRadius.vertical(
    top: first ? outer : inner,
    bottom: last ? outer : inner,
  );
}
