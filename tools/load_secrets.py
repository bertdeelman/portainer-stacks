"""Laadt tokens uit ../secrets.env (lokaal, niet in Git) als ze niet al in de omgeving staan.

Kiest het juiste Portainer-token op basis van de URL:
  192.168.1.77 (server2) -> PORTAINER_TOKEN_SERVER2
  anders (media4)        -> PORTAINER_TOKEN_MEDIA4
"""
import os
from pathlib import Path


def load(url):
    path = Path(__file__).resolve().parent.parent / 'secrets.env'
    if path.exists():
        for line in path.read_text().splitlines():
            if '=' in line and not line.lstrip().startswith('#'):
                k, v = line.split('=', 1)
                os.environ.setdefault(k.strip(), v.strip())
    key = 'PORTAINER_TOKEN_SERVER2' if '192.168.1.77' in url else 'PORTAINER_TOKEN_MEDIA4'
    if not os.environ.get('PORTAINER_TOKEN') and os.environ.get(key):
        os.environ['PORTAINER_TOKEN'] = os.environ[key]
