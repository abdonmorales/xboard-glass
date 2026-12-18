/*
 * Startup, menus, toolbar, timers, child-process input, clipboard and files for
 * the Cocoa front end of XBoard.  The initialization order follows
 * gtk/xboard.c.
 */
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "XBCocoa.h"

#include <ctype.h>
#include <errno.h>
#include <signal.h>
#include <sys/stat.h>

static NSString * pendingFile;
static BOOL launched;

/* ----------------------------------------------------------------- menus */

@interface XBApp : NSObject <NSApplicationDelegate, NSToolbarDelegate>
@end
static XBApp * app;

/* NSMenuItem tag: menu number in the high bits, position in the low bits. */
static NSString * KeyFor(const char * accel, NSEventModifierFlags * flags) {
    *flags = 0;
    if (!accel) return @"";
    NSString * s = XBString(accel);
    BOOL ctrl = NO;
    for (;;) {
        if ([s hasPrefix:@"<Ctrl>"]) { ctrl = YES; s = [s substringFromIndex:6]; }
        else if ([s hasPrefix:@"<Alt>"]) { *flags |= NSEventModifierFlagOption; s = [s substringFromIndex:5]; }
        else if ([s hasPrefix:@"<Shift>"]) { *flags |= NSEventModifierFlagShift; s = [s substringFromIndex:7]; }
        else break;
    }
    if (ctrl) {
        *flags |= NSEventModifierFlagCommand;
        /* Leave Cut, Copy, Paste and Select All to text editing. */
        if (s.length == 1 && [@"vcxa" containsString:s.lowercaseString]) *flags |= NSEventModifierFlagOption;
        /* Command-W and Command-M close and minimize windows on the Mac. */
        if (s.length == 1 && [@"wbm" containsString:s.lowercaseString]) *flags |= NSEventModifierFlagControl;
    } else if (*flags & NSEventModifierFlagOption) {
        /* Option alone types characters and moves through text. */
        *flags |= NSEventModifierFlagCommand;
    }
    NSDictionary * names = @{@"Page_Down" : @(NSPageDownFunctionKey), @"Page_Up" : @(NSPageUpFunctionKey),
        @"Home" : @(NSHomeFunctionKey), @"End" : @(NSEndFunctionKey), @"Left" : @(NSLeftArrowFunctionKey),
        @"Right" : @(NSRightArrowFunctionKey), @"Up" : @(NSUpArrowFunctionKey), @"Down" : @(NSDownArrowFunctionKey),
        @"Pause" : @(NSPauseFunctionKey), @"space" : @(' '), @"minus" : @('-'), @"plus" : @('+'), @"equal" : @('=')};
    NSNumber * special = names[s];
    if (!special && s.length > 1 && [s hasPrefix:@"F"]) special = @(NSF1FunctionKey + [s substringFromIndex:1].intValue - 1);
    if (special) return [NSString stringWithFormat:@"%C", (unichar)special.intValue];
    return s.length == 1 ? s.lowercaseString : @"";
}

static Option * menuOptions;

/* A sheet is XBoard's modal dialog; GTK grabs input for these. */
static BOOL Blocked(void) {
    if (!XBWindows[BoardWindow].attachedSheet) return NO;
    NSBeep();
    return YES;
}

static void Run(const char * name) {
    if (Blocked()) return;
    MenuItem * item = MenuNameToItem((char *)name);
    if (item && item->proc) item->proc();
}

static NSMenuItem * Add(NSMenu * menu, NSString * title, SEL action, NSString * key) {
    return [menu addItemWithTitle:title action:action keyEquivalent:key];
}

