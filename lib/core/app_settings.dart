import 'dart:async';

import '../domain/sync/dashboard_preferences.dart';
import '../data/sync/profile_sync_service.dart';

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shared/design/color_pairs.dart';
import 'oobe_preferences.dart';
import 'updates/update_activity_gate.dart';
import 'updates/update_pause_lease.dart';

enum AppThemeMode { system, light, dark, oled }

enum AppFontChoice { system, material }

class AppSettingsController extends ChangeNotifier {
  AppSettingsController({
    String storageScope = 'local-preview',
    SharedPreferencesAsync? preferences,
  }) : _prefix = 'schoolmanager.v02.$storageScope.',
       _prefs = preferences ?? SharedPreferencesAsync();

  final String _prefix;
  final SharedPreferencesAsync _prefs;
  final _updateActivity = UpdateActivityGate();
  UpdatePauseLease? pauseForUpdate() => _updateActivity.tryPause();

  static const semesters = <String>[
    '11.1',
    '11.2',
    '12.1',
    '12.2',
    '13.1',
    '13.2',
  ];

  static const languages = <String>['de', 'en', 'lb', 'ru', 'pl', 'tr', 'uk'];

  static const uiScales = <double>[0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0];

  static const textScales = <double>[0.85, 1.0, 1.15, 1.3, 1.5];

  static const accentColors = <Color>[
    Color(0xFF4778DF),
    Color(0xFF8B5CF6),
    Color(0xFF008F83),
    Color(0xFFE07838),
    Color(0xFFD64C79),
  ];

  AppThemeMode themeMode = AppThemeMode.oled;
  AppFontChoice fontChoice = AppFontChoice.system;

  String language = 'system';
  int accentIndex = 0;

  // Profile-scoped OLED two-color pair, shared by all Glass widgets and pill.
  int _oledGlassArgb = 0xFF1B212E;
  int _oledAccentArgb = 0xFF4778DF;

  /// -1 denotes a custom two-color pair.
  int oledPresetIndex = 0;
  Color get oledGlassColor => Color(_oledGlassArgb);
  Color get oledAccentColor => Color(_oledAccentArgb);

  static const oledGlassPresets = <Color>[
    Color(0xFF1B212E),
    Color(0xFF2D3443),
    Color(0xFF2B3C5E),
    Color(0xFF364C78),
    Color(0xFF3E4762),
  ];

  double uiScale = 1.0;
  double textScale = 1.0;

  bool boldText = false;
  bool compactMode = true;
  bool reduceMotion = false;

  // Local geometry, deliberately outside the synchronized v1 card order.
  bool decimalSubjects = false;
  int metricAlignment = 0;
  Set<String> autoHeightCards = {'bySubject', 'actions'};
  Future<void> setGridAppearance(
    int alignment,
    Set<String> automatic, {
    bool? decimal,
  }) => _updateActivity.run(
    () => _serialize(() async {
      final next = automatic.intersection({'actions', 'bySubject'});
      final index = alignment.clamp(0, 2);
      await _prefs.setString(
        _key('dashboard.appearance.v1'),
        [index, ...next, if (decimal ?? decimalSubjects) 'decimal'].join(','),
      );
      metricAlignment = index;
      decimalSubjects = decimal ?? decimalSubjects;
      autoHeightCards = next;
      notifyListeners();
    }),
  );

  final dashboardLayouts = <int, String>{};
  DashboardPreferences dashboard = const DashboardPreferences();
  DashboardPreferences? _base, dashboardConflict;
  bool _journalInvalid = false;
  Future<void> Function()? dashboardChanged;
  Future<void> _writes = Future.value();
  Timer? _debounce;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _serialize(Future<void> Function() work) {
    final next = _writes.then((_) => work());
    _writes = next.catchError((Object _) {});
    return next;
  }

  void _apply(DashboardPreferences next) {
    dashboard = next;
    showDashboardCards = next.cards.any(DashboardPreferences.metrics.contains);
    showQuickActions = next.cards.contains('actions');
    hideGradePreviews = next.hide;
  }

