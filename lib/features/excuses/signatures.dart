import '../../shared/design/glass_theme.dart';

import 'dart:convert';
import 'dart:typed_data' as binary;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart'
    show compute, kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:file_selector/file_selector.dart';

import '../../core/microsoft_auth.dart';
import '../../core/excuse_strings.dart';
import '../../core/save_document.dart';
import '../settings/backup_password_dialog.dart';
import 'signature_drawing.dart';
import 'signature_raster.dart';
import 'signature_vault_codec.dart';
import 'signature_templates.dart';
import 'signature_v3_controller.dart';
import 'signature_v3_sync.dart';
import 'signature_v3_panel.dart';
import 'signature_sync_controller.dart';
import 'signature_cloud_panel.dart';

import 'package:url_launcher/url_launcher.dart';

export 'signature_vault.dart';

/// Shared, resize-safe editor for direct signatures and template registration.
class JStudiosSignaturePad extends StatefulWidget {
  const JStudiosSignaturePad({
    super.key,
    this.initialImage,
    this.onBeginDrawing,
    this.height = 150,
    this.language = 'de',
    this.fullscreen = false,
    this.seed,
  });

  final binary.Uint8List? initialImage;
  final VoidCallback? onBeginDrawing;
  final double height;
  final String language;
  final bool fullscreen;
  final SignatureDrawing? seed;

  @override
  State<JStudiosSignaturePad> createState() => JStudiosSignaturePadState();
}

class JStudiosSignaturePadState extends State<JStudiosSignaturePad> {
  late SignatureDrawing _drawing = widget.seed?.copy() ?? SignatureDrawing();
  SignatureTool _tool = SignatureTool.pen;
  SignatureTool _lastEraser = SignatureTool.radiusEraser;
  double _radius = 17;
  int? _pointer;
  Offset? _previous;
  SignatureTool? _activeTool;
  bool _edited = false;
  bool _expanding = false;

  bool get isBlank => _drawing.isBlank;
  String _t(ExcuseMessage message) => ExcuseStrings(widget.language)(message);

  void _begin() {
    _edited = true;
    widget.onBeginDrawing?.call();
  }

  void clear() {
    if (!mounted) return;
    setState(_drawing.clear);
  }

  void resetDrawing() {
    if (!mounted) return;
    setState(() {
      _drawing = SignatureDrawing();
      _edited = false;
      _pointer = null;
      _previous = null;
      _activeTool = null;
    });
  }

  /// Preserve the original stroke coordinates. Export at print resolution
  /// for direct PDF use; the template writer negotiates its own format.
  Future<binary.Uint8List?> asPng({int scale = 1}) async =>
      SignatureRaster.encode(_drawing, scale: scale);

  static void _draw(Canvas canvas, List<List<Offset>> strokes) {
    final paint = Paint()
      ..color = const Color(0xFF245FA8)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = SignatureDrawing.inkWidth
      ..style = PaintingStyle.stroke;
    for (final stroke in strokes) {
      if (stroke.length == 1) {
        canvas.drawCircle(
          stroke.single,
          SignatureDrawing.inkWidth / 2,
          Paint()..color = paint.color,
        );
      } else if (stroke.isNotEmpty) {
        final path = Path()..moveTo(stroke.first.dx, stroke.first.dy);
        for (final point in stroke.skip(1)) {
          path.lineTo(point.dx, point.dy);
        }
        canvas.drawPath(path, paint);
      }
    }
  }

  static bool _eraserButton(PointerEvent e) =>
      e.kind == PointerDeviceKind.invertedStylus ||
      (e.kind == PointerDeviceKind.stylus &&
          ((e.buttons & kPrimaryStylusButton) != 0 ||
              (e.buttons & kSecondaryStylusButton) != 0));

  SignatureTool _effective(PointerEvent e) =>
      _eraserButton(e) ? _lastEraser : _tool;

  Offset _point(PointerEvent e, Size size) => Offset(
    (e.localPosition.dx / size.width * 680).clamp(0.0, 680.0),
    (e.localPosition.dy / size.height * 200).clamp(0.0, 200.0),
  );

