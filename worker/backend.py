"""Adaptateurs ASR. Un seul moteur est chargé dans chaque processus."""
import os
import sys
from contextlib import redirect_stdout
from pathlib import Path
from moteur import modele_local, transcrire_limite
from filtres import nettoyer, vocabulaire


FAMILLES = {'parakeet': 'parakeet', 'cohere': 'cohere_asr_v2', 'cohere-nano': 'cohere_asr_v2'}
OPTIONS = {
    'parakeet': dict(chunk_duration=30, overlap_duration=2),
    # « clean » retire les hésitations et les répétitions.
    'cohere': dict(language='fr', transcript_mode='clean'),
    'cohere-nano': dict(language='fr', transcript_mode='clean'),
}
VOCABULAIRE = Path.home() / '.config/dictee/vocabulaire.txt'


class Backend:
    def __init__(self, modele):
        self.modele = modele
        self.chemin = modele_local(modele=modele)
        verrou = Path(__file__).resolve().parent / 'modeles.json'
        if verrou.exists() or (verrou.parent / '.version-installee').exists():
            from integrite import verifier_modele
            verifier_modele(modele, self.chemin, verrou)
        with redirect_stdout(sys.stderr):
            if modele == 'whisper':
                import mlx_whisper
                from mlx_whisper.tokenizer import get_tokenizer
                self.decode = mlx_whisper.transcribe
                self.tokenizer = get_tokenizer(True, num_languages=100, language='fr', task='transcribe')
            elif modele == 'tinyasr':
                from moteur_tinyasr import TinyASR
                self.model = TinyASR(self.chemin)
            else:
                from mlx_audio.stt.utils import load
                # Le nom du cache/snapshot ne permet pas toujours l'auto-détection.
                self.model = load(Path(self.chemin), strict=True, model_type=FAMILLES[modele])

    def transcrire(self, audio):
        # Les bibliothèques ne doivent jamais polluer le protocole JSON stdout.
        with redirect_stdout(sys.stderr):
            if self.modele == 'whisper':
                prompt, warning = vocabulaire(VOCABULAIRE, encoder=self.tokenizer.encode)
                if warning:
                    print(warning, file=sys.stderr)
                resultat, passes = transcrire_limite(self.decode, audio, dict(
                    path_or_hf_repo=self.chemin, language='fr', initial_prompt=prompt or None,
                    condition_on_previous_text=False, verbose=None))
                if os.environ.get('DICTEE_PROTOCOLE') == '2':
                    from filtres import nettoyer_segments
                    return nettoyer_segments(resultat['segments']), passes
                return nettoyer(s['text'] for s in resultat['segments']), passes
            if self.modele == 'tinyasr':
                return self.model.transcrire(audio), 1
            import mlx.core as mx
            resultat = self.model.generate(mx.array(audio), verbose=False, **OPTIONS[self.modele])
            # Les filtres anti-hallucination Whisper suppriment certaines phrases
            # légitimes : ne pas les appliquer aux autres familles de modèles.
            return resultat.text.strip(), 1
