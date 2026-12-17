import 'dart:convert';

/// Un appareil que le routeur solaire allume sur le surplus.
class SolarLoad {
  final String name;

  /// `on`, `off`, `wait`, `forced`, `manual`, `satisfied`, `window`,
  /// `minoff`, `missing`, `delestage` ou `nosurplus`, d'après la box.
  final String state;

  /// Puissance que l'appareil utilise en ce moment, en W.
  final int watts;

  /// Énergie de la journée, en Wh.
  final int wh;

  const SolarLoad(this.name, this.state, {this.watts = 0, this.wh = 0});

  bool get running => state == 'on' || state == 'forced';

  String get label => switch (state) {
    'on' => 'Allumé par le soleil',
    'forced' => 'Allumé en heures creuses',
    'wait' => 'Attend assez de soleil',
    'nosurplus' => 'Pas assez de soleil',
    'manual' => 'Commandé à la main',
    'satisfied' => 'Objectif du jour atteint',
    'window' => 'Hors de ses horaires',
    'minoff' => 'En pause',
    'missing' => 'Introuvable',
    'delestage' => 'Coupé par le délestage',
    _ => 'Éteint',
  };
}

/// La borne de recharge que la box nourrit du surplus.
class SolarCharger {
  final String name;
  final bool online;

  /// 1 libre, 2 en charge, 3 en attente, 4 terminé.
  final int? car;
  final int? watts;

  const SolarCharger(this.name, {this.online = false, this.car, this.watts});

  String get label =>
      !online
          ? 'Injoignable'
          : switch (car) {
            1 => 'Aucune voiture branchée',
            2 => 'En charge',
            3 => 'Voiture branchée, en attente',
            4 => 'Charge terminée',
            _ => 'État inconnu',
          };
}

/// Le routeur solaire de la box (`GET /api/router`, module en bêta, v3.4) :
/// consultation seule.
class SolarRouter {
  final bool enabled;

  /// La mesure du réseau est-elle valable ?
  final bool live;

  /// Surplus disponible, part déjà utilisée par les appareils, injection.
  final int surplusW;
  final int usedW;
  final int injectedW;

  /// Depuis le début de la journée.
  final int todayWh;
  final double todayEur;

  /// Ce que fait le routeur, en une phrase de la box.
  final String reason;
  final List<SolarLoad> loads;
  final SolarCharger? charger;

  const SolarRouter({
    required this.enabled,
    this.live = false,
    this.surplusW = 0,
    this.usedW = 0,
    this.injectedW = 0,
    this.todayWh = 0,
    this.todayEur = 0,
    this.reason = '',
    this.loads = const [],
    this.charger,
  });

  /// `null` si ce n'est pas la réponse de la route.
  static SolarRouter? parse(String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      return null;
    }
    if (decoded is! Map || decoded['enabled'] is! bool) return null;
    final live = decoded['live'];
    if (live is! Map) return null;
    int number(Object? raw) => raw is num ? raw.round() : 0;

    final c = decoded['charger'];
    SolarCharger? charger;
    if (c is Map && c['enabled'] == true && (c['device'] ?? '') != '') {
      charger = SolarCharger(
        '${c['device']}',
        online: c['online'] == true,
        car: c['car'] is num ? (c['car'] as num).round() : null,
        watts: c['power'] is num ? (c['power'] as num).round() : null,
      );
    }
    return SolarRouter(
      enabled: decoded['enabled'] as bool,
      live: live['ok'] == true,
      surplusW: number(live['surplus']),
      usedW: number(live['routed']),
      injectedW: number(live['inject']),
      todayWh: number(live['todayWh']),
      todayEur:
          live['todayEur'] is num ? (live['todayEur'] as num).toDouble() : 0,
      reason: live['reason']?.toString().trim() ?? '',
      loads: [
        for (final l
            in decoded['loads'] is List ? decoded['loads'] as List : [])
          if (l is Map)
            SolarLoad(
              [l['name'], l['device']]
                  .map((v) => v?.toString().trim() ?? '')
                  .firstWhere((v) => v.isNotEmpty, orElse: () => 'Appareil'),
              l['st']?.toString() ?? 'off',
              watts: number(l['used']),
              wh: number(l['wh']),
            ),
      ],
      charger: charger,
    );
  }
}
