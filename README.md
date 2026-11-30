# Blablabla

Dictée vocale pour Mac, rapide et légère, entièrement sur votre Mac : la transcription
utilise le moteur de reconnaissance vocale d'Apple sur l'appareil (SpeechAnalyzer). Ni la
voix ni le texte ne quittent la machine.

1. **⌃⌥⇧Espace** (modifiable) : une pastille Liquid Glass apparaît en bas de l'écran et
   sa forme d'onde suit votre voix.
2. **↩︎** insère le texte dans l'app où vous écriviez, sans jamais rien envoyer ni valider.
   **⎋** annule.
3. Garder le raccourci enfoncé et le relâcher insère aussi (mode talkie-walkie).

Le menu de la barre des menus garde l'historique des dictées (texte seulement, jamais
l'audio) : un clic recopie une dictée. On peut aussi y ajouter des mots personnalisés
(noms propres, jargon, sigles) pour que la dictée les reconnaisse mieux.

**Prérequis :** Mac sous macOS 27 ou plus récent. Autorisations Micro et Accessibilité
(l'app explique et ouvre les bons Réglages au premier lancement).

## Compiler

    ./bundle.sh
    open build/Blablabla.app

`bundle.sh` compile en release avec SwiftPM (les Command Line Tools suffisent, Xcode
n'est pas nécessaire) et assemble `build/Blablabla.app`. Il signe avec l'identité
« Blablabla Dev » si elle est dans le trousseau, sinon en ad hoc : macOS redemande alors
les autorisations à chaque compilation. `BLABLABLA_SIGN_IDENTITY` choisit une autre
identité.

Écrit en Swift 6.4 en mode de langage Swift 6 (concurrence vérifiée par le compilateur),
SwiftUI et AppKit, sans aucune dépendance. Journal : `~/Library/Logs/Blablabla.log`.
Historique et mots : `~/Library/Application Support/Blablabla/`.

## Licence

MIT. Par Level UP Solutions.
