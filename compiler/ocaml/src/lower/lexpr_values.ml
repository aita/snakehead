(* SPDX-License-Identifier: MIT *)
(* Expressions (Lexpr): the C++ of ints (a machine integer, a snakehead::Int), values, tests, items, stores and the
   operations of dynamic code. *)

open Hir
open Cnames
open Lctx
open Temps
module C = Cppgen.Cpp
module An = Analysis

(* -- integers --------------------------------------------------------------------- *)

(* A name, a constant, or a sum of them: no matter when it is evaluated *)
let rec still (x : expr) = match x.e with
  | Local _ | Int _ | None_ | Const _ -> true
  | Arith ((Syntax.Ast.Add | Syntax.Ast.Sub), a, b) -> x.ty = TInt && still a && still b
  | Neg a -> x.ty = TInt && still a
  | _ -> false
(* A sum of lists, one of them a slice, with every operand still: what each part takes (the list, its bounds), and
   the call that made one of the slices *)
let joined_parts (x : expr) =
  let made = ref None in
  let none (at : expr) = { at with e = None_; ty = TNone } in
  let rec go (e : expr) rest = match e.e with
    | Arith (Syntax.Ast.Add, a, b) when equal_ty a.ty x.ty && equal_ty b.ty x.ty -> go a (go b rest)
    | Call (Builtin ({ info = { bcall = CMethod "slice"; _ }; _ } as b), [ from; lo; hi ], _)
      when equal_ty from.ty x.ty && List.for_all still [ from; lo; hi ] ->
      made := Some b;
      from :: lo :: (if hi.e = Int (Syntax.Int_mode.max_value ()) then none hi else hi) :: rest
    | Local _ | Const _ -> e :: none e :: none e :: rest
    | _ -> raise Not_found in
  match (x.ty, x.e) with
  | TList _, Arith (Syntax.Ast.Add, _, _) -> (
    match go x [] with
    | args -> Option.map (fun b -> (b, args)) !made
    | exception Not_found -> None)
  | _ -> None

(* Literal-only and constant int arithmetic (the lowering folds the first and
   prints the second with std::int64_t). *)
let rec mentions_const (x : expr) =
  match x.e with
  | Const _ -> true
  | Neg a -> mentions_const a
  | Arith (_, a, b) -> mentions_const a || mentions_const b
  | _ -> false

(* Literal arithmetic whose every intermediate value fits in C++'s int, so it can
   be printed as written. *)
let rec fits_int (x : expr) =
  let small v = Int64.compare v 2147483647L <= 0 && Int64.compare v (-2147483647L) >= 0 in
  match (x.e, Semantic.Types.const_value x) with
  | Int n, _ -> small n
  | Neg a, Some v -> small v && fits_int a
  | Arith (_, a, b), Some v -> small v && fits_int a && fits_int b
  | _ -> false

(* An item of a display that is a constant and no object of its own *)
let rec constant_item (x : expr) = match x.e with
  | None_ | Int _ | Float _ | Bool _ -> true
  | Neg { e = Int _ | Float _; _ } -> true
  | Widen y | ToUnion (_, y) | Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> constant_item y
  | _ -> false

let binop_text = function
  | Syntax.Ast.Add -> "+" | Sub -> "-" | Mult -> "*" | Div -> "/" | Mod -> "%" | BitOr -> "|" | BitAnd -> "&" | BitXor -> "^"
  | _ -> "?"

let cmp_text = function
  | Syntax.Ast.Eq -> "==" | NotEq -> "!=" | Lt -> "<" | LtE -> "<=" | Gt -> ">" | GtE -> ">=" | _ -> "?"

(* -- expressions ------------------------------------------------------------------ *)

let self_expr fx =
  match (fx.self_via, fx.self_cls) with
  | Some n, _ -> C.Id n
  | None, Some c when c.value -> C.Un ("*", C.Id "this")
  | None, _ -> C.Id "this"

