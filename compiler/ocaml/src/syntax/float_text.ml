(* SPDX-License-Identifier: MIT *)
(* A float that the compiler has computed, as the text of a literal: of Python and of C++ alike. *)

(* An exponent of two digits at least, as C has it: the library behind Printf on Windows writes three (1e-010), and what
   the compiler writes is the same on every system. *)
let short_exponent text =
  match String.index_opt text 'e' with
  | Some at when at + 2 < String.length text ->
    let digits = String.sub text (at + 2) (String.length text - at - 2) in
    let rec from i = if i + 2 < String.length digits && digits.[i] = '0' then from (i + 1) else i in
    let i = from 0 in
    String.sub text 0 (at + 2) ^ String.sub digits i (String.length digits - i)
  | _ -> text

(* The literal of [f], which is finite: 17 digits, which give the same float again, and a point or an exponent. *)
let literal f =
  let text = short_exponent (Printf.sprintf "%.17g" f) in
  if String.contains text '.' || String.contains text 'e' then text else text ^ ".0"
