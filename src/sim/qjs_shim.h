#ifndef PKMN_QJS_SHIM_H
#define PKMN_QJS_SHIM_H

#include <stddef.h>

typedef struct PkmnQjsCtx PkmnQjsCtx;

PkmnQjsCtx *pkmn_qjs_new(void);
void pkmn_qjs_free(PkmnQjsCtx *ctx);

/*
 * Evaluates JS code in the global scope and drains pending microtasks.
 * Returns 0 on success (with result converted to string in *out_str if non-NULL),
 * or -1 on error (with error message + stack in *err_str if non-NULL).
 * Caller must free *out_str and *err_str using pkmn_qjs_free_str().
 */
int pkmn_qjs_eval(
    PkmnQjsCtx *ctx,
    const char *code,
    size_t code_len,
    const char *filename,
    char **out_str,
    size_t *out_len,
    char **err_str
);

/*
 * Calls globalThis.__pkmnBridge[fn_name](arg0, arg1, ...) where each arg is a UTF-8 string.
 * Returns 0 on success, -1 on error.
 * Caller must free *out_str and *err_str using pkmn_qjs_free_str().
 */
int pkmn_qjs_call_bridge(
    PkmnQjsCtx *ctx,
    const char *fn_name,
    const char *const *args,
    const size_t *arg_lens,
    int argc,
    char **out_str,
    size_t *out_len,
    char **err_str
);

void pkmn_qjs_free_str(char *s);

#endif /* PKMN_QJS_SHIM_H */
