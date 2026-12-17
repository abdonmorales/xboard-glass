/*
 * The Cocoa implementation of XBoard's generic dialogs: every window of the
 * program, the board window included, is described by an array of Option
 * records that GenericPopUp() turns into standard AppKit controls, so the
 * system gives them the Liquid Glass appearance.
 */
#import "XBCocoa.h"

Option * dialogOptions[NrOfDialogs];
NSWindow * XBWindows[NrOfDialogs];
GtkWidget * shells[NrOfDialogs];
int dialogError;
int messedUp;
int XBShift, XBControl;

static DialogClass parents[NrOfDialogs];
static Option * currentOption;
static Option * icsBox;
static NSMutableArray * retained[NrOfDialogs]; /* widgets referenced by Option.handle */
static WindowPlacement * placements[NrOfDialogs] = {/* order of the DialogClass enum */
    NULL, &wpComment, &wpTags, &wpTextMenu, NULL, &wpConsole, &wpDualBoard, &wpMoveHistory,
    &wpGameList, &wpEngineOutput, &wpEvalGraph, NULL, NULL, NULL, NULL, &wpMain};

NSString * XBString(const char * s) {
    if (!s) return @"";
    NSString * string = [NSString stringWithUTF8String:s];
    return string ?: [NSString stringWithCString:s encoding:NSISOLatin1StringEncoding] ?: @"";
}

/* XBoard marks menu mnemonics with "_". */
static NSString * Title(const char * s) {
    return [XBString(s) stringByReplacingOccurrencesOfString:@"_" withString:@""];
}

static void * Keep(DialogClass dlg, id object) {
    if (!retained[dlg]) retained[dlg] = [NSMutableArray array];
    [retained[dlg] addObject:object];
    return (__bridge void *)object;
}

static id Widget(Option * opt) { return (__bridge id)opt->handle; }

static void ModifiersFrom(NSEvent * event) {
    XBShift = (event.modifierFlags & NSEventModifierFlagShift) != 0;
    XBControl = (event.modifierFlags & (NSEventModifierFlagControl | NSEventModifierFlagCommand)) != 0;
}

int ShiftKeys(void) { return 3 * (XBShift != 0) + 0xc * (XBControl != 0); }

NSWindow * XBFrontWindow(void) {
    NSWindow * w = NSApp.keyWindow ?: XBWindows[BoardWindow];
    while (w.attachedSheet) w = w.attachedSheet;
    return w;
}

/* ------------------------------------------------------------------ text */

@interface XBTextView : NSTextView
@property(nonatomic) Option * option;
@end

@implementation XBTextView
/* Passes a click or drag on a memo pane to XBoard, with the character index. */
- (BOOL)report:(NSEvent *)event button:(int)button {
    Option * memo = self.option;
    if (!memo || !memo->choice) return NO;
    ModifiersFrom(event);
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    NSString * all = self.string;
    int index = 0;
    const char * value = all.UTF8String;
    if (memo->value == 250 && self.selectedRange.length) { /* console and chat: selected text */
        value = [all substringWithRange:self.selectedRange].UTF8String;
        index = -1;
    } else {
        NSUInteger i = [self characterIndexForInsertionAtPoint:p];
        index = (int)strlen([all substringToIndex:MIN(i, all.length)].UTF8String);
        /* Releases and motion past the end still end a preview. */
        if (button > 0 && (size_t)index == strlen(value)) return NO;
    }
    return ((MemoCallback *)(void *)memo->choice)(memo, button, p.x, p.y, (char *)value, index) != 0;
}
- (void)mouseDown:(NSEvent *)event {
    if (self.option && self.option->value != 250 && [self report:event button:1]) return;
    [super mouseDown:event]; /* returns when the button is released */
    [self report:event button:self.option && self.option->value == 250 ? 1 : -1];
}
- (void)rightMouseDown:(NSEvent *)event {
    if (![self report:event button:3]) [super rightMouseDown:event];
}
- (void)rightMouseDragged:(NSEvent *)event {
    if (![self report:event button:0]) [super rightMouseDragged:event];
}
- (void)rightMouseUp:(NSEvent *)event {
    if (![self report:event button:-3]) [super rightMouseUp:event];
}
- (void)mouseMoved:(NSEvent *)event {
    [super mouseMoved:event];
    if (self.option && self.option->value != 250) [self report:event button:0];
}
@end

/* A label that XBoard wants to hear clicks on (the clocks). */
@interface XBLabel : NSTextField
@property(nonatomic) Option * option;
@end
@implementation XBLabel
- (void)mouseDown:(NSEvent *)event {
    Option * o = self.option;
    if (o && o->target) {
        ModifiersFrom(event);
        ((ButtonCallback *)o->target)(o->value);
    }
}
- (void)rightMouseDown:(NSEvent *)event {
    Option * o = self.option;
    if (o && o->target) {
        ModifiersFrom(event);
        ((ButtonCallback *)o->target)(-o->value);
    }
}
@end

/* ----------------------------------------------------------------- graphs */

/* What VoiceOver sees: one button for each square, and each holdings slot. */
@interface XBSquare : NSAccessibilityElement
@property(nonatomic) NSPoint pixel; /* centre of the square on the board's canvas */
@property(nonatomic, weak) XBGraphView * board;
@end

@interface XBGraphView (Squares)
- (void)press:(XBSquare *)square;
@end

@implementation XBSquare
- (BOOL)accessibilityPerformPress {
    [self.board press:self];
    return YES;
}
@end

static NSString * PieceName(ChessSquare piece) {
    BOOL white = piece < BlackPawn;
    ChessSquare p = white ? piece : (ChessSquare)(piece - BlackPawn);
    NSString * name = p == WhitePawn ? @"pawn" : p == WhiteKnight ? @"knight" : p == WhiteBishop ? @"bishop"
        : p == WhiteRook ? @"rook" : p == WhiteQueen ? @"queen" : p == WhiteKing ? @"king"
        : [NSString stringWithFormat:@"piece %c", toupper(PieceToChar(piece))]; /* variant pieces */
    return [NSString stringWithFormat:@"%@ %@", white ? @"white" : @"black", name];
}

@implementation XBGraphView {
    NSMutableArray<XBSquare *> * squares;
    NSTrackingArea * tracking;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }

- (BOOL)isMainBoard { return self.dialog == BoardWindow && self.option == &mainOptions[W_BOARD]; }
/* The second board shows a bughouse partner's game. */
- (BOOL)isBoard { return self.isMainBoard || (self.dialog == DummyDlg && self.option == &dualOptions[3]); }

- (BOOL)isAccessibilityElement { return !self.isBoard; }
- (NSAccessibilityRole)accessibilityRole {
    return self.isBoard ? NSAccessibilityGroupRole : NSAccessibilityImageRole;
}
- (NSString *)accessibilityLabel {
    return self.isMainBoard ? @"Chess board" : self.isBoard ? @"Partner's board" : super.accessibilityLabel;
}

