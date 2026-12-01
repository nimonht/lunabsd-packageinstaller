//! The package installer's backend: the software list (what FreeBSD's
//! repositories have, what is installed) kept in memory, searched and
//! described for QML, and the actions, which run as root only through
//! `pkexec /usr/local/libexec/lunabsd-helper install|remove NAME...` (one
//! polkit action per verb). The helper prints pkg's progress events ("event
//! {json}") and a last line "done CODE"; they become the `status` and
//! `progress` properties and the `actionFinished` signal.
//!
//! Everything the app reads it reads as the user: `pkg rquery -a` (the
//! repositories' catalogue), `pkg query -a` (what is installed) and the
//! helper's `plan-remove` (what removing a package would take along).

#[cxx_qt::bridge]
pub mod qobject {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
    }

    extern "RustQt" {
        #[qobject]
        #[qml_element]
        #[qproperty(QString, distro_name, cxx_name = "distroName")]
        #[qproperty(bool, loading)]
        #[qproperty(i32, total)]
        #[qproperty(i32, revision)]
        #[qproperty(bool, busy)]
        #[qproperty(QString, status)]
        #[qproperty(f64, progress)]
        #[qproperty(QString, shots)]
        #[qproperty(QString, try_action, cxx_name = "tryAction")]
        #[qproperty(QString, featured)]
        #[qproperty(QString, results)]
        #[qproperty(QString, installed)]
        #[qproperty(QString, query)]
        type Catalog = super::CatalogRust;
    }

    #[auto_cxx_name]
    extern "RustQt" {
        /// Reads the catalogue and what is installed again, on a thread.
        #[qinvokable]
        fn reload(self: Pin<&mut Catalog>);

        /// Sets `query` and `results` (at most 200, best match first).
        #[qinvokable]
        fn search(self: Pin<&mut Catalog>, text: &QString);

        /// One package as JSON (see `Store::details_json`).
        #[qinvokable]
        fn details(self: &Catalog, name: &QString) -> QString;

        #[qinvokable]
        fn is_installed(self: &Catalog, name: &QString) -> bool;

        /// The helper and pkexec are installed.
        #[qinvokable]
        fn helper_available(self: &Catalog) -> bool;

        /// What removing NAME would take along, as JSON {names, protected, error}.
        #[qinvokable]
        fn plan_remove(self: &Catalog, name: &QString) -> QString;

        /// Actions (through pkexec and the helper); actionFinished says how it went.
        #[qinvokable]
        fn install(self: Pin<&mut Catalog>, name: &QString);

        /// NAMES: a JSON array of package names (all of planRemove's names).
        #[qinvokable]
        fn remove(self: Pin<&mut Catalog>, names: &QString);

        #[qsignal]
        fn action_finished(self: Pin<&mut Catalog>, code: i32, message: QString);
    }

    impl cxx_qt::Threading for Catalog {}
}

use core::pin::Pin;
use cxx_qt::{CxxQtType, Threading};
use cxx_qt_lib::QString;
use serde::Deserialize;
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::io::{BufRead, BufReader, Read};
use std::process::{Command, Stdio};
use std::sync::{Arc, Mutex, MutexGuard, OnceLock};

const TREE: &str = "/usr/local/share/freebsd-setup";
const HELPER: &str = "/usr/local/libexec/lunabsd-helper";
const PKEXEC: &str = "/usr/local/bin/pkexec";

/// The two pkg commands the catalogue comes from (fields separated by a tab).
const RQUERY_ALL: [&str; 3] = ["rquery", "-a", "%n\t%v\t%o\t%sb\t%w\t%c"];
const QUERY_ALL: [&str; 3] = ["query", "-a", "%n\t%v\t%a"];

/// The curated list: LunaBSD's picks.
const APPS_TOML: &str = include_str!("../data/apps.toml");

const MAX_RESULTS: usize = 200;
const MAX_NAMES: usize = 500;

// ---------------------------------------------------------------- picks

#[derive(Deserialize, Default)]
struct AppsFile {
    #[serde(default)]
    category: Vec<Category>,
}

#[derive(Deserialize)]
struct Category {
    title: String,
    #[serde(default)]
    apps: Vec<App>,
}

#[derive(Deserialize)]
struct App {
    pkg: String,
    title: String,
    #[serde(default)]
    text: String,
}

fn parse_picks(text: &str) -> Result<Vec<Category>, String> {
    toml::from_str::<AppsFile>(text).map(|f| f.category).map_err(|e| e.to_string())
}

fn picks() -> &'static [Category] {
    static PICKS: OnceLock<Vec<Category>> = OnceLock::new();
    PICKS.get_or_init(|| {
        parse_picks(APPS_TOML).unwrap_or_else(|e| {
            eprintln!("lunabsd-packageinstaller: data/apps.toml: {e}");
            Vec::new()
        })
    })
}

// ------------------------------------------------------------ the data

/// A package of a repository.
#[derive(Debug, Clone, PartialEq)]
struct Pkg {
    name: String,
    version: String,
    origin: String,
    size: u64,
    www: String,
    comment: String,
}

/// An installed package.
#[derive(Debug, Clone, PartialEq)]
struct Inst {
    name: String,
    version: String,
    automatic: bool,
}

/// A package name as the helper and pkg have them: no option, no pattern.
fn valid_name(name: &str) -> bool {
    let mut chars = name.chars();
    matches!(chars.next(), Some(c) if c.is_ascii_alphanumeric())
        && name.len() <= 100
        && name.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '+' | '-'))
}

/// `pkg rquery -a "%n\t%v\t%o\t%sb\t%w\t%c"`: one package a line; when
/// several repositories have a package, the first one wins.
fn parse_catalogue(text: &str) -> Vec<Pkg> {
    let mut seen = HashSet::new();
    let mut out = Vec::new();
    for line in text.lines() {
        let mut f = line.splitn(6, '\t');
        let (Some(name), Some(version), Some(origin), Some(size), Some(www), Some(comment)) =
            (f.next(), f.next(), f.next(), f.next(), f.next(), f.next())
        else {
            continue;
        };
        if name.is_empty() || !seen.insert(name.to_string()) {
            continue;
        }
        out.push(Pkg {
            name: name.to_string(),
            version: version.to_string(),
            origin: origin.to_string(),
            size: size.trim().parse().unwrap_or(0),
            www: if www == "UNKNOWN" { String::new() } else { www.to_string() },
            comment: comment.trim().to_string(),
        });
    }
    out
}

/// `pkg query -a "%n\t%v\t%a"`: %a is 1 for a package installed as a dependency.
fn parse_installed(text: &str) -> Vec<Inst> {
    let mut seen = HashSet::new();
    let mut out = Vec::new();
    for line in text.lines() {
        let mut f = line.split('\t');
        let (Some(name), Some(version), Some(auto)) = (f.next(), f.next(), f.next()) else {
            continue;
        };
        if name.is_empty() || !seen.insert(name.to_string()) {
            continue;
        }
        out.push(Inst { name: name.to_string(), version: version.to_string(), automatic: auto.trim() == "1" });
    }
    out
}

