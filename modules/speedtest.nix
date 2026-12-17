{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.panhandler.speedtest;
  unit = "ph-speedtest";
  run = pkgs.writeShellScript unit ''
    set -uo pipefail
    export LC_ALL=C
    dir=/run/ph-speedtest
    server=${lib.escapeShellArg cfg.server}
    # Not root: root's port-80 exception skips Tor. In Tor mode this measures the path clients get.
    mode=$(cat /run/ph-egress/mode 2>/dev/null || true)
    [[ $mode =~ ^(direct|tor)$ ]] || mode=unknown
    err="" lat=0 jit=0 down=0 up=0
    fail() { [ -n "$err" ] || err=$1; }

    # Round trip: seven empty requests on one reused connection; the first (warm-up) is dropped.
    args=()
    for _ in 1 2 3 4 5 6 7; do args+=(-o /dev/null "$server/__down?bytes=0"); done
    out=$(curl -s -m 15 -w '%{http_code} %{time_pretransfer} %{time_starttransfer}\n' "''${args[@]}")
    rc=$?
    # Parenthesized: a bare ">" in print arguments is an awk redirect.
    read -r lat jit n < <(awk 'NR > 1 && $1 ~ /^2/ { v = ($3 - $2) * 1000; if (k) j += (v > p ? v - p : p - v); p = v; s[++k] = v }
      END { if (!k) { print 0, 0, 0; exit }; asort(s); m = (k % 2 ? s[(k + 1) / 2] : (s[k / 2] + s[k / 2 + 1]) / 2)
            printf "%.1f %.1f %d\n", m, (k > 1 ? j / (k - 1) : 0), k }' <<<"$out")
    if [ "$n" = 0 ]; then
      code=$(awk 'NR == 1 { print $1 }' <<<"$out")
      if [ "$rc" != 0 ]; then fail "test server unreachable (curl exit $rc)"; else fail "test server refused (HTTP $code)"; fi
    fi

    # Time-boxed: a cut-off transfer (exit 28) still reports what it moved.
    if [ -z "$err" ]; then
      read -r code bytes t0 t1 < <(curl -s -o /dev/null -m ${toString cfg.seconds} -w '%{http_code} %{size_download} %{time_starttransfer} %{time_total}\n' \
        "$server/__down?bytes=${toString cfg.downloadBytes}")
      down=$(awk -v b="$bytes" -v a="$t0" -v z="$t1" 'BEGIN { d = z - a; printf "%.2f", (b > 0 && d > 0) ? b * 8 / d / 1e6 : 0 }')
      [[ $code =~ ^2 ]] && [ "$down" != 0.00 ] || fail "download failed (HTTP $code)"
    fi
    if [ -z "$err" ]; then
      read -r code bytes t0 t1 < <(head -c ${toString cfg.uploadBytes} /dev/urandom |
        curl -s -o /dev/null -m ${toString cfg.seconds} -H 'Expect:' -w '%{http_code} %{size_upload} %{time_pretransfer} %{time_total}\n' \
          --data-binary @- "$server/__up")
      up=$(awk -v b="$bytes" -v a="$t0" -v z="$t1" 'BEGIN { d = z - a; printf "%.2f", (b > 0 && d > 0) ? b * 8 / d / 1e6 : 0 }')
      # A cut-off upload has no response yet (000).
      [[ $code =~ ^(2|000) ]] && [ "$up" != 0.00 ] || fail "upload failed (HTTP $code)"
    fi

    # RAM only, and no SSID: results are not a location trail.
    jq -n --arg m "$mode" --arg e "$err" --arg t "$(date -u +%FT%TZ)" \
      --argjson lat "$lat" --argjson jit "$jit" --argjson down "$down" --argjson up "$up" \
      '{finishedAt: $t, mode: $m, latencyMs: $lat, jitterMs: $jit, downMbps: $down, upMbps: $up, error: $e}' >"$dir/.result.json" &&
      mv "$dir/.result.json" "$dir/result.json"
    echo "speedtest mode=$mode down=$down up=$up latency=$lat jitter=$jit''${err:+ error=$err}"
  '';
in
{
  options.panhandler.speedtest = {
    server = lib.mkOption {
      type = lib.types.str;
      default = "https://speed.cloudflare.com";
      description = "Base URL serving /__down?bytes=N and POST /__up (Cloudflare's speed test API).";
    };
    seconds = lib.mkOption {
      type = lib.types.ints.positive;
      default = 10;
      description = "Time box for each of the download and upload phases.";
    };
    downloadBytes = lib.mkOption {
      type = lib.types.ints.positive;
      default = 25000000;
      description = "Download cap per run; metered uplinks pay for every test.";
    };
    uploadBytes = lib.mkOption {
      type = lib.types.ints.positive;
      default = 10000000;
      description = "Upload cap per run.";
    };
  };

  config = {
    # Static, not DynamicUser: a dynamic user's runtime directory went with the unit (VM test).
    users.users.${unit} = {
      isSystemUser = true;
      group = unit;
    };
    users.groups.${unit} = { };
    # On demand only (the web UI): a timer would spend hotel bandwidth and announce the Pi on a schedule.
    systemd.services.${unit} = {
      description = "Uplink speed test (latency, jitter, download, upload) for the web UI";
      path = with pkgs; [
        coreutils
        curl
        gawk
        jq
      ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = run;
        TimeoutStartSec = 15 + 2 * cfg.seconds + 15;
        User = unit;
        Group = unit;
        RuntimeDirectory = unit;
        RuntimeDirectoryPreserve = true;
        RuntimeDirectoryMode = "0755";
        UMask = "0022";
        CapabilityBoundingSet = "";
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        ProtectClock = true;
        ProtectHostname = true;
        ProtectProc = "invisible";
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_INET"
          "AF_INET6"
        ];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = [ "@system-service" ];
        MemoryMax = "96M";
      };
    };
    # webd runs it from the UI; start only, nothing else.
    security.polkit.extraConfig = ''
      polkit.addRule(function(action, subject) {
        if (action.id == "org.freedesktop.systemd1.manage-units"
            && subject.user == "panhandler-webd"
            && action.lookup("unit") == "${unit}.service"
            && action.lookup("verb") == "start")
          return polkit.Result.YES;
      });
    '';
  };
}
