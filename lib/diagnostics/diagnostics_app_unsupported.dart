import 'package:material_ui/material_ui.dart';

/// Native filesystem-based diagnostics cannot run in a browser.
class JStudiosDiagnosticsApp extends StatelessWidget {
  const JStudiosDiagnosticsApp({super.key});

  @override
  Widget build(BuildContext context) => const MaterialApp(
    home: Scaffold(
      body: Center(child: Text('Diagnostics unavailable on this platform.')),
    ),
  );
}
