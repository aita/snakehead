(* SPDX-License-Identifier: MIT *)
(* The standard modules dynamic code gets in another form (stdlib/_dyn_NAME.py). collections, heapq
   and the like are generic in typed code: `defaultdict[str, int]`, `heappush[T]`. Dynamic code has
   Anys to give them, from which no type argument is inferred, so there the same names are of a module
   that is dynamic code itself. A program's import of one is rewritten before anything reads it:

       from heapq import heappush     -->    from _dyn_heapq import heappush
       import collections             -->    import collections, _dyn_collections
       collections.Counter()          -->    _dyn_collections.Counter()

   A name the other form does not have is the typed module's, as before. *)

module A = Ast

let prefix = "_dyn_"

(* What each has (tests/vm_test.py compares this with the files) *)
let names = [
  ("collections", [ "deque"; "defaultdict"; "Counter"; "OrderedDict"; "ChainMap" ]);
  ("heapq", [ "heappush"; "heappop"; "heapify"; "heapreplace"; "heappushpop"; "nsmallest"; "nlargest"; "merge";
             "heappush_max"; "heappop_max"; "heapify_max"; "heapreplace_max"; "heappushpop_max" ]);
  ("bisect", [ "bisect"; "bisect_left"; "bisect_right"; "insort"; "insort_left"; "insort_right" ]);
  ("functools", [ "cache"; "lru_cache"; "partial"; "reduce"; "cmp_to_key"; "wraps"; "update_wrapper"; "singledispatch" ]);
  ("operator", [ "lt"; "le"; "eq"; "ne"; "ge"; "gt"; "add"; "sub"; "mul"; "truediv"; "floordiv"; "mod"; "neg"; "pos"; "abs"; "and_"; "or_"; "xor";
                 "invert"; "lshift"; "rshift"; "not_"; "truth"; "is_"; "is_not"; "concat"; "contains"; "countOf"; "indexOf"; "getitem"; "setitem";
                 "delitem"; "pow"; "inv"; "index"; "is_none"; "is_not_none"; "iadd"; "isub"; "imul"; "itruediv"; "ifloordiv"; "imod"; "ipow";
                 "ilshift"; "irshift"; "iand"; "ior"; "ixor"; "iconcat"; "itemgetter"; "attrgetter"; "methodcaller" ]);
  ("re", [ "Pattern"; "Match"; "compile"; "match"; "fullmatch"; "search"; "sub"; "subn"; "split"; "findall"; "finditer"; "escape" ]);
  ("contextlib", [ "redirect_stdout"; "redirect_stderr"; "RedirectStream"; "contextmanager"; "GeneratorContextManager" ]);
  ("math", [ "prod" ]);
  ("string", [ "Template" ]);
  ("random", [ "choice"; "choices"; "sample" ]);
  ("statistics", [ "mean"; "harmonic_mean"; "median"; "median_low"; "median_high"; "mode"; "multimode"; "quantiles"; "variance"; "pvariance";
                   "stdev"; "pstdev"; "fmean"; "geometric_mean"; "median_grouped" ]);
  ("dataclasses", [ "asdict"; "astuple"; "fields"; "replace"; "is_dataclass"; "Field" ]);
  ("csv", [ "writer"; "DictReader"; "DictWriter" ]);
  ("typing", [ "TypeVar" ]);
  ("itertools", [ "accumulate"; "chain"; "count"; "compress"; "takewhile"; "dropwhile"; "filterfalse"; "groupby"; "starmap"; "zip_longest" ]);
]

(* A module's name as the program sees it: <class 'collections.Counter'>, not '_dyn_collections.Counter' *)
let python_name m =
  let n = String.length prefix in
  if m = "_dyn_slice" then "builtins" else   (* (the built-in slice) *)
  if String.starts_with ~prefix m && List.mem_assoc (String.sub m n (String.length m - n)) names then String.sub m n (String.length m - n) else m

(* The other form of module [m] and the names that one has *)
let of_std m = Option.map (fun ns -> (prefix ^ m, List.map Module_stores.setter (Module_stores.of_module m) @ ns)) (List.assoc_opt m names)

(* In a module that is typed but for some names (Semantic.Anys) these are taken as typed code has them, and in the other
   form only where the program needs it: the first by the place that names a function, for they give nothing of their
   own; the second, whose objects go from place to place, everywhere at once. The rest are dynamic code's in all of it. *)
let by_place = [ "heapq"; "bisect"; "random"; "math" ]
let by_module = [ "collections"; "re" ]

(* whether its classes are generic in typed code *)
let generic m = m = "collections" || m = "re"

let rec dotted (e : A.expr) = match e.desc with
  | A.Name n -> Some n
  | A.Attribute (b, n) -> Option.map (fun b -> b ^ "." ^ n) (dotted b)
  | _ -> None

(* The names that a module binds in some block other than by an import: a function's parameters, a comprehension's *)
let own_names (m : A.module_) =
  let own = Hashtbl.create 64 in
  let add n = Hashtbl.replace own n () in
  let params (a : A.arguments) = List.iter (fun (x : A.arg) -> add x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
  let rec expr (e : A.expr) =
    (match e.desc with
     | A.Lambda (a, _) -> params a
     | A.NamedExpr (t, _) -> List.iter add (Ast_walk.target_names t)
     | A.ListComp (_, gs) | A.SetComp (_, gs) | A.GeneratorExp (_, gs) | A.DictComp (_, _, gs) ->
       List.iter (fun (g : A.comprehension) -> List.iter add (Ast_walk.target_names g.target)) gs
     | _ -> ());
    List.iter expr (Ast_walk.children e) in
  let rec block b =
    Hashtbl.iter (fun n () -> add n) (Ast_walk.assigned_names b);
    Hashtbl.iter (fun n () -> add n) (Ast_walk.handler_names b);
    List.iter stmt b
  and stmt (s : A.stmt) =
    List.iter expr (Ast_walk.own_exprs s);
    match s.s with
    | A.FunctionDef f -> params f.fargs; block f.body
    | A.ClassDef c -> add c.cname; block c.cbody
    | _ -> List.iter (List.iter stmt) (Ast_walk.blocks s) in
  block m.body; own

(* [twin]: [of_std], and of the program's modules those of which the loader makes another form
   (Semantic.Enum_twins); [absolute]: the module `from ... import` names, a relative one's in full; [chosen]: whether
   the name of a module of [by_place] at a place is the other form's (every one, by default); [note]: told each name of
   such a module that could be, and of a module of [by_module] that is typed code's, and where *)
let module_ ?(twin = of_std) ?(chosen = fun _ _ -> true) ?(note = fun _ _ -> ()) ?(absolute = fun ~level m -> if level = 0 then m else None) (m : A.module_) : A.module_ =
  (* the modules, by what the program's names for them are: `import m [as x]` and `from p import m`, in
     any block; not those the program binds again itself *)
  let bound = Hashtbl.create 4 in
  (* the names of the classes of collections and re, which take no type arguments here: in `c: Counter[str]` they say nothing *)
  let classes = Hashtbl.create 4 in
  (* the functions of [by_place] imported by name: the module and the name there *)
  let direct = Hashtbl.create 4 in
  let own = lazy (own_names m) in
  (* the names of the modules of [by_module] that are typed code's here, and of what is imported from them *)
  let typed = Hashtbl.create 4 in
  let stays m = List.mem m by_module && twin m = None in
  let rec stmt (s : A.stmt) : A.stmt list =
    match s.s with
    | A.ImportFrom (Some from, aliases, 0)
      when List.mem from by_place && twin from <> None
           && not (List.exists (fun (a : A.alias) -> Hashtbl.mem (Lazy.force own) (Option.value a.asname ~default:a.aname)) aliases) ->
      let to_, ns = Option.get (twin from) in
      let ours = List.filter (fun (a : A.alias) -> List.mem a.aname ns) aliases in
      List.iter (fun (a : A.alias) -> Hashtbl.replace direct (Option.value a.asname ~default:a.aname) (from, to_, a.aname)) ours;
      s :: List.filteri (fun i _ -> i = 0) (List.map (fun (a : A.alias) -> { s with s = A.Import [ { a with aname = to_; asname = None } ] }) ours)
    | A.ImportFrom (Some from, aliases, 0) when stays from ->
      List.iter (fun (a : A.alias) -> Hashtbl.replace typed (Option.value a.asname ~default:a.aname) from) aliases; [ s ]
    | A.ImportFrom (src, aliases, level) when absolute ~level src <> None ->
      let from = Option.get (absolute ~level src) in
      let to_, ns = Option.value (twin from) ~default:("", []) in
      let ours, rest = List.partition (fun (a : A.alias) -> List.mem a.aname ns) aliases in
      if generic from then List.iter (fun (a : A.alias) -> Hashtbl.replace classes (Option.value a.asname ~default:a.aname) ()) ours;
      let modules = List.filter_map (fun (a : A.alias) ->
          let sub = from ^ "." ^ a.aname in
          Option.map (fun (t, _) ->
              Hashtbl.replace bound (Option.value a.asname ~default:a.aname) sub;
              { a with aname = t; asname = None }) (twin sub)) rest in
      let import desc = function [] -> [] | als -> [ { s with s = desc als } ] in
      import (fun als -> A.ImportFrom (src, als, level)) rest @ import (fun als -> A.ImportFrom (Some to_, als, 0)) ours
      @ import (fun als -> A.Import als) modules
    | A.Import aliases ->
      List.iter (fun (a : A.alias) -> if stays a.aname then Hashtbl.replace typed (Option.value a.asname ~default:a.aname) a.aname) aliases;
      let ours = List.filter_map (fun (a : A.alias) -> Option.map (fun (t, _) -> (a, t)) (twin a.aname)) aliases in
      List.iter (fun ((a : A.alias), _) -> Hashtbl.replace bound (Option.value a.asname ~default:a.aname) a.aname) ours;
      if ours = [] then [ s ]
      else [ { s with s = A.Import (aliases @ List.map (fun ((a : A.alias), t) -> { a with aname = t; asname = None }) ours) } ]
    | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with body = block f.body } } ]
    | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = block c.cbody } } ]
    | A.If (c, a, b) -> [ { s with s = A.If (c, block a, block b) } ]
    | A.For (t, i, a, b) -> [ { s with s = A.For (t, i, block a, block b) } ]
    | A.While (c, a, b) -> [ { s with s = A.While (c, block a, block b) } ]
    | A.With (i, a) -> [ { s with s = A.With (i, block a) } ]
    | A.Try (a, hs, b, c) ->
      [ { s with s = A.Try (block a, List.map (fun (h : A.handler) -> { h with hbody = block h.hbody }) hs, block b, block c) } ]
    | _ -> [ s ]
  and block b = List.concat_map stmt b in
  let body = block m.body in
  if Hashtbl.length bound = 0 && Hashtbl.length classes = 0 && Hashtbl.length direct = 0 && Hashtbl.length typed = 0 then { A.body }
  else
    let read = Hashtbl.create 4 in
    let expr (e : A.expr) = match e.desc with
      | A.Attribute (b, n) -> (
        let from = Option.bind (dotted b) (Hashtbl.find_opt bound) in
        let here = match from with Some m when List.mem m by_place && (match twin m with Some (_, ns) -> List.mem n ns | None -> false) -> note m e.loc; chosen m e.loc | _ -> true in
        match Option.bind from twin with
        | Some (to_, ns) when here && List.mem n ns ->
          Hashtbl.replace read to_ ();
          let chain = match String.split_on_char '.' to_ with
            | first :: rest -> List.fold_left (fun e x -> A.mk (A.Attribute (e, x)) b.loc) (A.mk (A.Name first) b.loc) rest
            | [] -> b in
          { e with desc = A.Attribute (chain, n) }
        | _ -> e)
      | A.Name n when Hashtbl.mem typed n -> note (Hashtbl.find typed n) e.loc; e
      | A.Name n when Hashtbl.mem direct n ->
        let from, to_, x = Hashtbl.find direct n in
        note from e.loc;
        if chosen from e.loc then (Hashtbl.replace read to_ (); { e with desc = A.Attribute (A.mk (A.Name to_) e.loc, x) }) else e
      | A.Subscript ({ desc = A.Name n; _ } as b, _) when Hashtbl.mem classes n -> b
      | A.Subscript ({ desc = A.Attribute ({ desc = A.Name m; _ }, n); _ } as b, _) when String.starts_with ~prefix m && generic (python_name m) && List.mem n (List.assoc (python_name m) names) -> b
      | _ -> e in
    (* (map_stmt leaves the hints) *)
    let hint = Option.map (Ctxmgr.map_expr expr) in
    let arg (a : A.arg) = { a with annotation = hint a.annotation } in
    let rec hints (s : A.stmt) = match s.s with
      | A.FunctionDef f ->
        let a = f.fargs in
        let fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                             kwonlyargs = List.map arg a.kwonlyargs; kwarg = Option.map arg a.kwarg } in
        { s with s = A.FunctionDef { f with fargs; returns = hint f.returns; body = List.map hints f.body } }
      | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map hints c.cbody } }
      | A.AnnAssign (t, h, v, simple) -> { s with s = A.AnnAssign (t, Ctxmgr.map_expr expr h, v, simple) }
      | _ -> Ast_walk.map_blocks (List.map hints) s in
    let body = List.map (fun s -> hints (Ctxmgr.map_stmt expr s)) body in
    (* a standard module's other form of which the module reads no name is not imported *)
    let kept (a : A.alias) = not (String.starts_with ~prefix a.aname) || Hashtbl.mem read a.aname in
    let rec imports (s : A.stmt) = match s.s with
      | A.Import als -> { s with s = A.Import (List.filter kept als) }
      | _ -> Ast_walk.map_blocks (List.map imports) s in
    { A.body = List.map imports body }
