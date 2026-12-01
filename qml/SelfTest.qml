// --self-test: checks, from QML, what the app relies on: values from Rust
// (properties, methods that return something, JSON that parses, a signal
// with arguments), the software list under pkg, search, details, the
// questions before removing. With --try-action install:NAME or remove:NAME
// it then does that one real action through pkexec and the helper.
// "SELF-TEST OK: N checks" and exit 0, or "SELF-TEST FAILED: B of N".
import QtQuick
import com.lunabsd.packageinstaller

Window {
    id: win
    width: 480
    height: 320
    visible: true
    title: "LunaBSD Software (test build)"

    Catalog { id: catalog }

    Text {
        anchors.centerIn: parent
        text: catalog.distroName + " Software: self-test"
    }

    property int bad: 0
    property int n: 0
    property int phase: 0        // 0 first reading, 1 two readings at once, 2 the action
    property bool finished: false
    property string featuredBefore: ""
    property int totalBefore: -1
    property var probe: undefined      // the first pick the catalogue has
    property string actionKind: ""
    property string actionName: ""
    property int actionRevision: -1
    property var statuses: []
    property var refusals: []          // actionFinished before any real action: a refused name

    readonly property var namePattern: /^[A-Za-z0-9][A-Za-z0-9._+-]*$/
    // a size text is a figure and a unit of 1000 (no "B": under 5 kB, which is what a
    // metaport's few hundred bytes are, there is no text); minShown is catalog.rs's MIN_SHOWN_SIZE
    readonly property var sizePattern: /^\d+(\.\d)? (kB|MB|GB)$/
    readonly property int minShown: 5000

    function check(what, got, want) {
        win.n++
        if (got === want)
            return true
        win.bad++
        console.error("FAIL: " + what + ": got " + got + " (" + typeof got + "), want " + want)
        return false
    }
    function ok(what, cond, detail) {
        win.n++
        if (cond)
            return true
        win.bad++
        console.error("FAIL: " + what + (detail ? ": " + detail : ""))
        return false
    }
    function parse(text) {
        try {
            return JSON.parse(text)
        } catch (e) {
            return undefined
        }
    }
    function all(list, fn) {
        for (var i = 0; i < list.length; i++)
            if (!fn(list[i]))
                return false
        return true
    }
    // what kind of match a result is: 0 exact name, 1 name starts with, 2 name has, 3 comment has
    function tier(row, q) {
        var name = row.name.toLowerCase(), c = (row.comment || "").toLowerCase()
        q = q.trim().toLowerCase()
        if (name === q) return 0
        if (name.indexOf(q) === 0) return 1
        if (name.indexOf(q) >= 0) return 2
        if (c.indexOf(q) >= 0) return 3
        return 9
    }
    function ranked(rows, q) {
        var last = 0
        for (var i = 0; i < rows.length; i++) {
            var t = win.tier(rows[i], q)
            if (t > 3 || t < last)
                return false
            last = t
        }
        return true
    }
    function unique(rows, key) {
        var seen = {}
        for (var i = 0; i < rows.length; i++) {
            if (seen[rows[i][key]])
                return false
            seen[rows[i][key]] = true
        }
        return true
    }
    function finish() {
        if (win.finished)
            return
        win.finished = true
        console.log(win.bad === 0 ? "SELF-TEST OK: " + win.n + " checks"
                                  : "SELF-TEST FAILED: " + win.bad + " of " + win.n)
        Qt.exit(win.bad === 0 ? 0 : 1)
    }

    Component.onCompleted: {
        if (!Qt.application.arguments.some(function (a) { return a === "--self-test" }))
            return
        win.before()
        catalog.reload()
        win.check("reload: loading at once", catalog.loading, true)
        loadTimeout.start()
    }

    // what the object is before anything is read
    function before() {
        win.check("distroName is a string", typeof catalog.distroName, "string")
        win.ok("distroName is not empty", catalog.distroName.length > 0)
        win.check("nothing is read at the start", catalog.loading, false)
        win.check("total starts at 0", catalog.total, 0)
        win.check("revision starts at 0", catalog.revision, 0)
        win.check("nothing runs at the start", catalog.busy, false)
        win.check("no figure for the progress", catalog.progress, -1)
        win.check("no status at the start", catalog.status, "")
        win.check("shots is a string", typeof catalog.shots, "string")
        win.check("tryAction is a string", typeof catalog.tryAction, "string")
        win.check("featured starts empty", catalog.featured, "[]")
        win.check("results start empty", catalog.results, "[]")
        win.check("installed starts empty", catalog.installed, "[]")
        win.check("the query starts empty", catalog.query, "")
        win.check("helperAvailable gives a yes or no", typeof catalog.helperAvailable(), "boolean")
        win.check("isInstalled gives a yes or no", typeof catalog.isInstalled("pkg"), "boolean")
        win.check("nothing is installed before the first reading", catalog.isInstalled("pkg"), false)

        // searching before there is a list is no error
        catalog.search("firefox")
        win.check("search sets the query", catalog.query, "firefox")
        win.check("search before the list: no results", catalog.results, "[]")
        catalog.search("")
        win.check("an empty search: no results", catalog.results, "[]")
        win.check("an empty search: empty query", catalog.query, "")

        var d = win.parse(catalog.details("no-such-package-qq"))
        win.ok("details of an unknown package are JSON", d !== undefined)
        win.check("details: the name stays", d && d.name, "no-such-package-qq")
        win.check("details: unknown is not available", d && d.available, false)
        win.check("details: unknown is not installed", d && d.installed, false)

        // a plan for a name that is none: an error, nothing else
        var p = win.parse(catalog.planRemove("-x"))
        win.ok("planRemove gives JSON", p !== undefined)
        win.ok("planRemove: names is a list", p && Array.isArray(p.names))
        win.ok("planRemove: protected is a list", p && Array.isArray(p.protected))
        win.ok("planRemove: a bad name is an error", p && typeof p.error === "string" && p.error.length > 0)

        // names that are not package names never reach pkexec
        catalog.install("-x")
        catalog.install("")
        catalog.install("a b")
        catalog.install("../etc")
        win.check("install refuses names that are none", catalog.busy, false)
        win.check("install says so for each: actionFinished", win.refusals.length, 4)
        catalog.remove("[]")
        catalog.remove("[\"-x\"]")
        catalog.remove("not json")
        catalog.remove("[\"fine\", \"not fine\"]")
        win.check("remove refuses lists with a bad name", catalog.busy, false)
        win.check("remove says so for each: actionFinished", win.refusals.length, 8)
        win.ok("a refusal is code 1 and a sentence in words",
               win.all(win.refusals, function (r) {
                   return r.code === 1 && typeof r.message === "string" && r.message.indexOf("Nothing was ") === 0
                          && r.message.indexOf("json") < 0 && r.message.indexOf("expected") < 0
               }))
    }

    // the list is read: what QML can rely on now
    function afterFirstReading() {
        win.check("the first reading is done", catalog.loading, false)
        win.check("revision is 1 after one reading", catalog.revision, 1)
        win.check("total is a number", typeof catalog.total, "number")
        var have = catalog.total > 0
        if (!win.ok("the software list has packages", have,
                    "total is 0: pkg could not be run, or its list is not downloaded (in a terminal: doas pkg update)"))
            console.error("(the checks that need the list are left out)")
        win.totalBefore = catalog.total
        win.featuredBefore = catalog.featured

        // LunaBSD's picks
        win.check("featured is a string", typeof catalog.featured, "string")
        var cats = win.parse(catalog.featured)
        win.ok("featured is a JSON list", Array.isArray(cats))
        cats = cats || []
        win.ok("featured has categories", cats.length > 0)
        win.ok("every category has a title", win.all(cats, function (c) { return typeof c.title === "string" && c.title.length > 0 }))
        win.ok("every category has apps", win.all(cats, function (c) { return Array.isArray(c.apps) && c.apps.length > 0 }))
        var apps = []
        cats.forEach(function (c) { apps = apps.concat(c.apps || []) })
        win.ok("the picks are not empty", apps.length > 0)
        win.ok("every pick is a package name", win.all(apps, function (a) { return win.namePattern.test(a.pkg) }))
        win.ok("every pick has a title and a text", win.all(apps, function (a) { return a.title.length > 0 && a.text.length > 0 }))
        win.ok("every pick says if it is available and installed",
               win.all(apps, function (a) { return typeof a.available === "boolean" && typeof a.installed === "boolean" }))
        win.ok("every pick has a version, a size and a size text",
               win.all(apps, function (a) { return typeof a.version === "string" && typeof a.size === "number" && typeof a.sizeText === "string" }))
        win.ok("no pick is in the list twice", win.unique(apps, "pkg"))
        win.ok("a pick's installed matches isInstalled when the list has it",
               win.all(apps, function (a) { return !a.available || catalog.isInstalled(a.pkg) === a.installed }))
        var avail = apps.filter(function (a) { return a.available })
        win.ok("a pick that is not available has no size", win.all(apps, function (a) { return a.available || (a.size === 0 && a.sizeText === "") }))
        if (have) {
            win.ok("picks are in the list", avail.length > 0)
            win.ok("an available pick has a version", win.all(avail, function (a) { return a.version.length > 0 }))
            // a size, and its text; or neither (a metaport has a few hundred bytes: "525 B" would mislead)
            win.ok("an available pick's size and size text agree",
                   win.all(avail, function (a) { return a.size >= win.minShown ? win.sizePattern.test(a.sizeText) : a.sizeText === "" }))
            var sized = avail.filter(function (a) { return a.size >= win.minShown })
            win.ok("some picks have a size", sized.length > 0)
            win.probe = sized.length > 0 ? sized[0] : avail[0]
        } else {
            win.ok("no list: no pick is available", avail.length === 0)
        }

        // what is installed: the user's choices only
        win.check("installed is a string", typeof catalog.installed, "string")
        var inst = win.parse(catalog.installed)
        win.ok("installed is a JSON list", Array.isArray(inst))
        inst = inst || []
        win.ok("installed entries have a name, version, comment and automatic",
               win.all(inst, function (i) { return win.namePattern.test(i.name) && typeof i.version === "string" && typeof i.comment === "string" && typeof i.automatic === "boolean" }))
        win.ok("installed leaves out what came along as a dependency", win.all(inst, function (i) { return i.automatic === false }))
        win.ok("every installed entry is installed", win.all(inst, function (i) { return catalog.isInstalled(i.name) }))
        win.ok("installed is sorted", win.all(inst, function (i) {
            var k = inst.indexOf(i)
            return k === 0 || inst[k - 1].name < i.name
        }))
        win.check("an unknown package is not installed", catalog.isInstalled("no-such-package-qq"), false)
        win.check("the empty name is not installed", catalog.isInstalled(""), false)

        if (!have) {
            win.startReadingTwice()
            return
        }
        var p = win.probe

        // search
        catalog.search(p.pkg)
        win.check("search: the query is kept", catalog.query, p.pkg)
        var rows = win.parse(catalog.results)
        win.ok("search: results are a JSON list", Array.isArray(rows))
        rows = rows || []
        win.ok("search: the exact name is found", rows.length > 0)
        win.check("search: the exact name comes first", rows.length > 0 ? rows[0].name : "", p.pkg)
        win.ok("search: rows have a name, version, comment, size text and installed",
               win.all(rows, function (r) { return typeof r.name === "string" && typeof r.version === "string" && typeof r.comment === "string" && typeof r.sizeText === "string" && typeof r.installed === "boolean" }))
        win.ok("search: installed matches isInstalled", win.all(rows, function (r) { return catalog.isInstalled(r.name) === r.installed }))
        win.ok("search: a size text is none, or like 12.3 MB (never a few bytes)",
               win.all(rows, function (r) { return r.sizeText === "" || win.sizePattern.test(r.sizeText) }))
        catalog.search("  " + p.pkg.toUpperCase() + " ")
        var up = win.parse(catalog.results) || []
        win.check("search: case and spaces do not matter", up.length > 0 ? up[0].name : "", p.pkg)

        var q = p.pkg.substring(0, 3)
        catalog.search(q)
        rows = win.parse(catalog.results) || []
        win.ok("search: a few letters find something", rows.length > 0)
        win.ok("search: at most 200 results", rows.length <= 200)
        win.ok("search: exact name, then prefix, then name, then comment", win.ranked(rows, q))
        win.ok("search: no package twice", win.unique(rows, "name"))
        catalog.search("e")
        rows = win.parse(catalog.results) || []
        win.ok("search: one letter is capped at 200", rows.length <= 200)
        win.ok("search: one letter is ranked", win.ranked(rows, "e"))
        catalog.search("zzzz-no-such-package-qq")
        win.check("search: no match gives no results", catalog.results, "[]")
        catalog.search("browser")
        rows = win.parse(catalog.results) || []
        win.ok("search: a word of a comment is ranked", win.ranked(rows, "browser"))
        // an installed package, searched for by name, is marked
        for (var k = 0; k < inst.length; k++) {
            catalog.search(inst[k].name)
            var r0 = win.parse(catalog.results) || []
            if (r0.length > 0 && r0[0].name === inst[k].name) {
                win.check("search: an installed package is marked installed", r0[0].installed, true)
                break
            }
        }
        catalog.search("")

        // details
        var d = win.parse(catalog.details(p.pkg))
        win.ok("details are JSON", d !== undefined)
        d = d || {}
        win.check("details: the name", d.name, p.pkg)
        win.check("details: available", d.available, true)
        win.ok("details: a version", typeof d.version === "string" && d.version.length > 0)
        win.ok("details: an origin like category/name", typeof d.origin === "string" && d.origin.indexOf("/") > 0)
        win.check("details: the category is the origin's first part", d.category, (d.origin || "").split("/")[0])
        win.ok("details: a size in bytes", typeof d.size === "number" && d.size >= 0)
        win.ok("details: a size text like 12.3 MB, or none for a metaport's few bytes",
               typeof d.sizeText === "string" && (d.size >= win.minShown ? win.sizePattern.test(d.sizeText) : d.sizeText === ""))
        win.ok("details: a comment", typeof d.comment === "string" && d.comment.length > 0)
        win.ok("details: a website is text", typeof d.www === "string")
        win.ok("details: a description from pkg", typeof d.description === "string" && d.description.length > 0)
        win.check("details: installed is a yes or no", typeof d.installed, "boolean")
        win.check("details: installed matches the pick", d.installed, p.installed)
        win.check("details: installedVersion is a string", typeof d.installedVersion, "string")
        win.check("details: automatic is a yes or no", typeof d.automatic, "boolean")
        win.check("details: a bad name is no package", (win.parse(catalog.details("-x")) || {}).available, false)
        var shown = false
        for (var j = 0; j < inst.length && !shown; j++) {
            var di = win.parse(catalog.details(inst[j].name)) || {}
            if (!di.available)
                continue
            shown = true
            win.check("details: an installed package is installed", di.installed, true)
            win.check("details: its installed version", di.installedVersion, inst[j].version)
            win.check("details: one the user chose is not automatic", di.automatic, false)
        }

        // the question before removing
        var notInstalled = avail.filter(function (a) { return !a.installed })
        if (notInstalled.length > 0) {
            var pn = win.parse(catalog.planRemove(notInstalled[0].pkg))
            win.ok("planRemove: a package that is not installed is an error", pn && typeof pn.error === "string" && pn.error.length > 0)
            win.ok("planRemove: and lists nothing", pn && pn.names.length === 0 && pn.protected.length === 0)
        }
        if (inst.length > 0) {
            var pi = win.parse(catalog.planRemove(inst[0].name))
            win.ok("planRemove of an installed package is JSON with names, protected and error",
                   pi && Array.isArray(pi.names) && Array.isArray(pi.protected) && typeof pi.error === "string")
            if (!catalog.helperAvailable())
                win.ok("planRemove without the helper says so", pi && pi.error.length > 0)
            else if (pi && pi.error === "")
                win.ok("planRemove lists the package itself", pi.names.indexOf(inst[0].name) >= 0 || pi.protected.indexOf(inst[0].name) >= 0)
        }
        win.startReadingTwice()
    }

    // two readings asked at once: the second one waits for the first, and both happen
    function startReadingTwice() {
        win.phase = 1
        catalog.reload()
        catalog.reload()
        win.check("reload: loading at once", catalog.loading, true)
    }
    function afterReadingTwice() {
        win.check("two readings asked: revision 3", catalog.revision, 3)
        win.check("reading again finds the same packages", catalog.total, win.totalBefore)
        win.check("reading again gives the same picks", catalog.featured, win.featuredBefore)
        win.check("nothing runs after the readings", catalog.busy, false)
        win.check("no progress figure after the readings", catalog.progress, -1)
        if (catalog.tryAction === "") {
            win.finish()
            return
        }
        win.startAction()
    }

    // --try-action: one real action, through pkexec and the helper
    function startAction() {
        var a = catalog.tryAction.split(":")
        win.actionKind = a[0]
        win.actionName = a.slice(1).join(":")
        console.log("trying: " + catalog.tryAction)
        if ((a[0] !== "install" && a[0] !== "remove") || !win.namePattern.test(win.actionName)) {
            win.ok("--try-action is install:NAME or remove:NAME", false, catalog.tryAction)
            win.finish()
            return
        }
        win.phase = 2
        win.actionRevision = -1
        if (a[0] === "install") {
            var d = win.parse(catalog.details(win.actionName)) || {}
            if (!win.ok("the action: " + win.actionName + " is in the list", d.available === true)) {
                win.finish()
                return
            }
            catalog.install(win.actionName)
        } else {
            var plan = win.parse(catalog.planRemove(win.actionName)) || {}
            console.log("plan: " + JSON.stringify(plan))
            if (!win.ok("the action: planRemove has no error", plan.error === "", plan.error)
                    || !win.ok("the action: nothing in the plan is protected", plan.protected.length === 0, plan.protected)) {
                win.finish()
                return
            }
            catalog.remove(JSON.stringify(plan.names))
        }
        win.check("the action: busy at once", catalog.busy, true)
        win.ok("the action: says what it does", catalog.status.length > 0)
        actionTimeout.start()
    }

    Connections {
        target: catalog
        function onLoadingChanged() {
            if (catalog.loading || win.finished)
                return
            if (win.phase === 0 && catalog.revision === 1) {
                loadTimeout.stop()
                win.afterFirstReading()
            } else if (win.phase === 1 && catalog.revision === 3) {
                win.afterReadingTwice()
            } else if (win.phase === 2 && win.actionRevision >= 0 && catalog.revision > win.actionRevision) {
                // the reading after the action is done
                win.check("the action: " + win.actionKind + " " + win.actionName + ": isInstalled afterwards",
                          catalog.isInstalled(win.actionName), win.actionKind === "install")
                win.finish()
            }
        }
        function onStatusChanged() {
            if (catalog.status !== "" && win.statuses.indexOf(catalog.status) < 0) {
                win.statuses.push(catalog.status)
                console.log("status: " + catalog.status + (catalog.progress >= 0 ? " (" + Math.round(catalog.progress * 100) + "%)" : ""))
            }
        }
        function onActionFinished(code, message) {
            if (win.phase < 2) {
                win.refusals.push({ code: code, message: message })
                return
            }
            actionTimeout.stop()
            console.log("finished: " + code + " " + message)
            win.check("the action: finished with 0", code, 0)
            win.check("the action: a message in words", typeof message, "string")
            win.check("the action: not busy afterwards", catalog.busy, false)
            win.check("the action: the list is read again", catalog.loading, true)
            win.actionRevision = catalog.revision
        }
    }
    Timer {
        id: loadTimeout
        interval: 120000
        onTriggered: {
            win.ok("the software list was read within 2 minutes", false)
            win.finish()
        }
    }
    Timer {
        id: actionTimeout
        interval: 300000
        onTriggered: {
            win.ok("the action finished within 5 minutes", false)
            win.finish()
        }
    }
}
