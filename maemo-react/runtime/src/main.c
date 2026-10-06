/* maemo-react-host: runs a React application module on GTK. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <gtk/gtk.h>
#include "mr.h"

JSRuntime *mr_rt;
JSContext *mr_ctx;
int mr_test_mode;

static void usage(void)
{
    fprintf(stderr,
            "usage: maemo-react-host <module.js> [args...]\n"
            "       maemo-react-host --test <module.js> [args...]\n");
    exit(2);
}

static gboolean test_timeout(gpointer data)
{
    fprintf(stderr, "TIMEOUT: the test did not call quit() in 120 s\n");
    exit(124);
    return FALSE;
}

int main(int argc, char **argv)
{
    int first = 1;

    if (argc < 2)
        usage();
    if (!strcmp(argv[1], "--test")) {
        mr_test_mode = 1;
        first = 2;
    }
    if (first >= argc)
        usage();

    if (!gtk_init_check(&argc, &argv)) {
        fprintf(stderr, "maemo-react-host: cannot open the display. "
                        "Set DISPLAY=:0, or start the application on the tablet.\n");
        return 1;
    }
    if (mr_test_mode) {
        /* In tests, a GTK critical warning is a failure. */
        g_log_set_always_fatal(G_LOG_LEVEL_CRITICAL);
        g_timeout_add(120000, test_timeout, NULL);
    }

    mr_rt = JS_NewRuntime();
    JS_SetMaxStackSize(mr_rt, 1024 * 1024);
    mr_ctx = JS_NewContext(mr_rt);
    mr_loop_init(mr_rt);
    mr_console_init(mr_ctx);
    mr_timers_init(mr_ctx);
    mr_loader_init(mr_rt);
    mr_register_module("maemo:app", mr_init_app);
    mr_app_set_args(argc - first, argv + first);

    if (mr_run_module_file(mr_ctx, argv[first]) < 0)
        return 1;
    if (!mr_quit_requested())
        gtk_main();
    /* Do not free the runtime: closures that GTK still holds keep JS
       objects, and JS_FreeRuntime asserts that none are left. */
    return mr_exit_code();
}