  Future<void> _store(
    DashboardPreferences next,
    DashboardPreferences? base, {
    DashboardPreferences? conflict,
    bool local = false,
  }) async {
    if (_journalInvalid) throw StateError('Unreadable dashboard journal');
    await _prefs.setString(
      _key('dashboard.shared.v1'),
      jsonEncode({
        'draft': next.fields,
        'base': base?.fields,
        'conflict': conflict?.fields,
      }),
    );
    _base = base;
    dashboardConflict = conflict;
    _apply(next);
    if (_disposed) return;
    notifyListeners();
    if (local && dashboardChanged != null) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 700), () {
        if (!_disposed) unawaited(dashboardChanged?.call());
      });
    }
  }

  Future<void> _edit(
    DashboardPreferences Function(DashboardPreferences) change,
  ) => _updateActivity.run(
    () => _serialize(
      () => _store(
        change(dashboard),
        _base,
        conflict: dashboardConflict,
        local: true,
      ),
    ),
  );

  Future<void> resolveDashboard(bool useCloud) => _updateActivity.run(
    () => _serialize(() async {
      final other = dashboardConflict;
      if (other != null) {
        await _store(useCloud ? other : dashboard, other, local: true);
      }
    }),
  );

  Future<void> synchronizeDashboard(
    ProfileTransport transport,
    String account,
    bool Function() active,
  ) async {
    await _writes;
    if (!active() ||
        _disposed ||
        _journalInvalid ||
        dashboardConflict != null) {
      return;
    }
    final sent = dashboard, base = _base;
    final record = await transport.read();
    if (!active() || _disposed || !identical(sent, dashboard)) return;
    if (record == null && base != null) {
      throw StateError('Dashboard removed remotely');
    }
    final remote = record == null
        ? null
        : DashboardPreferences.decode(record.raw, account);
    final merged = remote == null
        ? sent
        : sent.merge(base ?? const DashboardPreferences(), remote);
    if (merged == null) {
      await _serialize(() async {
        if (active() && !_disposed && identical(sent, dashboard)) {
          await _store(sent, base, conflict: remote);
        }
      });
      return;
    }
    if (!merged.same(remote)) {
      final raw = merged.encode(account);
      final reply = await transport.commit(record, raw);
      if (reply.raw != raw) throw StateError('Unconfirmed dashboard');
    }
    await _serialize(() async {
      if (!active() || _disposed || !identical(_base, base)) return;
      // Preserve edits made during the conditional write, including privacy.
      final current = dashboard;
      final next = current.merge(sent, merged);
      if (next == null) {
        await _store(current, base, conflict: merged);
        return;
      }
      if (!merged.same(base) || !next.same(current)) await _store(next, merged);
    });
  }

  static List<String> layoutOrder(String layout) {
    final rows = (jsonDecode(layout) as List).cast<Map>().toList()
      ..sort((a, b) {
        final dy = (a['row'] as int).compareTo(b['row'] as int);
        return dy != 0
            ? dy
            : (a['column'] as int).compareTo(b['column'] as int);
      });
    final order = rows
        .map((e) => e['id'] as String)
        .where(DashboardPreferences.ids.contains)
        .toSet()
        .toList();
    if (rows.isNotEmpty && order.isEmpty) {
      throw const FormatException('Unknown cards');
    }
    return order;
  }

  Future<void> saveLayout(int columns, String layout) => _updateActivity.run(
    () => _serialize(() async {
      final order = layoutOrder(layout);
      await _prefs.setString(_key('dashboard.v1.$columns'), layout);
      dashboardLayouts[columns] = layout;
      final next = dashboard.copy(cards: order);
      if (!next.same(dashboard)) {
        await _store(next, _base, conflict: dashboardConflict, local: true);
      }
    }),
  );

  Future<void> setActionOrder(List<String> value) =>
      _edit((d) => DashboardPreferences.parse({...d.fields, 'actions': value}));
  bool showDashboardCards = true;
  bool showQuickActions = true;
  bool hideGradePreviews = false;
  bool? privateWebReceiveEnabled;

  Future<void> setPrivateWebReceiveEnabled(bool value) =>
      _updateActivity.run(() async {
        await _prefs.setBool(_key('privateWebReceiveEnabled'), value);
        privateWebReceiveEnabled = value;
        notifyListeners();
      });

  // v0.4.4: user-scoped floating navigation preferences.
  bool glassEnabled = true;
  double glassOpacity = 0.35;
  double glassBlur = 10.0;

  /// Stable, per-account identity for a new excuse. Temporary reason, dates,
  /// attachments and signatures are intentionally not stored here.
  Map<String, String> excuseIdentity = {};
  Future<void> setExcuseIdentity(Map<String, String> value) =>
      _updateActivity.run(() async {
        excuseIdentity = Map<String, String>.from(value);
        notifyListeners();
        await _prefs.setString(
          _key('excuseIdentity'),
          jsonEncode(excuseIdentity),
        );
      });

  /// Ordered, per-account navigation pins. Unknown IDs are discarded when
  /// the navigation is rendered; older installs keep their historical pins.
  bool randomizeExcuseSignature = false;
  Future<void> setRandomizeExcuseSignature(bool value) =>
      _updateActivity.run(() async {
        randomizeExcuseSignature = value;
        notifyListeners();
        await _prefs.setBool(_key('randomizeExcuseSignature'), value);
      });

  // Legacy pins remain independent from the modules enabled for a profile.
  // Default = all existing modules enabled; no migration hides user data.
  static const navigationModuleIds = <String>[
    'overview',
    'grades',
    'calendar',
    'report',
    'subjects',
    'settings',
    'excuses',
    'assessments',
  ];
  static const mandatoryNavigationIds = <String>{'overview', 'settings'};
  Set<String> disabledNavigation = <String>{};

  bool isNavigationEnabled(String id) =>
      navigationModuleIds.contains(id) && !disabledNavigation.contains(id);

  Future<void> setNavigationEnabled(String id, bool enabled) =>
      _updateActivity.run(() async {
        if (!navigationModuleIds.contains(id) ||
            mandatoryNavigationIds.contains(id)) {
          return;
        }
        if (enabled) {
          disabledNavigation.remove(id);
        } else {
          disabledNavigation.add(id);
        }
        notifyListeners();
        final ordered = disabledNavigation.toList()..sort();
        await _prefs.setString(_key('disabledNavigation'), jsonEncode(ordered));
      });

  // Presentation order is independent of the stable route indices above.
  static const defaultNavigationOrder = <String>[
    'overview',
    'grades',
    'calendar',
    'excuses',
    'settings',
    'assessments',
    'subjects',
    'report',
  ];
  static const defaultPinnedNavigation = <String>[
    'overview',
    'grades',
    'calendar',
    'excuses',
    'settings',
  ];
  List<String> get orderedNavigationIds => <String>{
    ...pinnedNavigation.where(navigationModuleIds.contains),
    ...defaultNavigationOrder,
  }.toList(growable: false);
  List<String> get enabledNavigationOrder =>
      orderedNavigationIds.where(isNavigationEnabled).toList(growable: false);
  List<String> pinnedNavigation = List.of(defaultPinnedNavigation);
  Future<void> setPinnedNavigation(List<String> value) =>
      _updateActivity.run(() async {
        pinnedNavigation = value
            .where(navigationModuleIds.contains)
            .toSet()
            .toList();
        notifyListeners();
        await _prefs.setString(
          _key('pinnedNavigation'),
          jsonEncode(pinnedNavigation),
        );
      });

  String defaultSemester = '12.1';

  Color get accentColor => accentColors[accentIndex];

  String get effectiveLanguage {
    if (language != 'system') return language;

    final systemCode =
        WidgetsBinding.instance.platformDispatcher.locale.languageCode;

    return languages.contains(systemCode) ? systemCode : 'de';
  }

  String _key(String name) => '$_prefix$name';

  bool _oobeSaving = false;

  /// Absence of a new marker alone is NOT evidence of a fresh installation.
  /// Only inspect key names; never read other users' preference values.
  Future<bool> canOfferInitialOobe({
    required String profilePrefix,
    required Future<bool> Function() noExistingFiles,
  }) => _updateActivity.run(() async {
    if (profilePrefix.isEmpty || _oobeSaving) return false;
    try {
      final keys = await _prefs.getKeys();
      if (keys.any(
        (k) => k.startsWith(_prefix) || k.startsWith(profilePrefix),
      )) {
        return false;
      }
      return await noExistingFiles();
    } catch (_) {
      return false;
    }
  });

  /// Called before load() / ordinary workspace startup. Persist the choice and
  /// completion in one value. A later explicit appearance setting always wins.
  /// The single entry is not a cross-process compare-and-swap.
  Future<bool> completeInitialOobe(
    OobeChoice choice, {
    required String profilePrefix,
    required Future<bool> Function() noExistingFiles,
    required bool Function() sessionActive,
  }) => _updateActivity.run(() async {
    if (_oobeSaving || !sessionActive()) return false;
    if (!await canOfferInitialOobe(
          profilePrefix: profilePrefix,
          noExistingFiles: noExistingFiles,
        ) ||
        !sessionActive() ||
        _oobeSaving) {
      return false;
    }
    _oobeSaving = true;
    try {
      final encoded = choice.encode();
      final keys = await _prefs.getKeys();
      if (keys.any(
            (k) => k.startsWith(_prefix) || k.startsWith(profilePrefix),
          ) ||
          !sessionActive()) {
        return false;
      }
      await _prefs.setString(_key('oobeV1'), encoded);
      return sessionActive() &&
          await _prefs.getString(_key('oobeV1')) == encoded &&
          sessionActive();
    } catch (_) {
      return false;
    } finally {
      _oobeSaving = false;
    }
  });

  /// Read only this admitted account's cosmetic preferences for legal
  /// re-consent. Do not initialize the workspace, read identity/school data,
  /// migrate settings, write preferences or notify normal app listeners.
  Future<bool> readLegalAppearance() async {
    final theme = await _prefs.getString(_key('theme'));
    final accent = await _prefs.getInt(_key('accent'));
    final savedGlass = await _prefs.getInt(_key('oledGlassArgb'));
    final savedAccent = await _prefs.getInt(_key('oledAccentArgb'));
    final savedPreset = await _prefs.getInt(_key('oledPresetIndex'));
    final choice = OobeChoice.decode(await _prefs.getString(_key('oobeV1')));
    if (theme == null &&
        accent == null &&
        savedGlass == null &&
        savedAccent == null &&
        savedPreset == null &&
        choice == null) {
      return false;
    }
    themeMode = AppThemeMode.values.firstWhere(
      (value) => value.name == theme,
      orElse: () => AppThemeMode.oled,
    );
    accentIndex = (accent ?? 0).clamp(0, accentColors.length - 1).toInt();
    final initial = choice?.preset ?? 0;
    final pair = JStudiosV075ColorPair.presets[initial];
    int opaque(int? value, Color fallback) =>
        value == null || value < 0 || value > 0xffffffff
        ? fallback.toARGB32()
        : value | 0xff000000;
    _oledGlassArgb = opaque(savedGlass, pair.glass);
    _oledAccentArgb = opaque(savedAccent, pair.accent);
    oledPresetIndex =
        savedPreset ??
        (savedGlass == null && savedAccent == null ? initial : -1);
    if (oledPresetIndex < -1 ||
        oledPresetIndex >= JStudiosV075ColorPair.presets.length) {
      oledPresetIndex = -1;
    }
    final font = await _prefs.getString(_key('fontChoice'));
    fontChoice = AppFontChoice.values.firstWhere(
      (value) => value.name == font,
      orElse: () => AppFontChoice.system,
    );
    boldText = await _prefs.getBool(_key('boldText')) ?? false;
    compactMode = await _prefs.getBool(_key('compact')) ?? true;
    glassEnabled = await _prefs.getBool(_key('glassEnabled')) ?? true;
    glassBlur = (await _prefs.getDouble(_key('glassBlur')) ?? 10.0)
        .clamp(0.0, 30.0)
        .toDouble();
    return true;
  }

  /// The isolated signature portal is a reader of account preferences.
  /// It never runs school setup or rewrites normal workspace settings.
  Future<void> loadSignaturePortalLanguage(String fallback) =>
      _updateActivity.run(() async {
        final stored = await _prefs.getString(_key('language'));
        language = languages.contains(stored)
            ? stored!
            : stored == 'system'
            ? 'system'
            : languages.contains(fallback)
            ? fallback
            : 'system';
        notifyListeners();
      });

  Future<void> load() => _updateActivity.run(() async {
    privateWebReceiveEnabled = await _prefs.getBool(
      _key('privateWebReceiveEnabled'),
    );
    final theme = await _prefs.getString(_key('theme'));

    themeMode = AppThemeMode.values.firstWhere(
      (value) => value.name == theme,
      orElse: () => AppThemeMode.oled,
    );

    final font = await _prefs.getString(_key('fontChoice'));

    fontChoice = AppFontChoice.values.firstWhere(
      (value) => value.name == font,
      orElse: () => AppFontChoice.system,
    );

    final storedLanguage = await _prefs.getString(_key('language')) ?? 'system';

    language = languages.contains(storedLanguage) ? storedLanguage : 'system';

    final accent = await _prefs.getInt(_key('accent')) ?? 0;
    accentIndex = accent.clamp(0, accentColors.length - 1).toInt();

    // Explicit saved colors override the optional initial OOBE choice.
    // Preserve the initial counterpart when a single custom color is changed.
    var initial = 0;
    try {
      initial =
          OobeChoice.decode(await _prefs.getString(_key('oobeV1')))?.preset ??
          0;
    } catch (_) {
      // A damaged optional onboarding record never blocks ordinary settings.
    }
    final initialPair = JStudiosV075ColorPair.presets[initial];
    final savedGlass = await _prefs.getInt(_key('oledGlassArgb'));
    final savedAccent = await _prefs.getInt(_key('oledAccentArgb'));
    _oledGlassArgb = savedGlass ?? initialPair.glass.toARGB32();
    _oledAccentArgb = savedAccent ?? initialPair.accent.toARGB32();
    final savedPreset = await _prefs.getInt(_key('oledPresetIndex'));
    oledPresetIndex =
        savedPreset ??
        (savedGlass == null && savedAccent == null ? initial : -1);
    if (oledPresetIndex >= JStudiosV075ColorPair.presets.length ||
        oledPresetIndex < -1) {
      oledPresetIndex = -1;
    }

    uiScale = _nearest(
      await _prefs.getDouble(_key('uiScale')) ?? 1.0,
      uiScales,
    );

    textScale = _nearest(
      await _prefs.getDouble(_key('textScale')) ?? 1.0,
      textScales,
    );

    boldText = await _prefs.getBool(_key('boldText')) ?? false;
    compactMode = await _prefs.getBool(_key('compact')) ?? true;
    reduceMotion = await _prefs.getBool(_key('reduceMotion')) ?? false;

    final appearance =
        (await _prefs.getString(_key('dashboard.appearance.v1')) ??
                '0,bySubject,actions')
            .split(',');
    decimalSubjects = appearance.contains('decimal');
    metricAlignment = (int.tryParse(appearance.first) ?? 0).clamp(0, 2);
    autoHeightCards = appearance.skip(1).toSet().intersection({
      'actions',
      'bySubject',
    });
    for (final n in [4, 6, 8, 12]) {
      final raw = await _prefs.getString(_key('dashboard.v1.$n'));
      if (raw != null) dashboardLayouts[n] = raw;
    }
    showDashboardCards = await _prefs.getBool(_key('dashboardCards')) ?? true;

    showQuickActions = await _prefs.getBool(_key('quickActions')) ?? true;

    hideGradePreviews = await _prefs.getBool(_key('hideGrades')) ?? false;
    var cards = [
      if (showDashboardCards) ...DashboardPreferences.metrics,
      'bySubject',
      if (showQuickActions) 'actions',
    ];
    // b98 has no modification timestamps. Seed from the narrowest saved
    // layout, preserving each original layout for its own device class.
    for (final raw in dashboardLayouts.values) {
      try {
        cards = layoutOrder(raw);
        break;
      } catch (_) {}
    }
    _apply(DashboardPreferences(cards: cards, hide: hideGradePreviews));
    final saved = await _prefs.getString(_key('dashboard.shared.v1'));
    if (saved != null) {
      try {
        final doc = jsonDecode(saved) as Map;
        _base = doc['base'] == null
            ? null
            : DashboardPreferences.parse(doc['base']);
        dashboardConflict = doc['conflict'] == null
            ? null
            : DashboardPreferences.parse(doc['conflict']);
        _apply(DashboardPreferences.parse(doc['draft']));
      } catch (_) {
        _journalInvalid = true;
      }
    }

    glassEnabled = await _prefs.getBool(_key('glassEnabled')) ?? true;
    glassOpacity = (await _prefs.getDouble(_key('glassOpacity')) ?? 0.35)
        .clamp(0.20, 1.00)
        .toDouble();
    glassBlur = (await _prefs.getDouble(_key('glassBlur')) ?? 10.0)
        .clamp(0.0, 30.0)
        .toDouble();

    final rawIdentity = await _prefs.getString(_key('excuseIdentity'));
    if (rawIdentity != null) {
      try {
        excuseIdentity = (jsonDecode(rawIdentity) as Map<String, dynamic>).map(
          (key, value) => MapEntry(key, value.toString()),
        );
      } on FormatException {
        excuseIdentity = {};
      }
    }
    // Obsolete auto-share text is no longer used or retained.
    await _prefs.remove(_key('excuseShareText'));
    randomizeExcuseSignature =
        await _prefs.getBool(_key('randomizeExcuseSignature')) ?? false;
    final rawDisabled = await _prefs.getString(_key('disabledNavigation'));
    disabledNavigation = <String>{};
    if (rawDisabled != null) {
      try {
        disabledNavigation = (jsonDecode(rawDisabled) as List<dynamic>)
            .whereType<String>()
            .where(
              (id) =>
                  navigationModuleIds.contains(id) &&
                  !mandatoryNavigationIds.contains(id),
            )
            .toSet();
      } on FormatException {
        disabledNavigation = <String>{};
      } on TypeError {
        disabledNavigation = <String>{};
      }
    }
    final rawPins = await _prefs.getString(_key('pinnedNavigation'));
    pinnedNavigation = List.of(defaultPinnedNavigation);
    if (rawPins != null) {
      try {
        pinnedNavigation = (jsonDecode(rawPins) as List<dynamic>)
            .whereType<String>()
            .where(navigationModuleIds.contains)
            .toSet()
            .toList();
      } on FormatException {
        pinnedNavigation = List.of(defaultPinnedNavigation);
      } on TypeError {
        pinnedNavigation = List.of(defaultPinnedNavigation);
      }
    }

    final semester = await _prefs.getString(_key('semester'));
    defaultSemester = semesters.contains(semester) ? semester! : '12.1';

    notifyListeners();
  });

  static double _nearest(double value, List<double> options) {
    return options.reduce(
      (a, b) => (a - value).abs() <= (b - value).abs() ? a : b,
    );
  }

  Future<void> setTheme(AppThemeMode value) => _updateActivity.run(() async {
    themeMode = value;
    notifyListeners();
    await _prefs.setString(_key('theme'), value.name);
  });

  /// Adopt a device's explicit pre-login language only when this account
  /// has never stored a language choice (including explicit System).
  Future<void> adoptInitialLanguage(String value) =>
      _updateActivity.run(() async {
        if (!languages.contains(value)) return;
        if (await _prefs.getString(_key('language')) == null) {
          await setLanguage(value);
        }
      });

  Future<void> setLanguage(String value) => _updateActivity.run(() async {
    if (value != 'system' && !languages.contains(value)) return;
    language = value;
    notifyListeners();
    await _prefs.setString(_key('language'), value);
  });

  Future<void> setAccent(int value) => _updateActivity.run(() async {
    if (value < 0 || value >= accentColors.length) return;
    accentIndex = value;
    // Standard themes retain their own accent; OLED uses its selected pair.
    notifyListeners();
    await _prefs.setInt(_key('accent'), value);
  });

  Future<void> applyOledPreset(int index) => _updateActivity.run(() async {
    if (index < 0 || index >= JStudiosV075ColorPair.presets.length) return;
    final pair = JStudiosV075ColorPair.presets[index];
    _oledGlassArgb = pair.glass.toARGB32();
    _oledAccentArgb = pair.accent.toARGB32();
    oledPresetIndex = index;
    notifyListeners();
    await _prefs.setInt(_key('oledGlassArgb'), _oledGlassArgb);
    await _prefs.setInt(_key('oledAccentArgb'), _oledAccentArgb);
    await _prefs.setInt(_key('oledPresetIndex'), index);
  });

  Future<void> setOledGlassColor(Color color) => _updateActivity.run(() async {
    _oledGlassArgb = color.toARGB32() | 0xFF000000;
    oledPresetIndex = -1;
    notifyListeners();
    await _prefs.setInt(_key('oledGlassArgb'), _oledGlassArgb);
    await _prefs.setInt(_key('oledPresetIndex'), -1);
  });

  Future<void> setOledAccentColor(Color color) => _updateActivity.run(() async {
    _oledAccentArgb = color.toARGB32() | 0xFF000000;
    oledPresetIndex = -1;
    notifyListeners();
    await _prefs.setInt(_key('oledAccentArgb'), _oledAccentArgb);
    await _prefs.setInt(_key('oledPresetIndex'), -1);
  });

  Future<void> resetOledColors() => applyOledPreset(0);

  Future<void> setUiScale(double value) => _updateActivity.run(() async {
    uiScale = _nearest(value, uiScales);
    notifyListeners();
    await _prefs.setDouble(_key('uiScale'), uiScale);
  });

  Future<void> setTextScale(double value) => _updateActivity.run(() async {
    textScale = _nearest(value, textScales);
    notifyListeners();
    await _prefs.setDouble(_key('textScale'), textScale);
  });

  Future<void> setFontChoice(AppFontChoice value) =>
      _updateActivity.run(() async {
        fontChoice = value;
        notifyListeners();
        await _prefs.setString(_key('fontChoice'), value.name);
      });

  Future<void> setBoldText(bool value) => _updateActivity.run(() async {
    boldText = value;
    notifyListeners();
    await _prefs.setBool(_key('boldText'), value);
  });

  Future<void> setCompactMode(bool value) => _updateActivity.run(() async {
    compactMode = value;
    notifyListeners();
    await _prefs.setBool(_key('compact'), value);
  });

  Future<void> setReduceMotion(bool value) => _updateActivity.run(() async {
    reduceMotion = value;
    notifyListeners();
    await _prefs.setBool(_key('reduceMotion'), value);
  });

  Future<void> setDashboardCards(bool value) => _edit(
    (d) => d.copy(
      cards: [
        if (value) ...DashboardPreferences.metrics,
        ...d.cards.where((id) => !DashboardPreferences.metrics.contains(id)),
      ],
    ),
  );
  Future<void> setQuickActions(bool value) => _edit(
    (d) => d.copy(
      cards: [...d.cards.where((id) => id != 'actions'), if (value) 'actions'],
    ),
  );
  Future<void> setHideGrades(bool value) => _edit((d) => d.copy(hide: value));

  Future<void> setGlassEnabled(bool value) => _updateActivity.run(() async {
    glassEnabled = value;
    notifyListeners();
    await _prefs.setBool(_key('glassEnabled'), value);
  });

  Future<void> setGlassOpacity(double value) => _updateActivity.run(() async {
    glassOpacity = value.clamp(0.20, 1.00).toDouble();
    notifyListeners();
    await _prefs.setDouble(_key('glassOpacity'), glassOpacity);
  });

  Future<void> setGlassBlur(double value) => _updateActivity.run(() async {
    glassBlur = value.clamp(0.0, 30.0).toDouble();
    notifyListeners();
    await _prefs.setDouble(_key('glassBlur'), glassBlur);
  });

  // Only reset glass settings; other profile preferences are preserved.
  Future<void> resetGlass() => _updateActivity.run(() async {
    glassEnabled = true;
    glassOpacity = 0.35;
    glassBlur = 10.0;
    notifyListeners();
    await _prefs.remove(_key('glassEnabled'));
    await _prefs.remove(_key('glassOpacity'));
    await _prefs.remove(_key('glassBlur'));
  });

  Future<void> setSemester(String value) => _updateActivity.run(() async {
    if (!semesters.contains(value)) return;
    defaultSemester = value;
    notifyListeners();
    await _prefs.setString(_key('semester'), value);
  });

  Future<void> resetSettings() => _updateActivity.run(() async {
    for (final name in [
      'theme',
      'language',
      'accent',
      'uiScale',
      'textScale',
      'fontChoice',
      'boldText',
      'compact',
      'reduceMotion',
      'dashboard.appearance.v1',
      for (final n in [4, 6, 8, 12]) 'dashboard.v1.$n',
      'dashboardCards',
      'quickActions',
      'hideGrades',
      'glassEnabled',
      'glassOpacity',
      'glassBlur',
      'oledGlassArgb',
      'oledAccentArgb',
      'oledPresetIndex',
      'semester',
    ]) {
      await _prefs.remove(_key(name));
    }

    _oledGlassArgb = JStudiosV075ColorPair.presets.first.glass.toARGB32();
    _oledAccentArgb = JStudiosV075ColorPair.presets.first.accent.toARGB32();
    oledPresetIndex = 0;
    themeMode = AppThemeMode.system;
    fontChoice = AppFontChoice.system;
    language = 'system';
    accentIndex = 0;
    uiScale = 1.0;
    textScale = 1.0;
    boldText = false;
    compactMode = true;
    reduceMotion = false;
    dashboardLayouts.clear();
    await _edit((_) => const DashboardPreferences());
    showDashboardCards = true;
    showQuickActions = true;
    hideGradePreviews = false;
    glassEnabled = true;
    glassOpacity = 0.35;
    glassBlur = 10.0;
    defaultSemester = '12.1';

    notifyListeners();
  });
}
