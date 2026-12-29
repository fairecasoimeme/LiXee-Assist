import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import 'box_client.dart';
import 'device_cards.dart';

/// Une grandeur affichable d'un appareil, telle que le gabarit la décrit.
///
/// Le gabarit porte déjà l'unité, le coefficient et les bornes de jauge : rien
/// n'est codé en dur par type d'appareil, et un modèle inconnu de l'app
/// s'affiche correctement dès que la box le connaît.
class DeviceReading {
  final String name;
  final String? unit;
  final double? value;

  /// D'où vient la valeur, tel qu'écrit par le gabarit : cluster en
  /// hexadécimal, attribut en décimal. Conservés pour pouvoir demander à la
  /// box de relire cet attribut sur l'appareil après une action.
  final String cluster;
  final int attribute;

  /// Bornes de jauge, quand le gabarit en propose une.
  final double? min;
  final double? max;

  /// `gauge`, `battery`… tel qu'écrit par le gabarit. Vide si la grandeur se
  /// lit comme un simple nombre.
  final String? gaugeKind;

  /// Nom et valeur en clair, pour les appareils IP dont le gabarit code des
  /// états en nombres ; `null` pour une mesure ordinaire.
  final String? label;
  final String? text;

  const DeviceReading({
    this.label,
    this.text,
    required this.name,
    required this.cluster,
    required this.attribute,
    this.unit,
    this.value,
    this.min,
    this.max,
    this.gaugeKind,
  });

  @override
  String toString() => '$name=${value ?? '—'}${unit ?? ''}';
}

/// Un bouton proposé par le gabarit, avec de quoi l'envoyer tel quel.
class DeviceAction {
  final String name;

  /// Sélecteur interne LiXee : 146 = OnOff, 250 = volet, 400 = cluster
  /// constructeur, 300-303 = Tuya…
  final int command;
  final int endpoint;
  final int value;

  /// Renseignés pour la commande 400 seule, qui les exige.
  final int? cluster;
  final int? manufacturerCode;

  const DeviceAction({
    required this.name,
    required this.command,
    required this.endpoint,
    required this.value,
    this.cluster,
    this.manufacturerCode,
  });

  /// Commande de positionnement d'un volet : sa valeur est le pourcentage
  /// voulu, de 0 à 100, dans le sens de la position affichée. L'interface de
  /// la box la présente par un curseur, pas par un bouton.
  static const positionCommand = 252;

  bool get isPosition => command == positionCommand;

  /// La même action, avec une autre valeur : le pourcentage choisi.
  DeviceAction withValue(int newValue) => DeviceAction(
    name: name,
    command: command,
    endpoint: endpoint,
    value: newValue,
    cluster: cluster,
    manufacturerCode: manufacturerCode,
  );

  /// Requête à émettre, **arguments dans cet ordre impérativement**.
  ///
  /// `handleZigbeeAction` les lit par position (`request->arg(0)`…), pas par
  /// nom : les intitulés sont décoratifs, et intervertir deux paramètres
  /// enverrait une commande valide au mauvais endroit.
  String query(int shortAddr) {
    final base = 'shortaddr=$shortAddr&command=$command'
        '&endpoint=$endpoint&value=$value';
    // Le firmware n'ajoute cluster et code constructeur que pour la 400 ;
    // les joindre ailleurs ferait basculer la box sur SendActionEx.
    if (command != 400) return base;
    return '$base&cluster=${cluster ?? 0}&mfr=${manufacturerCode ?? 0}';
  }
}

/// État d'un appareil Zigbee appairé, prêt à être affiché et commandé.
class DeviceSnapshot {
  final String boxName;
  final String ieee;

  /// Nom donné par l'utilisateur sur la box, à défaut le modèle. C'est lui
  /// qu'on affiche : personne ne reconnaît un appareil à son adresse IEEE.
  final String label;
  final String model;
  final int shortAddr;
  final int endpoint;
  final List<DeviceReading> readings;
  final List<DeviceAction> actions;
  final DateTime timestamp;

  /// Appareil du réseau local ou service Internet (météo, EcoWatt, borne…),
  /// que l'application montre sans le commander.
  final bool ip;

  /// Faux si la box ne le joint plus.
  final bool online;

