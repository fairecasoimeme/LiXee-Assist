import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zigpower_connect/panel/panel_history.dart';
import 'package:zigpower_connect/panel/panel_solar.dart';
import 'package:zigpower_connect/panel/panel_views.dart';
import 'package:zigpower_connect/services/device_cards.dart';
import 'package:zigpower_connect/services/device_control_service.dart';
import 'package:zigpower_connect/services/energy_detail_service.dart';
import 'package:zigpower_connect/services/energy_history_api.dart';
import 'package:zigpower_connect/services/solar_router.dart';
import 'package:zigpower_connect/services/widget_data_service.dart';
import 'package:zigpower_connect/tv/tv_tabs.dart';

/// Des fiches au format de `/api/zigbee/cards`, avec les valeurs d'une
/// installation réelle.
const _cards = '''
{"now":1,"ha":false,"devices":[
 {"ieee":"0C4314FFFE6A95FB","short":30210,"endpoint":1,"alias":"Volet","model":"TS130F",
  "radio":0,"cover":100,
  "states":[{"k":"0102_8","n":"current_position","v":"100","u":"%"},
   {"k":"0102_61441","n":"calibration","v":"01","u":""},
   {"k":"0102_61443","n":"calibration_time","v":"000A","u":""}],
  "actions":[{"i":0,"n":"UP","c":250,"e":1,"v":1}]},
 {"ieee":"EEA1721BD4053C88","alias":"","model":"EcoWatt","ip":true,"radio":0,"cover":-1,
  "states":[{"k":"FF20_0","n":"Signal maintenant","v":"1","u":""},
   {"k":"FF20_1","n":"Signal du jour","v":"2","u":""},
   {"k":"FF20_2","n":"Signal de demain","v":"3","u":""}],"actions":[]},
 {"ieee":"FE82E98B24510BC2","alias":"Météo","model":"Meteo","ip":true,"radio":0,
  "states":[{"k":"0402_0","n":"Temperature","v":"7.20","u":"°C"},
   {"k":"0405_0","n":"Humidite","v":"87.00","u":"%"},
   {"k":"FF21_1","n":"Max aujourd'hui","v":"11.50","u":"°C"},
   {"k":"FF21_2","n":"Min demain","v":"7.70","u":"°C"},
   {"k":"FF21_3","n":"Max demain","v":"14.90","u":"°C"},
   {"k":"FF21_4","n":"Pluie demain","v":"0.00","u":"mm"}],"actions":[]},
 {"ieee":"0AD60253A79976EA","alias":"Véhicule","model":"go-e-Charger","ip":true,"radio":0,
  "states":[{"k":"0006_0","n":"Charge autorisee","v":"01","u":""},
   {"k":"FF10_0","n":"Etat (1 libre 2 charge 3 attente 4 fini 5 err)","v":"2","u":""},
   {"k":"0B04_1291","n":"Puissance","v":"3200","u":"W"},
   {"k":"0702_0","n":"Energie","v":"711594","u":"Wh"}],
  "actions":[{"i":0,"n":"ON","c":146,"e":1,"v":1}]},
 {"ieee":"021E4BFFFED71CEE","alias":"Téléphone","model":"Freebox-Presence","ip":true,"radio":212,
  "states":[{"k":"0406_0","n":"Presence","v":"0","u":""},
   {"k":"FF20_10","n":"Derniere activite (min)","v":"98","u":"min"}],"actions":[]},
 {"ieee":"F68177AC371AF4D8","alias":"Freebox","model":"Freebox","ip":true,"radio":0,
  "states":[{"k":"0006_0","n":"WiFi","v":"01","u":""},
   {"k":"FF20_0","n":"Internet (1 en ligne, 0 coupe)","v":"1","u":""},
   {"k":"0406_0","n":"Quelqu'un a la maison","v":"1","u":""}],"actions":[]}
]}''';

DeviceSnapshot _bare(String ieee, {List<DeviceReading> readings = const []}) =>
    DeviceSnapshot(
      boxName: 'box',
      ieee: ieee,
      label: ieee,
      model: '',
      shortAddr: 0,
      endpoint: 1,
      timestamp: DateTime(2026),
      readings: readings,
    );

