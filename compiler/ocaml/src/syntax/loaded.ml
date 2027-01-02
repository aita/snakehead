(* SPDX-License-Identifier: MIT *)
(* A module that a program loads while it runs, `importlib.import_module` (docs/design/loading.md, 3): what
   `snakehead build --lib --vm` compiles alone, without the program. Its tree is rewritten before anything reads it:

   - its hints are taken off: CPython reads none when it calls the function either, and what the program passes
     is not known here, so every name is dynamic code's Any (Semantic.Dynamic). The fields that a decorator or a base
     reads from the class body (a dataclass's, a NamedTuple's) keep their names;
   - an import of a module that is not in its own image is one that the VM makes when the module runs, by
     CPython's order (sys.modules, the program's modules, sys.path):

       import json                    -->    json = _snk_import("json")
       import a.b as c                -->    c = _snk_import_as("a.b")
       from json import dumps         -->    dumps = _snk_import_from("json", "dumps")

   - an except clause that names something of such a module catches what the name holds then:

       except json.JSONDecodeError as e: ...    -->    except BaseException as x:
                                                          if isinstance(x, json.JSONDecodeError): (e is x) ...
                                                          else: raise

   - an import of every name gives those of the module's names that this one reads and does not bind itself. What it cannot give, a
     name of a built-in or of what was bound before, is an ImportError when it runs:

       from json import *             -->    _snk_star("json", "len print")
                                            if _snk_star_has("json", "dumps"): dumps = _snk_import_from("json", "dumps")

   - a class that derives from something of such a module (docs/design/loading.md, 11) becomes a class of its own that derives
     from nothing, of which the VM makes the class when the statement runs. Its methods take any object, and
     super() is a function that finds what the class above has:

       class Star(api.Shape):              -->    class _snk_own_Star:
           def area(self):                            def area(self):
               return super().area() * 2                  _snk_self = _snk_same(self)
                                                          return _snk_above_call(_snk_own_Star, _snk_self, "area", (), {}) * 2
                                                  _snk_class_Star = _snk_derive(_snk_own_Star, api.Shape, "Star", "")
                                                  Star = _snk_class_Star

   - type parameters are left out: they mean nothing while the code runs.

   [own]: whether a module is compiled into the image: the package's own, and the standard modules whose names
   the compiler itself knows or whose code dynamic code has a form of its own of ([compiled]). *)

module A = Ast

(* A digest of its sources, which each form of it has in it: two in one directory that were made of others are told apart (runtime/vm/loading.inc) *)
let source = ref ""

let compiled = [ "typing"; "typing_extensions"; "__future__"; "dataclasses"; "enum"; "abc"; "collections"; "collections.abc"; "functools"; "itertools";
                 "operator"; "bisect"; "heapq"; "importlib"; "math"; "time"; "sys"; "string"; "textwrap"; "pprint"; "graphlib"; "colorsys"; "snakehead"; "snakehead_sys" ]

(* The decorators of contextlib that the compiler knows: the module has these of its own, and the rest of contextlib from the program *)
let decorators = [ "contextmanager"; "asynccontextmanager" ]
let decorator n = "_snk_" ^ n

(* [body] with an import of its own for those, whichever way it names them *)
let with_decorators (body : A.stmt list) =
  let used = Hashtbl.create 2 and modules = Hashtbl.create 2 in
  let own at n as_ = { A.s = A.ImportFrom (Some "contextlib", [ { A.aname = n; asname = Some as_; alias_loc = at } ], 0); sloc = at } in
  let rec find (s : A.stmt) =
    (match s.s with
     | A.Import als -> List.iter (fun (a : A.alias) -> if a.aname = "contextlib" then Hashtbl.replace modules (Option.value a.asname ~default:a.aname) ()) als
     | A.FunctionDef { body; _ } | A.ClassDef { cbody = body; _ } -> List.iter find body
     | _ -> ());
    List.iter (List.iter find) (Ast_walk.blocks s) in
  List.iter find body;
  let known (e : A.expr) = match e.desc with
    | A.Attribute ({ desc = A.Name m; _ }, n) when Hashtbl.mem modules m && List.mem n decorators ->
      Hashtbl.replace used n ();
      { e with desc = A.Name (decorator n) }
    | _ -> e in
  let rec stmt (s : A.stmt) : A.stmt list = match s.s with
    | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with decorators = List.map known f.decorators; body = List.concat_map stmt f.body } } ]
    | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = List.concat_map stmt c.cbody } } ]
    | A.ImportFrom (Some "contextlib", als, 0) when List.exists (fun (a : A.alias) -> List.mem a.aname decorators) als && List.exists (fun (a : A.alias) -> not (List.mem a.aname decorators)) als ->
      let ours, rest = List.partition (fun (a : A.alias) -> List.mem a.aname decorators) als in
      [ { s with s = A.ImportFrom (Some "contextlib", ours, 0) }; { s with s = A.ImportFrom (Some "contextlib", rest, 0) } ]
    | _ -> [ Ast_walk.map_blocks (List.concat_map stmt) s ] in
  let body = List.concat_map stmt body in
  let at = match body with s :: _ -> { s.A.sloc with end_line = s.sloc.line; end_col = s.sloc.col } | [] -> A.no_loc in
  let imports = Hashtbl.fold (fun n () out -> own at n (decorator n) :: out) used [] in
  let rec place = function
    | (({ A.s = A.ImportFrom (Some "__future__", _, _) | A.Expr { desc = A.Constant (A.Str _); _ }; _ }) as s) :: rest -> s :: place rest
    | rest -> imports @ rest in
  if imports = [] then body else place body

let helper = "_snakehead_load"
let import_ = "_snk_import" and import_as = "_snk_import_as" and import_from = "_snk_import_from"

