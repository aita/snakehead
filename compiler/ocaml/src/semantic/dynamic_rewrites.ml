(* SPDX-License-Identifier: MIT *)
(* Dynamic code (Dynamic): hints erased, built-in functions and classes as values, and what is displayed of a type. *)

open Syntax
module A = Ast
open Dynamic_locals
open Dynamic_enums
open Dynamic_classes

(* A parameter's default that is no constant (def f(x=[]), def f(x=n * 2)) is one value, made when the
   def runs, which every call without that argument gets:

       def f(x=n * 2): ...    -->    _dyndef_f$_x = n * 2
                                     def f(x=$omitted):
                                         if x is $omitted: x = _dyndef_f$_x

   the variable beside the function, a method's (_dyndef_C$_m$_x) beside its class. Not in a loop, where each function
   made has a value of its own, nor where the parameter has a hint: those stay errors. *)
let default_var path f x = Syntax.Made.name Syntax.Made.dyn_default (List.rev_append path [ f; x ])

let constant_default (d : A.expr) = Def_defaults.literal d || (match d.desc with A.Name n -> n = Local_classes.omitted || Def_defaults.is_hidden n | _ -> false)

(* Whether [defaults] has written a dataclasses.field(), which the module may not import *)
let needs_field = ref false

(* What says that a dataclass's computed default value is of a class without a hash, as dataclasses does (stdlib/_dyn_cell.py) *)
let field_value = "_snk_field_value"

let is_dataclass_mark (d : A.expr) = match d.desc with
  | A.Name "dataclass" | A.Attribute (_, "dataclass") | A.Call ({ desc = A.Name "dataclass" | A.Attribute (_, "dataclass"); _ }, _, _) -> true
  | _ -> false

let is_dataclass (c : A.classdef) = List.exists is_dataclass_mark c.cdecorators

(* [path]: the functions and the class around, the innermost first, whose names the variables' have *)
let rec defaults ?(path = []) ~loop (body : A.stmt list) : A.stmt list =
  let block ?(loop = loop) b = defaults ~path ~loop b in
  (* f with the variables its defaults are held in, [class_names]: those a method's class body binds,
     which a default would read there *)
  let func ?(path = path) ?(class_names = []) (f : A.funcdef) =
    let made = ref [] in
    let one (x : A.arg) (d : A.expr) =
      let reads (e : A.expr) = match e.desc with A.Name n -> List.mem n class_names | _ -> false in
      if x.annotation <> None || constant_default d || loop || Ast_walk.exists_expr reads d then d
      else begin
        made := (x, default_var path f.fname x.name, d) :: !made;
        A.mk (A.Name Local_classes.omitted) d.loc
      end in
    let a = f.fargs in
    let positional = a.posonlyargs @ a.args in
    let skip = List.length positional - List.length a.defaults in
    let ds = List.mapi (fun i d -> one (List.nth positional (skip + i)) d) a.defaults in
    let kds = List.map2 (fun x d -> Option.map (one x) d) a.kwonlyargs a.kw_defaults in
    let made = List.rev !made in
    let assign n v (l : A.loc) = { A.s = A.Assign ([ A.mk (A.Name n) l ], v); sloc = l } in
    let fill ((x : A.arg), n, (d : A.expr)) =
      let name n = A.mk (A.Name n) d.loc in
      { A.s = A.If (A.mk (A.Compare (name x.name, [ A.Is ], [ name Local_classes.omitted ])) d.loc, [ assign x.name (name n) d.loc ], []); sloc = d.loc } in
    (* (the docstring stays first) *)
    let doc, rest = match f.body with
      | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as d) :: rest -> ([ d ], rest)
      | b -> ([], b) in
    (List.map (fun (_, n, (d : A.expr)) -> assign n d d.loc) made,
     { f with fargs = { a with defaults = ds; kw_defaults = kds }; body = doc @ List.map fill made @ defaults ~path:(f.fname :: path) ~loop:false rest }) in
  List.concat_map (fun (s : A.stmt) ->
      match s.s with
      | A.FunctionDef f -> let before, f = func f in before @ [ { s with s = A.FunctionDef f } ]
      | A.ClassDef c ->
        let class_names = List.concat_map (fun (b : A.stmt) -> match b.s with
            | A.Assign (ts, _) -> List.concat_map target_names ts
            | A.AnnAssign (t, _, _, _) -> target_names t
            | A.FunctionDef f -> [ f.fname ]
            | _ -> []) c.cbody in
        let before = ref [] and checks = ref [] in
        let cbody = List.map (fun (b : A.stmt) -> match b.s with
            | A.FunctionDef f ->
              let made, f = func ~path:(c.cname :: path) ~class_names f in
              before := !before @ made;
              { b with s = A.FunctionDef f }
            (* a dataclass's field with such a default, one value for every object: a factory gives it
               (a list, dict or set there is CPython's ValueError, the checker's) *)
            | A.AnnAssign (({ desc = A.Name x; _ } as t), ann, Some d, simple)
              when is_dataclass c && not loop && not (constant_default d)
                   && (match d.desc with A.List _ | A.Dict _ | A.Set _ | A.Call ({ desc = A.Name "field" | A.Attribute (_, "field"); _ }, _, _) -> false | _ -> true)
                   && (match ann.desc with A.Subscript ({ desc = A.Name "ClassVar"; _ }, _) -> false | _ -> true) ->
              needs_field := true;
              let var = default_var path c.cname x in
              let name n = A.mk (A.Name n) d.loc in
              (* (of the field's type, so that every object gets one value, made once) *)
              before := !before @ [ { A.s = (if c.ctype_params = [] then A.AnnAssign (name var, ann, Some d, true) else A.Assign ([ name var ], d)); sloc = d.loc } ];
              (* (dataclasses looks at it when the decorator runs) *)
              let at = (List.find is_dataclass_mark c.cdecorators).loc in
              checks := !checks @ [ { A.s = A.Expr (A.mk (A.Call (A.mk (A.Name field_value) at, [ A.mk (A.Constant (A.Str x)) at; A.mk (A.Name var) at ], [])) at); sloc = at } ];
              let factory = A.mk (A.Lambda ({ A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] }, name var)) d.loc in
              { b with s = A.AnnAssign (t, ann, Some (A.mk (A.Call (name "field", [], [ { A.arg = Some "default_factory"; value = factory; kloc = d.loc } ])) d.loc), simple) }
            | _ -> b) c.cbody in
        !before @ !checks @ [ { s with s = A.ClassDef { c with cbody } } ]
      | A.If (c, a, b) -> [ { s with s = A.If (c, block a, block b) } ]
      | A.For (t, i, a, b) -> [ { s with s = A.For (t, i, block ~loop:true a, block b) } ]
      | A.While (c, a, b) -> [ { s with s = A.While (c, block ~loop:true a, block b) } ]
      | A.With (i, a) -> [ { s with s = A.With (i, block a) } ]
      | A.Try (a, hs, b, c) ->
        [ { s with s = A.Try (block a, List.map (fun (h : A.handler) -> { h with hbody = block h.hbody }) hs, block b, block c) } ]
      | _ -> [ s ]) body

(* -- hints at the prompt ----------------------------------------------------------------

   A hint of dynamic code's is checked, and what is given is converted to its type: for a list that
   is a copy, so that `def add(xs: list[int]): xs.append(1)` would change another list than its
   caller's. In a module that is said and may be meant; at the prompt, where CPython only keeps a hint,
   those of containers and functions are dropped, and with them the type parameters, which nothing
   there would give a type: `class Box[T]` is Box, its T anything, and Box[int] is Box. A number's, a
   str's, a class's hint is checked as ever. *)

(* What the session's class statements and TypeVar()s have made of a name *)
let generics : (string, unit) Hashtbl.t = Hashtbl.create 8
let type_vars : (string, unit) Hashtbl.t = Hashtbl.create 8

(* typing's names a hint alone uses, which the checker does not know *)
let hint_names = [ "List"; "Dict"; "Set"; "FrozenSet"; "Tuple"; "Type"; "Iterable"; "Sequence"; "Mapping"; "MutableMapping"; "MutableSequence";
                   "MutableSet"; "AbstractSet"; "Collection"; "Container"; "Hashable"; "Sized"; "Reversible"; "Generic"; "NoReturn"; "Never"; "LiteralString";
                   "Awaitable"; "AsyncIterator"; "AsyncIterable"; "AsyncGenerator"; "DefaultDict"; "Deque"; "Text"; "AnyStr"; "TypeGuard"; "TypeIs"; "Unpack";
                   "ParamSpec"; "Concatenate"; "SupportsInt"; "SupportsFloat"; "SupportsIndex"; "SupportsAbs"; "SupportsRound"; "KeysView"; "ValuesView";
                   "ItemsView"; "Pattern"; "Match"; "IO"; "TextIO"; "BinaryIO"; "Buffer" ]

let bare_containers = [ "list"; "dict"; "set"; "frozenset"; "tuple"; "type"; "Callable"; "Iterator"; "Generator"; "Coroutine"; "Optional"; "Union"; "Any" ]

(* [a] as the prompt keeps it, or None; [vars]: whether a name is a variable of the session's *)
let rec kept_hint ~vars tvars (a : A.expr) : A.expr option =
  let kept = kept_hint ~vars tvars in
  match a.desc with
  | A.Constant A.None_ -> Some a
  | A.Constant (A.Str s) ->
    if s <> "" && String.for_all (function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false) s then kept { a with desc = A.Name s } else None
  | A.Name n ->
    if List.mem n tvars || Hashtbl.mem type_vars n || List.mem n bare_containers || List.mem n hint_names || vars n then None else Some a
  | A.Attribute ({ desc = A.Name ("typing" | "collections"); _ }, _) -> None
  | A.Attribute ({ desc = A.Name _; _ }, _) -> Some a
  | A.BinOp (x, A.BitOr, y) -> (match (kept x, kept y) with Some x, Some y -> Some { a with desc = A.BinOp (x, A.BitOr, y) } | _ -> None)
  | A.Subscript ({ desc = A.Name n; _ } as c, _) when Hashtbl.mem generics n -> Some c
  | A.Subscript ({ desc = A.Name ("Literal" | "Final"); _ }, _) -> Some a
  | _ -> None

let erase_hints ~vars (stmts : A.stmt list) : A.stmt list =
  let is_generic (b : A.expr) = match b.desc with
    | A.Name "Generic" | A.Subscript ({ desc = A.Name "Generic"; _ }, _) | A.Attribute (_, "Generic") | A.Subscript ({ desc = A.Attribute (_, "Generic"); _ }, _) -> true
    | _ -> false in
  let expr (e : A.expr) = match e.desc with
    | A.Subscript (({ desc = A.Name n; _ } as c), _) when Hashtbl.mem generics n -> { c with loc = e.loc }
    | _ -> e in
  (* (a hint that a None is written for says nothing, as in a program: Wider_hints. Here it is left out at once, since what earlier lines
     defined keeps its code) *)
  let none (v : A.expr option) = match v with Some { desc = A.Constant A.None_; _ } -> true | _ -> false in
  let given v (h : A.expr option) = match h with Some h when none v && not (Wider_hints.says_none h) -> None | h -> h in
  let rec returns_none (s : A.stmt) = match s.s with
    | A.Return (None | Some { desc = A.Constant A.None_; _ }) -> true
    | A.FunctionDef _ | A.ClassDef _ -> false
    | _ -> List.exists (List.exists returns_none) (Ast_walk.blocks s) in
  let rec stmt ~cls tvars (s : A.stmt) : A.stmt list =
    let hint = kept_hint ~vars tvars in
    let block ?(cls = cls) ?(tvars = tvars) b = match List.concat_map (stmt ~cls tvars) b with [] when b <> [] -> [ { s with s = A.Pass } ] | b -> b in
    let own ps = List.map (fun (p : A.type_param) -> p.tname) ps @ tvars in
    match s.s with
    | A.ImportFrom (Some ("typing" | "collections.abc"), aliases, 0) ->
      let kept = List.filter (fun (a : A.alias) -> not (List.mem a.aname hint_names)) aliases in
      if kept = [] then [ { s with s = A.Pass } ] else if List.length kept = List.length aliases then [ s ]
      else (match s.s with A.ImportFrom (m, _, l) -> [ { s with s = A.ImportFrom (m, kept, l) } ] | _ -> [ s ])
    | A.Assign ([ _ ], _) when (match made_tuple (fun f -> is_namedtuple_call f && (match f.desc with A.Name n -> not (vars n) | _ -> true)) s with Some _ -> true | None -> false) ->
      Option.to_list (made_tuple is_namedtuple_call s)
    | A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Call ({ desc = A.Name "TypeVar" | A.Attribute (_, "TypeVar"); _ }, _, _); _ }) ->
      Hashtbl.replace type_vars n (); [ s ]
    | A.FunctionDef f ->
      let tvars = own f.type_params in
      let hint = kept_hint ~vars tvars in
      let arg (a : A.arg) = { a with annotation = Option.bind a.annotation hint } in
      let a = f.fargs in
      let a =
        let first ps = List.length ps - List.length a.defaults in
        let own k (x : A.arg) = let i = k - first (a.posonlyargs @ a.args) in
          if i < 0 then x else { x with A.annotation = given (Some (List.nth a.defaults i)) x.annotation } in
        let n = List.length a.posonlyargs in
        { a with posonlyargs = List.mapi own a.posonlyargs; args = List.mapi (fun i x -> own (n + i) x) a.args;
                 kwonlyargs = List.map2 (fun (x : A.arg) d -> { x with A.annotation = given d x.annotation }) a.kwonlyargs a.kw_defaults } in
      let returns = match f.returns with
        (* (what a generator gives is typed as it is written: nothing is copied) *)
        | Some ({ desc = A.Subscript ({ desc = A.Name ("Iterator" | "Generator"); _ }, r); _ } as g)
          when (match r.desc with A.Tuple rs -> List.for_all (fun r -> hint r <> None) rs | _ -> hint r <> None) -> Some g
        | Some h when not (Wider_hints.says_none h) && List.exists returns_none f.body -> None
        | r -> Option.bind r hint in
      [ { s with s = A.FunctionDef { f with type_params = []; returns; body = block ~cls:`No ~tvars f.body;
                                            fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                                                             kwonlyargs = List.map arg a.kwonlyargs; kwarg = Option.map arg a.kwarg } } } ]
    | A.ClassDef c ->
      if c.ctype_params <> [] || List.exists is_generic c.bases then Hashtbl.replace generics c.cname () else Hashtbl.remove generics c.cname;
      let named = List.exists (fun (d : A.expr) -> match d.desc with
          | A.Name "dataclass" | A.Attribute (_, "dataclass") | A.Call ({ desc = A.Name "dataclass" | A.Attribute (_, "dataclass"); _ }, _, _) -> true | _ -> false) c.cdecorators
                  || List.exists (fun (b : A.expr) -> match b.desc with A.Name ("NamedTuple" | "TypedDict" | "Protocol") | A.Attribute (_, ("NamedTuple" | "TypedDict" | "Protocol")) -> true | _ -> false) c.bases in
      [ { s with s = A.ClassDef { c with ctype_params = []; bases = List.filter (fun b -> not (is_generic b)) c.bases;
                                         cbody = block ~cls:(if named then `Fields else `Plain) ~tvars:(own c.ctype_params) c.cbody } } ]
    | A.AnnAssign (({ desc = A.Name _; _ } as t), a, v, simple) when cls = `Fields -> (
      match a.desc with
      | A.Subscript ({ desc = A.Name "ClassVar"; _ }, _) | A.Name "ClassVar" -> (match v with Some v -> [ { s with s = A.Assign ([ t ], v) } ] | None -> [])
      | A.Subscript (({ desc = A.Name "InitVar"; _ } as i), x) ->
        [ { s with s = A.AnnAssign (t, { a with desc = A.Subscript (i, Option.value (hint x) ~default:(any_ann a.loc)) }, v, simple) } ]
      | _ -> [ { s with s = A.AnnAssign (t, Option.value (given v (hint a)) ~default:(any_ann a.loc), v, simple) } ])
    | A.AnnAssign (t, a, v, simple) -> (
      match (v, if cls = `Plain then None else given v (hint a)) with
      | None, _ -> []   (* (a hint alone binds nothing) *)
      | Some v, None -> [ { s with s = A.Assign ([ t ], v) } ]
      | Some _, Some a -> [ { s with s = A.AnnAssign (t, a, v, simple) } ])
    | A.If (c, a, b) -> [ { s with s = A.If (c, block a, block b) } ]
    | A.For (t, i, a, b) -> [ { s with s = A.For (t, i, block a, block b) } ]
    | A.While (c, a, b) -> [ { s with s = A.While (c, block a, block b) } ]
    | A.With (i, a) -> [ { s with s = A.With (i, block a) } ]
    | A.Try (a, hs, b, c) ->
      [ { s with s = A.Try (block a, List.map (fun (h : A.handler) -> { h with hbody = block h.hbody }) hs, block b, block c) } ]
    | _ -> [ s ] in
  List.map (Ctxmgr.map_stmt expr)
    (List.concat_map (fun s -> match stmt ~cls:`No [] s with [] -> [ { s with A.s = A.Pass } ] | l -> l) stmts)

(* Base.__init__(self, ...) in __init__ as super().__init__(...), where Base is the one base: before
   built_in_values, which gives a super() call with *args or **kw what binds them *)
let base_init base body =
  let rec stmt (s : A.stmt) =
    let block = List.map stmt in
    match s.s with
    | A.Expr ({ desc = A.Call ({ desc = A.Attribute ({ desc = A.Name b; _ } as n, "__init__"); _ } as at, { desc = A.Name "self"; _ } :: args, kws); _ } as e)
      when b = base ->
      let super = { n with desc = A.Call ({ n with desc = A.Name "super" }, [], []) } in
      { s with s = A.Expr { e with desc = A.Call ({ at with desc = A.Attribute (super, "__init__") }, args, kws) } }
    | A.If (t, a, b) -> { s with s = A.If (t, block a, block b) }
    | _ -> s in
  List.map stmt body

let rec base_inits (body : A.stmt list) : A.stmt list =
  List.map (fun (s : A.stmt) ->
      match s.s with
      | A.FunctionDef f -> { s with s = A.FunctionDef { f with body = base_inits f.body } }
      | A.ClassDef c ->
        let cbody = base_inits c.cbody in
        let cbody = match List.filter (fun (b : A.expr) -> b.desc <> A.Name "object") c.bases with
          | [ { desc = A.Name base; _ } ] ->
            List.map (fun (s : A.stmt) -> match s.s with
                | A.FunctionDef f when f.fname = "__init__" -> { s with s = A.FunctionDef { f with body = base_init base f.body } }
                | _ -> s) cbody
          | _ -> cbody in
        { s with s = A.ClassDef { c with cbody } }
      | _ -> Ast_walk.map_blocks base_inits s) body

(* The built-in functions read as values (f = max, key=len, [min, max]): stdlib/_dyn_builtins.py's
   max_, a function like any other. Not where one is called, nor a name the module binds anywhere, a
   parameter's or an earlier chunk's among them ([known]); a type (int, list) is its type object. *)
let built_ins = [ "abs"; "all"; "any"; "bin"; "callable"; "chr"; "divmod"; "getattr"; "hasattr"; "hash"; "hex"; "id"; "isinstance"; "iter"; "len"; "max"; "min"; "next"; "oct"; "ord"; "pow"; "print"; "repr"; "round"; "setattr"; "sorted"; "sum" ]

let built_ins_module = Hir.built_ins_module

(* A built-in as a value, where the module's top has a variable of its name, which begins with it (Syntax.Early_names) *)
let type_displays = [ ("tuple", A.Tuple []); ("list", A.List []); ("dict", A.Dict ([], [])); ("str", A.Constant (A.Str "")); ("int", A.Constant (A.Int "0"));
                      ("float", A.Constant (A.Float (0.0, "0.0"))); ("bool", A.Constant (A.Bool false)) ]
let has_first_value n = List.mem n built_ins || List.mem_assoc n type_displays
let () = Anys.first_values := has_first_value
let first_value loc n =
  let mk d = A.mk d loc in
  match List.assoc_opt n type_displays with
  | Some d -> mk (A.Call (mk (A.Name "type"), [ mk d ], []))
  | None -> mk (A.Attribute (mk (A.Name built_ins_module), n ^ "_"))

let bind_name = "_dyn_bind"   (* its bind_, as a module that uses it imports it *)
let bind_keyword = "<bind>"
let delegate_name = "_dyn_delegate"   (* its delegate_, for a `yield from` (Check_functions.delegate_any) *)
let vars_name = "_dyn_vars_of"   (* vars(x) and x.__dict__: stdlib/_dyn_vars.py's object_dict *)
let vars_sorted_name = "_dyn_vars_to_sort"

(* What sorted() is given alone, where it goes over the names of an object's attributes, or tuples that begin with them: their
   order does not show, as no two are equal *)
let vars_to_sort (a : A.expr) =
  let named (x : A.expr) = match x.desc with
    | A.Call (({ desc = A.Name n; _ } as f), xs, []) when n = vars_name -> Some { x with desc = A.Call ({ f with desc = A.Name vars_sorted_name }, xs, []) }
    | _ -> None in
  let over (x : A.expr) = match x.desc with
    | A.Call (({ desc = A.Attribute (o, ("keys" | "items")); _ } as f), [], []) ->
      Option.map (fun o -> { x with desc = A.Call ({ f with desc = (match f.desc with A.Attribute (_, n) -> A.Attribute (o, n) | d -> d) }, [], []) }) (named o)
    | _ -> named x in
  (* (no more: what an item runs, it runs in their order) *)
  let rec quiet (e : A.expr) = match e.desc with A.Name _ | A.Constant _ -> true | A.Tuple xs -> List.for_all quiet xs | _ -> false in
  let flat (t : A.expr) = List.for_all (fun (x : A.expr) -> match x.desc with A.Name _ -> true | _ -> false) (match t.desc with A.Tuple xs -> xs | _ -> [ t ]) in
  let rec first (e : A.expr) = match e.desc with A.Name k -> Some k | A.Tuple (x :: _) -> first x | _ -> None in
  let one x (g : A.comprehension) = first x <> None && first x = first g.target && quiet x && flat g.target && g.ifs = [] in
  match a.desc with
  | A.GeneratorExp (x, [ g ]) when one x g -> Option.map (fun iter -> { a with desc = A.GeneratorExp (x, [ { g with iter } ]) }) (over g.iter)
  | A.ListComp (x, [ g ]) when one x g -> Option.map (fun iter -> { a with desc = A.ListComp (x, [ { g with iter } ]) }) (over g.iter)
  | _ -> over a
let from_name = "<yield from>"
let iterator_name = "<delegated>"
let delegates_name = "<delegates>"
let as_generator_name = "<as_generator>"

(* The standard modules that are functions and classes alone, many of them generic, which are no values *)
let of_functions = [ "bisect"; "collections"; "copy"; "functools"; "heapq"; "itertools"; "operator"; "random"; "statistics" ]

(* A module's `islice = itertools.islice`, a name bound once: `from itertools import islice as islice`, the same name for it. *)
let library_names (body : A.stmt list) =
  let bound = lazy (bound_names body) in
  let once n = Hashtbl.find_opt (Lazy.force bound) n = Some 1 in
  let modules = Hashtbl.create 4 in
  let stores = lazy (
    let found = Hashtbl.create 4 in
    let rec stmt (s : A.stmt) =
      (match s.s with
       | A.Assign (ts, _) | A.Delete ts -> List.iter (fun (t : A.expr) -> match t.desc with A.Attribute (_, n) -> Hashtbl.replace found n () | _ -> ()) ts
       | A.FunctionDef f -> List.iter stmt f.body
       | A.ClassDef c -> List.iter stmt c.cbody
       | _ -> ());
      List.iter (List.iter stmt) (Ast_walk.blocks s) in
    List.iter stmt body; found) in
  List.map (fun (s : A.stmt) -> match s.s with
      | A.Import als ->
        List.iter (fun (a : A.alias) -> if List.mem a.aname of_functions then Hashtbl.replace modules (Option.value a.asname ~default:a.aname) a.aname) als; s
      | A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Attribute ({ desc = A.Name m; _ }, x); _ })
        when Hashtbl.mem modules m && once m && once n && not (Hashtbl.mem (Lazy.force stores) x) ->
        { s with s = A.ImportFrom (Some (Hashtbl.find modules m), [ { A.aname = x; asname = Some n; alias_loc = s.sloc } ], 0) }
      | _ -> s) body

(* A module's `T = int | str` (or Union[int, str], Optional[A]), bound once, is the alias it is meant as: isinstance(x, T) asks
   for its members, and where no other expression reads T the assignment is `T: TypeAlias = int | str`, a hint's too.
   (Dynamic code has no value of a union: read elsewhere, it is a TypeError as it runs.) *)
let union_aliases (body : A.stmt list) =
  let bound = lazy (bound_names body) in
  let once n = Hashtbl.find_opt (Lazy.force bound) n = Some 1 in
  let classes = List.filter_map (fun (s : A.stmt) -> match s.s with A.ClassDef c when once c.cname -> Some c.cname | _ -> None) body in
  let aliases = Hashtbl.create 4 in
  let typing (e : A.expr) n = match e.desc with A.Name m | A.Attribute ({ desc = A.Name "typing"; _ }, m) -> m = n | _ -> false in
  (* the union [e] is, its typing forms and aliases written out; None where a member may be no type *)
  let rec union (e : A.expr) = match e.desc with
    | A.BinOp (a, A.BitOr, b) -> (
      match member a, member b with
      | Some a, Some b -> Some { e with desc = A.BinOp (a, A.BitOr, b) }
      | _ -> None)
    | A.Subscript (u, { desc = A.Tuple (x :: xs); _ }) when typing u "Union" ->
      List.fold_left (fun acc x -> match acc, member x with
          | Some a, Some b -> Some { e with A.desc = A.BinOp (a, A.BitOr, b) }
          | _ -> None) (member x) xs
    | A.Subscript (o, x) when typing o "Optional" ->
      Option.map (fun a -> { e with A.desc = A.BinOp (a, A.BitOr, { x with desc = A.Constant A.None_ }) }) (member x)
    | _ -> None
  and member (e : A.expr) = match e.desc with
    | A.Constant A.None_ -> Some e
    | A.Name n when Hashtbl.mem aliases n -> Hashtbl.find_opt aliases n
    | A.Name n when List.mem n classes || (List.mem n [ "int"; "str"; "float"; "bool"; "bytes"; "bytearray"; "list"; "dict"; "tuple"; "set"; "frozenset"; "range" ]
                                           && not (Hashtbl.mem (Lazy.force bound) n)) -> Some e
    | _ -> union e in
  List.iter (fun (s : A.stmt) -> match s.s with
      | A.Assign ([ { desc = A.Name n; _ } ], ({ desc = A.BinOp (_, A.BitOr, _) | A.Subscript _; _ } as v)) ->
        Option.iter (fun u -> if once n then Hashtbl.replace aliases n u) (union v)
      | _ -> ()) body;
  if Hashtbl.length aliases = 0 then body
  else begin
    let rec types (t : A.expr) = match t.desc with
      | A.Name n when Hashtbl.mem aliases n -> { (Hashtbl.find aliases n) with loc = t.loc }
      | A.Tuple xs -> { t with desc = A.Tuple (List.map types xs) }
      | A.BinOp (a, A.BitOr, b) -> { t with desc = A.BinOp (types a, A.BitOr, types b) }
      | _ -> t in
    let one (e : A.expr) = match e.desc with
      | A.Call (({ desc = A.Name ("isinstance" | "issubclass"); _ } as f), [ x; t ], []) -> { e with desc = A.Call (f, [ x; types t ], []) }
      | _ -> e in
    let body = List.map (Ctxmgr.map_stmt one) body in
    (* (the expressions, not the hints: map_stmt leaves those) *)
    let read = Hashtbl.create 4 in
    let is_alias (s : A.stmt) = match s.s with A.Assign ([ { desc = A.Name n; _ } ], _) -> Hashtbl.mem aliases n | _ -> false in
    let see (e : A.expr) = (match e.desc with A.Name n when Hashtbl.mem aliases n -> Hashtbl.replace read n () | _ -> ()); e in
    List.iter (fun s -> if not (is_alias s) then ignore (Ctxmgr.map_stmt see s)) body;
    List.map (fun (s : A.stmt) -> match s.s with
        | A.Assign ([ ({ desc = A.Name n; _ } as t) ], _) when is_alias s && not (Hashtbl.mem read n) ->
          { s with s = A.AnnAssign (t, A.mk (A.Name "TypeAlias") A.no_loc, Some (Hashtbl.find aliases n), true) }
        | _ -> s) body
  end

let built_in_values ~std ~known (body : A.stmt list) =
  let bound = bound_names body in
  List.iter (fun n -> Hashtbl.replace bound n 1) known;
  let used = ref 0 and binds = ref false and delegates = ref false and vars = ref false and sorts = ref false in
  let starred = List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) in
  let one (e : A.expr) = match e.desc with
    | A.Name n when List.mem n built_ins && not (Hashtbl.mem bound n) -> { e with desc = A.Attribute (A.mk (A.Name built_ins_module) e.loc, n ^ "_") } |> fun e -> incr used; e
    (* (an expression's parts come first: a callee goes back to what it was) *)
    | A.Call (({ desc = A.Attribute (({ desc = A.Name m; _ } as b), "print_"); _ } as f), a, k) when m = built_ins_module && (List.exists (fun (k : A.keyword) -> k.arg = None) k || starred a) ->
      (* (sys.stdout and sys.stderr are no values here) *)
      let std, others = List.partition (fun (k : A.keyword) -> k.arg = Some "file" && (match k.value.desc with
          | A.Attribute ({ desc = A.Name "sys"; _ }, ("stdout" | "stderr")) -> true | _ -> false)) k in
      (match std with
       | [ { value = { desc = A.Attribute (_, "stderr"); _ }; _ } ] -> { e with desc = A.Call ({ f with desc = A.Attribute (b, "print_err_") }, a, others) }
       | [ _ ] -> { e with desc = A.Call (f, a, others) }
       | _ -> e)   (* (print( *a, **k), print( *a): the function) *)
    | A.Call (({ desc = A.Attribute ({ desc = A.Name m; _ }, n); _ } as f), a, k) when m = built_ins_module ->
      decr used;
      let a = match n, a, k with
        | "sorted_", [ x ], [] -> (match vars_to_sort x with Some x -> sorts := true; [ x ] | None -> a)
        | _ -> a in
      { e with desc = A.Call ({ f with desc = A.Name (String.sub n 0 (String.length n - 1)) }, a, k) }
    (* super().m( *args) binds its arguments with the module's bind_ (Check_classes.bound_super), which the call
       names in a keyword of its own *)
    | A.Call (({ desc = A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, _, _); _ }, _); _ } as f), a, k)
      when List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) a || List.exists (fun (k : A.keyword) -> k.arg = None) k ->
      binds := true;
      { e with desc = A.Call (f, a, k @ [ { A.arg = Some bind_keyword; value = A.mk (A.Name bind_name) e.loc; kloc = e.loc } ]) }
    | A.Attribute (x, "__dict__") when not std ->
      vars := true;
      { e with desc = A.Call (A.mk (A.Name vars_name) e.loc, [ x ], []) }
    | A.Call (({ desc = A.Name "vars"; _ } as f), [ ({ desc; _ } as x) ], []) when not std && not (Hashtbl.mem bound "vars") && (match desc with A.Starred _ -> false | _ -> true) ->
      vars := true;
      { e with desc = A.Call ({ f with desc = A.Name vars_name }, [ x ], []) }
    (* `yield from g`: with the module's delegate_ beside g, a name the loader reads as any other *)
    | A.YieldFrom g ->
      delegates := true;
      { e with desc = A.YieldFrom (A.mk (A.Call (A.mk (A.Name from_name) g.loc, [ g; A.mk (A.Name delegate_name) g.loc ], [])) g.loc) }
    | _ -> e in
  let body = List.map (Ctxmgr.map_stmt one) body in
  let import d = { A.s = d; sloc = { A.no_loc with line = 0 } } in
  let alias aname asname = { A.aname; asname; alias_loc = A.no_loc } in
  (body,
   (if !used > 0 then [ import (A.Import [ alias built_ins_module None ]) ] else [])
   @ (if !binds then [ import (A.ImportFrom (Some built_ins_module, [ alias "bind_" (Some bind_name) ], 0)) ] else [])
   @ (if !vars then [ import (A.ImportFrom (Some "_dyn_vars", alias "object_dict" (Some vars_name) :: (if !sorts then [ alias "attributes_to_sort" (Some vars_sorted_name) ] else []), 0)) ] else [])
   @ (if !delegates then [ import (A.ImportFrom (Some built_ins_module, [ alias "delegate_" (Some delegate_name) ], 0)) ] else []))
