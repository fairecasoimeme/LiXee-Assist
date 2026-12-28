import 'package:flutter/material.dart';

import '../services/box_energy_api.dart';
import '../services/energy_advice.dart';
import '../services/energy_detail_service.dart';
import '../services/tariff_compare.dart';
import '../services/widget_data_service.dart';
import '../tv/tv_theme.dart';
import 'panel_minicharts.dart';
import 'panel_solar.dart';

/// Carte du kiosque, au fond des autres vues.
Widget _card({required Widget child, EdgeInsetsGeometry? padding}) => Container(
  padding: padding ?? const EdgeInsets.fromLTRB(14, 12, 14, 12),
  decoration: BoxDecoration(
    color: TvColors.panel,
    borderRadius: BorderRadius.circular(14),
  ),
  child: child,
);

/// Titre de carte, avec son icône.
Widget _title(IconData icon, String text, {Color color = TvColors.focus}) =>
    Row(
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
        ),
      ],
    );

Widget _body(String text) => Padding(
  padding: const EdgeInsets.only(top: 6),
  child: Text(text, style: const TextStyle(fontSize: 13.5, height: 1.3)),
);

/// Le mois en cours : ce qui est consommé, ce que ça donnera au rythme
/// actuel, et l'objectif s'il y en a un. En euros si la box connaît ses
/// prix, sinon en kWh.
class PanelMonthCard extends StatelessWidget {
  final MonthOutlook month;

  /// Budget du mois réglé sur la box, en euros ; 0 sans budget.
  final int budget;

  /// Version courte, pour une tuile : sans l'aide pour fixer le budget.
  final bool compact;

  /// Les jours du mois écoulés, aujourd'hui compris : en barres dans la
  /// version complète.
  final List<DailySample> days;

  /// Les premières 24 heures du mois : rien n'est extrapolé d'une journée
  /// incomplète, la projection ne veut encore rien dire.
  final bool tooEarly;

  const PanelMonthCard({
    super.key,
    required this.month,
    this.budget = 0,
    this.compact = false,
    this.days = const [],
    this.tooEarly = false,
  });

  /// La carte, ou `null` si l'historique ne couvre pas encore le mois.
  /// Le budget est celui de la box (Config → Notifications), qui sert déjà
  /// à son alerte de dépassement ; il ne vaut qu'en euros.
  static Widget? of(
    EnergyExtras? extras, {
    bool compact = false,
    bool withDays = false,
  }) {
    final month = EnergyAdvice.month(extras, DateTime.now());
    if (month == null) return null;
    final now = DateTime.now();
    // Avec une box qui calcule (v3.3), son budget et ses jours.
    final fromBox = extras?.advice != null;
    final budget =
        fromBox ? month.budget?.round() : extras?.thresholds.monthBudgetEur;
    return PanelMonthCard(
      month: month,
      budget: month.euros && budget != null ? budget : 0,
      compact: compact,
      tooEarly: now.day == 1,
      days: [
        if (withDays && fromBox)
          for (final (i, value) in month.daily.indexed)
            DailySample(
              i + 1,
              now.month,
              month.euros ? 0 : (value * 1000).round(),
              month.euros ? value : 0,
            )
        else if (withDays)
          for (final d in extras?.daily ?? const <DailySample>[])
            if (d.month == now.month && d.day <= now.day) d,
      ],
    );
  }

  String _amount(double value) =>
      month.euros
          ? '${tvNumber(value, decimals: value < 100 ? 2 : 0)} €'
          : '${tvNumber(value, decimals: value < 100 ? 1 : 0)} kWh';

  double _value(DailySample d) => month.euros ? d.costEur : d.wh / 1000;

  /// Chaque jour du mois, aujourd'hui en cours à droite, et ce que le
  /// budget permet par jour.
  List<Widget> _days() {
    final now = DateTime.now();
    final length = DateTime(now.year, now.month + 1, 0).day;
    final past = days.sublist(0, days.length - 1);
    final average =
        past.fold<double>(0, (sum, d) => sum + _value(d)) / past.length;
    final yesterday = _value(past.last);
    return [
      const SizedBox(height: 10),
      PanelMiniBars(
        values: [for (final d in days) _value(d)],
        highlight: days.length - 1,
        line: budget > 0 ? budget / length : null,
        lineLabel: budget > 0 ? 'Budget par jour' : null,
        labels: ['${days.first.day}/${days.first.month}', "aujourd'hui"],
      ),
      const SizedBox(height: 6),
      Text(
        'Votre journée moyenne ce mois-ci : ${_amount(average)} · '
        'hier : ${_amount(yesterday)}',
        style: const TextStyle(fontSize: 12.5, color: TvColors.muted),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final goal = budget;
    // Un budget déjà dépassé, lui, se sait dès le premier jour.
    final early = tooEarly && !(goal > 0 && month.soFar > goal);
    final over = goal > 0 && month.projected > goal;
    final color =
        goal == 0 || early ? TvColors.focus : (over ? TvColors.warn : TvColors.ok);
    final String note;
    if (early) {
      note = 'Trop tôt pour prévoir le mois';
    } else if (goal == 0) {
      note =
          compact
              ? 'Prévu ≈ ${_amount(month.projected)}'
              : 'À ce rythme : ≈ ${_amount(month.projected)} sur le mois';
      // Sans budget, on dit où le fixer : c'est la box qui le porte.
    } else if (month.soFar > goal) {
      note =
          'Budget dépassé de ${_amount(month.soFar - goal)} · '
          '≈ ${_amount(month.projected)} prévus';
    } else if (over) {
      note =
          'À ce rythme, vous dépasserez votre budget de '
          '${_amount(month.projected - goal)}';
    } else {
      note = 'À ce rythme, vous tenez votre budget de ${_amount(goal.toDouble())}';
    }
    return _card(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              const Text(
                'Ce mois-ci',
                style: TextStyle(fontSize: 13, color: TvColors.muted),
              ),
              const SizedBox(width: 10),
              Text(
                _amount(month.soFar),
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const Spacer(),
              if (goal > 0)
                Text(
                  'Budget ${_amount(goal.toDouble())}',
                  style: const TextStyle(fontSize: 13, color: TvColors.muted),
                ),
            ],
          ),
          if (goal > 0) ...[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: (month.soFar / goal).clamp(0.0, 1.0),
                minHeight: 8,
                backgroundColor: TvColors.panelHigh,
                color: color,
              ),
            ),
          ],
          const SizedBox(height: 4),
          Text(
            note,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              color: goal == 0 || early ? TvColors.muted : color,
            ),
          ),
          if (!compact && days.length >= 2) ..._days(),
          if (!compact && month.subscriptionMissing)
            const Text(
              'L\'abonnement n\'est pas saisi : les coûts sont sous-estimés. '
              'Dans la box : Config, Énergie.',
              style: TextStyle(fontSize: 12, color: TvColors.warn),
            ),
          // Le budget se règle sur la box, où il sert aussi à son alerte
          // de dépassement : on dit où le trouver.
          if (goal == 0 && month.euros && !compact)
            const Text(
              'Fixez votre budget du mois dans la box : Config, Notifications, '
              'rubrique Consommation.',
              style: TextStyle(fontSize: 12, color: TvColors.muted),
            ),
        ],
      ),
    );
  }
}

