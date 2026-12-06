.pragma library
// CaptureGate.js from MacShell (https://github.com/0-ss/MacShell), MIT License, Copyright (c) 2026 Rickky.
//
// MIT License
//
// Copyright (c) 2026 Rickky
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.
//
// quickdock: the window admission below (seen, admitDelay, forget) is MacShell's tlSeed / tlFor from its shell.qml,
// moved here so every backdrop shares it; the dropdown registry (setDrop, dropActive) is new. Marked "quickdock:".
// CaptureGate: shared bookkeeping for every window capture in the shell (one instance for the whole config, because of .pragma library).
//
// Why: the Wayland connection dies ("wl_display#1: error 0: invalid object NN") when a capture frame is torn down while Hyprland has
// already dropped it (a window re-tiled or closed under a running capture). Every capture that is created, fails and is rebuilt is one more
// chance for that. So the shell
//   * creates capture contexts one at a time, a few ms apart, instead of dozens in the same instant (slotDelay), and
//   * notices a "storm" (many captures failing within a couple of seconds, i.e. the layout is changing) and lets every live stream and
//     every single-shot sit out until it is over (recentFails, read by shell.qml -> hub.storm).

var _fails = [];
var _nextSlot = 0;
var SLOT_MS = 35;

// a capture lost its picture / failed to get one
function noteFail() {
    _fails.push(Date.now());
    if (_fails.length > 64) _fails.shift();
}

// how many captures failed in the last `ms`
function recentFails(ms) {
    var n = Date.now(), c = 0;
    for (var i = _fails.length - 1; i >= 0; i--) {
        if (n - _fails[i] <= ms) c++; else break;
    }
    return c;
}

// how long a capture that wants a context NOW has to wait so that contexts are created at least SLOT_MS apart
function slotDelay() {
    var n = Date.now();
    var at = Math.max(n, _nextSlot);
    _nextSlot = at + SLOT_MS;
    return at - n;
}

// quickdock: window admission (MacShell's shell.qml tlSeed / tlFor). A window is handed to a capture only 100 ms after
// it was first seen, and windows that appear together are admitted 70 ms apart, so a window that closes again at once
// is never captured and a batch of new windows does not start a burst of captures. Keys are addresses without "0x".
var _ready = {};
var _last = 0;

// quickdock: note a window (every toplevel the shell knows, on any workspace), so one that was seen long ago is
// admitted at once when it comes behind the glass.
function seen(addr) {
    if (_ready[addr] !== undefined) return;
    var n = Date.now();
    _ready[addr] = Math.max(n + 100, _last + 70);
    _last = _ready[addr];
}

// quickdock: how many ms until `addr` may be captured (0: now)
function admitDelay(addr) {
    seen(addr);
    return Math.max(0, _ready[addr] - Date.now());
}

// quickdock: drop the records of windows that no longer exist; `live` maps address -> true
function forget(live) {
    for (var k in _ready) if (!live[k]) delete _ready[k];
}

// quickdock: dropdown backdrops capturing right now, per screen. The bar's backdrop on that screen asks for no frames
// meanwhile (the dropdown is what is looked at). Read on every tick, so it needs no notification.
var _drops = {};

// quickdock: `id` (one per backdrop) is capturing on `screen`, or stopped
function setDrop(screen, id, on) {
    var s = _drops[screen] || {};
    if (on) s[id] = true;
    else delete s[id];
    _drops[screen] = s;
}

// quickdock: whether a dropdown backdrop is capturing on `screen`
function dropActive(screen) {
    var s = _drops[screen];
    for (var k in s) return true;
    return false;
}
