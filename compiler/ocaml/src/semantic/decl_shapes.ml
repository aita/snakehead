(* SPDX-License-Identifier: MIT *)
(* Declarations (Decl): what may run as a module is imported (module_shape), type aliases, and Enums. *)

open Hir
open Context
open Types
open Decl_defaults
open Decl_signatures
module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast

let error = Syntax.Diag.error

(* the alias a top-level statement defines, if it is one (W.type_alias) *)
let type_alias = W.type_alias

(* The module's type aliases, after its Enums and classes, which they may name: the reachable
   ones ([ordered]) and every alias of a Literal (an annotation may name one the loader did not
   see as used). *)
let declare_aliases menv ~ordered (body : A.stmt list) =
  (* (a type statement's value is read only where a type is asked of it, so it may name aliases below it: those first) *)
  let lazily (s : A.stmt) = match s.s with A.AnnAssign (_, ann, _, _) -> ann.loc = A.type_statement | _ -> false in
  let named = List.filter_map (fun (s : A.stmt) -> Option.map (fun (n, _) -> (n, s)) (type_alias body s)) body in
  let begun = ref [] and declared = ref [] in
  let rec declare (s : A.stmt) =
    if not (List.memq s !begun) then begin
      begun := s :: !begun;
      match type_alias body s with
      | Some (n, v) when List.memq s ordered || (match v.desc with A.Subscript ({ desc = A.Name ("Literal", _); _ }, _) -> true | _ -> false) ->
        (match s.s with
         | A.AnnAssign (_, ann, _, _) when Hashtbl.find_opt menv.globals "TypeAlias" <> Some (GTyping "TypeAlias") && ann.loc <> A.no_loc && not (lazily s) ->
           error ann.loc "TypeAlias needs `from typing import TypeAlias`"
         | _ -> ());
        (* the names it reads when CPython runs it: a class or an alias defined below is a
           NameError there (a string is read only by type checkers) *)
        let rec after = function
          | [] -> []
          | (st : A.stmt) :: rest when st == s -> rest
          | _ :: rest -> after rest in
        let later = if lazily s then [] else List.filter_map (fun (st : A.stmt) ->
            match st.s with
            | A.ClassDef c -> Some c.cname
            | _ -> Option.map fst (type_alias body st)) (after body) in
        let rec reads (x : A.expr) =
          match x.desc with
          | A.Name (m, _) when m = n -> error x.loc "the alias %s names itself: a recursive type alias is not supported" n
          | A.Name (m, _) when lazily s && (match Option.bind (List.assoc_opt m named) (fun d -> if List.memq d !declared then None else Some d) with
              | Some d -> List.memq d !begun
              | None -> false) ->
            error x.loc "the alias %s names %s, which names it: a recursive type alias is not supported" n m
          | A.Name (m, _) when lazily s && List.mem_assoc m named -> declare (List.assoc m named)
          | A.Name (m, _) when List.mem m later ->
            error x.loc "%s is defined below this alias: CPython raises NameError here (move the alias below it, or quote the type)" m
          | A.Constant (A.Str text) ->
            (* a recursive alias in a string, `Tree = list["Tree"]` *)
            let words = String.split_on_char ' ' (String.map (fun ch -> if ch = '_' || (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9') then ch else ' ') text) in
            if List.mem n words then error x.loc "the alias %s names itself: a recursive type alias is not supported" n
          | _ -> List.iter reads (W.children x) in
        reads v;
        let t = ann_ty menv (A.as_hint v) in
        if t = TNone then error v.loc "an alias of None is not supported: write None";
        declared := s :: !declared;
        Hashtbl.replace menv.globals n (GAlias t)
      | _ -> ()
    end in
  List.iter declare body

(* the decorators apart: a standard module's @cpp(...), and the others *)
let split_cpp (ds : A.expr list) =
  let cpp, _ = Stdmods.split_cpp (List.map A.to_syntax ds) in
  (cpp, if cpp = None then ds else List.filter (fun d -> not (Stdmods.is_cpp_decorator (A.to_syntax d))) ds)

(* @overload (from typing) *)
let is_overload_dec d = Syntax.Overloads.is_overload (A.to_syntax d)

(* What CPython runs when it imports the module, of every definition (reachable or not):
   module-level statements, class bodies, decorators, defaults. Only imports, definitions,
   constants, pure values and the main guard may be there. *)
let module_shape ?(type_checking = false) (body : A.stmt list) =
  (* the last def of an overloaded name is its implementation *)
  let last = Hashtbl.create 8 in
  List.iter (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> Hashtbl.replace last f.fname (s, f) | _ -> ()) body;
  Hashtbl.iter (fun name ((s : A.stmt), (f : A.funcdef)) ->
      if List.exists is_overload_dec f.decorators then
        error s.sloc "the overloads of %s need an implementation: a def of it without @overload after them" name) last;
  (* a function defined again (CPython keeps the later def; mypy --strict rejects it,
     [no-redef], as for a method in a class body below); overloads are answered above *)
  let plain_def (s : A.stmt) = match s.s with A.FunctionDef f when not (List.exists is_overload_dec f.decorators) -> Some f.fname | _ -> None in
  ignore (List.fold_left (fun seen (s : A.stmt) ->
      match plain_def s with
      | Some n ->
        (match List.assoc_opt n seen with
         | Some (first : A.stmt) ->
           error s.sloc "%s is defined twice in this module (first on line %d): CPython keeps the later def, and mypy --strict rejects it too (no-redef); rename one, or remove the earlier"
             n first.sloc.line
         | None -> (n, s) :: seen)
      | None -> seen) [] body);
  let pure = W.pure_expr ~cast:(fun n -> fixed_of_name n <> None) in
  let known_decorator (d : A.expr) =
    match d.desc with
    | A.Name (("dataclass" | "final"), _) | A.Call ({ desc = A.Name ("dataclass", _); _ }, [], _) -> ()
    | _ -> error d.loc "this decorator would run at import time; only @dataclass and @final are supported"
  in
  let defaults (f : A.funcdef) =
    (* what would run at import time; the shapes pure_expr lets through are checked again with
       the signature *)
    List.iter check_builtin_default (f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults);
    List.iter (fun (d : A.expr) -> if not (pure d) then check_default d) f.fargs.defaults;
    List.iter (fun d -> match d with Some (d : A.expr) when not (pure d) -> check_default d | _ -> ()) f.fargs.kw_defaults
  in
  List.iteri (fun i (s : A.stmt) ->
      match s.s with
      | A.Import _ | A.ImportFrom _ -> ()
      | A.Expr { desc = A.Constant (A.Str _); _ } when i = 0 -> ()
      | A.FunctionDef f when List.exists is_overload_dec f.decorators ->
        (* an overload's signature: its defaults are `...` *)
        List.iter (fun (d : A.expr) -> if not (is_overload_dec d) then error d.loc "an overload takes only the @overload decorator") f.decorators
      | A.FunctionDef f ->
        List.iter (fun d -> if not (is_claim d) then error d.A.loc "function decorators are not supported yet")
          (snd (split_cpp f.decorators));
        defaults f
      | A.ClassDef c ->
        List.iter known_decorator c.cdecorators;
        let enum = match c.bases with [ { desc = S.Name ("Enum" | "IntEnum" | "StrEnum" | "Flag" | "IntFlag"); _ } ] -> true | _ -> false in
        let class_own = W.assigned_names c.cbody in
        List.iter (fun n -> Hashtbl.replace class_own n ()) (W.other_bindings c.cbody);
        List.iteri (fun j (st : A.stmt) ->
            match st.s with
            | A.Expr { desc = A.Constant (A.Str _); _ } when j = 0 -> ()
            | A.Assign ([ { desc = A.Name _; _ } ], _) when enum -> ()   (* members: checked by enum_decl *)
            | A.Pass -> ()
            | (A.Assign ([ { desc = A.Name ("__slots__", _); _ } ], _) | A.AnnAssign ({ desc = A.Name ("__slots__", _); _ }, _, Some _, _)) when not enum -> ()   (* declare_slots *)
            | A.AnnAssign (_, _, None, _) -> ()
            | A.AnnAssign (_, _, Some { desc = A.Call ({ desc = A.Name ("field", _); _ }, _, kws); _ }, _) ->
              (* dataclasses.field(...): a default made by a function (default_factory: a name or
                 a lambda) is called later, by __init__ *)
              List.iter (fun (k : A.keyword) ->
                  match (k.arg, k.value.desc) with
                  | Some "default_factory", (A.Name _ | A.Lambda _) -> ()
                  | Some "metadata", A.Dict (ks, vs) ->
                    (* constants only (N5), checked again where the checker resolves them *)
                    List.iter (fun (x : A.expr) -> if not (pure x) then error x.loc "a metadata value must be a constant")
                      (List.filter_map Fun.id ks @ vs)
                  | _ -> if not (pure k.value) then error k.value.loc "a field default must be a constant") kws
            | A.AnnAssign (_, ann, Some _, _) when Class_consts.mark_of ann <> None -> ()
            | A.AnnAssign (_, _, Some v, _) -> if not (pure v) then error v.loc "a field default must be a constant"
            | A.FunctionDef f ->
              (* an Enum's static and class methods and properties: their decorators are known *)
              let known (d : A.expr) =
                (enum && (match d.desc with A.Name (("staticmethod" | "classmethod" | "property"), _) -> true | _ -> false))
                || (match d.desc with A.Name (("abstractmethod" | "abc.abstractmethod"), _) -> true | _ -> false)
                || (match d.desc with A.Name (("property" | "staticmethod" | "classmethod"), _) -> true | _ -> false) in
              (* a script class's read-only property: a getter of self alone, not a dunder *)
              if not enum then
                List.iter (fun (d : A.expr) ->
                    match d.desc with
                    | A.Name (("staticmethod" | "classmethod" as k), _) ->
                      if String.length f.fname > 1 && String.sub f.fname 0 2 = "__" then error d.loc "a @%s named %s is not supported" k f.fname;
                      if List.length (List.filter (fun (d : A.expr) -> match d.desc with A.Name (("staticmethod" | "classmethod" | "property"), _) -> true | _ -> false) f.decorators) > 1 then
                        error d.loc "a method decorated with two of @staticmethod, @classmethod and @property is not supported"
                    | A.Name ("property", _) ->
                      if String.length f.fname > 1 && String.sub f.fname 0 2 = "__" then error d.loc "a property named %s is not supported" f.fname;
                      (match f.fargs.args with
                       | [ { name = "self"; _ } ] when f.fargs.vararg = None && f.fargs.kwarg = None && f.fargs.kwonlyargs = [] -> ()
                       | _ -> error st.sloc "a property's getter takes self alone")
                    | A.Attribute ({ desc = A.Name (p, _); _ }, "setter") ->
                      if p <> f.fname then error st.sloc "@%s.setter decorates a method of another name, %s: not supported (def %s)" p f.fname p;
                      let getter (g : A.stmt) = match g.s with
                        | A.FunctionDef g -> g.fname = p && List.exists (fun (d : A.expr) -> A.is_name "property" d) g.decorators
                        | _ -> false in
                      if not (List.exists getter (List.filteri (fun i _ -> i < j) c.cbody)) then
                        error d.loc "@%s.setter needs the @property %s before it in the same class" p p;
                      if List.length f.decorators > 1 then error d.loc "a property's setter takes no other decorator";
                      (match f.fargs.args with
                       | [ { name = "self"; _ }; _ ] when f.fargs.posonlyargs = [] && f.fargs.vararg = None && f.fargs.kwarg = None && f.fargs.kwonlyargs = [] && f.fargs.defaults = [] -> ()
                       | _ -> error st.sloc "a property's setter takes self and one value")
                    | A.Attribute ({ desc = A.Name _; _ }, "deleter") -> error d.loc "a property's deleter is not supported yet"
                    | _ -> ()) f.decorators;
              let setter (d : A.expr) = (not enum) && (match d.desc with A.Attribute ({ desc = A.Name _; _ }, "setter") -> true | _ -> false) in
              List.iter (fun d -> if not (is_claim d) && not (known d) && not (setter d) then error d.A.loc "method decorators are not supported yet") f.decorators;
              (* CPython evaluates a method's default in the class body, where the class's own
                 names (a field's default, a method) hide the module's *)
              let rec own_read (x : A.expr) =
                match x.desc with
                | A.Name (n, _) when Hashtbl.mem class_own n -> Some n
                | _ -> List.find_map own_read (W.children x) in
              List.iter (fun (d : A.expr) ->
                  Option.iter (fun n ->
                      error d.loc "this default reads %s, which the class body binds: CPython reads the class's %s here (a method's default is evaluated in the class body, when the def runs); not supported yet: give the value a module-level name the class does not bind" n n)
                    (own_read d))
                (f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults);
              defaults f
            | _ -> error st.sloc "this statement in a class body would run at import time; it is not supported") c.cbody
      | _ when type_alias body s <> None -> ()
      (* an assignment to anything but names (`a, b = ...`, `T[k] = v`): a statement of the top *)
      | A.Assign (ts, _) when List.exists (fun (t : A.expr) -> match t.desc with A.Name _ -> false | _ -> true) ts -> ()
      (* a module variable, computed by the module's initialisation; an import of one of the
         program's modules, which runs that one's *)
      | _ when W.is_module_var s || W.marker_module s <> None -> ()
      (* `x: T` alone: the type of the variable that another statement of the top assigns *)
      | A.AnnAssign ({ desc = A.Name (n, _); _ }, _, None, _)
        when List.exists (fun (t : A.stmt) -> t != s && t.sloc.line < s.sloc.line && (match t.s with A.AnnAssign ({ desc = A.Name (m, _); _ }, _, _, _) -> m = n | _ -> false)) body ->
        error s.sloc "Name \"%s\" already defined: its type is written once" n
      | A.AnnAssign ({ desc = A.Name (n, _); _ }, _, None, _) when Hashtbl.mem (W.assigned_names (List.filter (fun t -> t != s) body)) n -> ()
      | A.AnnAssign ({ desc = A.Name (n, _); _ }, _, None, _) ->
        error s.sloc "module variable %s has no value: give it one (%s: T = ...), here or in a later statement of the module's top" n n
      | A.Assign (_, v) | A.AnnAssign (_, _, Some v, _) ->
        if not (pure v || W.float_special v <> None) then error v.loc "a module-level value must be a constant expression"
      | A.If _ when W.is_main_guard s <> None -> ()
      (* `if TYPE_CHECKING:`: checked for types, not run; the loader bound its imports *)
      | A.If _ when type_checking && W.type_checking_block s <> None ->
        List.iter (fun (st : A.stmt) ->
            match st.s with
            | A.Import _ | A.ImportFrom _ -> ()
            | _ -> error st.sloc "an `if TYPE_CHECKING:` block may hold imports only yet") (Option.get (W.type_checking_block s))
      (* a statement of the module's top: the initialisation runs it (Check.module_init) *)
      | _ when W.is_module_statement ~first:(i = 0) s -> ()
      | _ -> error s.sloc "this statement at module level is not supported") body

(* The kind of Enum a class is, by its base (Enum, IntEnum, StrEnum, Flag, IntFlag): None
   for a class that is not one. *)
let enum_kind_of menv (c : A.classdef) =
  match c.bases with
  | [ { desc = S.Name b; _ } ] -> (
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
      | A.Assign ([ { desc = A.Name (n, _); loc } ], v) ->
        if n <> "" && n.[0] = '_' then error loc "Enum members starting with _ are not supported";
        if n = "mro" then error loc "invalid enum member name(s) 'mro' (CPython raises ValueError)";
        let rec flag_value (e : A.expr) =
          (* R | W of earlier members, or ints *)
          match e.desc with
          | A.BinOp (a, A.BitOr, b) -> (
            match (flag_value a, flag_value b) with Some x, Some y -> Some (Int64.logor x y) | _ -> None)
          | A.Name (m, _) -> (
            match List.assoc_opt m !members with
            | Some (EInt k) -> Some k
            | _ -> Option.map (fun k -> match snd (List.nth !members k) with EInt x -> x | EStr _ -> 0L) (List.assoc_opt m !aliases))
          | A.Constant (A.Int t) -> Int64.of_string_opt t
          | _ -> None in
        (* (a member is a machine integer, whatever the size of int) *)
        let held k =
          if Syntax.Int_mode.fits k then EInt k
          else error v.loc "the Enum member %s is past the %d bits of an int (int = %d)" n (Syntax.Int_mode.word_bits ()) (Syntax.Int_mode.word_bits ()) in
        let past () = error v.loc "auto() passes the %d bits of an Enum member's value" (Syntax.Int_mode.word_bits ()) in
        let value =
          match v.desc with
          | A.Constant (A.Str x) -> EStr x
          | A.Call ({ desc = A.Name ("auto", _); _ }, [], []) when Hashtbl.find_opt menv.globals "auto" = Some (GTyping "auto") ->
            if ekind = EStrEnum then EStr (String.lowercase_ascii n)
            else if flag then begin
              (* the power of two above every value so far *)
              let top = List.fold_left (fun acc (_, x) -> match x with EInt k -> max acc k | EStr _ -> acc) 0L !members in
              let rec next p = if Int64.compare p top > 0 then p else if Int64.compare p 0L < 0 || not (Syntax.Int_mode.fits (Int64.shift_left p 1)) || Int64.compare (Int64.shift_left p 1) 0L < 0 then past () else next (Int64.shift_left p 1) in
              EInt (next 1L)
            end
            else if !last_int = Syntax.Int_mode.max_value () then past ()
            else EInt (Int64.add !last_int 1L)
          | A.Constant (A.Int t) when (match Int64.of_string_opt t with Some k -> not (Syntax.Int_mode.fits k) | None -> false) -> held (Int64.of_string t)
          | _ when flag && flag_value v <> None -> held (Option.get (flag_value v))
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
          | [ { desc = A.Name ((("staticmethod" | "classmethod" | "property") as k), _); _ } ] -> k
          | d :: _ -> error d.loc "this decorator on an Enum's method is not supported" in
        if String.length f.fname > 1 && String.sub f.fname 0 2 = "__" then begin
          if not (List.mem f.fname [ "__str__"; "__repr__" ]) then
            error st.sloc "%s in an Enum is not supported yet (__str__ and __repr__ are)" f.fname;
          if kind <> "method" || List.length f.fargs.args <> 1 || (match f.returns with Some { desc = S.Name "str"; _ } -> false | _ -> true) then
            error st.sloc "%s must be `def %s(self) -> str`" f.fname f.fname
        end;
        if List.mem f.fname [ "_missing_"; "_generate_next_value_" ] then   (* (Enum calls it by itself) *)
          error st.sloc "%s in an Enum is not supported yet" f.fname;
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
