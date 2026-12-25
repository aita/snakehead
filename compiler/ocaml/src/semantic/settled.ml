(* SPDX-License-Identifier: MIT *)
(* Answers about an expression (its level, whether it can fail, whether its C++ needs statements
   before it...) remembered while the lowering runs, when nothing they depend on changes any more.

   The lowering asks them of every operand, and each walks the operand: in a chain, a + b + c + ...,
   whose left operand is the chain before it, that was quadratic for one question and cubic for
   needs_pre, which asks the others at each level. The last few answers are enough: an operand is
   asked about right after its own operands were. Compared by address: an expression has one place in
   the program. Before the lowering (the fixed points of Effects and Levels) nothing is remembered. *)

open Hir

let lowering = ref false

type 'a answers = { asked : expr array; given : 'a option array; mutable next : int }

let size = 16
let nothing : expr = { e = None_; ty = TNone; loc = Syntax.Ast.no_loc }
let clears : (unit -> unit) list ref = ref []

let answers () =
  let t = { asked = Array.make size nothing; given = Array.make size None; next = 0 } in
  clears := (fun () -> Array.fill t.asked 0 size nothing; Array.fill t.given 0 size None) :: !clears;
  t

let ask t (e : expr) (f : unit -> 'a) : 'a =
  match e.e with
  | _ when not !lowering -> f ()
  | Local _ | Self | Int _ | Float _ | Bool _ | Str _ | None_ | Const _ -> f ()
  | _ ->
    let rec find i = if i = size then None else if t.asked.(i) == e then t.given.(i) else find (i + 1) in
    match find 0 with
    | Some v -> v
    | None ->
      let v = f () in
      t.asked.(t.next) <- e;
      t.given.(t.next) <- Some v;
      t.next <- (t.next + 1) mod size;
      v

(* To call where the lowering itself changes what the answers depend on: a loop's body lowered a
   second time, its counter no longer a machine integer (var.raw). *)
let forget () = List.iter (fun c -> c ()) !clears

(* [f ()], the lowering of a module or of a part of one. *)
let during f =
  let was = !lowering in
  if not was then forget ();
  lowering := true;
  Fun.protect ~finally:(fun () -> lowering := was; if not was then forget ()) f
