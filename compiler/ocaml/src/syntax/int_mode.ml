(* SPDX-License-Identifier: MIT *)
(* The size of int: Python's, of any size (the default), or with int = 64, 32 or "native"
   (int in [build] of the project file) an integer of N bits that wraps, SPEC.md 3.3 and 8.1 item 20:
   one mode for the whole program, its modules and the runtime together (docs/design/int-size.md).
   The checker folds constants by it, the lowering writes the write barrier on int stores and the
   machine integers' type by it, and the driver compiles every unit with SNAKEHEAD_INT_BITS N. *)
let bigint = ref true

(* The bits of an int that is not of any size (bigint false): 64 or 32. *)
let bits = ref 64

(* What the option and the project file say. *)
type size = Big | Bits of int | Native

(* native's bits: 64 for every target the compiler builds for itself (WebAssembly's arithmetic is
   64-bit too); -X native-bits=32 from the build of a board whose pointers are 32 bits. *)
let native_bits = ref 64

let set = function
  | Big -> bigint := true; bits := 64
  | Bits n -> bigint := false; bits := n
  | Native -> bigint := false; bits := !native_bits

let size_of_text = function
  | "big" -> Some Big | "native" -> Some Native | "64" -> Some (Bits 64) | "32" -> Some (Bits 32) | _ -> None

(* Whether an int has 32 bits. *)
let narrow () = (not !bigint) && !bits = 32

(* The smallest and the largest int64 an int holds, and whether it holds one. *)
let min_value () = if narrow () then -0x8000_0000L else Int64.min_int
let max_value () = if narrow () then 0x7FFF_FFFFL else Int64.max_int
let fits v = Int64.compare v (min_value ()) >= 0 && Int64.compare v (max_value ()) <= 0

(* An int operation's result, computed on 64 bits, as an int of the mode's size. OCaml's own
   arithmetic wraps it at 64. *)
let wrap v = if narrow () then Int64.of_int32 (Int64.to_int32 v) else v

(* The bits of the machine integers that hold an int, for messages. *)
let word_bits () = if narrow () then 32 else 64

(* -X assert-ranges: every operation the lowering computes as a machine integer because I2 proved
   its range is computed as an int and checked against that range when the program runs
   (snakehead::proven; docs/design/integers.md, C9b): the soundness test of the range rules. *)
let assert_ranges = ref false

(* Eager freeing (docs/design/integers.md section 7): a big integer the compiler shows nothing
   holds any more (a temporary operand of + - * & | ^, the old value of an exclusive local) is
   given back to the collector at once (snakehead::gc::release). -X no-eager-free turns it off. *)
let eager_free = ref true
