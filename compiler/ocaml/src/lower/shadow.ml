(* SPDX-License-Identifier: MIT *)
(* The shadow stack (SPEC.md 10, Snakehead 0.2; runtime/include/snakehead/gc/shadow.hpp): the
   frames of typed slots in which compiled functions keep the references they hold across a
   call, so that the collector traces them as roots while compiled code runs. On by default
   (Snakehead 0.2); the compiler's environment may set SNAKEHEAD_SHADOW_STACK to another mode:

   - "live" (the default; also "ctx", its name while it was measured): a frame in each function that may
     allocate (Semantic.Effects: the function's unsafe site, as @noalloc reads it), with a
     slot for each local that holds a reference and may be used after a call made while it
     holds its value in which a collection may run (Live below), and for each object in the
     function's frame; no frame without a slot; the frame pushed before the first statement of
     the body in which a collection may run; a slot emptied once its local is not used again; and
     no frame where collections run only at safe points of the function's own, each given what it
     keeps (without_frame below);
   - "check": as "live", and a function without a frame ends the program when a collection runs under it
     (tests/corpus_test.py --stress);
   - "alloc": as "live", but a slot for every local of a type that is not a number, and the
     frame pushed at the function's start (measured: docs/memory.md);
   - "all": as "alloc", in every function, allocating or not (measured);
   - "off": no frames and no safe points (Snakehead 0.1's code: a stand-alone program then
     collects only at its idle points, which it has none of; for measuring and for bisecting).

   A slot has the local's C++ type, or snakehead::shadow::Erased where the lowering did not
   spell it (auto). The local is stored into its slot where it is declared or assigned. The
   frame's head is in the thread's runtime context, reached through the function's
   snakehead::activation where it counts its depth (SNK_ROOTS). *)

module C = Cppgen.Cpp

type mode = Off | Alloc | Live | All

let mode =
  lazy (match Sys.getenv_opt "SNAKEHEAD_SHADOW_STACK" with
      | Some "alloc" -> Alloc
      | Some "all" -> All
      | Some "off" -> Off
      | _ -> Live)

let enabled () = Lazy.force mode <> Off

(* SNAKEHEAD_SHADOW_STACK=check: live, and each function left without a frame because no collection can run
   in it says so to the runtime (snakehead::shadow::NoStep), which ends the program when a collection finds it under
   way: what the analysis claims (Effects.func_steps, reach_of below), tested by the stress mode's collections. *)
let checked = lazy (Sys.getenv_opt "SNAKEHEAD_SHADOW_STACK" = Some "check")
let no_step (body : C.stmt list) =
  if Lazy.force checked then C.s (C.Decl ("const snakehead::shadow::NoStep", "snk_no_step_", C.Brace [ C.Id "__func__" ])) :: body else body

let frame_name = "snk_roots_"

(* the C++ types of locals that never hold a reference *)
let scalar t =
  let t = String.trim t in
  let t = if String.length t > 6 && String.sub t 0 6 = "const " then String.sub t 6 (String.length t - 6) else t in
  (* an int: a big one refers to its Big on the heap (a local proven 64-bit is a std::int64_t) *)
  (t = "snakehead::Int" && not !Syntax.Int_mode.bigint) ||
  (* (a quick copy's place in an array, read again after each safe point) *)
  List.mem t [ "double"; "double*"; "snakehead::QuickInts"; "snakehead::ListNote"; "float"; "bool"; "int"; "char"; "std::size_t"; "std::int8_t"; "std::int16_t";
               "std::int32_t"; "std::int64_t"; "std::uint8_t"; "std::uint16_t"; "std::uint32_t"; "std::uint64_t";
               "const snakehead::Descriptor*"; "snakehead::Traceback*"; "const bool";
               "const double"; "static bool" ]
  || (String.length t > 6 && String.sub t 0 6 = "static")
  || (String.length t > 9 && String.sub t 0 9 = "constexpr")


(* = and the compound assignments (a str's += makes a new one) *)
let assigns op =
  String.length op >= 1 && op.[String.length op - 1] = '=' && not (List.mem op [ "=="; "!="; "<="; ">=" ])

let root_fn = "snakehead::shadow::root<"
let unroot_fn = "snakehead::shadow::unroot<"
let starts p s = String.length s >= String.length p && String.sub s 0 (String.length p) = p
let is_unfilled f = starts "snakehead::unfilled<" f   (* (a temporary that holds nothing yet: Lexpr.unfilled) *)
let is_root_fn s = starts root_fn s || starts unroot_fn s || starts "snakehead::shadow::root_moved<" s
let root k x = C.Call (C.Id (Printf.sprintf "%s%d>" root_fn k), [ C.Id frame_name; x ])
let unroot k = C.Call (C.Id (Printf.sprintf "%s%d>" unroot_fn k), [ C.Id frame_name ])

(* A C++ type that is one name: a type parameter, or a class of the module's own *)
let bare_name t = t <> "" && String.for_all Syntax.Lexer.is_ident_char t && not (List.mem t [ "bool"; "double"; "float"; "int" ])

(* A type that is a raw pointer for some arguments of a type parameter, which C++ leaves unset where no value is given: a T, or its
   `T | None` (snakehead::Optional<T>) *)
let maybe_pointer t =
  let p = "snakehead::Optional<" in
  bare_name t
  || (String.starts_with ~prefix:p t && String.ends_with ~suffix:">" t
      && bare_name (String.sub t (String.length p) (String.length t - String.length p - 1)))

(* An object in its function's frame (snakehead::stack<T>, SPEC.md 5.1): its storage is a slot
   from its declaration on, whatever the liveness of the locals that point to it. *)
let is_stack t =
  let t = String.trim t and p = "snakehead::stack<" in
  String.length t > String.length p && String.sub t 0 (String.length p) = p

(* a local the shadow stack's own pass bound (hoist below) *)
let held_prefix = "snk_held_"
let is_held n = String.length n > String.length held_prefix && String.sub n 0 (String.length held_prefix) = held_prefix

(* the slot of a with's `as` value (the parameter of its body's lambda, which nothing of the
   frame names otherwise): a key of its own, as the name may be a local's too *)
let as_prefix = "snk_as_"
let is_as n = String.length n > String.length as_prefix && String.sub n 0 (String.length as_prefix) = as_prefix

(* A name with a parenthesis in it is code the lowering wrote as text (a lambda), counted as a call of anything; but an
   int's constant (Lexpr.big_literal, int_constant), which reads the program's data. *)
let opaque s =
  String.contains s '('
  && not (starts "snakehead::int_constant<" s
          || starts "([]() noexcept { static constexpr snakehead::bigint::Constant<" s && String.ends_with ~suffix:"; return snakehead::bigint::constant_int(k); }())" s)

(* The slot's C++ type for a local declared as [t]: [t] itself (the frame drops cv and
   references), or Erased where the compiler did not spell it. *)
let slot_type t =
  let t = String.trim t in
  let words = String.split_on_char ' ' t |> List.filter (fun w -> w <> "" && w <> "const") in
  match words with
  | [ ("auto" | "auto&" | "auto&&") ] | [ "auto"; ("&" | "&&") ] -> "snakehead::shadow::Erased"
  | _ -> t

(* -- objects whose finalizer is seen --------------------------------------------------- *)

(* A file or a temporary directory of stdlib/ (io, tempfile) is closed, or removed, by the finalizer of
   the cdata it owns (ffi.gc). CPython runs it when the last name goes, so a variable of the program's that
   may hold such an object keeps it until its function returns, used again or not:
   `d = TemporaryDirectory()`, then only d.name's path. By the variable's type; other variables, and the
   compiler's own temporaries, are let go after their last use as ever.
   (A program with C functions of its own keeps every local: Semantic.Ffi.program_uses.) *)

(* The classes that may be or hold one: with a cdata, or with a field, a base or a subclass that does.
   Empty in a program that loads no such class. *)
let holders : Hir.cls list ref = ref []

let rec holds (t : Hir.ty) =
  let open Hir in
  match t with
  | TClass c -> Semantic.Types.is_cdata_class t || List.memq (Option.value c.origin ~default:c) !holders || is_protocol c || List.exists holds c.targs
  | TOptional t | TList t | TSet t | TFrozenSet t | TTupleOf t -> holds t
  | TDict (k, v) -> holds k || holds v
  | TTuple ts | TUnion ts -> List.exists holds ts
  (* a generator's frame, a closure's cells, and what a type does not say *)
  | TGen _ | TIter _ | TCoro _ | TFunc _ | TAny -> true
  | _ -> false

let note_finalized (classes : Hir.cls list) =
  let open Hir in
  holders := [];
  let generic (c : cls) = Option.value c.origin ~default:c in
  let owns_cdata (c : cls) = c.chost = None && List.exists (fun (f : field) -> Semantic.Types.is_cdata_class f.fty) c.fields in
  if List.exists owns_cdata classes then begin
    let owners : cls list ref = ref [] and more = ref true in
    let rec up (c : cls) =
      if not (List.memq c !holders || c.cbuiltin) then holders := c :: !holders;
      Option.iter (fun b -> up (generic b)) c.base in
    while !more do
      more := false;
      List.iter (fun (c : cls) ->
          let c = generic c in
          if c.chost = None && not (List.memq c !owners)
             && (List.exists (fun (f : field) -> holds f.fty) c.fields
                 || Option.fold ~none:false ~some:(fun b -> List.memq (generic b) !owners) c.base) then begin
            owners := c :: !owners;
            more := true;
            up c
          end) classes
    done
  end

(* Of a function's variables (its parameters too), those that keep what they hold, by C++ name *)
let kept_vars (vars : Hir.var list) =
  if !holders = [] then []
  else List.filter_map (fun (v : Hir.var) ->
      if holds v.vty && not (Semantic.Names.is_hidden v.vname) && not (starts "snk_h_" v.cname_) then Some v.cname_ else None) vars

(* -- liveness ("live") ---------------------------------------------------------------- *)

(* The atomic reads and stores of a program with threads (Lexpr.loaded, Lexpr.stores): no call, as
   no collection runs in one. *)
let is_access f =
  match f with
  | "snakehead::load" | "snakehead::load_global" | "snakehead::load_own_global" | "snakehead::store" | "snakehead::store_own" | "snakehead::store_global" | "snakehead::store_set_field"
  | "snakehead::still_object" | "snakehead::set_field" | "snakehead::get_field" | "snakehead::get_field_d" -> Syntax.Threads.atomic_fields ()
  | _ -> false

(* What a call may do, by its target:

   - [Quiet]: it reaches no safe point, and allocates at most an object of a fixed size, an int or
     the room of a container that grows;
   - [Steps]: a function of the program's in which a collection may run;
   - [Bulk]: any other: the runtime may allocate any amount, a host or a function value may do
     anything.

   A collection runs only at a safe point, never at an allocation, so nothing need be kept
   across a call of the first. The runtime's are listed, none guessed: each runs no code of
   the program's and calls no host. *)
type reach = Quiet | Steps | Bulk

let quiet_calls = Hashtbl.create 64
let () = List.iter (fun f -> Hashtbl.replace quiet_calls ("snakehead::" ^ f) ())
    [ "len"; "Octets"; "within"; "small"; "abs"; "div"; "truediv"; "to_float"; "raised"; "raised_is"; "stored"; "quick_store"; "stored_global"; "stored_own_global"; "stored_new"; "shaded"; "set_field"; "get_field"; "get_field_d";
      "field_is_set"; "field_set_ok"; "field_readable_ok"; "field_is_readable"; "stamp_field"; "holds_member"; "holds_value"; "some_of"; "none_of"; "value_of"; "not_none"; "not_none_attr_ok";
      "narrowed_ok"; "narrowed_cast"; "same_object"; "py_lt"; "py_le"; "py_gt"; "py_ge"; "reflected_first"; "decline"; "undeclined"; "put_aside"; "put_back"; "is"; "type_of"; "ord"; "ord_code"; "range_block_end"; "range_block_steps"; "range_step"; "range_bounds";
      "structs::read_uint"; "structs::read_int"; "structs::read_bool"; "structs::read_float"; "structs::write_int";
      "floordiv64"; "mod64"; "lshift64"; "rshift64"; "pow64"; "abs64"; "counted"; "own::low_bits"; "drop"; "hash_int"; "hash_float"; "line_arg";
      "min_of<double>"; "max_of<double>"; "min_of<snakehead::Int>"; "max_of<snakehead::Int>";
      "quick_int"; "quick_add"; "quick_sub"; "quick_mul"; "quick_items"; "quick_row"; "quick_ints"; "quick_int_item"; "quick_inside"; "quick_room";
      "math::sqrt"; "math::sin"; "math::cos"; "math::tan"; "math::atan2"; "math::fabs"; "math::isnan"; "math::isinf"; "math::pow"; "math::hypot"; "math::exp";
      "fixed_add"; "fixed_sub"; "fixed_mul"; "fixed_and"; "fixed_or"; "fixed_xor"; "fixed_neg"; "fixed_lshift"; "fixed_rshift"; "fixed_floordiv"; "fixed_mod";
      "init"; "Int"; "Int::from_u64"; "add64"; "sub64"; "mul64"; "Wide"; "mod"; "floordiv"; "lshift"; "rshift"; "lshift_masked"; "abs_int"; "to_int"; "int_bit_length"; "replace" ]
(* Those of them, and of the methods, that allocate nothing, whatever their arguments; an exception one raises
   (div, mod64) ends the loop, or a try in the step has it, which counts as allocating. A dict's [set], which may
   run a key's __hash__ and makes the table anew, is Effects' to say (stmt_makes) *)
let no_room = Hashtbl.create 64
let () = List.iter (fun f -> Hashtbl.replace no_room ("snakehead::" ^ f) ())
    [ "len"; "Octets"; "within"; "small"; "div"; "to_float"; "raised"; "raised_is"; "stored"; "quick_store"; "stored_global"; "stored_own_global"; "stored_new"; "shaded"; "set_field"; "get_field"; "get_field_d";
      "field_is_set"; "field_set_ok"; "field_readable_ok"; "field_is_readable"; "holds_member"; "holds_value"; "some_of"; "none_of"; "value_of"; "not_none"; "not_none_attr_ok";
      "narrowed_ok"; "narrowed_cast"; "same_object"; "py_lt"; "py_le"; "py_gt"; "py_ge"; "reflected_first"; "decline"; "undeclined"; "put_aside"; "put_back"; "is"; "type_of"; "ord"; "ord_code"; "range_block_end"; "range_block_steps"; "range_step";
      "structs::read_bool"; "structs::read_float"; "structs::write_int"; "abs64"; "counted"; "floordiv64"; "mod64"; "rshift64"; "own::low_bits"; "min_of<double>"; "max_of<double>"; "min_of<snakehead::Int>"; "max_of<snakehead::Int>";
      "quick_int"; "quick_add"; "quick_sub"; "quick_mul"; "quick_items"; "quick_inside"; "quick_room";
      "math::sqrt"; "math::sin"; "math::cos"; "math::tan"; "math::atan2"; "math::fabs"; "math::isnan"; "math::isinf"; "math::pow"; "math::hypot"; "math::exp";
      "fixed_add"; "fixed_sub"; "fixed_mul"; "fixed_and"; "fixed_or"; "fixed_xor"; "fixed_neg"; "fixed_lshift"; "fixed_rshift"; "fixed_floordiv"; "fixed_mod" ]
let no_room_methods = [ "value"; "low_bits"; "unchecked"; "set_unchecked"; "context"; "set"; "put" ]
(* those with a form that puts the result in their last argument *)
let result_last = Hashtbl.create 16
let () = List.iter (fun f -> Hashtbl.replace result_last ("snakehead::" ^ f) ())
    [ "div"; "truediv"; "mod"; "floordiv"; "lshift"; "rshift"; "lshift_masked"; "own::mod"; "own::floordiv"; "floordiv64"; "mod64"; "lshift64";
      "rshift64"; "pow64"; "fixed_lshift"; "fixed_rshift"; "fixed_floordiv"; "fixed_mod"; "ipow"; "delegate" ]
(* The runtime's other functions that write a local given by name, wherever it stands among the arguments *)
let writes_args = Hashtbl.create 16
let () = List.iter (fun f -> Hashtbl.replace writes_args ("snakehead::" ^ f) ()) [ "range_bounds"; "replace"; "quick_int"; "quick_add"; "quick_sub"; "quick_mul"; "quick_items"; "quick_row"; "quick_ints" ]
let quiet_methods = [ "value"; "low_bits"; "unchecked"; "set_unchecked"; "set_asked"; "context"; "append"; "set"; "put" ]

(* the name without its last template arguments: "snakehead::fixed_add<T>" *)
let bare f = match String.index_opt f '<' with Some i when f.[String.length f - 1] = '>' -> String.sub f 0 i | _ -> f

(* Whether the function being looked at is on a cycle of calls (frame's [recursive]): a call of
   its that may make a big int is then followed by a safe point, as a loop's is preceded by one:
   what it makes is made again at every depth. *)
let on_cycle = ref false

(* an element, or one value of a tuple that is one, read into the last argument: list::item as a function *)
let reads_item f = let f = bare f in f = "snakehead::item_u64" || f = "snakehead::item_part"

(* The operations of dynamic code (snakehead/dynamic.hpp): each that may run the program's code or
   allocate any amount has its safe point inside. These do neither. *)
let dyn_prefix = "snakehead::dyn::"
let dyn_quiet = List.map (fun f -> dyn_prefix ^ f) [ "unbound"; "empty_dict"; "no_arguments"; "bound"; "free"; "defined"; "to_int"; "to_float"; "to_bool"; "to_str"; "as_bool"; "as_int"; "as_float"; "as_str"; "is_tuple_value" ]
let is_dyn_operation f =
  starts "snakehead::num::" f
  || starts dyn_prefix f
  && List.mem (String.sub f (String.length dyn_prefix) (String.length f - String.length dyn_prefix))
    [ "add"; "sub"; "iadd"; "isub"; "mul"; "truediv"; "floordiv"; "mod"; "bit_and"; "bit_or"; "bit_xor"; "lshift"; "rshift"; "arith"; "eq"; "ne"; "lt"; "le"; "gt"; "ge"; "truth";
      "len"; "neg"; "absolute"; "is_in"; "eq_pair"; "zip_of"; "loop_pairs"; "is_not_in"; "str_text"; "repr_text"; "plain_text"; "type_of"; "id_of"; "getattr_or"; "hasattr_of"; "setattr_value"; "whole_of"; "number_of"; "getitem"; "setitem"; "delitem"; "getslice"; "setslice"; "getattr"; "method_held"; "method_there"; "setattr"; "callmethod"; "callmethod_spread"; "call"; "call_spread"; "keywords_of"; "positional_of"; "index_value"; "str_to_find"; "unpacked"; "lesser"; "greater"; "exact_int"; "exact_str"; "run" ]

(* list<T>::filled(n, x): what it allocates is said by its operand's mark (mark_bulk), as for xs * n *)
let filled = "::filled"
(* list<T>::same(n, x), [x for _ in range(n)]: a loop's work, that no mark says *)
let same = "::same"
(* a list with room for the elements it is about to have (list<T>::with_room, to_fill, room_of): one allocation, of no more than there is *)
let makes_room f = String.ends_with ~suffix:"::with_room" f || String.ends_with ~suffix:"::to_fill" f || String.ends_with ~suffix:"::room_of" f

let reach_of (g : C.expr) =
  match g with
  | C.Id f when List.mem f dyn_quiet || starts "snakehead::dyn::is_a" f || starts "snakehead::dyn::is_exactly" f || starts "snakehead::dyn::as_a<" f -> Quiet
  | C.Id f when is_dyn_operation f || starts "snakehead::dyn::attr_as<" f || starts "snakehead::dyn::object_attr<" f -> Steps
  | C.Lined (k, _) when k = C.mark_pure || (k = C.mark_quiet && not !on_cycle) -> Quiet
  | C.Lined (k, _) when k = C.mark_quiet -> Steps
  | C.Lined (k, _) when k = C.mark_int -> Quiet
  | C.Lined (k, _) when k = C.mark_enter -> Steps
  | C.Lined (k, _) when k = C.mark_steps -> Steps
  | C.Id f when Hashtbl.mem quiet_calls f || Hashtbl.mem quiet_calls (bare f) || starts "static_cast<" f || starts "snakehead::make<" f
                || starts "snakehead::unset<" f || starts "snakehead::own::" f && not (starts "snakehead::own::append" f) -> Quiet
  | C.Id f when is_access f || String.ends_with ~suffix:filled f || makes_room f -> Quiet
  | C.Id f when starts "::snk::" f -> Steps
  | C.Dot (_, m) when List.mem m quiet_methods -> Quiet
  | C.Arrow _ -> Steps
  | _ -> Bulk

(* whether what is called allocates nothing: no room, no int *)
let roomless (g : C.expr) =
  match g with
  | C.Lined (k, _) -> k = C.mark_pure
  | C.Id f -> Hashtbl.mem no_room f || Hashtbl.mem no_room (bare f) || starts "static_cast<" f || starts "snakehead::unset<" f || is_access f
  | C.Dot (_, m) -> List.mem m no_room_methods
  | _ -> false

(* Whether an expression makes a call that [skip] does not pass over (its arguments are looked
   at all the same). A name with a parenthesis in it is code the lowering wrote as text (a
   lambda), counted as a call. *)
let rec calls_but (skip : C.expr -> bool) (e : C.expr) =
  let go = calls_but skip in
  match e with
  | C.Id s -> opaque s
  | C.Line _ | C.Rows _ -> false
  | C.Call (C.Id f, _) when is_root_fn f || is_unfilled f -> false
  | C.Call (C.Id f, xs) when is_access f -> List.exists go xs
  | C.Lined (k, a) when k = C.mark_bulk || k = C.mark_int || k = C.mark_enter -> not (skip e) || go a
  | C.Call (C.Dot (a, "index"), []) -> go a   (* a union's member, not a list's index(x) *)
  (* a character of a str compared: nothing allocated, as for s[i] of a list (at_asked, item: Lexpr) *)
  | C.Call (C.Dot (s, ("code_at" | "code_unchecked" | "item" | "found" | "item_asked" | "item_proven" | "code" | "at_asked" | "unchecked_asked" | "size_asked" | "unshared" | "look" | "each_asked")), xs) -> go s || List.exists go xs
  | C.Call (C.Id f, xs) when f = "snakehead::text_has" || reads_item f -> List.exists go xs
  | C.Call (g, xs) -> not (skip g) || (match g with C.Id _ | C.Lined (_, C.Id _) -> false | _ -> go g) || List.exists go xs
  | C.Bin (_, a, b) | C.Index (a, b) -> go a || go b
  | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> go a
  | C.Cond (a, b, c) -> go a || go b || go c
  | C.Braced (_, xs) -> List.exists go xs

(* whether it calls anything *)
let calls = calls_but (function C.Lined (k, _) -> k = C.mark_int | _ -> false)
(* whether it may allocate: then a loop's step has a safe point. What is not known to allocate nothing
   does: a display, a closure (Braced), a call of the runtime's not in no_room *)
(* ([in_roots]: in the values stored into slots too, for the statements the pass has made: quiet_checks) *)
let in_roots = ref false
let rec allocates_any (e : C.expr) =
  let go = allocates_any in
  match e with
  | C.Id s -> opaque s
  | C.Line _ -> false
  | C.Rows _ -> true
  | C.Call (C.Id f, xs) when is_root_fn f -> !in_roots && List.exists go xs
  | C.Call (C.Id f, []) when is_unfilled f -> false
  | C.Lined (k, _) when k = C.mark_bulk || k = C.mark_int -> true
  | C.Call (C.Dot (a, "index"), []) -> go a
  | C.Call (C.Dot (C.Lined (k, _), _), _) | C.Index (C.Lined (k, _), _) when k = C.mark_text -> true
  | C.Call (C.Dot (s, ("code_at" | "code_unchecked" | "item" | "found" | "item_asked" | "item_proven" | "code" | "at_asked" | "unchecked_asked" | "size_asked" | "unshared" | "look" | "each_asked")), xs) -> go s || List.exists go xs
  | C.Call (C.Id f, xs) when f = "snakehead::text_has" || reads_item f -> List.exists go xs
  (* (eight bytes may be a big int) *)
  | C.Call (C.Id ("snakehead::structs::read_uint" | "snakehead::structs::read_int"), ([ _; _; C.Id ("1" | "2" | "4"); _ ] as xs)) -> List.exists go xs
  | C.Call (g, xs) -> not (roomless g) || (match g with C.Id _ | C.Lined (_, C.Id _) -> false | _ -> go g) || List.exists go xs
  | C.Bin (_, a, b) | C.Index (a, b) -> go a || go b
  | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> go a
  | C.Cond (a, b, c) -> go a || go b || go c
  | C.Braced (t, xs) -> not (match t with Some t -> starts "std::tuple<" t | None -> false) || List.exists go xs

(* The program's statements whose own operation allocates something other than an int, by id
   (Effects.stmt_makes): noted as they are lowered, so that a form this pass does not see in the C++ counts *)
let makes : (int, unit) Hashtbl.t = Hashtbl.create 64
let note_makes ranges (s : Hir.stmt) =
  if enabled () then if Semantic.Effects.stmt_makes ranges s then Hashtbl.replace makes s.id () else Hashtbl.remove makes s.id
(* whether a collection may run in it: any call but those that reach no safe point *)
let collects = calls_but (fun g -> reach_of g = Quiet)
(* whether it calls something that may allocate any amount: not the program's functions and
   methods, which have safe points of their own or allocate a bounded amount *)
let bulk = calls_but (fun g -> reach_of g <> Bulk)

(* Whether the text [s] has the name [x] in it, as a whole word. *)
let mentions x s =
  let n = String.length s and m = String.length x in
  let word c = match c with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false in
  let rec at i =
    i + m <= n
    && ((String.sub s i m = x && (i = 0 || not (word s.[i - 1])) && (i + m = n || not (word s.[i + m]))) || at (i + 1)) in
  m > 0 && at 0

(* The members of the class of the method being lowered (frame): the C++ writes one of the object's own as its
   name alone (`left`, `step()`), or a base's by the class (`A::step()`, super().step()), which is a use of `this` *)
let members : (string, unit) Hashtbl.t = Hashtbl.create 16
let of_this s =
  Hashtbl.length members > 0
  && (let less n = if String.ends_with ~suffix:"lent" s then String.sub s 0 (String.length s - n) else s in
      Hashtbl.mem members s || Hashtbl.mem members (less 5) || Hashtbl.mem members (less 4)
      || (match String.rindex_opt s ':' with
          | Some i when i > 1 && s.[i - 1] = ':' -> (let less n = String.sub s (i + 1) (max 0 (String.length s - i - 1 - n)) in
                                                       Hashtbl.mem members (less 0) || (String.ends_with ~suffix:"lent" s && (Hashtbl.mem members (less 5) || Hashtbl.mem members (less 4))))
          | _ -> false))

let rec uses x (e : C.expr) =
  match e with
  | C.Id s -> s = x || opaque s || mentions x s || (x = "this" && of_this s)  (* text with a call: maybe *)
  | C.Line _ | C.Rows _ -> false
  | C.Call (g, xs) -> uses x g || List.exists (uses x) xs
  | C.Bin (_, a, b) | C.Index (a, b) -> uses x a || uses x b
  | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> uses x a
  | C.Cond (a, b, c) -> uses x a || uses x b || uses x c
  | C.Braced (_, xs) -> List.exists (uses x) xs

let init_exprs = function C.NoInit -> [] | C.Eq e -> [ e ] | C.Brace es -> es

(* the expressions of a statement itself, not of the statements in it *)
let own_exprs (x : C.stmt) =
  match x.st with
  | C.Decl (_, _, i) -> init_exprs i
  | C.ExprS e -> [ e ]
  | C.Return e -> Option.to_list e
  | C.If (c, _, _) | C.Check (c, _) | C.While (c, _) | C.Switch (c, _) -> [ c ]
  | C.Test (C.TRequire (e, _) | C.TMissed (e, _)) | C.Test (C.TRaise (e, _)) -> [ e ]
  | C.For (h, _) -> [ h.fstart; h.fcond; h.fstep ]
  | C.ForEach (_, _, r, _) -> [ r ]
  | C.WithGuard (m, _, _, _, _, _) -> [ m ]
  | _ -> []

let sub_stmts (x : C.stmt) =
  match x.st with
  | C.If (_, a, d) -> a @ d
  | C.Check (_, s) -> [ s ]
  | C.While (_, a) | C.For (_, a) | C.ForEach (_, _, _, a) | C.Block a | C.Switch (_, a) -> a
  | C.TryGuard (a, hs, o, fin) -> a @ List.concat_map (fun (_, _, h) -> h) hs @ Option.value o ~default:[] @ Option.value fin ~default:[]
  | C.WithGuard (_, _, _, a, c, _) -> a @ c
  | _ -> []

let rec stmt_calls (x : C.stmt) = List.exists calls (own_exprs x) || List.exists stmt_calls (sub_stmts x)
let own_allocates (x : C.stmt) =
  (match x.st with
   | C.TryGuard _ | C.WithGuard _ -> true
   | C.Comment _ | C.Decl _ | C.ExprS _ | C.Return _ | C.If _ | C.Check _ | C.Test _ | C.While _ | C.For _ | C.ForEach _ | C.Block _
   | C.Break | C.Continue | C.Switch _ | C.Case _ | C.Blank -> false)
  || (match x.src with Some id -> Hashtbl.mem makes id | None -> false)
  || List.exists allocates_any (own_exprs x)
let rec stmt_allocates (x : C.stmt) = own_allocates x || List.exists stmt_allocates (sub_stmts x)
(* (a loop's interrupt check, in a program with threads: a stopping point (SPEC.md 5.3 T5), at which
   this thread's frames may be traced. It is no reason for a safe point, which goes by stmt_calls.) *)
let rec stmt_collects (x : C.stmt) =
  List.exists collects (own_exprs x) || List.exists stmt_collects (sub_stmts x)
  || (match x.st with C.Test (C.TSafepoint _) -> !Syntax.Threads.on | _ -> false)
(* A loop over tuples unpacked, whose body is [a]: does it hold each tuple in a local of its own beside the names? *)
let holds_value (a : C.stmt list) = List.exists (fun x -> stmt_collects x || stmt_allocates x) a
let rec stmt_uses v (x : C.stmt) = List.exists (uses v) (own_exprs x) || List.exists (stmt_uses v) (sub_stmts x)

(* -- the caller keeps the arguments (SNAKEHEAD_CALLER_ROOTS, an experiment: docs/design/caller-roots.md) ------------

   A function that only direct calls of compiled code reach (Borrowed.closed) may rely on its caller for a parameter: the
   caller holds the argument in a slot of its own, or is itself lent it, until the call has returned, and the function has
   no slot for it. Which ones do is found by lowering the program twice: the first time each function says what it needs
   (note_facts), [solve] finds what relies on what, and the second time the frames are made by it.

   The lowering puts a mark on each argument of such a call (Lexpr): the callee, the parameter's place and the C++ type. *)
type lender = { callee : string; place : int; ctype : string; func : bool (* a function value: converted before it is kept *);
                on_this : bool (* the mark is on the name of a method of `this` *) }
type policy =
  | Never
  | Always
  | Frameless  (* only where the callee then has no frame at all *)
  | Free  (* only where no caller needs a slot for it that it would not have anyway *)
let policy = lazy (match Sys.getenv_opt "SNAKEHEAD_CALLER_ROOTS" with
    | Some ("1" | "on" | "frameless") -> Frameless
    | Some "always" -> Always
    | Some "free" -> Free
    | _ -> Never)
let lending = ref false      (* this program is compiled so (start_lending) *)
let recording = ref false    (* the first lowering *)
let lenders : (int, lender) Hashtbl.t = Hashtbl.create 64
let lender_ids : (lender, int) Hashtbl.t = Hashtbl.create 64
let lender_base = 1000
let lender_mark l =
  match Hashtbl.find_opt lender_ids l with
  | Some n -> n
  | None ->
    let n = - lender_base - Hashtbl.length lender_ids in
    Hashtbl.replace lender_ids l n; Hashtbl.replace lenders n l; n
let lender k = if k <= - lender_base then Hashtbl.find_opt lenders k else None
let relied : (string * int, unit) Hashtbl.t = Hashtbl.create 64
let relies (l : lender) = Hashtbl.mem relied (l.callee, l.place)
(* whether anything of the callee does: then its C++ name says so, so that whatever else names it does not compile *)
let relying : (string, unit) Hashtbl.t = Hashtbl.create 64
let lent_name key name =
  if not (!lending && not !recording && Hashtbl.mem relying key) then name
  else if String.ends_with ~suffix:"_" name then name ^ "lent" else name ^ "_lent"   (* (C++ reserves two underscores) *)

(* What a function said of itself: the parameters it needs kept (by place), those it needs kept only if a callee relies on them, the
   callee's that would give it a slot of its own, and whether it has one anyway. *)
type facts = { key : string; needs : int list; passes : (int * (string * int)) list; would : (string * int) list; framed : bool }
let all_facts : facts list ref = ref []
(* The arguments that a caller has no slot for of its own accord, by the parameter they are given for: at a cost, unless it is a
   parameter of the caller's own (given here) that is lent to it in turn *)
let sites : ((string * int) * (string * int) option) list ref = ref []
let note_facts f = all_facts := f :: !all_facts

let solve () =
  let facts = Array.of_list !all_facts in
  let framed = Array.map (fun f -> f.framed) facts in
  let frameless = Lazy.force policy = Frameless in
  let dear = Hashtbl.create 64 in   (* (Free: those some caller would pay for) *)
  let again = ref true in
  while !again do
    again := false;
    Hashtbl.reset relied;
    let more = ref true in
    while !more do
      more := false;
      Array.iteri (fun n f ->
          if not (frameless && framed.(n)) then
            let add i = if not (Hashtbl.mem relied (f.key, i) || Hashtbl.mem dear (f.key, i)) then (Hashtbl.replace relied (f.key, i) (); more := true) in
            List.iter add f.needs;
            List.iter (fun (i, g) -> if Hashtbl.mem relied g then add i) f.passes) facts
    done;
    if Lazy.force policy = Free then
      List.iter (fun (g, own) ->
          if Hashtbl.mem relied g && not (Hashtbl.mem dear g) && not (match own with Some p -> Hashtbl.mem relied p | None -> false) then
            (Hashtbl.replace dear g (); again := true)) !sites;
    if frameless then
      Array.iteri (fun n f -> if not framed.(n) && List.exists (Hashtbl.mem relied) f.would then (framed.(n) <- true; again := true)) facts
  done;
  Hashtbl.iter (fun (k, _) () -> Hashtbl.replace relying k ()) relied;
  if Sys.getenv_opt "SNAKEHEAD_CALLER_ROOTS_WHY" <> None then begin
    Printf.eprintf "caller roots: %d functions, %d lent to, %d parameters\n" (Array.length facts) (Hashtbl.length relying) (Hashtbl.length relied)
  end

(* The marks on [v] given as an argument, or as a receiver ([this]: on the target itself), in the expression *)
let marks_on v (e : C.expr) =
  let acc = ref [] in
  let rec bare (e : C.expr) = match e with C.Lined (_, e) -> bare e | e -> e in
  let rec go (e : C.expr) = match e with
    | C.Lined (k, a) ->
      (match lender k with
       | Some l -> if (match bare a with C.Id s -> if l.on_this then v = "this" else s = v | _ -> false) then acc := l :: !acc
       | None -> ());
      go a
    | C.Call (g, xs) -> go g; List.iter go xs
    | C.Bin (_, a, b) | C.Index (a, b) -> go a; go b
    | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) -> go a
    | C.Cond (a, b, c) -> go a; go b; go c
    | C.Braced (_, xs) -> List.iter go xs
    | C.Id _ | C.Line _ | C.Rows _ -> () in
  go e;
  !acc
let stmt_marks_on v (x : C.stmt) = if !lending then List.concat_map (marks_on v) (own_exprs x) else []

(* Every expression of the statements, rewritten: [f] gives what takes the place of a mark's [k, a], or None to go on below it *)
let map_exprs (f : int -> C.expr -> C.expr option) (xs : C.stmt list) : C.stmt list =
  let rec ex (e : C.expr) : C.expr = match e with
    | C.Lined (k, a) -> (match f k a with Some e -> ex_below e | None -> C.Lined (k, ex a))
    | _ -> ex_below e
  and ex_below e = match e with
    | C.Lined (k, a) -> C.Lined (k, ex a)
    | C.Id _ | C.Line _ | C.Rows _ -> e
    | C.Call (g, xs) -> C.Call (ex g, List.map ex xs)
    | C.Bin (op, a, b) -> C.Bin (op, ex a, ex b)
    | C.Un (op, a) -> C.Un (op, ex a)
    | C.Dot (a, m) -> C.Dot (ex a, m)
    | C.Arrow (a, m) -> C.Arrow (ex a, m)
    | C.Index (a, b) -> C.Index (ex a, ex b)
    | C.Cond (a, b, c) -> C.Cond (ex a, ex b, ex c)
    | C.Braced (t, xs) -> C.Braced (t, List.map ex xs)
    | C.Post (op, a) -> C.Post (op, ex a) in
  let init = function C.NoInit -> C.NoInit | C.Eq e -> C.Eq (ex e) | C.Brace es -> C.Brace (List.map ex es) in
  let rec st (x : C.stmt) = { x with C.st = (match x.C.st with
      | C.Decl (t, n, i) -> C.Decl (t, n, init i)
      | C.ExprS e -> C.ExprS (ex e)
      | C.Return e -> C.Return (Option.map ex e)
      | C.If (c, a, d) -> C.If (ex c, go a, go d)
      | C.Check (c, s) -> C.Check (ex c, st s)
      | C.While (c, a) -> C.While (ex c, go a)
      | C.Switch (c, a) -> C.Switch (ex c, go a)
      | C.Test (C.TRequire (e, l)) -> C.Test (C.TRequire (ex e, l))
      | C.Test (C.TMissed (e, l)) -> C.Test (C.TMissed (ex e, l))
      | C.Test (C.TRaise (e, l)) -> C.Test (C.TRaise (ex e, l))
      | C.For (h, a) -> C.For ({ h with fstart = ex h.fstart; fcond = ex h.fcond; fstep = ex h.fstep }, go a)
      | C.ForEach (t, n, r, a) -> C.ForEach (t, n, ex r, go a)
      | C.Block a -> C.Block (go a)
      | C.TryGuard (a, hs, o, fin) ->
        C.TryGuard (go a, List.map (fun (t, v, h) -> (t, v, go h)) hs, Option.map go o, Option.map go fin)
      | C.WithGuard (m, t, v, a, c, l) -> C.WithGuard (ex m, t, v, go a, go c, l)
      | st -> st) }
  and go xs = List.map st xs in
  go xs

(* The marks taken off. What a callee relies on must have been seen to by then. *)
let unmarked ?(seen = false) body =
  if not !lending then body
  else map_exprs (fun k a -> match lender k with
      | Some l when relies l && not seen && not !recording ->
        failwith (Printf.sprintf "caller roots: an argument of %s (%d) in a body without a frame is not kept" l.callee l.place)
      | Some _ -> Some a
      | None when k <= - 1_000_000_000 -> failwith "caller roots: an argument's slot has no store"
      | None -> None) body

(* an argument kept in a slot of the caller's for the call alone: the marks' numbers of those slots' names *)
let arg_prefix = "snk_arg_"
let is_arg n = starts arg_prefix n
let arg_base = 1_000_000_000
let arg_names : (int, string * lender) Hashtbl.t = Hashtbl.create 16
let arg_mark k = k <= - arg_base

(* A statement that uses [v] once, as an argument of its only call: the callee keeps its
   parameter itself, so [v] need not be kept across that call. (Not if it relies on the caller for it.) *)
let rec passed_only v (x : C.stmt) =
  passed_once v x && not (List.exists relies (stmt_marks_on v x))
and passed_once v (x : C.stmt) =
  sub_stmts x = []
  && (let rec ncalls (e : C.expr) = match e with
      | C.Call (C.Id f, xs) when is_root_fn f || is_access f -> List.fold_left (fun n e -> n + ncalls e) 0 xs
      (* (print() that makes its arguments' texts one after the other keeps none of them itself: str.hpp) *)
      | C.Call (C.Id ("snakehead::print_in_turn" | "snakehead::print_in_turn_with" | "snakehead::print_stderr_in_turn_with"), _) -> 2
      | C.Call (g, xs) -> 1 + ncalls g + List.fold_left (fun n e -> n + ncalls e) 0 xs
      | C.Id s -> if opaque s then 2 else 0
      | C.Line _ | C.Rows _ -> 0
      | C.Bin (_, a, b) | C.Index (a, b) -> ncalls a + ncalls b
      | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> ncalls a
      | C.Cond (a, b, c) -> ncalls a + ncalls b + ncalls c
      | C.Braced (_, xs) -> List.fold_left (fun n e -> n + ncalls e) 0 xs in
      List.fold_left (fun n e -> n + ncalls e) 0 (own_exprs x) = 1)
  && List.exists (fun e ->
      let rec direct (e : C.expr) = match e with
        (* (a dynamic call's arguments, which its callee keeps; an operation's operands are not read
           after its safe point) *)
        | C.Call (C.Id f, xs) when is_dyn_operation f ->
          let args = List.concat_map (function C.Braced (None, ys) -> ys | x -> [ x ]) xs in
          List.exists (function C.Id s -> s = v | _ -> false) args || List.exists direct args
        (* (a call of a method of `this`: its receiver, which the method keeps as an argument) *)
        | C.Call (C.Id m, _) when v = "this" && of_this m -> true
        | C.Call (_, xs) -> List.exists (function C.Id s -> s = v | C.Lined (k, C.Id s) when lender k <> None -> s = v | _ -> false) xs || List.exists direct xs
        | C.Bin (_, a, b) -> direct a || direct b
        | C.Un (_, a) | C.Lined (_, a) -> direct a
        | _ -> false in
      direct e) (own_exprs x)

(* Whether [v], holding its value at the start of [rest], may be used after a call made while
   it holds it, in which a collection may run. A compound statement that uses it counts as such
   a use if it makes such a call. *)
let live_across v (rest : C.stmt list) =
  let rec go crossed = function
    | [] -> false
    | (x : C.stmt) :: tl ->
      let u = stmt_uses v x and c = stmt_collects x in
      if u && (crossed || (c && not (passed_only v x))) then true
      else go (crossed || c) tl in
  go false rest

(* The locals that need a slot: each one live across a call after one of its definitions.
   A local assigned after its declaration, and a loop variable, are judged on the rest of
   their scope as a whole (any use after any call). *)
let needed ~(params : string list) (body : C.stmt list) =
  let need = Hashtbl.create 16 in
  let assigned = Hashtbl.create 16 in
  let rec note_assign (e : C.expr) = match e with
    | C.Bin ("=", C.Id n, r) -> Hashtbl.replace assigned n (); note_assign r
    | C.Call (g, xs) -> note_assign g; List.iter note_assign xs
    | C.Bin (_, a, b) | C.Index (a, b) -> note_assign a; note_assign b
    | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> note_assign a
    | C.Cond (a, b, c) -> note_assign a; note_assign b; note_assign c
    | C.Braced (_, xs) -> List.iter note_assign xs
    | C.Id _ | C.Line _ | C.Rows _ -> () in
  let rec all_assigns (xs : C.stmt list) = List.iter (fun x -> List.iter note_assign (own_exprs x); all_assigns (sub_stmts x)) xs in
  all_assigns body;
  let whole v rest = (* any use after any call, anywhere in the rest *)
    List.exists stmt_collects rest && List.exists (stmt_uses v) rest in
  List.iter (fun p -> if (if Hashtbl.mem assigned p then whole p body else live_across p body) then Hashtbl.replace need p ()) params;
  let rec block (xs : C.stmt list) =
    match xs with
    | [] -> ()
    | x :: rest ->
      (match x.st with
       | C.Decl (_, n, _) ->
         if (if Hashtbl.mem assigned n then whole n (x :: rest) else live_across n rest) then Hashtbl.replace need n ()
       | C.ForEach (_, n, _, a) -> if whole n a then Hashtbl.replace need n ()
       | _ -> ());
      List.iter (fun (b : C.stmt list) -> block b) (sub_blocks x);
      block rest
  and sub_blocks (x : C.stmt) = match x.st with
    | C.If (_, a, d) -> [ a; d ]
    | C.While (_, a) | C.For (_, a) | C.ForEach (_, _, _, a) | C.Block a | C.Switch (_, a) -> [ a ]
    | C.TryGuard (a, hs, o, fin) -> a :: List.map (fun (_, _, h) -> h) hs @ Option.to_list o @ Option.to_list fin
    | C.WithGuard (_, _, _, a, c, _) -> [ a; c ]
    | C.Check (_, s) -> [ [ s ] ]
    | _ -> [] in
  block body;
  need

module Names = Set.Make (String)

(* The locals of [names] that need a slot, by where each is live: those that some path from a call in which a collection may
   run still reads. [needed] takes a compound statement as one use and one call, so in it every name that a match reads
   before the call of its arm has a slot; here each branch is judged alone. A try and a with are still judged as [needed]
   does, as an exception leaves them anywhere. Not for a generator's machine, whose labels enter its blocks. *)
type flow = { leave : Names.t; brk : Names.t; cont : Names.t }  (* what is read after a return or an exception, a break, a continue *)

let live_needed ?(passing = fun (_ : string) (_ : lender) -> ()) ~(params : string list) ~(names : string -> bool) (body : C.stmt list) =
  let need = ref Names.empty in
  let is_word c = match c with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false in
  let split s =
    if String.for_all is_word s then [ s ]
    else
      let acc = ref [] and from = ref 0 in
      let upto i = if i > !from then acc := String.sub s !from (i - !from) :: !acc in
      String.iteri (fun i c -> if not (is_word c) then (upto i; from := i + 1)) s;
      upto (String.length s);
      !acc in
  (* a name bound to a part of what another holds (auto& x = v): who reads it reads that *)
  let bound : (string, C.expr list) Hashtbl.t = Hashtbl.create 8 in
  let binding n = List.map String.trim (String.split_on_char ',' (String.sub n 1 (String.length n - 2))) in
  let rec note (x : C.stmt) =
    (match x.st with
     | C.Decl (t, n, i) ->
       let ns = if n <> "" && n.[0] = '[' then binding n else [ n ] in
       if String.contains t '&' || (n <> "" && n.[0] = '[') then List.iter (fun n -> Hashtbl.add bound n (init_exprs i)) ns
     | C.ForEach (t, n, r, _) ->
       let ns = if n <> "" && n.[0] = '[' then binding n else [ n ] in
       if String.contains t '&' then List.iter (fun n -> Hashtbl.add bound n [ r ]) ns
     | _ -> ());
    List.iter note (sub_stmts x) in
  List.iter note body;
  let rec texts acc (e : C.expr) = match e with
    | C.Id s -> s :: acc
    | C.Line _ | C.Rows _ -> acc
    | C.Call (g, xs) -> List.fold_left texts (texts acc g) xs
    | C.Bin (_, a, b) | C.Index (a, b) -> texts (texts acc a) b
    | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> texts acc a
    | C.Cond (a, b, c) -> texts (texts (texts acc a) b) c
    | C.Braced (_, xs) -> List.fold_left texts acc xs in
  (* what a text reads, and all that is reached from it by the bindings: the names, and whether any of it is opaque *)
  let read : (string, Names.t * bool) Hashtbl.t = Hashtbl.create 64 in
  let read_by s = match Hashtbl.find_opt read s with
    | Some r -> r
    | None ->
      let seen = Hashtbl.create 8 and found = ref Names.empty and unknown = ref false in
      let rec text s =
        if opaque s then unknown := true;
        if of_this s && names "this" then found := Names.add "this" !found;
        List.iter (fun w ->
            if not (Hashtbl.mem seen w) then begin
              Hashtbl.replace seen w ();
              if names w then found := Names.add w !found;
              List.iter (fun es -> List.iter text (List.fold_left texts [] es)) (Hashtbl.find_all bound w)
            end) (split s) in
      text s;
      Hashtbl.replace read s (!found, !unknown);
      (!found, !unknown) in
  let reads scope e =
    List.fold_left (fun acc s -> let found, unknown = read_by s in Names.union acc (if unknown then Names.union scope found else found)) Names.empty (texts [] e) in
  let all_reads scope es = List.fold_left (fun acc e -> Names.union acc (reads scope e)) Names.empty es in
  let keep s = need := Names.union !need s in
  (* (what the statement's call is given, and nothing reads later: kept by the callee, or here if that relies on it) *)
  let keep_used x r = keep (Names.filter (fun v ->
      let passed = passed_only v x in
      if passed then List.iter (passing v) (stmt_marks_on v x);
      not passed) r) in
  (* (a name declared where one outside has it already is another: what is read may be that one) *)
  let kill scope n s =
    List.fold_left (fun s n -> if Names.mem n scope then s else Names.remove n s) s (if n <> "" && n.[0] = '[' then binding n else [ n ]) in
  let rec inside scope (x : C.stmt) =
    let scope = List.fold_left (fun acc x -> declared x acc) scope (sub_stmts x) in
    List.fold_left (fun acc x -> Names.union acc (inside scope x)) (all_reads scope (own_exprs x)) (sub_stmts x)
  and declared (x : C.stmt) scope = match x.st with
    | C.Decl (_, n, _) when names n -> Names.add n scope
    | _ -> scope in
  (* what is read from the statement on, given what is read after it *)
  let rec block f scope xs after =
    match xs with
    | [] -> after
    | x :: rest ->
      let scope' = declared x scope in
      stmt f scope x (block f scope' rest after)
  and stmt f scope (x : C.stmt) after =
    (* the expressions of a statement without others in it: [held], what is read after them *)
    let own held =
      let es = own_exprs x in
      let r = all_reads scope es in
      if List.exists collects es then begin
        keep held;
        keep_used x r
      end;
      Names.union held r in
    let head es held =
      let r = all_reads scope es in
      let l = Names.union held r in
      if List.exists collects es then keep l;
      l in
    (* what the next round of the loop reads of the names outside it (as if none were assigned first: one walk of a body, and not
       two at each level of the loops in it) *)
    let round () = Names.inter scope (inside scope x) in
    match x.st with
    | C.Decl (_, n, _) -> own (kill scope n after)
    | C.ExprS (C.Bin ("=", C.Id n, r)) when names n && not (Names.mem n (reads scope r)) ->
      (* (an exception between the call and the assignment leaves the old value: [leave] has it if a handler reads it) *)
      let held = Names.union (Names.remove n after) f.leave in
      let u = reads scope r in
      if collects r then (keep held; keep_used x u);
      Names.union held u
    | C.ExprS _ -> own (Names.union after f.leave)
    | C.Return _ | C.Test (C.TRaise _) -> own f.leave
    | C.Test (C.TSafepoint _) -> if !Syntax.Threads.on then keep after; Names.union after f.leave
    | C.Test _ -> own (Names.union after f.leave)
    | C.Break -> f.brk
    | C.Continue -> f.cont
    | C.If (c, a, d) -> head [ c ] (Names.union (block f scope a after) (block f scope d after))
    | C.Check (c, s) -> head [ c ] (Names.union (stmt f scope s after) after)
    | C.Block a -> block f scope a after
    | C.While (c, a) ->
      let again = Names.union after (round ()) in
      head [ c ] (Names.union again (block { f with brk = after; cont = again } scope a again))
    | C.For (h, a) ->
      let again = Names.union (Names.union after (round ())) (all_reads scope [ h.fcond; h.fstep ]) in
      let l = Names.union again (block { f with brk = after; cont = again } scope a again) in
      if List.exists collects [ h.fcond; h.fstep ] then keep l;
      let l = if h.ftype <> None then kill scope h.fvar l else l in
      let r = reads scope h.fstart in
      if collects h.fstart then keep (Names.union l r);
      Names.union l r
    | C.ForEach (_, n, r, a) ->
      let scope' = if names n then Names.add n scope else scope in
      let again = Names.union (Names.union after (round ())) (reads scope r) in
      let l = Names.union again (kill scope n (block { f with brk = after; cont = again } scope' a again)) in
      if collects r then keep l;
      l
    | C.Switch _ | C.TryGuard _ | C.WithGuard _ ->
      (* (a name of its own is read in it alone) *)
      let mine = Hashtbl.create 8 in
      let rec note_own (x : C.stmt) =
        (match x.st with C.Decl (_, n, _) | C.ForEach (_, n, _, _) when not (Names.mem n scope) -> Hashtbl.replace mine n () | _ -> ());
        List.iter note_own (sub_stmts x) in
      note_own x;
      let read = Names.filter (fun n -> not (Hashtbl.mem mine n)) (inside scope x) in
      let l = Names.union after (Names.union f.leave (Names.union f.brk (Names.union f.cont read))) in
      if stmt_collects x then keep l;
      let g = { leave = l; brk = l; cont = l } in
      let sub a = ignore (block g scope a l) in
      (match x.st with
       | C.Switch (_, a) -> sub a
       | C.TryGuard (a, hs, o, fin) -> sub a; List.iter (fun (_, _, h) -> sub h) hs; Option.iter sub o; Option.iter sub fin
       | C.WithGuard (_, _, _, a, c, _) -> sub a; sub c
       | _ -> ());
      l
    | C.Comment _ | C.Case _ | C.Blank -> after in
  let none = { leave = Names.empty; brk = Names.empty; cont = Names.empty } in
  let scope = List.fold_left (fun s p -> if names p then Names.add p s else s) Names.empty params in
  ignore (block none scope body Names.empty);
  let out = Hashtbl.create 16 in
  Names.iter (fun n -> Hashtbl.replace out n ()) !need;
  out

(* -- safe points ---------------------------------------------------------------------- *)

(* A safe point (snakehead::shadow::safe_point()): where the collector may take a step while
   compiled code runs, if the allocator asked for one and every frame under way is rooted.
   Where they go is with_safe_points' to say. Inserted before the liveness below, which then
   counts each as a call: a reference live across one is kept in a slot. *)
let safe_point_fn = "snakehead::shadow::safe_point"

let safe_point () = C.s (C.ExprS (C.Call (C.Id safe_point_fn, [])))

(* The one after an int operator that made a big int (snakehead::shadow::safe_point_big(x)) *)
let safe_point_big_fn = "snakehead::shadow::safe_point_big"
let safe_point_big x = C.s (C.ExprS (C.Call (C.Id safe_point_big_fn, [ x ])))

(* A range or a with's manager the lowering wrote as an expression that makes it (a list
   display, a call, an operator): held by C++ alone (the range-for's hidden variable, with_'s parameter)
   while the body runs. Bound to a local of its own first, in a block with the statement, so
   that a slot keeps it. So is one that something else may let go of meanwhile: a local the body
   assigns (its slot then holds the new value), and anything but a local (a field, a module's
   variable, a closure's cell: whatever the body calls may store another there). *)
let hoisted = ref 0

let fresh_held () = incr hoisted; Printf.sprintf "%s%d" held_prefix !hoisted

let hoist (x : C.stmt) : C.stmt list =
  (* (xs + ys, xs * 2, a | b: an operator makes a new container too) *)
  let rec made (e : C.expr) =
    calls e || (match e with C.Braced _ | C.Rows _ | C.Bin _ -> true | C.Cond (_, a, b) -> made a || made b | _ -> false) in
  let plain n = n <> "" && String.for_all (function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false) n in
  (* whether the body may write the local n: an assignment, or n passed by name to a call of the
     runtime's (an out parameter) *)
  let rec writes n (e : C.expr) =
    let go = writes n in
    match e with
    | C.Bin (op, C.Id m, r) when assigns op -> m = n || go r
    | C.Call (g, xs) ->
      go g || List.exists go xs
      || (not (match g with C.Id f -> starts "::snk::" f || is_dyn_operation f | _ -> false)
          && List.exists (function C.Id m | C.Un ("&", C.Id m) -> m = n | _ -> false) xs)
    | C.Bin (_, a, b) | C.Index (a, b) -> go a || go b
    | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> go a
    | C.Cond (a, b, c) -> go a || go b || go c
    | C.Braced (_, xs) -> List.exists go xs
    | C.Id t -> String.contains t '(' && mentions n t
    | C.Line _ | C.Rows _ -> false in
  let rec stmt_writes n (x : C.stmt) = List.exists (writes n) (own_exprs x) || List.exists (stmt_writes n) (sub_stmts x) in
  let let_go ?(before = false) (e : C.expr) body =
    (before || List.exists stmt_calls body || List.exists stmt_collects body)
    && (match e with
        | C.Id "this" -> false
        | C.Id n when plain n -> List.exists (stmt_writes n) body
        | _ -> true) in
  let bind e k =
    let v = fresh_held () in
    (* (a value of its own where another thread may store another between two reads of the place) *)
    let t = match e with C.Id _ -> "auto&&" | _ -> if !Syntax.Threads.on then "auto" else "auto&&" in
    [ { x with st = C.Block [ C.s (C.Decl (t, v, C.Eq e)); k (C.Id v) ] } ] in
  (* a loop whose step is unpacked (for (auto [k, v] : d)): the same of each step's value, where a
     collection may run in the body, which may have let go of it (d[k] = ...) *)
  let parts (x : C.stmt) = match x.st with
    | C.ForEach (_, n, r, a) when n <> "" && n.[0] = '[' && holds_value a ->
      let v = fresh_held () in
      { x with st = C.ForEach ("auto", v, r, C.s (C.Decl ("auto&", n, C.Eq (C.Id v))) :: a) }
    | _ -> x in
  let x = parts x in
  match x.st with
  (* (a list asked of before the loop, Lstmt: the list itself is what is held) *)
  | C.ForEach (t, n, C.Call (C.Dot (r, "each_asked"), own), a) ->
    if made r || let_go r a then bind r (fun r -> { x with st = C.ForEach (t, n, C.Call (C.Dot (r, "each_asked"), own), a) }) else [ x ]
  | C.ForEach (t, n, r, a) when made r || let_go r a -> bind r (fun r -> { x with st = C.ForEach (t, n, r, a) })
  (* (its __enter__ may wait, and something else let go of the manager meanwhile; the mark stays on the with) *)
  | C.WithGuard (C.Lined (k, m), t, v, a, c, l) when k = C.mark_enter ->
    if made m || let_go ~before:true m a then bind m (fun m -> { x with st = C.WithGuard (C.Lined (k, m), t, v, a, c, l) }) else [ x ]
  | C.WithGuard (m, t, v, a, c, l) when made m || let_go m a -> bind m (fun m -> { x with st = C.WithGuard (m, t, v, a, c, l) })
  (* a structured binding (auto [a, b] = f(), or of a local: C++ copies it into a hidden
     variable): the value it unpacks, kept whole in a local of its own, the names bound to its
     parts *)
  | C.Decl (_, n, C.Eq e) when n <> "" && n.[0] = '[' && not (match e with C.Id v -> is_held v | _ -> false) ->
    let v = fresh_held () in
    [ { x with st = C.Decl ("auto", v, C.Eq e) }; { x with st = C.Decl ("auto&", n, C.Eq (C.Id v)) } ]
  | _ -> [ x ]

(* hoist alone, all through the body of a function without safe points of its own (stdlib/'s): what
   it calls may have some, so its bound values and ranges need their slots as well *)
let rec hoist_all (xs : C.stmt list) : C.stmt list =
  let go = hoist_all in
  let inside (x : C.stmt) = { x with C.st = (match x.st with
      | C.If (c, a, d) -> C.If (c, go a, go d)
      | C.While (c, a) -> C.While (c, go a)
      | C.For (h, a) -> C.For (h, go a)
      | C.ForEach (t, n, r, a) -> C.ForEach (t, n, r, go a)
      | C.Block a -> C.Block (go a)
      | C.Switch (c, a) -> C.Switch (c, go a)
      | C.TryGuard (a, hs, o, fin) ->
        C.TryGuard (go a, List.map (fun (t, v, h) -> (t, v, go h)) hs, Option.map go o, Option.map go fin)
      | C.WithGuard (m, t, v, a, c, l) -> C.WithGuard (m, t, v, go a, go c, l)
      | st -> st) } in
  List.concat_map (fun x -> List.map (fun (h : C.stmt) ->
      match h.st with
      (* (a range bound to a local, in a block with its loop: not bound again) *)
      | C.Block [ d; l ] when not (h == x) -> { h with st = C.Block [ d; inside l ] }
      | _ -> inside h) (hoist x)) xs

(* What bounds the memory taken between two safe points is one on every cycle of the program: at
   the head of each loop's body that calls anything, once an iteration (step 4), and, for a
   recursion with no loop, one on each path of a function that makes a call which may come back
   to it. So outside a loop a safe point follows the first statement of a path that makes such a
   call, and later ones only where the runtime may have allocated any amount ([bulk]: a list
   built, a string formatted); a program's function called again has safe points of its own, or
   allocates a bounded amount, and an object of a fixed size needs none (a leaf that only makes
   one has no safe point: what calls it has).

   [passed]: whether every path to the statement has passed a safe point of this call of the
   function; given back for the statements after. A switch (a generator's machine, entered at
   any of its labels) counts none as passed. *)
let rec leaves (xs : C.stmt list) =
  match List.rev xs with
  | { C.st = C.Return _ | C.Test (C.TRaise _); _ } :: _ -> true
  | { C.st = C.If (_, a, d); _ } :: _ -> leaves a && leaves d
  | { C.st = C.Block a; _ } :: _ -> leaves a
  | _ -> false

(* The safe points of a loop's step that allocates: one at its head; but where only an if's branch does, at
   that branch's head, for the steps that take it; and where a statement is one int operator (b.n -= 1),
   which allocates only when its result is a big int, after it, for a big one. Every path of a step
   that allocates passes one all the same. One such if at most, so that no path passes two. *)
let rec step_safe_points (xs : C.stmt list) : C.stmt list =
  let rec place (e : C.expr) = match e with
    | C.Id n -> not (String.contains n '(')
    | C.Dot (a, _) | C.Arrow (a, _) -> place a
    | _ -> false in
  (* the place whose new value is the one thing the statement may allocate *)
  let one_int (x : C.stmt) =
    let quiet e = not (allocates_any e) in
    let is_stored f = String.starts_with ~prefix:"snakehead::stored<" f in
    let value (e : C.expr) = match e with C.Call (C.Id f, [ _; r ]) when is_stored f -> r | e -> e in
    let made (e : C.expr) = match e with
      | C.Bin (_, C.Lined (k, a), b) when k = C.mark_int -> quiet a && quiet b
      | C.Un (_, C.Lined (k, a)) when k = C.mark_int -> quiet a
      | _ -> false in
    match x.st with
    | C.ExprS (C.Bin (("+=" | "-=" | "*="), p, C.Lined (k, r))) when k = C.mark_int && place p && quiet r -> Some p
    | C.ExprS (C.Bin ("=", p, C.Call (C.Id f, [ _; r ]))) when is_stored f && place p && made r -> Some p
    (* a program with threads (Lexpr.stores): the place read again as any other is *)
    | C.ExprS (C.Call (C.Id "snakehead::store", ([ p; r ] | [ _; p; r ]))) when place p && made (value r) -> Some (C.Call (C.Id "snakehead::load", [ p ]))
    | C.ExprS (C.Call (C.Id "snakehead::store_own", [ p; r ])) when place p && made r -> Some p
    | C.ExprS (C.Bin ("=", p, r)) when place p && made r -> Some p
    | C.Decl ("snakehead::Int", n, C.Eq r) when made r -> Some (C.Id n)
    | _ -> None in
  let branches = ref 0 in
  let sunk (x : C.stmt) =
    if not (stmt_allocates x) then Some [ x ]
    else match (match x.src with Some id when Hashtbl.mem makes id -> None | _ -> one_int x), x.st with
      | Some p, _ -> Some [ x; safe_point_big p ]
      | None, C.If (c, a, d) when not (allocates_any c) && not (match x.src with Some id -> Hashtbl.mem makes id | None -> false) && !branches = 0 ->
        incr branches;
        let branch b = if List.exists stmt_allocates b then step_safe_points b else b in
        Some [ { x with C.st = C.If (c, branch a, branch d) } ]
      | _ -> None in
  let out = List.map sunk xs in
  if List.mem None out then safe_point () :: xs else List.concat_map Option.get out

let rec with_safe_points ?(in_loop = false) (xs : C.stmt list) : C.stmt list =
  fst (safe_points ~in_loop ~linear:true ~passed:false xs)

and safe_points ~in_loop ~linear ~passed (xs : C.stmt list) : C.stmt list * bool =
  (* Every step that allocates, not only a block of a range() loop's: a step may make a value of any
     size, by an operator too (xs * n, s + t, a big int's), so that nothing else bounds the bytes
     allocated between two safe points (tests/memory_test.py). [head]: what the loop evaluates
     itself each step. *)
  let body ?(head = []) a =
    let a = with_safe_points ~in_loop:true a in
    if List.exists allocates_any head then safe_point () :: a
    else if List.exists stmt_allocates a then step_safe_points a
    else a in
  let passed = ref (passed && linear) in
  let one (x : C.stmt) =
    let before = !passed in
    let sub a = fst (safe_points ~in_loop ~linear ~passed:before a) in
    let after = ref before in
    let x = { x with C.st = (match x.C.st with
        | C.If (c, a, d) ->
          let a', pa = safe_points ~in_loop ~linear ~passed:before a in
          let d', pd = safe_points ~in_loop ~linear ~passed:before d in
          after := (pa || leaves a) && (pd || leaves d);
          C.If (c, a', d')
        | C.While (c, a) -> C.While (c, body ~head:[ c ] a)
        | C.For (h, a) -> C.For (h, body ~head:[ h.fcond; h.fstep ] a)
        | C.ForEach (t, n, r, a) -> C.ForEach (t, n, r, body a)
        | C.Block a ->
          let a, p = safe_points ~in_loop ~linear ~passed:before a in
          after := p; C.Block a
        | C.Switch (c, a) -> C.Switch (c, fst (safe_points ~in_loop ~linear:false ~passed:false a))
        | C.TryGuard (a, hs, o, fin) ->
          C.TryGuard (sub a, List.map (fun (t, v, h) -> (t, v, sub h)) hs, Option.map sub o, Option.map sub fin)
        | C.WithGuard (m, t, v, a, c, l) -> C.WithGuard (m, t, v, sub a, sub c, l)
        | st -> st) } in
    passed := linear && !after;
    let own = own_exprs x in
    let wanted = List.exists bulk own || (List.exists collects own && not !passed) in
    if (not in_loop) && (not (leaves [ x ])) && wanted then (passed := linear; [ x; safe_point () ]) else [ x ] in
  let out = List.concat_map (fun x -> List.concat_map one (hoist x)) xs in
  (after_tests out, !passed)

(* a safe point after the tests that follow its call (SNK_CHECK, SNK_REQUIRE): an exception the
   call left pending goes first *)
and after_tests = function
  | ({ C.st = C.ExprS (C.Call (C.Id f, [])); _ } as p) :: (({ C.st = C.Test (C.TCheck _ | C.TRequire _ | C.TMissed _ | C.TPass) | C.Check _; _ } as t) :: rest)
    when f = safe_point_fn -> t :: after_tests (p :: rest)
  | x :: rest -> x :: after_tests rest
  | [] -> []

(* A function under which collections run only at safe points of its own (it calls nothing that
   reaches one, and a try's or a with's body is not in it) has no frame: each safe point is given
   the references live across it, safe_point_with(xs, ys), and puts them into a frame only where it
   takes a step. On the way round a loop nothing is stored, and the locals stay in registers.
   [slotted]: the locals that need a slot (needed), by name; [kept]: those among them that count as used to
   the end of their scope (a bound range, a local something refers to, `this`). None where the body
   does not qualify. *)
exception Framed
let safe_point_with_fn = "snakehead::shadow::safe_point_with"
let safe_point_big_with_fn = "snakehead::shadow::safe_point_big_with"
type scope = { mutable names : string list; mutable rest : C.stmt list; around : C.stmt option (* the loop whose body it is *) }

(* Functions of the runtime that may take any room but run no code of the program's or a host's (read one by one:
   any.hpp, builtins.hpp, int.hpp, str.hpp), so that no collection runs in them *)
let runs_nothing = [ "snakehead::RangeLoop"; "snakehead::str"; "std::get_if"; "snakehead::format_int"; "snakehead::int_text";
                     "snakehead::exception_with"; "snakehead::box"; "snakehead::unreachable"; "snakehead::parse_int"; "snakehead::ipow" ]

let without_frame ~slotted ~kept ~pointer ~in_place ~(params : string list) (body : C.stmt list) : C.stmt list option =
  let safe (x : C.stmt) = match x.st with
    | C.ExprS (C.Call (C.Id f, xs)) when f = safe_point_fn || f = safe_point_big_fn -> not (List.exists collects xs)
    | _ -> false in
  let collects = calls_but (fun g ->
      reach_of g = Quiet
      || (match g with
          | C.Id f -> List.mem (bare f) runs_nothing
          | C.Dot (C.Id v, "next") -> in_place v
          | C.Lined (_, C.Lined (k, _)) -> k = C.mark_copies
          | _ -> false)) in
  let live scopes =
    (* from the innermost scope out: what follows in each, and the loops entered since the name's declaration *)
    let rec go later acc = function
      | [] -> acc
      | s :: out ->
        let used v = kept v || List.exists (List.exists (stmt_uses v)) (s.rest :: later) in
        let acc = List.filter used (List.rev s.names) @ acc in
        go ((match s.around with Some l -> [ l ] | None -> []) :: s.rest :: later) acc out in
    go [] [] scopes in
  let rec block ?around ?(names = []) scopes (xs : C.stmt list) =
    let s = { names = []; rest = []; around } in
    let scopes = s :: scopes in
    let declare v =
      if List.exists (fun s -> List.mem v s.names) scopes then raise Framed;
      s.names <- v :: s.names in
    List.iter declare names;
    let rec go = function
      | [] -> []
      | (x : C.stmt) :: rest ->
        s.rest <- rest;
        let x' = one scopes x in
        (match x.st with C.Decl (_, v, _) when slotted v -> declare v | _ -> ());
        x' :: go rest in
    go xs
  and one scopes (x : C.stmt) =
    if safe x then
      match live scopes, x.st with
      | [], _ when not (Lazy.force checked) -> x
      | vs, C.ExprS (C.Call (C.Id f, xs)) ->
        let f = if f = safe_point_fn then safe_point_with_fn else safe_point_big_with_fn in
        { x with st = C.ExprS (C.Call (C.Id f, xs @ List.map (fun v -> C.Id v) vs)) }
      | _ -> x
    else if List.exists collects (own_exprs x) then raise Framed
    else
      let sub = block scopes and loop ?names = block ~around:x ?names scopes in
      { x with st = (match x.st with
          (* (what a for walks, itself and not the place it was read from, which its body may bind again) *)
          | C.Decl ("auto&&", v, (C.Eq _ as i)) when is_held v -> C.Decl ("auto", v, i)
          (* what no value was given yet is null until it has one *)
          | C.Decl (t, v, C.NoInit) when slotted v && pointer t -> C.Decl (t, v, C.Eq (C.Id "nullptr"))
          | C.Decl (t, v, C.NoInit) when slotted v && bare_name t -> C.Decl (t, v, C.Brace [])
          | C.Decl (t, v, C.NoInit) when slotted v && maybe_pointer t -> C.Decl (t, v, Cnames.unset_value t)
          | C.If (c, a, d) -> C.If (c, sub a, sub d)
          | C.Check (c, s) -> C.Check (c, one scopes s)
          | C.While (c, a) -> C.While (c, loop a)
          | C.For (h, a) -> C.For (h, loop a)
          | C.ForEach (t, v, r, a) -> C.ForEach (t, v, r, loop ~names:(if slotted v then [ v ] else []) a)
          | C.Block a -> C.Block (sub a)
          | C.TryGuard _ | C.WithGuard _ | C.Switch _ | C.Case _ -> raise Framed
          | st -> st) } in
  match block ~names:params [] body with
  | body -> Some body
  | exception Framed -> None

(* [params]: the parameters (and `this`) that are references, by C++ name, with their C++
   types. [allocates]: the function may allocate (or, in a program with threads, may stop:
   Effects.may_stop_func). [enter]: it counts its depth (its
   snakehead::activation is depth_, unless [context] names the runtime context otherwise).
   [always]: names that have a slot whatever the liveness says (a generator's `this`, whose fields
   its body names without it). *)
(* SNAKEHEAD_SHADOW_STACK=check: what is said to allocate nothing, tested. Each statement that calls something and
   of which nothing is said to allocate (own_allocates, so no_room, Effects and the facts a built-in is
   registered with) is put between two readings of the count of allocations, which end the program when it moved with no
   exception pending: a raise makes its exception, which is not counted. After the frame's pass, which would take
   the readings for calls. Not in a generator's machine, whose labels may not jump over a declaration, nor what a return gives. *)
let quiet_checks (body : C.stmt list) : C.stmt list =
  let rec labels (x : C.stmt) = (match x.st with C.Case _ | C.Switch _ -> true | _ -> false) || List.exists labels (sub_stmts x) in
  if List.exists labels body then body
  else begin
    let n = ref 0 in
    let around x k =
      incr n;
      let v = Printf.sprintf "snk_quiet_%d" !n in
      let read = C.s (C.Decl ("const auto", v, C.Eq (C.Call (C.Id "snakehead::shadow::allocations", [])))) in
      let test = C.s (C.ExprS (C.Call (C.Id "snakehead::shadow::said_quiet", [ C.Id v; C.Id "__func__"; C.Id "__LINE__" ]))) in
      ignore x; read :: k test in
    let quiet (x : C.stmt) = List.exists calls (own_exprs x) && not (own_allocates x) in
    let rec go xs = List.concat_map one xs
    and one (x : C.stmt) = match x.st with
      | C.Decl (t, _, (C.Eq _ | C.Brace _)) when not (starts "static" (String.trim t)) && quiet x -> around x (fun test -> [ x; test ])
      | (C.ExprS _ | C.Test (C.TRequire _ | C.TMissed _)) when quiet x -> around x (fun test -> [ x; test ])
      | C.If (c, a, d) when quiet x -> around x (fun test -> [ { x with C.st = C.If (c, test :: go a, test :: go d) } ])
      | C.If (c, a, d) -> [ { x with C.st = C.If (c, go a, go d) } ]
      | C.While (c, a) -> [ { x with C.st = C.While (c, go a) } ]
      | C.For (h, a) -> [ { x with C.st = C.For (h, go a) } ]
      | C.ForEach (t, n, r, a) -> [ { x with C.st = C.ForEach (t, n, r, go a) } ]
      | C.Block a -> [ { x with C.st = C.Block (go a) } ]
      | C.TryGuard (a, hs, o, fin) ->
        [ { x with C.st = C.TryGuard (go a, List.map (fun (t, v, h) -> (t, v, go h)) hs, Option.map go o, Option.map go fin) } ]
      | C.WithGuard (m, t, v, a, c, l) -> [ { x with C.st = C.WithGuard (m, t, v, go a, go c, l) } ]
      | _ -> [ x ] in
    in_roots := true;
    Fun.protect ~finally:(fun () -> in_roots := false) (fun () -> go body)
  end

(* SNAKEHEAD_SHADOW_STACK=check: after a statement that no test of the pending exception follows, a test that ends the
   program where one is pending all the same (snakehead::expect_tested): what may raise was taken for an operation that
   cannot. A branch taken by such a value starts with it. (A debug build finds one at the next function's entry only.)
   In a generator's machine the GeneratorExit of close() may be pending by design (expect_tested_but_exit). What a return
   gives, and the last statement of the function, is tested by the caller. *)
let tested_checks (body : C.stmt list) : C.stmt list =
  let rec labels (x : C.stmt) = (match x.st with C.Case _ | C.Switch _ -> true | _ -> false) || List.exists labels (sub_stmts x) in
  let machine = List.exists labels body in
  begin
    let test () = C.s (C.ExprS (C.Call (C.Id (if machine then "snakehead::expect_tested_but_exit" else "snakehead::expect_tested"), [ C.Id "__func__"; C.Id "__LINE__" ]))) in
    let own f = starts "snakehead::shadow::" f || starts "SNK_" f in
    let passes (x : C.stmt) = match x.st with   (* what this pass's own statements are, between a call and its test *)
      | C.ExprS (C.Call (C.Id f, _)) -> own f
      | C.Decl (_, v, _) -> starts "snk_" v
      | C.Comment _ | C.Blank -> true
      | _ -> false in
    (* (a machine's tests are written out: if (raised()) { ... }, and a raise is a call) *)
    let rec asks = function
      | C.Call (C.Id f, _) -> f = "snakehead::raised" || starts "snakehead::raised_is" f || List.mem f [ "snakehead::after_finally"; "snakehead::exit_with" ]
      | C.Bin (_, a, b) -> asks a || asks b
      | C.Un (_, a) | C.Lined (_, a) -> asks a
      | _ -> false in
    let raises (x : C.stmt) = match x.st with C.ExprS (C.Call (C.Id ("snakehead::raise" | "snakehead::reraise" | "snakehead::tb_here"), _)) -> true | _ -> false in
    let rec tested = function
      | { C.st = C.Test _ | C.Check _; _ } :: _ -> true
      | { C.st = C.If (c, _, _) | C.While (c, _); _ } :: _ when asks c -> true
      | x :: rest when passes x -> tested rest
      | _ -> false in
    let does (x : C.stmt) = List.exists (function C.Id _ | C.Line _ -> false | _ -> true) (own_exprs x) in
    (* A machine is entered, and goes on after a yield (a case), with what throw() or close() delivers pending: from the
       next test on. *)
    let armed = ref (not machine) in
    let head () = if !armed then [ test () ] else [] in
    let fails = function x :: _ -> raises x | [] -> false in   (* (a branch where the operation it asks has failed) *)
    (* [last]: the function ends after these *)
    let rec go ?(last = false) = function
      | [] -> []
      | x :: rest when raises x -> x :: rest
      | ({ C.st = C.If (c, a, d); _ } as x) :: rest when asks c || fails (List.filter (fun x -> not (passes x)) a) ->
        armed := true;
        let d = go ~last d in
        { x with C.st = C.If (c, a, d) } :: go ~last rest
      | (x : C.stmt) :: rest ->
        (match x.st with C.Case _ -> armed := false | C.Test _ | C.Check _ -> armed := true | _ -> ());
        let ends = last && List.for_all passes rest in
        let after = if !armed && (match x.st with C.Decl _ | C.ExprS _ -> true | _ -> false) && does x && not (passes x) && not ends && not (tested rest) then [ test () ] else [] in
        let x = one ~last:ends x in
        x :: after @ go ~last rest
    and one ~last (x : C.stmt) =
      let st = match x.st with
        | C.If (c, a, d) -> C.If (c, head () @ go ~last a, if d = [] then [] else head () @ go ~last d)
        | C.While (c, a) -> C.While (c, head () @ go a)
        | C.For (h, a) -> C.For (h, head () @ go a)
        | C.ForEach (t, n, r, a) -> C.ForEach (t, n, r, head () @ go a)
        | C.Block a -> C.Block (go a)
        | C.Switch (e, a) -> C.Switch (e, go a)
        | C.TryGuard (a, hs, o, fin) -> C.TryGuard (go a, List.map (fun (t, v, h) -> (t, v, go h)) hs, Option.map go o, Option.map go fin)
        | C.WithGuard (m, t, v, a, c, l) -> C.WithGuard (m, t, v, go a, go c, l)
        | st -> st in
      { x with C.st } in
    go ~last:true body
  end

(* [key]: the function, where its callers may be relied on, and [places]: its parameters' places in the callers' marks;
   [assigned]: those the program assigns *)
let rec frame ?context ?always ?owned ?recursive ?key ?places ?assigned ~allocates ~enter ~params body =
  let out = frame_ ?context ?always ?owned ?recursive ?key ?places ?assigned ~allocates ~enter ~params body in
  if Lazy.force checked then tested_checks (quiet_checks out) else out
and frame_ ?(context = "") ?(always = []) ?(owned = []) ?(recursive = false) ?key ?(places = []) ?(assigned = []) ~allocates ~enter ~(params : (string * string) list) (body : C.stmt list) : C.stmt list =
  let m = Lazy.force mode in
  on_cycle := recursive;
  if m = Off then unmarked body
  else if m <> All && not allocates then no_step (unmarked body)
  else begin
    (* Safe points only where the function counts its depth: every call of such a function may
       raise RecursionError, so the lowering makes each its own statement, tested after it, and
       no temporary of the caller's lives only in a C++ expression across it (Lexpr). A function
       of stdlib/ that counts nothing may be called inside an expression, beside such a
       temporary; it has no safe point of its own, and what it calls of the program's code is a
       call that may raise, hoisted in its body as in any other. *)
    let body = if allocates && enter then with_safe_points body else if List.exists stmt_collects body then hoist_all body else body in
    if m = Live && not (List.exists stmt_collects body) then no_step (unmarked body)  (* no collection runs under it *)
    else
    (* each slot: its index in order of first sight, and its C++ type *)
    let slots : (string, int * string) Hashtbl.t = Hashtbl.create 16 and n = ref 0 in
    let stacks = Hashtbl.create 4 in
    (* the locals that may hold an object whose finalizer is seen: kept until the function returns
       ([owned], kept_vars) *)
    let kept_whole : (string, unit) Hashtbl.t = Hashtbl.create 4 in
    let slot name t =
      let t = if is_held name && starts "auto" t then "snakehead::shadow::ErasedWide" else slot_type t in
      match Hashtbl.find_opt slots name with
      | Some (k, t') -> if t' <> t then Hashtbl.replace slots name (k, "snakehead::shadow::Erased")
      | None -> Hashtbl.replace slots name (!n, t); incr n in
    List.iter (fun (p, t) -> slot p t) params;
    (* the slot of each with's `as` value, by the statement itself: the walks below need not
       come to every one, nor in one order *)
    let as_keys : (C.stmt * string) list ref = ref [] in
    (* the declared locals first, so that an assignment finds its slot *)
    let rec decls (xs : C.stmt list) =
      List.iter (fun (x : C.stmt) ->
          match x.st with
          (* a structured binding (auto [a, b] = ...) is left out *)
          | C.Decl (t, name, _) when not (scalar t) && name <> "" && name.[0] <> '[' ->
            slot name t;
            if is_stack t then Hashtbl.replace stacks name ()
          | C.ForEach (t, name, _, a) -> if not (scalar t) && name <> "" && name.[0] <> '[' then slot name t; decls a
          | C.If (_, a, d) -> decls a; decls d
          | C.Check (_, s) -> decls [ s ]
          | C.While (_, a) | C.For (_, a) | C.Block a | C.Switch (_, a) -> decls a
          | C.TryGuard (a, hs, o, fin) ->
            decls a; List.iter (fun (_, _, h) -> decls h) hs; Option.iter decls o; Option.iter decls fin
          | C.WithGuard (_, t, v, a, c, _) ->
            (match v with
             | Some _ when not (scalar t) ->
               let k = Printf.sprintf "%s%d" as_prefix (List.length !as_keys) in
               as_keys := (x, k) :: !as_keys; slot k t
             | _ -> ());
            decls a; decls c
          | _ -> ()) xs in
    decls body;
    (* the arguments that a callee relies on: a local is kept by its slot, and a parameter lent to this function by its caller; anything
       else (a field, an element, a new value) gets a slot for the call *)
    let would = ref [] in
    let given = ref [] in   (* (the locals among the arguments) *)
    let body = if not !lending then body else begin
        let hidden = Hashtbl.create 4 in
        let ids = Hashtbl.create 4 in   (* (the C++ type, and which of its slots: one for each argument of a statement) *)
        let count = Hashtbl.create 4 in
        let rec bare (e : C.expr) = match e with C.Lined (_, e) -> bare e | e -> e in
        let constant (e : C.expr) = match e with
          | C.Id ("nullptr" | "snakehead::none") -> true
          | C.Id s -> s <> "" && (match s.[0] with '0' .. '9' | '"' | '-' -> true | _ -> false)
          | C.Call (C.Id "snakehead::Int", ([] | [ C.Id _ ] as xs)) -> List.for_all (function C.Id s -> s <> "" && (match s.[0] with '0' .. '9' | '-' -> true | _ -> false) | _ -> false) xs
          | _ -> false in
        let one k a = match lender k with
          | None -> None
          | Some l when not (!recording || relies l) -> Some a
          | Some l ->
            match bare a with
            | C.Id _ when l.on_this ->
              if not (Hashtbl.mem slots "this") then failwith ("caller roots: a call on `this` where no slot can be: " ^ l.callee);
              if !recording then given := ("this", (l.callee, 0)) :: !given;
              None
            | C.Id s when Hashtbl.mem slots s && not (Hashtbl.mem hidden s) ->
              if !recording then given := (s, (l.callee, l.place)) :: !given;
              None
            | e when constant e -> Some a
            | _ ->
              would := (l.callee, l.place) :: !would;
              if !recording then None
              else begin
                let i = Option.value (Hashtbl.find_opt count l.ctype) ~default:0 in
                Hashtbl.replace count l.ctype (i + 1);
                let id = match Hashtbl.find_opt ids (l.ctype, i) with
                  | Some id -> id
                  | None ->
                    let id = Hashtbl.length arg_names in
                    let name = Printf.sprintf "%s%d" arg_prefix (Hashtbl.length ids + 1) in
                    Hashtbl.replace arg_names (- arg_base - id) (name, l);
                    Hashtbl.replace ids (l.ctype, i) (- arg_base - id);
                    slot name l.ctype;
                    - arg_base - id in
                Some (C.Lined (id, a))
              end in
        (* statement by statement, as the names that an except clause or a with binds are its own *)
        let rec go xs = List.map st xs
        and own (x : C.stmt) =
          Hashtbl.reset count;
          match x.st with
          | C.If (c, _, _) -> (match (List.hd (map_exprs one [ C.s (C.ExprS c) ])).C.st with C.ExprS c -> c | _ -> c)
          | C.While (c, _) | C.Switch (c, _) | C.Check (c, _) | C.ForEach (_, _, c, _) | C.WithGuard (c, _, _, _, _, _) ->
            (match (List.hd (map_exprs one [ C.s (C.ExprS c) ])).C.st with C.ExprS c -> c | _ -> c)
          | _ -> C.Id ""
        and hiding v f = match v with
          | None -> f ()
          | Some v -> Hashtbl.add hidden v (); let r = f () in Hashtbl.remove hidden v; r
        and st (x : C.stmt) : C.stmt =
          match x.st with
          | C.If (_, a, d) -> let c = own x in { x with st = C.If (c, go a, go d) }
          | C.While (_, a) -> let c = own x in { x with st = C.While (c, go a) }
          | C.Switch (_, a) -> let c = own x in { x with st = C.Switch (c, go a) }
          | C.Check (_, s) -> let c = own x in { x with st = C.Check (c, st s) }
          | C.ForEach (t, n, _, a) -> let c = own x in { x with st = C.ForEach (t, n, c, go a) }
          | C.WithGuard (_, t, v, a, c, l) -> let m = own x in
            let y = { x with C.st = C.WithGuard (m, t, v, hiding v (fun () -> go a), go c, l) } in
            as_keys := List.map (fun (z, k) -> ((if z == x then y else z), k)) !as_keys;   (* (found by the statement itself) *)
            y
          | C.Block a -> { x with st = C.Block (go a) }
          | C.TryGuard (a, hs, o, fin) ->
            { x with st = C.TryGuard (go a, List.map (fun (t, v, h) -> (t, v, hiding v (fun () -> go h))) hs, Option.map go o, Option.map go fin) }
          | C.For (h, a) ->
            Hashtbl.reset count;
            (match (List.hd (map_exprs one [ { x with st = C.For (h, []) } ])).C.st with
             | C.For (h, _) -> { x with st = C.For (h, go a) }
             | _ -> x)
          | _ -> Hashtbl.reset count; List.hd (map_exprs one [ x ]) in
        go body
      end in
    (* the parameters lent: no slot of this function's, whatever it needs *)
    let written_here = Hashtbl.create 4 in
    if !lending then begin
      List.iter (fun p -> Hashtbl.replace written_here p ()) assigned;
      let note p = Hashtbl.replace written_here p () in
      let rec go (e : C.expr) = match e with
        | C.Bin (op, l, r) when assigns op -> (match l with C.Id n -> note n | l -> go l); go r
        | C.Un (("&" | "++" | "--"), C.Id n) | C.Post (_, C.Id n) -> note n
        | C.Call (g, xs) ->
          (match g with
           | C.Id f when Hashtbl.mem result_last (bare f) || Hashtbl.mem writes_args (bare f) || f = "snakehead::drop" || reads_item f ->
             List.iter (function C.Id n -> note n | _ -> ()) xs
           | C.Dot (_, ("item" | "item_asked" | "item_proven" | "found" | "next")) | C.Arrow _ -> List.iter (function C.Id n -> note n | _ -> ()) xs
           | _ -> ());
          go g; List.iter go xs
        | C.Bin (_, a, b) | C.Index (a, b) -> go a; go b
        | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> go a
        | C.Cond (a, b, c) -> go a; go b; go c
        | C.Braced (_, xs) -> List.iter go xs
        | C.Id _ | C.Line _ | C.Rows _ -> () in
      let rec all (xs : C.stmt list) = List.iter (fun x -> List.iter go (own_exprs x); all (sub_stmts x)) xs in
      all body
    end;
    let place p = match key with
      | Some _ when context = "" && List.mem_assoc p params && not (Hashtbl.mem written_here p) -> List.assoc_opt p places
      | _ -> None in
    let lent p = !lending && not !recording && (match key, place p with Some k, Some i -> Hashtbl.mem relied (k, i) | _ -> false) in
    (* (SNAKEHEAD_SHADOW_STACK=check: each parameter lent is looked for in the callers' slots) *)
    let expect_lent body =
      if not (Lazy.force checked) then body
      else List.filter_map (fun (p, _) -> if lent p then Some (C.s (C.ExprS (C.Call (C.Id "snakehead::shadow::expect_lent", [ C.Id p; C.Id "__func__"; C.Id ("\"" ^ p ^ "\"") ])))) else None) params @ body in
    let passes = ref [] in
    let passing v (l : lender) = passes := (v, (l.callee, l.place)) :: !passes in
    let slots, n =
      if m <> Live then (slots, !n)
      else begin
        (* a program with cdata (snakehead.ffi): every local that may hold a reference keeps it
           until its function returns, as CPython's locals do. C memory may hold a pointer into
           memory that a local alone keeps (s.name = name), which no trace sees *)
        let all = Semantic.Ffi.program_uses () in
        List.iter (fun k -> if Hashtbl.mem slots k then Hashtbl.replace kept_whole k ()) owned;
        let keeps name _ = Hashtbl.mem kept_whole name in
        let need =
          let params = List.map fst params in
          if context <> "" then needed ~params body else live_needed ~passing ~params ~names:(Hashtbl.mem slots) body in
        let kept = Hashtbl.create 16 and n' = ref 0 in
        let names = Hashtbl.fold (fun name (k, t) acc -> (k, name, t) :: acc) slots [] |> List.sort compare in
        List.iter (fun (_, name, t) ->
            (* a bound value: what the names bound to its parts read, or the range a loop runs over *)
            if not (lent name) && (all || keeps name t || Hashtbl.mem need name || Hashtbl.mem stacks name || is_held name || is_as name || is_arg name || List.mem name always) then (Hashtbl.replace kept name (!n', t); incr n')) names;
        (kept, !n')
      end in
    if !recording then begin
      List.iter (fun g -> sites := (g, None) :: !sites) !would;
      List.iter (fun (v, g) -> if not (Hashtbl.mem slots v) then
                    sites := (g, match key, place v with Some k, Some i -> Some (k, i) | _ -> None) :: !sites) !given
    end;
    (* what the function says of itself, in the first lowering *)
    let say ~framed = match key with
      | Some key when !recording && context = "" ->
        let mine = Hashtbl.fold (fun name _ acc -> name :: acc) slots [] in
        let needs = List.filter_map place mine in
        let other = List.exists (fun v -> place v = None) mine in
        if framed then
          note_facts { key; needs; framed = other;
                       passes = List.filter_map (fun (v, g) -> Option.map (fun i -> (i, g)) (place v)) !passes;
                       would = !would @ List.filter_map (fun (v, g) -> if place v = None then Some g else None) !passes }
      | _ -> () in
    let params = List.filter (fun (p, _) -> Hashtbl.mem slots p) params in
    if n = 0 then (say ~framed:true; expect_lent (unmarked ~seen:true body))
    else begin
      (* the names an except clause's or a with's lambda binds: inside it, not the local *)
      let hidden : (string, unit) Hashtbl.t = Hashtbl.create 4 in
      let slotted name = Hashtbl.mem slots name && not (Hashtbl.mem hidden name) in
      let hiding v f = match v with
        | None -> f ()
        | Some v -> Hashtbl.add hidden v (); let r = f () in Hashtbl.remove hidden v; r in
      let index name = fst (Hashtbl.find slots name) in
      (* the names a structured binding binds to the parts of a held value (auto& [a, b] =
         snk_held_1): an assignment to one changes the held value, which is stored again after
         it, its slot holding a copy *)
      let bound : (string, string) Hashtbl.t = Hashtbl.create 4 in
      let binding (x : C.stmt) = match x.st with
        | C.Decl (_, n, C.Eq (C.Id v)) when n <> "" && n.[0] = '[' && is_held v ->
          String.sub n 1 (String.length n - 2) |> String.split_on_char ','
          |> List.iter (fun b -> Hashtbl.replace bound (String.trim b) v)
        | _ -> () in
      let rec bindings (xs : C.stmt list) = List.iter (fun x -> binding x; bindings (sub_stmts x)) xs in
      bindings body;
      (* A value whose method changes it in place, held in its slot by value: a range() loop's
         snakehead::RangeLoop, whose next() moves its counter (a big integer past the edge) *)
      let in_place v =
        match Hashtbl.find_opt slots v with
        | Some (_, t) -> String.length t >= 20 && String.sub t 0 20 = "snakehead::RangeLoop"
        | None -> false in
      (* The locals that one call writes: those it is given by name as out parameters (a generator's next into `out`, a
         division's result), and a RangeLoop its next() moves. The check mode has the C++ compiler refuse a call that
         would write another (ex). *)
      let written (e : C.expr) : string list =
        let named (a : C.expr) = match a with C.Id v | C.Un ("&", C.Id v) -> [ v ] | _ -> [] in
        let addressed (a : C.expr) = match a with C.Un ("&", C.Id v) -> [ v ] | _ -> [] in
        let last xs = match List.rev xs with a :: _ -> named a | [] -> [] in
        match e with
        (* an element read into the last argument *)
        | C.Call (C.Dot (_, ("item" | "item_asked" | "item_proven")), xs) -> last xs
        | C.Call (C.Dot (_, "found"), _ :: out :: _) -> named out
        | C.Call (C.Id f, xs) when reads_item f -> last xs
        | C.Call (C.Dot (_, ("code_at" | "code_unchecked" | "code" | "at_asked" | "unchecked_asked" | "size_asked" | "unshared" | "look" | "each_asked")), _)
        | C.Call (C.Id "snakehead::text_has", _) -> []
        (* (a member of a union read, by the union's address: a value class's fields are not assigned) *)
        | C.Call (C.Id f, _) when starts "std::get_if<" f -> []
        | C.Call (C.Dot (C.Id v, _), xs) when in_place v -> v :: List.concat_map named xs
        (* a generator's next, a host's method, a loop's next over a value of dynamic code *)
        | C.Call (C.Dot (_, "next"), xs) -> List.concat_map named xs
        | C.Call (C.Arrow _, xs) -> List.concat_map named xs
        | C.Call (C.Id f, xs) when Hashtbl.mem result_last (bare f) -> last xs
        | C.Call (C.Id f, xs) when Hashtbl.mem writes_args (bare f) -> List.concat_map named xs
        | C.Call (_, xs) -> List.concat_map addressed xs
        | _ -> [] in
      let rec ex (e : C.expr) : C.expr =
        match e with
        | C.Bin (op, (C.Id name as l), r) when assigns op && slotted name -> root (index name) (C.Bin (op, l, ex r))
        | C.Id _ | C.Line _ | C.Rows _ -> e
        | C.Lined (k, a) when arg_mark k ->
          let name, l = Hashtbl.find arg_names k in
          let a = ex a in
          root (index name) (if l.func then C.Call (C.Id l.ctype, [ a ]) else match a with C.Braced (None, xs) -> C.Braced (Some l.ctype, xs) | _ -> a)
        | C.Lined (k, a) when lender k <> None -> ex a
        | C.Call (g, xs) ->
          (* (the check mode: the C++ compiler refuses a call that writes an argument not among them) *)
          (* (a character's code, put into its last argument, is a small int: no root) *)
          let own = match g with C.Id f -> starts "::snk::" f || is_root_fn f | C.Lined _ | C.Dot (_, "code") -> true | _ -> false in
          let out = if Lazy.force checked && not own then written e else [] in
          C.Call (ex g, List.map (fun (a : C.expr) -> match a with
              | C.Id v when Lazy.force checked && not own && v <> "this" && slotted v && not (List.mem v out) -> C.Call (C.Id "std::as_const", [ a ])
              | _ -> ex a) xs)
        | C.Bin (op, a, b) -> C.Bin (op, ex a, ex b)
        | C.Un (op, a) -> C.Un (op, ex a)
        | C.Dot (a, f) -> C.Dot (ex a, f)
        | C.Arrow (a, f) -> C.Arrow (ex a, f)
        | C.Index (a, b) -> C.Index (ex a, ex b)
        | C.Cond (a, b, c) -> C.Cond (ex a, ex b, ex c)
        | C.Braced (t, xs) -> C.Braced (t, List.map ex xs)
        | C.Post (op, a) -> C.Post (op, ex a)
        | C.Lined (id, a) -> C.Lined (id, ex a) in
      let store name = C.s (C.ExprS (root (index name) (C.Id name))) in
      (* the locals an expression passes to a call that writes them: stored again after it *)
      let outs (e : C.expr) =
        let acc = ref [] in
        let add v = if v <> "this" && slotted v && not (List.mem v !acc) then acc := v :: !acc in
        let rec go (e : C.expr) = match e with
          | C.Call (C.Id f, xs) when is_root_fn f -> List.iter go xs
          | C.Call (g, xs) ->
            List.iter add (written e);
            (match g with C.Id _ -> () | _ -> go g);
            List.iter go xs
          | C.Bin (_, a, b) | C.Index (a, b) -> go a; go b
          | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> go a
          | C.Cond (a, b, c) -> go a; go b; go c
          | C.Braced (_, xs) -> List.iter go xs
          | C.Id _ | C.Line _ | C.Rows _ -> () in
        go e;
        List.rev !acc in
      (* the locals an expression gives back to the heap by eager freeing (snakehead::drop(old,
         now), integers.md section 7: the old value of a local, held until then by a local of
         its own): their slots are cleared after it, or a collection would trace the freed
         cell *)
      let dropped (e : C.expr) =
        let acc = ref [] in
        let rec go (e : C.expr) = match e with
          | C.Call (C.Id "snakehead::drop", C.Id v :: rest) ->
            if slotted v && not (List.mem v !acc) then acc := v :: !acc; List.iter go rest
          | C.Call (g, xs) -> go g; List.iter go xs
          | C.Bin (_, a, b) | C.Index (a, b) -> go a; go b
          | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> go a
          | C.Cond (a, b, c) -> go a; go b; go c
          | C.Braced (_, xs) -> List.iter go xs
          | C.Id _ | C.Line _ | C.Rows _ -> () in
        go e;
        List.rev !acc in
      let clear name = C.s (C.ExprS (root (index name) (C.Call (C.Id "snakehead::Int", [])))) in
      let rebound (e : C.expr) =
        let acc = ref [] in
        let add b = match Hashtbl.find_opt bound b with
          | Some v when slotted v && not (List.mem v !acc) -> acc := v :: !acc
          | _ -> () in
        let rec go (e : C.expr) = match e with
          | C.Bin (op, C.Id b, r) when assigns op -> add b; go r
          (* an exclusive local's new value, its old one given back (integers.md section 7) *)
          | C.Call (C.Id "snakehead::replace", C.Id b :: rest) -> add b; List.iter go rest
          | C.Call (g, xs) ->
            go g;
            List.iter go xs;
            (* a result written into the last argument, as [outs] *)
            (match g, List.rev xs with
             | (C.Id f | C.Dot (_, f)), (C.Id b | C.Un ("&", C.Id b)) :: _ when Hashtbl.mem result_last (bare f) || reads_item f -> add b
             | _ -> ())
          | C.Bin (_, a, b) | C.Index (a, b) -> go a; go b
          | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> go a
          | C.Cond (a, b, c) -> go a; go b; go c
          | C.Braced (_, xs) -> List.iter go xs
          | C.Id _ | C.Line _ | C.Rows _ -> () in
        go e;
        List.rev !acc in
      (* (a RangeLoop refers to other ints than when it was made only past the small range) *)
      let store_again name =
        if in_place name then C.s (C.ExprS (C.Call (C.Id (Printf.sprintf "snakehead::shadow::root_moved<%d>" (index name)), [ C.Id frame_name; C.Id name ])))
        else store name in
      let restore es =
        let gone = List.concat_map dropped es |> List.sort_uniq compare in
        (List.concat_map outs es @ List.concat_map rebound es |> List.sort_uniq compare
         |> List.filter (fun v -> not (List.mem v gone)) |> List.map store_again)
        @ List.map clear gone in
      let pointer t = let t = String.trim t in String.length t > 0 && t.[String.length t - 1] = '*' in
      (* A local of a type parameter's type with no value yet: a raw pointer for some arguments,
         which its declaration would leave unset (what the stack held), and its slot takes the
         local's value at the declaration *)
      let valued (x : C.stmt) = match x.st with
        | C.Decl (t, name, C.NoInit) when slotted name && maybe_pointer t -> { x with st = C.Decl (t, name, Cnames.unset_value t) }
        | _ -> x in
      (* A slot whose local is not used again holds an object the program no longer reaches (a
         large structure, for as long as the function runs: a tree that main() built, walked and
         left), so it is cleared after the statement that last uses the local, where a
         collection may still run after it: in the rest of the block, or after the block
         ([later]: something after it, or the next iteration of the loop it is in). In "live"
         only, not in a generator's machine, whose labels enter its blocks anywhere; an int's Big
         is left (small, and most ints have none), and a name the lowering bound a reference to.
         Not in a program with cdata, whose locals keep what they hold until the function returns
         ([all] above). *)
      (* the locals a generator's step writes (snk_h_next(x)): it has its `out` in a slot from its
         start, so a pointer is null until then, not what the stack held (an object swept since) *)
      let steps = Hashtbl.create 4 in
      let rec note_steps (e : C.expr) = match e with
        | C.Call (C.Arrow (g, _), xs) -> note_steps g; List.iter (function C.Id v -> Hashtbl.replace steps v () | a -> note_steps a) xs
        | C.Call (g, xs) -> note_steps g; List.iter note_steps xs
        | C.Bin (_, a, b) | C.Index (a, b) -> note_steps a; note_steps b
        | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> note_steps a
        | C.Cond (a, b, c) -> note_steps a; note_steps b; note_steps c
        | C.Braced (_, xs) -> List.iter note_steps xs
        | C.Id _ | C.Line _ | C.Rows _ -> () in
      let rec all_steps (xs : C.stmt list) = List.iter (fun x -> List.iter note_steps (own_exprs x); all_steps (sub_stmts x)) xs in
      all_steps body;
      let clears = m = Live && context = "" && not (Semantic.Ffi.program_uses ()) in
      let referred =
        let acc = Hashtbl.create 4 in
        let rec go (xs : C.stmt list) = List.iter (fun (x : C.stmt) ->
            (match x.st with
             | C.Decl (t, _, i) when String.contains t '&' ->
               Hashtbl.iter (fun v _ -> if List.exists (uses v) (init_exprs i) then Hashtbl.replace acc v ()) slots
             | C.WithGuard (mg, _, _, _, _, _) -> Hashtbl.iter (fun v _ -> if uses v mg then Hashtbl.replace acc v ()) slots
             | _ -> ());
            go (sub_stmts x)) xs in
        if clears then go body;
        acc in
      (* (not with threads: a loop's interrupt check stops there too, and Keep joins what a safe point parts) *)
      let plain = not !Syntax.Threads.on && clears && always = [] && Hashtbl.length kept_whole = 0 && Hashtbl.length stacks = 0 in
      match (if plain then without_frame ~slotted ~pointer ~in_place ~params:(List.map fst params) body
                 ~kept:(fun v -> v = "this" || is_held v || Hashtbl.mem referred v) else None) with
      | Some body -> expect_lent (no_step (unmarked body))
      | None ->
      say ~framed:true;
      let clearable name =
        slotted name && not (Hashtbl.mem referred name) && not (Hashtbl.mem stacks name) && not (is_held name)
        && not (Hashtbl.mem kept_whole name) && not (is_as name) && not (List.mem name always) && not (in_place name)
        && snd (Hashtbl.find slots name) <> "snakehead::Int" in
      (* the statements of a block, each with the slots to clear after it; [held]: the locals
         declared before the block that end with it (the parameters, the frame's prefix) *)
      let ends ?(held = []) ~later (xs : C.stmt list) : (C.stmt * string list) list =
        if not clears then List.map (fun x -> (x, [])) xs
        else begin
          let arr = Array.of_list xs in
          let n = Array.length arr in
          let gone = Array.make n [] in
          let runs = Array.make (n + 1) later in
          for i = n - 1 downto 0 do runs.(i) <- runs.(i + 1) || stmt_collects arr.(i) done;
          let ended i name =
            let last = ref i in
            for j = i + 1 to n - 1 do if stmt_uses name arr.(j) then last := j done;
            if !last >= 0 && runs.(!last + 1) && not (leaves [ arr.(!last) ]) then gone.(!last) <- name :: gone.(!last) in
          List.iter (fun name -> if name <> "this" && clearable name then ended (-1) name) held;
          Array.iteri (fun i (x : C.stmt) -> match x.st with
              | C.Decl (_, name, _) when clearable name -> ended i name
              | _ -> ()) arr;
          if !lending then
            Array.iteri (fun i (x : C.stmt) ->
                let rec args (e : C.expr) = match e with
                  | C.Lined (k, a) -> (if arg_mark k then let v, _ = Hashtbl.find arg_names k in gone.(i) <- v :: gone.(i)); args a
                  | C.Call (g, xs) -> args g; List.iter args xs
                  | C.Bin (_, a, b) | C.Index (a, b) -> args a; args b
                  | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) -> args a
                  | C.Cond (a, b, c) -> args a; args b; args c
                  | C.Braced (_, xs) -> List.iter args xs
                  | C.Id _ | C.Line _ | C.Rows _ -> () in
                if runs.(i + 1) && not (leaves [ x ]) then List.iter args (own_exprs x)) arr;
          List.mapi (fun i x -> (x, List.sort_uniq compare gone.(i))) xs
        end in
      let rec blk ?held ~later (xs : C.stmt list) =
        let rec go = function
          | [] -> []
          | ((x : C.stmt), gone) :: rest ->
            let after = later || List.exists (fun (x, _) -> stmt_collects x) rest in
            (* (a temporary that the next statement gives its value, tested: stored after that one) *)
            let given = match (x.st, rest) with
              | C.Decl (_, name, (C.Brace [] | C.Eq (C.Call (C.Id _, []) | C.Id "nullptr") as i)), ({ C.st = C.Test (C.TRequire (ok, _) | C.TMissed (ok, _)); _ }, _) :: _ when (match i with C.Eq (C.Call (C.Id f, [])) -> is_unfilled f | _ -> true) -> slotted name && List.mem name (outs ok)
              | _ -> false in
            (* (x first: the names it binds are those the rest means) *)
            let x = match st ~later:after x with d :: _ when given -> [ d ] | x -> x in
            (* (no store of a local whose slot is emptied right after it) *)
            let x = if gone = [] then x else List.filter_map (fun (s : C.stmt) -> match s.st with
                | C.ExprS (C.Call (C.Id f, [ C.Id _; v ])) when starts root_fn f -> (
                  match v with
                  | C.Id n when List.mem n gone && slotted n -> None
                  | C.Bin (_, C.Id n, _) when List.mem n gone && slotted n -> Some { s with C.st = C.ExprS v }
                  | _ -> Some s)
                | _ -> Some s) x in
            x @ List.map (fun v -> C.s (C.ExprS (unroot (index v)))) gone @ go rest in
        go (ends ?held ~later xs)
      and one (x : C.stmt) = match st ~later:true x with [ y ] -> y | ys -> { x with st = C.Block ys }
      and st ~later (x : C.stmt) : C.stmt list =
        let loop = blk ~later:true and blk = blk ~later in
        let x = valued x in
        let init = function C.NoInit -> C.NoInit | C.Eq e -> C.Eq (ex e) | C.Brace es -> C.Brace (List.map ex es) in
        (* (of two copies of a body, a range loop's two, each binds the names to its own) *)
        binding x;
        match x.st with
        | C.Decl (t, name, C.NoInit) when pointer t && Hashtbl.mem steps name ->
          [ { x with st = C.Decl (t, name, C.Eq (C.Id "nullptr")) } ]
        | C.Decl (t, name, i) ->
          let d = { x with st = C.Decl (t, name, init i) } in
          (* an object's storage is a slot from its declaration, made or not *)
          (* a local declared with no initialiser is default-constructed (a new list), except a
             raw pointer, which holds nothing yet: its slot stays null *)
          let after = List.filter (fun v -> v <> name) (List.concat_map outs (init_exprs i)) |> List.map store in
          if slotted name && (i <> C.NoInit || is_stack t || not (pointer t)) then d :: store name :: after else d :: after
        | C.ExprS e -> { x with st = C.ExprS (ex e) } :: restore [ e ]
        | C.Return e -> [ { x with st = C.Return (Option.map ex e) } ]
        | C.If (c, a, d) -> let r = restore [ c ] in
          let a' = blk a in
          let d' = blk d in
          (* (where the branch leaves, what the condition wrote is stored after the if and not in an else of its own) *)
          if r <> [] && d = [] && leaves a then { x with st = C.If (ex c, r @ a', []) } :: r
          else [ { x with st = C.If (ex c, r @ a', r @ d') } ]
        | C.Check (c, s) -> { x with st = C.Check (ex c, one s) } :: restore [ c ]
        | C.Test (C.TRequire (ok, l)) -> { x with st = C.Test (C.TRequire (ex ok, l)) } :: restore [ ok ]
        | C.Test (C.TMissed (ok, f)) -> { x with st = C.Test (C.TMissed (ex ok, f)) } :: restore [ ok ]
        | C.While (c, a) -> let r = restore [ c ] in { x with st = C.While (ex c, r @ loop a) } :: r
        (* what its condition and step write (the variable a RangeLoop's next() gives, the
           loop itself): stored first in the body, before its safe points *)
        | C.For (h, a) -> [ { x with st = C.For (h, restore [ h.fcond; h.fstep ] @ loop a) } ]
        | C.ForEach (t, name, r, a) ->
          let a = loop a in
          [ { x with st = C.ForEach (t, name, ex r, if slotted name then store name :: a else a) } ]
        | C.Block a -> [ { x with st = C.Block (blk a) } ]
        | C.Switch (c, a) -> [ { x with st = C.Switch (ex c, blk a) } ]
        | C.TryGuard (a, hs, o, fin) ->
          let a = blk a in
          let hs = List.map (fun (t, v, h) -> (t, v, hiding v (fun () -> blk h))) hs in
          let o = Option.map blk o in
          let fin = Option.map blk fin in
          [ { x with st = C.TryGuard (a, hs, o, fin) } ]
        | C.WithGuard (mg, t, v, a, c, l) ->
          (* the `as` value, stored first in the body *)
          let k = Option.value (List.assq_opt x !as_keys) ~default:"" in
          let first = match v with
            | Some v when Hashtbl.mem slots k -> [ C.s (C.ExprS (root (index k) (C.Id v))) ]
            | _ -> [] in
          let a = hiding v (fun () -> first @ blk a) in
          let c = blk c in
          [ { x with st = C.WithGuard (ex mg, t, v, a, c, l) } ]
        | _ -> [ x ] in
      let types = Hashtbl.fold (fun _ (k, t) acc -> (k, t) :: acc) slots [] |> List.sort compare |> List.map snd in
      let decl =
        C.s (C.ExprS (C.Call (C.Id "SNK_ROOTS", C.Id (if context <> "" then context else if enter then "depth_.context()" else "snakehead::ctx()") :: List.map (fun t -> C.Id t) types))) in
      let head = decl :: List.map (fun (p, _) -> store p) params in
      if m <> Live then head @ blk ~later:false body
      else begin
        (* "live": the frame is pushed before the first statement of the body in which a
           collection may run, so that a path that returns before it (a leaf) pushes none; the
           locals declared by then are stored as it is pushed. An object's storage, and a pointer
           declared with no value, whose slot must stay null until it has one, end that prefix. *)
        let rec split before = function
          | (x : C.stmt) :: rest
            when not (stmt_collects x)
              && (match x.st with
                  | C.Decl (t, name, i) -> not (slotted name && (is_stack t || (i = C.NoInit && pointer t)))
                  | _ -> true) -> split (x :: before) rest
          | rest -> (List.rev before, rest) in
        let before, rest = split [] body in
        let held = List.filter_map (fun (x : C.stmt) -> match x.st with
            | C.Decl (_, name, _) when slotted name -> Some name
            | _ -> None) before in
        List.map valued before @ head @ List.map store held @ blk ~held:(List.map fst params @ held) ~later:false rest
        |> unmarked ~seen:true |> expect_lent
      end
    end
  end
