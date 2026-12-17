# XBoard Glass

GNU XBoard with a native macOS front end that follows Apple's Liquid Glass
guidance. It is a third XBoard front end beside `xaw/` and `gtk/`: the engine,
chess server, variant, tournament and book code is XBoard's own C code, and
`cocoa/` implements the toolkit layer with AppKit.

    brew install cairo librsvg pango pkg-config
    brew install polyglot stockfish   # optional: a UCI engine and its adapter
    brew install fairymax             # optional: engine for more variants
    ./build.sh
    open "build/XBoard Glass.app"

Requires macOS 26 or later and the Xcode command line tools. The app links the
Homebrew libraries, so it is not a self-contained distributable.

| File | Contents |
|---|---|
| `cocoa/toolkit.m` | XBoard's generic dialogs, board window and widgets |
| `cocoa/app.m` | startup, menus, toolbar, timers, engine input, clipboard, files |
| `cocoa/xbargs.c` | option handling taken from `gtk/xboard.c` |
| `cocoa/shim/` | the few GTK names that `draw.c` and `xboard.h` mention |
| `resources/` | default settings, Apple Help Book, man page |

Help is in the app (Help menu), and `man resources/xboard-glass.6` shows the
manual page.

## Design

Toolbars, menus, sheets and controls are standard AppKit, so the system gives
them Liquid Glass and adapts them to the accessibility settings. The board is
content, drawn by XBoard's `draw.c` with cairo.
