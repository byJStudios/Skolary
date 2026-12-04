import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/features/profile/profile_menu.dart';

void main() {
  testWidgets('V043 Profilmenue gibt ausgewaehlte Aktion zurueck', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    String? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return TextButton(
                onPressed: () async {
                  result = await showJStudiosProfileMenu<String>(
                    context: context,
                    items: const [
                      PopupMenuItem<String>(
                        enabled: false,
                        child: Text('Mein Profil'),
                      ),
                      PopupMenuDivider(),
                      PopupMenuItem<String>(
                        value: 'edit',
                        child: Text('Profil bearbeiten'),
                      ),
                      PopupMenuItem<String>(
                        value: 'logout',
                        child: Text('Abmelden'),
                      ),
                    ],
                  );
                },
                child: const Text('Oeffnen'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Oeffnen'));
    await tester.pumpAndSettle();
    expect(find.text('Profil bearbeiten'), findsOneWidget);
    await tester.tap(find.text('Profil bearbeiten'));
    await tester.pumpAndSettle();
    expect(result, 'edit');
  });
}
