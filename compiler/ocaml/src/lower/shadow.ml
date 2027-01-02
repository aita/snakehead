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
     a safe point of the function's own given the references that have no slot and are used after it
     (points_given), so that no frame is made for it alone; a frame in each branch that needs one,
     with the slots of that branch (place, in frame_); and no store that no collection sees (unobserved);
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

(* The collector that moves the young (gc = "generational"; docs/design/moving_young.md): -DSNAKEHEAD_GC_GENERATIONAL among the C++ flags. What C++
   holds across a safe point is in a slot though something else keeps it alive, as what no root refers to may move. *)
let moving = lazy (List.mem "-DSNAKEHEAD_GC_GENERATIONAL" (String.split_on_char ' ' (Option.value (Sys.getenv_opt "SNAKEHEAD_CLANG_FLAGS") ~default:"")))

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
let is_unfilled f = starts "snakehead::unfilled<" f   (* (a temporary that holds nothing yet: Lexpr_values.unfilled) *)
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
   int's constant (Lexpr_values.big_literal, int_constant), which reads the program's data. *)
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

(* The atomic reads and stores of a program with threads (Lexpr_values.loaded, Lexpr_values.stores): no call, as
   no collection runs in one. *)
let is_access f =
  match f with
  | "snakehead::load" | "snakehead::load_global" | "snakehead::load_own_global" | "snakehead::store" | "snakehead::store_own" | "snakehead::store_global" | "snakehead::store_set_field"
  | "snakehead::still_object" | "snakehead::set_field" | "snakehead::get_field" | "snakehead::get_field_d" -> Syntax.Threads.atomic_fields ()
  | _ -> false

