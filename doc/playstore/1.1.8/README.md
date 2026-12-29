# LiXee-Assist 1.1.8 (51) : notes de version Play Store

## Notes de version (fr-FR, 500 caractères max)

Depuis la dernière version publiée, la 1.1.7 (50).

```
• Mode sombre : l'application suit le réglage du téléphone.
• Gaz en kWh sur le graphe de consommation, avec l'électricité (compteur en kWh, ou coefficient de la facture saisi sur la box).
• Le graphe ne reste plus vide après un échec passager.
• Appareils : chaque tuile dit ce que fait l'appareil, « Allumé » ou « Éteint ».
• Consommation de fond : la bonne heure sous chaque barre.
• Barre d'état lisible sur les anciens Android.
```

## Release notes (en-US)

```
• Dark mode: the app follows the phone's setting.
• Gas in kWh on the consumption chart, with electricity (meter in kWh, or the bill's coefficient set on the box).
• The chart no longer stays empty after a passing failure.
• Devices: each tile says what the device is doing, on or off.
• Base load: the right hour under each bar.
• Readable status bar on older Android versions.
```

## Captures d'écran

Rien d'obligatoire pour cette version. Une capture du mode sombre peut s'ajouter.

## Remarques

- **Essais réels** : tuiles des appareils, heure sous les barres de la consommation de fond et barre d'état vérifiées sur un Honor 6X (Android 7, boxes flo, llupia et papa). Avec la 1.1.8 (51) installée, les graphes de llupia et de canohes gardent leurs 24 heures en passant plusieurs fois de l'une à l'autre.
- **Vérifié sur émulateur seulement** (Android 16) : le mode sombre, sur l'accueil, le menu, l'ajout d'un appareil, « WiFi requis », les modes d'affichage et « À propos ».
- **Pas encore essayé sur du matériel réel** : le gaz sur le graphe, couvert par des tests (le compteur de canohes n'a aucun relevé) ; l'historique quand une requête échoue, reproduit en test seulement ; le mode sombre sur un vrai téléphone, sur le reste de l'appairage et sur iPhone ; les tuiles des fils pilotes, des sous-compteurs et d'une prise allumée.
- **Gaz en m³** : il faut le coefficient kWh de la facture, saisi sur la box (firmware v3.3 ou plus récent). Sans lui, le gaz garde sa seule tuile.
