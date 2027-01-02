(* SPDX-License-Identifier: MIT *)
(* Forms of dynamic code that are written as others it has:

       x = ...                                the one object of stdlib/_dyn_ellipsis.py
       __class__ (in a method of C)           C
       x.__class__(a)                         type(x)(a)
       x.__str__(), __repr__, __hash__        str(x), repr(x), hash(x)
       ascii(x), f"{x!a}"                     of stdlib/_dyn_ascii.py
       __hash__ = None (in a class's body)    def __hash__(self): raise TypeError(f"unhashable type: '{type(self).__name__}'")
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
        let part n = Option.bind (List.assoc_opt (Some n) bound) accessor in
        let another n = match List.assoc_opt (Some n) bound with
          | Some { desc = A.Constant A.None_; _ } | None -> false
          | Some e -> Option.is_none (accessor e) in
        let set = part "fset" and del = part "fdel" in
        (match part "fget" with
         | Some get when not (another "fset" || another "fdel") && List.length given <= 4 && List.for_all (fun (n, _) -> n <> None && List.mem (Option.get n) names) bound ->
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
           if not (fits get 1 && (match set with Some a -> fits a 2 | None -> true) && (match del with Some a -> fits a 1 | None -> true)) then [ s ]
           else
             def 1 x [ "self" ] [ at 1 (A.Name "property") ] (call 1 get [ "self" ]) true
             :: (match set with
                 | Some a -> [ def 2 x [ "self"; "value" ] [ at 2 (A.Attribute (at 2 (A.Name x), "setter")) ] (call 2 a [ "self"; "value" ]) false ]
                 | None -> [])
             @ (match del with
                 | Some a -> [ def 3 (deleter_prefix ^ x) [ "self" ] [] (call 3 a [ "self" ]) false ]
                 | None -> [])
         | _ -> [ s ])
      | _ -> [ s ]) body

let takes_hash_away (s : A.stmt) = match s.s with
  | A.Assign ([ { desc = A.Name "__hash__"; _ } ], { desc = A.Constant A.None_; _ }) -> true
  | _ -> false

(* What says that such a class's objects are not Hashable (the runtimes' has_hash): a method; None in a class below with a __hash__ *)
let hash_marker = "_snk_no_hash"
let marked_hash (classes : A.classdef list) (c : A.classdef) (body : A.stmt list) =
  let rec below seen (c : A.classdef) = List.exists (fun (b : A.expr) -> match b.desc with
      | A.Name "object" -> false
      | A.Name n when List.mem n seen -> false
      | A.Name n ->
        (match List.find_opt (fun (k : A.classdef) -> k.cname = n) classes with
         | Some k -> List.exists takes_hash_away k.cbody || below (n :: seen) k
         | None -> false)
      | _ -> false) c.bases in
  let at (s : A.stmt) = { s.sloc with end_col = s.sloc.end_col + 1 } in
  match List.find_opt takes_hash_away c.cbody, List.find_opt (fun s -> W.def_name s = Some "__hash__") c.cbody with
  | Some s, _ ->
    let l = at s in
    body @ [ { A.sloc = l; s = A.FunctionDef { A.fname = hash_marker; decorators = []; returns = None; type_params = []; is_async = false;
      fargs = { posonlyargs = []; args = [ { A.name = "self"; annotation = None; aloc = l } ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] };
      body = [ { A.sloc = l; s = A.Pass } ] } } ]
  | None, Some s when below [ c.cname ] c -> let l = at s in body @ [ { A.sloc = l; s = A.Assign ([ A.mk (A.Name hash_marker) l ], A.mk (A.Constant A.None_) l) } ]
  | _ -> body

