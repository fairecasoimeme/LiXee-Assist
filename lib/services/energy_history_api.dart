import 'dart:convert';

import 'box_client.dart';

/// Les vues de l'historique.
enum HistorySpan { day, week, month, year }

/// Une période de l'historique : un jour, une semaine (du lundi au
/// dimanche), un mois ou une année.
class HistoryPeriod {
  final HistorySpan span;

  /// Premier jour.
  final DateTime from;

  const HistoryPeriod._(this.span, this.from);

  /// La période de [span] qui contient [day].
  factory HistoryPeriod.of(HistorySpan span, DateTime day) {
    final d = DateTime(day.year, day.month, day.day);
    return HistoryPeriod._(span, switch (span) {
      HistorySpan.day => d,
      HistorySpan.week => DateTime(d.year, d.month, d.day - (d.weekday - 1)),
      HistorySpan.month => DateTime(d.year, d.month),
      HistorySpan.year => DateTime(d.year),
    });
  }

  /// Dernier jour, compris.
  DateTime get to => switch (span) {
    HistorySpan.day => from,
    HistorySpan.week => DateTime(from.year, from.month, from.day + 6),
    HistorySpan.month => DateTime(from.year, from.month + 1, 0),
    HistorySpan.year => DateTime(from.year, 12, 31),
  };

  /// La période voisine : −1 la précédente, +1 la suivante.
  HistoryPeriod shift(int by) => HistoryPeriod._(span, switch (span) {
    HistorySpan.day => DateTime(from.year, from.month, from.day + by),
    HistorySpan.week => DateTime(from.year, from.month, from.day + 7 * by),
    HistorySpan.month => DateTime(from.year, from.month + by),
    HistorySpan.year => DateTime(from.year + by),
  });

  bool contains(DateTime day) {
    final d = DateTime(day.year, day.month, day.day);
    return !d.isBefore(from) && !d.isAfter(to);
  }

  /// Le pas des barres : l'heure pour un jour, le mois pour une année.
  String get granularity => switch (span) {
    HistorySpan.day => 'hour',
    HistorySpan.week || HistorySpan.month => 'day',
    HistorySpan.year => 'month',
  };

  static String _ymd(DateTime d) =>
      '${d.year}${'${d.month}'.padLeft(2, '0')}${'${d.day}'.padLeft(2, '0')}';

  String get _query => 'gran=$granularity&from=${_ymd(from)}&to=${_ymd(to)}';

  String get path => '/api/energy/history?$_query';
  String get plugsPath => '/api/energy/history/plugs?$_query';

  static const months = [
    'janvier',
    'février',
    'mars',
    'avril',
    'mai',
    'juin',
    'juillet',
    'août',
    'septembre',
    'octobre',
    'novembre',
    'décembre',
  ];
  static const days = [
    'lundi',
    'mardi',
    'mercredi',
    'jeudi',
    'vendredi',
    'samedi',
    'dimanche',
  ];

  /// « mardi 1 décembre 2026 », « du 30 nov. au 6 déc. 2026 »…
  String get label {
    String short(DateTime d) => '${d.day}/${'${d.month}'.padLeft(2, '0')}';
    return switch (span) {
      HistorySpan.day =>
        '${days[from.weekday - 1]} ${from.day} ${months[from.month - 1]} '
            '${from.year}',
      HistorySpan.week => 'du ${short(from)} au ${short(to)}/${to.year}',
      HistorySpan.month => '${months[from.month - 1]} ${from.year}',
      HistorySpan.year => '${from.year}',
    };
  }

  @override
  bool operator ==(Object other) =>
      other is HistoryPeriod && other.span == span && other.from == from;

  @override
  int get hashCode => Object.hash(span, from);
}

/// Un tarif ou un sous-compteur du graphe.
class HistorySeries {
  final String name;

  /// En 0xRRGGBB ; `null` si la box donne une couleur illisible.
  final int? color;
  final List<int?> wh;

  const HistorySeries(this.name, this.color, this.wh);
}

/// Une barre de l'historique.
class HistoryPoint {
  /// « 2026-12-01 08 », « 2026-12-01 » ou « 2026-12 ».
  final String key;

  /// `null` pour un moment à venir.
  final int? wh;
  final double? eur;
  final int producedWh;

  const HistoryPoint(this.key, this.wh, this.eur, this.producedWh);

  DateTime? get date {
    final m = RegExp(
      r'^(\d{4})(?:-(\d{2}))?(?:-(\d{2}))?(?: (\d{2}))?$',
    ).firstMatch(key);
    if (m == null) return null;
    int g(int i, int none) => int.tryParse(m.group(i) ?? '') ?? none;
    return DateTime(g(1, 0), g(2, 1), g(3, 1), g(4, 0));
  }
}

