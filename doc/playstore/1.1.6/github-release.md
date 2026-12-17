## LiXee-Assist 1.1.6

### Nouveautés du kiosque
- **Historique** : depuis la vue Énergie, un jour, une semaine, un mois ou une année, en kWh ou en euros, comparé à la période précédente, avec les sous-compteurs, l'injection, les températures et l'usage des prises suivies.
- **Appareils IP** (météo, EcoWatt, Freebox, présence, borne de recharge) : leurs valeurs s'affichent en clair, sans mode développeur sur la box.
- **Températures** : les courbes s'ajoutent au graphe heure par heure et à l'historique.
- **Température extérieure et signal EcoWatt** dans le bandeau du haut.
- **Surplus solaire** : les charges pilotées, la borne et l'énergie du jour, sans rien commander depuis le kiosque.
- **Vouvoiement** : les textes du kiosque vous vouvoient, comme ceux de la box et du reste de l'application.

### Avec une LiXee-Box en v3.4
- **Abonnement jugé comme le Linky coupe** : le pic est mesuré avec le filtre du compteur, et la jauge va jusqu'à la coupure (1,3 fois l'abonnement). En triphasé, la même règle s'applique à chaque phase. Les mois d'avant la mise à jour de la box, surestimés, sont en gris et ne suffisent jamais à déclarer l'abonnement juste.
- **Délestage par paliers** : la carte « Protection anti-coupure » montre ce qui déclenche la box, les paliers dans l'ordre (prises, borne, routeur solaire, thermostats), ceux qui sont appliqués, et le bilan du mois. Avec le déclenchement Linky, une jauge dit où l'on en est de la coupure.
- **Risque de coupure** relu chaque minute auprès de la box.
- **Abonnement non saisi** dans la box : l'application prévient que les coûts sont sous-estimés.

### Corrections
- **Triphasé, mode historique** : la phase 1 affichait toute la puissance et les autres 0. La puissance totale est maintenant répartie selon le courant de chaque phase.
- **Box renommée** : une box en `.local` était cherchée sous son nom dans l'application, ce qui bloquait les widgets, le kiosque et les notifications.
- **Comparaison des tarifs** : le montant aux prix saisis dans la box porte sur le même nombre de jours que les tarifs comparés, quand c'est possible.
- **Budget** : « déjà dépassé » et « bientôt dépassé » ne se confondent plus, et rien n'est prévu le premier jour du mois.
- **Box v3.3 lente à répondre** : elle n'est plus prise pour une box plus ancienne.
- **Onglets** : un appui pouvait s'arrêter sur l'onglet précédent.
- **Plein écran** rétabli après la fermeture du clavier.

### Fichiers
- `lixee-assist-libre-1.1.6.apk` : la version libre (sans Firebase ni services Google), signée avec la clé habituelle. Le dépôt F-Droid LiXee la reprend automatiquement à la publication de cette version.
