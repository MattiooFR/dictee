import json
from pathlib import Path
import plistlib
import subprocess
import sys

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from deploiement import activer, plist
from filtres import nettoyer_segments
from integrite import manifeste, verifier_modele


@pytest.mark.parametrize("phrase", ["À bientôt !", "Abonnez-vous", "Merci d'avoir regardé."])
def test_vraie_formule_et_silence(phrase):
    vocal = dict(text=phrase, avg_logprob=-0.3, no_speech_prob=0.01)
    assert nettoyer_segments([vocal]) == phrase
    assert nettoyer_segments([{**vocal, 'no_speech_prob': 0.8}]) == ''
    assert nettoyer_segments([{**vocal, 'avg_logprob': -1.2}]) == ''


def test_reference_legitime():
    texte = "Il faut consulter amara.org demain."
    assert nettoyer_segments([dict(text=texte), dict(text='À bientôt !')]) == texte + ' À bientôt !'


def test_verrou_modele(tmp_path):
    ref = tmp_path / 'v1'
    ref.mkdir()
    poids = ref / 'weights.safetensors'
    poids.write_bytes(b'contenu')
    verrou = tmp_path / 'modeles.json'
    verrou.write_text(json.dumps({'whisper': manifeste('whisper', ref)}))
    verifier_modele('whisper', ref, verrou)
    poids.write_bytes(b'')
    with pytest.raises(ValueError):
        verifier_modele('whisper', ref, verrou)
    poids.write_bytes(b'contenu')
    ref.rename(tmp_path / 'v2')
    with pytest.raises(ValueError):
        verifier_modele('whisper', tmp_path / 'v2', verrou)


@pytest.mark.parametrize('echec', ['plutil', 'bootout', 'bootstrap', None])
def test_mise_a_jour_reversible(tmp_path, echec):
    ancien = plist(tmp_path / 'avant')
    nouveau = tmp_path / 'Dictée & <tests>'
    fichier = tmp_path / 'agent.plist'
    fichier.write_bytes(ancien)
    actif = ancien
    fichier.with_suffix('.precedent').write_bytes(b'ancienne version')
    def executer(args, **kwargs):
        nonlocal actif
        cmd = args[1] if args[0] == 'launchctl' else args[0]
        if cmd == 'print':
            return subprocess.CompletedProcess(args, int(actif is None))
        if cmd == echec and (cmd == 'plutil' or fichier.read_bytes() != ancien):
            raise subprocess.CalledProcessError(1, args)
        if cmd == 'bootout':
            actif = None
        if cmd == 'bootstrap':
            actif = fichier.read_bytes()
    if echec:
        with pytest.raises(subprocess.CalledProcessError):
            activer(fichier, plist(nouveau), executer)
        assert actif == fichier.read_bytes() == ancien
        assert fichier.with_suffix('.precedent').read_bytes() == b'ancienne version'
    else:
        activer(fichier, plist(nouveau), executer)
        assert plistlib.loads(actif)['EnvironmentVariables']['DICTEE_ROOT'] == str(nouveau)
        assert fichier.with_suffix('.precedent').read_bytes() == ancien


@pytest.mark.parametrize('erreur_transitoire', [False, True])
def test_activation_attend_la_disparition_du_service(tmp_path, erreur_transitoire):
    ancien = plist(tmp_path / 'ancien')
    nouveau = plist(tmp_path / 'nouveau')
    fichier = tmp_path / 'agent.plist'
    fichier.write_bytes(ancien)
    polls = 0
    essais = 0
    actif = ancien

    def executer(args, **kwargs):
        nonlocal polls, essais, actif
        if args[0] == 'plutil':
            return
        if args[1] == 'print':
            if polls:
                polls -= 1
                return subprocess.CompletedProcess(args, 0)
            return subprocess.CompletedProcess(args, int(actif is None))
        if args[1] == 'bootout':
            actif = None
            polls = 2
        if args[1] == 'bootstrap':
            essais += 1
            if polls or (erreur_transitoire and essais == 1):
                raise subprocess.CalledProcessError(5, args)
            actif = fichier.read_bytes()

    activer(fichier, nouveau, executer)
    assert actif == nouveau
    assert essais == (2 if erreur_transitoire else 1)
    assert fichier.with_suffix('.precedent').read_bytes() == ancien


def test_changement_de_source_d_un_modele_ne_bloque_pas_la_mise_a_jour(tmp_path, monkeypatch):
    import deploiement
    racine, ancien = tmp_path / 'neuve', tmp_path / 'ancienne'
    for d in (racine, ancien):
        (d / 'worker').mkdir(parents=True)
    whisper = {'repo': deploiement.description_modele('whisper')['repo'], 'revision': 'a', 'sha256': {}}
    monkeypatch.setattr(deploiement, 'verifier_paquets', lambda _: None)
    monkeypatch.setattr(deploiement, 'manifeste', lambda nom, _: whisper)

    def local(modele):
        if modele != 'whisper':
            raise FileNotFoundError(modele)
        return '/whisper'
    monkeypatch.setattr(deploiement, 'modele_local', local)

    def verrou(contenu):
        (ancien / 'worker/modeles.json').write_text(json.dumps(contenu))
    # Le dépôt d'origine de Cohere a disparu : sa version précédente est ignorée.
    verrou({'whisper': whisper, 'cohere': {'repo': 'disparu/cohere', 'revision': 'x', 'sha256': {}}})
    assert deploiement.valider(racine, ancien) == ['whisper']
    # À source égale, un modèle disparu ou modifié bloque toujours.
    cohere = deploiement.description_modele('cohere')['repo']
    verrou({'whisper': whisper, 'cohere': {'repo': cohere, 'revision': 'x', 'sha256': {}}})
    with pytest.raises(FileNotFoundError):
        deploiement.valider(racine, ancien)
    verrou({'whisper': {**whisper, 'revision': 'b'}})
    with pytest.raises(ValueError, match='différentes'):
        deploiement.valider(racine, ancien)


def test_controle_rapide_puis_complet_si_un_fichier_bouge(tmp_path, monkeypatch):
    import os
    import integrite
    modele, verrou = tmp_path / 'modele', tmp_path / 'modeles.json'
    modele.mkdir()
    poids = modele / 'model.safetensors'
    poids.write_bytes(b'poids')
    reference = manifeste('cohere-nano', modele)
    verrou.write_text(json.dumps({'cohere-nano': reference}))
    memoire = {'chemin': str(modele), 'fichiers': integrite.etat(modele, reference['sha256'])}
    (tmp_path / integrite.ETAT).write_text(json.dumps({'cohere-nano': memoire}))
    lectures = []
    monkeypatch.setattr(integrite, 'manifeste', lambda *a: lectures.append(a) or manifeste(*a))
    verifier_modele('cohere-nano', modele, verrou)
    assert not lectures  # rien n'a bougé : le fichier n'est pas relu
    os.utime(poids, ns=(1, 1))
    verifier_modele('cohere-nano', modele, verrou)
    assert len(lectures) == 1  # date différente, contenu intact : contrôle complet, accepté
    poids.write_bytes(b'abime')  # même taille, autre contenu
    with pytest.raises(ValueError, match='modifié'):
        verifier_modele('cohere-nano', modele, verrou)
