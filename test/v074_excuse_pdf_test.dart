import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_document/pdf_document.dart' show PdfDocument;
import 'package:schul_manager_2/features/excuses/excuse_pdf.dart';

JStudiosV074ExcuseDocument _draft({DateTime? from, DateTime? to}) {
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
    hours: 2,
    minutes: 0,
    attest: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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
