import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/box_client.dart';
import '../services/energy_history_api.dart';
import '../tv/tv_data.dart';
import '../tv/tv_tabs.dart';
import '../tv/tv_theme.dart';
import 'panel_widgets.dart';

/// L'historique de la box : un jour, une semaine, un mois ou une année, en
/// kWh ou en euros, comparé à la période d'avant.
class PanelHistoryScreen extends StatefulWidget {
  /// Relève une période ; `null` si la box n'a pas d'historique.
  final Future<EnergyHistory?> Function(HistoryPeriod period) load;

  /// Les prises suivies sur la période.
  final Future<List<HistoryPlug>> Function(HistoryPeriod period)? loadPlugs;
  final DateTime? now;

  const PanelHistoryScreen({
    super.key,
    required this.load,
    this.loadPlugs,
    this.now,
  });

  static Future<void> open(BuildContext context, BoxDevice device) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder:
              (_) => PanelHistoryScreen(
                load: (period) async {
                  final route = (await TvData.reachableRoute(device))?.$2;
                  if (route == null) throw StateError('box injoignable');
                  return EnergyHistory.fetch(route, period);
                },
                loadPlugs: (period) async {
                  final route = (await TvData.reachableRoute(device))?.$2;
                  return route == null
                      ? const []
                      : HistoryPlug.fetch(route, period);
                },
              ),
        ),
      );

  @override
  State<PanelHistoryScreen> createState() => _PanelHistoryScreenState();
}

class _PanelHistoryScreenState extends State<PanelHistoryScreen> {
  DateTime get _now => widget.now ?? DateTime.now();

  late HistoryPeriod _period = HistoryPeriod.of(HistorySpan.month, _now);
  final Map<HistoryPeriod, EnergyHistory> _cache = {};
  EnergyHistory? _data;
  EnergyHistory? _previous;
  List<HistoryPlug> _plugs = const [];
  bool _loading = true;
  String? _error;
  bool _euros = false;
  int? _selected;