  const DeviceSnapshot({
    this.ip = false,
    this.online = true,
    required this.boxName,
    required this.ieee,
    required this.label,
    required this.model,
    required this.shortAddr,
    required this.endpoint,
    required this.timestamp,
    this.readings = const [],
    this.actions = const [],
  });

  /// Identifiant stable d'un appareil à travers les box.
  String get key => '$boxName/$ieee';

  /// Les actions à présenter en boutons : tout sauf le positionnement, dont
  /// la valeur écrite dans le gabarit n'est qu'un point de départ.
  List<DeviceAction> get buttons =>
      actions.where((a) => !a.isPosition).toList(growable: false);

  /// L'action de positionnement en pourcentage, si l'appareil en a une.
  DeviceAction? get positionAction =>
      actions.where((a) => a.isPosition).firstOrNull;

  DeviceReading? reading(String name) {
    for (final r in readings) {
      if (r.name == name) return r;
    }
    return null;
  }

  @override
  String toString() =>
      'DeviceSnapshot($label, $model, ${readings.join(' ')}, '
      '${actions.length} action(s))';
}

extension _KeyPart on String {
  /// Partie IEEE d'une clé `box/IEEE`.
  String substringAfterSlash() {
    final slash = indexOf('/');
    return slash < 0 ? this : substring(slash + 1);
  }
}

/// Lit et commande les appareils Zigbee d'une box.
///
/// Ne connaît aucun type d'appareil : ce que la box décrit dans ses gabarits
/// dicte ce qui s'affiche et ce qui s'envoie.
class DeviceControlService {
  DeviceControlService._();

  /// Gabarits déjà lus, par box et par type d'appareil.
  ///
  /// On ne charge **pas** `/getTemplates` : ses 146 ko n'arrivent pas au bout
  /// à travers le tunnel, qui coupe en cours de corps. `/readFile` livre le
  /// gabarit d'un seul type, 3 ko, et il n'en faut qu'une poignée.
  static final Map<String, Map<String, dynamic>> _templates = {};

  /// Unités que les gabarits omettent mais que la spécification Zigbee fixe.
  ///
  /// Clé `cluster/attribut`, cluster en hexadécimal comme dans le gabarit.
  /// `0x0102` attribut 8 est `CurrentPositionLiftPercentage` : un pourcentage
  /// par définition, et l'afficher nu laissait un « 92 » sans échelle.
  ///
  /// Volontairement indexé sur l'attribut et non sur le modèle : c'est une
  /// propriété du standard, vraie pour tout volet, pas une supposition sur un
  /// matériel donné. Le gabarit garde le dernier mot — il n'est complété que
  /// là où il se tait.
  static const impliedUnits = <String, String>{'0102/8': '%'};

  /// Préfixe du cache persistant. Un gabarit ne change qu'à une mise à jour du
  /// firmware : le relire à chaque réveil d'isolate serait du gaspillage, et
  /// l'isolate d'arrière-plan repart de zéro à chaque appui.
  static const _templatePrefix = 'device_template_';

  /// Instantané réduit à ce qu'exige l'émission d'une commande.
  ///
  /// [send] n'a besoin que de l'adresse courte et du libellé pour la trace :
  /// exiger un relevé complet obligerait à relire tout l'inventaire de la box
  /// avant chaque appui sur un bouton de widget.
  static DeviceSnapshot stub({
    required String boxName,
    required String key,
    required int shortAddr,
    required int endpoint,
  }) =>
      DeviceSnapshot(
        boxName: boxName,
        ieee: key.substringAfterSlash(),
        label: key,
        model: '',
        shortAddr: shortAddr,
        endpoint: endpoint,
        timestamp: DateTime.now(),
      );

