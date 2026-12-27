import '../../core/app_version.dart';
import '../../core/updates/ota_native_service.dart';
import 'ota_surface.dart';
import 'ota_text.dart';
import 'ota_history.dart';

import 'dart:async';
import 'dart:io' show Platform;

import 'package:material_ui/material_ui.dart';

import '../../shared/design/glass_theme.dart';

import '../../core/updates/ota_panel_model.dart';

import 'ota_workspace_host_native.dart';

class OtaUpdatePanel extends StatefulWidget {
  const OtaUpdatePanel({
    super.key,
    required this.language,
    this.openSession,
    this.showHeading = true,
  });
  static bool isAvailable(BuildContext context) =>
      OtaWorkspaceScope.maybeOf(context) != null;

  static String statusLabel(BuildContext context, String language) {
    final workspace = OtaWorkspaceScope.maybeOf(context);
    final state = workspace?.controller?.phase ?? OtaPhase.idle;
    final phase = workspace?.checking == true
        ? OtaPhase.checking
        : workspace?.failed == true && state != OtaPhase.rejected
        ? OtaPhase.failed
        : state;
    return updateSummary(phase, language);
  }

  static String updateSummary(OtaPhase phase, String language) {
    String tr(
      String de,
      String en,
      String lb,
      String ru,
      String pl,
      String tr,
      String uk,
    ) => switch (language) {
      'de' => de,
      'lb' => lb,
      'ru' => ru,
      'pl' => pl,
      'tr' => tr,
      'uk' => uk,
      _ => en,
    };
    return switch (phase) {
      OtaPhase.idle => tr(
        'Noch nicht geprüft',
        'Not checked yet',
        'Nach net iwwerpréift',
        'Ещё не проверено',
        'Jeszcze nie sprawdzono',
        'Henüz kontrol edilmedi',
        'Ще не перевірено',
      ),
      OtaPhase.checking => tr(
        'Suche nach Updates …',
        'Checking for updates …',
        'Sichen no Aktualiséierungen …',
        'Поиск обновлений …',
        'Sprawdzanie aktualizacji …',
        'Güncellemeler denetleniyor …',
        'Пошук оновлень …',
      ),
      OtaPhase.current => tr(
        'Auf dem neuesten Stand',
        'Up to date',
        'Um neiste Stand',
        'Установлена последняя версия',
        'Wersja aktualna',
        'Güncel',
        'Встановлено останню версію',
      ),
      OtaPhase.available => tr(
        'Update verfügbar',
        'Update available',
        'Aktualiséierung verfügbar',
        'Доступно обновление',
        'Dostępna aktualizacja',
        'Güncelleme var',
        'Доступне оновлення',
      ),
      OtaPhase.manualUpgradeRequired => tr(
        'Manuelles Update erforderlich',
        'Manual update required',
        'Manuell Aktualiséierung néideg',
        'Требуется ручное обновление',
        'Wymagana ręczna aktualizacja',
        'Elle güncelleme gerekli',
        'Потрібне ручне оновлення',
      ),
      OtaPhase.unavailable => tr(
        'Kein Update für dieses Gerät',
        'No update for this device',
        'Keng Aktualiséierung fir dësen Apparat',
        'Нет обновлений для устройства',
        'Brak aktualizacji dla tego urządzenia',
        'Bu cihaz için güncelleme yok',
        'Для цього пристрою немає оновлень',
      ),
      OtaPhase.rejected => tr(
        'Verifizierung fehlgeschlagen',
        'Verification failed',
        'Verifikatioun feelgeschloen',
        'Не удалось подтвердить подлинность',
        'Weryfikacja nie powiodła się',
        'Doğrulama başarısız',
        'Не вдалося підтвердити справжність',
      ),
      OtaPhase.downloading => tr(
        'Download läuft …',
        'Downloading …',
        'Erofluede leeft …',
        'Загрузка …',
        'Pobieranie …',
        'İndiriliyor …',
        'Завантаження …',
      ),
      OtaPhase.staged => tr(
        'Download geprüft',
        'Download verified',
        'Download iwwerpréift',
        'Загрузка проверена',
        'Pobrany plik zweryfikowany',
        'İndirme doğrulandı',
        'Завантаження перевірено',
      ),
      OtaPhase.failed => tr(
        'Prüfung oder Download fehlgeschlagen',
        'Check or download failed',
        'Kontroll oder Download feelgeschloen',
        'Ошибка проверки или загрузки',
        'Błąd sprawdzania lub pobierania',
        'Denetim veya indirme başarısız',
        'Помилка перевірки або завантаження',
      ),
    };
  }

