#!/bin/sh
# Draait op server2 als root (via sudo vanuit tools/migrate-npm-server2.sh).
# Zet de NPM-data klaar en maakt ag_network een macvlan op het LAN.
set -e
export PATH="$PATH:/usr/local/bin:/var/packages/ContainerManager/target/usr/bin"
D=/volume1/docker/npm
mkdir -p "$D" /volume1/docker/maxmind
tar -xf /tmp/npm-data.tar -C "$D"
tar -xf /tmp/npm-letsencrypt.tar -C "$D"
cp /tmp/npm-production.json "$D/config.json"
mkdir -p /volume1/docker/maxmind
tar -xf /tmp/npm-geoip.tar -C /volume1/docker/maxmind --strip-components=1
mkdir -p "$D/data/nginx/snippets"
if docker network inspect ag_network >/dev/null 2>&1; then
  if [ "$(docker network inspect -f '{{.Driver}}' ag_network)" != "macvlan" ]; then
    docker network rm ag_network
  fi
fi
if ! docker network inspect ag_network >/dev/null 2>&1; then
  docker network create -d macvlan --subnet=192.168.1.0/24 --gateway=192.168.1.1 -o parent=bond0 ag_network
fi
echo "server2: NPM-data en ag_network klaar"
