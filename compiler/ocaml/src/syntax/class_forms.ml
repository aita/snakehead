(* SPDX-License-Identifier: MIT *)
(* What stands in a class's body of dynamic code, and is written another way there:

       ...                                    pass
       def m(this, x): return this.x + x      def m(self, x): return self.x + x      (and cls of a class method)
       s = super(); s.m(x)                    super().m(x)          (s a local that is nothing else)
       def m( *args): ...                     def m(self, *args): args = (self, *args); ...
       s = staticmethod(f)                    _snk_held_s = f
                                              @staticmethod
                                              def s( *a, **k): return C._snk_held_s( *a, **k)
       c = classmethod(f)                     _snk_held_c = f
                                              @classmethod
                                              def c(cls, *a, **k): return C._snk_held_c(cls, *a, **k)

       def twice(f): ...                      def twice$100003(f): ...           (before the class)
       @twice                                 def twice( *a, **k): return twice$100003( *a, **k)
       def m(self): ...                       @twice$100003
                                              def m(self): ...

       def m(self): ...                       def m(self): ...
       m.short = "m"                          C.m.short = "m"                    (after the class)

   The names self and cls are what the checker knows an object of the class and the class by. Outside a class staticmethod(f) is f. *)

module A = Ast
module W = Ast_walk

let args_of (a : A.arguments) = a.posonlyargs @ a.args

