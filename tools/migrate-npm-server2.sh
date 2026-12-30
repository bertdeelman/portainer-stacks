#!/usr/bin/env bash
# Verhuist nginx-proxy-manager (NPM) van media4 naar server2. Draai op MacBert vanuit de repo.
# Gebruik: tools/migrate-npm-server2.sh
#
# Werking:
#  1. (geen bevestiging: homelab, media4-NPM wordt gestopt)
#  2. controleren: parent ovs_bond0 bestaat op server2 en niets hangt aan ag_network
#  3. media4-NPM container stoppen (niet de stack, die verwijdert containers) en verse back-up maken (data, certificaten, production.json)
#  4. back-up naar server2 kopieren en ag_network als macvlan zetten (een sudo-prompt)
#  5. NPM-stack aanmaken en starten op server2 (endpoint 3, branch migratie-ddclient-env)
#  6. controleren via het LAN-IP; bij fout: server2 stoppen en media4-NPM weer starten
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SECRETS="$REPO/secrets.env"
BRANCH="migratie-ddclient-env"
PARENT="bond0"
S2_IP="192.168.1.77"
NPM_IP="192.168.1.45"
DEELLAN_IP_S2="172.19.0.100"
CA="$HOME/portainer-server2.pem"
BK="$HOME/npm-backup"
M4="http://media4.local:9000"
S2="https://192.168.1.77:9443"
STACK="nginx-proxy-manager"
CN="nginx-proxy-manager"

T4="$(grep '^PORTAINER_TOKEN_MEDIA4=' "$SECRETS" | cut -d= -f2-)"
T2="$(grep '^PORTAINER_TOKEN_SERVER2=' "$SECRETS" | cut -d= -f2-)"
GT="$(grep '^GIT_TOKEN=' "$SECRETS" | cut -d= -f2-)"
[ -n "$T4" ] && [ -n "$T2" ] && [ -n "$GT" ] || { echo "Tokens ontbreken in secrets.env"; exit 1; }
[ -f "$CA" ] || { echo "Certificaat $CA ontbreekt"; exit 1; }
mkdir -p "$BK"

api4() { curl -s -H "X-API-Key: $T4" "$M4$1"; }
api2() { curl -s --cacert "$CA" -H "X-API-Key: $T2" "$S2$1"; }
sid_of() { # $1 = api-functie, $2 = endpoint
  $1 /api/stacks | python3 -c "import json,sys; s=[x for x in json.load(sys.stdin) if x['Name']=='$STACK' and x['EndpointId']==$2]; print(s[0]['Id'] if s else '')"
}


# Bij een fout voor de stack op server2 draait: media4-NPM weer starten, zodat de proxy niet stil blijft.
MOVED=0
herstel() {
  if [ "$MOVED" = "0" ]; then
    echo "FOUT: media4-NPM wordt weer gestart"
    curl -s -X POST -H "X-API-Key: $T4" "$M4/api/endpoints/2/docker/containers/$CN/start" -o /dev/null -w "media4 start: HTTP %{http_code}\n" || true
  fi
}
trap herstel ERR

echo "[1/6] controleren op server2"
ssh "admin-bert@$S2_IP" "test -e /sys/class/net/$PARENT" || { echo "Parent $PARENT bestaat niet op server2. Afgebroken."; exit 1; }
ATT="$(api2 /api/endpoints/3/docker/networks/ag_network | python3 -c "import json,sys; d=json.load(sys.stdin); print(','.join(v.get('Name','') for v in (d.get('Containers') or {}).values()))" 2>/dev/null || true)"
if [ -n "$ATT" ]; then echo "ag_network op server2 wordt nog gebruikt door: $ATT. Afgebroken."; exit 1; fi
EXIST2="$(sid_of api2 3)"

echo "[2/6] media4-NPM stoppen en verse back-up maken"
SID4="$(sid_of api4 2)"
[ -n "$SID4" ] || { echo "Stack $STACK niet gevonden op media4."; exit 1; }
CODE="$(curl -s -X POST -H "X-API-Key: $T4" "$M4/api/endpoints/2/docker/containers/$CN/stop" -o /dev/null -w "%{http_code}")"
[ "$CODE" = "204" ] || [ "$CODE" = "304" ] || [ "$CODE" = "200" ] || { echo "Container stoppen op media4 mislukt (HTTP $CODE). Afgebroken."; exit 1; }
curl -s -f -H "X-API-Key: $T4" "$M4/api/endpoints/2/docker/containers/$CN/archive?path=/data" -o "$BK/npm-data.tar"
curl -s -f -H "X-API-Key: $T4" "$M4/api/endpoints/2/docker/containers/$CN/archive?path=/etc/letsencrypt" -o "$BK/npm-letsencrypt.tar"
curl -s -f -H "X-API-Key: $T4" "$M4/api/endpoints/2/docker/containers/$CN/archive?path=/app/config/production.json" -o "$BK/npm-production.tar"
curl -s -f -H "X-API-Key: $T4" "$M4/api/endpoints/2/docker/containers/geoipupdate/archive?path=/usr/share/GeoIP" -o "$BK/npm-geoip.tar"
(cd "$BK" && tar -xf npm-production.tar && mv -f production.json npm-production.json && rm -f npm-production.tar)

