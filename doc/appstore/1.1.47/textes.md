# LiXee-Assist 1.1.47 (50) : nouveautés App Store

Depuis la dernière version envoyée sur l'App Store, la 1.1.46. Regroupe les
notes des versions Android 1.1.5 à 1.1.7 (`doc/playstore/1.1.5` à `1.1.7`),
classées par thème et sans ce qui ne concerne qu'Android.

L'IPA se compile avec `--build-name=1.1.47 --build-number=50` :
`pubspec.yaml` garde la numérotation Android.

## Nouveautés de cette version (4 000 caractères)

```
Le kiosque s'enrichit, et la LiXee-Box prend la main sur les calculs.

KIOSQUE
• Historique par jour, semaine, mois ou année, avec les températures et l'usage des prises.
• Valeurs des appareils IP (météo, EcoWatt, borne de recharge…), signal EcoWatt et surplus solaire.
• Libellés des graphes et âge du relevé plus lisibles.
• Les textes du kiosque vous vouvoient.

ÉCONOMIES ET TARIFS
• Avec une LiXee-Box en v3.3 ou plus, les conseils et la comparaison des tarifs sont calculés par la box : l'application, la page web de la box et MQTT affichent les mêmes chiffres.
• Avec une box en v3.4, l'abonnement est jugé comme le Linky coupe, et le délestage fonctionne par paliers.
• Le plus fort appel de puissance, mois par mois.
• Comparaison des tarifs : on sait quand le verdict porte sur un an et diffère des jours affichés.

CORRECTIONS
• L'export CSV de l'historique de la box fonctionne dans l'application.
• Accès à distance : l'activation du tunnel avec le code d'activation ne bloque plus sur « CSRF check failed ».
• Triphasé : la puissance de chaque phase est corrigée en mode historique, et une phase sans pic connu reste affichée.
• Consommation de fond : la dernière heure, encore incomplète sur la box, ne fausse plus le calcul, et l'heure la plus calme ne tombe plus sur une heure non relevée.
• Renommer une box .local ne bloque plus les widgets, le kiosque ni les notifications.
```

## Texte promotionnel (170 caractères)

Inchangé depuis la 1.1.46 — à garder, ou à remplacer par :

```
Le kiosque affiche désormais votre historique, vos appareils IP et le signal EcoWatt. Avec une box en v3.3, les conseils viennent de la box elle-même.
```

## Captures d'écran

Celles de la 1.1.46 (`doc/appstore/1.1.46/`) restent justes, sauf le
vouvoiement du kiosque : `iphone/03-economies.png` et les vues Énergie
peuvent être refaites.
