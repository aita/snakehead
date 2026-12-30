(* SPDX-License-Identifier: MIT *)
(* `del x` of a function's local in dynamic code, where nothing can tell that it ran: x surely has a value there (a statement before it
   in its block assigns it), and is assigned again before anything reads it, or is not read any more. The statement is left out, so that
   the local keeps its type: one that may be unbound is an Any (Semantic.Check). The object is let go of a little later.

   Any other del stays: one a read may follow (CPython's UnboundLocalError), of a name that a nested function has, inside a try. *)

module A = Ast
module W = Ast_walk

let rec names_in (e : A.expr) n = (match e.desc with A.Name m -> m = n | _ -> false) || List.exists (fun c -> names_in c n) (W.children e)
let rec mentions n (s : A.stmt) =
  List.exists (fun e -> names_in e n) (W.stmt_exprs s) || Hashtbl.mem (W.assigned_names [ s ]) n || List.exists (List.exists (mentions n)) (W.blocks s)

(* What the statements do with [n] first: assign it whatever happens, something else, or nothing *)
let first n (b : A.stmt list) =
  match List.find_opt (mentions n) b with
  | None -> `Nothing
  | Some { s = A.Assign ([ { desc = A.Name _; _ } ], v); _ } when not (names_in v n) -> `Assigned
  | Some _ -> `Other

let in_function (f : A.funcdef) : A.funcdef =
  let has_nested = ref false and computed = ref false in
  let rec look (s : A.stmt) =
    (match s.s with A.FunctionDef _ | A.ClassDef _ | A.Global _ | A.Nonlocal _ -> has_nested := true | _ -> ());
    let rec expr (e : A.expr) =
      (match e.desc with
       | A.Lambda _ -> has_nested := true
       | A.Name ("locals" | "vars" | "eval" | "exec" | "dir") -> computed := true
       | _ -> ());
      List.iter expr (W.children e) in
    List.iter expr (W.own_exprs s); List.iter (List.iter look) (W.blocks s) in
  List.iter look f.body;
  if !has_nested || !computed then f
  else
    let rec deletes n (s : A.stmt) = (match s.s with
        | A.Delete ts -> List.exists (fun t -> names_in t n) ts
        | _ -> false) || List.exists (List.exists (deletes n)) (W.blocks s) in
    (* whether [n] is assigned by the statements before, the nearest first, and not deleted since *)
    let rec bound n = function
      | [] -> false
      | { A.s = A.Assign ([ { desc = A.Name m; _ } ], _); _ } :: _ when m = n -> true
      | s :: before -> not (deletes n s) && bound n before in
    (* what follows a block, the nearest first: statements, or a loop's next round (and then what follows the loop) *)
    let rec fine n = function
      | [] -> true
      | `Then b :: more -> (match first n b with `Assigned -> true | `Other -> false | `Nothing -> fine n more)
      | `Again (test, body) :: more -> not (List.exists (fun e -> names_in e n) test) && first n body = `Assigned && fine n more in
    (* (nothing inside a try or a with, whose clauses may read what the statement leaves) *)
    let rec block after before (b : A.stmt list) = match b with
      | [] -> []
      | s :: rest ->
        let here = `Then rest :: after in
        let s = match s.s with
          | A.Delete [ { desc = A.Name n; _ } ] when bound n before && fine n here -> { s with s = A.Pass }
          | A.If (c, x, y) -> { s with s = A.If (c, block here [] x, block here [] y) }
          | A.While (c, x, y) -> { s with s = A.While (c, block (`Again ([ c ], x) :: `Then y :: here) [] x, y) }
          | A.For (t, it, x, y) -> { s with s = A.For (t, it, block (`Again ([ t ], x) :: `Then y :: here) [] x, y) }
          | _ -> s in
        s :: block after (s :: before) rest in
    { f with body = block [] [] f.body }

let module_ (m : A.module_) : A.module_ =
  let any = ref false in
  let rec look (s : A.stmt) = match s.s with
    | A.Delete [ { desc = A.Name _; _ } ] -> any := true
    | A.FunctionDef f -> List.iter look f.body
    | A.ClassDef c -> List.iter look c.cbody
    | _ -> List.iter (List.iter look) (W.blocks s) in
  List.iter look m.body;
  if not !any then m
  else
    let rec stmt (s : A.stmt) = match s.s with
      | A.FunctionDef f -> { s with s = A.FunctionDef (in_function { f with body = List.map stmt f.body }) }
      | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map stmt c.cbody } }
      | _ -> W.map_blocks (List.map stmt) s in
    { A.body = List.map stmt m.body }