void XBBuildMainMenu(Option * options) {
    static NSMutableArray * keep;
    keep = [NSMutableArray array];
    menuOptions = options;
    NSMenu * bar = [[NSMenu alloc] init];

    NSMenu * appMenu = [[NSMenu alloc] init];
    Add(appMenu, @"About XBoard Glass", @selector(about:), @"").target = app;
    [appMenu addItem:NSMenuItem.separatorItem];
    Add(appMenu, @"Settings…", @selector(settings:), @",").target = app;
    [appMenu addItem:NSMenuItem.separatorItem];
    Add(appMenu, @"Hide XBoard Glass", @selector(hide:), @"h");
    Add(appMenu, @"Show All", @selector(unhideAllApplications:), @"");
    [appMenu addItem:NSMenuItem.separatorItem];
    Add(appMenu, @"Quit XBoard Glass", @selector(terminate:), @"q");
    [bar addItemWithTitle:@"XBoard Glass" action:nil keyEquivalent:@""].submenu = appMenu;

    for (int n = 1; options[n].type == DropDown; n++) {
        NSString * name = [XBString(options[n].name) stringByReplacingOccurrencesOfString:@"_" withString:@""];
        NSMenu * menu = [[NSMenu alloc] initWithTitle:name];
        menu.autoenablesItems = NO;
        MenuItem * items = (MenuItem *)options[n].choice;
        BOOL help = [name isEqualToString:@"Help"];
        if (help) {
            Add(menu, @"XBoard Glass Help", @selector(help:), @"?").target = app;
            [menu addItem:NSMenuItem.separatorItem];
        }
        for (int i = 0; items[i].string; i++) {
            NSString * title = XBString(items[i].string);
            if ([title isEqualToString:@"----"]) {
                [menu addItem:NSMenuItem.separatorItem];
                items[i].handle = NULL;
                continue;
            }
            if ([title isEqualToString:@"Quit "]) { items[i].handle = NULL; continue; }
            NSEventModifierFlags flags;
            NSString * key = KeyFor(items[i].accel, &flags);
            /* Without Command only function keys are safe: anything else, Home and
               End included, would be taken from text fields. */
            if (key.length && !(flags & NSEventModifierFlagCommand)) {
                unichar c = [key characterAtIndex:0];
                if (c < NSF1FunctionKey || c > NSF35FunctionKey) key = @"";
            }
            NSMenuItem * item = [menu addItemWithTitle:title action:@selector(menu:) keyEquivalent:key];
            item.keyEquivalentModifierMask = flags;
            item.target = app;
            item.tag = (n << 16) | i;
            item.toolTip = nil;
            [keep addObject:item];
            items[i].handle = (__bridge void *)item;
        }
        if ([name isEqualToString:@"Edit"]) {
            [menu addItem:NSMenuItem.separatorItem];
            for (NSArray * a in @[ @[ @"Cut Text", @"cut:", @"x" ], @[ @"Copy Text", @"copy:", @"c" ],
                                   @[ @"Paste Text", @"paste:", @"v" ], @[ @"Select All", @"selectAll:", @"a" ] ]) {
                NSMenuItem * item = Add(menu, a[0], NSSelectorFromString(a[1]), a[2]);
                item.enabled = YES;
            }
        }
        if ([name isEqualToString:@"File"]) {
            NSMenuItem * connect = [[NSMenuItem alloc] initWithTitle:@"Connect to Chess Server…"
                action:@selector(connect:) keyEquivalent:@""];
            connect.target = app;
            [menu insertItem:connect atIndex:0];
            [menu insertItem:NSMenuItem.separatorItem atIndex:1];
        }
        NSMenuItem * top = [bar addItemWithTitle:name action:nil keyEquivalent:@""];
        top.submenu = menu;
        options[n].handle = (__bridge void *)top;
        [keep addObject:top];
        if (help) NSApp.helpMenu = menu;
    }
    NSMenu * windows = [[NSMenu alloc] initWithTitle:@"Window"];
    Add(windows, @"Minimize", @selector(performMiniaturize:), @"m");
    Add(windows, @"Zoom", @selector(performZoom:), @"");
    Add(windows, @"Close Window", @selector(performClose:), @"w");
    [bar insertItem:[[NSMenuItem alloc] initWithTitle:@"Window" action:nil keyEquivalent:@""]
            atIndex:bar.numberOfItems - 1];
    [bar itemAtIndex:bar.numberOfItems - 2].submenu = windows;
    NSApp.windowsMenu = windows;
    NSApp.mainMenu = bar;
}

void MarkMenuItem(char * menuRef, int state) {
    MenuItem * item = MenuNameToItem(menuRef);
    if (item && item->handle) {
        ((__bridge NSMenuItem *)item->handle).state = state ? NSControlStateValueOn : NSControlStateValueOff;
    }
}

void EnableNamedMenuItem(char * menuRef, int state) {
    MenuItem * item = MenuNameToItem(menuRef);
    if (item && item->handle) ((__bridge NSMenuItem *)item->handle).enabled = state != 0;
}

void SetMenuEnables(Enables * enab) {
    for (; enab->name; enab++) EnableNamedMenuItem(enab->name, enab->value);
}

/* Toolbar buttons follow the pause state and mode through the menus. */
void EnableButtonBar(int state) {}

/* --------------------------------------------------------------- toolbar */

static NSArray * ToolbarSpec(void) {
    /* identifier, label, SF Symbol, XBoard menu reference */
    return @[
        @[ @"new", @"New Game", @"plus", @"File.NewGame" ],
        @[ @"open", @"Load Game", @"folder", @"File.LoadGame" ],
        @[ @"start", @"To Start", @"backward.end.fill", @"" ],
        @[ @"back", @"Back", @"chevron.backward", @"Edit.Backward" ],
        @[ @"pause", @"Pause", @"pause.fill", @"Mode.Pause" ],
        @[ @"forward", @"Forward", @"chevron.forward", @"Edit.Forward" ],
        @[ @"end", @"To End", @"forward.end.fill", @"" ],
        @[ @"flip", @"Flip View", @"arrow.up.arrow.down", @"View.Flip View" ],
        @[ @"analyze", @"Analyze", @"waveform.path.ecg", @"Mode.AnalysisMode" ],
        @[ @"engine", @"Engine Output", @"cpu", @"View.EngineOutput" ],
        @[ @"moves", @"Move History", @"list.number", @"View.MoveHistory" ],
        @[ @"graph", @"Evaluation Graph", @"chart.xyaxis.line", @"View.EvaluationGraph" ],
    ];
}

void XBInstallToolbar(NSWindow * window) {
    NSToolbar * bar = [[NSToolbar alloc] initWithIdentifier:@"XBoardToolbar"];
    bar.delegate = app;
    bar.displayMode = NSToolbarDisplayModeIconOnly;
    bar.allowsUserCustomization = YES;
    bar.autosavesConfiguration = YES;
    window.toolbar = bar;
    window.toolbarStyle = NSWindowToolbarStyleUnified;
}

