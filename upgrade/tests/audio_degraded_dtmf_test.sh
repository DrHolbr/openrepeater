#!/bin/bash
# Capture-missing publish must not decode DTMF. Skip when svxlink is not installed.
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
svxlink=""
if command -v svxlink >/dev/null 2>&1; then
	svxlink=$(command -v svxlink)
fi
for bin in /usr/local/bin/svxlink /usr/bin/svxlink; do
	if [ -z "$svxlink" ] && [ -x "$bin" ]; then
		svxlink=$bin
	fi
done
if [ -z "$svxlink" ]; then
	echo "ok: svxlink is not installed; UDP DTMF TX check skipped"
	exit 0
fi

work=$(mktemp -d)
pid=""
trap 'if [ -n "${pid:-}" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi; rm -rf "$work"' EXIT
mkdir -p "$work/asound"
printf ' 0 [Headphones     ]: test - test\n                      test\n' > "$work/asound/cards"
printf '00-00: test : test : playback 1\n' > "$work/asound/pcm"
ORP_PROC_ASOUND="$work/asound" php - "$ROOT_DIR" "$work/svxlink.conf" <<'PHP'
<?php
$root = $argv[1];
$dest = $argv[2];
require $root . '/includes/classes/PathGuard.php';
require $root . '/includes/classes/GpioMap.php';
require $root . '/includes/classes/AudioMap.php';
require $root . '/includes/classes/SVXLink.php';
$settings = array(
	'callSign' => 'W1AW',
	'txTailValueSec' => '1',
	'txTone' => '',
	'txCtcssLevel' => '',
	'rxTone' => '',
	'repeaterDTMF_disable' => 'False',
);
$ports = array(1 => array(
	'rxAudioDev' => 'alsa:plughw:0|0',
	'txAudioDev' => 'alsa:plughw:0|0',
	'rxMode' => 'cos',
	'rxGPIO' => '',
	'txGPIO' => '',
));
$svx = new SVXLink($settings, $ports, array());
$config = array('GLOBAL' => array());
$config += $svx->build_rx(1);
$config += $svx->build_tx(1);
$config += $svx->build_logic_simplex('ORP_SimplexLogic_Port1', 1, false);
$config['GLOBAL'] += $svx->build_global();
$config['ORP_SimplexLogic_Port1']['OPEN_ON_DTMF'] = '*';
$config['ORP_SimplexLogic_Port1']['OPEN_ON_1750'] = '500';
$config['RX_Port1']['DTMF_DEC_TYPE'] = 'INTERNAL';
$config = $svx->sealPublishedConfig($config);
$ini = $svx->build_ini($config);
if (!is_string($ini) || strpos($ini, 'DTMF_DEC_TYPE=NONE') === false || strpos($ini, 'OPEN_ON_DTMF') !== false) {
	fwrite(STDERR, "FAIL: ORP did not publish a capture-missing simplex config\n");
	exit(1);
}
file_put_contents($dest, $ini);
PHP

run_dtmf() {
	local conf=$1
	local rx tx
	rx=$(sed -n 's/^AUDIO_DEV=udp:127.0.0.1://p' "$conf" | head -n 1)
	tx=$(sed -n 's/^AUDIO_DEV=udp:127.0.0.1://p' "$conf" | tail -n 1)
	: > "$work/svx.log"
	"$svxlink" --config="$conf" --logfile="$work/svx.log" >"$work/svx.out" 2>&1 &
	pid=$!
	local ready=0
	local _
	for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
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
		echo "FAIL: svxlink did not start" >&2
		cat "$work/svx.log" >&2 || true
		exit 1
	fi
	python3 - "$rx" "$tx" "$work/svx.log" <<'PY'
import math, socket, struct, sys, time
rx = int(sys.argv[1])
tx = int(sys.argv[2])
log_path = sys.argv[3]
rate = 48000

def samples(ms, gen):
    count = int(rate * ms / 1000)
    buf = bytearray()
    for i in range(count):
        value = int(max(-32767, min(32767, gen(i))))
        buf += struct.pack("<hh", value, value)
    return bytes(buf)

def tone(f1, f2, ms):
    return samples(ms, lambda i: 12000 * (math.sin(2 * math.pi * f1 * i / rate) + math.sin(2 * math.pi * f2 * i / rate)) / 2)

# Tone, then silence, so a digit that DTMF_DEC_TYPE=INTERNAL would decode can end.
packet = tone(941, 1209, 500) + samples(500, lambda i: 0)
listen = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
listen.bind(("127.0.0.1", tx))
listen.settimeout(0.2)
sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
before = open(log_path, "r", encoding="utf-8", errors="replace").read()
for off in range(0, len(packet), 1400):
    sock.sendto(packet[off:off + 1400], ("127.0.0.1", rx))
    time.sleep(0.01)
count = 0
end = time.time() + 0.8
while time.time() < end:
    try:
        listen.recvfrom(65535)
        count += 1
    except socket.timeout:
        pass
after = open(log_path, "r", encoding="utf-8", errors="replace").read()
added = after[len(before):] if after.startswith(before) else after
sys.stdout.write("%d\n" % count)
marker = "decode" if ("digit=" in added or "activated" in added) else "silent"
sys.stdout.write(marker + "\n")
PY
	kill "$pid" 2>/dev/null || true
	wait "$pid" 2>/dev/null || true
	pid=""
}

result=$(run_dtmf "$work/svxlink.conf")
packets=$(printf '%s\n' "$result" | head -n 1)
state=$(printf '%s\n' "$result" | tail -n 1)
if [ "$packets" != "0" ] || [ "$state" != "silent" ]; then
	echo "FAIL: capture-missing DTMF produced TX or a decode ($packets $state)" >&2
	exit 1
fi
sed 's/DTMF_DEC_TYPE=NONE/DTMF_DEC_TYPE=INTERNAL/' "$work/svxlink.conf" > "$work/internal.conf"
mut=$(run_dtmf "$work/internal.conf")
mut_state=$(printf '%s\n' "$mut" | tail -n 1)
if [ "$mut_state" != "decode" ]; then
	echo "FAIL: DTMF_DEC_TYPE=INTERNAL did not decode the tone-then-silence burst" >&2
	exit 1
fi
echo "ok: a UDP DTMF tone then silence produced no TX, and INTERNAL decodes it"
