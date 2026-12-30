# Dictée pour Windows · bêta x64

Maintiens **F8** dans la zone de texte de ton agent IA, parle, puis relâche. Dictée enregistre
la phrase, la transcrit sur ton PC et envoie **Ctrl+V**. Relis le texte avant de l’envoyer.
La touche Entrée reste à ta main.

Cette version est compilée pour les PC Intel et AMD sous Windows 10 ou 11 x64. TinyASR et Cohere
sont essayés sur un vrai Windows à chaque modification ; le micro, F8 et le collage restent à
valider sur un PC. Le programme est portable et non signé. Si Windows le bloque,
ne désactive pas ses protections. Tu peux inspecter le code et le compiler toi-même.

## Premier essai

1. Extrais toute l’archive dans un dossier personnel. Si tu pars du code source, suis la section Compilation.
2. Dans les réglages Windows, vérifie que les **applications de bureau** ont accès au microphone.
3. Laisse le moteur sur **TinyASR** : il est fourni dans l’archive, avec son modèle français. Il n’y a
   rien d’autre à installer. Garde le dossier **tinyasr** à côté de Dictee.exe.
4. Ouvre **Dictee.exe**. Tu peux réduire sa fenêtre. Dans le Bloc-notes, maintiens F8, dis
   « Bonjour, ceci est un essai de dictée » et relâche. Sur certains claviers, utilise Fn + F8.
   Ne change pas de fenêtre avant le collage.
5. Place ensuite le curseur dans ton agent IA et dicte par exemple
   « Sur mobile, le bouton dépasse de l’écran. Trouve pourquoi et propose une correction. »

F8 est réservé pendant toute l’ouverture de l’application. Ferme Dictée pour le libérer.
La capture s’arrête au relâchement de F8 ou au bout de trois minutes. Une autre touche
n’annule pas l’audio. L’arrêt anticipé par une autre touche, le mode mains libres et
la pastille macOS ne font pas partie de cette bêta.

## Choisir un moteur

La liste **Moteur** de la fenêtre propose quatre choix. Dictée retient le dernier. Tous travaillent
sur ton PC ; aucune clé API ni abonnement ne sont nécessaires.

- **TinyASR** (Telegram, licence Apache 2.0) : 34 Mo, fourni. C’est le choix par défaut.
- **Cohere Transcribe 2 Nano** (licence Apache 2.0) : à installer, environ 500 Mo. Il fait moins de
  fautes en français ([mesures sur Mac](https://github.com/MattiooFR/dictee/blob/main/README.fr.md#lequel-choisir-)).
- **Whisper** : à installer.
- **Reconnaissance vocale de Windows** : moteur français de System.Speech, avec Windows PowerShell 5.1.
  Dans **Heure et langue → Langue et région → Français → Options linguistiques**, installe la
  reconnaissance vocale si elle est proposée. La saisie vocale en ligne de Windows ne suffit pas.

### Installer Cohere Transcribe 2 Nano

1. Crée un sous-dossier **cohere** à côté de Dictee.exe.
2. Télécharge [llama.cpp b13810 pour Windows x64](https://github.com/ggml-org/llama.cpp/releases/download/b13810/llama-b13810-bin-win-cpu-x64.zip),
   la version essayée avec Dictée, et extrais tout son contenu directement dans **cohere**.
   **llama-server.exe** doit se trouver dans ce dossier, pas dans un sous-dossier.
3. Ajoute dans **cohere** les deux fichiers du [modèle](https://huggingface.co/ggml-org/cohere-transcribe-2.0-nano-GGUF/tree/main) :
   **cohere-transcribe-2.0-nano-Q8_0.gguf** et **mmproj-cohere-transcribe-2.0-nano-Q8_0.gguf**.
4. Relance Dictée et choisis **Cohere Transcribe 2 Nano**. La première dictée attend le chargement du modèle.

Si Cohere ne répond pas, installe le composant gratuit de Microsoft dont llama.cpp peut avoir besoin,
[Visual C++ Redistributable x64](https://aka.ms/vs/17/release/vc_redist.x64.exe), puis relance Dictée.

Dictée lance llama-server, qui n’écoute que sur ton PC, avec une clé tirée au hasard, et le ferme en quittant.

### Installer Whisper

1. Récupère **whisper-bin-x64.zip** dans les [versions de whisper.cpp](https://github.com/ggml-org/whisper.cpp/releases).
   Vérifie la provenance des fichiers avant toute exécution.
2. Place **whisper-cli.exe** et les DLL fournies dans un sous-dossier **whisper** à côté de Dictee.exe.
3. Dépose le [modèle multilingue ggml-base.bin](https://huggingface.co/ggerganov/whisper.cpp/blob/main/ggml-base.bin)
   dans ce même sous-dossier. Le modèle anglais seul ne convient pas.

## Récupérer une dictée et effacer ses données

- **Mes fichiers** ouvre le dossier local `%LOCALAPPDATA%\Dictee`. L’historique contient un fichier
  texte par dictée dans **Historique**. **Copier le texte** remet le dernier résultat de la session
  dans le presse-papier. Si Ctrl+V ne fonctionne pas, essaie de le coller toi-même.
- L’audio est écrit dans **En-attente** avant la transcription. Une fois le texte enregistré,
  Dictée supprime le WAV. Si la reconnaissance échoue, corrige le problème et clique sur
  **Réessayer le dernier**. La reprise laisse le résultat disponible à copier manuellement.
- Les textes et les fichiers en échec sont conservés sans limite de durée, en clair.
  Supprime-les depuis l’Explorateur quand tu n’en as plus besoin. Pour désinstaller, quitte
  l’application, retire son dossier et efface aussi ce dossier de données si tu le souhaites.
- Le presse-papier est remplacé et peut être synchronisé par Windows. Le collage vise
  l’application active. Une fois collé, le texte relève des règles de cette application.

## Compilation et tests

Avec Go 1.23 ou plus récent dans le dossier `windows`, depuis PowerShell sur un PC x64 :

```powershell
go test ./...
go vet ./...
go build -trimpath -ldflags="-s -w -H windowsgui" -o Dictee.exe .
```

Depuis macOS ou Linux :

```sh
go test ./...
GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go vet ./...
GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go build -trimpath -ldflags="-s -w -H windowsgui" -o Dictee.exe .
```

Un programme compilé seul n’a pas TinyASR : reprends le dossier **tinyasr** de l’archive.
[.github/workflows/windows.yml](https://github.com/MattiooFR/dictee/blob/main/.github/workflows/windows.yml)
montre comment le compiler depuis son dépôt officiel et prépare l’archive complète.

Les tests portables couvrent le format WAV, la fin de capture, le choix du moteur et la reprise avec
des données fictives. Sur la machine Windows de GitHub, TinyASR et Cohere transcrivent une vraie
phrase et la fenêtre s’ouvre. Avant diffusion stable, vérifie sur un PC un micro refusé, un second
lancement, un raccourci occupé, la copie des accents et la reprise après redémarrage.
Le code est sous licence MIT. Tu peux [créer ton fork](https://github.com/MattiooFR/dictee/fork)
et modifier le raccourci dans main_windows.go.
