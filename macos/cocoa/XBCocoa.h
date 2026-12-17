/* Shared declarations of the Cocoa front end. */
#import <Cocoa/Cocoa.h>

#include <config.h>
/* MacTypes.h has its own Boolean; XBoard's is a char. */
#define Boolean XBBoolean
#define Comment XBComment

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include <gtk/gtk.h>

#include "common.h"
#include "frontend.h"
#include "backend.h"
#include "backendz.h"
#include "moves.h"
#include "xboard.h"
#include "xboard2.h"
#include "menus.h"
#include "board.h"
#include "dialogs.h"
#include "engineoutput.h"
#include "evalgraph.h"
#include "usystem.h"
#include "draw.h"

#define _(s) (s)

/* Defined in backend.c. */
extern Board partnerBoard;
extern Boolean partnerBoardValid;
extern char parseList[MAX_MOVES][MOVE_LEN * 2];
extern Option * optList;
extern int initialSquareSize;
extern int smallLayout, tinyLayout;
extern char *chessDir, *programName, *layoutName;
extern int errorExitStatus, defaultLineGap;
extern SizeDefaults sizeDefaults[];
extern Option * dialogOptions[NrOfDialogs];
extern NSWindow * XBWindows[NrOfDialogs];
extern int XBShift, XBControl; /* modifier keys at the last mouse or key event */

void XBParseArguments(int argc, char ** argv);
void InitializeFonts(int clockFontPxlSize, int coordFontPxlSize, int fontPxlSize);
int MakeColors(void);
int LoadPositionFromFile(FILE * f, int n, char * title);
void NewCanvas(Option * graph);
void SecondaryBoardResize(Option * opt);
extern char masterSettings[];

NSString * XBString(const char * s);
NSWindow * XBFrontWindow(void);
void XBBuildMainMenu(Option * options);
void XBInstallToolbar(NSWindow * window);
void XBBoardViewDidResize(NSView * view);
void XBScheduleBoardResize(void);
void XBShowHelp(NSString * anchor);

/* A view that shows the cairo surface of a Graph widget. */
@interface XBGraphView : NSView
@property(nonatomic) Option * option;
@property(nonatomic) DialogClass dialog;
@end