/// Une sonde : sa moyenne sur chaque barre, et ses extrêmes au-delà d'une
/// heure.
class HistoryTemperature {
  final String name;
  final List<double?> average;
  final List<double?> min;
  final List<double?> max;

  const HistoryTemperature(this.name, this.average, this.min, this.max);
}

/// Une prise suivie par la box (Config Énergie → Prises) : le temps qu'elle
/// est restée allumée et ses commutations, par barre de l'historique
/// (`GET /api/energy/history/plugs`, v3.3).
class HistoryPlug {
  final String name;

  /// Par clé de barre ; absente si rien n'était enregistré.
  final Map<String, ({int minutes, int switches})> data;

  const HistoryPlug(this.name, this.data);

  int get minutes => data.values.fold(0, (sum, v) => sum + v.minutes);
  int get switches => data.values.fold(0, (sum, v) => sum + v.switches);

  /// Les prises suivies ; vide si la frise est désactivée sur la box, ou si
  /// elle n'a pas cette route.
  static List<HistoryPlug> parse(String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      return const [];
    }
    if (decoded is! Map || decoded['enabled'] != true) return const [];
    return [
      for (final p in decoded['plugs'] is List ? decoded['plugs'] as List : [])
        if (p is Map)
          HistoryPlug(p['name']?.toString() ?? 'Prise', {
            for (final MapEntry(:key, :value)
                in (p['data'] is Map ? p['data'] as Map : const {}).entries)
              if (value is List && value.length >= 2)
                if ((value[0], value[1]) case (final num m, final num n))
                  '$key': (minutes: m.round(), switches: n.round()),
          }),
    ];
  }

  /// Durée d'une barre, en minutes, d'après sa clé.
  static int slotMinutes(String key) {
    if (key.length > 10) return 60;
    if (key.length == 10) return 1440;
    final m = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(key);
    if (m == null) return 365 * 1440;
    return DateTime(int.parse(m.group(1)!), int.parse(m.group(2)!) + 1, 0).day *
        1440;
  }

  static Future<List<HistoryPlug>> fetch(
    BoxRoute route,
    HistoryPeriod period,
  ) async {
    final body = await BoxClient.get(
      route.withTimeout(const Duration(seconds: 15)),
      period.plugsPath,
    );
    return body == null ? const [] : parse(body);
  }
}

/// L'archive d'énergie de la box (`GET /api/energy/history`, v3.3).
class EnergyHistory {
  final List<HistoryPoint> points;
  final List<HistorySeries> series;
  final List<HistoryTemperature> temperatures;

  /// Des prix du kWh sont-ils saisis sur la box ?
  final bool priced;

  const EnergyHistory({
    required this.points,
    this.series = const [],
    this.temperatures = const [],
    this.priced = false,
  });

  int get totalWh => points.fold(0, (sum, p) => sum + (p.wh ?? 0));
  double get totalEur => points.fold(0, (sum, p) => sum + (p.eur ?? 0));
  int get producedWh => points.fold(0, (sum, p) => sum + p.producedWh);
  bool get isEmpty =>
      points.every((p) => (p.wh ?? 0) == 0 && p.producedWh == 0);

  /// L'écart avec [previous], en %, sur les barres complètes des deux : une
  /// période en cours est comparée au même point de la précédente.
  /// [now] écarte la barre en cours. `null` si la comparaison n'a pas de sens.
  double? changeFrom(EnergyHistory previous, DateTime now) {
    var mine = 0;
    var theirs = 0;
    var compared = 0;
    for (final (i, p) in points.indexed) {
      if (i >= previous.points.length) break;
      final end = _endOf(i);
      if (p.wh == null || end == null || end.isAfter(now)) break;
      final before = previous.points[i].wh ?? 0;
      // Sans mesure alors, la barre ne se compare pas.
      if (before == 0) continue;
      mine += p.wh!;
      theirs += before;
      compared++;
    }
    if (compared == 0 || theirs == 0) return null;
    return (mine - theirs) / theirs * 100;
  }

  /// Fin de la barre [i].
  DateTime? _endOf(int i) {
    final d = points[i].date;
    if (d == null) return null;
    return switch (points[i].key.length) {
      > 10 => DateTime(d.year, d.month, d.day, d.hour + 1),
      10 => DateTime(d.year, d.month, d.day + 1),
      7 => DateTime(d.year, d.month + 1),
      _ => DateTime(d.year + 1),
    };
  }

  /// Décode la réponse ; `null` si ce n'est pas celle de la route, ou si la
  /// box n'a pas de Linky.
  static EnergyHistory? parse(String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      return null;
    }
    if (decoded is! Map || decoded['configured'] != true) return null;
    final keys = decoded['keys'];
    if (keys is! List) return null;
    final n = keys.length;

