//! LunaBSD's software installer.
//!   lunabsd-packageinstaller                    the window
//!   lunabsd-packageinstaller --self-test        checks, from QML, what the app relies on (exit 0: all good)
//!   lunabsd-packageinstaller --self-test --try-action install:NAME|remove:NAME
//!                                               also one real action through pkexec and the helper
//!   lunabsd-packageinstaller --screenshots DIR  every page, the details and the remove question as
//!                                               DIR/N-name.png, then quit
//!   lunabsd-packageinstaller --check-apps       no window: every pick of data/apps.toml must be in
//!                                               pkg's catalogue (exit 1 when one is not)
//!
//! Tests only: LUNABSD_PI_PKG names the pkg program to run (tests/fake-pkg.sh).
//! It changes only what this user's own process reads; the helper and pkexec
//! are at fixed paths and nothing can replace them.

pub mod catalog;

use cxx_qt_lib::{QGuiApplication, QQmlApplicationEngine, QUrl};

fn main() {
    if std::env::args().any(|a| a == "--check-apps") {
        std::process::exit(catalog::check_apps());
    }
    let page = if std::env::args().any(|a| a == "--self-test") { "SelfTest.qml" } else { "Main.qml" };
    // The look is the app's own (components that draw themselves): the
    // plain "Basic" style keeps a desktop's native style (Plasma's) from
    // reaching into the text field and the scroll bar.
    if std::env::var_os("QT_QUICK_CONTROLS_STYLE").is_none() {
        std::env::set_var("QT_QUICK_CONTROLS_STYLE", "Basic");
    }
    let mut app = QGuiApplication::new();
    let mut engine = QQmlApplicationEngine::new();
    if let Some(engine) = engine.as_mut() {
        engine.load(&QUrl::from(format!("qrc:/qt/qml/com/lunabsd/packageinstaller/qml/{page}").as_str()));
    }
    let code = app.as_mut().map(|app| app.exec()).unwrap_or(1);
    std::process::exit(code);
}
