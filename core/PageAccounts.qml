import QtQuick
import Quickshell

// Settings -> Accounts: the sign-ins built-in widgets use (Google, Home Assistant, GitHub) and your own credentials
// for your own widgets. Everything goes through scripts/accounts.py: secrets travel on stdin, files are mode 0600.
Item {
    id: pg
    property var host: null
    readonly property string helper: Dock.repoDir + "/scripts/accounts.py"

    property var st: ({ google: {}, ha: {}, credentials: [] })
    property var gh: null
    property string googleMsg: ""
    property bool googleBusy: false
    property bool showClient: false
    property string haMsg: ""                // failures only
    property var haTest: null                 // last "Test" result

    Component { id: jobComp; Job {} }
    function run(args, input, cb) { jobComp.createObject(pg, { command: ["python3", "-I", helper].concat(args), input: input === undefined ? null : input, done: cb || null }); }
    function refresh() {
        run(["status"], null, o => { if (o && o.ok) pg.st = o; });
        run(["gh-status"], null, o => pg.gh = o);
    }
    Component.onCompleted: refresh()
    onVisibleChanged: if (visible) refresh()

    // ---------------- credential editor ----------------
    readonly property var kinds: [
        { v: "token", l: "API token", i: "key", fields: ["token"] },
        { v: "url-token", l: "URL + token", i: "link", fields: ["url", "token"] },
        { v: "login", l: "Login", i: "person", fields: ["username", "password"] },
        { v: "custom", l: "Custom", i: "data_object", fields: [] }
    ]
    function kindInfo(k) { return kinds.find(x => x.v === k) || kinds[3]; }
    function isSecretField(k) { return !/^(url|username|user|host|server|email|account|id)$/i.test(k); }
    property bool editing: false
    property string editOld: ""              // name being edited ("" = new)
    property string editKind: "token"
    property var editRows: []                // [{ k, v }]
    property string editMsg: ""
    property string confirmDelete: ""
    function rowsFor(kind, keep) {
        const info = kindInfo(kind);
        if (!info.fields.length) return keep && keep.length ? keep : [{ k: "", v: "" }];
        return info.fields.map(f => ({ k: f, v: ((keep || []).find(r => r.k === f) || {}).v || "" }));
    }
    function startNew() { editOld = ""; editKind = "token"; editRows = rowsFor("token"); fName.text = ""; editMsg = ""; editing = true; }
    function startEdit(name) {
        run(["cred-get", name], null, o => {
            if (!o || !o.ok) { pg.editMsg = "Could not read " + name; return; }
            pg.editOld = name; pg.editKind = o.kind; fName.text = name;
            const rows = Object.keys(o.fields).map(k => ({ k: k, v: String(o.fields[k]) }));
            pg.editRows = pg.kindInfo(o.kind).fields.length ? pg.rowsFor(o.kind, rows) : rows;
            pg.editMsg = ""; pg.editing = true;
        });
    }
    // typing must not rebuild the rows (the field would lose focus), so values are written in place
    function setRow(i, key, val) { if (editRows[i]) editRows[i][key] = val; }
    function saveCred() {
        const fields = {};
        for (const r of editRows) { const k = String(r.k || "").trim(); if (k) fields[k] = r.v; }
        run(["cred-set"], { name: fName.text.trim(), oldName: editOld, kind: editKind, fields: fields }, o => {
            if (o && o.ok) { pg.editing = false; pg.refresh(); }
            else pg.editMsg = (o && o.error) || "Could not save";
        });
    }
    function usage(name, field) { return "python3 " + helper + " get " + name + (field ? " " + field : ""); }

    component Badge: Rectangle {
        property string text: ""
        property bool ok: true
        height: 22; radius: 11; width: bl.implicitWidth + 30
        color: ok ? Qt.rgba(0.4, 0.85, 0.55, 0.14) : Qt.rgba(1, 0.72, 0.3, 0.14)
        Row { anchors.centerIn: parent; spacing: 5
            Icon { anchors.verticalCenter: parent.verticalCenter; name: parent.parent.ok ? "check_circle" : "error"; size: 13; color: parent.parent.ok ? Theme.good : Theme.warn }
            Text { id: bl; anchors.verticalCenter: parent.verticalCenter; text: parent.parent.text; color: Theme.text; font.family: Theme.font; font.pixelSize: 11 } }
    }
    component Problem: Text {        // a failure message; success shows as state (badges, buttons)
        visible: text !== ""
        width: parent ? parent.width : 300; wrapMode: Text.WordWrap
        color: Theme.warn; font.family: Theme.font; font.pixelSize: 12; textFormat: Text.PlainText
    }

    Flickable {
        id: fl
        anchors.fill: parent
        contentHeight: body.implicitHeight + 48
        clip: true; boundsBehavior: Flickable.StopAtBounds
        Column {
            id: body
            x: 28; y: 24; width: fl.width - 56
            spacing: 16

            Text { text: "Accounts"; color: Theme.text; font.family: Theme.font; font.pixelSize: 22; font.weight: Font.DemiBold }

            // ---------------- Google (Tasks, calendars) ----------------
            SetCard {
                width: parent.width; title: "Google"
                spacing: 10
                Row { spacing: 8
                    Badge { ok: !!pg.st.google.client; text: "OAuth client" }
                    Badge { ok: !!pg.st.google.token; text: pg.st.google.token ? "Signed in" : "Signed out" } }
                // your own OAuth client (Desktop app), so nothing goes through a third party
                Row { visible: !pg.st.google.client || pg.showClient; spacing: 8
                    PillButton { small: true; icon: "open_in_new"; text: "Cloud Console"
                        onClicked: Quickshell.execDetached(["xdg-open", "https://console.cloud.google.com/apis/credentials"]) }
                    PillButton { small: true; icon: "menu_book"; text: "Setup guide"
                        onClicked: Quickshell.execDetached(["xdg-open", Dock.repoDir + "/widgets/tasks/README.md"]) } }
                TextBox { id: clientBox; visible: !pg.st.google.client || pg.showClient; width: parent.width; height: 110; hint: "OAuth client JSON" }
                Row { spacing: 8
                    PillButton { visible: !pg.st.google.client || pg.showClient; primary: true; icon: "save"; text: "Save"; enabled: clientBox.text.trim() !== ""
                        onClicked: pg.run(["set-google-client"], { json: clientBox.text }, o => {
                            pg.googleMsg = o && o.ok ? "" : ((o && o.error) || "Could not save");
                            if (o && o.ok) { clientBox.text = ""; pg.showClient = false; pg.refresh(); } }) }
                    PillButton { visible: pg.showClient; text: "Cancel"; onClicked: pg.showClient = false }
                    PillButton { visible: !!pg.st.google.client && !pg.showClient; primary: !pg.st.google.token; icon: "login"; enabled: !pg.googleBusy
                        text: pg.googleBusy ? "Waiting for browser…" : (pg.st.google.token ? "Reconnect" : "Connect")
                        onClicked: { pg.googleBusy = true; pg.googleMsg = "";
                            pg.run(["google-connect"], null, o => { pg.googleBusy = false;
                                pg.googleMsg = o && o.ok ? "" : ((o && o.error) || "Cancelled"); pg.refresh(); }); } }
                    PillButton { visible: !!pg.st.google.token && !pg.showClient; icon: "logout"; text: "Disconnect"
                        onClicked: pg.run(["google-disconnect"], null, () => pg.refresh()) }
                    PillButton { visible: !!pg.st.google.client && !pg.showClient; icon: "swap_horiz"; text: "Replace client"; onClicked: pg.showClient = true }
                }
                Problem { text: pg.googleMsg }
            }

            // ---------------- Home Assistant (Home widget) ----------------
            SetCard {
                width: parent.width; title: "Home Assistant"
                spacing: 10
                Row { spacing: 8
                    Badge { ok: !!pg.st.ha.configured; text: pg.st.ha.configured ? "Configured" : "Not configured" }
                    Badge { visible: pg.haTest !== null; ok: !!(pg.haTest && pg.haTest.ok)
                        text: !pg.haTest ? "" : (pg.haTest.ok ? "Connected" + (pg.haTest.version ? " · " + pg.haTest.version : "") : "Unreachable") } }
                Row { width: parent.width; spacing: 8
                    Field { id: haUrl; width: (parent.width - 8) * 0.45; hint: "http://homeassistant.local:8123"; text: pg.st.ha.url || "" }
                    // long-lived access token (HA profile -> Security); left empty = keep the stored one
                    Field { id: haTok; width: (parent.width - 8) * 0.55; secret: true; hint: pg.st.ha.configured ? "••••••••••••" : "Access token" } }
                Row { spacing: 8
                    PillButton { primary: true; icon: "save"; text: "Save"
                        onClicked: pg.run(["set-ha"], { url: haUrl.text, token: haTok.text }, o => {
                            pg.haMsg = o && o.ok ? "" : ((o && o.error) || "Could not save");
                            if (o && o.ok) { haTok.text = ""; pg.haTest = null; pg.refresh(); } }) }
                    PillButton { icon: "network_check"; text: "Test"; enabled: !!pg.st.ha.configured
                        onClicked: { pg.haTest = null; pg.run(["test-ha"], null, o => pg.haTest = o || { ok: false }); } }
                    PillButton { danger: true; icon: "delete"; text: "Remove"; visible: !!pg.st.ha.configured
                        onClicked: pg.run(["clear-ha"], null, () => { haUrl.text = ""; pg.haTest = null; pg.refresh(); }) }
                }
                Problem { text: pg.haMsg }
            }

            // ---------------- GitHub (the gh CLI's own login) ----------------
            SetCard {
                width: parent.width; title: "GitHub"
                spacing: 10
                Row { spacing: 8
                    Badge { visible: pg.gh !== null; ok: !!(pg.gh && pg.gh.loggedIn)
                        text: !pg.gh ? "" : (!pg.gh.installed ? "gh not installed" : (pg.gh.loggedIn ? (pg.gh.user || "Signed in") : "Signed out")) }
                    // `gh auth login` is interactive, so it runs in your terminal
                    PillButton { visible: !!pg.gh && pg.gh.installed && !pg.gh.loggedIn; small: true; icon: "content_copy"; text: "Copy gh auth login"
                        onClicked: Quickshell.execDetached(["wl-copy", "gh auth login"]) }
                    PillButton { visible: !!pg.gh && pg.gh.installed && !pg.gh.loggedIn; small: true; icon: "refresh"; text: "Check again"
                        onClicked: { pg.gh = null; pg.run(["gh-status"], null, o => pg.gh = o); } } }
            }

            // ---------------- your credentials ----------------
            SetCard {
                // credentials/<name>.json (0600); widgets read them with `scripts/accounts.py get <name> [field]` (docs/WRITING_WIDGETS.md)
                width: parent.width; title: "Your credentials"
                spacing: 8

                Repeater {
                    model: pg.st.credentials || []
                    delegate: Rectangle {
                        required property var modelData
                        width: parent.width; height: 46; radius: 12
                        color: crm.containsMouse ? Theme.cardHover : Theme.control
                        MouseArea { id: crm; anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.NoButton }
                        Icon { x: 14; anchors.verticalCenter: parent.verticalCenter; name: pg.kindInfo(modelData.kind).i; size: 20; color: Theme.accent }
                        Text { x: 46; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 46 - acts.width - 20; elide: Text.ElideRight
                            textFormat: Text.PlainText; text: modelData.name; color: Theme.text; font.family: Theme.font; font.pixelSize: 13; font.weight: Font.Medium }
                        Row { id: acts; anchors.right: parent.right; anchors.rightMargin: 10; anchors.verticalCenter: parent.verticalCenter; spacing: 6
                            PillButton { small: true; icon: "terminal"; text: "Copy command"      // the `accounts.py get` line for a widget script
                                onClicked: Quickshell.execDetached(["wl-copy", pg.usage(modelData.name, modelData.fields.indexOf("token") >= 0 ? "" : modelData.fields[0])]) }
                            PillButton { small: true; icon: "edit"; text: "Edit"; onClicked: pg.startEdit(modelData.name) }
                            PillButton { small: true; danger: true; icon: "delete"; text: pg.confirmDelete === modelData.name ? "Confirm" : ""
                                onClicked: { if (pg.confirmDelete !== modelData.name) { pg.confirmDelete = modelData.name; return; }
                                    pg.confirmDelete = ""; pg.run(["cred-delete", modelData.name], null, () => pg.refresh()); } } }
                    }
                }

                PillButton { visible: !pg.editing; icon: "add"; text: "Add credential"; onClicked: pg.startNew() }

                // editor
                Rectangle {
                    visible: pg.editing
                    width: parent.width; height: ed.implicitHeight + 28; radius: 14
                    color: Theme.control; border.width: 1; border.color: Theme.accent
                    Column {
                        id: ed
                        x: 14; y: 14; width: parent.width - 28; spacing: 10
                        Text { text: pg.editOld ? "Edit " + pg.editOld : "New credential"; color: Theme.text; font.family: Theme.font; font.pixelSize: 14; font.weight: Font.DemiBold }
                        Field { id: fName; width: 260; hint: "Name"; maxLen: 48; mono: true }
                        Segmented { itemWidth: 130; current: pg.editKind
                            options: pg.kinds.map(k => ({ l: k.l, v: k.v, i: k.i }))
                            onPicked: v => { pg.editRows = pg.rowsFor(v, pg.editRows); pg.editKind = v; } }
                        Repeater {
                            model: pg.editRows
                            delegate: Row {
                                required property var modelData
                                required property int index
                                width: ed.width; spacing: 8
                                readonly property bool fixed: pg.kindInfo(pg.editKind).fields.length > 0
                                Field { width: 180; text: modelData.k; hint: "Field"; maxLen: 40; mono: true; enabled: !parent.fixed; opacity: parent.fixed ? 0.7 : 1
                                    onEdited: t => pg.setRow(index, "k", t.trim()) }
                                Field { width: parent.width - 188 - (parent.fixed ? 0 : 38); text: modelData.v; maxLen: 4000; mono: true
                                    secret: pg.isSecretField(modelData.k); hint: "Value"
                                    input.onTextEdited: pg.setRow(index, "v", input.text) }
                                IconButton { visible: !parent.fixed; width: 30; height: 30; radius: 15; icon: "close"
                                    onClicked: pg.editRows = pg.editRows.filter((_, i) => i !== index) }
                            }
                        }
                        PillButton { visible: pg.kindInfo(pg.editKind).fields.length === 0; small: true; icon: "add"; text: "Add field"
                            onClicked: pg.editRows = pg.editRows.concat([{ k: "", v: "" }]) }
                        Row { spacing: 8
                            PillButton { primary: true; icon: "save"; text: "Save"; onClicked: pg.saveCred() }
                            PillButton { text: "Cancel"; onClicked: { pg.editing = false; pg.editMsg = ""; } }
                            Text { anchors.verticalCenter: parent.verticalCenter; text: pg.editMsg; color: Theme.warn; font.family: Theme.font; font.pixelSize: 12 } }
                    }
                }
            }
        }
    }
}
