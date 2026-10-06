/* Calls into JavaScript, the promise job queue, unhandled rejections and
   the exit code. */
#include <stdio.h>
#include <stdlib.h>
#include <gtk/gtk.h>
#include "mr.h"

static int call_depth;
static int exit_code;
static int quit_requested;

/* Rejections without a handler. A handler can still come later in the same
   job run, so we report only after the job queue is empty. */
typedef struct {
    JSValue promise;
    JSValue reason;
} Rejection;
static GPtrArray *rejections;

static void print_error(JSContext *ctx, const char *prefix, JSValueConst err)
{
    const char *msg = JS_ToCString(ctx, err);
    JSValue stack = JS_IsObject(err) ? JS_GetPropertyStr(ctx, err, "stack") : JS_UNDEFINED;
    const char *st = JS_IsString(stack) ? JS_ToCString(ctx, stack) : NULL;
    fprintf(stderr, "%s%s\n%s", prefix, msg ? msg : "(no message)", st ? st : "");
    fflush(stderr);
    if (st)
        JS_FreeCString(ctx, st);
    if (msg)
        JS_FreeCString(ctx, msg);
    JS_FreeValue(ctx, stack);
}

void mr_report_exception(JSContext *ctx)
{
    JSValue e = JS_GetException(ctx);
    print_error(ctx, "Uncaught ", e);
    JS_FreeValue(ctx, e);
    if (mr_test_mode)
        mr_quit(1);
}

static void on_rejection(JSContext *ctx, JSValueConst promise, JSValueConst reason,
                         JS_BOOL is_handled, void *opaque)
{
    guint i;
    if (!is_handled) {
        Rejection *r = g_new(Rejection, 1);
        r->promise = JS_DupValue(ctx, promise);
        r->reason = JS_DupValue(ctx, reason);
        g_ptr_array_add(rejections, r);
        return;
    }
    for (i = 0; i < rejections->len; i++) {
        Rejection *r = g_ptr_array_index(rejections, i);
        if (JS_VALUE_GET_PTR(r->promise) == JS_VALUE_GET_PTR(promise)) {
            JS_FreeValue(ctx, r->promise);
            JS_FreeValue(ctx, r->reason);
            g_free(r);
            g_ptr_array_remove_index(rejections, i);
            return;
        }
    }
}

static void report_rejections(void)
{
    while (rejections->len > 0) {
        Rejection *r = g_ptr_array_index(rejections, 0);
        g_ptr_array_remove_index(rejections, 0);
        print_error(mr_ctx, "Unhandled promise rejection: ", r->reason);
        JS_FreeValue(mr_ctx, r->promise);
        JS_FreeValue(mr_ctx, r->reason);
        g_free(r);
        if (mr_test_mode)
            mr_quit(1);
    }
}

void mr_loop_init(JSRuntime *rt)
{
    rejections = g_ptr_array_new();
    JS_SetHostPromiseRejectionTracker(rt, on_rejection, NULL);
}

/* Run the queued promise jobs, but only when no JavaScript is on the stack:
   a job must not run inside another call. */
void mr_drain_jobs(void)
{
    JSContext *c;
    int r;
    if (call_depth > 0)
        return;
    call_depth++;
    while ((r = JS_ExecutePendingJob(mr_rt, &c)) != 0)
        if (r < 0)
            mr_report_exception(c);
    call_depth--;
    report_rejections();
}

JSValue mr_call(JSValueConst fn, JSValueConst this_val, int argc, JSValueConst *argv)
{
    JSValue r;
    call_depth++;
    r = JS_Call(mr_ctx, fn, this_val, argc, argv);
    call_depth--;
    if (JS_IsException(r)) {
        mr_report_exception(mr_ctx);
        r = JS_UNDEFINED;
    }
    mr_drain_jobs();
    return r;
}

/* Evaluate a module function. Its top-level code is JavaScript on the stack,
   so jobs must not run until it returns. Takes ownership of fn. */
JSValue mr_eval_function(JSContext *ctx, JSValue fn)
{
    JSValue r;
    call_depth++;
    r = JS_EvalFunction(ctx, fn);
    call_depth--;
    return r;
}

void mr_quit(int code)
{
    if (!quit_requested)
        exit_code = code;
    quit_requested = 1;
    if (gtk_main_level() > 0)
        gtk_main_quit();
}

int mr_quit_requested(void) { return quit_requested; }
int mr_exit_code(void) { return exit_code; }
