/*
 * Option handling and the other toolkit-independent parts of an XBoard front
 * end, taken from gtk/xboard.c for the Cocoa front end.
 *
 * Copyright 1991 by Digital Equipment Corporation, Maynard, Massachusetts.
 * Enhancements Copyright 1992-2016, 2026 Free Software Foundation, Inc.
 *
 * GNU XBoard is free software: you can redistribute it and/or modify it under
 * the terms of the GNU General Public License as published by the Free
 * Software Foundation, either version 3 of the License, or (at your option)
 * any later version.  It is distributed WITHOUT ANY WARRANTY; see COPYING.
 */
#include <config.h>

#include <ctype.h>
#include <errno.h>
#include <pwd.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/types.h>
#include <sys/stat.h>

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
#include "usystem.h"
#include "draw.h"
#include "gettext.h"

#define _(s) (s)
#define N_(s) s
#define SLASH '/'
#define IMG ".svg"

/* The user's settings live beside other app data; the defaults ship inside the app. */
char masterSettings[MSG_SIZ];
#undef SETTINGS_FILE
#define SETTINGS_FILE masterSettings

char * InsertPxlSize(char * pattern, int targetPxlSize);
char * ConvertToLine(int argc, char ** argv);

/* Globals that each front end provides. */
char installDir[] = ".";
typedef unsigned int BoardSize;
BoardSize boardSize;
Boolean chessProgram;
int minX, minY;
int smallLayout = 0, tinyLayout = 0, marginW, marginH;
int fromX = -1, fromY = -1, toX, toY;
int commentUp = FALSE;
int errorExitStatus = -1;
int defaultLineGap;
char *chessDir, *programName, *programVersion;
Boolean alwaysOnTop = FALSE;
Boolean TempBackwardActive = FALSE;
char * icsTextMenuString;
char * icsNames;
char * firstChessProgramNames;
char * secondChessProgramNames;
char * layoutName;
void * userLogo;
int initialSquareSize;
Option * optList;
WindowPlacement wpMain, wpConsole, wpComment, wpMoveHistory, wpEvalGraph, wpEngineOutput, wpGameList, wpTags, wpDualBoard;
SizeDefaults sizeDefaults[] = SIZE_DEFAULTS;
char globalTranslations[] = "";
char ICSInputTranslations[] = "";
char commentTranslations[] = "";

/* Some symbol definitions to provide the proper (= XBoard) context for the code in args.h. */
#define XBOARD TRUE
#define JAWS_ARG_DESCRIPTORS
#define CW_USEDEFAULT (1 << 31)
#define ICS_TEXT_MENU_SIZE 90
#define DEBUG_FILE "xboard.debug"
#define SetCurrentDirectory chdir
#define GetCurrentDirectory(SIZE, NAME) getcwd(NAME, SIZE)
#define OPTCHAR "-"
#define SEPCHAR " "

/* The option definition and parsing code common to XBoard and WinBoard is collected in this file. */
#include "args.h"

/* front-end part of option handling */

/* [HGM] This platform-dependent table provides the location for storing the color info */
extern char *crWhite, *crBlack;

void * colorVariable[] = {&appData.whitePieceColor, &appData.blackPieceColor, &appData.lightSquareColor, &appData.darkSquareColor,
 &appData.highlightSquareColor, &appData.premoveHighlightColor, &appData.lowTimeWarningColor, NULL, NULL, NULL, NULL, NULL,
 &crWhite, &crBlack, NULL};

/* [HGM] font: keep a font for each square size, even non-stndard ones. */
#define NUM_SIZES 18
Boolean fontIsSet[NUM_FONTS], fontValid[NUM_FONTS][MAX_SIZE];
char * fontTable[NUM_FONTS][MAX_SIZE];

