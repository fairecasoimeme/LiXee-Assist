## LiXee-Assist 1.1.8

### Nouveautés
- **Mode sombre** : hors du kiosque, l'application suit le réglage clair ou sombre du téléphone.
- **Gaz sur le graphe de consommation** : comme sur la page de la box, le gaz s'empile en kWh sur l'électricité (kiosque, TV et plein écran). Un compteur en Wh ou en kWh s'affiche directement ; en m³, il faut saisir sur la box le coefficient kWh de la facture (firmware v3.3 ou plus récent). Le total, le coût et le budget de l'électricité ne changent pas.
- **Appareils** : chaque tuile du kiosque dit ce que fait l'appareil, et une prise affiche « Allumé » ou « Éteint » (#30).

### Corrections
- **Graphe de consommation vide** : l'historique reçu était perdu quand une autre requête échouait au même moment, et n'était redemandé que dix minutes plus tard.
- **Coût du gaz** : pour un compteur en m³ avec le coefficient de la facture, le prix au kWh s'applique bien à la quantité convertie.
- **Consommation de fond** : chaque barre porte sa propre heure (#31).
- **Anciens Android** : thème Material à la place de l'ancien thème du système, et barre d'état lisible.

### Fichiers
- `lixee-assist-libre-1.1.8.apk` : la version libre (sans Firebase ni services Google), signée avec la clé habituelle. Le dépôt F-Droid LiXee la reprend automatiquement à la publication de cette version.