/// 1000-based, for people: "850 kB", "12.3 MB", "1.2 GB".
fn size_text(bytes: u64) -> String {
    if bytes < 1000 {
        return format!("{bytes} B");
    }
    let kb = bytes as f64 / 1e3;
    if kb.round() < 1000.0 {
        return format!("{} kB", kb.round() as u64);
    }
    let mb = bytes as f64 / 1e6;
    if (mb * 10.0).round() / 10.0 < 1000.0 {
        return format!("{mb:.1} MB");
    }
    format!("{:.1} GB", bytes as f64 / 1e9)
}

/// Below this a package's own size says nothing about the program: a metaport (python3,
/// gimp, go, node ...) installs only a few files that name the real packages, and
/// FreeBSD's list gives it 300 to 600 bytes. "525 B" for GIMP would only mislead.
const MIN_SHOWN_SIZE: u64 = 5_000;

/// The size as shown: nothing when there is none worth showing (a metaport, or a
/// package that installs no files). The figure is the package's own: what it needs
/// comes on top.
fn size_label(bytes: u64) -> String {
    if bytes < MIN_SHOWN_SIZE {
        String::new()
    } else {
        size_text(bytes)
    }
}

/// What the software list holds, in memory.
#[derive(Default)]
struct Store {
    pkgs: Vec<Pkg>,
    index: HashMap<String, usize>,
    inst: Vec<Inst>,
    inst_index: HashMap<String, usize>,
    /// reload() was asked while one ran: run it again when that one is done
    again: bool,
}

impl Store {
    fn new(pkgs: Vec<Pkg>, inst: Vec<Inst>) -> Self {
        let index = pkgs.iter().enumerate().map(|(i, p)| (p.name.clone(), i)).collect();
        let inst_index = inst.iter().enumerate().map(|(i, p)| (p.name.clone(), i)).collect();
        Store { pkgs, index, inst, inst_index, again: false }
    }

    fn from_text(catalogue: &str, installed: &str) -> Self {
        Store::new(parse_catalogue(catalogue), parse_installed(installed))
    }

    fn get(&self, name: &str) -> Option<&Pkg> {
        self.index.get(name).map(|&i| &self.pkgs[i])
    }

    fn installed_pkg(&self, name: &str) -> Option<&Inst> {
        self.inst_index.get(name).map(|&i| &self.inst[i])
    }

    fn is_installed(&self, name: &str) -> bool {
        self.inst_index.contains_key(name)
    }

    /// The matches for TEXT, best first: the exact name, a name that starts
    /// with it, one that contains it, a comment that contains it; (case
    /// does not matter); shorter names first within a kind, then A to Z.
    fn search(&self, text: &str) -> Vec<&Pkg> {
        let q = text.trim().to_lowercase();
        if q.is_empty() {
            return Vec::new();
        }
        let mut hits: Vec<(u8, &Pkg)> = Vec::new();
        for p in &self.pkgs {
            let name = p.name.to_lowercase();
            let kind = if name == q {
                0
            } else if name.starts_with(&q) {
                1
            } else if name.contains(&q) {
                2
            } else if p.comment.to_lowercase().contains(&q) {
                3
            } else {
                continue;
            };
            hits.push((kind, p));
        }
        hits.sort_by(|a, b| {
            (a.0, a.1.name.len(), &a.1.name).cmp(&(b.0, b.1.name.len(), &b.1.name))
        });
        hits.truncate(MAX_RESULTS);
        hits.into_iter().map(|(_, p)| p).collect()
    }

    /// [{name, version, comment, sizeText, installed}]
    fn results_json(&self, text: &str) -> String {
        let rows: Vec<Value> = self
            .search(text)
            .into_iter()
            .map(|p| {
                json!({
                    "name": p.name,
                    "version": p.version,
                    "comment": p.comment,
                    "sizeText": size_label(p.size),
                    "installed": self.is_installed(&p.name),
                })
            })
            .collect();
        Value::Array(rows).to_string()
    }

    /// [{name, version, comment, automatic}]: what the user chose (the
    /// packages installed as somebody's dependency are left out), A to Z.
    fn installed_json(&self) -> String {
        let mut rows: Vec<&Inst> = self.inst.iter().filter(|i| !i.automatic).collect();
        rows.sort_by(|a, b| a.name.cmp(&b.name));
        let rows: Vec<Value> = rows
            .into_iter()
            .map(|i| {
                json!({
                    "name": i.name,
                    "version": i.version,
                    "comment": self.get(&i.name).map(|p| p.comment.as_str()).unwrap_or(""),
                    "automatic": false,
                })
            })
            .collect();
        Value::Array(rows).to_string()
    }

    /// [{title, apps: [{pkg, title, text, available, installed, version, size, sizeText}]}]
    fn featured_json(&self, cats: &[Category]) -> String {
        let rows: Vec<Value> = cats
            .iter()
            .map(|c| {
                let apps: Vec<Value> = c
                    .apps
                    .iter()
                    .map(|a| {
                        let p = self.get(&a.pkg);
                        let inst = self.installed_pkg(&a.pkg);
                        let size = p.map(|p| p.size).unwrap_or(0);
                        json!({
                            "pkg": a.pkg,
                            "title": a.title,
                            "text": a.text,
                            "available": p.is_some(),
                            "installed": inst.is_some(),
                            "version": inst.map(|i| i.version.as_str())
                                .or(p.map(|p| p.version.as_str())).unwrap_or(""),
                            "size": size,
                            "sizeText": size_label(size),
                        })
                    })
                    .collect();
                json!({ "title": c.title, "apps": apps })
            })
            .collect();
        Value::Array(rows).to_string()
    }

    /// {name, version, origin, category, size, sizeText, www, comment,
    /// description, installed, installedVersion, automatic, available}
    fn details_json(&self, name: &str, description: &str) -> String {
        let p = self.get(name);
        let inst = self.installed_pkg(name);
        let origin = p.map(|p| p.origin.as_str()).unwrap_or("");
        let size = p.map(|p| p.size).unwrap_or(0);
        json!({
            "name": name,
            "version": p.map(|p| p.version.as_str()).or(inst.map(|i| i.version.as_str())).unwrap_or(""),
            "origin": origin,
            "category": origin.split('/').next().filter(|_| origin.contains('/')).unwrap_or(""),
            "size": size,
            "sizeText": size_label(size),
            "www": p.map(|p| p.www.as_str()).unwrap_or(""),
            "comment": p.map(|p| p.comment.as_str()).unwrap_or(""),
            "description": description,
            "installed": inst.is_some(),
            "installedVersion": inst.map(|i| i.version.as_str()).unwrap_or(""),
            "automatic": inst.map(|i| i.automatic).unwrap_or(false),
            "available": p.is_some(),
        })
        .to_string()
    }
}

fn lock(data: &Mutex<Store>) -> MutexGuard<'_, Store> {
    data.lock().unwrap_or_else(|e| e.into_inner())
}

