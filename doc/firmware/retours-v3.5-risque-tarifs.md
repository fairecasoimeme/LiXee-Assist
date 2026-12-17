# LiXee-Box : risque de coupure et comparaison des tarifs (v3.4 / v3.5)

Brief pour l'agent du firmware (dépôt **LiXee-Box**), écrit par la session
LiXee-Assist le 09/12/2026. Il vient de trois captures du kiosque envoyées par
un client et de la lecture du code des branches `lixee-box_v3.4` et
`lixee-box_v3.5`, sans aucune donnée de sa box.

`energy_advice.cpp` et `power_stats.cpp` sont identiques sur ces deux
branches : les points ci-dessous valent pour les deux.

Ce client est sans doute celui de `retours-v3.3.md` : triphasé, Tempo, 18 kVA.

Chaque point dit s'il est **constaté** (dans le code ou à l'écran), **supposé**
ou **à décider**. Ne pas corriger un point supposé sans l'avoir vérifié.

L'application ne recalcule rien : sur une box v3.4, elle affiche `cutRisk` et
`tariffs` tels que la box les rend. Les corrections se font donc dans le
firmware.

| # | Sujet | État | Priorité |
|---|---|---|---|
| 1 | Le risque de coupure change de calcul d'un relevé à l'autre | Constaté | Haute |
| 2 | 74 % au lieu de 44 % en historique triphasé | Supposé | Haute |
| 3 | Estimation sur un an à consommation constante | Constaté (code) | Haute |
| 4 | Verdict des tarifs sans « sur un an » | Constaté | Moyenne |

## Ce que montrent les captures

Kiosque, box LIXEEBOX-9548, triphasé 18 kVA (6 000 VA par phase), contrat Tempo.

| Heure | Phase 1 | Phase 2 | Phase 3 | Barre « Risque de coupure » |
|---|---|---|---|---|
| 10:16 | 600 | 2 600 | 1 000 | **74 %**, « À surveiller », sans phase |
| 10:18 | 612 | 2 655 | 1 023 | **44 % · phase 2**, « Faible » |

Les trois phases sont toujours dans le rapport 3 / 13 / 5. C'est la PAPP
répartie au prorata des intensités (3, 13 et 5 A) : le Linky est très
probablement en **mode 2 (historique triphasé)**, à confirmer.

Les textes sont au vouvoiement, donc la box est au moins en v3.4.

## 1. Le risque de coupure change de calcul (constaté)

Dans `cut_risk()` (`energy_advice.cpp`) :

- si `power_stats_minute_load_pct()` répond (`load >= 0`), le ratio est la
  moyenne sur une minute de la phase la plus chargée, et `phase` vaut `null` ;
- sinon, le ratio est la puissance de l'instant de la phase la plus chargée,
  et `phase` est renseignée.

Quand la moyenne apparaît et disparaît, la barre passe d'un calcul à l'autre :
le pourcentage saute et l'indication de phase va et vient. C'est exactement ce
que le client a remarqué : « parfois le pourcentage par phase et parfois sans
aucune indication ».

**Cause probable en historique triphasé (supposé).** Les phases ne sont
échantillonnées qu'à l'arrivée des intensités (`power_stats_on_attribute`), et
seulement si PAPP et les trois intensités ont moins de `PS_HIST_FRESH_MS`
(90 s). Une intensité stable peut n'être reportée qu'à l'intervalle maximal du
ZLinky. Dans ce cas :

1. les phases ne reçoivent plus d'échantillon ;
2. `window_average()` rend -1 (dernier échantillon de plus de `PS_MAX_GAP_MS`) ;
3. `minute_load_pct()` rend -1, puis la moyenne revient au report suivant.

**À faire.**
- Faire rendre par `power_stats_minute_load_pct()` la phase retenue, et la
  mettre dans `cutRisk.phase` aussi pour la moyenne.
- Ne pas changer de calcul d'un relevé à l'autre : par exemple, garder la
  dernière moyenne valide quelques minutes plutôt que de basculer sur
  l'instantané. À décider.
- Vérifier, sur une box en historique triphasé, à quelle fréquence arrivent
  IINST1..3 et combien de temps `lastAvg` vaut -1.

## 2. 74 % au lieu de 44 % (supposé)

À 10:16, la phase 2 vaut 2 600 VA, soit 43 % de 6 000. La moyenne sur une
minute en donne 74 %, soit environ 4 440 VA sur une phase.

C'est presque la puissance totale divisée par la limite d'une phase
(4 200 à 4 290 ÷ 6 000 ≈ 70 à 72 %). Deux explications possibles :