(* What a call may do, by its target:

   - [Quiet]: it reaches no safe point, and allocates at most an object of a fixed size, an int or
     the room of a container that grows;
   - [Room]: it reaches no safe point either, and may allocate any amount (a text, a list's copy);
   - [Steps]: a function of the program's in which a collection may run;
   - [Bulk]: any other: the runtime may allocate any amount, a host or a function value may do
     anything.

   A collection runs only at a safe point, never at an allocation, so nothing need be kept
   across a call of the first two. The runtime's are listed, none guessed: each runs no code of
   the program's and calls no host. *)
type reach = Quiet | Room | Steps | Bulk

let quiet_calls = Hashtbl.create 64
let () = List.iter (fun f -> Hashtbl.replace quiet_calls ("snakehead::" ^ f) ())
    [ "bytes_literal"; "unreachable"; "reversed_list"; "with_cause"; "any_is_bool"; "any_is_int"; "chr"; "threading::unclaim";
      "len"; "Octets"; "within"; "small"; "abs"; "div"; "truediv"; "to_float"; "raised"; "raised_is"; "stored"; "quick_store"; "stored_global"; "stored_own_global"; "stored_new"; "shaded"; "set_field"; "get_field"; "get_field_d";
      "field_is_set"; "field_set_ok"; "field_readable_ok"; "field_is_readable"; "stamp_field"; "holds_member"; "holds_value"; "some_of"; "none_of"; "value_of"; "not_none"; "not_none_attr_ok";
      "narrowed_ok"; "narrowed_cast"; "same_object"; "py_lt"; "py_le"; "py_gt"; "py_ge"; "reflected_first"; "decline"; "undeclined"; "put_aside"; "put_back"; "is"; "type_of"; "ord"; "ord_code"; "range_block_end"; "range_block_steps"; "range_step"; "range_bounds";
      "structs::read_uint"; "structs::read_int"; "structs::read_bool"; "structs::read_float"; "structs::write_int";
      "floordiv64"; "mod64"; "lshift64"; "rshift64"; "pow64"; "abs64"; "counted"; "counted_to"; "own::low_bits"; "drop"; "hash_int"; "hash_float"; "line_arg";
      "min_of<double>"; "max_of<double>"; "min_of<snakehead::Int>"; "max_of<snakehead::Int>";
      "quick_int"; "quick_add"; "quick_sub"; "quick_mul"; "quick_items"; "quick_row"; "quick_ints"; "quick_int_item"; "quick_inside"; "quick_room";
      "math::sqrt"; "math::sin"; "math::cos"; "math::tan"; "math::atan2"; "math::fabs"; "math::isnan"; "math::isinf"; "math::pow"; "math::hypot"; "math::exp";
      "fixed_add"; "fixed_sub"; "fixed_mul"; "fixed_and"; "fixed_or"; "fixed_xor"; "fixed_neg"; "fixed_lshift"; "fixed_rshift"; "fixed_floordiv"; "fixed_mod";
      "init"; "init_fresh"; "Int"; "Int::from_u64"; "add64"; "sub64"; "mul64"; "Wide"; "mod"; "floordiv"; "lshift"; "rshift"; "lshift_masked"; "abs_int"; "to_int"; "int_bit_length"; "replace" ]
(* Those of them, and of the methods, that allocate nothing, whatever their arguments; an exception one raises
   (div, mod64) ends the loop, or a try in the step has it, which counts as allocating. A dict's [set], which may
   run a key's __hash__ and makes the table anew, is Effects' to say (stmt_makes) *)
let no_room = Hashtbl.create 64
let () = List.iter (fun f -> Hashtbl.replace no_room ("snakehead::" ^ f) ())
    [ "bytes_literal"; "unreachable"; "any_is_bool"; "any_is_int"; "threading::unclaim";
      "len"; "Octets"; "within"; "small"; "div"; "to_float"; "raised"; "raised_is"; "stored"; "quick_store"; "stored_global"; "stored_own_global"; "stored_new"; "shaded"; "set_field"; "get_field"; "get_field_d";
      "field_is_set"; "field_set_ok"; "field_readable_ok"; "field_is_readable"; "holds_member"; "holds_value"; "some_of"; "none_of"; "value_of"; "not_none"; "not_none_attr_ok";
      "narrowed_ok"; "narrowed_cast"; "same_object"; "py_lt"; "py_le"; "py_gt"; "py_ge"; "reflected_first"; "decline"; "undeclined"; "put_aside"; "put_back"; "is"; "type_of"; "ord"; "ord_code"; "range_block_end"; "range_block_steps"; "range_step";
      "structs::read_bool"; "structs::read_float"; "structs::write_int"; "abs64"; "counted"; "counted_to"; "floordiv64"; "mod64"; "lshift64"; "rshift64"; "pow64"; "own::low_bits"; "min_of<double>"; "max_of<double>"; "min_of<snakehead::Int>"; "max_of<snakehead::Int>";
      "quick_int"; "quick_add"; "quick_sub"; "quick_mul"; "quick_items"; "quick_inside"; "quick_room";
      "math::sqrt"; "math::sin"; "math::cos"; "math::tan"; "math::atan2"; "math::fabs"; "math::isnan"; "math::isinf"; "math::pow"; "math::hypot"; "math::exp";
      "fixed_add"; "fixed_sub"; "fixed_mul"; "fixed_and"; "fixed_or"; "fixed_xor"; "fixed_neg"; "fixed_lshift"; "fixed_rshift"; "fixed_floordiv"; "fixed_mod" ]
(* (a union's member and a tuple's part, read where they are) *)
let () = List.iter (fun f -> Hashtbl.replace quiet_calls f (); Hashtbl.replace no_room f ()) [ "std::get_if"; "std::get" ]
(* Functions of the runtime that may take any room but run no code of the program's or a host's (read one by one:
   any.hpp, builtins.hpp, bytes.hpp, int.hpp, list.hpp, str.hpp), and wait for nothing, so that no collection runs in them;
   and methods: all of the runtime's own types, as a call of the program's has its mark (Lexpr_calls.call_mark) *)
let room_calls = Hashtbl.create 32
let () = List.iter (fun f -> Hashtbl.replace room_calls ("snakehead::" ^ f) ())
    [ "RangeLoop"; "str"; "list"; "format_int"; "int_text"; "exception_with"; "raise_assertion"; "box"; "parse_int"; "ipow";
      "encode_utf8"; "encode_ascii"; "encode_latin1"; "bytes::of_view"; "bytes::of_ints"; "own::append" ]
let room_methods = [ "make"; "slice"; "startswith"; "endswith"; "decode_latin1"; "erase_slice" ]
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
(* Whether it is on none and called only where the program names it, by no loop of the runtime (sorted()'s, of its key) *)
let once_a_call = ref false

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
      "len"; "neg"; "absolute"; "is_in"; "eq_pair"; "zip_of"; "loop_pairs"; "is_not_in"; "str_text"; "repr_text"; "plain_text"; "type_of"; "id_of"; "getattr_or"; "hasattr_of"; "setattr_value"; "whole_of"; "number_of"; "getitem"; "setitem"; "delitem"; "getslice"; "setslice"; "getattr"; "method_held"; "method_kept"; "call_kept"; "method_there"; "setattr"; "callmethod"; "callmethod_spread"; "call"; "call_spread"; "keywords_of"; "positional_of"; "index_value"; "str_to_find"; "unpacked"; "lesser"; "greater"; "exact_int"; "exact_str"; "power"; "run" ]

(* list<T>::filled(n, x): what it allocates is said by its operand's mark (mark_bulk), as for xs * n *)
let filled = "::filled"
(* list<T>::same(n, x), [x for _ in range(n)]: a loop's work, that no mark says *)
let same = "::same"
(* a list with room for the elements it is about to have (list<T>::with_room, to_fill, room_of): one allocation, of no more than there is *)
let makes_room f = String.ends_with ~suffix:"::with_room" f || String.ends_with ~suffix:"::to_fill" f || String.ends_with ~suffix:"::room_of" f

(* The function's locals that are range() loops (snakehead::RangeLoop), whose next() makes an int at most *)
let range_loops : (string, unit) Hashtbl.t = Hashtbl.create 8

let safe_point_fn = "snakehead::shadow::safe_point"
(* The one after an int operator that made a big int (snakehead::shadow::safe_point_big(x)) *)
let safe_point_big_fn = "snakehead::shadow::safe_point_big"
(* While the slots are chosen, a safe point of the function's own counts as quiet: it is given what is live across it and
   has no slot (points_given), so that only a call under which a collection may run asks for one. So does a loop's interrupt
   check, in a program with threads. (But not there the safe point of a big int, which Keep joins with what is around it.) *)
let points_quiet = ref false
let but_points f = points_quiet := true; Fun.protect ~finally:(fun () -> points_quiet := false) f

let reach_of (g : C.expr) =
  match g with
  | C.Id f when !points_quiet && (f = safe_point_fn || f = safe_point_big_fn && not !Syntax.Threads.on) -> Quiet
  | C.Lined (k, C.Lined (c, _)) when k = C.mark_bulk && c = C.mark_copies -> Room
  | C.Id f when List.mem f dyn_quiet || starts "snakehead::dyn::is_a" f || starts "snakehead::dyn::is_exactly" f || starts "snakehead::dyn::as_a<" f -> Quiet
  | C.Id f when is_dyn_operation f || starts "snakehead::dyn::attr_as<" f || starts "snakehead::dyn::object_attr<" f -> Steps
  | C.Lined (k, _) when k = C.mark_pure || (k = C.mark_quiet && not !on_cycle) -> Quiet
  | C.Lined (k, _) when k = C.mark_quiet -> Steps
  | C.Lined (k, _) when k = C.mark_int -> Quiet
  | C.Lined (k, _) when k = C.mark_enter -> Steps
  | C.Lined (k, _) when k = C.mark_steps -> Steps
  | C.Id f when Hashtbl.mem quiet_calls f || Hashtbl.mem quiet_calls (bare f) || starts "static_cast<" f || starts "snakehead::make<" f
                || starts "snakehead::unset<" f || starts "snakehead::own::" f && not (starts "snakehead::own::append" f) -> Quiet
  | C.Id f when Hashtbl.mem room_calls f || Hashtbl.mem room_calls (bare f) -> Room
  | C.Dot (C.Id v, "next") when Hashtbl.mem range_loops v -> Room
  | C.Dot (_, m) when List.mem m room_methods -> Room
  | C.Id "snakehead::init_rooted" -> Steps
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
let collects = calls_but (fun g -> match reach_of g with Quiet | Room -> true | Steps | Bulk -> false)
(* whether it calls something that may allocate any amount: not the program's functions and
   methods, which have safe points of their own or allocate a bounded amount *)
let bulk = calls_but (fun g -> match reach_of g with Quiet | Steps -> true | Room | Bulk -> false)

(* Code as text without what is in its string literals, where a word is no name (text with a raw one, or a quote as a character, stays) *)
let unquoted s =
  let n = String.length s in
  let rec odd i = i + 1 < n && ((s.[i + 1] = '"' && (s.[i] = 'R' || s.[i] = '\'')) || odd (i + 1)) in
  if not (Lazy.force moving && String.contains s '"') || odd 0 then s
  else begin
    let b = Buffer.create n in
    let rec code i = if i < n then begin Buffer.add_char b s.[i]; if s.[i] = '"' then text (i + 1) else code (i + 1) end
    and text i =
      if i < n then match s.[i] with
        | '\\' -> text (i + 2)
        | '"' -> Buffer.add_char b '"'; code (i + 1)
        | _ -> text (i + 1) in
    code 0;
    Buffer.contents b
  end

(* Whether the text [s] has the name [x] in it, as a whole word. *)
let mentions x s =
  let s = unquoted s in
  let n = String.length s and m = String.length x in
  let word c = match c with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false in
  (* (after :: it is a name of a namespace or a class: snakehead::fn<bool()> has no local fn in it) *)
  let qualified i = Lazy.force moving && i > 1 && s.[i - 1] = ':' && s.[i - 2] = ':' in
  let rec at i =
    i + m <= n
    && ((String.sub s i m = x && (i = 0 || not (word s.[i - 1] || qualified i)) && (i + m = n || not (word s.[i + m]))) || at (i + 1)) in
  m > 0 && at 0

(* The members of the class of the method being lowered (frame): the C++ writes one of the object's own as its
   name alone (`left`, `step()`), or a base's by the class (`A::step()`, super().step()), which is a use of `this` *)
let members : (string, unit) Hashtbl.t = Hashtbl.create 16
let of_this s =
  Hashtbl.length members > 0
  && (Hashtbl.mem members s
      || (match String.rindex_opt s ':' with
          | Some i when i > 1 && s.[i - 1] = ':' -> Hashtbl.mem members (String.sub s (i + 1) (String.length s - i - 1))
          | _ -> false))

(* The names a structured binding gives the parts of a value the pass bound (auto& [a, b] = snk_held_1; frame_): each
   is a mention of the value. Its parts by the value's name, and the value by a part's. *)
let parts : (string, string) Hashtbl.t = Hashtbl.create 16
let whole_of : (string, string) Hashtbl.t = Hashtbl.create 16

(* The locals of the function being lowered that hold an object of a class of the program's own, whose methods are all the program's *)
let objects : (string, unit) Hashtbl.t = Hashtbl.create 16

let rec uses x (e : C.expr) =
  match e with
  | C.Id s -> s = x || opaque s || mentions x s || (x = "this" && of_this s)  (* text with a call: maybe *)
              || List.exists (fun b -> mentions b s) (Hashtbl.find_all parts x)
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
  || (match x.st with
      | C.Test (C.TSafepoint _) -> !Syntax.Threads.on && not !points_quiet
      | C.WithGuard _ -> true   (* (its __exit__) *)
      | _ -> false)
(* A loop over tuples unpacked, whose body is [a]: does it hold each tuple in a local of its own beside the names? *)
let holds_value (a : C.stmt list) = List.exists (fun x -> stmt_collects x || stmt_allocates x) a
let rec stmt_uses v (x : C.stmt) = List.exists (uses v) (own_exprs x) || List.exists (stmt_uses v) (sub_stmts x)

(* A statement that uses [v] once, as an argument of its only call: the callee keeps its
   parameter itself, so [v] need not be kept across that call. *)
let passed_only v (x : C.stmt) =
  sub_stmts x = []
  && (let rec ncalls (e : C.expr) = match e with
      | C.Call (C.Id f, xs) when is_root_fn f || is_access f -> List.fold_left (fun n e -> n + ncalls e) 0 xs
      (* (print() that makes its arguments' texts one after the other keeps none of them itself: str.hpp) *)
      | C.Call (C.Id "snakehead::not_none", [ C.Id _ ]) -> 0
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
        (* (and one of another object of the program's) *)
        | C.Call ((C.Arrow (o, _) | C.Lined (_, C.Arrow (o, _))), _)
          when Hashtbl.mem objects v && (match o with C.Id o | C.Call (C.Id "snakehead::not_none", [ C.Id o ]) | C.Lined (_, C.Id o) -> o = v | _ -> false) ->
          true
        | C.Call (_, xs) -> List.exists (function C.Id s -> s = v | _ -> false) xs || List.exists direct xs
        | C.Bin (_, a, b) -> direct a || direct b
        | C.Un (_, a) | C.Lined (_, a) -> direct a
        | _ -> false in
      direct e) (own_exprs x)

(* Whether [v], holding a value at the start of [rest] or given one in it, may be used after a call made while it holds that value, in which a
   collection may run: what each way through the statements does, from their end back. [live]: the value may be used after them; [next]
   and [out]: after a `continue` and a `break` of the loop around. A statement of another kind that uses it is asked as a whole. *)
let itself (x : C.stmt) = match x.st with C.If (c, _, _) | C.Check (c, _) -> { x with st = C.ExprS c } | _ -> x
exception Held
let live_across v (rest : C.stmt list) =
  let depth = ref 0 in
  let rec back ~next ~out live (xs : C.stmt list) = List.fold_right (fun x live -> step ~next ~out live x) xs live
  and step ~next ~out live (x : C.stmt) : bool =
    (* its own expressions, evaluated before what follows, which uses the value where [after] *)
    let own ?(reads = fun e -> uses v e) after =
      let u = List.exists reads (own_exprs x) in
      if List.exists collects (own_exprs x) && (after || (u && not (passed_only v (itself x)))) then
        raise Held;
      after || u in
    match x.st with
    | C.Comment _ | C.Blank -> live
    | C.Break -> out
    | C.Continue -> next
    | C.Return _ -> own false
    (* (another value from here back) *)
    | C.ExprS (C.Bin ("=", C.Id n, r)) when n = v && not (opaque v) ->
      let u = uses v r in
      if collects r && u && not (passed_only v { x with st = C.ExprS r }) then raise Held;
      u
    | C.Decl _ | C.ExprS _ -> own live
    | C.Test _ when stmt_collects x -> if live || stmt_uses v x then raise Held else false
    | C.Test _ -> own live
    | C.If (_, a, b) -> let a = back ~next ~out live a and b = back ~next ~out live b in own (a || b)
    | C.Check (_, one) -> let a = step ~next ~out live one in own (a || live)
    | C.Block a -> back ~next ~out live a
    | C.While (_, a) | C.For (_, a) | C.ForEach (_, _, _, a) ->
      let u = List.exists (uses v) (own_exprs x) and calls = List.exists collects (own_exprs x) in
      incr depth;
      let rec go around =
        if calls && (around || live || u) then raise Held;
        let at_head = around || u || live in
        let first = back ~next:at_head ~out:live at_head a in
        if first && not at_head then go true else at_head in
      (* (twice for a loop, so not so exactly deep down in others) *)
      let r = go (!depth > 4 && List.exists (stmt_uses v) a) in
      decr depth; r
    | C.Switch _ | C.Case _ | C.TryGuard _ | C.WithGuard _ ->
      let u = stmt_uses v x in
      if stmt_collects x && (u || live) then raise Held;
      u || live in
  try ignore (back ~next:false ~out:false false rest); false with Held -> true

(* The locals that need a slot: each one live across a call after one of its definitions. *)
let needed ~(params : string list) (body : C.stmt list) =
  let need = Hashtbl.create 16 in
  List.iter (fun p -> if live_across p body then Hashtbl.replace need p ()) params;
  let rec block (xs : C.stmt list) =
    match xs with
    | [] -> ()
    | x :: rest ->
      (match x.st with
       | C.Decl (_, n, _) ->
         if live_across n rest then Hashtbl.replace need n ()
       | C.ForEach (_, n, _, a) -> if live_across n a then Hashtbl.replace need n ()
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

let live_needed ~(params : string list) ~(names : string -> bool) (body : C.stmt list) =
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
        keep (Names.filter (fun v -> not (passed_only v x)) r)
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
      if collects r then (keep held; keep (Names.filter (fun v -> not (passed_only v x)) u));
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
let safe_point () = C.s (C.ExprS (C.Call (C.Id safe_point_fn, [])))

let safe_point_big x = C.s (C.ExprS (C.Call (C.Id safe_point_big_fn, [ x ])))

(* A range or a with's manager the lowering wrote as an expression that makes it (a list
   display, a call, an operator): held by C++ alone (the range-for's hidden variable, with_'s parameter)
   while the body runs. Bound to a local of its own first, in a block with the statement, so
   that a slot keeps it. So is one that something else may let go of meanwhile: a local the body
   assigns (its slot then holds the new value), and anything but a local (a field, a module's
   variable, a closure's cell: whatever the body calls may store another there). *)
let hoisted = ref 0

(* The parameters and locals of the function whose frame is made, by C++ name. A plain name that is none of them is a field of the
   object (C++ finds `data` in this) or what a lambda has of the function around it: whatever the body calls may store another there. *)
let own_locals : (string, unit) Hashtbl.t = Hashtbl.create 32
let note_locals (params : (string * string) list) body =
  Hashtbl.reset own_locals;
  let add n = Hashtbl.replace own_locals n () in
  List.iter (fun (p, _) -> add p) params;
  let rec stmt (x : C.stmt) =
    (match x.st with
     | C.Decl (_, n, _) | C.ForEach (_, n, _, _) -> add n
     | C.For (h, _) when h.ftype <> None -> add h.fvar
     | C.WithGuard (_, _, v, _, _, _) -> Option.iter add v
     | _ -> ());
    List.iter stmt (sub_stmts x) in
  List.iter stmt body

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
    (before || Lazy.force moving || List.exists stmt_calls body || List.exists stmt_collects body)
    && (match e with
        | C.Id "this" -> false
        | C.Id n when plain n -> Lazy.force moving && not (is_held n) || not (Hashtbl.mem own_locals n || is_held n) || List.exists (stmt_writes n) body
        | _ -> true) in
  let bind e k =
    let v = fresh_held () in
    (* (a value of its own where another thread may store another between two reads of the place) *)
    (* (and of an element of a tuple made there: std::get gives a reference into the tuple, which ends with the declaration) *)
    let t = match e with C.Id _ -> "auto&&" | C.Call (C.Id f, _) when String.starts_with ~prefix:"std::get<" f -> "auto" | _ -> if !Syntax.Threads.on then "auto" else "auto&&" in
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
   call (in a function on such a cycle, or one that a loop of the runtime may call: Effects.called_by_name), and later
   ones only where the runtime may have allocated any amount ([bulk]: a list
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
    (* a program with threads (Lexpr_values.stores): the place read again as any other is *)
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
    (* (a call of the program's functions alone: not in a function on no cycle of calls that is called where the program
       names it. It runs a bounded number of times between two safe points of what is on one, of a loop, or of a function
       that a loop of the runtime calls.) *)
    let wanted = List.exists bulk own || (not !once_a_call && List.exists collects own && not !passed) in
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

exception Framed
let safe_point_with_fn = "snakehead::shadow::safe_point_with"
let safe_point_big_with_fn = "snakehead::shadow::safe_point_big_with"
let polled_with = "SNK_POLLED_WITH"

(* The names that code mentions, as [uses] finds them: [any] where text that the lowering wrote holds a call. *)
type mentions = { any : bool; names : Names.t }
let nothing = { any = false; names = Names.empty }
let both a b = if a == nothing then b else if b == nothing then a else { any = a.any || b.any; names = Names.union a.names b.names }
let mentioned v m = m.any || Names.mem v m.names

(* (the same few texts are in every statement: whether one is opaque, and its words) *)
let words_of : (string, bool * string list) Hashtbl.t = Hashtbl.create 1024
let in_words s =
  match Hashtbl.find_opt words_of s with
  | Some r -> r
  | None ->
    let whole = s in
    let s = unquoted s in
    let n = String.length s in
    let rec from i =
      if i >= n then []
      else begin
        let j = ref i in
        while !j < n && Syntax.Lexer.is_ident_char s.[!j] do incr j done;
        if !j > i && not (Lazy.force moving && i > 1 && s.[i - 1] = ':' && s.[i - 2] = ':') then String.sub s i (!j - i) :: from (!j + 1)
        else from (!j + 1)
      end in
    let r = (opaque whole, from 0) in
    Hashtbl.replace words_of whole r;
    r

let mentions_in (es : C.expr list) =
  let any = ref false and names = ref Names.empty in
  let rec go (e : C.expr) = match e with
    (* (what this pass puts in: root<k> is no mention of a local named root) *)
    | C.Id s when is_root_fn s || starts "snakehead::shadow::" s -> ()
    | C.Call (C.Id f, [ _; C.Call (C.Id "snakehead::Int", []) ]) when is_root_fn f -> ()
    | C.Id s ->
      let opaque, words = in_words s in
      if opaque then any := true;
      List.iter (fun w -> names := List.fold_left (fun ns v -> Names.add v ns) (Names.add w !names) (Hashtbl.find_all whole_of w)) words;
      if of_this s then names := Names.add "this" !names
    | C.Line _ | C.Rows _ -> ()
    | C.Call (g, xs) -> go g; List.iter go xs
    | C.Bin (_, a, b) | C.Index (a, b) -> go a; go b
    | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> go a
    | C.Cond (a, b, c) -> go a; go b; go c
    | C.Braced (_, xs) -> List.iter go xs in
  List.iter go es;
  { any = !any; names = !names }
let rec mentions_of (x : C.stmt) = both (mentions_in (own_exprs x)) (mentions_all (sub_stmts x))
and mentions_all xs = List.fold_left (fun m x -> both m (mentions_of x)) nothing xs
(* each statement with what those after it mention *)
let with_rest xs =
  snd (List.fold_left (fun (m, out) x -> (both (mentions_of x) m, (x, m) :: out)) (nothing, []) (List.rev xs))

(* The frame of a block as it is made: SNK_ROOTS(context, T0, ...), each type with the number of its slot *)
let is_roots (x : C.stmt) = match x.st with C.ExprS (C.Call (C.Id "SNK_ROOTS", _)) -> true | _ -> false
let without_roots (x : C.stmt) = match x.st with C.ExprS (C.Call (C.Id "SNK_ROOTS", [ _ ])) -> false | _ -> true
let root_index f =
  if starts root_fn f then int_of_string_opt (String.sub f (String.length root_fn) (String.length f - String.length root_fn - 1)) else None
let unroot_index f =
  if starts unroot_fn f then int_of_string_opt (String.sub f (String.length unroot_fn) (String.length f - String.length unroot_fn - 1)) else None

(* The references that a safe point of the function's own is given: those live across it that have no slot. They go into
   a frame only where it takes a step (snakehead::shadow::step_with), so that the way past it stores nothing.
   One without a slot is mentioned after no call under which a collection may run (needed); so at each such safe point
   from its value on, it is among the given, or is not mentioned again: it never names an object that is gone.
   [candidate]: the locals that may hold a reference, by name; [rooted]: those with a slot under a frame;
   [bare]: the function has no frame and says so to the check mode (no_step), whose safe points are then all of the form
   that knows it. Framed where the body is not of the kinds seen here, or a safe point would be given more than [most_given]:
   each has a copy of them, whose place in the stack an unoptimised build keeps apart. *)
let most_given = 24
type scope = { mutable declared : string list; mutable rest : mentions; around : mentions (* the loop whose body it is *) }

let rec keep_stmts (keep : C.stmt -> bool) (xs : C.stmt list) : C.stmt list =
  let go = keep_stmts keep in
  List.filter_map (fun (x : C.stmt) ->
      if not (keep x) then None
      else Some { x with C.st = (match x.st with
          | C.If (c, a, d) -> C.If (c, go a, go d)
          | C.While (c, a) -> C.While (c, go a)
          | C.For (h, a) -> C.For (h, go a)
          | C.ForEach (t, n, r, a) -> C.ForEach (t, n, r, go a)
          | C.Block a -> C.Block (go a)
          | C.Switch (c, a) -> C.Switch (c, go a)
          | C.TryGuard (a, hs, o, fin) -> C.TryGuard (go a, List.map (fun (t, v, h) -> (t, v, go h)) hs, Option.map go o, Option.map go fin)
          | C.WithGuard (m, t, v, a, c, l) -> C.WithGuard (m, t, v, go a, go c, l)
          | st -> st) }) xs

(* What is read after each of the function's own safe points before it is bound again, among [all]: the safe points numbered (in an
   argument of theirs, which points_given takes out), and by number the names. One that is mentioned after a safe point but given another
   value first ([x = make(); use(x)] in a loop, at its head) is not read there: a collection under use(x) may have let go of what it
   holds, as live_across has it, and the safe point may not be given it. *)
let point_mark = "#"
let line_step = 10_000_000
let read_after_points ~(all : Names.t) (body : C.stmt list) : C.stmt list * (int, Names.t) Hashtbl.t =
  let n = ref 0 and table = Hashtbl.create 16 in
  let rec number (x : C.stmt) =
    let go = List.map number in
    match x.st with
    | C.Test (C.TSafepoint l) -> incr n; { x with st = C.Test (C.TSafepoint (!n * line_step + l)) }
    | C.ExprS (C.Call (C.Id f, xs)) when f = safe_point_fn || f = safe_point_big_fn ->
      incr n; { x with st = C.ExprS (C.Call (C.Id f, xs @ [ C.Id (point_mark ^ string_of_int !n) ])) }
    | C.If (c, a, d) -> let a = go a in { x with st = C.If (c, a, go d) }
    | C.Check (c, one) -> { x with st = C.Check (c, number one) }
    | C.While (c, a) -> { x with st = C.While (c, go a) }
    | C.For (h, a) -> { x with st = C.For (h, go a) }
    | C.ForEach (t, v, r, a) -> { x with st = C.ForEach (t, v, r, go a) }
    | C.Block a -> { x with st = C.Block (go a) }
    | C.TryGuard (a, hs, o, fin) -> { x with st = C.TryGuard (go a, List.map (fun (t, v, h) -> (t, v, go h)) hs, Option.map go o, Option.map go fin) }
    | C.WithGuard (m, t, v, a, c, l) -> { x with st = C.WithGuard (m, t, v, go a, go c, l) }
    | C.Switch _ | C.Case _ -> raise Framed
    | _ -> x in
  let body = List.map number body in
  (* (text that holds a call reads the locals that it names, and they are in [names]; a local that it reaches through a reference
     is given whatever is read: [always] of points_given. So no safe point of the moving collector is given a local that is in no
     slot and read no more, which may have moved.) *)
  let of_mentions m = if m.any && not (Lazy.force moving) then all else Names.inter all m.names in
  let own x f = Names.union f (of_mentions (mentions_in (own_exprs x))) in
  let recording = ref true and rounds = ref [] in
  (* what is read past a block, of which the block's own locals are none: text that the lowering wrote may mention anything *)
  let past (b : C.stmt list) out =
    let rec own acc (x : C.stmt) =
      let acc = match x.st with C.Decl (_, v, _) | C.ForEach (_, v, _, _) -> Names.remove v acc | _ -> acc in
      List.fold_left own acc (sub_stmts x) in
    List.fold_left own out b in
  let note point f = if !recording then Hashtbl.replace table point f in
  (* [leave]: read after a return or an exception goes; [thrown]: in a guard's block, whence any statement may *)
  let rec block ~leave ~brk ~cont ~thrown xs f =
    List.fold_left (fun f x -> Names.union thrown (step ~leave ~brk ~cont ~thrown x f)) f (List.rev xs)
  and step ~leave ~brk ~cont ~thrown (x : C.stmt) f =
    let go = block ~leave ~brk ~cont ~thrown in
    match x.st with
    | C.Test (C.TSafepoint l) -> note (l / line_step) f; Names.union f leave
    | C.ExprS (C.Call (C.Id fn, xs)) when fn = safe_point_fn || fn = safe_point_big_fn ->
      (match List.rev xs with
       | C.Id m :: _ -> note (int_of_string (String.sub m 1 (String.length m - 1))) f
       | _ -> ());
      own x f
    | C.ExprS (C.Bin ("=", C.Id v, r)) -> own { x with st = C.ExprS r } (Names.remove v f)
    | C.Decl (_, v, _) -> own x (Names.remove v f)
    | C.Return _ | C.Test (C.TRaise _) -> own x leave
    | C.Test _ -> own x (Names.union f leave)
    | C.Break -> brk
    | C.Continue -> cont
    | C.If (_, a, d) -> own x (Names.union (go a f) (go d f))
    | C.Check (_, one) -> own x (Names.union f (go [ one ] f))
    | C.Block a -> go a f
    | C.While (_, a) | C.For (_, a) | C.ForEach (_, _, _, a) ->
      let head = List.fold_left Names.union (own x f) [ round x a; leave; thrown ] in
      (* (each body is gone through once to record, and once for [round], however deep the loops are) *)
      if !recording then begin
        let turn = past a head in
        ignore (block ~leave ~brk:(past a f) ~cont:turn ~thrown a turn)
      end;
      head
    | C.TryGuard (a, hs, o, fin) ->
      let guard t b = let t = past b t in block ~leave:t ~brk:t ~cont:t ~thrown:t b t in
      let around = List.fold_left Names.union f [ leave; brk; cont; thrown ] in
      let last = Option.fold ~none:around ~some:(guard around) fin in
      let other = Option.fold ~none:last ~some:(guard last) o in
      let handled = List.fold_left (fun t (_, _, h) -> Names.union t (guard last h)) (Names.union last other) hs in
      guard handled a
    | C.WithGuard (_, _, _, a, c, _) ->
      let out = List.fold_left Names.union (go c f) [ f; leave; brk; cont; thrown ] in
      let out = past a out in
      own x (block ~leave:out ~brk:out ~cont:out ~thrown:out a out)
    | C.Switch _ | C.Case _ -> raise Framed
    | C.ExprS _ | C.Comment _ | C.Blank -> own x f
  (* what a turn of a loop, its body [a], reads before it binds it *)
  and round (x : C.stmt) a =
    match List.assq_opt x !rounds with
    | Some r -> r
    | None ->
      let was = !recording in
      recording := false;
      let none = Names.empty in
      let r = block ~leave:none ~brk:none ~cont:none ~thrown:none a none in
      recording := was;
      let r = past a (match x.st with C.ForEach (_, v, _, _) -> Names.remove v r | _ -> r) in
      rounds := (x, r) :: !rounds;
      r in
  let none = Names.empty in
  ignore (block ~leave:none ~brk:none ~cont:none ~thrown:none body none);
  (body, table)

let points_given ~all ~candidate ~always ~rooted ~bare ~null ~(params : string list) (body : C.stmt list) : C.stmt list =
  let body, read = read_after_points ~all body in
  let given = Hashtbl.create 8 in
  let live point scopes =
    let read = Option.value (Hashtbl.find_opt read point) ~default:all in
    (* from the innermost scope out: what follows in each, and the loops entered since the name's declaration *)
    let rec go later acc = function
      | [] -> acc
      | s :: out ->
        let later = both s.rest later in
        go (both s.around later) (List.filter (fun v -> always v || mentioned v later && Names.mem v read) (List.rev s.declared) @ acc) out in
    go nothing [] scopes in
  let without held vs =
    let vs = List.filter (fun v -> not (List.mem v held)) vs in
    if List.compare_length_with vs most_given > 0 then raise Framed;
    vs in
  let rec block ?(around = nothing) ?(after = nothing) ?(names = []) scopes held (xs : C.stmt list) =
    let s = { declared = []; rest = nothing; around } in
    let scopes = s :: { declared = []; rest = after; around = nothing } :: scopes in
    let declare v =
      if List.exists (fun s -> List.mem v s.declared) scopes then raise Framed;
      s.declared <- v :: s.declared in
    List.iter declare names;
    let held = ref held in
    List.map (fun ((x : C.stmt), rest) ->
        s.rest <- rest;
        let x' = one scopes !held x in
        (match x.st with
         | C.Decl (_, v, _) when candidate v -> declare v
         | _ -> if is_roots x then held := rooted x @ !held);
        x') (with_rest xs)
  and one scopes held (x : C.stmt) =
    match x.st with
    | C.Test (C.TSafepoint l) when not !Syntax.Threads.on -> { x with st = C.Test (C.TSafepoint (l mod line_step)) }
    | C.Test (C.TSafepoint l) ->
      let point = l / line_step and l = l mod line_step in
      let vs = without held (live point scopes) in
      if vs = [] && not bare then { x with st = C.Test (C.TSafepoint l) }
      else begin
        List.iter (fun v -> Hashtbl.replace given v ()) vs;
        { x with st = C.Test (C.TRequire (C.Call (C.Id polled_with, List.map (fun v -> C.Id v) vs), l)) }
      end
    | C.ExprS (C.Call (C.Id f, xs)) when f = safe_point_fn || f = safe_point_big_fn ->
      let point, xs = match List.rev xs with
        | C.Id m :: xs when starts point_mark m -> (int_of_string (String.sub m 1 (String.length m - 1)), List.rev xs)
        | _ -> (0, xs) in
      let vs = if f = safe_point_big_fn && !Syntax.Threads.on then [] else without held (live point scopes) in
      if (vs = [] && not bare) || (f = safe_point_big_fn && !Syntax.Threads.on) then { x with st = C.ExprS (C.Call (C.Id f, xs)) }
      else begin
        List.iter (fun v -> Hashtbl.replace given v ()) vs;
        let f = if f = safe_point_fn then safe_point_with_fn else safe_point_big_with_fn in
        { x with st = C.ExprS (C.Call (C.Id f, xs @ List.map (fun v -> C.Id v) vs)) }
      end
    | _ ->
      let sub ?after b = block ?after scopes held b in
      let loop ?names a = block ~around:(mentions_of x) ?names scopes held a in
      { x with st = (match x.st with
          | C.If (c, a, d) -> C.If (c, sub a, sub d)
          | C.Check (c, s) -> C.Check (c, one scopes held s)
          | C.While (c, a) -> C.While (c, loop a)
          | C.For (h, a) -> C.For (h, loop a)
          | C.ForEach (t, v, r, a) -> C.ForEach (t, v, r, loop ~names:(if candidate v then [ v ] else []) a)
          | C.Block a -> C.Block (sub a)
          | C.TryGuard (a, hs, o, fin) ->
            let last = Option.fold ~none:nothing ~some:mentions_all fin in
            let after = List.fold_left (fun m (_, _, h) -> both m (mentions_all h)) (both last (Option.fold ~none:nothing ~some:mentions_all o)) hs in
            C.TryGuard (sub ~after a,
                        List.map (fun (t, v, h) -> if Option.fold ~none:false ~some:candidate v then raise Framed; (t, v, sub ~after:last h)) hs,
                        Option.map (sub ~after:last) o, Option.map (fun b -> sub b) fin)
          | C.WithGuard (m, t, v, a, c, l) ->
            if Option.fold ~none:false ~some:candidate v then raise Framed;
            C.WithGuard (m, t, v, sub ~after:(mentions_all c) a, sub c, l)
          | C.Switch _ | C.Case _ -> raise Framed
          | st -> st) } in
  let body = block ~names:params [] [] body in
  let rec valued (x : C.stmt) = { x with C.st = (match x.C.st with
      (* (what a for walks, itself and not the place it was read from, which its body may bind again) *)
      | C.Decl ("auto&&", v, (C.Eq _ as i)) when is_held v && Hashtbl.mem given v -> C.Decl ("auto", v, i)
      | C.Decl (t, v, C.NoInit) when Hashtbl.mem given v || null v -> C.Decl (t, v, unset_init t)
      | C.If (c, a, d) -> C.If (c, List.map valued a, List.map valued d)
      | C.Check (c, s) -> C.Check (c, valued s)
      | C.While (c, a) -> C.While (c, List.map valued a)
      | C.For (h, a) -> C.For (h, List.map valued a)
      | C.ForEach (t, v, r, a) -> C.ForEach (t, v, r, List.map valued a)
      | C.Block a -> C.Block (List.map valued a)
      | C.TryGuard (a, hs, o, fin) ->
        C.TryGuard (List.map valued a, List.map (fun (t, v, h) -> (t, v, List.map valued h)) hs, Option.map (List.map valued) o, Option.map (List.map valued) fin)
      | C.WithGuard (m, t, v, a, c, l) -> C.WithGuard (m, t, v, List.map valued a, List.map valued c, l)
      | st -> st) }
  (* what no value was given yet is null until it has one *)
  and unset_init t =
    let u = String.trim t in
    if u <> "" && u.[String.length u - 1] = '*' then C.Eq (C.Id "nullptr")
    else if bare_name t then C.Brace []
    else if maybe_pointer t then (match Cnames.unset_value t with C.NoInit -> C.NoInit | i -> i)
    else C.NoInit in
  List.map valued body

(* The stores into the slots of a frame that no collection sees, taken out: backwards through its block, with three sets
   of its locals: [used] again before they are bound again; used so after a collection ([across]); and those whose slot a
   collection may read before it is written again ([seen]).
   A store of a local not in [seen] is no root of any collection. One of a local not in [across] keeps what nothing reads:
   without it the slot has what it had, null or what it kept alive all the while. (But where an old value is given
   back to the heap by hand, [freed]: then the slot would name a cell that is gone, and the store stays.)
   A slot not in [seen] is not emptied either. [names]: the slots, by number; [whole]: those whose local something else
   refers to, which are stored whatever the uses; [after]: what the code past the frame mentions. *)
type facts = { used : Names.t; across : Names.t; seen : Names.t }

let unobserved ~(names : (int, string) Hashtbl.t) ~whole ~freed ~(after : mentions) (body : C.stmt list) : C.stmt list =
  let all = Hashtbl.fold (fun _ v s -> Names.add v s) names Names.empty in
  let join a b = { used = Names.union a.used b.used; across = Names.union a.across b.across; seen = Names.union a.seen b.seen } in
  let none = { used = Names.empty; across = Names.empty; seen = Names.empty } in
  let of_mentions m = if m.any then all else Names.inter all m.names in
  let collected f = { f with across = Names.union f.across f.used; seen = all } in
  (* the statement's own expressions, before what follows them *)
  let eval (x : C.stmt) f =
    let es = own_exprs x in
    let u = of_mentions (mentions_in es) in
    let f = if List.exists collects es || (match x.C.st with C.Test (C.TSafepoint _) -> !Syntax.Threads.on | _ -> false) then
        let f = collected f in
        { f with across = Names.union f.across (Names.filter (fun v -> whole v || not (passed_only v x)) u) }
      else f in
    { f with used = Names.union f.used u } in
  let bound v f = { f with used = Names.remove v f.used; across = Names.remove v f.across } in
  let written v f = { f with seen = Names.remove v f.seen } in
  let stored v f = Names.mem v f.seen && (Names.mem v f.across || whole v || freed v) in
  (* [leave]: where a return, a failed test or an exception goes; [thrown]: in a guard's block, whence any statement may *)
  let rec block ~leave ~brk ~cont ~thrown xs f =
    List.fold_left (fun (out, f) x ->
        let x, f = one ~leave ~brk ~cont ~thrown x f in
        (x @ out, match thrown with Some t -> join f t | None -> f)) ([], f) (List.rev xs)
  and one ~leave ~brk ~cont ~thrown (x : C.stmt) f : C.stmt list * facts =
    let go = block ~leave ~brk ~cont ~thrown in
    match x.st with
    | C.ExprS (C.Call (C.Id fn, [ _; e ])) when root_index fn <> None ->
      let v = Hashtbl.find names (Option.get (root_index fn)) in
      (match e with
       | C.Call (C.Id "snakehead::Int", []) -> if Names.mem v f.seen then ([ x ], written v f) else ([], f)
       | C.Bin (op, C.Id n, r) when assigns op && n = v ->
         let keep = stored v f in
         let f = if keep then written v f else f in
         let f = if op = "=" then bound v f else f in
         let y = { x with C.st = C.ExprS e } in
         ([ (if keep then x else y) ], eval (if op = "=" then { x with C.st = C.ExprS r } else y) f)
       | _ -> if stored v f then ([ x ], written v f) else ([], f))
    | C.ExprS (C.Call (C.Id fn, _)) when unroot_index fn <> None ->
      let v = Hashtbl.find names (Option.get (unroot_index fn)) in
      if Names.mem v f.seen then ([ x ], written v f) else ([], f)
    | C.ExprS (C.Call (C.Id fn, _)) when is_root_fn fn -> ([ x ], f)
    | C.ExprS (C.Call (C.Id "SNK_ROOTS", _)) -> ([ x ], f)
    | C.ExprS (C.Bin ("=", C.Id v, r)) when Names.mem v all -> ([ x ], eval { x with C.st = C.ExprS r } (bound v f))
    | C.Decl (_, v, _) -> ([ x ], eval x (bound v f))
    | C.Return _ -> ([ x ], eval x leave)
    | C.Test (C.TRaise _) -> ([ x ], eval x leave)
    | C.Test _ -> ([ x ], eval x (join f leave))
    | C.Break -> ([ x ], brk)
    | C.Continue -> ([ x ], cont)
    | C.If (c, a, d) ->
      let a, fa = go a f and d, fd = go d f in
      ([ { x with C.st = C.If (c, a, d) } ], eval x (join fa fd))
    | C.Check (c, s) ->
      let _, fs = go [ s ] f in
      ([ { x with C.st = C.Check (c, s) } ], eval x (join f fs))
    | C.Block a -> let a, f = go a f in ([ { x with C.st = C.Block a } ], f)
    | C.While (_, a) | C.For (_, a) | C.ForEach (_, _, _, a) ->
      (* the way round: whatever the loop mentions, but what each turn declares *)
      let inner = Hashtbl.create 8 in
      let rec decls (x : C.stmt) =
        (match x.st with C.Decl (_, v, _) | C.ForEach (_, v, _, _) -> Hashtbl.replace inner v () | _ -> ());
        List.iter decls (sub_stmts x) in
      List.iter decls a;
      let here = match x.st with C.ForEach (_, v, _, _) -> Some v | _ -> None in
      Option.iter (fun v -> Hashtbl.replace inner v ()) here;
      let used = Names.union f.used (Names.filter (fun v -> not (Hashtbl.mem inner v)) (of_mentions (mentions_of x))) in
      let round = join f { none with used } in
      let round = if stmt_collects x then collected round else round in
      let a, fa = block ~leave ~brk:f ~cont:round ~thrown a round in
      let fa = Option.fold ~none:fa ~some:(fun v -> bound v fa) here in
      ([ { x with C.st = (match x.st with
           | C.While (c, _) -> C.While (c, a)
           | C.For (h, _) -> C.For (h, a)
           | C.ForEach (t, v, r, _) -> C.ForEach (t, v, r, a)
           | st -> st) } ], eval x (join fa round))
    | C.TryGuard (a, hs, o, fin) ->
      let out g = join g (join f leave) in
      let guard t = block ~leave:t ~brk:t ~cont:t ~thrown:(Some t) in
      let fin, ff = match fin with None -> (None, out f) | Some b -> let t = out f in let b, g = guard t b t in (Some b, out g) in
      let o, fo = match o with None -> (None, ff) | Some b -> let b, g = guard ff b ff in (Some b, join g ff) in
      let hs = List.map (fun (t, v, h) -> let h, g = guard ff h ff in ((t, v, h), g)) hs in
      let t = List.fold_left (fun t (_, g) -> join t g) (join ff fo) hs in
      let a, fa = guard t a t in
      ([ { x with C.st = C.TryGuard (a, List.map fst hs, o, fin) } ], fa)
    | C.WithGuard (m, t, v, a, c, l) ->
      let c, fc = go c f in
      let out = collected (join f (join fc leave)) in   (* (its __exit__) *)
      let a, fa = block ~leave:out ~brk:out ~cont:out ~thrown:(Some out) a out in
      ([ { x with C.st = C.WithGuard (m, t, v, a, c, l) } ], eval x (collected fa))
    | C.Switch _ | C.Case _ -> raise Framed
    | C.ExprS _ | C.Comment _ | C.Blank -> ([ x ], eval x f) in
  let ends = { none with used = of_mentions after } in
  fst (block ~leave:none ~brk:ends ~cont:ends ~thrown:None body ends)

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

(* The locals that one call writes: those it is given by name as out parameters (a generator's next into `out`, a
   division's result), and a RangeLoop its next() moves. The check mode has the C++ compiler refuse a call that
   would write another (ex). *)
let written ~in_place (e : C.expr) : string list =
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
  | _ -> []

(* -- what moves (gc = "generational") ---------------------------------------------------- *)

(* The check that no function reads, after a collection may have run, a reference that it held in no slot while it ran: the collector
   that moves the young leaves where it is what a slot refers to, and nothing else. It goes over the C++ that the passes above
   made, knowing nothing of why they gave a local a slot or none (live_needed, hoist, without_frame): the slots are those that
   root<k> calls fill. Each finding is the local's name and why (SNAKEHEAD_MOVE_AUDIT=1 in the environment: printed).

   A statement reads, then a collection may run in what it calls, then it writes. [stale]: the locals whose object may have moved
   since they were written; [kept]: those whose slot holds what they hold. *)
module Moves = struct
  (* The methods' C++ names that Decls gives an unrooted frame *)
  let unrooted_methods : (string, unit) Hashtbl.t = Hashtbl.create 16
  let () = List.iter (fun m -> Hashtbl.replace unrooted_methods m ()) [ "eq_"; "hash_"; "lt_"; "repr_"; "str_"; "format_"; "add_"; "sub_"; "mul_"; "truediv_" ]

  (* The runtime's functions with safe points that are none of dynamic code's operations (is_dyn_operation) *)
  let runs_keys = [ "snakehead::sorted_by"; "snakehead::min_by"; "snakehead::max_by"; "snakehead::list_min_by"; "snakehead::list_max_by";
                    "snakehead::print_in_turn"; "snakehead::print_in_turn_with"; "snakehead::print_stderr_in_turn_with" ]

  type state = { stale : Names.t; kept : Names.t; unset : Names.t (* declared and given no value yet, or nullptr *) }

  let join a b = match a, b with
    | None, s | s, None -> s
    | Some a, Some b ->
      (* (one that has no value yet on one of the ways is not read after it: Defassign) *)
      let kept = Names.union (Names.inter a.kept b.kept) (Names.union (Names.inter a.kept b.unset) (Names.inter a.unset b.kept)) in
      Some { stale = Names.union a.stale b.stale; kept; unset = Names.inter a.unset b.unset }

  let found : (string * string) list ref = ref []
  let loose_in : C.stmt list ref = ref []   (* the statements with a value beside a call *)
  let place = ref ""

  (* A type whose values name no object that may move: numbers, a closure (never moved), C's own *)
  let fixed t =
    let t = String.trim t in
    scalar t || starts "snakehead::fn<" t || starts "const char" t || starts "const snakehead::" t && not (String.contains t '*')
    || starts "snakehead::activation" t || starts "snakehead::shadow::" t || starts "using " t || is_stack t

  let rec names acc (e : C.expr) = match e with
    | C.Id s -> Names.add s acc
    | C.Line _ | C.Rows _ -> acc
    | C.Call (g, xs) -> List.fold_left names (names acc g) xs
    | C.Bin (_, a, b) | C.Index (a, b) -> names (names acc a) b
    | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> names acc a
    | C.Cond (a, b, c) -> names (names (names acc a) b) c
    | C.Braced (_, xs) -> List.fold_left names acc xs

  let audit ~(params : string list) ~always (body : C.stmt list) =
    let vars : (string, unit) Hashtbl.t = Hashtbl.create 16 in
    let storage : (string, unit) Hashtbl.t = Hashtbl.create 4 in
    let ranges : (string, unit) Hashtbl.t = Hashtbl.create 4 in   (* range() loops' counters, which their next() moves *)
    let in_place v = Hashtbl.mem ranges v in
    (* what may run a collection, as without_frame has it *)
    let collects = calls_but (fun g ->
        (match reach_of g with Quiet | Room -> true | Steps | Bulk -> false)
        || (match g with
            | C.Id f -> bare f = "snakehead::unreachable" || starts "SNK_" f || Hashtbl.mem unrooted_methods f
            | C.Arrow (_, m) -> Hashtbl.mem unrooted_methods m
            | C.Dot (C.Id v, "next") -> in_place v
            | C.Lined (_, C.Lined (k, _)) -> k = C.mark_copies
            | _ -> false)) in
    let rec stmt_collects (x : C.stmt) = List.exists collects (own_exprs x) || List.exists stmt_collects (sub_stmts x) in
    List.iter (fun p -> Hashtbl.replace vars p ()) params;
    (* (this: what the object's members are read through) *)
    let has_this = List.mem "this" params in
    let report what name = if not (List.mem (what, name) !found) then found := (what, name) :: !found in
    (* the locals that e reads; an assignment's own left side is none *)
    let rec reads (e : C.expr) = match e with
      | C.Bin ("=", C.Id _, r) -> reads r
      (* (a literal; a lambda that captures nothing) *)
      | C.Id s when s <> "" && (s.[0] = '"' || starts "[]" s || starts "+[]" s || starts "([]" s || starts "snakehead::bytes_literal<" s) -> Names.empty
      | C.Id s ->
        let own = if Hashtbl.mem vars s then Names.singleton s else Names.empty in
        (* (of code as text, what stands before a lambda that captures nothing: its parameters are names of its own) *)
        let s = let rec at i = if i + 3 > String.length s then s else if String.sub s i 3 = "[](" then String.sub s 0 i else at (i + 1) in at 0 in
        let own = if String.contains s '(' then Hashtbl.fold (fun v () acc -> if mentions v s then Names.add v acc else acc) vars own else own in
        if has_this && (s = "this" || (not (Hashtbl.mem vars s) && of_this s)) then Names.add "this" own else own
      | C.Line _ | C.Rows _ -> Names.empty
      | C.Call (C.Id f, _) when starts unroot_fn f -> Names.empty
      | C.Call (g, xs) -> List.fold_left (fun acc x -> Names.union acc (reads x)) (reads g) xs
      | C.Bin (_, a, b) | C.Index (a, b) -> Names.union (reads a) (reads b)
      | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> reads a
      | C.Cond (a, b, c) -> Names.union (reads a) (Names.union (reads b) (reads c))
      | C.Braced (_, xs) -> List.fold_left (fun acc x -> Names.union acc (reads x)) Names.empty xs in
    (* what is read beside a call that may collect, in the same expression: perhaps before it, and used after *)
    let rec beside (e : C.expr) =
      if not (collects e) then reads e
      else match e with
        | C.Call (g, xs) when not (List.exists collects (g :: xs)) -> Names.empty   (* the call itself: its arguments are its callee's *)
        | C.Call (C.Id f, [ _; x ]) when is_root_fn f -> beside x
        | C.Call (g, xs) -> List.fold_left (fun acc x -> Names.union acc (beside x)) (beside g) xs
        | C.Bin ("=", C.Id _, r) -> beside r
        | C.Bin (_, a, b) | C.Index (a, b) -> Names.union (beside a) (beside b)
        | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> beside a
        | C.Cond (a, b, c) -> if collects a then Names.union (beside a) (Names.union (reads b) (reads c)) else Names.union (beside b) (beside c)
        | C.Braced (_, xs) -> List.fold_left (fun acc x -> Names.union acc (beside x)) Names.empty xs
        | _ -> Names.empty in
    (* a value that the same expression made or read from an object, in no local, beside a call that may collect *)
    let rec value_beside (e : C.expr) =
      (* (a call of the program's code, or one that the runtime runs it in under slots of its own: any other of the runtime's takes no step) *)
      let collects = calls_but (fun g -> match g with
          | C.Id f when List.mem (bare f) runs_keys -> false
          (* (a method that the runtime calls too runs as an unrooted frame: no collection runs in it, Decls) *)
          | C.Arrow (_, m) when Hashtbl.mem unrooted_methods m -> true
          | C.Id f when String.ends_with ~suffix:"::union_text_" f || String.ends_with ~suffix:"::union_repr_" f -> true   (* (the texts of a union's members: repr_, str_) *)
          | g -> reach_of g <> Steps) in
      let rec known (e : C.expr) = match e with   (* (an enumerator written as a call is none) *)
        | C.Id s when opaque s && not (List.exists (fun w -> let n = String.length w in
                                               let rec at i = i + n <= String.length s && (String.sub s i n = w || at (i + 1)) in at 0) [ "::snk::"; "->"; "dyn::call"; "dyn::run" ])
                      || s <> "" && s.[0] = '"' -> C.Id "text"   (* (a literal; code as text that calls nothing of the program's) *)
        | C.Call (g, xs) -> C.Call (known g, List.map known xs)
        | C.Bin (o, a, b) -> C.Bin (o, known a, known b)
        | C.Index (a, b) -> C.Index (known a, known b)
        | C.Un (o, a) -> C.Un (o, known a) | C.Dot (a, m) -> C.Dot (known a, m) | C.Arrow (a, m) -> C.Arrow (known a, m)
        | C.Post (o, a) -> C.Post (o, known a) | C.Lined (k, a) -> C.Lined (k, known a)
        | C.Cond (a, b, c) -> C.Cond (known a, known b, known c)
        | C.Braced (t, xs) -> C.Braced (t, List.map known xs)
        | e -> e in
      let collects e = collects (known e) in
      let rec loose (e : C.expr) = match e with
        | C.Arrow _ | C.Dot _ | C.Index _ -> true
        | C.Call (C.Id f, [ x ]) when starts "static_cast<" f -> loose x
        (* (what is made there and then is no other object's: were it lost the collector that moves nothing would free it too) *)
        | C.Call (C.Id f, xs) when List.mem (bare f) [ "snakehead::box"; "std::visit" ] -> List.exists loose xs
        | C.Call (C.Id f, _) -> not (is_root_fn f || Hashtbl.mem no_room f || Hashtbl.mem no_room (bare f) || opaque f
                                     || List.mem (bare f) [ "snakehead::format"; "snakehead::str"; "snakehead::make"; "snakehead::init_rooted"; "snakehead::init"; "snakehead::repr";
                                                            "snakehead::type_attr_name"; "snakehead::type_of"; "snakehead::Int"; "snakehead::Any"; "snakehead::len"; "snakehead::exception_new" ])
        | C.Call (C.Dot (C.Id _, "make"), _) -> false
        | C.Call _ | C.Braced _ -> true
        | C.Lined (_, e) -> loose e
        | C.Cond (_, a, b) -> loose a || loose b
        | _ -> false in
      let among xs =
        List.exists value_beside xs
        || List.length (List.filter collects xs) > 0
           && List.exists (fun x -> collects x && List.exists (fun y -> y != x && loose y) xs) xs in
      collects e && (match e with
          | C.Call (C.Id f, [ _; x ]) when is_root_fn f -> value_beside x
          | C.Call (C.Id _, xs) -> among xs
          | C.Call (g, xs) -> value_beside g || among xs
          | C.Bin ("=", _, r) -> value_beside r
          | C.Bin (_, a, b) | C.Index (a, b) -> among [ a; b ]
          | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> value_beside a
          | C.Cond (a, b, c) -> value_beside a || value_beside b || value_beside c
          | C.Braced (_, xs) -> among xs
          | _ -> false) in
    let rec writes acc (e : C.expr) = match e with
      | C.Bin (op, C.Id n, r) when assigns op -> writes (n :: acc) r
      | C.Call (g, xs) -> List.fold_left writes (writes acc g) xs
      | C.Bin (_, a, b) | C.Index (a, b) -> writes (writes acc a) b
      | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> writes acc a
      | C.Cond (a, b, c) -> writes (writes (writes acc a) b) c
      | C.Braced (_, xs) -> List.fold_left writes acc xs
      | _ -> acc in
    (* the locals that a call of the runtime's writes *)
    let rec given_to acc (e : C.expr) = match e with
      | C.Call (C.Id f, _) when is_root_fn f -> acc
      | C.Call (g, xs) -> List.fold_left given_to (given_to (written ~in_place e @ acc) g) xs
      | C.Bin (_, a, b) | C.Index (a, b) -> given_to (given_to acc a) b
      | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> given_to acc a
      | C.Cond (a, b, c) -> given_to (given_to (given_to acc a) b) c
      | C.Braced (_, xs) -> List.fold_left given_to acc xs
      | _ -> acc in
    let slot_names : (string, string) Hashtbl.t = Hashtbl.create 16 in   (* the slot's number: the local in it *)
    let number p f = String.sub f (String.length p) (String.length f - String.length p) in
    let rec rooted acc (e : C.expr) = match e with
      | C.Call (C.Id f, [ _; x ]) when starts root_fn f || starts "snakehead::shadow::root_moved<" f ->
        let rec name = function C.Id n -> Some n | C.Bin (_, C.Id n, _) -> Some n | C.Lined (_, e) -> name e | _ -> None in
        (match name x with
         | Some n -> if starts root_fn f then Hashtbl.replace slot_names (number root_fn f) n; n :: rooted acc x
         | None -> rooted acc x)
      | C.Call (g, xs) -> List.fold_left rooted (rooted acc g) xs
      | C.Bin (_, a, b) | C.Index (a, b) -> rooted (rooted acc a) b
      | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> rooted acc a
      | C.Cond (a, b, c) -> rooted (rooted (rooted acc a) b) c
      | C.Braced (_, xs) -> List.fold_left rooted acc xs
      | _ -> acc in
    let rec given acc (e : C.expr) = match e with
      | C.Call (C.Id f, xs) when starts "snakehead::shadow::safe_point" f -> List.fold_left names acc xs
      | C.Call (_, xs) -> List.fold_left given acc xs
      | _ -> acc in
    let text e = String.map (fun c -> if c = '\n' then ' ' else c) (Cppgen.Emit.expr e) in
    let since : (string, string) Hashtbl.t = Hashtbl.create 8 in   (* what the collection was in that it was not kept over *)
    let read what s ns =
      Names.iter (fun n -> if Names.mem n s.stale then report (what ^ " SINCE " ^ Option.value (Hashtbl.find_opt since n) ~default:"") n) ns in
    (* the states of the bodies of the trys under way, any of which a clause may be entered from *)
    let trys : state option ref list ref = ref [] in
    let noted s = List.iter (fun t -> t := join !t (Some s)) !trys; s in
    (* expressions of one statement: read, a collection, written *)
    let now = ref (C.s C.Blank) in   (* the statement looked at *)
    let run ?(quiet = false) (s : state) (es : C.expr list) =
      let report what name = if what <> "" then report what name else if not (List.memq !now !loose_in) then loose_in := !now :: !loose_in in
      List.iter (fun e -> read ("read after a collection: " ^ text e) s (Names.diff (reads e) (Names.of_list (given_to [] e)))) es;   (* (what a call writes it does not read) *)
      let s =
        if quiet || not (List.exists collects es) then s
        else begin
          List.iter (fun e ->
              let out = given_to [] e in   (* (what the call writes is not read) *)
              Names.iter (fun n -> if not (Names.mem n s.kept || List.mem n out) then report "" n) (beside e);
              if value_beside e then report "" "") es;
          let held = List.fold_left given s.kept es in
          { s with stale = Hashtbl.fold (fun v () acc -> if Names.mem v held || Names.mem v s.unset then acc else begin
                Hashtbl.replace since v (String.concat "; " (List.map text es)); Names.add v acc end) vars s.stale }
        end in
      (* (what a call of the runtime's may write is stored again after it; it raised, or wrote none: the slot has it still) *)
      let s = List.fold_left (fun s n -> { s with stale = Names.remove n s.stale; unset = Names.remove n s.unset }) s (List.fold_left given_to [] es) in
      let w = List.fold_left writes [] es in
      let s = List.fold_left (fun s n -> { stale = Names.remove n s.stale; kept = Names.remove n s.kept; unset = Names.remove n s.unset }) s w in
      let s = List.fold_left (fun s n -> if Names.mem n s.stale then s else { s with kept = Names.add n s.kept }) s (List.fold_left rooted [] es) in
      noted (List.fold_left (fun s (e : C.expr) -> match e with
          | C.Call (C.Id f, _) when starts unroot_fn f ->
            (match Hashtbl.find_opt slot_names (number unroot_fn f) with Some n -> { s with kept = Names.remove n s.kept } | None -> s)
          | _ -> s) s es) in
    let null = function C.Id "nullptr" -> true | _ -> false in
    (* (what refers to no object is never stale) *)
    let of_nothing = function C.NoInit | C.Brace [] -> true | C.Eq e -> null e | _ -> false in
    let declare t name (i : C.init) s =
      if starts "snakehead::RangeLoop" (String.trim t) then Hashtbl.replace ranges name ();
      let es = init_exprs i in
      let used = List.fold_left names Names.empty es in
      let in_frame = Names.exists (fun n -> Hashtbl.mem storage n) used in
      if is_stack t then begin Hashtbl.replace storage name (); s end
      else if name = "" || name.[0] = '[' then begin
        (* (names bound to the parts of a value: of a local of this function, which stays) *)
        match i with
        | C.Eq (C.Id v) when Hashtbl.mem vars v || is_held v -> s
        | _ when not (String.contains t '&') ->
          (* (copies of the parts: locals, each) *)
          List.fold_left (fun s n ->
              Hashtbl.replace vars n ();
              { stale = Names.remove n s.stale; kept = Names.remove n s.kept; unset = Names.remove n s.unset }) s
            (String.split_on_char ',' (String.concat "" (String.split_on_char '[' (String.concat "" (String.split_on_char ']' name)))) |> List.map String.trim)
        | _ -> if es <> [] then report "bound to the parts of what is no local" name; s
      end
      else if fixed t || in_frame then s
      else match String.contains t '&', es with
        | true, [ C.Id v ] when Hashtbl.mem vars v && not (is_held name) -> s   (* (another name of a local) *)
        | _ -> Hashtbl.replace vars name ();
          { stale = Names.remove name s.stale; kept = Names.remove name s.kept; unset = if of_nothing i then Names.add name s.unset else Names.remove name s.unset } in
    let breaks = ref None and continues = ref None in
    let rec block (s : state option) xs =
      let out = List.fold_left stmt s xs in
      (* (a frame made in a branch ends with it: what its slots held is in none after) *)
      match s, out with
      | Some s, Some o when List.exists is_roots xs -> Some { o with kept = Names.inter o.kept s.kept }
      | _ -> out
    and loop (s : state) ~before ~after body =
      let outer = (!breaks, !continues) in
      let exit = ref None in
      let rec go s n =
        breaks := None; continues := None;
        let s1 = before s in
        exit := join !exit (Some s1);
        let s2 = join (block (Some s1) body) !continues in
        exit := join !exit !breaks;
        match s2 with
        | None -> ()
        | Some s2 ->
          let s2 = after s2 in
          let next = Option.get (join (Some s) (Some s2)) in
          if n < 6 && not (Names.equal next.stale s.stale && Names.equal next.kept s.kept && Names.equal next.unset s.unset) then go next (n + 1) in
      go s 0;
      breaks := fst outer; continues := snd outer;
      !exit
    and stmt (s : state option) (x : C.stmt) : state option =
      match s with None when (match x.st with C.Case _ -> false | _ -> true) -> None | _ ->
      now := x;
      let s = Option.value s ~default:{ stale = Names.empty; kept = Names.of_list always; unset = Names.empty } in
      match x.st with
      | C.Decl (t, name, i) -> let s = run s (init_exprs i) in
        let s = declare t name i s in
        Some (List.fold_left (fun s n -> { s with kept = Names.add n s.kept }) s (List.filter (fun n -> n = name) (List.fold_left rooted [] (init_exprs i))))
      | C.ExprS (C.Call (C.Id f, _)) when starts "SNK_" f -> Some s   (* (the frame's declaration) *)
      | C.ExprS (C.Bin ("=", C.Id n, e)) when null e && Hashtbl.mem vars n ->
        Some (noted { stale = Names.remove n s.stale; kept = Names.remove n s.kept; unset = Names.add n s.unset })
      | C.ExprS e -> Some (run s [ e ])
      | C.Return e -> ignore (run s (Option.to_list e)); None
      | C.If (c, a, d) -> let s = run s [ c ] in join (block (Some s) a) (block (Some s) d)
      | C.Check (c, a) -> let s = run s [ c ] in join (stmt (Some s) a) (Some s)
      | C.Test (C.TRequire (e, _) | C.TMissed (e, _)) -> Some (run s [ e ])
      | C.Test (C.TRaise (e, _)) -> ignore (run s [ e ]); None
      | C.Test _ | C.Comment _ | C.Blank -> Some s
      | C.While (c, a) -> loop s ~before:(fun s -> run s [ c ]) ~after:Fun.id a
      | C.For (h, a) ->
        let s = run s [ h.fstart ] in
        let s = match h.ftype with Some t when h.fvar <> "" -> declare t h.fvar (C.Eq h.fstart) s | _ -> s in
        loop s ~before:(fun s -> run s [ h.fcond ]) ~after:(fun s -> run s [ h.fstep ]) a
      | C.ForEach (t, n, r, a) ->
        let s = run s [ r ] in
        let rec over (r : C.expr) = match r with C.Id v -> Some v | C.Call (C.Dot (r, "each_asked"), _) | C.Lined (_, r) -> over r | _ -> None in
        let moves = List.exists stmt_collects a in
        (match over r with
         | Some v when moves && not (Hashtbl.mem vars v || Hashtbl.mem storage v) -> report "walked while a collection may run" v
         | None when moves -> report "walked while a collection may run" "(an expression)"
         | _ -> ());
        (* (the walk reads what it goes over at each step) *)
        loop s ~before:(fun s -> let s = declare t n C.NoInit (run ~quiet:true s [ r ]) in { s with unset = Names.remove n s.unset }) ~after:Fun.id a
      | C.Block a -> block (Some s) a
      | C.Break -> breaks := join !breaks (Some s); None
      | C.Continue -> continues := join !continues (Some s); None
      | C.Switch (c, a) ->
        let s = run s [ c ] in
        let outer = !breaks in
        breaks := None;
        let out = join (block (Some s) a) (join (Some s) !breaks) in
        breaks := outer; out
      | C.Case _ -> Some { s with stale = Names.empty }
      | C.TryGuard (a, hs, o, fin) ->
        let inside = ref (Some s) in
        trys := inside :: !trys;
        let after = block (Some s) a in
        trys := List.tl !trys;
        (* (a clause is entered from anywhere in the body) *)
        let left = Option.value (join !inside after) ~default:s in
        let hiding v f = match v with
          | None -> f ()
          | Some v ->
            let had = Hashtbl.mem vars v in
            Hashtbl.replace vars v ();
            Fun.protect ~finally:(fun () -> if not had then Hashtbl.remove vars v) f in
        let handled = List.map (fun (_, v, h) ->
            let out = hiding v @@ fun () ->
            (* (its guard keeps the exception in a slot of its own) *)
              block (Some (match v with Some v -> { left with stale = Names.remove v left.stale; kept = Names.add v left.kept } | None -> left)) h in
            (* (the name is another local's again) *)
            match v, out with Some v, Some o -> Some { o with stale = (if Names.mem v left.stale then Names.add v o.stale else Names.remove v o.stale) } | _ -> out) hs in
        let after = match o with Some o -> block after o | None -> after in
        let all = List.fold_left join after handled in
        (match fin with Some f -> let _ = block (Some left) f in (match all with Some _ -> block all f | None -> None) | None -> all)
      | C.WithGuard (m, _, v, a, c, _) ->
        let s = run s [ m ] in
        (* (the body is a function, whose parameter is the `as` value; its first statement gives that its slot) *)
        let after = match v with
          | None -> block (Some s) a
          | Some v ->
            let had = Hashtbl.mem vars v in
            Hashtbl.replace vars v ();
            let out = block (Some { stale = Names.remove v s.stale; kept = Names.remove v s.kept; unset = Names.remove v s.unset }) a in
            if not had then begin Hashtbl.remove vars v; Option.map (fun o -> { o with stale = Names.remove v o.stale }) out end
            else Option.map (fun o -> { o with stale = (if Names.mem v s.stale then Names.add v o.stale else Names.remove v o.stale);
                                               kept = (if Names.mem v s.kept then Names.add v o.kept else Names.remove v o.kept) }) out in
        join (block after c) (Some s) in
    found := [];
    loose_in := [];
    (* (a parameter is the callee's to keep from the start) *)
    ignore (block (Some { stale = Names.empty; kept = Names.of_list always; unset = Names.empty }) body);
    List.rev !found
end

(* gc = "generational": a statement that reads a reference out of an object, or makes a value, and has in the same expression a call in which
   a collection may run ({node->nxt, this->width(node)}): what was read is in no local yet, so that no slot could keep it
   where it is. No collection runs while such a statement does. They are few and short: a call of the program's that counts its
   depth is a statement of its own. *)
let hold_still (loose : C.stmt list) (body : C.stmt list) : C.stmt list =
  let n = ref 0 in
  let call f = C.s (C.ExprS (C.Call (C.Id ("snakehead::shadow::" ^ f), []))) in
  let rec go xs = List.concat_map one xs
  and one (x : C.stmt) =
    let inside = { x with C.st = (match x.st with
        | C.If (c, a, d) -> C.If (c, go a, go d)
        | C.Check (c, s) -> (match one s with [ s ] -> C.Check (c, s) | ss -> C.If (c, ss, []))
        | C.While (c, a) -> C.While (c, go a)
        | C.For (h, a) -> C.For (h, go a)
        | C.ForEach (t, v, r, a) -> C.ForEach (t, v, r, go a)
        | C.Block a -> C.Block (go a)
        | C.Switch (c, a) -> C.Switch (c, go a)
        | C.TryGuard (a, hs, o, fin) -> C.TryGuard (go a, List.map (fun (t, v, h) -> (t, v, go h)) hs, Option.map go o, Option.map go fin)
        | C.WithGuard (m, t, v, a, c, l) -> C.WithGuard (m, t, v, go a, go c, l)
        | st -> st) } in
    if not (List.memq x loose) then [ inside ]
    else
      let first c k =
        incr n;
        let v = Printf.sprintf "snk_still_%d" !n in
        (* (in a block: a generator's labels may not jump over the declaration) *)
        [ C.s (C.Block [ call "hold_still"; C.s (C.Decl ("const bool", v, C.Eq (C.Call (C.Id "static_cast<bool>", [ c ])))); call "let_move"; k (C.Id v) ]) ] in
      match inside.st with
      | C.Decl _ | C.ExprS _ -> [ call "hold_still"; inside; call "let_move" ]
      | C.Return _ | C.Test (C.TRaise _) -> [ C.s (C.Block [ C.s (C.Decl ("const snakehead::Unrooted", "snk_still_", C.Brace [])); inside ]) ]
      | C.If (c, a, d) -> first c (fun c -> { inside with st = C.If (c, a, d) })
      | C.Check (c, s) -> first c (fun c -> { inside with st = C.Check (c, s) })
      | C.Test (C.TRequire (c, l)) -> first c (fun c -> { inside with st = C.Test (C.TRequire (c, l)) })
      | C.Test (C.TMissed (c, f)) -> first c (fun c -> { inside with st = C.Test (C.TMissed (c, f)) })
      | C.While (c, a) ->
        incr n;
        let v = Printf.sprintf "snk_still_%d" !n in
        [ { inside with st = C.While (C.Id "true",
                                      call "hold_still" :: C.s (C.Decl ("const bool", v, C.Eq (C.Call (C.Id "static_cast<bool>", [ c ])))) :: call "let_move"
                                      :: C.s (C.If (C.Un ("!", C.Id v), [ C.s C.Break ], [])) :: a) } ]
      | _ -> Moves.found := ("beside a call that may collect, in a statement with others in it", "(a value)") :: !Moves.found; [ inside ] in
  if loose = [] then body else go body

(* [params]: the parameters (and `this`) that are references, by C++ name, with their C++
   types. [allocates]: the function may allocate (or, in a program with threads, may stop:
   Effects.may_stop_func). [enter]: it counts its depth (its
   snakehead::activation is depth_, unless [context] names the runtime context otherwise).
   [always]: names that have a slot whatever the liveness says (a generator's `this`, whose fields
   its body names without it). *)
let rec frame ?context ?always ?owned ?by_name ?recursive ~allocates ~enter ~params body =
  let out = frame_ ?context ?always ?owned ?by_name ?recursive ~allocates ~enter ~params body in
  (* (under one that allocates nothing but ints no collection runs: Effects.func_steps, which the stress mode tests, NoStep) *)
  let out =
    if not (Lazy.force moving && allocates) then out
    else begin
      let found = Moves.audit ~params:(List.map fst params) ~always:(Option.value always ~default:[]) out in
      Moves.found := found;
      let out = hold_still !Moves.loose_in out in
      if Sys.getenv_opt "SNAKEHEAD_MOVE_AUDIT" <> None then
        List.iter (fun (what, name) -> Printf.eprintf "MOVES %s: %s: %s\n" !Moves.place name what) !Moves.found;
      (* (what this pass could not give a slot or a statement of its own: no collection runs while the function does, and
         tests/moves_test.py says that there is none in what it reads) *)
      if !Moves.found = [] then out else C.s (C.Decl ("const snakehead::Unrooted", "snk_still_", C.Brace [])) :: out
    end in
  if Lazy.force checked then tested_checks (quiet_checks out) else out
and frame_ ?(context = "") ?(always = []) ?(owned = []) ?(by_name = false) ?(recursive = false) ~allocates ~enter ~(params : (string * string) list) (body : C.stmt list) : C.stmt list =
  let m = Lazy.force mode in
  on_cycle := recursive;
  once_a_call := by_name && not recursive;
  Hashtbl.reset range_loops;
  let rec loops (x : C.stmt) =
    (match x.st with C.Decl (t, v, _) when starts "snakehead::RangeLoop" (String.trim t) -> Hashtbl.replace range_loops v () | _ -> ());
    List.iter loops (sub_stmts x) in
  List.iter loops body;
  let rec others (x : C.stmt) =
    (match x.st with
     | C.Decl (t, v, _) when not (starts "snakehead::RangeLoop" (String.trim t)) -> Hashtbl.remove range_loops v
     | C.ForEach (_, v, _, _) | C.WithGuard (_, _, Some v, _, _, _) -> Hashtbl.remove range_loops v
     | _ -> ());
    List.iter others (sub_stmts x) in
  List.iter others body;
  Hashtbl.reset parts;
  Hashtbl.reset whole_of;
  if m = Off then body
  else if m <> All && not allocates then no_step body
  else begin
    (* Safe points only where the function counts its depth: every call of such a function may
       raise RecursionError, so the lowering makes each its own statement, tested after it, and
       no temporary of the caller's lives only in a C++ expression across it (Lexpr). A function
       of stdlib/ that counts nothing may be called inside an expression, beside such a
       temporary; it has no safe point of its own, and what it calls of the program's code is a
       call that may raise, hoisted in its body as in any other. *)
    note_locals params body;
    let body = if allocates && enter then with_safe_points body else if List.exists stmt_collects body then hoist_all body else body in
    if m = Live && not (List.exists stmt_collects body) then no_step body  (* no collection runs under it *)
    else
    let start = body in
    let rec note_parts (x : C.stmt) =
      (match x.st with
       | C.Decl (_, n, C.Eq (C.Id v)) when n <> "" && n.[0] = '[' && is_held v ->
         String.sub n 1 (String.length n - 2) |> String.split_on_char ','
         |> List.iter (fun b ->
             let b = String.trim b in
             if not (List.mem b (Hashtbl.find_all parts v)) then begin Hashtbl.add parts v b; Hashtbl.add whole_of b v end)
       | _ -> ());
      List.iter note_parts (sub_stmts x) in
    List.iter note_parts body;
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
    (* The objects' storages that a statement makes one in: its own expressions, and the statements inside it *)
    let rec makes_in (e : C.expr) = match e with
      | C.Call (C.Lined (_, g), xs) -> makes_in (C.Call (g, xs))
      | C.Call (C.Dot (C.Id store, "make"), xs) when Hashtbl.mem stacks store -> store :: List.concat_map makes_in xs
      | C.Call (g, xs) -> makes_in g @ List.concat_map makes_in xs
      | C.Bin (_, a, b) | C.Index (a, b) -> makes_in a @ makes_in b
      | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> makes_in a
      | C.Cond (a, b, c) -> makes_in a @ makes_in b @ makes_in c
      | C.Braced (_, xs) -> List.concat_map makes_in xs
      | C.Id _ | C.Line _ | C.Rows _ -> [] in
    let makes_own (x : C.stmt) = if Hashtbl.length stacks = 0 then [] else List.concat_map makes_in (own_exprs x) |> List.sort_uniq compare in
    let rec makes (x : C.stmt) = makes_own x <> [] || List.exists makes (sub_stmts x) in
    let makes x = Hashtbl.length stacks > 0 && makes x in
    (* A local whose one value, from its declaration on, is an object in the function's frame: the object's storage has a slot,
       through which the collector traces its fields, and the pointer itself refers to no heap (Slot<stack<T>>). *)
    let in_frame = Hashtbl.create 4 and others = Hashtbl.create 16 in
    let rec stored_in_frame (e : C.expr) = match e with
      | C.Lined (_, e) -> stored_in_frame e
      | C.Call (C.Lined (_, g), xs) -> stored_in_frame (C.Call (g, xs))
      | C.Call (C.Id ("snakehead::in_frame" | "snakehead::init" | "snakehead::init_rooted"), x :: _) -> stored_in_frame x
      | C.Call (C.Dot (C.Id store, "make"), _) -> Hashtbl.mem stacks store
      | _ -> false in
    let rec another (e : C.expr) = match e with
      | C.Bin (op, C.Id v, r) when assigns op -> Hashtbl.replace others v (); another r
      | C.Un ("&", C.Id v) -> Hashtbl.replace others v ()
      | C.Call (g, xs) -> another g; List.iter another xs
      | C.Bin (_, a, b) | C.Index (a, b) -> another a; another b
      | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> another a
      | C.Cond (a, b, c) -> another a; another b; another c
      | C.Braced (_, xs) -> List.iter another xs
      | C.Id _ | C.Line _ | C.Rows _ -> () in
    let rec look (xs : C.stmt list) = List.iter (fun (x : C.stmt) ->
        List.iter another (own_exprs x);
        (match x.st with
         | C.Decl (_, v, C.Eq e) when stored_in_frame e -> Hashtbl.replace in_frame v ()
         | C.Decl (_, v, _) | C.ForEach (_, v, _, _) | C.WithGuard (_, _, Some v, _, _, _) -> Hashtbl.replace others v ()
         | C.TryGuard (_, hs, _, _) -> List.iter (fun (_, v, _) -> Option.iter (fun v -> Hashtbl.replace others v ()) v) hs
         | _ -> ());
        look (sub_stmts x)) xs in
    if m = Live && Hashtbl.length stacks > 0 then begin
      look body;
      Hashtbl.iter (fun v () -> if not (Hashtbl.mem others v) && not (List.mem_assoc v params) then Hashtbl.remove slots v) in_frame
    end;
    let every = Hashtbl.copy slots in   (* (all that may hold a reference) *)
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
          if context <> "" then needed ~params body else live_needed ~params ~names:(Hashtbl.mem slots) body in
        let kept = Hashtbl.create 16 and n' = ref 0 in
        let names = Hashtbl.fold (fun name (k, t) acc -> (k, name, t) :: acc) slots [] |> List.sort compare in
        List.iter (fun (_, name, t) ->
            (* a bound value: what the names bound to its parts read, or the range a loop runs over *)
            if all || keeps name t || Hashtbl.mem need name || Hashtbl.mem stacks name || is_held name || is_as name || List.mem name always then (Hashtbl.replace kept name (!n', t); incr n')) names;
        (kept, !n')
      end in
    let given = params in
    let params = List.filter (fun (p, _) -> Hashtbl.mem slots p) params in
    if n = 0 && (m <> Live || context <> "" || always <> []) then body
    else begin
      (* the names an except clause's or a with's lambda binds: inside it, not the local *)
      let hidden : (string, unit) Hashtbl.t = Hashtbl.create 4 in
      let current = ref slots in   (* the slots of the frame being made *)
      let slotted name = Hashtbl.mem !current name && not (Hashtbl.mem hidden name) in
      let hiding v f = match v with
        | None -> f ()
        | Some v -> Hashtbl.add hidden v (); let r = f () in Hashtbl.remove hidden v; r in
      let index name = fst (Hashtbl.find !current name) in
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
        match Hashtbl.find_opt every v with
        | Some (_, t) -> String.length t >= 20 && String.sub t 0 20 = "snakehead::RangeLoop"
        | None -> false in
      let written = written ~in_place in
      let rec ex (e : C.expr) : C.expr =
        match e with
        | C.Bin (op, (C.Id name as l), r) when assigns op && slotted name -> root (index name) (C.Bin (op, l, ex r))
        | C.Id _ | C.Line _ | C.Rows _ -> e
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
        let mentioned v m = if Lazy.force moving then Names.mem v m.names else mentioned v m in
        let rec go (xs : C.stmt list) = List.iter (fun (x : C.stmt) ->
            (match x.st with
             | C.Decl (_, n, C.Eq (C.Id v)) when is_held v && n <> "" && n.[0] = '[' -> ()   (* (its parts: mentions of it) *)
             | C.Decl (t, _, i) when String.contains t '&' ->
               let m = mentions_in (init_exprs i) in
               Hashtbl.iter (fun v _ -> if mentioned v m then Hashtbl.replace acc v ()) every
             | C.WithGuard (mg, _, _, _, _, _) -> let m = mentions_in [ mg ] in Hashtbl.iter (fun v _ -> if mentioned v m then Hashtbl.replace acc v ()) every
             | _ -> ());
            go (sub_stmts x)) xs in
        if clears then go body;
        acc in
      let clearable name =
        slotted name && not (Hashtbl.mem referred name) && not (Hashtbl.mem stacks name) && not (is_held name)
        && not (Hashtbl.mem kept_whole name) && not (is_as name) && not (List.mem name always) && not (in_place name)
        && snd (Hashtbl.find !current name) <> "snakehead::Int" in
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
            let made = List.filter slotted (makes_own x) in
            let x = match st ~later:after x with d :: _ when given -> [ d ] | x -> x in
            (* an object's storage is a slot from right before the object is made: of the many that the branches of a function
               have, a call fills few *)
            let x = List.map store made @ x in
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
      and one (x : C.stmt) = match blk ~later:true [ x ] with [ y ] -> y | ys -> { x with st = C.Block ys }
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
          (* a local declared with no initialiser is default-constructed (a new list), except a
             raw pointer, which holds nothing yet: its slot stays null *)
          let after = List.filter (fun v -> v <> name) (List.concat_map outs (init_exprs i)) |> List.map store in
          if slotted name && not (is_stack t) && (i <> C.NoInit || not (pointer t)) then d :: store name :: after else d :: after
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
            | Some v when Hashtbl.mem !current k -> [ C.s (C.ExprS (root (index k) (C.Id v))) ]
            | _ -> [] in
          let a = hiding v (fun () -> first @ blk a) in
          let c = blk c in
          [ { x with st = C.WithGuard (ex mg, t, v, a, c, l) } ]
        | _ -> [ x ] in
      let roots () =
        let types = Hashtbl.fold (fun _ (k, t) acc -> (k, t) :: acc) !current [] |> List.sort compare in
        C.s (C.ExprS (C.Call (C.Id "SNK_ROOTS", C.Id (if context <> "" then context else if enter then "depth_.context()" else "snakehead::ctx()")
                                                :: List.map (fun (k, t) -> C.Index (C.Id t, C.Id (string_of_int k))) types))) in
      let whole () =
      let head = roots () :: List.map (fun (p, _) -> store p) params in
      if m <> Live then head @ blk ~later:false body
      else begin
        (* "live": the frame is pushed before the first statement of the body in which a
           collection may run, so that a path that returns before it (a leaf) pushes none; the
           locals declared by then are stored as it is pushed. An object made in the function's frame, and a pointer
           declared with no value, whose slot must stay null until it has one, end that prefix. *)
        let rec split before = function
          | (x : C.stmt) :: rest
            when not (stmt_collects x) && not (makes x)
              && (match x.st with
                  | C.Decl (t, name, i) -> not (slotted name && i = C.NoInit && pointer t)
                  | _ -> true) -> split (x :: before) rest
          | rest -> (List.rev before, rest) in
        let before, rest = split [] body in
        let held = List.filter_map (fun (x : C.stmt) -> match x.st with
            | C.Decl (t, name, _) when slotted name && not (is_stack t) -> Some name
            | _ -> None) before in
        List.map valued before @ head @ List.map store held @ blk ~held:(List.map fst params @ held) ~later:false rest
      end in
      if not (clears && always = []) then (if n = 0 then start else whole ())
      else
        let is_stack_of name = Hashtbl.mem stacks name in
        let candidate name = Hashtbl.mem every name && not (is_stack_of name) && not (is_as name) in
        (* (a local that keeps what it holds until the function returns counts as one that something refers to) *)
        let refers name = Hashtbl.mem referred name || Hashtbl.mem kept_whole name in
        let calls x = but_points (fun () -> stmt_collects x) in
        let rec keeps (x : C.stmt) = match x.st with C.Decl (_, v, _) | C.ForEach (_, v, _, _) when Hashtbl.mem kept_whole v -> true | _ -> List.exists keeps (sub_stmts x) in
        (* (one declared in a block inside: its slot is there past the block's end) *)
        let heavy (x : C.stmt) = calls x || Hashtbl.length kept_whole > 0 && List.exists keeps (match x.st with C.ForEach _ -> [ x ] | _ -> sub_stmts x) in
        let declared xs = List.filter_map (fun (x : C.stmt) -> match x.st with C.Decl (_, v, _) when candidate v -> Some v | _ -> None) xs in
        let frames : (C.stmt * string list) list ref = ref [] and nulls = Hashtbl.create 8 in
        (* the locals that eager freeing gives back to the heap: a slot is never left with the old value *)
        let freed = Hashtbl.create 4 in
        let rec frees (e : C.expr) = match e with
          | C.Call (C.Id f, xs) ->
            if starts "snakehead::own::" f || f = "snakehead::drop" || f = "snakehead::replace" then
              List.iter (function C.Id v -> Hashtbl.replace freed v () | _ -> ()) xs;
            List.iter frees xs
          | C.Call (g, xs) -> frees g; List.iter frees xs
          | C.Bin (_, a, b) | C.Index (a, b) -> frees a; frees b
          | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> frees a
          | C.Cond (a, b, c) -> frees a; frees b; frees c
          | C.Braced (_, xs) -> List.iter frees xs
          | C.Id _ | C.Line _ | C.Rows _ -> () in
        let rec all_frees (xs : C.stmt list) = List.iter (fun x -> List.iter frees (own_exprs x); all_frees (sub_stmts x)) xs in
        all_frees body;
        let freed v = Hashtbl.mem freed v || in_place v || (match Hashtbl.find_opt every v with Some (_, "snakehead::Int") -> true | _ -> false) in
        (* A frame for [xs], the rest of a block, with the slots that it alone needs. [held]: the locals in scope there;
           [after]: what may run after the block, under which nothing collects but safe points of the function's own. *)
        let region ~held ~after xs =
          let need = but_points (fun () -> needed ~params:held (xs @ after)) in
          List.iter (fun v -> if refers v then Hashtbl.replace need v ()) held;
          (* (a value that something else refers to, and an object's storage, whatever the mentions) *)
          let rec inside (xs : C.stmt list) = match xs with
            | [] -> ()
            | x :: rest ->
              List.iter (fun v -> Hashtbl.replace need v ()) (makes_own x);
              (match x.st with
               | C.Decl (_, v, _) when Hashtbl.mem kept_whole v || (refers v && List.exists heavy rest) -> Hashtbl.replace need v ()
               | C.ForEach (_, v, _, a) when Hashtbl.mem kept_whole v || refers v && List.exists heavy a -> Hashtbl.replace need v ()
               | C.WithGuard _ -> Option.iter (fun k -> Hashtbl.replace need k ()) (List.assq_opt x !as_keys)
               | _ -> ());
              (match x.st with
               | C.If (_, a, d) -> inside a; inside d
               | C.TryGuard (a, hs, o, fin) -> inside a; List.iter (fun (_, _, h) -> inside h) hs; Option.iter inside o; Option.iter inside fin
               | C.WithGuard (_, _, _, a, c, _) -> inside a; inside c
               | _ -> inside (sub_stmts x));
              inside rest in
          inside xs;
          let mine = Hashtbl.create 8 in
          Hashtbl.iter (fun v kt -> if Hashtbl.mem need v then Hashtbl.replace mine v kt) every;
          if Hashtbl.length mine = 0 then xs
          else begin
            let was = !current in
            current := mine;
            Fun.protect ~finally:(fun () -> current := was) @@ fun () ->
            let held = List.filter (Hashtbl.mem mine) held in
            List.iter (fun v -> Hashtbl.replace nulls v ()) held;
            let names = Hashtbl.create 8 in
            Hashtbl.iter (fun v (k, _) -> Hashtbl.replace names k v) mine;
            let after = mentions_all after in
            (* (what the code after the block mentions is not let go of in it) *)
            let out = List.map store held @ blk ~held:(List.filter (fun v -> not (mentioned v after)) held) ~later:false xs in
            let out = unobserved ~names ~whole:(fun v -> refers v || is_as v || is_stack_of v) ~freed ~after out in
            (* the slots that are still written *)
            let written = Hashtbl.create 8 in
            let rec ex (e : C.expr) = match e with
              | C.Call (C.Id f, xs) ->
                (match root_index f, xs with
                 | Some _, [ _; C.Call (C.Id "snakehead::Int", []) ] | None, _ -> ()
                 | Some k, _ -> Hashtbl.replace written k ());
                List.iter ex xs
              | C.Call (g, xs) -> ex g; List.iter ex xs
              | C.Bin (_, a, b) | C.Index (a, b) -> ex a; ex b
              | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> ex a
              | C.Cond (a, b, c) -> ex a; ex b; ex c
              | C.Braced (_, xs) -> List.iter ex xs
              | C.Id _ | C.Line _ | C.Rows _ -> () in
            let rec stmts (xs : C.stmt list) = List.iter (fun x -> List.iter ex (own_exprs x); stmts (sub_stmts x)) xs in
            stmts out;
            let slots_of_frame = Hashtbl.fold (fun v _ acc -> v :: acc) mine [] in
            Hashtbl.filter_map_inplace (fun _ (k, t) -> if Hashtbl.mem written k then Some (k, t) else None) mine;
            (* (an emptied slot that nothing fills) *)
            let kept (x : C.stmt) = match x.st with
              | C.ExprS (C.Call (C.Id f, [ _ ])) when unroot_index f <> None -> Hashtbl.mem written (Option.get (unroot_index f))
              | C.ExprS (C.Call (C.Id f, [ _; C.Call (C.Id "snakehead::Int", []) ])) when root_index f <> None -> Hashtbl.mem written (Option.get (root_index f))
              | _ -> true in
            let head = roots () in
            frames := (head, slots_of_frame) :: !frames;
            head :: keep_stmts kept out
          end in
        (* The frames of a block: one before the first statement under which a collection may run, but where that is an if
           whose branches need one and nothing after it does: then one in each that needs it, with its own locals only.
           An object made in the function's frame has its slot in the frame of the branch that makes it, where nothing collects
           after the branch, or the branch leaves the function. *)
        let rec place ~held ~after (xs : C.stmt list) =
          if not (List.exists (fun x -> heavy x || makes x) xs) then xs
          else
            let rec split before = function
              | x :: rest when not (heavy x || makes x) -> split (x :: before) rest
              | rest -> (List.rev before, rest) in
            let before, rest = split [] xs in
            let framed_here () = before @ region ~held:(held @ declared before) ~after rest in
            let stays b = List.exists keeps b || List.exists makes b in
            match rest with
            | ({ C.st = C.If (c, a, d); _ } as x) :: rest
              when not (but_points (fun () -> collects c)) && makes_own x = []
                && (let on = List.exists heavy rest in
                    let ok b = leaves b || (not on || not (List.exists heavy b)) && (not (stays b) || not (List.exists stmt_collects (rest @ after))) in
                    ok a && ok d) ->
              let held = held @ declared before in
              let arm b = place ~held ~after:(rest @ after) b in
              let a = arm a in
              let d = arm d in
              before @ { x with C.st = C.If (c, a, d) } :: place ~held ~after rest
            | ({ C.st = C.Block a; _ } as x) :: rest when not (List.exists (fun x -> heavy x || makes x) rest)
                                                               && not (stays a && List.exists stmt_collects (rest @ after)) ->
              let held = held @ declared before in
              before @ { x with C.st = C.Block (place ~held ~after:(rest @ after) a) } :: rest
            | _ -> framed_here () in
        match
          let params = List.map fst given in
          let calls = List.exists calls body in
          let out = place ~held:params ~after:[] body in
          let bare = !frames = [] && not calls && Lazy.force checked in
          let all = Hashtbl.fold (fun v _ s -> Names.add v s) every Names.empty in
          let out = points_given ~all ~candidate ~params ~rooted:(fun x -> Option.value (List.assq_opt x !frames) ~default:[]) ~bare
              ~always:(fun v -> (v = "this" && not calls) || refers v) ~null:(Hashtbl.mem nulls) out in
          let out = keep_stmts without_roots out in
          if !frames = [] && not calls then no_step out else out
        with
        | out -> out
        | exception Framed -> if n = 0 then start else whole ()
    end
  end
