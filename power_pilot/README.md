# PowerPilot (macOS)

App de barre de menus pour gérer la batterie et optimiser les performances du Mac.

## Compiler

```bash
./build.sh            # → build/PowerPilot.app
./build.sh --install  # copie aussi dans /Applications (nécessaire pour « Ouvrir au démarrage »)
```

Il suffit des Xcode Command Line Tools. Nécessite macOS 13 ou plus récent.
`build/PowerPilot.app/Contents/MacOS/PowerPilot --open Performance` ouvre directement un onglet.

## Fonctions

**Batterie** : niveau, état, temps restant, consommation du Mac en watts, santé (capacité actuelle / d'origine), cycles, chargeur, historique de la session. Bouton pour activer ou désactiver le mode économie d'énergie.

**Performance** : CPU, mémoire, pression mémoire, swap, disque, état thermique. Liste des processus qui consomment le plus de CPU et de mémoire, avec un bouton pour les quitter (seulement tes processus, pas ceux du système).

**Optimiser** : recommandations calculées en direct :
- pression mémoire élevée ou swap important, avec les apps responsables ;
- apps qui empêchent la mise en veille depuis plus d'une heure (comme `pmset -g assertions`) ;
- processus bloqué à fond sur le CPU ;
- mode économie conseillé quand la batterie est faible ;
- surchauffe, disque presque plein, batterie usée (< 80 %), Mac non redémarré depuis 7 jours ;
- limite de charge à 80 % si le Mac reste souvent branché à 100 %.

**Notifications** : seuil haut (80 % par défaut, pour débrancher), seuil bas (20 %, pour brancher), app qui vide la batterie (> 80 % CPU pendant 1 minute sur batterie).

## Notes

- Le mode économie d'énergie et la purge mémoire passent par `pmset` / `purge` et demandent le mot de passe administrateur à chaque fois.
- L'app ne force pas de limite de charge matérielle : il faudrait écrire dans le SMC en root. Sur Apple silicon, utilise plutôt la recharge optimisée ou la limite de charge dans Réglages › Batterie.
- Les données viennent d'IOKit (`AppleSmartBattery`, assertions d'alimentation), de `host_statistics` et de `ps`. Aucun accès réseau.
