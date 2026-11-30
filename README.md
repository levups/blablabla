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

## Pourquoi c'est si léger

Blablabla n'embarque aucun modèle de reconnaissance vocale : il utilise celui de macOS 27,
déjà présent sur le Mac et partagé avec le système. Résultat :

- **Environ 1 Mo** pour l'app, environ 70 Mo de mémoire, aucune dépendance. Les apps
  qui embarquent Whisper ou Parakeet pèsent des centaines de Mo, voire des Go.
- **Un très bon modèle.** Sur une même phrase dictée lors d'un essai, la dictée intégrée
  de macOS a écrit « poêle Quest », « GT » et « commis » ; Blablabla a écrit « poule
  request », « GitHub », « commit » et « meeting ». Un seul essai, pas un banc de test ;
  les mots personnalisés aident pour le jargon qui résiste.
- **Quasi instantané.** Le texte final est prêt environ 50 à 70 ms après ↩︎ ; le micro
  s'ouvre en 40 ms.
- **Rien à installer ni à mettre à jour** côté modèle : Apple l'améliore avec macOS.

Blablabla vise macOS 27 pour profiter de la dernière version de ce moteur et des dernières
API du système (Liquid Glass, Swift 6.4).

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
