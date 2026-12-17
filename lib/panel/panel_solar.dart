import 'package:flutter/material.dart';

import '../services/solar_router.dart';
import '../tv/tv_theme.dart';

/// Le routeur solaire de la box : ce que le soleil offre en trop, et les
/// appareils qui en profitent. Consultation seule.
class PanelSolarCard extends StatelessWidget {
  final SolarRouter router;

  const PanelSolarCard({super.key, required this.router});

  /// `null` si le routeur est arrêté, ou n'a rien à allumer.
  static Widget? of(SolarRouter? router) =>
      router != null &&
              router.enabled &&
              (router.loads.isNotEmpty || router.charger != null)
          ? PanelSolarCard(router: router)
          : null;

  static String _watts(int w) =>
      w < 1000 ? '${tvNumber(w)} W' : '${tvNumber(w / 1000, decimals: 1)} kW';

  Widget _row(String name, String detail, String value, bool on) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      children: [
        Icon(
          on ? Icons.wb_sunny : Icons.circle_outlined,
          size: 16,
          color: on ? TvColors.solar : TvColors.muted,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5, color: TvColors.muted),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(
          value,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final r = router;
    final charger = r.charger;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: TvColors.panel,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.solar_power_outlined, color: TvColors.solar, size: 22),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Votre surplus solaire',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: r.live ? _watts(r.surplusW) : '—',
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                TextSpan(
                  text:
                      !r.live
                          ? '  mesure indisponible'
                          : r.usedW > 0
                          ? '  en trop, dont ${_watts(r.usedW)} utilisés'
                          : '  en trop',
                  style: const TextStyle(fontSize: 14, color: TvColors.muted),
                ),
              ],
            ),
          ),
          if (r.todayWh > 0)
            Text(
              "Aujourd'hui : ${tvNumber(r.todayWh / 1000, decimals: 1)} kWh "
              'utilisés chez vous'
              '${r.todayEur > 0 ? ', soit ${tvNumber(r.todayEur, decimals: 2)} € d’électricité non achetée' : ''}.',
              style: const TextStyle(fontSize: 13.5, color: TvColors.solar),
            ),
          for (final load in r.loads)
            _row(
              load.name,
              load.label,
              load.watts > 0
                  ? _watts(load.watts)
                  : load.wh > 0
                  ? '${tvNumber(load.wh / 1000, decimals: 1)} kWh'
                  : '',
              load.running,
            ),
          if (charger != null)
            _row(
              charger.name,
              charger.label,
              (charger.watts ?? 0) > 0 ? _watts(charger.watts!) : '',
              charger.online && charger.car == 2,
            ),
          if (r.reason.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              r.reason,
              style: const TextStyle(fontSize: 12.5, color: TvColors.muted),
            ),
          ],
        ],
      ),
    );
  }
}
