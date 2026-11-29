#!/usr/bin/env bash
# DeskForge node setup - run once on every Pterodactyl Wings node that hosts DeskForge desktops.
#
#   curl -fsSL https://raw.githubusercontent.com/The-Gaming-Crib/Pterodactyle-Addons/main/eggs/DeskForge/node-setup.sh | sudo bash
#
# Options (add after "bash -s --"):  --no-restart   apply everything but do not restart Docker (seccomp applies at next restart)
#                                    --revert       undo everything this script installed
#
# What it does (all idempotent, safe to re-run):
#   1. Enables user namespaces (needed by Steam inside the desktop).
#   2. Installs a Docker seccomp profile = Docker's default + unshare/clone/mount/... allowed, and sets it as the daemon default.
#   3. Installs a permissive AppArmor "docker-default" and reloads it every time Docker starts (Docker overwrites it on restart).
#   4. Exempts the Pterodactyl bridge from nat PREROUTING REDIRECT rules, so containers can reach internet servers on ports
#      that your port forwarders/proxies redirect (Minecraft multiplayer, port 25565), and keeps that rule after reboots.
# NOTE: restarting Docker stops all running game servers on this node. Start them again from the panel afterwards.
set -euo pipefail

SECCOMP=/etc/docker/seccomp-userns.json
DAEMON=/etc/docker/daemon.json
APPARMOR=/etc/docker/docker-default-permissive.profile
DROPIN_DIR=/etc/systemd/system/docker.service.d
DROPIN=$DROPIN_DIR/deskforge.conf
SYSCTL=/etc/sysctl.d/99-deskforge-userns.conf
NATUNIT=/etc/systemd/system/deskforge-nat-fix.service
MOBY=https://raw.githubusercontent.com/moby/profiles/main/seccomp/default.json
BRIDGE=${DESKFORGE_BRIDGE:-pterodactyl0}

RESTART=1; REVERT=0
for a in "$@"; do case "$a" in --no-restart) RESTART=0;; --revert) REVERT=1;; esac; done