let no_hash (c : A.classdef) (s : A.stmt) = match s.s with
  (* (a class with an __eq__ and no __hash__ has none as it is) *)
  | A.Assign ([ { desc = A.Name "__hash__"; _ } ], { desc = A.Constant A.None_; _ }) when List.exists (fun s -> W.def_name s = Some "__eq__") c.cbody ->
    { s with s = A.Pass }
  | A.Assign ([ { desc = A.Name "__hash__"; _ } ], { desc = A.Constant A.None_; loc }) ->
    let e d = A.mk d loc in
    let text = e (A.JoinedStr [ e (A.Constant (A.Str "unhashable type: '")); e (A.FormattedValue (e (A.Attribute (e (A.Call (e (A.Name "type"), [ e (A.Name "self") ], [])), "__name__")), -1, None));
                                e (A.Constant (A.Str "'")) ]) in
    { s with s = A.FunctionDef { A.fname = "__hash__"; decorators = []; returns = None; type_params = []; is_async = false;
                                 fargs = { posonlyargs = []; args = [ { A.name = "self"; annotation = None; aloc = loc } ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] };
                                 body = [ { s with s = A.Raise (Some (e (A.Call (e (A.Name "TypeError"), [ text ], []))), None) } ] } }
  | _ -> s

(* @staticmethod (or @classmethod, @property, @abstractmethod) over a decorator of the program's: the decorated function is the module's, before the class, and the
   method calls it. Not one with a default that the class's body computes *)
let known = [ "property"; "abstractmethod"; "override"; "final"; "overload"; "cache"; "lru_cache"; "cached_property"; "contextmanager";
              "asynccontextmanager"; "no_type_check"; "noraise"; "noalloc"; "setter"; "getter"; "deleter"; "staticmethod"; "classmethod" ]
let decorated_static (c : A.classdef) : A.stmt list * A.stmt list =
  let name_of (d : A.expr) = match (match d.desc with A.Call (f, _, _) -> f | _ -> d).desc with A.Name n | A.Attribute (_, n) -> n | _ -> "" in
  let inside = W.assigned_names c.cbody in
  let reads_class (e : A.expr) = W.exists_expr (fun (x : A.expr) -> match x.desc with
      | A.Name n -> Hashtbl.mem inside n || List.exists (fun s -> W.def_name s = Some n) c.cbody | _ -> false) e in
  let made = ref [] in
  let body = List.map (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef ({ decorators = ({ desc = A.Name ("staticmethod" | "classmethod" | "property" | "abstractmethod" as kind); _ } as first) :: (_ :: _ as ds); is_async = false; _ } as f)
        when not (List.exists (fun d -> List.mem (name_of d) known || reads_class d) ds)
             && not (List.exists reads_class (f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults)) ->
        (* (numbered above Redefined's: a program sees the name as it is written) *)
        let hidden = Printf.sprintf "%s$%d" f.fname (100_000 + s.sloc.line) in
        Hashtbl.replace Diag.shown_names hidden f.fname;
        made := { s with s = A.FunctionDef { f with fname = hidden; decorators = ds } } :: !made;
        let at = { first.loc with col = first.loc.col + 1 } in
        let e d = A.mk d at in
        let arg n = { A.name = n; annotation = None; aloc = at } in
        let own = if kind = "classmethod" then [ "cls" ] else if kind <> "staticmethod" then [ "self" ] else [] in
        let star = kind <> "property" in
        { A.sloc = at;
          s = A.FunctionDef { f with decorators = [ first ]; returns = None; type_params = [];
                                     fargs = { posonlyargs = []; args = List.map arg own; vararg = (if star then Some (arg "a") else None); kwonlyargs = []; kw_defaults = [];
                                                     kwarg = (if star then Some (arg "k") else None); defaults = [] };
                                     body = [ { A.sloc = at; s = A.Return (Some (e (A.Call (e (A.Name hidden),
                                                                                            List.map (fun n -> e (A.Name n)) own @ (if star then [ e (A.Starred (e (A.Name "a"))) ] else []),
                                                                                            if star then [ { A.arg = None; value = e (A.Name "k"); kloc = at } ] else [])))) } ] } }
      | _ -> s) c.cbody in
  (List.rev !made, body)

(* for o.x in xs, for d[k], v in xs, with a as o.x: the value has a name first *)
let rec plain_targets (s : A.stmt) : A.stmt =
  let rec plain (t : A.expr) = match t.desc with
    | A.Name _ -> true
    | A.Tuple xs | A.List xs -> List.for_all plain xs
    | A.Starred x -> plain x
    | _ -> false in
  let named (t : A.expr) =
    let n = A.mk (A.Name (Printf.sprintf "_snk_target_%d_%d" t.loc.line t.loc.col)) t.loc in
    (n, { A.s = A.Assign ([ t ], n); sloc = t.loc }) in
  match s.s with
  | A.For (t, it, b, o) when not (plain t) ->
    let n, set = named t in
    { s with s = A.For (n, it, set :: List.map plain_targets b, List.map plain_targets o) }
  | A.With (items, b) when List.exists (fun (i : A.withitem) -> Option.fold ~none:false ~some:(fun t -> not (plain t)) i.optional_vars) items ->
    (* (each in a with of its own, for the next item's value may read it) *)
    let rec go = function
      | [] -> List.map plain_targets b
      | ({ A.optional_vars = Some t; _ } as i) :: rest when not (plain t) ->
        let n, set = named t in
        [ { s with s = A.With ([ { i with optional_vars = Some n } ], set :: go rest) } ]
      | i :: rest -> [ { s with s = A.With ([ i ], go rest) } ] in
    (match go items with [ w ] -> w | _ -> s)
  | A.FunctionDef f -> { s with s = A.FunctionDef { f with body = List.map plain_targets f.body } }
  | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map plain_targets c.cbody } }
  | _ -> W.map_blocks (List.map plain_targets) s

(* x.__str__(), what object gives each class, as the built-in function that calls it *)
let of_object = [ ("__str__", "str"); ("__repr__", "repr"); ("__hash__", "hash"); ("__dir__", "dir") ]
let by_function (m : A.module_) : A.module_ =
  let classes = List.filter_map (fun (s : A.stmt) -> match s.s with A.ClassDef c -> Some c.cname | _ -> None) m.body in
  let free = lazy (List.filter (fun (_, f) -> not (Implicit_import.binds f m.body)) of_object) in
  let expr (e : A.expr) = match e.desc with
    | A.Call ({ desc = A.Attribute (x, n); loc }, [], []) when List.mem_assoc n of_object && List.mem_assoc n (Lazy.force free)
        && (match x.desc with
            | A.Name c -> not (List.mem c classes || c = "cls") | A.Call ({ desc = A.Name ("super" | "type"); _ }, _, _) -> false | _ -> true) ->
      { e with desc = A.Call ({ A.desc = A.Name (List.assoc n of_object); loc }, [ x ], []) }
    | _ -> e in
  { A.body = List.map (Ctxmgr.map_stmt expr) m.body }

(* str(object=x, encoding=e) is str(x, encoding=e), and str(encoding=e), of nothing, the text of b"" *)
let named_str (m : A.module_) : A.module_ =
  if Implicit_import.binds "str" m.body then m
  else
    let quiet (k : A.keyword) = match k.value.desc with A.Constant _ | A.Name _ -> true | _ -> false in
    let is n (k : A.keyword) = k.arg = Some n in
    let expr (e : A.expr) = match e.desc with
      | A.Call (({ desc = A.Name "str"; _ } as f), [], ((_ :: _) as kws)) when List.for_all (fun k -> List.exists (fun n -> is n k) [ "object"; "encoding"; "errors" ]) kws -> (
        match List.partition (is "object") kws with
        | [ x ], rest when is "object" (List.hd kws) || List.for_all quiet kws -> { e with desc = A.Call (f, [ x.value ], rest) }
        | [], _ -> { e with desc = A.Call (f, [ A.mk (A.Constant (A.Bytes "")) e.loc ], kws) }
        | _ -> e)
      | _ -> e in
    { A.body = List.map (Ctxmgr.map_stmt expr) m.body }

(* ascii(x) and f"{x!a}" *)
let ascii (m : A.module_) : A.module_ =
  let used = ref false in
  let name = "_snk_of_ascii" in
  let own = Implicit_import.binds "ascii" m.body in
  let has_ascii t = let n = String.length t in let rec at i = i + 1 < n && ((t.[i] = '!' && t.[i + 1] = 'a') || at (i + 1)) in at 0 in
  let expr (e : A.expr) = match e.desc with
    | A.Name "ascii" when not own -> used := true; { e with desc = A.Name name }
    (* (a format that is read as it runs) *)
    | A.Call (({ desc = A.Attribute (({ desc = A.Constant (A.Str t); _ } as f), "format"); _ } as g), args, kws) when has_ascii t ->
      let first = A.mk (A.Subscript (A.mk (A.List [ f ]) f.loc, A.mk (A.Constant (A.Int "0")) f.loc)) f.loc in
      { e with desc = A.Call ({ g with desc = A.Attribute (first, "format") }, args, kws) }
    | A.FormattedValue (v, 97, spec) -> used := true; { e with desc = A.FormattedValue (A.mk (A.Call (A.mk (A.Name name) v.loc, [ v ], [])) v.loc, -1, spec) }
    | _ -> e in
  let body = List.map (Ctxmgr.map_stmt expr) m.body in
  if !used then { A.body = Implicit_import.add ~m:"_dyn_ascii" ~as_:name "ascii" body } else m

let module_ (m : A.module_) : A.module_ =
  let m = named_str (ascii m) in
  let m = by_function { A.body = List.map plain_targets m.body } in
  let m = { A.body = List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.ClassDef c -> let before, cbody = decorated_static c in before @ [ { s with s = A.ClassDef { c with cbody } } ]
      | _ -> [ s ]) m.body } in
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
  (* (nor is one in the type of `tuple[int, ...]()`) *)
  List.iter (fun s -> ignore (Ctxmgr.map_stmt (fun (e : A.expr) ->
      (match e.desc with
       | A.Call ({ desc = A.Subscript ({ desc = A.Name "tuple"; _ }, { desc = A.Tuple xs; _ }); _ }, _, _) when not (own "tuple") ->
         List.iter (fun (x : A.expr) -> if x.desc = A.Constant A.Ellipsis then Hashtbl.replace stubs x.loc ()) xs
       | _ -> ());
      e) s)) m.body;
  let type_free = lazy (not (own "type") && not (Hashtbl.mem (W.inner_names ~functions:true m.body) "type")) in
  let value (e : A.expr) = match e.desc with
    | A.Call (({ desc = A.Attribute (x, "__class__"); _ } as g), xs, kws) when Lazy.force type_free ->
      { e with desc = A.Call ({ g with desc = A.Call ({ g with desc = A.Name "type" }, [ x ], []) }, xs, kws) }
    | A.Constant A.Ellipsis when not (Hashtbl.mem stubs e.loc) -> used := true; { e with desc = A.Name ellipsis_name }
    | A.Name "Ellipsis" when not (own "Ellipsis") -> used := true; { e with desc = A.Name ellipsis_name }
    | _ -> e in
  let in_class n = Ctxmgr.map_stmt (fun (e : A.expr) -> match e.desc with A.Name "__class__" -> { e with desc = A.Name n } | _ -> e) in
  let top_classes = List.filter_map (fun (s : A.stmt) -> match s.s with A.ClassDef c -> Some c | _ -> None) m.body in
  let rec classes (s : A.stmt) : A.stmt = match s.s with
    | A.FunctionDef f -> { s with s = A.FunctionDef { f with body = List.map classes f.body } }
    | A.ClassDef c ->
      let body = List.map (fun (b : A.stmt) -> match (classes b).s with A.FunctionDef _ as d -> in_class c.cname { b with s = d } | d -> { b with s = d }) c.cbody in
      { s with s = A.ClassDef { c with cbody = marked_hash top_classes c (List.map (fun s -> deleter (no_hash c s)) (if own "property" then body else property_methods c body)) } }
    | _ -> W.map_blocks (List.map classes) s in
  let body = List.map (fun s -> Ctxmgr.map_stmt value (classes s)) m.body in
  if not !used then { A.body }
  else { A.body = Implicit_import.add ~m:ellipsis_module ~as_:ellipsis_name "Ellipsis" body }