void ParseFont(char * name, int number) {
    /* In XBoard, only 2 of the fonts are currently implemented, and we just copy their name. */
    int size;
    if (sscanf(name, "size%d:", &size)) {
        /* [HGM] font: font is meant for specific boardSize (likely from settings file); defer processing it until we know if it
           matches our board size */
        if (!strstr(name, "-*-") /* ignore X fonts */ && size >= 0 && size < MAX_SIZE /* for now, fixed limit */ ) {
            fontTable[number][size] = strdup(strchr(name, ':') + 1);
            fontValid[number][size] = TRUE;
        }
        return;
    }
    switch (number) {
    case CLOCK_FONT:
        appData.clockFont = strdup(name);
        break;
    case MESSAGE_FONT:
        appData.font = strdup(name);
        break;
    case COORD_FONT:
        appData.coordFont = strdup(name);
        break;
    case CONSOLE_FONT:
        appData.icsFont = strdup(name);
        break;
    case EDITTAGS_FONT:
        appData.tagsFont = strdup(name);
        break;
    case COMMENT_FONT:
        appData.commentFont = strdup(name);
        break;
    case MOVEHISTORY_FONT:
        appData.historyFont = strdup(name);
        break;
    case GAMELIST_FONT:
        appData.gameListFont = strdup(name);
        break;
    default:
        return;
    }
    /* [HGM] font: indicate a font was specified (not from settings file). */
    fontIsSet[number] = TRUE;
}

/* only 2 fonts currently */
void SetFontDefaults(void) {
    appData.clockFont = strdup(CLOCK_FONT_NAME);
    appData.coordFont = strdup(COORD_FONT_NAME);
    appData.font = strdup(DEFAULT_FONT_NAME);
    appData.icsFont = strdup(CONSOLE_FONT_NAME);
    appData.tagsFont = strdup(TAGS_FONT_NAME);
    appData.commentFont = strdup(COMMENT_FONT_NAME);
    appData.historyFont = strdup(HISTORY_FONT_NAME);
    appData.gameListFont = strdup(GAMELIST_FONT_NAME);
}

void ChangeFont(int force, char ** font, int fnr, int size, char * def, int pix) {
    if (!fontValid[fnr][size]) {
        if (fontIsSet[fnr] && !force) {
            /* Unless forced, we do not replace an explicitly specified font by a default. */
            return;
        }
        /* Use default. */
        free_then_strdup(&fontTable[fnr][size], def);
        fontIsSet[fnr] = FALSE;
    } else {
        fontIsSet[fnr] = TRUE;
    }
    free(*font);
    *font = InsertPxlSize(fontTable[fnr][size], pix);
}

/* no-op, until we identify the code for this already in XBoard and move it here */
void CreateFonts(void) {}

/* in XBoard, just copy the color-name string */
void ParseColor(int n, char * name) {
    if (colorVariable[n] && *name == '#') {
        *(char **)colorVariable[n] = strdup(name);
    }
}

char * Col2Text(int n) { return *(char **)colorVariable[n]; }

void ParseTextAttribs(ColorClass cc, char * s) { (&appData.colorShout)[cc] = strdup(s); }

void ParseBoardSize(void * addr, char * name) { appData.boardSize = strdup(name); }

/* In XBoard the sound-playing program takes care of obtaining the actual sound */
void LoadAllSounds(void) {}

/* for now, this is a no-op, as the corresponding option does not exist in XBoard */
void SetCommPortDefaults(void) {}

/* [HGM] args: these three cases taken out to stay in front-end */
void SaveFontArg(FILE * f, ArgDescriptor * ad) {
    char * name;
    int i, n = (int)(intptr_t)ad->argLoc;
    switch (n) {
    case CLOCK_FONT:
        name = appData.clockFont;
        break;
    case MESSAGE_FONT:
        name = appData.font;
        break;
    case COORD_FONT:
        name = appData.coordFont;
        break;
    case CONSOLE_FONT:
        name = appData.icsFont;
        break;
    case EDITTAGS_FONT:
        name = appData.tagsFont;
        break;
    case COMMENT_FONT:
        name = appData.commentFont;
        break;
    case MOVEHISTORY_FONT:
        name = appData.historyFont;
        break;
    case GAMELIST_FONT:
        name = appData.gameListFont;
        break;
    default:
        return;
    }
    if (fontIsSet[n]) {
        /* Only save fonts that were not defaults. */
        for (i = 0; i < NUM_SIZES; i++) {
            /* [HGM] font: current font becomes standard for current size.  This applies only for standard sizes! */
            if (sizeDefaults[i].squareSize == initialSquareSize) {
                free_then_strdup(&fontTable[n][initialSquareSize], name);
                fontValid[n][initialSquareSize] = TRUE;
                break;
            }
        }
    }
    for (i = 0; i < MAX_SIZE; i++) {
        if (fontValid[n][i]) {
            /* [HGM] font: store all standard fonts. */
            fprintf(f, OPTCHAR "%s" SEPCHAR "\"size%d:%s\"\n", ad->argName, i, fontTable[n][i]);
        }
    }
}

