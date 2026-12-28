#!/usr/bin/env bash
# Kopieert de datamap van een stack van media4 naar server2, via MacBert.
# Vereist SSH-sleutels naar media4 en server2 (poort 222). Draai op MacBert.
#
# Gebruik: tools/copy-data.sh <stacknaam> [eigenaar]
#   eigenaar standaard 1000:1000 (uid:gid waarmee de container schrijft)
set -euo pipefail

STACK="${1:?gebruik: copy-data.sh <stacknaam> [eigenaar]}"
OWNER="${2:-1000:1000}"
TMP="$HOME/stack-migratie/$STACK"

echo "[1/3] media4 -> MacBert: $STACK"
mkdir -p "$TMP"
rsync -a -e "ssh -p 222 -i $HOME/.ssh/id_ed25519 -o BatchMode=yes" "admin-bert@media4.local:/volume2/docker/$STACK/" "$TMP/"

echo "[2/3] MacBert -> server2 (tijdelijk): $STACK"
rsync -a -e "ssh -p 222 -i $HOME/.ssh/id_ed25519 -o BatchMode=yes" "$TMP/" "admin-bert@192.168.1.77:/tmp/$STACK-migratie/"

echo "[3/3] zetten op server2 met eigenaar $OWNER (vraagt het sudo-wachtwoord van server2)"
ssh -t -p 222 admin-bert@192.168.1.77 "sudo sh -c 'mkdir -p /volume1/docker/$STACK && cp -a /tmp/$STACK-migratie/. /volume1/docker/$STACK/ && chown -R $OWNER /volume1/docker/$STACK && rm -rf /tmp/$STACK-migratie && ls -ln /volume1/docker/$STACK'"

echo "Klaar: $STACK staat op server2 in /volume1/docker/$STACK"
