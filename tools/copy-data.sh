#!/usr/bin/env bash
# Kopieert de datamap van een stack van media4 naar server2, via MacBert.
# Vereist SSH-sleutels naar media4 en server2 (poort 22). Draai op MacBert.
# Gebruik: tools/copy-data.sh <stacknaam> [uid:gid]
set -euo pipefail

STACK="${1:?Gebruik: tools/copy-data.sh <stacknaam> [uid:gid]}"
OWNER="${2:-1000:1000}"

if [[ ! "$STACK" =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]*$ ]]; then
    echo "Ongeldige stacknaam: $STACK" >&2
    exit 1
fi
if [[ ! "$OWNER" =~ ^[0-9]+:[0-9]+$ ]]; then
    echo "Gebruik een numerieke eigenaar, bijvoorbeeld 1000:1000." >&2
    exit 1
fi

SOURCE="admin-bert@media4.local"
TARGET="admin-bert@192.168.1.77"
DEST="/volume1/docker/$STACK"
SSH_KEY="$HOME/.ssh/id_ed25519"
SSH_OPTIONS=(-p 22 -i "$SSH_KEY" -o BatchMode=yes)

# Vaste lokale map; elke ronde overschrijft de vorige kopie.
LOCAL_ROOT="$HOME/stack-migratie"
LOCAL_TMP="$LOCAL_ROOT/$STACK"
mkdir -p "$LOCAL_TMP"

echo "[1/3] media4 -> MacBert: $STACK"
# Root-eigendom (authelia-secrets, alloy-logs) moet leesbaar zijn: sudo tar op media4.
chmod -R u+w "$LOCAL_TMP" 2>/dev/null || true
ssh -p 22 -i "$SSH_KEY" -o BatchMode=yes "$SOURCE" \
    "sudo tar -C /volume2/docker/$STACK -cf - ." |
    tar --no-same-permissions -xf - -C "$LOCAL_TMP"

echo "[2/3] MacBert -> server2: $STACK"
REMOTE_TMP="$(ssh "${SSH_OPTIONS[@]}" "$TARGET" \
    "mktemp -d '/tmp/$STACK-migratie.XXXXXXXX'")"
COPYFILE_DISABLE=1 tar -C "$LOCAL_TMP" -cf - . |
    ssh "${SSH_OPTIONS[@]}" "$TARGET" "tar -xf - -C '$REMOTE_TMP'"

echo "[3/3] Bestanden plaatsen op server2 met eigenaar $OWNER"
ssh -t "${SSH_OPTIONS[@]}" "$TARGET" \
    "sudo sh -c '
        set -e
        mkdir -p \"\$2\"
        cp -a \"\$1/.\" \"\$2/\"
        chown -R \"\$3\" \"\$2\"
        ls -ln \"\$2\"
        rm -rf \"\$1\"
    ' sh '$REMOTE_TMP' '$DEST' '$OWNER'"

echo "Klaar: $STACK staat op server2 in $DEST"
