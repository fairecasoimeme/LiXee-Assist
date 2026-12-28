import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import 'box_client.dart';

/// [LinkySource] appartient au transport, mais reste visible d'ici : c'est par
/// ce service que tout le reste de l'app la connait.
export 'box_client.dart' show LinkySource;

/// Clés `cluster_attribut` renvoyées par `GET /getLinky`.
///
/// Les identifiants sont ceux des clusters Zigbee en décimal :
/// 0x0702 Metering = 1794, 0x0B04 Electrical Measurement = 2820,
/// 0x0B01 Meter Identification = 2817, 0xFF66 (privé LiXee) = 65382.
class LinkyKeys {
  /// 0x050F ApparentPower — puissance apparente instantanée, en VA (le PAPP).
  static const apparentPower = '2820_1295';

  /// 0x0000 CurrentSummationDelivered — index total, en Wh.
  static const index = '1794_0';

  /// 0x0508 RMSCurrent — courant instantané, en A.
  static const current = '2820_1288';

  /// 0x050A RMSCurrentMax — IMAX, en A.
  static const currentMax = '2820_1290';

  /// Intensité souscrite, en A.
  static const subscribedCurrent = '2817_13';

  /// IRMS2 / IRMS3 — courant des phases 2 et 3, en A, arrondi à l'ampère.
  static const phase2Current = '2820_2312';
  static const phase3Current = '2820_2568';

  /// SINSTS2 / SINSTS3 — puissance apparente des phases 2 et 3, en VA. En
  /// triphasé, [apparentPower] porte celle de la phase 1 : relevé sur un
  /// compteur standard tri, il valait 9 VA quand la phase 2 en valait 11.
  static const phase2Power = '2820_2319';
  static const phase3Power = '2820_2575';

  /// Mode du ZLinky : 0 historique mono, 1 standard mono, 2 historique
  /// tri, 3 standard tri, 5 et 7 variantes productrices (mono, tri).
  static const linkyMode = '65382_768';

  /// PMAX / SMAXN — puissance apparente maximale du jour, en VA.
  static const maxPowerToday = '2820_1293';

  /// SMAXN-1 — puissance apparente maximale de la veille, en VA (mode
  /// standard seulement).
  static const maxPowerYesterday = '65382_530';

  /// OPTARIF : "BASE", "HC..", "TEMPO"...
  static const contract = '65382_0';

  /// PTEC — période tarifaire en cours ("TH..", "HP..", "HC..").
  static const tariffPeriod = '1794_32';

  /// 0x0308 MeterSerialNumber — numéro de compteur (ADCO/ADSC).
  static const meterSerial = '1794_776';

  /// Index par tranche tarifaire. Tous à 0 en contrat BASE : ne pas les
  /// afficher sans avoir lu [contract] au préalable.
  static const tierIndexes = <String>[
    '1794_256',
    '1794_258',
    '1794_260',
    '1794_262',
    '1794_264',
    '1794_266',
  ];
}

/// Consommation d'une heure, telle que renvoyée par `/exportEnergyChart`.
class HourlySample {
  /// Heure de début, de 0 à 23.
  final int hour;

  /// Énergie consommée sur l'heure, en Wh.
  final int wh;

  /// Coût de l'heure en euros, abonnement et taxes compris.
  ///
  /// Vaut 0 quand aucun tarif n'est paramétré sur la box. La valeur vient de
  /// la colonne `Conso - Cout total` de l'export : c'est la box qui applique
  /// les tarifs HC/HP, rien n'est recalculé ici.
  final double costEur;

  /// Énergie injectée sur l'heure, en Wh. Vaut 0 hors installation productrice.
  final int productionWh;

  /// Revenu de l'injection sur l'heure, en euros.
  final double revenueEur;

  /// Énergie par index tarifaire, en Wh, indexée par l'attribut du cluster
  /// Metering (256 = HC ou base, 258 = HP, 260 à 266 = Tempo blanc et
  /// rouge…). La box en a déjà retiré ce que mesurent les sous-compteurs :
  /// tarifs et sous-compteurs s'additionnent pour donner [wh].
  final Map<int, int> tariffs;

  /// Énergie par sous-compteur, en Wh, indexée par son nom sur la box.
  final Map<String, int> subMeters;

  const HourlySample(
    this.hour,
    this.wh, [
    this.costEur = 0,
    this.productionWh = 0,
    this.revenueEur = 0,
    this.tariffs = const {},
    this.subMeters = const {},
  ]);

  /// Solde de l'heure : positif si l'on a tiré du réseau, négatif si l'on y a
  /// injecté plus qu'on n'a consommé.
  int get netWh => wh - productionWh;

  /// Solde facturé. Négatif quand l'injection rapporte plus qu'elle ne coûte.
  double get netCostEur => costEur - revenueEur;

  Map<String, dynamic> toJson() => {
        'h': hour,
        'wh': wh,
        'c': costEur,
        'p': productionWh,
        'r': revenueEur,
        if (tariffs.isNotEmpty)
          't': {for (final e in tariffs.entries) '${e.key}': e.value},
        if (subMeters.isNotEmpty) 'm': subMeters,
      };

