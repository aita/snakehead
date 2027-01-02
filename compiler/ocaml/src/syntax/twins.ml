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
(* The module of the other form of [m]: urllib.parse's is _dyn_urllib_parse *)
let module_of m = prefix ^ String.map (fun c -> if c = '.' then '_' else c) m

(* What each has (tests/vm_test.py compares this with the files) *)
let names = [
  ("collections", [ "deque"; "defaultdict"; "Counter"; "OrderedDict"; "ChainMap" ]);
  ("heapq", [ "heappush"; "heappop"; "heapify"; "heapreplace"; "heappushpop"; "nsmallest"; "nlargest"; "merge";
             "heappush_max"; "heappop_max"; "heapify_max"; "heapreplace_max"; "heappushpop_max" ]);
  ("bisect", [ "bisect"; "bisect_left"; "bisect_right"; "insort"; "insort_left"; "insort_right" ]);
  ("functools", [ "cache"; "lru_cache"; "partial"; "reduce"; "cmp_to_key"; "wraps"; "update_wrapper"; "singledispatch"; "WRAPPER_ASSIGNMENTS"; "WRAPPER_UPDATES" ]);
  ("operator", [ "lt"; "le"; "eq"; "ne"; "ge"; "gt"; "add"; "sub"; "mul"; "truediv"; "floordiv"; "mod"; "neg"; "pos"; "abs"; "and_"; "or_"; "xor";
                 "invert"; "lshift"; "rshift"; "not_"; "truth"; "is_"; "is_not"; "concat"; "contains"; "countOf"; "indexOf"; "getitem"; "setitem";
                 "delitem"; "pow"; "inv"; "index"; "is_none"; "is_not_none"; "iadd"; "isub"; "imul"; "itruediv"; "ifloordiv"; "imod"; "ipow";
                 "ilshift"; "irshift"; "iand"; "ior"; "ixor"; "iconcat"; "itemgetter"; "attrgetter"; "methodcaller" ]);
  ("re", [ "Pattern"; "Match"; "compile"; "match"; "fullmatch"; "search"; "sub"; "subn"; "split"; "findall"; "finditer"; "purge"; "escape" ]);
  ("contextlib", [ "redirect_stdout"; "redirect_stderr"; "RedirectStream"; "contextmanager"; "GeneratorContextManager"; "asynccontextmanager"; "AsyncGeneratorContextManager"; "aclosing"; "ExitStack" ]);
  ("math", [ "prod"; "sumprod" ]);
  ("queue", [ "Queue"; "LifoQueue"; "PriorityQueue"; "SimpleQueue" ]);
  ("string", [ "Template"; "Formatter" ]);
  ("random", [ "choice"; "choices"; "sample"; "triangular" ]);
  ("colorsys", [ "rgb_to_yiq"; "yiq_to_rgb"; "rgb_to_hls"; "hls_to_rgb"; "rgb_to_hsv"; "hsv_to_rgb" ]);
  ("statistics", [ "mean"; "harmonic_mean"; "median"; "median_low"; "median_high"; "mode"; "multimode"; "quantiles"; "variance"; "pvariance";
                   "stdev"; "pstdev"; "fmean"; "geometric_mean"; "median_grouped"; "covariance"; "correlation"; "linear_regression" ]);
  ("configparser", [ "RawConfigParser"; "ConfigParser" ]);
  ("getopt", [ "getopt"; "gnu_getopt" ]);
  ("subprocess", [ "Popen"; "CompletedProcess"; "run"; "call"; "check_call"; "check_output" ]);
  ("urllib.parse", [ "urlencode"; "urlunparse"; "urlunsplit" ]);
  ("dataclasses", [ "asdict"; "astuple"; "fields"; "replace"; "is_dataclass"; "Field" ]);
  ("csv", [ "writer"; "DictReader"; "DictWriter" ]);
  ("snakehead_complex", [ "make"; "pair"; "imaginary" ]);
  ("cmath", [ "acos"; "acosh"; "asin"; "asinh"; "atan"; "atanh"; "cos"; "cosh"; "exp"; "log10"; "sin"; "sinh"; "sqrt"; "tan"; "tanh"; "phase"; "polar"; "isfinite"; "isnan"; "isinf"; "log"; "rect"; "isclose" ]);
  ("typing", [ "TypeVar" ]);
  ("types", [ "FunctionType"; "LambdaType"; "GeneratorType"; "BuiltinFunctionType"; "BuiltinMethodType"; "SimpleNamespace"; "MappingProxyType";
             "MethodType"; "NoneType"; "EllipsisType"; "NotImplementedType"; "CoroutineType"; "AsyncGeneratorType"; "ModuleType"; "UnionType"; "coroutine" ]);
  ("itertools", [ "accumulate"; "chain"; "count"; "compress"; "cycle"; "takewhile"; "dropwhile"; "filterfalse"; "groupby"; "islice"; "pairwise"; "product"; "repeat"; "starmap"; "tee"; "zip_longest" ]);
]

(* Those that `from m import *` does not give *)
let hidden = [ ("contextlib", "RedirectStream"); ("contextlib", "GeneratorContextManager"); ("contextlib", "AsyncGeneratorContextManager") ]

(* The modules in two parts, so that a program that reads names of the first alone does not get what the second imports *)
let second_part = [ ("_dyn_contextlib", ("_dyn_contextlib_async", [ "asynccontextmanager"; "AsyncGeneratorContextManager"; "aclosing" ])) ]
let home twin n = match List.assoc_opt twin second_part with Some (second, ns) when List.mem n ns -> second | _ -> twin

(* A module's name as the program sees it: <class 'collections.Counter'>, not '_dyn_collections.Counter' *)
let python_name m =
  let m = match List.find_opt (fun (_, (second, _)) -> second = m) second_part with Some (first, _) -> first | None -> m in
  if m = "_importlib_metadata" then "importlib.metadata" else
  if m = "_dyn_slice" || m = "_dyn_ellipsis" || m = "_dyn_coroutines" || m = "_dyn_modules" || m = "snakehead_complex" || m = "snakehead_groups" then "builtins" else   (* (the built-in slice, Ellipsis, complex and exception groups) *)
  match List.find_opt (fun (x, _) -> module_of x = m) names with Some (x, _) -> x | None -> m

(* The other form of module [m] and the names that one has *)
let of_std m = Option.map (fun ns -> (module_of m, List.map Module_stores.setter (Module_stores.of_module m) @ ns)) (List.assoc_opt m names)

(* In a module that is typed but for some names (Semantic.Anys) these are taken as typed code has them until something
   in the program needs the other form, and then everywhere at once: their objects go from place to place. A function of
   another module is asked for call by call ([typed_of]). *)
let by_module = [ "collections"; "re" ]

(* Those whose other form has classes below the typed ones *)
let below_typed = [ "configparser"; "subprocess" ]
(* whether its classes are generic in typed code *)
let generic m = m = "collections" || m = "re" || m = "queue"

(* The typed function that the call of the other form's is where the types of all it is given are known (Check.typed_first): the
   module and its name. Of functions alone: an object of a class has one form in the whole program. (The decorators and
   objects of functools have rules of their own.) *)
let typed_of m n =
  let k = String.length prefix in
  if not (String.starts_with ~prefix m) then None
  else match String.sub m k (String.length m - k) with
    | "itertools" when n = "tee" -> None   (* (its iterators have a __copy__, which typed code's have not) *)
    | "heapq" | "bisect" | "random" | "itertools" | "statistics" | "math" | "operator" as t -> Some t
    | "functools" when n = "reduce" -> Some "functools"
    | _ -> None

(* The typed functions that such calls ask for, by module: a module that imports the other form imports theirs too, in the next
   load, where they are reached (Front.reach). Lifetime: a program *)
let wanted : (string * string, unit) Hashtbl.t = Hashtbl.create 4
(* All functions with a typed form that the program's modules name: asked for together, as a question is a load of the program *)
let named : (string * string, unit) Hashtbl.t = Hashtbl.create 8
let note_named m n = Option.iter (fun t -> Hashtbl.replace named (t, n) ()) (typed_of m n)
let ask m n = Hashtbl.replace wanted (m, n) (); Hashtbl.iter (Hashtbl.replace wanted) named
let reset () = Hashtbl.reset wanted; Hashtbl.reset named
let typed_name m = prefix ^ "typed_" ^ m

let rec dotted (e : A.expr) = match e.desc with
  | A.Name n -> Some n
  | A.Attribute (b, n) -> Option.map (fun b -> b ^ "." ^ n) (dotted b)
  | _ -> None

(* operator.__lt__ is operator.lt: the name between underscores as the plain one *)
let plain_operator n =
  let k = String.length n in
  if k > 4 && String.starts_with ~prefix:"__" n && String.ends_with ~suffix:"__" n then
    match String.sub n 2 (k - 4) with "and" | "or" | "not" as x -> x ^ "_" | x -> x
  else n

(* [twin]: [of_std], and of the program's modules those of which the loader makes another form
   (Semantic.Enum_twins); [absolute]: the module `from ... import` names, a relative one's in full; [note]: told each name of
   a module of [by_module] that is typed code's here, and where *)
let module_ ?(twin = of_std) ?(note = fun _ _ -> ()) ?(absolute = fun ~level m -> if level = 0 then m else None) (m : A.module_) : A.module_ =
  (* the modules, by what the program's names for them are: `import m [as x]` and `from p import m`, in
     any block; not those the program binds again itself *)
  let bound = Hashtbl.create 4 in
  (* the names of the classes of collections and re, which take no type arguments here: in `c: Counter[str]` they say nothing *)
  let classes = Hashtbl.create 4 in
  (* the names of the modules of [by_module] that are typed code's here, and of what is imported from them *)
  let typed_names = Hashtbl.create 4 in
  let stays m = List.mem m by_module && twin m = None in
  let rec stmt (s : A.stmt) : A.stmt list =
    match s.s with
    | A.ImportFrom (Some from, aliases, 0) when stays from ->
      let star = match aliases with [ { aname = "*"; _ } ] -> true | _ -> false in
      if star then (match of_std from with
          | Some (_, ns) -> List.iter (fun n -> if not (Implicit_import.binds n m.body) then Hashtbl.replace typed_names n from) ns
          | None -> ())
      else List.iter (fun (a : A.alias) -> Hashtbl.replace typed_names (Option.value a.asname ~default:a.aname) from) aliases;
      [ s ]
    | A.ImportFrom (src, aliases, level) when absolute ~level src <> None ->
      let from = Option.get (absolute ~level src) in
      let aliases = if from <> "operator" then aliases else List.map (fun (a : A.alias) ->
          let n = plain_operator a.aname in if n = a.aname then a else { a with aname = n; asname = Some (Option.value a.asname ~default:a.aname) }) aliases in
      let to_, ns = Option.value (twin from) ~default:("", []) in
      let ours, rest = List.partition (fun (a : A.alias) -> List.mem a.aname ns) aliases in
      (* (`import *`: those that the module reads, but what it binds itself, which it may do further down) *)
      let ours = match aliases with
        | [ ({ aname = "*"; _ } as star) ] ->
          List.filter_map (fun n ->
              if not (List.mem (from, n) hidden) && (Implicit_import.reads n m.body || Implicit_import.annotates n m.body) && not (Implicit_import.binds n m.body) then Some { star with A.aname = n } else None) ns
        | _ -> ours in
      List.iter (fun (a : A.alias) -> note_named to_ a.aname) ours;
      if generic from then List.iter (fun (a : A.alias) -> Hashtbl.replace classes (Option.value a.asname ~default:a.aname) ()) ours;
      let modules = List.filter_map (fun (a : A.alias) ->
          let sub = from ^ "." ^ a.aname in
          Option.map (fun (t, _) ->
              Hashtbl.replace bound (Option.value a.asname ~default:a.aname) sub;
              { a with aname = t; asname = None }) (twin sub)) rest in
      let import desc = function [] -> [] | als -> [ { s with s = desc als } ] in
      import (fun als -> A.ImportFrom (src, als, level)) rest 
      @ (let firsts, seconds = List.partition (fun (a : A.alias) -> home to_ a.aname = to_) ours in
         import (fun als -> A.ImportFrom (Some to_, als, 0)) firsts
         @ match seconds with [] -> [] | (a : A.alias) :: _ -> import (fun als -> A.ImportFrom (Some (home to_ a.aname), als, 0)) seconds)
      @ import (fun als -> A.Import als) modules
    | A.Import aliases ->
      List.iter (fun (a : A.alias) -> if stays a.aname then Hashtbl.replace typed_names (Option.value a.asname ~default:a.aname) a.aname) aliases;
      let ours = List.filter_map (fun (a : A.alias) -> Option.map (fun (t, _) -> (a, t)) (twin a.aname)) aliases in
      List.iter (fun ((a : A.alias), _) -> Hashtbl.replace bound (Option.value a.asname ~default:a.aname) a.aname) ours;
      if ours = [] then [ s ]
      else [ { s with s = A.Import (aliases @ List.concat_map (fun ((a : A.alias), t) ->
          let whole t = { a with aname = t; asname = None } in
          whole t :: (match List.assoc_opt t second_part with Some (second, _) -> [ whole second ] | None -> [])) ours) } ]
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
  let imported = Hashtbl.create 4 in
  let rec imports_of (s : A.stmt) =
    (match s.s with
     | A.ImportFrom (Some t, _, 0) -> Hashtbl.replace imported t ()
     | A.Import als -> List.iter (fun (a : A.alias) -> Hashtbl.replace imported a.aname ()) als
     | _ -> ());
    List.iter (List.iter imports_of) (Ast_walk.blocks s) in
  if Hashtbl.length wanted > 0 then List.iter imports_of body;
  let typed = List.sort_uniq compare (Hashtbl.fold (fun (m, _) () acc -> if Hashtbl.mem imported (module_of m) then m :: acc else acc) wanted []) in
  let body = match typed, body with
    | [], _ -> body
    | _ ->
      let loc = { (match body with s :: _ -> s.sloc | [] -> A.no_loc) with line = 0; end_line = 0 } in
      let import = { A.s = A.Import (List.map (fun m -> { A.aname = m; asname = Some (typed_name m); alias_loc = loc }) typed); sloc = loc } in
      (match body with
       | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as doc) :: rest -> doc :: import :: rest
       | body -> import :: body) in
  if Hashtbl.length bound = 0 && Hashtbl.length classes = 0 && Hashtbl.length typed_names = 0 then { A.body }
  else
    let read = Hashtbl.create 4 in
    let expr (e : A.expr) = match e.desc with
      | A.Attribute (b, n) -> (
        let n = if Option.bind (dotted b) (Hashtbl.find_opt bound) = Some "operator" then plain_operator n else n in
        match Option.bind (Option.bind (dotted b) (Hashtbl.find_opt bound)) twin with
        | Some (to_, ns) when List.mem n ns ->
          let to_ = home to_ n in
          Hashtbl.replace read to_ ();
          note_named to_ n;
          let chain = match String.split_on_char '.' to_ with
            | first :: rest -> List.fold_left (fun e x -> A.mk (A.Attribute (e, x)) b.loc) (A.mk (A.Name first) b.loc) rest
            | [] -> b in
          { e with desc = A.Attribute (chain, n) }
        | _ -> e)
      | A.Name n when Hashtbl.mem typed_names n -> note (Hashtbl.find typed_names n) e.loc; e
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