/* The element is reused while the board keeps its shape, so VoiceOver stays put. */
- (NSArray *)accessibilityChildren {
    if (!self.isBoard || !self.window || squareSize <= 0) return super.accessibilityChildren;
    int partner = !self.isMainBoard;
    BOOL flipped = partner ? !flipView : flipView;
    Board * board = partner ? &partnerBoard : &boards[currentMove];
    if (partner && !partnerBoardValid) return @[];
    NSRect image = self.imageRect;
    CGFloat k = image.size.width / cairo_image_surface_get_width((cairo_surface_t *)self.option->choice);
    if (!squares) squares = [NSMutableArray array];
    NSUInteger used = 0;
    /* In reading order: top row first, as on screen. */
    for (int row = 0; row < BOARD_HEIGHT; row++) {
        for (int column = 0; column < BOARD_WIDTH; column++) {
            int r = flipped ? row : BOARD_HEIGHT - 1 - row;
            int f = flipped ? BOARD_WIDTH - 1 - column : column;
            ChessSquare piece = (*board)[r][f];
            NSString * label;
            if (f >= BOARD_LEFT && f < BOARD_RGHT) {
                label = [NSString stringWithFormat:@"%c%d, %@", 'a' + f - BOARD_LEFT, r + ONE - '0',
                         piece == EmptySquare ? @"empty" : PieceName(piece)];
            } else {
                /* Holdings: a column of pieces next to a column of counts. */
                int count = f == 0 ? (int)(*board)[r][1] : f == BOARD_WIDTH - 1 ? (int)(*board)[r][BOARD_WIDTH - 2] : 0;
                if (count <= 0 || piece == EmptySquare) continue;
                label = [NSString stringWithFormat:@"in hand, %@, %d", PieceName(piece), count];
            }
            if (used == squares.count) {
                XBSquare * square = [[XBSquare alloc] init];
                square.accessibilityRole = NSAccessibilityButtonRole;
                square.accessibilityParent = self;
                square.accessibilityEnabled = YES;
                square.board = self;
                [squares addObject:square];
            }
            XBSquare * square = squares[used++];
            square.accessibilityLabel = label;
            square.pixel = NSMakePoint(lineGap + column * (squareSize + lineGap) + squareSize / 2,
                                       lineGap + row * (squareSize + lineGap) + squareSize / 2);
            NSRect r2 = NSMakeRect(image.origin.x + (square.pixel.x - squareSize / 2) * k,
                                   image.origin.y + (square.pixel.y - squareSize / 2) * k,
                                   squareSize * k, squareSize * k);
            square.accessibilityFrame = [self.window convertRectToScreen:[self convertRect:r2 toView:nil]];
        }
    }
    return [squares subarrayWithRange:NSMakeRange(0, used)];
}

/* VoiceOver's "press" is a click in the middle of the square. */
- (void)press:(XBSquare *)square {
    if (!self.isMainBoard || self.window.attachedSheet) return;
    XBShift = XBControl = 0;
    [self send:1 x:square.pixel.x y:square.pixel.y];
    [self send:-1 x:square.pixel.x y:square.pixel.y];
    NSAccessibilityPostNotification(self, NSAccessibilityLayoutChangedNotification);
}

/* Boards are drawn in device pixels so that pieces stay sharp. */
- (CGFloat)pixels { return self.isBoard ? self.window.backingScaleFactor ?: 2 : 1; }

- (NSRect)imageRect {
    Option * o = self.option;
    if (!o || !o->choice) return self.bounds;
    cairo_surface_t * s = (cairo_surface_t *)o->choice;
    double sx = 1, sy = 1;
    cairo_surface_get_device_scale(s, &sx, &sy);
    CGFloat w = cairo_image_surface_get_width(s) / sx, h = cairo_image_surface_get_height(s) / sy;
    if (!self.isBoard) return NSMakeRect(0, 0, w, h);
    CGFloat fit = MIN(self.bounds.size.width / w, self.bounds.size.height / h);
    return NSMakeRect((self.bounds.size.width - w * fit) / 2, (self.bounds.size.height - h * fit) / 2,
                      w * fit, h * fit);
}

- (void)drawRect:(NSRect)dirty {
    Option * o = self.option;
    if (!o || !o->choice) return;
    cairo_surface_t * s = (cairo_surface_t *)o->choice;
    cairo_surface_flush(s);
    int w = cairo_image_surface_get_width(s), h = cairo_image_surface_get_height(s);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef bitmap = CGBitmapContextCreate(cairo_image_surface_get_data(s), w, h, 8,
        cairo_image_surface_get_stride(s), space, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Host);
    CGColorSpaceRelease(space);
    if (!bitmap) return;
    CGImageRef image = CGBitmapContextCreateImage(bitmap);
    CGContextRelease(bitmap);
    [[[NSImage alloc] initWithCGImage:image size:NSMakeSize(w, h)]
        drawInRect:self.imageRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver
          fraction:1 respectFlipped:YES hints:nil];
    CGImageRelease(image);
}

- (void)setFrameSize:(NSSize)size {
    NSSize old = self.frame.size;
    [super setFrameSize:size];
    if (NSEqualSizes(old, size) || size.width < 8 || size.height < 8) return;
    Option * o = self.option;
    if (self.isBoard) {
        if (self.isMainBoard) XBBoardViewDidResize(self);
    } else if (o && o->target) {
        /* Give the drawing code a new canvas of the view's size. */
        CGFloat scale = self.window.backingScaleFactor ?: 2;
        o->max = size.width;
        o->value = size.height;
        if (o->choice) cairo_surface_destroy((cairo_surface_t *)o->choice);
        cairo_surface_t * s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, o->max * scale, o->value * scale);
        cairo_surface_set_device_scale(s, scale, scale);
        o->choice = (char **)s;
        [self send:10 x:o->max y:o->value];
        self.needsDisplay = YES;
    }
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (tracking) [self removeTrackingArea:tracking];
    tracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseMoved | NSTrackingActiveAlways | NSTrackingInVisibleRect owner:self userInfo:nil];
    [self addTrackingArea:tracking];
}

- (void)send:(int)button x:(int)x y:(int)y {
    Option * o = self.option;
    if (!o || !o->target) return;
    Option * popup = ((PointerCallback *)o->target)(button, x, y);
    if (popup) [self popUp:popup];
}

- (void)forward:(NSEvent *)event button:(int)button {
    if (button) ModifiersFrom(event);
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    if (self.isBoard) {
        NSRect r = self.imageRect;
        if (r.size.width <= 0) return;
        CGFloat k = cairo_image_surface_get_width((cairo_surface_t *)self.option->choice) / r.size.width;
        p = NSMakePoint((p.x - r.origin.x) * k, (p.y - r.origin.y) * k);
    }
    [self send:button x:p.x y:p.y];
}

/* The piece and drop menus that appear on the board. */
- (void)popUp:(Option *)list {
    if (list->type != PopUp || !list->choice) return;
    NSMenu * menu = [[NSMenu alloc] init];
    char ** names = list->choice;
    for (int i = 0; names[i]; i++) {
        if (!strcmp(names[i], "----")) {
            [menu addItem:NSMenuItem.separatorItem];
        } else {
            NSMenuItem * item = [menu addItemWithTitle:Title(names[i]) action:@selector(choose:) keyEquivalent:@""];
            item.target = self;
            item.tag = i;
            item.representedObject = [NSValue valueWithPointer:list];
        }
    }
    [menu popUpMenuPositioningItem:nil atLocation:[self convertPoint:self.window.mouseLocationOutsideOfEventStream
        fromView:nil] inView:self];
}
- (void)choose:(NSMenuItem *)item {
    Option * list = [item.representedObject pointerValue];
    int n = (int)(list - mainOptions);
    values[n] = (int)item.tag;
    ((ButtonCallback *)list->target)(n);
}

- (void)mouseDown:(NSEvent *)e {
    [self.window makeFirstResponder:self];
    [self forward:e button:(e.modifierFlags & NSEventModifierFlagControl) ? 3 : 1];
}
- (void)mouseUp:(NSEvent *)e { [self forward:e button:(e.modifierFlags & NSEventModifierFlagControl) ? -3 : -1]; }
- (void)mouseDragged:(NSEvent *)e { [self forward:e button:0]; }
- (void)mouseMoved:(NSEvent *)e { [self forward:e button:0]; }
- (void)rightMouseDown:(NSEvent *)e { [self forward:e button:3]; }
- (void)rightMouseUp:(NSEvent *)e { [self forward:e button:-3]; }
- (void)rightMouseDragged:(NSEvent *)e { [self forward:e button:0]; }
- (void)otherMouseDown:(NSEvent *)e { [self forward:e button:2]; }
- (void)otherMouseUp:(NSEvent *)e { [self forward:e button:-2]; }
- (void)scrollWheel:(NSEvent *)e {
    static CGFloat sum;
    sum += e.hasPreciseScrollingDeltas ? e.scrollingDeltaY / 30 : e.scrollingDeltaY;
    if (fabs(sum) >= 1) {
        [self forward:e button:sum > 0 ? 4 : 5];
        sum = 0;
    }
}
/* Typing on the board opens the move type-in box, as in XBoard. */
- (void)keyDown:(NSEvent *)e {
    NSString * s = e.characters;
    if (self.isBoard && s.length == 1 && !self.window.attachedSheet) {
        unichar c = [s characterAtIndex:0];
        if (c == NSHomeFunctionKey || c == NSEndFunctionKey) {
            MenuItem * item = MenuNameToItem(c == NSHomeFunctionKey ? "Edit.Revert" : "Edit.TruncateGame");
            if (item && item->proc) item->proc();
            return;
        }
    }
    if (self.isBoard && s.length == 1 && !(e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl))) {
        unichar c = [s characterAtIndex:0];
        if (c > 32 && c < 127) {
            char buf[2] = {(char)c, 0};
            ConsoleAutoPopUp(buf);
            return;
        }
    }
    [super keyDown:e];
}
@end