say()  { printf '\033[1;36m==>\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m OK\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mWARN\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31mFAIL\033[0m %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || die "run as root: curl -fsSL <url> | sudo bash"
command -v docker >/dev/null 2>&1 || die "docker is not installed on this machine"
command -v systemctl >/dev/null 2>&1 || die "systemd is required"

need_jq() {
  command -v jq >/dev/null 2>&1 && return 0
  say "installing jq"
  if command -v apt-get >/dev/null 2>&1; then apt-get update -qq && apt-get install -y -qq jq
  elif command -v dnf >/dev/null 2>&1; then dnf install -y -q jq
  elif command -v yum >/dev/null 2>&1; then yum install -y -q jq
  elif command -v pacman >/dev/null 2>&1; then pacman -S --noconfirm --needed jq
  elif command -v apk >/dev/null 2>&1; then apk add --no-cache jq
  fi
  command -v jq >/dev/null 2>&1 || die "could not install jq; install it and run again"
}

restart_docker_safely() {
  local backup=$1
  say "restarting Docker (running game servers will stop; start them again from the panel)"
  systemctl daemon-reload
  if ! systemctl restart docker || ! systemctl is-active --quiet docker; then
    warn "Docker failed to start with the new settings - restoring the previous daemon.json"
    if [ -n "$backup" ] && [ -f "$backup" ]; then cp -f "$backup" "$DAEMON"; elif [ -z "$backup" ]; then rm -f "$DAEMON"; fi
    systemctl restart docker || true
    systemctl is-active --quiet docker && die "restored the old settings; nothing was changed. Send the output above to the DeskForge maintainer." \
                                         || die "Docker is NOT running. Run: journalctl -u docker -n 50"
  fi
  ok "Docker is running"
}

# ---------------------------------------------------------------------------------------------------- revert
if [ "$REVERT" = 1 ]; then
  say "reverting DeskForge node settings"
  if [ -f "$DAEMON" ] && command -v jq >/dev/null 2>&1; then
    tmp=$(mktemp); jq 'del(."seccomp-profile")' "$DAEMON" > "$tmp" && install -m 644 "$tmp" "$DAEMON"; rm -f "$tmp"
  fi
  rm -f "$DROPIN" "$SECCOMP" "$APPARMOR" "$SYSCTL"
  systemctl disable --now deskforge-nat-fix.service >/dev/null 2>&1 || true
  rm -f "$NATUNIT"
  iptables -t nat -D PREROUTING -i "$BRIDGE" -j RETURN 2>/dev/null || true
  systemctl daemon-reload
  [ "$RESTART" = 1 ] && { systemctl restart docker && ok "Docker restarted with default settings"; } || warn "Docker not restarted; run: systemctl restart docker"
  exit 0
fi

# ---------------------------------------------------------------------------------------------------- 1. userns
say "1/4 user namespaces"
mkdir -p /etc/sysctl.d
{
  echo "user.max_user_namespaces=63000"
  [ -e /proc/sys/kernel/apparmor_restrict_unprivileged_userns ] && echo "kernel.apparmor_restrict_unprivileged_userns=0"
  [ -e /proc/sys/kernel/unprivileged_userns_clone ] && echo "kernel.unprivileged_userns_clone=1"
} > "$SYSCTL"
sysctl -q -p "$SYSCTL" >/dev/null 2>&1 || sysctl --system >/dev/null 2>&1 || true
ok "$(cat /proc/sys/user/max_user_namespaces) user namespaces allowed"

# ---------------------------------------------------------------------------------------------------- 2. seccomp
say "2/4 Docker seccomp profile"
need_jq
tmpd=$(mktemp -d); trap 'rm -rf "$tmpd"' EXIT
curl -fsSL "$MOBY" -o "$tmpd/default.json" || die "could not download Docker's default seccomp profile from $MOBY"
jq -e 'has("syscalls") and has("defaultAction") and (.syscalls | length > 20)' "$tmpd/default.json" >/dev/null \
  || die "downloaded seccomp profile looks wrong; nothing was changed"
jq '.syscalls += [{"names":["unshare","setns","clone","clone3","mount","umount","umount2","pivot_root","chroot","mount_setattr","open_tree","move_mount","fsopen","fsconfig","fsmount","fspick"],"action":"SCMP_ACT_ALLOW"}]' \
  "$tmpd/default.json" > "$tmpd/seccomp-userns.json"
jq -e '.syscalls | length > 20' "$tmpd/seccomp-userns.json" >/dev/null || die "generated profile looks wrong; nothing was changed"
CHANGED=0
mkdir -p /etc/docker
cmp -s "$tmpd/seccomp-userns.json" "$SECCOMP" 2>/dev/null || { install -m 644 "$tmpd/seccomp-userns.json" "$SECCOMP"; CHANGED=1; }
BACKUP=""
if [ -f "$DAEMON" ]; then
  jq -e . "$DAEMON" >/dev/null 2>&1 || die "$DAEMON is not valid JSON; fix it first (nothing was changed)"
  BACKUP="$DAEMON.deskforge-backup"; cp -f "$DAEMON" "$BACKUP"
  cur=$(jq -r '."seccomp-profile" // ""' "$DAEMON")
  if [ "$cur" != "$SECCOMP" ]; then jq --arg p "$SECCOMP" '. + {"seccomp-profile":$p}' "$DAEMON" > "$tmpd/daemon.json" && install -m 644 "$tmpd/daemon.json" "$DAEMON"; CHANGED=1; fi
else
  printf '{\n  "seccomp-profile": "%s"\n}\n' "$SECCOMP" > "$DAEMON"; CHANGED=1
fi
ok "seccomp profile installed ($SECCOMP)"

# ---------------------------------------------------------------------------------------------------- 3. apparmor
say "3/4 AppArmor"
if command -v apparmor_parser >/dev/null 2>&1 && [ -d /sys/kernel/security/apparmor ]; then
  cat > "$APPARMOR" <<'EOF'
#include <tunables/global>
profile docker-default flags=(attach_disconnected,mediate_deleted,complain) {
  file, network, capability, mount, umount, pivot_root, ptrace, signal, unix,
}
EOF
  mkdir -p "$DROPIN_DIR"
  printf '[Service]\nExecStartPost=-%s -r %s\n' "$(command -v apparmor_parser)" "$APPARMOR" > "$DROPIN"
  systemctl daemon-reload
  apparmor_parser -r "$APPARMOR" && ok "permissive docker-default loaded, and reloaded on every Docker start"
else
  rm -f "$DROPIN"
  ok "AppArmor not active on this node - nothing to do"
fi

# ---------------------------------------------------------------------------------------------------- 4. nat
say "4/4 Minecraft/internet access from containers (nat PREROUTING)"
IPT=$(command -v iptables || true)
if [ -n "$IPT" ]; then
  cat > "$NATUNIT" <<EOF
[Unit]
Description=DeskForge: exempt the Pterodactyl bridge from nat PREROUTING REDIRECT rules
After=docker.service network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c '$IPT -t nat -C PREROUTING -i $BRIDGE -j RETURN 2>/dev/null || $IPT -t nat -I PREROUTING 1 -i $BRIDGE -j RETURN'

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable --now deskforge-nat-fix.service >/dev/null 2>&1 || true
  $IPT -t nat -C PREROUTING -i "$BRIDGE" -j RETURN 2>/dev/null || $IPT -t nat -I PREROUTING 1 -i "$BRIDGE" -j RETURN
  ok "rule active and re-applied at boot (-i $BRIDGE -j RETURN)"
else
  warn "iptables not found - skipped"
fi

# ---------------------------------------------------------------------------------------------------- apply + verify
if [ "$CHANGED" = 1 ]; then
  if [ "$RESTART" = 1 ]; then restart_docker_safely "$BACKUP"
  else warn "settings saved; run 'systemctl restart docker' to apply the seccomp profile (this stops running game servers)"; fi
else
  ok "Docker settings were already up to date - no restart needed"
fi

if [ "$RESTART" = 1 ] || [ "$CHANGED" = 0 ]; then
  say "testing user namespaces inside a container"
  if out=$(docker run --rm ubuntu:24.04 unshare --user --map-root-user --mount sh -c 'mount -t tmpfs none /mnt && echo NS_OK' 2>&1) && echo "$out" | grep -q NS_OK; then
    ok "PASS - Steam can use user namespaces on this node"
  else
    warn "test did not pass: $out"
    warn "check 'sysctl user.max_user_namespaces' and 'docker info | grep -i seccomp'; send this output to the DeskForge maintainer"
  fi
fi
echo
ok "done. Start your game servers again from the panel if Docker was restarted. Undo everything with: ... | sudo bash -s -- --revert"
