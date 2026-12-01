# Blablabla

Dictée vocale pour Mac, rapide et légère : la transcription se fait sur votre Mac, avec le
moteur de reconnaissance vocale d'Apple (SpeechAnalyzer). Ni la voix ni le texte ne quittent
la machine.

1. **⌃⌥⇧Espace** (modifiable) : une pastille Liquid Glass apparaît en bas de l'écran, sa forme
   d'onde suit votre voix. Au-dessus, le texte s'écrit en sous-titre au fil de la parole
   (désactivable dans les réglages).
2. **↩︎** insère le texte dans l'app où vous écriviez, sans jamais rien envoyer ni valider.
   **⎋** annule.
3. Garder le raccourci enfoncé et le relâcher insère aussi (mode talkie-walkie).

Dicté juste après un mot, le texte arrive avec l'espace qui manquait. La langue de dictée se
choisit dans les réglages (français par défaut), comme les sons discrets du début et de la fin.

La barre des menus garde l'historique des dictées (texte seulement, jamais l'audio) : un clic
en recopie une. ⌃⌥⇧H l'ouvre au clavier : on cherche une dictée, ↩︎ la colle là où est le
curseur. On y ajoute aussi des mots personnalisés (noms propres, jargon, sigles) que la dictée
reconnaîtra mieux.

**Prérequis :** Mac Apple silicon sous macOS 27 ou plus récent.

## Installation

    curl -fsSL https://raw.githubusercontent.com/levups/blablabla/main/scripts/install.sh | sh

Installe la dernière [version publiée](https://github.com/levups/blablabla/releases/latest)
dans `/Applications` et l'ouvre. Au premier lancement, Blablabla explique les deux
autorisations dont il a besoin (Micro, Accessibilité pour coller le texte) et ouvre les bons
Réglages ; macOS télécharge aussi son modèle de dictée en français s'il ne l'a pas déjà.

Le script vérifie la somme de contrôle de l'archive et que l'app est bien signée avec la clé
de Blablabla avant de toucher à quoi que ce soit. Relancer la même commande met à jour
(`BLABLABLA_VERSION=1.0.0` pour une version précise).

L'app n'est pas notarisée par Apple. Téléchargée par `curl`, elle n'est pas mise en
quarantaine et s'ouvre directement. Si vous téléchargez plutôt `Blablabla.zip` depuis la page
des versions avec un navigateur, macOS la bloque au premier lancement : ouvrez-la une fois,
puis Réglages Système › Confidentialité et sécurité › « Ouvrir quand même ».

### Mises à jour

Blablabla regarde à son lancement, puis toutes les 12 heures, si une nouvelle version est
publiée : une seule requête anonyme à l'API de GitHub, désactivable dans les réglages. Quand
il y en a une, le menu propose de l'installer : Blablabla télécharge l'archive, vérifie sa
somme de contrôle et que l'app est signée avec la clé de Blablabla, la met à la place de
l'ancienne, puis se rouvre. Rien de téléchargé n'est exécuté avant cette vérification. Toutes les versions sont signées avec la même clé, donc
macOS garde les autorisations d'une version à l'autre.

## Pourquoi c'est si léger

Blablabla n'embarque aucun modèle de reconnaissance vocale : il utilise celui de macOS 27,
présent sur le Mac et partagé avec le système. Résultat :

- **1,4 Mo** pour l'app (moins de 500 Ko à télécharger), environ 16 Mo de mémoire au repos,
  aucune dépendance. Les apps qui embarquent Whisper ou Parakeet pèsent des centaines de Mo,
  voire des Go.
- **Un très bon modèle.** Sur une même phrase dictée lors d'un essai, la dictée intégrée de
  macOS a écrit « poêle Quest », « GT » et « commis » ; Blablabla a écrit « poule request »,
  « GitHub », « commit » et « meeting ». Un seul essai, pas un banc de test ; les mots
  personnalisés aident pour le jargon qui résiste.
- **Quasi instantané.** Le texte final est prêt environ 50 à 70 ms après ↩︎ ; le micro
  s'ouvre en 40 ms.
- **Rien à mettre à jour** côté modèle : Apple l'améliore avec macOS.

Blablabla vise macOS 27 pour profiter de la dernière version de ce moteur et des dernières
API du système (Liquid Glass, Swift 6.4).

## Compiler

    ./bundle.sh
    open build/Blablabla.app

`bundle.sh` compile en release avec SwiftPM (les Command Line Tools suffisent, Xcode n'est
pas nécessaire) et assemble `build/Blablabla.app`. Il signe avec l'identité « Blablabla Dev »
si elle est dans le trousseau (un certificat auto-signé à créer soi-même), sinon en ad hoc :
macOS redemande alors les autorisations à chaque compilation. `BLABLABLA_SIGN_IDENTITY`
choisit une autre identité. `scripts/test.sh` lance les tests.

Écrit en Swift 6.4 en mode de langage Swift 6 (concurrence vérifiée par le compilateur),
SwiftUI et AppKit, sans aucune dépendance. Journal : `~/Library/Logs/Blablabla.log`.
Historique et mots : `~/Library/Application Support/Blablabla/`.

## Publier une version

Une version, c'est une pull request qui change le numéro dans `Support/Info.plist`
(`CFBundleShortVersionString`, et `CFBundleVersion`, un numéro de build qui ne fait qu'augmenter) et ajoute sa section `## <version>` à
`CHANGELOG.md`. Une fois fusionnée, le workflow `Release` teste, compile, signe avec la clé
Blablabla Release (rangée dans l'environnement GitHub `release`, réservé à `main`) et publie
`Blablabla.zip` et `SHA256SUMS` sous le tag `v<version>`. Chaque pull request passe déjà par
le même chemin en essai (`scripts/release.sh --dry-run`), installation comprise.

## Licence

MIT. Par Level UP Solutions.