/* ----------------------------------------------------------- application */

static void OpenFile(NSString * path) {
    NSString * ext = path.pathExtension.lowercaseString;
    FILE * f = fopen(path.fileSystemRepresentation, "rb");
    if (!f) { DisplayError("Failed to open file", errno); return; }
    if ([ext isEqualToString:@"fen"] || [ext isEqualToString:@"epd"]) {
        LoadPositionFromFile(f, 1, (char *)path.fileSystemRepresentation);
    } else {
        fclose(f);
        LoadGameFromFile((char *)path.fileSystemRepresentation, 0, (char *)path.fileSystemRepresentation, TRUE);
    }
}

@implementation XBApp
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)bar {
    return @[ @"new", @"open", NSToolbarFlexibleSpaceItemIdentifier, @"back", @"pause", @"forward",
              NSToolbarSpaceItemIdentifier, @"flip", @"analyze", NSToolbarSpaceItemIdentifier, @"engine", @"moves",
              @"graph" ];
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)bar {
    return [[self toolbarDefaultItemIdentifiers:bar] arrayByAddingObjectsFromArray:@[ @"start", @"end" ]];
}
- (NSToolbarItem *)toolbar:(NSToolbar *)bar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
 willBeInsertedIntoToolbar:(BOOL)flag {
    for (NSArray * spec in ToolbarSpec()) {
        if (![spec[0] isEqualToString:identifier]) continue;
        NSToolbarItem * item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
        item.label = item.paletteLabel = item.toolTip = spec[1];
        item.image = [NSImage imageWithSystemSymbolName:spec[2] accessibilityDescription:spec[1]];
        item.bordered = YES;
        item.target = self;
        item.action = @selector(toolbarAction:);
        item.autovalidates = NO;
        return item;
    }
    return nil;
}
- (void)toolbarAction:(NSToolbarItem *)item {
    NSString * identifier = item.itemIdentifier;
    if (Blocked()) return;
    if ([identifier isEqualToString:@"start"]) ToStartEvent();
    else if ([identifier isEqualToString:@"end"]) ToEndEvent();
    else {
        for (NSArray * spec in ToolbarSpec()) {
            if ([spec[0] isEqualToString:identifier]) Run([spec[3] UTF8String]);
        }
    }
}

- (void)menu:(NSMenuItem *)item {
    if (Blocked()) return;
    int n = (int)(item.tag >> 16);
    values[n] = item.tag & 0xffff;
    ((ButtonCallback *)menuOptions[n].target)(n);
}
- (void)about:(id)sender { Run("Help.AboutXBoard"); }
- (void)settings:(id)sender { Run("Options.General"); }
- (void)help:(id)sender { XBShowHelp(nil); }

/* XBoard chooses server mode at startup, so a connection opens a new instance. */
- (void)connect:(id)sender {
    if (Blocked()) return;
    NSAlert * alert = [[NSAlert alloc] init];
    alert.messageText = @"Connect to Chess Server";
    alert.informativeText = @"The connection is not encrypted, so use a password you use nowhere else.";
    NSTextField * host = [NSTextField textFieldWithString:@"freechess.org"];
    NSTextField * port = [NSTextField textFieldWithString:@"5000"];
    NSGridView * grid = [NSGridView gridViewWithViews:@[ @[ [NSTextField labelWithString:@"Server:"], host ],
                                                         @[ [NSTextField labelWithString:@"Port:"], port ] ]];
    [host.widthAnchor constraintEqualToConstant:220].active = YES;
    grid.frame = NSMakeRect(0, 0, 290, 56);
    alert.accessoryView = grid;
    [alert addButtonWithTitle:@"Connect"];
    [alert addButtonWithTitle:@"Cancel"];
    alert.window.initialFirstResponder = host;
    if ([alert runModal] != NSAlertFirstButtonReturn) return;
    NSString * name = [host.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    int number = port.intValue;
    if (!name.length || [name hasPrefix:@"-"] || [name containsString:@" "] || number <= 0 || number > 65535) {
        DisplayError("Enter a server name and a port number.", 0);
        return;
    }
    NSWorkspaceOpenConfiguration * config = [NSWorkspaceOpenConfiguration configuration];
    config.createsNewApplicationInstance = YES;
    config.arguments = @[ @"-ics", @"-icshost", name, @"-icsport", @(number).stringValue ];
    [NSWorkspace.sharedWorkspace openApplicationAtURL:NSBundle.mainBundle.bundleURL configuration:config
                                    completionHandler:nil];
}

- (BOOL)application:(NSApplication *)sender openFile:(NSString *)filename {
    if (launched) OpenFile(filename);
    else pendingFile = filename;
    return YES;
}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    /* ExitEvent saves settings, shuts down the engines and exits. */
    ExitEvent(0);
    return NSTerminateNow;
}
- (BOOL)applicationSupportsSecureRestorableState:(NSApplication *)sender { return YES; }
@end

void XBShowHelp(NSString * anchor) {
    NSString * book = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleHelpBookName"];
    if (anchor) [NSHelpManager.sharedHelpManager openHelpAnchor:anchor inBook:book];
    else [NSApp showHelp:nil];
}

