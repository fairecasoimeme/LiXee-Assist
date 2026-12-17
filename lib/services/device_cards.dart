import 'dart:convert';

import 'device_control_service.dart';

/// Les fiches des appareils, telles que la box les affiche elle-même
/// (`GET /api/zigbee/cards`, firmware v3.0 et suivants).
///
/// Elles complètent `/getDevices` : les appareils IP (météo, EcoWatt,
/// Freebox, borne…) n'y ont pas de gabarit lisible, et depuis la v3.0 lire un
/// gabarit (`/readFile`) demande le mode développeur. La box donne ici des
/// valeurs déjà mises en forme, avec leur unité.
class DeviceCard {
  final String ieee;
  final String label;
  final String model;

  /// Appareil du réseau local ou service Internet, et non radio.
  final bool ip;
  final bool online;
  final int shortAddr;
  final int endpoint;
  final List<DeviceReading> readings;
  final List<DeviceAction> actions;

  const DeviceCard({
    required this.ieee,
    required this.label,
    required this.model,
    this.ip = false,
    this.online = true,
    this.shortAddr = 0,
    this.endpoint = 1,
    this.readings = const [],
    this.actions = const [],
  });

  /// Les fiches par adresse, en majuscules ; `null` si la réponse n'est pas
  /// celle de la route.
  static Map<String, DeviceCard>? parse(String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      return null;
    }
    if (decoded is! Map || decoded['devices'] is! List) return null;
    final cards = <String, DeviceCard>{};
    for (final d in decoded['devices'] as List) {
      if (d is! Map) continue;
      final ieee =
          (d['ieee']?.toString() ?? '')
              .replaceFirst(RegExp('^0x', caseSensitive: false), '')
              .toUpperCase();
      if (ieee.isEmpty) continue;
      final ip = d['ip'] == true;
      final model = d['model']?.toString() ?? '';
      final alias = d['alias']?.toString().trim() ?? '';
      cards[ieee] = DeviceCard(
        ieee: ieee,
        label: alias.isNotEmpty ? alias : (model.isNotEmpty ? model : ieee),
        model: model,
        ip: ip,
        // 0xD4 : pas d'accusé, ou appareil IP injoignable.
        online: d['radio'] != 0xD4,
        shortAddr: _int(d['short']) ?? 0,
        endpoint: _int(d['endpoint']) ?? 1,
        readings: [
          for (final s in d['states'] is List ? d['states'] as List : [])
            if (s is Map)
              if (_reading(s, model, ip, _int(d['cover']) ?? -1) case final r?)
                r,
        ],
        // Les commandes d'un appareil IP passent par une autre route : le
        // kiosque se contente de le montrer.
        actions: [
          if (!ip)
            for (final a in d['actions'] is List ? d['actions'] as List : [])
              if (a is Map)
                if (_int(a['c']) case final command? when command != 0)
                  DeviceAction(
                    name: a['n']?.toString() ?? '?',
                    command: command,
                    endpoint: _int(a['e']) ?? 1,
                    value: _int(a['v']) ?? 0,
                    cluster: _int(a['cl']),
                    manufacturerCode: _int(a['m']),
                  ),
        ],
      );
    }
    return cards;
  }

  static int? _int(Object? raw) =>
      raw is num ? raw.toInt() : int.tryParse(raw?.toString() ?? '');

  static DeviceReading? _reading(Map s, String model, bool ip, int cover) {
    final key = (s['k']?.toString() ?? '').split('_');
    final name = s['n']?.toString().trim() ?? '';
    final raw = s['v']?.toString().trim() ?? '';
    if (key.length != 2 || name.isEmpty || raw.isEmpty) return null;
    final cluster = key[0];
    final attribute = int.tryParse(key[1]) ?? 0;
    final unit = s['u']?.toString().trim() ?? '';

    double? value;
    if (cluster == '0102' && attribute == 8 && cover >= 0) {
      value = cover.toDouble();
    } else if (cluster == '0006') {
      value = int.tryParse(raw, radix: 16)?.toDouble();
    } else if (!RegExp(r'^0\d').hasMatch(raw)) {
      // Une valeur sans type arrive en hexadécimal brut (« 00 », « 000A ») :
      // c'est un réglage du module, pas une mesure.
      value = double.tryParse(raw);
    }
    if (value == null) return null;
    return DeviceReading(
      name: name,
      cluster: cluster,
      attribute: attribute,
      unit: unit.isEmpty ? null : unit,
      value: value,
      label: ip ? humanName(name) : null,
      text: ip ? humanValue(name, model, cluster, value, unit) : null,
    );
  }

  /// « Etat (1 libre 2 charge 3 attente) » : les valeurs que le nom décrit.
  static Map<int, String> namedValues(String name) {
    final inside = RegExp(r'\(([^)]*)\)').firstMatch(name)?.group(1) ?? '';
    final found = {
      for (final m in RegExp(r'(\d+)\s+([^\d,]+)').allMatches(inside))
        int.parse(m.group(1)!): switch (m.group(2)!.trim()) {
          'charge' => 'En charge',
          'attente' => 'En attente',
          'fini' => 'Terminé',
          'err' => 'Erreur',
          final other => _spell(other),
        },
    };
    return found.length >= 2 ? found : const {};
  }

  /// Le nom sans ce qu'il explique entre parenthèses, accents rendus.
  static String humanName(String name) {
    final bare = name.replaceAll(RegExp(r'\s*\([^)]*\)'), '').trim();
    return _spell(bare.isEmpty ? name : bare);
  }

  static const _accents = {
    'etat': 'état',
    'autorisee': 'autorisée',
    'humidite': 'humidité',
    'debit': 'débit',
    'derniere': 'dernière',
    'activite': 'activité',
    'temperature': 'température',
    'energie': 'énergie',
    'reseau': 'réseau',
    'telephones': 'téléphones',
    'presents': 'présents',
    'presence': 'présence',
    'vehicule': 'véhicule',
    'reinjectee': 'réinjectée',
    'consommee': 'consommée',
    'arret': 'arrêt',
    'coupe': 'coupé',
    'branche': 'branché',
    'defaut': 'défaut',
    'recue': 'reçue',
    'a': 'à',
  };

  static String _spell(String text) {
    final words = text
        .split(' ')
        .map((w) => _accents[w.toLowerCase()] ?? w)
        .join(' ');
    return words.isEmpty ? words : words[0].toUpperCase() + words.substring(1);
  }

  /// La valeur en mots, quand un nombre ne dirait rien ; `null` pour une
  /// mesure ordinaire.
  static String? humanValue(
    String name,
    String model,
    String cluster,
    double value,
    String unit,
  ) {
    final v = value.round();
    final lower = name.toLowerCase();
    if (model == 'EcoWatt' && lower.startsWith('signal')) return ecoWatt(v);
    final named = namedValues(name)[v];
    if (named != null) return named;
    if (cluster == '0406') {
      if (model == 'Freebox-Presence') {
        return v == 0 ? 'Absent' : 'À la maison';
      }
      return v == 0 ? 'Non' : 'Oui';
    }
    if (cluster == '0006') {
      final question = lower.contains('autorise') || lower.contains('en cours');
      if (question) return v == 0 ? 'Non' : 'Oui';
      return v == 0 ? 'Éteint' : 'Allumé';
    }
    if (unit == 'Wh' && value >= 10000) {
      return '${(value / 1000).round()} kWh';
    }
    return null;
  }

  /// Le signal EcoWatt de RTE.
  static String ecoWatt(int signal) => switch (signal) {
    0 => 'Vert, bas carbone',
    1 => 'Vert',
    2 => 'Orange',
    3 => 'Rouge',
    _ => 'Inconnu',
  };

  /// Complète un appareil que `/getDevices` laisse sans mesure, et dit ce
  /// que seule la fiche sait : appareil IP, joignable ou non.
  static DeviceSnapshot complete(DeviceSnapshot device, DeviceCard? card) {
    if (card == null) return device;
    final measured = device.readings.any((r) => r.value != null);
    return DeviceSnapshot(
      boxName: device.boxName,
      ieee: device.ieee,
      label:
          device.label == device.ieee || device.label.isEmpty
              ? card.label
              : device.label,
      // Le modèle d'un appareil IP est celui de son gabarit, pas le nom
      // commercial que sa fiche peut porter.
      model: card.ip || device.model.isEmpty ? card.model : device.model,
      shortAddr: device.shortAddr == 0 ? card.shortAddr : device.shortAddr,
      endpoint: device.endpoint,
      timestamp: device.timestamp,
      readings: measured ? device.readings : card.readings,
      actions:
          card.ip
              ? const []
              : (device.actions.isEmpty ? card.actions : device.actions),
      ip: card.ip,
      online: card.online,
    );
  }
}

