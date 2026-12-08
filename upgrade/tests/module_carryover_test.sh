#!/bin/bash
# An upgrade keeps an uploaded module and replaces a core module from the payload.
set -euo pipefail

export ORP_BENCH_TEST_HARNESS=1
ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# shellcheck source=lib/fixture_tmpdir.sh
. "$ROOT_DIR/upgrade/tests/lib/fixture_tmpdir.sh"
orp_refuse_root
# shellcheck source=lib/native_layout.sh
. "$ROOT_DIR/upgrade/tests/lib/native_layout.sh"
orp_use_fixture_tmpdir
orp_require_fixture_space
INSTALL="$ROOT_DIR/upgrade/install-orp-ui.sh"

make_systemctl() {
	local path=$1
	cat > "$path" <<'EOF'
#!/bin/bash
echo "$*" >> "${ORP_SYSTEMCTL_LOG:?}"
cmd=$1
shift || true
case "$cmd" in
	is-enabled)
		case "$1" in
			svxlink.service|remotetrx.service|svxreflector.service)
				echo masked
				exit 1
				;;
			*)
				echo disabled
				exit 1
				;;
		esac
		;;
	is-active)
		echo inactive
		exit 3
		;;
	*)
		exit 0
		;;
esac
EOF
	chmod 755 "$path"
}

seed_identity() {
	local root=$1
	orp_mkdir "$root" "$root/etc" "$root/var/lib/orp-test" "$root/usr/local/bin" "$root/usr/local/share/svxlink" \
		"$root/usr/local/sbin" "$root/opt/orp-test" "$root/etc/svxlink" "$root/etc/nginx/sites-enabled"
	printf 'orp-test\n' > "$root/etc/hostname"
	printf 'aarch64\n' > "$root/etc/orp-arch"
	cat > "$root/etc/os-release" <<'EOF'
ID=debian
VERSION_ID="13"
VERSION_CODENAME=trixie
EOF
	printf 'guard\n' > "$root/etc/orp-test-image"
	printf 'done\n' > "$root/var/lib/orp-test/complete"
	printf 'sentinel-build\n' > "$root/var/lib/orp-test/build-sentinel"
	orp_mkdir "$root/var/lib/orp-test/build"
	printf 'object\n' > "$root/var/lib/orp-test/build/keep.o"
	printf 'bin\n' > "$root/usr/local/bin/svxlink"
	printf 'share\n' > "$root/usr/local/share/svxlink/keep"
	printf 'bootstrap\n' > "$root/usr/local/sbin/orp-test-bootstrap.sh"
	printf 'archive\n' > "$root/opt/orp-test/keep"
	printf 'stock-svxlink\n' > "$root/etc/svxlink/svxlink.conf"
	printf 'default-site\n' > "$root/etc/nginx/sites-enabled/default"
	plant_native_layout "$root"
}

run_install() {
	local root=$1
	ORP_INSTALL_OFFLINE=1 ORP_ROOT="$root" ORP_SYSTEMCTL="$bin/systemctl" ORP_SYSTEMCTL_LOG="$log" \
		ORP_BOOTSTRAP_ACTIVE=0 "$INSTALL"
}

tmp=$(orp_mktemp_dir)
trap 'orp_cleanup_fixture "$tmp"' EXIT
bin="$tmp/bin"
log="$tmp/systemctl.log"
orp_mkdir "$bin"
make_systemctl "$bin/systemctl"
: > "$log"

good="$tmp/good"
seed_identity "$good"
orp_mkdir "$good/var/www/openrepeater/modules/AlertMode/svxlink/modules.d" \
	"$good/var/www/openrepeater/modules/EchoLink" \
	"$good/usr/local/share/svxlink/modules.d" \
	"$good/var/lib/openrepeater/module-install" \
	"$good/outside"
printf '<?php\n// UPLOADED_ALERT\n' > "$good/var/www/openrepeater/modules/AlertMode/build_config.php"
printf 'tone\n' > "$good/var/www/openrepeater/modules/AlertMode/beep..wav"
printf 'PROC_ALERT\n' > "$good/var/www/openrepeater/modules/AlertMode/svxlink/modules.d/ModuleAlertMode.tcl"
printf '<?php\n// ONLY_OLD\n' > "$good/var/www/openrepeater/modules/EchoLink/build_config.php"
printf 'PROC_ALERT\n' > "$good/usr/local/share/svxlink/modules.d/ModuleAlertMode.tcl"
printf 'modules.d/ModuleAlertMode.tcl\n' > "$good/var/lib/openrepeater/module-install/AlertMode.list"
printf 'SECRET\n' > "$good/outside/secret"

