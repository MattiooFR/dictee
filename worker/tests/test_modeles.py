"""Cache complet et routage des moteurs, sans réseau ni chargement de poids."""
from pathlib import Path
import sys
import pytest
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from moteur import modele_local


def cache_modele(tmp_path, repo, sous_dossier='', fichiers=()):
    root = tmp_path / ('models--' + repo.replace('/', '--'))
    (root / 'refs').mkdir(parents=True)
    (root / 'refs/main').write_text('abc123')
    snap = root / 'snapshots/abc123' / sous_dossier
    snap.mkdir(parents=True)
    for fichier in ('config.json', *fichiers):
        (snap / fichier).write_text('{}')
    return snap


def test_parakeet_exige_tokenizer(tmp_path):
    snap = cache_modele(tmp_path, 'mlx-community/parakeet-tdt-0.6b-v3', fichiers=['model.safetensors'])
    with pytest.raises(FileNotFoundError):
        modele_local(tmp_path, 'parakeet')
    (snap / 'tokenizer.model').write_text('tokenizer')
    assert modele_local(tmp_path, 'parakeet') == str(snap)


def test_cohere_exige_tokenizers(tmp_path):
    snap = cache_modele(tmp_path, 'mlx-community/cohere-transcribe-2.0-8bit', '',
        ['model.safetensors', 'tokenizer.json', 'tokenizer_config.json', 'processor_config.json'])
    assert modele_local(tmp_path, 'cohere') == str(snap)
    (snap / 'tokenizer.json').unlink()
    with pytest.raises(FileNotFoundError):
        modele_local(tmp_path, 'cohere')


def test_modele_inconnu_refuse(tmp_path):
    with pytest.raises(ValueError, match='inconnu'):
        modele_local(tmp_path, '../../autre')


def test_chargement_strict_et_options_natives(monkeypatch):
    import types
    import numpy as np
    import backend
    from mlx_audio.stt import utils
    appels, types_demandes = [], []
    class Modele:
        def generate(self, audio, **options):
            appels.append(options)
            return types.SimpleNamespace(text=' À bientôt. ')
    def load(path, **options):
        assert isinstance(path, Path)
        assert options['strict'] is True  # pas de poids manquants silencieusement ignorés
        types_demandes.append(options['model_type'])
        return Modele()
    monkeypatch.setattr(backend, 'modele_local', lambda **kw: '/modele-local')
    monkeypatch.setattr(utils, 'load', load)
    for nom in ['cohere', 'parakeet', 'cohere-nano']:
        moteur = backend.Backend(nom)
        assert moteur.transcrire(np.zeros(16000, dtype=np.float32)) == ('À bientôt.', 1)
    assert appels[0] == {'verbose': False, 'language': 'fr', 'transcript_mode': 'clean'}
    assert appels[1]['chunk_duration'] == 30
    assert 'initial_prompt' not in appels[1]
    assert appels[2] == {'verbose': False, 'language': 'fr', 'transcript_mode': 'clean'}
    assert types_demandes == ['cohere_asr_v2', 'parakeet', 'cohere_asr_v2']


def test_comparaison_remonte_une_erreur_de_modele(monkeypatch, tmp_path):
    import types
    import comparer
    monkeypatch.setattr(comparer.subprocess, 'run', lambda *a, **kw:
                        types.SimpleNamespace(stdout='{"fatal":"poids incompatibles"}\n',
                                              stderr='', returncode=1))
    with pytest.raises(RuntimeError, match='poids incompatibles'):
        comparer.comparer(tmp_path / 'audio.wav', 'cohere')


def test_installeur_sans_argument_reutilise_whisper_et_le_secours(tmp_path):
    import os
    import subprocess
    snap = cache_modele(tmp_path, 'mlx-community/whisper-large-v3-turbo', fichiers=['weights.safetensors'])
    secours = cache_modele(tmp_path, 'TelegramMessenger/TinyASR', 'models', ['fr-de.tzf.gz', 'silero_vad.onnx.gz'])
    result = subprocess.run([sys.executable, str(Path(__file__).resolve().parents[1] / 'installer_modele.py')],
                            capture_output=True, text=True, timeout=10,
                            env={**os.environ, 'HF_HUB_CACHE': str(tmp_path), 'HF_HUB_OFFLINE': '1'})
    assert result.returncode == 0, result.stderr
    assert str(snap) in result.stdout
    assert str(secours) in result.stdout


def test_tinyasr_range_dans_un_sous_dossier(tmp_path):
    from integrite import manifeste
    snap = cache_modele(tmp_path, 'TelegramMessenger/TinyASR', 'models', ['fr-de.tzf.gz'])
    with pytest.raises(FileNotFoundError):
        modele_local(tmp_path, 'tinyasr')
    (snap / 'silero_vad.onnx.gz').write_text('vad')
    assert modele_local(tmp_path, 'tinyasr') == str(snap)
    m = manifeste('tinyasr', snap)
    assert m['revision'] == 'abc123'  # la révision, pas le nom du sous-dossier
    assert {'fr-de.tzf.gz', 'silero_vad.onnx.gz'} <= set(m['sha256'])


def test_tinyasr_ne_telecharge_que_le_francais(monkeypatch):
    import huggingface_hub
    import installer_modele
    demandes, essais = [], []
    def local(modele):
        essais.append(modele)
        if len(essais) == 1:
            raise FileNotFoundError()
        return '/modele'
    monkeypatch.setattr(installer_modele, 'modele_local', local)
    monkeypatch.setattr(huggingface_hub, 'snapshot_download', lambda **kw: demandes.append(kw))
    assert installer_modele.installer('tinyasr') == '/modele'
    assert demandes == [{'repo_id': 'TelegramMessenger/TinyASR',
                         'allow_patterns': ['models/fr-de.tzf.gz', 'models/silero_vad.onnx.gz']}]


def test_bibliotheque_tinyasr_fournie_et_intacte(tmp_path):
    import moteur_tinyasr
    assert moteur_tinyasr.charger_bibliotheque().tinyasr_version() == moteur_tinyasr.VERSION
    copie = tmp_path / 'libtinyasr.dylib'
    copie.write_bytes(moteur_tinyasr.BIBLIOTHEQUE.read_bytes() + b'x')
    with pytest.raises(ValueError, match='modifiée'):
        moteur_tinyasr.charger_bibliotheque(copie)


def test_tinyasr_assemble_les_mots():
    from moteur_tinyasr import assembler
    assert assembler([]) == ''
    assert assembler([{'text': 'Bonjour'}, {'text': 'à'}, {'text': 'tous.'}]) == 'Bonjour à tous.'
    assert assembler([{'text': 'l’'}, {'text': 'été', 'join': True}]) == 'l’été'