  factory HourlySample.fromJson(Map<String, dynamic> json) => HourlySample(
        json['h'] as int? ?? 0,
        json['wh'] as int? ?? 0,
        (json['c'] as num?)?.toDouble() ?? 0,
        json['p'] as int? ?? 0,
        (json['r'] as num?)?.toDouble() ?? 0,
        {
          for (final MapEntry(:key, :value)
              in (json['t'] as Map?)?.entries ?? const <MapEntry>[])
            if (int.tryParse('$key') case final attribute?)
              attribute: (value as num?)?.toInt() ?? 0,
        },
        {
          for (final MapEntry(:key, :value)
              in (json['m'] as Map?)?.entries ?? const <MapEntry>[])
            '$key': (value as num?)?.toInt() ?? 0,
        },
      );
}

/// Relevé horodaté des métriques d'une box, tel que consommé par le widget.
///
/// Le code natif ne doit jamais savoir d'où vient la valeur : il lit ce
/// snapshot et affiche son âge.
class LinkySnapshot {
  final String deviceName;

  /// Puissance apparente instantanée soutirée, en VA.
  final int? apparentPowerVA;

  /// Puissance apparente instantanée injectée, en VA. `null` hors installation
  /// productrice. Sur un producteur, l'une des deux est nulle à tout instant.
  final int? productionPowerVA;

  /// Index total, en Wh.
  final int? indexWh;

  final int? currentA;

  /// Intensité souscrite au contrat, en A. Sert d'échelle à la jauge.
  final int? subscribedCurrentA;

  /// Puissance apparente de chaque phase, en VA, en triphasé ; vide en
  /// monophasé. [apparentPowerVA] est alors leur somme.
  final List<int> phasePowersVA;

  /// Mode du ZLinky (voir [LinkyKeys.linkyMode]).
  final int? linkyMode;

  /// Puissance apparente maximale du jour et de la veille, en VA, quand le
  /// compteur les publie. Elles disent si l'abonnement est bien taillé.
  final int? maxPowerTodayVA;
  final int? maxPowerYesterdayVA;

  final String? contract;
  final String? tariffPeriod;
  final String? meterSerial;
  final List<int> tierIndexesWh;

  /// Consommation heure par heure sur les 24 dernières heures, dans l'ordre
  /// chronologique renvoyé par la box. Vide si l'export n'a pas abouti.
  final List<HourlySample> hourly;

  final LinkySource source;
  final DateTime timestamp;

  const LinkySnapshot({
    required this.deviceName,
    required this.timestamp,
    required this.source,
    this.apparentPowerVA,
    this.productionPowerVA,
    this.indexWh,
    this.currentA,
    this.subscribedCurrentA,
    this.maxPowerTodayVA,
    this.maxPowerYesterdayVA,
    this.phasePowersVA = const [],
    this.linkyMode,
    this.contract,
    this.tariffPeriod,
    this.meterSerial,
    this.tierIndexesWh = const [],
    this.hourly = const [],
  });

  /// Total des 24 heures relevées, en Wh. `null` si l'export a échoué —
  /// afficher 0 laisserait croire à une consommation nulle.
  int? get dailyTotalWh => hourly.isEmpty
      ? null
      : hourly.fold<int>(0, (sum, sample) => sum + sample.wh);

  /// Évolution entre les deux dernières heures **complètes**, en pourcentage.
  ///
  /// La dernière entrée de la série est l'heure en cours, donc partielle :
  /// la comparer donnerait une chute systématique en début d'heure. On compare
  /// donc l'avant-dernière à celle qui la précède.
  ///
  /// `null` si l'historique est trop court ou si l'heure de référence est
  /// nulle — une variation relative n'y aurait pas de sens.
  double? get hourlyTrendPct {
    if (hourly.length < 3) return null;
    final reference = hourly[hourly.length - 3].wh;
    final last = hourly[hourly.length - 2].wh;
    if (reference <= 0) return null;
    return (last - reference) / reference * 100;
  }

  /// Coût des 24 heures, en euros. `null` si aucun tarif n'est paramétré sur
  /// la box — l'export renvoie alors des colonnes à zéro, qu'il ne faut pas
  /// afficher comme une consommation gratuite.
  double? get dailyCostEur {
    if (hourly.isEmpty) return null;
    final total = hourly.fold<double>(0, (sum, s) => sum + s.costEur);
    return total > 0 ? total : null;
  }

  /// L'installation injecte-t-elle sur le réseau ? Détermine si les thèmes
  /// production et bilan ont quelque chose à montrer.
  bool get produces => hourly.any((s) => s.productionWh > 0);

  /// Énergie injectée sur 24 h, en Wh. `null` hors installation productrice.
  int? get dailyProductionWh => produces
      ? hourly.fold<int>(0, (sum, s) => sum + s.productionWh)
      : null;

  /// Revenu de l'injection sur 24 h, en euros.
  double? get dailyRevenueEur {
    if (!produces) return null;
    final total = hourly.fold<double>(0, (sum, s) => sum + s.revenueEur);
    return total > 0 ? total : null;
  }