  /// Relève tous les appareils d'une box.
  static Future<List<DeviceSnapshot>> fetchAll(
    BoxDevice box, {
    Future<String?> Function(String deviceName)? mdnsResolver,
    Duration localTimeout = BoxClient.defaultLocalTimeout,
    Duration remoteTimeout = BoxClient.defaultRemoteTimeout,
  }) async {
    final routes = BoxClient.routes(
      box,
      mdnsResolver: mdnsResolver,
      localTimeout: localTimeout,
      remoteTimeout: remoteTimeout,
    );

    await for (final (candidate, route) in routes) {
      try {
        final devices = await BoxClient.get(route, '/getDevices');
        if (devices == null) {
          print('[DEVICES] ${route.baseUrl}: pas de réponse exploitable');
          BoxClient.dropSession(route);
          continue;
        }

        final templates = await _templatesFor(route, devices);
        BoxClient.remember(box, candidate);
        return await _withCards(
          route,
          parseDevices(box.name, devices, templates),
        );
      } catch (e) {
        print('[DEVICES] ${route.baseUrl} échec: $e');
        BoxClient.dropSession(route);
      }
    }

    print('[DEVICES] Aucune URL joignable pour ${box.name}');
    return const [];
  }

  /// Quand une box a dit ne pas avoir les fiches (avant la v3.0).
  static final Map<String, DateTime> _noCardsAt = {};

  /// Les dernières fiches reçues, par box : le serveur de la box a peu de
  /// sockets, et une requête refusée ne doit pas effacer les valeurs.
  static final Map<String, (DateTime, Map<String, DeviceCard>)> _cards = {};
  static const _cardsLifetime = Duration(minutes: 15);

  /// Les fiches à afficher : celles de la réponse, sinon les dernières
  /// connues si elles ne sont pas trop vieilles. [absent] dit que la box n'a
  /// sans doute pas la route — jamais si elle l'a déjà servie.
  @visibleForTesting
  static ({Map<String, DeviceCard>? cards, bool absent}) chooseCards({
    required Map<String, DeviceCard>? fresh,
    required bool answered,
    required (DateTime, Map<String, DeviceCard>)? known,
    required DateTime now,
  }) {
    if (fresh != null) return (cards: fresh, absent: false);
    if (known == null) return (cards: null, absent: answered);
    final recent = now.difference(known.$1) < _cardsLifetime;
    return (cards: recent ? known.$2 : null, absent: false);
  }

  /// Complète par les fiches de la box les appareils restés sans mesure :
  /// appareils IP, ou gabarit illisible sans le mode développeur.
  static Future<List<DeviceSnapshot>> _withCards(
    BoxRoute route,
    List<DeviceSnapshot> devices,
  ) async {
    if (devices.every((d) => d.readings.any((r) => r.value != null))) {
      return devices;
    }
    final key = route.device.key;
    final absent = _noCardsAt[key];
    if (absent != null &&
        DateTime.now().difference(absent) < const Duration(hours: 1)) {
      return devices;
    }
    Map<String, DeviceCard>? fresh;
    var answered = false;
    try {
      final body = await BoxClient.get(route, '/api/zigbee/cards');
      answered = true;
      fresh = body == null ? null : DeviceCard.parse(body);
    } catch (e) {
      // Un délai dépassé ne prouve pas que la box n'a pas cette route.
      print('[DEVICES] Fiches indisponibles: ${e.runtimeType}');
    }
    final now = DateTime.now();
    final choice = chooseCards(
      fresh: fresh,
      answered: answered,
      known: _cards[key],
      now: now,
    );
    if (fresh != null) {
      _cards[key] = (now, fresh);
      _noCardsAt.remove(key);
    }
    if (choice.absent) _noCardsAt[key] = now;
    final cards = choice.cards;
    if (cards == null) return devices;
    return [
      for (final d in devices)
        DeviceCard.complete(d, cards[d.ieee.toUpperCase()]),
    ];
  }

  /// Envoie une action et rend `true` si la box l'a acceptée.
  ///
  /// Un `true` ne dit pas que l'appareil a bougé : la box se contente
  /// d'empiler la trame Zigbee. Seule une relecture ultérieure le confirme.
  static Future<bool> send(
    BoxDevice box,
    DeviceSnapshot device,
    DeviceAction action, {
    Future<String?> Function(String deviceName)? mdnsResolver,
    Duration localTimeout = BoxClient.defaultLocalTimeout,
    Duration remoteTimeout = BoxClient.defaultRemoteTimeout,
  }) async {
    final routes = BoxClient.routes(
      box,
      mdnsResolver: mdnsResolver,
      localTimeout: localTimeout,
      remoteTimeout: remoteTimeout,
    );

    await for (final (candidate, route) in routes) {
      try {
        final path = '/ZigbeeAction?${action.query(device.shortAddr)}';
        // La réponse est vide en cas de succès : c'est l'absence d'erreur qui
        // fait foi, et BoxClient rend null dès que le code n'est pas 200.
        final body = await BoxClient.get(route, path, allowEmpty: true);
        if (body == null) {
          BoxClient.dropSession(route);
          continue;
        }
        BoxClient.remember(box, candidate);
        print('[DEVICES] ${device.label} ← ${action.name}');
        return true;
      } catch (e) {
        print('[DEVICES] Action ${action.name} échouée: $e');
        BoxClient.dropSession(route);
      }
    }
    return false;
  }