void gtk_widget_queue_draw_area(GtkWidget * widget, int x, int y, int w, int h) {
    XBGraphView * view = (__bridge XBGraphView *)(void *)widget;
    view.needsDisplay = YES;
}

static void AnnounceMove(void) {
    static int announced;
    if (currentMove == announced) return;
    BOOL forward = currentMove > announced;
    announced = currentMove;
    if (!NSWorkspace.sharedWorkspace.voiceOverEnabled) return;
    /* The squares' names have changed. */
    if (mainOptions[W_BOARD].handle) {
        NSAccessibilityPostNotification(Widget(&mainOptions[W_BOARD]), NSAccessibilityLayoutChangedNotification);
    }
    /* Speak only a move just played: not a step back, and not the start of a
       game, where the previous entry may be left from another one. */
    if (!forward || currentMove <= backwardMostMove || !parseList[currentMove - 1][0]) return;
    NSString * text = [NSString stringWithFormat:@"%@ %@", currentMove % 2 ? @"White" : @"Black",
                       XBString(parseList[currentMove - 1])];
    NSAccessibilityPostNotificationWithUserInfo(NSApp.mainWindow ?: XBWindows[BoardWindow],
        NSAccessibilityAnnouncementRequestedNotification,
        @{NSAccessibilityAnnouncementKey : text, NSAccessibilityPriorityKey : @(NSAccessibilityPriorityHigh)});
}

void GraphExpose(Option * opt, int x, int y, int w, int h) {
    if (opt == &mainOptions[W_BOARD]) AnnounceMove();
    if (opt && opt->handle) [(NSView *)Widget(opt) setNeedsDisplay:YES];
}

/* ------------------------------------------------------ controls, lists */

@interface XBController : NSObject <NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSWindowDelegate>
@property(nonatomic) DialogClass dialog;
@property(nonatomic) NSInteger kind; /* AddHandler number, or -1 */
@end

static XBController * controllers[NrOfDialogs];

/* Buttons and pop-ups carry their dialog in the high bits of the tag. */
#define TAG(dlg, i) (((dlg) << 16) | (i))

static void Pressed(DialogClass dlg, int n) {
    DialogClass d = dlg;
    currentOption = dialogOptions[d];
    if (n == 30000) {
        PopDown(d);
    } else if (n == 30001) {
        if (GenericReadout(currentOption, -1)) PopDown(d);
    } else if (currentCps) {
        if (currentOption[n].type == SaveButton) GenericReadout(currentOption, -1);
        if (n == 0) {
            SaveEngineSettings(currentCps == &second);
            PopDown(d);
        } else {
            char buf[MSG_SIZ];
            snprintf(buf, MSG_SIZ, "option %s\n", currentOption[n].name);
            SendToProgram(buf, currentCps);
        }
    } else {
        ((ButtonCallback *)currentOption[n].target)(n);
    }
}

static void Accept(DialogClass dlg) {
    currentOption = dialogOptions[dlg];
    if (dialogError && dlg != FatalDlg) return;
    if (GenericReadout(currentOption, -1)) PopDown(dlg);
}

static void Cancel(DialogClass dlg) {
    currentOption = dialogOptions[dlg];
    if (dlg == BoardWindow) ExitEvent(0);
    else if (dlg == FatalDlg) ErrorOK(1);
    else PopDown(dlg);
}

static void Browse_(Option * opt);

@implementation XBController
- (void)button:(NSButton *)sender { Pressed(sender.tag >> 16, sender.tag & 0xffff); }
- (void)ok:(NSButton *)sender { Accept(self.dialog); }
- (void)cancel:(id)sender { Cancel(self.dialog); }
- (void)browse:(NSButton *)sender { Browse_(dialogOptions[sender.tag >> 16] + (sender.tag & 0xffff)); }

- (void)combo:(NSPopUpButton *)sender {
    DialogClass d = sender.tag >> 16;
    int i = sender.tag & 0xffff;
    Option * opt = dialogOptions[d];
    values[i] = (int)sender.indexOfSelectedItem;
    if ((opt[i].type == Graph || (opt[i].min & COMBO_CALLBACK)) && (!currentCps || shellUp[BrowserDlg])) {
        ((ButtonCallback *)opt[i].target)(i);
    }
}

- (void)color:(NSColorWell *)well {
    Option * opt = dialogOptions[well.tag >> 16] + (well.tag & 0xffff);
    NSColor * c = [well.color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    char buf[16];
    snprintf(buf, sizeof buf, "#%02x%02x%02x", (int)(c.redComponent * 255 + .5),
             (int)(c.greenComponent * 255 + .5), (int)(c.blueComponent * 255 + .5));
    SetWidgetText(opt, buf, TransientDlg);
}

- (void)stepper:(NSStepper *)stepper {
    Option * opt = dialogOptions[stepper.tag >> 16] + (stepper.tag & 0xffff);
    ((NSTextField *)Widget(opt)).stringValue = [NSString stringWithFormat:@"%d", stepper.intValue];
}

/* Return and Escape in a single-line field. */
- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
    DialogClass d = control.tag >> 16;
    Option * opt = dialogOptions[d] + (control.tag & 0xffff);
    ModifiersFrom(NSApp.currentEvent);
    BOOL isReturn = command == @selector(insertNewline:), escape = command == @selector(cancelOperation:);
    BOOL up = command == @selector(moveUp:), down = command == @selector(moveDown:);
    if (opt == icsBox) {
        if (!isReturn && !up && !down) return NO;
        IcsKey(isReturn ? 0 : up ? 1 : -1);
        return YES;
    }
    if (self.kind == 4 && isReturn) { /* game list filter */
        SetFilter();
        return YES;
    }
    if (up || down) { IcsHist(up ? 1 : -1, opt, d); return YES; }
    if (command == @selector(insertTab:) && d == ChatDlg) { IcsHist(10, opt, d); return YES; }
    if (isReturn) { Accept(d); return YES; }
    if (escape) {
        if (!IcsHist(33, opt, d)) PopDown(d);
        return YES;
    }
    return NO;
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table {
    char ** data = (char **)dialogOptions[table.tag >> 16][table.tag & 0xffff].target;
    NSInteger n = 0;
    while (data && data[n]) n++;
    return n;
}
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    char ** data = (char **)dialogOptions[table.tag >> 16][table.tag & 0xffff].target;
    NSTextField * field = [table makeViewWithIdentifier:@"row" owner:nil];
    if (!field) {
        field = [NSTextField labelWithString:@""];
        field.identifier = @"row";
        field.lineBreakMode = NSLineBreakByTruncatingTail;
    }
    field.stringValue = XBString(data[row]);
    return field;
}
- (void)doubleClick:(NSTableView *)table {
    DialogClass d = table.tag >> 16;
    int n = table.tag & 0xffff;
    if (table.clickedRow < 0) return;
    if (d == GameListDlg) {
        GameListClicks(0);
    } else {
        Option * opt = dialogOptions[d] + n;
        if (opt->textValue) ((ListBoxCallback *)(void *)opt->textValue)(n, (int)table.selectedRow);
    }
}