  /// Solde énergétique sur 24 h : positif si l'on a tiré du réseau, négatif si
  /// l'installation a injecté plus qu'elle n'a consommé.
  int? get dailyNetWh =>
      hourly.isEmpty ? null : hourly.fold<int>(0, (sum, s) => sum + s.netWh);

  /// Facture nette sur 24 h. Négative quand l'injection rapporte davantage
  /// qu'elle ne coûte.
  double? get dailyNetCostEur => hourly.isEmpty
      ? null
      : hourly.fold<double>(0, (sum, s) => sum + s.netCostEur);

  /// Puissance souscrite, en VA.
  ///
  /// Le compteur ne publie que l'intensité souscrite. Le facteur 200 n'est pas
  /// une tension mais la convention des paliers d'abonnement : 30 A → 6 kVA,
  /// 45 A → 9 kVA, 60 A → 12 kVA.
  ///
  /// En mode standard (1, 3, 5, 7), le compteur publie directement la
  /// puissance souscrite, PREF, en kVA : relevé « 3 » sur un compteur
  /// standard tri de 3 kVA. En historique triphasé, l'intensité souscrite
  /// vaut pour chacune des trois phases.
  int? get subscribedPowerVA {
    final value = subscribedCurrentA;
    if (value == null) return null;
    return switch (linkyMode) {
      1 || 3 || 5 || 7 => value * 1000,
      2 => value * 200 * 3,
      _ => value * 200,
    };
  }

  /// Triphasé : trois phases, chacune avec sa jauge.
  bool get threePhase => phasePowersVA.length == 3;

  /// Puissance souscrite par phase, en VA : un tiers de l'abonnement.
  int? get phaseLimitVA {
    final total = subscribedPowerVA;
    if (!threePhase || total == null || total <= 0) return null;
    return (total / 3).round();
  }

  /// Index total du compteur, en Wh, toutes tranches confondues.
  ///
  /// En contrat BASE la box renseigne `1794_0`. En HP/HC elle le laisse à zéro
  /// et ne remplit que les index par tranche : s'en tenir à `1794_0` afficherait
  /// un index nul à ces abonnés.
  int? get totalIndexWh {
    if (indexWh != null && indexWh! > 0) return indexWh;
    final tiers = tierIndexesWh.fold<int>(0, (sum, wh) => sum + wh);
    if (tiers > 0) return tiers;
    return indexWh;
  }

  /// Index total en kWh, pour l'affichage.
  double? get indexKWh =>
      totalIndexWh == null ? null : totalIndexWh! / 1000.0;

  /// Le contrat est-il en tarif unique ? Les index par tranche sont alors
  /// tous nuls et seul [indexWh] porte de l'information.
  bool get isSingleTariff => (contract ?? '').toUpperCase().startsWith('BASE');

  Duration get age => DateTime.now().difference(timestamp);

  /// Construit un snapshot depuis la réponse brute de `/getLinky`.
  factory LinkySnapshot.fromLinkyJson(
    Map<String, dynamic> json, {
    required String deviceName,
    required LinkySource source,
    DateTime? timestamp,
  }) {
    return LinkySnapshot(
      deviceName: deviceName,
      timestamp: timestamp ?? DateTime.now(),
      source: source,
      apparentPowerVA: _totalPower(json),
      indexWh: _asInt(json[LinkyKeys.index]),
      currentA: _asInt(json[LinkyKeys.current]),
      subscribedCurrentA: _asInt(json[LinkyKeys.subscribedCurrent]),
      maxPowerTodayVA: _positive(json[LinkyKeys.maxPowerToday]),
      maxPowerYesterdayVA: _positive(json[LinkyKeys.maxPowerYesterday]),
      linkyMode: _asInt(json[LinkyKeys.linkyMode]),
      phasePowersVA: _phases(json),
      contract: _asString(json[LinkyKeys.contract]),
      tariffPeriod: _asString(json[LinkyKeys.tariffPeriod]),
      meterSerial: _asString(json[LinkyKeys.meterSerial]),
      tierIndexesWh: LinkyKeys.tierIndexes
          .map((k) => _asInt(json[k]) ?? 0)
          .toList(growable: false),
    );
  }

  /// L'export horaire et la production arrivent par des requêtes séparées :
  /// on les attache après coup.
  LinkySnapshot withHourly(
    List<HourlySample> samples, {
    int? productionPowerVA,
  }) =>
      LinkySnapshot(
        deviceName: deviceName,
        timestamp: timestamp,
        source: source,
        apparentPowerVA: apparentPowerVA,
        productionPowerVA: productionPowerVA ?? this.productionPowerVA,
        indexWh: indexWh,
        currentA: currentA,
        subscribedCurrentA: subscribedCurrentA,
        maxPowerTodayVA: maxPowerTodayVA,
        maxPowerYesterdayVA: maxPowerYesterdayVA,
        phasePowersVA: phasePowersVA,
        linkyMode: linkyMode,
        contract: contract,
        tariffPeriod: tariffPeriod,
        meterSerial: meterSerial,
        tierIndexesWh: tierIndexesWh,
        hourly: samples,
      );