- **un vrai pic** dans la minute : il aurait fallu une PAPP d'environ 7 200 VA
  au moment où la phase 2 a été échantillonnée ;
- **un défaut de la moyenne par phase** en historique triphasé : une phase qui
  recevrait la PAPP entière, un prorata calculé avec des intensités d'âges
  différents, etc.

**À faire.** Relire la répartition de la PAPP par phase et la moyenne
`s_rt[1..3]` en mode 2. Comparer, sur une box en historique triphasé, les
`lastAvg` par phase à la PAPP et aux intensités du même instant. Si le défaut
se confirme, il touche aussi le délestage et les pics par phase
(`retours-v3.3.md`, point 1).

## 3. Estimation sur un an à consommation constante (constaté dans le code)

**Symptôme (capture).** Sur les 12 derniers jours, abonnement compris :
Heures creuses 191 €, Tempo 218 €. Heures creuses coûte donc 27 € de moins.
Pourtant, la phrase verte dit : « Au tarif réglementé, votre option actuelle
(Tempo) est la moins chère pour votre consommation. »

Le client y voit une erreur.

**Cause.** Dans `tariff_compare` (`energy_advice.cpp`, vers la ligne 1110), le
gagnant (`cheapest`) est choisi sur l'estimation sur un an :

```c
double avg = kwh / nd;                       // moyenne des jours relevés
...
ey = avg * 365 * pr;                         // Heures creuses
ey = avg * (red_year * prix_rouge + white_year * prix_blanc
            + blue_year * prix_bleu);        // Tempo
```

Chaque jour de l'année compte donc la consommation moyenne des jours relevés.
Celle-ci est appliquée de façon égale aux 22 jours rouges, aux 43 blancs et aux
300 bleus. Même chose pour la part d'heures creuses (`low`).

Pour une maison chauffée à l'électricité, c'est faux dans les deux saisons :
- les jours rouges tombent en hiver, quand la maison consomme le plus, donc
  l'estimation **sous-estime Tempo** ;
- en été, la même estimation surestime toutes les options.

Les écarts entre options sont donc faussés, et le choix penche vers Tempo.

Ici, les jours relevés montrent environ 44 kWh par jour en heures pleines
rouges : les jours rouges pèsent beaucoup plus que la moyenne.

**À décider.** Quelques pistes, de la plus simple à la plus juste :
- **Tempo :** pondérer les jours rouges et blancs par la consommation des jours
  froids de l'archive (jours rouges ou blancs relevés, ou jours d'hiver), et
  non par la moyenne ;
- **toutes les options :** quand l'archive couvre moins d'une saison de chauffe,
  ne pas désigner de gagnant sur un an (pas de `cheapest`) et ne parler que des
  jours relevés ;
- **à défaut :** si le gagnant sur un an n'est pas le moins cher sur la
  période, le dire dans le texte (point 4).

## 4. Verdict des tarifs sans « sur un an » (constaté)

Les trois phrases de `text` :

- « Au tarif réglementé, votre option actuelle (%s) est la moins chère pour
  votre consommation. »
- « Au tarif réglementé, l'option %s serait la moins chère pour votre
  consommation. »
- « … vous aurait coûté environ %.0f € de moins sur un an. »

Seule la dernière dit qu'elle juge sur un an. Or le kiosque et la page web
montrent juste au-dessus les montants de la **période** (`period`). Quand le
gagnant sur un an n'est pas le moins cher sur la période, la phrase contredit
le tableau.

**Proposition.**
- Dire « sur un an » dans les deux premières phrases, par exemple :
  « Au tarif réglementé, votre option actuelle (Tempo) serait la moins chère
  sur un an, d'après votre consommation des 12 derniers jours. »
- Quand le moins cher sur la période diffère, l'écrire, par exemple :
  « Sur ces 12 jours, Heures creuses aurait coûté 27 € de moins. »
- Optionnel : ajouter `cheapestPeriod` à la réponse, pour que l'application
  n'ait rien à recalculer.

## Côté application (pour information)

LiXee-Assist prévoit pour la 1.1.7, sans rien recalculer :
- quand le gagnant sur un an diffère de celui de la période, afficher aussi
  les montants sur un an que la box donne déjà (`year`) ;
- dire que le verdict porte sur un an.

Le reste dépend des points 1 à 4.

## Pour vérifier

Données à demander au client, sans identifiants :
- le mode du Linky (65382_768) ;
- la réponse de `GET /api/energy/advice` ;
- `/api/delestage` (`minuteLoadPercent`), relevé plusieurs fois à 10 s
  d'écart.
