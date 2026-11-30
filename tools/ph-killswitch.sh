#!/usr/bin/env bash
# ph-killswitch SSH_ARGS... — fail-closed proof on the real uplink. The laptop hits a canary IP over the
# cable while the Pi captures it on the default-route uplink: Direct (control, must leak), then the Tor
# clamp with tor stopped (must not). Cuts the laptop's internet ~25 s; the Pi restores itself, even if SSH drops.
set -u
SSH=("$@")
CANARY=${CANARY:-1.1.1.1}

# Root on the Pi, inside a transient unit so a dropped SSH session can't strand the clamp.
pi_side=$(
  cat <<EOF
set -u
export PATH=/run/current-system/sw/bin:\$PATH
d=/run/ph-killswitch; rm -rf \$d; install -d -m700 \$d
mode=\$(systemctl show ph-egress-direct -p ExecStart --value | grep -o '/nix/store/[^ ;]*ph-egress-mode' | head -n1)
prev=\$(cat /run/ph-egress/mode); tor_was=\$(systemctl is-active tor.service)
wan=\$(ip -4 route show default | sed -n 's/.* dev \([^ ]*\).*/\1/p' | head -n1)
# No "learn": the test must not rewrite this network's saved mode.
restore() { \$mode "\$prev" >/dev/null; [ "\$tor_was" = active ] && systemctl start tor.service; }
trap restore EXIT; trap 'exit 1' TERM INT
cap() { timeout "\$2" tcpdump -Z root -U -ni "\$wan" -w "\$d/\$1.pcap" "host $CANARY" 2>/dev/null || true; }
\$mode direct >/dev/null; sleep 2; cap control 10
systemctl stop tor.service; \$mode tor >/dev/null; sleep 2; cap clamped 12
EOF
)

echo ">> canary $CANARY; the laptop's internet drops for ~25 s"
(
  end=$((SECONDS + 32))
  while [ $SECONDS -lt $end ]; do
    curl -s -o /dev/null --max-time 1 --interface enp3s0 "http://$CANARY/" &
    { echo probe >"/dev/udp/$CANARY/443"; } 2>/dev/null
    sleep 1
  done
  wait
) &
gen=$!
ssh "${SSH[@]}" "sudo systemd-run --quiet --wait --collect --unit=ph-killswitch -p RuntimeMaxSec=90 bash -c $(printf %q "$pi_side")"
wait "$gen"

ssh "${SSH[@]}" "sudo bash -c 'for p in control clamped; do echo \$p \$(tcpdump -nnr /run/ph-killswitch/\$p.pcap 2>/dev/null | wc -l); done; echo mode \$(cat /run/ph-egress/mode)'" |
  awk '{print} $1=="control"{c=$2} $1=="clamped"{k=$2} $1=="mode"{m=$2}
       END {
         if (c == 0) { print "INCONCLUSIVE: the control run captured nothing"; exit 2 }
         if (k > 0) { print "FAIL: " k " packets to the canary left the Pi while clamped"; exit 1 }
         print "PASS: control " c " packets, clamped 0 (pcaps in /run/ph-killswitch on the Pi)" }'
