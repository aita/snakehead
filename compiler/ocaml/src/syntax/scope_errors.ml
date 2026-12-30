(* SPDX-License-Identifier: MIT *)
(* SyntaxErrors that CPython gives once it has the tree, beside those of Cpython_warnings and Walrus: `__debug__` bound, `return` in no
   function, a yield in an annotation, and a `global` or `nonlocal` of a parameter or after a use. Run on each module's tree before the
   checker, unreached functions' too. *)

module A = Ast
module W = Ast_walk

let bound (loc : A.loc) n = if n = "__debug__" then Diag.error loc "cannot assign to __debug__ (CPython's SyntaxError)"

let args_of (a : A.arguments) = a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg

(* ([:=] is Walrus's) *)
let rec expr (e : A.expr) =
  (match e.desc with
   | A.Call (_, _, kws) -> List.iter (fun (k : A.keyword) -> Option.iter (bound k.kloc) k.arg) kws
   | A.Lambda (a, _) -> List.iter (fun (x : A.arg) -> bound x.aloc x.name) (args_of a)
   | A.ListComp (_, gs) | A.SetComp (_, gs) | A.GeneratorExp (_, gs) | A.DictComp (_, _, gs) -> List.iter (fun (g : A.comprehension) -> target g.target) gs
   | _ -> ());
  List.iter expr (W.children e)

and target (t : A.expr) = match t.desc with
  | A.Name n | A.Attribute (_, n) -> bound t.loc n
  | A.Tuple xs | A.List xs -> List.iter target xs
  | A.Starred x -> target x
  | _ -> ()

let annotation (x : A.expr) =
  if W.exists_expr (fun (y : A.expr) -> match y.desc with A.Yield _ | A.YieldFrom _ -> true | _ -> false) x then
    Diag.error x.loc "yield expression cannot be used within an annotation (CPython's SyntaxError)";
  expr x

(* The names a function declares global or nonlocal: no parameters, and declared before they are used *)
let declared_names (f : A.funcdef) =
  let params = List.map (fun (x : A.arg) -> x.name) (args_of f.fargs) in
  let rec stmt (s : A.stmt) =
    let names kind = List.iter (fun n ->
        if List.mem n params then Diag.error s.sloc "name '%s' is parameter and %s (CPython's SyntaxError: an error when compiling there too)" n kind;
        Option.iter (fun msg -> Diag.error s.sloc "%s (CPython's SyntaxError: an error when compiling there too)" msg)
          (W.global_misuse ~kind f.body n s.sloc)) in
    match s.s with
    | A.Global ns -> names "global" ns
    | A.Nonlocal ns -> names "nonlocal" ns
    | _ -> List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt f.body

let rec stmt ~func (s : A.stmt) =
  let type_params = List.iter (fun (p : A.type_param) -> bound p.tloc p.tname) in
  List.iter expr (W.own_exprs s);
  (match s.s with
   | A.FunctionDef f ->
     bound s.sloc f.fname;
     List.iter (fun (x : A.arg) -> bound x.aloc x.name; Option.iter annotation x.annotation) (args_of f.fargs);
     Option.iter annotation f.returns; type_params f.type_params;
     List.iter expr (f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults);
     declared_names f;
     List.iter (stmt ~func:true) f.body
   | A.ClassDef c -> bound s.sloc c.cname; type_params c.ctype_params; List.iter (stmt ~func:false) c.cbody
   | A.Return _ when not func -> Diag.error s.sloc "'return' outside function (CPython's SyntaxError)"
   | A.Assign (ts, _) | A.Delete ts -> List.iter target ts
   | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) | A.For (t, _, _, _) -> target t
   | A.With (items, _) -> List.iter (fun (i : A.withitem) -> Option.iter target i.optional_vars) items
   | A.Try (_, hs, _, _) -> List.iter (fun (h : A.handler) -> Option.iter (bound h.hloc) h.hname) hs
   | A.Import als | A.ImportFrom (_, als, _) -> List.iter (fun (a : A.alias) -> bound s.sloc (Option.value a.asname ~default:a.aname)) als
   | _ -> ());
  List.iter (List.iter (stmt ~func)) (W.blocks s)

let check (m : A.module_) = List.iter (stmt ~func:false) m.body