let star = "_snk_star" and star_has = "_snk_star_has"
let same = "_snk_same" and derive = "_snk_derive" and above = "_snk_above" and above_call = "_snk_above_call"
let own_class c = Diag.own_class ^ c and made_class c = "_snk_class_" ^ c   (* (derived.inc knows the first) *)

let name n loc = A.mk (A.Name n) loc
let text s loc = A.mk (A.Constant (A.Str s)) loc
let call f args loc = A.mk (A.Call (name f loc, args, [])) loc

(* The name that a decorator or a base ends with *)
let rec last (e : A.expr) = match e.desc with
  | A.Name n | A.Attribute (_, n) -> n
  | A.Call (f, _, _) | A.Subscript (f, _) -> last f
  | _ -> ""

(* The decorators and the bases that read a class body's hints *)
let reads_hints (c : A.classdef) =
  List.exists (fun d -> last d = "dataclass") c.cdecorators || List.exists (fun b -> List.mem (last b) [ "NamedTuple"; "TypedDict"; "Protocol" ]) c.bases

(* The names that the module binds by an import made when it runs, anywhere in it *)
let imported ~own ~absolute (body : A.stmt list) =
  let names = Hashtbl.create 16 in
  let rec go (s : A.stmt) =
    (match s.s with
     | A.Import aliases ->
       List.iter (fun (a : A.alias) ->
           if not (own a.aname) then Hashtbl.replace names (Option.value a.asname ~default:(List.hd (String.split_on_char '.' a.aname))) ()) aliases
     | A.ImportFrom (from, aliases, level) when not (own (absolute s from level)) ->
       List.iter (fun (a : A.alias) -> Hashtbl.replace names (Option.value a.asname ~default:a.aname) ()) aliases
     | A.FunctionDef { body; _ } | A.ClassDef { cbody = body; _ } -> List.iter go body
     | _ -> ());
    List.iter (List.iter go) (Ast_walk.blocks s) in
  List.iter go body;
  names

let rec names_one names (e : A.expr) =
  match e.desc with
  | A.Name n -> Hashtbl.mem names n
  | _ -> List.exists (names_one names) (Ast_walk.children e)

(* ... and the classes that derive from one of them, which are made then too *)
let rec with_derived names (body : A.stmt list) =
  let more = ref false in
  let rec go (s : A.stmt) =
    (match s.s with
     | A.ClassDef c ->
       if not (Hashtbl.mem names c.cname) && List.exists (names_one names) c.bases then (Hashtbl.replace names c.cname (); more := true);
       List.iter go c.cbody
     | A.FunctionDef { body; _ } -> List.iter go body
     | _ -> ());
    List.iter (List.iter go) (Ast_walk.blocks s) in
  List.iter go body;
  if !more then with_derived names body

(* CPython's built-in names *)
let builtins = String.split_on_char ' ' (String.concat " " (List.map String.trim (String.split_on_char '\n' "
  ArithmeticError AssertionError AttributeError BaseException BaseExceptionGroup BlockingIOError BrokenPipeError BufferError BytesWarning
  ChildProcessError ConnectionAbortedError ConnectionError ConnectionRefusedError ConnectionResetError DeprecationWarning EOFError Ellipsis
  EncodingWarning EnvironmentError Exception ExceptionGroup False FileExistsError FileNotFoundError FloatingPointError FutureWarning GeneratorExit
  IOError ImportError ImportWarning IndentationError IndexError InterruptedError IsADirectoryError KeyError KeyboardInterrupt LookupError MemoryError
  ModuleNotFoundError NameError None NotADirectoryError NotImplemented NotImplementedError OSError OverflowError PendingDeprecationWarning
  PermissionError ProcessLookupError PythonFinalizationError RecursionError ReferenceError ResourceWarning RuntimeError RuntimeWarning
  StopAsyncIteration StopIteration SyntaxError SyntaxWarning SystemError SystemExit TabError TimeoutError True TypeError UnboundLocalError
  UnicodeDecodeError UnicodeEncodeError UnicodeError UnicodeTranslateError UnicodeWarning UserWarning ValueError Warning ZeroDivisionError abs aiter all
  anext any ascii bin bool breakpoint bytearray bytes callable chr classmethod compile complex copyright credits delattr dict dir divmod enumerate eval
  exec exit filter float format frozenset getattr globals hasattr hash help hex id input int isinstance issubclass iter len license list locals map max
  memoryview min next object oct open ord pow print property quit range repr reversed round set setattr slice sorted staticmethod str sum super tuple
  type vars zip")))
             |> List.filter (( <> ) "")

(* What `from M import *` may bind here: the names that the module reads and does not bind at its top; and those that it must not: the
   built-ins that it reads, and what the statement at [at] would bind again *)
let star_names (body : A.stmt list) =
  let read = Hashtbl.create 64 in
  List.iter (fun s -> ignore (Ctxmgr.map_stmt (fun (e : A.expr) -> (match e.desc with A.Name n -> Hashtbl.replace read n () | _ -> ()); e) s)) body;
  let read = List.sort compare (Hashtbl.fold (fun n () l -> if String.starts_with ~prefix:"_" n then l else n :: l) read []) in
  let bound, free = List.partition (fun n -> Implicit_import.binds n body) read in
  let taken, free = List.partition (fun n -> List.mem n builtins) free in
  (* (by their order: open()'s own import, which the compiler wrote, has the place of what it stands before) *)
  let rec before (at : A.loc) = function
    | { A.s = A.ImportFrom (_, [ { A.aname = "*"; _ } ], _); sloc } :: _ when sloc = at -> []
    | (s : A.stmt) :: rest when s.sloc.line <= at.line -> s :: before at rest
    | _ -> [] in
  (free, fun (at : A.loc) -> taken @ List.filter (fun n -> Implicit_import.binds n (before at body)) bound)
let has_star ~own ~absolute (body : A.stmt list) =
  let rec go (s : A.stmt) = (match s.s with
      | A.ImportFrom (from, [ { A.aname = "*"; _ } ], level) -> not (own (absolute s from level))
      | _ -> false) || List.exists (List.exists go) (Ast_walk.blocks s) in
  List.exists go body

let tries = ref 0

(* [body] with the name [n] of an except clause called [c]. An error where something in it binds [n] in another way *)
let renamed n c (body : A.stmt list) =
  let other at = Diag.error at "%s is the exception of an except clause here, and something else too: in a module that is loaded while the program runs, give them two names" n in
  let args at (a : A.arguments) =
    if List.exists (fun (x : A.arg) -> x.name = n) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) then other at in
  let rec names (s : A.stmt) =
    match (Ast_walk.map_blocks (List.map names) s).s with
    | A.Try (b, hs, o, f) -> { s with s = A.Try (b, List.map (fun (h : A.handler) -> if h.hname = Some n then { h with hname = Some c } else h) hs, o, f) }
    | A.FunctionDef f -> args s.sloc f.fargs; { s with s = A.FunctionDef { f with body = List.map names f.body } }
    | A.ClassDef k -> { s with s = A.ClassDef { k with cbody = List.map names k.cbody } }
    | A.Global ns | A.Nonlocal ns when List.mem n ns -> other s.sloc
    | d -> { s with s = d } in
  List.map (fun s ->
      Ctxmgr.map_stmt (fun (e : A.expr) ->
          match e.desc with
          | A.Name x when x = n -> { e with desc = A.Name c }
          | A.Lambda (a, _) -> args e.loc a; e
          | _ -> e) (names s)) body

(* The handlers of a try statement from the first on that names one of [names]: one, which tests what they name *)
let handlers ~scope names (hs : A.handler list) =
  let rec split = function
    | (h : A.handler) :: _ as rest when Option.fold ~none:false ~some:(names_one names) h.htype -> ([], rest)
    | h :: rest -> let known, later = split rest in (h :: known, later)
    | [] -> ([], []) in
  match split hs with
  | _, [] -> hs
  | known, ((first :: _) as later) ->
    incr tries;
    let caught = Printf.sprintf "_snk_caught%d" !tries in
    let at = first.hloc in
    (* (on the class's line, but a place of its own: Ast_walk.top_uses) *)
  let after = { at with col = at.col + 1 } in
  let st s = { A.s; sloc = after } in
    let rec tests = function
      | [] -> [ st (A.Raise (None, None)) ]
      | (h : A.handler) :: rest ->
        let body = match h.hname with
          | None -> h.hbody
          | Some n ->
            (* (CPython unbinds the name after the clause: a variable of the function by that name would be another) *)
            if Implicit_import.binds n scope then
              Diag.error h.hloc "%s is the exception of this except clause, and a variable of the same function too: in a module that is loaded while the program runs, give them two names" n;
            renamed n caught h.hbody in
        match h.htype with
        | None -> body
        | Some t -> [ { A.s = A.If (call "isinstance" [ name caught h.hloc; t ] h.hloc, body, tests rest); sloc = h.hloc } ] in
    known @ [ { A.htype = Some (name "BaseException" at); hname = Some caught; hbody = tests later; hloc = at } ]

(* Whether the module is compiled to C++ (`snakehead build --lib`), and not to an image: its classes are then C++'s, and what makes a class as the
   module runs (runtime/vm/derived.inc) takes the VM's *)
let native = ref false
(* Its private names are kept, as others read them of a module (m._x): but for those that the compiler wrote *)
let kept n = !native && not (List.exists (fun prefix -> String.starts_with ~prefix n) [ "_dyn_"; "_dyncls_"; "_sys_"; "_own_sys_"; "_snk_"; "_program_file" ])

let no_derived (c : A.classdef) what loc =
  Diag.error loc "class %s: %s is not supported yet in a class that derives from one of a module imported while the program runs" c.cname what

(* A default value that is evaluated twice where a class has a second form ([twin_of]) *)
let rec does_nothing (e : A.expr) = match e.desc with
  | A.Constant _ | A.Name _ | A.Attribute ({ desc = A.Name _; _ }, _) | A.UnaryOp (_, { desc = A.Constant _; _ }) -> true
  | A.Tuple xs -> List.for_all does_nothing xs
  | _ -> false

(* What @dataclass, [d], gives the class [c] that derives from [base]: the methods that dataclass() writes, which ask _snakehead_data as they
   run; and what gives the class, once it is made, its fields *)
let data = "_snakehead_data"
let data_used : (string, unit) Hashtbl.t = Hashtbl.create 4   (* what of it the module being compiled uses *)
let data_class ~at ?of_ (c : A.classdef) (base : A.expr) (d : A.expr) : A.classdef * (A.expr -> A.expr) =
  let no what loc = no_derived c what loc in
  let flag (k : A.keyword) = match k.value.desc with A.Constant (A.Bool b) -> b | _ -> no "@dataclass with an option that is no constant" k.value.loc in
  let options = match d.desc with A.Call (_, [], kws) -> List.filter_map (fun (k : A.keyword) -> Option.map (fun n -> (n, (flag k, k.kloc))) k.arg) kws | _ -> [] in
  let on n default = match List.assoc_opt n options with Some (b, _) -> b | None -> default in
  List.iter (fun n -> match List.assoc_opt n options with Some (true, l) -> no ("@dataclass(" ^ n ^ "=True)") l | _ -> ()) [ "frozen"; "slots"; "weakref_slot"; "unsafe_hash" ];
  let only = ref (on "kw_only" false) in
  let is n (a : A.expr) = last (match a.desc with A.Subscript (b, _) -> b | _ -> a) = n in
  let fields = ref [] in
  let own (s : A.stmt) : A.stmt list = match s.s with
    | A.AnnAssign ({ desc = A.Name n; loc } as t, a, v, _) when not (is "ClassVar" a) ->
      if is "InitVar" a then no "an InitVar" a.loc;
      if is "KW_ONLY" a then (only := true; [])
      else begin
        let factory = ref None and value = ref v and opts = ref (15 lor (if !only then 16 else 0)) in
        (match v with
         | Some { desc = A.Call (f, [], kws); _ } when last f = "field" ->
           value := None;
           let bit b on = opts := if on then !opts lor b else !opts land lnot b in
           List.iter (fun (k : A.keyword) -> match k.arg with
               | Some "default" -> value := Some k.value
               | Some "default_factory" -> factory := Some k.value
               | Some "repr" -> bit 1 (flag k) | Some "compare" -> bit 2 (flag k) | Some "init" -> bit 8 (flag k) | Some "kw_only" -> bit 16 (flag k)
               | Some ("hash" | "metadata" | "doc") -> ()
               | _ -> no "a field() with such an argument" k.kloc) kws
         | _ -> ());
        let e desc = A.mk desc loc in
        let kind, given = match !value, !factory with
          (* (the class has the value; a second form, whose class has it and may not say it, evaluates again what does nothing) *)
          | Some v, _ when of_ <> None && does_nothing v -> ("4", v)
          | Some _, _ -> ("1", e (A.Constant A.None_)) | None, Some f -> ("2", f) | None, None -> ("0", e (A.Constant A.None_)) in
        fields := e (A.Tuple [ text n loc; e (A.Constant (A.Int (string_of_int !opts))); e (A.Constant (A.Int kind)); given ]) :: !fields;
        match !value with Some v -> [ { s with s = A.Assign ([ t ], v) } ] | None -> []
      end
    | _ -> [ s ] in
  let body = List.concat_map own c.cbody in
  let defines n = List.exists (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> f.fname = n | _ -> false) c.cbody in
  let written = List.filter_map (fun (n, wanted, text) -> if wanted && not (defines n) then Some text else None)
      ([ ("__init__", on "init" true, "def __init__(self, /, *args, **kws):\n    _snk_data_init(self, __class__, args, kws)\n");
         ("__repr__", on "repr" true, "def __repr__(self):\n    return _snk_data_repr(self, __class__)\n");
         ("__eq__", on "eq" true, "def __eq__(self, other):\n    return _snk_data_compare(self, other, __class__, 0)\n") ]
       @ List.mapi (fun i n -> (n, on "order" false, Printf.sprintf "def %s(self, other):\n    return _snk_data_compare(self, other, __class__, %d)\n" n (i + 1))) [ "__lt__"; "__le__"; "__gt__"; "__ge__" ]) in
  let placed (s : A.stmt) =
    let at = match c.cbody with first :: _ -> first.sloc | [] -> at in   (* (not the statement's own place, where the class is not made yet) *)
    let rec st (s : A.stmt) = Ast_walk.map_blocks (List.map st) { s with sloc = at } in
    let s = match s.s with A.FunctionDef f -> { s with s = A.FunctionDef { f with body = List.map st f.body } } | _ -> s in
    Ctxmgr.map_stmt (fun (e : A.expr) -> { e with loc = at }) { s with sloc = at } in
  List.iter (fun n -> Hashtbl.replace data_used n ()) [ "_snk_data_fields"; "_snk_data_init"; "_snk_data_repr"; "_snk_data_compare" ];
  let methods = List.map placed (Parse.module_ (String.concat "\n" written)).body in
  let assign n v = { A.s = A.Assign ([ name n at ], v); sloc = at } in
  (* (the first is the mark that derived.inc looks for; what gives the fields then is no constant, which a class in a function may not have) *)
  ({ c with cbody = body @ List.map (fun n -> assign n (A.mk (A.Constant A.None_) at)) [ "_snk_own_fields"; "_snk_data_base"; "_snk_data_all" ] @ methods; cdecorators = List.filter (fun x -> x != d) c.cdecorators },
   fun cls -> call "_snk_data_fields" ([ cls; base; A.mk (A.Tuple (List.rev !fields)) at ] @ Option.to_list of_) at)

(* The class [c], whose base is made while the program runs: the class that is compiled, and what makes the class of it.
   [twin]: [c] itself derives from nothing of the kind, and this is its second form ([twins]) *)
let derived ?(twin = false) (c : A.classdef) at =
  if !native then
    Diag.error at "class %s derives from one of a module imported while the program runs, which a module compiled to C++ cannot do yet: compile this one to bytecode (snakehead build --lib --vm)" c.cname;
  let no what loc = no_derived c what loc in
  (* (typing.Generic and abc.ABC mean nothing there) *)
  let bases = List.filter (fun b -> not (List.mem (last b) [ "ABC"; "Generic"; "object" ])) c.bases in
  let bases = List.map (fun (b : A.expr) -> match b.desc with A.Subscript (b, _) -> b | _ -> b) bases in
  let base = if twin then name c.cname at else match bases with [ b ] -> b | _ -> A.mk (A.Tuple bases) at in
  List.iter (fun (k : A.keyword) -> if not (k.arg = Some "metaclass" && last k.value = "ABCMeta") then no "a keyword beside the base" k.value.loc) c.keywords;
  let c, data = match List.find_opt (fun (d : A.expr) -> last (match d.desc with A.Call (f, _, _) -> f | _ -> d) = "dataclass") c.cdecorators with
    | None -> (c, None)
    | Some d ->
      let c, data = data_class ~at ?of_:(if twin then Some (name c.cname at) else None) c (if not twin then base else match bases with [ b ] -> b | [] -> A.mk (A.Constant A.None_) at | _ -> no "@dataclass and several bases" at) d in
      (c, Some data) in
  (* (a second form's class attributes are the first's) *)
  let c = if not twin then c else
      { c with cbody = List.filter (fun (s : A.stmt) -> match s.s with
            | A.FunctionDef _ -> true
            | A.Assign ([ { desc = A.Name n; _ } ], _) -> String.starts_with ~prefix:"_snk_" n
            | _ -> false) c.cbody } in
  (* (the compiler knows __post_init__ of its own dataclasses alone) *)
  let given n = if n = "__post_init__" then "_snk_post_init" else n in
  (* (the class that the statement makes, and what it is compiled as, by which super() finds that one: a class in a function reads no variable of it) *)
  let cls loc = name (made_class c.cname) loc and own loc = name (own_class c.cname) loc in
  let abstract = ref [] in
  (* (its private names by its own name, before it gets another) *)
  let c = match (Mangle.module_ { A.body = [ { A.s = A.ClassDef { c with bases = []; keywords = []; cdecorators = [] }; sloc = at } ] }).body with
    | [ { s = A.ClassDef m; _ } ] -> { c with cbody = m.cbody }
    | _ -> c in
  let method_ (f : A.funcdef) (s : A.stmt) =
    let has d = List.exists (fun x -> last x = d) f.decorators in
    if has "abstractmethod" then abstract := f.fname :: !abstract;
    (* (a comparison gives any value, NotImplemented too: dynamic code's own classes give a bool, Semantic.Dynamic.dunder_ret) *)
    let returns = if List.mem f.fname [ "__eq__"; "__ne__"; "__lt__"; "__le__"; "__gt__"; "__ge__" ] then Some (name "Any" s.sloc) else f.returns in
    let f = { f with fname = given f.fname; returns; decorators = List.filter (fun x -> not (List.mem (last x) [ "abstractmethod"; "override"; "final" ])) f.decorators } in
    let a = f.fargs in
    let kind = if f.fname = "__new__" then no "__new__" s.sloc else if has "staticmethod" then `Static
      else if has "classmethod" || List.mem f.fname [ "__init_subclass__"; "__class_getitem__" ] then `Class else `Object in
    if has "cached_property" then no "@cached_property" s.sloc;
    (* (self and cls are the names that the compiler knows) *)
    let known = if kind = `Class then "cls" else "self" and mine = "_snk_self" in
    let first, fargs = match kind, a with
      | `Static, _ -> (None, a)
      | _, { posonlyargs = p :: rest; args; _ } -> (Some p.name, { a with posonlyargs = []; args = { p with name = known } :: rest @ args })
      | _, { args = p :: rest; _ } -> (Some p.name, { a with args = { p with name = known } :: rest })
      | _ -> no "a method whose object has no parameter of its own" s.sloc in
    let object_ body = match first with
      | None -> body
      | Some p ->
        let to_ from into (e : A.expr) = match e.desc with A.Name n when n = from -> { e with desc = A.Name into } | _ -> e in
        let has (a : A.arguments) = List.exists (fun (x : A.arg) -> x.name = p) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
        (* (a function in it with a parameter of the name: its own) *)
        let rename (e : A.expr) = match e.desc with
          | A.Lambda (a, b) when has a -> { e with desc = A.Lambda (a, Ctxmgr.map_expr (to_ mine p) b) }
          | _ -> to_ p mine e in
        let rec back (s : A.stmt) = match s.s with
          | A.FunctionDef g when has g.fargs -> { s with s = A.FunctionDef { g with body = List.map (Ctxmgr.map_stmt (to_ mine p)) g.body } }
          | A.FunctionDef g -> { s with s = A.FunctionDef { g with body = List.map back g.body } }
          | A.ClassDef k -> { s with s = A.ClassDef { k with cbody = List.map back k.cbody } }
          | _ -> Ast_walk.map_blocks (List.map back) s in
        List.map (fun s -> back (Ctxmgr.map_stmt rename s)) body in
    let expr (e : A.expr) = match e.desc with
      | A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, args, []); _ }, n) when List.length args <> 1 -> (
          match kind, first with
          | (`Object | `Class), Some self -> A.mk (A.Call (name above e.loc, [ own e.loc; name self e.loc; text (given n) e.loc ], [])) e.loc
          | _ -> no "super() in a static method" e.loc)
      (* (the attribute was made before the call it is in) *)
      | A.Call ({ desc = A.Call ({ desc = A.Name f; _ }, [ c; self; n ], []); _ }, args, kws) when f = above ->
        let keys = List.map (fun (k : A.keyword) -> Option.map (fun n -> text n k.kloc) k.arg) kws and values = List.map (fun (k : A.keyword) -> k.value) kws in
        A.mk (A.Call (name above_call e.loc, [ c; self; n; A.mk (A.Tuple args) e.loc; A.mk (A.Dict (keys, values)) e.loc ], [])) e.loc
      | A.Name "__class__" -> (
          match kind, first with
          | (`Object | `Class), Some self -> A.mk (A.Call (name above e.loc, [ own e.loc; name self e.loc; text "$class" e.loc ], [])) e.loc
          | _ -> cls e.loc)
      | _ -> e in
    let plain (e : A.expr) = match e.desc with A.Call ({ desc = A.Name "super"; _ }, _, _) -> no "super() without an attribute" e.loc | _ -> e in
    let rec inner (s : A.stmt) = match s.s with
      | A.ClassDef _ ->
        ignore (Ctxmgr.map_stmt (fun e -> if e.desc = A.Name "super" then no "a class with super() inside a method" s.sloc else e) s)
      | A.FunctionDef g -> List.iter inner g.body
      | _ -> List.iter (List.iter inner) (Ast_walk.blocks s) in
    List.iter inner f.body;
    let body = List.map (fun s -> Ctxmgr.map_stmt plain (Ctxmgr.map_stmt expr s)) f.body in
    let body = object_ body in
    let at = match f.body with s :: _ -> { s.sloc with end_line = s.sloc.line; end_col = s.sloc.col } | [] -> s.sloc in
    let bind = match first with
      | None -> []
      | Some _ -> [ { A.s = A.Assign ([ name mine at ], if kind = `Class then name known at else call same [ name known at ] at); sloc = at } ] in
    { s with s = A.FunctionDef { f with fargs; body = bind @ body } } in
  let slots (s : A.stmt) = match s.s with
    | A.Assign ([ { desc = A.Name "__slots__"; _ } ], _) | A.AnnAssign ({ desc = A.Name "__slots__"; _ }, _, _, _) -> true
    | _ -> false in
  let cbody = List.map (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> method_ f s | _ -> s) (List.filter (fun s -> not (slots s)) c.cbody) in
  let cbody = if cbody = [] then [ { A.s = A.Pass; sloc = at } ] else cbody in
  (* (on the class's line, but a place of its own: Ast_walk.top_uses) *)
  let after = { at with col = at.col + 1 } in
  let st s = { A.s; sloc = after } in
  let made = call derive [ name (own_class c.cname) at; base; text (if twin then "" else c.cname) at; text (String.concat " " (List.rev !abstract)) at ] at in
  let made = if twin then made else match data with Some data -> data made | None -> made in
  let decorated = List.fold_right (fun (d : A.expr) x -> if last d = "final" then x else A.mk (A.Call (d, [ x ], [])) d.loc) c.cdecorators (cls at) in
  [ { A.s = A.ClassDef { cname = own_class c.cname; bases = []; keywords = []; cbody; cdecorators = []; ctype_params = [] }; sloc = at };
    st (if twin then A.Expr made else A.Assign ([ name (made_class c.cname) at ], made)) ]
  @ if twin then (match data with None -> [] | Some data -> [ st (A.Expr (data (own at))) ]) else [ st (A.Assign ([ name c.cname at ], decorated)) ]

(* -- the second form of a class ------------------------------------------------------- *)

(* A class of a module that is loaded is compiled for its own objects, whose fields and methods the compiler knows. A class of another such
   module may derive from it, and one of this module may have it beside a class of the program's. So it is there a second time, its methods as
   those of a derived one, which take any object; the runtime has it from a call of _snk_derive without a name (runtime/vm/derived.inc).
   A class with something that is not supported there has none, and none derives from it elsewhere. *)

(* The classes, by file, that an error in the second form was found in, or all: "" (Cli.Vm_cmd compiles again without them) *)
let without : (string * string, unit) Hashtbl.t = Hashtbl.create 4
(* The lines of those that have one *)
let twins : (string * string * int * int) list ref = ref []

let exceptions = List.filter (fun n -> String.ends_with ~suffix:"Error" n || String.ends_with ~suffix:"Warning" n || List.mem n [ "BaseException"; "Exception"; "StopIteration"; "SystemExit"; "KeyboardInterrupt"; "GeneratorExit" ]) builtins

(* Places of its own, on the same lines: what is found out of the code is kept by place, and is another of each form *)
let far (l : A.loc) = if A.in_second_form l then l else A.copied A.second_forms l
let rec moved (s : A.stmt) : A.stmt =
  let args (a : A.arguments) =
    let one (x : A.arg) = { x with aloc = far x.aloc } in
    { a with posonlyargs = List.map one a.posonlyargs; args = List.map one a.args; vararg = Option.map one a.vararg; kwonlyargs = List.map one a.kwonlyargs; kwarg = Option.map one a.kwarg } in
  let own (s : A.stmt) = { A.sloc = far s.sloc; s = match s.s with
      | A.FunctionDef f -> A.FunctionDef { f with fargs = args f.fargs; body = List.map moved f.body }
      | A.ClassDef c -> A.ClassDef { c with cbody = List.map moved c.cbody }
      | A.Try (b, hs, o, f) -> A.Try (b, List.map (fun (h : A.handler) -> { h with hloc = far h.hloc }) hs, o, f)
      | x -> x } in
  Ctxmgr.map_stmt (fun (e : A.expr) -> { A.loc = far e.loc; desc = match e.desc with A.Lambda (a, b) -> A.Lambda (args a, b) | d -> d }) (Ast_walk.map_blocks (List.map moved) (own s))

(* The first form of a class below object alone, whose methods may call one that it has beside another base: super().m, an AttributeError here *)
let mixin (c : A.classdef) : A.classdef =
  if not (List.for_all (fun b -> List.mem (last b) [ "ABC"; "Generic"; "object" ]) c.bases) then c
  else
    let method_ (f : A.funcdef) = match f.fargs.posonlyargs @ f.fargs.args with
      | first :: _ when not (List.exists (fun d -> last d = "staticmethod") f.decorators) ->
        let expr (e : A.expr) = match e.desc with
          | A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, [], []); _ }, n) when not (String.starts_with ~prefix:"__" n) ->
            A.mk (A.Call (name above e.loc, [ name c.cname e.loc; name first.name e.loc; text n e.loc ], [])) e.loc
          | _ -> e in
        { f with body = List.map (Ctxmgr.map_stmt expr) f.body }
      | _ -> f in
    { c with cbody = List.map (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> { s with s = A.FunctionDef (method_ f) } | _ -> s) c.cbody }

(* [known]: the names of the classes before it that have one *)
let twin_of ~known (c : A.classdef) at =
  let plain (b : A.expr) = match b.desc with
    | A.Name n -> List.mem n known || List.mem n exceptions || List.mem n [ "object"; "ABC"; "Generic" ]
    | A.Subscript ({ desc = A.Name "Generic"; _ }, _) | A.Attribute ({ desc = A.Name "abc"; _ }, "ABC") -> true
    | _ -> false in
  let decorator (d : A.expr) = List.mem (last (match d.desc with A.Call (f, _, _) -> f | _ -> d)) [ "dataclass"; "final"; "total_ordering" ] in
  let bound = Hashtbl.create 8 in
  List.iter (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef _ -> ()
      | _ -> List.iter (fun n -> Hashtbl.replace bound n ()) (List.of_seq (Hashtbl.to_seq_keys (Ast_walk.assigned_names [ s ])))) c.cbody;
  let of_method (f : A.funcdef) =
    List.for_all (fun (d : A.expr) -> match d.desc with
        | A.Name ("property" | "staticmethod" | "classmethod" | "abstractmethod" | "override" | "final") | A.Attribute (_, ("setter" | "abstractmethod" | "override" | "final")) -> true
        | _ -> false) f.decorators
    && List.for_all (fun e -> does_nothing e && not (names_one bound e)) (f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults) in
  let data = List.exists (fun d -> last (match d.A.desc with A.Call (f, _, _) -> f | _ -> d) = "dataclass") c.cdecorators in
  if List.for_all plain c.bases && List.for_all decorator c.cdecorators
     && List.for_all (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> of_method f | A.ClassDef _ -> false | _ -> true) c.cbody then
    let cbody = List.filter (fun (s : A.stmt) -> match s.s with A.FunctionDef _ -> true | A.AnnAssign _ -> data | _ -> false) c.cbody in
    let cdecorators = List.filter (fun d -> last (match d.A.desc with A.Call (f, _, _) -> f | _ -> d) = "dataclass") c.cdecorators in
    try Some (List.map moved (derived ~twin:true { c with cbody; cdecorators } at)) with Diag.Error _ -> None
  else None

(* [standard]: whether a name is a module of the standard library that Snakehead has; [given]: one that the program gives (Given_std) *)
let module_ ~file ~twins:(wanted : bool) ~(own : string -> bool) ~(standard : string -> bool) ~(given : string -> bool) ~(absolute : A.stmt -> string option -> int -> string) (m : A.module_) : A.module_ =
  let m : A.module_ = { A.body = with_decorators m.body } in
  let used = ref false in
  let names = imported ~own ~absolute m.body in
  let stars = has_star ~own ~absolute m.body in
  let free, taken = if stars then star_names m.body else ([], fun _ -> []) in
  List.iter (fun n -> Hashtbl.replace names n ()) free;
  with_derived names m.body;
  let derives = ref false in
  (* the classes that have a second form, and the exceptions among them, whose handlers ask isinstance(): one derived from it elsewhere is none
     to compiled code *)
  let second = ref [] and errors = ref [] in
  if wanted && not (Hashtbl.mem without (file, "")) then begin
    twins := List.filter (fun (f, _, _, _) -> f <> file) !twins;
    (* (`case C(...):` is compiled for objects of C) *)
    let matched = Hashtbl.create 4 in
    let rec pattern (p : A.pattern) = match p.p with
      | A.MatchClass (c, ps, _, kps) -> Hashtbl.replace matched (last c) (); List.iter pattern (ps @ kps)
      | A.MatchSequence ps | A.MatchOr ps | A.MatchMapping (_, ps, _) -> List.iter pattern ps
      | A.MatchAs (p, _) -> Option.iter pattern p
      | _ -> () in
    let rec patterns (s : A.stmt) =
      (match s.s with
       | A.Match (_, cases) -> List.iter (fun (c : A.match_case) -> pattern c.pattern) cases
       | A.FunctionDef { body; _ } | A.ClassDef { cbody = body; _ } -> List.iter patterns body
       | _ -> ());
      List.iter (List.iter patterns) (Ast_walk.blocks s) in
    List.iter patterns m.body;
    List.iter (fun (s : A.stmt) -> match s.s with
        | A.ClassDef c when not (Hashtbl.mem without (file, c.cname) || Hashtbl.mem names c.cname || List.exists (names_one names) c.bases)
                         && not (Hashtbl.mem matched c.cname) && twin_of ~known:!second c s.sloc <> None ->
          second := c.cname :: !second;
          twins := (file, c.cname, s.sloc.line, List.fold_left (fun n (s : A.stmt) -> max n s.sloc.end_line) s.sloc.line c.cbody) :: !twins;
          if List.exists (fun b -> List.mem (last b) !errors || List.mem (last b) exceptions) c.bases then errors := c.cname :: !errors
        | _ -> ()) m.body
  end;
  let caught = Hashtbl.copy names in
  (* (isinstance(x, C) as it runs: x may be of a class that derives from C elsewhere) *)
  let seconds = Hashtbl.create 8 in
  List.iter (fun n -> Hashtbl.replace seconds n ()) !second;
  let asked (e : A.expr) = match e.desc with
    | A.Call ({ desc = A.Name ("isinstance" | "issubclass"); _ } as f, [ x; t ], []) when names_one seconds t ->
      used := true; derives := true;
      { e with desc = A.Call (f, [ x; call same [ t ] t.loc ], []) }
    | _ -> e in
  List.iter (fun n -> Hashtbl.replace caught n ()) !errors;
  let scope = ref m.body in
  let within body f = let outer = !scope in scope := body; Fun.protect ~finally:(fun () -> scope := outer) f in
  let outside at m =
    if standard m && not (given m) then
      Diag.error at "import of %s: a module that is loaded while the program runs cannot have it yet; the program can give it functions in a module of its own (modules in [exports])" m in
  (* `Items[str]()` of a generic class of the module is `Items()`: without its type parameters, which go below, the class takes no [str] *)
  let generic = Hashtbl.create 4 in
  let rec find (s : A.stmt) =
    (match s.s with
     | A.ClassDef c ->
       if c.ctype_params <> [] || List.exists (fun (b : A.expr) -> match b.desc with
           | A.Subscript (f, _) -> List.mem (last f) [ "Generic"; "Protocol" ] || Hashtbl.mem generic (last f) | _ -> false) c.bases then Hashtbl.replace generic c.cname ();
       List.iter find c.cbody
     | A.FunctionDef f -> List.iter find f.body
     | _ -> ());
    List.iter (List.iter find) (Ast_walk.blocks s) in
  List.iter find m.body;
  List.iter (fun (s : A.stmt) -> List.iter (Hashtbl.remove generic) (Hashtbl.fold (fun n () l -> n :: l) (Ast_walk.assigned_names [ s ]) [])) m.body;
  let m = if Hashtbl.length generic = 0 then m else
      { A.body = List.map (Ctxmgr.map_stmt (fun (e : A.expr) -> match e.desc with
            | A.Subscript ({ desc = A.Name n; _ } as c, _) when Hashtbl.mem generic n -> c
            | _ -> e)) m.body } in
  let bare (a : A.arg) = { a with A.annotation = None } in
  let arguments (a : A.arguments) =
    { a with posonlyargs = List.map bare a.posonlyargs; args = List.map bare a.args; vararg = Option.map bare a.vararg;
             kwonlyargs = List.map bare a.kwonlyargs; kwarg = Option.map bare a.kwarg } in
  (* [fields]: in the body of a class that something reads the hints of *)
  let rec block ~fields body = match List.concat_map (stmt ~fields) body, body with
    | [], s :: _ -> [ { s with A.s = A.Pass } ]
    | ss, _ -> ss
  and stmt ~fields (s : A.stmt) : A.stmt list =
    let at = s.sloc in
    let assign n v = used := true; { s with A.s = A.Assign ([ name n at ], v) } in
    match s.s with
    | A.FunctionDef f ->
      [ { s with s = A.FunctionDef { f with type_params = []; fargs = arguments f.fargs; returns = None; body = within f.body (fun () -> block ~fields:false f.body) } } ]
    | A.ClassDef c ->
      let c = { c with ctype_params = []; cbody = block ~fields:(reads_hints c) c.cbody } in
      if List.exists (names_one names) c.bases then (used := true; derives := true; derived c at)
      else [ { s with s = A.ClassDef c } ]
    | A.AnnAssign (t, a, v, simple) when fields ->
      let class_var = (match a.desc with
          | A.Subscript ({ desc = A.Name "ClassVar" | A.Attribute (_, "ClassVar"); _ }, _) | A.Name "ClassVar" -> true
          | _ -> false) in
      (match v with
       | Some v when class_var -> [ { s with s = A.Assign ([ t ], v) } ]
       | _ ->
         (* (what @dataclass reads of a hint: InitVar and KW_ONLY) *)
         let kept = match a.desc with
           | (A.Name _ | A.Attribute _) when List.mem (last a) [ "KW_ONLY"; "InitVar" ] -> a
           | A.Subscript (b, i) when last b = "InitVar" -> { a with desc = A.Subscript (b, name "Any" i.loc) }
           | _ -> name "Any" a.loc in
         [ { s with s = A.AnnAssign (t, kept, v, simple) } ])
    | A.AnnAssign (t, _, Some v, _) -> [ { s with s = A.Assign ([ t ], v) } ]
    | A.AnnAssign (_, _, None, _) -> []
    | A.If ({ desc = A.Name "TYPE_CHECKING" | A.Attribute (_, "TYPE_CHECKING"); _ }, _, orelse) -> List.concat_map (stmt ~fields) orelse
    | A.Import aliases ->
      let ours, others = List.partition (fun (a : A.alias) -> own a.aname) aliases in
      (if ours = [] then [] else [ { s with s = A.Import ours } ])
      @ List.map (fun (a : A.alias) ->
          outside a.alias_loc a.aname;
          match a.asname with
          | Some n -> assign n (call import_as [ text a.aname a.alias_loc ] at)
          | None -> assign (List.hd (String.split_on_char '.' a.aname)) (call import_ [ text a.aname a.alias_loc ] at)) others
    | A.ImportFrom (Some "contextlib", names, 0) when List.for_all (fun (a : A.alias) -> List.mem a.aname decorators) names -> [ s ]
    | A.ImportFrom (Some from, names, 0) when own from -> [ s ]
    | A.ImportFrom (from, names, level) when not (own (absolute s from level)) ->
      let from = absolute s from level in
      outside s.sloc from;
      (* (from http import client: a package's module) *)
      List.iter (fun (a : A.alias) -> outside a.alias_loc (from ^ "." ^ a.aname)) names;
      if List.exists (fun (a : A.alias) -> a.aname = "*") names then begin
        used := true;
        let one n = { s with A.s = A.If (call star_has [ text from at; text n at ] at, [ assign n (call import_from [ text from at; text n at ] at) ], []) } in
        { s with s = A.Expr (call star [ text from at; text (String.concat " " (taken at)) at ] at) } :: List.map one free
      end
      else List.map (fun (a : A.alias) ->
          assign (Option.value a.asname ~default:a.aname) (call import_from [ text from a.alias_loc; text a.aname a.alias_loc ] at)) names
    | A.Try (b, hs, orelse, finally) when Hashtbl.length caught > 0 ->
      [ Ast_walk.map_blocks (block ~fields:false) { s with s = A.Try (b, handlers ~scope:!scope caught hs, orelse, finally) } ]
    | _ -> [ Ast_walk.map_blocks (block ~fields:false) s ] in
  Hashtbl.reset data_used;
  let body = List.concat_map (fun (s : A.stmt) ->
      match if !second = [] then stmt ~fields:false s else List.map (Ctxmgr.map_stmt asked) (stmt ~fields:false s) with
      | [ { s = A.ClassDef c; _ } as made ] when List.mem c.cname !second ->
        used := true; derives := true;
        { made with s = A.ClassDef (mixin c) } :: Option.value (twin_of ~known:!second c s.sloc) ~default:[]
      | made -> made) m.body in
  let body = Hashtbl.fold (fun n () body -> Implicit_import.add ~m:data n body) data_used body in
  if not !used then { A.body }
  else { A.body = List.fold_left (fun body n -> Implicit_import.add ~m:helper n body) body
             ((if !derives then [ same; above; above_call; derive ] else []) @ (if stars then [ star_has; star ] else []) @ [ import_from; import_as; import_ ]) }
