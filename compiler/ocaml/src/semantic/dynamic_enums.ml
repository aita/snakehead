(* SPDX-License-Identifier: MIT *)
(* Dynamic code (Dynamic): Enums and NamedTuples, rewritten into what the checker and stdlib/ know. *)

open Syntax
module A = Ast
open Dynamic_locals

(* The places of the names that a value in a class body reads in the class's own scope: not those in a function, nor in a
   comprehension but in what its first `for` goes over, which see the module's *)
let rec class_scope (e : A.expr) : A.loc list = match e.desc with
  | A.Name _ -> [ e.loc ]
  | A.Lambda (a, _) -> List.concat_map class_scope (a.defaults @ List.filter_map Fun.id a.kw_defaults)
  | A.ListComp (_, gs) | A.SetComp (_, gs) | A.GeneratorExp (_, gs) | A.DictComp (_, _, gs) -> (match gs with g :: _ -> class_scope g.iter | [] -> [])
  | _ -> List.concat_map class_scope (Ast_walk.children e)

(* The class attributes of a module's classes (class C: x = 1): module variables
   _dyncls_C$_x, assigned after the class, which the VM finds by the object's class and its bases
   (dynamic.inc, class_attr), so that a subclass's own value is read. *)
let class_attr_global cls n = Syntax.Made.name Syntax.Made.class_attr [ cls; n ]

(* The kinds stdlib/_enum.py has *)
let enum_kinds = [ "Enum"; "IntEnum"; "StrEnum"; "Flag"; "IntFlag" ]
(* Those that are of dynamic code in the module being read: a standard module's IntEnum (calendar.Day) is
   an int to typed code, which imports it more often *)
let own_kinds = ref enum_kinds

(* An Enum class whose members are values of the compiler's own (Hir.TEnum), which an Any does not
   hold: those whose values combine, and a standard module's IntEnums *)
let is_enum (c : A.classdef) =
  List.exists (fun (b : A.expr) -> match b.desc with
      | A.Name n | A.Attribute (_, n) -> List.mem n [ "IntEnum"; "StrEnum"; "Flag"; "IntFlag" ] && not (List.mem n !own_kinds)
      | _ -> false) c.bases

(* An Enum of dynamic code is a class like any other, derived from stdlib/_enum.py's Enum, and its
   members are objects of it, held as class attributes, so that a variable, a list or an attribute
   holds one, `is` finds it the same and its methods are the class's:

       class Color(Enum):          class Color(Enum):
           RED = 1                     def low(self): ...
           BLUE = auto()    -->    Color.__members__ = {}
           def low(self): ...      Color.RED = Color._add_(Color.__members__, <member>(Color, "RED", 1))
                                   Color.BLUE = Color._add_(Color.__members__, <member>(Color, "BLUE", Color._auto_(Color.__members__, "BLUE", 1)))

   (each Color.x its module variable, as every class attribute's). <member>(C, ...) makes the
   object, where C(...) looks a member up by its value; so do the runtime's operations on the class
   as a value (for m in C, C["RED"], m in C, len(C)), which read its __members__. An __init__ of the
   class's takes the name and the value before its own parameters. *)
let member_call = "<member>"
let members = "__members__"
let enum_module = "_enum"

(* Whether [c] is an Enum of dynamic code *)
let rec is_enum_class (c : Hir.cls) =
  match c.base with Some b -> is_enum_base b | None -> false

and is_enum_base (b : Hir.cls) = (b.cname = "Enum" && b.cmod = enum_module) || is_enum_class b

(* Whether [c] is one whose members are ints or strs too *)
let rec is_value_enum (c : Hir.cls) =
  match c.base with
  | Some b -> (b.cmod = enum_module && (b.cname = "IntEnum" || b.cname = "StrEnum")) || (b.cmod = "_flags" && b.cname = "IntFlag") || is_value_enum b
  | None -> false

(* Whether [c] is one of dynamic code below [kind], IntEnum or StrEnum *)
let rec is_enum_of kind (c : Hir.cls) =
  match c.base with
  | Some b -> (b.cmod = enum_module && b.cname = kind) || is_enum_of kind b
  | None -> false

(* class P(enum.Flag): a class below the Flag that `from enum import Flag` gives, which is typed code's *)
(* ... and class S(str, Enum), class N(int, Enum): StrEnum's and IntEnum's, whose text is Enum's *)
let of_flags = [ "Flag"; "IntFlag"; "FlagBoundary"; "STRICT"; "CONFORM"; "EJECT"; "KEEP"; "EnumCheck"; "CONTINUOUS"; "NAMED_FLAGS"; "UNIQUE"; "verify"; "show_flag_values" ]   (* stdlib/_flags.py's *)
let mixed_enums : (string, string) Hashtbl.t = Hashtbl.create 4   (* the latter, each with its type. Lifetime: a module's pass *)
let flags_by_name (body : A.stmt list) =
  Hashtbl.reset mixed_enums;
  let enums = List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.ImportFrom (Some "enum", als, 0) -> List.filter_map (fun (a : A.alias) -> if a.aname = "Enum" then Some (Option.value a.asname ~default:"Enum") else None) als
      | _ -> []) body in
  let modules = List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.Import als -> List.filter_map (fun (a : A.alias) -> if a.aname = "enum" then Some (Option.value a.asname ~default:"enum") else None) als
      | _ -> []) body in
  let used = ref [] in
  let hidden k = "_snk_" ^ k in
  let class_ (s : A.stmt) = match s.s with
    | A.ClassDef c ->
      let base (b : A.expr) = match b.desc with
        | A.Attribute ({ desc = A.Name m; _ }, ("Flag" | "IntFlag" as k)) when List.mem m modules ->
          if not (List.mem k !used) then used := k :: !used;
          { b with desc = A.Name (hidden k) }
        | _ -> b in
      let is_enum (b : A.expr) = match b.desc with
        | A.Name n -> List.mem n enums
        | A.Attribute ({ desc = A.Name m; _ }, "Enum") -> List.mem m modules
        | _ -> false in
      (match c.bases with
       | [ { desc = A.Name ("str" | "int" as t); loc }; e ] when is_enum e && not (List.exists (fun s -> Ast_walk.def_name s = Some t) body) ->
         let k = if t = "str" then "StrEnum" else "IntEnum" in
         Hashtbl.replace mixed_enums c.cname t;
         if not (List.mem k !used) then used := k :: !used;
         let at desc = A.mk desc s.sloc in
         let has n = List.exists (fun (b : A.stmt) -> Ast_walk.def_name b = Some n) c.cbody in
         let self = at (A.Name "self") in
         let arg name = { A.name; annotation = None; aloc = s.sloc } in
         let def fname args value = { s with s = A.FunctionDef { A.fname; body = [ { s with s = A.Return (Some value) } ]; decorators = []; returns = None; type_params = []; is_async = false;
             fargs = { A.posonlyargs = []; args = List.map arg args; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } } } in
         let text = at (A.BinOp (at (A.Attribute (at (A.Attribute (self, "__class__")), "__name__")), A.Add, at (A.BinOp (at (A.Constant (A.Str ".")), A.Add, at (A.Attribute (self, "_name_")))))) in
         let more = (if has "__str__" then [] else [ def "__str__" [ "self" ] text ])
                    @ (if has "__format__" then [] else [ def "__format__" [ "self"; "spec" ] (at (A.Call (at (A.Name (Context.Hidden.builtin "format")), [ at (A.Call (at (A.Name (Context.Hidden.builtin "str")), [ self ], [])); at (A.Name "spec") ], []))) ]) in
         { s with s = A.ClassDef { c with bases = [ A.mk (A.Name ("_snk_" ^ k)) loc ]; cbody = c.cbody @ more } }
       | _ -> { s with s = A.ClassDef { c with bases = List.map base c.bases } })
    | _ -> s in
  let body = if modules = [] && enums = [] then body else List.map class_ body in
  let named (e : A.expr) = match e.desc with
    | A.Attribute ({ desc = A.Name m; _ }, k) when List.mem m modules && List.mem k of_flags && !own_kinds == enum_kinds ->
      if not (List.mem k !used) then used := k :: !used;
      { e with desc = A.Name (hidden k) }
    | _ -> e in
  let body = if modules = [] then body else List.map (Ctxmgr.map_stmt named) body in
  List.fold_left (fun body k -> Syntax.Implicit_import.add ~m:"enum" ~as_:(hidden k) k body) body !used

(* The names Enum has in a module, and the module with its imports of Enum made stdlib/_enum.py's;
   `import enum` and enum.Enum as well *)
let enum_imports (body : A.stmt list) =
  let body = flags_by_name body in
  let names = ref [] and modules = ref [] in
  let body = List.concat_map (fun (s : A.stmt) ->
      match s.s with
      | A.ImportFrom (Some "enum", aliases, 0) ->
        List.iter (fun (a : A.alias) -> names := (Option.value a.asname ~default:a.aname, a.aname) :: !names) aliases;
        let whole = !own_kinds == enum_kinds in
        let from m (a : A.alias) =
          if List.mem a.aname of_flags then m = "_flags" && whole
          else if List.mem a.aname !own_kinds || (whole && a.aname = "unique") then m = enum_module
          else if whole && List.mem a.aname [ "member"; "nonmember"; "property" ] then m = ""   (* (read here: enum_class) *)
          else m = "enum" in
        List.filter_map (fun m -> match List.filter (from m) aliases with
            | [] -> None
            | als -> Some { s with s = A.ImportFrom (Some m, als, 0) }) [ "enum"; enum_module; "_flags" ]
      | A.Import aliases when List.exists (fun (a : A.alias) -> a.aname = "enum") aliases ->
        let ours, rest = List.partition (fun (a : A.alias) -> a.aname = "enum") aliases in
        List.iter (fun (a : A.alias) -> modules := Option.value a.asname ~default:"enum" :: !modules) ours;
        (if rest = [] then [] else [ { s with s = A.Import rest } ])
        @ List.map (fun (a : A.alias) -> { s with s = A.Import [ { a with aname = enum_module; asname = Some (Option.value a.asname ~default:"enum") } ] }) ours
      | _ -> [ s ]) body in
  (!names, !modules, body)

(* A NamedTuple of dynamic code is an object as any of its classes', which the runtimes know for a tuple. What
   its class has beside them in CPython is written into it here:

       class P(NamedTuple):             class P(NamedTuple):
           x: int                 -->       x: int
           y: list = []                     y: list = []
                                            _fields = ("x", "y")
                                            @classmethod
                                            def _make(cls, iterable): ...    # cls( *iterable )
                                            def __repr__(self): return type(self).__name__ + f"(x={self.x!r}, y={self.y!r})"

   (the __repr__ where a field may be anything, whose text the generated one has not), and what
   `P = namedtuple("P", "x y")` binds is such a class statement ([made_tuple]) in its place. *)
let made_base = "<namedtuple>"   (* its base, until [named_tuples] *)

let keywords = String.split_on_char ' '
    "False None True and as assert async await break class continue def del elif else except finally for from global if import in is lambda nonlocal not or pass raise return try while with yield"

(* The class statement for P = namedtuple("P", fields), where [callee] is that function *)
let made_tuple callee (s : A.stmt) : A.stmt option =
  match s.s with
  | A.Assign ([ { desc = A.Name target; loc } ], { desc = A.Call (f, args, kws); _ }) when callee f -> (
    let bad l = Syntax.Diag.error l "namedtuple() takes the name it is assigned to and its fields' names, both written here, and defaults=" in
    match args with
    | { desc = A.Constant (A.Str n); loc = nl } :: fields :: [] ->
      if n <> target then Syntax.Diag.error nl "namedtuple(%S, ...) assigned to %s: another name than its own is not supported yet" n target;
      let str (e : A.expr) = match e.desc with A.Constant (A.Str s) -> s | _ -> bad e.loc in
      let names = match fields.desc with
        | A.Constant (A.Str s) -> String.split_on_char ' ' (String.map (function ',' | '\t' | '\n' -> ' ' | c -> c) s) |> List.filter (( <> ) "")
        | A.List xs | A.Tuple xs -> List.map str xs
        | _ -> bad fields.loc in
      let defaults = match kws with
        | [] -> []
        | [ { arg = Some "defaults"; value = { desc = A.List xs | A.Tuple xs; _ }; _ } ] -> xs
        | k :: _ -> bad k.kloc in
      let skip = List.length names - List.length defaults in
      List.iteri (fun i n ->
          if List.exists (( = ) n) (List.filteri (fun j _ -> j < i) names) then
            Syntax.Diag.error fields.loc "Encountered duplicate field name: '%s' (CPython raises ValueError)" n;
          if List.mem n keywords then Syntax.Diag.error fields.loc "Type names and field names cannot be a keyword: '%s' (CPython raises ValueError)" n) names;
      if skip < 0 then Syntax.Diag.error loc "Got more default values than field names (CPython raises TypeError)";
      let body = List.mapi (fun i n ->
          { s with A.s = A.AnnAssign (A.mk (A.Name n) loc, any_ann loc, (if i >= skip then Some (List.nth defaults (i - skip)) else None), true) }) names in
      Some { s with s = A.ClassDef { A.cname = target; bases = [ A.mk (A.Name made_base) loc ]; keywords = []; cdecorators = []; ctype_params = [];
                                     cbody = if body = [] then [ { s with s = A.Pass } ] else body } }
    | _ -> bad loc)
  | _ -> None

let is_namedtuple_call ?(names = [ "namedtuple" ]) (f : A.expr) = match f.desc with
  | A.Name n -> List.mem n names
  | A.Attribute ({ desc = A.Name ("collections" | "_dyn_collections"); _ }, "namedtuple") -> true
  | _ -> false

(* What [named_tuples] adds to the class [c] of these fields, each with its hint *)
let tuple_members (c : A.classdef) (fields : (string * A.expr) list) loc : A.stmt list =
  let mk d = A.mk d loc and st d = { A.s = d; sloc = loc } in
  let name n = mk (A.Name n) and str s = mk (A.Constant (A.Str s)) in
  let arg n = { A.name = n; annotation = None; aloc = loc } in
  let def fname args body decorators =
    st (A.FunctionDef { A.fname; decorators; returns = None; type_params = []; is_async = false; body;
                        fargs = { A.posonlyargs = []; args = List.map arg args; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } }) in
  let plain (a : A.expr) = match a.desc with A.Name ("int" | "float" | "str" | "bool" | "bytes") -> true | _ -> false in
  let written = List.exists (fun (b : A.stmt) -> match b.s with A.FunctionDef { fname = "__repr__"; _ } -> true | _ -> false) c.cbody in
  let repr () =
    let field i (n, _) =
      let text = str ((if i = 0 then "(" else ", ") ^ n ^ "=") in
      [ text; mk (A.Call (name "repr", [ mk (A.Attribute (name "self", n)) ], [])) ] in
    let parts = List.concat (List.mapi field fields) @ [ str (if fields = [] then "()" else ")") ] in
    let cls = mk (A.Attribute (mk (A.Call (name "type", [ name "self" ], [])), "__name__")) in
    def "__repr__" [ "self" ] [ st (A.Return (Some (List.fold_left (fun a b -> mk (A.BinOp (a, A.Add, b))) cls parts))) ] [] in
  st (A.Assign ([ name "_fields" ], mk (A.Tuple (List.map (fun (n, _) -> str n) fields))))
  :: def "_make" [ "cls"; "iterable" ]
       [ st (A.Assign ([ name "made" ], name "cls")); st (A.Return (Some (mk (A.Call (name "made", [ mk (A.Starred (name "iterable")) ], []))))) ] [ name "classmethod" ]
  :: (if written || List.for_all (fun (_, a) -> plain a) fields then [] else [ repr () ])

(* The type that the flow of types has for a field of the namedtuple() whose statement is at a place of a module, by its path (Flow) *)
let field_type : (string -> A.loc -> string -> string option) ref = ref (fun _ _ _ -> None)

(* The module with its NamedTuples so, and whether a namedtuple() call is among them. [alone]: the fields and no more, for the solver, which knows
   what a NamedTuple has beside them *)
let named_tuples ?(alone = false) (body : A.stmt list) =
  let makers = ref [] and any = ref false and bases = ref [] in
  let body = List.map (fun (s : A.stmt) ->
      match s.s with
      | A.ImportFrom (Some "typing", aliases, 0) ->
        if List.exists (fun (a : A.alias) -> a.aname = "NamedTuple") aliases then bases := [ "NamedTuple" ];
        s
      | A.ImportFrom (Some "collections", aliases, 0) when List.exists (fun (a : A.alias) -> a.aname = "namedtuple") aliases ->
        let ours, rest = List.partition (fun (a : A.alias) -> a.aname = "namedtuple") aliases in
        List.iter (fun (a : A.alias) -> makers := Option.value a.asname ~default:a.aname :: !makers) ours;
        { s with s = (if rest = [] then A.Pass else A.ImportFrom (Some "collections", rest, 0)) }
      | _ -> s) body in
  let body = List.map (fun s ->
      let callee = is_namedtuple_call ~names:!makers in
      let s = match s.A.s with
        (* class P(namedtuple("P", "x y")): the fields and its own body in one class *)
        | A.ClassDef ({ bases = [ { desc = A.Call (f, _ :: args, kws); loc } ]; _ } as c) when callee f ->
          let call = A.mk (A.Call (f, A.mk (A.Constant (A.Str c.cname)) loc :: args, kws)) loc in
          (match made_tuple callee { s with s = A.Assign ([ A.mk (A.Name c.cname) loc ], call) } with
           | Some { s = A.ClassDef made; _ } ->
             let no_slots (b : A.stmt) = match b.s with
               | A.Assign ([ { desc = A.Name "__slots__"; _ } ], { desc = A.Tuple [] | A.List []; _ }) | A.Pass -> false | _ -> true in
             let fields = List.mapi (fun i (b : A.stmt) -> { b with sloc = { b.sloc with col = b.sloc.col + i + 1 } }) (List.filter no_slots made.cbody) in
             { s with s = A.ClassDef { c with bases = made.bases; cbody = (match List.filter no_slots c.cbody with
                 | [] when fields = [] -> made.cbody
                 | ({ s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as doc) :: body -> doc :: fields @ body
                 | body -> fields @ body) } }
           | _ -> s)
        | _ -> Option.value (made_tuple callee s) ~default:s in
      match s.A.s with
      | A.ClassDef ({ bases = [ ({ desc = A.Name n; loc } as b) ]; _ } as c) when n = made_base || List.mem n !bases ->
        if n = made_base then any := true;
        let c = if n <> made_base || alone then c else { c with cbody = List.map (fun (b : A.stmt) -> match b.s with
            | A.AnnAssign (({ desc = A.Name f; _ } as t), ({ desc = A.Name "Any"; _ } as a), v, simple) ->
              (match !field_type !path s.sloc f with
               | Some hint -> { b with s = A.AnnAssign (t, Ast_walk.parse_string_annotation a.loc hint, v, simple) }
               | None -> b)
            | _ -> b) c.cbody } in
        let fields = List.filter_map (fun (b : A.stmt) -> match b.s with
            | A.AnnAssign ({ desc = A.Name n; loc }, a, _, _) ->
              if n.[0] = '_' then Syntax.Diag.error loc "Field names cannot start with an underscore: '%s' (CPython raises ValueError)" n;
              Some (n, a)
            | _ -> None) c.cbody in
        { s with s = A.ClassDef { c with bases = [ { b with desc = A.Name "NamedTuple" } ]; cbody = (if alone then c.cbody else c.cbody @ tuple_members c fields loc) } }
      | _ -> s) body in
  (body, !any)

(* What a class derived from an Enum may not define, which would change how its members are made *)
let enum_hooks = [ "__init_subclass__"; "__set_name__" ]

(* the classes [enums] has rewritten, by their file: another whose base is an Enum has it from
   another module, where [enums] does not see what it is *)
let flag_enums : (string * string, unit) Hashtbl.t = Hashtbl.create 8   (* those that are Flags *)
let enum_values : (string * string, [ `Int | `Float | `Str ]) Hashtbl.t = Hashtbl.create 8   (* what their members' values are (Enum_twins.value_kind) *)
let own_enums : (string * string, (string * string) list) Hashtbl.t = Hashtbl.create 8   (* with their members' names, each with the one it is an alias of (or its own) *)

(* The same by module and class, where the program was read from a HIR (Hirjson.Read): no pass of this module ran then *)
let read_enums : (string * string, (string * string) list) Hashtbl.t = Hashtbl.create 8

(* The members' names of [c], an Enum of dynamic code *)
let enum_members (c : Hir.cls) =
  if not (is_enum_class c) then None
  else if Hashtbl.mem read_enums (c.cmod, c.cname) then Hashtbl.find_opt read_enums (c.cmod, c.cname)
  else Option.bind (Hashtbl.find_opt Hir.mod_files c.cmod) (fun file -> Hashtbl.find_opt own_enums (file, c.cname))

(* Whether [c] is a Flag of dynamic code: a value of it may be no member's *)
let rec is_flag_class (c : Hir.cls) =
  match c.base with Some b -> (b.cmod = "_flags" && (b.cname = "Flag" || b.cname = "IntFlag")) || is_flag_class b | None -> false

(* Whether an Enum of dynamic code has a __new__ or an __init__ of the program's ([enum_class]) *)
let rec has_new (c : Hir.cls) =
  List.exists (fun (m : Hir.meth) -> (String.starts_with ~prefix:"_new_" m.mname || String.starts_with ~prefix:"_init_" m.mname) && not (String.ends_with ~suffix:"_" m.mname)) c.methods
  || (match c.base with Some b -> has_new b | None -> false)

(* Each member with the first of the same value, which it is another name of; a value that is no
   constant is taken for one of its own *)
let canonical (members : (string * A.expr) list) =
  let seen = ref [] in
  let rec value (v : A.expr) = match v.desc with
    | A.Name n -> List.assoc_opt n !seen
    | A.Constant (A.Bool b) -> Some (if b then "1" else "0")
    | A.Constant (A.Int s) -> Some s
    | A.Constant (A.Str s) -> Some ("s" ^ s)
    | A.Tuple xs ->
      let vs = List.map value xs in
      if List.mem None vs then None else Some (Printf.sprintf "(%s)" (String.concat "," (List.map (fun v -> String.escaped (Printf.sprintf "%S" (Option.get v))) vs)))
    | _ -> None in
  List.fold_left (fun acc (n, v) ->
      let v = Option.value (value v) ~default:("own " ^ n) in
      let first = Option.value (List.find_map (fun (m, w) -> if w = v then Some m else None) (List.rev !seen)) ~default:n in
      seen := (n, v) :: !seen;
      (n, first) :: acc) [] members |> List.rev

(* The class statement for E = Enum("E", names), where [base] says whether the function called is an Enum without
   members: names a str of them, a list or a tuple of them, of (name, value) pairs, or a dict. A name without a value has
   what auto() gives, the first `start`: made_auto(start). *)
let made_auto = "<auto>"
let made_enum base (s : A.stmt) : A.stmt =
  match s.s with
  | A.Assign ([ { desc = A.Name target; loc } ], { desc = A.Call (f, (({ desc = A.Constant (A.Str n); loc = nl } :: more) as args), kws); _ })
    when (List.length args > 1 || kws <> []) && base f ->
    let bad l = Syntax.Diag.error l "an Enum made by a call takes the name it is assigned to and its members' names, both written here, and start=" in
    if n <> target then Syntax.Diag.error nl "Enum(%S, ...) assigned to %s: another name than its own is not supported yet" n target;
    let start = ref (A.mk (A.Constant (A.Int "1")) loc) and named = ref None in
    List.iter (fun (k : A.keyword) -> match k.arg, k.value.desc with
        | Some "start", A.Constant (A.Int _) -> start := k.value
        | Some "names", _ when more = [] -> named := Some k.value
        | _ -> bad k.kloc) kws;
    let names = match more, !named with
      | [ x ], None | [], Some x -> x
      | _ -> bad loc in
    let str (e : A.expr) = match e.desc with A.Constant (A.Str s) -> (s, e.loc) | _ -> bad e.loc in
    let auto l = A.mk (A.Call (A.mk (A.Name made_auto) l, [ !start ], [])) l in
    (* (read in the module, where the class body's names are its members: so a literal) *)
    let rec literal (v : A.expr) = match v.desc with
      | A.Constant _ -> true
      | A.UnaryOp (_, x) -> literal x
      | A.Tuple xs | A.List xs -> List.for_all literal xs
      | _ -> false in
    let given (k, (v : A.expr)) = if literal v then (str k, v) else bad v.loc in
    let alone e = let n, l = str e in ((n, l), auto l) in
    let members = match names.desc with
      | A.Constant (A.Str s) ->
        String.map (function ',' | '\t' | '\n' -> ' ' | c -> c) s |> String.split_on_char ' ' |> List.filter (( <> ) "")
        |> List.map (fun n -> ((n, names.loc), auto names.loc))
      | A.List (({ desc = A.List _ | A.Tuple _; _ } :: _) as xs) | A.Tuple (({ desc = A.List _ | A.Tuple _; _ } :: _) as xs) ->
        List.map (fun (x : A.expr) -> match x.desc with A.List [ k; v ] | A.Tuple [ k; v ] -> given (k, v) | _ -> bad x.loc) xs
      | A.List xs | A.Tuple xs -> List.map alone xs
      | A.Dict (ks, vs) when List.for_all Option.is_some ks -> List.map2 (fun k v -> given (Option.get k, v)) ks vs
      | _ -> bad names.loc in
    let is_name n =
      n <> "" && n <> "mro" && not (n.[0] >= '0' && n.[0] <= '9') && not (String.starts_with ~prefix:"__" n) && not (n.[0] = '_' && n.[String.length n - 1] = '_')
      && String.for_all (function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | c -> Char.code c >= 128) n in
    let body = List.map (fun ((n, l), v) ->
        if not (is_name n) then Syntax.Diag.error l "%S as an Enum's member is not supported" n;
        { A.s = A.Assign ([ A.mk (A.Name n) l ], v); sloc = l }) members in
    { s with s = A.ClassDef { A.cname = target; bases = [ f ]; keywords = []; cdecorators = []; ctype_params = [];
                              cbody = if body = [] then [ { s with s = A.Pass } ] else body } }
  | _ -> s

let word s = String.map (fun c -> match c with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' -> c | _ -> '_') s

(* What is known of an Enum class that the module has made so far, for those below it: its root's name in stdlib/_enum.py or
   stdlib/_flags.py; the type that class C(str, Enum) names; the class above that has the __new__, and the __init__, as a method of another name; whether its
   auto() is a _generate_next_value_ of the program's *)
type enum_info = { root : string; mixed : string option; new_of : string option; init_of : string option; next : bool }

let is_flags root = root = "Flag" || root = "IntFlag"

(* The statements of an Enum's class, [i] what the ones above it say. A member is made of the value v written for it so:

       C.RED = C._add_(C.__members__, <member>(C, "RED", v))              the plain one
       C.RED = C._add_(..., C._made_("RED", v, C._new_C, C._init_C))      one with a __new__, a class method then, or an __init__

   and of a Flag with _add_flag_, which has C._flags_ too. The values as they are written stand in C._raw_, where auto() or
   another member's value reads them; _as_ gives an int's or a str's member the value of that type. *)
let enum_class ~info_of ~functions ~of_enum (s : A.stmt) (c : A.classdef) (i : enum_info) : enum_info * A.stmt list =
  let error = Syntax.Diag.error in
  let mk d l = A.mk d l in
  let str l x = mk (A.Constant (A.Str x)) l and int l n = mk (A.Constant (A.Int (string_of_int n))) l in
  let var n l = mk (A.Name (class_attr_global c.cname n)) l in
  let assign n l v = { A.s = A.Assign ([ var n l ], v); sloc = l } in
  let hook n l args = mk (A.Call (mk (A.Attribute (mk (A.Name c.cname) l, n)) l, args, [])) l in
  let boundary = List.find_map (fun (k : A.keyword) -> if k.arg = Some "boundary" then Some k.value else None) c.keywords in
  if boundary <> None && not (is_flags i.root) then error s.sloc "boundary= of an Enum that is no Flag is not supported";
  let keywords = List.filter (fun (k : A.keyword) -> k.arg <> Some "boundary") c.keywords in
  (* (a decorated method's: decorated_methods) *)
  let rec is_method (v : A.expr) = match v.desc with
    | A.Lambda _ -> true
    | A.Name n -> List.mem n functions
    | A.Call ({ desc = A.Name n; _ }, [], []) -> String.starts_with ~prefix:"_snk_function_" n
    | A.Call ({ desc = A.Name ("property" | "staticmethod" | "classmethod"); _ }, _, _) -> true
    | A.Call (f, [ x ], []) when of_enum f <> Some "member" && of_enum f <> Some "nonmember" -> (match f.desc with A.Name _ | A.Attribute _ | A.Call _ -> is_made x | _ -> false)
    | _ -> false
  and is_made (v : A.expr) = match v.desc with
    | A.Call ({ desc = A.Name n; _ }, [], []) -> String.starts_with ~prefix:"_snk_function_" n
    | A.Call (_, [ x ], []) -> is_made x
    | _ -> false in
  (* (not _sunder_, __dunder__ and what the class makes private: `__x`) *)
  let is_member n =
    let l = String.length n in
    not ((l > 2 && n.[0] = '_' && n.[l - 1] = '_') || String.starts_with ~prefix:"__" n || String.starts_with ~prefix:("_" ^ c.cname ^ "__") n) in
  let ignored = List.concat_map (fun (b : A.stmt) -> match b.s with
      | A.Assign ([ { desc = A.Name "_ignore_"; _ } ], v) -> (match v.desc with
          | A.Constant (A.Str x) -> List.filter (( <> ) "") (String.split_on_char ' ' (String.map (fun ch -> if ch = ',' then ' ' else ch) x))
          | A.List xs | A.Tuple xs -> List.map (fun (x : A.expr) -> match x.desc with A.Constant (A.Str x) -> x | _ -> error x.loc "_ignore_ takes the names, written out") xs
          | _ -> error v.loc "_ignore_ takes the names, written out")
      | _ -> []) c.cbody in
  let new_name = "_new_" ^ word c.cname and init_name = "_init_" ^ word c.cname in
  let has n = List.exists (fun (b : A.stmt) -> Ast_walk.def_name b = Some n) c.cbody in
  (* the class's body in its order: a member, an attribute that is none, what stays in the class *)
  let made = ref [] and order = ref None and stays = ref [] in   (* made: `Member (n, v, l) | `Attr (n, v, l), the last first *)
  let member n v l =
    if List.mem n ignored then made := `Ignored (n, v, l) :: !made
    else match (v : A.expr).desc with
      | A.Call (f, [ x ], []) when of_enum f = Some "nonmember" -> made := `Attr (n, x, l) :: !made
      | A.Call (f, [ x ], []) when of_enum f = Some "member" ->
        if is_made x then error l "a method as an Enum's member (%s) is not supported yet" n;
        made := `Member (n, x, l) :: !made
      (* (a function is a method, as CPython sees by its __get__) *)
      | A.Name x when not (List.exists (function `Member (m, _, _) | `Attr (m, _, _) | `Ignored (m, _, _) -> m = x) !made) -> made := `Member (n, hook "_checked_" l [ v ], l) :: !made
      | A.Attribute _ -> made := `Member (n, hook "_checked_" l [ v ], l) :: !made
      | _ -> made := `Member (n, v, l) :: !made in
  let is_known n = List.exists (function `Member (m, _, _) | `Attr (m, _, _) | `Ignored (m, _, _) -> m = n) !made in
  let reads (v : A.expr) =
    let own = class_scope v in
    Ast_walk.exists_expr (fun (e : A.expr) -> match e.desc with A.Name x -> List.mem e.loc own && is_known x | _ -> false) v in
  let stay b = stays := b :: !stays in
  let several = ref 0 in
  List.iter (fun (b : A.stmt) ->
      match b.s with
      | A.Assign ([ { desc = A.Name "_ignore_"; _ } ], _) -> ()
      | (A.Assign ([ { desc = A.Name n; _ } ], v) | A.AnnAssign ({ desc = A.Name n; _ }, _, Some v, _)) when is_member n && not (is_method v) -> member n v b.sloc
      | A.Assign ([ { desc = A.Name "_order_"; _ } ], v) -> order := Some v
      | A.Assign ([ { desc = A.Name n; _ } ], _) when String.starts_with ~prefix:"_" n && String.ends_with ~suffix:"_" n && not (String.starts_with ~prefix:"__" n) ->
        error b.sloc "%s in an Enum is not supported yet" n
      | A.Assign ([ { desc = A.Name n; _ } ], v) when reads v -> made := `Attr (n, v, b.sloc) :: !made
      (* A = B = 1; A, B = 1, 2; A, B = range(2) *)
      | A.Assign (ts, v) when List.length ts > 1 || (match ts with [ { desc = A.Name _; _ } ] -> false | _ -> true) ->
        let first = ref None in
        List.iteri (fun k (t : A.expr) ->
            let at n = { b.sloc with A.col = b.sloc.col + k + n } in
            let v = match !first with Some n -> mk (A.Name n) (at 0) | None -> v in
            let name (t : A.expr) = match t.desc with
              | A.Name n when is_member n -> n
              | _ -> error t.loc "an Enum's member is given its value as NAME = value" in
            match t.desc with
            | A.Name _ ->
              let n = name t in
              if !first = None then first := Some n;
              member n v (at 0)
            | A.Tuple ts | A.List ts ->
              let names = List.map name ts in
              (match v.desc with
               | A.Tuple vs | A.List vs when List.length vs = List.length ts && not (List.exists (fun (v : A.expr) -> match v.desc with A.Starred _ -> true | _ -> false) vs)
                                             && List.length (List.filter (fun t -> match t.A.desc with A.Tuple _ | A.List _ -> true | _ -> false) ts) = 0 && !first = None ->
                 List.iteri (fun j (n, v) -> member n v (at j)) (List.combine names vs)
               | _ ->
                 incr several;
                 let whole = Printf.sprintf "_snk_several%d" !several in
                 made := `Ignored (whole, hook "_items_" (at 0) [ v; int (at 0) (List.length names) ], at 0) :: !made;
                 List.iteri (fun j n -> member n (mk (A.Subscript (mk (A.Name whole) (at j), int (at j) j)) (at j)) (at j)) names)
            | _ -> ignore (name t)) ts
      | A.FunctionDef f when List.mem f.fname enum_hooks -> error b.sloc "%s in an Enum is not supported yet" f.fname
      | A.FunctionDef ({ fname = "_generate_next_value_"; _ } as f) ->
        if List.exists (function `Member _ -> true | _ -> false) !made then error b.sloc "_generate_next_value_ must be defined before members (CPython raises TypeError)";
        stay { b with s = A.FunctionDef { f with decorators = (if f.decorators = [] then [ mk (A.Name "staticmethod") { b.sloc with end_line = b.sloc.line; end_col = b.sloc.col } ] else f.decorators) } }
      | A.FunctionDef ({ fname = "__new__"; fargs; _ } as f) ->
        let cls = match fargs.posonlyargs @ fargs.args with a :: _ -> a.name | [] -> error b.sloc "__new__ takes cls" in
        let blank (e : A.expr) = match e.desc with
          | A.Call (({ desc = A.Attribute (o, "__new__"); _ } as g), { desc = A.Name k; _ } :: args, kws) when k = cls ->
            let as_ n = { e with desc = A.Call ({ g with desc = A.Attribute ({ o with desc = A.Name cls }, n) }, args, kws) } in
            (match o.desc with
             | A.Call ({ desc = A.Name "super"; _ }, _, _) -> (match i.new_of with
                | Some b -> as_ ("_new_" ^ word b)
                | None -> error e.loc "super().__new__() is Enum's own, which looks a member up (CPython raises an error here): make the object with %s.__new__(cls%s)"
                            (match i.root with "StrEnum" -> "str" | "IntEnum" | "IntFlag" -> "int" | _ -> "object") (match i.root with "Enum" | "Flag" -> "" | _ -> ", value"))
             | A.Name b when (match info_of b with Some { new_of = Some _; _ } -> true | _ -> false) ->
               as_ ("_new_" ^ word (Option.get (Option.get (info_of b)).new_of))
             | A.Name ("object" | "int" | "str") -> as_ "_blank_"
             | _ -> e)
          | _ -> e in
        let b = Ctxmgr.map_stmt blank b in
        Ctxmgr.name_source new_name b.sloc.line "__new__";
        let f = match b.s with A.FunctionDef f -> f | _ -> f in
        let deco = mk (A.Name "classmethod") { b.sloc with end_line = b.sloc.line; end_col = b.sloc.col } in
        stay { b with s = A.FunctionDef { f with fname = new_name; decorators = [ deco ] } }
      | A.FunctionDef { fname = "__init__"; fargs; _ } ->
        let self = match fargs.posonlyargs @ fargs.args with a :: _ -> a.name | [] -> error b.sloc "__init__ takes self" in
        let up (e : A.expr) = match e.desc with
          | A.Call (({ desc = A.Attribute (({ desc = A.Call ({ desc = A.Name "super"; _ }, _, _); _ } as o), "__init__"); _ } as g), args, kws) ->
            (match i.init_of with
             | Some b -> { e with desc = A.Call ({ g with desc = A.Attribute ({ o with desc = A.Name self }, "_init_" ^ word b) }, args, kws) }
             | None -> { e with desc = A.Constant A.None_ })   (* (Enum's own does nothing) *)
          | A.Call (({ desc = A.Attribute (({ desc = A.Name k; _ } as o), "__init__"); _ } as g), args, kws) ->
            (match info_of k with
             | Some { init_of = Some b; _ } -> { e with desc = A.Call ({ g with desc = A.Attribute (o, "_init_" ^ word b) }, args, kws) }
             | _ -> e)
          | _ -> e in
        let b = Ctxmgr.map_stmt up b in
        Ctxmgr.name_source init_name b.sloc.line "__init__";
        stay (match b.s with A.FunctionDef f -> { b with s = A.FunctionDef { f with fname = init_name } } | _ -> b)
      | A.FunctionDef f ->
        (* (enum.property: what it does beside the built-in one is for a member of its name) *)
        stay { b with s = A.FunctionDef { f with decorators = List.map (fun d -> if of_enum d = Some "property" then { d with A.desc = A.Name "property" } else d) f.decorators } }
      | _ -> stay b) c.cbody;
  let i = { i with new_of = (if has "__new__" then Some c.cname else i.new_of);
                   init_of = (if has "__init__" then Some c.cname else i.init_of);
                   next = i.next || has "_generate_next_value_" } in
  let made = List.rev !made and rest = List.rev !stays in
  let members_ = List.filter_map (function `Member m -> Some m | _ -> None) made in
  (* the value that the type makes of [v], where that needs no call *)
  let typed (v : A.expr) = match i.mixed, v.desc with
    | Some "str", A.Constant (A.Int n) -> (match int_of_string_opt n with Some n -> Some { v with desc = A.Constant (A.Str (string_of_int n)) } | None -> None)
    | Some "str", A.Constant (A.Bool b) -> Some { v with desc = A.Constant (A.Str (if b then "True" else "False")) }
    | _, A.Constant (A.Str _) when i.root = "StrEnum" -> Some v
    | _, A.Constant (A.Int _) when i.root = "IntEnum" || is_flags i.root -> Some v
    | _, A.UnaryOp (A.USub, { desc = A.Constant (A.Int _); _ }) when i.root = "IntEnum" || is_flags i.root -> Some v
    | _ when i.root = "Enum" || i.root = "Flag" -> Some v
    | _ -> None in
  Hashtbl.replace own_enums (!Syntax.Diag.file, c.cname) (canonical (List.map (fun (n, v, _) -> (n, Option.value (typed v) ~default:v)) members_));
  if is_flags i.root then Hashtbl.replace flag_enums (!Syntax.Diag.file, c.cname) ();
  let is_auto (e : A.expr) = match e.desc with
    | A.Call (f, [], []) -> of_enum f = Some "auto"
    | A.Call ({ desc = A.Name m; _ }, [ _ ], []) -> m = made_auto
    | _ -> false in
  let names = List.map (fun (n, _, _) -> n) members_ in
  let uses_raw = List.exists (function
      | `Member (_, v, _) | `Attr (_, v, _) | `Ignored (_, v, _) ->
        let own = class_scope v in
        Ast_walk.exists_expr (fun (e : A.expr) -> is_auto e || (match e.desc with A.Name x -> List.mem x names && List.mem e.loc own | _ -> false)) v) made in
  let attrs = List.filter_map (fun (b : A.stmt) -> match b.s with A.Assign ([ { desc = A.Name n; _ } ], _) | A.AnnAssign ({ desc = A.Name n; _ }, _, Some _, _) -> Some n | _ -> None) rest in
  let given = ref [] and count = ref 0 in   (* the names so far, each with what reads its value *)
  let one x =
    let n, v, l = match x with `Member m | `Attr m | `Ignored m -> m in
    let raw k at = mk (A.Subscript (var "_raw_" at, int at k)) at in
    let own = class_scope v in
    let v = Ctxmgr.map_expr (fun (e : A.expr) -> match e.desc with
        | A.Name x when List.mem e.loc own && List.mem_assoc x !given -> (List.assoc x !given) e.loc
        | A.Name x when List.mem e.loc own && List.mem x attrs -> var x e.loc
        | _ when is_auto e ->
          let start = match e.desc with A.Call (_, [ start ], []) -> start | _ -> int e.loc 1 in
          if i.next then hook "_generate_next_value_" e.loc [ str e.loc n; start; int e.loc !count; mk (A.Call (mk (A.Name (Context.Hidden.builtin "list")) e.loc, [ var "_raw_" e.loc ], [])) e.loc ]
          else hook (if i.mixed <> None then "_count_" else "_auto_") e.loc [ var "_raw_" e.loc; str e.loc n; start ]
        | _ -> e) v in
    match x with
    | `Attr _ -> given := (n, var n) :: !given; [ assign n l v ]
    | `Ignored _ -> let n' = "_snk_ignored_" ^ n in given := (n, var n') :: !given; [ assign n' l v ]
    | `Member _ ->
      if n = "mro" then error l "invalid enum member name(s) 'mro' (CPython raises ValueError)";
      if n = "name" || n = "value" then error l "an Enum's member called %s is not supported in dynamic code yet" n;
      if List.mem_assoc n !given then error l "'%s' already defined as a member of %s (CPython raises TypeError)" n c.cname;
      let k = !count in
      incr count;
      given := (n, raw k) :: !given;
      (* (the member is an object of the class, which nothing else gives the variable: _add_ gives an Any) *)
      let to_member v = if uses_raw || i.new_of <> None || i.init_of <> None then assign n l v
        else { A.s = A.AnnAssign (var n l, mk (A.Name c.cname) l, Some v, true); sloc = l } in
      let add made = to_member (hook (if is_flags i.root then "_add_flag_" else "_add_") l ([ var members l ] @ (if is_flags i.root then [ var "_flags_" l ] else []) @ [ made ])) in
      let own = i.new_of <> None || i.init_of <> None in
      let held = if uses_raw then var n l else v in
      let first = if not uses_raw then [] else
          [ assign n l v; { A.s = A.Expr (mk (A.Call (mk (A.Attribute (var "_raw_" l, "append")) l, [ held ], [])) l); sloc = l } ] in
      let of_type () = match typed v with
        | None -> hook (if i.mixed <> None then "_as_any_" else "_as_") l [ held ]
        | Some _ when uses_raw && (i.root = "Enum" || i.root = "Flag") -> held
        | Some v -> v in
      let method_ prefix cls = mk (A.Attribute (mk (A.Name c.cname) l, prefix ^ (match cls with Some b -> word b | None -> "plain_"))) l in
      first
      @ [ add (if own then hook "_made_" l [ str l n; held; method_ "_new_" i.new_of; method_ "_init_" i.init_of ]
               else mk (A.Call (mk (A.Name member_call) l, [ mk (A.Name c.cname) l; str l n; of_type () ], [])) l) ] in
  let checks, decorators = List.partition (fun (d : A.expr) -> match of_enum (match d.desc with A.Call (f, _, _) -> f | _ -> d) with Some ("unique" | "verify") -> true | _ -> false) c.cdecorators in
  let after = List.concat_map one made in
  let ended = { s.sloc with A.line = s.sloc.end_line; col = s.sloc.end_col } in
  let order_at = { s.sloc with A.col = s.sloc.col + 1 } in   (* (reported at the class statement, as CPython does) *)
  let last (d : A.expr) = { d.loc with A.line = s.sloc.end_line; col = s.sloc.end_col + 1 } in   (* (where the class has its name) *)
  (i,
   { s with s = A.ClassDef { c with keywords; cdecorators = decorators; cbody = (if rest = [] then [ { A.s = A.Pass; sloc = s.sloc } ] else rest) } }
   :: assign members s.sloc (mk (A.Dict ([], [])) s.sloc)
   :: (if uses_raw then [ assign "_raw_" s.sloc (mk (A.List []) s.sloc) ] else [])
   @ (if is_flags i.root then
        [ assign "_flags_" ended (hook "_new_flags_" ended
                                     [ (match boundary, c.bases with
                                          | Some b, _ -> b
                                          | None, [ { desc = A.Name b; _ } ] when info_of b <> None ->
                                            mk (A.Attribute (mk (A.Name (class_attr_global b "_flags_")) ended, "boundary")) ended
                                          | _ -> mk (A.Constant A.None_) ended) ]) ]
      else [])
   @ after
   @ (if is_flags i.root && members_ <> [] then [ { A.s = A.Expr (hook "_all_made_" ended [ var members ended; var "_flags_" ended ]); sloc = ended } ] else [])
   @ (match !order with
       | None -> []
       | Some v -> [ { A.s = A.Expr (hook "_in_order_" order_at [ var members order_at; v ]); sloc = order_at } ])
   @ List.rev_map (fun d -> { A.s = A.Expr (mk (A.Call (d, [ mk (A.Name c.cname) (last d) ], [])) d.loc); sloc = last d }) checks)

let enums (body : A.stmt list) =
  let names, modules, body = enum_imports body in
  if names = [] && modules = [] then body
  else begin
    let known : (string, enum_info) Hashtbl.t = Hashtbl.create 4 in   (* the Enum classes so far *)
    let has_members = Hashtbl.create 4 in
    let root k = { root = k; mixed = None; new_of = None; init_of = None; next = false } in
    let of_enum (e : A.expr) = match e.desc with
      | A.Name n -> List.assoc_opt n names
      | A.Attribute ({ desc = A.Name m; _ }, k) when List.mem m modules -> Some k
      | _ -> None in
    let base (b : A.expr) = match b.desc with
      | A.Name n when Hashtbl.mem known n -> Hashtbl.find_opt known n
      | _ -> (match of_enum b with Some k when List.mem k !own_kinds -> Some (root k) | _ -> None) in
    let memberless (f : A.expr) = base f <> None && (match f.desc with A.Name n -> not (Hashtbl.mem has_members n) | _ -> true) in
    let functions = List.filter_map (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> Some f.fname | _ -> None) body in
    List.concat_map (fun (s : A.stmt) ->
        let s = made_enum memberless s in
        match s.s with
        | A.ClassDef c when List.exists (fun b -> base b <> None) c.bases ->
          List.iter (fun (b : A.expr) -> match b.desc with
              | A.Name n when Hashtbl.mem has_members n ->
                Syntax.Diag.error b.loc "<enum '%s'> cannot extend <enum '%s'> (CPython raises TypeError)" c.cname n
              | _ -> ()) c.bases;
          if List.length c.bases > 1 then Syntax.Diag.error s.sloc "an Enum with another base class is not supported yet";
          let above = Option.get (base (List.hd c.bases)) in
          let above = match Hashtbl.find_opt mixed_enums c.cname with Some t -> { above with mixed = Some t } | None -> above in
          let i, made = enum_class ~info_of:(Hashtbl.find_opt known) ~functions ~of_enum s c above in
          Hashtbl.replace known c.cname i;
          (match Enum_twins.value_kind c with
           | Some k when Hashtbl.find own_enums (!Syntax.Diag.file, c.cname) <> [] && above.mixed = None -> Hashtbl.replace enum_values (!Syntax.Diag.file, c.cname) k
           | _ -> Hashtbl.remove enum_values (!Syntax.Diag.file, c.cname));
          if Hashtbl.find own_enums (!Syntax.Diag.file, c.cname) <> [] then Hashtbl.replace has_members c.cname ();
          made
        | _ -> [ s ]) body
  end