  final bool showHeading;
  final String language;
  final Future<OtaUpdatePanelSession> Function()? openSession;

  @override
  State<OtaUpdatePanel> createState() => _OtaUpdatePanelState();
}

class _OtaUpdatePanelState extends State<OtaUpdatePanel> {
  final _installedNotes = <String, Future<String?>>{};
  OtaUpdatePanelSession? _session;
  bool _opening = false;
  bool _openFailed = false;

  String t(OtaText key) => key.inLanguage(widget.language);

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _check() async {
    if (_opening) return;
    if (_session == null) {
      setState(() {
        _opening = true;
        _openFailed = false;
      });
      try {
        final session = await widget.openSession!();
        if (!mounted) {
          await session.close();
          return;
        }
        _session = session;
        session.controller.addListener(_changed);
      } catch (_) {
        _openFailed = true;
      } finally {
        if (mounted) setState(() => _opening = false);
      }
    }
    if (mounted) await _session?.controller.check();
  }

  Future<void> _closeSession(OtaUpdatePanelSession session) async {
    try {
      await session.close();
    } catch (_) {
      // No app data or existing installation was changed. Do not surface
      // private file paths from a failed staging cleanup.
    }
  }

  @override
  void dispose() {
    final session = _session;
    if (session != null) {
      session.controller.removeListener(_changed);
      unawaited(_closeSession(session));
    }
    super.dispose();
  }

  String _status(OtaPhase phase) => switch (phase) {
    OtaPhase.idle => '',
    OtaPhase.checking => t(OtaText.searching),
    OtaPhase.current => t(OtaText.current),
    OtaPhase.available => t(OtaText.available),
    OtaPhase.manualUpgradeRequired => t(OtaText.manual),
    OtaPhase.unavailable => t(OtaText.unavailable),
    OtaPhase.rejected => t(OtaText.rejected),
    OtaPhase.downloading => t(OtaText.downloading),
    OtaPhase.staged => t(OtaText.staged),
    OtaPhase.failed => t(OtaText.error),
  };