  /// Une réponse qui arrive après un changement de période est ignorée.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Les requêtes se suivent : le serveur de la box a peu de sockets.
  Future<EnergyHistory?> _get(HistoryPeriod period) async {
    final known = _cache[period];
    if (known != null) return known;
    final data = await widget.load(period);
    // Une période en cours change : elle est relue à chaque visite.
    if (data != null && !period.contains(_now)) _cache[period] = data;
    return data;
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final period = _period;
    setState(() {
      _loading = true;
      _error = null;
      _selected = null;
    });
    try {
      final data = await _get(period);
      if (!mounted || generation != _generation) return;
      setState(() {
        _data = data;
        _previous = null;
        _plugs = const [];
        _loading = false;
        _error =
            data == null
                ? 'Votre box ne propose pas encore l\'historique : mettez-la à jour.'
                : null;
      });
      if (data == null || data.isEmpty) return;
      // La frise et la comparaison manquent sans empêcher le reste.
      try {
        final plugs = await widget.loadPlugs?.call(period) ?? const [];
        if (!mounted || generation != _generation) return;
        setState(() => _plugs = plugs);
      } catch (_) {
        if (!mounted || generation != _generation) return;
      }
      final previous = await _get(period.shift(-1));
      if (!mounted || generation != _generation) return;
      setState(() => _previous = previous);
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        // La comparaison seule a manqué : ce qui est lu reste affiché.
        if (_loading) {
          _data = null;
          _error = 'La box ne répond pas.';
        }
        _loading = false;
      });
    }
  }

  void _show(HistoryPeriod period) {
    if (period == _period) return;
    _period = period;
    _load();
  }

  void _span(HistorySpan span) {
    // De l'année au mois, au jour… on reste autour de ce qui est affiché.
    final anchor =
        _period.contains(_now)
            ? _now
            : (_selected == null ? _period.from : _selectedDate) ??
                _period.from;
    _show(HistoryPeriod.of(span, anchor));
  }

  DateTime? get _selectedDate =>
      _selected == null ? null : _data?.points[_selected!].date;

  /// Un cran plus près : d'un mois à son jour, d'une année à son mois.
  void _zoom(int index) {
    final date = _data?.points[index].date;
    if (date == null) return;
    switch (_period.span) {
      case HistorySpan.year:
        _show(HistoryPeriod.of(HistorySpan.month, date));
      case HistorySpan.month || HistorySpan.week:
        _show(HistoryPeriod.of(HistorySpan.day, date));
      case HistorySpan.day:
        break;
    }
  }

  static String _kwh(num wh) =>
      wh < 1000
          ? '${tvNumber(wh)} Wh'
          : '${tvNumber(wh / 1000, decimals: wh < 100000 ? 2 : 0)} kWh';

  static String _eur(double v) => '${tvNumber(v, decimals: v < 100 ? 2 : 0)} €';

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return PanelPage(
      title: 'Historique',
      trailing:
          data?.priced ?? false
              ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: PanelTap(
                  color: TvColors.panelHigh,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  onTap: () => setState(() => _euros = !_euros),
                  child: Center(
                    child: Text(
                      _euros ? 'En euros' : 'En kWh',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              )
              : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
        child: LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth > box.maxHeight * 1.1;
            final body =
                wide
                    ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(flex: 3, child: _panel(_chart())),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: _panel(
                            SingleChildScrollView(child: _detail()),
                          ),
                        ),
                      ],
                    )
                    : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(flex: 5, child: _panel(_chart())),
                        const SizedBox(height: 10),
                        Expanded(
                          flex: 4,
                          child: _panel(
                            SingleChildScrollView(child: _detail()),
                          ),
                        ),
                      ],
                    );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [_spans(), _pager(), Expanded(child: body)],
            );
          },
        ),
      ),
    );
  }

  Widget _panel(Widget child) => Container(
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
    decoration: BoxDecoration(
      color: TvColors.panel,
      borderRadius: BorderRadius.circular(14),
    ),
    child: child,
  );

  Widget _spans() => SizedBox(
    height: 44,
    child: Row(
      children: [
        for (final (span, label) in const [
          (HistorySpan.day, 'Jour'),
          (HistorySpan.week, 'Semaine'),
          (HistorySpan.month, 'Mois'),
          (HistorySpan.year, 'Année'),
        ])
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: PanelTap(
                padding: EdgeInsets.zero,
                color:
                    span == _period.span ? TvColors.focus : TvColors.panelHigh,
                onTap: () => _span(span),
                child: Center(
                  child: FittedBox(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color:
                            span == _period.span
                                ? TvColors.background
                                : TvColors.text,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _pager() {
    final last = _period.contains(_now);
    return SizedBox(
      height: 52,
      child: Row(
        children: [
          PanelIconButton(
            icon: Icons.chevron_left,
            color: TvColors.text,
            onTap: () => _show(_period.shift(-1)),
          ),
          Expanded(
            child: Center(
              child: FittedBox(
                child: Text(
                  _period.label,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
          PanelIconButton(
            icon: Icons.chevron_right,
            color: last ? TvColors.panelHigh : TvColors.text,
            onTap: last ? null : () => _show(_period.shift(1)),
          ),
        ],
      ),
    );
  }

  Widget _chart() {
    final data = _data;
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: TvColors.muted),
      );
    }
    if (data == null || data.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _error ?? 'Rien d\'enregistré sur cette période.',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 15, color: TvColors.muted),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              PanelButton(
                label: 'Réessayer',
                color: TvColors.panelHigh,
                textColor: TvColors.text,
                onTap: _load,
              ),
            ],
          ],
        ),
      );
    }
    final euros = _euros && data.priced;
    return LayoutBuilder(
      builder: (context, box) {
        void pick(Offset at) {
          final slot =
              (box.maxWidth - HistoryPainter.gutter) / data.points.length;
          if (slot <= 0) return;
          final i = ((at.dx - HistoryPainter.gutter) / slot).floor().clamp(
            0,
            data.points.length - 1,
          );
          if (i != _selected) setState(() => _selected = i);
        }

        final chart = GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => pick(d.localPosition),
          onHorizontalDragUpdate: (d) => pick(d.localPosition),
          child: CustomPaint(
            size: Size.infinite,
            painter: HistoryPainter(
              data,
              span: _period.span,
              euros: euros,
              selected: _selected,
              plugs: _plugs,
            ),
          ),
        );
        final sensors = HistoryPainter.sensors(data);
        if (sensors.isEmpty) return chart;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TvTemperatureLegend(
              entries: [for (final t in sensors) (t.name, null)],
            ),
            const SizedBox(height: 6),
            Expanded(child: chart),
          ],
        );
      },
    );
  }

  Widget _detail() {
    final data = _data;
    if (_loading || data == null || data.isEmpty) return const SizedBox();
    final i = _selected;
    return i == null ? _summary(data) : _bar(data, i);
  }

  TextStyle get _big =>
      const TextStyle(fontSize: 26, fontWeight: FontWeight.w800);

  /// Toute la période : le total, et l'écart avec la précédente.
  Widget _summary(EnergyHistory data) {
    final previous = _previous;
    final change = previous == null ? null : data.changeFrom(previous, _now);
    final current = _period.contains(_now);
    final name = switch (_period.span) {
      HistorySpan.day => 'la veille',
      HistorySpan.week => 'la semaine d\'avant',
      HistorySpan.month => 'le mois d\'avant',
      HistorySpan.year => 'l\'année d\'avant',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Sur toute la période',
          style: TextStyle(fontSize: 14, color: TvColors.muted),
        ),
        _amounts(data.totalWh, data.priced ? data.totalEur : null),
        if (data.producedWh > 0)
          Text(
            'Injecté sur le réseau : ${_kwh(data.producedWh)}',
            style: const TextStyle(fontSize: 14, color: TvColors.solar),
          ),
        if (change != null) ...[
          const SizedBox(height: 8),
          Text(
            change.abs() < 2
                ? 'Comme $name${current ? ', au même moment' : ''}.'
                : '${change.abs().round()} % de '
                    '${change > 0 ? 'plus' : 'moins'} que $name'
                    '${current ? ', au même moment' : ''}.',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color:
                  change.abs() < 2
                      ? TvColors.muted
                      : (change > 0 ? TvColors.warn : TvColors.ok),
            ),
          ),
        ],
        const SizedBox(height: 8),
        ..._parts([
          for (final s in data.series)
            (s, s.wh.fold<int>(0, (sum, v) => sum + (v ?? 0))),
        ], data.totalWh),
        ..._plugRows(null),
        const SizedBox(height: 8),
        Text(
          _period.span == HistorySpan.day
              ? 'Touchez une barre pour voir son détail.'
              : 'Touchez une barre pour voir son détail, et l\'ouvrir.',
          style: const TextStyle(fontSize: 12, color: TvColors.muted),
        ),
      ],
    );
  }

  /// Une barre : son moment, son détail, ses températures.
  Widget _bar(EnergyHistory data, int i) {
    final p = data.points[i];
    final date = p.date;
    final title = switch (_period.span) {
      _ when date == null => p.key,
      HistorySpan.day => 'De ${date.hour} h à ${(date.hour + 1) % 24} h',
      HistorySpan.week || HistorySpan.month =>
        '${HistoryPeriod.days[date.weekday - 1]} '
            '${date.day} ${HistoryPeriod.months[date.month - 1]}',
      HistorySpan.year => HistoryPeriod.months[date.month - 1],
    };
    final wh = p.wh;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title[0].toUpperCase() + title.substring(1),
          style: const TextStyle(fontSize: 14, color: TvColors.muted),
        ),
        if (wh == null)
          const Text('À venir', style: TextStyle(fontSize: 18))
        else
          _amounts(wh, data.priced ? p.eur : null),
        if (p.producedWh > 0)
          Text(
            'Injecté sur le réseau : ${_kwh(p.producedWh)}',
            style: const TextStyle(fontSize: 14, color: TvColors.solar),
          ),
        for (final (k, t) in HistoryPainter.sensors(data).indexed)
          if (t.average[i] case final average?)
            Row(
              children: [
                Icon(Icons.thermostat, size: 16, color: tvTemperatureColor(k)),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    '${t.name} : ${tvNumber(average, decimals: 1)} °C'
                    '${t.min[i] != null && t.max[i] != null ? ' (de ${tvNumber(t.min[i]!, decimals: 1)} à ${tvNumber(t.max[i]!, decimals: 1)})' : ''}',
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
              ],
            ),
        const SizedBox(height: 8),
        ..._parts([for (final s in data.series) (s, s.wh[i] ?? 0)], wh ?? 0),
        ..._plugRows(p.key),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (_period.span != HistorySpan.day && wh != null)
              PanelButton(
                label:
                    _period.span == HistorySpan.year
                        ? 'Ouvrir ce mois'
                        : 'Ouvrir ce jour',
                icon: Icons.zoom_in,
                onTap: () => _zoom(i),
              ),
            PanelButton(
              label: 'Toute la période',
              color: TvColors.panelHigh,
              textColor: TvColors.text,
              onTap: () => setState(() => _selected = null),
            ),
          ],
        ),
      ],
    );
  }

  static String _duration(int minutes) {
    if (minutes < 60) return '$minutes min';
    final rest = minutes % 60;
    final hours = '${tvNumber(minutes ~/ 60)} h';
    return rest == 0 || minutes >= 2880 ? hours : '$hours $rest';
  }

  /// Le temps d'utilisation de chaque prise, sur la barre [key] ou sur toute
  /// la période.
  List<Widget> _plugRows(String? key) {
    if (_plugs.isEmpty) return const [];
    return [
      const SizedBox(height: 10),
      const Text(
        'Vos prises',
        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
      ),
      for (final (i, plug) in _plugs.indexed)
        Builder(
          builder: (context) {
            final known =
                key == null ? plug.data.isNotEmpty : plug.data[key] != null;
            final minutes =
                key == null ? plug.minutes : plug.data[key]?.minutes ?? 0;
            final switches =
                key == null ? plug.switches : plug.data[key]?.switches ?? 0;
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: HistoryPainter.plugColor(i),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      plug.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    !known
                        ? 'pas enregistré'
                        : minutes == 0
                        ? 'éteinte'
                        : '${_duration(minutes)}${switches > 0 ? ' · $switches fois' : ''}',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: known ? FontWeight.w700 : FontWeight.w400,
                      color: known ? TvColors.text : TvColors.muted,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
    ];
  }

  Widget _amounts(int wh, double? eur) => Text.rich(
    TextSpan(
      children: [
        TextSpan(text: _kwh(wh), style: _big),
        if (eur != null && eur > 0)
          TextSpan(
            text: '   ${_eur(eur)}',
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
          ),
      ],
    ),
  );

  /// La part de chaque tarif et de chaque sous-compteur.
  List<Widget> _parts(List<(HistorySeries, int)> parts, int total) {
    final shown = [
      for (final p in parts)
        if (p.$2 > 0) p,
    ];
    if (shown.length < 2 || total <= 0) return const [];
    return [
      for (final (series, wh) in shown)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            children: [
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: HistoryPainter.colorOf(series),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  series.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14),
                ),
              ),
              Text(
                _kwh(wh),
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              SizedBox(
                width: 48,
                child: Text(
                  '${(wh * 100 / total).round()} %',
                  textAlign: TextAlign.end,
                  style: const TextStyle(fontSize: 13, color: TvColors.muted),
                ),
              ),
            ],
          ),
        ),
    ];
  }
}

