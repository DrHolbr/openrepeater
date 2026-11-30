#!/bin/bash
# www-data writes a root:www-data 1770 staged dir. Root publishes it into a
# root:root 0755 /etc/svxlink. The writer does not use ORP_ROOT.
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# shellcheck source=lib/fixture_tmpdir.sh
. "$ROOT_DIR/upgrade/tests/lib/fixture_tmpdir.sh"
orp_refuse_root
# shellcheck source=lib/native_layout.sh
. "$ROOT_DIR/upgrade/tests/lib/native_layout.sh"

if [ "${ORP_PUBLISH_INNER:-}" = 1 ]; then
	mount -t tmpfs tmpfs /var/lib
	mkdir -p /var/lib/openrepeater/staged
	mount --bind "$ORP_PUBLISH_LIVE/var/lib/openrepeater/staged" /var/lib/openrepeater/staged
	setpriv --reuid=www-data --regid=www-data --init-groups -- \
		env ORP_GPIO_SYSFS="$ORP_GPIO_SYSFS" ORP_PROC_ASOUND="$ORP_PROC_ASOUND" \
		php "$ROOT_DIR/upgrade/tests/publish_real_config_test.php" "$ROOT_DIR"
	exit
fi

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
orp_mkdir "$live" "$live/etc/svxlink" "$live/var/backups/orp-ui" "$live/var/lib/openrepeater/staged"
orp_fixture_traverse "$live/var/lib/openrepeater/staged"
plant_native_layout "$live"
chmod 755 "$live" "$live/etc" "$live/etc/svxlink" "$live/var" "$live/var/backups" "$live/var/backups/orp-ui" \
	"$live/var/lib" "$live/var/lib/openrepeater"
printf 'orp-test\n' > "$host"
orp_copy_writable "$ROOT_DIR/install/sql/openrepeater.db" "$db"
sqlite3 "$db" "UPDATE settings SET value='W1AW' WHERE keyID='callSign';"
sqlite3 "$db" "UPDATE settings SET value='repeater' WHERE keyID='orp_Mode';"
sqlite3 "$db" "UPDATE settings SET value='beep' WHERE keyID='courtesyMode';"
apply_ident_profile "$db"
sudo -n chown root:root "$live/etc" "$live/etc/svxlink" \
	"$live/usr/local/share/svxlink/events.d" \
	"$live/var/backups" "$live/var/backups/orp-ui"
sudo -n chmod 755 "$live/etc" "$live/etc/svxlink" \
	"$live/usr/local/share/svxlink/events.d" \
	"$live/var/backups" "$live/var/backups/orp-ui"
sudo -n chown root:www-data "$live/var/lib/openrepeater/staged"
sudo -n chmod 1770 "$live/var/lib/openrepeater/staged"
sys="$tmp/sys"
mkdir -p "$sys/devices/soc" "$sys/devices/firmware"
printf 'pinctrl-bcm2835\n' > "$sys/devices/soc/label"
printf '512\n' > "$sys/devices/soc/base"
printf '54\n' > "$sys/devices/soc/ngpio"
printf 'gpiochip0\n' > "$sys/devices/soc/devname"
printf 'raspberrypi-exp-gpio\n' > "$sys/devices/firmware/label"
printf '566\n' > "$sys/devices/firmware/base"
printf '8\n' > "$sys/devices/firmware/ngpio"
printf 'gpiochip1\n' > "$sys/devices/firmware/devname"
ln -s devices/soc "$sys/gpiochip512"
ln -s devices/firmware "$sys/gpiochip566"
chmod -R a+rX "$sys"
orp_fixture_traverse "$sys"
asound="$tmp/asound"
mkdir -p "$asound"
printf ' 0 [Headphones     ]: test - test\n                      test\n' > "$asound/cards"
printf '00-00: test : test : playback 1 : capture 1\n' > "$asound/pcm"
chmod -R a+rX "$asound"

sudo -n unshare --mount env ORP_PUBLISH_INNER=1 ORP_PUBLISH_LIVE="$live" ORP_GPIO_SYSFS="$sys" ORP_PROC_ASOUND="$asound" \
	bash "$ROOT_DIR/upgrade/tests/publish_real_config_test.sh"
if [ -e "$live/etc/svxlink/svxlink.conf" ] || [ -e "$live/etc/svxlink/gpio.conf" ]; then
	echo "FAIL: www-data wrote a root-owned svxlink directory" >&2
	exit 1
fi

pub=$(sudo -n env ORP_BENCH_TEST_HARNESS=1 ORP_BENCH_HOSTNAME_FILE="$host" ORP_DB_PATH="$db" ORP_ROOT="$live" \
	"$ROOT_DIR/install/scripts/orp_helper" config publish)
printf '%s\n' "$pub" | grep -q '^published '
conf=$(cat "$live/etc/svxlink/svxlink.conf")
gpio=$(cat "$live/etc/svxlink/gpio.conf")
for needle in '[GLOBAL]' 'LOGICS=ORP_RepeaterLogic_Port1' '[ORP_RepeaterLogic_Port1]' 'TYPE=Repeater' 'PTT_TYPE=GPIOD' 'PTT_GPIOD_LINE=18'; do
	printf '%s\n' "$conf" | grep -q -F "$needle"
done
printf '%s\n' "$conf" | grep -q 'GPIO_OUT_HIGH' && {
	echo "FAIL: gpio.conf content was installed into svxlink.conf" >&2
	exit 1
}
printf '%s\n' "$gpio" | grep -q 'GPIO_OUT_HIGH="gpio530"'
echo "ok: root publish installs the www-data staged config into root-owned /etc/svxlink"
echo "ok: svxlink.conf has GLOBAL, LOGICS, and the repeater logic section"
