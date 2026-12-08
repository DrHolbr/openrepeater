#!/bin/bash
# Install the OpenRepeater UI onto the orp-test bench only.
# Refuses unless Debian 13 Trixie, aarch64, hostname orp-test, the image guard,
# and the bootstrap completion marker are all present. Does not start radio
# services, does not clear their masks, and does not modify the bootstrap tree.
# The bench marker is written before any web files and is left in place on failure.
set -euo pipefail
# Files created before an explicit mode are 0755/0644, including under umask 0002.
umask 022

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
ROOT=${ORP_ROOT:-}
ROOT=${ROOT%/}
NGINX_TEMPLATE=${NGINX_TEMPLATE:-$REPO_ROOT/upgrade/nginx/openrepeater.conf.template}
# shellcheck source=lib/bench-target.sh
. "$SCRIPT_DIR/lib/bench-target.sh"

if [ -n "${ORP_ROOT:-}" ] || [ "${ORP_INSTALL_OFFLINE:-0}" = 1 ] || [ "${ORP_INSTALL_APPLY_OWNERSHIP:-0}" = 1 ]; then
	if ! bench_test_harness_allowed; then
		echo "refused: test overrides are ignored on the bench host" >&2
		exit 1
	fi
fi

if [ "${ORP_INSTALL_OFFLINE:-0}" = 1 ] && [ -z "${ORP_ROOT:-}" ]; then
	echo "refused: offline install requires ORP_ROOT" >&2
	exit 1
fi

if [ "${ORP_INSTALL_OFFLINE:-0}" != 1 ] && [ "$(id -u)" -ne 0 ]; then
	echo "refused: run as root on the bench" >&2
	exit 1
fi

# Before any file is written. config publish and module activate use the same interpreter.
command -v python3 >/dev/null && python3 -c 'import os,stat,pwd,grp' || { echo "refused: python3 is required (installer and orp_helper)"; exit 1; }

bench_assert_identity
bench_assert_bootstrap_idle

free_kib=$(bench_free_kib)
if [ -z "$free_kib" ] || [ "$free_kib" -lt 524288 ]; then
	echo "refused: less than 512 MiB free on the target filesystem" >&2
	exit 2
fi

STAMP=$(date -u +%Y%m%dT%H%M%S%NZ)
backup_root=$(p "/var/backups/orp-ui/${STAMP}")
POLICY_BLOCK=0
FAIL_CLOSED_RAN=0
courtesy_live=
courtesy_preseed=

bench_trace() {
	if [ -n "${ORP_INSTALL_TRACE:-}" ]; then
		printf '%s\n' "$1" >> "$ORP_INSTALL_TRACE"
	fi
}

bench_nginx_test() {
	if [ -n "${ORP_NGINX_TEST:-}" ]; then
		"$ORP_NGINX_TEST"
		return
	fi
	if [ "${ORP_INSTALL_OFFLINE:-0}" = 1 ]; then
		return 0
	fi
	nginx -t
}

install_service_block() {
	local dest block
	dest=$(p /usr/sbin/policy-rc.d)
	bench_anchor_dir "$(dirname "$dest")"
	bench_anchor_dir "$backup_root"
	if [ "$(bench_lstat_kind "$dest")" = symlink ]; then
		echo "refused: policy-rc.d is a symbolic link" >&2
		exit 6
	fi
	if [ -f "$dest" ]; then
		cp -a "$dest" "${backup_root}/policy-rc.d.saved"
	fi
	block=$(mktemp)
	printf '%s\n' '#!/bin/sh' 'exit 101' > "$block"
	bench_place_file "$block" "$dest"
	rm -f "$block"
	bench_chmod 755 "$dest"
	POLICY_BLOCK=1
}

remove_service_block() {
	local dest
	dest=$(p /usr/sbin/policy-rc.d)
	if [ "$POLICY_BLOCK" != 1 ]; then
		return 0
	fi
	if [ -e "${backup_root}/policy-rc.d.saved" ]; then
		cp -a "${backup_root}/policy-rc.d.saved" "$dest"
	else
		rm -f "$dest"
	fi
	POLICY_BLOCK=0
}

fail_closed() {
	local rc=$?
	if [ "$FAIL_CLOSED_RAN" = 1 ]; then
		exit "$rc"
	fi
	FAIL_CLOSED_RAN=1
	if [ "$rc" -eq 0 ]; then
		return 0
	fi
	set +e
	remove_service_block
	orp_systemctl stop nginx >/dev/null 2>&1
	orp_systemctl disable nginx >/dev/null 2>&1
	rm -f "$(p /etc/nginx/sites-enabled/openrepeater)"
	if [ -e "${backup_root}/etc/nginx/sites-enabled/default" ] && [ ! -e "$(p /etc/nginx/sites-enabled/default)" ] \
		&& [ "$(bench_lstat_kind "$(p /etc/nginx/sites-enabled)")" = dir ]
	then
		cp -a "${backup_root}/etc/nginx/sites-enabled/default" "$(p /etc/nginx/sites-enabled/default)"
	fi
	restore_courtesy_preseed
	if [ -n "${STAMP:-}" ]; then
		snap=$(p "/var/lib/openrepeater/module-carry.${STAMP}")
		if [ -d "$snap" ] && [ ! -L "$snap" ]; then
			rm -rf -- "$snap"
		fi
	fi
	exit "$rc"
}

# Copy a directory's immediate children without following a symbolic link.
# Root does not use this for a www-data sounds directory.
copy_dir_children() {
	local src=$1 dest=$2
	find -P "$src" -mindepth 1 -maxdepth 1 -exec cp -aP {} "$dest/" \;
}

