#!/bin/bash
# A custom identification clip is copied where 26.05 send_*_announce_ident plays it.
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# shellcheck source=lib/fixture_tmpdir.sh
. "$ROOT_DIR/upgrade/tests/lib/fixture_tmpdir.sh"
orp_refuse_root
# shellcheck source=lib/native_layout.sh
. "$ROOT_DIR/upgrade/tests/lib/native_layout.sh"
orp_use_fixture_tmpdir
tmp=$(orp_mktemp_dir)
cleanup() {
	sudo -n chown -R "$(id -u):$(id -g)" "$tmp" 2>/dev/null || true
	orp_cleanup_fixture "$tmp"
}
trap cleanup EXIT

live="$tmp/live"
db="$tmp/openrepeater.db"
host="$tmp/hostname"
orp_mkdir "$live" "$live/etc/svxlink" "$live/var/backups/orp-ui" \
	"$live/var/www/openrepeater/sounds/identification"
plant_native_layout "$live"
chmod 755 "$live" "$live/etc" "$live/etc/svxlink" "$live/var" "$live/var/backups" "$live/var/backups/orp-ui"
printf 'orp-test\n' > "$host"
orp_copy_writable "$ROOT_DIR/install/sql/openrepeater.db" "$db"
sqlite3 "$db" "UPDATE settings SET value='FIXTURE' WHERE keyID='callSign';"
apply_ident_profile "$db"
printf 'short-clip\n' > "$live/var/www/openrepeater/sounds/identification/Sample_Short_ID_Clip.wav"
printf 'long-clip\n' > "$live/var/www/openrepeater/sounds/identification/Sample_Long_ID_Clip.wav"
# The Pi library files are www-data's. Root must not open them.
orp_fixture_traverse "$live/var/www/openrepeater/sounds/identification"
sudo -n chown www-data:www-data \
	"$live/var/www/openrepeater/sounds/identification/Sample_Short_ID_Clip.wav" \
	"$live/var/www/openrepeater/sounds/identification/Sample_Long_ID_Clip.wav"
sqlite3 "$db" "
UPDATE settings SET value='custom' WHERE keyID='ID_Short_Mode';
UPDATE settings SET value='Sample_Short_ID_Clip.wav' WHERE keyID='ID_Short_CustomFile';
UPDATE settings SET value='custom' WHERE keyID='ID_Long_Mode';
UPDATE settings SET value='Sample_Long_ID_Clip.wav' WHERE keyID='ID_Long_CustomFile';
UPDATE settings SET value='5' WHERE keyID='ID_Long_IntervalMin';
UPDATE settings SET value='False' WHERE keyID='ID_Short_AppendMorse';
UPDATE settings SET value='False' WHERE keyID='ID_Long_AppendMorse';
"

export ORP_BENCH_TEST_HARNESS=1
export ORP_BENCH_HOSTNAME_FILE="$host"
export ORP_DB_PATH="$db"
export ORP_ROOT="$live"
events="$live/usr/local/share/svxlink/events.d"
sudo -n chown root:root "$events"
publish() {
	sudo -n env ORP_BENCH_TEST_HARNESS=1 ORP_BENCH_HOSTNAME_FILE="$host" ORP_DB_PATH="$db" ORP_ROOT="$live" \
		"$ROOT_DIR/install/scripts/orp_helper" config publish "$@"
}

publish >/dev/null
dest="$live/etc/svxlink/svxlink.conf"
grep -q '^SHORT_ANNOUNCE_ENABLE=1$' "$dest"
grep -q '^LONG_ANNOUNCE_ENABLE=1$' "$dest"
grep -q '^SHORT_ANNOUNCE_FILE=/usr/local/share/svxlink/sounds/identification/Sample_Short_ID_Clip.wav$' "$dest"
grep -q '^LONG_ANNOUNCE_FILE=/usr/local/share/svxlink/sounds/identification/Sample_Long_ID_Clip.wav$' "$dest"
grep -q '^SHORT_VOICE_ID_ENABLE=0$' "$dest"
grep -q '^LONG_VOICE_ID_ENABLE=0$' "$dest"
grep -q '^PTT_TYPE=NONE$' "$dest"
[ "$(cat "$live/usr/local/share/svxlink/sounds/identification/Sample_Short_ID_Clip.wav")" = "short-clip" ]
[ "$(cat "$live/usr/local/share/svxlink/sounds/identification/Sample_Long_ID_Clip.wav")" = "long-clip" ]
echo "ok: custom identification clips are published for the 26.05 announce handler"

rm -f "$live/var/www/openrepeater/sounds/identification/Sample_Long_ID_Clip.wav"
sum=$(sha256sum "$dest" | awk '{print $1}')
set +e
out=$(publish 2>&1)
rc=$?
set -e
[ "$rc" -ne 0 ]
printf '%s\n' "$out" | grep -q 'mode custom is not published'
[ "$(sha256sum "$dest" | awk '{print $1}')" = "$sum" ]
echo "ok: a missing custom identification clip is not published"

clips="$live/var/www/openrepeater/sounds/identification"
refuse_clip() {
	local label=$1
	sum=$(sha256sum "$dest" | awk '{print $1}')
	set +e
	out=$(sudo -n env ORP_BENCH_TEST_HARNESS=1 ORP_BENCH_HOSTNAME_FILE="$host" ORP_DB_PATH="$db" ORP_ROOT="$live" \
		"$ROOT_DIR/install/scripts/orp_helper" config publish 2>&1)
	rc=$?
	set -e
	[ "$rc" -ne 0 ]
	printf '%s\n' "$out" | grep -q 'not a regular file'
	[ "$(sha256sum "$dest" | awk '{print $1}')" = "$sum" ]
	echo "ok: ${label}"
}
: > "$clips/Sample_Long_ID_Clip.wav"
sudo -n chown www-data:www-data "$clips/Sample_Long_ID_Clip.wav"
refuse_clip "an empty identification clip is not published"
rm -f "$clips/Sample_Long_ID_Clip.wav"
mkfifo "$clips/Sample_Long_ID_Clip.wav"
sudo -n chown www-data:www-data "$clips/Sample_Long_ID_Clip.wav"
refuse_clip "a fifo identification clip is not published"
rm -f "$clips/Sample_Long_ID_Clip.wav"
ln -s /etc/shadow "$clips/Sample_Long_ID_Clip.wav"
refuse_clip "a symlinked identification clip is not published"
rm -f "$clips/Sample_Long_ID_Clip.wav"
truncate -s 67108865 "$clips/Sample_Long_ID_Clip.wav"
sudo -n chown www-data:www-data "$clips/Sample_Long_ID_Clip.wav"
sum=$(sha256sum "$dest" | awk '{print $1}')
set +e
out=$(publish 2>&1)
rc=$?
set -e
[ "$rc" -ne 0 ]
printf '%s\n' "$out" | grep -q 'larger than 67108864 bytes'
[ "$(sha256sum "$dest" | awk '{print $1}')" = "$sum" ]
echo "ok: an identification clip over 64 MiB is not published"
sqlite3 "$db" "UPDATE settings SET value='../shadow.wav' WHERE keyID='ID_Long_CustomFile';"
sum=$(sha256sum "$dest" | awk '{print $1}')
set +e
out=$(publish 2>&1)
rc=$?
set -e
[ "$rc" -ne 0 ]
printf '%s\n' "$out" | grep -q 'clip name is not a plain WAV'
[ "$(sha256sum "$dest" | awk '{print $1}')" = "$sum" ]
echo "ok: a bad identification clip name is not published"
echo "custom identification publish checks passed"
