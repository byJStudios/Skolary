import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/diagnostics/signature_cas_probe_main.dart';

void main() {
  test('volatile session is local to the diagnostic instance', () async {
    final a = VolatileProbeSession(), b = VolatileProbeSession();
    await a.write('synthetic-only');
    expect(await b.read(), isNull);
    expect(await a.read(), 'synthetic-only');
    await a.clear();
    expect(await a.read(), isNull);
  });
  testWidgets('explicit click only; complete result displayed', (tester) async {
    var calls = 0;
    final result = Completer<CasResult>();
    await tester.pumpWidget(
      SignatureCasProbeApp(
        runner: (active) {
          expect(active(), isTrue);
          calls++;
          return result.future;
        },
      ),
    );
    expect(calls, 0);
    await tester.tap(find.text('Microsoft-Anmeldung und Test starten'));
    await tester.pump();
    expect(calls, 1);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    result.complete((staleRejected: true, raceRejected: true, cleaned: true));
    await tester.pumpAndSettle();
    expect(find.textContaining('BESTANDEN'), findsOneWidget);
    expect(find.textContaining('Testdatei entfernt: Ja'), findsOneWidget);
  });
  testWidgets('failure is not reported as success or raw error', (
    tester,
  ) async {
    await tester.pumpWidget(
      SignatureCasProbeApp(
        runner: (_) async => throw StateError('synthetic-private-detail'),
      ),
    );
    await tester.tap(find.text('Microsoft-Anmeldung und Test starten'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Test nicht bestätigt'), findsOneWidget);
    expect(find.textContaining('synthetic-private-detail'), findsNothing);
    expect(find.textContaining('BESTANDEN'), findsNothing);
  });
}
