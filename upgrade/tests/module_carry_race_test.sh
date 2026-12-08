#!/bin/bash
# www-data must not be able to swap a carried module directory for a symlink
# between mkdir and tar. The copy runs while the parent is still root-owned.
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# shellcheck source=lib/fixture_tmpdir.sh
. "$ROOT_DIR/upgrade/tests/lib/fixture_tmpdir.sh"
orp_refuse_root
# shellcheck source=../lib/bench-target.sh
. "$ROOT_DIR/upgrade/lib/bench-target.sh"
orp_use_fixture_tmpdir
if ! sudo -n true; then
	echo "refused: sudo is required for the carry race test" >&2
	exit 1
fi

tmp=$(orp_mktemp_dir)
trap 'sudo chown -R "$(id -u):$(id -g)" "$tmp" 2>/dev/null || true; orp_cleanup_fixture "$tmp"' EXIT
awk '
	/^orp_module_tree_ok\(\)/ { grab=1 }
	grab { print }
	grab && /^}/ && seen_copy { exit }
	/^copy_tree_nofollow\(\)/ && grab { seen_copy=1 }
' "$ROOT_DIR/upgrade/install-orp-ui.sh" > "$tmp/fn.sh"
awk '
	/^chown_published_web\(\)/ { grab=1 }
	grab { print }
	grab && /^}/ { exit }
' "$ROOT_DIR/upgrade/install-orp-ui.sh" >> "$tmp/fn.sh"
# shellcheck disable=SC1091
. "$tmp/fn.sh"

src=$tmp/src/AlertMode
parent=$tmp/modules
canary=$tmp/canary
dest=$parent/AlertMode
mkdir -p "$src" "$parent" "$canary"
printf 'MARKER\n' > "$src/build_config.php"
printf 'SECRET\n' > "$canary/secret"
chmod 700 "$canary"
sudo chown root:root "$parent" "$canary"
sudo chmod 755 "$parent"
orp_fixture_traverse "$tmp"

# Root-owned parent: www-data cannot replace the directory during the pause.
pause=$tmp/pause
: > "$pause"
sudo env ORP_TEST_MODE=1 ORP_TEST_TMPDIR="${ORP_TEST_TMPDIR}" ORP_CARRY_PAUSE_FILE="$pause" bash -c "source '$ROOT_DIR/upgrade/lib/bench-target.sh'; source '$tmp/fn.sh'; copy_tree_nofollow '$src' '$dest' >'$tmp/copy.out' 2>'$tmp/copy.err'" &
copier=$!
for _ in 1 2 3 4 5 6 7 8 9 10 20 30 40 50; do
	[ -f "${pause}.ready" ] && break
	sleep 0.05
done
if [ ! -f "${pause}.ready" ]; then
	rm -f "$pause"
	wait "$copier" || true
	echo "FAIL: carry did not pause after mkdir" >&2
	exit 1
fi
sudo -u www-data bash -c '
	parent=$1
	dest=$2
	canary=$3
	for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
		rmdir "$dest" 2>/dev/null || true
		ln -sfn "$canary" "$dest" 2>/dev/null || true
	done
' bash "$parent" "$dest" "$canary"
rm -f "$pause"
set +e
wait "$copier"
rc=$?
set -e
if [ "$rc" -ne 0 ]; then
	echo "FAIL: carry failed while the parent was root-owned rc=$rc" >&2
	cat "$tmp/copy.err" >&2 || true
	exit 1
fi
if [ -L "$dest" ] || [ "$(cat "$dest/build_config.php")" != "MARKER" ]; then
	echo "FAIL: the carried module is not the real directory" >&2
	exit 1
fi
if [ "$(sudo cat "$canary/secret")" != "SECRET" ] || sudo test -e "$canary/build_config.php"; then
	echo "FAIL: www-data swapped the module directory and root wrote through it" >&2
	sudo ls -la "$canary" >&2 || true
	exit 1
fi
if sudo find "$canary" -mindepth 1 -user root -print | grep -q .; then
	echo "FAIL: root wrote into the canary" >&2
	exit 1
fi
echo "ok: www-data cannot swap a module directory while the new tree is root-owned"

# A swap that does land between mkdir and tar is not extracted through.
sudo rm -rf "$dest"
: > "$pause"
rm -f "${pause}.ready"
sudo env ORP_TEST_MODE=1 ORP_TEST_TMPDIR="${ORP_TEST_TMPDIR}" ORP_CARRY_PAUSE_FILE="$pause" bash -c "source '$ROOT_DIR/upgrade/lib/bench-target.sh'; source '$tmp/fn.sh'; copy_tree_nofollow '$src' '$dest' >'$tmp/swap.out' 2>'$tmp/swap.err'" &
copier=$!
for _ in 1 2 3 4 5 6 7 8 9 10 20 30 40 50; do
	[ -f "${pause}.ready" ] && break
	sleep 0.05
done
if [ ! -f "${pause}.ready" ]; then
	rm -f "$pause"
	wait "$copier" || true
	echo "FAIL: the swap pause did not open" >&2
	exit 1
fi
sudo rm -rf "$dest"
sudo ln -s "$canary" "$dest"
rm -f "$pause"
set +e
wait "$copier"
rc=$?
set -e
if [ "$rc" -eq 0 ]; then
	echo "FAIL: tar followed the swapped symlink" >&2
	exit 1
fi
if sudo test -e "$canary/build_config.php" || [ "$(sudo cat "$canary/secret")" != "SECRET" ]; then
	echo "FAIL: the refusal left files written through the symlink" >&2
	sudo ls -la "$canary" >&2 || true
	exit 1
fi
if [ -L "$dest" ]; then
	echo "FAIL: the swapped symlink was left in place" >&2
	exit 1
fi
echo "ok: a symlink swapped in after mkdir is not extracted through and is removed"

# During chown, a directory must be given to www-data only after the files
# under it. A swap of that directory for a symlink must not retarget a
# root-owned 0600 file.
web=$tmp/web
secret_dir=$tmp/secret-dir
iterations=15
round=0
while [ "$round" -lt "$iterations" ]; do
	round=$((round + 1))
	sudo rm -rf "$web" "$secret_dir"
	sudo mkdir -p "$web/modules/Sub" "$secret_dir"
	printf 'payload\n' | sudo tee "$web/modules/Sub/payload" >/dev/null
	printf 'SECRET\n' | sudo tee "$secret_dir/payload" >/dev/null
	sudo chown -R root:root "$web" "$secret_dir"
	sudo chmod 755 "$web" "$web/modules" "$web/modules/Sub" "$secret_dir"
	sudo chmod 600 "$secret_dir/payload"
	orp_fixture_traverse "$tmp"
	sudo -u www-data bash -c '
		sub=$1
		secret=$2
		for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
			if [ -d "$sub" ] && [ ! -L "$sub" ]; then
				rm -rf "$sub" 2>/dev/null && ln -s "$secret" "$sub" 2>/dev/null || true
			fi
		done
	' bash "$web/modules/Sub" "$secret_dir" &
	racer=$!
	sudo bash -c "source '$tmp/fn.sh'; chown_published_web '$web'"
	wait "$racer" || true
	owner=$(sudo stat -c '%u:%a' "$secret_dir/payload")
	if [ "$owner" != "0:600" ]; then
		echo "FAIL: chown followed a swapped directory on iteration $round ($owner)" >&2
		exit 1
	fi
done
echo "ok: chown -depth does not hand a root-owned 0600 file to www-data ($iterations iterations)"
