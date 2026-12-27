import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_document/pdf_document.dart' show PdfDocument;
import 'package:schul_manager_2/features/excuses/excuse_pdf.dart';

JStudiosV074ExcuseDocument _draft({
  int total = 120,
  DateTime? from,
  DateTime? to,
}) {
  return JStudiosV074ExcuseDocument(
    fullName: 'Testperson',
    schoolClass: 'TEST01',
    dateOfBirth: DateTime(2010, 2, 15),
    teachers: 'A. Beispiel, B. Muster',
    adult: false,
    from: from ?? DateTime(2026, 11, 6),
    to: to ?? DateTime(2026, 11, 6),
    issued: DateTime(2026, 11, 6),
    reason: 'Krankheitsbedingte Abwesenheit.',
    hours: total ~/ 60,
    minutes: total % 60,
    attest: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('single day and date range use correct grammar', () {
    expect(_draft().periodLabel, 'Abwesenheit am 06.11.2026');
    expect(_draft().durationLabel, '1 Tag');
    final range = _draft(to: DateTime(2026, 11, 7));
    expect(range.periodLabel, 'Abwesenheit vom 06.11.2026 bis zum 07.11.2026');
    expect(range.durationLabel, '2 Tage');
  });
  test(
    'net minutes retain clock duration and 45 minute lesson equivalents',
    () async {
      for (final (minutes, count, time) in [
        (6, '0,13', '6 Min.'),
        (45, '1', '45 Min.'),
        (90, '2', '1 Std. 30 Min.'),
        (122, '2,71', '2 Std. 2 Min.'),
        (225, '5', '3 Std. 45 Min.'),
      ]) {
        final doc = _draft(total: minutes);
        expect(doc.lessonCount, count);
        expect(doc.actualDuration, time);
        expect(PdfDocument.open(await doc.generate()).pageCount, 1);
      }
    },
  );
  test('A4 excuse has a valid PDF header and one page', () async {
    final bytes = await _draft().generate();
    expect(bytes.length, greaterThan(500));
    expect(String.fromCharCodes(bytes.take(4)), '%PDF');
    final document = PdfDocument.open(bytes);
    expect(document.pageCount, 1);
  });

  test('inclusive dates and invalid periods checked', () {
    expect(
      _draft(
        from: DateTime(2026, 11, 6),
        to: DateTime(2026, 11, 8),
      ).inclusiveDays,
      3,
    );
    expect(
      () => _draft(
        from: DateTime(2026, 11, 8),
        to: DateTime(2026, 11, 6),
      ).validate(),
      throwsFormatException,
    );
  });
}