/// Les barres de l'historique : la consommation par tarif au-dessus de
/// l'axe, l'injection dessous. En euros, la barre est d'une seule couleur.
class HistoryPainter extends CustomPainter {
  final EnergyHistory data;
  final HistorySpan span;
  final bool euros;
  final int? selected;

  /// Une ligne par prise, sous les barres : une case d'autant plus foncée
  /// que la prise est restée allumée.
  final List<HistoryPlug> plugs;

  const HistoryPainter(
    this.data, {
    required this.span,
    this.plugs = const [],
    this.euros = false,
    this.selected,
  });

  static const gutter = 58.0;
  static const _labels = 20.0;
  static const _row = 18.0;

  /// Au-delà, la frise prendrait la place du graphe ; toutes les prises
  /// restent dans le détail.
  static const _maxRows = 6;

  static Color plugColor(int index) =>
      const [
        Color(0xFFE0784F),
        Color(0xFF9A93F0),
        Color(0xFF35C08E),
        Color(0xFFD9B429),
        Color(0xFFE57A9B),
        Color(0xFF5AA5E8),
      ][index % 6];

  /// Les frises, alignées sur les barres, à partir de [top].
  void _paintPlugs(Canvas canvas, Size size, double top, double slot) {
    for (final (r, plug) in plugs.take(_maxRows).indexed) {
      final y = top + r * _row;
      final name = TextPainter(
        text: TextSpan(
          text: plug.name,
          style: const TextStyle(fontSize: 11, color: TvColors.muted),
        ),
        maxLines: 1,
        ellipsis: '…',
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: gutter - 6);
      name.paint(canvas, Offset(0, y + (_row - 4 - name.height) / 2));
      for (final (i, p) in data.points.indexed) {
        final v = plug.data[p.key];
        if (v == null) continue;
        final cell = Rect.fromLTWH(
          gutter + i * slot + 0.5,
          y,
          math.max(1, slot - 1),
          _row - 4,
        );
        canvas.drawRect(
          cell,
          Paint()..color = TvColors.muted.withValues(alpha: 0.15),
        );
        if (v.minutes <= 0) continue;
        // La moitié du temps allumée ou plus : case pleine.
        final part = 2 * v.minutes / HistoryPlug.slotMinutes(p.key);
        final dim = selected == null || selected == i ? 1.0 : 0.6;
        canvas.drawRect(
          cell,
          Paint()
            ..color = plugColor(
              r,
            ).withValues(alpha: (0.25 + 0.75 * math.min(1, part)) * dim),
        );
      }
    }
  }

