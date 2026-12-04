import 'package:shared_preferences/shared_preferences.dart';

import 'app_strings.dart';

/// Separate device-local preference before account authentication.
class LoginLanguagePreference {
  LoginLanguagePreference({SharedPreferencesAsync? preferences})
    : _prefs = preferences ?? SharedPreferencesAsync();
  final SharedPreferencesAsync _prefs;
  Future<void> _writes = Future.value();
  static const key = 'skolary.login.language.v1';
  static const pendingAppearanceKey = 'skolary.login.appearance-pending.v1';

  // Only a device-local flow marker, never an account design preference.
  Future<bool> hasPendingAppearance() async =>
      await _prefs.getBool(pendingAppearanceKey) == true;

  Future<void> confirmInitialWithPendingAppearance(String value) async {
    await _prefs.setBool(pendingAppearanceKey, true);
    await confirmInitial(value);
  }

  Future<void> clearPendingAppearance() => _prefs.remove(pendingAppearanceKey);
  static bool supported(String value) =>
      value == 'system' || AppStrings.languageNames.containsKey(value);
  Future<String?> loadStored() async {
    final value = await _prefs.getString(key);
    return value != null && supported(value) ? value : null;
  }

  Future<String> load() async => await loadStored() ?? 'system';
  Future<void> confirmInitial(String value) async {
    if (!AppStrings.languageNames.containsKey(value)) {
      throw ArgumentError('Explicit language required.');
    }
    await save(value);
    if (await loadStored() != value) {
      throw StateError('Language not persisted.');
    }
  }

  Future<void> save(String value) async {
    if (!supported(value)) throw ArgumentError('Unsupported login language');
    final write = _writes.then((_) => _prefs.setString(key, value));
    _writes = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    await write;
  }

  static String resolve(String preference, String system) =>
      preference != 'system' && supported(preference)
      ? preference
      : AppStrings.languageNames.containsKey(system)
      ? system
      : 'de';
}

enum LoginMessage {
  chooseInitialLanguage,
  continueLanguage,
  system,
  language,
  exit,
  restore,
  welcome,
  internet,
  busy,
  loginCloud,
  login,
  noCloud,
  stay,
  retry,
  approval,
  signedIn,
  missingKey,
  inviteHint,
  invite,
  activate,
  switchAccount,
  privacy,
  terms,
  restoreFailed,
  loginFailed,
  invalidInvite,
  admissionDenied,
  admissionUnavailable,
  activateFailed,
  exitFailed,
  logoutFailed,
  preferenceFailed,
}

