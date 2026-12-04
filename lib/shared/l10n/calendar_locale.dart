/// Localized labels for the RC2 history. Keep the seven supported languages
/// aligned with AppSettingsController.languages.
class JStudiosV075RC2Locale {
  const JStudiosV075RC2Locale._();

  static String text(String language, String key) =>
      _strings[language]?[key] ?? _strings['de']?[key] ?? key;

  static String entryCount(String language, int count) {
    final last = count % 10, lastTwo = count % 100;
    final one = last == 1 && lastTwo != 11;
    final few = last >= 2 && last <= 4 && (lastTwo < 12 || lastTwo > 14);
    final noun = switch (language) {
      'de' => count == 1 ? 'Eintrag' : 'Einträge',
      'en' => count == 1 ? 'Record' : 'Records',
      'lb' => count == 1 ? 'Entrée' : 'Entréen',
      'ru' =>
        one
            ? 'запись'
            : few
            ? 'записи'
            : 'записей',
      'pl' =>
        count == 1
            ? 'wpis'
            : few
            ? 'wpisy'
            : 'wpisów',
      'tr' => 'kayıt',
      'uk' =>
        one
            ? 'запис'
            : few
            ? 'записи'
            : 'записів',
      _ => count == 1 ? 'Eintrag' : 'Einträge',
    };
    return '$count $noun';
  }

  static const _strings = <String, Map<String, String>>{
    'de': {
      'swipeFilters': 'Weitere Filter nach links wischen',
      'history': 'Fehlzeitenchronik',
      'semester': 'Halbjahr',
      'year': 'Schuljahr',
      'all': 'Alle',
      'days': 'Tage',
      'entries': 'Einträge',
      'newest': 'Neueste zuerst',
      'oldest': 'Älteste zuerst',
      'previousYear': 'Vorheriges Schuljahr',
      'nextYear': 'Nächstes Schuljahr',
      'empty':
          'Für diesen Zeitraum und Filter sind keine Fehlzeiten vorhanden.',
      'oldNoTime': 'Älterer Eintrag (ohne Uhrzeit)',
      'manageOld': 'Ältere Einträge verwalten',
    },
    'en': {
      'swipeFilters': 'Swipe left for more filters',
      'history': 'Absence history',
      'semester': 'Semester',
      'year': 'School year',
      'all': 'All',
      'days': 'Days',
      'entries': 'Records',
      'newest': 'Newest first',
      'oldest': 'Oldest first',
      'previousYear': 'Previous school year',
      'nextYear': 'Next school year',
      'empty': 'No absences match this period and filter.',
      'oldNoTime': 'Older record (without exact time)',
      'manageOld': 'Manage older records',
    },
    'lb': {
      'swipeFilters': 'No lénks wësche fir méi Filteren',
      'history': 'Absenzenhistorie',
      'semester': 'Hallefjoer',
      'year': 'Schouljoer',
      'all': 'All',
      'days': 'Deeg',
      'entries': 'Andräg',
      'newest': 'Neisten als éischt',
      'oldest': 'Eelsten als éischt',
      'previousYear': 'Viregt Schouljoer',
      'nextYear': 'Nächst Schouljoer',
      'empty': 'Keng Absenzen fir dësen Zäitraum an dëse Filter.',
      'oldNoTime': 'Alen Andrag (ouni genee Auerzäit)',
      'manageOld': 'Al Andräg verwalten',
    },
    'ru': {
      'swipeFilters': 'Проведи влево, чтобы увидеть другие фильтры',
      'history': 'История пропусков',
      'semester': 'Полугодие',
      'year': 'Учебный год',
      'all': 'Все',
      'days': 'Дни',
      'entries': 'Записи',
      'newest': 'Сначала новые',
      'oldest': 'Сначала старые',
      'previousYear': 'Предыдущий учебный год',
      'nextYear': 'Следующий учебный год',
      'empty': 'За этот период нет записей по выбранному фильтру.',
      'oldNoTime': 'Старая запись (без точного времени)',
      'manageOld': 'Управление старыми записями',
    },
    'pl': {
      'swipeFilters': 'Przesuń w lewo, aby zobaczyć więcej filtrów',
      'history': 'Historia nieobecności',
      'semester': 'Półrocze',
      'year': 'Rok szkolny',
      'all': 'Wszystkie',
      'days': 'Dni',
      'entries': 'Wpisy',
      'newest': 'Najnowsze najpierw',
      'oldest': 'Najstarsze najpierw',
      'previousYear': 'Poprzedni rok szkolny',
      'nextYear': 'Następny rok szkolny',
      'empty': 'Brak nieobecności dla wybranego okresu i filtra.',
      'oldNoTime': 'Starszy wpis (bez godziny)',
      'manageOld': 'Zarządzaj starszymi wpisami',
    },
    'tr': {
      'swipeFilters': 'Diğer filtreler için sola kaydır',
      'history': 'Devamsızlık geçmişi',
      'semester': 'Dönem',
      'year': 'Eğitim yılı',
      'all': 'Tümü',
      'days': 'Gün',
      'entries': 'Kayıtlar',
      'newest': 'Önce en yeni',
      'oldest': 'Önce en eski',
      'previousYear': 'Önceki eğitim yılı',
      'nextYear': 'Sonraki eğitim yılı',
      'empty': 'Bu dönem ve filtre için devamsızlık kaydı yok.',
      'oldNoTime': 'Eski kayıt (saat belirtilmemiş)',
      'manageOld': 'Eski kayıtları yönet',
    },
    'uk': {
      'swipeFilters': 'Проведіть ліворуч для інших фільтрів',
      'history': 'Історія пропусків',
      'semester': 'Півріччя',
      'year': 'Навчальний рік',
      'all': 'Усі',
      'days': 'Дні',
      'entries': 'Записи',
      'newest': 'Спочатку нові',
      'oldest': 'Спочатку старі',
      'previousYear': 'Попередній навчальний рік',
      'nextYear': 'Наступний навчальний рік',
      'empty': 'За вибраний період записів немає.',
      'oldNoTime': 'Старий запис (без точного часу)',
      'manageOld': 'Керувати старими записами',
    },
  };
}