  Map<String, dynamic> toJson() => {
        'deviceName': deviceName,
        'hourly': hourly.map((s) => s.toJson()).toList(),
        'apparentPowerVA': apparentPowerVA,
        'productionPowerVA': productionPowerVA,
        'indexWh': indexWh,
        'currentA': currentA,
        'subscribedCurrentA': subscribedCurrentA,
        'maxPowerTodayVA': maxPowerTodayVA,
        'maxPowerYesterdayVA': maxPowerYesterdayVA,
        'phasePowersVA': phasePowersVA,
        'linkyMode': linkyMode,
        'contract': contract,
        'tariffPeriod': tariffPeriod,
        'meterSerial': meterSerial,
        'tierIndexesWh': tierIndexesWh,
        'source': source.name,
        'ts': timestamp.millisecondsSinceEpoch,
      };

  factory LinkySnapshot.fromJson(Map<String, dynamic> json) {
    return LinkySnapshot(
      deviceName: json['deviceName'] as String? ?? '',
      apparentPowerVA: _asInt(json['apparentPowerVA']),
      productionPowerVA: _asInt(json['productionPowerVA']),
      indexWh: _asInt(json['indexWh']),
      currentA: _asInt(json['currentA']),
      subscribedCurrentA: _asInt(json['subscribedCurrentA']),
      maxPowerTodayVA: _asInt(json['maxPowerTodayVA']),
      maxPowerYesterdayVA: _asInt(json['maxPowerYesterdayVA']),
      phasePowersVA:
          (json['phasePowersVA'] as List?)
              ?.map((e) => _asInt(e) ?? 0)
              .toList() ??
          const [],
      linkyMode: _asInt(json['linkyMode']),
      contract: _asString(json['contract']),
      tariffPeriod: _asString(json['tariffPeriod']),
      meterSerial: _asString(json['meterSerial']),
      tierIndexesWh:
          (json['tierIndexesWh'] as List?)?.map((e) => _asInt(e) ?? 0).toList() ??
              const [],
      hourly: (json['hourly'] as List?)
              ?.map((e) => HourlySample.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
      source: json['source'] == 'local' ? LinkySource.local : LinkySource.remote,
      timestamp:
          DateTime.fromMillisecondsSinceEpoch(_asInt(json['ts']) ?? 0),
    );
  }

  /// Le firmware renvoie tantôt des nombres, tantôt des chaînes.
  static int? _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  /// Le compteur est-il triphasé ? Son mode le dit, ou à défaut la
  /// présence de puissance sur les phases 2 et 3.
  static bool _isThreePhase(Map<String, dynamic> json) {
    final mode = _asInt(json[LinkyKeys.linkyMode]);
    if (mode != null) return mode == 2 || mode == 3 || mode == 7;
    return (_asInt(json[LinkyKeys.phase2Power]) ?? 0) > 0 ||
        (_asInt(json[LinkyKeys.phase3Power]) ?? 0) > 0;
  }

  /// Puissance de chaque phase, en triphasé seulement.
  static List<int> _phases(Map<String, dynamic> json) {
    if (!_isThreePhase(json)) return const [];
    if (_asInt(json[LinkyKeys.linkyMode]) == 2) return _historicPhases(json);
    return [
      _asInt(json[LinkyKeys.apparentPower]) ?? 0,
      _asInt(json[LinkyKeys.phase2Power]) ?? 0,
      _asInt(json[LinkyKeys.phase3Power]) ?? 0,
    ];
  }

  /// Historique triphasé : le compteur ne donne que la puissance totale
  /// (PAPP) et l'intensité de chaque phase. Comme la box (v3.3), PAPP est
  /// répartie au prorata des intensités, à parts égales si elles sont
  /// nulles ; sans PAPP, 200 VA par ampère. Vide sans intensités : le total
  /// seul est alors montré.
  static List<int> _historicPhases(Map<String, dynamic> json) {
    final known = [
      for (final key in const [
        LinkyKeys.current,
        LinkyKeys.phase2Current,
        LinkyKeys.phase3Current,
      ])
        _asInt(json[key]),
    ];
    if (known.every((a) => a == null)) return const [];
    final amps = [for (final a in known) a == null || a < 0 ? 0 : a];
    final total = _asInt(json[LinkyKeys.apparentPower]);
    if (total == null) return [for (final a in amps) a * 200];
    final sum = amps.fold<int>(0, (s, a) => s + a);
    final one = sum > 0 ? total * amps[0] ~/ sum : total ~/ 3;
    final two = sum > 0 ? total * amps[1] ~/ sum : total ~/ 3;
    return [one, two, total - one - two];
  }

  /// Puissance apparente totale : la somme des phases en triphasé.
  static int? _totalPower(Map<String, dynamic> json) {
    final phases = _phases(json);
    if (phases.isEmpty) return _asInt(json[LinkyKeys.apparentPower]);
    return phases.fold<int>(0, (sum, va) => sum + va);
  }

  /// Une puissance publiée par le compteur ; 0 veut dire « pas publiée ».
  static int? _positive(dynamic value) {
    final v = _asInt(value);
    return v == null || v <= 0 ? null : v;
  }

  static String? _asString(dynamic value) {
    if (value == null) return null;
    final s = value.toString().trim();
    return s.isEmpty ? null : s;
  }

  @override
  String toString() {
    final injected =
        productionPowerVA == null ? '' : ', +${productionPowerVA}VA injectés';
    final production =
        dailyProductionWh == null ? '' : '/${dailyProductionWh}Wh produits';
    return 'LinkySnapshot($deviceName, ${apparentPowerVA}VA$injected, '
        '${indexKWh?.toStringAsFixed(1)}kWh, '
        '${hourly.length}h/${dailyTotalWh}Wh$production, '
        '${source.name}, ${age.inSeconds}s)';
  }
}

/// Récupère les métriques Linky d'une box et les persiste pour le widget.
///
/// Marche indifféremment en accès LAN ou via le tunnel `remote.lixee-box.fr` :
/// seule la base URL change, et la cascade primaire/fallback des entrées
/// `saved_devices` s'en charge.
///
/// Ne dépend d'aucun `BuildContext` — appelable depuis un worker WorkManager,
/// un service de premier plan ou un handler FCM.
class WidgetDataService {
  static const _prefsKeyPrefix = 'widget_snapshot_';

