#!/usr/bin/env bash
# Installs the `strix` client on Linux/macOS: copies client/strix into
# ~/.local/bin and writes ~/.config/strix/config. Re-run any time to update.
#
#   client/install.sh --host 192.168.100.143 --user cutebird0x0 [--key ~/.ssh/strixhalo_pc]
#
# The first run needs --host and --user; later runs keep the saved values.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONF_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/strix"
CONF="$CONF_DIR/config"
BIN="$HOME/.local/bin"

get() { [ -f "$CONF" ] && sed -n "s/^$1=//p" "$CONF" | tail -1 || true; }
HOST="$(get STRIX_HOST)"; USER_NAME="$(get STRIX_USER)"; KEY="$(get STRIX_KEY)"
while [ $# -gt 0 ]; do
  case "$1" in
    --host) HOST="$2"; shift 2 ;;
    --user) USER_NAME="$2"; shift 2 ;;
    --key)  KEY="$2"; shift 2 ;;
    *) echo "usage: $0 --host <box ip> --user <box user> [--key <ssh key path>]"; exit 1 ;;
  esac
done
KEY="${KEY:-$HOME/.ssh/strixhalo_pc}"
KEY="${KEY/#\~/$HOME}"
[ -n "$HOST" ] && [ -n "$USER_NAME" ] || { echo "First install needs: $0 --host <box ip> --user <box user>"; exit 1; }

for t in ssh curl python3; do
  command -v "$t" >/dev/null || { echo "Missing '$t' - install it first (e.g. sudo apt install openssh-client curl python3)"; exit 1; }
done

mkdir -p "$BIN" "$CONF_DIR"
install -m 755 "$HERE/strix" "$BIN/strix"
printf 'STRIX_HOST=%s\nSTRIX_USER=%s\nSTRIX_KEY=%s\n' "$HOST" "$USER_NAME" "$KEY" > "$CONF"
echo "Installed $BIN/strix; settings in $CONF (box $USER_NAME@$HOST, key $KEY)"

case ":$PATH:" in
  *":$BIN:"*) ;;
  *) echo "NOTE: $BIN isn't on your PATH yet. Add this to ~/.bashrc (or ~/.zshrc), then open a new terminal:"
     echo "      export PATH=\"\$HOME/.local/bin:\$PATH\"" ;;
esac

if [ ! -f "$KEY" ]; then
  cat <<EOF

This PC has no SSH key for the box yet. Create one and authorize it (you'll
type the box user's password once):
    ssh-keygen -t ed25519 -f $KEY -C "strix-\$(hostname)"
    ssh-copy-id -i $KEY.pub $USER_NAME@$HOST
EOF
elif ssh -i "$KEY" -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 "$USER_NAME@$HOST" true 2>/dev/null; then
  echo "SSH to the box works. Try: strix status"
else
  echo "Couldn't log in to $USER_NAME@$HOST with $KEY yet - authorize it with: ssh-copy-id -i $KEY.pub $USER_NAME@$HOST"
fi
command -v opencode >/dev/null || echo "(Optional) install opencode for 'strix code': https://opencode.ai"
