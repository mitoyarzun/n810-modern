/* call() helpers: GTK functions that are not properties or signals. */
#include <string.h>
#include <gtk/gtk.h>
#ifdef MR_HILDON
#include <hildon/hildon-program.h>
#include <hildon/hildon-window.h>
#endif
#include "mr.h"

typedef JSValue (*HelperFn)(JSContext *ctx, GObject *o, int argc, JSValueConst *argv);

static GtkWidget *arg_widget(JSContext *ctx, int argc, JSValueConst *argv, int i, const char *helper)
{
    GObject *o;
    if (i >= argc) {
        JS_ThrowTypeError(ctx, "%s: missing argument %d", helper, i + 1);
        return NULL;
    }
    if (!(o = mr_arg_object(ctx, argv[i])))
        return NULL;
    if (!GTK_IS_WIDGET(o)) {
        JS_ThrowTypeError(ctx, "%s: expected a widget, got a %s", helper, G_OBJECT_TYPE_NAME(o));
        return NULL;
    }
    return GTK_WIDGET(o);
}

static JSValue h_container_add(JSContext *ctx, GObject *o, int argc, JSValueConst *argv)
{
    GtkWidget *child = arg_widget(ctx, argc, argv, 0, "container.add");
    if (!child)
        return JS_EXCEPTION;
    if (gtk_widget_get_parent(child))
        return JS_ThrowTypeError(ctx, "container.add: the %s has a parent already", G_OBJECT_TYPE_NAME(child));
    gtk_container_add(GTK_CONTAINER(o), child);
    return JS_UNDEFINED;
}

static JSValue h_container_index_of(JSContext *ctx, GObject *o, int argc, JSValueConst *argv)
{
    GtkWidget *child = arg_widget(ctx, argc, argv, 0, "container.indexOf");
    GList *list;
    int i;
    if (!child)
        return JS_EXCEPTION;
    list = gtk_container_get_children(GTK_CONTAINER(o));
    i = g_list_index(list, child);
    g_list_free(list);
    return JS_NewInt32(ctx, i);
}

static JSValue h_box_reorder(JSContext *ctx, GObject *o, int argc, JSValueConst *argv)
{
    GtkWidget *child = arg_widget(ctx, argc, argv, 0, "box.reorder");
    int32_t pos;
    if (!child)
        return JS_EXCEPTION;
    if (argc < 2 || !JS_IsNumber(argv[1]) || JS_ToInt32(ctx, &pos, argv[1]))
        return JS_ThrowTypeError(ctx, "box.reorder: the position must be a number");
    gtk_box_reorder_child(GTK_BOX(o), child, pos);
    return JS_UNDEFINED;
}

static JSValue h_scrolled_add(JSContext *ctx, GObject *o, int argc, JSValueConst *argv)
{
    GtkWidget *child = arg_widget(ctx, argc, argv, 0, "scrolled.add");
    if (!child)
        return JS_EXCEPTION;
    /* Tree views and text views scroll by themselves; others need a viewport. */
    if (GTK_WIDGET_GET_CLASS(child)->set_scroll_adjustments_signal)
        gtk_container_add(GTK_CONTAINER(o), child);
    else
        gtk_scrolled_window_add_with_viewport(GTK_SCROLLED_WINDOW(o), child);
    return JS_UNDEFINED;
}

static JSValue h_remove_from_parent(JSContext *ctx, GObject *o, int argc, JSValueConst *argv)
{
    GtkWidget *w = GTK_WIDGET(o);
    GtkWidget *parent = gtk_widget_get_parent(w);
    GtkWidget *grand;
    if (!parent)
        return JS_UNDEFINED;
    grand = gtk_widget_get_parent(parent);
    gtk_container_remove(GTK_CONTAINER(parent), w);
    /* Remove the viewport that scrolled.add made, so the scrolled window is
       empty again. */
    if (GTK_IS_VIEWPORT(parent) && grand && GTK_IS_SCROLLED_WINDOW(grand))
        gtk_container_remove(GTK_CONTAINER(grand), parent);
    return JS_UNDEFINED;
}

static JSValue h_show(JSContext *ctx, GObject *o, int argc, JSValueConst *argv)
{
    gtk_widget_show(GTK_WIDGET(o));
    return JS_UNDEFINED;
}

static JSValue h_hide(JSContext *ctx, GObject *o, int argc, JSValueConst *argv)
{
    gtk_widget_hide(GTK_WIDGET(o));
    return JS_UNDEFINED;
}

static JSValue h_button_clicked(JSContext *ctx, GObject *o, int argc, JSValueConst *argv)
{
    gtk_button_clicked(GTK_BUTTON(o));
    return JS_UNDEFINED;
}