(* a member of self: the member itself, or through a closure's captured self *)
let self_member fx n =
  match (fx.self_via, fx.self_cls) with
  | Some v, Some c when c.value -> C.Dot (C.Id v, n)
  | Some v, _ -> C.Arrow (C.Id v, n)
  | None, Some { tparams = _ :: _; base = Some { origin = Some _; _ }; _ } -> C.Arrow (C.Id "this", n)   (* a member of a dependent base *)
  | None, _ -> if Hashtbl.mem fx.shadow n then C.Arrow (C.Id "this", n) else C.Id n

(* A class above the object [o]'s, as the object's class names it (Box<Int> for Box) *)
let seen_by (o : expr) (k : cls) = match o.ty with TClass c | TOptional (TClass c) -> as_seen_from c k | _ -> k

(* A field of an object, to read or to write ([write]). A field that may be read before it is
   set (cls.maybe_unset, Semantic.Unset) goes through the runtime: snakehead::get_field checks that
   it is set (CPython's AttributeError), snakehead::set_field records that it is. *)
let field_cpp ?(write = false) ?(update = false) fx (obj : C.expr) (objh : expr) (f : field) =
  let write = if write then `Write else if update then `Update else `Read in
  let n = Semantic.Names.cpp f.fname in
  let checked = match objh.ty with
    | TClass c when not c.value -> bit_field c f.fname
    | _ -> None in
  match protocol_of objh.ty with
  | Some p when proto_checked_attr p f.fname ->
    (* through a Protocol a bound class may leave the field unset in (item 6): the
       Protocol's P_n_(o) gives the field with its set bit, tested by snakehead::proto_get *)
    let at = C.Call (C.Id (qualify p.cmod (Semantic.Names.join (Semantic.Names.cpp p.cname) (n ^ "_"))), [ obj ]) in
    if write = `Write then C.Call (C.Id "snakehead::proto_set", [ at ])
    else C.Call (C.Id "snakehead::proto_get", [ at; C.Id (c_string f.fname) ])
  | _ ->
  match checked with
  | Some (g, bit) ->
    (* a generic class's own field: its instance's struct (Box<snakehead::Int>) *)
    let cn = match objh.ty with TClass c -> cls_cpp (as_seen_from c g) | _ -> cls_cpp g in
    let member = C.Id ("&" ^ cn ^ "::" ^ n) and bits = C.Id ("&" ^ cn ^ "::fields_set_") and bit = C.Id (string_of_int bit) in
    (* a write also stamps it in the object's order of first assignments (Semantic.Unset) *)
    let order = match Semantic.Unset.order_index g f.fname with
      | Some i -> [ C.Id ("&" ^ cn ^ "::fields_order_"); C.Id (string_of_int i) ]
      | None -> [] in
    let attr = C.Id (c_string f.fname) in
    if write = `Write then C.Call (C.Id "snakehead::set_field", [ obj; member; bits; bit ] @ order)
    else if is_defaultable g f.fname then
      (* a field some class gives a class default (Hir.defaultable): its set bit or its default
         bit; an update in place records it as set *)
      let words = C.Id (string_of_int (default_words g)) in
      if write = `Update then C.Call (C.Id "snakehead::touch_field", [ obj; member; bits; bit; words; attr ] @ order)
      else C.Call (C.Id "snakehead::get_field_d", [ obj; member; bits; bit; words; attr ])
    else C.Call (C.Id "snakehead::get_field", [ obj; member; bits; bit; attr ])
  | None ->
    let place = match objh.e with
      | Self -> self_member fx n
      | _ -> (match objh.ty with TClass c when c.value -> C.Dot (obj, n) | _ -> C.Arrow (obj, n)) in
    Keep.note place (match f.fty, objh.ty with
        | _, TClass c when c.value -> Keep.Other
        | (TInt | TFloat | TBool | TFixed _), _ -> Keep.Number
        | (TClass { value = false; chost = None; _ } | TList _ | TDict _ | TStr), _ -> Keep.Reference
        | _ -> Keep.Other);
    place

(* In a program with threads (T7, SPEC.md 5.3) each read of a field, a module variable or a cell a
   closure shares is one atomic read (snakehead::load), and each store one atomic store
   (snakehead::store): of a word, or under the object's lock. A read gives a value, so that what
   was tested is what is used. Otherwise the member itself, and an assignment. *)
let loaded (c : C.expr) = if Syntax.Threads.atomic_fields () then C.Call (C.Id "snakehead::load", [ c ]) else c
(* One word of a field of several, which is read by itself (self.pos.x): that is of one moment as it is, where all of it, [whole], takes
   a question or the object's lock. [part]: that word of what it is given. *)
let is_word = function
  | TInt | TFloat | TBool | TFixed _ | TStr | TList _ | TDict _ | TClass { value = false; chost = None; _ } -> true
  | _ -> false
let loaded_part (ty : ty) (whole : C.expr) (part : C.expr -> C.expr) = match whole with
  | C.Call (C.Id "snakehead::load", [ place ]) when is_word ty -> loaded (part place)
  | _ -> part whole
let loaded_global (c : C.expr) = if Syntax.Threads.atomic_fields () then C.Call (C.Id "snakehead::load_global", [ c ]) else c
(* (of a variable that no started thread's code touches: a checked build tests that) *)
let loaded_var (v : var) (c : C.expr) =
  if Syntax.Threads.atomic_fields () && Semantic.Thread_vars.is_own v then C.Call (C.Id "snakehead::load_own_global", [ c ]) else loaded_global c

(* (holder: the object whose field the target is, a name that may be written again, when what is
   stored may refer to an object: its header says at once whether other threads reach it, and if
   none does the store is a plain one) *)
(* (refs: it may refer to an object) *)
let stores ?holder ?(refs = false) (target : C.expr) (cv : C.expr) =
  let set_field = match target with C.Call (C.Id "snakehead::set_field", _) -> true | _ -> false in
  if not (Syntax.Threads.atomic_fields ()) && not (refs && Syntax.Threads.marked_stores ()) then C.ExprS (C.Bin ("=", target, cv))
  else match (target, holder) with
    | C.Call (C.Id "snakehead::set_field", args), _ -> C.ExprS (C.Call (C.Id "snakehead::store_set_field", cv :: args))
    | _, Some h -> C.ExprS (C.Call (C.Id "snakehead::store", [ h; target; cv ]))
    | _ -> C.ExprS (C.Call (C.Id "snakehead::store", [ target; cv ]))
(* A store into a field of an object that no other thread reaches (Semantic.Thread_types): the barrier of the thread's own
   mark, and a plain store *)
let stores_own (ty : ty) (target : C.expr) (cv : C.expr) =
  if holds_references ty then C.ExprS (C.Call (C.Id "snakehead::store_own", [ target; cv ])) else C.ExprS (C.Bin ("=", target, cv))
let stores_global (target : C.expr) (cv : C.expr) =
  if Syntax.Threads.atomic_fields () then C.ExprS (C.Call (C.Id "snakehead::store_global", [ target; cv ])) else C.ExprS (C.Bin ("=", target, cv))

(* A field as a value read ([field_cpp]'s member): of a value class's value, which is this
   thread's copy, the member. *)
let field_read fx (obj : C.expr) (objh : expr) (f : field) =
  let c = field_cpp fx obj objh f in
  match objh.ty with
  | TClass c' when c'.value -> (match c with C.Dot (o, n) when o == obj -> loaded_part f.fty o (fun o -> C.Dot (o, n)) | _ -> c)
  | _ when Semantic.Thread_types.own_field objh.ty f -> c | _ -> loaded c

(* The test before a read of a field that may be unset (Effects.checked, as field_cpp's): set,
   or given its class default; through a Protocol, its set bit. False leaves CPython's
   AttributeError pending. [obj] is read again by field_cpp. *)
let field_test (obj : C.expr) (objh : expr) (f : field) =
  let attr = C.Id (c_string f.fname) in
  match protocol_of objh.ty with
  | Some p when proto_checked_attr p f.fname ->
    let at = C.Call (C.Id (qualify p.cmod (Semantic.Names.join (Semantic.Names.cpp p.cname) (Semantic.Names.cpp f.fname ^ "_"))), [ obj ]) in
    C.Call (C.Id "snakehead::proto_ready", [ at; attr ])
  | _ ->
    match objh.ty with
    | TClass c when not c.value -> (
      match bit_field c f.fname with
      | Some (g, bit) ->
        let cn = cls_cpp (as_seen_from c g) in
        let bits = C.Id ("&" ^ cn ^ "::fields_set_") and bit = C.Id (string_of_int bit) in
        if is_defaultable g f.fname then
          C.Call (C.Id "snakehead::field_readable_ok", [ obj; bits; bit; C.Id (string_of_int (default_words g)); attr ])
        else C.Call (C.Id "snakehead::field_set_ok", [ obj; bits; bit; attr ])
      | None -> internal "field %s: tested, but it has no set bit" f.fname)
    | _ -> internal "field %s: tested, but not of a class" f.fname

(* None where it is a null pointer *)
let none_pointer = C.Lined (C.mark_none, C.Id "nullptr")

(* The address of member [k] of the union [c], of the type [t], which holds it *)
let held_member (t : ty) k c =
  let read = C.Call (C.Id (Printf.sprintf "std::get_if<%d>" k), [ C.Un ("&", c) ]) in
  match t with
  | TUnion [ other; TNone ] when other <> TNone && k = 0 -> C.Lined (C.mark_optional, read)
  | _ -> read
(* ... and its value *)
let held_value (t : ty) k c =
  match open_optional t with
  | Some v -> C.Call (C.Id ("snakehead::value_of<" ^ cty v ^ ">"), [ c ])
  | None -> C.Un ("*", held_member t k c)

(* C++ that may be evaluated twice, with the same value and no effect: a name, a member of one,
   a field read through the runtime's accessors of such. *)
let rec rereadable (c : C.expr) =
  match c with
  | C.Id _ -> true
  | C.Arrow (x, _) | C.Dot (x, _) | C.Lined (_, x) -> rereadable x
  | C.Call (C.Id ("snakehead::get_field" | "snakehead::get_field_d" | "snakehead::proto_get"), xs) -> List.for_all rereadable xs
  | C.Call (C.Id f, xs) when String.ends_with ~suffix:"_" f && not (String.contains f '<') -> List.for_all rereadable xs   (* a Protocol's P_n_(o) *)
  | _ -> false

(* hasattr()'s test of a field that is always set (Hir.has_field_static), with nothing else to test *)
let static_true (x : expr) = match x.e with HasField (y, f, false) -> has_field_static y f | _ -> false

(* The C++ type an int expression was printed with: it decides where
   snakehead::Int(...), .value() or static_cast<double> is needed, and the type of a
   temporary that holds it. Each lowering returns the kind of what it emitted. *)
type ik =
  | KLit  (** a literal of C++ int (or literal arithmetic that fits it) *)
  | KRaw  (** a machine integer (Cnames.raw_int: std::int64_t, or std::int32_t for an int of 32 bits): a range() counter, a constant, a host function's result *)
  | KInt  (** snakehead::Int *)
  | KLow  (** std::uint64_t: the low 64 bits of an int, which wrapping arithmetic keeps (llow); only an
              operand of such arithmetic, never a value lexpr_k gives *)
  | KNone  (** not an int *)

(* o.name(args) whose arguments may store another method (Check_attributes.stored_call): the attribute is held, then called. Where it is a method of
   the object's class, as nearly always, the object is held in its place, and the method called as in any other call; "keep:NAME" and
   "callkept:NAME" are operations of the C++ alone, made here *)
let kept_method (b : stmt list) : stmt list option =
  match b with
  | [ ({ s = Assign (f, ({ e = Call (Builtin ({ bk = Dyn look; _ } as held), o :: more, _); _ } as x)); _ } as s1);
      ({ s = Assign (r, ({ e = Call (Builtin ({ bk = Dyn "call"; _ } as called), ({ e = Local g; _ } :: _ as args), order); _ } as y)); _ } as s2) ]
    when f == g && f.vglobal = None && not f.boxed ->
    let name = match more with
      | [] when String.starts_with ~prefix:"getattr:" look -> Some (String.sub look 8 (String.length look - 8))
      | [ { e = Call (Builtin { bk = AnyBox; _ }, [ { e = Str n; _ } ], _); _ } ] when look = "builtin:method_held" -> Some n
      | _ -> None in
    (match name with
     | Some n when not (String.starts_with ~prefix:"__" n) ->
       Some [ { s1 with s = Assign (f, { x with e = Call (Builtin { held with bk = Dyn ("keep:" ^ n) }, [ o ], [ 0 ]) }) };
              { s2 with s = Assign (r, { y with e = Call (Builtin { called with bk = Dyn ("callkept:" ^ n) }, args, order) }) } ]
     | _ -> None)
  | _ -> None

(* list(range(a, b, k)), checked as a comprehension whose loop appends its own variable: the body with one call of the
   runtime in the loop's place, snakehead::dyn::range_list where dynamic code tests first that a list can hold them
   (Check_control.range_room: the bounds held, then the test).
   [None for _ in range(n)] likewise, of a constant: list<T>::same, one allocation. As the loop, it raises nothing, and a list that
   the memory cannot hold ends the program. *)
let listed_range (b : stmt list) (into : var) : stmt list option =
  let listed ~fails name a k z =
    (* (an int past 62 bits would be written as an Int) *)
    let step = mk (Int k) (if Int64.abs k < 0x2000000000000000L && k <> Int64.min_int then TInt else TFixed I64) a.loc in
    Semantic.Builtin_facts.(call_rt (runtime ~fails ~allocates:(Some "allocates a list") (CFunc name)) into.vty a.loc [ a; z; step ]) in
  (* (a range read backwards from the end of an int of a fixed size: its bound past the last value would wrap, and the loop counts) *)
  let wraps (a : expr) = (not !Syntax.Int_mode.bigint) && (match a.e with Call (Builtin { bk = RangeLast; _ }, _, _) -> true | _ -> false) in
  let loop (made : stmt) (s : stmt) = match made.s, s.s with
    | Assign (c, { e = ListLit []; _ }), ForRange (v, a, z, k, [ { s = ExprStmt { e = Call (Builtin { bk = Append; _ }, [ { e = Local c'; _ }; { e = Local v'; _ } ], _); _ }; _ } ])
      when c == into && c' == c && v' == v && c.vty = TList TInt && v.vty = TInt && not (c.boxed || v.boxed || wraps a) -> Some (a, z, k)
    | _ -> None in
  let same (made : stmt) (s : stmt) = match made.s, s.s with
    | Assign (c, { e = ListLit []; _ }), ForRange (v, { e = Int 0L; _ }, z, 1L, [ { s = ExprStmt { e = Call (Builtin { bk = Append; _ }, [ { e = Local c'; _ }; x ], _); _ }; _ } ])
      when c == into && c' == c && z.ty = TInt && constant_item x && not (c.boxed || v.boxed) ->
      let name = cty into.vty ^ Shadow.same in
      Some { made with s = Assign (into, Semantic.Builtin_facts.(call_rt (runtime ~allocates:(Some "allocates a list") (CFunc name)) into.vty z.loc [ z; x ])) }
    | _ -> None in
  match b with
  | [ made; s ] when same made s <> None -> Option.map (fun s -> [ s ]) (same made s)
  | [ made; ({ s = Assign _; _ } as p); ({ s = Assign _; _ } as q); ({ s = If _; _ } as room); s ] when same made s <> None ->
    Option.map (fun s -> [ p; q; room; s ]) (same made s)
  | [ made; s ] ->
    Option.map (fun (a, z, k) -> [ { made with s = Assign (into, listed ~fails:false "snakehead::range_list" a k z) } ]) (loop made s)
  | [ made; { s = Assign (p, a); _ }; { s = Assign (q, z); _ }; { s = If _; _ }; s ] ->
    (match loop made s with
     | Some ({ e = Local p'; loc; _ }, { e = Local q'; _ }, k) when p' == p && q' == q && p.vname = Semantic.Context.Hidden.part "range_start" loc ->
       Some [ { made with s = Assign (into, listed ~fails:true "snakehead::dyn::range_list" a k z) } ]
     | _ -> None)
  | _ -> None

(* ... of a comprehension whose statements stand before the one that takes its list (self.xs = [None for _ in range(n)]), at the start of a
   block: what they become, and the rest of the block. A loop that the program wrote keeps its variable, which may be read after it. *)
let listed_first (b : stmt list) : (stmt list * stmt list) option =
  let loop (s : stmt) = match s.s with ForRange _ -> true | _ -> false in
  match b with
  | ({ s = Assign (into, { e = ListLit []; _ }); _ } as made) :: rest when Semantic.Context.Hidden.is_comp into.vname ->
    let taken parts rest = Option.map (fun b -> (b, rest)) (listed_range (made :: parts) into) in
    (match rest with
     | s :: rest when loop s -> taken [ s ] rest
     | p :: q :: room :: s :: rest when loop s -> taken [ p; q; room; s ] rest
     | _ -> None)
  | _ -> None

(* The list that a loop walks, each round of which appends to [into]: a comprehension's with no condition, or one written so. [into], which is
   [] before it, gets as many, and has their room from the start. (Only a hint: where the loop gives another number, the list is longer
   or shorter than that.) *)
let walked (into : var) (loop : stmt) : expr option =
  let plain (x : expr) = match x.e with
    (* (not the list itself, [for x in g: g.append(x)], which has no value where it is made) *)
    | Local v -> v != into && not v.boxed && not v.vmaybe && v.vforward = None
    | Field ({ e = Self | Local { boxed = false; vmaybe = false; vforward = None; vglobal = None; _ }; ty = TClass c; _ }, _, _) -> not c.value
    | _ -> false in
  let given (s : stmt) = match s.s with ExprStmt { e = Call (Builtin { bk = Append; _ }, { e = Local c; _ } :: _, _); _ } -> c == into | _ -> false in
  let leaves = ref false in
  let of_loop (xs : expr) body =
    List.iter (iter_stmt (fun (s : stmt) -> match s.s with Break | Continue | Return _ | Raise _ | Yield _ -> leaves := true | _ -> ())) body;
    if List.exists given body && not !leaves && plain xs && not (Semantic.Effects.has_checked_read xs) then Some xs else None in
  if into.boxed then None
  else match loop.s with
    | ForList (_, xs, body) -> (match xs.ty with TList _ -> of_loop xs body | _ -> None)
    | ForIter (_, xs, body) ->
      let xs = match xs.e with Call (Builtin { bk = AnyBox | Dyn "iter"; _ }, [ a ], _) -> a | _ -> xs in
      (match xs.ty with TAny | TList _ -> of_loop xs body | _ -> None)
    | _ -> None

let int_k (e : expr) = match e.ty with TInt | TLiteral (TInt, _) -> KInt | _ -> KNone

(* ... of a field read: a std::int64_t where every value stored in it is proven to be a small int (Semantic.Field_ranges) *)
let field_k (e : expr) (c : cls) (f : field) = if Semantic.Field_ranges.is_machine c f then KRaw else int_k e

(* An int as a std::int64_t: a snakehead::Int's value (which must fit: proven by I2's ranges) *)

(* C9b (docs/design/integers.md 2.7): whether an int expression is proven to be a 64-bit value
   by I2's ranges in the function being lowered, so that it is computed as a std::int64_t *)
let machine64 (place : Analysis.placement) (x : expr) =
  !Syntax.Int_mode.bigint && x.ty = TInt
  && Semantic.Ranges.within Semantic.Ranges.i64_lo Semantic.Ranges.i64_hi (Semantic.Ranges.of_expr (Lazy.force place.ranges) x)

(* ... and proven to fit 128 bits: a sum or a product of two 64-bit values, computed as a
   snakehead::i128 and made an int once (section 3) *)
let machine128 (place : Analysis.placement) (x : expr) =
  !Syntax.Int_mode.bigint && x.ty = TInt
  && Semantic.Ranges.width (Semantic.Ranges.of_expr (Lazy.force place.ranges) x) <> Semantic.Ranges.Tagged

(* A machine integer [c] whose range [r] I2 proved, at [line]: itself, or with -X assert-ranges
   [exact] (the same operation on snakehead::Int, an int of any size) checked against the range
   (snakehead::proven) *)
let proven_bounds (r : Semantic.Ranges.range) =
  match (r.lo, r.hi) with
  | Fin lo, Fin hi -> (
    match (Syntax.Bigint.to_int64 lo, Syntax.Bigint.to_int64 hi) with
    | Some lo, Some hi -> Some (lo, hi)
    | _ -> None)
  | _ -> None

let proven ~line (r : Semantic.Ranges.range) c exact =
  match proven_bounds r with
  | Some (lo, hi) when !Syntax.Int_mode.assert_ranges ->
    C.Call (C.Id "snakehead::proven", [ exact; C.Id (int_literal lo); C.Id (int_literal hi); C.Id (string_of_int (Syntax.Ast.line_written line)) ])
  | _ -> c

(* An int past the small ints (big integers on): a constant with a Big's layout in the program's data
   (bigint.hpp, Constant), read as a word; its digits are the compiler's limbs, 30 bits each
   as the runtime's. *)
let big_literal (b : Syntax.Bigint.t) =
  let n = Array.length b.mag in
  let digits = String.concat ", " (Array.to_list (Array.map (fun d -> Printf.sprintf "%du" d) b.mag)) in
  Printf.sprintf "([]() noexcept { static constexpr snakehead::bigint::Constant<%d> k{&snakehead::bigint::Big::gc_type, %d, %d, {%s}}; return snakehead::bigint::constant_int(k); }())"
    n n (if b.sign < 0 then -n else n) digits

(* A constant that fits 64 bits but not a small int (big integers on): the program's one big int of that value
   (snakehead::int_constant), which reading makes no other of; [text], its machine integer. Its kind is KInt. *)
let const_prefix = "snakehead::int_constant<"
 let const_suffix = ">()"
let int_constant text = C.Id (const_prefix ^ text ^ const_suffix)
let rec machine_constant (c : C.expr) =
  match c with
  | C.Lined (id, a) -> Option.map (fun a -> C.Lined (id, a)) (machine_constant a)
  | C.Id s when String.starts_with ~prefix:const_prefix s ->
    let n = String.length const_prefix in
    Some (C.Id (String.sub s n (String.length s - n - String.length const_suffix)))
  | _ -> None

(* ... the machine integer again, where one is wanted: a constant's own declaration, a comparison *)
let unconst (c, k) = match (if k = KInt then machine_constant c else None) with Some c -> (c, KRaw) | None -> (c, k)

let past_small (e : expr) =
  if not !Syntax.Int_mode.bigint || e.ty <> TInt then None
  (* (its exact value, also where one on the way to it passes 64 bits: 2**63 - 1) *)
  else match Option.bind (Semantic.Types.const_big e) Syntax.Bigint.to_int64 with
    | Some v when Int64.compare v 0x3FFFFFFFFFFFFFFFL > 0 || Int64.compare v (-0x4000000000000000L) < 0 -> Some v
    | _ -> None

(* k where n is 2**k *)
let bits_of n = List.find_opt (fun k -> Int64.shift_left 1L k = n) (List.init 62 Fun.id)

let rec to64 c k = match unconst (c, k) with
  | C.Call (C.Id "snakehead::small", [ c ]), KInt -> c
  (* (one of two, of which one is a machine integer: each by itself) *)
  | C.Cond (t, (C.Call (C.Id "snakehead::small", _) as a), b), KInt | C.Cond (t, a, (C.Call (C.Id "snakehead::small", _) as b)), KInt ->
    C.Cond (t, to64 a KInt, to64 b KInt)
  | c, KInt -> C.Call (C.Dot (c, "value"), [])
  | c, _ -> c

(* The int expression [x], lowered to [c] of kind [k], where a snakehead::Int is wanted: a machine
   integer proven to be in the small range is made one without the test for it (snakehead::small);
   any other converts where it goes, as C++ does. Not with -X assert-ranges. *)
let int_value (place : Analysis.placement) (x : expr) (c, k) =
  if k = KRaw && !Syntax.Int_mode.bigint && (not !Syntax.Int_mode.assert_ranges) && x.ty = TInt && Semantic.Types.const_value x = None
     && Semantic.Ranges.in_small (Semantic.Ranges.of_expr (Lazy.force place.ranges) x)
  then (C.Call (C.Id "snakehead::small", [ c ]), KInt)
  else (c, k)

let as_int_k c k = if k = KInt then c else C.Call (C.Id "snakehead::Int", [ c ])

let small_int v = Int64.compare v 2147483647L <= 0 && Int64.compare v (-2147483647L) >= 0

let masked_shift = Semantic.Types.masked_shift

(* a shift's count that is a constant and not negative *)
let low_shift (n : expr) =
  match Semantic.Types.const_value n with
  | Some k when Semantic.Types.const_exact n && Int64.compare k 0L >= 0 -> Some k
  | _ -> None

(* `E & m` of a constant mask m from 0 to 2**64 - 1, or `E % 2**k`, which is `E & (2**k - 1)` of a
   negative E too: E and the mask, where only E's low 64 bits are read (docs/design/integers.md
   section 9). Not where E is a machine integer already, nor where the operation is tested ((x << n)
   & m of a count known when it runs has a form of its own, which can raise), nor with -X assert-ranges, which computes
   every step on an int of any size. *)
let low_mask (place : Analysis.placement) (e : expr) =
  let module B = Syntax.Bigint in
  let mask (m : expr) = if Semantic.Types.int_folded m then Semantic.Types.const_big m else None in
  let wide x = Semantic.Types.const_big x = None && not (machine64 place x) in
  let keep x m = if wide x && B.sign m >= 0 && B.compare m (B.pow2 64) < 0 then Some (x, m) else None in
  if (not !Syntax.Int_mode.bigint) || !Syntax.Int_mode.assert_ranges || e.ty <> TInt || Semantic.Types.int_folded e || Semantic.Effects.arith_tested e then None
  else match e.e with
    | Arith (Syntax.Ast.BitAnd, a, b) when a.ty = TInt && b.ty = TInt -> (
      match (mask a, mask b) with
      | None, Some m -> keep a m
      | Some m, None -> keep b m
      | _ -> None)
    | Arith (Syntax.Ast.Mod, a, b) when a.ty = TInt && b.ty = TInt -> (
      match mask b with
      | Some m when B.sign m > 0 && B.is_zero (B.logand m (B.pred m)) -> keep a (B.pred m)
      | _ -> None)
    | _ -> None

(* The operations whose result's low 64 bits need only their operands' low 64 bits: `~x` is
   `x ^ -1`, and `x << n` counts for a constant n that is not negative. *)
let low_step (x : expr) =
  x.ty = TInt
  && match x.e with
  | Arith (Syntax.Ast.(Add | Sub | Mult | BitAnd | BitOr | BitXor), a, b) -> a.ty = TInt && b.ty = TInt
  | Arith (Syntax.Ast.LShift, a, n) -> a.ty = TInt && low_shift n <> None
  | Neg a -> a.ty = TInt
  | _ -> false

(* a constant of 64 bits *)
let constant64 (y : expr) =
  if y.ty = TInt && Semantic.Types.int_folded y then Option.bind (Semantic.Types.const_big y) Syntax.Bigint.to_int64 else None
let positive_constant (b : expr) = match constant64 b with Some k -> Int64.compare k 0L > 0 | None -> false
let rec read_only (y : expr) =
  match y.e with
  | Int _ | Local _ | Const _ | Self -> not (Semantic.Effects.expr_fails y)
  | Field (o, _, _) | Widen o | Neg o -> (not (Semantic.Effects.expr_fails y)) && (not (Semantic.Effects.has_checked_read y)) && read_only o
  | Call (Builtin { bk = Len; _ }, [ o ], _) -> (match o.ty with TList _ | TStr | TBytes | TDict _ | TSet _ -> read_only o | _ -> false)
  | Arith (Syntax.Ast.(Add | Sub | Mult | BitAnd | BitOr | BitXor), a, b) -> a.ty = TInt && b.ty = TInt && read_only a && read_only b
  | Arith (Syntax.Ast.(FloorDiv | Mod), a, b) -> a.ty = TInt && positive_constant b && read_only a
  | _ -> false

(* An operation on machine integers whose result may leave 64 bits: + - *, and // and % by a positive constant.
   An expression with several of them is computed in 64 bits, each with its overflow test, and in ints of any
   size from where one fails (snakehead::Wide, docs/design/integers.md section 3). Its other operands are read
   where they stand: a call among them could run a collection while the C++ expression alone holds a big int. *)
let rec wide_step (place : Analysis.placement) (x : expr) =
  let operand y = wide_step place y || constant64 y <> None || (machine64 place y && read_only y) in
  !Syntax.Int_mode.bigint && (not !Syntax.Int_mode.assert_ranges) && x.ty = TInt && (not (Semantic.Types.int_folded x)) && (not (machine64 place x))
  && match x.e with
  | Arith (Syntax.Ast.(Add | Sub | Mult), a, b) -> operand a && operand b
  | Arith (Syntax.Ast.(FloorDiv | Mod), a, b) -> positive_constant b && operand a
  | _ -> false

(* ... whose value is an int, where more than one operation gains by it *)
let wide_tree place (x : expr) =
  wide_step place x && match x.e with Arith (_, a, b) -> wide_step place a || wide_step place b | _ -> false

(* ... // or % of one, whose result is a machine integer *)
let wide_rest place (x : expr) =
  x.ty = TInt && (not !Syntax.Int_mode.assert_ranges) && (not (Semantic.Types.int_folded x)) && machine64 place x
  && match x.e with Arith (Syntax.Ast.(FloorDiv | Mod), a, b) -> positive_constant b && wide_step place a | _ -> false

let low_literal (b : Syntax.Bigint.t) =
  need "cstdint";
  Printf.sprintf "%LuULL" (Syntax.Bigint.to_int64_wrapped b)

(* An integer of a fixed width (i8 ... u64), which wraps. *)
let fixed_int_ty = function TFixed k -> not (fixed_is_float k) | _ -> false

(* a op b of a fixed width k: snakehead::fixed_add<T>(a, b) and the rest, wrapping modulo the
   width; T named, so that an operand of another C++ type (an int literal, a 64-bit count)
   converts to it. A shift's count is an int. *)
let fixed_arith k (op : Syntax.Ast.binop) a b =
  let f = match op with
    | Syntax.Ast.Add -> "add" | Sub -> "sub" | Mult -> "mul" | FloorDiv -> "floordiv" | Mod -> "mod"
    | BitAnd -> "and" | BitOr -> "or" | BitXor -> "xor" | LShift -> "lshift" | RShift -> "rshift"
    | _ -> internal "a %s operator on a fixed-width integer (Check_operators.fixed_binop gives none)" (binop_text op) in
  C.Call (C.Id (Printf.sprintf "snakehead::fixed_%s<%s>" f (fixed_cty k)), [ a; b ])

(* A u64 (or another of Hir.past_int) read as an int (Hir.Widen), which a comparison or a print takes as the u64 itself:
   above 2**63 - 1 it does not fit an int. *)
let is_u64_read = Semantic.Cpp_shape.u64_read
let u64_unread = Semantic.Cpp_shape.u64_unread

(* The C++ type of a temporary holding an expression of this kind. *)
let temp_ty (e : expr) k = match k with KLow -> need "cstdint"; "std::uint64_t" | KRaw | KLit when e.ty = TInt -> raw_int () | _ -> cty e.ty

(* A str literal where a C++ string literal would mean something else: as the
   object of a method or an index, or with another literal across an operator. *)
let as_str_object (h : expr) (c : C.expr) =
  match h.e with Str s when not (String.contains s '\000') -> C.Call (C.Id "snakehead::str", [ c ]) | _ -> c

(* How the C++ names of the comprehensions' results begin *)
let made_here = Semantic.Names.cpp (Semantic.Names.hidden "comp_")

(* The built-in types' descriptors, by the literals of their names *)
let known_types = List.map (fun (n, d) -> ("\"" ^ n ^ "\"", "snakehead::" ^ d))
    [ ("list", "list_type"); ("dict", "dict_type"); ("set", "set_type"); ("tuple", "tuple_type"); ("type", "type_type") ]

(* The names that copy asks each object for, by their literals: a class mostly has none, which the place remembers *)
let copying = List.map (fun n -> ("\"" ^ n ^ "\"", n))
    [ "__copy__"; "__deepcopy__"; "__reduce_ex__"; "__reduce__"; "__getstate__"; "__setstate__"; "__getnewargs__"; "__getnewargs_ex__"; "__getinitargs__" ]

(* The name in a literal, where only a class or an object's own attributes give it: one of those above, or a plain name
   (one of the kind __name__ may be every object's) *)
let by_class (lit : string) : string option =
  match List.assoc_opt lit copying with
  | Some _ as name -> name
  | None ->
    let n = String.length lit in
    let name = if n > 2 && lit.[0] = '"' && lit.[n - 1] = '"' then String.sub lit 1 (n - 2) else "" in
    let plain = function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false in
    if name <> "" && String.for_all plain name && not (String.starts_with ~prefix:"__" name) then Some name else None

(* The operations of snakehead::num (dynamic.hpp) in place of dynamic code's: where one operand is an int | float and the
   others are numbers, boxed for the tree alone (Semantic.Types.num_union). None for any other expression *)
let number_operation (e : expr) : expr option =
  let module T = Semantic.Types in
  let bare (x : expr) = match x.e with Call (Builtin { bk = AnyBox; _ }, [ y ], _) when T.number_or_none y.ty -> Some y | _ -> None in
  let to_ n xs = Some Semantic.Builtin_facts.(call_rt (runtime ~fails:true ~allocates:(Some "allocates a big int") (CFunc ("snakehead::num::" ^ n))) e.ty e.loc xs) in
  let on spec args =
    let xs = List.filter_map bare args in
    if List.length xs <> List.length args || not (List.exists (fun (x : expr) -> x.ty <> TInt && x.ty <> TFloat) xs) then None
    else match spec, xs with
      | ("add" | "sub" | "mul" | "neg"), _ when T.num_union e.ty -> to_ spec xs
      (* (a float beside what may be None: a float, or the error) *)
      | ("add" | "sub" | "mul"), _ when e.ty = TFloat ->
        let both = TUnion [ TFloat; TInt ] in
        let made = Semantic.Builtin_facts.(call_rt (runtime ~fails:true ~allocates:(Some "allocates a big int") (CFunc ("snakehead::num::" ^ spec))) both e.loc xs) in
        Some Semantic.Builtin_facts.(call_rt (runtime ~fails:true ~allocates:(Some "allocates a big int") (CFunc "snakehead::num::to_float")) TFloat e.loc [ made ])
      | "abs", _ when T.num_union e.ty -> to_ "absolute" xs
      | "pow", [ a; { ty = TInt; _ } ] when T.num_union e.ty && T.num_union a.ty -> to_ spec xs
      | "truediv", _ when e.ty = TFloat -> to_ spec xs
      | ("eq" | "ne" | "lt" | "le" | "gt" | "ge" | "truth"), _ when e.ty = TBool -> to_ spec xs
      | _ -> None in
  match e.e with
  (* (f( **d): d as it is, which the call reads at once; with other keywords after it, which may change d, a dict of its own) *)
  | Call ((Builtin { bk = Dyn spec; _ } as callee), args, order) when String.ends_with ~suffix:"/*" spec
      && (match List.rev args with { e = Call (Builtin { bk = Dyn "builtin:kwargs*1"; _ }, [ _ ], _); _ } :: _ -> true | _ -> false) ->
    let given (x : expr) = match x.e with
      | Call (Builtin { bk = Dyn "builtin:kwargs*1"; _ }, [ d ], _) ->
        Semantic.Builtin_facts.(call_rt (runtime ~fails:true ~allocates:(Some "allocates a dict") (CFunc "snakehead::dyn::keywords_of")) TAny x.loc [ d ])
      | _ -> x in
    Some { e with e = Call (callee, List.map given args, order) }
  (* (what an Iterable[T] of typed code is given: x's items, copied once) *)
  | Call (Builtin { bk = DynTo ((TList (TFloat | TInt | TStr) as t), _); _ }, [ { e = Call (Builtin { bk = Dyn "builtin:list"; _ }, [ x ], _); _ } ], _) when x.ty = TAny ->
    let name = match t with TList TFloat -> "given_floats" | TList TInt -> "given_ints" | _ -> "given_strs" in
    Some Semantic.Builtin_facts.(call_rt (runtime ~fails:true ~allocates:(Some "allocates a list") (CFunc ("snakehead::dyn::" ^ name))) e.ty e.loc [ x ])
  | Call (Builtin { bk = Dyn spec; _ }, args, _) when e.ty = TBool -> on spec args
  | Call (Builtin { bk = DynTo _; _ }, [ { e = Call (Builtin { bk = Dyn "builtin:union"; _ }, x :: _, _); _ } ], _) when T.num_union e.ty -> to_ "read" [ x ]
  (* (without a float: the read tests the type itself and takes a bool as an int, as the test before it would let it pass) *)
  | Call ((Builtin { bk = DynTo (TUnion ts, _); _ } as read), [ { e = Call (Builtin { bk = Dyn "builtin:union"; _ }, x :: _, _); _ } ], _)
    when List.for_all (function TNone | TStr | TClass _ | TInt | TBool | TBytes -> true | _ -> false) ts -> Some { e with e = Call (read, [ x ], [ 0 ]) }
  | Call (Builtin { bk = DynTo _; _ }, [ { e = Call (Builtin { bk = Dyn spec; _ }, args, _); _ } ], _) -> on spec args
  | Call (Builtin { bk = DynTo (TFloat, _); _ }, [ x ], _) -> (match bare x with Some y when T.num_union y.ty -> to_ "to_float" [ y ] | _ -> None)
  | _ -> None

(* A dynamic operation (Hir.Dyn's text: its name, and after a colon an attribute's or a built-in's,
   with the keywords of a call) on operands boxed already: the runtime's function for it
   (snakehead/dynamic.hpp, "the operations as compiled code calls them"), and the type of what it
   gives. [site]: the place of a name, a constant of the function's (none in a constant expression). *)
let dyn_operation ?(site = fun _ -> None) ?(typed : Known_classes.typed list = []) ~line (spec : string) (xs : C.expr list) : C.expr * ty =
  let typed = if typed = [] then List.map (fun _ -> None) xs else typed in
  let of_ = match typed with Some (t, _) :: _ -> t | _ -> TAny in
  let op, rest = match String.index_opt spec ':' with
    | Some i -> (String.sub spec 0 i, String.sub spec (i + 1) (String.length spec - i - 1))
    | None -> (spec, "") in
  let held name = match typed with Some (t, x) :: _ -> Known_classes.held t name x | _ -> None in
  let number () = match List.assoc_opt op Semantic.Dynamic.ops with
    | Some id -> C.Id (Printf.sprintf "snakehead::dyn::Op(%d)" id)
    | None -> failwith (Printf.sprintf "line %d: the dynamic operation %s" line op) in
  let f n args = C.Call (C.Id ("snakehead::dyn::" ^ n), args) in
  let by_eval () = (f "run" [ number (); C.Id (c_string rest); C.Braced (None, xs) ], TAny) in
  let at_site n args = match site rest with Some s -> (f n (C.Id s :: args), TAny) | None -> by_eval () in
  match (op, rest, xs) with
  | ("add" | "sub" | "iadd" | "isub" | "mul" | "truediv" | "floordiv" | "mod"), _, _ -> (f op xs, TAny)
  | "pow", _, _ -> (f "power" xs, TAny)
  | "and", _, _ -> (f "bit_and" xs, TAny)
  | "or", _, _ -> (f "bit_or" xs, TAny)
  | "xor", _, _ -> (f "bit_xor" xs, TAny)
  | ("lshift" | "rshift"), _, _ -> (f op xs, TAny)
  | ("imul" | "itruediv" | "ifloordiv" | "imod" | "ipow" | "ilshift" | "irshift" | "iand" | "ior" | "ixor"), _, _ ->
    (f "arith" (number () :: xs), TAny)
  | "eq", _, [ C.Call (C.Id "snakehead::box", [ C.Braced (Some ("std::pair<snakehead::Any, snakehead::Any>" | "std::pair<Any, Any>"), [ a; b ]) ]); c ] -> (f "eq_pair" [ a; b; c ], TBool)
  | ("len" | "truth"), _, [ _ ] when held (if op = "len" then "__len__" else "__bool__") <> None && (op = "len" || held "__len__" <> None) ->
    let n = C.Call (C.Id "snakehead::len", [ Option.get (held "__len__") ]) in
    if op = "len" then (n, TInt) else (C.Bin ("!=", n, C.Id "0"), TBool)
  | ("eq" | "ne" | "lt" | "le" | "gt" | "ge" | "truth"), _, _ -> (f op xs, TBool)
  | "len", _, _ -> (f "len" xs, TInt)
  | "neg", _, _ -> (f "neg" xs, TAny)
  | "abs", _, [ _ ] -> (f "absolute" xs, TAny)
  | "int", "", [ _ ] -> (f "whole_of" xs, TInt)
  | "float", "", [ _ ] -> (f "number_of" xs, TFloat)
  | "getitem", _, _ -> (f "getitem" xs, TAny)
  | "setitem", _, [ C.Id d; _; _ ] when String.starts_with ~prefix:made_here d -> (f "include_item" xs, TNone)
  | "setitem", _, _ -> (f "setitem" xs, TNone)
  | "delitem", _, [ _; _ ] -> (f "delitem" xs, TNone)
  | "getslice", _, [ _; _; _; _ ] -> (f "getslice" xs, TAny)
  | "setslice", _, [ _; _; _; _; _ ] -> (f "setslice" xs, TNone)
  | "getattr", _, [ o ] -> let c, t = at_site "getattr" xs in (Known_classes.read ~of_ o rest c, t)
  | "getattr", _, _ -> at_site "getattr" xs
  | "setattr", _, [ o; v ] -> let c, _ = at_site "setattr" xs in (Known_classes.store ~of_ ?typed:(List.nth typed 1) o rest v c, TNone)
  | "setattr", _, _ -> let c, _ = at_site "setattr" xs in (c, TNone)
  (* (the set of a comprehension, which nothing but its loop has yet) *)
  | "callmethod", "add", [ C.Id s; x ] when String.starts_with ~prefix:made_here s -> (f "include" [ C.Id s; x ], TNone)
  | "builtin", "set", [] -> (f "empty_set" [], TAny)
  | "builtin", "dict", [] -> (f "empty_dict" [], TAny)
  | "callmethod", _, o :: args when String.ends_with ~suffix:"*" rest && not (String.contains rest '/') ->
    (match site (String.sub rest 0 (String.length rest - 1)) with
     | Some s -> (f "callmethod_spread" [ C.Id s; o; C.Braced (None, args) ], TAny)
     | None -> failwith (Printf.sprintf "line %d: a call with values spread in a constant expression" line))
  | "callmethod", _, o :: args when not (String.contains rest '/') -> 
    let c, t = at_site "callmethod" [ o; C.Braced (None, args) ] in
    (Known_classes.call ~of_ o rest (List.combine args (List.tl typed)) c, t)
  | "keep", _, [ o ] -> let c, t = at_site "method_kept" xs in (Known_classes.keep ~of_ o rest c, t)
  | "callkept", _, o :: args ->
    let c, t = at_site "call_kept" [ o; C.Braced (None, args) ] in
    (Known_classes.call ~kept:true o rest (List.combine args (List.tl typed)) c, t)
  | "contains", _, [ _; _ ] -> (f "is_in" xs, TBool)
  | "notcontains", _, [ _; _ ] -> (f "is_not_in" xs, TBool)
  | ("str" | "repr"), "", [ _ ] -> (f (op ^ "_text") xs, TAny)
  | "format", "", [ _ ] -> (f "plain_text" xs, TAny)
  | "is", _, [ _; _ ] -> (f "is_same" xs, TBool)
  | "isnot", _, [ _; _ ] -> (f "is_not_same" xs, TBool)
  | "call", "", g :: args -> (f "call" [ g; C.Braced (None, args) ], TAny)
  | "call", "/*", [ _; _; _ ] -> (f "call_spread" xs, TAny)
  | "builtin", "args*1", [ _ ] -> (f "positional_of" xs, TAny)
  | "builtin", "list*", [] -> (f "no_arguments" [], TAny)
  | "unpack", n, _ when n <> "" && String.for_all (function '0' .. '9' -> true | _ -> false) n -> (f "unpacked" (xs @ [ C.Id n ]), TAny)
  | "builtin", "isinstance_builtin", [ x; C.Call (_, [ C.Call (_, [ C.Id "\"tuple\"" ]) ]) ] -> (f "is_tuple_value" [ x ], TBool)
  | "builtin", "unbound", [] -> (f "unbound" [], TAny)
  | "builtin", "omitted", [] -> (f "left_out" [], TAny)
  | "builtin", "exact", [ x; C.Call (_, [ C.Call (_, [ C.Id (("\"int\"" | "\"str\"") as t) ]) ]) ] -> (f (if t = "\"int\"" then "exact_int" else "exact_str") [ x ], TAny)
  | "builtin", "index_of", [ _ ] -> (f "index_value" xs, TInt)
  | "builtin", "real", [ _ ] -> (f "real_value" xs, TFloat)
  | "builtin", "in_left", [ _ ] -> (f "str_to_find" xs, TStr)
  | "builtin", "delegates", [ _ ] -> (f "delegates" xs, TBool)
  | "builtin", "iter", [ _ ] -> (f "iterator_of" xs, TAny)
  | "builtin", "type", [ _ ] -> (f "type_of" xs, TAny)
  | "builtin", "getattr", [ o; C.Call (_, [ C.Call (_, [ C.Id lit ]) ]) ] when by_class lit <> None ->
    (match site (Option.get (by_class lit)) with
     | Some at -> (f "getattr" [ C.Id at; o ], TAny)
     | None -> by_eval ())
  | "builtin", "setattr", [ o; C.Call (_, [ C.Call (_, [ C.Id lit ]) ]); v ] when by_class lit <> None ->
    (match site (Option.get (by_class lit)) with
     | Some at -> (f "setattr_value" [ C.Id at; o; v ], TAny)
     | None -> by_eval ())
  | "builtin", "getattr", [ o; C.Call (_, [ C.Call (_, [ C.Id lit ]) ]); d ] when by_class lit <> None ->
    (match site (Option.get (by_class lit)) with
     | Some at -> (f "getattr_or" [ C.Id at; o; d ], TAny)
     | None -> by_eval ())
  (* (of a name that every object has, the answer is not that of its class's table) *)
  | "builtin", "hasattr", [ o; C.Call (_, [ C.Call (_, [ C.Id lit ]) ]) ] when by_class lit <> None && not (List.mem (Option.get (by_class lit)) [ "__getstate__"; "__reduce__"; "__reduce_ex__" ]) ->
    (match site (Option.get (by_class lit)) with
     | Some at -> (C.Call (C.Id "snakehead::box", [ f "hasattr_of" [ C.Id at; o ] ]), TAny)
     | None -> by_eval ())
  | "builtin", "id", [ _ ] -> (f "id_of" xs, TAny)
  | "builtin", n, [ o; k; v ] when String.starts_with ~prefix:"aug_item+" n ->
    let op = String.sub n 9 (String.length n - 9) in
    let general = f "aug_item" [ C.Id (Printf.sprintf "snakehead::dyn::Op(%s)" op); o; k; v ] in
    ((if List.assoc "iadd" Semantic.Dynamic.ops = int_of_string op then Known_classes.bump o k v general else general), TNone)
  | "builtin", "zip", [ _; _ ] -> (f "zip_of" xs, TAny)
  | "builtin", "dict_of", [] -> (f "empty_dict" [], TAny)
  | "builtin", "loop_pairs", [ _; _; _; _; _; _ ] -> (f "loop_pairs" xs, TAny)
  | "builtin", "typeobj", [ C.Call (_, [ C.Call (_, [ C.Id lit ]) ]) ] when List.mem_assoc lit known_types ->
    (C.Call (C.Id "snakehead::box", [ C.Id ("&" ^ List.assoc lit known_types) ]), TAny)
  | "builtin", "min", [ _; _ ] -> (f "lesser" xs, TAny)
  | "builtin", "max", [ _; _ ] -> (f "greater" xs, TAny)
  | _ -> by_eval ()

(* a < b in a chain: of two Anys (dynamic code), their dynamic comparison, as the VM's *)
let chain_cmp op (a : expr) (b : expr) ca cb =
  if a.ty = TAny && b.ty = TAny then
    let c, given = dyn_operation ~line:a.loc.line (Semantic.Types.dyn_cmpop op) [ ca; cb ] in
    if given = TBool then c else C.Call (C.Id "snakehead::dyn::as_bool", [ c ])
  else C.Bin (cmp_text op, ca, cb)

(* An int compared with a float: as a snakehead::Int, which the runtime compares with a
   double exactly (C++ would convert a std::int64_t to double, inexactly past 2^53);
   a small literal converts exactly and stays as it is, and so does an int proven to be within 2**53. *)
let exact_cmp (place : Analysis.placement) (x : expr) k (other : expr) (c : C.expr) =
  let c, k = unconst (c, k) in
  if x.ty = TInt && other.ty = TFloat && Semantic.Types.const_value x = None && Semantic.Ranges.in_double (Semantic.Ranges.of_expr (Lazy.force place.ranges) x)
  then C.Call (C.Id "static_cast<double>", [ to64 c k ])
  else if x.ty = TInt && other.ty = TFloat && k <> KInt then
    match x.e with
    | Int n when Int64.abs n <= 9007199254740992L -> c
    | _ -> C.Call (C.Id "snakehead::Int", [ c ])
  else c

(* A lowered operand made only of temporaries and literals under pure
   operators: its effects have all been evaluated already. *)

let rec residual_done fx (c : C.expr) =
  match c with
  | C.Lined (_, a) -> residual_done fx a
  | C.Id t -> Hashtbl.mem fx.temps t || (String.length t > 0 && (match t.[0] with '0' .. '9' | '"' -> true | _ -> false))
  | C.Bin (op, a, b) when op <> "=" && not (String.ends_with ~suffix:"=" op && String.length op = 2 && op <> "==" && op <> "!=" && op <> "<=" && op <> ">=") ->
    residual_done fx a && residual_done fx b
  | C.Un (_, a) -> residual_done fx a
  | C.Call (C.Dot (a, "low_bits"), []) -> residual_done fx a
  | C.Call (C.Id ("snakehead::Int" | "snakehead::floordiv" | "snakehead::to_float" | "static_cast<double>" | "static_cast<std::uint64_t>"
                 | "static_cast<std::int64_t>" | "snakehead::own::low_bits"), xs) -> List.for_all (residual_done fx) xs
  | _ -> false

(* d[m] of a dict with a u64 read as an int (Check_operators.u64_as_int): the u64, which
   snakehead::getitem_u64 looks up by its value (a KeyError above 2**63 - 1, as CPython) *)
let u64_key (l : expr) (i : expr) =
  match (l.ty, i.e) with TDict _, Widen ({ ty = TFixed k; _ } as m) when i.ty = TInt && past_int k -> Some m | _ -> None

(* A value class's value goes to a function by reference (Cnames.param_ty). Where [e] runs code of the program that may store into such a place, a module variable, an object's field,
   an optional or a variable shared with a closure, the function is given a copy: in Python it holds the object, whatever the
   place holds since. A list's or dict's element is read as a copy already, and a parameter is a reference its caller made so. *)
let may_store (e : expr) =
  let heap c = Semantic.Levels.callee_level c = Heap in
  (match e.e with
   | Call (Builtin _, xs, _) -> List.exists (fun (x : expr) -> match x.ty with TFunc _ -> true | _ -> false) xs || Semantic.Effects.exception_texts e <> []
   | Call (c, _, _) -> heap c
   | Operator (_, _, m, _, _) -> heap (Method m)
   | _ -> false)
  || List.exists (fun m -> heap (Method m)) (Semantic.Effects.runtime_methods e)

let rec stored_place (x : expr) =
  match x.e with
  | Local v -> v.boxed || is_rebound v
  | Field (o, c, _) -> (not c.value) || stored_place o
  | UnionGet (y, _) | UnionCast y | NotNone (y, _) -> stored_place y
  | Index (t, _) -> (match t.ty with TTuple _ -> stored_place t | _ -> false)
  | Call (Builtin { info = { bcall = CFunc n; _ }; _ }, [ t ], _) -> String.starts_with ~prefix:"std::get<" n && stored_place t
  | IfExp (_, a, b) -> stored_place a || stored_place b
  | _ -> false

let own_value (x : expr) c =
  match x.ty with
  | TClass k when k.value && stored_place x && (match c with C.Call (C.Id f, [ _ ]) -> f <> cty x.ty | _ -> true) -> C.Call (C.Id (cty x.ty), [ c ])
  | _ -> c

(* xs[i] proven in range (Semantic.Relations) *)
let unchecked_index (l : expr) (_ : expr) = An.unchecked l

(* With -X assert-ranges, each answer of Semantic.Relations is checked where it is used (int.hpp,
   proven_at and the others): an index proven to be inside, or not to raise; a container proven not
   to be empty; a divisor not 0; a count not negative. *)
let asserted () = !Syntax.Int_mode.assert_ranges
let proven_call f args (l : loc) = C.Call (C.Id ("snakehead::" ^ f), args @ [ C.Id (string_of_int (Syntax.Ast.line_written l.line)) ])

let proven_operand (op : Syntax.Ast.binop) (b : expr) c =
  if not (asserted ()) || Semantic.Types.const_value b <> None then c
  else match op with
    | Div | FloorDiv | Mod when Semantic.Relations.nonzero b -> proven_call "proven_nonzero" [ c ] b.loc
    | LShift | RShift when Semantic.Relations.nonnegative b -> proven_call "proven_count" [ c ] b.loc
    | _ -> c

(* xs.unchecked(i) takes a std::int64_t: a snakehead::Int index (i + 1) gives its value. *)
let unchecked_arg (ci : C.expr) k = if k = KInt then C.Call (C.Dot (ci, "value"), []) else ci
let unchecked_at (l : expr) (cl : C.expr) (ci : C.expr) k =
  if asserted () then proven_call "proven_at" [ cl; ci ] l.loc else C.Call (C.Dot (cl, "unchecked"), [ unchecked_arg ci k ])

(* s of s[i] read as a str, for the shadow stack's pass (Cpp.mark_text) *)
let text_of (l : expr) (cl : C.expr) =
  match l.ty with TStr | TLiteral (TStr, _) when Shadow.enabled () -> C.Lined (C.mark_text, cl) | _ -> cl

(* xs[i] of a list, a str or bytes *)
let index_at (l : expr) (i : expr) (cl : C.expr) (ci : C.expr) k =
  let cl = text_of l cl in
  if unchecked_index l i then unchecked_at l cl ci k
  else if asserted () && Semantic.Relations.index l = Semantic.Relations.Safe then proven_call "proven_wrap" [ cl; ci ] l.loc
  else C.Index (cl, ci)

(* The local that says whether no other thread reaches the list l here, asked once before the
   loop around (Analysis.find_asks: a program with threads). *)
let asked fx (l : expr) =
  match (An.asks_for l, l.e) with
  | Some loop, Local v -> Hashtbl.find_opt fx.asked (loop, v.vid)
  | _ -> None

(* xs[i] of such a list: list<T>::at_asked, or unchecked_asked for an index proven in range of a
   list that no other thread changes. *)
let asked_arg own = C.Braced (Some "snakehead::Asked", [ C.Id own ])
let asked_at (l : expr) own (cl : C.expr) (ci : C.expr) k =
  if (match l.ty with TDict _ -> true | _ -> false) then C.Call (C.Dot (cl, "at_asked"), [ asked_arg own; ci ])
  else if An.unchecked_unshared l then C.Call (C.Dot (cl, "unchecked_asked"), [ C.Id own; unchecked_arg ci k ])
  else C.Call (C.Dot (cl, "at_asked"), [ C.Id own; ci ])

(* The temporary [t] that a test's operation gives its value: declared with none, which of a container is no
   object (snakehead::unfilled), as T{} makes a new one. *)
let rec makes_container = function
  | TList _ | TDict _ | TSet _ | TFrozenSet _ | TByteArray | TTupleOf _ | TVar _ -> true
  | TTuple ts | TUnion ts -> List.exists makes_container ts
  | TMaybe t | TOptional t -> makes_container t
  | _ -> false
let unfilled_value c = C.Eq (C.Call (C.Id ("snakehead::unfilled<" ^ c ^ ">"), []))
let unfilled (ty : ty) t =
  let c = cty ty in
  C.s (C.Decl (c, t, if makes_container ty then unfilled_value c
                     else if String.ends_with ~suffix:"*" c then C.Eq (C.Id "nullptr")
                     else C.Brace []))

(* xs[i] and d[k] read into [out], and whether there is one (list::item, dict::item). *)
let item_at fx (l : expr) (cl : C.expr) (ci : C.expr) k ~u64 (out : C.expr) =
  (* (a key that is an object may have a __hash__ and an __eq__ of the program's) *)
  let runs c = match l.ty with TDict (k, _) when Semantic.Effects.classes_in k <> [] && Shadow.enabled () -> C.Lined (C.mark_bulk, c) | _ -> c in
  match asked fx l with
  | _ when u64 -> C.Call (C.Id "snakehead::item_u64", [ cl; ci; out ])
  | Some own when (match l.ty with TDict _ -> true | _ -> false) -> runs (C.Call (C.Dot (cl, "item_asked"), [ asked_arg own; ci; out ]))
  | Some own when An.unchecked_unshared l -> C.Call (C.Dot (cl, "item_proven"), [ C.Id own; unchecked_arg ci k; out ])
  | Some own -> C.Call (C.Dot (cl, "item_asked"), [ C.Id own; ci; out ])
  | None -> runs (C.Call (C.Dot (text_of l cl, "item"), [ ci; out ]))

(* The container and the index in temporaries where item_tests names them twice *)
let twice_for_miss fx sx (l : expr) (i : expr) cl ci ki ~u64 =
  match (l.ty, Semantic.Quiet.missing_item l) with
  | TDict _, _ | _, None -> ([], cl, ci)
  | _, Some c when u64 || sx.miss c = None -> ([], cl, ci)
  | _ ->
    let once ty hint c = if rereadable c then ([], c) else let t = fresh_temp fx hint in ([ C.s (C.Decl (ty, t, C.Eq c)) ], C.Id t) in
    let p1, cl = once (cty l.ty) "items" cl in
    let p2, ci = once (temp_ty i ki) "at" ci in
    (p1 @ p2, cl, ci)

(* The tests of an item read into [out] by [read]: before it, where the try's clause cannot tell an IndexError from a jump
   (Semantic.Quiet), whether there is such an item; a dict's says so in one lookup. The container and the index are named
   twice (twice_for_miss). What goes before the declaration of [out], and what follows it. *)
let item_tests fx sx (l : expr) (cl : C.expr) (ci : C.expr) ~u64 (out : C.expr) (read : C.expr) =
  let quiet = match Semantic.Quiet.missing_item l with
    | Some c when not u64 && sx.miss c <> None -> (
      match l.ty with
      | TDict _ ->
        let args = [ ci; out ] @ (match asked fx l with Some own -> [ asked_arg own ] | None -> []) in
        Option.map (fun t -> ([], [ t ])) (missed sx c (lazy (C.Call (C.Dot (cl, "found"), args))))
      | _ when rereadable cl && rereadable ci ->
        Option.map (fun t -> ([ t ], [ require_stmt fx sx read ])) (missed sx c (lazy (C.Call (C.Id "snakehead::reaches", [ cl; ci ]))))
      | _ -> None)
    | _ -> None in
  Option.value quiet ~default:([], [ require_stmt fx sx read ])

(* Whether [get] (std::get<k>) of x, l[i], reads one value of a tuple in a list that no other thread
   changes, at an index that is tested (Lexpr.lexpr_k: snakehead::item_part). *)
let part_of_item get (x : expr) (l : expr) =
  String.starts_with ~prefix:"std::get<" get && not !Syntax.Threads.on && Semantic.Effects.op_tested x
  && (match (l.ty, x.ty) with TList (TTuple _ as t), u -> equal_ty t u | _ -> false)
  && u64_key l (match x.e with Index (_, i) -> i | _ -> x) = None

(* T7's store entry (SPEC.md 5.3; snakehead::stored): the value cv stored into a holder, given
   by its address or the address of anything inside it; a module variable's (stored_global) is
   always a shared holder. Built without SNAKEHEAD_GC_STORE_ENTRY, both are the write barrier.
   The target's type ty is named, so that a conversion that makes an object (a function to a
   snakehead::fn, a literal to a str) runs before the value is published, not after. *)
let stored (ty : ty) (holder : C.expr) (cv : C.expr) = C.Call (C.Id ("snakehead::stored<" ^ cty ty ^ ">"), [ holder; cv ])
let stored_global (v : var) (cv : C.expr) =
  let f = if !Syntax.Threads.on && Semantic.Thread_vars.is_own v then "snakehead::stored_own_global<" else "snakehead::stored_global<" in
  C.Call (C.Id (f ^ cty v.vty ^ ">"), [ cv ])

(* A store of [cv] into the heap or a root: through the barrier and T7's store entry where its
   type holds references and it is not a literal (Cnames.shaded_store says which), otherwise as
   it is. *)
let barrier_needed ty (cv : C.expr) = shaded_store ty cv != cv
let store_into ty holder cv = if barrier_needed ty cv then stored ty holder cv else cv
let store_global_into (v : var) cv = if barrier_needed v.vty cv then stored_global v cv else cv

(* Whether `t op= v` on a target of type ty makes a new object (an immutable type holding
   references), which goes through T7's store entry; a mutable one (a list, a bytearray, a class
   with __iadd__) changes in place, its own stores publishing what it takes in *)
(* (an int is its word as a rule, which `+=` writes; a result past the small ints is an object that nothing else refers to yet: only
   the build that checks every store, -DSNAKEHEAD_GC_STORE_ENTRY, asks for the store entry. The generational collector's Int notes
   its place itself, int.hpp) *)
let checks_stores = lazy (List.mem "-DSNAKEHEAD_GC_STORE_ENTRY" (String.split_on_char ' ' (Option.value (Sys.getenv_opt "SNAKEHEAD_CLANG_FLAGS") ~default:"")))
let new_object_aug (ty : ty) = match ty with
  | TStr | TBytes | TTuple _ | TTupleOf _ | TFrozenSet _ -> true
  | TInt -> Lazy.force checks_stores
  | _ -> false

(* A field's type as the object's class has it (a generic class's T, from outside, is its
   argument) *)
let stored_field_ty (objh : expr) (f : field) =
  match objh.ty with TClass c -> Semantic.Types.member_ty c f.fty | _ -> f.fty

(* The holder of a field store: the object (co) of a heap class, else the field's own address
   (a value class's field is inside whatever holds the value; a Protocol's is the field of the object
   that it stands for, not of the wrapper that the program has in hand) *)
let field_holder (objh : expr) (co : C.expr) (target : C.expr) =
  match objh.ty with
  | TClass c when not c.value && not (is_protocol c) -> co
  | _ -> C.Un ("&", target)

(* xs[i] = v as a call: containers take values, never give references into their storage
   (SPEC.md 5.3 T7). set() and set_unchecked() run the write barrier themselves. *)
let set_at (cl : C.expr) (ci : C.expr) (cv : C.expr) = C.ExprS (C.Call (C.Dot (cl, "set"), [ ci; cv ]))
(* ... and whether there is such an element (list::put); [own]: the answer asked for before the loop *)
let put_at ?own (cl : C.expr) (ci : C.expr) (cv : C.expr) =
  C.Call (C.Dot (cl, "put"), [ ci; cv ] @ match own with Some own -> [ asked_arg own ] | None -> [])
let set_asked_at own (cl : C.expr) (ci : C.expr) (cv : C.expr) =
  C.ExprS (C.Call (C.Dot (cl, "set_asked"), [ C.Id own; ci; cv ]))
let set_unchecked_at (l : expr) (cl : C.expr) (ci : C.expr) k (cv : C.expr) =
  if asserted () then C.ExprS (proven_call "proven_set" [ cl; ci; cv ] l.loc) else
  C.ExprS (C.Call (C.Dot (cl, "set_unchecked"), [ unchecked_arg ci k; cv ]))

(* A temporary's name for a call's value. *)
let callee_name = function
  | Func f | Generic (f, _) -> f.name
  | Method m | GenericMethod (m, _) | Super m -> m.mname
  | Ctor (c, _) -> String.lowercase_ascii (Syntax.Nested.in_function c.cname)
  | Builtin _ -> "tmp"

(* A method's C++ name: the dunder methods the runtime calls by fixed names, operators (a C++ operator takes one
   operand, with no default: a method that takes more has an ordinary name). Keep in sync with Names.member_stems, which
   escapes a program's names spelled as these. *)
let method_cpp_name (m : meth) =
  let binary = match m.msig.params with [ { pdefault = None; _ } ] -> true | _ -> false in
  match m.mname with
  | "__enter__" -> "enter_"
  | "__exit__" -> "exit_"
  | "__repr__" -> "repr_"
  | "__str__" -> "str_"
  | "__format__" -> "format_"
  | "__eq__" -> "eq_"
  | "__ne__" -> "ne_"   (* virtual over a default ne_ above (Decls_classes.default_ne_method) *)
  | "__hash__" -> "hash_"
  | "__post_init__" -> "post_init_"
  | "__init__" -> "init_"   (* two-phase construction's second phase *)
  | "__add__" when binary -> "operator+"
  | "__sub__" when binary -> "operator-"
  | "__mul__" when binary -> "operator*"
  | "__truediv__" when binary -> "operator/"
  | n -> Semantic.Names.cpp n
