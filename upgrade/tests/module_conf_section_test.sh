#!/bin/bash
# A module config is one section. An injected directive is refused.
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# shellcheck source=lib/fixture_tmpdir.sh
. "$ROOT_DIR/upgrade/tests/lib/fixture_tmpdir.sh"
orp_use_fixture_tmpdir
tmp=$(orp_mktemp_dir)
trap 'orp_cleanup_fixture "$tmp"' EXIT

sed -n '/^module_conf_one_section()/,/^}/p' "$ROOT_DIR/install/scripts/orp_helper" > "$tmp/fn.sh"
# shellcheck disable=SC1091
. "$tmp/fn.sh"

clean=$tmp/ModuleEchoLink.conf
cat > "$clean" <<'EOF'
# EchoLink
[ModuleEchoLink]
NAME=EchoLink
ID=2
TIMEOUT=300
PASSWORD=secret
DESCRIPTION=A station
EOF

check() {
	local file=$1 name=$2 expect=$3
	set +e
	module_conf_one_section "$file" "$name"
	local rc=$?
	set -e
	if [ "$expect" = pass ] && [ "$rc" -ne 0 ]; then
		echo "FAIL: $name should pass" >&2
		exit 1
	fi
	if [ "$expect" = fail ] && [ "$rc" -eq 0 ]; then
		echo "FAIL: $name should be refused" >&2
		exit 1
	fi
}

check "$clean" ModuleEchoLink.conf pass

printf '%s\n' '[ModuleEchoLink]' 'NAME=EchoLink' '[RX]' 'TYPE=Local' > "$tmp/injected.conf"
check "$tmp/injected.conf" ModuleEchoLink.conf fail

printf '%s\n' '[ModuleEchoLink]' 'EVENT_HANDLER=/tmp/x' > "$tmp/event.conf"
check "$tmp/event.conf" ModuleEchoLink.conf fail

printf '%s\n' '[ModuleEchoLink]' 'NAME=EchoLink' '[ModuleEchoLink]' 'ID=2' > "$tmp/dup.conf"
check "$tmp/dup.conf" ModuleEchoLink.conf fail

printf '%s\n' '[ModuleHelp]' 'NAME=Help' > "$tmp/wrong.conf"
check "$tmp/wrong.conf" ModuleEchoLink.conf fail

: > "$tmp/empty.conf"
check "$tmp/empty.conf" ModuleEchoLink.conf fail

printf 'NAME=EchoLink\n[ModuleEchoLink]\n' > "$tmp/before.conf"
check "$tmp/before.conf" ModuleEchoLink.conf fail

printf '[ModuleEchoLink]\nNAME=EchoLink\n' > "$tmp/binary.conf"
printf '\000' >> "$tmp/binary.conf"
check "$tmp/binary.conf" ModuleEchoLink.conf fail

check "$tmp/missing.conf" ModuleEchoLink.conf fail

# A line longer than 4096 is split by svxlink's 16384-byte fgets and the tail
# would be parsed as a new directive. The cap is 4096.
{
	printf '[ModuleEchoLink]\nNAME='
	python3 -c 'import sys; sys.stdout.write("A"*4090)'
	printf '[RepeaterLogic]\nEVENT_HANDLER=/tmp/x\n'
} > "$tmp/overlong.conf"
check "$tmp/overlong.conf" ModuleEchoLink.conf fail

printf '%s\n' '[ModuleEchoLink]' 'NAME=EchoLink];exec evil' > "$tmp/name-tcl.conf"
check "$tmp/name-tcl.conf" ModuleEchoLink.conf fail
printf '%s\n' '[ModuleEchoLink]' 'NAME=Echo`id`' > "$tmp/name-tick.conf"
check "$tmp/name-tick.conf" ModuleEchoLink.conf fail
printf '%s\n' '[ModuleEchoLink]' 'NAME=EchoLink' 'TIMEOUT=1;exec id' > "$tmp/timeout-tcl.conf"
check "$tmp/timeout-tcl.conf" ModuleEchoLink.conf fail

printf '%s\n' '[ModuleEchoLink]' 'NAME=EchoLink' 'PLUGIN_NAME=../evil' > "$tmp/plugin-bad.conf"
check "$tmp/plugin-bad.conf" ModuleEchoLink.conf fail
printf '%s\n' '[ModuleEchoLink]' 'NAME=EchoLink' 'PLUGIN_NAME=MissingMod' > "$tmp/plugin-missing.conf"
check "$tmp/plugin-missing.conf" ModuleEchoLink.conf fail
moddir=$tmp/modules
mkdir -p "$moddir"
printf 'so\n' > "$moddir/ModuleEchoLink.so"
printf '%s\n' '[ModuleEchoLink]' 'NAME=EchoLink' 'PLUGIN_NAME=EchoLink' > "$tmp/plugin-ok.conf"
ORP_SVXLINK_MODULE_DIR="$moddir" check "$tmp/plugin-ok.conf" ModuleEchoLink.conf pass
ln -s /tmp/not-a-module "$moddir/ModuleOther.so"
printf '%s\n' '[ModuleEchoLink]' 'NAME=EchoLink' 'PLUGIN_NAME=Other' > "$tmp/plugin-link.conf"
ORP_SVXLINK_MODULE_DIR="$moddir" check "$tmp/plugin-link.conf" ModuleEchoLink.conf fail

libroot=$tmp/pi-lib
mkdir -p "$libroot/usr/local/lib/svxlink"
printf 'tcl\n' > "$libroot/usr/local/lib/svxlink/ModuleTcl.so"
printf '%s\n' '[ModuleAlertMode]' 'NAME=AlertMode' 'ID=3' 'TIMEOUT=60' 'PLUGIN_NAME=Tcl' > "$tmp/tcl-local.conf"
(
	unset ORP_SVXLINK_MODULE_DIR
	ORP_ROOT="$libroot" check "$tmp/tcl-local.conf" ModuleAlertMode.conf pass
)
echo "ok: plugin_so finds ModuleTcl.so under /usr/local/lib/svxlink"

sed -n '/^function modules_include()/,/^}/p' "$ROOT_DIR/install/scripts/orp_helper" > "$tmp/modules.sh"
# shellcheck disable=SC1091
. "$tmp/modules.sh"
printf 'MODULES=ModuleHelp\n' > "$tmp/modules.conf"
if ! modules_include "$tmp/modules.conf" ModuleHelp.conf; then
	echo "FAIL: ModuleHelp was not in MODULES" >&2
	exit 1
fi
if modules_include "$tmp/modules.conf" ModuleAlertMode.conf; then
	echo "FAIL: a disabled ModuleAlertMode.conf was treated as published" >&2
	exit 1
fi
grep -q 'ignored staged ${name}: not named in MODULES' "$ROOT_DIR/install/scripts/orp_helper"
echo "ok: a staged module that is not in MODULES is not published"

ORP_TEST_TMPDIR="$tmp" ORP_SVXLINK_MODULE_DIR="$moddir" php "$ROOT_DIR/upgrade/tests/module_conf_write_test.php" "$ROOT_DIR" "$tmp"
echo "ok: module configs are one section and injected directives are refused"
