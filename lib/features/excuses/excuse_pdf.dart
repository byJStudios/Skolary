import 'dart:typed_data';

import '../../core/skolary_assets.dart';
import 'pdf_wordmark.dart';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_document/pdf_document.dart' show PdfMerger;

enum ExcusePdfProblem {
  requiredFields,
  invalidPeriod,
  invalidDuration,
  missingAttestDate,
  unsupportedCharacter,
  fieldTooLong,
  reasonTooLong,
}

class ExcusePdfException extends FormatException {
  const ExcusePdfException(this.problem, String message) : super(message);
  final ExcusePdfProblem problem;
}

/// Reproduces the A4 coordinate system of the authorised Lerntoolbox
/// by Sebastian Schmidt (generateExcusePDF in script.js).
/// Input never leaves the device.
class JStudiosV074ExcuseDocument {
  const JStudiosV074ExcuseDocument({
    required this.fullName,
    required this.dateOfBirth,
    required this.schoolClass,
    required this.teachers,
    required this.adult,
    required this.from,
    required this.to,
    required this.issued,
    required this.reason,
    required this.hours,
    required this.minutes,
    required this.attest,
    this.attestSince,
    this.signaturePng,
    this.imageAttachments = const [],
    this.pdfAttachments = const [],
  });
  final String fullName;
  final DateTime dateOfBirth;
  final String schoolClass;
  final String teachers;
  final bool adult;
  final DateTime from;
  final DateTime to;
  final DateTime issued;
  final String reason;
  final int hours;
  final int minutes;
  String get lessonCount => ((hours * 60 + minutes) / 45)
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'\.00$'), '')
      .replaceAll('.', ',');
  String get actualDuration => [
    if (hours > 0) '$hours Std.',
    if (minutes > 0) '$minutes Min.',
  ].join(' ');
  final bool attest;
  final DateTime? attestSince;
  final Uint8List? signaturePng;
  final List<Uint8List> imageAttachments;
  final List<Uint8List> pdfAttachments;

  static String date(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}.'
      '${date.month.toString().padLeft(2, '0')}.${date.year}';

  String get periodLabel => inclusiveDays == 1
      ? 'Abwesenheit am ${date(from)}'
      : 'Abwesenheit vom ${date(from)} bis zum ${date(to)}';
  String get durationLabel =>
      inclusiveDays == 1 ? '1 Tag' : '$inclusiveDays Tage';
  int get inclusiveDays =>
      DateTime.utc(
        to.year,
        to.month,
        to.day,
      ).difference(DateTime.utc(from.year, from.month, from.day)).inDays +
      1;

  void validate() {
    if (fullName.trim().isEmpty ||
        schoolClass.trim().isEmpty ||
        teachers.trim().isEmpty ||
        reason.trim().isEmpty) {
      throw const ExcusePdfException(
        ExcusePdfProblem.requiredFields,
        'Bitte die Pflichtfelder ausfüllen.',
      );
    }
    if (inclusiveDays < 1 || inclusiveDays > 365) {
      throw const ExcusePdfException(
        ExcusePdfProblem.invalidPeriod,
        'Ungültiger Fehlzeitraum.',
      );
    }
    if (hours < 0 || hours > 100 || minutes < 0 || minutes > 59) {
      throw const ExcusePdfException(
        ExcusePdfProblem.invalidDuration,
        'Versäumte Stunden/Minuten sind ungültig.',
      );
    }
    if (attest && attestSince == null) {
      throw const ExcusePdfException(
        ExcusePdfProblem.missingAttestDate,
        'Das Datum der Attestpflicht fehlt.',
      );
    }
  }

  Future<Uint8List> generate() async {
    validate();
    final regularData = await loadSkolaryAsset(
      'assets/pdf_fonts/NotoSans-Regular.ttf',
    );
    final boldData = await loadSkolaryAsset(
      'assets/pdf_fonts/NotoSans-Bold.ttf',
    );
    return Future<Uint8List>.sync(
      () => _generateWithFonts(regularData, boldData),
    );
  }

  Future<Uint8List> _generateWithFonts(
    ByteData regularData,
    ByteData boldData,
  ) {
    final doc = pw.Document(compress: true);
    const cyan = PdfColor.fromInt(0xFF0086CB);
    const schoolBlue = PdfColor.fromInt(0xFF00255E);
    const black = PdfColors.black;
    const grey = PdfColor.fromInt(0xFF3C3C3C);
    // Bundled static OFL fonts: no runtime HTTP request or OS font dependency.
    final normal = pw.Font.ttf(regularData);
    final bold = pw.Font.ttf(boldData);
    final fontContext = pw.Context(document: doc.document);
    final normalMetrics = normal.getFont(fontContext);
    final boldMetrics = bold.getFont(fontContext);

    void requireGlyphs(String value, PdfFont font) {
      if (value.runes.any((rune) => !font.isRuneSupported(rune))) {
        throw const ExcusePdfException(
          ExcusePdfProblem.unsupportedCharacter,
          'Die PDF-Schrift unterstützt mindestens ein Zeichen nicht.',
        );
      }
    }

    final mm = PdfPageFormat.mm;
    final elements = <pw.Widget>[];

    void textAt(
      String value,
      double x,
      double baseline, {
      double size = 12,
      PdfColor color = black,
      bool strong = false,
      double width = 170,
    }) {
      final metrics = strong ? boldMetrics : normalMetrics;
      requireGlyphs(value, metrics);
      // Fixed-position school fields must never silently clip or overlap.
      final measured = metrics.stringMetrics(value).maxWidth;
      final available = width * mm - 2;
      final fitted = measured * size <= available ? size : available / measured;
      if (fitted < (size < 9 ? size : 9)) {
        throw const ExcusePdfException(
          ExcusePdfProblem.fieldTooLong,
          'Ein Feld ist für die einseitige Schulvorlage zu lang.',
        );
      }
      elements.add(
        pw.Positioned(
          left: x * mm,
          top: baseline * mm - fitted * 0.92,
          child: pw.SizedBox(
            width: width * mm,
            child: pw.Text(
              value,
              maxLines: 1,
              style: pw.TextStyle(
                font: strong ? bold : normal,
                fontSize: fitted,
                color: color,
                lineSpacing: 0,
              ),
            ),
          ),
        ),
      );
    }

    void lineAt(double x1, double y, double x2) => elements.add(
      pw.Positioned(
        left: x1 * mm,
        top: y * mm,
        child: pw.Container(
          width: (x2 - x1) * mm,
          height: 0.6,
          color: const PdfColor.fromInt(0xFF888888),
        ),
      ),
    );

    textAt('Entschuldigung', 20, 20, size: 22, color: cyan, width: 120);
    textAt('Datum: ${date(issued)}', 150, 20, color: schoolBlue, width: 55);
    textAt(periodLabel, 20, 30, size: 14, color: grey);
    lineAt(20, 33, 190);
    if (inclusiveDays >= 3) {
      textAt(
        'HINWEIS: Bitte denken Sie daran, Ihrer Klassenlehrkraft ein '
        'ärztliches Attest zu geben.',
        20,
        38,
        color: const PdfColor.fromInt(0xFFC80000),
        size: 10,
        strong: true,
      );
    }
    var y = 50.0;
    textAt('Persönliche Daten', 20, y, size: 14, strong: true);
    y += 10;
    textAt('Name: $fullName', 20, y, width: 96);
    textAt('Klasse: $schoolClass', 120, y, width: 78);
    y += 10;
    textAt('Geburtsdatum: ${date(dateOfBirth)}', 20, y, width: 96);
    textAt('Volljährig: ${adult ? 'Ja' : 'Nein'}', 120, y, width: 70);
    y += 10;
    textAt(
      """${RegExp(r"[,;/\n]|\sund\s").hasMatch(teachers) ? "Klassenlehrkräfte" : "Klassenlehrkraft"}: $teachers""",
      20,
      y,
    );
    y += 15;
    textAt('Abwesenheit', 20, y, size: 14, strong: true);
    y += 10;
    textAt('Dauer: $durationLabel', 20, y, width: 66);
    if (hours > 0 || minutes > 0) {
      textAt(
        'Versäumte Unterrichtsstunden: $lessonCount',
        92,
        y,
        width: 103,
        size: 10,
      );
      y += 7;
      textAt(
        'Tatsächliche Fehlzeit: $actualDuration',
        92,
        y,
        width: 103,
        size: 10,
      );
    }
    y += 10;
    if (attest && attestSince != null) {
      textAt('Attestpflicht seit: ${date(attestSince!)}', 20, y);
      y += 10;
    }
    y += 10;
    textAt('Begründung:', 20, y, strong: true);
    y += 10;
    final reasonLines = _wrapReason(reason.trim(), (line) {
      requireGlyphs(line, normalMetrics);
      return normalMetrics.stringMetrics(line).maxWidth * 12 <= 170 * mm - 2;
    });
    // Preserve all 30 mm of signature space and a bottom margin on A4.
    if (reasonLines.length > 12 || y + reasonLines.length * 7 + 60 > 287) {
      throw const ExcusePdfException(
        ExcusePdfProblem.reasonTooLong,
        'Die Begründung ist für die einseitige Schulvorlage zu lang. Bitte kürzer formulieren.',
      );
    }
    for (final line in reasonLines) {
      textAt(line, 20, y);
      y += 7;
    }
    y += 15;
    y += 2;
    if (signaturePng != null && signaturePng!.isNotEmpty) {
      elements.add(
        pw.Positioned(
          left: 20 * mm,
          top: y * mm,
          child: pw.Image(
            pw.MemoryImage(signaturePng!),
            width: 60 * mm,
            height: 30 * mm,
            fit: pw.BoxFit.contain,
          ),
        ),
      );
    }
    y += 31;
    lineAt(20, y, 80);
    textAt(
      adult ? 'Eigene Unterschrift' : 'Unterschrift der Eltern',
      20,
      y + 5,
      size: 8,
    );
    textAt('Erstellt mit', 149, 284, size: 8, color: grey, width: 18);
    elements.add(
      pw.Positioned(
        right: 15 * mm,
        bottom: 11.6 * mm,
        child: pw.Opacity(
          opacity: 0.72,
          child: pw.SvgImage(
            svg: pdfWordmark,
            width: 29 * mm,
            height: 29 * 118 / 668 * mm,
          ),
        ),
      ),
    );
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Stack(children: elements),
      ),
    );
    for (final bytes in imageAttachments) {
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          build: (_) => pw.Center(
            child: pw.Image(pw.MemoryImage(bytes), fit: pw.BoxFit.contain),
          ),
        ),
      );
    }
    return doc.save().then((cover) {
      if (pdfAttachments.isEmpty) {
        return cover;
      }
      return PdfMerger.merge([cover, ...pdfAttachments]);
    });
  }

  static List<String> _wrapReason(String source, bool Function(String) fits) {
    final lines = <String>[];
    for (final paragraph in source.split('\n')) {
      var line = '';
      for (final word in paragraph.split(RegExp(r'\s+'))) {
        if (word.isEmpty) continue;
        if (!fits(word)) {
          throw const ExcusePdfException(
            ExcusePdfProblem.reasonTooLong,
            'Ein Wort passt nicht in die einseitige Schulvorlage.',
          );
        }
        final combined = line.isEmpty ? word : '$line $word';
        if (line.isNotEmpty && !fits(combined)) {
          lines.add(line);
          line = word;
        } else {
          line = combined;
        }
      }
      lines.add(line);
    }
    return lines.isEmpty ? [''] : lines;
  }
}
