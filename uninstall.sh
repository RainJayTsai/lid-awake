#!/bin/zsh
set -euo pipefail

launchctl bootout "gui/$UID/local.lidawake" 2>/dev/null || true
pkill -x LidAwake 2>/dev/null || true

sudo /usr/bin/pmset -a disablesleep 0

rm -rf "$HOME/Applications/LidAwake.app"
rm -f "$HOME/Library/LaunchAgents/local.lidawake.plist"
sudo rm -f /etc/sudoers.d/lid-awake

echo "LidAwake removed; lid-close sleep restored"
