#!/usr/bin/env bash
# Cold start from the laptop: cable → Pi reachable → unlock /persist → uplink up → bubble on.
# Usage: ph-up.sh [bitwarden|passphrase|auto]   (env BUBBLE=no keeps the laptop off the Pi's uplink)
set -euo pipefail
HOW=${1:-bitwarden}
ETH=enp3s0
PI=lowcache@10.73.0.1
SSHOPTS=(-o HostKeyAlias=100.81.123.86 -o ConnectTimeout=4 -o BatchMode=yes)
cd "$(dirname "$0")/.."

say() { printf '\033[33m>> %s\033[0m\n' "$*"; }
die() { printf '\033[31m!! %s\033[0m\n' "$*" >&2; exit 1; }
pi() { ssh "${SSHOPTS[@]}" "$PI" "$@"; }
# wait_for SECS CMD...: poll CMD every 3 s; nonzero on timeout.
wait_for() {
  local secs=$1; shift
  for ((t = 0; t < secs; t += 3)); do "$@" >/dev/null 2>&1 && return 0; sleep 3; done
  return 1
}
unlock() { nix run .#ph-unlock -- "$@"; }
persist_state() { unlock status --via cable 2>/dev/null | sed -n 's/.*persist=\([a-z]*\).*/\1/p'; }

[ -f "$HOME/.config/panhandler/agent.json" ] || die "$HOME/.config/panhandler/agent.json missing (volnix tmpfs wiped it?)"
# BatchMode can't prompt for a passphrase; failed probes earn sshd PerSourcePenalties (resets).
ssh-add -l >/dev/null 2>&1 || { say "loading your SSH key into the agent"; ssh-add || die "ssh-add failed"; }

active=$(nmcli -g GENERAL.CONNECTION device show "$ETH" 2>/dev/null || true)
case "$active" in
  pi-share | pi-diag) say "cable: $active" ;;
  *) say "cable: bringing up pi-share"; nmcli --wait 30 con up pi-share >/dev/null || die "pi-share failed; is the cable in?" ;;
esac

say "waiting for the Pi on the cable (boot takes ~1-2 min)"
# Probe with the passphrase-less unlock key's forced `status`, not a login.
wait_for 240 bash -c '[ -n "$(nix run .#ph-unlock -- status --via cable 2>/dev/null)" ]' || die "Pi not reachable at $PI after 4 min (power/cable/ACT LED?)"

# No RTC: the Pi boots months behind, and NTP is often blocked on hotel Wi-Fi. Tor won't bootstrap
# on a skewed clock, so take the laptop's time before unlock starts it.
skew=$(($(pi date +%s 2>/dev/null || date +%s) - $(date +%s)))
if ((skew > 30 || skew < -30)); then
  say "Pi clock ${skew}s off: setting it from the laptop"
  pi "sudo -n date -u -s @$(date +%s)" >/dev/null || say "could not set the Pi clock (Tor may stall)"
fi

case "$(persist_state)" in
  unlocked) say "persist already unlocked" ;;
  locked)
    say "persist locked: unlocking via $HOW"
    unlock "$HOW" --via cable || die "unlock failed (make status / make log)"
    [ "$(persist_state)" = unlocked ] || die "unlock ran but persist is still locked"
    ;;
  *) die "could not read persist state: $(unlock status --via cable 2>&1 | tail -1)" ;;
esac

# The Pi's probe verdict, not NM's connectivity: some portals lie to NM (c58b5c1).
uplink() { pi 'jq -r .verdict /run/ph-uplink/state.json' 2>/dev/null || true; }
say "waiting for the Pi's uplink"
opened=
for ((t = 0; t < 720; t += 3)); do
  v=$(uplink)
  [ "$v" = open ] && break
  # Open the web UI once: on a portal verdict, or after 2 min of anything else.
  if [ -z "$opened" ] && { [ "$v" = portal ] || ((t >= 120)); }; then
    say "uplink ${v:-unknown}: opening the web UI for the portal (waiting up to 10 min)"
    xdg-open http://10.73.0.1:8080 >/dev/null 2>&1 || say "open http://10.73.0.1:8080 yourself"
    opened=1
  fi
  sleep 3
done
if [ "$v" = open ]; then say "uplink open"; else say "uplink still ${v:-unknown}; carrying on"; fi

if [ "${BUBBLE:-yes}" = yes ] && [ "$active" = pi-diag ]; then
  say "switching cable to pi-share (bubble follows)"
  nmcli con down pi-diag >/dev/null 2>&1 || true
  nmcli --wait 30 con up pi-share >/dev/null
fi

say "doctor"
tools/ph-doctor.sh "${SSHOPTS[@]}" "$PI"
