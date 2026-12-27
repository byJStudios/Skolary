import 'dart:math' show Random;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/workspace_edit_gate.dart';

import 'package:printing/printing.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_settings.dart';
import '../../core/save_document.dart';
import '../../core/excuse_strings.dart';
import '../../core/microsoft_auth.dart';
import 'excuse_pdf.dart';
import 'signatures.dart';
import 'signature_sync_controller.dart';
import 'signature_templates.dart';
import 'signature_raster.dart';
import 'signature_v3_controller.dart';

/// Pre-population is transient. It is never written to preferences or SQLite.
/// The user still reviews the reason and explicitly shares the resulting PDF.
class JStudiosV074ExcusePrefill {
  const JStudiosV074ExcusePrefill({
    required this.day,
    required this.fromMinute,
    required this.toMinute,
    required this.netMinutes,
    this.note = '',
  });

  final DateTime day;
  final int fromMinute;
  final int toMinute;
  final int netMinutes;
  final String note;

  int get hours => netMinutes ~/ 60;
  int get minutes => netMinutes % 60;

  static String clock(int minutes) =>
      '${(minutes ~/ 60).toString().padLeft(2, '0')}:'
      '${(minutes % 60).toString().padLeft(2, '0')}';
}

class JStudiosV074Excuses extends StatefulWidget {
  const JStudiosV074Excuses({
    super.key,
    required this.settings,
    required this.user,
    this.prefill,
    this.identityOnly = false,
  });
  final bool identityOnly;
  final JStudiosV074ExcusePrefill? prefill;
  final AppSettingsController settings;
  final MicrosoftUser user;

  @override
  State<JStudiosV074Excuses> createState() => _JStudiosV074ExcusesState();
}

