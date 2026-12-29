import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zigpower_connect/services/box_client.dart';
import 'package:zigpower_connect/services/energy_detail_service.dart';
import 'package:zigpower_connect/services/widget_data_service.dart';
import 'package:zigpower_connect/tv/tv_tabs.dart';

/// Les 24 heures jusqu'à [last] comprise.
List<HourlySample> _hours(int last) => [
  for (var i = 23; i >= 0; i--) HourlySample((last - i) % 24, 500, 0.1),
];

UtilityMeter _gas(
  int last, {
  String unit = 'm3',
  double kwh = 11.2,
  double value = 0.1,
}) => UtilityMeter(
  kind: UtilityKind.gas,
  unit: unit,
  price: 0.12,
  kwhCoefficient: kwh,
  // L'heure H vaut H fois [value] : chaque barre dit d'où elle vient.
  hourly: [
    for (var i = 23; i >= 0; i--)
      UtilitySample((last - i) % 24, ((last - i) % 24) * value),
  ],
);

void main() {
  group('Conversion du gaz', () {
    test('suit la règle de la box', () {
      double factor(String unit, double kwh) =>
          _gas(10, unit: unit, kwh: kwh).kwhPerUnit;
      expect(factor('Wh', 0), 0.001);
      expect(factor('kWh', 0), 1);
      expect(factor('m3', 11.2), 11.2);
      expect(factor('m3', 0), 0);
      const water = UtilityMeter(
        kind: UtilityKind.water,
        unit: 'L',
        kwhCoefficient: 5,
      );
      expect(water.kwhPerUnit, 0);
    });

    test('le tarif d\'un gaz convertible est celui du kWh', () {
      expect(_gas(10).costOf(1), closeTo(11.2 * 0.12, 1e-9));
      expect(_gas(10, kwh: 0).costOf(1), closeTo(0.12, 1e-9));
    });

    test('un volume sans coefficient reste hors du graphe', () {
      expect(_gas(10, kwh: 0).gasWhAlong(_hours(10)), isEmpty);
    });

    test('chaque heure en face de la bonne, même à une heure d\'écart', () {
      for (final last in [9, 10, 11]) {
        final hours = _hours(10);
        final wh = _gas(last).gasWhAlong(hours);
        expect(wh, hasLength(24));
        for (final (i, h) in hours.indexed) {
          // La plus récente ou la plus ancienne manque quand les relevés
          // sont décalés.
          final missing = (last == 9 && i == 23) || (last == 11 && i == 0);
          expect(wh[i], missing ? 0 : (h.hour * 1120), reason: '$last/$i');
        }
      }
    });

    test('des relevés trop éloignés ne sont pas empilés', () {
      expect(_gas(4).gasWhAlong(_hours(10)), isEmpty);
    });

    test('le coefficient survit à l\'enregistrement', () {
      final back = UtilityMeter.fromJson(
        jsonDecode(jsonEncode(_gas(10).toJson())) as Map<String, dynamic>,
      );
      expect(back.kwhPerUnit, 11.2);
    });
  });

  group('Lecture de la box', () {
    Future<(UtilityMeter?, List<String>)> read(String unit, String? general) {
      // Le client de test de Flutter répond 400 à tout : on veut le vrai.
      HttpOverrides.global = null;
      return () async {
        final asked = <String>[];
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server.listen((request) async {
          final path = request.uri.path;
          asked.add(path);
          final body = switch (path) {
            '/api/energy/config' =>
              '{"prices":{},"gaz":"00158d0001020304",'
                  '"gas":{"price":0.12,"coeff":0.01,"unit":"$unit"}}',
            '/api/config/general' => general,
            '/loadEnergyChart' => '[{"y":"14H","0":10},{"y":"15H","0":20}]',
            _ => null,
          };
          if (body == null) request.response.statusCode = 404;
          request.response.write(body ?? '');
          await request.response.close();
        });
        final base = 'http://127.0.0.1:${server.port}';
        final extras = await EnergyDetailService.fetch(
          BoxRoute(
            baseUrl: base,
            device: BoxDevice.tryParse('box|$base')!,
            source: LinkySource.values.first,
            timeout: const Duration(seconds: 5),
          ),
        );
        await server.close(force: true);
        return (extras.gas, asked);
      }();
    }

    test('le coefficient de la facture vient de la page de la box', () async {
      final (gas, _) = await read(
        'm3',
        '{"Gaz":"00158d0001020304","unitGaz":"m3","kwhGaz":11.2}',
      );
      expect(gas!.kwhPerUnit, 11.2);
      // 0,1 puis 0,2 m³.
      expect(gas.gasWhAlong(const [HourlySample(14, 1), HourlySample(15, 1)]), [
        1120,
        2240,
      ]);
    });

    test('une box sans ce coefficient garde son gaz en volume', () async {
      final (gas, _) = await read('m3', null);
      expect(gas!.kwhPerUnit, 0);
      expect(gas.dailyTotal, closeTo(0.3, 1e-9));
    });

    test('un gaz déjà en kWh n\'en a pas besoin', () async {
      final (gas, asked) = await read('kWh', null);
      expect(gas!.kwhPerUnit, 1);
      expect(asked, isNot(contains('/api/config/general')));
    });
  });

  Future<void> show(WidgetTester tester, UtilityMeter? gas) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 600,
              height: 300,
              child: TvHourlyChart(
                samples: _hours(10),
                gas: gas,
                budgetWh: 400,
              ),
            ),
          ),
        ),
      );

  testWidgets('la légende nomme le gaz et le donne en kWh', (tester) async {
    await show(tester, _gas(10));
    // 0,1 m³ × (0 + 1 + … + 23) × 11,2.
    expect(find.textContaining('Gaz 309,1 kWh'), findsOneWidget);
  });

  testWidgets('sans conversion, le graphe reste celui de l\'électricité', (
    tester,
  ) async {
    await show(tester, _gas(10, kwh: 0));
    expect(find.textContaining('Gaz'), findsNothing);
    await show(tester, null);
    expect(find.textContaining('Gaz'), findsNothing);
  });
}