- (BOOL)windowShouldClose:(NSWindow *)window {
    Cancel(self.dialog);
    return NO;
}
/* Square frames are in screen coordinates. */
- (void)windowDidMove:(NSNotification *)n {
    if (self.dialog != BoardWindow || !NSWorkspace.sharedWorkspace.voiceOverEnabled) return;
    if (mainOptions[W_BOARD].handle) {
        NSAccessibilityPostNotification(Widget(&mainOptions[W_BOARD]), NSAccessibilityLayoutChangedNotification);
    }
}
- (void)windowDidResize:(NSNotification *)n {
    if (self.dialog != BoardWindow) return;
    NSRect f = XBWindows[BoardWindow].frame;
    wpMain.width = f.size.width;
    wpMain.height = f.size.height;
}
@end

/* The game list is browsed with the arrow keys. */
@interface XBTableView : NSTableView
@end
@implementation XBTableView
- (void)keyDown:(NSEvent *)e {
    if ((self.tag >> 16) == GameListDlg && e.characters.length) {
        int ctrl = (e.modifierFlags & NSEventModifierFlagControl) != 0, move;
        switch ([e.characters characterAtIndex:0]) {
            case NSUpArrowFunctionKey: move = -1 - 2 * ctrl; break;
            case NSDownArrowFunctionKey: move = 1 + 2 * ctrl; break;
            case NSLeftArrowFunctionKey: move = -1; break;
            case NSRightArrowFunctionKey: move = 1; break;
            case NSPageUpFunctionKey: move = -4; break;
            case NSPageDownFunctionKey: move = 4; break;
            case NSHomeFunctionKey: move = -2; break;
            case NSEndFunctionKey: move = 2; break;
            case '\r': move = 0; break;
            default: [super keyDown:e]; return;
        }
        GameListClicks(move);
        return;
    }
    [super keyDown:e];
}
@end

void AddHandler(Option * opt, DialogClass dlg, int nr) {
    if (nr == 3) icsBox = opt;
    if (nr == 4) controllers[dlg].kind = 4;
}

/* --------------------------------------------------------- widget values */

void GetWidgetText(Option * opt, char ** buf) {
    static char number[32];
    switch (opt->type) {
        case Fractional:
        case FileName:
        case PathName:
        case TextBox: {
            id w = Widget(opt);
            NSString * s = [w isKindOfClass:NSTextView.class] ? ((NSTextView *)w).string : ((NSTextField *)w).stringValue;
            *buf = (char *)s.UTF8String;
            break;
        }
        case Spin:
            snprintf(number, sizeof number, "%d", ((NSTextField *)Widget(opt)).intValue);
            *buf = number;
            break;
        default:
            *buf = NULL;
    }
}

void SetWidgetText(Option * opt, char * buf, int n) {
    id w = opt->handle ? Widget(opt) : nil;
    if (opt->type == Spin) {
        NSTextField * f = w;
        f.enabled = strcmp(buf, "Unused") != 0;
        if (f.enabled) f.stringValue = [NSString stringWithFormat:@"%d", atoi(buf)];
    } else if ([w isKindOfClass:NSTextView.class]) {
        ((NSTextView *)w).string = XBString(buf);
    } else if ([w isKindOfClass:NSTextField.class]) {
        ((NSTextField *)w).stringValue = XBString(buf);
    }
}

void GetWidgetState(Option * opt, int * state) { *state = ((NSButton *)Widget(opt)).state == NSControlStateValueOn; }
void SetWidgetState(Option * opt, int state) {
    ((NSButton *)Widget(opt)).state = state ? NSControlStateValueOn : NSControlStateValueOff;
}

void SetWidgetLabel(Option * opt, char * buf) {
    if (!opt->handle) return;
    id w = Widget(opt);
    if ([w isKindOfClass:NSButton.class]) ((NSButton *)w).title = XBString(buf);
    else ((NSTextField *)w).stringValue = XBString(buf);
}

void SetComboChoice(Option * opt, int n) { [(NSPopUpButton *)Widget(opt) selectItemAtIndex:n]; }
void SetDialogTitle(DialogClass dlg, char * title) { XBWindows[dlg].title = XBString(title); }
void WidgetEcho(Option * opt, int n) {}

void LoadListBox(Option * opt, char * emptyText, int n1, int n2) {
    if (opt->handle) [(NSTableView *)Widget(opt) reloadData];
}
static void Highlight(Option * opt, int index, BOOL scroll) {
    NSTableView * t = Widget(opt);
    if (index < 0 || index >= t.numberOfRows) return;
    [t selectRowIndexes:[NSIndexSet indexSetWithIndex:index] byExtendingSelection:NO];
    if (scroll) [t scrollRowToVisible:index];
}
void HighlightListBoxItem(Option * opt, int index) { Highlight(opt, index, NO); }
void HighlightWithScroll(Option * opt, int sel, int max) { Highlight(opt, sel, YES); }
int SelectedListBoxItem(Option * opt) { return (int)((NSTableView *)Widget(opt)).selectedRow; }

/* XBoard counts characters in bytes; NSTextView in UTF-16 units. */
static NSUInteger CharacterIndex(NSString * s, int bytes) {
    const char * u = s.UTF8String;
    int n = (int)strlen(u);
    if (bytes < 0 || bytes >= n) return s.length;
    while (bytes > 0 && (u[bytes] & 0xc0) == 0x80) bytes--;
    NSString * head = [[NSString alloc] initWithBytes:u length:bytes encoding:NSUTF8StringEncoding];
    return head ? head.length : s.length;
}

void HighlightText(Option * opt, int from, int to, Boolean highlight) {
    NSTextView * t = Widget(opt);
    NSUInteger a = CharacterIndex(t.string, from), b = CharacterIndex(t.string, to);
    if (b <= a) return;
    NSRange r = NSMakeRange(a, b - a);
    if (highlight) {
        [t.textStorage addAttribute:NSBackgroundColorAttributeName value:NSColor.selectedTextBackgroundColor range:r];
    } else {
        [t.textStorage removeAttribute:NSBackgroundColorAttributeName range:r];
    }
}

void ScrollToCursor(Option * opt, int pos) {
    NSTextView * t = Widget(opt);
    [t scrollRangeToVisible:NSMakeRange(CharacterIndex(t.string, pos), 0)];
}
void SetInsertPos(Option * opt, int pos) {
    if (opt->value > 80) {
        ScrollToCursor(opt, pos);
    } else {
        NSTextField * f = Widget(opt);
        f.currentEditor.selectedRange = NSMakeRange(MIN((NSUInteger)MAX(pos, 0), f.stringValue.length), 0);
    }
}
void CursorAtEnd(Option * opt) {
    id w = Widget(opt);
    if ([w isKindOfClass:NSTextField.class]) {
        NSText * editor = ((NSTextField *)w).currentEditor;
        editor.selectedRange = NSMakeRange(editor.string.length, 0);
    }
}

static NSFont * MemoFont(void) { return [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular]; }

static int InsertText(NSTextView * t, NSString * s, NSUInteger at, NSDictionary * attributes) {
    NSDictionary * a = attributes ?: @{NSFontAttributeName : t.font ?: MemoFont(),
                                       NSForegroundColorAttributeName : NSColor.textColor};
    [t.textStorage insertAttributedString:[[NSAttributedString alloc] initWithString:s attributes:a] atIndex:at];
    return (int)s.length;
}

int AppendText(Option * opt, char * s) {
    NSTextView * t = Widget(opt);
    int length = (int)strlen(t.string.UTF8String);
    InsertText(t, XBString(s), t.string.length, nil);
    return length;
}

/* Engine output inserts lines at a byte offset. */
void InsertIntoMemo(int which, char * text, int where) {
    char * p = strchr(text, '\r');
    if (p) *p = ' ';
    Option * opt = &engoutOptions[which ? 12 : 5];
    if (!opt->handle) return;
    NSTextView * t = Widget(opt);
    InsertText(t, XBString(text), CharacterIndex(t.string, where), nil);
    if (where < highTextStart[which]) {
        int len = (int)strlen(text);
        highTextStart[which] += len;
        highTextEnd[which] += len;
    }
}

