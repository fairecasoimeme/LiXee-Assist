# LiXee-Box : retours sur l'énergie après la v3.3

Brief pour l'agent du firmware (dépôt **LiXee-Box**), écrit par la session
LiXee-Assist le 30/11/2026. Il vient de deux mails d'un utilisateur (triphasé,
contrat Tempo, 18 kVA), de la lecture du code **v3.3** sur GitHub et d'un essai
de l'application sur une box en **3.4**.

Comparé à la v3.3, `power_stats.cpp` et `energy_advice.cpp` sont identiques sur
la branche `lixee-box_v3.4` : les points ci-dessous valent donc aussi pour elle.

Chaque point dit s'il est **constaté** (dans le code ou à l'écran), **supposé**
ou **à décider**. Ne pas corriger un point supposé sans l'avoir vérifié.

| # | Sujet | État | Priorité |
|---|---|---|---|
| 1 | Pic par phase en historique triphasé | Supposé | Haute |
| 2 | Pics par phase d'avant la v3.3 | Constaté (code) | Haute |
| 3 | « Frôle souvent le maximum » | Constaté | Moyenne |
| 4 | Accise et CTA : HT ou TTC | Constaté | Haute |
| 5 | Abonnement non saisi | Supposé | Moyenne |
| 6 | `cutRisk` dans `?part=weather` | À décider | Moyenne |
| 7 | Pics par phase dans `/api/energy/advice` | À décider | Basse |
| 8 | Plancher relevé en pleine production | À vérifier | Basse |

## 1. Pic par phase en historique triphasé (supposé)

**Symptôme.** 7,6 kVA sur la phase la plus chargée, pour 6,0 kVA possibles
(18 kVA ÷ 3). L'utilisateur doute de la valeur. Son mode Linky n'est pas encore
confirmé ; le mode 2 est le plus probable.

**Code.** `power_stats_on_attribute()`, branche « Historique triphasé » : à
chaque attribut reçu, PAPP est répartie au prorata de IINST1..3, si les quatre
valeurs ont moins de `PS_PHASE_FRESH_MS` (60 s).

**Hypothèse.** PAPP et les intensités n'arrivent pas ensemble. Entre la
nouvelle PAPP et les nouvelles intensités, la hausse est répartie avec
l'**ancien** prorata : un four allumé sur la phase 2 compte un moment sur la
phase 1. La moyenne sur une minute peut en garder une trace.

