# LiXee-Box : talon, consommation de fond et pics par phase (v3.5)

Brief pour l'agent du firmware (dépôt **LiXee-Box**), écrit par la session
LiXee-Assist le 17/12/2026. Il vient de quatre captures du même client que
`retours-v3.5-risque-tarifs.md` (box LIXEEBOX-9548, triphasé 18 kVA, Tempo,
Linky probablement en historique triphasé). Le code lu est celui de la branche
`lixee-box_v3.5` au commit `e75143c` (16/12/2026). Aucune donnée de sa box.

Chaque point dit s'il est **constaté** (dans le code ou à l'écran), **supposé**
ou **à décider**. Ne pas corriger un point supposé sans l'avoir vérifié.

| # | Sujet | État | Priorité |
|---|---|---|---|
| 1 | Talon : la dernière heure complète paraît la plus calme | Constaté (écran), cause supposée | Haute |
| 2 | « Consommation de fond » de l'historique ≠ « Talon » du graphe | Constaté (code) | Moyenne |
| 3 | Pics par phase : une phase manque, les autres paraissent trop bas | Constaté (écran), cause supposée | Haute |
| 4 | Suite de `retours-v3.5-risque-tarifs.md` | État des lieux | — |

## 1. Talon : la dernière heure complète paraît la plus calme

**Symptôme (capture du kiosque, 20:20).** « Ce qui ne s'arrête jamais chez
vous : 437 W ». L'heure retenue, en vert, est la dernière barre du graphe :
19 h – 20 h. Les autres heures sont toutes autour de 900 W et plus.
L'historique de la box donne, lui, un talon d'environ 0,9 kWh.

**Code.** `base_load()` (`energy_advice.cpp`) parcourt `ago = 1 … 23` avec
`es_hour_slot()`. Pour `ago = 1`, c'est l'heure qui vient de se terminer. Elle
est censée être complète.

**Cause supposée.** Juste après le changement d'heure, le créneau de l'heure
précédente n'a pas encore reçu toute son énergie. Par exemple, l'index qui le
clôt arrive plus tard, ou l'énergie est rangée dans l'heure du relevé. Elle
paraît alors la plus calme. À vérifier en relevant `/api/energy/advice`
(`baseLoad.hours`) à hh:05, hh:20 et hh:50.

**Proposition.**
- Commencer `base_load()` à `ago = 2` : la dernière heure ne compte pas.
- Ou ne retenir une heure que si son créneau est clos.

**Côté application (1.1.7).** Quand l'heure choisie par la box est la dernière
de `baseLoad.hours`, l'application cherche l'heure la plus calme parmi les
autres, avec les mêmes règles (heures sans production en mode 5 ou 7). Elle
recalcule alors les watts, le coût par an au prorata, et la phrase. Une box
corrigée ne choisira plus cette heure, et l'application rendra sa réponse
telle quelle.

## 2. « Consommation de fond » ≠ « Talon » (constaté dans le code)

**Symptôme (page Historique, vue Heure, 15/12).** Le graphe affiche
« Talon : 0,909 kWh ». La carte « Consommation de fond » affiche « 1 407 W »,
avec « Plus faible heure de la nuit (0 h – 6 h) ». Le client pense que la
valeur est fausse et que l'heure ne change jamais.

**Code (`web_src/js/page_history.js`).**
- `refLines()` : le talon est le créneau complet le plus faible de toute la
  période, créneau en cours exclu.
- Carte « Consommation de fond » (vers la ligne 963) : c'est la moyenne,
  jour par jour, de l'heure la plus faible entre 0 h et 6 h. Le sous-titre
  est fixe.

Deux définitions pour une même idée. Ce jour-là, la nuit de 0 h à 6 h est
chargée (le ballon, le chauffage en heures creuses), et l'heure la plus calme
est en journée.

**Proposition.**
- Calculer la carte comme le talon : heure complète la plus faible de toute la
  période (moyenne des minima quotidiens sur plusieurs jours).
- Donner l'heure réelle dans le sous-titre, par exemple « Plus faible heure :
  14 h – 15 h ».
- Prendre la même définition que `baseLoad` de `/api/energy/advice`, pour que
  la page, le kiosque et MQTT disent la même chose.

## 3. Pics par phase : une phase manque, les autres paraissent trop bas

**Symptôme (kiosque, carte Abonnement, 22:48).**
- « Phase 1 : 0,8 kVA · le 14/12/2026 » et « Phase 2 : 0,8 kVA · le
  14/12/2026 ».
- Pas de phase 3 : `subscription.phases` ne la donne pas, ou sans `va`.
- La barre de décembre (plus fort appel de la phase la plus chargée) est
  presque nulle.
- Pourtant, le pic instantané est de 14,7 kVA, et le kiosque montrait
  2 600 VA sur la phase 2 en continu le 09/12.

0,8 kVA sur la phase la plus chargée est impossible pour ce foyer.

**Cause supposée (liée au point 2 de `retours-v3.5-risque-tarifs.md`).** En
historique triphasé, `power_stats_on_attribute()` n'échantillonne les phases
qu'à l'arrivée des intensités, et seulement si PAPP et IINST1..3 ont moins de
90 s. Une intensité stable est peut-être reportée rarement. Les phases reçoivent
alors peu d'échantillons, ou aucun (phase 3). Le filtre du Linky (`lk_*`),
qui demande `PS_LK_WARM_S` = 300 s de mesures suivies, ne chauffe presque
jamais. Les `vaLk` relevés sont donc trop bas, ou absents.

