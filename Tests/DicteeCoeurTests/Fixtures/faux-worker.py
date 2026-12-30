"""Processus contrôlé pour tester le protocole sans GPU."""
import os
import json
import signal
import sys
import time

mode = sys.argv[1] if len(sys.argv) > 1 else 'ok'
if mode == 'fin_lente':
    signal.signal(signal.SIGTERM, lambda *_: time.sleep(0.65))
if mode == 'demarrage_lent':
    time.sleep(0.7)
print(json.dumps({'ready': True}), flush=True)
for line in sys.stdin:
    try:
        q = json.loads(line)
    except ValueError:
        q = {'cmd': 'transcribe', 'path': line.strip(), 'id': 'legacy'}
    id_ = q['id']
    if q['cmd'] in ('warmup', 'purge'):
        if q['cmd'] == 'purge' and mode == 'purge_refusee':
            print(json.dumps({'id': id_, 'error': 'échec'}), flush=True)
            continue
        if mode == 'warmup_lent':
            time.sleep(0.6)
        print(json.dumps({'id': id_, 'done': q['cmd']}), flush=True)
        continue
    path = q['path']
    if mode == 'lent' or (mode == 'lent_chemin' and path.endswith('lent.wav')):
        time.sleep(10)
    if mode == 'reponse_lente' and path.endswith('lent.wav'):
        time.sleep(0.6)
    if mode == 'meurt':
        sys.exit(3)
    if mode == 'erreur' or (mode == 'erreur_parakeet' and os.environ.get('DICTEE_MODEL') == 'parakeet'):
        print(json.dumps({'id': id_, 'error': 'micro cassé'}), flush=True)
        continue
    if mode == 'perime':
        print(json.dumps({'id': 'ancienne-demande', 'text': 'ancienne dictée', 'sec': 0.1}), flush=True)
    print(json.dumps({'id': id_, 'text': os.environ.get('DICTEE_MODEL', '') if mode == 'modele' else 'bonjour ' + path.split('/')[-1], 'sec': 0.2}), flush=True)
