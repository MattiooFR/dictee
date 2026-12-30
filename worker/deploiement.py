"""Préparation et activation réversible du LaunchAgent, uniquement à l’installation."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import time

from integrite import ETAT, etat, manifeste, verifier_paquets
from moteur import MODELES, description_modele, modele_local

ETIQUETTE = "com.dugmedia.dictee"


def plist(racine):
    return plistlib.dumps({
        "Label": ETIQUETTE,
        "ProgramArguments": [str(racine / "Dictee.app/Contents/MacOS/Dictee")],
        "EnvironmentVariables": {"DICTEE_ROOT": str(racine), "DICTEE_JOURNAL": "1"},
        "RunAtLoad": True,
        "KeepAlive": True,
        # Sans ce réglage, macOS bride le processeur et le disque des agents : le modèle
        # met alors des dizaines de secondes à se charger sur un Mac chargé.
        "ProcessType": "Interactive",
        "Umask": 0o077,
        "StandardOutPath": "/dev/null",
        "StandardErrorPath": "/dev/null",
    })


def ecrire(chemin, contenu):
    chemin.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=chemin.parent, delete=False) as temp:
        temp.write(contenu)
        temp.flush()
        os.fsync(temp.fileno())
    os.replace(temp.name, chemin)


def valider(racine, ancien=None):
    worker = racine / 'worker'
    verifier_paquets(worker)
    contenus = {}
    etats = {}
    attendus = {}
    if ancien:
        ancien_verrou = ancien / 'worker/modeles.json'
        if ancien_verrou.is_file():
            # Une version peut changer la source d'un modèle : l'ancienne empreinte ne vaut plus.
            attendus = {nom: m for nom, m in json.loads(ancien_verrou.read_text()).items()
                        if nom in MODELES and m['repo'] == description_modele(nom)['repo']}
    for nom in MODELES:
        try:
            lieu = modele_local(modele=nom)
        except FileNotFoundError:
            if nom in attendus:
                raise
            continue
        reference = manifeste(nom, lieu)
        if nom in attendus and attendus[nom] != reference:
            raise ValueError(f'Révision ou empreintes différentes pour {nom}. Vérifier le cache avant mise à jour.')
        contenus[nom] = reference
        etats[nom] = {'chemin': str(lieu), 'fichiers': etat(lieu, reference['sha256'])}
    if not contenus:
        raise ValueError('Aucun modèle disponible')
    ecrire(worker / 'modeles.json', json.dumps(contenus, indent=2, sort_keys=True).encode())
    ecrire(worker / ETAT, json.dumps(etats, indent=2, sort_keys=True).encode())
    ecrire(worker / '.version-installee', b'1\n')
    return list(contenus)


def activer(fichier, contenu, executer=subprocess.run):
    domaine = f'gui/{os.getuid()}'
    service = f'{domaine}/{ETIQUETTE}'

    def present():
        return executer(['launchctl', 'print', service], capture_output=True).returncode == 0

    def charger():
        commande = ['launchctl', 'bootstrap', domaine, str(fichier)]
        try:
            executer(commande, check=True)
        except subprocess.CalledProcessError as exc:
            # launchd peut encore refuser le nouveau service juste après son retrait.
            if exc.returncode != 5 or present():
                raise
            time.sleep(0.5)
            executer(commande, check=True)

    precedent = fichier.read_bytes() if fichier.exists() else None
    if plistlib.loads(contenu).get('Label') != ETIQUETTE:
        raise ValueError('Identifiant de LaunchAgent inattendu')
    fichier.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=fichier.parent, suffix='.tmp') as candidat:
        candidat.write(contenu)
        candidat.flush()
        executer(['plutil', '-lint', candidat.name], check=True)
    sauvegarde = fichier.with_suffix('.precedent')
    retour = sauvegarde.read_bytes() if sauvegarde.exists() else None
    charge = False
    try:
        if precedent:
            ecrire(sauvegarde, precedent)
        ecrire(fichier, contenu)
        charge = present()
        if charge:
            executer(['launchctl', 'bootout', service], check=True)
            # bootout est asynchrone. Le même identifiant reste occupé durant l’arrêt.
            limite = time.monotonic() + 15
            while present():
                if time.monotonic() >= limite:
                    raise TimeoutError('Le service Dictée ne s’est pas arrêté dans le délai prévu.')
                time.sleep(0.1)
        charger()
    except BaseException:
        if retour is not None:
            ecrire(sauvegarde, retour)
        else:
            sauvegarde.unlink(missing_ok=True)
        if precedent:
            ecrire(fichier, precedent)
            if charge and not present():
                charger()
        else:
            fichier.unlink(missing_ok=True)
        raise


def main():
    fichier = Path.home() / 'Library/LaunchAgents' / (ETIQUETTE + '.plist')
    if sys.argv[1:] == ['--retour']:
        activer(fichier, fichier.with_suffix('.precedent').read_bytes())
        return
    racine = Path(__file__).resolve().parents[1]
    ancien = None
    if fichier.is_file():
        valeur = plistlib.loads(fichier.read_bytes()).get('EnvironmentVariables', {}).get('DICTEE_ROOT')
        if valeur:
            ancien = Path(valeur)
    noms = valider(racine, ancien)
    # Vérifier chaque moteur hors ligne avant d’interrompre la version active.
    for nom in noms:
        p = subprocess.run([sys.executable, str(racine / 'worker/transcribe.py')],
                           input='', text=True, capture_output=True, timeout=150,
                           env={'PATH': '/usr/bin:/bin', 'HOME': str(Path.home()),
                                'HF_HUB_OFFLINE': '1', 'PYTHONNOUSERSITE': '1',
                                'DICTEE_PROTOCOLE': '2', 'DICTEE_MODEL': nom})
        if p.returncode or not p.stdout.strip() or not json.loads(p.stdout.splitlines()[0]).get('ready'):
            raise RuntimeError(f'Préparation impossible pour {nom}. Version précédente conservée.')
    activer(fichier, plist(racine))


if __name__ == '__main__':
    main()
