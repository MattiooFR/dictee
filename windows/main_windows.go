//go:build windows && amd64

package main

import (
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"syscall"
	"time"
	"unsafe"
)

type classe struct {
	taille, style                  uint32
	proc                           uintptr
	classeExtra, fenetreExtra      int32
	instance, icone, curseur, fond uintptr
	menu, nom                      *uint16
	petiteIcone                    uintptr
}
type msg struct {
	hwnd               uintptr
	id                 uint32
	w, l               uintptr
	temps, x, y, prive uint32
}

const (
	f8             = 0x77
	retour         = 0x8001
	boutonCopier   = 101
	boutonReprise  = 102
	boutonFichiers = 103
	listeMoteurs   = 104
)

var (
	fenetre, statut, copie, reprise, liste, police, instance uintptr
	phase                                                    etat
	enregistrement                                           *micro
	debut                                                    time.Time
	dossier, attente, dernier                                string
	resultats                                                = make(chan resultat, 1)
	disponible                                               bool
)

type resultat struct {
	texte string
	err   error
	auto  bool
}

func ptr(s string) *uint16 { return syscall.StringToUTF16Ptr(s) }
func alerte(s string) {
	user.NewProc("MessageBoxW").Call(0, uintptr(unsafe.Pointer(ptr(s))), uintptr(unsafe.Pointer(ptr("Dictée"))), 0x30)
}
func message(s string) {
	user.NewProc("SetWindowTextW").Call(statut, uintptr(unsafe.Pointer(ptr(s))))
}
func etatBoutons() {
	for id, actif := range map[uintptr]bool{copie: dernier != "" && phase == repos, liste: phase == repos, reprise: phase == repos && enAttente(attente) != ""} {
		var v uintptr
		if actif {
			v = 1
		}
		user.NewProc("EnableWindow").Call(id, v)
	}
}
func controle(cl, texte string, x, y, w, h, id uintptr) uintptr {
	style := uintptr(0x50000000)
	if cl == "BUTTON" {
		style |= 0x10000
	}
	if cl == "COMBOBOX" {
		style |= 0x210003 // CBS_DROPDOWNLIST, défilement, accès au clavier
	}
	c, _, _ := user.NewProc("CreateWindowExW").Call(0, uintptr(unsafe.Pointer(ptr(cl))), uintptr(unsafe.Pointer(ptr(texte))), style, x, y, w, h, fenetre, id, instance, 0)
	user.NewProc("SendMessageW").Call(c, 0x30, police, 1)
	return c
}
func moteurChoisi() int {
	i, _, _ := user.NewProc("SendMessageW").Call(liste, 0x147, 0, 0) // CB_GETCURSEL
	return min(int(uint32(i)), len(moteurs)-1)
}
func remplirMoteurs() {
	for _, m := range moteurs {
		titre := "Moteur : " + m.titre
		if m.manque(dossierProgramme()) != "" {
			titre += " (à installer, voir le guide)"
		}
		user.NewProc("SendMessageW").Call(liste, 0x143, 0, uintptr(unsafe.Pointer(ptr(titre)))) // CB_ADDSTRING
	}
	user.NewProc("SendMessageW").Call(liste, 0x14e, uintptr(moteurInitial(dossier, dossierProgramme())), 0) // CB_SETCURSEL
}
func lancer(fichier string, pcm []byte) {
	phase = traitement
	etatBoutons()
	message("Transcription locale en cours…")
	choix := moteurs[moteurChoisi()]
	go func() {
		r := resultat{auto: fichier == ""}
		if r.auto {
			fichier, r.err = sauver(attente, pcm)
			if r.err != nil {
				r.err = errors.New("Capture non sauvegardée. Vérifie le micro et l’espace disque.")
			}
		}
		if r.err == nil {
			r.texte, r.err = transcrire(fichier, func(wav string) (string, error) { return moteur(wav, choix) })
			if r.err != nil && r.texte == "" {
				r.err = errors.New(r.err.Error() + " Audio conservé dans En-attente.")
			}
		}
		resultats <- r
		user.NewProc("PostMessageW").Call(fenetre, retour, 0, 0)
	}()
}
func terminer() {
	user.NewProc("KillTimer").Call(fenetre, 1)
	pcm := enregistrement.arreter()
	enregistrement = nil
	lancer("", pcm)
}
func afficher(r resultat) {
	phase = repos
	defer etatBoutons()
	if r.texte != "" {
		dernier = r.texte
	}
	if r.err != nil {
		if r.texte != "" {
			message("Sauvegarde incomplète. Copie le texte avant de quitter. Audio conservé.")
		}
		if r.texte == "" {
			message(r.err.Error())
		}
		return
	}
	if !r.auto {
		message("Transcription récupérée. Clique sur Copier le texte.")
		return
	}
	if !copier(fenetre, r.texte) {
		message("Presse-papier occupé. Clique sur Copier le texte.")
		return
	}
	actif, _, _ := user.NewProc("GetForegroundWindow").Call()
	if actif == 0 || actif == fenetre || !coller() {
		message("Texte copié. Utilise Ctrl+V dans ton éditeur.")
		return
	}
	message("Ctrl+V envoyé. Texte sauvegardé dans Historique.")
}
func gerer(hwnd uintptr, id uint32, w, l uintptr) uintptr {
	switch id {
	case 0x0312: // WM_HOTKEY
		if phase != repos || w != 1 {
			return 0
		}
		m, err := demarrer()
		if err != nil {
			message(err.Error())
			return 0
		}
		enregistrement = m
		phase = ecoute
		debut = time.Now()
		message("●  Enregistrement… Relâche F8 pour transcrire.")
		etatBoutons()
		if v, _, _ := user.NewProc("SetTimer").Call(hwnd, 1, 25, 0); v == 0 {
			terminer()
		}
	case 0x0113: // WM_TIMER
		if phase == ecoute && w == 1 {
			touche, _, _ := user.NewProc("GetAsyncKeyState").Call(f8)
			if phase.terminer(touche&0x8000 != 0, time.Since(debut)) {
				terminer()
			}
		}
	case retour:
		select {
		case r := <-resultats:
			afficher(r)
		default:
		}
	case 0x0111: // WM_COMMAND
		switch w & 0xffff {
		case listeMoteurs:
			if w>>16 == 1 { // CBN_SELCHANGE
				i := moteurChoisi()
				if f := moteurs[i].manque(dossierProgramme()); f != "" {
					message("Il manque " + f + ". Le guide explique comment l’installer.")
				} else if retenirMoteur(dossier, i) != nil {
					message("Choix gardé jusqu’à la fermeture seulement.")
				} else {
					message("Prêt avec " + moteurs[i].titre + ".")
				}
			}
		case boutonCopier:
			if dernier != "" && copier(hwnd, dernier) {
				message("Texte copié.")
			} else {
				message("Copie impossible. Réessaie.")
			}
		case boutonReprise:
			if f := enAttente(attente); phase == repos && f != "" {
				lancer(f, nil)
			}
		case boutonFichiers:
			explorer := exec.Command(filepath.Join(os.Getenv("SystemRoot"), "explorer.exe"), dossier)
			if err := explorer.Start(); err != nil {
				message("Dossier inaccessible.")
			} else {
				go explorer.Wait()
			}
		}
	case 0x0010: // WM_CLOSE
		if phase == ecoute {
			terminer()
			return 0
		}
		if phase == traitement {
			message("Attends la fin de la transcription pour quitter.")
			return 0
		}
		user.NewProc("DestroyWindow").Call(hwnd)
	case 0x0002:
		if disponible {
			user.NewProc("UnregisterHotKey").Call(hwnd, 1)
		}
		user.NewProc("PostQuitMessage").Call(0)
	default:
		r, _, _ := user.NewProc("DefWindowProcW").Call(hwnd, uintptr(id), w, l)
		return r
	}
	return 0
}

