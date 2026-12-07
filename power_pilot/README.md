# PowerPilot (macOS)

PowerPilot vit dans la barre de menus. Il surveille la batterie et les ressources du Mac, et propose des réglages quand quelque chose consomme trop.

## Compiler

```bash
./build.sh            # → build/PowerPilot.app
./build.sh --install  # copie aussi dans /Applications (nécessaire pour « Ouvrir au démarrage »)
```

Il faut macOS 13 ou plus récent et les Xcode Command Line Tools, rien d'autre.
`build/PowerPilot.app/Contents/MacOS/PowerPilot --open Performance` lance l'app avec cet onglet déjà ouvert.

## Onglets

### Batterie

Niveau, état et temps restant, consommation du Mac en watts, santé (capacité actuelle comparée à la capacité d'origine), nombre de cycles, chargeur branché et courbe de la session. Un bouton active ou désactive le mode économie d'énergie.

### Performance

CPU, mémoire, pression mémoire, swap, espace disque et état thermique. Les processus qui consomment le plus de CPU et de mémoire sont listés avec un bouton pour les quitter, qui ne marche que sur tes propres processus.

### Optimiser

Les recommandations sont recalculées toutes les 5 secondes. L'onglet signale :

- une pression mémoire élevée ou beaucoup de swap, avec les apps qui prennent le plus de mémoire ;
- les apps qui empêchent la mise en veille depuis plus d'une heure (ce que montre `pmset -g assertions`) ;
- un processus bloqué à fond sur le CPU ;
- une batterie faible sans mode économie activé ;
- la surchauffe, un disque presque plein, une batterie sous 80 % de sa capacité d'origine, ou un Mac pas redémarré depuis 7 jours ;
- un Mac qui reste branché à 100 %, pour lequel la limite de charge à 80 % vaut le coup.

### Notifications

PowerPilot te prévient à 80 % pour débrancher et à 20 % pour brancher (les deux seuils se règlent), et quand une app dépasse 80 % de CPU pendant une minute alors que le Mac est sur batterie.

## À savoir

- Le mode économie d'énergie et la purge mémoire passent par `pmset` et `purge`, qui demandent le mot de passe administrateur à chaque fois.
- PowerPilot ne bloque pas la charge à un niveau donné, car il faudrait écrire dans le SMC en root. Sur Apple silicon, la recharge optimisée et la limite de charge de Réglages › Batterie font ce travail.
- Les données viennent d'IOKit (`AppleSmartBattery` et les assertions d'alimentation), de `host_statistics` et de `ps`. L'app ne se connecte jamais au réseau.
