(* SPDX-License-Identifier: MIT *)
(* Attributes of the functions that Function_attrs leaves, in dynamic code: a nested one's, a decorated one's.

   A name that a def binds is the function itself to the compiler, and a value made of it at each read, which could keep nothing.
   A def whose name is given an attribute in its scope gets a decorator more, which gives back the function: so the name is a variable
   that holds one object (Decorate), and that keeps its attributes (runtime/src/dynamic.cpp, runtime/vm/dynamic.inc: FuncObj, FnObj).
   One whose name's __doc__ is read has the text of its own as that attribute. *)

module A = Ast
module W = Ast_walk

let kept = "_snk_kept" and documented = "_snk_documented"

(* One that the function keeps for the program; f.__name__, f.__defaults__ and the like are the function's own, and storing one is refused *)
let own_attribute n = n = "__doc__" || not (String.starts_with ~prefix:"__" n && String.ends_with ~suffix:"__" n)

(* The names given an attribute in [body], in the functions in it too, and those whose __doc__ is read *)
let given (body : A.stmt list) =
  let found = Hashtbl.create 4 and asked = Hashtbl.create 4 in
  let rec target (t : A.expr) = match t.desc with
    | A.Attribute ({ desc = A.Name n; _ }, x) when own_attribute x -> Hashtbl.replace found n ()
    | A.Tuple ts | A.List ts -> List.iter target ts
    | A.Starred t -> target t
    | _ -> () in
  let rec expr (e : A.expr) =
    (match e.desc with
     | A.Call ({ desc = A.Name "setattr"; _ }, { desc = A.Name n; _ } :: _, _) -> Hashtbl.replace found n ()
     | A.Attribute ({ desc = A.Name n; _ }, "__doc__") -> Hashtbl.replace asked n ()
     | _ -> ());
    List.iter expr (W.children e) in
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.Assign (ts, _) -> List.iter target ts
     | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) | A.For (t, _, _, _) -> target t
     | _ -> ());
    List.iter expr (W.own_exprs s);
    match s.s with
    | A.FunctionDef f -> List.iter stmt f.body
    | A.ClassDef c -> List.iter stmt c.cbody
    | _ -> List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt body;
  (found, asked)

let module_ (m : A.module_) : A.module_ =
  let used = ref [] in
  let use n = if not (List.mem n !used) then used := n :: !used in
  let rec scope (body : A.stmt list) =
    let found, asked = given body in
    let rec stmt (s : A.stmt) = match s.s with
      | A.FunctionDef f ->
        (* (above the others: the name is what the last of them gives) *)
        let e desc = A.mk desc s.sloc in
        let above = if Hashtbl.mem found f.fname then (use kept; [ e (A.Name kept) ]) else [] in
        let doc = match f.body with { A.s = A.Expr { desc = A.Constant (A.Str t); _ }; _ } :: _ -> A.Constant (A.Str t) | _ -> A.Constant A.None_ in
        let below = if Hashtbl.mem asked f.fname then (use documented; [ e (A.Call (e (A.Name documented), [ e doc ], [])) ]) else [] in
        { s with s = A.FunctionDef { f with body = scope f.body; decorators = above @ f.decorators @ below } }
      | A.ClassDef c ->
        { s with s = A.ClassDef { c with cbody = List.map (fun (b : A.stmt) -> match b.s with
              | A.FunctionDef f -> { b with s = A.FunctionDef { f with body = scope f.body } }
              | _ -> b) c.cbody } }
      | _ -> W.map_blocks (List.map stmt) s in
    List.map stmt body in
  let body = scope m.body in
  if !used = [] then m
  else { A.body = List.fold_left (fun body n -> Implicit_import.add ~m:"_dyn_builtins" ~as_:n (if n = kept then "kept_" else "documented_") body) body !used }
