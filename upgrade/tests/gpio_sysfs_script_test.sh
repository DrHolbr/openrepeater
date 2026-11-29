#!/bin/bash
# The exporter translates BCM and legacy MCP ids. It does not write the raw
# stored number to the export file, and it does not use the firmware expander.
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# shellcheck source=lib/fixture_tmpdir.sh
. "$ROOT_DIR/upgrade/tests/lib/fixture_tmpdir.sh"
orp_use_fixture_tmpdir
tmp=$(orp_mktemp_dir)
trap 'orp_cleanup_fixture "$tmp"' EXIT
sys="$tmp/sys"
mcp="$tmp/sys-mcp"
setup="$ROOT_DIR/install/scripts/svxlink_gpio_setup"

plant_soc() {
	local root=$1
	mkdir -p "$root/gpiochip512" "$root/gpiochip566"
	printf 'pinctrl-bcm2835\n' > "$root/gpiochip512/label"
	printf '512\n' > "$root/gpiochip512/base"
	printf '54\n' > "$root/gpiochip512/ngpio"
	printf 'gpiochip0\n' > "$root/gpiochip512/devname"
	printf 'raspberrypi-exp-gpio\n' > "$root/gpiochip566/label"
	printf '566\n' > "$root/gpiochip566/base"
	printf '8\n' > "$root/gpiochip566/ngpio"
	printf 'gpiochip1\n' > "$root/gpiochip566/devname"
	: > "$root/export"
	: > "$root/unexport"
}

plant_soc "$sys"
mkdir -p "$mcp/gpiochip512" "$mcp/gpiochip566" "$mcp/gpiochip600"
cp -a "$sys/gpiochip512" "$sys/gpiochip566" "$mcp/"
mkdir -p "$mcp/gpiochip600"
printf 'mcp23017\n' > "$mcp/gpiochip600/label"
printf '600\n' > "$mcp/gpiochip600/base"
printf '16\n' > "$mcp/gpiochip600/ngpio"
printf 'gpiochip2\n' > "$mcp/gpiochip600/devname"
: > "$mcp/export"
: > "$mcp/unexport"

ORP_GPIO_SYSFS="$sys" php "$ROOT_DIR/upgrade/tests/gpio_numbering_test.php"
# The PHP test switches to the mcp tree itself. Re-run the script cases here.
printf 'GPIO_OUT_HIGH="gpio498"\n' > "$tmp/only498.conf"
set +e
out=$(ORP_GPIO_SYSFS="$sys" ORP_GPIO_CONF="$tmp/only498.conf" "$setup" up 2>&1)
rc=$?
set -e
[ "$rc" -ne 0 ]
printf '%s\n' "$out" | grep -q 'GPIO pin 498 needs the MCP23017 expander'
[ ! -s "$sys/export" ]
printf 'GPIO_IN_LOW="gpio26"\nGPIO_OUT_HIGH="gpio18"\n' > "$tmp/bcm.conf"
out=$(ORP_GPIO_SYSFS="$sys" ORP_GPIO_CONF="$tmp/bcm.conf" "$setup" up)
printf '%s\n' "$out" | grep -q '^up$'
[ "$(cat "$sys/gpio538/direction")" = "in" ]
[ "$(cat "$sys/gpio530/direction")" = "out" ]
[ ! -e "$sys/gpio26" ]
[ ! -e "$sys/gpio18" ]
printf 'GPIO_OUT_HIGH="gpio498"\n' > "$tmp/mcp.conf"
out=$(ORP_GPIO_SYSFS="$mcp" ORP_GPIO_CONF="$tmp/mcp.conf" "$setup" up)
[ "$(cat "$mcp/gpio602/direction")" = "out" ]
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
echo "ok: the exporter uses base 512, refuses firmware and extra lines, and does not glob tokens"