    double number(Object? raw) => raw is num ? raw.toDouble() : 0;
    final costs = decoded['costs'] is Map ? decoded['costs'] as Map : const {};
    final excise = number(costs['cspe']);
    final factor = number(decoded['periodFactor']);
    final fixed = (number(costs['abo']) + number(costs['cta'])) * factor;

    final wh = List<int?>.filled(n, null);
    final energy = List<double>.filled(n, 0);
    final produced = List<int>.filled(n, 0);
    final series = <HistorySeries>[];
    var priced = false;
    for (final s
        in decoded['series'] is List ? decoded['series'] as List : []) {
      if (s is! Map || s['data'] is! List) continue;
      final data = s['data'] as List;
      int? at(int i) =>
          i < data.length && data[i] is num ? (data[i] as num).round() : null;
      if (s['type'] == 'prod') {
        for (var i = 0; i < n; i++) {
          produced[i] += (at(i) ?? 0).abs();
        }
        continue;
      }
      final price = number(s['price']);
      final prices = s['prices'] is List ? s['prices'] as List : const [];
      if (price > 0) priced = true;
      for (var i = 0; i < n; i++) {
        final v = at(i);
        if (v == null) continue;
        wh[i] = (wh[i] ?? 0) + v;
        final own = i < prices.length ? number(prices[i]) : 0;
        energy[i] += v / 1000 * ((own > 0 ? own : price) + excise);
      }
      series.add(
        HistorySeries(
          s['name']?.toString() ?? '',
          int.tryParse(
            (s['color']?.toString() ?? '').replaceFirst('#', ''),
            radix: 16,
          ),
          [for (var i = 0; i < n; i++) at(i)],
        ),
      );
    }

    List<double?> curve(Object? raw) => [
      for (var i = 0; i < n; i++)
        raw is List && i < raw.length && raw[i] is num
            ? (raw[i] as num).toDouble()
            : null,
    ];

    return EnergyHistory(
      priced: priced,
      series: series,
      points: [
        for (var i = 0; i < n; i++)
          HistoryPoint(
            '${keys[i]}',
            wh[i],
            // Comme la box : sans consommation, ni abonnement ni taxes.
            wh[i] == null ? null : ((wh[i]! > 0) ? energy[i] + fixed : 0),
            produced[i],
          ),
      ],
      temperatures: [
        for (final t in decoded['temp'] is List ? decoded['temp'] as List : [])
          if (t is Map)
            HistoryTemperature(
              t['name']?.toString() ?? '',
              curve(t['avg']),
              curve(t['min']),
              curve(t['max']),
            ),
      ],
    );
  }

  /// Relève une période ; `null` si la box n'a pas cette route.
  static Future<EnergyHistory?> fetch(
    BoxRoute route,
    HistoryPeriod period,
  ) async {
    final body = await BoxClient.get(
      // Un mois se lit sur plusieurs fichiers de la box.
      route.withTimeout(const Duration(seconds: 15)),
      period.path,
    );
    return body == null ? null : parse(body);
  }
}

/// Les températures des 24 dernières heures
/// (`GET /api/energy/temperature?time=hour`, v3.3), par heure de la journée.
class HourlyTemperature {
  final String name;
  final Map<int, double> byHour;

  const HourlyTemperature(this.name, this.byHour);

  Map<String, dynamic> toJson() => {
    'name': name,
    'h': {for (final e in byHour.entries) '${e.key}': e.value},
  };

  factory HourlyTemperature.fromJson(Map<String, dynamic> json) =>
      HourlyTemperature(json['name'] as String? ?? '', {
        for (final MapEntry(:key, :value)
            in (json['h'] as Map? ?? const {}).entries)
          if (int.tryParse('$key') case final hour?)
            hour: (value as num).toDouble(),
      });

  /// La dernière valeur est celle de l'heure en cours ([now]). `null` si ce
  /// n'est pas la réponse de la route.
  static List<HourlyTemperature>? parse(String body, {DateTime? now}) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      return null;
    }
    if (decoded is! Map || decoded['sensors'] is! List) return null;
    if (decoded['enabled'] == false) return const [];
    final hour = (now ?? DateTime.now()).hour;
    final result = <HourlyTemperature>[];
    for (final s in decoded['sensors'] as List) {
      if (s is! Map || s['hour'] is! List) continue;
      final values = s['hour'] as List;
      final byHour = {
        for (final (i, v) in values.indexed)
          if (v is num) (hour + 1 + i) % 24: v.toDouble(),
      };
      if (values.length == 24 && byHour.isNotEmpty) {
        result.add(HourlyTemperature(s['name']?.toString() ?? '', byHour));
      }
    }
    return result;
  }
}
