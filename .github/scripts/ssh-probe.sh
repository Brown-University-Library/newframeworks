#!/usr/bin/env bash
# ssh-probe.sh — layer-by-layer SSH reachability probe.
#
# Shows how far a connection gets: DNS -> TCP -> server banner -> key exchange -> auth offer.
# Run the same script from several places (laptop, droplet, GitHub runner) and compare.
#
# Sends no password. Offers no key unless SSH_PROBE_KEY is set.
#
# Usage:   bash ssh-probe.sh HOST [PORT] [USER]
# Env:     SSH_PROBE_REPEATS   banner probes to run (default 3)
#          SSH_PROBE_KEY       path to a private key; adds a real key-auth test
#          SSH_PROBE_FULL=1    print the full ssh -vvv trace
set -u

HOST="${1:?usage: ssh-probe.sh HOST [PORT] [USER]}"
PORT="${2:-22}"
USER_NAME="${3:-probe}"
REPEATS="${SSH_PROBE_REPEATS:-3}"
KEY="${SSH_PROBE_KEY:-}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

section() { printf '\n===== %s =====\n' "$1"; }

section "1. Context"
echo "UTC time:    $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
echo "Probe host:  $(hostname)"
echo "Public IPv4: $(curl -4 -fsS --max-time 10 https://checkip.amazonaws.com 2>/dev/null || echo unknown)"
echo "SSH client:  $(ssh -V 2>&1)"
echo "Target:      ${HOST}:${PORT}"

section "2. DNS"
if command -v dig >/dev/null 2>&1; then
  echo "A:    $(dig +short A "$HOST" | tr '\n' ' ')"
  echo "AAAA: $(dig +short AAAA "$HOST" | tr '\n' ' ')"
else
  nslookup "$HOST" 2>&1 || true
fi

section "3. TCP connect + server banner timing (${REPEATS} attempts)"
python3 - "$HOST" "$PORT" "$REPEATS" <<'PY'
import socket, sys, time

host, port, n = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
for i in range(1, n + 1):
    t0 = time.monotonic()
    try:
        s = socket.create_connection((host, port), timeout=15)
    except Exception as e:
        print(f"attempt {i}: TCP FAIL after {time.monotonic()-t0:.2f}s: {type(e).__name__}: {e}")
        time.sleep(2)
        continue
    t1 = time.monotonic()
    peer = s.getpeername()[0]
    s.settimeout(30)
    try:
        data = s.recv(256)
        t2 = time.monotonic()
        if data:
            banner = data.split(b"\n")[0].decode(errors="replace").strip()
            print(f"attempt {i}: peer={peer} tcp={t1-t0:.2f}s banner_after={t2-t1:.2f}s -> {banner}")
            # Identify ourselves before closing so the server logs a clean pre-auth close.
            try:
                s.sendall(b"SSH-2.0-ssh-probe\r\n")
            except OSError:
                pass
        else:
            print(f"attempt {i}: peer={peer} tcp={t1-t0:.2f}s CLOSED by server after {t2-t1:.2f}s, no banner")
    except socket.timeout:
        print(f"attempt {i}: peer={peer} tcp={t1-t0:.2f}s NO BANNER within 30s")
    except ConnectionResetError:
        print(f"attempt {i}: peer={peer} tcp={t1-t0:.2f}s RESET by server after {time.monotonic()-t1:.2f}s, no banner")
    finally:
        s.close()
    time.sleep(2)
PY

section "4. Key exchange without auth (ssh-keyscan)"
if ssh-keyscan -T 20 -p "$PORT" "$HOST" > "$WORK/keys" 2> "$WORK/keyscan.err" && [ -s "$WORK/keys" ]; then
  ssh-keygen -lf "$WORK/keys"
else
  echo "ssh-keyscan returned no host keys"
  cat "$WORK/keyscan.err"
fi

section "5. SSH client trace (no password, no key offered)"
ssh -vvv -p "$PORT" \
  -o BatchMode=yes \
  -o ConnectTimeout=20 \
  -o StrictHostKeyChecking=no \
  -o UserKnownHostsFile=/dev/null \
  -o PubkeyAuthentication=no \
  -o PasswordAuthentication=no \
  -o KbdInteractiveAuthentication=no \
  -o GSSAPIAuthentication=no \
  -o HostbasedAuthentication=no \
  "${USER_NAME}@${HOST}" true > /dev/null 2> "$WORK/trace"
echo "ssh exit code: $?"
grep -E 'Connecting to|Connection established|Local version string|Remote protocol version|compat_banner|kex: algorithm|kex: host key algorithm|SSH2_MSG_NEWKEYS received|Authentications that can continue|kex_exchange_identification|banner exchange|Connection closed|Connection reset|timed out|Connection refused|no matching|Permission denied' "$WORK/trace" || true
echo "--- server algorithm offer ---"
grep -A3 'peer server KEXINIT proposal' "$WORK/trace" | grep -E 'KEX algorithms|host key algorithms' || echo "(not reached)"
if [ "${SSH_PROBE_FULL:-0}" = "1" ]; then
  echo "--- full trace ---"
  cat "$WORK/trace"
fi

if [ -n "$KEY" ]; then
  section "6. Key authentication (SSH_PROBE_KEY)"
  ssh -p "$PORT" -i "$KEY" \
    -o IdentitiesOnly=yes \
    -o BatchMode=yes \
    -o ConnectTimeout=20 \
    -o StrictHostKeyChecking=no \
    -o UserKnownHostsFile=/dev/null \
    "${USER_NAME}@${HOST}" 'echo AUTH_OK' 2>&1 | tail -n 5
fi

section "7. Verdict"
if grep -q 'Authentications that can continue' "$WORK/trace"; then
  echo "HANDSHAKE OK: network, banner and key exchange all work. Server offers: $(grep -m1 'Authentications that can continue' "$WORK/trace" | sed 's/.*continue: //')"
  echo "Any remaining failure is authentication (key or password), not the firewall."
elif grep -q 'no matching' "$WORK/trace"; then
  echo "ALGORITHM MISMATCH: TCP and banner work, but client and server share no key-exchange, cipher or host-key algorithm."
elif grep -qE 'kex_exchange_identification|banner exchange' "$WORK/trace"; then
  echo "CLOSED AT BANNER: TCP connects, then the server drops the session before SSH starts."
  echo "Typical causes: per-address rules in sshd or TCP wrappers, MaxStartups throttling, or an intrusion-prevention system."
elif grep -qE 'timed out' "$WORK/trace"; then
  echo "TCP TIMEOUT: packets to port ${PORT} are being dropped (firewall DROP rule or address block)."
elif grep -q 'Connection refused' "$WORK/trace"; then
  echo "REFUSED: the port is closed or rejected for this source address."
else
  echo "UNCLASSIFIED: rerun with SSH_PROBE_FULL=1 and read the full trace."
fi