static char ** colorNames;
static int colorFG, colorBG = 7, colorAttr;
static NSColor * consoleBackground;

static NSColor * NamedColor(const char * name) {
    if (!name) return nil;
    if (name[0] == '#' && strlen(name) >= 7) {
        unsigned int v = (unsigned int)strtoul(name + 1, NULL, 16);
        return [NSColor colorWithSRGBRed:(v >> 16 & 255) / 255. green:(v >> 8 & 255) / 255. blue:(v & 255) / 255. alpha:1];
    }
    NSDictionary * map = @{@"black" : NSColor.blackColor, @"red" : NSColor.systemRedColor,
        @"green" : NSColor.systemGreenColor, @"yellow" : NSColor.systemYellowColor, @"blue" : NSColor.systemBlueColor,
        @"magenta" : NSColor.magentaColor, @"cyan" : NSColor.cyanColor, @"white" : NSColor.whiteColor};
    return map[XBString(name)];
}

void SetTextColor(char ** cnames, int fg, int bg, int attr) {
    colorNames = cnames;
    colorFG = fg < 0 ? 0 : fg;
    colorBG = bg < 0 ? 7 : bg;
    colorAttr = attr;
    if (attr == -2) {
        consoleBackground = NamedColor(cnames[colorBG & 7]);
        colorAttr = 0;
    }
}

void AppendColorized(Option * opt, char * s, int count) {
    if (!s || !opt->handle) return;
    NSTextView * t = Widget(opt);
    NSMutableDictionary * a = [NSMutableDictionary dictionary];
    a[NSFontAttributeName] = [NSFont monospacedSystemFontOfSize:12
        weight:colorAttr == 1 ? NSFontWeightBold : NSFontWeightRegular];
    a[NSForegroundColorAttributeName] = NSColor.textColor;
    if (colorNames) {
        /* ICS colors are chosen for a fixed background, so set both. */
        NSColor * fg = NamedColor(colorNames[colorFG & 7]), * bg = NamedColor(colorNames[colorBG & 7]);
        if (fg && bg) {
            a[NSForegroundColorAttributeName] = fg;
            a[NSBackgroundColorAttributeName] = bg;
            t.backgroundColor = consoleBackground ?: bg;
        }
    }
    NSString * text = count >= 0 ? [[NSString alloc] initWithBytes:s length:strnlen(s, count)
                                                          encoding:NSUTF8StringEncoding] : XBString(s);
    if (!text) { /* a Latin-1 server */
        text = [[NSString alloc] initWithBytes:s length:strnlen(s, count) encoding:NSISOLatin1StringEncoding];
    }
    InsertText(t, text ?: @"", t.string.length, a);
    [t scrollRangeToVisible:NSMakeRange(t.string.length, 0)];
}

void Show(Option * opt, int hide) {
    if (opt->handle) ((NSView *)Widget(opt)).hidden = hide;
}

void ResizeWindowControls(int mode) {
    if (engoutOptions[13].handle) ((NSView *)Widget(&engoutOptions[13])).hidden = !mode;
}

void SetColor(char * colorName, Option * box) {
    id w = box->handle ? Widget(box) : nil;
    NSColor * c = NamedColor(colorName);
    if ([w isKindOfClass:NSColorWell.class] && c) ((NSColorWell *)w).color = c;
}

void ApplyFont(Option * opt, char * font) {}

void FocusOnWidget(Option * opt, DialogClass dlg) {
    if (!opt->handle) return;
    NSView * w = Widget(opt);
    if (dlg) [XBWindows[dlg] makeKeyAndOrderFront:nil];
    [w.window makeFirstResponder:w];
}
void HardSetFocus(Option * opt, DialogClass dlg) { FocusOnWidget(opt, dlg); }
void BoardFocus(void) {
    if (mainOptions[W_BOARD].handle) [XBWindows[BoardWindow] makeFirstResponder:Widget(&mainOptions[W_BOARD])];
}
void UnCaret(void) {}
void SetIconName(DialogClass dlg, char * name) {}

void SendText(int n) {
    char * p = (char *)textOptions[n].choice;
    char * q = strstr(p, "$name");
    if (q) {
        NSString * name = [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString];
        if (!name.length) return;
        char buf[MSG_SIZ];
        snprintf(buf, MSG_SIZ, "%.*s%s%s", (int)(q - p), p, name.UTF8String, q + 5);
        SendString(buf);
    } else {
        SendString(p);
    }
}

/* ------------------------------------------------------------ the dialogs */

int DialogExists(DialogClass n) { return XBWindows[n] != nil; }
void RaiseWindow(DialogClass dlg) { [XBWindows[dlg] orderFront:nil]; }

static void RememberPlacement(DialogClass n) {
    if (!placements[n] || !XBWindows[n]) return;
    NSRect f = XBWindows[n].frame;
    placements[n]->x = f.origin.x;
    placements[n]->y = f.origin.y;
    placements[n]->width = f.size.width;
    placements[n]->height = f.size.height;
}
void GetPlacement(DialogClass dlg, WindowPlacement * wp) {
    if (shellUp[dlg] && placements[dlg] == wp) RememberPlacement(dlg);
}
void GetWindowCoords(void) {
    for (int n = 0; n < NrOfDialogs; n++) {
        if (shellUp[n] || n == BoardWindow) RememberPlacement(n);
    }
}

static void Hide(NSWindow * w) {
    if (w.sheetParent) [w.sheetParent endSheet:w];
    [w orderOut:nil];
}

int PopDown(DialogClass n) {
    if (!shellUp[n] || !XBWindows[n]) return 0;
    RememberPlacement(n);
    Hide(XBWindows[n]);
    shellUp[n]--;
    if (n == 0 || n >= PromoDlg) { /* transient: rebuilt next time */
        /* This may run inside the window's own button action. */
        NSWindow * window = XBWindows[n];
        XBController * controller = controllers[n];
        XBWindows[n] = nil;
        shells[n] = NULL;
        controllers[n] = nil;
        /* Its widgets may be read until the next event. */
        NSMutableArray * old = retained[n];
        retained[n] = nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            (void)old.count;
            (void)window.title;
            (void)controller.dialog;
        });
    }
    if (marked[n]) {
        MarkMenuItem(marked[n], FALSE);
        marked[n] = NULL;
    }
    if (!n) currentCps = NULL;
    currentOption = dialogOptions[TransientDlg];
    if (messedUp) Preview(0, NULL);
    messedUp = FALSE;
    return 1;
}

static NSStackView * Stack(NSUserInterfaceLayoutOrientation orientation, CGFloat spacing) {
    NSStackView * s = [NSStackView stackViewWithViews:@[]];
    s.orientation = orientation;
    s.spacing = spacing;
    s.alignment = orientation == NSUserInterfaceLayoutOrientationVertical ? NSLayoutAttributeLeading
                                                                          : NSLayoutAttributeCenterY;
    s.distribution = NSStackViewDistributionFill;
    s.translatesAutoresizingMaskIntoConstraints = NO;
    return s;
}

static void Stretch(NSView * view, NSView * to) {
    NSLayoutConstraint * c = [view.widthAnchor constraintEqualToAnchor:to.widthAnchor];
    c.priority = 750;
    c.active = YES;
}

static void Width(NSView * view, CGFloat w) {
    NSLayoutConstraint * c = [view.widthAnchor constraintGreaterThanOrEqualToConstant:w];
    c.priority = 700;
    c.active = YES;
}