void ExportSounds(void) {
    /* nothing to do, as the sounds are at all times represented by their text-string names already */
}

void SaveAttribsArg(FILE * f, ArgDescriptor * ad) {
    /* here the "argLoc" defines a table index. It could have contained the 'ta' pointer itself, though */
    fprintf(f, OPTCHAR "%s" SEPCHAR "%s\n", ad->argName, (&appData.colorShout)[(int)(intptr_t)ad->argLoc]);
}

void SaveColor(FILE * f, ArgDescriptor * ad) {
    /* in WinBoard the color is an int and has to be converted to text. In X it would be a string already? */
    if (colorVariable[(int)(intptr_t)ad->argLoc]) {
        fprintf(f, OPTCHAR "%s" SEPCHAR "%s\n", ad->argName, *(char **)colorVariable[(int)(intptr_t)ad->argLoc]);
    }
}

void SaveBoardSize(FILE * f, char * name, void * addr) {
    /* wrapper to shield back-end from BoardSize & sizeInfo */
    fprintf(f, OPTCHAR "%s" SEPCHAR "%s\n", name, appData.boardSize);
}

void ParseCommPortSettings(char * s) {
    /* no such option in XBoard (yet) */
}


int frameX, frameY;

char * ConvertToLine(int argc, char ** argv) {
    static char line[128 * 1024];
    char buf[1024];
    int i;

    memset(line, 0, sizeof(line));
    for (i = 1; i != argc; ++i) {
        if ((strchr(argv[i], ' ') || strchr(argv[i], '\n') || strchr(argv[i], '\t') || argv[i][0] == NULLCHAR) &&
         argv[i][0] != '{') {
            snprintf(buf, sizeof(buf), "{%s} ", argv[i]);
        } else {
            snprintf(buf, sizeof(buf), "%s ", argv[i]);
        }
        strncat(line, buf, sizeof(line) - strlen(line) - 1);
    }

    return line;
}

int MakeColors(void) {  /* dummy, as the GTK code does not make colors in advance */
    return FALSE;
}

char * PrintArg(ArgType t) {
    char * p = "";
    switch (t) {
    case ArgZ:
    case ArgInt:
        p = " N";
        break;
    case ArgString:
        p = " STR";
        break;
    case ArgBoolean:
        p = " TF";
        break;
    case ArgSettingsFilename:
    case ArgBackupSettingsFile:
    case ArgFilename:
        p = " FILE";
        break;
    case ArgX:
        p = " Nx";
        break;
    case ArgY:
        p = " Ny";
        break;
    case ArgAttribs:
        p = " TEXTCOL";
        break;
    case ArgColor:
        p = " COL";
        break;
    case ArgFont:
        p = " FONT";
        break;
    case ArgBoardSize:
        p = " SIZE";
        break;
    case ArgFloat:
        p = " FLOAT";
        break;
    case ArgTrue:
    case ArgFalse:
    case ArgTwo:
    case ArgNone:
    case ArgCommSettings:
    default:
        break;
    }
    return p;
}

void PrintOptions(void) {
    char buf[MSG_SIZ];
    int len = 0;
    ArgDescriptor *q, *p = argDescriptors + 5;
    printf("\nXBoard accepts the following options:\n"
           "(N = integer, TF = true or false, STR = text string, FILE = filename,\n"
           " Nx, Ny = relative coordinates, COL = color, FONT = X-font spec,\n"
           " SIZE = board-size spec(s)\n"
           " Within parentheses are short forms, or options to set to true or false.\n"
           " Persistent options (saved in the settings file) are marked with *)\n\n");
    while (p->argName) {
        if (p->argType == ArgCommSettings) {
            /* XBoard has no comm port */
            p++;
            continue;
        }

        if (len < MSG_SIZ)
            snprintf(buf + len, MSG_SIZ - len, "-%s%s", p->argName, PrintArg(p->argType));

        if (p->save) {
            strcat(buf + len, "*");
        }
        for (q = p + 1; q->argLoc == p->argLoc; q++) {
            if (q->argName[0] == '-') {
                continue;
            }
            strcat(buf + len, q == p + 1 ? " (" : " ");
            sprintf(buf + strlen(buf), "-%s%s", q->argName, PrintArg(q->argType));
        }
        if (q != p + 1) {
            strcat(buf + len, ")");
        }
        len = strlen(buf);
        if (len > 39) {
            len = 0, printf("%s\n", buf);
        } else {
            while (len < 39) {
                buf[len++] = ' ';
            }
        }
        p = q;
    }
    if (len) {
        buf[len] = NULLCHAR, printf("%s\n", buf);
    }
}

