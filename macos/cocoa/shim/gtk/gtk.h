/*
 * The few GTK names that XBoard's shared sources mention, for the Cocoa front
 * end.  draw.c asks a widget to repaint; xboard.h declares pointers.
 */
#ifndef XB_GTK_SHIM_H
#define XB_GTK_SHIM_H

#include <cairo.h>
#include <glib-object.h>

typedef struct _XBGtkWidget GtkWidget;
typedef struct _GdkPixbuf GdkPixbuf;
typedef struct _XBGtkAccelGroup GtkAccelGroup;

#define GTK_WIDGET(w) ((GtkWidget *)(w))
#define GTK_IS_WIDGET(w) ((w) != NULL)
#define GTK_CHECK_VERSION(a, b, c) 1

void gtk_widget_queue_draw_area(GtkWidget * widget, int x, int y, int w, int h);

#endif
