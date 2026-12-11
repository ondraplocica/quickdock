import QtQuick
import org.kde.syntaxhighlighting
import "../../core"

// Markdown colours for NoteEditor's TextEdit. In a file of its own, loaded by a Loader: without
// org.kde.syntaxhighlighting (kf6-syntax-highlighting) only this file fails to load and the editor stays plain.
Item {
    id: hl
    // a dark or light KDE theme to match the dock theme: Rec. 709 luma of the dropdown's fill
    readonly property bool dark: 0.2126 * Theme.popFill.r + 0.7152 * Theme.popFill.g + 0.0722 * Theme.popFill.b < 0.5

    // Set once, never through a binding: the highlighter can't take null back, which a binding to an item that is
    // being destroyed would hand it.
    function attach(edit) {
        sh.textEdit = edit;
    }

    SyntaxHighlighter {
        id: sh
        definition: "Markdown"
        theme: Repository.defaultTheme(hl.dark ? Repository.DarkTheme : Repository.LightTheme)
    }
}
