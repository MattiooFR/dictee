// Dictée Windows. Aucun service réseau ni dépendance Go externe.
package main

import (
	"bytes"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"
)

const (
	hz     = 16000
	limite = 180 * time.Second
)

type etat int

const (
	repos etat = iota
	ecoute
	traitement
)

func (e etat) terminer(toucheEnfoncee bool, duree time.Duration) bool {
	return e == ecoute && (!toucheEnfoncee || duree >= limite)
}

// Un moteur de reconnaissance. Le code est enregistré, le titre est affiché.
type choixMoteur struct {
	code, titre string
	fichiers    []string // à trouver dans le sous-dossier du même nom que le code
}

var moteurs = []choixMoteur{
	{"tinyasr", "TinyASR", []string{"tinyasr.dll", "fr-de.tzf.gz", "silero_vad.onnx.gz"}},
	{"cohere", "Cohere Transcribe 2 Nano", []string{"llama-server.exe",
		"cohere-transcribe-2.0-nano-Q8_0.gguf", "mmproj-cohere-transcribe-2.0-nano-Q8_0.gguf"}},
	{"whisper", "Whisper", []string{"whisper-cli.exe", "ggml-base.bin"}},
	{"windows", "Reconnaissance vocale de Windows", nil},
}

// Premier fichier manquant du moteur, ou une chaîne vide s'il est prêt.
func (m choixMoteur) manque(racine string) string {
	for _, f := range m.fichiers {
		if _, err := os.Stat(filepath.Join(racine, m.code, f)); err != nil {
			return m.code + "/" + f
		}
	}
	return ""
}

// Moteur enregistré, sinon le premier qui est prêt : TinyASR, fourni dans l'archive.
func moteurInitial(dossier, racine string) int {
	b, _ := os.ReadFile(filepath.Join(dossier, "moteur.txt"))
	for i, m := range moteurs {
		if m.code == strings.TrimSpace(string(b)) && m.manque(racine) == "" {
			return i
		}
	}
	for i, m := range moteurs {
		if m.manque(racine) == "" {
			return i
		}
	}
	return 0
}

func retenirMoteur(dossier string, i int) error {
	return os.WriteFile(filepath.Join(dossier, "moteur.txt"), []byte(moteurs[i].code), 0600)
}

// TinyASR rend des mots ; ceux marqués « join » se collent au précédent.
func assembler(texte string, morceau []byte) (string, error) {
	var mots []struct {
		Text string `json:"text"`
		Join bool   `json:"join"`
	}
	if err := json.Unmarshal(morceau, &mots); err != nil {
		return texte, err
	}
	for _, m := range mots {
		if texte != "" && !m.Join {
			texte += " "
		}
		texte += m.Text
	}
	return texte, nil
}

// Échantillons entre -1 et 1 d'un WAV écrit par wav().
func echantillons(fichier string) ([]float32, error) {
	b, err := os.ReadFile(fichier)
	if err != nil {
		return nil, err
	}
	if len(b) < 46 || string(b[:4]) != "RIFF" {
		return nil, errors.New("Audio illisible.")
	}
	pcm := b[44:]
	r := make([]float32, len(pcm)/2)
	for i := range r {
		r[i] = float32(int16(binary.LittleEndian.Uint16(pcm[2*i:]))) / 32768
	}
	return r, nil
}

// PCM mono 16 bits. La taille finale dépend du nombre d’octets rendus par waveInReset.
func wav(pcm []byte) ([]byte, error) {
	if len(pcm) < 2 || len(pcm)%2 != 0 || len(pcm) > hz*2*180 {
		return nil, errors.New("Capture audio vide ou incomplète. Vérifie le microphone.")
	}
	b := bytes.NewBuffer(make([]byte, 0, 44+len(pcm)))
	b.WriteString("RIFF")
	put := func(v any) { binary.Write(b, binary.LittleEndian, v) }
	put(uint32(36 + len(pcm)))
	b.WriteString("WAVEfmt ")
	put(uint32(16))
	put(uint16(1))
	put(uint16(1))
	put(uint32(hz))
	put(uint32(hz * 2))
	put(uint16(2))
	put(uint16(16))
	b.WriteString("data")
	put(uint32(len(pcm)))
	b.Write(pcm)
	return b.Bytes(), nil
}

func sauver(dossier string, pcm []byte) (string, error) {
	data, err := wav(pcm)
	if err != nil {
		return "", err
	}
	if err = os.MkdirAll(dossier, 0700); err != nil {
		return "", err
	}
	f, err := os.CreateTemp(dossier, time.Now().Format("20060102-150405.000-")+"*.part")
	if err != nil {
		return "", err
	}
	defer os.Remove(f.Name())
	_, err = f.Write(data)
	if err == nil {
		err = f.Sync()
	}
	if e := f.Close(); err == nil {
		err = e
	}
	if err != nil {
		return "", err
	}
	nom := strings.TrimSuffix(f.Name(), ".part") + ".wav"
	if err = os.Rename(f.Name(), nom); err != nil {
		return "", err
	}
	return nom, nil
}

func enAttente(dir string) string {
	fichiers, _ := os.ReadDir(dir)
	for i := len(fichiers) - 1; i >= 0; i-- {
		f := fichiers[i]
		if f.Type().IsRegular() && strings.HasSuffix(f.Name(), ".wav") {
			return filepath.Join(dir, f.Name())
		}
	}
	return ""
}

// Le texte doit être enregistré avant toute suppression de l’audio.
func transcrire(fichier string, moteur func(string) (string, error)) (string, error) {
	texte, err := moteur(fichier)
	if err != nil {
		return "", err
	}
	texte = strings.TrimSpace(texte)
	if texte == "" {
		return "", errors.New("Aucune parole reconnue.")
	}
	historique := filepath.Join(filepath.Dir(filepath.Dir(fichier)), "Historique")
	if err = os.MkdirAll(historique, 0700); err != nil {
		return texte, err
	}
	nom := strings.TrimSuffix(filepath.Base(fichier), ".wav") + ".txt"
	f, err := os.CreateTemp(historique, "*.part")
	if err != nil {
		return texte, err
	}
	defer os.Remove(f.Name())
	_, err = f.WriteString(texte)
	if err == nil {
		err = f.Sync()
	}
	if e := f.Close(); err == nil {
		err = e
	}
	if err == nil {
		err = os.Rename(f.Name(), filepath.Join(historique, nom))
	}
	if err != nil {
		return texte, err
	}
	if err = os.Remove(fichier); err != nil {
		return texte, fmt.Errorf("Audio toujours présent dans En-attente.")
	}
	return texte, nil
}