**À vérifier.**
- Fréquence réelle des IINST1..3 d'un ZLinky en mode 2.
- Nombre d'échantillons par phase et par minute.
- `lkWarmS` des trois voies.

**Proposition.**
- En mode 2, échantillonner chaque phase à chaque PAPP avec les dernières
  intensités connues, en tolérant des intensités plus anciennes (elles
  bougent peu).
- Toujours rendre les trois phases dans `subscription.phases`, avec
  `"va": null` quand rien n'est mesuré.

**Côté application (1.1.7).** Une phase absente n'est plus cachée : la
carte affiche « Phase 3 : pas encore de pic mesuré ».

### 3 bis. Conséquence : « encore 6 jours avec le nouveau calcul » ne bouge plus

**Symptôme (même client, signalé le 17/12).** Depuis plusieurs jours, la carte
Abonnement affiche toujours le texte de la box : « Les mesures d'avant la mise
à jour surestimaient vos plus forts appels : encore 6 jours avec le nouveau
calcul pour juger l'abonnement. » Le compte à rebours ne descend pas. La
capture montre encore « Phase 1 : 0,8 kVA · le 14/12 », « Phase 2 : 0,8 kVA ·
le 14/12 », pas de phase 3.

**Cause, d'après le code de `lixee-box_v3.5`.**
- `subscription_json()` (energy_advice.cpp) : `pending = known_obs < 7 && …`.
  Le texte écrit `7 - known_obs`. « Encore 6 jours » veut dire
  `known_obs = 1`.
- `known_obs` est le plus grand `observedDays` de `frequency`. Ce bloc est
  rempli par `freq_json(root, "frequency", false)` (power_stats.cpp).
- Dans `freq_json`, un jour ne compte que s'il est « connu ». Il faut qu'au
  moins une phase ait `day_linky(d, c) >= 0`.
- En historique triphasé, `day_linky()` rend `d->ch[c].vaLk`. Cette valeur
  reste à -1 tant que le filtre du Linky de la phase n'a rien donné, c'est-à-dire
  tant que `lkPending` n'a jamais été > 0 après `PS_LK_WARM_S`.
- Le filtre par phase est nourri par `lk_feed()`. Celui-ci n'est appelé que si
  IINST1..3 ont moins de `PS_HIST_SHARE_MS`. La série est rompue au-delà de
  `PS_MAX_GAP_MS` sans échantillon, et la chauffe de 300 s repart de zéro.

Si les intensités arrivent rarement (point 3), le filtre ne chauffe presque
jamais. Les jours restent « inconnus » et `known_obs` reste à 1, quel que
soit le nombre de jours écoulés depuis la mise à jour. Le verdict reste
suspendu indéfiniment, sans verdict ni conseil de baisse.

**À vérifier.** Dans `/api/power/summary` de cette box :
`frequency.*.observedDays` (attendu : 1), `frequencyAll.*.observedDays`,
et, pour chaque jour depuis la mise à jour, `vaLinky` par phase et
`measuredMin`.

**Proposition.**
- Corriger d'abord l'alimentation du filtre par phase (point 3).
- Ne pas faire dépendre le compte des jours du seul filtre. Un jour créé avec
  le calcul actuel (`pc == PS_PHASE_CALC`) et observé au moins
  `PS_OBSERVED_MIN` minutes devrait compter dans `observedDays`. Pour le
  juger, prendre `vaLk` s'il existe, sinon `va1m` de ce même jour : déjà
  mesuré avec le calcul v2, il n'est pas surestimé comme celui des anciens
  jours.
- Borner l'attente. Après 7 jours depuis la mise à jour sans 7 jours
  connus, ne plus annoncer « encore N jours ». Le texte pourrait dire que la
  box ne parvient pas à mesurer les pics par phase.

**Côté application.** Rien à corriger : le kiosque affiche le texte et
`pending` tels que la box les rend.

## 4. Suite de `retours-v3.5-risque-tarifs.md`

Ce que la branche `lixee-box_v3.5` a déjà repris, d'après le code :
- **Point 1 (risque de coupure qui change de calcul) :** `cut_risk()` passe
  par `power_stats_cut_detail()` et donne `phase`, `phases` et `pct`. Semble
  traité.
- **Point 4 (verdict sans « sur un an ») :** traité. Le texte dit « sur un
  an, d'après votre consommation des N derniers jours » et ajoute l'écart sur
  la période. `cheapestPeriod` est rendu. L'application n'ajoute plus sa
  propre ligne quand ce champ est présent.

Toujours ouverts :
- **Point 2 (74 % au lieu de 44 %) :** à revoir avec le point 3 ci-dessus.
- **Point 3 (année à consommation constante) :** `ey = avg * 365 * …` est
  inchangé. Les jours rouges comptent toujours à la consommation moyenne.

## Côté application : export CSV (pour information)

« Export CSV » de la page Historique échouait dans LiXee-Assist : « No host
specified in URI blob:… ». C'était un défaut de l'application, corrigé dans
la 1.1.7. Elle lit maintenant le contenu du lien `blob:` dans la page. Comme
la page révoque le lien une seconde après le clic, l'application retarde
cette révocation d'une minute.

Rien à changer côté box. Garder seulement un nom de fichier dans
`a.download`, que l'application reprend.