/// Réponse réelle de `/api/energy/history`, réduite à trois jours.
const _history = '''
{"configured":true,"gran":"day","from":20261129,"to":20261202,"today":20261201,
"device":"zlinky","unit":"Wh",
"keys":["2026-11-29","2026-11-30","2026-12-01","2026-12-02"],
"series":[
 {"key":"256","name":"BASE","type":"index","color":"#2980b9","price":0.15,"data":[40000,30000,11000,null]},
 {"key":"sub_0","name":"Véhicule","type":"submeter","color":"#e7e240","price":0.15,
  "prices":[0.15,0.15,0.15,0],"data":[0,5000,0,null]},
 {"key":"prod","name":"Production","type":"prod","color":"#27ae60","price":0.62,"data":[5578,6444,425,null]}],
"temp":[{"ieee":"FE82E98B24510BC2","name":"Météo","avg":[11.7,11.8,5.9,null],"min":[9.4,7.1,5.3,null],"max":[13.6,15.7,6.7,null]}],
"costs":{"abo":24.0,"cspe":0.03,"cta":3.0,"prodPrice":0.62},"periodFactor":0.033333}''';

void main() {
  group('fiches de la box', () {
    final cards = DeviceCard.parse(_cards)!;
    DeviceSnapshot done(String ieee) =>
        DeviceCard.complete(_bare(ieee), cards[ieee]);

    test('un appareil IP se lit en clair', () {
      final car = done('0AD60253A79976EA');
      expect(car.ip, isTrue);
      expect(car.label, 'Véhicule');
      final shown = tvShownReadings(car);
      // L'état d'abord, en mots.
      expect(tvReadingValue(shown.first), 'En charge');
      expect(tvReadingName(shown.first), 'État');
      expect(tvSpeaksForItself(shown.first), isTrue);
      expect(tvReadingValue(car.reading('Puissance')!), endsWith('200 W'));
      expect(tvReadingValue(car.reading('Energie')!), '712 kWh');
      expect(tvReadingValue(car.reading('Charge autorisee')!), 'Oui');
      // Le kiosque montre, il ne commande pas.
      expect(car.actions, isEmpty);
    });

    test('présence, box Internet et EcoWatt', () {
      final phone = done('021E4BFFFED71CEE');
      expect(phone.online, isFalse);
      expect(tvReadingValue(phone.readings.first), 'Absent');
      expect(tvReadingName(phone.readings[1]), 'Dernière activité');
      final freebox = done('F68177AC371AF4D8');
      expect(tvReadingValue(tvShownReadings(freebox).first), 'En ligne');
      expect(
        tvReadingName(freebox.reading("Quelqu'un a la maison")!),
        "Quelqu'un à la maison",
      );
      final eco = done('EEA1721BD4053C88');
      expect(eco.label, 'EcoWatt');
      expect(tvReadingValue(eco.readings[1]), 'Orange');
    });

    test('le modèle vient de la fiche pour un appareil IP', () {
      final bare = DeviceSnapshot(
        boxName: 'box',
        ieee: 'EEA1721BD4053C88',
        label: 'EcoWatt',
        model: 'RTE EcoWatt v5',
        shortAddr: 0,
        endpoint: 1,
        timestamp: DateTime(2026),
      );
      final eco = DeviceCard.complete(bare, cards['EEA1721BD4053C88']);
      expect(eco.model, 'EcoWatt');
      expect(HomeSignals.of([eco]).hasEco, isTrue);
    });

    test('un volet sans gabarit lisible retrouve position et commandes', () {
      final cover = done('0C4314FFFE6A95FB');
      expect(cover.ip, isFalse);
      expect(cover.shortAddr, 30210);
      expect(cover.reading('current_position')!.value, 100);
      // Les réglages du module, en hexadécimal brut, ne sont pas des mesures.
      expect(cover.readings, hasLength(1));
      expect(cover.actions.single.command, 250);
    });

    test('un appareil déjà mesuré garde ses lectures', () {
      const own = DeviceReading(
        name: 'Temperature',
        cluster: '0402',
        attribute: 0,
        value: 20,
      );
      final kept = DeviceCard.complete(
        _bare('FE82E98B24510BC2', readings: [own]),
        cards['FE82E98B24510BC2'],
      );
      expect(kept.readings.single.value, 20);
    });

    test('une requête refusée garde les dernières fiches', () {
      final now = DateTime(2026, 12, 1, 10);
      choose(Map<String, DeviceCard>? fresh, int? minutes, {bool ok = true}) =>
          DeviceControlService.chooseCards(
            fresh: fresh,
            answered: ok,
            known:
                minutes == null
                    ? null
                    : (now.subtract(Duration(minutes: minutes)), cards),
            now: now,
          );
      expect(choose(cards, null).cards, cards);
      // Refusée, mais connue : gardée, et la box n'est pas dite ancienne.
      expect(choose(null, 2).cards, cards);
      expect(choose(null, 2).absent, isFalse);
      expect(choose(null, 20).cards, isNull);
      expect(choose(null, 20).absent, isFalse);
      // Jamais vue : absente seulement si la box a répondu.
      expect(choose(null, null).absent, isTrue);
      expect(choose(null, null, ok: false).absent, isFalse);
    });

    test('box ancienne : pas de fiches', () {
      expect(DeviceCard.parse('<html>'), isNull);
      expect(DeviceCard.parse('{"status":"error"}'), isNull);
    });

    test('signaux de la maison', () {
      final signals = HomeSignals.of([
        for (final ieee in cards.keys) done(ieee),
      ]);
      expect(signals.ecoNow, 1);
      // Le plus tendu de l'instant et du jour.
      expect(signals.eco, 2);
      expect(signals.ecoTomorrow, 3);
      expect(signals.outdoor, 7.2);
      expect(signals.maxTomorrow, 14.9);
      expect(HomeSignals.of(const []).hasWeather, isFalse);
    });
  });

  group('historique', () {
    final h = EnergyHistory.parse(_history)!;

    test('énergie, coût comme la box, injection et températures', () {
      expect(h.points, hasLength(4));
      expect(h.points[1].wh, 35000);
      // 35 kWh × (0,15 + 0,03) + (24 + 3) / 30.
      expect(h.points[1].eur, closeTo(35 * 0.18 + 0.9, 0.001));
      expect(h.points[3].wh, isNull);
      expect(h.producedWh, 5578 + 6444 + 425);
      expect(h.totalWh, 86000);
      expect(h.priced, isTrue);
      expect(h.series.map((s) => s.name), ['BASE', 'Véhicule']);
      expect(h.temperatures.single.average[2], 5.9);
      expect(h.points[0].date, DateTime(2026, 11, 29));
    });

    test('une période en cours se compare au même moment', () {
      EnergyHistory days(List<int?> wh) => EnergyHistory(
        points: [
          for (final (i, v) in wh.indexed)
            HistoryPoint('2026-12-0${i + 1}', v, null, 0),
        ],
      );
      final now = DateTime(2026, 12, 3, 9);
      // Le 3, incomplet, ne compte pas.
      expect(
        days([100, 110, 5, null]).changeFrom(days([100, 100, 100, 900]), now),
        closeTo(5, 1e-9),
      );
      // Rien d'enregistré avant : pas de comparaison.
      expect(days([100, 100]).changeFrom(days([0, 0]), now), isNull);
    });

    test('réponses inattendues', () {
      expect(EnergyHistory.parse('{"configured":false}'), isNull);
      expect(EnergyHistory.parse('Not found'), isNull);
    });

    test('périodes', () {
      final week = HistoryPeriod.of(HistorySpan.week, DateTime(2026, 12, 1));
      expect(week.from, DateTime(2026, 11, 30));
      expect(week.to, DateTime(2026, 12, 6));
      expect(week.shift(-1).from, DateTime(2026, 11, 23));
      final month = HistoryPeriod.of(HistorySpan.month, DateTime(2026, 1, 31));
      expect(month.shift(1).to, DateTime(2026, 2, 28));
      expect(month.shift(-1).label, 'décembre 2025');
      expect(
        HistoryPeriod.of(HistorySpan.day, DateTime(2026, 12, 1)).path,
        '/api/energy/history?gran=hour&from=20261201&to=20261201',
      );
      expect(week.contains(DateTime(2026, 12, 6, 23, 59)), isTrue);
    });

    for (final size in const [
      Size(360, 640),
      Size(750, 1334),
      Size(900, 420),
    ]) {
      testWidgets('écran de ${size.width} × ${size.height}', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final asked = <HistoryPeriod>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: PanelHistoryScreen(
              now: DateTime(2026, 12, 1, 9),
              load: (p) async {
                asked.add(p);
                return h;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        // Le mois en cours, puis le précédent pour comparer.
        expect(asked.map((p) => p.label), ['décembre 2026', 'novembre 2026']);
        expect(find.text('86,00 kWh   ', findRichText: true), findsNothing);
        expect(
          find.textContaining('86,00 kWh', findRichText: true),
          findsWidgets,
        );
        await tester.tap(find.text('Semaine'));
        await tester.pumpAndSettle();
        expect(find.text('du 30/11 au 6/12/2026'), findsOneWidget);
        await tester.tapAt(tester.getCenter(find.byType(CustomPaint).last));
        await tester.pumpAndSettle();
        expect(find.textContaining('Météo'), findsWidgets);
        await tester.tap(find.text('En kWh'));
        await tester.pumpAndSettle();
        expect(find.text('En euros'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    const plugs = '''
{"enabled":true,"gran":"day","plugs":[
 {"ieee":"A","ep":1,"name":"Lave-linge","data":{"2026-11-29":[95,2],"2026-11-30":[0,0],"2026-12-01":[720,1]}},
 {"ieee":"B","ep":1,"name":"Chauffe-eau de la salle de bain","data":{}}]}''';

    test('frise des prises', () {
      final p = HistoryPlug.parse(plugs);
      expect(p, hasLength(2));
      expect(p.first.minutes, 815);
      expect(p.first.switches, 3);
      expect(p.first.data['2026-11-30']!.minutes, 0);
      expect(p[1].data, isEmpty);
      expect(HistoryPlug.parse('{"enabled":false,"plugs":[]}'), isEmpty);
      expect(HistoryPlug.parse('Not found'), isEmpty);
      expect(HistoryPlug.slotMinutes('2026-12-01 08'), 60);
      expect(HistoryPlug.slotMinutes('2026-12-01'), 1440);
      expect(HistoryPlug.slotMinutes('2026-02'), 28 * 1440);
      expect(
        HistoryPeriod.of(HistorySpan.year, DateTime(2026)).plugsPath,
        '/api/energy/history/plugs?gran=month&from=20260101&to=20261231',
      );
    });

    testWidgets('la frise et le temps de chaque prise', (tester) async {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: PanelHistoryScreen(
            now: DateTime(2026, 12, 1, 9),
            load: (_) async => h,
            loadPlugs: (_) async => HistoryPlug.parse(plugs),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Lave-linge'), findsOneWidget);
      expect(find.text('13 h 35 · 3 fois'), findsOneWidget);
      expect(find.text('pas enregistré'), findsOneWidget);
      final painter =
          tester
              .widgetList<CustomPaint>(find.byType(CustomPaint))
              .map((c) => c.painter)
              .whereType<HistoryPainter>()
              .single;
      expect(painter.plugs, hasLength(2));
      expect(tester.takeException(), isNull);
    });

    test('sondes sans mesure sur la période', () {
      const empty = EnergyHistory(
        points: [HistoryPoint('2026-12-01', 1, null, 0)],
        temperatures: [
          HistoryTemperature('Vide', [null], [null], [null]),
          HistoryTemperature('Météo', [5.0], [4.0], [6.0]),
        ],
      );
      expect(HistoryPainter.sensors(empty).single.name, 'Météo');
      expect(HistoryPainter.sensors(h).single.name, 'Météo');
    });

    testWidgets('sans réponse des prises, l\'historique reste', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: PanelHistoryScreen(
            now: DateTime(2026, 12, 1, 9),
            load: (_) async => h,
            loadPlugs: (_) async => throw StateError('x'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Vos prises'), findsNothing);
      expect(
        find.textContaining('86,00 kWh', findRichText: true),
        findsWidgets,
      );
    });

    testWidgets('box sans historique, ou muette', (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: PanelHistoryScreen(load: (_) async => null)),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('mettez-la à jour'), findsOneWidget);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelHistoryScreen(
            key: UniqueKey(),
            load: (_) async => throw StateError('x'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('La box ne répond pas.'), findsOneWidget);
    });
  });

  group('températures', () {
    test('la dernière valeur est celle de l\'heure en cours', () {
      final hours = [for (var i = 0; i < 24; i++) i == 5 ? null : i * 1.0];
      final t =
          HourlyTemperature.parse(
            jsonEncode({
              'enabled': true,
              'sensors': [
                {'ieee': 'x', 'name': 'Dehors', 'hour': hours},
              ],
            }),
            now: DateTime(2026, 12, 1, 9, 20),
          )!.single;
      expect(t.byHour[9], 23);
      expect(t.byHour[10], 0);
      expect(t.byHour.containsKey(15), isFalse);
      final back = EnergyExtras.fromJson(
        jsonDecode(jsonEncode(EnergyExtras(temperatures: [t]).toJson()))
            as Map<String, dynamic>,
      );
      expect(back.temperatures.single.byHour[9], 23);
    });

    testWidgets('courbes et légende sur le graphe de la vue Énergie', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(230, 260);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TvHourlyChart(
              samples: [for (var i = 0; i < 24; i++) HourlySample(i, 500 + i)],
              legendSize: 12,
              temperatures: const [
                HourlyTemperature('Temp int', {22: 20.2, 23: 20.3}),
                HourlyTemperature('Météo', {23: 8.14}),
                HourlyTemperature('Chambre du fond au premier étage', {}),
              ],
            ),
          ),
        ),
      );
      expect(find.text('Temp int 20,3°'), findsOneWidget);
      expect(find.text('Météo 8,1°'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test('graphe désactivé, ou autre réponse', () {
      expect(
        HourlyTemperature.parse('{"enabled":false,"sensors":[]}'),
        isEmpty,
      );
      expect(HourlyTemperature.parse('{}'), isNull);
    });
  });

  group('routeur solaire', () {
    const body =
        '{"enabled":true,"charger":{"ieee":"x","enabled":true,"device":"Borne",'
        '"online":true,"car":2,"power":3200},'
        '"loads":[{"ieee":"a","name":"","device":"Ballon","st":"on","used":1500,"wh":2300},'
        '{"ieee":"b","name":"Radiateur","st":"nosurplus","used":0,"wh":0}],'
        '"live":{"ok":true,"surplus":1800,"routed":1500,"inject":300,'
        '"todayWh":4200,"todayEur":0.63,"reason":"Ballon allumé"}}';

    test('décodage', () {
      final r = SolarRouter.parse(body)!;
      expect(r.surplusW, 1800);
      expect(r.loads.first.name, 'Ballon');
      expect(r.loads.first.running, isTrue);
      expect(r.loads[1].label, 'Pas assez de soleil');
      expect(r.charger!.label, 'En charge');
      expect(SolarRouter.parse('{"status":"error"}'), isNull);
      expect(
        PanelSolarCard.of(
          SolarRouter.parse(
            body.replaceFirst('"enabled":true', '"enabled":false'),
          ),
        ),
        isNull,
      );
    });

    testWidgets('carte, sur un écran étroit', (tester) async {
      tester.view.physicalSize = const Size(340, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: PanelSolarCard.of(SolarRouter.parse(body))),
        ),
      );
      expect(find.textContaining('1,8 kW', findRichText: true), findsWidgets);
      expect(find.textContaining('non achetée'), findsOneWidget);
      expect(find.text('3,2 kW'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('pastilles EcoWatt et météo', (tester) async {
    tester.view.physicalSize = const Size(340, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: PanelStatusStrip(
            weather: null,
            alerts: [],
            signals: HomeSignals(
              ecoNow: 1,
              ecoToday: 2,
              ecoTomorrow: 3,
              outdoor: 7.2,
              maxToday: 11.5,
              minTomorrow: 7.7,
              maxTomorrow: 14.9,
              rainTomorrow: 0,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byIcon(Icons.eco_outlined));
    await tester.pumpAndSettle();
    expect(find.text('EcoWatt : orange'), findsOneWidget);
    expect(find.textContaining('Demain : rouge'), findsOneWidget);
    await tester.tap(find.text('7°'));
    await tester.pumpAndSettle();
    expect(find.text('Dehors : 7,2 °C'), findsOneWidget);
    expect(find.textContaining('sans pluie'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 25));
  });
}
