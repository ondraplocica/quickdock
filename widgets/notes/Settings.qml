import QtQuick
import "../../core"

// The notes widget's own settings (Settings → Extensions → Notes, manifest "settings": true): Anytype.
// - The key goes to `scripts/accounts.py cred-set` on stdin, as the credential "anytype" (kind token), and is never read
//   back; notes.py reads it from the credential file. Save (or Enter) with the field empty changes nothing.
// - The badge is what `notes.py at-spaces` says: Connected, Not running, Key rejected or No key (another failure:
//   "Anytype error"). It is checked when the page opens and after each save.
// - Once the key works, the spaces, to pick the one Send to Anytype makes pages in:
//   widgetConfig.<instanceId>.anytypeSpace. A picked space Anytype doesn't list (deleted, or the key is another
//   account's) is "Space not found", with no space picked; the notes hide Send until one is.
Item {
    id: s
    property string instanceId: "notes"
    readonly property var cfg: (Dock.cfg.widgetConfig || {})[instanceId] || ({})
    readonly property string helper: String(Qt.resolvedUrl("notes.py")).replace("file://", "")
    // "ok", or at-spaces's error: "not-running", "bad-key", "no-key"; "error" for another failure, "" before the first
    property string atState: ""
    property var spaces: []
    readonly property string space: typeof cfg.anytypeSpace === "string" ? cfg.anytypeSpace : ""
    readonly property bool spaceGone: atState === "ok" && space !== "" && !spaces.some(x => x.id === space)
    property string saveError: ""
    property int checks: 0

    function run(cmd, input, done) {
        jobComp.createObject(s, { command: cmd, input: input, done: done });
    }
    function check() {
        const n = ++s.checks;
        run(["python3", "-I", s.helper, "at-spaces"], null, o => {
            if (n !== s.checks) return;
            const ok = !!o && o.ok === true && Array.isArray(o.spaces), e = o && !o.ok ? o.error : "";
            s.atState = ok ? "ok" : ["not-running", "bad-key", "no-key"].indexOf(e) >= 0 ? e : "error";
            s.spaces = ok ? o.spaces : [];
        });
    }
    function save() {
        const k = key.text.trim();
        if (k === "") return;
        s.saveError = "";
        run(["python3", "-I", Dock.repoDir + "/scripts/accounts.py", "cred-set"],
            { name: "anytype", oldName: "anytype", kind: "token", fields: { token: k } }, o => {
                if (!o || !o.ok) {
                    s.saveError = "Couldn't save";
                    return;
                }
                key.text = "";
                s.check();
            });
    }

    Component.onCompleted: check()
    Component { id: jobComp; Job {} }

    SetCard {
        width: parent.width
        title: "Anytype"
        spacing: 8
        Rectangle {
            id: badge
            readonly property bool ok: s.atState === "ok"
            readonly property string label: ({ "ok": "Connected", "not-running": "Not running", "bad-key": "Key rejected",
                "no-key": "No key" })[s.atState] || ""
            visible: label !== ""
            height: 22
            radius: 11
            width: badgeText.implicitWidth + 30
            color: ok ? Qt.rgba(0.4, 0.85, 0.55, 0.14) : Qt.rgba(1, 0.72, 0.3, 0.14)
            Row {
                anchors.centerIn: parent
                spacing: 5
                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    name: badge.ok ? "check_circle" : "error"
                    size: 13
                    color: badge.ok ? Theme.good : Theme.warn
                }
                Text {
                    id: badgeText
                    anchors.verticalCenter: parent.verticalCenter
                    text: badge.label
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 11
                }
            }
        }
        Text {
            visible: text !== ""
            text: s.saveError !== "" ? s.saveError : s.atState === "error" ? "Anytype error"
                : s.spaceGone ? "Space not found" : ""
            color: Theme.bad
            font.family: Theme.font
            font.pixelSize: 12
        }
        SetRow {
            label: "API key"
            Row {
                id: keyRow
                spacing: 8
                Field {
                    id: key
                    width: 300
                    secret: true
                    hint: "Anytype → Settings → Local API"
                    onAccepted: s.save()
                }
                PillButton {
                    anchors.verticalCenter: parent.verticalCenter
                    primary: true
                    text: "Save"
                    enabled: key.text.trim() !== ""
                    onClicked: s.save()
                }
            }
        }
        // as wide as the key's row, so the pills start under the field; they wrap, and a long name is cut short
        SetRow {
            visible: s.atState === "ok" && s.spaces.length > 0
            label: "Space for new pages"
            Flow {
                width: keyRow.width
                spacing: 6
                Repeater {
                    model: s.spaces
                    delegate: PillButton {
                        id: pill
                        required property var modelData
                        small: true
                        text: fit.elidedText
                        primary: pill.modelData.id === s.space
                        onClicked: Dock.saveWidget(s.instanceId, { anytypeSpace: pill.modelData.id })
                        TextMetrics {
                            id: fit
                            font.family: Theme.font
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                            elideWidth: 160
                            text: pill.modelData.name || "Untitled"
                        }
                    }
                }
            }
        }
    }
}