static NSScrollView * Scrolled(NSView * document, CGFloat width, CGFloat height) {
    NSScrollView * scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSBezelBorder;
    scroll.documentView = document;
    Width(scroll, width);
    NSLayoutConstraint * h = [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:height];
    h.priority = 800;
    h.active = YES;
    [scroll setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    return scroll;
}

static int SameRow(Option * opt) {
    return (opt->min & SAME_ROW) && (opt->type == Button || opt->type == SaveButton || opt->type == Label
        || opt->type == ListBox || opt->type == BoxBegin || opt->type == Icon || opt->type == Graph);
}

static NSTextField * FieldFor(Option * opt, NSString * value, DialogClass dlg, int i) {
    NSTextField * field = [NSTextField textFieldWithString:value];
    field.tag = TAG(dlg, i);
    field.delegate = controllers[dlg];
    Width(field, opt->type == Spin || opt->type == Fractional ? 70 : MIN(opt->max ?: 205, 420));
    return field;
}

/* The board window: a toolbar, the two clocks, the message line and the board. */
static int BoardWindowPopUp(Option * option) {
    DialogClass dlg = BoardWindow;
    CGFloat scale = NSScreen.mainScreen.backingScaleFactor ?: 2;
    CGFloat boardW = option[W_BOARD].max / scale, boardH = option[W_BOARD].value / scale;

    NSWindow * window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, MAX(boardW + 24, 720), boardH + 92)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
                  | NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.title = @"XBoard";
    window.delegate = controllers[dlg];
    window.contentMinSize = NSMakeSize(640, 520);

    NSStackView * clocks = Stack(NSUserInterfaceLayoutOrientationHorizontal, 8);
    clocks.distribution = NSStackViewDistributionFillEqually;
    for (int i = W_WHITE; i <= W_BLACK; i++) {
        XBLabel * label = [XBLabel labelWithString:XBString(option[i].name)];
        label.option = &option[i];
        label.alignment = NSTextAlignmentCenter;
        label.font = [NSFont monospacedDigitSystemFontOfSize:17 weight:NSFontWeightRegular];
        label.wantsLayer = YES;
        label.layer.cornerRadius = 8;
        [label.heightAnchor constraintEqualToConstant:26].active = YES;
        [label setContentCompressionResistancePriority:200 forOrientation:NSLayoutConstraintOrientationHorizontal];
        option[i].handle = Keep(dlg, label);
        [clocks addArrangedSubview:label];
    }
    NSTextField * message = [NSTextField labelWithString:@""];
    message.alignment = NSTextAlignmentCenter;
    message.lineBreakMode = NSLineBreakByTruncatingTail;
    message.textColor = NSColor.secondaryLabelColor;
    message.translatesAutoresizingMaskIntoConstraints = NO;
    [message setContentCompressionResistancePriority:100 forOrientation:NSLayoutConstraintOrientationHorizontal];
    option[W_MESSG].handle = Keep(dlg, message);

    XBGraphView * board = [[XBGraphView alloc] initWithFrame:NSMakeRect(0, 0, boardW, boardH)];
    board.option = &option[W_BOARD];
    board.dialog = dlg;
    board.translatesAutoresizingMaskIntoConstraints = NO;
    option[W_BOARD].handle = Keep(dlg, board);
    option[W_BOARD].choice = (char **)cairo_image_surface_create(CAIRO_FORMAT_ARGB32, option[W_BOARD].max,
                                                                  option[W_BOARD].value);

    NSView * content = window.contentView;
    for (NSView * v in @[ clocks, message, board ]) {
        [content addSubview:v];
        [v.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12].active = YES;
        [v.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12].active = YES;
    }
    NSLayoutGuide * safe = window.contentLayoutGuide ? content.safeAreaLayoutGuide : content.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [clocks.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [message.topAnchor constraintEqualToAnchor:clocks.bottomAnchor constant:6],
        [board.topAnchor constraintEqualToAnchor:message.bottomAnchor constant:8],
        [board.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-12],
    ]];

    /* The menu bar lives at the top of the screen. */
    for (int i = 1; option[i].type == DropDown; i++) option[i].handle = NULL;
    XBBuildMainMenu(option);
    XBInstallToolbar(window);

    XBWindows[dlg] = window;
    shells[dlg] = (__bridge GtkWidget *)window;
    shellUp[dlg] = 1;
    [window center];
    window.frameAutosaveName = @"XBoardMain";
    [window makeKeyAndOrderFront:nil];
    [window makeFirstResponder:board];
    return 1;
}

