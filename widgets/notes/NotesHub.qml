pragma Singleton

import QtQuick
import Quickshell

// One NotesCore per notes instance, shared by the instance's Widgets: each bar the dock shows (one per screen while the
// `monitor` option is empty) builds its own Widget. acquire(instanceId) returns the core, made for the first caller;
// release(instanceId) drops a caller. The last one's release saves every buffer at once, and the core is destroyed a
// second later unless a Widget acquires it again: a bar rebuild destroys every Widget and makes new ones, and the
// window and the open notes then stay as they were.
Singleton {
    id: hub
    // instanceId -> { core, users }; a Map: Qt 6.10's JS engine crashes on an object whose keys come and go often
    readonly property var cores: new Map()

    function acquire(id: string): NotesCore {
        let e = hub.cores.get(id);
        if (!e) {
            e = { core: coreComp.createObject(holder, { instanceId: id }), users: 0 };
            hub.cores.set(id, e);
        }
        e.users++;
        return e.core;
    }
    function release(id: string) {
        const e = hub.cores.get(id);
        if (!e || --e.users > 0) return;
        e.core.flush();
        dropTimer.restart();
    }

    // destroys the cores no Widget took again since their last release
    Timer {
        id: dropTimer
        interval: 1000
        onTriggered: {
            for (const [id, e] of Array.from(hub.cores.entries())) {
                if (e.users > 0) continue;
                hub.cores.delete(id);
                e.core.flush();
                e.core.destroy();
            }
        }
    }

    // the cores' parent: an Item, so they are Items in an Item
    Item { id: holder }
    Component { id: coreComp; NotesCore {} }
}
