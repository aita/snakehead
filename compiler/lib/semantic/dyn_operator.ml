(* SPDX-License-Identifier: MIT *)
(* operator and functools.reduce in a program's dynamic code. operator.py and functools.py are typed
   (add's operands are ints, floats or strs), so that none of their functions could be a value there;
   stdlib/_operator.py and stdlib/_functools.py have the same functions for any values. In a module of dynamic code

     import operator [as o]            is  import _operator as operator [or o]
     from operator import add          is  from _operator import add
     from functools import reduce, f   is  from _functools import reduce; from functools import f
     functools.reduce                  is  reduce, imported at the module's top under a hidden name

   where the name is the standard module's (a program may have a module operator of its own); and
   max or min given to reduce is the function of two values, lambda a, b: max(a, b) (as a value
   elsewhere dynamic code takes it as the function of one iterable, sorted(xs, key=max)). *)

module A = Syntax.Ast
module W = Syntax.Ast_walk

let twin = "_operator"
let functools_twin = "_functools"
let hidden_reduce = "$dyn_reduce"

(* A block's imports, rewritten; the names bound to the module functools go to [functools], those
   bound to its reduce to [reduces] *)
let rec imports ~std functools reduces (body : A.stmt list) : A.stmt list =
  List.concat_map (fun (s : A.stmt) ->
      match s.s with
      | A.Import aliases ->
        [ { s with s = A.Import (List.map (fun (a : A.alias) ->
              if a.aname = "functools" && std "functools" then functools := Option.value a.asname ~default:"functools" :: !functools;
              if a.aname = "operator" && std "operator" then { a with aname = twin; asname = Some (Option.value a.asname ~default:"operator") }
              else a) aliases) } ]
      | A.ImportFrom (Some "operator", aliases, 0) when std "operator" -> [ { s with s = A.ImportFrom (Some twin, aliases, 0) } ]
      | A.ImportFrom (Some "functools", aliases, 0) when std "functools" ->
        let reduce, others = List.partition (fun (a : A.alias) -> a.aname = "reduce") aliases in
        List.iter (fun (a : A.alias) -> reduces := Option.value a.asname ~default:"reduce" :: !reduces) reduce;
        List.filter_map (fun (m, xs) -> if xs = [] then None else Some { s with s = A.ImportFrom (Some m, xs, 0) }) [ (functools_twin, reduce); ("functools", others) ]
      | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with body = imports ~std functools reduces f.body } } ]
      | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = imports ~std functools reduces c.cbody } } ]
      | _ -> [ W.map_blocks (imports ~std functools reduces) s ]) body

(* Whether the module binds [n] anywhere in another way than an import: then n.reduce is left *)
let bound_otherwise (body : A.stmt list) n =
  let found = ref (Hashtbl.mem (W.assigned_names body) n) in
  let target (e : A.expr) = if List.mem n (W.target_names e) then found := true in
  let expr (e : A.expr) =
    (match e.desc with
     | A.Lambda (args, _) ->
       List.iter (fun (a : A.arg) -> if a.name = n then found := true)
         (args.posonlyargs @ args.args @ args.kwonlyargs @ Option.to_list args.vararg @ Option.to_list args.kwarg)
     | A.ListComp (_, gs) | A.SetComp (_, gs) | A.DictComp (_, _, gs) | A.GeneratorExp (_, gs) ->
       List.iter (fun (g : A.comprehension) -> target g.target) gs
     | A.NamedExpr (t, _) -> target t
     | _ -> ());
    e in
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.FunctionDef f -> if Hashtbl.mem (W.scope_bindings f) n then found := true
     | A.ClassDef c -> if c.cname = n then found := true
     | _ -> ());
    List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt body;
  List.iter (fun s -> ignore (Syntax.Ctxmgr.map_stmt expr s)) body;
  !found

let module_ ~std (m : A.module_) : A.module_ =
  let functools = ref [] and reduces = ref [] in
  let body = imports ~std functools reduces m.body in
  let only_imported = List.filter (fun n -> not (bound_otherwise body n)) in
  let functools = only_imported !functools and reduces = only_imported !reduces in
  if functools = [] && reduces = [] then { A.body }
  else begin
    let used = ref false in
    let pair_functions = only_imported [ "max"; "min" ] in
    let of_two (f : A.expr) = match f.desc with
      | A.Name n when List.mem n pair_functions ->
        let e d = A.mk d f.loc in
        let arg name = { A.name; annotation = None; aloc = f.loc } in
        e (A.Lambda ({ A.posonlyargs = []; args = [ arg "a"; arg "b" ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] },
                     e (A.Call (f, [ e (A.Name "a"); e (A.Name "b") ], []))))
      | _ -> f in
    let rewrite (e : A.expr) = match e.desc with
      | A.Attribute ({ desc = A.Name n; _ }, "reduce") when List.mem n functools -> used := true; { e with desc = A.Name hidden_reduce }
      | A.Call (({ desc = A.Name n; _ } as r), f :: rest, kws) when n = hidden_reduce || List.mem n reduces ->
        { e with desc = A.Call (r, of_two f :: rest, kws) }
      | _ -> e in
    let body = List.map (Syntax.Ctxmgr.map_stmt rewrite) body in
    if not !used then { A.body }
    else begin
      let at = match body with s :: _ -> { s.sloc with end_line = s.sloc.line; end_col = s.sloc.col } | [] -> A.no_loc in
      let import = { A.s = A.ImportFrom (Some functools_twin, [ { A.aname = "reduce"; asname = Some hidden_reduce; alias_loc = at } ], 0); sloc = at } in
      match body with
      | ({ s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as doc) :: rest -> { A.body = doc :: import :: rest }
      | _ -> { A.body = import :: body }
    end
  end