/// Bouton « Rallumer » du délestage : la box exécute la demande au tour
/// suivant, d'où l'attente affichée.
class _RestoreButton extends StatefulWidget {
  final Future<void> Function() onRestore;

  const _RestoreButton({required this.onRestore});

  @override
  State<_RestoreButton> createState() => _RestoreButtonState();
}

class _RestoreButtonState extends State<_RestoreButton> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: TvColors.panelHigh,
          foregroundColor: TvColors.text,
          minimumSize: const Size.fromHeight(46),
        ),
        icon:
            _busy
                ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
                : const Icon(Icons.power_settings_new),
        label: Text(_busy ? 'Rallumage…' : 'Rallumer maintenant'),
        onPressed:
            _busy
                ? null
                : () async {
                  setState(() => _busy = true);
                  await widget.onRestore();
                  if (mounted) setState(() => _busy = false);
                },
      ),
    );
  }
}

/// Vue « Économies » : ce qui se décide une fois et rapporte longtemps.
/// Le mois et son objectif, ce qui tourne en permanence, l'abonnement, et
/// la protection anti-coupure.
class PanelSavingsView extends StatelessWidget {
  final LinkySnapshot snapshot;
  final EnergyExtras? extras;
  final String box;

  /// Nom des appareils de la box, par adresse IEEE.
  final Map<String, String> deviceNames;

  /// Rallume les appareils coupés par le délestage ; `null` si la box ne
  /// le permet pas.
  final Future<void> Function()? onRestoreShedding;

  /// Sur une TV, les cartes se rangent sur deux colonnes : on ne fait pas
  /// défiler une liste à la télécommande.
  final bool twoColumns;