  @override
  Widget build(BuildContext context) {
    final scope = OtaWorkspaceScope.scopeOf(context);
    final workspace = scope?.notifier;
    if (workspace == null && widget.openSession == null) {
      return const SizedBox.shrink();
    }
    final c = workspace?.controller ?? _session?.controller;
    final manifest = c?.manifest;
    final channel = OtaNativeConfiguration.fromBuild()?.trust.channel.name;
    final checked = workspace?.lastAttempt?.toLocal();
    final dates = MaterialLocalizations.of(context);
    final busy =
        _opening || (workspace?.checking ?? false) || (c?.busy ?? false);
    final phase = c?.phase ?? OtaPhase.idle;
    final install = c is OtaInstallModel && c.canInstall
        ? scope?.installUpdate
        : null;
    final message = (_openFailed || (workspace?.failed ?? false))
        ? _status(OtaPhase.failed)
        : phase == OtaPhase.staged && install != null
        ? t(OtaText.ready)
        : _status(phase);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final actions = <Widget>[
      if (phase == OtaPhase.available) ...[
        FilledButton.icon(
          key: const ValueKey('ota-download'),
          onPressed: busy
              ? null
              : install != null
              ? () => install(context)
              : c!.download,
          icon: const Icon(Icons.download),
          label: Text(install != null ? t(OtaText.now) : t(OtaText.download)),
        ),
      ],
      if (c?.cancellable == true && scope?.installing != true)
        TextButton(onPressed: c!.cancel, child: Text(t(OtaText.cancel))),
      if (phase == OtaPhase.staged && install != null)
        FilledButton.icon(
          key: const ValueKey('ota-install'),
          onPressed: busy ? null : () => install(context),
          icon: const Icon(Icons.system_update_alt),
          label: Text(t(OtaText.install)),
        ),
      if (phase == OtaPhase.staged &&
          install == null &&
          scope?.reviewStaged != null)
        OutlinedButton(
          key: const ValueKey('ota-review'),
          onPressed: busy ? null : () => scope!.reviewStaged!(context),
          child: Text(t(OtaText.review)),
        ),
      if (phase == OtaPhase.staged)
        TextButton(
          onPressed: busy ? null : c!.discard,
          child: Text(t(OtaText.discard)),
        ),
    ];
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showHeading) ...[
          Row(
            children: [
              Icon(
                Icons.system_update_alt,
                color: JStudiosV073GlassTheme.illustration(context),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text('Updates', style: theme.textTheme.titleLarge),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        if (widget.showHeading) ...[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              Chip(
                avatar: const Icon(Icons.info_outline, size: 18),
                label: Text(
                  'Skolary ${JStudiosAppVersion.name} b${JStudiosAppVersion.build}',
                ),
              ),
              if (channel != null)
                Chip(
                  avatar: const Icon(Icons.hub_outlined, size: 18),
                  label: Text(channel),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (channel != null)
            FutureBuilder<String?>(
              future: _installedNotes.putIfAbsent(
                widget.language,
                () => OtaHistory(channel).installedNotes(widget.language),
              ),
              builder: (_, snapshot) => snapshot.data == null
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(snapshot.data!),
                    ),
            ),
          if (checked != null)
            Text(
              '${t(OtaText.check)} · ${dates.formatMediumDate(checked)} ${dates.formatTimeOfDay(TimeOfDay.fromDateTime(checked))}',
            ),
          const SizedBox(height: 12),
        ],
        if ((widget.showHeading || phase != OtaPhase.available) &&
            phase != OtaPhase.downloading &&
            phase != OtaPhase.staged)
          OutlinedButton.icon(
            key: const ValueKey('ota-check'),
            onPressed: busy ? null : (workspace?.check ?? _check),
            icon: const Icon(Icons.system_update_alt),
            label: Text(t(OtaText.check)),
          ),
        if (_opening ||
            (workspace?.checking ?? false) ||
            phase == OtaPhase.checking) ...[
          const SizedBox(height: 12),
          LinearProgressIndicator(
            color: JStudiosV073GlassTheme.illustration(context),
            borderRadius: const BorderRadius.all(Radius.circular(4)),
          ),
          const SizedBox(height: 4),
        ],
        if (message.isNotEmpty &&
            (widget.showHeading || phase != OtaPhase.available)) ...[
          const SizedBox(height: 8),
          Text(message),
        ],
        if (phase == OtaPhase.downloading && scope?.installing != true) ...[
          const SizedBox(height: 8),
          OtaProgress(
            c!,
            widget.language,
            background: widget.showHeading ? colors.surfaceContainerLow : null,
          ),
        ],
        if (manifest != null &&
            (phase == OtaPhase.available ||
                phase == OtaPhase.downloading ||
                phase == OtaPhase.staged)) ...[
          const SizedBox(height: 8),
          if (Platform.isAndroid &&
              install != null &&
              phase != OtaPhase.downloading)
            Text(t(OtaText.android)),
          OtaVersions(widget.language, offer: manifest),
          const SizedBox(height: 16),
          Text(t(OtaText.news), style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          if (!widget.showHeading)
            Text(
              manifest.notes[widget.language] ?? manifest.notes['en']!,
              style: theme.textTheme.bodyMedium,
              key: const ValueKey('ota-release-notes'),
            )
          else
            ConstrainedBox(
              key: const ValueKey('ota-release-notes'),
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .23,
              ),
              child: SingleChildScrollView(
                primary: false,
                child: Text(
                  manifest.notes[widget.language] ?? manifest.notes['en']!,
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ),
        ],
        if (widget.showHeading) ...[const SizedBox(height: 8), ...actions],
      ],
    );
    if (!widget.showHeading) {
      return OtaSurface(
        icon: Icon(switch (phase) {
          OtaPhase.failed || OtaPhase.rejected => Icons.error_outline,
          OtaPhase.staged || OtaPhase.current => Icons.check_circle_outline,
          OtaPhase.downloading => Icons.downloading,
          _ => Icons.system_update_alt,
        }),
        title: Text(t(OtaText.title)),
        content: content,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(t(OtaText.close)),
          ),
          ...actions.reversed,
        ],
      );
    }
    return Card(
      key: const ValueKey('ota-update-card'),
      margin: EdgeInsets.zero,
      elevation: 0,
      color: colors.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(padding: const EdgeInsets.all(16), child: content),
    );
  }
}
