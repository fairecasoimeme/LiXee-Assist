import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../tv/tv_theme.dart';

/// Petites barres pour illustrer un conseil avec les mesures de la maison :
/// les jours du mois, les heures d'une journée, les pics de puissance.
///
/// Une barre peut être mise en avant ([highlight]) et une ligne de repère
/// tracée en pointillés ([line], avec son libellé [lineLabel]).
class PanelMiniBars extends StatelessWidget {
  final List<double> values;
  final Color color;
  final int? highlight;
  final Color? highlightColor;
  final double? line;
  final String? lineLabel;
  final Color lineColor;

  /// D'autres lignes de repère, quand une ne suffit pas.
  final List<(double, String, Color)> marks;

  /// Barres incertaines, en gris.
  final Set<int> greyed;

  /// Libellés sous l'axe, répartis de gauche à droite.
  final List<String> labels;
  final double height;

  const PanelMiniBars({
    super.key,
    required this.values,
    this.color = TvColors.focus,
    this.highlight,
    this.highlightColor,
    this.line,
    this.lineLabel,
    this.lineColor = TvColors.warn,
    this.marks = const [],
    this.greyed = const {},
    this.labels = const [],
    this.height = 64,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: height,
          child: CustomPaint(
            painter: _MiniBarsPainter(
              values,
              color,
              highlight,
              highlightColor ?? color,
              [
                if (line case final mark? when mark > 0)
                  (mark, lineLabel ?? '', lineColor),
                ...marks,
              ],
              greyed,
            ),
          ),
        ),
        if (labels.isNotEmpty) ...[
          const SizedBox(height: 3),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final label in labels)
                Text(
                  label,
                  style: const TextStyle(fontSize: 11, color: TvColors.muted),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _MiniBarsPainter extends CustomPainter {
  final List<double> values;
  final Color color;
  final int? highlight;
  final Color highlightColor;
  final List<(double, String, Color)> marks;
  final Set<int> greyed;

  _MiniBarsPainter(
    this.values,
    this.color,
    this.highlight,
    this.highlightColor,
    this.marks,
    this.greyed,
  );

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    // Assez de marge au-dessus de la plus haute ligne pour y poser son
    // libellé : en dessous, il tomberait entre deux lignes.
    final labelled = marks.any((m) => m.$2.isNotEmpty);
    final labelHeight =
        (TextPainter(
          text: const TextSpan(
            text: 'Ag',
            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700),
          ),
          textDirection: TextDirection.ltr,
        )..layout()).height;
    final room =
        labelled
            ? math.max(
              1.12,
              1 / (1 - math.min(0.5, (labelHeight + 2) / size.height)),
            )
            : 1.12;
    final top = math.max(
      values.fold<double>(0, math.max),
      marks.fold<double>(0, (m, mark) => math.max(m, mark.$1)) * room,
    );
    if (top <= 0) return;
    final slot = size.width / values.length;
    final width = math.max(1.0, slot * 0.64);
    for (final (i, v) in values.indexed) {
      if (v <= 0) continue;
      final h = math.max(2.0, size.height * v / top);
      final chosen = i == highlight;
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(
            i * slot + (slot - width) / 2,
            size.height - h,
            width,
            h,
          ),
          topLeft: const Radius.circular(2),
          topRight: const Radius.circular(2),
        ),
        Paint()
          ..color =
              greyed.contains(i)
                  ? TvColors.muted.withValues(alpha: 0.45)
                  : chosen
                  ? highlightColor
                  : color.withValues(alpha: highlight == null ? 0.75 : 0.45),
      );
    }

    final placed = <Rect>[];
    for (final (mark, text, lineColor) in marks) {
      final y = size.height - size.height * mark / top;
      final paint =
          Paint()
            ..color = lineColor
            ..strokeWidth = 1.4;
      for (var x = 0.0; x < size.width; x += 8) {
        canvas.drawLine(
          Offset(x, y),
          Offset(math.min(x + 5, size.width), y),
          paint,
        );
      }
      if (text.isNotEmpty) {
        final label = TextPainter(
          text: TextSpan(
            text: text,
            style: TextStyle(
              fontSize: 10.5,
              color: lineColor,
              fontWeight: FontWeight.w700,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        // Au-dessus de sa ligne s'il y a la place, sinon en dessous : collé
        // en haut du graphe, le libellé était barré par ses pointillés. Ni
        // l'un ni l'autre ne doit chevaucher un libellé déjà posé.
        final x = size.width - label.width;
        Rect at(double top) => Rect.fromLTWH(x, top, label.width, label.height);
        final above = at(y - label.height - 1);
        final below = at(y + 2);
        bool fits(Rect r) =>
            r.top >= 0 &&
            r.bottom <= size.height &&
            !placed.any((p) => p.overlaps(r));
        final spot =
            fits(above)
                ? above
                : fits(below)
                ? below
                : above.top >= 0
                ? above
                : below;
        placed.add(spot);
        label.paint(canvas, spot.topLeft);
      }
    }
  }

  @override
  bool shouldRepaint(_MiniBarsPainter old) =>
      old.values != values ||
      old.highlight != highlight ||
      !listEquals(old.marks, marks) ||
      !setEquals(old.greyed, greyed);
}

/// Une jauge horizontale : où se situe une puissance par rapport au
/// maximum de l'abonnement, avec le seuil de 80 % marqué.
class PanelPeakMeter extends StatelessWidget {
  /// Part du maximum, de 0 à 1 (et au-delà en dépassement).
  final double ratio;
  final String leftLabel;
  final String rightLabel;

  /// Valeur incertaine : montrée en gris, sans crier au dépassement.
  final bool uncertain;

  /// Le seuil de coupure, en part du maximum (1,3 pour un Linky). La jauge
  /// va alors jusqu'à lui : dépasser l'abonnement n'est pas encore couper.
  final double? cut;

  const PanelPeakMeter({
    super.key,
    this.cut,
    this.uncertain = false,
    required this.ratio,
    required this.leftLabel,
    required this.rightLabel,
  });

  @override
  Widget build(BuildContext context) {
    final color =
        uncertain
            ? TvColors.muted
            : ratio >= (cut == null ? 0.9 : cut! * 0.9)
            ? TvColors.bad
            : (ratio >= (cut == null ? 0.7 : 0.8)
                ? TvColors.warn
                : TvColors.ok);
    final full = cut ?? 1.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 14,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              return Stack(
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: TvColors.panelHigh,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                  Container(
                    width: w * (ratio / full).clamp(0.02, 1.0),
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                  // 80 % : au-delà, le disjoncteur n'est plus très loin. Avec
                  // le seuil de coupure, le repère est l'abonnement.
                  Positioned(
                    left: w * (cut == null ? 0.8 : 1 / full) - 1,
                    top: 0,
                    bottom: 0,
                    child: Container(width: 2, color: TvColors.text),
                  ),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 4),
        // Sur un écran étroit, le maximum passe à la ligne.
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 8,
          children: [
            Text(
              leftLabel,
              style: TextStyle(
                fontSize: 12,
                color: color,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              rightLabel,
              style: const TextStyle(fontSize: 12, color: TvColors.muted),
            ),
          ],
        ),
      ],
    );
  }
}
