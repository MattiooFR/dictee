"""TinyASR (Telegram) par son interface C. Calcul sur le processeur, sans MLX.

La bibliothèque fournie dans lib/ vient du dépôt officiel, voir construire_tinyasr.sh.
"""
import ctypes
import gzip
import hashlib
import json
import subprocess
from pathlib import Path

BIBLIOTHEQUE = Path(__file__).resolve().parent / 'lib/libtinyasr.dylib'
EMPREINTE = '6b8fd4721fe9a7795af982f84a21a35f45e567e2abb8b2006daf59eef5eff448'
VERSION = 10  # interface C et format des modèles
FAISCEAU = 4  # largeur de recherche conseillée par les auteurs
TAILLE_ERREUR = 512


def assembler(mots):
    """Un mot marqué « join » se colle au précédent, sans espace."""
    texte = ''
    for mot in mots:
        texte += mot['text'] if mot.get('join') or not texte else ' ' + mot['text']
    return texte.strip()


def coeurs_rapides():
    # Mélanger cœurs rapides et lents ralentit : les étapes attendent le plus lent.
    try:
        sortie = subprocess.run(['/usr/sbin/sysctl', '-n', 'hw.perflevel0.physicalcpu'],
                                capture_output=True, text=True, timeout=2).stdout
        return max(1, min(4, int(sortie)))
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return 1


def charger_bibliotheque(chemin=BIBLIOTHEQUE):
    if hashlib.sha256(Path(chemin).read_bytes()).hexdigest() != EMPREINTE:
        raise ValueError('Bibliothèque TinyASR modifiée. Réinstaller Dictée.')
    lib = ctypes.CDLL(str(chemin))
    p, texte, taille = ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t
    for nom, resultat, arguments in (
        ('tinyasr_version', ctypes.c_uint32, []),
        ('tinyasr_load', p, [texte, taille, texte, taille, texte, taille]),
        ('tinyasr_set_threads', None, [p, ctypes.c_uint32]),
        ('tinyasr_free', None, [p]),
        ('tinyasr_file_new', p, [p, texte, ctypes.c_uint32, texte, taille]),
        ('tinyasr_file_push', None, [p, ctypes.POINTER(ctypes.c_float), taille]),
        ('tinyasr_file_finish', None, [p]),
        ('tinyasr_file_next', texte, [p]),
        ('tinyasr_file_free', None, [p]),
    ):
        fonction = getattr(lib, nom)
        fonction.restype, fonction.argtypes = resultat, arguments
    if lib.tinyasr_version() != VERSION:
        raise ValueError('Version de TinyASR inattendue')
    return lib


class TinyASR:
    def __init__(self, dossier):
        self.lib = charger_bibliotheque()
        asr, vad = (gzip.decompress((Path(dossier) / f).read_bytes())
                    for f in ('fr-de.tzf.gz', 'silero_vad.onnx.gz'))
        erreur = ctypes.create_string_buffer(TAILLE_ERREUR)
        self.modeles = self.lib.tinyasr_load(asr, len(asr), vad, len(vad), erreur, TAILLE_ERREUR)
        if not self.modeles:
            raise ValueError('TinyASR : ' + erreur.value.decode(errors='replace'))
        self.lib.tinyasr_set_threads(self.modeles, coeurs_rapides())

    def transcrire(self, audio):
        import numpy as np
        audio = np.ascontiguousarray(audio, dtype=np.float32)
        erreur = ctypes.create_string_buffer(TAILLE_ERREUR)
        fichier = self.lib.tinyasr_file_new(self.modeles, b'fr', FAISCEAU, erreur, TAILLE_ERREUR)
        if not fichier:
            raise ValueError('TinyASR : ' + erreur.value.decode(errors='replace'))
        try:
            self.lib.tinyasr_file_push(
                fichier, audio.ctypes.data_as(ctypes.POINTER(ctypes.c_float)), len(audio))
            self.lib.tinyasr_file_finish(fichier)
            mots = []
            while (morceau := self.lib.tinyasr_file_next(fichier)) is not None:
                mots += json.loads(morceau)
            return assembler(mots)
        finally:
            self.lib.tinyasr_file_free(fichier)