class LoginStrings {
  const LoginStrings(this.language);
  final String language;
  String call(LoginMessage message) =>
      (_strings[language] ?? _strings['de']!)[message]!;
  static const _strings = <String, Map<LoginMessage, String>>{
    'de': {
      LoginMessage.admissionDenied: "Für dieses Konto ist noch keine gültige Freigabe vorhanden. Bitte wende dich an JStudios.",
      LoginMessage.admissionUnavailable: "Die Freigabe konnte nicht geprüft werden. Prüfe deine Verbindung und versuche es erneut.",
      LoginMessage.chooseInitialLanguage: "Wähle deine Sprache",
      LoginMessage.continueLanguage: "Weiter",
      LoginMessage.system: "Systemsprache",
      LoginMessage.language: "Sprache",
      LoginMessage.exit: "Browser-Sitzung wird beendet. Falls die Seite nicht neu startet, schließe den Tab.",
      LoginMessage.restore: "Microsoft-Sitzung wird sicher überprüft …",
      LoginMessage.welcome:
          "Melde dich mit deinem schulischen Microsoft-365-Konto an.",
      LoginMessage.internet: "Eine neue Sitzung benötigt Internet. Lokale Schuldaten bleiben im Browser gespeichert.",
      LoginMessage.busy: "Anmeldung läuft …",
      LoginMessage.loginCloud: "Mit Microsoft 365 und OneDrive anmelden",
      LoginMessage.login: "Mit Microsoft 365 anmelden",
      LoginMessage.noCloud: "Ohne OneDrive anmelden",
      LoginMessage.stay: "Auf deinem eigenen Gerät kannst du angemeldet bleiben. Microsoft kann bei Ablauf oder geänderten Sicherheitsrichtlinien eine erneute Anmeldung verlangen.",
      LoginMessage.retry: "Sitzung erneut prüfen",
      LoginMessage.approval: "JStudios-Freigabe erforderlich",
      LoginMessage.signedIn: "Microsoft-Anmeldung erfolgreich.",
      LoginMessage.missingKey:
          "Dieser Build enthält keinen öffentlichen JStudios-Prüfschlüssel.",
      LoginMessage.inviteHint:
          "Bitte deinen persönlichen Einladungscode eingeben.",
      LoginMessage.invite: "Einladungscode",
      LoginMessage.activate: "Freigabe aktivieren",
      LoginMessage.switchAccount: "Anderes Microsoft-Konto verwenden",
      LoginMessage.privacy: "Datenschutz",
      LoginMessage.terms: "Nutzungsbedingungen",
      LoginMessage.restoreFailed: "Die Sitzung konnte nicht automatisch wiederhergestellt werden. Prüfe deine Verbindung oder melde dich erneut an.",
      LoginMessage.loginFailed: "Die Anmeldung konnte nicht abgeschlossen werden. Prüfe dein Konto und deine Verbindung.",
      LoginMessage.invalidInvite: "Dieser Einladungscode ist ungültig, abgelaufen oder gehört nicht zu deinem Microsoft-365-Konto.",
      LoginMessage.activateFailed: "Die Freigabe konnte nicht aktiviert werden. Bitte versuche es erneut.",
      LoginMessage.exitFailed:
          "Bitte schließe diesen Tab und öffne Skolary erneut.",
      LoginMessage.logoutFailed: "Die Sitzung konnte nicht beendet werden.",
      LoginMessage.preferenceFailed:
          "Die Sprache konnte nicht dauerhaft gespeichert werden.",
    },
    'en': {
      LoginMessage.admissionDenied:
          "This account does not have a valid approval yet. Contact JStudios.",
      LoginMessage.admissionUnavailable:
          "Could not check your approval. Check your connection and try again.",
      LoginMessage.chooseInitialLanguage: "Choose your language",
      LoginMessage.continueLanguage: "Continue",
      LoginMessage.system: "System language",
      LoginMessage.language: "Language",
      LoginMessage.exit: "Closing the browser session. If the page does not restart, close the tab.",
      LoginMessage.restore: "Verifying your Microsoft session securely …",
      LoginMessage.welcome: "Sign in with your school Microsoft 365 account.",
      LoginMessage.internet: "A new session requires internet access. Local school records remain stored in the browser.",
      LoginMessage.busy: "Signing in …",
      LoginMessage.loginCloud: "Sign in with Microsoft 365 and OneDrive",
      LoginMessage.login: "Sign in with Microsoft 365",
      LoginMessage.noCloud: "Sign in without OneDrive",
      LoginMessage.stay: "On your own device, you can stay signed in. Microsoft may require sign-in again when a session expires or security policies change.",
      LoginMessage.retry: "Check session again",
      LoginMessage.approval: "JStudios approval required",
      LoginMessage.signedIn: "Microsoft sign-in successful.",
      LoginMessage.missingKey:
          "This build does not contain a public JStudios verification key.",
      LoginMessage.inviteHint: "Enter your personal invitation code.",
      LoginMessage.invite: "Invitation code",
      LoginMessage.activate: "Activate access",
      LoginMessage.switchAccount: "Use another Microsoft account",
      LoginMessage.privacy: "Privacy",
      LoginMessage.terms: "Terms of use",
      LoginMessage.restoreFailed: "The session could not be restored automatically. Check your connection or sign in again.",
      LoginMessage.loginFailed:
          "Sign-in could not be completed. Check your account and connection.",
      LoginMessage.invalidInvite: "This invitation code is invalid, expired or does not belong to your Microsoft 365 account.",
      LoginMessage.activateFailed:
          "Access could not be activated. Please try again.",
      LoginMessage.exitFailed: "Close this tab and open Skolary again.",
      LoginMessage.logoutFailed: "The session could not be closed.",
      LoginMessage.preferenceFailed:
          "Your language preference could not be saved.",
    },
    'lb': {
      LoginMessage.admissionDenied: "Fir dëse Kont gëtt et nach keng valabel Fräigab. Kontaktéier JStudios.",
      LoginMessage.admissionUnavailable: "D'Fräigab konnt net gepréift ginn. Préif deng Verbindung a probéier nach eng Kéier.",
      LoginMessage.chooseInitialLanguage: "Wiel deng Sprooch",
      LoginMessage.continueLanguage: "Weider",
      LoginMessage.system: "Systemsprooch",
      LoginMessage.language: "Sprooch",
      LoginMessage.exit: "D'Browsersessioun gëtt ofgeschloss. Wann d'Säit net nei start, maach den Tab zou.",
      LoginMessage.restore: "D'Microsoft-Sessioun gëtt sécher iwwerpréift …",
      LoginMessage.welcome:
          "Mell dech mat dengem schoulesche Microsoft-365-Kont un.",
      LoginMessage.internet: "Eng nei Sessioun brauch Internet. Lokal Schouldate bleiwen am Browser gespäichert.",
      LoginMessage.busy: "Umeldung leeft …",
      LoginMessage.loginCloud: "Mat Microsoft 365 an OneDrive umellen",
      LoginMessage.login: "Mat Microsoft 365 umellen",
      LoginMessage.noCloud: "Ouni OneDrive umellen",
      LoginMessage.stay: "Op dengem eegenen Apparat kanns du ugemellt bleiwen. Microsoft kann eng nei Umeldung verlaangen, wann d'Sessioun ofleeft oder d'Sécherheetsreegele sech änneren.",
      LoginMessage.retry: "Sessioun nach eng Kéier préiwen",
      LoginMessage.approval: "Fräigab vu JStudios néideg",
      LoginMessage.signedIn: "Microsoft-Umeldung erfollegräich.",
      LoginMessage.missingKey:
          "Dës Versioun enthält keen ëffentleche JStudios-Préifschlëssel.",
      LoginMessage.inviteHint: "Gëff däi perséinlechen Invitatiounscode an.",
      LoginMessage.invite: "Invitatiounscode",
      LoginMessage.activate: "Zougang aktivéieren",
      LoginMessage.switchAccount: "En anere Microsoft-Kont benotzen",
      LoginMessage.privacy: "Dateschutz",
      LoginMessage.terms: "Benotzungsbedéngungen",
      LoginMessage.restoreFailed: "D'Sessioun konnt net automatesch restauréiert ginn. Préif deng Verbindung oder mell dech nach eng Kéier un.",
      LoginMessage.loginFailed: "D'Umeldung konnt net ofgeschloss ginn. Préif däi Kont an deng Verbindung.",
      LoginMessage.invalidInvite: "Dësen Invitatiounscode ass ongëlteg, ofgelaf oder gehéiert net zu dengem Microsoft-365-Kont.",
      LoginMessage.activateFailed:
          "Den Zougang konnt net aktivéiert ginn. Probéier et nach eng Kéier.",
      LoginMessage.exitFailed: "Maach dësen Tab zou a maach Skolary nei op.",
      LoginMessage.logoutFailed: "D'Sessioun konnt net ofgeschloss ginn.",
      LoginMessage.preferenceFailed:
          "D'Sproochastellung konnt net dauerhaft gespäichert ginn.",
    },
    'ru': {
      LoginMessage.admissionDenied: "Для этой учётной записи пока нет действующего разрешения. Обратись в JStudios.",
      LoginMessage.admissionUnavailable: "Не удалось проверить разрешение. Проверь подключение и повтори попытку.",
      LoginMessage.chooseInitialLanguage: "Выбери свой язык",
      LoginMessage.continueLanguage: "Продолжить",
      LoginMessage.system: "Язык системы",
      LoginMessage.language: "Язык",
      LoginMessage.exit: "Сеанс браузера завершается. Если страница не перезапустится, закрой вкладку.",
      LoginMessage.restore: "Безопасная проверка сеанса Microsoft …",
      LoginMessage.welcome:
          "Войди с помощью школьной учётной записи Microsoft 365.",
      LoginMessage.internet: "Для нового сеанса нужен интернет. Локальные школьные данные остаются в браузере.",
      LoginMessage.busy: "Выполняется вход …",
      LoginMessage.loginCloud: "Войти через Microsoft 365 и OneDrive",
      LoginMessage.login: "Войти через Microsoft 365",
      LoginMessage.noCloud: "Войти без OneDrive",
      LoginMessage.stay: "На личном устройстве можно оставаться в системе. При истечении сеанса или изменении политики безопасности Microsoft может потребовать повторный вход.",
      LoginMessage.retry: "Проверить сеанс снова",
      LoginMessage.approval: "Требуется разрешение JStudios",
      LoginMessage.signedIn: "Вход в Microsoft выполнен.",
      LoginMessage.missingKey:
          "В этой сборке отсутствует открытый ключ проверки JStudios.",
      LoginMessage.inviteHint: "Введи свой личный код приглашения.",
      LoginMessage.invite: "Код приглашения",
      LoginMessage.activate: "Активировать доступ",
      LoginMessage.switchAccount:
          "Использовать другую учётную запись Microsoft",
      LoginMessage.privacy: "Конфиденциальность",
      LoginMessage.terms: "Условия использования",
      LoginMessage.restoreFailed: "Не удалось автоматически восстановить сеанс. Проверь подключение или войди снова.",
      LoginMessage.loginFailed:
          "Не удалось завершить вход. Проверь учётную запись и подключение.",
      LoginMessage.invalidInvite: "Код приглашения недействителен, просрочен или не относится к твоей учётной записи Microsoft 365.",
      LoginMessage.activateFailed:
          "Не удалось активировать доступ. Повтори попытку.",
      LoginMessage.exitFailed: "Закрой эту вкладку и снова открой Skolary.",
      LoginMessage.logoutFailed: "Не удалось завершить сеанс.",
      LoginMessage.preferenceFailed: "Не удалось сохранить выбранный язык.",
    },
    'pl': {
      LoginMessage.admissionDenied: "To konto nie ma jeszcze ważnej zgody na dostęp. Skontaktuj się z JStudios.",
      LoginMessage.admissionUnavailable: "Nie udało się sprawdzić dostępu. Sprawdź połączenie i spróbuj ponownie.",
      LoginMessage.chooseInitialLanguage: "Wybierz język",
      LoginMessage.continueLanguage: "Dalej",
      LoginMessage.system: "Język systemu",
      LoginMessage.language: "Język",
      LoginMessage.exit: "Trwa zamykanie sesji przeglądarki. Jeśli strona nie uruchomi się ponownie, zamknij kartę.",
      LoginMessage.restore: "Bezpieczne sprawdzanie sesji Microsoft …",
      LoginMessage.welcome: "Zaloguj się na szkolne konto Microsoft 365.",
      LoginMessage.internet: "Nowa sesja wymaga internetu. Lokalne dane szkolne pozostają w przeglądarce.",
      LoginMessage.busy: "Logowanie …",
      LoginMessage.loginCloud: "Zaloguj się przez Microsoft 365 i OneDrive",
      LoginMessage.login: "Zaloguj się przez Microsoft 365",
      LoginMessage.noCloud: "Zaloguj się bez OneDrive",
      LoginMessage.stay: "Na własnym urządzeniu możesz pozostać zalogowanym. Po wygaśnięciu sesji lub zmianie zasad bezpieczeństwa Microsoft może wymagać ponownego logowania.",
      LoginMessage.retry: "Sprawdź sesję ponownie",
      LoginMessage.approval: "Wymagane zatwierdzenie JStudios",
      LoginMessage.signedIn: "Logowanie do Microsoft powiodło się.",
      LoginMessage.missingKey:
          "Ta wersja nie zawiera publicznego klucza weryfikacyjnego JStudios.",
      LoginMessage.inviteHint: "Wpisz swój osobisty kod zaproszenia.",
      LoginMessage.invite: "Kod zaproszenia",
      LoginMessage.activate: "Aktywuj dostęp",
      LoginMessage.switchAccount: "Użyj innego konta Microsoft",
      LoginMessage.privacy: "Prywatność",
      LoginMessage.terms: "Warunki użytkowania",
      LoginMessage.restoreFailed: "Nie udało się automatycznie przywrócić sesji. Sprawdź połączenie lub zaloguj się ponownie.",
      LoginMessage.loginFailed:
          "Nie udało się ukończyć logowania. Sprawdź konto i połączenie.",
      LoginMessage.invalidInvite: "Kod zaproszenia jest nieprawidłowy, wygasł lub nie należy do Twojego konta Microsoft 365.",
      LoginMessage.activateFailed:
          "Nie udało się aktywować dostępu. Spróbuj ponownie.",
      LoginMessage.exitFailed: "Zamknij tę kartę i otwórz Skolary ponownie.",
      LoginMessage.logoutFailed: "Nie udało się zakończyć sesji.",
      LoginMessage.preferenceFailed:
          "Nie udało się trwale zapisać ustawienia języka.",
    },
    'tr': {
      LoginMessage.admissionDenied: "Bu hesap için henüz geçerli bir erişim izni yok. JStudios ile iletişime geç.",
      LoginMessage.admissionUnavailable: "Erişim izni kontrol edilemedi. Bağlantını kontrol et ve tekrar dene.",
      LoginMessage.chooseInitialLanguage: "Dilini seç",
      LoginMessage.continueLanguage: "Devam et",
      LoginMessage.system: "Sistem dili",
      LoginMessage.language: "Dil",
      LoginMessage.exit: "Tarayıcı oturumu kapatılıyor. Sayfa yeniden açılmazsa sekmeyi kapat.",
      LoginMessage.restore: "Microsoft oturumu güvenli biçimde doğrulanıyor …",
      LoginMessage.welcome: "Okuluna ait Microsoft 365 hesabınla oturum aç.",
      LoginMessage.internet: "Yeni bir oturum için internet gerekir. Yerel okul verilerin tarayıcıda saklanmaya devam eder.",
      LoginMessage.busy: "Oturum açılıyor …",
      LoginMessage.loginCloud: "Microsoft 365 ve OneDrive ile oturum aç",
      LoginMessage.login: "Microsoft 365 ile oturum aç",
      LoginMessage.noCloud: "OneDrive olmadan oturum aç",
      LoginMessage.stay: "Kendi cihazında oturumu açık tutabilirsin. Oturum süresi dolduğunda veya güvenlik ilkeleri değiştiğinde Microsoft yeniden giriş isteyebilir.",
      LoginMessage.retry: "Oturumu yeniden kontrol et",
      LoginMessage.approval: "JStudios onayı gerekli",
      LoginMessage.signedIn: "Microsoft oturumu başarıyla açıldı.",
      LoginMessage.missingKey:
          "Bu sürüm genel JStudios doğrulama anahtarı içermiyor.",
      LoginMessage.inviteHint: "Kişisel davet kodunu gir.",
      LoginMessage.invite: "Davet kodu",
      LoginMessage.activate: "Erişimi etkinleştir",
      LoginMessage.switchAccount: "Başka bir Microsoft hesabı kullan",
      LoginMessage.privacy: "Gizlilik",
      LoginMessage.terms: "Kullanım koşulları",
      LoginMessage.restoreFailed: "Oturum otomatik olarak geri yüklenemedi. Bağlantını kontrol et veya yeniden oturum aç.",
      LoginMessage.loginFailed:
          "Oturum açılamadı. Hesabını ve bağlantını kontrol et.",
      LoginMessage.invalidInvite: "Bu davet kodu geçersiz, süresi dolmuş veya Microsoft 365 hesabına ait değil.",
      LoginMessage.activateFailed:
          "Erişim etkinleştirilemedi. Lütfen yeniden dene.",
      LoginMessage.exitFailed: "Bu sekmeyi kapat ve Skolary’yi yeniden aç.",
      LoginMessage.logoutFailed: "Oturum kapatılamadı.",
      LoginMessage.preferenceFailed: "Dil tercihi kalıcı olarak kaydedilemedi.",
    },
    'uk': {
      LoginMessage.admissionDenied: "Для цього облікового запису ще немає чинного дозволу. Звернися до JStudios.",
      LoginMessage.admissionUnavailable: "Не вдалося перевірити дозвіл. Перевір підключення та повтори спробу.",
      LoginMessage.chooseInitialLanguage: "Виберіть мову",
      LoginMessage.continueLanguage: "Продовжити",
      LoginMessage.system: "Мова системи",
      LoginMessage.language: "Мова",
      LoginMessage.exit: "Сеанс браузера завершується. Якщо сторінка не перезапуститься, закрийте вкладку.",
      LoginMessage.restore: "Безпечна перевірка сеансу Microsoft …",
      LoginMessage.welcome:
          "Увійдіть за допомогою шкільного облікового запису Microsoft 365.",
      LoginMessage.internet: "Для нового сеансу потрібен інтернет. Локальні шкільні дані залишаються в браузері.",
      LoginMessage.busy: "Виконується вхід …",
      LoginMessage.loginCloud: "Увійти через Microsoft 365 і OneDrive",
      LoginMessage.login: "Увійти через Microsoft 365",
      LoginMessage.noCloud: "Увійти без OneDrive",
      LoginMessage.stay: "На власному пристрої можна залишатися в системі. Після завершення строку дії сеансу або зміни правил безпеки Microsoft може вимагати повторний вхід.",
      LoginMessage.retry: "Перевірити сеанс ще раз",
      LoginMessage.approval: "Потрібен дозвіл JStudios",
      LoginMessage.signedIn: "Вхід у Microsoft успішний.",
      LoginMessage.missingKey:
          "Ця збірка не містить відкритого ключа перевірки JStudios.",
      LoginMessage.inviteHint: "Введіть особистий код запрошення.",
      LoginMessage.invite: "Код запрошення",
      LoginMessage.activate: "Активувати доступ",
      LoginMessage.switchAccount: "Використати інший обліковий запис Microsoft",
      LoginMessage.privacy: "Конфіденційність",
      LoginMessage.terms: "Умови використання",
      LoginMessage.restoreFailed: "Не вдалося автоматично відновити сеанс. Перевірте з'єднання або увійдіть знову.",
      LoginMessage.loginFailed:
          "Не вдалося завершити вхід. Перевірте обліковий запис і з'єднання.",
      LoginMessage.invalidInvite: "Код запрошення недійсний, прострочений або не належить вашому обліковому запису Microsoft 365.",
      LoginMessage.activateFailed:
          "Не вдалося активувати доступ. Спробуйте ще раз.",
      LoginMessage.exitFailed:
          "Закрийте цю вкладку та знову відкрийте Skolary.",
      LoginMessage.logoutFailed: "Не вдалося завершити сеанс.",
      LoginMessage.preferenceFailed: "Не вдалося зберегти вибрану мову.",
    },
  };
}