static JSValue h_register_program(JSContext *ctx, GObject *o, int argc, JSValueConst *argv)
{
#ifdef MR_HILDON
    if (HILDON_IS_WINDOW(o))
        hildon_program_add_window(hildon_program_get_instance(), HILDON_WINDOW(o));
#else
    /* The desktop dev host: the size of the tablet's screen. */
    gtk_window_set_default_size(GTK_WINDOW(o), 800, 480);
#endif
    return JS_UNDEFINED;
}

static JSValue h_object_emit(JSContext *ctx, GObject *o, int argc, JSValueConst *argv)
{
    const char *name;
    guint id, i;
    GQuark detail;
    GSignalQuery q;
    GValue *params;
    GValue ret = { 0 };
    GType rtype;
    JSValue result = JS_UNDEFINED;
    int bad = 0;
    if (argc < 1 || !(name = JS_ToCString(ctx, argv[0])))
        return JS_ThrowTypeError(ctx, "object.emit: give the signal name");
    if (!g_signal_parse_name(name, G_OBJECT_TYPE(o), &id, &detail, TRUE)) {
        JS_ThrowTypeError(ctx, "%s has no signal '%s'", G_OBJECT_TYPE_NAME(o), name);
        JS_FreeCString(ctx, name);
        return JS_EXCEPTION;
    }
    JS_FreeCString(ctx, name);
    g_signal_query(id, &q);
    if ((guint)(argc - 1) != q.n_params)
        return JS_ThrowTypeError(ctx, "signal '%s' takes %u arguments", q.signal_name, q.n_params);
    params = g_new0(GValue, q.n_params + 1);
    g_value_init(&params[0], G_OBJECT_TYPE(o));
    g_value_set_object(&params[0], o);
    for (i = 0; i < q.n_params && !bad; i++) {
        g_value_init(&params[i + 1], q.param_types[i] & ~G_SIGNAL_TYPE_STATIC_SCOPE);
        bad = mr_js_to_gvalue(ctx, argv[i + 1], &params[i + 1], NULL, q.signal_name) < 0;
    }
    if (!bad) {
        rtype = q.return_type & ~G_SIGNAL_TYPE_STATIC_SCOPE;
        if (rtype != G_TYPE_NONE)
            g_value_init(&ret, rtype);
        g_signal_emitv(params, id, detail, rtype != G_TYPE_NONE ? &ret : NULL);
        if (rtype != G_TYPE_NONE) {
            result = mr_gvalue_to_js(ctx, &ret, 0);
            g_value_unset(&ret);
        }
    }
    for (i = 0; i <= q.n_params; i++)
        if (G_IS_VALUE(&params[i]))
            g_value_unset(&params[i]);
    g_free(params);
    return bad ? JS_EXCEPTION : result;
}

/* GLib 2.12 has no g_object_get_type(). */
static GType object_type(void)
{
    return G_TYPE_OBJECT;
}

static const struct {
    const char *name;
    GType (*type)(void);
    HelperFn fn;
    gboolean emits; /* runs JavaScript: not counted as GTK time */
} helpers[] = {
    { "container.add", gtk_container_get_type, h_container_add, FALSE },
    { "container.indexOf", gtk_container_get_type, h_container_index_of, FALSE },
    { "box.reorder", gtk_box_get_type, h_box_reorder, FALSE },
    { "scrolled.add", gtk_scrolled_window_get_type, h_scrolled_add, FALSE },
    { "widget.removeFromParent", gtk_widget_get_type, h_remove_from_parent, FALSE },
    { "widget.show", gtk_widget_get_type, h_show, FALSE },
    { "widget.hide", gtk_widget_get_type, h_hide, FALSE },
    { "button.clicked", gtk_button_get_type, h_button_clicked, TRUE },
    { "window.registerProgram", gtk_window_get_type, h_register_program, FALSE },
    { "object.emit", object_type, h_object_emit, TRUE },
};

JSValue mr_call_helper(JSContext *ctx, GObject *o, const char *name, int argc, JSValueConst *argv)
{
    guint i;
    double t0;
    JSValue r;
    for (i = 0; i < G_N_ELEMENTS(helpers); i++) {
        if (strcmp(helpers[i].name, name))
            continue;
        if (!g_type_is_a(G_OBJECT_TYPE(o), helpers[i].type()))
            return JS_ThrowTypeError(ctx, "helper '%s' needs a %s, got a %s", name,
                                     g_type_name(helpers[i].type()), G_OBJECT_TYPE_NAME(o));
        t0 = mr_now_ms();
        r = helpers[i].fn(ctx, o, argc, argv);
        if (!helpers[i].emits)
            mr_bridge_ms += mr_now_ms() - t0;
        return r;
    }
    return JS_ThrowTypeError(ctx, "maemo:gobject has no helper '%s'", name);
}