/// pkg's description (`%e`) for the window: the "WWW:" line it ends with
/// is shown on its own, and a repetition (several repositories) once.
fn clean_description(text: &str) -> String {
    let lines: Vec<&str> = text.lines().filter(|l| !l.trim_start().starts_with("WWW:")).collect();
    let mut s = lines.join("\n").trim().to_string();
    if s.len() % 2 == 1 {
        let half = s.len() / 2;
        if s.as_bytes()[half] == b'\n' && s[..half] == s[half + 1..] {
            s.truncate(half);
        }
    }
    if s.len() > 4000 {
        let mut cut = 4000;
        while !s.is_char_boundary(cut) {
            cut -= 1;
        }
        s.truncate(cut);
        s.push_str("...");
    }
    s
}

// --------------------------------------------------------------- pkg

/// The pkg program: LUNABSD_PI_PKG when set (tests run a stand-in; this
/// changes only what the user's own process reads, never the helper or
/// pkexec), else pkg from PATH, else where FreeBSD puts it.
fn pkg_programs() -> Vec<String> {
    match std::env::var("LUNABSD_PI_PKG") {
        Ok(p) if !p.is_empty() => vec![p],
        _ => vec!["pkg".into(), "/usr/local/sbin/pkg".into(), "/usr/sbin/pkg".into()],
    }
}

/// pkg's output when it exits 0; None when it cannot be run or fails.
fn run_pkg(args: &[&str]) -> Option<String> {
    for prog in pkg_programs() {
        match Command::new(&prog).args(args).stdin(Stdio::null()).stderr(Stdio::null()).output() {
            Ok(o) if o.status.success() => return Some(String::from_utf8_lossy(&o.stdout).into_owned()),
            Ok(_) => return None,
            Err(_) => continue,
        }
    }
    None
}

fn read_store() -> Store {
    let catalogue = run_pkg(&RQUERY_ALL).unwrap_or_default();
    let installed = run_pkg(&QUERY_ALL).unwrap_or_default();
    Store::from_text(&catalogue, &installed)
}

/// `lunabsd-packageinstaller --check-apps`: every pick must be in the
/// catalogue (CI runs it on FreeBSD for each package branch). The exit code.
pub fn check_apps() -> i32 {
    let store = Store::new(parse_catalogue(&run_pkg(&RQUERY_ALL).unwrap_or_default()), Vec::new());
    let cats = picks();
    let all: Vec<(&Category, &App)> = cats.iter().flat_map(|c| c.apps.iter().map(move |a| (c, a))).collect();
    if all.is_empty() {
        println!("data/apps.toml has no picks (or it could not be read)");
        return 1;
    }
    if store.pkgs.is_empty() {
        println!("the catalogue is empty: pkg rquery -a gave nothing (is the repository set up, and pkg update done?)");
        return 1;
    }
    let mut missing = 0;
    for (c, a) in &all {
        if store.get(&a.pkg).is_none() {
            println!("not in the catalogue: {} ({}, in \"{}\")", a.pkg, a.title, c.title);
            missing += 1;
        }
    }
    if missing > 0 {
        println!("{missing} of {} picks are not in the catalogue ({} packages)", all.len(), store.pkgs.len());
        return 1;
    }
    println!("all {} picks are in the catalogue", all.len());
    println!("(the catalogue has {} packages)", store.pkgs.len());
    0
}

// -------------------------------------------------------- the helper

/// planRemove's answer: what removing a package would take along.
#[derive(Debug, Default, PartialEq)]
struct Plan {
    names: Vec<String>,
    protected: Vec<String>,
    error: String,
}

impl Plan {
    fn json(&self) -> String {
        json!({ "names": self.names, "protected": self.protected, "error": self.error }).to_string()
    }
}

fn last_line(text: &str) -> String {
    text.lines().rev().find(|l| !l.trim().is_empty()).unwrap_or("").trim().to_string()
}

/// The helper's `plan-remove` output (plain names, "protected NAME", a last
/// line "done CODE"), its exit code and what it said on stderr.
fn parse_plan(stdout: &str, exit: i32, stderr: &str) -> Plan {
    let mut plan = Plan::default();
    let mut done: Option<i32> = None;
    for line in stdout.lines().map(str::trim).filter(|l| !l.is_empty()) {
        if let Some(code) = line.strip_prefix("done ") {
            done = code.trim().parse().ok();
        } else if let Some(name) = line.strip_prefix("protected ") {
            if valid_name(name.trim()) {
                plan.protected.push(name.trim().to_string());
            }
        } else if valid_name(line) {
            plan.names.push(line.to_string());
        }
    }
    plan.names.sort();
    plan.names.dedup();
    plan.protected.sort();
    plan.protected.dedup();
    let code = if exit != 0 { exit } else { done.unwrap_or(0) };
    if code != 0 {
        let tail = last_line(stderr);
        plan.error = if tail.is_empty() {
            format!("It did not work (error {code}).")
        } else {
            tidy(&tail)
        };
    } else if plan.names.is_empty() && plan.protected.is_empty() {
        plan.error = "The list of what would be removed came back empty.".into();
    }
    plan
}

/// The helper's own prefix is noise in a window.
fn tidy(line: &str) -> String {
    line.strip_prefix("lunabsd-helper: ").unwrap_or(line).to_string()
}

fn run_plan(name: &str) -> Plan {
    if !valid_name(name) {
        return Plan { error: format!("Not a package name: {name}"), ..Plan::default() };
    }
    match Command::new(HELPER).args(["plan-remove", name]).stdin(Stdio::null()).output() {
        Ok(o) => parse_plan(
            &String::from_utf8_lossy(&o.stdout),
            o.status.code().unwrap_or(1),
            &String::from_utf8_lossy(&o.stderr),
        ),
        Err(_) => Plan {
            error: format!(
                "This needs {}'s helper, which is not installed. In a terminal: doas pkg install lunabsd-helper",
                distro_name()
            ),
            ..Plan::default()
        },
    }
}

/// The names of `remove`'s JSON array, each checked.
fn names_from_json(text: &str) -> Result<Vec<String>, String> {
    let names: Vec<String> = serde_json::from_str(text).map_err(|e| format!("not a list of names: {e}"))?;
    if names.is_empty() {
        return Err("no package names".into());
    }
    if names.len() > MAX_NAMES {
        return Err("too many packages at once".into());
    }
    match names.iter().find(|n| !valid_name(n)) {
        Some(bad) => Err(format!("not a package name: {bad}")),
        None => Ok(names),
    }
}

/// What the window says when install() is asked for something that is no package name.
fn install_refusal(name: &str) -> String {
    let shown: String = name.chars().take(40).collect();
    format!("Nothing was installed: “{shown}” is not a package name.")
}

/// The same for remove(), from names_from_json's error.
fn remove_refusal(err: &str) -> String {
    if err.starts_with("too many") {
        format!("Nothing was removed: that would take more than {MAX_NAMES} programs along.")
    } else {
        "Nothing was removed: the list of programs to remove is not valid.".to_string()
    }
}

