#!/usr/bin/env bash
# Verhuist alle Git-stacks van media4 (endpoint 2) naar server2, één voor één.
# Draai op MacBert vanuit de repo. Stopt bij de eerste fout.
# Verwijdert NIETS op media4 (dat doe je later met migrate-stack-server2.sh --delete-source).
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SECRETS="$REPO/secrets.env"
M4="http://media4.local:9000"
# Niet via dit script: eigen voorbereiding nodig.
SKIP="postgres pihole pihole-replica backrest ddclient jellyfin dockerproxy"

TOKEN="$(grep '^PORTAINER_TOKEN_MEDIA4=' "$SECRETS" | cut -d= -f2-)"
LIST="$(curl -s -H "X-API-Key: $TOKEN" "$M4/api/stacks" | python3 -c "
import json,sys
skip=set('$SKIP'.split())
for s in json.load(sys.stdin):
    if s['EndpointId']==2 and s.get('GitConfig') and s['Name'] not in skip:
        print(s['Name'])" | sort)"

echo "Te verhuizen stacks:"
echo "$LIST" | sed 's/^/  - /'
echo
read -r -p "Typ 'ja' om door te gaan: " OK
[ "$OK" = "ja" ] || { echo "Afgebroken."; exit 0; }

for S in $LIST; do
    echo
    echo "=== $S ==="
    "$REPO/tools/migrate-stack-server2.sh" "$S"
done
echo
echo "Klaar. Controleer op server2 en verwijder daarna de stacks op media4 met --delete-source."
