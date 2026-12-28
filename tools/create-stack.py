#!/usr/bin/env python3
"""Maakt een nieuwe Git (repository) stack aan op een Portainer-endpoint, vanuit deze repo.

Gebruik:
  python3 create-stack.py <stacknaam>@<endpointId> [KEY=VALUE ...]

Voorbeeld (dockerproxy op server2, endpoint 3):
  python3 create-stack.py dockerproxy@3 DOCKERPROXY_TAG=latest DOCKERPROXY_BIND_IP=192.168.1.77 DOCKERPROXY_PORT=2375

Omgevingsvariabelen:
  PORTAINER_URL     standaard http://localhost:9000
  PORTAINER_TOKEN   Portainer access token (verplicht)
  GIT_TOKEN         GitHub PAT (verplicht)
  GIT_USERNAME      standaard bertdeelman

Werking:
  1. slaat over als er al een stack met die naam op dat endpoint bestaat
  2. controleert dat alle variabelen uit <stack>/.env.example zijn opgegeven
  3. maakt de stack aan vanuit <stack>/docker-compose.yml in deze repo (branch main)
"""
import json, os, sys, urllib.request, urllib.error

URL = os.environ.get('PORTAINER_URL', 'http://localhost:9000').rstrip('/')
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import load_secrets
load_secrets.load(URL)
TOKEN = os.environ.get('PORTAINER_TOKEN') or sys.exit('PORTAINER_TOKEN ontbreekt')
GIT_TOKEN = os.environ.get('GIT_TOKEN') or sys.exit('GIT_TOKEN ontbreekt')
GIT_USERNAME = os.environ.get('GIT_USERNAME', 'bertdeelman')
REPO_URL = 'https://github.com/bertdeelman/portainer-stacks'
REPO_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def api(method, path, body=None):
    req = urllib.request.Request(URL + path, method=method,
                                 data=json.dumps(body).encode() if body is not None else None,
                                 headers={'X-API-Key': TOKEN, 'Content-Type': 'application/json'})
    try:
        with urllib.request.urlopen(req, timeout=300) as r:
            raw = r.read()
            return json.loads(raw) if raw else None
    except urllib.error.HTTPError as e:
        raise SystemExit(f'API-fout {e.code} bij {method} {path}: {e.read().decode()[:500]}')


if len(sys.argv) < 2 or '@' not in sys.argv[1]:
    sys.exit(__doc__)

name, _, ep = sys.argv[1].partition('@')
endpoint = int(ep)
values = dict(a.split('=', 1) for a in sys.argv[2:])

stacks = api('GET', '/api/stacks')
if any(s['Name'] == name and s.get('EndpointId') == endpoint for s in stacks):
    print(f'[{name}@{endpoint}] bestaat al op dit endpoint, overgeslagen')
    sys.exit(0)

example = os.path.join(REPO_DIR, name, '.env.example')
compose = os.path.join(name, 'docker-compose.yml')
if not os.path.exists(os.path.join(REPO_DIR, compose)):
    sys.exit(f'[{name}] {compose} niet gevonden in de repo')

need = {l.split('=', 1)[0] for l in open(example) if '=' in l} if os.path.exists(example) else set()
missing = sorted(need - set(values))
if missing:
    sys.exit(f'[{name}] ontbrekende variabelen: {", ".join(missing)}')

env = [{'name': k, 'value': v} for k, v in values.items()]
body = {'name': name, 'repositoryURL': REPO_URL, 'repositoryReferenceName': 'refs/heads/main',
        'composeFile': compose, 'env': env, 'repositoryAuthentication': True,
        'repositoryUsername': GIT_USERNAME, 'repositoryPassword': GIT_TOKEN}
print(f'[{name}] nieuwe Git-stack aanmaken op endpoint {endpoint}...')
new = api('POST', f'/api/stacks/create/standalone/repository?endpointId={endpoint}', body)
print(f'[{name}] klaar: stack {new["Id"]}, status {new.get("Status")}')
