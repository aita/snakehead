(* Python's int of any size (the default), or with --no-bigint (build(bigint=False) in the project
   file) the 64-bit int that wraps of SPEC.md 3.3 and 8.1 item 20: one mode for the whole program,
   its modules and the runtime together (docs/design/integers.md, "Turning big integers off").
   The checker folds constants by it, the lowering writes the write barrier on int stores by it,
   and the driver compiles every unit with SNAKEHEAD_BIGINT 0 without it. *)
let bigint = ref true
