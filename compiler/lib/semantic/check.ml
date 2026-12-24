(* SPDX-License-Identifier: MIT *)
(* The checker (specification 3, 4.1, 7.2): declares the module's classes,
   functions and constants, checks every body against the annotations with
   inference of locals (one type per variable), and produces the HIR. Only what
   is reachable from the program's roots is checked (closed world): `main`, or,
   for a module a host drives, its public names. Host APIs come from stubs.

   This file holds the checking of expressions, calls and statements, and the module
   driver (check_module). What it builds on: Context (the scope and the checker's state),
   Types, Narrow, Builtins (the builtins' facts), Format_parse, Decl (declarations) and
   Stubs. *)

module A = Syntax.Ast
module W = Syntax.Ast_walk
open Hir
open Context
open Types
open Narrow
open Builtins
open Decl

let error = Syntax.Diag.error

(* Soft operators: while a generic class's body is checked to discover the class's
   fields, an operator of a constrained type parameter with a constant yields the type
   parameter, as it does for each of its types; a body that needs this is then checked once
   per combination (monomorphise_method), where the operator's operands are concrete.
   soft_relaxed records that the body being checked needed it. *)
let soft_ops = ref false
let soft_relaxed = ref false

(* Set while one combination of a constrained generic class's __init__ is checked
   (monomorphise_method): a field declared already (`self.x: T = ...`, found for the class)
   is the combination's own declaration of it, not a second one. *)
let mono_init = ref false

(* The body checked is one for a combination of constrained type parameters (monomorphise):
   `isinstance(x, str)` of a value of one is known when compiling (static_test). *)
let in_combination = ref false
let for_combination f =
  let saved = !in_combination in
  in_combination := true;
  Fun.protect ~finally:(fun () -> in_combination := saved) f

(* The most combinations of constrained type parameters one function or method is checked and
   compiled for (check_combinations). *)
let max_combinations = 64

(* In an inference run, where a constrained generic class's __init__ sets each field it declares
   without a hint (`self.x = x * 2`): (class, field, statement). A field whose type names a type
   parameter is then a hint inference writes (`self.x: T = x * 2`), which mypy needs: it infers no
   one type for such a field (SPEC.md 3.1). *)
let generic_field_sites : (cls * string * A.loc) list ref = ref []

(* what the lowering uses of the checker *)
let new_var = new_var
let const_value = const_value
let ctor_params = ctor_params

(* A comprehension's kind and its element expressions (a dict's key and value). *)
(* The hidden locals holding the defaults of nested functions computed when their def ran. *)
let default_locals : (int, unit) Hashtbl.t = Hashtbl.create 8

let comp_form (e : A.expr) =
  match e.desc with
  | A.ListComp (x, gens) -> Some (`List, [ x ], gens)
  | A.SetComp (x, gens) -> Some (`Set, [ x ], gens)
  | A.DictComp (k, v, gens) -> Some (`Dict, [ k; v ], gens)
  | _ -> None

(* A generator expression run as a comprehension: its first iterable's conditions begin with this
   marker, found by identity (Check.desugar_comp takes it out; its loops are a generator's body) *)
let genexp_mark = A.mk (A.Constant (A.Bool true)) A.no_loc
let as_genexp : A.comprehension list -> A.comprehension list = function
  | g :: rest -> { g with ifs = genexp_mark :: g.ifs } :: rest
  | [] -> []

(* comp_form for a comprehension a statement lowers to loops: not a dict comprehension of dynamic
   code, which is the VM's dict of any keys (check_expr's A.DictComp case) *)
let comp_form_stmt (e : A.expr) =
  match e.desc with
  | A.DictComp _ | A.SetComp _ when dynamic_now () && not (mixed_now ()) -> None
  | _ -> comp_form e

(* Whether mypy types [e] as Any where Snakehead does not: getattr(x, "a") without a default (Snakehead
   knows the attribute's type, mypy's getattr gives Any), and what operates on one, which mypy
   types Any in turn (arithmetic, an attribute, an index, a method call). *)
let rec mypy_reads_as_any (e : A.expr) =
  match e.desc with
  | A.Call ({ desc = A.Name "getattr"; _ }, [ _; _ ], []) -> true
  | A.BinOp (a, _, b) -> mypy_reads_as_any a || mypy_reads_as_any b
  | A.UnaryOp ((A.Invert | A.UAdd | A.USub), a) | A.Attribute (a, _) | A.Subscript (a, _)
  | A.Call ({ desc = A.Attribute (a, _); _ }, _, _) ->
    mypy_reads_as_any a
  | _ -> false

(* Python's built-in functions and exceptions the subset does not have: named in the message
   of a call of one, rather than "unknown function" *)
let python_builtin_functions =
  [ "aiter"; "anext"; "ascii"; "breakpoint"; "callable"; "classmethod";
    "compile"; "complex"; "delattr"; "dir"; "globals"; "hasattr"; "help"; "input"; "locals";
    "memoryview"; "object"; "open"; "property"; "slice"; "staticmethod"; "vars" ]

let python_builtin_exceptions = [ "BaseExceptionGroup"; "ExceptionGroup" ]

(* `x in flags`, found inside check_compare's `in` case *)
exception Flag_in of expr

(* getattr()/hasattr() with a name that is not a literal: reflection's *)
exception Computed of A.expr * A.expr * A.expr option

(* The place of the vars(o) call a for loop iterates at once, while its iterable is checked:
   vars() is accepted only there (R6). *)
let vars_at : A.loc option ref = ref None

(* -- match statements: the syntax they are checked as ------------------------------ *)

(* A step of a case's pattern, in order: a test of the subject, or a statement naming a part of
   it, true for a capture (bound only once every test passed) and false for a hidden local that
   later tests read. *)
type mstep = MTest of A.expr | MLet of A.stmt * bool

let a_name n (l : A.loc) = A.mk (A.Name n) l
let a_call f args (l : A.loc) = A.mk (A.Call (a_name f l, args, [])) l
let a_cmp a op b (l : A.loc) = A.mk (A.Compare (a, [ op ], [ b ])) l
let a_int k (l : A.loc) = A.mk (A.Constant (A.Int (string_of_int k))) l
let a_assign n v (l : A.loc) = { A.s = A.Assign ([ a_name n l ], v); sloc = l }
let a_if c b o (l : A.loc) = { A.s = A.If (c, b, o); sloc = l }

let a_and xs (l : A.loc) = match xs with [ x ] -> x | _ -> A.mk (A.BoolOp (A.And, xs)) l
let a_or xs (l : A.loc) = match xs with [ x ] -> x | _ -> A.mk (A.BoolOp (A.Or, xs)) l

(* The statements a case's steps are: each run of tests an `if` around the steps after it,
   [inner] where every test passed. A | pattern's flag is tested by itself, for the narrowing
   recorded with it (match_narrowing) and for Defassign, which follows it. *)
let nest_steps (steps : mstep list) (inner : A.stmt list) (l : A.loc) =
  let flag (e : A.expr) = match e.desc with A.Name n -> Hidden.is_matched_alt n | _ -> false in
  let rec nest = function
    | [] -> inner
    | MLet (s, _) :: r -> s :: nest r
    | MTest e :: r when flag e -> [ a_if e (nest r) [] l ]
    | (MTest _ :: _) as r ->
      let rec take acc = function MTest e :: r when not (flag e) -> take (e :: acc) r | r -> (List.rev acc, r) in
      let ts, r = take [] r in
      [ a_if (a_and ts l) (nest r) [] l ] in
  nest steps

(* Whether a pattern always matches a value of its subject's type (once its class tests pass):
   captures and wildcards. *)
let rec irrefutable (p : A.pattern) =
  match p.p with
  | A.MatchAs (None, _) -> true
  | A.MatchAs (Some q, _) -> irrefutable q
  | A.MatchOr qs -> List.exists irrefutable qs
  | _ -> false

(* the Enum a name refers to: `Color` in len(Color) and `for c in Color` *)
let enum_named fs (e : A.expr) =
  match e.desc with
  | A.Name n -> ( match global_of fs n with Some (GEnum en) -> Some en | _ -> None)
  | _ -> None

(* An Enum's class where a built-in or a display takes an iterable (list(Color), sorted(Color),
   zip(Color, xs), [*Color]): the list of its members, [c for c in Color] *)
let enum_as_list fs (e : A.expr) =
  if enum_named fs e = None then e
  else
    let v = A.mk (A.Name Hidden.elt) e.loc in
    { e with desc = A.ListComp (v, [ { A.target = v; iter = e; ifs = [] } ]) }

(* Whether the members of an Enum order as their values do (an IntEnum's, a StrEnum's), by which
   sorted(), min() and max() of them take the key below *)
let value_ordered = function
  | TEnum en -> (en.ekind = EIntEnum || en.ekind = EStrEnum)
                && not (List.exists (fun (n, _) -> List.mem n [ "__lt__"; "__gt__" ]) en.emethods)
  | _ -> false

let value_key loc =
  let x = { A.name = Hidden.key; annotation = None; aloc = loc } in
  let args = { A.posonlyargs = []; args = [ x ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
  { A.arg = Some "key"; kloc = loc; value = A.mk (A.Lambda (args, A.mk (A.Attribute (A.mk (A.Name Hidden.key) loc, "value")) loc)) loc }

(* -- expressions ------------------------------------------------------------------ *)

(* Every value of a fixed-width type reads as an int or a float (it is one in CPython: i32
   derives from int); check_expr_ keeps it, for assignment targets. *)
(* The traceback module's surface narrower than CPython's (stdlib/traceback.py, SPEC.md 4.2):
   each part left out is a labelled error rather than a missing name or a type error (its missing
   names: Front.no_name). *)
let traceback_not_yet ?(hint = "") loc what =
  error loc "%s is not supported by Snakehead yet (SPEC.md 4.2)%s" what (if hint = "" then "" else ": " ^ hint)

let is_frame_summary (c : cls) = c.cname = "FrameSummary" && c.cmod = "traceback"

(* A call of the module's function [fn]: no file argument, and not the (type, value, tb) form *)
let traceback_call loc (fn : func) (args : A.expr list) (kws : A.keyword list) =
  if fn.fmod = "traceback" then begin
    List.iter (fun (k : A.keyword) ->
        if k.arg = Some "file" then traceback_not_yet ~hint:"it writes to sys.stderr" k.kloc (Printf.sprintf "traceback.%s's file argument" fn.name)) kws;
    if List.mem fn.name [ "format_exception"; "print_exception" ] && List.length args > 1 then
      traceback_not_yet ~hint:"pass the exception alone" loc (Printf.sprintf "traceback.%s(type, value, tb)" fn.name)
  end

(* A FrameSummary compared with a tuple, which CPython compares as (filename, lineno, name, line) *)
let frame_summary_tuple loc (x : expr) (y : expr) =
  match (x.ty, y.ty) with
  | TClass c, TTuple _ | TTuple _, TClass c when is_frame_summary c ->
    traceback_not_yet ~hint:"compare its attributes" loc "comparing a FrameSummary with a tuple"
  | _ -> ()

(* A FrameSummary's attribute CPython has and this one has not *)
let frame_summary_attribute loc (c : cls) attr =
  if is_frame_summary c && List.mem attr [ "end_lineno"; "colno"; "end_colno"; "locals" ] then
    traceback_not_yet loc (Printf.sprintf "FrameSummary.%s" attr)

(* Each module's AST body, by C++ module name: another member's check may follow one of its
   classes first (ensure_fields in an import cycle), and W.module_body must then be that
   module's body (its names, its global declarations). Filled as each module's phases begin. *)
let module_bodies : (string, A.stmt list) Hashtbl.t = Hashtbl.create 8

(* The set constants of each, made when the first is met (Ast_walk.shared_sets) *)
let module_sets : (string, (string list, A.expr list) Hashtbl.t) Hashtbl.t = Hashtbl.create 8

(* A read of this module's variable where the def or class statement runs: a parameter's or a
   field's default, a decorator. CPython would read it when the statement runs; Snakehead does
   not support that yet. (A cycle declares its variables earlier, so the read is found to be the
   module's own by its name rather than by the name's absence from the scope.) *)
let def_time_var_read loc n =
  Def_defaults.turn_out_computed ();
  let field = !Decl.in_field_default in
  let where = if field then "a field's default" else "a default value" in
  let read_later =
    if field then Printf.sprintf "make the field with field(default_factory=lambda: %s), or default it to None and set it in __post_init__" n
    else Printf.sprintf "read it in the body (a default of None, then `x = %s if x is None else x`)" n in
  match W.final_value n with
  | Some { desc = A.Tuple _; _ } ->
    (* only a Final of a scalar is a constant (Ast_walk.final_scalar) *)
    error loc "module variable %s read where the def or class statement runs (%s): not supported yet; %s is Final, but only a Final of an int, float, bool or str is a constant yet, so a tuple is a variable here: write the tuple itself in the default, or %s" n where n read_later
  | Some _ ->
    (* `NOREG: Final = Reg(-1)` is Final, but a call is computed when the module is
       initialised, so it is a variable here *)
    error loc "module variable %s read where the def or class statement runs (%s): not supported yet; %s is Final, but its value is not a constant of literals, names and operators (a call is computed when the module is initialised), so it is a variable here: %s" n where n read_later
  | None ->
    error loc "module variable %s read where the def or class statement runs (%s): not supported yet: make %s a Final constant, or %s" n where n read_later

(* The scope of the module's top being checked (module_init): its except clauses' `as` names are
   module variables in CPython (clause_name_read). *)
let top_scope : fscope option ref = ref None

(* The generator expressions of dynamic code that are used up where they stand (Check.dyn_genexp), by
   module and place. Lifetime: the process. *)
let used_up : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 8

(* The names of the comprehensions' `for t in enumerate(xs)` being checked, whose loop is written to
   assign t (a count and an element): each the comprehension's own variable (assign_var) *)
let comp_pairs : string list ref = ref []

(* A computed name does not find an attribute that an object may have over its class's: an error
   where the class of the object, one above it or one below it has one. The operations by name so
   far are checked again once every module is (recheck_attributes): a class below may be in one
   checked later. Lifetime: one run of the checker. *)
let reflect_checks : (string * loc * string * cls) list ref = ref []

let no_object_values loc what (c : cls) =
  let has (k : cls) = List.exists (fun (f : field) -> is_instance_attribute k f.fname) k.fields in
  match List.find_opt has (List.map generic_of (strict_ancestors c) @ subtree c) with
  | Some k -> error loc "%s of a %s is not supported yet: %s has an attribute that objects are given over the class's" what c.cname k.cname
  | None -> ()

(* What was narrowed where each `:=` of the unit being checked was first met: some forms check an
   operand more than once, and binding x ends what the value of `x := x.next` is read under. *)
let objects_variant n =
  let n = match n with "bisect" -> "bisect_right" | "insort" -> "insort_right" | n -> n in
  "_" ^ n ^ "_objects"

let first_met : (A.loc, (int * ty) list) Hashtbl.t = Hashtbl.create 8

(* Of the defs written for a parameter of Iterable, Sequence or Mapping (read_call), by module and place: those a
   call was given to, and those left out for an error in their body, with it *)
let read_called : (string * A.loc, A.loc) Hashtbl.t = Hashtbl.create 8
let read_failed : (string * A.loc, A.loc * string) Hashtbl.t = Hashtbl.create 8

let forget_met (es : A.expr list) =
  let rec go (e : A.expr) =
    (match e.desc with A.NamedExpr _ -> Hashtbl.remove first_met e.loc | _ -> ());
    List.iter go (W.children e) in
  if !W.any_walrus then List.iter go es

(* the names whose first `:=` is being typed (bound_in_unit) *)
let typing : string list ref = ref []

(* Whether an instance of [fkey] for [tys], about to be checked, is one of a chain with no end:
   the function is being checked ten times already, each inside the one before for a deeper type
   (def f(x): f([x])). *)
let endless fkey (tys : ty list) =
  let rec depth (t : ty) =
    let d = ref 0 in
    ignore (Types.map_ty (fun u -> d := max !d (1 + depth u); u) t);
    !d in
  let deepest tys = List.fold_left (fun d t -> max d (depth t)) 0 tys in
  let rec chain n d = function
    | [] -> false
    | i :: rest when i.Implicit.fkey <> fkey -> chain n d rest
    | i :: rest -> let e = deepest (List.map snd i.Implicit.args) in e < d && (n = 1 || chain (n - 1) e rest) in
  chain 10 (deepest tys) !Implicit.stack

(* Whether a display with nothing expected holds Anys: in a dynamic module, but not where types are
   inferred *)
let any_display = ref false
let stmt_call : A.expr option ref = ref None   (* the expression that is the statement being checked *)
let displays_any expected = dynamic_now () && (expected <> None || !any_display || not (mixed_now ()))

(* What a value of type `T | Any` (Hir.TMaybe) raises for None in the arguments of a built-in
   function being checked: by the argument, as written *)
let settles : (A.expr * none_use) list ref = ref []

(* CPython's text where a built-in function [n] is given None as its argument [k] of [count];
   None where it takes None *)
let none_argument n k count =
  let iterable = Some "'NoneType' object is not iterable" and index = Some "'NoneType' object cannot be interpreted as an integer" in
  match n with
  | "len" -> Some "object of type 'NoneType' has no len()"
  | "int" when count = 1 -> Some "int() argument must be a string, a bytes-like object or a real number, not 'NoneType'"
  | "int" when k = 0 -> Some "int() can't convert non-string with explicit base"
  | "int" -> index
  | "float" -> Some "float() argument must be a string or a real number, not 'NoneType'"
  | "ord" -> Some "ord() expected string of length 1, but NoneType found"
  | "abs" -> Some "bad operand type for abs(): 'NoneType'"
  | "round" when k = 0 -> Some "type NoneType doesn't define __round__ method"
  | "chr" | "hex" | "oct" | "bin" | "range" -> index
  | "sum" | "sorted" | "any" | "all" | "iter" | "enumerate" | "list" | "tuple" | "set" | "frozenset" | "dict" when k = 0 -> iterable
  | "min" | "max" when count = 1 -> iterable
  (* (%T: the type it is of otherwise, as the arguments it is compared with are) *)
  | "min" | "max" ->
    let sign = if n = "min" then "<" else ">" in
    Some (Printf.sprintf (if k = 0 then "'%s' not supported between instances of '%%T' and 'NoneType'"
                          else "'%s' not supported between instances of 'NoneType' and '%%T'") sign)
  | "map" | "filter" when k > 0 -> iterable
  | "zip" -> iterable
  | "reversed" -> Some "'NoneType' object is not reversible"
  | "next" when k = 0 -> Some "'NoneType' object is not an iterator"
  | _ -> None

(* A text of [none_argument], split where the type's name goes (%T) *)
let split_on_type s =
  let rec go i =
    if i + 1 >= String.length s then [ s ]
    else if s.[i] = '%' && s.[i + 1] = 'T' then [ String.sub s 0 i; String.sub s (i + 2) (String.length s - i - 2) ]
    else go (i + 1) in
  go 0

(* A type's name in CPython's messages *)
let type_word (t : ty) =
  let n = ty_name t in
  match String.index_opt n '[' with Some i -> String.sub n 0 i | None -> n

(* [f ()] with these [uses] of the arguments (settles) *)
let settling uses f =
  let saved = !settles in
  settles := uses @ saved;
  Fun.protect ~finally:(fun () -> settles := saved) f

let pool_module = "concurrent.futures.thread"

(* gc's, of stdlib/gc.py *)
let gc_function name (f : func) = f.fmod = "gc" && f.name = name && Stdmods.is_std_module "gc" && !cur_mod <> "gc"
let collected_count loc =
  error loc "gc.collect() can only be a statement of its own: the number CPython returns is of the objects its reference counts left over, which Snakehead does not have"

let collections_held loc =
  Syntax.Diag.warn Syntax.Diag.May_diff loc ~hint:"call gc.enable() again soon, or gc.collect() now and then"
    "after gc.disable() nothing the program lets go of is freed, where CPython still frees what no reference is left to"
(* The statements check_stmt_ is in that call a function that never returns *)
let never_checked : A.stmt list ref = ref []
(* Whether the program has a class defined inside another, whose __qualname__ is not its __name__ *)
let inner_classes () = List.exists (fun (c : cls) -> Syntax.Nested.is_inner c.cname) !all_classes

(* a.B of an object, where B is a class defined inside its class *)
let rec of_inner_class loc (c : cls) attr =
  let full = c.cname ^ "." ^ attr in
  if List.exists (fun (k : cls) -> k.cmod = c.cmod && k.cname = full) !all_classes then
    error loc "%s is a class defined inside %s, which is read from an object only as self.%s in a method yet: write %s" attr c.cname attr full;
  Option.iter (fun b -> of_inner_class loc b attr) c.base

(* (Crossing.ask: where the parts of this knot ask one another) *)
let rec check_expr fs ?expected (e : A.expr) : expr =
  Crossing.ask fs (Expr (e, expected)) (fun () ->
      let x = checked fs ?expected e in
      (match x.e with Call (Func f, _, _) when gc_function "collect" f -> collected_count x.loc | _ -> ());
      none_of_call ?expected x)

(* An object whose class has a __call__ where a Callable is expected (or a union of one and other types, none of
   them the object's): its bound __call__, or where that takes other parameters (more, with defaults) the lambda
   calling it. The object is read now. *)
and callable_wanted fs ?expected (x : expr) =
  match expected, x.ty with
  | Some (TFunc (pts, r) | TOptional (TFunc (pts, r))), TClass c when not (dynamic_now ()) && find_method c "__call__" <> None -> as_callable fs x c pts r
  | Some (TUnion ts), TClass c when not (dynamic_now ()) && find_method c "__call__" <> None && not (List.exists (fun t -> assignable ~target:t x.ty) ts) -> (
    match List.find_opt (function TFunc _ -> true | _ -> false) ts with
    | Some (TFunc (pts, r)) -> as_callable fs x c pts r
    | _ -> x)
  | _ -> x

and as_callable fs (x : expr) (c : cls) pts r =
  let loc = x.loc in
  let m = Option.get (find_method c "__call__") in
  let own = List.map (fun p -> member_ty c p.pty) m.msig.params and ret = member_ty c m.msig.ret in
  (* (a type parameter that this argument is to give) *)
  let rec open_ = function
    | TVar n -> String.contains n '\''
    | t -> has_type_var t && List.exists open_ (match t with
        | TList t | TSet t | TOptional t | TMaybe t | TIter t -> [ t ]
        | TDict (a, b) -> [ a; b ]
        | TTuple ts | TUnion ts -> ts
        | TFunc (ps, r) -> r :: ps
        | _ -> []) in
  let same = List.length own = List.length pts && List.for_all2 (fun o t -> open_ t || equal_ty o t) own pts && (open_ r || equal_ty r ret) in
  let pts = if List.length own >= List.length pts then List.mapi (fun i t -> if open_ t then List.nth own i else t) pts else pts in
  let r = if open_ r then ret else r in
  if same && m.mast.type_params = [] && method_overloads c m = None && not (is_class_level m) && not (implicit_meth m)
     && List.for_all (fun p -> p.pkind = Positional && p.pdefault = None) m.msig.params then
    mk (BoundMethod (x, m)) (TFunc (own, ret)) loc
  else
    let recv = "__snakehead_self" in
    let outer = check_lambda fs ~expected:(TFunc ([ x.ty ], TFunc (pts, r))) loc
        { A.posonlyargs = []; args = [ { A.name = recv; annotation = None; aloc = loc } ]; vararg = None;
          kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] }
        (* (the inner lambda one column on, as a host's method's: field_access) *)
        (host_lambda_ast { loc with col = loc.col + 1 } (List.length pts) (fun args -> A.mk (A.Call (A.mk (A.Name recv) loc, args, [])) loc)) in
    mk (CallValue (outer, [ x ], [ 0 ])) (TFunc (pts, r)) loc

(* an expression that is a statement: a call of it may return nothing *)
and check_statement fs ?expected (e : A.expr) : expr = Crossing.ask fs (Expr (e, expected)) (fun () -> checked fs ?expected e)

and checked fs ?expected (e : A.expr) : expr =
  let outer = !Types.scope in
  Types.scope := Some fs;
  let x = widen (check_expr_ fs ?expected e) in
  if outer <> None then Types.scope := outer;
  let x = callable_wanted fs ?expected x in
  match !settles with
  | [] -> x
  | l ->
    match x.e, List.assq_opt e l with
    | Widen { ty = TMaybe t; _ }, Some (Raises text) -> settle (Raises (String.concat (type_word t) (split_on_type text))) x
    | _, Some use -> settle use x
    | _, None -> x

(* A call that returns nothing, as a value of dynamic code (x = f(), [print(v) for v in xs],
   f() is None): the call made, then None. Not where a None is what is expected: the return of a
   function that returns None, which gives the call itself. *)
and none_of_call ?expected (x : expr) =
  match x.e with
  | (Call _ | CallValue _) when x.ty = TNone && expected <> Some TNone && dynamic_now () ->
    let res = new_var Hidden.genexpr TAny in
    mk (Comp ([ mk_stmt (ExprStmt x) x.loc; mk_stmt (Assign (res, to_any x.loc (mk None_ TNone x.loc))) x.loc ], res)) TAny x.loc
  | _ -> twinned ?expected x

(* A typed module's Enum member that typed code gives dynamic code is its twin's there (Enum_twins),
   whatever is done with it; and the twin's class, which a function of dynamic code may give, is the
   Enum in typed code. *)
and twinned ?expected (x : expr) =
  match x.ty with
  (* (a member that is an int or a str as well, where a hint names its class: its operators, its
     methods and its comparisons are found when they run) *)
  | TClass c when dynamic_now () && c.cmod <> Dynamic.enum_module && Hashtbl.mem Types.dynamic_mods c.cmod && Dynamic.is_value_enum c
                  && (match expected with Some (TClass _ | TOptional _) -> false | _ -> true) -> to_any x.loc x
  | _ ->
  if Hashtbl.length Enum_twins.mods = 0 || Hashtbl.mem Enum_twins.mods !cur_mod then x
  else match x.ty with
    | TEnum en when dynamic_now () && Enum_twins.has_twin en && (match expected with Some (TEnum _) -> false | _ -> true) -> to_any x.loc x
    | TClass _ when not (dynamic_now ()) -> (
      match twin_enum x.ty with
      | Some en -> dyn_to x.loc ~target:(TEnum en) (to_any x.loc x)
      | None -> x)
    | _ -> x

(* [e] for a dynamic operation: a display is made of Anys, not made typed and then copied *)
and check_any fs (e : A.expr) : expr = match e.desc with
  | A.List _ | A.Tuple _ | A.Set _ | A.Dict _ | A.ListComp _ | A.SetComp _ | A.DictComp _ when mixed_now () -> check_expr fs ~expected:TAny e
  | _ -> check_expr fs e

and check_expr_ fs ?expected (e : A.expr) : expr =
  let x = check_expr_into fs ?expected e in
  match (x.e, x.ty) with
  | Call ((Func _ | Method _), _, _), TNone when mixed_now () && (match !stmt_call with Some s -> s != e | None -> true) ->
    (* the None that a call gives, as a value of dynamic code: the call, then the value *)
    let v = new_var (Hidden.shorter_value e.loc) TAny in
    Hashtbl.replace fs.vars v.vname v;
    let first = mk_stmt (ExprStmt x) e.loc in
    let second = mk_stmt (Assign (v, to_any e.loc (mk None_ TNone e.loc))) e.loc in
    mk (Comp ([ first; second ], v)) TAny e.loc
  | _ -> x

and check_expr_into fs ?expected (e : A.expr) : expr =
  (match e.desc with
   | A.Attribute (_, x) when Anys.lost ("field:" ^ x) -> error e.loc "%s" Anys.cascade
   | _ -> ());
  (* what a hint gives the whole value is its parts' too, not the operands' or arguments' *)
  match e.desc with
  | _ when !into_hinted = Unknown -> check_expr_at fs ?expected e
  | A.Call ({ desc = A.Name "next"; _ }, [ _; _ ], []) -> check_expr_at fs ?expected e   (* (its default) *)
  | A.Constant _ | A.Name _ | A.List _ | A.Tuple _ | A.Set _ | A.Dict _ | A.IfExp _ | A.BoolOp _ | A.Lambda _ | A.Starred _
  | A.ListComp _ | A.SetComp _ | A.DictComp _ | A.GeneratorExp _ -> check_expr_at fs ?expected e
  | _ -> into_ Unknown (fun () -> check_expr_at fs ?expected e)

and check_expr_at fs ?expected (e : A.expr) : expr =
  match e.desc with
  | A.List _ | A.Tuple _ | A.Set _ | A.Dict _ | A.ListComp _ | A.SetComp _ | A.DictComp _
    when expected = None && mixed_now () && not !any_display -> (
    (* a display whose parts have no one type holds Anys *)
    let rec functions = function
      | TFunc _ -> true
      | TList t | TDict (_, t) | TSet t -> functions t
      | TTuple ts -> List.exists functions ts
      | _ -> false in
    (* (or functions: one taken out of it could not become an Any, Types.to_any) *)
    try let x = into_ (Inferred None) (fun () -> check_display fs e) in
      if functions x.ty then error e.loc "a display of functions" else x
    with Syntax.Diag.Error _ ->
      Anys.suspect := None;
      any_display := true;
      Fun.protect ~finally:(fun () -> any_display := false) (fun () -> check_display fs e))
  | _ -> check_display fs ?expected e

and check_display fs ?expected (e : A.expr) : expr =
  let loc = e.loc in
  let expected = match expected with Some (TMaybe t) -> Some (or_none t) | e -> e in
  (* a lambda or a function's name where `str | Callable[...]` is expected: as the Callable *)
  let expected = match expected, e.desc with
    | Some (TUnion ts), (A.Lambda _ | A.Name _) -> (match List.find_opt (function TFunc _ -> true | _ -> false) ts with Some f -> Some f | None -> expected)
    | _ -> expected in
  match e.desc with
  | A.Constant c -> literal loc c
  | A.Name n when (match (expected, Hashtbl.find_opt fs.menv.globals n) with
      | Some (TFunc _ | TOptional (TFunc _)), Some (GFunc f) -> f.fast.type_params <> [] && global_of fs n <> None
      | _ -> false) -> (
    (* a generic function as a value: its type arguments from the function type expected *)
    match (expected, global_of fs n) with
    | Some (TFunc (pts, r) | TOptional (TFunc (pts, r))), Some (GFunc fn) -> generic_ref fs loc fn pts r
    | _ -> assert false)
  | A.Name n when (match expected with Some (TFunc (pts, _) | TOptional (TFunc (pts, _))) -> with_defaults fs n pts | _ -> false) ->
    (* a function with default values where a Callable of fewer parameters is expected, as mypy
       accepts it: the lambda that calls it with the parameters given, its defaults the others *)
    let pts = match expected with Some (TFunc (pts, _) | TOptional (TFunc (pts, _))) -> pts | _ -> [] in
    (* the function read now, into a local of its own that the lambda captures by value: the
       variable may be assigned another def later (a loop's), which CPython's function object
       passed here does not follow *)
    let params = Option.get (with_defaults_params fs n) in
    let f = check_name fs loc n in
    let fv = new_var (Hidden.shorter_fn loc) f.ty in
    Hashtbl.replace fs.vars fv.vname fv;
    fs.local_funcs <- (fv.vid, params) :: fs.local_funcs;
    let xs = List.mapi (fun k _ -> { A.name = Hidden.shorter_arg k; annotation = None; aloc = loc }) pts in
    let args = { A.posonlyargs = []; args = xs; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
    let call = A.mk (A.Call (A.mk (A.Name fv.vname) loc, List.map (fun (x : A.arg) -> A.mk (A.Name x.name) loc) xs, [])) loc in
    let c = check_lambda fs ?expected loc args call in
    let cv = new_var (Hidden.shorter_value loc) c.ty in
    Hashtbl.replace fs.vars cv.vname cv;
    (* ids in order (Cpp_shape.place declares a local at the first statement by id) *)
    let first = mk_stmt (Assign (fv, f)) loc in
    let second = mk_stmt (Assign (cv, c)) loc in
    mk (Comp ([ first; second ], cv)) c.ty loc
  | A.Name n when (match expected with Some (TFunc _ | TOptional (TFunc _)) -> true | _ -> false) && class_as_callable fs n ->
    (* a class where a Callable is expected (defaultdict(list), key=str): the lambda calling it *)
    let pts, r = match expected with Some (TFunc (pts, r) | TOptional (TFunc (pts, r))) -> (pts, r) | _ -> assert false in
    let xs = List.mapi (fun k _ -> { A.name = Hidden.shorter_arg k; annotation = None; aloc = loc }) pts in
    let args = { A.posonlyargs = []; args = xs; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
    let body = match (n, r) with
      | ("list" | "dict" | "set" | "int" | "float" | "str" | "bool"), _ when pts = [] && builtin_name fs n -> A.mk (default_value loc n) loc
      | _ -> A.mk (A.Call (e, List.map (fun (x : A.arg) -> A.mk (A.Name x.name) loc) xs, [])) loc in
    check_lambda fs ?expected loc args body
  | A.Name n when n = Dynamic.stub_name -> dyn "builtin:unbound" (Option.value expected ~default:TAny) loc []
  | A.Call ({ desc = A.Name n; _ }, { desc = A.Name c; _ } :: args, []) when n = Dynamic.member_call -> (   (* a member made (Dynamic.enums) *)
    match global_of fs c with
    | Some (GClass c) -> construct fs loc c args []
    | _ -> error loc "%s is not a class" c)
  | A.Name n when n = Dynamic.unbound_name -> dyn "builtin:unbound" TAny loc []
  (* a built-in type as a value of dynamic code: its type object, which a call makes a value of *)
  | A.Name (("int" | "float" | "str" | "bool" | "list" | "dict" | "tuple" | "set" | "frozenset" | "object" | "range" | "type" | "bytes" | "bytearray") as n)
    when dynamic_now () && builtin_name fs n && (match expected with Some (TFunc _) -> false | _ -> true) ->
    dyn "builtin:typeobj" TAny loc [ mk (Str n) TStr loc ]
  | A.Name n -> check_name fs loc n
  | A.Call ({ desc = A.Name n; _ }, [ a; b ], []) when Dynamic.inplace_op n <> None ->
    let x = as_bound (check_any fs a) in
    dyn (Option.get (Dynamic.inplace_op n)) TAny loc [ x; as_bound (check_any fs b) ]
  | A.Call ({ desc = A.Name n; _ }, [ a ], []) when n = Dynamic.members_name || (n = "dir" && late_name () && builtin_name fs "dir") ->
    dyn (if n = "dir" then "builtin:dir" else "builtin:members") TAny loc [ to_any a.loc (check_expr fs a) ]
  | A.Call ({ desc = A.Name n; _ }, [ x ], []) when n = Cdata_check.release_name -> Cdata_check.released loc (check_expr fs x)
  | A.Call ({ desc = A.Name n; _ }, args, []) when n = Enum_twins.twin_call ->
    dyn "builtin:enum_twin" TNone loc (List.map (fun (a : A.expr) -> to_any a.loc (check_expr fs a)) args)
  | A.Call ({ desc = A.Name n; _ }, args, []) when n = Dynamic.answer_name || n = Dynamic.peek_name ->
    dyn (if n = Dynamic.peek_name then "builtin:peek" else "builtin:answer") TAny loc (List.map (fun (a : A.expr) -> to_any a.loc (check_expr fs a)) args)
  | A.Call ({ desc = A.Name n; _ }, [ a ], []) when n = Dynamic.bound_name || (n = "vars" && late_name () && builtin_name fs "vars") ->
    dyn (if n = "vars" then "builtin:vars" else "builtin:bound?") TAny loc [ to_any a.loc (check_expr fs a) ]
  | A.Call ({ desc = A.Name n; _ }, [ a ], []) when List.exists (fun (_, i) -> i = n) Dynamic.items_names ->
    let t = fst (List.find (fun (_, i) -> i = n) Dynamic.items_names) in
    dyn_to loc ~target:(TList t) (dyn "builtin:list*1" TAny loc [ check_expr fs a ])
  | A.Call ({ desc = A.Name n; _ }, [ a ], []) when n = Dynamic.to_float_name || n = Dynamic.to_int_name ->
    dyn_to loc ~target:(if n = Dynamic.to_int_name then TInt else TFloat) (check_expr fs a)
  | A.Attribute ({ desc = A.Call ({ desc = A.Name "type"; _ }, [ a ], []); _ }, ("__name__" | "__qualname__"))
    when dynamic_now () && builtin_name fs "type" && (check_expr fs a).ty = TAny ->
    dyn "builtin:typename" TStr loc [ as_bound (check_any fs a) ]
  | A.Attribute ({ desc = A.Call ({ desc = A.Name "type"; _ }, [ a ], []); _ }, ("__name__" | "__qualname__"))
    when (not (dynamic_now ())) && builtin_name fs "type" && W.walrus_in a = []
         && (match (check_expr fs a).ty with TUnion _ -> true | TOptional t -> (match t with TClass _ -> false | _ -> true) | _ -> false) ->
    union_type_name fs loc (as_bound (check_expr fs a))
  | A.Attribute (base, attr) -> check_attribute fs loc base attr
  | A.Call ({ desc = A.Name "set"; _ }, [], []) when (match expected with Some (TSet _) -> builtin_name fs "set" | _ -> false) ->
    call_builtin_ SetLit (Option.get expected) loc [] []
  | A.Call ({ desc = A.Name "dict"; _ }, [], []) when (match expected with Some (TDict _) -> builtin_name fs "dict" | _ -> false) ->
    call_builtin_ DictLit (Option.get expected) loc [] []
  | A.Call ({ desc = A.Name "frozenset"; _ }, args, kws) when builtin_name fs "frozenset" && not (dynamic_now ()) ->
    builtin_frozenset fs ?expected loc args kws
  | A.Call ({ desc = A.Name ("set" | "dict"); _ }, [], []) when expected = None && not (displays_any None) ->
    error loc "an empty set or dict needs a type: annotate the variable (s: set[int] = set())"
  | A.Call ({ desc = A.Name "next"; _ }, [ g; d ], []) when (match expected with Some (TFloat | TOptional TFloat) -> true | Some (TUnion ts) -> List.mem TFloat ts && not (List.mem TInt ts) | _ -> false)
         && builtin_name fs "next" && not (dynamic_now ()) ->
    builtin_next fs ~float:true loc [ g; d ] []
  | A.Call (f, args, kws) -> check_call fs ?expected loc f args kws
  | A.BinOp (a, op, b) -> check_binop_expr fs ?expected loc a op b
  | A.UnaryOp (A.USub, { desc = A.Constant (A.Int s); _ }) when least_literal s -> mk (Int (Syntax.Int_mode.min_value ())) TInt loc
  | A.UnaryOp (op, a) -> check_unary fs loc op a
  | A.BoolOp (op, vs) ->
    let dyn_vs = if dynamic_now () then Some (List.map (fun v -> as_bound (check_any fs v)) vs) else None in
    (match dyn_vs with
    | Some cs when not (List.for_all (fun (c : expr) -> c.ty = TBool) cs) ->
      (* a and b of dynamic code: the first operand that decides, as CPython gives it (each
         later operand evaluated only while the earlier ones have not decided) *)
      let res = new_var Hidden.boolop TAny in
      res.cname_ <- Hidden.boolop_cpp loc;
      let cur = mk (Local res) TAny loc in
      let rec chain = function
        | [] -> []
        | (c : expr) :: rest ->
          let set = mk_stmt (Assign (res, to_any c.loc c)) c.loc in
          if rest = [] then [ set ]
          else
            let t = dyn "truth" TBool loc [ cur ] in
            let go_on = if op = A.And then t else mk (Not t) TBool loc in
            [ set; mk_stmt (If (go_on, chain rest, [])) loc ] in
      mk (Comp (chain cs, res)) TAny loc
    | Some cs -> mk (if op = A.And then And cs else Or cs) TBool loc
    | None ->
    let first, rest = List.hd vs, List.tl vs in
    let entry = fs.narrowed in
    drop_rebound fs [ first ];
    let x = check_expr fs ?expected first in
    if x.ty <> TBool then begin
      restore fs entry;
      operand_value fs ?expected loc op first x (match rest with [ b ] -> b | _ -> { e with desc = A.BoolOp (op, rest) })
    end else
    (* a later operand sees what the earlier ones narrow, as in a condition (check_cond):
       `x is not None and x.v > 0` as a value too *)
    let saved = entry in
    let vs = List.map (fun (v : A.expr) ->
        if v != first then drop_rebound fs [ v ];
        let c = if v == first then x else check_expr fs v in
        if c.ty = TBool then fs.narrowed <- (if op = A.And then fst else snd) (narrowings fs c) @ fs.narrowed;
        c) vs in
    restore fs saved;
    List.iter (fun (v : expr) -> if v.ty <> TBool then error v.loc "`and`/`or` on a %s is not supported outside a condition" (ty_name v.ty)) vs;
    mk (if op = A.And then And vs else Or vs) TBool loc)
  (* type(x) is T of an Any of dynamic code, T a built-in type (one of the program's, or a
     variable, is compared as any two type objects: another class may have its name) *)
  | A.Compare ({ desc = A.Call ({ desc = A.Name "type"; _ }, [ a ], []); _ }, [ (A.Is | A.IsNot | A.Eq | A.NotEq) as op ], [ { desc = A.Name t; _ } ])
    when dynamic_now () && builtin_name fs "type" && builtin_name fs t && (check_expr fs a).ty = TAny ->
    let r = dyn "builtin:typeis" TBool loc [ as_bound (check_any fs a); mk (Str t) TStr loc ] in
    if op = A.IsNot || op = A.NotEq then mk (Not r) TBool loc else r
  | A.Compare (a, ops, cs) -> check_compare fs loc a ops cs
  | A.IfExp (t, b, o) -> check_ifexp fs ?expected loc t b o
  | A.Subscript (v, i) when enum_named fs v <> None -> enum_subscript fs loc (Option.get (enum_named fs v)) i
  | A.Subscript (v, i) -> check_subscript fs loc v i
  (* a display of dynamic code with nothing expected: of Anys, as dynamic code holds it *)
  | (A.List elts | A.Tuple elts | A.Set elts)
    when dynamic_now () && (expected = None || expected = Some TAny || expected = Some (TList TAny))
         && List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) elts ->
    let name = match e.desc with A.List _ -> "list" | A.Tuple _ -> "tuple" | _ -> "set" in
    let r = dyn_items fs name loc elts in
    if expected = Some (TList TAny) then expect_ty loc ~target:(TList TAny) r else r
  | A.List elts when List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) elts ->
    starred_list fs ?expected:(if displays_any expected && expected = None then Some (TList TAny) else expected) loc elts
  | A.List elts when expected = None && displays_any expected -> list_lit fs ~expected:(TList TAny) loc elts
  | A.List elts -> list_lit fs ?expected loc elts
  | A.Tuple elts ->
    (* where a tuple is expected: its Any items boxed, an item of a union or a `T | None` (None
       itself), or of a base class, as that type *)
    let expected = match expected with
      | Some (TUnion us) -> List.find_opt (function TTuple ts -> List.length ts = List.length elts | _ -> false) us
      | e -> e in
    let rec takes = function
      | TAny | TUnion _ | TOptional _ | TTupleOf _ -> true
      | TClass c -> generic_of c == c && c.subclasses <> []
      | TTuple ts -> List.exists takes ts
      | TList t | TSet t | TFrozenSet t | TDict (_, t) -> takes t
      | _ -> false in
    let slots = match expected with
      | Some (TTuple ts) when List.length ts = List.length elts ->
        (* (a lambda's parameters have the types expected of it) *)
        let lambda t (x : A.expr) = match t, x.desc with TFunc _, A.Lambda _ -> true | _ -> false in
        List.map2 (fun t x -> if takes t || lambda t x || dynamic_now () then Some t else None) ts elts
      | Some (TTupleOf t) when takes t -> List.map (fun _ -> Some t) elts   (* (None among them too) *)
      (* a display of dynamic code with nothing expected: a tuple of Anys *)
      | (None | Some TAny) when displays_any expected -> List.map (fun _ -> Some TAny) elts
      | _ -> List.map (fun _ -> None) elts in
    let es = List.map2 (fun x slot ->
        match slot with
        | Some t ->
          let y = expect_ty x.A.loc ~target:t (check_expr fs ~expected:t x) in
          (* (an object of a subclass, or None, is that pointer) *)
          (match t with TClass _ | TOptional _ when not (equal_ty y.ty t) -> { y with ty = t } | _ -> y)
        | None -> unwiden (check_expr fs x)) elts slots in   (* (u8(1), u8(2)): a tuple[u8, u8], as mypy infers *)
    (* a `T | Any` (Hir.TMaybe) where a T is expected *)
    let es = match expected with
      | Some (TTuple ts) when List.length ts = List.length es ->
        List.map2 (fun t (x : expr) -> match x.ty with
            | TMaybe u when equal_ty t u -> expect_ty x.loc ~target:t (widen x)
            | _ -> x) ts es
      | _ -> es in
    List.iter (fun (x : expr) -> if x.ty = TNone then error x.loc "None in this tuple needs a type: annotate the variable, with T | None in its place (x: tuple[str, int | None] = ...)") es;
    mk (TupleLit es) (TTuple (List.map (fun (x : expr) -> x.ty) es)) loc
  | A.JoinedStr parts -> fstring fs loc parts
  (* a dict comprehension of dynamic code: dict() of its (key, value) pairs *)
  | A.DictComp (k, v, gens) when (expected = None || expected = Some TAny) && displays_any expected ->
    let pairs = A.mk (A.ListComp (A.mk (A.Tuple [ k; v ]) loc, gens)) loc in
    dyn "builtin:dict" TAny loc [ as_bound (check_expr fs ~expected:(TList TAny) pairs) ]
  (* a set comprehension or display of dynamic code: the VM's set of Anys, CPython's table *)
  | A.SetComp (x, gens) when (expected = None || expected = Some TAny) && displays_any expected ->
    let items = A.mk (A.ListComp (x, gens)) loc in
    dyn "builtin:set" TAny loc [ as_bound (check_expr fs ~expected:(TList TAny) items) ]
  | A.Set elts when (expected = None || expected = Some TAny) && displays_any expected
                    && not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) elts) ->
    (* of constants only, CPython merges a frozenset constant into set(): its own order *)
    let elts, constant = set_display elts in
    let spec = if constant then "builtin:set_ofc" else "builtin:set_of" in
    dyn spec TAny loc (List.map (fun x -> as_bound (check_expr fs ~expected:TAny x)) elts)
  | A.ListComp _ when displays_any expected && (expected = None || expected = Some TAny) -> comp_expr fs ~expected:(TList TAny) e
  | A.ListComp _ | A.SetComp _ | A.DictComp _ -> comp_expr fs ?expected e
  (* a dict display of dynamic code with nothing expected: the VM's dict of any keys, each key
     and then its value evaluated in order *)
  | A.Dict (ks, vs) when (expected = None || expected = Some TAny) && displays_any expected && List.for_all Option.is_some ks ->
    let kvs = List.concat (List.map2 (fun k v -> [ as_bound (check_any fs (Option.get k)); as_bound (check_any fs v) ]) ks vs) in
    dyn "builtin:dict_of" TAny loc kvs
  | A.Dict (ks, vs) when (expected = None || expected = Some TAny) && displays_any expected -> dyn_dict_items fs "dict" loc (List.combine ks vs)
  | A.Dict (ks, vs) -> dict_expr fs ?expected loc ks vs
  | A.Set elts -> set_lit fs ?expected loc elts
  | A.Lambda (args, body) -> check_lambda fs ?expected loc args body
  | A.GeneratorExp (x, gens) when dynamic_now () -> dyn_genexp fs loc x gens
  | A.GeneratorExp _ ->
    error loc "a generator expression is supported only as the argument of sum, min, max, any, all, sorted, list, set or str.join yet"
  | A.Yield _ | A.YieldFrom _ ->
    error loc "yield is supported only as a statement or as the whole value of an assignment to a name"
  | A.Await _ ->
    error loc "await is supported only as a statement, or as the whole value of an assignment to a name or of a return"
  | A.NamedExpr ({ desc = A.Name n; _ }, value) -> check_walrus fs loc n value
  | A.NamedExpr _ -> error loc "cannot use assignment expressions with this target"
  | A.Starred _ -> error loc "* is not supported here (only in a list display, [a, *xs], and in a call's arguments)"
  | A.Slice _ -> error loc "slices are not supported yet"
  | A.FormattedValue _ -> error loc "unexpected f-string part"

(* A literal. *)
(* Whether [n] names a class whose call makes a value: a built-in type or one of the program's *)
and class_as_callable fs n =
  (builtin_name fs n && List.mem n [ "list"; "dict"; "set"; "int"; "float"; "str"; "bool" ])
  || (lookup_local fs n = None && (not (Hashtbl.mem fs.local_names n))
      && (match global_of fs n with Some (GClass c) -> not c.cbuiltin | _ -> false))

(* int(), str(), list()...: the value a built-in type called with nothing gives *)
and default_value loc n : A.expr_desc =
  match n with
  | "list" -> A.List [] | "dict" -> A.Dict ([], [])
  | "set" -> A.Call (a_name "set" loc, [], [])
  | "int" -> A.Constant (A.Int "0") | "float" -> A.Constant (A.Float (0.0, "0.0"))
  | "str" -> A.Constant (A.Str "") | _ -> A.Constant (A.Bool false)

and literal loc (c : A.constant) =
  match c with
  | A.Int s -> (
    match Int64.of_string_opt s with
    | Some n when Syntax.Int_mode.fits n -> mk (Int n) TInt loc
    | _ when !Syntax.Int_mode.bigint -> (
      (* past 64 bits: exact (CPython's SyntaxError past 4300 decimal digits is the lexer's) *)
      match Syntax.Bigint.of_literal_opt s with
      | Some _ when String.length s > 4300 && not (String.length s > 1 && s.[0] = '0') ->
        error loc "Exceeds the limit (4300 digits) for integer string conversion: value has %d digits; use sys.set_int_max_str_digits() to increase the limit - Consider hexadecimal for huge integer literals to avoid decimal conversion limits." (String.length s)
      | Some b -> mk (BigInt b) TInt loc
      | None -> error loc "invalid integer literal")
    | _ when Syntax.Int_mode.narrow () && Stdmods.is_std_module !cur_mod ->
      error loc "the standard module %s needs ints past 32 bits: it is not for a program built with --int 32"
        (if Log_calls.is_log_module !cur_mod then "snakehead.log" else !cur_mod)
    | _ when Syntax.Int_mode.narrow () ->
      error loc "integer literal beyond 32 bits (int has 32 bits: --int 32); in a fixed width, u32(...) or i64(...), it may stand"
    | _ -> error loc "integer literal beyond 64 bits (int has 64 bits: --int 64)")
  | A.Float (f, text) -> mk (Float (f, text)) TFloat loc
  | A.Str s -> mk (Str s) TStr loc
  | A.Bytes s -> mk (Bytes s) TBytes loc
  | A.Bool b -> mk (Bool b) TBool loc
  | A.None_ -> mk None_ TNone loc
  | A.Ellipsis ->
    error loc "`...` is not supported as a value; as the body of a method (an abstract one, a Protocol's) it gives no types, so the method needs its hints (def f(self) -> T: ...)"
  | A.Imag _ -> error loc "complex numbers are not supported"

(* Whether `a op b` may be a call of the right operand's __rop__: its class has one and is not the
   left's (CPython asks two objects of one class for __op__ alone). A str's % formats any object. *)
and has_reflected (a : expr) (b : expr) op =
  (match Dunders.reflected op with Some n -> Dunders.find b.ty n <> None | None -> false)
  && (not (equal_ty a.ty b.ty)) && a.ty <> TAny && not ((a.ty = TStr || a.ty = TBytes) && op = A.Mod)

(* `a op b` where b's class [cb] has __rop__: the method CPython and mypy choose. a's __op__ where
   it has one that takes b, else b's __rop__ of a; a is evaluated first in both. (A class derived
   from a's with a __rop__ of its own goes first in CPython: check_reflected_first refuses it.) *)
and reflected_binop fs loc op (a : expr) (b : expr) (cb : cls) =
  let n = Option.get (Dunders.binop op) and rn = Option.get (Dunders.reflected op) in
  let attempt f = try Ok (f ()) with Syntax.Diag.Error _ as e -> Error e in
  Dunders.check_reflected_first loc a.ty b.ty op;
  let own = Dunders.find a.ty n in
  let script = match a.ty with TClass c -> not c.cbuiltin | _ -> false in
  let left = if script && own = None then None else Some (attempt (fun () -> check_binop ~direct:true fs loc op a b)) in
  (* the classes below a's, whose own __op__ an object of it may have *)
  let overriding = match a.ty with TClass c when script -> Dunders.own_below c n | _ -> [] in
  let right () = attempt (fun () -> dunder_of fs loc b cb rn [ (loc, unwiden a) ] ~order:[ 1; 0 ]) in
  match left with
  | Some (Ok r) ->
    (* a's method may decline: CPython then asks __rop__, which must decline too (one that does not
       take an a, and returns NotImplemented for what it does not take) *)
    let mine = (match own with Some m -> [ (m.mcls, m) ] | None -> []) @ overriding in
    (match List.find_opt (fun (_, m) -> Dunders.declines m) mine with
     | Some ((k : cls), _) when Result.is_ok (right ()) || List.exists (fun (_, m) -> not (Dunders.declines_type a.ty m)) (Dunders.rop_methods cb rn) ->
       error loc "%s.%s may return NotImplemented, and CPython would then call %s.%s: not supported yet" k.cname n cb.cname rn
     | _ -> ());
    r
  | _ -> (
    match right () with
    | Error _ when Dunders.host_special a.ty n <> None || Dunders.host_special b.ty rn <> None ->
      host_operands_error loc op a.ty b.ty
    | Error e -> (match left with Some (Error e') when script -> raise e' | _ -> raise e)
    | Ok r ->
      (* CPython asks a's __op__ first: it must be one that declines *)
      let refuse (k : cls) =
        error loc "CPython calls %s.%s first, which does not take this %s nor return NotImplemented: return NotImplemented there for other types" k.cname n (ty_name b.ty) in
      (match own with Some m when not (Dunders.declines_type b.ty m) -> refuse m.mcls | _ -> ());
      (match a.ty with
       | TClass c when script ->
         Closed_world.check (Printf.sprintf "%s:%s:%s" n c.cmod (ty_name a.ty)) (fun () ->
             List.iter (fun (k, m) -> if not (Dunders.declines_type b.ty m) then refuse k) (Dunders.own_below c n))
       | _ -> ());
      r)

(* [out] = type(v).__name__ of the local [v], of type [t]: of a union, by the member it holds *)
and member_type_name fs loc ~refuse (v : var) (t : ty) out : stmt list =
  let kept = fs.narrowed in
  let set value = check_stmt fs (a_assign out value loc) in
  let str s = set (A.mk (A.Constant (A.Str s)) loc) in
  let name () = set (A.mk (A.Attribute (a_call "type" [ a_name v.vname loc ] loc, "__name__")) loc) in
  let rec go t =
    match t with
    | TClass _ | TVar _ | TEnum _ -> name ()
    | TUnion _ | TOptional _ ->
      let ts = match t with TUnion ts -> ts | TOptional t -> [ TNone; t ] | _ -> [] in
      let x = mk (Local v) v.vty loc in
      let rec chain k = function
        | [] -> []
        | [ t ] -> member t
        | t :: rest ->
          let yes = member t in
          let no = chain (k + 1) rest in
          [ mk_stmt (If (mk (match t with TNone -> IsNone (x, true) | _ -> IsInstance (x, k)) TBool loc, yes, no)) loc ]
      and member t =
        fs.narrowed <- (v.vid, t) :: List.filter (fun (id, _) -> id <> v.vid) kept;
        match t with TUnion _ -> assert false | _ -> go t in
      chain 0 ts
    | TNone -> str "NoneType"
    | TList _ -> str "list" | TDict _ -> str "dict" | TSet _ -> str "set" | TFrozenSet _ -> str "frozenset"
    | TTuple _ | TTupleOf _ -> str "tuple"
    | TInt | TFloat | TBool | TStr | TBytes | TByteArray -> str (ty_name t)
    | t -> refuse t in
  let b = go t in
  fs.narrowed <- kept;
  b

(* type(x).__name__ of a union's value *)
and union_type_name fs loc (x : expr) =
  let v, hold = hold_hidden fs loc "typed" x.loc x in
  let out = Hidden.part "type_name" x.loc in
  Hashtbl.replace fs.local_names out ();
  let named = member_type_name fs loc v v.vty out ~refuse:(fun t -> error loc "type() of a %s, a member of %s, is not supported yet" (ty_name t) (ty_name x.ty)) in
  mk (Comp (hold :: named, Option.get (lookup_local fs out))) TStr loc

(* `return NotImplemented` in the method [m] of an operator or of < <= > >=: no other method is left
   to ask (reflected_binop refuses an operation where one is; of an order, the other operand's
   mirrored method is taken to decline too), so CPython's TypeError, which names the classes of the
   operands *)
and operator_declined fs loc (m : meth) (before, reflected) =
  let other = match m.msig.params with [ p ] -> p.pvar | _ -> error loc "%s returns NotImplemented and does not take one operand" m.mname in
  let kept = fs.narrowed in
  let hidden k = Hidden.part (Printf.sprintf "operand_%d" k) loc in
  let set n v = a_assign n v loc in
  let str s = A.mk (A.Constant (A.Str s)) loc in
  let name_of (x : string) =
    A.mk (A.Attribute (a_call "type" [ a_name x loc ] loc, "__name__")) loc in
  let type_name v out =
    member_type_name fs loc v v.vty out ~refuse:(function
        | TAny -> error loc "`return NotImplemented` in %s where the other operand may be any object is not supported yet: annotate it with the types it may have" m.mname
        | t -> error loc "`return NotImplemented` where the other operand is a %s is not supported yet" (ty_name t)) in
  let mine, theirs = hidden 0, hidden 1 in
  List.iter (fun h -> Hashtbl.replace fs.local_names h ()) [ mine; theirs ];
  let first = check_stmt fs (set mine (name_of "self")) in
  fs.narrowed <- List.filter (fun (id, _) -> id <> other.vid) kept;
  let second = type_name other theirs in
  fs.narrowed <- kept;
  let l, r = if reflected then (theirs, mine) else (mine, theirs) in
  let part s = str s and var n = A.mk (A.FormattedValue (a_name n loc, -1, None)) loc in
  (* a sequence on the left: the message of its own + and *, which CPython asks last *)
  let sequence = match other.vty with
    | TStr -> Some "str" | TList _ -> Some "list" | TTuple _ | TTupleOf _ -> Some "tuple" | TBytes -> Some "bytes" | TByteArray -> Some "bytearray"
    | _ -> None in
  let parts = match (m.mname, sequence) with
    | "__radd__", Some (("bytes" | "bytearray") as t) -> [ part "can't concat "; var mine; part (" to " ^ t) ]
    | "__radd__", Some t -> [ part (Printf.sprintf "can only concatenate %s (not \"" t); var mine; part (Printf.sprintf "\") to %s" t) ]
    | "__rmul__", Some _ -> [ part "can't multiply sequence by non-int of type '"; var mine; part "'" ]
    | _ -> [ part before; var l; part "' and '"; var r; part "'" ] in
  let text = A.mk (A.JoinedStr parts) loc in
  first @ second @ check_stmt fs { A.s = A.Raise (Some (a_call (Hidden.builtin "TypeError") [ text ] loc), None); sloc = loc }

(* a op b: Flag values combine; other operands as check_binop has them *)
and check_binop_expr fs ?expected loc (a : A.expr) op (b : A.expr) =
  if op = A.Add && not (dynamic_now ()) && (list_display a || list_display b) then begin
    (* xs + [x]: the display is a list of xs's type (its items, or none, as that type's), as mypy
       types it from the context; of two displays, a list of the type expected *)
    let list_of (x : expr) = match x.ty with TList _ -> Some x.ty | _ -> None in
    let expected = match expected with Some (TList _) -> expected | _ -> None in
    let x, y =
      if list_display a && list_display b then (let y = check_expr fs ?expected b in (check_expr fs ?expected a, y))
      else if list_display b then (let x = check_expr fs a in (x, check_expr fs ?expected:(list_of x) b))
      else (let y = check_expr fs b in (check_expr fs ?expected:(list_of y) a, y)) in
    check_binop fs loc op (as_bound x) (as_bound y)
  end
  else
  (* each operand checked once (checking makes closures, and a chain of | would take
     exponential time), then the operator chosen by their types; the right one first, as
     before (the order a closure lists its captures in) *)
  let y = check_expr fs b in
  let x = check_expr fs a in
  let flag = match (x.ty, y.ty) with TEnum en, _ | _, TEnum en -> is_flag en | _ -> false in
  match op with
  | A.BitOr | A.BitAnd | A.BitXor when flag -> flag_binop loc op x y
  | _ -> check_binop fs loc op (enum_as_value (as_bound x)) (enum_as_value (as_bound y))

(* a list display, or a choice between two *)
and list_display (e : A.expr) =
  match e.desc with
  | A.List _ -> true
  | A.IfExp (_, a, b) -> list_display a && list_display b
  | _ -> false

(* -a, +a, not a, ~a *)
and check_unary fs loc op (a : A.expr) =
  match op with
  | A.USub | A.UAdd | A.Invert when Dunders.find (check_expr fs a).ty (Option.get (Dunders.unop op)) <> None ->
    let x = check_expr fs a in
    dunder_of fs loc x (match x.ty with TClass c -> c | _ -> assert false) (Option.get (Dunders.unop op)) [] ~order:[ 0 ]
  | A.USub -> (
    let a = enum_as_value (as_bound (settle (Raises "bad operand type for unary -: 'NoneType'") (check_any fs a))) in
    if of_dynamic_class a then for_dynamic (fun () -> dyn "neg" TAny loc [ a ]) else
    if dyn_any [ a ] || dyn_object a then dyn "neg" TAny loc [ a ] else
    match a.ty with
    | _ when fixed_int_of a <> None -> mk (Neg (unwiden a)) (unwiden a).ty loc   (* wraps *)
    | TInt ->
      let e = mk (Neg a) TInt loc in
      warn_wrapped e [ a ];   (* -(-2**63) wraps *)
      e
    | TFloat -> mk (Neg a) a.ty loc
    | TBool -> mk (Neg (bool_int a)) TInt loc   (* -True is the int -1 *)
    | TVar n when (match bound_of n with Some (TConstraints cs) -> List.for_all (fun c -> c = TInt || c = TFloat) cs | _ -> false) ->
      mk (Neg a) a.ty loc   (* a constrained type parameter of int and float *)
    | _ -> error loc "unary - on %s is not supported" (ty_name a.ty))
  | A.UAdd ->
    let a = enum_as_value (as_bound (settle (Raises "bad operand type for unary +: 'NoneType'") (check_any fs a))) in
    if dyn_any [ a ] || dyn_object a then dyn "pos" TAny loc [ a ] else
    if fixed_int_of a <> None then unwiden a   (* +x keeps the type *)
    else if a.ty = TFloat then a
    else if a.ty = TInt || a.ty = TBool then int_of loc a   (* +True is the int 1 *)
    else error loc "unary + on %s is not supported" (ty_name a.ty)
  | A.Not -> mk (Not (check_cond fs a)) TBool loc
  | A.Invert -> (
    let x = settle (Raises "bad operand type for unary ~: 'NoneType'") (check_expr fs a) in
    match x.ty with
    | TEnum en when is_flag en -> flag_invert loc x
    | _ when dyn_any [ x ] -> dyn "invert" TAny loc [ x ]
    | _ ->
    let a = enum_as_value (as_bound x) in
    match a.ty with
    | _ when fixed_int_of a <> None ->
      (* ~x of a fixed width: its bits inverted, the same type (~u64(0) is 2**64 - 1) *)
      let a = unwiden a in
      mk (Arith (A.BitXor, a, call_builtin (WrapFixed (Option.get (fixed_int_of a))) a.ty loc [ mk (Int (-1L)) TInt loc ])) a.ty loc
    | TInt -> mk (Arith (A.BitXor, a, mk (Int (-1L)) TInt loc)) TInt loc   (* ~a is a ^ -1 *)
    | TBool ->
      (* ~True is the int -2, as in CPython, which also warns at run time *)
      Syntax.Diag.warn Syntax.Diag.Diff loc ~hint:"write `not x` for the negation, or ~int(x) for the int's bits"
        "~ on a bool gives the int's inverted bits (-2 or -1) as in CPython, where CPython 3.14 also prints a DeprecationWarning (~ on a bool is removed in 3.16); compiled code prints none";
      mk (Arith (A.BitXor, bool_int a, mk (Int (-1L)) TInt loc)) TInt loc
    | t -> error loc "~ on %s is not supported" (ty_name t))

(* b if t else o *)
(* `a or b` and `a and b` as a value, where [a] is no bool: a if its truth decides, else b, as the
   conditional expression that says so (whose types join as its branches'); an [a] that is more than
   a read is held first *)
and operand_value fs ?expected loc op (a : A.expr) (x : expr) (b : A.expr) =
  let choice (a : A.expr) =
    let may_be_none = match x.ty with TOptional _ -> true | TUnion ts -> List.mem TNone ts | _ -> false in
    let test = if may_be_none then a_and [ a_cmp a A.IsNot (A.mk (A.Constant A.None_) a.loc) a.loc; a ] a.loc else a in
    let a, b = if op = A.Or then (a, b) else (b, a) in
    check_ifexp fs ?expected loc test a b in
  (* what nothing else may assign between the reads: a constant, or a local no other function and
     no thread has *)
  let rec settled (y : expr) = match y.e with
    | Local v -> not (module_var fs v) && not v.boxed && not (Hashtbl.mem fs.cells v.vname) && not (List.mem v.vname fs.nonlocals)
    | Field _ -> false
    | Widen z | UnionGet (z, _) | NotNone (z, _) | NarrowedAs (z, _, None, _) -> settled z
    | _ -> plain_read y in
  if settled x then choice a
  else begin
    let v, held = hold_hidden fs loc "operand" a.loc x in
    let value = choice (a_name v.vname a.loc) in
    let r, set = hold_hidden fs loc "chosen" loc value in
    mk (Comp ([ held; set ], r)) value.ty loc
  end

and check_ifexp fs ?expected loc (t : A.expr) (b : A.expr) (o : A.expr) =
  let t = check_cond fs t in
  (* each branch sees what the condition narrows, as an if statement's do:
     `x.n if x is not None else 0` *)
  let then_n, else_n = narrowings fs t in
  let saved = fs.narrowed in
  let branch narrowed ?expected x = fs.narrowed <- narrowed @ saved; drop_rebound fs [ x ]; check_expr fs ?expected x in
  (* `[n] if n else []`: an empty literal takes the other branch's type, as mypy gives it *)
  let empty (x : A.expr) = match x.desc with
    | A.List [] | A.Dict ([], []) -> true
    | A.Call ({ desc = A.Name ("set" | "dict"); _ }, [], []) -> true
    | _ -> false in
  let b, o =
    match expected with
    | None when empty b && not (empty o) ->
      let o = branch else_n o in
      (branch then_n ~expected:o.ty b, o)
    | None when empty o && not (empty b) ->
      let b = branch then_n b in
      (b, branch else_n ~expected:b.ty o)
    | _ ->
      let b = branch then_n ?expected b in
      (b, branch else_n ?expected o) in
  restore fs saved;
  (match expected with
  | _ when (match expected with Some (TAny | TUnion _ | TOptional _) -> false | _ -> true) && maybe_joined b o <> None ->
    (* `m.group(1) if m else ""`: a `T | Any` (Hir.TMaybe) as one of the branches is *)
    let j = Option.get (maybe_joined b o) in
    mk (IfExp (t, expect_ty b.loc ~target:j b, expect_ty o.loc ~target:j o)) j loc
  | Some TAny when not (equal_ty b.ty o.ty) ->
    (* `x if c else None` where an Any is expected: each branch boxed *)
    mk (IfExp (t, to_any b.loc b, to_any o.loc o)) TAny loc
  | Some (TUnion _ as u) when not (equal_ty b.ty o.ty) ->
    (* `x - 1 if x > 0 else None` where an int | None is expected: each branch as a member *)
    mk (IfExp (t, expect_ty b.loc ~target:u b, expect_ty o.loc ~target:u o)) u loc
  | Some (TClass _ | TOptional _ as e) when not (equal_ty b.ty o.ty) && assignable ~target:e b.ty && assignable ~target:e o.ty ->
    (* `Sub() if c else Base()` where a Base is expected: both as the class expected *)
    mk (IfExp (t, expect_ty b.loc ~target:e b, expect_ty o.loc ~target:e o)) e loc
  | _ when fixed_int_of b <> None || fixed_int_of o <> None ->
    (* `u8(250) if c else u8(1)` is a u8, as CPython keeps either object; a fixed-width branch
       beside another type would be read as an int where CPython keeps the object *)
    let b' = unwiden b and o' = unwiden o in
    if not (equal_ty b'.ty o'.ty) then begin
      let a_ t = let n = ty_name t in (if String.length n > 0 && String.contains "aeio" n.[0] then "an " else "a ") ^ n in
      error loc "the branches are %s and %s: CPython keeps either object, so convert one (%s)"
        (a_ b'.ty) (a_ o'.ty)
        (match fixed_int_of b, fixed_int_of o with
         | Some k, _ when o'.ty = TInt -> Printf.sprintf "%s(x) of the other, or int(x) of this one" (fixed_name k)
         | _, Some k when b'.ty = TInt -> Printf.sprintf "%s(x) of the other, or int(x) of this one" (fixed_name k)
         | _ -> "int(x), or the type of one of them")
    end;
    mk (IfExp (t, b', o')) b'.ty loc
  | _ when not (dynamic_now ()) && ((b.ty = TFloat && o.ty = TInt) || (b.ty = TInt && o.ty = TFloat)) ->
    (* `1.5 if c else 2`: a float, as mypy joins them; the int converted (SPEC.md 8.1 item 14) *)
    mk (IfExp (t, expect_ty b.loc ~target:TFloat b, expect_ty o.loc ~target:TFloat o)) TFloat loc
  | _ when (b.ty = TNone) <> (o.ty = TNone) && not (is_reference b.ty || is_reference o.ty)
           && (match (if b.ty = TNone then o.ty else b.ty) with TUnion _ | TOptional _ | TAny -> false | _ -> true) ->
    (* `"b" if c else None`: a str | None, as mypy infers it; each branch as a member *)
    let u = Types.union_ty loc [ (b.loc, b.ty); (o.loc, o.ty) ] in
    mk (IfExp (t, expect_ty b.loc ~target:u b, expect_ty o.loc ~target:u o)) u loc
  | _ when b.ty <> TNone && o.ty <> TNone && not (equal_ty b.ty o.ty) && (member_of_union ~target:b.ty o.ty || member_of_union ~target:o.ty b.ty) ->
    (* `x if c else "none"` with x a str | None: a str | None, as mypy joins them *)
    let u = if member_of_union ~target:b.ty o.ty then b.ty else o.ty in
    mk (IfExp (t, expect_ty b.loc ~target:u b, expect_ty o.loc ~target:u o)) u loc
  | _ when (b.ty = TNone) <> (o.ty = TNone) && (match (if b.ty = TNone then o.ty else b.ty) with TUnion _ | TOptional _ -> true | _ -> false) ->
    (* `None if c else x` of an x that may be None already, or of a union *)
    let u = match (if b.ty = TNone then o.ty else b.ty) with
      | TUnion ts when not (List.mem TNone ts) -> Types.union_ty loc (List.map (fun t -> (loc, t)) (ts @ [ TNone ]))
      | t -> t in
    mk (IfExp (t, expect_ty b.loc ~target:u b, expect_ty o.loc ~target:u o)) u loc
  | _ when dynamic_now () && not (equal_ty b.ty o.ty) && dyn_boxable [ b; o ] ->
    (* dynamic code: `x if c else 0` with branches of different types is an Any *)
    mk (IfExp (t, to_any b.loc b, to_any o.loc o)) TAny loc
  | _ ->
    let ty =
      if equal_ty b.ty o.ty then b.ty
      else if b.ty = TNone && is_reference o.ty then TOptional o.ty
      else if o.ty = TNone && is_reference b.ty then TOptional b.ty
      (* `x if c else y` with x: T and y: T | None: a T | None, as mypy joins them *)
      else if (match o.ty with TOptional t -> equal_ty t b.ty | _ -> false) then o.ty
      else if (match b.ty with TOptional t -> equal_ty t o.ty | _ -> false) then b.ty
      else error loc "the branches have different types: %s and %s" (ty_name b.ty) (ty_name o.ty)
    in
    mk (IfExp (t, b, o)) ty loc)

(* The type of two values one of which is of a type `T | Any` (Hir.TMaybe), the other of that
   type, of T or None: that type *)
and maybe_joined (a : expr) (b : expr) =
  let one (x : expr) (y : expr) = match x.e with
    | Widen { ty = TMaybe t as m; _ } when equal_ty t y.ty || y.ty = TNone || equal_ty (or_none t) y.ty -> Some m
    | _ -> None in
  match one a b with Some m -> Some m | None -> one b a

(* Color["RED"]: an Enum's member by name *)
and enum_subscript fs loc (en : enum_) (i : A.expr) =
  match i.desc with
  | A.Constant (A.Str n) -> (
    match List.find_index (fun (m, _) -> m = n) en.members with
    | Some k -> mk (EnumMember (en, k)) (TEnum en) loc
    | None -> (
      match List.assoc_opt n en.ealiases with
      | Some k -> mk (EnumMember (en, k)) (TEnum en) loc   (* an alias *)
      | None -> error i.loc "%s has no member %s" en.ename n))
  | _ ->
    let x = check_expr fs i in
    if x.ty <> TStr then error i.loc "%s[...] takes a member's name (a str)" en.ename;
    call_builtin (EnumNamed en) (TEnum en) loc [ x ]

(* The bounds and step of a slice of an Any: None where omitted *)
and dyn_slice_bounds fs loc lo hi st =
  List.map (function
      | None -> mk None_ TNone loc
      | Some (b : A.expr) -> as_bound (check_any fs b)) [ lo; hi; st ]

(* The Any [i] of dynamic code as an index of a typed str, list or tuple: an int as it is, else what its
   __index__ gives, or CPython's TypeError *)
and dyn_index fs (t : ty) (i : expr) =
  bind_first fs "index" i.loc i (fun i ->
      let what = match t with TStr -> "string" | TList _ -> "list" | _ -> "tuple" in
      let other = dyn "builtin:seq_index" TAny i.loc [ i; mk (Str what) TStr i.loc ] in
      mk (IfExp (call_builtin (AnyIs TInt) TBool i.loc [ i ], dyn_to i.loc ~target:TInt i, dyn_to i.loc ~target:TInt other)) TInt i.loc)

(* v[i] and slices *)
and check_subscript fs loc (v : A.expr) (i : A.expr) =
  let v = enum_class_value fs (settle (Raises "'NoneType' object is not subscriptable") (check_expr fs v)) in
  let index what = [ (i, Raises (what ^ " indices must be integers or slices, not NoneType")) ] in
  let uses = match v.ty with
    | TStr -> [ (i, Raises "string indices must be integers, not 'NoneType'") ]
    | TBytes -> [ (i, Raises "byte indices must be integers or slices, not NoneType") ]
    | TByteArray -> index "bytearray"
    | TList _ -> index "list"
    | TTuple _ | TTupleOf _ -> index "tuple"
    | TDict (k, _) when not (takes_none k) -> [ (i, KeyOf) ]
    | _ -> [] in
  settling uses (fun () -> check_subscript_ fs loc v i)

and check_subscript_ fs loc (v : expr) (i : A.expr) =
  if dyn_any [ v ] then begin
    match i.desc with
    | A.Slice (lo, hi, st) -> dyn "getslice" TAny loc (v :: dyn_slice_bounds fs loc lo hi st)
    | _ -> dyn "getitem" TAny loc [ v; as_bound (check_any fs i) ]
  end else
  (* dynamic code's typed str, list or tuple, sliced by Anys, or a tuple indexed by one *)
  let by_any = dynamic_now () && dyn_boxable [ v ] && (match (v.ty, i.desc) with
      | (TStr | TList _ | TTupleOf _ | TTuple _), A.Slice (lo, hi, st) ->
        List.exists (function Some b -> (check_expr fs b).ty = TAny | None -> false) [ lo; hi; st ]
      | TTuple _, _ -> (check_expr fs i).ty = TAny
      | _ -> false) in
  if by_any then
    let v = to_any loc v in
    match i.desc with
    | A.Slice (lo, hi, st) -> dyn "getslice" TAny loc (v :: dyn_slice_bounds fs loc lo hi st)
    | _ -> dyn "getitem" TAny loc [ v; as_bound (check_any fs i) ]
  else
  let () = no_any v "indexing it" in
  match (v.ty, i.desc) with
  | TClass _, _ when Cdata_check.is_cdata v.ty -> Cdata_check.index (fun ?expected a -> check_expr fs ?expected a) loc v i
  | (TBytes | TByteArray), A.Slice (lo, hi, None) ->
    let bound d = function
      | None -> mk (Int d) TInt loc
      | Some (x : A.expr) -> let x' = check_expr fs x in if x'.ty <> TInt then error x.loc "a slice bound must be an int"; x' in
    Bytes_check.slice loc v (bound 0L lo) (bound (Syntax.Int_mode.max_value ()) hi)
  | (TBytes | TByteArray), A.Slice (lo, hi, Some st) ->
    let st' = check_expr fs st in
    if st'.ty <> TInt then error st.loc "a slice step must be an int";
    Bytes_check.slice_step loc v (slice_bound fs lo) (slice_bound fs hi) st'
  | (TBytes | TByteArray), _ when not (is_slice_object fs i) ->
    let i = check_expr fs i in
    no_any i "indexing with it";
    Bytes_check.index loc v i
  | TArray _, A.Slice (lo, hi, st) -> Array_check.slice loc v (array_bounds fs lo hi st)
  | TArray t, _ ->
    let i = check_expr fs i in
    no_any i "indexing with it";
    if i.ty <> TInt then error i.loc "array indices must be integers";
    mk (Index (v, i)) t loc
  | TStr, A.Slice (lo, hi, None) ->
    let bound d = function
      | None -> mk (Int d) TInt loc
      | Some (x : A.expr) -> let x' = check_expr fs x in if x'.ty <> TInt then error x.loc "a slice bound must be an int"; x' in
    let lo = bound 0L lo in
    let hi = match (hi, v.e) with
      | None, (Local _ | Str _ | Const _) -> call_builtin_ Len TInt loc [ v ] [ 0 ]
      | _ -> bound (Syntax.Int_mode.max_value ()) hi in
    call_builtin_ StrSlice TStr loc [ v; lo; hi ] [ 0; 1; 2 ]
  | (TList _ | TTupleOf _), A.Slice (lo, hi, None) ->
    let bound d = function
      | None -> mk (Int d) TInt loc
      | Some (x : A.expr) -> let x' = check_expr fs x in if x'.ty <> TInt then error x.loc "a slice bound must be an int"; x' in
    call_rt_ (runtime ~allocates:(Some "allocates a list") (CMethod "slice")) v.ty loc [ v; bound 0L lo; bound (Syntax.Int_mode.max_value ()) hi ] [ 0; 1; 2 ]
  | (TStr | TList _ | TTupleOf _), A.Slice (lo, hi, Some st) ->
    (* xs[a:b:c]: omitted bounds are None (their meaning depends on the step's sign) *)
    let st' = check_expr fs st in
    if st'.ty <> TInt then error st.loc "a slice step must be an int";
    let what = if v.ty = TStr then "allocates a str" else "allocates a list" in
    call_rt_ (runtime ~fails:true ~allocates:(Some what) (CMethod "slice")) v.ty loc [ v; slice_bound fs lo; slice_bound fs hi; st' ] [ 0; 1; 2; 3 ]
  | TClass c, _ when is_typeddict c -> td_read loc v c (td_key c i)
  | TClass c, _ when is_namedtuple c -> (
    (* p[0]: the field at a constant index *)
    let fields = (generic_of c).fields in
    let n = List.length fields in
    match i.desc with
    | A.Slice _ -> error loc "slices of a NamedTuple are not supported yet"
    | _ -> (
      match const_int (check_expr fs i) with
      | Some k when Int64.to_int k >= -n && Int64.to_int k < n ->
        let k = Int64.to_int k in
        let f = List.nth fields (if k < 0 then k + n else k) in
        mk (Field (v, c, f)) (member_ty c f.fty) loc
      | Some _ -> error i.loc "tuple index out of range (%s has %d fields)" c.cname n
      | None -> error i.loc "a NamedTuple is indexed by a constant int (each field has its own type)"))
  | TClass c, A.Slice _ when Dunders.find v.ty "__getitem__" <> None -> dunder fs loc v c "__getitem__" [ i ] ~order:[ 0; 1 ]
  | (TStr | TList _ | TTupleOf _ | TBytes | TByteArray), _ when is_slice_object fs i ->
    let pre, part = sliced_by fs loc v i in
    let x = check_expr fs part in
    let res = new_var (Hidden.part "sliced_result" i.loc) x.ty in
    let last = mk_stmt (Assign (res, x)) loc in
    mk (Comp (pre @ [ last ], res)) x.ty loc
  | _, A.Slice _ -> error loc "slices of a %s are not supported yet (str, list and tuple[T, ...] slices are)" (ty_name v.ty)
  | TDict (k, t), _ ->
    let i' = expect_read i.loc ~target:k (check_expr fs ~expected:k i) in
    (* d[m] with a u64 read as an int: looked up by its value where it is lowered (Lexpr.u64_key) *)
    mk (Index (v, i')) t loc
  | TStr, _ ->
    let i = check_expr fs i in
    let i = if dyn_any [ i ] then dyn_index fs v.ty i
      else if (match i.ty with TClass c -> Dynamic.is_value_enum c | _ -> false) then expect_ty i.loc ~target:TInt i else i in
    no_any i "indexing with it";
    if i.ty <> TInt then error i.loc "a str index must be an int";
    mk (Index (v, i)) TStr loc
  | (TList t | TTupleOf t), _ ->
    let i = check_expr fs i in
    let i = if dyn_any [ i ] then dyn_index fs v.ty i
      else if (match i.ty with TClass c -> Dynamic.is_value_enum c | _ -> false) then expect_ty i.loc ~target:TInt i else i in
    no_any i "indexing with it";
    if i.ty <> TInt then error i.loc "a list index must be an int";
    mk (Index (v, i)) t loc
  | TTuple ts, _ -> (
    let i' = check_expr fs i in
    if i'.ty <> TInt then error i.loc "a tuple index must be an int";
    let n = List.length ts in
    match const_int i' with
    | Some k ->
      (* a constant index (negative from the end): the item, of its own type *)
      let k = Int64.to_int k in
      let k = if k < 0 then k + n else k in
      if k < 0 || k >= n then error i.loc "tuple index out of range";
      tuple_item loc v k
    | None -> (
      (* an index known only when it runs: the items must be of one type *)
      match ts with
      | t :: rest when List.for_all (equal_ty t) rest ->
        call_rt (runtime ~allocates:nothing ~fails:true ~escape:ArgsPrinted (CFunc "snakehead::tuple_index")) t loc [ v; i' ]
      | _ -> error i.loc "a tuple of items of different types is indexed only by a constant here"))
  | TClass c, _ when is_frame_summary c -> traceback_not_yet ~hint:"read its attributes" loc "indexing a FrameSummary"
  | _, A.Constant (A.Int "0") when match_group v "group" [ i ] [] <> None -> method_call fs loc i v "_whole" [] []   (* m[0] *)
  | TClass c, _ when Dunders.find v.ty "__getitem__" <> None -> dunder fs loc v c "__getitem__" [ i ] ~order:[ 0; 1 ]
  | TClass _, _ when dynamic_now () && dyn_boxable [ v ] -> dyn "getitem" TAny loc [ to_any loc v; as_bound (check_any fs i) ]
  | TDictView _, _ ->   (* mypy's error (CPython: TypeError, not subscriptable) *)
    error loc "Value of type \"%s\" is not indexable: a dict view is not a list (list(view) is one)" (ty_name v.ty)
  | _ -> error loc "indexing a %s is not supported yet" (ty_name v.ty)

(* The class of the built-in slice (stdlib/snakehead_slice.py), where a module of the program names it *)
and slice_class () =
  match Option.bind (Hashtbl.find_opt pctx.module_globals "snakehead_slice") (fun g -> Hashtbl.find_opt g "slice") with
  | Some (GClass c) when Stdmods.is_std_module "snakehead_slice" -> Some c
  | _ -> None

(* Whether an index is a slice object: `xs[k]` of a `k: slice` *)
and is_slice_object fs (i : A.expr) =
  match slice_class (), i.desc with
  | None, _ | _, (A.Constant _ | A.Slice _ | A.BinOp _ | A.UnaryOp _ | A.Tuple _ | A.Lambda _) -> false
  | Some c, _ -> (match (check_expr fs i).ty with TClass k -> k == c | _ -> false)

(* a:b:c given to a class's __getitem__, __setitem__ or __delitem__: the slice object *)
and slice_object fs (i : A.expr) name owner =
  match i.desc, slice_class () with
  | A.Slice (lo, hi, st), Some c ->
    let bound = function Some x -> x | None -> A.mk (A.Constant A.None_) i.loc in
    construct fs i.loc c [ bound lo; bound hi; bound st ] []
  | _ -> error i.loc "a slice of a %s: its %s takes no slice (its parameter would be annotated `slice`, or `int | slice`)" owner name

(* [v], a list, a str, a tuple or bytes, and the slice object [i]: the statements that hold them (in this order) and the
   slice's bounds for its length, and v[a:b:c] of those *)
and sliced_by fs loc (v : expr) (i : A.expr) =
  let hold what (x : expr) =
    let n = Hidden.part what i.loc in
    let var = new_var n x.ty in
    Hashtbl.replace fs.vars n var;
    (a_name n i.loc, mk_stmt (Assign (var, x)) loc) in
  let whole, first = hold "sliced" v in
  let by, second = hold "slice" (check_expr fs i) in
  let bounds, third = hold "slice_bounds" (check_expr fs (A.mk (A.Call (A.mk (A.Attribute (by, "_snk_bounds")) i.loc, [ a_call "len" [ whole ] i.loc ], [])) i.loc)) in
  let bound k = Some (A.mk (A.Subscript (bounds, a_int k i.loc)) i.loc) in
  ([ first; second; third ], A.mk (A.Subscript (whole, A.mk (A.Slice (bound 0, bound 1, bound 2)) i.loc)) loc)

(* [a, b, ...]: of the element type expected, or of the first element's *)
and list_lit fs ?expected loc (elts : A.expr list) =
  (* where a union of one list type is expected (`list[int] | None`), that list type *)
  let expected = match expected with
    | Some (TUnion ts) -> (match List.filter (function TList _ -> true | _ -> false) ts with [ l ] -> Some l | _ -> expected)
    | Some TAny -> Some (TList TAny)   (* stored as Any: a list[Any], the list an Any can hold *)
    | _ -> expected in
  match (expected, elts) with
  | Some (TList t), _ ->
    let es = List.map (fun x -> let x' = check_expr fs ~expected:t x in expect_ty x.A.loc ~target:t x') elts in
    mk (ListLit es) (TList t) loc
  | _, [] -> error loc "an empty list needs a type: annotate the variable (xs: list[int] = [])"
  | _, first :: rest ->
    match optional_items fs elts with
    | Some t -> list_lit fs ~expected:(TList t) loc elts
    | None ->
    (* the first element checked once: its type is the list's *)
    let f = first_item fs (unwiden (check_expr fs first)) rest in   (* [i32(1), i32(2)]: a list[i32], as mypy infers *)
    if f.ty = TNone && rest = [] then error first.loc "a list of None is not supported";
    match joined_items fs first f rest with
    | Some (t, es) -> mk (ListLit es) (TList t) loc
    | None ->
    let es = List.map (fun x -> (x.A.loc, check_expr fs ~expected:f.ty x)) rest in
    let t = join_maybe f (List.map snd es) in
    mk (ListLit (expect_ty first.loc ~target:t f :: List.map (fun (l, x) -> expect_ty l ~target:t x) es)) (TList t) loc

(* The type of a display's items, the first [f]'s, or with a `T | Any` (Hir.TMaybe) among them that *)
and join_maybe (f : expr) (xs : expr list) =
  match List.find_map (fun x -> maybe_joined f x) xs with Some m -> m | None -> f.ty

(* The type of the items of a display without a type expected that has a None written among them, or
   among the items of its tuples, [("a", 1.5), ("b", None)]: T | None there, as mypy joins them, T being
   the others' (one type, or classes with a common base; a float where there are ints and floats).
   None where nothing is None, or where the rest have no such type. *)
and optional_items fs (items : A.expr list) : ty option =
  let is_none (x : A.expr) = match x.desc with A.Constant A.None_ -> true | _ -> false in
  let rec has_none (x : A.expr) = is_none x || (match x.desc with A.Tuple xs -> List.exists has_none xs | _ -> false) in
  let rec column (cells : A.expr list) : ty option =
    let some = List.filter (fun x -> not (is_none x)) cells in
    let t = match some with
      | [] -> None
      | { desc = A.Tuple xs; _ } :: _ when List.exists has_none some ->
        let n = List.length xs in
        let rows = List.map (fun (x : A.expr) -> match x.desc with
            | A.Tuple xs when List.length xs = n && not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) xs) -> xs
            | _ -> []) some in
        if n = 0 || List.mem [] rows then None
        else
          let columns = List.init n (fun k -> column (List.map (fun xs -> List.nth xs k) rows)) in
          if List.mem None columns then None else Some (TTuple (List.map Option.get columns))
      | _ ->
        let one (x : A.expr) = (unwiden (check_expr fs x)).ty in
        let join acc t = match acc with
          | Some (TInt | TFloat as a) when (t = TInt || t = TFloat) && a <> t -> Some TFloat
          | Some a -> Implicit.join a t
          | None -> None in
        (match List.map one some with
         | t :: ts -> List.fold_left join (Some t) ts
         | [] -> None) in
    if List.length some = List.length cells then t else Option.bind t (fun t -> Implicit.join t TNone) in
  if List.length items > 1 && List.exists has_none items then column items else None

(* The first item of a display without a type expected, whose type is the display's: a variable that
   its last assignment alone made one member of its union (`v = 5`, then [v, "b"]) as it is
   declared, where another item, a name or a constant, is of another type *)
and first_item fs (f : expr) (rest : A.expr list) =
  let other (x : A.expr) = match x.desc with
    | A.Constant _ | A.Name _ -> let t = (check_expr fs x).ty in not (assignable ~target:f.ty t)
    | _ -> false in
  if assigned_read fs f <> None && List.exists other rest then whole f else f

(* [a, *xs, b]: a list made of the first items, then extended by each part where it is written: a
   list a star names as it is, what another iterable gives as [x for x in it] *)
and starred_list fs ?expected loc (elts : A.expr list) =
  (* the list is made before its parts: its statement id comes first (placement goes by ids) *)
  let init_id = fresh_id () in
  Hashtbl.replace pctx.stmt_ids init_id loc;
  let rec parts = function
    | [] -> []
    | ({ A.desc = A.Starred x; _ } : A.expr) :: rest -> (true, enum_as_list fs x) :: parts rest
    | x :: rest ->
      (match parts rest with
       | (false, { A.desc = A.List xs; _ }) :: more -> (false, A.mk (A.List (x :: xs)) x.loc) :: more
       | more -> (false, A.mk (A.List [ x ]) x.loc) :: more) in
  let parts = parts elts in
  let expected = match expected with
    | Some (TUnion ts) -> (match List.filter (function TList _ -> true | _ -> false) ts with [ l ] -> Some l | _ -> None)
    | Some TAny -> Some (TList TAny)
    | Some (TList _) -> expected
    | _ -> None in
  let check ?expected (star, (p : A.expr)) =
    let copied (iter : A.expr) =
      let v = A.mk (A.Name Hidden.elt) p.loc in
      check_expr fs ?expected (A.mk (A.ListComp (v, [ { A.target = v; iter; ifs = [] } ])) p.loc) in
    if not star then check_expr fs ?expected p
    else match p.desc with
      | A.GeneratorExp _ -> check_expr fs ?expected (genexp_as_list p)
      | A.Name _ | A.Attribute _ | A.List _ | A.ListComp _ ->
        let x = check_expr fs ?expected:(match p.desc with A.Name _ | A.Attribute _ -> None | _ -> expected) p in
        (match (x.ty, expected) with
         | TList _, None -> x
         | TList _, Some t when equal_ty x.ty t -> x
         | _ -> copied p)
      | _ -> copied p in
  let checked = List.map (fun p -> check ?expected p) parts in
  let ty = match expected with
    | Some t -> t
    | None ->
      (* the first part's type which the others' items fit *)
      let tys = List.map (fun (x : expr) -> x.ty) checked in
      let elt = function TList t -> t | t -> t in
      match List.find_opt (fun t -> List.for_all (fun u -> equal_ty t u || assignable ~target:(elt t) (elt u)) tys) tys with
      | Some t -> t
      | None -> error loc "the items of this list are of several types (%s): annotate the variable (xs: list[A | B] = ...)"
                  (String.concat ", " (List.sort_uniq compare (List.map (fun t -> ty_name (elt t)) tys))) in
  let checked = List.map2 (fun ((_, (p : A.expr)) as part) (x : expr) ->
      expect_ty p.loc ~target:ty (if equal_ty x.ty ty then x else check ~expected:ty part)) parts checked in
  let first, rest = match (parts, checked) with
    | (false, _) :: _, x :: rest when not (exists_expr (fun (y : expr) -> match y.e with Comp _ -> true | _ -> false) x) -> (x, rest)
    | _ -> (mk (ListLit []) ty loc, checked) in
  let v = new_var (Hidden.part "display" loc) ty in
  Hashtbl.replace fs.vars v.vname v;
  let extend (x : expr) =
    mk_stmt (ExprStmt (call_rt_ (container_method_info ty "extend" ~nargs:1 ~ret:TNone ~writes:true ~fails:false) TNone loc
                         [ mk (Local v) ty loc; x ] [ 0; 1 ])) loc in
  mk (Comp ({ s = Assign (v, first); id = init_id; sloc = loc } :: List.map extend rest, v)) ty loc

(* The items of a list or set literal without a type expected whose first item is an object of
   a class or None: their join (mypy's: the nearest common base class, T | None) is the element
   type, [Square(), Circle()] a list[Shape], [None, Square()] a list[Square | None]; whose first
   item is an int, with a float among them: a list[float], each int converted (SPEC.md 8.1 item
   14). None where the first item is of another type. *)
and joined_items fs (first : A.expr) (f : expr) (rest : A.expr list) : (ty * expr list) option =
  let classy = function TClass c -> not c.cbuiltin && c.tparams = [] | _ -> false in
  match f.ty with
  | (TClass _ | TNone) when rest <> [] && (f.ty = TNone || classy f.ty) ->
    let xs = List.map (fun (x : A.expr) -> (x.loc, unwiden (check_expr fs x))) rest in
    let all = (first.loc, f) :: xs in
    let t = match List.fold_left (fun acc (_, (x : expr)) -> Option.bind acc (fun a -> Implicit.join a x.ty)) (Some f.ty) xs with
      | Some TNone -> error first.loc "a list of None is not supported"
      | Some j -> j
      | None ->
        let tys = List.map (fun (_, (x : expr)) -> match x.ty with TOptional t -> t | t -> t) all in
        if List.for_all (fun t -> classy t || t = TNone) tys then
          error first.loc "these items' classes have no common base but object: mypy infers a list of object, which Snakehead does not support (a compile-time difference); annotate it with their union, e.g. list[%s]"
            (String.concat " | " (List.sort_uniq compare (List.map ty_name (List.filter (fun t -> t <> TNone) tys))))
        else if f.ty = TNone then
          error first.loc "these items have no common type (T | None, a common base class): annotate the list"
        else f.ty in   (* no join: the first item's type, which an item does not have (the error) *)
    Some (t, List.map (fun (l, x) -> expect_ty l ~target:t x) all)
  | TInt when rest <> [] && fixed_int_of f = None ->
    (* [1, 2.5]: checked as they are written; a float among ints makes the list's floats *)
    let xs = List.map (fun (x : A.expr) -> (x.loc, check_expr fs x)) rest in
    let floats = List.exists (fun (_, (x : expr)) -> x.ty = TFloat) xs
                 && List.for_all (fun (_, (x : expr)) -> (x.ty = TInt && fixed_int_of x = None) || x.ty = TFloat) xs in
    let t = if floats then TFloat else TInt in
    Some (t, List.map (fun (l, x) -> expect_ty l ~target:t x) ((first.loc, f) :: xs))
  | _ -> None

(* In dynamic code, a display of Anys ([a, "x"], (a, 1)) where its text is made: an Any, whose
   text the runtime makes *)
and boxed_anys (x : expr) =
  match x.ty with
  | (TList _ | TTuple _ | TTupleOf _ | TDict _) as t when dynamic_now () && mentions_any t && dyn_boxable [ x ] -> to_any x.loc x
  | _ -> x

(* f"...": its literal parts and replacement fields *)
and fstring fs loc (parts : A.expr list) =
  let rec part (p : A.expr) =
    match p.desc with
    | A.Constant (A.Str s) -> FLit s
    | A.FormattedValue (v, conv, spec) ->
      if conv = 97 then error v.loc "f-string conversion !a is not supported";
      let v' = boxed_anys (as_bound (check_any fs v)) in
      (* the spec: written out, or made when the program runs from its fields (f"{x:{w}}") *)
      let spec = match spec with
        | None | Some { desc = A.JoinedStr []; _ } -> `None
        | Some { desc = A.JoinedStr [ { desc = A.Constant (A.Str s); _ } ]; _ } -> `Lit s
        | Some { desc = A.JoinedStr qs; _ } ->
          (* a field of the spec is an f-string field too, its own spec included
             (f"{x:{w:{n}}}"), as CPython nests them *)
          `Dyn (List.map part qs)
        | Some s -> error s.loc "unsupported format spec" in
      format_field v.loc v' conv spec
    | _ -> error p.loc "unsupported f-string part"
  in
  (* each piece's text is made before the next piece is evaluated: the text of an int may raise
     (past 4300 digits), so where a later piece may have effects or raise too, the int is tested,
     and a container, an Optional, a union or a dataclass that may hold one turned into text, in
     its place *)
  let rec plain (x : expr) = match x.e with
    | Int _ | BigInt _ | Str _ | Float _ | Bool _ | None_ | Local _ | Const _ | Self | EnumMember _ -> true
    | Call (Builtin { bk = EnumName | EnumValue | Len; _ }, [ y ], _) -> plain y
    | Field (o, _, _) -> plain o   (* (one not set yet raises: which of the two errors comes first is not kept) *)
    | Widen y | ToFloat y | Neg y -> plain y
    | Arith ((A.Add | A.Sub | A.Mult), a, b) -> plain a && plain b
    | _ -> false in
  let rec ordered = function
    | FValue v :: rest when !Syntax.Int_mode.bigint && List.exists (function FValue y | FFixed (y, _) -> not (plain y) | FLit _ -> false) rest ->
      let v = match (v.ty, v.e) with
        | TInt, (Int _ | Widen { ty = TFixed _; _ } | Call (Builtin { bk = EnumValue | Len; _ }, _, _)) -> v
        | TInt, _ -> call_rt (runtime ~allocates:nothing ~fails:true (CFunc "snakehead::int_text")) TInt v.loc [ v ]
        | (TList _ | TDict _ | TTuple _ | TTupleOf _ | TSet _ | TFrozenSet _ | TOptional _ | TUnion _ | TClass _), _
          when Effects.int_in_text v.ty -> str_builtin v.loc v
        | _ -> v in
      FValue v :: ordered rest
    | p :: rest -> p :: ordered rest
    | [] -> [] in
  mk (Format (ordered (List.map part parts))) TStr loc

(* {k: v, ...}: of the types expected, or of the first item's *)
and dict_expr fs ?expected loc (ks : A.expr option list) (vs : A.expr list) =
  let expected = match expected with
    | Some (TUnion ts) -> (match List.filter (function TDict _ -> true | _ -> false) ts with [ d ] -> Some d | _ -> expected)
    | Some TAny -> Some (TDict (TStr, TAny))   (* stored as Any: a dict[str, Any], the dict an Any can hold *)
    | _ -> expected in
  if List.exists (function None -> true | _ -> false) ks then dict_unpack_lit fs ?expected loc ks vs
  else
  let keys = List.map (function Some k -> k | None -> assert false) ks in
  match expected with
  | Some (TClass c) when is_typeddict c ->
    (* {"title": "x", "year": 1} where a TypedDict is expected *)
    td_make fs loc c (List.map2 (fun (k : A.expr) v ->
        match k.desc with
        | A.Constant (A.Str n) -> (n, k.loc, v)
        | _ -> error k.loc "a TypedDict's keys are written as str literals") keys vs)
  | Some (TDict (kt, vt)) -> dict_lit fs loc kt vt keys vs
  | _ when keys = [] -> error loc "an empty dict needs a type: annotate the variable (d: dict[str, int] = {})"
  | _ ->
    let k = List.hd keys in
    match optional_items fs vs with
    | Some vt ->
      let k' = first_item fs (unwiden (check_expr fs k)) (List.tl keys) in
      require_hashable `Key k.loc k'.ty;
      dict_lit fs loc k'.ty vt keys vs
    | None ->
    (* the first item checked once: its types are the dict's ({u32(3): ...} a dict[u32, ...], as
       mypy infers) *)
    let k' = unwiden (check_expr fs k) in
    let k' = first_item fs k' (List.tl keys) in
    let v' = first_item fs (unwiden (check_expr fs (List.hd vs))) (List.tl vs) in
    require_hashable `Key k.loc k'.ty;
    (* (a display among the others is of no `T | Any` type) *)
    let others = List.filter_map (fun (v : A.expr) -> match v.desc with
        | A.Constant _ | A.List _ | A.Dict _ | A.Set _ | A.Tuple _ | A.ListComp _ -> None
        | _ -> Some (check_expr fs ~expected:v'.ty v)) (List.tl vs) in
    let vt = join_maybe v' others in
    dict_lit fs loc ~first:(k', expect_ty (List.hd vs).loc ~target:vt v') k'.ty vt keys vs

(* {**d, "k": v, ...}: CPython copies the unpacked dict at its place and merges the entries in
   order, a later key winning. Checked as a chain of merges: an empty dict, then each unpacked
   dict's copy and each literal entry in source order, so an expression that changes a dict
   unpacked before it is seen as CPython sees it. *)
and dict_unpack_lit fs ?expected loc (ks : A.expr option list) (vs : A.expr list) =
  let entries = List.combine ks vs in
  let kt, vt, first = match expected with
    | Some (TDict (kt, vt)) -> (kt, vt, None)
    | Some (TClass c) when is_typeddict c ->
      error loc "a dict display with ** building a TypedDict is not supported yet: write its keys out"
    | _ -> (
      match entries with
      | (Some k, v) :: _ ->
        (* its types are the dict's, as for a display without ** *)
        let k' = unwiden (check_expr fs k) in
        let v' = unwiden (check_expr fs v) in
        require_hashable `Key k.loc k'.ty;
        (k'.ty, v'.ty, Some (`Entry (k', v')))
      | (None, v) :: _ -> (
        let d' = check_expr fs v in
        match d'.ty with
        | TDict (kt, vt) -> (kt, vt, Some (`Unpack d'))
        | TAny -> error v.loc "an Any value cannot be unpacked in a dict display: narrow it to a dict first"
        | t -> error v.loc "unpacking ** in a dict display takes a dict, not a %s" (ty_name t))
      | [] -> error loc "an empty dict needs a type: annotate the variable (d: dict[str, int] = {})") in
  let dict = TDict (kt, vt) in
  let acc = ref (call_builtin DictLit dict loc []) in
  let merge other = acc := call_builtin DictMerge dict loc [ !acc; other ] in
  List.iteri (fun i (k, v) ->
      match k with
      | Some k ->
        let k', v' = match first with
          | Some (`Entry (k0, v0)) when i = 0 -> (k0, v0)
          | _ -> (check_expr fs ~expected:kt k, check_expr fs ~expected:vt v) in
        let k' = expect_ty k.loc ~target:kt k' and v' = expect_ty v.loc ~target:vt v' in
        merge (call_builtin DictLit dict loc [ k'; v' ])
      | None ->
        let d' = match first with
          | Some (`Unpack d0) when i = 0 -> d0
          | _ -> check_expr fs ~expected:dict v in
        let d' = expect_ty v.loc ~target:dict d' in
        (* the copy here, before the entries after it are evaluated, as CPython's unpack is *)
        let copy = call_rt (container_method_info dict "copy" ~nargs:0 ~ret:dict ~writes:false ~fails:false) dict v.loc [ d' ] in
        merge copy) entries;
  !acc

(* {a, b, ...} *)
and set_lit fs ?expected loc (elts : A.expr list) =
  let elts, constant = set_display elts in
  (* without a type expected, the first element checked once: its type is the set's, or the
     join of the elements' where it is an instance of a class (joined_items) *)
  let lit et es =
    require_hashable `Elt loc et;
    let info = info_of SetLit (TSet et) in
    let info = if constant then { info with bcall = CFunc "snakehead::set_constant" } else info in
    mk (Call (Builtin { bk = SetLit; info }, es, List.mapi (fun i _ -> i) es)) (TSet et) loc in
  match (expected, elts) with
  | Some (TSet t), _ -> lit t (List.map (fun x -> expect_ty x.A.loc ~target:t (check_expr fs ~expected:t x)) elts)
  | _, first :: rest -> (
    let f = first_item fs (unwiden (check_expr fs first)) rest in   (* {u8(1)}: a set[u8] *)
    match joined_items fs first f rest with
    | Some (t, es) -> lit t es
    | None -> lit f.ty (expect_ty first.loc ~target:f.ty f :: List.map (fun x -> expect_ty x.A.loc ~target:f.ty (check_expr fs ~expected:f.ty x)) rest))
  | _, [] -> error loc "unexpected empty set"

(* A set display's elements, and whether CPython keeps it as one frozenset constant, which it
   merges into a new set (another order than adding the elements in turn gives): then in the
   order its module first writes that constant in (Ast_walk.shared_sets). Those equal to an
   element before them come last: they add nothing but their types. *)
and set_display (elts : A.expr list) : A.expr list * bool =
  (* (of more than 30, its STACK_USE_GUIDELINE, it adds each element in turn) *)
  match if List.length elts > 30 then None else W.constant_set elts with
  | None -> (elts, false)
  | Some (key, kept, dropped) ->
    let shared = match Hashtbl.find_opt module_sets !cur_mod with
      | Some t -> t
      | None ->
        let t = match Hashtbl.find_opt module_bodies !cur_mod with Some b -> W.shared_sets b | None -> Hashtbl.create 1 in
        Hashtbl.replace module_sets !cur_mod t;
        t in
    let first = Option.value (Hashtbl.find_opt shared key) ~default:kept in
    (List.map2 (fun (x : A.expr) (own : A.expr) -> { x with loc = own.loc }) first kept @ dropped, true)

(* A lambda: a closure of the function type expected *)
and check_lambda fs ?expected loc (args : A.arguments) (body : A.expr) =
  match expected with
  | Some (TOptional (TFunc _ as f)) -> check_lambda fs ~expected:f loc args body   (* a `Callable[...] | None` *)
  | Some (TFunc (pts, r) as ty) ->
    let a = args in
    if a.defaults <> [] && not (dynamic_now ()) then
      error loc "a lambda with default values where a %s is expected: mypy --strict rejects it too (Cannot infer type of lambda); write a def with the defaults (`def f(i: int = i) -> int: ...`) and pass its name" (ty_name ty);
    if a.posonlyargs <> [] || a.vararg <> None || a.kwonlyargs <> [] || a.kwarg <> None then
      error loc "a lambda with only plain parameters is supported";
    if List.length a.args <> List.length pts then
      error loc "this lambda takes %d argument(s), where a %s is expected" (List.length a.args) (ty_name ty);
    (* dynamic code's `lambda x, y=1: ...`: the defaults of the last parameters, for a call that
       leaves them out (the image keeps a constant one) *)
    let nd = List.length a.defaults and np = List.length a.args in
    let default i = if i < np - nd then None else Some (to_any loc (as_bound (check_any fs (List.nth a.defaults (i - (np - nd)))))) in
    let params = List.mapi (fun i ((x : A.arg), t) -> { pname = x.name; pty = t; pdefault = default i; pvar = new_var x.name t; pkind = Positional })
        (List.combine a.args pts) in
    (* a generic call's type parameters not inferred yet (T'1); the enclosing generic
       function's own (T) are known *)
    let rec open_ = function TVar n -> String.contains n '\'' | t -> has_type_var t && List.exists open_ (match t with
        | TList t | TSet t | TOptional t | TMaybe t | TIter t -> [ t ] | TDict (a, b) -> [ a; b ]
        | TTuple ts | TUnion ts -> ts | TFunc (ps, r) -> r :: ps | _ -> []) in
    List.iter (fun t -> if open_ t then error loc "the parameter types of this lambda are not known yet: pass the arguments that fix them first") pts;
    (* the names its own `:=`s bind are its locals *)
    let own = W.walrus_in body <> [] in
    let inner = closure_scope fs ~ret:r params (if own then [ { A.s = A.Return (Some body); sloc = body.loc } ] else []) in
    let unit = !current_unit and before = !overtaken in
    if own then (current_unit := [ body ]; forget_met [ body ]; overtaken := W.overtaken [ body ] @ before);
    Fun.protect ~finally:(fun () -> current_unit := unit; overtaken := before) @@ fun () ->
    (* a result type a generic call has yet to infer: the body's type *)
    let x = if open_ r then (let x = check_expr inner body in if maybe_none x then unwiden x else x) else expect_ty body.loc ~target:r (check_expr inner ~expected:r body) in
    let r = if open_ r then x.ty else r in
    let b = if r = TNone then expr_stmt x body.loc else [ mk_stmt (Return (Some x)) body.loc ] in
    mk (Closure (make_closure fs inner "lambda" loc params r b)) (TFunc (pts, r)) loc
  (* a lambda of dynamic code: its parameters and result are Anys *)
  | _ when dynamic_now () ->
    check_lambda fs ~expected:(TFunc (List.map (fun _ -> TAny) args.args, TAny)) loc args body
  | _ when !Implicit.active ->
    let key = "lambda@" ^ place_key loc in
    let names = List.map (fun (x : A.arg) -> x.name) args.args in
    let call loc' tys =
      closure_instance loc' key tys names (fun _ ->
          match (check_lambda fs ~expected:(TFunc (tys, TVar "?lambda'")) loc args body).ty with
          | TFunc (_, r) -> r
          | _ -> TNone) in
    mk None_ (function_value key "lambda" call) loc
  | _ ->
    error loc "a lambda needs a known type: assign it to an annotated variable (f: Callable[[int], int] = lambda x: ...) or pass it as an argument"

(* The statement that evaluates [x]: a log call's test and call are statements of their own (log_call) *)
and expr_stmt (x : expr) loc =
  match x.e with
  | Comp (_ :: written, v) when Log_calls.is_mark v.vname -> written
  | _ -> [ mk_stmt (ExprStmt x) loc ]

(* A condition: any value Python takes as true or false. *)
and check_cond fs (e : A.expr) : expr = Crossing.ask fs (Cond e) (fun () -> check_cond_ fs e)

and check_cond_ fs (e : A.expr) : expr =
  match e.desc with
  | A.BoolOp (A.And, vs) ->
    (* a later operand sees what the earlier ones narrow: isinstance(x, int) and x > 0 *)
    let saved = fs.narrowed in
    let vs = List.map (fun v -> drop_rebound fs [ v ]; let c = check_cond fs v in fs.narrowed <- fst (narrowings fs c) @ fs.narrowed; c) vs in
    restore fs saved;
    mk (And vs) TBool e.loc
  | A.BoolOp (_, vs) ->
    (* a later operand runs where the earlier ones were false: x is None or x.n > 0 *)
    let saved = fs.narrowed in
    let vs = List.map (fun v -> drop_rebound fs [ v ]; let c = check_cond fs v in fs.narrowed <- snd (narrowings fs c) @ fs.narrowed; c) vs in
    restore fs saved;
    mk (Or vs) TBool e.loc
  | A.UnaryOp (A.Not, a) -> mk (Not (check_cond fs a)) TBool e.loc
  | _ -> (
    let x = as_bound (check_any fs e) in
    (* an optional known to hold an object now (`p = P(1)`, then `if p:`), of a class without a truth
       of its own: tested as the optional it is *)
    let x = match x.ty with
      | TClass c when Dunders.truth x.ty = None && not (Cdata_check.is_cdata (TClass c)) -> (
        match whole x with { ty = TOptional _; _ } as y -> y | _ -> x)
      | _ -> x in
    (* the test's code runs before what it guards (Narrow.code_ran) *)
    count_expr x;
    if not (silent x && (basic_ty x.ty || container x.ty)) then incr loud;   (* its own truth too *)
    Dunders.check_truth e.loc x.ty;
    match x.ty with
    | TClass c when Dunders.truth x.ty <> None -> dunder_truth fs e.loc x c
    | (TUnion [ t; TNone ] | TOptional (TClass _ as t))
      when (match x.ty, t with
          | TUnion _, (TBool | TInt | TFloat | TStr | TBytes | TByteArray | TList _ | TDict _ | TSet _ | TFrozenSet _) -> true
          | TUnion _, TEnum en -> is_flag en
          | _ -> Dunders.truth t <> None) ->
      (* `if d:` of a T | None: not None, and then the object's own truth *)
      (* `if x := f():`: f() once, then x *)
      let name = match e.desc with A.NamedExpr (t, _) -> t | _ -> e in
      let both e name = check_cond fs (A.mk (A.BoolOp (A.And, [ a_cmp e A.IsNot (A.mk (A.Constant A.None_) e.loc) e.loc; name ])) e.loc) in
      let narrows =
        (name != e || W.walrus_in e = [])
        && begin
          let saved = fs.narrowed in
          let is_some = check_cond fs (a_cmp e A.IsNot (A.mk (A.Constant A.None_) e.loc) e.loc) in
          fs.narrowed <- fst (narrowings fs is_some) @ saved;
          let again = check_expr fs name in
          restore fs saved;
          match again.ty with TOptional _ | TUnion _ -> false | _ -> true
        end in
      if narrows then both e name
      else begin
        (* what no test narrows (a global a function assigns, a property, a call): read once, into
           a local *)
        let v = new_var (Hidden.tested e.loc) x.ty in
        Hashtbl.replace fs.vars v.vname v;
        let first = mk_stmt (Assign (v, x)) e.loc in
        let c = let n = a_name v.vname e.loc in both n n in
        let r = new_var (Hidden.test_answer e.loc) TBool in
        Hashtbl.replace fs.vars r.vname r;
        mk (Comp ([ first; mk_stmt (Assign (r, c)) e.loc ], r)) TBool e.loc
      end
    | TBool -> x
    | TEnum en when is_flag en ->
      (* a Flag value is false when no bit is set *)
      mk (Compare (A.NotEq, call_builtin EnumValue TInt e.loc [ x ], mk (Int 0L) TInt e.loc)) TBool e.loc
    | TInt when fixed_int_of x <> None ->
      (* a fixed-width value: x != 0, which compares a u64 over its whole range *)
      mk (Compare (A.NotEq, x, mk (Int 0L) TInt e.loc)) TBool e.loc
    | TInt | TFloat | TOptional _ | TList _ | TTupleOf _ | TStr | TBytes | TByteArray | TArray _ | TDict _ | TDictView _ | TSet _ | TFrozenSet _ -> mk (Truth x) TBool e.loc
    | TClass _ when Cdata_check.is_cdata x.ty -> Cdata_check.truth e.loc x
    | TUnion _ as t ->
      error e.loc "a union (%s) as a condition is not supported yet: test isinstance() or `is None` first" (ty_name t)
    | TAny when dynamic_now () -> dyn "truth" TBool e.loc [ x ]
    | TAny -> any_use e.loc "using it as a condition (or test `x is not None`)"
    | _ when dyn_boxable [ x ] -> dyn "truth" TBool e.loc [ x ]
    | t -> error e.loc "a %s as a condition is not supported yet" (ty_name t))

(* A function as a value (a snakehead::fn, called with every parameter by position): only one
   whose parameters a Callable[[...], R] describes. *)
(* `lambda a0, a1...: <call>`, the call given the parameters as its arguments *)
and host_lambda_ast loc n (call : A.expr list -> A.expr) =
  let names = List.init n (fun i -> Printf.sprintf "__snakehead_a%d" i) in
  A.mk (A.Lambda ({ A.posonlyargs = []; args = List.map (fun x -> { A.name = x; annotation = None; aloc = loc }) names;
                    vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] },
                  call (List.map (fun x -> A.mk (A.Name x) loc) names))) loc

(* a host function as a value: the lambda calling it, of its function type *)
and host_value_lambda fs loc pts r call =
  match (host_lambda_ast loc (List.length pts) call).desc with
  | A.Lambda (args, body) -> check_lambda fs ~expected:(TFunc (pts, r)) loc args body
  | _ -> assert false

and plain_params loc what (ps : param list) =
  (* dynamic code calls a function value by its parameters' names (the image keeps them) *)
  if List.exists (fun p -> p.pkind = VarArgs || p.pkind = KwOnly || p.pkind = KwArgs) ps && not (dynamic_now ()) then
    error loc "%s has *args or keyword-only parameters: as a value it is not supported yet (call it, or wrap it in a lambda)" what

(* x := value: a Comp that assigns x and gives what x holds then. Where the value is of a narrower
   type than x (an int given to an int | None), a temporary holds it, and the expression is of
   the value's type, as mypy types it. *)
and check_walrus fs loc n (value : A.expr) =
  if List.mem n fs.unbound then
    error loc "Assignment to variable \"%s\" outside except: block (the except clause deleted it at its end, as CPython does; use another name in the clause)" n;
  let expected = Option.map (fun (v : var) -> v.vty) (lookup_local fs n) in
  let x = match Hashtbl.find_opt first_met loc with
    | None -> Hashtbl.replace first_met loc fs.narrowed; check_expr fs ?expected value
    | Some narrowed ->
      let now = fs.narrowed in
      fs.narrowed <- narrowed;
      let x = check_expr fs ?expected value in
      fs.narrowed <- now;
      x in
  let x = if lookup_local fs n = None then unwiden x else x in
  let hold v pre ty result =
    let last = List.nth pre (List.length pre - 1) in
    Hashtbl.replace walrus_ends last.id (last, v);
    rebound := v.vid :: !rebound;
    mk (Comp (pre, result)) ty loc in
  (* where a closure made before it reads x (forward_ref): x is bound now *)
  let flag = match lookup_local fs n with
    | Some { vforward = Some f; _ } when f <> "" -> Hashtbl.find_opt fs.vars f
    | _ -> None in
  let bind x =
    let v, x = assign_var fs loc n x in
    (* (the statement's operands are not checked in the order they run: nothing is told of x) *)
    fs.narrowed <- drop_var v.vid fs.narrowed;
    (v, x) in
  match lookup_local fs n with
  | known when (match known with Some v -> x.ty <> TNone && (flag <> None || not (equal_ty x.ty v.vty)) | None -> false)
               || (is_overtaken loc n && (known <> None || x.ty <> TNone)) ->
    let x = match known with Some v when x.ty = TNone -> expect_ty loc ~target:v.vty x | _ -> x in
    let t = new_var (Hidden.walrus loc) x.ty in
    Hashtbl.replace fs.vars t.vname t;
    let first = mk_stmt (Assign (t, x)) loc in
    let set = match flag with Some f -> [ mk_stmt (Assign (f, mk (Bool true) TBool loc)) loc ] | None -> [] in
    let v, x = bind (mk (Local t) t.vty loc) in
    hold v ((first :: set) @ [ mk_stmt (Assign (v, x)) loc ]) t.vty t
  | _ ->
    let v, x = bind x in
    hold v [ mk_stmt (Assign (v, x)) loc ] v.vty v

(* A name that has no type yet and that a `:=` of the statement being checked binds: its type is
   that value's (the operands are not checked in the order they run; Defassign finds a read
   before the binding). *)
and bound_in_unit fs loc n =
  match W.walrus_value n !current_unit with
  | Some value when Hashtbl.mem fs.local_names n && not (List.mem n !typing) ->
    let saved = !typing in
    typing := n :: saved;
    let x = Fun.protect ~finally:(fun () -> typing := saved) (fun () -> unwiden (check_expr fs value)) in
    if lookup_local fs n = None && x.ty <> TNone then ignore (declare_var { fs with comp_state = None } loc n x.ty);
    lookup_local fs n <> None
  | _ -> false

(* In an inference run, a function without hints that the module's top calls is checked at that
   call, in the middle of the initialisation: the variable [n] of the top, where the statements
   before the call gave it a type (it is the module's once the initialisation is checked). *)
and typed_by_top fs n =
  match !top_scope with
  | Some t when !Implicit.active && t.menv.globals == fs.menv.globals && t != fs && Hashtbl.mem pending_vars n -> Hashtbl.find_opt t.vars n
  | _ -> None

(* A name nothing binds, in code of the REPL's prompt: reading it raises NameError when it runs, as
   in CPython (a name bound later compiles this code again) *)
and late_name () = !Dynamic.late_names && dynamic_now () && List.mem !Syntax.Diag.file !Dynamic.forced
and undefined_name loc n =
  if not (List.mem n !Dynamic.late) then Dynamic.late := n :: !Dynamic.late;
  dyn "builtin:defined" TAny loc [ dyn "builtin:unbound" TAny loc []; mk (Str n) TStr loc ]

and check_name fs loc n =
  match lookup_local fs n with
  | Some v when Hashtbl.length Anys.lost_vars > 0 && Hashtbl.mem Anys.lost_vars v.vid -> error loc "%s" Anys.cascade
  | None when Anys.lost ("global:" ^ n) -> error loc "%s" Anys.cascade
  | None when bound_in_unit fs loc n -> check_name fs loc n
  | Some v ->
    Option.iter (plain_params loc n) (local_func fs v);
    let x = local_expr fs v loc in
    let in_closure = (match Hashtbl.find_opt fs.vars v.vname with Some w -> w != v | None -> true)
                     && not (List.exists (fun (_, w) -> w == v) fs.scoped) in
    if in_closure && v.vforward = None then clause_name_read fs loc v;
    (* a local assigned only after the closure was made (forward_ref), or an except clause's `as`
       name after the clause (clause_name_read): a closure's read of it is CPython's NameError
       where the assignment has not run yet, or the clause has ended *)
    (match v.vforward with
     | Some flag_name when flag_name <> "" && in_closure -> (
       match lookup_local fs flag_name with
       | Some flag ->
         let global = flag_name = Names.hidden ("clause_global_" ^ v.vname) in
         call_rt (runtime ~allocates:nothing ~fails:true (CFunc "snakehead::free_var")) x.ty loc
           ([ x; mk (Local flag) TBool loc; mk (Str v.vname) TStr loc ] @ if global then [ mk (Bool true) TBool loc ] else [])
       | None -> x)
     | _ -> x)
  | None ->
    if Hashtbl.mem fs.local_names n && Hashtbl.mem pending_vars n && List.mem n (W.rebound_globals !W.module_body) then
      (* a function may have assigned it through `global` before this line: CPython reads that *)
      error loc "module variable %s is read here before the top's own assignment of it; a function that assigns it through `global` may have run first, which this check does not follow: not supported (a compile-time difference; assign %s at the top before this line)" n n
    else if Hashtbl.mem fs.local_names n && Hashtbl.mem pending_vars n then
      error loc "module variable %s is used before it is assigned: CPython raises NameError here" n
    else if Hashtbl.mem fs.local_names n then error loc "local variable %s is used before it is assigned" n
    else if class_name fs n then type_of_object loc (class_receiver fs loc)
    else if n = Hidden.class_object && fctx.binding = Class None then class_receiver fs loc
    else if n = "self" && fs.self_cls <> None && fctx.binding = Instance then begin
      (* in a closure: captured, by it and by the closures it is in *)
      let rec mark s = match s.outer with Some o -> s.uses_self <- true; mark o | None -> () in
      mark fs;
      mk Self (TClass (self_type_of (Option.get fs.self_cls))) loc
    end
    else begin
      match Hashtbl.find_opt fs.menv.globals n with
      | Some (GConst { kty = TStr; kvalue = { e = Str _; _ } as v; _ }) -> { v with loc }   (* a str constant: its literal *)
      | Some (GConst k) -> mk (Const k) k.kty loc
      | Some (GVar v) when !Decl.in_def_time && v.vglobal = Some !cur_mod && Hashtbl.mem (W.module_var_names ()) n ->
        def_time_var_read loc n
      | Some (GVar v) -> mk (Local v) v.vty loc   (* a module variable *)
      | Some (GFunc f) when implicit_func f ->
        let call loc tys =
          if List.length tys <> List.length f.fsig.params then
            error loc "%s, whose types are inferred, is used as a function value of %d parameter(s) but has %d: not supported yet (a compile-time difference: mypy accepts it); add hints to %s"
              f.name (List.length tys) (List.length f.fsig.params) f.name;
          template_instance loc ~fkey:(f.fmod ^ "." ^ f.name) ~name:f.name ~menv:(module_menv fs f.fmod) ~mod_name:f.fmod ~self_cls:None
            ~in_init:false ~body:f.fast.body ~params:f.fsig.params ~is_gen:(f.generator <> None) tys in
        mk (FuncRef f) (function_value (f.fmod ^ "." ^ f.name) f.name call) loc
      | Some (GFunc f) when gc_function "collect" f -> collected_count loc
      | Some (GFunc f) when dynamic_now () && Stdmods.is_std_module f.fmod && f.fmod <> !cur_mod && called_as_value fs loc n f <> None ->
        let w = Option.get (called_as_value fs loc n f) in
        mk (FuncRef w) (TFunc (List.map (fun p -> p.pty) w.fsig.params, w.fsig.ret)) loc
      | Some (GFunc f) when f.fast.type_params <> [] ->
        error loc "the generic function %s needs a function type here: assign it where one is annotated (f: Callable[[int], int] = %s)" n n
      | Some (GFunc f) when Hashtbl.mem overloads (func_key f) && f.fmod = "math" && List.mem f.name [ "log2"; "log10" ] ->
        (* a lambda calling its float form, as for the others of math *)
        host_value_lambda fs loc [ TFloat ] TFloat (fun args -> A.mk (A.Call (A.mk (A.Name n) loc, args, [])) loc)
      | Some (GFunc f) when Hashtbl.mem overloads (func_key f) ->
        error loc "the overloaded function %s as a value is not supported yet: call it" n
      | Some (GFunc f) when f.generator = None && f.extern <> None ->
        (* a host function as a value: a lambda calling it, so that the call checks what any
           call of it checks (its exceptions, its allocations) *)
        plain_params loc n f.fsig.params;
        host_value_lambda fs loc (List.map (fun p -> p.pty) f.fsig.params) f.fsig.ret
          (fun args -> A.mk (A.Call (A.mk (A.Name n) loc, args, [])) loc)
      | Some (GFunc f) when Log_calls.is_function f -> Log_calls.no_value loc ("log." ^ f.name)
      | Some (GFunc f) when (f.generator = None || dynamic_now ()) && f.extern = None ->
        if gc_function "disable" f then collections_held loc;
        plain_params loc n f.fsig.params;
        let f = Option.value (memo_part fs f Syntax.Memo.value) ~default:f in
        mk (FuncRef f) (TFunc (List.map (fun p -> p.pty) f.fsig.params, f.fsig.ret)) loc   (* a function value *)
      | Some (GClass c) when c.tparams = [] && subclass c Exceptions.base_exc ->
        (* an exception class as a value, a type[BaseException] (suppress(KeyError)): its type
           object, as type(e) gives it *)
        mk (TypeRef (TClass c)) (TType (TClass c)) loc
      | Some (GClass c) when c.tparams = [] && not (is_protocol c) && not (is_typeddict c) ->
        (* a class as a value: its type object (reflection's step 2, SPEC.md 3.6) *)
        mk (TypeRef (TClass c)) (TType (TClass c)) loc
      | Some (GClass _) | Some (GFunc _) -> error loc "%s can only be called here" n
      | Some (GModule _) -> error loc "module %s can only be used as module.name" n
      | Some (GTyping "TYPE_CHECKING") -> mk (Bool false) TBool loc   (* typing.TYPE_CHECKING is False at run time *)
      | Some (GTyping ("InterpreterPoolExecutor" | "Future")) -> error loc "concurrent.futures.%s is not supported as a value (call InterpreterPoolExecutor; Future is a type)" n
      | Some (GTyping "array") -> error loc "array.array is not supported as a value (call it: array(\"I\", xs))"
      | Some (GTyping _) -> error loc "%s is a typing name" n
      | Some (GAlias _) -> error loc "%s is a type alias: it can only be used in annotations" n
      | Some (GEnum en) -> mk (TypeRef (TEnum en)) (TType (TEnum en)) loc   (* its type object (step 2) *)
      | None -> (
        match n with
        | n when n = Dynamic.omitted -> dyn "builtin:omitted" TAny loc []
        | "NotImplemented" when dynamic_now () ->
          (* the operators' dispatch goes on to the other operand's method *)
          if fs.ret = TBool then (Dunders.any_decline := true; dyn "builtin:declined" TBool loc []) else dyn "builtin:notimplemented" TAny loc []
        | "NotImplemented" when fs.ret = TBool ->
          (* __eq__'s answer for another type: never reached, `other` is of this class; or for one of its
             family (an override's `isinstance(other, Dog)` where the base's takes any Animal): the == that
             called it then asks the other operand, and compares by identity where that declines too *)
          (match Context.fctx.meth with
           | Some m when Dunders.may_decline_eq m ->
             Dunders.any_decline := true;
             call_rt (runtime ~allocates:nothing ~level:Pure (CFunc Dunders.decline)) TBool loc []
           | _ -> mk (Bool false) TBool loc)
        | "NotImplemented" ->
          error loc "NotImplemented is supported only as `return NotImplemented` in the methods of the binary operators (__add__, __radd__...), of < <= > >= and in __eq__"
        (* a built-in as a value in dynamic code (key=len): a lambda calling it *)
        | "len" | "int" | "float" | "str" | "repr" | "abs" | "bool" | "sorted" | "list" | "tuple" | "sum"
          | "min" | "max" | "ord" | "chr" | "reversed" | "iter" | "next" | "any" | "all" | "hash" | "id" when dynamic_now () ->
          let p = { A.name = "_value"; annotation = None; aloc = loc } in
          let body = A.mk (A.Call (A.mk (A.Name n) loc, [ A.mk (A.Name "_value") loc ], [])) loc in
          check_lambda fs loc { A.posonlyargs = []; args = [ p ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } body
        | ("int" | "float" | "str" | "bool") when builtin_name fs n ->
          (* a built-in scalar type as a value: its type object (step 2) *)
          let t = match n with "int" -> TInt | "float" -> TFloat | "str" -> TStr | _ -> TBool in
          mk (TypeRef t) (TType t) loc
        | "print" | "len" | "int" | "float" | "range" | "abs" | "super" ->
          error loc "%s can only be called here" n
        | "str" | "bool" | "list" | "dict" | "set" | "tuple" ->
          error loc "the built-in %s as a value (or its methods, %s.name) is not supported here: write a lambda" n n
        | _ when Hashtbl.mem (W.module_var_names ()) n && not (Hashtbl.mem pending_vars n) ->
          (* read where CPython runs it when the def or class statement runs: a parameter's default,
             a field's default, a decorator *)
          def_time_var_read loc n
        | _ when typed_by_top fs n <> None -> mk (Local (Option.get (typed_by_top fs n))) (Option.get (typed_by_top fs n)).vty loc
        | _ when Hashtbl.mem pending_vars n ->
          error loc "module variable %s is read here before its type is known (it is inferred from the module's initialisation): annotate it (%s: T = ...)" n n
        | _ when List.mem n fs.unbound ->
          (* SPEC.md 4.2: the `as` name is unbound at the end of its clause, as in CPython, where a
             use after it is a NameError (UnboundLocalError in a function) when it runs *)
          error loc "%s is unbound here: an except clause's `as` name is deleted at the end of the clause (CPython raises NameError); assign it to another variable inside the clause" n
        | _ when forward_ref fs loc n -> check_name fs loc n
        | _ when late_name () -> undefined_name loc n
        | _ -> cycle_not_ready loc n; error loc "unknown name %s" n)
    end

(* A closure reads [n], a local of an enclosing function that the function assigns only after
   the closure is made (`def g(): return x` then `x = 5`): CPython reads it when the closure
   runs. [n] is declared at the read, in a cell, with the type of the first assignment of it
   after the closure's statement (a literal, `x: T = ...`, or a def). A flag, in a cell too and
   set after that assignment, tells whether it ran: every read of [n] in a closure tests it
   (check_name) and is CPython's NameError ("cannot access free variable ...") where it is not
   set, which no analysis of the calls could replace. Without such an assignment, or one whose
   type is not known here, the read is rejected, saying why. *)
and forward_ref fs loc n =
  let rec up s =
    match s.outer with
    | None -> None
    | Some o ->
      if s.comp_state <> None then None
      else if Hashtbl.mem o.local_names n && o.comp_state = None then Some o
      else up o in
  match up fs with
  | None -> false
  | Some p ->
    let nope why =
      error loc "%s is read here by a closure before the enclosing function assigns it, as CPython allows (it reads %s when the closure runs); %s: not supported (assign %s before the closure is made)" n n why n in
    if p.gen_elt <> None then nope "the function is a generator or async";
    let body = Array.of_list p.body_ast in
    let i = ref (-1) in
    Array.iteri (fun k (s : A.stmt) -> if s.sloc.line <= loc.line then i := k) body;
    if !i < 0 then nope "the read is outside the function's statements";
    let i = !i in
    let assigns (s : A.stmt) = Hashtbl.mem (W.assigned_names [ s ]) n in
    if assigns body.(i) then nope "the same statement assigns it";
    let j = ref (-1) in
    Array.iteri (fun k s -> if !j < 0 && k > i && assigns s then j := k) body;
    if !j < 0 then nope "no later top-level statement assigns it";
    let sj = body.(!j) in
    let ty =
      let rec lit (e : A.expr) = match e.desc with
        | A.Constant (A.Int _ | A.Float _ | A.Str _ | A.Bool _) -> true
        | A.UnaryOp ((A.USub | A.UAdd), x) -> lit x
        | A.BinOp (a, _, b) -> lit a && lit b
        | _ -> false in
      match sj.s with
      | A.Assign ([ { desc = A.Name m; _ } ], v) when m = n && lit v -> (check_expr p v).ty
      | A.Assign ([ { desc = A.Name m; _ } ], _) when m = n ->
        nope "its type is not known here; annotate the assignment (x: T = ...) or assign a literal"
      | A.AnnAssign ({ desc = A.Name m; _ }, a, Some _, _) when m = n -> ann_ty p.menv a
      | A.FunctionDef f when f.fname = n ->
        let a = f.fargs in
        if f.is_async || W.contains_yield f.body || f.decorators <> [] || a.posonlyargs <> [] || a.vararg <> None || a.kwonlyargs <> []
           || a.kwarg <> None || a.defaults <> [] || f.type_params <> [] then
          nope "the function it names is a generator, async, generic, decorated or takes defaults, *args or keyword-only parameters";
        let pt (x : A.arg) = match x.annotation with Some t -> ann_ty p.menv t | None -> nope "the function it names has unannotated parameters" in
        let ret = match f.returns with Some r -> ann_ty p.menv r | None -> nope "the function it names has no return annotation" in
        TFunc (List.map pt a.args, ret)
      | _ -> nope "its first assignment is not a plain `name = value`, `name: T = value` or def" in
    let v = declare_var p loc n ty in
    box p loc v;
    let fname = Names.hidden ("bound_" ^ n) in
    let flag = declare_var p loc fname TBool in
    box p loc flag;
    v.vforward <- Some fname;
    flag.vforward <- Some "";
    true

(* A closure reads [v], the `as` name of an enclosing except clause: CPython deletes the name at
   the clause's end, however the clause is left, so a call of the closure after it raises
   NameError ("cannot access free variable ..."). [v] goes into a cell with a flag, in a cell too,
   as for forward_ref: check_try sets the flag at the clause's start and clears it in a finally
   around the clause's body, and every read of [v] in a closure tests it (check_name). *)
and clause_name_read fs loc (v : var) =
  let rec owner s =
    if List.exists (function Some w -> w == v | None -> false) s.handler then Some s
    else match s.outer with Some o -> owner o | None -> None in
  match owner fs with
  | Some o when o != fs ->
    box fs loc v;
    (* a clause at the module's top (or in a function where the name is `global`): the closure
       reads a module variable, whose NameError is a global's *)
    let global = (match !top_scope with Some t -> t == o | None -> false)
                 || (match Hashtbl.find_opt o.vars v.vname with Some g -> g.vglobal <> None | None -> false) in
    let fname = Names.hidden ((if global then "clause_global_" else "clause_") ^ v.vname) in
    let flag = declare_var o loc fname TBool in
    box o loc flag;
    v.vforward <- Some fname;
    flag.vforward <- Some ""
  | _ -> ()

(* Whether [n] is `cls` in a class method (or a closure or lambda in one): the class of the object
   the method runs on. *)
and class_name fs n =
  n = "cls" && (match fctx.binding with Class _ -> true | _ -> false)
  && lookup_local fs n = None && not (Hashtbl.mem fs.local_names n)

(* The object a class method runs on, whose class is `cls`: self, or the parameter of the
   function a generator method makes *)
and class_receiver fs loc =
  match fctx.binding with
  | Class (Some n) -> check_expr fs (A.mk (A.Name n) loc)
  | _ ->
    let rec mark s = match s.outer with Some o -> s.uses_self <- true; mark o | None -> () in
    mark fs;
    let rec cls s = match s.self_cls, s.outer with Some c, _ -> c | None, Some o -> cls o | None, None -> assert false in
    mk Self (TClass (self_type_of (cls fs))) loc

(* The class `self` has in the method being checked: its Self where the signature names one (mypy) *)
and self_type_of (c : cls) = if fctx.self_type && c.origin = None then self_class c else c

(* What a call of a method of class [owner] on an object of class [c] gives, [raw] the type the
   method's signature has and [call] the call at a type: with a Self in it, of [c]. Where [c] is a
   class below [owner] the C++ gives an [owner], checked to be a [c] (as it is, unless an object
   was passed through [owner]'s type). *)
and self_result fs loc (c : cls) (owner : cls) (raw : ty) (call : ty -> expr) =
  if not (mentions_self raw) || generic_of c == generic_of owner then call (member_ty c raw)
  else begin
    let owner = as_seen_from c owner in
    let narrow (x : expr) = call_builtin (Narrow (TClass (unself c))) (TClass c) loc [ x ] in
    match raw with
    | TClass { cself = true; _ } -> narrow (call (TClass owner))
    | TOptional (TClass { cself = true; _ }) ->
      let v = new_var (Hidden.self_result loc) (TOptional (TClass owner)) and r = new_var (Hidden.self_narrowed loc) (TOptional (TClass c)) in
      Hashtbl.replace fs.vars v.vname v;
      Hashtbl.replace fs.vars r.vname r;
      let set = mk_stmt (Assign (v, call v.vty)) loc in
      let none = mk_stmt (Assign (r, mk None_ r.vty loc)) loc in
      let read = mk (Local v) v.vty loc in
      let some = mk_stmt (Assign (r, narrow read)) loc in
      mk (Comp ([ set; mk_stmt (If (mk (IsNone (read, true)) TBool loc, [ none ], [ some ])) loc ], r)) r.vty loc
    | _ -> no_inner_self loc c owner raw; assert false
  end

(* A Self inside another type (list[Self]) of a class above [c]: another C++ type for each class *)
and no_inner_self loc (c : cls) (owner : cls) (t : ty) =
  if generic_of c != generic_of owner && self_inside t then
    error loc "a %s of %s used on an object of its subclass %s is not supported yet (a Self inside another type)" (ty_name t) owner.cname (generic_of c).cname

(* What `base.attr` names where [base] is a class and [attr] one of its static or class methods:
   the object the method runs on. For `C` and `Box[int]` it is the class's own (ClassObject);
   for `cls` the object the method being checked runs on, whose class it is; for `type(x)` x. *)
and class_level_receiver fs (base : A.expr) attr =
  let has (c : cls) = match find_method c attr with Some m -> is_class_level m | None -> false in
  match base.desc with
  | A.Name n when class_name fs n -> Some (class_receiver fs base.loc)
  | A.Name n -> (
    match global_of fs n with
    | Some (GClass c) when has c ->
      if c.tparams <> [] then
        error base.loc "calling a static or class method of the generic class %s needs its type arguments here: %s[...].%s" n n attr;
      Some (class_object base.loc c)
    | _ -> None)
  | A.Subscript ({ desc = A.Name n; _ }, _) -> (
    match global_of fs n with
    | Some (GClass c) when c.tparams <> [] && (has c || const_owner c attr <> None) -> (
      match ann_ty fs.menv base with TClass i -> Some (class_object base.loc i) | _ -> None)
    | _ -> None)
  | A.Call ({ desc = A.Name "type"; _ }, [ x ], []) when builtin_name fs "type" -> (
    match (check_expr fs x).ty with
    | TClass c when has c || const_owner c attr <> None -> Some (check_expr fs x)
    | _ -> None)
  | _ -> None

and class_object loc (c : cls) =
  let rec host (k : cls) = k.chost <> None || (match k.base with Some b -> host b | None -> false) in
  if host c then error loc "a static or class method called on %s, a class deriving from a host class, is not supported yet: call it on an object" c.cname;
  call_builtin (ClassObject c) (TClass c) loc []

(* cls(...) in a class method: C(...) where nothing derives from the class, else the maker of the
   receiver's class (Decl.add_makers), a class method called on the same object *)
and cls_call ?recv fs loc args (kws : A.keyword list) =
  let recv = match recv with Some r -> r | None -> class_receiver fs loc in
  let c = match recv.ty with TClass c -> c | _ -> assert false in
  if List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args
  || List.exists (fun (k : A.keyword) -> k.arg = None) kws then
    error loc "cls(...) with * or ** arguments is not supported yet";
  let as_self (x : expr) = { x with ty = TClass c } in
  if Decl.makes_itself c then as_self (construct fs loc (generic_of c) args kws)
  else
    let shape = List.map (fun (k : A.keyword) -> Option.get k.arg) kws in
    match find_method c (Decl.maker_name c (List.length args) shape) with
    | Some m ->
      Stdmods.(if not (checks_abstract c) then check_instantiable loc c);
      as_self @@ object_method_call fs loc (A.mk (A.Name "cls") loc) recv c m.mname (args @ List.map (fun (k : A.keyword) -> k.value) kws) []
    | None ->
      (* arguments its __init__ does not take: the error of C(...) *)
      let x = as_self (construct fs loc c args kws) in
      (* an inference run: the types the call gives the __init__s, the subclasses' too; the check
         after it, with the hints, has the makers *)
      if !Implicit.active then begin
        List.iter (fun (d : cls) ->
            if d != c && subclass d c then
              match find_method d "__init__" with
              | Some m when implicit_meth m && m.mcls == d -> (try ignore (construct fs loc d args kws) with Syntax.Diag.Error _ -> ())
              | _ -> ()) !all_classes;
        x
      end
      else if c.tparams <> [] then error loc "cls(...) in a generic class is not supported yet: write %s(...)" c.cname
      else error x.loc "cls(...) of a class whose __init__ has no type hints is not supported yet: annotate the __init__ of %s" c.cname

(* -- the constants of classes (Class_consts) -- *)

(* The value of class [k]'s own constant [attr] *)
and constant_value fs loc (k : cls) attr =
  match List.find_opt (fun (x : const) -> x.kname = attr) k.classvars with
  | Some x -> mk (Const x) x.kty loc
  | None ->
    let h = List.assoc attr k.moved in
    (* (typed by the module's initialisation, which may be under way: its variable then) *)
    let started = match !top_scope with
      | Some t when k.cmod = !cur_mod && not (Hashtbl.mem fs.menv.globals h) -> Hashtbl.find_opt t.vars h
      | _ -> None in
    if started <> None then local_expr fs (Option.get started) loc
    else if k.cmod = !cur_mod then
      match Hashtbl.find_opt fs.menv.globals h with
      | Some (GVar v) when lookup_local fs h = None && not !Decl.in_def_time -> local_expr fs v loc
      | _ -> check_expr fs (A.mk (A.Name h) loc)
    else
      match Option.bind (Hashtbl.find_opt pctx.module_globals k.cmod) (fun g -> Hashtbl.find_opt g h) with
      | Some (GConst { kty = TStr; kvalue = { e = Str _; _ } as v; _ }) -> { v with loc }
      | Some (GConst x) -> mk (Const x) x.kty loc
      | Some (GVar v) -> local_expr fs v loc
      | _ -> error loc "%s.%s is not known yet here: annotate it (%s: ClassVar[T] = ...)" k.cname attr attr

(* [attr], a constant of [c]'s chain, read on the class ([recv] None) or through an object: the
   object's class may be one below [c] that gives it another value, so there the class of the
   object gives it (const_getter), where the program has such a class *)
and class_constant fs loc (c : cls) attr (recv : expr option) =
  let o = Option.get (const_owner c attr) in
  match recv with
  | None -> constant_value fs loc o attr
  | Some r ->
    let simple = match r.e with Local _ | Self | Call (Builtin { bk = ClassObject _; _ }, _, _) -> true | _ -> false in
    let fixed = List.mem attr o.finals || Decl.makes_itself (generic_of c) || not (Class_consts.maybe_overridden attr) in
    if simple && fixed then constant_value fs loc o attr
    else begin
      let m = const_getter fs loc o attr in
      mk (Call (Method m, [ r ], [ 0 ])) m.msig.ret loc
    end

(* The hidden class method that gives [attr], of the type it has in [o], for the class of its
   object: a method of the topmost class of [o]'s chain that gives it that type, overridden by each
   class below that binds it (those the program has declared; a module checked later adds its own,
   constant_getters). *)
and const_getter fs loc (o : cls) attr =
  let ret = (constant_value fs loc o attr).ty in
  let rec root (k : cls) =
    match Option.bind k.base (fun b -> const_owner b attr) with
    | Some b when equal_ty (constant_value fs loc b attr).ty ret -> root b
    | _ -> k in
  let root = root o in
  let name = Class_consts.getter attr (Decl.depth root) in
  let has (k : cls) = List.find_opt (fun (m : meth) -> m.mname = name) k.methods in
  let own = List.filter (fun (k : cls) -> derives k root && Hir.own_attribute k attr && k.origin = None) !all_classes in
  let own = List.stable_sort (fun a b -> compare (Decl.depth a) (Decl.depth b)) own in
  List.iter (fun (k : cls) ->
      if has k = None && constant_known k attr then begin
        if not (List.exists (fun (x : const) -> x.kname = attr) k.classvars || List.mem_assoc attr k.moved) then
          error k.cloc "%s.%s, a constant of the class %s, is something else in %s: not supported" root.cname attr root.cname k.cname;
        let l = k.cloc in
        let args = { A.posonlyargs = []; args = [ { A.name = "cls"; annotation = None; aloc = l } ]; vararg = None; kwonlyargs = [];
                     kw_defaults = []; kwarg = None; defaults = [] } in
        let mast = { A.fname = name; fargs = args; body = []; decorators = [ A.mk (A.Name "classmethod") l ]; returns = None; type_params = []; is_async = false } in
        let value = expect_ty l ~target:ret (constant_value fs l k attr) in
        let m = { mname = name; mcls = k; msig = { params = []; ret }; mbody = [ mk_stmt (Return (Some value)) l ]; mloc = l; mdoc = None; mast;
                  mraises = []; mfails = false; mvirtual = false; moverrides = []; mnoalloc = None; mnoraise = None; munsafe = None; mhost = None; mmono = [] } in
        (match Option.bind k.base (fun b -> find_method b name) with
         | Some bm -> bm.mvirtual <- true; bm.moverrides <- bm.moverrides @ [ m ]
         | None -> ());
        (* the getters last, by name: the VM's slots are the same in each chunk of the REPL,
           whichever constant is read first *)
        let getters, others = List.partition (fun (m : meth) -> Class_consts.is_getter m.mname) k.methods in
        k.methods <- others @ List.sort (fun (a : meth) (b : meth) -> compare a.mname b.mname) (m :: getters)
      end) own;
  match find_method o name with
  | Some m -> m
  | None -> error loc "%s.%s is read here before the module's top gave it its value" o.cname attr

(* Whether class [k]'s constant [attr] has its type yet: a variable of the module being checked
   gets it from the module's initialisation *)
and constant_known (k : cls) attr =
  match List.assoc_opt attr k.moved with
  | None -> true
  | Some h -> (match Option.bind (Hashtbl.find_opt pctx.module_globals k.cmod) (fun g -> Hashtbl.find_opt g h) with
      | Some (GConst _ | GVar _) -> true
      | _ -> k.cmod = !cur_mod && (match !top_scope with Some t -> Hashtbl.mem t.vars h | None -> false))

(* The constant a base of [n]'s class has of the same name, with its type *)
and inherited_constant fs n =
  match Hashtbl.find_opt Class_consts.constant_of n with
  | None -> None
  | Some (cname, attr) -> (
    match Hashtbl.find_opt fs.menv.globals cname with
    | Some (GClass c) ->
      Option.map (fun (o : cls) -> (o, (constant_value fs A.no_loc o attr).ty)) (Option.bind c.base (fun b -> const_owner b attr))
    | _ -> None)

(* mypy's rule for a constant a base class has too *)
and check_constant_type loc t (base : cls) bt =
  let fits =
    equal_ty t bt || assignable ~target:bt t || (bt = TFloat && t = TInt)
    || (try ignore (expect_ty loc ~target:bt (mk (Local (new_var "_" t)) t loc)); true with Syntax.Diag.Error _ -> false) in
  if not fits then
    error loc "Incompatible types in assignment (expression has type \"%s\", base class \"%s\" defined the type as \"%s\")" (ty_name t) base.cname (ty_name bt)

(* Each constant of the module's classes that a base has too, once the module's initialisation gave every
   one its type: of a type the base's takes, and the base's getter, if one was made, overridden *)
and constant_getters fs classes =
  List.iter (fun ((c : cls), _, _) ->
      List.iter (fun attr ->
          (* (in the REPL a class's getters are there from its own chunk on; dynamic code reads by them) *)
          if (!Class_consts.open_ended || Hashtbl.length Types.dynamic_mods > 0) && c.tparams = [] then ignore (const_getter fs c.cloc c attr);
          match Option.bind c.base (fun b -> const_owner b attr) with
          | None -> ()
          | Some o ->
            check_constant_type c.cloc (constant_value fs c.cloc c attr).ty o (constant_value fs c.cloc o attr).ty;
            List.iter (fun (k : cls) ->
                if List.exists (fun (m : meth) -> m.mname = Class_consts.getter attr (Decl.depth k)) k.methods then ignore (const_getter fs c.cloc k attr))
              (List.map generic_of (strict_ancestors c)))
        (List.map (fun (k : const) -> k.kname) c.classvars @ List.map fst c.moved)) classes

and check_attribute fs loc (base : A.expr) attr =
  match class_level_receiver fs base attr with
  | Some recv when (match recv.ty with TClass c -> find_method c attr <> None | _ -> false) ->
    let c = match recv.ty with TClass c -> c | _ -> assert false in
    if not (is_class_level (Option.get (find_method c attr))) then
      error loc "%s.%s is a method of an object: reading it from the class is not supported" c.cname attr;
    field_access fs loc recv attr
  | Some ({ ty = TClass c; _ } as recv) when const_owner c attr <> None -> class_constant fs loc c attr (Some recv)
  | Some { ty = TClass c; _ } when attr <> "__name__" && attr <> "__qualname__" && attr <> "__module__" ->
    error loc "%s has no class attribute %s" c.cname attr
  | _ ->
  match base.desc with
  (* super().x: the getter the base classes give, called on self *)
  | A.Call ({ desc = A.Name "super"; _ }, [], []) when builtin_name fs "super" -> super_call ~read:true fs loc attr [] []
  | A.Name m -> (
    match global_of fs m with
    | Some (GModule MArray) when attr = "typecodes" -> mk (Str "bBuwhHiIlLqQfd") TStr loc
    | Some (GModule MSys) when attr = "argv" -> builtin_const SysArgv (TList TStr) loc (mk None_ TNone loc)
    | Some (GModule MSys) when attr = "maxsize" ->
      (* an int is N bits (SPEC.md 3.3), so the largest list index and int is 2**(N - 1) - 1, as
         CPython's sys.maxsize is on a 64-bit build *)
      mk (Int (Syntax.Int_mode.max_value ())) TInt loc
    | Some (GModule (MCffi (cm, true))) when Hashtbl.mem cffi_funcs (!cur_mod, cm, attr) ->
      error loc "the C function %s.%s can only be called here (a C function as a value comes later)" m attr
    | Some (GModule (MCffi (cm, true))) -> (
      match Cdata_check.lib_value (Ffi.find cm) loc attr with
      | Some x -> x
      | None -> cffi_unknown loc cm m attr)
    | Some (GModule (MCffi (cm, false))) -> Cdata_check.ffi_attribute (Ffi.find cm) loc m attr
    | Some (GModule MSys) when not !Stdmods.files_allowed && List.mem attr [ "stdin"; "stdout"; "stderr" ] ->
      error loc "%s" (Stdmods.no_files (Printf.sprintf "%s.%s" m attr))
    | Some (GModule _) -> error loc "%s.%s is not supported" m attr
    | Some (GClass c) when lookup_local fs m = None && List.mem attr [ "__name__"; "__qualname__"; "__module__" ] ->
      (* a class's names, known when compiling *)
      mk (Str (match attr with "__module__" -> py_module_of c | "__name__" -> Syntax.Nested.own_name c.cname | _ -> c.cname)) TStr loc
    | Some (GClass c) when const_owner c attr <> None -> class_constant fs loc c attr None
    (* C.x of a class attribute of dynamic code: its module variable, of C or the nearest base *)
    | Some (GClass c) when dynamic_now () && lookup_local fs m = None && class_attr_owner fs c attr <> None ->
      check_expr fs (A.mk (A.Name (Option.get (class_attr_owner fs c attr))) loc)
    | Some (GEnum en) -> (
      let rec find i = function
        | [] -> (
          (* an alias: the member with its value *)
          match List.assoc_opt attr en.ealiases with
          | Some k -> k
          | None -> error loc "%s has no member %s" en.ename attr)
        | (n, _) :: rest -> if n = attr then i else find (i + 1) rest
      in
      mk (EnumMember (en, find 0 en.members)) (TEnum en) loc)
    | Some (GTyping "reflect") when lookup_local fs m = None -> error loc "snakehead.reflect.%s is not supported as a value" attr
    | _ -> field_access fs loc (check_expr fs base) attr)
  | A.Attribute ({ desc = A.Name r; _ }, "Kind") when is_reflect_module fs.menv r && lookup_local fs r = None -> (
    (* reflect.Kind.FLOAT: a member of the runtime's Enum *)
    match List.find_index (( = ) attr) Reflect_types.kind_names with
    | Some k -> mk (EnumMember (Reflect_types.kind_enum, k)) (TEnum Reflect_types.kind_enum) loc
    | None -> error loc "reflect.Kind has no member %s" attr)
  | _ -> field_access fs loc (check_expr fs base) attr

and field_access fs loc (b : expr) attr =
  let b = settle (Attr attr) b in
  let given = b in
  let b = attribute_read (as_bound b) attr in
  match b.ty with
  | TClass _ when Cdata_check.is_cdata b.ty -> Cdata_check.attribute loc b attr
  | TArray _ when Array_check.attribute loc b attr <> None -> Option.get (Array_check.attribute loc b attr)
  | TClass c when is_typeddict c ->
    error loc "a TypedDict's keys are read as d[\"%s\"] (it has no attribute %s)" attr attr
  | TClass c when subclass c Exceptions.base_exc && List.mem attr exception_attributes
                  && (ensure_fields fs.menv c ~reader:fs; find_field c attr = None) ->
    (* __cause__ and __context__ narrow as a field does (Narrow.narrow_key) *)
    narrowed_field fs (exception_attribute loc b attr)
  (* a class's own attribute (SPEC.md 4.2): SystemExit.code (typeshed's sys._ExitCode) and
     StopIteration.value (Any), from the args as CPython's __init__ sets them *)
  | TClass c when ((attr = "code" && subclass c (Exceptions.find "SystemExit"))
                   || (attr = "value" && subclass c (Exceptions.find "StopIteration")))
                  && (ensure_fields fs.menv c ~reader:fs; find_field c attr = None) ->
    if attr = "code" && known_when_run loc "the type of a SystemExit's code" then dyn "getattr:code" TAny loc [ b ]   (* (of any type) *)
    else if attr = "code" then
      call_rt (runtime ~allocates:nothing ~fails:true ~escape:ArgsPrinted (CFunc "snakehead::exception_code")) (TUnion [ TInt; TStr; TNone ]) loc [ b ]
    else call_rt (runtime ~allocates:nothing ~escape:ArgsPrinted (CFunc "snakehead::exception_value")) TAny loc [ b ]
  (* OSError's own, as typeshed types them (winerror is Windows') *)
  | TClass c when List.mem attr [ "errno"; "strerror"; "filename"; "filename2"; "winerror" ]
                  && subclass c (Exceptions.find "OSError")
                  && (ensure_fields fs.menv c ~reader:fs; find_field c attr = None) ->
    let fails, ty = match attr with
      | "errno" -> (true, TUnion [ TInt; TNone ])
      | "strerror" -> (true, TUnion [ TStr; TNone ])
      | "winerror" -> (true, TInt)
      | _ -> (false, TAny) in
    call_rt (runtime ~allocates:nothing ~fails ~escape:ArgsPrinted (CFunc ("snakehead::os_error_" ^ attr))) ty loc [ b ]
  (* UnicodeDecodeError's and UnicodeEncodeError's own: encoding, object, start, end and reason, as
     typeshed types them (object: the bytes decoded, the str encoded), from the codec that raised it *)
  | TClass c when List.mem attr [ "encoding"; "object"; "start"; "end"; "reason" ]
                  && (subclass c (Exceptions.find "UnicodeDecodeError") || subclass c (Exceptions.find "UnicodeEncodeError"))
                  && (ensure_fields fs.menv c ~reader:fs; find_field c attr = None) ->
    let decode = subclass c (Exceptions.find "UnicodeDecodeError") in
    let name, ty = match attr with
      | "start" | "end" -> (attr, TInt)
      | "object" -> ((if decode then "decode_object" else "encode_object"), (if decode then TBytes else TStr))
      | _ -> (attr, TStr) in
    call_rt (runtime ~allocates:nothing ~fails:true ~escape:ArgsPrinted (CFunc ("snakehead::unicode_error_" ^ name))) ty loc [ b ]
  | TClass c -> (
    ensure_fields fs.menv c ~reader:fs;
    match find_field c attr with
    | Some f when has_class_value c attr -> instance_attribute fs loc b c f
    | Some f ->
      if mentions_self f.fty then
        Option.iter (fun (o : cls) ->
            if generic_of o != generic_of c then
              error loc "the field %s of %s, a %s, read on an object of its subclass %s is not supported yet: annotate it as %s's, or read it in %s" attr
                o.cname (ty_name f.fty) (generic_of c).cname o.cname o.cname) (field_owner c attr);
      narrowed_field fs (mk (Field (b, c, f)) (member_ty c f.fty) loc)
    | None when const_owner c attr <> None ->
      let x = class_constant fs loc c attr (Some b) in
      (match x.ty with
       | TFunc _ | TOptional (TFunc _) ->
         error loc "%s.%s, a function, read through an object is not supported: CPython binds it to the object, as a method; read it on the class (%s.%s)" c.cname attr c.cname attr
       | _ -> x)
    | None -> (
      (* (a property of a class of stdlib/ that a subclass there gives a narrower type, which an override
         cannot have: pathlib's Path.parents, of Paths) *)
      let narrower = find_method c ("_snk_narrow_" ^ attr) in
      match (match narrower with Some _ -> narrower | None -> find_method c attr) with
      | Some m when is_property m && implicit_meth m ->
        (* a getter without hints: inferred as a call of it with no arguments is (its result
           from its body) *)
        implicit_method_call fs loc b m [] []
      | Some m when is_property m ->
        (* a property (a host class's, or a script class's @property): a call of its method on
           the object *)
        self_result fs loc c m.mcls m.msig.ret (fun t -> mk (Call (Method m, [ b ], [ 0 ])) t loc)
      | Some m ->
        (* a bound method as a value: the object is read now *)
        if String.length attr > 4 && String.sub attr 0 2 = "__" && attr <> "__call__" then error loc "%s as a value is not supported" attr;
        if Log_calls.is_method m then Log_calls.no_value loc (m.mcls.cname ^ "." ^ attr);
        if m.mast.type_params <> [] then error loc "a generic method as a value is not supported yet";
        if method_overloads c m <> None then error loc "the overloaded method %s.%s as a value is not supported yet: call it" c.cname attr;
        plain_params loc attr m.msig.params;
        if generic_of c != generic_of m.mcls && signature_names_self m.msig then
          error loc "%s.%s, whose signature names Self, as a value of an object of its subclass %s is not supported yet: write a lambda" m.mcls.cname attr (generic_of c).cname;
        let pts = List.map (fun p -> member_ty c p.pty) m.msig.params and r = member_ty c m.msig.ret in
        if m.mcls.chost <> None && m.mhost <> None then method_lambda fs loc b attr pts r   (* a host class's *)
        else mk (BoundMethod (b, m)) (TFunc (pts, r)) loc
      | None -> (
        match Reflect_types.later_attribute c attr with
        | Some why -> error loc "%s" why
        | None -> (
          match field_of_implicit_init c attr with
          | Some why when !Implicit.active -> raise (Implicit.Unfilled (loc, why, !Syntax.Diag.file))
          | Some why -> error loc "%s" why
          | None ->
            frame_summary_attribute loc c attr;
            (* dynamic code: looked up when it runs (a class attribute of the object's class) *)
            if dynamic_now () && unboxable b.ty = None then
              if attr = "__class__" then dyn "builtin:type" TAny loc [ to_any loc b ] else dyn ("getattr:" ^ attr) TAny loc [ b ]
            else (of_inner_class loc c attr; error loc "%s has no attribute %s" c.cname attr)))))
  | TOptional (TClass _) | TOptional TTraceback -> error loc "this value may be None: test `is not None` first"
  | TTraceback -> traceback_attribute loc b attr
  | TAny when dynamic_now () && attr = "__class__" -> dyn "builtin:type" TAny loc [ b ]
  | TAny when dynamic_now () -> dyn ("getattr:" ^ attr) TAny loc [ b ]
  (* typed code's Color.RED, of an Enum of dynamic code: an object of the class *)
  | TType (TClass c) when not (dynamic_now ()) && Dynamic.is_enum_class c && String.length attr > 0 && attr.[0] <> '_' ->
    for_dynamic (fun () -> dyn_to loc ~target:(TClass c) (dyn ("getattr:" ^ attr) TAny loc [ to_any loc b ]))
  | TAny -> any_use loc ("reading its attribute " ^ attr)
  | TExcType -> field_access fs loc { b with ty = TType (TClass Exceptions.base_exc) } attr   (* __exit__'s exc_type *)
  | TType _ -> (
    match attr with
    (* (one a class defined inside another may have) *)
    | "__qualname__" when (match b.ty with TType (TClass c | TOptional (TClass c)) -> not c.cbuiltin | _ -> true) && inner_classes () ->
      call_rt (runtime ~allocates:(Some "allocates a str") (CFunc "snakehead::type_attr_qualname")) TStr loc [ b ]
    | "__name__" | "__qualname__" ->
      call_rt (runtime ~allocates:(Some "allocates a str") (CFunc "snakehead::type_attr_name")) TStr loc [ b ]
    | "__module__" -> call_rt (runtime ~allocates:(Some "allocates a str") (CFunc "snakehead::type_attr_module")) TStr loc [ b ]
    | _ when dynamic_now () -> dyn ("getattr:" ^ attr) TAny loc [ b ]   (* a class attribute, a method *)
    | _ -> (
      match b.e, b.ty with
      | TypeRef _, TType ((TInt | TFloat | TStr | TBool) as t) ->
        let n = ty_name t in
        error loc "the built-in %s as a value (or its methods, %s.name) is not supported here: write a lambda" n n
      | _ -> error loc "a type object's %s is not supported (__name__, __qualname__ and __module__ are)" attr))
  | TEnum en -> (
    match attr with
    | _ when List.mem attr en.eprops ->
      (* a property: its function, on the member *)
      let fn = List.assoc attr en.emethods in
      mk (Call (Func fn, [ b ], [ 0 ])) fn.fsig.ret loc
    | "name" when is_flag en ->
      (* a combination of a Flag's members is named by them; 0 has no name *)
      call_rt (runtime ~allocates:(Some "allocates a str") (CFunc "enum_name_or_none_")) (TUnion [ TStr; TNone ]) loc [ b ]
    | "name" -> call_builtin EnumName TStr loc [ b ]
    | "value" -> call_builtin EnumValue (enum_value_ty en) loc [ b ]
    | _ -> error loc "%s has no attribute %s (an Enum member has .name and .value)" en.ename attr)
  (* a built-in value's method, or no attribute: known when it runs (not of a typed list, which
     is boxed as a copy) *)
  | (TFunc _ | TStr | TInt | TFloat | TBool | TList TAny | TTupleOf TAny | TTuple _ | TDict (TStr, TAny)) when dyn_boxable [ b ] ->
    dyn ("getattr:" ^ attr) TAny loc [ b ]
  | TUnion ts -> union_field fs loc given b ts attr
  | TList t when attr = "append" && not (dynamic_now ()) -> method_lambda fs loc b attr [ t ] TNone   (* xs.append as a value *)
  | t -> error loc "%s has no attribute %s" (ty_name t) attr

(* A method the runtime or a host has, as a value: a lambda calling it on the object, which is read
   now (the outer lambda's argument), as a host function's (check_name) *)
and method_lambda fs loc (b : expr) attr pts r =
  let recv = "__snakehead_self" in
  let outer = check_lambda fs ~expected:(TFunc ([ b.ty ], TFunc (pts, r))) loc
      { A.posonlyargs = []; args = [ { A.name = recv; annotation = None; aloc = loc } ]; vararg = None;
        kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] }
      (* (the inner lambda one column on: a closure is named by its place, and no
         lambda of the source starts inside the receiver's expression) *)
      (host_lambda_ast { loc with col = loc.col + 1 } (List.length pts) (fun args ->
           A.mk (A.Call (A.mk (A.Attribute (A.mk (A.Name recv) loc, attr)) loc, args, [])) loc)) in
  mk (CallValue (outer, [ b ], [ 0 ])) (TFunc (pts, r)) loc

(* r.line of a union whose members (those left by the narrowing) all have the attribute: read of
   the member it holds, as mypy types it (the union of the types, where they differ). *)
and union_field fs loc given (b : expr) ts attr =
  let left = union_left given ts in
  let has = function
    | TClass c when not (is_typeddict c || is_protocol c) ->
      ensure_fields fs.menv c ~reader:fs;
      find_field c attr <> None || (match find_method c attr with Some m -> is_property m | None -> false)
    | _ -> false in
  (match List.filter (fun t -> not (has t)) left with
   | t :: _ -> error loc "%s has no attribute %s: a field is read of a union where each member's class has it, and %s has none" (ty_name (TUnion left)) attr (ty_name t)
   | [] -> ());
  of_each_member fs loc b ts left (fun x -> field_access fs loc x attr)

(* The members of the union [ts] that [given] may hold where it is read *)
and union_left (given : expr) ts =
  match List.assq_opt given fctx.narrowed_reads with Some (TUnion us) -> us | _ -> ts

(* What [of_member] gives of the member that [b], a union of [ts], holds, one of [left]: [b] read once, and of the
   union of the types where they differ *)
and of_each_member fs loc (b : expr) ts left (of_member : expr -> expr) =
  bind_first fs "union" loc b (fun b ->
      let reads = List.map (fun t ->
          let k = Option.get (List.find_index (equal_ty t) ts) in
          (k, of_member (mk (UnionGet (b, k)) t b.loc))) left in
      if List.for_all (fun (_, (r : expr)) -> r.ty = TNone) reads then begin
        (* calls without a result: statements *)
        let rec chain = function
          | [] -> []
          | [ (_, r) ] -> [ mk_stmt (ExprStmt r) loc ]
          | (k, r) :: rest -> [ mk_stmt (If (mk (IsInstance (b, k)) TBool loc, [ mk_stmt (ExprStmt r) loc ], chain rest)) loc ] in
        let res = new_var (Hidden.part "union_none" loc) TNone in
        mk (Comp (chain reads @ [ mk_stmt (Assign (res, mk None_ TNone loc)) loc ], res)) TNone loc
      end
      else
      let types = List.fold_left (fun acc (_, (r : expr)) -> if List.exists (equal_ty r.ty) acc then acc else acc @ [ r.ty ]) [] reads in
      let ty = match types with [ t ] -> t | ts -> Types.union_ty loc (List.map (fun t -> (loc, t)) ts) in
      let rec chain = function
        | [] -> assert false
        | [ (_, r) ] -> expect_ty loc ~target:ty r
        | (k, r) :: rest -> mk (IfExp (mk (IsInstance (b, k)) TBool loc, expect_ty loc ~target:ty r, chain rest)) ty loc in
      chain reads)

(* x.m(...) of a union: the method of the member it holds, as mypy types it. The arguments are written once in each
   member's call, of which one runs. *)
and union_method fs loc (f : A.expr) given (b : expr) ts attr args kws =
  let left = union_left given ts in
  of_each_member fs loc b ts left (fun x -> method_call fs loc f x attr args kws)

(* b.f = v or b.f op= v of [b], a union of classes: [set] for the member it holds, in a local of its own *)
and union_store fs loc (b : A.expr) f (set : A.expr -> A.stmt) =
  let bx = check_expr fs b in
  let whole = as_bound bx in
  let ts = match whole.ty with TUnion ts -> ts | _ -> assert false in
  let left = union_left bx ts in
  List.iter (function
      | TNone -> error loc "this value may be None: test `is not None` first"
      | TClass _ -> ()
      | t -> error loc "%s has no attribute %s to assign" (ty_name t) f) left;
  let local n ty =
    let v = new_var n ty in
    Hashtbl.replace fs.vars n v;
    v in
  let held = local (Hidden.part "union_object" b.loc) whole.ty in
  (* (the statements' ids in order: Cpp_shape.place) *)
  let hold = mk_stmt (Assign (held, whole)) loc in
  let of_member t =
    let k = Option.get (List.find_index (equal_ty t) ts) in
    let v = local (Hidden.part (Printf.sprintf "union_member%d" k) b.loc) t in
    let take = mk_stmt (Assign (v, mk (UnionGet (mk (Local held) held.vty loc, k)) t loc)) loc in
    (k, take :: check_stmt fs (set (A.mk (A.Name v.vname) b.loc))) in
  let parts = List.map of_member left in
  let rec chain = function
    | [] -> []
    | [ (_, body) ] -> body
    | (k, body) :: rest -> [ mk_stmt (If (mk (IsInstance (mk (Local held) held.vty loc, k)) TBool loc, body, chain rest)) loc ] in
  fs.narrowed <- drop_field f fs.narrowed;
  let set = chain parts in
  hold :: set

(* Whether [b], an attribute's object in a target, is a union *)
and is_union_object fs (b : A.expr) =
  (match b.desc with
   | A.Name n -> (match lookup_local fs n with Some _ -> true | None -> (match global_of fs n with Some (GVar _) -> true | _ -> false))
   | A.Attribute _ | A.Subscript _ | A.Call ({ desc = A.Name _; _ }, _, _) -> true
   | _ -> false)
  && match (try (as_bound (check_expr_ fs b)).ty with Syntax.Diag.Error _ -> TNone) with TUnion _ -> true | _ -> false

(* [x] as the union [u], which has its type's members: a `T | None` of an object, a pointer, is
   None or a T of it. *)
and as_union fs loc u (x : expr) =
  match (x.ty, u) with
  | TOptional t, TUnion _ ->
    bind_first fs "operand" loc x (fun x ->
        mk (IfExp (mk (IsNone (x, true)) TBool loc,
                   expect_ty loc ~target:u (mk None_ TNone loc),
                   expect_ty loc ~target:u { x with ty = t })) u loc)
  | _ -> expect_ty loc ~target:u x

(* [k] of [x] held in a local, evaluated once and before what [k] makes evaluates: [x] itself where
   it is a local already, else in a hidden one (the statements of an expression, Comp). *)
and bind_first ?(always = false) fs name loc (x : expr) (k : expr -> expr) =
  match x.e with
  | (Local _ | Self) when not always -> k x
  | _ ->
    (* a name of its own: each attribute of p.node.r.line starts at one place, and an expression
       may be checked for several tests (p.node.line in (1, 2)) *)
    let rec free n =
      let part = if n = 1 then name else Printf.sprintf "%s%d" name n in
      if Hashtbl.mem fs.vars (Hidden.part part loc) then free (n + 1) else part in
    let name = free 1 in
    let v = new_var (Hidden.part name loc) x.ty in
    Hashtbl.replace fs.vars v.vname v;
    (* (ids in order: Cpp_shape.place declares a local at the first statement by id) *)
    let first = mk_stmt (Assign (v, x)) x.loc in
    let r = k (mk (Local v) x.ty x.loc) in
    let res = new_var (Hidden.part (name ^ "_result") loc) r.ty in
    if r.ty = TNone then begin   (* (a call of a function without a result is a statement) *)
      let ran = mk_stmt (ExprStmt r) loc in
      mk (Comp ([ first; ran; mk_stmt (Assign (res, mk None_ TNone loc)) loc ], res)) TNone loc
    end else
    let second = mk_stmt (Assign (res, r)) loc in
    mk (Comp ([ first; second ], res)) r.ty loc

(* A field narrowed by `is not None` read for its attribute or method [attr]: None by then is
   CPython's AttributeError, which names it (SPEC.md 4.3 row 11) *)
and attribute_read (b : expr) attr =
  match b.e with
  | NotNone (y, Passed) -> { b with e = NotNone (y, Attr attr) }
  | NarrowedAs (y, d, None, Passed) -> { b with e = NarrowedAs (y, d, None, Attr attr) }
  (* a module variable that another thread may have set to None since the test *)
  | Local { vglobal = Some _; vty = TOptional _ as t; _ } when Syntax.Threads.atomic () && (match b.ty with TClass _ -> true | _ -> false) ->
    { b with e = NotNone ({ b with ty = t }, Attr attr) }
  | _ -> b

(* Whether the function being checked is a generator (its body yields) *)
and generator_body fs = W.contains_yield fs.body_ast

(* e.add_note(note) and e.with_traceback(tb) (SPEC.md 4.2): tb a traceback (__exit__'s) or None *)
and exception_method fs loc (b : expr) (c : cls) attr args kws =
  if kws <> [] then error loc "%s() takes no keyword arguments" attr;
  let x = match args with
    | [ a ] -> check_expr fs a
    | _ -> error loc "%s() takes exactly one argument (%d given)" attr (List.length args) in
  match attr with
  | "add_note" ->
    if x.ty <> TStr then error x.loc "add_note() takes a str (CPython raises TypeError for a %s)" (ty_name x.ty);
    call_rt (runtime ~level:Heap ~writes:true ~allocates:(Some "allocates the list of notes")
               ~escape:(ArgsStored "stored in the exception's notes") (CFunc "snakehead::exception_add_note")) TNone loc [ b; x ]
  | _ ->
    (match x.ty with
     | TTraceback | TOptional TTraceback | TNone -> ()
     | t -> error x.loc "with_traceback() takes a traceback or None, not %s" (ty_name t));
    (* it gives the exception back: every argument escapes *)
    call_rt (runtime ~allocates:nothing ~level:Heap ~writes:true ~escape:ArgsPassed (CFunc "snakehead::with_traceback")) (TClass c) loc [ b; x ]

(* An attribute of a traceback entry (SPEC.md 4.2, E3): tb_next and tb_lineno, read
   through the runtime; frames and bytecode cannot be inspected. *)
and traceback_attribute loc (b : expr) attr =
  let rt name ty = call_rt (runtime ~allocates:nothing ~escape:ArgsPrinted (CFunc ("snakehead::traceback_" ^ name))) ty loc [ b ] in
  match attr with
  | "tb_next" -> rt "next" (TOptional TTraceback)
  | "tb_lineno" -> rt "lineno" TInt
  | "tb_frame" | "tb_lasti" ->
    error loc "a traceback's %s is not supported: frames and bytecode cannot be inspected (tb_next and tb_lineno can be read, SPEC.md 4.2)" attr
  | _ -> error loc "a traceback has no attribute %s (tb_next and tb_lineno can be read)" attr

(* An attribute every exception has (Builtins.exception_attributes), read through the runtime *)
and exception_attribute loc (b : expr) attr =
  let rt ?(fails = false) ~allocates name ty =
    call_rt (runtime ~fails ~allocates ~escape:ArgsPrinted (CFunc ("snakehead::exception_" ^ name))) ty loc [ b ] in
  match attr with
  (* (dynamic code's: the tuple itself, an Any wherever it goes) *)
  | "args" when Hashtbl.mem dynamic_mods !cur_mod -> dyn "getattr:args" TAny loc [ b ]
  | "args" -> rt ~allocates:(Some "allocates the tuple () at its first read") "args" (TTupleOf TAny)
  | "__cause__" -> rt ~allocates:nothing "cause" (TOptional (TClass Exceptions.base_exc))
  | "__context__" -> rt ~allocates:nothing "context" (TOptional (TClass Exceptions.base_exc))
  | "__suppress_context__" -> rt ~allocates:nothing "suppress_context" TBool
  | "__notes__" -> rt ~allocates:nothing ~fails:true "notes" (TList TStr)
  | "__traceback__" ->
    rt ~allocates:(Some "resolves the traceback's entries at its first read, which allocates") "traceback_read" (TOptional TTraceback)
  | _ -> invalid_arg "Check.exception_attribute"

(* Why [c] has no field [attr] yet where its __init__, whose types an inference run fills, does
   assign self.[attr]: the field's type is not known before a call of the constructor
   fills the __init__'s parameters, so the field is not declared yet. None where the __init__
   has its hints or does not assign self.[attr]: the class does not have the field. *)
and field_of_implicit_init (c : cls) attr =
  match find_method c "__init__" with
  | Some m when implicit_meth m -> (
    match m.mast.fargs.args with
    | [] -> None
    | self :: _ ->
      let rec values (body : A.stmt list) =
        List.concat_map (fun (s : A.stmt) ->
            let own = match s.s with
              | A.Assign (ts, v) ->
                (* self.f = v, or a tuple target (self.a, self.b = a, b): the value at its place *)
                let rec of_target (t : A.expr) (v : A.expr option) = match t.desc with
                  | A.Attribute ({ desc = A.Name n; _ }, f) when n = self.name && f = attr -> [ v ]
                  | A.Tuple xs | A.List xs -> (
                    match Option.map (fun (v : A.expr) -> v.desc) v with
                    | Some (A.Tuple vs | A.List vs) when List.length vs = List.length xs ->
                      List.concat (List.map2 (fun x v -> of_target x (Some v)) xs vs)
                    | _ -> List.concat_map (fun x -> of_target x None) xs)
                  | _ -> [] in
                List.concat_map (fun t -> of_target t (Some v)) ts
              | A.AnnAssign ({ desc = A.Attribute ({ desc = A.Name n; _ }, f); _ }, _, v, _) when n = self.name && f = attr -> [ v ]
              | _ -> [] in
            own @ List.concat_map values (W.blocks s)) body in
      let init = m.mcls.cname ^ ".__init__" in
      match values m.mast.body with
      | [] -> None
      | vs ->
        (* the parameter the field is assigned from, where it is one without a hint *)
        let param = List.find_map (function
            | Some ({ desc = A.Name n; _ } : A.expr) ->
              List.find_map (fun p -> if p.pname = n && Implicit.is_placeholder p.pty then Some n else None) m.msig.params
            | _ -> None) vs in
        Some (match param with
            | Some p ->
              Printf.sprintf "the type of %s.%s is not known yet here (%s's parameter %s has no hint and no call before this use fills it): annotate %s in %s"
                c.cname attr init p p init
            | None ->
              Printf.sprintf "the type of %s.%s is not known yet here (%s has parameters without hints and no call before this use fills them): annotate the parameters of %s"
                c.cname attr init init))
  | _ -> None

(* -2147483648 with an int of 32 bits, -2**63 written out with 64: the most negative int, whose digits alone an
   int does not hold *)
and least_literal s = (not !Syntax.Int_mode.bigint) && Int64.of_string_opt s = None && Int64.of_string_opt ("-" ^ s) = Some Int64.min_int && not (Syntax.Int_mode.narrow ())
                      || (Syntax.Int_mode.narrow () && Int64.of_string_opt s = Some 2147483648L)

(* u32(0xFFFFFFFF), i64(10**10 written out): a literal an int of 32 bits does not hold, in a width: held as the
   width's own value *)
and wide_literal s = Syntax.Int_mode.narrow () && (match Int64.of_string_opt s with Some v -> not (Syntax.Int_mode.fits v) | None -> false)
and fixed_name_is_int n = match fixed_of_name n, wrap_of_name n with
  | Some k, _ | None, Some k -> not (fixed_is_float k)
  | None, None -> false
and fixed_literal loc n v =
  let k = match fixed_of_name n with Some k -> k | None -> Option.get (wrap_of_name n) in
  let bits = match k with I8 | U8 -> 8 | I16 | U16 -> 16 | I32 | U32 -> 32 | _ -> 64 in
  let signed = match k with I8 | I16 | I32 | I64 -> true | _ -> false in
  let shift = 64 - bits in
  let up = Int64.shift_left v shift in
  mk (Int (if signed then Int64.shift_right up shift else Int64.shift_right_logical up shift)) (TFixed k) loc

(* x where a value of [target] is only read: compared (`n in xs`, xs.remove(n), a dict key looked
   up) or taken as an index or a count (xs.pop(n)). A fixed-width int reads as an int there, and
   CPython's == and __index__ give the same as an int's, so int(x) is not asked for: nothing
   keeps the object. *)
and expect_read loc ~target (x : expr) =
  match (target, x.e) with
  | TInt, Widen { ty = TFixed k; _ } when not (fixed_is_float k) -> x
  | _ -> expect_ty loc ~target x

(* A u64 (with an int of 32 bits an i64 or a u32 too: past_int) read as an int (where ints are compared:
   expect_read), not one of a u64 container *)
and u64_as_int (x : expr) = match x.e with Widen { ty = TFixed k; _ } -> x.ty = TInt && past_int k | _ -> false

(* An integer of a fixed width (i8 ... u64) read where an operator takes it: its kind. *)
and fixed_int_of (x : expr) =
  match (unwiden x).ty with TFixed k when not (fixed_is_float k) -> Some k | _ -> None

(* a op b with an i8 ... u64 operand: the result keeps the type and wraps
   modulo the width, as C's unsigned arithmetic does, and nothing overflows. The other operand
   is the same type or an int, converted (an int on either side, as CPython's reflected
   operators give it); a << n and a >> n take the type of a, the count an int (int << u8 is an
   int). / and ** give what the int they read as gives, a float operand a float. Two widths
   do not mix. *)
and fixed_binop loc op (a : expr) (b : expr) =
  let int_like (x : expr) = match (unwiden x).ty with TInt -> true | TFixed k -> not (fixed_is_float k) | _ -> false in
  let to_fixed k (x : expr) =
    let x = unwiden x in
    match x.ty with
    | TFixed k' when k' = k -> x
    | _ -> call_builtin (WrapFixed k) (TFixed k) x.loc [ x ] in
  match (fixed_int_of a, fixed_int_of b) with
  | None, None -> None
  | Some k, _ when op = A.LShift || op = A.RShift ->
    let n = widen b in
    if n.ty <> TInt then error loc "a shift count is an int, not a %s" (ty_name n.ty);
    Some (mk (Arith (op, unwiden a, n)) (TFixed k) loc)
  | None, Some _ when op = A.LShift || op = A.RShift -> None
  | (Some U64, _ | _, Some U64) when op = A.Div && int_like a && int_like b ->
    (* a u64 above 2**63 - 1 is no 64-bit int: the quotient of the u64 itself, rounded once *)
    let u64 (x : expr) = fixed_int_of x = Some U64 in
    let operand (x : expr) = if u64 x then unwiden x else widen x in
    let f = match (u64 a, u64 b) with true, true -> "snakehead::truediv_u64" | true, false -> "snakehead::truediv_u64_int" | _ -> "snakehead::truediv_int_u64" in
    Some (call_rt (runtime ~allocates:nothing ~fails:true (CFunc f)) TFloat loc [ operand a; operand b ])
  | _ when op = A.Div && int_like a && int_like b
           && List.exists (fun x -> match fixed_int_of x with Some k -> past_int k | None -> false) [ a; b ] ->
    (* (an i64 or a u32 beside an int of 32 bits: the quotient of the values themselves) *)
    let operand (x : expr) = match fixed_int_of x with Some _ -> unwiden x | None -> widen x in
    Some (call_rt (runtime ~allocates:nothing ~fails:true (CFunc "snakehead::truediv_wide")) TFloat loc [ operand a; operand b ])
  | _ when not (List.mem op [ A.Add; A.Sub; A.Mult; A.FloorDiv; A.Mod; A.BitAnd; A.BitOr; A.BitXor ]) -> None
  | _ when not (int_like a && int_like b) -> None
  | Some k, Some k' when k <> k' ->
    error loc "%s and %s do not mix: convert one of them (%s(x) or %s(x))" (fixed_name k) (fixed_name k') (fixed_name k) (fixed_name k')
  | Some k, _ | None, Some k -> Some (mk (Arith (op, to_fixed k a, to_fixed k b)) (TFixed k) loc)

(* An operand of an operator with a tuple[T, ...] (+, ==, <): a tuple[T, ...] itself, or a fixed tuple
   whose items are all Ts, converted (a tuple of another item type is rejected, as the operator's
   result type would be a tuple of a union) *)
and tuple_of_operand loc target (x : expr) =
  match (target, x.ty) with
  | TTupleOf _, TTupleOf _ when equal_ty target x.ty -> x
  | TTupleOf t, TTuple us when List.for_all (equal_ty t) us -> expect_ty loc ~target x
  | _ -> error loc "unsupported operand types %s and %s: a tuple[T, ...] combines with a tuple of Ts here" (ty_name target) (ty_name x.ty)

(* No method takes `a op b` of a host's class: the operands, as mypy names them, and what the methods
   CPython would ask take (two objects of one class: __op__ alone) *)
and host_operands_error : 'a. A.loc -> A.binop -> ty -> ty -> 'a = fun loc op a b ->
  let method_ t name other = match (t, Option.bind name (Dunders.find t)) with
    | TClass c, Some { msig = { params = [ p ]; _ }; mname; _ } -> [ Printf.sprintf "%s.%s takes %s" c.cname mname (ty_name p.pty) ]
    | TClass c, _ when c.chost <> None -> [ Printf.sprintf "%s has no %s" c.cname (Option.value name ~default:other) ]
    | _ -> [] in
  error loc "unsupported operand types %s and %s for %s: %s" (ty_name a) (ty_name b) (Dunders.op_text op)
    (String.concat ", " (method_ a (Dunders.binop op) "operator" @ (if equal_ty a b then [] else method_ b (Dunders.reflected op) "operator")))
(* The operands of a binary operator where they are of a type `T | Any` (Hir.TMaybe): Ts, None
   raising CPython's TypeError *)
and none_operands op (a : expr) (b : expr) =
  if not (maybe_none a || maybe_none b) || (op = A.Mod && a.ty = TStr && not (maybe_none a)) then (a, b)
  else begin
    let sign = match op with
      | A.Add -> "+" | A.Sub -> "-" | A.Mult -> "*" | A.Div -> "/" | A.FloorDiv -> "//" | A.Mod -> "%" | A.Pow -> "** or pow()"
      | A.LShift -> "<<" | A.RShift -> ">>" | A.BitAnd -> "&" | A.BitOr -> "|" | A.BitXor -> "^" | A.MatMult -> "@" in
    let word (x : expr) = match x.e with Widen { ty = TMaybe t; _ } -> type_word t | _ -> type_word x.ty in
    let wa = word a and wb = word b in
    let unsupported = Printf.sprintf "unsupported operand type(s) for %s: '%s' and '%s'" sign in
    let left = if op = A.Mult && List.mem wb [ "str"; "list"; "tuple"; "bytes" ] then "can't multiply sequence by non-int of type 'NoneType'"
      else unsupported "NoneType" wb in
    let right = match op, wa with
      | A.Add, ("str" | "list" | "tuple") -> Printf.sprintf "can only concatenate %s (not \"NoneType\") to %s" wa wa
      | A.Add, "bytes" -> "can't concat NoneType to bytes"
      | A.Mult, ("str" | "list" | "tuple" | "bytes") -> "can't multiply sequence by non-int of type 'NoneType'"
      | _ -> unsupported wa "NoneType" in
    (settle (Raises left) a, settle (Raises right) b)
  end

(* Whether a op b is a call of the reflected method of b's class, a host's (as mypy chooses: the left
   operand's method where it takes the right one, else the right one's) *)
and reflects fs loc op (a : expr) (b : expr) =
  match Option.bind (Dunders.binop op) (fun n -> List.assoc_opt n Dunders.host_reflected) with
  | Some r when Dunders.host_special b.ty r <> None -> (
    let takes (t : ty) name (x : expr) =
      match (t, Dunders.find t name) with
      | TClass c, Some ({ msig = { params = [ p ]; _ }; _ } as m) when not (implicit_meth m) ->
        let target = member_ty c p.pty in
        assignable ~target x.ty || (target = TFloat && x.ty = TInt)
      | _, Some _ -> true
      | _, None -> false in
    ignore (fs, loc);
    not (takes a.ty (Option.get (Dunders.binop op)) (unwiden b)))
  | _ -> false

and check_binop ?(direct = false) fs loc op (a : expr) (b : expr) =
  let a, b = none_operands op a b in
  if (of_dynamic_class a || of_dynamic_class b) && a.ty <> TAny && b.ty <> TAny && for_dynamic (fun () -> dyn_boxable [ a; b ]) then
    for_dynamic (fun () -> dyn (dyn_binop op) TAny loc [ a; b ])
  else
  let is_tuple (x : expr) = match x.ty with TTuple _ -> true | _ -> false in
  if dyn_any [ a; b ] || ((is_tuple a || is_tuple b || dyn_object a || dyn_object b) && dyn_boxable [ a; b ]) then dyn (dyn_binop op) TAny loc [ a; b ] else begin
  no_any a "arithmetic";
  no_any b "arithmetic";
  match fixed_binop loc op a b with
  | Some r -> r
  | None ->
  let a = widen a and b = widen b in   (* an aug-assigned target is not widened yet *)
  match (a.ty, b.ty) with
  | _ when Cdata_check.is_cdata a.ty || Cdata_check.is_cdata b.ty -> Cdata_check.binop loc op a b
  | _, TClass cb when (not direct) && has_reflected a b op -> reflected_binop fs loc op a b cb
  | TVar n, TVar m when n = m && (match bound_of n with Some (TConstraints _) -> true | _ -> false) ->
    (* a constrained type parameter: the operator must give that type for each of its types *)
    let cs = match bound_of n with Some (TConstraints cs) -> cs | _ -> assert false in
    let numbers = List.for_all (fun c -> c = TInt || c = TFloat) cs in
    if List.mem op [ A.Div; A.FloorDiv; A.Mod ] && not numbers then
      error loc "/ // %% on a value of the constrained type parameter %s are supported only where its types are int and float" (ty_name a.ty);
    (* & | ^ where every type is an int or a bool (operator.and_ keeps bool) *)
    let bitwise = List.mem op [ A.BitAnd; A.BitOr; A.BitXor ] && List.for_all (fun c -> c = TInt || c = TBool) cs in
    if not (bitwise || List.mem op [ A.Add; A.Sub; A.Mult; A.Div; A.FloorDiv; A.Mod ]) then
      error loc "only + - * / // %% (and & | ^ where the types are int and bool) are supported yet on a value of the constrained type parameter %s" (ty_name a.ty);
    if op = A.Div then mk (Arith (op, a, b)) TFloat loc   (* a float for an int and a float alike *)
    else begin
    List.iter (fun c ->
        let r = check_binop fs loc op { a with ty = c } { b with ty = c } in
        (match (c, r.e) with
         | TClass _, _ | _, Operator _ -> error loc "an operator of a class on a constrained type parameter is not supported yet"
         | _ -> ());
        if not (equal_ty r.ty c) then
          error loc "%s %s %s gives a %s, not a %s: a constrained type parameter's operator must keep the type" (ty_name c)
            (match op with A.Add -> "+" | A.Sub -> "-" | A.Mult -> "*" | A.FloorDiv -> "//" | _ -> "%") (ty_name c) (ty_name r.ty) (ty_name c)) cs;
    mk (Arith (op, a, b)) a.ty loc
    end
  | TVar n, _
    when !soft_ops && (match bound_of n with Some (TConstraints cs) -> List.for_all (fun c -> c = TInt || c = TFloat) cs | _ -> false) ->
    (* a constrained type parameter and a constant, while a generic class's fields are found:
       the type the operator keeps for each of its types; the check for each combination
       is monomorphise_method's *)
    soft_relaxed := true;
    (match op with
     | A.Div -> mk (Arith (op, a, b)) TFloat loc
     | A.Add | A.Sub | A.Mult | A.FloorDiv | A.Mod when b.ty = TFloat -> mk (Arith (op, a, b)) TFloat loc   (* a float for an int and a float alike *)
     | A.Add | A.Sub | A.Mult | A.FloorDiv | A.Mod -> mk (Arith (op, a, b)) (TVar n) loc
     | _ -> error loc "only + - * / // %% are supported yet on a value of the constrained type parameter %s" (ty_name a.ty))
  | _, TVar n
    when !soft_ops && (match bound_of n with Some (TConstraints cs) -> List.for_all (fun c -> c = TInt || c = TFloat) cs | _ -> false) ->
    soft_relaxed := true;
    (match op with
     | A.Div -> mk (Arith (op, a, b)) TFloat loc
     | A.Add | A.Sub | A.Mult | A.FloorDiv | A.Mod when a.ty = TFloat -> mk (Arith (op, a, b)) TFloat loc
     | A.Add | A.Sub | A.Mult | A.FloorDiv | A.Mod -> mk (Arith (op, a, b)) (TVar n) loc
     | _ -> error loc "only + - * / // %% are supported yet on a value of the constrained type parameter %s" (ty_name b.ty))
  | (TVar _, _ | _, TVar _) when (let c = function TVar n -> (match bound_of n with Some (TConstraints _) -> true | _ -> false) | _ -> false in
                                  c a.ty || c b.ty) ->
    (* a constrained parameter whose body is not checked per combination *)
    let n = match (a.ty, b.ty) with TVar n, _ when (match bound_of n with Some (TConstraints _) -> true | _ -> false) -> n | _, TVar n -> n | _ -> "?" in
    error loc "operators on the constrained type parameter %s are not supported here: a body is checked once per combination of the constraints only where every type parameter in scope (the class's, the method's own, a generator's) is constrained (C++ has no partial specialisation of a member or class template)" n
  | TVar _, _ | _, TVar _ -> error loc "operators on a value of a type parameter are not supported (give it a bound: def f[T: int])"
  | (TBool, (TInt | TFloat | TBool) | (TInt | TFloat), TBool)
    when not (a.ty = TBool && b.ty = TBool && (op = A.BitAnd || op = A.BitOr || op = A.BitXor)) ->
    (* True + True, 2 * True, True / 2: the bool's int, as CPython computes them (bool derives
       from int); the result is an int (a float), never a bool *)
    check_binop fs loc op (bool_int a) (bool_int b)
  | TInt, TInt -> int_binop loc op a b
  | TBool, TBool when op = A.BitAnd || op = A.BitOr || op = A.BitXor ->
    (* & | ^ of two bools is a bool, as in CPython and mypy *)
    mk (Arith (op, a, b)) TBool loc
  | (TInt | TFloat), (TInt | TFloat) -> (
    warn_always_raises loc op b;
    match op with
    | A.Add | A.Sub | A.Mult | A.Div | A.Pow -> mk (Arith (op, to_float a, to_float b)) TFloat loc
    | A.Mod | A.FloorDiv -> mk (Arith (op, to_float a, to_float b)) TFloat loc
    | _ -> error loc "bitwise operators on floats are not allowed")
  | TClass c, _ when c.value
                     (* (the other operators' methods, __matmul__, are called: the next arm) *)
                     && not (List.for_all (fun (o, _, _) -> o <> op) operator_methods
                             && match Dunders.binop op with Some n -> Dunders.find a.ty n <> None | None -> false) -> (
    match List.find_opt (fun (o, _, _) -> o = op) operator_methods with
    | None -> error loc "this operator is not defined for %s" c.cname
    | Some (_, mname, sym) -> (
      match find_method c mname with
      | None -> error loc "%s has no %s" c.cname mname
      | Some m when implicit_meth m ->
        (* an operator method whose types are inferred: its instance for the operand's type *)
        let b = unwiden b in
        mk (Operator (sym, c, m, a, b)) (instantiate_method fs loc m [ b.ty ]) loc
      | Some m when method_overloads c m <> None ->
        method_overload_call fs loc c m (Option.get (method_overloads c m)) [ unwiden b ] [] (fun xs _ ->
            mk (Operator (sym, c, m, a, List.hd xs)))
      | Some m ->
        let p = List.hd m.msig.params in
        let b = expect_ty loc ~target:(member_ty c p.pty) b in
        mk (Operator (sym, c, m, a, b)) (member_ty c m.msig.ret) loc))
  | TClass c, _ when (match Dunders.binop op with Some n -> Dunders.find a.ty n <> None | None -> false) ->
    Dunders.check_reflected_first loc a.ty b.ty op;
    let n = Option.get (Dunders.binop op) in
    (try dunder_of fs loc a c n [ (loc, unwiden b) ] ~order:[ 0; 1 ]
     with Syntax.Diag.Error _ when Dunders.host_special a.ty n <> None && not direct -> host_operands_error loc op a.ty b.ty)
  | TClass c, _ when c.chost <> None -> host_operands_error loc op a.ty b.ty
  | TClass c, _ -> error loc "operators on %s objects are not supported yet (only on frozen value dataclasses, and those the class defines: %s)" c.cname
                     (Option.value (Dunders.binop op) ~default:"none")
  | TStr, TStr when op = A.Add -> mk (Arith (A.Add, a, b)) TStr loc
  | TStr, _ when op = A.Mod -> (
    match a.e with
    | Str s when not (dyn_boxable [ a; b ]) -> percent_format loc s b
    | _ when dyn_boxable [ a; b ] -> dyn "mod" TAny loc [ a; b ]   (* dynamic code: formatted when it runs *)
    | _ -> error loc "%% formatting needs a literal format string here")
  | TList x, TList y when op = A.Add && equal_ty x y -> mk (Arith (A.Add, a, b)) a.ty loc
  | TTuple xs, TTuple ys when op = A.Add -> mk (Arith (A.Add, a, b)) (TTuple (xs @ ys)) loc
  | (TTupleOf t, (TTupleOf _ | TTuple _) | TTuple _, TTupleOf t) when op = A.Add ->
    (* t + u with a tuple[T, ...]: a tuple[T, ...], as mypy types it; a fixed tuple of Ts
       converts (snakehead::tuple_of's +) *)
    let target = TTupleOf t in
    mk (Arith (A.Add, tuple_of_operand loc target a, tuple_of_operand loc target b)) target loc
  | TTupleOf _, TInt when op = A.Mult -> mk (Arith (A.Mult, a, b)) a.ty loc
  | TInt, TTupleOf _ when op = A.Mult -> mk (Arith (A.Mult, a, b)) b.ty loc
  | TList _, TInt when op = A.Mult -> mk (Arith (A.Mult, a, b)) a.ty loc
  | TDict (k, v), TDict (k', v') when op = A.BitOr && equal_ty k k' && equal_ty v v' -> mk (Arith (op, a, b)) a.ty loc
  | TInt, TList _ when op = A.Mult -> mk (Arith (A.Mult, a, b)) b.ty loc
  | TStr, TInt | TInt, TStr when op = A.Mult -> mk (Arith (A.Mult, a, b)) TStr loc
  | TSet x, TSet y when equal_ty x y && (op = A.BitOr || op = A.BitAnd || op = A.Sub || op = A.BitXor) -> mk (Arith (op, a, b)) a.ty loc
  | (TDictView ((VKeys | VItems), _, _), _ | _, TDictView ((VKeys | VItems), _, _))
    when op = A.BitOr || op = A.BitAnd || op = A.Sub || op = A.BitXor ->
    (* a keys or items view is set-like: the operator gives a new set, as CPython's does; the
       other operand a view of the same elements, a set or a frozenset *)
    let elt (x : expr) = match x.ty with
      | TDictView ((VKeys | VItems) as w, k, v) -> Some (dview_elt w k v)
      | TSet t | TFrozenSet t -> Some t
      | _ -> None in
    (match (elt a, elt b) with
     | Some x, Some y when equal_ty x y ->
       require_hashable `Elt loc x;
       let as_set (e : expr) = match e.ty with
         | TSet _ -> e
         | TDictView _ -> call_rt (runtime ~fails:true ~allocates:(Some "allocates a set") (CFunc "snakehead::set_of")) (TSet x) e.loc [ view_list e ]
         | _ -> call_rt (runtime ~fails:true ~allocates:(Some "allocates a set") (CFunc "snakehead::set_of")) (TSet x) e.loc [ e ] in
       mk (Arith (op, as_set a, as_set b)) (TSet x) loc
     | _ -> error loc "unsupported operand types %s and %s (a keys or items view combines with a view of the same elements, a set or a frozenset here)" (ty_name a.ty) (ty_name b.ty))
  | TFrozenSet x, TFrozenSet y when equal_ty x y && (op = A.BitOr || op = A.BitAnd || op = A.Sub || op = A.BitXor) ->
    mk (Arith (op, a, b)) a.ty loc
  | (TArray _ | TInt), _ when Array_check.binop loc op a b <> None -> Option.get (Array_check.binop loc op a b)
  | (TBytes | TByteArray | TInt), _ when Bytes_check.binop loc op a b <> None -> Option.get (Bytes_check.binop loc op a b)
  | (TUnion _, _ | _, TUnion _)
    when List.for_all (fun t -> match t with TUnion us -> List.for_all (fun u -> u = TInt || u = TFloat || u = TBool) us | TInt | TFloat | TBool -> true | _ -> false) [ a.ty; b.ty ] ->
    (* mypy accepts int | float arithmetic; compiled code keeps an int and a float apart (SPEC.md 8.1 item 23) *)
    error loc "unsupported operand types %s and %s: arithmetic on a union of int and float is not supported by Snakehead (a compile-time difference, SPEC.md 8.1; mypy accepts it): narrow it first (isinstance(x, int)), or make it a float (float(x))"
      (ty_name a.ty) (ty_name b.ty)
  (* 1 + "a" in dynamic code: CPython's TypeError, when it runs *)
  | _ when dyn_boxable [ a; b ] -> dyn (dyn_binop op) TAny loc [ a; b ]
  (* "dir" / path: a built-in value on the left, which knows nothing of the class, then the
     class's reflected method (the left operand is still evaluated first) *)
  | (TStr | TInt | TFloat | TBool), TClass c
    when (match Dunders.binop op with Some n -> Dunders.find b.ty ("__r" ^ String.sub n 2 (String.length n - 2)) <> None | None -> false) ->
    let n = Option.get (Dunders.binop op) in
    dunder_of fs loc b c ("__r" ^ String.sub n 2 (String.length n - 2)) [ (loc, unwiden a) ] ~order:[ 1; 0 ]
  | _ -> error loc "unsupported operand types %s and %s%s" (ty_name a.ty) (ty_name b.ty) (nonlocal_note fs [ a; b ])

(* Why an operand that a test or an assignment narrowed is read as its whole union: a nested
   function assigns it with `nonlocal`, and a call in the statement may run that function (a
   compile-time difference where CPython reads the operand before the call). *) end
and nonlocal_note fs (xs : expr list) =
  let cell (x : expr) = match x.e with
    | Local v when Hashtbl.mem fs.cells v.vname && (match v.vty with TOptional _ | TUnion _ -> true | _ -> false) -> Some v.vname
    | _ -> None in
  match List.find_map cell xs with
  | Some n ->
    Printf.sprintf ": %s is not narrowed here, as a nested function assigns it (nonlocal %s) and a call in this statement may run it (a compile-time difference: CPython reads %s before the call); copy %s into a local first" n n n n
  | None -> ""

and check_compare fs loc (a : A.expr) ops cs =
  let x = try check_compare_ fs loc a ops cs with Flag_in x -> x in
  match x.e with
  | Compare ((A.Eq | A.NotEq | A.Is | A.IsNot) as op, { e = EnumMember (en, k); _ }, { e = EnumMember (en', k'); _ }) when en == en' ->
    (* two members of one Enum (Color.RED == Color.RED): a constant, where the C++ comparison of
       two enumerators is a tautology the C++ compiler warns of (-Wtautological-compare) *)
    mk (Bool ((k = k') = (op = A.Eq || op = A.Is))) TBool loc
  | Compare ((A.Eq | A.NotEq | A.Is | A.IsNot) as op, a, b)
    when (match a.ty with
        | TEnum _ -> true
        (* an object compared by identity (no __eq__ of its own, a dataclass(eq=False)) *)
        | TClass c -> find_method c "__eq__" = None && not (has_gen_eq c)
        | _ -> false) && same_place a b ->
    (* c == c, self.c == self.c of an Enum value or an object compared by identity: the same (a
       C++ self-comparison, -Wtautological-compare); reading a local or a field runs no code *)
    mk (Bool (op = A.Eq || op = A.Is)) TBool loc
  | _ -> x

(* Two reads of the same local or field (of the same object read the same way). *)
and same_place (a : expr) (b : expr) =
  match (a.e, b.e) with
  | Local v, Local w -> v == w
  | Self, Self -> true
  | Field (x, _, f), Field (y, _, g) -> f == g && same_place x y
  | _ -> false

and check_compare_ fs loc (a : A.expr) ops cs =
  match (ops, cs) with
  | [ ((A.Is | A.IsNot) as op) ], [ { desc = A.Constant A.None_; _ } ] ->
    let x = check_expr fs a in
    (* a value narrowed already (`a.next = b`, then `if a.next is not None`) is tested as itself,
       as mypy does *)
    let x = match x.e with
      | NotNone (({ e = Field _ | Local _; _ } as y), _) | UnionGet (({ e = Field _ | Local _; _ } as y), _) -> y
      | Call (Builtin { bk = AnyGet _; _ }, [ y ], _) -> y   (* an Any narrowed already: the box *)
      | NarrowedAs (({ e = Field _ | Local _; _ } as y), _, None, _) -> y
      | Local ({ vty = TMaybe t; _ }) -> { x with ty = or_none t }
      | Local v when (match v.vty with TOptional _ -> true | TUnion ts -> List.mem TNone ts | _ -> false) ->
        { x with ty = v.vty }
      (* (x := e) of an e narrowed already (`(node := node.next) is not None` after such a test of
         node.next): x itself *)
      | Comp (({ s = Assign (_, given); _ } :: _) as b, _)
        when (let none = function TOptional _ -> true | TUnion ts -> List.mem TNone ts | _ -> false in
              (match walrus_var x with Some v -> none v.vty | None -> false)
              && (match given.e with NotNone _ | UnionGet _ | NarrowedAs _ -> true | Local v -> none v.vty | _ -> false)) ->
        let v = Option.get (walrus_var x) in
        { x with e = Comp (b, v); ty = v.vty }
      | _ -> x in
    (match x.ty with
     | TOptional _ | TNone | TAny -> ()
     | TUnion ts when List.mem TNone ts -> ()
     (* an inference run types a call by the instance's own result (`b = to_base(Sub())` is a
        Sub) where the written signature joins every call's (Sub | None, with to_base(None)):
        the final check, on the written hints, says whether it is never None *)
     | _ when !Implicit.active -> ()
     | _ when dynamic_now () -> ()
     | _ -> error loc "this value is never None");
    mk (IsNone ((match x.ty with TOptional _ | TNone | TAny | TUnion _ -> x | _ when dynamic_now () -> to_any loc x | _ -> x), op = A.Is)) TBool loc
  | [ ((A.In | A.NotIn) as op) ], [ c ] -> check_in fs loc op a c
  | [ (A.Is | A.IsNot | A.Eq | A.NotEq) as op ], [ c ] when is_type_operand fs a || is_type_operand fs c ->
    (* type(x) is C: descriptors compared (a class has no metaclass: == is `is`) *)
    let x = type_value fs a and y = type_value fs c in
    if x.ty = TAny || y.ty = TAny then
      (* dynamic code: a type object as an Any, compared as CPython compares them *)
      dyn (dyn_cmpop op) TBool loc [ to_any x.loc x; to_any y.loc y ]
    else
    (* each instance of a generic class is a class of its own when compiled (a C++ class
       template's instance, or a constrained class's combination): CPython has one class (
       owner; SPEC.md 8.1) *)
    let generic = function
      | TType (TClass k | TOptional (TClass k)) -> if (generic_of k).tparams <> [] then Some (generic_of k) else None
      | _ -> None in
    (match (generic x.ty, generic y.ty) with
     | Some k, _ | None, Some k ->
       Syntax.Diag.warn Syntax.Diag.May_diff loc
         ~hint:"compare type(x).__name__, the same for every instance, where only the class matters"
         "type() of an object of the generic class %s is the class of its type arguments (%s[int] and %s[float] are two classes when compiled), so objects made with different type arguments do not have the same type() as they do in CPython"
         k.cname k.cname k.cname
     | None, None -> ());
    mk (Compare ((match op with A.Is | A.Eq -> A.Eq | _ -> A.NotEq), x, y)) TBool loc
  | _ -> check_chain fs loc a ops cs

(* x in c, x not in c *)
and check_in fs loc op (a : A.expr) (c : A.expr) =
  match c.desc with
  | A.Tuple (_ :: _ as elts) when not (dynamic_now ()) || (match a.desc with A.Name _ | A.Attribute _ -> true | _ -> false) -> in_tuple fs loc op a elts
  | _ when (match a.desc with A.Constant (A.Str _) -> true | _ -> false)
           && (match (check_expr fs c).ty with TClass k -> is_typeddict k | _ -> false) ->
    (* "k" in d of a TypedDict: always true for a required key *)
    let d = check_expr fs c in
    let k = match d.ty with TClass k -> k | _ -> assert false in
    let f, i = td_key k a in
    let has =
      if td_required k f.fname then begin
        td_simple d "`in`";
        mk (Bool true) TBool loc
      end
      else call_rt (td_fact ~level:Pure "snakehead::has_key") TBool loc [ d; mk (Int (Int64.of_int i)) TInt loc ] in
    if op = A.NotIn then mk (Not has) TBool loc else has
  | _ ->
  let x = check_expr fs a in
  let c' = enum_class_value fs (settle (Raises "argument of type 'NoneType' is not a container or iterable") (check_expr fs c)) in
  let holds_none = match c'.ty with
    | TDict (t, _) | TDictView (VKeys, t, _) | TDictView (VValues, _, t) | TSet t | TFrozenSet t | TList t | TTupleOf t | TTuple (t :: _) -> takes_none t
    | TDictView _ -> false
    | _ -> true in
  if maybe_none x && c'.ty = TStr then
    raise (Flag_in (check_in_ fs loc op a c (settle (Raises "'in <string>' requires string as left operand, not NoneType") x) c'));
  if maybe_none x && not holds_none then begin
    (* None is in no container of Ts: `x is not None and x in c` *)
    let none is l = a_cmp l (if is then A.Is else A.IsNot) (A.mk (A.Constant A.None_) loc) loc in
    let test (l : A.expr) =
      let has = A.mk (A.Compare (l, [ op ], [ c ])) loc in
      check_expr fs (A.mk (if op = A.NotIn then A.BoolOp (A.Or, [ none true l; has ]) else A.BoolOp (A.And, [ none false l; has ])) loc) in
    raise (Flag_in (match a.desc with
        | A.Name n when lookup_local fs n <> None -> test a
        | _ ->
          let v = new_var (Hidden.part "member" a.loc) x.ty in
          Hashtbl.replace fs.vars v.vname v;
          let first = mk_stmt (Assign (v, x)) a.loc in
          let has = test (A.mk (A.Name v.vname) a.loc) in
          let r = new_var (Hidden.part "member_result" a.loc) TBool in
          mk (Comp ([ first; mk_stmt (Assign (r, has)) loc ], r)) TBool loc))
  end;
  check_in_ fs loc op a c x c'

and check_in_ fs loc op (a : A.expr) (c : A.expr) (x : expr) (c' : expr) =
  (* dynamic code compares the Anys of a list or a tuple *)
  let c' = match c'.ty with
    | TList TAny | TTupleOf TAny when dynamic_now () -> to_any c.loc c'
    | TTuple (_ :: _) when dyn_boxable [ x; c' ] -> to_any c.loc c'
    | TStr when mixed_now () && dyn_any [ x ] -> to_any c.loc c'
    | _ -> c' in
  if dyn_any [ c' ] then dyn (if op = A.NotIn then "notcontains" else "contains") TBool loc [ as_bound x; c' ] else
  let () = if Dunders.find c'.ty "__contains__" <> None then begin
    let cls = match c'.ty with TClass k -> k | _ -> assert false in
    let has = dunder_of fs loc c' cls "__contains__" [ (a.loc, x) ] ~order:[ 1; 0 ] in
    if has.ty <> TBool then error loc "__contains__ of %s must be annotated -> bool" cls.cname;
    raise (Flag_in (if op = A.NotIn then mk (Not has) TBool loc else has))
  end in
  let () = no_any c' "testing membership in it" in
  (match c'.ty with
   | TTuple [] ->
     (* x in (): never, whatever x is (its type is not read) *)
     if not (plain_read x) then error a.loc "`in ()` is supported with a name, a field or a literal yet";
     raise (Flag_in (mk (Bool (op = A.NotIn)) TBool loc))
   | _ -> ());
  (match c'.ty with
   | TEnum en when is_flag en ->
     (* a Flag value holds another when it has all its bits *)
     let x = expect_ty a.loc ~target:c'.ty x in
     let has = call_rt_ (runtime ~allocates:nothing (CFunc "enum_contains_")) TBool loc [ c'; x ] [ 1; 0 ] in
     raise (Flag_in (if op = A.NotIn then mk (Not has) TBool loc else has))
   | TBytes | TByteArray ->
     raise (Flag_in (Bytes_check.contains loc ~negated:(op = A.NotIn) c' (as_bound (widen x))))
   | TArray t -> raise (Flag_in (Array_check.contains loc ~negated:(op = A.NotIn) c' t (as_bound (widen x))))
   | _ -> ());
  (* (k, v) in d.items(): the entry of k looked up, its value compared *)
  (match c'.ty with
   | TDictView (VItems, k, v) when (match x.ty with TTuple [ a; b ] -> equal_ty a k && equal_ty b v | _ -> false) ->
     let has = call_rt_ (method_fact ~allocates:nothing ~writes:false ~fails:true "contains") TBool loc [ c'; x ] [ 1; 0 ] in
     raise (Flag_in (if op = A.NotIn then mk (Not has) TBool loc else has))
   | _ -> ());
  (* k in d.keys() is k in d; a values or items view is searched as the list of its elements *)
  let c' = match c'.ty with
    | TDictView (VKeys, k, v) -> call_rt (method_fact ~allocates:nothing ~writes:false ~fails:false "mapping") (TDict (k, v)) c'.loc [ c' ]
    | TDictView _ -> view_list c'
    | _ -> c' in
  let elt = match c'.ty with
    | TDict (k, _) -> k
    | TSet t | TFrozenSet t | TList t | TTupleOf t -> t
    | TStr -> TStr
    | TTuple (t :: rest) when List.for_all (equal_ty t) rest -> t   (* a fixed tuple of one type *)
    | TTuple _ as t -> error c.loc "`in` on a %s is not supported yet: only on a tuple whose items are all of one type" (ty_name t)
    | t when Dunders.host_container t <> None ->
      (* a host container: its items in turn, x and then the container evaluated first *)
      let _, _, at = Option.get (Dunders.host_container t) in
      let object_ = match at.msig.ret with TClass _ | TOptional _ -> true | _ -> false in
      (match x.ty with
       | TClass _ | TOptional _ | TNone -> ()
       | u when object_ -> error loc "comparing %s and %s is not supported" (ty_name u) (ty_name at.msig.ret)
       | _ -> ());
      let x = if object_ then x else expect_read a.loc ~target:at.msig.ret x in
      let hold name (v : expr) =
        Hashtbl.replace fs.local_names name ();
        mk_stmt (Assign (declare_var fs loc name v.ty, v)) loc in
      let sought = Hidden.host_sought loc and held = Hidden.taken loc in
      (* (None itself is no value to hold) *)
      let first = match x with
        | { e = None_; _ } -> []
        | { ty = TNone; _ } -> [ mk_stmt (ExprStmt x) loc ]
        | _ -> [ hold sought x ] in
      let first = first @ [ hold held c' ] in
      let item = a_name Hidden.elt loc in
      let object_ = object_ && not (compared_by_eq at.msig.ret) in
      let same = if x.ty = TNone then a_cmp item A.Is (A.mk (A.Constant A.None_) loc) loc
        else a_cmp item (if object_ then A.Is else A.Eq) (a_name sought loc) loc in
      let has = comp_of fs loc `Any [ same ] [ { A.target = item; iter = a_name held loc; ifs = [] } ] in
      let has = match has.e with Comp (pre, r) -> { has with e = Comp (first @ pre, r) } | _ -> assert false in
      raise (Flag_in (if op = A.NotIn then mk (Not has) TBool loc else has))
    | t when Dunders.find t "__iter__" <> None ->
      error c.loc "`in` on a %s without a __contains__ is not supported yet (CPython would iterate it): define __contains__" (ty_name t)
    | t -> error c.loc "`in` on a %s is not supported" (ty_name t) in
  if elt = TAny then
    error c.loc "`in` on a %s is not supported: its Any values must be narrowed before they are compared" (ty_name c'.ty);
  let c' = as_seq c' in
  let in_fixed_tuple = match c'.ty with TTuple _ -> true | _ -> false in
  if in_fixed_tuple && u64_as_int x && fixed_int_of x = Some U64 then
    error c.loc "`in` on a tuple with a u64 is not supported yet: compare int(x)";
  (* 3 in xs, of objects whose class's __eq__ answers for an int: each asked, in turn *)
  (match c'.ty with
   | (TList _ | TTuple _ | TTupleOf _) when eq_apart elt x.ty && eq_asks ~ne:false elt x.ty <> None ->
     let hold name (v : expr) =
       Hashtbl.replace fs.local_names name ();
       mk_stmt (Assign (declare_var fs loc name v.ty, v)) loc in
     let sought = Hidden.host_sought loc and held = Hidden.taken loc in
     let first = [ hold sought x ] in
     let first = first @ [ hold held c' ] in
     let item = a_name Hidden.elt loc in
     let has = comp_of fs loc `Any [ a_cmp item A.Eq (a_name sought loc) loc ] [ { A.target = item; iter = a_name held loc; ifs = [] } ] in
     let has = match has.e with Comp (pre, r) -> { has with e = Comp (first @ pre, r) } | _ -> assert false in
     raise (Flag_in (if op = A.NotIn then mk (Not has) TBool loc else has))
   | _ -> ());
  let x = expect_read a.loc ~target:elt x in
  let memo_key = match x.e with Local v -> v.vname = Syntax.Memo.key | _ -> false in
  if compared_by_eq elt && not memo_key && not (hashable_decl elt && (match c'.ty with TSet _ | TFrozenSet _ | TDict _ -> true | _ -> false)) then begin
    (* compared by __eq__, as CPython does *)
    (match c'.ty with
     | TList _ | TTuple _ | TTupleOf _ -> ()
     | t -> error c.loc "`in` on a %s of objects compared by __eq__ is not supported yet (on a list it is)" (ty_name t));
    comparing elt (fun () -> error c.loc "`in` on a %s is not supported yet: an element's field cannot be compared as CPython does" (ty_name c'.ty));
    let has =
      if own_eq elt then call_rt_ (runtime ~allocates:nothing ~fails:true ~level:Heap (CFunc "snakehead::py_contains")) TBool loc [ c'; x ] [ 1; 0 ]
      else call_rt_ (runtime ~allocates:nothing (CFunc "snakehead::py_contains")) TBool loc [ c'; x ] [ 1; 0 ] in
    raise (Flag_in (if op = A.NotIn then mk (Not has) TBool loc else has))
  end;
  compared_by_identity elt (fun () ->
      error c.loc "`in` on a %s is not supported yet: a class below the elements' defines __eq__, which would compare them" (ty_name c'.ty));
  if in_fixed_tuple && not (u64_as_int (expect_read a.loc ~target:elt x)) then begin
    (* x in (a, b): compared with each item by ==, as CPython's tuple containment does *)
    let has = call_rt_ (runtime ~allocates:nothing (CFunc "snakehead::py_contains")) TBool loc [ c'; x ] [ 1; 0 ] in
    raise (Flag_in (if op = A.NotIn then mk (Not has) TBool loc else has))
  end;
  if u64_as_int x then begin
    (* m in xs: a u64 compared by its value; above 2**63 - 1 no int equals it *)
    let has = call_rt_ (runtime ~allocates:nothing ~level:Pure (CFunc "snakehead::contains_u64")) TBool loc [ c'; unwiden x ] [ 1; 0 ] in
    raise (Flag_in (if op = A.NotIn then mk (Not has) TBool loc else has))
  end;
  (* x is evaluated first *)
  call_builtin_ (Contains (op = A.NotIn)) TBool loc [ c'; x ] [ 1; 0 ]

(* x of `x := e`, for what reads its operand again; any other operand itself *)
and walrus_name (e : A.expr) = match e.desc with A.NamedExpr (t, _) -> t | _ -> e

(* `x in (a, b)` of constants: `x == a or x == b`, which narrows a Literal (`not in`: `x != a
   and x != b`); x read again for each, so it must be a name or a field path from one
   (`self.cfg.mode`). *)
and in_tuple fs loc op (a : A.expr) (elts : A.expr list) =
  let rec path (e : A.expr) = match e.desc with A.Name _ -> true | A.Attribute (b, _) -> path b | _ -> false in
  if not (path (walrus_name a)) then error a.loc "`in` on a tuple is supported with a name or a field (x in (1, 2)) yet";
  List.iter (fun (x : A.expr) ->
      match x.desc with
      | A.Constant (A.Int _ | A.Str _ | A.Bool _) | A.UnaryOp (A.USub, { desc = A.Constant (A.Int _); _ }) | A.Attribute ({ desc = A.Name _; _ }, _) -> ()
      | _ -> error x.loc "`in` on a tuple is supported with constants (x in (1, 2), x in (Color.RED,)) yet") elts;
  let cmp = if op = A.In then A.Eq else A.NotEq in
  let tests = List.mapi (fun i (x : A.expr) -> A.mk (A.Compare ((if i = 0 then a else walrus_name a), [ cmp ], [ x ])) x.loc) elts in
  check_expr fs (A.mk (A.BoolOp ((if op = A.In then A.Or else A.And), tests)) loc)

(* The class of a value `is` compares by identity: an object of a script or host class, maybe
   None (a value struct, a TypedDict and a Protocol value are not one pointer) *)
and identity_class (t : ty) =
  match t with
  | TClass c | TOptional (TClass c) when not c.value && not (is_typeddict c) && not (is_protocol c) -> Some c
  | _ -> None

(* A container `is` compares by identity: one that can change, so that which object it is shows
   (CPython may give one object for two equal frozensets or tuples). One that may be None is a
   union's value, not one pointer *)
and has_container_identity (t : ty) = match t with TList _ | TDict _ | TSet _ | TByteArray | TArray _ -> true | _ -> false

(* a < b, a == b, a < b <= c...: values of one comparable type *)
(* The operands of < <= > >= where they are of a type `T | Any` (Hir.TMaybe): Ts, None raising
   CPython's TypeError (== and != compare None too) *)
and none_ordered ops (xs : expr list) =
  let sign = function A.Lt -> Some "<" | A.LtE -> Some "<=" | A.Gt -> Some ">" | A.GtE -> Some ">=" | _ -> None in
  if not (List.exists maybe_none xs) then xs
  else begin
    let xs = Array.of_list xs in
    let word (x : expr) = match x.e with Widen { ty = TMaybe t; _ } -> type_word t | _ -> type_word x.ty in
    let words = Array.map word xs in
    let use k op a b = Option.iter (fun s ->
        xs.(k) <- settle (Raises (Printf.sprintf "'%s' not supported between instances of '%s' and '%s'" s a b)) xs.(k)) (sign op) in
    List.iteri (fun i op ->
        use i op "NoneType" words.(i + 1);
        use (i + 1) op words.(i) "NoneType") ops;
    Array.to_list xs
  end

and check_chain fs loc (a : A.expr) ops (cs : A.expr list) =
  let one s = [ mk_stmt s loc ] in
  List.iter (fun op -> match op with
      | A.In | A.NotIn -> error loc "`in` in a comparison chain is not supported yet"
      | _ -> ()) ops;
  let first = as_bound (check_any fs a) in
  (* d == {"k": v} of a TypedDict d: the literal is one too *)
  let expected = match first.ty with TClass c when is_typeddict c -> Some first.ty | _ -> None in
  (* xs == [b] of a list[A] xs: the display is a list[A] too, as mypy types it from the context;
     so is a tuple's, t == ("a", None) *)
  let list_expected = match first.ty with TList (TClass _ | TUnion _ | TTuple _) | TTuple _ when not (dynamic_now ()) -> Some first.ty | _ -> None in
  let xs = first :: List.map (fun (x : A.expr) ->
      match (x.desc, expected, list_expected) with
      | A.Dict _, Some _, _ -> as_bound (check_expr fs ?expected x)
      | A.List _, _, Some (TList _) | A.Tuple _, _, Some (TTuple _) -> as_bound (check_expr fs ?expected:list_expected x)
      | _ -> as_bound (check_any fs x)) cs in
  let xs = none_ordered ops xs in
  (* a tuple[T, ...] compared with a fixed tuple of Ts: both tuple[T, ...]s, as mypy compares them *)
  let xs = match (ops, xs) with
    | [ (A.Eq | A.NotEq | A.Lt | A.LtE | A.Gt | A.GtE) ], [ ({ ty = TTupleOf _; _ } as x); ({ ty = TTuple _; _ } as y) ] ->
      [ x; tuple_of_operand loc x.ty y ]
    | [ (A.Eq | A.NotEq | A.Lt | A.LtE | A.Gt | A.GtE) ], [ ({ ty = TTuple _; _ } as x); ({ ty = TTupleOf _; _ } as y) ] ->
      [ tuple_of_operand loc y.ty x; y ]
    | _ -> xs in
  (* `p = P()`, then p == None: the optional asked *)
  let xs = match (ops, xs) with
    | [ (A.Eq | A.NotEq) ], [ x; y ] when y.ty = TNone && assigned_read fs x <> None -> [ whole x; y ]
    | [ (A.Eq | A.NotEq) ], [ x; y ] when x.ty = TNone && assigned_read fs y <> None -> [ x; whole y ]
    | _ -> xs in
  compare_checked fs loc ops xs

(* The family (Types.eq_family) both sides of an == are compared as objects of, where one is a union of
   several of its classes, with None or not *)
and family_of_union (a : ty) (b : ty) =
  let members = function TUnion ts -> ts | TOptional t -> [ t; TNone ] | t -> [ t ] in
  let several = function TUnion ts -> List.length (List.filter (fun t -> t <> TNone) ts) > 1 | _ -> false in
  if (several a || several b) && not (dynamic_now ()) then
    match union_family ~none:true (List.filter (fun t -> t <> TNone) (members a @ members b)) with
    | Some k when List.for_all (function TClass _ | TNone -> true | _ -> false) (members a @ members b) -> Some k
    | _ -> None
  else None

(* [x], a union of classes below [k] (or one of them), as a [k], or as a [k] | None *)
and as_family fs loc (k : cls) (x : expr) =
  match x.ty with
  | TUnion ts ->
    let target = if List.mem TNone ts then TOptional (TClass k) else TClass k in
    bind_first fs "operand" loc x (fun x ->
        let member i = expect_ty loc ~target (mk (UnionGet (x, i)) (List.nth ts i) loc) in
        let rec chain = function
          | [] -> assert false
          | [ (i, t) ] -> if t = TNone then expect_ty loc ~target (mk None_ TNone loc) else member i
          | (i, t) :: rest ->
            let test = mk (match t with TNone -> IsNone (x, true) | _ -> IsInstance (x, i)) TBool loc in
            mk (IfExp (test, (if t = TNone then expect_ty loc ~target (mk None_ TNone loc) else member i), chain rest)) target loc in
        chain (List.mapi (fun i t -> (i, t)) ts))
  | TOptional (TClass _) -> { x with ty = TOptional (TClass k) }
  | TClass _ -> { x with ty = TClass k }
  | _ -> x

(* The same of operands already checked *)
and compare_checked fs loc ops xs =
  let one s = [ mk_stmt s loc ] in
  match (ops, xs) with
  | [ (A.Eq | A.NotEq | A.Lt | A.LtE | A.Gt | A.GtE) as op ], [ x; y ] when Cdata_check.is_cdata x.ty || Cdata_check.is_cdata y.ty ->
    Cdata_check.compare loc op x y
  | [ (A.Is | A.IsNot) ], [ x; y ]
    when mixed_now () && (let typed (x : expr) = match (x.ty, x.e) with (TTuple _ | TTupleOf _), TupleLit _ -> false | (TTuple _ | TTupleOf _), _ -> true | _ -> false in
                          typed x || typed y) ->
    error loc "`is` of a tuple with a type, which is no object"   (* (made into an Any it is a new one each time) *)
  | [ (A.Is | A.IsNot) as op ], [ x; y ] when x.ty = TAny || y.ty = TAny ->
    (* x is obj of an Any and an object: whether the box holds that very object *)
    let other = if x.ty = TAny then y else x in
    if (match other.ty with TNone | TClass _ | TOptional _ | TType _ -> false | _ -> dyn_boxable [ other ]) then dyn (dyn_cmpop op) TBool loc [ x; y ] else begin
    (match other.ty with
     | TClass c | TOptional (TClass c) when not c.value -> ()
     | TType _ | TOptional (TType _) -> ()   (* a type object (step 2) *)
     | TAny -> error loc "`is` between two Any values is not supported: CPython's answer for ints and strs depends on its caches; narrow them first"
     | t -> error loc "`is` between an Any and %s is not supported (an Any is compared with `is` to None or to an object)" (ty_name t));
    let same = call_rt (runtime ~allocates:nothing (CFunc "snakehead::any_is")) TBool loc [ to_any x.loc x; to_any y.loc y ] in
    if op = A.IsNot then mk (Not same) TBool loc else same end
  | [ op ], [ x; y ] when dyn_any xs -> dyn (dyn_cmpop op) TBool loc [ x; y ]
  (* objects of two classes, or one and another value, in dynamic code: what the classes say when it runs *)
  | [ op ], [ x; y ] when (dyn_object x || dyn_object y) && x.ty <> TNone && y.ty <> TNone && not (equal_ty x.ty y.ty) && dyn_boxable xs ->
    dyn (dyn_cmpop op) TBool loc [ x; y ]
  (* functions of dynamic code (f is g, f == g), whatever their types *)
  | [ (A.Is | A.IsNot | A.Eq | A.NotEq) as op ], [ { ty = TFunc _; _ }; { ty = TFunc _; _ } ] when dynamic_now () -> dyn (dyn_cmpop op) TBool loc xs
  | [ (A.Eq | A.NotEq | A.Lt | A.LtE | A.Gt | A.GtE) as op ], [ x; y ]
    when (of_dynamic_class x || of_dynamic_class y) && x.ty <> TAny && y.ty <> TAny
         && not ((op = A.Eq || op = A.NotEq) && equal_ty x.ty y.ty) && for_dynamic (fun () -> dyn_boxable xs) ->
    for_dynamic (fun () -> dyn (dyn_cmpop op) TBool loc [ x; y ])
  (* lists and tuples of Anys in dynamic code ([1] < [2], (a, b) == t): compared as Anys *)
  | _ when dynamic_now () && dyn_boxable xs
           && List.exists (fun (x : expr) -> match x.ty with TList TAny | TDict (TStr, TAny) | TTuple _ -> true | _ -> false) xs ->
    mk (Chain (List.map (fun (x : expr) -> to_any x.loc x) xs, ops)) TBool loc
  | _ when List.exists (fun (x : expr) -> x.ty = TAny) xs ->
    (* a < b < c in dynamic code: each pair compared as Anys (the VM's Chain runs a dynamic
       comparison for operands of type Any) *)
    if dynamic_now () then mk (Chain (List.map (fun (x : expr) -> to_any x.loc x) xs, ops)) TBool loc
    else any_use loc "comparing it"
  | [ (A.Is | A.IsNot) as op ], [ x; y ] when identity_class x.ty <> None && identity_class y.ty <> None ->
    (* a is b of objects: the same object (pointers compared; __eq__ is not called) *)
    let a = Option.get (identity_class x.ty) and b = Option.get (identity_class y.ty) in
    if not (subclass a b || subclass b a) then
      error loc "`is` between a %s and a %s, classes neither of which derives from the other, is always False (mypy --strict rejects it too)" a.cname b.cname;
    let same = call_rt (runtime ~allocates:nothing ~level:Pure ~escape:ArgsPrinted (CFunc "snakehead::same_object")) TBool loc [ x; y ] in
    if op = A.IsNot then mk (Not same) TBool loc else same
  | [ (A.Is | A.IsNot) as op ], [ x; y ] when has_container_identity x.ty && has_container_identity y.ty ->
    (* and of lists, dicts, sets and bytearrays *)
    if not (equal_ty x.ty y.ty) then
      error loc "`is` between a %s and a %s is always False (mypy --strict rejects it too)" (ty_name x.ty) (ty_name y.ty);
    let same = call_rt (runtime ~allocates:nothing ~level:Pure ~escape:ArgsPrinted (CFunc "snakehead::same_object")) TBool loc [ x; y ] in
    if op = A.IsNot then mk (Not same) TBool loc else same
  | [ (A.Is | A.IsNot) ], [ x; y ] when (match (x.ty, y.ty) with (TClass c | TOptional (TClass c)), _ | _, (TClass c | TOptional (TClass c)) -> c.value | _ -> false) ->
    error loc "`is` on a frozen dataclass of values is not supported: it is a value here, with no identity of its own (compare with ==)"
  | [ (A.Eq | A.NotEq) as op ], [ x; y ]
    when (match (x.ty, y.ty) with TClass _, TNone | TNone, TClass _ -> not (dynamic_now ()) && eq_asks ~ne:(op = A.NotEq) x.ty y.ty <> None | _ -> false) ->
    eq_asked fs loc op x y (Option.get (eq_asks ~ne:(op = A.NotEq) x.ty y.ty))
  | [ (A.Eq | A.NotEq) as op ], [ x; y ] when optional_eq x.ty y.ty -> compare_optional fs loc op x y
  (* objects of classes that share a base's __eq__, on a side one of several of them: as that base's *)
  | [ (A.Eq | A.NotEq) ], [ x; y ] when family_of_union x.ty y.ty <> None ->
    let k = Option.get (family_of_union x.ty y.ty) in
    bind_first ~always:true fs "left" loc (as_family fs loc k x) (fun x ->
        bind_first ~always:true fs "right" loc (as_family fs loc k y) (fun y -> compare_checked fs loc ops [ x; y ]))
  | [ (A.Eq | A.NotEq) as op ], [ x; y ] when union_asks x.ty y.ty -> eq_of_members fs loc op x y
  | [ (A.Eq | A.NotEq) as op ], [ x; y ] when compared_as_union x.ty y.ty <> None ->
    let u = union_operands loc ~ne:(op = A.NotEq) x.ty y.ty in
    let x = as_union fs loc u x in
    let y = as_union fs loc u y in
    mk (Compare (op, x, y)) TBool loc
  | [ (A.Eq | A.NotEq) as op ], [ ({ ty = TClass c; _ } as x); y ] when c.dataclass && find_method c "__eq__" = None && not (has_gen_eq c) ->
    (* @dataclass(eq=False): object's __eq__, identity *)
    if not (equal_ty x.ty y.ty) then error loc "comparing %s and %s is not supported" (ty_name x.ty) (ty_name y.ty);
    if c.value then error loc "== on %s (eq=False) compares identity, which a frozen dataclass (a value) does not have: not supported" c.cname;
    mk (Compare (op, x, y)) TBool loc
  | [ (A.Eq | A.NotEq) ], [ ({ ty = TClass c; _ } as x); ({ ty = TClass c'; _ } as y) ]
    when generic_of c != generic_of c' && Dunders.as_dict x.ty <> None && Dunders.as_dict y.ty <> None ->
    (* two of different classes (a Counter and an OrderedDict): as dicts too *)
    check_dicts loc (List.hd ops) (dunder_of fs loc x c "_as_dict" [] ~order:[ 0 ]) (dunder_of fs loc y c' "_as_dict" [] ~order:[ 0 ])
  | [ (A.Eq | A.NotEq) ], [ ({ ty = (TClass _ as t); _ } as x); ({ ty = TDict _; _ } as y) ] when Dunders.as_dict t <> None ->
    (* a Counter, a defaultdict or an OrderedDict and a dict: compared as dicts, as CPython's are *)
    check_dicts loc (List.hd ops) (dunder_of fs loc x (Option.get (Dunders.as_dict t)) "_as_dict" [] ~order:[ 0 ]) y
  | [ (A.Eq | A.NotEq) ], [ ({ ty = TDict _; _ } as x); ({ ty = (TClass _ as t); _ } as y) ] when Dunders.as_dict t <> None ->
    check_dicts loc (List.hd ops) x (dunder_of fs loc y (Option.get (Dunders.as_dict t)) "_as_dict" [] ~order:[ 0 ])
  (* an object whose class defines an __eq__ of any object and a value of another type: not equal *)
  | [ (A.Eq | A.NotEq) as op ], [ x; y ] when eq_apart x.ty y.ty && eq_asks ~ne:(op = A.NotEq) x.ty y.ty <> None ->
    eq_asked fs loc op x y (Option.get (eq_asks ~ne:(op = A.NotEq) x.ty y.ty))
  | [ (A.Eq | A.NotEq) as op ], [ x; y ] when eq_apart x.ty y.ty ->
    let refuse () = match Dunders.eq_other_type x.ty y.ty with
      | Some k -> error loc "%s of %s and %s asks %s.__eq__, which is not known to answer NotImplemented or False for a value of another type: not supported yet (begin it with `if not isinstance(other, %s): return NotImplemented`)"
                    (if op = A.Eq then "==" else "!=") (ty_name x.ty) (ty_name y.ty) k.cname k.cname
      | None -> () in
    Closed_world.check (Printf.sprintf "eq:%s:%s:%s" (ty_name x.ty) (ty_name y.ty) !cur_mod) refuse;
    let answer = mk (Bool (op = A.NotEq)) TBool loc in
    if plain_read x && plain_read y then answer
    else begin
      (* both evaluated *)
      let hold k (e : expr) =
        let v = new_var (Hidden.part (Printf.sprintf "compared_%d" k) loc) e.ty in
        Hashtbl.replace fs.vars v.vname v;
        (v, mk_stmt (Assign (v, e)) loc) in
      let _, first = hold 0 x in
      let _, second = hold 1 y in
      let r, last = hold 2 answer in
      mk (Comp ([ first; second; last ], r)) TBool loc
    end
  | [ (A.Eq | A.NotEq) as op ], [ ({ ty = TClass c0; _ } as x); y ] when c0.dataclass || find_method c0 "__eq__" <> None || has_gen_eq c0 ->
    (* an object of a subclass compared as one of its base (eq_ dispatches to its class's) *)
    let x, y = match (x.ty, y.ty) with
      | TClass a, TClass b when a != b && subclass a b -> ({ x with ty = y.ty }, y)
      | TClass a, TClass b when a != b && subclass b a -> (x, { y with ty = x.ty })
      | _ -> (x, y) in
    let c = match x.ty with TClass c -> c | _ -> c0 in
    frame_summary_tuple loc x y;
    if not (equal_ty x.ty y.ty) then error loc "comparing %s and %s is not supported" (ty_name x.ty) (ty_name y.ty);
    comparing x.ty (fun () ->
        if find_method c "__eq__" = None && not (dc_eq_dispatches c) then
          error loc "== on %s, a dataclass with a subclass that has an __eq__ written there, is not supported yet" c.cname;
        error loc "== on %s is not supported yet: a field's type cannot be compared as CPython does" c.cname);
    mk (Compare (op, x, y)) TBool loc
  | [ (A.Lt | A.LtE | A.Gt | A.GtE) as op ], [ ({ ty = TTuple ts; _ } as x); y ] ->
    (* a tuple's order: item by item, as CPython compares them (a tuple of another length is
       not ordered here yet) *)
    if not (equal_ty x.ty y.ty) then
      error loc "comparing %s and %s is not supported yet: a tuple is ordered against a tuple of the same item types" (ty_name x.ty) (ty_name y.ty);
    let rec ordered = function
      | TInt | TFloat | TStr | TBool | TLiteral ((TInt | TFloat | TStr | TBool), _) -> true
      | TTuple us -> List.for_all ordered us
      | _ -> false in
    if not (List.for_all ordered ts) then
      error loc "ordering %s is supported when its items are ints, floats, strs, bools or such tuples yet" (ty_name x.ty);
    mk (Compare (op, x, y)) TBool loc
  | [ (A.Lt | A.LtE | A.Gt | A.GtE) as op ], [ ({ ty = TList _ | TTupleOf _; _ } as x); y ] ->
    (* a list's (a tuple[T, ...]'s) order: the first items that differ, else the lengths, as
       CPython compares them (snakehead::list's <) *)
    if not (equal_ty x.ty y.ty) then error loc "comparing %s and %s is not supported" (ty_name x.ty) (ty_name y.ty);
    if not (sortable x.ty) then
      error loc "ordering %s is supported when its items are ints, floats, strs, bools, or tuples or lists of those yet" (ty_name x.ty);
    mk (Compare (op, x, y)) TBool loc
  | [ (A.Eq | A.NotEq) as op ], [ x; y ] when (match (x.ty, y.ty) with TDictView _, _ | _, TDictView _ -> true | _ -> false) ->
    (* dict views as CPython compares them: a keys or items view as a set (with another view of
       its kind, a set or a frozenset), a values view by identity (d.values() == d.values() is
       False) *)
    let set_elt (t : ty) = match t with
      | TDictView ((VKeys | VItems) as w, k, v) -> Some (dview_elt w k v)
      | TSet t | TFrozenSet t -> Some t
      | _ -> None in
    let ok = match (x.ty, y.ty) with
      | TDictView (VValues, _, _), TDictView (VValues, _, _) -> equal_ty x.ty y.ty
      | TDictView (VValues, _, _), _ | _, TDictView (VValues, _, _) -> false
      | TDictView (w, _, _), TDictView (w', _, _) -> w = w' && equal_ty x.ty y.ty
      | a, b -> (match (set_elt a, set_elt b) with Some s, Some t -> equal_ty s t | _ -> false) in
    if not ok then error loc "comparing %s and %s is not supported" (ty_name x.ty) (ty_name y.ty);
    (match x.ty, y.ty with
     | TDictView (VItems, _, v), _ | _, TDictView (VItems, _, v) ->
       comparing v (fun () -> error loc "== on %s is not supported yet: a value's type cannot be compared as CPython does" (ty_name x.ty))
     | _ -> ());
    let same = call_rt (runtime ~allocates:nothing ~fails:true (CFunc "snakehead::view_eq")) TBool loc [ x; y ] in
    if op = A.NotEq then mk (Not same) TBool loc else same
  | [ (A.Eq | A.NotEq) as op ], [ ({ ty = TList _ | TDict _ | TSet _ | TTuple _ | TTupleOf _; _ } as x); y ] ->
    (* lists, dicts and tuples item by item, sets by their elements, as CPython compares them *)
    frame_summary_tuple loc x y;
    if not (equal_ty x.ty y.ty) then error loc "comparing %s and %s is not supported" (ty_name x.ty) (ty_name y.ty);
    comparing x.ty (fun () -> error loc "== on %s is not supported yet: an item's type cannot be compared as CPython does" (ty_name x.ty));
    mk (Compare (op, x, y)) TBool loc
  | [ (A.Eq | A.NotEq) as op ], [ x; y ] when (match (x.ty, y.ty) with TUnion _, _ | _, TUnion _ -> true | _ -> false) ->
    (* a union of ints, strs, bools, None and plain Enums (plain_union): the
       member, then its value, as CPython finds them equal; the other operand as the union *)
    let u = match (x.ty, y.ty) with TUnion _, _ -> x.ty | _ -> y.ty in
    let x = expect_ty loc ~target:u x and y = expect_ty loc ~target:u y in
    mk (Compare (op, x, y)) TBool loc
  | [ (A.Lt | A.LtE | A.Gt | A.GtE) as op ], [ ({ ty = TClass c; _ } as x); y ] when is_namedtuple c ->
    (* tuple order: field by field *)
    if not (equal_ty x.ty y.ty) then error loc "comparing %s and %s is not supported" (ty_name x.ty) (ty_name y.ty);
    if not (nt_ordered (generic_of c)) then
      error loc "ordering %s is supported when its fields are ints, floats, strs or bools yet" c.cname;
    Hashtbl.replace nt_order_used (c.cmod, c.cname, (match op with A.Lt -> "lt_" | A.LtE -> "le_" | A.Gt -> "gt_" | _ -> "ge_")) ();
    mk (Compare (op, x, y)) TBool loc
  | [ (A.Lt | A.LtE | A.Gt | A.GtE) as op ], [ ({ ty = TClass c; _ } as x); y ] when Dunders.find x.ty (Dunders.order op) <> None ->
    object_order_of fs loc op x c y
  (* no method of x's for it: y's mirrored one, x > y as y.__lt__(x) *)
  | [ (A.Lt | A.LtE | A.Gt | A.GtE) as op ], [ x; ({ ty = TClass c; _ } as y) ]
    when Dunders.find y.ty (Dunders.order (Dunders.mirrored op)) <> None
         && (match x.ty with TClass k -> not (k.dorder || is_namedtuple k) | TInt | TFloat | TStr | TBool | TList _ | TTuple _ -> true | _ -> false) ->
    let name = Dunders.order (Dunders.mirrored op) in
    (match x.ty with
     | TClass k when not k.cbuiltin ->
       Closed_world.check (Printf.sprintf "%s:%s.%s:%s" (Dunders.order op) k.cmod k.cname (ty_name y.ty)) (fun () ->
           match List.find_opt (fun (_, m) -> not (Dunders.declines_type y.ty m)) (Dunders.own_below k (Dunders.order op)) with
           | Some (d, _) ->
             error loc "%s, a class below %s, defines %s, which CPython calls before %s's %s: not supported yet (define %s in %s too)"
               (Dunders.below_name d k) k.cname (Dunders.order op) c.cname name (Dunders.order op) k.cname
           | None -> ())
     | _ -> ());
    let r = dunder_of fs loc y c name [ (loc, x) ] ~order:[ 1; 0 ] in
    if r.ty <> TBool then error loc "%s of %s must be annotated -> bool" name c.cname;
    r
  | [ (A.Lt | A.LtE | A.Gt | A.GtE) as op ], [ ({ ty = TClass c; _ } as x); y ] when c.dataclass ->
    let sym = match op with A.Lt -> "<" | A.LtE -> "<=" | A.Gt -> ">" | _ -> ">=" in
    if not c.dorder then
      error loc "'%s' is not supported between instances of %s (CPython raises TypeError): give it @dataclass(order=True)" sym c.cname;
    if not (equal_ty x.ty y.ty) then error loc "comparing %s and %s is not supported" (ty_name x.ty) (ty_name y.ty);
    order_check loc c;
    mk (Compare (op, x, y)) TBool loc
  | [ (A.Is | A.IsNot | A.Eq | A.NotEq) as op ], [ ({ ty = TEnum en; _ } as x); y ]
    when en.ekind = EPlain || equal_ty x.ty y.ty ->
    if not (equal_ty x.ty y.ty) then error loc "comparing %s and %s is not supported" (ty_name x.ty) (ty_name y.ty);
    (* members are singletons: identity is equality *)
    mk (Compare ((match op with A.Is | A.Eq -> A.Eq | _ -> A.NotEq), x, y)) TBool loc
  | _ ->
    List.iter (fun op -> match op with
        | A.Is | A.IsNot -> error loc "`is` is only supported as `is None` / `is not None`, and between two objects, lists, dicts, sets or bytearrays"
        | _ -> ()) ops;
    let xs = List.map enum_as_value xs in
    (* values of one constrained type parameter: comparable as each of its types *)
    (match xs with
     | { ty = TVar n; _ } :: _ when List.for_all (fun (x : expr) -> x.ty = TVar n) xs ->
       (match bound_of n with
        | Some (TConstraints cs) ->
          List.iter (fun c ->
              match c with
              | TInt | TFloat | TStr -> ()
              | TBool when List.for_all (fun o -> o = A.Eq || o = A.NotEq) ops -> ()
              | c -> error loc "comparing values of %s, which may be %s, is not supported yet" n (ty_name c)) cs
        | Some TOrdered -> ()
        | _ -> error loc "comparing values of the type parameter %s is not supported (give it constraints: def f[T: (int, str)])" n)
     | _ -> ());
    (* bools among ints and floats, or ordered (5 > 3 == True, True < 2, False < True): their ints,
       as CPython compares them *)
    match (let xs =
      if List.for_all (fun (x : expr) -> x.ty = TInt || x.ty = TFloat || x.ty = TBool) xs
         && List.exists (fun (x : expr) -> x.ty = TBool) xs
         && (List.exists (fun (x : expr) -> x.ty <> TBool) xs || List.exists (fun o -> o <> A.Eq && o <> A.NotEq) ops)
      then List.map bool_int xs
      else xs in
    (* a < b < c of lists (tuple[T, ...]s) of one type: ordered item by item (snakehead::list's <) *)
    let lists_ok = (match xs with
        | { ty = (TList _ | TTupleOf _) as t; _ } :: _ ->
          List.for_all (fun (x : expr) -> equal_ty x.ty t) xs && sortable t
          && List.for_all (fun o -> o <> A.Eq && o <> A.NotEq) ops
        | _ -> false) in
    let tvar_ok = lists_ok || (match xs with { ty = TVar _; _ } :: _ -> List.for_all (fun (x : expr) -> x.ty = (List.hd xs).ty) xs | _ -> false) in
    let numeric = List.for_all (fun (x : expr) -> x.ty = TInt || x.ty = TFloat) xs in
    let xs =
      if tvar_ok then xs
      else if numeric then xs
      else if List.for_all (fun (x : expr) -> x.ty = TBool) xs
           && List.for_all (fun o -> o = A.Eq || o = A.NotEq) ops then xs
      else if List.for_all (fun (x : expr) -> x.ty = TStr) xs then xs   (* code-point order *)
      else if List.for_all (fun (x : expr) -> Bytes_check.is_byte_seq x.ty) xs then xs   (* byte order, bytes and bytearray alike *)
      else if List.for_all (fun (x : expr) -> match x.ty with TArray _ -> equal_ty x.ty (List.hd xs).ty | _ -> false) xs then xs   (* arrays: item by item *)
      else if List.for_all (fun (x : expr) -> match x.ty with TFrozenSet _ -> equal_ty x.ty (List.hd xs).ty | _ -> false) xs then xs
        (* frozensets: == and != by their elements, < <= > >= as subsets *)
      else if dyn_boxable xs then raise Exit   (* 3 < "a" in dynamic code: a TypeError when it runs *)
      else error loc "comparing %s is not supported yet"
          (String.concat " and " (List.sort_uniq compare (List.map (fun (x : expr) -> ty_name x.ty) xs)))
    in
    (match (xs, ops) with
     | [ x; y ], [ op ] -> mk (Compare (op, x, y)) TBool loc
     (* lo <= x < hi of a type parameter that may be a class: two at a time (Ordered_args takes no chain) *)
     | { ty = TVar n; _ } :: rest, _ when bound_of n = Some TOrdered && List.for_all plain_read (List.filteri (fun i _ -> i < List.length rest - 1) rest) ->
       let rec pairs xs ops = match xs, ops with
         | x :: (y :: _ as more), op :: later -> mk (Compare (op, x, y)) TBool loc :: pairs more later
         | _ -> [] in
       mk (And (pairs xs ops)) TBool loc
     | _ -> mk (Chain (xs, ops)) TBool loc)) with
    | r -> r
    | exception Exit -> mk (Chain (List.map (fun (x : expr) -> to_any x.loc x) xs, ops)) TBool loc

(* x op y, an order, of an x of class [c], which has a method for it: x.__lt__(y), or y's mirrored
   y.__gt__(x) where y's class turns out to be a proper subclass of x's, even one that only inherits
   it (snakehead::reflected_first asks, as == does: Cnames.reflects_eq) *)
and object_order_of fs loc op (x : expr) (c : cls) (y : expr) =
  let call (a : expr) (k : cls) name b =
    let r = dunder_of fs loc a k name [ (loc, b) ] ~order:[ 0; 1 ] in
    if r.ty <> TBool then error loc "%s of %s must be annotated -> bool" name k.cname;
    r in
  let name = Dunders.order op and other = Dunders.order (Dunders.mirrored op) in
  let script (k : cls) = not (k.cbuiltin || k.chost <> None || k.value) in
  let swapped = match y.ty with
    | TClass d when script c && script d && Dunders.find y.ty other <> None
                    && (let c = generic_of c and d = generic_of d in subclass c d || subclass d c) -> Some d
    | _ -> None in
  if script c then
    Closed_world.check (Printf.sprintf "%s:%s:%s:%s" name c.cmod (ty_name x.ty) (ty_name y.ty)) (fun () ->
        Dunders.check_order loc c y.ty op ~swapped:(swapped <> None));
  match swapped with
  | None -> call x c name y
  | Some d ->
    Dunders.any_reflected := true;
    let ask x y =
      let first = call_rt (runtime ~allocates:nothing ~level:Pure ~escape:ArgsPrinted (CFunc Dunders.reflected_first)) TBool loc [ x; y ] in
      mk (IfExp (first, call y d other x, call x c name y)) TBool loc in
    if plain_read x && plain_read y then ask x y
    else begin
      let a, first = hold_hidden fs loc "ordered" loc x in
      let b, second = hold_hidden fs loc "ordered_with" loc y in
      let r, last = hold_hidden fs loc "order" loc (ask (mk (Local a) a.vty loc) (mk (Local b) b.vty loc)) in
      mk (Comp ([ first; second; last ], r)) TBool loc
    end

(* x == y of two dicts of one type *)
and check_dicts loc op (x : expr) (y : expr) =
  if not (equal_ty x.ty y.ty) then error loc "comparing %s and %s is not supported" (ty_name x.ty) (ty_name y.ty);
  comparing x.ty (fun () -> error loc "== on %s is not supported yet: a value's type cannot be compared as CPython does" (ty_name x.ty));
  mk (Compare (op, x, y)) TBool loc

(* < <= > >= of @dataclass(order=True): the fields compared as a tuple, of types C++ orders as
   CPython does; the methods generated for it and for the dataclasses it holds. *)
and order_check loc (c : cls) =
  let rec ok (k : cls) =
    let g = generic_of k in
    if g.tparams <> [] then error loc "order comparison of a generic dataclass is not supported yet";
    Closed_world.check ("order:" ^ g.cmod ^ "." ^ g.cname) (fun () -> if g.subclasses <> [] then
      error loc "order comparison of %s, a class with subclasses, is not supported yet (CPython compares only objects of one class)" k.cname);
    List.iter (fun f ->
        match f.fty with
        | TInt | TFloat | TBool | TStr | TFixed _ | TEnum { ekind = EIntEnum | EIntFlag; _ } -> ()
        | TClass d when is_namedtuple d && nt_ordered (generic_of d) ->
          (* a NamedTuple's tuple order: the order method of each op calls the field's *)
          List.iter (fun m -> Hashtbl.replace nt_order_used (d.cmod, d.cname, m) ()) [ "lt_"; "le_"; "gt_"; "ge_" ];
          mark_compared (TClass d)
        | TClass d when d.dataclass && d.dorder -> ok d
        | t -> error loc "order comparison of %s: its field %s is a %s, which is not supported yet" k.cname f.fname (ty_name t))
      (List.filter (fun f -> f.fopts.fcompare) (dc_fields g));
    if not g.ordered then (Implicit.touch (); g.ordered <- true);
    mark_compared (TClass g) in
  ok c

(* -- calls ------------------------------------------------------------------------ *)

(* Arguments to parameters: positional, then keywords, then defaults. The positional
   arguments past the parameters taken by position go to *args (a Pack, empty when there are
   none); `*xs` spreads a list or a tuple there, or fills parameters by position from a tuple
   local, whose length is known. *)
and bind_args ?(floats = false) ?(iters = `No) ?recv fs loc (params : param list) (args : A.expr list) (kws : A.keyword list) =
  let args = spread_literals args in
  (* a standard module's float parameter takes an int ([floats]: std_float) *)
  let conv target (x : expr) = if floats then std_float fs target x else x in
  (* what an argument is checked against: for an Iterable[T] parameter of a standard module a
     list[T], so that a literal ([], [1.0, 2.0]) or an inferred local is typed by it *)
  let guide ty = match ty with TIter t when floats -> TList t | ty -> ty in
  (* an argument of a standard module's function: a list literal for an Iterable[int] or
     Iterable[float] parameter has each item converted as an argument is ([1, 2.5], [True, 2]),
     where checked as a list[float] its ints would be warned about, its bools errors *)
  let std_arg ty (a : A.expr) =
    let a = match ty with TIter _ when floats -> enum_as_list fs a | _ -> a in
    match (floats, ty, a.desc) with
    | _ when iters <> `No && Dunders.iterable_param ty <> None -> iterable_arg fs ~whole:(iters = `Whole) ?recv (Option.get (Dunders.iterable_param ty)) a
    | true, TIter ((TFloat | TInt) as t), A.List ((_ :: _) as elts)
      when not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) elts) ->
      let items = List.map (fun (x : A.expr) -> expect_ty x.loc ~target:t (std_float fs t (check_expr fs ~expected:t x))) elts in
      fst (iter_source fs (mk (ListLit items) (TList t) a.loc))
    | true, TIter t, _ when dynamic_now () && dyn_reads_as (TList t) ->
      (* dynamic code's Any: its values, taken here, each of the type *)
      let x = check_expr fs ~expected:(guide ty) a in
      if x.ty <> TAny && not (dyn_boxable [ x ] && (match x.ty with TList u | TIter u -> not (equal_ty u t) | _ -> true)) then conv ty x
      else fst (iter_source fs (dyn_to a.loc ~target:(TList t) (dyn "builtin:list*1" TAny a.loc [ to_any a.loc x ])))
    | _ -> conv ty (check_expr fs ~expected:(guide ty) a) in
  (* the argument of parameter p *)
  let arg (p : param) (a : A.expr) = into ?who:(param p.pvar) (hinted_var p.pvar) @@ fun () ->
    if is_dynamic_any p && not (dynamic_now ()) then given_to_dynamic fs a
    else expect_ty a.loc ~target:p.pty (std_arg p.pty a) in
  let n = List.length params in
  let positional = List.filter (fun p -> p.pkind = Positional || p.pkind = PosOnly) params in
  let npos = List.length positional in
  let vararg = List.find_index (fun p -> p.pkind = VarArgs) params in
  let kwarg = List.find_index (fun p -> p.pkind = KwArgs) params in
  let extra = ref [] in   (* the keyword arguments of **kwargs, last first *)
  let slots = Array.make n None in
  let order = ref [] in
  let next = ref 0 in   (* the next parameter taken by position *)
  let pack = ref [] in   (* the extra arguments, last first *)
  let too_many () =
    let given = List.length (List.filter (fun (a : A.expr) -> match a.desc with A.Starred _ -> false | _ -> true) args) in
    error loc "too many arguments (%d given, %d expected)%s" given npos
      (if List.exists (fun p -> p.pkind = KwOnly) params then ": the parameters after * are passed only by keyword" else "") in
  let to_pack (a : A.expr) x spread =
    match vararg with
    | None -> too_many ()
    | Some vi ->
      if !pack = [] then order := vi :: !order;   (* evaluated where the first one is *)
      pack := (x, spread, a.loc) :: !pack in
  let bind_positional i x =
    slots.(i) <- Some x;
    order := i :: !order in
  List.iter (fun (a : A.expr) ->
      match a.desc with
      | A.Starred s -> (
        let elt = match vararg with Some vi -> (match (List.nth params vi).pty with TTupleOf t -> Some t | _ -> None) | None -> None in
        let x = check_expr fs ?expected:(Option.map (fun t -> TList t) elt) s in
        (* dynamic code's Any, all of it for *args: its values *)
        let x = if x.ty = TAny && dynamic_now () && elt = Some TAny && !next >= npos then dyn_to s.loc ~target:(TList TAny) (dyn "builtin:list*1" TAny s.loc [ x ]) else x in
        let item_tys = match x.ty with
          | TTuple ts -> ts
          | TList _ | TTupleOf _ -> []
          | t -> error s.loc "*%s: only a list or a tuple can be spread into arguments" (ty_name t) in
        if !next >= npos then begin
          (* all of it goes to *args *)
          (match (elt, x.ty) with
           | None, _ -> too_many ()
           | Some t, (TList u | TTupleOf u) when spreads_as t u -> ()
           | Some t, TTuple us when List.for_all (spreads_as t) us -> ()
           | Some t, _ -> error s.loc "a %s spread into *args, whose items are of type %s" (ty_name x.ty) (ty_name t));
          to_pack a x true
        end else begin
          match (x.e, item_tys) with
          | Local _, (_ :: _ as ts) ->
            (* a tuple local of known length: its items one by one, read where they go *)
            List.iteri (fun k t ->
                let item = call_rt (runtime ~allocates:nothing (CFunc (Printf.sprintf "std::get<%d>" k))) t s.loc [ x ] in
                if !next < npos then begin
                  let i = !next in
                  let p = List.nth params i in
                  bind_positional i (into ?who:(param p.pvar) (hinted_var p.pvar) (fun () -> expect_ty s.loc ~target:p.pty item));
                  incr next
                end else (
                  match elt with
                  | Some et -> to_pack a (expect_ty s.loc ~target:et item) false
                  | None -> too_many ())) ts
          | _, _ :: _ ->
            error s.loc "a tuple spread into parameters taken by position must be a variable here: assign it to one first"
          | _, [] ->
            error s.loc "a %s spread into parameters taken by position: its length is known only when the program runs (only *args may take it)"
              (ty_name x.ty)
        end)
      | _ ->
        if !next < npos then begin
          let i = !next in
          let p = List.nth params i in
          bind_positional i (arg p a);
          incr next
        end else (
          match vararg with
          | Some vi -> (
            match (List.nth params vi).pty with
            | TTupleOf t -> to_pack a (into ?who:(param (List.nth params vi).pvar) (hinted_var (List.nth params vi).pvar) (fun () -> expect_ty a.loc ~target:t (conv t (check_expr fs ~expected:t a)))) false
            | _ -> assert false)
          | None -> too_many ())) args;
  (match vararg with
   | Some vi ->
     let p = List.nth params vi in
     slots.(vi) <- Some (pack_args p.pty loc (List.rev_map (fun (x, spread, _) -> (x, spread)) !pack))
   | None -> ());
  List.iter (fun (k : A.keyword) ->
      match k.arg with
      (* (bound_super's: the whole dict of **kwargs) *)
      | None when dynamic_now () && (match kwarg with Some ki -> slots.(ki) = None && !extra = [] && (List.nth params ki).pty = TDict (TStr, TAny) | None -> false) ->
        let ki = Option.get kwarg in
        slots.(ki) <- Some (dyn_to k.kloc ~target:(TDict (TStr, TAny)) (to_any k.kloc (check_expr fs k.value)));
        order := ki :: !order
      | None -> error k.kloc "** arguments are not supported"
      | Some name when kwarg <> None
                       && not (List.exists (fun p -> p.pname = name && (p.pkind = Positional || p.pkind = KwOnly)) params) ->
        (* a name no parameter has: an item of **kwargs *)
        let ki = Option.get kwarg in
        if List.mem_assoc name !extra then error k.kloc "argument %s given twice" name;
        let t = match (List.nth params ki).pty with TDict (_, t) -> t | _ -> assert false in
        if !extra = [] then order := ki :: !order;
        extra := (name, expect_ty k.value.loc ~target:t (std_arg t k.value)) :: !extra
      | Some name -> (
        let rec find i = function
          | [] when name = "args" && List.exists (fun p -> p.pname = "_target_name") params ->
            error k.kloc "Thread's args= is taken where Thread is called by its name (or as threading.Thread): elsewhere give target= a lambda that passes the arguments"
          | [] -> error k.kloc "unexpected keyword argument %s" name
          | p :: rest -> if p.pname = name && p.pkind <> VarArgs && p.pkind <> KwArgs then i else find (i + 1) rest
        in
        let i = find 0 params in
        let p = List.nth params i in
        if p.pkind = PosOnly then error k.kloc "%s is a positional-only parameter: pass it by position" name;
        if slots.(i) <> None then error k.kloc "argument %s given twice" name;
        let x = arg p k.value in
        slots.(i) <- Some x;
        order := i :: !order)) kws;
  (* **kwargs: a dict of the keyword arguments no parameter names *)
  Option.iter (fun ki ->
      if slots.(ki) = None then
      let p = List.nth params ki in
      if !extra = [] then order := ki :: !order;
      let items = List.concat_map (fun (n, (x : expr)) -> [ mk (Str n) TStr x.loc; x ]) (List.rev !extra) in
      slots.(ki) <- Some (call_builtin_ DictLit p.pty loc items (List.mapi (fun i _ -> i) items))) kwarg;
  let exprs =
    List.mapi (fun i p ->
        match slots.(i) with
        | Some x ->
          (* an empty *args is made after the arguments, like a default *)
          if p.pkind = VarArgs && !pack = [] then order := i :: !order;
          x
        | None -> (
          match p.pdefault with
          | Some ({ e = (None_ | ToUnion (_, { e = None_; _ })); _ } as d) when has_type_var d.ty && not (equal_ty d.ty p.pty) ->
            (* None of a generic class's parameter, of the instance's type *)
            order := i :: !order;
            expect_ty loc ~target:p.pty (mk None_ TNone d.loc)
          | Some d -> order := i :: !order; d
          | None ->
            error loc "missing %sargument %s" (if p.pkind = KwOnly then "keyword-only " else "") p.pname)) params
  in
  (exprs, List.rev !order)

(* The arguments of a call of a standard module's class or method with a _mapping parameter
   (Dunders.mapping_param): a dict (or a class that is one in CPython) given for the Iterable
   parameter goes to it, and so do the keywords that name no parameter (Counter(a=1)). *)
and mapping_args fs loc (params : param list) (args : A.expr list) (kws : A.keyword list) =
  if not (List.exists (fun p -> p.pname = Dunders.mapping_param) params) then (args, kws)
  else begin
    let is_iterable i = match List.nth_opt params i with Some p -> Dunders.iterable_param p.pty <> None | None -> false in
    let mapping (a : A.expr) =
      match a.desc with
      | A.Dict _ | A.DictComp _ -> Some a
      | A.List _ | A.Tuple _ | A.Constant _ | A.GeneratorExp _ | A.ListComp _ | A.Starred _ -> None
      | A.Call ({ desc = A.Name "range"; _ }, _, _) -> None
      | _ -> (
        let t = (check_expr fs a).ty in
        match t with
        | TDict _ -> Some a
        | _ when Dunders.as_dict t <> None -> Some (A.mk (A.Call (A.mk (A.Attribute (a, "_as_dict")) a.loc, [], [])) a.loc)
        | _ -> None) in
    let given = ref None in
    let args = List.concat (List.mapi (fun i a ->
        if not (is_iterable i) then [ a ]
        else match mapping a with Some m -> given := Some m; [] | None -> [ a ]) args) in
    let named, extra = List.partition (fun (k : A.keyword) ->
        match k.arg with None -> true | Some n -> List.exists (fun p -> p.pname = n && p.pkind <> PosOnly) params) kws in
    let kw (a : A.expr) = { A.arg = Some Dunders.mapping_param; value = a; kloc = a.loc } in
    match (!given, extra) with
    | None, [] -> (args, named)
    | Some m, [] -> (args, named @ [ kw m ])
    | None, _ ->
      (args, named @ [ kw (A.mk (A.Dict (List.map (fun (k : A.keyword) -> Some (A.mk (A.Constant (A.Str (Option.get k.arg))) k.kloc)) extra,
                                         List.map (fun (k : A.keyword) -> k.value) extra)) loc) ])
    | Some _, k :: _ -> error k.kloc "a mapping and keyword arguments together are not supported yet: update() with one of them after"
  end

(* defaultdict(int): the text of the class, which the repr shows, for its _shown parameter *)
and shown_class fs (params : param list) (args : A.expr list) (xs : expr list) =
  match args with
  | ({ desc = A.Name n; _ } as f) :: _ when class_as_callable fs n ->
    List.map2 (fun p (x : expr) ->
        if p.pname <> Dunders.shown_param then x
        else mk (Str (class_text fs n)) TStr f.loc) params xs
  | ({ desc = A.Attribute (o, "default_factory"); _ } as f) :: _ when Dunders.is_path o && Dunders.as_dict (check_expr fs o).ty <> None ->
    let shown = check_expr fs { f with desc = A.Attribute (o, "_shown") } in
    List.map2 (fun p (x : expr) -> if p.pname = Dunders.shown_param then shown else x) params xs
  | _ -> xs

(* repr() of the class [n] names *)
and class_text fs n =
  let name = match global_of fs n with
    | Some (GClass c) when not (builtin_name fs n) -> py_module_of c ^ "." ^ c.cname
    | _ -> n in
  "<class '" ^ name ^ "'>"

(* An argument for an Iterable[t] parameter of a standard module's class ([whole]: of its
   constructor, which takes every item before anything else sees the object): its iterator, as
   CPython's C code calls iter() on what it is given. range(...) is the list of its ints, and
   for a constructor a generator expression the list of its items. [open_]: t is still to be
   inferred from the argument. *)
and iterable_arg fs ~whole ?(open_ = false) ?recv t (a : A.expr) =
  let a = enum_as_list fs a in
  let a = match a.desc with
    | A.Call ({ desc = A.Name "range"; _ }, _, []) when builtin_name fs "range" ->
      let v = A.mk (A.Name Hidden.elt) a.loc in
      { a with desc = A.ListComp (v, [ { A.target = v; iter = a; ifs = [] } ]) }
    | A.GeneratorExp _ when whole -> genexp_as_list a
    | A.GeneratorExp _ -> error a.loc "a generator expression here is not supported yet: write a list comprehension"
    | A.Tuple (_ :: _ as xs) when not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) xs) ->
      { a with desc = A.List xs }
    | A.Tuple [] -> { a with desc = A.List [] }
    | _ -> a in
  let x = if open_ then check_expr fs a else check_expr fs ~expected:(TList t) a in
  match x.ty with
  | TOptional (TIter _) when Stdmods.in_std_module () -> x   (* passed on as it was taken *)
  | TNone | TOptional _ -> error a.loc "expected an Iterable, got %s" (ty_name x.ty)
  | TIter _ | TGen _ -> x   (* itself: iter(it) is it *)
  | TDict _ -> fst (iter_source fs (dict_keys_view x))
  | TTuple (u :: us) when List.for_all (equal_ty u) us && fixed_tuple_read x ->
    fst (iter_source fs (mk (ListLit (List.mapi (fun i _ -> tuple_item a.loc x i) (u :: us))) (TList u) a.loc))
  | _ -> iter_for fs recv x

(* The iterator of [x] given to a method of [recv]: where both are of one class with an
   _iter_of(self, other), what that gives (d.extend(d) takes the items d had, as CPython's) *)
and iter_for fs recv (x : expr) =
  match recv with
  | Some ({ ty = TClass c; e = (Local _ | Self | Field ({ e = Local _ | Self; _ }, _, _)); _ } as b)
    when equal_ty b.ty x.ty && Dunders.trusted c && find_method c "_iter_of" <> None ->
    dunder_of fs x.loc b c "_iter_of" [ (x.loc, x) ] ~order:[ 0; 1 ]
  | _ -> fst (iter_source fs x)

(* a literal spread out (f( *(a, b)), f( *[a, b])) is its items given one by one *)
and spread_literals (args : A.expr list) =
  List.concat_map (fun (a : A.expr) ->
      match a.desc with
      | A.Starred { desc = A.Tuple xs | A.List xs; _ } when not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) xs) -> xs
      | _ -> [ a ]) args

(* The value of *args: the tuple[T, ...] of the items; a tuple[T, ...] t spread alone is t itself,
   as in CPython (a tuple is never changed) *)
and pack_args ty loc (items : (expr * bool) list) =
  match items with
  | [ (x, true) ] when equal_ty x.ty ty -> x
  | _ ->
    if List.exists (fun ((x : expr), spread) -> spread && match x.ty with TList _ -> true | _ -> false) items then Hold.any_spread := true;
    mk (Pack items) ty loc

(* Whether a call spreads a value whose items are known when it runs: f( *xs), f( **kw) *)
and spreads_args (args : A.expr list) (kws : A.keyword list) =
  List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args
  || List.exists (fun (k : A.keyword) -> k.arg = None) kws

(* Whether dynamic code calls [f] with spread arguments as a value: not super().m, print() (its
   own form takes them) or a name of typing's *)
and dyn_spreadable fs (f : A.expr) =
  match f.desc with
  | A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, _, _); _ }, _) -> false
  | A.Name n when lookup_local fs n = None && not (Hashtbl.mem fs.local_names n) -> (
    match global_of fs n with
    | Some (GTyping _) -> false
    | Some (GFunc fn) -> fn.fast.type_params = [] && not (Hashtbl.mem overloads (func_key fn))
    | Some (GClass c) -> not (subclass c Exceptions.base_exc)
    | None -> not (List.mem n [ "print"; "super"; "isinstance"; "issubclass"; "type"; "range"; "len" ])
    | _ -> true)
  | _ -> true

(* A list, tuple, set or call's arguments of dynamic code with `*x` among the items: the
   built-in [name] told which are spread (list*01: the second) *)
and dyn_items fs name loc (elts : A.expr list) =
  dyn_spread name "list" loc (List.map (fun (x : A.expr) ->
      let e = match x.desc with A.Starred s -> s | _ -> x in
      ((match x.desc with A.Starred _ -> true | _ -> false), [ e ], fun () ->
          let v = as_bound (check_expr fs ~expected:TAny e) in
          match v.ty with
          | TTupleOf t when t <> TAny -> error e.loc "a %s spread in dynamic code is not supported yet" (ty_name v.ty)
          | _ -> [ v ])) elts)

(* The built-in [name] of items, each whether it is spread, its expressions and their check. One
   that is spread is read before a later item runs code, which may change it: the items up to it
   are then a container of their own (of the built-in [part]), spread in their place *)
and dyn_spread name part loc (items : (bool * A.expr list * (unit -> expr list)) list) =
  let made name items =
    dyn (Printf.sprintf "builtin:%s*%s" name (String.concat "" (List.map (fun (s, _) -> if s then "1" else "0") items)))
      TAny loc (List.concat_map snd items) in
  let runs (_, es, _) = List.exists (fun (e : A.expr) -> match e.desc with A.Name _ | A.Constant _ -> false | _ -> true) es in
  let rec go before = function
    | [] -> made name (List.rev before)
    | (spread, _, check) :: rest ->
      let before = (spread, check ()) :: before in
      if spread && List.exists runs rest then go [ (true, [ made part (List.rev before) ]) ] rest else go before rest in
  go [] items

(* A dict display with `**d` among its items, or a call's keyword arguments ([name] "kwargs",
   where a name given twice is CPython's TypeError): an item is a key and a value (0) or a
   mapping (1) *)
and dyn_dict_items fs name loc (items : (A.expr option * A.expr) list) =
  let any e = as_bound (check_expr fs ~expected:TAny e) in
  dyn_spread name name loc (List.map (fun (k, v) ->
      let es = Option.to_list k @ [ v ] in
      (k = None, es, fun () -> List.map any es)) items)

(* A call of dynamic code with spread arguments: its positional arguments as a list and its
   keyword arguments as a dict, bound when it runs ("callmethod:m/*", "call:/*") *)
and dyn_spread_call fs loc (f : A.expr) (args : A.expr list) (kws : A.keyword list) =
  let pos () = dyn_items fs "list" loc args in
  let named () = dyn_dict_items fs "kwargs" loc (List.map (fun (k : A.keyword) ->
      (Option.map (fun n -> A.mk (A.Constant (A.Str n)) k.kloc) k.arg, k.value)) kws) in
  match f.desc with
  | A.Name n when builtin_name fs n -> (
    let p = pos () in
    dyn ("builtin:" ^ n ^ "/*") TAny loc [ p; named () ])
  | A.Attribute ({ desc = A.Name m; _ }, _)
    when lookup_local fs m = None && (match global_of fs m with Some (GModule _ | GClass _ | GEnum _) -> true | _ -> false) ->
    let c = check_expr fs f in
    let p = pos () in
    dyn "call:/*" TAny loc [ c; p; named () ]
  | A.Attribute (base, attr) ->
    let b = as_bound (check_any fs base) in
    let p = pos () in
    dyn ("callmethod:" ^ attr ^ "/*") TAny loc [ b; p; named () ]
  | _ ->
    let c = as_bound (check_any fs f) in
    let p = pos () in
    dyn "call:/*" TAny loc [ c; p; named () ]

and simple_args fs loc name (args : A.expr list) (kws : A.keyword list) k =
  if kws <> [] then error loc "%s takes no keyword arguments" name;
  if List.length args <> k then error loc "%s takes %d argument(s)" name k;
  let xs = List.map (fun a -> as_bound (check_any fs a)) args in
  List.iter (fun x -> no_any x (Printf.sprintf "passing it to %s()" name)) xs;
  (* an IntEnum or StrEnum member as an int or a str where these builtins take one *)
  (* (not a Flag value's len(): its bits) *)
  let as_value (x : expr) = match x.ty with TEnum en when name = "len" && is_flag en -> x | _ -> enum_as_value x in
  if List.mem name [ "len"; "int"; "float"; "abs"; "bool"; "ord"; "chr" ] then List.map as_value xs else xs

(* The function of the module re a call's [f] names *)
and re_function fs (f : A.expr) =
  match f.desc with
  | A.Name n when lookup_local fs n = None && not (Hashtbl.mem fs.local_names n) -> (
    match global_of fs n with
    | Some (GFunc fn) when fn.fmod = "re" && Stdmods.is_std_module fn.fmod -> Some fn.name
    | _ -> None)
  | _ -> None

(* typeshed's overloads of Match.group(): the whole match, group() and group(0), is no `T | Any`;
   several groups at once are a tuple. The method of Match that gives each. *)
and match_group (b : expr) attr (args : A.expr list) (kws : A.keyword list) =
  match b.ty, attr with
  | TClass c, "group" when kws = [] && (generic_of c).cname = "Match" && (generic_of c).cmod = "re" && Stdmods.is_std_module c.cmod -> (
    match args with
    | [] | [ { desc = A.Constant (A.Int "0"); _ } ] -> Some ("_whole", [])
    | _ :: _ :: _ -> Some ("_several", args)
    | _ -> None)
  | _ -> None

(* od.pop(key, None) of an OrderedDict whose values may not be None: its key. The value or None is
   what _taken(key) holds (its own pop() takes a V; a dict's pop is container_method_call's) *)
and ordered_pop (b : expr) attr (args : A.expr list) (kws : A.keyword list) =
  match b.ty, attr, args with
  | TClass c, "pop", [ k; { desc = A.Constant A.None_; _ } ]
    when kws = [] && (generic_of c).cname = "OrderedDict" && (generic_of c).cmod = "collections" && Stdmods.is_std_module c.cmod -> (
    match find_method c "_dict" with
    | Some m -> (match member_ty c m.msig.ret with TDict (_, v) when not (takes_none v) -> Some k | _ -> None)
    | None -> None)
  | _ -> None

(* The one value a name is bound to where the program reads it: a local's of this function, or a
   module variable's *)
and name_value fs n =
  let top = match !top_scope with Some t -> t == fs | None -> false in
  if List.mem n fs.param_names then None   (* bound by the call too *)
  else if Hashtbl.mem fs.local_names n && not top then Re_groups.single_value fs.body_ast n
  else if lookup_local fs n <> None && not top then None
  else Re_groups.single_value !W.module_body n

(* The groups of the pattern [p] gives re's functions (Re_groups), a literal or a name bound to one,
   or to re.compile() of one; None where nothing says *)
and pattern_groups fs ~flags (p : A.expr) =
  match p.desc with
  | A.Constant (A.Str s | A.Bytes s) -> Re_groups.count ~flags s
  | A.Name n -> Option.bind (name_value fs n) (fun (v : A.expr) -> match v.desc with
      | A.Name _ -> None
      | _ -> pattern_groups fs ~flags v)
  | A.Call (f, a :: more, kws) when re_function fs f = Some "compile" ->
    pattern_groups fs ~flags:(flags || more <> [] || kws <> []) a
  | _ -> None

(* The method of Pattern that gives findall()'s or split()'s result ([attr]) of its own type for a
   pattern of that many groups *)
and typed_find attr = function
  | Some (0 | 1) when attr = "findall" -> Some "_findall_texts"
  | Some _ when attr = "findall" -> Some "_findall_groups"
  | Some 0 when attr = "split" -> Some "_split_texts"
  | _ -> None

(* re.findall(p, s), re.split(p, s) of a pattern whose groups are known: p compiled, then that
   method called *)
and re_find fs name (args : A.expr list) (kws : A.keyword list) : (A.expr * A.expr list * A.keyword list) option =
  let kw n = List.find_opt (fun (k : A.keyword) -> k.arg = Some n) kws in
  let plain = List.for_all (fun (a : A.expr) -> match a.desc with A.Starred _ -> false | _ -> true) args
              && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws in
  let at = if name = "split" then 3 else 2 in   (* the place of flags *)
  match args with
  | p :: rest when plain && List.length args <= at + 1 -> (
    let flags = match List.nth_opt args at, kw "flags" with Some f, _ -> [ f ] | None, Some k -> [ k.value ] | None, None -> [] in
    match typed_find name (pattern_groups fs ~flags:(flags <> []) p) with
    | None -> None
    | Some meth ->
      let compile = Names.hidden "re_compile" in
      (match Option.bind (Hashtbl.find_opt pctx.module_globals "re") (fun g -> Hashtbl.find_opt g "compile") with
       | Some g ->
         Hashtbl.replace fs.menv.globals compile g;
         let made = A.mk (A.Call (A.mk (A.Name compile) p.loc, p :: flags, [])) p.loc in
         Some (A.mk (A.Attribute (made, meth)) p.loc, List.filteri (fun i _ -> i < at - 1) rest,
               List.filter (fun (k : A.keyword) -> k.arg <> Some "flags") kws)
       | None -> None))
  | _ -> None

and check_call fs ?expected loc (f : A.expr) args kws : expr =
  Crossing.ask fs (Call (loc, f, args, kws, expected)) (fun () -> check_any_call fs ?expected loc f args kws)

and check_any_call fs ?expected loc (f : A.expr) args kws : expr =
  if dynamic_now () then mark_used_up f args;
  match f.desc with
  (* a Thread's target and args= (Syntax.Threads) *)
  | A.Name n when String.starts_with ~prefix:"$thread_call" n ->
    (try check_call_ fs ?expected loc f args kws
     with Syntax.Diag.Error (l, m) when String.starts_with ~prefix:"expected Callable[" m ->
       error l "%s (the arguments in args= are those of target=, each with its type; for one that is left to its default, target=lambda: f(...))" m)
  | _ when expected = Some (TList TAny) -> check_call_ fs ?expected loc f args kws   (* xs: list[Any] = re.findall(...) *)
  | A.Name _ when (match re_function fs f with Some (("findall" | "split") as n) -> re_find fs n args kws <> None | _ -> false) ->
    let f, args, kws = Option.get (re_find fs (Option.get (re_function fs f)) args kws) in
    check_call_ fs ?expected loc f args kws
  | A.Attribute (p, (("findall" | "split") as n))
    when (match p.desc with A.Name _ | A.Call _ -> true | _ -> false)
         && Hashtbl.mem pctx.module_globals "re" && typed_find n (compiled_groups fs p) <> None ->
    check_call_ fs ?expected loc { f with desc = A.Attribute (p, Option.get (typed_find n (compiled_groups fs p))) } args kws
  | _ -> check_call_ fs ?expected loc f args kws

(* ... of a Pattern: re.compile() of a literal, or a name bound to one *)
and compiled_groups fs (p : A.expr) =
  let made (v : A.expr) = match v.desc with
    | A.Call (f, _ :: _, _) when re_function fs f = Some "compile" -> pattern_groups fs ~flags:false v
    | _ -> None in
  match p.desc with
  | A.Name n -> Option.bind (name_value fs n) made
  | _ -> made p

and check_call_ fs ?expected loc (f : A.expr) args kws : expr =
  match f.desc with
  | A.Name n when class_name fs n -> cls_call fs loc args kws
  (* a built-in the checker calls itself, whatever the program's names are *)
  | A.Name n when Hidden.builtin_named n <> None ->
    let n = Option.get (Hidden.builtin_named n) in
    (match List.assoc_opt n Exceptions.classes with
     | Some c -> builtin_exception fs loc c args kws
     | None -> call_builtin_fn fs loc n args kws)
  | _ when dynamic_now () && spreads_args (spread_literals args) kws && dyn_spreadable fs f -> dyn_spread_call fs loc f (spread_literals args) kws
  | _ when dynamic_now () && spreads_args args [] && not (spreads_args (spread_literals args) []) -> check_call fs ?expected loc f (spread_literals args) kws
  | A.Name n when (match lookup_local fs n with Some v -> local_func fs v <> None | None -> false) ->
    call_local_func fs loc f (Option.get (lookup_local fs n)) args kws
  | A.Subscript ({ desc = A.Name n; _ }, _)
    when (match global_of fs n with Some (GClass c) -> maker c <> None | _ -> false) ->
    let g = match global_of fs n with Some (GClass c) -> c | _ -> assert false in
    let t = ann_ty fs.menv f in
    let x = overload_call ~name:n fs loc (Option.get (maker g)) args kws in
    if not (equal_ty x.ty t) then error loc "a call with these arguments does not make the type written: another %s" n;
    x
  | A.Subscript ({ desc = A.Name n; _ }, _)
    when (match global_of fs n with Some (GClass c) -> c.tparams <> [] | _ -> false) -> (
    (* Box[int](x): the instance named *)
    match ann_ty fs.menv f with
    | TClass i -> construct fs loc i args kws
    | _ -> assert false)
  | A.Name n when (match lookup_local fs n with Some { vty = TFunc _; _ } -> true | _ -> false) ->
    call_value fs loc (check_expr fs f) args kws
  | A.Name n when global_of fs n = Some (GTyping n) && (fixed_of_name n <> None || wrap_of_name n <> None) -> (
    match (args, kws) with
    | [ { desc = A.Constant (A.Int s); _ } ], [] when (fixed_of_name n = Some U64 || wrap_of_name n = Some U64)
                                                    && Int64.of_string_opt s = None
                                                    && (Int64.of_string_opt ("0u" ^ s) <> None || not !Syntax.Int_mode.bigint) ->
      (* u64(0xFFFF_FFFF_FFFF_FFFF): a literal above 2**63 - 1, up to 2**64 - 1, held in its bits *)
      (match Int64.of_string_opt ("0u" ^ s) with
       | Some v -> mk (Int v) (TFixed U64) loc
       | None -> error loc "integer literal beyond 64 bits")
    | [ { desc = A.Constant (A.Int s); _ } ], [] when wide_literal s && fixed_name_is_int n -> fixed_literal loc n (Int64.of_string s)
    | [ { desc = A.UnaryOp (A.USub, { desc = A.Constant (A.Int s); _ }); _ } ], [] when wide_literal s && fixed_name_is_int n ->
      fixed_literal loc n (Int64.neg (Int64.of_string s))
    | _ ->
      let x = match simple_args fs loc n args kws 1 with [ x ] -> x | _ -> assert false in
      fixed_cast loc n x)
  | A.Name n when (match global_of fs n with
      | Some (GTyping ("replace" | "astuple" | "asdict" | "fields" | "field" | "InitVar" | "KW_ONLY" | "ClassVar")) -> true
      | _ -> false) -> dataclass_fn fs loc n args kws
  | A.Name n when global_of fs n = Some (GTyping "assert_never") -> assert_never fs loc args kws
  (* assert_type(x, T): x (whether it is a T is a type checker's question) *)
  | A.Name n when global_of fs n = Some (GTyping "assert_type") ->
    (match args, kws with
     | [ x; _ ], [] -> check_expr fs x
     | _ -> error loc "assert_type() takes a value and a type")
  | A.Name n when global_of fs n = Some (GTyping "cast") -> typing_cast fs loc args kws
  | A.Name n when global_of fs n = Some (GTyping "get_type_hints") -> get_type_hints fs loc args kws
  | A.Name n when global_of fs n = Some (GTyping "InterpreterPoolExecutor") -> executor_new fs loc args kws
  | A.Name n when global_of fs n = Some (GTyping "array") -> array_new fs loc args kws
  | A.Name n when global_of fs n = Some (GTyping "Future") ->
    error loc "Future() is not supported: a Future comes from InterpreterPoolExecutor.submit()"
  | A.Name n when global_of fs n = Some (GTyping "narrow") -> snakehead_narrow fs loc args kws
  | A.Name n when global_of fs n = Some (GTyping "third_party_notices") ->
    (* the text of THIRD-PARTY-NOTICES.txt, with what the hosts added (runtime/src/notices.cpp) *)
    call_builtin ThirdPartyNotices TStr loc (simple_args fs loc n args kws 0)
  | A.Name n when lookup_local fs n = None && not (Hashtbl.mem fs.local_names n) && forward_ref fs loc n ->
    (* a local function of an enclosing function, defined after this closure (Check.forward_ref) *)
    check_call fs ?expected loc f args kws
  | A.Name n when builtin_name fs n -> call_builtin_fn fs loc n args kws
  | A.Name n when lookup_local fs n = None && not (Hashtbl.mem fs.local_names n)
                 && (match global_of fs n with Some (GVar { vty = TFunc _; _ }) -> true | _ -> false) ->
    (* a module variable holding a function *)
    call_value fs loc (check_expr fs f) args kws
  | A.Name n when lookup_local fs n = None && not (Hashtbl.mem fs.local_names n)
                 && (match global_of fs n with Some (GVar { vty = TAny | TClass _ | TOptional (TClass _) | TUnion _; _ }) -> false | _ -> true) -> call_global fs ?expected loc n args kws
  | A.Attribute (base, attr) -> call_attribute fs loc f base attr args kws
  | _ -> (
    let c = settle (Raises "'NoneType' object is not callable") (check_expr fs f) in
    match c.ty with
    | TFunc _ -> call_value fs loc c args kws
    | TAny when dynamic_now () -> call_of_any fs loc c args kws
    | TClass k when dynamic_now () && find_method k "__call__" <> None -> call_of_any fs loc (to_any loc c) args kws   (* itemgetter(1)(xs) *)
    | TAny -> any_use loc "calling it"
    | TClass k when find_method k "__call__" <> None -> object_method_call fs loc f c k "__call__" args kws
    | TUnion ts when List.for_all (function TFunc _ -> true | TClass k -> find_method k "__call__" <> None | _ -> false) (union_left c ts) ->
      of_each_member fs loc c ts (union_left c ts) (fun x ->
          match x.ty with
          | TClass k -> object_method_call fs loc f x k "__call__" args kws
          | _ -> call_value fs loc x args kws)
    | TOptional (TClass _ | TFunc _) -> error loc "this value may be None: test `is not None` first"
    (* type(self)(...) in a method that names Self: as cls(...), so that a class of a module checked
       later is made too *)
    | TType (TClass k) when Decl.type_self f && fctx.self_type && fctx.binding = Instance && fs.outer = None
                            && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws
                            && (Decl.makes_itself k || find_method k (Decl.maker_name k (List.length args) (List.filter_map (fun (k : A.keyword) -> k.arg) kws)) <> None) ->
      cls_call ~recv:(check_expr fs (A.mk (A.Name "self") loc)) fs loc args kws
    | TType (TClass k) -> type_call fs loc c k args kws
    | TType t -> error loc "calling a type[%s] is not supported yet (a type[C] of a class C is)" (ty_name t)
    | t when !Implicit.active && Implicit.is_placeholder t -> placeholder_call fs loc c args kws
    | _ -> error loc "this call is not supported")

(* A call of an Any [c] in dynamic code *)
and call_of_any fs loc (c : expr) args kws =
  if List.exists (fun (k : A.keyword) -> k.arg = None) kws then error loc "** in a call of an Any is not supported yet";
  (* keyword arguments: their names after a "/", their values after the positional ones *)
  let spec = if kws = [] then "call" else "call:/" ^ String.concat "," (List.map (fun (k : A.keyword) -> Option.get k.arg) kws) in
  dyn spec TAny loc (c :: List.map (fun a -> as_bound (check_expr fs a)) args
                     @ List.map (fun (k : A.keyword) -> as_bound (check_expr fs k.value)) kws)

(* typing.cast(T, x) (SPEC.md 3.4): accepted only where the compiler proves it, that is where x's
   type (after narrowing) is a subtype of T by the class and union rules alone, so that the
   value's representation does not change. It then compiles to what assigning x to a T does.
   CPython's cast checks nothing: an unchecked one would read the value as another type, a
   checked one would raise where CPython does not. *)
and typing_cast fs loc args kws =
  if kws <> [] then error loc "cast() takes no keyword arguments";
  let t, a = match args with [ t; a ] -> (t, a) | _ -> error loc "cast() takes a type and a value" in
  let target = ann_ty fs.menv t in
  let x = check_expr fs a in
  let src = x.ty in
  let narrow = "narrow it instead: isinstance(), or snakehead.types.narrow(T, x), which raises TypeError where it is not one" in
  if (match src with TAny -> true | _ -> false) then error a.loc "cast() of an Any is not supported (it would not be checked): %s" narrow;
  if (match target with TAny -> true | _ -> false) then error t.A.loc "cast() to Any is not supported: annotate the variable as Any instead";
  if equal_ty src target then
    error loc "redundant cast to %s: the value is one already (mypy --strict rejects it too: warn_redundant_casts)" (ty_name target);
  let member u ts = List.exists (equal_ty u) ts in
  let rec proven src dst =
    equal_ty src dst
    || match (src, dst) with
    | TLiteral (b, _), _ -> proven b dst
    | TClass c, TClass d | (TClass c | TOptional (TClass c)), TOptional (TClass d) -> (not (is_protocol d)) && subclass c d
    | TNone, TOptional _ -> true
    | TUnion us, TUnion ts -> List.for_all (fun u -> member u ts) us
    | TOptional u, TUnion ts -> member u ts && member TNone ts
    | _, TUnion ts -> member src ts
    | _ -> false in
  (match (src, target) with
   | TInt, TFloat -> error loc "cast(float, x) of an int: CPython keeps the int, which prints as one; write float(x)"
   | TBool, TInt -> error loc "cast(int, x) of a bool: CPython keeps the bool, which prints as True or False; write int(x)"
   | _ when proven src target -> ()
   | _ ->
     error loc "cast(%s, x) of a %s: a cast is accepted only where the value is one already (CPython's cast checks nothing); %s"
       (ty_name target) (ty_name src) narrow);
  let x = expect_ty loc ~target x in
  { x with ty = target }

(* snakehead.narrow(T, x) (SPEC.md 3.4): x as a T, or TypeError("expected T, got U"), the same
   under CPython (the support package) and compiled. T is one class isinstance takes; the result
   is what isinstance(x, T) narrows x to. *)
and snakehead_narrow fs loc args kws =
  if kws <> [] then error loc "narrow() takes no keyword arguments";
  let t, a = match args with [ t; a ] -> (t, a) | _ -> error loc "narrow() takes a class and a value" in
  let n = match t.A.desc with
    | A.Name n -> n
    | _ -> error t.A.loc "narrow() takes one class by its name (not a union, a tuple of classes or a subscripted type)" in
  let x = check_expr fs a in
  (* an Any narrowed already: its box *)
  let x = match x.e with Call (Builtin { bk = AnyGet _; _ }, [ y ], _) -> y | _ -> x in
  let cls = match global_of fs n with
    | Some (GClass c) ->
      if is_protocol c then error t.A.loc "narrow() with a Protocol is not supported: isinstance() could not test it";
      if is_typeddict c then error t.A.loc "narrow() with a TypedDict is not supported: it is a dict at run time";
      if c.tparams <> [] then error t.A.loc "narrow() with the generic class %s is not supported" c.cname;
      Some c
    | Some (GEnum _) -> error t.A.loc "narrow() with an Enum is not supported yet"
    | Some _ -> error t.A.loc "narrow() takes a class: %s is not one" n
    | None -> None in
  let builtin = match cls with None when builtin_name fs n -> Some n | _ -> None in
  let always ty = error loc "narrow(%s, x) of a %s always raises TypeError (it is never one)" n (ty_name ty) in
  let narrowed nt = call_builtin (Narrow nt) nt loc [ x ] in
  (* a class related to the target either way: x may hold a T *)
  let related c d = let c = unself c in subclass c d || subclass d c in
  let unsupported m = error a.loc "narrow() of a %s with %s is not supported yet (its %s member)" (ty_name x.ty) n (ty_name m) in
  match x.ty with
  | TAny ->
    let nt = match (builtin, cls) with
      | Some "int", _ -> TInt | Some "float", _ -> TFloat | Some "bool", _ -> TBool | Some "str", _ -> TStr
      | Some "list", _ -> TList TAny | Some "dict", _ -> TDict (TStr, TAny)
      | Some "bytes", _ -> TBytes | Some "bytearray", _ -> TByteArray | Some "tuple", _ -> TTupleOf TAny
      | _, Some c -> (
        match unboxable (TClass c) with
        | Some why -> error t.A.loc "narrow() of an Any with %s: %s" n why
        | None -> TClass c)
      | _ -> error t.A.loc "narrow() of an Any takes int, float, bool, str, bytes, bytearray, list, dict, tuple or a class here" in
    narrowed nt
  | (TClass c | TOptional (TClass c)) when not c.value && not (is_protocol c) && not (is_typeddict c) -> (
    let optional = match x.ty with TOptional _ -> true | _ -> false in
    match cls with
    | Some d when subclass c d && not optional -> expect_ty loc ~target:(TClass d) x   (* always one *)
    | Some d when related c d -> narrowed (TClass d)   (* a subclass, or None tested *)
    | Some _ -> always x.ty
    | None -> error t.A.loc "narrow() of a %s takes a class" (ty_name x.ty))
  | TUnion ts -> (
    (* the members x may hold a T as: the same built-in type, or a class related to T's *)
    let matches (m : ty) =
      match (builtin, cls, m) with
      | Some "int", _, TInt | Some "float", _, TFloat | Some "bool", _, TBool | Some "str", _, TStr
      | Some "bytes", _, TBytes | Some "bytearray", _, TByteArray -> true
      | Some "list", _, TList _ | Some "dict", _, TDict _ | Some "set", _, TSet _ | Some "tuple", _, TTuple _ -> true
      | _, Some d, TClass c -> related c d
      | _ -> false in
    match List.filter matches ts with
    | [ m ] ->
      List.iter (fun m' ->
          match m' with
          | TInt | TFloat | TBool | TStr | TNone | TClass _ -> ()
          | _ -> unsupported m') ts;
      (match (m, cls) with
       | TClass c, Some d ->
         may_be_hidden ~what:"narrow()" t.A.loc ts c;
         narrowed (TClass d)
       | _ -> narrowed m)
    | [] -> always x.ty
    | m :: _ -> error a.loc "narrow() of a %s with %s, which several of its members may hold (%s ...), is not supported yet" (ty_name x.ty) n (ty_name m))
  | TOptional m -> (
    (* list[int] | None and the like: the member's type is not one isinstance names *)
    match (builtin, m) with
    | (Some "list", TList _ | Some "dict", TDict _ | Some "set", TSet _ | Some "str", TStr | Some "bytes", TBytes | Some "bytearray", TByteArray) -> unsupported m
    | _ -> always x.ty)
  | TBool when builtin = Some "int" ->
    (* a bool is an int (mypy types the result int): the int it is, 1 or 0, which prints as one *)
    Syntax.Diag.warn Syntax.Diag.Diff loc ~hint:"narrow to bool, or write `1 if x else 0`"
      "narrow(int, x) of a bool gives an int, which prints as 1 or 0 where CPython keeps the bool (True or False)";
    mk (IfExp (x, mk (Int 1L) TInt loc, mk (Int 0L) TInt loc)) TInt loc
  | ty ->
    let same = match (builtin, ty) with
      | Some "int", TInt | Some "float", TFloat | Some "bool", TBool | Some "str", TStr
      | Some "bytes", TBytes | Some "bytearray", TByteArray | Some "list", TList _
      | Some "dict", TDict _ | Some "set", TSet _ | Some "tuple", (TTuple _ | TTupleOf _) -> true
      | _ -> false in
    if same then x else always ty

(* assert_never(x) where x has no value left (every value of its Literal or Enum, or every type it may be of, was tested
   before): a statement that cannot run, an AssertionError if it did. *)
and assert_never fs loc args kws =
  if kws <> [] then error loc "assert_never() takes no keyword arguments";
  let x = match args with [ a ] -> check_expr fs a | _ -> error loc "assert_never() takes one argument" in
  (match (unwiden x).ty with
   | TLiteral (_, []) -> ()
   | _ when is_exhausted fs x -> ()
   | t -> error x.loc "assert_never() of a value that may still be %s (it must have no value left: test each one before)" (ty_name t));
  call_builtin AssertFail TNone loc [ mk (Str "Expected code to be unreachable") TStr loc ]

(* A call of nested function [v] with default values, by its name: its parameters are known. *)
and call_local_func fs loc (f : A.expr) (v : var) args kws =
  (* a default computed when the def ran is read from the local holding it (captured by a
     closure making the call, as any outer local) *)
  let params = List.map (fun p ->
      match p.pdefault with
      | Some { e = Local hv; _ } when Hashtbl.mem default_locals hv.vid ->
        ignore (lookup_local fs hv.vname);
        { p with pdefault = Some (mk (Local hv) hv.vty loc) }
      | _ -> p) (Option.get (local_func fs v)) in
  let xs, order = bind_args fs loc params args kws in
  (* the arguments given, in the order they are written (the defaults are filled in after) *)
  let given = List.filter (fun i -> match (List.nth params i).pdefault with Some d -> List.nth xs i != d | None -> true) order in
  mk (CallValue (local_expr fs v f.loc, xs, given)) (match v.vty with TFunc (_, r) -> r | _ -> assert false) loc

(* A function of dataclasses ([n]): replace(obj, x=...), astuple(obj), and asdict(obj) of a
   dataclass whose fields are all of one type; fields() and the others are rejected. *)
and dataclass_fn fs loc n (args : A.expr list) (kws : A.keyword list) =
  let the_object ?(held = false) () =
    match args with
    | a :: _ -> (
      let x = as_bound (check_any fs a) in
      match x.ty with
      | TClass c when c.dataclass && c.ckind = CKPlain ->
        (* read field by field: the object must be one that reading does not change *)
        (match x.e with
         | Local _ | Self -> ()
         | _ when held -> ()
         | _ -> error a.loc "%s() of an expression other than a variable is not supported yet: assign it to a variable first" n);
        Closed_world.check (n ^ ":" ^ c.cmod ^ "." ^ c.cname) (fun () ->
            if (generic_of c).subclasses <> [] then
              error a.loc "%s() of a %s, a class with subclasses, is not supported yet (CPython takes the fields of the object's own class)" n c.cname);
        (x, c)
      | t -> error a.loc "%s() takes a dataclass instance, not a %s" n (ty_name t))
    | [] -> error loc "%s() takes a dataclass instance" n in
  let read (o : expr) (c : cls) (f : field) =
    let f = Option.value (find_field c f.fname) ~default:f in
    mk (Field (o, c, f)) (member_ty c f.fty) o.loc in
  match n with
  | "field" -> error loc "field() is supported only as the default of a dataclass field"
  | "fields" -> dc_fields_call fs loc args kws
  | "InitVar" | "KW_ONLY" | "ClassVar" -> error loc "%s is supported only in a class body's annotations" n
  | "replace" ->
    if List.length args <> 1 then error loc "replace() takes the object and keyword arguments: replace(obj, x=1)";
    let x, c = the_object ~held:true () in
    (* (the object first, once, then the changes; its fields read last) *)
    let always =
      let runs (e : A.expr) = match e.desc with A.Constant _ | A.Name _ -> false | _ -> true in
      let calls (e : A.expr) = match e.desc with A.Call _ | A.NamedExpr _ | A.Await _ | A.Yield _ | A.YieldFrom _ -> true | _ -> false in
      (* a change that may give the variable another object (global, nonlocal, :=) *)
      List.exists (fun (k : A.keyword) -> W.exists_expr calls k.value) kws
      || (match x.e with
          | Local v -> (module_var fs v || v.boxed) && List.exists (fun (k : A.keyword) -> runs k.value) kws
          | _ -> false) in
    bind_first ~always fs "replaced" loc x @@ fun x ->
    let params = ctor_params c in
    let slots = Array.make (List.length params) None and order = ref [] in
    (* the changes in source order, then the fields not changed, read from the object *)
    List.iter (fun (k : A.keyword) ->
        match k.arg with
        | None -> error k.kloc "** arguments are not supported"
        | Some a -> (
          match List.find_index (fun p -> p.pname = a) params with
          | Some i ->
            if slots.(i) <> None then error k.kloc "argument %s given twice" a;
            let p = List.nth params i in
            slots.(i) <- Some (expect_ty k.value.loc ~target:p.pty (check_expr fs ~expected:p.pty k.value));
            order := i :: !order
          | None ->
            if find_field c a <> None then error k.kloc "field %s is declared with init=False, it cannot be specified with replace()" a
            else error k.kloc "%s has no field %s" c.cname a)) kws;
    let xs = List.mapi (fun i p ->
        match slots.(i) with
        | Some v -> v
        | None -> (
          order := i :: !order;
          match List.find_opt (fun f -> f.fname = p.pname) (generic_of c).dfields with
          | Some f when not f.fopts.finitvar -> read x c f
          | _ -> (
            match p.pdefault with
            | Some d when not (is_factory_default (Some d)) -> d
            | _ -> error loc "InitVar %s must be specified with replace()" p.pname))) params in
    mk (Call (Ctor (c, fresh_site ()), xs, List.rev !order)) (TClass c) loc
  | "astuple" ->
    if List.length args <> 1 || kws <> [] then error loc "astuple() takes one dataclass instance";
    let x, c = the_object () in
    (* a nested dataclass becomes a nested tuple; what astuple() would copy deeply (lists,
       dicts, other objects) is left out yet *)
    let rec tuple_of (o : expr) (c : cls) =
      let fields = dc_fields c in
      if fields = [] then error loc "astuple() of %s, which has no fields, is not supported yet" c.cname;
      let es = List.map (fun f ->
          let v = read o c f in
          match v.ty with
          | TInt | TFloat | TBool | TStr | TEnum _ -> v
          | TFixed _ -> widen v
          | TClass k when k.dataclass && (generic_of k).subclasses = [] ->
            Closed_world.check ("astuple_in:" ^ k.cmod ^ "." ^ k.cname) (fun () ->
                if (generic_of k).subclasses <> [] then
                  error loc "astuple() of %s: its field %s is a %s, a class with subclasses: not supported yet (CPython takes the fields of the object's own class)"
                    c.cname f.fname k.cname);
            tuple_of v k
          | t ->
            error loc "astuple() of %s: its field %s is a %s, which astuple() would copy deeply: not supported yet" c.cname f.fname (ty_name t)) fields in
      mk (TupleLit es) (TTuple (List.map (fun (e : expr) -> e.ty) es)) loc in
    tuple_of x c
  | "asdict" ->
    if List.length args <> 1 || kws <> [] then error loc "asdict() takes one dataclass instance";
    let x, c = the_object () in
    let fields = dc_fields c in
    let tys = List.sort_uniq compare (List.map (fun f -> ty_name (member_ty c f.fty)) fields) in
    let vt = match fields with
      | [] -> error loc "asdict() of %s, which has no fields, is not supported yet" c.cname
      | f :: _ -> member_ty c f.fty in
    if List.length tys <> 1 then
      error loc "asdict() of %s is not supported: its fields are of several types (%s), so the dict's values would be too; read the fields, or use astuple()"
        c.cname (String.concat ", " tys);
    (match vt with
     | TInt | TFloat | TBool | TStr | TEnum _ | TFixed _ -> ()
     | t -> error loc "asdict() of %s: its fields are of type %s, which asdict() would copy deeply: not supported yet" c.cname (ty_name t));
    let items = List.concat_map (fun f -> [ mk (Str f.fname) TStr loc; widen (read x c f) ]) fields in
    let vt = (List.nth items 1).ty in
    call_builtin_ DictLit (TDict (TStr, vt)) loc items (List.mapi (fun i _ -> i) items)
  | _ -> assert false

(* A value of a constrained type parameter of int and float, while a generic class's fields are
   found: an operator or builtin with it keeps a symbolic type there, and the body is
   checked once per combination. *)
and soft_number (x : expr) =
  match x.ty with
  | TVar n when !soft_ops
                && (match bound_of n with Some (TConstraints cs) -> List.for_all (fun c -> c = TInt || c = TFloat) cs | _ -> false) -> Some n
  | _ -> None

(* A call of a builtin function [n] (no local or global hides it): its handler. *)
and call_builtin_fn fs loc n args kws =
  let args = match n with
    | "list" | "tuple" | "set" | "frozenset" | "sorted" | "reversed" | "enumerate" | "zip" | "min" | "max" | "sum" | "any" | "all"
    | "iter" | "map" | "filter" -> List.map (enum_as_list fs) args
    | _ -> args in
  let count = List.length args in
  let uses = List.concat (List.mapi (fun k (a : A.expr) ->
      match none_argument n k count with Some text -> [ (a, Raises text) ] | None -> []) args) in
  settling uses (fun () -> call_builtin_fn_ fs loc n args kws)

and call_builtin_fn_ fs loc n args kws =
  let one () = match simple_args fs loc n args kws 1 with [ x ] -> x | _ -> assert false in
  let empty_literal = match args with
    | [ { desc = A.List [] | A.Tuple [] | A.Dict ([], []); _ } ] -> kws = []
    | [ { desc = A.Call ({ desc = A.Name (("list" | "set" | "dict" | "tuple") as c); _ }, [], []); _ } ] -> kws = [] && builtin_name fs c
    | _ -> false in
  (* sorted(), sum(), min() ... of dynamic code given an Any, a container of Anys or a tuple:
     the VM's built-in over Anys (its keyword arguments' names after a "/") *)
  let dyn_seq_builtin = match n with
    | "sorted" | "sum" | "min" | "max" | "enumerate" | "zip" | "list" | "tuple" | "any" | "all" | "reversed" | "iter"
    | "round" | "divmod" | "pow" | "hex" | "oct" | "bin" | "chr" | "ord" | "getattr" | "hasattr" | "setattr" | "dict"
    | "set" | "hash" | "id" | "map" | "filter" | "object" | "callable" | "frozenset" | "bytes" | "bytearray" | "str"
    (* the standard modules' own: an object like x with the values of its fields, and the names of
       those whose values a deep copy copies, a field made another's typed list or that list
       filled, and setattr() that a frozen dataclass takes too (stdlib/copy.py) *)
    | "__clone__" | "__fields__" | "__alias__" | "__fill__" | "__put__"
      when dynamic_now () && (Stdmods.in_std_module () || not (String.starts_with ~prefix:"__" n))
           && List.for_all (fun (a : A.expr) -> match a.desc with A.Starred _ -> false | _ -> true) args
           && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws ->
      (* a generator expression that the built-in consumes whole: a list comprehension (the
         values and their effects are the same, in the same order) *)
      let eager = List.mem n [ "sorted"; "sum"; "min"; "max"; "list"; "tuple"; "dict"; "set"; "frozenset" ] in
      let genexp = List.exists (fun (a : A.expr) -> match a.desc with A.GeneratorExp _ -> true | _ -> false) args in
      if genexp && not eager then None else
      let args = List.map (fun (a : A.expr) -> match a.desc with A.GeneratorExp _ -> genexp_as_list a | _ -> a) args in
      let xs = List.map (fun a -> as_bound (check_any fs a)) args in
      let ks = List.map (fun (k : A.keyword) -> (Option.get k.arg, as_bound (check_any fs k.value))) kws in
      let all = xs @ List.map snd ks in
      if genexp && not (dyn_boxable all) then error loc "%s() of a generator expression with these arguments is not supported in dynamic code yet" n;
      (* bytes(x) of typed values stays typed, as str(x) does; str(b, encoding) has no typed form *)
      let of_any = match n with
        | "bytes" | "bytearray" -> List.exists (fun (x : expr) -> match x.ty with TAny | TList TAny | TTupleOf TAny -> true | _ -> false) all
        | "str" -> List.length all > 1
        | _ -> true in
      if of_any && (all <> [] || List.mem n [ "list"; "tuple"; "dict"; "set"; "object"; "frozenset" ]) && dyn_boxable all then
        Some (dyn ("builtin:" ^ n ^ (if ks = [] then "" else "/" ^ String.concat "," (List.map fst ks))) TAny loc all)
      else None
    | _ -> None in
  (* of one Any of dynamic code: a dynamic operation *)
  let dyn_one = match (n, args, kws) with
    | ("int" | "float" | "abs"), [ a ], [] when not (dynamic_now ()) && Hashtbl.length dynamic_mods > 0
                                                 && (match a.desc with A.Starred _ -> false | _ -> of_dynamic_class (check_expr fs a)) ->
      Some (for_dynamic (fun () -> dyn n (match n with "int" -> TInt | "float" -> TFloat | _ -> TAny) loc [ check_expr fs a ]))
    | ("len" | "int" | "float" | "str" | "repr" | "abs" | "bool"), [ a ], [] when dynamic_now () && (match a.desc with A.Starred _ -> false | _ -> true) ->
      let x = as_bound (enum_class_value fs (check_any fs a)) in
      let x = if n = "str" || n = "repr" then boxed_anys x
        else match x.ty with TClass c when find_method c ("__" ^ n ^ "__") <> None && dyn_boxable [ x ] -> to_any loc x | _ -> x in
      (* of a typed value that ordinary code refuses: CPython's answer, or its TypeError, when it runs *)
      let refused = match (n, x.ty) with
        | "len", (TInt | TFloat | TBool | TNone | TFunc _ | TClass _) -> true
        | ("len" | "bool"), TTuple _ -> (match a.desc with A.Name _ | A.Attribute _ | A.Tuple _ -> false | _ -> true)
        | "bool", (TNone | TFunc _ | TClass _) -> true
        | ("int" | "float"), (TNone | TList _ | TTuple _ | TTupleOf _ | TDict _ | TFunc _ | TClass _) -> true
        | "abs", (TNone | TStr | TList _ | TTuple _ | TTupleOf _ | TDict _ | TFunc _ | TClass _) -> true
        | ("str" | "repr"), TFunc _ -> true
        | _ -> false in
      let x = if refused && dyn_boxable [ x ] then to_any loc x else x in
      if x.ty <> TAny then None
      else Some (match n with
        | "len" -> dyn "len" TInt loc [ x ]
        | "int" -> dyn "int" TInt loc [ x ]
        | "float" -> dyn "float" TFloat loc [ x ]
        | "str" -> dyn "str" TStr loc [ x ]
        | "repr" -> dyn "repr" TStr loc [ x ]
        | "bool" -> dyn "truth" TBool loc [ x ]
        | _ -> dyn "abs" TAny loc [ x ])
    | _ -> None in
  (* of a cdata (snakehead.ffi) *)
  let cdata = match args with
    | [ a ] when Cdata_check.any () && kws = [] && List.mem n [ "len"; "int"; "float"; "bool"; "list"; "bytes" ]
                 && (match a.desc with A.Starred _ | A.GeneratorExp _ | A.List _ | A.Constant _ -> false | _ -> true)
                 && not (iterator_arg fs a) ->
      Cdata_check.builtin loc n (check_expr fs a)
    | _ -> None in
  match n with
  | _ when cdata <> None -> Option.get cdata
  | _ when dyn_seq_builtin <> None -> Option.get dyn_seq_builtin
  | _ when dyn_one <> None -> Option.get dyn_one
  (* of an empty literal, whose element type nothing gives: CPython's answer *)
  | "any" when empty_literal -> mk (Bool false) TBool loc
  | "all" when empty_literal -> mk (Bool true) TBool loc
  | "len" when empty_literal -> mk (Int 0L) TInt loc
  | "sum" when empty_literal -> mk (Int 0L) TInt loc
  | "print" -> builtin_print fs loc args kws
  | "next" -> builtin_next fs loc args kws
  | "len" -> builtin_len fs loc args kws
  | "int" when List.length args <> 1 || kws <> [] -> int_base_call fs loc args kws
  | "int" -> (
    let x = one () in
    match special_result fs loc x [ "__int__"; "__index__" ] [] (Some TInt) with Some r -> r | None -> int_of loc x)
  | "float" -> (
    let x = one () in
    match special_result fs loc x [ "__float__" ] [] (Some TFloat) with
    | Some r -> r
    | None -> (match special_result fs loc x [ "__index__" ] [] (Some TInt) with Some r -> float_of loc r | None -> float_of loc x))
  | "abs" -> (
    let x = one () in
    match special_result fs loc x [ "__abs__" ] [] None with Some r -> r | None ->
    match soft_number x with
    | Some n -> soft_relaxed := true; mk (Call (Builtin { bk = Abs; info = info_of Abs (TVar n) }, [ x ], [ 0 ])) (TVar n) loc
    | None -> abs_of loc x)
  | "str" -> (
    let x = one () in
    match soft_number x with
    | Some _ -> soft_relaxed := true; mk (Call (Builtin { bk = StrOf; info = info_of StrOf TStr }, [ x ], [ 0 ])) TStr loc
    | None -> str_builtin loc x)
  | "repr" -> repr_of loc (one ())
  | "bool" -> (
    let x = one () in
    match (match x.ty with TClass _ when assigned_read fs x <> None && Dunders.truth x.ty = None -> whole x | _ -> x) with
    | { ty = TTuple ts; _ } as x when fixed_tuple_read x -> mk (Bool (ts <> [])) TBool loc   (* bool(()) is False *)
    | { ty = TTuple _; _ } as x when dyn_boxable [ x ] -> dyn "truth" TBool loc [ to_any loc x ]
    | { ty = TTuple _; _ } -> error loc "bool() of a tuple is supported on a name, a field or a literal yet"
    | { ty = TClass _ | TOptional (TClass _) as t; _ }
      when Dunders.truth (match t with TOptional t -> t | t -> t) <> None -> check_cond fs (List.hd args)
    | { ty = TOptional (TClass _); _ } as x -> Dunders.check_truth loc x.ty; bool_of loc x
    | x -> bool_of loc x)
  | "ord" -> ord_of loc (one ())
  | "chr" -> chr_of loc (one ())
  | "sorted" -> builtin_sorted fs loc args (no_none_key kws)
  | ("min" | "max") as which when no_none_key kws <> [] -> min_max_kws fs loc which args (no_none_key kws)
  | "min" | "max" -> builtin_min_max fs loc n args
  | "sum" -> builtin_sum fs loc args kws
  | "isinstance" -> builtin_isinstance fs loc args kws
  | "type" when List.length args = 1 && kws = [] -> type_of fs loc (List.hd args)
  | "any" | "all" -> any_all fs loc n args kws
  | "round" -> builtin_round fs loc args kws
  | "divmod" -> builtin_divmod fs loc args kws
  | "pow" -> builtin_pow fs loc args kws
  | "hash" -> builtin_hash fs loc args kws
  | "id" -> builtin_id fs loc args kws
  | ("hex" | "bin" | "oct") as which -> builtin_radix fs loc which args kws
  | "format" -> builtin_format fs loc args kws
  | "issubclass" -> builtin_issubclass fs loc args kws
  | "iter" -> builtin_iter fs loc args kws
  | "reversed" -> builtin_reversed fs loc args kws
  | "map" -> builtin_map fs loc args kws
  | "filter" -> builtin_filter fs loc args kws
  | "zip" -> builtin_zip fs loc args kws
  | "enumerate" -> builtin_enumerate fs loc args kws
  | "frozenset" -> builtin_frozenset fs loc args kws
  | "list" when kws = [] && (match args with [ a ] -> iterator_arg fs a | _ -> false) ->
    check_expr fs (as_list_arg fs (List.hd args))
  | "set" when kws = [] && (match args with [ a ] -> iterator_arg fs a | _ -> false) -> (
    match (as_list_arg fs (List.hd args)).desc with
    | A.ListComp (x, gens) -> comp_of fs loc `Set [ x ] gens
    | _ -> assert false)
  | "dict" when kws = [] && (match args with [ a ] -> iterator_arg fs a && Dunders.as_dict (check_expr fs a).ty = None | _ -> false) ->
    (* dict(zip(ks, vs)), dict(it) of pairs: the dict comprehension taking them *)
    let a = List.hd args in
    let k = A.mk (A.Name Hidden.dict_key) a.loc and v = A.mk (A.Name Hidden.dict_value) a.loc in
    comp_of fs loc `Dict [ k; v ] [ { A.target = A.mk (A.Tuple [ k; v ]) a.loc; iter = a; ifs = [] } ]
  | "list" when kws = [] && (match args with [ { desc = A.GeneratorExp _; _ } ] -> true | _ -> false) ->
    check_expr fs (genexp_as_list (List.hd args))
  | "set" when kws = [] && (match args with [ { desc = A.GeneratorExp _; _ } ] -> true | _ -> false) -> (
    match (List.hd args).desc with
    | A.GeneratorExp (x, gens) -> no_super_in_genexp (List.hd args); comp_of fs loc `Set [ x ] (as_genexp gens)
    | _ -> assert false)
  | ("bytes" | "bytearray") as n ->
    let t = if n = "bytes" then TBytes else TByteArray in
    Bytes_check.construct (fun ?expected a -> check_expr fs ?expected a) loc t (List.map (ints_source fs) args) kws
  | "list" when kws = [] && List.length args = 1 -> (
    match check_expr fs (List.hd (List.map display_as_list args)) with
    | { ty = TDictView _ | TDict _; _ } as v -> { (as_seq_keys v) with loc }   (* list(d.keys()), list(d): the one list it makes *)
    | { ty = TBytes | TByteArray; _ } as x -> Bytes_check.to_list loc x
    | { ty = TArray _; _ } as x -> { (as_seq_keys x) with loc }
    | { ty = TIter _ | TGen _ | TStr | TTuple (_ :: _); _ } as x -> { (items_taken fs x) with loc }
    | x ->
    match as_seq x with
    | { ty = TList _; _ } as x -> call_rt (container_method_info x.ty "copy" ~nargs:0 ~ret:x.ty ~writes:false ~fails:false) x.ty loc [ x ]
    | x -> error loc "list() of a %s is not supported yet" (ty_name x.ty))
  | "tuple" when kws = [] && args = [] -> mk (TupleLit []) (TTuple []) loc
  | "tuple" when kws = [] && List.length args = 1 -> (
    let x = check_expr fs (as_list_arg fs (List.hd args)) in
    let to_tuple t (x : expr) =
      call_rt (runtime ~allocates:(Some "copies the items into a tuple") (CFunc "snakehead::to_tuple")) (TTupleOf t) loc [ x ] in
    let x = match x.ty with
      | TDictView _ | TDict _ | TArray _ -> as_seq_keys x
      | TIter _ | TGen _ | TStr -> items_taken fs x
      | _ -> x in
    match x.ty with
    | TTuple _ | TTupleOf _ -> x
    | TList t -> to_tuple t x
    | t -> error loc "tuple() of a %s is not supported yet" (ty_name t))
  | "set" when kws = [] && List.length args = 1 -> (
    (* set(xs) of a list, a tuple or another iterable, set(s) of a set (a copy) or a frozenset *)
    let a = List.hd args in
    let x = check_expr fs (display_as_list (as_list_arg fs a)) in
    no_any x "passing it to set()";
    let of_dict = match x.ty with TDict _ -> true | _ -> false in
    let x = match x.ty with
      | TIter _ | TGen _ | TStr | TTuple (_ :: _) -> items_taken fs x
      | _ -> as_seq_keys x in
    match x.ty with
    | TList t | TSet t | TFrozenSet t ->
      require_hashable `Elt a.loc t;
      (* (CPython makes a dict's set as large as its keys need first: its order) *)
      let of_ = if of_dict then "snakehead::set_of_keys" else "snakehead::set_of" in
      call_rt (runtime ~fails:true ~allocates:(Some "allocates a set") (CFunc of_)) (TSet t) loc [ x ]
    | t -> error loc "set() of a %s is not supported yet" (ty_name t))
  | "dict" when kws = [] && List.length args = 1 -> (
    (* dict(d): a copy of a dict *)
    let x = check_expr fs (List.hd args) in
    no_any x "passing it to dict()";
    let x = match Dunders.as_dict x.ty with Some c -> dunder_of fs loc x c "_as_dict" [] ~order:[ 0 ] | None -> x in
    match x.ty with
    | TDict _ -> call_rt (container_method_info x.ty "copy" ~nargs:0 ~ret:x.ty ~writes:false ~fails:false) x.ty loc [ x ]
    | t -> error loc "dict() of a %s is not supported yet" (ty_name t))
  (* a range object in dynamic code (r = range(5), zip(range(3), xs)): the VM's, over Anys *)
  | "range" when dynamic_now () && kws = [] && List.for_all (fun (a : A.expr) -> match a.desc with A.Starred _ -> false | _ -> true) args ->
    dyn "builtin:range" TAny loc (List.map (fun a -> as_bound (check_any fs a)) args)
  | "range" -> error loc "range() is supported only in a for loop"
  | "super" -> error loc "super() is supported only as super().__init__() in __init__ and super().m(...) in a method"
  | "type" -> error loc "type() takes one argument here (type(x)); making a class with it is not supported"
  | "hasattr" | "getattr" -> attr_builtin fs loc n args kws
  | "vars" -> builtin_vars fs loc args kws
  | "setattr" -> error loc "setattr() is supported only as a statement of its own"
  | "open" -> error loc "%s" (Stdmods.open_message ())
  | "input" when not !Stdmods.files_allowed -> error loc "%s" (Stdmods.no_files "input()")
  | "eval" | "exec"
  | "list" | "dict" | "set" | "tuple" ->
    error loc "%s() is not supported yet" n
  | _ ->
    (* a nested function calling itself: its name is assigned only after it is made *)
    let rec outer_names s = match s.outer with Some o -> if Hashtbl.mem o.local_names n then Some o else outer_names o | None -> None in
    match outer_names fs with
    | Some o ->
      (* a def of n in the enclosing function after this closure (nested functions calling
         each other; one calling itself has its variable while its body is checked) *)
      let rec find (b : A.stmt list) = List.find_map (fun (st : A.stmt) -> match st.s with
          | A.FunctionDef f when f.fname = n -> Some st
          | A.If (_, x, y) | A.While (_, x, y) | A.For (_, _, x, y) -> (match find x with Some d -> Some d | None -> find y)
          | A.With (_, x) -> find x
          | A.Try (x, _, y, z) -> find (x @ y @ z)
          | _ -> None) b in
      (match find o.body_ast with
       | Some _ ->
         error loc "%s is a nested function defined after this closure is made: nested functions calling each other are not supported yet (a closure reads only the variables assigned before it is made); define them at the module level" n
       | None ->
         error loc "%s is assigned in the enclosing function after this closure is made: a closure reads only the variables assigned before it is made (not supported yet)" n)
    | None ->
    if List.mem n python_builtin_functions then error loc "%s() is not supported yet" n
    else if List.mem n python_builtin_exceptions then
      error loc "creating the built-in exception %s is not supported: define an exception class of your own (class E(Exception))" n
    else if late_name () then undefined_name loc n   (* (its arguments are not evaluated: the name is read first) *)
    else (cycle_not_ready loc n; error loc "unknown function %s" n)

and int_base_call fs loc (args : A.expr list) (kws : A.keyword list) =
  (* int(s, base): a base other than 0 or 2 to 36 is CPython's ValueError when it runs; a
     constant one is also warned of (always-raises) *)
  let positional, kbase =
    match kws with
    | [] -> (args, None)
    | [ { arg = Some "base"; value; _ } ] -> (args, Some value)
    | [ k ] -> error k.kloc "int() takes no keyword argument %s" (Option.value k.arg ~default:"**")
    | _ -> error loc "int() takes one str, and its base (positionally or base=...)" in
  let x, b = match (positional, kbase) with
    | [ a; b ], None | [ a ], Some b -> (a, b)
    | [], _ -> error loc "int() needs a str and a base"
    | _ -> error loc "int() takes one str and a base" in
  let x = enum_as_value (as_bound (check_any fs x)) in
  no_any x "passing it to int()";
  let b' = as_bound (check_any fs b) in
  no_any b' "passing it to int()";
  let base = match (b'.ty, const_value b') with
    | TInt, Some n when not (n = 0L || (n >= 2L && n <= 36L)) ->
      (* CPython's ValueError when it runs, catchable (as did for
         a constant zero divisor), and a warning here *)
      Syntax.Diag.warn Syntax.Diag.Raises b.loc ~hint:"give a base of 0, or 2 to 36"
        "int(s, %Ld): ValueError when it runs, as in CPython (int() base must be >= 2 and <= 36, or 0)" n;
      b'
    | TInt, _ -> b'
    | t, _ -> error b.loc "int(s, base): base must be an int, not a %s" (ty_name t) in
  int_base_of loc base x

(* print(..., file=f) of a file of the program's: f.write() of the text, made by an f-string *)
and print_to_file fs loc (f : A.expr) (args : A.expr list) (kws : A.keyword list) =
  let text a default =
    match List.filter (fun (k : A.keyword) -> k.arg = Some a) kws with
    | [] | { value = { desc = A.Constant A.None_; _ }; _ } :: _ -> A.mk (A.Constant (A.Str default)) loc
    | { value = { desc = A.Constant (A.Str _); _ } as v; _ } :: _ -> v
    | k :: _ ->
      if a = "sep" && List.length args > 2 && (match k.value.desc with A.Name _ -> false | _ -> true) then
        error k.value.loc "print()'s sep= is a literal or a variable here: assign it to a variable first";
      ignore (expect_ty k.value.loc ~target:TStr (check_expr fs k.value));
      A.mk (A.FormattedValue (k.value, 115, None)) k.value.loc in
  List.iter (fun (k : A.keyword) ->
      match k.arg with
      | Some ("sep" | "end" | "file") -> ()
      | Some a -> error k.kloc "print(%s=...) is not supported yet" a
      | None -> error k.kloc "** arguments are not supported") kws;
  let sep = text "sep" " " in
  let shown (a : A.expr) = match a.desc with
    | A.Constant (A.Str _) -> a
    | A.Starred _ -> error a.loc "print(*xs, file=f) is not supported yet: write the values out, or f.write() of their text"
    | _ -> A.mk (A.FormattedValue (a, 115, None)) a.loc in
  let values = List.concat (List.mapi (fun i a -> if i = 0 then [ shown a ] else [ sep; shown a ]) args) in
  let line = A.mk (A.JoinedStr (values @ [ text "end" "\n" ])) loc in
  let call = check_expr fs (A.mk (A.Call (A.mk (A.Attribute (f, "write")) f.loc, [ line ], [])) loc) in
  (* the values before the file, as print()'s arguments are written *)
  match call.e with
  | Call (Method m, [ file; text ], _) -> { call with e = Call (Method m, [ file; text ], [ 1; 0 ]) }
  | _ -> call

(* Whether [v] is a module variable: one the module's top assigns too, while the top is checked
   (it is the module's, Hir.var.vglobal, only after: module_init) *)
and module_var fs (v : var) =
  v.vglobal <> None
  || (match !top_scope with Some t -> t == fs && Hashtbl.fold (fun _ (w : var) found -> found || w == v) t.vars false | None -> false)

and builtin_print fs loc args (kws : A.keyword list) =
  match List.find_opt (fun (k : A.keyword) -> k.arg = Some "file" && (match k.value.desc with
      | A.Attribute ({ desc = A.Name "sys"; _ }, ("stderr" | "stdout")) -> false | _ -> true)) kws with
  | Some k -> print_to_file fs loc k.value args kws
  | None ->
  let stderr = ref false in
  (* sep= and end=: strs (None is the default), evaluated after the values in their own order *)
  let seps = ref [] in
  List.iter (fun (k : A.keyword) ->
      match (k.arg, k.value.desc) with
      | Some "file", A.Attribute ({ desc = A.Name "sys"; _ }, "stderr") -> stderr := true
      | Some "file", A.Attribute ({ desc = A.Name "sys"; _ }, "stdout") -> ()
      | Some (("sep" | "end") as a), _ ->
        if List.mem_assoc a !seps then error k.kloc "print() takes %s= once" a;
        seps := !seps @ [ (a, k.value) ]
      | Some "flush", A.Constant (A.Bool false | A.None_) -> ()
      | Some "flush", _ -> error k.kloc "print(flush=...) is supported only where the print() is a statement of its own"
      | Some a, _ -> error k.kloc "print() has no parameter %s (CPython raises TypeError)" a
      | None, _ -> error k.kloc "** arguments are not supported") kws;
  let simple (x : expr) =
    match x.e with
    | Local v -> not v.boxed
    | Self | Int _ | Float _ | Bool _ | Str _ | Const _ | None_ -> true
    | _ -> false in
  (* the values, and the text print shows for each (a class's __str__, which is a call, where it
     has one) *)
  let vals = List.map (fun a ->
      let x = as_bound (check_any fs a) in
      (* a list[Any] or a tuple of Anys of dynamic code: printed as an Any *)
      let x = if dynamic_now () && x.ty <> TAny && (mentions_any x.ty || x.ty = TTupleOf TAny) && dyn_boxable [ x ] then to_any x.loc x else x in
      (* an Any of dynamic code: its text made by print, after every argument, as for a value *)
      if not (dyn_any [ x ]) then (no_any x "printing it"; printable_check a.A.loc x.ty);
      x) args in
  let texts = List.map via_str vals in
  let checked = List.map (fun (a, (v : A.expr)) ->
      let x = match v.desc with
        | A.Constant A.None_ -> mk (Str (if a = "sep" then " " else "\n")) TStr v.loc
        | _ -> check_expr fs v in
      if x.ty <> TStr then error v.loc "print()'s %s must be a str or None (CPython raises TypeError)" a;
      (a, x)) !seps in
  let n = List.length vals in
  (* CPython evaluates every argument, and sep and end, first, then converts each value to text
     in order. Where a conversion (a __str__ call) comes before an argument that can have
     effects (another conversion, a call, sep= or end=), the direct call would let C++ run the
     conversion first, or the conversions in another order: the values are held in hidden locals
     first, then the texts. Zero- and one-argument print()s, and those with nothing to reorder,
     keep the direct call. *)
  let va = Array.of_list vals and ta = Array.of_list texts in
  let needs_pre = ref false in
  for i = 0 to n - 1 do
    if not (ta.(i) == va.(i)) then begin
      for j = i + 1 to n - 1 do
        if (not (simple va.(j))) || not (ta.(j) == va.(j)) then needs_pre := true
      done;
      if List.exists (fun (_, x) -> not (simple x)) checked then needs_pre := true
    end
  done;
  if not !needs_pre then begin
    if !seps = [] then call_builtin (Print (!stderr, false)) TNone loc texts
    else begin
      let get a d = match List.assoc_opt a checked with Some x -> x | None -> mk (Str d) TStr loc in
      (* evaluated: the values, then sep and end in the order they are written *)
      let written = List.map (fun (a, _) -> if a = "sep" then 0 else 1) checked in
      let order = List.init n (fun i -> i + 2) @ written @ List.filter (fun i -> not (List.mem i written)) [ 0; 1 ] in
      call_builtin_ (Print (!stderr, true)) TNone loc (get "sep" " " :: get "end" "\n" :: texts) order
    end
  end else begin
    let pre = ref [] in
    let hold name cname (x : expr) =
      let v = new_var name x.ty in
      v.cname_ <- cname;
      pre := !pre @ [ mk_stmt (Assign (v, x)) loc ];
      mk (Local v) x.ty x.loc in
    (* every value first, in order; a module variable too where a later argument (or sep=,
       end=) is held: a call there may assign it (the review's print(p, (p := P(2))); the
       subset has no walrus, and a nested function writing a local makes it a cell, not simple) *)
    let later_held k =
      List.exists (fun (j, x) -> j > k && not (simple x)) (List.mapi (fun j x -> (j, x)) vals)
      || List.exists (fun (_, x) -> not (simple x)) checked in
    let held = List.mapi (fun k (x : expr) ->
        let local = match x.e with Local v -> module_var fs v | _ -> false in
        if simple x && not (local && later_held k) then x else hold (Hidden.print_arg k) (Hidden.print_arg_cpp k loc) x) vals in
    (* then sep and end, in the order they are written *)
    let checked = List.map (fun (a, x) ->
        (a, if simple x then x else hold (Hidden.print_sep a) (Hidden.print_sep_cpp a loc) x)) checked in
    (* then each text, in order *)
    let res = ref None in
    let held_texts = List.mapi (fun k (v : expr) ->
        let c = via_str v in
        if c == v then c
        else begin
          let t = hold (Hidden.print_text k) (Hidden.print_text_cpp k loc) c in
          (match t.e with Local tv -> res := Some tv | _ -> assert false);
          t
        end) held in
    let call =
      if !seps = [] then call_builtin (Print (!stderr, false)) TNone loc held_texts
      else begin
        let get a d = match List.assoc_opt a checked with Some x -> x | None -> mk (Str d) TStr loc in
        (* all held: nothing is left for C++ to order *)
        call_builtin_ (Print (!stderr, true)) TNone loc (get "sep" " " :: get "end" "\n" :: held_texts)
          (List.init (n + 2) Fun.id)
      end in
    pre := !pre @ [ mk_stmt (ExprStmt call) loc ];
    (* print is no value: the Comp's own (a text just made) is never read, but a Comp is how
       statements before an expression are held (as with "...".format's arguments) *)
    let v = match !res with Some v -> v | None -> assert false in
    mk (Comp (!pre, v)) TNone loc
  end

(* [float]: where a float is expected, so an int default is converted to one, as an int there is *)
and builtin_next fs ?(float = false) loc args kws =
  if kws <> [] then error loc "next() takes no keyword arguments";
  let g, d = match args with
    | [ g ] -> (g, None)
    | [ g; d ] -> (g, Some d)
    | _ -> error loc "next() takes a generator and maybe a default" in
  match g.desc with
  | A.GeneratorExp _ when dynamic_now () ->
    error g.loc "next() of a generator expression is not supported in a module of dynamic code yet: write a for loop with a break"
  | A.GeneratorExp (x, gens) -> next_of_genexp fs ~float loc g x gens d
  | _ ->
  let g' = check_expr fs g in
  match (g'.ty, d) with
  | TClass c, None when Dunders.find g'.ty "__next__" <> None ->
    let twin = then_close "__next__" in
    dunder_of fs loc g' c (if unnamed_file g' && Dunders.find g'.ty twin <> None then twin else "__next__") [] ~order:[ 0 ]
  | _ ->
  let g' = match g'.ty with
    (* next(open(p), d): its first line, the file closed before it is given *)
    | TClass c when unnamed_file g' && find_method c (then_close "first") <> None ->
      let m = Option.get (find_method c (then_close "first")) in
      mk (Call (Method m, [ g' ], [ 0 ])) (member_ty c m.msig.ret) g'.loc
    | _ -> Option.value (iterate_object g') ~default:g' in
  if dyn_any [ g' ] || (match g'.ty with TClass _ -> dyn_boxable [ g' ] | _ -> false) then dyn "next" TAny loc (g' :: List.map (fun d -> as_bound (check_any fs d)) (Option.to_list d)) else
  let y = match g'.ty with
    | TIter y | TGen (y, _, _) -> y
    | t -> error g.loc "next() of a %s is not supported (only of a generator or an object with __next__)" (ty_name t) in
  match d with
  | None -> call_builtin (GenOp "next") y loc [ g' ]
  | Some d ->
    let d' = next_default ~float y (check_expr fs ~expected:y d) in
    if equal_ty d'.ty y || (d'.ty = TNone && is_reference y) then
      call_builtin (GenOp "next_or") (if equal_ty d'.ty y then y else TOptional y) loc [ g'; d' ]
    else begin
      (* a default of another type: the union of the two, as mypy gives (`int | None`); the
         runtime returns the default's type, the union *)
      let r = union_ty d.loc [ (g.loc, y); (d.loc, d'.ty) ] in
      if equal_ty r y then call_builtin (GenOp "next_or") y loc [ g'; expect_ty d.loc ~target:y d' ]
      else begin
        (match r with
         | TUnion _ -> ()
         | _ -> error d.loc "a default of type %s for a generator of %s is not supported (give one of type %s)" (ty_name d'.ty) (ty_name y) (ty_name y));
        call_builtin (GenOp "next_or") r loc [ g'; expect_ty d.loc ~target:r d' ]
      end
    end

(* [e] held in a hidden local (for [what], at [l]), by a statement at [loc] *)
and hold_hidden fs loc ?ty what l (e : expr) =
  let v = new_var (Hidden.part what l) (Option.value ty ~default:e.ty) in
  Hashtbl.replace fs.local_names v.vname ();
  Hashtbl.replace fs.vars v.vname v;
  (v, mk_stmt (Assign (v, e)) loc)

and next_default ~float y (d : expr) = if float && y = TFloat && d.ty = TInt then expect_ty d.loc ~target:y d else d

(* next(e for x in xs if c), with a default or not: the loops, left at the first element (kept in
   the comprehension's hidden list). CPython evaluates the first iterable, then the default, then
   runs the loops: where the default could tell, what the iterable is made of is held first
   (hold_iterable). *)
and next_of_genexp fs ~float loc (g : A.expr) x gens (d : A.expr option) =
  no_super_in_genexp g;
  let first, others = match gens with f :: r -> (f, r) | [] -> assert false in
  let hold what l e = hold_hidden fs loc what l e in
  (* a default no iterable can change: a constant, or a local only this function assigns *)
  let rec constant (d : A.expr) = match d.desc with
    | A.Constant _ -> true
    | A.UnaryOp (_, x) -> constant x
    | _ -> false in
  let rec binds n (e : A.expr) =
    (match e.desc with A.NamedExpr (t, _) -> (match t.desc with A.Name m -> m = n | _ -> false) | _ -> false)
    || List.exists (binds n) (W.children e) in
  let empty (d : A.expr) = match d.desc with A.List [] | A.Dict ([], []) -> true | _ -> false in
  let own_local (d : A.expr) = match d.desc with
    | A.Name n -> (
      match lookup_local fs n with
      | Some v ->
        v.vglobal = None && not v.boxed && not (Hashtbl.mem fs.cells n) && not (List.mem n fs.nonlocals)
        && (match !top_scope with Some t -> t != fs | None -> true) && not (binds n first.iter)
      | None -> false)
    | _ -> false in
  let before, d', iter = match d with
    | None -> ([], None, first.iter)
    | Some d when constant d || empty d -> ([], None, first.iter)
    | Some d ->
      let held, iter = if own_local d then ([], first.iter) else hold_iterable fs hold first.iter in
      let e = check_expr fs d in
      if e.ty = TNone then (held @ [ mk_stmt (ExprStmt e) loc ], Some (mk None_ TNone d.loc), iter)
      else
        let v, s = hold "default" d.loc e in
        (held @ [ s ], Some (mk (Local v) e.ty d.loc), iter) in
  let pre, name = desugar_comp fs ~expected:None loc `First [ x ] (as_genexp ({ first with iter } :: others)) in
  let pre = before @ pre in
  let res = Hashtbl.find fs.vars name in
  let first = mk (Local res) res.vty loc in
  let y = match res.vty with TList t -> t | t -> t in
  let some = mk (Compare (A.Gt, call_builtin Len TInt loc [ first ], mk (Int 0L) TInt loc)) TBool loc in
  let d' = match d with
    | Some d when constant d -> Some (check_expr fs d)
    | Some d when empty d -> Some (check_expr fs ~expected:y d)   (* of the elements' type *)
    | _ -> d' in
  match d' with
  | None ->
    let stop = Exceptions.find "StopIteration" in
    let e = call_rt (runtime ~allocates:(Some "allocates a StopIteration") ~level:Heap
                       (CFunc "snakehead::exception_with<snakehead::StopIteration>")) (TClass stop) loc [] in
    let v, s = hold "next" loc (mk (Index (first, mk (Int 0L) TInt loc)) y loc) in
    mk (Comp (pre @ [ mk_stmt (If (mk (Not some) TBool loc, [ mk_stmt (Raise (Some e, None)) loc ], [])) loc; s ], v)) y loc
  | Some d' ->
    let d' = next_default ~float y d' in
    let ty = if equal_ty d'.ty y || (match (d'.ty, y) with TClass a, TClass b -> subclass a b | _ -> false) then y
      else if d'.ty = TNone && is_reference y then TOptional y
      else union_ty d'.loc [ (g.loc, y); (d'.loc, d'.ty) ] in
    (* a loop over the element, if any: xs[0] could raise, for all the compiler knows *)
    let v, s = hold_hidden fs loc ~ty "next" loc (expect_ty d'.loc ~target:ty d') in
    let e = new_var (Hidden.part "found" loc) y in
    Hashtbl.replace fs.vars e.vname e;
    let found = mk_stmt (Assign (v, expect_ty loc ~target:ty (mk (Local e) y loc))) loc in
    mk (Comp (pre @ [ s; mk_stmt (ForList (e, first, [ found ])) loc ], v)) ty loc

(* The first iterable of a generator expression whose default is evaluated after it: the
   statements holding what it is made of, and the iterable of those (range(a, b) of two locals).
   An iterator made here cannot be held: the loop closes the one it makes itself. *)
and hold_iterable fs hold (it : A.expr) =
  let rec plain (x : expr) = match x.e with
    | Local _ | Self -> true
    | Field (o, _, _) -> plain o
    | NotNone (y, _) | NarrowedAs (y, _, _, _) -> plain y
    | _ -> false in
  let rec go (e : A.expr) : stmt list * A.expr =
    match e.desc with
    | A.Constant _ -> ([], e)
    | A.UnaryOp (_, { desc = A.Constant _; _ }) -> ([], e)
    | A.Call (({ desc = A.Name n; _ } as f), args, kws)
      when builtin_name fs n && List.mem n [ "range"; "enumerate"; "zip"; "reversed" ]
           && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws ->
      let args = List.map go args in
      let kws = List.map (fun (k : A.keyword) -> let s, value = go k.value in (s, { k with value })) kws in
      (List.concat_map fst args @ List.concat_map fst kws, { e with desc = A.Call (f, List.map snd args, List.map snd kws) })
    | A.Call (({ desc = A.Attribute (o, (("keys" | "values" | "items") as m)); _ } as f), [], [])
      when (match (check_expr fs o).ty with TDict _ -> true | _ -> false) ->
      let s, o = go o in
      (s, { e with desc = A.Call ({ f with desc = A.Attribute (o, m) }, [], []) })
    | _ ->
      let x = check_expr fs e in
      match x.ty with
      | TInt | TBool | TList _ | TDict _ | TTuple _ | TTupleOf _ | TStr | TBytes | TByteArray | TArray _ | TSet _ | TFrozenSet _ ->
        let v, s = hold "iterable" e.loc x in
        ([ s ], a_name v.vname e.loc)
      | (TIter _ | TGen _) when plain x ->
        let v, s = hold "iterable" e.loc x in
        ([ s ], a_name v.vname e.loc)
      | t ->
        error e.loc "next() of a generator expression over this %s with a default that is not a constant or a local of this function alone is not supported yet (CPython evaluates the default after the iterable): assign the iterator to a variable first" (ty_name t) in
  go it

(* The loops of a generator expression ([pre], as desugar_comp gives them) as the body of the
   generator CPython makes of it (PEP 479): a StopIteration that leaves it is a RuntimeError with
   the original as its cause. Not one of the first iterable's own evaluation, before the generator
   runs, nor of its consumer's work ([running], set around that: consumer): it goes on as it is. *)
and genexp_body fs loc ~running ~running_id (pre : stmt list) =
  let calls (x : expr) = match x.e with
    | Call (Builtin { bk = GenOp _ | JobOp _; _ }, _, _) | CallValue _ | Operator _ -> true
    | Call (Builtin _, xs, _) -> List.exists (fun (x : expr) -> classes_in_ty [] x.ty <> [] || x.ty = TAny || (match x.ty with TFunc _ -> true | _ -> false)) xs
    | Call _ -> true
    | Compare _ | Chain _ | Not _ | Format _ | Index _ | Arith _ | Neg _ ->
      List.exists (fun (y : expr) -> classes_in_ty [] y.ty <> []) (children x)
    | _ -> false in
  let runs (e : expr) = exists_expr calls e in
  let body_runs b = List.exists (exists_stmt (fun s -> List.exists runs (stmt_exprs s))) b in
  match List.rev pre with
  | ({ s = (ForList (_, _, b) | ForIter (_, _, b) | ForRange (_, _, _, _, b)); _ } as l) :: rest when body_runs b ->
    let own = match l.s with
      | ForIter (_, { e = Call ((Func { generator = Some _; _ } | Method { msig = { ret = TIter _ | TGen _; _ }; _ }), xs, _); _ }, _) ->
        List.exists runs xs
      | ForIter (_, x, _) | ForList (_, x, _) -> runs x
      | ForRange (_, a, b, _, _) -> runs a || runs b
      | _ -> false in
    let stop = Exceptions.find "StopIteration" in
    let e = new_var (Hidden.genexp_stop loc) (TClass stop) in
    Hashtbl.replace fs.local_names e.vname ();
    Hashtbl.replace fs.vars e.vname e;
    let narrowed = fs.narrowed in
    let raised = check_raise fs loc
        (A.mk (A.Call (a_name (Hidden.builtin "RuntimeError") loc, [ A.mk (A.Constant (A.Str "generator raised StopIteration")) loc ], [])) loc)
        (Some (a_name e.vname loc)) in
    fs.narrowed <- narrowed;
    let flag, l, first =
      if not own && !running = None then ([], l, [])
      else begin
        let v = match !running with Some v -> v | None -> new_var (Hidden.part "running" loc) TBool in
        Hashtbl.replace fs.vars v.vname v;
        let started = mk_stmt (Assign (v, mk (Bool true) TBool loc)) loc in
        let l = match l.s with
          | ForList (x, i, b) -> { l with s = ForList (x, i, started :: b) }
          | ForIter (x, i, b) -> { l with s = ForIter (x, i, started :: b) }
          | ForRange (x, a, z, k, b) -> { l with s = ForRange (x, a, z, k, started :: b) }
          | _ -> l in
        ([ { s = Assign (v, mk (Bool false) TBool loc); id = running_id; sloc = loc } ], l,
         [ mk_stmt (If (mk (Not (mk (Local v) TBool loc)) TBool loc, [ mk_stmt (Raise (None, Some e)) loc ], [])) loc ])
      end in
    let handler = { htype = stop; hclasses = [ stop ]; hvar = Some e; hunbind = None; hbody = first @ raised; hloc = loc } in
    List.rev rest @ flag @ [ mk_stmt (Try ([ l ], [ handler ], [], [])) loc ]
  | _ -> pre

and builtin_len fs loc args kws =
  match args with
  | [ a ] when enum_named fs a <> None && kws = [] ->
    let en = Option.get (enum_named fs a) in
    mk (Int (Int64.of_int (List.length (canonical_members en)))) TInt loc
  | _ -> (
    match List.map (fun (x : expr) -> match x.ty with TDictView _ -> x | _ -> as_seq x) (simple_args fs loc "len" args kws 1) with
    | [ ({ ty = TList _ | TStr | TBytes | TByteArray | TArray _ | TDict _ | TDictView _ | TSet _ | TFrozenSet _; _ } as x) ] -> call_builtin Len TInt loc [ x ]
    | [ ({ ty = TEnum en; _ } as x) ] when is_flag en ->
      (* a Flag value: its bits, as CPython counts them (an IntFlag's bits no member has too) *)
      call_rt (runtime ~allocates:nothing ~escape:ArgsPrinted (CFunc "enum_bit_count_")) TInt loc [ x ]
    | [ ({ ty = TClass c; _ } as x) ] when is_typeddict c -> call_rt (td_fact ~level:Pure "snakehead::key_count") TInt loc [ x ]
    | [ ({ ty = TClass c; e = (Local _ | Self | Field _ | Const _); _ }) ] when is_namedtuple c ->
      mk (Int (Int64.of_int (List.length (generic_of c).fields))) TInt loc   (* its number of fields *)
    | [ { ty = TClass c; _ } ] when is_namedtuple c -> error loc "len() of a NamedTuple is supported on a name or a field yet"
    | [ ({ ty = TClass c; _ } as x) ] when Dunders.find x.ty "__len__" <> None -> dunder_len fs loc x c
    | [ ({ ty = TTuple ts; _ } as x) ] when fixed_tuple_read x -> mk (Int (Int64.of_int (List.length ts))) TInt loc   (* its length, known *)
    | [ ({ ty = TTuple _; _ } as x) ] when dyn_boxable [ x ] -> dyn "len" TInt loc [ to_any loc x ]
    | [ { ty = TTuple _; _ } ] -> error loc "len() of a tuple is supported on a name, a field or a literal yet"
    | [ x ] -> error loc "len() of a %s is not supported yet" (ty_name x.ty)
    | _ -> assert false)

(* -- round, divmod, pow, hash, hex/bin/oct, format, issubclass ---------------------- *)

(* round(x) and round(x, ndigits): an int of a float (a half to even), x itself of an int;
   with ndigits, of the type of x *)
and builtin_round fs loc args (kws : A.keyword list) =
  let args = match (args, kws) with
    | _, [] -> args
    | [ a ], [ { arg = Some "ndigits"; value; _ } ] -> [ a; value ]
    | _ -> error loc "round() takes only ndigits=... as a keyword" in
  let number (a : A.expr) = enum_as_value (as_bound (check_any fs a)) in
  let special (x : expr) ns = special_result fs loc x [ "__round__" ] ns None in
  match args with
  | [ a ] | [ a; { desc = A.Constant A.None_; _ } ] -> (
    let x = number a in
    match special x (List.map (fun a -> check_expr fs a) (List.tl args)) with Some r -> r | None ->
    no_any x "passing it to round()";
    match x.ty with
    | TFloat -> call_builtin Round TInt loc [ x ]
    | TInt -> int_of loc x   (* round(u8(3)): a plain int, as CPython's int.__round__ gives *)
    | t -> error a.loc "round() of a %s is not supported yet (of an int or a float it is)" (ty_name t))
  | [ a; n ] -> (
    let x = number a in
    no_any x "passing it to round()";
    let n' = number n in
    match special x [ n' ] with Some r -> r | None ->
    if n'.ty <> TInt then error n.loc "round()'s ndigits must be an int, not a %s" (ty_name n'.ty);
    match x.ty with
    | TFloat | TInt -> call_builtin (RoundDigits x.ty) x.ty loc [ x; n' ]
    | t -> error a.loc "round() of a %s is not supported yet (of an int or a float it is)" (ty_name t))
  | _ -> error loc "round() takes a number and maybe ndigits"

(* divmod(a, b): (a // b, a % b) of ints, or of floats where either is a float *)
and builtin_divmod fs loc args kws =
  match simple_args fs loc "divmod" args kws 2 with
  | [ ({ ty = TClass _; _ } as a); b ] when Dunders.find a.ty "__divmod__" <> None ->
    if Dunders.find b.ty "__rdivmod__" <> None then error loc "divmod() where both classes may have a method for it (__divmod__, __rdivmod__) is not supported yet";
    Option.get (special_result fs loc a [ "__divmod__" ] [ b ] None)
  | [ a; b ] -> (
    let a = enum_as_value a and b = enum_as_value b in
    match (a.ty, b.ty) with
    | TInt, TInt -> call_builtin (DivMod TInt) (TTuple [ TInt; TInt ]) loc [ a; b ]
    | (TInt | TFloat), (TInt | TFloat) ->
      call_builtin (DivMod TFloat) (TTuple [ TFloat; TFloat ]) loc [ float_of a.loc a; float_of b.loc b ]
    | _ -> error loc "divmod() of %s and %s is not supported (of ints and floats it is)" (ty_name a.ty) (ty_name b.ty))
  | _ -> assert false

(* pow(base, exp) is base ** exp; pow(base, exp, mod) of ints *)
and builtin_pow fs loc args kws =
  if kws <> [] then error loc "pow() takes its arguments by position here";
  match args with
  | [ a; b ] -> check_expr fs (A.mk (A.BinOp (a, A.Pow, b)) loc)
  | [ _; _; _ ] -> (
    let xs = List.map (fun a -> enum_as_value (as_bound (check_any fs a))) args in
    List.iter (fun x -> no_any x "passing it to pow()") xs;
    List.iter (fun (x : expr) -> if x.ty <> TInt then
                  error x.loc "pow() with a modulus takes ints (CPython: TypeError), not a %s" (ty_name x.ty)) xs;
    call_builtin PowMod TInt loc xs)
  | _ -> error loc "pow() takes two or three arguments"

(* A fixed tuple whose length (truth) is a constant: reading it runs no code (a name, a field, a
   literal of such reads), so the read can be left out *)
and fixed_tuple_read (x : expr) =
  match x.e with
  | TupleLit xs -> List.for_all (fun y -> plain_read y || fixed_tuple_read y) xs
  | _ -> plain_read x

(* id(x): the identity of a value that is a heap object, as `is` compares it (SPEC.md 3.6 N9): an
   object of a class (not a value struct), a list, a dict, a set or a bytearray; the collector's
   identity number of it (snakehead::gc::identity, not its address, so that a collector that moves
   objects keeps it), which stays the object's for its life, as CPython's id() does. A value that is no heap object here
   (an int, a float, a str, a tuple, a value struct) is not supported yet. *)
and builtin_id fs loc args kws =
  let x = match simple_args fs loc "id" args kws 1 with [ x ] -> x | _ -> assert false in
  let x = as_bound x in
  (match x.ty with
   | TClass c when identity_class x.ty <> None && not (is_namedtuple c) -> ()
   | TList _ | TDict _ | TSet _ | TByteArray | TArray _ -> ()
   | TOptional _ -> error loc "id() of a value that may be None is not supported yet: test `is not None` first"
   | t -> error loc "id() of %s is not supported yet: only of a value with an identity of its own, as `is` compares (an object, a list, a dict, a set, a bytearray)" (ty_name t));
  call_rt (runtime ~allocates:nothing ~level:Pure ~escape:ArgsPrinted (CFunc "snakehead::id_of")) TInt loc [ x ]

(* hash(x) as CPython 3.14 gives it (64 bits): of an int, a float, a bool, a str, a tuple of
   those, a frozenset of those, an Enum member, an object by its own __hash__ *)
and builtin_hash fs loc args kws =
  let x = match simple_args fs loc "hash" args kws 1 with [ x ] -> x | _ -> assert false in
  let rec ok = function
    | TInt | TFloat | TBool | TStr -> true
    | TTuple ts -> List.for_all ok ts
    | TFrozenSet t -> ok t
    | _ -> false in
  match x.ty with
  | _ when (match fixed_int_of x with Some k -> past_int k | None -> false) ->
    (* the u64 itself, above 2**63 - 1 too *)
    let f = if fixed_int_of x = Some I64 then "snakehead::hash_i64" else "snakehead::hash_u64" in
    call_rt (runtime ~allocates:nothing (CFunc f)) TInt loc [ unwiden x ]
  | TEnum { ekind = EPlain; _ } ->
    (* Enum.__hash__ is the hash of the member's name *)
    call_builtin (Hash TStr) TInt loc [ call_builtin EnumName TStr loc [ x ] ]
  | TEnum { ekind = EIntEnum | EStrEnum; _ } ->
    (* int's or str's own __hash__, of the value *)
    let v = enum_as_value x in
    call_builtin (Hash v.ty) TInt loc [ v ]
  | TClass c when find_method c "__hash__" <> None ->
    (* its own __hash__, -1 made -2 as CPython makes it *)
    let h = mk (Call (Method (Option.get (find_method c "__hash__")), [ x ], [ 0 ])) TInt loc in
    call_rt (runtime ~allocates:nothing (CFunc "snakehead::hash_result")) TInt loc [ h ]
  | TBytes -> call_builtin (Hash TBytes) TInt loc [ x ]
  | TByteArray -> error loc "a bytearray is unhashable (CPython: TypeError: unhashable type: 'bytearray'): hash bytes(b)"
  | t when ok t -> call_builtin (Hash t) TInt loc [ x ]
  | TVar n when (match bound_of n with Some (TConstraints _) -> false | _ -> true) ->
    call_builtin (Hash x.ty) TInt loc [ x ]   (* (of what types: Passes.hashed_type_args; of a list of types, checked once for each) *)
  | t -> error loc "hash() of a %s is not supported yet" (ty_name t)

(* hex(n), bin(n), oct(n): the int in that base with its prefix, as f"{n:#x}" gives it *)
and builtin_radix fs loc which args kws =
  let x = match simple_args fs loc which args kws 1 with [ x ] -> enum_as_value x | _ -> assert false in
  if x.ty <> TInt && x.ty <> TBool then error loc "%s() takes an int, not a %s" which (ty_name x.ty);
  let spec = match which with "hex" -> "#x" | "bin" -> "#b" | _ -> "#o" in
  mk (Format [ format_field loc x 0 (`Lit spec) ]) TStr loc

(* format(x) and format(x, spec): as the f-string f"{x:spec}" formats it; a spec that is not a
   literal is read when the program runs *)
and builtin_format fs loc args kws =
  if kws <> [] then error loc "format() takes its arguments by position here";
  match args with
  | [ a; ({ desc; _ } as spec) ] when dynamic_now () && (match desc with A.Constant (A.Str _) -> false | _ -> true) ->
    dyn_to loc ~target:TStr (dyn "builtin:format" TAny loc (List.map (fun e -> as_bound (check_any fs e)) [ a; spec ]))
  | [ a ] -> mk (Format [ format_field loc (as_bound (check_any fs a)) 0 `None ]) TStr loc
  | [ a; { desc = A.Constant (A.Str s); _ } ] ->
    let x = as_bound (check_any fs a) in
    mk (Format [ format_field loc x 0 (if s = "" then `None else `Lit s) ]) TStr loc
  | [ a; spec ] ->
    let x = as_bound (check_any fs a) in
    let s = check_expr fs spec in
    if s.ty <> TStr then error spec.loc "format()'s spec must be a str, not a %s" (ty_name s.ty);
    mk (Format [ format_field loc x 0 (`Dyn [ format_field spec.loc s 0 `None ]) ]) TStr loc
  | _ -> error loc "format() takes a value and maybe a spec"

(* issubclass(C, B): classes are not values, so both are class names, and the answer is known
   when the program is compiled; issubclass(C, (B, D)) is either *)
and builtin_issubclass fs loc args kws =
  if kws <> [] then error loc "issubclass() takes no keyword arguments";
  let cls_of (a : A.expr) =
    match a.desc with
    | A.Name n when lookup_local fs n = None -> (
      match global_of fs n with
      | Some (GClass c) -> c
      | _ -> error a.loc "issubclass() takes class names here (a class is not a value in compiled code)")
    | _ -> error a.loc "issubclass() takes class names here (a class is not a value in compiled code)" in
  (* an exception class held in a value (a type[BaseException], C7): the runtime compares
     the type objects; a class name beside it is its type object *)
  let is_name (a : A.expr) = match a.desc with
    | A.Name n -> lookup_local fs n = None && (match global_of fs n with Some (GClass _) -> true | _ -> false)
    | _ -> false in
  let exc_type_value (a : A.expr) =
    let x = check_expr fs a in
    (match x.ty with
     | TExcType -> ()
     | TType (TClass _) -> ()   (* a type object (step 2) *)
     | t -> error a.loc "issubclass() takes classes (names or type[C] values), not %s" (ty_name t));
    x in
  let subtype c b = call_rt (runtime ~allocates:nothing (CFunc "snakehead::is_subtype")) TBool loc [ c; b ] in
  match args with
  | [ c; { desc = A.Tuple bases; _ } ] when not (is_name c) || not (List.for_all is_name bases) ->
    if bases = [] then (ignore (exc_type_value c); mk (Bool false) TBool loc)
    else begin
      (* CPython's issubclass(c, (A, B)) is issubclass(c, A) or issubclass(c, B) *)
      let cx = exc_type_value c in
      if List.length bases > 1 && not (plain_read cx) then
        error c.loc "issubclass() of this value and a tuple is not supported yet: store it in a local first";
      mk (Or (List.map (fun b -> subtype cx (exc_type_value b)) bases)) TBool loc
    end
  | [ c; ({ desc = A.Name _ | A.Attribute _ | A.Subscript _ | A.Call _; _ } as b) ] when not (is_name c) || not (is_name b) ->
    let cx = exc_type_value c in
    subtype cx (exc_type_value b)
  | [ c; { desc = A.Tuple bases; _ } ] ->
    let c = cls_of c in
    mk (Bool (List.exists (fun b -> subclass c (cls_of b)) bases)) TBool loc
  | [ c; b ] -> mk (Bool (subclass (cls_of c) (cls_of b))) TBool loc
  | _ -> error loc "issubclass() takes two arguments"

(* -- iterators: iter, reversed, map, filter -------------------------------------------- *)

(* An iterable as what map() and filter() take: an iterator over a list or a str (its code
   points), or a generator itself; one held elsewhere (a local, a field) is borrowed, so that
   closing the map leaves it open, as CPython leaves an object something else refers to. *)
and iter_source fs (x : expr) : expr * ty =
  no_any x "iterating it";
  match x.ty with
  | TDictView (w, k, v) ->
    (* a dict view: the dict's own iterator, live as CPython's (RuntimeError when the dict
       changes size between two steps) *)
    let t = dview_elt w k v in
    (call_rt (runtime ~allocates:(Some "allocates an iterator") (CFunc "snakehead::iter_view")) (TIter t) x.loc [ x ], t)
  | _ ->
  let x = as_seq x in
  match x.ty with
  | TList t -> (call_builtin (IterOp "iter") (TIter t) x.loc [ x ], t)
  | TStr ->
    let chars = call_rt_ (method_fact ~allocates:(Some "allocates a list") ~writes:false ~fails:false "chars") (TList TStr) x.loc [ x ] [ 0 ] in
    (call_builtin (IterOp "iter") (TIter TStr) x.loc [ chars ], TStr)
  | TIter t | TGen (t, _, _) -> (
    match x.e with
    | Local _ | Field _ | Self -> (call_builtin (IterOp "borrow") (TIter t) x.loc [ x ], t)
    | _ -> (x, t))
  | TClass c when Dunders.find x.ty "__iter__" <> None ->
    let it = dunder_iter fs x.loc x c in
    (it, (match it.ty with TIter t | TGen (t, _, _) -> t | _ -> assert false))
  | TClass _ when Dunders.host_container x.ty <> None ->
    error x.loc "a %s, a host's container, as an iterator (iter(), zip(), map(), filter(), an Iterable parameter) is not supported yet: loop over it with for, or give list(...) of it" (ty_name x.ty)
  | TDict _ -> error x.loc "a dict through iter(), map(), filter() or zip() is not supported yet: loop over it with for"
  | TSet _ | TFrozenSet _ -> error x.loc "a set is iterated through sorted(s): its own order is CPython's hash order"
  | t -> error x.loc "iterating a %s is not supported yet" (ty_name t)

(* iter(x): a list's or a str's iterator, or the generator itself *)
and builtin_iter fs loc args kws =
  match simple_args fs loc "iter" args kws 1 with
  | [ ({ ty = TIter _ | TGen _; _ } as g) ] -> g
  | [ x ] -> { (fst (iter_source fs x)) with loc }
  | _ -> assert false

(* reversed(xs) of a list or a str; reversed(range(...)) only in a for loop (check_for) *)
and builtin_reversed fs loc args kws =
  (match args with
   | [ { desc = A.Call ({ desc = A.Name "range"; _ }, _, _); _ } ] when builtin_name fs "range" ->
     error loc "reversed(range(...)) is supported only in a for loop"
   | _ -> ());
  match List.map (fun (x : expr) -> match x.ty with TDictView _ -> x | TDict _ -> dict_keys_view x | _ -> as_seq x) (simple_args fs loc "reversed" args kws 1) with
  | [ ({ ty = TDictView (w, k, v); _ } as x) ] ->
    (* a dict view, from its last entry, live as CPython's reverse iterator *)
    call_rt (runtime ~allocates:(Some "allocates an iterator") (CFunc "snakehead::reversed_view")) (TIter (dview_elt w k v)) loc [ x ]
  | [ ({ ty = TList t; _ } as x) ] -> call_builtin (IterOp "reversed") (TIter t) loc [ x ]
  | [ ({ ty = TStr; _ } as x) ] ->
    let chars = call_rt_ (method_fact ~allocates:(Some "allocates a list") ~writes:false ~fails:false "chars") (TList TStr) x.loc [ x ] [ 0 ] in
    call_builtin (IterOp "reversed") (TIter TStr) loc [ chars ]
  | [ ({ ty = TClass c; _ } as x) ] when Dunders.find x.ty "__reversed__" <> None -> dunder_iter fs ~name:"__reversed__" loc x c
  | [ { ty = TIter _ | TGen _; _ } ] -> error loc "reversed() of an iterator: it has no end to start from (CPython: TypeError)"
  | [ x ] -> error loc "reversed() of a %s is not supported yet (of a list, a str or a dict it is)" (ty_name x.ty)
  | _ -> assert false

(* The function map() or filter() calls, of the sources' element types [elts]: a function
   value, a lambda, or a built-in of one argument (map(str, xs)) as the lambda calling it *)
and iter_fn fs which (elts : ty list) (f : A.expr) =
  let builtin = builtin_name fs in
  let lambda body =
    let x = { A.name = Hidden.key; annotation = None; aloc = f.loc } in
    let args = { A.posonlyargs = []; args = [ x ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
    A.mk (A.Lambda (args, body (A.mk (A.Name Hidden.key) f.loc))) f.loc in
  let f' = match f.desc with
    | A.Name n when builtin n && List.length elts = 1
                    && List.mem n [ "len"; "abs"; "str"; "int"; "float"; "ord"; "chr"; "repr"; "bool"; "round"; "hash"; "hex"; "bin"; "oct" ] ->
      lambda (fun x -> A.mk (A.Call (f, [ x ], [])) f.loc)
    | A.Attribute ({ desc = A.Name "str"; _ }, m) when builtin "str" && List.length elts = 1 ->
      lambda (fun x -> A.mk (A.Call (A.mk (A.Attribute (x, m)) f.loc, [], [])) f.loc)
    | _ -> f in
  let x = match f'.desc with
    | A.Lambda _ -> check_expr fs ~expected:(TFunc (elts, TVar "R'")) f'
    | _ -> callable_wanted fs ~expected:(TFunc (elts, TVar "R'")) (check_expr fs f') in
  match x.ty with
  | TFunc (ps, r) when List.length ps = List.length elts && List.for_all2 equal_ty ps elts -> (x, r)
  | TVar n when !Implicit.active && Implicit.is_placeholder x.ty && Hashtbl.mem Implicit.placeholders n -> (
    (* a function whose types are inferred: its instance for the elements *)
    match Hashtbl.find Implicit.placeholders n with
    | Implicit.PFunc k -> let r = (Hashtbl.find Implicit.fvalues k).fv_call f.loc elts in ({ x with ty = TFunc (elts, r) }, r)
    | _ -> error f.loc "%s() needs a function here" which)
  | t ->
    error f.loc "%s() needs a function of %s here (this is %s)" which
      (String.concat ", " (List.map ty_name elts)) (ty_name t)

(* map(f, xs, ...): an iterator of f of each source's next element, until one ends *)
and builtin_map fs loc args kws =
  if kws <> [] then error loc "map() takes no keyword arguments";
  match args with
  | f :: (_ :: _ as sources) ->
    (* CPython evaluates the function, then the sources, then takes their iterators *)
    let sources = List.map (fun a -> iter_source fs (check_expr fs a)) sources in
    let fx, r = iter_fn fs "map" (List.map snd sources) f in
    if r = TNone then error f.loc "map() of a function that returns None is not supported";
    let fx_first = fx :: List.map fst sources in
    (* the function is evaluated first: argument 0 *)
    call_builtin (IterOp "map") (TIter r) loc fx_first
  | _ -> error loc "map() takes a function and at least one iterable"

(* zip(xs, ys, ...): an iterator of tuples of the sources' elements, until one ends *)
and builtin_zip fs loc args kws =
  if kws <> [] then error loc "zip() takes no keyword arguments here (strict= is not supported yet)";
  if args = [] then error loc "zip() takes at least one iterable here";
  let sources = List.map (fun a -> iter_source fs (check_expr fs a)) args in
  List.iter (fun ((x : expr), t) -> if t = TNone then error x.loc "None in this tuple needs a type: annotate the variable, with T | None in its place (x: tuple[str, int | None] = ...)") sources;
  call_builtin (IterOp "zip") (TIter (TTuple (List.map snd sources))) loc (List.map fst sources)

(* enumerate(xs, start=0): an iterator of (count, element) pairs. A for loop over it (and a
   comprehension) is a loop over xs with a count instead (check_for_), which makes no
   iterator. *)
and builtin_enumerate fs loc args kws =
  let src, start = match (args, kws) with
    | [ s ], [] -> (s, None)
    | [ s; st ], [] -> (s, Some st)
    | [ s ], [ { A.arg = Some "start"; value; _ } ] -> (s, Some value)
    | _ -> error loc "enumerate() takes an iterable and a start (an int)" in
  let s, t = iter_source fs (check_expr fs src) in
  let st = match start with
    | None -> mk (Int 0L) TInt loc
    | Some e -> int_arg fs e "enumerate()'s start must be an int" in
  call_builtin (IterOp "enumerate") (TIter (TTuple [ TInt; t ])) loc [ s; st ]

(* filter(f, xs): an iterator of the elements f finds true; filter(None, xs) of those true *)
and builtin_filter fs loc args kws =
  if kws <> [] then error loc "filter() takes no keyword arguments";
  match args with
  | [ { desc = A.Constant A.None_; _ }; src ] ->
    let s, t = iter_source fs (check_expr fs src) in
    truth_testable src.loc t;
    call_builtin (IterOp "filter_true") (TIter t) loc [ s ]
  | [ f; src ] ->
    let s, t = iter_source fs (check_expr fs src) in
    let fx, r = iter_fn fs "filter" [ t ] f in
    truth_testable f.loc r;
    call_builtin (IterOp "filter") (TIter t) loc [ fx; s ]
  | _ -> error loc "filter() takes a function (or None) and an iterable"

(* what filter() can take as true or false *)
and truth_testable loc t =
  Dunders.check_truth loc t;
  match t with
  | TClass _ | TOptional (TClass _) when Dunders.truth (match t with TOptional t -> t | t -> t) <> None ->
    error loc "filter() testing a %s by its __bool__ or __len__ is not supported yet: write a comprehension with an if" (ty_name t)
  | TBool | TInt | TFloat | TStr | TBytes | TByteArray | TArray _ | TList _ | TDict _ | TSet _ | TOptional _ | TClass _ -> ()
  | t -> error loc "filter() testing a %s as true or false is not supported yet" (ty_name t)

(* -- frozenset ------------------------------------------------------------------------- *)

(* frozenset(xs) of a list, a set, a frozenset, a generator expression or an iterator *)
and builtin_frozenset fs ?expected loc args kws =
  if kws <> [] then error loc "frozenset() takes no keyword arguments";
  match args with
  | [] -> (
    match expected with
    | Some (TFrozenSet t) -> call_builtin FrozenSetOf (TFrozenSet t) loc [ call_builtin_ SetLit (TSet t) loc [] [] ]
    | _ -> error loc "an empty frozenset needs a type: annotate the variable (s: frozenset[int] = frozenset())")
  | [ a ] -> (
    let expected_list = match expected with Some (TFrozenSet t) -> Some (TList t) | _ -> None in
    let x = check_expr fs ?expected:expected_list (as_list_arg fs a) in
    no_any x "passing it to frozenset()";
    let x = as_seq x in
    match x.ty with
    | TFrozenSet _ -> x   (* CPython gives the frozenset itself *)
    | TStr ->   (* its code points *)
      let chars = call_rt_ (method_fact ~allocates:(Some "allocates a list") ~writes:false ~fails:false "chars") (TList TStr) x.loc [ x ] [ 0 ] in
      call_builtin FrozenSetOf (TFrozenSet TStr) loc [ chars ]
    | TList t | TSet t ->
      require_hashable `Elt a.loc t;
      call_builtin FrozenSetOf (TFrozenSet t) loc [ x ]
    | t -> error a.loc "frozenset() of a %s is not supported yet" (ty_name t))
  | _ -> error loc "frozenset() takes at most one argument"

(* A frozenset's methods: union, intersection, difference, symmetric_difference of one
   other, issubset, issuperset, isdisjoint *)
and frozenset_method fs loc (b : expr) t attr (args : A.expr list) kws =
  if kws <> [] then error loc "%s() takes no keyword arguments" attr;
  let other () = match args with
    | [ a ] -> expect_ty a.loc ~target:(TFrozenSet t) (check_expr fs ~expected:(TFrozenSet t) a)
    | _ -> error loc "frozenset.%s() takes one frozenset here" attr in
  let op o = let y = other () in mk (Arith (o, b, y)) b.ty loc in
  let cmp o = let y = other () in mk (Compare (o, b, y)) TBool loc in
  match attr with
  | "union" -> op A.BitOr
  | "intersection" -> op A.BitAnd
  | "difference" -> op A.Sub
  | "symmetric_difference" -> op A.BitXor
  | "issubset" -> cmp A.LtE
  | "issuperset" -> cmp A.GtE
  | "isdisjoint" -> let y = other () in call_rt (runtime ~allocates:nothing (CFunc "snakehead::frozenset_isdisjoint")) TBool loc [ b; y ]
  | "copy" when args = [] -> b
  | _ -> error loc "frozenset.%s() is not supported" attr

(* A class of stdlib/ whose objects sort by a key (pathlib's paths, by their parts): sorted() and
   sort() without one take its method _snk_sort_key, the order its __lt__ has *)
and own_sort_key loc (t : ty) (kws : A.keyword list) =
  match t with
  | TClass c when not (List.exists (fun (k : A.keyword) -> k.arg = Some "key") kws) && find_method c "_snk_sort_key" <> None ->
    let at desc = A.mk desc loc in
    let x = { A.name = Hidden.key; annotation = None; aloc = loc } in
    let args = { A.posonlyargs = []; args = [ x ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
    { A.arg = Some "key"; kloc = loc;
      value = at (A.Lambda (args, at (A.Call (at (A.Attribute (at (A.Name Hidden.key), "_snk_sort_key")), [], [])))) } :: kws
  | _ -> kws

(* Whether [a] and [b] are objects of one class with an __eq__ of its own (or of one below the
   other), one of them maybe None (or None) *)
and optional_eq (a : ty) (b : ty) =
  let part = function
    | TClass c -> Some (Some c, false)
    | TOptional (TClass c) | TUnion ([ TClass c; TNone ] | [ TNone; TClass c ]) -> Some (Some c, true)
    | TNone -> Some (None, true)
    | _ -> None in
  let own (c : cls) = not (c.cbuiltin || c.chost <> None || is_protocol c || is_typeddict c) && Dunders.rop_methods c "__eq__" <> [] in
  (not (dynamic_now ()))
  && match (part a, part b) with
  | Some (Some c, o), Some (Some d, o') -> (o || o') && (own c || own d) && (let c = generic_of c and d = generic_of d in subclass c d || subclass d c)
  | Some (Some c, _), Some (None, _) | Some (None, _), Some (Some c, _) -> own c
  | _ -> false

(* `a == b` of those: the objects' == where neither is None, else whether both are (the class's __eq__
   must begin by answering NotImplemented or False for None, which CPython asks it) *)
and compare_optional fs loc op (x : expr) (y : expr) =
  let hold k (e : expr) =
    let v = new_var (Hidden.part (Printf.sprintf "compared_%d" k) loc) e.ty in
    Hashtbl.replace fs.vars v.vname v;
    Hashtbl.replace fs.local_names v.vname ();
    (v, if e.e = None_ then [] else [ mk_stmt (Assign (v, e)) loc ]) in
  let may_be_none (t : ty) = match t with TOptional _ | TUnion _ -> true | _ -> false in
  List.iter (fun (t : ty) ->
      match t with
      | TClass c | TOptional (TClass c) | TUnion ([ TClass c; TNone ] | [ TNone; TClass c ]) ->
        Closed_world.check (Printf.sprintf "eq:%s:None:%s" c.cname c.cmod) (fun () ->
            Option.iter (fun (k : cls) ->
                error loc "%s with a value that may be None asks %s.__eq__, which is not known to answer NotImplemented or False for None: not supported yet (begin it with `if not isinstance(other, %s): return NotImplemented`)"
                  (if op = A.Eq then "==" else "!=") k.cname k.cname) (Dunders.eq_other_type (TClass c) TNone))
      | _ -> ()) [ x.ty; y.ty ];
  let a, first = hold 0 x in
  let b, second = hold 1 y in
  let name (v : var) = a_name v.vname loc in
  let none = A.mk (A.Constant A.None_) loc in
  let is_none v = a_cmp (name v) A.Is none loc in
  let test (v : var) (e : expr) = if e.ty = TNone then A.mk (A.Constant (A.Bool true)) loc else if may_be_none e.ty then is_none v else A.mk (A.Constant (A.Bool false)) loc in
  let nones = a_cmp (test a x) op (test b y) loc in
  let answer =
    if x.ty = TNone || y.ty = TNone then nones
    else
      let either = List.filter_map (fun (v, (e : expr)) -> if may_be_none e.ty then Some (is_none v) else None) [ (a, x); (b, y) ] in
      A.mk (A.IfExp (a_or either loc, nones, a_cmp (name a) op (name b) loc)) loc in
  let saved = fs.narrowed in
  let r, last = hold 2 (check_expr fs answer) in
  fs.narrowed <- saved;
  mk (Comp (first @ second @ last, r)) TBool loc

(* The methods `a == b` asks, of an [a] and a [b] no object is both of, in their order: the $eq_object (Eq_object) of the
   classes whose __eq__ may answer for a value of the other type; None where there is none, or one is not asked so yet *)
and eq_asks ~ne (a : ty) (b : ty) =
  let one t other = match t with
    | TClass c -> (
      let written = Dunders.eq_written c in
      if written = [] || List.for_all (fun (_, m) -> Dunders.declines_type other m) written then `Declines
      else if List.for_all (fun (_, m) -> Dunders.declines_type ~or_false:true other m) written then `No
      else match find_method c Eq_object.name with
        | Some m when not (ne && Dunders.rop_methods c "__ne__" <> []) && not (List.exists (fun (k, _) -> Eq_object.related k c) !Eq_object.failed) -> `Ask m
        | _ -> `Other)
    | _ -> `Declines in
  match one a b, one b a with
  | `Ask m, (`Declines | `No) -> Some (Some m, None)
  | `Ask m, `Ask k -> Some (Some m, Some k)
  | `Declines, `Ask k -> Some (None, Some k)
  | `No, `Ask _ -> Some (None, None)   (* (False is an answer: the other is not asked) *)
  | _ -> None

(* x == y (x != y) by those: the first one's answer, the other's where it declines, and False where that does too *)
and eq_asked fs loc op (x : expr) (y : expr) (first, second) =
  bind_first ~always:true fs "compared" loc x (fun x ->
      bind_first ~always:true fs "compared_with" loc y (fun y ->
          let ask (m : meth) (a : expr) (b : expr) otherwise =
            Eq_object.asked := m.mcls :: !Eq_object.asked;
            let b = if b.ty = TBool && Eq_object.bool_as_int m then mk (IfExp (b, mk (Int 1L) TInt loc, mk (Int 0L) TInt loc)) TInt loc else b in
            let call = mk (Call (Method m, [ a; to_any loc b ], [ 0; 1 ])) m.msig.ret loc in
            bind_first ~always:true fs "asked" loc call (fun r ->
                let member = match m.msig.ret with TUnion ts -> Option.get (List.find_index (( = ) TBool) ts) | _ -> assert false in
                mk (IfExp (mk (IsNone (r, true)) TBool loc, otherwise (), mk (UnionGet (r, member)) TBool loc)) TBool loc) in
          let no () = mk (Bool false) TBool loc in
          let equal = match first, second with
            | Some m, Some k -> ask m x y (fun () -> ask k y x no)
            | Some m, None -> ask m x y no
            | None, Some k -> ask k y x no
            | None, None -> no () in
          if op = A.NotEq then mk (Not equal) TBool loc else equal))

(* Whether one side of a comparison is a union with a class whose own __eq__ a value of another member, or of the other
   side, is given to: compared member by member *)
and union_asks (a : ty) (b : ty) =
  let members = function TUnion ts -> ts | TOptional t -> [ t; TNone ] | t -> [ t ] in
  let several = function TUnion ts -> List.length (List.filter (fun t -> t <> TNone) ts) > 1 | _ -> false in
  (several a || several b) && not (dynamic_now ())
  && (match (a, b) with (TAny, _ | _, TAny) -> false | _ -> true)
  && List.exists (function TClass c -> find_method c "__eq__" <> None && not (c.cbuiltin || c.chost <> None || is_protocol c) | _ -> false) (members a @ members b)

and eq_of_members fs loc op (x : expr) (y : expr) =
  let each (x : expr) k = match x.ty with
    | TUnion ts ->
      let member i t = if t = TNone then mk None_ TNone loc else mk (UnionGet (x, i)) t loc in
      let rec chain = function
        | [] -> assert false
        | [ (i, t) ] -> k (member i t)
        | (i, t) :: rest ->
          let test = mk (match t with TNone -> IsNone (x, true) | _ -> IsInstance (x, i)) TBool loc in
          mk (IfExp (test, k (member i t), chain rest)) TBool loc in
      chain (List.mapi (fun i t -> (i, t)) ts)
    | _ -> k x in
  let number = function TInt | TFloat | TBool -> true | _ -> false in
  let builtin = function TInt | TFloat | TBool | TStr | TBytes | TNone -> true | _ -> false in
  bind_first ~always:true fs "left" loc x (fun x ->
      bind_first ~always:true fs "right" loc y (fun y ->
          each x (fun a -> each y (fun b ->
              if a.ty = TNone && b.ty = TNone then mk (Bool (op = A.Eq)) TBool loc
              else if builtin a.ty && builtin b.ty && not (equal_ty a.ty b.ty || (number a.ty && number b.ty)) then mk (Bool (op = A.NotEq)) TBool loc
              else match a.ty, b.ty with
                | TClass c, TClass d when plain_identity c && plain_identity d ->
                  (* object's __eq__: the same object *)
                  List.iter (fun t -> compared_by_identity t (fun () ->
                      error loc "== on %s is not supported yet: a class below it defines __eq__, which would compare them" (ty_name t))) [ a.ty; b.ty ];
                  if subclass c d || subclass d c then
                    let same = call_rt (runtime ~allocates:nothing ~level:Pure ~escape:ArgsPrinted (CFunc "snakehead::same_object")) TBool loc [ a; b ] in
                    if op = A.NotEq then mk (Not same) TBool loc else same
                  else mk (Bool (op = A.NotEq)) TBool loc
                | _ -> compare_checked fs loc [ op ] [ a; b ]))))

(* A class of the program whose objects are compared by identity: no __eq__ and no __ne__ written or generated *)
and plain_identity (c : cls) =
  not (c.cbuiltin || c.chost <> None || c.value || is_protocol c || is_typeddict c || is_namedtuple c || has_gen_eq c)
  && find_method c "__eq__" = None && find_method c "__ne__" = None

(* Whether [a] and [b], one an object of a class with an __eq__, are types no value has both of *)
and eq_apart (a : ty) (b : ty) =
  let script = function TClass c -> not (c.cbuiltin || c.chost <> None || is_protocol c || is_typeddict c || is_namedtuple c || is_frame_summary c || Dunders.as_dict (TClass c) <> None) | _ -> false in
  let compares t = match t with TClass c -> script t && (Dunders.find t "__eq__" <> None || c.dataclass || has_gen_eq c) | _ -> false in
  let plain = function TInt | TFloat | TBool | TStr | TBytes | TList _ | TDict _ | TSet _ | TTuple _ | TTupleOf _ | TEnum _ -> true | t -> script t in
  let related = match (a, b) with
    | TClass c, TClass d -> let c = generic_of c and d = generic_of d in subclass c d || subclass d c
    | _ -> false in
  (not (dynamic_now ())) && (compares a || compares b) && plain a && plain b && not related

(* Whether objects of a [t] are ordered by a method of their class (or by the order @dataclass
   makes), and the function value `lambda a, b: a < b` (or >) that a sort of them calls *)
and object_order (t : ty) =
  match t with
  | TClass c when not (c.cbuiltin || c.chost <> None || is_protocol c || is_typeddict c || is_namedtuple c) ->
    c.dorder || List.exists (fun n -> Dunders.find t n <> None) [ "__lt__"; "__gt__" ]
  | _ -> false

(* The same of a type parameter bound by Ordered, which may stand for such a class (Ordered_args
   takes the function out again where the program gives it none) *)
and sorted_by_method (t : ty) =
  object_order t || (match t with TVar n -> bound_of n = Some TOrdered | _ -> false)

and order_lambda (loc : A.loc) op =
  (* (one column on: a closure is named by its place) *)
  let at = { loc with col = loc.col + 1 } in
  let arg n = { A.name = n; annotation = None; aloc = at } in
  let args = { A.posonlyargs = []; args = [ arg Hidden.left; arg Hidden.right ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
  A.mk (A.Lambda (args, a_cmp (a_name Hidden.left at) op (a_name Hidden.right at) at)) at

and order_fn fs (loc : A.loc) (t : ty) op = check_expr fs ~expected:(TFunc ([ t; t ], TBool)) (order_lambda loc op)

and builtin_sorted fs loc args kws =
  match args with
  | [ a ] when kws <> [] -> taken_after fs loc a (List.map (fun (k : A.keyword) -> k.value) kws) (fun a -> sorted_of fs loc [ a ] kws)
  | _ -> sorted_of fs loc (List.map (as_list_arg fs) args) kws

and sorted_of fs loc args kws =
  match List.map as_seq_keys (simple_args fs loc "sorted" args [] 1) with
  | [ { ty = TSet (TEnum en) | TFrozenSet (TEnum en); _ } ] -> error loc "sorting %s members is not supported: an Enum has no order" en.ename
  | [ ({ ty = TSet t | TFrozenSet t; _ } as x) ] when set_sortable t ->
    if kws <> [] then error loc "sorted() of a set takes no keyword arguments yet";
    call_builtin Sorted (TList t) loc [ x ]
  | [ ({ ty = TList t; _ } as x) ] when List.exists (fun (k : A.keyword) -> k.arg = Some "key") (own_sort_key loc t kws) ->
    let key, reverse, order = sort_kws fs loc t (own_sort_key loc t kws) in
    call_rt_ (runtime ~fails:true ~allocates:(Some "allocates a list") (CFunc "snakehead::sorted_by")) (TList t) loc [ x; Option.get key; reverse ] (0 :: order)
  | [ ({ ty = TList t; _ } as x) ] when sorted_by_method t ->
    let less = order_fn fs loc t A.Lt in
    call_rt (key_runtime "snakehead::sorted_less") (TList t) loc [ x; less; sort_reverse fs loc kws ]
  | [ ({ ty = TList t; _ } as x) ] when sortable t ->
    call_rt (runtime ~allocates:(Some "allocates a list") (CFunc "snakehead::sorted")) (TList t) loc [ x; sort_reverse fs loc kws ]
  | [ { ty = TList t; _ } ] when value_ordered t -> sorted_of fs loc args (value_key loc :: kws)
  | [ x ] -> error loc "sorted() of a %s is not supported yet" (ty_name x.ty)
  | _ -> assert false

and objects_min_max fs loc which t (xs : expr) default =
  let first = order_fn fs loc t (if which = "min" then A.Lt else A.Gt) in
  call_rt (key_runtime ("snakehead::list_" ^ which ^ "_less")) t loc (xs :: first :: default)

(* min() and max() without keywords: of one list, or of several values *)
and builtin_min_max fs loc which args =
  let xs = match args with
    | [ a ] -> [ as_seq_keys (check_expr fs (as_list_arg fs a)) ]
    | _ -> List.map (fun a -> check_expr fs a) args in   (* each argument kept as it is: max(t, u) gives t or u *)
  List.iter (fun x -> no_any x (Printf.sprintf "passing it to %s()" which)) xs;
  match xs with
  | [ ({ ty = TList t; _ } as x) ] when sorted_by_method t -> objects_min_max fs loc which t x []
  | first :: _ :: _ when sorted_by_method first.ty && List.for_all (fun (x : expr) -> equal_ty x.ty first.ty) xs ->
    (* min(a, b) as min([a, b]) *)
    objects_min_max fs loc which first.ty (mk (ListLit xs) (TList first.ty) loc) []
  | [ ({ ty = TList t; _ } as x) ] when sortable t ->
    call_rt (runtime ~allocates:nothing ~fails:true (CFunc ("snakehead::list_" ^ which))) t loc [ x ]
  | [ { ty = TList t; _ } ] when value_ordered t -> min_max_kws fs loc which args [ value_key loc ]
  | [ x ] -> error loc "%s() of a %s is not supported yet" which (ty_name x.ty)
  | [] -> error loc "%s() needs arguments" which
  | first :: _ when (match first.ty with TList _ | TTupleOf _ -> sortable first.ty | _ -> false) ->
    (* max(a, b) of lists: the first that compares greatest, as CPython walks them (T deduced) *)
    List.iter (fun (x : expr) -> if not (equal_ty x.ty first.ty) then
                  error x.loc "%s() mixing %s and %s is not supported" which (ty_name first.ty) (ty_name x.ty)) xs;
    let f = runtime ~allocates:nothing (CFunc ("snakehead::" ^ which ^ "_of")) in
    List.fold_left (fun acc x -> call_rt f first.ty loc [ acc; x ]) first (List.tl xs)
  | first :: _ when List.exists (fun x -> fixed_int_of x <> None) xs ->
    (* max(u8(200), u8(100)) is a u8: CPython gives the argument itself back *)
    let xs = List.map unwiden xs in
    let first = List.hd xs in
    List.iter (fun (x : expr) -> if not (equal_ty x.ty first.ty) then
                  error x.loc "%s() mixing %s and %s: CPython gives either object back, so convert one" which (ty_name first.ty) (ty_name x.ty)) xs;
    let f = runtime ~allocates:nothing (CFunc ("snakehead::" ^ which ^ "_of")) in   (* T deduced: both are the fixed type *)
    List.fold_left (fun acc x -> call_rt f first.ty loc [ acc; x ]) first (List.tl xs)
  | first :: _ ->
    (* CPython keeps the argument itself: mixed int and float would give either type *)
    if not (List.mem first.ty [ TInt; TFloat; TStr ]) then error loc "%s() of %s values is not supported yet" which (ty_name first.ty);
    List.iter (fun (x : expr) -> if not (equal_ty x.ty first.ty) then
                  error x.loc "%s() mixing %s and %s: CPython gives either type back" which (ty_name first.ty) (ty_name x.ty)) xs;
    let f = runtime ~allocates:nothing (CFunc ("snakehead::" ^ which ^ "_of<" ^ (match first.ty with TInt -> "snakehead::Int" | TFloat -> "double" | _ -> "snakehead::str") ^ ">")) in
    List.fold_left (fun acc x -> call_rt f first.ty loc [ acc; x ]) first (List.tl xs)

and builtin_sum fs loc args (kws : A.keyword list) =
  let args = match (args, kws) with
    | [ a ], [ { arg = Some "start"; value; _ } ] -> [ a; value ]
    | _, [] -> args
    | _ -> error loc "sum() takes only start=... as a keyword" in
  match args with
  | a :: rest -> taken_after fs loc a rest (fun a -> sum_of fs loc (a :: rest))
  | [] -> sum_of fs loc []

and sum_of fs loc args =
  let one a = let x = check_expr fs a in match x.ty with TArray _ -> as_seq_keys x | _ -> as_seq x in
  let xs = match args with
    | [ a; s ] when s.A.desc = A.List [] -> let x = one a in [ x; (match x.ty with TList (TList _ as t) -> check_expr fs ~expected:t s | _ -> one s) ]
    | _ -> List.map one args in
  (* (Literals, and typing.NewType's, as the numbers they are) *)
  let xs = List.map (fun (x : expr) -> match x.ty with TList (TLiteral (b, _)) -> { x with ty = TList b } | _ -> x) xs in
  match xs with
  (* of objects, by their class's __add__ (and the first by its __radd__, of the int 0), or of lists: added in turn, as CPython does *)
  | ({ ty = TList (TClass _ | TList _); _ } as x) :: start when List.length start < 2 && not (start = [] && (match x.ty with TList (TList _) -> true | _ -> false)) ->
    sum_by_adding fs loc x (List.nth_opt start 0)
  | [ ({ ty = TList TInt; _ } as x) ] -> call_rt (runtime ~allocates:nothing (CFunc "snakehead::list_sum")) TInt loc [ x ]
  | [ ({ ty = TList TInt; _ } as x); ({ ty = TInt; _ } as s) ] -> call_rt (runtime ~allocates:nothing (CFunc "snakehead::list_sum")) TInt loc [ x; s ]
  | [ ({ ty = TList TFloat; _ } as x); ({ ty = TFloat; _ } as s) ] ->
    call_rt (runtime ~allocates:nothing (CFunc "snakehead::list_fsum")) TFloat loc [ x; s ]
  | [ { ty = TList TFloat; _ } ] | [ { ty = TList TFloat; _ }; _ ] ->
    (* SPEC.md 4.3 row 6 (b): CPython's answer for an empty list is the int start (0), which
       a float result cannot hold *)
    error loc "sum() of floats needs a float start: write sum(xs, 0.0) (of an empty list CPython gives back the int start, which a float cannot hold)"
  | [ x ] | [ x; _ ] -> error loc "sum() of a %s is not supported yet (of a list of ints or floats it is)" (ty_name x.ty)
  | _ -> error loc "sum() takes one or two arguments"

and sum_by_adding fs loc (x : expr) (start : expr option) =
  let hidden k = Hidden.part ("sum_" ^ k) loc in
  let items = hidden "items" and acc = hidden "of" and item = hidden "item" in
  List.iter (fun h -> Hashtbl.replace fs.local_names h ()) [ items; acc; item ];
  let name n = a_name n loc in
  let add a b = A.mk (A.BinOp (a, A.Add, b)) loc in
  let hold n (v : expr) ty = mk_stmt (Assign (declare_var fs loc n ty, expect_ty loc ~target:ty v)) loc in
  let held = hold items x x.ty in
  let loop value = check_stmt fs { A.s = A.For (name item, name items, [ a_assign acc value loc ], []); sloc = loc } in
  match start with
  | Some s ->
    let first = hold acc s s.ty in
    let steps = loop (add (name acc) (name item)) in
    mk (Comp ((held :: first :: steps), Option.get (lookup_local fs acc))) s.ty loc
  | None ->
    (* sum(xs) begins with the int 0: that, where there is nothing to add *)
    let t = match x.ty with TList t -> t | _ -> assert false in
    let first = hold acc (mk None_ TNone loc) (Types.union_ty loc [ (loc, t); (loc, TNone) ]) in
    let zero = A.mk (A.Constant (A.Int "0")) loc in
    let is_first = a_cmp (name acc) A.Is (A.mk (A.Constant A.None_) loc) loc in
    let steps = loop (A.mk (A.IfExp (is_first, add zero (name item), add (name acc) (name item))) loc) in
    let ty = Types.union_ty loc [ (loc, t); (loc, TInt) ] in
    let sum = expect_ty loc ~target:ty (check_expr fs ~expected:ty (A.mk (A.IfExp (is_first, zero, name acc)) loc)) in
    let out, last = hold_hidden fs loc "sum" loc sum in
    mk (Comp ((held :: first :: steps) @ [ last ], out)) ty loc

and builtin_isinstance fs loc args kws =
  match (args, kws) with
  (* isinstance(x, A | B) *)
  | [ a; ({ desc = A.BinOp (_, A.BitOr, _); _ } as t) ], [] when not (dynamic_now ()) ->
    let rec leaves (t : A.expr) = match t.desc with A.BinOp (l, A.BitOr, r) -> leaves l @ leaves r | _ -> [ t ] in
    builtin_isinstance fs loc [ a; { t with desc = A.Tuple (leaves t) } ] kws
  (* None in such a union, and types.NoneType *)
  | [ a; t ], [] when (match t.desc with A.Constant A.None_ -> true | A.Name "NoneType" -> global_of fs "NoneType" = Some (GTyping "NoneType") | _ -> false) ->
    check_expr fs (A.mk (A.Compare (a, [ A.Is ], [ A.mk (A.Constant A.None_) t.loc ])) loc)
  | [ a; { desc = A.Tuple types; loc = tloc } ], [] ->
    (* isinstance(x, (A, B)): one test per type, on x read once each *)
    let x = check_expr fs a in
    (match (whole x).e with
     | Local _ | Field ({ e = Local _ | Self; _ }, _, _) -> ()
     | Comp _ when walrus_name a != a -> ()   (* the name, after the first test *)
     | _ when dynamic_now () -> ()   (* read again for each type *)
     | _ -> error a.loc "isinstance() with a tuple of types is supported on a local or a field yet");
    if types = [] then error tloc "isinstance() with an empty tuple is not supported";
    (* a str or a bytes that is no member of the union: never, beside one that is (the body checked
       for T = str asks isinstance(x, (str, bytes)) of a `T | Callable[...]`) *)
    let types =
      let named n (t : A.expr) = t.desc = A.Name n && builtin_name fs n in
      let absent t = match x.ty with
        | TUnion ts ->
          (named "str" t && not (List.exists (function TStr | TEnum _ | TLiteral _ -> true | _ -> false) ts))
          || (named "bytes" t && not (List.mem TBytes ts)) || (named "bytearray" t && not (List.mem TByteArray ts))
        | _ -> false in
      match List.filter (fun t -> not (absent t)) types with [] -> types | ts -> ts in
    let tests = List.mapi (fun i t ->
        check_expr fs (A.mk (A.Call (A.mk (A.Name "isinstance") loc, [ (if i = 0 then a else walrus_name a); t ], [])) loc)) types in
    mk (Or tests) TBool loc
  | [ a; t ], [] when dynamic_now () && (match t.desc with
      | A.Name n -> not (builtin_name fs n || (lookup_local fs n = None && match global_of fs n with Some (GClass _ | GEnum _ | GTyping _) -> true | _ -> false))
      | A.Tuple _ -> false
      | _ -> true) ->
    (* the types known when it runs *)
    dyn "builtin:isinstance" TBool loc [ as_bound (check_any fs a); as_bound (check_any fs t) ]
  (* (a defaultdict is a dict too, by its class, and a NamedTuple a tuple: the runtime's question) *)
  | [ a; ({ desc = A.Name ("dict" | "tuple" as n); _ } as t) ], [] when dynamic_now () && builtin_name fs n && dyn_any [ check_expr fs a ] ->
    let x = as_bound (check_expr fs a) in
    let asked = dyn "builtin:isinstance_builtin" TBool loc [ x; mk (Str n) TStr t.loc ] in
    if n = "dict" && plain_read x then mk (Or [ isinstance_one fs loc a t; asked ]) TBool loc else asked
  | [ a; t ], [] -> isinstance_one fs loc a t
  | _ -> error loc "isinstance() takes a value and a type"

(* Whether the type named [n] in an isinstance() is the union member [m] *)
and isinstance_names fs n (m : ty) =
  match (n, m) with
  | "int", TInt | "float", TFloat | "bool", TBool | "str", TStr | "bytes", TBytes | "bytearray", TByteArray
  | "list", TList _ | "dict", TDict _ | "set", TSet _ | "frozenset", TFrozenSet _ | "tuple", (TTuple _ | TTupleOf _) -> true
  | _, TClass c -> (match global_of fs n with Some (GClass d) -> d == generic_of c | _ -> false)
  | _, TEnum en -> (match global_of fs n with Some (GEnum e') -> e' == en | _ -> false)
  | _ -> false

(* A read of a narrowed variable or field as what it is declared to be *)
and whole (x : expr) =
  match x.e with
  | NotNone (({ e = Field _ | Local _; _ } as y), _) | UnionGet (({ e = Field _ | Local _; _ } as y), _)
  | NarrowedAs (({ e = Field _ | Local _; _ } as y), _, None, _) -> y
  | Local v -> { x with ty = v.vty }
  | _ -> x

and isinstance_one fs loc (a : A.expr) (t : A.expr) =
    let x = check_expr fs a in
    (* (what an assignment alone tells of x is not what the test asks: `v = 5`, isinstance(v, int)) *)
    let x = if assigned_read fs x <> None then whole x else x in
    (* a union narrowed to one member, asked for another (`v = 5`, then isinstance(v, str)): the
       union asked, which says no *)
    let x = match x.ty, whole x, t.A.desc with
      | (TInt | TFloat | TBool | TStr | TList _ | TDict _ | TSet _ | TFrozenSet _ | TTuple _ | TClass _ | TEnum _), ({ ty = TUnion ts; _ } as u), A.Name n
        when not (isinstance_names fs n x.ty)
             && (match x.ty with TClass c -> (match global_of fs n with Some (GClass d) -> not (subclass d (generic_of c) || subclass (generic_of c) d) | _ -> true) | _ -> true)
             && List.exists (isinstance_names fs n) ts -> u
      | _ -> x in
    let same_class = match (x.ty, t.A.desc) with
      | TClass c, A.Name n -> (
        match Hashtbl.find_opt fs.menv.globals n with
        | Some (GClass d) -> lookup_local fs n = None && subclass c d
        | _ -> false)
      | _ -> false in
    (* an Any narrowed already (`isinstance(x, int) and not isinstance(x, bool)`): its box *)
    let x = match x.e with Call (Builtin { bk = AnyGet _; _ }, [ y ], _) -> y | _ -> x in
    (* a typed value of dynamic code (a display, a str method's result): as an Any *)
    let x = match x.ty with
      | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TList _ | TTuple _ | TTupleOf _ | TDict _ when dyn_boxable [ x ] -> to_any x.loc x
      | _ -> x in
    (match t.A.desc with
     | A.Name n when (match global_of fs n with Some (GClass p) -> is_protocol p | _ -> false) ->
       error t.A.loc "isinstance() with a Protocol is not supported: it would need the members at run time (Protocols are checked when compiling)"
     | A.Name n when (match global_of fs n with Some (GClass p) -> is_typeddict p | _ -> false) ->
       error t.A.loc "isinstance() with a TypedDict is not allowed (CPython raises TypeError): it is a dict at run time"
     | _ -> ());
    (match x.ty with
     | TClass c | TOptional (TClass c) when is_typeddict c ->
       error a.loc "isinstance() of a TypedDict is not supported: it is a dict at run time, of a type known when compiling"
     | _ -> ());
    (* `isinstance(other, P)` where other is a P (__eq__'s `other: object`): true *)
    if same_class && plain_read x then always (mk (Bool true) TBool loc) x
    else if same_class then (
      match x.ty with
      | TClass { value = false; _ } -> mk (IsNone (x, false)) TBool loc   (* evaluated, and never None *)
      | TClass _ ->
        (* a value: evaluated into a hidden local, then True *)
        let hidden name t = let v = new_var name t in Hashtbl.replace fs.local_names name (); Hashtbl.replace fs.vars name v; v in
        let held = hidden (Hidden.taken loc) x.ty in
        let first = mk_stmt (Assign (held, x)) loc in
        let res = hidden (Hidden.taken_items loc) TBool in
        mk (Comp ([ first; mk_stmt (Assign (res, mk (Bool true) TBool loc)) loc ], res)) TBool loc
      | _ -> error a.loc "isinstance() of a %s, always true, is supported on a name or a field yet" (ty_name x.ty))
    else if x.ty = TAny then begin
      (* an Any: which type its box holds (its descriptor), and the type it narrows to *)
      let nt = match t.A.desc with
        | A.Name "int" -> TInt
        | A.Name "float" -> TFloat
        | A.Name "bool" -> TBool
        | A.Name "str" -> TStr
        | A.Name "list" -> TList TAny
        | A.Name "dict" -> TDict (TStr, TAny)
        | A.Name "bytes" when builtin_name fs "bytes" && not (dynamic_now ()) -> TBytes
        | A.Name "bytearray" when builtin_name fs "bytearray" && not (dynamic_now ()) -> TByteArray
        | A.Name "tuple" when builtin_name fs "tuple" && not (dynamic_now ()) -> TTupleOf TAny
        | A.Name n when (match global_of fs n with Some (GClass _) -> true | _ -> false) -> (
          let c = match global_of fs n with Some (GClass c) -> c | _ -> assert false in
          match unboxable (TClass c) with
          | Some why -> error t.A.loc "isinstance() of an Any with %s: %s" n why
          | None -> TClass c)
        (* a member that dynamic code has given (Enum_twins) *)
        | A.Name n when (match global_of fs n with Some (GEnum en) -> Enum_twins.has_twin en | _ -> false) ->
          (match global_of fs n with Some (GEnum en) -> TEnum en | _ -> assert false)
        | A.Name (("tuple" | "object" | "range" | "type" | "set" | "frozenset" | "bytes" | "bytearray") as n) when dynamic_now () && builtin_name fs n -> TNone
        | _ -> error t.A.loc "isinstance() of an Any takes int, float, bool, str, bytes, bytearray, list, dict, tuple or a class here" in
      match t.A.desc with
      | A.Name n when nt = TNone -> dyn "builtin:isinstance_builtin" TBool loc [ x; mk (Str n) TStr loc ]
      | _ -> call_builtin (AnyIs nt) TBool loc [ x ]
    end else
    match x.ty with
    | TClass c | TOptional (TClass c) when not c.value -> instance_of fs loc x c t
    | _ ->
    let matches (m : ty) = match t.A.desc with A.Name n -> isinstance_names fs n m | _ -> false in
    let ts = match x.ty with
      | TUnion ts -> ts
      (* a value already of that type (a union narrowed to it: a match statement's literal
         pattern after `case int():`): true, as mypy reads it *)
      | ty when matches ty && plain_read x -> []
      | ty -> error a.loc "isinstance() is supported only on an object or a union yet (this is %s)" (ty_name ty) in
    if ts = [] then always (mk (Bool true) TBool loc) x else
    (match List.filter_map (fun (i, m) -> if matches m then Some i else None) (List.mapi (fun i m -> (i, m)) ts) with
     | [ k ] ->
       (match List.nth ts k with TClass c -> may_be_hidden t.A.loc ts c | _ -> ());
       mk (IsInstance (x, k)) TBool loc
     | _ :: _ :: _ as ks ->
       (* several instances of a generic class (Box[int] | Box[str]): any of them *)
       if not (plain_read x) then error a.loc "isinstance() of a %s with a generic class several of its members are instances of is supported on a name or a field yet" (ty_name x.ty);
       mk (Or (List.map (fun k -> mk (IsInstance (x, k)) TBool loc) ks)) TBool loc
     | [] ->
       (* a subclass of a member class (isinstance(v, B) of an `A | int`, B derived from A): the
          member, then the object's class (Narrow.narrowings narrows v to B where both hold) *)
       let d = match t.A.desc with A.Name n -> (match global_of fs n with Some (GClass d) when not d.value && d.tparams = [] -> Some d | _ -> None) | _ -> None in
       let above = match d with
         | Some d -> List.filter_map (fun (i, m) -> match m with TClass c when not c.value && subclass d (generic_of c) -> Some (i, c) | _ -> None)
                       (List.mapi (fun i m -> (i, m)) ts)
         | None -> [] in
       match d, above with
       | Some d, [ (k, c) ] when plain_read x ->
         may_be_hidden t.A.loc ts c;
         mk (And [ mk (IsInstance (x, k)) TBool loc; mk (InstanceOf (mk (UnionGet (x, k)) (TClass c) loc, d)) TBool loc ]) TBool loc
       | Some _, [ _ ] -> error a.loc "isinstance() of a %s with a subclass of a member is supported on a name or a field yet" (ty_name x.ty)
       | Some _, _ :: _ :: _ -> error t.A.loc "isinstance() of a %s with a class derived from several of its members is not supported yet" (ty_name x.ty)
       | _ -> error t.A.loc "isinstance() with a type that is not a member of %s" (ty_name x.ty))

(* type(x): an object's type from its descriptor (TypeOf); a value's of another type known
   when compiling, which reads it only if it has no effect. *)
(* type(x) of the object of a class method *)
and type_of_object loc (x : expr) = mk (TypeOf x) (TType x.ty) loc

and type_of fs loc (a : A.expr) =
  let x = as_bound (check_any fs a) in
  match x.ty with
  | TClass c when is_typeddict c ->
    (* a dict at run time, as CPython's type() says *)
    if not (plain_read x) then error a.loc "type() of a TypedDict is supported on a name or a field yet";
    let t = TDict (TStr, TStr) in
    mk (TypeRef t) (TType t) loc
  | (TClass c | TOptional (TClass c)) when is_protocol c ->
    error a.loc "type() of a %s value is not supported yet: the class of the object stored as one is not known when compiling" c.cname
  | TClass c when not c.value -> mk (TypeOf x) (TType x.ty) loc
  | TOptional (TClass _) -> mk (TypeOf x) (TType x.ty) loc
  | _ when dynamic_now () && not (plain_read x) && dyn_boxable [ x ] -> dyn "builtin:type" TAny loc [ x ]
  | TClass _ | TInt | TFloat | TBool | TStr | TNone | TList _ | TDict _ | TSet _ | TTuple _ | TEnum _ ->
    if not (plain_read x) then error a.loc "type() of a %s is supported on a name, a field or a literal yet" (ty_name x.ty);
    mk (TypeOf x) (TType x.ty) loc
  | _ when dyn_boxable [ x ] -> dyn "builtin:type" TAny loc [ x ]
  | TAny -> any_use a.loc "type() of it"
  | t -> error a.loc "type() of a %s is not supported yet" (ty_name t)

(* hasattr(x, "a") and getattr(x, "a"[, default]) with a constant name (a computed one is
   not supported, SPEC.md 3.4). An attribute x's class has is answered when compiling (x.a);
   one only some of its subclasses have, from x's descriptor: isinstance(x, (S1, S2...)) of
   those subclasses, which narrows x where it holds, and x read as the one subclass for
   getattr (CPython's AttributeError when it is none, without a default). *)
and attr_builtin fs loc n (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "%s() takes no keyword arguments" n;
  try attr_builtin_const fs loc n args
  with Computed (o, name, d) -> reflect_attr fs loc n o name d

and attr_builtin_const fs loc n (args : A.expr list) =
  let o, attr, default = match (n, args) with
    | _, [ o; { desc = A.Constant (A.Str a); _ } ] -> (o, a, None)
    | "getattr", [ o; { desc = A.Constant (A.Str a); _ }; d ] -> (o, a, Some d)
    | _, [ o; name ] -> raise (Computed (o, name, None))
    | "getattr", [ o; name; d ] -> raise (Computed (o, name, Some d))
    | _ -> error loc "%s() takes an object and an attribute name%s" n (if n = "getattr" then ", and maybe a default" else "") in
  let x = as_bound (check_any fs o) in
  let c = match x.ty with
    | TClass c | TOptional (TClass c) -> c
    | TAny -> any_use o.loc (n ^ "() of it")
    | t -> error o.loc "%s() of a %s is not supported yet (of an object it is)" n (ty_name t) in
  structural_attr_check o.loc n c attr;
  let plain_obj () = if not (plain_read x) then error o.loc "%s() is supported on a name or a field yet" n in
  let optional = match x.ty with TOptional _ -> true | _ -> false in
  ensure_fields fs.menv c ~reader:fs;
  (* a field may not be set yet (item 6): HasField tests it, where it can be unset (the
     lowering knows, Hir.has_field_static); otherwise it is True, or x is not None *)
  let field = if has_class_value c attr then None else find_field c attr in
  let is_set ~opt = match field with
    | Some f -> mk (HasField (x, f, opt)) TBool loc
    | None -> if opt then mk (IsNone (x, false)) TBool loc else mk (Bool true) TBool loc in
  if has_attribute c attr then begin
    match (n, default) with
    | "hasattr", _ -> plain_obj (); is_set ~opt:optional
    | _, Some d when optional ->
      plain_obj ();
      let v = field_access fs loc (mk (NotNone (x, Passed)) (TClass c) loc) attr in
      let d = expect_ty d.loc ~target:v.ty (check_expr fs ~expected:v.ty d) in
      if not (plain_read d) then error d.loc "getattr()'s default is supported as a name, a field or a literal yet";
      mk (IfExp (is_set ~opt:true, v, d)) v.ty loc
    | _, Some d ->
      let d' = check_expr fs d in
      if not (plain_read d') then error d.loc "getattr()'s default is supported as a name, a field or a literal yet";
      let v = field_access fs loc x attr in
      (* the default where the field is not set yet, when it is of the field's type *)
      (match field with
       | Some _ when plain_read x && Types.assignable ~target:v.ty d'.ty ->
         let d' = expect_ty d.loc ~target:v.ty (check_expr fs ~expected:v.ty d) in
         mk (IfExp (is_set ~opt:false, v, d')) v.ty loc
       | _ -> v)
    | _ -> field_access fs loc x attr
  end else begin
    let ds = subclasses_with fs loc c attr in
    plain_obj ();
    attr_checks := (!Syntax.Diag.file, loc, c, attr, ds) :: !attr_checks;
    (* an object of the subclass, whose field may not be set yet (item 6) *)
    let of_sub d =
      let i = mk (InstanceOf (x, d)) TBool loc in
      match find_field d attr with
      | Some f -> mk (And [ i; mk (HasField (mk (NarrowedAs (x, d, None, Passed)) (TClass d) loc, f, false)) TBool loc ]) TBool loc
      | None -> i in
    match (n, ds, default) with
    | "hasattr", [ d ], _ -> of_sub d
    | "hasattr", _, _ -> mk (Or (List.map of_sub ds)) TBool loc
    | _, [ d ], None -> field_access fs loc (mk (NarrowedAs (x, d, Some attr, Passed)) (TClass d) loc) attr
    | _, [ d ], Some dflt ->
      let v = field_access fs loc (mk (NarrowedAs (x, d, Some attr, Passed)) (TClass d) loc) attr in
      let dv = expect_ty dflt.loc ~target:v.ty (check_expr fs ~expected:v.ty dflt) in
      if not (plain_read dv) then error dflt.loc "getattr()'s default is supported as a name, a field or a literal yet";
      mk (IfExp (of_sub d, v, dv)) v.ty loc
    | _ ->
      error loc "getattr(x, %S) where %s classes derive from %s with it (%s) is not supported yet: test isinstance() first" attr
        (string_of_int (List.length ds)) c.cname (String.concat ", " (List.map (fun (d : cls) -> d.cname) ds))
  end

(* setattr(x, "a", v), a statement: x.a = v, through x read as the one subclass with the
   attribute when x's class has none (an AttributeError when x is not one). *)
and setattr_stmt fs loc (o : A.expr) attr (v : A.expr) =
  let x = as_bound (check_any fs o) in
  if not (plain_read x) then error o.loc "setattr() is supported on a name or a field yet";
  let c = match x.ty with
    | TClass c -> c
    | TOptional (TClass _) -> error o.loc "this value may be None: test `is not None` first"
    | TAny -> any_use o.loc "setattr() of it"
    | t -> error o.loc "setattr() of a %s is not supported yet (of an object it is)" (ty_name t) in
  structural_attr_check o.loc "setattr" c attr;
  ensure_fields fs.menv c ~reader:fs;
  if has_attribute c attr then assign_field fs loc (A.mk (A.Attribute (o, attr)) o.loc) attr v
  else begin
    let ds = subclasses_with fs loc c attr in
    attr_checks := (!Syntax.Diag.file, loc, c, attr, ds) :: !attr_checks;
    match ds with
    | [ d ] -> (
      match find_field d attr with
      | Some fld ->
        if d.frozen then error loc "%s is frozen" d.cname;
        fs.narrowed <- drop_field attr fs.narrowed;
        let obj = mk (NarrowedAs (x, d, Some attr, Passed)) (TClass d) loc in
        let fty = member_ty d fld.fty in
        let value = expect_ty v.loc ~target:fty (check_expr fs ~expected:fty v) in
        [ mk_stmt (SetField (obj, d, fld, value)) loc ]
      | None -> error loc "setattr(x, %S) of a method is not supported" attr)
    | _ ->
      error loc "setattr(x, %S) where %d classes derive from %s with it is not supported yet: test isinstance() first" attr
        (List.length ds) c.cname
  end

(* -- jobs: concurrent.futures's InterpreterPoolExecutor (SPEC.md 5.3; runtime/include/snakehead/jobs.hpp) -- *)

(* InterpreterPoolExecutor(max_workers=None): max_workers an int (CPython's ValueError for one
   <= 0) or None, the default (the runtime's default_max_workers()). CPython's other parameters
   (thread_name_prefix, initializer, initargs) are not supported. *)
and executor_new fs loc (args : A.expr list) (kws : A.keyword list) =
  let workers =
    match (args, kws) with
    | [], [] -> None
    | [ a ], [] -> Some a
    | [], [ { arg = Some "max_workers"; value; _ } ] -> Some value
    | _, ks when List.exists (fun (k : A.keyword) -> k.arg <> Some "max_workers") ks ->
      let k = List.find (fun (k : A.keyword) -> k.arg <> Some "max_workers") ks in
      error loc "InterpreterPoolExecutor(%s=...) is not supported (only max_workers)" (Option.value k.arg ~default:"**")
    | _ -> error loc "InterpreterPoolExecutor() takes max_workers alone (thread_name_prefix, initializer and initargs are not supported)" in
  match workers with
  | None | Some { desc = A.Constant A.None_; _ } -> call_builtin ExecutorNew TExecutor loc []
  | Some a ->
    let x = check_expr fs ~expected:TInt a in
    (match x.ty with
     | TInt | TBool -> ()
     | t -> error a.loc "max_workers is an int or None here, not a %s" (ty_name t));
    call_builtin ExecutorNew TExecutor loc [ x ]

(* executor.submit(fn, *args) and executor.shutdown(wait=True). *)
and executor_method fs loc (ex : expr) attr (args : A.expr list) (kws : A.keyword list) =
  match attr with
  | "submit" -> executor_submit fs loc ex args kws
  | "shutdown" -> (
    let wait =
      match (args, kws) with
      | [], [] -> None
      | [ w ], [] | [], [ { arg = Some "wait"; value = w; _ } ] -> Some w
      | _, ks when List.exists (fun (k : A.keyword) -> k.arg = Some "cancel_futures") ks ->
        error loc "shutdown(cancel_futures=...) is not supported: a queued job always runs"
      | _ -> error loc "InterpreterPoolExecutor.shutdown() takes wait alone" in
    let w = match wait with
      | None -> mk (Bool true) TBool loc
      | Some w -> expect_ty w.loc ~target:TBool (check_expr fs ~expected:TBool w) in
    call_builtin (JobOp "shutdown") TNone loc [ ex; w ])
  | "map" -> error loc "InterpreterPoolExecutor.map() is not supported yet: submit each call and take the results in order"
  | _ -> error loc "\"InterpreterPoolExecutor\" has no attribute \"%s\" (it has submit() and shutdown())" attr

(* executor.submit(fn, *args): runs a module function on another thread, on a heap of its own;
   its arguments are sendable values, copied into that heap. *)
and executor_submit fs loc (ex : expr) (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "submit() takes no keyword arguments here (keyword arguments of the function are not supported yet)";
  match args with
  | ({ desc = A.Lambda _; _ } as fa) :: _ ->
    error fa.loc
      "submit() takes a module-level function by its name: a job reaches nothing of its caller's, so not a lambda"
  | fa :: rest ->
    let fx = check_expr fs fa in
    let fn = match fx.e with
      | FuncRef fn when fn.extern = None -> fn
      | FuncRef _ -> error fa.loc "submit() takes a function of the program, not a host function"
      | GenericRef _ -> error fa.loc "submit() of a generic function is not supported yet: write a function of the types it takes"
      | _ ->
        error fa.loc
          "submit() takes a module-level function by its name: a job reaches nothing of its caller's, so not a lambda, a nested function, a method or a function value"
    in
    if fn.generator <> None || fn.fast.is_async then
      error fa.loc "submit() takes an ordinary function, not a generator or an async def";
    let ps = fn.fsig.params in
    List.iter (fun (p : param) ->
        if p.pkind <> Positional && p.pkind <> PosOnly then
          error fa.loc "submit() of %s: its parameter %s is not positional (not supported yet)" fn.name p.pname) ps;
    List.iter (fun (a : A.expr) ->
        match a.desc with
        | A.Starred _ -> error a.loc "submit(%s, *args): unpacking arguments at a submit is not supported yet; pass each argument" fn.name
        | _ -> ()) rest;
    if List.length rest <> List.length ps then
      error loc "submit(%s, ...) passes %d argument(s); %s takes %d (each is passed, defaults are not used yet)" fn.name
        (List.length rest) fn.name (List.length ps);
    let sendable (a : A.expr) (p : param) t =
      match sendable_why t with
      | None -> ()
      | Some why ->
        error a.loc "submit(): parameter %s of %s is a %s, which is not sendable (%s): a job takes ints, floats, bools, strs, None, fixed-width numbers, Enums, and tuples and unions of them, copied into its heap; pass a copy of the data in one of these (a tuple of a list's items)"
          p.pname fn.name (ty_name t) why in
    if implicit_func fn then begin
      (* an inference run: the function's instance for the arguments' types, as a call's *)
      let fkey = fn.fmod ^ "." ^ fn.name in
      let tys = implicit_args ~fkey fs loc fn.name ps rest [] in
      List.iteri (fun i t -> sendable (List.nth rest i) (List.nth ps i) t) tys;
      let r = template_instance loc ~fkey ~name:fn.name ~menv:(module_menv fs fn.fmod) ~mod_name:fn.fmod ~self_cls:None
          ~in_init:false ~body:fn.fast.body ~params:ps ~is_gen:false tys in
      call_builtin JobSubmit (TJob r) loc [ ex; fx ]
    end else
      let xs = List.map2 (fun (a : A.expr) (p : param) ->
          sendable a p p.pty;
          expect_ty a.loc ~target:p.pty (check_expr fs ~expected:p.pty a)) rest ps in
      call_builtin JobSubmit (TJob fn.fsig.ret) loc (ex :: fx :: xs)
  | [] -> error loc "submit() takes a function and its arguments"

(* Why a value of type [t] cannot be sent to a job (None: it can). Sendable values are
   immutable and copied into the job's heap (snakehead::send): their copy is the value. *)
and sendable_why (t : ty) =
  match t with
  | TInt | TFloat | TBool | TStr | TNone | TFixed _ | TEnum _ | TLiteral _ -> None
  | TTuple ts | TUnion ts -> List.find_map sendable_why ts
  | TTupleOf t -> sendable_why t
  | TList _ | TDict _ | TSet _ -> Some "it can be changed"
  | TClass _ -> Some "an object; frozen dataclasses come in a later step"
  | TFrozenSet _ -> Some "a frozenset comes in a later step"
  | TOptional _ -> Some "an object or None"
  | _ -> Some "it is not a value that can be copied"

(* -- reflection (step 1; COMPILER.md, Reflection) ------------------------------ *)

(* A reflective call: the runtime's snakehead::reflect::[op]; the program reflects from here on
   (every class gets a member table, Reflect_tables). *)
and reflect_call op ?t ty loc args =
  program_reflects := true;
  call_builtin (Reflect (op, t)) ty loc args

(* The object a reflective operation [what] reads by name: of a class (its dynamic descriptor
   holds the table), not None, not an Any that is not narrowed, not a str or a number (B3). *)
and reflect_object fs what (o : A.expr) =
  let x = as_bound (check_any fs o) in
  (match x.ty with
   | TClass c when is_typeddict c ->
     error o.loc "%s of a TypedDict: it is a dict at run time, and its keys are not attributes" what
   | TClass c when is_protocol c ->
     error o.loc "%s of a Protocol value is not supported: the object is stored behind a wrapper, whose type is not the object's" what
   | TClass c when c.value ->
     error o.loc "%s of a %s, a value struct, is not supported yet (reflection's step 2 reads value structs by name)" what c.cname
   | TClass c when c.tparams <> [] || is_instance_cls c ->
     error o.loc "%s of an instance of the generic class %s is not supported yet" what (generic_of c).cname
   | TClass c when Reflect_types.is_runtime_class c || c.cbuiltin ->
     error o.loc "%s of a %s is not supported" what c.cname
   | TClass c ->
     no_object_values o.loc what c;
     reflect_checks := (!Syntax.Diag.file, o.loc, what, c) :: !reflect_checks
   | TOptional (TClass _) -> error o.loc "this value may be None: test `is not None` first (%s of None would answer for None)" what
   | TAny -> any_use o.loc (what ^ " of it")
   | t ->
     error o.loc "%s of a %s is not supported: a computed name is read on an object of a class (CPython's answers for built-in values are not kept)" what
       (ty_name t));
  x

(* The attribute name of a computed getattr/hasattr/setattr: a str. *)
and reflect_name fs (n : A.expr) =
  let x = widen (check_expr fs ~expected:TStr n) in
  if x.ty <> TStr then error n.loc "an attribute name must be a str, not %s" (ty_name x.ty);
  x

(* hasattr(o, name), getattr(o, name) and getattr(o, name, default) with a computed name: the
   answer of o's class's member table, through o's descriptor (4.3); a value boxed as Any. *)
and reflect_attr fs loc n (o : A.expr) (name : A.expr) (default : A.expr option) =
  let x = reflect_object fs (n ^ "() with a computed name") o in
  let nm = reflect_name fs name in
  match (n, default) with
  | "hasattr", _ -> reflect_call "hasattr" TBool loc [ x; nm ]
  | _, None -> reflect_call "getattr" TAny loc [ x; nm ]
  | _, Some d ->
    let dv = to_any d.loc (as_bound (check_expr fs ~expected:TAny d)) in
    reflect_call "getattr_or" TAny loc [ x; nm; dv ]

(* setattr(o, name, value) with a computed name: a strict store (R4), the value checked against
   the field's type at run time; through the field's own store (its write barrier). *)
and reflect_setattr fs loc (o : A.expr) (name : A.expr) (v : A.expr) =
  let x = reflect_object fs "setattr() with a computed name" o in
  let c = match x.ty with TClass c | TOptional (TClass c) -> c | _ -> Exceptions.base_exc in
  List.iter (fun (k : cls) ->
      List.iter (fun (m : meth) ->
          if is_user_property m && property_setter m <> None && (subclass k c || subclass c k) then
            error loc "setattr() with a computed name of an object that may have the property %s.%s, which has a setter, is not supported yet: write x.%s = v"
              k.cname m.mname m.mname) k.methods) !all_classes;
  let nm = reflect_name fs name in
  let value = to_any v.loc (as_bound (check_expr fs ~expected:TAny v)) in
  [ mk_stmt (ExprStmt (reflect_call "setattr" TNone loc [ x; nm; value ])) loc ]

(* A class named as the argument of fields(): its descriptor, the class-level answer. *)
and reflect_class_arg fs (a : A.expr) =
  match a.desc with
  | A.Name n when lookup_local fs n = None && (match global_of fs n with Some (GClass _) -> true | _ -> false) -> (
    match global_of fs n with
    | Some (GClass c) ->
      if c.tparams <> [] then error a.loc "fields() of the generic class %s is not supported yet" c.cname;
      if is_typeddict c || is_protocol c then error a.loc "fields() of %s, a %s, is not supported" c.cname (if is_protocol c then "Protocol" else "TypedDict");
      Some (c, mk (TypeRef (TClass c)) (TType (TClass c)) a.loc)
    | _ -> None)
  | _ -> None

(* The class or object fields() describes: a class by name, or an object of a class (its
   dynamic descriptor; a value struct's own, which its values do not carry). *)
and fields_arg fs what (a : A.expr) =
  match reflect_class_arg fs a with
  | Some r -> r
  | None -> (
    let x = as_bound (check_any fs a) in
    match x.ty with
    | TClass c when c.value -> (c, mk (TypeRef (TClass c)) (TType (TClass c)) a.loc)
    | _ ->
      let x = reflect_object fs what a in
      match x.ty with TClass c -> (c, x) | _ -> assert false)

(* Whether [c], a class above it or one below it is a dataclass: dataclasses.fields() of a [c]
   may then succeed (CPython's TypeError otherwise, always). *)
and dataclass_reachable (c : cls) =
  let rec up (k : cls option) = match k with Some k -> (generic_of k).dataclass || up k.base | None -> false in
  let rec down (k : cls) = (generic_of k).dataclass || List.exists down (generic_of k).subclasses in
  up (Some c) || down c

(* dataclasses.fields(x): the dataclass fields of x's class (a class, or an object's dynamic
   class), as a tuple of Field records with name, init, repr, compare, hash, kw_only and
   metadata. *)
and dc_fields_call fs loc args kws =
  if kws <> [] then error loc "fields() takes no keyword arguments";
  let a = match args with [ a ] -> a | _ -> error loc "fields() takes one dataclass or dataclass instance" in
  let c, x = fields_arg fs "dataclasses.fields()" a in
  if not (dataclass_reachable c) then
    error a.loc "fields() of %s, which is not a dataclass: CPython raises TypeError (must be called with a dataclass type or instance)" c.cname;
  reflect_call (match x.ty with TType _ -> "dc_fields_of" | _ -> "dc_fields") (TTupleOf (TClass Reflect_types.dc_field)) loc [ x ]

(* The type a snakehead.reflect function takes as its argument [t] (a type[T] form, 4.2): int,
   float, bool, str, a class, an Enum, a fixed-width type. *)
and reflect_type fs what (t : A.expr) =
  let ty = match t.desc with
    | A.Name _ | A.Attribute _ -> (try ann_ty fs.menv t with Syntax.Diag.Error _ -> TNone)
    | _ -> TNone in
  match ty with
  | TInt | TFloat | TBool | TStr | TEnum _ | TFixed _ -> ty
  | TClass c when c.value && what = "tag" -> ty
  | TClass c when c.value -> error t.loc "%s of a value struct (%s) is not supported yet (reflection's step 2)" what c.cname
  | TClass c when c.tparams <> [] || is_instance_cls c || is_protocol c || is_typeddict c || Reflect_types.is_runtime_class c ->
    error t.loc "%s with %s is not supported" what c.cname
  | TClass _ when what = "tag" || what = "tags" -> error t.loc "%s() reads constants: an int, float, bool, str, Enum or value struct type (N5)" what
  | TClass _ -> ty
  | _ ->
    error t.loc
      "%s() takes a type as type[T]: int, float, bool, str, a class, an Enum or a fixed-width type (for T | None, use get_optional; containers come in step 2)"
      what

(* The element type reflect.get_list() and get_dict() take (type[T] forms, and Any): a list or
   dict field declared with exactly that type is read as itself. *)
and reflect_elem fs what (t : A.expr) =
  match t.desc with
  | A.Name "Any" when (try ann_ty fs.menv t = TAny with Syntax.Diag.Error _ -> false) -> TAny
  | _ -> reflect_type fs what t

(* T | None of a type reflect.get_optional() or reflect.tag() gives. *)
and optional_of loc t =
  match t with
  | TFixed _ -> error loc "a fixed-width type | None is not supported yet"
  | _ -> union_ty loc [ (loc, t); (loc, TNone) ]

(* A call of snakehead.reflect's function [f] (4.2). *)
and reflect_fn fs loc f (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "reflect.%s() takes no keyword arguments" f;
  let field_info (a : A.expr) =
    let x = as_bound (check_any fs a) in
    if not (match x.ty with TClass c -> c == Reflect_types.field_info | _ -> false) then
      error a.loc "reflect.%s() takes a reflect.FieldInfo (from reflect.fields()), not %s" f (ty_name x.ty);
    x in
  match (f, args) with
  | "fields", [ a ] ->
    let _, x = fields_arg fs "reflect.fields()" a in
    reflect_call (match x.ty with TType _ -> "fields_of" | _ -> "fields") (TList (TClass Reflect_types.field_info)) loc [ x ]
  | "get", [ o; n; t ] ->
    let x = reflect_object fs "reflect.get()" o in
    let nm = reflect_name fs n in
    let ty = reflect_type fs "get" t in
    reflect_call "get" ~t:ty ty loc [ x; nm ]
  | "get_optional", [ o; n; t ] ->
    let x = reflect_object fs "reflect.get_optional()" o in
    let nm = reflect_name fs n in
    let ty = reflect_type fs "get_optional" t in
    reflect_call "get_optional" ~t:ty (optional_of t.loc ty) loc [ x; nm ]
  | "set", [ o; n; v ] ->
    let x = reflect_object fs "reflect.set()" o in
    let nm = reflect_name fs n in
    let value = to_any v.loc (as_bound (check_expr fs ~expected:TAny v)) in
    reflect_call "set" TNone loc [ x; nm; value ]
  | "tag", [ a; t ] ->
    let x = field_info a in
    let ty = reflect_type fs "tag" t in
    reflect_call "tag" ~t:ty (optional_of t.loc ty) loc [ x ]
  | "tags", [ a; t ] ->
    let x = field_info a in
    let ty = reflect_type fs "tags" t in
    reflect_call "tags" ~t:ty (TList ty) loc [ x ]
  | ("fields" | "get" | "get_optional" | "set" | "tag" | "tags"), _ ->
    let shape = match f with
      | "fields" -> "a class or an object"
      | "get" | "get_optional" -> "an object, a name and a type"
      | "set" -> "an object, a name and a value"
      | _ -> "a FieldInfo and a type" in
    error loc "reflect.%s() takes %s" f shape
  | "method", o :: n :: r :: ps -> reflect_method fs loc o n r ps
  | "as_method", { desc = A.Call ({ desc = A.Name "getattr"; _ }, [ o; n ], []); _ } :: r :: ps when builtin_name fs "getattr" ->
    (* as_method(getattr(o, name), R, A...): the method read by name, as reflect.method reads it *)
    reflect_method ~as_method:true fs loc o n r ps
  | "as_method", m :: r :: ps ->
    let x = as_bound (check_any fs m) in
    let sig_ty (t : A.expr) = match t.desc with A.Constant A.None_ -> TNone | _ -> ann_ty fs.menv t in
    let want = TFunc (List.map sig_ty ps, sig_ty r) in
    (match x.ty with
     | TFunc _ when equal_ty x.ty want -> x
     | TFunc _ -> error m.loc "reflect.as_method() of a %s, which is not a %s" (ty_name x.ty) (ty_name want)
     | t -> error m.loc "reflect.as_method() takes a bound method read by name (getattr(o, name)) or a method value, not %s" (ty_name t))
  | ("method" | "as_method"), _ -> error loc "reflect.%s() takes %s, the return type and up to 4 parameter types" f (if f = "method" then "an object, a name" else "a bound method")
  | "invoke", _ -> error loc "reflect.invoke() is not supported: read the method with reflect.method() and call it"
  | "find_type", [ n; base ] -> reflect_find_type fs loc n base
  | "find_type", _ -> error loc "reflect.find_type() takes a name and a class: reflect.find_type(\"mod.Name\", Base)"
  | ("new" | "findable"), _ -> error loc "reflect.%s() is not supported: construct with a type value, t(...), as find_type() gives it" f
  | "get_list", [ o; n; t ] ->
    let x = reflect_object fs "reflect.get_list()" o in
    let nm = reflect_name fs n in
    let ty = TList (reflect_elem fs "get_list" t) in
    reflect_call "get_list" ~t:ty ty loc [ x; nm ]
  | "get_dict", [ o; n; k; v ] ->
    let x = reflect_object fs "reflect.get_dict()" o in
    let nm = reflect_name fs n in
    let kt = reflect_elem fs "get_dict" k in
    (match kt with
     | TInt | TStr | TBool | TFloat | TEnum _ | TFixed _ -> ()
     | _ -> error k.loc "reflect.get_dict()'s key type is int, str, bool, float, an Enum or a fixed-width type");
    let ty = TDict (kt, reflect_elem fs "get_dict" v) in
    reflect_call "get_dict" ~t:ty ty loc [ x; nm ]
  | "get_list", _ -> error loc "reflect.get_list() takes an object, a name and the element type"
  | "get_dict", _ -> error loc "reflect.get_dict() takes an object, a name, the key type and the value type"
  | ("items" | "entries"), _ -> error loc "reflect.%s() is reflection's step 2: not supported yet" f
  | _ -> error loc "snakehead.reflect has no function %s" f

(* vars(o), where a for loop iterates it at once ([vars_at] is its place): o's fields in the
   order its __init__ assigns them, as a new dict[str, Any] (R6). *)
and builtin_vars fs loc args kws =
  if !vars_at <> Some loc then
    error loc "vars() is supported only as what a for loop iterates at once (for k, v in vars(obj).items()): CPython's result is the object's live __dict__";
  if kws <> [] then error loc "vars() takes no keyword arguments";
  let a = match args with [ a ] -> a | _ -> error loc "vars() takes one object (vars() of the locals is not supported)" in
  let x = if dynamic_now () then check_expr fs a else reflect_object fs "vars()" a in
  (match x.ty with
   | TClass c when c.dslots && not (has_dict c) -> error a.loc "vars() of a %s, whose class has slots: CPython raises TypeError (it has no __dict__)" c.cname
   | TClass c when List.exists (fun k -> (generic_of k).dslots) (c :: strict_ancestors c) ->
     error a.loc "vars() of a %s, some of whose attributes are slots, is not supported: CPython leaves those out" c.cname
   | _ -> ());
  (* (dynamic code: with the attributes set after __init__, or by setattr()) *)
  if dynamic_now () then dyn "builtin:vars" TAny loc [ to_any a.loc x ] else
  reflect_call "vars" (TDict (TStr, TAny)) loc [ x ]

(* A loop over vars(o) iterates a dict made when it starts, where CPython's is live: its body
   may not change a field (assign one, write one by name, or call script code that might). *)
and vars_loop_body loc (b : stmt list) =
  let writes (s : stmt) =
    (match s.s with SetField _ | AugField _ -> true | _ -> false)
    || List.exists (exists_expr (fun (e : expr) ->
        match e.e with
        | Call (Builtin { bk = Reflect (("setattr" | "set"), _); _ }, _, _) -> true
        | Call ((Func _ | Generic _ | Method _ | GenericMethod _ | Super _ | Ctor _), _, _) | CallValue _ -> true
        | _ -> false)) (stmt_exprs s) in
  if List.exists (exists_stmt writes) b then
    error loc
      "the body of a loop over vars() may change a field (an assignment, a write by name, or a call of script code): CPython iterates the live __dict__, so copy what you need first"

(* hasattr(), getattr() and setattr() [n] of a value of a structural type: a TypedDict is a
   dict at run time, whose keys are no attributes; a Protocol value's class is not known when
   compiling, so only the Protocol's own members are answered. *)
and structural_attr_check loc n (c : cls) attr =
  if is_typeddict c then
    error loc "%s() of a TypedDict: it is a dict at run time, and its keys are not attributes (test `\"%s\" in d`)" n attr;
  if is_protocol c && not (has_attribute c attr) then
    error loc "%s(x, %S) of a %s value: %s has no member %s, and the class of the object stored as one is not known when compiling" n attr c.cname
      c.cname attr

(* Whether that attribute is a class defined inside the class (Syntax.Nested) *)
and inner_attr fs (c : cls) attr =
  let rec go (c : cls) = Hashtbl.mem fs.menv.globals (c.cname ^ "." ^ attr) || (match c.base with Some b -> go b | None -> false) in
  go c && class_attr_owner fs c attr <> None

(* The module variable holding class attribute [attr] of dynamic code of [c] or its nearest
   base (Dynamic.class_attrs) *)
and class_attr_owner fs (c : cls) attr =
  let rec go (c : cls) =
    let n = Dynamic.class_attr_global c.cname attr in
    match Hashtbl.find_opt fs.menv.globals n with
    | Some (GVar _) -> Some n
    | _ -> (match c.base with Some b -> go b | None -> None) in
  go c

(* Whether class [c] has attribute [a] (a field, a method or a ClassVar, its own or inherited). *)
and has_attribute (c : cls) a = find_field c a <> None || find_method c a <> None || const_owner c a <> None

(* The subclasses of [c] that have attribute [a] and derive from no other that has it, among
   the classes declared so far: an error when there are none (CPython's AttributeError, always). *)
and subclasses_with fs loc (c : cls) a =
  let own (k : cls) =
    ensure_fields fs.menv k ~reader:fs;
    own_attribute k a in
  let ds = attr_subclasses ~own c a in
  if ds = [] then begin
    (* an InitVar is no attribute of the class, but CPython's getattr/hasattr find its class
       default (review): reflection answers that by name only at run time (row 19) *)
    match List.find_opt (fun (f : field) -> f.fname = a && f.fopts.finitvar) (let rec up (k : cls) = (generic_of k).dfields @ (match k.base with Some b -> up b | None -> []) in up c) with
    | Some _ ->
      error loc "%s is an InitVar of %s, not a field: it is answered by name only at run time, with a computed name (CPython finds its class default; SPEC.md 4.3 row 19)" a c.cname
    | None -> error loc "%s has no attribute %s, nor does any class derived from it" c.cname a
  end;
  List.iter (fun (d : cls) -> if d.tparams <> [] then error loc "the generic class %s has %s: not supported yet" d.cname a) ds;
  ds

(* A read with no effect, which may be repeated or left out: a local, a field of one, self, a
   literal. *)
and plain_read (y : expr) =
  match y.e with
  | Local _ | Self | Const _ | Int _ | Float _ | Bool _ | Str _ | None_ | EnumMember _ -> true
  | Field (o, _, _) -> plain_read o
  | Widen z | UnionGet (z, _) | NotNone (z, _) | NarrowedAs (z, _, None, _) -> plain_read z
  | Neg { e = Int _ | Float _; _ } -> true
  | _ -> false

(* A type named as a value, where one is compared with type(x): a class, an Enum, a built-in
   type; or a value of a type object (a local holding type(y)). *)
and type_value fs (e : A.expr) =
  let loc = e.A.loc in
  match e.A.desc with
  | A.Name n when lookup_local fs n = None -> (
    match global_of fs n with
    | Some (GClass c) ->
      if c.tparams <> [] then error loc "the generic class %s as a type object is not supported yet" n;
      mk (TypeRef (TClass c)) (TType (TClass c)) loc
    | Some (GEnum en) -> mk (TypeRef (TEnum en)) (TType (TEnum en)) loc
    | Some _ -> error loc "%s is not a type" n
    | None -> (
      let t = match n with
        | "int" -> TInt | "float" -> TFloat | "bool" -> TBool | "str" -> TStr
        | "list" -> TList TInt | "dict" -> TDict (TInt, TInt) | "set" -> TSet TInt | "tuple" -> TTuple []
        | _ -> cycle_not_ready loc n; error loc "unknown type %s" n in
      if not (builtin_name fs n) then (cycle_not_ready loc n; error loc "unknown type %s" n);
      mk (TypeRef t) (TType t) loc))
  | _ ->
    let x = check_expr fs e in
    (match x.ty with TType _ -> () | TAny when dynamic_now () -> () | t -> error loc "a %s compared with a type object" (ty_name t));
    x

(* Whether an operand of a comparison is a type object: type(x), or a local holding one. *)
and is_type_operand fs (e : A.expr) =
  match e.A.desc with
  | A.Call ({ desc = A.Name "type"; _ }, [ _ ], []) -> builtin_name fs "type"
  | A.Name n -> (match lookup_local fs n with
      | Some { vty = TType _; _ } -> true
      | Some _ -> false
      | None -> (* int, float, str, bool: the built-in type itself (hints["n"] is int) *)
        List.mem n [ "int"; "float"; "str"; "bool" ] && builtin_name fs n)
  | _ -> false

(* isinstance(x, D) of an object x of static class [c] (or None): D a subclass of c, tested
   on x's descriptor (InstanceOf), which narrows x to D where it holds; D = c (or a base) of an
   optional x, `x is not None`. *)
and instance_of fs loc (x : expr) (c : cls) (t : A.expr) =
  let c = unself c in
  let d = match t.A.desc with
    | A.Name n -> (
      match global_of fs n with
      | Some (GClass d) when lookup_local fs n = None -> d
      | _ -> error t.A.loc "isinstance() of a %s with %s: a class is expected" (ty_name x.ty) n)
    | _ -> error t.A.loc "isinstance() of a %s takes a class (or a tuple of classes) here" (ty_name x.ty) in
  (* a generic class: any instance of it (Box[int], Box[str]) is one, by the class it was made
     from; nothing says which, so it narrows nothing (mypy: Box[Any]) *)
  let subclass c d = if d.tparams = [] then subclass c d else List.exists (fun a -> generic_of a == d) (c :: strict_ancestors c) in
  if d.value then error t.A.loc "isinstance() with the value dataclass %s: an object of %s is never one" d.cname c.cname;
  if (not (Hir.subclass c d || Hir.subclass d c)) && derives d c && (c.tparams <> [] || List.exists has_type_var c.targs) then
    error t.A.loc "isinstance() of a %s with %s, a class deriving from an instance of %s, is not supported yet where its type arguments are type parameters"
      (ty_name x.ty) d.cname (generic_of c).cname;
  if is_protocol c then mk (InstanceOf (x, d)) TBool loc   (* the object it was made from (Cnames.object_of) *)
  else if subclass c d then mk (IsNone (x, false)) TBool loc   (* an optional x: anything but None is one *)
  else if subclass d c then mk (InstanceOf (x, d)) TBool loc
  else if plain_read x then mk (Bool false) TBool loc   (* unrelated classes: single inheritance, no object is both *)
  else error t.A.loc "isinstance() of a %s with %s, which does not derive from it: always false" (ty_name x.ty) d.cname

(* An argument of a standard module's (non-generic) function: an int (or a bool) for a float
   parameter, or a bool for an int one, is converted, as CPython's C code converts it
   (math.sqrt(2)), and without the cpython-diff warning a user function's argument gets (CPython
   converts there too, nothing differs; Types.expect_ty warns for a user function's float
   parameter, which takes an int since but keeps it an int in CPython); a list, a tuple or a
   str for an Iterable[T] parameter is its iterator, as for a generic one (infer_generic), a list
   of ints or bools for an Iterable[float] one a copy of its items as floats. *)
and std_float fs target (x : expr) =
  match (target, x.ty) with
  | TFloat, TInt -> to_float x
  (* a bool where an int or a float is taken (math.floor(True)): 1 or 0, as CPython's C code
     reads it *)
  | TInt, TBool -> mk (IfExp (x, mk (Int 1L) TInt x.loc, mk (Int 0L) TInt x.loc)) TInt x.loc
  | TFloat, TBool -> mk (IfExp (x, mk (Float (1.0, "1.0")) TFloat x.loc, mk (Float (0.0, "0.0")) TFloat x.loc)) TFloat x.loc
  (* a union taking an int or a float (math.nextafter's steps: int | None): the bool or the int as it *)
  | TUnion ts, TBool when not (List.mem TBool ts) && List.mem TInt ts -> std_float fs TInt x
  | TUnion ts, TBool when not (List.mem TBool ts) && List.mem TFloat ts -> std_float fs TFloat x
  | TUnion ts, TInt when not (List.mem TInt ts) && List.mem TFloat ts -> std_float fs TFloat x
  | TIter TFloat, TList (TInt | TBool) when (match x.e with ListLit _ -> false | _ -> true) ->
    (* a list of ints (math.fsum(ints)): CPython converts each element as it reads it; a copy of
       them as floats, as a literal's items are converted one by one (std_arg) *)
    fst (iter_source fs (call_rt (runtime ~allocates:(Some "allocates a list") ~escape:ArgsPrinted (CFunc "snakehead::list_as_floats")) (TList TFloat) x.loc [ x ]))
  | TIter t, TList _ -> fst (iter_source fs (expect_ty x.loc ~target:(TList t) x))   (* a list still being inferred too *)
  | TIter _, (TTupleOf _ | TStr) -> fst (iter_source fs x)
  | TIter _, TClass _ when Dunders.find x.ty "__iter__" <> None -> fst (iter_source fs x)
  | TIter t, TAny when dynamic_now () && dyn_reads_as (TList t) ->   (* any iterable of dynamic code: its values *)
    fst (iter_source fs (dyn_to x.loc ~target:(TList t) (dyn "builtin:list" TAny x.loc [ x ])))
  | TIter t, TTuple ts -> (
    (* a fixed tuple (math.dist((0.0, 1.0), (5.0, 1.0))): its items as a list, each converted
       and checked as an item of Iterable[T]; a literal's items, or a local's read one by one *)
    let items = match x.e with
      | TupleLit xs -> Some xs
      | Local _ -> Some (List.mapi (fun k t -> call_rt (runtime ~allocates:nothing (CFunc (Printf.sprintf "std::get<%d>" k))) t x.loc [ x ]) ts)
      | _ -> None in
    match items with
    | Some xs ->
      let xs = List.map (fun (e : expr) -> expect_ty e.loc ~target:t (std_float fs t e)) xs in
      fst (iter_source fs (mk (ListLit xs) (TList t) x.loc))
    | None -> x)
  | _ -> x

(* A function the compiler made beside a cached one [fn] (Syntax.Memo), if that is one *)
and memo_part fs (fn : func) part =
  match Hashtbl.find_opt (module_menv fs fn.fmod).globals (part fn.name) with
  | Some (GFunc g) when g.fmod = fn.fmod -> Some g
  | _ -> None

(* A call of [fn], its arguments bound: of a function under functools.cache, one of its lookup,
   told how the call gives them. *)
and memo_method fs (m : meth) part =
  let c = generic_of m.mcls in
  match Hashtbl.find_opt (module_menv fs c.cmod).globals (part (Syntax.Memo.method_key c.cname m.mname)) with
  | Some (GFunc g) when g.fmod = c.cmod -> Some g
  | _ -> None

(* The method under functools.cache that `n.name` is, of the class [n] or of the object [o] it holds *)
and cached_method fs n (o : A.expr) name =
  let c = match (lookup_local fs n, global_of fs n) with
    | None, Some (GClass c) -> Some c
    | None, (None | Some (GModule _ | GFunc _)) when n <> "self" -> None
    | _ -> (match (check_expr fs o).ty with TClass c -> Some c | _ -> None) in
  match Option.bind c (fun c -> find_method c name) with
  | Some m when memo_method fs m Syntax.Memo.cached <> None -> Some m
  | _ -> None

and memo_call fs loc (fn : func) (args : A.expr list) (kws : A.keyword list) xs order =
  match memo_part fs fn Syntax.Memo.cached with
  | None -> mk (Call (Func fn, xs, order)) fn.fsig.ret loc
  | Some g ->
    let np = List.length (spread_literals args) in
    let place (k : A.keyword) = Option.get (List.find_index (fun p -> Some p.pname = k.arg) fn.fsig.params) in
    (* (one int given for a float: CPython's key is that int; a bool is no int here) *)
    let apart = match (kws, xs) with [], { e = ToFloat _; _ } :: _ -> np = 1 | _ -> false in
    if List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) (spread_literals args) then
      error loc "* in a call of a cached function (%s) is not supported yet" fn.name;
    let how = Syntax.Memo.how_given ~n:(List.length xs) ~np ~apart (List.map place kws) in
    mk (Call (Func g, mk (Int how) TInt loc :: xs, 0 :: List.map (fun i -> i + 1) order)) fn.fsig.ret loc

(* The class [v], where it is an Enum of dynamic code's (Dynamic.enums), as an Any: what is done with
   one (for m in C, C["RED"], C(1), m in C) is the runtime's work, which reads its __members__ *)
and enum_class_value fs (v : expr) =
  match v.e with
  | TypeRef (TClass c) when dynamic_now () && Dynamic.is_enum_class c -> to_any v.loc v
  | _ -> v

(* -- struct (Struct_expand) -- *)

(* Whether a call of struct's is typed code's: the module's own functions, which read a format when
   they run, call one another, and dynamic code calls them *)
(* the module of stdlib/'s ThreadPoolExecutor, where [c] is it or derives from it *)
and thread_pool (c : cls) =
  let g = generic_of c in
  if g.cname = "ThreadPoolExecutor" && Hashtbl.find_opt mod_pynames g.cmod = Some pool_module && Stdmods.is_std_module g.cmod then Some g.cmod
  else Option.bind c.base thread_pool
and struct_module m = Hashtbl.find_opt mod_pynames m = Some "struct" && Stdmods.is_std_module m
and struct_typed m = struct_module m && !cur_mod <> m && not (dynamic_now ())

(* What the module [m] assigns its variable [n], where it does once, at its top: the expression
   and that module *)
and assigned_once m n =
  let body = if m = !cur_mod then !W.module_body else Option.value (Hashtbl.find_opt module_bodies m) ~default:[] in
  if List.mem n (W.rebound_globals body) then None
  else match List.filter (fun s -> Hashtbl.mem (W.assigned_names [ s ]) n) body with
    | [ { A.s = A.Assign ([ { desc = A.Name _; _ } ], x) | A.AnnAssign ({ desc = A.Name _; _ }, _, Some x, _); _ } ] -> Some (m, x)
    | _ -> None

(* ... of a module variable. Hir.var.vglobal is set after the top is checked, and a function
   without hints is checked where the top calls it: until then the variable is the top's. *)
and only_value (v : var) =
  let home = match v.vglobal, !top_scope with
    | None, Some t when Hashtbl.fold (fun _ (w : var) found -> found || w == v) t.vars false -> Some !cur_mod
    | m, _ -> m in
  Option.bind home (fun m -> assigned_once m v.vname)

(* The text of a constant str or bytes, known when compiling *)
and constant_text (x : expr) : string option =
  match x.e with
  | Str s | Bytes s -> Some s
  | Const k -> constant_text k.kvalue
  | ToUnion (_, x) -> constant_text x   (* (an argument of Struct(): a str or bytes) *)
  | Arith (A.Add, a, b) -> joined (constant_text a) (constant_text b)
  | Local v -> Option.bind (only_value v) (fun (m, e) -> written_text m e)
  | _ -> None

and joined a b = match a, b with Some a, Some b -> Some (a ^ b) | _ -> None

and written_text m (e : A.expr) =
  match e.desc with
  | A.Constant (A.Str s | A.Bytes s) -> Some s
  | A.BinOp (a, A.Add, b) -> joined (written_text m a) (written_text m b)
  | A.Name n -> (
    match Option.bind (Hashtbl.find_opt pctx.module_globals m) (fun g -> Hashtbl.find_opt g n) with
    | Some (GConst k) -> constant_text k.kvalue
    | Some (GVar v) -> Option.bind (only_value v) (fun (m, e) -> written_text m e)
    | Some _ -> None
    | None -> Option.bind (assigned_once m n) (fun (m, e) -> written_text m e))   (* (the top being checked) *)
  | _ -> None

(* The constant format of a struct.Struct: made here, or a module variable's one value *)
and struct_format (x : expr) =
  match x.e with
  | Call (Ctor _, [ f ], _) -> constant_text f
  | Const k -> struct_format k.kvalue
  | Local v -> (
    match only_value v with
    | Some (m, { desc = A.Call (_, [ f ], []); _ }) -> written_text m f
    | _ -> None)
  | _ -> None

and struct_layout loc = function
  | None -> error loc "struct: the format is not a constant here, so the types it holds are not known: write it in the call, or as a module variable assigned once (HEADER = struct.Struct(\"<4sI\")); dynamic code takes any format"
  | Some f -> (try Struct_expand.layout f with Struct_expand.Bad m -> error loc "struct: %s (the format %S)" m f)

and struct_call fs loc home name layout args (kws : A.keyword list) =
  (* (unpack_from's buffer= and offset=, the only ones taken by keyword) *)
  let args = match name with
    | "unpack_from" when kws <> [] ->
      let named n = List.find_opt (fun (k : A.keyword) -> k.arg = Some n) kws in
      List.iter (fun (k : A.keyword) -> if not (List.mem k.arg [ Some "buffer"; Some "offset" ]) then error k.kloc "unpack_from() takes buffer= and offset=") kws;
      let at i n = match List.nth_opt args i, named n with
        | Some _, Some k -> error k.kloc "unpack_from() got %s twice" n
        | Some a, None -> [ a ]
        | None, Some k -> [ k.value ]
        | None, None -> [] in
      let b = at 0 "buffer" in
      if b = [] then error loc "unpack_from() takes a buffer";
      (match args, named "buffer", named "offset" with
       | [], Some b, Some o when (o.kloc.line, o.kloc.col) < (b.kloc.line, b.kloc.col) -> error o.kloc "unpack_from(): write buffer= before offset="
       | _ -> ());
      b @ at 1 "offset"
    | _ -> if kws <> [] then error loc "struct.%s() takes no keyword arguments" name else args in
  if List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args then
    error loc "* in a call of struct.%s() is not supported yet" name;
  let call f xs =
    match Option.bind (Hashtbl.find_opt pctx.module_globals home) (fun g -> Hashtbl.find_opt g f) with
    | Some (GFunc fn) -> (
      let order = List.mapi (fun i _ -> i) xs in
      match Stdmods.extern_of fn with
      | Some info -> call_rt_ info fn.fsig.ret loc xs order
      | None -> mk (Call (Func fn, xs, order)) fn.fsig.ret loc)
    | _ -> error loc "internal error: stdlib/struct.py has no %s" f in
  let hold what x = let v, s = hold_hidden fs loc ("struct_" ^ what) loc x in (mk (Local v) v.vty loc, s) in
  Struct_expand.expand { call; hold } loc name layout (List.map (fun a -> as_bound (check_expr fs a)) args)

(* A call of global [n]: an Enum (by value), a function, a class's constructor. *)
and call_global fs ?expected loc n args kws =
  match global_of fs n with
  | Some (GFunc fn) when Log_calls.is_log_module fn.fmod && List.mem fn.name [ "Text"; "Json" ] && log_std fs args <> None ->
    (* Text(sys.stdout): the stream as stdlib/_snakehead_log.py knows it *)
    call_global fs ?expected loc n (Option.get (log_std fs args)) kws
  | Some (GFunc fn) when Log_calls.is_function fn -> log_call fs loc { A.desc = A.Name n; loc } fn.name None args kws
  | Some (GClass c) when Dynamic.is_enum_class c ->
    if List.length args <> 1 || kws <> [] then error loc "%s(...) of an Enum takes a member's value" n;
    let member () = dyn "call" TAny loc [ to_any loc (check_expr fs (A.mk (A.Name n) loc)); to_any loc (as_bound (check_expr fs (List.hd args))) ] in
    if dynamic_now () then member () else for_dynamic (fun () -> dyn_to loc ~target:(TClass c) (member ()))   (* typed code: an object of the class *)
  | Some (GEnum en) -> (
    match simple_args fs loc n args kws 1 with
    | [ x ] -> call_builtin (EnumOf en) (TEnum en) loc [ expect_ty x.loc ~target:(enum_value_ty en) (enum_as_value x) ]
    | _ -> assert false)
  | Some (GFunc fn) when func_variants fs fn <> [] && Hashtbl.mem Syntax.Read_params.of_def (fn.fmod, fn.floc_) ->
    let defs = fn :: func_variants fs fn in
    read_call fs loc fn.name (List.map (fun (g : func) -> (g.fmod, g.floc_)) defs) defs
      ~names:(List.map (fun p -> p.pname) fn.fsig.params) args kws (fun g args kws ->
          if g.fast.type_params <> [] then generic_call fs loc g args kws
          else
            let xs, order = bind_args fs loc g.fsig.params args kws in
            mk (Call (Func g, xs, order)) g.fsig.ret loc)
  | Some (GFunc { fmod; name; _ }) when List.mem name Struct_expand.functions && struct_typed fmod ->
    (match args with
     | f :: args -> struct_call fs loc fmod name (struct_layout f.loc (constant_text (check_expr fs f))) args kws
     | [] -> error loc "struct.%s() takes a format" name)
  | Some (GFunc ({ fsig = { ret = TTupleOf TAny; _ }; _ } as fn)) when struct_module fn.fmod && dynamic_now () ->
    (* what unpack() gives dynamic code: an Any, as its other tuples *)
    let xs, order = bind_args fs loc fn.fsig.params args kws in
    to_any loc (mk (Call (Func fn, xs, order)) fn.fsig.ret loc)
  | Some (GFunc fn) when func_variants fs fn <> [] ->
    variant_call loc fn.name (fn :: func_variants fs fn) (fun (g : func) ->
        if g.fast.type_params <> [] then generic_call fs loc g args kws
        else
          let xs, order = bind_args ~floats:(Stdmods.is_std_module g.fmod) fs loc g.fsig.params args kws in
          mk (Call (Func g, xs, order)) g.fsig.ret loc)
  | Some (GFunc fn) when implicit_func fn -> implicit_call fs loc fn args kws
  | Some (GFunc { fmod = "math"; name = "hypot"; _ })
    when not (dynamic_now ()) && Stdmods.is_std_module "math" && kws = [] && (match args with [ _; _ ] | [ _; _; _ ] -> true | _ -> false)
         && not (List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args) ->
    (* hypot of two or three coordinates: the runtime's, with no tuple of *coordinates made *)
    let xs = List.map (fun (a : A.expr) -> expect_ty a.loc ~target:TFloat (std_float fs TFloat (check_expr fs ~expected:TFloat a))) args in
    call_rt (runtime ~allocates:None ~fails:false (CFunc (Printf.sprintf "snakehead::math::hypot%d" (List.length xs)))) TFloat loc xs
  | Some (GFunc fn) when fn.fast.type_params <> [] -> generic_call fs loc fn args kws
  | Some (GFunc { fmod = "math"; name = ("floor" | "ceil" | "trunc") as name; _ })
    when dynamic_now () && Stdmods.is_std_module "math" && kws = []
         && (match args with [ { desc = A.Starred _; _ } ] -> false | [ a ] -> dyn_any [ check_expr fs a ] | _ -> false) ->
    (* of an Any: its __floor__, __ceil__ or __trunc__, or the number's *)
    dyn ("builtin:" ^ name) TAny loc [ check_expr fs (List.hd args) ]
  | Some (GFunc fn) when Hashtbl.mem overloads (func_key fn) -> (
    match overload_by_kind fs loc fn args kws with
    | Some r -> r
    | None -> overload_call fs loc fn args kws)
  | Some (GFunc fn) -> (
    if Syntax.Int_mode.narrow () && fn.fmod = "time" && String.ends_with ~suffix:"_ns" fn.name && Stdmods.is_std_module "time" then
      error loc "time.%s() passes 32 bits within seconds, and int has 32 bits (--int 32): use time.%s()" fn.name
        (String.sub fn.name 0 (String.length fn.name - 3));
    traceback_call loc fn args kws;
    if gc_function "disable" fn then collections_held loc;
    let xs, order = bind_args ~floats:(Stdmods.is_std_module fn.fmod) fs loc fn.fsig.params args kws in
    match Stdmods.extern_of fn with
    | Some info -> call_rt_ info fn.fsig.ret loc xs order   (* the runtime's function itself *)
    | None ->
      let call = mk (Call (Func fn, xs, order)) fn.fsig.ret loc in
      match (fn.fmod, fn.name, xs) with
      | "copy", ("copy" | "deepcopy" | "replace"), x :: _ when Stdmods.is_std_module "copy" && not (dynamic_now ()) ->
        (* typeshed's `def copy(x: T) -> T`, which a dynamic module cannot say: a value of the argument's type *)
        let rec given (x : expr) = match x.e with Call (Builtin _, [ y ], _) when x.ty = TAny -> given y | _ -> x.ty in
        if fn.name = "deepcopy" then deep_fields fs loc (given x);
        (match given x with TAny -> call | t -> for_dynamic (fun () -> dyn_to loc ~target:t call))
      | _ -> memo_call fs loc fn args kws xs order)
  | Some (GClass c) when maker c <> None -> overload_call ~name:n fs loc (Option.get (maker c)) args kws
  | Some (GClass c) when c.tparams <> [] -> (
    ensure_fields fs.menv c ~reader:fs;
    match expected with
    | Some (TClass i | TOptional (TClass i)) when generic_of i == c -> construct fs loc i args kws   (* b: Box[float] = Box(1.5) *)
    | _ ->
      (* the type arguments from the constructor's arguments, as a generic function's *)
      let std = Dunders.trusted c in
      let args0 = args in
      let args, kws = if std then mapping_args fs loc (ctor_params c) args kws else (args, kws) in
      check_positional loc c args;
      Stdmods.check_instantiable loc c;
      let tys, xs, order, _ = infer_generic fs ~home:c.cmod ~ctor:true loc c.cname c.tparams (ctor_params c) TNone args kws in
      let i = instantiate c tys in
      let xs = fill_factories i (ctor_params i) xs in
      let xs = if std then shown_class fs (ctor_params i) args0 xs else xs in
      List.iter (fun (f : field) -> check_keys loc (member_ty i f.fty)) c.fields;
      mk (Call (Ctor (i, fresh_site ()), xs, order)) (TClass i) loc)
  | Some (GClass c) when is_typeddict c ->
    (* Movie(title="x", year=1) *)
    if args <> [] then error loc "a TypedDict is made from keyword arguments or a dict literal";
    td_make fs loc c (List.map (fun (k : A.keyword) ->
        match k.arg with Some n -> (n, k.kloc, k.value) | None -> error k.kloc "** arguments are not supported") kws)
  | Some (GClass c) when is_protocol c -> error loc "%s is a Protocol: it cannot be made" c.cname
  | Some (GClass c) when c.cbuiltin && subclass c (base_exception fs.menv) ->
    builtin_exception fs loc c args kws
  | Some (GClass c) when subclass c (base_exception fs.menv) && init_source c = `None ->
    (* an exception class of the program's with no __init__: BaseException's takes any positional
       arguments, its args (SPEC.md 4.2) *)
    Stdmods.check_instantiable loc c;
    if kws <> [] then error loc "%s() takes no keyword arguments (CPython raises TypeError)" c.cname;
    let xs = List.map (fun (a : A.expr) -> exception_arg (check_expr fs ~expected:TAny a)) args in
    let site = fresh_site () in
    Hashtbl.replace exception_sites site Boxed;
    mk (Call (Ctor (c, site), xs, List.init (List.length xs) Fun.id)) (TClass c) loc
  | Some (GClass c) ->
    if c.cbuiltin then error loc "creating a built-in exception is not supported yet: define a subclass";
    construct fs loc c args kws
  | Some (GAlias (TLiteral (base, [ l ]) as t)) when is_new_type l ->
    (* typing.NewType's: its argument, of the new type; a constant as it is, else a local's value *)
    let x = match args, kws with
      | [ a ], [] -> expect_ty a.A.loc ~target:base (check_expr fs ~expected:base a)
      | _ -> error loc "%s() takes one argument" n in
    (match x.e with
     | Int _ | Float _ | Local _ -> { x with ty = t }
     | _ ->
       let held = new_var (Hidden.taken loc) t in
       Hashtbl.replace fs.local_names held.vname (); Hashtbl.replace fs.vars held.vname held;
       mk (Comp ([ mk_stmt (Assign (held, x)) loc ], held)) t loc)
  | Some (GAlias t) -> error loc "%s is a type alias: it can only be used in annotations (call %s itself)" n (ty_name t)
  | None -> cycle_not_ready loc n; error loc "%s is not callable" n
  | _ -> error loc "%s is not callable" n

(* A built-in exception, ValueError("bad"): its args are the arguments, as Any (SPEC.md 4.2) *)
and builtin_exception fs loc (c : cls) args kws =
  if kws <> [] then error loc "%s() takes no keyword arguments (CPython raises TypeError)" c.cname;
  let xs = List.map (fun (a : A.expr) -> let x = check_expr fs ~expected:TAny a in shown_in_args x; to_any a.loc x) args in
  call_rt (runtime ~allocates:(Some (Printf.sprintf "allocates a %s" c.cname)) ~level:Heap ~escape:(ArgsStored "stored in the exception's args")
             (CFunc (Printf.sprintf "snakehead::exception_with<snakehead::%s>" c.cname))) (TClass c) loc xs

(* A call of base.attr: a module's function, an Enum's static method, str.format(), a
   method. *)
and call_attribute fs loc (f : A.expr) (base : A.expr) attr args kws =
  (* of a generic class without its type arguments (`Box.of(1)`): from the call's arguments *)
  let generic = match base.desc with
    | A.Name n -> (match global_of fs n with
        | Some (GClass c) when c.tparams <> [] -> (match find_method c attr with Some m when is_class_level m && not (implicit_meth m) -> Some (c, m) | _ -> None)
        | _ -> None)
    | _ -> None in
  match generic with
  | Some (c, m) when List.for_all (fun (t : A.type_param) -> List.exists (fun (p : param) -> mentions_var t.tname p.pty) m.msig.params) c.tparams
                     && m.mast.type_params = [] && m.mcls == c ->
    let tys, xs, order, ret = infer_generic fs ~home:c.cmod ~method_:true loc attr c.tparams m.msig.params m.msig.ret args kws in
    let i = instantiate c tys in
    mk (Call (Method m, class_object base.loc i :: xs, 0 :: List.map (fun i -> i + 1) order)) ret loc
  | _ ->
  match class_level_receiver fs base attr with
  | Some ({ ty = TClass c; _ } as recv) when find_method c attr <> None ->
    if not (is_class_level (Option.get (find_method c attr))) then
      error loc "%s.%s is a method of an object: calling it on the class is not supported (call it on an object)" c.cname attr;
    (* C.m() of a class method that always calls cls(...), of arguments C's __init__ never takes *)
    (match recv.e with
     | Call (Builtin { bk = ClassObject _; _ }, _, _) ->
       let m = Option.get (find_method c attr) in
       if is_class_method m then
         List.iter (fun (npos, kws) ->
             Option.iter (fun k ->
                 Option.iter (fun msg -> error loc "%s.%s() always raises TypeError: %s" c.cname attr msg) (Hashtbl.find_opt Decl.misfits (meth_key k)))
               (find_method c (Decl.maker_name m.mcls npos kws))) (Decl.sure_cls_calls m.mast)
     | _ -> ());
    method_call fs loc f recv attr args kws
  | Some { ty = TClass c; _ } when const_owner c attr <> None -> constant_call fs loc (check_attribute fs f.loc base attr) c attr args kws
  | _ ->
  match base.desc with
  | A.Name m when lookup_local fs m = None
               && (match global_of fs m with Some (GClass c) -> find_method c attr = None && const_owner c attr <> None | _ -> false) ->
    let c = match global_of fs m with Some (GClass c) -> c | _ -> assert false in
    constant_call fs loc (check_attribute fs f.loc base attr) c attr args kws
  | d when List.mem attr [ "drop_first"; "to_end" ] && (match d with A.Name n -> not (Names.is_hidden n) | _ -> true)
           && (match (check_expr fs base).ty with TDict _ -> true | _ -> false) ->
    error loc "dict has no method %s" attr
  | A.Attribute ({ desc = A.Name n; _ } as o, name) when List.mem attr [ "cache_info"; "cache_clear" ] && cached_method fs n o name <> None ->
    (* C.m.cache_info(), or self.m.cache_info() *)
    let m = Option.get (cached_method fs n o name) in
    if args <> [] || kws <> [] then error loc "%s() takes no arguments" attr;
    let g = Option.get (memo_method fs m (if attr = "cache_info" then Syntax.Memo.info else Syntax.Memo.clear)) in
    mk (Call (Func g, [], [])) g.fsig.ret loc
  | A.Name n when (match global_of fs n with Some (GFunc fn) -> memo_part fs fn Syntax.Memo.cached <> None | _ -> false) ->
    let fn = match global_of fs n with Some (GFunc fn) -> fn | _ -> assert false in
    let part = match attr with
      | "cache_info" -> Syntax.Memo.info | "cache_clear" -> Syntax.Memo.clear
      | _ -> error loc "%s.%s of a cached function is not supported (cache_info() and cache_clear() are)" n attr in
    if args <> [] || kws <> [] then error loc "%s() takes no arguments" attr;
    let g = Option.get (memo_part fs fn part) in
    mk (Call (Func g, [], [])) g.fsig.ret loc
  | A.Name m when (match global_of fs m with Some (GModule _) -> true | _ -> false) -> call_module_fn fs loc m attr args kws
  | A.Call ({ desc = A.Name "super"; _ }, [], []) when attr <> "__init__" && builtin_name fs "super" -> super_call fs loc attr args kws
  | A.Call ({ desc = A.Name "super"; _ }, [], []) ->
    error loc "super().%s() is supported only as a statement super().__init__() in __init__" attr
  | A.Name m when (match global_of fs m with Some (GEnum en) -> List.mem attr en.estatics | _ -> false) ->
    (* an Enum's static or class method: a function of its own *)
    let en = match Hashtbl.find fs.menv.globals m with GEnum en -> en | _ -> assert false in
    let fn = List.assoc attr en.emethods in
    let xs, order = bind_args fs loc fn.fsig.params args kws in
    mk (Call (Func fn, xs, order)) fn.fsig.ret loc
  (* Base.m(self, ...) in a method of dynamic code: Base's own m, as super().m(...) calls it *)
  | A.Name m when dynamic_now () && lookup_local fs m = None
                  && (match (global_of fs m, args, fs.self_cls) with
                      | Some (GClass c), { desc = A.Name "self"; _ } :: _, Some k -> subclass k c && find_method c attr <> None
                      | _ -> false) ->
    let c = match global_of fs m with Some (GClass c) -> c | _ -> assert false in
    base_method_call fs loc c (Option.get (find_method c attr)) attr (List.tl args) kws
  | A.Constant (A.Str tmpl) when attr = "format" -> str_format fs loc tmpl args kws
  | A.Constant (A.Str tmpl) when attr = "format_map" -> str_format_map fs loc tmpl args kws
  | A.Name "str" when attr = "maketrans" && builtin_name fs "str" && not (dynamic_now ()) -> str_maketrans fs loc args kws
  | A.Name (("bytes" | "bytearray") as n) when attr = "fromhex" && builtin_name fs n ->
    Bytes_check.fromhex (fun ?expected a -> check_expr fs ?expected a) loc (if n = "bytes" then TBytes else TByteArray) args kws
  | A.Name (("bytes" | "bytearray") as n) when attr = "maketrans" && builtin_name fs n && not (dynamic_now ()) ->
    Bytes_check.maketrans (fun ?expected a -> check_expr fs ?expected a) loc (if n = "bytes" then TBytes else TByteArray) args kws
  | A.Name "int" when attr = "from_bytes" && builtin_name fs "int" && not (dynamic_now ()) ->
    Bytes_check.int_from_bytes (fun ?expected a -> check_expr fs ?expected a) loc
      (List.mapi (fun i a -> if i = 0 then ints_source fs a else a) args)
      (List.map (fun (k : A.keyword) -> if k.arg = Some "bytes" then { k with value = ints_source fs k.value } else k) kws)
  | A.Name m when is_reflect_module fs.menv m && lookup_local fs m = None -> reflect_fn fs loc attr args kws
  | _ -> method_call fs loc f (check_expr fs base) attr args kws

(* What bytes() and int.from_bytes() take: a tuple display or a range() of ints as their list (the runtime
   takes a list of ints) *)
and ints_source fs (e : A.expr) = match e.desc with
  | A.Tuple xs -> { e with desc = A.List xs }
  | A.Call ({ desc = A.Name "range"; _ }, _, []) when builtin_name fs "range" ->
    let v = A.mk (A.Name Hidden.elt) e.loc in
    { e with desc = A.ListComp (v, [ { A.target = v; iter = e; ifs = [] } ]) }
  | _ -> as_list_arg fs e

(* str.maketrans(x, y[, z]) and str.maketrans(d): a dict[int, ...] for str.translate *)
and str_maketrans fs loc (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "str.maketrans() takes no keyword arguments";
  let xs = List.map (fun a -> check_expr fs a) args in
  let rt = runtime ~fails:true ~allocates:(Some "allocates a dict") (CFunc "snakehead::str_maketrans") in
  let points s = String.fold_left (fun n c -> if Char.code c land 0xC0 = 0x80 then n else n + 1) 0 s in
  (match xs with
   | { e = Str a; _ } :: { e = Str b; _ } :: _ when points a <> points b ->
     error loc "the first two maketrans arguments must have equal length"
   | _ -> ());
  match xs with
  | [ { ty = TStr; _ }; { ty = TStr; _ } ] -> call_rt rt (TDict (TInt, TInt)) loc xs
  | [ { ty = TStr; _ }; { ty = TStr; _ }; { ty = TStr; _ } ] -> call_rt rt (TDict (TInt, TUnion [ TInt; TNone ])) loc xs
  | [ { ty = TDict ((TStr | TInt), v); _ } ] when translate_value v -> call_rt rt (TDict (TInt, v)) loc xs
  | _ -> error loc "str.maketrans() takes two or three strs, or a dict with int or str keys and int, str or None values"

(* what a translate table may map to: an int (a code point), a str, None (dropped) *)
and translate_value = function
  | TInt | TStr -> true
  | TUnion ts -> List.for_all (function TInt | TStr | TNone -> true | _ -> false) ts
  | _ -> false

(* Whether [st] is `m.exit(...)` of the module sys (or an alias of it): it raises SystemExit, so
   its block ends there for the narrowings (Narrow.exits) and the count (4.7) *)
and is_sys_exit fs (st : A.stmt) =
  match W.exit_call_module st with
  | Some m -> (match global_of fs m with Some (GModule MSys) -> true | _ -> false)
  | None -> calls_never fs st

(* A call of a function, or of a method of self's, whose result is Never *)
and calls_never fs (st : A.stmt) =
  Hashtbl.length never_returns > 0
  && match st.s with
  | A.Expr { desc = A.Call ({ desc = A.Name n; _ }, _, _); _ } ->
    lookup_local fs n = None && (match global_of fs n with Some (GFunc f) -> Hashtbl.mem never_returns (f.fmod, f.name, f.floc_) | _ -> false)
  | A.Expr { desc = A.Call ({ desc = A.Attribute ({ desc = A.Name "self"; _ }, n); _ }, _, _); _ } ->
    (match fctx.cls with
     | Some c -> (match find_method c n with Some m -> Hashtbl.mem never_returns (m.mcls.cmod, m.mname, m.mloc) | None -> false)
     | None -> false)
  | _ -> false

(* sys.exit(status), a statement: raise SystemExit(status) (SPEC.md 4.2). The status is what
   typeshed's sys._ExitCode allows: an int, a str or None. *)
and sys_exit fs loc args kws =
  if kws <> [] then error loc "sys.exit() takes no keyword arguments";
  let xs = match args with
    | [] -> []
    | [ a ] ->
      let x = check_expr fs a in
      let rec ok = function
        | TInt | TBool | TStr | TNone -> true
        | TLiteral (b, _) -> ok b
        | TOptional t -> ok t
        | TUnion ts -> List.for_all ok ts
        | _ -> false in
      if not (ok x.ty) then
        error a.loc "sys.exit() takes an int, a str or None (typeshed's sys._ExitCode), not %s" (ty_name x.ty);
      [ to_any a.loc x ]
    | _ -> error loc "sys.exit() takes at most 1 argument (%d given)" (List.length args) in
  (* None (or none given) gives a SystemExit with no args, as CPython's sys.exit makes it *)
  let name = match xs with [] -> "snakehead::exception_with<snakehead::SystemExit>" | _ -> "snakehead::system_exit" in
  call_rt (runtime ~allocates:(Some "allocates a SystemExit") ~level:Heap ~escape:(ArgsStored "stored in the exception's args")
             (CFunc name)) (TClass (Exceptions.find "SystemExit")) loc xs

and array_new fs loc args kws = Array_check.construct (fun ?expected a -> check_expr fs ?expected a) loc (List.map (array_source fs) args) kws

(* A call of module [m]'s function [attr] (random). *)
and call_module_fn fs loc m attr args kws =
  match (Hashtbl.find fs.menv.globals m, attr) with
  | GModule MRandom, "random" -> call_builtin RandomRandom TFloat loc (simple_args fs loc attr args kws 0)
  | GModule MRandom, "seed" -> (
    match simple_args fs loc attr args kws 1 with
    | [ ({ ty = TInt; _ } as x) ] -> call_builtin RandomSeed TNone loc [ x ]
    | _ -> error loc "random.seed() takes an int")
  | GModule MArray, ("array" | "ArrayType") -> array_new fs loc args kws
  | GModule MSys, "exit" -> error loc "sys.exit() is supported as a statement only (it raises SystemExit)"
  (* the process's recursion limit (SPEC.md 4.3): Ordered, a call apart from the ones it bounds *)
  | GModule MSys, "getrecursionlimit" ->
    ignore (simple_args fs loc attr args kws 0);
    call_rt (runtime ~allocates:nothing ~level:Ordered (CFunc "snakehead::sys::getrecursionlimit")) TInt loc []
  | GModule MSys, "setrecursionlimit" -> (
    match simple_args fs loc attr args kws 1 with
    | [ x ] when (match base_ty x.ty with TInt | TBool -> true | _ -> false) ->
      call_rt (runtime ~allocates:nothing ~fails:true ~level:Heap ~writes:true (CFunc "snakehead::sys::setrecursionlimit")) TNone loc [ expect_ty loc ~target:TInt x ]
    | _ -> error loc "sys.setrecursionlimit() takes an int")
  | GModule MSys, "exception" ->
    (* the exception being handled, or None (CPython 3.11 and later); an Ordered read: what is
       handled changes as clauses start and end *)
    ignore (simple_args fs loc attr args kws 0);
    call_rt (runtime ~allocates:nothing ~level:Ordered (CFunc "snakehead::handling")) (TOptional (TClass Exceptions.base_exc)) loc []
  | GModule (MCffi (cm, true)), _ -> (
    match Hashtbl.find_opt cffi_funcs (!cur_mod, cm, attr) with
    | Some fn ->
      (* cffi's functions take their arguments by position *)
      if kws <> [] then error loc "the C function %s.%s() takes no keyword arguments" m attr;
      if List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args then
        error loc "the C function %s.%s() takes its arguments written out (no *args)" m attr;
      let n = List.length fn.fsig.params and k = List.length args in
      if n <> k then error loc "the C function %s.%s() takes %d argument%s (%d given)" m attr n (if n = 1 then "" else "s") k;
      let cmod = Ffi.find cm in
      let xs = Cdata_check.arguments ~by_value:Cdata_check.by_value (fun ?expected a -> check_expr fs ?expected a) cmod
          (List.find (fun (f : Cdef.fn) -> f.name = attr) cmod.fns) fn args (fun ps xs -> fst (bind_args fs loc ps xs [])) in
      mk (Call (Func fn, xs, List.init n Fun.id)) fn.fsig.ret loc
    | None -> cffi_unknown loc cm m attr)
  | GModule (MCffi (cm, false)), _ -> 
    let lib_module n = match Hashtbl.find_opt fs.menv.globals n with Some (GModule (MCffi (cm, true))) -> Some (Ffi.find cm) | _ -> None in
    Cdata_check.ffi_call (fun ?expected a -> check_expr fs ?expected a) ~lib_module (Ffi.find cm) loc m attr args kws
  | _ -> error loc "%s.%s() is not supported" m attr

(* lib.name of a generated module whose cdef has no function [attr] *)
and cffi_unknown loc cm m attr =
  error loc "%s.%s: the cdef of %s (its build file, %s) declares no function %s, nor a constant (global variables are not read yet)"
    m attr cm (Filename.basename (Ffi.find cm).build_file) attr

(* A call of method [attr] of [b] (checked; [f] is the call's function, b.attr). *)
and method_call fs loc (f : A.expr) (b : expr) attr args kws =
  let b = settle (Attr attr) b in
  let given = b in
  let b = attribute_read (as_bound b) attr in
  match b.ty with
  | TClass { cmod; cname = "Struct"; _ } when List.mem attr Struct_expand.functions && struct_typed cmod ->
    struct_call fs loc cmod attr (struct_layout b.loc (struct_format b)) args kws
  | _ ->
  let attr, args = Option.value (match_group b attr args kws) ~default:(attr, args) in
  match ordered_pop b attr args kws with
  | Some k ->
    let zero = A.mk (A.Constant (A.Int "0")) loc in
    method_call fs loc f (method_call fs loc f b "_taken" [ k ] []) "get" [ zero ] []
  | None ->
  let kws = match b.ty with TList _ when attr = "sort" -> no_none_key kws | _ -> kws in
  (* an IntEnum or StrEnum member has its value's methods too *)
  let b = match b.ty with
    | TEnum en when not (List.mem_assoc attr en.emethods) -> enum_as_value b
    (* dynamic code's tables of str.translate are dicts of Anys *)
    | TStr when dynamic_now () && (attr = "translate" || attr = "maketrans") -> to_any loc b
    (* a number's methods beside those typed code has *)
    | (TInt | TFloat | TBool) when dynamic_now () && attr <> "bit_length" && attr <> "bit_count" -> to_any loc b
    (* and it compares and sorts the Anys of a list *)
    | TList TAny when dynamic_now () && List.mem attr [ "index"; "count"; "remove"; "sort" ] -> to_any loc b
    | _ -> b in
  match b.ty with
  | TEnum en when List.mem attr en.estatics ->
    (* a static method through a member: the member is not passed *)
    (match b.e with
     | Local _ | EnumMember _ -> ()
     | _ -> error loc "call %s.%s() on the Enum itself here" en.ename attr);
    let fn = List.assoc attr en.emethods in
    let xs, order = bind_args fs loc fn.fsig.params args kws in
    mk (Call (Func fn, xs, order)) fn.fsig.ret loc
  | TEnum en when List.mem attr en.eprops -> error loc "%s is a property: read it without calling it" attr
  | TEnum en when List.mem_assoc attr en.emethods ->
    let fn = List.assoc attr en.emethods in
    let xs, order = bind_args fs loc (List.tl fn.fsig.params) args kws in
    mk (Call (Func fn, b :: xs, 0 :: List.map (fun i -> i + 1) order)) fn.fsig.ret loc
  | TClass c when subclass c Exceptions.base_exc && List.mem attr [ "add_note"; "with_traceback" ] && find_method c attr = None ->
    exception_method fs loc b c attr args kws
  | TClass c -> object_method_call fs loc f b c attr args kws
  | TList t when attr = "append" -> (
    match simple_args fs loc attr [] kws 0, args with
    | _, [ a ] ->
      let x = into_elements b (fun () -> expect_ty a.loc ~target:t (check_expr fs ~expected:t a)) in
      call_builtin Append TNone loc [ b; x ]
    | _ -> error loc "append() takes one argument")
  | TList t when attr = "sort" && List.exists (fun (k : A.keyword) -> k.arg = Some "key") (own_sort_key loc t kws) ->
    if args <> [] then error loc "sort() takes no positional arguments";
    let key, reverse, order = sort_kws fs loc t (own_sort_key loc t kws) in
    call_rt_ (method_fact ~allocates:(Some "sorts a list by a key, which allocates the keys") ~writes:true ~fails:true "sort_by") TNone loc
      [ b; Option.get key; reverse ] (0 :: order)
  | TList t when attr = "sort" ->
    if args <> [] then error loc "sort() takes no positional arguments";
    if sorted_by_method t then
      let less = order_fn fs loc t A.Lt in
      call_rt (method_fact ~allocates:(Some "calls the __lt__ of its elements") ~writes:true ~fails:true "sort_less") TNone loc
        [ b; less; sort_reverse fs loc kws ]
    else begin
    if not (sortable t) then error loc "sorting a list[%s] is not supported" (ty_name t);
    let reverse = sort_reverse fs loc kws in
    call_rt (method_fact ~allocates:(Some "sorts a list, which can allocate (the merge area)") ~writes:true ~fails:false "sort") TNone loc
      [ b; reverse ]
    end
  | TStr when (attr = "startswith" || attr = "endswith") && kws = []
              && (match args with [ { desc = A.Tuple _; _ } ] -> true | _ -> false) ->
    (* s.startswith((a, b)): any of them *)
    let tup = check_expr fs (List.hd args) in
    (match tup.ty with
     | TTuple ts when List.for_all (fun t -> t = TStr) ts -> ()
     | t -> error tup.loc "%s() of a %s is not supported (a tuple of strs is)" attr (ty_name t));
    call_rt (method_fact ~allocates:nothing ~writes:false ~fails:false (attr ^ "_any")) TBool loc [ b; tup ]
  | TStr when (attr = "split" || attr = "rsplit")
              && (match str_kw_args loc attr args kws with
                  | { A.desc = A.Constant A.None_; _ } :: _ | [] -> kws <> [] || args <> []
                  | _ -> false) -> (
    (* split(None, n), split(maxsplit=n): on whitespace, at most n times *)
    let args = str_kw_args loc attr args kws in
    let maxsplit = match args with
      | [ _; n ] -> expect_ty n.loc ~target:TInt (check_expr fs n)
      | [ _ ] | [] -> mk (Int (-1L)) TInt loc
      | _ -> error loc "%s() takes at most two arguments" attr in
    call_rt (method_fact ~allocates:(Some "allocates a list") ~writes:false ~fails:false "split_whitespace") (TList TStr) loc
      [ b; maxsplit; mk (Bool (attr = "rsplit")) TBool loc ])
  | TStr when attr = "translate" -> (
    if kws <> [] then error loc "str.translate() takes no keyword arguments";
    match args with
    | [ a ] ->
      let t = check_expr fs a in
      (match t.ty with
       | TDict (TInt, v) when translate_value v -> ()
       | ty -> error a.loc "str.translate() takes a dict[int, ...] of int, str or None values here, not a %s" (ty_name ty));
      call_rt (runtime ~fails:true ~allocates:(Some "allocates a str") ~escape:ArgsPrinted (CFunc "snakehead::str_translate")) TStr loc [ b; t ]
    | _ -> error loc "str.translate() takes exactly one argument")
  | (TInt | TBool) when attr = "bit_length" || attr = "bit_count" ->
    if args <> [] || kws <> [] then error loc "int.%s() takes no arguments" attr;
    call_rt (runtime ~allocates:nothing ~fails:false (CFunc ("snakehead::int_" ^ attr))) TInt loc [ (if b.ty = TBool then bool_int b else b) ]
  | (TInt | TBool) when attr = "to_bytes" ->
    let kw n = List.find_opt (fun (k : A.keyword) -> k.arg = Some n) kws in
    List.iter (fun (k : A.keyword) ->
        if not (List.mem k.arg [ Some "length"; Some "byteorder"; Some "signed" ]) then error k.kloc "int.to_bytes() takes length, byteorder and signed") kws;
    if List.length args > 2 then error loc "int.to_bytes() takes at most 2 positional arguments (length, byteorder)";
    let given i n = match List.nth_opt args i, kw n with
      | Some _, Some k -> error k.kloc "int.to_bytes() got %s twice" n
      | Some a, None -> Some a
      | None, k -> Option.map (fun (k : A.keyword) -> k.value) k in
    let slots = [ (1, given 0 "length", TInt, mk (Int 1L) TInt loc); (2, given 1 "byteorder", TStr, mk (Str "big") TStr loc);
                  (3, Option.map (fun (k : A.keyword) -> k.value) (kw "signed"), TBool, mk (Bool false) TBool loc) ] in
    (* evaluated as written *)
    let written = List.filter_map (fun (i, a, _, _) -> Option.map (fun (a : A.expr) -> ((a.loc.line, a.loc.col), i)) a) slots in
    let order = 0 :: List.map snd (List.sort compare written) in
    let xs = List.map (fun (_, a, ty, default) -> match a with
        | None -> default
        | Some (a : A.expr) -> expect_ty a.loc ~target:ty (check_expr fs ~expected:ty a)) slots in
    call_rt_ (runtime ~fails:true ~allocates:(Some "allocates a bytes") (CFunc "snakehead::int_to_bytes")) TBytes loc
      ((if b.ty = TBool then bool_int b else b) :: xs) (order @ List.filter (fun i -> not (List.mem i order)) [ 1; 2; 3 ])
  | TStr when attr = "encode" -> Bytes_check.str_encode (fun ?expected a -> check_expr fs ?expected a) loc b args kws
  | (TBytes | TByteArray) as t ->
    let typed () = Bytes_check.method_call (fun ?expected a -> check_expr fs ?expected a) loc b t attr args kws in
    let plain = List.for_all (fun (a : A.expr) -> match a.desc with A.Starred _ | A.GeneratorExp _ | A.Lambda _ -> false | _ -> true) args
                && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws in
    if not (dynamic_now () && plain) then typed ()
    else
      (* of dynamic code: a method typed code has not, or not with these arguments, is found when it runs *)
      (try typed () with Syntax.Diag.Error _ as typed_error ->
         let xs = List.map (fun a -> as_bound (check_expr fs a)) (args @ List.map (fun (k : A.keyword) -> k.value) kws) in
         if not (dyn_boxable xs) then raise typed_error;
         let names = List.map (fun (k : A.keyword) -> Option.get k.arg) kws in
         dyn ("callmethod:" ^ attr ^ (if names = [] then "" else "/" ^ String.concat "," names)) TAny loc (b :: xs))
  | TArray t -> Array_check.method_call (fun ?expected a -> check_expr fs ?expected a) loc b t attr (List.map (array_source fs) args) kws
  | (TDict _ | TSet _ | TStr | TList _) as t -> container_method_call fs loc b t attr args kws
  | TFrozenSet t -> frozenset_method fs loc b t attr args kws
  | TTupleOf t when attr = "index" || attr = "count" -> container_method_call fs loc (as_seq b) (TList t) attr args kws
  | TTupleOf _ -> error loc "a tuple has no method %s (it cannot be changed)" attr
  | (TIter y | TGen (y, _, _)) as t -> generator_method_call fs loc b y t attr args kws
  | TJob t -> (
    match (attr, args, kws) with
    | "result", [], [] -> call_builtin (JobOp "result") t loc [ b ]
    | "done", [], [] -> call_builtin (JobOp "done") TBool loc [ b ]
    | "result", _, _ -> error loc "Future.result() takes no arguments (a timeout is not supported yet)"
    | "done", _, _ -> error loc "Future.done() takes no arguments"
    | ("cancel" | "cancelled" | "running" | "exception" | "add_done_callback"), _, _ ->
      error loc "Future.%s() is not supported by Snakehead yet (a Future has result() and done())" attr
    | _ -> error loc "\"Future[%s]\" has no attribute \"%s\"" (ty_name t) attr)
  | TExecutor -> executor_method fs loc b attr args kws
  | TDictView ((VKeys | VItems), _, _) when attr = "isdisjoint" ->
    error loc "%s.isdisjoint() is not supported by Snakehead yet (write not (view & other))" (ty_name b.ty)
  | TDictView (w, _, _) when attr = "mapping" -> error loc "%s.mapping is not supported by Snakehead yet" (dview_name w)
  | TDictView _ ->   (* mypy's error (CPython: AttributeError) *)
    error loc "\"%s\" has no attribute \"%s\"" (ty_name b.ty) attr
  | TOptional _ -> error loc "this value may be None: test `is not None` first"
  | TAny | TType _ when dynamic_now () ->
    method_by_name fs loc b attr args kws
  | TAny -> any_use loc ("calling its method " ^ attr)
  | TUnion ts when not (List.mem TNone (union_left given ts)) -> union_method fs loc f given b ts attr args kws
  | t -> error loc "%s has no method %s" (ty_name t) attr

(* b.attr(...) of an Any in dynamic code: the method found by its name as it runs *)
and method_by_name fs loc (b : expr) attr args kws =
    if List.exists (fun (k : A.keyword) -> k.arg = None) kws then error loc "** arguments in a call of an Any's method are not supported yet";
    let kw_names = List.map (fun (k : A.keyword) -> Option.get k.arg) kws in
    let spec = attr ^ (if kws = [] then "" else "/" ^ String.concat "," kw_names) in
    dyn ("callmethod:" ^ spec) TAny loc
      ((b :: List.map (fun a -> as_bound (check_any fs a)) args) @ List.map (fun (k : A.keyword) -> as_bound (check_any fs k.value)) kws)

(* b.attr(...) found by the object's class when it runs *)
and dyn_method_call fs loc (b : expr) attr (args : A.expr list) (kws : A.keyword list) =
  if List.exists (fun (k : A.keyword) -> k.arg = None) kws then error loc "** arguments in a call of an Any's method are not supported yet";
  let kw_names = List.map (fun (k : A.keyword) -> Option.get k.arg) kws in
  let spec = attr ^ (if kws = [] then "" else "/" ^ String.concat "," kw_names) in
  dyn ("callmethod:" ^ spec) TAny loc
    ((b :: List.map (fun a -> as_bound (check_any fs a)) args) @ List.map (fun (k : A.keyword) -> as_bound (check_any fs k.value)) kws)

(* super().m(...) in a method: the method m the base classes give, called on self as itself
   (no override of it is called, as CPython's super() looks past the class) *)
and super_call ?(read = false) fs loc attr args kws =
  if fctx.binding = Static then error loc "super() in a static method is not supported (CPython raises RuntimeError: it has no self)";
  let c = match fs.self_cls with
    | Some c when fs.outer = None -> c
    | Some _ -> error loc "super() inside a nested function or lambda is not supported (CPython raises RuntimeError: it has no self)"
    | None -> (
      (* a generator method: self is its parameter *)
      match (fs.outer, lookup_local fs "self") with
      | None, Some { vty = TClass c; _ } when List.mem "self" fs.param_names -> c
      | _ -> error loc "super() outside a method is not supported (CPython raises RuntimeError)") in
  let b = match c.base with
    | Some b when not b.cbuiltin -> b
    | _ -> error loc "%s has no base class with a method %s (CPython raises AttributeError)" c.cname attr in
  match find_method b attr with
  | None -> error loc "the base classes of %s have no method %s (CPython raises AttributeError)" c.cname attr
  | Some m when m.mhost <> None && is_property m -> error loc "super().%s of a host class's property is not supported yet" attr
  | Some m when is_property m && not read -> error loc "%s is a property: read it without calling it" attr
  | Some m when read && not (is_property m) -> error loc "super().%s of a method as a value is not supported yet: call it" attr
  | Some m when m.mhost <> None && Hashtbl.mem Stdmods.abstract (Stdmods.abstract_key m.mcls attr) ->
    error loc "super().%s() of an abstract host method: it has no implementation to call (CPython raises NotImplementedError or runs the stub's body)" attr
  | Some m when implicit_meth m -> error loc "super().%s() of a method without hints is not supported yet: annotate %s.%s" attr m.mcls.cname attr
  | Some m when m.mast.type_params <> [] -> error loc "super().%s() of a generic method is not supported yet" attr
  | Some m when fctx.binding <> Instance && not (is_class_level m) ->
    error loc "super().%s() in a class method: %s.%s needs an object (CPython raises TypeError)" attr m.mcls.cname attr
  | Some m when memo_method fs m Syntax.Memo.cached <> None -> error loc "super().%s() of a method under functools.cache is not supported yet: call self.%s()" attr attr
  | Some m when meth_variants b m <> [] && Hashtbl.mem Syntax.Read_params.of_def (m.mcls.cmod, m.mloc) ->
    let defs = m :: meth_variants b m in
    read_call fs loc attr (List.map (fun (o : meth) -> (o.mcls.cmod, o.mloc)) defs) defs
      ~names:(List.map (fun p -> p.pname) m.msig.params) args kws (fun o args kws -> base_method_call fs loc b o attr args kws)
  | Some m when dynamic_now () && spreads_args args kws ->
    let pre, args, kws = bound_super fs loc (m.mcls.cname ^ "." ^ attr) (Some m) args kws in
    let call = as_bound (base_method_call fs loc b m attr args kws) in
    let res = new_var Hidden.genexpr TAny in
    mk (Comp (pre @ (if call.ty = TNone then [ mk_stmt (ExprStmt call) loc; mk_stmt (Assign (res, to_any loc (mk None_ TNone loc))) loc ]
                     else [ mk_stmt (Assign (res, to_any loc call)) loc ]), res)) TAny loc
  | Some m -> base_method_call fs loc b m attr args kws

(* Method [m] of class [b] itself, called on self (no override of it is called) *)
and base_method_call fs loc (b : cls) (m : meth) _attr args kws =
    let self = match fctx.binding with Class _ -> class_receiver fs loc | _ -> check_expr fs (A.mk (A.Name "self") loc) in
    let sc = match self.ty with TClass k -> k | _ -> Option.get fs.self_cls in
    match method_overloads b m with
    | Some sigs ->
      let pos, named = overload_args fs args kws in
      method_overload_call fs loc b m sigs pos named (fun xs order -> mk (Call (Super m, self :: xs, 0 :: List.map (fun i -> i + 1) order)))
    | None ->
    let of_self t = if mentions_self t then member_ty sc t else member_ty b t in
    List.iter (fun p -> no_inner_self loc sc m.mcls p.pty) m.msig.params;
    let params = List.map (fun p -> { p with pty = of_self p.pty }) m.msig.params in
    let xs, order = bind_args ~floats:(Stdmods.is_std_module m.mcls.cmod) fs loc params args kws in
    let call t = mk (Call (Super m, self :: xs, 0 :: List.map (fun i -> i + 1) order)) t loc in
    if mentions_self m.msig.ret then self_result fs loc sc m.mcls m.msig.ret call
    else if Dunders.order_declines m then
      error loc "super().%s() may give NotImplemented, which %s.%s raises TypeError for where it is called by name: not supported (test here what it declines, or give the comparison a method of its own that both call)"
        m.mname m.mcls.cname m.mname
    else if m.msig.ret = TBool && Dunders.settles m then
      let () = Dunders.any_decline := true in
      call_rt (runtime ~allocates:nothing ~level:Pure (CFunc Dunders.undeclined)) TBool loc [ call TBool ]
    else call (member_ty b m.msig.ret)

(* ThreadPoolExecutor's submit(f, a, b) and map(f, xs): _submit2 and _map1 of stdlib/concurrent/futures/thread.py,
   generic in the arguments' types *)
and pool_function loc home name n =
  match Option.bind (Hashtbl.find_opt pctx.module_globals home) (fun g -> Hashtbl.find_opt g (Printf.sprintf "%s%d" name n)) with
  | Some (GFunc fn) -> fn
  | _ -> error loc "internal error: stdlib/concurrent/futures/thread.py has no %s%d" name n
and pool_call fs loc home (b : expr) attr (args : A.expr list) kws =
  let most = if attr = "submit" then 6 else 3 in
  List.iter (fun (a : A.expr) -> match a.desc with
      | A.Starred _ -> error a.loc "%s() takes its arguments one by one here (no *)" attr | _ -> ()) args;
  let n = List.length args - 1 in
  if n < 0 then error loc "%s() takes the function to call" attr;
  if attr = "submit" then
    List.iter (fun (k : A.keyword) -> error k.kloc "submit() passes its arguments by position here: write a lambda, or a function that makes the call with its keywords") kws;
  if attr = "map" && n = 0 then error loc "map() takes an iterable for each parameter of the function";
  if n > most then
    (if attr = "submit" then error loc "submit() passes at most %d arguments here: pass an object" most
     else error loc "map() takes at most %d iterables here: zip() them" most);
  pool_function_call fs loc home ("_" ^ attr) b args kws
and pool_function_call fs loc home name (b : expr) args kws =
  let fn = pool_function loc home name (List.length args - if name = "_done" then 0 else 1) in
  bind_first ~always:true fs "pool" loc b (fun x ->
      match x.e with
      | Local v -> Hashtbl.replace fs.local_names v.vname (); generic_call fs loc fn (a_name v.vname loc :: args) kws
      | _ -> assert false)

(* A call of a method of an object of class [c] (or of a field holding a function) *)
and object_method_call fs loc (f : A.expr) (b : expr) (c : cls) attr args kws =
  (* an overloaded method of a class of stdlib/ (pathlib's Path.open): the module's overloaded
     function _snk_method_NAME, whose first parameter is the object *)
  let attr = if unnamed_file b && find_method c (then_close attr) <> None then then_close attr else attr in
  let rec overloaded (k : cls) =
    match Hashtbl.find_opt pctx.module_globals k.cmod with
    | Some g when Stdmods.is_std_module k.cmod && (match Hashtbl.find_opt g ("_snk_method_" ^ attr) with Some (GFunc _) -> true | _ -> false) ->
      (match Hashtbl.find_opt g ("_snk_method_" ^ attr) with Some (GFunc fn) -> Some fn | _ -> None)
    | _ -> Option.bind k.base overloaded in
  match find_method c attr with
  | Some _ when attr = "add_done_callback" && is_pool_future c && !cur_mod <> c.cmod && not (Stdmods.in_std_module ()) ->
    (* (_done1: a callback may return anything, which is dropped) *)
    let home = Hashtbl.fold (fun m py found -> if py = pool_module then m else found) mod_pynames "" in
    if List.length args <> 1 || kws <> [] then error loc "add_done_callback() takes the function to call";
    pool_function_call fs loc home "_done" b args kws
  | None when (attr = "submit" || attr = "map") && thread_pool c <> None -> pool_call fs loc (Option.get (thread_pool c)) b attr args kws
  | None when overloaded c <> None -> overload_call ~self:b ~name:attr fs loc (Option.get (overloaded c)) args kws
  | None when is_namedtuple c && attr = "_replace" && dynamic_now () && (match b.e with Local _ | Self | Field ({ e = Local _ | Self; _ }, _, _) -> false | _ -> true) ->
    (* (of a value that is no name: held as an Any, whose method the runtimes have) *)
    method_by_name fs loc (to_any loc b) attr args kws
  (* self.B(...) of a class defined inside the class (a class attribute of dynamic code) *)
  | None when dynamic_now () && inner_attr fs c attr -> method_by_name fs loc (to_any loc b) attr args kws
  | None when is_namedtuple c && attr = "_replace" -> nt_replace fs loc b c args kws
  | None when is_typeddict c && attr = "get" -> td_get fs loc b c args kws
  | None when is_typeddict c -> error loc "a TypedDict's %s() is not supported yet (d[k], d.get(k), `k in d`, len(d) and del d[k] are)" attr
  | None when is_namedtuple c && List.mem attr [ "_asdict"; "_make"; "_fields"; "count"; "index" ] ->
    error loc "a NamedTuple's %s is not supported yet" attr
  | Some m when is_property m -> error loc "%s is a property: read it without calling it" attr
  | Some m when Log_calls.is_method m -> log_call fs loc f attr (Some (b, c)) args kws
  | Some m when meth_variants c m <> [] && Hashtbl.mem Syntax.Read_params.of_def (m.mcls.cmod, m.mloc) ->
    let defs = m :: meth_variants c m in
    read_call fs loc attr (List.map (fun (o : meth) -> (o.mcls.cmod, o.mloc)) defs) defs
      ~names:(List.map (fun p -> p.pname) m.msig.params) args kws (fun (o : meth) args kws ->
          if o == m then own_method_call fs loc f b c (Some m) attr args kws else object_method_call fs loc f b c o.mname args kws)
  | Some m when meth_variants c m <> [] ->
    variant_call loc attr (m :: meth_variants c m) (fun (o : meth) ->
        if o == m then own_method_call fs loc f b c (Some m) attr args kws else object_method_call fs loc f b c o.mname args kws)
  | found -> own_method_call fs loc f b c found attr args kws

(* The arguments of log.Text() or log.Json() where the first is sys.stdout or sys.stderr, which are no values here *)
and log_std fs (args : A.expr list) =
  match args with
  | ({ desc = A.Attribute ({ desc = A.Name m; _ }, ("stdout" | "stderr" as s)); _ } as a) :: rest
    when lookup_local fs m = None && global_of fs m = Some (GModule MSys) ->
    let std = Names.hidden "log_std" in
    Option.iter (Hashtbl.replace fs.menv.globals std) (Hashtbl.find_opt (module_menv fs Log_calls.log_module).globals "_Std");
    Some ({ a with desc = A.Call (A.mk (A.Name std) a.loc, [ A.mk (A.Constant (A.Int (if s = "stdout" then "1" else "2"))) a.loc ], []) } :: rest)
  | _ -> None

(* A call of snakehead.log's that takes `**values` (Log_calls; docs/design/log.md, section 4): [what] of the module,
   or of the Logger or Record [recv]. What it logs is evaluated first, as CPython does, but for what evaluating
   later cannot tell; then the level is tested, and the values are converted and written inside the test:

     if on("app", 20):
         made = emit("app", 20, msg, "path items", "app.py", 12, "load", path, n)
         if made is not None: _deliver(made, ...)    # a sink of the program's is to see it *)
and log_call fs loc (f : A.expr) what recv args kws =
  let shown = match recv with Some (_, c) when c.cname = "Record" -> what | _ -> what in
  let keyed = Log_calls.keywords shown kws in
  (* what tells its locals from another call's: where it ends (a call on what a call gives begins where that does) *)
  let at = { loc with line = loc.end_line; col = loc.end_col } in
  let rec plain (x : expr) = match x.e with
    | Local v -> (not v.boxed) && v.vglobal = None && not (module_var fs v)
    | Self | Int _ | Float _ | Bool _ | Str _ | None_ | EnumMember _ -> true
    | ListLit xs | Call (Builtin { bk = AnyBox | DictLit; _ }, xs, _) -> List.for_all plain xs
    | _ -> false in
  let held = ref [] in
  let hold k (x : expr) =
    if plain x then x
    else begin
      let v, s = hold_hidden fs loc ("log_" ^ k) at x in
      v.cname_ <- Log_calls.held_cpp k at;
      held := s :: !held;
      mk (Local v) x.ty x.loc
    end in
  let given n = List.iteri (fun i (a : A.expr) ->
      match a.desc with
      | A.Starred _ -> error a.loc "* in a call of log.%s() is not supported" shown
      | _ -> if i >= n then error loc "log.%s() takes %d positional argument%s and values by keyword (%d given)" shown n (if n = 1 then "" else "s") (List.length args)) args;
    if List.length args < n then error loc "log.%s() takes %d positional argument%s (%d given)" shown n (if n = 1 then "" else "s") (List.length args) in
  let text (a : A.expr) = expect_ty a.loc ~target:TStr (check_expr fs ~expected:TStr a) in
  let number (a : A.expr) = expect_ty a.loc ~target:TInt (check_expr fs ~expected:TInt a) in
  (* a display holds values of any type, each as it is: [1, 2.5] is no list of floats here. One of what an
     Any cannot hold (an Enum's members) is of its items' type, as elsewhere. A tuple's display is a list's,
     as a record keeps it *)
  let rec data (a : A.expr) = match a.desc with
    | A.Tuple xs | A.List xs -> { a with desc = A.List (List.map data xs) }
    | A.Dict (ks, vs) -> { a with desc = A.Dict (ks, List.map data vs) }
    | _ -> a in
  let value (a : A.expr) =
    let a = data a in
    match a.desc with
    | A.List _ | A.Dict _ ->
      (try check_expr fs ~expected:TAny a with Syntax.Diag.Error _ as e -> (try check_expr fs a with Syntax.Diag.Error _ -> raise e))
    | _ -> check_expr fs a in
  let values () = List.map (fun (k, (a : A.expr)) ->
      let x = as_bound (value a) in
      Log_calls.check_value a.loc ~show:(fun t -> printable_check ~as_repr:true a.loc t) x.ty;
      hold k x) keyed in
  let str_ s = mk (Str s) TStr loc and int_ n = mk (Int n) TInt loc in
  let keys = str_ (String.concat " " (List.map fst keyed)) in
  let any_dict = TDict (TStr, TAny) in
  let rt ?(allocates = nothing) name ty xs =
    call_rt (runtime ~allocates ~level:Heap ~escape:ArgsPrinted (CFunc ("snakehead::log::" ^ name))) ty loc xs in
  let own name = match Hashtbl.find_opt (module_menv fs Log_calls.log_module).globals name with
    | Some (GFunc g) -> g
    | _ -> error loc "internal error: stdlib/_snakehead_log.py has no %s" name in
  let call_own name xs = let g = own name in mk (Call (Func g, xs, List.init (List.length xs) Fun.id)) g.fsig.ret loc in
  let converted xs = rt ~allocates:(Some "converts log values into a dict, which allocates") "converted" any_dict (keys :: xs) in
  (* (a Comp's value is read after its statements: in a local, as a comprehension's list is) *)
  let result (x : expr) =
    if !held = [] then x
    else begin
      let v, s = hold_hidden fs loc "log_made" at x in
      mk (Comp (List.rev (s :: !held), v)) x.ty loc
    end in
  let name = str_ (Log_calls.logger_of !cur_mod) in
  let field (b : expr) c n = match find_field c n with
    | Some fd -> mk (Field (b, c, fd)) (member_ty c fd.fty) loc
    | None -> error loc "internal error: stdlib/_snakehead_log.py has no field %s" n in
  let recv = Option.map (fun ((b : expr), c) -> ensure_fields fs.menv c ~reader:fs; (hold "logger" b, c)) recv in
  let on level = rt "on" TBool [ (if recv = None then name else str_ ""); int_ level ] in
  match (what, recv) with
  | "enabled", None ->
    given 1;
    if kws <> [] then error loc "log.enabled() takes no keyword arguments";
    let x = number (List.hd args) in
    (match x.e with
     | Int n when Int64.compare n (-1000000L) > 0 && Int64.compare n 1000000L < 0 -> on n
     | _ -> rt "wanted" TBool [ name; x ])
  | "bind", None -> given 0; let xs = values () in result (call_own "_logger" [ name; converted xs ])
  | "logger", None -> given 1; let n = hold "name" (text (List.hd args)) in let xs = values () in result (call_own "_logger" [ n; converted xs ])
  | ("bind" | "with_values"), Some (b, c) ->
    given 0;
    let xs = values () in
    let m = Option.get (find_method c ("_" ^ what)) in
    result (mk (Call (Method m, [ b; converted xs ], [ 0; 1 ])) m.msig.ret loc)
  | _ ->
    let level, test = match List.assoc_opt what Log_calls.levels with
      | Some n -> given 1; (int_ n, fun name -> match recv with None -> on n | Some _ -> mk (And [ on n; rt "wanted" TBool [ name; int_ n ] ]) TBool loc)
      | None -> given 2; let l = hold "level" (number (List.hd args)) in (l, fun name -> rt "wanted" TBool [ name; l ]) in
    let msg = hold "msg" (text (List.nth args (List.length args - 1))) in
    let xs = values () in
    let name = match recv with None -> name | Some (b, c) -> field b c "_name" in
    let place = [ str_ (Log_calls.file_of !cur_mod); int_ (Int64.of_int (Log_calls.line_of f loc)); str_ (Log_calls.func_at !cur_mod loc) ] in
    let made_ty = Types.union_ty loc [ (loc, any_dict); (loc, TNone) ] in
    let allocates = Some "writes a log record, which allocates and may run a sink" in
    let emitted = match recv with
      | None -> rt ~allocates "emit" made_ty ([ name; level; msg; keys ] @ place @ xs)
      | Some (b, c) -> rt ~allocates "emit_bound" made_ty ([ field b c "_values"; name; level; msg; keys ] @ place @ xs) in
    let made, s = hold_hidden fs loc "log_values" at emitted in
    made.cname_ <- Log_calls.made_cpp at;
    let k = match made_ty with TUnion ts -> Option.get (List.find_index (fun t -> t <> TNone) ts) | _ -> 0 in
    let local = mk (Local made) made_ty loc in
    let handed = match made_ty with TUnion _ -> mk (UnionGet (local, k)) any_dict loc | _ -> mk (NotNone (local, Passed)) any_dict loc in
    let deliver = mk_stmt (ExprStmt (call_own "_deliver" ([ handed; name; level; msg ] @ place))) loc in
    let written = mk_stmt (If (test name, [ s; mk_stmt (If (mk (IsNone (local, false)) TBool loc, [ deliver ], [])) loc ], [])) loc in
    (* (as a lambda's body it is an expression, which gives None: a local that is never read stands for it) *)
    let v, mark = hold_hidden fs loc Log_calls.mark at (mk (Bool false) TBool loc) in
    mk (Comp (mark :: List.rev !held @ [ written ], v)) TNone loc

(* The call of the method itself, [found] by the name [attr], where no overload of it is a def of its own *)
and own_method_call fs loc (f : A.expr) (b : expr) (c : cls) (found : meth option) attr args kws =
  match found with
  | Some m when implicit_meth m ->
    if String.length attr > 4 && String.sub attr 0 2 = "__" && not (List.mem attr [ "__next__"; "__fspath__"; "__call__" ])
       && not (match fctx.meth with Some t -> Total_ordering.makes t | None -> false) then
      error loc "calling %s directly is not supported" attr;
    implicit_method_call fs loc b m args kws
  | Some m when method_overloads c m <> None && not (String.starts_with ~prefix:"__" attr) ->
    let pos, named = overload_args fs args kws in
    method_overload_call fs loc c m (Option.get (method_overloads c m)) pos named (fun xs order ->
        mk (Call (Method m, b :: xs, 0 :: List.map (fun i -> i + 1) order)))
  | Some m when dynamic_now () && Decl.by_name m -> method_by_name fs loc (to_any loc b) attr args kws
  | Some m ->
    if String.length attr > 4 && String.sub attr 0 2 = "__" && not (List.mem attr [ "__next__"; "__fspath__"; "__call__" ])
       && not (match fctx.meth with Some t -> trampoline_of_name t.mname || Total_ordering.makes t | None -> false) then   (* (the compiler's own call) *)
      error loc "calling %s directly is not supported" attr;
    (* a generic class's method on an instance: in its type arguments *)
    let params = List.map (fun p -> { p with pty = member_ty c p.pty }) m.msig.params in
    List.iter (fun p -> no_inner_self loc c m.mcls p.pty) m.msig.params;
    let mret = member_ty c m.msig.ret in
    (* (in dynamic code, an Any given to a generic method: its instance for Anys, Decl.dynamic_instances) *)
    let for_anys =
      if m.mast.type_params = [] || not (dynamic_now ()) then None
      else
        match List.find_opt (fun (o : meth) -> o != m && shown_own o.mname = m.mname) m.mcls.methods with
        | Some o when List.exists (fun (a : A.expr) -> match a.desc with
            | A.Starred _ | A.GeneratorExp _ | A.Lambda _ -> false
            | _ -> (try (check_expr_ fs a).ty = TAny with Syntax.Diag.Error _ -> false)) (args @ List.map (fun (k : A.keyword) -> k.value) kws) -> Some o
        | _ -> None in
    if for_anys <> None then object_method_call fs loc f b c (Option.get for_anys).mname args kws
    else
    if m.mast.type_params <> [] then begin
      if mentions_self m.msig.ret then no_inner_self loc c m.mcls (TList m.msig.ret);
      (* a generic method: its type arguments inferred as a generic function's *)
      let tys, xs, order, ret = infer_generic fs ~home:m.mcls.cmod ~method_:true loc attr m.mast.type_params params mret args kws in
      mk (Call (GenericMethod (m, tys), b :: xs, 0 :: List.map (fun i -> i + 1) order)) ret loc
    end else
    let iters = if Dunders.trusted m.mcls then `Iter else `No in
    let args, kws = if iters = `Iter then mapping_args fs loc params args kws else (args, kws) in
    let xs, order = bind_args ~floats:(Stdmods.is_std_module m.mcls.cmod) ~iters ~recv:b fs loc params args kws in
    (match memo_method fs m Syntax.Memo.cached with
    | Some g ->
      (* a method under functools.cache: the lookup, told how the call gives self and the others *)
      let place (k : A.keyword) = 1 + Option.get (List.find_index (fun p -> Some p.pname = k.arg) params) in
      let how = Syntax.Memo.how_given ~n:(1 + List.length xs) ~np:(1 + List.length (spread_literals args)) ~apart:false (List.map place kws) in
      if List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) (spread_literals args) then
        error loc "* in a call of a cached method (%s) is not supported yet" attr;
      mk (Call (Func g, mk (Int how) TInt loc :: expect_ty b.loc ~target:(TClass m.mcls) b :: xs, 0 :: 1 :: List.map (fun i -> i + 2) order)) mret loc
    | None ->
    (* an argument left out whose default an override below gives otherwise: the receiver's
       class's default, through the trampoline (Decl.default_trampolines) *)
    let left_out = List.mapi (fun i (p : param) -> match p.pdefault with Some d -> List.nth xs i == d | None -> false) params in
    if is_protocol m.mcls then begin
      let places f = List.filter_map Fun.id (List.mapi (fun i (p : param) -> if f i p then Some i else None) params) in
      let left = places (fun i _ -> List.nth left_out i) and named = places (fun _ p -> List.exists (fun (k : A.keyword) -> k.arg = Some p.pname) kws) in
      if left <> [] || named <> [] then protocol_calls := (m, left, named, loc, !Syntax.Diag.file) :: !protocol_calls
    end;
    let varying = varying_defaults m in
    (match trampoline_of m with
    | Some t when List.exists2 (fun l v -> l && v) left_out varying ->
      let mask = List.fold_left (fun acc (i, l) -> if l then acc lor (1 lsl i) else acc) 0 (List.mapi (fun i l -> (i, l)) left_out) in
      self_result fs loc c m.mcls m.msig.ret (fun mret ->
          mk (Call (Method t, b :: mk (Int (Int64.of_int mask)) TInt loc :: xs, 0 :: 1 :: List.map (fun i -> i + 2) order)) mret loc)
    | _ -> self_result fs loc c m.mcls m.msig.ret (fun mret -> mk (Call (Method m, b :: xs, 0 :: List.map (fun i -> i + 1) order)) mret loc)))
  | None -> (
    match find_field c attr with
    | Some { fty = TFunc _; _ } -> call_value fs loc (field_access fs f.loc b attr) args kws   (* a field holding a function *)
    | Some { fty = TClass k; _ } when find_method k "__call__" <> None -> object_method_call fs loc f (field_access fs f.loc b attr) k "__call__" args kws
    | Some { fty = TType (TClass k); _ } -> type_call fs loc (field_access fs f.loc b attr) k args kws   (* a field holding a class *)
    | Some { fty = TAny; _ } when dynamic_now () -> call_of_any fs loc (to_any f.loc (field_access fs f.loc b attr)) args kws   (* (narrowed by a test: not the field's own path) *)
    | None when const_owner c attr <> None -> constant_call fs loc (field_access fs f.loc b attr) c attr args kws
    | None when Dunders.as_dict b.ty <> None && String.length attr > 0 && attr.[0] <> '_' ->
      (* a method of dict's that the class leaves to the dict it holds (get, keys, items...) *)
      method_call fs loc f (dunder_of fs loc b c "_dict" [] ~order:[ 0 ]) attr args kws
    (* a method the class lacks: a class below it may have it, or it is CPython's AttributeError *)
    | _ when mixed_now () && unboxable b.ty = None -> dyn_method_call fs loc b attr args kws
    | _ -> of_inner_class loc c attr; error loc "%s has no method %s" c.cname attr)

(* o.x of an attribute of the class that objects are given one of too: the object's where it is set,
   else what the class of the object gives *)
and instance_attribute fs loc (b : expr) (c : cls) (f : field) =
  let k = Hashtbl.length fs.vars in
  let hidden name ty = let v = new_var name ty in Hashtbl.replace fs.vars v.vname v; v in
  let o, held = match b.e with
    | Self | Local { vglobal = None; boxed = false; _ } -> (b, [])
    | _ -> let v = hidden (Hidden.attribute_of k) b.ty in (mk (Local v) b.ty loc, [ mk_stmt (Assign (v, b)) loc ]) in
  let ty = member_ty c f.fty in
  let r = hidden (Hidden.attribute_value k) ty in
  let own = mk_stmt (Assign (r, mk (Field (o, c, f)) ty loc)) loc in
  let of_class = mk_stmt (Assign (r, expect_ty loc ~target:ty (class_constant fs loc c f.fname (Some o)))) loc in
  narrowed_field fs (mk (Comp (held @ [ mk_stmt (If (mk (HasField (o, f, false)) TBool loc, [ own ], [ of_class ])) loc ], r)) ty loc)

(* C.key(args), [x] the value of the constant [attr] of [c]: a function or a class *)
and constant_call fs loc (x : expr) (c : cls) attr args kws =
  match x.ty with
  | TFunc _ -> call_value fs loc x args kws
  | TType (TClass k) -> type_call fs loc x k args kws
  | t -> error loc "%s.%s, a %s, is not callable" c.cname attr (ty_name t)

(* -- the special methods the language calls (Dunders) ------------------------------------ *)

(* o.__name__(args) as an operation of the language calls it, the arguments not checked yet:
   each against its parameter's type. [order]: Python's order of evaluation (o is 0). *)
and dunder fs loc (b : expr) (c : cls) name (args : A.expr list) ~order =
  let m = Option.get (find_method c name) in
  let check ?expected (a : A.expr) = match a.desc with A.Slice _ -> slice_object fs a name c.cname | _ -> check_expr fs ?expected a in
  let xs =
    if implicit_meth m || method_overloads c m <> None || List.length m.msig.params < List.length args then List.map (fun (a : A.expr) -> (a.loc, check a)) args
    else List.mapi (fun i (a : A.expr) -> (a.loc, check ~expected:(member_ty c (List.nth m.msig.params i).pty) a)) args in
  dunder_of fs loc b c name xs ~order

(* The same, the arguments checked. *)
and dunder_of fs loc (b : expr) (c : cls) name (args : (A.loc * expr) list) ~order =
  let m = Option.get (find_method c name) in
  Dunders.check_shape loc c m (List.length args);
  if implicit_meth m then
    mk (Call (Method m, b :: List.map snd args, order)) (instantiate_method fs loc m (List.map (fun (_, (x : expr)) -> x.ty) args)) loc
  else match method_overloads c m with
  | Some sigs -> method_overload_call fs loc c m sigs (List.map snd args) [] (fun xs _ -> mk (Call (Method m, b :: xs, order)))
  | None -> begin
    let xs = List.mapi (fun i (at, (x : expr)) ->
        let target = member_ty c (List.nth m.msig.params i).pty in
        (* d | other of two classes that are dicts in CPython: the other's dict *)
        let x = match (target, Dunders.as_dict x.ty) with
          | TDict _, Some k when Dunders.trusted c -> dunder_of fs at x k "_as_dict" [] ~order:[ 0 ]
          | _ -> x in
        into ?who:(param (List.nth m.msig.params i).pvar) (hinted_var (List.nth m.msig.params i).pvar) (fun () -> expect_ty at ~target x)) args in
    List.iter (fun p -> no_inner_self loc c m.mcls p.pty) m.msig.params;
    self_result fs loc c m.mcls m.msig.ret (fun t -> mk (Call (Method m, b :: xs, order)) t loc)
  end

(* A call of the overloaded method [m] of an object of a [c]: [call] makes it of the arguments
   and their order (without self) *)
and method_overload_call fs loc (c : cls) (m : meth) sigs pos named call =
  let impl = { params = List.map (fun p -> { p with pty = member_ty c p.pty }) m.msig.params; ret = member_ty c m.msig.ret } in
  List.iter (fun p -> no_inner_self loc c m.mcls p.pty) m.msig.params;
  if mentions_self m.msig.ret then no_inner_self loc c m.mcls (TList m.msig.ret);
  overload_pick fs loc (m.mcls.cname ^ "." ^ m.mname) ~std:(Dunders.trusted m.mcls) sigs impl pos named (fun xs order -> call xs order impl.ret loc)

(* What a built-in gives of an object [x] through the first of its class's methods [names]: abs(x)
   is x.__abs__(), round(x, n) x.__round__(n) with [args] the rest. None where [x] is no object
   with one. [ret]: the type the built-in's result must have. *)
and special_result fs loc (x : expr) names (args : expr list) (ret : ty option) =
  match (x.ty, List.find_opt (fun n -> Dunders.find x.ty n <> None) names) with
  | TClass c, Some n ->
    let m = Option.get (find_method c n) in
    let r = match method_overloads c m with
      | Some sigs ->
        method_overload_call fs loc c m sigs args [] (fun xs order -> mk (Call (Method m, x :: xs, 0 :: List.map (fun i -> i + 1) order)))
      | None ->
        let ps = m.msig.params in
        let given = List.length args in
        if given > List.length ps || List.exists (fun p -> p.pkind = KwOnly || p.pkind = VarArgs) ps then
          error loc "%s.%s does not take the %d argument(s) this call gives it" c.cname n given;
        (* the others by their defaults *)
        let rest = List.filteri (fun i _ -> i >= given) ps in
        let rest = List.map (fun (p : param) -> match p.pdefault with
            | Some d -> d
            | None -> error loc "%s.%s needs its argument %s here" c.cname n p.pname) rest in
        let xs = List.mapi (fun i (a : expr) -> expect_ty a.loc ~target:(member_ty c (List.nth ps i).pty) a) args in
        if m.mast.type_params <> [] || implicit_meth m then
          dunder_of fs loc x c n (List.map (fun (a : expr) -> (a.loc, a)) args) ~order:(List.init (1 + given) Fun.id)
        else
          let left_out = List.mapi (fun i _ -> i >= given) ps in
          (* (a default an override gives otherwise: as object_method_call) *)
          match trampoline_of m with
          | Some w when List.exists2 (fun l v -> l && v) left_out (varying_defaults m) ->
            let mask = List.fold_left (fun acc (i, l) -> if l then acc lor (1 lsl i) else acc) 0 (List.mapi (fun i l -> (i, l)) left_out) in
            self_result fs loc c m.mcls m.msig.ret (fun t ->
                mk (Call (Method w, x :: mk (Int (Int64.of_int mask)) TInt loc :: xs @ rest, List.init (2 + List.length ps) Fun.id)) t loc)
          | _ -> self_result fs loc c m.mcls m.msig.ret (fun t -> mk (Call (Method m, x :: xs @ rest, List.init (1 + List.length ps) Fun.id)) t loc) in
    (match ret with
     | Some t when not (equal_ty r.ty t) -> error loc "%s of %s must be annotated -> %s" n c.cname (ty_name t)
     | _ -> ());
    Some r
  | _ -> None

(* len(o): __len__'s result, checked as CPython's len() does (a standard module's own is not
   negative) *)
and dunder_len fs loc (b : expr) (c : cls) =
  let n = dunder_of fs loc b c "__len__" [] ~order:[ 0 ] in
  if n.ty <> TInt then error loc "__len__ of %s must be annotated -> int" c.cname;
  if Dunders.trusted c then n else call_rt (runtime ~allocates:nothing ~fails:true ~escape:ArgsPrinted (CFunc "snakehead::len_result")) TInt loc [ n ]

(* The truth of an object: its __bool__, else its __len__ is not 0 *)
and dunder_truth fs loc (b : expr) (c : cls) =
  match Dunders.truth b.ty with
  | Some "__bool__" ->
    let t = dunder_of fs loc b c "__bool__" [] ~order:[ 0 ] in
    if t.ty <> TBool then error loc "__bool__ of %s must be annotated -> bool" c.cname;
    t
  | _ -> mk (Compare (A.NotEq, dunder_len fs loc b c, mk (Int 0L) TInt loc)) TBool loc

(* iter(o) and reversed(o): the iterator __iter__ (__reversed__) gives *)
and dunder_iter fs ?(name = "__iter__") loc (b : expr) (c : cls) =
  if name = "__iter__" && unnamed_file b && iterate_object b <> None then Option.get (iterate_object b) else
  let it = dunder_of fs loc b c name [] ~order:[ 0 ] in
  match (it.ty, iterate_object it) with
  | (TIter _ | TGen _), _ -> it
  | _, Some it -> it
  | _ -> error loc "%s of %s must give an iterator: an Iterator[T] (a generator, or iter() of something), or an object of a class with __next__" name c.cname

(* x op= v where x's class has the in-place method (__iadd__): what x becomes *)
and dunder_iop fs loc (x : expr) op (v : expr) =
  match (Dunders.iop x.ty op, x.ty) with
  | Some name, TClass c ->
    let m = Option.get (find_method c name) in
    let v = match (m.msig.params, v.ty) with
      | [ { pty = TIter _; _ } ], (TIter _ | TGen _) -> v
      | [ { pty = TIter _; _ } ], _ when Dunders.trusted m.mcls -> iter_for fs (Some x) v
      | _ -> v in
    Some (dunder_of fs loc x c name [ (loc, v) ] ~order:[ 0; 1 ])
  | _ -> None

(* -- TypedDict ------------------------------------------------------------------------ *)

(* The facts of the runtime's TypedDict helpers (snakehead::key_check...): they read the object (or
   write its keys) and keep nothing. *)
and td_fact ?(fails = false) ?(writes = false) ~level name = runtime ~allocates:nothing ~fails ~writes ~level ~escape:ArgsPrinted (CFunc name)

(* TypedDict [c]'s key written as [k] (a str literal): its field and place. *)
and td_key (c : cls) (k : A.expr) =
  match k.desc with
  | A.Constant (A.Str n) -> (
    let fields = (generic_of c).fields in
    match List.find_index (fun f -> f.fname = n) fields with
    | Some i -> (List.nth fields i, i)
    | None -> error k.loc "TypedDict %s has no key \"%s\"" c.cname n)
  | _ -> error k.loc "a TypedDict's key must be a str literal (each key has its own type)"

(* A TypedDict read more than once (d.get(k), "k" in d of a required key): a name or a field *)
and td_simple (d : expr) what =
  match d.e with
  | Local _ | Self | Field ({ e = Local _ | Self; _ }, _, _) -> ()
  | _ -> error d.loc "%s on a TypedDict is supported on a name or a field yet" what

(* d["k"]: its field; for a key not required, once d is known to have it (snakehead::key_check, a
   KeyError otherwise) *)
and td_read loc (d : expr) (c : cls) ((f : field), i) =
  let obj = if td_required c f.fname then d
    else call_rt (td_fact ~fails:true ~level:Pure "snakehead::key_check") d.ty loc
        [ d; mk (Int (Int64.of_int i)) TInt loc; mk (Str f.fname) TStr loc ] in
  mk (Field (obj, c, f)) (member_ty c f.fty) loc

(* d.get("k"), d.get("k", default): a required key's value; a missing one's None or default *)
and td_get fs loc (d : expr) (c : cls) (args : A.expr list) kws =
  if kws <> [] then error loc "get() takes no keyword arguments";
  let k, default = match args with
    | [ k ] -> (k, None)
    | [ k; v ] -> (k, Some v)
    | _ -> error loc "get() takes a key and maybe a default" in
  let f, i = td_key c k in
  let t = member_ty c f.fty in
  let value = mk (Field (d, c, f)) t loc in
  if td_required c f.fname then begin
    (match default with Some v -> ignore (check_expr fs ~expected:t v); td_simple d "get() with a default" | None -> ());
    value
  end else begin
    td_simple d "get() of a key that is not required";
    let has = call_rt (td_fact ~level:Pure "snakehead::has_key") TBool loc [ d; mk (Int (Int64.of_int i)) TInt loc ] in
    match default with
    | Some v ->
      let x = check_expr fs ~expected:t v in
      if not (equal_ty (unwiden x).ty t || equal_ty x.ty (base_ty t)) then
        error v.loc "a default of type %s for a key of type %s is not supported yet (give one of type %s)" (ty_name x.ty) (ty_name t) (ty_name t);
      mk (IfExp (has, value, expect_ty v.loc ~target:t x)) t loc
    | None ->
      let r = union_ty loc [ (loc, base_ty t); (loc, TNone) ] in
      mk (IfExp (has, expect_ty loc ~target:r (widen value), expect_ty loc ~target:r (mk None_ TNone loc))) r loc
  end

(* A TypedDict from its keys and values in source order (a dict literal, keyword arguments):
   every required key given, each once, each value of its key's type. The constructor takes
   them in the class's order, a missing key's place empty (None_, not evaluated), and the
   order they were given in (the call's evaluation order), which is the dict's. *)
and td_make fs loc (c : cls) (items : (string * A.loc * A.expr) list) =
  let fields = (generic_of c).fields in
  let given = List.map (fun (n, kloc, (v : A.expr)) ->
      match List.find_index (fun f -> f.fname = n) fields with
      | Some i ->
        let t = member_ty c (List.nth fields i).fty in
        (i, expect_ty v.loc ~target:t (check_expr fs ~expected:t v))
      | None -> error kloc "TypedDict %s has no key \"%s\"" c.cname n) items in
  let order = List.map fst given in
  if List.length (List.sort_uniq compare order) <> List.length order then error loc "a key given twice";
  List.iteri (fun i f ->
      if td_required c f.fname && not (List.mem i order) then error loc "missing key \"%s\" for TypedDict %s" f.fname c.cname) fields;
  let xs = List.mapi (fun i _ -> match List.assoc_opt i given with Some x -> x | None -> mk None_ TNone loc) fields in
  mk (Call (Ctor (c, fresh_site ()), xs, order)) (TClass c) loc

(* p._replace(f=v): a new NamedTuple of p's fields, those named replaced (p read again for each
   other field, so it must be a name or a field). *)
and nt_replace fs loc (b : expr) (c : cls) args (kws : A.keyword list) =
  if args <> [] then error loc "_replace() takes keyword arguments only";
  (match b.e with
   | Local _ | Self | Field ({ e = Local _ | Self; _ }, _, _) -> ()
   | _ -> error loc "_replace() is supported on a name or a field yet");
  let fields = (generic_of c).fields in
  let given = List.map (fun (k : A.keyword) ->
      match k.arg with
      | Some n -> (
        match List.find_index (fun f -> f.fname = n) fields with
        | Some i ->
          let t = member_ty c (List.nth fields i).fty in
          (i, expect_ty k.value.loc ~target:t (check_expr fs ~expected:t k.value))
        | None -> error k.kloc "%s has no field %s" c.cname n)
      | None -> error k.kloc "** arguments are not supported") kws in
  let xs = List.mapi (fun i f ->
      match List.assoc_opt i given with
      | Some x -> x
      | None -> mk (Field (b, c, f)) (member_ty c f.fty) loc) fields in
  let order = List.map fst given in
  let order = order @ List.filter (fun i -> not (List.mem i order)) (List.init (List.length fields) Fun.id) in
  mk (Call (Ctor (c, fresh_site ()), xs, order)) b.ty loc

(* A call of a method of a list, dict, set or str (container_method) *)
and container_method_call fs loc (b : expr) (t : ty) attr args (kws : A.keyword list) =
  (* (a generator expression, or one that needs its expected type, is none: checked below) *)
  let is_any (a : A.expr) = (match a.desc with
      | A.Starred _ | A.GeneratorExp _ | A.Lambda _ -> false
      | _ -> (try (check_expr_ fs a).ty = TAny with Syntax.Diag.Error _ -> false)) in
  if t = TStr && dynamic_now () && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws
     && List.exists is_any (args @ List.map (fun (k : A.keyword) -> k.value) kws) then
    (* a str's method with an Any argument: which it is (find(x, None), join(a tuple)) is known when
       it runs *)
    let names = List.map (fun (k : A.keyword) -> Option.get k.arg) kws in
    let spec = "callmethod:" ^ attr ^ (if names = [] then "" else "/" ^ String.concat "," names) in
    let xs = List.map (fun a -> as_bound (check_any fs a)) (args @ List.map (fun (k : A.keyword) -> k.value) kws) in
    dyn spec (if attr = "join" then TStr else TAny) loc (b :: xs)
  else
  let args = if t = TStr && kws <> [] then str_kw_args loc attr args kws else args in
  let kws = if t = TStr then [] else kws in
  (* d.get(k) of a dict whose values may be None: d.get(k, None). And d.get(k, None), d.pop(k, None)
     of one whose values may not: the value or None, as d.get(k) *)
  let attr, args = match t, attr, args with
    | TDict (_, v), "get", [ k; { desc = A.Constant A.None_; _ } ] when kws = [] && not (takes_none v) -> ("get", [ k ])
    (* d.get(k) of values that may be None themselves: d.get(k, None) *)
    | TDict (_, v), "pop", [ k; { desc = A.Constant A.None_; _ } ] when kws = [] && not (takes_none v) -> ("pop_or_none", [ k ])
    | TDict (_, v), "get", [ k ] when kws = [] && takes_none v && v <> TAny && not (Builtins.pointer_reference v) -> (attr, [ k; A.mk (A.Constant A.None_) loc ])
    | _ -> (attr, args) in
  let xs = if t = TStr && attr = "join" then List.map (as_list_arg fs) args else args in
  if kws <> [] then error loc "%s.%s() takes no keyword arguments here" (ty_name t) attr;
  match container_method ~loc t attr (List.length xs) with
  | None when (match t with TList (TClass c) -> is_frame_summary c | _ -> false) && List.mem attr [ "format"; "format_frame_summary" ] ->
    traceback_not_yet ~hint:"extract_tb gives a list[FrameSummary]; format_tb formats it" loc (Printf.sprintf "StackSummary.%s" attr)
  | None -> error loc "%s.%s() with %d argument(s) is not supported yet" (ty_name t) attr (List.length xs)
  | Some _ when t = TList TAny && List.mem attr [ "remove"; "index"; "count" ] ->
    error loc "%s.%s() is not supported: it compares the elements, and Any values must be narrowed before they are compared" (ty_name t) attr
  | Some (ptys, ret, writes, fails) when (match t with TList e -> compared_by_eq e | _ -> false) && List.mem attr [ "remove"; "index"; "count" ] ->
    (* elements compared by __eq__, as CPython does *)
    let e = match t with TList e -> e | _ -> assert false in
    comparing e (fun () -> error loc "%s.%s() is not supported yet: an element's field cannot be compared as CPython does" (ty_name t) attr);
    let xs' = into_elements b (fun () -> List.map2 (fun (a : A.expr) pt -> let x = check_expr fs ~expected:pt a in expect_ty a.loc ~target:pt x) xs ptys) in
    (* remove() writes the list: Heap, so that the evaluation order keeps reads of it around it *)
    (* a class's own __eq__ may have effects and error: ordered as a call *)
    let own = own_eq e in
    call_rt (runtime ~allocates:nothing ~fails:(fails || own) ~writes ~level:(if writes || own then Heap else Pure) (CFunc ("snakehead::py_" ^ attr))) ret loc (b :: xs')
  | Some (ptys, ret, writes, fails) ->
    (match t with
     | TList e when List.mem attr [ "remove"; "index"; "count" ] ->
       compared_by_identity e (fun () ->
           error loc "%s.%s() is not supported yet: a class below the elements' defines __eq__, which would compare them" (ty_name t) attr)
     | _ -> ());
    let xs' = into_elements b @@ fun () -> List.mapi (fun i ((a : A.expr), pt) ->
        let x = check_expr fs ~expected:pt a in
        let x = if t = TStr && attr = "join" then settle (Raises "can only join an iterable") x else x in
        (* str.join takes any iterable of str: a str, its characters (" ".join("abc")) *)
        let x = if t = TStr && attr = "join" then (match x.ty with
            | TDictView _ -> view_list x
            | TStr -> call_rt_ (method_fact ~allocates:(Some "allocates a list") ~writes:false ~fails:false "chars") (TList TStr) x.loc [ x ] [ 0 ]
            | _ -> x) else x in
        if container_arg_read t attr (List.length xs) i then expect_read a.loc ~target:pt x else expect_ty a.loc ~target:pt x)
        (List.combine xs ptys) in
    let compared = match (t, attr) with
      | TList _, ("remove" | "index" | "count") | TDict _, ("get" | "pop") | TSet _, ("remove" | "discard") -> true
      | _ -> false in
    (match xs' with
     | x :: rest when compared && u64_as_int x && not (attr = "get" && rest = []) ->
       (* xs.count(m), d.get(m, v)...: a u64 compared by its value, as `in` does *)
       call_rt (runtime ~allocates:nothing ~fails ~writes ~level:(if writes then Heap else Pure) (CFunc ("snakehead::" ^ attr ^ "_u64"))) ret loc
         (b :: unwiden x :: rest)
     | _ -> call_rt (container_method_info t attr ~nargs:(List.length xs) ~ret ~writes ~fails) ret loc (b :: xs'))

(* g.send(x), g.throw(e), g.close() of a generator *)
and generator_method_call fs loc (b : expr) (y : ty) (t : ty) attr (args : A.expr list) kws =
  if kws <> [] then error loc "%s() takes no keyword arguments" attr;
  match (attr, args, t) with
  | ("throw" | "close"), _, TIter _ ->
    error loc "an Iterator has no %s(): annotate the generator Generator[Y, S, R]" attr
  | "close", [], _ -> call_builtin (GenOp "close") TNone loc [ b ]
  | "send", [ a ], TGen (_, s, _) ->
    let x = expect_ty a.loc ~target:s (check_expr fs ~expected:s a) in
    call_builtin (GenOp "send") y loc [ b; x ]
  | "send", [ _ ], _ -> error loc "send() needs the generator's send type: annotate it Generator[Y, S, R]"
  | "throw", [ a ], _ ->
    let x = match a.desc with
      | A.Name n when (match Hashtbl.find_opt fs.menv.globals n with Some (GClass _) -> lookup_local fs n = None | _ -> false) ->
        check_expr fs { a with desc = A.Call (a, [], []) }   (* g.throw(Stop): an instance of it *)
      | _ -> check_expr fs a in
    (match x.ty with
     | TClass c when subclass c (base_exception fs.menv) -> ()
     | t -> error a.loc "throw() takes an exception, not a %s" (ty_name t));
    call_builtin (GenOp "throw") y loc [ b; x ]
  | _ -> error loc "%s.%s() with %d argument(s) is not supported" (ty_name t) attr (List.length args)

(* A call of an overloaded function that takes an int or a float (math.floor), its argument an Any
   of dynamic code: which overload is known when it runs. f(x) if isinstance(x, int) else f(x as
   a float), x evaluated once; None where no argument is such an Any. *)
and overload_by_kind fs loc (fn : func) (args : A.expr list) kws =
  let sigs = Hashtbl.find overloads (func_key fn) in
  let takes i t = List.exists (fun ((sg : signature), _) ->
      match List.nth_opt sg.params i with Some p -> equal_ty p.pty t | None -> false) sigs in
  (* (a generator expression, or one that needs its expected type, is none: checked below) *)
  let is_any (a : A.expr) = (match a.desc with
      | A.Starred _ | A.GeneratorExp _ | A.Lambda _ -> false
      | _ -> (try (check_expr_ fs a).ty = TAny with Syntax.Diag.Error _ -> false)) in
  let rec first i = function
    | [] -> None
    | a :: rest -> if takes i TInt && takes i TFloat && is_any a then Some (i, a) else first (i + 1) rest in
  match if dynamic_now () then first 0 args else None with
  | None -> None
  | Some (i, a) ->
    let x = new_var (Hidden.overload_arg a.loc i) TAny in
    Hashtbl.replace fs.vars x.vname x;
    let set = mk_stmt (Assign (x, check_expr fs a)) loc in
    let name = A.mk (A.Name x.vname) a.loc in
    let test = A.mk (A.Call (A.mk (A.Name "isinstance") loc, [ name; A.mk (A.Name "int") loc ], [])) loc in
    let call kind =
      let v = A.mk (A.Call (A.mk (A.Name kind) a.loc, [ name ], [])) a.loc in
      let args = List.mapi (fun k b -> if k = i then v else b) args in
      match overload_by_kind fs loc fn args kws with Some r -> r | None -> overload_call fs loc fn args kws in
    let ints = call Dynamic.to_int_name in
    let floats = call Dynamic.to_float_name in
    let e = mk (IfExp (check_expr fs test, ints, floats)) ints.ty loc in
    let r = new_var (Hidden.overload_result loc i) e.ty in
    Hashtbl.replace fs.vars r.vname r;
    Some (mk (Comp ([ set; mk_stmt (Assign (r, e)) loc ], r)) e.ty loc)

(* gzip.open() and its kin: a standard open() that takes a file too, whose implementation takes any mode *)
and opens_file (fn : func) =
  fn.name = "open" && Stdmods.is_std_module fn.fmod
  && (match fn.fsig.params with
      | { pty = TUnion ts; _ } :: _ -> List.exists (function TClass c -> not (is_protocol c) | _ -> false) ts
      | _ -> false)

(* A call of an overloaded function: its arguments checked once, then matched against its
   overloads in order, as mypy does; the first that takes them is the call's, which gives its
   result type. The call is the implementation's, each argument converted to its parameter and
   the result from the implementation's type to the overload's. *)
and overload_call ?self ?name fs loc (fn : func) (args : A.expr list) kws =
  let std = Stdmods.is_std_module fn.fmod in
  let pos, named = overload_args fs args kws in
  let pos = Option.to_list self @ pos in
  (* dynamic code's open(p): the path, an Any, is a str, so that a literal mode chooses the class;
     one that also takes a file (gzip.open()) tells them apart itself *)
  let takes_file = opens_file fn in
  let pos = match pos with
    | x :: rest when x.ty = TAny && dynamic_now () && fn.name = "open" && std && not takes_file ->
      expect_ty x.loc ~target:TStr x :: rest
    | _ -> pos in
  let picked () =
    overload_pick ~skip:(if self = None then 0 else 1) fs loc (Option.value name ~default:fn.name) ~std (List.map fst (Hashtbl.find overloads (func_key fn))) fn.fsig pos named
      (fun slots order -> mk (Call (Func fn, slots, order)) fn.fsig.ret loc) in
  (* dynamic code's open(): the mode, any str, chooses the class when the program runs, and the file is
     an Any *)
  let dynamic = if self = None && dynamic_now () && fn.name = "open" && std
                   && (match Syntax.Diag.quietly picked with _ -> false | exception Syntax.Diag.Error _ -> true)
    then (match Option.bind (Hashtbl.find_opt pctx.module_globals fn.fmod) (fun g -> Hashtbl.find_opt g "open_dynamic") with
        | None when takes_file -> Some (GFunc fn)   (* (its implementation takes any mode) *)
        | found -> found) else None in
  match dynamic with
  | Some (GFunc any) ->
    let params = any.fsig.params in
    if List.length pos > List.length params then error loc "open() takes at most %d arguments here" (List.length params);
    List.iter (fun (n, _) -> if not (List.exists (fun p -> p.pname = n) params) then error loc "open() has no parameter %s" n) named;
    let slots = List.mapi (fun i p ->
        match (List.nth_opt pos i, List.assoc_opt p.pname named, p.pdefault) with
        | Some x, _, _ | None, Some x, _ -> expect_ty x.loc ~target:p.pty x
        | None, None, Some d -> d
        | None, None, None -> error loc "missing argument %s" p.pname) params in
    to_any loc (mk (Call (Func any, slots, List.init (List.length params) Fun.id)) any.fsig.ret loc)
  | _ -> picked ()

(* The defs of the other overloads of [fn], where one is generic (Syntax.Overloads.variants) *)
and func_variants fs (fn : func) =
  if fn.name = "" || fn.name.[0] = '$' then []
  else
    let globals = (module_menv fs fn.fmod).globals in
    let rec from k = match Hashtbl.find_opt globals (Syntax.Overloads.variant k fn.name) with
      | Some (GFunc g) when g.fmod = fn.fmod -> g :: from (k + 1)
      | _ -> [] in
    from 1

and meth_variants (c : cls) (m : meth) =
  if m.mname = "" || m.mname.[0] = '$' then []
  else
    let rec from k = match List.find_opt (fun (o : meth) -> o.mname = Syntax.Overloads.variant k m.mname) m.mcls.methods with
      | Some o -> o :: from (k + 1)
      | None -> [] in
    ignore c; from 1

(* The call of the first of the overloads' defs that takes the arguments, as mypy does *)
and variant_call : 'a. A.loc -> string -> 'a list -> ('a -> expr) -> expr = fun loc name defs call ->
  match List.find_opt (fun d -> try Syntax.Diag.quietly (fun () -> ignore (call d)); true with Syntax.Diag.Error _ -> false) defs with
  | Some d -> call d
  | None -> error loc "no overload of %s takes these arguments" name

(* The same of the defs of one with a parameter of Iterable, Sequence or Mapping (Syntax.Read_params), each with
   its place: the first that takes the arguments; or, where the body reads such a parameter once, an iterator of
   what a call gives (a str, a dict, a range, a view). [asked]: the arguments by the names of their parameters. *)
and read_call : 'a. fscope -> A.loc -> string -> (string * A.loc) list -> 'a list -> names:string list -> A.expr list -> A.keyword list
  -> ('a -> A.expr list -> A.keyword list -> expr) -> expr = fun fs loc name places defs ~names args kws call ->
  let made = Option.get (Hashtbl.find_opt Syntax.Read_params.of_def (List.hd places)) in
  let quiet f = try Syntax.Diag.quietly (fun () -> ignore (f ())); true with Syntax.Diag.Error _ -> false in
  let all = List.combine places defs in
  let takes args kws = List.find_opt (fun (at, d) -> not (Hashtbl.mem read_failed at) && quiet (fun () -> call d args kws)) all in
  let made_of args kws (at, d) = Hashtbl.replace read_called at loc; call d args kws in
  let iterator (a : A.expr) =
    let l = a.loc in
    match a.desc with
    | A.Call ({ desc = A.Name "range"; _ }, _, []) when builtin_name fs "range" ->
      let v = A.mk (A.Name Hidden.elt) l in
      Some (a_call "iter" [ A.mk (A.ListComp (v, [ { A.target = v; iter = a; ifs = [] } ])) l ] l)
    | _ ->
      match (try Some (Syntax.Diag.quietly (fun () -> check_expr fs a)).ty with Syntax.Diag.Error _ -> None) with
      | Some TStr | Some (TDictView _) -> Some (a_call "iter" [ a ] l)
      | Some (TDict _) -> Some (a_call "iter" [ A.mk (A.Call (A.mk (A.Attribute (a, "keys")) l, [], [])) l ] l)
      | _ -> None in
  let given p (a : A.expr) = match List.assoc_opt p made.params with
    | Some "Iterable" -> Option.map (fun x -> (p, x)) (iterator a)
    | _ -> None in
  match takes args kws with
  | Some d -> made_of args kws d
  | None ->
    let changed = ref [] in
    let change p a = match p with
      | Some p -> (match given p a with Some (p, x) -> changed := p :: !changed; x | None -> a)
      | None -> a in
    let args' = List.mapi (fun i a -> change (List.nth_opt names i) a) args in
    let kws' = List.map (fun (k : A.keyword) -> { k with value = change k.arg k.value }) kws in
    let found = if !changed = [] then None else takes args' kws' in
    (match found, List.find_opt (fun p -> not (List.mem p made.once)) !changed with
     | Some _, Some p ->
       error loc "%s reads %s more than once, or gives it on: only a list, a tuple or an iterator can be given here yet: make a list of it, list(...)" name p
     | Some d, None -> made_of args' kws' d
     | None, _ ->
       (* a def that takes them, whose body does not check for their types *)
       match List.find_opt (fun (at, d) -> Hashtbl.mem read_failed at && quiet (fun () -> call d args kws)) all with
       | Some (at, _) ->
         let (l : A.loc), why = Hashtbl.find read_failed at in
         error loc "%s does not take this: with a parameter of this type its line %d is an error: %s" name l.line why
       | None ->
         (* (the list's def says it, of the type written) *)
         match call (List.hd defs) args kws with
         | x -> x
         | exception Syntax.Diag.Error (l, why) ->
           let kind = match List.sort_uniq compare (List.map snd made.params) with [ k ] -> k | _ -> "" in
           let had = if kind = "Mapping" then "expected dict[" else "expected list[" in
           if kind = "" || not (String.starts_with ~prefix:had why) then raise (Syntax.Diag.Error (l, why))
           else
             let n = String.length had in
             error l "expected %s[%s" kind (String.sub why n (String.length why - n)))

(* Whether [f], just checked, is a def that a call gave no arguments yet, and that has an error: it is left out *)
and read_alternative : 'a. string -> string -> A.loc -> (unit -> 'a) -> 'a option = fun md name loc check ->
  if not (String.starts_with ~prefix:"$ov" name && Hashtbl.mem Syntax.Read_params.of_def (md, loc)) then Some (check ())
  else begin
    let closures = mctx.closures and method_closures = mctx.method_closures in
    try Some (check ()) with
    | Syntax.Diag.Error (l, why) when not (Hashtbl.mem read_called (md, loc)) ->
      mctx.closures <- closures; mctx.method_closures <- method_closures;
      Hashtbl.replace read_failed (md, loc) (l, why);
      None
  end

(* The arguments of a call of overloads, checked without a type expected *)
and overload_args fs (args : A.expr list) kws =
  (List.map (fun a -> check_expr fs a) args,
   List.map (fun (k : A.keyword) ->
       match k.arg with
       | Some n -> (n, check_expr fs k.value)
       | None -> error k.kloc "** arguments are not supported") kws)

(* The signatures of a method's overloads (Decl.declare_method_overloads), as class [c] sees them *)
and method_overloads (c : cls) (m : meth) =
  if implicit_meth m then None
  else
    Option.map (List.map (fun ((sg : signature), _) ->
        { params = List.map (fun p -> { p with pty = member_ty c p.pty }) sg.params; ret = member_ty c sg.ret }))
      (Hashtbl.find_opt overloads (meth_key m))

(* The call of the overloads [sigs] of an implementation of signature [impl] with the arguments
   [pos] and [named]; [call] makes it of the implementation's arguments and their order. *)
and overload_pick ?(skip = 0) fs loc name ~std (sigs : signature list) (impl : signature) (pos : expr list) (named : (string * expr) list) call =
  (* the arguments by the overload's parameters, converted to them, in source order *)
  let try_sig (sg : signature) =
    let n = List.length (List.filter (fun p -> p.pkind <> KwOnly) sg.params) in
    if List.length pos > n then None else
    try
      let given = List.mapi (fun i x -> (List.nth sg.params i, x)) pos
                  @ List.map (fun (nm, x) ->
                      match List.find_opt (fun p -> p.pname = nm) sg.params with
                      | Some p -> (p, x)
                      | None -> raise Not_found) named in
      let names = List.map (fun ((p : param), _) -> p.pname) given in
      if List.length (List.sort_uniq compare names) <> List.length names then raise Not_found;
      List.iter (fun p -> if p.pdefault = None && not (List.mem p.pname names) then raise Not_found) sg.params;
      Some (List.map (fun ((p : param), (x : expr)) ->
          (p.pname, into ?who:(param p.pvar) (hinted_var p.pvar) (fun () -> expect_ty x.loc ~target:p.pty (if std then std_float fs p.pty x else x)))) given)
    with Not_found | Syntax.Diag.Error _ -> None in
  let rec pick = function
    | [] when name = "open" && std
              && (match List.nth_opt pos 1 with Some x -> x.ty = TStr && lit_of_expr x = None
                                              | None -> (match List.assoc_opt "mode" named with Some x -> x.ty = TStr && lit_of_expr x = None | None -> false)) ->
      error loc "open()'s mode is not known when compiling, and it chooses the class of the file: write it as a literal (an `if` with an open() for each mode), or give the parameter a Literal type"
    | [] ->
      error loc "no overload of %s takes (%s)%s" name
        (String.concat ", " (List.map (fun (x : expr) -> ty_name x.ty) (List.filteri (fun i _ -> i >= skip) pos) @ List.map (fun (n, (x : expr)) -> n ^ "=" ^ ty_name x.ty) named))
        (if List.exists (fun (x : expr) -> x.ty = TAny) (pos @ List.map snd named)
         then ": an Any argument must be narrowed first (isinstance(x, T)), as for object" else "")
    | sg :: rest -> (match try_sig sg with Some g -> (sg, g) | None -> pick rest) in
  let sg, given = pick sigs in
  let params = impl.params in
  let index nm = Option.get (List.find_index (fun (p : param) -> p.pname = nm) params) in
  let slots = List.map (fun (p : param) ->
      match List.assoc_opt p.pname given with
      | Some x -> expect_ty x.loc ~target:p.pty x
      | None -> (match p.pdefault with Some d -> d | None -> error loc "missing argument %s" p.pname)) params in
  let order = List.map (fun (nm, _) -> index nm) given in
  let order = order @ List.filter (fun i -> not (List.mem i order)) (List.init (List.length params) Fun.id) in
  let call = call slots order in
  (* the result as the overload gives it *)
  if equal_ty sg.ret impl.ret then call
  else
    match (impl.ret, sg.ret) with
    | TUnion ts, TUnion _ -> mk (UnionCast call) sg.ret loc
    | TUnion ts, r ->
      let k = Option.get (List.find_index (equal_ty r) ts) in
      call_rt (runtime ~allocates:nothing ~fails:true (CFunc (Printf.sprintf "snakehead::overload_member<%d>" k))) r loc [ call ]
    | TOptional _, r -> call_rt (runtime ~allocates:nothing ~fails:true (CFunc "snakehead::overload_not_none")) r loc [ call ]
    | TAny, r -> any_get call r   (* the box read as the overload's type, its tag checked *)
    | _ -> assert false

(* The names of the module defining a generic function or class ([home], a C++ module name),
   where its type parameters' bounds are written. *)
and home_env fs home =
  match Option.bind home (Hashtbl.find_opt pctx.module_globals) with
  | Some globals -> { globals }
  | None -> fs.menv

(* The function of bisect or heapq that takes `less`, where [fn] is called on a list of objects
   ordered by a method of their class, which its T: Ordered does not admit: _heappush_objects *)
and objects_path (e : A.expr) = match e.desc with
  | A.Name _ -> true
  | A.Attribute (b, _) -> objects_path b
  | A.Subscript (b, i) -> objects_path b && (objects_path i || Dunders.is_constant i)
  | _ -> false
and objects_function fs (fn : func) (args : A.expr list) =
  match args with
  | a :: _ when (fn.fmod = "bisect" || fn.fmod = "heapq") && !cur_mod <> fn.fmod && objects_path a -> (
    match (Option.bind (Hashtbl.find_opt pctx.module_globals fn.fmod) (fun g -> Hashtbl.find_opt g (objects_variant fn.name)), (check_expr fs a).ty) with
    | Some (GFunc by), TList t when object_order t -> Some by
    | _ -> None)
  | _ -> None

(* A call of a generic function: its type parameters are inferred from the arguments, in
   order, so that a lambda argument knows its parameter types from earlier arguments. *)
and generic_call fs loc (fn : func) (args : A.expr list) kws =
  match args with
  | ({ desc = A.Call _ | A.Subscript _ | A.Attribute _; _ } as a) :: rest
    when (fn.fmod = "bisect" || fn.fmod = "heapq") && !cur_mod <> fn.fmod && not (objects_path a)
         && Option.bind (Hashtbl.find_opt pctx.module_globals fn.fmod) (fun g -> Hashtbl.find_opt g (objects_variant fn.name)) <> None ->
    (* the list first, once, then by its name *)
    bind_first ~always:true fs "heap" loc (check_expr fs a) (fun x ->
        match x.e with
        | Local v -> Hashtbl.replace fs.local_names v.vname (); generic_call fs loc fn (a_name v.vname a.loc :: rest) kws
        | _ -> assert false)
  | _ ->
  match objects_function fs fn args with
  | Some by ->
    let less = { A.arg = Some "less"; value = order_lambda loc A.Lt; kloc = loc } in
    generic_call fs loc by args (kws @ [ less ])
  | None ->
  let args, kws = std_counted_args loc fn args kws in
  let tys, xs, order, ret = infer_generic fs ~home:fn.fmod loc fn.name fn.fast.type_params fn.fsig.params fn.fsig.ret args kws in
  mk (Call (Generic (fn, tys), xs, order)) ret loc

(* The standard functions whose optional arguments `*args` counts (functools.reduce:,
   itertools.islice:; no value of the argument type can stand for "not given"). typeshed
   gives them overloads, so mypy rejects a call of the wrong arity: so does the checker, when
   the arity is known (no `*` argument; with one, the stdlib function raises CPython's
   TypeError when it runs, as CPython does and mypy accepts). reduce's `initial=` (CPython 3.14
   takes it by keyword) is passed as the third argument. *)
and std_counted_args loc (fn : func) (args : A.expr list) kws =
  let spread = List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args in
  match (Stdmods.is_std_module fn.fmod, fn.fmod, fn.name) with
  | true, "functools", "reduce" ->
    let initial, kws = List.partition (fun (k : A.keyword) -> k.arg = Some "initial") kws in
    let args = args @ List.map (fun (k : A.keyword) -> k.value) initial in
    let n = List.length args in
    if not spread && n > 3 then
      error loc "reduce() takes at most 3 arguments (%d given): CPython raises this TypeError when the call runs, mypy rejects it (no overload variant of \"reduce\" matches)" n;
    (args, kws)
  | true, "itertools", "islice" ->
    let n = List.length args in
    if not spread && kws = [] && n < 2 then
      error loc "islice expected at least 2 arguments, got %d: CPython raises this TypeError when the call runs, mypy rejects it (no overload variant of \"islice\" matches)" n;
    if not spread && kws = [] && n > 4 then
      error loc "islice expected at most 4 arguments, got %d: CPython raises this TypeError when the call runs, mypy rejects it (no overload variant of \"islice\" matches)" n;
    (args, kws)
  | _ -> (args, kws)

(* A call that binds a type parameter T to a union, an optional or an object ([names] bound to
   [tys]) makes `T | None` one flat union, as Python's is, while the C++ template's `T | None`
   is std::variant<T, std::monostate>. The call converts a generic function's parameter or
   result that is `T | None` itself (snakehead::nest_union, snakehead::flat_union);
   elsewhere it would not, and the C++ would not compile (a variant of a variant, or a pointer
   where a variant is expected). So a `T | None` nested in another type (`tuple[T | None, int]`,
   `list[T | None]`, `Callable[[T | None], int]`), and any of a generic method's, is rejected
   there for such a T: a compile-time error where CPython runs the program. *)
and none_of_flat_unions loc ~method_ name names tys (params : param list) fret =
  let binds = List.combine names tys in
  let flat v = match List.assoc_opt v binds with
    | Some (TUnion _ | TOptional _) -> true
    | Some b -> is_reference b
    | None -> false in
  let none_union = function
    | TUnion [ TVar v; TNone ] | TUnion [ TNone; TVar v ] | TOptional (TVar v) | TMaybe (TVar v) when flat v -> Some v
    | _ -> None in
  let children = function
    | TClass { origin = Some _; targs; _ } -> targs
    | TList t | TTupleOf t | TSet t | TFrozenSet t | TOptional t | TMaybe t | TIter t | TCoro t | TJob t | TType t -> [ t ]
    | TGen (y, s, r) -> [ y; s; r ]
    | TDict (a, b) -> [ a; b ]
    | TTuple ts | TUnion ts -> ts
    | TFunc (ps, r) -> ps @ [ r ]
    | _ -> [] in
  let rec inside t = List.find_map (fun c -> match none_union c with Some v -> Some v | None -> inside c) (children t) in
  let found t =
    match t with
    | TUnion [ TVar _; TNone ] when not method_ -> inside t   (* converted at the call *)
    | _ -> ( match none_union t with Some v -> Some v | None -> inside t) in
  let positions = List.map (fun p -> ("parameter " ^ p.pname, p.pty)) params @ [ ("result", fret) ] in
  List.iter (fun (what, t) ->
      match found t with
      | None -> ()
      | Some v ->
        error loc "this call of %s binds %s to %s, which its %s (%s) cannot take yet: with %s bound to a union, an optional or an object, `%s | None` works only as a generic function's%s own parameter or result, not nested in another type (a compile-time difference: CPython runs it)"
          name v (ty_name (List.assoc v binds)) what (ty_name t) v v
          (if method_ then " (not a method's)" else "")) positions

(* The type arguments of a call of a generic function or method ([tps], its parameters and
   result): inferred from the arguments in source order, so that a lambda argument knows its
   parameter types from earlier arguments; then the arguments in parameter order (defaults
   filled in), their evaluation order and the result's type. *)
and infer_generic fs ?home ?(method_ = false) ?(ctor = false) loc name (tps : A.type_param list) (params : param list) (fret : ty) (args : A.expr list) kws =
  let args = spread_literals args in
  let n = List.length params in
  let npos = List.length (List.filter (fun p -> p.pkind = Positional || p.pkind = PosOnly) params) in
  let vararg = List.find_index (fun p -> p.pkind = VarArgs) params in
  if vararg = None && List.length args > npos then error loc "%s takes %d argument(s), not %d" name npos (List.length args);
  (* each argument with its parameter, in source order: a value for it, one item of *args
     (`Item) or a list or tuple spread into *args (`Spread) *)
  let positional = List.mapi (fun j (a : A.expr) ->
      match a.desc with
      | A.Starred s when j >= npos && vararg <> None -> (Option.get vararg, s, `Spread)
      | A.Starred s -> error s.loc "a * argument filling parameters by position in a call of the generic function %s is not supported yet" name
      | _ when j < npos -> (j, a, `One)
      | _ -> (Option.get vararg, a, `Item)) args in
  let given = positional @ List.map (fun (k : A.keyword) ->
      match k.arg with
      | None -> error k.kloc "** arguments are not supported"
      | Some kn -> (
        match List.find_index (fun p -> p.pname = kn && p.pkind <> VarArgs) params with
        | Some i ->
          if (List.nth params i).pkind = PosOnly then error k.kloc "%s is a positional-only parameter: pass it by position" kn;
          (i, k.value, `One)
        | None -> error k.kloc "unexpected keyword argument %s" kn)) kws in
  List.iteri (fun j (i, (a : A.expr), how) ->
      if how = `One && List.exists (fun (i', _, _) -> i' = i) (List.filteri (fun j' _ -> j' < j) given) then
        error a.loc "argument %s given twice" (List.nth params i).pname) given;
  pctx.generic_count <- pctx.generic_count + 1;
  (* fresh names, which cannot meet the caller's own type parameters *)
  let names = List.map (fun (t : A.type_param) -> t.tname) tps in
  let fresh = List.map (fun n -> (n, n ^ "'" ^ string_of_int pctx.generic_count)) names in
  let rec rename = function
    | TVar n -> TVar (match List.assoc_opt n fresh with Some m -> m | None -> n)
    (* a generic class's constructor: the class itself in its parameters (Node[T] | None in
       Node's own __init__) is its instance at the fresh names, which the arguments bind *)
    | TClass g when g.origin = None && g.tparams == tps -> TClass (instantiate g (List.map (fun (_, m) -> TVar m) fresh))
    | t -> map_ty rename t in
  let bound : (string * ty) list ref = ref [] in
  let bounds = type_param_bounds (home_env fs home) tps in
  (* a constrained type parameter given a bool and an int (or an int and a float) takes their
     join where it meets the constraints, as mypy solves it: and_(True, 1) is an int *)
  let tower = function TBool -> Some 0 | TInt -> Some 1 | TFloat -> Some 2 | _ -> None in
  let tower_param m = match List.find_opt (fun (_, m') -> m' = m) fresh with
    | Some (orig, _) -> (match List.assoc_opt orig bounds with Some (TConstraints _) -> true | _ -> false)
    | None -> false in
  let open_ t = List.exists (fun (_, m) -> mentions_var m t) fresh in
  let rec subst = function
    | TVar n as t when List.exists (fun (_, m) -> m = n) fresh -> (match List.assoc_opt n !bound with Some b -> b | None -> t)
    (* T | None with T bound to a union (int | str, int | None): one union of all the members,
       as Python's union is flat (a nested one would be a variant of a variant) *)
    | TUnion ts ->
      let ts' = List.map subst ts in
      (* a member substituted: the union written anew (Node | None is a null pointer) *)
      if not (List.for_all2 (==) ts ts') && not (List.exists open_ ts') then Types.union_ty loc (List.map (fun t -> (loc, t)) ts')
      else TUnion ts'
    | t -> map_ty subst t in
  (* C[T] | None given a C[int] (not an optional or None): T from the C[int] *)
  let rec unify (a : A.expr) p t =
    let p = match p with TMaybe p when open_ p -> or_none p | p -> p in
    match (p, t) with
    | TOptional p, t when open_ p && (match t with TOptional _ | TNone -> false | _ -> true) -> unify a p t
    | TOptional p, TNone when open_ p -> ()   (* None: tells nothing of T *)
    (* the same through a union with None (T | None, list[T] | None): the argument binds the
       member that is not None; None binds nothing; a union with None, its other members *)
    | TUnion ps, t when open_ p && List.mem TNone ps -> (
      match List.filter (fun q -> q <> TNone) ps, t with
      | [ _ ], TNone -> ()
      | [ q ], TUnion us when List.mem TNone us -> (
        match List.filter (fun u -> u <> TNone) us with
        | [ u ] -> unify a q u
        | [] -> unify_ a p t
        | us -> unify a q (Types.union_ty a.loc (List.map (fun u -> (a.loc, u)) us)))   (* int | str | None: T = int | str *)
      | [ q ], (TOptional u) -> unify a q u
      | [ q ], t -> unify a q t
      | qs, t -> unify_members a p qs t)
    | TTupleOf p, TTuple (_ :: _ as us) when open_ p -> List.iter (unify a p) us   (* (1, 2) for a tuple[T, ...] *)
    | TUnion ps, t when open_ p -> unify_members a p ps t
    | _ -> unify_ a p t
  (* `S | Pattern[S]`: each member of the argument's type against the member of its shape, else
     against the type parameter *)
  and unify_members (a : A.expr) p ps t =
    let us = match t with TUnion us -> us | TOptional u -> [ u; TNone ] | t -> [ t ] in
    let shaped q u = match (q, u) with
      | TClass { origin = Some g; _ }, TClass j -> generic_of j == g
      | TFunc (qs, _), TFunc (us, _) -> List.length qs = List.length us
      | (TList _, TList _ | TDict _, TDict _ | TSet _, TSet _ | TTuple _, TTuple _) -> true
      | TVar _, _ -> false
      | q, u -> not (open_ q) && assignable ~target:q u in
    List.iter (fun u ->
        if u <> TNone then
          match List.find_opt (fun q -> shaped q u) ps, List.find_opt (function TVar _ as q -> open_ q | _ -> false) ps with
          | Some q, _ -> unify a q u
          | None, Some q -> unify a q u
          | None, None -> unify_ a p t) us
  and unify_ (a : A.expr) =
    Types.unify ~unknown:(fun n -> List.exists (fun (_, m) -> m = n) fresh)
      ~bind:(fun n t ->
          match List.assoc_opt n !bound with
          | None -> if t = TNone then error a.loc "None cannot tell the type of %s" (ty_name (TVar n)); bound := (n, t) :: !bound
          | Some b when equal_ty b t -> ()
          | Some b when tower_param n && tower b <> None && tower t <> None ->
            if compare (tower t) (tower b) > 0 then bound := (n, t) :: List.remove_assoc n !bound
          | Some b -> error a.loc "expected %s, got %s" (ty_name b) (ty_name t))
      ~leaf:(fun p t ->
          if not (open_ p) && not (assignable ~target:p t) then error a.loc "expected %s, got %s" (ty_name p) (ty_name t)
          else if open_ p then error a.loc "expected %s, got %s" (ty_name (subst p)) (ty_name t)) in
  let item_ty = function TTupleOf t -> t | t -> t in
  (* a value of dynamic code for an Iterable parameter of a standard module: a list of its items *)
  let any_items loc x = fst (iter_source fs (dyn_to loc ~target:(TList TAny) (dyn "builtin:list*1" TAny loc [ x ]))) in
  (* a lambda whose parameter types are still open, or a generic function given as a value, is
     checked after the other arguments, which may fix them (takewhile(lambda x: x < 5, xs)); the
     arguments keep their order otherwise *)
  let pt_of i how =
    let p = List.nth params i in
    match rename (if how = `One then p.pty else item_ty p.pty) with
    | TVar m when tower_param m -> TVar m   (* stays open: a later argument may widen it *)
    | t -> subst t in
  let generic_fn n = match lookup_local fs n, global_of fs n with
    | None, Some (GFunc { fast = { type_params = _ :: _; _ }; _ }) -> true | _ -> false in
  (* a class for a Callable parameter (defaultdict(int, ...)): what it makes, where that is known *)
  let class_fn n pt = match pt with
    | (TFunc (ps, r) | TOptional (TFunc (ps, r))) when class_as_callable fs n ->
      let made = match n with
        | "int" -> Some TInt | "float" -> Some TFloat | "str" -> Some TStr | "bool" -> Some TBool
        | _ -> (match global_of fs n with Some (GClass c) when c.tparams = [] -> Some (TClass c) | _ -> None) in
      (match made with Some t when open_ r && not (List.exists open_ ps) -> Some (TFunc (ps, t)) | _ -> Some pt)
    | _ -> None in
  let later (_, (i, (a : A.expr), how)) = (match a.desc with
      | A.Name n when class_fn n (pt_of i how) <> None -> open_ (pt_of i how)
      | A.Lambda _ -> open_ (pt_of i how)
      | A.Name n -> generic_fn n && open_ (pt_of i how)   (* a generic function as a value: reduce(operator.add, xs) *)
      | _ -> false) in
  let numbered = List.mapi (fun j g -> (j, g)) given in
  let first, rest = List.partition (fun g -> not (later g)) numbered in
  let checked = List.map (fun (j, (i, (a : A.expr), how)) -> (j, (
      let pt = pt_of i how in
      let a = match pt with
        | (TIter _ | TOptional (TIter _)) when how <> `Spread && Option.fold ~none:false ~some:Stdmods.is_std_module home -> enum_as_list fs a
        | _ -> a in
      (* an open type guides only a lambda (its parameter types); other values give theirs *)
      let x = match (a.desc, how) with
        (* (and a standard module's function given a range or a tuple display: random.sample(range(100), 5)) *)
        | _ when (ctor || method_ || (match a.desc with A.Call ({ desc = A.Name "range"; _ }, _, []) -> builtin_name fs "range" | A.Tuple _ -> true | _ -> false))
                 && how = `One && Dunders.iterable_param pt <> None && Option.fold ~none:false ~some:Stdmods.is_std_module home
                 (* (a list of ints for an Iterable[float]: converted below) *)
                 && not (Dunders.iterable_param pt = Some TFloat && match a.desc with A.List _ -> not ctor | _ -> false) ->
          let t = Option.get (Dunders.iterable_param pt) in
          iterable_arg fs ~whole:ctor ~open_:(open_ t) t a
        | A.Lambda _, _ -> check_expr fs ~expected:pt a
        | A.Name n, `One when class_fn n pt <> None -> check_expr fs ?expected:(class_fn n pt) a
        | A.Name n, `One when generic_fn n && not (open_ pt) -> check_expr fs ~expected:pt a
        | _, `Spread -> check_expr fs a
        | _ -> if open_ pt then callable_wanted fs ~expected:pt (check_expr fs a) else check_expr fs ~expected:pt a in
      (* a `T | Any` (Hir.TMaybe): that type for a type parameter that may be any; a T where the
         parameter's bound or constraints, or its form, have no place for None *)
      let x = match pt with
        | TVar m when maybe_none x && open_ pt
                      && not (List.exists (fun (orig, fresh) -> fresh = m && List.mem_assoc orig bounds) fresh) -> unwiden x
        | _ when maybe_none x && open_ pt && not (takes_none pt) ->
          settle (Raises (Printf.sprintf "expected %s, got NoneType" (match x.e with Widen { ty = TMaybe t; _ } -> ty_name t | _ -> ty_name pt))) x
        | _ -> x in
      (* an Iterable[T] parameter of a standard module: a list's, a tuple's or a str's iterator *)
      let x = match (pt, x.ty) with
        | TIter TAny, (TList t | TTupleOf t) when dynamic_now () && how <> `Spread && t <> TAny -> any_items a.loc (to_any a.loc x)
        | TIter TAny, (TTuple _ | TStr) when dynamic_now () && how <> `Spread -> any_items a.loc (to_any a.loc x)
        | TOptional (TIter TFloat), TList (TInt | TBool) when how <> `Spread && Option.fold ~none:false ~some:Stdmods.is_std_module home ->
          (* (random.choices' weights given as ints: a copy of them as floats) *)
          fst (iter_source fs (call_rt (runtime ~allocates:(Some "allocates a list") ~escape:ArgsPrinted (CFunc "snakehead::list_as_floats")) (TList TFloat) x.loc [ x ]))
        | (TIter _ | TOptional (TIter _)), (TList _ | TTupleOf _ | TStr) when how <> `Spread && Option.fold ~none:false ~some:Stdmods.is_std_module home ->
          fst (iter_source fs x)
        (* (wait() and as_completed() of a dict's keys or a set: CPython makes a set of them itself) *)
        | TIter _, (TDict _ | TSet _) when how <> `Spread && Option.bind home (Hashtbl.find_opt mod_pynames) = Some "concurrent.futures._base" ->
          fst (iter_source fs (dict_keys_list x))
        | TIter _, TClass _ when how <> `Spread && Dunders.find x.ty "__iter__" <> None && Option.fold ~none:false ~some:Stdmods.is_std_module home ->
          fst (iter_source fs x)
        | TIter _, TAny when dynamic_now () && how <> `Spread && Option.fold ~none:false ~some:Stdmods.is_std_module home ->
          any_items a.loc x
        | _ -> x in
      (* an i32 for a T: T is i32, where T may be one (not of a list of types without it, such as (int, float)) *)
      let x = match rename (List.nth params i).pty, x.e with
        | TVar m, Widen { ty = TFixed _ as t; _ } when how = `One
            && (match Option.bind (List.find_opt (fun (_, m') -> m' = m) fresh) (fun (orig, _) -> List.assoc_opt orig bounds) with
                | None | Some TOrdered -> true
                | Some (TConstraints cs) -> List.exists (equal_ty t) cs
                | Some (TBound _) -> false) -> unwiden x
        | _ -> x in
      (* a Thread's target (stdlib/threading.py's _call1 and the others, Syntax.Threads): what it
         returns is dropped, as CPython drops it *)
      let x = match x.ty with
        | TFunc (ps, _) when i = 0 && home = Some "threading" && String.starts_with ~prefix:"_call" name -> { x with ty = TFunc (ps, TNone) }
        (* a thread pool's, whose Future is then a Future[Any] that gives None (None is no type argument yet) *)
        | TFunc (ps, TNone) when i = 1 && !cur_mod <> Option.value home ~default:!cur_mod && Option.bind home (Hashtbl.find_opt mod_pynames) = Some pool_module ->
          let given = mk (Call ((match pool_function a.loc (Option.get home) "_none" (List.length ps) with
              | { fast = { type_params = []; _ }; _ } as f -> Func f | f -> Generic (f, ps)), [ x ], [ 0 ])) (TFunc (ps, TAny)) a.loc in
          given
        | _ -> x in
      (match how with
       | `Spread -> (
         match x.ty with
         | TList u | TTupleOf u -> if open_ pt then unify a pt u
         | TTuple us -> if open_ pt then List.iter (unify a pt) us
         | t -> error a.loc "*%s: only a list or a tuple can be spread into arguments" (ty_name t))
       | _ -> if open_ pt then unify a pt x.ty);
      (i, (a, x, how))))) (first @ rest) in
  let checked = List.map snd (List.sort (fun (j, _) (k, _) -> compare j k) checked) in
  let tys = List.map (fun (_, m) ->
      match List.assoc_opt m !bound with
      | Some t -> t
      | None -> error loc "the type of %s could not be inferred from the arguments" (List.assoc m (List.map (fun (a, b) -> (b, a)) fresh))) fresh in
  (* bounds and constraints: what a call binds a type parameter to must meet them *)
  List.iter2 (fun (orig, _) t ->
      match List.assoc_opt orig bounds with
      | Some (TBound (TClass p)) when is_protocol p && t = TAny ->
        error loc "an Any value where %s is expected: an Any cannot become a Protocol (isinstance() with one is not supported); narrow it to a class first" p.cname
      | Some (TBound (TClass p)) when is_protocol p && not (satisfies t (TBound (TClass p))) ->
        error loc "%s does not conform to the Protocol %s: %s" (ty_name t) p.cname
          (match class_of_value t with
           | Some c -> Option.value (conform_error c p) ~default:"its members differ"
           | None -> "it is not a class")
      | Some b when not (satisfies t b) ->
        error loc "%s would be %s, which does not meet its %s" orig (ty_name t)
          (match b with
           | TBound b -> "bound " ^ ty_name b
           | TConstraints cs when Types.is_numeric cs -> "bound Numeric (int, float, the fixed-width ints i8 ... u64 and decimal.Decimal)"
           | TConstraints cs -> "constraints (" ^ String.concat ", " (List.map ty_name cs) ^ ")"
           | TOrdered -> "bound Ordered (int, float, str, bool, fixed-width numbers, tuples of int, float, str and bool, and classes with __lt__, __le__, __gt__ and __ge__)")
      | _ -> ()) fresh tys;
  none_of_flat_unions loc ~method_ name names tys params fret;
  Type_args.note tys;
  let slots = Array.make n None in
  let pack = ref [] in
  List.iter (fun (i, ((a : A.expr), (x : expr), how)) ->
      let pt = subst (rename (List.nth params i).pty) in
      match how with
      | `One ->
        (* a standard function's constrained parameter joined to int or float: a bool or an int
           argument is converted as a standard module's argument is (std_float) *)
        let x = match (rename (List.nth params i).pty, pt) with
          | TVar m, (TInt | TFloat) when tower_param m && Option.fold ~none:false ~some:Stdmods.is_std_module home -> std_float fs pt x
          (* a user function's: the bool is converted too (an int is, for a float, by expect_ty),
             with the warning of an int where a float is expected (SPEC.md 8.1 item 14): CPython keeps the bool *)
          | TVar m, (TInt | TFloat) when tower_param m && x.ty = TBool ->
            Syntax.Diag.warn Syntax.Diag.Diff x.loc ~hint:"write int(x) where the bool becomes a number"
              "a bool given to a constrained type parameter that also takes a number is converted to one, which prints as 1 or 0 (CPython keeps the bool)";
            std_float fs pt x
          | _ -> x in
        let p = List.nth params i in
        slots.(i) <- Some (into ?who:(param p.pvar) (hinted_var p.pvar && not (has_type_var p.pty)) (fun () -> expect_ty a.loc ~target:pt x))
      | `Item -> pack := (expect_ty a.loc ~target:(item_ty pt) x, false) :: !pack
      | `Spread ->
        let t = item_ty pt in
        (match x.ty with
         | TList u | TTupleOf u when spreads_as t u -> ()
         | TTuple us when List.for_all (spreads_as t) us -> ()
         | _ -> error a.loc "a %s spread into *args, whose items are of type %s" (ty_name x.ty) (ty_name t));
        pack := (x, true) :: !pack) checked;
  (* the order of evaluation: *args where its first item is *)
  let order = ref [] in
  List.iter (fun (i, (_, _, how)) -> if how = `One || not (List.mem i !order) then order := i :: !order) checked;
  (match vararg with
   | Some vi -> slots.(vi) <- Some (pack_args (subst (rename (List.nth params vi).pty)) loc (List.rev !pack))
   | None -> ());
  let xs = List.mapi (fun i p ->
      match slots.(i) with
      | Some x -> (if not (List.mem i !order) then order := i :: !order); x
      | None -> (
        match p.pdefault with
        | Some ({ e = (None_ | ToUnion (_, { e = None_; _ })); _ } as d) when has_type_var p.pty ->
          (* None for a `T | None` parameter: of the type this call gives it *)
          order := i :: !order;
          expect_ty loc ~target:(subst (rename p.pty)) (mk None_ TNone d.loc)
        | Some d ->
          order := i :: !order;
          (* a constrained parameter's default, of the type this call gives it (Decl.signature) *)
          let t = subst (rename p.pty) in
          if has_type_var p.pty && not (has_type_var t) && not (equal_ty d.ty t) then expect_ty loc ~target:t d else d
        | None -> error loc "missing %sargument %s" (if p.pkind = KwOnly then "keyword-only " else "") p.pname)) params in
  let ret = subst (rename fret) in
  (* a type parameter used as a dict key or set element must be hashable where it is called *)
  List.iter (fun (p : param) -> check_keys loc (subst (rename p.pty))) params;
  (tys, xs, List.rev !order, ret)

(* The dict keys and set elements in type [t], which a type parameter gave: hashable ones *)
and check_keys loc (t : ty) =
  (match t with
   | TDict (k, _) | TSet k -> require_hashable `Either loc k
   | _ -> ());
  ignore (map_ty (fun u -> (match u with TClass _ -> () | _ -> check_keys loc u); u) t)

(* A generic function as a value of the function type Callable[pts, r]: its type parameters
   from the parameter types. *)
and generic_ref fs loc (fn : func) pts r =
  if fn.generator <> None then error loc "a generator as a value is not supported";
  plain_params loc fn.name fn.fsig.params;
  if List.length pts <> List.length fn.fsig.params then
    error loc "%s takes %d argument(s), where a function of %d is expected" fn.name (List.length fn.fsig.params) (List.length pts);
  let names = List.map (fun (t : A.type_param) -> t.tname) fn.fast.type_params in
  let bound = Hashtbl.create 4 in
  let mismatch () =
    error loc "%s, a %s, is not a %s" fn.name
      (ty_name (TFunc (List.map (fun p -> p.pty) fn.fsig.params, fn.fsig.ret))) (ty_name (TFunc (pts, r))) in
  let unify =
    unify ~unknown:(fun n -> List.mem n names)
      ~bind:(fun n t ->
          match Hashtbl.find_opt bound n with
          | None -> Hashtbl.replace bound n t
          | Some b -> if not (equal_ty b t) then mismatch ())
      ~leaf:(fun p t -> if not (equal_ty p t) then mismatch ()) in
  List.iter2 (fun p t -> unify p.pty t) fn.fsig.params pts;
  let tys = List.map (fun n -> match Hashtbl.find_opt bound n with Some t -> t | None -> mismatch ()) names in
  let bounds = type_param_bounds (home_env fs (Some fn.fmod)) fn.fast.type_params in
  List.iter2 (fun n t ->
      match List.assoc_opt n bounds with
      | Some b when not (satisfies t b) -> error loc "%s would be %s, which does not meet its bound or constraints" n (ty_name t)
      | _ -> ()) names tys;
  let rec subst = function
    | TVar n when List.mem n names -> List.assoc n (List.combine names tys)
    | t -> map_ty subst t in
  let ret = subst fn.fsig.ret in
  if not (equal_ty ret r) then mismatch ();
  mk (GenericRef (fn, tys)) (TFunc (pts, ret)) loc

(* key=None of sort(), sorted(), min() and max(): no key, as CPython takes it *)
and no_none_key (kws : A.keyword list) =
  List.filter (fun (k : A.keyword) -> not (k.arg = Some "key" && (match k.value.desc with A.Constant A.None_ -> true | _ -> false))) kws

(* reverse=True of sort() and sorted(): a constant *)
and sort_reverse fs loc (kws : A.keyword list) =
  match kws with
  | [] -> mk (Bool false) TBool loc
  | [ { arg = Some "reverse"; value = { desc = A.Constant (A.Bool b); _ }; _ } ] -> mk (Bool b) TBool loc
  | [ { arg = Some "reverse"; value; _ } ] -> expect_ty value.loc ~target:TBool (check_expr fs value)
  | _ -> error loc "sorting takes only reverse=... here"

(* One replacement field of an f-string or str.format(): the value with its conversion (!r,
   !s) and spec, written out (checked here as CPython would check it) or made when the program
   runs (checked then). *)
and format_field (loc : A.loc) (v' : expr) conv spec : fpart =
  match spec with
  | `Lit s when dyn_any [ v' ] && conv <> 114 && conv <> 115 -> FValue (dyn ("format:" ^ s) TStr v'.loc [ v' ])
  | `None when dyn_any [ v' ] && conv <> 114 && conv <> 115 -> FValue (dyn "format:" TStr v'.loc [ v' ])
  | `Dyn parts when dyn_any [ v' ] ->
    let v' = if conv = 114 || conv = 115 then dyn (if conv = 114 then "repr" else "str") TStr v'.loc [ v' ] else v' in
    FValue (dyn_to loc ~target:TStr (dyn "builtin:format" TAny loc [ v'; mk (Format parts) TStr loc ]))
  | _ ->
  (* an Any of dynamic code: its str() or repr(), formatted as a str (without either, format()'s:
     a class's __format__) *)
  let v', conv = if dyn_any [ v' ] then (dyn (if conv = 114 then "repr" else if conv = 115 then "str" else "format:") TStr v'.loc [ v' ], 0) else (v', conv) in
  no_any v' "formatting it";
  (* an exception (or None) formats as the str of its str() or repr() (SPEC.md 4.2) *)
  let v', conv = if exc_class v'.ty <> None then (exc_text ~repr:(conv = 114) loc v', 0) else (v', conv) in
  (* !r: repr (quotes a str; the same text for numbers); !s: str, as without a conversion *)
  let v' = match v'.ty with
    | TStr | TEnum _ | TUnion _ | TClass _ | TTuple _ | TVar _ when conv = 114 -> printable_check ~as_repr:true loc v'.ty; call_builtin_ ReprOf TStr v'.loc [ v' ] [ 0 ]
    | _ -> v' in
  (* with a spec, !s and !r format the converted str, not the value: f"{True!s:>5}" is " True",
     f"{5!r:3}" is left-aligned *)
  let v' = match (spec, v'.ty) with
    | `None, _ | _, TStr -> v'
    | _ when conv = 115 -> str_builtin loc v'
    | _ when conv = 114 -> repr_of loc v'
    | _ -> v' in
  (* with a spec an IntEnum or StrEnum member formats as its value, as in CPython *)
  let v' = if spec <> `None then enum_as_value v' else v' in
  (* a u64 with a spec: formatted as itself, its whole range *)
  let as_u64 (v : expr) = match v.e with Widen ({ ty = TFixed k; _ } as x) when past_int k -> x | _ -> v in
  let fn () = match v'.ty with
    | TInt when as_u64 v' != v' -> if (as_u64 v').ty = TFixed I64 then "snakehead::format_i64" else "snakehead::format_u64"
    | TInt -> "snakehead::format_int" | TFloat -> "snakehead::format_float"
    | TStr -> "snakehead::format_str" | TBool -> "snakehead::format_bool"
    | t -> error loc "a format spec on a %s is not supported yet" (ty_name t) in
  (* an object whose class has a __format__ of its own (or an inherited one): it takes the spec *)
  let own_format = match v'.ty with TClass c -> find_method c "__format__" | _ -> None in
  match spec with
  | `None ->
    if own_format = None then printable_check loc v'.ty;
    FValue (via_format v')
  | (`Lit _ | `Dyn _) when own_format <> None ->
    let spec = match spec with `Lit s -> mk (Str s) TStr v'.loc | `Dyn parts -> mk (Format parts) TStr v'.loc | `None -> assert false in
    FValue (mk (Call (Method (Option.get own_format), [ v'; spec ], [ 0; 1 ])) TStr loc)
  | `Lit s ->
    (* Python's format-spec mini-language, checked here as CPython would check it *)
    let generic () =
      let fn = fn () in
      (match Format_parse.spec_error v'.ty s with Some why -> error loc "format spec %S: %s" s why | None -> ());
      FValue (call_rt_ (runtime ~allocates:(Some "allocates a str") (CFunc fn)) TStr v'.loc [ as_u64 v'; mk (Str s) TStr v'.loc ] [ 0; 1 ]) in
    if String.length s >= 3 && s.[0] = '.' && s.[String.length s - 1] = 'f' then begin
      let digits = String.sub s 1 (String.length s - 2) in
      if String.for_all (fun c -> c >= '0' && c <= '9') digits then begin
        (* the fixed-point fast path, for a small precision; a larger one is CPython's too *)
        if v'.ty <> TFloat && v'.ty <> TInt then error loc "the format .Nf needs a number";
        (* CPython's limit is sys.maxsize, the largest Int64 *)
        if Int64.of_string_opt digits = None then error loc "Too many decimal digits in format string";
        match int_of_string_opt digits with
        | Some n when n <= 100 -> FFixed (to_float v', n)
        | _ -> generic ()
      end else generic ()
    end else generic ()
  | `Dyn parts ->
    (* the value first, then the spec's fields, as CPython evaluates them; an invalid spec is
       CPython's ValueError *)
    let fn = fn () in
    FValue (call_rt_ (runtime ~fails:true ~allocates:(Some "allocates a str") (CFunc fn)) TStr v'.loc [ as_u64 v'; mk (Format parts) TStr v'.loc ] [ 0; 1 ])

(* The keyword arguments of a str method as positional ones (split(maxsplit=1) is
   split(None, 1)); a skipped sep of split is None. *)
and str_kw_args loc attr (args : A.expr list) (kws : A.keyword list) =
  let names = match attr with
    | "split" | "rsplit" -> [ "sep"; "maxsplit" ]
    | "splitlines" -> [ "keepends" ]
    | "expandtabs" -> [ "tabsize" ]
    | "replace" -> [ "old"; "new"; "count" ]
    | _ -> if kws = [] then [] else error loc "str.%s() takes no keyword arguments here" attr in
  if kws = [] then args
  else begin
    let slots = Array.make (List.length names) None in
    if List.length args > Array.length slots then error loc "str.%s() takes at most %d arguments" attr (Array.length slots);
    List.iteri (fun i a -> slots.(i) <- Some a) args;
    List.iter (fun (k : A.keyword) ->
        match Option.bind k.arg (fun n -> List.find_index (( = ) n) names) with
        | Some i when slots.(i) = None -> slots.(i) <- Some k.value
        | Some _ -> error k.kloc "argument given twice"
        | None -> error k.kloc "str.%s() has no keyword argument %s" attr (Option.value k.arg ~default:"**")) kws;
    let last = ref (-1) in
    Array.iteri (fun i s -> if s <> None then last := i) slots;
    List.init (!last + 1) (fun i ->
        match slots.(i) with
        | Some a -> a
        | None when i = 0 && (attr = "split" || attr = "rsplit") -> A.mk (A.Constant A.None_) loc
        | None -> error loc "str.%s(): argument %s is missing" attr (List.nth names i))
  end

(* "...".format(args): the template's fields as an f-string's, its numbered ({0}, {}) and
   named ({x}) fields taking the arguments. The arguments are evaluated first, once each, in
   order (hidden locals where they could have effects), as CPython evaluates them before
   formatting. *)
and str_format fs loc (tmpl : string) (args : A.expr list) (kws : A.keyword list) =
  let simple (x : expr) = match x.e with Local _ | Int _ | Float _ | Bool _ | Str _ | Const _ | None_ -> true | _ -> false in
  let pre = ref [] in
  let bind k (x : expr) =
    if simple x then x
    else begin
      let v = new_var (Hidden.arg k) x.ty in
      v.cname_ <- Hidden.arg_cpp k loc;
      pre := !pre @ [ mk_stmt (Assign (v, x)) loc ];
      mk (Local v) x.ty x.loc
    end in
  let positional = List.mapi (fun k a -> bind k (unwiden (check_expr fs a))) args in
  let named = List.mapi (fun k (kw : A.keyword) ->
      match kw.arg with
      | Some n -> (n, bind (List.length args + k) (unwiden (check_expr fs kw.value)))
      | None -> error kw.kloc "** arguments are not supported") kws in
  let positional k =
    match List.nth_opt positional k with Some x -> widen x | None -> error loc "Replacement index %d out of range for positional args tuple" k in
  let named name =
    match List.assoc_opt name named with
    | Some x -> widen x
    | None -> error loc "no keyword argument %s for the field {%s}" name name in
  let parts =
    Format_parse.str_format loc tmpl ~positional ~named ~lit:(fun s -> FLit s) ~lookup:(format_lookup fs loc)
      ~field:(format_field loc) in
  formatted loc !pre parts

(* The text of a format's parts, after the statements [pre] that bind its arguments. *)
and formatted loc pre parts =
  let text = mk (Format parts) TStr loc in
  if pre = [] then text
  else begin
    let res = new_var Hidden.formatted TStr in
    res.cname_ <- Hidden.formatted_cpp loc;
    mk (Comp (pre @ [ mk_stmt (Assign (res, text)) loc ], res)) TStr loc
  end

(* {0.x} and {0[k]} in a str.format() template: an attribute, or an item (an int index of a
   list, a tuple or a str, or a key of a dict: an int where the key is digits, as CPython
   reads it, a str otherwise). *)
and format_lookup fs loc (x : expr) = function
  | `Attr a -> widen (field_access fs loc (unwiden x) a)
  | `Key k ->
    let x = unwiden x in
    let index = if String.for_all (fun c -> c >= '0' && c <= '9') k then int_of_string_opt k else None in
    let r = match (x.ty, index) with
      | TList t, Some i -> mk (Index (x, mk (Int (Int64.of_int i)) TInt loc)) t loc
      | TStr, Some i -> mk (Index (x, mk (Int (Int64.of_int i)) TInt loc)) TStr loc
      | TTuple ts, Some i ->
        if i >= List.length ts then error loc "tuple index out of range";
        tuple_item loc x i
      | TDict (TInt, v), Some i -> mk (Index (x, mk (Int (Int64.of_int i)) TInt loc)) v loc
      | TDict (TStr, v), None -> mk (Index (x, mk (Str k) TStr loc)) v loc
      | TDict (TStr, _), Some _ -> error loc "the key [%s] is an int in a format field, and this dict's keys are strs" k
      | t, _ -> error loc "the lookup [%s] in a format field on a %s is not supported" k (ty_name t) in
    widen r

(* t[k] of a tuple, k a constant within it *)
and tuple_item loc (x : expr) k =
  match x.ty with
  | TTuple ts -> call_rt (runtime ~allocates:nothing ~escape:ArgsPrinted (CFunc (Printf.sprintf "std::get<%d>" k))) (List.nth ts k) loc [ x ]
  | _ -> assert false

(* "...".format_map(d): the template's named fields are d's items (a KeyError where d has
   none); d is evaluated once, first. *)
and str_format_map fs loc (tmpl : string) (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "format_map() takes no keyword arguments";
  let d = match args with [ a ] -> unwiden (check_expr fs a) | _ -> error loc "format_map() takes exactly one argument" in
  let v = match d.ty with
    | TDict (TStr, v) -> v
    | t -> error d.loc "format_map() takes a dict[str, ...] here, not a %s" (ty_name t) in
  let pre, d = bind_once loc 0 d in
  let positional _ = error loc "Format string contains positional fields" in
  let named name = widen (mk (Index (d, mk (Str name) TStr loc)) v loc) in
  let parts =
    Format_parse.str_format loc tmpl ~positional ~named ~lit:(fun s -> FLit s) ~lookup:(format_lookup fs loc)
      ~field:(format_field loc) in
  formatted loc pre parts

(* A value read more than once by a format: a hidden local where reading it again could differ
   (the statements that set it, and the value to read). *)
and bind_once loc k (x : expr) =
  match x.e with
  | Local _ | Int _ | Float _ | Bool _ | Str _ | Const _ | None_ -> ([], x)
  | _ ->
    let v = new_var (Hidden.arg k) x.ty in
    v.cname_ <- Hidden.arg_cpp k loc;
    ([ mk_stmt (Assign (v, x)) loc ], mk (Local v) x.ty x.loc)

(* fmt % args with a literal fmt: each conversion as the f-string field it amounts to, the
   arguments in order (a tuple literal, or one value). CPython's TypeErrors for a wrong count
   or type are errors here. *)
and percent_format loc (fmt : string) (b : expr) : expr =
  (* the arguments: a tuple's items (written out, or read from a tuple value evaluated once), a
     dict's for %(name) conversions, or the one value *)
  let keyed = ref false and positional = ref false in
  ignore (Format_parse.percent loc fmt ~lit:ignore ~conversion:(fun (c : Format_parse.conversion) ->
      if c.key <> None then keyed := true else positional := true));
  if !keyed && !positional then error loc "%%(name) conversions mixed with positional ones are not supported";
  let pre = ref [] in
  let mapping, args = match (b.e, b.ty) with
    | _, TDict (TStr, v) when !keyed ->
      let p, d = bind_once loc 0 b in
      pre := p;
      (Some (d, v), [])
    | _ when !keyed -> error b.loc "format requires a mapping (a dict[str, ...] here)"
    | TupleLit xs, _ -> (None, xs)
    | _, TTuple ts ->
      let p, t = bind_once loc 0 b in
      pre := p;
      (None, List.mapi (fun k _ -> tuple_item b.loc t k) ts)
    | _ -> (None, [ b ]) in
  (* a * width or precision takes an argument before the value: the arguments are evaluated
     first, in order, as CPython builds the tuple before formatting *)
  let stars = ref false in
  ignore (Format_parse.percent loc fmt ~lit:ignore ~conversion:(fun (c : Format_parse.conversion) ->
      if c.star_width || c.star_precision then stars := true));
  let args =
    if not !stars then args
    else List.mapi (fun k x -> let p, x = bind_once loc (k + 1) x in pre := !pre @ p; x) args in
  let rest = ref args in
  let next () = match !rest with x :: r -> rest := r; x | [] -> error loc "not enough arguments for format string" in
  let conversion (cv : Format_parse.conversion) =
    let c = cv.conv and spec = cv.spec and precision = cv.precision in
    let star_arg what =
      let w = widen (next ()) in
      if w.ty <> TInt then error w.loc "* wants int (the %s), not %s" what (ty_name w.ty);
      w in
    let width = if cv.star_width then Some (star_arg "width") else None in
    let prec = if cv.star_precision then Some (star_arg "precision") else None in
    let x = match (mapping, cv.key) with
      | Some (d, v), Some k -> widen (mk (Index (d, mk (Str k) TStr loc)) v loc)
      | _ -> widen (next ()) in   (* a tuple's u8 item: read as an int, as %d reads it *)
    (* the spec: written out, or made when the program runs from the * arguments *)
    let dyn_spec ty =
      if width = None && prec = None then None
      else begin
        let int_of d = function Some (e : expr) -> e | None -> mk (Int d) TInt loc in
        let number what s = match Int64.of_string_opt s with Some n -> n | None -> error loc "%s too big" what in
        let lit_width = if cv.width = "" then 0L else number "width" cv.width in
        let lit_prec = match precision with Some p when p <> "" -> number "precision" p | _ -> 0L in
        let spec = call_rt (runtime ~allocates:(Some "allocates a str") (CFunc "snakehead::percent_spec")) TStr loc
            [ mk (Str cv.flags) TStr loc; mk (Str (String.make 1 c)) TStr loc; mk (Str ty) TStr loc;
              int_of lit_width width; mk (Bool (precision <> None)) TBool loc; int_of lit_prec prec ] in
        Some (`Dyn [ FValue spec ])
      end in
    let num_spec t = match dyn_spec (String.make 1 t) with Some s -> s | None -> `Lit (spec ^ String.make 1 t) in
    match c with
    | 'd' | 'i' | 'u' ->
      if precision <> None then error loc "a precision with %%%c is not supported yet" c;
      let x = match x.ty with
        | TInt | TBool -> x
        | TFloat -> call_builtin FloatToInt TInt x.loc [ x ]
        | t -> error x.loc "%%%c format: a real number is required, not %s" c (ty_name t) in
      format_field loc x 0 (num_spec 'd')
    | 'x' | 'X' | 'o' ->
      if precision <> None then error loc "a precision with %%%c is not supported yet" c;
      (match x.ty with TInt | TBool -> () | t -> error x.loc "%%%c format: an integer is required, not %s" c (ty_name t));
      format_field loc x 0 (num_spec c)
    | 'e' | 'E' | 'f' | 'F' | 'g' | 'G' ->
      let x = match x.ty with
        | TInt -> to_float x
        | TFloat -> x
        | t -> error x.loc "%%%c format: a real number is required, not %s" c (ty_name t) in
      format_field loc x 0 (num_spec c)
    | 's' | 'r' | 'c' ->
      let text = match c with
        | 's' -> str_of x.loc x
        | 'r' -> repr_of x.loc x
        | _ -> (match x.ty with
            (* not chr(): CPython's %c raises OverflowError past the range, as format(n, "c") *)
            | TInt -> call_rt (runtime ~fails:true ~allocates:(Some "allocates a str") (CFunc "snakehead::percent_chr")) TStr x.loc [ x ]
            | t -> error x.loc "%%c of a %s is not supported yet (of an int it is)" (ty_name t)) in
      (match dyn_spec "" with
       | Some s -> format_field loc text 0 s
       | None -> if spec = "" then FValue text else format_field loc text 0 (`Lit spec))
    | 'a' -> error loc "%%a is not supported"
    | _ -> error loc "unsupported format character '%s'" cv.shown in
  let parts = Format_parse.percent loc fmt ~lit:(fun s -> FLit s) ~conversion in
  if !rest <> [] && Option.is_none mapping then error loc "not all arguments converted during string formatting";
  formatted loc !pre parts

(* A bound of a slice with a step: an int, or None when omitted (or written None). *)
and array_bounds fs lo hi st =
  [ slice_bound fs lo; slice_bound fs hi ]
  @ match st with
  | None -> []
  | Some (s : A.expr) -> let x = check_expr fs s in if x.ty <> TInt then error s.loc "a slice step must be an int"; [ x ]

(* What array.array(), extend() and the like take: a tuple display, a range() or a generator as a
   list of its items *)
and array_source fs (e : A.expr) = match e.desc with
  | A.Tuple xs -> { e with desc = A.List xs }
  | A.Call ({ desc = A.Name "range"; _ }, _, []) when builtin_name fs "range" ->
    let v = A.mk (A.Name Hidden.elt) e.loc in
    { e with desc = A.ListComp (v, [ { A.target = v; iter = e; ifs = [] } ]) }
  | _ -> as_list_arg fs e

and slice_bound fs (b : A.expr option) =
  match b with
  | None | Some { desc = A.Constant A.None_; _ } -> mk None_ TNone (match b with Some x -> x.loc | None -> A.no_loc)
  | Some x -> let x' = check_expr fs x in if x'.ty <> TInt then error x.loc "a slice bound must be an int"; x'

(* key=f of sort(), sorted(), min() and max(): a function of one element. A lambda learns its
   parameter's type from the elements. *)
and key_fn fs (elt : ty) (k : A.expr) =
  let builtin = builtin_name fs in
  (* key=len, key=str.lower and the like: the lambda calling it *)
  let lambda body =
    let x = { A.name = Hidden.key; annotation = None; aloc = k.loc } in
    let args = { A.posonlyargs = []; args = [ x ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
    A.mk (A.Lambda (args, body (A.mk (A.Name Hidden.key) k.loc))) k.loc in
  let k = match k.desc with
    | A.Name n when builtin n && List.mem n [ "len"; "abs"; "str"; "int"; "float"; "ord"; "repr" ] ->
      lambda (fun x -> A.mk (A.Call (k, [ x ], [])) k.loc)
    | A.Attribute ({ desc = A.Name "str"; _ }, m) when builtin "str" ->
      lambda (fun x -> A.mk (A.Call (A.mk (A.Attribute (x, m)) k.loc, [], [])) k.loc)
    | _ -> k in
  let x = match k.desc with
    | A.Lambda (_, body) ->
      (* a key (or an item of a tuple of them) of a type `T | Any` (Hir.TMaybe) *)
      let use = Raises "'<' not supported between instances of 'NoneType' and '%T'" in
      let uses = (body, use) :: (match body.desc with A.Tuple xs -> List.map (fun x -> (x, use)) xs | _ -> []) in
      settling uses (fun () -> check_expr fs ~expected:(TFunc ([ elt ], TVar "K'")) k)
    | _ -> callable_wanted fs ~expected:(TFunc ([ elt ], TVar "K'")) (check_expr fs k) in
  match x.ty with
  | TFunc ([ p ], r) when equal_ty p elt ->
    if not (key_comparable r) then error k.loc "a key of type %s is not supported yet (ints, floats, strs, bools and tuples of those are)" (ty_name r);
    x
  | t -> error k.loc "key= must be a function of one %s (this is %s)" (ty_name elt) (ty_name t)

(* key= and reverse= of sort() and sorted(): the key, reverse, and their evaluation order (as
   the parameters 1 and 2 of the runtime function, in source order) *)
and sort_kws fs loc elt (kws : A.keyword list) =
  let key = ref None and reverse = ref None and order = ref [] in
  List.iter (fun (k : A.keyword) ->
      match k.arg with
      | Some "key" -> key := Some (key_fn fs elt k.value); order := !order @ [ 1 ]
      | Some "reverse" -> reverse := Some (sort_reverse fs loc [ k ]); order := !order @ [ 2 ]
      | _ -> error k.kloc "sorting takes only key=... and reverse=... here") kws;
  let reverse = match !reverse with Some r -> r | None -> order := !order @ [ 2 ]; mk (Bool false) TBool loc in
  (!key, reverse, !order)

(* min() and max() with key= or default=, over one iterable or several arguments *)
and min_max_kws fs loc which (args : A.expr list) (kws : A.keyword list) =
  let key = ref None and default = ref None in
  List.iter (fun (k : A.keyword) ->
      match k.arg with
      | Some "key" -> key := Some k
      | Some "default" -> default := Some k
      | _ -> error k.kloc "%s() takes only key=... and default=... as keywords" which) kws;
  (* evaluated in source order: the arguments, then the keywords as written *)
  let kw_order = List.filter_map (fun (k : A.keyword) -> k.arg) kws in
  match args with
  | [ a ] -> (
    (match (a.desc, !key) with
     | A.GeneratorExp _, Some _ ->
       error a.loc "%s() of a generator expression with key= is not supported yet: CPython calls the key between the elements (pass a list comprehension)" which
     | _ -> ());
    taken_after fs loc a (List.map (fun (k : A.keyword) -> k.value) kws) @@ fun a ->
    let xs = as_seq (check_expr fs a) in
    let t = match xs.ty with TList t -> t | t -> error a.loc "%s() of a %s is not supported yet" which (ty_name t) in
    let key_x = Option.map (fun (k : A.keyword) -> key_fn fs t k.value) !key in
    let default_x, ty = match !default with
      | None -> (None, t)
      | Some k -> (
        match k.value.desc with
        | A.Constant A.None_ when is_reference t -> (Some (mk None_ TNone k.value.loc), TOptional t)
        | _ ->
          let d = check_expr fs ~expected:t k.value in
          (Some (expect_ty k.value.loc ~target:t d), t)) in
    let pos name = match List.find_index (( = ) name) kw_order with Some i -> i | None -> 0 in
    match (key_x, default_x) with
    | None, None -> assert false
    | None, Some d when sorted_by_method t && equal_ty ty t -> objects_min_max fs loc which t xs [ d ]
    | None, Some d ->
      if not (sortable t) then error a.loc "%s() of a list[%s] is not supported yet" which (ty_name t);
      call_rt (runtime ~allocates:nothing (CFunc ("snakehead::list_" ^ which ^ "_or"))) ty loc [ xs; d ]
    | Some kx, None -> call_rt (key_runtime ("snakehead::list_" ^ which ^ "_by")) ty loc [ xs; kx ]
    | Some kx, Some d ->
      let order = if pos "key" < pos "default" then [ 0; 1; 2 ] else [ 0; 2; 1 ] in
      call_rt_ (key_runtime ("snakehead::list_" ^ which ^ "_by")) ty loc [ xs; kx; d ] order)
  | _ :: _ :: _ -> (
    if !default <> None then error loc "%s() with several arguments takes no default= (CPython raises TypeError)" which;
    let xs = List.map (check_expr fs) args in
    let t = (List.hd xs).ty in
    List.iter (fun (x : expr) -> if not (equal_ty x.ty t) then
                  error x.loc "%s() mixing %s and %s: CPython gives either type back" which (ty_name t) (ty_name x.ty)) xs;
    match !key with
    | Some k ->
      let kx = key_fn fs t k.value in
      let n = List.length xs in
      (* the key is the runtime function's first parameter, evaluated after the arguments *)
      call_rt_ (key_runtime ("snakehead::" ^ which ^ "_by")) t loc (kx :: xs) (List.init n (fun i -> i + 1) @ [ 0 ])
    | None -> assert false)
  | _ -> error loc "%s() needs arguments" which

(* -- closures --------------------------------------------------------------------- *)

(* The parameters of a nested function with defaults, held by local [v] here or outside. *)
(* Whether the function [n] names has more parameters than [pts], the others with default
   values: it is a value of a Callable of [pts] through a lambda (check_expr). *)
and with_defaults fs n (pts : ty list) =
  match with_defaults_params fs n with
  | Some ps ->
    List.length ps > List.length pts
    && List.for_all (fun p -> p.pkind = Positional) ps
    && List.for_all (fun p -> p.pdefault <> None) (List.filteri (fun i _ -> i >= List.length pts) ps)
  | None -> false

(* The parameters of the function [n] names, where it may be passed through a lambda that
   fills in its defaults (with_defaults): a nested def with defaults, or a module function. *)
and with_defaults_params fs n =
  match lookup_local fs n with
  | Some v -> local_func fs v
  | None -> (
    match Hashtbl.find_opt fs.menv.globals n with
    | Some (GFunc f) when not (implicit_func f) && f.fast.type_params = [] && not (Hashtbl.mem overloads (func_key f))
                          && f.generator = None && f.extern = None -> Some f.fsig.params
    | _ -> None)

and local_func fs (v : var) =
  match List.assoc_opt v.vid fs.local_funcs with
  | Some ps -> Some ps
  | None -> ( match fs.outer with Some o -> local_func o v | None -> None)

(* A call of a function value: positional arguments only. *)
and call_value fs loc (c : expr) (args : A.expr list) kws =
  if kws <> [] then error loc "a function value takes no keyword arguments";
  match c.ty with
  | TFunc (pts, r) ->
    if List.length args <> List.length pts then
      error loc "this %s takes %d argument(s), not %d" (ty_name c.ty) (List.length pts) (List.length args);
    let xs = into (hinted_place c) (fun () -> List.map2 (fun (a : A.expr) t -> expect_ty a.loc ~target:t (check_expr fs ~expected:t a)) args pts) in
    mk (CallValue (c, xs, List.mapi (fun i _ -> i) xs)) r loc
  | _ -> assert false

(* The scope of a closure's body, inside fs. *)
and closure_scope ?(gen_elt = None) fs ~ret params body =
  { (make_scope ~function_scope:true fs.menv ~self_cls:fs.self_cls ~ret ~in_init:false ~gen_elt params body) with outer = Some fs }

(* A closure checked in [inner]: each outer local it reads must be assigned once (a parameter,
   or one assignment outside loops), so that reading its value when the closure is made gives
   what CPython reads when it runs. *)
and make_closure fs inner name loc params ret body =
  List.iter (fun (v : var) ->
      let rec owner s =
        if (match Hashtbl.find_opt s.vars v.vname with Some w -> w == v | None -> false)
        || List.exists (function Some w -> w == v | None -> false) s.handler then Some s
        else match s.outer with Some o -> owner o | None -> None in
      match owner fs with
      | None ->
        (* not a local of an enclosing function: a comprehension's variable (each lambda of
           `[lambda: i for i in xs]` shares the one cell in CPython) *)
        error loc "%s is a comprehension's variable: a closure sharing it is not supported yet" v.vname
      | Some s ->
        let n = W.assignments s.body_ast v.vname + (if List.mem v.vname s.param_names then 1 else 0) in
        (* assigned again after the closure is made: it reads the variable's cell, as CPython
           reads the variable when it runs; nonlocal in the closure: the closure writes it *)
        if n > 1 || List.mem v.vname inner.nonlocals then box fs loc v)
    inner.captures;
  let fast = { A.fname = name; fargs = { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = [];
                                          kwarg = None; defaults = [] };
                body = []; decorators = []; returns = None; type_params = fctx.type_params; is_async = false } in
  let fn = make_func ~body:(share_targets body) ~captures:inner.captures ?captures_self:(if inner.uses_self then inner.self_cls else None)
      ~fmod:!cur_mod ~name ~fsig:{ params; ret } ~floc:loc fast in
  (match fs.self_cls with
   | Some c ->
     (* in a combination of a constrained generic class's method (monomorphise_method), self is
        the instance (Box[int]): the closure belongs to the class the lowering writes *)
     let c = match c.origin with Some g -> g | None -> c in
     mctx.method_closures <- mctx.method_closures @ [ (fn, c) ]
   | None -> mctx.closures <- mctx.closures @ [ fn ]);
  fn

(* A variable shared with a closure that assigns it or reads it after it changes: it moves
   into a heap cell, made once per call of the function owning it. *)
and box fs loc (v : var) =
  if not v.boxed then begin
    let rec owner s =
      if (match Hashtbl.find_opt s.vars v.vname with Some w -> w == v | None -> false)
      || List.exists (function Some w -> w == v | None -> false) s.handler then Some s
      else match s.outer with Some o -> owner o | None -> None in
    match owner fs with
    | None ->
      let clause = Names.hidden "clause_" in
      if String.starts_with ~prefix:clause v.vname then
        error loc "%s, an except clause's name, is read by a function made in a comprehension: not supported yet: assign it to another variable first"
          (String.sub v.vname (String.length clause) (String.length v.vname - String.length clause));
      error loc "%s cannot be shared with a closure" v.vname
    | Some s ->
      (* a parameter gets its cell when the function starts (Decls); a loop, with, except or
         unpacking target takes its value through a hidden local (share_targets) *)
      if s.gen_elt <> None && List.mem v.vname s.param_names then
        error loc "a closure in a generator sharing the parameter %s, which changes, is not supported yet: copy it into a local first" v.vname;
      v.boxed <- true
  end

(* A body whose loop, with, except and unpacking targets that closures share (in cells) bind
   a hidden local first, assigned into the cell at the top of the block (or right after the
   unpacking): `for i in r: ...` becomes `for i_value in r: i = i_value; ...`, so each closure
   reads the one cell, as CPython's closures read the one variable. In a program with threads a
   module variable's too: each store into one is then an Assign, published and atomic (T7). *)
and share_targets (body : stmt list) =
  let shared (v : var) = v.boxed || (v.vglobal <> None && !Syntax.Threads.on) in
  let taken = Hashtbl.create 16 in
  List.iter (fun (v : var) -> Hashtbl.replace taken v.cname_ ()) (Cpp_shape.collect_vars [] body);
  let hidden = Hashtbl.create 4 in
  let rename (v : var) =
    if not (shared v) then v
    else match Hashtbl.find_opt hidden v.vid with
      | Some h -> h
      | None ->
        let rec pick k = let n = v.vname ^ (if k = 0 then "_value" else "_value" ^ string_of_int k) in
          if Hashtbl.mem taken (Names.cpp n) then pick (k + 1) else n in
        let h = new_var (pick 0) v.vty in
        Hashtbl.replace taken h.cname_ ();
        Hashtbl.replace hidden v.vid h;
        h in
  let set (v : var) loc = mk_stmt (Assign (v, mk (Local (rename v)) v.vty loc)) loc in
  let sets vs loc = List.filter_map (fun (v : var) -> if shared v then Some (set v loc) else None) vs in
  let rec block b = List.concat_map stmt b
  and stmt (s : stmt) =
    let re d = { s with s = d } in
    match s.s with
    | If (c, a, b) -> [ re (If (c, block a, block b)) ]
    | While (c, b) -> [ re (While (c, block b)) ]
    | ForRange (v, a, b, k, body) -> [ re (ForRange (rename v, a, b, k, sets [ v ] s.sloc @ block body)) ]
    | ForList (v, x, body) -> [ re (ForList (rename v, x, sets [ v ] s.sloc @ block body)) ]
    | ForIter (v, x, body) -> [ re (ForIter (rename v, x, sets [ v ] s.sloc @ block body)) ]
    | With (m, Some v, en, ex, body) -> [ re (With (m, Some (rename v), en, ex, sets [ v ] s.sloc @ block body)) ]
    | With (m, None, en, ex, body) -> [ re (With (m, None, en, ex, block body)) ]
    | Unpack (vs, x) when List.exists shared vs -> re (Unpack (List.map rename vs, x)) :: sets vs s.sloc
    | Try (b, hs, o, f) ->
      let hs = List.map (fun h ->
          match h.hvar with
          | Some v when shared v ->
            (* a bare raise re-raises what the hidden local holds *)
            let rec reraise b = List.map (fun (s : stmt) ->
                match s.s with
                | Raise (x, Some w) when w.vid = v.vid -> { s with s = Raise (x, Some (rename v)) }
                | If (c, a, b') -> { s with s = If (c, reraise a, reraise b') }
                | While (c, b') -> { s with s = While (c, reraise b') }
                | ForRange (w, a, b', k, body) -> { s with s = ForRange (w, a, b', k, reraise body) }
                | ForList (w, x, body) -> { s with s = ForList (w, x, reraise body) }
                | ForIter (w, x, body) -> { s with s = ForIter (w, x, reraise body) }
                | With (m, w, en, ex, body) -> { s with s = With (m, w, en, ex, reraise body) }
                | Try (b', hs', o', f') ->
                  { s with s = Try (reraise b', List.map (fun h' -> { h' with hbody = reraise h'.hbody }) hs', reraise o', reraise f') }
                | _ -> s) b in
            { h with hvar = Some (rename v); hbody = sets [ v ] h.hloc @ reraise (block h.hbody) }
          | _ -> { h with hbody = block h.hbody }) hs in
      [ re (Try (block b, hs, block o, block f)) ]
    | Yield (x, Some v) when v.vglobal <> None && shared v -> re (Yield (x, Some (rename v))) :: sets [ v ] s.sloc
    | YieldFrom (x, Some v) when v.vglobal <> None && shared v -> re (YieldFrom (x, Some (rename v))) :: sets [ v ] s.sloc
    | Await (x, Some v) when v.vglobal <> None && shared v -> re (Await (x, Some (rename v))) :: sets [ v ] s.sloc
    | _ -> [ s ]
  in
  (* (collect_vars has the function's own variables alone) *)
  if !Syntax.Threads.on || List.exists shared (Cpp_shape.collect_vars [] body) then block body else body

and dict_lit fs loc ?first kt vt (keys : A.expr list) (vs : A.expr list) =
  let items = List.concat (List.mapi (fun i ((k : A.expr), (v : A.expr)) ->
      let k', v' = match first with
        | Some kv when i = 0 -> kv   (* checked already, for the dict's types *)
        | _ -> let k' = check_expr fs ~expected:kt k in (k', check_expr fs ~expected:vt v) in
      [ expect_ty k.loc ~target:kt k'; expect_ty v.loc ~target:vt v' ]) (List.combine keys vs)) in
  call_builtin_ DictLit (TDict (kt, vt)) loc items (List.mapi (fun i _ -> i) items)

(* A call of class [c]'s constructor (an instance of a generic class: in its type arguments). *)
(* Whether every construction of [c] sets its args through its __init__: a super().__init__(...)
   among the __init__'s top-level statements (before any return), reaching BaseException's or a
   base __init__ that sets them in turn. Then BaseException.__new__'s args are overwritten, and
   are not made. *)
and init_sets_args (c : cls) =
  match find_method c "__init__" with
  | None -> false
  | Some m ->
    let rec top = function
      | [] -> false
      | (st : A.stmt) :: rest -> (
        match (W.super_init st, st.s) with
        | Some _, _ -> true
        | None, A.Return _ -> false
        | None, _ -> top rest) in
    top m.mast.body
    && (match m.mcls.base with
        | Some b when b.cbuiltin -> true
        | Some b -> (match find_method b "__init__" with None -> true | Some _ -> init_sets_args b)
        | None -> false)

(* A value kept in an exception's args, which the exception's text shows: a dataclass's __repr__ is
   generated where it can be *)
and shown_in_args (x : expr) =
  match x.ty with
  | TClass _ | TOptional (TClass _) | TUnion _ -> (try printable_check ~try_:true ~as_repr:true x.loc x.ty with Syntax.Diag.Error _ -> ())
  | _ -> ()

(* A value kept in an exception's args (a tuple[Any, ...]): boxed, so of a type an Any holds *)
and exception_arg (x : expr) =
  shown_in_args x;
  match unboxable x.ty with
  | Some why -> error x.loc "an exception's args hold Any values: a %s cannot be one yet (%s)" (ty_name x.ty) why
  | None -> to_any x.loc x

(* t(args) of a type object t, a type[C]: the class t holds made with the arguments, as CPython
   makes it. The program's classes are all known (SPEC.md 3.6, step 2): the arguments evaluated
   once, in order, then the class compared with C and each class derived from C, and that class's
   constructor called (each checked as a call of it would be, so a subclass whose __init__ takes
   other arguments is an error here, where mypy checks C's alone). A class no module the checker
   has read yet defines is a TypeError at run time. *)
(* typing.get_type_hints(C) of a class of the program: its annotated names, from its base's down
   (a later class's replacing an earlier's in place, as CPython's dict update does), each to its
   type: a class, an Enum, int, float, str, bool or None as the type object itself; any other
   annotation as a form whose repr is CPython's (list[int], int | None, typing.ClassVar[int]...).
   Annotated[X, ...] is X, as get_type_hints gives it without include_extras. *)
and get_type_hints fs loc (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "get_type_hints() with keyword arguments is not supported (only the class)";
  let c = match args with
    | [ { A.desc = A.Name n; _ } ] -> (
        match global_of fs n with
        | Some (GClass c) when c.tparams = [] && c.chost = None && not c.cbuiltin && not (is_protocol c) -> c
        | _ -> error loc "get_type_hints() takes a class of the program, by name (not a generic class, a protocol or a host class)")
    | _ -> error loc "get_type_hints() takes one argument: a class of the program, by name" in
  let rec chain (k : cls) acc =
    let acc = k :: acc in
    match k.base with Some b when not b.cbuiltin && b.chost = None -> chain b acc | _ -> acc in
  let str_repr s =
    let q = if String.contains s '\'' && not (String.contains s '"') then '"' else '\'' in
    let b = Buffer.create (String.length s + 2) in
    Buffer.add_char b q;
    String.iter (fun ch -> match ch with
        | '\\' -> Buffer.add_string b "\\\\"
        | '\n' -> Buffer.add_string b "\\n"
        | '\t' -> Buffer.add_string b "\\t"
        | '\r' -> Buffer.add_string b "\\r"
        | ch when ch = q -> Buffer.add_char b '\\'; Buffer.add_char b ch
        | ch -> Buffer.add_char b ch) s;
    Buffer.add_char b q;
    Buffer.contents b in
  let qual md name = if md = "builtins" || md = "" then name else md ^ "." ^ name in
  let enum_mod (en : enum_) = Option.value (Hashtbl.find_opt mod_pynames en.emod) ~default:"__main__" in
  let builtin_types = [ "int"; "float"; "str"; "bool"; "bytes"; "bytearray"; "object"; "list"; "dict"; "set"; "frozenset"; "tuple"; "type"; "complex" ] in
  let unsupported (e : A.expr) = error e.loc "get_type_hints() of %s: this annotation is not supported yet" c.cname in
  let rec strip g (e : A.expr) = match e.desc with
    | A.Constant (A.Str s) -> strip g (W.parse_string_annotation e.loc s)
    | A.Subscript ({ desc = A.Name n; _ }, { desc = A.Tuple (x :: _); _ }) when Hashtbl.find_opt g n = Some (GTyping "Annotated") -> strip g x
    | _ -> e in
  (* what a name of the annotation stands for, in its class's module *)
  let rec render g (e : A.expr) =
    let e = strip g e in
    let args_of (x : A.expr) = match x.desc with A.Tuple xs -> xs | _ -> [ x ] in
    let join xs = String.concat ", " (List.map (render g) xs) in
    match e.desc with
    | A.Constant A.None_ -> "None"
    | A.Constant A.Ellipsis -> "..."
    | A.Name n -> (
        match Hashtbl.find_opt g n with
        | Some (GClass k) -> qual (py_module_of k) k.cname
        | Some (GEnum en) -> qual (enum_mod en) en.ename
        | Some (GTyping "Any") -> "typing.Any"
        | Some (GTyping "Self") -> "typing.Self"
        | Some (GTyping ("Final" | "ClassVar" as t)) -> "typing." ^ t
        | Some (GTyping t) when fixed_of_name t <> None -> "snakehead." ^ t
        | Some _ -> unsupported e
        | None when List.mem n builtin_types -> n
        | None -> unsupported e)
    | A.BinOp (a, A.BitOr, b) -> render g a ^ " | " ^ render g b
    | A.Subscript ({ desc = A.Name n; _ } as h, x) -> (
        match Hashtbl.find_opt g n, n with
        | Some (GTyping "Optional"), _ -> render g x ^ " | None"
        | Some (GTyping "Union"), _ -> String.concat " | " (List.map (render g) (args_of x))
        | Some (GTyping ("Final" | "ClassVar" as t)), _ -> "typing." ^ t ^ "[" ^ join (args_of x) ^ "]"
        | Some (GTyping "InitVar"), _ -> "dataclasses.InitVar[" ^ join (args_of x) ^ "]"
        | Some (GTyping "Literal"), _ ->
          let lit (y : A.expr) = match y.desc with
            | A.Constant (A.Str s) -> str_repr s
            | A.Constant (A.Int s) -> s
            | A.UnaryOp (A.USub, { desc = A.Constant (A.Int s); _ }) -> "-" ^ s
            | A.Constant (A.Bool b) -> if b then "True" else "False"
            | A.Constant A.None_ -> "None"
            | A.Attribute ({ desc = A.Name en; _ }, m) -> (
                match Hashtbl.find_opt g en with
                | Some (GEnum e') -> "<" ^ e'.ename ^ "." ^ m ^ ": " ^ (match List.assoc_opt m e'.members with
                    | Some (EInt i) -> Int64.to_string i | Some (EStr s) -> str_repr s | None -> unsupported y) ^ ">"
                | _ -> unsupported y)
            | _ -> unsupported y in
          "typing.Literal[" ^ String.concat ", " (List.map lit (args_of x)) ^ "]"
        | Some (GClass k), _ when k.tparams <> [] -> qual (py_module_of k) k.cname ^ "[" ^ join (args_of x) ^ "]"
        | None, ("list" | "dict" | "set" | "frozenset" | "type") -> n ^ "[" ^ join (args_of x) ^ "]"
        | None, "tuple" -> (match x.desc with
            | A.Tuple [] -> "tuple[()]"
            | _ -> "tuple[" ^ join (args_of x) ^ "]")
        | _ -> unsupported h)
    | _ -> unsupported e in
  (* the hint's value: the type object itself where there is one; a form otherwise *)
  let value g (e : A.expr) =
    let e = strip g e in
    let tref t = mk (TypeRef t) (TType TAny) loc in
    let form text = call_rt (runtime ~allocates:nothing (CFunc "snakehead::type_form")) (TType TAny) loc [ mk (Str text) TStr loc ] in
    match e.desc with
    | A.Constant A.None_ -> tref TNone
    | A.Name n -> (
        match Hashtbl.find_opt g n, n with
        | Some (GClass k), _ when k.tparams = [] && not (is_protocol k) && not (is_typeddict k) -> tref (TClass k)
        | Some (GEnum en), _ -> tref (TEnum en)
        | Some (GTyping t), _ when fixed_of_name t <> None -> form ("<class 'snakehead.types." ^ t ^ "'>")
        | Some (GClass k), _ -> form ("<class '" ^ qual (py_module_of k) k.cname ^ "'>")
        | Some _, _ -> form (render g e)
        | None, "int" -> tref TInt
        | None, "float" -> tref TFloat
        | None, "str" -> tref TStr
        | None, "bool" -> tref TBool
        | None, _ -> form (let r = render g e in "<class '" ^ r ^ "'>"))
    | _ -> form (render g e) in
  let entries = ref [] in
  List.iter (fun (k : cls) ->
      let g = match Hashtbl.find_opt pctx.module_globals k.cmod with Some g -> g | None -> fs.menv.globals in
      let body = match Hashtbl.find_opt module_bodies k.cmod with Some b -> b | None -> [] in
      let def = List.find_map (fun (s : A.stmt) -> match s.s with
          | A.ClassDef d when d.cname = k.cname -> Some d | _ -> None) body in
      match def with
      | None -> error loc "get_type_hints() of %s: the class statement of %s is not found" c.cname k.cname
      | Some d ->
        List.iter (fun (s : A.stmt) -> match s.s with
            | A.AnnAssign ({ desc = A.Name n; _ }, ann, _, true) ->
              let v = value g ann in
              if List.mem_assoc n !entries then entries := List.map (fun (m, x) -> if m = n then (m, v) else (m, x)) !entries
              else entries := !entries @ [ (n, v) ]
            | _ -> ()) d.cbody) (chain c []);
  let items = List.concat_map (fun (n, v) -> [ mk (Str n) TStr loc; v ]) !entries in
  call_builtin_ DictLit (TDict (TStr, TType TAny)) loc items (List.mapi (fun i _ -> i) items)

(* reflect.method(o, name, R, A1, ..., An) (step 3, N1): o's bound method [name] as a
   MethodN[R, A1, ..., An], a function value of exactly that signature (R and each A as written,
   compared exactly: an int parameter is not a float one). Closed world, as a call of a type
   object: the name is compared with each method o's class and its subclasses declare (a
   subclass's own method where o is one of them); a field, a property, a static or class method
   is TypeError "'n' of 'C' is not a method", a method of another signature TypeError "method 'n'
   of 'C' is not a (A1, ...) -> R", another name CPython's AttributeError; a dunder name is the
   AttributeError too (as reflect.get's). snakehead.reflect raises the same under CPython. *)
and reflect_method ?(as_method = false) fs loc (o : A.expr) (n : A.expr) (r : A.expr) (ps : A.expr list) =
  if List.length ps > 4 then error loc "reflect.method() takes at most 4 parameter types (Method0 to Method4)";
  let x = reflect_object fs "reflect.method()" o in
  let c = match x.ty with TClass c -> c | _ -> assert false in
  let nm = reflect_name fs n in
  let sig_ty (t : A.expr) = match t.desc with
    | A.Constant A.None_ -> TNone
    | _ -> ann_ty fs.menv t in
  let rt = sig_ty r and pts = List.map sig_ty ps in
  let want = TFunc (pts, rt) in
  let sig_text = "(" ^ String.concat ", " (List.map ty_name pts) ^ ") -> " ^ ty_name rt in
  let hidden name ty (e : expr) =
    let v = new_var name ty in
    Hashtbl.replace fs.vars v.vname v;
    (v, mk_stmt (Assign (v, e)) e.loc) in
  let ov, set_o = hidden (Hidden.rmeth_obj loc) x.ty x in
  let nv, set_n = hidden (Hidden.rmeth_name loc) TStr nm in
  let res = new_var (Hidden.rmeth_value loc) want in
  Hashtbl.replace fs.vars res.vname res;
  let a d = A.mk d loc in
  let name_ e = a (A.Name e) in
  let s d = { A.s = d; sloc = loc } in
  let str_ t = a (A.Constant (A.Str t)) in
  let cat xs = List.fold_left (fun acc y -> a (A.BinOp (acc, A.Add, y))) (List.hd xs) (List.tl xs) in
  let cls_name = a (A.Attribute (a (A.Call (name_ "type", [ name_ ov.vname ], [])), "__name__")) in
  let raise_ exc parts = s (A.Raise (Some (a (A.Call (name_ exc, [ cat parts ], []))), None)) in
  let absent = raise_ "AttributeError" [ str_ "'"; cls_name; str_ "' object has no attribute '"; name_ nv.vname; str_ "'" ] in
  let not_method m =
    (* as_method(getattr(o, n), ...): getattr read a field's value, or a static method's function *)
    if as_method then raise_ "TypeError" [ str_ "reflect.as_method() takes a bound method" ]
    else raise_ "TypeError" [ str_ ("'" ^ m ^ "' of '"); cls_name; str_ "' is not a method" ] in
  let other_sig m = raise_ "TypeError" [ str_ ("method '" ^ m ^ "' of '"); cls_name; str_ ("' is not a " ^ sig_text) ] in
  let is_static (m : meth) = List.exists (fun (d : A.expr) -> match d.desc with
      | A.Name ("staticmethod" | "classmethod") -> true | _ -> false) m.mast.decorators in
  (* what [m] gives, read on o (narrowed to [k] where k is a subclass of c) *)
  let answer (k : cls) (mname : string) =
    match find_field k mname, find_method k mname with
    | Some _, _ -> [ not_method mname ]
    | None, Some m when is_property m || is_static m -> [ not_method mname ]
    | None, Some m ->
      let mty = TFunc (List.map (fun p -> member_ty k p.pty) m.msig.params, member_ty k m.msig.ret) in
      if m.mast.type_params <> [] || List.exists (fun p -> p.pkind = VarArgs || p.pkind = KwOnly) m.msig.params
         || not (equal_ty mty want) then [ other_sig mname ]
      else [ s (A.Assign ([ name_ res.vname ], a (A.Attribute (name_ ov.vname, mname)))) ]
    | None, None -> [ not_method mname ] in
  (* the names of k's own members (fields and methods), dunders left out *)
  let own (k : cls) =
    let k = generic_of k in
    let dunder m = String.length m > 4 && String.sub m 0 2 = "__" && String.sub m (String.length m - 2) 2 = "__" in
    List.filter (fun m -> not (dunder m))
      (List.map (fun f -> f.fname) k.fields @ List.map (fun (m : meth) -> m.mname) k.methods) in
  let rec ancestors (k : cls) = k :: (match k.base with Some b when not b.cbuiltin -> ancestors b | _ -> []) in
  let rec below (k : cls) = ensure_fields fs.menv k ~reader:fs; k :: List.concat_map below k.subclasses in
  let up = ancestors (generic_of c) in
  let names_up = List.sort_uniq compare (List.concat_map own up) in
  (* a subclass's own name (not c's): by isinstance(o, D), the subclass that declares it first *)
  let subs = List.filter (fun k -> k != generic_of c) (below (generic_of c)) in
  let sub_names = List.sort_uniq compare (List.filter (fun m -> not (List.mem m names_up)) (List.concat_map own subs)) in
  Closed_world.check (Printf.sprintf "method:%s.%s:%d:%d" c.cmod c.cname loc.line loc.col) (fun () ->
      let rec down (k : cls) = List.concat_map (fun (d : cls) -> d :: down d) k.subclasses in
      match List.find_opt (fun (k : cls) -> not (List.memq k subs) && List.exists (fun m -> not (List.mem m names_up)) (own k)) (down (generic_of c)) with
      | Some k ->
        error loc "reflect.method() on a %s is not supported yet here: %s, a class below it declared in a module checked later, has members of its own"
          c.cname (Dunders.below_name k c)
      | None -> ());
  (* a subclass's method, on o narrowed to it (the subclass need not be a name here) *)
  let answer_sub (k : cls) (mname : string) =
    match find_field k mname, find_method k mname with
    | None, Some m when not (is_property m || is_static m) ->
      let mty = TFunc (List.map (fun p -> member_ty k p.pty) m.msig.params, member_ty k m.msig.ret) in
      if m.mast.type_params <> [] || List.exists (fun p -> p.pkind = VarArgs || p.pkind = KwOnly) m.msig.params
         || not (equal_ty mty want) then check_stmt fs (other_sig mname)
      else
        let narrowed = mk (NarrowedAs (mk (Local ov) x.ty loc, k, None, Passed)) (TClass k) loc in
        [ mk_stmt (Assign (res, mk (BoundMethod (narrowed, m)) want loc)) loc ]
    | _ -> check_stmt fs (not_method mname) in
  let sub_branch m =
    let firsts = List.filter (fun (k : cls) ->
        List.mem m (own k) && not (match k.base with Some b -> find_field b m <> None || find_method b m <> None | None -> false)) subs in
    let absent_h = check_stmt fs absent in
    List.fold_right (fun (k : cls) rest ->
        [ mk_stmt (If (mk (InstanceOf (mk (Local ov) x.ty loc, k)) TBool loc, answer_sub k m, rest)) loc ]) firsts absent_h in
  let branch_h m body rest =
    [ mk_stmt (If (mk (Compare (A.Eq, mk (Local nv) TStr loc, mk (Str m) TStr loc)) TBool loc, body, rest)) loc ] in
  let chain = List.fold_right (fun m rest -> branch_h m (sub_branch m) rest) sub_names (check_stmt fs absent) in
  let chain = List.fold_right (fun m rest -> branch_h m (List.concat_map (check_stmt fs) (answer (generic_of c) m)) rest) names_up chain in
  mk (Comp (set_o :: set_n :: chain, res)) want loc

(* reflect.find_type(name, C) (step 4): the class named "module.Name" ("Name": the main
   module's), as the module's attribute, where it is C or derives from it; None where the program
   has no module of that name, or the module no such name; TypeError "'name' is not a class
   derived from C" for another attribute (a function, a variable, an unrelated class) and for a
   dunder name. Closed world: the names are the program's modules' globals, compared one by
   one. snakehead.reflect answers the same under CPython from sys.modules (the standard
   library's modules and snakehead's are not the program's: None). *)
and reflect_find_type fs loc (n : A.expr) (base : A.expr) =
  let b = match base.desc with
    | A.Name bn -> (
        match global_of fs bn with
        | Some (GClass b) when b.tparams = [] && not (is_protocol b) && not (is_typeddict b) && b.chost = None -> b
        | _ -> error base.loc "reflect.find_type() takes a class of the program (not generic, not a Protocol) as its second argument")
    | _ -> error base.loc "reflect.find_type() takes a class, by name, as its second argument" in
  let nm = reflect_name fs n in
  let rty = TOptional (TType (TClass b)) in
  let hidden name ty =
    let v = new_var name ty in
    Hashtbl.replace fs.vars v.vname v;
    v in
  let nv = hidden (Hidden.ftype_name loc) TStr in
  let av = hidden (Hidden.ftype_attr loc) TStr in
  let res = hidden (Hidden.ftype_value loc) rty in
  let a d = A.mk d loc in
  let name_ x = a (A.Name x) in
  let str_ t = a (A.Constant (A.Str t)) in
  let int_ i = a (A.Constant (A.Int (string_of_int i))) in
  let call f xs = a (A.Call (f, xs, [])) in
  let meth x m xs = call (a (A.Attribute (x, m))) xs in
  let s d = { A.s = d; sloc = loc } in
  let wrong = s (A.Raise (Some (call (name_ "TypeError")
      [ a (A.BinOp (a (A.BinOp (str_ "'", A.Add, name_ nv.vname)), A.Add, str_ ("' is not a class derived from " ^ b.cname))) ]), None)) in
  (* the attribute's name, and the dunder test *)
  let pre = [
    s (A.Assign ([ name_ av.vname ],
        a (A.Subscript (name_ nv.vname, a (A.Slice (Some (a (A.BinOp (meth (name_ nv.vname) "rfind" [ str_ "." ], A.Add, int_ 1))), None, None))))));
    s (A.If (a (A.BoolOp (A.And, [ a (A.Compare (call (name_ "len") [ name_ av.vname ], [ A.Gt ], [ int_ 4 ]));
                                     meth (name_ av.vname) "startswith" [ str_ "__" ];
                                     meth (name_ av.vname) "endswith" [ str_ "__" ] ])), [ wrong ], [])) ] in
  let set_n = mk_stmt (Assign (nv, nm)) loc in   (* (its id first: the statements' ids follow their order) *)
  let pre = set_n :: List.concat_map (check_stmt fs) pre in
  let wrong_h = check_stmt fs wrong in
  let entries = Hashtbl.fold (fun md (g : (string, global) Hashtbl.t) acc ->
      let py = Option.value (Hashtbl.find_opt mod_pynames md) ~default:"__main__" in
      Hashtbl.fold (fun x gl acc ->
          if x = "" || Names.is_hidden x then acc
          (* the built-in exceptions every module's table holds are builtins', not its attributes *)
          else if (match gl with GClass k -> List.exists (fun (n', c') -> n' = x && c' == k) Exceptions.classes | _ -> false) then acc
          else
            let v = match gl with
              | GClass k when k.tparams = [] && not (is_protocol k) && not (is_typeddict k) && subclass k b -> Some k
              | _ -> None in
            let acc = (py ^ "." ^ x, v) :: acc in
            if py = "__main__" then (x, v) :: acc else acc) g acc) pctx.module_globals [] in
  let entries = List.sort_uniq (fun (x, _) (y, _) -> compare x y) entries in
  let none_ = mk_stmt (Assign (res, mk None_ rty loc)) loc in
  let chain = List.fold_right (fun (full, v) rest ->
      let body = match v with
        | Some k -> [ mk_stmt (Assign (res, mk (TypeRef (TClass k)) rty loc)) loc ]
        | None -> wrong_h in
      [ mk_stmt (If (mk (Compare (A.Eq, mk (Local nv) TStr loc, mk (Str full) TStr loc)) TBool loc, body, rest)) loc ])
      entries [ none_ ] in
  mk (Comp (pre @ chain, res)) rty loc

and type_call fs loc (t : expr) (k : cls) (args : A.expr list) (kws : A.keyword list) =
  if is_protocol k || is_typeddict k || k.tparams <> [] then error loc "calling a type[%s] is not supported" k.cname;
  let hidden name (x : expr) =
    let v = new_var name x.ty in
    Hashtbl.replace fs.vars v.vname v;
    (v, mk_stmt (Assign (v, x)) x.loc) in
  let tv, set_t = hidden (Hidden.tcall_type loc) t in
  let n = ref 0 in
  let held (a : A.expr) =
    (match a.desc with A.Starred _ -> error a.loc "*args in a call of a type object is not supported yet" | _ -> ());
    let v, s = hidden (Hidden.tcall_arg !n loc) (as_bound (check_any fs a)) in
    incr n;
    (A.mk (A.Name v.vname) a.loc, s) in
  let pos = List.map held args in
  let kw = List.map (fun (kx : A.keyword) ->
      if kx.arg = None then error kx.kloc "** in a call of a type object is not supported yet";
      let a, s = held kx.value in
      ({ kx with value = a }, s)) kws in
  let args' = List.map fst pos and kws' = List.map fst kw in
  (* (`type(self)(...)` where self is a Self: the classes below its class) *)
  let self = k in
  let k = unself k in
  let classes = List.filter (fun (d : cls) ->
      d != k && d.tparams = [] && d.targs = [] && subclass d k && not d.cbuiltin && not (is_protocol d)) !all_classes in
  let res = new_var (Hidden.tcall_value loc) (TClass self) in
  Hashtbl.replace fs.vars res.vname res;
  let type_error msg =
    check_stmt fs { A.s = A.Raise (Some (A.mk (A.Call (A.mk (A.Name "TypeError") loc, [ A.mk (A.Constant (A.Str msg)) loc ], [])) loc), None); sloc = loc } in
  let make (d : cls) =
    match Stdmods.missing_abstract d with
    | Some msg when Stdmods.checks_abstract d -> type_error msg
    | _ -> [ mk_stmt (Assign (res, construct fs loc d args' kws')) loc ] in
  let is_class (d : cls) = mk (Compare (A.Eq, mk (Local tv) t.ty loc, mk (TypeRef (TClass d)) (TType (TClass d)) loc)) TBool loc in
  let other =
    type_error (Printf.sprintf "a class derived from %s that this call does not know (calling a type[%s] makes the program's classes known where it is checked)" k.cname k.cname) in
  let last = if k.cbuiltin then other else [ mk_stmt (If (is_class k, make k, other)) loc ] in
  let dispatch = List.fold_left (fun rest d -> [ mk_stmt (If (is_class d, make d, rest)) loc ]) last classes in
  mk (Comp ((set_t :: List.map snd pos) @ List.map snd kw @ dispatch, res)) (TClass self) loc

and construct fs loc (c : cls) args kws =
  Stdmods.check_instantiable loc c;
  match find_method c "__init__" with
  | Some m when implicit_meth m ->
    let tys = implicit_args ~fkey:((generic_of m.mcls).cmod ^ "." ^ m.mcls.cname ^ "." ^ m.mname) fs loc c.cname m.msig.params args kws in
    ignore (instantiate_method fs loc m tys);
    if not (generic_of c).fields_done then Implicit.note_done (generic_of c);
    (generic_of c).fields_done <- true;
    mk (Call (Ctor (c, fresh_site ()), [], [])) (TClass c) loc
  | _ ->
  ensure_fields fs.menv c ~reader:fs;
  let params = ctor_params c in
  if c.targs <> [] then List.iter (fun (f : field) -> check_keys loc (member_ty c f.fty)) (generic_of c).fields;
  let iters = if Dunders.trusted c then `Whole else `No in
  let args0 = args in
  let args, kws = if iters = `Whole then mapping_args fs loc params args kws else (args, kws) in
  check_positional loc c args;
  let xs, order = bind_args ~floats:(Stdmods.is_std_module (generic_of c).cmod) ~iters fs loc params args kws in
  let xs = if iters = `Whole then shown_class fs params args0 xs else xs in
  let xs = fill_factories c params xs in
  let site = fresh_site () in
  Hashtbl.remove exception_sites site;   (* a site number an earlier run of the checker gave an exception *)
  if subclass c Exceptions.base_exc && not (init_sets_args c) then begin
    (* the positional arguments are its args too (BaseException.__new__), boxed where it is made
       (Lexpr.ctor_call): the first k parameters' values. Where one cannot be boxed, args stay
       () and a warning says so (CPython would have them) *)
    let k = List.length args in
    let firsts = List.filteri (fun i _ -> i < k) (List.combine params xs) in
    List.iter (fun ((p : param), _) ->
        if p.pkind = VarArgs then
          error loc "%s() through *%s: an exception class whose __init__ takes *args is not supported yet" c.cname p.pname) firsts;
    match List.find_opt (fun (_, (x : expr)) -> unboxable x.ty <> None) firsts with
    | Some (p, x) ->
      Syntax.Diag.warn Syntax.Diag.May_diff x.loc
        ~hint:"call super().__init__(...) in its __init__ with the arguments args should hold, or pass a value an Any can hold"
        "%s's args stay () here: its argument %s is a %s, which an Any cannot hold yet, so it is not kept in args as CPython keeps it (str(e), repr(e) and e.args differ)"
        c.cname p.pname (ty_name x.ty)
    | None -> List.iter (fun (_, x) -> shown_in_args x) firsts; Hashtbl.replace exception_sites site (Leading k)
  end;
  mk (Call (Ctor (c, site), xs, order)) (TClass c) loc

(* A dataclass's keyword-only parameters (kw_only, KW_ONLY) take no positional argument. *)
and check_positional loc (c : cls) (args : A.expr list) =
  let n = positional_count c in
  if List.length args > n && List.length args <= List.length (ctor_params c) then
    error loc "%s() takes %d positional argument(s) but %d were given (the others are keyword-only)" c.cname n (List.length args)

(* The values of default_factory fields that the arguments left out (Decl.factory_default
   marks them): each made here, by the factory's expression checked in the dataclass's module,
   so that every call makes a new one with an allocation site of its own. *)
and fill_factories (c : cls) (params : param list) (xs : expr list) =
  List.map2 (fun p x ->
      if x != factory_default then x
      else
        (* (the dataclass whose __init__ this is: [c], or the one it inherits it from) *)
        let rec made_by (d : cls) =
          match List.find_opt (fun f -> f.fname = p.pname) (generic_of d).dfields, d.base with
          | Some { fopts = { ffactory = Some fx; _ }; _ }, _ -> factory_value d p.pty fx
          | _, Some b -> made_by b
          | _, None -> assert false in
        made_by c) params xs

(* copy.deepcopy of a [t]: an error here where an object of a class it reaches has a field dynamic
   code does not copy (of a subclass's object, or of one in an Any: the TypeError when it runs) *)
and deep_fields fs loc (t : ty) =
  let seen = Hashtbl.create 8 in
  let rec visit = function
    | TClass c when c.ckind = CKPlain && not c.value && not c.cbuiltin && c.chost = None && c.tparams = [] && c.origin = None
                    && not (Hashtbl.mem seen (c.cmod, c.cname)) ->
      Hashtbl.replace seen (c.cmod, c.cname) ();
      if not (Hashtbl.mem mctx.in_progress c.cname) then ensure_fields fs.menv c ~reader:fs;
      if find_method c "__deepcopy__" = None then
        List.iter (fun (f : field) ->
            if not (Types.deep_copied f.fty) then
              error loc "copy.deepcopy() of a %s: its field '%s' of type %s is not copied by dynamic code yet (define __deepcopy__, or copy the object field by field)"
                c.cname f.fname (ty_name f.fty);
            visit f.fty) c.fields;
      Option.iter (fun b -> visit (TClass b)) c.base
    | TOptional t | TList t | TTupleOf t | TDict (_, t) -> visit t
    | TTuple ts | TUnion ts -> List.iter visit ts
    | _ -> () in
  visit t

and factory_value (c : cls) ty (fx : A.expr) =
  let menv = { globals = Hashtbl.find pctx.module_globals (generic_of c).cmod } in
  let fs = make_scope menv ~self_cls:None ~ret:TNone ~in_init:false ~gen_elt:None [] [] in
  expect_ty fx.loc ~target:ty (check_expr fs ~expected:ty fx)

(* -- fields of ordinary classes, inferred from __init__ --------------------------- *)

and ensure_fields menv (c : cls) ~reader =
  let c = generic_of c in
  if not c.fields_done then Crossing.ask reader (Fields c) (fun () -> find_fields menv c ~reader)

and find_fields menv (c : cls) ~reader =
  begin
    (* a base's first: a field its __init__ assigns is one of c's too (`class C(B): pass`,
       C(5).n at the module's top, read before any function made a B) *)
    (match c.base with
     | Some b when not b.cbuiltin && b.chost = None && not (Hashtbl.mem mctx.in_progress (generic_of b).cname) -> ensure_fields menv b ~reader
     | _ -> ());
    if Hashtbl.mem mctx.in_progress c.cname then begin
      match reader.self_cls with
      | Some s when generic_of s == c -> ()   (* reading its own fields in __init__: they exist only once assigned (an instance of it too: a constrained class's combination) *)
      | _ -> error c.cloc "the field types of %s depend on each other" c.cname
    end else begin
      Hashtbl.add mctx.in_progress c.cname ();
      (* another module's check may follow the class first (an import cycle): its
         __init__ is checked in the class's own module (its names and its file), and its
         closures wait for that module's check_bodies *)
      let menv = module_menv reader c.cmod in
      let saved_mod = !cur_mod and saved_mc = mctx.method_closures and saved_c = mctx.closures in
      let saved_body = !W.module_body in
      let foreign = c.cmod <> "" && c.cmod <> saved_mod in
      let failed = ref None in   (* (an error in the class is one of its module's file) *)
      let restore () =
        if foreign then begin
          W.module_body := saved_body;
          let rec drop k l = if k <= 0 then l else match l with [] -> [] | _ :: tl -> drop (k - 1) tl in
          let added = drop (List.length saved_mc) mctx.method_closures in
          if added <> [] then
            let have = match Hashtbl.find_opt foreign_method_closures c.cmod with Some l -> l | None -> [] in
            Hashtbl.replace foreign_method_closures c.cmod (added @ have);
          mctx.method_closures <- saved_mc;
          mctx.closures <- saved_c;
          enter_mod saved_mod
        end;
        Option.iter (fun f -> Syntax.Diag.file := f) !failed in
      (* the class's module's names not bound yet: D9's hint where its __init__ reads one *)
      let with_pending f =
        if foreign then begin
          let saved = Hashtbl.copy cycle_pending in
          Hashtbl.reset cycle_pending;
          (match Hashtbl.find_opt cycle_member_imports c.cmod with
           | Some l -> List.iter (fun (local, md, py, x, final) ->
               let known = match Hashtbl.find_opt pctx.module_globals md with Some g -> Hashtbl.mem g x | None -> false in
               if not known then Hashtbl.replace cycle_pending local (py, x, final)) l
           | None -> ());
          Fun.protect ~finally:(fun () -> Hashtbl.reset cycle_pending; Hashtbl.iter (Hashtbl.replace cycle_pending) saved) f
        end else f () in
      Fun.protect ~finally:restore (fun () ->
          if foreign then begin
            enter_mod c.cmod;
            W.module_body := (match Hashtbl.find_opt module_bodies c.cmod with Some b -> b | None -> saved_body)
          end;
          with_pending (fun () ->
              match find_method c "__init__" with
              | Some m when m.mcls == c && implicit_meth m -> ()   (* its instance declares the fields *)
              | Some m when m.mcls == c ->
                Implicit.touch ();
                (try m.mbody <- check_method menv c m
                 with Syntax.Diag.Error _ as ex -> failed := Some !Syntax.Diag.file; raise ex)
              | _ -> ());
          check_slots c);
      Hashtbl.remove mctx.in_progress c.cname;
      Implicit.note_done c;
      c.fields_done <- true
    end
  end

(* Whether field [a] of [c] may not be set where a class pattern reads it (item 6): the
   class that declares it is init_skipped, or the field is a late one of its class
   (Unset.late_fields, from the __init__s of its chain, checked here where they are not yet).
   Where one of them is being checked, it may: a test too many is still right. A subclass in a
   module checked later can still make the class init_skipped; Unset.pattern_reads finds that. *)
and pattern_field_may_be_unset fs (c : cls) a =
  match field_owner c a with
  | None -> false
  | Some g when g.init_skipped -> true
  | Some g ->
    let rec chain (k : cls) =
      let k = generic_of k in
      k :: (match k.base with Some b when not b.cbuiltin && b.chost = None -> chain b | _ -> []) in
    let ks = chain g in
    if List.exists (fun (k : cls) -> (not k.fields_done) && Hashtbl.mem mctx.in_progress k.cname) ks then true
    else begin
      List.iter (fun k -> ensure_fields fs.menv k ~reader:fs) ks;
      List.mem a (Unset.late_fields g)
    end

(* -- statements ------------------------------------------------------------------- *)

and mk_stmt s (loc : A.loc) =
  let id = fresh_id () in
  Hashtbl.replace pctx.stmt_ids id loc;
  { s; id; sloc = loc }

and assign_var fs (loc : A.loc) name (value : expr) : var * expr =
  match lookup_local fs name with
  | _ when fs.comp_state <> None && List.mem name !comp_pairs && not (List.mem_assoc name fs.scoped) ->
    (* a comprehension's own variable: not the function's of that name *)
    let value = unwiden value in
    (declare_var fs loc name value.ty, value)
  | Some v ->
    let given = value.ty in
    let value = into (hinted_var v) (fun () -> expect_ty loc ~target:v.vty value) in
    (* an assignment ends a narrowing (`is not None`) unless the value is narrow too (its type
       before it becomes the union's member) *)
    if not (equal_ty given (match List.assoc_opt v.vid fs.narrowed with Some t -> t | None -> v.vty)) then
      fs.narrowed <- List.filter (fun (id, _) -> id <> v.vid) fs.narrowed;
    fs.narrowed <- drop_var v.vid fs.narrowed |> List.append (List.filter (fun (id, _) -> id = v.vid) fs.narrowed);
    (* `node = Node(1)` of a Node | None: a Node until the next assignment, as in mypy *)
    note_assigned fs v given;
    (v, value)
  | None ->
    let value = unwiden value in   (* x = i32(3): x is an i32, as mypy infers *)
    if value.ty = TNone then error loc "the type of %s is unknown: annotate it (x: T | None = None)" name;
    let v = new_var name value.ty in
    Hashtbl.replace fs.vars name v;
    if Hashtbl.mem fs.cells name then box fs loc v;
    (v, value)

and declare_var fs (loc : A.loc) name ty =
  match fs.comp_state with
  | Some cs ->
    (* a comprehension's variable: its own scope, as in Python 3 *)
    let v = new_var name ty in
    v.cname_ <- Hidden.scoped_cpp name cs.cs_loc;
    fs.scoped <- (name, v) :: fs.scoped;
    v
  | None ->
  match lookup_local fs name with
  | Some v ->
    if not (equal_ty v.vty ty) then error loc "%s already has the type %s" name (ty_name v.vty) else begin
      (* a binding here (an annotated assignment, a for target, an unpacking) ends a narrowing, as
         assign_var does: the variable may hold another member of its union now *)
      fs.narrowed <- List.filter (fun (id, _) -> id <> v.vid) fs.narrowed;
      v
    end
  | None ->
    let v = new_var name ty in
    Hashtbl.replace fs.vars name v;
    if Hashtbl.mem fs.cells name then box fs loc v;
    v

and check_block fs (body : A.stmt list) = Crossing.ask fs (Block body) (fun () -> check_block_ fs body)

and check_block_ fs (body : A.stmt list) =
  match body with
  | [] -> []
  (* `if isinstance(x, str): return ...` in the body for T = str: what follows never runs *)
  | ({ s = A.If (test, b, _); _ } as s) :: _ :: _ when static_test fs test = Some true && exits ~is_exit:(is_sys_exit fs) b -> check_stmt_flagged fs s
  (* `del a[0], b[1:]` (or with parentheses): each in turn *)
  | ({ s = A.Delete ((_ :: _ :: _ | [ { desc = A.Tuple _; _ } ]) as ts); _ } as s) :: rest ->
    let rec flat (t : A.expr) = match t.desc with A.Tuple ts | A.List ts -> List.concat_map flat ts | _ -> [ t ] in
    check_block_ fs (List.map (fun t -> { s with s = A.Delete [ t ] }) (List.concat_map flat ts) @ rest)
  | s :: rest -> let first = check_stmt_flagged fs s in first @ check_block_ fs rest

(* What `isinstance(x, str)` (a str, a bytes or a bytearray, or a tuple of them) is of a local of one
   of those types or a number, in a body checked for a combination of constrained type parameters: mypy checks
   only the branch that the combination runs, and so does this. *)
and static_test fs (test : A.expr) : bool option =
  match test.desc with
  | A.UnaryOp (A.Not, t) -> Option.map not (static_test fs t)
  | A.Call ({ desc = A.Name "isinstance"; _ }, [ { desc = A.Name n; _ }; t ], []) when !in_combination && builtin_name fs "isinstance" -> (
    let named (t : A.expr) = match t.desc with
      | A.Name (("str" | "bytes" | "bytearray") as b) when builtin_name fs b -> Some (match b with "str" -> TStr | "bytes" -> TBytes | _ -> TByteArray)
      | _ -> None in
    let types = List.map named (match t.desc with A.Tuple ts -> ts | _ -> [ t ]) in
    match lookup_local fs n with
    | Some { vty = (TStr | TBytes | TByteArray | TInt | TFloat | TBool) as ty; _ } when types <> [] && List.for_all Option.is_some types -> Some (List.mem (Some ty) types)
    | _ -> None)
  | _ -> None

(* A statement, then the set of the flag of the local it assigns that a closure reads before
   it is assigned (forward_ref) *)
and check_stmt_flagged fs (s : A.stmt) =
  (* (a compound statement's parts may start with narrowings of its own, and names it binds) *)
  let see () = Option.iter (fun seen -> fs.seen <- Some (fs.narrowed :: seen)) fs.seen in
  see ();
  let out = check_stmt fs s in
  see ();
  let bound = match s.s with
    | A.Assign ([ { desc = A.Name n; _ } ], _) | A.AnnAssign ({ desc = A.Name n; _ }, _, Some _, _) -> Some n
    | A.FunctionDef f -> Some f.fname
    | _ -> None in
  match bound with
  | None -> out
  | Some n -> (
    match Hashtbl.find_opt fs.vars n with
    | Some { vforward = Some fname; _ } when fname <> "" -> (
      match Hashtbl.find_opt fs.vars fname with
      | Some flag -> out @ [ mk_stmt (Assign (flag, mk (Bool true) TBool s.sloc)) s.sloc ]
      | None -> out)
    | _ -> out)

and is_self fs (e : A.expr) = match e.desc with A.Name "self" -> fs.self_cls <> None | _ -> false

(* -- implicit templates (an inference run: Implicit, Infer) ------------------------- *)

and implicit_func (f : func) =
  !Implicit.active && f.extern = None
  && (Implicit.is_placeholder f.fsig.ret || List.exists (fun p -> Implicit.is_placeholder p.pty) f.fsig.params)

(* A class whose fields its implicit __init__'s instance declares: its written methods are checked
   once it is made. *)
and made_implicitly (c : cls) = match find_method c "__init__" with Some m -> implicit_meth m | None -> false

and implicit_meth (m : meth) =
  !Implicit.active && m.mcls.chost = None
  && (Implicit.is_placeholder m.msig.ret || List.exists (fun p -> Implicit.is_placeholder p.pty) m.msig.params)

and module_menv fs m = match Hashtbl.find_opt pctx.module_globals m with Some g -> { globals = g } | None -> fs.menv

(* A type of the inference's records read back; one that names a class [menv]'s module does not
   import is an error at [at], the place that needs the type *)
and parse_ty ~at menv text =
  try ann_ty menv (Syntax.Parse.expr_of_string text 0 (String.length text) 1 0)
  with Syntax.Diag.Error (l, _) when l.line = 1 ->
    error at "the type here is %s, and this module does not import a class it names: import it, or write the type as a hint (`ms: list[re.Match[str]] = []` with `import re`)" text

(* The argument types of a call of an implicit template: a written parameter's type (the
   argument checked against it), the argument's own type, or a default's where it is left out. *)
and implicit_args ?(fkey = "") fs loc name (params : param list) (args : A.expr list) (kws : A.keyword list) : ty list =
  let n = List.length params in
  if List.length args > n then error loc "%s takes %d argument(s), not %d" name n (List.length args);
  List.iter (fun (a : A.expr) -> match a.desc with
      | A.Starred _ -> error a.loc "a * argument in a call of %s, whose types are inferred, is not supported: add hints to %s" name name
      | _ -> ()) args;
  List.iter (fun (k : A.keyword) -> match k.arg with
      | Some kn when not (List.exists (fun p -> p.pname = kn) params) -> error k.kloc "unexpected keyword argument %s" kn
      | _ -> ()) kws;
  List.mapi (fun i p ->
      let given = match List.nth_opt args i with
        | Some a -> Some a
        | None -> Option.map (fun (k : A.keyword) -> k.value) (List.find_opt (fun (k : A.keyword) -> k.arg = Some p.pname) kws) in
      match given with
      | Some ({ desc = A.List [] | A.Dict ([], []); _ } as a) when Implicit.is_placeholder p.pty && fkey <> "" -> (
        (* an empty container: its type from another call of the function *)
        let k = "arg@" ^ fkey ^ "#" ^ string_of_int i in
        match Implicit.find_partial k with
        | Some text -> let t = parse_ty ~at:a.loc fs.menv text in ignore (check_expr fs ~expected:t a); t
        | None ->
          let other = List.find_map (fun (inst : Implicit.inst) ->
              if inst.fkey = fkey && inst.done_ then
                match List.nth_opt inst.args i with Some (_, (TList _ | TDict _ | TSet _ as t)) -> Some t | _ -> None
              else None) !Implicit.order in
          match other with
          | Some t -> Implicit.set_partial k (ty_name t); ignore (check_expr fs ~expected:t a); t
          | None ->
            Hashtbl.replace Implicit.wanted (fkey, i) k;
            incr Implicit.unresolved;
            error a.loc "an empty container passed to %s: its type comes from another call of %s with a value" name name)
      | _ when Implicit.is_placeholder p.pty && fkey <> "" && (match p.pdefault with Some d -> (unwiden d).ty = TNone | None -> false) -> (
        (* a parameter whose default is None: T | None, T from the calls that pass a value (a
           partial type, as `x = None` is) *)
        let k = "param@" ^ fkey ^ "#" ^ string_of_int i ^ ":" ^ p.pname in
        let given_ty = Option.map (fun a -> (unwiden (check_expr fs a)).ty) given in
        let recorded = Option.map (parse_ty ~at:loc fs.menv) (Implicit.find_partial k) in
        (match given_ty with
         | Some t when t <> TNone && not (Implicit.mentions_placeholder t) -> (
           let j = match recorded with Some r -> Implicit.join r t | None -> Implicit.join TNone t in
           match j with
           | Some j when (match recorded with Some r -> not (equal_ty r j) | None -> true) ->
             Implicit.set_partial k (ty_name j); raise Implicit.Restart
           | Some _ -> ()
           | None -> error loc "cannot infer one type for parameter %s of %s: %s and %s; add a hint" p.pname name
                       (ty_name (Option.value recorded ~default:TNone)) (ty_name t))
         | _ -> ());
        match recorded with
        | Some r -> r
        | None -> incr Implicit.unresolved; Implicit.fresh_var "p" (Implicit.PPartial (k, "none")))
      | Some a when Implicit.is_placeholder p.pty -> (unwiden (check_expr fs a)).ty
      | Some a -> ignore (expect_ty a.loc ~target:p.pty (check_expr fs ~expected:p.pty a)); p.pty
      | None -> (
        match p.pdefault with
        | Some d -> if Implicit.is_placeholder p.pty then (unwiden d).ty else p.pty
        | None -> error loc "%s() is missing an argument for %s" name p.pname)) params

(* One instance of an implicit template for argument types [tys]: checked once (memoised on
   the types), its result what its returns give. A recursive call before any return is known
   waits (Implicit.Pending): the statement is left out, and the run starts over with the result
   of the returns that did not wait. *)
and template_instance loc ~fkey ~name ~menv ~mod_name ~(self_cls : cls option) ~in_init ~(body : A.stmt list) ~(params : param list) ~is_gen ?declared (tys : ty list) : ty =
  let key = fkey ^ "(" ^ String.concat ", " (List.map ty_name tys) ^ ")" in
  Implicit.note_called fkey;
  if Anys.lost ("result:" ^ key) then error loc "%s" Anys.cascade;
  match Hashtbl.find_opt Implicit.instances key with
  | Some { done_ = true; ret = Some r; _ } -> r
  | Some _ -> (
    match Implicit.find_guess key with
    | Some text -> parse_ty ~at:loc menv text
    | None -> raise (Implicit.Pending key))
  | None -> (
    match reuse_instance key with
    | Some r -> r
    | None when not !Implicit.recording -> fresh_instance loc ~key ~fkey ~name ~menv ~mod_name ~self_cls ~in_init ~body ~params ~is_gen ?declared tys
    | None ->
      let fr = Implicit.push_frame () in
      let mark = reuse_mark () and order0 = !Implicit.order in
      let r = (try fresh_instance loc ~key ~fkey ~name ~menv ~mod_name ~self_cls ~in_init ~body ~params ~is_gen ?declared tys
               with ex -> Implicit.pop_frame fr; raise ex) in
      Implicit.pop_frame fr;
      record_instance key fr ~mark ~order0 r;
      r)

and no_end : 'a. A.loc -> string -> 'a = fun loc name ->
  error loc "this call, on a cycle of calls, passes %s an ever larger type: each type is a function of its own when compiled, and there is no end of them" name

(* The instance's body checked (template_instance). *)
and fresh_instance loc ~key ~fkey ~name ~menv ~mod_name ~(self_cls : cls option) ~in_init ~(body : A.stmt list) ~(params : param list) ~is_gen ?declared (tys : ty list) : ty =
    if endless fkey tys then no_end loc name;
    let i = { Implicit.key; fkey; args = List.map2 (fun p t -> (p.pname, t)) params tys; call_line = loc.A.line; binding = (if mixed_now () && declared = Some TAny then declared else None);
              ret = None; done_ = false; skipped = false; yields = None; partials = Hashtbl.create 2 } in
    Hashtbl.replace Implicit.instances key i;
    Implicit.order := i :: !Implicit.order;
    let ps = List.map2 (fun p t -> { p with pty = t; pvar = new_var p.pname t; pdefault = None }) params tys in
    let retv = Implicit.fresh_var "r" (Implicit.PRet i) in
    let gen = if is_gen then Some (Implicit.fresh_var "y" (Implicit.PYield i)) else None in
    let ret = match gen with Some y -> TIter y | None -> retv in
    let saved_stack = !Implicit.stack and saved_cls = fctx.cls and saved_mod = !cur_mod in
    Implicit.stack := i :: saved_stack;
    let restore () = Implicit.stack := saved_stack; fctx.cls <- saved_cls; enter_mod saved_mod in
    (try
       enter_mod mod_name;
       if self_cls <> None then fctx.cls <- self_cls;
       (* (a method's binding is set by its caller, instantiate_method) *)
       with_binding (if self_cls = None then function_binding params else fctx.binding) @@ fun () ->
       let fs' = make_scope ~function_scope:true menv ~self_cls ~ret ~in_init ~gen_elt:gen ps body in
       (match self_cls with Some c when in_init -> init_shape c body | _ -> ());
       ignore (with_body_context menv [] (fun () -> share_targets (check_block fs' body)))
     with ex ->
       (* (an error in the body is one of its module's file) *)
       let file = !Syntax.Diag.file in
       restore (); Hashtbl.remove Implicit.instances key;
       (match ex with Syntax.Diag.Error _ -> Syntax.Diag.file := file | _ -> ());
       raise ex);
    restore ();
    if Anys.lost ("result:" ^ key) then error loc "%s" Anys.cascade;
    let result = match gen with
      | Some _ -> (match i.yields with Some y -> TIter y | None -> error loc "cannot infer what %s yields: add a hint, e.g. `-> Iterator[int]`" name)
      | None -> (match i.binding with Some t -> t | None -> TNone) in
    if i.skipped then begin
      match i.binding with
      | Some t when Implicit.find_guess key <> Some (ty_name t) ->
        Implicit.set_guess key (ty_name t); raise Implicit.Restart
      | Some _ -> error loc "cannot infer the result of %s: its recursive calls do not settle; add a hint" name
      | None -> error loc "cannot infer the result of %s: every return waits on a recursive call; add a hint, e.g. `-> int`" name
    end;
    (match Implicit.find_guess key with
     | Some text when text <> ty_name result -> Implicit.set_guess key (ty_name result); raise Implicit.Restart
     | _ -> ());
    i.ret <- Some result;
    i.done_ <- true;
    (* an empty container waiting for this function's parameter type *)
    List.iteri (fun k t ->
        match (Hashtbl.find_opt Implicit.wanted (fkey, k), t) with
        | Some rk, (TList _ | TDict _ | TSet _) when not (Implicit.mem_partial rk) ->
          Implicit.set_partial rk (ty_name t); raise Implicit.Restart
        | _ -> ()) tys;
    result

(* -- instances reused across runs (Implicit, "instances reused across runs") ----------- *)

(* The checker's counters, which number what it makes (variables, placeholders, statements). *)
and reuse_counters () = [| !Implicit.next; pctx.var_count; pctx.generic_count; !next_id; !next_site |]

and set_counters (a : int array) =
  Implicit.next := a.(0); pctx.var_count <- a.(1); pctx.generic_count <- a.(2); next_id := a.(3); next_site := a.(4)

(* What an instance must leave as it found it to be recorded: the state an entry does not replay. *)
and reuse_mark () =
  ( (pctx.instances, mctx.closures, mctx.method_closures, mctx.lifted, !attr_checks, !match_narrowing, !Implicit.swallowed),
    [| List.length !Closed_world.checks; List.length !Type_args.classes; List.length !Type_args.showing; List.length !Type_args.printed;
       Bool.to_int !Type_args.compared; !Implicit.impure; !Implicit.unresolved; Hashtbl.length Implicit.fvalues; Hashtbl.length Implicit.wanted;
       Hashtbl.length nt_order_used; Hashtbl.length erased; Hashtbl.length overloads; Hashtbl.length protocol_tvars;
       Bool.to_int !program_reflects |] )

and same_mark ((a1, a2, a3, a4, a5, a6, a7), x) ((b1, b2, b3, b4, b5, b6, b7), y) =
  a1 == b1 && a2 == b2 && a3 == b3 && a4 == b4 && a5 == b5 && a6 == b6 && a7 == b7 && x = y

(* A type of an earlier run in this run's classes (each run declares them again); None where
   it names something not found again by name (a generic class's instance, a host class, a
   type parameter, a placeholder, a function value). *)
and reuse_ty (t : ty) : ty option =
  let exception No in
  let lookup md n = match Hashtbl.find_opt pctx.module_globals md with Some g -> Hashtbl.find_opt g n | None -> None in
  let rec go t =
    match t with
    | TClass c when c.cbuiltin && c.chost = None && c.origin = None -> t
    | TClass c when c.origin = None && c.tparams = [] && c.chost = None && c.cmod <> "" -> (
      match lookup c.cmod c.cname with
      | Some (GClass c') when c'.cname = c.cname && c'.cmod = c.cmod && c'.origin = None -> TClass c'
      | _ -> raise No)
    | TClass _ -> raise No
    | TEnum e -> (
      match lookup e.emod e.ename with
      | Some (GEnum e') when e'.ename = e.ename && e'.emod = e.emod -> TEnum e'
      | _ -> raise No)
    | TVar _ | TFunc _ -> raise No
    | TLiteral (b, ls) -> TLiteral (go b, ls)
    | TType b -> TType (go b)
    | t -> map_ty go t in
  try Some (go t) with No -> None

and reuse_ty_exn t = match reuse_ty t with Some t -> t | None -> raise Not_found

(* The instance [key] checked in this run, its body's reads and effects in [fr]: recorded for
   the next run, when it left nothing behind that the record would not replay. *)
and record_instance key (fr : Implicit.frame) ~mark ~order0 (r : ty) =
  if same_mark mark (reuse_mark ()) then begin
    let rec made acc l = if l == order0 then acc else match l with i :: rest -> made (i :: acc) rest | [] -> acc in
    let insts = made [] !Implicit.order in
    let fits t = reuse_ty t <> None in
    let ok = fits r
             && List.for_all (fun (i : Implicit.inst) ->
                 List.for_all (fun (_, t) -> fits t) i.args && (match i.ret with Some t -> fits t | None -> true)
                 && i.yields = None) insts
             && List.for_all (fun (_, (f : field)) -> fits f.fty) fr.ffields in
    if ok then
      Hashtbl.replace Implicit.entries key
        { Implicit.e_reads = Hashtbl.fold (fun k () acc -> k :: acc) fr.reads [];
          e_insts = List.map (fun (i : Implicit.inst) ->
              (i, match Hashtbl.find_opt Implicit.instances i.key with Some j -> j == i | None -> false)) insts;
          e_called = List.rev fr.fcalled; e_fields = List.rev fr.ffields; e_done = List.rev fr.fdone;
          e_counters = reuse_counters (); e_ret = r }
  end

(* The instance [key] as the run before checked it, replayed (Implicit.reusable says when it
   may be): its result. *)
and reuse_instance key : ty option =
  match Implicit.reusable key with
  | None -> None
  | Some e -> (
    let cls_now (c : cls) = match reuse_ty_exn (TClass c) with TClass c' -> c' | _ -> raise Not_found in
    match
      ( reuse_ty_exn e.e_ret,
        List.map (fun ((i : Implicit.inst), kept) ->
            ({ i with args = List.map (fun (n, t) -> (n, reuse_ty_exn t)) i.args; ret = Option.map reuse_ty_exn i.ret;
                      binding = Option.map reuse_ty_exn i.ret; yields = None; partials = Hashtbl.create 1 }, kept)) e.e_insts,
        List.map (fun (c, (f : field)) -> (cls_now c, { f with fty = reuse_ty_exn f.fty; fopts = plain_fopts () })) e.e_fields,
        List.map cls_now e.e_done )
    with
    | exception Not_found -> None
    | r, insts, fields, done_ ->
      List.iter (fun ((i : Implicit.inst), kept) ->
          Implicit.order := i :: !Implicit.order;
          if kept then Hashtbl.replace Implicit.instances i.key i) insts;
      List.iter (fun k -> Hashtbl.replace Implicit.called k ()) e.e_called;
      List.iter (fun ((c : cls), f) -> c.fields <- c.fields @ [ f ]) fields;
      List.iter (fun (c : cls) -> c.fields_done <- true) done_;
      set_counters e.e_counters;
      (* the module the instance's check returned to *)
      enter_mod !cur_mod;
      Implicit.replayed key e ~fields ~done_;
      Some r)

and implicit_call fs loc (fn : func) args kws =
  let tys = implicit_args ~fkey:(fn.fmod ^ "." ^ fn.name) fs loc fn.name fn.fsig.params args kws in
  let r = template_instance loc ~fkey:(fn.fmod ^ "." ^ fn.name) ~name:fn.name ~menv:(module_menv fs fn.fmod) ~mod_name:fn.fmod ~self_cls:None
      ~in_init:false ~body:fn.fast.body ~params:fn.fsig.params ~is_gen:(fn.generator <> None) ~declared:fn.fsig.ret tys in
  mk (Call (Func fn, [], [])) r loc

and instantiate_method fs loc (m : meth) tys =
  let c = m.mcls in
  let md = (generic_of c).cmod in
  with_method m @@ fun () -> with_binding (method_binding m) @@ fun () ->
  with_self_type (m.mname <> "__init__" && signature_names_self m.msig) @@ fun () ->
  template_instance loc ~fkey:(md ^ "." ^ c.cname ^ "." ^ m.mname) ~name:(c.cname ^ "." ^ m.mname)
    ~menv:(module_menv fs md) ~mod_name:md ~self_cls:(Some c) ~in_init:(m.mname = "__init__") ~body:m.mast.body
    ~params:m.msig.params ~is_gen:false ~declared:m.msig.ret tys

(* A call of an implicit method: its instance, and the same instance of each override (an
   override family shares one signature). *)
and implicit_method_call fs loc (b : expr) (m : meth) args kws =
  let tys = implicit_args ~fkey:((generic_of m.mcls).cmod ^ "." ^ m.mcls.cname ^ "." ^ m.mname) fs loc m.mname m.msig.params args kws in
  let r = instantiate_method fs loc m tys in
  (* the family: the topmost definition of the name and every override below it *)
  let rec up (c : cls) = match c.base with
    | Some b when List.exists (fun (x : meth) -> x.mname = m.mname) (generic_of b).methods || find_method b m.mname <> None -> up b
    | _ -> c in
  let top = if m.mname = "__init__" then m.mcls else up m.mcls in
  let rec subs (c : cls) = c :: List.concat_map subs c.subclasses in
  List.iter (fun (sub : cls) ->
      match List.find_opt (fun (x : meth) -> x.mname = m.mname) sub.methods with
      | Some m' when m' != m && implicit_meth m' && List.length m'.msig.params = List.length tys -> ignore (instantiate_method fs loc m' tys)
      | _ -> ()) (if m.mname = "__init__" then [] else subs top);
  mk (Call (Method m, [ b ], [ 0 ])) r loc

(* A function value whose types are inferred: a placeholder type, each call of it an instance. *)
and function_value key name (call : A.loc -> ty list -> ty) =
  if not (Hashtbl.mem Implicit.fvalues key) then
    Hashtbl.replace Implicit.fvalues key { Implicit.fv_call = call; fv_sig = (fun () -> None); fv_name = name };
  let n = "?fn:" ^ key in
  Hashtbl.replace Implicit.placeholders n (Implicit.PFunc key);
  TVar n

and placeholder_call fs loc (c : expr) args kws =
  if kws <> [] then error loc "a function value takes no keyword arguments";
  match c.ty with
  | TVar n -> (
    match Hashtbl.find_opt Implicit.placeholders n with
    | Some (Implicit.PFunc k) ->
      let fv = Hashtbl.find Implicit.fvalues k in
      let tys = List.map (fun a -> (unwiden (check_expr fs a)).ty) args in
      mk (CallValue (c, [], [])) (fv.fv_call loc tys) loc
    | _ -> error loc "this call is not supported")
  | _ -> error loc "this call is not supported"

(* An instance of a lambda or a nested function, recorded as an implicit template's. *)
and closure_instance loc key (tys : ty list) (names : string list) (check : Implicit.inst -> ty) =
  let ikey = key ^ "(" ^ String.concat ", " (List.map ty_name tys) ^ ")" in
  Implicit.note_called key;
  match Hashtbl.find_opt Implicit.instances ikey with
  | Some { ret = Some r; _ } -> r
  | Some _ -> raise (Implicit.Pending ikey)
  | None ->
    if endless key tys then no_end loc (match Hashtbl.find_opt Implicit.fvalues key with Some v -> v.fv_name | None -> Implicit.short key);
    let names = List.filteri (fun k _ -> k < List.length tys) names in
    let i = { Implicit.key = ikey; fkey = key; args = List.combine names (List.filteri (fun k _ -> k < List.length names) tys);
              call_line = loc.A.line; binding = None; ret = None;
              done_ = false; skipped = false; yields = None; partials = Hashtbl.create 2 } in
    Hashtbl.replace Implicit.instances ikey i;
    Implicit.order := i :: !Implicit.order;
    let saved = !Implicit.stack in
    Implicit.stack := i :: saved;
    let r = (try check i with ex -> Implicit.stack := saved; Hashtbl.remove Implicit.instances ikey; raise ex) in
    Implicit.stack := saved;
    i.ret <- Some r; i.done_ <- true;
    r

and place_key (loc : A.loc) = Printf.sprintf "%s:%d:%d" !cur_mod loc.line loc.col

(* `name = []`, `{}`, `set()` or `None` without a hint: a partial type, settled by its first use
   (mypy's partial types). [key] names its record, [stmt] the statement a hint would go on. *)
and partial_value fs (value : A.expr) ~key ~(stmt : A.loc) ~target : expr option =
  let empty = match value.desc with
    | A.List [] | A.Dict ([], []) | A.Constant A.None_ -> true
    | A.Call ({ desc = A.Name ("list" | "dict" | "set"); _ }, [], []) -> true
    | _ -> false in
  if not (!Implicit.active && empty) then None
  else begin
    (* each part (an element, a key, a value, what replaces None) settled on its own *)
    let part kind =
      let k = key ^ "#" ^ kind in
      match Implicit.find_partial k with
      | Some text -> parse_ty ~at:value.loc fs.menv text
      | None -> incr Implicit.unresolved; Implicit.fresh_var "p" (Implicit.PPartial (k, kind)) in
    let t = match value.desc with
      | A.Constant A.None_ -> part "none"
      | A.List [] | A.Call ({ desc = A.Name "list"; _ }, _, _) -> TList (part "elt")
      | A.Dict _ | A.Call ({ desc = A.Name "dict"; _ }, _, _) -> TDict (part "key", part "value")
      | _ -> TSet (part "elt") in
    if not (Implicit.mentions_placeholder t) then begin
      Implicit.hints := (!cur_mod, stmt, target, t, (match Implicit.current () with Some i -> i.key | None -> "")) :: !Implicit.hints;
      Some { (expect_ty value.loc ~target:t (check_expr fs ~expected:t value)) with ty = t }
    end else
      match value.desc with
      | A.Constant A.None_ -> Some (mk None_ t value.loc)
      | _ -> Some (mk (ListLit []) t value.loc)
  end

(* `name = [Dog(), Cat()]`: the checker types a list from its first item; mypy joins them, and
   so does inference here (a nominal base), with the hint written on the name. *)
and mixed_literal fs (value : A.expr) ~(stmt : A.loc) ~target : expr option =
  match value.desc with
  | (A.List (_ :: _ :: _ as xs) | A.Set (_ :: _ :: _ as xs)) when !Implicit.active
                                                                   && not (dynamic_now () && (match value.desc with A.Set _ -> true | _ -> false))
                                                                   && not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) xs)
                                                                   (* (tuples with None among their items: list_lit's, optional_items) *)
                                                                   && not (List.exists (fun (x : A.expr) -> match x.desc with A.Tuple _ -> true | _ -> false) xs && optional_items fs xs <> None) -> (
    let tys = List.map (fun x -> (unwiden (check_expr fs x)).ty) xs in
    match tys with
    | t :: rest when List.exists (fun u -> not (equal_ty t u)) rest -> (
      match List.fold_left (fun acc u -> Option.bind acc (fun a -> Implicit.join a u)) (Some t) rest with
      | Some j ->
        let ty = match value.desc with A.Set _ -> TSet j | _ -> TList j in
        Implicit.hints := (!cur_mod, stmt, target, ty, (match Implicit.current () with Some i -> i.key | None -> "")) :: !Implicit.hints;
        Some { (expect_ty value.loc ~target:ty (check_expr fs ~expected:ty value)) with ty }
      | None -> None)
    | _ -> None)
  | _ -> None

and check_stmt fs (st : A.stmt) : stmt list = Crossing.ask fs (Stmt st) (fun () -> check_unit fs st)

and check_unit fs (st : A.stmt) : stmt list =
  (* a unit for Literal fields' narrowings (Narrow.code_ran): a simple statement, or a compound
     one's head (its blocks are units of their own, counted as they are checked) *)
  let head = match st.s with
    | A.Pass when (match fs.comp_state with Some cs -> st == cs.cs_append | None -> false) -> Some (Option.get fs.comp_state).cs_elts
    | A.If (c, _, _) | A.While (c, _, _) -> Some [ c ]
    | A.For (_, it, _, _) -> Some [ it ]
    | A.With (items, _) -> Some (List.map (fun (it : A.withitem) -> it.context_expr) items)
    | A.Match (x, _) -> Some [ x ]
    | A.Try _ | A.FunctionDef _ | A.ClassDef _ -> Some []
    | _ -> None in
  (match st.s with
   | A.For _ | A.While _ ->
     loop_is_quiet := quiet_loop fs st;
     if not !loop_is_quiet then incr loud
   | A.Assign _ | A.AnnAssign _ | A.AugAssign _ | A.Expr _ | A.Return _ | A.If _ | A.Pass | A.Break | A.Continue | A.Global _ -> ()
   | _ -> incr loud);
  (match st.s with A.Expr e -> stmt_call := Some e | _ -> ());
  let any_around = !any_display in
  any_display := false;
  Fun.protect ~finally:(fun () -> any_display := any_around) @@ fun () ->
  let saved = !current_unit in
  current_unit := (match head with Some h -> h | None -> W.stmt_exprs st);
  ended := [];
  drop_rebound fs !current_unit;
  forget_met !current_unit;
  let overtaken_before = !overtaken in
  overtaken := W.overtaken !current_unit @ overtaken_before;
  let unit = !current_unit and bound_before = !rebound in
  rebound := [];
  let ss = Fun.protect ~finally:(fun () -> current_unit := saved; overtaken := overtaken_before; rebound := !rebound @ bound_before) (fun () ->
      try check_stmt_counted fs st with
      | Syntax.Diag.Error (l, msg) when !ended <> [] && String.starts_with ~prefix:"this value may be None" msg && not (String.ends_with ~suffix:")" msg) ->
        error l "%s (the assignment expression of %s in this statement ends what a test before it told of %s)" msg (List.hd !ended) (List.hd !ended)) in
  if saved = [] then rebound := [];
  if !W.any_walrus && not !Implicit.active then all_bound unit ss;
  if head = None then count_stmts ss;
  if not (List.for_all silent_stmt ss) then incr loud;
  (* an exit: the count goes to its targets (Narrow.frames) *)
  (match st.s with
   | A.Raise _ -> exit_raise ()
   | _ when is_sys_exit fs st -> exit_raise ()
   | A.Return _ -> exit_return ()
   | A.Break -> exit_loop true
   | A.Continue -> exit_loop false
   | _ -> ());
  ss

(* Each `:=` of the unit [es] is in what it became, [ss]: a form the checker decided when compiling
   may have left its operand out. *)
and all_bound (es : A.expr list) (ss : stmt list) =
  let rec find (e : A.expr) =
    match e.desc with
    | A.Lambda _ -> []
    | A.NamedExpr (_, v) -> e.loc :: find v
    | _ -> List.concat_map find (W.children e) in
  List.iter (fun (loc : A.loc) ->
      let there = exists_stmt (fun (s : stmt) -> s.sloc = loc && match s.s with Assign _ -> true | _ -> false) in
      if not (List.exists there ss) then
        error loc "an assignment expression (:=) is not supported here yet: what is around it is decided when compiling; assign the name in a statement before it")
    (List.concat_map find es)

and check_stmt_counted fs (st : A.stmt) : stmt list =
  if not (mixed_now () && fs.comp_state = None) then check_stmt_settled fs st
  else
    (* a dynamic module with types inferred: the error makes one of the names Anys in the next run (Anys),
       and this one goes on without the statement, to find others *)
    let file = !Syntax.Diag.file in
    let waits_for_none = function
      | Implicit.Pending k -> not (List.exists (fun (i : Implicit.inst) -> i.key = k) !Implicit.stack)   (* (it failed) *)
      | _ -> false in
    let rec attempt k =
    try check_stmt_settled fs st with (Syntax.Diag.Error _ | Implicit.Pending _ | Implicit.Settled | Implicit.Unfilled _) as ex
      when (match ex with Implicit.Pending _ -> waits_for_none ex | Implicit.Unfilled _ -> !Implicit.last_chance | _ -> true) ->
      (match ex with Implicit.Unfilled (_, _, f) -> Syntax.Diag.file := f | _ -> ());
      incr Implicit.impure;   (* (an instance used again would not tell what failed in it) *)
      let l, msg = match ex with Syntax.Diag.Error (l, m) | Implicit.Unfilled (l, m, _) -> (l, m) | _ -> (st.sloc, Anys.cascade) in
      let where, at = if !Anys.suspect <> None || Anys.ours !Syntax.Diag.file then (!Syntax.Diag.file, l) else (file, st.sloc) in
      match if k < 8 then Anys.in_run ~again:(k > 0) where at msg else None with
      | Some keys -> Syntax.Diag.file := file; List.iter (take_any fs st.sloc) keys; attempt (k + 1)
      | None ->
      if !Anys.suspect <> None || Anys.ours !Syntax.Diag.file then Anys.fail !Syntax.Diag.file l msg
      else Anys.fail file st.sloc msg;
      Syntax.Diag.file := file;
      let at_top = match !top_scope with Some t -> t == fs | None -> false in
      List.iter (fun n -> if lookup_local fs n = None then begin
          Hashtbl.replace Anys.lost_vars (declare_var fs st.sloc n TAny).vid ();
          if at_top then Hashtbl.replace Anys.lost_names ("global:" ^ n) ()
        end) (Dynamic.to_declare ~params:[] [ st ] @ (match st.s with A.AnnAssign (t, _, _, _) -> W.target_names t | _ -> []));
      (match fs.self_cls with
       | Some c when fs.in_init ->
         List.iter (fun f -> if find_field c f = None then Hashtbl.replace Anys.lost_names ("field:" ^ f) ()) (W.assigned_fields [ st ])
       | _ -> ());
      let rec returns (s : A.stmt) = match s.s with A.Return _ -> true | _ -> List.exists (List.exists returns) (W.blocks s) in
      (match Implicit.current () with
       | Some i when !Implicit.active && returns st -> Hashtbl.replace Anys.lost_names ("result:" ^ i.key) ()
       | _ -> ());
      [] in
    attempt 0

(* A name that became an Any in this run (Anys.in_run), for the statements after: the run's own types are
   thrown away with it *)
and take_any fs loc =
  let is_any t = match t with TAny -> true | _ -> false in
  function
  | Anys.Local (_, _, n) ->
    let rec at_home (f : fscope) =
      if Hashtbl.mem f.vars n || Hashtbl.mem f.local_names n then Some f else Option.bind f.outer at_home in
    Option.iter (fun f -> match Hashtbl.find_opt f.vars n with
        | Some v when is_any v.vty -> ()
        | before ->
          Hashtbl.remove f.vars n;
          let now = declare_var { f with comp_state = None } loc n TAny in
          let rec captured (g : fscope) =
            if g != f then begin
              g.captures <- List.map (fun v -> match before with Some b when b == v -> now | _ -> v) g.captures;
              Option.iter captured g.outer
            end in
          captured fs) (at_home fs)
  | Anys.Global (_, n) -> (
    (match !top_scope with
     | Some t when t.menv.globals == fs.menv.globals && Hashtbl.mem t.vars n -> Hashtbl.replace t.vars n (new_var n TAny)
     | _ -> ());
    match Hashtbl.find_opt fs.menv.globals n with
    | Some (GVar v) when not (is_any v.vty) -> Hashtbl.replace fs.menv.globals n (GVar { v with vty = TAny })
    | _ -> ())
  | Anys.Field x ->
    List.iter (fun (c : cls) ->
        if Hashtbl.mem mixed_mods c.cmod then
          c.fields <- List.map (fun (f : field) -> if f.fname = x && not (is_any f.fty) then { f with fty = TAny } else f) c.fields) !all_classes
  | Anys.Result _ -> Option.iter (fun (i : Implicit.inst) -> i.binding <- Some TAny) (Implicit.current ())

and check_stmt_settled fs (st : A.stmt) : stmt list =
  if not !Implicit.active then check_stmt_ fs st
  else
    (* (an instance's body may be of another module than the statement that called it) *)
    let file = !Syntax.Diag.file in
    try check_stmt_ fs st with
    | Implicit.Pending k when (match Implicit.current () with Some i -> i.key = k | None -> false) ->
      (Option.get (Implicit.current ())).skipped <- true; []
    | (Syntax.Diag.Error _ | Implicit.Unfilled _) as ex
      when !Implicit.unresolved > 0 && (match ex with Implicit.Unfilled _ -> not !Implicit.in_root | _ -> true) ->
      (* a partial type not settled yet may be why: left out until it is *)
      if !Implicit.swallowed = None then
        Implicit.swallowed := (match ex with
            | Syntax.Diag.Error (l, msg) -> Some (l, msg, !Syntax.Diag.file)
            | Implicit.Unfilled (l, msg, f) -> Some (l, msg, f)
            | _ -> None);
      Syntax.Diag.file := file;
      (* its blocks still run: a use there may settle the partial type (`if x is None: x = v`) *)
      (match st.s with
       | A.If (_, b, o) | A.While (_, b, o) | A.For (_, _, b, o) ->
         (try ignore (check_block fs b); ignore (check_block fs o) with Syntax.Diag.Error _ -> ())
       | A.With (_, b) -> (try ignore (check_block fs b) with Syntax.Diag.Error _ -> ())
       | _ -> ());
      []

and check_stmt_ fs (st : A.stmt) : stmt list =
  Types.scope := Some fs;
  let loc = st.sloc in
  let one s = [ mk_stmt s loc ] in
  match W.marker_module st with
  | Some c -> (
    (* an import of one of the program's modules (the loader's marker): its initialisation runs
       here, once in the program, where the module has one (Check.module_init) *)
    match Hashtbl.find_opt mod_inits c with
    | Some f -> one (ExprStmt (mk (Call (Func f, [], [])) TNone loc))
    | None -> [])
  | None ->
  match (comp_statement fs st, fs.comp_state) with
  | Some stmts, _ -> stmts
  | None, Some ({ cs_kind = `Any | `All; cs_elts = [ elt ]; _ } as cs) when st == cs.cs_append -> comp_answer fs cs loc elt
  | None, Some cs when st == cs.cs_done -> comp_done cs loc
  | None, Some cs when st == cs.cs_append -> comp_append fs cs loc
  | None, _ ->
  deleted_assign fs st;
  match st.s with
  | A.Expr { desc = A.Constant (A.Str _); _ } -> []   (* a docstring or a string as a comment *)
  | A.Expr _ when W.is_super_init st -> super_init fs loc st
  | A.Expr { desc = A.Call ({ desc = A.Name n; _ }, [ e ], []); _ } when n = Syntax.Decorate.checked_name ->
    ignore (check_expr fs e); []   (* a decorator written into its function: its application, for its types *)
  | A.Expr { desc = A.Call ({ desc = A.Name n; _ }, [ e; c ], []); _ } when n = Syntax.Decorate.class_name ->
    decorated_class fs loc e c
  | A.Expr ({ desc = A.Call ({ desc = A.Name "setattr"; _ }, _, _); _ } as e) when builtin_name fs "setattr" && dynamic_now () ->
    [ mk_stmt (ExprStmt (check_statement fs e)) loc ]   (* dynamic code: the VM's setattr *)
  | A.Expr { desc = A.Call ({ desc = A.Name "setattr"; _ }, args, kws); _ } when builtin_name fs "setattr" -> (
    match (args, kws) with
    | [ o; { desc = A.Constant (A.Str a); _ }; v ], [] -> setattr_stmt fs loc o a v
    | [ o; name; v ], [] -> reflect_setattr fs loc o name v
    | _ -> error loc "setattr() takes an object, an attribute name and a value")
  | A.Expr ({ desc = A.Yield _ | A.YieldFrom _ | A.Await _; _ } as v) -> check_suspend fs loc v None
  | A.Assign ([ { desc = A.Name n; loc = tloc } ], ({ desc = A.Yield _ | A.YieldFrom _ | A.Await _; _ } as v)) ->
    check_suspend fs loc v (Some (tloc, n, None))
  | A.AnnAssign ({ desc = A.Name n; loc = tloc }, ann, Some ({ desc = A.Yield _ | A.YieldFrom _ | A.Await _; _ } as v), _) ->
    check_suspend fs loc v (Some (tloc, n, Some (ann_ty fs.menv ann)))
  | A.Return (Some ({ desc = A.Await _ | A.YieldFrom _; _ } as v)) -> return_suspend fs st v
  | A.Expr { desc = A.Call ({ desc = A.Attribute ({ desc = A.Name m; _ }, "exit"); _ }, args, kws); _ }
    when global_of fs m = Some (GModule MSys) ->
    one (Raise (Some (sys_exit fs loc args kws), None))
  | A.Expr { desc = A.Call (({ desc = A.Name "print"; _ } as f), args, kws); loc = ploc }
    when builtin_name fs "print" && List.exists (fun (k : A.keyword) -> k.arg = Some "flush") kws ->
    flushed_print fs loc f ploc args kws
  (* open(p, "w").write(f(x)) of a file without a name: an argument that raises closes it too *)
  | A.Expr ({ desc = A.Call (({ desc = A.Attribute (({ desc = A.Call ({ desc = A.Name o; _ }, _, _); _ } as file), m); _ } as f), args, kws); _ } as e)
    when (match Hashtbl.find_opt fs.menv.globals o with
        | Some (GFunc g) -> g.name = "open" && Stdmods.is_std_module g.fmod | _ -> false)
      && not (dynamic_now ())
      && List.exists (W.exists_expr (fun (x : A.expr) -> match x.desc with A.Call _ | A.Subscript _ | A.BinOp _ | A.Await _ -> true | _ -> false))
        (args @ List.map (fun (k : A.keyword) -> k.value) kws) ->
    let name = A.mk (A.Name (Hidden.file file.loc)) file.loc in
    let call = { e with desc = A.Call ({ f with desc = A.Attribute (name, m) }, args, kws) } in
    check_stmt fs { st with s = A.With ([ { A.context_expr = file; optional_vars = Some name } ], [ { st with s = A.Expr call } ]) }
  | A.Expr _ when calls_never fs st && not (List.memq st !never_checked) ->
    never_checked := st :: !never_checked;
    let call = Fun.protect ~finally:(fun () -> never_checked := List.filter (fun s -> s != st) !never_checked) (fun () -> check_stmt_ fs st) in
    call @ [ mk_stmt (ExprStmt (call_builtin AssertFail TNone loc [ mk (Str "a function that never returns came back") TStr loc ])) loc ]
  | A.Expr e ->
    let x = check_statement fs e in
    (match x.ty with
     | TClass c when unnamed_file x && find_method c "close" <> None ->
       let m = Option.get (find_method c "close") in
       one (ExprStmt (mk (Call (Method m, [ x ], [ 0 ])) TNone x.loc))   (* open(p, "w") alone *)
     | _ -> expr_stmt x loc)
  | A.Assign ([ ({ desc = A.Attribute _ | A.Subscript _; _ } as target) ], value) when mentions (bound_by [ target; value ]) target && not (match value.desc with A.Name n -> n = Hidden.stored value.loc | _ -> false) ->
    (* `o.x = v` where a := of the statement binds a name the target reads: v first, on its own *)
    let v = Hidden.stored value.loc in
    List.concat_map (check_stmt fs) [ a_assign v value loc; { st with s = A.Assign ([ target ], a_name v value.loc) } ]
  | A.Assign ([ ({ desc = A.Attribute (b, f); _ } as target) ], value) when is_union_object fs b ->
    (* the value first, of the type every member's f has if there is one *)
    let each = List.map (fun (t : ty) -> (match t with TClass c -> ensure_fields fs.menv c ~reader:fs; Option.map (fun (x : field) -> member_ty c x.fty) (find_field c f) | _ -> None))
        (match (check_expr fs b) with bx -> union_left bx (match (as_bound bx).ty with TUnion ts -> ts | _ -> [])) in
    let expected = match each with Some t :: rest when List.for_all (function Some u -> equal_ty t u | None -> false) rest -> Some t | _ -> None in
    let x = check_expr fs ?expected value in
    let x = match expected with Some t -> expect_ty value.loc ~target:t x | None -> unwiden x in
    let v = new_var (Hidden.stored value.loc) x.ty in
    Hashtbl.replace fs.vars v.vname v;
    let first = mk_stmt (Assign (v, x)) loc in
    first :: union_store fs loc b f (fun o -> { st with s = A.Assign ([ { target with desc = A.Attribute (o, f) } ], a_name v.vname value.loc) })
  | A.AugAssign (({ desc = A.Attribute (b, f); _ } as target), op, value) when is_union_object fs b ->
    union_store fs loc b f (fun o -> { st with s = A.AugAssign ({ target with desc = A.Attribute (o, f) }, op, value) })
  | A.Assign ([ target ], value) -> check_assign fs loc target value
  | A.Assign (targets, value) -> assign_chained fs loc targets value   (* a = b = v *)
  | A.AnnAssign (target, ann, value, _) -> check_ann_assign fs loc target ann value
  | A.AugAssign (target, op, value) -> check_aug_assign fs loc target op value
  | A.If (test, body, orelse) -> check_if fs loc test body orelse
  | A.While (test, body, orelse) when orelse <> [] ->
    loop_else fs loc body orelse (fun b -> A.While (test, b, []))
  | A.For (target, iter, body, orelse) when orelse <> [] ->
    loop_else fs loc body orelse (fun b -> A.For (target, iter, b, []))
  | A.While (test, body, orelse) -> check_while fs loc test body orelse
  | A.For (target, iter, body, orelse) -> check_for fs loc target iter body orelse
  | A.Return v -> check_return fs loc v
  | A.Pass -> one Pass
  | A.Break | A.Continue ->
    if fs.loops = 0 then error loc "break/continue outside a loop";
    (* one that leaves a finally clause; a loop inside the clause may be left (SPEC.md 4.2) *)
    if fs.in_finally = Some fs.loops then
      error loc "break/continue that leaves a finally clause is not allowed (it would swallow the exception in flight; PEP 765)";
    one (if st.s = A.Break then Break else Continue)
  | A.Raise (None, None) -> (
    (* a bare raise: the clause's exception where it is named; anywhere else (a clause without
       a name, a function a handler calls) the exception being handled, or RuntimeError when none
       is (snakehead::reraise) *)
    match fs.handler with
    | Some v :: _ -> one (Raise (None, Some v))
    | _ -> one (Raise (None, None)))
  | A.Raise (Some e, None) -> check_raise fs loc e None
  | A.Raise (None, Some _) -> error loc "raise ... from needs the exception to raise"
  | A.Raise (Some e, Some c) -> check_raise fs loc e (Some c)
  | A.Try (body, handlers, orelse, final) -> check_try fs loc body handlers orelse final
  | A.With (items, body) -> check_with fs loc items body
  | A.Assert (test, msg) -> check_assert fs loc test msg
  | A.Match (subject, cases) -> check_match fs loc subject cases
  | A.Global _ -> []   (* taken when the function's scope was made *)
  | A.Nonlocal names ->
    (* taken when the nested function's scope was made *)
    List.iter (fun n -> if not (List.mem n fs.nonlocals) then error loc "nonlocal %s outside a nested function" n) names;
    []
  | A.Delete [ { desc = A.Subscript (v, { desc = A.Slice (lo, hi, st); _ }); _ } ] -> del_slice fs loc v lo hi st
  | A.Delete [ ({ desc = A.Subscript _; _ } as t) ] -> del_item fs loc t
  | A.Delete [ ({ desc = A.Attribute (_, f); _ } as t) ]
    when (match (check_expr_ fs t).e with Call (Method m, [ _ ], _) -> is_property m | _ -> false) ->
    (match (check_expr_ fs t).e with
     | Call (Method m, _, _) when host_setter m <> None ->
       error loc "%s is a property of a host class: it cannot be deleted (Python: AttributeError)" f
     | Call (Method m, _, _) -> error loc "%s is a read-only property of %s: it cannot be deleted (Python: AttributeError)" f (property_owner m)
     | _ -> assert false)
  | A.Delete _ -> error loc "del is supported only as del d[k] or del xs[i] yet"
  | A.Import _ | A.ImportFrom _ -> error loc "an import inside an if, loop, try or with is not supported: import at the top level of the module or the function (a standard module is always there; `try: import m except ImportError` has nothing to catch)"
  | A.FunctionDef f -> nested_def fs loc f
  | A.ClassDef _ -> error loc "nested classes are not supported"

(* A decorator of a class, [e] = d(C): called where the class statement is. What it gives must be
   the class, which keeps its type (mypy does not look; CPython binds C to what it gives): d's
   code must show it ([written]: d as the program writes it). *)
and decorated_class fs loc (e : A.expr) (written : A.expr) =
  let shown (d : A.expr) ~called = match d.desc with
    | A.Name n -> (match global_of fs n with Some (GFunc f) -> Syntax.Decorate.gives_back ~called f.fast | _ -> false)
    | _ -> false in
  let ok = match written.desc with A.Call (d, _, _) -> shown d ~called:true | _ -> shown written ~called:false in
  if not ok then
    error loc "a class decorator must give back the class it is given, and its code must show it: a function whose every return is its parameter (def d[T](cls: type[T]) -> type[T]: ... return cls)";
  [ mk_stmt (ExprStmt (check_expr fs e)) loc ]

(* A statement whose whole value is a comprehension (x = [...], return [...]): the
   comprehension's loops first, then the statement with its result; None for another. *)
and comp_statement fs (st : A.stmt) =
  let comp_value (v : A.expr) expected rebuild =
    match (if expected = None || expected = Some TAny then comp_form_stmt v else comp_form v) with
    | Some (kind, elts, gens) ->
      (* (of a dynamic module's inferred types: one for an Any is made as one, and one whose items have no
         one type too, not copied) *)
      let anys = kind = `List && mixed_now () in
      let made expected = desugar_comp fs ~expected v.loc kind elts gens in
      let pre, name =
        if anys && expected = Some TAny then made (Some (TList TAny))
        else if anys && expected = None then
          (try made None with Syntax.Diag.Error _ -> Anys.suspect := None; made (Some (TList TAny)))
        else made expected in
      Some (pre @ check_stmt fs { st with s = rebuild (A.mk (A.Name name) v.loc) })
    | None -> None in
  match st.s with
  | A.Assign ([ ({ desc = A.Name n; _ } as t) ], v) ->
    comp_value v (Option.map (fun (x : var) -> x.vty) (lookup_local fs n)) (fun v -> A.Assign ([ t ], v))
  | A.Assign ([ ({ desc = A.Attribute _; _ } as t) ], v) when comp_form v <> None && not (dynamic_now ()) ->
    (* a field declared already: its type is the comprehension's (self.rows = [[] for _ in range(n)]) *)
    let declared = match check_expr_ fs t with
      | { e = NotNone (x, _) | UnionGet (x, _) | NarrowedAs (x, _, None, _); _ } | x -> (match x.e with Field (_, c, f) -> Some (member_ty c f.fty) | _ -> None)
      | exception Syntax.Diag.Error _ -> None in
    comp_value v declared (fun v -> A.Assign ([ t ], v))
  | A.Assign ([ t ], v) -> comp_value v (if mixed_now () && takes_any fs t then Some TAny else None) (fun v -> A.Assign ([ t ], v))
  | A.AnnAssign (t, ann, Some v, simple) -> comp_value v (Some (ann_ty fs.menv ann)) (fun v -> A.AnnAssign (t, ann, Some v, simple))
  | A.Return (Some v) -> comp_value v (Some fs.ret) (fun v -> A.Return (Some v))
  | _ -> None

(* Whether an assignment's target is an Any already *)
and takes_any fs (t : A.expr) = match t.desc with
  | A.Name n -> (match lookup_local fs n with Some v -> v.vty = TAny | None -> false)
  | A.Attribute _ -> (try (check_expr_ fs t).ty = TAny with Syntax.Diag.Error _ | Implicit.Unfilled _ -> false)
  | _ -> false

(* The append of any() or all(): the first true element ends the loops with True; for all(),
   the first false one with False *)
and comp_answer fs (cs : comp_state) loc (elt : A.expr) =
  let one s = [ mk_stmt s loc ] in
  (* any(): the first true element ends the loops with True; all(): the first false one
     with False *)
  let held, elt = match (cs.cs_running, elt.desc) with
    | None, _ | _, (A.BoolOp _ | A.UnaryOp (A.Not, _) | A.Compare _) -> ([], elt)
    | Some _, _ ->
      let x = check_expr fs elt in
      if Dunders.truth x.ty = None then ([], elt)
      else let v, s = hold_hidden fs loc "truth" elt.loc x in ([ s ], a_name v.vname elt.loc) in
  let c = check_cond fs elt in
  let res = match !(cs.cs_result) with
    | Some r -> r
    | None -> let r = new_var cs.cs_name TBool in cs.cs_result := Some r; r in
  let found = cs.cs_kind = `Any in
  let c = if found then c else mk (Not c) TBool c.loc in
  let answer b = [ mk_stmt (Assign (res, mk (Bool b) TBool loc)) loc; mk_stmt Break loc ] in
  if held = [] then one (If (c, answer found, []))
  else held @ consumer fs cs loc (fun () -> one (If (c, answer found, [])))

(* What the consumer of a generator expression does with an element ([make]'s statements), the
   generator suspended: a StopIteration of its own is not the generator's *)
and consumer fs (cs : comp_state) loc make =
  match cs.cs_running with
  | None -> make ()
  | Some running ->
    let v = match !running with
      | Some v -> v
      | None ->
        let v = new_var (Hidden.part "running" cs.cs_loc) TBool in
        running := Some v;
        v in
    let set b = mk_stmt (Assign (v, mk (Bool b) TBool loc)) loc in
    let off = set false in
    let does = make () in
    (off :: does) @ [ set true ]

(* After an inner loop of any() or all(): the outer one breaks too once the answer is known *)
and comp_done (cs : comp_state) loc =
  let one s = [ mk_stmt s loc ] in
  let res = Option.get !(cs.cs_result) in
  if cs.cs_kind = `First then
    one (If (mk (Compare (A.Gt, call_builtin Len TInt loc [ mk (Local res) res.vty loc ], mk (Int 0L) TInt loc)) TBool loc, [ mk_stmt Break loc ], []))
  else
  let v = mk (Local res) TBool loc in
  one (If ((if cs.cs_kind = `Any then v else mk (Not v) TBool loc), [ mk_stmt Break loc ], []))

(* The append of a comprehension's element to the hidden local it builds *)
and comp_append fs (cs : comp_state) loc =
  let one s = [ mk_stmt s loc ] in
  (* the append of a comprehension's element *)
  let elts = cs.cs_elts in
  (* an element that is itself a comprehension: its loops first (not where a dict's key, which is
     evaluated before it, has to come before them: [hoist]) *)
  let element ?(hoist = true) (e : A.expr) expected =
    let pre, e = match comp_form_stmt e with
      | Some (kind, inner, gens) when hoist ->
        let pre, name = desugar_comp fs ~expected e.loc kind inner gens in
        (pre, A.mk (A.Name name) e.loc)
      | _ -> ([], e) in
    let x = match expected with
      | Some t when not (has_type_var t) -> expect_ty e.loc ~target:t (check_expr fs ~expected:t e)
      | _ -> unwiden (check_expr fs e) in
    (* None where an object or None is expected keeps its own type: the elements' is the one expected *)
    let x = match expected with Some (TOptional _ as t) when x.ty = TNone && not (has_type_var t) -> { x with ty = t } | _ -> x in
    if x.ty = TNone then error e.loc "None as a comprehension's element is not supported";
    (* dynamic code's list holds Anys, a tuple among them, so that anything may be put in it later *)
    let x = if dynamic_now () && expected = Some TAny && x.ty <> TAny && dyn_boxable [ x ] then to_any e.loc x else x in
    (pre, x) in
  (* (a name a test narrowed to some of the Literal's values is held as the Literal expected) *)
  let held (x : expr) expected = match (expected, x.ty) with
    | Some (TLiteral _ as t), TLiteral _ when assignable ~target:t x.ty -> t
    | _ -> x.ty in
  let res_ty_of xs = match (cs.cs_kind, xs) with
    | (`List | `First), [ (x : expr) ] ->
      TList (match (cs.cs_elt, x.ty) with Some (TClass a as t), TClass b when subclass b a -> t | _ -> held x cs.cs_elt)
    | `Set, [ x ] -> require_hashable `Elt x.loc x.ty; TSet (held x cs.cs_elt)
    | `Dict, [ k; v ] -> require_hashable `Key k.loc k.ty; TDict (held k cs.cs_elt, held v cs.cs_val)
    | _ -> assert false in
  let pre_and_xs = match (cs.cs_kind, elts) with
    | `Dict, [ k; v ] ->
      let settled = match k.desc with
        | A.Constant _ -> true
        | A.Name n -> (match lookup_local fs n with Some v -> not v.boxed && v.vglobal = None | None -> false)
        | _ -> false in
      let k = element k cs.cs_elt in
      [ k; element ~hoist:settled v cs.cs_val ]
    | _, [ e ] -> [ element e cs.cs_elt ]
    | _ -> assert false in
  let pre = List.concat_map fst pre_and_xs and xs = List.map snd pre_and_xs in
  let res = match !(cs.cs_result) with
    | Some r -> r
    | None ->
      let r = new_var cs.cs_name (res_ty_of xs) in
      cs.cs_result := Some r;
      r in
  let target = mk (Local res) res.vty loc in
  (* a set's __hash__ and __eq__ of an element: its consumer's work, once the element is made *)
  let runs_code = cs.cs_running <> None && cs.cs_kind = `Set && List.exists (fun (x : expr) -> classes_in_ty [] x.ty <> []) xs in
  let held, xs = if not runs_code then ([], xs)
    else List.split (List.map (fun (x : expr) ->
        let v, s = hold_hidden fs loc "element" x.loc x in (s, mk (Local v) x.ty x.loc)) xs) in
  let stmt = match (res.vty, xs) with
    | TList t, [ x ] -> ExprStmt (call_builtin Append TNone loc [ target; expect_ty x.loc ~target:t x ])
    | TSet t, [ x ] -> ExprStmt (call_rt_ (container_method_info res.vty "add" ~nargs:1 ~ret:TNone ~writes:true ~fails:false) TNone loc [ target; expect_ty x.loc ~target:t x ] [ 0; 1 ])
    | TDict (kt, vt), [ k; v ] ->
      (* the key, then the value, as CPython evaluates them *)
      ExprStmt (call_builtin_ DictSet TNone loc [ target; expect_ty k.loc ~target:kt k; expect_ty v.loc ~target:vt v ] [ 0; 1; 2 ])
    | _ -> assert false in
  pre @ (if runs_code then held @ consumer fs cs loc (fun () -> one stmt) else one stmt) @ (if cs.cs_kind = `First then one Break else [])

(* The arguments of super().m( *args, **kwds) in dynamic code, [m]'s parameters known and what they get
   not: bound when it runs (_dyn_builtins.bind_), into a hidden list, one for each parameter. Gives
   the statement and the arguments and keywords read from the list. *)
and bound_super fs loc shown (m : meth option) args kws =
  let e d = A.mk d loc in
  let bind, kws = List.partition (fun (k : A.keyword) -> k.arg = Some Dynamic.bind_keyword) kws in
  let str s = e (A.Constant (A.Str s)) in
  let held = Printf.sprintf "_super_args_%d_%d" loc.line loc.col in
  let params, defaults = match m with Some m -> (m.msig.params, Decl.default_exprs m.mast) | None -> ([], []) in
  let kinds = String.concat "" (List.map (fun p -> match p.pkind with PosOnly -> "p" | Positional -> "n" | VarArgs -> "*" | KwOnly -> "k" | KwArgs -> "K") params) in
  let call = e (A.Call ((match bind with k :: _ -> k.value | [] -> e (A.Name Dynamic.bind_name)),
                        [ str shown; e (A.List (List.map (fun p -> str p.pname) params)); str kinds;
                          str (String.concat "" (List.map (fun d -> if d = None then "0" else "1") defaults));
                          e (A.List (List.map (Option.value ~default:(e (A.Constant A.None_))) defaults));
                          e (A.List args);
                          e (A.List (List.map (fun (k : A.keyword) -> e (A.Dict ([ Option.map str k.arg ], [ k.value ]))) kws));
                          str (match m with Some m -> py_module_of m.mcls ^ "." | None -> "") ], [])) in
  let pre = check_stmt fs { A.s = A.AnnAssign (a_name held loc, Dynamic.any_ann loc, Some call, true); sloc = loc } in
  let at i = e (A.Subscript (a_name held loc, e (A.Constant (A.Int (string_of_int i))))) in
  let indexed = List.mapi (fun i p -> (i, p)) params in
  let args = List.filter_map (fun (i, p) -> match p.pkind with
      | PosOnly | Positional -> Some (at i) | VarArgs -> Some (e (A.Starred (at i))) | KwOnly | KwArgs -> None) indexed in
  let kws = List.filter_map (fun (i, p) -> match p.pkind with
      | KwOnly -> Some { A.arg = Some p.pname; value = at i; kloc = loc }
      | KwArgs -> Some { A.arg = None; value = at i; kloc = loc }
      | _ -> None) indexed in
  (pre, args, kws)

(* super().__init__(...) in __init__ *)
and super_init fs loc (st : A.stmt) =
  let one s = [ mk_stmt s loc ] in
  let args, kws = Option.get (W.super_init st) in
  let base_params = match fs.self_cls with
    | Some { base = Some b; _ } when not b.cbuiltin && b.chost = None -> (match base_ctor b with Some m when not (is_dinit m) -> Some (b, m) | _ -> None)
    | _ -> None in
  match base_params with
  | Some (b, m) when dynamic_now () && spreads_args args kws ->
    let pre, args, kws = bound_super fs loc (m.mcls.cname ^ ".__init__") (Some m) args kws in
    let params = List.map (fun p -> { p with pty = member_ty b p.pty }) m.msig.params in
    let xs, order = bind_args fs loc params args kws in
    pre @ [ mk_stmt (BaseInit (m, xs, order)) loc ]
  | None when dynamic_now () && spreads_args args kws
              && (match fs.self_cls with Some c -> not (subclass c Exceptions.base_exc) && Option.bind c.base base_ctor = None | None -> false) ->
    (* object's, or a base's without one: CPython's TypeError where there are any *)
    let pre, _, _ = bound_super fs loc "object.__init__" None args kws in
    pre @ [ mk_stmt SuperInit loc ]
  | _ ->
  if not fs.in_init then error loc "super().__init__() is supported only in __init__";
  let host_init b = match find_method b "__init__" with Some ({ mhost = Some _; _ } as m) -> Some m | _ -> None in
  match fs.self_cls with
  | Some ({ base = Some b; _ } as c) when host_init b <> None ->
    (* the __init__ found from the base is a host class's (the base is the host class, or a script
       class between them that has none of its own): the object was made with the host class's
       default constructor (two-phase construction), and its __init__ is the host's method
       init(...), called on self like any host method (SPEC.md 5.2 B17) *)
    let m = Option.get (host_init b) in
    (match List.find_opt (fun p -> p.pdefault = None) m.msig.params with
     | Some p ->
       error loc "%s's __init__ is made in two phases from the host class %s's default constructor, but its parameter %s has no default: give the C++ constructor's parameters defaults"
         c.cname m.mcls.cname p.pname
     | None -> ());
    let xs, order = bind_args fs loc m.msig.params args kws in
    let init = { m with mname = "init" } in
    one (ExprStmt (mk (Call (Method init, mk Self (TClass c) loc :: xs, 0 :: List.map (fun i -> i + 1) order)) TNone loc))
  | Some { base = Some b; _ } when not b.cbuiltin && b.chost = None -> (
    (* a user base class's __init__ (or the one a dataclass generates): the C++ base
       initialiser (it is the first statement) *)
    match base_ctor b with
    | Some m when implicit_meth m ->
      ignore (instantiate_method fs loc m (implicit_args fs loc m.mname m.msig.params args kws));
      one SuperInit
    | Some m ->
      if is_dinit m then check_positional loc b args;
      let params = List.map (fun p -> { p with pty = member_ty b p.pty }) m.msig.params in
      let xs, order = bind_args fs loc params args kws in
      let xs = if is_dinit m then fill_factories b params xs else xs in
      one (BaseInit (m, xs, order))
    | None when subclass b Exceptions.base_exc -> one (exception_init fs loc args kws)
    | None -> if args <> [] || kws <> [] then error loc "%s has no __init__ taking arguments" b.cname; one SuperInit)
  | Some c when subclass c Exceptions.base_exc -> one (exception_init fs loc args kws)
  | _ ->
    if args <> [] || kws <> [] then error loc "super().__init__() of a built-in or host base takes no arguments here";
    one SuperInit

(* BaseException.__init__(self, *args), reached by super().__init__(...) in an exception class:
   args become the arguments (none: ()) *)
and exception_init fs loc args kws =
  if kws <> [] then error loc "BaseException.__init__() takes no keyword arguments (CPython raises TypeError)";
  let self_ty = match fs.self_cls with Some c -> TClass c | None -> assert false in
  let xs = List.map (fun (a : A.expr) -> exception_arg (check_expr fs ~expected:TAny a)) args in
  ExprStmt (call_rt (runtime ~allocates:(if xs = [] then nothing else Some "allocates the exception's args") ~level:Heap ~writes:true ~escape:(ArgsStored "stored in the exception's args")
                       (CFunc "snakehead::set_exception_args")) TNone loc (mk Self self_ty loc :: xs))

(* return await w (or yield from g): the result into a hidden local first *)
and return_suspend fs (st : A.stmt) (v : A.expr) =
  let loc = st.sloc in
  (* return await w: the result into a hidden local first *)
  let name = Hidden.result v.loc in
  let pre = check_suspend fs loc v (Some (v.loc, name, None)) in
  pre @ check_stmt fs { st with s = A.Return (Some (A.mk (A.Name name) v.loc)) }

(* x: T = v, and self.x: T = v in __init__ *)
(* A script class's new field may not hide a host class's property or method: the script would
   write a field of its own where CPython sets the host's attribute or raises AttributeError. *)
and no_host_shadow loc (c : cls) f =
  match find_method c f with
  | Some m when is_host_property m && host_setter m <> None ->
    error loc "%s is a property of the host class %s: a field of a subclass cannot hide it (assign it without an annotation)" f m.mcls.cname
  | Some m when is_host_property m ->
    error loc "%s is a read-only property of the host class %s: a field of a subclass cannot hide it" f m.mcls.cname
  | Some ({ mhost = Some _; _ } as m) ->
    error loc "%s is a method of the host class %s: a field of a subclass cannot hide it" f m.mcls.cname
  | Some m when is_user_property m && property_setter m <> None ->
    error loc "%s is a property of %s: a field cannot hide it (assign it without an annotation, which calls its setter)" f m.mcls.cname
  | Some m when is_user_property m ->
    error loc "%s is a read-only property of %s: a field cannot hide it (CPython: AttributeError: property '%s' of '%s' object has no setter)" f m.mcls.cname f c.cname
  | _ -> ()

and check_ann_assign fs loc (target : A.expr) (ann : A.expr) (value : A.expr option) =
  let one s = [ mk_stmt s loc ] in
  let ty = ann_ty fs.menv ann in
  let written = written_ann ann in
  match (target.desc, value) with
  | _, None -> error loc "a declaration needs a value"
  | A.Name n, Some v ->
    (* (a declaration narrows nothing, as in mypy: `x: int | None = 5` is an int | None) *)
    let x = into written (fun () -> expect_ty v.loc ~target:ty (check_expr fs ~expected:ty v)) in
    let var = declare_var fs loc n ty in
    if written then note_var var;
    one (Assign (var, x))
  | A.Attribute (b, f), Some v when is_self fs b && fs.in_init ->
    let c = Option.get fs.self_cls in
    no_host_shadow loc c f;
    let x = into written (fun () -> expect_ty v.loc ~target:ty (check_expr fs ~expected:ty v)) in
    (match find_field c f with
    | Some fld when !mono_init && (generic_of c).fields |> List.memq fld && equal_ty (member_ty c fld.fty) ty ->
      (* a combination of a constrained generic class's __init__: the class's field *)
      one (SetField (mk Self (TClass c) b.loc, c, fld, x))
    | Some fld when !Implicit.active && mixed_now () && equal_ty (member_ty c fld.fty) ty ->
      one (SetField (mk Self (TClass c) b.loc, c, fld, x))   (* (another instance of the __init__) *)
    (* dynamic code's __init__ setting a field that its base's sets too *)
    | Some fld when dynamic_now () && ty = TAny ->
      one (SetField (mk Self (TClass c) b.loc, c, fld, if fld.fty = TAny then x else dyn_to v.loc ~target:(member_ty c fld.fty) x))
    | Some _ -> error loc "field %s is already declared" f
    | None ->
    if const_owner c f <> None then error loc "%s is a constant of the class %s: assigning it is not supported" f (Option.get (const_owner c f)).cname;
    let fld = { fname = f; fty = ty; fdefault = None; floc = target.loc; fopts = plain_fopts () } in
    let g = generic_of c in
    if written then note_field g.cmod fld;
    g.fields <- g.fields @ [ fld ];
    Implicit.note_field c fld;
    one (SetField (mk Self (TClass c) b.loc, c, fld, x)))
  | _ -> error loc "unsupported declaration"

(* x op= v *)
(* C.x as a target in dynamic code, x a class attribute of C (or of a base: CPython would give
   C its own; here the base's is assigned): its module variable *)
and dyn_class_target fs (t : A.expr) =
  match t.desc with
  | A.Attribute ({ desc = A.Name m; _ }, f) when dynamic_now () && lookup_local fs m = None -> (
    match global_of fs m with
    | Some (GClass c) -> (
      match class_attr_owner fs c f with
      | Some n -> (match Hashtbl.find_opt fs.menv.globals n with Some (GVar v) -> Some v | _ -> None)
      | None -> None)
    | _ -> None)
  | _ -> None

(* C.RED as a target in dynamic code, RED a member of the Enum C: the statements that raise CPython's
   AttributeError, [value] evaluated first *)
and enum_member_set fs loc (t : A.expr) (value : A.expr) =
  match t.desc with
  | A.Attribute (b, f) when dynamic_now () -> (
    match Option.bind (W.dotted_name b) (fun n -> if lookup_local fs n = None then global_of fs n else None) with
    | Some (GClass c) when List.mem_assoc f (Option.value (Dynamic.enum_members c) ~default:[]) ->
      let st s = { A.s; sloc = loc } in
      let text = A.mk (A.Constant (A.Str (Printf.sprintf "cannot reassign member '%s'" f))) loc in
      Some (List.concat_map (check_stmt fs) ((if a_runs_nothing value then [] else [ st (A.Expr value) ])
        @ [ st (A.Raise (Some (A.mk (A.Call (a_name "AttributeError" loc, [ text ], [])) loc), None)) ]))
    | _ -> None)
  | _ -> None

(* x op= v as an expression, <iadd>(x, v) *)
and inplace_call loc op (x : A.expr) (v : A.expr) =
  A.mk (A.Call (A.mk (A.Name (Dynamic.inplace_name (dyn_binop op))) loc, [ x; v ], [])) loc

(* An expression of an augmented assignment's target, read twice (x[k] op= v reads and writes
   x[k]) and before [value]: itself where nothing that runs in between can give it another value (a
   constant, a local that only this function's statements assign), else a hidden variable and the
   statement that sets it first *)
and once fs value (e : A.expr) : A.expr * stmt list =
  let kept = match e.desc with
    | A.Constant _ -> true
    | A.Name n -> (
      (not (Dunders.assigns_name value))
      && match lookup_local fs n with
      | Some v -> v.vglobal = None && not (Hashtbl.mem fs.cells v.vname) && not (List.mem n fs.nonlocals)
      | None -> n = "self" && fs.self_cls <> None)
    | _ -> false in
  if kept then (e, []) else
    let v = as_bound (check_any fs e) in
    let x = new_var (Hidden.aug_target e.loc) v.ty in
    Hashtbl.replace fs.vars x.vname x;
    (A.mk (A.Name x.vname) e.loc, [ mk_stmt (Assign (x, v)) e.loc ])

(* A target that names a constant of a class (C.X, self.X) *)
and no_const_target fs loc (target : A.expr) =
  match target.desc with
  | A.Attribute ({ desc = A.Name n; _ } as b, f) -> (
    let owner = match global_of fs n with
      | Some (GClass c) -> const_owner c f
      | _ when class_name fs n -> (match (class_receiver fs loc).ty with TClass c -> const_owner c f | _ -> None)
      | _ when (match lookup_local fs n with Some _ -> true | None -> n = "self" && fs.self_cls <> None) -> (
        match (check_expr_ fs b).ty with
        | TClass c when find_field c f = None && find_method c f = None -> const_owner c f
        | _ -> None)
      | _ -> None in
    match owner with
    | Some o when List.mem f o.finals -> error loc "Cannot assign to final attribute \"%s\" of the class %s" f o.cname
    | Some o ->
      (match global_of fs n with
       | Some (GClass c) when lookup_local fs n = None ->
         if generic_of c == o then error loc "assigning %s.%s here is not supported yet" n f
         else error loc "%s.%s = ... would give %s an attribute of its own (%s is bound in the class %s): not supported yet; bind it in the body of %s too" n f n f o.cname n
       | _ when class_name fs n -> error loc "assigning %s.%s, an attribute of the class the method is called on, is not supported yet: name the class (%s.%s)" n f o.cname f
       | _ ->
         object_attribute fs loc o f)
    | None -> ())
  | A.Attribute ({ desc = A.Attribute _ | A.Subscript _ | A.Call ({ desc = A.Name _; _ }, _, _); _ } as b, f)
    when (match b.desc with A.Call ({ desc = A.Name ("super" | "type"); _ }, _, _) -> false | _ -> true) -> (
    match (try (check_expr_ fs b).ty with Syntax.Diag.Error _ -> TNone) with
    | TClass c when find_field c f = None && find_method c f = None && const_owner c f <> None ->
      object_attribute fs loc (Option.get (const_owner c f)) f
    | _ -> ())
  | _ -> ()

(* An object is given [f] of its own, which the class [o] binds: a field of the topmost class of
   the chain that binds it, once the program is loaded again *)
and object_attribute _fs loc (o : cls) f =
  if List.mem f o.finals then error loc "Cannot assign to final attribute \"%s\" of the class %s" f o.cname;
  (* an object's own over the class's: a field of the topmost class that binds it *)
  let rec top (k : cls) = match Option.bind k.base (fun b -> const_owner b f) with Some k -> top k | None -> k in
  let k = top o in
  let key (d : cls) = (d.cmod, d.cname, f) in
  if List.exists (fun (d : cls) -> derives d k && Hashtbl.mem Class_consts.class_only (key d)) !all_classes then
    error loc "Cannot assign to class variable \"%s\" via instance (a ClassVar of %s)" f o.cname;
  if List.exists (fun (d : cls) -> derives d k && Hashtbl.mem Class_consts.assigned (key d)) !all_classes then
    error loc "%s is assigned on the class %s elsewhere: giving an object one of its own too is not supported yet" f o.cname;
  if k.ckind <> CKPlain || k.dataclass || k.value || !Class_consts.open_ended then
    error loc "%s is a constant of the class %s: assigning it through an object is not supported yet (name the class, %s.%s)" f o.cname o.cname f;
  Class_consts.make_instance_attribute k.cmod k.cname f

(* `C.x` as a target, x a constant of C's own body: the variable of the module that holds it, as
   a name of the scope (as `global` makes one) *)
and class_attr_target fs (t : A.expr) =
  match t.desc with
  | A.Attribute ({ desc = A.Name n; _ }, f) when lookup_local fs n = None -> (
    match global_of fs n with
    | Some (GClass c) when c.ckind = CKPlain && List.mem_assoc f c.moved && not (List.mem f c.finals) -> (
      (* the variable itself, not what a test narrowed it to *)
      let rec place (x : expr) = match x.e with
        | NotNone (y, _) | UnionGet (y, _) | NarrowedAs (y, _, _, _) | Call (Builtin { bk = AnyGet _; _ }, [ y ], _) -> place y
        | e -> e in
      match place (constant_value fs t.loc c f) with
      | Local v ->   (* (of the module's top scope while its initialisation is checked) *)
        let h = List.assoc f c.moved in
        let h = if c.cmod = !cur_mod then h else h ^ "$" ^ c.cmod in
        Hashtbl.replace Syntax.Diag.shown_names h (c.cname ^ "." ^ f);
        Hashtbl.remove fs.local_names h;
        Hashtbl.replace fs.vars h v;
        Some { t with desc = A.Name h }
      | _ -> None)
    | _ -> None)
  | _ -> None

(* The names the `:=`s of [es] bind *)
and bound_by (es : A.expr list) = List.concat_map W.walrus_in es

and mentions names (e : A.expr) = names <> [] && W.exists_expr (fun (x : A.expr) -> match x.desc with A.Name n -> List.mem n names | _ -> false) e

(* `o.x op= v` or `x op= v` where a := of the statement binds a name the target reads: the
   target's operands first, into hidden names, as CPython evaluates them, whatever the forms below
   make of the statement. *)
and check_aug_assign fs loc (target : A.expr) op (value : A.expr) =
  let names = bound_by [ target; value ] in
  if not (mentions names target) then check_aug_assign_ fs loc target op value
  else begin
    let st d = { A.s = d; sloc = loc } in
    let pre = ref [] in
    let hold name (e : A.expr) =
      match e.desc with
      | A.Constant _ -> e
      | _ -> pre := a_assign name e loc :: !pre; a_name name e.loc in
    match target.desc with
    | A.Name n ->
      let h = Hidden.aug_object target.loc in
      List.concat_map (check_stmt fs)
        [ a_assign h (a_name n target.loc) loc; st (A.AugAssign (a_name h target.loc, op, value)); a_assign n (a_name h target.loc) loc ]
    | A.Attribute (b, f) ->
      let b = hold (Hidden.aug_object b.loc) b in
      List.concat_map (check_stmt fs) (List.rev !pre @ [ st (A.AugAssign ({ target with desc = A.Attribute (b, f) }, op, value)) ])
    | A.Subscript (_, { desc = A.Slice _; loc = l }) ->
      error l "an augmented assignment to a slice whose bounds an assignment expression (:=) of the statement binds is not supported yet"
    | A.Subscript (b, i) ->
      let b = hold (Hidden.aug_object b.loc) b in
      let i = hold (Hidden.aug_index i.loc) i in
      List.concat_map (check_stmt fs) (List.rev !pre @ [ st (A.AugAssign ({ target with desc = A.Subscript (b, i) }, op, value)) ])
    | _ -> check_aug_assign_ fs loc target op value
  end

(* A list, a set, a dict or a bytearray read out of a union, an Optional or an Any it was narrowed
   from, by a name or by a field *)
and narrowed_container fs (target : A.expr) =
  (match target.desc with A.Name n -> lookup_local fs n <> None | _ -> true)
  && (let t = check_expr_ fs target in
      match t.ty, t.e with
      | (TList _ | TSet _ | TDict _ | TByteArray), (UnionGet _ | NotNone _ | Call (Builtin { bk = AnyGet _; _ }, _, _)) -> true
      | _ -> false)

and check_aug_assign_ fs loc (target : A.expr) op (value : A.expr) =
  let target = Option.value (class_attr_target fs target) ~default:target in
  no_const_target fs loc target;
  match enum_member_set fs loc target (inplace_call loc op target value) with
  | Some raised -> raised
  | None ->
  match dyn_class_target fs target with
  | Some var ->
    let v = as_bound (check_any fs value) in
    let cur = mk (Local var) TAny loc in
    let r = dyn ("i" ^ dyn_binop op) TAny loc [ cur; v ] in
    [ mk_stmt (Assign (var, r)) loc ]
  | None ->
  let one s = [ mk_stmt s loc ] in
  match target.desc with
  | (A.Attribute _ | A.Subscript _)
    when (match target.desc with
        | A.Subscript (b, { desc = A.Slice _; _ }) -> Dunders.find (check_expr fs b).ty "__getitem__" <> None
        | A.Subscript (b, _) when Dunders.find (check_expr fs b).ty "__getitem__" <> None -> true
        (* an Any of dynamic code: known when it runs whether += changes it in place (a list's) *)
        | A.Attribute _ when dynamic_now () -> (check_expr_ fs target).ty = TAny
        | A.Subscript (b, { desc = d; _ }) when dynamic_now () && (match d with A.Slice _ -> false | _ -> true)
                                               && ((check_expr_ fs b).ty = TAny || (check_expr_ fs target).ty = TAny) -> true
        | _ -> let t = (check_expr fs target).ty in Dunders.check_iop_below loc t op; Dunders.aug t op) -> aug_by_item fs loc target op value
  | A.Name _ | A.Attribute _ when narrowed_container fs target ->
    (* changed in place, then stored where it was, as CPython does: h = x, h op= v, x = h *)
    let h = Hidden.aug_object target.loc in
    let st d = { A.s = d; sloc = loc } in
    List.concat_map (check_stmt fs)
      [ a_assign h target loc; st (A.AugAssign (a_name h target.loc, op, value)); st (A.Assign ([ target ], a_name h target.loc)) ]
  | _ ->
  (* xs += [x]: the display is a list of xs's type *)
  let expected =
    if op <> A.Add || dynamic_now () || not (list_display value) then None
    else
      let t = match target.desc with
        | A.Name n -> Option.map (fun (v : var) -> v.vty) (lookup_local fs n)
        | A.Attribute _ | A.Subscript _ -> Some (check_expr_ fs target).ty
        | _ -> None in
      (match t with Some (TList _) -> t | _ -> None) in
  let v = as_bound (check_expr fs ?expected value) in
  (* xs += o where o's class has the reflected method (__radd__), which CPython asks before a list
     extends itself: xs = xs + o *)
  let reflected (t : expr) = has_reflected t v op in
  let combine (t : expr) =
    (* a fixed-width float target would store a plain float; an integer one keeps its type *)
    (match t.ty with
     | TFixed k when fixed_is_float k ->
       error loc "this would store a plain %s in %s: assign %s(...) of the result"
         (ty_name (widened k)) (fixed_name k) (fixed_name k)
     | _ -> ());
    let flag = match (op, t.ty) with (A.BitOr | A.BitAnd | A.BitXor), TEnum en -> is_flag en | _ -> false in
    (* x |= F.A of a Flag value combines Flag values, as x | F.A does *)
    let r = if flag then flag_binop loc op t v else check_binop fs loc op t v in
    if not (equal_ty r.ty t.ty) then
      error loc "this would change the type of the target from %s to %s" (ty_name t.ty) (ty_name r.ty);
    match r.e with
    | Arith (_, _, v') -> v'
    | Operator (_, _, _, _, v') -> v'
    | Call ((Method _ | Super _), _, _) -> error loc "this augmented assignment through a class's method is not supported yet: write x = x %s ..." (Dunders.op_text op)
    | _ -> v
  in
  match target.desc with
  | (A.Attribute _ | A.Subscript (_, { desc = A.Constant _ | A.Name _ | A.BinOp _ | A.UnaryOp _ | A.Attribute _ | A.Subscript _ | A.Call _; _ }))
    when (match v.ty with TClass _ -> reflected (check_expr_ fs target) | _ -> false) -> aug_by_item fs loc target op value
  | A.Name n when dynamic_now () && (match lookup_local fs n with Some var -> var.vty = TAny | None -> false) ->
    (* x += v of an Any: x = x op v, a list, a set or a dict changed in place as CPython's *)
    let var = Option.get (lookup_local fs n) in
    if List.mem n fs.nonlocals then box fs loc var;
    let t = local_expr fs var target.loc in
    let r = dyn ("i" ^ dyn_binop op) TAny loc [ t; v ] in
    one (Assign (var, r))
  | A.Subscript (b, k) when dynamic_now () && (check_expr_ fs b).ty = TAny ->
    (* v[a:b] += x of an Any: v[a:b] = v[a:b] op x, each part evaluated once (its other targets: aug_by_item) *)
    let b, first = once fs value b in
    let k, second = match k.desc with
      | A.Slice (lo, hi, st) ->
        let part = function
          | None -> (None, [])
          | Some e -> let e, s = once fs value e in (Some e, s) in
        let lo, s1 = part lo in
        let hi, s2 = part hi in
        let st, s3 = part st in
        ({ k with desc = A.Slice (lo, hi, st) }, s1 @ s2 @ s3)
      | _ -> once fs value k in
    let target = { target with desc = A.Subscript (b, k) } in
    let assign = check_stmt fs { A.s = A.Assign ([ target ], inplace_call loc op target value); sloc = loc } in
    first @ second @ assign
  | A.Name n ->
    let var = match lookup_local fs n with Some v -> v | None -> error loc "%s is used before it is assigned" n in
    if List.mem n fs.nonlocals then box fs loc var;
    let t = local_expr fs var target.loc in
    Dunders.check_iop_below loc t.ty op;
    if Dunders.iop t.ty op <> None then
      let _, x = assign_var fs loc n (Option.get (dunder_iop fs loc t op v)) in
      one (Assign (var, x))
    else if Dunders.aug t.ty op || reflected t then
      let _, x = assign_var fs loc n (check_binop fs loc op t v) in
      one (Assign (var, x))
    else
    let v' = combine t in
    (match t.e with
     | Call (Builtin { bk = AnyGet _; _ }, _, _) ->
       (* an Any narrowed by isinstance: var = var op v, boxed again *)
       let _, x = assign_var fs loc n (check_binop fs loc op t v) in
       one (Assign (var, x))
     | UnionGet _ ->
       (* a local narrowed to one member of its union: var = var op v, stored as that member *)
       let _, x = assign_var fs loc n (check_binop fs loc op t v) in
       one (Assign (var, x))
     | _ -> one (AugLocal (var, op, v')))
  | A.Attribute (b, f) when (match (check_expr_ fs b).ty with TClass c -> has_class_value c f | _ -> false) ->
    (* o.x += v reads the class's x where o has none, and gives o one *)
    let t = check_expr_ fs target in
    (match b.desc, t.ty with
     | A.Name _, (TList _ | TDict _ | TSet _ | TByteArray | TArray _ | TAny) ->
       error loc "an augmented assignment to %s, a %s of the class that an object is given one of too, is not supported yet: write o.%s = o.%s + ... for a new one" f (ty_name t.ty) f f
     | A.Name _, _ -> assign_field fs loc target f (A.mk (A.BinOp (target, op, value)) loc)
     | _ -> error loc "an augmented assignment to %s, an attribute of the class too, is supported on a name yet: name the object first" f)
  | A.Attribute (_, f) -> (
    let t = check_expr_ fs target in
    match t.e with
    | NotNone _ | UnionGet _ ->
      (* a field (of a local or self, read once either way) narrowed to a member: obj.f =
         obj.f op v, which narrows it to the result's member *)
      assign_field fs loc target f (A.mk (A.BinOp (target, op, value)) loc)
    | NarrowedAs _ | Call (Builtin { bk = AnyGet _; _ }, _, _) ->
      error loc "an augmented assignment to a narrowed field is not supported yet"
    | _ ->
    fs.narrowed <- drop_field f fs.narrowed;
    match t.e with
    | Field (_, c, _) when is_namedtuple c && dynamic_now () -> assign_field fs loc target f (A.mk (A.BinOp (target, op, value)) loc)
    | Field (obj, c, fld) ->
      if c.frozen then error loc "%s is frozen" c.cname;
      (* (a field of a generic class, on an instance: of the type it has there) *)
      let fty = member_ty c fld.fty in
      let fld = if equal_ty fty fld.fty then fld else { fld with fty } in
      one (AugField (obj, c, fld, op, combine t))
    | Call (Method m, [ obj ], _) when is_property m && property_setter m <> None ->
      (* a property with a setter: obj.f = obj.f op v, obj evaluated once and first, as
         CPython does (its getter, then v, then its setter) *)
      (match t.ty with
       | TInt | TFloat | TBool | TStr -> ()
       | TFixed _ when m.mhost = None -> ()
       | t when Dunders.aug t op -> ()
       | ty -> error loc "an augmented assignment to a %sproperty holding a %s is not supported yet" (if m.mhost <> None then "host " else "") (ty_name ty));
      let b = match target.desc with A.Attribute (b, _) -> b | _ -> assert false in
      (match obj.e with
       | Local _ | Self -> assign_field fs loc target f (A.mk (A.BinOp (target, op, value)) loc)
       | _ ->
         let tmp = Hidden.prop_object target.loc in
         let target' = A.mk (A.Attribute (a_name tmp b.loc, f)) target.loc in
         let held = check_stmt fs (a_assign tmp b loc) in
         held @ assign_field fs loc target' f (A.mk (A.BinOp (target', op, value)) loc))
    | Call (Method m, [ obj ], _) when is_property m ->
      error loc "%s is a read-only property of %s: it cannot be assigned (CPython: AttributeError: %s)" m.mname (property_owner m) (no_setter_text m obj)
    | _ when Cdata_check.is_place t -> cdata_aug_assign fs loc target op value
    | _ -> error loc "unsupported target")
  | A.Subscript _ -> (
    let t = check_expr_ fs target in
    match t.e with
    | Index ({ ty = TTupleOf _; _ }, _) -> error loc "a tuple cannot be changed"
    | Index ({ ty = TBytes; _ }, _) -> error loc "a bytes cannot be changed (CPython: TypeError); a bytearray can"
    | Index (l, i) -> one (AugIndex (l, i, op, combine t))
    | _ when Cdata_check.is_place t -> cdata_aug_assign fs loc target op value
    | _ -> error loc "unsupported target")
  | _ -> error loc "unsupported target"

(* o[k] op= v where o's class has a __getitem__, and o.f op= v and o[k] op= v where the item's
   class has the operator's method: o and k evaluated once, first; the item into a local, changed
   in place where its type is (a list's +=, an __iadd__); then stored where it was. *)
and aug_by_item fs loc (target : A.expr) op (value : A.expr) =
  (* what [value] may assign another object to while it runs is held: anything but a constant, and
     a local that only this function's statements assign (kept as it is, for its narrowing) *)
  let kept (e : A.expr) =
    Dunders.is_constant e
    || (match e.desc with
        | A.Name "self" when fs.self_cls <> None && lookup_local fs "self" = None -> true
        | A.Name n -> (
          (not (Dunders.assigns_name value))
          && match lookup_local fs n with
          | Some v -> v.vglobal = None && not (Hashtbl.mem fs.cells v.vname) && not (List.mem n fs.nonlocals)
          | None -> false)
        | _ -> false) in
  let once name (e : A.expr) = if kept e then ([], e) else (check_stmt fs (a_assign name e loc), a_name name e.loc) in
  let pre, target = match target.desc with
    | A.Subscript (b, k) ->
      let pre_b, b = once (Hidden.prop_object b.loc) b in
      let pre_k, k = once (Hidden.item_key k.loc) k in
      (pre_b @ pre_k, { target with desc = A.Subscript (b, k) })
    | A.Attribute (b, f) ->
      let pre, b = once (Hidden.prop_object b.loc) b in
      (pre, { target with desc = A.Attribute (b, f) })
    | _ -> ([], target) in
  let item = Hidden.aug_item target.loc in
  let get = check_stmt fs (a_assign item target loc) in
  let change = check_stmt fs { A.s = A.AugAssign (a_name item target.loc, op, value); sloc = loc } in
  let set = check_stmt fs { A.s = A.Assign ([ target ], a_name item target.loc); sloc = loc } in
  pre @ get @ change @ set

(* p[i] op= v of a cdata: p[i] = p[i] op v, p and i each evaluated once, first (a variable is held
   too where v is more than a name or a constant, which could assign it) *)
and cdata_aug_assign fs loc (target : A.expr) op (value : A.expr) =
  let held name (e : A.expr) =
    match e.desc with
    | A.Constant _ -> (e, [])
    | (A.Name _ | A.Subscript ({ desc = A.Name _; _ }, { desc = A.Name _ | A.Constant _; _ }))
      when (match value.desc with A.Name _ | A.Constant _ -> true | _ -> false) -> (e, [])   (* (p[i].x += v: no cdata of p[i]) *)
    | _ -> let s = check_stmt fs (a_assign name e loc) in (a_name name e.loc, s) in
  let target, stmts = match target.desc with
    | A.Subscript (b, i) ->
      let b, s = held (Hidden.prop_object target.loc) b in
      let i, s' = held (Hidden.prop_value target.loc) i in
      ({ target with desc = A.Subscript (b, i) }, s @ s')
    | A.Attribute (b, f) ->
      let b, s = held (Hidden.prop_object target.loc) b in
      ({ target with desc = A.Attribute (b, f) }, s)
    | _ -> (target, []) in
  stmts @ check_assign fs loc target (A.mk (A.BinOp (target, op, value)) loc)

(* An if statement: each branch sees what the condition narrows *)
and check_if fs loc (test : A.expr) (body : A.stmt list) (orelse : A.stmt list) =
  match static_test fs test with
  | Some b -> check_block fs (if b then body else orelse)
  | None ->
  let one s = [ mk_stmt s loc ] in
  let c = check_cond fs test in
  let then_n, else_n = narrowings fs c in
  let then_n = match List.find_opt (fun (e, _) -> e == test) !match_narrowing with Some (_, n) -> with_subjects fs n @ then_n | None -> then_n in
  let saved = fs.narrowed in
  fs.narrowed <- then_n @ saved;
  (* the else branch does not run after the body: it starts from the count of code run before
     (Narrow.code_ran), and after the if the count is the larger of the branches that run on *)
  let ran = !code_ran in
  let b = check_block fs body in
  let then_ran = !code_ran in
  code_ran := ran;
  let then_end = fs.narrowed in
  fs.narrowed <- else_n @ saved;
  let o = check_block fs orelse in
  let else_end = fs.narrowed in
  let else_ran = !code_ran in
  code_ran := (match (exits ~is_exit:(is_sys_exit fs) body, exits ~is_exit:(is_sys_exit fs) orelse) with
      | true, false -> else_ran
      | false, true -> then_ran
      | _ -> max then_ran else_ran);
  (* after `if x is None: return`, what the other branch narrows holds on *)
  let kept =
    match (exits ~is_exit:(is_sys_exit fs) body, exits ~is_exit:(is_sys_exit fs) orelse) with
    | true, false -> kill_assigned fs (else_n @ saved) orelse
    | false, true -> kill_assigned fs (then_n @ saved) body
    | _ -> kill_assigned fs saved (body @ orelse) in
  (* and what every branch that runs on ends with: after `if self.kids is None: self.kids = []`,
     the field holds a list on both ways *)
  let ends = (if exits ~is_exit:(is_sys_exit fs) body then [] else [ then_end ]) @ (if exits ~is_exit:(is_sys_exit fs) orelse then [] else [ else_end ]) in
  fs.narrowed <- add_missing kept (meet ends);
  one (If (c, b, o))

(* for ... else, while ... else: the else block runs when the loop ends without a break.
   Without a break of the loop's own, it is the statements after the loop; with one, a hidden
   flag the breaks set:
     broke = False
     for t in it:  ...  broke = True; break  ...
     if not broke: <else block>
   (a break of a nested loop is that loop's; one in a nested loop's else block is this one's) *)
and loop_else fs loc (body : A.stmt list) (orelse : A.stmt list) (make : A.stmt list -> A.stmt_desc) =
  let flag = Hidden.broke loc in
  let found = ref false in
  let rec block (b : A.stmt list) = List.concat_map stmt b
  and stmt (s : A.stmt) =
    let re d = [ { s with s = d } ] in
    match s.s with
    | A.Break ->
      found := true;
      [ { s with s = A.Assign ([ a_name flag s.sloc ], A.mk (A.Constant (A.Bool true)) s.sloc) }; s ]
    | A.If (c, b, o) -> re (A.If (c, block b, block o))
    | A.With (items, b) -> re (A.With (items, block b))
    | A.Try (b, hs, o, f) -> re (A.Try (block b, List.map (fun (h : A.handler) -> { h with hbody = block h.hbody }) hs, block o, block f))
    | A.Match (x, cases) -> re (A.Match (x, List.map (fun (c : A.match_case) -> { c with mbody = block c.mbody }) cases))
    | A.For (t, it, b, o) -> re (A.For (t, it, b, block o))
    | A.While (c, b, o) -> re (A.While (c, b, block o))
    | _ -> [ s ] in
  let body' = block body in
  let loop = { A.s = make body'; sloc = loc } in
  if not !found then List.concat_map (check_stmt fs) (loop :: orelse)
  else begin
    Hashtbl.replace fs.local_names flag ();
    let init = { A.s = A.Assign ([ a_name flag loc ], A.mk (A.Constant (A.Bool false)) loc); sloc = loc } in
    let after = { A.s = A.If (A.mk (A.UnaryOp (A.Not, a_name flag loc)) loc, orelse, []); sloc = loc } in
    List.concat_map (check_stmt fs) [ init; loop; after ]
  end

(* A while loop *)
and check_while fs loc (test : A.expr) (body : A.stmt list) (orelse : A.stmt list) =
  let one s = [ mk_stmt s loc ] in
  if orelse <> [] then error loc "while ... else is not supported yet";
  (* the condition and the body run again after the body: no narrowing the body may undo (nor
     a Literal field's, which a call in the body could) *)
  let start, counted = enter_loop (kill_assigned fs fs.narrowed body) in
  fs.narrowed <- start;
  (* the test runs again after any pass: anything may have run before it (Narrow.frames) *)
  bump ();
  counted ();
  let brk = ref !code_ran and cont = ref !code_ran in
  let c, b = within (FLoop { brk; cont }) (fun () ->
      (* (what was told of its fields is of the first test's alone) *)
      List.iter (fun n -> match lookup_local fs n with
          | Some v -> fs.narrowed <- List.filter (fun (id, _) -> id >= 0 || key_root id <> v.vid) fs.narrowed
          | None -> ()) (W.walrus_in test);
      let before = fs.narrowed in
      let c = check_cond fs test in
      (* `while (node := node.next) is not None`: what narrowed node before the loop holds before
         the next test too only where this one gives it (the body does not assign node, or
         [start] would not have it) *)
      let holds = fst (narrowings fs c) in
      let lost = List.filter (fun vid -> match List.assoc_opt vid before with
          | Some t -> (match List.assoc_opt vid holds with Some u -> not (equal_ty t u) | None -> true)
          | None -> false) (walrus_ids c) in
      let c = if lost = [] then c else (fs.narrowed <- drop_vars lost before; forget_met [ test ]; check_cond fs test) in
      let saved = fs.narrowed in
      fs.narrowed <- fst (narrowings fs c) @ saved;
      fs.loops <- fs.loops + 1;
      let b = check_block fs body in
      fs.loops <- fs.loops - 1;
      fs.narrowed <- kill_assigned fs saved body;
      (c, b)) in
  join [ !brk; !cont ];
  (* under a host that drives the program collect_for() gives False each time *)
  if exists_expr (fun x -> match x.e with Call (Builtin { info = { bcall = CFunc "snakehead::collect_for"; _ }; _ }, _, _) -> true | _ -> false) c then
    Syntax.Diag.warn Syntax.Diag.May_diff test.loc ~hint:"call it once a frame, or count the turns: for _ in range(100): if collect_for(us): break"
      "a loop until collect_for() is True never ends under a host that drives the program, where it does nothing and returns False";
  one (While (c, b))

(* A for loop: over a range, an Enum, a generator, a dict's view, or a value of another type *)
and check_for fs loc (target : A.expr) (iter : A.expr) (body : A.stmt list) (orelse : A.stmt list) =
  if orelse <> [] then error loc "for ... else is not supported yet";
  (* vars(o) or vars(o).items() ...: iterated at once (R6), and the body may not change a field *)
  let vars_call = match iter.desc with
    | A.Call ({ desc = A.Name "vars"; _ }, _, _) when builtin_name fs "vars" -> Some iter.loc
    | A.Call ({ desc = A.Attribute ({ desc = A.Call ({ desc = A.Name "vars"; _ }, _, _); loc = vl }, ("keys" | "values" | "items")); _ }, [], [])
      when builtin_name fs "vars" -> Some vl
    | _ -> None in
  match vars_call, iter.desc with
  | None, A.Call (({ desc = A.Name "range"; _ } as f), [ { desc = A.Starred t; _ } ], []) when builtin_name fs "range" && not (dynamic_now ()) ->
    (* the range of a tuple of ints (what k.indices(n) gives), held first *)
    let x = check_expr fs t in
    let n = match x.ty with
      | TTuple ts when List.for_all (( = ) TInt) ts && List.length ts <= 3 -> List.length ts
      | ty -> error t.loc "range(*t) takes a tuple of one to three ints here, not a %s" (ty_name ty) in
    let v = new_var (Hidden.part "range" t.loc) x.ty in
    Hashtbl.replace fs.vars v.vname v;
    let first = mk_stmt (Assign (v, x)) loc in
    let args = List.init n (fun k -> A.mk (A.Subscript (a_name v.vname t.loc, a_int k t.loc)) t.loc) in
    first :: check_for fs loc target { iter with desc = A.Call (f, args, []) } body orelse
  | _ ->
  match vars_call with
  | Some vl ->
    vars_at := Some vl;
    let stmts = Fun.protect ~finally:(fun () -> vars_at := None) (fun () -> check_for_ fs loc target iter body) in
    vars_loop_body vl stmts;
    stmts
  | None -> check_for_ fs loc target iter body

(* print(..., flush=f): the print(), then its stream flushed where f is true *)
and flushed_print fs loc f ploc args (kws : A.keyword list) =
  let flush, others = List.partition (fun (k : A.keyword) -> k.arg = Some "flush") kws in
  let value = match flush with
    | [ k ] -> k.value
    | k :: _ -> error k.kloc "print() takes flush= once"
    | [] -> assert false in
  let stderr = List.exists (fun (k : A.keyword) -> k.arg = Some "file" && (match k.value.desc with A.Attribute (_, "stderr") -> true | _ -> false)) others in
  (* (each statement made in its place: their ids are their order) *)
  let flushed () = mk_stmt (ExprStmt Builtin_facts.(call_rt (runtime ~allocates:nothing ~level:Heap (CFunc "snakehead::flush_printed")) TNone loc [ mk (Bool stderr) TBool loc ])) loc in
  let print () = mk_stmt (ExprStmt (check_expr fs (A.mk (A.Call (f, args, others)) ploc))) loc in
  match value.desc with
  | A.Constant (A.Bool false | A.None_) -> [ print () ]
  | A.Constant (A.Bool true) -> let p = print () in [ p; flushed () ]
  | _ ->
    (* evaluated with the arguments: before them, which only shows where one of them runs code *)
    if not (List.for_all a_runs_nothing (args @ List.filter_map (fun (k : A.keyword) -> if k.arg = Some "file" then None else Some k.value) others)) then
      error value.loc "print(flush=...) of a value that is not True or False is not supported yet beside an argument that runs code: assign the arguments first";
    let c = check_cond fs value in
    let v = new_var (Hidden.part "flush" value.loc) TBool in
    let c = if c.ty = TBool then c else mk (Truth c) TBool value.loc in
    let held = mk_stmt (Assign (v, c)) loc in
    let p = print () in
    let f = flushed () in
    [ held; p; mk_stmt (If (mk (Local v) TBool value.loc, [ f ], [])) loc ]

(* for x in range(a, b, k) (or reversed(range(a, b, k)), [back]) where k is computed: the count of
   the values first, then each from its place *)
and computed_range fs loc (target : A.expr) rloc ~back a b k body =
  List.iter (fun x -> ignore (int_arg fs x "range() takes ints")) [ a; b; k ];
  let at desc = A.mk desc rloc in
  let name part = at (A.Name (Hidden.part part rloc)) in
  let int n = at (A.Constant (A.Int (string_of_int n))) in
  let bin x op y = at (A.BinOp (x, op, y)) in
  let stmt s = { A.s; sloc = loc } in
  let set part x = stmt (A.Assign ([ name part ], x)) in
  let start = name "range_start" and step = name "range_step" and i = name "range_at" and n = name "range_count" in
  let positive = at (A.Compare (step, [ A.Gt ], [ int 0 ])) in
  let count = bin (bin (bin (bin (name "range_stop") A.Sub start) A.Add step) A.Sub (at (A.IfExp (positive, int 1, bin (int 0) A.Sub (int 1))))) A.FloorDiv step in
  let place = if back then bin (bin n A.Sub (int 1)) A.Sub i else i in
  let zero = at (A.Call (at (A.Name (Hidden.builtin "ValueError")), [ at (A.Constant (A.Str "range() arg 3 must not be zero")) ], [])) in
  let bounds = check_block fs [
    set "range_start" a; set "range_stop" b; set "range_step" k;
    stmt (A.If (at (A.Compare (step, [ A.Eq ], [ int 0 ])), [ stmt (A.Raise (Some zero, None)) ], [])) ] in
  bounds @
  if not !Syntax.Int_mode.bigint then begin
    (* an int of a fixed size: the count, on 64 unsigned bits (range_count), counted down; what is added to
       the place after the last value wraps, and is not read *)
    let part p = check_expr fs (name p) in
    let count = call_rt (runtime ~allocates:nothing ~level:Pure (CFunc "snakehead::range_count")) (TFixed U64) rloc [ part "range_start"; part "range_stop"; part "range_step" ] in
    let left = declare_var fs rloc (Hidden.part "range_count" rloc) (TFixed U64) in
    let counted = mk_stmt (Assign (left, count)) loc in   (* (before the loop: their ids are their order) *)
    let n = name "range_count" in
    let last = if not back then [] else
        (match (part "range_start").e with
         | Local v -> [ mk_stmt (Assign (v, call_builtin RangeLast TInt rloc [ part "range_start"; part "range_stop"; part "range_step" ])) loc ]
         | _ -> assert false) in
    let loop = check_block fs [ stmt (A.While (at (A.Compare (n, [ A.NotEq ], [ int 0 ])),
                                      { A.s = A.Assign ([ target ], start); sloc = target.loc }
                                      :: stmt (A.AugAssign (start, (if back then A.Sub else A.Add), step))
                                      :: stmt (A.AugAssign (n, A.Sub, int 1)) :: body, [])) ] in
    (counted :: last) @ loop
  end
  else check_block fs [
    set "range_count" count;
    stmt (A.For (i, at (A.Call (at (A.Name "range"), [ n ], [])),
                 { A.s = A.Assign ([ target ], bin start A.Add (bin place A.Mult step)); sloc = target.loc } :: body, [])) ]

and check_for_ fs loc (target : A.expr) (iter : A.expr) (source_body : A.stmt list) =
  (* whether range()'s step is known when compiling *)
  let known_step k = let k = check_expr fs k in const_int k <> None || (Types.const_exact k && const_value k <> None) in
  match iter.desc with
  | A.Call ({ desc = A.Name "range"; _ }, [ a; b; k ], []) when builtin_name fs "range" && not (dynamic_now ()) && not (known_step k) ->
    computed_range fs loc target iter.loc ~back:false a b k source_body
  | A.Call ({ desc = A.Name "reversed"; _ }, [ { desc = A.Call ({ desc = A.Name "range"; _ }, [ a; b; k ], []); loc = rloc } ], [])
    when builtin_name fs "reversed" && builtin_name fs "range" && not (dynamic_now ()) && not (known_step k) ->
    computed_range fs loc target rloc ~back:true a b k source_body
  | _ -> check_for_known fs loc target iter source_body

and check_for_known fs loc (target : A.expr) (iter : A.expr) (source_body : A.stmt list) =
  (* range(a, f(b)) in dynamic code: a is found to be no int after f has run, so by the range object *)
  let rec later_runs = function
    | (a : A.expr) :: rest ->
      ((match a.desc with A.Constant _ -> false | _ -> true) && List.exists (fun b -> not (a_runs_nothing b)) rest) || later_runs rest
    | [] -> false in
  let orelse = [] in
  let name, body = loop_target fs loc target source_body in
  (* the loop variable, of the element type [ty]; then the loop ([make]) of it and the body *)
  let loop ty make =
    match target.desc, (if fs.comp_state = None then lookup_local fs name else None) with
    | A.Name _, Some v when fs.comp_state = None && not (equal_ty v.vty ty) && (assignable ~target:v.vty ty || member_of_union ~target:v.vty ty) ->
      (* a variable of a wider type (`for v in ["b"]` of a `v: str | None`): assigned from a hidden one *)
      let item = Hidden.item target.loc in
      let first_line = { loc with end_line = loc.line; end_col = loc.col } in
      let var = declare_var fs target.loc item ty in
      loop_body fs loc ({ A.s = A.Assign ([ target ], A.mk (A.Name item) target.loc); sloc = first_line } :: body) (make var)
    | _ ->
    let var = declare_var fs target.loc name ty in
    loop_body fs loc body (make var) in
  (* a range whose step dynamic code computes: its object, iterated *)
  let computed_step = function
    | [ _; _; s ] -> dynamic_now () && const_int (check_expr fs s) = None
    | _ -> false in
  match iter.desc with
  | A.Call ({ desc = A.Name "range"; _ }, args, []) when builtin_name fs "range" && not (dynamic_now () && (later_runs args || computed_step args)) ->
    let start, stop, step = range_args fs iter.loc args in
    loop TInt (fun var b -> ForRange (var, start, stop, step, b))
  | A.Call ({ desc = A.Name "reversed"; _ }, [ { desc = A.Call ({ desc = A.Name "range"; _ }, args, []); loc = rloc } ], [])
    when builtin_name fs "reversed" && builtin_name fs "range" ->
    (* the range backwards: from its last value down to start, by -step *)
    let start, stop, step = range_args fs rloc args in
    let pre, start = match start.e with
      | Int _ | Const _ | Local _ -> ([], start)
      | _ ->
        (* start is read twice: once into a temporary *)
        let v = declare_var fs rloc (Hidden.start rloc) TInt in
        ([ mk_stmt (Assign (v, start)) loc ], mk (Local v) TInt rloc) in
    let first = call_builtin RangeLast TInt rloc [ start; stop; mk (Int step) TInt rloc ] in
    let past = mk (Arith (A.Sub, start, mk (Int step) TInt rloc)) TInt rloc in
    pre @ loop TInt (fun var b -> ForRange (var, first, past, Int64.neg step, b))
  | A.Call ({ desc = A.Name "iter"; _ }, [ inner ], []) when builtin_name fs "iter" ->
    (* for x in iter(xs) is for x in xs *)
    check_for fs loc target inner body orelse
  | A.Call ({ desc = A.Name "enumerate"; _ }, src :: rest, kws) when builtin_name fs "enumerate"
      && (match (rest, kws) with
          | [], [] -> true
          | [ st ], [] | [], [ { A.arg = Some "start"; value = st; _ } ] ->
            (* the count is read first: a name only where xs runs no code that could change it
               (a cell a call assigns) *)
            (match st.desc with A.Name _ -> a_runs_nothing src | _ -> a_runs_nothing st)
          | _ -> false) ->
    (* for t in enumerate(xs, start): a loop over xs itself, with a count (no iterator):
         count = start
         for counted in xs:
             t = count, counted
             count += 1
             ...
       (a start that runs code, or a name read where xs runs code, stays an iterator, which
       evaluates it after xs) *)
    let l = iter.loc in
    let start = match (rest, kws) with [ st ], _ -> st | _, [ k ] -> k.value | _ -> A.mk (A.Constant (A.Int "0")) l in
    let count = Hidden.count l and counted = Hidden.counted l in
    List.iter (fun n -> Hashtbl.replace fs.local_names n ()) [ count; counted ];
    let first_line = { loc with end_line = loc.line; end_col = loc.col } in
    let st s = { A.s; sloc = first_line } in
    let x = int_arg fs start "enumerate()'s start must be an int" in
    let var = declare_var fs l count TInt in
    let init = mk_stmt (Assign (var, x)) loc in
    let step = [ st (A.Assign ([ target ], A.mk (A.Tuple [ a_name count l; a_name counted l ]) l));
                 st (A.AugAssign (a_name count l, A.Add, A.mk (A.Constant (A.Int "1")) l)) ] in
    let saved = !comp_pairs in
    (match target.desc with A.Name n when fs.comp_state <> None -> comp_pairs := n :: saved | _ -> ());
    let loop = Fun.protect ~finally:(fun () -> comp_pairs := saved) (fun () ->
        check_for fs loc (a_name counted target.loc) src (step @ source_body) orelse) in
    init :: loop
  | _ when enum_named fs iter <> None ->
    let en = Option.get (enum_named fs iter) in
    let all = call_builtin (EnumAll en) (TList (TEnum en)) iter.loc [] in
    loop (TEnum en) (fun var b -> ForList (var, all, b))
  | A.Call ({ desc = A.Name g; _ }, args, kws) when (match global_of fs g with
      | Some (GFunc ({ generator = Some _; fast = { type_params = []; _ }; _ } as f)) -> not (implicit_func f) && func_variants fs f = [] | _ -> false) ->
    let fn = match Hashtbl.find fs.menv.globals g with GFunc f -> f | _ -> assert false in
    let xs, order = bind_args fs iter.loc fn.fsig.params args kws in
    let call = mk (Call (Func fn, xs, order)) fn.fsig.ret iter.loc in
    loop (Option.get fn.generator) (fun var b -> ForIter (var, call, b))
  | A.Call (({ desc = A.Attribute (d, (("keys" | "values" | "items") as view)); _ } as callee), [], [])
    when (match d.desc with A.Call ({ desc = A.Name "super"; _ }, [], []) -> false | _ -> true) -> (
    (* d checked once: a dict's view, or another object's method (super().items() is a
       base method's call, checked as any other below) *)
    let d' = check_expr fs d in
    match d'.ty with
    | TDict (k, v) ->
      let elt = match view with "keys" -> k | "values" -> v | _ -> TTuple [ k; v ] in
      (* the view is an iterable of the loop only (as a list type here) *)
      let it = call_builtin_ (DictView view) (TList elt) iter.loc [ d' ] [ 0 ] in
      loop elt (fun var b -> ForList (var, it, b))
    | _ -> for_iterate fs iter loop (method_call fs iter.loc callee d' view [] []))
  | A.Tuple ((_ :: _) as elts) when not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) elts) ->
    (* for x in (a, b, c): the items, checked once each, as the list [a, b, c] of the one type
       they share (or join to, as the branches of an if-expression do): the loop runs over it *)
    let xs = List.map (fun (x : A.expr) -> unwiden (check_expr fs x)) elts in
    let tys = List.map (fun (x : expr) -> x.ty) xs in
    let all_assign c = List.for_all (fun u -> assignable ~target:c u) tys in
    let t =
      match List.find_opt all_assign tys with
      (* functions of dynamic code: boxed where they are named, by which each stays the one object it is *)
      | Some (TFunc _) when dyn_boxable xs -> TAny
      | Some t -> t
      | None -> (
        (* `T` and None: a T | None *)
        let some = List.filter (fun u -> u <> TNone) tys in
        match List.find_opt (fun c -> List.for_all (fun u -> assignable ~target:c u) some) some with
        | Some c when List.mem TNone tys ->
          if is_reference c then TOptional c else union_ty iter.loc [ (iter.loc, c); (iter.loc, TNone) ]
        | _ when dyn_boxable xs -> TAny
        | _ ->
          error iter.loc
            "iterating a tuple whose items have no one type (%s): the loop variable needs one; write the items as a list of a declared type (CPython would run it)"
            (String.concat ", " (List.map ty_name tys))) in
    if t = TNone then error iter.loc "iterating a tuple of None is not supported";
    let es = List.map (fun (x : expr) -> expect_ty x.loc ~target:t x) xs in
    loop t (fun var b -> ForList (var, mk (ListLit es) (TList t) iter.loc, b))
  | _ when Cdata_check.any () && Cdata_check.is_array (check_expr fs iter).ty ->
    (* an array of C's: each item when the loop comes to it, as cffi's iterator reads them *)
    let n = Hidden.prop_object iter.loc and k = Hidden.count iter.loc in
    let l = iter.loc in
    let held = check_stmt fs (a_assign n iter loc) in
    let len = Option.get (Cdata_check.builtin l "len" (check_expr fs (a_name n l))) in
    let first_line = { loc with end_line = loc.line; end_col = loc.col } in
    let item = { A.s = A.Assign ([ target ], A.mk (A.Subscript (a_name n l, a_name k l)) l); sloc = first_line } in
    let var = declare_var fs l k TInt in
    held @ loop_body fs loc (item :: source_body) (fun b -> ForRange (var, mk (Int 0L) TInt l, len, 1L, b))
  | _ -> for_iterate fs iter loop (check_expr fs iter)

(* A loop's target: a name, or (`for a, b in ...`) a hidden loop variable unpacked at the top
   of the body. Gives the variable's name and the body. *)
and loop_target fs loc (target : A.expr) (body : A.stmt list) =
  match target.desc with
  | A.Name n -> (n, body)
  | A.Tuple _ | A.List _ ->
    (* (a nested one, `for i, (a, b) in ...`, as its assignment unpacks it) *)
    let item = Hidden.item target.loc in
    let first_line = { loc with end_line = loc.line; end_col = loc.col } in
    Hashtbl.replace fs.local_names item ();
    (item, { A.s = A.Assign ([ target ], A.mk (A.Name item) target.loc); sloc = first_line } :: body)
  | _ -> error target.loc "only a name or a tuple is supported as a loop target yet"

(* A for loop's body, and the loop [make] makes of it: the body runs again after itself, so no
   narrowing it may undo holds in it or after it. *)
and loop_body fs loc (body : A.stmt list) make =
  let start, counted = enter_loop (kill_assigned fs fs.narrowed body) in
  fs.narrowed <- start;
  let saved = fs.narrowed in
  (* each pass may follow another: anything may have run before it (Narrow.frames) *)
  bump ();
  counted ();
  let brk = ref !code_ran and cont = ref !code_ran in
  fs.loops <- fs.loops + 1;
  let b = within (FLoop { brk; cont }) (fun () -> check_block fs body) in
  join [ !brk; !cont ];
  fs.loops <- fs.loops - 1;
  fs.narrowed <- kill_assigned fs saved body;
  [ mk_stmt (make b) loc ]

(* range(stop), range(start, stop), range(start, stop, step): ints, the step a constant (a
   constant expression folded). *)
and int_arg fs (a : A.expr) message =
  let x = settle (Raises "'NoneType' object cannot be interpreted as an integer") (check_expr fs a) in
  (* (its __index__; a TypeError where it has none) *)
  let x = if dyn_any [ x ] then dyn_to a.loc ~target:TInt (dyn "builtin:index_of" TAny a.loc [ x ]) else x in
  if x.ty <> TInt then error a.loc "%s" message;
  x

and range_args fs loc (args : A.expr list) =
  let ints = List.map (fun a -> int_arg fs a "range() takes ints") args in
  match ints with
  | [ stop ] -> (mk (Int 0L) TInt loc, stop, 1L)
  | [ start; stop ] -> (start, stop, 1L)
  | [ start; stop; step ] -> (
    (* a literal, a constant, or a constant expression of 64 bits (2**62) *)
    let folded = match const_int step with
      | Some s -> Some s
      | None -> if Types.const_exact step then const_value step else None in
    match folded with
    | Some 0L -> error step.loc "range() step must not be zero"
    | Some s -> (start, stop, s)
    | None -> error step.loc "range() step must be a constant yet")
  | _ -> error loc "range() takes 1 to 3 arguments"

(* A loop over a value [it] of another type: a list, a dict's keys, a str's code points, a
   generator ([loop]: check_for's). *)
and for_iterate fs (iter : A.expr) loop (it : expr) =
  let it = enum_class_value fs (settle (Raises "'NoneType' object is not iterable") it) in
  let it = match it.ty with TSet _ -> as_seq it | _ -> it in
  match it.ty with
  | TList t -> loop t (fun var b -> ForList (var, it, b))
  | TTupleOf t -> loop t (fun var b -> ForList (var, as_seq it, b))
  | TDict (k, _) -> loop k (fun var b -> ForList (var, it, b))   (* a dict iterates its keys *)
  | TDictView (w, k, v) -> loop (dview_elt w k v) (fun var b -> ForList (var, it, b))   (* live: the dict's iterator *)
  | TBytes | TByteArray -> loop TInt (fun var b -> ForList (var, it, b))   (* each byte as an int *)
  | TArray t -> loop t (fun var b -> ForList (var, it, b))
  | TStr ->   (* each code point as a str *)
    let chars = call_rt_ (method_fact ~allocates:(Some "allocates a list") ~writes:false ~fails:false "chars") (TList TStr) iter.loc [ it ] [ 0 ] in
    loop TStr (fun var b -> ForList (var, chars, b))
  | TSet _ | TFrozenSet _ -> error iter.loc "a set is iterated through sorted(s): its own order is CPython's hash order"
  | TEnum en when is_flag en ->
    (* a Flag value: its members of one bit, in definition order, as CPython iterates it *)
    let ms = call_rt (runtime ~allocates:(Some "allocates a list") ~escape:ArgsPrinted (CFunc "enum_value_members_")) (TList it.ty) iter.loc [ it ] in
    loop it.ty (fun var b -> ForList (var, ms, b))
  | TAny | TClass _ when it.ty = TAny && dynamic_now () || dyn_boxable [ it ] ->
    (* walked one value at a time (a generator resumed for each), not closed when the loop is
       left: what holds it lets go of it *)
    let xs = call_builtin (IterOp "borrow") (TIter TAny) iter.loc [ dyn "iter" (TIter TAny) iter.loc [ it ] ] in
    loop TAny (fun var b -> ForIter (var, xs, b))
  | TAny -> any_use iter.loc "iterating it"
  | TIter t | TGen (t, _, _) -> loop t (fun var b -> ForIter (var, it, b))   (* a generator value, or a generator method's *)
  | TClass _ when Dunders.host_container it.ty <> None ->
    (* a host container: `for k in 0, 1, ...: if not k < len(o): break; x = o.at(k); body`, the length
       read again at each step, as CPython walks a class by its __getitem__ *)
    let l = iter.loc in
    let _, len, at = Option.get (Dunders.host_container it.ty) in
    let held = declare_var fs l (Hidden.host_container l) it.ty and k = declare_var fs l (Hidden.host_index l) TInt in
    Hashtbl.replace fs.local_names held.vname (); Hashtbl.replace fs.local_names k.vname ();
    let hold = mk_stmt (Assign (held, it)) l in
    let o = mk (Local held) it.ty l and i = mk (Local k) TInt l in
    let stop = mk (Not (mk (Compare (A.Lt, i, mk (Call (Method len, [ o ], [ 0 ])) TInt l)) TBool l)) TBool l in
    let left = mk_stmt (If (stop, [ mk_stmt Break l ], [])) l in
    let id = fresh_id () in   (* (before the body's: ids go up in the order statements run) *)
    Hashtbl.replace pctx.stmt_ids id l;
    let loops = loop at.msig.ret (fun var b ->
        let item = { (mk_stmt (Assign (var, mk (Call (Method at, [ o; i ], [ 0; 1 ])) at.msig.ret l)) l) with id } in
        ForRange (k, mk (Int 0L) TInt l, mk (Int (Syntax.Int_mode.max_value ())) TInt l, 1L, left :: item :: b)) in
    hold :: loops
  | TClass c when Dunders.find it.ty "__iter__" <> None -> for_iterate fs iter loop (dunder_iter fs iter.loc it c)
  | t -> error iter.loc "iterating a %s is not supported yet" (ty_name t)

(* return, of what the function gives (a generator's return type, an async def's result) *)
and hinted_ret fs = match fs.body_ast with st :: _ -> Hashtbl.mem hinted_rets (!cur_mod, st.sloc) | [] -> false
and check_return fs loc (v : A.expr option) =
  match (v, fctx.meth) with
  | Some { desc = A.Name "NotImplemented"; _ }, Some m
    when (not (dynamic_now ())) && fs.outer = None && builtin_name fs "NotImplemented" && Dunders.declined_text m.mname <> None ->
    operator_declined fs loc m (Option.get (Dunders.declined_text m.mname))
  | _ ->
  let one s = [ mk_stmt s loc ] in
  if fs.in_finally <> None then error loc "return inside finally is not allowed (it would swallow the exception in flight; PEP 765)";
  (* what return gives: in a generator its return type, in an async def its result *)
  into (hinted_ret fs) @@ fun () ->
  let target = match fs.ret with
    | TVar n when mixed_now () && (match Hashtbl.find_opt Implicit.placeholders n with
        | Some (Implicit.PRet { binding = Some TAny; _ }) -> true | _ -> false) -> TAny   (* (an Any whatever this one gives) *)
    | _ when fs.gen_elt = None -> fs.ret
    | TGen (_, _, r) -> r
    | TCoro t -> t
    | _ -> TNone in
  let x =
    match v with
    | None when !Implicit.active && Implicit.is_placeholder target -> ignore (expect_ty loc ~target (mk None_ TNone loc)); None
    | None when target = TAny && dynamic_now () -> Some (to_any loc (mk None_ TNone loc))
    | None -> if target <> TNone then error loc "return without a value in a function returning %s" (ty_name target); None
    | Some { desc = A.Constant A.None_; _ } when target = TNone -> None
    | Some v when (match fs.ret with TIter _ -> fs.gen_elt <> None | _ -> false) ->
      error v.loc "return with a value in a generator annotated Iterator[T]: annotate it Generator[Y, S, R]"
    | Some v ->
      let x = check_expr fs ~expected:target v in
      (* __float__ of dynamic code: an int is float()'s TypeError, not converted as elsewhere *)
      let x = match fctx.meth with
        | Some { mname = "__float__"; _ } when dynamic_now () && fs.outer = None && target = TFloat && x.ty <> TFloat ->
          dyn "builtin:float_result" TAny v.loc [ check_expr fs (A.mk (A.Name "self") v.loc); x ]
        | _ -> x in
      (* Snakehead types getattr(x, "a") by the attribute; mypy types it Any, and --strict's
         warn_return_any rejects returning it where the result is not Any *)
      if target <> TAny && mypy_reads_as_any v then
        error v.loc "returning getattr()'s result directly: mypy --strict reads it as Any (warn_return_any); assign it to an annotated variable first";
      let x = expect_ty v.loc ~target x in
      Some (match fctx.meth with
          | Some { mname = "__eq__" | "__ne__"; _ } when fs.outer = None -> Dunders.answer x
          | _ -> x)
  in
  one (Return x)

(* raise E or raise E(...) *)
and check_raise fs loc (e : A.expr) (cause : A.expr option) =
  let one s = [ mk_stmt s loc ] in
  (* an exception class raised (or given as the cause) is called with no arguments *)
  let made (e : A.expr) =
    match e.desc with
    | A.Name n -> (
      match Hashtbl.find_opt fs.menv.globals n with
      | Some (GClass c) when lookup_local fs n = None -> check_expr fs { e with desc = A.Call (e, [], []) }
      | _ -> check_expr fs e)
    | _ -> check_expr fs e
  in
  let x = made e in
  (* raise X from Y: X, then Y, evaluated; Y (an exception or None) becomes X's __cause__ and
     __suppress_context__ is set (snakehead::with_cause gives X back) *)
  let x = match cause with
    | None -> x
    | Some ce ->
      let y = made ce in
      (match y.ty with
       | TNone -> ()
       | TClass k | TOptional (TClass k) when subclass k (base_exception fs.menv) -> ()
       | t -> error ce.loc "exception causes must derive from BaseException (not %s)" (ty_name t));
      (* it gives X back: every argument escapes *)
      call_rt (runtime ~allocates:nothing ~level:Heap ~writes:true ~escape:ArgsPassed (CFunc "snakehead::with_cause"))
        x.ty loc [ x; y ] in
  match x.ty with
  | TClass c when subclass c (base_exception fs.menv) ->
    (* SystemExit ends the program with its code, KeyboardInterrupt as interrupted (the runtime's
       run_main; SPEC.md 4.2, 4.6) *)
    ignore c;
    one (Raise (Some x, None))
  | _ -> error e.loc "raise needs an exception"

(* An assignment to the name an earlier `except ... as` clause deleted, outside a clause that binds it
   again: CPython runs it, mypy rejects it (the variable is deleted after the clause), so does
   Snakehead (a name unbound by an except clause is found in fs.unbound). *)
and deleted_assign fs (st : A.stmt) =
  let rec target (t : A.expr) =
    match t.desc with
    | A.Name n when List.mem n fs.unbound ->
      error t.loc "Assignment to variable \"%s\" outside except: block (the except clause deleted it at its end, as CPython does; use another name in the clause)" n
    | A.Tuple xs | A.List xs -> List.iter target xs
    | A.Starred x -> target x
    | _ -> () in
  match st.s with
  | A.Assign (ts, _) -> List.iter target ts
  | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> target t
  | _ -> ()

(* try, its handlers (of any exception classes, a tuple of them, or a bare except), else and finally *)
and check_try fs loc (body : A.stmt list) (handlers : A.handler list) (orelse : A.stmt list) (final : A.stmt list) =
  let one s = [ mk_stmt s loc ] in
  let start = fs.narrowed in
  (* the count (Narrow.frames): what leaves the body reaches the handlers and the finally;
     what leaves a handler or the else reaches the finally *)
  let start_ran = !code_ran in
  let exc = ref start_ran and fin = ref start_ran in
  let b = within (FTry { exc; fin }) (fun () -> check_block fs body) in
  let body_ran = !code_ran in
  let handler_ran = List.fold_left max start_ran [ !exc; body_ran ] in
  let fin2 = ref start_ran in
  let ends_ran = ref [] in
  let body_end = fs.narrowed in
  (* a handler may start anywhere in the body: nothing the body may undo holds in it *)
  let handler_start = kill_assigned fs start body in
  let handler_ends = ref [] in
  let hs =
    List.map (fun (h : A.handler) ->
        (* an exception class by name: a built-in one (any of CPython's hierarchy) or the program's *)
        let one (x : A.expr) =
          match x.desc with
          | A.Name n -> (
            match global_of fs n with
            | Some (GClass c) when subclass c (base_exception fs.menv) -> c
            | None when lookup_local fs n = None && Hashtbl.mem fs.local_names n ->
              error x.loc "local variable %s is used before it is assigned" n   (* CPython: UnboundLocalError *)
            | _ -> error x.loc "except needs an exception class (a class derived from BaseException)")
          | _ -> error x.loc "except needs an exception class, or a tuple of them, by name" in
        let classes =
          match h.htype with
          | None -> [ base_exception fs.menv ]   (* a bare except: every exception *)
          | Some { desc = A.Tuple []; loc } -> error loc "except () catches nothing: name the exception classes"
          | Some { desc = A.Tuple xs; _ } -> List.map one xs
          | Some x -> [ one x ] in
        let cls = List.fold_left common_base (List.hd classes) (List.tl classes) in
        (* the function's own local of that name (a parameter, an earlier local, an enclosing
           clause's `as` name): unbound after this clause, as CPython deletes the name *)
        let at_top = match !top_scope with Some t -> t == fs | None -> false in
        (* CPython binds and then deletes the module's (the enclosing function's) variable, which every
           reader of it sees; mypy rejects each such read *)
        (match h.hname with
         | Some n when List.mem n fs.nonlocals ->
           error h.hloc "`as %s` of a name declared nonlocal is not supported (CPython deletes the enclosing function's variable at the clause's end): use another name in the clause" n
         | Some n when (not at_top) && (match Hashtbl.find_opt fs.vars n with Some v -> v.vglobal <> None | None -> false) ->
           error h.hloc "`as %s` of a name declared global is not supported (CPython deletes the module variable at the clause's end): use another name in the clause" n
         | _ -> ());
        (* (a closure of an enclosing clause keeps that clause's exception, in a cell of its own) *)
        (match h.hname with
         | Some n -> (match List.assoc_opt n fs.scoped with
             | Some { vforward = Some flag; _ } when flag <> "" ->
               error h.hloc "`as %s` rebinds the name of the enclosing except clause, which a function made in that clause reads: not supported yet: use another name in this clause" n
             | _ -> ())
         | None -> ());
        let unbind = match h.hname with
          | Some n -> (
            match List.assoc_opt n fs.scoped, Hashtbl.find_opt fs.vars n with
            | Some _, Some v when dynamic_now () && v.vty = TAny -> Some v   (* the local, below *)
            | Some v, _ -> Some v
            | None, _ -> (match Hashtbl.find_opt fs.vars n with Some v when v.vglobal = None || at_top -> Some v | _ -> None))
          | None -> None in
        (* dynamic code: the local of that name holds the exception from this clause's start, for the
           closures that read it. A clause inside this one with the same name rebinds and unbinds
           it: what follows that clause reads the local (all of this clause does where that one is
           in a loop, or where a nested function assigns the name) *)
        let rebinds body = match h.hname with Some n -> Hashtbl.mem (W.handler_names body) n | None -> false in
        let renamed = match unbind with
          | Some v when dynamic_now () && v.vty = TAny -> Some v
          | _ -> None in
        let rec in_loop (s : A.stmt) = match s.s with
          | A.For _ | A.While _ -> rebinds [ s ]
          | _ -> List.exists (List.exists in_loop) (W.blocks s) in
        let var, saved = (match h.hname with
          | Some n ->
            let v = new_var n (TClass cls) in
            (* a nested function of this clause writes it with `nonlocal`: a cell from the
               handler's start, so that a read before that def in source order is checked too
               *)
            if List.mem n (W.nested_nonlocals h.hbody) then v.boxed <- true;
            (* the local of that name is assigned in the clause (below): the clause's own needs another C++ name *)
            if dynamic_now () && unbind <> None then v.cname_ <- Hidden.scoped_cpp n h.hloc;
            let saved = fs.scoped in
            if renamed = None || not (List.exists in_loop h.hbody || List.mem n (W.nested_nonlocals fs.body_ast)
                                     || (at_top && List.mem n (W.rebound_globals !W.module_body))) then fs.scoped <- (n, v) :: fs.scoped;
            (Some v, saved)
          | None -> (None, fs.scoped)) in
        fs.handler <- var :: fs.handler;
        fs.narrowed <- handler_start;
        code_ran := handler_ran;
        let body = within (FTry { exc = ref 0; fin = fin2 }) (fun () -> check_block fs h.hbody) in
        let body = match (renamed, var) with
          | Some local, Some v -> mk_stmt (Assign (local, to_any h.hloc (mk (Local v) v.vty h.hloc))) h.hloc :: body
          | _ -> body in
        (* a closure in the clause reads the name (clause_name_read): its flag is set while the
           clause runs, and cleared however it is left, as CPython deletes the name *)
        let body = match var with
          | Some { vforward = Some fname; _ } when fname <> "" -> (
            match lookup_local fs fname with
            | Some flag ->
              let set b = mk_stmt (Assign (flag, mk (Bool b) TBool h.hloc)) h.hloc in
              [ set true; mk_stmt (Try (body, [], [], [ set false ])) h.hloc ]
            | None -> body)
          | _ -> body in
        (* dynamic code's local of that name holds "unbound" once the clause ends, as it does before
           its first assignment (Dynamic.local_declaration): a later read raises UnboundLocalError
           (typed code's is an error when compiling, Defassign's) *)
        let body = match unbind with
          | Some v when dynamic_now () && v.vty = TAny && not at_top ->
            let unbound = check_expr fs ~expected:TAny (a_name Dynamic.unbound_name h.hloc) in
            [ mk_stmt (Try (body, [], [], [ mk_stmt (Assign (v, unbound)) h.hloc ])) h.hloc ]
          | _ -> body in
        if not (exits ~is_exit:(is_sys_exit fs) h.hbody) then begin
          handler_ends := fs.narrowed :: !handler_ends;
          ends_ran := !code_ran :: !ends_ran
        end;
        fs.handler <- List.tl fs.handler;
        fs.scoped <- (if not (dynamic_now ()) then saved
                      else let inner = W.handler_names h.hbody in
                        List.filter (fun (n, _) -> Some n <> h.hname && not (Hashtbl.mem inner n)) saved);
        Option.iter (fun n -> fs.unbound <- n :: fs.unbound) h.hname;
        { htype = cls; hclasses = classes; hvar = var; hunbind = unbind; hbody = body; hloc = h.hloc }) handlers
  in
  fs.narrowed <- body_end;
  code_ran := body_ran;
  let o = within (FTry { exc = ref 0; fin = fin2 }) (fun () -> check_block fs orelse) in
  if not (exits ~is_exit:(is_sys_exit fs) body || exits ~is_exit:(is_sys_exit fs) orelse) then ends_ran := !code_ran :: !ends_ran;
  (* after the statement: the largest count of the paths that fall out of it *)
  code_ran := List.fold_left max start_ran !ends_ran;
  (* after the statement: what the body (and else) and every handler that runs on end with *)
  if hs <> [] then fs.narrowed <- meet (fs.narrowed :: !handler_ends);
  let after = fs.narrowed in
  let saved = fs.in_finally in
  fs.in_finally <- Some fs.loops;
  (* finally may start anywhere in the body, a handler or else (a return, a raise) *)
  if final <> [] then begin
    fs.narrowed <- meet [ after; kill_assigned fs start (body @ List.concat_map (fun (h : A.handler) -> h.hbody) handlers @ orelse) ];
    (* the finally: from everything that reaches it, the falling-out paths and every exit *)
    join [ handler_ran; !fin; !fin2 ]
  end;
  (* a bare raise in the finally raises the exception in flight, if any, not the enclosing named
     clause's: reraise() reads it (the runtime makes it `handling` while the finally runs) *)
  let handler = fs.handler in
  fs.handler <- None :: handler;
  let f = check_block fs final in
  fs.handler <- handler;
  if final <> [] then fs.narrowed <- add_missing fs.narrowed (kill_assigned fs after final);
  fs.in_finally <- saved;
  one (Try (b, hs, o, f))

(* with: each item a context manager, the next ones inside it *)
and check_with fs loc (items : A.withitem list) (body : A.stmt list) =
  let rec nest = function
    | [] -> check_block fs body
    | (it : A.withitem) :: rest -> (
      let m = check_expr fs it.context_expr in
      (* the manager's code and __enter__ run before the body, __exit__ after it, and what
         leaves the body reaches __exit__, which may swallow an exception (Narrow.frames) *)
      bump ();
      match m.ty with
      (* a cdata (snakehead.ffi): `with p as q: body` is `q = p; try: body finally: ffi.release(p)`, p held in a
         hidden local, once ffi.release is known to take it *)
      | t when Cdata_check.is_cdata t ->
        let at = it.context_expr.loc in
        let hname = Hidden.executor at in
        let v, value = assign_var fs at hname (Cdata_check.entered at m) in
        let name = A.mk (A.Name hname) at in
        let st d = { A.s = d; sloc = loc } in
        let bind = match it.optional_vars with
          | None -> []
          | Some ({ desc = A.Name _; _ } as target) -> [ st (A.Assign ([ target ], name)) ]
          | Some { loc; _ } -> error loc "only a name is supported after `as`" in
        let inner = if rest = [] then body else [ st (A.With (rest, body)) ] in
        let release = st (A.Expr (A.mk (A.Call (A.mk (A.Name Cdata_check.release_name) at, [ name ], [])) at)) in
        let held = mk_stmt (Assign (v, value)) loc in
        held :: check_stmt fs (st (A.Try (bind @ inner, [], [], [ release ])))
      (* a class of dynamic code whose __exit__ does not take the three arguments one by one but as a tuple:
         called as one known when it runs *)
      | TClass c when (match find_method c "__exit__" with
          | Some x -> is_dyn_exit x && (List.length x.msig.params <> 3 || List.exists (fun p -> p.pkind = VarArgs) x.msig.params)
          | None -> false) ->
        if not (dynamic_now ()) then
          error it.context_expr.loc "a with on a %s in typed code is not supported yet: its __exit__ does not take (exc_type, exc, tb)" c.cname;
        dyn_with fs loc it rest body (to_any m.loc m)
      | TClass c when dynamic_now () && (match it.optional_vars with
          | Some { desc = A.Name n; _ } when not (String.starts_with ~prefix:"_dyn_as_" n) ->
            (match lookup_local fs n with Some v -> v.vty = TAny | None -> true)
          | Some { desc = A.Name _; _ } | None -> false
          | Some _ -> true) && find_method c "__enter__" <> None ->
        (* `as x` of dynamic code: x an Any (or several targets), assigned from a hidden local *)
        let t = Option.get it.optional_vars in
        let held = A.mk (A.Name (Printf.sprintf "_dyn_as_%d_%d" t.loc.line t.loc.col)) t.loc in
        let inner = if rest = [] then body else [ { A.s = A.With (rest, body); sloc = loc } ] in
        check_with fs loc [ { it with optional_vars = Some held } ] ({ A.s = A.Assign ([ t ], held); sloc = loc } :: inner)
      | TClass c -> (
        match (find_method c "__enter__", find_method c "__exit__") with
        | Some enter, Some exit ->
          let bound = ref [] in
          let var =
            match it.optional_vars with
            | None -> None
            | Some { desc = A.Name n; loc } when member_ty c enter.msig.ret = TNone ->
              error loc "%s's __enter__ gives None: binding it to %s is not supported (a local of type None; drop `as %s`)" c.cname n n
            | Some { desc = A.Name n; loc } ->
              let t = member_ty c enter.msig.ret in
              if mentions_self enter.msig.ret && generic_of enter.mcls != generic_of c then begin
                (* the base's __enter__ gives the base's Self: held, then read as this class's *)
                let held = declare_var fs loc (Hidden.self_result loc) (member_ty (as_seen_from c enter.mcls) enter.msig.ret) in
                let x = self_result fs loc c enter.mcls enter.msig.ret (fun t -> mk (Local held) t loc) in
                let v = declare_var fs loc n t in
                bound := [ (fun () -> mk_stmt (Assign (v, x)) loc) ];
                Some held
              end
              else Some (declare_var fs loc n t)
            | Some { loc; _ } -> error loc "only a name is supported after `as`"
          in
          let exc = ref !code_ran and fin = ref !code_ran in
          let start = fs.narrowed in
          let swallows = exit_may_swallow m exit in
          let saved = fs.seen in
          if swallows then fs.seen <- Some [ start ];
          let inner = within (FTry { exc; fin }) (fun () -> let first = List.map (fun f -> f ()) !bound in first @ nest rest) in
          let seen = Option.value fs.seen ~default:[] in
          fs.seen <- Option.map (fun s -> if swallows then seen @ s else seen) saved;
          (* an __exit__ that can return True may swallow an exception anywhere in the body: after
             the statement only what held before it and after each statement of the body holds too
             (what a statement assigns otherwise than as `x = v` may be undone inside it) *)
          if swallows then begin
            let ran = if rest = [] then body else [ { A.s = A.With (rest, body); sloc = loc } ] in
            fs.narrowed <- kill_assigned fs (meet (fs.narrowed :: seen)) (W.without_plain_assignments ran)
          end;
          join [ !exc; !fin ];
          bump ();
          [ mk_stmt (With (m, var, enter, exit, inner)) loc ]
        | _ -> error it.context_expr.loc "%s is not a context manager (__enter__ and __exit__)" c.cname)
      | TExecutor ->
        (* `with InterpreterPoolExecutor(...) as ex: body` is `try: ex = <it>; body finally:
           <it>.shutdown(wait=True)`, <it> held in a hidden local (__enter__ gives the executor
           itself, and __exit__ shuts it down, as CPython's Executor) *)
        let at = it.context_expr.loc in
        let hname = Hidden.executor at in
        let v, value = assign_var fs at hname m in
        let name = A.mk (A.Name hname) at in
        let st d = { A.s = d; sloc = loc } in
        let bind = match it.optional_vars with
          | None -> []
          | Some ({ desc = A.Name _; _ } as target) -> [ st (A.Assign ([ target ], name)) ]
          | Some { loc; _ } -> error loc "only a name is supported after `as`" in
        let inner = if rest = [] then body else [ st (A.With (rest, body)) ] in
        let shutdown = st (A.Expr (A.mk (A.Call (A.mk (A.Attribute (name, "shutdown")) at, [], [])) at)) in
        let held = mk_stmt (Assign (v, value)) loc in   (* (made first: statements are numbered in order) *)
        held :: check_stmt fs (st (A.Try (bind @ inner, [], [], [ shutdown ])))
      | TAny when dynamic_now () -> dyn_with fs loc it rest body m
      | t -> error it.context_expr.loc "a %s is not a context manager" (ty_name t))
  in
  nest items

(* with of a context manager known when it runs (PEP 343), [m] its value: __exit__ is given the
   exception that leaves the body, which goes on unless it answers true, else three Nones (its
   traceback argument is None here: an Any cannot hold one yet) *)
and dyn_with fs loc (it : A.withitem) rest body m =
    let at = it.context_expr.loc in
    let st d = { A.s = d; sloc = loc } in
    let hidden what = A.mk (A.Name (Printf.sprintf "_dyn_with_%s_%d_%d" what at.line at.col)) at in
    let mgr = hidden "mgr" and left = hidden "left" and e = hidden "e" in
    let const c = A.mk (A.Constant c) at in
    let call f args = A.mk (A.Call (f, args, [])) at in
    let meth n args = call (A.mk (A.Attribute (mgr, n)) at) args in
    let got = hidden "got" in
    let enter, bind = match it.optional_vars with
      | None -> (A.Expr (meth "__enter__" []), [])
      | Some t -> (A.Assign ([ got ], meth "__enter__" []), [ st (A.Assign ([ t ], got)) ]) in
    let inner = if rest = [] then body else [ st (A.With (rest, body)) ] in
    let exit_e = meth "__exit__" [ call (A.mk (A.Name "type") at) [ e ]; e; const A.None_ ] in
    let handler = { A.htype = Some (A.mk (A.Name "BaseException") at);
                    hname = (match e.desc with A.Name n -> Some n | _ -> None);
                    hbody = [ st (A.Assign ([ left ], const (A.Bool true)));
                              st (A.If (A.mk (A.UnaryOp (A.Not, exit_e)) at, [ st (A.Raise (None, None)) ], [])) ];
                    hloc = loc } in
    let v, value = (match mgr.desc with A.Name n -> assign_var fs at n m | _ -> assert false) in
    let held = mk_stmt (Assign (v, value)) loc in
    let nones = [ const A.None_; const A.None_; const A.None_ ] in
    held :: check_block fs
      ([ st enter; st (A.Assign ([ left ], const (A.Bool false)));
           st (A.Try ([ st (A.Try (bind @ inner, [ handler ], [], [])) ], [], [],
                      [ st (A.If (A.mk (A.UnaryOp (A.Not, left)) at, [ st (A.Expr (meth "__exit__" nones)) ], [])) ])) ])

(* assert: a failed one is an error (AssertionError); the message is made only then *)
(* -- match statements (PEP 634) ---------------------------------------------------- *)

(* A match with a case for each member of the Enum of dynamic code that its subject's hint names: no value
   goes past it, which a last case says (a typed Enum's cases are known to cover it by its type). *)
and covering_match fs (subject : A.expr) (cases : A.match_case list) =
  let subject_class = match subject.desc with
    | A.Name n when dynamic_now () -> (match lookup_local fs n with Some { vty = TClass c; _ } -> Some c | _ -> None)
    | _ -> None in
  match Option.bind subject_class (fun c -> Option.map (fun ms -> (c, ms)) (Dynamic.enum_members c)) with
  | None -> cases
  | Some (c, members) ->
    let rec covered (p : A.pattern) = match p.p with
      | A.MatchValue { desc = A.Attribute (b, x); _ } when (match Option.bind (W.dotted_name b) (global_of fs) with Some (GClass k) -> k == c | _ -> false) -> Option.to_list (List.assoc_opt x members)
      | A.MatchOr qs -> List.concat_map covered qs
      | A.MatchAs (Some q, _) -> covered q
      | _ -> [] in
    let seen = List.concat_map (fun (k : A.match_case) -> if k.guard = None then covered k.pattern else []) cases in
    if List.exists (fun (k : A.match_case) -> k.guard = None && irrefutable k.pattern) cases || not (List.for_all (fun (_, m) -> List.mem m seen) members) then cases
    else
      let l = (List.nth cases (List.length cases - 1)).pattern.ploc in
      cases @ [ { A.pattern = { A.p = A.MatchAs (None, None); ploc = l }; guard = None;
                  mbody = [ { A.s = A.Raise (Some (A.mk (A.Name "AssertionError") l), None); sloc = l } ] } ]

(* Whether a module of the program's own is dynamic code, whose values of any type (a deque, a range, a dict of int
   keys) an object of typed code may then hold; what stdlib/'s dynamic modules (json, copy) give typed code is none *)
and own_dynamic_modules () = Hashtbl.fold (fun m () own -> own || not (Stdmods.is_std_module m)) Types.dynamic_mods false

(* A match statement, checked as the if statements it is: the subject evaluated once (into a
   hidden local, unless it is a local already, which then narrows as mypy narrows it), then each
   case's tests in turn. Cases made of tests alone (their captures bound after the tests pass)
   are an if/elif chain; a case with a guard and captures, or whose pattern takes a part of the
   subject out before testing it further, sets a flag that the later cases test instead (CPython
   binds the captures before it runs the guard). *)
and check_match fs loc (subject : A.expr) (cases : A.match_case list) =
  Crossing.ask fs (Match (loc, subject, cases)) (fun () -> check_match_ fs loc subject cases)

and check_match_ fs loc (subject : A.expr) (cases : A.match_case list) =
  let cases = covering_match fs subject cases in
  let captured = List.concat_map (fun (c : A.match_case) -> W.pattern_names c.pattern) cases in
  (* the class patterns (their places) with a field that may not be set (item 6): such a
     pattern does not match where it is not set, so it covers no member of the subject's type *)
  let guarded = ref [] in
  let ncases = List.length cases in
  (* CPython rejects these when it compiles the statement *)
  List.iteri (fun i (c : A.match_case) ->
      if i < ncases - 1 && c.guard = None && irrefutable c.pattern then
        error c.pattern.ploc "this pattern makes the cases after it unreachable";
      let rec bound (p : A.pattern) = match p.p with
        | A.MatchOr (q :: _) -> bound q   (* every alternative binds the same names *)
        | A.MatchAs (Some q, n) -> bound q @ Option.to_list n
        | A.MatchSequence ps -> List.concat_map bound ps
        | A.MatchClass (_, ps, _, kps) -> List.concat_map bound (ps @ kps)
        | A.MatchMapping (_, ps, rest) -> List.concat_map bound ps @ Option.to_list rest
        | _ -> W.pattern_names p in
      let names = bound c.pattern in
      List.iter (fun n -> if List.length (List.filter (( = ) n) names) > 1 then
                    error c.pattern.ploc "the pattern binds %s twice" n) names) cases;
  (* a name of the module for a union's member, for the isinstance() test of it *)
  let global_name pred (l : A.loc) what =
    let ks = Hashtbl.fold (fun k g acc -> if pred g && global_of fs k <> None then k :: acc else acc) fs.menv.globals [] in
    match List.sort compare ks with k :: _ -> a_name k l | [] -> error l "%s has no name in this module" what in
  let type_expr (m : ty) (l : A.loc) =
    match m with
    | TInt -> a_name "int" l | TFloat -> a_name "float" l | TBool -> a_name "bool" l | TStr -> a_name "str" l
    | TList _ -> a_name "list" l | TDict _ -> a_name "dict" l | TTuple _ | TTupleOf _ -> a_name "tuple" l | TSet _ -> a_name "set" l | TFrozenSet _ -> a_name "frozenset" l
    | TClass c -> global_name (function GClass d -> d == c | _ -> false) l c.cname
    | TEnum en -> global_name (function GEnum e -> e == en | _ -> false) l en.ename
    | t -> error l "a pattern testing for a %s is not supported" (ty_name t) in
  let none (l : A.loc) = A.mk (A.Constant A.None_) l in
  let isinstance path t (l : A.loc) = a_call "isinstance" [ path; t ] l in
  (* -- the subject *)
  (* a name that a := of the subject or of a guard binds is another value by then *)
  let rebound = bound_by (subject :: List.filter_map (fun (c : A.match_case) -> c.guard) cases) in
  let simple n = lookup_local fs n <> None && not (List.mem n captured) && not (List.mem n rebound) in
  let tuple_elems : (string, string list) Hashtbl.t = Hashtbl.create 4 in
  let rec top_sequence (p : A.pattern) =
    match p.p with
    | A.MatchSequence _ | A.MatchAs (None, None) -> true
    | A.MatchOr qs -> List.for_all top_sequence qs
    | _ -> false in
  let starred (e : A.expr) = match e.desc with A.Starred _ -> true | _ -> false in
  let pre, subj =
    match subject.desc with
    | A.Name n when simple n -> ([], n)
    | A.Tuple elts when elts <> [] && not (List.exists starred elts) ->
      (* match a, b: each element once, matched by the sequence patterns element by element *)
      let pre, names = List.split (List.mapi (fun k (e : A.expr) ->
          match e.desc with
          | A.Name n when simple n -> ([], n)
          | _ -> let t = Hidden.subject_item k loc in ([ a_assign t e loc ], t)) elts) in
      let whole = Hidden.subject loc in
      Hashtbl.replace tuple_elems whole names;
      let need_whole = not (List.for_all (fun (c : A.match_case) -> top_sequence c.pattern) cases) in
      (List.concat pre
       @ (if need_whole then [ a_assign whole (A.mk (A.Tuple (List.map (fun n -> a_name n subject.loc) names)) subject.loc) loc ] else []),
       whole)
    | _ -> let t = Hidden.subject loc in ([ a_assign t subject loc ], t) in
  (* `match x.e:`: what the cases tell of the subject they tell of x.e (Narrow.note_subject) *)
  let held = List.filter_map (fun (s : A.stmt) ->
      match s.s with
      | A.Assign ([ { desc = A.Name n; _ } ], ({ desc = A.Attribute _; _ } as e)) -> Some (n, e)
      | _ -> None) pre in
  let pre = check_block fs pre in
  if not (dynamic_now ()) then
    List.iter (fun (n, e) ->
        match (lookup_local fs n, narrow_key (check_expr fs e)) with
        | Some v, Some key when key < 0 -> note_subject fs v key
        | _ -> ()) held;
  (* (`v = "a"`, then match v: a case for an int may stand there, though it never runs) *)
  List.iter (fun n -> Option.iter (forget_assigned fs) (lookup_local fs n))
    (match Hashtbl.find_opt tuple_elems subj with Some names -> names | None -> [ subj ]);
  let type_of n = (check_expr fs (a_name n subject.loc)).ty in
  let ty = match Hashtbl.find_opt tuple_elems subj with
    | Some names -> TTuple (List.map type_of names)
    | None -> type_of subj in
  (* a tuple's elements, taken out once where a case matches them one by one *)
  let pre = match ty with
    | TTuple ts when not (Hashtbl.mem tuple_elems subj)
                  && List.exists (fun (c : A.match_case) -> match c.pattern.p with A.MatchSequence _ -> true | _ -> false) cases ->
      let names = List.mapi (fun k _ -> Hidden.subject_item k loc) ts in
      Hashtbl.replace tuple_elems subj names;
      pre @ check_stmt fs { A.s = A.Assign ([ A.mk (A.Tuple (List.map (fun n -> a_name n loc) names)) loc ], a_name subj loc); sloc = loc }
    | _ -> pre in
  (* -- a pattern's steps, for a part of the subject ([path]) of type [ty] *)
  let rec compile (path : A.expr) (ty : ty) (p : A.pattern) : mstep list =
    let l = p.ploc in
    match p.p with
    | A.MatchAs (None, None) -> []
    | A.MatchAs (None, Some n) -> [ MLet (a_assign n path l, true) ]
    | A.MatchAs (Some q, n) -> compile path ty q @ (match n with Some n -> [ MLet (a_assign n path l, true) ] | None -> [])
    | A.MatchOr qs ->
      let names q = List.sort_uniq compare (W.pattern_names q) in   (* (a | inside: its names once) *)
      let first = names (List.hd qs) in
      List.iter (fun (q : A.pattern) -> if names q <> first then error q.ploc "alternative patterns bind different names") qs;
      let compiled = List.map (fun q -> (q, compile path ty q)) qs in
      (* a name is read again under its alternative's tests, which narrow the subject for it; of
         several tests, their failing narrows nothing for the alternatives after *)
      let several (_, steps) =
        let tests = List.filter_map (function MTest e -> Some e | MLet _ -> None) steps in
        List.length tests > 1
        && List.exists (fun (e : A.expr) -> match e.desc with
            | A.Call ({ desc = A.Name "isinstance"; _ }, _, _) | A.Compare (_, [ A.IsNot ], _) -> true
            | _ -> false) tests in
      let retold = first = [] || not (List.exists several compiled) in
      if (not retold) || List.exists (fun (_, steps) -> List.exists takes_apart steps) compiled then alternatives path ty compiled first l
      else
      (* each alternative: its tests, and the value of each name it binds *)
      let alts = List.map (fun ((_ : A.pattern), steps) ->
          let tests = List.filter_map (function MTest e -> Some e | MLet _ -> None) steps in
          let binds = List.filter_map (function
              | MTest _ -> None
              | MLet ({ s = A.Assign ([ { desc = A.Name n; _ } ], v); _ }, true) -> Some (n, v)
              | MLet _ -> assert false (* takes_apart *)) steps in
          (tests, binds)) compiled in
      let rec upto = function
        | [] -> []
        | (([], _) as a) :: _ -> [ a ]   (* an irrefutable alternative: the later ones never run *)
        | a :: rest -> a :: upto rest in
      let alts = upto alts in
      let test = if List.exists (fun (ts, _) -> ts = []) alts then [] else [ MTest (a_or (List.map (fun (ts, _) -> a_and ts l) alts) l) ] in
      (* a name takes its value from the first alternative that matched (its tests again: they
         are pure) *)
      let value n =
        let rec chain = function
          | [] -> assert false
          | [ (_, bs) ] -> List.assoc n bs
          | (ts, bs) :: rest -> A.mk (A.IfExp (a_and ts l, List.assoc n bs, chain rest)) l in
        chain alts in
      test @ List.map (fun n -> MLet (a_assign n (value n) l, true)) first
    | A.MatchValue e -> value_test path ty e l
    | A.MatchSingleton c -> singleton_test path ty c l
    | A.MatchClass (ce, ps, kws, kps) -> class_pattern path ty ce ps kws kps l
    | A.MatchSequence ps -> sequence_pattern path ty ps l
    | A.MatchMapping (ks, ps, rest) -> mapping_pattern path ty ks ps rest l
    | A.MatchStar _ -> error l "a starred name is only allowed in a sequence pattern"
  (* a step an alternative of a | pattern cannot test again to choose a name's value: a part of
     the subject held in a local, or a tuple unpacked into the captures *)
  and takes_apart = function
    | MTest _ | MLet ({ s = A.Assign ([ { desc = A.Name _; _ } ], _); _ }, true) -> false
    | MLet _ -> true
  (* alternatives that take parts out, `TList(TInt()) | TFun(_, TInt())`: a flag, set by the
     first that matches (`if not flag:` around each after it); the names it binds are held in
     hidden locals until the whole pattern has matched, as CPython binds them only then *)
  and alternatives path ty compiled names l =
    let flag = Hidden.matched_alt l in
    let held n = Hidden.part ("capture_" ^ n) l in
    let set b = a_assign flag (A.mk (A.Constant (A.Bool b)) l) l in
    let rec target (t : A.expr) = match t.desc with
      | A.Name n when List.mem n names -> { t with desc = A.Name (held n) }
      | A.Tuple ts -> { t with desc = A.Tuple (List.map target ts) }
      | _ -> t in
    let alternative ((q : A.pattern), steps) =
      let captures, steps = List.partition (function MLet (_, true) -> true | _ -> false) steps in
      let captures = List.map (function
          | MLet ({ A.s = A.Assign (ts, v); sloc }, _) -> { A.s = A.Assign (List.map target ts, v); sloc }
          | _ -> assert false) captures in
      nest_steps steps (captures @ [ set true ]) q.ploc in
    let rec chain first = function
      | [] -> []
      | alt :: rest ->
        let body = alternative alt in
        (if first then body else [ a_if (A.mk (A.UnaryOp (A.Not, a_name flag l)) l) body [] l ])
        @ (if List.exists (function MTest _ -> true | _ -> false) (snd alt) then chain false rest else []) in
    let test = a_name flag l in
    (* the members of the subject some alternative takes, where the subject is a local already *)
    (match path.desc with
     | A.Name n when lookup_local fs n <> None -> (
       let left = List.sort_uniq compare (List.concat_map (fun (q, _) -> taken ty q) compiled) in
       match (narrow_key (check_expr fs path), ty) with
       | Some id, (TUnion _ | TOptional _) ->
         let ts = match ty with TUnion ts -> ts | TOptional t -> [ t; TNone ] | _ -> [] in
         (match List.filter (fun m -> List.mem (ty_name m) left) ts with
          | [ m ] when m <> TNone -> match_narrowing := (test, [ (id, m) ]) :: !match_narrowing
          | ms when List.length ms > 1 && List.length ms < List.length ts ->
            match_narrowing := (test, [ (id, TUnion ms) ]) :: !match_narrowing
          | _ -> ())
       | _ -> ())
     | _ -> ());
    List.map (fun s -> MLet (s, false)) (set false :: chain true compiled)
    @ MTest test :: List.map (fun n -> MLet (a_assign n (a_name (held n) l) l, true)) names
  (* the members of the union [ty] a pattern may match (all of them where it does not say) *)
  and taken ty (q : A.pattern) =
    let ms = match ty with TUnion ts -> ts | TOptional t -> [ t; TNone ] | _ -> [] in
    match q.p with
    | A.MatchAs (Some q, _) -> taken ty q
    | A.MatchOr qs -> List.concat_map (taken ty) qs
    | A.MatchClass ({ desc = A.Name n; _ }, _, _, _) when (match global_of fs n with Some (GClass _) -> true | _ -> false) ->
      List.filter_map (fun m -> match (global_of fs n, m) with
          | Some (GClass d), TClass c when subclass (generic_of c) d || subclass d (generic_of c) -> Some (ty_name m)
          | _ -> None) ms
    | _ -> List.map ty_name ms
  (* a pattern of a part of the subject: tested on a hidden local holding that part where the
     tests need a local (to narrow it) *)
  and sub (path : A.expr) ty (q : A.pattern) what =
    let rec needs (q : A.pattern) =
      match q.p with
      | A.MatchAs (None, _) | A.MatchStar _ -> false
      | A.MatchAs (Some q, _) -> needs q
      | A.MatchOr qs -> List.exists needs qs
      | A.MatchValue _ | A.MatchSingleton _ -> (match ty with TUnion _ | TOptional _ -> true | _ -> false)
      | A.MatchClass _ | A.MatchSequence _ | A.MatchMapping _ -> true in
    match path.desc with
    | A.Name _ -> compile path ty q
    | _ when not (needs q) -> compile path ty q
    | _ ->
      let t = Hidden.part what q.ploc in
      MLet (a_assign t path q.ploc, false) :: compile (a_name t q.ploc) ty q
  and value_test path ty (e : A.expr) l =
    let tv = (check_expr fs e).ty in
    let eq = a_cmp path A.Eq e l in
    match ty with
    | TUnion ts ->
      let ms = List.filter (fun m -> equal_ty m tv || (m = TFloat && tv = TInt) || (m = TInt && tv = TFloat)) ts in
      if ms = [] then error l "this value (a %s) never matches a %s" (ty_name tv) (ty_name ty);
      [ MTest (a_or (List.map (fun m -> a_and [ isinstance path (type_expr m l) l; eq ] l) ms) l) ]
    | TOptional _ -> [ MTest (a_and [ a_cmp path A.IsNot (none l) l; eq ] l) ]
    | _ -> [ MTest eq ]
  and singleton_test path ty (c : A.constant) l =
    match c with
    | A.None_ -> (
      match ty with
      | TOptional _ -> [ MTest (a_cmp path A.Is (none l) l) ]
      | TUnion ts when List.exists (( = ) TNone) ts -> [ MTest (a_cmp path A.Is (none l) l) ]
      | TNone -> []
      | TAny -> [ MTest (a_cmp path A.Is (none l) l) ]
      | t -> error l "None never matches a %s" (ty_name t))
    | A.Bool b -> (
      (* by identity: only a bool is True or False *)
      let test = if b then path else A.mk (A.UnaryOp (A.Not, path)) l in
      match ty with
      | TBool -> [ MTest test ]
      | TUnion ts when List.exists (( = ) TBool) ts -> [ MTest (a_and [ isinstance path (a_name "bool" l) l; test ] l) ]
      | TAny -> [ MTest (a_and [ isinstance path (a_name "bool" l) l; test ] l) ]
      | t -> error l "%s matches only a bool, never a %s" (if b then "True" else "False") (ty_name t))
    | _ -> error l "this literal pattern is not supported"
  and class_pattern path ty (ce : A.expr) ps kws kps l =
    let n = match ce.desc with A.Name n -> n | _ -> error ce.loc "a class pattern names a class" in
    let builtin_types = [ "int"; "float"; "str"; "bool"; "bytes"; "bytearray"; "list"; "dict"; "tuple"; "set"; "frozenset" ] in
    let matches_builtin m =
      match (n, m) with
      | "int", TInt | "float", TFloat | "bool", TBool | "str", TStr | "list", TList _ | "dict", TDict _
      | "bytes", TBytes | "bytearray", TByteArray
      | "tuple", (TTuple _ | TTupleOf _) | "set", TSet _ | "frozenset", TFrozenSet _ -> true
      | _ -> false in
    let self_sub ty' =
      (* int(x), Color(c): the one positional pattern matches the subject itself *)
      if kws <> [] then error l "%s() takes no keyword sub-patterns" n;
      match ps with
      | [] -> []
      | [ q ] -> compile path ty' q
      | _ -> error l "%s() accepts one positional sub-pattern" n in
    match global_of fs n with
    | None when List.mem n builtin_types && builtin_name fs n ->
      let tests, ty' =
        match ty with
        | TUnion ts -> (
          match List.filter matches_builtin ts with
          | [ m ] -> ([ MTest (isinstance path ce l) ], m)
          | [] -> error l "%s() never matches a %s" n (ty_name ty)
          | _ -> error l "%s() of a %s, which has several such members, is not supported" n (ty_name ty))
        | t when matches_builtin t -> ([], t)
        | TAny -> (
          (* the box's tag, as isinstance tests it (an int pattern matches a bool too) *)
          match n with
          (* (dynamic code's capture may be bound to another type by another case) *)
          | _ when dynamic_now () -> ([ MTest (isinstance path ce l) ], TAny)
          | "int" -> ([ MTest (isinstance path ce l) ], TInt)
          | "float" -> ([ MTest (isinstance path ce l) ], TFloat)
          | "bool" -> ([ MTest (isinstance path ce l) ], TBool)
          | "str" -> ([ MTest (isinstance path ce l) ], TStr)
          | "list" -> ([ MTest (isinstance path ce l) ], TList TAny)
          | "dict" -> ([ MTest (isinstance path ce l) ], if dynamic_now () then TAny else TDict (TStr, TAny))
          | "bytes" when not (dynamic_now ()) -> ([ MTest (isinstance path ce l) ], TBytes)
          | "bytearray" when not (dynamic_now ()) -> ([ MTest (isinstance path ce l) ], TByteArray)
          | "tuple" when not (dynamic_now ()) -> ([ MTest (isinstance path ce l) ], TTupleOf TAny)
          | _ -> error l "%s() of an Any is not supported (an Any holds no %s)" n n)
        | t -> error l "%s() never matches a %s" n (ty_name t) in
      tests @ self_sub ty'
    | Some (GEnum en) ->
      let tests, ty' =
        match ty with
        | TEnum e' when e' == en -> ([], ty)
        | TUnion ts when List.exists (function TEnum e' -> e' == en | _ -> false) ts -> ([ MTest (isinstance path ce l) ], TEnum en)
        | t -> error l "%s() never matches a %s" n (ty_name t) in
      tests @ self_sub ty'
    | Some (GClass d) ->
      let tests, c =
        match ty with
        | TClass c when derives c d -> ([], c)
        | TOptional (TClass c) when derives c d -> ([ MTest (a_cmp path A.IsNot (none l) l) ], c)
        (* (a Protocol's value: the object's class asked) *)
        | (TClass c | TOptional (TClass c)) when subclass d c || subclass d (generic_of c) || (is_protocol c && not d.value) -> ([ MTest (isinstance path ce l) ], d)
        | (TClass c | TOptional (TClass c)) when derives d c && (c.tparams <> [] || List.exists has_type_var c.targs) ->
          error l "%s() on a %s, whose type arguments are type parameters, is not supported yet" n (ty_name ty)
        | TUnion ts when List.exists (function TClass m -> m == d | _ -> false) ts -> ([ MTest (isinstance path ce l) ], d)
        (* a subclass of a member class: isinstance narrows the subject to it *)
        | TUnion ts when List.exists (function TClass m -> not m.value && subclass d (generic_of m) | _ -> false) ts -> ([ MTest (isinstance path ce l) ], d)
        | TAny -> ([ MTest (isinstance path ce l) ], d)   (* the box's descriptor, by the subtype test *)
        | t -> error l "%s() never matches a %s" n (ty_name t) in
      ensure_fields fs.menv c ~reader:fs;
      (* a dataclass's __match_args__: its fields, its bases' first; a NamedTuple's: its fields *)
      let rec dc_fields (k : cls) =
        (match k.base with Some b when b.dataclass -> dc_fields b | _ -> []) @ List.map (fun (f : field) -> f.fname) (generic_of k).fields in
      let positional =
        match ps with
        | [] -> []
        | _ when not d.dataclass && not (is_namedtuple d) ->
          error l "%s has no __match_args__ (only a dataclass or a NamedTuple has one here): match its fields by keyword, %s(name=...)" d.cname d.cname
        | _ ->
          let names = dc_fields d in
          let k = List.length names in
          if List.length ps > k then
            error l "%s() accepts %d positional sub-pattern%s (its __match_args__)" d.cname k (if k = 1 then "" else "s");
          List.mapi (fun i q -> (List.nth names i, q)) ps in
      let attrs = positional @ List.combine kws kps in
      let rec dup = function
        | [] -> ()
        | (a, _) :: rest ->
          (match List.assoc_opt a rest with
           | Some (q : A.pattern) -> error q.ploc "%s() matches the attribute %s twice" d.cname a
           | None -> ());
          dup rest in
      dup attrs;
      (* a field that may not be set (item 6): CPython finds no match where it is not, so the
         pattern tests its bit first (hasattr, Hir.HasField) and goes on to the next case *)
      let unset = List.filter (fun (a, _) -> match find_field c a with Some _ -> pattern_field_may_be_unset fs c a | None -> false) attrs in
      if unset <> [] then guarded := l :: !guarded;
      if dynamic_now () && Hashtbl.mem dynamic_mods d.cmod && attrs <> [] then begin
        (* dynamic code: any attribute the object has when it runs (a property, one set later) *)
        let t = Hidden.part "object" l in
        tests @ [ MLet ({ A.s = A.AnnAssign (a_name t l, Dynamic.any_ann l, Some path, true); sloc = l }, false) ]
        @ List.concat_map (fun (a, (q : A.pattern)) ->
            MTest (a_call "hasattr" [ a_name t l; A.mk (A.Constant (A.Str a)) q.ploc ] q.ploc)
            :: sub (A.mk (A.Attribute (a_name t l, a)) q.ploc) TAny q a) attrs
      end else
      (* an Any's test leaves the subject an Any's read: the object in a hidden local, which
         hasattr() takes *)
      let path, held = match ty with
        | TAny when unset <> [] ->
          let t = Hidden.part "object" l in
          (a_name t l, [ MLet (a_assign t path l, false) ])
        | _ -> (path, []) in
      tests @ held
      @ List.concat_map (fun (a, (q : A.pattern)) ->
          match find_field c a with
          | Some _ when has_class_value c a -> error q.ploc "a class pattern on %s, an attribute of the class %s that objects are given too, is not supported yet: test it in a guard" a c.cname
          | Some f ->
            if List.mem_assoc a unset then
              MTest (a_call "hasattr" [ path; A.mk (A.Constant (A.Str a)) q.ploc ] q.ploc)
              :: sub (A.mk (A.Attribute (path, a)) q.ploc) (member_ty c f.fty) q a
            else begin
              (* taken as always set: Unset.pattern_reads checks that it is, once every class is
                 known (a subclass in a module checked later may skip an __init__) *)
              Hashtbl.replace pattern_fields (!Syntax.Diag.file, q.ploc) ();
              sub (A.mk (A.Attribute (path, a)) q.ploc) (member_ty c f.fty) q a
            end
          | None -> error q.ploc "%s has no field %s (a class pattern matches fields)" c.cname a) attrs
    | Some _ -> error ce.loc "%s is not a class" n
    | None -> error ce.loc "unknown class %s" n
  and sequence_pattern path ty ps l =
    let indexed = List.mapi (fun i q -> (i, q)) ps in
    let star = List.filter_map (fun (i, (q : A.pattern)) -> match q.p with A.MatchStar nm -> Some (i, nm) | _ -> None) indexed in
    if List.length star > 1 then error l "a sequence pattern has one starred name at most";
    let n = List.length ps in
    let k = match star with [ (k, _) ] -> k | _ -> n in
    let whole = path in
    let path = if ty = TAny && not (dynamic_now ()) then a_name (Hidden.part "sequence" l) l else path in
    let tests, ty' =
      match ty with
      | TList _ | TTuple _ | TTupleOf _ -> ([], ty)
      | TAny when not (dynamic_now ()) ->
        (* of what an object holds in typed code a list and a tuple are sequences: held as a list[Any] *)
        if own_dynamic_modules () then
          error l "a sequence pattern on an object, in a program with a module of its own of dynamic code, is not supported yet: a deque or a range of theirs matches in CPython (test isinstance(x, list) first)";
        let is n = isinstance whole (a_name n l) l in
        let as_list = A.mk (A.IfExp (is "list", whole, A.mk (A.IfExp (is "tuple", a_call "list" [ whole ] l, A.mk (A.List []) l)) l)) l in
        ([ MTest (a_or [ is "list"; is "tuple" ] l); MLet (a_assign (Hidden.part "sequence" l) as_list l, false) ], TList TAny)
      | TUnion ts -> (
        match List.filter (function TList _ | TTuple _ | TTupleOf _ -> true | _ -> false) ts with
        | [ m ] -> ([ MTest (isinstance path (type_expr m l) l) ], m)
        | [] -> error l "a sequence pattern never matches a %s" (ty_name ty)
        | _ -> error l "a sequence pattern on a %s, which has several list or tuple members, is not supported" (ty_name ty))
      | TAny when dynamic_now () ->
        (* a list, a tuple, a range (and a NamedTuple): collections.abc.Sequence's here *)
        ([ MTest (a_or (List.map (fun n -> isinstance path (a_name n l) l) [ "list"; "tuple"; "range" ]) l) ], TAny)
      | TStr -> error l "a sequence pattern never matches a str (CPython does not match a str as a sequence)"
      | t -> error l "a sequence pattern matches a list or a tuple, never a %s" (ty_name t) in
    let index i = A.mk (A.Subscript (path, if i >= 0 then a_int i l else A.mk (A.UnaryOp (A.USub, a_int (-i) l)) l)) l in
    match (match ty' with TAny -> TTupleOf TAny | t -> t) with
    | TList t | TTupleOf t ->
      let len = a_call "len" [ path ] l in
      let size = if star = [] then a_cmp len A.Eq (a_int n l) l else a_cmp len A.GtE (a_int (n - 1) l) l in
      tests @ (if n = 1 && star <> [] then [] else [ MTest size ])   (* [*rest]: any list *)
      @ List.concat_map (fun (i, (q : A.pattern)) ->
          if i < k then sub (index i) t q "item"
          else if i > k then sub (index (i - n)) t q "item"
          else
            match q.p with
            | A.MatchStar (Some name) ->
              let after = n - 1 - k in
              let stop = if after = 0 then None else Some (A.mk (A.UnaryOp (A.USub, a_int after l)) l) in
              let rest = A.mk (A.Subscript (path, A.mk (A.Slice (Some (a_int k l), stop, None)) l)) l in
              (* (of a tuple[T, ...] too, a starred name is a list) *)
              let rest = match ty' with TTupleOf _ | TAny -> a_call "list" [ rest ] l | _ -> rest in
              [ MLet (a_assign name rest q.ploc, true) ]
            | _ -> []) indexed
    | TTuple ts ->
      let m = List.length ts in
      if (star = [] && m <> n) || (star <> [] && m < n - 1) then
        error l "a sequence pattern of %d element%s never matches a %s" (if star = [] then n else n - 1)
          (if n = 1 then "" else "s") (ty_name ty');
      (* the element of pattern [i] *)
      let pos i = if i < k then i else m - (n - i) in
      let plain_captures = star = [] && List.for_all (fun (q : A.pattern) -> match q.p with A.MatchAs (None, _) -> true | _ -> false) ps in
      (match path.desc with
       | A.Name s when Hashtbl.mem tuple_elems s ->
         let names = Hashtbl.find tuple_elems s in
         tests @ elements names ts indexed k star pos l
       | _ when plain_captures ->
         (* case (x, y): unpacked into the captures *)
         let names = List.map (fun (q : A.pattern) -> match q.p with A.MatchAs (None, Some x) -> x | _ -> Hidden.part "_" q.ploc) ps in
         tests @ [ MLet ({ A.s = A.Assign ([ A.mk (A.Tuple (List.map (fun x -> a_name x l) names)) l ], path); sloc = l }, true) ]
       | _ ->
         let names = List.init m (fun i -> Hidden.part ("item" ^ string_of_int i) l) in
         tests
         @ [ MLet ({ A.s = A.Assign ([ A.mk (A.Tuple (List.map (fun x -> a_name x l) names)) l ], path); sloc = l }, false) ]
         @ elements names ts indexed k star pos l)
    | _ -> assert false
  (* the patterns of a tuple's elements, held by locals [names] *)
  and elements names ts indexed k star pos l =
    let m = List.length ts in
    let n = List.length indexed in
    List.concat_map (fun (i, (q : A.pattern)) ->
        if i <> k || star = [] then compile (a_name (List.nth names (pos i)) l) (List.nth ts (pos i)) q
        else
          match q.p with
          | A.MatchStar (Some name) -> (
            let taken = List.init (m - (n - 1)) (fun j -> k + j) in
            match List.map (List.nth ts) taken with
            | [] -> error q.ploc "a starred name that takes no element of a tuple is not supported (its list has no element type)"
            | t0 :: rest ->
              if not (List.for_all (equal_ty t0) rest) then
                error q.ploc "a starred name over tuple elements of different types is not supported";
              [ MLet (a_assign name (A.mk (A.List (List.map (fun j -> a_name (List.nth names j) l) taken)) l) q.ploc, true) ])
          | _ -> []) indexed
  and mapping_pattern path ty ks ps rest l =
    let tests, ty' =
      match ty with
      | TDict _ -> ([], ty)
      | TUnion ts -> (
        match List.filter (function TDict _ -> true | _ -> false) ts with
        | [ m ] -> ([ MTest (isinstance path (a_name "dict" l) l) ], m)
        | [] -> error l "a mapping pattern never matches a %s" (ty_name ty)
        | _ -> error l "a mapping pattern on a %s, which has several dict members, is not supported" (ty_name ty))
      | TAny when dynamic_now () -> ([ MTest (isinstance path (a_name "dict" l) l) ], TAny)
      | TAny ->   (* (what an object holds in typed code: a dict[str, Any]) *)
        if own_dynamic_modules () then
          error l "a mapping pattern on an object, in a program with a module of its own of dynamic code, is not supported yet (test isinstance(x, dict) first)";
        ([ MTest (isinstance path (a_name "dict" l) l) ], TDict (TStr, TAny))
      | t -> error l "a mapping pattern matches a dict, never a %s" (ty_name t) in
    let vt = match ty' with TDict (_, v) -> v | TAny -> TAny | _ -> assert false in
    let rec dup = function
      | [] -> ()
      | (k : A.expr) :: rest ->
        (match k.desc with
         | A.Constant c when List.exists (fun (k' : A.expr) -> k'.desc = A.Constant c) rest ->
           error k.loc "the mapping pattern has this key twice"
         | _ -> ());
        dup rest in
    dup ks;
    tests
    @ List.map (fun k -> MTest (a_cmp k A.In path l)) ks
    @ List.concat (List.map2 (fun (k : A.expr) (q : A.pattern) -> sub (A.mk (A.Subscript (path, k)) q.ploc) vt q "value") ks ps)
    @ (match rest with
       | None -> []
       | Some r ->
         (* **rest: the other items, in order *)
         let kn = a_name Hidden.rest_key l and vn = a_name Hidden.rest_value l in
         let cond = List.map (fun k -> a_cmp kn A.NotEq k l) ks in
         let items = A.mk (A.Call (A.mk (A.Attribute (path, "items")) l, [], [])) l in
         let gen = { A.target = A.mk (A.Tuple [ kn; vn ]) l; iter = items; ifs = (if cond = [] then [] else [ a_and cond l ]) } in
         [ MLet (a_assign r (A.mk (A.DictComp (kn, vn, [ gen ])) l) l, true) ])
  in
  (* -- the cases *)
  let compiled =
    List.map (fun (c : A.match_case) ->
        let steps = compile (a_name subj c.pattern.ploc) ty c.pattern in
        let caps = List.filter_map (function MLet (s, true) -> Some s | _ -> None) steps in
        let rest = List.filter (function MLet (_, true) -> false | _ -> true) steps in
        (c, rest, caps)) cases in
  let tests_of rest = List.filter_map (function MTest e -> Some e | MLet _ -> None) rest in
  let lets_of rest = List.filter_map (function MLet (s, _) -> Some s | MTest _ -> None) rest in
  let flat ((c : A.match_case), rest, caps) =
    let rec let_then_test seen = function
      | [] -> false
      | MLet _ :: r -> let_then_test true r
      | MTest _ :: r -> seen || let_then_test seen r in
    (not (let_then_test false rest)) && (c.guard = None || caps = []) in
  (* the last case of a match that covers every value of the subject's type (every member of an
     Enum or a union, True and False) is its `else`: it can be no other way, as mypy finds *)
  let atoms =
    match ty with
    | TEnum en when not (is_flag en) -> Some (List.map (fun (m, _) -> "." ^ m) en.members)
    | TBool -> Some [ "True"; "False" ]
    | TUnion ts -> Some (List.map ty_name ts)
    | TOptional t -> Some [ ty_name t; "None" ]
    | _ -> None in
  let rec covers (p : A.pattern) =
    match (p.p, atoms) with
    | _, None -> []
    | A.MatchAs (None, _), Some all -> all
    | A.MatchAs (Some q, _), _ -> covers q
    | A.MatchOr qs, _ -> List.concat_map covers qs
    | A.MatchValue e, _ -> (
      match ((check_expr fs e).e, ty) with
      | EnumMember (en, i), TEnum en' when en == en' -> [ "." ^ fst (List.nth en.members i) ]
      | _ -> [])
    | A.MatchSingleton A.None_, _ -> [ "None" ]
    | A.MatchSingleton (A.Bool b), _ when ty = TBool -> [ (if b then "True" else "False") ]
    | A.MatchClass ({ desc = A.Name n; _ }, ps, _, kps), _ when List.for_all irrefutable (ps @ kps) && not (List.mem p.ploc !guarded) ->
      let members = match ty with TUnion ts -> ts | TOptional t -> [ t ] | _ -> [] in
      List.filter_map (fun m ->
          let hit = match (global_of fs n, m) with
            | Some (GClass d), TClass c -> subclass (generic_of c) d
            | Some (GEnum en), TEnum e -> en == e
            | None, _ -> (match (n, m) with
                | "int", TInt | "float", TFloat | "bool", TBool | "str", TStr | "list", TList _ | "dict", TDict _
                | "bytes", TBytes | "bytearray", TByteArray
                | "tuple", (TTuple _ | TTupleOf _) | "set", TSet _ | "frozenset", TFrozenSet _ -> builtin_name fs n
                | _ -> false)
            | _ -> false in
          if hit then Some (ty_name m) else None) members
    | _ -> [] in
  let compiled =
    match (atoms, List.rev compiled) with
    | Some all, ((last : A.match_case), rest, caps) :: earlier when last.guard = None && flat (last, rest, caps) && tests_of rest <> [] ->
      let covered = List.concat_map (fun ((c : A.match_case), _, _) -> if c.guard = None then covers c.pattern else []) earlier in
      let mine = covers last.pattern in
      let remaining = List.filter (fun a -> not (List.mem a covered)) all in
      if remaining <> [] && List.for_all (fun a -> List.mem a mine) remaining then
        List.rev ((last, List.filter (function MTest _ -> false | MLet _ -> true) rest, caps) :: earlier)
      else List.rev ((last, rest, caps) :: earlier)
    | _ -> compiled in
  let matched = Hidden.matched loc in
  let needs_flag = List.exists (fun x -> not (flat x)) compiled in
  (* where no case of [earlier] matched: the subject without the members they took in full *)
  let exclusion (earlier : A.match_case list) =
    let covered = List.concat_map (fun (c : A.match_case) -> if c.guard = None then covers c.pattern else []) earlier in
    let key = match ty with TUnion _ | TOptional _ -> narrow_key (check_expr fs (a_name subj loc)) | _ -> None in
    match (key, ty) with
    | Some id, (TUnion ms) ->
      let left = List.filter (fun m -> not (List.mem (ty_name m) covered)) ms in
      (match left with
       | [] -> Some [ nothing_left id ]
       | [ m ] when m <> TNone -> Some [ (id, m) ]
       | _ when List.length left < List.length ms -> Some [ (id, TUnion left) ]
       | _ -> None)
    | Some id, TOptional t when List.mem "None" covered -> Some [ (if List.mem (ty_name t) covered then nothing_left id else (id, t)) ]
    | _ -> None in
  let flag_read = ref false in
  let rec build ?(set_flag = true) earlier = function
    | [] -> []
    | (((c : A.match_case), rest, caps) as x) :: more when flat x ->
      let l = c.pattern.ploc in
      let tests = tests_of rest @ Option.to_list c.guard in
      let body = lets_of rest @ caps @ c.mbody in
      if tests = [] then body   (* the last case, or one only `if not matched` reaches *)
      else [ a_if (a_and tests l) body (build ~set_flag (earlier @ [ c ]) more) l ]
    | ((c : A.match_case), rest, caps) :: more ->
      let l = c.pattern.ploc in
      let success = (if set_flag then [ a_assign matched (A.mk (A.Constant (A.Bool true)) l) l ] else []) @ c.mbody in
      let success = caps @ (match c.guard with None -> success | Some g -> [ a_if g success [] l ]) in
      let nothing (st : A.stmt) = match st.s with A.Pass -> true | _ -> false in
      let later = match more with
        | [] -> []
        | _ when List.for_all nothing (build ~set_flag (earlier @ [ c ]) more) -> []   (* case _: pass *)
        | _ ->
          let cond = A.mk (A.UnaryOp (A.Not, a_name matched l)) l in
          (match exclusion (earlier @ [ c ]) with
           | Some n -> match_narrowing := (cond, n) :: !match_narrowing
           | None -> ());
          flag_read := true;
          [ a_if cond (build ~set_flag (earlier @ [ c ]) more) [] l ] in
      nest_steps rest success l @ later
  in
  let chain = build [] compiled in
  (* no case after the one that would set it: no flag *)
  let needs_flag = needs_flag && !flag_read in
  let chain = if needs_flag then chain else build ~set_flag:false [] compiled in
  let flag = if needs_flag then [ a_assign matched (A.mk (A.Constant (A.Bool false)) loc) loc ] else [] in
  let out = pre @ check_block fs (flag @ chain) in
  (* every case returns or raises: the C++ compiler cannot see it past `if (!matched)` *)
  if needs_flag && not (Defassign.completes out) then
    out @ [ mk_stmt (ExprStmt (call_rt (runtime ~allocates:nothing ~level:Ordered (CFunc "snakehead::unreachable")) TNone loc [])) loc ]
  else out

and check_assert fs loc (test : A.expr) (msg : A.expr option) =
  let one s = [ mk_stmt s loc ] in
  (* a failed assert is an error (AssertionError); the message is made only then *)
  let c = check_cond fs test in
  let m = Option.map (fun (m : A.expr) ->
      let x = check_expr fs m in
      if x.ty <> TStr then error m.loc "an assert message must be a str yet";
      x) msg in
  let fail = mk_stmt (ExprStmt (call_builtin AssertFail TNone loc (Option.to_list m))) loc in
  (* a failed assert does not go on: the rest of the block sees what it narrows (SPEC.md 4.3) *)
  let then_n, _ = narrowings fs c in
  fs.narrowed <- then_n @ fs.narrowed;
  one (If (mk (Not c) TBool c.loc, [ fail ], []))

(* del xs[a:b] and del xs[a:b:c] *)
and del_slice fs loc (v : A.expr) lo hi st =
  let one s = [ mk_stmt s loc ] in
  let l = check_expr fs v in
  match l.ty with
  | TAny when dynamic_now () -> one (ExprStmt (dyn "delslice" TNone loc (l :: dyn_slice_bounds fs loc lo hi st)))
  | TList _ ->
    let lo = slice_bound fs lo and hi = slice_bound fs hi in
    let st = Option.map (fun (s : A.expr) -> let x = check_expr fs s in if x.ty <> TInt then error s.loc "a slice step must be an int"; x) st in
    let args = [ l; lo; hi ] @ Option.to_list st in
    one (ExprStmt (call_rt_ (method_fact ~allocates:nothing ~writes:true ~fails:true "erase_slice") TNone loc args (List.init (List.length args) Fun.id)))
  | TByteArray ->
    let lo = slice_bound fs lo and hi = slice_bound fs hi in
    let st = Option.map (fun (s : A.expr) -> let x = check_expr fs s in if x.ty <> TInt then error s.loc "a slice step must be an int"; x) st in
    let args = [ l; lo; hi ] @ Option.to_list st in
    one (ExprStmt (call_rt_ (method_fact ~allocates:nothing ~writes:true ~fails:true "erase_slice") TNone loc args (List.init (List.length args) Fun.id)))
  | TArray _ -> one (ExprStmt (Array_check.erase_slice loc l (array_bounds fs lo hi st)))
  | TClass c when Dunders.find l.ty "__delitem__" <> None ->
    one (ExprStmt (dunder fs loc l c "__delitem__" [ A.mk (A.Slice (lo, hi, st)) loc ] ~order:[ 0; 1 ]))
  | t -> error loc "del of a slice of a %s is not supported" (ty_name t)

(* del d[k] and del xs[i] *)
and del_item fs loc (t : A.expr) =
  let one s = [ mk_stmt s loc ] in
  match t.desc with
  | A.Subscript (dv, kx) when dynamic_now () && (check_expr fs dv).ty = TAny ->
    one (ExprStmt (dyn "delitem" TNone loc [ check_expr fs dv; as_bound (check_any fs kx) ]))
  | A.Subscript (dv, kx) when Dunders.find (check_expr fs dv).ty "__delitem__" <> None ->
    let d = check_expr fs dv in
    let c = match d.ty with TClass c -> c | _ -> assert false in
    one (ExprStmt (dunder fs loc d c "__delitem__" [ kx ] ~order:[ 0; 1 ]))
  | A.Subscript (dv, kx) when (match (check_expr fs dv).ty with TClass c -> is_typeddict c | _ -> false) ->
    let d = check_expr fs dv in
    let c = match d.ty with TClass c -> c | _ -> assert false in
    let f, i = td_key c kx in
    if td_required c f.fname then error kx.loc "the key \"%s\" of %s is required: it cannot be deleted" f.fname c.cname;
    one (ExprStmt (call_rt (td_fact ~fails:true ~level:Heap ~writes:true "snakehead::del_key") TNone loc
                     [ d; mk (Int (Int64.of_int i)) TInt loc; mk (Str f.fname) TStr loc ]))
  | A.Subscript (dv, kx) when (match (check_expr fs dv).ty with TList _ | TByteArray -> is_slice_object fs kx | _ -> false) ->
    let pre, part = sliced_by fs loc (check_expr fs dv) kx in
    pre @ check_stmt fs { A.s = A.Delete [ part ]; sloc = loc }
  | _ ->
  match (check_expr_ fs t).e with
  | Index (({ ty = TDict _; _ } as d'), k') when u64_as_int k' ->
    (* del d[m]: by its value, a KeyError above 2**63 - 1 *)
    one (ExprStmt (call_rt (runtime ~allocates:nothing ~fails:true ~writes:true ~level:Heap (CFunc "snakehead::delitem_u64")) TNone loc [ d'; unwiden k' ]))
  | Index (({ ty = TArray _; _ } as a), i) -> one (ExprStmt (Array_check.erase loc a i))
  | Index (d', k') when (match d'.ty with TDict _ | TList _ | TByteArray -> true | _ -> false) ->
    one (ExprStmt (call_builtin_ DelItem TNone loc [ d'; k' ] [ 0; 1 ]))
  | _ -> error loc "del is supported only as del d[k] or del xs[i] yet"

(* A nested def: a closure, assigned to its name *)
and nested_def fs loc (f : A.funcdef) =
  let implicit = !Implicit.active && (f.returns = None || List.exists (fun (x : A.arg) -> x.annotation = None) (f.fargs.args @ f.fargs.kwonlyargs))
                 && not (String.contains f.fname '\'') && not (f.is_async || W.contains_yield f.body) in
  if implicit then begin
    (* a nested function whose types are inferred: each call checks it for its argument types,
       under a name of its own *)
    let key = "def@" ^ place_key loc in
    let names = List.map (fun (x : A.arg) -> x.name) f.fargs.args in
    let count = ref 0 in
    let call _ tys =
      closure_instance loc key tys names (fun i ->
          incr count;
          let retv = Implicit.fresh_var "r" (Implicit.PRet i) in
          let args = List.mapi (fun k (x : A.arg) ->
              match (x.annotation, List.nth_opt tys k) with
              | None, Some t ->
                let text = ty_name t in
                { x with annotation = Some (try Syntax.Parse.expr_of_string text 0 (String.length text) 1 0 with _ -> A.mk (A.Name text) loc) }
              | _ -> x) f.fargs.args in
          let f' = { f with fname = f.fname ^ "'" ^ string_of_int !count; fargs = { f.fargs with args };
                            returns = (match f.returns with Some r -> Some r | None -> Some (A.mk (A.Name (match retv with TVar n -> n | _ -> "?")) loc)) } in
          ignore (nested_def fs loc f');
          match f.returns with
          | Some r -> ann_ty fs.menv r
          | None -> (match i.binding with Some t -> t | None -> TNone)) in
    ignore (declare_var fs loc f.fname (function_value key f.fname call));
    []
  end else
  let one s = [ mk_stmt s loc ] in
  let defaults_first = ref [] in
  if f.decorators <> [] then error loc "decorators on a nested function are not supported";
  if f.is_async || W.contains_yield f.body then nested_generator fs loc f else
  let a = f.fargs in
  (match a.kwarg with
   | Some _ when dynamic_now () -> ()
   | Some k -> error k.aloc "**%s is not supported: name the keyword parameters (after * they can only be passed by keyword)" k.name
   | None -> ());
  let ann (x : A.arg) = match x.annotation with Some t -> ann_ty fs.menv t | None -> error x.aloc "parameter %s needs a type annotation" x.name in
  (* a default: a constant, the same value at every call (CPython evaluates it once); another
     value is computed when the def runs, as CPython does: into a hidden local, read by each
     call that leaves it out *)
  let default (x : A.arg) t (d : A.expr) =
    let rec constant (e : A.expr) = match e.desc with
      | A.Constant _ -> true
      | A.UnaryOp (A.USub, x) -> constant x
      | A.Name n when n = Dynamic.omitted -> true   (* (Dynamic.defaults) *)
      | A.Name n -> lookup_local fs n = None && (match Hashtbl.find_opt fs.menv.globals n with Some (GConst _) -> true | _ -> false)
      | A.Attribute ({ desc = A.Name n; _ }, _) -> lookup_local fs n = None && (match Hashtbl.find_opt fs.menv.globals n with Some (GEnum _) -> true | _ -> false)
      | _ -> false in
    let dx = into (match x.annotation with Some a -> written_ann a | None -> false) (fun () -> expect_ty d.loc ~target:t (check_expr fs ~expected:t d)) in
    if constant d then dx
    else begin
      let rec pick k =
        let n = f.fname ^ "_" ^ x.name ^ "_default" ^ (if k = 0 then "" else string_of_int k) in
        if Hashtbl.mem fs.local_names n || lookup_local fs n <> None then pick (k + 1) else n in
      let hv = new_var (pick 0) t in
      Hashtbl.replace fs.vars hv.vname hv;
      Hashtbl.replace default_locals hv.vid ();
      defaults_first := mk_stmt (Assign (hv, dx)) d.loc :: !defaults_first;
      mk (Local hv) t d.loc
    end in
  let hinted_param (x : A.arg) t = let v = new_var x.name t in note_param v x; v in
  note_ret f;
  let make (x : A.arg) t kind d = { pname = x.name; pty = t; pdefault = Option.map (default x t) d; pvar = hinted_param x t; pkind = kind } in
  let positional = List.map (fun x -> (x, PosOnly)) a.posonlyargs @ List.map (fun x -> (x, Positional)) a.args in
  let nargs = List.length positional and ndefaults = List.length a.defaults in
  let params = List.mapi (fun i ((x : A.arg), kind) ->
      make x (ann x) kind (if i < nargs - ndefaults then None else Some (List.nth a.defaults (i - (nargs - ndefaults))))) positional
    @ List.map (fun (x : A.arg) -> make x (TTupleOf (ann x)) VarArgs None) (Option.to_list a.vararg)
    @ List.map2 (fun (x : A.arg) d -> make x (ann x) KwOnly d) a.kwonlyargs a.kw_defaults
    @ List.map (fun (x : A.arg) -> make x (TDict (TStr, ann x)) KwArgs None) (Option.to_list a.kwarg) in
  let ret = match f.returns with Some r -> ann_ty fs.menv r | None -> error loc "function %s needs a return annotation" f.fname in
  (* declared before its body: it may call itself (through its cell, set after it is made) *)
  let var = declare_var fs loc f.fname (TFunc (List.map (fun p -> p.pty) params, ret)) in
  note_var var;   (* (a def, not a value of unknown making: Types.to_any) *)
  let inner = closure_scope fs ~ret params f.body in
  let nonlocals = W.nonlocal_names f.body in
  List.iter (fun n ->
      if List.mem n inner.param_names then error loc "%s is a parameter and nonlocal" n;
      Hashtbl.remove inner.local_names n;
      (match lookup_local fs n with
       | Some { vforward = Some _; _ } ->
         error loc "nonlocal %s: a closure reads %s before the enclosing function assigns it (CPython allows this), and writing it from a closure too is not supported (assign %s before the closures are made)" n n n
       | _ -> ());
      if lookup_local fs n = None then
        error loc "nonlocal %s: no variable %s assigned before this function in an enclosing function" n n) nonlocals;
  inner.nonlocals <- nonlocals;
  let body = check_block inner f.body in
  let fn = make_closure fs inner f.fname loc params ret body in
  if List.memq var fn.captures then box fs loc var;
  if List.exists (fun p -> p.pdefault <> None || p.pkind <> Positional) params then begin
    if W.binding_sites fs.body_ast f.fname > 1 then
      error loc "%s has default values, /, * or *args and is assigned more than once: not supported yet" f.fname;
    fs.local_funcs <- (var.vid, params) :: fs.local_funcs
  end;
  List.rev !defaults_first @ one (Assign (var, mk (Closure fn) var.vty loc))

(* The standard module's function [f], named [n] here, as a value of dynamic code, where a call of the
   value could not convert what a call by name does (an iterable of any kind for an Iterable[T], the
   types of a generic or an overloaded one from the arguments): a function of this module, one for
   each [f], whose parameters are Anys and whose body is the call by name. None where a plain
   value does, or that call is refused. *)
and called_as_value fs loc n (f : func) =
  let params = f.fsig.params in
  let needed = f.fast.type_params <> [] || Hashtbl.mem overloads (func_key f) || List.exists (fun p -> Dunders.iterable_param p.pty <> None) params in
  let name = Names.value_of ~fmod:f.fmod f.name in
  match List.find_opt (fun (g : func) -> g.name = name) mctx.lifted with
  | Some g -> Some g
  | None when not needed || f.generator <> None || List.exists (fun p -> p.pkind = VarArgs || p.pkind = KwArgs) params -> None
  | None ->
    let saved = (mctx.closures, pctx.instances, !Syntax.Diag.warnings) in
    let g = fs.menv.globals in
    let hidden = Hidden.part "value" loc in
    (try
       (* (an overload is chosen by the arguments given: a default is not one of them) *)
       let by_count = Hashtbl.mem overloads (func_key f) && not (opens_file f) in
       let default d = to_any loc (if by_count then mk (Str Hidden.not_given) TStr loc else d) in
       let params = List.map (fun p -> { p with pty = TAny; pvar = new_var p.pname TAny; pdefault = Option.map default p.pdefault }) params in
       let inner = make_scope ~function_scope:true fs.menv ~self_cls:None ~ret:TAny ~in_init:false ~gen_elt:None params [] in
       Hashtbl.replace g hidden (Hashtbl.find g n);
       let read p = a_name p.pname loc in
       (* [given], the last first: by keyword from the first one a left out one is before *)
       let call given =
         let args, kws = List.partition (fun (p, named) -> p.pkind <> KwOnly && not named) (List.rev given) in
         call_global inner loc hidden (List.map (fun (p, _) -> read p) args)
           (List.map (fun (p, _) -> { A.arg = Some p.pname; value = read p; kloc = loc }) kws) in
       (* a call for each set of the arguments given (f(a) if b was not given else f(a, b)): not for many *)
       if by_count && List.length (List.filter (fun p -> p.pdefault <> None) params) > 4 then
         error loc "%s has too many default values to be a value" n;
       let rec by_given ~left_out given = function
         | p :: rest when by_count && p.pdefault <> None ->
           let e desc = A.mk desc loc in
           let is_str = e (A.Call (e (A.Name "isinstance"), [ read p; e (A.Name "str") ], [])) in
           let same = e (A.Compare (read p, [ A.Eq ], [ e (A.Constant (A.Str Hidden.not_given)) ])) in
           let absent = check_expr inner (e (A.BoolOp (A.And, [ is_str; same ]))) in
           (* (no call gives a positional-only one after one left out) *)
           let rec after = function q :: qs when q.pkind = PosOnly -> after qs | qs -> qs in
           let without = by_given ~left_out:true given (if p.pkind = PosOnly then after rest else rest) in
           let whole = by_given ~left_out ((p, left_out) :: given) rest in
           mk (IfExp (absent, to_any loc without, to_any loc whole)) TAny loc
         | p :: rest -> by_given ~left_out ((p, left_out) :: given) rest
         | [] -> call given in
       let body = with_body_context fs.menv [] (fun () ->
           let x = by_given ~left_out:false [] params in
           if x.ty = TNone then [ mk_stmt (ExprStmt x) loc; mk_stmt (Return (Some (mk None_ TAny loc))) loc ]
           else [ mk_stmt (Return (Some (to_any loc x))) loc ]) in
       Hashtbl.remove g hidden;
       let w = make_func ~body ~fmod:!cur_mod ~name ~fsig:{ params; ret = TAny } ~floc:loc { f.fast with fname = name; type_params = []; body = [] } in
       mctx.lifted <- mctx.lifted @ [ w ];
       Some w
     with Syntax.Diag.Error _ ->
       Hashtbl.remove g hidden;
       let closures, instances, warnings = saved in
       mctx.closures <- closures; pctx.instances <- instances; Syntax.Diag.warnings := warnings;
       None)

(* A generator (or async function) nested in a function: a module generator taking what it
   captures as its first parameters (named after the function it is in and itself), and a
   closure of the nested function's name that makes it. What it captures is read when it is
   made, as a closure reads it: a variable assigned again, or nonlocal in it, is not
   supported. *)
and nested_generator fs loc (f : A.funcdef) =
  let mentions_self = lazy (
    let used = Hashtbl.create 16 in
    W.names_in_stmt used { A.s = A.FunctionDef f; sloc = loc };
    Hashtbl.mem used "self" && not (List.exists (fun (x : A.arg) -> x.name = "self") f.fargs.args)) in
  if fs.self_cls <> None && Lazy.force mentions_self then begin
    (* in a method: the object through a local, captured as any other *)
    let held = "_gen_self" in
    let f' = match (Syntax.Mangle.stmt (fun n -> if n = "self" then held else n) { A.s = A.FunctionDef f; sloc = loc }).s with
      | A.FunctionDef f' -> f' | _ -> assert false in
    let set = if lookup_local fs held <> None then []
      else check_stmt fs { A.s = A.Assign ([ A.mk (A.Name held) loc ], A.mk (A.Name "self") loc); sloc = loc } in
    set @ nested_generator fs loc f'
  end else
  let a = f.fargs in
  if a.posonlyargs <> [] || a.vararg <> None || a.kwonlyargs <> [] || a.kwarg <> None || a.defaults <> [] then
    error loc "a nested generator with only plain parameters (no defaults, /, *, *args, **kwargs) is supported yet";
  if fctx.type_params <> [] then error loc "a generator or async function nested in a generic function is not supported yet";
  if W.nonlocal_names f.body <> [] then error loc "nonlocal in a nested generator is not supported yet";
  let params = List.map (fun (x : A.arg) ->
      let t = match x.annotation with Some t -> ann_ty fs.menv t | None -> error x.aloc "parameter %s needs a type annotation" x.name in
      { pname = x.name; pty = t; pdefault = None; pvar = (let v = new_var x.name t in note_param v x; v); pkind = Positional }) a.args in
  note_ret f;
  let ret = match f.returns with Some r -> ann_ty fs.menv r | None -> error loc "function %s needs a return annotation" f.fname in
  let fsig, generator = generator_of loc f { params; ret } in
  let var = declare_var fs loc f.fname (TFunc (List.map (fun p -> p.pty) params, fsig.ret)) in
  note_var var;   (* (a def, not a value of unknown making: Types.to_any) *)
  let inner = closure_scope ~gen_elt:generator fs ~ret:fsig.ret params f.body in
  let body = check_block inner f.body in
  if List.memq var inner.captures then error loc "a nested generator making itself is not supported yet";
  (* what it captures: read when it is made *)
  List.iter (fun (v : var) ->
      let rec owner s =
        if (match Hashtbl.find_opt s.vars v.vname with Some w -> w == v | None -> false) then Some s
        else match s.outer with Some o -> owner o | None -> None in
      match owner fs with
      | None -> error loc "%s is a comprehension's variable: a nested generator sharing it is not supported yet" v.vname
      | Some s ->
        let n = W.assignments s.body_ast v.vname + (if List.mem v.vname s.param_names then 1 else 0) in
        if n > 1 || v.boxed then
          error loc "%s is assigned again: a nested generator sharing it is not supported yet (copy it into a local first)" v.vname)
    inner.captures;
  let rec fresh_name k =
    let n = if k = 1 then f.fname ^ "_gen" else Printf.sprintf "%s_gen%d" f.fname k in
    if Hashtbl.mem fs.menv.globals n || List.exists (fun (g : func) -> g.name = n) mctx.lifted then fresh_name (k + 1) else n in
  let name = fresh_name 1 in
  let cap_params = List.map (fun (v : var) -> { pname = v.vname; pty = v.vty; pdefault = None; pvar = v; pkind = Positional }) inner.captures in
  let lifted = make_func ~body ?generator ~fmod:!cur_mod ~name ~fsig:{ fsig with params = cap_params @ params } ~floc:loc
      { f with fname = name } in
  mctx.lifted <- mctx.lifted @ [ lifted ];
  (* the closure: it makes the generator *)
  let args = List.map (fun (v : var) -> mk (Local v) v.vty loc) inner.captures
             @ List.map (fun p -> mk (Local p.pvar) p.pty loc) params in
  let call = mk (Call (Func lifted, args, List.init (List.length args) Fun.id)) fsig.ret loc in
  let fn = make_closure fs inner f.fname loc params fsig.ret [ mk_stmt (Return (Some call)) loc ] in
  [ mk_stmt (Assign (var, mk (Closure fn) var.vty loc)) loc ]

(* A suspension: yield, yield from or await as a statement, or as the whole value of an
   assignment to a name ([target]: the name, with its annotation when it is declared here),
   which takes what the generator was sent, the return value of the generator delegated to,
   or the awaited result. *)
and check_suspend fs loc (v : A.expr) (target : (A.loc * string * ty option) option) : stmt list =
  let one s = [ mk_stmt s loc ] in
  let coroutine = match fs.ret with TCoro _ -> true | _ -> false in
  let bind (got : ty) =
    match target with
    | None -> None
    | Some (tloc, n, ann) ->
      let want = match (ann, lookup_local fs n) with
        | Some t, _ -> t
        | None, Some x -> x.vty
        | None, None -> got in
      if not (equal_ty want got || (assignable ~target:want got && (match want with TUnion _ -> false | _ -> true))) then
        error tloc "this gives a %s, which %s cannot hold" (ty_name got) n;
      if want = TNone then error tloc "this gives None: assign it to nothing";
      Some (declare_var fs tloc n want)
  in
  match v.desc with
  | A.Yield y -> (
    if coroutine then error v.loc "yield in an async def (an async generator) is not supported";
    match fs.gen_elt with
    | None -> error v.loc "yield outside a generator"
    | Some t ->
      let x = match y with
        | None when t = TNone -> mk None_ TNone v.loc
        | None when t = TAny && dynamic_now () -> to_any v.loc (mk None_ TNone v.loc)
        | None -> error v.loc "a bare yield in a generator of %s: yield a value" (ty_name t)
        | Some y -> (
          match into (hinted_ret fs) (fun () -> expect_ty y.loc ~target:t (check_expr fs ~expected:t y)), t with
          | { ty = TNone; _ } as x, TOptional _ -> { x with ty = t }   (* the null object, not a generator of None's value *)
          | x, _ -> x) in
      (* the send type S, as mypy and ty type the yield: None for an
         Iterator[Y] or Iterable[Y], whose send() is not reachable; a resumption with None where
         S cannot hold it is a TypeError at run time (snakehead::take_sent, SPEC.md 7.4) *)
      let sent = match fs.ret with TGen (_, s, _) -> s | _ -> TNone in
      if target <> None && sent = TNone then
        error v.loc "this yield's value is None (the send type of %s, as mypy and ty type it), and a local that holds only None is not supported: annotate the generator Generator[Y, S, R] to be sent values, or yield as a statement"
          (match fs.ret with TGen _ -> "Generator[Y, None, R]" | _ -> "an Iterator[Y]");
      one (Yield (x, bind sent)))
  | A.YieldFrom g -> (
    if coroutine then error v.loc "yield from in an async def is not supported: await the coroutine";
    match fs.gen_elt with
    | None -> error v.loc "yield outside a generator"
    | Some _ when dynamic_now () && target = None && (match (check_expr fs g).ty with TIter _ | TGen _ -> false | _ -> true) ->
      (* any iterable of dynamic code: each value yielded in turn (nothing is sent or thrown into it) *)
      let x = A.mk (A.Name (Printf.sprintf "_dyn_from_%d_%d" v.loc.line v.loc.col)) v.loc in
      check_stmt fs { A.s = A.For (x, g, [ { A.s = A.Expr (A.mk (A.Yield (Some x)) v.loc); sloc = v.loc } ], []); sloc = v.loc }
    | Some t ->
      let g' = check_expr fs g in
      let y, r = match g'.ty with
        | TIter y -> (y, TNone)
        | TGen (y, _, r) -> (y, r)
        | ty -> error g.loc "yield from a %s is not supported (only from a generator)" (ty_name ty) in
      (* a generator of a subclass, or of a member (or some members) of this one's union: its
         values are converted as they are handed on (snakehead::as_element) *)
      let converts t y = match (t, y) with
        | TUnion ts, TUnion us -> List.for_all (fun u -> List.exists (equal_ty u) ts) us
        | TUnion ts, _ -> List.exists (fun m -> assignable ~target:m y && (match m with TUnion _ -> false | _ -> true)) ts
        | (TClass _ | TOptional _), (TClass _ | TOptional _) -> assignable ~target:t y
        | _ -> false in
      if not (equal_ty y t || converts t y) then
        error g.loc "yield from a generator of %s in a generator of %s is not supported (its values are not %s)" (ty_name y) (ty_name t) (ty_name t);
      (match (fs.ret, g'.ty) with
       | TGen (_, s, _), TGen (_, s', _) when s <> TNone && not (equal_ty s s') ->
         (* what this one is sent, converted for the inner one (snakehead::as_element); not when
            the inner one may be sent None, which a next() of this one sends it in CPython
            but which this one's type has no nothing for *)
         let has_none = match s' with TUnion ts -> List.mem TNone ts | TOptional _ -> true | _ -> false in
         if not (converts s' s) || has_none then
           error g.loc "yield from a generator sent %s in one sent %s is not supported yet" (ty_name s') (ty_name s)
       | TGen (_, s, _), TIter _ when s <> TNone ->
         error g.loc "yield from an Iterator in a generator sent %s: annotate the inner one Generator[Y, S, R]" (ty_name s)
       | _ -> ());
      one (YieldFrom (g', bind r)))
  | A.Await w ->
    if not coroutine then error v.loc "await outside an async def";
    let w' = check_expr fs w in
    let r = match w'.ty with
      | TCoro t -> t
      | TClass ({ chost = Some _; _ } as c) -> (
        match find_method c "__await__" with
        | Some { msig = { ret = TGen (_, _, t); _ }; _ } -> t
        | _ -> error w.loc "%s is not awaitable (its stub has no __await__)" c.cname)
      | t -> error w.loc "await of the type %s is not supported (only of a coroutine or a host awaitable)" (ty_name t) in
    one (Await (w', bind r))
  | _ -> assert false

(* A comprehension where an expression may appear: its loops and the hidden local they build. *)
and comp_expr fs ?expected (e : A.expr) =
  match comp_form e with
  | Some (kind, elts, gens) -> comp_of fs ?expected e.loc kind elts gens
  | None -> assert false

and comp_of fs ?expected loc kind elts gens =
  let pre, name = desugar_comp fs ~expected loc kind elts gens in
  let res = Hashtbl.find fs.vars name in
  mk (Comp (pre, res)) res.vty loc

(* A generator expression of dynamic code as a value: a hidden nested generator, made and called
   where the expression is. Its first iterable is taken there, as CPython takes it. A local it reads
   is read as it runs, as CPython does: where the function may assign it again it is passed a lambda
   that reads it (the variable's cell), and otherwise its value. A comprehension's variable has no
   cell: its value is passed where the generator is used up at once ([used_up]) *)
and mark_used_up (f : A.expr) args =
  if (match f.desc with
      | A.Name ("tuple" | "list" | "set" | "frozenset" | "dict" | "sum" | "min" | "max" | "any" | "all" | "sorted" | "bytes")
      | A.Attribute (_, ("join" | "extend" | "update")) -> true
      | _ -> false) then
    List.iter (fun (a : A.expr) -> match a.desc with A.GeneratorExp _ -> Hashtbl.replace used_up (!cur_mod, a.loc) () | _ -> ()) args

and dyn_genexp fs loc (x : A.expr) (gens : A.comprehension list) =
  let name n = A.mk (A.Name n) loc in
  let any = Dynamic.any_ann loc in
  let held n = if n = "self" then "_gen_self" else n in
  let used = Hashtbl.create 16 in
  let rest = List.mapi (fun i (g : A.comprehension) -> if i = 0 then { g with iter = name "_gen_iter" } else g) gens in
  W.names_in_expr used { x with desc = A.GeneratorExp (x, rest) };
  let bound = List.concat_map (fun (g : A.comprehension) -> Dynamic.target_names g.target) gens in
  let captured = Hashtbl.fold (fun n () acc -> n :: acc) used [] |> List.sort_uniq compare
                 |> List.filter (fun n -> not (List.mem n bound) && n <> "_gen_iter"
                                          && (match lookup_local fs n with
                                              | Some v -> v.vglobal = None   (* (a module variable is read where it is) *)
                                              | None -> n = "self" && fs.self_cls <> None)) in
  let read n = "_gen_read_" ^ n in
  let shared = List.filter (fun n ->
      match lookup_local fs n with
      | None -> false
      | Some v ->
        let rec owner s =
          if (match Hashtbl.find_opt s.vars n with Some w -> w == v | None -> false)
          || List.exists (function Some w -> w == v | None -> false) s.handler then Some s
          else match s.outer with Some o -> owner o | None -> None in
        match owner fs with
        | None ->
          if not (Hashtbl.mem used_up (!cur_mod, loc)) then
            error loc "a generator expression that reads %s, a comprehension's variable, is supported in dynamic code only where it is used up at once (tuple(...), sum(...), a for clause): CPython reads %s as the generator runs" n n;
          false
        | Some s ->
          v.boxed || Hashtbl.mem s.cells n
          || W.assignments s.body_ast n + (if List.mem n s.param_names then 1 else 0) > 1) captured in
  let rename e =
    Syntax.Mangle.expr held e
    |> W.replace_names (fun n l -> if List.mem n shared then Some (A.mk (A.Call (A.mk (A.Name (read n)) l, [], [])) l) else None) in
  let rec nest = function
    | [] -> [ { A.s = A.Expr (A.mk (A.Yield (Some (rename x))) loc); sloc = loc } ]
    | (g : A.comprehension) :: more ->
      let inner = List.fold_right (fun c body -> [ { A.s = A.If (rename c, body, []); sloc = loc } ]) g.ifs (nest more) in
      [ { A.s = A.For (g.target, rename g.iter, inner, []); sloc = loc } ] in
  let arg n = { A.name = n; annotation = Some any; aloc = loc } in
  let reader = A.mk (A.Subscript (name "Callable", A.mk (A.Tuple [ A.mk (A.List []) loc; any ]) loc)) loc in
  let param n = if List.mem n shared then { (arg (read n)) with annotation = Some reader } else arg (held n) in
  let given n =
    if List.mem n shared then
      A.mk (A.Lambda ({ A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] }, name n)) loc
    else name n in
  let fname = Printf.sprintf "_genexpr_%d_%d" loc.line loc.col in
  let f = { A.fname;
            fargs = { A.posonlyargs = []; args = arg "_gen_iter" :: List.map param captured; vararg = None; kwonlyargs = [];
                      kw_defaults = []; kwarg = None; defaults = [] };
            body = nest rest; decorators = []; returns = Some (A.mk (A.Subscript (name "Iterator", any)) loc); type_params = []; is_async = false } in
  let made = check_stmt fs { A.s = A.FunctionDef f; sloc = loc } in
  let first = A.mk (A.Call (name "iter", [ (List.hd gens).iter ], [])) loc in
  let call = to_any loc (check_expr fs (A.mk (A.Call (name fname, first :: List.map given captured, [])) loc)) in
  let res = new_var Hidden.genexpr TAny in
  res.cname_ <- Names.cpp (Printf.sprintf "genexpr_%d_%d" loc.line loc.col);
  let last = mk_stmt (Assign (res, call)) loc in
  mk (Comp (made @ [ last ], res)) TAny loc

(* A generator expression passed to a builtin that takes all its elements before doing
   anything else (sum, min, max, sorted, list, str.join): the list comprehension it gives. *)
and genexp_as_list (e : A.expr) =
  no_super_in_genexp e;
  match e.desc with A.GeneratorExp (x, gens) -> { e with desc = A.ListComp (x, as_genexp gens) } | _ -> e

(* super() in a generator expression, outside its first iterable: CPython runs it in the
   generator's own function, which has no __class__ cell (TypeError); a comprehension is
   inlined (PEP 709) and may use it *)
and no_super_in_genexp (e : A.expr) =
  let rec scan (x : A.expr) =
    match x.desc with
    | A.Call ({ desc = A.Name "super"; _ }, _, _) ->
      error x.loc "super() inside a generator expression is not supported (CPython raises TypeError: the generator is a function of its own); use a list comprehension"
    | _ -> List.iter scan (W.children x) in
  match e.desc with
  | A.GeneratorExp (x, gens) ->
    scan x;
    List.iteri (fun i (g : A.comprehension) -> scan g.target; if i > 0 then scan g.iter; List.iter scan g.ifs) gens
  | _ -> ()

(* The argument of a builtin that takes all the elements first: a generator expression as
   its list comprehension (genexp_as_list), an iterator (map(), a generator...) as the list
   comprehension taking its elements, anything else as it is. *)
and as_list_arg fs (e : A.expr) =
  let e = enum_as_list fs e in
  match e.desc with
  | A.GeneratorExp _ -> genexp_as_list e
  | _ when iterator_arg fs e ->
    let v = A.mk (A.Name Hidden.elt) e.loc in
    { e with desc = A.ListComp (v, [ { A.target = v; iter = e; ifs = [] } ]) }
  | _ -> e

(* The elements of a builtin's argument [e] that it takes at once (as_list_arg), where [others],
   its other arguments, are evaluated before it takes them, as CPython evaluates a call's
   arguments first: max(gen(), default=f()). Gives [build] the argument and its position in the
   order of evaluation's; the iterable is made first, held where making it may have an effect. *)
and taken_after fs loc (e : A.expr) (others : A.expr list) (build : A.expr -> expr) : expr =
  (* a source whose value and length no other argument can change *)
  let rec fixed (x : A.expr) = match x.desc with
    | A.Constant _ | A.UnaryOp (_, { desc = A.Constant _; _ }) -> true
    | A.Tuple xs | A.List xs | A.Set xs -> List.for_all fixed xs
    | A.Call ({ desc = A.Name "range"; _ }, xs, []) -> builtin_name fs "range" && List.for_all fixed xs
    | _ -> false in
  let constant (x : A.expr) = match x.desc with A.Constant _ | A.Lambda _ | A.UnaryOp (_, { desc = A.Constant _; _ }) -> true | _ -> false in
  let taken = match e.desc with A.GeneratorExp _ -> true | _ -> iterator_arg fs e in
  if (not taken) || List.for_all constant others then build (as_list_arg fs e)
  else begin
    let last (c : expr) = match c.e with
      | Call (f, args, order) -> { c with e = Call (f, args, List.filter (fun i -> i <> 0) order @ [ 0 ]) }
      | _ -> c in
    let source = match e.desc with A.GeneratorExp (_, g :: _) -> g.A.iter | _ -> e in
    if fixed source then last (build (as_list_arg fs e))
    else begin
      let hold (x : A.expr) =
        let v = check_expr fs x in
        let name = Hidden.taken x.loc in
        Hashtbl.replace fs.local_names name ();
        let var = new_var name v.ty in
        Hashtbl.replace fs.vars name var;
        (mk_stmt (Assign (var, v)) loc, a_name name x.loc) in
      let call_of f args = A.mk (A.Call (a_name f source.loc, args, [])) source.loc in
      (* (made first: a statement's id is in the program's order) *)
      let first, held = match source.desc with
        | A.Call ({ desc = A.Name "range"; _ }, args, []) when builtin_name fs "range" ->   (* its bounds *)
          let holds = List.fold_left (fun hs x -> hs @ [ hold x ]) [] args in
          (List.map fst holds, call_of "range" (List.map snd holds))
        | _ ->
          (* a dict's iterator is made now: it compares the dict's size with the one here *)
          let source = match (check_expr fs source).ty with
            | TDict _ when builtin_name fs "iter" -> call_of "iter" [ A.mk (A.Call (A.mk (A.Attribute (source, "keys")) source.loc, [], [])) source.loc ]
            | TDictView _ when builtin_name fs "iter" -> call_of "iter" [ source ]
            | _ -> source in
          let st, held = hold source in
          ([ st ], held) in
      let e = match e.desc with
        | A.GeneratorExp (v, g :: gs) -> { e with desc = A.GeneratorExp (v, { g with iter = held } :: gs) }
        | _ -> held in
      let call = last (build (as_list_arg fs e)) in
      let res = new_var (Hidden.taken_items loc) call.ty in
      Hashtbl.replace fs.vars (Hidden.taken_items loc) res;
      { call with e = Comp (first @ [ mk_stmt (Assign (res, call)) loc ], res) }
    end
  end

(* A tuple display whose items a builtin takes at once, list((a, b)), as the list display *)
and display_as_list (e : A.expr) =
  match e.desc with
  | A.Tuple ((_ :: _) as xs) when not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) xs) ->
    { e with desc = A.List xs }
  | _ -> e

(* The list of the items of [x], an iterable that is not a list (list(), tuple() and set() take
   them all at once): an iterator's, by the comprehension that takes them; a str's code points; a
   tuple's, as a list display of them (their one type, or what the display joins them to). *)
and items_taken fs (x : expr) : expr =
  let loc = x.loc in
  match x.ty with
  | TStr -> call_rt_ (method_fact ~allocates:(Some "allocates a list") ~writes:false ~fails:false "chars") (TList TStr) loc [ x ] [ 0 ]
  | _ ->
    let name = Hidden.taken loc in
    Hashtbl.replace fs.local_names name ();
    let var = new_var name x.ty in
    Hashtbl.replace fs.vars name var;
    let held = mk_stmt (Assign (var, x)) loc in
    let items = match x.ty with
      | TTuple ts ->
        check_expr fs (A.mk (A.List (List.mapi (fun k _ -> A.mk (A.Subscript (a_name name loc, a_int k loc)) loc) ts)) loc)
      | _ ->
        let v = a_name Hidden.elt loc in
        comp_of fs loc `List [ v ] [ { A.target = v; iter = a_name name loc; ifs = [] } ] in
    match items.e with
    | Comp (pre, res) -> { items with e = Comp (held :: pre, res) }
    | _ ->
      let res = new_var (Hidden.taken_items loc) items.ty in
      Hashtbl.replace fs.vars (Hidden.taken_items loc) res;
      { items with e = Comp ([ held; mk_stmt (Assign (res, items)) loc ], res) }

(* An expression giving an iterator, seen without checking it: a call of iter(), reversed(),
   map(), filter() or a generator function, or a local holding an iterator; and a range(...),
   whose values the comprehension takes as a loop over it does *)
and iterator_arg fs (e : A.expr) =
  (Dunders.may_iterate ~builtin:(builtin_name fs) e
   && (match (check_expr fs e).ty with
       | TIter _ | TGen _ -> true
       | t -> Dunders.find t "__iter__" <> None || Dunders.host_container t <> None)) ||
  match e.desc with
  | A.Call ({ desc = A.Name n; _ }, _, _) when builtin_name fs n -> List.mem n [ "map"; "filter"; "iter"; "reversed"; "zip"; "enumerate"; "range" ]
  | A.Call ({ desc = A.Name g; _ }, _, _) when lookup_local fs g = None -> (
    (* a generator function, or a function giving an iterator (itertools.islice(...), which the
       front end names by its module's key) *)
    match global_of fs g with
    | Some (GFunc { generator = Some _; _ }) -> true
    | Some (GFunc { fsig = { ret = TIter _ | TGen _; _ }; _ }) -> true
    | _ -> false)
  | A.Name n -> (match lookup_local fs n with Some { vty = TIter _ | TGen _; _ } -> true | _ -> false)
  | A.Attribute ({ desc = A.Name n; _ }, f) -> (
    (* a field holding an iterator, of self or of a local *)
    match Option.bind (class_of_name fs n) (fun c -> Option.map (fun fld -> member_ty c fld.fty) (find_field c f)) with
    | Some (TIter _ | TGen _) -> true
    | _ -> false)
  | A.Call ({ desc = A.Attribute ({ desc = A.Name n; _ }, m); _ }, _, _) -> (
    (* a generator method's call, on self, a local or a module variable: list(obj.gen()) *)
    match Option.bind (class_of_name fs n) (fun c -> Option.map (fun me -> member_ty c me.msig.ret) (find_method c m)) with
    | Some (TIter _ | TGen _) -> true
    | _ -> false)
  | _ -> false

(* The class of the object a name holds: self, a local's or a module variable's *)
and class_of_name fs n =
  if n = "self" && lookup_local fs n = None then fs.self_cls
  else match lookup_local fs n with
    | Some { vty = TClass c; _ } -> Some c
    | Some _ -> None
    | None -> (match global_of fs n with Some (GVar { vty = TClass c; _ }) -> Some c | _ -> None)

(* any(it) and all(it): a loop that stops at the first true (false) element, as CPython
   stops taking elements; over a list or another iterable through a hidden variable. *)
and any_all fs loc which (args : A.expr list) kws =
  if kws <> [] then error loc "%s() takes no keyword arguments" which;
  let kind = if which = "any" then `Any else `All in
  match args with
  | [ ({ desc = A.GeneratorExp (x, gens); _ } as g) ] -> no_super_in_genexp g; comp_of fs loc kind [ x ] (as_genexp gens)
  | [ it ] ->
    let v = A.mk (A.Name Hidden.elt) it.loc in
    comp_of fs loc kind [ v ] [ { A.target = v; iter = it; ifs = [] } ]
  | _ -> error loc "%s() takes one argument" which

(* [elt for t in it if c ...]: the loops, written as for statements whose variables are the
   comprehension's own, appending to a hidden list; it is made empty first. Gives the
   statements and the list's name. *)
and desugar_comp fs ~expected (loc : A.loc) kind (elts : A.expr list) (gens : A.comprehension list) =
  let name = Hidden.comp loc in
  if dynamic_now () then
    List.iter (fun (g : A.comprehension) ->
        match g.iter.desc with A.GeneratorExp _ -> Hashtbl.replace used_up (!cur_mod, g.iter.loc) () | _ -> ()) gens;
  let result = ref None in
  let running, gens = match gens with
    | ({ ifs = m :: ifs; _ } as g) :: rest when m == genexp_mark -> (Some (ref None), { g with ifs } :: rest)
    | _ -> (None, gens) in
  (* the markers of comp_state: statements of their own, found by identity *)
  let append = { A.s = A.Pass; sloc = loc } in
  (* any() and all() leave every loop at their answer: after an inner loop, the outer one
     breaks too *)
  let done_ = { A.s = A.Pass; sloc = loc } in
  let shortcut = (match kind with `Any | `All | `First -> true | _ -> false) in
  let rec build = function
    | [] -> [ append ]
    | (g : A.comprehension) :: rest ->
      let inner = build rest in
      let inner = if rest <> [] && shortcut then inner @ [ done_ ] else inner in
      let guarded = List.fold_right (fun c b -> [ { A.s = A.If (c, b, []); sloc = loc } ]) g.ifs inner in
      [ { A.s = A.For (g.target, g.iter, guarded, []); sloc = loc } ] in
  let body = build gens in
  let saved_state = fs.comp_state and saved_scoped = fs.scoped in
  let elt_ty, val_ty = match (kind, expected) with
    | (`List | `First), (None | Some TAny) when dynamic_now () -> (Some TAny, None)   (* (anything may be put in it later) *)
    | (`List | `First), Some (TList t) | `Set, Some (TSet t) -> (Some t, None)
    | `Dict, Some (TDict (k, v)) -> (Some k, Some v)
    | _ -> (None, None) in
  (* the list is made before the loops: its statement id comes first (placement goes by ids) *)
  let init_id = fresh_id () in
  let running_id = fresh_id () in
  List.iter (fun id -> Hashtbl.replace pctx.stmt_ids id loc) [ init_id; running_id ];
  fs.comp_state <- Some { cs_result = result; cs_kind = kind; cs_elt = elt_ty; cs_val = val_ty; cs_name = name; cs_loc = loc;
                          cs_elts = elts; cs_append = append; cs_done = done_; cs_running = running };
  let stmts = Fun.protect ~finally:(fun () -> fs.comp_state <- saved_state; fs.scoped <- saved_scoped)
      (fun () ->
         let stmts = check_block fs body in
         match running with
         | Some running -> genexp_body fs loc ~running ~running_id stmts
         | None -> stmts) in
  let res = match !result with Some r -> r | None -> error loc "this comprehension has no element" in
  Hashtbl.replace fs.vars name res;
  let empty = match res.vty with
    | TBool -> mk (Bool (kind = `All)) TBool loc
    | TSet _ -> call_builtin_ SetLit res.vty loc [] []
    | TDict _ -> call_builtin_ DictLit res.vty loc [] []
    | _ -> mk (ListLit []) res.vty loc in
  ({ s = Assign (res, empty); id = init_id; sloc = loc } :: stmts, name)

and check_assign fs loc (target : A.expr) (value : A.expr) =
  let target = Option.value (class_attr_target fs target) ~default:target in
  match enum_member_set fs loc target value with
  | Some raised -> raised
  | None ->
  match dyn_class_target fs target with
  | Some v -> [ mk_stmt (Assign (v, to_any loc (as_bound (check_any fs value)))) loc ]
  | None ->
  let one s = [ mk_stmt s loc ] in
  let partial = match target.desc with
    | A.Name n when lookup_local fs n = None && fs.comp_state = None ->
      let key = "local@" ^ (match Implicit.current () with Some i -> i.key | None -> "") ^ "@" ^ place_key loc ^ ":" ^ n in
      (match partial_value fs value ~key ~stmt:loc ~target:n with
       | Some x -> Some (n, x)
       | None -> (
         match value.desc with
         | A.Lambda _ when !Implicit.active ->
           (* a lambda bound to a name: its type, once its calls give it, is the name's hint *)
           let x = check_expr fs value in
           Implicit.hints := (!cur_mod, loc, n, x.ty, (match Implicit.current () with Some i -> i.key | None -> "")) :: !Implicit.hints;
           Some (n, x)
         | _ -> Option.map (fun x -> (n, x)) (mixed_literal fs value ~stmt:loc ~target:n)))
    | _ -> None in
  match partial with
  | Some (n, x) -> let v = declare_var fs loc n x.ty in one (Assign (v, x))
  | None ->
  match target.desc with
  | A.Name n when Hashtbl.mem Class_consts.constant_of n && lookup_local fs n = None && inherited_constant fs n <> None ->
    (* a class's constant that a base has too: of the base's type, or part of it *)
    let base, t = Option.get (inherited_constant fs n) in
    let x = check_expr fs ~expected:t value in
    let x = if x.ty = TNone then expect_ty value.loc ~target:t x else x in
    check_constant_type value.loc x.ty base t;
    let var, x = assign_var fs loc n x in
    one (Assign (var, x))
  | A.Name n ->
    let known = lookup_local fs n in
    let x = into (match known with Some v -> hinted_var v | None -> false) (fun () ->
        check_expr fs ?expected:(Option.map (fun (v : var) -> v.vty) known) value) in
    let var, x = assign_var fs loc n x in
    one (Assign (var, x))
  | A.Attribute (b, f) when is_self fs b && fs.in_init && find_field (Option.get fs.self_cls) f = None
                            && const_owner (Option.get fs.self_cls) f = None
                            && not (settable_host_property (Option.get fs.self_cls) f) ->
    let c = Option.get fs.self_cls in
    no_host_shadow loc c f;
    let key = "field@" ^ (generic_of c).cmod ^ "." ^ c.cname ^ "." ^ f in
    let x = match partial_value fs value ~key ~stmt:loc ~target:("self." ^ f) with
      | Some x -> x
      | None -> unwiden (check_expr fs value) in
    (* the join of what the implicit __init__'s instances assign (mypy's join: T | None, the
       nearest common base), recorded by a later instance *)
    let x = match Implicit.find_partial (key ^ "#join") with
      | Some text -> let t = parse_ty ~at:value.loc fs.menv text in { (expect_ty value.loc ~target:t x) with ty = t }
      | None -> x in
    if x.ty = TNone then error loc "the type of self.%s is unknown: annotate it (self.%s: T | None = None)" f f;
    let fld = { fname = f; fty = x.ty; fdefault = None; floc = target.loc; fopts = plain_fopts () } in
    (* the class's own record (find_field reads it), also from a combination's instance *)
    let g = generic_of c in
    g.fields <- g.fields @ [ fld ];
    if !Implicit.active && g.tparams <> [] && not (List.exists (fun (k, n, _) -> k == g && n = f) !generic_field_sites) then
      generic_field_sites := (g, f, loc) :: !generic_field_sites;
    Implicit.note_field c fld;
    one (SetField (mk Self (TClass c) b.loc, c, fld, x))
  | A.Attribute (b, f) when !Implicit.active && is_self fs b && fs.in_init
                            && (generic_of (Option.get fs.self_cls)).tparams = []
                            && (match find_field (Option.get fs.self_cls) f with
                                | Some fld ->
                                  let x = unwiden (check_expr fs value) in
                                  not (Implicit.mentions_placeholder fld.fty || Implicit.mentions_placeholder x.ty)
                                  && fld.fty <> TAny && not (assignable ~target:fld.fty x.ty)
                                  && not (member_of_union ~target:fld.fty x.ty)
                                | None -> false) ->
    (* an implicit __init__'s second instance that assigns another type: the field is their join
       (T | None, a common base class), else the class would be generic *)
    let c = Option.get fs.self_cls in
    let fld = Option.get (find_field c f) in
    let t = (unwiden (check_expr fs value)).ty in
    (match Implicit.join fld.fty t with
     | Some j when not (equal_ty j fld.fty) ->
       Implicit.set_partial ("field@" ^ (generic_of c).cmod ^ "." ^ c.cname ^ "." ^ f ^ "#join") (ty_name j);
       raise Implicit.Restart
     | _ -> ());
    let classy = function TClass k | TOptional (TClass k) -> not k.cbuiltin | _ -> false in
    if classy t && classy fld.fty then
      error loc "field %s of %s gets %s here, and %s from another call: their classes have no common base but object, which mypy would join them to and Snakehead does not infer (a compile-time difference); add a hint, e.g. `self.%s: %s | %s = ...`"
        f c.cname (ty_name t) (ty_name fld.fty) f (ty_name fld.fty) (ty_name t);
    error loc "field %s of %s gets %s here, and %s from another call: Snakehead infers one type for a field, and these have no join (a common base class or T | None); add a hint, e.g. `self.%s: %s | %s = ...`"
      f c.cname (ty_name t) (ty_name fld.fty) f (ty_name fld.fty) (ty_name t)
  | A.Attribute (_, f) -> assign_field fs loc target f value
  | A.Subscript (v, { desc = A.Slice (lo, hi, st); _ }) -> assign_slice fs loc v lo hi st value
  | A.Subscript _ -> assign_item fs loc target value
  | A.Tuple names | A.List names -> assign_unpack fs loc names value
  | _ -> error loc "unsupported assignment target"

(* CPython's text for a store to a property without a setter (assignment or setattr) *)
and no_setter_text (m : meth) (obj : expr) =
  let cls = match obj.ty with TClass k | TOptional (TClass k) -> (generic_of k).cname | _ -> m.mcls.cname in
  Printf.sprintf "property '%s' of '%s' object has no setter" m.mname cls

(* A property a script may assign: one with a setter (a host class's, by its stub) *)
and settable_host_property (c : cls) f =
  match find_method c f with Some m -> is_property m && property_setter m <> None | None -> false

(* A value whose evaluation runs no code (a constant, a name): it may be evaluated after the
   object it is stored into *)
and a_runs_nothing (v : A.expr) =
  match v.desc with
  | A.Constant _ | A.Name _ -> true
  | A.UnaryOp (_, x) -> a_runs_nothing x
  | _ -> false

(* obj.f = v of a field declared already *)
and assign_field fs loc (target : A.expr) f (value : A.expr) =
  no_const_target fs loc target;
  match target.desc with
  | A.Attribute (b, "default_factory") when not (Stdmods.in_std_module ()) && Dunders.as_dict (check_expr fs b).ty <> None ->
    (* a defaultdict's factory: what its repr shows of it changes with it (Dunders.shown_param) *)
    let tmp = Hidden.prop_object b.loc in
    let x = Hidden.prop_value value.loc in
    let factory = { target with desc = A.Attribute (a_name tmp b.loc, "default_factory") } in
    let shown = match value.desc with
      | A.Name n when class_as_callable fs n -> A.mk (A.Constant (A.Str (class_text fs n))) value.loc
      | A.Attribute (o, "default_factory") when Dunders.is_path o && Dunders.as_dict (check_expr fs o).ty <> None ->
        A.mk (A.Attribute (o, "_shown")) value.loc
      | _ -> A.mk (A.Constant (A.Str "<function>")) value.loc in
    (* v first, then obj *)
    let t = check_expr_ fs target in
    let fty = match t.e with NotNone (y, _) -> y.ty | _ -> t.ty in
    let v = expect_ty value.loc ~target:fty (check_expr fs ~expected:fty value) in
    let var = declare_var fs loc x fty in
    let hold = mk_stmt (Assign (var, v)) loc in
    let text = check_stmt fs (a_assign Hidden.shown_text shown loc) in
    let held = check_stmt fs (a_assign tmp b loc) in
    let set = assign_field_ fs loc factory f (a_name x value.loc) in
    let set_text = assign_field_ fs loc { target with desc = A.Attribute (a_name tmp b.loc, "_shown") } "_shown" (a_name Hidden.shown_text value.loc) in
    fs.narrowed <- drop_field f fs.narrowed;
    (hold :: text) @ held @ set @ set_text
  | _ -> assign_field_ fs loc target f value

(* what typed code gives to an Any of dynamic code (a parameter, an object's field): boxed as that code boxes it *)
and given_to_dynamic fs (a : A.expr) =
  let x = match a.desc with
    | A.Lambda (ps, _) -> check_expr fs ~expected:(TFunc (List.map (fun _ -> TAny) ps.args, TAny)) a
    (* a list of tuples ([(1, "a"), (2, "b")]): each boxed as a tuple passed alone is *)
    | A.List ((_ :: _) as elts) when List.for_all (fun (e : A.expr) -> match e.desc with A.Tuple _ -> true | _ -> false) elts ->
      mk (ListLit (List.map (fun (e : A.expr) -> let y = check_expr fs e in for_dynamic (fun () -> to_any e.loc y)) elts)) (TList TAny) a.loc
    | A.List _ | A.Dict _ -> check_expr fs ~expected:TAny a
    | _ -> as_bound (check_expr fs a) in
  for_dynamic (fun () -> to_any a.loc x)

and assign_field_ fs loc (target : A.expr) f (value : A.expr) =
  let one s = [ mk_stmt s loc ] in
  let t = match target.desc with
    | A.Attribute (b, _) when (match (check_expr_ fs b).ty with TClass c -> has_class_value c f | _ -> false) ->
      let b = check_expr fs b in
      let c = match b.ty with TClass c -> c | _ -> assert false in
      let fld = Option.get (find_field c f) in
      mk (Field (b, c, fld)) (member_ty c fld.fty) loc
    | _ -> check_expr_ fs target in
  (* the field itself, not what a narrowing reads it as *)
  let t = match t.e with
    | NotNone (x, _) | UnionGet (({ e = Field _; _ } as x), _) | NarrowedAs (x, _, None, _)
    | Call (Builtin { bk = AnyGet _; _ }, [ ({ e = Field _; _ } as x) ], _) -> x
    | _ -> t in
  let prop_set () =
    match t.e with
    | Call (Builtin { bk = Dyn _; _ }, [ obj ], _) ->
      if f = "__class__" || f = "__dict__" then error loc "assigning %s is not supported: an object keeps the class and the fields it was made with" f;
      let x = as_bound (check_any fs value) in
      one (ExprStmt (dyn_ordered ("setattr:" ^ f) TNone loc [ obj; x ] [ 1; 0 ]))
    | Call (Method m, [ obj ], _) ->
      let setter = Option.get (property_setter m) in
      let pty = member_ty (match obj.ty with TClass c -> c | _ -> m.mcls) m.msig.ret in
      let hinted = match List.rev setter.msig.params with p :: _ -> hinted_var p.pvar | [] -> false in
      let x = into hinted (fun () -> expect_ty value.loc ~target:pty (check_expr fs ~expected:pty value)) in
      one (ExprStmt (mk (Call (Method setter, [ obj; x ], [ 1; 0 ])) TNone loc))   (* v, then obj *)
    | _ -> assert false in
  match t.e with
  (* a named tuple's (but in the __init__ written for it): refused when it runs, as CPython's *)
  | Field (obj, c, _) when is_namedtuple c && dynamic_now () && not (fs.in_init && obj.e = Self) ->
    let x = as_bound (check_expr fs value) in
    one (ExprStmt (for_dynamic (fun () -> dyn_ordered ("setattr:" ^ f) TNone loc [ obj; x ] [ 1; 0 ])))
  | Field (obj, c, fld) ->
    if c.frozen then error loc "%s is frozen" c.cname;
    let fty = member_ty c fld.fty in
    (* the value first, under what holds before the assignment (`self.n = self.n + 1`) *)
    let written = hinted_field c fld in
    let x = if fty = TAny && not (dynamic_now ()) && Hashtbl.mem dynamic_mods c.cmod then given_to_dynamic fs value
      else into ~who:(Attr fld.fname) written (fun () -> check_expr fs ~expected:fty value) in
    fs.narrowed <- drop_field f fs.narrowed;
    let given = x.ty in
    let x = into ~who:(Attr fld.fname) written (fun () -> expect_ty value.loc ~target:fty x) in
    (* `self.kids = []`: the field holds a list until something may change it (each read of it
       checked again, as after `if self.kids is not None`) *)
    (match (narrow_key t, assigned_narrowing fty given) with
     | Some id, Some n -> fs.narrowed <- (id, n) :: fs.narrowed
     | _ -> ());
    (* through a field tested `is not None` that is None again: CPython's AttributeError of a store *)
    let obj = match obj.e with
      | NotNone (y, Attr a) -> { obj with e = NotNone (y, AttrStore a) }
      | NarrowedAs (y, d, None, Attr a) -> { obj with e = NarrowedAs (y, d, None, AttrStore a) }
      | _ -> obj in
    one (SetField (obj, c, fld, x))
  | Call (Builtin { bk = Dyn _; _ }, [ _ ], _) -> prop_set ()   (* o.f = v of an Any o *)
  | Call (Method m, [ obj ], _) when is_property m && property_setter m <> None ->
    (* a property with a setter: a call of the setter on the object (a host's: a host method call).
       CPython evaluates v before obj; a method's receiver comes first here, so a value that
       runs code goes into a local before an object that is not a name *)
    (match obj.e with
     | Local _ | Self -> prop_set ()
     | _ when a_runs_nothing value -> prop_set ()
     | _ ->
       let tmp = Hidden.prop_value value.loc in
       let pty = member_ty (match obj.ty with TClass c -> c | _ -> m.mcls) m.msig.ret in
       let x = expect_ty value.loc ~target:pty (check_expr fs ~expected:pty value) in
       let var = declare_var fs loc tmp pty in
       let held = mk_stmt (Assign (var, x)) loc in   (* (first: statements are placed by their ids) *)
       held :: assign_field fs loc target f (a_name tmp value.loc))
  | Call (Method m, [ obj ], _) when is_property m ->
    error loc "%s is a read-only property of %s: it cannot be assigned (CPython: AttributeError: %s)" m.mname (property_owner m) (no_setter_text m obj)
  | Call (Builtin { info = { bcall = CFunc "snakehead::exception_traceback_read"; _ }; _ }, [ obj ], _) -> (
    (* e.__traceback__ = tb (SPEC.md 4.2): e.with_traceback(tb), the value first as CPython
       evaluates it, so the object must be a name *)
    match obj.e, obj.ty with
    | (Local _ | Self), TClass c ->
      let x = check_expr fs ~expected:(TOptional TTraceback) value in
      (match x.ty with
       | TTraceback | TOptional TTraceback | TNone -> ()
       | t -> error x.loc "__traceback__ takes a traceback or None, not %s" (ty_name t));
      one (ExprStmt (call_rt (runtime ~allocates:nothing ~level:Heap ~writes:true ~escape:ArgsPassed (CFunc "snakehead::with_traceback")) (TClass c) loc [ obj; x ]))
    | _ -> error loc "assign __traceback__ of a name here (e.__traceback__ = tb), or call with_traceback()")
  | Call (Builtin { info = { bcall = CFunc "snakehead::traceback_next"; _ }; _ }, _, _) ->
    error loc "a traceback's tb_next cannot be assigned (it is read-only here, SPEC.md 4.2)"
  | _ when Cdata_check.is_place t -> Cdata_check.store (fun ?expected a -> check_expr fs ?expected a) loc t value   (* a C struct's member *)
  | _ -> fs.narrowed <- drop_field f fs.narrowed; error loc "unsupported assignment target"

(* xs[a:b] = ys, xs[a:b:c] = ys *)
and assign_slice fs loc (v : A.expr) lo hi st (value : A.expr) =
  let one s = [ mk_stmt s loc ] in
  (* xs[a:b] = ys, xs[a:b:c] = ys: ys first, then xs and the bounds, as CPython evaluates them *)
  let l = check_expr fs v in
  match l.ty with
  | TAny when dynamic_now () ->
    let x = as_bound (check_any fs value) in
    one (ExprStmt (dyn_ordered "setslice" TNone loc ((l :: dyn_slice_bounds fs loc lo hi st) @ [ x ]) [ 4; 0; 1; 2; 3 ]))
  | TList _ ->
    let lo = slice_bound fs lo and hi = slice_bound fs hi in
    let st = Option.map (fun (s : A.expr) -> let x = check_expr fs s in if x.ty <> TInt then error s.loc "a slice step must be an int"; x) st in
    let x = into_elements l (fun () -> expect_ty value.loc ~target:l.ty (check_expr fs ~expected:l.ty value)) in
    let args = [ l; lo; hi ] @ Option.to_list st @ [ x ] in
    let n = List.length args in
    one (ExprStmt (call_rt_ (method_fact ~allocates:(Some "replaces part of a list, which can allocate") ~writes:true ~fails:true "set_slice") TNone loc args ((n - 1) :: List.init (n - 1) Fun.id)))
  | TByteArray ->
    let lo = slice_bound fs lo and hi = slice_bound fs hi in
    let st = Option.map (fun (s : A.expr) -> let x = check_expr fs s in if x.ty <> TInt then error s.loc "a slice step must be an int"; x) st in
    let x = Bytes_check.byte_like (fun ?expected a -> check_expr fs ?expected a) "assigning to a slice of a bytearray" value in
    let args = [ l; lo; hi ] @ Option.to_list st @ [ x ] in
    let n = List.length args in
    one (ExprStmt (call_rt_ (method_fact ~allocates:(Some "replaces part of a bytearray, which can allocate") ~writes:true ~fails:true "set_slice") TNone loc args ((n - 1) :: List.init (n - 1) Fun.id)))
  | TArray _ -> one (ExprStmt (Array_check.set_slice (fun ?expected a -> check_expr fs ?expected a) loc l (array_bounds fs lo hi st) value))
  | TStr -> error loc "str is immutable"
  | TBytes -> error loc "a bytes cannot be changed (CPython: TypeError); a bytearray can"
  | t when Cdata_check.is_cdata t ->
    one (ExprStmt (Cdata_check.store_slice (fun ?expected a -> check_expr fs ?expected a) loc l lo hi st value))
  | TClass c when Dunders.find l.ty "__setitem__" <> None ->
    one (ExprStmt (dunder fs loc l c "__setitem__" [ A.mk (A.Slice (lo, hi, st)) loc; value ] ~order:[ 2; 0; 1 ]))
  | t -> error loc "assigning to a slice of a %s is not supported" (ty_name t)

(* d[k] = v, xs[i] = v *)
and assign_item fs loc (target : A.expr) (value : A.expr) =
  let one s = [ mk_stmt s loc ] in
  match target.desc with
  | A.Subscript (dv, kx) when (match (check_expr fs dv).ty with TClass c -> is_typeddict c | _ -> false) ->
    (* d["k"] = v of a TypedDict: its field (a key not required is added, last, if missing) *)
    let d = check_expr fs dv in
    let c = match d.ty with TClass c -> c | _ -> assert false in
    let f, i = td_key c kx in
    let t = member_ty c f.fty in
    let x = into true (fun () -> expect_ty value.loc ~target:t (check_expr fs ~expected:t value)) in   (* (a TypedDict's are written) *)
    let obj = if td_required c f.fname then d
      else call_rt (td_fact ~level:Heap ~writes:true "snakehead::key_add") d.ty loc [ d; mk (Int (Int64.of_int i)) TInt loc ] in
    one (SetField (obj, c, f, x))
  | A.Subscript (dv, kx) when Dunders.find (check_expr fs dv).ty "__setitem__" <> None ->
    (* o[k] = v: v first, then o, then k *)
    let d = check_expr fs dv in
    let c = match d.ty with TClass c -> c | _ -> assert false in
    one (ExprStmt (dunder fs loc d c "__setitem__" [ kx; value ] ~order:[ 2; 0; 1 ]))
  | A.Subscript (dv, _) when Dunders.find (check_expr fs dv).ty "__getitem__" <> None ->
    error loc "%s has no __setitem__ (CPython raises TypeError)" (ty_name (check_expr fs dv).ty)
  | A.Subscript (dv, kx) when (match (check_expr fs dv).ty with TList _ | TByteArray -> is_slice_object fs kx | _ -> false) ->
    (* xs[k] = v of a slice object k: v first. A step of 1 replaces the part by any number of items *)
    let l = check_expr fs dv in
    let x = check_expr fs ~expected:l.ty value in
    let v = new_var (Hidden.stored value.loc) x.ty in
    Hashtbl.replace fs.vars v.vname v;
    let first = mk_stmt (Assign (v, x)) loc in
    let pre, part = sliced_by fs loc l kx in
    let st s = { A.s; sloc = loc } in
    let to_ (t : A.expr) = st (A.Assign ([ t ], a_name v.vname value.loc)) in
    (match part.desc with
     | A.Subscript (whole, ({ desc = A.Slice (lo, hi, Some by); _ } as sl)) ->
       let plain = { part with desc = A.Subscript (whole, { sl with desc = A.Slice (lo, hi, None) }) } in
       (first :: pre) @ check_stmt fs (st (A.If (a_cmp by A.Eq (a_int 1 loc) loc, [ to_ plain ], [ to_ part ])))
     | _ -> assert false)
  | _ ->
  let t = check_expr_ fs target in
  match t.e with
  | Call (Builtin { bk = Dyn "getitem"; _ }, [ v; k ], _) ->
    (* v[k] = x of an Any v: x first, then v, then k *)
    let x = as_bound (check_any fs value) in
    one (ExprStmt (dyn_ordered "setitem" TNone loc [ v; k; x ] [ 2; 0; 1 ]))
  | Index (l, i) when (match l.ty with TDict _ -> true | _ -> false) ->
    (* a new key is kept: a fixed-width one asks for int(x) (check_subscript reads it) *)
    let x, i = into_elements l (fun () ->
        let i = match l.ty with TDict (k, _) -> expect_ty i.loc ~target:k i | _ -> i in
        let x = check_expr fs ~expected:t.ty value in
        (expect_ty value.loc ~target:t.ty x, i)) in
    (* d[k] = v: v first, then d, then k *)
    one (ExprStmt (call_builtin_ DictSet TNone loc [ l; i; x ] [ 2; 0; 1 ]))
  | _ when Cdata_check.is_place t -> Cdata_check.store (fun ?expected a -> check_expr fs ?expected a) loc t value
  | Index ({ ty = TStr; _ }, _) -> error loc "str is immutable"
  | Index ({ ty = TBytes; _ }, _) -> error loc "a bytes cannot be changed (CPython: TypeError); a bytearray can"
  | Index ({ ty = TTupleOf _; _ }, _) -> error loc "a tuple cannot be changed"
  | Index (({ ty = TArray elt; _ } as l), i) ->
    one (SetIndex (l, i, Array_check.value (fun ?expected a -> check_expr fs ?expected a) elt value))
  | Index (l, i) ->
    let x = into_elements l (fun () -> expect_ty value.loc ~target:t.ty (check_expr fs ~expected:t.ty value)) in
    one (SetIndex (l, i, x))
  | _ -> error loc "unsupported assignment target"

(* a, b = t: a tuple unpacked into names; into other targets through hidden names *)
and assign_unpack fs loc (names : A.expr list) (value : A.expr) =
  let is_name (n : A.expr) = match n.desc with A.Name _ -> true | _ -> false in
  match List.find_opt (fun (n : A.expr) -> match n.desc with A.Starred _ -> true | _ -> false) names with
  | Some _ -> assign_starred fs loc names value
  | None when List.for_all is_name names -> assign_unpack_names fs loc names value
  | None ->
    (* self.x, self.y = v; xs[i], xs[j] = xs[j], xs[i]; a, (b, c) = v: as CPython does it, v
       first (unpacked into hidden names), then each target from left to right, its own
       operands (an object, an index) evaluated when it is assigned *)
    (* (named from each target's place: a nested tuple's own targets get other names) *)
    let tmps = List.mapi (fun k (n : A.expr) -> (Hidden.unpacked n.loc k, n)) names in
    List.iter (fun (t, _) -> Hashtbl.replace fs.local_names t ()) tmps;
    let unpack = { A.s = A.Assign ([ A.mk (A.Tuple (List.map (fun (t, (n : A.expr)) -> a_name t n.loc) tmps)) loc ], value); sloc = loc } in
    let first = check_stmt fs unpack in
    first @ List.concat_map (fun (t, (n : A.expr)) -> assign_part fs loc n (a_name t n.loc)) tmps

(* One target of an unpacking, given its part [x] of the value. *)
and assign_part fs loc (n : A.expr) (x : A.expr) =
  match n.desc with
  | A.Name nm when fs.comp_state <> None ->
    (* a comprehension's target: its own scope (declare_var), as the plain names' are,
       never the enclosing function's local of that name *)
    let x = unwiden (check_expr fs x) in
    let v = declare_var fs n.loc nm x.ty in
    [ mk_stmt (Assign (v, x)) loc ]
  | _ -> check_stmt fs { A.s = A.Assign ([ n ], x); sloc = loc }

(* a, *rest, z = v: v in a hidden name (a list as it is, another iterable as the list of its
   items, as CPython takes them all), its length tested, then each target's part of it: an item,
   and for the starred one the list of the items left. A tuple's items are known when compiling.
   The parts go straight to targets that are all names; else into hidden names first, since a
   store to a field or an item may change the list. *)
and assign_starred fs loc (names : A.expr list) (value : A.expr) =
  let star (n : A.expr) = match n.desc with A.Starred _ -> true | _ -> false in
  let targets = List.map (fun (n : A.expr) -> match n.desc with A.Starred x -> x | _ -> n) names in
  let count = List.length names - 1 in   (* the values the other targets need *)
  let before = Option.get (List.find_index star names) in
  (match List.filter star names with _ :: s :: _ -> error s.loc "multiple starred expressions in assignment" | _ -> ());
  let whole = Hidden.unpacked_whole (List.hd names).loc in
  Hashtbl.replace fs.local_names whole ();
  let v = a_name whole value.loc in
  let set x = check_stmt fs { A.s = A.Assign ([ v ], x); sloc = loc } in
  let as_list (x : A.expr) = a_call (Hidden.builtin "list") [ x ] x.loc in
  let ty () = (Option.get (lookup_local fs whole)).vty in
  let first = match value.desc with
    | A.Call ({ desc = A.Name "range"; _ }, _, _) when builtin_name fs "range" -> set (as_list value)
    | _ -> set value in
  let int_at k (l : A.loc) = if k >= 0 then a_int k l else A.mk (A.UnaryOp (A.USub, a_int (-k) l)) l in
  let item v k (l : A.loc) = A.mk (A.Subscript (v, int_at k l)) l in
  let of_list v =
    let l = value.loc in
    let len = a_call (Hidden.builtin "len") [ v ] l in
    let short =
      if count = 0 then []
      else
        let text = [ A.mk (A.Constant (A.Str (Printf.sprintf "not enough values to unpack (expected at least %d, got " count))) l;
                     A.mk (A.FormattedValue (len, -1, None)) l; A.mk (A.Constant (A.Str ")")) l ] in
        let raise_ = { A.s = A.Raise (Some (a_call (Hidden.builtin "ValueError") [ A.mk (A.JoinedStr text) l ] l), None); sloc = loc } in
        check_stmt fs (a_if (a_cmp len A.Lt (a_int count l) l) [ raise_ ] [] loc) in
    let after k = k - (count + 1) in   (* a target after the star: its item from the end *)
    let part k (n : A.expr) =
      if k < before then item v k n.loc
      else if k > before then item v (after k) n.loc
      else
        let stop = if before = count then None else Some (int_at (after before + 1) n.loc) in
        let start = if before = 0 then None else Some (a_int before n.loc) in
        A.mk (A.Subscript (v, A.mk (A.Slice (start, stop, None)) n.loc)) n.loc in
    (short, part) in
  let checks, part = match ty () with
    | TClass c when is_namedtuple c || is_frame_summary c ->
      error value.loc "starred unpacking of a %s is not supported yet: name its fields" c.cname
    | TTuple ts ->
      let n = List.length ts in
      if n < count then error loc "not enough values to unpack (expected at least %d, got %d)" count n;
      ([], fun k (t : A.expr) ->
          if k < before then item v k t.loc
          else if k > before then item v (n - (count + 1) + k) t.loc
          else A.mk (A.List (List.init (n - count) (fun j -> item v (before + j) t.loc))) t.loc)
    | TList _ -> of_list v
    | TStr -> error value.loc "unpacking a str is rejected by mypy --strict (str-unpack): unpack list(s)"
    | TAny when dynamic_now () ->
      (* CPython's errors at run time; a tuple of the items, the starred one's a list *)
      let x = dyn (Printf.sprintf "unpack:%d*%d" before (count - before)) (TTuple (List.map (fun _ -> TAny) names)) loc
          [ check_expr fs v ] in
      let parts = Hidden.unpacked_parts (List.hd names).loc in
      Hashtbl.replace fs.local_names parts ();
      let var, x = assign_var fs loc parts x in
      ([ mk_stmt (Assign (var, x)) loc ], fun k (t : A.expr) -> A.mk (A.Subscript (a_name parts value.loc, a_int k t.loc)) t.loc)
    | _ ->
      let items = Hidden.unpacked_parts (List.hd names).loc in
      Hashtbl.replace fs.local_names items ();
      let made = check_stmt fs { A.s = A.Assign ([ a_name items value.loc ], as_list v); sloc = loc } in
      let checks, part = of_list (a_name items value.loc) in
      (made @ checks, part) in
  let parts = List.mapi (fun k t -> (t, part k t)) targets in
  let all_names = List.for_all (fun (t : A.expr) -> match t.desc with A.Name _ -> true | _ -> false) targets in
  first @ checks
  @ if all_names then List.concat_map (fun (t, x) -> assign_part fs loc t x) parts
  else begin
    let held = List.mapi (fun k ((t : A.expr), x) -> (Hidden.unpacked t.loc k, t, x)) parts in
    List.iter (fun (h, _, _) -> Hashtbl.replace fs.local_names h ()) held;
    let holds = List.concat_map (fun (h, (t : A.expr), x) -> check_stmt fs { A.s = A.Assign ([ a_name h t.loc ], x); sloc = loc }) held in
    holds @ List.concat_map (fun (h, (t : A.expr), _) -> assign_part fs loc t (a_name h t.loc)) held
  end

(* `a = b = v`: v evaluated once, then assigned to each target from left to right (a constant
   is assigned as itself) *)
and assign_chained fs loc (targets : A.expr list) (value : A.expr) =
  let constant = match value.desc with
    | A.Constant _ | A.UnaryOp ((A.USub | A.UAdd), { desc = A.Constant _; _ }) -> true
    | _ -> false in
  if constant then List.concat_map (fun t -> check_stmt fs { A.s = A.Assign ([ t ], value); sloc = loc }) targets
  else begin
    let container = match value.desc with
      | A.List _ | A.Dict _ | A.Set _ | A.Call ({ desc = A.Name ("list" | "dict" | "set"); _ }, _, _) -> true | _ -> false in
    (match value.desc with
     | A.List [] | A.Dict ([], []) | A.Call ({ desc = A.Name ("list" | "dict" | "set"); _ }, [], []) when not (dynamic_now ()) ->
       error value.loc "a = b = [] (one empty container for several targets) is not supported: give each its own, or annotate a first and write b = a"
     | _ -> ());
    let tmp = Hidden.chained loc in
    Hashtbl.replace fs.local_names tmp ();
    let kept =
      (* (where types are inferred: a display that a target takes as an Any is made as one, no copy of it) *)
      let rec display (e : A.expr) = match e.desc with
        | A.List _ | A.Dict _ | A.Set _ | A.Tuple _ | A.ListComp _ | A.DictComp _ | A.SetComp _ -> true
        | A.BinOp (a, A.Mult, b) -> display a || display b
        | _ -> container in
      if (if mixed_now () then display value && List.exists (takes_any fs) targets else dynamic_now () && container) then A.AnnAssign (a_name tmp value.loc, A.mk (A.Name "Any") { value.loc with line = 0 }, Some value, true)
      else A.Assign ([ a_name tmp value.loc ], value) in
    List.concat_map (check_stmt fs)
      ({ A.s = kept; sloc = loc }
       :: List.map (fun (t : A.expr) -> { A.s = A.Assign ([ t ], a_name tmp value.loc); sloc = loc }) targets)
  end

(* a, b = v of a value whose length is known only when the program runs (a list, s.split("x"),
   range(3)): its items in hidden names, counted before the first name is assigned, with CPython's
   ValueErrors. A list, a tuple[T, ...] and a dict tell their length; of any other iterable one item
   more than the names is taken, as CPython takes it. *)
and unpack_counted fs loc (names : A.expr list) (l : A.loc) value =
  let count = List.length names in
  let whole = Hidden.unpacked_whole (List.hd names).loc and items = Hidden.unpacked_parts (List.hd names).loc in
  let str s = A.mk (A.Constant (A.Str s)) l in
  let hold name (x : expr) =
    Hashtbl.replace fs.local_names name ();
    let v = declare_var fs l name x.ty in
    mk_stmt (Assign (v, x)) loc in
  let len n = a_call (Hidden.builtin "len") [ a_name n l ] l in
  let fault test text =
    check_stmt fs (a_if test [ { A.s = A.Raise (Some (a_call (Hidden.builtin "ValueError") [ text ] l), None); sloc = loc } ] [] loc) in
  let got what n = A.mk (A.JoinedStr [ str (Printf.sprintf "%s values to unpack (expected %d, got " what count); A.mk (A.FormattedValue (len n, -1, None)) l; str ")" ]) l in
  let short n = fault (a_cmp (len n) A.Lt (a_int count l) l) (got "not enough" n) in
  let long n told = fault (a_cmp (len n) A.Gt (a_int count l) l) (if told then got "too many" n else str (Printf.sprintf "too many values to unpack (expected %d)" count)) in
  (* the first items of an iterable, by a loop that ends one past the names *)
  let taken (it : A.expr) elt =
    let one = Hidden.part "item" l in
    let made = hold items (mk (ListLit []) (TList elt) l) in
    let append = { A.s = A.Expr (A.mk (A.Call (A.mk (A.Attribute (a_name items l, "append")) l, [ a_name one l ], [])) l); sloc = loc } in
    let enough = a_if (a_cmp (len items) A.Gt (a_int count l) l) [ { A.s = A.Break; sloc = loc } ] [] loc in
    let loop = check_stmt fs { A.s = A.For (a_name one l, it, [ append; enough ], []); sloc = loc } in
    let s = short items in
    let t = long items false in
    ((made :: loop) @ s @ t, items) in
  let first, from =
    match value with
    | `Range it -> taken it TInt
    | `Value (x : expr) -> (
      let held = hold whole x in
      match x.ty with
      | TList _ | TTupleOf _ -> let s = short whole in let t = long whole true in ((held :: s) @ t, whole)
      | TDict (k, _) ->
        let s = short whole in
        let t = long whole true in
        let taken, from = taken (a_name whole l) k in
        ((held :: s) @ t @ taken, from)
      | t ->
        let elt = match t with
          | TDictView (w, k, v) -> dview_elt w k v
          | TSet t | TFrozenSet t | TIter t | TGen (t, _, _) -> t
          | _ -> assert false in
        let taken, from = taken (a_name whole l) elt in
        (held :: taken, from)) in
  let parts = List.concat (List.mapi (fun k (n : A.expr) -> assign_part fs loc n (A.mk (A.Subscript (a_name from l, a_int k n.loc)) n.loc)) names) in
  first @ parts

and assign_unpack_names fs loc (names : A.expr list) (value : A.expr) =
  (* a, _, _, b = v: a name's last value stays, the others go to hidden names *)
  let names = List.mapi (fun i (n : A.expr) ->
      match n.desc with
      | A.Name x when List.exists (fun (m : A.expr) -> m.desc = A.Name x) (List.filteri (fun j _ -> j > i) names) -> a_name (Hidden.unpacked n.loc i) n.loc
      | _ -> n) names in
  let one s = [ mk_stmt s loc ] in
  match value.desc with
  | A.Call ({ desc = A.Name "range"; _ }, _, _) when builtin_name fs "range" && not (dynamic_now ()) -> unpack_counted fs loc names value.loc (`Range value)
  | _ ->
  let x = settle (Raises "cannot unpack non-iterable NoneType object") (check_expr fs value) in
  (* a, b = v of dynamic code: v's values as a tuple of Anys, counted when it runs *)
  let fits (n : A.expr) t = match n.desc with
    | A.Name n -> (match lookup_local fs n with Some v -> equal_ty v.vty t | None -> true)
    | _ -> false in
  let typed_fit = match x.ty with
    | TTuple ts -> List.length ts = List.length names && (not (dynamic_now ()) || List.for_all2 fits names ts)
    | TClass c -> is_namedtuple c | _ -> false in
  let x = if dynamic_now () && not typed_fit && (x.ty = TAny || dyn_boxable [ x ]) then
      let n = List.length names in
      dyn (Printf.sprintf "unpack:%d" n) (TTuple (List.init n (fun _ -> TAny))) loc [ x ]
    else x in
  no_any x "unpacking it";
  let x = match x.ty with
    | TClass c when is_namedtuple c -> as_tuple x   (* a, b = point *)
    (* done, not_done = wait(futures) *)
    | TClass c when (generic_of c).cname = "DoneAndNotDoneFutures" && Hashtbl.find_opt mod_pynames c.cmod = Some "concurrent.futures._base" ->
      let m = Option.get (find_method c "_pair") in
      mk (Call (Method m, [ x ], [ 0 ])) (member_ty c m.msig.ret) loc
    | _ -> x in
  match x.ty with
  | TTuple ts when List.length ts = List.length names ->
    let ns = List.filter_map (fun (n : A.expr) -> match n.desc with A.Name n' -> Some n' | _ -> None) names in
    if List.length (List.sort_uniq compare ns) <> List.length ns then error loc "a name assigned twice in one unpacking is not supported";
    (* a value of another type than its name's (a, b = b, a where a is int | None and b an int): in
       a hidden name first, then assigned as a statement of its own is *)
    let differs (n : A.expr) t = match n.desc with
      | A.Name n' when fs.comp_state = None -> (
        match lookup_local fs n' with Some v -> not (equal_ty v.vty t) | None -> false)
      | _ -> false in
    let held = List.mapi (fun k ((n : A.expr), t) -> if differs n t then Some (Hidden.unpacked n.loc k) else None) (List.combine names ts) in
    let vars =
      List.map2 (fun ((n : A.expr), t) held ->
          match (n.desc, held) with
          | _, Some h -> Hashtbl.replace fs.local_names h (); declare_var fs n.loc h t
          | A.Name n', None -> declare_var fs n.loc n' t
          | _ -> error n.loc "only names are supported when unpacking") (List.combine names ts) held
    in
    let unpack = one (Unpack (vars, x)) in   (* (made first: ids go up in the order statements run) *)
    unpack @ List.concat (List.map2 (fun (n : A.expr) -> Option.fold ~none:[] ~some:(fun h -> assign_part fs loc n (a_name h n.loc))) names held)
  | TClass _ when Dunders.host_container x.ty <> None ->
    (* a host container: its length, then its items, all read before the first name is assigned *)
    let _, len, at = Option.get (Dunders.host_container x.ty) in
    let l = value.loc and count = List.length names in
    let hold name (v : expr) =
      Hashtbl.replace fs.local_names name ();
      let var = declare_var fs l name v.ty in
      (mk_stmt (Assign (var, v)) loc, mk (Local var) v.ty l) in
    let first, o = hold (Hidden.host_container l) x in
    let size = Hidden.host_index l in
    let second, _ = hold size (mk (Call (Method len, [ o ], [ 0 ])) TInt l) in
    let fault op text =
      check_stmt fs (a_if (a_cmp (a_name size l) op (a_int count l) l)
                       [ { A.s = A.Raise (Some (a_call (Hidden.builtin "ValueError") [ text ] l), None); sloc = loc } ] [] loc) in
    let str s = A.mk (A.Constant (A.Str s)) l in
    let short = fault A.Lt (A.mk (A.JoinedStr [ str (Printf.sprintf "not enough values to unpack (expected %d, got " count);
                                                A.mk (A.FormattedValue (a_name size l, -1, None)) l; str ")" ]) l) in
    let long = fault A.Gt (str (Printf.sprintf "too many values to unpack (expected %d)" count)) in
    let items = List.mapi (fun k (n : A.expr) ->
        let s, _ = hold (Hidden.unpacked n.loc k) (mk (Call (Method at, [ o; mk (Int (Int64.of_int k)) TInt l ], [ 0; 1 ])) at.msig.ret l) in s) names in
    let parts = List.concat (List.mapi (fun k (n : A.expr) -> assign_part fs loc n (a_name (Hidden.unpacked n.loc k) n.loc)) names) in
    (first :: second :: short) @ long @ items @ parts
  | TList _ | TTupleOf _ | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TIter _ | TGen _ -> unpack_counted fs loc names value.loc (`Value x)
  | TClass c when is_frame_summary c -> traceback_not_yet ~hint:"read its attributes" loc "unpacking a FrameSummary"
  | _ -> error loc "unpacking needs a tuple of %d values" (List.length names)

(* -- function bodies -------------------------------------------------------------- *)

and make_scope ?(function_scope = false) menv ~self_cls ~ret ~in_init ~gen_elt (params : param list) (body : A.stmt list) =
  let local_names = W.assigned_names body in
  let vars = Hashtbl.create 16 in
  List.iter (fun p -> Hashtbl.replace local_names p.pname (); Hashtbl.replace vars p.pname p.pvar) params;
  (* `global x`: x is the module's variable, read and assigned where it is *)
  List.iter (fun (n, loc) ->
      if List.exists (fun p -> p.pname = n) params then error loc "name '%s' is parameter and global (CPython's SyntaxError: an error when compiling there too)" n;
      Option.iter (fun msg -> error loc "%s (CPython's SyntaxError: an error when compiling there too)" msg) (W.global_misuse body n loc);
      match Hashtbl.find_opt menv.globals n with
      | Some (GVar v) when v.vglobal = Some !cur_mod ->
        Hashtbl.remove local_names n;
        Hashtbl.replace vars n v;
        Hashtbl.replace rebound_vars (!cur_mod, n) ()
      | Some (GConst _) -> error loc "global %s: %s is a Final constant, which cannot be assigned" n n
      | None when (match !top_scope with Some t -> !Implicit.active && t.menv.globals == menv.globals && Hashtbl.mem t.vars n | None -> false) ->
        (* (typed_by_top) *)
        Hashtbl.remove local_names n;
        Hashtbl.replace vars n (Hashtbl.find (Option.get !top_scope).vars n)
      | Some (GVar _) | None ->
        error loc "global %s: %s is not a variable of this module; give it a value at the module's top (%s: T = ...), so that it has a type" n n n
      | Some _ -> error loc "global %s: %s is a function, class or import of the module, not a variable" n n) (W.global_decls body);
  (* the locals a nested function writes with `nonlocal`: known before the body is checked, so
     that a read before the nested def in source order is checked too *)
  let cells = Hashtbl.create 4 in
  if function_scope then
    List.iter (fun n -> if Hashtbl.mem local_names n then Hashtbl.replace cells n ()) (W.nested_nonlocals body);
  let fs = { menv; self_cls; ret; in_init; gen_elt; local_names; cells; vars; scoped = []; unbound = []; narrowed = []; seen = None; loops = 0;
    in_finally = None; handler = [];
    outer = None; captures = []; body_ast = body; param_names = List.map (fun p -> p.pname) params;
    comp_state = None; uses_self = false; nonlocals = []; local_funcs = [] } in
  (* a parameter is this scope's: its cell is made at the start (Decls), so it is boxed now (a
     generator's parameter is left to the def, which rejects sharing one: Box) *)
  List.iter (fun p -> if gen_elt = None && Hashtbl.mem cells p.pname then p.pvar.boxed <- true) params;
  fs

(* [k] checked with the type parameters [tps] in scope; the context of the body being
   checked when this one began (ensure_fields checks an __init__ in the middle of another
   body) is restored after it. *)
and with_body_context menv (tps : A.type_param list) k =
  let saved = (fctx.type_vars, fctx.type_bounds, fctx.type_params, fctx.narrowed_reads) in
  fctx.narrowed_reads <- [];   (* each read is converted in its own statement *)
  fctx.type_vars <- List.map (fun (t : A.type_param) -> t.tname) tps;
  fctx.type_bounds <- type_param_bounds menv tps;
  fctx.type_params <- tps;
  Fun.protect k ~finally:(fun () ->
      let tv, tb, tp, nr = saved in
      fctx.type_vars <- tv; fctx.type_bounds <- tb; fctx.type_params <- tp; fctx.narrowed_reads <- nr)

and check_method menv (c : cls) (m : meth) : stmt list =
  if Class_consts.is_getter m.mname then m.mbody else   (* (const_getter gave it its body) *)
  let fs = make_scope ~function_scope:true menv ~self_cls:(Some c) ~ret:m.msig.ret ~in_init:(m.mname = "__init__") ~gen_elt:None
      m.msig.params m.mast.body in
  if m.mname = "__init__" then init_shape c m.mast.body;
  let saved_class = fctx.cls in
  fctx.cls <- Some c;
  (* a generic method's type parameters, and its class's *)
  Fun.protect ~finally:(fun () -> fctx.cls <- saved_class) (fun () -> Type_args.within_repr c m.mname @@ fun () ->
      with_method m @@ fun () -> with_binding (method_binding m) @@ fun () ->
      with_self_type (m.mname <> "__init__" && signature_names_self m.msig) @@ fun () ->
      match (Hashtbl.mem Stdmods.abstract (Stdmods.abstract_key c m.mname), Stdmods.trivial_abstract_body m.mast.body) with
      | true, Some msg ->
        (* an abstract method that only says so: NotImplementedError where it runs (super()) *)
        let loc = m.mloc in
        let c = Exceptions.not_implemented in
        let args = if msg = "" then [] else [ to_any loc (mk (Str msg) TStr loc) ] in
        let x = call_rt (runtime ~allocates:(Some "allocates a NotImplementedError") ~level:Heap ~escape:(ArgsStored "stored in the exception's args")
                           (CFunc "snakehead::exception_with<snakehead::NotImplementedError>")) (TClass c) loc args in
        [ mk_stmt (Raise (Some x, None)) loc ]
      | _ ->
        let run ?(soft = false) () =
          let saved_ops = !soft_ops and saved_rel = !soft_relaxed in
          soft_ops := soft;
          if soft then soft_relaxed := false;
          let finish () =
            let rel = !soft_relaxed in
            soft_ops := saved_ops; soft_relaxed := saved_rel; rel in
          let body =
            try with_body_context menv (c.tparams @ m.mast.type_params)
                  (fun () -> share_targets (check_block fs m.mast.body))
            with e -> ignore (finish ()); raise e in
          (body, finish ()) in
        let constrained_of tps =
          let bounds = type_param_bounds menv tps in
          List.filter_map (fun (t : A.type_param) ->
              match List.assoc_opt t.tname bounds with Some (TConstraints ts) -> Some (t.tname, ts) | _ -> None) tps in
        let cconstrained = constrained_of c.tparams in
        let mconstrained = constrained_of m.mast.type_params in
        let inside (l : A.loc) = l.line >= m.mloc.line && l.line <= m.mloc.end_line in
        let restore (cl, mc, inst) =
          mctx.closures <- cl; mctx.method_closures <- mc; pctx.instances <- inst in
        (* the method's own type parameters that are not constrained: template parameters of
           every combination *)
        let mkeep = List.filter (fun (t : A.type_param) -> not (List.mem_assoc t.tname mconstrained)) m.mast.type_params in
        let numeric = List.exists (fun (_, ts) -> Types.is_numeric ts) (cconstrained @ mconstrained) in
        if c.tparams <> [] && numeric && (List.length cconstrained <> List.length c.tparams || (mconstrained <> [] && mkeep <> [])) then
          error m.mloc "a type parameter bound by Numeric beside one that is no list of types, in a generic class, is not supported yet: make it the class's only type parameter";
        if c.tparams <> [] && cconstrained = [] && mconstrained <> [] then begin
          (* a method's own constrained type parameters on a generic class none of whose
             type parameters is constrained: checked once per combination of the method's, the
             class's parameters left as they are (each combination an overload, Lower.decls) *)
          let saved = (mctx.closures, mctx.method_closures, pctx.instances) in
          try fst (run ())
          with Syntax.Diag.Error (l, _) when inside l -> restore saved; monomorphise_method ~keep:mkeep menv c m mconstrained
        end
        else if c.tparams <> [] then begin
          (* a generic class whose own type parameters are all constrained (and a method's
             own ones, if it has any, all constrained or none). The class's fields are
             found with the type parameters as they are (an operator of a constrained one with a
             constant keeps it, soft_ops); a body that needs such an operator is checked once per
             combination of the constrained parameters, each an explicit specialisation of the
             member template (with the method's own unconstrained parameters still template
             parameters). A generic class with only some parameters constrained cannot be
             specialised so (C++ has no partial specialisation of a member), nor a method with
             only some of its own constrained on a constrained class: it stays a template and is
             rejected where it needs a per-type operation. *)
          if List.length cconstrained <> List.length c.tparams
             || (mconstrained <> [] && mkeep <> []) then fst (run ())
          else begin
            let saved = (mctx.closures, mctx.method_closures, pctx.instances) in
            let saved_fields = c.fields in
            let body, relaxed =
              if numeric then (None, true) else
              try let b, rel = run ~soft:true () in (Some b, rel)
              with Syntax.Diag.Error (l, _) when inside l -> (None, true) in
            let note () = if m.mname = "__init__" then note_field_hints c saved_fields in
            match body with
            | Some b when not relaxed -> note (); b
            | _ ->
              restore saved;
              (* __init__: the fields are found again from the combinations, so that a
                 pass that stopped part way loses none and each field's type is the one every
                 combination gives *)
              let init = m.mname = "__init__" in
              if init then c.fields <- saved_fields;
              let b = monomorphise_method ~discover:init ~keep:mkeep menv c m (cconstrained @ mconstrained) in
              note ();
              b
          end
        end
        else if mconstrained = [] then fst (run ())
        else if List.exists (fun (_, ts) -> Types.is_numeric ts) mconstrained then monomorphise_method ~keep:mkeep menv c m mconstrained
        else begin
          let saved = (mctx.closures, mctx.method_closures, pctx.instances) in
          try fst (run ())
          with Syntax.Diag.Error (l, _) when inside l -> restore saved; monomorphise_method ~keep:mkeep menv c m mconstrained
        end)

(* A generic function whose type parameters are all constrained, checked once per combination
   of the constraints (SPEC.md 3.2, mypy checks it so too):
   each combination is a function of those types (Hir.func.mono), which the lowering writes as
   an explicit specialisation of the function template, so that calls stay as they are. Used
   where the body does not check with the type parameters left as they are: an operator the
   constrained form does not take (`x * 2` on `T: (int, float)`). The function's own body is
   then the instances' bodies one after the other, each starting from the parameters, for the
   passes after the checker (effects, escapes, levels), which see every path. *)
and monomorphise menv (f : func) (cs : (string * ty list) list) (keep : A.type_param list) : stmt list =
  check_combinations f.floc_ f.name cs;
  let instances = Numeric_args.each cs (OFunc f) (fun binding ->
      let rec subst = function TVar n when List.mem_assoc n binding -> List.assoc n binding | t -> map_ty subst t in
      let params = List.map (fun p -> { p with pty = subst p.pty; pvar = same_hint p.pvar (new_var p.pname (subst p.pty)) }) f.fsig.params in
      let fsig = { params; ret = subst f.fsig.ret } in
      (* a generator's element type (and an async def's awaitable) is per combination too *)
      let generator = Option.map subst f.generator in
      (* the type parameters' names read as their types in the body's annotations *)
      let saved = List.map (fun (n, _) -> (n, Hashtbl.find_opt menv.globals n)) binding in
      List.iter (fun (n, t) -> Hashtbl.replace menv.globals n (GAlias t)) binding;
      let body = Fun.protect ~finally:(fun () ->
          List.iter (fun (n, g) -> match g with Some g -> Hashtbl.replace menv.globals n g | None -> Hashtbl.remove menv.globals n) saved)
          (fun () ->
             let fs = make_scope ~function_scope:true menv ~self_cls:None ~ret:fsig.ret ~in_init:false ~gen_elt:generator params f.fast.body in
             with_body_context menv keep (fun () -> for_combination (fun () -> share_targets (check_block fs f.fast.body)))) in
      (* an unconstrained type parameter stays a template parameter of the combination *)
      let g = make_func ?fdoc:f.fdoc ?fcname:f.fcname ?generator ~fmod:f.fmod ~name:f.name ~fsig ~floc:f.floc_ ~body { f.fast with type_params = keep } in
      (List.map snd binding, g)) in
  Implicit.touch ();
  f.mono <- instances;
  Numeric_args.func_body f

(* At most max_combinations combinations of constrained type parameters per function or method:
   each is a specialisation compiled on its own, and their number is the product of the
   constraints' sizes (ten parameters of two types each would be 1024). *)
and check_combinations loc name (cs : (string * ty list) list) =
  let max_combinations = if List.exists (fun (_, ts) -> Types.is_numeric ts) cs then 2 * max_combinations else max_combinations in
  let n = List.fold_left (fun acc (_, ts) -> if acc > max_combinations then acc else acc * List.length ts) 1 cs in
  if n > max_combinations then
    error loc "%s has %s combinations of its constrained type parameters (%s), more than the %d compiled per function: each is a specialisation of its own; constrain fewer parameters, or give some a bound"
      name (if n > max_combinations * 64 then "too many" else string_of_int n)
      (String.concat ", " (List.map (fun (p, ts) -> Printf.sprintf "%s: %d types" p (List.length ts)) cs)) max_combinations

(* The method form of [monomorphise]: a constrained generic method of a non-generic
   class, checked once per combination of its constraints. Each combination is a meth of those
   types (Hir.meth.mmono), which the lowering writes as an explicit specialisation of the
   member template (template <> T C::m<T>(...)); the method's own body is the instances'
   bodies one after the other, as for a function. The class's type parameters are not
   substituted here: a generic class needs the class-template strategy. *)
and monomorphise_method ?(discover = false) ?(keep = []) menv (c : cls) (m : meth) (cs : (string * ty list) list) : stmt list =
  check_combinations m.mloc (c.cname ^ "." ^ m.mname) cs;
  let rec combos = function
    | [] -> [ [] ]
    | (n, ts) :: rest -> List.concat_map (fun t -> List.map (fun c -> (n, t) :: c) (combos rest)) ts in
  let saved_mono = !mono_init in
  mono_init := m.mname = "__init__" && c.tparams <> [];
  Fun.protect ~finally:(fun () -> mono_init := saved_mono) (fun () ->
  if discover then discover_fields menv c m (combos cs);
  let instances = Numeric_args.each cs (OMeth m) (fun binding ->
      (* (the class itself, as its own members name it (Box[T] in Box), is the instance too) *)
      let own_bound = List.exists (fun (t : A.type_param) -> List.mem_assoc t.tname binding) c.tparams in
      let rec subst = function
        | TVar n when List.mem_assoc n binding -> List.assoc n binding
        | TClass k when k == c && own_bound -> TClass (instantiate c (List.map (fun (t : A.type_param) -> subst (TVar t.tname)) c.tparams))
        | t -> map_ty subst t in
      let params = List.map (fun p -> { p with pty = subst p.pty; pvar = same_hint p.pvar (new_var p.pname (subst p.pty)) }) m.msig.params in
      let msig = { params; ret = subst m.msig.ret } in
      (* a generic class's method: self is the instance the combination makes (Box[int]), so
         that a field of a type parameter is read as that combination's type *)
      let self_cls =
        if not (List.exists (fun (t : A.type_param) -> List.mem_assoc t.tname binding) c.tparams) then c
        else instantiate c (List.map (fun (t : A.type_param) -> subst (TVar t.tname)) c.tparams) in
      (* the type parameters the combination leaves as they are: the class's and the
         method's own unconstrained ones *)
      let open_tps = List.filter (fun (t : A.type_param) -> not (List.mem_assoc t.tname binding)) c.tparams @ keep in
      let saved = List.map (fun (n, _) -> (n, Hashtbl.find_opt menv.globals n)) binding in
      List.iter (fun (n, t) -> Hashtbl.replace menv.globals n (GAlias t)) binding;
      let body = Fun.protect ~finally:(fun () ->
          List.iter (fun (n, g) -> match g with Some g -> Hashtbl.replace menv.globals n g | None -> Hashtbl.remove menv.globals n) saved)
          (fun () ->
             let fs = make_scope ~function_scope:true menv ~self_cls:(Some self_cls) ~ret:msig.ret ~in_init:(m.mname = "__init__") ~gen_elt:None params m.mast.body in
             with_body_context menv open_tps (fun () -> for_combination (fun () -> share_targets (check_block fs m.mast.body)))) in
      let g = { m with msig; mbody = body; mast = { m.mast with type_params = keep } } in
      (List.map snd binding, g)) in
  Implicit.touch ();
  m.mmono <- instances;
  Numeric_args.meth_body m)

(* The fields [c]'s __init__ declared without a hint (those after [before]) whose type names a
   type parameter: hints inference writes (generic_field_sites). *)
and note_field_hints (c : cls) (before : field list) =
  if !Implicit.active then begin
    let rec drop k l = if k <= 0 then l else match l with [] -> [] | _ :: tl -> drop (k - 1) tl in
    List.iter (fun (f : field) ->
        if has_type_var f.fty then
          match List.find_opt (fun (k, n, _) -> k == c && n = f.fname) !generic_field_sites with
          | Some (_, _, loc) ->
            Implicit.hints := (!cur_mod, loc, "self." ^ f.fname, f.fty, (match Implicit.current () with Some i -> i.key | None -> "")) :: !Implicit.hints
          | None -> ()) (drop (List.length before) c.fields)
  end;
  generic_field_sites := List.filter (fun (k, _, _) -> k != c) !generic_field_sites

(* The fields a constrained generic class's __init__ declares, found from its combinations:
   each combination is checked with its own field types (int for Box[int]); a field's
   type for the class is the one that gives each combination's type, a type parameter (T) where
   the types follow it, else the type they share. The bodies checked here are dropped
   (monomorphise_method checks each combination again with the class's fields). *)
and discover_fields menv (c : cls) (m : meth) (bindings : (string * ty) list list) =
  let saved_fields = c.fields in
  let saved_closures = (mctx.closures, mctx.method_closures) in
  let per = List.map (fun binding ->
      c.fields <- saved_fields;
      let rec subst = function TVar n when List.mem_assoc n binding -> List.assoc n binding | t -> map_ty subst t in
      let params = List.map (fun p -> { p with pty = subst p.pty; pvar = same_hint p.pvar (new_var p.pname (subst p.pty)) }) m.msig.params in
      let self_cls = instantiate c (List.map (fun (t : A.type_param) -> subst (TVar t.tname)) c.tparams) in
      let saved = List.map (fun (n, _) -> (n, Hashtbl.find_opt menv.globals n)) binding in
      List.iter (fun (n, t) -> Hashtbl.replace menv.globals n (GAlias t)) binding;
      Fun.protect ~finally:(fun () ->
          List.iter (fun (n, g) -> match g with Some g -> Hashtbl.replace menv.globals n g | None -> Hashtbl.remove menv.globals n) saved)
        (fun () ->
           let fs = make_scope ~function_scope:true menv ~self_cls:(Some self_cls) ~ret:(subst m.msig.ret) ~in_init:true ~gen_elt:None params m.mast.body in
           ignore (with_body_context menv [] (fun () -> for_combination (fun () -> share_targets (check_block fs m.mast.body)))));
      let rec drop k l = if k <= 0 then l else match l with [] -> [] | _ :: tl -> drop (k - 1) tl in
      (binding, drop (List.length saved_fields) c.fields)) bindings in
  c.fields <- saved_fields;
  mctx.closures <- fst saved_closures;
  mctx.method_closures <- snd saved_closures;
  let own = List.map (fun (t : A.type_param) -> t.tname) c.tparams in
  (* the type for the class that gives [tys], one per combination *)
  let rec general (tys : (((string * ty) list) * ty) list) : ty option =
    match tys with
    | [] -> None
    | (_, t) :: _ when List.for_all (fun (_, u) -> equal_ty t u) tys -> Some t
    | _ -> (
      match List.find_opt (fun n -> List.for_all (fun (b, u) -> match List.assoc_opt n b with Some a -> equal_ty a u | None -> false) tys) own with
      | Some n -> Some (TVar n)
      | None -> (
        let parts f = List.map (fun (b, u) -> (b, f u)) tys in
        let all p = List.for_all (fun (_, u) -> p u) tys in
        match snd (List.hd tys) with
        | TList _ when all (function TList _ -> true | _ -> false) ->
          Option.map (fun t -> TList t) (general (parts (function TList t -> t | t -> t)))
        | TSet _ when all (function TSet _ -> true | _ -> false) ->
          Option.map (fun t -> TSet t) (general (parts (function TSet t -> t | t -> t)))
        | TOptional _ when all (function TOptional _ -> true | _ -> false) ->
          Option.map (fun t -> TOptional t) (general (parts (function TOptional t -> t | t -> t)))
        | TDict _ when all (function TDict _ -> true | _ -> false) -> (
          match (general (parts (function TDict (k, _) -> k | t -> t)), general (parts (function TDict (_, v) -> v | t -> t))) with
          | Some k, Some v -> Some (TDict (k, v))
          | _ -> None)
        | _ -> None)) in
  let first = match per with (_, fs) :: _ -> fs | [] -> [] in
  let found = List.map (fun (f : field) ->
      let tys = List.map (fun (b, fs) ->
          match List.find_opt (fun (g : field) -> g.fname = f.fname) fs with
          | Some g -> (b, g.fty)
          | None -> error f.floc "field %s of %s is set for some of its type arguments only: set it in every case" f.fname c.cname) per in
      match general tys with
      | Some t -> { f with fty = t }
      | None ->
        let shown = String.concat ", " (List.map (fun (b, t) ->
            Printf.sprintf "%s for %s" (ty_name t) (String.concat ", " (List.map (fun (n, a) -> n ^ "=" ^ ty_name a) b))) tys) in
        error f.floc "field %s of %s gets %s: no one type in terms of %s's type parameters gives each; annotate it (`self.%s: %s = ...`)"
          f.fname c.cname shown c.cname f.fname
          (if List.for_all (fun (_, t) -> t = TInt || t = TFloat) tys then "float" else "...")) first in
  c.fields <- saved_fields @ found

(* How a module function's body is bound: a generator class method's has `cls`, the class of its
   first parameter *)
and function_binding (params : param list) =
  match params with
  | { pname; _ } :: _ when pname = Hidden.class_object -> Class (Some pname)
  | _ -> Instance

and check_function menv (f : func) : stmt list =
  with_binding (function_binding f.fsig.params) @@ fun () ->
  (* (a generator method's function: Decl gave its self the type) *)
  let of_class = match f.fsig.params with
    | { pname; pty = TClass ({ cself = true; _ } as s); _ } :: _ when pname = "self" || pname = Hidden.class_object -> Some (generic_of s)
    | _ -> None in
  let saved_cls = fctx.self_of in
  if of_class <> None then fctx.self_of <- of_class;
  Fun.protect ~finally:(fun () -> fctx.self_of <- saved_cls) @@ fun () ->
  with_self_type (of_class <> None) @@ fun () ->
  match Stdmods.extern_of f with
  | Some info ->
    (* a function of the runtime's (Stdmods.externs): as a value, a function that calls it *)
    let loc = f.floc_ in
    let call = call_rt info f.fsig.ret loc (List.map (fun p -> mk (Local p.pvar) p.pty loc) f.fsig.params) in
    [ mk_stmt (if f.fsig.ret = TNone then ExprStmt call else Return (Some call)) loc ]
  | None ->
  let template () =
    let fs = make_scope ~function_scope:true menv ~self_cls:None ~ret:f.fsig.ret ~in_init:false ~gen_elt:f.generator
        f.fsig.params f.fast.body in
    with_body_context menv f.fast.type_params (fun () -> share_targets (check_block fs f.fast.body)) in
  let bounds = type_param_bounds menv f.fast.type_params in
  let constrained = List.filter_map (fun (t : A.type_param) ->
      match List.assoc_opt t.tname bounds with Some (TConstraints ts) -> Some (t.tname, ts) | _ -> None) f.fast.type_params in
  (* the type parameters that are not constrained stay template parameters of every combination:
     C++ has no partial specialisation of a function template, so such a function is
     written as overloads (one per combination of the constrained ones) with these as template
     parameters, and the function template forwards to them (Lower.decls) *)
  let keep = List.filter (fun (t : A.type_param) -> not (List.mem_assoc t.tname constrained)) f.fast.type_params in
  let inside (l : A.loc) = l.line >= f.floc_.line && l.line <= f.floc_.end_line in
  if constrained = [] then template ()
  (* (the text of a body for a fixed width is C++'s own arithmetic, which is not that of its type) *)
  else if List.exists (fun (_, ts) -> Types.is_numeric ts) constrained then monomorphise menv f constrained keep
  else begin
    let saved = (mctx.closures, pctx.instances) in
    try template ()
    with Syntax.Diag.Error (l, _) when inside l ->
      mctx.closures <- fst saved; pctx.instances <- snd saved;
      monomorphise menv f constrained keep
  end

(* A constant expression (folded from literals and other constants). *)
let rec const_expr menv (e : A.expr) : expr =
  let fs = make_scope menv ~self_cls:None ~ret:TNone ~in_init:false ~gen_elt:None [] [] in
  match W.float_special e with
  | Some f -> mk (Float (f, "")) TFloat e.loc
  | None ->
    if not (Decl.const_shape e) then error e.loc "a module constant must be a constant expression";
    check_expr fs e

(* The Annotated extras and the metadata of the classes' dataclass fields as constants (
   N5): a literal, an Enum member, or (an extra only) a value struct of constants; a metadata
   value is boxed as Any, so it is a literal (an Enum member or a value struct in an Any is step
   2). A value struct's arguments have its fields' types exactly: CPython stores 0 in a float
   field as the int 0, which compiled code would hold as 0.0. *)
let resolve_tags menv classes =
  let rec value ~meta (e : A.expr) : tagv =
    let lit (x : expr) =
      let rec of_x (x : expr) =
        match x.e with
        | Int n -> TagInt n
        | Neg { e = Int n; _ } -> TagInt (Int64.neg n)
        | Float (f, t) -> TagFloat (f, t)
        | Neg { e = Float (f, t); _ } -> TagFloat (-.f, if t = "" then "" else "-" ^ t)
        | Bool b -> TagBool b
        | Str s -> TagStr s
        | None_ -> TagNone
        | EnumMember (en, k) ->
          if meta then error e.loc "an Enum member as a metadata value is not supported yet (it would be boxed as Any: reflection's step 2)";
          TagEnum (en, k)
        | Const k -> of_x k.kvalue
        | Widen y -> of_x y
        | _ -> error e.loc "%s must be a constant (a literal%s): N5" (if meta then "a metadata value" else "an Annotated extra")
                 (if meta then "" else ", an Enum member, or a frozen value dataclass of constants") in
      of_x x in
    match e.desc with
    | A.Call ({ desc = A.Name n; _ }, args, kws) when (match Hashtbl.find_opt menv.globals n with Some (GClass _) -> true | _ -> false) ->
      let c = match Hashtbl.find menv.globals n with GClass c -> c | _ -> assert false in
      if meta then error e.loc "a %s as a metadata value is not supported yet (it would be boxed as Any: reflection's step 2)" c.cname;
      if not c.value then
        error e.loc "an Annotated extra must be a constant: %s is not a frozen dataclass of value fields (N5: literals, Enum members, value structs of constants)" c.cname;
      let params = Decl.dc_init_fields c in
      if List.length args > List.length (List.filter (fun f -> not f.fopts.fkw_only) params) then error e.loc "too many arguments for %s" c.cname;
      let given = List.mapi (fun i a -> ((List.nth params i).fname, a)) args
                  @ List.map (fun (k : A.keyword) -> match k.arg with
                      | Some a -> if not (List.exists (fun f -> f.fname = a) params) then error k.kloc "%s has no field %s in __init__" c.cname a; (a, k.value)
                      | None -> error k.kloc "** arguments are not supported") kws in
      let vs = List.map (fun (f : field) ->
          let v = match List.assoc_opt f.fname given with
            | Some a -> value ~meta a
            | None -> (
              match f.fdefault with
              | Some d -> lit d
              | None -> error e.loc "%s() is missing its field %s" c.cname f.fname) in
          let ok = match (f.fty, v) with
            | (TInt | TLiteral (TInt, _)), TagInt _ | TFloat, TagFloat _ | (TBool | TLiteral (TBool, _)), TagBool _ -> true
            | TFixed (F32 | F64), TagFloat _ -> true
            | TFixed _, TagInt _ -> true
            | (TEnum en | TLiteral (TEnum en, _)), TagEnum (en', _) -> en == en'
            | TClass k, TagValue (k', _) -> k == k'
            | _ -> false in
          if not ok then
            error e.loc "%s's field %s is a %s: give it a constant of that type exactly (CPython keeps the value as written)" c.cname f.fname
              (ty_name f.fty);
          v) (dc_fields c) in
      TagValue (c, vs)
    | _ -> lit (const_expr menv e) in
  List.iter (fun ((c : cls), _, _) ->
      List.iter (fun (f : field) ->
          let o = f.fopts in
          if o.ftags_src <> [] && o.ftags = [] then o.ftags <- List.map (value ~meta:false) o.ftags_src;
          if o.fmeta_src <> [] && o.fmeta = [] then o.fmeta <- List.map (fun (k, v) -> (k, value ~meta:true v)) o.fmeta_src) c.dfields) classes

(* -- the whole module ------------------------------------------------------------- *)

(* The names a module sees before its own definitions: the built-in exceptions, and what
   other modules give it ([bindings]). *)
let module_env mod_name bindings =
  let globals = Hashtbl.create 32 in
  Hashtbl.replace pctx.module_globals mod_name globals;
  List.iter (fun (n, c) -> Hashtbl.replace globals n (GClass c)) Exceptions.classes;
  List.iter (fun (n, g) -> Hashtbl.replace globals n g) bindings;
  { globals }

(* `import m`: a module of Snakehead's own (random, sys). *)
let import_module menv ~stub_for (names : A.alias list) =
  List.iter (fun (a : A.alias) ->
      let r = match a.aname with
        | "random" -> MRandom | "sys" -> MSys | "array" -> MArray
        | "dataclasses" -> error a.alias_loc "import dataclasses: write `from dataclasses import dataclass, field, ...`"
        | "concurrent" -> error a.alias_loc "import concurrent: write `import concurrent.futures`"
        | n when List.hd (String.split_on_char '.' n) = "snakehead" ->
          (* the support package is used by its names, not as a module value (this said
             "reserved", as if a module of the program had taken the name) *)
          error a.alias_loc "import %s is not supported by Snakehead yet: write `from %s import name`" n n
        | n when List.hd (String.split_on_char '.' n) = "sys" ->
          error a.alias_loc "import %s: No module named '%s'; 'sys' is not a package (CPython's ModuleNotFoundError)" n n
        | n ->
          if stub_for n <> None then error a.alias_loc "import %s: write `from %s import name` for a host API" n n
          else error a.alias_loc "import %s: there is no such module: neither a standard one Snakehead has (docs/stdlib.md), nor a host API (stubs in snakehead.build), nor one of the program's own (no %s.py beside it)" n n in
      Hashtbl.replace menv.globals (Option.value a.asname ~default:a.aname) (GModule r)) names

(* `from m import x` of a host API's stub: its names, and where its C++ comes from. *)
let import_stub menv (spec : Project.stubspec) modname (names : A.alias list) =
  let sglobals, origin = Stubs.load ~signature:(fun ~loc menv f ~is_method -> signature ~const:const_expr ~loc menv f ~is_method) spec in
  List.iter (fun (a : A.alias) ->
      match Hashtbl.find_opt sglobals a.aname with
      | Some g -> Hashtbl.replace menv.globals (Option.value a.asname ~default:a.aname) g
      | None -> (
        match Hashtbl.find_opt Stubs.unusable (modname ^ "." ^ a.aname) with
        | Some why -> error a.alias_loc "%s.%s cannot be used yet: %s" modname a.aname why
        | None -> error a.alias_loc "the host API %s has no %s" modname a.aname)) names;
  origin

(* `from m import ffi, lib` of a module that cffi generates (snakehead.ffi, Ffi): lib a module
   whose C functions are host functions of this module (called through host_call; their C++ the
   wrapper Lower.Ffi_cpp writes into this module), their signatures read as a stub's. *)
let import_cffi menv mod_name modname (names : A.alias list) =
  let m = Ffi.find modname in
  (* its libraries' keys are in snakehead.build (an error in the build file otherwise) *)
  ignore (Ffi.libs m);
  if not (Hashtbl.fold (fun (md, mn, _) _ acc -> acc || (md = mod_name && mn = modname)) cffi_funcs false) then
    List.iter (fun (f : Cdef.fn) ->
        let fd = match (Syntax.Parse.module_ (Ffi.signature_text f)).body with
          | [ { s = A.FunctionDef fd; _ } ] -> fd
          | _ -> failwith "internal error: Ffi.signature_text" in
        let fsig = signature ~const:const_expr ~loc:A.no_loc menv fd ~is_method:false in
        let fsig = Cdata_check.signature m f fsig in
        let ext = { cpp = Ffi.wrapper_cpp m f; reenters = false; allocates = Cdata_check.result_allocates f || Ffi.may_call_back () } in
        Hashtbl.replace cffi_funcs (mod_name, modname, f.name)
          (make_func ~fails:true ~extern:ext ~fmod:mod_name ~name:f.name ~fsig ~floc:A.no_loc fd)) m.fns;
  List.iter (fun (a : A.alias) ->
      Hashtbl.replace menv.globals (Option.value a.asname ~default:a.aname) (GModule (MCffi (modname, a.aname = "lib")))) names

(* `from m import x` of the typing names, dataclasses, enum, collections.abc, types and Snakehead
   (`snakehead`). *)
let import_names menv modname (names : A.alias list) =
  let lang = modname = "snakehead" in
  List.iter (fun (a : A.alias) ->
      let ok = match (modname, a.aname) with
        | "collections.abc", "Callable" | "typing", "Callable"
        | "dataclasses", ("dataclass" | "field" | "InitVar" | "KW_ONLY" | "replace" | "astuple" | "asdict" | "fields" | "FrozenInstanceError")
        | "typing", ("Final" | "ClassVar" | "Any" | "Annotated" | "Optional" | "Union" | "TypeAlias" | "TYPE_CHECKING" | "Self") | ("collections.abc" | "typing"), ("Iterator" | "Generator" | "Coroutine")
        | "types", ("TracebackType" | "NoneType") -> true
        | "typing", ("Never" | "NoReturn" | "ReadOnly" | "assert_type") -> true
        | "typing", n when List.mem_assoc n typing_names -> true
        | _, ("noalloc" | "noraise" | "reflect" | "narrow") when lang -> true
        (* (snakehead.futures: the same two, which under CPython too run a job on a thread) *)
        | ("concurrent.futures" | "snakehead.futures"), ("InterpreterPoolExecutor" | "Future") -> true
        | "array", "array" -> true
        | "array", n -> error a.alias_loc "from array import %s is not supported (only array)" n
        | "snakehead.futures", n ->
          error a.alias_loc "from snakehead.futures import %s is not supported (only InterpreterPoolExecutor and Future: jobs on heaps of their own)" n
        | "snakehead", "jobs" ->
          error a.alias_loc "from snakehead import jobs: snakehead.jobs is gone; write `from concurrent.futures import InterpreterPoolExecutor` and submit to an executor"
        | "typing", ("final" | "override") -> true
        | "typing", ("cast" | "get_type_hints") -> true
        | _, "cpp" when lang && Stdmods.in_std_module () -> true   (* a function of the runtime's (Stdmods.externs) *)
        | "snakehead", "third_party_notices" -> true
        | "typing", ("Literal" | "NewType" | "assert_never" | "overload" | "Protocol" | "NamedTuple" | "TypedDict" | "Required" | "NotRequired") -> true
        | "typing", ("ParamSpec" | "Concatenate" | "runtime_checkable" as n) ->
          error a.alias_loc "typing.%s is not supported%s" n
            (if n = "runtime_checkable" then ": isinstance() with a Protocol would need the members at run time (Protocols are checked when compiling)" else "")
        | "enum", ("Enum" | "IntEnum" | "StrEnum" | "Flag" | "IntFlag" | "auto") -> true
        | _, "Ordered" when lang -> true
        | ("collections.abc" | "typing"), "Hashable" -> true
        | ("collections.abc" | "typing"), ("Iterable" | "Sequence" | "Mapping") -> true   (* (a parameter's: Syntax.Read_params) *)
        | "_collections_abc", ("dict_keys" | "dict_values" | "dict_items") when Stdmods.in_std_module () -> true
        (* (what stands in annotations; `from snakehead import` gives the same) *)
        | "snakehead.types", n -> n = "Ordered" || n = "Numeric" || n = "narrow" || fixed_of_name n <> None
        | "snakehead.runtime", n -> n = "third_party_notices"
        | "snakehead.pragma", ("noalloc" | "noraise") -> true
        | "snakehead.pragma", "cpp" when Stdmods.in_std_module () -> true
        | _, n when lang -> fixed_of_name n <> None || wrap_of_name n <> None
        | _ -> false in
      if modname = "enum" && not ok then
        error a.alias_loc "from enum import %s is not supported yet (only Enum, IntEnum, StrEnum, Flag, IntFlag and auto)" a.aname;
      (* (concurrent.futures's two names may be imported `as` another: they are found by what they
         are bound to, GTyping) *)
      let own = List.mem modname [ "concurrent.futures"; "snakehead.futures"; "array" ] in
      let aliased = a.asname <> None && not own in
      if not ok || aliased then begin
        let builtin = List.mem (List.hd (String.split_on_char '.' modname)) [ "sys"; "typing"; "dataclasses"; "collections"; "enum"; "types"; "concurrent"; "snakehead" ] in
        if aliased && ok then
          error a.alias_loc "from %s import %s as %s is not supported yet: import %s by its own name" modname a.aname (Option.get a.asname) a.aname
        else if modname = "snakehead" || modname = "snakehead.pragma" then
          if List.mem a.aname [ "cpp"; "virtual"; "reenters"; "allocates"; "not_overridable" ] then
            error a.alias_loc "from %s import %s: %s is for a standard module's own code only (a program's host functions come from snakehead.build)" modname a.aname a.aname
          else if modname = "snakehead" then error a.alias_loc "from snakehead import %s: the support package has no %s" a.aname a.aname
          else error a.alias_loc "from snakehead.pragma import %s: the module has no %s (it has noalloc and noraise)" a.aname a.aname
        else if modname = "snakehead.types" && not ok then
          error a.alias_loc "from snakehead.types import %s: the module has no %s (it has the fixed-width types i8 ... u64, f32, f64, Ordered, Numeric, Closable, Seekable and narrow)" a.aname a.aname
        else if modname = "snakehead.runtime" && not ok then
          error a.alias_loc "from snakehead.runtime import %s: the module has no %s (it has heap_info, HeapInfo, collect_for and third_party_notices)" a.aname a.aname
        else if not !Stdmods.files_allowed
             && ((modname = "sys" && List.mem a.aname [ "stdin"; "stdout"; "stderr" ]) || (modname = "typing" && List.mem a.aname [ "TextIO"; "BinaryIO"; "IO" ])) then
          error a.alias_loc "%s" (Stdmods.no_files (Printf.sprintf "from %s import %s" modname a.aname))
        else if List.mem modname [ "typing"; "types"; "collections.abc" ] then
          error a.alias_loc "from %s import %s is not supported yet%s" modname a.aname (match a.aname with
              | "TypeGuard" | "TypeIs" -> ": write the isinstance() test where its answer is used"
              | "reveal_type" -> ": it asks a type checker, and prints when it runs; take it out"
              | "Deque" | "DefaultDict" | "OrderedDict" | "Counter" | "ChainMap" -> ": the classes are collections' own (deque, defaultdict, OrderedDict, Counter)"
              | "TypeVarTuple" | "Unpack" -> ": write a tuple[T, ...], or a function for each number of values"
              | _ -> "")
        else if builtin then error a.alias_loc "from %s import %s is not supported (a host API needs its stub in snakehead.build)" modname a.aname
        else error a.alias_loc "from %s import %s: no module %s beside the program, and no host API stub for it in snakehead.build" modname a.aname modname
      end;
      if modname = "dataclasses" && a.aname = "FrozenInstanceError" then
        Hashtbl.replace menv.globals a.aname (GClass Exceptions.frozen_instance_error)
      else Hashtbl.replace menv.globals (if own then Option.value a.asname ~default:a.aname else a.aname) (GTyping a.aname)) names

(* The module's top level, in order: its imports (into [menv]), __all__, the main guard (of the
   program's first module, [root]) and its definitions by name. Gives the host APIs it
   imports, __all__, the main guard's function and the definitions. *)
let module_top menv ~mod_name ~stubs ~root (body : A.stmt list) =
  let main = ref None and all = ref None and host_imports = ref [] and defs = Hashtbl.create 32 in
  let stub_for n = List.find_opt (fun (sp : Project.stubspec) -> sp.module_name = n) stubs in
  List.iteri (fun i (s : A.stmt) ->
      match s.s with
      | A.Import names -> import_module menv ~stub_for names
      | A.ImportFrom (Some modname, names, 0) when stub_for modname <> None ->
        let origin = import_stub menv (Option.get (stub_for modname)) modname names in
        if not (List.mem origin !host_imports) then host_imports := !host_imports @ [ origin ]
      | A.ImportFrom (Some modname, names, 0) when Ffi.is_module modname -> import_cffi menv mod_name modname names
      | A.ImportFrom (Some modname, names, 0) -> import_names menv modname names
      | A.ImportFrom _ -> error s.sloc "relative imports are not supported"
      | A.Expr { desc = A.Constant (A.Str _); _ } when i = 0 -> ()
      | A.Assign ([ { desc = A.Name "__all__"; _ } ], { desc = A.List xs | A.Tuple xs; _ }) ->
        all := Some (List.map (fun (x : A.expr) ->
            match x.desc with A.Constant (A.Str n) -> n | _ -> error x.loc "__all__ must list names as strings") xs)
      | _ -> (
        match W.is_main_guard s with
        | Some name -> if root then main := Some (name, s.sloc)
        | None -> (
          match W.def_name s with
          | Some (("__getattr__" | "__dir__") as n) ->
            (* PEP 562: such a module answers names it has not bound; accepting it and ignoring
               the function would make those reads fail at run time *)
            error s.sloc "a module-level %s (PEP 562) is not supported by Snakehead yet (SPEC.md 8.1): name the attributes it would answer, or read them where they are defined" n
          | Some n -> Hashtbl.replace defs n s
          | None -> ()))) body;
  (!host_imports, !all, !main, defs)

(* Each default_factory of a dataclass's own fields, checked once here: a field outside
   __init__ (init=False) keeps it, as its constructor makes the value; the others are checked
   again where a call leaves their argument out (fill_factories), and kept for dynamic code's
   calls of the class (Dyn_tables). The generated __init__
   (cls.dinit) allocates what the former make. *)
let dc_factories classes =
  let rec inherited = function Some (b : cls) -> (generic_of b).dfields @ inherited b.base | None -> [] in
  List.iter (fun ((cls : cls), _, _) ->
      List.iter (fun (f : field) ->
          match f.fopts.ffactory with
          | Some fx when not (List.memq f (inherited cls.base)) ->
            let x = factory_value cls f.fty fx in
            if not f.fopts.finit || Hashtbl.length dynamic_mods > 0 then f.fopts.ffactory_x <- Some x
          | _ -> ()) cls.dfields;
      match (cls.dinit, List.find_opt (fun (f : field) -> (not f.fopts.finit) && f.fopts.ffactory <> None) cls.dfields) with
      | Some m, Some f -> m.munsafe <- Some { at = f.floc; path = []; root_at = f.floc; root = Effects.dc_factory_allocates f }
      | _ -> ()) classes

(* The bodies: the __init__s first (they define the fields), then the other methods, then the
   functions. Gives the closures of the functions (with the function each is in) and of the
   methods (with their class). *)
let check_bodies ?(init = fun () -> ()) ?(reset = true) menv classes funcs ~class_methods =
  let dummy = make_scope menv ~self_cls:None ~ret:TNone ~in_init:false ~gen_elt:None [] [] in
  if reset then mctx.method_closures <- [];
  (* the module's initialisation first: it types the variables the bodies read (an __init__
     too); a class it makes has its fields found then (ensure_fields) *)
  init ();
  constant_getters dummy classes;
  List.iter (fun (cls, _, _) -> ensure_fields menv cls ~reader:dummy) classes;
  (* a property under the name of a base's field: the base's code, and any that has the object as a
     base's, would read the field, where CPython calls the getter and the setter *)
  List.iter (fun ((cls : cls), _, _) ->
      List.iter (fun (m : meth) ->
          if is_user_property m then
            Option.iter (fun (b : cls) ->
                Option.iter (fun (o : cls) ->
                    error m.mloc "the property %s of %s has the name of a field of its base class %s: not supported yet (make it a property of %s too)" m.mname cls.cname o.cname o.cname)
                  (field_owner b m.mname)) cls.base) cls.methods) classes;
  dc_factories classes;
  (* what an inference run checks of itself, not for a call: where it reads a field of a class nothing
     has made yet, it is put off to the end of the run, and checked in its module again then *)
  let md = !cur_mod and top = !W.module_body in
  let root f =
    if not !Implicit.active then f ()
    else Implicit.root (fun () ->
        let saved = !cur_mod and saved_top = !W.module_body in
        enter_mod md; W.module_body := top;
        let back () = W.module_body := saved_top; enter_mod saved in
        match f () with
        | () -> back ()
        | exception (Syntax.Diag.Error _ as ex) -> raise ex
        | exception ex -> back (); raise ex) in
  (* an override of a method written once for each type of an Iterable, Sequence or Mapping is written so too: the
     base's would run where a call chose another *)
  List.iter (fun ((cls : cls), _, _) ->
      List.iter (fun (m : meth) ->
          match Option.bind cls.base (fun b -> Option.map (fun o -> (b, o)) (find_method b m.mname)) with
          | Some (b, o) when m.mname.[0] <> '$' && (Hashtbl.mem Syntax.Read_params.of_def (o.mcls.cmod, o.mloc) || Hashtbl.mem Syntax.Read_params.of_def (cls.cmod, m.mloc)) ->
            let types (k : cls) (x : meth) = List.map (fun (y : meth) -> List.map (fun p -> member_ty k p.pty) y.msig.params) (x :: meth_variants k x) in
            let a = types cls m and z = types b o in
            if not (List.length a = List.length z && List.for_all2 (fun p q -> List.length p = List.length q && List.for_all2 equal_ty p q) a z) then
              error m.mloc "%s.%s overrides %s.%s, one of which has a parameter of Iterable, Sequence or Mapping: not supported yet with other parameter types"
                cls.cname m.mname o.mcls.cname m.mname
          | _ -> ()) cls.methods) classes;
  List.iter (fun (cls, _, _) ->
      (* a Protocol's methods are signatures only *)
      if cls.ckind <> CKProtocol then
        List.iter (fun m -> if m.mname <> "__init__" && not (implicit_meth m) && not (made_implicitly cls) then
            (* (one that overrides another's, or is overridden, is never left out: the other would run for it) *)
            let rec below (k : cls) = List.exists (fun (d : cls) -> List.exists (fun (o : meth) -> o.mname = m.mname) d.methods || below d) (generic_of k).subclasses in
            let alone = Option.bind cls.base (fun b -> find_method b m.mname) = None && not (below cls) in
            root @@ fun () ->
            match if m.mname = Eq_object.name then Eq_object.checked cls m (fun body -> check_method menv cls { m with mast = { m.mast with body } }) else if alone then read_alternative cls.cmod m.mname m.mloc (fun () -> check_method menv cls m) else Some (check_method menv cls m) with
            | Some b -> m.mbody <- b
            | None -> cls.methods <- List.filter (fun o -> o != m) cls.methods) cls.methods) classes;
  (* a cycle's other modules may have followed one of this module's classes first: its
     __init__'s closures are this module's *)
  let foreign = match Hashtbl.find_opt foreign_method_closures !cur_mod with
    | Some l -> Hashtbl.remove foreign_method_closures !cur_mod; l
    | None -> [] in
  let method_closures = mctx.method_closures @ foreign in
  mctx.method_closures <- [];
  mctx.closures <- [];
  let closures = ref [] in
  List.iter (fun fn ->
      (* in an Enum's class method, `cls` is the Enum *)
      let cls_enum = List.assq_opt fn class_methods in
      let saved_cls = Hashtbl.find_opt menv.globals "cls" in
      Option.iter (fun en -> Hashtbl.replace menv.globals "cls" (GEnum en)) cls_enum;
      let body = Fun.protect ~finally:(fun () ->
          if cls_enum <> None then
            match saved_cls with Some g -> Hashtbl.replace menv.globals "cls" g | None -> Hashtbl.remove menv.globals "cls")
          (fun () ->
             let body = ref [] in
             if not (implicit_func fn) then root (fun () -> body := Option.value (read_alternative fn.fmod fn.name fn.floc_ (fun () -> check_function menv fn)) ~default:[]);
             !body) in
      fn.body <- body;
      closures := !closures @ List.map (fun c -> (c, fn)) mctx.closures;
      mctx.closures <- []) funcs;
  (* an inference run's roots: the implicit templates whose parameters are all written (main,
     a function with only its result left out), then such methods of the classes made *)
  if !Implicit.active then begin
    let written ps = List.for_all (fun p -> not (Implicit.is_placeholder p.pty)) ps in
    List.iter (fun fn ->
        if implicit_func fn && written fn.fsig.params then root @@ fun () ->
          ignore (template_instance fn.floc_ ~fkey:(fn.fmod ^ "." ^ fn.name) ~name:fn.name ~menv ~mod_name:fn.fmod ~self_cls:None
                    ~in_init:false ~body:fn.fast.body ~params:fn.fsig.params ~is_gen:(fn.generator <> None) ~declared:fn.fsig.ret
                    (List.map (fun p -> p.pty) fn.fsig.params))) funcs;
    let fs0 = make_scope menv ~self_cls:None ~ret:TNone ~in_init:false ~gen_elt:None [] [] in
    List.iter (fun (cls, _, _) ->
        if (generic_of cls).fields_done && cls.tparams = [] then
          List.iter (fun m ->
              if implicit_meth m && m.mname <> "__init__" && written m.msig.params then root @@ fun () ->
                ignore (instantiate_method fs0 m.mloc m (List.map (fun p -> p.pty) m.msig.params))
              else if m.mname <> "__init__" && not (implicit_meth m) && made_implicitly cls && cls.ckind <> CKProtocol then root @@ fun () ->
                if m.mname <> Eq_object.name then m.mbody <- check_method menv cls m
                else match Eq_object.checked cls m (fun body -> check_method menv cls { m with mast = { m.mast with body } }) with
                  | Some b -> m.mbody <- b
                  | None -> cls.methods <- List.filter (fun o -> o != m) cls.methods) cls.methods) classes;
    if mixed_now () then begin
      let file = !Syntax.Diag.file and md = !cur_mod in
      let anything ps = List.map (fun p -> if Implicit.is_placeholder p.pty then TAny else p.pty) ps in
      let unseen key loc check =
        Implicit.unseen := (key, fun () ->
            Syntax.Diag.file := file; enter_mod md;
            if Anys.unseen file loc then check ()) :: !Implicit.unseen in
      List.iter (fun (cls, _, _) ->
          if cls.tparams = [] && cls.ckind <> CKProtocol then
            List.iter (fun m ->
                if implicit_meth m && not (written m.msig.params) then
                  unseen (cls.cmod ^ "." ^ cls.cname ^ "." ^ m.mname) m.mloc (fun () -> ignore (instantiate_method fs0 m.mloc m (anything m.msig.params))))
              (List.stable_sort (fun (a : meth) (b : meth) -> compare (a.mname <> "__init__") (b.mname <> "__init__")) cls.methods)) classes;
      List.iter (fun fn ->
          if implicit_func fn && not (written fn.fsig.params) then
            unseen (fn.fmod ^ "." ^ fn.name) fn.floc_ (fun () ->
                ignore (template_instance fn.floc_ ~fkey:(fn.fmod ^ "." ^ fn.name) ~name:fn.name ~menv ~mod_name:fn.fmod ~self_cls:None
                          ~in_init:false ~body:fn.fast.body ~params:fn.fsig.params ~is_gen:(fn.generator <> None) ~declared:fn.fsig.ret (anything fn.fsig.params)))) funcs
    end;
    mctx.closures <- []
  end;
  (!closures, method_closures)

(* The hasattr(), getattr() and setattr() calls answered from subclasses, checked again over
   the whole program: a subclass with the attribute in a module checked later (one importing
   this one) would make the answer wrong, so it is an error. *)
let recheck_attributes () =
  List.iter (fun (file, loc, what, c) -> Syntax.Diag.file := file; no_object_values loc what c) (List.rev !reflect_checks);
  List.iter (fun (file, loc, (c : cls), a, ds) ->
      let now = attr_subclasses ~own:(fun k -> own_attribute k a) c a in
      match List.filter (fun k -> not (List.memq k ds)) now with
      | [] -> ()
      | (k : cls) :: _ ->
        Syntax.Diag.file := file;
        error loc "%s of module %s also has %s, but this module is checked before it: test isinstance() with the classes instead"
          k.cname (py_module_of k) a) (List.rev !attr_checks)

(* The checks that depend on the classes below one, again over the whole program *)
let recheck_closed_world () = Closed_world.run ~enter_mod

(* The type ids of the whole program's types (its classes, its host classes, the runtime's
   types) are distinct: a collision of two fully qualified names under FNV-1a would make two
   types one for whatever compares ids (Any's narrowing, protocol tables). Checked once every
   module is, so a type id is unique in the program. *)
let check_type_ids () =
  let seen = Hashtbl.create 64 in
  let note md n =
    let id = type_id md n in
    match Hashtbl.find_opt seen id with
    | Some q when q <> md ^ "." ^ n ->
      error Syntax.Ast.no_loc "the types %s and %s.%s have the same type id (0x%Lx): rename one" q md n id
    | _ -> Hashtbl.replace seen id (md ^ "." ^ n) in
  List.iter (note "builtins")
    ([ "int"; "float"; "bool"; "str"; "NoneType"; "list"; "dict"; "set"; "tuple" ] @ List.map fst Exceptions.classes);
  List.iter (fun (c : cls) -> note (py_module_of c) c.cname) !all_classes

(* -- the module's initialisation ---------------------------------------------------- *)

(* What the module's initialisation runs, in source order: its variables' assignments
   (W.is_module_var; `X: Final = v` is X inferred, `X: Final[T] = v` is X: T, since nothing
   outside the module's top rebinds a variable) and the markers of its imports of the program's
   modules (W.import_marker), which run theirs. *)
(* A top-level def's, or a class's methods', default values that always raise (W.always_raises:
   `def g(x: int = 1 // 0)`): CPython evaluates a default once, when the def runs, so the
   module's initialisation evaluates each such default where the def is, as a statement, and
   raises there (a call, which reads the default again, can never follow). Other defaults are
   constants, whose value is the same however often they are read. *)
let def_time_raises (s : A.stmt) =
  let of_def ?shadowed (f : A.funcdef) =
    List.filter (W.always_raises ?shadowed) (f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults) in
  let raising = match s.s with
    | A.FunctionDef f -> of_def f
    | A.ClassDef c ->
      (* a name the class body binds (a field, a method) is the class's there, not the module's
         Final: such a default stays on the per-call path *)
      let own = W.assigned_names c.cbody in
      List.iter (fun n -> Hashtbl.replace own n ()) (W.other_bindings c.cbody);
      List.concat_map (fun (m : A.stmt) -> match m.s with A.FunctionDef f -> of_def ~shadowed:(Hashtbl.mem own) f | _ -> []) c.cbody
    | _ -> [] in
  List.map (fun (d : A.expr) -> { A.s = A.Expr d; sloc = d.loc }) raising

let init_statements ?(type_checking = false) ~root (body : A.stmt list) =
  List.concat (List.mapi (fun i (s : A.stmt) ->
      if W.marker_module s <> None then [ s ]
      else if type_checking && W.type_checking_block s <> None then []   (* read for types, not run *)
      else if W.is_main_guard s <> None then []   (* the generated main calls its function *)
      else match W.main_block s with
        | Some b -> if root then b else []   (* `if __name__ == "__main__":` runs in the first module only *)
        | None ->
          if W.is_module_statement ~first:(i = 0) s then [ s ]
          else if def_time_raises s <> [] then def_time_raises s
          else if not (W.is_module_var s) then []
          else match s.s with
            | A.AnnAssign (t, { desc = A.Name "Final"; _ }, Some v, _) -> [ { s with s = A.Assign ([ t ], v) } ]
            | A.AnnAssign (t, { desc = A.Subscript ({ desc = A.Name "Final"; _ }, a); _ }, v, simple) ->
              [ { s with s = A.AnnAssign (t, a, v, simple) } ]
            | _ -> [ s ]) body)

(* The module variables an annotation types, declared before the bodies (which may read them);
   one without is typed by its first assignment, when the initialisation is checked (a body
   checked before that, an __init__, asks for an annotation). *)
let is_gvar menv n = match Hashtbl.find_opt menv.globals n with Some (GVar _) -> true | _ -> false

let declare_module_vars menv mod_name (stmts : A.stmt list) =
  Hashtbl.reset pending_vars;
  List.iter (fun (s : A.stmt) ->
      match s.s with
      | A.AnnAssign ({ desc = A.Name n; _ }, ann, Some _, _) -> (
        match Hashtbl.find_opt menv.globals n with
        | Some (GVar _) -> ()
        | _ ->
          let v = new_var n (ann_ty menv ann) in
          v.vglobal <- Some mod_name;
          Hashtbl.replace menv.globals n (GVar v))
      | _ -> ()) stmts;
  (* the names the top assigns without an annotation: typed by the initialisation *)
  Hashtbl.iter (fun n () -> if not (Hashtbl.mem menv.globals n) then Hashtbl.replace pending_vars n ()) (W.assigned_names stmts)

(* The module's initialisation, checked as the body of a function of no parameters whose
   locals are the module variables: the function `$init` (C++ snk_h_init), which the lowering
   runs once (the first import of the module runs it; the generated main runs the first
   module's). None when there is nothing to run: no variables and no import of a module
   with an initialisation. Gives it and the closures in it. The variables become the module's
   (Hir.var.vglobal), read as such by its functions and by other modules. *)
(* Where the initialisation's function is: its first statement. *)
let init_loc (stmts : A.stmt list) = match stmts with s :: _ -> s.sloc | [] -> A.no_loc

(* The initialisation's function, its body checked later (module_init ~keep): in an import
   cycle a member's import of this module runs it, and may be checked before it. *)
let module_init_shell mod_name ~(loc : A.loc) =
  match Hashtbl.find_opt mod_inits mod_name with
  | Some fn -> fn
  | None ->
    let name = Names.hidden "init" in
    let args = { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
    let fast = { A.fname = name; fargs = args; body = []; decorators = []; returns = None; type_params = []; is_async = false } in
    let fn = make_func ~fmod:mod_name ~name ~fsig:{ params = []; ret = TNone } ~floc:loc ~body:[] fast in
    Hashtbl.replace mod_inits mod_name fn;
    fn

let module_init ?(keep = false) menv mod_name ~(loc : A.loc) (stmts : A.stmt list) =
  (* the module variables: every name the top assigns (a loop's variable, a with target, a
     name unpacked...), not a definition's *)
  let names = Hashtbl.fold (fun n () acc -> if Hashtbl.mem menv.globals n && not (is_gvar menv n) then acc else n :: acc)
      (W.assigned_names stmts) [] in
  let fs = make_scope menv ~self_cls:None ~ret:TNone ~in_init:false ~gen_elt:None [] stmts in
  List.iter (fun n -> match Hashtbl.find_opt menv.globals n with Some (GVar v) -> Hashtbl.replace fs.vars n v | _ -> ()) names;
  let saved_top = !top_scope in
  top_scope := Some fs;
  let saved_rebound = !Narrow.top_rebound in
  let rebound = lazy (W.rebound_globals !W.module_body) in
  Narrow.top_rebound := (fun v ->
      (match Hashtbl.find_opt fs.vars v.vname with Some x -> x == v | None -> false)
      && (Hashtbl.mem rebound_vars (mod_name, v.vname) || List.mem v.vname (Lazy.force rebound)));
  let saved = mctx.closures in
  mctx.closures <- [];
  let body = with_body_context menv [] (fun () ->
      (* an import of a module imported above already runs nothing more *)
      let seen = Hashtbl.create 8 in
      let stmts = List.filter (fun (s : A.stmt) ->
          match W.marker_module s with
          | Some c -> if Hashtbl.mem seen c then false else (Hashtbl.replace seen c (); true)
          | None -> true) stmts in
      share_targets (check_block fs stmts)) in
  let closures = mctx.closures in
  mctx.closures <- saved;
  top_scope := saved_top;
  Narrow.top_rebound := saved_rebound;
  Hashtbl.reset pending_vars;
  let vars = List.sort_uniq (fun (a : var) b -> compare a.vid b.vid) (List.filter_map (Hashtbl.find_opt fs.vars) names) in
  (* a closure of the initialisation that shares one boxed it while the top was checked: a
     module variable needs no cell *)
  List.iter (fun (v : var) -> v.vglobal <- Some mod_name; v.boxed <- false; Hashtbl.replace menv.globals v.vname (GVar v)) vars;
  (* (they are module variables only from here on: the top's loops, `with` and unpackings that bind them,
     in a program with threads) *)
  let body = if !Syntax.Threads.on then share_targets body else body in
  (* a lambda of the initialisation reads a module variable where it is, as functions do *)
  List.iter (fun (c : func) -> c.captures <- List.filter (fun (v : var) -> v.vglobal = None) c.captures) closures;
  if keep then begin
    (* a member of an import cycle: its shell, even with nothing to run *)
    let fn = module_init_shell mod_name ~loc in
    fn.body <- body;
    (Some fn, vars, closures)
  end
  else if body = [] then (None, vars, closures)
  else begin
    let name = Names.hidden "init" in
    let args = { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
    let fast = { A.fname = name; fargs = args; body = []; decorators = []; returns = None; type_params = []; is_async = false } in
    let fn = make_func ~fmod:mod_name ~name ~fsig:{ params = []; ret = TNone } ~floc:loc ~body fast in
    Hashtbl.replace mod_inits mod_name fn;
    (Some fn, vars, closures)
  end

(* The dunder methods CPython may call implicitly on a value of a class: comparisons, hashing,
   `in`, iteration, str(), format(), repr(), len(), truth; and those of each kind of operation. *)
let implicit_dunders =
  [ "__eq__"; "__ne__"; "__lt__"; "__le__"; "__gt__"; "__ge__"; "__hash__"; "__contains__"; "__iter__"; "__next__";
    "__str__"; "__repr__"; "__format__"; "__len__"; "__bool__" ]

let text_dunders = [ "__str__"; "__repr__"; "__format__" ]
let key_dunders = [ "__hash__"; "__eq__" ]
let eq_dunders = [ "__eq__"; "__ne__" ]
let order_dunders = [ "__lt__"; "__gt__"; "__le__"; "__ge__" ]

let cmp_dunders (o : A.cmpop) =
  match o with
  | A.Eq | A.NotEq -> eq_dunders
  | A.Lt | A.LtE | A.Gt | A.GtE -> order_dunders
  | A.In | A.NotIn -> "__contains__" :: key_dunders
  | A.Is | A.IsNot -> []

(* What the module's top uses before CPython would have it, found when compiling (CPython
   raises NameError there). [stmts]: the initialisation's statements, then the main guard's
   call where it runs after them; [tops]: where the statements of the module's top start. Following the code each statement runs (the calls, a
   method's overrides in the subclasses, a constructor's __init__ and a dataclass's
   __post_init__, and the dunder methods an operation calls implicitly: those of hashing and
   equality for a dict's or a set's keys, of order for sorting, of text for str() and print();
   a function value is followed where it is called: at each call of a value, every function
   whose value the top has made so far whose type matches), each of these is rejected:
   - a module variable of this module, read by code a statement calls before the top assigns it
     (the statement's own reads are Defassign's);
   - a name the top binds by a def, a class or an import (W.top_uses: a call, a class named in
     isinstance(), an Enum's member, `m.x`, `from m import x`) used before the statement that
     binds it ([defs_at]: the line of each top-level def and class);
   - a variable of another module before the import that runs that module's top (directly, or
     through the imports of a module imported above; inside a function, its own import).
   [cyclic]: the module is in an import cycle, where a read of this module's variable from
   another module's code is checked at run time instead (CPython's AttributeError, PR 4c:
   Front.cycle_guards). *)
let check_init_order ?(cyclic = false) ~(defs_at : (string, int) Hashtbl.t) ~(tops : loc list) ~mod_name ?init (stmts : stmt list) (vars : var list) =
  (* the statement of the module's top a statement of the initialisation comes from (one of a
     main block's): the scope its uses are recorded under *)
  let top_of (l : loc) = List.fold_left (fun acc (t : loc) -> if t.line <= l.line then t else acc) l tops in
  let py_name md = Option.value (Hashtbl.find_opt mod_pynames md) ~default:md in
  let mine (v : var) = List.memq v vars in
  let assigned = ref [] in
  (* the variables every path through the statements so far has assigned (Defassign): one the
     code a statement calls reads, assigned before only on some paths, is checked where it is
     read (var.vmaybe); so is one the top may leave unassigned at its end *)
  let paths = ref [ (Defassign.S.empty, []) ] in
  (* the variables the code a statement calls assigns (`global x` in a function): assigned from
     that statement on, on some paths *)
  let called_sets = ref [] in
  let definite (v : var) = Defassign.S.mem v.vid (Defassign.assigned !paths) in
  let inited = Hashtbl.create 8 in
  let init_name = Names.hidden "init" in
  let is_init (f : func) = f.name = init_name && f.extern = None in
  let import_of (s : stmt) = match s.s with ExprStmt { e = Call (Func g, _, _); _ } when is_init g -> Some g | _ -> None in
  (* a module's top has run: its own imports at its top have too *)
  let rec run_init (f : func) =
    if not (Hashtbl.mem inited f.fmod) then begin
      Hashtbl.replace inited f.fmod ();
      List.iter (fun (s : stmt) -> Option.iter run_init (import_of s)) f.body
    end in
  (* the modules an import inside a function runs: its own, and those its top imports *)
  let rec imported_by acc (f : func) =
    if List.mem f.fmod acc then acc
    else List.fold_left (fun acc s -> match import_of s with Some g -> imported_by acc g | None -> acc) (f.fmod :: acc) f.body in
  (* the function values made so far: their types, and the modules their makers' imports had run
     (as local_inited), which have run whenever one is called *)
  let taken : (ty * func * string list) list ref = ref [] in
  (* the module of the code being followed *)
  let reader = ref mod_name in
  List.iter (fun (s : stmt) ->
      let line = s.sloc.line in
      (* the functions and methods followed, each with the modules that calls had imported by then
         ([local_inited]): followed again where fewer are *)
      let seen : (string, string list list) Hashtbl.t = Hashtbl.create 32 in
      (* the types of the function values the statement's code calls *)
      let calls_here = ref [] in
      (* the modules the imports of the function being followed have run so far, and those of its
         callers before they called it *)
      let local_inited = ref [] in
      let first_visit key =
        let before = Option.value (Hashtbl.find_opt seen key) ~default:[] in
        let fresh = not (List.exists (List.for_all (fun md -> List.mem md !local_inited)) before) in
        if fresh then Hashtbl.replace seen key (!local_inited :: before);
        fresh in
      (* what the code the statement runs does too soon: the first such thing the checked code
         shows (hir), and the first use of a name W.top_uses records (use); an import's binding
         used too soon says more than a read of that module's variable *)
      let hir = ref None and use = ref None in
      let note ?(foreign = false) msg = if !hir = None then hir := Some (msg, foreign) in
      let note_use ~import msg = if !use = None then use := Some (msg, import) in
      (* the class whose body the statement is of (the value of an attribute of it): its name is
         bound once the body ends *)
      let building = match s.s with
        | Assign (v, _) -> Option.map fst (Hashtbl.find_opt Class_consts.constant_of v.vname)
        | _ -> None in
      (* a standard module's class may give its attributes values of its own (`timedelta.min`,
         `timezone.utc`), which CPython assigns after the class statement, as this assignment runs *)
      let own_allowed = if Stdmods.is_std_module mod_name then building else None in
      let later_def name = match Hashtbl.find_opt defs_at name with
        | Some l when (l > line || (Some name = building && l <> line)) && Some name <> own_allowed -> Some l
        | _ -> None in
      let later_text who verb name l =
        let name = Syntax.Memo.shown name in
        let what = if who = "" then name ^ " is" else Printf.sprintf "%s %s %s, which is" who verb name in
        Printf.sprintf "%s defined only later in the module's top (line %d): CPython raises NameError here (define it before this line)" what l in
      let later who verb name l = note (later_text who verb name l) in
      (* a scope's uses of the names the top binds by a def, a class or an import *)
      let uses who md (loc : loc) =
        if md = mod_name then
          List.iter (fun (u : W.top_use) ->
              if (u.tu_line > line || (who <> "" && Some u.tu_name = building)) && Some u.tu_name <> own_allowed then begin
                if u.tu_import then
                  note_use ~import:true
                    (Printf.sprintf "%s %s, which the import at line %d binds only later in the module's top: CPython raises NameError here (import it before this line)"
                       (if who = "" then "this line uses" else who ^ " uses") u.tu_name u.tu_line)
                else note_use ~import:false (later_text who "uses" u.tu_name u.tu_line)
              end) (W.uses_in_scope md loc) in
      let rec body who (b : stmt list) =
        List.iter (iter_own_stmt (stmt_ops who)) b;
        List.iter (expr ~direct:false who) (own_exprs b)
      (* a function's or a method's body: its own imports (statements of the body itself) run the
         modules they import, for the code after them *)
      and scoped who (b : stmt list) =
        let saved = !local_inited in
        List.iter (fun s ->
            body who [ s ];
            Option.iter (fun g -> local_inited := imported_by !local_inited g) (import_of s)) b;
        local_inited := saved
      and stmt_ops who (st : stmt) =
        match st.s with
        | BaseInit (m, _, _) -> meth m
        | With (_, _, enter, exit, _) -> meth enter; meth exit
        | SetIndex (({ ty = TDict _; _ }), k, _) | AugIndex (({ ty = TDict _; _ }), k, _, _) -> dunders key_dunders ~deep:true k.ty
        | Assign (v, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) when who <> "" && mine v -> called_sets := v :: !called_sets
        | Unpack (vs, _) when who <> "" -> List.iter (fun v -> if mine v then called_sets := v :: !called_sets) vs
        | _ -> ignore who
      and dunders names ~deep (t : ty) =
        let cs = if deep then classes_in_ty [] t else match t with TClass c | TOptional (TClass c) when not c.cbuiltin -> [ c ] | _ -> [] in
        List.iter (fun c -> List.iter (fun n -> match find_method c n with Some m -> meth m | None -> ()) names) cs
      and elements (t : ty) = match t with TList e | TSet e | TFrozenSet e | TTupleOf e | TIter e -> e | TDict (k, _) -> k | t -> t
      (* a call of a function value of type [t] *)
      and value_call (t : ty) =
        calls_here := t :: !calls_here;
        List.iter (fun (t', f, ran) -> if ty_match t t' then after ran (fun () -> func f)) !taken
      and after ran follow =
        let saved = !local_inited in
        local_inited := List.filter (fun md -> not (List.mem md saved)) ran @ saved;
        follow ();
        local_inited := saved
      (* a function value made: followed where a call may run it *)
      and take (t : ty) (f : func) =
        if not (List.exists (fun (t', f', ran) -> f' == f && equal_ty t t' && ran = !local_inited) !taken) then taken := (t, f, !local_inited) :: !taken;
        if List.exists (fun t' -> ty_match t' t) !calls_here then func f
      and callbacks (xs : expr list) = List.iter (fun (y : expr) -> match y.ty with TFunc _ -> value_call y.ty | _ -> ()) xs
      and expr ~direct who (x : expr) =
        (match x.e with
         | Local v when (not direct) && mine v && cyclic && !reader <> mod_name -> ()
         (* (who = "": a comprehension's of the statement itself, whose reads are Defassign's too) *)
         | Local v when (not direct) && who <> "" && mine v && not (List.memq v !assigned) ->
           note (Printf.sprintf "%s reads module variable %s, which is assigned only later in the module's top: CPython raises NameError here (assign %s before this line)"
                   who v.vname v.vname)
         | Local v when (not direct) && mine v && not (definite v) -> v.vmaybe <- true
         | Local { vglobal = Some md; vname; _ } when md <> mod_name && not (Hashtbl.mem inited md || List.mem md !local_inited) ->
           let what = if who = "" then "this line reads" else who ^ " reads" in
           note ~foreign:true (Printf.sprintf "%s %s of module %s before the import that runs that module's top: CPython raises NameError here (import %s before this line)"
                   what vname (py_name md) (py_name md))
         | Call (Func f, _, _) when is_init f && f.fmod <> mod_name -> if direct then run_init f
         | Call ((Func f | Generic (f, _)), xs, _) ->
           if f.fmod = mod_name then Option.iter (later who "calls" f.name) (later_def f.name);
           if f.extern <> None then callbacks xs;
           func f
         | FuncRef f | GenericRef (f, _) ->
           if f.fmod = mod_name then Option.iter (later who "uses" f.name) (later_def f.name);
           take x.ty f
         | Closure f -> take x.ty f
         | CallValue (c, _, _) -> value_call c.ty
         | Call ((Method m | GenericMethod (m, _)), xs, _) -> if m.mhost <> None then callbacks xs; meth m
         | BoundMethod (_, m) -> meth m
         | Call (Ctor (c, _), _, _) ->
           let g = generic_of c in
           if g.cmod = mod_name then Option.iter (later who "makes" g.cname) (later_def g.cname);
           Option.iter meth (find_method c "__init__");
           Option.iter meth (ctor_meth c)
         | Call (Builtin b, xs, _) -> (
           (* map(), filter(), sorted(key=), min(key=), ... call the function values they are given *)
           (match b.bk with IterOp _ | Runtime -> callbacks xs | _ -> ());
           match (b.bk, xs) with
           | Len, _ -> List.iter (fun (y : expr) -> dunders [ "__len__" ] ~deep:false y.ty) xs
           | _ when Builtin_facts.shows b -> List.iter (fun (y : expr) -> dunders text_dunders ~deep:true y.ty) xs
           | Contains _, [ c; y ] ->
             (match c.ty with
              | TSet _ | TFrozenSet _ | TDict _ -> dunders key_dunders ~deep:true y.ty
              | _ -> dunders eq_dunders ~deep:true y.ty);
             dunders ("__contains__" :: eq_dunders) ~deep:true c.ty
           | DictLit, _ -> List.iteri (fun i (y : expr) -> if i mod 2 = 0 then dunders key_dunders ~deep:true y.ty) xs
           | DictMerge, _ :: ({ ty = TDict (k, _); _ } :: _) ->
             (* update() hashes the source's keys again, as CPython's dict display does *)
             dunders key_dunders ~deep:true k
           | (SetLit | Hash _), _ -> List.iter (fun (y : expr) -> dunders key_dunders ~deep:true y.ty) xs
           | (DictSet | DelItem), d :: k :: _ -> (match d.ty with TDict _ -> dunders key_dunders ~deep:true k.ty | _ -> ())
           | FrozenSetOf, _ -> List.iter (fun (y : expr) -> dunders key_dunders ~deep:true (elements y.ty)) xs
           | Sorted, _ -> List.iter (fun (y : expr) -> dunders order_dunders ~deep:true (elements y.ty)) xs
           | Runtime, _ when List.exists (fun (y : expr) -> match y.ty with TFunc _ -> true | _ -> false) xs ->
             (* a key function: its results are compared *)
             List.iter (fun (y : expr) -> match y.ty with TFunc (_, r) -> dunders (order_dunders @ eq_dunders) ~deep:true r | _ -> ()) xs
           | Runtime, _ when (match b.info.bcall with CFunc ("snakehead::sorted" | "snakehead::list_min" | "snakehead::list_max") -> true | _ -> false) ->
             List.iter (fun (y : expr) -> dunders order_dunders ~deep:true (elements y.ty)) xs
           | Runtime, _ -> List.iter (fun (y : expr) -> dunders implicit_dunders ~deep:true y.ty) xs
           | _ -> ())
         | Compare (o, a, b) -> dunders (cmp_dunders o) ~deep:true a.ty; dunders (cmp_dunders o) ~deep:true b.ty
         | Chain (xs, ops) -> List.iter (fun o -> List.iter (fun (y : expr) -> dunders (cmp_dunders o) ~deep:true y.ty) xs) ops
         | Index (({ ty = TDict _; _ }), k) -> dunders key_dunders ~deep:true k.ty
         | Arith (_, ({ ty = TSet e | TFrozenSet e; _ }), _) -> dunders key_dunders ~deep:true e
         | Format ps -> List.iter (function FValue y | FFixed (y, _) -> dunders text_dunders ~deep:true y.ty | FLit _ -> ()) ps
         | Truth y -> dunders [ "__len__"; "__bool__" ] ~deep:false y.ty
         | Operator (_, _, m, _, _) -> meth m
         | _ -> ());   (* (a Comp's statements: [body]) *)
        List.iter (expr ~direct who) (children x)
      and func (f : func) =
        if (match init with Some i -> f != i | None -> true) && first_visit (func_key f) then begin
          let who = if f.name = "lambda" then "a lambda" else f.name ^ "()" in
          uses who f.fmod f.floc_;
          let saved = !reader in
          reader := f.fmod;
          scoped who f.body;
          reader := saved
        end
      and meth (m : meth) =
        if first_visit (meth_key m) then begin
          let who = m.mcls.cname ^ "." ^ m.mname ^ "()" in
          uses who m.mcls.cmod m.mloc;
          let saved = !reader in
          reader := m.mcls.cmod;
          scoped who m.mbody;
          reader := saved;
          (* a dataclass's generated __init__ runs its __post_init__ *)
          if is_dinit m then Option.iter meth (find_method m.mcls "__post_init__");
          (* a default __format__ is str(self), a default __str__ repr(self) *)
          if List.mem m.mname text_dunders then
            List.iter (fun n -> match find_method m.mcls n with Some o -> meth o | None -> ()) text_dunders;
          (* what a call of it may run: an override in a subclass (not one whose class statement
             has not run: it has no object yet) *)
          let rec subs (c : cls) =
            List.iter (fun (k : cls) ->
                if not (k.cmod = mod_name && later_def k.cname <> None) then begin
                  (match List.find_opt (fun (o : meth) -> o.mname = m.mname) k.methods with Some o -> meth o | None -> ());
                  subs k
                end) c.subclasses in
          subs m.mcls
        end in
      (* the statement's uses, its own expressions (its reads of this module's variables are
         Defassign's), then the code it calls *)
      (* (a default's variable is assigned by the def statement, whose scope is its own) *)
      let of_default = match s.s with Assign (v, _) -> Def_defaults.is_hidden v.vname | _ -> false in
      uses "" mod_name (if of_default then W.def_time (top_of s.sloc) else top_of s.sloc);
      List.iter (expr ~direct:true "") (block_exprs [ s ]);
      List.iter (iter_stmt (stmt_ops "")) [ s ];
      (match (!hir, !use) with
       | (None | Some (_, true)), Some (msg, true) -> error s.sloc "%s" msg
       | Some (msg, _), _ | None, Some (msg, _) -> error s.sloc "%s" msg
       | None, None -> ());
      (* what the statement assigns, in any of its blocks, and what the code it calls does *)
      let set (v : var) = if mine v then assigned := v :: !assigned in
      List.iter set !called_sets;
      called_sets := [];
      iter_stmt (fun (st : stmt) ->
          match st.s with
          | Assign (v, _) | AugLocal (v, _, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> set v
          | Unpack (vs, _) -> List.iter set vs
          | With (_, Some v, _, _, _) -> set v
          | Try (_, hs, _, _) -> List.iter (fun (h : handler) -> Option.iter set h.hvar) hs
          | _ -> ()) s;
      Defassign.quiet := true;
      paths := Fun.protect ~finally:(fun () -> Defassign.quiet := false) (fun () -> Defassign.block !paths [ s ])) stmts;
  List.iter (fun (v : var) -> if not (definite v) then v.vmaybe <- true) vars

(* The flag of a module variable the top may leave unassigned (var.vmaybe): a bool module
   variable, false until the top assigns the variable, which a function's read tests
   (Lexpr: snakehead::module_var). *)
let flag_name (v : var) = Names.hidden ("set_" ^ v.vname)

let flags : (int, var) Hashtbl.t = Hashtbl.create 8

let flag_var (v : var) =
  match Hashtbl.find_opt flags v.vid with
  | Some f -> f
  | None ->
    let f = new_var (flag_name v) TBool in
    f.vglobal <- v.vglobal;
    Hashtbl.replace flags v.vid f;
    f

(* The initialisation's statements with each such variable's flag set where it is assigned:
   after an assignment, at the start of a loop's body (its target), a with's body, a handler.
   [want]: the variables flagged (a variable a module of its import cycle may read before the
   compound statement assigning it has run, PR 4c, has one too: Front.cycle_guards). *)
let rec set_flags ?(want = fun (v : var) -> v.vmaybe) (b : stmt list) =
  let set_flags = set_flags ~want in
  List.concat_map (fun (s : stmt) ->
      let set vs = List.filter_map (fun (v : var) ->
          if want v then Some (mk_stmt (Assign (flag_var v, mk (Bool true) TBool s.sloc)) s.sloc) else None) vs in
      (* the end of an except clause, however it is left, unbinds the variable of its `as` name *)
      let unset (h : handler) body =
        match h.hunbind with
        | Some v when want v ->
          [ mk_stmt (Try (body, [], [], [ mk_stmt (Assign (flag_var v, mk (Bool false) TBool h.hloc)) h.hloc ])) h.hloc ]
        | _ -> body in
      let s' = match s.s with
        | If (c, a, o) -> { s with s = If (c, set_flags a, set_flags o) }
        | While (c, body) -> { s with s = While (c, set_flags body) }
        | ForRange (v, a, z, st, body) -> { s with s = ForRange (v, a, z, st, set [ v ] @ set_flags body) }
        | ForList (v, l, body) -> { s with s = ForList (v, l, set [ v ] @ set_flags body) }
        | ForIter (v, g, body) -> { s with s = ForIter (v, g, set [ v ] @ set_flags body) }
        | With (m, v, en, ex, body) -> { s with s = With (m, v, en, ex, set (Option.to_list v) @ set_flags body) }
        | Try (body, hs, o, f) ->
          { s with s = Try (set_flags body, List.map (fun (h : handler) -> { h with hbody = set (Option.to_list h.hvar) @ unset h (set_flags h.hbody) }) hs,
                            set_flags o, set_flags f) }
        | _ -> s in
      s' :: (match s.s with Assign (v, _) -> set [ v ] | Unpack (vs, _) -> set vs | _ -> [])) b

(* What the top's definitions run where they are, which the initialisation does not: a def's
   decorators and defaults, a class's bases, decorators and body (its fields' defaults, its
   methods' defaults), a constant's value. A name the top binds by a def, a class, an import or
   a constant used there before the statement binding it is CPython's NameError, rejected when
   compiling (W.top_uses; annotations are not uses: CPython evaluates them lazily). *)
let check_def_time ~mod_name (body : A.stmt list) =
  let around n = function Some c -> String.starts_with ~prefix:(n ^ ".") c | None -> false in
  let inside own n = match own with Some c -> String.starts_with ~prefix:(c ^ ".") n | None -> false in
  List.iter (fun (s : A.stmt) ->
      let scope = match s.s with
        | A.FunctionDef f -> Some (W.def_time s.sloc, Printf.sprintf "the def statement of %s" f.fname)
        | A.ClassDef c -> Some (s.sloc, Printf.sprintf "the class statement of %s" c.cname)
        | A.AnnAssign ({ desc = A.Name n; _ }, _, Some _, _) when W.is_module_constant s -> Some (s.sloc, Printf.sprintf "constant %s" n)
        | _ -> None in
      (* a class's own name in its body: bound only when the class statement ends *)
      let own = match s.s with A.ClassDef c -> Some c.cname | _ -> None in
      Option.iter (fun (loc, what) ->
          let late = List.filter (fun (u : W.top_use) -> 
              (* (a constant of a class names its variable, assigned after the class: Class_consts) *)
              not (Hashtbl.mem Class_consts.constant_of u.tu_name && own <> None && u.tu_line <= s.sloc.end_line)
              (* (a class defined inside this one is there above it, though its line is below: Syntax.Nested) *)
              && not (inside own u.tu_name)
              && (u.tu_line > s.sloc.line || (Some u.tu_name = own && u.tu_line = s.sloc.line) || around u.tu_name own))
              (W.uses_in_scope mod_name loc) in
          match List.sort (fun (a : W.top_use) b -> compare a.tu_line b.tu_line) late with
          | [] -> ()
          | u :: _ when u.tu_import ->
            error s.sloc "%s uses %s, which the import at line %d binds only later in the module's top: CPython raises NameError here (import it before this line)"
              what u.tu_name u.tu_line
          | u :: _ when Some u.tu_name = own || around u.tu_name own ->
            error s.sloc "%s uses %s itself, which is bound only when the class statement ends: CPython raises NameError here (use it in a method's body, or after the class)"
              what u.tu_name
          | u :: _ ->
            error s.sloc "%s uses %s, which is defined only later in the module's top (line %d): CPython raises NameError here (define it before this line)"
              what u.tu_name u.tu_line) scope) body

(* The first module's start, `$start` (C++ snk_h_start), when it has an initialisation: the
   initialisation (the module's top, `if __name__ == "__main__":` blocks included), then the
   function the main guard calls, if it has one (unless the initialisation calls it, where the
   guard is: [main] None). The generated main runs it. *)
let module_start mod_name ~(loc : A.loc) ?(main_loc = loc) (init : func) (main : func option) =
  let name = Names.hidden "start" in
  let args = { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
  let fast = { A.fname = name; fargs = args; body = []; decorators = []; returns = None; type_params = []; is_async = false } in
  let call loc (f : func) = mk_stmt (ExprStmt (mk (Call (Func f, [], [])) TNone loc)) loc in
  (* main's call at the guard's line: a frame of the start (the register VM shows one as
     <module>) is at the guard's call, as CPython's module frame is *)
  make_func ~fmod:mod_name ~name ~fsig:{ params = []; ret = TNone } ~floc:loc
    ~body:(call loc init :: List.map (call main_loc) (Option.to_list main)) fast

(* The function the main guard calls: `def main() -> None`. *)
let main_function menv main =
  match main with
  | Some (name, loc) -> (
    match Hashtbl.find_opt menv.globals name with
    | Some (GFunc fn) ->
      if fn.fsig.params <> [] || (fn.fsig.ret <> TNone && not (Implicit.is_placeholder fn.fsig.ret)) then error loc "%s must be `def %s() -> None`" name name;
      Some fn
    | _ -> error loc "%s is not a function" name)
  | None -> None

(* The module's items in source order; an Enum's methods and the generator functions of
   generator methods after all the definitions (they may use any of them). *)
let module_items menv (ordered : A.stmt list) enum_methods gen_method_funcs =
  let items = List.filter_map (fun (s : A.stmt) ->
      match W.def_name s with
      | None -> None
      | Some n -> (
        match Hashtbl.find_opt menv.globals n with
        | Some (GClass c) -> Some (IClass c)
        | Some (GFunc f) -> Some (IFunc f)
        | Some (GConst { kty = TStr; _ }) -> None   (* read as its literal where it is used *)
        | Some (GConst k) -> Some (IConst k)
        | Some (GEnum en) -> Some (IEnum en)
        | _ -> None)) ordered in
  let items = items @ List.concat_map (fun ((en : enum_), _) ->
      List.map (fun (_, f) -> IFunc f) en.emethods @ List.map (fun f -> IFunc f) (Option.to_list en.estr @ Option.to_list en.erepr))
      enum_methods in
  items @ List.map (fun f -> IFunc f) gen_method_funcs

(* [bindings]: names other modules of the program give it (`from m import x`, and `m.x`
   rewritten as the name "m.x" by the loader); [reachable]: its definitions the program
   reaches (found by the loader, from the main guard or the public names of the first
   module, [root]); [imports]: the modules it imports; [imported]: the names its imports
   bind. *)
let () = ensure_fields_hook := fun c ->
    if not c.fields_done then
      ensure_fields { globals = Hashtbl.create 1 } c ~reader:(make_scope { globals = Hashtbl.create 1 } ~self_cls:None ~ret:TNone ~in_init:false ~gen_elt:None [] [])


(* What the checker keeps of the module it is checking between two of its phases (Context's
   per-module tables, the walkers' module): saved when a cycle's check moves on to another
   member, put back when it returns to this one (check_cycle). *)
type module_state = {
  ms_mod : string;
  ms_body : A.stmt list;
  ms_foreign : (string, unit) Hashtbl.t;
  ms_closures : func list;
  ms_method_closures : (func * cls) list;
  ms_lifted : func list;
  ms_in_progress : (string, unit) Hashtbl.t;
  ms_pending : (string, unit) Hashtbl.t;
}

let save_state () =
  { ms_mod = !cur_mod; ms_body = !W.module_body; ms_foreign = !W.module_foreign; ms_closures = mctx.closures;
    ms_method_closures = mctx.method_closures; ms_lifted = mctx.lifted; ms_in_progress = Hashtbl.copy mctx.in_progress;
    ms_pending = Hashtbl.copy pending_vars }

let restore_state s =
  let refill dst src = Hashtbl.reset dst; Hashtbl.iter (Hashtbl.replace dst) src in
  enter_mod s.ms_mod;
  W.module_body := s.ms_body;
  W.module_foreign := s.ms_foreign;
  mctx.closures <- s.ms_closures;
  mctx.method_closures <- s.ms_method_closures;
  mctx.lifted <- s.ms_lifted;
  refill mctx.in_progress s.ms_in_progress;
  refill pending_vars s.ms_pending

(* A module's check as phases (check_module runs them back to back): the declarations of
   each kind before the next kind, then the initialisation, the bodies and what needs the
   whole module. A module of an import cycle runs each phase after the members before it in
   the cycle have run that phase (check_cycle), so its annotations, bases and calls can name
   theirs and theirs its own. [refresh]: before each phase, the names its imports bind that
   the members have declared since (its [bindings] are those declared before it starts);
   [foreign]: names its imports bind to another module's variables, besides the [bindings]
   that are (a member's not declared yet); [cyclic]: every member gets an initialisation (a
   member's import of another runs the other's, whichever has statements). *)
let module_phases ~mod_name ~file ~source ?(stubs : Project.stubspec list = []) ?(bindings = []) ?(refresh = fun () -> [])
    ?(foreign = []) ?(cyclic = false) ~reachable ~root ?(imports = []) ?(imported = []) (m : A.module_) =
  let menv_ = ref None in
  let menv () = Option.get !menv_ in
  let top = ref None and classes = ref [] and enum_methods = ref [] and ordered = ref [] and gen_methods = ref [] in
  let funcs = ref [] and init_stmts = ref [] and guard_in_init = ref None and enum_funcs = ref [] and class_methods = ref [] in
  let gen_method_funcs = ref [] and init_result = ref (None, [], []) and bodies = ref ([], []) in
  let refresh_bindings () =
    let menv = menv () in
    List.iter (fun (n, g) -> if not (Hashtbl.mem menv.globals n) then Hashtbl.replace menv.globals n g) (refresh ()) in
  let p0 () =
    reset_module ();
    enter_mod mod_name;
    Hashtbl.filter_map_inplace (fun (md, _, _) f -> if md = mod_name then None else Some f) cffi_funcs;
    W.module_body := m.body;
    Hashtbl.replace module_bodies mod_name m.body;
    Hashtbl.remove module_sets mod_name;
    (* a Final whose value names another module's variable is a variable *)
    let fg = Hashtbl.create 8 in
    List.iter (fun (n, g) -> match g with GVar _ -> Hashtbl.replace fg n () | _ -> ()) bindings;
    List.iter (fun n -> Hashtbl.replace fg n ()) foreign;
    W.module_foreign := fg;
    Option.iter (fun pyname -> Stdmods.check_module_name ~pyname) (Hashtbl.find_opt mod_pynames mod_name);
    menv_ := Some (module_env mod_name bindings);
    let menv = menv () in
    let host_imports, all, main, defs = module_top menv ~mod_name ~stubs ~root m.body in
    top := Some (host_imports, all, main, defs);
    (* nothing may run at import time that the compiled program would skip *)
    let type_checking = match Hashtbl.find_opt menv.globals "TYPE_CHECKING" with Some (GTyping "TYPE_CHECKING") -> true | _ -> false in
    module_shape ~type_checking m.body;
    (* public names: __all__, or those not starting with _ *)
    (match all with
     | Some names ->
       let loc_of n = match W.dunder_all m.body with
         | Some xs -> (match List.find_opt (fun (x : A.expr) -> x.desc = A.Constant (A.Str n)) xs with Some x -> x.loc | None -> A.no_loc)
         | None -> A.no_loc in
       List.iter (fun n -> if not (Hashtbl.mem defs n || List.mem n imported) then error (loc_of n) "__all__ names %s, which is not defined" n) names
     | None -> ());
    (match main with
     | Some (name, loc) when not (Hashtbl.mem defs name) -> error loc "entry %s is not defined" name
     | _ -> ());
    let reached = Hashtbl.create 32 in
    List.iter (fun n -> if Hashtbl.mem defs n then Hashtbl.replace reached n ()) reachable;
    ordered := List.filter (fun (s : A.stmt) ->
        match W.def_name s with Some n -> Hashtbl.mem reached n && Hashtbl.find defs n == s | None -> false) m.body in
  (* Enums, then classes, so that annotations can name them *)
  let p1 () =
    let menv = menv () in
    let check_value v = check_expr (make_scope menv ~self_cls:None ~ret:TNone ~in_init:false ~gen_elt:None [] []) v in
    enum_methods := declare_enums menv ~check_value !ordered;
    classes := declare_classes menv mod_name !ordered in
  let p2 () =
    let menv = menv () in
    declare_aliases menv ~ordered:!ordered m.body;
    List.iter (class_header menv) !classes;
    Total_ordering.note !classes;
    declare_constants menv ~const:const_expr mod_name !ordered;
    early_value_structs menv !classes in
  let p3 () =
    let menv = menv () in
    (* again, now that the value structs are known: `OptReg: TypeAlias = Reg | None` of a value
       struct Reg is a union, not a pointer *)
    declare_aliases menv ~ordered:!ordered m.body;
    classes := Eq_object.expand menv (Total_ordering.expand ~md:mod_name !ordered !classes);
    gen_methods := List.concat_map (class_members menv ~const:const_expr) !classes in
  let p3b () =
    let menv = menv () in
    protocol_members !classes;
    check_bases !classes;
    overrides !classes;
    dynamic_instances !classes;
    add_default_trampolines !classes;
    value_structs !classes;
    add_makers menv !classes;
    two_phase_classes !classes;
    resolve_tags menv !classes in
  (* the module's variables, and the initialisation's statements: a module alone declares them
     after its functions (a def's default cannot name one); a cycle's members declare them a
     phase earlier, so that a default can read another member's variable, guarded at run time
     (p3c) *)
  let declare_init () =
    let menv = menv () in
    let type_checking = match Hashtbl.find_opt menv.globals "TYPE_CHECKING" with Some (GTyping "TYPE_CHECKING") -> true | _ -> false in
    let stmts = init_statements ~type_checking ~root m.body in
    (* the first module's main guard with statements of the initialisation after it: its call
       runs where the guard is, inside the initialisation, as in CPython (those statements run
       after it) *)
    guard_in_init := (match W.main_guard m.body with
      | Some (name, gloc) when root && List.exists (fun (s : A.stmt) -> s.sloc.line > gloc.line) stmts ->
        Some (name, gloc)
      | _ -> None);
    init_stmts := (match !guard_in_init with
      | None -> stmts
      | Some (name, gloc) ->
        let call = { A.s = A.Expr { desc = A.Call ({ desc = A.Name name; loc = gloc }, [], []); loc = gloc }; sloc = gloc } in
        let before, after = List.partition (fun (s : A.stmt) -> s.sloc.line < gloc.line) stmts in
        before @ (call :: after));
    declare_module_vars menv mod_name !init_stmts in
  let p3c () = declare_init () in
  let p4 () =
    let menv = menv () in
    funcs := declare_functions menv ~const:const_expr mod_name !ordered;
    if not cyclic then declare_init ();
    declare_overloads menv ~const:const_expr m.body;
    let ef, cm = enum_functions menv ~const:const_expr mod_name !enum_methods in
    enum_funcs := ef;
    class_methods := cm;
    gen_method_funcs := generator_method_functions menv ~const:const_expr mod_name !gen_methods;
    (* in a cycle, the initialisation's function exists before any member's is checked: a
       member's import of this one runs it *)
    if cyclic then ignore (module_init_shell mod_name ~loc:(init_loc !init_stmts)) in
  let init () =
    init_result := module_init (menv ()) mod_name ~loc:(init_loc !init_stmts) ~keep:cyclic !init_stmts in
  (* the initialisation, then the bodies: one phase in a module alone (check_bodies runs the
     initialisation first), two in a cycle, where every member's initialisation types its
     variables before any member's bodies read them *)
  let p5 () = bodies := check_bodies ~init (menv ()) !classes (!funcs @ !enum_funcs @ !gen_method_funcs) ~class_methods:!class_methods in
  let p5a () = mctx.method_closures <- []; init () in
  (* every member's classes have their fields (from their __init__) before any member's bodies
     read them: a subclass in one member reads its base's, in another *)
  let p5e () =
    let menv = menv () in
    let dummy = make_scope menv ~self_cls:None ~ret:TNone ~in_init:false ~gen_elt:None [] [] in
    List.iter (fun (cls, _, _) -> ensure_fields menv cls ~reader:dummy) !classes in
  let p5b () =
    bodies := check_bodies ~reset:false (menv ()) !classes (!funcs @ !enum_funcs @ !gen_method_funcs) ~class_methods:!class_methods in
  let finish () =
    let menv = menv () in
    let host_imports, all, main, _ = Option.get !top in
    let public n =
      (* (the compiler calls the variants for objects from other modules) *)
      (List.mem mod_name [ "bisect"; "heapq" ] && String.ends_with ~suffix:"_objects" n)
      ||
      (* (a class's constant held in a variable of the module is as public as its class) *)
      let n = match Hashtbl.find_opt Class_consts.constant_of n with Some (c, _) -> c | None -> n in
      (* (a computed default is read where another module's call leaves the argument out) *)
      Def_defaults.is_hidden n || (match all with Some names -> List.mem n names | None -> not (W.is_private n)) in
    let doc = W.docstring m.body in
    let closures, method_closures = !bodies in
    let init_fn, init_vars, init_closures = !init_result in
    let defs_at = Hashtbl.create 16 in
    List.iter (fun (s : A.stmt) ->
        match s.s with
        | A.FunctionDef f -> Hashtbl.replace defs_at f.fname s.sloc.line
        | A.ClassDef c -> Hashtbl.replace defs_at c.cname s.sloc.line
        | _ -> ()) m.body;
    (* the main guard's call, where it runs after the initialisation: what it calls runs before
       the definitions after the guard *)
    let guard_call = match (W.main_guard m.body, main_function menv main) with
      | Some (_, gloc), Some mf when root && !guard_in_init = None ->
        [ mk_stmt (ExprStmt (mk (Call (Func mf, [], [])) TNone gloc)) gloc ]
      | _ -> [] in
    let order_stmts = (match init_fn with Some i -> i.body | None -> []) @ guard_call in
    (* (a chunk of the REPL runs after all that was typed before it, in whatever order the program has it) *)
    let in_order = not (root && !Class_consts.open_ended) in
    if order_stmts <> [] && in_order then check_init_order ~cyclic ~defs_at ~tops:(List.map (fun (s : A.stmt) -> s.sloc) m.body) ~mod_name ?init:init_fn order_stmts init_vars;
    Option.iter (fun (i : func) -> if List.exists (fun (v : var) -> v.vmaybe) init_vars then i.body <- set_flags i.body) init_fn;
    (* a function that rebinds such a variable (`global x`) sets its flag too *)
    let flag_functions = List.exists (fun (v : var) -> v.vmaybe && is_rebound v) init_vars in
    if in_order then check_def_time ~mod_name m.body;
    let closures = List.map (fun c -> (c, Option.get init_fn)) init_closures @ closures in
    List.iter (fun (cls, _, _) -> if public cls.cname then cls.host_export <- true) !classes;
    let main = main_function menv main in
    let start = match init_fn with
      | Some i when root ->
        (* the guard's call statement, `main()` inside the `if` *)
        let main_loc = List.fold_left (fun acc (s : A.stmt) ->
            match (W.is_main_guard s, s.s) with
            | Some _, A.If (_, [ call ], _) -> Some call.sloc
            | _ -> acc) None m.body in
        Some (module_start mod_name ~loc:(match main with Some mf -> mf.floc_ | None -> i.floc_) ?main_loc i (if !guard_in_init = None then main else None))
      | _ -> None in
    let items = List.filter (function IFunc f -> not (Hashtbl.mem read_failed (f.fmod, f.floc_)) | _ -> true) (module_items menv !ordered !enum_methods !gen_method_funcs)
                @ List.map (fun f -> IFunc f) mctx.lifted
                @ List.map (fun f -> IFunc f) (Option.to_list init_fn @ Option.to_list start) in
    let private_names = List.filter (fun n -> not (public n)) (List.filter_map W.def_name !ordered)
                        @ List.map (fun (f : func) -> f.name) mctx.lifted in
    if flag_functions then begin
      List.iter (function
          | IFunc f when not (match init_fn with Some i -> i == f | None -> false) -> f.body <- set_flags f.body
          | IClass c -> List.iter (fun (mt : meth) -> mt.mbody <- set_flags mt.mbody) c.methods
          | _ -> ()) items;
      List.iter (fun ((f : func), _) -> f.body <- set_flags f.body) closures;
      List.iter (fun ((f : func), _) -> f.body <- set_flags f.body) method_closures
    end;
    let m = { mod_name; file; source; doc; items; main; host_imports; private_names;
              stmt_locs = pctx.stmt_ids; closures; method_closures; imports } in
    Restrictions.check m;
    m in
  let refreshed f () = refresh_bindings (); f () in
  if cyclic then
    ([ p0; refreshed p1; refreshed p2; refreshed p3; refreshed p3b; refreshed p3c; refreshed p4; refreshed p5a; refreshed p5e; refreshed p5b ], refreshed finish)
  else ([ p0; p1; p2; p3; p3b; p4; p5 ], finish)

let check_module ~mod_name ~file ~source ?stubs ?bindings ~reachable ~root ?imports ?imported (m : A.module_) : module_ =
  let steps, finish = module_phases ~mod_name ~file ~source ?stubs ?bindings ~reachable ~root ?imports ?imported m in
  List.iter (fun f -> f ()) steps;
  finish ()

(* A module of an import cycle, as check_cycle takes it: module_phases's arguments, and how to
   find what its imports bind (the local name, the member's C++ and Python names, its name,
   and whether it is a bare `Final`). *)
type cycle_member = {
  cm_mod : string;
  cm_py : string;
  cm_file : string;
  cm_display : string;
  cm_source : string;
  cm_imports_of : (string * (string * string * string * bool)) list;
  cm_foreign : string list;
  cm_reachable : string list;
  cm_root : bool;
  cm_imports : string list;
  cm_imported : string list;
  cm_ast : A.module_;
}

(* The modules of an import cycle, in their order of initialisation (CPython's: the
   first to finish its top first): each phase of module_phases over every member before the
   next phase, so that each member's declarations of a kind are there when the others need
   them. Each member's checker state is saved between its phases. Gives the members' HIR. *)
let check_cycle ~stubs (members : cycle_member list) : module_ list =
  let bound (cm : cycle_member) =
    List.filter_map (fun (local, (c, _, x, _)) ->
        match Hashtbl.find_opt pctx.module_globals c with
        | Some g -> Option.map (fun gl -> (local, gl)) (Hashtbl.find_opt g x)
        | None -> None) cm.cm_imports_of in
  let pending (cm : cycle_member) =
    Hashtbl.reset cycle_pending;
    List.iter (fun (local, (c, py, x, final)) ->
        let known = match Hashtbl.find_opt pctx.module_globals c with Some g -> Hashtbl.mem g x | None -> false in
        if not known then Hashtbl.replace cycle_pending local (py, x, final)) cm.cm_imports_of in
  List.iter (fun (cm : cycle_member) ->
      Hashtbl.replace cycle_member_imports cm.cm_mod
        (List.map (fun (local, (c, py, x, final)) -> (local, c, py, x, final)) cm.cm_imports_of)) members;
  let runs = List.map (fun (cm : cycle_member) ->
      Syntax.Diag.file := cm.cm_display;
      let steps, finish =
        module_phases ~mod_name:cm.cm_mod ~file:cm.cm_file ~source:cm.cm_source ~stubs ~bindings:(bound cm)
          ~refresh:(fun () -> bound cm) ~foreign:cm.cm_foreign ~cyclic:true ~reachable:cm.cm_reachable ~root:cm.cm_root
          ~imports:cm.cm_imports ~imported:cm.cm_imported cm.cm_ast in
      (cm, ref steps, finish, ref None)) members in
  let in_member (cm, _, _, state) f =
    (match !state with Some s -> restore_state s | None -> Hashtbl.reset pending_vars);
    Syntax.Diag.file := cm.cm_display;
    pending cm;
    let r = Fun.protect ~finally:(fun () -> Hashtbl.reset cycle_pending) f in
    state := Some (save_state ());
    r in
  let rec phases () =
    if List.exists (fun (_, steps, _, _) -> !steps <> []) runs then begin
      List.iter (fun ((_, steps, _, _) as run) ->
          match !steps with
          | f :: rest -> steps := rest; in_member run f
          | [] -> ()) runs;
      phases ()
    end in
  phases ();
  List.map (fun ((_, _, finish, _) as run) -> in_member run finish) runs

(* A container whose items are of a type `T | Any` (Hir.TMaybe) where one of Ts is expected, or
   the other way round (Types.settled_items): mypy takes either for the other, but they are held
   apart. A new container of its items, each settled: a tuple's (which cannot change) always, and
   a list's or a dict's where the value is new, which nothing else holds. *)
let () =
  Types.std_result := (fun e -> match e.e with
      | Call ((Func f | Generic (f, _)), _, _) -> Stdmods.is_std_module f.fmod
      | Call ((Method m | GenericMethod (m, _)), _, _) -> Stdmods.is_std_module m.mcls.cmod
      | _ -> false);
  Types.settled_items := fun loc target (e : expr) ->
    match !Types.scope with
    | None -> None
    | Some fs ->
      let l = e.loc in
      let held k =
        bind_first ~always:true fs "settled" l e (fun x ->
            let name = match x.e with Local v -> v.vname | _ -> assert false in
            k (A.mk (A.Name name) l)) in
      let v = A.mk (A.Name Hidden.elt) l in
      let gen target iter = [ { A.target; iter; ifs = [] } ] in
      let checked = !any_checked || (match e.ty with TList (TAny | TTupleOf _) | TTupleOf TAny -> true | _ -> false) in
      let items t xs =
        let saved = !any_checked in
        any_checked := checked;
        Fun.protect ~finally:(fun () -> any_checked := saved)
          (fun () -> check_expr fs ~expected:(TList t) (A.mk (A.ListComp (v, gen v xs)) l)) in
      let fresh = match e.e with Local _ | Field _ | Index _ | Self | Const _ | NotNone _ | UnionGet _ -> false | _ -> true in
      let must_be_fresh () =
        if not fresh then
          error loc "a %s where a %s is expected: they are held apart, so the value is not passed on as it is: give it that type where it is made (name: %s = ...)"
            (ty_name e.ty) (ty_name target) (ty_name target) in
      match target, e.ty with
      | TList t, TList _ -> must_be_fresh (); Some (held (items t))
      | TTupleOf t, (TTupleOf _ | TTuple _) ->
        Some (held (fun xs ->
            let xs = match e.ty with
              | TTuple ts -> A.mk (A.List (List.mapi (fun k _ -> A.mk (A.Subscript (xs, A.mk (A.Constant (A.Int (string_of_int k))) l)) l) ts)) l
              | _ -> xs in
            call_rt (runtime ~allocates:(Some "copies the items into a tuple") (CFunc "snakehead::to_tuple")) target l [ items t xs ]))
      | TTuple ts, TTupleOf _ ->
        (* its length tested, as an unpacking does *)
        let names = List.mapi (fun k _ -> a_name (Hidden.unpacked l k) l) ts in
        List.iter (fun (n : A.expr) -> match n.desc with A.Name n -> Hashtbl.replace fs.local_names n () | _ -> ()) names;
        Some (bind_first ~always:true fs "settled" l e (fun x ->
            let name = match x.e with Local v -> v.vname | _ -> assert false in
            let parts = check_stmt fs { A.s = A.Assign ([ A.mk (A.Tuple names) l ], A.mk (A.Name name) l); sloc = l } in
            let made = check_expr fs ~expected:target (A.mk (A.Tuple names) l) in
            let v = new_var (Hidden.part "settled_tuple" l) target in
            mk (Comp (parts @ [ mk_stmt (Assign (v, made)) l ], v)) target l))
      | TTuple ts, TTuple _ ->
        Some (held (fun xs ->
            check_expr fs ~expected:target
              (A.mk (A.Tuple (List.mapi (fun k _ -> A.mk (A.Subscript (xs, A.mk (A.Constant (A.Int (string_of_int k))) l)) l) ts)) l)))
      | TDict _, TDict _ ->
        must_be_fresh ();
        let k = A.mk (A.Name Hidden.dict_key) l and v = A.mk (A.Name Hidden.dict_value) l in
        Some (held (fun d ->
            let pairs = A.mk (A.Call (A.mk (A.Attribute (d, "items")) l, [], [])) l in
            comp_of fs ~expected:target l `Dict [ k; v ] (gen (A.mk (A.Tuple [ k; v ]) l) pairs)))
      | _ -> None
