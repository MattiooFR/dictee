//go:build windows && amd64

package main

import (
	"errors"
	"runtime"
	"syscall"
	"unsafe"
)

var winmm = systemDLL("winmm.dll")

type formatPCM struct {
	format, canaux          uint16
	frequence, debit        uint32
	alignement, bits, extra uint16
}
type waveHeader struct {
	data           *byte
	taille, recus  uint32
	user           uintptr
	flags, loops   uint32
	next, reserved uintptr
}
type micro struct {
	handle  uintptr
	entete  waveHeader
	pcm     []byte
	pins    runtime.Pinner
	prepare bool
}

func (m *micro) appel(nom string) uintptr {
	res, _, _ := winmm.NewProc(nom).Call(m.handle, uintptr(unsafe.Pointer(&m.entete)), unsafe.Sizeof(m.entete))
	return res
}
func demarrer() (*micro, error) {
	m := &micro{}
	fmt := formatPCM{1, 1, hz, hz * 2, 2, 16, 0}
	code, _, _ := winmm.NewProc("waveInOpen").Call(uintptr(unsafe.Pointer(&m.handle)), 0xffffffff, uintptr(unsafe.Pointer(&fmt)), 0, 0, 0)
	if code != 0 {
		return nil, errors.New("Micro indisponible. Vérifie les autorisations Windows.")
	}
	m.pcm = make([]byte, hz*2*180)
	m.entete = waveHeader{data: &m.pcm[0], taille: uint32(len(m.pcm))}
	// WinMM conserve les deux adresses jusqu’au retour du tampon.
	m.pins.Pin(&m.entete)
	m.pins.Pin(&m.pcm[0])
	m.prepare = m.appel("waveInPrepareHeader") == 0
	if m.prepare && m.appel("waveInAddBuffer") == 0 {
		code, _, _ = winmm.NewProc("waveInStart").Call(m.handle)
		if code == 0 {
			return m, nil
		}
	}
	m.arreter()
	return nil, errors.New("Impossible de démarrer le micro.")
}
func (m *micro) arreter() []byte {
	winmm.NewProc("waveInReset").Call(m.handle)
	if m.prepare {
		m.appel("waveInUnprepareHeader")
	}
	winmm.NewProc("waveInClose").Call(m.handle)
	m.pins.Unpin()
	if m.entete.recus > uint32(len(m.pcm)) {
		return nil
	}
	return m.pcm[:m.entete.recus]
}

var kernel = systemDLL("kernel32.dll")
var user = systemDLL("user32.dll")

func copier(hwnd uintptr, texte string) bool {
	units, err := syscall.UTF16FromString(texte)
	if err != nil {
		return false
	}
	h, _, _ := kernel.NewProc("GlobalAlloc").Call(2, uintptr(len(units)*2))
	if h == 0 {
		return false
	}
	ok := false
	defer func() {
		if !ok {
			kernel.NewProc("GlobalFree").Call(h)
		}
	}()
	addr, _, _ := kernel.NewProc("GlobalLock").Call(h)
	if addr == 0 {
		return false
	}
	kernel.NewProc("RtlMoveMemory").Call(addr, uintptr(unsafe.Pointer(&units[0])), uintptr(len(units)*2))
	kernel.NewProc("GlobalUnlock").Call(h)
	if v, _, _ := user.NewProc("OpenClipboard").Call(hwnd); v == 0 {
		return false
	}
	defer user.NewProc("CloseClipboard").Call()
	if v, _, _ := user.NewProc("EmptyClipboard").Call(); v == 0 {
		return false
	}
	v, _, _ := user.NewProc("SetClipboardData").Call(13, h) // CF_UNICODETEXT
	ok = v != 0
	return ok
}
func coller() bool {
	// INPUT x64 (union alignée sur 8 octets). Uniquement Ctrl+V, jamais Entrée.
	type input struct {
		kind, pad uint32
		key, scan uint16
		flags     uint32
		rest      [24]byte
	}
	keys := [4]input{{kind: 1, key: 17}, {kind: 1, key: 86}, {kind: 1, key: 86, flags: 2}, {kind: 1, key: 17, flags: 2}}
	n, _, _ := user.NewProc("SendInput").Call(4, uintptr(unsafe.Pointer(&keys[0])), unsafe.Sizeof(keys[0]))
	return n == 4
}
