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

ORP_TEST_TMPDIR="$tmp" php "$ROOT_DIR/upgrade/tests/module_conf_write_test.php" "$ROOT_DIR" "$tmp"
echo "ok: module configs are one section and injected directives are refused"
