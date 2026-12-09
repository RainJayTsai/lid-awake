#!/bin/zsh
set -euo pipefail

USER_NAME=$(id -un)
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT

echo "$USER_NAME ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1, /usr/bin/pmset sleepnow" > "$TMP"
/usr/sbin/visudo -cf "$TMP"
sudo install -m 0440 -o root -g wheel "$TMP" /etc/sudoers.d/lid-awake
echo "installed /etc/sudoers.d/lid-awake"