/* --------------------------------------------------------- window titles */

void SetWindowTitle(char * text, char * title, char * icon) {
    NSWindow * w = XBWindows[BoardWindow];
    w.title = XBString(title);
    w.subtitle = strcmp(text, title) ? XBString(text) : @"";
}
void DisplayIcsInteractionTitle(char * message) {}
void BoardToTop(void) { [XBWindows[BoardWindow] makeKeyAndOrderFront:nil]; }
void UpdateLogos(int display) {}

static NSString * pauseSymbol = @"pause.fill";

void ModeHighlight(void) {
    static int oldPausing = FALSE;
    static GameMode oldMode = (GameMode)-1;
    if (!XBWindows[BoardWindow]) return;
    if (pausing != oldPausing) {
        oldPausing = pausing;
        MarkMenuItem("Mode.Pause", pausing);
        pauseSymbol = pausing ? @"play.fill" : @"pause.fill";
        for (NSToolbarItem * item in XBWindows[BoardWindow].toolbar.items) {
            if ([item.itemIdentifier isEqualToString:@"pause"]) {
                item.image = [NSImage imageWithSystemSymbolName:pauseSymbol
                    accessibilityDescription:pausing ? @"Resume" : @"Pause"];
            }
        }
    }
    char * name = ModeToWidgetName(oldMode);
    if (name) MarkMenuItem(name, FALSE);
    name = ModeToWidgetName(gameMode);
    if (name) MarkMenuItem(name, TRUE);
    if (oldMode == TwoMachinesPlay) EnableNamedMenuItem("Mode.MachineMatch", TRUE);
    MarkMenuItem("Mode.MachineMatch", matchMode && matchGame < appData.matchGames);
    oldMode = gameMode;
    EnableNamedMenuItem("Mode.Training", gameMode == Training || gameMode == PlayFromGameFile);
}

static int frozen;
void FreezeUI(void) { frozen = 1; }
void ThawUI(void) { frozen = 0; }

void DisplayTimerLabel(Option * opt, char * color, long timer, int highlight) {
    char buf[MSG_SIZ];
    if (!opt->handle) return;
    if (highlight > 1) { /* a message replaces the clock */
        highlight &= 1;
        snprintf(buf, MSG_SIZ, "%s", color);
    } else if (appData.clockMode) {
        snprintf(buf, MSG_SIZ, "%s  %s", color, TimeString(timer));
    } else {
        snprintf(buf, MSG_SIZ, "%s", color);
    }
    NSTextField * label = (__bridge NSTextField *)opt->handle;
    BOOL low = timer > 0 && appData.lowTimeWarning && timer / 1000 < appData.icsAlarmTime;
    label.stringValue = XBString(buf);
    label.textColor = low ? NSColor.systemRedColor : highlight ? NSColor.labelColor : NSColor.secondaryLabelColor;
    label.font = [NSFont monospacedDigitSystemFontOfSize:17
        weight:highlight ? NSFontWeightSemibold : NSFontWeightRegular];
    label.layer.backgroundColor =
        highlight ? NSColor.unemphasizedSelectedContentBackgroundColor.CGColor : NSColor.clearColor.CGColor;
    label.accessibilityValue = highlight ? @"to move" : @"";
}

void SetClockIcon(int color) {}
void DrawWidgetIcon(Option * opt, int icon) {
    static NSString * const names[] = {nil, @"circle.fill", @"circle", @"questionmark.circle", @"circle.dotted",
                                       @"hourglass", @"brain", @"magnifyingglass"};
    if (icon <= 0 || icon > 7 || !opt->handle) return;
    ((__bridge NSImageView *)opt->handle).image =
        [NSImage imageWithSystemSymbolName:names[icon] accessibilityDescription:names[icon]];
}
void InitEngineOutput(Option * opt, Option * memo) {}
void SetupDropMenu(void) {}

/* --------------------------------------------------------- board sizing */

static XBGraphView * boardView;

/* Choose the square size that fits the view; sizes are in device pixels. */
static void ResizeBoard(void) {
    XBGraphView * view = boardView;
    if (!view || !boardView.window || !mainOptions[W_BOARD].handle || BOARD_WIDTH <= 0) return;
    CGFloat scale = view.window.backingScaleFactor;
    int width = view.bounds.size.width * scale, height = view.bounds.size.height * scale;
    int lg = appData.overrideLineGap >= 0 ? appData.overrideLineGap : lineGap;
    int size = MIN((width - lg) / BOARD_WIDTH - lg, (height - lg) / BOARD_HEIGHT - lg);
    if (appData.overrideLineGap < 0) {
        lg = default_line_gap(size);
        size = MIN((width - lg) / BOARD_WIDTH - lg, (height - lg) / BOARD_HEIGHT - lg);
    }
    if (size < 20 || (size == squareSize && lg == lineGap)) return;
    squareSize = size;
    lineGap = lg;
    CreatePNGPieces(appData.pieceDirectory);
    CreateGrid();
    CreateAnimVars();
    mainOptions[W_BOARD].max = desired_board_dimension_in_pixels(BOARD_WIDTH, squareSize, lineGap);
    mainOptions[W_BOARD].value = desired_board_dimension_in_pixels(BOARD_HEIGHT, squareSize, lineGap);
    mainOptions[W_BOARD].min |= REPLACE;
    InitDrawingSizes(0, 0);
    DrawPosition(TRUE, NULL);
    if (twoBoards && dualOptions[3].handle) {
        SecondaryBoardResize(&dualOptions[3]);
        partnerUp = 1;
        flipView = !flipView;
        DrawPosition(TRUE, NULL);
        partnerUp = 0;
        flipView = !flipView;
    }
    view.needsDisplay = YES;
}

