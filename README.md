# lunabsd-packageinstaller

LunaBSD Software: the place on a LunaBSD desktop to find, install and remove
programs. It shows LunaBSD's picks, searches everything FreeBSD's package
repositories have, lists what you have installed, and installs or removes with a progress bar. Rust, with Qt 6
and QML through [cxx-qt](https://github.com/KDAB/cxx-qt), in the look of
LunaBSD's installer and LunaBSD Hello. Part of
[LunaBSD](https://github.com/nimonht/LunaBSD).

## What it does

This is what the program is built to do; the Status section below says what
has actually run. Open **LunaBSD Software** from the menu. It has three pages:

- **LunaBSD's picks**: well-known programs by topic (Internet, Office and
  notes, Graphics and photos, Sound and video, Games, Programming, ...), each
  with one sentence on what it is for and an **Install** button. Programs you
  already have say **Installed** and offer **Remove**.
- **Search**: type a name or a word and the matching programs from all of
  FreeBSD's repositories appear as you type. Click one to see its version,
  size, website and a longer description. The size is the program's own, not
  counting the other programs it needs; a "meta-port" (a package that only
  names other packages, such as GIMP's or Python's) has a few hundred bytes of
  its own and shows no size.
- **Installed**: the programs installed on this computer, each with
  **Remove**. (Programs that were only installed because another one needs
  them are left out of this list. Nothing here removes them: LunaBSD Hello's
  "Remove software nothing needs" does, or `doas pkg autoremove` in a
  terminal. Some of the rest belong to the system, such as the package tool
  and the desktop: **Remove** says so when you ask.)

Installing and removing ask for your password in the system's password window
(it is the system that asks; this program never sees the password). Before
anything is removed you are told what else would go with it, and you can say
no. Programs the system itself needs, such as the desktop and the package
tool, cannot be removed from here.

Two things it needs to work:

- **The software list**: the first time, or on a system that has not looked
  for software yet, the list is empty and the program says so. Update the
  system first (LunaBSD Hello's "Update the system", or in a terminal
  `doas pkg update`), then choose **Check again**; the program also looks
  again by itself when you come back to its window.
- **LunaBSD's helper** (`doas pkg install lunabsd-helper`): without it the
  buttons stay switched off, and the program says why. LunaBSD desktops have
  it.

It is for installed systems; the live image does not have it.

## Status: the first version

Written and checked so far:

- `data/apps.toml`: all 75 picks were looked up in the package catalogues
  that pkg.freebsd.org published on 2026-11-26 for FreeBSD:15:amd64, both
  `quarterly` and `latest` (downloaded and read on the development machine,
  not through pkg), and every one is in both. Three candidates were not in
  `latest` that day and are not listed: vscode and joplin-desktop, and
  `blender` (Blender is listed as `blender4`, version 4.5, which both have).
  Flameshot was dropped: Plasma already has Spectacle, and screen capture on a
  Wayland-only Plasma was not tried. OBS Studio stays, described as recording
  videos and streaming; whether it captures the screen on FreeBSD's Wayland
  Plasma was not tried either.
- `data/apps.toml` parses with the `toml` crate and the program's own
  structures (a scratch program, on the development machine).
- The menu entry passes `desktop-file-validate`, and the icon was drawn and
  looked at.

Not run yet (the CI workflow is written for all of it, and had not run when
this was written):

- Anything on FreeBSD: the build, the self-test, the unit tests, the pictures
  of the pages, and `--check-apps` against the real catalogue.
- A real install or removal through pkexec, the helper and a password window
  on a desktop.
- The package from [lunabsd-pkg](https://github.com/nimonht/lunabsd-pkg)
  (`apps.conf` does not list this app yet).

Results get written here with where they came from (CI's FreeBSD VM, the dev
VM, real hardware).

## How it works

- **Reading is done as the user, with no password.** The catalogue is
  `pkg rquery -a` (every package of every repository), what is installed is
  `pkg query -a`; both are kept in memory and searched there. The list is read
  again after every action and when you come back to the window (so a
  `doas pkg update` or an install in a terminal shows up without a restart;
  **Check again** does the same). `plan-remove` of the helper (what removing a
  package would take along) also runs as the user.
- **Root work goes through one door.** Every change is
  `pkexec /usr/local/libexec/lunabsd-helper install NAME...` or
  `... remove NAME...`: fixed verbs, never a shell, never `sh -c`, never
  another program as root. polkit has one action for each verb
  (`org.lunabsd.helper.install`, `org.lunabsd.helper.remove`, from
  [lunabsd-setup](https://github.com/nimonht/lunabsd-setup), `files/helper/`),
  so allowing one allows nothing else. Package names are checked again in the
  program (`[A-Za-z0-9][A-Za-z0-9._+-]*`) and by the helper.
- **Remove asks first.** `plan-remove NAME` lists what pkg would take along
  and what is protected (pkg itself, LunaBSD's own packages, the desktop). The
  confirmation shows that list; `remove` then names every package on it, and
  the helper refuses a removal that takes anything more than was named.
- **Progress.** The helper prints pkg's progress events (`event {json}`) and a
  last line `done CODE`; they become the status text and the progress bar,
  like in LunaBSD Hello. The actions run on a thread; the window stays alive.
  Closing the window while one runs is refused once (it would cut the change
  off halfway); closing again within 8 seconds quits anyway. What a real pkg
  does when its caller disappears in the middle of an install was not tried.
- **LunaBSD's picks** are `data/apps.toml`, compiled into the program. Each
  pick is the exact package name, a title and one plain sentence. A pick must
  work as soon as it is installed (no service to start, no group to join, no
  game data to fetch by hand). CI checks every name against FreeBSD's real
  catalogues (`--check-apps`, on both package branches), so a name that does
  not exist cannot be merged.
- **The look** comes from the components `LButton`, `Panel`, `PageHeader`,
  `MenuRow` and `NavItem`, copies of lunabsd-installer's (as in LunaBSD Hello),
  which read their colours and fonts from the window (`app`).

## Command line

```
lunabsd-packageinstaller                      the window
lunabsd-packageinstaller --self-test          checks, from QML, what the app relies on;
                                              prints SELF-TEST OK: N checks (exit 0)
lunabsd-packageinstaller --self-test --try-action install:NAME|remove:NAME
                                              also one real action through pkexec and the
                                              helper (CI and the dev VM only, a password
                                              or a policy that allows it is needed)
lunabsd-packageinstaller --screenshots DIR    every page, the details and the remove
                                              question as DIR/N-name.png, then quits
lunabsd-packageinstaller --check-apps         no window: every pick of data/apps.toml
                                              must be in pkg's catalogue (exit 1 if not)
```

For tests only, `LUNABSD_PI_PKG` names the program to run instead of `pkg`
(`tests/fake-pkg.sh` answers from `tests/fixtures/`). It changes only what this
user's own process reads. The helper and pkexec paths are fixed and have no
override: `tests/host-test.sh` puts a fake pkexec and a fake helper at those
paths inside a private mount namespace (`unshare -rm`), so the real
`/usr/local` is not touched.

## Build

FreeBSD 15:

```sh
pkg install rust qt6-base qt6-declarative pkgconf plex-ttf
QMAKE=/usr/local/lib/qt6/bin/qmake cargo build --release --locked
QT_QPA_PLATFORM=offscreen target/release/lunabsd-packageinstaller --self-test
target/release/lunabsd-packageinstaller --check-apps
cargo test --release --locked
```

On a Linux machine with Qt 6 (the quick loop; FreeBSD's Qt is older, so CI
decides). Qt on a systemd system sends QML's messages to the journal unless
`QT_FORCE_STDERR_LOGGING=1` is set:

```sh
cargo build --release
export QT_FORCE_STDERR_LOGGING=1 QT_QPA_PLATFORM=offscreen
export LUNABSD_PI_PKG=$PWD/tests/fake-pkg.sh
target/release/lunabsd-packageinstaller --self-test
QT_QUICK_BACKEND=software target/release/lunabsd-packageinstaller --screenshots /tmp/pages
```

then look at the pictures. `sh tests/host-test.sh` runs the whole host loop in
one go (self-test, `--check-apps`, the pictures with and without the fake
helper, and `--try-action` install and remove through the fake pkexec).

## Continuous integration

`.github/workflows/ci.yml`:

- `data`: the menu entry is valid, the icon is an SVG, `data/apps.toml` parses
  and has the right shape, the files lunabsd-pkg packages are there.
- `freebsd` (FreeBSD 15.1, quarterly and latest): `cargo build --locked`,
  `cargo test --locked`, `--check-apps` against the real catalogue,
  `--self-test` as root and as an ordinary user against the real catalogue,
  `--self-test` again on the fixtures, and `--screenshots`, saved as the
  artifact `software-pages-<branch>` to look at after UI changes.

## Files

| Path | What |
|---|---|
| `src/main.rs` | command line, starts the QML |
| `src/catalog.rs` | the backend: catalogue, search, details, the actions |
| `qml/` | the pages, dialogs and components |
| `data/apps.toml` | LunaBSD's picks |
| `data/lunabsd-packageinstaller.desktop`, `.svg` | the menu entry and the icon (packaged by lunabsd-pkg) |
| `tests/fake-pkg.sh`, `tests/fixtures/` | a stand-in `pkg` for runs without FreeBSD |
| `tests/fake-helper.sh`, `tests/fake-plan.sh`, `tests/fake-pkexec.sh` | stand-ins for the helper (install, remove, plan-remove) and for pkexec, used by the host loop |
| `tests/host-test.sh` | the host loop: runs everything that can run on Linux with the stand-ins |

BSD 2-Clause, see `LICENSE`.
