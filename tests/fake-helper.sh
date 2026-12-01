#!/bin/sh
# A stand-in for `lunabsd-helper install NAME...`, `remove NAME...` and
# `plan-remove NAME` (which it hands to fake-plan.sh), for
# host runs (host-test.sh puts it, behind a fake pkexec, where the app looks
# for the real one). It does what the real one prints and no more: pkg-style
# events ("event {json}"), a last line "done CODE", the reason on stderr when
# it refuses, and it changes FAKE_PKG_DIR's installed.tsv (a copy of
# fixtures/) so that fake-pkg.sh tells the truth afterwards.
here=$(dirname "$0")
# a question, not an action: asked as the user, without pkexec
[ "${1:-}" = plan-remove ] && exec sh "$here/fake-plan.sh" "$@"
dir=${FAKE_PKG_DIR:?FAKE_PKG_DIR names a copy of tests/fixtures}
TAB=$(printf '\t')

die() {
	echo "lunabsd-helper: $*" >&2
	echo "done 2"
	exit 2
}
valid_name() {
	case "$1" in "" | -* | *[!A-Za-z0-9._+-]*) return 1 ;; esac
}
event() { printf 'event %s\n' "$1"; }

[ $# -ge 2 ] || die "needs a verb and package names"
verb=$1
shift
for n in "$@"; do valid_name "$n" || die "not a package name: $n"; done

case "$verb" in
install)
	for n in "$@"; do
		grep -q "^$n$TAB" "$dir/catalogue.tsv" || die "no package called $n in the repositories"
	done
	for n in "$@"; do
		v=$(awk -F "$TAB" -v n="$n" '$1 == n { print $2; exit }' "$dir/catalogue.tsv")
		event '{ "type": "INFO_INTEGRITYCHECK_BEGIN" }'
		event "{ \"type\": \"INFO_FETCH_BEGIN\", \"data\": { \"url\": \"https://pkg.example.org/FreeBSD:15:amd64/latest/All/Hashed/$n-$v~0123abcd.pkg\" } }"
		for c in 0 5 10 20; do
			event "{ \"type\": \"INFO_PROGRESS_TICK\", \"data\": { \"current\": $c, \"total\": 20 } }"
		done
		event "{ \"type\": \"INFO_INSTALL_BEGIN\", \"data\": { \"pkgname\": \"$n\", \"pkgversion\": \"$v\" } }"
		grep -q "^$n$TAB" "$dir/installed.tsv" || printf '%s\t%s\t0\n' "$n" "$v" >> "$dir/installed.tsv"
	done
	;;
remove)
	for n in "$@"; do
		grep -q "^$n$TAB" "$dir/installed.tsv" || die "not installed: $n"
	done
	named=" $* "
	for n in "$@"; do
		for p in $(sh "$here/fake-plan.sh" plan-remove "$n" | sed -n 's/^protected //p'); do
			die "$p cannot be removed: the system needs it"
		done
		for p in $(sh "$here/fake-plan.sh" plan-remove "$n" | grep -v '^done '); do
			case "$named" in *" $p "*) ;; *) die "removing this also removes $p: name it too (plan-remove lists all)" ;; esac
		done
	done
	for n in "$@"; do
		event "{ \"type\": \"INFO_DEINSTALL_BEGIN\", \"data\": { \"pkgname\": \"$n\", \"pkgversion\": \"1\" } }"
		grep -v "^$n$TAB" "$dir/installed.tsv" > "$dir/installed.tmp"
		mv "$dir/installed.tmp" "$dir/installed.tsv"
	done
	;;
*) die "unknown verb: $verb" ;;
esac
echo "done 0"
