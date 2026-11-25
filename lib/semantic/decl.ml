(* Declarations: what a module's definitions declare before any body is checked. Signatures,
   Enums, classes (bases, decorators, fields, methods, overrides, value structs), constants,
   what may run at import time (module_shape) and what __init__ must do first (init_shape).
   The checker passes what needs it: [const], a constant expression's value; [check_value], an
   Enum member's. *)

module A = Syntax.Ast
module W = Syntax.Ast_walk
open Hir
open Context
open Types

let error = Syntax.Diag.error

(* Whether two signatures take and give the same types (an override keeps its base's). *)
let same_signature (a : signature) (b : signature) =
  List.length a.params = List.length b.params
  && List.for_all2 (fun x y -> equal_ty x.pty y.pty) a.params b.params
  && equal_ty a.ret b.ret

(* The constructor's parameters: the dataclass fields or __init__'s (of an instance of a
   generic class, in its type arguments). *)
let ctor_params c =
  let params = match find_method c "__init__" with
    | Some m -> m.msig.params
    | None ->
      if c.dataclass then
        List.map (fun f -> { pname = f.fname; pty = f.fty; pdefault = f.fdefault; pvar = new_var f.fname f.fty }) (generic_of c).fields
      else [] in
  if c.origin = None then params else List.map (fun p -> { p with pty = member_ty c p.pty }) params

(* __init__ must give every object all its fields before anything can see it:
   a new field is assigned at the top level of __init__ (not under an if or a
   loop, where some objects would lack it), and until the last such assignment
   `self` is used only to read or write fields already assigned (no method calls,
   no passing it on, where a field could be read before it exists). *)
let init_shape (c : cls) (body : A.stmt list) =
  let rec base_fields (k : cls) = (match k.base with Some b -> base_fields b | None -> []) @ List.map (fun f -> f.fname) k.fields in
  let inherited = match c.base with Some b -> base_fields b | None -> [] in
  (* the base's fields exist once super().__init__ ran (from the start when it does not call it:
     a base without an __init__ of its own) *)
  let super_at = List.find_index W.is_super_init body in
  let self_target (t : A.expr) = match t.desc with A.Attribute ({ desc = A.Name "self"; _ }, f) -> Some f | _ -> None in
  let top_fields = List.filter_map (fun (s : A.stmt) ->
      match s.s with
      | A.Assign ([ t ], _) | A.AnnAssign (t, _, _, _) -> self_target t
      | _ -> None) body in
  (* index of the last top-level statement that assigns a new field *)
  let last = ref (-1) and seen = Hashtbl.create 8 in
  List.iteri (fun i (s : A.stmt) ->
      match s.s with
      | A.Assign ([ t ], _) | A.AnnAssign (t, _, _, _) -> (
        match self_target t with
        | Some f when not (Hashtbl.mem seen f) -> Hashtbl.replace seen f (); last := i
        | _ -> ())
      | _ -> ()) body;
  let rec nested_assigns (s : A.stmt) =
    List.iter (List.iter (fun (st : A.stmt) ->
        (match st.s with
         | A.Assign ([ t ], _) | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) -> (
           match self_target t with
           | Some f when not (List.mem f top_fields) && not (List.mem f inherited) ->
             error st.sloc "self.%s is assigned only on some paths: assign every field at the top level of __init__" f
           | _ -> ())
         | _ -> ());
        nested_assigns st)) (W.blocks s)
  in
  List.iter nested_assigns body;
  let assigned = Hashtbl.create 8 in
  if super_at = None then List.iter (fun f -> Hashtbl.replace assigned f ()) inherited;
  (* up to the last new field, and up to super().__init__ *)
  (match super_at with Some k when k > !last -> last := k | _ -> ());
  let rec uses_self (e : A.expr) =
    match e.desc with
    | A.Attribute ({ desc = A.Name "self"; _ }, f) when Hashtbl.mem assigned f -> ()
    | A.Name "self" | A.Attribute ({ desc = A.Name "self"; _ }, _) ->
      error e.loc "self is used before every field is assigned: assign the fields first in __init__"
    | _ -> List.iter uses_self (W.children e)
  in
  List.iteri (fun i (s : A.stmt) ->
      if i <= !last then begin
        match s.s with
        | A.Assign ([ t ], v) | A.AnnAssign (t, _, Some v, _) -> (
          uses_self v;
          match self_target t with Some f -> Hashtbl.replace assigned f () | None -> uses_self t)
        | A.Expr _ when W.is_super_init s ->
          let args, kws = Option.get (W.super_init s) in
          List.iter uses_self (args @ List.map (fun (k : A.keyword) -> k.value) kws);
          List.iter (fun f -> Hashtbl.replace assigned f ()) inherited
        | A.Expr { desc = A.Constant (A.Str _); _ } -> ()
        | _ -> List.iter uses_self (W.stmt_exprs s)
      end) body

(* A function's or method's signature (a method's without self): its parameters with their
   defaults ([const]: a constant expression's value) and its result. A generic one's type
   parameters must each appear in a parameter's type. *)
let rec signature ~const ?(loc = A.no_loc) menv (f : A.funcdef) ~is_method : signature =
  match f.type_params with
  | [] -> plain_signature ~const ~loc menv f ~is_method
  | tps ->
    let names = List.map (fun (t : A.type_param) -> t.tname) tps in
    let saved = fctx.type_vars and saved_b = fctx.type_bounds in
    fctx.type_vars <- names @ saved;
    fctx.type_bounds <- type_param_bounds menv tps @ saved_b;
    let s = Fun.protect ~finally:(fun () -> fctx.type_vars <- saved; fctx.type_bounds <- saved_b) (fun () -> plain_signature ~const ~loc menv f ~is_method) in
    List.iter (fun p ->
        if p.pdefault <> None && has_type_var p.pty then
          error loc "a default value for %s, whose type has a type parameter, is not supported yet" p.pname) s.params;
    (* each must be inferred from the arguments: the C++ call names them all *)
    List.iter (fun (t : A.type_param) ->
        if not (List.exists (fun p -> mentions_var t.tname p.pty) s.params) then
          error t.tloc "%s appears in no parameter type, so a call could not infer it" t.tname) tps;
    s

and plain_signature ~const ?(loc = A.no_loc) menv (f : A.funcdef) ~is_method : signature =
  let a = f.fargs in
  if a.posonlyargs <> [] || a.vararg <> None || a.kwonlyargs <> [] || a.kwarg <> None then
    error (match a.args with x :: _ -> x.aloc | [] -> loc) "only plain parameters are supported yet (no /, *, *args, **kwargs)";
  let args = if is_method then (match a.args with
      | { name = "self"; _ } :: rest -> rest
      | x :: _ -> error x.aloc "a method's first parameter must be self"
      | [] -> error loc "a method needs self") else a.args in
  let ndefaults = List.length a.defaults in
  let nargs = List.length args in
  let params =
    List.mapi (fun i (x : A.arg) ->
        let ty = match (x.annotation, fctx.eq_other) with
          | Some { desc = A.Name "object"; _ }, Some c when f.fname = "__eq__" && i = 0 -> TClass c
          | Some t, _ -> ann_ty menv t
          | None, _ -> error x.aloc "parameter %s needs a type annotation" x.name in
        if ty = TNone then error x.aloc "a parameter of type None is not supported";
        let d = if i >= nargs - ndefaults then Some (List.nth a.defaults (i - (nargs - ndefaults))) else None in
        let pdefault = Option.map (fun d ->
            let x' = const menv d in
            expect_ty d.A.loc ~target:ty x') d in
        { pname = x.name; pty = ty; pdefault; pvar = new_var x.name ty }) args
  in
  let ret =
    match f.returns with
    | Some r -> ann_ty menv r
    | None -> error loc "function %s needs a return annotation" f.fname
  in
  { params; ret }

(* What an async def yields to the task running it: the host awaitable it waits on
   (snakehead::Awaitable, SPEC.md 9.4 C6). *)
let awaitable_cls = builtin_class "Awaitable" None

(* A function with a yield is a generator, of the element type its annotation gives; an
   async def is a coroutine, which yields what it waits on and returns its annotated result
   (its call gives a Coroutine[None, None, T]). *)
let generator_of loc (f : A.funcdef) (fsig : signature) =
  if (f.is_async || W.contains_yield f.body) && f.type_params <> [] then
    error loc "generic generators and coroutines are not supported yet";
  if f.is_async then begin
    if W.contains_yield f.body then error loc "async generators (yield in an async def) are not supported";
    ({ fsig with ret = TCoro fsig.ret }, Some (TClass awaitable_cls))
  end
  else if W.contains_yield f.body then
    match fsig.ret with
    | TIter t | TGen (t, _, _) -> (fsig, Some t)
    | _ -> error loc "a generator must be annotated -> Iterator[T] or Generator[Y, S, R]"
  else (fsig, None)

(* @realtime (from snakehead): a claim checked by the effects pass, not run at import time *)
let is_realtime (d : A.expr) = match d.desc with A.Name "realtime" -> true | _ -> false

(* A function's or method's ([what]) decorators: none, or @realtime, whose place it gives. *)
let realtime_claim menv what (ds : A.expr list) =
  match ds with
  | [] -> None
  | [ ({ desc = A.Name "realtime"; _ } as d) ] -> (
    match Hashtbl.find_opt menv.globals "realtime" with
    | Some (GTyping "realtime") -> Some d.loc
    | _ -> error d.loc "@realtime needs `from snakehead import realtime`")
  | d :: _ -> error d.loc "%s decorators other than @realtime are not supported yet" what

(* Name = Literal[...]: a type alias (of a Literal type, the one kind supported yet). *)
let is_literal_alias (v : A.expr) = match v.desc with A.Subscript ({ desc = A.Name "Literal"; _ }, _) -> true | _ -> false

(* The module's type aliases (every one: an annotation may name one the loader did not see as
   used), after its Enums, which a Literal may name. *)
let declare_aliases menv (body : A.stmt list) =
  List.iter (fun (s : A.stmt) ->
      match s.s with
      | A.Assign ([ { desc = A.Name n; _ } ], v) when is_literal_alias v -> Hashtbl.replace menv.globals n (GAlias (ann_ty menv v))
      | _ -> ()) body

(* @overload (from typing) *)
let is_overload_dec (d : A.expr) = match d.desc with A.Name "overload" | A.Attribute ({ desc = A.Name "typing"; _ }, "overload") -> true | _ -> false

(* What CPython runs when it imports the module, of every definition (reachable or not):
   module-level statements, class bodies, decorators, defaults. Only imports, definitions,
   constants, pure values and the main guard may be there. *)
let module_shape (body : A.stmt list) =
  (* the last def of an overloaded name is its implementation *)
  let last = Hashtbl.create 8 in
  List.iter (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> Hashtbl.replace last f.fname (s, f) | _ -> ()) body;
  Hashtbl.iter (fun name ((s : A.stmt), (f : A.funcdef)) ->
      if List.exists is_overload_dec f.decorators then
        error s.sloc "the overloads of %s need an implementation: a def of it without @overload after them" name) last;
  let pure = W.pure_expr ~cast:(fun n -> fixed_of_name n <> None) in
  let known_decorator (d : A.expr) =
    match d.desc with
    | A.Name "dataclass" | A.Call ({ desc = A.Name "dataclass"; _ }, [], _) -> ()
    | _ -> error d.loc "this decorator would run at import time; only @dataclass is supported"
  in
  let defaults (f : A.funcdef) =
    List.iter (fun (d : A.expr) -> if not (pure d) then error d.loc "a default value must be a constant") f.fargs.defaults;
    List.iter (fun d -> match d with Some (d : A.expr) when not (pure d) -> error d.loc "a default value must be a constant" | _ -> ())
      f.fargs.kw_defaults
  in
  List.iteri (fun i (s : A.stmt) ->
      match s.s with
      | A.Import _ | A.ImportFrom _ -> ()
      | A.Expr { desc = A.Constant (A.Str _); _ } when i = 0 -> ()
      | A.FunctionDef f when List.exists is_overload_dec f.decorators ->
        (* an overload's signature: its defaults are `...` *)
        List.iter (fun (d : A.expr) -> if not (is_overload_dec d) then error d.loc "an overload takes only the @overload decorator") f.decorators
      | A.FunctionDef f ->
        List.iter (fun d -> if not (is_realtime d) then error d.A.loc "function decorators are not supported yet") f.decorators;
        defaults f
      | A.ClassDef c ->
        List.iter known_decorator c.cdecorators;
        let enum = match c.bases with [ { desc = A.Name ("Enum" | "IntEnum" | "StrEnum" | "Flag" | "IntFlag"); _ } ] -> true | _ -> false in
        List.iteri (fun j (st : A.stmt) ->
            match st.s with
            | A.Expr { desc = A.Constant (A.Str _); _ } when j = 0 -> ()
            | A.Assign ([ { desc = A.Name _; _ } ], _) when enum -> ()   (* members: checked by enum_decl *)
            | A.Pass -> ()
            | A.AnnAssign (_, _, None, _) -> ()
            | A.AnnAssign (_, _, Some v, _) -> if not (pure v) then error v.loc "a field default must be a constant"
            | A.FunctionDef f ->
              (* an Enum's static and class methods and properties: their decorators are known *)
              let known (d : A.expr) = enum && (match d.desc with A.Name ("staticmethod" | "classmethod" | "property") -> true | _ -> false) in
              List.iter (fun d -> if is_overload_dec d then error d.A.loc "overloaded methods are not supported yet (overloaded module functions are)") f.decorators;
              List.iter (fun d -> if not (is_realtime d) && not (known d) then error d.A.loc "method decorators are not supported yet") f.decorators;
              defaults f
            | _ -> error st.sloc "this statement in a class body would run at import time; it is not supported") c.cbody
      | A.Assign (_, v) when is_literal_alias v -> ()
      | A.Assign (_, v) | A.AnnAssign (_, _, Some v, _) ->
        if not (pure v) then error v.loc "a module-level value must be a constant expression"
      | A.If _ when W.is_main_guard s <> None -> ()
      | _ -> error s.sloc "statements at module level are not supported (only imports, definitions, constants and the main guard)") body

(* The kind of Enum a class is, by its base (Enum, IntEnum, StrEnum, Flag, IntFlag): None
   for a class that is not one. *)
let enum_kind_of menv (c : A.classdef) =
  match c.bases with
  | [ { desc = A.Name b; _ } ] -> (
    match Hashtbl.find_opt menv.globals b with
    | Some (GTyping "Enum") -> Some EPlain
    | Some (GTyping "IntEnum") -> Some EIntEnum
    | Some (GTyping "StrEnum") -> Some EStrEnum
    | Some (GTyping "Flag") -> Some EFlag
    | Some (GTyping "IntFlag") -> Some EIntFlag
    | _ -> None)
  | _ -> None

(* class Color(Enum): RED = 1 ... Members are int or str literals, or auto() (the
   previous int value plus one, from 1; in a StrEnum the member's name in lower case; in a
   Flag the next power of two); a Flag's may also combine earlier members (RW = R | W). A
   name with an earlier member's value is an alias of it. Its methods come back as
   definitions, checked as functions later, with their kind. *)
let enum_decl menv ~check_value (c : A.classdef) (s : A.stmt) : enum_ * (A.stmt * string) list =
  if c.keywords <> [] then error s.sloc "class keywords are not supported";
  List.iter (fun (d : A.expr) -> error d.loc "decorators on an Enum are not supported yet") c.cdecorators;
  let ekind = Option.value (enum_kind_of menv c) ~default:EPlain in
  let flag = ekind = EFlag || ekind = EIntFlag in
  let methods = ref [] in
  let members = ref [] and aliases = ref [] in
  let last_int = ref 0L in
  List.iteri (fun i (st : A.stmt) ->
      match st.s with
      | A.Expr { desc = A.Constant (A.Str _); _ } when i = 0 -> ()
      | A.Pass -> ()
      | A.Assign ([ { desc = A.Name n; loc } ], v) ->
        if n <> "" && n.[0] = '_' then error loc "Enum members starting with _ are not supported";
        let rec flag_value (e : A.expr) =
          (* R | W of earlier members, or ints *)
          match e.desc with
          | A.BinOp (a, A.BitOr, b) -> (
            match (flag_value a, flag_value b) with Some x, Some y -> Some (Int64.logor x y) | _ -> None)
          | A.Name m -> (
            match List.assoc_opt m !members with
            | Some (EInt k) -> Some k
            | _ -> Option.map (fun k -> match snd (List.nth !members k) with EInt x -> x | EStr _ -> 0L) (List.assoc_opt m !aliases))
          | A.Constant (A.Int t) -> Int64.of_string_opt t
          | _ -> None in
        let value =
          match v.desc with
          | A.Constant (A.Str x) -> EStr x
          | A.Call ({ desc = A.Name "auto"; _ }, [], []) when Hashtbl.find_opt menv.globals "auto" = Some (GTyping "auto") ->
            if ekind = EStrEnum then EStr (String.lowercase_ascii n)
            else if flag then begin
              (* the power of two above every value so far *)
              let top = List.fold_left (fun acc (_, x) -> match x with EInt k -> max acc k | EStr _ -> acc) 0L !members in
              let rec next p = if Int64.compare p top > 0 then p else next (Int64.shift_left p 1) in
              EInt (next 1L)
            end
            else EInt (Int64.add !last_int 1L)
          | _ when flag && flag_value v <> None -> EInt (Option.get (flag_value v))
          | _ -> (
            let x = (try Some (check_value v) with Syntax.Diag.Error _ -> None) in
            match Option.bind x const_int with
            | Some k -> EInt k
            | None -> error v.loc "an Enum member's value must be an int or str literal, or auto()")
        in
        (match (ekind, value) with
         | EIntEnum, EStr _ -> error v.loc "an IntEnum's values must be ints"
         | EStrEnum, EInt _ -> error v.loc "a StrEnum's values must be strs"
         | (EFlag | EIntFlag), EStr _ -> error v.loc "a Flag's values must be ints"
         | (EFlag | EIntFlag), EInt k when Int64.compare k 0L < 0 -> error v.loc "a negative Flag value is not supported"
         | _ -> ());
        (match value with EInt k -> last_int := k | EStr _ -> ());
        (match !members with
         | (_, first) :: _ -> (
           match (first, value) with
           | EInt _, EStr _ | EStr _, EInt _ -> error v.loc "an Enum's values must be all ints or all strs yet"
           | _ -> ())
         | [] -> ());
        if List.mem_assoc n !members || List.mem_assoc n !aliases then error loc "%s is defined twice" n;
        (match List.find_index (fun (_, w) -> w = value) !members with
         | Some k -> aliases := !aliases @ [ (n, k) ]   (* an alias: the member with this value *)
         | None -> members := !members @ [ (n, value) ])
      | A.FunctionDef f ->
        let kind = match f.decorators with
          | [] -> "method"
          | [ { desc = A.Name (("staticmethod" | "classmethod" | "property") as k); _ } ] -> k
          | d :: _ -> error d.loc "this decorator on an Enum's method is not supported" in
        if String.length f.fname > 1 && String.sub f.fname 0 2 = "__" then begin
          if not (List.mem f.fname [ "__str__"; "__repr__" ]) then
            error st.sloc "%s in an Enum is not supported yet (__str__ and __repr__ are)" f.fname;
          if kind <> "method" || List.length f.fargs.args <> 1 || (match f.returns with Some { desc = A.Name "str"; _ } -> false | _ -> true) then
            error st.sloc "%s must be `def %s(self) -> str`" f.fname f.fname
        end;
        if f.fname = "name" || f.fname = "value" then error st.sloc "a method named %s would hide the member's %s" f.fname f.fname;
        (match (kind, f.fargs.args) with
         | ("method" | "property"), { name = "self"; annotation = None; _ } :: rest ->
           if kind = "property" && rest <> [] then error st.sloc "a property takes only self"
         | "classmethod", { name = "cls"; annotation = None; _ } :: _ -> ()
         | "classmethod", _ -> error st.sloc "a class method takes cls first"
         | "staticmethod", _ -> ()
         | _ -> error st.sloc "an Enum's method takes self first");
        if List.exists (fun ((m : A.stmt), _) -> match m.s with A.FunctionDef g -> g.fname = f.fname | _ -> false) !methods then
          error st.sloc "%s is defined twice" f.fname;
        methods := !methods @ [ (st, kind) ]
      | _ -> error st.sloc "only members (NAME = value) and methods are supported in an Enum yet") c.cbody;
  if !members = [] then error s.sloc "an Enum without members is not supported";
  ({ ename = c.cname; eloc = s.sloc; members = !members; edoc = W.docstring c.cbody; ekind; emethods = []; emod = !cur_mod;
     ealiases = !aliases; estatics = []; eprops = []; estr = None; erepr = None }, !methods)

(* -- a module's declarations ------------------------------------------------------ *)

(* The Enums among a module's reachable definitions [ordered], declared (before the classes,
   so that annotations can name them); each comes back with its methods, which are checked
   as functions later. *)
let declare_enums menv ~check_value (ordered : A.stmt list) =
  List.filter_map (fun (s : A.stmt) ->
      match s.s with
      | A.ClassDef c when enum_kind_of menv c <> None ->
        let en, ms = enum_decl menv ~check_value c s in
        Hashtbl.replace menv.globals c.cname (GEnum en);
        Some (en, ms)
      | _ -> None) ordered

(* The other classes: made, so that annotations can name them; filled in by class_header and
   class_members. *)
let declare_classes menv mod_name (ordered : A.stmt list) =
  List.filter_map (fun (s : A.stmt) ->
      match s.s with
      | A.ClassDef c when enum_kind_of menv c = None ->
        let cls = { (builtin_class c.cname None) with cbuiltin = false; cloc = s.sloc; fields_done = false;
                                                      doc = W.docstring c.cbody; cmod = mod_name; tparams = c.ctype_params } in
        List.iter (fun (t : A.type_param) ->
            if t.tbound <> None then error t.tloc "bounds on a generic class's type parameters are not supported yet") c.ctype_params;
        Hashtbl.replace menv.globals c.cname (GClass cls);
        Some (cls, c, s)
      | _ -> None) ordered

(* A class's base and decorators (@dataclass, @dataclass(frozen=True)). *)
let class_header menv (cls, (c : A.classdef), (s : A.stmt)) =
  let structural = match c.bases with
    | [ { desc = A.Name b; _ } ] -> (
      match Hashtbl.find_opt menv.globals b with
      | Some (GTyping ("NamedTuple" | "TypedDict" | "Protocol" as k)) -> Some k
      | _ -> None)
    | _ -> None in
  if c.keywords <> [] && structural <> Some "TypedDict" then error s.sloc "class keywords (metaclasses) are not supported";
  (match structural with
   | Some k ->
     if c.ctype_params <> [] then error s.sloc "a generic %s is not supported yet" k;
     List.iter (fun (d : A.expr) -> error d.loc "a decorator on a %s is not supported" k) c.cdecorators;
     (match k with
      | "NamedTuple" ->
        (* a frozen dataclass that is also a tuple (COMPILER.md, "Structural types") *)
        cls.ckind <- CKNamedTuple; cls.dataclass <- true; cls.frozen <- true
      | "Protocol" -> cls.ckind <- CKProtocol
      | _ ->
        let total = List.fold_left (fun _ (kw : A.keyword) ->
            match (kw.arg, kw.value.desc) with
            | Some "total", A.Constant (A.Bool b) -> b
            | _ -> error kw.kloc "only total=True or total=False is supported on a TypedDict") true c.keywords in
        (* the keys not required, filled in by class_members: all of them when total=False
           (marked by the empty name until then) *)
        cls.ckind <- CKTypedDict (if total then [] else [ "" ]);
        (* its keys are fields, made by its constructor (dict syntax), printed and compared as
           a dict: the dataclass machinery with a repr, an __eq__ and a constructor of its own *)
        cls.dataclass <- true)
   | None ->
  (match c.bases with
   | [] -> ()
   | [ { desc = A.Name b; loc } ] -> (
     match Hashtbl.find_opt menv.globals b with
     | Some (GClass bc) ->
       let rec reaches (k : cls) = k == cls || (match k.base with Some x -> reaches x | None -> false) in
       if reaches bc then error loc "%s cannot derive from itself" cls.cname;
       cls.base <- Some bc
     | _ -> error loc "unknown base class %s" b)
   | [ { desc = A.Subscript _; loc } ] -> error loc "deriving from a generic class is not supported yet"
   | _ -> error s.sloc "multiple inheritance is not supported");
  List.iter (fun (d : A.expr) ->
      cls.decorators <- cls.decorators @ [ d.loc ];
      match d.desc with
      | A.Name "dataclass" -> cls.dataclass <- true
      | A.Call ({ desc = A.Name "dataclass"; _ }, [], kws) ->
        cls.dataclass <- true;
        List.iter (fun (k : A.keyword) ->
            match (k.arg, k.value.desc) with
            | Some "frozen", A.Constant (A.Bool b) -> cls.frozen <- b
            | _ -> error k.kloc "only @dataclass(frozen=True) is supported") kws
      | _ -> error d.loc "unsupported class decorator") c.cdecorators)

(* The module's constants (NAME: Final = value); other module variables are rejected. *)
let declare_constants menv ~const mod_name (ordered : A.stmt list) =
  List.iter (fun (s : A.stmt) ->
      let define n v =
        let x = unwiden (const menv v) in   (* X: Final = i32(3): an i32 *)
        let k = { kname = n; kty = x.ty; kvalue = x; kint = (if x.ty = TInt then const_value x else None); kmod = mod_name; kruntime = None } in
        Hashtbl.replace menv.globals n (GConst k)
      in
      match s.s with
      | A.AnnAssign ({ desc = A.Name n; _ }, { desc = A.Name "Final"; _ }, Some v, _) -> define n v
      | A.Assign (_, v) when is_literal_alias v -> ()
      | A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) | A.Assign ([ { desc = A.Name n; _ } ], _) ->
        error s.sloc "module variable %s: only constants (NAME: Final = ...) are supported yet" n
      | _ -> ()) ordered

(* What a dunder method must look like, and the methods a class may not define. *)
let check_special_method cls (s : A.stmt) (f : A.funcdef) (msig : signature) =
  if List.mem f.fname [ "__str__"; "__repr__" ] && (msig.params <> [] || msig.ret <> TStr) then
    error s.sloc "%s must be `def %s(self) -> str`" f.fname f.fname;
  if f.fname = "__post_init__" && not cls.dataclass then error s.sloc "__post_init__ outside a dataclass is never called";
  if f.fname = "__post_init__" && (msig.params <> [] || msig.ret <> TNone) then
    error s.sloc "__post_init__ must be `def __post_init__(self) -> None`";
  if f.fname = "__post_init__" && cls.frozen then error s.sloc "__post_init__ in a frozen dataclass is not supported yet";
  if f.fname = "__eq__" && (List.length msig.params <> 1 || msig.ret <> TBool) then
    error s.sloc "__eq__ must be `def __eq__(self, other: object) -> bool`";
  if f.fname = "__hash__" && (msig.params <> [] || msig.ret <> TInt) then
    error s.sloc "__hash__ must be `def __hash__(self) -> int`";
  if f.fname = "__init__" && (match f.returns with Some { desc = A.Constant A.None_; _ } -> false | _ -> true) then
    error s.sloc "__init__ must be annotated -> None";
  if f.fname = "__enter__" && List.length f.fargs.args <> 1 then error s.sloc "__enter__ takes only self";
  (* CPython calls __del__ when the last reference goes; compiled objects are freed by
     the collector, which runs no user code (specification 5) *)
  if f.fname = "__del__" then
    error s.sloc "__del__ is not supported: compiled objects are freed without running user code; release resources in __exit__ (a with statement)"

(* A method of [cls], declared (its signature). A generator or async method becomes the
   generator function Class_method (self first), which the method calls: that function's
   class, statement, definition and name come back. *)
let declare_method menv ~const cls (s : A.stmt) (f : A.funcdef) =
  if cls.ckind = CKProtocol then begin
    (* a Protocol's method: a signature, its body `...` (or a docstring) *)
    if String.length f.fname > 1 && String.sub f.fname 0 2 = "__" then error s.sloc "a Protocol's %s is not supported yet (plain methods are)" f.fname;
    if f.type_params <> [] then error s.sloc "a generic method in a Protocol is not supported yet";
    if f.fargs.defaults <> [] then error s.sloc "a default value in a Protocol's method is not supported yet";
    if f.is_async || W.contains_yield f.body then error s.sloc "a generator or async method in a Protocol is not supported yet";
    List.iter (fun (st : A.stmt) ->
        match st.s with
        | A.Expr { desc = A.Constant (A.Ellipsis | A.Str _); _ } | A.Pass -> ()
        | _ -> error st.sloc "a Protocol's method has no body here: write `...`") f.body
  end;
  let mrealtime = realtime_claim menv "method" f.decorators in
  fctx.eq_other <- Some cls;
  let msig = Fun.protect ~finally:(fun () -> fctx.eq_other <- None) (fun () -> signature ~const ~loc:s.sloc menv f ~is_method:true) in
  let mdoc = W.docstring f.body in
  let gen = ref None in
  let msig, f =
    if W.contains_yield f.body || f.is_async then begin
      let gname = cls.cname ^ "_" ^ f.fname in
      if cls.tparams <> [] then error s.sloc "generator and async methods of a generic class are not supported yet";
      if Hashtbl.mem menv.globals gname then error s.sloc "%s.%s would clash with the name %s" cls.cname f.fname gname;
      if f.fargs.kwonlyargs <> [] || f.fargs.posonlyargs <> [] then
        error s.sloc "keyword-only and positional-only parameters of a generator method are not supported yet";
      gen := Some (cls, s, f, gname);
      let names = List.map (fun (a : A.arg) -> A.mk (A.Name a.name) s.sloc) f.fargs.args in
      let call = A.mk (A.Call (A.mk (A.Name gname) s.sloc, names, [])) s.sloc in
      ((if f.is_async then { msig with ret = TCoro msig.ret } else msig),
       { f with body = [ { A.s = A.Return (Some call); sloc = s.sloc } ]; is_async = false })
    end else (msig, f) in
  check_special_method cls s f msig;
  (* overriding a host class's function: only a virtual one, with the same signature *)
  (match Option.bind cls.base (fun b -> find_method b f.fname) with
   | Some bm when bm.mcls.chost <> None && f.fname <> "__init__" ->
     if not bm.mvirtual then error s.sloc "%s.%s is not virtual: a script class cannot override it" bm.mcls.cname f.fname;
     if not (same_signature bm.msig msig) then error s.sloc "%s overrides %s.%s with a different signature" f.fname bm.mcls.cname f.fname
   | _ -> ());
  let m = { mname = f.fname; mcls = cls; msig; mbody = []; mloc = s.sloc; mdoc;
            mast = f; mraises = []; mfaults = false; mvirtual = false; moverrides = [];
            mrealtime; munsafe = None } in
  cls.methods <- cls.methods @ [ m ];
  !gen

(* A subclass's __init__ calls its base's (a script class's) once, at the top level, so that
   every object has the base's fields. Called first with arguments that do not use self, it
   is the C++ base initialiser; otherwise the base is made in two phases and its init_ is
   called where the call is. *)
let base_init_shape cls =
  match cls.base with
  | Some b when b.chost = None && not b.cbuiltin -> (
    match (List.find_opt (fun m -> m.mname = "__init__") cls.methods, find_method b "__init__") with
    | Some own, Some bm ->
      let body = List.filter (fun (st : A.stmt) -> match st.s with A.Expr { desc = A.Constant (A.Str _); _ } -> false | _ -> true) own.mast.body in
      (match List.filter W.is_super_init body with
       | [ st ] ->
         let mentions_self = W.exists_expr (fun e -> match e.desc with A.Name "self" -> true | _ -> false) in
         let args_use_self = match st.s with
           | A.Expr { desc = A.Call (_, args, kws); _ } -> List.exists mentions_self (args @ List.map (fun (k : A.keyword) -> k.value) kws)
           | _ -> false in
         if List.hd body != st || args_use_self then bm.mcls.two_phase <- true
       | [] -> error own.mloc "%s.__init__ must call super().__init__(...) at its top level, as %s has an __init__" cls.cname b.cname
       | _ :: st :: _ -> error st.sloc "super().__init__(...) is called twice");
      let rec nested (st : A.stmt) =
        List.iter (fun s -> if W.is_super_init s then error s.sloc "super().__init__(...) is supported at the top level of __init__ only"; nested s)
          (List.concat (W.blocks st)) in
      List.iter nested body
    | _ -> ())
  | _ -> ()

(* A class's members: dataclass fields, and methods (their signatures), with its generic
   type parameters in scope; then what a dataclass and a subclass's __init__ need. Gives the
   generator methods (declare_method). *)
let class_members menv ~const (cls, (c : A.classdef), (_ : A.stmt)) =
  fctx.type_vars <- List.map (fun (t : A.type_param) -> t.tname) cls.tparams;
  fctx.cls <- Some cls;
  Fun.protect ~finally:(fun () -> fctx.type_vars <- []; fctx.cls <- None) @@ fun () ->
  if cls.ckind = CKProtocol && cls.tparams <> [] then error cls.cloc "a generic Protocol is not supported yet";
  let gens = List.concat (List.mapi (fun i (s : A.stmt) ->
      match s.s with
      | A.Expr { desc = A.Constant (A.Str _); _ } when i = 0 -> []
      | A.Pass -> []
      | A.AnnAssign ({ desc = A.Name f; loc }, ann, d, _) when cls.ckind <> CKPlain && cls.ckind <> CKNamedTuple ->
        (* a TypedDict's key, maybe Required[T] or NotRequired[T]; a Protocol's attribute *)
        let td = cls.ckind <> CKProtocol in
        if d <> None then error s.sloc "%s" (if td then "a TypedDict's key has no default" else "a Protocol's attribute has no value: declare its type only");
        let req, ann = match ann.desc with
          | A.Subscript ({ desc = A.Name ("Required" | "NotRequired" as w); _ }, t)
            when td && Hashtbl.find_opt menv.globals w = Some (GTyping w) -> (Some (w = "Required"), t)
          | _ -> (None, ann) in
        let ty = ann_ty menv ann in
        cls.fields <- cls.fields @ [ { fname = f; fty = ty; fdefault = None; floc = loc } ];
        (match cls.ckind with
         | CKTypedDict nr ->
           let total = not (List.mem "" nr) in
           let required = match req with Some r -> r | None -> total in
           if not required then cls.ckind <- CKTypedDict (nr @ [ f ])
         | _ -> ());
        []
      | A.AnnAssign ({ desc = A.Name f; loc }, ann, d, _) ->
        if not cls.dataclass then error s.sloc "class-level fields are supported only in dataclasses yet";
        let ty = ann_ty menv ann in
        let fdefault = Option.map (fun d -> let x = const menv d in expect_ty d.A.loc ~target:ty x) d in
        cls.fields <- cls.fields @ [ { fname = f; fty = ty; fdefault; floc = loc } ];
        []
      | A.FunctionDef _ when (match cls.ckind with CKTypedDict _ -> true | _ -> false) ->
        error s.sloc "a TypedDict has no methods"
      | A.FunctionDef f -> Option.to_list (declare_method menv ~const cls s f)
      | _ -> error s.sloc "unsupported statement in a class body") c.cbody) in
  (match cls.ckind with CKTypedDict nr -> cls.ckind <- CKTypedDict (List.filter (( <> ) "") nr) | _ -> ());
  if cls.dataclass then begin
    cls.fields_done <- true;
    if find_method cls "__init__" <> None then error cls.cloc "a dataclass with its own __init__ is not supported"
  end;
  base_init_shape cls;
  gens

let check_no_dataclass_inheritance classes =
  List.iter (fun (cls, _, _) -> match cls.base with
      | Some b when not b.cbuiltin && (cls.dataclass || b.dataclass) -> error cls.cloc "dataclass inheritance is not supported yet"
      | _ -> ()) classes

(* A method a subclass overrides is virtual: same signature (the "may raise" part is checked
   with the effects). *)
let overrides classes =
  List.iter (fun (cls, _, _) ->
      match cls.base with
      | Some b when b.chost = None && not b.cbuiltin ->
        List.iter (fun m ->
            if m.mname <> "__init__" then
              match find_method b m.mname with
              | Some bm when bm.mcls.chost = None ->
                if not (same_signature bm.msig m.msig) then error m.mloc "%s overrides %s.%s with a different signature" m.mname bm.mcls.cname m.mname;
                if bm.mast.type_params <> [] || m.mast.type_params <> [] then
                  error m.mloc "a generic method cannot be overridden yet (a C++ member template cannot be virtual)";
                bm.mvirtual <- true;
                bm.moverrides <- bm.moverrides @ [ m ]
              | _ -> ()) cls.methods
      | _ -> ()) classes

(* Value structs: frozen dataclasses of value fields (a fixed point: a field of another such
   class is a value only while that class stays one). *)
let value_structs classes =
  let changed = ref true in
  List.iter (fun (cls, _, _) -> cls.value <- cls.frozen && cls.base = None) classes;
  while !changed do
    changed := false;
    List.iter (fun (cls, _, _) ->
        if cls.value && not (List.for_all (fun f -> is_value_ty f.fty) cls.fields) then (cls.value <- false; changed := true)) classes
  done;
  List.iter (fun (cls, _, _) -> if cls.frozen && not cls.value && cls.ckind <> CKNamedTuple then
                error cls.cloc "a frozen dataclass with reference fields is not supported yet") classes

(* A module function's parameters of a Protocol type, each a type parameter of its own bounded by
   the Protocol: the function is a template, which a call instantiates with the argument's class
   (static dispatch, no wrapper). Not for a generator or coroutine, nor a parameter with a
   default; those keep the Protocol type (a wrapper, Types.erase). *)
let protocol_params menv (f : A.funcdef) =
  if f.is_async || W.contains_yield f.body then f
  else begin
    let a = f.fargs in
    let nd = List.length a.defaults and n = List.length a.args in
    let extra = ref [] in
    let args = List.mapi (fun i (x : A.arg) ->
        match x.annotation with
        | Some ({ desc = A.Name pn; _ } as ann) when i < n - nd -> (
          match Hashtbl.find_opt menv.globals pn with
          | Some (GClass p) when is_protocol p ->
            let tname = pn ^ "_" ^ x.name in
            Hashtbl.replace protocol_tvars tname p;
            extra := !extra @ [ { A.tname; tbound = Some ann; tloc = x.aloc } ];
            { x with annotation = Some { ann with desc = A.Name tname } }
          | _ -> x)
        | _ -> x) a.args in
    if !extra = [] then f else { f with fargs = { a with args }; type_params = f.type_params @ !extra }
  end

(* The module's functions, declared (their signatures). *)
let declare_functions menv ~const mod_name (ordered : A.stmt list) =
  List.filter_map (fun (s : A.stmt) ->
      match s.s with
      | A.FunctionDef f ->
        let f = protocol_params menv f in
        let realtime = realtime_claim menv "function" f.decorators in
        let fsig = signature ~const ~loc:s.sloc menv f ~is_method:false in
        let fsig, generator = generator_of s.sloc f fsig in
        let fn = make_func ?fdoc:(W.docstring f.body) ?generator ?realtime ~fmod:mod_name ~name:f.fname ~fsig ~floc:s.sloc f in
        Hashtbl.replace menv.globals f.fname (GFunc fn);
        Some fn
      | _ -> None) ordered

(* An Enum's methods: functions named Enum_method whose self is the member (a static or
   class method's without it). Gives them, and the class methods with their Enum (in a class
   method `cls` is the Enum). *)
let enum_functions menv ~const mod_name enum_methods =
  let class_methods = ref [] in
  let funcs = List.concat_map (fun ((en : enum_), ms) ->
      List.map (fun ((s : A.stmt), kind) ->
          let f = match s.s with A.FunctionDef f -> f | _ -> assert false in
          let self_ann = { A.desc = A.Name en.ename; loc = s.sloc } in
          let args = match (kind, f.fargs.args) with
            | "staticmethod", args -> args
            | "classmethod", _ :: rest -> rest
            | _, self :: rest -> { self with A.annotation = Some self_ann } :: rest
            | _, [] -> assert false in
          let own = match f.fname with "__str__" -> "str_" | "__repr__" -> "repr_" | n -> n in
          let f' = { f with fname = en.ename ^ "_" ^ own; fargs = { f.fargs with args }; decorators = [] } in
          if W.contains_yield f.body then error s.sloc "generator methods are not supported yet";
          if Hashtbl.mem menv.globals f'.fname then error s.sloc "%s.%s would clash with the name %s" en.ename f.fname f'.fname;
          let fsig = signature ~const ~loc:s.sloc menv f' ~is_method:false in
          let fn = make_func ?fdoc:(W.docstring f.body) ~fmod:mod_name ~name:f'.fname ~fsig ~floc:s.sloc f' in
          (match (kind, f.fname) with
           | _, "__str__" -> en.estr <- Some fn
           | _, "__repr__" -> en.erepr <- Some fn
           | ("staticmethod" | "classmethod"), _ -> en.estatics <- en.estatics @ [ f.fname ]
           | "property", _ -> en.eprops <- en.eprops @ [ f.fname ]
           | _ -> ());
          if kind = "classmethod" then class_methods := (fn, en) :: !class_methods;
          if not (List.mem f.fname [ "__str__"; "__repr__" ]) then en.emethods <- en.emethods @ [ (f.fname, fn) ];
          fn) ms) enum_methods in
  (funcs, !class_methods)

(* The generator functions of generator and async methods (declare_method): self first. *)
let generator_method_functions menv ~const mod_name gen_methods =
  List.map (fun (cls, (s : A.stmt), (f : A.funcdef), gname) ->
      let self_ann = { A.desc = A.Name cls.cname; loc = s.sloc } in
      let args = match f.fargs.args with
        | self :: rest -> { self with A.annotation = Some self_ann } :: rest
        | [] -> error s.sloc "a method needs self" in
      let f' = { f with fname = gname; fargs = { f.fargs with args }; decorators = [] } in
      if Hashtbl.mem menv.globals gname then error s.sloc "%s.%s would clash with the name %s" cls.cname f.fname gname;
      let fsig = signature ~const ~loc:s.sloc menv f' ~is_method:false in
      let fsig, generator = generator_of s.sloc f' fsig in
      let fn = make_func ?fdoc:(W.docstring f.body) ?generator ~fmod:mod_name ~name:gname ~fsig ~floc:s.sloc f' in
      Hashtbl.replace menv.globals gname (GFunc fn);
      fn) gen_methods

(* The overloads of the module's functions: each @overload def before its implementation (the
   last def of the name, which the module's own definitions hold), its signature read with its
   `...` defaults as defaults, and checked against the implementation's, which takes every
   call: each parameter is one of the implementation's by name, of a type it accepts, and the
   result is the implementation's or part of it (a member of its union, its object where it may
   be None), which a call converts it to (COMPILER.md, "Overloads"). *)
let declare_overloads menv ~const (body : A.stmt list) =
  let last = Hashtbl.create 8 in
  List.iter (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> Hashtbl.replace last f.fname s | _ -> ()) body;
  List.iter (fun (s : A.stmt) ->
      match s.s with
      | A.FunctionDef f when List.exists is_overload_dec f.decorators -> (
        if Hashtbl.find_opt menv.globals "overload" <> Some (GTyping "overload") then
          error s.sloc "@overload needs `from typing import overload`";
        let impl_stmt = Hashtbl.find last f.fname in
        (match impl_stmt.s with
         | A.FunctionDef g when List.exists is_overload_dec g.decorators ->
           error impl_stmt.sloc "the overloads of %s need an implementation: a def of it without @overload after them" f.fname
         | _ -> ());
        match Hashtbl.find_opt menv.globals f.fname with
        | Some (GFunc fn) when fn.fast != f && fn.fmod = !cur_mod ->
          if f.type_params <> [] || fn.fast.type_params <> [] then error s.sloc "generic overloads are not supported yet";
          if fn.generator <> None then error s.sloc "overloads of a generator or coroutine are not supported yet";
          if f.is_async then error s.sloc "async overloads are not supported";
          let nd = List.length f.fargs.defaults in
          let sg = signature ~const ~loc:s.sloc menv { f with fargs = { f.fargs with defaults = [] } } ~is_method:false in
          let n = List.length sg.params in
          let params = List.mapi (fun i p ->
              if i >= n - nd then { p with pdefault = Some (mk None_ TNone s.sloc) } else p) sg.params in
          List.iter (fun p ->
              match List.find_opt (fun (q : param) -> q.pname = p.pname) fn.fsig.params with
              | None -> error s.sloc "parameter %s of this overload is not a parameter of the implementation of %s" p.pname f.fname
              | Some q ->
                let probe = mk (Local p.pvar) p.pty s.sloc in
                (try ignore (expect_ty s.sloc ~target:q.pty probe) with Syntax.Diag.Error _ ->
                   error s.sloc "parameter %s of this overload is a %s, which the implementation's (%s) does not take" p.pname
                     (ty_name p.pty) (ty_name q.pty))) params;
          List.iter (fun (q : param) ->
              if q.pdefault = None && not (List.exists (fun p -> p.pname = q.pname) params) then
                error s.sloc "this overload has no parameter %s, which the implementation needs" q.pname) fn.fsig.params;
          let ok_ret = equal_ty sg.ret fn.fsig.ret
                       || (match fn.fsig.ret with
                           | TUnion ts -> List.exists (equal_ty sg.ret) ts
                                          || (match sg.ret with TUnion us -> List.for_all (fun u -> List.exists (equal_ty u) ts) us | _ -> false)
                           | TOptional t -> equal_ty t sg.ret
                           | _ -> false) in
          if not ok_ret then
            error s.sloc "this overload gives a %s, which is not the implementation's result (%s) nor part of it" (ty_name sg.ret) (ty_name fn.fsig.ret);
          let k = func_key fn in
          Hashtbl.replace overloads k ((match Hashtbl.find_opt overloads k with Some l -> l | None -> []) @ [ ({ params; ret = sg.ret }, s.sloc) ])
        | _ -> ())
      | _ -> ()) body