/// What one of pkg's events says, for people: (status, progress 0..1 or None)
fn describe(event: &Value) -> (Option<String>, Option<f64>) {
    let kind = event.get("type").and_then(|t| t.as_str()).unwrap_or("");
    let data = event.get("data");
    let field = |k: &str| data.and_then(|d| d.get(k)).and_then(|v| v.as_str()).map(String::from);
    let num = |k: &str| data.and_then(|d| d.get(k)).and_then(|v| v.as_f64());
    match kind {
        "INFO_FETCH_BEGIN" => {
            let name = field("url")
                .map(|u| u.rsplit('/').next().unwrap_or("").split('~').next().unwrap_or("").to_string())
                .unwrap_or_default();
            (Some(format!("Downloading {}", name.trim_end_matches(".pkg"))), Some(0.0))
        }
        "INFO_INSTALL_BEGIN" => (field("pkgname").map(|n| format!("Installing {n}")), None),
        "INFO_UPGRADE_BEGIN" => (field("pkgname").map(|n| format!("Updating {n}")), None),
        "INFO_DEINSTALL_BEGIN" => (field("pkgname").map(|n| format!("Removing {n}")), None),
        "INFO_INTEGRITYCHECK_BEGIN" => (Some("Checking the packages".into()), None),
        "INFO_PROGRESS_TICK" => match (num("current"), num("total")) {
            (Some(c), Some(t)) if t > 0.0 => (None, Some((c / t).clamp(0.0, 1.0))),
            _ => (None, None),
        },
        _ => (None, None),
    }
}

/// The status line: what runs (the title), and the step pkg is at.
fn status_line(title: &str, step: &str) -> String {
    if step == title {
        title.to_string()
    } else {
        format!("{title}: {step}")
    }
}

/// pkexec's own exit codes, and the helper's, as a sentence
fn explain(code: i32, stderr_tail: &str) -> String {
    let tail = tidy(stderr_tail);
    match code {
        0 => "Done.".into(),
        // pkexec: "Error executing command as another user: No authentication agent found."
        127 if stderr_tail.contains("No authentication agent") => "No password window could be opened: \
            this session runs no polkit agent (KDE Plasma and LunaBSD's Hyprland start one). \
            In a terminal, doas does the same."
            .into(),
        126 => "Cancelled: the password was not given.".into(),
        127 => "Not allowed: this needs an administrator's password (an account in the wheel group).".into(),
        _ if tail.is_empty() => format!("It did not work (error {code})."),
        _ => format!("It did not work (error {code}): {tail}"),
    }
}

/// KEY="value" lines of distro.conf (plain sh, read as text: never run).
fn distro_conf(text: &str) -> HashMap<String, String> {
    let mut m = HashMap::new();
    for line in text.lines() {
        let line = line.trim();
        if line.starts_with('#') {
            continue;
        }
        if let Some((k, v)) = line.split_once('=') {
            if let Some(rest) = v.trim().strip_prefix('"') {
                if let Some(end) = rest.find('"') {
                    m.insert(k.trim().to_string(), rest[..end].to_string());
                }
            }
        }
    }
    m
}

fn distro_name() -> String {
    std::fs::read_to_string(format!("{TREE}/distro.conf"))
        .ok()
        .and_then(|t| distro_conf(&t).get("DISTRO_NAME").cloned())
        .filter(|n| !n.is_empty())
        .unwrap_or_else(|| "LunaBSD".to_string())
}

fn arg_after(flag: &str) -> Option<String> {
    let args: Vec<String> = std::env::args().collect();
    args.iter().position(|a| a == flag).and_then(|i| args.get(i + 1).cloned())
}

// ------------------------------------------------------- the QObject

pub struct CatalogRust {
    distro_name: QString,
    loading: bool,
    total: i32,
    revision: i32,
    busy: bool,
    status: QString,
    progress: f64,
    shots: QString,
    try_action: QString,
    featured: QString,
    results: QString,
    installed: QString,
    query: QString,
    data: Arc<Mutex<Store>>,
}

impl Default for CatalogRust {
    fn default() -> Self {
        Self {
            distro_name: QString::from(distro_name().as_str()),
            loading: false,
            total: 0,
            revision: 0,
            busy: false,
            status: QString::from(""),
            progress: -1.0,
            shots: QString::from(arg_after("--screenshots").unwrap_or_default().as_str()),
            // --self-test --try-action install:NAME|remove:NAME (CI: one real
            // action through pkexec and the helper)
            try_action: QString::from(arg_after("--try-action").unwrap_or_default().as_str()),
            featured: QString::from("[]"),
            results: QString::from("[]"),
            installed: QString::from("[]"),
            query: QString::from(""),
            data: Arc::new(Mutex::new(Store::default())),
        }
    }
}

impl qobject::Catalog {
    pub fn reload(mut self: Pin<&mut Self>) {
        if *self.loading() {
            lock(&self.rust().data).again = true;
            return;
        }
        self.as_mut().set_loading(true);
        let qt = self.qt_thread();
        let data = self.rust().data.clone();
        std::thread::spawn(move || {
            let fresh = read_store();
            let _ = qt.queue(move |mut c| {
                let (total, featured, installed, again) = {
                    let mut s = lock(&data);
                    let again = s.again;
                    *s = fresh;
                    (s.pkgs.len(), s.featured_json(picks()), s.installed_json(), again)
                };
                c.as_mut().set_total(i32::try_from(total).unwrap_or(i32::MAX));
                c.as_mut().set_featured(QString::from(featured.as_str()));
                c.as_mut().set_installed(QString::from(installed.as_str()));
                let revision = *c.revision() + 1;
                c.as_mut().set_revision(revision);
                // the last search again: it may have found an installed package
                let q = c.query().clone();
                c.as_mut().search(&q);
                c.as_mut().set_loading(false);
                if again {
                    c.as_mut().reload();
                }
            });
        });
    }

    pub fn search(mut self: Pin<&mut Self>, text: &QString) {
        let results = lock(&self.rust().data).results_json(&text.to_string());
        self.as_mut().set_query(text.clone());
        self.as_mut().set_results(QString::from(results.as_str()));
    }

    pub fn details(&self, name: &QString) -> QString {
        let name = name.to_string();
        let (known, json) = {
            let s = lock(&self.rust().data);
            (s.get(&name).is_some(), s.details_json(&name, ""))
        };
        if !known || !valid_name(&name) {
            return QString::from(json.as_str());
        }
        // the description is long: asked for on demand (pkg rquery "%e" NAME)
        let description = run_pkg(&["rquery", "%e", &name]).map(|t| clean_description(&t)).unwrap_or_default();
        let json = lock(&self.rust().data).details_json(&name, &description);
        QString::from(json.as_str())
    }

    pub fn is_installed(&self, name: &QString) -> bool {
        lock(&self.rust().data).is_installed(&name.to_string())
    }

    pub fn helper_available(&self) -> bool {
        std::path::Path::new(HELPER).exists() && std::path::Path::new(PKEXEC).exists()
    }

    pub fn plan_remove(&self, name: &QString) -> QString {
        QString::from(run_plan(&name.to_string()).json().as_str())
    }