  void _pointerDown(PointerDownEvent event, Size size) {
    if (_pointer != null || _expanding) return;
    if (event.kind == PointerDeviceKind.mouse &&
        (event.buttons & kPrimaryMouseButton) == 0) {
      return;
    }
    _pointer = event.pointer;
    final point = _point(event, size);
    _previous = point;
    _activeTool = _effective(event);
    _begin();
    setState(() {
      _drawing.beginEdit();
      if (_activeTool == SignatureTool.pen) {
        _drawing.startStroke(point);
      } else {
        _drawing.erase(point, point, _radius, _activeTool!);
      }
    });
  }

  void _pointerMove(PointerMoveEvent event, Size size) {
    if (_pointer != event.pointer) return;
    final point = _point(event, size);
    final next = _effective(event);
    setState(() {
      if (next == SignatureTool.pen) {
        if (_activeTool != next) {
          _drawing.startStroke(point);
        } else {
          _drawing.extendStroke(point);
        }
      } else {
        _drawing.erase(
          _activeTool == next ? _previous ?? point : point,
          point,
          _radius,
          next,
        );
      }
      _activeTool = next;
      _previous = point;
    });
  }

  void _pointerEnd(PointerEvent event) {
    if (_pointer == event.pointer) {
      setState(() {
        _pointer = null;
        _previous = null;
        _activeTool = null;
      });
    }
  }

