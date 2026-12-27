import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/core/workspace_edit_gate.dart';

void main() {
  test(
    'pristine excuse allows swiping but still protects sync and nested changes',
    () {
      final gate = WorkspaceEditGate(canBegin: () => true, onIdle: () {});
      final form = gate.holdDraft(pristineExcuse: true);
      expect(gate.active, isTrue);
      expect(gate.blocksModuleSwipe, isFalse);
      final edit = gate.holdDraft();
      expect(gate.blocksModuleSwipe, isTrue);
      edit();
      expect(gate.blocksModuleSwipe, isFalse);
      form();
      expect(gate.active, isFalse);
    },
  );
  test('nested edit leases are idempotent and only final release retries', () {
    var canBegin = false;
    var retries = 0;
    final gate = WorkspaceEditGate(
      canBegin: () => canBegin,
      onIdle: () => retries++,
    );
    expect(gate.tryBegin(), isNull);
    canBegin = true;
    final outer = gate.tryBegin()!;
    canBegin = false;
    final nested = gate.tryBegin()!;
    expect(gate.active, isTrue);
    outer();
    outer();
    expect(gate.active, isTrue);
    expect(retries, 0);
    nested();
    expect(gate.active, isFalse);
    expect(retries, 1);
    gate.close();
    expect(gate.tryBegin(), isNull);
  });

  test('inline draft protects the workspace even during a pending sync', () {
    var idle = 0;
    final gate = WorkspaceEditGate(canBegin: () => false, onIdle: () => idle++);
    final draft = gate.holdDraft();
    expect(gate.active, isTrue);
    gate.close();
    draft();
    expect(idle, 0);
  });

  testWidgets('edit remains protected after dialog pop until async save ends', (
    tester,
  ) async {
    var idle = 0;
    final gate = WorkspaceEditGate(canBegin: () => true, onIdle: () => idle++);
    final save = Completer<void>();
    late Future<void> editing;
    await tester.pumpWidget(
      MaterialApp(
        home: WorkspaceEditScope(
          gate: gate,
          child: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  editing = WorkspaceEditScope.run(context, () async {
                    await showDialog<void>(
                      context: context,
                      builder: (dialog) => AlertDialog(
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(dialog),
                            child: const Text('Save'),
                          ),
                        ],
                      ),
                    );
                    await save.future;
                  });
                },
                child: const Text('Edit'),
              ),
            ),
          ),
        ),
      ),
    );
    expect(gate.active, isFalse);
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(gate.active, isTrue);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(gate.active, isTrue);
    expect(idle, 0);
    save.complete();
    await editing;
    expect(gate.active, isFalse);
    expect(idle, 1);
    gate.close();
  });
}
