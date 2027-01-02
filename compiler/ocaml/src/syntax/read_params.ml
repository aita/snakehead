(* SPDX-License-Identifier: MIT *)
(* Parameters of Iterable[T], Sequence[T] and Mapping[K, V] (collections.abc), of a program's functions and methods,
   and type parameters bound by one of them (`def f[S: Sequence[int]](xs: S) -> S`).

   Such a function is written once for each type a call may give there, as the overloads of one with several
   defs are (Overloads.variants), so that what its body does with the parameter is what CPython does with
   that type: a list read twice is read twice.

     Iterable[T]     list[T], tuple[T, ...], Iterator[T]
     Sequence[T]     list[T], tuple[T, ...]
     Mapping[K, V]   dict[K, V]

   The body may only read it: what mypy says of the parameter's own type is asked here, where a def for a list
   would take more. A def whose body does not check for its type is an error only where a call needs it
   (Check_generics.variant_call). A str, a dict, a range or a view for an Iterable is given as an iterator of its
   items, where the body reads the parameter once ([read_once]). *)

module A = Ast
module W = Ast_walk

let error = Diag.error

let kinds = [ "Iterable"; "Sequence"; "Mapping" ]

(* What a def made here is of: by its module and place, the parameters of an Iterable that its body reads once,
   and all of those written with one of the three types *)
type made = { once : string list; params : (string * string) list }
let of_def : (string * A.loc, made) Hashtbl.t = Hashtbl.create 8

(* The names the module has for the three, as it imports them *)
let names_of (m : A.module_) =
  let names = Hashtbl.create 4 in
  List.iter (fun (s : A.stmt) -> match s.s with
      | A.ImportFrom (Some ("collections.abc" | "typing"), als, 0) ->
        List.iter (fun (a : A.alias) -> if List.mem a.aname kinds && a.asname = None then Hashtbl.replace names a.aname ()) als
      | _ -> ()) m.body;
  names

let rec map_ann f (e : A.expr) =
  match f e with
  | Some e -> e
  | None ->
    match e.desc with
    | A.Subscript (b, i) -> { e with desc = A.Subscript (map_ann f b, map_ann f i) }
    | A.BinOp (a, op, b) -> { e with desc = A.BinOp (map_ann f a, op, map_ann f b) }
    | A.Tuple xs -> { e with desc = A.Tuple (List.map (map_ann f) xs) }
    | A.List xs -> { e with desc = A.List (List.map (map_ann f) xs) }
    | _ -> e

(* The `Iterable[T]` of an annotation: it, or it in `Iterable[T] | None` *)
let rec found names (e : A.expr) =
  match e.desc with
  | A.Subscript ({ desc = A.Name n; _ }, i) when Hashtbl.mem names n -> Some (n, e, i)
  | A.BinOp (a, A.BitOr, b) -> (match found names a with Some x -> Some x | None -> found names b)
  | A.Subscript ({ desc = A.Name "Optional"; _ }, a) -> found names a
  | _ -> None

let choices n (at : A.expr) (i : A.expr) =
  let mk d = A.mk d at.loc in
  let of_ name = mk (A.Subscript (mk (A.Name name), i)) in
  let list = of_ "list" and tuple = mk (A.Subscript (mk (A.Name "tuple"), mk (A.Tuple [ i; mk (A.Constant A.Ellipsis) ]))) in
  match n with
  | "Iterable" -> [ list; tuple; of_ "Iterator" ]
  | "Sequence" -> [ list; tuple ]
  | _ -> [ of_ "dict" ]

let args (f : A.funcdef) = f.fargs.posonlyargs @ f.fargs.args @ f.fargs.kwonlyargs

(* -- what a body does with the parameter ------------------------------------------------- *)

let rec exprs_of (s : A.stmt) = W.stmt_exprs s @ List.concat_map (List.concat_map exprs_of) (W.blocks s)
                                @ (match s.s with A.FunctionDef f -> List.concat_map exprs_of f.body | _ -> [])
