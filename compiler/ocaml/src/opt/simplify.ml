(* SPDX-License-Identifier: MIT *)
(* simplify: conditions that are constants, and statements no path reaches.

   Lemma (constant condition). `if True: A else: B` runs A and nothing else, `while False: A` nothing:
   the constant reads nothing and raises nothing. Precondition: what is dropped holds no yield
   (a generator is suspended where its yields are) and no nested function (its definition is listed
   with the module's, and lowered with what it captures).

   Lemma (dead statement). After a return, raise, break or continue no statement of the same block
   runs. The same precondition. A comprehension's own block is left whole: its last statements may
   be all that declares the local it gives.

   Lemma (a test of bytes that are there). The test the checker writes before a word of bytes is read or
   written (Semantic.Struct_expand) compares ints with `<=`. Where their ranges show each comparison to
   hold, the branch it guards runs always. The operands compute on locals, constants and lengths: they
   have no effect and raise nothing.

   With threads: what is dropped never ran, and what is left reads what it read. *)

open Hir
open Rewrite

let removable (b : stmt list) =
  if Semantic.Cpp_shape.has_yield b then refuse "what it drops holds a yield";
  let closure = ref false in
  iter_exprs (fun x -> match x.e with Closure _ -> closure := true | _ -> ()) b;
  if !closure then refuse "what it drops holds a nested function"

(* The module variables [b] assigns stay declared: the C++ declares one, and its flag, by the assignments of the
   module's top (Decls.module_vars), and a function may read it. [all]: also one the top leaves assigned at its end,
   which another statement assigns unless the end is never reached. *)
let keeps_variables ~all (b : stmt list) =
  let check (v : var) = if v.vglobal <> None && (all || v.vmaybe) then refuse "what it drops assigns a module variable" in
  List.iter (iter_stmt (fun (s : stmt) -> List.iter check (binds s))) b

let leaves (s : stmt) = match s.s with Return _ | Raise _ | Break | Continue -> true | _ -> false

let body cx (b : stmt list) =
  let holding x = [ stmt_at x.loc (ExprStmt x) ] in
  let rec expr (x : expr) =
    let x = map_children expr (block ~comp:true) x in
    let drops ys = List.iter (fun y -> removable (holding y)) ys in
    match x.e with
    | Not { e = Bool b; _ } -> candidate cx ~at:x.loc ~what:"a constant condition" ~keep:x (fun () -> { x with e = Bool (not b) })
    | Truth ({ e = Bool _; _ } as y) -> candidate cx ~at:x.loc ~what:"a constant condition" ~keep:x (fun () -> y)
    | IfExp ({ e = Bool c; _ }, a, b) when equal_ty a.ty x.ty && equal_ty b.ty x.ty ->
      candidate cx ~at:x.loc ~what:"a constant condition" ~keep:x (fun () -> drops [ (if c then b else a) ]; if c then a else b)
    | (And ys | Or ys) when x.ty = TBool && List.exists (fun (y : expr) -> match y.e with Bool _ -> true | _ -> false) ys ->
      (* a constant that decides ends the test; one that does not is no test *)
      let decides = match x.e with Or _ -> true | _ -> false in
      let rec go = function
        | [] -> ([], [])
        | ({ e = Bool b; _ } as y) :: rest -> if b = decides then ([ y ], rest) else go rest
        | y :: rest -> let kept, dropped = go rest in (y :: kept, dropped) in
      let kept, dropped = go ys in
      if List.length kept = List.length ys then x
      else
        candidate cx ~at:x.loc ~what:"a constant condition" ~keep:x (fun () ->
            drops dropped;
            match kept with
            | [] -> { x with e = Bool (not decides) }
            | [ y ] -> y
            | ys -> { x with e = (match x.e with Or _ -> Or ys | _ -> And ys) })
    | _ -> x
  and block ?(comp = false) (b : stmt list) =
    let after = List.concat_map stmt b in
    let after = if comp then after else live after in
    if after = [] && b <> [] then [ stmt_at (List.hd b).sloc Pass ] else after
  (* the statements of a block some path reaches *)
  and live = function
    | s :: (next :: _ as rest) when leaves s ->
      candidate cx ~at:next.sloc ~what:"statements after a jump" ~keep:(s :: rest) (fun () -> removable rest; keeps_variables ~all:true rest; [ s ])
    | s :: rest -> s :: live rest
    | [] -> []
  and stmt (s : stmt) =
    match s.s with
    | If ({ e = And cs; _ }, a, b) when Semantic.Struct_expand.slow_path b && List.for_all holds cs ->
      candidate cx ~at:s.sloc ~what:"a test of bytes that are there" ~keep:(plainly s) (fun () -> removable b; block a)
    | _ -> plainly s
  (* a comparison the ranges of its sides answer *)
  and holds (c : expr) =
    match c.e with
    | Compare (Syntax.Ast.LtE, x, y) when x.ty = TInt && y.ty = TInt -> Semantic.Effects.always_le x y
    | _ -> false
  and plainly (s : stmt) =
    let s = map_stmt expr (fun b -> block b) s in
    match s.s with
    | If ({ e = Bool c; _ }, a, b) ->
      candidate cx ~at:s.sloc ~what:"a constant condition" ~keep:[ s ] (fun () ->
          let dropped = if c then b else a in
          removable dropped;
          keeps_variables ~all:false dropped;
          if c then a else b)
    | While ({ e = Bool false; _ }, b) -> candidate cx ~at:s.sloc ~what:"a constant condition" ~keep:[ s ] (fun () -> removable b; keeps_variables ~all:false b; [])
    | _ -> [ s ] in
  block b

let rewrite = { name = "simplify"; body }
