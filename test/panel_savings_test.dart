import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zigpower_connect/panel/panel_savings.dart';
import 'package:zigpower_connect/services/box_advice.dart';
import 'package:zigpower_connect/services/box_energy_api.dart';
import 'package:zigpower_connect/services/energy_advice.dart';
import 'package:zigpower_connect/services/energy_detail_service.dart';
import 'package:zigpower_connect/services/widget_data_service.dart';

/// Un abonnement triphasé de 18 kVA, vu par la box.
EnergyExtras _threePhase({List<PhasePeak> peaks = const []}) => EnergyExtras(
  power: PowerSummary(
    subscribedVA: 18000,
    threePhase: true,
    worstPhaseVa1m: 7600,
    phasePeaks: peaks,
  ),
).withAdvice(
  BoxAdvice.parse(
    '{"at":1,"alerts":[],"subscription":{"kva":18,"peakVA":12000,"days":40,'
    '"tight":true,"suggestedKva":null,"phasePeakVA":7600,"phaseLimitVA":6000,'
    '"days30Over80":2,"basis":"phase","limitVA":6000,"months":[],'
    '"text":"Ton abonnement de 18 kVA est juste."}}',
  ),
);

Future<void> _pump(
  WidgetTester tester,
  EnergyExtras extras, {
  int? subscribedA,
}) async {
  SharedPreferences.setMockInitialValues({});
  // Un téléphone étroit : rien ne doit déborder.
  tester.view.physicalSize = const Size(360, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: PanelSavingsView(
          snapshot: LinkySnapshot(
            deviceName: 'box',
            timestamp: DateTime.now(),
            source: LinkySource.local,
            subscribedCurrentA: subscribedA,
          ),
          box: 'box',
          extras: extras,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpMonth(WidgetTester tester, MonthOutlook month) =>
    tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PanelMonthCard(month: month, budget: 200)),
      ),
    );

void main() {
  testWidgets('budget : tenu, bientôt dépassé, déjà dépassé', (tester) async {
    await _pumpMonth(tester, const MonthOutlook(90, 180, euros: true));
    expect(find.textContaining('tu tiens ton budget'), findsOneWidget);

    await _pumpMonth(tester, const MonthOutlook(150, 256, euros: true));
    expect(
      find.textContaining('tu dépasseras ton budget de 56,00 €'),
      findsOneWidget,
    );

    await _pumpMonth(tester, const MonthOutlook(253, 256, euros: true));
    expect(
      find.text('Budget dépassé de 53,00 € · ≈ 256 € prévus'),
      findsOneWidget,
    );
  });

  testWidgets('couleurs Tempo inconnues : rien n\'est dit des jours rouges', (
    tester,
  ) async {
    const cost =
        '[{"option":"base","kva":9,"energy":110,"subscription":9},'
        '{"option":"tempo","kva":9,"energy":102,"subscription":9}]';
    await _pump(
      tester,
      const EnergyExtras().withAdvice(
        BoxAdvice.parse(
          '{"at":1,"alerts":[],"tariffs":{"current":"base","days":13,'
          '"offPeakShare":0.29,"offPeakSource":"hours","redDays":0,'
          '"whiteDays":0,"colorsKnown":0,"gridFrom":"2026-08-01",'
          '"period":$cost,"year":$cost,"cheapest":"tempo","text":"x"}}',
        ),
      ),
      subscribedA: 45,
    );
    expect(find.textContaining('ne connaît pas la couleur'), findsOneWidget);
    expect(find.textContaining('compte 22 jours rouges'), findsOneWidget);
    expect(find.textContaining('Aucun jour rouge'), findsNothing);
  });

  testWidgets('triphasé : une barre par phase, avec sa date', (tester) async {
    await _pump(
      tester,
      _threePhase(
        peaks: const [
          (phase: 1, va: 7600, when: '2026-11-24'),
          (phase: 2, va: 3100, when: '2026-11-20'),
          (phase: 3, va: 4500, when: '2026-01'),
        ],
      ),
    );
    expect(find.text('Phase 1 : 7,6 kVA · le 24/11/2026'), findsOneWidget);
    expect(find.text('Phase 2 : 3,1 kVA · le 20/11/2026'), findsOneWidget);
    expect(find.text('Phase 3 : 4,5 kVA · janv. 26'), findsOneWidget);
    expect(find.text('max 6,0 kVA'), findsNWidgets(3));
    expect(find.textContaining('Ta phase la plus chargée'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sans pic par phase, la phase la plus chargée seule', (
    tester,
  ) async {
    await _pump(tester, _threePhase());
    expect(find.text('Ta phase la plus chargée : 7,6 kVA'), findsOneWidget);
    expect(find.textContaining('Phase 1'), findsNothing);
  });
}