void XBScheduleBoardResize(void) {
    static BOOL scheduled;
    if (scheduled) return;
    scheduled = YES;
    NSTimer * timer = [NSTimer timerWithTimeInterval:0.1 repeats:NO block:^(NSTimer * t) {
        scheduled = NO;
        if (launched) ResizeBoard();
        else XBScheduleBoardResize();
    }];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
}

void XBBoardViewDidResize(NSView * view) {
    boardView = (XBGraphView *)view;
    XBScheduleBoardResize();
}

/* The back end calls this when the board changes shape; the window keeps its
   size and the squares are fitted to it. */
void ResizeBoardWindow(int width, int height) {
    mainOptions[W_BOARD].max = width;
    mainOptions[W_BOARD].value = height;
    mainOptions[W_BOARD].min |= REPLACE;
}
void DelayedDrag(void) { XBScheduleBoardResize(); }
void LockBoardSize(int after) {}
void SecondaryBoardResize(Option * opt) {
    int w = BOARD_WIDTH * (squareSize + lineGap) + lineGap, h = BOARD_HEIGHT * (squareSize + lineGap) + lineGap;
    opt->max = w;
    opt->value = h;
    /* Called on every partner move: only a change of size needs a new canvas,
       which has to be redrawn from scratch. */
    cairo_surface_t * canvas = (cairo_surface_t *)opt->choice;
    if (!canvas || cairo_image_surface_get_width(canvas) != w || cairo_image_surface_get_height(canvas) != h) {
        NewCanvas(opt);
    }
}

/* ---------------------------------------------------------------- timers */

static NSTimer * Schedule(long millisec, void (^block)(void)) {
    NSTimer * t = [NSTimer timerWithTimeInterval:millisec / 1000.0 repeats:NO block:^(NSTimer * x) { block(); }];
    [NSRunLoop.mainRunLoop addTimer:t forMode:NSRunLoopCommonModes];
    return t;
}

static NSTimer * delayedTimer, * loadTimer, * clockTimer, * analysisTimer;
static DelayedEventCallback delayedCallback;

void ScheduleDelayedEvent(DelayedEventCallback cb, long millisec) {
    if (delayedTimer && delayedCallback == cb) [delayedTimer invalidate];
    delayedCallback = cb;
    __block __weak NSTimer * mine;
    NSTimer * timer = Schedule(millisec, ^{
        if (delayedTimer == mine) delayedTimer = nil;
        cb();
    });
    mine = delayedTimer = timer;
}
DelayedEventCallback GetDelayedEvent(void) { return delayedTimer ? delayedCallback : NULL; }
void CancelDelayedEvent(void) {
    [delayedTimer invalidate];
    delayedTimer = nil;
}

int LoadGameTimerRunning(void) { return loadTimer != nil; }
int StopLoadGameTimer(void) {
    if (!loadTimer) return FALSE;
    [loadTimer invalidate];
    loadTimer = nil;
    return TRUE;
}
void StartLoadGameTimer(long millisec) {
    loadTimer = Schedule(millisec, ^{
        loadTimer = nil;
        AutoPlayGameLoop();
    });
}

void StartAnalysisClock(void) {
    [analysisTimer invalidate];
    analysisTimer = [NSTimer timerWithTimeInterval:2 repeats:YES block:^(NSTimer * t) {
        if (gameMode == AnalyzeMode || gameMode == AnalyzeFile || appData.icsEngineAnalyze) AnalysisPeriodicEvent(0);
    }];
    [NSRunLoop.mainRunLoop addTimer:analysisTimer forMode:NSRunLoopCommonModes];
}

int ClockTimerRunning(void) { return clockTimer != nil; }
int StopClockTimer(void) {
    if (!clockTimer) return FALSE;
    [clockTimer invalidate];
    clockTimer = nil;
    return TRUE;
}
void StartClockTimer(long millisec) {
    clockTimer = Schedule(millisec, ^{
        clockTimer = nil;
        DecrementClocks();
    });
}

void FrameDelay(int time) {
    [boardView displayIfNeeded]; /* show the frame before waiting */
    [CATransaction flush];
    if (time > 0) usleep(time * 1000);
}

/* Lets the windows repaint (and events arrive) in the middle of a long task. */
void DoEvents(void) {
    for (;;) {
        NSEvent * e = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:NSDate.distantPast
                                            inMode:NSDefaultRunLoopMode dequeue:YES];
        if (!e) break;
        [NSApp sendEvent:e];
    }
    for (NSWindow * w in NSApp.windows) [w displayIfNeeded];
}

/* --------------------------------------------- engines and server input */

#define INPUT_BUFFER 8192

typedef struct {
    CPKind kind;
    int fd;
    int lineByLine;
    char * unused;
    InputCallback func;
    void * source; /* retained dispatch source */
    char buf[INPUT_BUFFER + 1]; /* room to terminate an overlong line */
    void * closure;
} InputSource;

