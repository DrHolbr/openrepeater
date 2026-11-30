#!/bin/bash
# A capture-missing receiver must not key the transmitter on a DTMF *# burst.
# Skip when svxlink is not installed and the local 26.05.2 build is absent.
set -euo pipefail

svxlink=""
logic_core=""
events=""
libdir=""
if command -v svxlink >/dev/null 2>&1; then
	svxlink=$(command -v svxlink)
fi
for bin in /usr/local/bin/svxlink /usr/bin/svxlink; do
	if [ -z "$svxlink" ] && [ -x "$bin" ]; then
		svxlink=$bin
	fi
done
if [ -n "$svxlink" ]; then
	for lib in /usr/local/lib/svxlink /usr/lib/svxlink; do
		if [ -f "$lib/SimplexLogic.so" ]; then
			logic_core=$lib
			break
		fi
	done
	for ev in /usr/local/share/svxlink/events.tcl /usr/share/svxlink/events.tcl; do
		if [ -f "$ev" ]; then
			events=$ev
			break
		fi
	done
fi
if [ -z "$svxlink" ] && [ -x /tmp/svxlink-build/bin/svxlink ] && [ -f /tmp/svxlink-build/lib/SimplexLogic.so ] && [ -f /tmp/svxlink-26.05.2/src/svxlink/svxlink/events.tcl ]; then
	svxlink=/tmp/svxlink-build/bin/svxlink
	logic_core=/tmp/svxlink-build/lib
	events=/tmp/svxlink-26.05.2/src/svxlink/svxlink/events.tcl
	libdir=/tmp/svxlink-build/lib
fi
if [ -z "$svxlink" ] || [ -z "$logic_core" ] || [ -z "$events" ]; then
	echo "ok: svxlink is not installed; UDP DTMF TX check skipped"
	exit 0
fi

work=$(mktemp -d)
pid=""
trap 'if [ -n "${pid:-}" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi; rm -rf "$work"' EXIT
rx=47951
tx=47851
mkdir -p "$work/empty"
cat > "$work/svxlink.conf" <<EOF
[GLOBAL]
LOGICS=SimplexLogic
CFG_DIR=$work/empty
TIMESTAMP_FORMAT="%c"
CARD_SAMPLE_RATE=48000
LOGIC_CORE_PATH=$logic_core

[SimplexLogic]
TYPE=Simplex
RX=Rx1
TX=Tx1
CALLSIGN=W1AW
SHORT_IDENT_INTERVAL=0
LONG_IDENT_INTERVAL=0
EVENT_HANDLER=$events
DEFAULT_LANG=en_US

[Rx1]
TYPE=Local
AUDIO_DEV=udp:127.0.0.1:$rx
AUDIO_CHANNEL=0
SQL_DET=VOX
VOX_FILTER_DEPTH=150
VOX_THRESH=32767
DEEMPHASIS=0
SQL_HANGTIME=10
DTMF_DEC_TYPE=NONE
SEL5_DEC_TYPE=NONE
1750_MUTING=0
IB_AFSK_ENABLE=0
OB_AFSK_ENABLE=0

[Tx1]
TYPE=Local
AUDIO_DEV=udp:127.0.0.1:$tx
AUDIO_CHANNEL=0
PTT_TYPE=NONE
EOF
if [ -n "$libdir" ]; then
	export LD_LIBRARY_PATH="$libdir${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi
"$svxlink" --config="$work/svxlink.conf" --pidfile="$work/svx.pid" --logfile="$work/svx.log" >/dev/null 2>&1 &
pid=$!
ready=0
for _ in 1 2 3 4 5 6 7 8 9 10; do
	if grep -q 'Initialization done' "$work/svx.log" 2>/dev/null; then
		ready=1
		break
	fi
	if ! kill -0 "$pid" 2>/dev/null; then
		break
	fi
	sleep 0.2
done
if [ "$ready" -ne 1 ]; then
	echo "FAIL: svxlink did not start for the UDP DTMF check" >&2
	cat "$work/svx.log" >&2 || true
	exit 1
fi
python3 - "$rx" "$tx" <<'PY'
import math, socket, struct, sys, time
rx = int(sys.argv[1])
tx = int(sys.argv[2])
rate = 48000

def tone(f1, f2, ms, amp=16000):
    n = int(rate * ms / 1000)
    out = bytearray()
    for i in range(n):
        sample = amp * (math.sin(2 * math.pi * f1 * i / rate) + math.sin(2 * math.pi * f2 * i / rate)) / 2
        out += struct.pack("<h", int(max(-32767, min(32767, sample))))
    return bytes(out)

# DTMF * is 941+1209 Hz and # is 941+1477 Hz.
packet = tone(941, 1209, 250) + (b"\x00\x00" * int(rate * 0.08)) + tone(941, 1477, 250)
sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
listen = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
listen.bind(("127.0.0.1", tx))
listen.settimeout(0.2)
chunk = rate * 2 // 50
for off in range(0, len(packet), chunk):
    sock.sendto(packet[off:off + chunk], ("127.0.0.1", rx))
    time.sleep(0.02)
count = 0
end = time.time() + 1.2
while time.time() < end:
    try:
        listen.recvfrom(65535)
        count += 1
    except socket.timeout:
        pass
if count != 0:
    sys.stderr.write("FAIL: UDP DTMF *# produced %d TX packets\n" % count)
    sys.exit(1)
PY
echo "ok: a UDP DTMF *# packet produced no TX"