echo "[3/6] back-up naar server2 en netwerk klaarzetten (sudo-prompt)"
cat "$BK/npm-data.tar" | ssh "admin-bert@$S2_IP" 'cat > /tmp/npm-data.tar'
cat "$BK/npm-letsencrypt.tar" | ssh "admin-bert@$S2_IP" 'cat > /tmp/npm-letsencrypt.tar'
cat "$BK/npm-production.json" | ssh "admin-bert@$S2_IP" 'cat > /tmp/npm-production.json'
cat "$BK/npm-geoip.tar" | ssh "admin-bert@$S2_IP" 'cat > /tmp/npm-geoip.tar'
cat "$REPO/tools/npm-server2-setup.sh" | ssh "admin-bert@$S2_IP" 'cat > /tmp/npm-server2-setup.sh'
ssh -t "admin-bert@$S2_IP" "sudo sh /tmp/npm-server2-setup.sh"

MOVED=1
echo "[4/6] NPM-stack aanmaken op server2 (als die nog niet bestaat)"
[ -n "$EXIST2" ] || python3 - "$T2" "$GT" "$BRANCH" "$DEELLAN_IP_S2" "$NPM_IP" <<'PY'
import json,sys,urllib.request,ssl,os
t2,gt,branch,deellan_ip,npm_ip=sys.argv[1:6]
ctx=ssl.create_default_context(cafile=os.path.expanduser('~/portainer-server2.pem'))
env=[("NGINX_PROXY_MANAGER_TAG","latest"),("NGINX_PROXY_MANAGER_HOST_PORT","681"),
     ("NGINX_PROXY_MANAGER_IP",npm_ip),("NGINX_PROXY_MANAGER_DEELLAN_IP",deellan_ip),
     ("DOCKER_DIR","/volume1/docker"),("DOCKER_NETWORK","deellan"),
     ("MACVLAN_NETWORK","ag_network"),("TZ","Europe/Amsterdam")]
body={"name":"nginx-proxy-manager","repositoryURL":"https://github.com/bertdeelman/portainer-stacks",
      "repositoryReferenceName":"refs/heads/"+branch,"composeFile":"nginx-proxy-manager/docker-compose.yml",
      "env":[{"name":k,"value":v} for k,v in env],"repositoryAuthentication":True,
      "repositoryUsername":"bertdeelman","repositoryPassword":gt}
req=urllib.request.Request("https://192.168.1.77:9443/api/stacks/create/standalone/repository?endpointId=3",
    data=json.dumps(body).encode(),headers={"X-API-Key":t2,"Content-Type":"application/json"},method="POST")
try:
    with urllib.request.urlopen(req,context=ctx,timeout=300) as r:
        s=json.load(r); print("stack id",s["Id"],"status",s.get("Status"))
except urllib.error.HTTPError as e:
    sys.exit("API-fout %s: %s"%(e.code,e.read().decode()[:400]))
PY

curl -s -o /dev/null -w "server2 container start HTTP %{http_code}\n" -X POST --cacert "$CA" -H "X-API-Key: $T2" "$S2/api/endpoints/3/docker/containers/$CN/start"

echo "[5/6] wachten en controleren"
sleep 45
C1="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "http://$NPM_IP:81/" || true)"
C2="$(curl -sk -o /dev/null -w '%{http_code}' --max-time 20 --resolve "auth.deelman.net:443:$NPM_IP" https://auth.deelman.net/ || true)"
echo "admin-pagina http://$NPM_IP:81 -> $C1"
echo "auth.deelman.net via $NPM_IP -> $C2"
case "$C1:$C2" in
  200:200|200:302|200:401) echo "[6/6] OK: NPM draait op server2" ;;
  *)
    echo "[6/6] FOUT: terugzetten naar media4"
    curl -s -X POST --cacert "$CA" -H "X-API-Key: $T2" "$S2/api/endpoints/3/docker/containers/$CN/stop" -o /dev/null
    curl -s -X POST -H "X-API-Key: $T4" "$M4/api/endpoints/2/docker/containers/$CN/start" -o /dev/null -w "media4 start: HTTP %{http_code}\n"
    exit 1 ;;
esac
echo "Klaar. De media4-NPM staat gestopt, maar de stack en data staan er nog. Die archiveren we apart, na jouw akkoord."
