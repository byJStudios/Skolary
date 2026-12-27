import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/workspace_edit_gate.dart';

import 'package:share_plus/share_plus.dart' show SharePlus, ShareParams;

import '../../core/microsoft_user.dart';
import '../../core/save_document.dart';
import '../../data/school_repository.dart';

class SchoolSharePanel extends StatefulWidget {
  const SchoolSharePanel({
    super.key,
    required this.user,
    required this.language,
  });
  final MicrosoftUser user;
  final String language;
  static Iterable<String> searchLabels(String language) =>
      (_SchoolSharePanelState.labels[language] ??
              _SchoolSharePanelState.labels['de']!)
          .take(5);

  @override
  State<SchoolSharePanel> createState() => _SchoolSharePanelState();
}

class _SchoolSharePanelState extends State<SchoolSharePanel> {
  bool _busy = false;
  bool _subjects = true, _week = true, _assessments = true;
  static const labels = <String, List<String>>{
    'de': [
      'Fächerdaten',
      'Aktueller Wochenstundenplan',
      'Arbeiten & Tests',
      'Datei zum Teilen erstellen',
      'Datei importieren',
      'Vorschau',
      'Abbrechen',
      'Übernehmen',
      'Datei gespeichert.',
      'Import abgeschlossen.',
      'Vorgang fehlgeschlagen. Prüfe die Datei oder versuche es erneut.',
      'Neue Fächer',
      'Vorhandene Fächer',
      'Neue Arbeiten & Tests',
      'Übersprungene Arbeiten & Tests',
      'Neue, inaktive Stundenplanvorlage',
      'Vorhandene Daten bleiben unverändert. Persönliche Noten, Fehlzeiten, Unterschriften und Freitextnotizen werden nicht exportiert. Benötigte Fächer werden automatisch mitgegeben.',
      'Konflikte (vorhandene Daten behalten)',
      'Datei speichern',
      'Stundenplan aktivierst du anschließend in der Vorlagenverwaltung.',
      'Lehrkraft',
      'Raum',
      'Fachkürzel',
      'Lehrkraftkürzel',
      'Farbe',
    ],
    'en': [
      'Subject data',
      'Current weekly timetable',
      'Exams & tests',
      'Create file to share',
      'Import file',
      'Preview',
      'Cancel',
      'Import',
      'File saved.',
      'Import complete.',
      'Operation failed. Check the file or try again.',
      'New subjects',
      'Existing subjects',
      'New exams & tests',
      'Skipped exams & tests',
      'New inactive timetable template',
      'Existing data is preserved. Personal grades, absences, signatures and free-text notes are not exported. Required subjects are included automatically.',
      'Conflicts (keep existing data)',
      'Save file',
      'Activate the timetable later in template management.',
      'Teacher',
      'Room',
      'Subject abbreviation',
      'Teacher abbreviation',
      'Color',
    ],
    'lb': [
      'Fächerdaten',
      'Aktuelle Wochenstonneplang',
      'Klassenaarbechten an Tester',
      'Fichier fir ze deelen erstellen',
      'Fichier importéieren',
      'Virschau',
      'Ofbriechen',
      'Iwwerhuelen',
      'Fichier gespäichert.',
      'Import ofgeschloss.',
      'De Virgang ass feelgeschloen. Préif de Fichier oder probéier nach eng Kéier.',
      'Nei Fächer',
      'Bestoend Fächer',
      'Nei Klassenaarbechten an Tester',
      'Iwwerspronge Klassenaarbechten an Tester',
      'Nei inaktiv Stonneplangvirlag',
      'Bestoend Date bleiwen erhalen. Perséinlech Notten, Absenzen, Ënnerschrëften a Fräitextnotize ginn net exportéiert. Néideg Fächer ginn automatesch matginn.',
      'Konflikter (bestoend Date behalen)',
      'Fichier späicheren',
      'Aktivéier de Stonneplang duerno an der Virlageverwaltung.',
      'Léierpersoun',
      'Raum',
      'Fachkierzel',
      'Kierzel vun der Léierpersoun',
      'Faarf',
    ],
    'ru': [
      'Данные предметов',
      'Текущее недельное расписание',
      'Контрольные и тесты',
      'Создать файл для обмена',
      'Импортировать файл',
      'Предпросмотр',
      'Отмена',
      'Импортировать',
      'Файл сохранён.',
      'Импорт завершён.',
      'Операция не выполнена. Проверьте файл или повторите попытку.',
      'Новые предметы',
      'Существующие предметы',
      'Новые контрольные и тесты',
      'Пропущенные контрольные и тесты',
      'Новый неактивный шаблон расписания',
      'Существующие данные сохраняются. Личные оценки, пропуски, подписи и текстовые заметки не экспортируются. Необходимые предметы включаются автоматически.',
      'Конфликты (сохранить существующие данные)',
      'Сохранить файл',
      'Активируйте расписание в разделе шаблонов.',
      'Преподаватель',
      'Кабинет',
      'Сокращение предмета',
      'Сокращение имени преподавателя',
      'Цвет',
    ],
    'pl': [
      'Dane przedmiotów',
      'Aktualny tygodniowy plan lekcji',
      'Prace klasowe i testy',
      'Utwórz plik do udostępnienia',
      'Importuj plik',
      'Podgląd',
      'Anuluj',
      'Importuj',
      'Plik zapisany.',
      'Import zakończony.',
      'Operacja nie powiodła się. Sprawdź plik lub spróbuj ponownie.',
      'Nowe przedmioty',
      'Istniejące przedmioty',
      'Nowe prace klasowe i testy',
      'Pominięte prace klasowe i testy',
      'Nowy nieaktywny szablon planu lekcji',
      'Istniejące dane pozostają bez zmian. Oceny, nieobecności, podpisy i notatki tekstowe nie są eksportowane. Wymagane przedmioty są dołączane automatycznie.',
      'Konflikty (zachowaj istniejące dane)',
      'Zapisz plik',
      'Aktywuj plan lekcji później w zarządzaniu szablonami.',
      'Nauczyciel',
      'Sala',
      'Skrót przedmiotu',
      'Skrót nauczyciela',
      'Kolor',
    ],
    'tr': [
      'Ders bilgileri',
      'Güncel haftalık ders programı',
      'Sınavlar ve testler',
      'Paylaşılacak dosya oluştur',
      'Dosya içe aktar',
      'Önizleme',
      'İptal',
      'İçe aktar',
      'Dosya kaydedildi.',
      'İçe aktarma tamamlandı.',
      'İşlem başarısız. Dosyayı kontrol edin veya tekrar deneyin.',
      'Yeni dersler',
      'Mevcut dersler',
      'Yeni sınavlar ve testler',
      'Atlanan sınavlar ve testler',
      'Yeni etkin olmayan ders programı şablonu',
      'Mevcut veriler korunur. Kişisel notlar, devamsızlıklar, imzalar ve serbest metin notları dışa aktarılmaz. Gerekli dersler otomatik eklenir.',
      'Çakışmalar (mevcut verileri koru)',
      'Dosyayı kaydet',
      'Ders programını daha sonra şablon yönetiminde etkinleştirin.',
      'Öğretmen',
      'Derslik',
      'Ders kısaltması',
      'Öğretmen kısaltması',
      'Renk',
    ],
    'uk': [
      'Дані предметів',
      'Поточний тижневий розклад',
      'Контрольні роботи й тести',
      'Створити файл для обміну',
      'Імпортувати файл',
      'Попередній перегляд',
      'Скасувати',
      'Імпортувати',
      'Файл збережено.',
      'Імпорт завершено.',
      'Не вдалося виконати операцію. Перевірте файл або повторіть спробу.',
      'Нові предмети',
      'Наявні предмети',
      'Нові контрольні роботи й тести',
      'Пропущені контрольні роботи й тести',
      'Новий неактивний шаблон розкладу',
      'Наявні дані зберігаються. Особисті оцінки, пропуски, підписи й текстові нотатки не експортуються. Необхідні предмети додаються автоматично.',
      'Конфлікти (зберегти наявні дані)',
      'Зберегти файл',
      'Активуйте розклад пізніше в керуванні шаблонами.',
      'Викладач',
      'Кабінет',
      'Скорочення предмета',
      'Скорочення імені викладача',
      'Колір',
    ],
  };
  String t(int i) => (labels[widget.language] ?? labels['de']!)[i];

