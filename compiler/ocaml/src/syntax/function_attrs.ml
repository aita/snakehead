(* SPDX-License-Identifier: MIT *)
(* Attributes of functions in dynamic code: f.calls = 0, and f.__doc__.

   A name that a def binds is the function itself to the compiler, and a value made of it at each read, which could keep nothing.
   A def whose name is given an attribute in its scope gets a decorator more, which gives back the function: so the name is a variable
   that holds one object (Decorate), and that keeps its attributes (runtime/src/dynamic.cpp, runtime/vm/dynamic.inc: FuncObj, FnObj).
   In a module that reads a __doc__, each def has the text of its own as that attribute. *)

module A = Ast
module W = Ast_walk

let kept = "_snk_kept" and documented = "_snk_documented"

(* @show.register on a def whose first parameter has a hint, show under functools.singledispatch: @show.register(hint) *)
let registered_by_hint (body : A.stmt list) =
  let is_single (d : A.expr) = match d.desc with A.Name "singledispatch" | A.Attribute (_, "singledispatch") -> true | _ -> false in
  let generic = List.filter_map (fun (s : A.stmt) -> match s.s with A.FunctionDef f when List.exists is_single f.decorators -> Some f.fname | _ -> None) body in
  if generic = [] then body
  else List.map (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef ({ fargs; _ } as f) ->
        let hint = match fargs.posonlyargs @ fargs.args with { A.annotation = Some a; _ } :: _ -> Some a | _ -> None in
        let decorator (d : A.expr) = match d.desc, hint with
          | A.Attribute ({ desc = A.Name n; _ }, "register"), Some a when List.mem n generic -> { d with desc = A.Call (d, [ a ], []) }
          | _ -> d in
        { s with s = A.FunctionDef { f with decorators = List.map decorator f.decorators } }
      | _ -> s) body

let hinted (m : A.module_) : A.module_ = { A.body = registered_by_hint m.body }   (* (before a loaded module's hints are left out) *)

let module_ (m : A.module_) : A.module_ =
  let m = hinted m in
  let reads_doc = ref false and used = ref [] in
  let use n = if not (List.mem n !used) then used := n :: !used in
  List.iter (fun s -> ignore (Ctxmgr.map_stmt (fun (e : A.expr) ->
      (match e.desc with A.Attribute (_, "__doc__") | A.Call ({ desc = A.Name "getattr"; _ }, _ :: { desc = A.Constant (A.Str "__doc__"); _ } :: _, _) -> reads_doc := true | _ -> ()); e) s)) m.body;
  (* the names given an attribute in [body], the functions in it too *)
  let given (body : A.stmt list) =
    let found = Hashtbl.create 4 in
    let rec target (t : A.expr) = match t.desc with
      | A.Attribute ({ desc = A.Name n; _ }, _) -> Hashtbl.replace found n ()
      | A.Tuple ts | A.List ts -> List.iter target ts
      | A.Starred t -> target t
      | _ -> () in
    let rec expr (e : A.expr) =
      (match e.desc with A.Call ({ desc = A.Name "setattr"; _ }, { desc = A.Name n; _ } :: _, _) -> Hashtbl.replace found n () | _ -> ());
      List.iter expr (W.children e) in
    let rec stmt (s : A.stmt) =
      (match s.s with
       | A.Assign (ts, _) -> List.iter target ts
       | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) -> target t
       | _ -> ());
      List.iter expr (W.own_exprs s);
      match s.s with
      | A.FunctionDef f -> List.iter stmt f.body
      | A.ClassDef c -> List.iter stmt c.cbody
      | _ -> List.iter (List.iter stmt) (W.blocks s) in
    List.iter stmt body;
    found in
  let rec scope (body : A.stmt list) =
    let found = given body in
    let rec stmt (s : A.stmt) = match s.s with
      | A.FunctionDef f ->
        let e desc = A.mk desc s.sloc in
        let doc = match f.body with { A.s = A.Expr { desc = A.Constant (A.Str t); _ }; _ } :: _ -> A.Constant (A.Str t) | _ -> A.Constant A.None_ in
        let more =
          if !reads_doc then (use documented; [ e (A.Call (e (A.Name documented), [ e doc ], [])) ])
          else if Hashtbl.mem found f.fname then (use kept; [ e (A.Name kept) ])
          else [] in
        (* (nearest to the function: what is above it has the function that keeps them) *)
        { s with s = A.FunctionDef { f with body = scope f.body; decorators = (if !reads_doc then f.decorators @ more else more @ f.decorators) } }
      | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map (fun (b : A.stmt) -> match b.s with
          | A.FunctionDef f -> { b with s = A.FunctionDef { f with body = scope f.body } }
          | _ -> b) c.cbody } }
      | _ -> W.map_blocks (List.map stmt) s in
    List.map stmt body in
  let body = scope m.body in
  { A.body = List.fold_left (fun body n -> Implicit_import.add ~m:"_dyn_builtins" ~as_:n (if n = kept then "kept_" else "documented_") body) body !used }
