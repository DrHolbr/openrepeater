#!/bin/bash
# Root must not create a root-owned file in a www-data sounds directory, and
# a swapped symlink must not receive the clip.
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# shellcheck source=lib/fixture_tmpdir.sh
. "$ROOT_DIR/upgrade/tests/lib/fixture_tmpdir.sh"
orp_refuse_root
orp_use_fixture_tmpdir
if ! sudo -n true; then
	echo "refused: sudo is required for the clip symlink test" >&2
	exit 1
fi
tmp=$(orp_mktemp_dir)
trap 'sudo chown -R "$(id -u):$(id -g)" "$tmp" 2>/dev/null || true; orp_cleanup_fixture "$tmp"' EXIT

awk '
	/^wwwdata_read_clip\(\)/ { grab=1 }
	grab { print }
	grab && /^copy_clip_in\(\)/ { infn=1 }
	infn && /^}/ { exit }
' "$ROOT_DIR/upgrade/install-orp-ui.sh" > "$tmp/fn.sh"
# shellcheck disable=SC1091
. "$tmp/fn.sh"

dest=$tmp/sounds
legacy=$tmp/legacy
secret=$tmp/secret-target
mkdir -p "$dest" "$legacy" "$(dirname "$secret")"
printf 'secret-bytes\n' > "$secret"
src=$ROOT_DIR/install/sounds/identification/Sample_Short_ID_Clip.wav
[ -f "$src" ]
orp_fixture_traverse "$dest"
orp_fixture_traverse "$legacy"
sudo chown www-data:www-data "$dest" "$legacy"
sudo chmod 755 "$dest" "$legacy"
sudo -u www-data ln -s "$secret" "$dest/Swapped.wav"
sudo -u www-data ln -s "$secret" "$legacy/Evil.wav"

set +e
sudo bash -c "source '$tmp/fn.sh'; copy_clip_in '$src' '$dest/Swapped.wav' 0" >"$tmp/swap.out" 2>"$tmp/swap.err"
rc=$?
set -e
[ "$rc" -ne 0 ]
[ "$(cat "$secret")" = "secret-bytes" ]
[ -L "$dest/Swapped.wav" ]
if find "$dest" -user root -print | grep -q .; then
	echo "FAIL: a root-owned file leaked into the sounds directory" >&2
	find "$dest" -user root -ls >&2
	exit 1
fi

set +e
sudo bash -c "source '$tmp/fn.sh'; copy_clip_in '$legacy/Evil.wav' '$dest/FromLegacy.wav' 1" >"$tmp/legacy.out" 2>"$tmp/legacy.err"
rc=$?
set -e
[ "$rc" -ne 0 ]
[ ! -e "$dest/FromLegacy.wav" ]
[ "$(cat "$secret")" = "secret-bytes" ]

sudo bash -c "source '$tmp/fn.sh'; copy_clip_in '$src' '$dest/Sample_Short_ID_Clip.wav' 0"
[ "$(stat -c %u "$dest/Sample_Short_ID_Clip.wav")" = "$(id -u www-data)" ]
cmp -s "$src" "$dest/Sample_Short_ID_Clip.wav"
if find "$dest" -user root -print | grep -q .; then
	echo "FAIL: the written clip is owned by root" >&2
	exit 1
fi

# A www-data racer swaps the destination name while copies run.
race=$dest/Race.wav
sudo rm -f "$race"
sudo -u www-data bash -c '
	secret=$1
	race=$2
	for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
		ln -sfn "$secret" "$race"
		rm -f "$race"
	done
' bash "$secret" "$race" &
racer=$!
set +e
for _ in 1 2 3 4 5 6 7 8; do
	sudo bash -c "source '$tmp/fn.sh'; copy_clip_in '$src' '$race' 0" >/dev/null 2>&1 || true
done
set -e
wait "$racer" || true
[ "$(cat "$secret")" = "secret-bytes" ]
if [ -e "$race" ] && [ ! -L "$race" ]; then
	[ "$(stat -c %u "$race")" = "$(id -u www-data)" ]
fi
if find "$dest" -user root -print | grep -q .; then
	echo "FAIL: the racer left a root-owned file" >&2
	find "$dest" -user root -ls >&2
	exit 1
fi
echo "ok: a swapped sounds symlink is not written through and no root-owned clip is left behind"
