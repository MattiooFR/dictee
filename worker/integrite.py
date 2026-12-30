"""Vérifications hors ligne. Les empreintes sont calculées sur les fichiers installés."""
import hashlib
import importlib.metadata
import json
from pathlib import Path

from moteur import description_modele

ETAT = 'modeles-etat.json'


def empreinte(fichier):
    with fichier.open('rb') as flux:
        return hashlib.file_digest(flux, 'sha256').hexdigest()


def paquets(verrou):
    resultat = {}
    for ligne in verrou.read_text().splitlines():
        if not ligne or ligne.startswith((' ', '#')):
            continue
        nom, version = ligne.split('==')
        paquet = importlib.metadata.distribution(nom)
        if paquet.version != version:
            raise ValueError(f'Version inattendue pour {nom}')
        h = hashlib.sha256()
        nombre = 0
        for relatif in sorted(paquet.files or []):
            if '..' in relatif.parts or relatif.is_absolute() or relatif.suffix == '.pyc':
                continue
            if any(p.endswith('.dist-info') for p in relatif.parts):
                continue
            fichier = Path(paquet.locate_file(relatif))
            h.update(f'{relatif}\0{empreinte(fichier)}\n'.encode())
            nombre += 1
        if not nombre:
            raise ValueError(f'Paquet sans fichiers vérifiables : {nom}')
        resultat[ligne] = h.hexdigest()
    return resultat


def verifier_paquets(dossier):
    attendu = json.loads((dossier / 'paquets-macos-arm64-py311.json').read_text())
    actuel = paquets(dossier / 'requirements.lock')
    if actuel != attendu:
        ecarts = [k for k in attendu.keys() | actuel.keys() if attendu.get(k) != actuel.get(k)]
        raise ValueError('Empreintes inattendues : ' + ', '.join(sorted(ecarts)))


def manifeste(modele, chemin):
    dossier = Path(chemin)
    spec = description_modele(modele)
    # Les poids peuvent être rangés dans un sous-dossier de la révision.
    revision = dossier.parents[len(Path(spec['dossier']).parts) - 1] if spec['dossier'] else dossier
    fichiers = {p.name: empreinte(p) for p in dossier.iterdir()
                if p.is_file() and p.suffix in {'.json', '.safetensors', '.npz', '.model', '.txt', '.vocab', '.gz'}}
    return {'repo': spec['repo'], 'revision': revision.name, 'sha256': fichiers}


def etat(chemin, fichiers):
    """Taille, date et identité des fichiers déjà contrôlés à l'installation."""
    infos = ((nom, (Path(chemin) / nom).stat()) for nom in sorted(fichiers))
    return {nom: [i.st_size, i.st_mtime_ns, i.st_ino] for nom, i in infos}


def inchange(modele, chemin, attendu, verrou):
    """Vrai si rien n'a bougé depuis le contrôle complet : inutile de relire 1,6 Go à chaque réveil."""
    try:
        memoire = json.loads(Path(verrou).with_name(ETAT).read_text())[modele]
        return memoire == {'chemin': str(chemin), 'fichiers': etat(chemin, attendu['sha256'])}
    except (OSError, ValueError, KeyError, TypeError):
        return False


def verifier_modele(modele, chemin, verrou):
    attendu = json.loads(Path(verrou).read_text()).get(modele)
    if attendu and inchange(modele, chemin, attendu, verrou):
        return
    if not attendu or attendu != manifeste(modele, chemin):
        raise ValueError(f'Modèle {modele} non validé ou modifié. Réinstaller la version attendue.')


if __name__ == '__main__':
    verifier_paquets(Path(__file__).resolve().parent)