/// Ce que la maison annonce sur l'électricité et le temps, d'après ses
/// appareils IP : signal EcoWatt et météo. Vide sans ces appareils.
class HomeSignals {
  /// Signal EcoWatt de l'instant, du jour et de demain : 0 ou 1 vert,
  /// 2 orange, 3 rouge.
  final int? ecoNow;
  final int? ecoToday;
  final int? ecoTomorrow;

  final double? outdoor;
  final double? maxToday;
  final double? minTomorrow;
  final double? maxTomorrow;

  /// Pluie attendue demain, en mm.
  final double? rainTomorrow;

  const HomeSignals({
    this.ecoNow,
    this.ecoToday,
    this.ecoTomorrow,
    this.outdoor,
    this.maxToday,
    this.minTomorrow,
    this.maxTomorrow,
    this.rainTomorrow,
  });

  bool get hasEco => ecoNow != null || ecoToday != null;
  bool get hasWeather => outdoor != null;

  /// Le signal à montrer : le plus tendu de l'instant et de la journée.
  int get eco => [ecoNow ?? 0, ecoToday ?? 0].reduce((a, b) => a > b ? a : b);

  static HomeSignals of(List<DeviceSnapshot> devices) {
    DeviceSnapshot? find(String model) =>
        devices.where((d) => d.ip && d.online && d.model == model).firstOrNull;
    double? read(DeviceSnapshot? d, String name) => d?.reading(name)?.value;

    final eco = find('EcoWatt');
    final weather = find('Meteo');
    return HomeSignals(
      ecoNow: read(eco, 'Signal maintenant')?.round(),
      ecoToday: read(eco, 'Signal du jour')?.round(),
      ecoTomorrow: read(eco, 'Signal de demain')?.round(),
      outdoor: read(weather, 'Temperature'),
      maxToday: read(weather, "Max aujourd'hui"),
      minTomorrow: read(weather, 'Min demain'),
      maxTomorrow: read(weather, 'Max demain'),
      rainTomorrow: read(weather, 'Pluie demain'),
    );
  }
}
