#!/bin/bash
# A module config is one section. An injected directive is refused.
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# shellcheck source=lib/fixture_tmpdir.sh
. "$ROOT_DIR/upgrade/tests/lib/fixture_tmpdir.sh"
orp_use_fixture_tmpdir
tmp=$(orp_mktemp_dir)
live=/usr/local/lib/svxlink
orig_usr_local=""
orig_usr_local_lib=""
apply_saved_mode() {
	local spec=$1 path=$2 mode rest uid gid
	mode=${spec%%:*}
	rest=${spec#*:}
	uid=${rest%%:*}
	gid=${rest#*:}
	# Numeric chmod keeps a directory setgid bit. Clear it unless the
	# saved mode had setgid (octal bit 02000).
	sudo -n chmod "$mode" "$path"
	if [ $((8#$mode & 02000)) -eq 0 ]; then
		sudo -n chmod g-s "$path"
	fi
	sudo -n chown "$uid:$gid" "$path"
}
restore_usr_local() {
	[ -n "$orig_usr_local" ] || return 0
	apply_saved_mode "$orig_usr_local" /usr/local
	apply_saved_mode "$orig_usr_local_lib" /usr/local/lib
	orig_usr_local=""
	orig_usr_local_lib=""
}
cleanup() {
	restore_usr_local
	sudo -n rm -f "$live/ModuleEchoLink.so" "$live/ModuleOther.so" "$live/ModuleTcl.so" "$live/ModuleLink.so" "$live/ModuleOrpAncestor.so" 2>/dev/null || true
	sudo -n rm -rf /usr/local/lib/orp-wx 2>/dev/null || true
	sudo -n rmdir "$live" 2>/dev/null || true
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
moddir=$tmp/modules
mkdir -p "$moddir"
printf 'so\n' > "$moddir/ModuleEchoLink.so"
ln -s /tmp/not-a-module "$moddir/ModuleOther.so"
chmod 755 "$moddir"
chmod 644 "$moddir/ModuleEchoLink.so"
sudo -n chown root:root "$moddir" "$moddir/ModuleEchoLink.so"
sudo -n mkdir -p -m 755 "$live"
printf 'so\n' | sudo -n tee "$live/ModuleEchoLink.so" >/dev/null
sudo -n chmod 644 "$live/ModuleEchoLink.so"
sudo -n chown root:root "$live" "$live/ModuleEchoLink.so"
printf '%s\n' '[ModuleEchoLink]' 'NAME=EchoLink' 'PLUGIN_NAME=EchoLink' > "$tmp/plugin-ok.conf"
ORP_SVXLINK_MODULE_DIR="$live" ORP_ROOT="$tmp/no-such-root" check "$tmp/plugin-ok.conf" ModuleEchoLink.conf pass
printf '%s\n' '[ModuleEchoLink]' 'NAME=EchoLink' 'PLUGIN_NAME=Other' > "$tmp/plugin-link.conf"
sudo -n ln -s ModuleEchoLink.so "$live/ModuleOther.so"
ORP_SVXLINK_MODULE_DIR="$live" ORP_ROOT="$tmp/no-such-root" check "$tmp/plugin-link.conf" ModuleEchoLink.conf fail

badroot=$tmp/bad-plugin
mkdir -p "$badroot"
printf 'x\n' > "$badroot/ModuleOrpFixtureReject.so"
chmod 777 "$badroot"
chmod 666 "$badroot/ModuleOrpFixtureReject.so"
printf '%s\n' '[ModuleEchoLink]' 'NAME=EchoLink' 'PLUGIN_NAME=OrpFixtureReject' > "$tmp/plugin-open.conf"
ORP_SVXLINK_MODULE_DIR="$badroot" ORP_ROOT="$tmp/no-such-root" check "$tmp/plugin-open.conf" ModuleEchoLink.conf fail
echo "ok: plugin_so refuses a non-root group-writable module"

libroot=$tmp/pi-lib
mkdir -p "$libroot/usr/local/lib/svxlink"
printf 'tcl\n' > "$libroot/usr/local/lib/svxlink/ModuleTcl.so"
chmod 755 "$libroot/usr/local/lib/svxlink"
chmod 644 "$libroot/usr/local/lib/svxlink/ModuleTcl.so"
sudo -n chown root:root "$libroot/usr/local/lib/svxlink" "$libroot/usr/local/lib/svxlink/ModuleTcl.so"
printf '%s\n' '[ModuleAlertMode]' 'NAME=AlertMode' 'ID=3' 'TIMEOUT=60' 'PLUGIN_NAME=Tcl' > "$tmp/tcl-local.conf"
(
	unset ORP_SVXLINK_MODULE_DIR
	ORP_ROOT="$libroot" check "$tmp/tcl-local.conf" ModuleAlertMode.conf fail
)
echo "ok: plugin_so refuses a module under a world-writable ancestor"
printf 'tcl\n' | sudo -n tee "$live/ModuleTcl.so" >/dev/null
sudo -n chmod 644 "$live/ModuleTcl.so"
sudo -n chown root:root "$live/ModuleTcl.so"
(
	unset ORP_SVXLINK_MODULE_DIR
	unset ORP_ROOT
	check "$tmp/tcl-local.conf" ModuleAlertMode.conf pass
)
echo "ok: plugin_so finds ModuleTcl.so under /usr/local/lib/svxlink"
sudo -n ln -s ModuleTcl.so "$live/ModuleLink.so"
printf '%s\n' '[ModuleAlertMode]' 'NAME=AlertMode' 'PLUGIN_NAME=Link' > "$tmp/tcl-link.conf"
(
	unset ORP_SVXLINK_MODULE_DIR
	unset ORP_ROOT
	check "$tmp/tcl-link.conf" ModuleAlertMode.conf fail
)
linkroot=$tmp/svxlink-link
ln -s "$live" "$linkroot"
ORP_SVXLINK_MODULE_DIR="$linkroot" ORP_ROOT="$tmp/no-such-root" check "$tmp/tcl-local.conf" ModuleAlertMode.conf fail
wx=/usr/local/lib/orp-wx/svxlink
sudo -n mkdir -p -m 755 "$wx"
sudo -n chmod 777 /usr/local/lib/orp-wx
printf 'x\n' | sudo -n tee "$wx/ModuleOrpAncestor.so" >/dev/null
sudo -n chmod 644 "$wx/ModuleOrpAncestor.so"
sudo -n chown root:root "$wx" "$wx/ModuleOrpAncestor.so"
printf '%s\n' '[ModuleAlertMode]' 'NAME=AlertMode' 'PLUGIN_NAME=OrpAncestor' > "$tmp/ancestor.conf"
ORP_SVXLINK_MODULE_DIR="$wx" ORP_ROOT="$tmp/no-such-root" check "$tmp/ancestor.conf" ModuleAlertMode.conf fail
echo "ok: plugin_so refuses a symlinked module and a group-writable ancestor"
orig_usr_local=$(stat -c '%a:%u:%g' /usr/local)
orig_usr_local_lib=$(stat -c '%a:%u:%g' /usr/local/lib)
sudo -n chown root:staff /usr/local /usr/local/lib
sudo -n chmod 2775 /usr/local /usr/local/lib
sudo -n chown root:root "$live"
sudo -n chmod 755 "$live"
staff_gid=$(getent group staff | cut -d: -f3)
lib_mode=$(stat -c '%a' /usr/local/lib)
lib_gid=$(stat -c '%g' /usr/local/lib)
if [ "$lib_mode" != "2775" ] || [ "$lib_gid" != "$staff_gid" ]; then
	echo "FAIL: /usr/local/lib is mode ${lib_mode} gid ${lib_gid}, not 2775 staff" >&2
	exit 1
fi
(
	unset ORP_SVXLINK_MODULE_DIR
	unset ORP_ROOT
	unset ORP_GROUP_FILE
	unset ORP_PASSWD_FILE
	check "$tmp/tcl-local.conf" ModuleAlertMode.conf pass
)
echo "ok: plugin_so accepts 2775 root:staff when staff has no member but root"
printf '%s\n' 'root:x:0:' 'staff:x:50:alice' > "$tmp/staff-group"
printf '%s\n' 'root:x:0:0:root:/root:/bin/bash' 'alice:x:1000:1000:alice:/home/alice:/bin/bash' > "$tmp/staff-passwd"
(
	unset ORP_SVXLINK_MODULE_DIR
	unset ORP_ROOT
	export ORP_BENCH_TEST_HARNESS=1
	export ORP_GROUP_FILE="$tmp/staff-group"
	export ORP_PASSWD_FILE="$tmp/staff-passwd"
	check "$tmp/tcl-local.conf" ModuleAlertMode.conf fail
)
saved_usr_local=$orig_usr_local
saved_usr_local_lib=$orig_usr_local_lib
restore_usr_local
if [ "$(stat -c '%a:%u:%g' /usr/local)" != "$saved_usr_local" ] || [ "$(stat -c '%a:%u:%g' /usr/local/lib)" != "$saved_usr_local_lib" ]; then
	echo "FAIL: /usr/local modes were not restored" >&2
	stat -c '%a %u %g %n' /usr/local /usr/local/lib >&2
	exit 1
fi
echo "ok: plugin_so refuses 2775 root:staff when staff has a member"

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
