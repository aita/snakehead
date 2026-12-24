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

(* The other form of module [m] and the names that one has *)
let of_std m = Option.map (fun ns -> (prefix ^ m, ns)) (List.assoc_opt m names)

let rec dotted (e : A.expr) = match e.desc with
  | A.Name n -> Some n
  | A.Attribute (b, n) -> Option.map (fun b -> b ^ "." ^ n) (dotted b)
  | _ -> None

(* [twin]: [of_std], and of the program's modules those of which the loader makes another form
   (Semantic.Enum_twins); [absolute]: the module `from ... import` names, a relative one's in full *)
let module_ ?(twin = of_std) ?(absolute = fun ~level m -> if level = 0 then m else None) (m : A.module_) : A.module_ =
  (* the modules, by what the program's names for them are: `import m [as x]` and `from p import m`, in
     any block; not those the program binds again itself *)
  let bound = Hashtbl.create 4 in
  let rec stmt (s : A.stmt) : A.stmt list =
    match s.s with
    | A.ImportFrom (src, aliases, level) when absolute ~level src <> None ->
      let from = Option.get (absolute ~level src) in
      let to_, ns = Option.value (twin from) ~default:("", []) in
      let ours, rest = List.partition (fun (a : A.alias) -> List.mem a.aname ns) aliases in
      let modules = List.filter_map (fun (a : A.alias) ->
          let sub = from ^ "." ^ a.aname in
          Option.map (fun (t, _) ->
              Hashtbl.replace bound (Option.value a.asname ~default:a.aname) sub;
              { a with aname = t; asname = None }) (twin sub)) rest in
      let import desc = function [] -> [] | als -> [ { s with s = desc als } ] in
      import (fun als -> A.ImportFrom (src, als, level)) rest @ import (fun als -> A.ImportFrom (Some to_, als, 0)) ours
      @ import (fun als -> A.Import als) modules
    | A.Import aliases ->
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
  if Hashtbl.length bound = 0 then { A.body }
  else
    let expr (e : A.expr) = match e.desc with
      | A.Attribute (b, n) -> (
        match Option.bind (Option.bind (dotted b) (Hashtbl.find_opt bound)) twin with
        | Some (to_, ns) when List.mem n ns ->
          let chain = match String.split_on_char '.' to_ with
            | first :: rest -> List.fold_left (fun e x -> A.mk (A.Attribute (e, x)) b.loc) (A.mk (A.Name first) b.loc) rest
            | [] -> b in
          { e with desc = A.Attribute (chain, n) }
        | _ -> e)
      | _ -> e in
    { A.body = List.map (Ctxmgr.map_stmt expr) body }
