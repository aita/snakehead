(* SPDX-License-Identifier: MIT *)
(* The @overload defs of the methods in class bodies: taken out of the tree before the checker, so
   that what follows sees one def of each method, its implementation, and kept by the place of that
   def, where declaring the method reads their signatures (Decl.declare_method). A module
   function's stay in the tree (Decl.declare_overloads).

   Overloads of which one is generic, a function's or a method's, become a def of their own each, of
   the overload's signature and the implementation's body (variants).

   And `__radd__ = __add__` in a class body: a def of the second name with the first's parameters,
   overloads and body, each place in it a copy's (Ast.copied). *)

module A = Ast

let is_overload (d : A.expr) = match d.desc with
  | A.Name "overload" | A.Attribute ({ desc = A.Name "typing"; _ }, "overload") -> true
  | _ -> false

(* by module and the place of the implementation: the overloads, in order *)
let of_methods : (string * A.loc, A.stmt list) Hashtbl.t = Hashtbl.create 8

let single (s : A.stmt) n = Diag.error s.sloc "Single overload definition, multiple required: write %s without @overload, or another one" n

let class_body ~md (body : A.stmt list) =
  let stub (s : A.stmt) = match s.s with A.FunctionDef f when List.exists is_overload f.decorators -> Some f.fname | _ -> None in
  if not (List.exists (fun s -> stub s <> None) body) then body
  else begin
    let waiting = ref [] in   (* the name and the overloads read, before their implementation *)
    let missing (n, stubs) =
      Diag.error (List.hd stubs : A.stmt).sloc "the overloads of %s need an implementation: a def of it without @overload after them" n in
    let kept = List.filter (fun (s : A.stmt) ->
        match (stub s, s.s, !waiting) with
        | Some n, _, [ (n', stubs) ] when n = n' -> waiting := [ (n, stubs @ [ s ]) ]; false
        | Some n, _, w -> List.iter missing w; waiting := [ (n, [ s ]) ]; false
        | None, A.FunctionDef f, [ (n, stubs) ] when f.fname = n -> Hashtbl.replace of_methods (md, s.sloc) stubs; waiting := []; true
        | None, _, w -> List.iter missing w; true) body in
    List.iter missing !waiting;
    kept
  end

(* -- generic overloads ---------------------------------------------------------------- *)

(* The def of the [k]-th overload of [n]: the first keeps the name *)
let variant k n = if k = 0 then n else Printf.sprintf "$ov%d_%s" k n

(* ... of [n], a def's name: which one it is, and of what *)
let variant_of n =
  if not (String.starts_with ~prefix:"$ov" n) then None
  else Option.bind (String.index_opt n '_') (fun i ->
      Option.map (fun k -> (k, String.sub n (i + 1) (String.length n - i - 1))) (int_of_string_opt (String.sub n 3 (i - 3))))

(* What goes with [n] where the program reaches it: the defs of its other overloads *)
let parts n = if n <> "" && n.[0] = '$' then [] else List.init 9 (fun k -> variant (k + 1) n)

(* The parameters of these defs annotated None, by file and place: a def of its own takes one *)
let none_params : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 8

(* The builtin types isinstance() tells apart by their names *)
let builtin_types = [ "int"; "str"; "float"; "bool"; "list"; "dict"; "set"; "frozenset"; "tuple"; "bytes"; "bytearray"; "None" ]

let never_none = [ "Callable"; "Iterable"; "Iterator"; "Generator"; "Sequence"; "Mapping"; "type" ]

(* The body of an implementation for one overload: [heads] gives the names of the types a parameter it
   never assigns may have, so that isinstance() and `is None` of it are known, and the code they
   rule out is left out. [classes]: those of the names that are classes of the program, of which none is a builtin type nor one of [apart]. *)
let for_overload ?(classes = []) ?(apart = []) ~(heads : string -> string list option) (body : A.stmt list) =
  let all p = function
    | Some (_ :: _ as hs) ->
      let answers = List.map p hs in
      if List.for_all (fun a -> a = Some true) answers then Some true
      else if List.for_all (fun a -> a = Some false) answers then Some false
      else None
    | _ -> None in
  let is_a h (t : A.expr) =
    let builtin n = List.mem n builtin_types in
    match t.desc with
    | A.Name x when h = x -> Some true
    | A.Name x when (h = "bool" && x = "int") -> Some true
    | A.Name x when (h = "int" && x = "bool") || (h = "float" && (x = "int" || x = "bool")) -> None
    | A.Name x when builtin h && builtin x -> Some false
    | A.Name x when List.mem h classes && (List.mem x builtin_types || List.mem x apart) -> Some false
    | _ -> None in
  let rec test (e : A.expr) =
    match e.desc with
    | A.Call ({ desc = A.Name "isinstance"; _ }, [ { desc = A.Name p; _ }; t ], []) ->
      let ts = match t.desc with A.Tuple ts -> ts | _ -> [ t ] in
      all (fun h ->
          let answers = List.map (is_a h) ts in
          if List.mem (Some true) answers then Some true else if List.mem None answers then None else Some false) (heads p)
    | A.Compare ({ desc = A.Name p; _ }, [ (A.Is | A.IsNot) as op ], [ { desc = A.Constant A.None_; _ } ]) ->
      Option.map (fun yes -> yes = (op = A.Is))
        (all (fun h -> if h = "None" then Some true else if List.mem h builtin_types || List.mem h never_none then Some false else None) (heads p))
    | A.Constant (A.Bool v) -> Some v   (* (an answer put in already) *)
    | A.UnaryOp (A.Not, x) -> Option.map not (test x)
    | A.BoolOp (A.And, xs) ->
      let ts = List.map test xs in
      if List.for_all (fun t -> t = Some true) ts then Some true
      else (match ts with Some false :: _ -> Some false | _ -> None)
    | A.BoolOp (A.Or, xs) ->
      let ts = List.map test xs in
      if List.for_all (fun t -> t = Some false) ts then Some false
      else (match ts with Some true :: _ -> Some true | _ -> None)
    | _ -> None in
  let expr = Ctxmgr.map_expr (fun (e : A.expr) ->
      match e.desc with
      | A.IfExp (c, a, b) -> (match test c with Some true -> a | Some false -> b | None -> e)
      | _ -> (match test e with Some v -> { e with desc = A.Constant (A.Bool v) } | None -> e)) in
  let rec ends (b : A.stmt list) = match List.rev b with
    | { s = A.Return _ | A.Raise _ | A.Break | A.Continue; _ } :: _ -> true
    | { s = A.If (_, a, b); _ } :: _ -> ends a && ends b
    | _ -> false in
  let rec block (b : A.stmt list) =
    match b with
    | [] -> []
    | ({ s = A.If (c, yes, no); _ } as s) :: rest -> (
      match test c with
      | Some v ->
        let taken = block (if v then yes else no) in
        if ends taken then taken else taken @ block rest
      | None -> { s with s = A.If (expr c, whole yes, block no) } :: block rest)
    | s :: rest -> stmt s :: block rest
  and whole b = match block b with [] -> [ { A.s = A.Pass; sloc = (List.hd b).A.sloc } ] | b -> b
  and stmt (s : A.stmt) =
    let e = expr and eo = Option.map expr in
    { s with s = (match s.s with
          | A.While (c, b, o) -> A.While (e c, whole b, block o)
          | A.For (t, i, b, o) -> A.For (e t, e i, whole b, block o)
          | A.With (items, b) -> A.With (items, whole b)
          | A.Try (b, hs, o, f) -> A.Try (whole b, List.map (fun (h : A.handler) -> { h with hbody = whole h.hbody }) hs, block o, block f)
          | A.Return x -> A.Return (eo x)
          | A.Expr x -> A.Expr (e x)
          | A.Assign (ts, v) -> A.Assign (List.map e ts, e v)
          | A.AnnAssign (t, a, v, k) -> A.AnnAssign (e t, a, eo v, k)
          | A.AugAssign (t, o, v) -> A.AugAssign (e t, o, e v)
          | A.Raise (a, b) -> A.Raise (eo a, eo b)
          | d -> d) } in
  match block body with [] -> [ { A.s = A.Pass; sloc = (List.hd body).A.sloc } ] | b -> b

(* The names of the types an annotation holds; None where it does not say *)
let rec type_heads ~tparams (e : A.expr) =
  match e.desc with
  | A.Constant A.None_ -> Some [ "None" ]
  | A.Name n when List.mem n tparams || n = "Any" || n = "object" -> None
  | A.Name n -> Some [ n ]
  | A.Subscript ({ desc = A.Name ("Optional" | "Union" | "Annotated" | "Literal" | "Final"); _ }, _) -> None
  | A.Subscript (b, _) -> type_heads ~tparams b
  | A.BinOp (a, A.BitOr, b) -> (match (type_heads ~tparams a, type_heads ~tparams b) with Some x, Some y -> Some (x @ y) | _ -> None)
  | _ -> None

(* The names the comprehensions and the lambdas of [body] bind: in them, another thing than a parameter *)
let inner_names (body : A.stmt list) =
  let rec names (e : A.expr) =
    (match e.desc with
     | A.ListComp (_, gs) | A.SetComp (_, gs) | A.DictComp (_, _, gs) | A.GeneratorExp (_, gs) ->
       List.concat_map (fun (g : A.comprehension) -> Ast_walk.target_names g.target) gs
     | A.Lambda (a, _) ->
       List.map (fun (a : A.arg) -> a.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg)
     | _ -> []) @ List.concat_map names (Ast_walk.children e) in
  List.concat_map names (Ast_walk.stmt_exprs { A.s = A.If (A.mk (A.Constant A.None_) A.no_loc, body, []); sloc = A.no_loc })

(* [body] with each group of overloads of which one, or the implementation, is generic as a def for each
   overload. A group some part of which has no such form is left as it is (Decl refuses it). *)
let variants (body : A.stmt list) =
  let stub (s : A.stmt) = match s.s with A.FunctionDef f when List.exists is_overload f.decorators -> Some f | _ -> None in
  let args (f : A.funcdef) = f.fargs.posonlyargs @ f.fargs.args @ f.fargs.kwonlyargs in
  let defaults (f : A.funcdef) =
    let pos = f.fargs.posonlyargs @ f.fargs.args in
    let skip = List.length pos - List.length f.fargs.defaults in
    List.concat (List.mapi (fun i (a : A.arg) -> if i >= skip then [ (a.name, List.nth f.fargs.defaults (i - skip)) ] else []) pos)
    @ List.concat (List.map2 (fun (a : A.arg) d -> match d with Some d -> [ (a.name, d) ] | None -> []) f.fargs.kwonlyargs f.fargs.kw_defaults) in
  let make (impl : A.stmt) (g : A.funcdef) (stubs : (A.stmt * A.funcdef) list) =
    let assigned = Ast_walk.assigned_names g.body in
    Hashtbl.iter (fun n () -> Hashtbl.replace assigned n ()) (Ast_walk.handler_names g.body);
    List.iter (fun n -> Hashtbl.replace assigned n ()) (inner_names g.body);
    let has_default = defaults g in
    let names = List.map (fun (a : A.arg) -> a.name) (args g) in
    let fits (f : A.funcdef) =
      let own = List.map (fun (a : A.arg) -> a.name) (args f) in
      own = names && f.fargs.vararg = None && f.fargs.kwarg = None && List.length f.decorators = 1 && not f.is_async
      && List.for_all (fun (n, _) -> List.mem_assoc n has_default) (defaults f) in
    if g.decorators <> [] || g.is_async || g.fargs.vararg <> None || g.fargs.kwarg <> None || List.length stubs > 9
       || not (List.for_all (fun (_, f) -> fits f) stubs) then None
    else
      Some (List.mapi (fun k ((s : A.stmt), (f : A.funcdef)) ->
          let at = if k = 0 then Fun.id else A.copied (40 + k) in
          let sloc = at impl.sloc in
          let tparams = List.map (fun (p : A.type_param) -> p.tname) f.type_params in
          let heads n =
            if Hashtbl.mem assigned n then None
            else Option.bind (List.find_opt (fun (a : A.arg) -> a.name = n) (args f)) (fun (a : A.arg) -> Option.bind a.annotation (type_heads ~tparams)) in
          (* (an overload's `= ...` is the implementation's default) *)
          let given = List.map (fun (n, _) -> List.assoc n has_default) in
          let fdefaults = defaults f in
          let pos = List.filter (fun (n, _) -> not (List.exists (fun (a : A.arg) -> a.name = n) f.fargs.kwonlyargs)) fdefaults in
          let kw_defaults = List.map (fun (a : A.arg) -> Option.map (fun _ -> List.assoc a.name has_default) (List.assoc_opt a.name fdefaults)) f.fargs.kwonlyargs in
          let b = for_overload ~heads g.body in
          List.iter (fun (a : A.arg) -> match a.annotation with
              | Some { desc = A.Constant A.None_; _ } -> Hashtbl.replace none_params (!Diag.file, a.aloc) ()
              | _ -> ()) (args f);
          let fname = variant k f.fname in
          if k > 0 then begin
            Hashtbl.replace Diag.shown_names fname f.fname;
            Ctxmgr.name_source fname sloc.line f.fname
          end;
          ignore s;
          { A.s = A.FunctionDef { f with fname; decorators = []; fargs = { f.fargs with defaults = given pos; kw_defaults };
                                         body = (if k = 0 then b else Decorate.copy_body (40 + k) b) }; sloc }) stubs) in
  let is_generic (f : A.funcdef) = f.type_params <> [] in
  let rec go = function
    | [] -> []
    | s :: _ as all when stub s <> None -> (
      let name = (Option.get (stub s)).fname in
      let rec take acc = function
        | s :: rest when (match stub s with Some f -> f.fname = name | None -> false) -> take ((s, Option.get (stub s)) :: acc) rest
        | rest -> (List.rev acc, rest) in
      let stubs, rest = take [] all in
      (match stubs, rest with
       | [ (only, _) ], { s = A.FunctionDef g; _ } :: _ when g.fname = name -> single only name
       | _ -> ());
      match rest with
      | ({ A.s = A.FunctionDef g; _ } as impl) :: after when g.fname = name && (is_generic g || List.exists (fun (_, f) -> is_generic f) stubs) -> (
        match make impl g stubs with
        | Some defs -> defs @ go after
        | None -> List.map fst stubs @ (impl :: go after))
      | _ -> List.map fst stubs @ go rest)
    | s :: rest -> s :: go rest in
  if List.exists (fun s -> stub s <> None) body then go body else body

let special n = String.length n > 4 && String.starts_with ~prefix:"__" n && String.ends_with ~suffix:"__" n

let aliases ~md (body : A.stmt list) =
  let copies = ref 0 in
  let rec go before = function
    | [] -> []
    | ({ A.s = A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Name m; _ }); sloc } as s) :: rest when special n && special m -> (
      let def (d : A.stmt) = match d.s with A.FunctionDef f when f.fname = m && f.decorators = [] -> Some (d, f) | _ -> None in
      match List.find_map def before with
      | Some (d, f) ->
        incr copies;
        let made = { A.s = A.FunctionDef { f with fname = n; body = Decorate.copy_body !copies f.body }; sloc } in
        Option.iter (fun stubs ->
            Hashtbl.replace of_methods (md, sloc)
              (List.map (fun (o : A.stmt) -> match o.s with A.FunctionDef g -> { o with s = A.FunctionDef { g with fname = n } } | _ -> o) stubs))
          (Hashtbl.find_opt of_methods (md, d.sloc));
        made :: go (made :: before) rest
      | None -> s :: go (s :: before) rest)
    | s :: rest -> s :: go (s :: before) rest in
  go [] body

let module_ ~md (m : A.module_) : A.module_ =
  { A.body = List.map (fun (s : A.stmt) ->
        match s.s with
        | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = aliases ~md (class_body ~md (variants c.cbody)) } }
        | _ -> s) (variants m.body) }