    pub fn install(mut self: Pin<&mut Self>, name: &QString) {
        // (while an action runs the buttons are off: asking again is ignored without a word)
        if *self.busy() {
            return;
        }
        let name = name.to_string();
        if !valid_name(&name) {
            self.as_mut().action_finished(1, QString::from(install_refusal(&name).as_str()));
            return;
        }
        self.run(vec!["install".into(), name.clone()], format!("Installing {name}"), format!("Installed {name}."));
    }

    pub fn remove(mut self: Pin<&mut Self>, names: &QString) {
        if *self.busy() {
            return;
        }
        let names = match names_from_json(&names.to_string()) {
            Ok(names) => names,
            Err(why) => {
                self.as_mut().action_finished(1, QString::from(remove_refusal(&why).as_str()));
                return;
            }
        };
        let what = match names.len() {
            1 => names[0].clone(),
            n => format!("{} and {} more", names[0], n - 1),
        };
        let mut args = vec!["remove".to_string()];
        args.extend(names);
        self.run(args, format!("Removing {what}"), format!("Removed {what}."));
    }

    /// The helper with ARGS, through pkexec, on a thread of its own.
    fn run(mut self: Pin<&mut Self>, args: Vec<String>, title: String, ok: String) {
        if *self.busy() {
            return;
        }
        self.as_mut().set_busy(true);
        self.as_mut().set_progress(-1.0);
        self.as_mut().set_status(QString::from(format!("{title}: waiting for the password").as_str()));
        let qt = self.qt_thread();
        let events_qt = self.qt_thread();
        std::thread::spawn(move || {
            let child = Command::new(PKEXEC)
                .arg(HELPER)
                .args(&args)
                .stdin(Stdio::null())
                .stdout(Stdio::piped())
                .stderr(Stdio::piped())
                .spawn();
            let mut child = match child {
                Ok(c) => c,
                Err(e) => {
                    let msg = format!("pkexec could not be started (is polkit installed?): {e}");
                    let _ = qt.queue(move |mut c| {
                        c.as_mut().set_busy(false);
                        c.as_mut().set_status(QString::from(""));
                        c.as_mut().action_finished(1, QString::from(msg.as_str()));
                    });
                    return;
                }
            };
            let events_title = title.clone();
            let (done, tail) = read_helper(child.stdout.take(), child.stderr.take(), move |ev| {
                let (text, frac) = describe(ev);
                if text.is_some() || frac.is_some() {
                    let title = events_title.clone();
                    let _ = events_qt.queue(move |mut c| {
                        if let Some(t) = text {
                            c.as_mut().set_status(QString::from(status_line(&title, &t).as_str()));
                        }
                        if let Some(f) = frac {
                            c.as_mut().set_progress(f);
                        }
                    });
                }
            });
            let status = child.wait().ok().and_then(|s| s.code()).unwrap_or(1);
            // pkexec's code when it refused; else what the helper said
            let code = if status == 126 || status == 127 { status } else { done.unwrap_or(status) };
            let msg = if code == 0 { ok } else { explain(code, &tail) };
            let _ = qt.queue(move |mut c| {
                c.as_mut().set_busy(false);
                c.as_mut().set_progress(-1.0);
                c.as_mut().set_status(QString::from(""));
                // read again first: whoever hears actionFinished finds loading set
                c.as_mut().reload();
                c.as_mut().action_finished(code, QString::from(msg.as_str()));
            });
        });
    }
}

/// Reads what the helper prints: "event {json}" lines (passed to ON_EVENT)
/// up to its last line, "done CODE"; returns that code and the last line of
/// its error output. Reading stops at "done", and the error output is waited
/// for only briefly: a process the helper's work started (a package's
/// install script can start one) may keep both pipes open for long.
fn read_helper<O, E, F>(out: Option<O>, err: Option<E>, mut on_event: F) -> (Option<i32>, String)
where
    O: Read,
    E: Read + Send + 'static,
    F: FnMut(&Value),
{
    use std::sync::{mpsc, Arc, Mutex};
    let last = Arc::new(Mutex::new(String::new()));
    let (tx, rx) = mpsc::channel::<()>();
    if let Some(e) = err {
        let last = Arc::clone(&last);
        std::thread::spawn(move || {
            for line in BufReader::new(e).lines().map_while(Result::ok) {
                if !line.trim().is_empty() {
                    if let Ok(mut l) = last.lock() {
                        *l = line.trim().to_string();
                    }
                }
            }
            let _ = tx.send(());
        });
    } else {
        let _ = tx.send(());
    }
    let mut done: Option<i32> = None;
    if let Some(out) = out {
        for line in BufReader::new(out).lines().map_while(Result::ok) {
            if let Some(code) = line.strip_prefix("done ") {
                done = code.trim().parse().ok();
                break;
            } else if let Some(json) = line.strip_prefix("event ") {
                if let Ok(ev) = serde_json::from_str::<Value>(json) {
                    on_event(&ev);
                }
            }
        }
    }
    let _ = rx.recv_timeout(std::time::Duration::from_secs(2));
    let tail = last.lock().map(|l| l.clone()).unwrap_or_default();
    (done, tail)
}

#[cfg(test)]
mod tests {
    use super::*;

    // the same files the stand-in pkg of the host tests prints
    const CATALOGUE: &str = include_str!("../tests/fixtures/catalogue.tsv");
    const INSTALLED: &str = include_str!("../tests/fixtures/installed.tsv");

    fn store() -> Store {
        Store::from_text(CATALOGUE, INSTALLED)
    }

    fn names(s: &Store, q: &str) -> Vec<String> {
        s.search(q).into_iter().map(|p| p.name.clone()).collect()
    }

    #[test]
    fn helper_output_with_a_process_left_running() {
        let mut child = Command::new("sh")
            .args([
                "-c",
                r#"echo 'event {"type":"INFO_PROGRESS_TICK","data":{"current":1,"total":2}}'; echo oops >&2; echo 'done 3'; sleep 20 &"#,
            ])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        let t0 = std::time::Instant::now();
        let mut events = 0;
        let (done, tail) = read_helper(child.stdout.take(), child.stderr.take(), |_| events += 1);
        let _ = child.wait();
        assert!(t0.elapsed().as_secs() < 8, "waited for the left-over process: {:?}", t0.elapsed());
        assert_eq!(done, Some(3));
        assert_eq!(events, 1);
        assert_eq!(tail, "oops");
    }

    #[test]
    fn catalogue_lines() {
        let text = "firefox\t140.0_1,2\twww/firefox\t243000000\thttps://www.mozilla.org/\tWeb browser\n\
                    \n\
                    broken line\n\
                    tabby\t1.0\tx11/tabby\tnot-a-number\tUNKNOWN\tA comment\twith a tab\n\
                    \t1\tx/y\t1\tz\tno name\n";
        let p = parse_catalogue(text);
        assert_eq!(p.len(), 2);
        assert_eq!(p[0].name, "firefox");
        assert_eq!(p[0].version, "140.0_1,2");
        assert_eq!(p[0].origin, "www/firefox");
        assert_eq!(p[0].size, 243_000_000);
        assert_eq!(p[0].www, "https://www.mozilla.org/");
        assert_eq!(p[0].comment, "Web browser");
        // an unreadable size counts as 0; "UNKNOWN" is no website; a tab in the comment stays
        assert_eq!(p[1].size, 0);
        assert_eq!(p[1].www, "");
        assert_eq!(p[1].comment, "A comment\twith a tab");
    }

