# Dictée pour Windows · bêta x64

Maintiens **F8** dans la zone de texte de ton agent IA, parle, puis relâche. Dictée enregistre
la phrase, la transcrit sur ton PC et envoie **Ctrl+V**. Relis le texte avant de l’envoyer.
La touche Entrée reste à ta main.

Cette première version est compilée pour les PC Intel et AMD sous Windows 10 ou 11 x64.
Elle reste à valider sur un PC. Le programme est portable et non signé. Si Windows le bloque,
ne désactive pas ses protections. Tu peux inspecter le code et le compiler toi-même.

## Premier essai

1. Extrais toute l’archive dans un dossier personnel. Si tu pars du code source, suis la section Compilation.
2. Dans les réglages Windows, vérifie que les **applications de bureau** ont accès au microphone.
3. Dans **Heure et langue → Langue et région → Français → Options linguistiques**, installe la
   reconnaissance vocale si elle est proposée. Dictée utilise Windows PowerShell 5.1 et le moteur
   français local de System.Speech. La saisie vocale en ligne de Windows ne suffit pas. Si le moteur
   français n’est plus disponible sur ta version de Windows, utilise Whisper ci-dessous.
4. Ouvre **Dictee.exe**. Tu peux réduire sa fenêtre. Dans le Bloc-notes, maintiens F8, dis
   « Bonjour, ceci est un essai de dictée » et relâche. Sur certains claviers, utilise Fn + F8.
   Ne change pas de fenêtre avant le collage.
5. Place ensuite le curseur dans ton agent IA et dicte par exemple
   « Sur mobile, le bouton dépasse de l’écran. Trouve pourquoi et propose une correction. »

F8 est réservé pendant toute l’ouverture de l’application. Ferme Dictée pour le libérer.
La capture s’arrête au relâchement de F8 ou au bout de trois minutes. Une autre touche
n’annule pas l’audio. L’arrêt anticipé par une autre touche, le mode mains libres et
la pastille macOS ne font pas partie de cette bêta.

## Whisper local en option

1. Récupère la version Windows x64 de [whisper.cpp](https://github.com/ggml-org/whisper.cpp/releases)
   auprès du projet officiel. Vérifie la provenance des fichiers avant toute exécution.
2. Place **whisper-cli.exe** et les DLL fournies dans un sous-dossier **whisper** à côté de Dictee.exe.
3. Dépose le [modèle multilingue ggml-base.bin](https://huggingface.co/ggerganov/whisper.cpp/blob/main/ggml-base.bin)
   dans ce même sous-dossier. Le modèle anglais seul ne convient pas.
4. Coche **Utiliser Whisper local**. Ce choix lance le programme installé dans ce dossier.
   Décoche la case pour revenir au moteur Windows. Aucune clé API ni abonnement ne sont nécessaires.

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

Les tests portables couvrent le format WAV, la fin de capture et la reprise avec des données
fictives. Avant diffusion stable, vérifie sur Windows les deux moteurs, un micro refusé, un
second lancement, un raccourci occupé, la copie des accents et la reprise après redémarrage.
Le code est sous licence MIT. Tu peux [créer ton fork](https://github.com/MattiooFR/dictee/fork)
et modifier le raccourci dans main_windows.go.
