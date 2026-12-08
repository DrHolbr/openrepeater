#!/bin/bash
# A module config is one section. An injected directive is refused.
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# shellcheck source=lib/fixture_tmpdir.sh
. "$ROOT_DIR/upgrade/tests/lib/fixture_tmpdir.sh"
orp_refuse_root
orp_use_fixture_tmpdir
tmp=$(orp_mktemp_dir)
cleanup() {
	sudo -n chown -R "$(id -u):$(id -g)" "$tmp" 2>/dev/null || true
	orp_cleanup_fixture "$tmp"
}
trap cleanup EXIT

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
fs=$tmp/plugin-fs
moddir=$fs/usr/local/lib/svxlink
mkdir -p "$moddir" "$tmp/empty-root"
printf 'so\n' > "$moddir/ModuleEchoLink.so"
printf 'tcl\n' > "$moddir/ModuleTcl.so"
sudo -n chown -R root:root "$fs" "$tmp/empty-root"
sudo -n chmod 755 "$fs" "$fs/usr" "$fs/usr/local" "$fs/usr/local/lib" "$moddir" "$tmp/empty-root"
sudo -n chmod 644 "$moddir/ModuleEchoLink.so" "$moddir/ModuleTcl.so"
printf '%s\n' 'passwd: files' 'group: files' > "$tmp/nsswitch"
printf '%s\n' 'root:x:0:' 'staff:x:50:' > "$tmp/group"
printf '%s\n' 'root:x:0:0:root:/root:/bin/sh' > "$tmp/passwd"
export ORP_BENCH_TEST_HARNESS=1
export ORP_PLUGIN_WALK_ROOT=$fs
export ORP_ROOT=$fs
export ORP_GROUP_FILE=$tmp/group
export ORP_PASSWD_FILE=$tmp/passwd
export ORP_NSSWITCH_FILE=$tmp/nsswitch
mkdir -p "$tmp/userdb-root"
export ORP_USERDB_ROOT=$tmp/userdb-root
plugin_case() {
	local expect=$1
	shift
	(
		export ORP_BENCH_TEST_HARNESS=1
		export ORP_PLUGIN_WALK_ROOT=$fs
		export ORP_ROOT=$fs
		export ORP_GROUP_FILE=$tmp/group
		export ORP_PASSWD_FILE=$tmp/passwd
		export ORP_NSSWITCH_FILE=$tmp/nsswitch
		export ORP_USERDB_ROOT=$tmp/userdb-root
		unset ORP_SVXLINK_MODULE_DIR
		"$@"
		check "$tmp/tcl-local.conf" ModuleAlertMode.conf "$expect"
	)
}
printf '%s\n' '[ModuleAlertMode]' 'NAME=AlertMode' 'ID=3' 'TIMEOUT=60' 'PLUGIN_NAME=Tcl' > "$tmp/tcl-local.conf"
sudo -n chown root:50 "$fs/usr/local" "$fs/usr/local/lib"
sudo -n chmod 2775 "$fs/usr/local" "$fs/usr/local/lib"
sudo -n chown root:root "$moddir" "$moddir/ModuleTcl.so"
sudo -n chmod 755 "$moddir"
sudo -n chmod 644 "$moddir/ModuleTcl.so"
plugin_case pass
echo "ok: plugin_so accepts 2775 root:staff inside the fixture when staff is empty"
printf '%s\n' 'root:x:0:' 'staff:x:50:alice' > "$tmp/group"
plugin_case fail
echo "ok: plugin_so refuses staff when it has a member"
printf '%s\n' 'root:x:0:' 'staff:x:50:' > "$tmp/group"
printf '%s\n' 'root:x:0:0:root:/root:/bin/sh' 'bob:x:1000:50:bob:/home/bob:/bin/sh' > "$tmp/passwd"
plugin_case fail
echo "ok: plugin_so refuses staff when an account uses it as a primary gid"
printf '%s\n' 'root:x:0:0:root:/root:/bin/sh' > "$tmp/passwd"
printf '%s\n' 'root:x:0:' 'staff:x:50:' 'extra:x:50:' > "$tmp/group"
plugin_case fail
echo "ok: plugin_so refuses a duplicate gid line"
printf '%s\n' 'root:x:0:' 'staff:x:50:' '+:::' > "$tmp/group"
plugin_case fail
echo "ok: plugin_so refuses an NSS compat line"
printf '%s\n' 'root:x:0:' 'audio:x:50:' > "$tmp/group"
plugin_case fail
echo "ok: plugin_so refuses a memberless group that is not staff"
printf '%s\n' 'passwd: files' 'group: files systemd' 'initgroups: files' > "$tmp/nsswitch"
printf '%s\n' 'root:x:0:' 'staff:x:50:' > "$tmp/group"
plugin_case pass
echo "ok: plugin_so accepts group files systemd with files-only initgroups"
mkdir -p "$tmp/userdb-root/etc/userdb"
printf 'staff\n' > "$tmp/userdb-root/etc/userdb/staff.membership"
plugin_case fail
rm -f "$tmp/userdb-root/etc/userdb/staff.membership"
echo "ok: plugin_so refuses group files systemd when a userdb drop-in exists"
mkdir -p "$tmp/userdb-root/var/lib/systemd/home"
plugin_case fail
rm -rf "$tmp/userdb-root/var"
echo "ok: plugin_so refuses group files systemd when systemd-homed state exists"
printf '%s\n' 'passwd: files' 'group: files' 'initgroups: files ldap' > "$tmp/nsswitch"
plugin_case fail
echo "ok: plugin_so refuses initgroups with a non-files source"
printf '%s\n' 'passwd: files systemd' 'group: files' > "$tmp/nsswitch"
plugin_case fail
echo "ok: plugin_so refuses nsswitch sources other than files"
printf '%s\n' 'passwd: files' 'group: files' > "$tmp/nsswitch"
sudo -n chown root:root "$fs/usr/local" "$fs/usr/local/lib"
sudo -n chmod 775 "$fs/usr/local" "$fs/usr/local/lib"
plugin_case pass
echo "ok: plugin_so accepts a group-writable ancestor owned by gid 0 with no members"
printf '%s\n' 'root:x:0:alice' 'staff:x:50:' > "$tmp/group"
plugin_case fail
echo "ok: plugin_so refuses gid 0 when the group has a member"
printf '%s\n' 'root:x:0:' 'staff:x:50:' > "$tmp/group"
sudo -n chmod 1777 "$fs/usr/local"
plugin_case fail
echo "ok: plugin_so refuses a world-writable ancestor in the fixture"
sudo -n chmod 755 "$fs/usr/local" "$fs/usr/local/lib"
sudo -n ln -s ModuleTcl.so "$moddir/ModuleLink.so"
printf '%s\n' '[ModuleAlertMode]' 'NAME=AlertMode' 'PLUGIN_NAME=Link' > "$tmp/tcl-link.conf"
(
	export ORP_BENCH_TEST_HARNESS=1 ORP_PLUGIN_WALK_ROOT=$fs ORP_ROOT=$fs
	export ORP_GROUP_FILE=$tmp/group ORP_PASSWD_FILE=$tmp/passwd ORP_NSSWITCH_FILE=$tmp/nsswitch
	unset ORP_SVXLINK_MODULE_DIR
	check "$tmp/tcl-link.conf" ModuleAlertMode.conf fail
)
echo "ok: plugin_so refuses a symlinked module in the fixture"
linkroot=$tmp/svxlink-link
ln -s "$moddir" "$linkroot"
(
	export ORP_BENCH_TEST_HARNESS=1 ORP_PLUGIN_WALK_ROOT=$fs ORP_ROOT=$tmp/empty-root
	export ORP_GROUP_FILE=$tmp/group ORP_PASSWD_FILE=$tmp/passwd ORP_NSSWITCH_FILE=$tmp/nsswitch
	ORP_SVXLINK_MODULE_DIR="$linkroot" check "$tmp/tcl-local.conf" ModuleAlertMode.conf fail
)
echo "ok: plugin_so refuses a symlinked search root in the fixture"
sudo -n chmod 777 "$moddir"
plugin_case fail
echo "ok: plugin_so refuses a group-writable immediate directory"
sudo -n chmod 755 "$moddir"
sudo -n chmod 666 "$moddir/ModuleTcl.so"
plugin_case fail
echo "ok: plugin_so refuses a world-writable module file"
sudo -n chmod 644 "$moddir/ModuleTcl.so"
printf '%s\n' '[ModuleEchoLink]' 'NAME=EchoLink' 'PLUGIN_NAME=EchoLink' > "$tmp/plugin-ok.conf"
(
	export ORP_BENCH_TEST_HARNESS=1 ORP_PLUGIN_WALK_ROOT=$fs ORP_ROOT=$fs
	export ORP_GROUP_FILE=$tmp/group ORP_PASSWD_FILE=$tmp/passwd ORP_NSSWITCH_FILE=$tmp/nsswitch
	unset ORP_SVXLINK_MODULE_DIR
	check "$tmp/plugin-ok.conf" ModuleEchoLink.conf pass
)
echo "ok: plugin_so finds ModuleTcl.so under the fixture /usr/local/lib/svxlink"