  Future<void> _run(Future<void> Function(JStudiosSchoolRepository) action) =>
      WorkspaceEditScope.run(context, () => _runImpl(action));

  Future<void> _runImpl(
    Future<void> Function(JStudiosSchoolRepository) action,
  ) async {
    if (_busy) return;
    setState(() => _busy = true);
    JStudiosSchoolRepository? repo;
    try {
      repo = await JStudiosSchoolRepository.open(
        tenantId: widget.user.tenantId,
        userId: widget.user.id,
      );
      if (mounted) await action(repo);
    } catch (_) {
      if (mounted) _notify(t(10));
    } finally {
      await repo?.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  void _notify(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
  String _clock(int minute) =>
      '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';

  Future<int?> _preview(
    SchoolSharePackage package, {
    SchoolShareReview? review,
  }) async {
    final data = package.data;
    final subjects = data['subjects'] as List;
    final names = {for (final s in subjects) s['id']: s['name']};
    final details = <String>[];
    for (final s in subjects) {
      details.add('${s['name']} · ${s['category']}');
      for (final entry in <(int, String)>[
        (20, 'teacher'),
        (21, 'room'),
        (22, 'subjectShort'),
        (23, 'teacherShort'),
        (24, 'color'),
      ]) {
        final value = s[entry.$2];
        if (value != null && value != '') {
          details.add('  ${t(entry.$1)}: $value');
        }
      }
    }
    for (final day in (data['week'] as List?) ?? const []) {
      details.add('${t(1)} · ${day['weekday']}');
      for (final s in day['slots'] as List) {
        details.add(
          '${_clock(s['start'] as int)}–${_clock(s['end'] as int)} · ${names[s['subject']] ?? '–'} ${s['teacher']} ${s['room']}',
        );
      }
    }
    for (final a in (data['assessments'] as List?) ?? const []) {
      details.add(
        '${a['day']} · ${_clock(a['start'] as int)}–${_clock(a['end'] as int)} · ${names[a['subject']]} · ${a['title']} (${a['semester']}, ${a['kind']})',
      );
    }
    return await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        buttonPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        actionsOverflowButtonSpacing: 8,
        title: Text(t(5)),
        content: SizedBox(
          width: 560,
          height: 380,
          child: ListView(
            children: [
              if (review != null) ...[
                Text('${t(11)}: ${review.newSubjects}'),
                Text('${t(12)}: ${review.existingSubjects}'),
                Text('${t(13)}: ${review.newAssessments}'),
                Text('${t(14)}: ${review.skippedAssessments}'),
                if (review.newTimetable) Text(t(15)),
                if (review.newTimetable) Text(t(19)),
                if (review.conflicts.isNotEmpty)
                  Text('${t(17)}: ${review.conflicts.join(', ')}'),
                const Divider(),
              ],
              Text(t(3), style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(t(16)),
              const Divider(),
              for (final line in details)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Text(line),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(t(6))),
          if (review == null &&
              !kIsWeb &&
              defaultTargetPlatform == TargetPlatform.android)
            OutlinedButton.icon(
              onPressed: () => Navigator.pop(ctx, 2),
              icon: const Icon(Icons.share_outlined),
              label: Text(switch (widget.language) {
                'de' => 'Teilen',
                'lb' => 'Deelen',
                'ru' => 'Поделиться',
                'pl' => 'Udostępnij',
                'tr' => 'Paylaş',
                'uk' => 'Поділитися',
                _ => 'Share',
              }),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 1),
            child: Text(t(review == null ? 18 : 7)),
          ),
        ],
      ),
    );
  }

  Future<void> _export() => _run((repo) async {
    final package = await repo.createSchoolShare(
      subjects: _subjects,
      timetable: _week,
      assessments: _assessments,
      week: DateTime.now(),
    );
    if (!mounted) return;
    final choice = await _preview(package);
    if (!mounted || choice == null) return;
    if (choice == 2) {
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(
              package.bytes,
              name: 'Skolary.skolaryshare',
              mimeType: 'application/json',
            ),
          ],
          fileNameOverrides: ['Skolary.skolaryshare'],
        ),
      );
      return;
    }
    final saved = await saveDocument(
      bytes: package.bytes,
      name: 'Skolary.skolaryshare',
      mimeType: 'application/json',
      extension: 'skolaryshare',
      label: 'Skolary',
      stillAllowed: () => mounted,
    );
    if (saved && mounted) _notify(t(8));
  });

  Future<void> _import() => _run((repo) async {
    final file = await openFile(
      acceptedTypeGroups:
          !kIsWeb && defaultTargetPlatform == TargetPlatform.android
          ? const []
          : [
              const XTypeGroup(label: 'Skolary', extensions: ['skolaryshare']),
            ],
    );
    if (file == null || !mounted) return;
    final length = await file.length();
    if (length <= 0 || length > SchoolSharePackage.maxBytes) {
      throw const FormatException('Invalid file size');
    }
    final package = SchoolSharePackage.decode(await file.readAsBytes());
    final review = await repo.reviewSchoolShare(package);
    if (!mounted || await _preview(package, review: review) != 1 || !mounted) {
      return;
    }
    await repo.importSchoolShare(review, mayImport: () => mounted);
    if (mounted) _notify(t(9));
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(t(3), style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      Text(t(16)),
      CheckboxListTile(
        value: _subjects,
        onChanged: _busy ? null : (v) => setState(() => _subjects = v ?? false),
        title: Text(t(0)),
        contentPadding: EdgeInsets.zero,
      ),
      CheckboxListTile(
        value: _week,
        onChanged: _busy ? null : (v) => setState(() => _week = v ?? false),
        title: Text(t(1)),
        contentPadding: EdgeInsets.zero,
      ),
      CheckboxListTile(
        value: _assessments,
        onChanged: _busy
            ? null
            : (v) => setState(() => _assessments = v ?? false),
        title: Text(t(2)),
        contentPadding: EdgeInsets.zero,
      ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            onPressed: _busy || !(_subjects || _week || _assessments)
                ? null
                : _export,
            icon: const Icon(Icons.ios_share_outlined),
            label: Text(t(3)),
          ),
        ],
      ),
      const Divider(height: 32),
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: _busy ? null : _import,
          icon: const Icon(Icons.file_open_outlined),
          label: Text(t(4)),
        ),
      ),
      if (_busy) const LinearProgressIndicator(),
    ],
  );
}
