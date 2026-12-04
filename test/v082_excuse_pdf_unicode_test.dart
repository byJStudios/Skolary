import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdf_document/pdf_document.dart' show PdfDocument;
import 'package:schul_manager_2/features/excuses/excuse_pdf.dart';

JStudiosV074ExcuseDocument fixture({
  String name = 'Олена Їжак – Łukasz Żółć',
  String teacher = 'İpek Şahin, Lëtzebuerg',
  String reason =
      'Krankheit: Привіт, здоров’я. Zażółć gęślą jaźń. Türkçe: ğüşöçıİ.',
  bool attest = false,
  List<Uint8List> images = const [],
  List<Uint8List> pdfs = const [],
}) => JStudiosV074ExcuseDocument(
  fullName: name,
  schoolClass: 'KA-Test',
  dateOfBirth: DateTime(2000, 1, 1),
  teachers: teacher,
  adult: true,
  from: DateTime(2026, 11, 26),
  to: DateTime(2026, 11, 28),
  issued: DateTime(2026, 11, 28),
  reason: reason,
  hours: 2,
  minutes: 45,
  attest: attest,
  attestSince: attest ? DateTime(2026, 11, 26) : null,
  imageAttachments: images,
  pdfAttachments: pdfs,
);

const outputDirectory = String.fromEnvironment(
  'SKOLARY_SYNTHETIC_PDF_FIXTURES',
);
Future<void> saveFixture(String file, Uint8List bytes) async {
  if (outputDirectory.isNotEmpty) {
    await File('$outputDirectory/$file').writeAsBytes(bytes);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'offline embedded fonts create a single-page multilingual school PDF',
    () async {
      final bytes = await fixture().generate();
      expect(PdfDocument.open(bytes).pageCount, 1);
      final raw = String.fromCharCodes(bytes);
      expect(raw, contains('/ToUnicode'));
      expect(raw, contains('/FontFile2'));
      await saveFixture('unicode.pdf', bytes);
      final german = await fixture(
        name: 'Testperson Müller',
        teacher: 'S. Schmidt',
        reason: 'Krankheitsbedingte Abwesenheit.',
      ).generate();
      await saveFixture('german-after.pdf', german);
    },
  );
  Future<void> expectProblem(
    JStudiosV074ExcuseDocument doc,
    ExcusePdfProblem problem,
  ) async {
    try {
      await doc.generate();
    } on ExcusePdfException catch (error) {
      expect(error.problem, problem);
      return;
    }
    fail('Expected a typed PDF validation failure.');
  }

  test('unsupported characters fail visibly rather than disappear', () async {
    await expectProblem(
      fixture(name: 'Test 🚀'),
      ExcusePdfProblem.unsupportedCharacter,
    );
  });
  test('oversized fixed fields are rejected instead of clipped', () async {
    await expectProblem(
      fixture(name: 'W' * 120),
      ExcusePdfProblem.fieldTooLong,
    );
  });
  test('unbreakable reason is rejected instead of overlapping', () async {
    await expectProblem(
      fixture(reason: 'W' * 120),
      ExcusePdfProblem.reasonTooLong,
    );
  });
  test('long attested reason cannot push signature outside A4', () async {
    await expectProblem(
      fixture(attest: true, reason: List.filled(12, 'Test').join('\n')),
      ExcusePdfProblem.reasonTooLong,
    );
  });
  test(
    'image and PDF attachment pages survive Unicode cover generation',
    () async {
      final attachment = await fixture(
        name: 'Attachment Test',
        reason: 'Attachment',
      ).generate();
      final bitmap = img.Image(width: 2, height: 2);
      final bytes = await fixture(
        images: [img.encodePng(bitmap)],
        pdfs: [attachment],
      ).generate();
      expect(PdfDocument.open(bytes).pageCount, 3);
      await saveFixture('unicode-with-attachments.pdf', bytes);
    },
  );
}