sed -n '/^function global_logics()/,/^}/p' "$ROOT_DIR/install/scripts/orp_helper" > "$tmp/modules.sh"
sed -n '/^function modules_include()/,/^}/p' "$ROOT_DIR/install/scripts/orp_helper" >> "$tmp/modules.sh"
sed -n '/^function logics_include()/,/^}/p' "$ROOT_DIR/install/scripts/orp_helper" >> "$tmp/modules.sh"
# shellcheck disable=SC1091
. "$tmp/modules.sh"
cat > "$tmp/modules.conf" <<'EOF'
[GLOBAL]
LOGICS=ORP_RepeaterLogic_Port1
MODULES=ModuleAlertMode

[ORP_RepeaterLogic_Port1]
MODULES=ModuleHelp

[Other]
MODULES=ModuleAlertMode
EOF
if modules_include "$tmp/modules.conf" ModuleAlertMode.conf; then
	echo "FAIL: MODULES= in GLOBAL installed ModuleAlertMode.conf" >&2
	exit 1
fi
if ! modules_include "$tmp/modules.conf" ModuleHelp.conf; then
	echo "FAIL: ModuleHelp in the active logic section was not published" >&2
	exit 1
fi
cat > "$tmp/modules-active.conf" <<'EOF'
[GLOBAL]
LOGICS=ORP_RepeaterLogic_Port1
MODULES=ModuleHelp