  const PanelSavingsView({
    super.key,
    required this.snapshot,
    required this.box,
    this.extras,
    this.deviceNames = const {},
    this.onRestoreShedding,
    this.twoColumns = false,
  });

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, int>>(
      future: PowerPeaks.load(box),
      builder: (context, peaks) {
        final cards = <Widget>[
          _source(),
          if (PanelMonthCard.of(extras, withDays: true) case final month?)
            month,
          if (PanelSolarCard.of(extras?.router) case final solar?) solar,
          if (_floor() case final floor?) floor,
          if (_subscription(peaks.data ?? const {}) case final card?) card,
          _TariffCard(snapshot: snapshot, extras: extras),
          _shedding(),
        ];
        final landscape =
            MediaQuery.sizeOf(context).width >
            MediaQuery.sizeOf(context).height * 1.25;
        if (twoColumns || landscape) {
          Widget column(Iterable<Widget> items) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, card) in items.indexed) ...[
                if (i > 0) const SizedBox(height: 12),
                card,
              ],
            ],
          );
          final half = (cards.length + 1) ~/ 2;
          return SingleChildScrollView(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: column(cards.take(half))),
                const SizedBox(width: 16),
                Expanded(child: column(cards.skip(half))),
              ],
            ),
          );
        }
        return ListView.separated(
          padding: EdgeInsets.zero,
          itemCount: cards.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (_, i) => cards[i],
        );
      },
    );
  }

  /// D'où viennent les chiffres : ceux de la maison, pas des moyennes.
  Widget _source() => _card(
    padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
    child: Row(
      children: [
        const Icon(Icons.home_outlined, color: TvColors.focus, size: 26),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'Ces conseils sont calculés sur votre consommation réelle, relevée '
            'par votre box « $box » (${tvAge(snapshot.timestamp)}) : ce sont les '
            'chiffres de votre maison, pas des moyennes.',
            style: const TextStyle(fontSize: 13, height: 1.3),
          ),
        ),
      ],
    ),
  );

  /// Ce qui tourne en permanence, et comment le faire baisser.
  Widget? _floor() {
    final load = EnergyAdvice.baseLoad(snapshot, extras);
    if (load == null) return null;
    final yearly =
        load.yearlyEur != null
            ? '≈ ${tvNumber(load.yearlyEur!)} € par an'
            : '≈ ${tvNumber(load.yearlyKWh)} kWh par an';
    // Les heures complètes des dernières 24 h, la plus calme en avant :
    // celles de la box quand elle a fait le calcul.
    final hours =
        load.hours.isNotEmpty
            ? [for (final h in load.hours) (hour: h.hour, wh: h.wh)]
            : [
              for (final h
                  in snapshot.hourly.length > 1
                      ? snapshot.hourly.sublist(0, snapshot.hourly.length - 1)
                      : snapshot.hourly)
                (hour: h.hour, wh: h.wh),
            ];
    final calmest = hours.indexWhere(
      (h) => h.hour == load.hour && h.wh == load.watts,
    );
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _title(Icons.power_outlined, 'Ce qui ne s\'arrête jamais chez vous'),
          const SizedBox(height: 6),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '${tvNumber(load.watts)} W',
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                TextSpan(
                  text: '  en continu, $yearly',
                  style: const TextStyle(fontSize: 14, color: TvColors.muted),
                ),
              ],
            ),
          ),
          if (hours.length >= 12 && calmest >= 0) ...[
            const SizedBox(height: 10),
            PanelMiniBars(
              values: [for (final h in hours) h.wh.toDouble()],
              highlight: calmest,
              highlightColor: TvColors.ok,
              color: TvColors.muted,
              // L'heure de début de chaque barre, aux deux bouts.
              labels: ['${hours.first.hour} h', '${hours.last.hour} h'],
            ),
            const SizedBox(height: 6),
            Text(
              load.text ??
                  'Votre heure la plus calme des dernières 24 h : de '
                      '${load.hour} h à ${(load.hour! + 1) % 24} h, '
                      '${tvNumber(load.watts)} W en moyenne.',
              style: const TextStyle(fontSize: 12.5, color: TvColors.muted),
            ),
          ],
          _body(
            'Même quand tout semble éteint, votre maison consomme : frigo, '
            'congélateur, box internet, appareils en veille. Pour faire '
            'baisser ce plancher : une multiprise à interrupteur pour la '
            'télé et l\'ordinateur, débrancher les chargeurs, vérifier le '
            'vieux congélateur.',
          ),
        ],
      ),
    );
  }

  /// L'abonnement comparé aux pics réellement atteints.
  Widget? _subscription(Map<String, int> peaks) {
    final check = EnergyAdvice.subscription(
      snapshot,
      peaks,
      summary: extras?.power,
      box: extras?.advice,
    );
    if (check == null) return null;
    // En triphasé, le pic qui compte est celui de la phase la plus chargée.
    final phase = check.phasePeakVA;
    final peak =
        phase != null
            ? '${tvNumber(phase / 1000, decimals: 1)} kVA sur la phase la '
                'plus chargée, pour ${tvNumber(check.phaseLimitVA! / 1000, decimals: 1)} '
                'possibles'
            : '${tvNumber(check.peakVA / 1000, decimals: 1)} kVA';
    final often = switch (check.days30Over80) {
      final days? when days > 0 =>
        ' Ce mois-ci, $days ${days > 1 ? 'jours' : 'jour'} au-dessus de 80 %.',
      _ => '',
    };
    final limitVA =
        phase != null ? check.phaseLimitVA! : check.subscribedKVA * 1000;
    final peakVA = phase ?? check.peakVA;
    // Jugé au sens du Linky : il coupe à 1,3 fois l'abonnement, tenu
    // plusieurs minutes (sur chaque phase en triphasé).
    final cutVA = switch (check.cutVA) {
      final cut? => phase != null ? (limitVA * 1.3).round() : cut,
      null => null,
    };
    final cutRatio = cutVA != null && limitVA > 0 ? cutVA / limitVA : null;
    String limits(String unit) =>
        '${tvNumber(limitVA / 1000, decimals: limitVA % 1000 == 0 ? 0 : 1)}'
        '${cutVA == null ? '' : ', coupure ${tvNumber(cutVA / 1000, decimals: 1)}'}'
        ' kVA$unit';
    final meter = PanelPeakMeter(
      ratio: limitVA > 0 ? peakVA / limitVA : 0,
      cut: cutRatio,
      leftLabel:
          '${phase != null ? 'Votre phase la plus chargée' : 'Votre pic'} : '
          '${tvNumber(peakVA / 1000, decimals: 1)} kVA',
      rightLabel: 'max ${limits(phase != null ? ' par phase' : '')}',
    );
    // Triphasé : une barre par phase, quand la box donne le pic de chacune,
    // dans ses conseils (v3.4) ou dans son bilan de puissance.
    final phases =
        phase == null
            ? const <PhasePeak>[]
            : check.phasePeaks.isNotEmpty
            ? check.phasePeaks
            // Un bilan d'avant le filtre du Linky ne s'y compare pas.
            : check.cutVA == null || (extras?.power?.linky ?? false)
            ? (extras?.power?.phasePeaks ?? const <PhasePeak>[])
            : const <PhasePeak>[];
    final legacy = phases.any((p) => p.legacy);
    final meters =
        phases.isEmpty
            // Juste après la mise à jour de la box, aucun pic n'est connu.
            ? <Widget>[if (peakVA > 0) meter]
            : [
              for (final (i, p) in phases.indexed) ...[
                if (i > 0) const SizedBox(height: 8),
                PanelPeakMeter(
                  ratio: limitVA > 0 ? p.va / limitVA : 0,
                  cut: cutRatio,
                  uncertain: p.legacy,
                  leftLabel:
                      'Phase ${p.phase} : '
                      '${tvNumber(p.va / 1000, decimals: 1)} kVA'
                      '${_peakWhen(p.when)}${p.legacy ? ' *' : ''}',
                  rightLabel: 'max ${limits('')}',
                ),
              ],
              // Une phase dont la box ne connaît encore aucun pic n'est pas
              // cachée : trois phases, trois lignes.
              for (final n in [1, 2, 3])
                if (!phases.any((p) => p.phase == n)) ...[
                  const SizedBox(height: 8),
                  PanelPeakMeter(
                    ratio: 0,
                    cut: cutRatio,
                    leftLabel: 'Phase $n : pas encore de pic mesuré',
                    rightLabel: 'max ${limits('')}',
                  ),
                ],
              if (legacy) ...[
                const SizedBox(height: 6),
                const Text(
                  '* Mesuré avant la v3.4 de votre box : peut être surestimé.',
                  style: TextStyle(fontSize: 12, color: TvColors.muted),
                ),
              ],
            ];
    // Les pics jour par jour que le kiosque a relevés (monophasé : en
    // triphasé, ils portent sur le total, pas sur une phase).
    final days = (peaks.keys.toList()..sort());
    final recent = days.length > 30 ? days.sublist(days.length - 30) : days;
    // La box (v3.3) donne le plus fort appel de chaque mois connu, comparé
    // à la limite qui compte : en triphasé, celle de la phase.
    final months = check.months;
    final monthly =
        months.length >= 2 && check.limitVA != null
            ? PanelMiniBars(
              values: [for (final m in months) m.va.toDouble()],
              highlight: months.length - 1,
              line: check.limitVA!.toDouble(),
              lineLabel: cutVA == null ? 'Votre abonnement' : 'Abonnement',
              lineColor: cutVA == null ? TvColors.bad : TvColors.warn,
              height: cutVA == null ? 64 : 112,
              greyed: {
                for (final (i, m) in months.indexed)
                  if (m.old) i,
              },
              marks: [
                if (cutRatio != null) ...[
                  (check.limitVA! * 0.8, '80 %', TvColors.muted),
                  (check.limitVA! * cutRatio, 'Coupure', TvColors.bad),
                ],
              ],
              labels: [
                _monthLabel(months.first.month),
                _monthLabel(months.last.month),
              ],
            )
            : null;
    final daily =
        // Les pics relevés par le kiosque sont instantanés : ils ne disent
        // rien de l'abonnement au sens du Linky.
        monthly == null &&
                phase == null &&
                check.cutVA == null &&
                recent.length >= 5
            ? PanelMiniBars(
              values: [for (final d in recent) peaks[d]!.toDouble()],
              highlight: recent.length - 1,
              line: check.subscribedKVA * 1000.0,
              lineLabel: 'Votre abonnement',
              lineColor: TvColors.bad,
              labels: [
                '${recent.first.substring(8)}/${recent.first.substring(5, 7)}',
                "aujourd'hui",
              ],
            )
            : null;
    // La box le dit (v3.4) ; sinon, d'après son bilan de puissance.
    final power = extras?.power;
    final often90 =
        check.tightOften ?? (power == null || EnergyAdvice.tightOften(power));
    // Un pic de l'ancien calcul n'est pas un dépassement certain.
    final unsure = phases.any((p) => p.legacy && p.va == phase);
    final measuredPeak = unsure ? '$peak, peut-être surestimé' : peak;
    String text;
    final Color color;
    if (check.pending) {
      color = TvColors.focus;
      text =
          'Votre box mesure maintenant vos appels comme le Linky : encore quelques '
          'jours avant de juger votre abonnement.';
    } else if (check.tight) {
      color = TvColors.warn;
      text =
          'Votre abonnement est juste : votre consommation '
          '${often90 ? 'frôle souvent' : 'a parfois atteint'} le '
          'maximum ($measuredPeak ${check.cutVA == null ? 'sur une minute' : 'tenus plusieurs minutes'}).$often Évitez d\'allumer en même '
          'temps les gros appareils (four, plaques, radiateurs), ou activez la '
          'protection anti-coupure.';
    } else if (check.suggestedKVA case final suggested?) {
      color = TvColors.ok;
      text =
          'En ${check.days} jours, votre consommation n\'a jamais dépassé '
          '$peak. Un abonnement de $suggested kVA suffirait et coûterait '
          'moins cher : renseignez-vous auprès de votre fournisseur.';
    } else if (!check.measured) {
      color = TvColors.focus;
      text =
          'Votre compteur ne donne pas sa puissance maximale : le plus fort '
          "appel relevé quand l'écran tourne est de $peak. Ce n'est "
          'pas assez sûr pour vous conseiller un abonnement plus petit.';
    } else if (check.days < SubscriptionCheck.minDays) {
      color = TvColors.focus;
      text =
          'Votre plus fort pic : $peak en ${check.days} '
          '${check.days > 1 ? 'jours' : 'jour'}. Le bilan sera prêt dans '
          '${SubscriptionCheck.minDays - check.days} jours : il dira si votre '
          'abonnement est bien taillé.';
    } else {
      color = TvColors.focus;
      text =
          'Votre plus fort pic : $peak en ${check.days} jours. Votre '
          'abonnement est bien taillé pour votre maison.';
    }
    // La phrase de la box, quand c'est elle qui a jugé.
    text = check.text ?? text;
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _title(
            Icons.electric_meter_outlined,
            'Votre abonnement : ${check.subscribedKVA} kVA',
            color: color,
          ),
          const SizedBox(height: 10),
          ...meters,
          if (monthly != null) ...[
            const SizedBox(height: 10),
            Text(
              phase != null
                  ? 'Le plus fort appel de votre phase la plus chargée, mois par mois'
                  : 'Votre plus fort appel, mois par mois',
              style: const TextStyle(fontSize: 12.5, color: TvColors.muted),
            ),
            const SizedBox(height: 4),
            monthly,
            if (months.any((m) => m.old))
              Text(
                'En gris, l\'ancien calcul de votre box : il surestime.',
                style: const TextStyle(fontSize: 12, color: TvColors.muted),
              ),
          ],
          if (daily != null) ...[
            const SizedBox(height: 10),
            const Text(
              'Votre pic de puissance, jour par jour',
              style: TextStyle(fontSize: 12.5, color: TvColors.muted),
            ),
            const SizedBox(height: 4),
            daily,
          ],
          _body(text),
          // Une information seulement : un pic bref ne fait pas couper.
          if (check.instantVA case final instant?
              when check.cutVA != null && instant > check.peakVA)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Pic instantané : ${tvNumber(instant / 1000, decimals: 1)} kVA, '
                'pour information. Votre Linky ne coupe pas sur un pic bref.',
                style: const TextStyle(fontSize: 12.5, color: TvColors.muted),
              ),
            ),
        ],
      ),
    );
  }

  /// La protection anti-coupure : le délestage, expliqué sans jargon.
  Widget _shedding() {
    final shedding = extras?.shedding;
    final devices = shedding?.devices ?? const <String>[];
    String name(String ieee) =>
        shedding?.names[ieee] ?? deviceNames[ieee] ?? ieee;
    final names = [for (final ieee in devices) name(ieee)];
    final active = shedding?.enabled ?? false;
    final plan = shedding?.plan;
    final tiers = plan?.tiers ?? const <SheddingTier>[];
    final cutting = shedding?.active == true;
    final cut = [
      for (final ieee in shedding?.cut ?? const <String>{}) name(ieee),
    ];
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _title(
            Icons.shield_outlined,
            active
                ? 'Protection anti-coupure : activée'
                : 'Protection anti-coupure : désactivée',
            color: active ? TvColors.ok : TvColors.muted,
          ),
          _body(
            'Quand vous allumez trop d\'appareils à la fois, le disjoncteur '
            'saute. La box peut l\'éviter : juste avant, elle ${tiers.isEmpty ? 'éteint' : 'éteint ou réduit'} '
            'd\'elle-même un gros appareil qui peut attendre, comme un '
            'radiateur ou le chauffe-eau.',
          ),
          if (plan != null && active) ..._sheddingGauge(plan),
          if (cutting && tiers.isNotEmpty) ...[
            _body(
              'En ce moment, la box réduit la consommation pour que le '
              'disjoncteur ne saute pas.'
              '${(shedding?.restoreMinutes ?? 0) > 0 ? ' Elle rétablira tout d\'elle-même quand la consommation aura baissé.' : ''}',
            ),
            for (final (i, t) in tiers.indexed) _tier(i, t, cutting: true),
            if (onRestoreShedding != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: _RestoreButton(onRestore: onRestoreShedding!),
              ),
          ] else if (tiers.isNotEmpty) ...[
            _body(
              tiers.length > 1
                  ? 'Ce qu\'elle réduit, dans l\'ordre, jusqu\'à ce que cela suffise :'
                  : 'Ce qu\'elle réduit :',
            ),
            for (final (i, t) in tiers.indexed) _tier(i, t),
            if (shedding?.lastAt case final at? when plan!.log.isEmpty)
              _body('Dernière fois : $at.'),
          ] else if (cutting) ...[
            _body(
              'En ce moment, la box a coupé '
              '${cut.isEmpty ? 'des appareils' : cut.join(', ')} pour que le '
              'disjoncteur ne saute pas.'
              '${(shedding?.restoreMinutes ?? 0) > 0 ? ' Elle les rallumera d\'elle-même quand la consommation aura baissé.' : ''}',
            ),
            if (onRestoreShedding != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: _RestoreButton(onRestore: onRestoreShedding!),
              ),
          ] else if (active) ...[
            _body('Appareils concernés : ${names.join(', ')}.'),
            if (shedding?.lastAt case final at?)
              _body(
                shedding?.active == null
                    ? 'Dernière fois : $at. Les appareils coupés restent '
                        'éteints : pensez à les rallumer.'
                    : 'Dernière fois : $at.',
              ),
          ] else
            _body(
              plan != null
                  ? 'Pour l\'activer, choisissez ces appareils dans la box : '
                      'menu Config, puis Délestage.'
                  : 'Pour l\'activer, choisissez ces appareils dans la box : menu '
                      'Config, puis Linky, rubrique Délestage.',
            ),
          if (plan != null) ..._sheddingLog(plan),
        ],
      ),
    );
  }

  /// Ce qui déclenche le délestage et, avec le filtre du Linky, où il en est.
  List<Widget> _sheddingGauge(SheddingPlan plan) {
    final at = extras?.minuteAt;
    final fresh =
        at != null &&
        DateTime.now().difference(at) < const Duration(minutes: 3);
    final limit = plan.linkyPercent ?? 0;
    final when = switch (plan.trigger) {
      'linky' when limit > 0 =>
        'Elle agit à $limit % du seuil où le compteur coupe'
            '${plan.cutVA == null ? '' : ' (${tvNumber(plan.cutVA! / 1000, decimals: 1)} kVA tenus plusieurs minutes)'}.',
      'minute' when (plan.anticipationPercent ?? 0) > 0 =>
        'Elle agit quand la charge de la dernière minute atteint '
            '${plan.anticipationPercent} % de votre abonnement.',
      'meter' => 'Elle agit quand le compteur signale un dépassement.',
      _ => null,
    };
    return [
      if (when != null) _body(when),
      if (fresh && plan.trigger == 'linky' && limit > 0 && limit < 100)
        if (plan.cutPercent case final percent?)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: PanelPeakMeter(
              // Le repère est le délestage, le bout de la jauge la coupure.
              ratio: percent / limit,
              cut: 100 / limit,
              leftLabel: 'En ce moment : $percent % de la coupure',
              rightLabel: 'délestage à $limit %',
            ),
          ),
    ];
  }

  /// Un palier : ce que c'est, ce que la box en fait, s'il est appliqué.
  Widget _tier(int index, SheddingTier tier, {bool cutting = false}) {
    final on = cutting && tier.applied;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 24,
            child: Text(
              '${index + 1}.',
              style: const TextStyle(fontSize: 13, color: TvColors.muted),
            ),
          ),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: tier.name,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (tier.action case final action?)
                    TextSpan(
                      text: ' · $action',
                      style: const TextStyle(color: TvColors.muted),
                    ),
                  if (tier.watts case final w? when w > 0)
                    TextSpan(
                      text: ' · ${tvNumber(w)} W',
                      style: const TextStyle(color: TvColors.muted),
                    ),
                ],
              ),
              style: const TextStyle(fontSize: 13),
            ),
          ),
          if (on) ...[
            const SizedBox(width: 8),
            const Text(
              'appliqué',
              style: TextStyle(
                fontSize: 12,
                color: TvColors.warn,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Le bilan du mois et les trois derniers délestages.
  List<Widget> _sheddingLog(SheddingPlan plan) {
    String two(int v) => v.toString().padLeft(2, '0');
    String date(DateTime d) =>
        '${two(d.day)}/${two(d.month)} à ${two(d.hour)}:${two(d.minute)}';
    String lasted(SheddingEvent e) {
      final end = e.end;
      if (end == null) return 'en cours';
      final minutes = end.difference(e.start).inMinutes;
      if (minutes < 1) return 'moins d\'une minute';
      return minutes < 60
          ? '$minutes min'
          : '${minutes ~/ 60} h ${two(minutes % 60)}';
    }

    final count = plan.monthCount ?? 0;
    final avoided = plan.monthAvoided ?? 0;
    return [
      if (count > 0)
        _body(
          'Ce mois-ci : $count délestage${count > 1 ? 's' : ''}'
          '${avoided > 0 ? ', dont $avoided avant que le compteur ne signale un dépassement' : ''}.',
        ),
      for (final e in plan.log.take(3))
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            '${date(e.start)} · ${lasted(e)}'
            '${e.avoided ? ' · dépassement évité' : ''}',
            style: const TextStyle(fontSize: 12, color: TvColors.muted),
          ),
        ),
    ];
  }
}

