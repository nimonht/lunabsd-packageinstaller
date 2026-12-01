#!/bin/sh
# A stand-in for `lunabsd-helper plan-remove NAME` (fake-helper.sh hands
# it that verb): the same output lines, from tests/fixtures/installed.tsv and
# rdeps.tsv (or FAKE_PKG_DIR's copy). One package a line (NAME and what would go with it), "protected
# NAME" for what the system needs, a last line "done CODE".
dir=${FAKE_PKG_DIR:-$(dirname "$0")/fixtures}
TAB=$(printf '\t')
PROTECTED="pkg lunabsd-* doas sudo dbus polkit seatd consolekit2 drm-kmod xorg xorg-minimal plasma6-plasma plasma6-plasma-desktop plasma6-kwin hyprland ly sddm"

die() {
	echo "lunabsd-helper: $*" >&2
	echo "done 2"
	exit 2
}

[ $# -eq 2 ] && [ "$1" = plan-remove ] || die "this stand-in only does plan-remove NAME"
name=$2
case "$name" in "" | -* | *[!A-Za-z0-9._+-]*) die "not a package name: $name" ;; esac
grep -q "^$name$TAB" "$dir/installed.tsv" || die "not installed: $name"
{
	echo "$name"
	awk -F "$TAB" -v n="$name" '$1 == n { print $2 }' "$dir/rdeps.tsv" | tr ' ' '\n'
} | sed '/^$/d' | LC_ALL=C sort -u | while read -r p; do
	hit=
	for pat in $PROTECTED; do
		# shellcheck disable=SC2254 # the list has patterns
		case "$p" in $pat) hit=1 ;; esac
	done
	if [ -n "$hit" ]; then echo "protected $p"; else echo "$p"; fi
done
echo "done 0"
