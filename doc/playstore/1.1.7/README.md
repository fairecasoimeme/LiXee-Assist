# LiXee-Assist 1.1.7 (50) : notes de version Play Store

## Notes de version (fr-FR, 500 caractères max)

Depuis la dernière version publiée sur le Play Store, la 1.1.6 (49).

```
• L'export CSV de l'historique de la box fonctionne dans l'application.
• Comparaison des tarifs : on sait quand le verdict porte sur un an et diffère des jours affichés.
• Consommation de fond : la dernière heure, encore incomplète sur la box, ne fausse plus le calcul.
• Triphasé : une phase sans pic connu reste affichée.
• Kiosque : libellés des graphes et âge du relevé plus lisibles.
```

## Release notes (en-US)

```
• The box's history CSV export now works in the app.
• Tariff comparison: says when the verdict is yearly and differs from the days shown.
• Base load: the last hour, still incomplete on the box, no longer skews it.
• Three-phase: a phase with no known peak stays visible.
• Kiosk: chart labels and reading age easier to read.
```

## Captures d'écran

Rien à refaire pour cette version.

## Remarques

- **Essais réels** : export CSV vérifié sur un Honor 6X (box llupia, fichier et nom corrects). Libellés du graphe d'abonnement et âge du relevé vérifiés sur le NSPanel (box canohes).
- **Pas encore essayé sur du matériel réel** : la ligne ajoutée à la comparaison des tarifs (box v3.4 dont le verdict sur un an diffère de la période), le talon quand la box choisit sa dernière heure, la phase sans pic connu. Ces cas sont couverts par des tests.
- **Retours d'un client triphasé** : les points qui relèvent de la box sont décrits pour le firmware dans `doc/firmware/retours-v3.5-risque-tarifs.md` et `doc/firmware/retours-v3.5-talon-phases.md`.