[ORP_RepeaterLogic_Port1]
MODULES=ModuleAlertMode
EOF
if ! modules_include "$tmp/modules-active.conf" ModuleAlertMode.conf; then
	echo "FAIL: ModuleAlertMode in the active logic section was not published" >&2
	exit 1
fi
cat > "$tmp/modules-last.conf" <<'EOF'
[ORP_RepeaterLogic_Port1]
LOGICS=ORP_RepeaterLogic_Port1
MODULES=ModuleHelp

[GLOBAL]
LOGICS=ORP_SimplexLogic_Port9
LOGICS=ORP_SimplexLogic_Port2

[ORP_SimplexLogic_Port2]
MODULES=ModuleHelp,ModuleProbe
MODULES=ModuleAlertMode
EOF
if modules_include "$tmp/modules-last.conf" ModuleHelp.conf; then
	echo "FAIL: LOGICS outside GLOBAL or the first MODULES line was used" >&2
	exit 1
fi
if ! modules_include "$tmp/modules-last.conf" ModuleAlertMode.conf; then
	echo "FAIL: the last MODULES line in the GLOBAL logic was not used" >&2
	exit 1
fi
if ! logics_include "$tmp/modules-last.conf" ORP_SimplexLogic_Port2.tcl; then
	echo "FAIL: the last LOGICS line in GLOBAL was not used" >&2
	exit 1
fi
if logics_include "$tmp/modules-last.conf" ORP_RepeaterLogic_Port1.tcl; then
	echo "FAIL: LOGICS outside GLOBAL selected a logic" >&2
	exit 1
fi
# shellcheck disable=SC2016
grep -q 'ignored staged ${name}: not named in MODULES' "$ROOT_DIR/install/scripts/orp_helper"
echo "ok: LOGICS comes from GLOBAL and the last MODULES line is published"

ORP_TEST_TMPDIR="$tmp" ORP_SVXLINK_MODULE_DIR="$moddir" php "$ROOT_DIR/upgrade/tests/module_conf_write_test.php" "$ROOT_DIR" "$tmp"
echo "ok: module configs are one section and injected directives are refused"