**À faire.**
- Mesurer le décalage réel entre PAPP et IINST1..3 sur un ZLinky en mode 2.
- S'il est sensible : n'échantillonner les phases qu'une fois PAPP **et** les
  intensités renouvelées, ou borner chaque phase par son intensité (arrondie à
  l'ampère, donc `(IINST + 1) × tension`).
- Vérifier aussi le cas où une intensité inchangée n'est pas renvoyée en 60 s :
  la condition de fraîcheur supprimerait alors tous les échantillons par phase.

**Vérification.** Sur un enregistrement où un appareil s'allume sur une seule
phase, le pic des deux autres ne doit pas bouger.

## 2. Pics par phase d'avant la v3.3 (constaté)

Jusqu'à la v3.2, la phase valait `IINST × 200 VA` ; depuis la v3.3, une part de
PAPP. `powerStats.json` ne distingue pas les deux : `worst.phases`, `months` et
les tranches mêlent les deux calculs. Un pic de l'ancien calcul peut donc rester
affiché **90 jours**, et plus longtemps par mois.

**À décider**, pour les box en mode 2 uniquement :
- soit écarter les pics par phase antérieurs à la mise à jour ;
- soit les garder, avec un marqueur par jour et par mois, exposé dans
  `/api/power/summary`, pour que l'affichage puisse le dire.

Le total (voie 0) n'est pas concerné : il a toujours été PAPP.

## 3. « Frôle souvent le maximum » (constaté)

`subscription_json()` écrit « la consommation frôle souvent le maximum » dès que
`tight` est vrai. Or `tight` est vrai si la tranche 100 % est seulement
`monthly`, soit 2,5 % des jours : un ou deux jours par mois suffisent.

**À faire.** Garder la règle `tight`, mais nuancer le texte :
- 90 % ou 100 % chaque jour ou chaque semaine : « frôle souvent le maximum » ;
- sinon : « a parfois atteint le maximum ».

L'application le fait déjà dans son repli (`SubscriptionCheck.tightOften`).
L'idéal est d'ajouter `tightOften` (booléen) à `subscription`.

## 4. Accise et CTA : HT ou TTC (constaté)

`cost_of()` et l'export CSV ajoutent l'accise à chaque kWh et la CTA à
l'abonnement. Avec des prix TTC, l'accise (dans le kWh) et la CTA (dans
l'abonnement) sont donc **comptées deux fois**. L'aide ajoutée pour l'issue #114
(`app.js`, champs `cfg-tarifCSPE` et `cfg-tarifCTA`) ne dit pas quoi saisir, et
la même question y est restée sans réponse.

**À faire.**
- Dire dans l'aide de tous les champs de prix : « Si tu saisis des prix TTC,
  laisse l'accise et la CTA à 0. Elles ne servent qu'avec des prix hors taxes. »
- Vérifier ce que devient la **TVA** si l'utilisateur saisit des prix HT : je
  n'en ai pas vu dans ces deux calculs.
- Répondre sur l'issue #114 une fois l'aide publiée.

## 5. Abonnement non saisi (supposé)

Deux box montrent un écart entre « ton option » (grille réglementée) et les prix
saisis, proche de l'abonnement sur les mêmes 29 jours :

| Box | Écart | Abonnement sur 29 jours |
|---|---|---|
| 18 kVA Tempo (utilisateur) | ≈ 31 € | 29,36 € |
| 9 kVA Base (box d'essai) | 19,67 € | 19,06 € |

L'explication probable est un `tarifAbo` resté à 0, sa valeur par défaut.

**Proposition.** Si des prix du kWh sont saisis et que `tarifAbo` vaut 0,
l'afficher dans Config Énergie et sur la page Économies (« L'abonnement n'est
pas saisi : les coûts sont sous-estimés »), et exposer l'information dans
`/api/energy/advice`, par exemple `month.subscriptionMissing: true`.

## 6. `cutRisk` dans `?part=weather` (à décider)

Le risque de coupure n'arrive qu'avec la réponse complète, toutes les
10 minutes. L'application le garde 2 minutes, puis le **recalcule** depuis
`/api/delestage`, alors que la box doit être la seule source.

**Proposition.** Ajouter `cutRisk` à `?part=weather`, au même format. Le coût
doit rester faible (~0,1 s annoncé). L'application est à adapter ensuite.

## 7. Pics par phase dans `/api/energy/advice` (à décider)

L'application affiche maintenant une barre par phase, avec la date du pic, lue
dans `/api/power/summary` (`worst.phases[].va1m`, puis `months[].phases[]`).
Pour que la page web montre la même chose, ajouter à `subscription`, en triphasé
seulement :

```jsonc
"phases": [
  { "phase": 1, "va": 7600, "at": "2026-11-24" },   // jour, ou mois « 2026-01 »
  { "phase": 2, "va": 3100, "at": "2026-11-20" },
  { "phase": 3, "va": 4500, "at": "2026-01" }
]
```

Ne pas changer le format de `/api/power/summary` : l'application le lit.

## 8. Plancher relevé en pleine production (à vérifier)

Box en mode 0 avec un compteur de production séparé : `baseLoad` donne **358 W,
de 13 h à 14 h**, quand les panneaux produisent. `base_load()` n'écarte les
heures de production qu'en mode 5 ou 7, ce qui est **voulu** : en vente totale,
le Linky de consommation voit toute la maison.

Ce n'est donc pas forcément un défaut. À vérifier sur plusieurs jours : si le
soutirage baisse chaque fois que la production monte, cette installation
autoconsomme, et le mode du Linky ne suffit pas à le savoir.

## Ce que l'application fait déjà

Rien à changer côté box pour ces points, corrigés dans LiXee-Assist :
- jauges en historique triphasé : même répartition que `read_live()` ;
- détection de `/api/energy/advice` : 10 s d'attente, nouvel essai chaque heure ;
- montant aux prix saisis : sur le même nombre de jours que `tariffs.days` quand
  l'historique le permet ;
- heures à 0 Wh ignorées, comme `base_load()`.

**Temps de réponse à surveiller.** La première réponse complète calcule la
comparaison des tarifs, qui lit jusqu'à 31 fichiers d'archive. Mesurer ce temps
sans cache : au-delà de 10 s, l'application retombe sur ses propres calculs.

## Données à attendre de l'utilisateur

Demandées par mail : `/api/power/summary`, le mode Linky, la date du passage en
v3.3 et la version de l'application. La **date du pic** de la phase tranchera
entre les points 1 et 2 : avant la mise à jour, c'est l'ancien calcul.
