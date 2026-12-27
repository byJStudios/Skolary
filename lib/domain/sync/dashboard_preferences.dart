import 'dart:convert';

/// Only portable preferences. Dimensions and coordinates never leave the device.
class DashboardPreferences {
  static const metrics = [
    'average',
    'report',
    'subjects',
    'grades',
    'absence',
    'unexcused',
  ];
  static const ids = [...metrics, 'bySubject', 'actions'];
  static const links = ['grades', 'report', 'subjects'];
  const DashboardPreferences({
    this.cards = ids,
    this.actions = links,
    this.hide = false,
  });
  final List<String> cards, actions;
  final bool hide;

  DashboardPreferences copy({
    List<String>? cards,
    List<String>? actions,
    bool? hide,
  }) => DashboardPreferences(
    cards: cards ?? this.cards,
    actions: actions ?? this.actions,
    hide: hide ?? this.hide,
  );

  Map<String, Object> get fields => {
    'cards': cards,
    'actions': actions,
    'hide': hide,
  };
  String encode(String account) =>
      jsonEncode({'schema': 1, 'account': account, ...fields});
  static DashboardPreferences parse(Object? data) {
    final map = data as Map;
    List<String> list(String key, List<String> allowed) {
      final values = List<String>.from(map[key] as List);
      if (values.toSet().length != values.length ||
          !values.every(allowed.contains) ||
          (key == 'actions' && values.length != links.length)) {
        throw const FormatException('Invalid dashboard order');
      }
      return List.unmodifiable(values);
    }

    return DashboardPreferences(
      cards: list('cards', ids),
      actions: list('actions', links),
      hide: map['hide'] as bool,
    );
  }

  static DashboardPreferences decode(String raw, String account) {
    if (raw.length > 2048) throw const FormatException('Invalid dashboard');
    final map = jsonDecode(raw) as Map;
    if (map.length != 5 || map['schema'] != 1 || map['account'] != account) {
      throw const FormatException('Foreign or unsupported dashboard');
    }
    return parse(map);
  }

  bool same(DashboardPreferences? other) =>
      other != null && jsonEncode(fields) == jsonEncode(other.fields);

  /// Independent fields merge. Divergent orders require an explicit choice.
  DashboardPreferences? merge(
    DashboardPreferences base,
    DashboardPreferences remote,
  ) {
    final result = <String, Object>{};
    for (final key in fields.keys) {
      final a = jsonEncode(fields[key]),
          b = jsonEncode(base.fields[key]),
          c = jsonEncode(remote.fields[key]);
      if (a != b && b != c && a != c) return null;
      result[key] = (a == b ? remote : this).fields[key]!;
    }
    return parse(result);
  }
}
