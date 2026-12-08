#!/bin/bash
# Speech packages are selected from apt sources in the fixture. Host apt is not used.
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# shellcheck source=lib/fixture_tmpdir.sh
. "$ROOT_DIR/upgrade/tests/lib/fixture_tmpdir.sh"
orp_refuse_root
# shellcheck source=../lib/bench-target.sh
. "$ROOT_DIR/upgrade/lib/bench-target.sh"
orp_use_fixture_tmpdir

tmp=$(orp_mktemp_dir)
trap 'orp_cleanup_fixture "$tmp"' EXIT
log="$tmp/apt.log"
: > "$log"

cat > "$tmp/apt-get" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >> "${TTS_APT_LOG:?}"
if [ "${TTS_APT_FAIL_PICO:-0}" = 1 ]; then
	for arg in "$@"; do
		if [ "$arg" = libttspico-utils ]; then
			exit 100
		fi
	done
fi
exit 0
EOF
chmod 755 "$tmp/apt-get"

write_sources() {
	local components=$1
	rm -rf "$tmp/root"
	orp_mkdir "$tmp/root/etc/apt/sources.list.d"
	cat > "$tmp/root/etc/apt/sources.list.d/debian.sources" <<EOF
Types: deb
URIs: http://deb.debian.org/debian
Suites: trixie
Components: ${components}
Enabled: yes

# Types: deb
# Components: non-free
EOF
}

run_packages() {
	: > "$log"
	ROOT="$tmp/root" ORP_BENCH_TEST_HARNESS=1 ORP_APT_GET="$tmp/apt-get" TTS_APT_LOG="$log" \
		bench_install_voice_packages
}

write_sources "main contrib non-free non-free-firmware"
run_packages >"$tmp/with.out" 2>"$tmp/with.err"
for pkg in nginx gpiod sudo sqlite3 flite sox espeak-ng libttspico-utils; do
	if ! grep -q -- "$pkg" "$log"; then
		echo "FAIL: non-free install did not request $pkg" >&2
		cat "$log" >&2
		exit 1
	fi
done
if grep -q 'warning: libttspico-utils' "$tmp/with.err"; then
	echo "FAIL: non-free component still skipped pico2wave" >&2
	exit 1
fi
echo "ok: flite sox espeak-ng and libttspico-utils are installed when non-free is enabled"

TTS_APT_FAIL_PICO=1 run_packages >"$tmp/failpico.out" 2>"$tmp/failpico.err"
if ! grep -q 'warning: libttspico-utils was not installed (apt refused the package)' "$tmp/failpico.err"; then
	echo "FAIL: apt status 100 aborted or did not warn" >&2
	cat "$tmp/failpico.err" >&2
	exit 1
fi
echo "ok: a libttspico-utils apt failure warns and does not abort the install"
unset TTS_APT_FAIL_PICO

write_sources "main non-free-firmware"
run_packages >"$tmp/without.out" 2>"$tmp/without.err"
for pkg in nginx gpiod sudo sqlite3 flite sox espeak-ng; do
	if ! grep -q -- "$pkg" "$log"; then
		echo "FAIL: main install did not request $pkg" >&2
		exit 1
	fi
done
if grep -q 'libttspico-utils' "$log"; then
	echo "FAIL: libttspico-utils was requested without non-free" >&2
	cat "$log" >&2
	exit 1
fi
if ! grep -q 'warning: libttspico-utils was not installed because Debian non-free is not enabled' "$tmp/without.err"; then
	echo "FAIL: missing non-free did not warn" >&2
	cat "$tmp/without.err" >&2
	exit 1
fi
echo "ok: libttspico-utils is skipped with a warning when non-free is not enabled"

# A one-line source and a disabled deb822 stanza.
rm -rf "$tmp/root"
orp_mkdir "$tmp/root/etc/apt"
cat > "$tmp/root/etc/apt/sources.list" <<'EOF'
# deb http://deb.debian.org/debian trixie main non-free
deb http://deb.debian.org/debian trixie main
deb [signed-by=/usr/share/keyrings/debian-archive-keyring.gpg] http://deb.debian.org/debian trixie main non-free
EOF
cat > "$tmp/root/etc/apt/sources.list.d-not" <<'EOF'
EOF
orp_mkdir "$tmp/root/etc/apt/sources.list.d"
cat > "$tmp/root/etc/apt/sources.list.d/off.sources" <<'EOF'
Types: deb
URIs: http://deb.debian.org/debian
Suites: trixie
Components: non-free
Enabled: no
EOF
ln -s "$tmp/root/etc/apt/sources.list" "$tmp/root/etc/apt/sources.list.d/linked.list"
run_packages >"$tmp/line.out" 2>"$tmp/line.err"
if ! grep -q 'libttspico-utils' "$log"; then
	echo "FAIL: a one-line non-free component was ignored" >&2
	exit 1
fi
echo "ok: one-line non-free counts and a disabled stanza does not"
