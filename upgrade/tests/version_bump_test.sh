#!/bin/bash
# Existing station rows stay. version_num becomes 2.2.0 once, then the file is left alone.
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# shellcheck source=lib/fixture_tmpdir.sh
. "$ROOT_DIR/upgrade/tests/lib/fixture_tmpdir.sh"
orp_refuse_root
orp_use_fixture_tmpdir
tmp=$(orp_mktemp_dir)
trap 'orp_cleanup_fixture "$tmp"' EXIT

if [ "$(sqlite3 "$ROOT_DIR/install/sql/openrepeater.db" 'SELECT version_num FROM version_info;')" != "2.2.0" ]; then
	echo "FAIL: seed version_info is not 2.2.0" >&2
	exit 1
fi

sed -n '/^migrate_station_version()/,/^}/p' "$ROOT_DIR/upgrade/install-orp-ui.sh" > "$tmp/fn.sh"
# shellcheck disable=SC1091
. "$tmp/fn.sh"

db=$tmp/station.db
cp "$ROOT_DIR/install/sql/openrepeater.db" "$db"
chmod u+w "$db"
sqlite3 "$db" "UPDATE version_info SET version_num='2.1.0'; UPDATE settings SET value='KEEPME' WHERE keyID='callSign';"
before_settings=$(sqlite3 "$db" 'SELECT COUNT(*) FROM settings;')
before_ports=$(sqlite3 "$db" 'SELECT COUNT(*) FROM ports;')
before_modules=$(sqlite3 "$db" 'SELECT COUNT(*) FROM modules;')
before_users=$(sqlite3 "$db" 'SELECT COUNT(*) FROM users;')
migrate_station_version "$db"
if [ "$(sqlite3 "$db" 'SELECT version_num FROM version_info;')" != "2.2.0" ]; then
	echo "FAIL: version was not bumped" >&2
	exit 1
fi
if [ "$(sqlite3 "$db" "SELECT value FROM settings WHERE keyID='callSign';")" != "KEEPME" ] \
	|| [ "$(sqlite3 "$db" 'SELECT COUNT(*) FROM settings;')" != "$before_settings" ] \
	|| [ "$(sqlite3 "$db" 'SELECT COUNT(*) FROM ports;')" != "$before_ports" ] \
	|| [ "$(sqlite3 "$db" 'SELECT COUNT(*) FROM modules;')" != "$before_modules" ] \
	|| [ "$(sqlite3 "$db" 'SELECT COUNT(*) FROM users;')" != "$before_users" ]
then
	echo "FAIL: version migration changed station rows" >&2
	exit 1
fi
sum1=$(sha256sum "$db" | awk '{print $1}')
migrate_station_version "$db"
sum2=$(sha256sum "$db" | awk '{print $1}')
if [ "$sum1" != "$sum2" ]; then
	echo "FAIL: a second version migration rewrote the database" >&2
	exit 1
fi

jdb=$tmp/journal.db
cp "$db" "$jdb"
chmod u+w "$jdb"
jsum=$(sha256sum "$jdb" | awk '{print $1}')
printf 'secret\n' > "$tmp/journal-canary"
ln -s "$tmp/journal-canary" "${jdb}-journal"
set +e
migrate_station_version "$jdb" >"$tmp/journal.out" 2>"$tmp/journal.err"
jrc=$?
set -e
[ "$jrc" -ne 0 ]
grep -q 'symbolic link' "$tmp/journal.err"
[ "$(cat "$tmp/journal-canary")" = "secret" ]
[ "$(sha256sum "$jdb" | awk '{print $1}')" = "$jsum" ]

mdb=$tmp/notable.db
cp "$ROOT_DIR/install/sql/openrepeater.db" "$mdb"
chmod u+w "$mdb"
sqlite3 "$mdb" "DROP TABLE version_info; UPDATE settings SET value='KEEP2' WHERE keyID='callSign';"
migrate_station_version "$mdb"
[ "$(sqlite3 "$mdb" 'SELECT version_num FROM version_info;')" = "2.2.0" ]
[ "$(sqlite3 "$mdb" "SELECT value FROM settings WHERE keyID='callSign';")" = "KEEP2" ]

php -d phar.readonly=0 "$ROOT_DIR/upgrade/tests/version_bump_test.php" "$ROOT_DIR" "$tmp/restore"
echo "ok: version_num is 2.2.0 and a 2.1.3 backup still restores"
