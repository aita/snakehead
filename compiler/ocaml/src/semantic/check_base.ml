(* SPDX-License-Identifier: MIT *)
(* What the parts of the checker of bodies share: the state of the check that is going on, the syntax they make, and
   the two ways back to the whole: check_expr and check_stmt. An expression may hold any other, and a statement too,
   so each part asks for what is inside its own through these two; Check_expr and Check_stmt, which come after the
   parts, answer.

   The parts, each of which uses only those before it: Check_base, Check_tools, Check_bodies, Check_names,
   Check_comprehensions, Check_inferred, Check_dunders, Check_functions, Check_arguments, Check_calls, Check_generics,
   Check_classes, Check_attributes, Check_reflection, Check_text, Check_operators, Check_iterators, Check_containers,
   Check_library, Check_comparisons, Check_builtins, Check_expr, Check_control, Check_assign, Check_match, Check_stmt;
   then Check, which checks a module. *)

open Hir
open Context
open Types
module A = H1.Tree
module W = H1.Walk

(* The checks of an expression and of a statement: Check sets them, to Check_expr's and Check_stmt's *)
let expr_checker : (fscope -> ty option -> A.expr -> expr) ref = ref (fun _ _ _ -> assert false)
let stmt_checker : (fscope -> A.stmt -> stmt list) ref = ref (fun _ _ -> assert false)

(* The expression [e] in the scope [fs], checked. [expected]: the type that it is expected to have, where one is known *)
let check_expr fs ?expected (e : A.expr) : expr = !expr_checker fs expected e

(* The statement [st], checked: what it is in the HIR *)
let check_stmt fs (st : A.stmt) : stmt list = !stmt_checker fs st

let error = Syntax.Diag.error

(* the type that an expression writes, where a value stands *)
let written_type menv (e : A.expr) = ann_ty menv (A.as_hint e)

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

(* In an inference run, where a constrained generic class's __init__ sets each field it declares
   without a hint (`self.x = x * 2`): (class, field, statement). A field whose type names a type
   parameter is then a hint inference writes (`self.x: T = x * 2`), which mypy needs: it infers no
   one type for such a field (SPEC.md 3.1). *)
let generic_field_sites : (cls * string * A.loc) list ref = ref []

(* The hidden locals holding the defaults of nested functions computed when their def ran. *)
let default_locals : (int, unit) Hashtbl.t = Hashtbl.create 8

(* A comprehension's kind and its element expressions (a dict's key and value). *)
let comp_form (e : A.expr) =
  match e.desc with
  | A.Comp (`List, [ x ], gens) -> Some (`List, [ x ], gens)
  | A.Comp (`Set, [ x ], gens) -> Some (`Set, [ x ], gens)
  | A.Comp (`Dict, [ k; v ], gens) -> Some (`Dict, [ k; v ], gens)
  | _ -> None

(* A generator expression run as a comprehension: its first iterable's conditions begin with this
   marker, found by identity (Check_comprehensions.desugar_comp takes it out; its loops are a generator's body) *)
let genexp_mark = A.mk (A.Constant (A.Bool true)) A.no_loc
let as_genexp : A.comprehension list -> A.comprehension list = function
  | g :: rest -> { g with ifs = genexp_mark :: g.ifs } :: rest
  | [] -> []

(* comp_form for a comprehension a statement lowers to loops: not a dict comprehension of dynamic
   code, which is the VM's dict of any keys (check_expr's A.DictComp case) *)
let comp_form_stmt (e : A.expr) =
  match e.desc with
  | A.Comp ((`Dict | `Set), _, _) when dynamic_now () && not (mixed_now ()) -> None
  | _ -> comp_form e

(* The place of the vars(o) call a for loop iterates at once, while its iterable is checked:
   vars() is accepted only there (R6). *)
let vars_at : A.loc option ref = ref None

let a_name n (l : A.loc) = A.mk (A.Name (n, A.Made)) l
let a_call f (args : A.expr list) (l : A.loc) = A.mk (A.Call (a_name f l, args, [])) l
let a_cmp (a : A.expr) op (b : A.expr) (l : A.loc) = A.mk (A.Compare (a, [ op ], [ b ])) l
let a_int k (l : A.loc) = A.mk (A.Constant (A.Int (string_of_int k))) l
let a_assign n (v : A.expr) (l : A.loc) = { A.s = A.Assign ([ a_name n l ], v); sloc = l }
let a_if (c : A.expr) (b : A.stmt list) (o : A.stmt list) (l : A.loc) = { A.s = A.If (c, b, o); sloc = l }

let a_and (xs : A.expr list) (l : A.loc) = match xs with [ x ] -> x | _ -> A.mk (A.BoolOp (A.And, xs)) l
let a_or (xs : A.expr list) (l : A.loc) = match xs with [ x ] -> x | _ -> A.mk (A.BoolOp (A.Or, xs)) l

(* the Enum a name refers to: `Color` in len(Color) and `for c in Color` *)
let enum_named fs (e : A.expr) =
  match e.desc with
  | A.Name (n, _) -> ( match global_of fs n with Some (GEnum en) -> Some en | _ -> None)
  | _ -> None

(* An Enum's class where a built-in or a display takes an iterable (list(Color), sorted(Color),
   zip(Color, xs), [*Color]): the list of its members, [c for c in Color] *)
