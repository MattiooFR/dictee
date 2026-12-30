//go:build windows && amd64

package main

import (
	"compress/gzip"
	"errors"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"sync"
	"syscall"
	"unsafe"
)

// TinyASR (Telegram, Apache 2.0) par son interface C, dans ce programme : rien à lancer.
// Le modèle reste en mémoire entre deux dictées.
var tiny struct {
	sync.Mutex
	dll     *syscall.LazyDLL
	modeles uintptr
}

func decompresser(fichier string) ([]byte, error) {
	f, err := os.Open(fichier)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	z, err := gzip.NewReader(f)
	if err != nil {
		return nil, err
	}
	return io.ReadAll(z)
}

// Copie d'un texte C rendu par la bibliothèque.
func texteC(p uintptr) []byte {
	n, _, _ := kernel.NewProc("lstrlenA").Call(p)
	if n == 0 {
		return nil
	}
	b := make([]byte, n)
	kernel.NewProc("RtlMoveMemory").Call(uintptr(unsafe.Pointer(&b[0])), p, n)
	return b
}

func chargerTiny(dir string) error {
	if tiny.modeles != 0 {
		return nil
	}
	asr, err := decompresser(filepath.Join(dir, "fr-de.tzf.gz"))
	if err != nil {
		return err
	}
	vad, err := decompresser(filepath.Join(dir, "silero_vad.onnx.gz"))
	if err != nil {
		return err
	}
	dll := syscall.NewLazyDLL(filepath.Join(dir, "tinyasr.dll"))
	for _, nom := range []string{"version", "load", "set_threads", "file_new", "file_push", "file_finish", "file_next", "file_free"} {
		if err := dll.NewProc("tinyasr_" + nom).Find(); err != nil {
			return err
		}
	}
	if v, _, _ := dll.NewProc("tinyasr_version").Call(); uint32(v) != 10 {
		return errors.New("version de TinyASR inattendue")
	}
	msg := make([]byte, 512)
	m, _, _ := dll.NewProc("tinyasr_load").Call(uintptr(unsafe.Pointer(&asr[0])), uintptr(len(asr)),
		uintptr(unsafe.Pointer(&vad[0])), uintptr(len(vad)), uintptr(unsafe.Pointer(&msg[0])), uintptr(len(msg)))
	if m == 0 {
		return errors.New("modèle TinyASR refusé")
	}
	dll.NewProc("tinyasr_set_threads").Call(m, uintptr(max(1, min(4, runtime.NumCPU()/2))))
	tiny.dll, tiny.modeles = dll, m
	return nil
}

func tinyasr(dir, fichier string) (string, error) {
	tiny.Lock()
	defer tiny.Unlock()
	if err := chargerTiny(dir); err != nil {
		return "", err
	}
	audio, err := echantillons(fichier)
	if err != nil {
		return "", err
	}
	msg, langue := make([]byte, 512), []byte("fr\x00")
	f, _, _ := tiny.dll.NewProc("tinyasr_file_new").Call(tiny.modeles, uintptr(unsafe.Pointer(&langue[0])), 4,
		uintptr(unsafe.Pointer(&msg[0])), uintptr(len(msg)))
	if f == 0 {
		return "", errors.New("TinyASR indisponible")
	}
	defer tiny.dll.NewProc("tinyasr_file_free").Call(f)
	tiny.dll.NewProc("tinyasr_file_push").Call(f, uintptr(unsafe.Pointer(&audio[0])), uintptr(len(audio)))
	tiny.dll.NewProc("tinyasr_file_finish").Call(f)
	texte := ""
	for {
		p, _, _ := tiny.dll.NewProc("tinyasr_file_next").Call(f)
		if p == 0 {
			return texte, nil
		}
		if texte, err = assembler(texte, texteC(p)); err != nil {
			return "", err
		}
	}
}
