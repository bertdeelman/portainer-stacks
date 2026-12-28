#!/usr/bin/env bash
# Verhuist één stack van media4 naar server2, volledig via scripts.
# Draai op MacBert vanuit de repo.
#
# Gebruik: tools/migrate-stack-server2.sh <stacknaam> [--delete-source]
#
# Werking:
#  1. leest de stack en env-variabelen uit Portainer op media4
#  2. zet DOCKER_DIR op /volume1/docker en HOMEPAGE_HOST op 192.168.1.77
#  3. stopt de stack op media4
#  4. kopieert de datamap als die bestaat (eigenaar = PUID:PGID)
#  5. maakt de stack aan op server2 (endpoint 3)
#  6. controleert of de containers draaien
#  7. verwijdert de stack op media4 alleen met --delete-source
set -euo pipefail

STACK="${1:?gebruik: migrate-stack-server2.sh <stacknaam> [--delete-source]}"
DELETE="${2:-}"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
SECRETS="$REPO/secrets.env"
M4="http://media4.local:9000"
S2_IP="192.168.1.77"
S2_URL="https://192.168.1.77:9443"
ENV_FILE="$(mktemp)"

TOKEN="$(grep '^PORTAINER_TOKEN_MEDIA4=' "$SECRETS" | cut -d= -f2-)"
api() { curl -s -H "X-API-Key: $TOKEN" "$M4$1"; }

echo "[1/6] stack $STACK ophalen uit Portainer op media4"
SID="$(api /api/stacks | python3 -c "
import json,sys
s=[x for x in json.load(sys.stdin) if x['Name']=='$STACK' and x['EndpointId']==2]
print(s[0]['Id'] if s else '')")"
if [ -z "$SID" ]; then echo "Stack $STACK niet gevonden op media4 (endpoint 2)." >&2; exit 1; fi

api /api/stacks | python3 -c "
import json,sys
s=[x for x in json.load(sys.stdin) if x['Name']=='$STACK' and x['EndpointId']==2][0]
for e in s.get('Env') or []:
    v=e['value']
    if e['name']=='DOCKER_DIR': v='/volume1/docker'
    v=v.replace('192.168.1.66','$S2_IP').replace('media4.local','$S2_IP')
    print(e['name']+'='+v)" > "$ENV_FILE"
cat "$ENV_FILE"

PUID="$(grep '^PUID=' "$ENV_FILE" | cut -d= -f2- || true)"
PGID="$(grep '^PGID=' "$ENV_FILE" | cut -d= -f2- || true)"
PUID="${PUID:-1000}"
PGID="${PGID:-1000}"

echo "[2/6] stack stoppen op media4"
curl -s -X POST -H "X-API-Key: $TOKEN" "$M4/api/stacks/$SID/stop?endpointId=2" -o /dev/null -w "HTTP %{http_code}\n"

echo "[3/6] datamap kopiëren (als die bestaat)"
if ssh -o BatchMode=yes admin-bert@media4.local "test -d /volume2/docker/$STACK"; then
    "$REPO/tools/copy-data.sh" "$STACK" "$PUID:$PGID"
else
    echo "Geen datamap voor $STACK op media4, overgeslagen."
fi

echo "[4/6] stack aanmaken op server2"
mapfile -t VARS < "$ENV_FILE"
(cd "$REPO" && SSL_CERT_FILE="$HOME/portainer-server2.pem" PORTAINER_URL="$S2_URL" \
    python3 tools/create-stack.py "$STACK@3" "${VARS[@]}")

echo "[5/6] containers controleren op server2"
ssh -t -o BatchMode=no admin-bert@$S2_IP "sudo env PATH=\$PATH:/usr/local/bin:/var/packages/ContainerManager/target/usr/bin docker ps --filter label=com.docker.compose.project=$STACK --format '{{.Names}} {{.Status}} {{.Ports}}'"

if [ "$DELETE" = "--delete-source" ]; then
    echo "[6/6] stack verwijderen op media4"
    curl -s -X DELETE -H "X-API-Key: $TOKEN" "$M4/api/stacks/$SID?endpointId=2" -o /dev/null -w "HTTP %{http_code}\n"
else
    echo "[6/6] media4-stack blijft staan. Verwijderen doe je met --delete-source, na controle."
fi
rm -f "$ENV_FILE"
