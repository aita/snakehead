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
  ("collections", [ "defaultdict"; "Counter"; "OrderedDict"; "ChainMap" ]);
  ("heapq", [ "heappush"; "heappop"; "heapify"; "heapreplace"; "heappushpop"; "nsmallest"; "nlargest"; "merge";
             "heappush_max"; "heappop_max"; "heapify_max"; "heapreplace_max"; "heappushpop_max" ]);
  ("bisect", [ "bisect"; "bisect_left"; "bisect_right"; "insort"; "insort_left"; "insort_right" ]);
  ("functools", [ "cache"; "lru_cache"; "partial"; "reduce"; "cmp_to_key" ]);
  ("operator", [ "lt"; "le"; "eq"; "ne"; "ge"; "gt"; "add"; "sub"; "mul"; "truediv"; "floordiv"; "mod"; "neg"; "pos"; "abs"; "and_"; "or_"; "xor";
                 "invert"; "lshift"; "rshift"; "not_"; "truth"; "is_"; "is_not"; "concat"; "contains"; "countOf"; "indexOf"; "getitem"; "setitem";
                 "delitem"; "itemgetter"; "attrgetter"; "methodcaller" ]);
  ("typing", [ "TypeVar" ]);
  ("itertools", [ "accumulate"; "chain"; "groupby"; "starmap"; "zip_longest" ]);
]

(* A module's name as the program sees it: <class 'collections.Counter'>, not '_dyn_collections.Counter' *)
let python_name m =
  let n = String.length prefix in
  if String.starts_with ~prefix m && List.mem_assoc (String.sub m n (String.length m - n)) names then String.sub m n (String.length m - n) else m

let has m n = match List.assoc_opt m names with Some ns -> List.mem n ns | None -> false

let module_ (m : A.module_) : A.module_ =
  (* the names the modules are bound to, by `import m [as x]` in any block; not those the program binds
     again itself *)
  let bound = Hashtbl.create 4 in
  (* the names of collections' classes, which take no type arguments here: in `c: Counter[str]` they say nothing *)
  let classes = Hashtbl.create 4 in
  let rec stmt (s : A.stmt) : A.stmt list =
    match s.s with
    | A.ImportFrom (Some src, aliases, 0) when List.mem_assoc src names ->
      let ours, rest = List.partition (fun (a : A.alias) -> has src a.aname) aliases in
      let from src als = if als = [] then [] else [ { s with s = A.ImportFrom (Some src, als, 0) } ] in
      if src = "collections" then List.iter (fun (a : A.alias) -> Hashtbl.replace classes (Option.value a.asname ~default:a.aname) ()) ours;
      from src rest @ from (prefix ^ src) ours
    | A.Import aliases ->
      let ours = List.filter (fun (a : A.alias) -> List.mem_assoc a.aname names) aliases in
      List.iter (fun (a : A.alias) -> Hashtbl.replace bound (Option.value a.asname ~default:a.aname) a.aname) ours;
      if ours = [] then [ s ]
      else [ { s with s = A.Import (aliases @ List.map (fun (a : A.alias) -> { a with aname = prefix ^ a.aname; asname = None }) ours) } ]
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
  if Hashtbl.length bound = 0 && Hashtbl.length classes = 0 then { A.body }
  else
    let expr (e : A.expr) = match e.desc with
      | A.Attribute (({ desc = A.Name x; _ } as b), n) when (match Hashtbl.find_opt bound x with Some src -> has src n | None -> false) ->
        { e with desc = A.Attribute ({ b with desc = A.Name (prefix ^ Hashtbl.find bound x) }, n) }
      | A.Subscript ({ desc = A.Name n; _ } as b, _) when Hashtbl.mem classes n -> b
      | A.Subscript ({ desc = A.Attribute ({ desc = A.Name m; _ }, n); _ } as b, _) when m = prefix ^ "collections" && has "collections" n -> b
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
    { A.body = List.map (fun s -> hints (Ctxmgr.map_stmt expr s)) body }
