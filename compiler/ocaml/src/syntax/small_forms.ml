(* SPDX-License-Identifier: MIT *)
(* Forms of dynamic code that are written as others it has:

       x = ...                                the one object of stdlib/_dyn_ellipsis.py
       __class__ (in a method of C)           C
       __hash__ = None (in a class's body)    def __hash__(self): raise TypeError("unhashable type: 'C'")
       x = property(_get, _set) (the same)    @property
                                              def x(self): return C._get(self)
                                              @x.setter
                                              def x(self, value): C._set(self, value)

   Run on a module after its Protocols are classes (Dyn_protocols), whose methods' `...` are gone by then. *)

module A = Ast
module W = Ast_walk

let ellipsis_module = "_dyn_ellipsis"
let ellipsis_name = "_snk_ellipsis"

let args_of (a : A.arguments) = a.posonlyargs @ a.args @ Option.to_list a.vararg @ a.kwonlyargs @ Option.to_list a.kwarg

(* @x.deleter def x(self): what `del o.x` calls, by the name _snk_del_x (the runtimes' delete_attribute) *)
let deleter_prefix = "_snk_del_"
let deleter (s : A.stmt) = match s.s with
  | A.FunctionDef ({ decorators = [ { desc = A.Attribute ({ desc = A.Name x; _ }, "deleter"); _ } ]; _ } as f) when x = f.fname ->
    { s with s = A.FunctionDef { f with fname = deleter_prefix ^ x; decorators = [] } }
  | _ -> s

let property_methods (c : A.classdef) (body : A.stmt list) =
  let methods = List.filter_map (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef ({ decorators = []; _ } as f) when List.length (args_of f.fargs) >= 1 -> Some f.fname | _ -> None) body in
  let count n = List.length (List.filter (fun s -> Hashtbl.mem (W.assigned_names [ s ]) n || W.def_name s = Some n) body) in
  let accessor (e : A.expr) = match e.desc with
    | A.Name n when List.mem n methods && count n = 1 -> Some (`Method n)
    | A.Lambda ({ posonlyargs = []; args = self :: more; vararg = None; kwonlyargs = []; kwarg = None; defaults = []; _ }, b) -> Some (`Lambda (self.name, more, b))
    | _ -> None in
  List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.Assign ([ { desc = A.Name x; _ } ], { desc = A.Call ({ desc = A.Name "property"; _ }, given, kws); loc }) when count x = 1 && given <> [] || (match s.s with
          | A.Assign ([ { desc = A.Name x; _ } ], { desc = A.Call ({ desc = A.Name "property"; _ }, [], ks); _ }) -> count x = 1 && List.exists (fun (k : A.keyword) -> k.arg = Some "fget") ks
          | _ -> false) ->
        let names = [ "fget"; "fset"; "fdel"; "doc" ] in
        let bound = List.mapi (fun i e -> (List.nth_opt names i, e)) given @ List.map (fun (k : A.keyword) -> (k.arg, k.value)) kws in
        let part n = match List.assoc_opt (Some n) bound with
          | Some { desc = A.Constant A.None_; _ } | None -> `None
          | Some e -> (match accessor e with Some a -> `Some a | None -> `Other) in
        (match part "fget", part "fset", part "fdel" with
         | `Some get, ((`Some _ | `None) as set), ((`Some _ | `None) as del) when List.length given <= 4 && List.for_all (fun (n, _) -> n <> None && List.mem (Option.get n) names) bound ->
           let at k d = A.mk d { loc with A.end_col = loc.end_col + k } in
           let def k name params decorators (made : A.expr) returned =
             let l = (at k (A.Name "")).loc in
             let arg n = { A.name = n; annotation = None; aloc = l } in
             { A.sloc = { s.sloc with end_col = s.sloc.end_col + k };
               s = A.FunctionDef { A.fname = name; decorators; returns = None; type_params = []; is_async = false;
                                   fargs = { posonlyargs = []; args = List.map arg params; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] };
                                   body = [ { A.s = (if returned then A.Return (Some made) else A.Expr made); sloc = l } ] } } in
           let call k a params = match a with
             | `Method m -> at k (A.Call (at k (A.Attribute (at k (A.Name c.cname), m)), List.map (fun p -> at k (A.Name p)) params, []))
             | `Lambda (self, more, b) ->
               let news = List.combine (self :: List.map (fun (a : A.arg) -> a.name) more) params in
               W.replace_names (fun n l -> Option.map (fun p -> A.mk (A.Name p) l) (List.assoc_opt n news)) b in
           let fits a n = match a with `Lambda (_, more, _) -> List.length more = n - 1 | `Method _ -> true in
           if not (fits get 1 && (match set with `Some a -> fits a 2 | `None -> true) && (match del with `Some a -> fits a 1 | `None -> true)) then [ s ]
           else
             def 1 x [ "self" ] [ at 1 (A.Name "property") ] (call 1 get [ "self" ]) true
             :: (match set with
                 | `Some a -> [ def 2 x [ "self"; "value" ] [ at 2 (A.Attribute (at 2 (A.Name x), "setter")) ] (call 2 a [ "self"; "value" ]) false ]
                 | `None -> [])
             @ (match del with
                 | `Some a -> [ def 3 (deleter_prefix ^ x) [ "self" ] [] (call 3 a [ "self" ]) false ]
                 | `None -> [])
         | _ -> [ s ])
      | _ -> [ s ]) body

let no_hash (c : A.classdef) (s : A.stmt) = match s.s with
  (* (a class with an __eq__ and no __hash__ has none as it is) *)
  | A.Assign ([ { desc = A.Name "__hash__"; _ } ], { desc = A.Constant A.None_; _ }) when List.exists (fun s -> W.def_name s = Some "__eq__") c.cbody ->
    { s with s = A.Pass }
  | A.Assign ([ { desc = A.Name "__hash__"; _ } ], { desc = A.Constant A.None_; loc }) ->
    let e d = A.mk d loc in
    let text = Printf.sprintf "unhashable type: '%s'" (Redefined.written_name (Nested.own_name c.cname)) in
    { s with s = A.FunctionDef { A.fname = "__hash__"; decorators = []; returns = None; type_params = []; is_async = false;
                                 fargs = { posonlyargs = []; args = [ { A.name = "self"; annotation = None; aloc = loc } ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] };
                                 body = [ { s with s = A.Raise (Some (e (A.Call (e (A.Name "TypeError"), [ e (A.Constant (A.Str text)) ], []))), None) } ] } }
  | _ -> s

let module_ (m : A.module_) : A.module_ =
  let used = ref false in
  let tops = W.assigned_names m.body in
  List.iter (fun (s : A.stmt) -> Option.iter (fun n -> Hashtbl.replace tops n ()) (W.def_name s); List.iter (fun n -> Hashtbl.replace tops n ()) (W.import_names s)) m.body;
  let own n = Hashtbl.mem tops n in
  (* (a body of `...` stays: it is no value) *)
  let stubs = Hashtbl.create 8 in
  let rec note (s : A.stmt) =
    (match s.s with
     | A.Expr { desc = A.Constant A.Ellipsis; loc } -> Hashtbl.replace stubs loc ()
     | A.FunctionDef f -> List.iter note f.body
     | A.ClassDef c -> List.iter note c.cbody
     | _ -> ());
    List.iter (List.iter note) (W.blocks s) in
  List.iter note m.body;
  let value (e : A.expr) = match e.desc with
    | A.Constant A.Ellipsis when not (Hashtbl.mem stubs e.loc) -> used := true; { e with desc = A.Name ellipsis_name }
    | A.Name "Ellipsis" when not (own "Ellipsis") -> used := true; { e with desc = A.Name ellipsis_name }
    | _ -> e in
  let in_class n = Ctxmgr.map_stmt (fun (e : A.expr) -> match e.desc with A.Name "__class__" -> { e with desc = A.Name n } | _ -> e) in
  let rec classes (s : A.stmt) : A.stmt = match s.s with
    | A.FunctionDef f -> { s with s = A.FunctionDef { f with body = List.map classes f.body } }
    | A.ClassDef c ->
      let body = List.map (fun (b : A.stmt) -> match (classes b).s with A.FunctionDef _ as d -> in_class c.cname { b with s = d } | d -> { b with s = d }) c.cbody in
      { s with s = A.ClassDef { c with cbody = List.map (fun s -> deleter (no_hash c s)) (if own "property" then body else property_methods c body) } }
    | _ -> W.map_blocks (List.map classes) s in
  let body = List.map (fun s -> Ctxmgr.map_stmt value (classes s)) m.body in
  if not !used then { A.body }
  else { A.body = Implicit_import.add ~m:ellipsis_module ~as_:ellipsis_name "Ellipsis" body }
