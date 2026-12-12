//go:build windows && amd64

package main

import (
	"context"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"time"
)

var system32 = filepath.Join(os.Getenv("SystemRoot"), "System32")

func systemDLL(nom string) *syscall.LazyDLL { return syscall.NewLazyDLL(filepath.Join(system32, nom)) }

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

func moteur(fichier string, utiliserWhisper bool) (string, error) {
	ctx, stop := context.WithTimeout(context.Background(), 5*time.Minute)
	defer stop()
	exe, err := os.Executable()
	if err != nil {
		return "", err
	}
	dir := filepath.Join(filepath.Dir(exe), "whisper")
	cli := filepath.Join(dir, "whisper-cli.exe")
	var cmd *exec.Cmd
	if utiliserWhisper {
		if _, err := os.Stat(cli); err != nil {
			return "", errors.New("whisper/whisper-cli.exe absent. Consulte le guide.")
		}
		modele := filepath.Join(dir, "ggml-base.bin")
		if _, err := os.Stat(modele); err != nil {
			return "", errors.New("Modèle whisper/ggml-base.bin absent.")
		}
		cmd = exec.CommandContext(ctx, cli, "-m", modele, "-l", "fr", "-nt", "-np", "-f", fichier)
		cmd.Dir = dir
	} else {
		ps := filepath.Join(system32, "WindowsPowerShell", "v1.0", "powershell.exe")
		cmd = exec.CommandContext(ctx, ps, "-NoProfile", "-NonInteractive", "-Command", reconnaissance)
		cmd.Env = append(os.Environ(), "DICTEE_WAV="+fichier)
		cmd.Dir = system32
	}
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	sortie, err := cmd.Output()
	if err != nil {
		if cmd.ProcessState != nil && cmd.ProcessState.ExitCode() == 42 {
			return "", errors.New("Installe la reconnaissance vocale française ou Whisper (voir le guide).")
		}
		return "", errors.New("Moteur indisponible. Consulte le guide pour installer Whisper.")
	}
	return strings.Join(strings.Fields(strings.TrimPrefix(string(sortie), "\ufeff")), " "), nil
}