/* Reads what has arrived and hands it to the back end, a line at a time if asked. */
static void ReadInput(InputSource * is) {
    ssize_t count;
    if (is->lineByLine) {
        if (is->unused == is->buf + INPUT_BUFFER) { /* an overlong line: pass it on, terminated like any other */
            is->buf[INPUT_BUFFER] = '\0';
            (is->func)(is, is->closure, is->buf, INPUT_BUFFER, 0);
            is->unused = is->buf;
        }
        count = read(is->fd, is->unused, INPUT_BUFFER - (is->unused - is->buf));
        if (count <= 0) {
            int error = count ? errno : 0;
            RemoveInputSource(is);
            (is->func)(is, is->closure, is->buf, count, error);
            return;
        }
        is->unused += count;
        char * p = is->buf, * q;
        while (p < is->unused && (q = memchr(p, '\n', is->unused - p))) {
            q++;
            (is->func)(is, is->closure, p, (int)(q - p), 0);
            if (!is->source) return; /* the callback removed this source */
            p = q;
        }
        memmove(is->buf, p, is->unused - p);
        is->unused -= p - is->buf;
    } else {
        count = read(is->fd, is->buf, INPUT_BUFFER);
        int error = count == -1 ? errno : 0;
        if (count <= 0) RemoveInputSource(is);
        (is->func)(is, is->closure, is->buf, (int)count, error);
    }
}

InputSourceRef AddInputSource(ProcRef pr, int lineByLine, InputCallback func, void * closure) {
    InputSource * is = calloc(1, sizeof(InputSource));
    ChildProc * cp = (ChildProc *)pr;
    is->lineByLine = lineByLine;
    is->func = func;
    is->closure = closure;
    is->unused = is->buf;
    if (pr == NoProc) {
        is->kind = CPReal;
        is->fd = STDIN_FILENO;
        if (!isatty(STDIN_FILENO)) return is; /* launched from the Finder */
    } else {
        is->kind = cp->kind;
        is->fd = cp->fdFrom;
    }
    dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, is->fd, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(source, ^{
        if (is->source) ReadInput(is);
    });
    is->source = (__bridge_retained void *)source;
    dispatch_resume(source);
    return is;
}

/* The record itself is kept: the back end may still compare the reference. */
void RemoveInputSource(InputSourceRef isr) {
    InputSource * is = (InputSource *)isr;
    if (!is || !is->source) return;
    dispatch_source_t source = (__bridge_transfer dispatch_source_t)is->source;
    is->source = NULL;
    dispatch_source_cancel(source);
}

void CmailSigHandlerCallBack(InputSourceRef isr, void * closure, char * message, int count, int error) {
    BoardToTop();
    ReloadCmailMsgEvent(TRUE);
}
static void OnSignal(int number, void (^handler)(void)) {
    static dispatch_source_t sources[NSIG];
    signal(number, SIG_IGN);
    sources[number] = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, number, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(sources[number], handler);
    dispatch_resume(sources[number]);
}

/* ------------------------------------------------------------- clipboard */

static void SetClipboard(NSString * text) {
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:text forType:NSPasteboardTypeString];
}

void CopyFileToClipboard(char * filename) {
    NSString * text = [NSString stringWithContentsOfFile:XBString(filename) encoding:NSUTF8StringEncoding error:NULL];
    if (!text) text = [NSString stringWithContentsOfFile:XBString(filename) encoding:NSISOLatin1StringEncoding
                                                   error:NULL];
    if (text) SetClipboard(text);
}
void CopySomething(char * src) {
    if (src) SetClipboard(XBString(src));
    else CopyFileToClipboard(gameCopyFilename);
}
void PastePositionProc(void) {
    NSString * text = [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString];
    if (text) EditPositionPasteFEN((char *)text.UTF8String);
}
void PasteGameProc(void) {
    NSString * text = [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString];
    if (!text.length) return;
    if (![text writeToFile:XBString(gamePasteFilename) atomically:YES encoding:NSUTF8StringEncoding error:NULL]) {
        DisplayError("Can't open temp file", errno);
        return;
    }
    int flip = appData.flipView;
    if (!appData.autoFlipView) appData.flipView = flipView;
    LoadGameFromFile(gamePasteFilename, 0, gamePasteFilename, TRUE);
    appData.flipView = flip;
}

/* ----------------------------------------------------------------- files */

void FileNamePopUpWrapper(char * label, char * def, char * filter, FileProc proc, Boolean pathFlag, char * openMode,
                          char ** name, FILE ** fp) {
    NSSavePanel * panel;
    if (openMode[0] == 'r') {
        NSOpenPanel * open = [NSOpenPanel openPanel];
        open.canChooseDirectories = pathFlag != 0;
        open.canChooseFiles = !pathFlag;
        panel = open;
    } else {
        panel = [NSSavePanel savePanel];
        if (def && *def && def[strlen(def) - 1] != '/') panel.nameFieldStringValue = XBString(def).lastPathComponent;
        /* Offer the first usual extension, but allow any. */
        NSString * ext = [XBString(filter) componentsSeparatedByString:@" "].firstObject;
        if (ext.length > 1) {
            UTType * type = [UTType typeWithFilenameExtension:[ext substringFromIndex:1]];
            if (type) panel.allowedContentTypes = @[ type ];
        }
        panel.allowsOtherFileTypes = YES;
        panel.extensionHidden = NO;
    }
    panel.message = XBString(label);
    if (def && *def && def[strlen(def) - 1] == '/') panel.directoryURL = [NSURL fileURLWithPath:XBString(def)];
    if ([panel runModal] == NSModalResponseOK) {
        const char * path = panel.URL.fileSystemRepresentation;
        FILE * f = fopen(path, openMode);
        if (!f) {
            DisplayError("Failed to open file", errno);
        } else {
            *fp = f;
            free_then_strdup(name, (char *)path);
            ScheduleDelayedEvent(DelayedLoad, 50);
        }
    }
    ModeHighlight();
}