    #[test]
    fn catalogue_first_of_a_name_wins() {
        let p = parse_catalogue("git\t2.50\tdevel/git\t1\t\tfirst\ngit\t2.49\tdevel/git\t2\t\tsecond\nvim\t9\teditors/vim\t3\t\tv\n");
        assert_eq!(p.len(), 2);
        assert_eq!(p[0].version, "2.50");
        assert_eq!(p[0].comment, "first");
        let i = parse_installed("a\t1\t0\na\t2\t1\nb\t1\t1\n");
        assert_eq!(i.len(), 2);
        assert_eq!(i[0].version, "1");
        assert!(!i[0].automatic);
        assert!(i[1].automatic);
    }

    #[test]
    fn installed_lines() {
        let i = parse_installed("pkg\t2.4.2\t0\nlibfoo\t1.0\t1\nshort\t1\n\nvim\t9.1\t0\n");
        assert_eq!(i.len(), 3);
        assert_eq!(i[1], Inst { name: "libfoo".into(), version: "1.0".into(), automatic: true });
    }

    #[test]
    fn fixtures_parse() {
        let s = store();
        assert!(s.pkgs.len() >= 40, "{} packages", s.pkgs.len());
        assert!(s.inst.len() >= 8);
        assert!(s.inst.iter().any(|i| i.automatic));
        assert!(s.inst.iter().any(|i| !i.automatic));
        assert!(s.pkgs.iter().all(|p| valid_name(&p.name) && !p.version.is_empty() && p.origin.contains('/')));
        for name in ["firefox", "vlc", "libreoffice", "gimp", "thunderbird", "keepassxc", "git", "vscode"] {
            assert!(s.get(name).is_some(), "{name} is not in the fixture catalogue");
        }
    }

    #[test]
    fn no_size_is_no_text() {
        // what a real catalogue gives metaports: a few hundred bytes (FreeBSD:15, 2026-11)
        for bytes in [0, 87, 243, 335, 507, 525, 527, 999, 4_999] {
            assert_eq!(size_label(bytes), "", "{bytes} bytes");
        }
        assert_eq!(size_label(5_000), "5 kB");
        assert_eq!(size_label(2_000_000), "2.0 MB");
        let s = store();
        let rows: Vec<Value> = serde_json::from_str(&s.results_json("python3")).unwrap();
        let py = rows.iter().find(|r| r["name"] == "python3").unwrap();
        assert_eq!(py["sizeText"], "");
        let rows: Vec<Value> = serde_json::from_str(&s.results_json("gimp")).unwrap();
        let gimp = rows.iter().find(|r| r["name"] == "gimp").unwrap();
        assert_eq!(gimp["sizeText"], "");
        let cats = parse_picks("[[category]]\ntitle = \"A\"\napps = [ { pkg = \"python3\", title = \"Python\", text = \"t\" }, { pkg = \"gimp\", title = \"GIMP\", text = \"t\" }, { pkg = \"vlc\", title = \"VLC\", text = \"t\" } ]\n").unwrap();
        let v: Vec<Value> = serde_json::from_str(&s.featured_json(&cats)).unwrap();
        assert_eq!(v[0]["apps"][0]["available"], true);
        assert_eq!(v[0]["apps"][0]["size"], 335);
        assert_eq!(v[0]["apps"][0]["sizeText"], "");
        assert_eq!(v[0]["apps"][1]["size"], 525);
        assert_eq!(v[0]["apps"][1]["sizeText"], "");
        assert_ne!(v[0]["apps"][2]["sizeText"], "");
    }

    #[test]
    fn sizes() {
        assert_eq!(size_text(0), "0 B");
        assert_eq!(size_text(999), "999 B");
        assert_eq!(size_text(1_000), "1 kB");
        assert_eq!(size_text(850_000), "850 kB");
        assert_eq!(size_text(12_300_000), "12.3 MB");
        assert_eq!(size_text(1_200_000_000), "1.2 GB");
        // rounding up must not show "1000 kB"
        assert_eq!(size_text(999_999), "1.0 MB");
        assert_eq!(size_text(999_999_999), "1.0 GB");
    }

    #[test]
    fn search_ranks_exact_then_prefix_then_name_then_comment() {
        let s = Store::new(
            vec![
                Pkg { name: "git-lfs".into(), version: "1".into(), origin: "devel/git-lfs".into(), size: 1, www: "".into(), comment: "Large files".into() },
                Pkg { name: "tig".into(), version: "1".into(), origin: "devel/tig".into(), size: 1, www: "".into(), comment: "A text interface for Git".into() },
                Pkg { name: "py-gitpython".into(), version: "1".into(), origin: "devel/py-gitpython".into(), size: 1, www: "".into(), comment: "Python library".into() },
                Pkg { name: "git".into(), version: "1".into(), origin: "devel/git".into(), size: 1, www: "".into(), comment: "Distributed VCS".into() },
                Pkg { name: "git-gui".into(), version: "1".into(), origin: "devel/git-gui".into(), size: 1, www: "".into(), comment: "GUI".into() },
                Pkg { name: "gitui".into(), version: "1".into(), origin: "devel/gitui".into(), size: 1, www: "".into(), comment: "Terminal UI".into() },
            ],
            Vec::new(),
        );
        // exact, then prefix (shorter first), then name contains, then comment contains
        assert_eq!(names(&s, "git"), ["git", "gitui", "git-gui", "git-lfs", "py-gitpython", "tig"]);
        // case does not matter, nor spaces around
        assert_eq!(names(&s, "  GIT "), names(&s, "git"));
        assert_eq!(names(&s, "text interface"), ["tig"]);
        assert!(names(&s, "").is_empty());
        assert!(names(&s, "   ").is_empty());
        assert!(names(&s, "zzz").is_empty());
    }

    #[test]
    fn search_in_the_fixture() {
        let s = store();
        assert_eq!(names(&s, "firefox")[0], "firefox");
        let hits = names(&s, "vlc");
        assert_eq!(hits[0], "vlc");
        // a comment can match: "browser"
        let hits = names(&s, "browser");
        assert!(hits.contains(&"firefox".to_string()));
        assert!(!hits.is_empty());
    }

    #[test]
    fn search_stops_at_200() {
        let pkgs: Vec<Pkg> = (0..500)
            .map(|i| Pkg {
                name: format!("lib{i:03}"),
                version: "1".into(),
                origin: "devel/x".into(),
                size: 1,
                www: "".into(),
                comment: "".into(),
            })
            .collect();
        let s = Store::new(pkgs, Vec::new());
        let hits = s.search("lib");
        assert_eq!(hits.len(), 200);
        assert_eq!(hits[0].name, "lib000");
        assert_eq!(hits[199].name, "lib199");
        let rows: Vec<Value> = serde_json::from_str(&s.results_json("lib")).unwrap();
        assert_eq!(rows.len(), 200);
    }

