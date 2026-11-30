#!/bin/bash
# orp-test keeps the gpio scripts in /usr/local/sbin. The helper must run
# that copy, not /usr/sbin, and must refuse a script that is not root-owned.
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# shellcheck source=lib/fixture_tmpdir.sh
. "$ROOT_DIR/upgrade/tests/lib/fixture_tmpdir.sh"
orp_refuse_root
orp_use_fixture_tmpdir
tmp=$(orp_mktemp_dir)
trap 'orp_cleanup_fixture "$tmp"' EXIT
live="$tmp/live"
helper="$ROOT_DIR/install/scripts/orp_helper"
mkdir -p "$live/usr/local/sbin" "$live/usr/sbin"
cat > "$live/usr/local/sbin/svxlink_gpio_up" <<'EOF'
#!/bin/bash
echo local-up
EOF
cat > "$live/usr/local/sbin/svxlink_gpio_down" <<'EOF'
#!/bin/bash
echo local-down
EOF
cat > "$live/usr/sbin/svxlink_gpio_up" <<'EOF'
#!/bin/bash
echo distro-up
EOF
cat > "$live/usr/sbin/svxlink_gpio_down" <<'EOF'
#!/bin/bash
echo distro-down
EOF
chmod 755 "$live/usr/local/sbin/"* "$live/usr/sbin/"*
sudo -n chown root:root "$live/usr/local/sbin/"* "$live/usr/sbin/"*
out=$(sudo -n env ORP_BENCH_TEST_HARNESS=1 ORP_ROOT="$live" "$helper" svxlink gpio_up)
printf '%s\n' "$out" | grep -q 'local-up'
printf '%s\n' "$out" | grep -q '^up$'
if printf '%s\n' "$out" | grep -q 'distro-up'; then
	echo "FAIL: helper ran the /usr/sbin gpio script" >&2
	exit 1
fi
sudo -n chmod 775 "$live/usr/local/sbin/svxlink_gpio_down"
set +e
out=$(sudo -n env ORP_BENCH_TEST_HARNESS=1 ORP_ROOT="$live" "$helper" svxlink gpio_down 2>&1)
rc=$?
set -e
[ "$rc" -ne 0 ]
printf '%s\n' "$out" | grep -q 'group or world writable'
echo "ok: gpio setup uses the root-owned /usr/local/sbin scripts"