(* Whether [body] has the name [n] anywhere, but as the module's alone *)
let mentions n (body : A.stmt list) =
  let found = ref (Hashtbl.mem (W.inner_names ~functions:true body) n || Hashtbl.mem (W.assigned_names body) n || Hashtbl.mem (W.handler_names body) n) in
  List.iter (fun s -> ignore (Ctxmgr.map_stmt (fun (e : A.expr) -> (match e.desc with A.Name x when x = n -> found := true | _ -> ()); e) s)) body;
  !found

let defined (s : A.stmt) = match s.s with A.FunctionDef f -> Some f.fname | A.ClassDef c -> Some c.cname | _ -> None

(* The names that are no expression where they are bound: [mentions] finds them, a renaming by the expressions does not *)
let bound_apart (body : A.stmt list) =
  let out = W.inner_names ~functions:true body in
  Hashtbl.iter (fun n () -> Hashtbl.replace out n ()) (W.handler_names body);
  let rec stmt (s : A.stmt) =
    Option.iter (fun n -> Hashtbl.replace out n ()) (defined s);
    List.iter (fun n -> Hashtbl.replace out n ()) (W.import_names s);
    (match s.s with
     | A.Global ns | A.Nonlocal ns -> List.iter (fun n -> Hashtbl.replace out n ()) ns
     | A.Match (_, cases) -> List.iter (fun (c : A.match_case) -> List.iter (fun n -> Hashtbl.replace out n ()) (W.pattern_names c.pattern)) cases
     | A.FunctionDef f -> List.iter stmt f.body
     | A.ClassDef c -> List.iter stmt c.cbody
     | _ -> ());
    List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt body;
  out

(* [f] with its first parameter called [own] *)
let named_first own (f : A.funcdef) : A.funcdef =
  let a = f.fargs in
  match args_of a, a.vararg with
  | { name; _ } :: rest, _ when name <> own ->
    let others = List.map (fun (x : A.arg) -> x.name) (rest @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
    if List.mem own others || mentions own f.body || Hashtbl.mem (bound_apart f.body) name then f
    else
      let rename = List.map (Ctxmgr.map_stmt (fun (e : A.expr) -> match e.desc with A.Name x when x = name -> { e with desc = A.Name own } | _ -> e)) in
      let first (xs : A.arg list) = match xs with x :: rest -> { x with name = own } :: rest | [] -> [] in
      { f with body = rename f.body; fargs = (if a.posonlyargs <> [] then { a with posonlyargs = first a.posonlyargs } else { a with args = first a.args }) }
  | [], Some v when not (List.exists (fun (x : A.arg) -> x.name = own) (a.kwonlyargs @ Option.to_list a.kwarg) || v.name = own || mentions own f.body) ->
    let e d = A.mk d v.aloc in
    let whole = { A.sloc = v.aloc; s = A.Assign ([ e (A.Name v.name) ], e (A.Tuple [ e (A.Name own); e (A.Starred (e (A.Name v.name))) ])) } in
    let body = match f.body with
      | ({ s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as doc) :: rest -> doc :: whole :: rest
      | body -> whole :: body in
    { f with body; fargs = { a with args = [ { v with name = own; annotation = None } ] } }
  | _ -> f

(* s = super() of a method *)
let super_named (f : A.funcdef) : A.funcdef =
  let is_super (e : A.expr) = match e.desc with A.Call ({ desc = A.Name "super"; _ }, ([] | [ _; _ ]), []) -> true | _ -> false in
  let given = List.filter_map (fun (s : A.stmt) -> match s.s with A.Assign ([ { desc = A.Name n; _ } ], v) when is_super v -> Some (n, v) | _ -> None) f.body in
  List.fold_left (fun (f : A.funcdef) (n, (v : A.expr)) ->
      let rec sites (body : A.stmt list) = List.fold_left (fun k (s : A.stmt) ->
          let targets = match s.s with A.Assign (ts, _) -> ts | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) | A.For (t, _, _, _) -> [ t ] | _ -> [] in
          k + List.length (List.filter (fun t -> List.mem n (W.target_names t)) targets)
          + (if defined s = Some n then 1 else 0) + List.fold_left (fun k b -> k + sites b) 0 (W.blocks s)) 0 body in
      if sites f.body <> 1 || Hashtbl.mem (bound_apart f.body) n || List.exists (fun (a : A.arg) -> a.name = n) (args_of f.fargs @ f.fargs.kwonlyargs) then f
      else
        let body = List.filter (fun (s : A.stmt) -> match s.s with A.Assign ([ { desc = A.Name m; _ } ], _) when m = n -> false | _ -> true) f.body in
        let body = List.map (Ctxmgr.map_stmt (fun (e : A.expr) -> match e.desc with
            | A.Attribute ({ desc = A.Name m; loc }, x) when m = n -> { e with desc = A.Attribute ({ v with loc }, x) }
            | _ -> e)) body in
        if body = [] || mentions n body then f else { f with body }) f given

let held = "_snk_held_"

(* m.x = v of a method m: after the class, whose names v reads as its attributes *)
let given_methods (c : A.classdef) : A.classdef * A.stmt list =
  let methods = List.filter_map (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> Some f.fname | _ -> None) c.cbody in
  let inside = W.assigned_names c.cbody in
  let own n = Hashtbl.mem inside n || List.mem n methods in
  let plain (v : A.expr) = not (W.exists_expr (fun (e : A.expr) -> match e.desc with
      | A.Lambda _ | A.ListComp _ | A.SetComp _ | A.DictComp _ | A.GeneratorExp _ | A.NamedExpr _ -> true | _ -> false) v) in
  let of_class at (e : A.expr) = Ctxmgr.map_expr (fun (e : A.expr) -> match e.desc with
      | A.Name n when own n -> { A.desc = A.Attribute (A.mk (A.Name c.cname) at, n); loc = at } | _ -> { e with loc = at }) e in
  let k = ref 0 in
  let stays, after = List.partition_map (fun (s : A.stmt) -> match s.s with
      | A.Assign ([ { desc = A.Attribute ({ desc = A.Name m; _ }, _); _ } as t ], v) when List.mem m methods && plain v ->
        incr k;
        let at = { s.sloc with A.line = s.sloc.end_line; col = s.sloc.end_col + !k } in
        Right { A.sloc = at; s = A.Assign ([ of_class at t ], of_class at v) }
      | _ -> Left s) c.cbody in
  ((if after = [] then c else { c with cbody = stays }), after)

(* A method that a decorator of the program's gives the class, by its first parameter's name (@classproperty def x(cls)): a function before
   the class, for what it is called with is no object of the class *)
let given_class (c : A.classdef) : A.stmt list * A.classdef =
  let before = ref [] in
  let inside = W.assigned_names c.cbody in
  let own_reads (e : A.expr) = W.exists_expr (fun (x : A.expr) -> match x.desc with A.Name n -> Hashtbl.mem inside n | _ -> false) e in
  let cbody = List.map (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef ({ decorators = _ :: _ as ds; is_async = false; _ } as f)
        when (match args_of f.fargs with { name = "cls"; _ } :: _ -> true | _ -> false) && not (List.mem f.fname [ "__new__"; "__init_subclass__"; "__class_getitem__" ])
             && List.for_all (fun (d : A.expr) -> match d.desc with
                 | A.Name n | A.Call ({ desc = A.Name n; _ }, _, _) -> not (List.mem n Small_forms.known) && not (own_reads d) | _ -> false) ds
             && not (List.exists own_reads (f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults)) ->
        let shown = Option.value (Hashtbl.find_opt Diag.shown_names f.fname) ~default:f.fname in
        let hidden = Printf.sprintf "%s$%d" shown (300_000 + s.sloc.line) in
        Hashtbl.replace Diag.shown_names hidden shown;
        let l = (List.hd ds).loc in
        before := { A.sloc = { s.sloc with line = l.line; col = l.col }; s = A.FunctionDef { f with fname = hidden; decorators = [] } } :: !before;
        { A.sloc = l; s = A.Assign ([ A.mk (A.Name f.fname) l ], List.fold_right (fun (d : A.expr) x -> A.mk (A.Call (d, [ x ], [])) d.loc) ds (A.mk (A.Name hidden) { l with col = l.col + 1 })) }
      | _ -> s) c.cbody in
  (List.rev !before, if !before = [] then c else { c with cbody })

(* The functions of a class's body that the body itself calls, as a decorator or for a value: each a function before the class, which the
   method calls. (The body has names that the module does not: a default that reads one keeps the function where it is.) *)
let called_inside (c : A.classdef) : A.stmt list * A.classdef =
  let inside = W.assigned_names c.cbody in
  let binds n (s : A.stmt) = Hashtbl.mem (W.assigned_names [ s ]) n || W.def_name s = Some n in
  let reads n = W.exists_expr (fun (x : A.expr) -> x.desc = A.Name n) in
  let outer (s : A.stmt) = match s.s with
    | A.FunctionDef f -> f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults
    (* (x = f and x = property(f) are the class's as they are: Dynamic, Small_forms) *)
    | A.ClassDef _ | A.Assign (_, { desc = A.Name _ | A.Call ({ desc = A.Name ("property" | "staticmethod" | "classmethod"); _ }, _, _); _ }) -> []
    | _ -> W.own_exprs s in
  let own_reads (e : A.expr) = W.exists_expr (fun (x : A.expr) -> match x.desc with
      | A.Name n -> Hashtbl.mem inside n || List.exists (binds n) c.cbody | _ -> false) e in
  let of_class (e : A.expr) = match e.desc with A.Name ("super" | "__class__") -> true | _ -> false in
  let moved = List.filter_map (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef ({ decorators = []; fname; _ } as f)
        when List.length (List.filter (binds fname) c.cbody) = 1
             && List.exists (fun s -> List.exists (reads fname) (outer s)) c.cbody
             && not (List.exists own_reads (f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults))
             && not (W.contains_yield f.body)
             && not (let found = ref false in
                     List.iter (fun s -> ignore (Ctxmgr.map_stmt (fun e -> if of_class e then found := true; e) s)) f.body; !found) ->
        let hidden = Printf.sprintf "%s$%d" fname (200_000 + s.sloc.line) in
        Hashtbl.replace Diag.shown_names hidden fname;
        Some (fname, hidden, s, f)
      | _ -> None) c.cbody in
  if moved = [] then ([], c)
  else begin
    let rename (e : A.expr) = match e.desc with
      | A.Name n -> (match List.find_opt (fun (m, _, _, _) -> m = n) moved with Some (_, hidden, _, _) -> { e with desc = A.Name hidden } | None -> e)
      | _ -> e in
    let ex = Ctxmgr.map_expr rename in
    let cbody = List.map (fun (s : A.stmt) -> match s.s with
        | A.FunctionDef f when List.exists (fun (n, _, _, _) -> n = f.fname) moved ->
          let _, hidden, _, _ = List.find (fun (n, _, _, _) -> n = f.fname) moved in
          let at = { s.sloc with col = s.sloc.col + 1 } in
          let e d = A.mk d at in
          let arg n = { A.name = n; annotation = None; aloc = at } in
          let doc = match f.body with { s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as d :: _ -> [ d ] | _ -> [] in
          { s with s = A.FunctionDef { f with returns = None; type_params = []; is_async = false;
                                              fargs = { posonlyargs = []; args = []; vararg = Some (arg "a"); kwonlyargs = []; kw_defaults = []; kwarg = Some (arg "k"); defaults = [] };
                                              body = doc @ [ { A.sloc = at; s = A.Return (Some (e (A.Call (e (A.Name hidden), [ e (A.Starred (e (A.Name "a"))) ],
                                                                                                    [ { A.arg = None; value = e (A.Name "k"); kloc = at } ])))) } ] } }
        | A.FunctionDef f ->
          { s with s = A.FunctionDef { f with decorators = List.map ex f.decorators;
                                              fargs = { f.fargs with defaults = List.map ex f.fargs.defaults; kw_defaults = List.map (Option.map ex) f.fargs.kw_defaults } } }
        | A.ClassDef _ -> s
        | _ -> Ctxmgr.map_stmt rename s) c.cbody in
    (List.map (fun (_, hidden, (s : A.stmt), f) -> { s with s = A.FunctionDef { f with fname = hidden } }) moved, { c with cbody })
  end

let module_ (m : A.module_) : A.module_ =
  let tops = W.assigned_names m.body in
  let own n = Hashtbl.mem tops n || List.exists (fun (s : A.stmt) -> W.def_name s = Some n || List.mem n (W.import_names s)) m.body in
  let wraps = List.filter (fun n -> not (own n)) [ "staticmethod"; "classmethod" ] in
  let method_ (f : A.funcdef) =
    let is n = List.exists (fun (d : A.expr) -> d.desc = A.Name n) f.decorators in
    if is "staticmethod" then f
    else super_named @@ named_first (if is "classmethod" || List.mem f.fname [ "__new__"; "__init_subclass__"; "__class_getitem__" ] then "cls" else "self") f in
  let rec class_ (c : A.classdef) : A.classdef =
    let count n = List.length (List.filter (fun s -> Hashtbl.mem (W.assigned_names [ s ]) n || W.def_name s = Some n) c.cbody) in
    let cbody = List.concat_map (fun (b : A.stmt) -> match b.s with
        | A.Expr { desc = A.Constant A.Ellipsis; _ } -> [ { b with s = A.Pass } ]
        | A.Assign ([ ({ desc = A.Name x; _ } as t) ], { desc = A.Call ({ desc = A.Name kind; loc }, [ f ], []); _ }) when List.mem kind wraps && count x = 1 ->
          let at k d = A.mk d { loc with col = loc.col + k } in
          let arg n = { A.name = n; annotation = None; aloc = (at 1 A.(Name "")).loc } in
          let first = if kind = "classmethod" then [ "cls" ] else [] in
          let call = at 3 (A.Call (at 3 (A.Attribute (at 3 (A.Name c.cname), held ^ x)), List.map (fun n -> at 3 (A.Name n)) first @ [ at 3 (A.Starred (at 3 (A.Name "a"))) ],
                                   [ { A.arg = None; value = at 3 (A.Name "k"); kloc = (at 3 (A.Name "")).loc } ])) in
          [ { b with s = A.Assign ([ { t with desc = A.Name (held ^ x) } ], f) };
            { A.sloc = (at 1 (A.Name "")).loc;
              s = A.FunctionDef { A.fname = x; decorators = [ at 0 (A.Name kind) ]; returns = None; type_params = []; is_async = false;
                                  fargs = { posonlyargs = List.map arg first; args = []; vararg = Some (arg "a"); kwonlyargs = []; kw_defaults = []; kwarg = Some (arg "k"); defaults = [] };
                                  body = [ { A.sloc = (at 2 (A.Name "")).loc; s = A.Return (Some call) } ] } } ]
        | A.FunctionDef f -> [ { b with s = A.FunctionDef (method_ { f with body = List.map stmt f.body }) } ]
        | _ -> [ stmt b ]) c.cbody in
    { c with cbody }
  and stmt (s : A.stmt) : A.stmt = match s.s with
    | A.ClassDef c -> { s with s = A.ClassDef (class_ c) }
    | A.FunctionDef f -> { s with s = A.FunctionDef { f with body = List.map stmt f.body } }
    | _ -> W.map_blocks (List.map stmt) s in
  let plain (e : A.expr) = match e.desc with
    | A.Call ({ desc = A.Name "staticmethod"; _ }, [ f ], []) when List.mem "staticmethod" wraps -> f
    | _ -> e in
  let body = List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.ClassDef c ->
        let c, after = given_methods c in
        let first, c = given_class c in
        let before, c = called_inside c in
        first @ before @ [ { s with s = A.ClassDef c } ] @ after
      | _ -> [ s ]) m.body in
  let body = List.map stmt body in
  (* (after the classes: what is left of staticmethod() is outside them, but as a decorator, which is no call) *)
  { A.body = List.map (fun (s : A.stmt) -> match s.s with A.ClassDef _ -> s | _ -> Ctxmgr.map_stmt plain s) body }