  static const defaultLocalTimeout = BoxClient.defaultLocalTimeout;
  static const defaultRemoteTimeout = BoxClient.defaultRemoteTimeout;

  /// Relève une box. Retourne `null` si aucune URL n'a répondu.
  ///
  /// [mdnsResolver] est requis pour les hôtes `.local` ; passer
  /// `resolveMdnsIP` si l'appelant y a accès.
  static Future<LinkySnapshot?> fetchForDevice(
    String deviceEntry, {
    Future<String?> Function(String deviceName)? mdnsResolver,
    Duration localTimeout = defaultLocalTimeout,
    Duration remoteTimeout = defaultRemoteTimeout,
  }) async {
    final device = BoxDevice.tryParse(deviceEntry);
    if (device == null) {
      print('[WIDGET-DATA] Entrée illisible: ${redactEntry(deviceEntry)}');
      return null;
    }

    final routes = BoxClient.routes(
      device,
      mdnsResolver: mdnsResolver,
      localTimeout: localTimeout,
      remoteTimeout: remoteTimeout,
    );
    await for (final (candidate, route) in routes) {
      final baseUrl = route.baseUrl;

      try {
        // Les compléments partent en même temps que /getLinky : par le
        // tunnel, chaque aller-retour coûte une demi-seconde à plusieurs
        // secondes, et les enchaîner les additionnait.
        final extras = _fetchExtras(route);
        final body = await BoxClient.get(route, '/getLinky');
        if (body == null) {
          print('[WIDGET-DATA] $baseUrl: pas de réponse exploitable');
          BoxClient.dropSession(route);
          continue;
        }

        final decoded = jsonDecode(body);
        if (decoded is! Map<String, dynamic>) {
          print('[WIDGET-DATA] $baseUrl: JSON inattendu');
          continue;
        }

        BoxClient.remember(device, candidate);
        var snapshot = LinkySnapshot.fromLinkyJson(
          decoded,
          deviceName: device.name,
          source: route.source,
        );

        // Compléments facultatifs : un échec ici ne doit pas perdre le relevé.
        final (hourly, injected) = await extras;
        if (hourly.isNotEmpty || injected != null) {
          snapshot = snapshot.withHourly(
            hourly.isNotEmpty ? hourly : snapshot.hourly,
            productionPowerVA: injected,
          );
        }

        print('[WIDGET-DATA] $snapshot');
        return snapshot;
      } catch (e) {
        print('[WIDGET-DATA] $baseUrl échec: $e');
        BoxClient.dropSession(route);
      }
    }

    print('[WIDGET-DATA] Aucune URL joignable pour ${device.name}');
    return null;
  }

  /// Noms des box enregistrées, dans l'ordre de `saved_devices`.
  ///
  /// L'activité de configuration du widget s'en sert pour proposer un choix,
  /// y compris avant qu'un premier relevé ait eu lieu.
  static Future<List<String>> savedDeviceNames() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return (prefs.getStringList('saved_devices') ?? [])
        .map(BoxDevice.tryParse)
        .whereType<BoxDevice>()
        .map((d) => d.name)
        .toList(growable: false);
  }