    #[test]
    fn results_json_has_what_the_rows_show() {
        let s = store();
        let rows: Vec<Value> = serde_json::from_str(&s.results_json("git")).unwrap();
        assert!(!rows.is_empty());
        for r in &rows {
            for k in ["name", "version", "comment", "sizeText", "installed"] {
                assert!(r.get(k).is_some(), "{k} missing in {r}");
            }
        }
        assert_eq!(rows[0]["name"], "git");
        assert_eq!(rows[0]["installed"], true);
    }

    #[test]
    fn installed_leaves_out_the_automatic_ones() {
        let s = store();
        let rows: Vec<Value> = serde_json::from_str(&s.installed_json()).unwrap();
        assert!(!rows.is_empty());
        let names: Vec<&str> = rows.iter().map(|r| r["name"].as_str().unwrap()).collect();
        let mut sorted = names.clone();
        sorted.sort();
        assert_eq!(names, sorted);
        for i in s.inst.iter().filter(|i| i.automatic) {
            assert!(!names.contains(&i.name.as_str()), "{} is automatic", i.name);
            assert!(s.is_installed(&i.name));
        }
        for r in &rows {
            assert_eq!(r["automatic"], false);
        }
        // the comment comes from the catalogue
        let git = rows.iter().find(|r| r["name"] == "git").unwrap();
        assert!(!git["comment"].as_str().unwrap().is_empty());
    }

    #[test]
    fn details_of_a_package() {
        let s = store();
        let v: Value = serde_json::from_str(&s.details_json("firefox", "A browser.")).unwrap();
        assert_eq!(v["name"], "firefox");
        assert_eq!(v["available"], true);
        assert_eq!(v["origin"], "www/firefox");
        assert_eq!(v["category"], "www");
        assert!(v["size"].as_u64().unwrap() > 0);
        assert!(v["sizeText"].as_str().unwrap().ends_with("MB"));
        assert_eq!(v["description"], "A browser.");
        assert_eq!(v["installed"], false);
        assert_eq!(v["installedVersion"], "");
        let g: Value = serde_json::from_str(&s.details_json("git", "")).unwrap();
        assert_eq!(g["installed"], true);
        assert_ne!(g["installedVersion"], "");
        // a metaport (a few hundred bytes of its own): no size to show, the bytes stay
        let m: Value = serde_json::from_str(&s.details_json("python3", "")).unwrap();
        assert_eq!(m["available"], true);
        assert_eq!(m["size"], 335);
        assert_eq!(m["sizeText"], "");
        // an unknown name: nothing is made up
        let u: Value = serde_json::from_str(&s.details_json("no-such-package", "")).unwrap();
        assert_eq!(u["available"], false);
        assert_eq!(u["installed"], false);
        assert_eq!(u["origin"], "");
        assert_eq!(u["category"], "");
        assert_eq!(u["size"], 0);
        assert_eq!(u["sizeText"], "");
    }

    #[test]
    fn the_embedded_picks_parse() {
        let cats = parse_picks(APPS_TOML).expect("data/apps.toml must parse");
        assert!(!cats.is_empty(), "no categories");
        let mut seen = HashSet::new();
        for c in &cats {
            assert!(!c.title.is_empty());
            assert!(!c.apps.is_empty(), "{} has no apps", c.title);
            for a in &c.apps {
                assert!(valid_name(&a.pkg), "pick {:?} is not a package name", a.pkg);
                assert!(!a.title.is_empty() && !a.text.is_empty(), "{} needs a title and a text", a.pkg);
                assert!(seen.insert(a.pkg.clone()), "{} is picked twice", a.pkg);
            }
        }
    }

    #[test]
    fn the_picks_format() {
        let cats = parse_picks(
            "[[category]]\ntitle = \"Internet\"\napps = [\n  { pkg = \"firefox\", title = \"Firefox\", text = \"The web browser.\" },\n]\n",
        )
        .unwrap();
        assert_eq!(cats.len(), 1);
        assert_eq!(cats[0].apps[0].pkg, "firefox");
        assert!(parse_picks("[[category]]\ntitle = 3\n").is_err());
        assert!(parse_picks("").unwrap().is_empty());
    }

    #[test]
    fn featured_follows_the_catalogue_and_what_is_installed() {
        let s = store();
        let cats = parse_picks(
            "[[category]]\ntitle = \"A\"\napps = [\n { pkg = \"firefox\", title = \"Firefox\", text = \"t\" },\n \
             { pkg = \"git\", title = \"Git\", text = \"t\" },\n { pkg = \"no-such-package\", title = \"X\", text = \"t\" },\n]\n",
        )
        .unwrap();
        let v: Vec<Value> = serde_json::from_str(&s.featured_json(&cats)).unwrap();
        assert_eq!(v.len(), 1);
        assert_eq!(v[0]["title"], "A");
        let apps = v[0]["apps"].as_array().unwrap();
        assert_eq!(apps.len(), 3);
        assert_eq!(apps[0]["available"], true);
        assert_eq!(apps[0]["installed"], false);
        assert!(apps[0]["size"].as_u64().unwrap() > 0);
        assert_eq!(apps[1]["installed"], true);
        assert_eq!(apps[2]["available"], false);
        assert_eq!(apps[2]["version"], "");
        assert_eq!(apps[2]["sizeText"], "");
        // before any catalogue: everything is "not available"
        let empty = Store::default();
        let v: Vec<Value> = serde_json::from_str(&empty.featured_json(&cats)).unwrap();
        assert!(v[0]["apps"].as_array().unwrap().iter().all(|a| a["available"] == false));
    }

    #[test]
    fn plan_lines() {
        let p = parse_plan("kate\nkate-plugins\ndone 0\n", 0, "");
        assert_eq!(p, Plan { names: vec!["kate".into(), "kate-plugins".into()], protected: vec![], error: "".into() });
        let p = parse_plan("kf6-kio\nprotected plasma6-plasma\nplasma6-plasma-desktop\nprotected plasma6-kwin\ndone 0\n", 0, "");
        assert_eq!(p.protected, ["plasma6-kwin", "plasma6-plasma"]);
        assert_eq!(p.names, ["kf6-kio", "plasma6-plasma-desktop"]);
        assert_eq!(p.error, "");
        // the helper's refusals: "done 2" on stdout, the reason on stderr
        let p = parse_plan("done 2\n", 2, "lunabsd-helper: not installed: nothing\n");
        assert_eq!(p.error, "not installed: nothing");
        assert!(p.names.is_empty());
        let p = parse_plan("", 1, "");
        assert_eq!(p.error, "It did not work (error 1).");
        // exit 0 but "done 3"
        assert_eq!(parse_plan("done 3\n", 0, "boom").error, "boom");
        // nothing listed at all is no plan
        assert!(!parse_plan("done 0\n", 0, "").error.is_empty());
        // junk is not taken for a name
        let p = parse_plan("-rf\nfine\n$(x)\nprotected a b\ndone 0\n", 0, "");
        assert_eq!(p.names, ["fine"]);
        assert!(p.protected.is_empty());
    }