/// Le tarif réglementé dans ses trois options, appliqué à la consommation
/// réelle de la maison : ce que chacune aurait coûté, et sur un an.
class _TariffCard extends StatelessWidget {
  final LinkySnapshot snapshot;
  final EnergyExtras? extras;

  const _TariffCard({required this.snapshot, this.extras});

  static String _eur(double value) =>
      '${tvNumber(value, decimals: value.abs() < 100 ? 2 : 0)} €';

  /// « 1er août 2026 », « 15 février 2027 ».
  static String _date(DateTime day) {
    const months = [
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
    return '${day.day == 1 ? '1er' : day.day} ${months[day.month - 1]} ${day.year}';
  }

  @override
  Widget build(BuildContext context) {
    // Une box récente (v3.3) compare elle-même, avec sa grille et les
    // couleurs Tempo qu'elle a relevées : ni calcul ni calendrier ici.
    if (extras?.advice case final box?) {
      final tariffs = box.tariffs;
      if (tariffs == null) return const SizedBox.shrink();
      if (tariffs.comparison case final comparison?) {
        return _comparison(comparison);
      }
      return _card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _title(Icons.compare_arrows, 'Et avec un autre tarif ?'),
            _body(
              tariffs.text ??
                  'Il faut au moins une semaine de relevés, et la puissance '
                      'de votre abonnement, pour comparer les tarifs.',
            ),
          ],
        ),
      );
    }
    return FutureBuilder<Map<DateTime, TempoColor>>(
      future: TempoCalendar.load(),
      builder: (context, colors) {
        final today = DateTime.now();
        final season = TempoCalendar.seasonCounts(
          colors.data ?? const {},
          TempoCalendar.seasonOf(DateTime(today.year - 1, today.month, 15)),
        );
        final result = TariffCompare.compare(
          snapshot: snapshot,
          daily: extras?.daily ?? const [],
          colors: colors.data ?? const {},
          season: season,
        );
        if (result == null) {
          return _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _title(Icons.compare_arrows, 'Et avec un autre tarif ?'),
                _body(
                  colors.connectionState == ConnectionState.waiting
                      ? 'Calcul en cours…'
                      : 'Il faut au moins une semaine de relevés, et la '
                          'puissance de votre abonnement, pour comparer les '
                          'tarifs.',
                ),
              ],
            ),
          );
        }
        return _comparison(result);
      },
    );
  }

  Widget _comparison(TariffComparison r) {
    final current = r.current;
    final mine = current == null ? null : r.costOf(current);
    final best = r.cheapest;
    final yearMine = current == null ? null : r.costOf(current, yearly: true);
    final yearBest = r.costOf(best.option, yearly: true);
    final paid = paidOver(extras?.daily ?? const [], r.days);
    final missing = extras?.advice?.month?.subscriptionMissing ?? false;
    // La box choisit sur un an, le tableau montre les jours relevés : en
    // hiver, une autre option peut y être la moins chère. Sans le dire, sa
    // phrase contredisait le tableau.
    final periodBest = r.period.reduce(
      (a, b) => b.totalEur < a.totalEur ? b : a,
    );
    // Depuis la v3.5, la phrase de la box le dit elle-même.
    final split =
        r.text != null &&
        r.cheapestPeriod == null &&
        periodBest.option != best.option &&
        best.totalEur - periodBest.totalEur >= 0.5;
    final yearSplit = r.costOf(periodBest.option, yearly: true);

    String verdict;
    Color color;
    if (r.text case final text?) {
      // Le verdict de la box, sur son estimation annuelle.
      verdict = text;
      color =
          current == null ||
                  split ||
                  (r.cheapestPeriod != null && r.cheapestPeriod != best.option)
              ? TvColors.focus
              : (r.savingYear != null ? TvColors.warn : TvColors.ok);
    } else if (mine == null) {
      color = TvColors.focus;
      verdict =
          'Sur un an, l\'option la moins chère pour vous serait '
          '${best.option.label}, ≈ ${_eur(yearBest!.totalEur)}.';
    } else if (best.option == current || mine.totalEur - best.totalEur < 0.5) {
      color = TvColors.ok;
      verdict =
          'Votre option, ${current!.label}, est déjà la moins chère pour votre '
          'consommation.';
    } else {
      color = TvColors.warn;
      final saving = yearMine!.totalEur - yearBest!.totalEur;
      verdict =
          saving > 0
              ? r.offPeakSource == OffPeakSource.daily
                  ? 'Avec ${best.option.label}, vous paieriez ≈ ${_eur(saving)} '
                      'de moins par an.'
                  // En Base, les heures sont supposées : une piste, pas
                  // une certitude.
                  : 'Avec ${best.option.label}, vous pourriez payer de l\'ordre '
                      'de ${_eur(saving)} de moins par an : une estimation, à '
                      'confirmer.'
              : 'Sur ces jours, ${best.option.label} aurait coûté moins '
                  'cher ; sur un an, avec l\'hiver, ce n\'est pas sûr.';
    }

    Widget row(OptionCost cost) {
      final isMine = cost.option == current;
      final isBest = cost.option == best.option;
      final diff = mine == null ? null : cost.totalEur - mine.totalEur;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Icon(
              isBest ? Icons.star_rounded : Icons.circle,
              size: isBest ? 18 : 8,
              color: isBest ? TvColors.ok : TvColors.muted,
            ),
            SizedBox(width: isBest ? 6 : 11),
            Expanded(
              child: Text(
                '${cost.option.label}${isMine ? ' · votre option' : ''}'
                '${cost.kva != (snapshot.subscribedPowerVA! / 1000).round() ? ' (${cost.kva} kVA)' : ''}',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: isMine ? FontWeight.w800 : FontWeight.w400,
                ),
              ),
            ),
            Text(
              _eur(cost.totalEur),
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
            SizedBox(
              width: 74,
              child: Text(
                diff == null || isMine || diff.abs() < 0.01
                    ? ''
                    : '${diff > 0 ? '+' : '−'}${_eur(diff.abs())}',
                textAlign: TextAlign.end,
                style: TextStyle(
                  fontSize: 13,
                  color: diff != null && diff < 0 ? TvColors.ok : TvColors.bad,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final notes = <String>[
      switch (r.offPeakSource) {
        OffPeakSource.daily =>
          'Vos heures creuses : ${(r.offPeakShare * 100).round()} % de votre '
              'consommation, d\'après les totaux de chaque jour.',
        OffPeakSource.lastDay =>
          'Vos heures creuses : ${(r.offPeakShare * 100).round()} % de votre '
              'consommation, mesurées sur les dernières 24 heures seulement.',
        OffPeakSource.assumed =>
          'En Base, votre box ne garde pas l\'heure de votre consommation : la part '
              'des heures creuses (${(r.offPeakShare * 100).round()} %) est '
              'estimée sur les dernières 24 heures, de 22 h à 6 h. Heures '
              'creuses et Tempo sont donc des estimations.',
        OffPeakSource.hours =>
          'Vos heures creuses : ${(r.offPeakShare * 100).round()} % de votre '
              'consommation, mesurées de 22 h à 6 h, jour par jour.',
      },
      if (r.colorsKnown case final known? when known < r.days)
        known == 0
            ? 'Votre box ne connaît pas la couleur Tempo de ces jours : ils sont '
                'comptés au prix moyen de la saison.'
            : 'Couleur Tempo connue pour $known jour${known > 1 ? 's' : ''} sur '
                '${r.days} : les autres sont comptés au prix moyen de la saison.',
      // Sans couleur connue, on ne sait rien des jours rouges.
      if (r.colorsKnown == 0)
        'Le calcul sur un an compte '
            '${r.seasonMeasured ? 'autant de jours rouges que la dernière saison' : '22 jours rouges'}, '
            'l\'hiver. Si vous vous chauffez à l\'électricité, ils coûteront plus '
            'que ça.'
      else if (r.redDays == 0)
        'Aucun jour rouge sur ces ${r.days} jours : le calcul sur un an en '
            '${r.seasonMeasured ? 'compte autant que la dernière saison' : 'compte 22'}, '
            'l\'hiver. Si vous vous chauffez à l\'électricité, ils coûteront plus '
            'que ça.'
      else
        'Sur ces jours : ${r.redDays} jour${r.redDays > 1 ? 's' : ''} rouge'
            '${r.redDays > 1 ? 's' : ''} et ${r.whiteDays} blanc'
            '${r.whiteDays > 1 ? 's' : ''} en Tempo.',
      if (r.costOf(TariffOption.base) == null)
        'L\'option Base n\'existe plus au-delà de 15 kVA.',
    ];

    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _title(
            Icons.compare_arrows,
            'Et avec un autre tarif ?',
            color: color,
          ),
          _body(
            'Le tarif réglementé d\'EDF (Tarif Bleu) appliqué à votre '
            'consommation des ${r.days} derniers jours, abonnement compris :',
          ),
          const SizedBox(height: 6),
          for (final cost in r.period) row(cost),
          if (paid != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Avec les prix${missing ? '' : ', l\'abonnement'} et les taxes saisis dans votre box, '
                '${paid.days == r.days ? 'sur ces ${r.days} jours : ${_eur(paid.eur)}' : 'sur ${paid.days} jours : ${_eur(paid.eur)}, soit ${_eur(paid.eur / paid.days)} par jour${mine == null ? '' : ' (votre option : ${_eur(mine.totalEur / r.days)} par jour)'}'}.',
                style: const TextStyle(fontSize: 12.5, color: TvColors.muted),
              ),
            ),
          // L'écart vient alors surtout de là : on le dit, avec ce qui se
          // compare vraiment.
          if (paid != null && missing)
            Text(
              'L\'abonnement n\'est pas saisi dans votre box : les coûts sont '
              'sous-estimés.${mine == null ? '' : ' À comparer à l\'énergie seule de votre option : ${paid.days == r.days ? _eur(mine.energyEur) : '${_eur(mine.energyEur / r.days)} par jour'}.'}',
              style: const TextStyle(fontSize: 12.5, color: TvColors.warn),
            ),
          const SizedBox(height: 6),
          Text(
            verdict,
            style: TextStyle(
              fontSize: 14,
              height: 1.3,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
          if (split)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Ce verdict porte sur un an, estimé par votre box'
                '${yearBest == null || yearSplit == null ? '' : ' : ${best.option.label} ≈ ${_eur(yearBest.totalEur)}, ${periodBest.option.label} ≈ ${_eur(yearSplit.totalEur)}'}. '
                'Sur ces ${r.days} jours, ${periodBest.option.label} coûte '
                '${_eur(best.totalEur - periodBest.totalEur)} de moins'
                '${best.option == TariffOption.tempo ? " : si vous vous chauffez à l'électricité, les jours rouges de l'hiver pèsent plus que la moyenne, et Tempo peut coûter plus que prévu." : '.'}',
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.3,
                  color: TvColors.warn,
                ),
              ),
            ),
          for (final note in notes)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                note,
                style: const TextStyle(
                  fontSize: 12.5,
                  height: 1.3,
                  color: TvColors.muted,
                ),
              ),
            ),
          const SizedBox(height: 4),
          Text(
            r.gridFrom != null
                ? 'Grille du ${_date(r.gridFrom!)}, TTC'
                    '${r.gridOutdated ? ' : elle a plus de sept mois, mettez à jour votre box' : ''}'
                    ' · couleurs Tempo relevées par votre box.'
                : 'Grille du ${RegulatedTariffs.validFrom.day}er août '
                    '${RegulatedTariffs.validFrom.year}, TTC · couleurs Tempo : RTE.',
            style: TextStyle(
              fontSize: 11,
              color: r.gridOutdated ? TvColors.warn : TvColors.muted,
            ),
          ),
        ],
      ),
    );
  }
}

/// Quand un pic a eu lieu : « · le 12/10/2026 », ou « · janv. 26 » si la box
/// n'en garde que le mois.
String _peakWhen(String? when) {
  if (when == null || when.isEmpty) return '';
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(when);
  if (m != null) return ' · le ${m.group(3)}/${m.group(2)}/${m.group(1)}';
  return ' · ${_monthLabel(when)}';
}

/// « 2026-11 » → « nov. 26 ».
String _monthLabel(String yearMonth) {
  const names = [
    'janv.',
    'févr.',
    'mars',
    'avr.',
    'mai',
    'juin',
    'juil.',
    'août',
    'sept.',
    'oct.',
    'nov.',
    'déc.',
  ];
  final m = RegExp(r'^\d{2}(\d{2})-(\d{2})$').firstMatch(yearMonth);
  final month = int.tryParse(m?.group(2) ?? '') ?? 0;
  if (m == null || month < 1 || month > 12) return yearMonth;
  return '${names[month - 1]} ${m.group(1)}';
}
