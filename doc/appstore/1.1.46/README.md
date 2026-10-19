# LiXee-Assist 1.1.46 : fiche App Store

Textes dans `textes.md`. Captures prises sur simulateur, avec deux box
réelles, barre d'état figée à 09:41 (`xcrun simctl status_bar … override`).

## Captures iPhone (1320 × 2868, 6,9 pouces — iPhone 17 Pro Max)

Apple en accepte dix au maximum ; en choisir dans cet ordre.

| Fichier | Légende |
|---|---|
| `iphone/09-widget-accueil.png` | Le widget sur l'écran d'accueil : puissance, énergie, coût |
| `iphone/01-energie.png` | La consommation en direct, l'injection solaire, le risque de coupure |
| `iphone/02-graphe-detail.png` | Chaque heure en détail, comparée à l'heure habituelle |
| `iphone/03-economies.png` | Les économies calculées sur les vraies données de la maison |
| `iphone/04-comparaison-tarifs.png` | Base, Heures creuses ou Tempo : quel tarif coûte le moins |
| `iphone/05-appareils.png` | Volets, capteurs et prises Zigbee |
| `iphone/06-thermostat.png` | Consigne et mode de chaque zone |
| `iphone/07-modes-affichage.png` | Mode normal ou kiosque, au choix |
| `iphone/08-mes-box.png` | Les box, en local ou par le tunnel |

## Captures iPhone 6,5 pouces (1284 × 2778, dossier `iphone-6.5/`)

Mêmes captures, pour la rubrique « iPhone 6,5 pouces » qu'App Store Connect
propose souvent en premier : elle refuse le 1320 × 2868. Redimensionnées à
la largeur puis rognées de 6 pixels en haut et en bas, les ratios différant
de 0,4 % — sans déformation.

## Captures iPhone à Dynamic Island, écran moyen (`iphone-6.3/`, `iphone-6.1/`)

La rubrique « iPhone avec Dynamic Island (écran moyen) » couvre les 6,1 et
6,3 pouces : 1206 × 2622 dans `iphone-6.3/` (iPhone 17, 17 Pro), 1179 × 2556
dans `iphone-6.1/` (iPhone 16). Mêmes captures, mises à l'échelle puis
rognées au centre — quelques pixels au plus, sans déformation.

Toutes les captures sont sans canal alpha, qu'Apple refuse.

## Captures iPad (2064 × 2752, 13 pouces — iPad Pro 13")

| Fichier | Légende |
|---|---|
| `ipad/01-kiosque-energie.png` | Le kiosque sur une tablette : tout l'écran pour l'énergie |
| `ipad/02-kiosque-economies.png` | Budget du mois et consommation plancher |
| `ipad/03-kiosque-appareils.png` | Les appareils de la maison, en grand |

Les captures iPad sont en plein écran (barre d'état masquée) : c'est le
réglage attendu d'un écran mural.

## À refaire avant publication

Les box s'appellent « test » et « test2 ». Pour la fiche publique, rejouer
les captures avec des noms parlants (« Maison », « Garage »).
