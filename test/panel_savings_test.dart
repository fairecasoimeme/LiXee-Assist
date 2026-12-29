import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zigpower_connect/panel/panel_minicharts.dart';
import 'package:zigpower_connect/panel/panel_savings.dart';
import 'package:zigpower_connect/services/box_advice.dart';
import 'package:zigpower_connect/services/box_energy_api.dart';
import 'package:zigpower_connect/services/energy_advice.dart';
import 'package:zigpower_connect/services/energy_detail_service.dart';
import 'package:zigpower_connect/services/widget_data_service.dart';
import 'package:zigpower_connect/tv/tv_theme.dart';

/// Un abonnement triphasé de 18 kVA, vu par la box.
EnergyExtras _threePhase({
  List<PhasePeak> peaks = const [],
  String phases = '[]',
}) => EnergyExtras(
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
    '"phases":$phases,'
    '"text":"Votre abonnement de 18 kVA est juste."}}',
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

Future<void> _pumpMonth(
  WidgetTester tester,
  MonthOutlook month, {
  bool tooEarly = false,
  int budget = 200,
}) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: PanelMonthCard(month: month, budget: budget, tooEarly: tooEarly),
    ),
  ),
);

void main() {
  testWidgets('talon : chaque bout porte l\'heure de sa barre', (tester) async {
    // De 1 h à 23 h : la dernière barre est celle de 23 h, pas de « 24 h ».
    final hours = [
      for (var h = 1; h < 24; h++) '[$h, ${h == 9 ? 300 : 900}, 0]',
    ];
    await _pump(
      tester,
      const EnergyExtras().withAdvice(
        BoxAdvice.parse(
          '{"at":1,"alerts":[],"baseLoad":{"w":300,"hour":9,'
          '"hours":[${hours.join(',')}]}}',
        ),
      ),
    );
    final bars = tester.widget<PanelMiniBars>(find.byType(PanelMiniBars).first);
    expect(bars.values, hasLength(23));
    expect(bars.labels, ['1 h', '23 h']);
  });

  testWidgets('budget : tenu, bientôt dépassé, déjà dépassé', (tester) async {
    await _pumpMonth(tester, const MonthOutlook(90, 180, euros: true));
    expect(find.textContaining('vous tenez votre budget'), findsOneWidget);

    await _pumpMonth(tester, const MonthOutlook(150, 256, euros: true));
    expect(
      find.textContaining('vous dépasserez votre budget de 56,00 €'),
      findsOneWidget,
    );

    await _pumpMonth(tester, const MonthOutlook(253, 256, euros: true));
    expect(
      find.text('Budget dépassé de 53,00 € · ≈ 256 € prévus'),
      findsOneWidget,
    );
  });

  testWidgets('le premier jour du mois, aucune prévision', (tester) async {
    const first = MonthOutlook(2.19, 27.22, euros: true);
    await _pumpMonth(tester, first, tooEarly: true);
    expect(find.text('Trop tôt pour prévoir le mois'), findsOneWidget);
    expect(find.textContaining('vous tenez votre budget'), findsNothing);

    await _pumpMonth(tester, first, tooEarly: true, budget: 0);
    expect(find.text('Trop tôt pour prévoir le mois'), findsOneWidget);
    expect(find.textContaining('À ce rythme'), findsNothing);

    // Un budget déjà dépassé se dit quand même.
    await _pumpMonth(tester, first, tooEarly: true, budget: 2);
    expect(find.textContaining('Budget dépassé'), findsOneWidget);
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

  testWidgets('verdict sur un an contraire au tableau : dit et chiffré', (
    tester,
  ) async {
    // Le cas d'un client : Heures creuses moins chère sur 12 jours de
    // décembre, Tempo choisi par la box sur un an.
    Future<void> pumpTariffs(String cheapest, {String extra = ''}) => _pump(
      tester,
      const EnergyExtras().withAdvice(
        BoxAdvice.parse(
          '{"at":1,"alerts":[],"tariffs":{"current":"tempo","days":12,'
          '"offPeakShare":0.33,"offPeakSource":"index","redDays":2,'
          '"whiteDays":4,"colorsKnown":12,"gridFrom":"2026-08-01",'
          '"period":[{"option":"offPeak","kva":18,"energy":180,"subscription":11},'
          '{"option":"tempo","kva":18,"energy":207,"subscription":11}],'
          '"year":[{"option":"offPeak","kva":18,"energy":5600,"subscription":330},'
          '{"option":"tempo","kva":18,"energy":5300,"subscription":330}],'
          '"cheapest":"$cheapest",$extra"text":"Au tarif réglementé, votre option '
          'actuelle (Tempo) est la moins chère pour votre consommation."}}',
        ),
      ),
      subscribedA: 90,
    );

    await pumpTariffs('tempo');
    await tester.scrollUntilVisible(
      find.textContaining('Ce verdict porte sur un an'),
      200,
    );
    final line =
        tester
            .widget<Text>(find.textContaining('Ce verdict porte sur un an'))
            .data!;
    expect(
      line,
      contains(
        'Tempo ≈ ${tvNumber(5630)} €, Heures creuses ≈ ${tvNumber(5930)} €',
      ),
    );
    expect(line, contains('Sur ces 12 jours, Heures creuses coûte 27,00 €'));
    expect(line, contains('jours rouges'));
    expect(tester.takeException(), isNull);

    // Le même gagnant des deux côtés : rien à ajouter.
    await pumpTariffs('offPeak');
    expect(find.textContaining('Ce verdict porte sur un an'), findsNothing);

    // Box v3.5 : sa phrase le dit déjà, rien n'est répété.
    await pumpTariffs('tempo', extra: '"cheapestPeriod":"offPeak",');
    expect(find.textContaining('Ce verdict porte sur un an'), findsNothing);
  });

  testWidgets('triphasé : une barre par phase, avec sa date', (tester) async {
    await _pump(
      tester,
      _threePhase(
        peaks: const [
          (phase: 1, va: 7600, when: '2026-11-24', legacy: false),
          (phase: 2, va: 3100, when: '2026-11-20', legacy: false),
          (phase: 3, va: 4500, when: '2026-01', legacy: false),
        ],
      ),
    );
    expect(find.text('Phase 1 : 7,6 kVA · le 24/11/2026'), findsOneWidget);
    expect(find.text('Phase 2 : 3,1 kVA · le 20/11/2026'), findsOneWidget);
    expect(find.text('Phase 3 : 4,5 kVA · janv. 26'), findsOneWidget);
    expect(find.text('max 6 kVA'), findsNWidgets(3));
    expect(find.textContaining('Votre phase la plus chargée'), findsNothing);
    expect(find.textContaining('surestimé'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('les pics de la box v3.4 passent avant, l\'ancien est signalé', (
    tester,
  ) async {
    await _pump(
      tester,
      _threePhase(
        peaks: const [(phase: 1, va: 9999, when: '2026-11-24', legacy: false)],
        phases:
            '[{"phase":1,"va":7600,"at":"2026-11-24","legacy":true},'
            '{"phase":2,"va":3100,"at":null}]',
      ),
    );
    expect(find.text('Phase 1 : 7,6 kVA · le 24/11/2026 *'), findsOneWidget);
    expect(find.text('Phase 2 : 3,1 kVA'), findsOneWidget);
    expect(find.textContaining('avant la v3.4'), findsOneWidget);
    final meters = tester.widgetList<PanelPeakMeter>(
      find.byType(PanelPeakMeter),
    );
    // La phase 3, sans pic connu, reste affichée.
    expect(find.text('Phase 3 : pas encore de pic mesuré'), findsOneWidget);
    expect([for (final m in meters) m.uncertain], [true, false, false]);
    expect(tester.takeException(), isNull);
  });

  EnergyExtras linky(String fields, {List<PhasePeak> peaks = const []}) =>
      EnergyExtras(
        power: PowerSummary(
          subscribedVA: 18000,
          threePhase: true,
          phasePeaks: peaks,
        ),
      ).withAdvice(
        BoxAdvice.parse(
          '{"at":1,"alerts":[],"subscription":{"kva":9,"days":20,"tight":false,'
          '"suggestedKva":null,"basis":"total","limitVA":9000,"cutVA":11700,'
          '"text":"Votre abonnement est bien taillé.",$fields}}',
        ),
      );

  testWidgets('abonnement jugé au sens du Linky', (tester) async {
    await _pump(
      tester,
      linky(
        '"peakVA":8400,"instantVA":14200,'
        '"months":[["2026-10",8000],["2026-11",8400]]',
      ),
    );
    expect(find.text('Votre pic : 8,4 kVA'), findsOneWidget);
    expect(find.text('max 9, coupure 11,7 kVA'), findsOneWidget);
    expect(find.textContaining('Pic instantané : 14,2 kVA'), findsOneWidget);
    final meter = tester.widget<PanelPeakMeter>(find.byType(PanelPeakMeter));
    expect(meter.cut, closeTo(1.3, 1e-9));
    final bars = tester
        .widgetList<PanelMiniBars>(find.byType(PanelMiniBars))
        .singleWhere((b) => b.lineLabel == 'Abonnement');
    expect(bars.marks.map((m) => m.$2), ['80 %', 'Coupure']);
    expect(bars.marks.last.$1, closeTo(11700, 1e-6));
    expect(tester.takeException(), isNull);
  });

  testWidgets('transition : les mois de l\'ancien calcul sont en gris', (
    tester,
  ) async {
    await _pump(
      tester,
      linky(
        '"peakVA":8400,"oldPeakVA":12639,"pending":true,'
        '"months":[["2026-10",12639,1],["2026-11",11933,1],["2026-12",8400]]',
      ),
    );
    final bars = tester
        .widgetList<PanelMiniBars>(find.byType(PanelMiniBars))
        .singleWhere((b) => b.lineLabel == 'Abonnement');
    expect(bars.greyed, {0, 1});
    expect(find.textContaining('il surestime'), findsOneWidget);
    expect(find.text('Votre pic : 8,4 kVA'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('juste après la mise à jour, aucun pic inventé', (tester) async {
    await _pump(tester, linky('"peakVA":0,"months":[]'));
    expect(find.byType(PanelPeakMeter), findsNothing);
    expect(find.text('Votre abonnement est bien taillé.'), findsOneWidget);
  });

  testWidgets('triphasé : un bilan d\'avant le filtre n\'est pas repris', (
    tester,
  ) async {
    await _pump(
      tester,
      linky(
        '"peakVA":12000,"phasePeakVA":5100,"phaseLimitVA":6000,"months":[]',
        peaks: const [
          (phase: 1, va: 7600, when: '2026-11-24', legacy: false),
          (phase: 2, va: 7000, when: '2026-11-24', legacy: false),
        ],
      ),
    );
    expect(find.textContaining('7,6'), findsNothing);
    expect(find.text('Votre phase la plus chargée : 5,1 kVA'), findsOneWidget);
    expect(find.text('max 6, coupure 7,8 kVA par phase'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('abonnement non saisi : dit, et l\'écart expliqué', (
    tester,
  ) async {
    const cost =
        '[{"option":"base","kva":9,"energy":110.17,"subscription":8.54}]';
    await _pump(
      tester,
      EnergyExtras(
        daily: [for (var d = 1; d <= 14; d++) DailySample(d, 11, 9000, 8)],
      ).withAdvice(
        BoxAdvice.parse(
          '{"at":1,"alerts":[],"month":{"soFar":90,"projected":180,'
          '"unit":"EUR","daily":[],"subscriptionMissing":true},'
          '"tariffs":{"current":"base","days":13,"offPeakShare":0.3,'
          '"offPeakSource":"hours","redDays":0,"whiteDays":0,'
          '"period":$cost,"year":$cost,"cheapest":"base","text":"x"}}',
        ),
      ),
      subscribedA: 45,
    );
    expect(
      find.textContaining('Dans la box : Config, Énergie'),
      findsOneWidget,
    );
    expect(
      find.textContaining('énergie seule de votre option : 110 €'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Avec les prix et les taxes saisis'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  EnergyExtras tiered(String fields) => EnergyExtras(
    minuteAt: DateTime.now(),
    shedding: Shedding(
      const [],
      active: fields.contains('"active":true'),
      restoreMinutes: 5,
      plan: ApiShedding.parse('{$fields}')!.plan,
    ),
  );
  const tiers =
      '"trigger":"linky","linkyPercent":80,"cutVA":11700,"cutPercent":60,'
      '"tiers":[{"type":"evse","name":"Borne","action":"limiter à 6 A","applied":true,"w":7200},'
      '{"type":"router","name":"Ballon d\'eau chaude","action":"couper","applied":false,"w":null}],'
      '"log":[{"start":1796000000,"end":1796000600,"avoided":true}],'
      '"month":{"count":1,"avoided":1}';

  testWidgets('délestage par paliers, sans aucune prise', (tester) async {
    await _pump(tester, tiered('"active":false,$tiers'));
    await tester.scrollUntilVisible(
      find.textContaining('dépassement évité'),
      200,
    );
    expect(find.text('Protection anti-coupure : activée'), findsOneWidget);
    expect(find.textContaining('80 % du seuil'), findsOneWidget);
    expect(find.text('En ce moment : 60 % de la coupure'), findsOneWidget);
    expect(find.text('Borne · limiter à 6 A · 7 200 W'), findsNothing);
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Text &&
            (w.textSpan?.toPlainText() ?? '').startsWith(
              'Borne · limiter à 6 A',
            ),
      ),
      findsOneWidget,
    );
    expect(find.text('appliqué'), findsNothing);
    expect(find.textContaining('dont 1 avant que'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('délestage en cours : les paliers appliqués', (tester) async {
    await _pump(tester, tiered('"active":true,$tiers'));
    await tester.scrollUntilVisible(
      find.textContaining('dépassement évité'),
      200,
    );
    expect(find.text('appliqué'), findsOneWidget);
    expect(find.textContaining('rétablira tout'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('paliers possibles mais vides : où les régler', (tester) async {
    await _pump(tester, tiered('"active":false,"tiers":[]'));
    await tester.scrollUntilVisible(find.textContaining('puis Délestage'), 200);
    expect(find.text('Protection anti-coupure : désactivée'), findsOneWidget);
  });

  testWidgets('sans pic par phase, la phase la plus chargée seule', (
    tester,
  ) async {
    await _pump(tester, _threePhase());
    expect(find.text('Votre phase la plus chargée : 7,6 kVA'), findsOneWidget);
    expect(find.textContaining('Phase 1'), findsNothing);
  });
}
