//go:build windows && amd64

package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"mime/multipart"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"sync"
	"syscall"
	"time"
	"unsafe"
)

// Cohere Transcribe 2 Nano passe par llama-server, de llama.cpp. Il n'écoute que sur ce PC,
// avec une clé tirée au hasard, et garde le modèle en mémoire entre deux dictées.
var cohere struct {
	sync.Mutex
	adresse, cle string
	fini         chan struct{}
}

// Windows ferme le serveur avec Dictée, même si Dictée s'arrête brutalement.
var groupe = sync.OnceValue(func() uintptr {
	g, _, _ := kernel.NewProc("CreateJobObjectW").Call(0, 0)
	var limites [144]byte                               // JOBOBJECT_EXTENDED_LIMIT_INFORMATION
	binary.LittleEndian.PutUint32(limites[16:], 0x2000) // KILL_ON_JOB_CLOSE
	kernel.NewProc("SetInformationJobObject").Call(g, 9, uintptr(unsafe.Pointer(&limites[0])), uintptr(len(limites)))
	return g
})

func attacher(pid int) error {
	p, _, err := kernel.NewProc("OpenProcess").Call(0x0101, 0, uintptr(pid)) // SET_QUOTA | TERMINATE
	if p == 0 {
		return err
	}
	defer kernel.NewProc("CloseHandle").Call(p)
	if ok, _, err := kernel.NewProc("AssignProcessToJobObject").Call(groupe(), p); ok == 0 {
		return err
	}
	return nil
}

func demande(ctx context.Context, methode, chemin, typ string, corps io.Reader) ([]byte, error) {
	r, err := http.NewRequestWithContext(ctx, methode, cohere.adresse+chemin, corps)
	if err != nil {
		return nil, err
	}
	r.Header.Set("Authorization", "Bearer "+cohere.cle)
	if typ != "" {
		r.Header.Set("Content-Type", typ)
	}
	// Sans mandataire : la demande ne doit jamais quitter le PC.
	client := http.Client{Transport: &http.Transport{Proxy: nil, DisableKeepAlives: true}}
	rep, err := client.Do(r)
	if err != nil {
		return nil, err
	}
	defer rep.Body.Close()
	b, err := io.ReadAll(io.LimitReader(rep.Body, 1<<20))
	if err == nil && rep.StatusCode != http.StatusOK {
		err = fmt.Errorf("réponse %d", rep.StatusCode)
	}
	return b, err
}

func demarrerCohere(ctx context.Context, dir string) error {
	if cohere.fini != nil {
		select {
		case <-cohere.fini: // arrêté depuis la dernière dictée
		default:
			return nil
		}
	}
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return err
	}
	_, port, _ := net.SplitHostPort(l.Addr().String())
	l.Close()
	cle := make([]byte, 24)
	if _, err = rand.Read(cle); err != nil {
		return err
	}
	cohere.adresse, cohere.cle = "http://127.0.0.1:"+port, hex.EncodeToString(cle)
	cmd := exec.Command(filepath.Join(dir, moteurs[1].fichiers[0]), "-m", moteurs[1].fichiers[1],
		"--mmproj", moteurs[1].fichiers[2], "--host", "127.0.0.1", "--port", port, "-np", "1")
	cmd.Dir = dir
	cmd.Env = append(os.Environ(), "LLAMA_API_KEY="+cohere.cle) // hors de la ligne de commande, visible de tous
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	if err = cmd.Start(); err != nil {
		return err
	}
	fini := make(chan struct{})
	cohere.fini = fini
	go func() { cmd.Wait(); close(fini) }()
	if err = attacher(cmd.Process.Pid); err != nil {
		cmd.Process.Kill()
		return err
	}
	for {
		if _, err = demande(ctx, "GET", "/health", "", nil); err == nil {
			return nil
		}
		select {
		case <-fini:
			return errors.New("llama-server s'est arrêté")
		case <-ctx.Done():
			cmd.Process.Kill()
			return ctx.Err()
		case <-time.After(100 * time.Millisecond):
		}
	}
}

func transcrireCohere(ctx context.Context, dir, fichier string) (string, error) {
	cohere.Lock()
	defer cohere.Unlock()
	if err := demarrerCohere(ctx, dir); err != nil {
		return "", err
	}
	audio, err := os.ReadFile(fichier)
	if err != nil {
		return "", err
	}
	var corps bytes.Buffer
	m := multipart.NewWriter(&corps)
	part, _ := m.CreateFormFile("file", "dictee.wav")
	part.Write(audio)
	m.WriteField("language", "fr")
	m.WriteField("temperature", "0")
	m.Close()
	b, err := demande(ctx, "POST", "/v1/audio/transcriptions", m.FormDataContentType(), &corps)
	if err != nil {
		return "", err
	}
	var r struct {
		Text string `json:"text"`
	}
	err = json.Unmarshal(b, &r)
	return r.Text, err
}
