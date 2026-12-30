# Dictée

[Télécharger la bêta Windows x64](https://github.com/MattiooFR/dictee/releases/tag/windows-v0.2.0-beta.1)

**Sur Windows ?** Consulte le [guide de la bêta Windows x64](windows/README.md).
Maintiens **F8** pour dicter en français. TinyASR est fourni ; Cohere Transcribe 2 Nano, Whisper et le moteur de Windows sont au choix.
Cette première version reste à valider sur PC. Le guide ci-dessous concerne le Mac.

*[English version](README.md)*

Dictée vocale globale sur macOS, 100 % locale. Maintiens **⌘ droite**, parle,
relâche. Dictée transcrit localement, remplace le presse-papier par le texte
et envoie **⌘V** à l’application au premier plan. Garde le curseur à l’endroit
voulu jusqu’au collage, même si tu utilises un raccourci pendant la dictée.

**Pendant une dictée, une autre touche déclenche immédiatement la transcription.**
Le raccourci macOS reste actif. Dans les 250 premières millisecondes, il reste
un raccourci simple. En mode verrouillé, la frappe ne coupe jamais la capture.
Les touches de modification seules ne produisent pas de frappe ordinaire.

## Installation

Mac Apple Silicon, macOS 14 ou ultérieur, outils Xcode avec Swift 6,
Python 3.11 et uv. Prévoir de la place pour les poids MLX et un environnement
Python par version. Seule l’installation peut télécharger les dépendances et
les modèles manquants. La transcription se déroule hors ligne.

### 1. Créer### 1. Créer le certificat de signature (une seule fois)

Trousseau d'accès → menu **Assistant de certification** → *Créer un
certificat* :

- Nom : `Dictee Dev`
- Type d'identité : **Racine auto-signée**
- Type de certificat : **Signature de code**

Vérifier : `security find-identity -p codesigning` doit lister `Dictee Dev`.

⚠️ **Sans le `-v`.** Un certificat racine auto-signé est toujours signalé
`CSSMERR_TP_NOT_TRUSTED`, et `-v` l'écarterait. C'est normal et sans
conséquence : l'approbation sert à *vérifier* une signature, pas à en produire
une. `codesign` accepte parfaitement ce certificat.

**Pourquoi c'est indispensable.** macOS rattache les autorisations
(micro, entrées, accessibilité) à l'identité de code, sous la forme d'une
exigence désignée :

```
identifier "com.dugmedia.dictee" and certificate leaf = H"<hash du certificat>"
```

Identifiant de bundle + certificat, jamais le hash du binaire — donc les
autorisations survivent aux recompilations. Signée en ad-hoc, l'app n'aurait
que son hash comme identité et **les trois autorisations sauteraient à chaque
build**.

### 2. Installer

```bash
./install.sh
```

Le script prépare une version indépendante dans
`~/Library/Application Support/Dictee/versions/`. Il vérifie la signature, les
paquets, les modèles et leur démarrage avant la bascule. Le programme utilisé
par le LaunchAgent se trouve dans ce dossier de version. Le menu micro affiche
les droits manquants, même si la dictée n’a pas démarré.

En cas d’échec du chargement de l’agent, le script tente de rétablir le
précédent. Après une mise à jour, `./install.sh --retour` réactive la
configuration précédente si elle existe encore. Les versions et tentatives
incomplètes restent sur disque. Conserver au minimum la version active et la
précédente. Les données et le cache des modèles sont partagés entre versions.

### 3. Accorder### 3. Accorder les trois autorisations

| Autorisation | Pourquoi | Où |
|---|---|---|
| Surveillance des entrées | Écouter ⌘ droite | Réglages → Confidentialité et sécurité |
| Accessibilité | Poster le ⌘V du collage | Réglages → Confidentialité et sécurité |
| Micro | Capturer la voix | Boîte de dialogue au démarrage |

Les trois sont demandées **au démarrage**, jamais en pleine dictée : une boîte
de dialogue pendant un push-to-talk ferait perdre la phrase.

Tant qu'il en manque une, la pastille reste rouge et l'app attend. **Rien à
relancer** : elle teste toutes les 2 s et démarre d'elle-même dès que tu
accordes. Le menu indique laquelle manque et propose de réessayer.

## Mémoire et réactivité (0.3)

Le mode **Équilibré** est actif par défaut. Le micro enregistre dès l’appui.
Après 250 ms sur ⌘ droite, le moteur démarre ou se réchauffe pendant que tu
parles. Un clic sur la pastille le réveille immédiatement. Un appui relâché ou transformé en raccourci avant 250 ms ne lance pas le modèle.

Après une dictée, le cache MLX est purgé après 60 secondes au repos. Le
modèle reste disponible jusqu’à 15 minutes d’inactivité, puis le worker
s’arrête pour libérer sa mémoire. Il ne s’arrête jamais pendant une capture
ou une transcription. Le menu micro de la barre macOS permet de choisir
**Toujours garder le modèle prêt** (la purge du cache reste active).

Le bandeau orange indique la préparation du modèle ; le bandeau noir indique
la transcription. Le chargement a son propre délai maximal de 120 secondes,
puis chaque transcription dispose de 30 secondes plus 0,5 seconde par seconde
d’audio (83 s pour une dictée de 1 min 46). Un timeout arrête le
worker bloqué ; les identifiants empêchent les réponses tardives de se
mélanger avec une autre dictée.

Réglages avancés : `~/.config/dictee/config.json` (menu micro → ouvrir les réglages).
Le mode se change immédiatement dans le menu. Les durées et le plafond sont
lus au lancement de l’app :

```json
{
  "toujoursPret": false,
  "inactiviteSecondes": 900,
  "purgeSecondes": 60,
  "cacheMo": 512
}
```

Le plafond de cache est souple ; les poids du modèle restent en plus en
mémoire. Dans un essai local sur une phrase synthétique de 3,1 secondes,
MLX gardait environ 1 543 Mio actifs et 515 Mio de cache, puis zéro cache
après purge. Cela ne représente pas toute l’empreinte du processus et ne
prédit pas la latence sur un Mac sous pression mémoire.

WebRTC VAD repère la voix sans modèle supplémentaire. Les marges de 250 ms
protègent les mots ; seules les longues pauses sont raccourcies. Whisper
fait une première passe à température zéro, puis au maximum une seconde
si la confiance est faible. Le vocabulaire est relu à chaque demande.

## Réessayer une dictée

Le menu micro → **Réessayer une dictée** liste les enregistrements en échec.
Place ton curseur dans le champ cible, puis choisis l’enregistrement par sa
date. Le texte est transcrit puis collé, sans refaire l’enregistrement.

Les WAV restent dans `~/.config/dictee/a-reessayer`, dossier privé (0700,
fichiers 0600). Avec un texte exploitable, ils passent dans l’archive de sept jours. En cas d’échec ou de crash,
ils restent disponibles pendant 24 heures. L’app nettoie les fichiers expirés
au lancement puis toutes les minutes, sans supprimer un travail en cours.
Si l’app est arrêtée, le nettoyage reprend à son prochain lancement.

## Utilisation

Maintiens ⌘ droite, parle, relâche. La pastille au bord droit de l'écran
indique l'état :

| Pastille | État |
|---|---|
| Fine barre grise au ras du bord | Au repos |
| Barre élargie et éclaircie | La souris la survole |
| Bandeau noir, vague de barres qui monte | J'écoute |
| Bandeau orange, ondulation lente | Je prépare le modèle |
| Bandeau noir, ondulation lente | Je transcris |
| Coche verte | Raccourci de collage envoyé ou comparaison terminée |
| Pulsation grise | Annulé (appui trop court, ou rien dit) |
| Bandeau rouge | Erreur — détail dans le journal |

Dictée ne vérifie ni le champ actif ni le contenu du presse-papier.
Si le raccourci change de fenêtre, le texte peut donc y être collé.
Les gestionnaires de presse-papier peuvent conserver le texte.
La coche confirme l’envoi de ⌘V. En cas d’échec d’envoi, le menu micro propose
**Copier la dernière dictée** pendant cinq minutes.
Le menu micro propose également **Démarrer une dictée** et **Arrêter et transcrire**.

## Vocabulaire

`~/.config/dictee/vocabulaire.txt` — un terme par ligne. Sans lui,
« netlinking » devient « net linking ».

**Maximum 60 termes et 223 tokens Whisper.** Le worker conserve des termes
complets dans le budget réel du tokenizer. Les modifications sont prises en compte à la
prochaine demande, sans relancer l’app.

## Historique

Par défaut, les transcriptions normales sont conservées sans limite de temps dans `~/.config/dictee/historique.jsonl`
(une ligne JSON par dictée, ~200 octets). L’audio de chaque dictée réussie est gardé 7 jours dans `~/.config/dictee/audios/`, sous l’identifiant de la dictée, pour le réécouter ou l’envoyer tel quel. Les audios à réessayer sont conservés séparément, au plus 24 heures pendant que l’app fonctionne.

**Trois appuis brefs sur ⌘ droite** ouvrent la fenêtre de consultation.

| Geste | Effet |
|---|---|
| Champ de recherche | Filtre à la frappe, insensible à la casse et aux accents |
| Clic sur une ligne | Le texte part dans le presse-papier |
| ▶ | Réécoute l’audio de la dictée |
| Bouton onde | L’audio part dans le presse-papier : ⌘V dans WhatsApp, Slack ou Mail l’envoie en fichier |
| Glisser une ligne | Dépose le fichier audio dans l’app visée |
| ⏎ | Le texte est recollé dans l'application d'où tu venais |
| ⌫ | L'entrée est supprimée |
| Échap | La fenêtre se ferme |

## Enregistrer sans tenir la touche

La barre au repos **se réveille au survol**. Un clic dessus démarre un
enregistrement verrouillé : plus besoin de maintenir ⌘ droite. Un second clic,
ou un appui sur ⌘ droite, arrête et transcrit.

En mode verrouillé, taper au clavier n'annule pas — même après 250 ms.

## Diagnostic

```bash
tail -f ~/.config/dictee/dictee.log     # journal

swift run Dictee --test-micro          # vumètre + WAV de 3 s
swift run Dictee --test-clavier        # journalise les appuis sur ⌘ droite
swift run Dictee --test-collage TEXTE  # colle TEXTE après 3 s
swift run Dictee --test-pastille       # fait défiler les six états
```

Chaque module se vérifie seul, sans le reste de l'application.

## Tests

Pour le développement, créer si nécessaire un environnement à la racine.
Ces deux commandes de préparation peuvent télécharger des paquets.

    uv venv --python 3.11
    uv pip sync --python .venv/bin/python worker/requirements.lock

Ensuite, lancer les suites locales indépendamment de l’installation.

    ./tester.sh rapide
    ./tester.sh modeles

La suite rapide utilise des données fictives et des processus de test.
La suite stricte génère son WAV avec la synthèse locale de macOS avant les
deux suites. Elle échoue explicitement si un des trois modèles est absent.
Le marqueur pytest lent est exclu par défaut.

## Confidentialité et sauvegarde

- **Session privée** désactive historique, archive, reprise et comparaison pour
  les nouvelles captures. Un WAV privé transitoire est nécessaire au moteur.
  Il est supprimé en fin de traitement, au redémarrage après incident ou lors
  du nettoyage de secours. Les journaux techniques et le presse-papier restent actifs.
- **Effacer l’historique…** demande confirmation. Les enregistrements en attente
  de reprise sont séparés. Le champ facultatif `retentionTexteJours` dans
  `config.json` accepte un entier de 1 à 36 500. Au redémarrage, les dictées
  plus anciennes et leurs audios sont retirés automatiquement. Un fragment de
  ligne endommagée peut être isolé pendant 24 h pour la récupération.
- Les copies audio créées par le partage expirent au bout de dix minutes.
  L’effacement local ne retire aucune copie déjà transmise à un destinataire.
- Le journal privé alterne entre deux fichiers de 2 Mio. Le nettoyage des
  reprises et archives fonctionne aussi dans l’attente des autorisations.

Depuis la racine du projet, sauvegarder au repos vers un fichier neuf.
Choisir une phrase d’au moins 12 caractères, saisie dans le terminal sans écho.
Sans cette phrase la récupération est impossible. Garder le fichier sur un
support privé. Chaque sauvegarde reste indépendante des suppressions ultérieures.

    swift run Dictee --sauvegarder ~/Dictee-sauvegarde.bin
    swift run Dictee --restaurer ~/Dictee-sauvegarde.bin ~/Dictee-restauree

Le format utilise AES-GCM et PBKDF2-HMAC-SHA256, avec sel aléatoire et
600 000 itérations. Seuls les textes, réglages et vocabulaire présents sont
inclus. Vérifier les fichiers restaurés dans le nouveau dossier avant de les
réintégrer, application arrêtée. Aucune donnée active n’est remplacée par la commande.

## Checklist de vérification manuelle

Ce qu'aucun test automatisé ne couvre : le tap système, la pastille à l'écran,
le collage dans une vraie application. À dérouler après chaque `./build.sh`.

- [ ] Les trois autorisations sont **toujours** accordées (si elles sautent,
      le certificat de signature a changé)
- [ ] `swift test` : tous les tests au vert
- [ ] `.venv/bin/python -m pytest worker/tests/test_filtres.py -q` : tous au vert
- [ ] Dictée nominale de 3 s dans TextEdit → texte inséré
- [ ] Même chose dans Chrome, Slack et VS Code
- [ ] ⌘ droite brève → pulsation grise, rien d'inséré
- [ ] ⌘ droite + C avant 250 ms → copie normale, aucune dictée
- [ ] Après plusieurs mots, touche pendant ⌘ droite → une seule transcription. Vérifier un seul collage, même au relâchement de ⌘ droite
- [ ] ⌘ **gauche** maintenue → aucune réaction
- [ ] Silence de 3 s sous ⌘ droite → pulsation grise, aucune demande de
      transcription (le réveil du moteur reste possible)
- [ ] Pastille visible au-dessus d'une fenêtre en plein écran
- [ ] Sur un second écran : la pastille se repositionne à la dictée suivante
- [ ] Au repos, **aucun point orange** micro dans la barre de menus
- [ ] Après redémarrage du Mac, la dictée fonctionne sans rien relancer
- [ ] Clic sur la pastille → enregistre sans tenir de touche ; second clic →
      **le texte atterrit dans l'application d'origine** (valide le panneau
      non activant)
- [ ] Pendant un enregistrement verrouillé, taper au clavier n'annule pas
- [ ] Survol de la barre au repos → elle s'élargit et s'éclaircit
- [ ] Clic juste à côté de la pastille → traverse vers l'app du dessous
- [ ] Trois appuis brefs sur ⌘ droite ouvrent la fenêtre ; deux ne l'ouvrent pas
- [ ] Trois appuis brefs ne produisent ni saccade audio ni clignotement de
      l'indicateur micro
- [ ] Dans la fenêtre : la recherche filtre, un clic copie, ⏎ recolle **dans
      l'app d'où l'on venait**, ⌫ supprime, Échap ferme
- [ ] Après suppression et redémarrage, l'entrée n'est pas revenue

## Architecture

```
 ⌘ droite ─▶ Dictee.app (Swift, agent LSUIElement)
                ├─ CGEventTap passif       (écoute ⌘ droite)
                ├─ AVAudioEngine           (audio + niveau RMS)
                ├─ NSPanel non activant    (la pastille, cliquable)
                ├─ NSPasteboard + CGEvent  (le collage)
                ├─ Historique JSONL        (~/.config/dictee)
                └─▶ worker Python (enfant, stdin/stdout)
                       └─ mlx-whisper large-v3-turbo, modèle à la demande
```

Trois décisions qui expliquent le reste :

- **Le tap clavier est passif** (`listenOnly`) : ⌘ droite continue de
  fonctionner dans tous tes raccourcis existants.
- **La pastille est un `NSPanel` non activant**, dimensionné à sa propre
  forme. Il reçoit les clics sans voler le focus — c'est ce qui permet au ⌘V
  synthétique d'atterrir dans l'app où tu écrivais — et il reste assez petit
  pour ne pas avaler les clics destinés à une barre de défilement en dessous.
- **La capture démarre avant la garde de 250 ms**, donc le premier mot n'est
  jamais coupé ; la pastille, elle, ne s'ouvre qu'après la garde, pour qu'un
  raccourci ⌘ droite ne la fasse pas clignoter.

## Licence

MIT — voir [LICENSE](LICENSE).

## Mesures et validation

Le journal inclut les durées d’import, de préparation, de VAD, d’inférence,
l’attente du worker, le nombre de passes et la mémoire active/cache/pic MLX.
La latence relâchement → collage mesure l’envoi du raccourci, pas la réception
par l’application cible. Le texte dicté n’est pas recopié dans ces métriques.

Le fichier worker/requirements.lock fixe les versions. Le contrôle de
worker/paquets-macos-arm64-py311.json compare le contenu installé des
paquets Python 3.11 arm64 à une référence locale, hors métadonnées, lanceurs
et fichiers compilés .pyc. Il ne certifie pas l’origine des archives téléchargées.

La première installation enregistre la révision et les SHA-256 des poids
et fichiers de configuration du cache dans worker/modeles.json de la version.
Les lancements suivants les vérifient. Une différence à la mise à jour bloque
la bascule. Cette référence locale suppose le premier cache fiable. La vérification
des poids peut allonger le démarrage à froid.

### Choisir et comparer les modèles locaux

Le menu micro → **Modèle local** propose :

- **Whisper Large V3 Turbo** : modèle par défaut, avec vocabulaire personnalisé.
- **Parakeet TDT 0.6B v3** : détection automatique de la langue.
- **Cohere Transcribe 2 · 8 bits** : transcription en français, 2,6 Go.
  Poids : `mlx-community/cohere-transcribe-2.0-8bit`. Il remplace la première
  version de Cohere Transcribe, dont les poids ne sont plus en ligne. Si tu
  l’utilisais, relance `./install.sh cohere`.
- **Cohere Transcribe 2 Nano · 8 bits** : le même en plus petit, 565 Mo.
  Poids : `mlx-community/cohere-transcribe-2.0-nano-8bit`.
  Les deux Cohere retirent les hésitations et les répétitions du texte.
- **TinyASR** : modèle de Telegram pour le français, 34 Mo. Il calcule sur le
  processeur, sans la carte graphique.
  Poids : `TelegramMessenger/TinyASR`, fichier `fr-de` seulement.

Le choix est enregistré dans `~/.config/dictee/config.json` sous la clé
`"modele"` (`"whisper"`, `"parakeet"`, `"cohere"`, `"cohere-nano"` ou
`"tinyasr"`). Le menu applique le changement sans relancer l’app, uniquement au
repos. Le processus précédent
est arrêté avant de charger le suivant. En mode équilibré, le nouveau modèle
se charge à la prochaine dictée ; en mode toujours prêt, il démarre aussitôt.
Les anciennes configurations continuent d’utiliser Whisper.

Installer les cinq modèles, puis démarrer la version mise à jour :

```bash
./install.sh tous
```

Pour ajouter seulement les deux derniers modèles à une installation existante,
lancer `./install.sh tinyasr cohere-nano`. L’installation met à jour le manifeste
de la nouvelle version. Un téléchargement manuel dans le cache ne suffit pas.

Les téléchargements sont explicites ; la dictée elle-même reste hors ligne.
Un modèle absent produit un message indiquant la commande d’installation.
Le vocabulaire personnalisé est utilisé uniquement par Whisper. Les filtres
anti-hallucination propres à Whisper ne sont pas appliqués aux autres modèles.

TinyASR passe par une petite bibliothèque fournie, `worker/lib/libtinyasr.dylib`,
compilée depuis le [dépôt officiel](https://github.com/dkaraush/tinyasr) (licence
Apache 2.0) à un commit figé. Son empreinte est vérifiée à chaque démarrage.
`worker/construire_tinyasr.sh` la recompile (il faut Rust).

#### Lequel choisir ?

Mesure du 30/12/2026 sur un MacBook Pro M5 Max, avec 232 dictées réelles d’une
seule personne, en français (67 minutes). Deux autres modèles, Parakeet et
Qwen3-ASR, servent d’arbitres : seuls comptent les mots sur lesquels ils sont
d’accord, dans les 192 dictées où ils le sont à 80 % ou plus.

| Modèle | Mots faux | Temps médian par dictée |
|---|---|---|
| Cohere Transcribe 2 Nano | 2,4 % | 73 ms |
| Whisper Large V3 Turbo | 3,9 % | 253 ms |
| TinyASR | 4,1 % | 124 ms |

L’écart entre Whisper et TinyASR est trop faible pour les départager ici. Le
[comparatif de TinyASR](https://dkaraush.github.io/tinyasr/benchmark.html) place
Whisper devant en français (5,46 % de mots faux contre 8,82 % sur FLEURS).
Whisper reste le seul à utiliser ton vocabulaire personnalisé.

#### Quand le Mac est très chargé

Sur un Mac saturé, un gros modèle peut mettre plus d’une minute à se réveiller. TinyASR
prend alors le relais tout seul, quel que soit le modèle choisi, et le texte est collé
comme d’habitude. Le modèle choisi continue de se charger et reprend la main à la dictée
suivante.

- Le relais part 1 seconde après la fin de la dictée si le Mac est chargé (plus d’une
  fois et demie ses cœurs en attente), 4 secondes sinon, plus un dixième de la durée de l’audio.
- Il part aussitôt si le modèle choisi tombe en panne.
- Il tourne dans l’application, sans Python ni carte graphique. Mesuré avec 168 tâches en
  attente pour 18 cœurs : 1,6 s pour se charger, puis 0,7 s par dictée (médiane, 232 dictées).
- Le journal note chaque relais : « secours TinyASR ».

`./install.sh` installe TinyASR avec Whisper. Sans lui, Dictée attend le modèle choisi.
Le mode comparaison ne l’utilise jamais à la place d’un autre modèle.

Comparer le **même fichier WAV** (mono, PCM 16 bits, 16 kHz) :

```bash
.venv/bin/python worker/comparer.py /chemin/essai.wav
# Ajouter Whisper comme référence et répéter trois fois :
.venv/bin/python worker/comparer.py /chemin/essai.wav \
  --modeles whisper cohere-nano tinyasr --repetitions 3
```

Chaque modèle tourne successivement dans un processus distinct. La commande
renvoie une ligne JSON par modèle, avec le temps de démarrage/chauffe, les textes,
le temps de préparation audio, le temps d’inférence et la mémoire MLX (MiB).
Le temps `sec` inclut le traitement audio, mais pas le démarrage du modèle.
La mémoire indiquée concerne MLX, pas toute la mémoire du processus. Elle vaut
zéro avec TinyASR, qui n’utilise pas MLX.
Aucun fichier audio n’est envoyé sur le réseau ni ajouté à l’historique.
Pour mesurer la qualité, comparer les textes à ce qui a réellement été dit ;
un résultat sur une seule phrase ne constitue pas un classement général.

#### Comparer depuis le menu macOS

1. Dans le menu micro, coche **Mode comparaison (5 modèles)**.
2. Dicte comme d’habitude avec ⌘ droite ou la pastille.
3. Une fenêtre affiche le texte de chaque modèle, son temps de transcription,
   son temps de démarrage et son pic mémoire MLX.

Le même enregistrement est traité successivement par les cinq modèles. Un modèle
non installé affiche la commande à lancer. Le modèle choisi pour la dictée normale est restauré ensuite. Les textes
se sélectionnent et se copient dans la fenêtre ; ils ne sont pas collés
automatiquement ni ajoutés à l’historique. **Voir la dernière comparaison**
rouvre les résultats pendant la session. Décoche le mode pour reprendre la
dictée normale. Le mode est désactivé au lancement de l’application.

Un modèle en erreur n’empêche pas les autres de terminer. L’audio est
supprimé seulement si au moins un texte exploitable est obtenu. Si tous les
modèles renvoient uniquement des réponses vides ou échouent, il reste disponible dans **Réessayer une dictée** pendant 24 heures.
