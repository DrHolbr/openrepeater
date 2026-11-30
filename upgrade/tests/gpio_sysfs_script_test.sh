#!/bin/bash
# The exporter translates BCM and legacy MCP ids. It does not write the raw
# stored number to the export file, and it does not use the firmware expander.
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# shellcheck source=lib/fixture_tmpdir.sh
. "$ROOT_DIR/upgrade/tests/lib/fixture_tmpdir.sh"
orp_refuse_root
orp_use_fixture_tmpdir
tmp=$(orp_mktemp_dir)
trap 'orp_cleanup_fixture "$tmp"' EXIT
sys="$tmp/sys"
mcp="$tmp/sys-mcp"
setup="$ROOT_DIR/install/scripts/svxlink_gpio_setup"

plant_chip() {
	local class=$1 name=$2 devdir=$3 label=$4 base=$5 ngpio=$6 devname=$7
	mkdir -p "$class/devices/$devdir"
	printf '%s\n' "$label" > "$class/devices/$devdir/label"
	printf '%s\n' "$base" > "$class/devices/$devdir/base"
	printf '%s\n' "$ngpio" > "$class/devices/$devdir/ngpio"
	printf '%s\n' "$devname" > "$class/devices/$devdir/devname"
	ln -s "devices/$devdir" "$class/$name"
}

plant_soc() {
	local root=$1
	plant_chip "$root" gpiochip512 soc pinctrl-bcm2835 512 54 gpiochip0
	plant_chip "$root" gpiochip566 firmware raspberrypi-exp-gpio 566 8 gpiochip1
	: > "$root/export"
	: > "$root/unexport"
}

plant_soc "$sys"
plant_chip "$mcp" gpiochip512 soc pinctrl-bcm2835 512 54 gpiochip0
plant_chip "$mcp" gpiochip566 firmware raspberrypi-exp-gpio 566 8 gpiochip1
plant_chip "$mcp" gpiochip600 mcp mcp23017 600 16 gpiochip2
: > "$mcp/export"
: > "$mcp/unexport"
[ -L "$sys/gpiochip512" ]
[ -L "$mcp/gpiochip600" ]

ORP_GPIO_SYSFS="$sys" php "$ROOT_DIR/upgrade/tests/gpio_numbering_test.php"
# The PHP test switches to the mcp tree itself. Re-run the script cases here.
printf 'GPIO_IN_LOW="gpio26"\nGPIO_OUT_HIGH="gpio498"\n' > "$tmp/only498.conf"
printf 'leftover\n' > "$tmp/.gpio-degraded.leftover"
out=$(ORP_GPIO_DEGRADED="$tmp/degraded-missing" ORP_GPIO_SYSFS="$sys" ORP_GPIO_CONF="$tmp/only498.conf" "$setup" up 2>&1)
printf '%s\n' "$out" | grep -q '^up$'
printf '%s\n' "$out" | grep -q 'degraded: GPIO pin 498 needs the MCP23017 expander'
[ "$(cat "$sys/gpio538/direction")" = "in" ]
[ ! -e "$sys/gpio498" ]
grep -q '^GPIO 498$' "$tmp/degraded-missing"
[ ! -e "$tmp/.gpio-degraded.leftover" ]
printf 'PTT 498\n' > "$tmp/degraded-present"
printf 'GPIO_OUT_HIGH="gpio498"\n' > "$tmp/mcp.conf"
printf 'GPIO_IN_LOW="gpio26"\nGPIO_OUT_HIGH="gpio18"\n' > "$tmp/bcm.conf"
out=$(ORP_GPIO_SYSFS="$sys" ORP_GPIO_CONF="$tmp/bcm.conf" "$setup" up)
printf '%s\n' "$out" | grep -q '^up$'
[ -L "$sys/gpio538" ]
[ -L "$sys/gpio530" ]
case "$(readlink -f -- "$sys/gpio538")" in
	"$sys/devices/"*) ;;
	*) echo "FAIL: exported gpio538 is not a devices symlink" >&2; exit 1 ;;
