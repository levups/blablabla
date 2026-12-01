# Changements

## 1.3.0 — 1er décembre 2026

- **Pastille et historique plus lisibles** : verre plus sombre et texte blanc, en mode clair comme en mode sombre, quel que soit le fond.
- **Une onde en grand, le texte en sous-titre** : la pastille ne montre plus que l'onde, qui en occupe toute la hauteur. Le texte s'écrit sur une ligne au-dessus, sur fond sombre : les mots arrivent à droite et s'effacent à gauche, sans sauts de ligne. Le sous-titre disparaît quelques secondes après le dernier mot. Désactivable dans les réglages.

## 1.2.0 — 1er décembre 2026

- **L'historique au clavier** : ⌃⌥⇧H (réglable, désactivable) ouvre un panneau au-dessus de l'app en cours. On tape pour chercher, ↑↓ pour choisir, ↩︎ colle la dictée là où était le curseur, ⌘↩︎ la copie, ⌘⌫ la supprime, ⇧⌘⌫ efface tout l'historique.
- **« Coller la dernière dictée »** dans le menu, pour rattraper un collage dans le mauvais champ.
- **⎋ ne perd plus rien** : une dictée annulée (au moins trois mots) va dans l'historique, marquée « Annulée », sans être insérée.
- **Statistiques** dans l'historique : dictées, mots, et le temps gagné par rapport à une frappe à 40 mots par minute.
- **Réduire les animations** (Accessibilité) : la pastille apparaît en fondu et les caractères sans flou. En mode économie d'énergie, le texte s'affiche à 30 images par seconde.
- **Moins de calcul pendant une dictée** : le texte n'est redessiné que pendant qu'il s'écrit, le halo et le liseré tournent à 30 images par seconde, les lignes cachées ne sont plus dessinées.
- **App deux fois plus légère** : 856 Ko au lieu de 1,4 Mo.
- **Les mots personnalisés marchent vraiment.** Mesure à l'appui, le moteur de macOS ignore la liste qu'on lui donne. Blablabla corrige donc lui-même le texte final : un mot mal compris, absent du dictionnaire et très proche d'un de vos mots, est remplacé (« Graffana » devient « Grafana », « bla-bla-bla » devient « Blablabla », « github » devient « GitHub »). Un vrai mot n'est jamais touché (« commis » reste « commis »).
- **Remplacements** dans la liste des mots : « entendu => écrit », par exemple « poule request => pull request ».
- **Son de départ plus doux** : un ronronnement bref, joué une fois le micro ouvert (le « pop » d'avant bégayait pendant l'ouverture du micro). Il signale qu'on peut parler.
- **Majuscule selon le contexte** : dicté en milieu de phrase, « Il faut » devient « il faut ». Seulement pour les mots courants, jamais pour un nom propre.

## 1.1.0 — 1er décembre 2026

- **Mise à jour intégrée vérifiée par l'app elle-même** : elle télécharge l'archive, contrôle sa somme SHA-256 et la signature avec la clé de Blablabla avant de remplacer quoi que ce soit, au lieu d'exécuter le script d'installation téléchargé.
- **↩︎ n'envoie jamais rien**, même avec une touche de modification : pendant une dictée, ⇧↩︎, ⌘↩︎, ⌥↩︎ et ⌃↩︎ insèrent aussi, au lieu de passer à l'app (où ils pouvaient envoyer un message).
- **Espace automatique** : dicté juste après un mot ou un point, le texte arrive précédé de l'espace qui manquait. Pas d'espace en début de champ, après une espace, une apostrophe, une parenthèse ou un guillemet ouvrants.
- **Langue de dictée** au choix dans les réglages, parmi les langues que macOS transcrit sur l'appareil (français par défaut). macOS télécharge le modèle d'une nouvelle langue au besoin.
- **Sons discrets** au début d'une dictée et à l'insertion, désactivables.
- **Historique** limité aux 2 000 dernières dictées.
- **Animations plus vives** : la pastille s'ouvre en 0,3 s, le texte s'écrit en 0,4 s.

## 1.0.0 — 1er décembre 2026

Première version publique.

- **Dictée sur le Mac** avec le moteur de reconnaissance vocale de macOS 27 : ni la voix ni le
  texte ne quittent la machine. Le micro s'ouvre en 40 ms, le texte final est prêt environ
  60 ms après ↩︎.
- **⌃⌥⇧Espace** pour dicter (raccourci modifiable dans les réglages), **↩︎** insère dans l'app
  où vous écriviez sans jamais rien envoyer, **⎋** annule. Garder le raccourci enfoncé puis
  le relâcher insère aussi.
- **Pastille Liquid Glass** en bas de l'écran : forme d'onde qui suit la voix, texte qui
  s'écrit caractère par caractère au rythme de l'écran (120 Hz sur ProMotion).
- **Insertion** par le presse-papiers, qui retrouve son contenu d'avant une fois le texte
  collé. Sans l'autorisation Accessibilité, le texte reste copié et Blablabla le dit.
- **Historique** dans la barre des menus et dans sa fenêtre (recherche, copie, suppression),
  texte seulement.
- **Mots personnalisés** pour le jargon, les noms propres et les sigles.
- **Premier lancement guidé** : autorisations Micro et Accessibilité, téléchargement du modèle
  de dictée, ouverture à la connexion.
- **Changement de micro** en pleine dictée (AirPods, micro USB) sans perdre la dictée.
- **Mises à jour** : Blablabla signale une nouvelle version et l'installe sur demande. Toutes
  les versions sont signées avec la même clé : macOS garde les autorisations.
