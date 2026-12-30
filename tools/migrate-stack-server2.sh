#!/usr/bin/env bash
# Verhuist één stack van media4 naar server2. Draai op MacBert vanuit de repo.
#
# Gebruik: tools/migrate-stack-server2.sh <stacknaam> [--delete-source]
#
# Werking (twee kopieerronden, korte downtime):
#  1. env-variabelen ophalen uit Portainer op media4 (DOCKER_DIR en HOMEPAGE_HOST omgezet)
#  2. kopie-ronde 1 terwijl de stack nog draait
#  3. stack stoppen op media4
#  4. kopie-ronde 2 (alleen het verschil)
#  5. stack aanmaken op server2 (endpoint 3)
#  6. controleren of de containers draaien
#  7. media4-stack verwijderen, alleen met --delete-source
set -euo pipefail

STACK="${1:?gebruik: migrate-stack-server2.sh <stacknaam> [--delete-source]}"
DELETE=""; NEWDATA=""
for a in "${@:2}"; do case "$a" in --delete-source) DELETE=1;; --nieuwe-data) NEWDATA=1;; esac; done
REPO="$(cd "$(dirname "$0")/.." && pwd)"
SECRETS="$REPO/secrets.env"
M4="http://media4.local:9000"
S2_IP="192.168.1.77"
S2_URL="https://192.168.1.77:9443"
ENV_FILE="$(mktemp)"

TOKEN="$(grep '^PORTAINER_TOKEN_MEDIA4=' "$SECRETS" | cut -d= -f2-)"
api() { curl -s -H "X-API-Key: $TOKEN" "$M4$1"; }

echo "[1/7] stack $STACK ophalen uit Portainer op media4"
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

has_data() { [ -z "$NEWDATA" ] && ssh -o BatchMode=yes admin-bert@media4.local "test -d /volume2/docker/$STACK"; }

echo "[2/7] kopie-ronde 1 (stack draait nog)"
if has_data; then "$REPO/tools/copy-data.sh" "$STACK" "$PUID:$PGID"; else echo "Geen datamap, overgeslagen."; fi

echo "[3/7] stack stoppen op media4"
if [ -z "$NEWDATA" ]; then curl -s -X POST -H "X-API-Key: $TOKEN" "$M4/api/stacks/$SID/stop?endpointId=2" -o /dev/null -w "HTTP %{http_code}\n"; else echo "nieuwe data: media4-stack blijft draaien"; fi

echo "[4/7] kopie-ronde 2 (verschil)"
if has_data; then "$REPO/tools/copy-data.sh" "$STACK" "$PUID:$PGID"; fi

echo "[5/7] stack aanmaken op server2"
mapfile -t VARS < "$ENV_FILE"
(cd "$REPO" && SSL_CERT_FILE="$HOME/portainer-server2.pem" PORTAINER_URL="$S2_URL" \
    python3 tools/create-stack.py "$STACK@3" "${VARS[@]}")

echo "[6/7] containers controleren op server2"
ssh -t admin-bert@$S2_IP "sudo env PATH=\$PATH:/usr/local/bin:/var/packages/ContainerManager/target/usr/bin docker ps -a --filter label=com.docker.compose.project=$STACK --format '{{.Names}} {{.Status}} {{.Ports}}'"

if [ -n "$DELETE" ]; then
    echo "[7/7] media4-stack verwijderen"
    curl -s -X DELETE -H "X-API-Key: $TOKEN" "$M4/api/stacks/$SID?endpointId=2" -o /dev/null -w "HTTP %{http_code}\n"
else
    echo "[7/7] media4-stack blijft staan (gestopt). Verwijderen met --delete-source, na controle."
fi
rm -f "$ENV_FILE"
