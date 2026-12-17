# XBoard Glass

A native macOS front end for XBoard, written in SwiftUI and following Apple's
Liquid Glass guidance. It drives any UCI engine (Stockfish by default) and uses
XBoard's piece artwork from `../svg`.

Requires macOS 26 or later and Xcode 26 or later.

    ./build.sh && open "build/XBoard Glass.app"
    swift test            # chess rules, SAN and PGN

It is a separate front end: it does not link XBoard's C backend, so ICS play,
variants, tournaments, adjudication, opening books and the other XBoard features
are only available in the GTK build.

## Design

* Liquid Glass is used only on the control layer: the toolbar, inspector and
  sheets (system components), the move navigation cluster, the promotion picker
  and the game-over panel. The board and move list are content and stay solid.
* Every toolbar command is also in the menu bar with a keyboard shortcut.