set +e
run_install "$good" >"$tmp/good.out" 2>"$tmp/good.err"
rc=$?
set -e
if [ "$rc" -ne 0 ]; then
	echo "FAIL: upgrade install rc=$rc" >&2
	cat "$tmp/good.err" >&2 || true
	exit 1
fi
alert="$good/var/www/openrepeater/modules/AlertMode/build_config.php"
core="$good/var/www/openrepeater/modules/EchoLink/build_config.php"
tcl="$good/usr/local/share/svxlink/modules.d/ModuleAlertMode.tcl"
list="$good/var/lib/openrepeater/module-install/AlertMode.list"
if [ ! -f "$alert" ] || [ -L "$alert" ] || ! grep -q 'UPLOADED_ALERT' "$alert" \
	|| [ "$(cat "$good/var/www/openrepeater/modules/AlertMode/beep..wav")" != "tone" ]; then
	echo "FAIL: uploaded AlertMode was not carried into the new web tree" >&2
	exit 1
fi
if [ ! -f "$core" ] || [ -L "$core" ] || grep -q 'ONLY_OLD' "$core" || ! grep -q 'SERVERS' "$core"; then
	echo "FAIL: EchoLink did not come from the payload" >&2
	exit 1
fi
if [ -L "$tcl" ] || [ "$(cat "$tcl")" != "PROC_ALERT" ]; then
	echo "FAIL: helper Tcl was not restored as a regular file" >&2
	ls -l "$tcl" >&2 || true
	exit 1
fi
if [ -L "$list" ] || [ "$(cat "$list")" != "modules.d/ModuleAlertMode.tcl" ]; then
	echo "FAIL: module-install manifest was not kept" >&2
	exit 1
fi
alert_mode=$(stat -c '%a' "$alert")
core_mode=$(stat -c '%a' "$core")
alert_owner=$(stat -c '%u:%g' "$alert")
core_owner=$(stat -c '%u:%g' "$core")
if [ "$alert_mode" != "644" ] || [ "$core_mode" != "644" ] || [ "$alert_owner" != "$core_owner" ]; then
	echo "FAIL: carried module mode or owner differs from the payload tree ($alert_mode $alert_owner vs $core_mode $core_owner)" >&2
	exit 1
fi
if [ "$(cat "$good/outside/secret")" != "SECRET" ]; then
	echo "FAIL: the outside file changed" >&2
	exit 1
fi
if find "$good/var/lib/openrepeater" -maxdepth 1 -name 'module-preserve.*' | grep -q .; then
	echo "FAIL: a module-preserve directory was left behind" >&2
	exit 1
fi
echo "ok: an uploaded module survives install and a core module comes from the payload"

linked="$tmp/linked"
seed_identity "$linked"
orp_mkdir "$linked/var/www/openrepeater/modules" "$linked/outside"
printf 'SECRET\n' > "$linked/outside/secret"
ln -s "$linked/outside" "$linked/var/www/openrepeater/modules/LinkedMod"
set +e
run_install "$linked" >"$tmp/linked.out" 2>"$tmp/linked.err"
rc=$?
set -e
if [ "$rc" -eq 0 ] || ! grep -q 'modules/LinkedMod is a symbolic link' "$tmp/linked.err"; then
	echo "FAIL: a symlinked module dir was not refused rc=$rc" >&2
	cat "$tmp/linked.err" >&2 || true
	exit 1
fi
if [ ! -L "$linked/var/www/openrepeater/modules/LinkedMod" ]; then
	echo "FAIL: the refused install removed the live symlink" >&2
	exit 1
fi
if compgen -G "$linked/var/www/openrepeater.previous.*" >/dev/null; then
	echo "FAIL: a refused module symlink still moved the web tree" >&2
	exit 1
fi
if [ "$(cat "$linked/outside/secret")" != "SECRET" ]; then
	echo "FAIL: the symlink target was changed" >&2
	exit 1
fi
echo "ok: a symlinked module directory is refused before the web tree moves"

variant="$tmp/variant"
seed_identity "$variant"
orp_mkdir "$variant/var/www/openrepeater/modules/help" "$variant/var/www/openrepeater/modules/AlertMode"
printf 'KEEP_HELP\n' > "$variant/var/www/openrepeater/modules/help/build_config.php"
printf 'KEEP_ALERT\n' > "$variant/var/www/openrepeater/modules/AlertMode/build_config.php"
set +e
run_install "$variant" >"$tmp/variant.out" 2>"$tmp/variant.err"
rc=$?
set -e
if [ "$rc" -eq 0 ] || ! grep -q 'modules/help is a case-variant of a core module' "$tmp/variant.err"; then
	echo "FAIL: modules/help was not refused rc=$rc" >&2
	cat "$tmp/variant.err" >&2 || true
	exit 1
