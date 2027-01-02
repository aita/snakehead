(* SPDX-License-Identifier: MIT *)
(* The compiler's HIR in the terms of the HIR the Rocq proofs are about (formal/theories), and the
   verified checker and interpreter run on it: `snakehead-formal check` and `interp`.

   The Rocq HIR is a slice of the compiler's: int, bool, None, str, plain classes of those fields with
   `C | None` and their methods, module functions, if / while / try and the built-in exceptions it models. A
   function wholly inside the slice is translated, its locals numbered as the proofs number them
   (its parameters, then the other locals in the order they appear); one that uses anything
   else, or calls a function outside the slice, is left out with the reason. The translated
   functions are checked together: a function the verified checker rejects is one the
   compiler accepted that the proofs do not cover (the checker is stricter in places, e.g. a
   handler starts with no narrowing).

   For `check`, a call the slice cannot express whose arguments it can is taken as an
   opaque construct (XOpaque, Syntax.v): the proofs take on trust only what the construct
   promises (what it may raise, which arguments it keeps), and check the rest of the function.
   Each function with such parts is checked twice: with their worst case (anything raised, every
   argument that may hold a reference kept), and with the compiler's own raise sets and escape
   summaries for them; the report says which held.

   It is made of the files below, each of which uses only those before it; what runs the interpreter is here. *)

(* Every match here is exhaustive with no catch-all over a variant (warnings 4 and 8 are
   errors): a constructor added to the HIR stops the build until this file decides about it.
   A match marked [@warning "-4"] keeps only wildcards inside constructor arguments (any value
   there). *)
[@@@warning "@4@8@11@12"]

open Hir
include Bridge_base
include Bridge_expr
include Bridge_stmt
include Bridge_program
include Bridge_checks
include Bridge_inference
module F = Formal_hir

(* -- the interpreter ----------------------------------------------------------------- *)

(* A printed value's text: str()'s, as the verified interpreter defines it (Semantics.text). *)
let show (v : F.value) = match F.text v with Some cps -> utf_8 cps | None -> "<object>"

(* What the program printed, newest last. *)
let printed (h : F.heap) = List.rev_map (fun vs -> String.concat " " (List.map show vs)) h.out

type run = Finished of string list | Raised of string list * string | Not_run of string

(* Runs the program's start (its initialisation and main), or its main, through the verified
   interpreter: what it printed, and the exception it ended with. The functions inside the
   slice are checked first, so the interpreter cannot get stuck. *)
let run (p : program) : run =
  let entry = match List.find_opt (fun (f : func) -> f.name = "$start") (program_funcs p) with
    | Some f -> Some f
    | None -> p.root.main in
  match entry with
  | None -> Not_run "the program has nothing to run"
  | Some f ->
    let sl = slice ~run:true p in
    (match unit_index { sl.env with funcs = sl.inside } (UFunc f) with
     | None ->
       (* the reasons at the bottom: the functions outside for themselves, not for a call *)
       let env = { sl.env with funcs = sl.inside } in
       let whys = List.filter_map (fun u ->
           if List.memq u sl.inside then None
           else match unit_fn env u with
             | _ -> None
             | exception Outside why ->
               if String.starts_with ~prefix:"a call of" why then None else Some (unit_name u ^ ": " ^ why)) sl.all in
       let why = match unit_fn env (UFunc f) with _ -> "?" | exception Outside why -> why in
       Not_run (Printf.sprintf "%s is outside the slice (%s)%s" f.name why
                  (String.concat "" (List.map (fun w -> "
  " ^ w) whys)))
     | Some i ->
       match F.call sl.fp F.no_opq max_int i [] F.empty_heap with
         | F.Ok (_, h) -> Finished (printed h)
         | F.Exn (x, h) -> Raised (printed h, exc_name x)
         | F.Halt (_, _) -> Not_run "a fatal error"
         | F.Timeout -> Not_run "out of fuel"
         | F.Stuck -> Not_run "stuck: the interpreter met a value it cannot use here")
