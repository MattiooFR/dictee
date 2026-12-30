//go:build windows && amd64

package main

import (
	"context"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
	"time"
)

var system32 = filepath.Join(os.Getenv("SystemRoot"), "System32")

func systemDLL(nom string) *syscall.LazyDLL { return syscall.NewLazyDLL(filepath.Join(system32, nom)) }

// Dossier de Dictee.exe : les moteurs sont dans ses sous-dossiers.
var dossierProgramme = sync.OnceValue(func() string {
	exe, err := os.Executable()
	if err != nil {
		return "."
	}
	return filepath.Dir(exe)
})

// Le moteur de reconnaissance installé avec la langue française de Windows
// fonctionne en local. Le chemin du WAV est une donnée, jamais du code.
const reconnaissance = `
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
Add-Type -AssemblyName System.Speech
$engine = [System.Speech.Recognition.SpeechRecognitionEngine]
$fr = $engine::InstalledRecognizers() | Where-Object { $_.Culture.TwoLetterISOLanguageName -eq 'fr' } | Select-Object -First 1
if (!$fr) { exit 42 }
$r = $engine::new($fr)
try {
    $r.LoadGrammar([System.Speech.Recognition.DictationGrammar]::new())
    $r.SetInputToWaveFile($env:DICTEE_WAV)
    while ($null -ne ($phrase = $r.Recognize([TimeSpan]::FromSeconds(180)))) {
        [Console]::WriteLine($phrase.Text)
    }
} finally { $r.Dispose() }
`

func moteur(fichier string, choix choixMoteur) (string, error) {
	ctx, stop := context.WithTimeout(context.Background(), 5*time.Minute)
	defer stop()
	racine := dossierProgramme()
	if f := choix.manque(racine); f != "" {
		return "", errors.New(f + " absent. Consulte le guide.")
	}
	dir := filepath.Join(racine, choix.code)
	var cmd *exec.Cmd
	switch choix.code {
	case "tinyasr", "cohere":
		var texte string
		var err error
		if choix.code == "tinyasr" {
			texte, err = tinyasr(dir, fichier)
		} else {
			texte, err = transcrireCohere(ctx, dir, fichier)
		}
		if err != nil {
			return "", errors.New(choix.titre + " ne répond pas. Choisis un autre moteur.")
		}
		return strings.Join(strings.Fields(texte), " "), nil
	case "whisper":
		cmd = exec.CommandContext(ctx, filepath.Join(dir, "whisper-cli.exe"), "-m", filepath.Join(dir, "ggml-base.bin"),
			"-l", "fr", "-nt", "-np", "-f", fichier)
		cmd.Dir = dir
	default:
		ps := filepath.Join(system32, "WindowsPowerShell", "v1.0", "powershell.exe")
		cmd = exec.CommandContext(ctx, ps, "-NoProfile", "-NonInteractive", "-Command", reconnaissance)
		cmd.Env = append(os.Environ(), "DICTEE_WAV="+fichier)
		cmd.Dir = system32
	}
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	sortie, err := cmd.Output()
	if err != nil {
		if cmd.ProcessState != nil && cmd.ProcessState.ExitCode() == 42 {
			return "", errors.New("Installe la reconnaissance vocale française ou choisis TinyASR.")
		}
		return "", errors.New("Moteur indisponible. Choisis TinyASR.")
	}
	return strings.Join(strings.Fields(strings.TrimPrefix(string(sortie), "\ufeff")), " "), nil
}
