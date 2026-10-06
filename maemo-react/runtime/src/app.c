/* maemo:app -- quit(code), args, version, platform. */
#include "mr.h"

static int app_argc;
static char **app_argv;

void mr_app_set_args(int argc, char **argv)
{
    app_argc = argc;
    app_argv = argv;
}

static JSValue js_quit(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv)
{
    int32_t code = 0;
    if (argc > 0 && !JS_IsUndefined(argv[0]) && JS_ToInt32(ctx, &code, argv[0]))
        return JS_EXCEPTION;
    mr_quit(code);
    return JS_UNDEFINED;
}

static const JSCFunctionListEntry app_funcs[] = {
    JS_CFUNC_DEF("quit", 1, js_quit),
    JS_PROP_STRING_DEF("version", MR_VERSION, 0),
    JS_PROP_STRING_DEF("platform", MR_PLATFORM, 0),
};

static int app_init(JSContext *ctx, JSModuleDef *m)
{
    JSValue args = JS_NewArray(ctx);
    int i;
    for (i = 0; i < app_argc; i++)
        JS_SetPropertyUint32(ctx, args, i, JS_NewString(ctx, app_argv[i]));
    JS_SetModuleExport(ctx, m, "args", args);
    return JS_SetModuleExportList(ctx, m, app_funcs, G_N_ELEMENTS(app_funcs));
}

JSModuleDef *mr_init_app(JSContext *ctx, const char *name)
{
    JSModuleDef *m = JS_NewCModule(ctx, name, app_init);
    if (!m)
        return NULL;
    JS_AddModuleExportList(ctx, m, app_funcs, G_N_ELEMENTS(app_funcs));
    JS_AddModuleExport(ctx, m, "args");
    return m;
}