  /// Les sondes qui ont au moins une mesure sur la période.
  static List<HistoryTemperature> sensors(EnergyHistory data) => [
    for (final t in data.temperatures)
      if (t.average.any((v) => v != null)) t,
  ];

  /// Les moyennes de chaque sonde, à leur propre échelle sur la hauteur.
  void _paintTemperatures(Canvas canvas, double height, double slot) {
    final shown = sensors(data);
    final all = [for (final t in shown) ...t.average.whereType<double>()];
    if (all.isEmpty) return;
    final low = all.reduce(math.min);
    final span = math.max(4.0, all.reduce(math.max) - low);
    Offset at(int i, double t) => Offset(
      gutter + (i + 0.5) * slot,
      height * 0.92 - (t - low) / span * height * 0.84,
    );
    for (final (k, sensor) in shown.indexed) {
      final color = tvTemperatureColor(k);
      final path = Path();
      for (final (i, t) in sensor.average.indexed) {
        if (t == null) continue;
        final here = at(i, t);
        final alone =
            (i == 0 || sensor.average[i - 1] == null) &&
            (i + 1 >= sensor.average.length || sensor.average[i + 1] == null);
        // Une mesure isolée n'a pas de trait : un point la montre.
        if (alone || i == selected) {
          canvas.drawCircle(here, 4, Paint()..color = color);
        }
        i > 0 && sensor.average[i - 1] != null
            ? path.lineTo(here.dx, here.dy)
            : path.moveTo(here.dx, here.dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  static Color colorOf(HistorySeries s) =>
      s.color == null ? TvColors.focus : Color(0xFF000000 | s.color!);

  static double _step(double top) {
    final raw = top / 3;
    final magnitude =
        math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    for (final factor in const [1, 2, 2.5, 5, 10]) {
      if (factor * magnitude >= raw) return factor * magnitude;
    }
    return 10 * magnitude;
  }

  String _axis(double value) {
    final decimals = value == value.roundToDouble() ? 0 : (value < 1 ? 2 : 1);
    return '${tvNumber(value, decimals: decimals)} ${euros ? '€' : 'kWh'}';
  }

  void _text(Canvas canvas, String text, Offset at, {bool center = false}) {
    final p = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(fontSize: 11, color: TvColors.muted),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    p.paint(canvas, center ? at - Offset(p.width / 2, 0) : at);
  }

  String _mark(int i) {
    final d = data.points[i].date;
    if (d == null) return '';
    return switch (span) {
      HistorySpan.day => '${d.hour}h',
      HistorySpan.week =>
        '${HistoryPeriod.days[d.weekday - 1].substring(0, 3)}.',
      HistorySpan.month => '${d.day}',
      HistorySpan.year => HistoryPeriod.months[d.month - 1][0].toUpperCase(),
    };
  }

  @override
  void paint(Canvas canvas, Size size) {
    final n = data.points.length;
    if (n == 0) return;
    double value(HistoryPoint p) => euros ? (p.eur ?? 0) : (p.wh ?? 0) / 1000;
    double below(HistoryPoint p) => euros ? 0 : p.producedWh / 1000;
    final up = math.max(0.01, data.points.map(value).reduce(math.max));
    final down = data.points.map(below).reduce(math.max);
    final strips =
        plugs.isEmpty ? 0.0 : math.min(plugs.length, _maxRows) * _row + 6;
    final height = size.height - _labels - strips;
    final scale = height / (up + down);
    final axis = up * scale;
    final slot = (size.width - gutter) / n;
    final width = slot * 0.7;

    final grid =
        Paint()
          ..color = TvColors.muted.withValues(alpha: 0.18)
          ..strokeWidth = 1;
    final step = _step(up);
    for (var v = step; v <= up * 1.0001; v += step) {
      final y = axis - v * scale;
      canvas.drawLine(Offset(gutter, y), Offset(size.width, y), grid);
      _text(canvas, _axis(v), Offset(0, math.max(0, y - 7)));
    }
    canvas.drawLine(
      Offset(gutter, axis),
      Offset(size.width, axis),
      Paint()..color = TvColors.muted.withValues(alpha: 0.35),
    );

    if (selected case final s?) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(gutter + s * slot, 0, slot, height),
          const Radius.circular(4),
        ),
        Paint()..color = TvColors.text.withValues(alpha: 0.08),
      );
    }

    for (final (i, p) in data.points.indexed) {
      final alpha = selected == null || selected == i ? 0.95 : 0.4;
      final x = gutter + i * slot + (slot - width) / 2;
      if (euros) {
        final h = value(p) * scale;
        canvas.drawRect(
          Rect.fromLTWH(x, axis - h, width, h),
          Paint()..color = TvColors.focus.withValues(alpha: alpha),
        );
      } else {
        var bottom = axis;
        for (final s in data.series) {
          final h = (s.wh[i] ?? 0) / 1000 * scale;
          if (h <= 0) continue;
          canvas.drawRect(
            Rect.fromLTWH(x, bottom - h, width, h),
            Paint()..color = colorOf(s).withValues(alpha: alpha),
          );
          bottom -= h;
        }
        if (p.producedWh > 0) {
          canvas.drawRect(
            Rect.fromLTWH(x, axis, width, below(p) * scale),
            Paint()..color = TvColors.solar.withValues(alpha: alpha),
          );
        }
      }
    }

    _paintTemperatures(canvas, height, slot);

    // Une date sur deux, trois… selon la place, la dernière comprise si elle
    // tombe juste.
    final every = math.max(1, (26 / slot).ceil());
    for (var i = 0; i < n; i += every) {
      _text(
        canvas,
        _mark(i),
        Offset(gutter + (i + 0.5) * slot, height + 5),
        center: true,
      );
    }
    if (plugs.isNotEmpty) {
      _paintPlugs(canvas, size, height + _labels + 6, slot);
    }
  }

  @override
  bool shouldRepaint(HistoryPainter old) =>
      old.data != data ||
      old.selected != selected ||
      old.euros != euros ||
      old.plugs != plugs ||
      old.span != span;
}