# A failed install restores the courtesy directory to the snapshot taken
# after the preserved sounds tree was put back and before stock clips were
# copied. A successful install leaves the seeded directory in place.
restore_courtesy_preseed() {
	local live snap srcfile name
	live=${courtesy_live:-}
	snap=${courtesy_preseed:-}
	if [ -z "$live" ] || [ -z "$snap" ]; then
		return 0
	fi
	if [ ! -d "$snap" ] || [ -L "$snap" ] || [ ! -d "$live" ] || [ -L "$live" ]; then
		echo "courtesy tone rollback skipped: the snapshot or live directory is not a real directory" >&2
		return 0
	fi
	find -P "$live" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
	while IFS= read -r srcfile; do
		[ -n "$srcfile" ] || continue
		name=$(basename -- "$srcfile")
		if ! copy_clip_in "$srcfile" "$live/$name" 0; then
			echo "courtesy tone rollback skipped ${name}: the clip was not written" >&2
			continue
		fi
		if [ "$(id -u)" -ne 0 ]; then
			bench_chmod 644 "$live/$name"
			bench_chown "${web_group}:${web_group}" "$live/$name"
		fi
	done < <(find -P "$snap" -maxdepth 1 -type f -name '*.wav' | sort)
	echo "courtesy tone directory restored from the pre-seed backup"
}

# Help, Parrot, and EchoLink ship in the payload. Anything else was uploaded.
orp_core_module() {
	case "$1" in
		Help|Parrot|EchoLink) return 0 ;;
	esac
	return 1
}

orp_module_name_ok() {
	case "$1" in
		''|*$'\n'*|*[!A-Za-z0-9_]*) return 1 ;;
		[A-Za-z]*) [ "${#1}" -le 32 ] ;;
		*) return 1 ;;
	esac
}

# help / PARROT / echolink are not the payload's Help, Parrot, or EchoLink.
orp_core_case_variant() {
	local lower
	orp_core_module "$1" && return 1
	lower=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')
	case "$lower" in
		help|parrot|echolink) return 0 ;;
	esac
	return 1
}

# Same rule as an upload. A bad name or a symlinked modules directory exits
# before the old tree is moved, so a retry still has the uploaded modules.
validate_live_modules() {
	local modules
	modules=$(p /var/www/openrepeater/modules)
	if [ ! -e "$modules" ] && [ ! -L "$modules" ]; then
		return 0
	fi
	if [ -L "$modules" ]; then
		echo "refused: the modules directory is a symbolic link" >&2
		exit 6
	fi
	if [ ! -d "$modules" ]; then
		echo "refused: the modules path is not a directory" >&2
		exit 6
	fi
	orp_refuse_module_entries "$modules"
}

orp_refuse_module_entries() {
	local modules=$1 name src
	while IFS= read -r -d '' name; do
		[ -n "$name" ] || continue
		case "$name" in
			*$'\n'*)
				echo "refused: a modules entry contains a newline" >&2
				exit 6
				;;
		esac
		src="$modules/$name"
		if [ -L "$src" ]; then
			echo "refused: modules/${name} is a symbolic link" >&2
			exit 6
		fi
		if [ ! -d "$src" ]; then
			continue
		fi
		if ! orp_module_name_ok "$name"; then
			echo "refused: modules/${name} is not a single module name" >&2
			exit 6
		fi
		if orp_core_case_variant "$name"; then
			echo "refused: modules/${name} is a case-variant of a core module" >&2
			exit 6
		fi
		if ! orp_core_module "$name" && ! orp_module_tree_ok "$src"; then
			echo "refused: modules/${name} contains a symbolic link or a name the upload would refuse" >&2
			exit 6
		fi
	done < <(find -P "$modules" -mindepth 1 -maxdepth 1 -printf '%f\0')
}

# The upload rule (Modules.php zipEntryAllowed): each component matches
# ^[A-Za-z0-9][A-Za-z0-9._-]{0,80}$, and only regular files and directories.
orp_module_tree_ok() {
	python3 -B - "$1" <<'PY2'
import os, re, stat, sys
ok = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,80}\Z")
top = sys.argv[1]
for base, dirs, files in os.walk(top, followlinks=False):
    for name in dirs + files:
        if not ok.match(name):
            sys.exit(1)
        mode = os.lstat(os.path.join(base, name)).st_mode
        if not (stat.S_ISREG(mode) or stat.S_ISDIR(mode)):
            sys.exit(1)
PY2
}