  /// Force la box à relire un attribut sur l'appareil lui-même.
  ///
  /// Indispensable après une action : `/getDevices` sert la dernière valeur
  /// *rapportée*, qui peut avoir des minutes de retard. Sans ce rappel, un
  /// volet en mouvement affiche encore sa position de départ.
  static Future<void> forceRead(
    BoxDevice box,
    DeviceSnapshot device,
    DeviceReading reading, {
    Future<String?> Function(String deviceName)? mdnsResolver,
    Duration localTimeout = BoxClient.defaultLocalTimeout,
    Duration remoteTimeout = BoxClient.defaultRemoteTimeout,
  }) async {
    final cluster = int.tryParse(reading.cluster, radix: 16);
    if (cluster == null) return;

    final routes = BoxClient.routes(
      box,
      mdnsResolver: mdnsResolver,
      localTimeout: localTimeout,
      remoteTimeout: remoteTimeout,
    );
    await for (final (_, route) in routes) {
      try {
        await BoxClient.get(
          route,
          '/ZigbeeSendRequest?shortaddr=${device.shortAddr}'
          '&endpoint=${device.endpoint}&cluster=$cluster'
          '&attribute=${reading.attribute}',
          allowEmpty: true,
        );
        return;
      } catch (e) {
        print('[DEVICES] Relecture forcée impossible: $e');
      }
    }
  }

