(* SPDX-License-Identifier: MIT *)
(* What the checker knows while it checks a module: the names the module sees, and the
   classes the compiler makes itself. *)

module A = Syntax.Ast
open Hir

(* -- module-level names ----------------------------------------------------------- *)

type modref =
  | MRandom | MSys
  | MArray  (** array: array.array (Array_check) *)
  | MCffi of string * bool
      (** what a module that cffi generates gives (snakehead.ffi, Ffi): its lib (true), whose
          attributes are the C functions, or its ffi (false); by the module's name *)

type global =
  | GClass of cls
  | GFunc of func
  | GConst of const
  | GModule of modref
  | GTyping of string  (** dataclass, Final, Iterator, TracebackType, Enum, auto *)
  | GEnum of enum_
  | GAlias of ty  (** a type alias of a Literal: Mode = Literal["a", "b"] *)
  | GVar of var  (** a module variable (Hir.var.vglobal) *)

(* The module being checked: what its names stand for (its definitions, its imports, the
   built-in exceptions). *)
type menv = { globals : (string, global) Hashtbl.t }

(* In a program built for its tests (`snakehead test`; Driver.Tests), the names that the test files mention: a private name
   of a module of the program that is one of them is kept and compiled as a public one. None: another program. Lifetime: one command. *)
let test_names : string list option ref = ref None

(* The function that sets a variable for the modules that the program loads (Driver.Settable): the made module calls it *)
(* (not Hir.setter_prefix, which is a property's) *)
let loaded_setter = "_snk_give_"
let sets_for_loaded = String.starts_with ~prefix:loaded_setter

(* Whether such a program keeps the name [n] of a module of its own, [private_] by itself or hidden by the module's __all__
   (or a module that is compiled alone to C++, Syntax.Loaded.native) *)
let kept_for_tests ~private_ n = match !test_names with Some names -> not private_ || List.mem n names | None -> Syntax.Loaded.kept n

(* The private names of dynamic modules that another module's C++ names, as the type inferred for a name of its own (a class `_Node`
   that a container of another module holds): the C++ module's name and the name. They are exported from the next load on.
   Lifetime: one program (Restrictions.private_names adds to it). *)
let wanted_names : (string * string, unit) Hashtbl.t = Hashtbl.create 8
let wanted_elsewhere md n = Hashtbl.mem wanted_names (md, n)

(* A class record of the compiler's own (a built-in exception, a host class from a stub
   before its details are filled in). *)
let builtin_class name base =
  { cname = name; cloc = Syntax.Ast.no_loc; cbuiltin = true; chost = None; base; dataclass = false; frozen = false;
    value = false; fields = []; methods = []; fields_done = true; decorators = []; doc = None;
    printed = false; compared = false; host_export = false; cmod = ""; two_phase = false; init_skipped = false; skips_base_init = false; maybe_unset = []; tparams = []; targs = []; origin = None; cself = false; selfty = None;
    deq = true; dorder = false; dhash = false; drepr = true; dfields = []; classvars = []; moved = []; finals = []; subclasses = []; dinit = None; dnoinit = false;
    ordered = false; hashed = false;
    ckind = CKPlain; dslots = false; dstr = None; dstr_used = false; dfmt = None; dfmt_used = false; mark = 0 }

(* A function record, before its body is checked. *)
let make_func ?fdoc ?generator ?(fails = false) ?extern ?noalloc ?noraise ?(captures = []) ?captures_self ?(body = []) ?fcname ~fmod ~name ~fsig
    ~floc fast =
  { name; fsig; body; floc_ = floc; fdoc; fast; generator; raises = []; fails; extern; noalloc; noraise; unsafe = None; captures;
    captures_self; fmod; fcname; mono = []; keyed = not_keyed }

(* A function's C++ name (unqualified) *)
let func_cname (f : func) =
  match f.fcname with
  | Some n -> n
  (* a generator is a struct of its name, which would hide these members of its base in it *)
  | None when f.generator <> None && List.mem f.name [ "sent"; "returned"; "close_dropped" ] -> Names.escape f.name
  | None -> Names.cpp f.name

(* -- hidden locals ---------------------------------------------------------------- *)

(* The names of the locals the checker makes itself, all here. Each is named from the place
   of what it is made for (line and column), so two never meet; the C++ names are these, or
   these with the place added. All begin with '$' (Names.hidden), which no Python name holds,
   and become "snk_h_..." in C++, which no Python name becomes: a program may give its own
   variables any name. *)
module Hidden = struct
  let h = Names.hidden

  (* a built-in function or exception as the checker's own code names it: the program's names
     cannot hide it (Check.check_call) *)
  let builtin n = h ("builtin_" ^ n)

  let builtin_named name =
    let p = h "builtin_" in
    if String.starts_with ~prefix:p name then Some (String.sub name (String.length p) (String.length name - String.length p)) else None

  (* `made k x` in a tree: x as the k-th of made_types has it (Check.made_as) *)
  let made = h "made"

  (* an Any local as the type that is_type(x, T) found it to be (Narrow.asked_as): read only where the answer was True, which assigned it *)
  let asked (loc : A.loc) = h (Printf.sprintf "asked_as_%d_%d" loc.line loc.col)
  let is_asked name = String.starts_with ~prefix:(h "asked_as_") name

  (* the list (set, dict, answer) a comprehension builds *)
  let comp (loc : A.loc) = h (Printf.sprintf "comp_%d_%d" loc.line loc.col)

  let is_comp name = String.starts_with ~prefix:(h "comp_") name

  (* the loop variable of `for a, b in ...`, unpacked at the top of the body *)
  let item (loc : A.loc) = h (Printf.sprintf "item%d_%d" loc.line loc.col)

  (* a file without a name whose method's arguments may raise (Check.check_stmt) *)
  let file (loc : A.loc) = h (Printf.sprintf "file_%d_%d" loc.line loc.col)

  (* the executor of `with InterpreterPoolExecutor(...)`, shut down when the block is left *)
  let executor (loc : A.loc) = h (Printf.sprintf "executor_%d_%d" loc.line loc.col)

  (* what `return await w` (or `return yield from g`) gives, before it returns *)
  let result (loc : A.loc) = h (Printf.sprintf "result_%d_%d" loc.line loc.col)

  (* the object of `obj.prop op= v` and the value of `obj.prop = v` of a host property, evaluated
     once and in Python's order before the setter is called *)
  let host_container (loc : A.loc) = h (Printf.sprintf "container%d_%d" loc.line loc.col)
  let host_index (loc : A.loc) = h (Printf.sprintf "index%d_%d" loc.line loc.col)
  let enum_item (loc : A.loc) = h (Printf.sprintf "member%d_%d" loc.line loc.col)   (* ... and an Enum's member, an Any still *)
  let host_sought (loc : A.loc) = h (Printf.sprintf "sought%d_%d" loc.line loc.col)
  let prop_object (loc : A.loc) = h (Printf.sprintf "object%d_%d" loc.line loc.col)

  (* k of `o[k] op= v` where o's class has a __getitem__ and k runs code, evaluated once *)
  let item_key (loc : A.loc) = h (Printf.sprintf "key%d_%d" loc.line loc.col)

  (* a condition's value read twice (`if o.p:` of a T | None whose class has a __bool__), and its answer *)
  let tested (loc : A.loc) = h (Printf.sprintf "tested%d_%d" loc.line loc.col)

  let test_answer (loc : A.loc) = h (Printf.sprintf "test_answer%d_%d" loc.line loc.col)

  (* a local read before a later operand's `:=` binds it again *)
  let held (loc : A.loc) = h (Printf.sprintf "held_read%d_%d" loc.line loc.col)

  (* the object and the index of `o.x op= v` and `o[k] op= v`, and the local of `x op= v`, whose v
     binds a name they read; the value of `o.x = v` whose v does *)
  let aug_object (loc : A.loc) = h (Printf.sprintf "held_object%d_%d" loc.line loc.col)
  let aug_index (loc : A.loc) = h (Printf.sprintf "held_index%d_%d" loc.line loc.col)
  let stored (loc : A.loc) = h (Printf.sprintf "held_value%d_%d" loc.line loc.col)

  (* what an assignment expression gives where its name holds it as another type *)
  let walrus (loc : A.loc) = h (Printf.sprintf "walrus%d_%d" loc.line loc.col)

  (* the text of the factory assigned to a defaultdict's default_factory *)
  let shown_text = h "shown_text"

  (* the item that statement changes *)
  let aug_item (loc : A.loc) = h (Printf.sprintf "aug_item%d_%d" loc.line loc.col)

  let prop_value (loc : A.loc) = h (Printf.sprintf "value%d_%d" loc.line loc.col)

  (* parameter [k] of the lambda that passes a function with default values where a Callable of
     fewer parameters is expected (Check.with_defaults) *)
  let shorter_arg k = h (Printf.sprintf "shorter_arg%d" k)

  (* the function that lambda calls, read when it is made (not the variable, which a later def
     may assign), and the lambda *)
  let shorter_fn (loc : A.loc) = h (Printf.sprintf "shorter_fn_%d_%d" loc.line loc.col)

  (* an Any argument of an overloaded function, its [i]th, and the result of the calls that tell its
     type (Check.overload_by_kind); a value's call has all its arguments at one place *)
  let overload_arg (loc : A.loc) i = h (Printf.sprintf "overload_arg%d_%d_%d" i loc.line loc.col)
  let overload_result (loc : A.loc) i = h (Printf.sprintf "overload_result%d_%d_%d" i loc.line loc.col)

  (* the default of a parameter an overloaded function's value was not given (Check.called_as_value) *)
  let not_given = "\x00not given"

  (* a part of an augmented assignment's target, evaluated once (Check.once) *)
  let aug_target (loc : A.loc) = h (Printf.sprintf "aug_%d_%d" loc.line loc.col)

  let shorter_value (loc : A.loc) = h (Printf.sprintf "shorter_value_%d_%d" loc.line loc.col)

  (* what a method of a base class gives whose Self is a subclass here, before and after it is
     read as one (Check.self_result) *)
  let self_result (loc : A.loc) = h (Printf.sprintf "self_result_%d_%d" loc.line loc.col)

  let self_narrowed (loc : A.loc) = h (Printf.sprintf "self_narrowed_%d_%d" loc.line loc.col)

  (* the read of an attribute both a class and its objects have (Check.instance_attribute): its
     object and its value, [k] of the scope *)
  let attribute_of k = h (Printf.sprintf "attribute_of_%d" k)
  let attribute_value k = h (Printf.sprintf "attribute_value_%d" k)

  (* the object a generator class method's function runs on *)
  let class_object = h "class_object"

  (* argument [k] of a class's maker (Decl.add_makers) *)
  let maker_arg k = h (Printf.sprintf "maker_arg%d" k)

  (* a call of a type object, t(args) (Check.type_call): the type, argument [k] and the object *)
  let tcall_type (loc : A.loc) = h (Printf.sprintf "tcall_type_%d_%d" loc.line loc.col)

  let tcall_arg k (loc : A.loc) = h (Printf.sprintf "tcall_arg%d_%d_%d" k loc.line loc.col)

  let tcall_value (loc : A.loc) = h (Printf.sprintf "tcall_value_%d_%d" loc.line loc.col)

  (* reflect.method(o, name, ...) (Check.reflect_method): the object, the name and the method *)
  let rmeth_obj (loc : A.loc) = h (Printf.sprintf "rmeth_obj_%d_%d" loc.line loc.col)

  let rmeth_name (loc : A.loc) = h (Printf.sprintf "rmeth_name_%d_%d" loc.line loc.col)

  let rmeth_value (loc : A.loc) = h (Printf.sprintf "rmeth_value_%d_%d" loc.line loc.col)


  (* reflect.find_type(name, C) (Check.reflect_find_type): the name, its last part and the class *)
  let ftype_name (loc : A.loc) = h (Printf.sprintf "ftype_name_%d_%d" loc.line loc.col)

  let ftype_attr (loc : A.loc) = h (Printf.sprintf "ftype_attr_%d_%d" loc.line loc.col)

  let ftype_value (loc : A.loc) = h (Printf.sprintf "ftype_value_%d_%d" loc.line loc.col)

  (* reflect.method's, reflect.find_type's and a type object call's value: set in branches of an
     if chain, the others raising *)
  let is_reflect_value name =
    List.exists (fun p -> String.starts_with ~prefix:(h p) name) [ "rmeth_value_"; "ftype_value_"; "tcall_value_" ]

  (* local [k] of an operation on a cdata (Cdata_check): the values of an initializer, what they
     are stored into *)
  let cdata k (loc : A.loc) = h (Printf.sprintf "cdata%d_%d_%d" k loc.line loc.col)

  let cdata_cpp k (loc : A.loc) = Names.cpp (cdata k loc)

  (* argument [k] of "...".format(...), evaluated once before the formatting *)
  let arg k = h (Printf.sprintf "arg%d" k)

  let arg_cpp k (loc : A.loc) = Names.cpp (h (Printf.sprintf "arg%d_%d_%d" k loc.line loc.col))

  (* argument [k] of print(), held while the others are evaluated, and its text, made after
     every argument was evaluated *)
  let print_arg k = h (Printf.sprintf "print_arg%d" k)

  let print_arg_cpp k (loc : A.loc) = Names.cpp (h (Printf.sprintf "print_arg%d_%d_%d" k loc.line loc.col))

  let print_text k = h (Printf.sprintf "print_text%d" k)

  let print_text_cpp k (loc : A.loc) = Names.cpp (h (Printf.sprintf "print_text%d_%d_%d" k loc.line loc.col))

  (* sep= or end= of print(), held where it may have effects *)
  let print_sep a = h (Printf.sprintf "print_%s" a)

  let print_sep_cpp a (loc : A.loc) = Names.cpp (h (Printf.sprintf "print_%s_%d_%d" a loc.line loc.col))

  (* the text "...".format(...) gives when its arguments were evaluated first *)
  let formatted = h "formatted"

  (* the value of `a and b` / `a or b` of dynamic code: an operand, as CPython gives it *)
  let boolop = h "boolop"

  (* the generator a generator expression of dynamic code gives *)
  let genexpr = h "genexpr"

  (* (the `a and b` that `a and b or c` begins with is at its place too: `inner`, which this one's name differs from) *)
  let boolop_cpp ~inner (loc : A.loc) = Names.cpp (h (Printf.sprintf "%s_%d_%d" (if inner then "boolops" else "boolop") loc.line loc.col))

  let formatted_cpp (loc : A.loc) = Names.cpp (h (Printf.sprintf "formatted_%d_%d" loc.line loc.col))

  (* start of reversed(range(start, ...)) in a for loop, read twice *)
  let start (loc : A.loc) = h (Printf.sprintf "start%d_%d" loc.line loc.col)

  (* whether the loop of `for ... else` / `while ... else` at loc ended by a break *)
  let broke (loc : A.loc) = h (Printf.sprintf "broke%d_%d" loc.line loc.col)

  (* the count and the element of `for t in enumerate(xs)`, a loop over xs itself *)
  let count (loc : A.loc) = h (Printf.sprintf "count%d_%d" loc.line loc.col)

  let counted (loc : A.loc) = h (Printf.sprintf "counted%d_%d" loc.line loc.col)

  (* the key and the value of each pair dict(it) takes (a comprehension's own variables) *)
  let dict_key = h "key_of"

  let dict_value = h "value_of"

  (* value [k] of `t1, t2 = v` whose targets are not all names (a field, an item, a nested
     tuple): v is unpacked into these first, then each is assigned to its target; named from
     the target's place *)
  let unpacked (loc : A.loc) k = h (Printf.sprintf "unpacked%d_%d_%d" loc.line loc.col k)

  (* the value of `a, *rest = v`, and the list of its items where v is another iterable *)
  let unpacked_whole (loc : A.loc) = h (Printf.sprintf "unpacked%d_%d" loc.line loc.col)

  let unpacked_parts (loc : A.loc) = h (Printf.sprintf "items%d_%d" loc.line loc.col)

  (* the value of `a = b = v`, evaluated once and assigned to each target *)
  let chained (loc : A.loc) = h (Printf.sprintf "chained%d_%d" loc.line loc.col)

  (* the iterable list(), tuple() or set() takes every item of, and the list of a tuple's *)
  let taken (loc : A.loc) = h (Printf.sprintf "taken%d_%d" loc.line loc.col)

  let taken_items (loc : A.loc) = h (Printf.sprintf "taken_items%d_%d" loc.line loc.col)

  (* the element of any(it) and all(it) over an iterable *)
  let elt = h "elt"

  (* the parameter of the lambda key=len (key=str.lower...) stands for *)
  let key = h "key"
  let left = h "left"
  let right = h "right"

  (* the key and the value of each item a mapping pattern's **rest takes *)
  let rest_key = h "rest_key"

  let rest_value = h "rest_value"

  (* a match statement's subject, evaluated once (an element [k] of a tuple written out) *)
  let subject (loc : A.loc) = h (Printf.sprintf "subject_%d_%d" loc.line loc.col)

  let subject_item k (loc : A.loc) = h (Printf.sprintf "subject%d_%d_%d" k loc.line loc.col)

  (* a part of the subject a pattern tests further (a field, an element, a value), named after
     what it is *)
  let part what (loc : A.loc) = h (Printf.sprintf "part_%s_%d_%d" what loc.line loc.col)

  (* what a call that gives nothing gives as a value of dynamic code, where it is: a statement may hold several *)
  let none_result loc = part "none" loc

  (* the StopIteration that leaves a generator expression run as a comprehension (Check.genexp_body) *)
  let genexp_stop loc = part "stop" loc
  let is_genexp_stop name = String.starts_with ~prefix:(h "part_stop_") name

  let is_capture name = String.starts_with ~prefix:(h "part_capture_") name

  (* whether a case of the match statement at [loc] has matched (where a later case cannot be
     an `elif`: one with a guard, or one whose pattern takes parts out first) *)
  let matched (loc : A.loc) = h (Printf.sprintf "matched_%d_%d" loc.line loc.col)

  (* whether an alternative of the | pattern at [loc] has matched: a flag as [matched] *)
  let matched_alt (loc : A.loc) = h (Printf.sprintf "matched_alt_%d_%d" loc.line loc.col)

  let is_matched_alt name = String.starts_with ~prefix:(h "matched_alt_") name

  let is_broke name = let p = h "broke" in String.length name > String.length p && String.starts_with ~prefix:p name && (match name.[String.length p] with '0' .. '9' -> true | _ -> false)

  let is_matched name = String.starts_with ~prefix:(h "matched_") name

  (* a comprehension's own variable [name] in C++: one per comprehension. A program's name is
     tagged (v_), so it meets neither a hidden name nor the program's other names. *)
  let scoped_cpp name (loc : A.loc) =
    if Names.is_hidden name then Names.cpp (Printf.sprintf "%s_%d_%d" name loc.line loc.col)
    else Names.cpp (h (Printf.sprintf "v_%s_%d_%d" (Names.cpp name) loc.line loc.col))
end

(* The types that Hidden.made names by their number. Lifetime: one program *)
let made_types : (int, ty) Hashtbl.t = Hashtbl.create 8
let made_depth = ref 0

(* -- function scope --------------------------------------------------------------- *)

(* A comprehension being checked, as the loops it is desugared into: the hidden local it
   builds (made at its first append, when the element type is known), the element type
   expected, its name and place, and the two statements of its own the loops hold. These are
   markers the checker made (found by identity, never written by a program): [cs_append]
   appends [cs_elts] (for any() and all(): stops at the answer); [cs_done], after an inner
   loop of any() or all(), leaves the outer one too once the answer is known. *)
type comp_state = {
  cs_result : var option ref;
  cs_kind : [ `List | `First | `Set | `Dict | `Any | `All ];
  cs_elt : ty option;  (** the element (a dict's key) type expected *)
  cs_val : ty option;  (** a dict's value type expected *)
  cs_hinted : bool;  (** these are a hint's of the source *)
  cs_name : string;
  cs_loc : A.loc;
  cs_elts : H1.Tree.expr list;  (** the element; a dict's key and value *)
  cs_append : H1.Tree.stmt;
  cs_done : H1.Tree.stmt;
  cs_any : bool;  (** a set or a dict of dynamic code: an Any *)
  cs_running : var option ref option;
      (** of a generator expression: whether its own code runs, not its consumer's (a set's hash of
          an element, the truth any() tests), once something needs to know (Check.genexp_body) *)
}

type fscope = {
  menv : menv;
  self_cls : cls option;
  ret : ty;
  in_init : bool;
  gen_elt : ty option;
  local_names : (string, unit) Hashtbl.t;  (** every name assigned in the body *)
  function_scope : bool;   (** a function's, not a module's top *)
  cells : (string, unit) Hashtbl.t;
      (** the locals a nested function writes with `nonlocal`, found before the body is checked
          so that every read (even one before the nested def in source order) knows the cell *)
  vars : (string, var) Hashtbl.t;  (** the locals typed so far *)
  mutable scoped : (string * var) list;  (** handler variables *)
  mutable unbound : string list;  (** names an except clause bound, unbound at its end (for the error) *)
  mutable narrowed : (int * ty) list;  (** var id -> narrowed type *)
  mutable seen : (int * ty) list list option;
      (** in a with whose __exit__ may swallow an exception: [narrowed] around each statement of its body *)
  mutable loops : int;
  mutable in_finally : int option;
      (** inside a finally clause: the loops around it then (a break or continue of a loop inside the clause stays in it) *)
  mutable handler : var option list;  (** enclosing handlers' variables, innermost first *)
  outer : fscope option;  (** a closure's enclosing function *)
  mutable captures : var list;  (** a closure's outer locals it reads *)
  body_ast : H1.Tree.stmt list;
  param_names : string list;
  mutable comp_state : comp_state option;  (** inside a comprehension: its variables are its own *)
  mutable uses_self : bool;  (** a closure in a method that reads self: it captures it *)
  mutable nonlocals : string list;  (** a closure's `nonlocal` names *)
  mutable bound_methods : (string * (string * string)) list;
      (** a local that names a method of a built-in object (add = xs.append): the local that holds the object, the method *)
  mutable local_funcs : (int * param list) list;  (** nested functions with defaults: their variable, parameters *)
}

(* A type parameter's bound (def f[T: Shape]) or constraints (def f[T: (int, str)]); TOrdered
   is the bound snakehead.Ordered: the types sorted() orders, compared with < <= > >= == !=. *)
type tbound = TBound of ty | TConstraints of ty list | TOrdered

(* -- the checker's state ------------------------------------------------------------ *)

(* The body being declared or checked: a function's or a method's, or a class's
   declarations. Set when it begins; with_body_context and check_method restore what they
   change when it ends (ensure_fields checks an __init__ in the middle of another body). *)
type binding =
  | Instance  (** self, an object *)
  | Static  (** neither *)
  | Class of string option
      (** cls, the class of the object the method runs on: self's, or, in a generator method's
          function, that of the parameter of this (hidden) name *)

type fn_ctx = {
  mutable type_vars : string list;  (** the type parameters in scope *)
  mutable type_bounds : (string * tbound) list;  (** their bounds and constraints *)
  mutable type_params : A.type_param list;
      (** the generic function's type parameters: a closure inside it is a template of them too *)
  mutable cls : cls option;
      (** the (generic) class whose fields and methods are declared or checked: there Box[T] of its
          own parameters is the class itself *)
  mutable narrowed_reads : (expr * ty) list;
      (** reads of a union local narrowed to some of its members, with the union of those: where
          such a union is expected the value converts to it *)
  mutable binding : binding;  (** how the method being checked is bound: what `self` and `cls` name in it *)
  mutable self_type : bool;  (** the method being checked names Self in its signature: `self` is one *)
  mutable self_of : cls option;  (** the class Self names in a generator method's function, where [cls] is not set *)
  mutable self_ann : [ `Yes | `Static ];  (** whether an annotation may name Self (not a static method's) *)
  mutable eq_other : cls option;  (** while __eq__'s signature is read: `other: object` is this class *)
  mutable meth : meth option;  (** the method whose body is checked (`return NotImplemented` of an operator's) *)
}

let fctx = { type_vars = []; type_bounds = []; type_params = []; cls = None; narrowed_reads = []; binding = Instance; self_type = false; self_of = None; self_ann = `Yes; eq_other = None; meth = None }

(* [k] run while a method bound as [b] is checked. *)
let with_binding b k =
  let saved = fctx.binding in
  fctx.binding <- b;
  Fun.protect ~finally:(fun () -> fctx.binding <- saved) k

(* [k] run while the body of method [m] is checked *)
let with_method m k =
  let saved = fctx.meth in
  fctx.meth <- Some m;
  Fun.protect ~finally:(fun () -> fctx.meth <- saved) k

(* [k] run while a method's or a function's body is checked whose `self` is a Self, or not. *)
let with_self_type b k =
  let saved = fctx.self_type in
  fctx.self_type <- b;
  Fun.protect ~finally:(fun () -> fctx.self_type <- saved) k

let signature_names_self (s : signature) = mentions_self s.ret || List.exists (fun p -> mentions_self p.pty) s.params

let method_binding (m : meth) = if is_static_method m then Static else if is_class_method m then Class None else Instance

(* The module being checked: reset when check_module begins. *)
type module_ctx = {
  mutable closures : func list;  (** the closures of the module function being checked, inner ones first *)
  mutable method_closures : (func * cls) list;  (** the closures in its methods (__init__ too), with their class *)
  in_progress : (string, unit) Hashtbl.t;  (** the classes whose __init__ is being checked (their fields) *)
  mutable lifted : func list;  (** generators nested in functions, made module generators (their captures first) *)
}

let mctx = { closures = []; method_closures = []; in_progress = Hashtbl.create 8; lifted = [] }

(* The narrowing of a match statement's subject where no case before has matched (`if not
   matched:`, a test the checker made, found by identity): the members the earlier cases took
   in full are gone, as mypy narrows it. *)
let match_narrowing : (H1.Tree.expr * (int * ty) list) list ref = ref []

(* The C functions of the generated modules each module imports (snakehead.ffi): host functions
   of the importing module, by its C++ name, the generated module's and the function's
   (Check.import_cffi). A body is checked with its own module's ([cur_mod]), also where another
   module's call asks for it (an unhinted function's instance). A module's are made anew each
   time its check starts (Check.module_phases). *)
let cffi_funcs : (string * string * string, func) Hashtbl.t = Hashtbl.create 8

(* In an import cycle, the method closures of a class another module's check followed
   (Check.ensure_fields) before the class's own module checked its bodies: they belong to the
   class's module, which appends them when its check_bodies runs (by C++ module name). *)
let foreign_method_closures : (string, (func * cls) list) Hashtbl.t = Hashtbl.create 4

let reset_module () =
  mctx.closures <- [];
  mctx.method_closures <- [];
  mctx.lifted <- [];
  Hashtbl.reset mctx.in_progress;
  Hashtbl.reset foreign_method_closures

(* The program: lives for one compilation. Ids stay unique across its modules. *)
type program_ctx = {
  mutable instances : cls list;  (** the instances of generic classes made so far (Box[int]), one record each *)
  mutable var_count : int;  (** variables made so far: the next one's id *)
  mutable generic_count : int;  (** generic calls checked so far: their type parameters' fresh names *)
  stmt_ids : (int, A.loc) Hashtbl.t;  (** every statement's place, by id (the source map) *)
  module_globals : (string, (string, global) Hashtbl.t) Hashtbl.t;
      (** each checked module's names (by C++ module name), for the modules importing it *)
}

let pctx = { instances = []; var_count = 0; generic_count = 0; stmt_ids = Hashtbl.create 256; module_globals = Hashtbl.create 8 }

(* The overloads (@overload) of each function, by Hir.func_key of its implementation: their
   signatures in order (a parameter with a default has Some None_ there), with their places. *)
let overloads : (string, (signature * A.loc) list) Hashtbl.t = Hashtbl.create 8

(* Each Protocol's wrapper class P_of[T] (type erasure), by module and name: made when a value is
   first stored as a P (Types.erase). *)
let erased : (string * string, cls) Hashtbl.t = Hashtbl.create 8

(* The checker's Check.ensure_fields (a class's fields, inferred from its __init__), which a
   conformance check needs: set by the checker. *)
let ensure_fields_hook : (cls -> unit) ref = ref (fun _ -> ())

(* Each module's initialisation (by C++ module name), for the modules importing it: made when
   the module has variables, or imports a module that has one. One program. *)
let mod_inits : (string, func) Hashtbl.t = Hashtbl.create 8

(* The module variables of the module being checked whose type is known only once its
   initialisation is checked (no annotation): a read before that asks for one. *)
let pending_vars : (string, unit) Hashtbl.t = Hashtbl.create 8

(* In a module of an import cycle, the names its imports bind to another member's
   definitions that the checker has not declared yet (the member is checked after this one, or
   declares the name in a later phase): the local name, and the member's Python name and its
   name, and whether it is a bare `Final`. Filled before each phase of the cycle's check (Check.check_cycle). *)
let cycle_pending : (string, string * string * bool) Hashtbl.t = Hashtbl.create 4

(* Each member's cross-module imports (Check.cycle_member.cm_imports_of), by C++ module name:
   another module's check may follow one of its classes first, and a name not bound yet
   must then get D9's hint rather than a bare "unknown name" (Check.ensure_fields). Filled by
   Check.check_cycle. *)
let cycle_member_imports : (string, (string * string * string * string * bool) list) Hashtbl.t =
  Hashtbl.create 4

(* A name the checker does not know, at [loc]: if it is such a name, an error that says why.
   D9: an unannotated variable typed from a member's variable that is not typed yet
   asks for a hint. *)
let cycle_not_ready (loc : Syntax.Ast.loc) n =
  match Hashtbl.find_opt cycle_pending n with
  | Some (m, x, final) ->
    Syntax.Diag.error loc
      "%s is not known yet here: module %s and this one import each other (an import cycle), and %s's %s is typed only after this use is checked (from its value, in the modules' order of initialisation); annotate it in %s (%s: %s = ...), or annotate what reads it here"
      n m m x m x (if final then "Final[T]" else "T")
  | None -> ()

let new_var name ty =
  pctx.var_count <- pctx.var_count + 1;
  { vname = name; vty = ty; vid = pctx.var_count; raw = false; boxed = false; cname_ = Names.cpp name; vglobal = None; vmaybe = false; vforward = None }

(* A local, or in a closure an outer local, which the closure then captures. *)
let rec lookup_local fs name =
  match List.assoc_opt name fs.scoped with
  | Some v -> Some v
  | None -> (
    match Hashtbl.find_opt fs.vars name with
    | Some v -> Some v
    | None when Hashtbl.mem fs.local_names name -> None
    | None -> (
      match fs.outer with
      | None -> None
      | Some o -> (
        match lookup_local o name with
        | Some v ->
          (* a module variable (the initialisation's, in a lambda there) is read where it is *)
          if v.vglobal = None && not (List.memq v fs.captures) then fs.captures <- fs.captures @ [ v ];
          Some v
        | None -> None)))

(* What the closures around a scope have captured now, to be so again: a look at a name that is no read of it *)
let captures_kept fs =
  let rec around s = (s, s.captures) :: (match s.outer with Some o -> around o | None -> []) in
  let was = around fs in
  fun () -> List.iter (fun (s, c) -> s.captures <- c) was

(* Whether a name that has no variable yet is this function's own, or that of a function around it (which assigns it below the
   closure that reads it), and so not the module's of that name. The module's top is no such function. *)
let hidden_global fs n =
  Hashtbl.mem fs.local_names n
  || (let rec around s = match s.outer with
      | Some o -> o.function_scope && Hashtbl.mem o.local_names n || around o
      | None -> false in
      around fs)

(* What a name stands for where no local of the function (or of one around it) hides it: the
   module's global of that name. *)
let global_of fs n =
  if lookup_local fs n = None && not (hidden_global fs n) then Hashtbl.find_opt fs.menv.globals n else None

(* A name that is neither a local nor a global: a builtin's (print, len...) or an unknown one. *)
let builtin_name fs n = lookup_local fs n = None && not (hidden_global fs n) && not (Hashtbl.mem fs.menv.globals n)

(* the built-in function [n] for a call that the checker writes, where the program has a name [n] too *)
let own_builtin fs n = if builtin_name fs n then n else Hidden.builtin n
