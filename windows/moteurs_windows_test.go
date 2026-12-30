//go:build windows && amd64

package main

import (
	"os"
	"strings"
	"testing"
	"time"
)

// Vrais moteurs sur un vrai Windows. DICTEE_ESSAI : dossier qui contient tinyasr et cohere.
// DICTEE_WAV_ESSAI : la phrase « Bonjour, ceci est un test de transcription en français. »
func TestVraisMoteurs(t *testing.T) {
	racine, wav := os.Getenv("DICTEE_ESSAI"), os.Getenv("DICTEE_WAV_ESSAI")
	if racine == "" || wav == "" {
		t.Skip("DICTEE_ESSAI absent")
	}
	dossierProgramme = func() string { return racine }
	for _, m := range moteurs[:2] {
		t.Run(m.code, func(t *testing.T) {
			for essai := range 2 {
				debut := time.Now()
				s, err := moteur(wav, m)
				t.Logf("%s, essai %d : %q en %v", m.titre, essai+1, s, time.Since(debut).Round(time.Millisecond))
				bas := strings.ToLower(s)
				if err != nil || !strings.Contains(bas, "bonjour") || !strings.Contains(bas, "transcription en français") {
					t.Fatal(err)
				}
			}
		})
	}
	if _, err := moteur(wav, moteurs[2]); err == nil || !strings.Contains(err.Error(), "whisper/whisper-cli.exe absent") {
		t.Fatal("moteur absent non signalé : ", err)
	}
}