void InitializeFonts(int clockFontPxlSize, int coordFontPxlSize, int fontPxlSize) {
    /* Determine what fonts to use, and create them. */
    if (!fontIsSet[CLOCK_FONT] && fontValid[CLOCK_FONT][squareSize]) {
        appData.clockFont = fontTable[CLOCK_FONT][squareSize], fontIsSet[CLOCK_FONT] = TRUE;
    }
    if (!fontIsSet[MESSAGE_FONT] && fontValid[MESSAGE_FONT][squareSize]) {
        appData.font = fontTable[MESSAGE_FONT][squareSize], fontIsSet[MESSAGE_FONT] = TRUE;
    }
    if (!fontIsSet[COORD_FONT] && fontValid[COORD_FONT][squareSize]) {
        appData.coordFont = fontTable[COORD_FONT][squareSize], fontIsSet[COORD_FONT] = TRUE;
    }
    if (!fontIsSet[CONSOLE_FONT] && fontValid[CONSOLE_FONT][squareSize]) {
        appData.icsFont = fontTable[CONSOLE_FONT][squareSize], fontIsSet[CONSOLE_FONT] = TRUE;
    }
    if (!fontIsSet[EDITTAGS_FONT] && fontValid[EDITTAGS_FONT][squareSize]) {
        appData.tagsFont = fontTable[EDITTAGS_FONT][squareSize], fontIsSet[EDITTAGS_FONT] = TRUE;
    }
    if (!fontIsSet[COMMENT_FONT] && fontValid[COMMENT_FONT][squareSize]) {
        appData.commentFont = fontTable[COMMENT_FONT][squareSize], fontIsSet[COMMENT_FONT] = TRUE;
    }
    if (!fontIsSet[MOVEHISTORY_FONT] && fontValid[MOVEHISTORY_FONT][squareSize]) {
        appData.historyFont = fontTable[MOVEHISTORY_FONT][squareSize], fontIsSet[MOVEHISTORY_FONT] = TRUE;
    }
    if (!fontIsSet[GAMELIST_FONT] && fontValid[GAMELIST_FONT][squareSize]) {
        appData.gameListFont = fontTable[GAMELIST_FONT][squareSize], fontIsSet[GAMELIST_FONT] = TRUE;
    }

    appData.font = InsertPxlSize(appData.font, coordFontPxlSize);
    appData.clockFont = InsertPxlSize(appData.clockFont, clockFontPxlSize);
    appData.coordFont = InsertPxlSize(appData.coordFont, coordFontPxlSize);
    appData.icsFont = InsertPxlSize(appData.icsFont, coordFontPxlSize);
    appData.tagsFont = InsertPxlSize(appData.tagsFont, coordFontPxlSize);
    appData.commentFont = InsertPxlSize(appData.commentFont, coordFontPxlSize);
    appData.historyFont = InsertPxlSize(appData.historyFont, coordFontPxlSize);
    appData.gameListFont = InsertPxlSize(appData.gameListFont, coordFontPxlSize);

}

char * InsertPxlSize(char * pattern, int targetPxlSize) {
    char buf[MSG_SIZ];
    snprintf(buf, MSG_SIZ, pattern, targetPxlSize);
    return strdup(buf);
}

/* Entry point used by the Objective-C side, which cannot include args.h. */
void XBParseArguments(int argc, char ** argv) {
    appData.boardSize = "";
    InitAppData(ConvertToLine(argc, argv));
}

void EnsureOnScreen(int * x, int * y, int minX_, int minY_) {}
int MainWindowUp(void) { return DialogExists(BoardWindow); }
void PopUpStartupDialog(void) {}
void PrintCommPortSettings(FILE * f, char * name) {}
void FlashDelay(int flash_delay) {
    if (flash_delay) TimeDelay(flash_delay);
}