/* ------------------------------------------------------------------ help */

static void ShowText(NSString * title, NSString * text) {
    static NSWindow * window;
    NSScrollView * scroll = [NSTextView scrollableTextView];
    NSTextView * view = scroll.documentView;
    view.string = text;
    view.editable = NO;
    view.font = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
    window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 680, 620)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.title = title;
    window.contentView = scroll;
    [window center];
    [window makeKeyAndOrderFront:nil];
}

/* Shows the bundled manual page. */
void ManProc(void) {
    NSString * page = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"share/man/man6/xboard-glass.6"];
    NSTask * task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
    task.arguments = @[ @"-c", @"/usr/bin/mandoc -Tascii \"$1\" | /usr/bin/col -b", @"man", page ];
    NSPipe * pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    if (![task launchAndReturnError:NULL]) return;
    NSData * data = [pipe.fileHandleForReading readDataToEndOfFile];
    ShowText(@"xboard-glass(6)", [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"");
}
void InfoProc(void) { [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://www.gnu.org/software/xboard/manual/"]]; }

/* ------------------------------------------------------------------ main */

/* -boardSize, or a size that suits the screen. */
static void ChooseBoardSize(int * clockPx, int * coordPx, int * fontPx) {
    SizeDefaults * sz = sizeDefaults;
    int n = 0, custom;
    if (isdigit(appData.boardSize[0])) {
        n = sscanf(appData.boardSize, "%d", &custom);
        while (sz[1].name && sz->squareSize > custom) sz++;
    } else {
        while (sz->name && StrCaseCmp(sz->name, appData.boardSize)) sz++;
        if (!sz->name) {
            for (sz = sizeDefaults; strcmp(sz->name, "Medium"); sz++) {}
        }
    }
    int scale = NSScreen.mainScreen.backingScaleFactor ?: 2;
    squareSize = (n == 1 ? custom : sz->squareSize) * scale;
    lineGap = sz->lineGap * scale;
    *clockPx = sz->clockFontPxlSize * scale;
    *coordPx = sz->coordFontPxlSize * scale;
    *fontPx = sz->fontPxlSize * scale;
}

static void StartXBoard(void) {
    int clockPx, coordPx, fontPx;
    InitBackEnd1();
    gameInfo.variant = StringToVariant(appData.variant);
    InitPosition(FALSE);
    ChooseBoardSize(&clockPx, &coordPx, &fontPx);
    initialSquareSize = squareSize;
    if (BOARD_WIDTH != 8) { /* keep the width the same */
        squareSize = (squareSize * 8 + BOARD_WIDTH / 2) / BOARD_WIDTH;
        lineGap = default_line_gap(squareSize);
    }
    defaultLineGap = lineGap;
    if (appData.overrideLineGap >= 0) lineGap = appData.overrideLineGap;
    InitializeFonts((2 * clockPx + 1) / 3, coordPx, fontPx);
    MakeColors();
    ParseIcsTextColors();
    layoutName = "normalLayout";
    appData.logoSize = 0;
    appData.showButtonBar = TRUE; /* shown in the toolbar */
    wpMain.width = -1;
    optList = BoardPopUp(squareSize, lineGap, NULL);
    InitDrawingHandle(optList + W_BOARD);
    currBoard = &optList[W_BOARD];
    InitMenuMarkers();
    CreateAnyPieces(1);
    CreateGrid();
    if (appData.animate || appData.animateDragging) CreateAnimVars();
    if (wpMoveHistory.visible) HistoryPopUp();
    if (wpEvalGraph.visible) EvalGraphPopUp();
    if (wpEngineOutput.visible) EngineOutputPopUp();
    /* An app opened from the Finder has no terminal, so show the server console. */
    if (appData.icsActive) ChatProc();
    gameInfo.boardWidth = 0; /* makes InitPosition() call InitDrawingSizes() */
    InitPosition(TRUE);
    InitBackEnd2();
    if (errorExitStatus == -1) {
        if (appData.icsActive && appData.icsInputBox) ICSInputBoxPopUp();
        /* Handled on the run loop: AppKit cannot be called from a signal handler. */
        OnSignal(SIGINT, ^{ ExitEvent(0); });
        OnSignal(SIGTERM, ^{ ExitEvent(0); });
        if (*appData.cmailGameName) {
            OnSignal(SIGUSR1, ^{
                int dummy = 0, error;
                OutputToProcess(cmailPR, (char *)&dummy, sizeof dummy, &error);
            });
        }
    }
    launched = YES;
    XBScheduleBoardResize();
    if (pendingFile) OpenFile(pendingFile);
}

int main(int argc, char ** argv) {
    @autoreleasepool {
        NSFileManager * files = NSFileManager.defaultManager;
        NSString * resources = NSBundle.mainBundle.resourcePath;
        NSString * support = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/XBoard Glass"];
        [files createDirectoryAtPath:support withIntermediateDirectories:YES attributes:nil error:NULL];

        srandom((unsigned int)time(NULL));
        setbuf(stdout, NULL);
        setbuf(stderr, NULL);
        debugFP = stderr;
        /* A write to an engine or server that has gone away must fail, not kill us. */
        signal(SIGPIPE, SIG_IGN);

        /* Finder gives a bare PATH; engines and polyglot usually come from Homebrew. */
        NSString * path = @(getenv("PATH") ?: "/usr/bin:/bin:/usr/sbin:/sbin");
        setenv("PATH", [path stringByAppendingString:@":/opt/homebrew/bin:/usr/local/bin:/opt/local/bin"].UTF8String, 1);

        snprintf(masterSettings, MSG_SIZ, "%s/etc/xboard.conf", resources.fileSystemRepresentation);
        snprintf(dataDir, MSG_SIZ, "%s/share/xboard", resources.fileSystemRepresentation);
        snprintf(manDir, MSG_SIZ, "%s/share/man", resources.fileSystemRepresentation);
        snprintf(svgDir, MSG_SIZ, "%s/svg", dataDir);

        /* Relative file names (tournaments, saved games) go to a folder we can write. */
        if ((chessDir = getenv("CHESSDIR")) == NULL) {
            static char dir[MSG_SIZ];
            getcwd(dir, MSG_SIZ);
            if (!strcmp(dir, "/")) {
                chdir(support.fileSystemRepresentation);
                getcwd(dir, MSG_SIZ);
            }
            chessDir = dir;
        } else if (chdir(chessDir)) {
            perror(chessDir);
            return 1;
        }

        programName = "XBoard";
        /* AppKit must not take option values on the command line for files to open. */
        [NSUserDefaults.standardUserDefaults registerDefaults:@{@"NSTreatUnknownArgumentsAsOpen" : @"NO",
            /* The windows are rebuilt by XBoard, so there is nothing for AppKit to
               restore, and no reason to ask after an unexpected quit. */
            @"ApplePersistenceIgnoreState" : @YES}];
        [NSApplication sharedApplication];
        app = [[XBApp alloc] init];
        NSApp.delegate = app;
        NSApp.activationPolicy = NSApplicationActivationPolicyRegular;

        /* Xcode and Launch Services pass private options; keep them from XBoard. */
        char ** args = calloc(argc + 1, sizeof *args);
        int count = 0;
        for (int i = 0; i < argc; i++) {
            if (i && (!strncmp(argv[i], "-psn_", 5) || !strncmp(argv[i], "-NS", 3) || !strncmp(argv[i], "-Apple", 6))) {
                if (strncmp(argv[i], "-psn_", 5)) i++;
                continue;
            }
            args[count++] = argv[i];
        }
        XBParseArguments(count, args);

        if (appData.debugMode && appData.nameOfDebugFile && strcmp(appData.nameOfDebugFile, "stderr")) {
            if ((debugFP = fopen(appData.nameOfDebugFile, "w")) == NULL) {
                fprintf(stderr, "Failed to open file '%s'\n", appData.nameOfDebugFile);
                debugFP = stderr;
            } else {
                setbuf(debugFP, NULL);
            }
        }

        int n = (int)strlen(NSTemporaryDirectory().fileSystemRepresentation) + 40;
        gameCopyFilename = malloc(n);
        gamePasteFilename = malloc(n);
        snprintf(gameCopyFilename, n, "%s/xboard%05uc.pgn", NSTemporaryDirectory().fileSystemRepresentation, getpid());
        snprintf(gamePasteFilename, n, "%s/xboard%05up.pgn", NSTemporaryDirectory().fileSystemRepresentation, getpid());

        /* -sysOpen comes from the command line or a settings file: use it as a format only if its one conversion is %s */
        char * pct = appData.sysOpen ? strchr(appData.sysOpen, '%') : NULL;
        if (pct && pct[1] == 's' && !strchr(pct + 2, '%')) {
            char expanded[MSG_SIZ];
            snprintf(expanded, MSG_SIZ, appData.sysOpen, dataDir);
            free_then_strdup(&appData.sysOpen, expanded);
        }
        char ** strings[] = {&appData.firstInitString, &appData.secondInitString, &appData.firstComputerString,
                             &appData.secondComputerString};
        for (int i = 0; i < 4; i++) {
            /* expanding escapes never lengthens a string, so a buffer of the same size always fits */
            char * expanded = malloc(strlen(*strings[i]) + 1);
            EscapeExpand(expanded, *strings[i]);
            *strings[i] = expanded;
        }

        NSTimer * start = [NSTimer timerWithTimeInterval:0 repeats:NO block:^(NSTimer * t) { StartXBoard(); }];
        [NSRunLoop.mainRunLoop addTimer:start forMode:NSDefaultRunLoopMode];
        [NSApp activate];
        [NSApp run];
    }
    return 0;
}