  /// Relève les box enregistrées et persiste les snapshots.
  /// C'est le point d'entrée des workers background.
  ///
  /// [only] restreint le relevé à une box : sur un appui, le widget touché est
  /// le seul qui intéresse l'utilisateur, et balayer les autres allongerait
  /// l'attente de plusieurs secondes par box injoignable.
  ///
  /// [onResult] est appelé au fil de l'eau, une box après l'autre, avec un
  /// snapshot ou `null` si elle n'a pas répondu. C'est ce qui permet de
  /// publier au fur et à mesure : le système peut tuer le processus en cours
  /// de balayage, et tout ce qui n'a pas été écrit avant est perdu.
  ///
  /// Les box injoignables sont rapportées à part : sans elles, un échec est
  /// indiscernable d'un succès côté widget, qui garderait ses chiffres avec le
  /// même aplomb.
  static Future<({List<LinkySnapshot> snapshots, List<String> unreachable})>
      refreshAll({
    Future<String?> Function(String deviceName)? mdnsResolver,
    Duration localTimeout = defaultLocalTimeout,
    Duration remoteTimeout = defaultRemoteTimeout,
    String? only,
    Future<void> Function(String name, LinkySnapshot? snapshot)? onResult,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final entries = prefs.getStringList('saved_devices') ?? [];

    final snapshots = <LinkySnapshot>[];
    final unreachable = <String>[];
    for (final entry in entries) {
      final device = BoxDevice.tryParse(entry);
      if (device == null) continue;
      if (only != null && device.name != only) continue;

      final snapshot = await fetchForDevice(
        entry,
        mdnsResolver: mdnsResolver,
        localTimeout: localTimeout,
        remoteTimeout: remoteTimeout,
      );
      if (snapshot != null) {
        await saveSnapshot(snapshot);
        snapshots.add(snapshot);
      } else {
        unreachable.add(device.name);
      }
      await onResult?.call(device.name, snapshot);
    }
    return (snapshots: snapshots, unreachable: unreachable);
  }

  /// Persiste un snapshot, sauf si un plus récent est déjà stocké.
  ///
  /// Plusieurs sources peuvent écrire en concurrence — un poll encore en vol
  /// et un push qui arrive. Sans cette garde, la réponse lente écrase la
  /// valeur fraîche. Retourne `false` si l'écriture a été refusée.
  static Future<bool> saveSnapshot(LinkySnapshot snapshot) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final key = _prefsKeyPrefix + snapshot.deviceName;

    final existing = prefs.getString(key);
    if (existing != null) {
      try {
        final previous = LinkySnapshot.fromJson(jsonDecode(existing));
        if (!snapshot.timestamp.isAfter(previous.timestamp)) {
          return false;
        }
      } catch (_) {
        // Snapshot précédent illisible : on l'écrase.
      }
    }

    await prefs.setString(key, jsonEncode(snapshot.toJson()));
    return true;
  }

  /// Relit le dernier snapshot connu, sans accès réseau.
  static Future<LinkySnapshot?> readSnapshot(String deviceName) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final raw = prefs.getString(_prefsKeyPrefix + deviceName);
    if (raw == null) return null;
    try {
      return LinkySnapshot.fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  /// Ferme les sessions ouvertes.
  ///
  /// À n'appeler que depuis un isolate qui se termine : au premier plan, ces
  /// sessions sont partagées avec l'écran d'accueil.
  static void disposeAll() => BoxClient.disposeAll();

  // --- Interne -------------------------------------------------------------

  /// Adresse IEEE du ZLinky, par box. Découverte via `/getDevices`, qui est
  /// bien plus lourd que l'export lui-même.
  static final Map<String, String> _linkyIeee = {};

  /// IEEE du compteur de production, quand l'installation en a un.
  static final Map<String, String> _productionIeee = {};

  /// Découvertes gardées dans les préférences : un appui sur widget démarre
  /// souvent un isolate neuf, qui referait sinon `/getDevices` à chaque fois.
  /// Refaites une fois par jour, pour voir un compteur appairé entre-temps.
  static const _prefsMetersPrefix = 'linky_meters_';
  static const _metersLifetime = Duration(hours: 24);

  /// Relève l'historique et la puissance injectée, sans jamais échouer :
  /// ce sont des compléments, leur absence ne doit pas perdre le relevé.
  static Future<(List<HourlySample>, int?)> _fetchExtras(BoxRoute route) async {
    try {
      if (!await _knowMeters(route)) return (const <HourlySample>[], null);
      // Chacun son échec : une production qui tarde ne doit pas emporter un
      // historique déjà reçu, et inversement.
      return await (
        _orElse(_fetchHourly(route), const <HourlySample>[]),
        _orElse(_fetchProductionPower(route), null),
      ).wait;
    } catch (e) {
      print('[WIDGET-DATA] Complément indisponible: $e');
      return (const <HourlySample>[], null);
    }
  }

  static Future<T> _orElse<T>(Future<T> request, T fallback) async {
    try {
      return await request;
    } catch (e) {
      print('[WIDGET-DATA] Complément indisponible: $e');
      return fallback;
    }
  }

  /// S'assure que les compteurs de la box sont connus. `false` sans ZLinky.
  static Future<bool> _knowMeters(BoxRoute route) async {
    final key = route.device.key;
    if (_linkyIeee.containsKey(key)) return true;

    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_prefsMetersPrefix + key);
    if (stored != null) {
      try {
        final json = jsonDecode(stored) as Map<String, dynamic>;
        final at = DateTime.fromMillisecondsSinceEpoch(json['at'] as int);
        if (DateTime.now().difference(at) < _metersLifetime) {
          _linkyIeee[key] = json['consumption'] as String;
          final production = json['production'] as String?;
          if (production != null) _productionIeee[key] = production;
          return true;
        }
      } catch (_) {
        // Entrée illisible : on redécouvre.
      }
    }

    final body = await BoxClient.get(route, '/getDevices');
    if (body == null) return false;
    final meters = _discoverMeters(body);
    final consumption = meters.consumption;
    if (consumption == null) {
      print('[WIDGET-DATA] Aucun ZLinky trouvé sur ${route.device.name}');
      return false;
    }
    _linkyIeee[key] = consumption;
    if (meters.production != null) {
      _productionIeee[key] = meters.production!;
      print('[WIDGET-DATA] ${route.device.name}: compteur de production détecté');
    } else {
      _productionIeee.remove(key);
    }
    await prefs.setString(
      _prefsMetersPrefix + key,
      jsonEncode({
        'at': DateTime.now().millisecondsSinceEpoch,
        'consumption': consumption,
        'production': meters.production,
      }),
    );
    return true;
  }

