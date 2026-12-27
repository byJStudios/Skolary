import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_brand.dart';
import '../../core/app_version.dart';
import '../../core/skolary_assets.dart';
import '../../shared/widgets/skolary_credits.dart';
import '../../shared/widgets/web_source_offer.dart';

class SkolaryAcknowledgementsButton extends StatelessWidget {
  const SkolaryAcknowledgementsButton({super.key, required this.language});

  final String language;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    key: const ValueKey('skolary-acknowledgements'),
    icon: const Icon(Icons.favorite_border_rounded),
    label: Text(_copy(language).title),
    onPressed: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SkolaryAcknowledgementsPage(language: language),
      ),
    ),
  );
}

class SkolaryAcknowledgementsPage extends StatelessWidget {
  const SkolaryAcknowledgementsPage({super.key, required this.language});

  final String language;
  static bool _fontLicenseRegistered = false;

  static void _registerFontLicense() {
    if (_fontLicenseRegistered) return;
    _fontLicenseRegistered = true;
    LicenseRegistry.addLicense(() async* {
      final notice = await rootBundle.loadString('assets/pdf_fonts/NOTICE.txt');
      final license = await rootBundle.loadString(
        'assets/pdf_fonts/LICENSE-Noto.txt',
      );
      yield LicenseEntryWithLineBreaks(const [
        'Noto Sans (PDF)',
      ], '$notice\n\n$license');
    });
  }

  static const _licenseReview = true;

  Future<String> _loadSoftwareLicense() async {
    Future<String> read(String path) async {
      final bytes = await loadSkolaryAsset(path);
      return utf8.decode(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      );
    }

    final notice = await read('assets/legal/NOTICE.md');
    final license = await read('assets/legal/COPYING');
    return '$notice\n\n$license';
  }