esac
[ "$(cat "$sys/gpio538/direction")" = "in" ]
[ "$(cat "$sys/gpio530/direction")" = "out" ]
[ ! -e "$sys/gpio26" ]
[ ! -e "$sys/gpio18" ]
out=$(ORP_GPIO_SYSFS="$sys" ORP_GPIO_CONF="$tmp/bcm.conf" "$setup" down)
printf '%s\n' "$out" | grep -q '^down$'
out=$(ORP_GPIO_SYSFS="$sys" ORP_GPIO_CONF="$tmp/bcm.conf" "$setup" up)
printf '%s\n' "$out" | grep -q '^up$'
printf 'stale\n' > "$sys/gpio530/direction"
out=$(ORP_GPIO_SYSFS="$sys" ORP_GPIO_CONF="$tmp/bcm.conf" "$setup" up)
[ "$(cat "$sys/gpio530/direction")" = "out" ]
[ -L "$sys/gpio530" ]
printf 'GPIO_OUT_HIGH="gpio498"\n' > "$tmp/mcp.conf"
printf 'PTT 498\n' > "$tmp/degraded-present"
out=$(ORP_GPIO_DEGRADED="$tmp/degraded-present" ORP_GPIO_SYSFS="$mcp" ORP_GPIO_CONF="$tmp/mcp.conf" "$setup" up)
[ "$(cat "$mcp/gpio602/direction")" = "out" ]
[ ! -e "$tmp/degraded-present" ]
printf 'GPIO_OUT_HIGH="1234"\n' > "$tmp/dtmf.conf"
set +e
out=$(ORP_GPIO_SYSFS="$sys" ORP_GPIO_CONF="$tmp/dtmf.conf" "$setup" up 2>&1)
rc=$?
set -e
[ "$rc" -ne 0 ]
printf '%s\n' "$out" | grep -q 'not a BCM line'
printf 'GPIO_OUT_HIGH="gpio566"\n' > "$tmp/firmware.conf"
set +e
out=$(ORP_GPIO_SYSFS="$sys" ORP_GPIO_CONF="$tmp/firmware.conf" "$setup" up 2>&1)
rc=$?
set -e
[ "$rc" -ne 0 ]
printf '%s\n' "$out" | grep -q 'not a BCM line'
[ ! -e "$sys/gpio566" ]
printf 'GPIO_OUT_HIGH="gpio540"\n' > "$tmp/soc-extra.conf"
set +e
out=$(ORP_GPIO_SYSFS="$sys" ORP_GPIO_CONF="$tmp/soc-extra.conf" "$setup" up 2>&1)
rc=$?
set -e
[ "$rc" -ne 0 ]
[ ! -e "$sys/gpio540" ]
printf 'GPIO_OUT_HIGH="gpio600"\nGPIO_OUT_LOW="gpio615"\n' > "$tmp/mcp-live.conf"
out=$(ORP_GPIO_SYSFS="$mcp" ORP_GPIO_CONF="$tmp/mcp-live.conf" "$setup" up)
[ "$(cat "$mcp/gpio600/direction")" = "out" ]
[ "$(cat "$mcp/gpio615/direction")" = "out" ]
printf 'GPIO_OUT_HIGH="gpio616"\n' > "$tmp/mcp-extra.conf"
set +e
out=$(ORP_GPIO_SYSFS="$mcp" ORP_GPIO_CONF="$tmp/mcp-extra.conf" "$setup" up 2>&1)
rc=$?
set -e
[ "$rc" -ne 0 ]
[ ! -e "$mcp/gpio616" ]
: > "$sys/export"
rm -rf "$sys/gpio530" "$sys/gpio18"
mkdir -p "$tmp/cwd"
printf 'decoy\n' > "$tmp/cwd/gpio18"
printf 'GPIO_OUT_HIGH="*"\n' > "$tmp/glob.conf"
set +e
out=$(cd "$tmp/cwd" && ORP_GPIO_SYSFS="$sys" ORP_GPIO_CONF="$tmp/glob.conf" "$setup" up 2>&1)
rc=$?
set -e
[ "$rc" -ne 0 ]
[ ! -s "$sys/export" ]
[ ! -e "$sys/gpio18" ]
[ ! -e "$sys/gpio530" ]
printf 'GPIO_OUT_HIGH="gpio08"\nGPIO_OUT_LOW="gpio010"\n' > "$tmp/decimal.conf"
out=$(ORP_GPIO_SYSFS="$sys" ORP_GPIO_CONF="$tmp/decimal.conf" "$setup" up)
[ "$(cat "$sys/gpio520/direction")" = "out" ]
[ "$(cat "$sys/gpio522/direction")" = "out" ]
[ ! -e "$sys/gpio512" ]
rm -rf "$sys/gpio522"
mkdir -p "$tmp/canary-pin"
printf 'untouched\n' > "$tmp/canary-pin/direction"
ln -s "$tmp/canary-pin" "$sys/gpio522"
set +e
out=$(ORP_GPIO_SYSFS="$sys" ORP_GPIO_CONF="$tmp/decimal.conf" "$setup" up 2>&1)
rc=$?
set -e
[ "$rc" -ne 0 ]
printf '%s\n' "$out" | grep -q 'outside /sys/devices'
[ "$(cat "$tmp/canary-pin/direction")" = "untouched" ]
rm -rf "$sys/gpio530" "$sys/devices/gpio530"
printf 'not-a-directory\n' > "$sys/devices/plain"
ln -s "devices/plain" "$sys/gpio530"
set +e
out=$(ORP_GPIO_SYSFS="$sys" ORP_GPIO_CONF="$tmp/bcm.conf" "$setup" up 2>&1)
rc=$?
set -e
[ "$rc" -ne 0 ]
printf '%s\n' "$out" | grep -q 'no writable direction file'
[ "$(cat "$sys/devices/plain")" = "not-a-directory" ]
rm -f "$sys/gpio530"
mkdir -p "$sys/devices/gpio530"
ln -s "devices/gpio530" "$sys/gpio530"
set +e
out=$(ORP_GPIO_SYSFS="$sys" ORP_GPIO_CONF="$tmp/bcm.conf" "$setup" up 2>&1)
rc=$?
set -e
[ "$rc" -ne 0 ]
printf '%s\n' "$out" | grep -q 'no writable direction file'
echo "ok: exported gpioN symlinks into devices can be republished, and a bad device target is refused"
