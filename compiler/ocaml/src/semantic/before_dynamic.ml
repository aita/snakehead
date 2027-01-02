(* SPDX-License-Identifier: MIT *)
(* Rewrites of a dynamic module right before Dynamic's: what `del` takes away, and the statements of a class's body.

   - del x at the module's top: x is read, which raises where it is unbound, and is unbound from there on. A module's name (import os; del
     os) stays: nothing is freed by taking it away.
   - An attribute that some module deletes (del o.x) is no field, but one that the object may not have: `self.x = v` of an __init__ is
     setattr(self, "x", v).
   - A statement of a class's body that is more than a name's value runs after the class, over the variables that hold the class's
     attributes (Dynamic.class_attrs), and so do the values after it:

       class C:                                  class C:
           table = {}                                table = {}
           for i in range(3): table[i] = i           i = <unbound>
           size = len(table)            -->          size = <unbound>
                                                 for _dyncls_C$_i in range(3): _dyncls_C$_table[_dyncls_C$_i] = _dyncls_C$_i
                                                 _dyncls_C$_size = len(_dyncls_C$_table)

     A name that they may leave without a value, or take away, is looked up as the program runs (Dynamic.is_given). *)
module A = Syntax.Ast
module W = Syntax.Ast_walk

let note_deleted (body : A.stmt list) =
  let named = ref 0 and constant = ref 0 in
  let expr (e : A.expr) = (match e.desc with
      | A.Call ({ desc = A.Name "delattr"; _ }, [ _; { desc = A.Constant (A.Str n); _ } ], []) -> Hashtbl.replace Late_fields.deleted n (); incr constant
      (* (object.__delattr__(o, "x") and o.__delattr__("x"), as Syntax.Attribute_hooks wrote them) *)
      | A.Call ({ desc = A.Name f; _ }, [ _; { desc = A.Constant (A.Str n); _ } ], []) when List.mem f Syntax.Attribute_hooks.removes -> Hashtbl.replace Late_fields.deleted n ()
      | A.Call ({ desc = A.Attribute (_, ("__delattr__" | "_snk_del_attr")); _ }, args, []) ->
        (match List.rev args with { desc = A.Constant (A.Str n); _ } :: _ -> Hashtbl.replace Late_fields.deleted n () | _ -> ())
      | A.Name "delattr" -> incr named   (* (each call's own among them) *)
      | _ -> ()); e in
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.Delete ts -> List.iter (fun (t : A.expr) -> match t.desc with A.Attribute (_, n) -> Hashtbl.replace Late_fields.deleted n () | _ -> ()) ts
     | A.FunctionDef f -> List.iter stmt f.body
     | A.ClassDef c -> List.iter stmt c.cbody
     | _ -> ());
    List.iter (List.iter stmt) (W.blocks s) in
  List.iter (fun s -> stmt s; ignore (Syntax.Ctxmgr.map_stmt expr s)) body;
  if !named > !constant then Late_fields.any_deleted := true

let deleted_names ?(imported = []) (body : A.stmt list) =
  let rec stmt (s : A.stmt) = match s.s with
    | A.FunctionDef _ | A.ClassDef _ -> [ s ]
    | A.Delete ts ->
      let rec flat (t : A.expr) = match t.desc with A.Tuple xs | A.List xs -> List.concat_map flat xs | _ -> [ t ] in
      List.concat_map (fun (t : A.expr) -> match t.desc with
          | A.Name n when List.mem n imported -> [ { s with s = A.Pass } ]
          | A.Name _ -> [ { A.s = A.Expr t; sloc = t.loc };
                          { A.s = A.Assign ([ t ], A.mk (A.Name Dynamic.unbound_name) t.loc); sloc = { t.loc with col = t.loc.end_col } } ]
          | _ -> [ { s with s = A.Delete [ t ] } ]) (List.concat_map flat ts)
    | _ -> [ W.map_blocks (List.concat_map stmt) s ] in
  List.concat_map stmt body

let is_exception (c : A.classdef) = List.exists (fun (b : A.expr) -> match b.desc with
    | A.Name n | A.Attribute (_, n) -> List.exists (fun suffix -> String.ends_with ~suffix n) [ "Error"; "Exception"; "Warning"; "Exit"; "Interrupt"; "Iteration" ]
    | _ -> false) c.bases

let deleted_attributes (c : A.classdef) =
  let gone n = Hashtbl.mem Late_fields.deleted n in
  if Hashtbl.length Late_fields.deleted = 0 || is_exception c then c
  else begin
    let found = ref [] in
    let is (t : A.expr) = match t.desc with A.Attribute ({ desc = A.Name "self"; _ }, x) when gone x -> Some x | _ -> None in
    let set (s : A.stmt) (t : A.expr) x v =
      if not (List.mem x !found) then found := x :: !found;
      let o = match t.desc with A.Attribute (o, _) -> o | _ -> t in
      { s with A.s = A.Expr (A.mk (A.Call (A.mk (A.Name "setattr") t.loc, [ o; A.mk (A.Constant (A.Str x)) t.loc; v ], [])) t.loc) } in
    let rec stmt (s : A.stmt) : A.stmt list = match s.s with
      | A.Assign ([ t ], v) when is t <> None -> [ set s t (Option.get (is t)) v ]
      | A.AnnAssign (t, _, Some v, _) when is t <> None -> [ set s t (Option.get (is t)) v ]
      | A.Assign (ts, v) when List.exists (W.exists_expr (fun t -> is t <> None)) ts ->
        let held = ref [] in
        let rec target (t : A.expr) = match is t, t.desc with
          | Some x, _ ->
            let n = A.mk (A.Name (Printf.sprintf "_snk_deleted_%d_%d" t.loc.line t.loc.col)) t.loc in
            held := (t, x, n) :: !held;
            n
          | None, A.Tuple xs -> { t with desc = A.Tuple (List.map target xs) }
          | None, A.List xs -> { t with desc = A.List (List.map target xs) }
          | None, A.Starred x -> { t with desc = A.Starred (target x) }
          | _ -> t in
        let first = { s with s = A.Assign (List.map target ts, v) } in
        first :: List.map (fun ((t : A.expr), x, n) -> set { s with sloc = t.loc } t x n) (List.rev !held)
      | A.FunctionDef _ | A.ClassDef _ -> [ s ]
      | _ -> [ W.map_blocks (List.concat_map stmt) s ] in
    let cbody = List.map (fun (b : A.stmt) -> match b.s with
        | A.FunctionDef ({ fname = "__init__"; _ } as f) -> { b with s = A.FunctionDef { f with body = List.concat_map stmt f.body } }
        | _ -> b) c.cbody in
    (* (such an attribute comes after the fields, wherever __init__ sets it) *)
    if !found <> [] then Dynamic.not_in_order ("+" ^ c.cname) !found;
    { c with cbody }
  end

let body_statements (s : A.stmt) (c : A.classdef) : A.stmt list =
  let runs (b : A.stmt) = match b.s with
    | A.For _ | A.While _ | A.If _ | A.With _ | A.Try _ | A.AugAssign _ | A.Assign (([] | _ :: _ :: _ | [ { desc = A.Tuple _ | A.List _ | A.Subscript _ | A.Attribute _; _ } ]), _)
    | A.Expr { desc = A.Call _; _ } | A.Delete _ | A.Assert _ ->
      let rec defines (x : A.stmt) = match x.s with
        | A.FunctionDef _ | A.ClassDef _ | A.Import _ | A.ImportFrom _ -> true
        | _ -> List.exists (List.exists defines) (W.blocks x) in
      not (defines b) && Hashtbl.length (W.handler_names [ b ]) = 0
    | _ -> false in
  (* (a text that is no docstring says nothing) *)
  let cbody = List.filteri (fun i (b : A.stmt) -> i = 0 || (match b.s with A.Expr { desc = A.Constant (A.Str _); _ } -> false | _ -> true)) c.cbody in
  let same = { s with s = A.ClassDef { c with cbody } } in
  let dunder n = String.starts_with ~prefix:"__" n && String.ends_with ~suffix:"__" n in
  if c.cdecorators <> [] || Syntax.Nested.kind c <> None || not (List.exists runs cbody) then [ same ]
  else begin
    let rec split = function b :: rest when not (runs b) -> let x, y = split rest in (b :: x, y) | rest -> ([], rest) in
    let before, after = split cbody in
    let value (b : A.stmt) = match b.s with
      | A.Assign ([ { desc = A.Name n; _ } ], _) | A.AnnAssign ({ desc = A.Name n; _ }, _, Some _, _) -> Some n
      | _ -> None in
    let moved, stay = List.partition (fun b -> runs b || value b <> None) after in
    let first = List.filter_map value before in
    let names = List.concat_map (fun b -> List.sort compare (Hashtbl.fold (fun n () l -> n :: l) (W.assigned_names [ b ]) [])) moved in
    let fresh = List.fold_left (fun l n -> if List.mem n l || List.mem n first then l else l @ [ n ]) [] names in
    List.iter (fun n -> if not (Syntax.Several_bases.always n cbody) then Hashtbl.replace Dynamic.maybe_unbound n ()) (first @ fresh);
    let at (b : A.stmt) = b.sloc in
    let begun = List.map (fun n ->
        let l = at (List.find (fun b -> Hashtbl.mem (W.assigned_names [ b ]) n) moved) in
        { A.sloc = l; s = A.Assign ([ A.mk (A.Name n) l ], A.mk (A.Name Dynamic.unbound_name) l) }) fresh in
    let all = first @ fresh in
    (* (not in a lambda's or a comprehension's own scope: the body's names are not seen there) *)
    let placed e = W.replace_names (fun n l -> if List.mem n all then Some (A.mk (A.Name (Dynamic.class_attr_global c.cname n)) l) else None) e in
    let cbody = match before @ begun @ stay with [] -> [ { s with s = A.Pass } ] | b -> b in
    { s with s = A.ClassDef { c with cbody } } :: deleted_names (List.map (W.map_own_exprs placed) moved)
  end

let module_ (m : A.module_) : A.module_ =
  note_deleted m.body;
  { A.body = List.concat_map (fun (s : A.stmt) -> match s.s with
        | A.ClassDef c -> body_statements s (deleted_attributes c)
        | _ -> [ s ]) (deleted_names ~imported:(List.concat_map W.import_names m.body) m.body) }
