.pragma library
// Notifs reads one `busctl monitor --json=short` line per Notify call. Picture hints (image-data, image_data,
// icon_data) arrive as one JSON number per pixel byte, so a 512x512 caller photo from KDE Connect is a 4 MB line,
// and Qt's JSON.parse segfaults the whole dock on arrays that size (seen with Qt 6.10.3). The bell never shows
// those pictures, so drop them before parsing.

var MAX_LINE = 262144;   // what is left after slim() is text; anything still bigger is not a notification we show

// A picture hint's (iiibiiay) struct as busctl writes it: [width,height,rowstride,alpha,bits,channels,[bytes]].
var PICTURE = /(\[-?\d+,-?\d+,-?\d+,(?:true|false),-?\d+,-?\d+,)\[[0-9,]*\]\]/g;

// The line with the bytes of every picture replaced by [], or "" when it is still too big to parse safely.
function slim(line) {
    var s = String(line).replace(PICTURE, "$1[]]");
    return s.length > MAX_LINE ? "" : s;
}
