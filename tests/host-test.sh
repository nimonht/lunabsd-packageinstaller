#!/bin/sh
# The host loop (Linux with Qt 6, no FreeBSD): everything that can run here,
# with stand-ins for pkg, the helper and pkexec (tests/fake-*.sh). Needs the
# binary built (cargo build --release; BIN= to name it). The fake pkexec and
# helper are put at the paths the app uses (/usr/local/bin/pkexec,
# /usr/local/libexec/lunabsd-helper) inside a private mount namespace
# (unshare -rm: unprivileged user namespaces), so the real /usr/local is not
# touched; where that is not possible, the runs that need them are left out.
# What this cannot show: the real pkexec and password window, FreeBSD's Qt,
# real pkg run as an ordinary user, the real helper's output (CI's FreeBSD VM
# and tests on a real system do).
set -eu
T=$(cd "$(dirname "$0")" && pwd)
BIN=${BIN:-${CARGO_TARGET_DIR:-target}/release/lunabsd-packageinstaller}
[ -x "$BIN" ] || { echo "no $BIN: cargo build --release first" >&2; exit 1; }
export QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QT_FORCE_STDERR_LOGGING=1
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fresh() { rm -rf "$work/state"; cp -R "$T/fixtures" "$work/state"; export FAKE_PKG_DIR="$work/state"; }
step() { printf '\n== %s\n' "$*"; }
LUNABSD_PI_PKG="$T/fake-pkg.sh"
export LUNABSD_PI_PKG

# BIN ARGS... with the fake pkexec and helper at the app's fixed paths
inns() {
	unshare -rm sh -c '
		mount -t tmpfs tmpfs /usr/local
		mkdir -p /usr/local/bin /usr/local/libexec
		printf "#!/bin/sh\nexec sh \"%s/fake-pkexec.sh\" \"\$@\"\n" "$0" > /usr/local/bin/pkexec
		printf "#!/bin/sh\nexec sh \"%s/fake-helper.sh\" \"\$@\"\n" "$0" > /usr/local/libexec/lunabsd-helper
		chmod +x /usr/local/bin/pkexec /usr/local/libexec/lunabsd-helper
		exec "$@"' "$T" "$@"
}
if unshare -rm true 2> /dev/null; then have_ns=1; else have_ns=; fi

step "self-test: the stand-in pkg, no helper on this computer"
fresh
timeout 120 "$BIN" --self-test 2>&1 | tee "$work/out"
grep -q 'SELF-TEST OK' "$work/out"

step "check-apps"
"$BIN" --check-apps | tee "$work/out"
grep -q 'picks are in the catalogue' "$work/out"

step "screenshots: no helper (buttons off, the helper's line shown)"
mkdir -p "$work/shots"
timeout 120 "$BIN" --screenshots "$work/shots"
[ "$(ls "$work/shots" | wc -l)" -eq 8 ]
echo "8 pictures"

if [ -n "$have_ns" ]; then
	step "self-test with the fake helper and pkexec"
	fresh
	inns timeout 120 "$BIN" --self-test 2>&1 | tee "$work/out"
	grep -q 'SELF-TEST OK' "$work/out"

	step "screenshots with the fake helper (buttons on, remove asks the helper)"
	rm -rf "$work/shots"
	mkdir -p "$work/shots"
	inns timeout 120 "$BIN" --screenshots "$work/shots"
	[ "$(ls "$work/shots" | wc -l)" -eq 8 ]
	echo "8 pictures"

	step "a real install and remove through the fake pkexec and helper"
	fresh
	inns timeout 120 "$BIN" --self-test --try-action install:firefox 2>&1 | tee "$work/out"
	grep -q 'SELF-TEST OK' "$work/out"
	inns timeout 120 "$BIN" --self-test --try-action remove:firefox 2>&1 | tee "$work/out"
	grep -q 'SELF-TEST OK' "$work/out"
	step "remove git: it takes git-lfs and tig along"
	inns timeout 120 "$BIN" --self-test --try-action remove:git 2>&1 | tee "$work/out"
	grep -q 'SELF-TEST OK' "$work/out"
	step "refused: the password window cannot open (the action must fail, with words)"
	fresh
	rc=0
	FAKE_PKEXEC=noagent inns timeout 120 "$BIN" --self-test --try-action install:firefox > "$work/out" 2>&1 || rc=$?
	cat "$work/out"
	[ "$rc" -ne 0 ]
	grep -q 'No password window could be opened' "$work/out"
	grep -q 'SELF-TEST FAILED' "$work/out"
else
	echo "(no unprivileged user namespaces here: the runs with the fake helper are left out)"
fi
step "all good"