let rec inside (e : A.expr) = e :: List.concat_map inside (W.children e)
let is_name p (e : A.expr) = e.desc = A.Name p

let reads = function
  | "Iterable" -> []
  | "Sequence" -> [ "index"; "count" ]
  | _ -> [ "get"; "keys"; "values"; "items" ]

let written kind = kind ^ (if kind = "Mapping" then "[K, V]" else "[T]")

let check_reads kind p (body : A.stmt list) =
  let say (l : A.loc) what = error l "%s is a parameter of %s, which %s" p (written kind) what in
  let rec stmt (s : A.stmt) =
    let store (t : A.expr) = match t.desc with
      | A.Subscript (b, _) when is_name p b -> say t.loc "is only read here: take a list or a dict to change it"
      | _ -> () in
    (match s.s with
     | A.Assign (ts, _) | A.Delete ts -> List.iter store ts
     | A.AugAssign (t, _, _) ->
       store t;
       if is_name p t then say t.loc "is only read here: take a list or a dict to change it"
     | _ -> ());
    List.iter (List.iter stmt) (W.blocks s);
    (match s.s with A.FunctionDef f -> List.iter stmt f.body | _ -> ()) in
  List.iter stmt body;
  List.iter (fun (e : A.expr) -> match e.desc with
      | A.Attribute (b, n) when is_name p b && not (List.mem n (reads kind)) -> say e.loc (Printf.sprintf "has no %s" n)
      | A.Subscript (b, _) when kind = "Iterable" && is_name p b -> say e.loc "has no items by an index: take a Sequence[T], or make a list of it"
      | A.Call ({ desc = A.Name ("len" | "reversed" as f); _ }, [ a ], []) when kind = "Iterable" && is_name p a ->
        say e.loc (Printf.sprintf "has no %s(): take a Sequence[T], or make a list of it" f)
      | A.BinOp (a, _, b) when is_name p a || is_name p b -> say e.loc "has no operators: make a list or a dict of it"
      | _ -> ()) (List.concat_map inside (List.concat_map exprs_of body))

(* Whether the body reads the items of [p] once at most, so that an iterator does as well as what may be read
   again: it names [p] once, outside a loop and a function inside it, where its items are taken *)
let read_once p (body : A.stmt list) =
  let all = List.concat_map inside (List.concat_map exprs_of body) in
  let tested (e : A.expr) = match e.desc with
    | A.Compare (a, [ (A.Is | A.IsNot) ], [ { desc = A.Constant A.None_; _ } ]) -> is_name p a
    | _ -> false in
  let count = List.length (List.filter (is_name p) all) - List.length (List.filter tested all) in
  let takes = [ "sum"; "min"; "max"; "sorted"; "list"; "tuple"; "set"; "frozenset"; "enumerate"; "zip"; "map"; "filter"; "any"; "all"; "iter" ] in
  let rec expr (e : A.expr) = match e.desc with
    | A.Call ({ desc = A.Name f; _ }, xs, _) when List.mem f takes && List.exists (is_name p) xs -> true
    | A.Call ({ desc = A.Attribute (_, ("join" | "extend")); _ }, [ x ], _) when is_name p x -> true
    | A.ListComp (_, g :: _) | A.SetComp (_, g :: _) | A.DictComp (_, _, g :: _) | A.GeneratorExp (_, g :: _) -> is_name p g.iter || expr g.iter
    | A.YieldFrom x -> is_name p x
    | A.Lambda _ -> false
    | _ -> List.exists expr (W.children e) in
  let rec stmt (s : A.stmt) = match s.s with
    | A.For (_, it, _, _) -> is_name p it || expr it
    | A.While _ | A.FunctionDef _ | A.ClassDef _ -> false
    | _ -> List.exists expr (W.stmt_exprs s) || List.exists (List.exists stmt) (W.blocks s) in
  count = 0 || (count = 1 && List.exists stmt body)