  void _openSoftwareLicense(BuildContext context, String error) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Skolary · GPL-3.0-only')),
          body: SafeArea(
            child: FutureBuilder<String>(
              future: _loadSoftwareLicense(),
              builder: (context, snapshot) {
                if (snapshot.hasError) return Center(child: Text(error));
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                return SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: SelectableText(snapshot.data!),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openProject(
    BuildContext context,
    String error,
    String repository,
  ) async {
    try {
      if (await launchUrl(
        Uri.parse('https://github.com/$repository'),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {}
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = _copy(language);
    final theme = Theme.of(context);
    Widget section(String title, Widget content) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: theme.textTheme.titleMedium),
              const SizedBox(height: 10),
              content,
            ],
          ),
        ),
      ),
    );
    return Scaffold(
      appBar: AppBar(title: Text(copy.title)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                section(copy.development, const SkolaryCredits()),
                section(
                  'Lerntoolbox',
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Sebastian Schmidt',
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 6),
                      Text(copy.schmidt),
                    ],
                  ),
                ),
                section(
                  'Morphe',
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(copy.thanks),
                      const SizedBox(height: 12),
                      TextButton.icon(
                        onPressed: () =>
                            _openProject(context, copy.linkError, 'MorpheApp'),
                        icon: const Icon(Icons.open_in_new),
                        label: const Text('MorpheApp · GitHub'),
                      ),
                    ],
                  ),
                ),
                section(
                  'Mornye',
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        const {
                          "de": "Ein besonderer Dank gilt dem Mornye-Team für die wertvolle Inspiration und den gegenseitigen Austausch. JStudios unterstützt Mornye und die Idee, dass unabhängige Entwickler zusammenhalten und voneinander lernen.",
                          "en": "Special thanks to the Mornye team for the inspiration and the ideas we’ve shared. JStudios supports Mornye and believes independent developers should help and learn from each other.",
                          "lb": "E besonnesche Merci un d’Mornye-Team fir d’Inspiratioun an den Austausch. JStudios ënnerstëtzt Mornye an d’Iddi, datt onofhängeg Entwéckler zesummenhalen a vunenee léieren.",
                          "ru": "Особая благодарность команде Mornye за вдохновение и обмен идеями. JStudios поддерживает Mornye и идею взаимопомощи и обмена опытом между независимыми разработчиками.",
                          "pl": "Szczególne podziękowania dla zespołu Mornye za inspirację i wymianę pomysłów. JStudios wspiera Mornye i ideę wzajemnej pomocy oraz nauki wśród niezależnych twórców.",
                          "tr": "İlham ve fikir alışverişi için Mornye ekibine özel teşekkürler. JStudios, Mornye’yi ve bağımsız geliştiricilerin birbirini destekleyip birbirinden öğrenmesini savunuyor.",
                          "uk": "Особлива подяка команді Mornye за натхнення й обмін ідеями. JStudios підтримує Mornye та ідею взаємодопомоги й обміну досвідом між незалежними розробниками.",
                        }[language]!,
                      ),
                      const SizedBox(height: 12),
                      TextButton.icon(
                        onPressed: () => _openProject(
                          context,
                          copy.linkError,
                          'mornyeapp/Mornye',
                        ),
                        icon: const Icon(Icons.open_in_new),
                        label: const Text('Mornye · GitHub'),
                      ),
                    ],
                  ),
                ),
                section(
                  copy.technology,
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('Flutter · Dart · Material 3'),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        key: const ValueKey('skolary-third-party-licenses'),
                        onPressed: () {
                          _registerFontLicense();
                          showLicensePage(
                            context: context,
                            applicationName: SkolaryBrand.displayName,
                            applicationVersion: JStudiosAppVersion.name,
                          );
                        },
                        icon: const Icon(Icons.description_outlined),
                        label: Text(copy.licenses),
                      ),
                      if (_licenseReview) ...[
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          key: const ValueKey(
                            'skolary-software-license-review',
                          ),
                          onPressed: () =>
                              _openSoftwareLicense(context, copy.linkError),
                          icon: const Icon(Icons.gavel_outlined),
                          label: const Text('Skolary · GPL-3.0-only'),
                        ),
                        if (WebSourceOffer.available)
                          WebSourceOffer(language: language),
                      ],
                    ],
                  ),
                ),
                section(
                  copy.betaTesters,
                  Column(
                    key: const ValueKey('skolary-beta-tester-credits'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(copy.betaThanks),
                      const SizedBox(height: 12),
                      for (final name in const [
                        'Leon Bossert',
                        'Maksim Schneider',
                        'Maximilian Makarow',
                      ])
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(name, style: theme.textTheme.titleSmall),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

typedef _CreditsCopy = ({
  String title,
  String development,
  String schmidt,
  String thanks,
  String technology,
  String betaTesters,
  String betaThanks,
  String licenses,
  String linkError,
});

_CreditsCopy _copy(String language) => switch (language) {
  'de' => (
    betaTesters: 'Beta-Tester',
    betaThanks: 'Vielen Dank für eure Zeit, eure Tests und euer Feedback während der Entwicklung von Skolary!',
    title: 'Danksagungen & Mitwirkende',
    development: 'Entwicklung',
    schmidt: 'Entwicklung der ursprünglichen Lerntoolbox durch Sebastian Schmidt. Vielen Dank für die Grundlage des Entschuldigungsmoduls. Integration in Skolary: Julian Schmitz, JStudios.',
    thanks: 'Ein besonderer Dank gilt dem Morphe-Team. Schon kurz vor Beginn der Entwicklung des damaligen Schul-Managers habe ich mit euch zusammengearbeitet. Eure Arbeit und euer offener Umgang mit der Community sind eine wichtige Inspiration für Skolary. Vielen Dank dafür!',
    technology: 'Technische Grundlagen',
    licenses: 'Drittanbieter-Lizenzen',
    linkError: 'GitHub konnte nicht geöffnet werden.',
  ),
  'lb' => (
    betaTesters: 'Beta-Tester',
    betaThanks: 'Villmools Merci fir är Zäit, är Tester an äre Feedback wärend der Entwécklung vu Skolary!',
    title: 'Merci & Matwierkender',
    development: 'Entwécklung',
    schmidt: 'Entwécklung vun der ursprénglecher Lerntoolbox duerch de Sebastian Schmidt. Merci fir d’Grondlag vum Entschëllegungsmodul. Integratioun a Skolary: Julian Schmitz, JStudios.',
    thanks: 'E spezielle Merci un d’Morphe-Team. Kuerz virum Ufank vun der Entwécklung vum deemolege Schul-Manager hunn ech scho mat iech zesummegeschafft. Är Aarbecht an Ären oppenen Ëmgang mat der Community sinn eng wichteg Inspiratioun fir Skolary. Villmools Merci!',
    technology: 'Technesch Grondlagen',
    licenses: 'Drëttubidder-Lizenzen',
    linkError: 'GitHub konnt net opgemaach ginn.',
  ),
  'ru' => (
    betaTesters: 'Бета-тестировщики',
    betaThanks: 'Спасибо за ваше время, тестирование и обратную связь в процессе разработки Skolary!',
    title: 'Благодарности и участники',
    development: 'Разработка',
    schmidt: 'Себастьян Шмидт разработал оригинальную Lerntoolbox. Спасибо за основу модуля объяснительных записок. Интеграция в Skolary: Julian Schmitz, JStudios.',
    thanks: 'Особая благодарность команде Morphe. Незадолго до начала разработки тогдашнего Schul-Manager я уже сотрудничал с вами. Ваша работа и открытость к сообществу вдохновляют развитие Skolary. Большое спасибо!',
    technology: 'Технологии',
    licenses: 'Лицензии сторонних компонентов',
    linkError: 'Не удалось открыть GitHub.',
  ),
  'pl' => (
    betaTesters: 'Beta-testerzy',
    betaThanks: 'Dziękujemy za poświęcony czas, testowanie i uwagi podczas tworzenia Skolary!',
    title: 'Podziękowania i twórcy',
    development: 'Rozwój',
    schmidt: 'Sebastian Schmidt stworzył oryginalną Lerntoolbox. Dziękuję za podstawę modułu usprawiedliwień. Integracja ze Skolary: Julian Schmitz, JStudios.',
    thanks: 'Szczególne podziękowania dla zespołu Morphe. Współpracowałem z wami jeszcze krótko przed rozpoczęciem prac nad ówczesnym Schul-Managerem. Wasza praca i otwartość na społeczność są ważną inspiracją dla Skolary. Dziękuję!',
    technology: 'Technologie',
    licenses: 'Licencje komponentów zewnętrznych',
    linkError: 'Nie udało się otworzyć GitHuba.',
  ),
  'tr' => (
    betaTesters: 'Beta test kullanıcıları',
    betaThanks: 'Skolary\'nin geliştirilmesi sırasında ayırdığınız zaman, testleriniz ve geri bildirimleriniz için teşekkür ederiz!',
    title: 'Teşekkürler ve katkıda bulunanlar',
    development: 'Geliştirme',
    schmidt: 'Orijinal Lerntoolbox, Sebastian Schmidt tarafından geliştirildi. Mazeret modülünün temelini sağladığı için teşekkür ederim. Skolary entegrasyonu: Julian Schmitz, JStudios.',
    thanks: 'Morphe ekibine özel teşekkürler. O zamanki Schul-Manager projesinin geliştirilmesine başlamadan kısa bir süre önce sizinle çalışmıştım. Çalışmanız ve topluluğa açık yaklaşımınız Skolary için önemli bir ilham kaynağı. Çok teşekkürler!',
    technology: 'Teknolojiler',
    licenses: 'Üçüncü taraf lisansları',
    linkError: 'GitHub açılamadı.',
  ),
  'uk' => (
    betaTesters: 'Бета-тестувальники',
    betaThanks:
        'Дякуємо за ваш час, тестування та відгуки під час розробки Skolary!',
    title: 'Подяки та учасники',
    development: 'Розробка',
    schmidt: 'Себастьян Шмідт розробив оригінальну Lerntoolbox. Дякую за основу модуля пояснювальних записок. Інтеграція в Skolary: Julian Schmitz, JStudios.',
    thanks: 'Особлива подяка команді Morphe. Незадовго до початку розробки тодішнього Schul-Manager я вже співпрацював із вами. Ваша робота й відкритість до спільноти надихають розвиток Skolary. Щиро дякую!',
    technology: 'Технології',
    licenses: 'Ліцензії сторонніх компонентів',
    linkError: 'Не вдалося відкрити GitHub.',
  ),
  _ => (
    title: 'Acknowledgements & contributors',
    betaTesters: 'Beta testers',
    betaThanks: 'Thank you for your time, testing and feedback throughout the development of Skolary!',
    development: 'Development',
    schmidt: 'Sebastian Schmidt developed the original Lerntoolbox. Thank you for the foundation of the excuse-note module. Integration into Skolary: Julian Schmitz, JStudios.',
    thanks: 'A special thank you to the Morphe team. I had the opportunity to work with you shortly before starting development of what was then called Schul-Manager. Your work and your open approach to the community are an important inspiration for Skolary. Thank you!',
    technology: 'Technologies',
    licenses: 'Third-party licenses',
    linkError: 'Could not open GitHub.',
  ),
};