fi
if [ "$(cat "$variant/var/www/openrepeater/modules/help/build_config.php")" != "KEEP_HELP" ] \
	|| [ "$(cat "$variant/var/www/openrepeater/modules/AlertMode/build_config.php")" != "KEEP_ALERT" ] \
	|| compgen -G "$variant/var/www/openrepeater.previous.*" >/dev/null; then
	echo "FAIL: the case-variant refusal moved or dropped the live modules" >&2
	exit 1
fi
echo "ok: a case-variant of a core module is refused before the web tree moves"

newline="$tmp/newline"
seed_identity "$newline"
orp_mkdir "$newline/var/www/openrepeater/modules"
mkdir "$newline/var/www/openrepeater/modules/bad"$'\n'"name"
printf 'KEEP_NL\n' > "$newline/var/www/openrepeater/modules/bad"$'\n'"name/keep"
set +e
run_install "$newline" >"$tmp/newline.out" 2>"$tmp/newline.err"
rc=$?
set -e
if [ "$rc" -eq 0 ] || ! grep -q 'a modules entry contains a newline' "$tmp/newline.err"; then
	echo "FAIL: a newline module name was not refused rc=$rc" >&2
	cat "$tmp/newline.err" >&2 || true
	exit 1
fi
if [ "$(cat "$newline/var/www/openrepeater/modules/bad"$'\n'"name/keep")" != "KEEP_NL" ] \
	|| compgen -G "$newline/var/www/openrepeater.previous.*" >/dev/null; then
	echo "FAIL: the newline refusal moved the live tree" >&2
	exit 1
fi
echo "ok: a module name with a newline is refused before the web tree moves"

modlink="$tmp/modlink"
seed_identity "$modlink"
orp_mkdir "$modlink/var/www/openrepeater/modules.real/AlertMode" "$modlink/outside"
printf 'KEEP_REAL\n' > "$modlink/var/www/openrepeater/modules.real/AlertMode/build_config.php"
printf 'SECRET\n' > "$modlink/outside/secret"
ln -s modules.real "$modlink/var/www/openrepeater/modules"
set +e
run_install "$modlink" >"$tmp/modlink.out" 2>"$tmp/modlink.err"
rc=$?
set -e
if [ "$rc" -eq 0 ] || ! grep -q 'the modules directory is a symbolic link' "$tmp/modlink.err"; then
	echo "FAIL: a symlinked modules directory was not refused rc=$rc" >&2
	cat "$tmp/modlink.err" >&2 || true
	exit 1
fi
if [ ! -L "$modlink/var/www/openrepeater/modules" ] \
	|| [ "$(cat "$modlink/var/www/openrepeater/modules.real/AlertMode/build_config.php")" != "KEEP_REAL" ] \
	|| compgen -G "$modlink/var/www/openrepeater.previous.*" >/dev/null \
	|| [ "$(cat "$modlink/outside/secret")" != "SECRET" ]; then
	echo "FAIL: the symlinked modules directory was followed or the tree was moved" >&2
	exit 1
fi
echo "ok: a symlinked modules directory is refused and uploads are kept"

hidden="$tmp/hidden"
seed_identity "$hidden"
orp_mkdir "$hidden/var/www/openrepeater/modules/AlertMode"
printf 'KEEP_ALERT\n' > "$hidden/var/www/openrepeater/modules/AlertMode/build_config.php"
printf 'no\n' > "$hidden/var/www/openrepeater/modules/AlertMode/.htaccess"
set +e
run_install "$hidden" >"$tmp/hidden.out" 2>"$tmp/hidden.err"
rc=$?
set -e
if [ "$rc" -eq 0 ] || ! grep -q 'modules/AlertMode contains a symbolic link or a name the upload would refuse' "$tmp/hidden.err"; then
	echo "FAIL: .htaccess inside a module was not refused rc=$rc" >&2
	cat "$tmp/hidden.err" >&2 || true
	exit 1
fi
if [ "$(cat "$hidden/var/www/openrepeater/modules/AlertMode/build_config.php")" != "KEEP_ALERT" ] \
	|| compgen -G "$hidden/var/www/openrepeater.previous.*" >/dev/null; then
	echo "FAIL: the .htaccess refusal moved the live modules" >&2
	exit 1
fi
echo "ok: a module file the upload would refuse is rejected before the web tree moves"
