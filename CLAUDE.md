# lunabsd-packageinstaller: LunaBSD's software installer

Part of LunaBSD; the project's rules and facts are in lunabsd-setup's
CLAUDE.md (../lunabsd-setup/CLAUDE.md next to this checkout): user-facing
text for non-experts, never claim something works unless it ran (say where:
CI's FreeBSD VM, the dev VM, real hardware).

- Installed systems only (never on the live image). Rust + cxx-qt + QML,
  built like lunabsd-hello (its CLAUDE.md has the cxx-qt notes).
- Reading (the catalogue, what is installed, the helper's `plan-remove`) runs
  as the user. Root work only through the helper with fixed verbs, started by
  pkexec: `pkexec /usr/local/libexec/lunabsd-helper install|remove NAME...`,
  one polkit action per verb; never a root shell, never `pkexec sh -c`, never
  another program as root. Names are checked against
  `[A-Za-z0-9][A-Za-z0-9._+-]*` before anything runs. `remove` always follows
  a `plan-remove` the user saw and names every package on it.
- `--self-test`, `--check-apps` and `--screenshots DIR` must pass in CI on
  FreeBSD 15.1, quarterly and latest (the self-test as root and as an
  ordinary user, against the real catalogue); look at the pictures (artifact
  `software-pages-*`) after UI changes.
- `data/apps.toml` is the curated list, compiled in. Every pick is an exact
  FreeBSD package name that is in BOTH package branches (`--check-apps` fails
  otherwise, so look a name up before adding it), works right after
  `pkg install` (no service, group, kernel module or game data to set up), and
  is not on the helper's PROTECTED list. Layout: `[[category]]` with `title`
  and `apps = [ { pkg, title, text }, ... ]`; src/catalog.rs reads it, so
  change both together.
- The QML components (LButton, Panel, PageHeader, MenuRow, NavItem) are copies
  of lunabsd-installer's (as in lunabsd-hello) and read their colours and
  fonts from `app`: keep the look the same as the installer's.
- `LUNABSD_PI_PKG` (the pkg program to run) is test-only, for host runs and
  screenshots (tests/fake-pkg.sh, tests/fixtures/); it never reaches the
  helper or the pkexec path, which are fixed and have no override.
  tests/host-test.sh puts a fake pkexec and helper (tests/fake-pkexec.sh,
  fake-helper.sh, fake-plan.sh) at those fixed paths inside `unshare -rm`, so
  the real /usr/local is untouched.
- Packaged by lunabsd-pkg (its apps.conf, tools/build-app.sh): it needs
  `Cargo.lock` (built with `--locked`), `data/lunabsd-packageinstaller.desktop`
  and `data/lunabsd-packageinstaller.svg`, and `--self-test` passing off
  screen. Add the app to apps.conf there once CI here is green.
- Quick local loop (Linux, Qt 6 from the distribution): cargo build, then
  `QT_FORCE_STDERR_LOGGING=1 QT_QPA_PLATFORM=offscreen
  LUNABSD_PI_PKG=$PWD/tests/fake-pkg.sh ... --self-test` (without the first,
  Qt on a systemd system sends QML's output to the journal). `sh
  tests/host-test.sh` runs everything that can run there in one go (with the
  stand-ins). FreeBSD's Qt is older: CI decides.
- Sizes: a package's `%sb` is its own flat size. A metaport has a few hundred
  bytes (python3, gimp, go, node), so under 5 kB (MIN_SHOWN_SIZE in
  src/catalog.rs) no size is shown; the figure never includes what the
  package needs.
