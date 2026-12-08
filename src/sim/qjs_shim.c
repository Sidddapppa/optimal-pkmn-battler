#include "qjs_shim.h"
#include "quickjs.h"

#include <stdlib.h>
#include <string.h>

struct PkmnQjsCtx {
    JSRuntime *rt;
    JSContext *ctx;
};

static char *dup_mem(const char *src, size_t len) {
    char *dst = (char *)malloc(len + 1);
    if (!dst) return NULL;
    if (len > 0) memcpy(dst, src, len);
    dst[len] = '\0';
    return dst;
}

static char *extract_exception(JSContext *ctx) {
    JSValue exc = JS_GetException(ctx);
    const char *msg = JS_ToCString(ctx, exc);
    const char *stack = NULL;
    JSValue stack_val = JS_UNDEFINED;

    if (JS_IsError(exc) || JS_IsObject(exc)) {
        stack_val = JS_GetPropertyStr(ctx, exc, "stack");
        if (!JS_IsUndefined(stack_val) && !JS_IsNull(stack_val)) {
            stack = JS_ToCString(ctx, stack_val);
        }
    }

    size_t msg_len = msg ? strlen(msg) : 0;
    size_t stack_len = stack ? strlen(stack) : 0;
    char *result = NULL;

    if (stack && stack_len > 0) {
        size_t total = msg_len + 1 + stack_len;
        result = (char *)malloc(total + 1);
        if (result) {
            if (msg_len > 0) memcpy(result, msg, msg_len);
            result[msg_len] = '\n';
            memcpy(result + msg_len + 1, stack, stack_len);
            result[total] = '\0';
        }
    } else if (msg) {
        result = dup_mem(msg, msg_len);
    } else {
        result = dup_mem("Unknown JS exception", 20);
    }

    if (msg) JS_FreeCString(ctx, msg);
    if (stack) JS_FreeCString(ctx, stack);
    JS_FreeValue(ctx, stack_val);
    JS_FreeValue(ctx, exc);
    return result;
}

static int drain_jobs(JSRuntime *rt, char **err_str) {
    JSContext *job_ctx = NULL;
    int ret;
    while ((ret = JS_ExecutePendingJob(rt, &job_ctx)) > 0) {
        /* continue draining */
    }
    if (ret < 0) {
        if (err_str && job_ctx) {
            *err_str = extract_exception(job_ctx);
        }
        return -1;
    }
    return 0;
}

static int value_to_out(JSContext *ctx, JSValue val, char **out_str, size_t *out_len, char **err_str) {
    if (JS_IsException(val)) {
        if (err_str) *err_str = extract_exception(ctx);
        return -1;
    }

    if (out_str) {
        if (JS_IsUndefined(val) || JS_IsNull(val)) {
            *out_str = dup_mem("", 0);
            if (out_len) *out_len = 0;
        } else {
            size_t len = 0;
            const char *cstr = JS_ToCStringLen(ctx, &len, val);
            if (!cstr) {
                JS_FreeValue(ctx, val);
                if (err_str) *err_str = extract_exception(ctx);
                return -1;
            }
            *out_str = dup_mem(cstr, len);
            if (out_len) *out_len = len;
            JS_FreeCString(ctx, cstr);
        }
    }

    JS_FreeValue(ctx, val);
    return 0;
}

PkmnQjsCtx *pkmn_qjs_new(void) {
    PkmnQjsCtx *handle = (PkmnQjsCtx *)calloc(1, sizeof(PkmnQjsCtx));
    if (!handle) return NULL;

    handle->rt = JS_NewRuntime();
    if (!handle->rt) {
        free(handle);
        return NULL;
    }

    /* Generous stack size for deep Pokemon Showdown battle/dex recursion */
    JS_SetMaxStackSize(handle->rt, 8 * 1024 * 1024);

    handle->ctx = JS_NewContext(handle->rt);
    if (!handle->ctx) {
        JS_FreeRuntime(handle->rt);
        free(handle);
        return NULL;
    }

    return handle;
}

void pkmn_qjs_free(PkmnQjsCtx *handle) {
    if (!handle) return;
    if (handle->ctx) JS_FreeContext(handle->ctx);
    if (handle->rt) JS_FreeRuntime(handle->rt);
    free(handle);
}

int pkmn_qjs_eval(
    PkmnQjsCtx *handle,
    const char *code,
    size_t code_len,
    const char *filename,
    char **out_str,
    size_t *out_len,
    char **err_str
) {
    if (out_str) *out_str = NULL;
    if (out_len) *out_len = 0;
    if (err_str) *err_str = NULL;

    JSValue val = JS_Eval(handle->ctx, code, code_len, filename ? filename : "<eval>", JS_EVAL_TYPE_GLOBAL);
    int rc = value_to_out(handle->ctx, val, out_str, out_len, err_str);
    if (rc != 0) return rc;

    if (drain_jobs(handle->rt, err_str) != 0) {
        if (out_str && *out_str) {
            free(*out_str);
            *out_str = NULL;
        }
        if (out_len) *out_len = 0;
        return -1;
    }
    return 0;
}

int pkmn_qjs_call_bridge(
    PkmnQjsCtx *handle,
    const char *fn_name,
    const char *const *args,
    const size_t *arg_lens,
    int argc,
    char **out_str,
    size_t *out_len,
    char **err_str
) {
    if (out_str) *out_str = NULL;
    if (out_len) *out_len = 0;
    if (err_str) *err_str = NULL;

    JSValue global = JS_GetGlobalObject(handle->ctx);
    JSValue bridge = JS_GetPropertyStr(handle->ctx, global, "__pkmnBridge");
    JS_FreeValue(handle->ctx, global);

    if (JS_IsUndefined(bridge) || JS_IsNull(bridge)) {
        JS_FreeValue(handle->ctx, bridge);
        if (err_str) *err_str = dup_mem("__pkmnBridge is not initialized", 31);
        return -1;
    }

    JSValue fn = JS_GetPropertyStr(handle->ctx, bridge, fn_name);
    if (!JS_IsFunction(handle->ctx, fn)) {
        JS_FreeValue(handle->ctx, fn);
        JS_FreeValue(handle->ctx, bridge);
        if (err_str) *err_str = dup_mem("Bridge function not found", 25);
        return -1;
    }

    JSValue *js_args = NULL;
    if (argc > 0) {
        js_args = (JSValue *)malloc(sizeof(JSValue) * (size_t)argc);
        if (!js_args) {
            JS_FreeValue(handle->ctx, fn);
            JS_FreeValue(handle->ctx, bridge);
            if (err_str) *err_str = dup_mem("Out of memory", 13);
            return -1;
        }
        for (int i = 0; i < argc; i++) {
            js_args[i] = JS_NewStringLen(handle->ctx, args[i], arg_lens[i]);
        }
    }

    JSValue res = JS_Call(handle->ctx, fn, bridge, argc, js_args);

    if (js_args) {
        for (int i = 0; i < argc; i++) {
            JS_FreeValue(handle->ctx, js_args[i]);
        }
        free(js_args);
    }
    JS_FreeValue(handle->ctx, fn);
    JS_FreeValue(handle->ctx, bridge);

    int rc = value_to_out(handle->ctx, res, out_str, out_len, err_str);
    if (rc != 0) return rc;

    if (drain_jobs(handle->rt, err_str) != 0) {
        if (out_str && *out_str) {
            free(*out_str);
            *out_str = NULL;
        }
        if (out_len) *out_len = 0;
        return -1;
    }
    return 0;
}

void pkmn_qjs_free_str(char *s) {
    free(s);
}
