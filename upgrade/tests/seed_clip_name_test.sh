#!/bin/bash
# A stock clip whose name is not a plain WAV is skipped. The other clips are seeded.
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# shellcheck source=lib/fixture_tmpdir.sh
. "$ROOT_DIR/upgrade/tests/lib/fixture_tmpdir.sh"
orp_refuse_root
orp_use_fixture_tmpdir
tmp=$(orp_mktemp_dir)
trap 'orp_cleanup_fixture "$tmp"' EXIT

sed -n '/^copy_clip_in()/,/^}/p' "$ROOT_DIR/upgrade/install-orp-ui.sh" > "$tmp/fn.sh"
sed -n '/^seed_stock_identification()/,/^}/p' "$ROOT_DIR/upgrade/install-orp-ui.sh" >> "$tmp/fn.sh"
# shellcheck disable=SC1091
. "$tmp/fn.sh"
bench_chmod() { :; }
bench_chown() { :; }
web_group=$(id -gn)
REPO_ROOT=$tmp/repo
web=$tmp/web
mkdir -p "$REPO_ROOT/install/sounds/identification" "$web/sounds/identification"
printf 'good\n' > "$REPO_ROOT/install/sounds/identification/Ok_Clip.wav"
printf 'bad\n' > "$REPO_ROOT/install/sounds/identification/bad name.wav"
set +e
seed_stock_identification >"$tmp/out" 2>"$tmp/err"
rc=$?
set -e
[ "$rc" -eq 0 ]
[ "$(cat "$web/sounds/identification/Ok_Clip.wav")" = "good" ]
[ ! -e "$web/sounds/identification/bad name.wav" ]
grep -q 'skipped stock identification clip bad name.wav' "$tmp/err"
echo "ok: a planted stock clip name is skipped and the other clips are seeded"