class _JStudiosV074ExcusesState extends State<JStudiosV074Excuses> {
  final _key = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _dob;
  late final TextEditingController _schoolClass;
  late final TextEditingController _teachers;
  late final TextEditingController _reason;
  late final TextEditingController _hours;
  late final TextEditingController _minutes;
  late final SignatureTemplates _vault;
  final _signaturePad = GlobalKey<JStudiosSignaturePadState>();
  Uint8List? _visibleSignature;
  Uint8List? _visibleSignaturePreview;
  bool _signaturePreviewSuspect = false;
  String? _visibleSignatureLabel;
  int _signatureSelectionGeneration = 0;
  int _observedSignatureCloudGeneration = -1;
  bool _signatureTouched = false;
  VoidCallback? _releaseWorkspaceDraft;
  VoidCallback? _releaseChanges;
  void _changed() {
    if (mounted) {
      _releaseChanges ??= WorkspaceEditScope.maybeOf(context)?.holdDraft();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.identityOnly) return;
    _releaseWorkspaceDraft ??= WorkspaceEditScope.maybeOf(context)
        ?.holdDraft(pristineExcuse: widget.prefill == null);
    final generation =
        SignatureV3Scope.maybeOf(context)?.localGeneration ??
        SignatureSyncScope.maybeOf(context)?.localGeneration ??
        -1;
    if (generation != _observedSignatureCloudGeneration) {
      _observedSignatureCloudGeneration = generation;
      if (!_signatureTouched && generation > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_signatureTouched && !_saving) {
            _refreshSignatures(preserveCurrent: true);
          }
        });
      }
    }
  }

  DateTime? _from;
  DateTime? _to;
  DateTime? _attestSince;
  DateTime? _issuedOverride;
  DateTime get _issuedDate =>
      _issuedOverride ?? DateUtils.dateOnly(DateTime.now());
  ExcuseStrings get _strings =>
      ExcuseStrings(widget.settings.effectiveLanguage);
  String _t(ExcuseMessage message) => _strings(message);
  String _f(ExcuseMessage message, Map<String, String> values) =>
      _strings.format(message, values);

  // Expansion state belongs to this editor, not PageStorage (where
  // EditableText also stores its double-valued scroll offsets).
  late bool _personalExpanded;
  late bool _configured;
  final _personalStorage = PageStorageBucket();

  bool _adult = false;
  bool _attest = false;
  bool _saving = false;
  final List<XFile> _attachments = [];

  @override
  void initState() {
    super.initState();
    final saved = widget.settings.excuseIdentity;
    _name = TextEditingController(text: saved['name'] ?? '');
    _dob = TextEditingController(text: saved['dob'] ?? '');
    _schoolClass = TextEditingController(text: saved['class'] ?? '');
    _teachers = TextEditingController(text: saved['teachers'] ?? '');
    _adult = saved['adult'] == 'true';
    _personalExpanded = [
      _name,
      _dob,
      _schoolClass,
      _teachers,
    ].any((controller) => controller.text.trim().isEmpty);
    _configured = !_personalExpanded && _parseDate(_dob.text) != null;
    _personalExpanded = !_configured;
    final prefill = widget.prefill;
    _reason = TextEditingController(text: prefill?.note ?? '');
    _hours = TextEditingController(
      text: prefill == null ? '' : '${prefill.hours}',
    );
    _minutes = TextEditingController(
      text: prefill == null ? '' : '${prefill.minutes}',
    );
    _from = prefill?.day;
    _to = prefill?.day;
    for (final field in [
      _name,
      _dob,
      _schoolClass,
      _teachers,
      _reason,
      _hours,
      _minutes,
    ]) {
      var last = field.text;
      field.addListener(() {
        if (last != field.text) {
          last = field.text;
          _changed();
        }
      });
    }
    if (widget.identityOnly) return;
    _vault = SignatureTemplates.forUser(widget.user);
    // The SAME secure, account-scoped signature selection as a normal
    // editor visit. A prefill must not unexpectedly erase the default.
    _refreshSignatures();
  }

  @override
  void dispose() {
    _releaseChanges?.call();
    _releaseWorkspaceDraft?.call();
    for (final controller in [
      _name,
      _dob,
      _schoolClass,
      _teachers,
      _reason,
      _hours,
      _minutes,
    ]) {
      controller.dispose();
    }
    // Dates, reason, attachment bytes and selected signature never persist.
    super.dispose();
  }

  static DateTime? _parseDate(String raw) {
    final m = RegExp(r'^(\d{2})\.(\d{2})\.(\d{4})$').firstMatch(raw.trim());
    if (m == null) {
      return null;
    }
    final d = DateTime(int.parse(m[3]!), int.parse(m[2]!), int.parse(m[1]!));
    return d.day == int.parse(m[1]!) &&
            d.month == int.parse(m[2]!) &&
            d.year == int.parse(m[3]!)
        ? d
        : null;
  }

  Future<void> _refreshSignatures({bool preserveCurrent = false}) async {
    final generation = ++_signatureSelectionGeneration;
    try {
      final snapshot = await _vault.snapshot();
      final labels = snapshot.entries.keys.toList();
      if (labels.isEmpty) {
        if (preserveCurrent &&
            mounted &&
            generation == _signatureSelectionGeneration) {
          setState(() {
            _visibleSignature = null;
            _visibleSignaturePreview = null;
            _signaturePreviewSuspect = false;
            _visibleSignatureLabel = null;
          });
        }
        return;
      }
      if (preserveCurrent &&
          _visibleSignatureLabel != null &&
          labels.contains(_visibleSignatureLabel)) {
        final same = snapshot.bytes(_visibleSignatureLabel!);
        if (!_signaturePreviewSuspect && listEquals(same, _visibleSignature)) {
          return;
        }
      }
      // New selection on EVERY visit. Never reroll inside PDF generation.
      labels.shuffle(Random.secure());
      String? label;
      Uint8List? bytes;
      ({Uint8List png, bool suspicious})? preview;
      for (final candidate in labels) {
        try {
          final data = snapshot.bytes(candidate);
          if (!SignatureRaster.isSuspicious(data)) {
            final rendered = SignatureRaster.preview(data);
            label = candidate;
            bytes = data;
            preview = rendered;
            break;
          }
        } catch (_) {
          /* Preserve unreadable originals, never select automatically. */
        }
        await Future<void>.delayed(Duration.zero);
        if (!mounted || generation != _signatureSelectionGeneration) return;
      }
      if (mounted && generation == _signatureSelectionGeneration) {
        _signaturePad.currentState?.resetDrawing();
        setState(() {
          _visibleSignature = bytes;
          _visibleSignaturePreview = preview?.png;
          _signaturePreviewSuspect = preview?.suspicious ?? false;
          _visibleSignatureLabel = bytes == null ? null : label;
        });
        if (bytes == null) _error(_t(ExcuseMessage.signatureRepairNoUsable));
      }
    } catch (_) {
      if (mounted && generation == _signatureSelectionGeneration) {
        _error(_f(ExcuseMessage.signatureLoadError, {'error': 'S01'}));
      }
    }
  }

  void _clearCurrentSignature() {
    _changed();
    _signatureTouched = true;
    _signatureSelectionGeneration++;
    _signaturePad.currentState?.clear();
    setState(() {
      _visibleSignature = null;
      _visibleSignaturePreview = null;
      _signaturePreviewSuspect = false;
      _visibleSignatureLabel = null;
    });
  }

  Future<void> _saveIdentity() async {
    await widget.settings.setExcuseIdentity({
      'name': _name.text.trim(),
      'dob': _dob.text.trim(),
      'class': _schoolClass.text.trim(),
      'teachers': _teachers.text.trim(),
      'adult': '$_adult',
    });
  }

  Future<void> _pickPeriod() async {
    final today = DateTime.now();
    final selected = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2010),
      lastDate: DateTime(2100),
      initialDateRange: _from != null && _to != null
          ? DateTimeRange(start: _from!, end: _to!)
          : DateTimeRange(start: today, end: today),
    );
    if (selected != null && mounted) {
      setState(() {
        _changed();
        _from = selected.start;
        _to = selected.end;
      });
    }
  }

  Future<void> _pickIssuedDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _issuedDate,
      firstDate: DateTime(2010),
      lastDate: DateTime(2100),
      helpText: _t(ExcuseMessage.issuedDate),
    );
    if (selected != null && mounted) {
      setState(() {
        _changed();
        _issuedOverride = DateUtils.dateOnly(selected);
      });
    }
  }

  Future<void> _addAttachments() async {
    final types = XTypeGroup(
      label: _t(ExcuseMessage.fileTypes),
      extensions: ['pdf', 'png', 'jpg', 'jpeg'],
    );
    final picked = await openFiles(acceptedTypeGroups: [types]);
    if (!mounted) {
      return;
    }
    // The source files remain outside the app's persistent profile storage.
    setState(() {
      _changed();
      _attachments.addAll(picked);
    });
  }

  void _error(String text) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
    );
  }

  Future<Uint8List?> _generate() async {
    if (_saving) {
      return null;
    }
    if (_name.text.trim().isEmpty ||
        _schoolClass.text.trim().isEmpty ||
        _teachers.text.trim().isEmpty ||
        _parseDate(_dob.text) == null) {
      _error(_t(ExcuseMessage.checkPersonal));
      return null;
    }
    if (_key.currentState?.validate() != true) {
      return null;
    }
    if (_from == null || _to == null) {
      _error(_t(ExcuseMessage.choosePeriodFirst));
      return null;
    }
    final issuedDate = _issuedDate;
    setState(() {
      _changed();
      _saving = true;
    });
    try {
      final manualPng = await _signaturePad.currentState?.asPng(scale: 3);
      Uint8List? png = manualPng ?? _visibleSignature;
      if (manualPng == null && _visibleSignatureLabel != null) {
        if (!mounted) {
          return null;
        }
        final label = _visibleSignatureLabel!;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(_t(ExcuseMessage.confirmSignature)),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_f(ExcuseMessage.confirmSignatureBody, {'label': label})),
                if (_signaturePreviewSuspect) ...[
                  const SizedBox(height: 8),
                  Text(_t(ExcuseMessage.signatureImageSuspect)),
                  if (_visibleSignaturePreview != null)
                    Image.memory(
                      _visibleSignaturePreview!,
                      fit: BoxFit.contain,
                    ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(_t(ExcuseMessage.withoutSignature)),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(_t(ExcuseMessage.useSignature)),
              ),
            ],
          ),
        );
        if (confirmed != true) png = null;
      }
      final pictures = <Uint8List>[];
      final pdfs = <Uint8List>[];
      var attachmentBytes = 0;
      for (final file in _attachments) {
        final bytes = await file.readAsBytes();
        attachmentBytes += bytes.length;
        if (bytes.length > 15 * 1024 * 1024 ||
            attachmentBytes > 30 * 1024 * 1024) {
          throw FormatException(_t(ExcuseMessage.attachmentLimit));
        }
        if (file.name.toLowerCase().endsWith('.pdf')) {
          pdfs.add(bytes);
        } else {
          pictures.add(bytes);
        }
      }
      final doc = JStudiosV074ExcuseDocument(
        fullName: _name.text.trim(),
        dateOfBirth: _parseDate(_dob.text)!,
        schoolClass: _schoolClass.text.trim(),
        teachers: _teachers.text.trim(),
        adult: _adult,
        from: _from!,
        to: _to!,
        issued: issuedDate,
        reason: _reason.text.trim(),
        hours: int.tryParse(_hours.text) ?? 0,
        minutes: int.tryParse(_minutes.text) ?? 0,
        attest: _attest,
        attestSince: _attestSince,
        signaturePng: png,
        imageAttachments: pictures,
        pdfAttachments: pdfs,
      );
      return await doc.generate();
    } on ExcusePdfException catch (e) {
      _error(
        _t(switch (e.problem) {
          ExcusePdfProblem.requiredFields => ExcuseMessage.pdfRequiredFields,
          ExcusePdfProblem.invalidPeriod => ExcuseMessage.pdfInvalidPeriod,
          ExcusePdfProblem.invalidDuration => ExcuseMessage.pdfInvalidDuration,
          ExcusePdfProblem.missingAttestDate =>
            ExcuseMessage.pdfMissingAttestDate,
          ExcusePdfProblem.unsupportedCharacter =>
            ExcuseMessage.pdfUnsupportedCharacter,
          ExcusePdfProblem.fieldTooLong => ExcuseMessage.pdfFieldTooLong,
          ExcusePdfProblem.reasonTooLong => ExcuseMessage.pdfReasonTooLong,
        }),
      );
      return null;
    } catch (e) {
      _error(_f(ExcuseMessage.pdfError, {'error': '$e'}));
      return null;
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  bool get _windows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
  String get _openLabel => switch (widget.settings.effectiveLanguage) {
    'de' => 'PDF speichern und öffnen',
    'lb' => 'PDF späicheren an opmaachen',
    'pl' => 'Zapisz i otwórz PDF',
    'uk' => 'Зберегти й відкрити PDF',
    'ru' => 'Сохранить и открыть PDF',
    'tr' => 'PDF kaydet ve aç',
    _ => 'Save and open PDF',
  };
  Widget _openPdf([Uint8List? bytes]) => OutlinedButton.icon(
    onPressed: _saving
        ? null
        : () => _export(share: false, open: true, bytes: bytes),
    icon: const Icon(Icons.open_in_new),
    label: Text(_openLabel),
  );
  Future<void> _export({
    required bool share,
    bool open = false,
    Uint8List? bytes,
  }) async {
    final pdf = bytes ?? await _generate();
    if (pdf == null || !mounted) {
      return;
    }
    final fileName =
        'Entschuldigung_${JStudiosV074ExcuseDocument.date(_from!)}'
        '_${JStudiosV074ExcuseDocument.date(_to!)}.pdf';
    try {
      if (share && !_windows) {
        await Printing.sharePdf(
          bytes: pdf,
          filename: fileName,
          subject: 'Entschuldigung',
        );
      } else {
        String? path;
        final saved = await saveDocument(
          onSavedPath: (p) => path = p,
          bytes: pdf,
          name: fileName,
          mimeType: 'application/pdf',
          extension: 'pdf',
          label: 'PDF',
          stillAllowed: () => mounted,
        );
        if (saved &&
            mounted &&
            open &&
            _windows &&
            path != null &&
            !await launchUrl(
              Uri.file(path!, windows: true),
              mode: LaunchMode.externalApplication,
            )) {
          throw StateError('PDF');
        }
      }
    } catch (e) {
      _error(_f(ExcuseMessage.exportError, {'error': '$e'}));
    }
  }

  Future<void> _preview() async {
    final bytes = await _generate();
    if (bytes == null || !mounted) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(_t(ExcuseMessage.previewTitle))),
          bottomNavigationBar: _windows
              ? SafeArea(
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 12,
                    children: [
                      FilledButton(
                        onPressed: () => _export(share: false, bytes: bytes),
                        child: Text(_t(ExcuseMessage.savePdf)),
                      ),
                      _openPdf(bytes),
                    ],
                  ),
                )
              : null,
          // printing 5.15.1 still uses the SDK's legacy Material types.
          // Remove this official bridge when printing migrates.
          // ignore: deprecated_member_use
          body: MaterialUiCompatibilityBridge(
            child: PdfPreview(
              useActions: !_windows,
              allowSharing: !_windows,
              allowPrinting: !_windows,
              build: (_) async => bytes,
              canChangePageFormat: false,
              canChangeOrientation: false,
            ),
          ),
        ),
      ),
    );
  }

  Widget _field(
    TextEditingController ctrl,
    String label, {
    int maxLines = 1,
    String? Function(String?)? validator,
    TextInputType? keyboardType,
  }) => TextFormField(
    controller: ctrl,
    maxLines: maxLines,
    keyboardType: keyboardType,
    validator: validator,
    decoration: InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
    ),
  );

  String? _notEmpty(String? value) =>
      value == null || value.trim().isEmpty ? _t(ExcuseMessage.required) : null;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final from = _from;
    final to = _to;
    return LayoutBuilder(
      builder: (context, bounds) {
        final narrow = bounds.maxWidth < 650;
        final wide = bounds.maxWidth >= 900;
        Widget pairedFields(Widget first, Widget second) => LayoutBuilder(
          builder: (context, c) =>
              c.maxWidth < 460 ||
                  MediaQuery.textScalerOf(context).scale(16) > 24
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [first, const SizedBox(height: 12), second],
                )
              : Row(
                  children: [
                    Expanded(child: first),
                    const SizedBox(width: 12),
                    Expanded(child: second),
                  ],
                ),
        );
        final fields = <Widget>[
          const SizedBox(height: 8),
          _field(_name, _t(ExcuseMessage.name), validator: _notEmpty),
          const SizedBox(height: 12),
          pairedFields(
            _field(
              _dob,
              _t(ExcuseMessage.birthDate),
              validator: (v) => _parseDate(v ?? '') == null
                  ? _t(ExcuseMessage.invalidDate)
                  : null,
            ),
            _field(
              _schoolClass,
              _t(ExcuseMessage.schoolClass),
              validator: _notEmpty,
            ),
          ),
          const SizedBox(height: 12),
          _field(_teachers, _t(ExcuseMessage.teachers), validator: _notEmpty),
          SwitchListTile.adaptive(
            value: _adult,
            title: Text(_t(ExcuseMessage.adult)),
            onChanged: (v) => setState(() {
              _changed();
              _adult = v;
            }),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonalIcon(
              onPressed: () async {
                try {
                  if (_parseDate(_dob.text) == null) {
                    _error(_t(ExcuseMessage.invalidBirth));
                    return;
                  }
                  if ([
                    _name,
                    _schoolClass,
                    _teachers,
                  ].any((c) => c.text.trim().isEmpty)) {
                    _error(_t(ExcuseMessage.checkPersonal));
                    return;
                  }
                  await _saveIdentity();
                  if (mounted) {
                    _releaseChanges?.call();
                    _releaseChanges = null;
                    setState(() => _configured = true);
                  }
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(_t(ExcuseMessage.identitySaved))),
                    );
                  }
                } catch (e) {
                  _error(_f(ExcuseMessage.saveError, {'error': '$e'}));
                }
              },
              icon: const Icon(Icons.save_outlined),
              label: Text(_t(ExcuseMessage.identitySave)),
            ),
          ),
        ];
        if (widget.identityOnly) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _t(ExcuseMessage.personal),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              ...fields,
            ],
          );
        }
        final personal = PageStorage(
          bucket: _personalStorage,
          child: ExpansionTile(
            key: const ValueKey('excuse-personal-section'),
            // The enclosing card provides the only outline.
            shape: const Border(),
            collapsedShape: const Border(),
            tilePadding: EdgeInsets.zero,
            initiallyExpanded: _personalExpanded,
            onExpansionChanged: (expanded) => _personalExpanded = expanded,
            title: Text(_t(ExcuseMessage.personal)),
            subtitle: Text(
              _name.text.isEmpty
                  ? _t(ExcuseMessage.personalMissing)
                  : '${_name.text} · ${_schoolClass.text}',
            ),
            children: fields,
          ),
        );
        final absence = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_t(ExcuseMessage.absence), style: theme.textTheme.titleLarge),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const ValueKey('excuse-issued-date'),
              onPressed: _saving ? null : _pickIssuedDate,
              icon: const Icon(Icons.event_outlined),
              label: Text(
                '${_t(ExcuseMessage.issuedDate)}: ${JStudiosV074ExcuseDocument.date(_issuedDate)}',
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _pickPeriod,
              icon: const Icon(Icons.date_range_outlined),
              label: Text(
                from == null || to == null
                    ? _t(ExcuseMessage.choosePeriod)
                    : _f(ExcuseMessage.period, {
                        'from': JStudiosV074ExcuseDocument.date(from),
                        'to': JStudiosV074ExcuseDocument.date(to),
                      }),
              ),
            ),
            const SizedBox(height: 12),
            pairedFields(
              _field(
                _hours,
                _t(ExcuseMessage.hours),
                keyboardType: TextInputType.number,
                validator: (s) => (int.tryParse(s ?? '0') ?? -1) < 0
                    ? _t(ExcuseMessage.invalid)
                    : null,
              ),
              _field(
                _minutes,
                _t(ExcuseMessage.minutes),
                keyboardType: TextInputType.number,
                validator: (s) {
                  final n = int.tryParse(s?.isEmpty == true ? '0' : s ?? '0');
                  return n == null || n < 0 || n > 59
                      ? _t(ExcuseMessage.minuteRange)
                      : null;
                },
              ),
            ),
            const SizedBox(height: 12),
            _field(
              _reason,
              _t(ExcuseMessage.reason),
              maxLines: 3,
              validator: _notEmpty,
            ),
            SwitchListTile.adaptive(
              value: _attest,
              title: Text(_t(ExcuseMessage.attest)),
              onChanged: (v) => setState(() {
                _changed();
                _attest = v;
              }),
            ),
            if (_attest)
              OutlinedButton.icon(
                onPressed: () async {
                  final d = await showDatePicker(
                    context: context,
                    initialDate: _attestSince ?? DateTime.now(),
                    firstDate: DateTime(2010),
                    lastDate: DateTime(2100),
                  );
                  if (mounted && d != null) {
                    setState(() {
                      _changed();
                      _attestSince = d;
                    });
                  }
                },
                icon: const Icon(Icons.event),
                label: Text(
                  _attestSince == null
                      ? _t(ExcuseMessage.sinceWhen)
                      : _f(ExcuseMessage.sinceDate, {
                          'date': JStudiosV074ExcuseDocument.date(
                            _attestSince!,
                          ),
                        }),
                ),
              ),
          ],
        );
        return Form(
          key: _key,
          child: ListView(
            key: const ValueKey('v074-excuses-page'),
            padding: EdgeInsets.fromLTRB(
              narrow ? 18 : 28,
              8,
              narrow ? 18 : 28,
              // Final PDF/Share controls must scroll fully above the floating pill.
              // The page itself extends behind the glass; only the LAST scroll
              // extent is padded, with no opaque background strip.
              narrow ? 128 : 40,
            ),
            children: [
              Text(
                _t(ExcuseMessage.title),
                style: theme.textTheme.headlineMedium,
              ),
              if (widget.prefill != null) ...[
                Card(
                  key: const ValueKey('v075-rc5-excuse-prefill'),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_t(ExcuseMessage.prefill)),
                        const SizedBox(height: 6),
                        Text(
                          '${JStudiosV074ExcuseDocument.date(widget.prefill!.day)} · '
                          '${JStudiosV074ExcusePrefill.clock(widget.prefill!.fromMinute)}–'
                          '${JStudiosV074ExcusePrefill.clock(widget.prefill!.toMinute)} · '
                          '${_f(ExcuseMessage.minutesCount, {'count': widget.prefill!.netMinutes.toString()})}',
                        ),
                        const SizedBox(height: 5),
                        Text(_t(ExcuseMessage.prefillHint)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              const SizedBox(height: 10),
              if (!_configured)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: personal,
                  ),
                )
              else
                Flex(
                  direction: wide ? Axis.horizontal : Axis.vertical,
                  crossAxisAlignment: wide
                      ? CrossAxisAlignment.start
                      : CrossAxisAlignment.stretch,
                  children: [
                    Flexible(flex: wide ? 1 : 0, child: absence),
                    SizedBox(width: 16, height: 20),
                    Flexible(
                      flex: wide ? 1 : 0,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            _t(ExcuseMessage.signature),
                            style: theme.textTheme.titleLarge,
                          ),
                          Wrap(
                            alignment: WrapAlignment.start,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 4,
                            runSpacing: 0,
                            children: [
                              TextButton.icon(
                                onPressed: () {
                                  _signatureTouched = false;
                                  _refreshSignatures();
                                },
                                icon: const Icon(
                                  Icons.history_rounded,
                                  size: 18,
                                ),
                                label: Text(_t(ExcuseMessage.loadSignature)),
                              ),
                              TextButton.icon(
                                key: const ValueKey('v074-signature-clear'),
                                onPressed: _clearCurrentSignature,
                                icon: const Icon(
                                  Icons.cleaning_services_outlined,
                                  size: 18,
                                ),
                                label: Text(_t(ExcuseMessage.clear)),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 680),
                              child: JStudiosSignaturePad(
                                key: _signaturePad,
                                language: widget.settings.effectiveLanguage,
                                initialImage: _visibleSignaturePreview,
                                height: wide
                                    ? 200
                                    : narrow
                                    ? 135
                                    : 165,
                                onBeginDrawing: () {
                                  _changed();
                                  _signatureTouched = true;
                                  _signatureSelectionGeneration++;
                                  if (_visibleSignature != null) {
                                    setState(() {
                                      _visibleSignature = null;
                                      _visibleSignaturePreview = null;
                                      _signaturePreviewSuspect = false;
                                      _visibleSignatureLabel = null;
                                    });
                                  }
                                },
                              ),
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            _visibleSignatureLabel == null
                                ? _t(ExcuseMessage.drawSignature)
                                : _f(ExcuseMessage.savedTemplate, {
                                    'label': _visibleSignatureLabel!,
                                  }),
                            style: theme.textTheme.bodySmall,
                          ),
                          if (_visibleSignatureLabel != null &&
                              _signaturePreviewSuspect)
                            Text(
                              _t(ExcuseMessage.signatureImageSuspect),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.error,
                              ),
                            ),
                          const SizedBox(height: 10),
                          Text(
                            _t(ExcuseMessage.documentLanguage),
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              OutlinedButton.icon(
                                onPressed: _saving ? null : _preview,
                                icon: const Icon(Icons.preview_outlined),
                                label: Text(_t(ExcuseMessage.preview)),
                              ),
                              FilledButton.icon(
                                onPressed: _saving
                                    ? null
                                    : () => _export(share: false),
                                icon: const Icon(Icons.picture_as_pdf_outlined),
                                label: Text(_t(ExcuseMessage.savePdf)),
                              ),
                              if (_windows)
                                _openPdf()
                              else if (widget.prefill != null)
                                FilledButton.icon(
                                  key: const ValueKey('v075-rc5-excuse-send'),
                                  onPressed: _saving
                                      ? null
                                      : () => _export(share: true),
                                  icon: const Icon(Icons.send_outlined),
                                  label: Text(_t(ExcuseMessage.send)),
                                )
                              else
                                OutlinedButton.icon(
                                  onPressed: _saving
                                      ? null
                                      : () => _export(share: true),
                                  icon: const Icon(Icons.ios_share_outlined),
                                  label: Text(_t(ExcuseMessage.share)),
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          ExpansionTile(
                            shape: const Border(),
                            collapsedShape: const Border(),
                            tilePadding: EdgeInsets.zero,
                            title: Text(_t(ExcuseMessage.attachments)),
                            children: [
                              OutlinedButton.icon(
                                onPressed: _addAttachments,
                                icon: const Icon(Icons.attach_file),
                                label: Text(_t(ExcuseMessage.addAttachment)),
                              ),
                              for (final file in _attachments)
                                ListTile(
                                  dense: true,
                                  title: Text(file.name),
                                  trailing: IconButton(
                                    icon: const Icon(Icons.close),
                                    onPressed: () => setState(
                                      () => _attachments.remove(file),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}