int GenericPopUp(Option * option, char * title, DialogClass dlgNr, DialogClass parent, int modal, int topLevel) {
    if (dlgNr < PromoDlg && shellUp[dlgNr]) return 0; /* already up */
    if (dlgNr && dlgNr < PromoDlg && XBWindows[dlgNr]) { /* persistent window, popped down before */
        [XBWindows[dlgNr] makeKeyAndOrderFront:nil];
        shellUp[dlgNr] = TRUE;
        return 0;
    }
    if (dlgNr == TransientDlg && parent == BoardWindow && shellUp[MasterDlg]) parent = MasterDlg;

    dialogOptions[dlgNr] = option;
    currentOption = option;
    parents[dlgNr] = parent;
    if (XBWindows[dlgNr]) { /* a transient dialog is being replaced */
        NSWindow * old = XBWindows[dlgNr];
        Hide(old);
        XBWindows[dlgNr] = nil;
        if (shellUp[dlgNr]) shellUp[dlgNr]--;
        dispatch_async(dispatch_get_main_queue(), ^{ (void)old.title; });
    }
    XBController * controller = [[XBController alloc] init];
    controller.dialog = dlgNr;
    controller.kind = -1;
    controllers[dlgNr] = controller;

    if (dlgNr == BoardWindow) return BoardWindowPopUp(option);

    /* Only the engine's own option list: a message box may open while it is up. */
    BOOL engineDialog = currentCps != NULL && option == currentCps->option;
    int height = 999;
    if (engineDialog) { /* engine settings: split into columns */
        int n = currentCps->nrOptions, width = n / 20 + 1;
        height = n / width + 1;
        currentOption[n].type = EndMark;
        currentOption[n].target = NULL;
    }

    NSStackView * root = Stack(NSUserInterfaceLayoutOrientationVertical, 10);
    NSStackView * pane = nil, * table = Stack(NSUserInterfaceLayoutOrientationVertical, 8);
    NSStackView * row = nil, * box = nil;
    NSMutableArray<NSView *> * labels = [NSMutableArray array];
    int rows = 0, breakType = 0, i;

    void (^finishTable)(void) = ^{
        for (NSView * l in labels) {
            if (l != labels.firstObject) {
                NSLayoutConstraint * c = [l.widthAnchor constraintEqualToAnchor:labels.firstObject.widthAnchor];
                c.priority = 749;
                c.active = YES;
            }
        }
        [labels removeAllObjects];
    };

    for (i = 0; option[i].type != EndMark; i++) {
        Option * o = &option[i];
        if (o->type == Skip) continue;
        if (o->type == Break) {
            breakType = (o->min & SAME_ROW) | BORDER;
            continue;
        }
        if (o->type == PopUp || o->type == DropDown || o->type == BarBegin || o->type == BarEnd) continue;
        if (o->type == BoxEnd) {
            box = nil;
            if (o->target) ((ButtonCallback *)o->target)(i);
            continue;
        }
        if (rows >= height || breakType) {
            finishTable();
            if (!pane) {
                pane = Stack((breakType & SAME_ROW) || engineDialog ? NSUserInterfaceLayoutOrientationHorizontal
                                                                    : NSUserInterfaceLayoutOrientationVertical, 14);
                if (pane.orientation == NSUserInterfaceLayoutOrientationHorizontal) pane.alignment = NSLayoutAttributeTop;
                [root addArrangedSubview:pane];
                Stretch(pane, root);
            }
            [pane addArrangedSubview:table];
            table = Stack(NSUserInterfaceLayoutOrientationVertical, 8);
            rows = breakType = 0;
            row = nil;
        }

        /* Decide which row this option goes on. */
        BOOL joins = row != nil && SameRow(o);
        if (!joins && !(box && o->type != BoxBegin)) {
            row = Stack(NSUserInterfaceLayoutOrientationHorizontal, 8);
            [table addArrangedSubview:row];
            Stretch(row, table);
            rows++;
        }
        NSStackView * line = box ?: row;
        NSString * name = o->name ? Title(o->name) : @"";

        /* A leading label, in a column of its own. */
        void (^label)(NSString *) = ^(NSString * text) {
            if (!text.length) return;
            NSTextField * l = [NSTextField labelWithString:text];
            l.translatesAutoresizingMaskIntoConstraints = NO;
            l.toolTip = text;
            [line addArrangedSubview:l];
            if (line.arrangedSubviews.count == 1) [labels addObject:l];
        };

        switch (o->type) {
            case Fractional:
            case Spin:
            case TextBox:
            case FileName:
            case PathName: {
                NSString * value;
                if (o->type == Fractional) {
                    o->value = *(float *)o->target;
                    value = [NSString stringWithFormat:@"%.2f", *(float *)o->target];
                } else if (o->type == Spin) {
                    if (!currentCps) o->value = *(int *)o->target;
                    value = [NSString stringWithFormat:@"%d", o->value];
                } else if (currentCps) {
                    value = XBString(o->textValue);
                } else {
                    value = XBString(o->target ? *(char **)o->target : NULL);
                }
                if (o->type == TextBox && o->value > 80) { /* multi-line memo */
                    CGFloat w = MAX(MIN(o->max ?: 300, 900), 200), h = MIN(o->value, 500);
                    XBTextView * text = [[XBTextView alloc] initWithFrame:NSMakeRect(0, 0, w, h)];
                    text.option = o;
                    text.font = dlgNr == HistoryDlg || dlgNr == CommentDlg || dlgNr == TagsDlg
                        ? [NSFont systemFontOfSize:13] : MemoFont();
                    text.textColor = NSColor.textColor;
                    text.richText = NO;
                    text.allowsUndo = YES;
                    text.automaticQuoteSubstitutionEnabled = NO;
                    text.automaticDashSubstitutionEnabled = NO;
                    text.editable = dlgNr != EngOutDlg && dlgNr != HistoryDlg && !(dlgNr == ChatDlg && o->value == 250);
                    text.verticallyResizable = YES;
                    text.autoresizingMask = NSViewWidthSizable;
                    text.textContainer.widthTracksTextView = YES;
                    text.string = value;
                    label(name);
                    NSScrollView * scroll = Scrolled(text, w, h);
                    [line addArrangedSubview:scroll];
                    if (line.arrangedSubviews.count == 1 && !SameRow(o + 1)) Stretch(scroll, line);
                    o->handle = Keep(dlgNr, text);
                    o->textValue = (char *)o->handle;
                    break;
                }
                label(name);
                NSTextField * field = FieldFor(o, value, dlgNr, i);
                [line addArrangedSubview:field];
                o->handle = Keep(dlgNr, field);
                if (o->type == Spin) {
                    NSStepper * stepper = [[NSStepper alloc] init];
                    stepper.minValue = o->min;
                    stepper.maxValue = o->max;
                    stepper.intValue = o->value;
                    stepper.valueWraps = NO;
                    stepper.tag = TAG(dlgNr, i);
                    stepper.target = controller;
                    stepper.action = @selector(stepper:);
                    [line addArrangedSubview:stepper];
                } else if (o->type == FileName || o->type == PathName) {
                    NSButton * browse = [NSButton buttonWithTitle:@"Browse…" target:controller action:@selector(browse:)];
                    browse.tag = TAG(dlgNr, i);
                    [line addArrangedSubview:browse];
                }
                break;
            }
            case CheckBox: {
                NSButton * check = [NSButton checkboxWithTitle:name target:nil action:nil];
                if (!currentCps) o->value = *(Boolean *)o->target;
                check.state = o->value ? NSControlStateValueOn : NSControlStateValueOff;
                [line addArrangedSubview:check];
                o->handle = Keep(dlgNr, check);
                break;
            }
            case Icon: {
                NSImageView * icon = [[NSImageView alloc] initWithFrame:NSZeroRect];
                [icon.widthAnchor constraintEqualToConstant:o->max ?: 20].active = YES;
                [line addArrangedSubview:icon];
                o->handle = Keep(dlgNr, icon);
                break;
            }
            case Label: {
                XBLabel * text = [XBLabel wrappingLabelWithString:o->name ? XBString(o->name) : @""];
                text.selectable = NO;
                text.option = o;
                text.preferredMaxLayoutWidth = 520;
                /* A wrapping label would otherwise be squeezed to its longest word. */
                CGFloat natural = ceil([text.stringValue sizeWithAttributes:@{NSFontAttributeName : text.font}].width) + 6;
                Width(text, MIN(MAX(natural, o->max), dlgNr == ErrorDlg || dlgNr == FatalDlg ? 420 : 520));
                [line addArrangedSubview:text];
                o->handle = Keep(dlgNr, text);
                break;
            }
            case SaveButton:
            case Button: {
                if (!strcmp(o->name, "fontsel") || !strcmp(o->name, "*")) break; /* fonts are the system's */
                if (!strcmp(o->name, "R") || !strcmp(o->name, "G")
                    || (!strcmp(o->name, "B") && !strcmp(o[1].name, "D"))) break;
                if (!strcmp(o->name, "D")) { /* color of the text field five options back */
                    NSColorWell * well = [NSColorWell colorWellWithStyle:NSColorWellStyleMinimal];
                    char * current = NULL;
                    GetWidgetText(&option[i - 5], &current);
                    well.color = NamedColor(current) ?: NSColor.blackColor;
                    well.tag = TAG(dlgNr, i - 5);
                    well.target = controller;
                    well.action = @selector(color:);
                    [line addArrangedSubview:well];
                    o->handle = Keep(dlgNr, well);
                    break;
                }
                NSButton * button = [NSButton buttonWithTitle:name target:controller action:@selector(button:)];
                button.tag = TAG(dlgNr, i);
                if (o->textValue) { /* new-variant buttons: unsupported variants are disabled */
                    char * p = NULL, * v = NULL;
                    int n = o->value;
                    if (n >= 0) {
                        v = VariantName(n);
                        p = first.variants ? strstr(first.variants, v) : NULL;
                    }
                    button.enabled = n >= 0
                        && (appData.noChessProgram || (p && (!*v || strlen(p) == strlen(v) || p[strlen(v)] == ',')));
                    if (engineVariant[100] ? !strcmp(engineVariant + 100, o->name)
                        : gameInfo.variant ? n == gameInfo.variant : !strcmp(o->name, "Normal")) {
                        button.bezelColor = NSColor.controlAccentColor;
                    }
                    Width(button, 130);
                }
                [line addArrangedSubview:button];
                o->handle = Keep(dlgNr, button);
                break;
            }
            case ComboBox: {
                label(name);
                NSPopUpButton * popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
                char ** visible = o->choice, ** data = (char **)o->textValue;
                for (int j = 0; data[j]; j++) {
                    [popup.menu addItemWithTitle:XBString(visible[j]) action:nil keyEquivalent:@""];
                }
                if (currentCps) {
                    o->choice = data;
                } else {
                    int j;
                    for (j = 0; visible[j]; j++) {
                        if (*(char **)o->target && !strcmp(*(char **)o->target, data[j])) break;
                    }
                    o->value = visible[j] ? j : 0;
                }
                [popup selectItemAtIndex:o->value];
                popup.tag = TAG(dlgNr, i);
                popup.target = controller;
                popup.action = @selector(combo:);
                values[i] = o->value;
                [line addArrangedSubview:popup];
                o->handle = Keep(dlgNr, popup);
                break;
            }
            case ListBox: {
                XBTableView * list = [[XBTableView alloc] initWithFrame:NSZeroRect];
                NSTableColumn * column = [[NSTableColumn alloc] initWithIdentifier:@"item"];
                column.width = MAX(o->max, 200);
                [list addTableColumn:column];
                list.headerView = nil;
                list.tag = TAG(dlgNr, i);
                list.dataSource = controller;
                list.delegate = controller;
                list.target = controller;
                list.doubleAction = @selector(doubleClick:);
                list.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
                NSScrollView * scroll = Scrolled(list, MAX(MIN(o->max ?: 250, 600), 150), MAX(MIN(o->value, 500), 120));
                [line addArrangedSubview:scroll];
                if (line.arrangedSubviews.count == 1 && !SameRow(o + 1)) Stretch(scroll, line);
                o->handle = Keep(dlgNr, list);
                [list reloadData];
                HighlightListBoxItem(o, 0);
                break;
            }
            case Graph: {
                if (dlgNr == DummyDlg && o == &dualOptions[3]) {
                    CGFloat scale = NSScreen.mainScreen.backingScaleFactor ?: 2;
                    CGFloat w = o->max / scale, h = o->value / scale;
                    XBGraphView * partner = [[XBGraphView alloc] initWithFrame:NSMakeRect(0, 0, w, h)];
                    partner.option = o;
                    partner.dialog = dlgNr;
                    partner.translatesAutoresizingMaskIntoConstraints = NO;
                    o->choice = (char **)cairo_image_surface_create(CAIRO_FORMAT_ARGB32, o->max, o->value);
                    o->handle = Keep(dlgNr, partner);
                    Width(partner, w);
                    [partner.heightAnchor constraintEqualToAnchor:partner.widthAnchor multiplier:h / w].active = YES;
                    [line addArrangedSubview:partner];
                    if (line.arrangedSubviews.count == 1) Stretch(partner, line);
                    break;
                }
                XBGraphView * graph = [[XBGraphView alloc] initWithFrame:NSMakeRect(0, 0, o->max, o->value)];
                graph.option = o;
                graph.dialog = dlgNr;
                graph.translatesAutoresizingMaskIntoConstraints = NO;
                CGFloat scale = NSScreen.mainScreen.backingScaleFactor ?: 2;
                cairo_surface_t * s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, o->max * scale, o->value * scale);
                cairo_surface_set_device_scale(s, scale, scale);
                o->choice = (char **)s;
                o->handle = Keep(dlgNr, graph);
                Width(graph, o->max);
                NSLayoutConstraint * h = [graph.heightAnchor constraintEqualToConstant:o->value];
                h.priority = 600;
                h.active = YES;
                [graph.heightAnchor constraintGreaterThanOrEqualToConstant:MIN(o->value, 40)].active = YES;
                [line addArrangedSubview:graph];
                if (line.arrangedSubviews.count == 1 && !SameRow(o + 1)) Stretch(graph, line);
                break;
            }
            case BoxBegin:
                box = Stack(NSUserInterfaceLayoutOrientationHorizontal, 6);
                [row addArrangedSubview:box];
                o->handle = Keep(dlgNr, box);
                break;
            default:
                NSLog(@"GenericPopUp: unexpected option %d of type %d", i, o->type);
        }
    }
    finishTable();
    if (pane) {
        [pane addArrangedSubview:table];
    } else {
        [root addArrangedSubview:table];
        Stretch(table, root);
    }
    Option * end = &option[i];
    end->handle = Keep(dlgNr, table);

    if (!(end->min & NO_OK)) {
        NSStackView * buttons = Stack(NSUserInterfaceLayoutOrientationHorizontal, 10);
        buttons.distribution = NSStackViewDistributionGravityAreas;
        NSButton * ok = [NSButton buttonWithTitle:@"OK" target:controller action:@selector(ok:)];
        ok.keyEquivalent = @"\r";
        Width(ok, 72);
        if (!(end->min & NO_CANCEL)) {
            NSButton * cancel = [NSButton buttonWithTitle:@"Cancel" target:controller action:@selector(cancel:)];
            cancel.keyEquivalent = @"\033";
            Width(cancel, 72);
            [buttons addView:cancel inGravity:NSStackViewGravityTrailing];
        }
        [buttons addView:ok inGravity:NSStackViewGravityTrailing];
        [root addArrangedSubview:buttons];
        Stretch(buttons, root);
    }

    NSView * content = [[NSView alloc] initWithFrame:NSZeroRect];
    [content addSubview:root];
    [NSLayoutConstraint activateConstraints:@[
        [root.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
        [root.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-20],
        [root.topAnchor constraintEqualToAnchor:content.topAnchor constant:20],
        [root.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-20],
    ]];
    NSSize size = content.fittingSize;

    NSPanel * panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, size.width, size.height)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    panel.releasedWhenClosed = NO;
    panel.hidesOnDeactivate = NO;
    panel.becomesKeyOnlyIfNeeded = NO;
    panel.title = XBString(title);
    panel.delegate = controller;

    NSSize screen = NSScreen.mainScreen.visibleFrame.size;
    if (size.height > screen.height - 80 || size.width > screen.width - 40) {
        /* Too big for the screen: scroll. */
        content.frame = NSMakeRect(0, 0, size.width, size.height);
        NSScrollView * scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
        scroll.hasVerticalScroller = scroll.hasHorizontalScroller = YES;
        scroll.documentView = content;
        scroll.drawsBackground = NO;
        panel.contentView = scroll;
        [panel setContentSize:NSMakeSize(MIN(size.width + 16, screen.width - 40), MIN(size.height, screen.height - 80))];
        [content scrollPoint:NSMakePoint(0, size.height)];
    } else {
        panel.contentView = content;
        [panel setContentSize:size];
    }

    XBWindows[dlgNr] = panel;
    shells[dlgNr] = (__bridge GtkWidget *)panel;
    shellUp[dlgNr]++;

    NSWindow * over = XBWindows[parent] && parent != dlgNr ? XBWindows[parent] : XBWindows[BoardWindow];
    while (over.attachedSheet) over = over.attachedSheet;
    if (modal && over.visible && !topLevel) {
        [over beginSheet:panel completionHandler:nil];
    } else {
        WindowPlacement * wp = placements[dlgNr];
        if (wp && wp->x > 0 && wp->y > 0) {
            [panel setFrameOrigin:NSMakePoint(wp->x, wp->y)];
            if (wp->width > 0 && wp->height > 0) {
                [panel setFrame:NSMakeRect(wp->x, wp->y, wp->width, wp->height) display:NO];
            }
        } else {
            /* Beside the board when there is room, so that it stays visible. */
            NSRect main = XBWindows[BoardWindow].frame, screenRect = NSScreen.mainScreen.visibleFrame;
            static int cascade;
            CGFloat step = (cascade++ % 5) * 24;
            CGFloat x = NSMaxX(main) + 12;
            if (x + panel.frame.size.width > NSMaxX(screenRect)) x = NSMinX(main) - panel.frame.size.width - 12;
            /* Failing that, against the right edge, over as little of the board as possible. */
            if (x < NSMinX(screenRect)) x = NSMaxX(screenRect) - panel.frame.size.width;
            if (main.size.width && x >= NSMinX(screenRect)) {
                [panel setFrameTopLeftPoint:NSMakePoint(x, NSMaxY(main) - step)];
            } else {
                [panel center];
            }
        }
        [panel makeKeyAndOrderFront:nil];
    }
    return 1;
}

/* ------------------------------------------------------------ file panels */

static void Browse_(Option * opt) {
    NSOpenPanel * panel = [NSOpenPanel openPanel];
    BOOL folder = opt->type == PathName;
    panel.canChooseDirectories = folder;
    panel.canChooseFiles = !folder;
    panel.treatsFilePackagesAsDirectories = YES;
    char * old = NULL;
    GetWidgetText(opt, &old);
    NSString * path = [XBString(old) stringByExpandingTildeInPath];
    if ([path hasPrefix:@"~~"]) path = [XBString(dataDir) stringByAppendingString:[path substringFromIndex:2]];
    if (path.length) {
        panel.directoryURL = [NSURL fileURLWithPath:folder ? path : path.stringByDeletingLastPathComponent];
    }
    if ([panel runModal] != NSModalResponseOK) return;
    const char * chosen = panel.URL.fileSystemRepresentation;
    ((NSTextField *)Widget(opt)).stringValue = XBString(chosen);
    int n = (int)(intptr_t)opt->choice;
    if (n && !currentCps) { /* board options preview the selection */
        Preview(n, (char *)chosen);
        messedUp = TRUE;
    }
}
