## LiXee-Assist 1.1.7

### Corrections
- **Export CSV de l'historique** : le bouton « Export CSV » de la page Historique de la box échouait dans l'application (« No host specified in URI blob:… »). Le fichier est maintenant lu dans la page et proposé à l'enregistrement sous le nom donné par la box.
- **Comparaison des tarifs** : avec une box en v3.4, quand l'option jugée la moins chère sur un an n'est pas la moins chère sur les jours affichés, la carte le dit, avec les montants sur un an. Avec une box en v3.5, c'est la phrase de la box qui le dit, sans répétition.
- **Consommation de fond** : quand la box retient sa dernière heure, encore incomplète dans son archive, l'application prend l'heure la plus calme parmi les autres.
- **Triphasé** : une phase dont la box ne connaît encore aucun pic s'affiche (« pas encore de pic mesuré ») au lieu de disparaître.
- **Kiosque** : le libellé « Votre abonnement » n'est plus barré par sa ligne, chaque libellé du graphe reste au-dessus de sa ligne, et « Relevé à l'instant » n'est plus coupé quand une alerte est dépliée.

### Fichiers
- `lixee-assist-libre-1.1.7.apk` : la version libre (sans Firebase ni services Google), signée avec la clé habituelle. Le dépôt F-Droid LiXee la reprend automatiquement à la publication de cette version.