    #[test]
    fn plan_json_shape() {
        let v: Value = serde_json::from_str(&parse_plan("a\nprotected b\ndone 0\n", 0, "").json()).unwrap();
        assert_eq!(v["names"], json!(["a"]));
        assert_eq!(v["protected"], json!(["b"]));
        assert_eq!(v["error"], "");
        assert!(run_plan("-x").error.starts_with("Not a package name"));
    }

    #[test]
    fn package_names() {
        for ok in ["firefox", "py311-requests", "libc++", "gtk3", "a", "x.y_z+1", "7zip"] {
            assert!(valid_name(ok), "{ok}");
        }
        for bad in ["", "-rf", ".hidden", "a b", "a;b", "a/b", "a\n", "$(id)", "a*", "ü", "_x", &"a".repeat(101)] {
            assert!(!valid_name(bad), "{bad:?}");
        }
        assert!(valid_name(&"a".repeat(100)));
    }

    #[test]
    fn remove_names() {
        assert_eq!(names_from_json(r#"["a","b-c"]"#).unwrap(), ["a", "b-c"]);
        assert!(names_from_json("[]").is_err());
        assert!(names_from_json("not json").is_err());
        assert!(names_from_json(r#"["a","-b"]"#).is_err());
        assert!(names_from_json(r#"["a b"]"#).is_err());
        assert!(names_from_json(r#"[1]"#).is_err());
        assert!(names_from_json(r#""a""#).is_err());
        let many = serde_json::to_string(&(0..501).map(|i| format!("p{i}")).collect::<Vec<_>>()).unwrap();
        assert!(names_from_json(&many).is_err());
    }

    #[test]
    fn refusals_are_said_in_plain_words() {
        let many = serde_json::to_string(&(0..501).map(|i| format!("p{i}")).collect::<Vec<_>>()).unwrap();
        let why = names_from_json(&many).unwrap_err();
        assert!(remove_refusal(&why).contains("more than 500"), "{}", remove_refusal(&why));
        for text in ["[]", "not json", r#"["a b"]"#] {
            let why = names_from_json(text).unwrap_err();
            let said = remove_refusal(&why);
            assert!(said.starts_with("Nothing was removed"), "{said}");
            assert!(!said.contains("json") && !said.contains("expected"), "{said}");
        }
        assert_eq!(install_refusal("a b"), "Nothing was installed: “a b” is not a package name.");
        assert!(install_refusal(&"x".repeat(500)).len() < 100);
    }

    #[test]
    fn events() {
        let ev: Value = serde_json::from_str(
            r#"{ "type": "INFO_FETCH_BEGIN", "data": { "url": "https://pkg.FreeBSD.org/FreeBSD:15:amd64/latest/All/Hashed/figlet-2.2.5_1~2a1b.pkg" } }"#,
        )
        .unwrap();
        assert_eq!(describe(&ev), (Some("Downloading figlet-2.2.5_1".into()), Some(0.0)));
        let ev: Value = serde_json::from_str(r#"{ "type": "INFO_PROGRESS_TICK", "data": { "current": 5, "total": 20 } }"#).unwrap();
        assert_eq!(describe(&ev).1, Some(0.25));
        let ev: Value = serde_json::from_str(r#"{ "type": "INFO_PROGRESS_TICK", "data": { "current": 5, "total": 0 } }"#).unwrap();
        assert_eq!(describe(&ev), (None, None));
        let ev: Value = serde_json::from_str(r#"{ "type": "INFO_INSTALL_BEGIN", "data": { "pkgname": "figlet", "pkgversion": "2.2.5_1" } }"#).unwrap();
        assert_eq!(describe(&ev).0.as_deref(), Some("Installing figlet"));
        assert_eq!(describe(&json!({"type": "INFO_DEINSTALL_BEGIN", "data": {"pkgname": "vlc"}})).0.as_deref(), Some("Removing vlc"));
        assert_eq!(describe(&json!({"type": "INFO_INTEGRITYCHECK_BEGIN"})).0.as_deref(), Some("Checking the packages"));
        assert_eq!(describe(&json!({"type": "INFO_UNKNOWN"})), (None, None));
        assert_eq!(describe(&json!({})), (None, None));
    }

    /// A catalogue as big as FreeBSD's (about 36000 packages): reading and searching
    /// it must stay fast enough to search as the user types.
    #[test]
    fn a_big_catalogue_is_quick() {
        let mut text = String::new();
        for i in 0..36_000 {
            text.push_str(&format!(
                "py311-pkg{i}\t1.{i}_1\tdevel/py-pkg{i}@py311\t{}\thttps://example.org/{i}\tA library for thing number {i} and its browser friends\n",
                i * 1000
            ));
        }
        let t = std::time::Instant::now();
        let s = Store::from_text(&text, "");
        let read = t.elapsed();
        assert_eq!(s.pkgs.len(), 36_000);
        let t = std::time::Instant::now();
        let hits = s.results_json("browser");
        let search = t.elapsed();
        assert!(hits.len() > 1000);
        eprintln!("read {read:?}, one search {search:?}");
        assert!(read.as_secs() < 30, "reading took {read:?}");
        assert!(search.as_secs() < 10, "a search took {search:?}");
    }

    #[test]
    fn status_lines() {
        assert_eq!(status_line("Installing vlc", "Installing vlc"), "Installing vlc");
        assert_eq!(status_line("Installing vlc", "Downloading ffmpeg-7.1"), "Installing vlc: Downloading ffmpeg-7.1");
    }

    #[test]
    fn codes() {
        assert_eq!(explain(0, ""), "Done.");
        assert!(explain(126, "").starts_with("Cancelled"));
        assert!(explain(127, "").starts_with("Not allowed"));
        assert!(explain(127, "Error executing command as another user: No authentication agent found.")
            .starts_with("No password window"));
        assert_eq!(explain(2, ""), "It did not work (error 2).");
        assert_eq!(explain(2, "lunabsd-helper: no"), "It did not work (error 2): no");
        assert_eq!(
            explain(2, "lunabsd-helper: vlc cannot be removed: the system needs it"),
            "It did not work (error 2): vlc cannot be removed: the system needs it"
        );
        assert_eq!(explain(1, "pkg: not found"), "It did not work (error 1): pkg: not found");
    }

    #[test]
    fn descriptions() {
        assert_eq!(clean_description("Line one.\n\nLine two.\n\nWWW: https://example.org/\n"), "Line one.\n\nLine two.");
        assert_eq!(clean_description("Same text.\nSame text."), "Same text.");
        assert_eq!(clean_description(""), "");
        let long = "x".repeat(5000);
        assert_eq!(clean_description(&long).len(), 4003);
    }

    #[test]
    fn distro_name_from_text() {
        let m = distro_conf("# c\nDISTRO_NAME=\"LunaBSD\"\nDISTRO_VERSION=\"0.1\"\nbad\n");
        assert_eq!(m.get("DISTRO_NAME").map(String::as_str), Some("LunaBSD"));
        assert_eq!(m.get("DISTRO_VERSION").map(String::as_str), Some("0.1"));
        assert!(m.get("bad").is_none());
    }
}