  Future<void> _expand() async {
    if (_pointer != null || _expanding) return;
    setState(() => _expanding = true);
    final key = GlobalKey<JStudiosSignaturePadState>();
    try {
      final result = await Navigator.of(context).push<SignatureDrawing>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (ctx) => Scaffold(
            appBar: AppBar(
              title: Text(_t(ExcuseMessage.signature)),
              leading: IconButton(
                key: const ValueKey('signature-fullscreen-cancel'),
                tooltip: _t(ExcuseMessage.cancel),
                onPressed: () => Navigator.of(ctx).pop(),
                icon: const Icon(Icons.close),
              ),
              actions: [
                TextButton(
                  key: const ValueKey('signature-fullscreen-apply'),
                  onPressed: () {
                    final editor = key.currentState;
                    Navigator.of(ctx).pop(
                      editor?._edited == true ? editor!._drawing.copy() : null,
                    );
                  },
                  child: Text(_t(ExcuseMessage.signatureApply)),
                ),
              ],
            ),
            body: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: LayoutBuilder(
                  builder: (context, constraints) => SingleChildScrollView(
                    child: JStudiosSignaturePad(
                      key: key,
                      language: widget.language,
                      fullscreen: true,
                      height: (constraints.maxHeight - 110).clamp(80.0, 1000.0),
                      initialImage: _edited ? null : widget.initialImage,
                      seed: _drawing,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      if (result != null && mounted) {
        _begin();
        setState(() => _drawing = result);
      }
    } finally {
      if (mounted) setState(() => _expanding = false);
    }
  }

  Widget _toolButton(SignatureTool tool, IconData icon, ExcuseMessage label) =>
      IconButton(
        key: ValueKey('signature-tool-${tool.name}'),
        tooltip: _t(label),
        isSelected: _tool == tool,
        style: _tool == tool
            ? IconButton.styleFrom(
                backgroundColor: Theme.of(context)
                    .colorScheme
                    .secondaryContainer,
                foregroundColor: Theme.of(context)
                    .colorScheme
                    .onSecondaryContainer,
              )
            : null,
        onPressed: _pointer != null
            ? null
            : () => setState(() {
                _tool = tool;
                if (tool != SignatureTool.pen) _lastEraser = tool;
              }),
        icon: Icon(icon),
      );

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      // A width-constrained aspect ratio also supports AlertDialog's intrinsic
      // sizing pass. Use the actual laid-out input surface for pointer mapping.
      Center(
        child: SizedBox(
          width: widget.height * SignatureDrawing.size.aspectRatio,
          child: AspectRatio(
            aspectRatio: SignatureDrawing.size.aspectRatio,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: const Color(0xFF7386A0)),
                borderRadius: BorderRadius.circular(14),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: MouseRegion(
                  cursor: SystemMouseCursors.precise,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (widget.initialImage != null &&
                          !_edited &&
                          _drawing.isBlank)
                        IgnorePointer(
                          child: Image.memory(
                            widget.initialImage!,
                            fit: BoxFit.contain,
                          ),
                        ),
                      RawGestureDetector(
                        gestures: <Type, GestureRecognizerFactory>{
                          EagerGestureRecognizer:
                              GestureRecognizerFactoryWithHandlers<
                                EagerGestureRecognizer
                              >(() => EagerGestureRecognizer(), (instance) {}),
                        },
                        child: Builder(
                          builder: (canvasContext) => Listener(
                            key: const ValueKey('jstudios-signature-canvas'),
                            behavior: HitTestBehavior.opaque,
                            onPointerDown: (e) {
                              final size = canvasContext.size;
                              if (size != null && !size.isEmpty) {
                                _pointerDown(e, size);
                              }
                            },
                            onPointerMove: (e) {
                              final size = canvasContext.size;
                              if (size != null && !size.isEmpty) {
                                _pointerMove(e, size);
                              }
                            },
                            onPointerUp: _pointerEnd,
                            onPointerCancel: _pointerEnd,
                            child: CustomPaint(
                              painter: _SignaturePainter(_drawing.strokes),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      Wrap(
        spacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _toolButton(
            SignatureTool.pen,
            Icons.draw_outlined,
            ExcuseMessage.signaturePen,
          ),
          _toolButton(
            SignatureTool.strokeEraser,
            Icons.auto_fix_off,
            ExcuseMessage.signatureStrokeEraser,
          ),
          _toolButton(
            SignatureTool.radiusEraser,
            Icons.cleaning_services_outlined,
            ExcuseMessage.signatureRadiusEraser,
          ),
          IconButton(
            key: const ValueKey('signature-undo'),
            tooltip: _t(ExcuseMessage.signatureUndo),
            onPressed: _pointer == null && _drawing.canUndo
                ? () {
                    _begin();
                    setState(_drawing.undo);
                  }
                : null,
            icon: const Icon(Icons.undo),
          ),
          IconButton(
            key: const ValueKey('signature-redo'),
            tooltip: _t(ExcuseMessage.signatureRedo),
            onPressed: _pointer == null && _drawing.canRedo
                ? () {
                    _begin();
                    setState(_drawing.redo);
                  }
                : null,
            icon: const Icon(Icons.redo),
          ),
          if (widget.fullscreen)
            IconButton(
              tooltip: _t(ExcuseMessage.clear),
              onPressed: _pointer != null
                  ? null
                  : () {
                      _begin();
                      clear();
                    },
              icon: const Icon(Icons.delete_outline),
            )
          else
            IconButton(
              key: const ValueKey('signature-expand'),
              tooltip: _t(ExcuseMessage.signatureFullscreen),
              onPressed: _expanding || _pointer != null ? null : _expand,
              icon: const Icon(Icons.fullscreen),
            ),
          if (_tool != SignatureTool.pen)
            SizedBox(
              width: 132,
              child: Slider(
                key: const ValueKey('signature-eraser-size'),
                value: _radius,
                min: 5,
                max: 40,
                divisions: 7,
                label: _t(ExcuseMessage.signatureEraserSize),
                onChanged: _pointer != null
                    ? null
                    : (v) => setState(() => _radius = v),
              ),
            ),
        ],
      ),
    ],
  );
}

class _SignaturePainter extends CustomPainter {
  const _SignaturePainter(this.strokes);
  final List<List<Offset>> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 680, size.height / 200);
    JStudiosSignaturePadState._draw(canvas, strokes);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SignaturePainter oldDelegate) => true;
}

/// Read the same account-local labels as the editor, without starting sync.
/// The parent keys this widget by tenant and user.
class SignatureCountBuilder extends StatefulWidget {
  const SignatureCountBuilder({
    super.key,
    required this.user,
    required this.builder,
  });
  final MicrosoftUser? user;
  final Widget Function(int? count, bool failed, ValueChanged<int> update)
  builder;
  @override
  State<SignatureCountBuilder> createState() => _SignatureCountBuilderState();
}

class _SignatureCountBuilderState extends State<SignatureCountBuilder> {
  int? count;
  bool failed = false;
  int ticket = 0;
  int? generation;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final user = widget.user;
    if (user == null) return;
    final next =
        SignatureV3Scope.maybeOf(context)?.localGeneration ??
        SignatureSyncScope.maybeOf(context)?.localGeneration ??
        -1;
    if (next == generation) return;
    generation = next;
    _read(user, ++ticket);
  }

  Future<void> _read(MicrosoftUser user, int request) async {
    int? result;
    try {
      result = (await SignatureTemplates.forUser(user).labels()).length;
    } catch (_) {
      result = null;
    }
    if (mounted &&
        request == ticket &&
        (result != count || failed != (result == null))) {
      setState(() {
        count = result;
        failed = result == null;
      });
    }
  }

  void update(int value) {
    if (!mounted) return;
    ticket++;
    if (count != value || failed) {
      setState(() {
        count = value;
        failed = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(count, failed, update);
}

String signatureSummary(
  int count,
  String language, {
  int total = SignatureVaultCodec.capacity,
}) {
  if (count == 0) {
    return const {
      "de": "Keine Unterschriften registriert",
      "en": "No signatures registered",
      "lb": "Keng Ënnerschrëft registréiert",
      "ru": "Нет зарегистрированных подписей",
      "pl": "Brak zarejestrowanych podpisów",
      "tr": "Kayıtlı imza yok",
      "uk": "Немає зареєстрованих підписів",
    }[language]!;
  }
  if (count == total) {
    return const {
          'de': 'Alle Unterschriften registriert',
          'en': 'All signatures registered',
          'lb': 'All Ënnerschrëfte registréiert',
          'ru': 'Все подписи зарегистрированы',
          'pl': 'Wszystkie podpisy zarejestrowane',
          'tr': 'Tüm imzalar kaydedildi',
          'uk': 'Усі підписи зареєстровано',
        }[language] ??
        'All signatures registered';
  }
  return ExcuseStrings(language).format(ExcuseMessage.signatureCount, {
    'count': '$count',
    'total': '$total',
  });
}

/// Lives in the global Settings page, separate from transient excuse forms.
class JStudiosSignatureSettings extends StatefulWidget {
  const JStudiosSignatureSettings({
    super.key,
    required this.user,
    required this.language,
    this.portal = false,
    this.onCount,
  });
  final MicrosoftUser user;
  final String language;
  final bool portal;
  final ValueChanged<int>? onCount;

  @override
  State<JStudiosSignatureSettings> createState() =>
      _JStudiosSignatureSettingsState();
}

class _JStudiosSignatureSettingsState extends State<JStudiosSignatureSettings> {
  late final SignatureTemplates _vault = SignatureTemplates.forUser(
    widget.user,
  );
  ExcuseStrings get _strings => ExcuseStrings(widget.language);
  String _t(ExcuseMessage message) => _strings(message);
  String _f(ExcuseMessage message, Map<String, String> values) =>
      _strings.format(message, values);
  List<String> _labels = [];
  bool _loaded = false;
  Map<String, String> _reviewedDigests = {};
  Map<String, bool> _suspectByLabel = {};
  int _reloadTicket = 0;
  bool _busy = false;
  SignatureSyncController? _sync;
  SignatureV3Controller? _v3;
  void _requestSync() {
    if (_v3 != null) {
      _v3!.localTemplatesChanged();
    } else {
      _sync?.requestSync();
    }
  }

  // -1 is the valid local-only generation. Load once on first dependency pass.
  int _observedGeneration = -2;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = SignatureSyncScope.maybeOf(context);
    final nextV3 = SignatureV3Scope.maybeOf(context);
    final generation = nextV3?.localGeneration ?? next?.localGeneration ?? -1;
    if (!identical(next, _sync) ||
        !identical(nextV3, _v3) ||
        generation != _observedGeneration) {
      _sync = next;
      _v3 = nextV3;
      _observedGeneration = generation;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reload();
      });
    }
  }

  Future<void> _reload() async {
    final ticket = ++_reloadTicket;
    try {
      final snapshot = await _vault.snapshot();
      final next = snapshot.entries.keys.toList()
        ..sort(SignatureTemplates.compareLabels);
      final digests = SignatureTemplates.automatic
          ? SignatureV3Document.fingerprints(snapshot)
          : <String, String>{};
      final health = <String, bool>{};
      if (SignatureTemplates.automatic) {
        for (final label in next) {
          if (_reviewedDigests[label] == digests[label] &&
              _suspectByLabel.containsKey(label)) {
            health[label] = _suspectByLabel[label]!;
          } else {
            try {
              health[label] = await compute(
                SignatureRaster.isSuspicious,
                snapshot.bytes(label),
              );
            } catch (_) {
              health[label] = true;
            }
            await Future<void>.delayed(Duration.zero);
          }
          if (!mounted || ticket != _reloadTicket) return;
        }
      }
      if (mounted && ticket == _reloadTicket) {
        setState(() {
          _labels = next;
          _loaded = true;
          _reviewedDigests = digests;
          _suspectByLabel = health;
        });
        widget.onCount?.call(next.length);
      }
    } catch (_) {
      if (mounted && ticket == _reloadTicket) {
        _notify(_f(ExcuseMessage.signatureReadError, {'error': 'S01'}));
      }
    }
  }

  void _notify(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _add() async {
    if (_busy || _labels.length >= SignatureVaultCodec.capacity) {
      return;
    }
    if (widget.portal) {
      setState(() => _busy = true);
      try {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            fullscreenDialog: true,
            builder: (_) => _SignaturePortalCapture(
              vault: _vault,
              language: widget.language,
              initialCount: _labels.length,
              onSaved: _requestSync,
            ),
          ),
        );
        if (mounted) await _reload();
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }
    final pad = GlobalKey<JStudiosSignaturePadState>();
    final bytes = await showDialog<binary.Uint8List>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: Text(_t(ExcuseMessage.registerTitle)),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _t(
                  SignatureTemplates.automatic
                      ? ExcuseMessage.signatureV3RegisterWarning
                      : ExcuseMessage.registerWarning,
                ),
              ),
              const SizedBox(height: 12),
              JStudiosSignaturePad(
                key: pad,
                height: widget.portal ? 220 : 160,
                language: widget.language,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(_t(ExcuseMessage.cancel)),
          ),
          TextButton(
            onPressed: () => pad.currentState?.clear(),
            child: Text(_t(ExcuseMessage.clear)),
          ),
          FilledButton(
            onPressed: () async {
              final png = await pad.currentState?.asPng(
                scale: SignatureTemplates.rasterScale,
              );
              if (png == null || !dialogContext.mounted) {
                return;
              }
              Navigator.pop(dialogContext, png);
            },
            child: Text(_t(ExcuseMessage.saveTemplate)),
          ),
        ],
      ),
    );
    if (bytes == null || !mounted) {
      return;
    }
    setState(() => _busy = true);
    try {
      await _vault.register(bytes);
      _requestSync();
      await _reload();
    } catch (error) {
      _notify(_f(ExcuseMessage.saveError, {'error': '$error'}));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<String?> _transferPassword({required bool repeat}) =>
      showDialog<String>(
        context: context,
        builder: (_) => BackupPasswordDialog(
          title: _t(ExcuseMessage.signatureTransferPassword),
          repeat: repeat,
          language: widget.language,
        ),
      );

  Future<void> _exportVault() async {
    if (_busy || _labels.isEmpty) return;
    setState(() => _busy = true);
    try {
      final password = await _transferPassword(repeat: true);
      if (password == null || !mounted) return;
      final snapshot = await _vault.snapshot();
      final bytes = await SignatureVaultCodec().encode(snapshot, password);
      if (!mounted) return;
      final saved = await saveDocument(
        bytes: bytes,
        name: 'Skolary.skolarysignatures',
        mimeType: 'application/octet-stream',
        extension: 'skolarysignatures',
        label: 'Skolary',
        stillAllowed: () => mounted,
      );
      if (saved && mounted) _notify(_t(ExcuseMessage.signatureTransferSaved));
    } catch (_) {
      if (mounted) _notify(_t(ExcuseMessage.signatureTransferError));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importVault() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final file = await openFile(
        acceptedTypeGroups:
            !kIsWeb && defaultTargetPlatform == TargetPlatform.android
            ? const []
            : [
                const XTypeGroup(
                  label: 'Skolary',
                  extensions: ['skolarysignatures'],
                ),
              ],
      );
      if (file == null || !mounted) return;
      final length = await file.length();
      if (length <= 0 || length > SignatureVaultCodec.maxFileBytes) {
        throw const FormatException('Invalid vault size');
      }
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      final password = await _transferPassword(repeat: false);
      if (password == null || !mounted) return;
      final local = await _vault.snapshot();
      final remote = await SignatureVaultCodec().decode(
        bytes,
        local.scope,
        password,
      );
      final review = SignatureTransferReview.compare(local, remote);
      if (!mounted) return;
      if (review.additions.isEmpty) {
        _notify(_f(ExcuseMessage.signatureTransferAdded, {'count': '0'}));
        return;
      }
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(_t(ExcuseMessage.signatureTransferReview)),
          content: SizedBox(
            width: 460,
            height: 300,
            child: ListView(
              children: [
                for (final entry in review.additions.entries) ...[
                  Text(entry.key),
                  const SizedBox(height: 4),
                  Container(
                    height: 60,
                    color: Colors.white,
                    child: Image.memory(
                      base64Decode(entry.value),
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) =>
                          const Icon(Icons.broken_image_outlined),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(_t(ExcuseMessage.cancel)),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(_t(ExcuseMessage.signatureApply)),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
      final added = await _vault.importReviewed(review, active: () => mounted);
      _requestSync();
      await _reload();
      if (mounted) {
        _notify(_f(ExcuseMessage.signatureTransferAdded, {'count': '$added'}));
      }
    } catch (_) {
      if (mounted) _notify(_t(ExcuseMessage.signatureTransferError));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _replace(List<String> labels) async {
    if (_busy || !SignatureTemplates.automatic || labels.isEmpty) return;
    final targets = <({String label, String digest})>[];
    for (final label in labels) {
      final digest = _reviewedDigests[label];
      if (digest == null || _suspectByLabel[label] != true) return;
      targets.add((label: label, digest: digest));
    }
    setState(() => _busy = true);
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => _SignaturePortalCapture(
            vault: _vault,
            language: widget.language,
            initialCount: _labels.length,
            onSaved: _requestSync,
            replacements: targets,
          ),
        ),
      );
      if (mounted) await _reload();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(String label) async {
    final expected = _reviewedDigests[label];
    if (SignatureTemplates.automatic && expected == null) {
      await _reload();
      return;
    }
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_t(ExcuseMessage.deleteTitle)),
        content: Text(
          _f(
            SignatureTemplates.automatic
                ? ExcuseMessage.signatureV3DeleteWarning
                : ExcuseMessage.deleteWarning,
            {'label': label},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(_t(ExcuseMessage.cancel)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              _t(
                SignatureTemplates.automatic
                    ? ExcuseMessage.signatureV3DeleteAction
                    : ExcuseMessage.deletePermanent,
              ),
            ),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) {
      return;
    }
    try {
      await _vault.delete(label, expectedDigest: expected);
      _requestSync();
      await _reload();
    } catch (error) {
      _notify(_f(ExcuseMessage.deleteError, {'error': '$error'}));
    }
  }

  Widget _registrationButton() => OutlinedButton.icon(
    key: const ValueKey('settings-register-signature'),
    onPressed: _busy || _labels.length >= SignatureVaultCodec.capacity
        ? null
        : _add,
    icon: widget.portal
        ? const Icon(Icons.add_rounded)
        : Icon(
            Icons.draw_outlined,
            color: JStudiosV073GlassTheme.illustration(context),
          ),
    label: Text(_t(ExcuseMessage.register)),
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (_loaded && _labels.isEmpty)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.draw_outlined),
          title: Text(signatureSummary(0, widget.language)),
          subtitle: Align(
            alignment: Alignment.centerLeft,
            child: _registrationButton(),
          ),
        )
      else if (_loaded)
        Text(signatureSummary(_labels.length, widget.language)),
      const SizedBox(height: 8),
      if (widget.portal) ...[
        LinearProgressIndicator(
          value: _labels.length / SignatureVaultCodec.capacity,
        ),
        const SizedBox(height: 12),
      ],
      Text(_t(ExcuseMessage.signatureHint)),
      if (!widget.portal && (!_loaded || _labels.isNotEmpty)) ...[
        const SizedBox(height: 8),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          children: [
            _registrationButton(),
            const Icon(Icons.arrow_forward_rounded, size: 16),
            Icon(
              Icons.save_outlined,
              color: JStudiosV073GlassTheme.illustration(context),
            ),
            Text(
              _t(ExcuseMessage.saveTemplate),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ],
      if (_v3 != null) ...[
        const SizedBox(height: 12),
        SignatureV3Panel(controller: _v3!, language: widget.language),
        const SizedBox(height: 12),
        const Divider(height: 1),
        const SizedBox(height: 12),
      ] else if (_sync != null) ...[
        const SizedBox(height: 12),
        SignatureCloudPanel(controller: _sync!, language: widget.language),
        const SizedBox(height: 12),
        const Divider(height: 1),
        const SizedBox(height: 12),
      ],
      if (!widget.portal)
        OutlinedButton.icon(
          onPressed: () async {
            await launchUrl(
              Uri.parse(
                SignatureTemplates.automatic
                    ? 'https://skolary-signatures.pages.dev/'
                    : 'https://skolary-jstudios.pages.dev/private-preview/?view=signatures',
              ),
              mode: LaunchMode.externalApplication,
              webOnlyWindowName: '_self',
            );
          },
          icon: const Icon(Icons.open_in_browser),
          label: Text(_t(ExcuseMessage.signatureCloudPortal)),
        ),
      if (_suspectByLabel.containsValue(true))
        OutlinedButton.icon(
          key: const ValueKey('signature-repair-all'),
          onPressed: _busy
              ? null
              : () => _replace(
                  _labels
                      .where((label) => _suspectByLabel[label] == true)
                      .toList(),
                ),
          icon: const Icon(Icons.draw_outlined),
          label: Text(
            _f(ExcuseMessage.signatureRepairAll, {
              'count': '${_suspectByLabel.values.where((v) => v).length}',
            }),
          ),
        ),
      for (final label in _labels)
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          leading: Icon(
            _suspectByLabel[label] == true
                ? Icons.warning_amber_outlined
                : Icons.draw_outlined,
          ),
          title: Text(label),
          subtitle: _suspectByLabel[label] == true
              ? Text(_t(ExcuseMessage.signatureImageSuspect))
              : null,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_suspectByLabel[label] == true)
                IconButton(
                  key: ValueKey('signature-repair-$label'),
                  tooltip: _t(ExcuseMessage.signatureReplaceAction),
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: _busy ? null : () => _replace([label]),
                ),
              IconButton(
                tooltip: _f(ExcuseMessage.deleteTooltip, {'label': label}),
                icon: const Icon(Icons.delete_outline),
                onPressed: _busy ? null : () => _delete(label),
              ),
            ],
          ),
        ),
      const SizedBox(height: 8),
      if (widget.portal && (!_loaded || _labels.isNotEmpty)) ...[
        _registrationButton(),
        const SizedBox(height: 12),
      ],
      if (!SignatureTemplates.automatic) ...[
        Text(_t(ExcuseMessage.signatureTransferHint)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: _busy || _labels.isEmpty ? null : _exportVault,
              icon: const Icon(Icons.ios_share_outlined),
              label: Text(_t(ExcuseMessage.signatureExportVault)),
            ),
            OutlinedButton.icon(
              onPressed: _busy ? null : _importVault,
              icon: const Icon(Icons.file_open_outlined),
              label: Text(_t(ExcuseMessage.signatureImportVault)),
            ),
          ],
        ),
      ],
      if (_busy) const LinearProgressIndicator(),
    ],
  );
}

/// A full-page registration session for touch/stylus devices. Each signature
/// is committed before moving to the next slot.
class _SignaturePortalCapture extends StatefulWidget {
  const _SignaturePortalCapture({
    required this.vault,
    required this.language,
    required this.initialCount,
    required this.onSaved,
    this.replacements = const [],
  });
  final List<({String label, String digest})> replacements;
  final SignatureTemplates vault;
  final String language;
  final int initialCount;
  final VoidCallback onSaved;
  @override
  State<_SignaturePortalCapture> createState() =>
      _SignaturePortalCaptureState();
}

class _SignaturePortalCaptureState extends State<_SignaturePortalCapture> {
  final _pad = GlobalKey<JStudiosSignaturePadState>();
  late int _count = widget.initialCount;
  int _replacementIndex = 0;
  bool get _repairing => widget.replacements.isNotEmpty;
  bool get _complete => _repairing
      ? _replacementIndex >= widget.replacements.length
      : _count >= SignatureVaultCodec.capacity;
  double get _progress => _repairing
      ? _replacementIndex / widget.replacements.length
      : _count / SignatureVaultCodec.capacity;
  String get _title {
    if (!_repairing) {
      return '${(_count + 1).clamp(1, SignatureVaultCodec.capacity)}/${SignatureVaultCodec.capacity}';
    }
    final i = _complete ? widget.replacements.length - 1 : _replacementIndex;
    return '${widget.replacements[i].label} · ${i + 1}/${widget.replacements.length}';
  }

  bool _saving = false;
  int _observedGeneration = -1;
  int _countRead = 0;
  String _t(ExcuseMessage message) => ExcuseStrings(widget.language)(message);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final generation = SignatureV3Scope.maybeOf(context)?.localGeneration ?? -1;
    if (generation != _observedGeneration) {
      _observedGeneration = generation;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_saving) _refreshCount();
      });
    }
  }

  Future<void> _refreshCount() async {
    if (_repairing) return;
    final generation = ++_countRead;
    try {
      final count = (await widget.vault.labels()).length;
      if (mounted && generation == _countRead && !_saving && _count != count) {
        setState(() => _count = count);
      }
    } catch (_) {
      // Keep the draft and last known count if local storage is unavailable.
    }
  }

  Future<void> _save() async {
    if (_saving || _complete) return;
    _countRead++;
    setState(() => _saving = true);
    try {
      final bytes = await _pad.currentState?.asPng(
        scale: SignatureTemplates.rasterScale,
      );
      if (bytes == null || !mounted) return;
      if (_repairing) {
        final target = widget.replacements[_replacementIndex];
        await widget.vault.replace(
          target.label,
          bytes,
          expectedDigest: target.digest,
          active: () => mounted,
        );
        widget.onSaved();
        if (!mounted) return;
        _pad.currentState?.resetDrawing();
        setState(() => _replacementIndex++);
      } else {
        await widget.vault.register(bytes);
        widget.onSaved();
        final count = (await widget.vault.labels()).length;
        if (!mounted) return;
        _pad.currentState?.resetDrawing();
        setState(() => _count = count);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_t(ExcuseMessage.signatureTransferError))),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (mounted && _complete) {
      Navigator.of(context).pop();
    } else if (mounted) {
      await _refreshCount();
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: Scaffold(
      appBar: AppBar(
        title: Text(_title),
        leading: IconButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close),
          tooltip: _t(ExcuseMessage.cancel),
        ),
        actions: [
          TextButton(
            onPressed: _saving || _complete ? null : _save,
            child: Text(_t(ExcuseMessage.saveTemplate)),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LinearProgressIndicator(value: _progress),
                    const SizedBox(height: 12),
                    Text(
                      _t(
                        _repairing
                            ? ExcuseMessage.signatureRepairHint
                            : SignatureTemplates.automatic
                            ? ExcuseMessage.signatureV3RegisterWarning
                            : ExcuseMessage.registerWarning,
                      ),
                    ),
                    const SizedBox(height: 12),
                    AbsorbPointer(
                      absorbing: _saving,
                      child: JStudiosSignaturePad(
                        key: _pad,
                        fullscreen: true,
                        language: widget.language,
                        height: (constraints.maxHeight - 200).clamp(
                          100.0,
                          720.0,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: _saving || _complete ? null : _save,
                      icon: const Icon(Icons.check),
                      label: Text(_t(ExcuseMessage.saveTemplate)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