(* `xs = list(xs)` in the body itself: from there on, a local of another name, which has the list's type *)
let rebound p (body : A.stmt list) =
  let assigns (s : A.stmt) = Hashtbl.mem (W.assigned_names [ s ]) p in
  let rec split before = function
    | ({ A.s = A.Assign ([ t ], _); _ } as s) :: rest when is_name p t && not (List.exists assigns before) -> Some (List.rev before, s, rest)
    | s :: rest -> split (s :: before) rest
    | [] -> None in
  match split [] body with
  | None -> (body, body)
  | Some (before, s, rest) ->
    let name = "$" ^ p in
    let rename = Ctxmgr.map_stmt (fun (e : A.expr) -> if is_name p e then { e with desc = A.Name name } else e) in
    let first = match s.s with
      | A.Assign ([ t ], v) -> { s with s = A.Assign ([ { t with desc = A.Name name } ], v) }
      | _ -> s in
    (before @ (first :: List.map rename rest), before @ [ { s with s = (match s.s with A.Assign (_, v) -> A.Expr v | d -> d) } ])

(* `ys.extend(xs)` of a tuple or an iterator [p], as extend() takes a list here: of the tuple's list, or an
   append() of each item *)
let extended p ~iterator (body : A.stmt list) =
  let rec plain (e : A.expr) = match e.desc with A.Name _ -> true | A.Attribute (b, _) -> plain b | _ -> false in
  let rec block b = List.map (fun s -> stmt (W.map_blocks block s)) b
  and stmt (s : A.stmt) = match s.s with
    | A.Expr ({ desc = A.Call (({ desc = A.Attribute (ys, "extend"); _ } as f), [ x ], []); _ } as e) when is_name p x ->
      let mk d = A.mk d x.loc in
      if not iterator then { s with s = A.Expr { e with desc = A.Call (f, [ mk (A.Call (mk (A.Name "list"), [ x ], [])) ], []) } }
      else if not (plain ys) then s
      else
        let item = mk (A.Name ("$item_" ^ p)) in
        { s with s = A.For (item, x, [ { s with s = A.Expr { e with desc = A.Call ({ f with desc = A.Attribute (ys, "append") }, [ item ], []) } } ], []) }
    | _ -> s in
  (* (join() takes no tuple held in a variable either) *)
  let join = Ctxmgr.map_stmt (fun (e : A.expr) -> match e.desc with
      | A.Call (({ desc = A.Attribute (_, "join"); _ } as f), [ x ], []) when is_name p x && not iterator ->
        { e with desc = A.Call (f, [ A.mk (A.Call (A.mk (A.Name "list") x.loc, [ x ], [])) x.loc ], []) }
      | _ -> e) in
  List.map join (block body)

(* -- the defs ------------------------------------------------------------------------------ *)

let rec product = function
  | [] -> [ [] ]
  | (k, cs) :: rest -> let more = product rest in List.concat_map (fun c -> List.map (fun r -> (k, c) :: r) more) cs

let expand ~md names (s : A.stmt) : A.stmt list =
  match s.s with
  | A.FunctionDef f ->
    let params = List.filter_map (fun (a : A.arg) -> Option.map (fun x -> (a, x)) (Option.bind a.annotation (found names))) (args f) in
    let bounds = List.filter_map (fun (p : A.type_param) -> Option.map (fun x -> (p, x)) (Option.bind p.tbound (found names))) f.type_params in
    if params = [] && bounds = [] then [ s ]
    else begin
      if List.exists Overloads.is_overload f.decorators then
        error s.sloc "an overload with a parameter of Iterable, Sequence or Mapping is not supported yet";
      if String.starts_with ~prefix:"__" f.fname && String.ends_with ~suffix:"__" f.fname then
        error s.sloc "%s with a parameter of Iterable, Sequence or Mapping is not supported yet: take a list or a dict" f.fname;
      let of_bound (p : A.type_param) =
        List.filter (fun (a : A.arg) -> match a.annotation with Some e -> is_name p.tname e | None -> false) (args f) in
      let kind_of = List.map (fun ((a : A.arg), (n, _, _)) -> (a.name, n)) params
                    @ List.concat_map (fun ((p : A.type_param), (n, _, _)) -> List.map (fun (a : A.arg) -> (a.name, n)) (of_bound p)) bounds in
      (* (a default is of one of the types: None, of none of them) *)
      let pos = f.fargs.posonlyargs @ f.fargs.args in
      let skip = List.length pos - List.length f.fargs.defaults in
      let default (a : A.arg) =
        match List.find_index (fun (b : A.arg) -> b == a) pos with
        | Some i -> if i >= skip then Some (List.nth f.fargs.defaults (i - skip)) else None
        | None -> Option.bind (List.find_index (fun (b : A.arg) -> b == a) f.fargs.kwonlyargs) (List.nth f.fargs.kw_defaults) in
      List.iter (fun (a : A.arg) ->
          if List.mem_assoc a.name kind_of then
            match default a with
            | Some { desc = A.Constant A.None_; _ } | None -> ()
            | Some d -> error d.loc "a default other than None of a parameter of %s is not supported yet" (written (List.assoc a.name kind_of))) (args f);
      let body, before = List.fold_left (fun (b, seen) (p, _) -> let b, own = rebound p b in (b, (p, own) :: seen)) (f.body, []) kind_of in
      List.iter (fun (p, kind) -> check_reads kind p (List.assoc p before)) kind_of;
      let once = List.filter_map (fun (p, kind) -> if kind = "Iterable" && read_once p (List.assoc p before) then Some p else None) kind_of in
      (* of `Iterable[T] | None` the def for a tuple takes no None (the def for a list does): its default, if it has one,
         must be the first of the parameters' *)
      let or_none (a : A.arg) at = not (List.exists (fun e -> e == at) (Option.to_list a.annotation)) in
      let bare (a : A.arg) = default a = None || (match List.filter (fun b -> default b <> None) pos with b :: _ -> b == a | [] -> true) in
      let tuple (c : A.expr) = match c.desc with A.Subscript ({ desc = A.Name "tuple"; _ }, _) -> true | _ -> false in
      let of_param (a : A.arg) n (at : A.expr) i =
        if not (or_none a at) then choices n at i else List.filter (fun c -> not (tuple c) || bare a) (choices n at i) in
      let sets = product (List.map (fun ((a : A.arg), (n, at, i)) -> (`Param (a.name, at), of_param a n at i)) params
                          @ List.map (fun ((p : A.type_param), (n, at, i)) -> (`Bound p.tname, choices n at i)) bounds) in
      if List.length sets > 10 then
        error s.sloc "%s has too many parameters of Iterable and Sequence: not supported yet (take a list for one of them)" f.fname;
      let type_params = List.filter (fun (p : A.type_param) -> not (List.exists (fun (q, _) -> q == p) bounds)) f.type_params in
      List.mapi (fun k set ->
          let sloc = if k = 0 then s.sloc else A.copied (40 + k) s.sloc in
          let ann (e : A.expr) =
            map_ann (fun (e : A.expr) -> match e.desc with
                | A.Name n -> List.find_map (function (`Bound m, c) when m = n -> Some c | _ -> None) set
                | _ -> List.find_map (function (`Param (_, at), c) when at == e -> Some c | _ -> None) set) e in
          let no_none = List.filter_map (function
              | (`Param (p, at), c) when tuple c && or_none (List.find (fun (a : A.arg) -> a.name = p) (args f)) at -> Some (p, c)
              | _ -> None) set in
          let arg (a : A.arg) = match List.assoc_opt a.name no_none with
            | Some c -> { a with annotation = Some c }
            | None -> { a with annotation = Option.map ann a.annotation } in
          let without = List.filter (fun (b : A.arg) -> List.mem_assoc b.name no_none && default b <> None) in
          let defaults = List.filteri (fun i _ -> i >= List.length (without pos)) f.fargs.defaults in
          let kw_defaults = List.map2 (fun (b : A.arg) d -> if List.mem_assoc b.name no_none then None else d) f.fargs.kwonlyargs f.fargs.kw_defaults in
          let fargs = { f.fargs with defaults; kw_defaults; posonlyargs = List.map arg f.fargs.posonlyargs; args = List.map arg f.fargs.args;
                                     kwonlyargs = List.map arg f.fargs.kwonlyargs } in
          let rec local (st : A.stmt) = match st.s with
            | A.AnnAssign (t, a, v, simple) when bounds <> [] -> { st with s = A.AnnAssign (t, ann a, v, simple) }
            | _ -> st
          and block b = List.map (fun st -> W.map_blocks block (local st)) b in
          let body = if bounds = [] then body else block body in
          let body = if no_none = [] then body
            else
              let assigned = W.assigned_names body in
              Overloads.for_overload body ~heads:(fun p -> if List.mem_assoc p no_none && not (Hashtbl.mem assigned p) then Some [ "tuple" ] else None) in
          let head (c : A.expr) = match c.desc with A.Subscript ({ desc = A.Name n; _ }, _) -> n | _ -> "" in
          let body = List.fold_left (fun body (key, c) ->
              let ps = match key with `Param (p, _) -> [ p ] | `Bound n -> List.filter_map (fun ((q : A.type_param), _) -> if q.tname = n then Some (of_bound q) else None) bounds
                                                                           |> List.concat |> List.map (fun (a : A.arg) -> a.name) in
              if List.mem (head c) [ "tuple"; "Iterator" ] then List.fold_left (fun b p -> extended p ~iterator:(head c = "Iterator") b) body ps else body) body set in
          let fname = Overloads.variant k f.fname in
          if k > 0 then begin
            Hashtbl.replace Diag.shown_names fname f.fname;
            Ctxmgr.name_source fname sloc.line f.fname
          end;
          Hashtbl.replace of_def (md, sloc) { once; params = kind_of };
          { A.s = A.FunctionDef { f with fname; fargs; type_params; returns = Option.map ann f.returns;
                                         body = (if k = 0 then body else Decorate.copy_body (40 + k) body) }; sloc }) sets
    end
  | _ -> [ s ]

(* `T: Numeric` (snakehead.types), written as the list of types it is, `T: (int, $numeric)`: what tells a
   constrained type parameter from others reads that form *)
let numeric_mark = "$numeric"
let numeric (m : A.module_) : A.module_ =
  let imported = List.exists (fun (s : A.stmt) -> match s.s with
      | A.ImportFrom (Some "snakehead.types", als, 0) -> List.exists (fun (a : A.alias) -> a.aname = "Numeric" && a.asname = None) als
      | _ -> false) m.body in
  if not imported then m
  else
    let tparams = List.map (fun (p : A.type_param) -> match p.tbound with
        | Some ({ desc = A.Name "Numeric"; loc } as b) ->
          { p with tbound = Some { b with desc = A.Tuple [ A.mk (A.Name "int") loc; A.mk (A.Name numeric_mark) loc ] } }
        | _ -> p) in
    let rec stmt (s : A.stmt) = match s.s with
      | A.FunctionDef f -> { s with s = A.FunctionDef { f with type_params = tparams f.type_params } }
      | A.ClassDef c -> { s with s = A.ClassDef { c with ctype_params = tparams c.ctype_params; cbody = List.map stmt c.cbody } }
      | _ -> s in
    { A.body = List.map stmt m.body }

let module_ ~md (m : A.module_) : A.module_ =
  Hashtbl.filter_map_inplace (fun (md', _) d -> if md' = md then None else Some d) of_def;   (* (a program compiled before) *)
  let names = names_of m in
  if Hashtbl.length names = 0 then m
  else
    { A.body = List.concat_map (fun (s : A.stmt) -> match s.s with
          | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = List.concat_map (expand ~md names) c.cbody } } ]
          | _ -> expand ~md names s) m.body }
