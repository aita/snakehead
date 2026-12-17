(* SPDX-License-Identifier: MIT *)
(* Python's int of any size (the default), or with --no-bigint (build(bigint=False) in the project
   file) the 64-bit int that wraps of SPEC.md 3.3 and 8.1 item 20: one mode for the whole program,
   its modules and the runtime together (docs/design/integers.md, "Turning big integers off").
   The checker folds constants by it, the lowering writes the write barrier on int stores by it,
   and the driver compiles every unit with SNAKEHEAD_BIGINT 0 without it. *)
let bigint = ref true

(* --assert-ranges: every operation the lowering computes as a machine integer because I2 proved
   its range is computed as an int and checked against that range when the program runs
   (snakehead::proven; docs/design/integers.md, C9b): the soundness test of the range rules. *)
let assert_ranges = ref false

(* Eager freeing (docs/design/integers.md section 7): a big integer the compiler shows nothing
   holds any more (a temporary operand of + - * & | ^, the old value of an exclusive local) is
   given back to the collector at once (snakehead::gc::release). --no-eager-free turns it off. *)
let eager_free = ref true
