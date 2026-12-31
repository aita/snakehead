/* SPDX-License-Identifier: MIT */
/* The roots of an OCaml program: the values that each of its compiled modules holds at its top (program_state.ml). */
#define CAML_INTERNALS
#include <caml/alloc.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <stdint.h>

extern value *caml_globals[];
extern intnat caml_globals_inited;

/* The blocks of all modules, in the order in which they were linked */
CAMLprim value snk_state_globals(value unit) {
    CAMLparam1(unit);
    CAMLlocal2(list, cell);
    list = Val_emptylist;
    for (intnat i = 0; i < caml_globals_inited && caml_globals[i] != 0; i++)
        for (value *glob = caml_globals[i]; *glob != 0; glob++) {
            cell = caml_alloc_small(2, 0);
            Field(cell, 0) = *glob;
            Field(cell, 1) = list;
            list = cell;
        }
    CAMLreturn(list);
}

/* Where a block is: its address, which stands still for one of the major heap */
CAMLprim value snk_state_address(value v) { return Val_long((intnat)((uintnat)v >> 3)); }

/* How far a block of static data is from the first module's: the same in every run */
CAMLprim value snk_state_offset(value v) { return Val_long((intnat)v - (intnat)caml_globals); }