  /// SINSTI, puissance apparente injectée, dans le cluster privé LiXee.
  ///
  /// Identifié en comparant deux relevés pendant que la production chutait :
  /// cet attribut est passé de 1179 à 268 en suivant l'export horaire, quand
  /// 0x0B04/0x0511 restait figé autour de 230 — c'était la tension, dont la
  /// proximité numérique avec une puissance plausible avait d'abord induit en
  /// erreur. L'attribut voisin 0x0208 varie en sens inverse : c'est SINSTS.
  ///
  /// Ces libellés n'existent qu'en mode standard ; en historique le cluster
  /// les laisse à zéro. `/getLinky` ne remonte qu'un seul compteur, d'où le
  /// passage par `/getDevice`.
  static const _injectedPowerCluster = 'FF66';
  static const _injectedPowerAttribute = '519';

  /// Relève la puissance injectée. `null` sans compteur de production.
  static Future<int?> _fetchProductionPower(BoxRoute route) async {
    final ieee = _productionIeee[route.device.key];
    if (ieee == null) return null;

    final body = await BoxClient.get(route, '/getDevice?id=$ieee');
    if (body == null) return null;

    try {
      var decoded = jsonDecode(body);
      // La réponse est tantôt l'objet direct, tantôt indexée par IEEE.
      if (decoded is Map && decoded[ieee] is Map) decoded = decoded[ieee];
      if (decoded is! Map) return null;
      final cluster = decoded[_injectedPowerCluster];
      if (cluster is! Map) return null;
      return _fromHex(cluster[_injectedPowerAttribute]);
    } catch (e) {
      print('[WIDGET-DATA] /getDevice illisible: $e');
      return null;
    }
  }

  /// Dernier export horaire réussi, par box. L'historique ne bouge qu'à
  /// l'heure : inutile de le retélécharger à chaque relevé.
  ///
  /// L'historique est gardé avec sa date. Seule la date l'était : un export
  /// reçu puis perdu (relevé en échec, ou demandé par les widgets et non par
  /// le kiosque) laissait le graphe vide pendant dix minutes.
  static final Map<String, ({DateTime at, List<HourlySample> samples})>
  _lastHourlyFetch = {};
  static const _hourlyInterval = Duration(minutes: 10);

  /// Récupère la consommation horaire des 24 dernières heures.
  ///
  /// Retourne une liste vide en cas d'échec : le graphe est un complément,
  /// son absence ne doit jamais faire échouer le relevé principal.
  static Future<List<HourlySample>> _fetchHourly(BoxRoute route) async {
    final device = route.device;
    final last = _lastHourlyFetch[device.key];
    if (last != null && DateTime.now().difference(last.at) < _hourlyInterval) {
      return last.samples;
    }

    final ieee = _linkyIeee[device.key];
    if (ieee == null) return const [];

    final csv = await BoxClient.get(
      route,
      '/exportEnergyChart?IEEE=$ieee&time=hour',
    );
    if (csv == null) return const [];

    final samples = parseHourlyCsv(csv);
    _lastHourlyFetch[device.key] = (at: DateTime.now(), samples: samples);
    return samples;
  }

  /// Repère les ZLinky appairés et distingue celui de production.
  ///
  /// Une installation productrice en porte deux : le contrat du second est
  /// annoncé `PRODUCTEUR` dans le cluster privé LiXee. On ne se fie pas au
  /// `linkyMode`, dont les valeurs varient selon le firmware.
  static ({String? consumption, String? production}) _discoverMeters(
    String devicesJson,
  ) {
    String? consumption;
    String? production;
    try {
      final decoded = jsonDecode(devicesJson);
      if (decoded is! Map<String, dynamic>) return (consumption: null, production: null);

      for (final entry in decoded.entries) {
        final device = entry.value;
        if (device is! Map) continue;
        final info = device['INFO'];
        if (info is! Map) continue;
        if (!(info['model']?.toString() ?? '').startsWith('ZLinky')) continue;

        final contract = (device['FF66'] as Map?)?['0']?.toString() ?? '';
        if (contract.toUpperCase().contains('PRODUCTEUR')) {
          production ??= entry.key;
        } else {
          consumption ??= entry.key;
        }
      }
    } catch (e) {
      print('[WIDGET-DATA] /getDevices illisible: $e');
    }
    return (consumption: consumption, production: production);
  }