let enum_as_list fs (e : A.expr) =
  if enum_named fs e = None then e
  else
    let v = A.mk (A.Name (Hidden.elt, A.Made)) e.loc in
    { e with desc = A.Comp (`List, [ v ], [ { A.target = v; iter = e; ifs = [] } ]) }

(* The traceback module's surface narrower than CPython's (stdlib/traceback.py, SPEC.md 4.2):
   each part left out is a labelled error rather than a missing name or a type error (its missing
   names: Front_scopes.no_name). *)
let traceback_not_yet ?(hint = "") loc what =
  error loc "%s is not supported by Snakehead yet (SPEC.md 4.2)%s" what (if hint = "" then "" else ": " ^ hint)

let is_frame_summary (c : cls) = c.cname = "FrameSummary" && c.cmod = "traceback"

(* Each module's AST body, by C++ module name: another member's check may follow one of its
   classes first (ensure_fields in an import cycle), and W.module_body must then be that
   module's body (its names, its global declarations). Filled as each module's phases begin. *)
let module_bodies : (string, A.stmt list) Hashtbl.t = Hashtbl.create 8

(* The set constants of each, made when the first is met (Ast_walk.shared_sets) *)
let module_sets : (string, (string list, A.expr list) Hashtbl.t) Hashtbl.t = Hashtbl.create 8

(* The variables of other modules that a field's default reads, each with its file and place. Lifetime: one program's check *)
let field_defaults : (string * A.loc * var) list ref = ref []
(* ... one that its module sets again is refused, which is known once all are checked *)
let check_field_defaults () =
  List.iter (fun (file, loc, v) ->
      if Hir.is_rebound v then begin
        Syntax.Diag.file := file;
        error loc "%s, a variable that its module sets again, as a field's default: not supported yet, as the field would have the value of each time (CPython's has that of the class statement): default it to None and set it in __post_init__" v.vname
      end) (List.rev !field_defaults)

(* The scope of the module's top being checked (module_init): its except clauses' `as` names are
   module variables in CPython (clause_name_read). *)
let top_scope : fscope option ref = ref None

(* The generator expressions of dynamic code that are used up where they stand (Check_comprehensions.dyn_genexp), by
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

(* Whether a display with nothing expected holds Anys: in a dynamic module, but not where types are
   inferred *)
let any_display = ref false
(* the lambdas that a name or a parameter of the program's holds, by the file and their place (typed_first). Lifetime: a load *)
let typed_lambdas : (string * int * int, unit) Hashtbl.t = Hashtbl.create 16
let stmt_call : A.expr option ref = ref None   (* the expression that is the statement being checked *)
let not_starred (e : A.expr) = match e.desc with A.Starred _ -> false | _ -> true

let displays_any (expected : ty option) = dynamic_now () && (expected <> None || !any_display || not (mixed_now ()))

(* What a value of type `T | Any` (Hir.TMaybe) raises for None in the arguments of a built-in
   function being checked: by the argument, as written *)
let settles : (A.expr * none_use) list ref = ref []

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

(* The operands that are read as Anys (boxed_unions) *)
let boxed_operands : A.expr list ref = ref []

(* Whether the program has a class defined inside another, whose __qualname__ is not its __name__ *)
let inner_classes () = Effects.meets_others () || List.exists (fun (c : cls) -> Syntax.Nested.is_inner c.cname) !all_classes

(* a.B of an object, where B is a class defined inside its class *)
let rec of_inner_class loc (c : cls) attr =
  let full = c.cname ^ "." ^ attr in
  if List.exists (fun (k : cls) -> k.cmod = c.cmod && k.cname = full) !all_classes then
    error loc "%s is a class defined inside %s, which is read from an object only as self.%s in a method yet: write %s" attr c.cname attr full;
  Option.iter (fun b -> of_inner_class loc b attr) c.base

let passed_function = "__snakehead_called"   (* (passed_on's parameter) *)