  /// Entrées `saved_devices`, décodées.
  static Future<List<BoxDevice>> savedBoxes() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return (prefs.getStringList('saved_devices') ?? [])
        .map(BoxDevice.tryParse)
        .whereType<BoxDevice>()
        .toList(growable: false);
  }

  // --- Décodage, sans réseau ------------------------------------------------

  /// Croise `/getDevices` et `/getTemplates` en instantanés affichables.
  @visibleForTesting
  static List<DeviceSnapshot> parseDevices(
    String boxName,
    String devicesJson,
    Map<String, dynamic> templates,
  ) {
    final decoded = jsonDecode(devicesJson);
    if (decoded is! Map) return const [];

    final now = DateTime.now();
    final result = <DeviceSnapshot>[];
    for (final entry in decoded.entries) {
      final device = entry.value;
      if (device is! Map) continue;
      final info = device['INFO'];
      if (info is! Map) continue;

      final model = info['model']?.toString() ?? '';
      final block = templateBlock(templates, info['device_id']?.toString(), model);

      result.add(DeviceSnapshot(
        boxName: boxName,
        ieee: entry.key.toString(),
        label: _label(info, model, entry.key.toString()),
        model: model,
        shortAddr: int.tryParse(info['shortAddr']?.toString() ?? '') ?? 0,
        endpoint: int.tryParse(info['endpoint']?.toString() ?? '') ?? 1,
        readings: _readings(device, block),
        actions: _actions(block),
        timestamp: now,
      ));
    }
    return result;
  }

  /// Le bloc de gabarit qui s'applique à un appareil.
  ///
  /// Un gabarit propose une variante par modèle plus un `default` : le modèle
  /// exact l'emporte, faute de quoi on retombe sur le cas général — c'est ce
  /// que fait la box pour sa propre interface.
  @visibleForTesting
  static Map<String, dynamic>? templateBlock(
    Map<String, dynamic> templates,
    String? deviceId,
    String model,
  ) {
    if (deviceId == null) return null;
    final entry = templates['$deviceId.json'] ?? templates[deviceId];
    if (entry is! Map) return null;

    final variant = entry[model] ?? entry['default'] ??
        (entry.values.isEmpty ? null : entry.values.first);
    final block = variant is List
        ? (variant.isEmpty ? null : variant.first)
        : variant;
    return block is Map<String, dynamic> ? block : null;
  }

  /// Décode une valeur de `/getDevices`, donnée en hexadécimal.
  ///
  /// Les grandeurs sur 16 bits peuvent être négatives — une température sous
  /// zéro arrive en complément à deux, et la lire non signée donnerait 655 °C.
  @visibleForTesting
  static int? decodeHex(Object? raw) {
    var text = raw?.toString().trim() ?? '';
    if (text.isEmpty) return null;
    final negative = text.startsWith('-');
    if (negative) text = text.substring(1);
    final value = int.tryParse(text, radix: 16);
    if (value == null) return null;
    if (negative) return -value;
    if (text.length == 4 && value >= 0x8000) return value - 0x10000;
    return value;
  }

  static String _label(Map info, String model, String ieee) {
    final alias = info['alias']?.toString().trim() ?? '';
    if (alias.isNotEmpty) return alias;
    if (model.isNotEmpty) return model;
    return ieee;
  }

  static List<DeviceReading> _readings(Map device, Map<String, dynamic>? block) {
    final status = block?['status'];
    if (status is! List) return const [];

    final readings = <DeviceReading>[];
    for (final raw in status) {
      if (raw is! Map) continue;
      // Le firmware tient pour masqué tout ce qui n'a pas `visible: 1`, mais
      // affiche quand même la position d'un volet, qui ne porte pas le
      // drapeau. On retient plutôt : masqué si dit explicitement, ou si
      // l'entrée est un réglage (`writable`) — calibration, inversion de
      // moteur, seuils de confort n'ont rien à faire sur un écran d'accueil.
      if (raw['visible'] == 0 || raw['writable'] == true) continue;

      final cluster = raw['cluster']?.toString() ?? '';
      final attribute = raw['attribut']?.toString() ?? '';
      final stored = (device[cluster] as Map?)?[attribute];
      final decoded = decodeHex(stored);
      final coefficient = (raw['coefficient'] as num?)?.toDouble() ?? 1;
      final mode =
          attribute == '0' ? _modeName(block, cluster, decoded) : null;

      final name = raw['name']?.toString() ?? attribute;
      final onOff =
          cluster == '0006' && attribute == '0' ? _onOff(name, decoded) : null;

      readings.add(DeviceReading(
        label: mode != null ? 'Mode' : onOff?.label,
        text: mode ?? onOff?.text,
        name: name,
        cluster: cluster,
        attribute: int.tryParse(attribute) ?? 0,
        unit: raw['unit']?.toString() ?? impliedUnits['$cluster/$attribute'],
        value: decoded == null ? null : decoded * coefficient,
        min: (raw['min'] as num?)?.toDouble(),
        max: (raw['max'] as num?)?.toDouble(),
        gaugeKind: raw['jauge']?.toString(),
      ));
    }
    return readings;
  }

  /// Une sortie, en clair : « Allumé » ou « Éteint » plutôt que « On/Off 1 ».
  /// Une sortie parmi d'autres (« On/Off L1 ») garde son repère. `null` si le
  /// gabarit lui donne un autre nom, donc peut-être un autre sens.
  static ({String label, String text})? _onOff(String name, int? value) {
    if (value != 0 && value != 1) return null;
    const plain = 'On/Off';
    if (!name.startsWith(plain) && name != 'Power') return null;
    final output =
        name.startsWith(plain) ? name.substring(plain.length).trim() : '';
    return (
      label: output.isEmpty ? 'État' : output,
      text: value == 1 ? 'Allumé' : 'Éteint',
    );
  }

  /// Le mode en cours d'un module fil pilote, au nom du bouton qui le règle :
  /// le gabarit donne la même valeur aux deux (« HORS GEL » écrit 3, et 3 se
  /// relit). `null` pour toute autre grandeur, ou un mode sans bouton.
  static String? _modeName(
    Map<String, dynamic>? block,
    String cluster,
    int? value,
  ) {
    final actions = block?['action'];
    if (cluster.toUpperCase() != 'FC00') return null;
    if (value == null || actions is! List) return null;
    for (final a in actions) {
      if (a is! Map || a['command'] != 400 || a['value'] != value) continue;
      if (a['cluster']?.toString().toUpperCase() != cluster.toUpperCase()) {
        continue;
      }
      final name = a['name']?.toString().trim() ?? '';
      if (name.isEmpty) return null;
      if (name == 'ARRET') return 'Arrêt';
      return name[0].toUpperCase() + name.substring(1).toLowerCase();
    }
    return null;
  }

  static List<DeviceAction> _actions(Map<String, dynamic>? block) {
    final actions = block?['action'];
    if (actions is! List) return const [];

    final result = <DeviceAction>[];
    for (final raw in actions) {
      if (raw is! Map) continue;
      if (raw.containsKey('visible') && raw['visible'] != 1) continue;

      // Sans `command`, l'action passe par une écriture d'attribut ou un
      // datapoint Tuya — d'autres routes que /ZigbeeAction. L'interface de la
      // box ne les propose pas non plus ; les offrir ici enverrait une trame
      // au hasard sur un actionneur.
      final command = (raw['command'] as num?)?.toInt() ?? 0;
      if (command == 0) continue;

      result.add(DeviceAction(
        name: raw['name']?.toString() ?? '?',
        command: command,
        endpoint: (raw['endpoint'] as num?)?.toInt() ?? 1,
        value: (raw['value'] as num?)?.toInt() ?? 0,
        cluster: int.tryParse(raw['cluster']?.toString() ?? '', radix: 16),
        manufacturerCode: _parseMfr(raw['manufacturerSpecific']),
      ));
    }
    return result;
  }

  /// Le code constructeur est écrit `0x1021` dans les gabarits.
  static int? _parseMfr(Object? raw) {
    final text = raw?.toString().trim().toLowerCase() ?? '';
    if (text.isEmpty) return null;
    return int.tryParse(
      text.startsWith('0x') ? text.substring(2) : text,
      radix: 16,
    );
  }

  /// Charge les gabarits des seuls types présents sur la box.
  ///
  /// Un échec sur l'un d'eux n'empêche pas les autres : l'appareil concerné
  /// s'affichera sans valeur ni bouton, ce qui vaut mieux que de perdre toute
  /// la liste.
  static Future<Map<String, dynamic>> _templatesFor(
    BoxRoute route,
    String devicesJson,
  ) async {
    final ids = <String>{};
    final decoded = jsonDecode(devicesJson);
    if (decoded is Map) {
      for (final device in decoded.values) {
        final id = (device is Map ? device['INFO'] : null) is Map
            ? (device as Map)['INFO']['device_id']?.toString()
            : null;
        if (id != null && id.isNotEmpty) ids.add(id);
      }
    }

    final prefs = await SharedPreferences.getInstance();
    final result = <String, dynamic>{};
    for (final id in ids) {
      try {
        final template = await _template(route, id, prefs);
        if (template != null) result['$id.json'] = template;
      } catch (e) {
        // Un gabarit manquant coûte un appareil sans valeur ni bouton ; laisser
        // l'exception remonter coûterait la liste entière.
        print('[DEVICES] Gabarit $id indisponible: $e');
      }
    }
    return result;
  }

  static Future<Map<String, dynamic>?> _template(
    BoxRoute route,
    String deviceId,
    SharedPreferences prefs,
  ) async {
    final cacheKey = '$_templatePrefix${route.device.key}|$deviceId';
    final memory = _templates[cacheKey];
    if (memory != null) return memory;

    final stored = prefs.getString(cacheKey);
    if (stored != null) {
      final decoded = _decodeTemplate(stored);
      if (decoded != null) {
        _templates[cacheKey] = decoded;
        return decoded;
      }
    }

    final body = await BoxClient.get(
      route,
      '/readFile?rep=tp&file=$deviceId.json',
    );
    if (body == null) return null;
    final decoded = _decodeTemplate(body);
    if (decoded == null) return null;

    _templates[cacheKey] = decoded;
    await prefs.setString(cacheKey, body);
    return decoded;
  }

  static Map<String, dynamic>? _decodeTemplate(String body) {
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (e) {
      print('[DEVICES] Gabarit illisible: $e');
      return null;
    }
  }
}
