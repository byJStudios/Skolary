import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'package:material_ui/material_ui.dart';

import '../core/microsoft_auth.dart';

/// Separate diagnostic, no production workspace or persisted session.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SignatureCasProbeApp());
}

class VolatileProbeSession implements MicrosoftSessionStore {
  String? _value;
  @override
  Future<String?> read() async => _value;
  @override
  Future<void> write(String value) async => _value = value;
  @override
  Future<void> clear() async => _value = null;
}

typedef CasResult = ({bool staleRejected, bool raceRejected, bool cleaned});
typedef CasRunner = Future<CasResult> Function(bool Function() active);

Future<CasResult> runNativeCas(bool Function() active) async {
  final session = VolatileProbeSession();
  final auth = MicrosoftAuthService(sessionStore: session);
  try {
    final user = await auth.signIn(connectOneDrive: true);
    if (!active()) throw StateError('Test ended');
    final random = Random.secure();
    final nonce = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    if (const bool.fromEnvironment('SKOLARY_PROFILE_CAS_DIAGNOSTIC')) {
      final photo = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 256, height: 256)),
      );
      return await auth.runProfileCasDiagnostic(
        user,
        nonce: nonce,
        syntheticPhoto: photo,
        active: active,
      );
    }
    return await auth.runSignatureCasDiagnostic(
      user,
      nonce: nonce,
      active: active,
    );
  } finally {
    auth.dispose();
    await session.clear();
  }
}

class SignatureCasProbeApp extends StatelessWidget {
  const SignatureCasProbeApp({super.key, this.runner = runNativeCas});
  final CasRunner runner;
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: const bool.fromEnvironment('SKOLARY_PROFILE_CAS_DIAGNOSTIC')
        ? 'Skolary | Profil-OneDrive-Test'
        : 'Skolary | OneDrive-Test (Dart)',
    theme: ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      scaffoldBackgroundColor: Colors.black,
      colorSchemeSeed: const Color(0xFFAAB8FF),
    ),
    home: _ProbePage(runner: runner),
  );
}

class _ProbePage extends StatefulWidget {
  const _ProbePage({required this.runner});
  final CasRunner runner;
  @override
  State<_ProbePage> createState() => _ProbePageState();
}

class _ProbePageState extends State<_ProbePage> {
  bool _busy = false;
  String? _status;
  Future<void> _run() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final r = await widget.runner(() => mounted && _busy);
      String yesNo(bool value) => value ? 'Ja' : 'Nein';
      final lines = [
        r.staleRejected && r.raceRejected && r.cleaned
            ? 'BESTANDEN'
            : 'NICHT BESTÄTIGT',
        'Veraltete Version abgelehnt: ${yesNo(r.staleRejected)}',
        'Paralleler Zugriff abgefangen: ${yesNo(r.raceRejected)}',
        'Testdatei entfernt: ${yesNo(r.cleaned)}',
      ];
      if (mounted) setState(() => _status = lines.join('\n'));
    } catch (_) {
      if (mounted) {
        setState(
          () => _status =
              const bool.fromEnvironment('SKOLARY_PROFILE_CAS_DIAGNOSTIC')
              ? 'Profiltest nicht bestätigt. Keine echten Profildaten verwendet.'
              : 'Test nicht bestätigt. Keine echten Unterschriften verwendet.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: Container(
            padding: const EdgeInsets.all(28),
            decoration: BoxDecoration(
              color: const Color(0xFF131317),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFF25252D)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  '>Skolary_',
                  style: TextStyle(
                    color: Color(0xFFAAB8FF),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  const bool.fromEnvironment('SKOLARY_PROFILE_CAS_DIAGNOSTIC')
                      ? 'Profil-OneDrive-Test'
                      : 'OneDrive-Test (Dart)',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 12),
                const Text(
                  'Prüft den tatsächlichen Dart-Transport mit einer synthetischen Datei im persönlichen AppFolder. Die installierte Skolary-App und ihre Daten bleiben unverändert.',
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _busy ? null : _run,
                  child: const Text('Microsoft-Anmeldung und Test starten'),
                ),
                if (_busy) ...[
                  const SizedBox(height: 16),
                  const LinearProgressIndicator(),
                  const Text('Anmeldung und Dateioperationen laufen …'),
                ],
                if (_status != null) ...[
                  const SizedBox(height: 20),
                  SelectableText(_status!),
                ],
                const SizedBox(height: 16),
                const Text(
                  'Keine zusätzliche Berechtigung. Keine Speicherung der Testsitzung. Bei einem Fehler kann die synthetische Testdatei zurückbleiben.',
                  style: TextStyle(color: Color(0xFF91919A)),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
