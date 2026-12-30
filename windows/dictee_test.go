package main

import (
	"bytes"
	"encoding/binary"
	"errors"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestRelachementEtLimite(t *testing.T) {
	for _, c := range []struct {
		e     etat
		appui bool
		d     time.Duration
		fin   bool
	}{
		{repos, false, 0, false}, {ecoute, true, 2 * time.Second, false}, {ecoute, false, time.Second, true},
		{ecoute, true, limite, true}, {traitement, false, limite, false},
	} {
		if c.e.terminer(c.appui, c.d) != c.fin {
			t.Fatal(c)
		}
	}
}
func TestEntete(t *testing.T) {
	pcm := make([]byte, 32000)
	pcm[1] = 3
	b, err := wav(pcm)
	if err != nil || string(b[:4]) != "RIFF" || string(b[8:16]) != "WAVEfmt " || binary.LittleEndian.Uint32(b[24:]) != 16000 || binary.LittleEndian.Uint32(b[40:]) != 32000 || !bytes.Equal(b[44:], pcm) {
		t.Fatal("WAV invalide")
	}
	for _, p := range [][]byte{nil, {1}, make([]byte, 180*32000+2)} {
		if _, err := wav(p); err == nil {
			t.Fatal("taille")
		}
	}
}
func TestEchecPuisReprise(t *testing.T) {
	d := t.TempDir()
	file, err := sauver(filepath.Join(d, "En-attente"), []byte{1, 2, 3, 4})
	if err != nil {
		t.Fatal(err)
	}
	for _, e := range []error{nil, errors.New("indisponible")} {
		_, err = transcrire(file, func(string) (string, error) { return " ", e })
		if err == nil || enAttente(filepath.Dir(file)) != file {
			t.Fatal("audio perdu")
		}
	}
	s, err := transcrire(file, func(string) (string, error) { return "  Où en est le café ?  ", nil })
	noms, _ := os.ReadDir(filepath.Join(d, "Historique"))
	if err != nil || len(noms) != 1 || enAttente(filepath.Dir(file)) != "" {
		t.Fatal(err)
	}
	b, _ := os.ReadFile(filepath.Join(d, "Historique", noms[0].Name()))
	if s != "Où en est le café ?" || string(b) != s {
		t.Fatal(s)
	}
}
func TestHistoriqueIndisponible(t *testing.T) {
	d := t.TempDir()
	f, _ := sauver(filepath.Join(d, "En-attente"), []byte{1, 2})
	os.WriteFile(filepath.Join(d, "Historique"), nil, 0600)
	s, err := transcrire(f, func(string) (string, error) { return "Phrase", nil })
	if err == nil || s != "Phrase" || enAttente(filepath.Dir(f)) != f {
		t.Fatal("perte de la phrase")
	}
}

func TestRepriseDernierEnregistrement(t *testing.T) {
	dir := t.TempDir()
	for _, nom := range []string{"01.wav", "02.wav", "03.part", "04.txt"} {
		if err := os.WriteFile(filepath.Join(dir, nom), nil, 0600); err != nil {
			t.Fatal(err)
		}
	}
	if filepath.Base(enAttente(dir)) != "02.wav" {
		t.Fatal("ordre de reprise")
	}
}

func TestChoixDuMoteur(t *testing.T) {
	racine, dossier := t.TempDir(), t.TempDir()
	poser := func(i int) {
		os.MkdirAll(filepath.Join(racine, moteurs[i].code), 0700)
		for _, f := range moteurs[i].fichiers {
			os.WriteFile(filepath.Join(racine, moteurs[i].code, f), nil, 0600)
		}
	}
	if moteurs[moteurInitial(dossier, racine)].code != "windows" {
		t.Fatal("sans fichier, seul le moteur de Windows est prêt")
	}
	poser(0)
	if moteurInitial(dossier, racine) != 0 {
		t.Fatal("TinyASR est fourni : il passe en premier")
	}
	if retenirMoteur(dossier, 1) != nil || moteurInitial(dossier, racine) != 0 {
		t.Fatal("un moteur absent ne peut pas être choisi au démarrage")
	}
	poser(1)
	if moteurInitial(dossier, racine) != 1 {
		t.Fatal("choix oublié")
	}
	os.Remove(filepath.Join(racine, "cohere", moteurs[1].fichiers[2]))
	if moteurs[1].manque(racine) != "cohere/"+moteurs[1].fichiers[2] {
		t.Fatal("fichier manquant non signalé")
	}
}

func TestMotsColles(t *testing.T) {
	s, err := assembler("Aujourd", []byte(`[{"text":"'hui","join":true},{"text":"café"}]`))
	if err != nil || s != "Aujourd'hui café" {
		t.Fatal(s, err)
	}
	if _, err := assembler("", []byte("{")); err == nil {
		t.Fatal("réponse illisible acceptée")
	}
}

func TestEchantillons(t *testing.T) {
	f, _ := sauver(t.TempDir(), []byte{0, 0x80, 0, 0x40})
	e, err := echantillons(f)
	if err != nil || len(e) != 2 || e[0] != -1 || e[1] != 0.5 {
		t.Fatal(e, err)
	}
	os.WriteFile(f, []byte("court"), 0600)
	if _, err := echantillons(f); err == nil {
		t.Fatal("audio illisible accepté")
	}
}
