pragma Singleton

import QtQuick
import Quickshell

// One NotesCore per notes instance, shared by the instance's Widgets: each bar the dock shows (one per screen while the
// `monitor` option is empty) builds its own Widget. acquire(instanceId) returns the core, made for the first caller;
// release(instanceId) drops a caller, and the last one's release saves every buffer and destroys the core.
Singleton {
    id: hub
    // instanceId -> { core, users }
    property var cores: ({})

    function acquire(id: string): NotesCore {
        let e = hub.cores[id];
        if (!e) e = hub.cores[id] = { core: coreComp.createObject(holder, { instanceId: id }), users: 0 };
        e.users++;
        return e.core;
    }
    function release(id: string) {
        const e = hub.cores[id];
        if (!e || --e.users > 0) return;
        delete hub.cores[id];
        e.core.flush();
        e.core.destroy();
    }

    // the cores' parent: an Item, so they are Items in an Item
    Item { id: holder }
    Component { id: coreComp; NotesCore {} }
}