func main() {
	runtime.LockOSThread()
	mutex, _, e := kernel.NewProc("CreateMutexW").Call(0, 0, uintptr(unsafe.Pointer(ptr("Local\\DicteeDugmediaWindows"))))
	if mutex == 0 || e == syscall.Errno(183) {
		alerte("Dictée est déjà ouverte ou indisponible.")
		return
	}
	defer kernel.NewProc("CloseHandle").Call(mutex)
	base, err := os.UserCacheDir()
	if err != nil {
		alerte("Dossier utilisateur introuvable.")
		return
	}
	dossier = filepath.Join(base, "Dictee")
	attente = filepath.Join(dossier, "En-attente")
	if os.MkdirAll(attente, 0700) != nil {
		alerte("Impossible de créer le dossier de Dictée.")
		return
	}
	instance, _, _ = kernel.NewProc("GetModuleHandleW").Call(0)
	curseur, _, _ := user.NewProc("LoadCursorW").Call(0, 32512)
	c := classe{proc: syscall.NewCallback(gerer), instance: instance, curseur: curseur, fond: 16, nom: ptr("DicteeLocale")}
	c.taille = uint32(unsafe.Sizeof(c))
	atom, _, _ := user.NewProc("RegisterClassExW").Call(uintptr(unsafe.Pointer(&c)))
	if atom == 0 {
		alerte("Création de la fenêtre impossible.")
		return
	}
	fenetre, _, _ = user.NewProc("CreateWindowExW").Call(0, atom, uintptr(unsafe.Pointer(ptr("Dictée  ·  Windows bêta"))), 0x00ca0000, 0x80000000, 0x80000000, 550, 308, 0, 0, instance, 0)
	if fenetre == 0 {
		alerte("Fenêtre indisponible.")
		return
	}
	gdi := systemDLL("gdi32.dll")
	police, _, _ = gdi.NewProc("CreateFontW").Call(0xffffffee, 0, 0, 0, 400, 0, 0, 0, 1, 0, 0, 5, 0, uintptr(unsafe.Pointer(ptr("Segoe UI"))))
	defer gdi.NewProc("DeleteObject").Call(police)
	controle("STATIC", "Maintiens F8 dans ton éditeur, parle, puis relâche.", 20, 18, 495, 25, 0)
	controle("STATIC", "Le texte est collé à l’endroit actif. Limite de 3 minutes.", 20, 45, 495, 25, 0)
	statut = controle("STATIC", "Prêt. Tu peux réduire cette fenêtre.", 20, 86, 495, 70, 0)
	liste = controle("COMBOBOX", "", 20, 160, 490, 200, listeMoteurs)
	remplirMoteurs()
	copie = controle("BUTTON", "Copier le texte", 20, 210, 142, 38, boutonCopier)
	reprise = controle("BUTTON", "Réessayer le dernier", 174, 210, 185, 38, boutonReprise)
	controle("BUTTON", "Mes fichiers", 371, 210, 140, 38, boutonFichiers)
	etatBoutons()
	v, _, _ := user.NewProc("RegisterHotKey").Call(fenetre, 1, 0x4000, f8)
	disponible = v != 0
	if !disponible {
		message("F8 est déjà utilisé. Libère le raccourci puis relance Dictée.")
	}
	user.NewProc("ShowWindow").Call(fenetre, 5)
	var m msg
	for {
		n, _, _ := user.NewProc("GetMessageW").Call(uintptr(unsafe.Pointer(&m)), 0, 0, 0)
		if int32(n) <= 0 {
			break
		}
		if v, _, _ := user.NewProc("IsDialogMessageW").Call(fenetre, uintptr(unsafe.Pointer(&m))); v != 0 {
			continue
		}
		user.NewProc("TranslateMessage").Call(uintptr(unsafe.Pointer(&m)))
		user.NewProc("DispatchMessageW").Call(uintptr(unsafe.Pointer(&m)))
	}
}
