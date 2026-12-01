#!/bin/sh
# A stand-in for pkg, for runs where there is no FreeBSD (LUNABSD_PI_PKG=
# this file). It answers the three commands the installer runs, from
# tests/fixtures/, and nothing else:
#   pkg rquery -a "%n<TAB>%v<TAB>%o<TAB>%sb<TAB>%w<TAB>%c"   catalogue.tsv
#   pkg query -a "%n<TAB>%v<TAB>%a"                            installed.tsv
#   pkg rquery "%e" NAME                                       descriptions.tsv
# FAKE_PKG_DIR=DIR: a copy of fixtures/ to read instead (fake-helper.sh changes it).
# FAKE_PKG_EMPTY=1: rquery fails the way pkg does before "pkg update" ran
# (the catalogue is not downloaded); what is installed is still known.
dir=${FAKE_PKG_DIR:-$(dirname "$0")/fixtures}
TAB=$(printf '\t')

fail() {
	echo "fake-pkg.sh: not a command the installer runs: $*" >&2
	exit 2
}

[ $# -ge 2 ] || fail "$@"
case "$1" in
rquery)
	if [ -n "${FAKE_PKG_EMPTY:-}" ]; then
		echo "pkg: No package database installed.  Please run 'pkg update' first." >&2
		exit 1
	fi
	case "$2" in
	-a)
		[ $# -eq 3 ] && [ "$3" = "%n${TAB}%v${TAB}%o${TAB}%sb${TAB}%w${TAB}%c" ] || fail "$@"
		cat "$dir/catalogue.tsv"
		;;
	%e)
		[ $# -eq 3 ] || fail "$@"
		name=$3
		grep -q "^$name$TAB" "$dir/catalogue.tsv" 2> /dev/null || exit 0
		if grep -q "^$name$TAB" "$dir/descriptions.tsv"; then
			awk -F "$TAB" -v n="$name" '$1 == n { gsub(/\\n/, "\n", $2); print $2 }' "$dir/descriptions.tsv"
		else
			echo "$name: there is no long description for it in the test data."
		fi
		;;
	*) fail "$@" ;;
	esac
	;;
query)
	[ $# -eq 3 ] && [ "$2" = "-a" ] && [ "$3" = "%n${TAB}%v${TAB}%a" ] || fail "$@"
	cat "$dir/installed.tsv"
	;;
*) fail "$@" ;;
esac