  /// Décode une valeur de `/getDevices`, donnée en hexadécimal signé
  /// (`00E6`, `-0000005B4C05`) là où `/getLinky` renvoie des décimaux.
  static int? _fromHex(Object? raw) {
    var text = raw?.toString().trim() ?? '';
    if (text.isEmpty) return null;
    final negative = text.startsWith('-');
    if (negative) text = text.substring(1);
    final value = int.tryParse(text, radix: 16);
    return value == null ? null : (negative ? -value : value);
  }

  /// Décode le CSV de `/exportEnergyChart`.
  ///
  /// Format : BOM UTF-8, séparateur `;`, une ligne par heure (`18H;167;167;…`).
  /// Les colonnes utiles sont repérées par leur en-tête et non par leur rang :
  /// une box en BASE renvoie 7 colonnes, une box en HP/HC 9 — avec en prime
  /// des cellules vides pour la période inactive et une colonne de sous-comptage
  /// quand un usage est suivi à part.
  @visibleForTesting
  static List<HourlySample> parseHourlyCsv(String csv) {
    final lines = csv
        .replaceFirst('﻿', '')
        .split(RegExp(r'\r?\n'))
        .where((l) => l.trim().isNotEmpty)
        .toList();
    if (lines.length < 2) return const [];

    final header = lines.first.split(';');
    var column = header.indexWhere(
      (h) => h.toLowerCase().contains('consommation totale'),
    );
    if (column < 0) column = 1; // Repli : la première colonne de valeurs.

    // Absente si aucun tarif n'est paramétré sur la box.
    final costColumn = header.indexWhere(
      (h) => h.toLowerCase().contains('cout total'),
    );

    // Absentes hors installation productrice. « Production totale » et non
    // « Production » tout court : la seconde porte la valeur signée, la
    // première la quantité injectée.
    final productionColumn = header.indexWhere(
      (h) => h.toLowerCase().contains('production totale'),
    );
    final revenueColumn = header.indexWhere(
      (h) => h.toLowerCase().contains('revenu'),
    );

    // Avant le total viennent les index tarifaires, puis les sous-compteurs,
    // puis « Production » : la box n'émet que les colonnes qui ont une valeur.
    final tariffColumns = <int, int>{};
    final subMeterColumns = <int, String>{};
    for (var i = 1; i < column; i++) {
      final name = header[i].replaceFirst(_whSuffix, '').trim();
      if (name.isEmpty || name.toLowerCase() == 'production') continue;
      final attribute = tariffAttribute(name);
      if (attribute != null) {
        tariffColumns[i] = attribute;
      } else {
        subMeterColumns[i] = name;
      }
    }

    final samples = <HourlySample>[];
    for (final line in lines.skip(1)) {
      final cells = line.split(';');
      if (cells.length <= column) continue;

      final hour = int.tryParse(cells[0].replaceAll(RegExp(r'[^0-9]'), ''));
      final wh = int.tryParse(cells[column].trim());
      if (hour == null || wh == null) continue;

      samples.add(HourlySample(
        hour,
        wh,
        _cell(cells, costColumn),
        _cell(cells, productionColumn).round(),
        _cell(cells, revenueColumn),
        {
          for (final e in tariffColumns.entries)
            if (_cell(cells, e.key).round() case final value when value > 0)
              e.value: value,
        },
        {
          for (final e in subMeterColumns.entries)
            if (_cell(cells, e.key).round() case final value when value > 0)
              e.value: value,
        },
      ));
    }
    return samples;
  }

  /// L'unité en fin d'en-tête : « Véhicule (Wh) ».
  static final _whSuffix = RegExp(r'\s*\(Wh\)\s*$');

  /// Attribut Metering d'une colonne tarifaire de l'export, d'après son
  /// en-tête ; `null` si la colonne est celle d'un sous-compteur.
  ///
  /// Les en-têtes viennent du gabarit du ZLinky et ne dépendent pas du
  /// contrat : « HC / EJPHN / BBRHCJB / EASF01 », « BBRHCJW / EASF03 »… Seul
  /// le libellé EASF les distingue sans ambiguïté, « BBRHPJB » figurant dans
  /// deux d'entre eux. Le gabarit nomme « EASF10 » l'attribut 272, et laisse
  /// le 274 sans nom.
  static int? tariffAttribute(String header) {
    final name = header.toUpperCase();
    if (name == 'BASE') return 256;
    if (name == '274') return 274;
    const byLabel = {
      'EASF01': 256,
      'EASF02': 258,
      'EASF03': 260,
      'EASF04': 262,
      'EASF05': 264,
      'EASF06': 266,
      'EASF07': 268,
      'EASF08': 270,
      'EASF09': 272,
      'EASF10': 272,
    };
    for (final e in byLabel.entries) {
      if (name.endsWith(e.key)) return e.value;
    }
    return null;
  }

  /// Lit une cellule numérique. Les montants arrivent avec une virgule
  /// décimale, et l'export laisse des cellules vides pour ce qui ne s'applique
  /// pas à l'heure considérée.
  static double _cell(List<String> cells, int column) {
    if (column < 0 || cells.length <= column) return 0;
    return double.tryParse(cells[column].trim().replaceAll(',', '.')) ?? 0;
  }

}