copy_tree_nofollow() {
	local src=$1 dest=$2 rel pause
	if [ -L "$src" ] || [ ! -d "$src" ]; then
		return 1
	fi
	orp_module_tree_ok "$src" || return 1
	mkdir "$dest"
	pause=
	if [ "${ORP_TEST_MODE:-}" = 1 ]; then
		pause=${ORP_CARRY_PAUSE_FILE:-}
		case "$pause" in
			"${ORP_TEST_TMPDIR:-}"/*) ;;
			*) pause= ;;
		esac
		case "$pause" in
			*..*) pause= ;;
		esac
	fi
	if [ -n "$pause" ]; then
		: > "${pause}.ready"
		while [ -e "$pause" ]; do
			sleep 0.05
		done
	fi
	# The name can be replaced after mkdir. Do not extract through that swap.
	if [ -L "$dest" ] || [ ! -d "$dest" ]; then
		[ -L "$dest" ] && rm -f -- "$dest"
		return 1
	fi
	tar -C "$src" -cf - . | tar -C "$dest" --no-same-permissions --no-same-owner -xf -
	if [ -L "$dest" ] || [ ! -d "$dest" ]; then
		[ -L "$dest" ] && rm -f -- "$dest"
		return 1
	fi
	# The source tree can change after the scan. A fifo, socket, or symlink
	# in the copy is removed with the copy; it is not left behind.
	if find -P "$dest" -xdev ! -type f ! -type d -print -quit | grep -q .; then
		rm -rf -- "$dest"
		return 1
	fi
	bench_publish_tree_modes "$dest"
}

# Copy non-core modules into a root-only directory before the live tree moves.
# The later publish copies that snapshot, not .previous, so a www-data change
# after the scan is not what gets installed.
snapshot_uploaded_modules() {
	local live snap name src dest
	live=$(p /var/www/openrepeater/modules)
	snap=$(p "/var/lib/openrepeater/module-carry.${STAMP}")
	if [ ! -e "$live" ] && [ ! -L "$live" ]; then
		return 0
	fi
	if [ -L "$live" ]; then
		echo "refused: the modules directory is a symbolic link" >&2
		exit 6
	fi
	if [ ! -d "$live" ]; then
		echo "refused: the modules path is not a directory" >&2
		exit 6
	fi
	orp_refuse_module_entries "$live"
	if [ -e "$snap" ] || [ -L "$snap" ]; then
		echo "refused: the module carry snapshot already exists" >&2
		exit 6
	fi
	mkdir -m 700 "$snap"
	if [ "$(id -u)" -eq 0 ]; then
		chown root:root "$snap"
	fi
	chmod 700 "$snap"
	while IFS= read -r -d '' name; do
		[ -n "$name" ] || continue
		src="$live/$name"
		if [ -L "$src" ] || [ ! -d "$src" ]; then
			continue
		fi
		if orp_core_module "$name"; then
			continue
		fi
		dest="$snap/$name"
		if ! copy_tree_nofollow "$src" "$dest"; then
			rm -rf -- "$snap"
			echo "refused: modules/${name} contains a symbolic link or a name the upload would refuse" >&2
			exit 6
		fi
	done < <(find -P "$live" -mindepth 1 -maxdepth 1 -printf '%f\0')
}

remove_module_snapshot() {
	local snap
	snap=$(p "/var/lib/openrepeater/module-carry.${STAMP}")
	if [ -d "$snap" ] && [ ! -L "$snap" ]; then
		rm -rf -- "$snap"
	fi
}

chown_published_web() {
	# -depth: a directory is handed to www-data only after everything under
	# it, so no later path in the batch crosses a www-data-owned directory.
	find -P "$1" -xdev -depth ! -type l -exec chown -h www-data:www-data {} +
}

carry_uploaded_modules() {
	local prev name src dest snap
	snap=$(p "/var/lib/openrepeater/module-carry.${STAMP}")
	if [ -d "$snap" ] && [ ! -L "$snap" ]; then
		prev=$snap
	else
		prev="${web}.previous.${STAMP}/modules"
		if [ -L "$prev" ]; then
			echo "refused: the modules directory is a symbolic link" >&2
			exit 6
		fi
		if [ ! -d "$prev" ]; then
			return 0
		fi
	fi
	orp_refuse_module_entries "$prev"
	while IFS= read -r -d '' name; do
		[ -n "$name" ] || continue
		src="$prev/$name"
		if [ -L "$src" ] || [ ! -d "$src" ]; then
			continue
		fi
		if orp_core_module "$name"; then
			continue
		fi
		dest="$web/modules/$name"
		if [ -e "$dest" ] || [ -L "$dest" ]; then
			continue
		fi
		if ! copy_tree_nofollow "$src" "$dest"; then
			if [ -d "$dest" ] && [ ! -L "$dest" ]; then
				rm -rf -- "$dest"
			fi
			echo "refused: modules/${name} contains a symbolic link or an unsafe path" >&2
			exit 6
		fi
	done < <(find -P "$prev" -mindepth 1 -maxdepth 1 -printf '%f\0')
	remove_module_snapshot
}

# Classification is read-only. A refusal exits before the nginx trap is armed
# and before the old web tree is moved.
validate_live_modules
if ! bench_classify_legacy_module_symlinks; then
	exit 1
fi

trap fail_closed EXIT

# Removal happens only after a clean scan.
bench_apply_legacy_module_symlinks

# Stop web writers before repairing paths. Stopping them is not the
# boundary; a planted symlink is still refused below.
orp_systemctl stop nginx || true
orp_systemctl stop php8.4-fpm || true
orp_systemctl stop php-fpm || true

backup_if_present() {
	local rel full dest_dir
	rel=$1
	full=$(p "/${rel}")
	if [ -e "$full" ] || [ -L "$full" ]; then
		bench_require_real_components "$(dirname "$full")"
		dest_dir="${backup_root}/$(dirname "$rel")"
		bench_anchor_dir "$dest_dir"
		if [ -L "$full" ]; then
			# Copy the link itself. Do not follow it into the target.
			cp -P "$full" "${backup_root}/${rel}"
		else
			cp -a "$full" "${backup_root}/${rel}"
		fi
	fi
}

bench_snapshot_protected

for rel in \
	var/www/openrepeater \
	etc/nginx/sites-available/openrepeater \
	etc/nginx/sites-enabled/openrepeater \
	etc/nginx/sites-enabled/default \
	etc/openrepeater \
	etc/sudoers.d/openrepeater \
	usr/sbin/orp_helper \
	var/lib/openrepeater
do
	backup_if_present "$rel"
done

# Root-owned policy before any files are published and before apt can start nginx.
# Every directory is anchored from its parent before a child is created or chmod'd.
bench_trace marker
bench_anchor_dir "$(p /etc/openrepeater)"
bench_anchor_dir "$(p /etc/sudoers.d)"
bench_anchor_dir "$(p /var/lib/openrepeater)"
bench_anchor_dir "$(p /var/lib/openrepeater/db)"
bench_anchor_dir "$(p /usr/sbin)"
# An upgrade removes the old bench files. A symlink is unlinked and not followed.
remove_bench_artifact() {
	local path
	path=$(p "$1")
	if [ -L "$path" ] || [ -f "$path" ]; then
		rm -f -- "$path"
	elif [ -d "$path" ]; then
		rm -rf -- "$path"
	fi
}
remove_bench_artifact /etc/openrepeater/bench-mode
remove_bench_artifact /etc/openrepeater/operating-mode
remove_bench_artifact /etc/openrepeater/tx-armed
remove_bench_artifact /var/lib/openrepeater/bench-preview
remove_bench_artifact /etc/svxlink/functional-test.d
bench_chmod 755 "$(p /etc/openrepeater)"
bench_chmod 755 "$(p /var/lib/openrepeater)"
bench_chmod 755 "$(p /var/lib/openrepeater/db)"
bench_chown root:root "$(p /etc/openrepeater)"
bench_chown root:root "$(p /var/lib/openrepeater)"
if getent group www-data >/dev/null 2>&1 && { [ "${ORP_INSTALL_OFFLINE:-0}" != 1 ] || [ "${ORP_INSTALL_APPLY_OWNERSHIP:-0}" = 1 ]; }; then
	web_group=www-data
else
	web_group=$(id -gn)
fi
bench_chown "root:${web_group}" "$(p /var/lib/openrepeater/db)"
if ! env ORP_ROOT="$ROOT" "$REPO_ROOT/install/scripts/orp_helper" native inputs; then
	echo "refused: native SvxLink layout is incomplete. No unit was written and no service was unmasked." >&2
	exit 7
fi

if [ "${ORP_INSTALL_OFFLINE:-0}" != 1 ] && [ "${ORP_INSTALL_SKIP_APT:-0}" != 1 ]; then
	install_service_block
	export DEBIAN_FRONTEND=noninteractive
	if ! bench_install_php84; then
		exit 5
	fi
	# PHP is handled above and may move to the security candidate.
	# These packages stay at the version already installed.
	bench_install_voice_packages
	remove_service_block
	orp_systemctl stop nginx || true
	orp_systemctl disable nginx || true
fi

if [ "${ORP_INSTALL_OFFLINE:-0}" = 1 ]; then
	PHP_SOCK=${ORP_PHP_FPM_SOCK:-/run/php/php8.4-fpm.sock}
else
	if [ ! -f /etc/nginx/snippets/fastcgi-php.conf ]; then
		echo "refused: /etc/nginx/snippets/fastcgi-php.conf is absent" >&2
		exit 5
	fi
	php_unit=php8.4-fpm
	if ! orp_systemctl list-unit-files --no-legend 'php8.4-fpm.service' | awk '{print $1}' | grep -qx 'php8.4-fpm.service'; then
		echo "refused: php8.4-fpm is not installed" >&2
		exit 5
	fi
	orp_systemctl start "$php_unit"
	if [ -S "/run/php/php8.4-fpm.sock" ]; then
		PHP_SOCK="/run/php/php8.4-fpm.sock"
	elif [ -S "/var/run/php/php8.4-fpm.sock" ]; then
		PHP_SOCK="/var/run/php/php8.4-fpm.sock"
	else
		echo "refused: php8.4-fpm socket was not created" >&2
		exit 5
	fi
fi

bench_trace stage-www
stage=$(p /var/lib/openrepeater/stage)
web=$(p /var/www/openrepeater)
sounds=$(p /var/www/openrepeater/sounds)
backup_anchor=$(p /var/www/openrepeater/backup)
hold=$(p "/var/lib/openrepeater/ui-preserve.${STAMP}")
bench_anchor_dir "$(p /var/www)"
for anchor in "$sounds" "$backup_anchor"; do
	case "$(bench_lstat_kind "$anchor")" in
		symlink)
			echo "refused: $anchor is a symbolic link" >&2
			exit 6
			;;
	esac
	bench_require_real_components "$anchor" || exit 6
done
if [ "$(bench_lstat_kind "$sounds")" = dir ] || [ "$(bench_lstat_kind "$backup_anchor")" = dir ]; then
	bench_anchor_dir "$hold"
fi
if [ "$(bench_lstat_kind "$sounds")" = dir ]; then
	mv "$sounds" "$hold/sounds"
fi
if [ "$(bench_lstat_kind "$backup_anchor")" = dir ]; then
	mv "$backup_anchor" "$hold/backup"
fi
case "$(bench_lstat_kind "$web")" in
	symlink)
		echo "refused: web root is a symbolic link" >&2
		exit 6
		;;
	dir)
		# Replace the directory inode. Do not extract or chown through
		# symlinks the web user may have planted inside the old tree.
		snapshot_uploaded_modules
		mv "$web" "${web}.previous.${STAMP}"
		;;
esac
mkdir "$web"
bench_chmod 755 "$web"
if [ "$(bench_lstat_kind "$stage")" = symlink ]; then
	echo "refused: stage path is a symbolic link" >&2
	exit 6
fi
if [ "$(bench_lstat_kind "$stage")" = dir ]; then
	mv "$stage" "${stage}.previous.${STAMP}"
fi
mkdir "$stage"
bench_chmod 755 "$stage"
# Do not copy the source mode or owner. A read-only payload would leave
# the web root mode 0555, and the sounds directory could not be created.
tar -C "$REPO_ROOT" --exclude=.git --exclude=dev -cf - . \
	| tar -C "$stage" --no-same-permissions --no-same-owner -xf -
bench_publish_tree_modes "$stage"
# upgrade/ and install/ stay out of the docroot. The helper is installed
# at /usr/sbin and must not source a file www-data can edit.
tar -C "$stage" --exclude=.git --exclude=dev --exclude=upgrade --exclude=install -cf - . \
	| tar -C "$web" --no-same-permissions --no-same-owner -xf -
bench_publish_tree_modes "$web"
# Carry while $web and $web/modules are still root-owned, so the web user
# cannot swap a carried directory for a symlink under root's tar.
carry_uploaded_modules
if [ "${ORP_INSTALL_OFFLINE:-0}" != 1 ]; then
	chown_published_web "$web"
fi
bench_chown www-data:www-data "$web"
install_web_anchor() {
	local name=$1
	local dest="$web/$name"
	local held="$hold/$name"
	case "$(bench_lstat_kind "$dest")" in
		symlink)
			echo "refused: $dest is a symbolic link" >&2
			exit 6
			;;
	esac
	if [ "$(bench_lstat_kind "$held")" = dir ]; then
		if [ "$(bench_lstat_kind "$dest")" = dir ]; then
			mv "$dest" "$hold/${name}.packaged"
		elif [ "$(bench_lstat_kind "$dest")" != missing ]; then
			echo "refused: $dest is occupied and the preserved $name tree was not restored" >&2
			exit 6
		fi
		mv "$held" "$dest"
	elif [ "$(bench_lstat_kind "$dest")" = missing ]; then
		bench_mkdir_nofollow "$dest" || exit 6
	fi
	bench_chmod 1770 "$dest"
	bench_chown "root:${web_group}" "$dest"
}
install_web_child() {
	local dest=$1
	case "$(bench_lstat_kind "$dest")" in
		symlink)
			echo "refused: $dest is a symbolic link" >&2
			exit 6
			;;
		missing)
			bench_mkdir_nofollow "$dest" || exit 6
			;;
		dir)
			;;
		*)
			echo "refused: $dest is not a directory" >&2
			exit 6
			;;
	esac
	bench_chmod 0755 "$dest"
	bench_chown "${web_group}:${web_group}" "$dest"
}

# Add each stock clip that is not already present. An existing name, including
# one the operator replaced, is left untouched, and nothing already in the
# directory is deleted. The variables used by restore_courtesy_preseed are set
# only after the snapshot exists, so an earlier failure does not restore a
# missing snapshot.
seed_stock_courtesy_tones() {
	local src dest snap srcfile name tmp
	src="$REPO_ROOT/install/sounds/courtesy_tones"
	dest="$web/sounds/courtesy_tones"
	if [ ! -d "$src" ] || [ -L "$src" ]; then
		echo "refused: stock courtesy tones are missing" >&2
		exit 6
	fi
	if [ ! -d "$dest" ] || [ -L "$dest" ]; then
		echo "refused: courtesy tone directory is not a real directory" >&2
		exit 6
	fi
	bench_anchor_dir "$hold"
	snap="$hold/courtesy_tones.preseed"
	rm -rf "$snap"
	mkdir "$snap"
	while IFS= read -r srcfile; do
		[ -n "$srcfile" ] || continue
		name=$(basename -- "$srcfile")
		if [ "$(id -u)" -eq 0 ]; then
			# www-data reads the library. Root only opens the root-owned snapshot.
			if ! (set -o pipefail; wwwdata_read_clip "$srcfile" > "$snap/$name"); then
				echo "skipped courtesy snapshot ${name}: not a regular readable WAV" >&2
				continue
			fi
		else
			cp -a -- "$srcfile" "$snap/$name"
		fi
	done < <(find -P "$dest" -maxdepth 1 -type f -name '*.wav' | sort)
	bench_anchor_dir "${backup_root}/var/www/openrepeater/sounds"
	rm -rf "${backup_root}/var/www/openrepeater/sounds/courtesy_tones.preseed"
	cp -a "$snap" "${backup_root}/var/www/openrepeater/sounds/courtesy_tones.preseed"
	courtesy_preseed=$snap
	courtesy_live=$dest
	while IFS= read -r srcfile; do
		[ -n "$srcfile" ] || continue
		name=$(basename -- "$srcfile")
		if [[ ! "$name" =~ ^[A-Za-z0-9._()-]+\.wav$ ]]; then
			echo "skipped stock courtesy clip ${name}: the name is not a plain WAV" >&2
			continue
		fi
		if [ -e "$dest/$name" ] || [ -L "$dest/$name" ]; then
			continue
		fi
		if ! copy_clip_in "$srcfile" "$dest/$name" 0; then
			echo "skipped stock courtesy clip ${name}: the clip was not written" >&2
			continue
		fi
		if [ "$(id -u)" -ne 0 ]; then
			bench_chmod 644 "$dest/$name"
			bench_chown "${web_group}:${web_group}" "$dest/$name"
		fi
	done < <(find -P "$src" -maxdepth 1 -type f -name '*.wav' | sort)
	# Uploads made against the old /var/lib library are copied in. An existing
	# name, including every stock tone, is left unchanged.
	migrate_legacy_library "$(p /var/lib/openrepeater/sounds/courtesy_tones)" "$dest"
}
# Root never opens a www-data path. As root, www-data reads the source
# (O_NOFOLLOW, regular, 1..64 MiB) and creates the destination O_EXCL|O_NOFOLLOW.
# A non-root fixture run has no privilege boundary and uses cp.
wwwdata_read_clip() {
	timeout 30 setpriv --reuid=www-data --regid=www-data --init-groups -- python3 -c '
import os, stat, sys
fd = os.open(sys.argv[1], os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC)
st = os.fstat(fd)
if not stat.S_ISREG(st.st_mode) or st.st_size <= 0 or st.st_size > 67108864:
    sys.exit(4)
left = st.st_size
while left:
    chunk = os.read(fd, min(left, 1 << 20))
    if not chunk:
        sys.exit(5)
    sys.stdout.buffer.write(chunk)
    left -= len(chunk)
' "$1"
}
wwwdata_create_clip() {
	timeout 30 setpriv --reuid=www-data --regid=www-data --init-groups -- python3 -c '
import os, sys
dest = sys.argv[1]
fd = os.open(dest, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_CLOEXEC, 0o644)
total = 0
ok = False
try:
    while True:
        chunk = sys.stdin.buffer.read(1 << 20)
        if not chunk:
            break
        total += len(chunk)
        if total > 67108864:
            sys.exit(3)
        os.write(fd, chunk)
    os.fchmod(fd, 0o644)
    ok = total > 0
finally:
    os.close(fd)
    if not ok:
        os.unlink(dest)
sys.exit(0 if ok else 5)
' "$1"
}
# Same create flags as wwwdata_create_clip, run as root. Used only when
# www-data cannot write the destination directory, so that directory is not
# a path www-data can swap.
root_create_clip() {
	python3 -c '
import os, sys
dest = sys.argv[1]
fd = os.open(dest, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_CLOEXEC, 0o644)
total = 0
ok = False
try:
    while True:
        chunk = sys.stdin.buffer.read(1 << 20)
        if not chunk:
            break
        total += len(chunk)
        if total > 67108864:
            sys.exit(3)
        os.write(fd, chunk)
    os.fchmod(fd, 0o644)
    ok = total > 0
finally:
    os.close(fd)
    if not ok:
        os.unlink(dest)
sys.exit(0 if ok else 5)
' "$1"
}
dir_writable_by_wwwdata() {
	local dir=$1
	[ -d "$dir" ] && [ ! -L "$dir" ] || return 1
	setpriv --reuid=www-data --regid=www-data --init-groups -- test -w "$dir"
}
# copy_clip_in SRC DEST WWW_SRC: WWW_SRC=1 when SRC is a www-data path.
copy_clip_in() {
	local src=$1 dest=$2 www_src=$3
	if [ "$(id -u)" -ne 0 ]; then
		cp -- "$src" "$dest"
		return
	fi
	if dir_writable_by_wwwdata "$(dirname "$dest")"; then
		if [ "$www_src" = 1 ]; then
			(set -o pipefail; wwwdata_read_clip "$src" | wwwdata_create_clip "$dest")
		else
			(set -o pipefail; cat -- "$src" | wwwdata_create_clip "$dest")
		fi
	else
		if [ "$www_src" = 1 ]; then
			(set -o pipefail; wwwdata_read_clip "$src" | root_create_clip "$dest")
		else
			(set -o pipefail; cat -- "$src" | root_create_clip "$dest")
		fi
	fi
}
seed_stock_identification() {
	local src dest srcfile name tmp
	src="$REPO_ROOT/install/sounds/identification"
	dest="$web/sounds/identification"
	if [ ! -d "$src" ] || [ -L "$src" ]; then
		echo "refused: stock identification clips are missing" >&2
		exit 6
	fi
	if [ ! -d "$dest" ] || [ -L "$dest" ]; then
		echo "refused: identification directory is not a real directory" >&2
		exit 6
	fi
	while IFS= read -r srcfile; do
		[ -n "$srcfile" ] || continue
		name=$(basename -- "$srcfile")
		if [[ ! "$name" =~ ^[A-Za-z0-9._()-]+\.wav$ ]]; then
			echo "skipped stock identification clip ${name}: the name is not a plain WAV" >&2
			continue
		fi
		if [ -e "$dest/$name" ] || [ -L "$dest/$name" ]; then
			continue
		fi
		if ! copy_clip_in "$srcfile" "$dest/$name" 0; then
			echo "skipped stock identification clip ${name}: the clip was not written" >&2
			continue
		fi
		if [ "$(id -u)" -ne 0 ]; then
			bench_chmod 644 "$dest/$name"
			bench_chown "${web_group}:${web_group}" "$dest/$name"
		fi
	done < <(find -P "$src" -maxdepth 1 -type f -name '*.wav' | sort)
}
migrate_legacy_library() {
	local legacy=$1 dest=$2 srcfile name tmp
	[ -d "$legacy" ] && [ ! -L "$legacy" ] || return 0
	[ -d "$dest" ] && [ ! -L "$dest" ] || return 0
	while IFS= read -r srcfile; do
		[ -n "$srcfile" ] || continue
		name=$(basename -- "$srcfile")
		if [[ ! "$name" =~ ^[A-Za-z0-9._()[:space:]-]+\.wav$ ]]; then
			continue
		fi
		if [ -e "$dest/$name" ] || [ -L "$dest/$name" ]; then
			continue
		fi
		if ! copy_clip_in "$srcfile" "$dest/$name" 1; then
			echo "skipped legacy clip ${name}: not a regular readable WAV" >&2
			continue
		fi
		if [ "$(id -u)" -ne 0 ]; then
			bench_chmod 644 "$dest/$name"
			bench_chown "${web_group}:${web_group}" "$dest/$name"
		fi
	done < <(find -P "$legacy" -maxdepth 1 -type f -name '*.wav' | sort)
}
install_web_anchor sounds
install_web_anchor backup
install_web_child "$web/sounds/courtesy_tones"
install_web_child "$web/sounds/identification"
install_web_child "$web/backup/restore"
seed_stock_courtesy_tones
seed_stock_identification
migrate_legacy_library "$(p /var/lib/openrepeater/sounds/identification)" "$web/sounds/identification"
tts_log=$(p /tmp/orp_tts.log)
if [ -f "$tts_log" ] && [ ! -L "$tts_log" ]; then
	rm -f -- "$tts_log"
fi

bench_anchor_dir "$(p /etc/nginx/sites-available)"
bench_anchor_dir "$(p /etc/nginx/sites-enabled)"
bench_render_nginx "$PHP_SOCK" "$(p /etc/nginx/sites-available/openrepeater)"
if [ "$(bench_lstat_kind "$(p /etc/nginx/sites-enabled/default)")" = symlink ] || [ -e "$(p /etc/nginx/sites-enabled/default)" ]; then
	rm -f "$(p /etc/nginx/sites-enabled/default)"
fi
ln -sfn ../sites-available/openrepeater "$(p /etc/nginx/sites-enabled/openrepeater)"

bench_trace nginx-test
if ! bench_nginx_test; then
	echo "refused: nginx configuration test failed; site was not started" >&2
	exit 5
fi

if [ "$(bench_lstat_kind "$(p /usr/sbin/orp_helper)")" = symlink ]; then
	echo "refused: /usr/sbin/orp_helper is a symbolic link" >&2
	exit 6
fi
bench_place_file "$REPO_ROOT/install/scripts/orp_helper" "$(p /usr/sbin/orp_helper)"
bench_chmod 755 "$(p /usr/sbin/orp_helper)"
bench_chown root:root "$(p /usr/sbin/orp_helper)"
# The source-build gpio scripts live in /usr/local/sbin. Replace a copy that
# still exports the stored number unchanged.
install_gpio_script() {
	local name=$1 dest
	dest=$(p "/usr/local/sbin/${name}")
	bench_anchor_dir "$(dirname "$dest")"
	if [ -L "$dest" ]; then
		echo "refused: ${dest} is a symbolic link" >&2
		exit 6
	fi
	bench_place_file "$REPO_ROOT/install/scripts/${name}" "$dest"
	bench_chmod 755 "$dest"
	bench_chown root:root "$dest"
}
install_gpio_script svxlink_gpio_setup
install_gpio_script svxlink_gpio_up
install_gpio_script svxlink_gpio_down

sudoers_tmp=$(mktemp)
cat > "$sudoers_tmp" <<'EOF'
# Closed command list. No password is stored here.
# www-data cannot pass an arbitrary helper argument.
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper info timezone
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper info cpu_type
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper info cpu_speed
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper info cpu_load
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper info cpu_temp
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper info uptime
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper info memory_usage
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper info disk_usage
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper info os
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper svxlink status
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper svxlink start
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper svxlink stop
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper svxlink restart
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper config publish
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper audio inputs
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper audio outputs
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper audio version
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper system uptime
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper system user
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper system reboot
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper system shutdown
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper system halt
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper svxlink enable
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper svxlink disable
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper svxlink gpio_up
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper svxlink gpio_down
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper remotetrx start
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper remotetrx stop
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper remotetrx restart
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper remotetrx status
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper remotetrx enable
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper remotetrx disable
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper svxreflector start
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper svxreflector stop
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper svxreflector restart
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper svxreflector status
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper svxreflector enable
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper svxreflector disable
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper alsa backup /var/www/openrepeater/backup/build/alsamixer.state
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper alsa backup /var/www/openrepeater/backup/restore/alsamixer.state
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper alsa restore /var/www/openrepeater/backup/build/alsamixer.state
www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper alsa restore /var/www/openrepeater/backup/restore/alsamixer.state
# One module name, 1 to 32 characters. The first character is a letter.
# The helper still rejects every other shape and does not treat it as a path.
EOF
module_pat='[A-Za-z]'
module_i=1
while [ "$module_i" -le 32 ]; do
	printf 'www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper module activate %s\n' "$module_pat" >> "$sudoers_tmp"
	printf 'www-data ALL=(root) NOPASSWD: /usr/sbin/orp_helper module deactivate %s\n' "$module_pat" >> "$sudoers_tmp"
	module_pat="${module_pat}[A-Za-z0-9_]"
	module_i=$((module_i + 1))
done
if [ "$(bench_lstat_kind "$(p /etc/sudoers.d/openrepeater)")" = symlink ]; then
	rm -f "$sudoers_tmp"
	echo "refused: sudoers fragment is a symbolic link" >&2
	exit 6
fi
bench_place_file "$sudoers_tmp" "$(p /etc/sudoers.d/openrepeater)"
rm -f "$sudoers_tmp"
bench_chmod 440 "$(p /etc/sudoers.d/openrepeater)"
bench_chown root:root "$(p /etc/sudoers.d/openrepeater)"

# Account, log, and state directories for the reviewed unit. The unit file
# goes to the /usr/local vendor directory. The /etc mask is not replaced.
if [ -n "$ROOT" ]; then
	touch "$(p /etc/passwd)" "$(p /etc/group)"
	if ! grep -q '^svxlink:' "$(p /etc/group)"; then
		printf '%s\n' 'svxlink:x:200:' >> "$(p /etc/group)"
	fi
	if ! grep -q '^svxlink:' "$(p /etc/passwd)"; then
		printf '%s\n' 'svxlink:x:200:200::/var/lib/svxlink:/usr/sbin/nologin' >> "$(p /etc/passwd)"
	fi
else
	getent group svxlink >/dev/null || groupadd --system svxlink
	getent passwd svxlink >/dev/null || useradd --system --gid svxlink --home-dir /var/lib/svxlink --shell /usr/sbin/nologin svxlink
fi
# These directories are owned by the svxlink user after the first install.
# Repeat installs must not try to reclaim that ownership as the installer.
ensure_service_dir() {
	local path=$1
	case "$(bench_lstat_kind "$path")" in
		symlink|file|other)
			echo "refused: $path is not a directory" >&2
			exit 6
			;;
		missing)
			bench_anchor_dir "$(dirname "$path")"
			mkdir -m 755 "$path"
			;;
	esac
	bench_chmod 755 "$path"
	bench_chown svxlink:svxlink "$path"
}
ensure_service_dir "$(p /var/lib/svxlink)"
ensure_service_dir "$(p /var/spool/svxlink)"
bench_anchor_dir "$(p /var/log)"
svx_log=$(p /var/log/svxlink)
case "$(bench_lstat_kind "$svx_log")" in
	symlink|dir|other)
		echo "refused: /var/log/svxlink is not a regular file" >&2
		exit 6
		;;
	missing)
		: > "$svx_log"
		;;
esac
bench_chmod 755 "$(p /var/lib/svxlink)"
bench_chmod 755 "$(p /var/spool/svxlink)"
bench_chmod 644 "$svx_log"
bench_chown svxlink:svxlink "$(p /var/lib/svxlink)"
bench_chown svxlink:svxlink "$(p /var/spool/svxlink)"
bench_chown svxlink:svxlink "$svx_log"
unit_body=$(mktemp)
env ORP_ROOT="$ROOT" "$(p /usr/sbin/orp_helper)" native unit > "$unit_body"
bench_place_file "$unit_body" "$(p /usr/local/lib/systemd/system/svxlink.service)"
rm -f "$unit_body"
bench_chmod 644 "$(p /usr/local/lib/systemd/system/svxlink.service)"
bench_chown root:root "$(p /usr/local/lib/systemd/system/svxlink.service)"
# remotetrx and svxreflector ship disabled. Do not mask them and do not unmask them.
write_disabled_unit() {
	local name=$1 generator dest body
	name=$1
	generator=$2
	dest=$(p "/usr/local/lib/systemd/system/${name}")
	bench_anchor_dir "$(dirname "$dest")"
	if [ -L "$dest" ]; then
		echo "refused: ${dest} is a symbolic link" >&2
		exit 6
	fi
	body=$(mktemp)
	env ORP_ROOT="$ROOT" "$(p /usr/sbin/orp_helper)" native "$generator" > "$body"
	# A different unit is an operator edit. Install only when the file is absent
	# or already the same bytes.
	if [ -e "$dest" ]; then
		if [ ! -f "$dest" ]; then
			echo "refused: ${dest} is not a regular file" >&2
			rm -f "$body"
			exit 6
		fi
		if ! cmp -s "$body" "$dest"; then
			echo "kept existing ${name}"
			rm -f "$body"
			return 0
		fi
	else
		bench_place_file "$body" "$dest"
	fi
	rm -f "$body"
	bench_chmod 644 "$dest"
	bench_chown root:root "$dest"
}
write_disabled_unit remotetrx.service remotetrx-unit
write_disabled_unit svxreflector.service reflector-unit
# An operator mask is a /dev/null symlink. Leave it in place.
for unit in svxlink.service remotetrx.service svxreflector.service; do
	link=$(p "/etc/systemd/system/${unit}")
	if [ -L "$link" ] && [ "$(readlink -- "$link")" = "/dev/null" ]; then
		echo "kept existing mask ${unit}"
	fi
done
if ! env ORP_ROOT="$ROOT" "$(p /usr/sbin/orp_helper)" native preflight; then
	echo "refused: native preflight failed after the vendor unit was written" >&2
	exit 7
fi
orp_systemctl daemon-reload

db_file=$(p /var/lib/openrepeater/db/openrepeater.db)
# Parent is anchored above, so a planted symlink cannot be swapped in now.
if ! bench_ensure_regular "$db_file"; then
	exit 6
fi
# An existing database is the station account and configuration. A reinstall
# copies the stock file only when this path is missing. It does not seed
# over users, settings, ports, or modules.
if [ "$(bench_lstat_kind "$db_file")" = missing ]; then
	bench_place_file "$REPO_ROOT/install/sql/openrepeater.db" "$db_file"
fi
bench_chmod 660 "$db_file"
bench_chown "root:${web_group}" "$db_file"
# version_num only. A second run that already reads 2.2.0 does not rewrite the file.
migrate_station_version() {
	local db=$1 current count extra
	[ -f "$db" ] && [ ! -L "$db" ] || return 0
	for extra in "${db}-journal" "${db}-wal" "${db}-shm"; do
		if [ -L "$extra" ]; then
			echo "refused: ${extra} is a symbolic link. The database was not changed." >&2
			return 1
		fi
	done
	count=$(sqlite3 -batch "$db" "SELECT count(*) FROM sqlite_master WHERE type='table' AND name='version_info';" 2>/dev/null || true)
	if [ "$count" != "1" ]; then
		if ! sqlite3 -batch "$db" "CREATE TABLE IF NOT EXISTS version_info (version_num TEXT);"; then
			echo "refused: version_info was not created. The database was not changed." >&2
			return 1
		fi
		sqlite3 -batch "$db" "INSERT INTO version_info (version_num) VALUES ('2.2.0');"
		return 0
	fi
	current=$(sqlite3 -batch "$db" "SELECT ifnull(version_num,'') FROM version_info LIMIT 1;" 2>/dev/null || true)
	if [ "$current" = "2.2.0" ]; then
		return 0
	fi
	sqlite3 -batch "$db" "UPDATE version_info SET version_num='2.2.0';"
	count=$(sqlite3 -batch "$db" "SELECT COUNT(*) FROM version_info;")
	if [ "$count" = "0" ]; then
		sqlite3 -batch "$db" "INSERT INTO version_info (version_num) VALUES ('2.2.0');"
	fi
}
migrate_station_version "$db_file"
# Sticky and group-writable only after the database inode is root-owned.
# www-data can create SQLite journals and cannot replace that inode.
bench_chmod 1770 "$(p /var/lib/openrepeater/db)"
# www-data writes the rebuild here. Root installs it with config publish.
staged=$(p /var/lib/openrepeater/staged)
if [ -L "$staged" ]; then
	echo "refused: ${staged} is a symbolic link" >&2
	exit 6
fi
if [ ! -d "$staged" ]; then
	bench_anchor_dir "$staged"
fi
bench_chmod 1770 "$staged"
bench_chown "root:${web_group}" "$staged"

bench_chmod 755 "$(p /etc/openrepeater)"
bench_chown root:root "$(p /etc/openrepeater)"
remove_bench_artifact /etc/openrepeater/bench-mode
remove_bench_artifact /etc/openrepeater/operating-mode
remove_bench_artifact /etc/openrepeater/tx-armed
remove_bench_artifact /var/lib/openrepeater/bench-preview
remove_bench_artifact /etc/svxlink/functional-test.d

bench_trace nginx-enable
php_unit=$(basename "$PHP_SOCK")
php_unit=${php_unit%.sock}
if [ "${ORP_INSTALL_OFFLINE:-0}" != 1 ] || [ -n "${ORP_SYSTEMCTL:-}" ]; then
	orp_systemctl enable --now "$php_unit"
	orp_systemctl enable --now nginx
fi

bench_verify_protected

echo "OpenRepeater UI files are staged for orp-test."
echo "Old bench-mode, operating-mode, tx-armed, bench-preview, and functional-test.d paths were removed when present."
echo "The svxlink unit is /usr/local/lib/systemd/system/svxlink.service."
echo "Bootstrap binary, share tree, and /etc/svxlink/svxlink.conf were not modified."
if [ -d "$backup_root" ]; then
	echo "Backup of previous mutable files: ${backup_root}"
fi
