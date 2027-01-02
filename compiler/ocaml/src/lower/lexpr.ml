(* SPDX-License-Identifier: MIT *)
(* Expressions (specification 4.2, 7.5): each lowered to the statements that must run first
   and its C++ value, operands with effects in Python's order, calls that can raise checked. *)

open Hir
module C = Cppgen.Cpp
module An = Analysis
open Cnames
open Lctx
open Temps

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
  match (x.e, Semantic.Check.const_value x) with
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

let member_name fx (n : string) = if Hashtbl.mem fx.shadow n then C.Arrow (C.Id "this", n) else C.Id n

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

(* list(range(a, b, k)), checked as a comprehension whose loop appends its own variable: the body with one call of the
   runtime in the loop's place, snakehead::dyn::range_list where dynamic code tests first that a list can hold them
   (Check.range_room: the bounds held, then the test).
   [None for _ in range(n)] likewise, of a constant: list<T>::same, one allocation. As the loop, it raises nothing, and a list that
   the memory cannot hold ends the program. *)
(* o.name(args) whose arguments may store another method (Check.stored_call): the attribute is held, then called. Where it is a method of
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
let const_prefix = "snakehead::int_constant<" and const_suffix = ">()"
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
(* a constant of 64 bits *)
and constant64 (y : expr) =
  if y.ty = TInt && Semantic.Types.int_folded y then Option.bind (Semantic.Types.const_big y) Syntax.Bigint.to_int64 else None
and positive_constant (b : expr) = match constant64 b with Some k -> Int64.compare k 0L > 0 | None -> false
and read_only (y : expr) =
  match y.e with
  | Int _ | Local _ | Const _ | Self -> not (Semantic.Effects.expr_fails y)
  | Field (o, _, _) | Widen o | Neg o -> (not (Semantic.Effects.expr_fails y)) && (not (Semantic.Effects.has_checked_read y)) && read_only o
  | Call (Builtin { bk = Len; _ }, [ o ], _) -> (match o.ty with TList _ | TStr | TBytes | TDict _ | TSet _ -> read_only o | _ -> false)
  | Arith (Syntax.Ast.(Add | Sub | Mult | BitAnd | BitOr | BitXor), a, b) -> a.ty = TInt && b.ty = TInt && read_only a && read_only b
  | Arith (Syntax.Ast.(FloorDiv | Mod), a, b) -> a.ty = TInt && positive_constant b && read_only a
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
    | _ -> internal "a %s operator on a fixed-width integer (Check.fixed_binop gives none)" (binop_text op) in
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

(* A dynamic operation (Hir.Dyn's text: its name, and after a colon an attribute's or a built-in's,
   with the keywords of a call) on operands boxed already: the runtime's function for it
   (snakehead/dynamic.hpp, "the operations as compiled code calls them"), and the type of what it
   gives. [site]: the place of a name, a constant of the function's (none in a constant expression). *)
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

(* An int compared with a float: as a snakehead::Int, which the runtime compares with a
   double exactly (C++ would convert a std::int64_t to double, inexactly past 2^53);
   a small literal converts exactly and stays as it is, and so does an int proven to be within 2**53. *)
(* a < b in a chain: of two Anys (dynamic code), their dynamic comparison, as the VM's *)
let chain_cmp op (a : expr) (b : expr) ca cb =
  if a.ty = TAny && b.ty = TAny then
    let c, given = dyn_operation ~line:a.loc.line (Semantic.Types.dyn_cmpop op) [ ca; cb ] in
    if given = TBool then c else C.Call (C.Id "snakehead::dyn::as_bool", [ c ])
  else C.Bin (cmp_text op, ca, cb)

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

(* d[m] of a dict with a u64 read as an int (Check.u64_as_int): the u64, which
   snakehead::getitem_u64 looks up by its value (a KeyError above 2**63 - 1, as CPython) *)
let u64_key (l : expr) (i : expr) =
  match (l.ty, i.e) with TDict _, Widen ({ ty = TFixed k; _ } as m) when i.ty = TInt && past_int k -> Some m | _ -> None

(* xs[i] proven in range (Semantic.Relations) *)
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

(* xs[i] = v as a call: containers take values, never give references into their storage
   (SPEC.md 5.3 T7). set() and set_unchecked() run the write barrier themselves. *)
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
  | "__ne__" -> "ne_"   (* virtual over a default ne_ above (Decls.default_ne_method) *)
  | "__hash__" -> "hash_"
  | "__post_init__" -> "post_init_"
  | "__init__" -> "init_"   (* two-phase construction's second phase *)
  | "__add__" when binary -> "operator+"
  | "__sub__" when binary -> "operator-"
  | "__mul__" when binary -> "operator*"
  | "__truediv__" when binary -> "operator/"
  | n -> Semantic.Names.cpp n

(* -- calls ------------------------------------------------------------------------ *)

(* A call of a host function: a str crosses as UTF-8 text (std::string_view), valid for the
   call; a returned one is copied into a snakehead::str (SPEC.md 5.2 B8). A list or a function value
   crosses as itself: the host keeps it only through a Handle, a root tracer or a traced field. *)
(* `X | None` of a value type X (int, float, bool, a fixed-width type, str): std::optional of X's
   host form in the host's signature, std::variant<X, std::monostate> in generated code; an
   object's `T | None` is a pointer that may be null on both sides (COMPILER.md "Unions"). *)
let host_optional_value = function
  | TUnion [ (TInt | TFloat | TBool | TStr | TFixed _); TNone ] -> true
  | _ -> false

let rec host_args ?(ffi = false) (params : param list) (args : expr list) (kargs : (C.expr * ik) list) =
  List.map2 (fun ((p : param), (h : expr)) (a, k) ->
      match (p.pty, h.e) with
      (* a span (Host_spans): made where the arguments were lowered (lcall_args); the VM's glue has the
         list the VM gives ([h] stands for a word it read) *)
      | _, None_ when Semantic.Host_spans.item p <> None ->
        C.Call (C.Dot (C.Call (C.Id ("snakehead::host_items<" ^ host_cty (Option.get (Semantic.Host_spans.item p)) ^ ">"), [ a ]), "span"), [])
      | _ when Semantic.Host_spans.item p <> None -> a
      (* an ffi wrapper takes the snakehead::Int, which it checks against the C type as cffi
         does: made here, before the host call, which may not allocate (a big int) *)
      | TInt, _ when ffi -> if k = KInt then a else C.Call (C.Id "snakehead::Int", [ a ])
      | t, _ when host_optional_value t -> C.Call (C.Id "snakehead::host_optional", [ a ])
      | TStr, Str s when String.contains s '\000' -> text_with_nul s
      (* a function made into a snakehead::fn here, before the host call: making it allocates *)
      | TFunc _, Local _ -> a
      | TFunc _, _ -> C.Call (C.Id (cty p.pty), [ a ])
      | TStr, Str s -> C.Id (c_string s)              (* a literal is already UTF-8 text *)
      | TStr, _ -> C.Call (C.Dot (a, "view"), [])
      (* snakehead::Int -> std::int64_t, before the host function is entered: one past 64 bits
         is an OverflowError and the function is not called (snakehead::host_int) *)
      | TInt, _ when k = KInt -> C.Call (C.Id "snakehead::host_int", [ a ])
      | _ -> a) (List.combine params args) kargs

(* The C++ type a host's function takes a value of type [t] as *)
and host_cty (t : ty) =
  match t with
  | TStr -> "std::string_view"
  | TInt -> "std::int64_t"
  | t -> cty t

(* A span argument from its items, lowered and in order (which are spread), or from a value whose
   items are known when it runs *)
let host_span t (items : ((expr * bool) * (C.expr * ik)) list) =
  let x = host_cty t in
  let one (h : expr) k =
    List.hd (host_args [ { pname = ""; pty = t; pdefault = None; pvar = Semantic.Context.new_var "" t; pkind = Positional } ] [ h ] [ k ]) in
  let made f cs = C.Call (C.Dot (f cs, "span"), []) in
  if items = [] then C.Call (C.Id ("snakehead::host_none<" ^ x ^ ">"), [])
  else if List.exists (fun ((_, spread), _) -> spread) items then
    match items with
    | [ (({ ty = TList _ | TTupleOf _; _ }, _), (c, _)) ] -> made (fun cs -> C.Call (C.Id ("snakehead::host_items<" ^ x ^ ">"), cs)) [ c ]
    | _ ->
      made (fun cs -> C.Call (C.Id ("snakehead::host_items<" ^ x ^ ">"), C.Id "snakehead::HostParts()" :: cs))
        (List.map (fun ((h, spread), (c, k)) -> if spread then C.Call (C.Id "snakehead::spread", [ c ]) else one h (c, k)) items)
  else
    made (fun cs -> C.Braced (Some (Printf.sprintf "snakehead::host_array<%s, %d>" x (List.length cs)), [ C.Braced (None, cs) ]))
      (List.map (fun ((h, _), k) -> one h k) items)

(* host_call or host_call_allocating, traced (snakehead-formal build): snakehead::trace's, the name first *)
let traced_via via = if via = "snakehead::host_call_allocating" then "snakehead::host_trace::host_call<true>" else "snakehead::host_trace::host_call<false>"

(* An ffi wrapper's int result, with big integers: made into a snakehead::Int after the call
   (an unsigned 64-bit result above 2**63 - 1 is that integer) *)
let ffi_int_result (f : func) (x : extern) = !Syntax.Int_mode.bigint && f.fsig.ret = TInt && Semantic.Ffi.is_wrapper_cpp x.cpp

let host_call (f : func) (x : extern) (args : expr list) (kargs : (C.expr * ik) list) =
  let cargs = host_args ~ffi:(Semantic.Ffi.is_wrapper_cpp x.cpp) f.fsig.params args kargs in
  (* through snakehead::host_call: an error in script code the host function calls must not
     jump over the host's frames, which unwind() checks (specification 4.3) *)
  let via = if x.reenters || x.allocates then "snakehead::host_call_allocating" else "snakehead::host_call" in
  let call = if !Lctx.host_trace then C.Call (C.Id (traced_via via), C.Id (c_string x.cpp) :: C.Id x.cpp :: cargs)
    else C.Call (C.Id via, C.Id x.cpp :: cargs) in
  if ffi_int_result f x then C.Call (C.Id "snakehead::ffi::int_result", [ call ])
  (* 64 bits into an int of 32: OverflowError where it does not hold the value *)
  else if f.fsig.ret = TInt && Syntax.Int_mode.narrow () then C.Call (C.Id "snakehead::host_int_result", [ call ])
  else if f.fsig.ret = TStr && not x.reenters then C.Call (C.Id "snakehead::str", [ call ])
  else if host_optional_value f.fsig.ret && not x.reenters then
    C.Call (C.Id ("snakehead::host_unoptional<" ^ cty f.fsig.ret ^ ">"), [ call ])
  else call

(* A call of a host class's method (SPEC.md 5.2 B17, B18): a function that calls the method
   on its first argument, then the receiver and the arguments, which are evaluated before the
   call is counted, as a host function's are. A non-virtual one goes through host_call, as a
   host function does (counted, checked for allocations, str as std::string_view both ways).
   A virtual one may land in a script override, whose C++ signature is the host's: its
   arguments pass as they are, through snakehead::host_method_virtual, which only raises an error
   the host reported. (Not a pointer to the member: clang 18 crashes on one of a class of
   another module.) A method the stub claims @noraise (B5) is wrapped in snakehead::host_noraise:
   the caller does not test for the host's own exception, so one is the fatal error. *)
(* a host method's int, 64 bits, into an int of 32: OverflowError where it does not hold the value (one
   claimed @noraise, after which nothing tests: a fatal error) *)
let fit_result (m : meth) call =
  if m.msig.ret = TInt && Syntax.Int_mode.narrow () then
    C.Call (C.Id (if m.mraises = [] then "snakehead::Int::fit" else "snakehead::host_int_result"), [ call ])
  else call

let host_method_call ?(super = false) (m : meth) (x : extern) recv (args : expr list) (kargs : (C.expr * ik) list) =
  (* super().m(...) of a host method: the host's own, named with its class (no override takes
     it), a host call as a non-virtual method's is *)
  (* a special method (`@cpp("ns::Pads::len") def __len__`) has a C++ name of its own; it is called on
     the object as its host class's, since a script class deriving from that may have a member of the name *)
  let unchecked = Hashtbl.find_opt host_unchecked x.cpp in
  let on_class = is_host_special m || (match unchecked with Some u -> u == m | None -> false) in
  let owner () = String.sub x.cpp 0 (String.length x.cpp - String.length (last_part x.cpp) - 2) in
  let claimed (m : meth) text = if m.mnoraise <> None then C.Call (C.Id "snakehead::host_noraise", [ text ]) else text in
  let is_item = is_host_special m && m.mname = "__getitem__" in
  let target =
    if is_item then begin
      (* o[i]: the length, the index put in range, the item: one host call. An index out of range is this
         function's own error, not the host's: a claim @noraise is of the host's at() alone *)
      let len = match find_method m.mcls "__len__" with
        | Some { mhost = Some l; _ } -> last_part l.cpp
        | _ -> internal "%s: a __getitem__ without a __len__" x.cpp in
      let at = last_part x.cpp in
      let item = match unchecked with
        | Some ({ mnoraise = Some _; _ } as u) ->
          Cppgen.Emit.expr (C.Call (claimed u (C.Id (Printf.sprintf "[](%s* p, std::int64_t k) { return p->%s(k); }" (owner ()) at)), [ C.Id "o"; C.Id "i" ]))
        | _ -> Printf.sprintf "o->%s(i)" at in
      C.Id (Printf.sprintf "[](%s* o, std::int64_t i) { return snakehead::host_in_range(i, o->%s()) ? %s : decltype(o->%s(i))(); }"
              (owner ()) len item at)
    end
    else if on_class then
      claimed m (C.Id (Printf.sprintf "[](%s* o, auto... a) { return o->%s(a...); }" (owner ()) (last_part x.cpp)))
    else
      let name = match (super, m.mcls.chost) with true, Some q -> q ^ "::" ^ m.mname | _ -> m.mname in
      claimed m (C.Id (Printf.sprintf "[](const auto& o, auto... a) { return o->%s(a...); }" name)) in
  if m.mvirtual && not super then
    if !Lctx.host_trace then fit_result m (C.Call (C.Id "snakehead::host_trace::host_method_virtual", C.Id (c_string x.cpp) :: target :: recv :: List.map fst kargs))
    else fit_result m (C.Call (C.Id "snakehead::host_method_virtual", target :: recv :: List.map fst kargs))
  else begin
    let cargs = match kargs with
      | [ (i, KInt) ] when is_item -> [ C.Call (C.Id "snakehead::host_index", [ i ]) ]
      | _ -> host_args m.msig.params args kargs in
    let via = if x.allocates then "snakehead::host_call_allocating" else "snakehead::host_call" in
    let call = if !Lctx.host_trace then C.Call (C.Id (traced_via via), C.Id (c_string x.cpp) :: target :: recv :: cargs)
      else C.Call (C.Id via, target :: recv :: cargs) in
    if m.msig.ret = TStr then C.Call (C.Id "snakehead::str", [ call ])
    else if host_optional_value m.msig.ret then
      C.Call (C.Id ("snakehead::host_unoptional<" ^ cty m.msig.ret ^ ">"), [ call ])
    else fit_result m call
  end

(* An object of the C++ class [name] made with a host class's constructor ([c]: the host class or a
   script class without an __init__ below it), through snakehead::host_call_allocating as a host
   function that makes one: what the constructor reports is raised where the object is made. *)
let host_make (c : cls) name (cargs : C.expr list) =
  let make = "snakehead::make<" ^ name ^ ">" in
  match ctor_meth c with
  | None -> C.Call (C.Id make, cargs)   (* no __init__ in the stub (a host's exception class): it reports nothing *)
  | Some m ->
    let target = C.Id (Printf.sprintf "[](auto... a) { return %s(a...); }" make) in
    let target = if m.mnoraise <> None then C.Call (C.Id "snakehead::host_noraise", [ target ]) else target in
    C.Call (C.Id "snakehead::host_call_allocating", target :: cargs)

(* The first operand of an operator that may allocate any amount, marked so for the shadow stack's
   pass (Cpp.mark_bulk) *)
let bulk_operand (c : C.expr) = if Shadow.enabled () then C.Lined (C.mark_bulk, c) else c
(* The same of one that copies a sequence *)
let copied_operand (c : C.expr) = if Shadow.enabled () then C.Lined (C.mark_bulk, C.Lined (C.mark_copies, c)) else c
(* The same of an int operator, which may make a big int (Cpp.mark_int) *)
let int_operand (c : C.expr) = if Shadow.enabled () && !Syntax.Int_mode.bigint then C.Lined (C.mark_int, c) else c

(* The target of a look at a container for a key or an item (`in`, get()): marked as what runs no code of the program's and
   allocates nothing where hashing and comparing one is the runtime's alone. (In a program with threads the container's lock
   may be waited for, while another thread collects.) *)
let of_plain_keys (container : expr) (target : C.expr) =
  let rec plain = function
    | TInt | TBool | TFloat | TStr | TBytes | TNone | TFixed _ | TEnum _ -> true
    | TLiteral (t, _) -> plain t
    | TTuple ts -> List.for_all plain ts
    | _ -> false in
  let known = match container.ty with
    | TDict (k, _) -> plain k
    | TSet t | TFrozenSet t | TList t | TTupleOf t -> plain t
    | _ -> false in
  if known && Shadow.enabled () && not !Syntax.Threads.on then C.Lined (C.mark_pure, target) else target

(* The mark on the target of a call of a function or method of the program's, for the shadow
   stack's pass: what its body, or for a method any override's, may do (Cpp.mark_pure ...). *)
let call_mark (callee : callee) (target : C.expr) =
  let module E = Semantic.Effects in
  let mark steps allocates = C.Lined ((if steps then C.mark_steps else if allocates then C.mark_quiet else C.mark_pure), target) in
  if not (Shadow.enabled ()) then target
  else match callee with
    | Func ({ extern = None; generator = None; _ } as f) | Generic (({ extern = None; generator = None; _ } as f), _) -> mark (E.func_steps f) (E.func_allocates f)
    | Method ({ mhost = None; _ } as m) | GenericMethod ({ mhost = None; _ } as m, _) | Super ({ mhost = None; _ } as m) ->
      mark (E.virtual_steps m) (E.virtual_allocates m)
    | _ -> target

(* The dataclass whose generated __init__ makes an object of [c] by only storing its arguments, one for each
   field: its init_fresh_ (Decls.dc_fresh_method) then does, in the header, so that it is part of what makes the
   object. No collection runs between the allocation and the last of the stores, so they need no barrier. *)
let fresh_init (c : cls) =
  match init_source c with
  | `Gen d
    when d.two_phase && (not d.dnoinit) && (not (is_typeddict d)) && find_method d "__post_init__" = None
         && Semantic.Unset.order_cap d = 0
         && List.for_all (fun (f : field) ->
                f.fopts.finit && f.fopts.ffactory = None && (not f.fopts.finitvar) && bit_field d f.fname = None
                && not (Semantic.Unset.class_attribute_only d f.fname)) d.dfields -> Some d
  | _ -> None

(* Making an object: a value struct braced; one in the frame built in its storage,
   declared first in the body; others on the heap. *)
let ctor_call ?(boxed = []) fx (c : cls) (site : int) (cargs : C.expr list) =
  (* a host class by its C++ name (host::Resource) *)
  let n = match c.chost with Some q -> q | None -> cls_cpp c in
  (* made in two phases: allocated, then its init_ (the caller checks raised() after) *)
  let two_phase = init_two_phase c in
  (* an __init__ that reaches safe points (Effects.meth_steps; SPEC.md 10, 0.2) does so while only init's
     frame holds the new object, which it returns: snakehead::init_rooted keeps it in a slot *)
  let init_fn =
    let steps = match init_source c with `Own m -> Semantic.Effects.meth_steps m | `Gen _ -> Semantic.Effects.callee_steps (Ctor (c, site)) | `None -> false in
    if Shadow.enabled () && steps then "snakehead::init_rooted"
    else if boxed = [] && fresh_init c <> None then "snakehead::init_fresh" else "snakehead::init" in
  let cargs, wrap = if two_phase then ([], fun made -> C.Call (C.Id init_fn, made :: cargs)) else (cargs, fun made -> made) in
  (* a program's exception class keeps its positional arguments as args, set before its __init__ *)
  let wrap = if boxed = [] then wrap else fun made -> wrap (C.Call (C.Id "snakehead::exception_new", made :: boxed)) in
  if c.value then begin
    (* in the order of its members: by name where __init__ takes them in another order
       (keyword-only fields last) or leaves some out (init=False: their own initialisers) *)
    let members = List.map (fun (f : field) -> f.fname) (dc_fields c) in
    let params = List.map (fun (f : field) -> f.fname) (Semantic.Decl.dc_init_fields c) in
    if members = params then C.Braced (Some n, cargs)
    else
      let by_name = List.combine params cargs in
      C.Braced (Some n, List.filter_map (fun m ->
          Option.map (fun x -> C.Bin ("=", C.Id ("." ^ Semantic.Names.cpp m), x)) (List.assoc_opt m by_name)) members)
  end
  else wrap @@ if Semantic.Escape.is_frame site then begin
    let k = site in
    let store = match Hashtbl.find_opt fx.frames k with
      | Some s -> s
      | None ->
        let s = fresh_plain fx (String.lowercase_ascii (Syntax.Nested.in_function c.cname) ^ "_obj") in
        Hashtbl.replace fx.frames k s;
        fx.frame_decls := !(fx.frame_decls) @ [ C.s (C.Decl ("snakehead::stack<" ^ n ^ ">", s, C.NoInit)) ];
        s in
    C.Call (C.Dot (C.Id store, "make"), cargs)
  end
  else C.Call (C.Id ("snakehead::make<" ^ n ^ ">"), cargs)

(* The runtime's test or read of an Any as a [t] ([prefix]: snakehead::any_is or snakehead::unbox):
   snakehead::any_is_int, snakehead::unbox_str, snakehead::unbox_object<C> ... *)
let any_form prefix (t : ty) =
  match t with
  | TInt -> prefix ^ "_int"
  | TFloat -> prefix ^ "_float"
  | TBool -> prefix ^ "_bool"
  | TStr -> prefix ^ "_str"
  | TBytes -> prefix ^ "_bytes"
  | TByteArray -> prefix ^ "_bytearray"
  | TList _ -> prefix ^ "_list"
  | TDict _ -> prefix ^ "_dict"
  | TTupleOf _ -> prefix ^ "_tuple"
  | TClass _ ->
    let p = cty t in
    let is_pointer = String.ends_with ~suffix:"*" p in
    prefix ^ "_object<" ^ (if is_pointer then String.sub p 0 (String.length p - 1) else p) ^ ">"   (* the class, not its pointer *)
  | _ -> internal "an Any narrowed to a %s (Types.unboxable rejects it)" (ty_name t)

(* The texts of SPEC.md 4.3 rows 10 to 12 (a narrowed value holding another type where it is
   read; an overload's implementation returning another type): a type's name as CPython's
   __name__ writes it, a union's members joined by " | " (the narrowed members); the members
   of a union as the runtime picks the one it holds ("int|str|NoneType"); and where a field is
   read, "field 'n' of 'C'" (nullptr for anything else). *)
let rec py_type_name (t : ty) =
  match t with
  | TInt -> "int" | TFloat -> "float" | TBool -> "bool" | TStr -> "str" | TNone -> "NoneType"
  | TBytes -> "bytes" | TByteArray -> "bytearray" | TArray _ -> "array"
  | TList _ -> "list" | TDict _ -> "dict" | TSet _ -> "set" | TFrozenSet _ -> "frozenset"
  | TTuple _ | TTupleOf _ -> "tuple"
  | TFixed k -> if fixed_is_float k then "float" else "int"   (* what CPython holds *)
  | TLiteral (b, _) -> py_type_name b
  | TMaybe t -> py_type_name (or_none t)
  | TFunc _ -> "function"
  | TClass c -> c.cname
  | TOptional t -> py_type_name t ^ " | NoneType"
  | TEnum en -> en.ename
  | TUnion ts -> String.concat " | " (List.map py_type_name ts)
  | t -> ty_name t

let narrow_expected t = C.Id (c_string (py_type_name t))

let union_names (t : ty) =
  match t with
  | TUnion ts -> C.Id (c_string (String.concat "|" (List.map py_type_name ts)))
  | _ -> C.Id "nullptr"

let field_where (x : expr) =
  match x.e with
  | Field (_, c, f) -> C.Id (c_string (Printf.sprintf "field '%s' of '%s'" f.fname c.cname))
  | _ -> C.Id "nullptr"

(* The closures of the module being lowered with the name CPython's errors give them
   (outer.<locals>.<lambda>), which Decls.lower_module sets *)
let closure_names : (func * string) list ref = ref []

(* A parameter's default as C++ in a constant context (Decls sets it: Decls.default_text's) *)
let lower_default : (expr -> string option) ref = ref (fun _ -> None)

(* The nested def a local holds: a variable assigned once, by its def (Decls.make_fctx fills it
   from each body), whose value boxed as an Any keeps the def's name and parameters *)
let def_closures : (int, func) Hashtbl.t = Hashtbl.create 16
let def_generics : (int, expr) Hashtbl.t = Hashtbl.create 4   (* ... an instance of a generic function *)

let note_def_closures (body : stmt list) =
  let counts = Hashtbl.create 8 and defs = ref [] and generics = ref [] in
  let bump (v : var) = Hashtbl.replace counts v.vid (1 + Option.value (Hashtbl.find_opt counts v.vid) ~default:0) in
  List.iter (iter_stmt (fun (s : stmt) ->
      match s.s with
      | Assign (v, { e = Closure g; _ }) when g.name = v.vname -> bump v; defs := (v, g) :: !defs
      | Assign (v, ({ e = GenericRef _; _ } as e)) -> bump v; generics := (v, e) :: !generics
      | Assign (v, _) | AugLocal (v, _, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> bump v
      | Unpack (vs, _) -> List.iter bump vs
      | _ -> ())) body;
  List.iter (fun ((v : var), g) -> if Hashtbl.find_opt counts v.vid = Some 1 then Hashtbl.replace def_closures v.vid g) !defs;
  List.iter (fun ((v : var), e) -> if Hashtbl.find_opt counts v.vid = Some 1 then Hashtbl.replace def_generics v.vid e) !generics

(* The other defs of a function or a method with a parameter of Iterable or Sequence, those whose bodies check, and the parameters' kinds *)
let read_kinds md loc = match Hashtbl.find_opt Syntax.Read_params.of_def (md, loc) with Some d -> d.params | None -> []
let func_variants (f : func) =
  if read_kinds f.fmod f.floc_ = [] || f.name = "" || f.name.[0] = '$' then []
  else match Hashtbl.find_opt Semantic.Context.pctx.module_globals f.fmod with
    | None -> []
    | Some globals -> List.filter_map (fun k -> match Hashtbl.find_opt globals (Syntax.Overloads.variant k f.name) with
        | Some (Semantic.Context.GFunc g) when g.fmod = f.fmod && not (Hashtbl.mem Semantic.Check.read_failed (g.fmod, g.floc_)) -> Some g
        | _ -> None) (List.init 9 succ)
let meth_variants (m : meth) =
  if read_kinds m.mcls.cmod m.mloc = [] || m.mname = "" || m.mname.[0] = '$' then []
  else List.filter_map (fun k -> List.find_opt (fun (o : meth) -> o.mname = Syntax.Overloads.variant k m.mname
                                                                    && not (Hashtbl.mem Semantic.Check.read_failed (o.mcls.cmod, o.mloc))) m.mcls.methods) (List.init 9 succ)

(* A value boxed as an Any (snakehead::box): its C++ [c] of int kind [k] *)
let box_value (x : expr) ((c : C.expr), k) =
  match x.ty with
  | TNone -> C.Call (C.Id "snakehead::Any", [])
  | TInt -> C.Call (C.Id "snakehead::box", [ (if k = KInt then c else C.Call (C.Id "snakehead::Int", [ c ])) ])
  | TStr -> C.Call (C.Id "snakehead::box", [ as_str_object x c ])
  | TFunc _ ->
    (* a function value of dynamic code: its name and parameters, for a call by keyword, its
       defaults, and CPython's errors (Dyn_conv.function_text) *)
    let x = match x.e with
      | Local v when Hashtbl.mem def_closures v.vid -> { x with e = Closure (Hashtbl.find def_closures v.vid) }
      | Local v when Hashtbl.mem def_generics v.vid -> { x with e = (Hashtbl.find def_generics v.vid).e }
      | _ -> x in
    let c = match x.e with
      | GenericRef (f, tys) -> C.Id (func_cpp f ^ "<" ^ String.concat ", " (List.map cty tys) ^ ">")
      | _ -> c in
    let lents = match x.e with
      | FuncRef f | Closure f -> Some (Semantic.Given.func_lents f)
      | BoundMethod (_, m) -> Some (Semantic.Given.meth_lents m)
      | _ -> None in
    (* (a decorated function by its own name: Syntax.Decorate) *)
    let written modname name line shown = Option.value (Syntax.Ctxmgr.source_name ?file:(Hashtbl.find_opt mod_files modname) name line) ~default:shown in
    let name, params = match x.e with
      | FuncRef f -> (written f.fmod f.name f.floc_.line @@ (if f.fmod = built_ins_module then "<built-in>" else "") ^ Semantic.Names.shown (func_shown f), Some f.fsig.params)
      | Closure f ->
        let own = if f.name = "lambda" then "<lambda>" else f.name in
        ((match List.assq_opt f !closure_names with Some n -> n | None -> own), Some f.fsig.params)
      | GenericRef (f, _) -> (written f.fmod f.name f.floc_.line @@ Semantic.Names.shown (func_shown f), Some f.fsig.params)
      | BoundMethod (_, m) -> (written m.mcls.cmod m.mname m.mloc.line @@ Syntax.Redefined.written_name m.mcls.cname ^ "." ^ m.mname, Some m.msig.params)
      | _ -> ("function", None) in
    let default_of (p : param) = match p.pdefault with
      | None | Some { e = Local { vglobal = None; _ }; _ } -> None
      | Some d -> !lower_default d in
    (* a module's function: one object, whoever reads it (a generator function's C++ is a class) *)
    let tag = match x.e with
      | FuncRef { generator = Some _; _ } -> (match x.e with FuncRef f -> Some (func_cpp f) | _ -> None)
      | FuncRef { extern = None; captures = []; _ } | GenericRef ({ generator = None; _ }, _) ->
        Some (Printf.sprintf "snakehead::dyn::FunctionTag<&%s>" (Cppgen.Emit.expr c))
      | _ -> None in
    (* (one with a parameter of Iterable or Sequence: the def that takes what the call gives) *)
    let variants = match x.e with
      | FuncRef f -> (fun _ -> match func_variants f with
          | [] -> ""
          | vs -> Dyn_conv.variants_text ~default_of ~kinds:(read_kinds f.fmod f.floc_) f.fsig.params
                    (List.map (fun (g : func) -> { Dyn_conv.vparams = g.fsig.params; vlents = Semantic.Given.func_lents g; vret = g.fsig.ret; vcall = func_cpp g }) vs))
      | BoundMethod (_, m) when meth_variants m <> [] -> failwith (Printf.sprintf "line %d: a bound method with a parameter of Iterable or Sequence as a value of dynamic code does not compile to C++ yet" x.loc.line)
      | _ -> fun _ -> "" in
    C.Id (Dyn_conv.function_text ?tag ?lents ~variants ~fty:x.ty ~name ~params ~default_of (Cppgen.Emit.expr c))
  | TIter t when Dyn_conv.box_text x.ty "" = None ->
    failwith (Printf.sprintf "line %d: a generator of %s in dynamic code does not compile to C++ yet (snakehead run runs it, on the VM)" x.loc.line (ty_name t))
  | TGen (t, _, _) when Dyn_conv.box_text x.ty "" = None ->
    failwith (Printf.sprintf "line %d: a generator of %s in dynamic code does not compile to C++ yet (snakehead run runs it, on the VM)" x.loc.line (ty_name t))
  | TGen (_, TAny, _) -> C.Call (C.Id "snakehead::dyn::from_generator", [ c ])
  | TGen (_, s, _) when s <> TNone && Dyn_conv.to_text s "v" <> None -> C.Id (Option.get (Dyn_conv.box_text x.ty (Cppgen.Emit.expr c)))
  | TIter _ | TGen _ -> C.Call (C.Id "snakehead::dyn::from_iterator", [ c ])
  | TUnion _ when is_union x.ty ->
    (* the member it holds, boxed (std::monostate is None) *)
    (need "variant"; C.Call (C.Id "std::visit", [ C.Id (Printf.sprintf "[](const auto& v) { return snakehead::%s(v); }" (if Dyn_conv.has_typed_list x.ty then "dyn::boxed" else "box")); c ]))
  (* a list of tuples of dynamic code: a copy, each tuple one of Anys, as the VM's *)
  | TList (TTuple _ | TEnum _) -> C.Call (C.Id "snakehead::dyn::box_copy", [ c ])
  | TTuple _ when Dyn_conv.has_typed_list x.ty -> C.Call (C.Id "snakehead::dyn::boxed", [ c ])
  | _ -> C.Call (C.Id "snakehead::box", [ c ])

(* The s[i] that are only compared with a character ([compared_codes], set where their comparison is
   lowered, before they are), and the temporaries that hold the code point of one (tested_read) *)
let compared_codes : unit An.Phys.t = An.Phys.create 16
let code_temps : (string, unit) Hashtbl.t = Hashtbl.create 16
let is_to_union = function ToUnion _ -> true | _ -> false
let only_compared (x : expr) (with_ : expr) =
  match (x.e, with_.e) with
  | Index ({ ty = TStr; _ }, _), Str s when code_point_literal s <> None && Semantic.Effects.op_tested x -> An.Phys.replace compared_codes x ()
  | _ -> ()
(* ... or looked for in a literal (builtin_call's Contains), or given to ord() *)
let only_looked_for (callee : callee) (args : expr list) =
  match (callee, args) with
  | Builtin { bk = Contains _; _ }, [ { e = Str s; _ }; ({ e = Index ({ ty = TStr; _ }, _); _ } as x) ]
    when (not (String.contains s '\000')) && Semantic.Effects.op_tested x -> An.Phys.replace compared_codes x ()
  | Builtin { bk = Ord; _ }, [ ({ e = Index ({ ty = TStr; _ }, _); _ } as x) ] when Semantic.Effects.op_tested x -> An.Phys.replace compared_codes x ()
  | _ -> ()

(* s[i] of a str, lowered to [c], as the code point it is (snakehead::str::code_at): where it is
   only compared with a character, no str is made for it. None for another expression, and for
   one held in a temporary. *)
let rec code_of_index (x : expr) (c : C.expr) =
  match (x.e, c) with
  | Index _, C.Id t when Hashtbl.mem code_temps t -> Some c   (* (tested: tested_read) *)
  | _, C.Lined (_, c) -> code_of_index x c
  | _, C.Index (C.Lined (k, s), i) when k = C.mark_text -> code_of_index x (C.Index (s, i))
  | _, C.Call (C.Dot (C.Lined (k, s), "unchecked"), [ i ]) when k = C.mark_text -> code_of_index x (C.Call (C.Dot (s, "unchecked"), [ i ]))
  | Index ({ ty = TStr; _ }, _), C.Index (s, i) -> Some (C.Call (C.Dot (s, "code_at"), [ i ]))
  | Index ({ ty = TStr; _ }, _), C.Call (C.Dot (s, "unchecked"), [ i ]) -> Some (C.Call (C.Dot (s, "code_unchecked"), [ i ]))
  | _ -> None

(* A place of the function being lowered that names an attribute (snakehead::dyn::Site): a constant
   of it, declared first in its body (a generator's: of its struct); none in a constant expression,
   which has no function. *)
let site_ty = "static constinit const snakehead::dyn::Site"
let dyn_site fx name =
  if fx.m.mod_name = "" then None
  else begin
    let n = fresh fx ("site_" ^ name) in
    fx.frame_decls := !(fx.frame_decls) @ [ C.s (C.Decl (site_ty, n, C.Brace [ C.Id (c_string name) ])) ];
    Some n
  end

(* A call of a built-in, its arguments lowered already (by parameter, with their int kinds in
   [kargs]): a function or a method of the first argument as its facts name it
   (Hir.builtin_info), or a form written here. *)
let builtin_call ?(site = fun _ -> None) (e : expr) (b : builtin) (args : expr list) (cargs : C.expr list) (kargs : (C.expr * ik) list) =
  let cargs = match b.bk with
    | IterOp ("map" | "filter" | "filter_true" | "zip" | "enumerate") ->
      (* a source that may be held elsewhere (Let_go) is not closed with the iterator *)
      List.map2 (fun (a : expr) c -> match a.ty, a.e with
          | (TIter _ | TGen _), Call (Builtin { bk = IterOp _; _ }, _, _) -> c
          | (TIter _ | TGen _), _ when not (Semantic.Let_go.made a) -> C.Call (C.Id "snakehead::borrow", [ c ])
          | _ -> c) args cargs
    | _ -> cargs in
  let first_ty = match args with a :: _ -> a.ty | [] -> TNone in
  match (b.info.bcall, b.bk) with
  | CFunc ("snakehead::ord" as f), Ord ->
    (* ord(s[i]): the code point, no str made of s[i] *)
    (match (args, cargs) with
     | [ x ], [ c ] -> (match code_of_index x c with Some c -> C.Call (C.Id "snakehead::ord_code", [ c ]) | None -> C.Call (C.Id f, [ c ]))
     | _ -> C.Call (C.Id f, cargs))
  | CFunc n, _ when String.starts_with ~prefix:"snakehead::overload_" n ->
    (* an overloaded function's result as its chosen overload gives it (SPEC.md 4.3 row 12): the
       function's name and the types, for the TypeError's text *)
    let fname = match args with { e = Call (Func fn, _, _); _ } :: _ -> fn.name
      | { e = (Call ((Method m | Super m), _, _) | Operator (_, _, m, _, _)); _ } :: _ -> m.mcls.cname ^ "." ^ m.mname
      | _ -> internal "%s of no call" n in
    let names = if n = "snakehead::overload_not_none" then [] else [ union_names first_ty ] in
    C.Call (C.Id n, cargs @ [ C.Id (c_string fname); narrow_expected e.ty ] @ names)
  (* a dynamic loop's iterator is its own (made for the loop): nothing to borrow *)
  | _, IterOp "borrow" when (match args with [ { e = Call (Builtin { bk = Dyn _; _ }, _, _); _ } ] -> true | _ -> false) -> List.hd cargs
  | CFunc n, _ when Semantic.Effects.exception_texts e <> [] || !Semantic.Hold.unseen_classes && Semantic.Effects.is_exception_text b.info.bcall ->
    (* snakehead::exception_str -> snakehead::exception_own_str *)
    let p = String.length "snakehead::exception_" in
    C.Call (C.Id ("snakehead::exception_own_" ^ String.sub n p (String.length n - p)), cargs)
  | CFunc ("snakehead::set_constant" as f), SetLit ->
    let elt = match e.ty with TSet t -> cty t | _ -> assert false in
    C.Call (C.Id (f ^ "<" ^ elt ^ ">"), [ C.Braced (None, cargs) ])
  (* a log call's test of its level: of the logger's name and the level as template arguments, whose byte it reads *)
  | CFunc ("snakehead::log::on" as f), _ ->
    (match args with
     | [ { e = Str name; _ }; { e = Int level; _ } ] -> C.Call (C.Id (Printf.sprintf "%s<%s, %Ld>" f (c_string name) level), [])
     | _ -> assert false)
  | CFunc n, _ when String.starts_with ~prefix:"std::get<" n -> 
    need_parts first_ty;
    let part = match first_ty, int_of_string_opt (String.sub n 9 (String.length n - 10)) with
      | TTuple ts, Some k when k < List.length ts -> List.nth ts k
      | _ -> TNone in
    (match cargs with
     | [ whole ] -> loaded_part part whole (fun x -> C.Call (C.Id n, [ x ]))
     | _ -> C.Call (C.Id n, cargs))
  | CFunc n, _ -> C.Call (C.Id (Semantic.Ffi.destructor_runs n), cargs)
  | CMethod "pop", _ when asserted () && (match args with [ l ] -> Semantic.Relations.nonempty l | _ -> false) ->
    C.Call (C.Dot (proven_call "proven_filled" cargs e.loc, "pop"), [])
  | CMethod ("get_or_none" as n), _ -> C.Call (of_plain_keys (List.hd args) (C.Dot (List.hd cargs, n)), List.tl cargs)
  | CMethod n, _ -> C.Call (C.Dot (List.hd cargs, n), List.tl cargs)
  (* a union printed: its text is chosen by the member it holds *)
  | CForm, Print (stderr, sep_end) ->
    let cargs = List.map2 (fun (a : expr) c -> if is_union a.ty then union_text "union_text_" c else c) args cargs in
    let name = match (stderr, sep_end) with
      | false, false -> "snakehead::print" | true, false -> "snakehead::print_stderr"
      | false, true -> "snakehead::print_with" | true, true -> "snakehead::print_stderr_with" in
    C.Call (C.Id name, cargs)
  | CForm, Contains neg when (match args with [ { e = Str s; _ }; { ty = TStr; _ } ] -> not (String.contains s '\000') | _ -> false) ->
    (* c in "abc": looked for in the literal, no str made of it, nor of s[i] *)
    let text = match args with { e = Str s; _ } :: _ -> C.Id (c_string s) | _ -> assert false in
    let part = List.nth cargs 1 in
    let x = List.nth args 1 in
    let c = C.Call (C.Id "snakehead::text_has", [ text; Option.value (code_of_index x part) ~default:(as_str_object x part) ]) in
    if neg then C.Un ("!", c) else c
  | CForm, Contains neg ->
    let c = C.Call (of_plain_keys (List.nth args 0) (C.Dot (List.nth cargs 0, "contains")), [ List.nth cargs 1 ]) in
    if neg then C.Un ("!", c) else c
  | CForm, DictLit ->
    let rec pairs = function k :: v :: rest -> C.Braced (None, [ k; v ]) :: pairs rest | _ -> [] in
    if cargs = [] then C.Call (C.Id (cty e.ty), []) else C.Braced (Some (cty e.ty), pairs cargs)
  | CForm, SetLit -> if cargs = [] then C.Call (C.Id (cty e.ty), []) else C.Braced (Some (cty e.ty), cargs)
  | CForm, StrOf when is_union first_ty ->
    C.Call (C.Id "snakehead::str", [ union_text "union_text_" (List.hd cargs) ])
  | CForm, ReprOf when is_union first_ty ->
    C.Call (C.Id "snakehead::str", [ union_text "union_repr_" (List.hd cargs) ])
  | CForm, StrOf when open_optional first_ty <> None -> C.Call (C.Id "snakehead::str", [ C.Call (C.Id "snakehead::str_text", cargs) ])
  | CForm, StrOf when (match first_ty with TEnum _ -> true | _ -> false) ->
    C.Call (C.Id "snakehead::str", [ C.Call (C.Id "to_text", cargs) ])
  | CForm, StrOf ->
    (* to_str has Int, double and bool overloads: an int literal or std::int64_t is passed as a snakehead::Int *)
    let a, k = List.hd kargs in
    C.Call (C.Id "snakehead::to_str", [ (if first_ty = TInt && k <> KInt then C.Call (C.Id "snakehead::Int", [ a ]) else a) ])
  | CForm, ReprOf when (match first_ty with TVar _ -> true | t -> open_optional t <> None) -> C.Call (C.Id "snakehead::repr_of", cargs)
  | CForm, ReprOf when (match first_ty with TTuple _ -> true | _ -> false) ->
    (* a tuple: the runtime's (argument-dependent lookup would look in std only) *)
    C.Call (C.Id "snakehead::str", [ C.Call (C.Id "snakehead::repr_text", cargs) ])
  | CForm, ReprOf when (match first_ty with TClass c -> c.value | _ -> false) ->
    (* a frozen value dataclass: not an Object, so the runtime's is not found by argument-dependent lookup *)
    C.Call (C.Id "snakehead::str", [ C.Call (C.Id "snakehead::repr_text", cargs) ])
  | CForm, ReprOf when first_ty <> TStr ->
    (* an Enum member: its repr_text, found next to it; an object: its repr_ *)
    C.Call (C.Id "snakehead::str", [ C.Call (C.Id "repr_text", cargs) ])
  | CForm, ReprOf -> C.Call (C.Id "snakehead::repr", cargs)
  (* an Enum's helpers take the enum type: Color{} picks the overload *)
  | CForm, EnumName -> C.Call (C.Id "snakehead::str", [ C.Call (C.Id "enum_name_", cargs) ])
  | CForm, AssertFail -> (
    match cargs with
    | [ m ] ->
      (* the message as the str holds it (a NUL is legal); raised, the statement's test after it *)
      C.Call (C.Id "snakehead::raise_assertion", [ C.Call (C.Id "snakehead::str", [ m ]) ])
    | _ -> C.Call (C.Id "snakehead::raise_kind", [ C.Id "snakehead::FaultKind::AssertionError"; C.Id "\"\"" ]))
  (* the object a class's static and class methods run on when called on the class itself *)
  | CForm, ClassObject c when c.value -> C.Id (cls_cpp c ^ "{}")
  | CForm, ClassObject c -> C.Call (C.Id ("snakehead::class_object<" ^ cls_cpp c ^ ">"), [])
  | CForm, EnumAll en -> C.Call (C.Id "enum_members_", [ C.Id (enum_cpp en ^ "{}") ])
  | CForm, (EnumOf _ | EnumNamed _ | StoreFixed _ | WrapFixed _) -> assert false   (* lowered by lexpr_k *)
  (* Any (snakehead::Any, runtime/include/snakehead/any.hpp): a value boxed, tested and read back *)
  | CForm, AnyBox -> box_value (List.hd args) (List.hd kargs)
  | CForm, AnyIs (TLiteral (TInt, [])) -> C.Call (C.Id "snakehead::dyn::is_just_int", cargs)
  (* (in a program with Enums of dynamic code: an IntEnum's member is an int, a StrEnum's a str) *)
  | CForm, AnyIs ((TInt | TStr) as t) when Semantic.Types.objects_as_prims () ->
    C.Call (C.Id (if t = TInt then "snakehead::dyn::is_int" else "snakehead::dyn::is_str"), cargs)
  | CForm, AnyGet ((TInt | TStr) as t) when Semantic.Types.objects_as_prims () ->
    C.Call (C.Id (if t = TInt then "snakehead::dyn::to_int" else "snakehead::dyn::to_str"), cargs)
  | CForm, AnyIs (TEnum _ as t) -> C.Call (C.Id ("snakehead::dyn::is_enum<" ^ cty t ^ ">"), cargs)
  | CForm, AnyGet (TEnum en as t) -> C.Call (C.Id ("snakehead::dyn::to_enum<" ^ cty t ^ ">"), cargs @ [ C.Id (c_string en.ename) ])
  | CForm, IsType (TClass c) -> C.Call (C.Id (any_form "snakehead::any_is" (TClass c)), cargs)
  | CForm, IsType t -> C.Call (C.Id ("snakehead::dyn::is_type<" ^ Dyn_conv.asked t ^ ">"), cargs)
  | CForm, AnyIs t -> C.Call (C.Id (any_form "snakehead::any_is" t), cargs)
  | CForm, AnyGet t -> C.Call (C.Id (any_form "snakehead::unbox" t), cargs @ (match args with [ x ] -> [ field_where x ] | _ -> []))
  (* snakehead.narrow(T, x) (runtime/include/snakehead/any.hpp): by what x is *)
  | CForm, Narrow t -> (
    match first_ty with
    | TAny -> C.Call (C.Id (any_form "snakehead::narrow_any" t), cargs)
    | TClass b | TOptional (TClass b) ->
      let k = match t with TClass k -> k | _ -> internal "narrow to a %s" (ty_name t) in
      C.Call (C.Id (Printf.sprintf "snakehead::narrow_object<%s, %s>" (desc_owner k) (desc_owner b)), cargs)
    | TUnion ts -> (
      (* the member that is T, or the one class related to T's (Check.snakehead_narrow) *)
      let rec index i f = function [] -> None | m :: rest -> if f m then Some i else index (i + 1) f rest in
      match index 0 (equal_ty t) ts with
      | Some k -> C.Call (C.Id (Printf.sprintf "snakehead::narrow_member<%d>" k), cargs)
      | None -> (
        let d = match t with TClass d -> d | _ -> internal "narrow to a %s, no member" (ty_name t) in
        let related = function
          | TClass c -> subclass c d || subclass d c
          | _ -> false in
        match index 0 related ts with
        | Some k -> C.Call (C.Id (Printf.sprintf "snakehead::narrow_member_object<%d, %s>" k (desc_owner d)), cargs)
        | None -> internal "narrow to %s, no member" d.cname))
    | ft -> internal "narrow of a %s" (ty_name ft))
  (* reflection (step 1, runtime/include/snakehead/reflect.hpp): a typed one takes its result's
     C++ type and the type asked for as template arguments, and that type's descriptor last *)
  | CForm, Reflect (op, None) -> C.Call (C.Id ("snakehead::reflect::" ^ op), cargs)
  (* reflect.get_list/get_dict (step 2): the container's C++ type, and its Python text for the error *)
  | CForm, Reflect ((("get_list" | "get_dict") as op), Some t) ->
    C.Call (C.Id (Printf.sprintf "snakehead::reflect::%s<%s>" op (cty t)), cargs @ [ C.Id (c_string (ty_name t)) ])
  | CForm, Reflect (op, Some t) ->
    C.Call (C.Id (Printf.sprintf "snakehead::reflect::%s<%s, %s>" op (cty e.ty) (cty t)), cargs @ [ C.Id (type_desc t) ])
  (* jobs (runtime/include/snakehead/jobs.hpp): the executor, the function through a lambda of its
     parameters' C++ types (None's result as snakehead::NoneType), the arguments after it *)
  | CForm, JobSubmit -> (
    match args with
    | _ :: { e = FuncRef f; _ } :: _ ->
      let ps = List.mapi (fun i (p : param) -> (cty p.pty, Printf.sprintf "a%d" i)) f.fsig.params in
      let call = Printf.sprintf "%s(%s)" (func_cpp f) (String.concat ", " (List.map snd ps)) in
      let lambda = Printf.sprintf "+[](%s) -> %s { %s }"
          (String.concat ", " (List.map (fun (t, n) -> t ^ " " ^ n) ps))
          (cty f.fsig.ret)
          (if f.fsig.ret = TNone then call ^ "; return {};" else "return " ^ call ^ ";") in
      C.Call (C.Id "snakehead::submit_job", List.hd cargs :: C.Id lambda :: List.tl (List.tl cargs))
    | _ -> internal "line %d: submit() of no module function (Check rejects it)" e.loc.line)
  | CForm, JobOp op -> C.Call (C.Arrow (List.hd cargs, op), List.tl cargs)
  | CForm, ExecutorNew -> C.Call (C.Id "snakehead::make_executor", cargs)
  (* dynamic code (docs/design/microcontroller.md 9.8): snakehead::dyn::eval of the operation's
     number, its name part and the operands boxed; a typed result read back *)
  | CForm, Dyn (("builtin:bound" | "builtin:free" | "builtin:defined") as spec) ->
    (match (args, cargs) with
     | [ _; { e = Str n; _ } ], [ c; _ ] ->
       C.Call (C.Id ("snakehead::dyn::" ^ String.sub spec 8 (String.length spec - 8)), [ c; C.Id (c_string n) ])
     | _ -> internal "line %d: %s of no name" e.loc.line spec)
  (* (a default that the def computed, in the caller, and the function's test for it: Dynamic.defaults) *)
  | CForm, Dyn "builtin:omitted" -> C.Call (C.Id "snakehead::dyn::omitted_value", [])
  | CForm, Dyn "is" when (match args with [ { ty = TAny; _ }; { e = Call (Builtin { bk = Dyn "builtin:omitted"; _ }, _, _); _ } ] -> true | _ -> false) ->
    C.Call (C.Id "snakehead::dyn::is_omitted", [ List.hd cargs ])
  | CForm, Dyn spec ->
    let op = List.hd (String.split_on_char ':' spec) in
    let operands = List.map2 (fun (x : expr) ((c, _) as ck) ->
        match x.ty with
        | TAny -> c
        (* (a boxlist's was made here, whatever name it has by now) *)
        | TList t when t <> TAny && op = "boxlist" -> C.Call (C.Id "snakehead::dyn::box_copy", [ c ])
        | TList t when t <> TAny -> C.Id (Dyn_conv.list_text t (Cppgen.Emit.expr c))
        | t when op = "reflist" -> C.Id (Option.get (Dyn_conv.box_text t (Cppgen.Emit.expr c)))
        | _ -> box_value x ck) args kargs in
    let call, given = match (op, args, operands) with
      | "reflist", _, [ c ] | "boxlist", [ { ty = TList _; _ } ], [ c ] -> (c, TAny)
      (* o.m of a call, looked up before the arguments: at its place, by the name, which is boxed as each operand is *)
      | "builtin", [ _; { e = Call (Builtin { bk = AnyBox; _ }, [ { e = Str name; _ } ], _); _ } ], [ o; _ ]
        when spec = "builtin:method_held" || spec = "builtin:method_there" -> (
        match site name with
        | None -> dyn_operation ~line:e.loc.line spec operands
        | Some at when spec = "builtin:method_held" -> (Known_classes.read o name (C.Call (C.Id "snakehead::dyn::method_held", [ C.Id at; o ])), TAny)
        | Some at -> (C.Call (C.Id "snakehead::dyn::method_there", [ C.Id at; o ]), TAny))
      | _ ->
        let typed = List.map2 (fun (x : expr) c -> match x.e, c with
            | Call (Builtin { bk = AnyBox; _ }, [ y ], _), C.Call (C.Id "snakehead::box", [ raw ]) -> Some (y.ty, raw)
            | _, C.Call (C.Id "snakehead::box", [ raw ]) when x.ty <> TAny -> Some (x.ty, raw)
            | _ -> None) args operands in
        dyn_operation ~site ~typed ~line:e.loc.line spec operands in
    let call = if equal_ty e.ty given || given = TNone || given = TAny then call else C.Call (C.Id "snakehead::box", [ call ]) in
    (match e.ty with
     | t when equal_ty t given -> call
     | TAny | TNone -> call
     | TIter TAny when op = "iter" ->
       (* for x in v: iter(v), walked a step at a time as the VM's (a list read live, a generator
          lazily) *)
       C.Call (C.Id "snakehead::dyn::iterate", [ call ])
     | TBool -> C.Call (C.Id "snakehead::dyn::as_bool", [ call ])
     | TInt -> C.Call (C.Id "snakehead::dyn::as_int", [ call ])
     | TFloat -> C.Call (C.Id "snakehead::dyn::as_float", [ call ])
     | TStr -> C.Call (C.Id "snakehead::dyn::as_str", [ call ])
     (* a, b = v: the tuple of the targets' values, as the C++ holds it (a std::pair, a std::tuple) *)
     | TTuple [ TAny; TAny ] -> C.Call (C.Id "snakehead::dyn::as_pair", [ call ])
     | TTuple ts when List.for_all (fun t -> t = TAny) ts ->
       let items = List.mapi (fun i _ -> Printf.sprintf "snakehead::dyn::item(t, %d)" i) ts in
       C.Call (C.Id (Printf.sprintf "[](const snakehead::Any& t) { return %s{%s}; }" (cty e.ty) (String.concat ", " items)), [ call ])
     | t -> failwith (Printf.sprintf "line %d: dynamic code's %s() giving a %s does not compile to C++ yet (snakehead run runs it, on the VM)" e.loc.line op (ty_name t)))
  | CForm, DynTo (TInt, _) when (match args with [ { e = Call (Builtin { bk = Dyn "builtin:index_of"; _ }, _, _); _ } ] -> true | _ -> false) ->
    (match cargs with [ C.Call (C.Id "snakehead::box", [ c ]) ] -> c | _ -> C.Call (C.Id "snakehead::dyn::to_int", cargs))
  | CForm, DynTo (TFloat, _) when (match args with [ { e = Call (Builtin { bk = Dyn "builtin:real"; _ }, _, _); _ } ] -> true | _ -> false) ->
    (match cargs with [ C.Call (C.Id "snakehead::box", [ c ]) ] -> c | _ -> C.Call (C.Id "snakehead::dyn::to_float", cargs))
  | CForm, DynTo (t, l) when l <> LRead && l <> LLoop && Dyn_conv.has_typed_list t && Dyn_conv.to_text t "" <> None ->
    (* (its argument a tree, as below) *)
    let text = Option.get (Dyn_conv.lent_text ~until:Give_back l t "\001") in
    let at = String.index text '\001' in
    C.Call (C.Id (String.sub text 0 (at - 1)), cargs @ [ C.Id (String.sub text (at + 3) (String.length text - at - 4)) ])
  | CForm, DynTo ((TDict _ | TSet _ | TFrozenSet _ | TOptional (TDict _ | TSet _ | TFrozenSet _)) as t, l) when t <> TDict (TStr, TAny) && Dyn_conv.lent_text l t "" <> None ->
    C.Call (C.Id (Printf.sprintf "[](const snakehead::Any& v) -> %s { return %s; }" (cty t) (Option.get (Dyn_conv.lent_text l t "v"))), cargs)
  | CForm, DynTo ((TUnion _ | TClass _ | TOptional (TClass _) | TEnum _ | TList (TClass _ | TTuple _ | TEnum _ | TUnion _ | TOptional _ | TList _ | TBytes) | TOptional (TList _) | TTuple _ | TTraceback | TOptional TTraceback) as t, _) when Dyn_conv.to_text t "" <> None ->
    (* (a call, its argument a tree: in a text it would keep the name a temporary has before the last ones are given) *)
    let mark = "\001" in
    let text = Option.get (Dyn_conv.to_text t mark) in
    let at = String.index text '\001' in
    if at > 1 && text.[at - 1] = '(' && not (String.contains_from text (at + 1) '\001') && not (String.starts_with ~prefix:"[" text) then
      let rest = String.sub text (at + 1) (String.length text - at - 2) in   (* ", more" of f(x, more) *)
      C.Call (C.Id (String.sub text 0 (at - 1)), cargs @ (if rest = "" then [] else [ C.Id (String.sub rest 2 (String.length rest - 2)) ]))
    else C.Call (C.Id (Printf.sprintf "[](const snakehead::Any& v) -> %s { return %s; }" (cty t) (Option.get (Dyn_conv.to_text t "v"))), cargs)
  (* a function of dynamic code's: one that calls it by what it holds *)
  | CForm, DynTo ((TFunc _ | TOptional (TFunc _)) as t, _) when Dyn_conv.callable_text t "" <> None ->
    C.Call (C.Id (Printf.sprintf "[](const snakehead::Any& v) -> %s { return %s; }" (cty t) (Option.get (Dyn_conv.callable_text t "v"))), cargs)
  | CForm, DynTo (t, l) ->
    let f = match t with
      | TDict (TStr, TAny) when l = LRead -> "to_dict_read"
      | TInt -> "to_int" | TFloat -> "to_float" | TBool -> "to_bool" | TStr -> "to_str" | TBytes -> "to_bytes" | TByteArray -> "to_bytearray"
      | TArray t -> Printf.sprintf "to_array<%s>" (cty t)
      | TGen (TAny, TAny, TAny) -> "to_generator"
      | TList TAny -> "to_list"
      | TTupleOf TAny -> "to_tuple"
      | TList TInt -> "to_list_int" | TList TFloat -> "to_list_float" | TList TBool -> "to_list_bool" | TList TStr -> "to_list_str"
      | TDict (TStr, TAny) -> "to_dict"
      | t -> failwith (Printf.sprintf "line %d: dynamic code's Any used as a %s does not compile to C++ yet (snakehead run runs it, on the VM)" e.loc.line (ty_name t)) in
    (match t with TAny -> List.hd cargs | _ -> C.Call (C.Id ("snakehead::dyn::" ^ f), cargs))
  | CForm, _ -> failwith "builtin_call: a built-in without a form of its own"

(* A call's C++ [ce] where it is used, after the statements [pre]: a host call that can
   re-enter script code only as a statement of its own; one that can raise, inside an
   expression, into a temporary checked before going on (at the top of a statement, the
   statement checks); so one that changes something, for Python's order (Cpp_shape.acts). *)
let checked_call fx sx ~top (e : expr) callee pre ce =
  (match callee with
   | Func { extern = Some { reenters = true; _ }; name; _ } when not top ->
     internal "line %d: the re-entering host call %s inside an expression (Restrictions rejects it)" e.loc.line name
   | _ -> ());
  (* a host function returns a plain std::int64_t; the compiled ones a snakehead::Int *)
  let k = match callee with
    | Func ({ extern = Some x; _ } as f) when e.ty = TInt -> if ffi_int_result f x || Syntax.Int_mode.narrow () then KInt else KRaw
    | callee when e.ty = TInt && Semantic.Field_ranges.result callee <> None -> KRaw
    | Method m when is_host_special m && m.mname = "__len__" && not (Syntax.Int_mode.narrow ()) -> KRaw   (* a std::int64_t len() *)
    | _ -> int_k e in
  let raises = match e.e with Call _ -> Semantic.Effects.call_raises e <> [] | _ -> An.callee_raises callee <> [] in
  if (not top) && raises && e.ty <> TNone then begin
    let t = fresh_temp fx (callee_name callee) in
    (pre @ [ C.s (C.Decl (temp_ty e k, t, C.Eq ce)); check_stmt fx sx ], C.Id t, k)
  end else if (not top) && Semantic.Cpp_shape.acts callee && e.ty <> TNone then begin
    let t = fresh_temp fx (callee_name callee) in
    (pre @ [ C.s (C.Decl (temp_ty e k, t, C.Eq ce)) ], C.Id t, k)
  end else if (not top) && raises then
    internal "line %d: a call that can raise and returns nothing inside an expression (Restrictions rejects it)" e.loc.line
  else (pre, ce, k)

(* A variable's C++ name where it is read or assigned: a module variable (Hir.var.vglobal)
   always fully qualified (::m::x), in its own module too, since a member of the class whose
   method reads it (a field or a method of the same name) would win C++'s lookup. *)
let var_id (v : var) = match v.vglobal with Some md -> module_var_cpp md v.cname_ | None -> v.cname_

(* What a suspension gives into the variable [v], wherever it lives: the cell that the function's closures share, the module's
   namespace, or the generator itself *)
let store_var (v : var) cv =
  let own = C.Id (var_id v) in
  if v.boxed then stores ~refs:(holds_references v.vty) (C.Arrow (own, "value")) (store_into v.vty own cv)
  else if v.vglobal <> None then stores_global own (store_global_into v cv)
  else C.ExprS (C.Bin ("=", own, cv))

(* The test that a module variable the top may leave unassigned is set (Check.flag_var); none for another, nor in the
   top itself *)
let assigned_test fx (v : var) =
  match v with
  | { vmaybe = true; vglobal = Some md; _ } when !init_of <> Some md ->
    let flag = module_var_cpp md (Semantic.Names.cpp (Semantic.Check.flag_name v)) in
    let kind, message =
      if md = fx.m.mod_name then ("NameError", Printf.sprintf "name '%s' is not defined" v.vname)
      else ("AttributeError", Printf.sprintf "module '%s' has no attribute '%s'"
                                (Option.value (Hashtbl.find_opt mod_pynames md) ~default:md) v.vname) in
    Some (C.Call (C.Id "snakehead::var_is_set", [ loaded_global (C.Id flag); C.Id ("snakehead::FaultKind::" ^ kind); C.Id (c_string message) ]))
  | _ -> None

(* An expression inside another: the statements that must run first, its C++ and its int kind.
   Whether there are statements is Semantic.Cpp_shape.needs_pre, which the restrictions read:
   the two must agree. *)
(* [], which is appended to soon: list<T>::to_fill *)
let to_fill (e : expr) = e.e = ListLit [] && (match e.ty with TList _ -> true | _ -> false)

let rec lexpr_k fx sx ?text (e : expr) : C.stmt list * C.expr * ik =
  let e = Option.value (number_operation e) ~default:e in
  let first, last = !stmt_lines in
  let l = e.loc.line in
  (* an operation that fails in this function's own frame, or a call that may raise (the
     callee's frame gives the innermost entry; this frame's entry gives the call's line) *)
  let operation = match e.e with
    | Index _ | Field _ -> true
    (* an int past a float's range, a negative count *)
    | ToFloat _ | Arith ((Syntax.Ast.LShift | Syntax.Ast.RShift), _, _) -> Semantic.Effects.op_raises e <> []
    | Arith (Syntax.Ast.Div, a, _) when Semantic.Effects.float_overflows a -> true
    (* the text of an int past 4300 digits *)
    | Call (Builtin { bk = StrOf | ReprOf; _ }, [ x ], _) when !Syntax.Int_mode.bigint && Semantic.Effects.int_in_text x.ty ->
      Semantic.Check.const_value x = None
    | Arith ((Syntax.Ast.Div | Syntax.Ast.FloorDiv | Syntax.Ast.Mod), _, b) -> (
      (* a division by a constant other than zero cannot fail *)
      match (b.e, Semantic.Check.const_value b) with
      | Float (f, _), _ -> f = 0.0
      | _, Some v -> v = 0L
      | _ -> true)
    | Arith (Syntax.Ast.Pow, a, b) ->
      (* only zero to a negative power fails *)
      let rec const (x : expr) = match (x.e, Semantic.Check.const_value x) with
        | Float (f, _), _ -> Some f
        | ToFloat y, _ -> const y
        | Neg y, _ -> Option.map Float.neg (const y)
        | _, Some v -> Some (Int64.to_float v)
        | _ -> None in
      (match (const a, const b) with Some x, _ when x <> 0.0 -> false | _, Some y -> y < 0.0 | _ -> true)
    | Call (Builtin { info = { bfails; _ }; _ }, _, _) -> bfails
    | Call (c, _, _) ->
      (* a call that may raise: the caller's traceback entry gives the call's line *)
      Semantic.Effects.callee_raises c <> [] || Semantic.Effects.callee_fails c
    | _ -> false in
  if operation && first > 0 && l > !cur_line && l > first && l <= last then begin
    (* an operation on a later line of its statement (a continuation line): its C++ gets that
       line in the source map, as CPython reports an error at the line of the failing operation
       (SPEC.md 4.8). What it is part of has its own line again, when its tests are written after
       this one's *)
    let around = !cur_line in
    cur_line := l;
    let id = fresh_id () in
    Hashtbl.replace fx.m.stmt_locs id e.loc;
    let pre, c, k = lexpr_checked fx sx ?text e in
    cur_line := around;
    (with_src id pre, C.Lined (id, c), k)
  end else lexpr_checked fx sx ?text e

and lexpr_checked fx sx ?text (e : expr) : C.stmt list * C.expr * ik =
  let (pre, _, _) as r = lexpr_shape fx sx ?text e in
  if (pre <> []) <> Semantic.Cpp_shape.needs_pre e then
    internal "line %d: Cpp_shape.needs_pre is %b, but the lowering wrote %s statements before the expression"
      e.loc.line (pre = []) (if pre = [] then "no" else "some");
  match r with
  | pre, c, KRaw -> (
    match past_small e with
    | None -> r
    | Some v -> (pre, int_constant (match c with C.Id s when not (String.contains s '(') -> s | _ -> int_literal v), KInt))
  | _ -> r

and lexpr_shape fx sx ?(text = false) ?(raw = false) (e : expr) : C.stmt list * C.expr * ik =
  match e.e with
  | Widen ({ ty = TFixed k; _ } as x) when text && past_int k ->
    (* printed: to_text(std::uint64_t), the whole range; its own statement, as a u64 read as an
       int has (Cpp_shape.needs_pre) *)
    let pre, c = lexpr fx sx x in
    need "cstdint";
    if !Syntax.Int_mode.bigint then (pre, c, KNone)   (* not tested: the u64 itself *)
    else
    let t = fresh_temp fx "value" in
    (pre @ [ C.s (C.Decl (cty x.ty, t, C.Eq c)) ], C.Id t, KNone)
  | Arith _ when (not raw) && Semantic.Effects.arith_tested e -> tested_arith fx sx e (lexpr_shape fx sx ~text ~raw:true e)
  | Call (Builtin { info = { bcall = CFunc get; _ }; _ }, [ { e = Index (l, i); _ } as x ], _) when part_of_item get x l ->
    (* xs[i][0] of a list of tuples: the one value of the tuple that is read *)
    let pre, xs = seq_k fx sx [ (l, "", false); (i, "", false) ] in
    let (cl, _), (ci, _) = (List.nth xs 0, List.nth xs 1) in
    need_parts x.ty;
    let t = fresh_temp fx "item" in
    let f = "snakehead::item_part<" ^ String.sub get 9 (String.length get - 9) in   (* std::get<0> *)
    (pre @ [ unfilled e.ty t; require_stmt fx sx (C.Call (C.Id f, [ cl; ci; C.Id t ])) ], C.Id t, int_k e)
  | _ when (not raw) && Semantic.Effects.op_tested e -> tested_read fx sx e
  | ToFloat ({ e = Widen { ty = TFixed k; _ }; _ }) when past_int k -> lexpr_shape_ fx sx ~text e
  | _ when (not raw) && Semantic.Effects.result_tested e -> tested_result fx sx ~text e
  | _ -> lexpr_shape_ fx sx ~text ~raw e
and lexpr_shape_ fx sx ?(text = false) ?(raw = false) (e : expr) : C.stmt list * C.expr * ik =
  match e.e with
  | Arith _ when (not raw) && Semantic.Cpp_shape.chain_cut e && not (Semantic.Types.int_folded e) ->
    let pre, c, k = lexpr_shape fx sx ~text ~raw:true e in
    let t = fresh_temp fx "part" in
    (pre @ [ C.s (C.Decl (temp_ty e k, t, C.Eq c)) ], C.Id t, k)
  | Comp (b, v) when listed_range b v <> None ->
    lexpr_k fx sx ~text { e with e = Comp (Option.get (listed_range b v), v) }
  | Comp (b, v) when kept_method b <> None ->
    lexpr_k fx sx ~text { e with e = Comp (Option.get (kept_method b), v) }
  | Comp (b, v) ->
    (* its loops come first, in Python's order with the operands around it (seq_k); its
       variables are declared in them *)
    let pre = !lblock_ref fx sx b in
    if not (Semantic.Hold.reads_as_local v) then (pre, C.Id v.cname_, if v.raw then KRaw else int_k e)
    else
      (* (x := e), or what Hold took into a temporary: read as any other local *)
      let more, c, k = lexpr_k fx sx ~text { e with e = Local v } in
      (pre @ more, c, k)
  | BigInt b -> ([], C.Id (big_literal b), KInt)
  | (Arith _ | Neg _) when !Syntax.Int_mode.bigint && e.ty = TInt && Semantic.Types.const_value e = None
                           && Semantic.Types.const_big e <> None -> (
    (* a constant expression past 64 bits (2**100), or one whose steps pass it: its value,
       written into the program's data as a literal's is *)
    match Semantic.Types.exact_int_const e with
    | Some ({ e = Int _ | BigInt _; _ } as x) -> lexpr_shape fx sx ~text ~raw x
    | _ -> assert false)
  | Int n when e.ty = TFixed U64 ->
    (* u64(0xFFFF_FFFF_FFFF_FFFF): a literal above 2**63 - 1, held in its bits *)
    need "cstdint"; ([], C.Id (Printf.sprintf "std::uint64_t{%LuULL}" n), KNone)
  | Int n when fixed_int_ty e.ty -> ([], C.Call (C.Id ("static_cast<" ^ cty e.ty ^ ">"), [ C.Id (int_literal n) ]), KNone)
  | Int n -> ([], C.Id (int_literal n), if small_int n || Syntax.Int_mode.narrow () then KLit else KRaw)
  | EnumMember (en, i) ->
    ([], C.Id (enum_cpp en ^ "::" ^ Semantic.Names.cpp (fst (List.nth en.members i))), KNone)
  | Float (f, t) -> ([], C.Id (float_literal f t), KNone)
  | Bool b -> ([], C.Id (if b then "true" else "false"), KNone)
  | Str s when String.contains s '\000' ->
    (* a C string literal would end at the NUL: give the length *)
    ([], C.Call (C.Id "snakehead::str", [ text_with_nul s ]), KNone)
  | Str s -> ignore text; ([], C.Id (c_string s), KNone)
  | Bytes s -> ([], bytes_literal s, KNone)
  (* (none for an object's pointer; the runtime's own parameters take nullptr) *)
  (* (a variable that is None and nothing else reads as None itself, which every operation of the runtime takes) *)
  | Local _ when e.ty = TNone && not (Semantic.Effects.has_checked_read e) -> lexpr_k fx sx { e with e = None_ }
  | None_ -> ([], (match e.ty with TOptional _ when String.ends_with ~suffix:"*" (cty e.ty) -> none_pointer | _ -> C.Id "nullptr"), KNone)
  (* a local of dynamic code read where it may not be assigned yet: UnboundLocalError then (the
     read itself placed at line -1, so that it is not checked again) *)
  | Local v when e.loc.line >= 0 && Hashtbl.mem Semantic.Defassign.maybe_unbound (v.vid, e.loc) ->
    let free = Hashtbl.find Semantic.Defassign.maybe_unbound (v.vid, e.loc) in
    lexpr_k fx sx (Semantic.Builtin_facts.call (Dyn (if v.vglobal <> None then "builtin:defined" else if free then "builtin:free" else "builtin:bound")) TAny e.loc
                     [ { e with loc = { e.loc with line = -1 } }; { e = Str v.vname; ty = TStr; loc = e.loc } ])
  | Local v when narrowed_class v.vty e.ty <> None ->
    (* narrowed to a subclass by isinstance() or `type(x) is C`, which tested it: a static_cast *)
    let d = Option.get (narrowed_class v.vty e.ty) in
    let c = if v.boxed then loaded (C.Arrow (C.Id v.cname_, "value"))
      else if v.vglobal <> None then loaded_var v (C.Id (var_id v)) else C.Id (var_id v) in
    ([], C.Call (C.Id ("static_cast<" ^ desc_owner d ^ "*>"), [ object_of v.vty c ]), KNone)
  | Local v when v.boxed -> ([], loaded (C.Arrow (C.Id v.cname_, "value")), int_k e)   (* in its cell *)
  | Local v when v.vglobal <> None -> ([], loaded_var v (C.Id (var_id v)), if v.raw then KRaw else int_k e)
  | Local v when Eager.room v <> None && not (Eager.lends v e) ->
    (* a str that grows in place (Eager), read where its object may be kept *)
    ([], C.Call (C.Id "snakehead::own::share", [ C.Id (var_id v); C.Id (Option.get (Eager.room v)) ]), KNone)
  | Local v -> ([], C.Id (var_id v), if v.raw then KRaw else int_k e)
  | TypeRef t -> ([], C.Id (type_desc t), KNone)
  | TypeOf x -> (
    let pre, c = lexpr fx sx x in
    match x.ty with
    | TClass k when not k.value -> (pre, C.Call (C.Id "snakehead::type_of", [ c ]), KNone)
    | TOptional (TClass _) -> (pre, C.Call (C.Id "snakehead::type_of", [ c ]), KNone)
    | t -> (pre, C.Id (type_desc t), KNone))   (* known when compiling (the checker reads no effect away) *)
  | InstanceOf (x, k) ->
    let pre, c = lexpr fx sx x in
    let c = object_of x.ty c in
    if k.tparams <> [] then
      (* a generic class: an object of any instance of it, which share its type id *)
      let id = Printf.sprintf "snakehead::type_id(\"%s\", \"%s\")" (Hir.py_module_of k) k.cname in
      (pre, C.Call (C.Id "snakehead::is_of_generic", [ c; C.Id id ]), KNone)
    else
    (pre, C.Call (C.Id ("snakehead::is<" ^ desc_owner k ^ ">"), [ c ]), KNone)
  | Const { kruntime = Some r; _ } -> ([], C.Id (runtime_const_cpp r), KNone)
  | Const { kcls = Some c; kname; _ } ->
    (* a ClassVar: a static constant of the struct *)
    ([], C.Id (cls_cpp c ^ "::" ^ const_member c kname), if e.ty = TInt then KRaw else KNone)
  | Const { kvalue = { e = BigInt b; _ }; _ } -> ([], C.Id (big_literal b), KInt)   (* past 64 bits: the literal again *)
  | Const k when Semantic.Cpp_shape.constant_by_value k ->
    lexpr_k fx sx (match k.kint with Some n -> { e with e = Int n } | None -> { k.kvalue with loc = e.loc })
  | Const k -> ([], C.Id (const_cpp k), if e.ty = TInt then KRaw else KNone)   (* constexpr std::int64_t *)
  | Self -> ([], self_expr fx, KNone)
  | Field (obj, c, f) ->
    let pre, o = lexpr fx sx obj in
    (pre, field_read fx o obj f, field_k e c f)
  | Call (Builtin { bk = (EnumOf en | EnumNamed en) as b; _ }, [ x ], _) ->
    (* Color(value), Color[name]: the error is raised here, so that it is reported at this line *)
    let by_name = (match b with EnumNamed _ -> true | _ -> false) in
    let px, cx = lexpr fx sx x in
    let n = enum_cpp en in
    let pv, cv = match cx with
      | C.Id _ -> ([], cx)
      | _ ->
        let v = fresh_temp fx "value" in
        ([ C.s (C.Decl (cty x.ty, v, C.Eq cx)) ], C.Id v) in
    let at = fresh_temp fx "member" in
    (* raised, then tested at this line: KeyError(name), or ValueError with the text that
       enum_missing_ (not inlined) makes on the cold path *)
    let raise =
      if by_name then C.Call (C.Id "snakehead::raise_key_error", [ C.Call (C.Id "snakehead::box", [ cv ]) ])
      else C.Call (C.Id "snakehead::raise_kind", [ C.Id "snakehead::FaultKind::ValueError";
                                                   C.Call (C.Id "enum_missing_", [ C.Id (n ^ "{}"); cv; C.Line e.loc.line ]) ]) in
    let error = [ C.s (C.ExprS raise); check_stmt fx sx ] in
    (* a Flag's helpers give the value itself (-1 for none), others the member's position *)
    let at_ty = if is_flag en then (need "cstdint"; "std::int64_t") else "int" in
    (px @ pv @ [ C.s (C.Decl (at_ty, at, C.Eq (C.Call (C.Id (if by_name then "enum_name_index_" else "enum_index_"), [ C.Id (n ^ "{}"); cv ]))));
                 C.s (C.If (C.Bin ("<", C.Id at, C.Id "0"), error, [])) ],
     C.Call (C.Id ("static_cast<" ^ n ^ ">"), [ C.Id at ]), KNone)
  | Call (Builtin { bk = StoreFixed k; _ }, [ x ], _) -> lstore_fixed fx sx k x
  | Call (Builtin { bk = WrapFixed k; _ }, [ x ], _) when Semantic.Check.const_value x <> None ->
    (* a constant: wrapped here, its value as written in the width (u64(-1) is 2**64 - 1) *)
    let v = Option.get (Semantic.Check.const_value x) in
    let bits = match k with I8 | U8 -> 8 | I16 | U16 -> 16 | I32 | U32 -> 32 | _ -> 64 in
    let w =
      if bits = 64 then v
      else begin
        let m = Int64.logand v (Int64.pred (Int64.shift_left 1L bits)) in
        let signed = match k with I8 | I16 | I32 -> true | _ -> false in
        if signed && Int64.compare m (Int64.shift_left 1L (bits - 1)) >= 0 then Int64.sub m (Int64.shift_left 1L bits) else m
      end in
    let lit =
      if k = U64 && Int64.compare w 0L < 0 then Printf.sprintf "std::uint64_t{%LuULL}" w
      else if Int64.equal w Int64.min_int then "INT64_MIN"
      else Int64.to_string w in
    ([], C.Call (C.Id ("static_cast<" ^ fixed_cty k ^ ">"), [ C.Id lit ]), KNone)
  | Call (Builtin { bk = WrapFixed k; _ }, [ x ], _) ->
    let px, cx =
      if !Syntax.Int_mode.bigint && x.ty = TInt && not (machine64 fx.place x) then begin
        (* the width's bits are among the low 64 of an int of any size *)
        let px, cx = llow fx sx x in
        (px, C.Call (C.Id "static_cast<std::int64_t>", [ cx ]))
      end else lint64 fx sx x in
    let unsigned = match k with I8 -> "std::uint8_t" | I16 -> "std::uint16_t" | I32 -> "std::uint32_t" | _ -> "" in
    (* modulo 2**N; the conversion to a signed type keeps the bits (C++20) *)
    let c = match k with
      | I64 when not (fixed_int_ty x.ty) -> cx
      | I64 | U8 | U16 | U32 | U64 -> C.Call (C.Id ("static_cast<" ^ fixed_cty k ^ ">"), [ cx ])
      | _ -> C.Call (C.Id ("static_cast<" ^ fixed_cty k ^ ">"), [ C.Call (C.Id ("static_cast<" ^ unsigned ^ ">"), [ cx ]) ]) in
    (px, c, KNone)
  | FuncRef ({ generator = Some _; _ } as f) ->   (* a class in C++: what makes one *)
    let ps = List.mapi (fun i (p : param) -> (cty p.pty, Printf.sprintf "a%d" i)) f.fsig.params in
    ([], C.Id (Printf.sprintf "+[](%s) -> %s { return snakehead::make<%s>(%s); }" (String.concat ", " (List.map (fun (t, a) -> t ^ " " ^ a) ps))
                 (ret_cty f.fsig.ret) (func_cpp f) (String.concat ", " (List.map snd ps))), KNone)
  | FuncRef f -> ([], C.Id (func_cpp f), KNone)
  | GenericRef (f, tys) -> ([], C.Id (func_cpp f ^ "<" ^ String.concat ", " (List.map cty tys) ^ ">"), KNone)
  | BoundMethod (x, m) ->
    (* the object read now, the method called through its pointer (virtual, as in Python) *)
    let pre, c = lexpr fx sx x in
    let owner = match x.e with
      | Local ({ vty = TVar _; _ } as v) when is_protocol m.mcls ->
        (* a parameter typed as a Protocol: the class it stands for *)
        (need "type_traits"; "std::remove_pointer_t<" ^ cty v.vty ^ ">")
      | _ -> cls_cpp (seen_by x m.mcls) in
    (pre, C.Call (C.Id "snakehead::bind_method", [ c; C.Id ("&" ^ owner ^ "::" ^ method_cpp_name m) ]), KNone)
  | Closure f ->
    (* its struct with the captured values, read now (self first, in a method) *)
    let self_ = if f.captures_self <> None then [ self_expr fx ] else [] in
    let struct_ = closure_struct f ^ template_args f.fast.type_params in
    let made = C.Braced (Some struct_, self_ @ List.map (fun (v : var) -> C.Id v.cname_) f.captures) in
    (* (dynamic code can ask whether two functions are one: a `lambda: 0` run twice makes two, though it captured nothing. But
       a generator expression's, which Check made, no one sees; nor one that is called and no more, whose local is of its own type) *)
    if self_ = [] && not (Semantic.Direct_fns.is_local f) && not (String.starts_with ~prefix:"_genexpr_" f.name) && f.captures = [] && f.fast.type_params = [] && Hashtbl.mem Semantic.Types.dynamic_mods f.fmod then ([], C.Call (C.Id (cty e.ty ^ "::anew"), [ made ]), KNone)
    else if not (Semantic.Closure_frames.in_frame ~id:(closure_struct f) f) then ([], made, KNone)
    else begin
      (* in its storage, declared first in the body *)
      let store = fresh_plain fx (Semantic.Names.cpp f.name ^ "_frame") in
      fx.frame_decls := !(fx.frame_decls)
                        @ [ C.s (C.Decl (Printf.sprintf "snakehead::stack<snakehead::fn_object<%s, %s>>" (cty e.ty) struct_, store, C.NoInit)) ];
      let pure target = if Shadow.enabled () then C.Lined (C.mark_pure, target) else target in
      ([], C.Call (pure (C.Id "snakehead::in_frame"), [ C.Call (pure (C.Dot (C.Id store, "make")), [ made ]) ]), KNone)
    end
  | CallValue (c, _, _) when Semantic.Effects.value_raises c.ty <> [] ->
    (* it may raise: its value in a temporary, then the check *)
    if e.ty = TNone then
      internal "line %d: a call that can raise and returns nothing inside an expression (Restrictions rejects it)" e.loc.line;
    let pre, call, k = lcall_value fx sx e in
    let t = fresh_temp fx "result" in
    (pre @ [ C.s (C.Decl (temp_ty e k, t, C.Eq call)); check_stmt fx sx ], C.Id t, k)
  | CallValue _ -> lcall_value fx sx e
  | NarrowedAs _ | NotNone _ -> internal "line %d: a narrowing read again is tested (tested_read)" e.loc.line
  | UnionCast x ->
    (* a local union narrowed to some of its members, as the union of those (a field, read
       again, is tested: tested_read) *)
    let pre, c = lexpr fx sx x in
    (pre, C.Call (C.Id ("snakehead::union_cast<" ^ cty e.ty ^ ">"), [ c ]), KNone)
  | WidenUnion x | ToUnion (_, ({ ty = TUnion _; _ } as x)) ->
    (* from a union of some of the members: the member it holds (C++ types of members differ) *)
    let pre, c = lexpr fx sx x in
    let t = cty e.ty in
    need "type_traits"; need "variant";
    (pre, C.Call (C.Id "std::visit", [ C.Id (Printf.sprintf "[](const auto& x) { return %s{std::in_place_type<std::decay_t<decltype(x)>>, x}; }" t); c ]), KNone)
  | ToUnion (k, x) when open_optional e.ty <> None ->
    let of_ name = C.Id (Printf.sprintf "snakehead::%s<%s>" name (cty (Option.get (open_optional e.ty)))) in
    let pre, c = lexpr fx sx x in
    (pre, (if k = 1 then C.Call (of_ "none_of", []) else C.Call (of_ "some_of", [ c ])), KNone)
  | ToUnion (k, x) ->
    let pre, c = lexpr fx sx x in
    let tag = C.Id (Printf.sprintf "std::in_place_index<%d>" k) in
    (pre, C.Braced (Some (cty e.ty), (if x.ty = TNone then [ tag ] else [ tag; c ])), KNone)
  | UnionGet (x, k) ->
    (* narrowed by a test of this member: it is there *)
    let pre, c = lexpr fx sx x in
    (pre, held_value x.ty k c, int_k e)
  | IsInstance (x, k) ->
    let pre, c = lexpr fx sx x in
    (pre, C.Bin ("==", C.Call (C.Dot (c, "index"), []), C.Id (string_of_int k)), KNone)
  | Widen ({ ty = TLiteral _; _ } as x) -> lexpr_k fx sx x   (* a Literal is held as its type *)
  | Widen x when (match (x.ty, e.ty) with TMaybe _, _ | _, TMaybe _ -> true | _ -> false) -> lexpr_k fx sx x   (* held alike *)
  (* a variable that is None alone, as an object or None *)
  | Widen { ty = TNone; e = Local _; _ } -> ([], C.Call (C.Id ("static_cast<" ^ cty e.ty ^ ">"), [ C.Id "nullptr" ]), KNone)
  | Widen ({ ty = TInt; e = Widen _; _ } as x) -> lexpr_k fx sx x   (* int(x) of an i32: read once *)
  | Widen x -> (
    let pre, c = lexpr fx sx x in
    match x.ty with
    | TFixed k when past_int k && not !Syntax.Int_mode.bigint -> internal "line %d: a value an int may not hold is tested (tested_read)" e.loc.line
    | TFixed (I64) -> (pre, c, KRaw)
    | TFixed F64 -> (pre, c, KNone)
    | TFixed F32 -> (pre, C.Call (C.Id "static_cast<double>", [ c ]), KNone)
    | TFixed U64 when !Syntax.Int_mode.bigint -> (pre, C.Call (C.Id "snakehead::Int::from_u64", [ c ]), KInt)   (* above 2**63 - 1 too *)
    | _ -> (pre, C.Call (C.Id ("static_cast<" ^ raw_int () ^ ">"), [ c ]), KRaw))
  | Call (Builtin { bk = Len; _ }, [ l ], _) when asked fx l <> None ->
    let pre, c = lexpr fx sx l in
    (pre, C.Call (C.Dot (c, "size_asked"), [ C.Id (Option.get (asked fx l)) ]), KInt)
  | Call (Builtin { bk = Runtime; info = { bcall = CFunc "snakehead::abs_int"; _ } }, [ a ], _)
    when e.ty = TInt && a.ty = TInt && Semantic.Check.const_value e = None && machine64 fx.place e && machine64 fx.place a ->
    let pre, x, k = lexpr_k fx sx a in
    (pre, proven ~line:e.loc.line (Semantic.Ranges.of_expr (Lazy.force fx.place.ranges) e) (C.Call (C.Id "snakehead::abs64", [ to64 x k ]))
            (C.Call (C.Id "snakehead::abs_int", [ as_int_k x k ])), KRaw)
  | Call (callee, args, order) -> lcall_k fx sx ~top:false e callee args order
  | Arith (op, a, b) when fixed_int_ty e.ty ->
    (* wraps modulo the width (Check.fixed_binop) *)
    let pre, xs = seq_k fx sx [ (a, "", false); (b, "", false) ] in
    let (ca, _), (cb, kb) = match xs with [ x; y ] -> (x, y) | _ -> assert false in
    (* a shift count of any size: past 64 bits it is past every width *)
    let cb = if kb = KInt then C.Call (C.Dot (cb, "clamped"), []) else cb in
    let cb = proven_operand op b cb in
    let k = match e.ty with TFixed k -> k | _ -> assert false in
    (pre, fixed_arith k op ca cb, KNone)
  | Arith (Syntax.Ast.Add, _, _) when joined_parts e <> None ->
    (* xs[a:b] + ys: one list, without one for each part *)
    let b, args = Option.get (joined_parts e) in
    lexpr_k fx sx { e with e = Call (Builtin { b with info = { b.info with bcall = CMethod "join_parts" } }, args, List.init (List.length args) Fun.id) }
  | Arith (Syntax.Ast.Add, a, b) when (match e.ty with TTuple _ -> true | _ -> false) ->
    (* t + u of two fixed tuples: their items joined (snakehead::tuple_concat) *)
    let pre, xs = seq_k fx sx [ (a, "", false); (b, "", false) ] in
    let ca, cb = match xs with [ (x, _); (y, _) ] -> (x, y) | _ -> assert false in
    (pre, C.Call (C.Id "snakehead::tuple_concat", [ ca; cb ]), KNone)
  | Arith _ when low_mask fx.place e <> None ->
    (* only the low 64 bits are read: no intermediate is made, whatever its size *)
    let module B = Syntax.Bigint in
    let x, m = Option.get (low_mask fx.place e) in
    let pre, c = llow fx sx x in
    let c = if B.equal m (B.pred (B.pow2 64)) then c else C.Bin ("&", c, C.Id (low_literal m)) in
    if B.fits_int64 m then (pre, C.Call (C.Id "static_cast<std::int64_t>", [ c ]), KRaw)
    else (pre, C.Call (C.Id "snakehead::Int::from_u64", [ c ]), KInt)
  | Arith _ when wide_tree fx.place e -> ([], C.Call (C.Id "snakehead::Int", [ lwide fx sx e ]), KInt)
  | Arith (op, a, b) when wide_rest fx.place e ->
    ([], C.Call (C.Id (if op = Syntax.Ast.Mod then "snakehead::mod64" else "snakehead::floordiv64"), [ lwide fx sx a; lwide_constant b ]), KRaw)
  | Arith (Syntax.Ast.BitAnd, a, b) when masked_shift e a b <> None ->
    (* (x << n) & mask, the mask a constant that is not negative (Python's way to keep 32 bits
       of a shift): the mask's bits are below any overflow of x << n, so the shift is not
       checked; a negative count still fails. The mask has no effects: x and n keep their order. *)
    let x, n, mask = Option.get (masked_shift e a b) in
    let pre, xs = seq_k fx sx [ (x, "", false); (n, "", false) ] in
    let (cx, kx), (cn, kn) = match xs with [ x; y ] -> (x, y) | _ -> assert false in
    let as_int c k = if k = KInt then c else C.Call (C.Id "snakehead::Int", [ c ]) in
    (pre, C.Call (C.Id "snakehead::lshift_masked", [ as_int cx kx; as_int cn kn; C.Id (int_literal mask) ]), KInt)
  (* [None] * n: one list, not one of an item and then another *)
  | Arith (Syntax.Ast.Mult, { e = ListLit [ x ]; _ }, n) when constant_item x && n.ty = TInt ->
    let pre, xs = seq fx sx [ (x, "", false); (n, "", false) ] in
    let x, n = match xs with [ x; n ] -> (x, n) | _ -> assert false in
    (pre, C.Call (C.Id (cty e.ty ^ Shadow.filled), [ n; copied_operand x ]), KNone)
  | Arith (op, a, b) -> (
    let pre, xs = seq_k fx sx [ (a, "", false); (b, "", false) ] in
    let (ca, ka), (cb, kb) = match xs with [ x; y ] -> (x, y) | _ -> assert false in
    let cb = proven_operand op b cb in
    if e.ty = TInt then begin
      match Semantic.Check.const_value e with
      | Some v when ((not (mentions_const e)) && not (fits_int e)) || op = FloorDiv || op = Mod || op = LShift || op = RShift || op = Pow
                    || not (Semantic.Types.const_exact e) ->
        (* folded at compile time: the value itself (wrapped where it passes the int's bits, which
           C++'s machine arithmetic must not compute) *)
        ([], C.Id (int_literal v), if small_int v then KLit else KRaw)
      | Some _ when not (mentions_const e) -> (pre, C.Bin (binop_text op, to64 ca ka, to64 cb kb), KLit)   (* 3 * 4: fits C++'s int *)
      | Some _ -> (pre, C.Bin (binop_text op, to64 ca ka, to64 cb kb), KRaw)   (* on constants: std::int64_t, proven *)
      | None -> (
        let as_int c k = if k = KInt then c else C.Call (C.Id "snakehead::Int", [ c ]) in
        (* an operand of an operation on snakehead::Int *)
        let ia, ika = int_value fx.place a (ca, ka) and ib, ikb = int_value fx.place b (cb, kb) in
        match op with
        | Syntax.Ast.(Add | Sub | Mult | BitAnd | BitOr | BitXor) when machine64 fx.place e && machine64 fx.place a && machine64 fx.place b ->
          (* proven to fit 64 bits, its operands too: the machine operation (C9b) *)
          let r = Semantic.Ranges.of_expr (Lazy.force fx.place.ranges) e in
          (pre, proven ~line:e.loc.line r (C.Bin (binop_text op, to64 ca ka, to64 cb kb))
                  (C.Bin (binop_text op, as_int_k ca ka, as_int_k cb kb)), KRaw)
        | Syntax.Ast.(FloorDiv | Mod | LShift | RShift | Pow)
          when machine64 fx.place e && machine64 fx.place a && machine64 fx.place b
               && not (!Syntax.Int_mode.assert_ranges && Semantic.Effects.arith_tested e) ->
          (* // % << >> ** proven to fit 64 bits, the operands too: snakehead::floordiv64 and the
             rest (C9b), Python's floor and counts; one that may raise is made the tested form
             (tested_arith), and is not checked against its range with -X assert-ranges *)
          let f = match op with FloorDiv -> "floordiv64" | Mod -> "mod64" | LShift -> "lshift64" | Pow -> "pow64" | _ -> "rshift64" in
          let call = C.Call (C.Id ("snakehead::" ^ f), [ to64 ca ka; to64 cb kb ]) in
          if Semantic.Effects.arith_tested e then (pre, call, KRaw)
          else
            let exact = match op with
              | FloorDiv -> C.Call (C.Id "snakehead::floordiv", [ as_int_k ca ka; as_int_k cb kb ])
              | Mod -> C.Bin ("%", as_int_k ca ka, as_int_k cb kb)
              | LShift -> C.Call (C.Id "snakehead::lshift", [ as_int_k ca ka; as_int_k cb kb ])
              | Pow -> C.Call (C.Id "snakehead::ipow", [ as_int_k ca ka; as_int_k cb kb ])
              | _ -> C.Call (C.Id "snakehead::rshift", [ as_int_k ca ka; as_int_k cb kb ]) in
            let r = Semantic.Ranges.of_expr (Lazy.force fx.place.ranges) e in
            (pre, proven ~line:e.loc.line r call exact, KRaw)
        | Syntax.Ast.(Add | Sub | Mult)
          when machine128 fx.place e && machine64 fx.place a && machine64 fx.place b && (ika = KRaw || ikb = KRaw) ->
          (* proven to fit 128 bits, its operands 64: done in 64 bits with an overflow test, and in 128
             only where that fails (snakehead::add64 and the others). Operands that are small ints take
             the operation on snakehead::Int below, whose one test is of the small word *)
          let f = match op with Add -> "add64" | Sub -> "sub64" | _ -> "mul64" in
          (pre, C.Call (C.Id ("snakehead::" ^ f), [ to64 ca ka; to64 cb kb ]), KInt)
        | Syntax.Ast.(Add | Sub | Mult | BitAnd | BitOr | BitXor)
          when Eager.enabled () && ((Eager.owned a && ka = KInt) || (Eager.owned b && kb = KInt)) ->
          (* an operand that is a new integer nothing else holds: given back once the result is
             made (eager freeing, Eager) *)
          let mask = (if Eager.owned a && ka = KInt then 1 else 0) lor (if Eager.owned b && kb = KInt then 2 else 0) in
          (pre, C.Call (C.Id (Printf.sprintf "snakehead::own::%s<%d>" (Eager.own_fn op) mask), [ as_int ia ika; as_int ib ikb ]), KInt)
        | Syntax.Ast.(FloorDiv | Mod)
          when Eager.enabled () && ((Eager.owned a && ka = KInt) || (Eager.owned b && kb = KInt)) ->
          (* // and % of an owned operand: given back once the result is made (Eager), in the
             form that can raise (snakehead::own::floordiv, as floordiv) *)
          let mask = (if Eager.owned a && ka = KInt then 1 else 0) lor (if Eager.owned b && kb = KInt then 2 else 0) in
          let f = if op = Syntax.Ast.FloorDiv then "floordiv" else "mod" in
          (pre, C.Call (C.Id (Printf.sprintf "snakehead::own::%s<%d>" f mask), [ as_int ia ika; as_int ib ikb ]), KInt)
        | Syntax.Ast.(FloorDiv | Mod) when !Syntax.Int_mode.bigint && ika = KRaw && positive_constant b && ikb <> KInt ->
          (* a machine integer, such as a loop's counter, whose range is not known, by a constant above 0: neither can
             leave 64 bits, and what is left of a small divisor is small *)
          let small = match Semantic.Check.const_value b with Some v -> small_int v | None -> false in
          let call f = C.Call (C.Id ("snakehead::" ^ f), [ ia; to64 ib ikb ]) in
          if op = FloorDiv then (pre, C.Call (C.Id "snakehead::Int", [ call "floordiv64" ]), KInt)
          else (pre, C.Call (C.Id (if small then "snakehead::small" else "snakehead::Int"), [ call "mod64" ]), KInt)
        | Syntax.Ast.FloorDiv ->
          (* Int operands: raw ones would pick the double overload *)
          (pre, C.Call (C.Id "snakehead::floordiv", [ as_int ia ika; as_int ib ikb ]), KInt)
        | Syntax.Ast.Pow when Semantic.Check.const_value b <> None ->
          (pre, C.Call (C.Id "snakehead::ipow", [ as_int ia ika; cb ]), KInt)   (* a constant exponent *)
        | Syntax.Ast.Pow -> (pre, C.Call (C.Id "snakehead::ipow", [ as_int ia ika; as_int ib ikb ]), KInt)
        | Syntax.Ast.LShift -> (pre, C.Call (C.Id "snakehead::lshift", [ as_int ia ika; as_int ib ikb ]), KInt)
        | Syntax.Ast.RShift -> (pre, C.Call (C.Id "snakehead::rshift", [ as_int ia ika; as_int ib ikb ]), KInt)
        | Syntax.Ast.Mult ->
          (* Int * int has an overload, which a std::int64_t operand (a literal above 2**31 - 1,
             a range counter, a constant) would be narrowed to: that one as a snakehead::Int
             *)
          let wide c k = if k = KRaw then C.Call (C.Id "snakehead::Int", [ c ]) else c in
          if ika = KInt || ikb = KInt then (pre, C.Bin ("*", int_operand (wide ia ika), wide ib ikb), KInt)
          else (pre, C.Bin ("*", int_operand (C.Call (C.Id "snakehead::Int", [ ca ])), wide cb kb), KInt)
        | _ ->
          (* checked arithmetic needs a snakehead::Int operand *)
          if ika = KInt || ikb = KInt then (pre, C.Bin (binop_text op, int_operand ia, ib), KInt)
          else (pre, C.Bin (binop_text op, int_operand (C.Call (C.Id "snakehead::Int", [ ca ])), cb), KInt))
    end
    else if (match a.ty with TVar _ -> true | _ -> false) && (op = Div || op = Mod || op = FloorDiv) then
      (* a constrained type parameter of int and float: the overload of either *)
      (pre, C.Call (C.Id (match op with Div -> "snakehead::param_truediv" | Mod -> "snakehead::mod" | _ -> "snakehead::floordiv"), [ ca; cb ]), KNone)
    else if op = Div && a.ty = TInt then
      (* int / int: the exact quotient rounded, as CPython does; zero fails *)
      (pre, C.Call (C.Id "snakehead::truediv", [ ca; cb ]), KNone)
    else if op = Div && not (Semantic.Effects.nonzero b) then
      (* a float division whose divisor may be zero: checked (ZeroDivisionError) *)
      (pre, C.Call (C.Id "snakehead::div", [ ca; cb ]), KNone)
    else if e.ty = TFloat && op = Pow && Semantic.Effects.two b then
      (* x ** 2.0: a product, where that is what pow() gives (snakehead::fsquare) *)
      (pre, C.Call (C.Id "snakehead::fsquare", [ ca ]), KNone)
    else if e.ty = TFloat && (op = Mod || op = FloorDiv || op = Pow) then
      (* CPython's float %, // and **: snakehead::mod, floordiv and fpow *)
      (pre, C.Call (C.Id (match op with Mod -> "snakehead::mod" | FloorDiv -> "snakehead::floordiv" | _ -> "snakehead::fpow"), [ ca; cb ]), KNone)
    else if op = Mult && (a.ty = TStr || b.ty = TStr) then begin
      (* "ab" * n: a literal as a snakehead::str (C++ has no `const char* * std::int64_t`, and a
         range counter is one) *)
      let side (x : expr) c = if x.ty = TStr then as_str_object x c else c in
      (pre, C.Bin ("*", copied_operand (side a ca), side b cb), KNone)
    end
    else if a.ty = TStr || b.ty = TStr then begin
      (* "a" + "b": at least one side a snakehead::str *)
      let both = (match (a.e, b.e) with (Str _ | Int _), (Str _ | Int _) -> true | _ -> false) in
      (pre, C.Bin (binop_text op, copied_operand (if both then as_str_object a ca else ca), (if both then as_str_object b cb else cb)), KNone)
    end
    else if e.ty = TBool then
      (* bool & bool: C++ promotes to int, which would print as one *)
      (pre, C.Call (C.Id "bool", [ C.Bin (binop_text op, ca, cb) ]), KNone)
    else (pre, C.Bin (binop_text op, (match e.ty with TList _ | TTupleOf _ | TBytes | TByteArray -> copied_operand ca | t when holds_references t -> bulk_operand ca | _ -> ca), cb), KNone))
  | Neg a when fixed_int_ty e.ty ->
    let pre, x = lexpr fx sx a in
    (pre, C.Call (C.Id ("snakehead::fixed_neg<" ^ cty e.ty ^ ">"), [ x ]), KNone)
  (* (one that is not a constant may still hold one past 64 bits: -(2**70 + n)) *)
  | Neg _ when e.ty = TInt && Semantic.Check.const_value e <> None && not (Semantic.Types.const_exact e) ->
    let v = Option.get (Semantic.Check.const_value e) in   (* -(-2**63): wraps to itself *)
    ([], C.Id (int_literal v), if small_int v then KLit else KRaw)
  | Neg a ->
    let pre, x, k = lexpr_k fx sx a in
    let x, k = if Semantic.Check.const_value e <> None then unconst (x, k) else (x, k) in
    (* a std::int64_t that is not a constant (a range counter, a host function's result): negated
       as a snakehead::Int, which wraps, not as a C++ integer, whose overflow is undefined *)
    if e.ty = TInt && Semantic.Check.const_value a = None && machine64 fx.place e && machine64 fx.place a then
      (pre, proven ~line:e.loc.line (Semantic.Ranges.of_expr (Lazy.force fx.place.ranges) e) (C.Un ("-", to64 x k)) (C.Un ("-", as_int_k x k)), KRaw)
    else if e.ty = TInt && k = KRaw && Semantic.Check.const_value a = None then (pre, C.Un ("-", C.Call (C.Id "snakehead::Int", [ x ])), KInt)
    else if e.ty = TInt && k = KInt && Eager.enabled () && Eager.owned a then (pre, C.Call (C.Id "snakehead::own::neg", [ x ]), KInt)
    else (pre, C.Un ("-", (if k = KInt then int_operand x else x)), k)
  | Not { e = Truth x; _ } when (match x.ty with TList _ | TTupleOf _ | TStr | TBytes | TByteArray | TArray _ | TDict _ | TDictView _ | TSet _ | TFrozenSet _ -> true | _ -> false) ->
    let pre, c = lexpr fx sx x in
    (pre, C.Bin ("==", C.Call (C.Id "snakehead::len", [ c ]), C.Id "0"), KNone)
  | Not a ->
    let pre, x = lexpr fx sx a in
    (pre, C.Un ("!", x), KNone)
  (* a pair of a chain of dynamic code (a < b < c of Anys): its dynamic comparison, as the VM's *)
  | Compare (op, ({ ty = TAny; _ } as a), ({ ty = TAny; _ } as b)) ->
    lexpr_k fx sx (Semantic.Builtin_facts.call (Dyn (Semantic.Types.dyn_cmpop op)) TBool e.loc [ a; b ])
  | Compare ((Lt | LtE | Gt | GtE) as op, ({ ty = TClass c; _ } as a), b) when c.dataclass ->
    (* the order methods: lt_, le_, gt_, ge_ of @dataclass(order=True), or a NamedTuple's tuple
       order next to it (Structural.nt_order_methods) *)
    let pre, xs = seq ~copies:(may_store e) fx sx [ (a, "", false); (b, "", false) ] in
    let ca, cb = match xs with [ x; y ] -> (x, y) | _ -> assert false in
    let m = match op with Lt -> "lt_" | LtE -> "le_" | Gt -> "gt_" | _ -> "ge_" in
    (pre, C.Call ((if c.value then C.Dot (ca, m) else C.Arrow (ca, m)), [ cb ]), KNone)
  | Compare (op, ({ ty = TClass c; _ } as a), b)
    when Semantic.Types.has_gen_eq c || find_method c "__eq__" <> None || (op = NotEq && find_method c "__ne__" <> None) ->
    (* the __eq__ @dataclass makes (eq_, field by field) or the class's own; != calls the class's
       __ne__ where it has one, as CPython does, or the default one a __ne__ below overrides
       (Hir.ne_defaults: virtual), and otherwise negates eq_. A method whose other is Any takes
       the operand boxed; one that may raise is tested after it. In a class with
       subclasses and an __eq__ or __ne__ of its own, the right operand's goes first when its class is a
       proper subclass of the left one's, as in CPython (snakehead::reflected) *)
    let pre, xs = seq_k ~copies:(may_store e) fx sx [ (a, "", false); (b, "", false) ] in
    let ca, (cb, kb) = match xs with [ (x, _); y ] -> (x, y) | _ -> assert false in
    let compare ca cb =
      if (match b.ty with TOptional _ -> true | _ -> false) then
        (* b may be None, which no eq_ takes *)
        let eq = C.Call (C.Id "snakehead::objects_eq", [ ca; cb ]) in
        if op = NotEq then C.Un ("!", eq) else eq
      else
      match find_method c "__eq__" with
      | Some ({ mhost = Some x; _ } as m) ->
        (* a host's eq(), of an object and itself too, as CPython calls __eq__ *)
        let eq = host_method_call m x (match a.e with Self -> self_expr fx | _ -> ca) [ b ] [ (cb, kb) ] in
        if op = NotEq then C.Un ("!", eq) else eq
      | _ ->
      let call name (m : meth option) =
        let arg = match m with
          | Some { msig = { params = [ { pty = TAny; _ } ]; _ }; _ } when b.ty <> TAny -> box_value b (cb, kb)
          | _ -> cb in
        C.Call ((if c.value then C.Dot (ca, name) else C.Arrow (ca, name)), [ arg ]) in
      let ne = match plain_method c "__ne__" with Some m -> Some m | None -> find_ne_default c in
      match (op, ne) with
      | NotEq, Some ne -> call "ne_" (Some ne)
      | _ ->
        let eq = call "eq_" (plain_method c "__eq__") in
        if op = NotEq then C.Un ("!", eq) else eq in
    let r =
      let declines = eq_declines c in
      if declines || (if op = NotEq then reflects_ne c else reflects_eq c) then
        (* (the lambda's parameters in the compiler's own prefix: no program's name meets them) *)
        let body = Cppgen.Emit.expr (compare (C.Id "snk_l") (C.Id "snk_r")) in
        let by = if not declines then "snakehead::reflected" else if op = NotEq then "snakehead::asked<true>" else "snakehead::asked<false>" in
        C.Call (C.Id by, [ ca; cb; C.Id (Printf.sprintf "[](auto* snk_l, auto* snk_r) { return %s; }" body) ])
      else compare ca cb in
    if Semantic.Effects.compare_raises op a <> [] then begin
      let t = fresh_temp fx (if op = NotEq then "ne" else "eq") in
      (pre @ [ C.s (C.Decl (temp_ty e KNone, t, C.Eq r)); check_stmt fx sx ], C.Id t, KNone)
    end else (pre, r, KNone)
  | Compare (((Eq | NotEq | Lt | LtE | Gt | GtE) as op), ({ ty = TVar _; _ } as a), b) when Semantic.Types.param_methods ~order:(op <> Eq && op <> NotEq) () ->
    (* two of a type parameter that a class of the program may stand for: the class's method (core.hpp) *)
    let pre, xs = seq fx sx [ (a, "", false); (b, "", false) ] in
    let ca, cb = match xs with [ x; y ] -> (x, y) | _ -> assert false in
    let f = match op with Lt -> "param_lt" | LtE -> "param_le" | Gt -> "param_gt" | GtE -> "param_ge" | Eq -> "param_eq" | _ -> "param_ne" in
    let r = C.Call (C.Id (Printf.sprintf "snakehead::%s<%s>" f (cty a.ty)), [ ca; cb ]) in
    if Semantic.Effects.compare_raises op a <> [] then begin
      let t = fresh_temp fx "order" in
      (pre @ [ C.s (C.Decl (temp_ty e KNone, t, C.Eq r)); check_stmt fx sx ], C.Id t, KNone)
    end else (pre, r, KNone)
  | Compare ((Eq | NotEq) as op, ({ ty = TVar _; _ } as a), b) ->
    (* (a type parameter may stand for a tuple, whose items are compared as items are) *)
    let pre, xs = seq fx sx [ (a, "", false); (b, "", false) ] in
    let eq = C.Call (C.Id (Printf.sprintf "snakehead::py_eq<%s>" (cty a.ty)), xs) in
    (pre, (if op = NotEq then C.Un ("!", eq) else eq), KNone)
  | Compare (((Lt | LtE | Gt | GtE) as op), ({ ty = TTuple _ | TVar _; _ } as a), b) ->
    (* a tuple's order: C++'s lexicographic order of std::pair and std::tuple, which compares
       the items with < as CPython does; of one that holds a float, or may, snakehead::py_lt and the others,
       which take one nan as itself *)
    let pre, xs = seq fx sx [ (a, "", false); (b, "", false) ] in
    let ca, cb = match xs with [ x; y ] -> (x, y) | _ -> assert false in
    let rec floats = function TFloat | TVar _ -> true | TTuple ts -> List.exists floats ts | _ -> false in
    let f = match op with Lt -> "py_lt" | LtE -> "py_le" | Gt -> "py_gt" | _ -> "py_ge" in
    (pre, (if floats a.ty then C.Call (C.Id (Printf.sprintf "snakehead::%s<%s>" f (cty a.ty)), [ ca; cb ]) else C.Bin (cmp_text op, ca, cb)), KNone)
  | Compare (((Lt | LtE | Gt | GtE) as op), ({ ty = TList _ | TTupleOf _; _ } as a), b) ->
    (* a list's order: snakehead::list's <, <=, > and >=, item by item as CPython compares *)
    let pre, xs = seq fx sx [ (a, "", false); (b, "", false) ] in
    let ca, cb = match xs with [ x; y ] -> (x, y) | _ -> assert false in
    (pre, C.Bin (cmp_text op, ca, cb), KNone)
  | Compare (((Eq | NotEq) as op), ({ ty = TOptional _; _ } as x), { e = None_; _ })
  | Compare (((Eq | NotEq) as op), { e = None_; _ }, ({ ty = TOptional _; _ } as x)) ->
    (* x == None of a T | None (one whose class has no __eq__: the checker): x is None *)
    lexpr_shape fx sx { e with e = IsNone (x, op = Eq) }
  | Compare (op, a, b)
    when (match a.ty with
        | TList _ | TDict _ | TSet _ | TTuple _ | TTupleOf _ | TOptional _ -> true
        | TUnion ts -> not (Semantic.Types.plain_union ts)
        | _ -> false) ->
    (* containers, and unions that hold objects: as Python compares them (snakehead::py_eq) *)
    let pre, xs = seq fx sx [ (a, "", false); (b, "", false) ] in
    let ca, cb = match xs with [ x; y ] -> (x, y) | _ -> assert false in
    (* (a None beside an object that may be one: its pointer, for the template's one type) *)
    let typed (x : expr) (other : expr) c = match (x.e, other.ty) with
      | None_, TOptional (TClass k) when not k.value -> C.Call (C.Id ("static_cast<" ^ cls_cpp k ^ "*>"), [ c ])
      | _ -> c in
    let eq = C.Call (C.Id "snakehead::py_eq", [ typed a b ca; typed b a cb ]) in
    (pre, (if op = NotEq then C.Un ("!", eq) else eq), KNone)
  | Compare (op, a, b) when is_u64_read a || is_u64_read b ->
    (* a u64 compared by value over its whole range: std::cmp_less and the rest *)
    let pre, xs = seq_k fx sx [ (u64_unread a, "", false); (u64_unread b, "", false) ] in
    let ca, cb = match xs with [ (x, _); (y, _) ] -> (x, y) | _ -> assert false in
    let f = match op with
      | Syntax.Ast.Eq -> "cmp_eq" | NotEq -> "cmp_ne" | Lt -> "cmp_lt" | LtE -> "cmp_le" | Gt -> "cmp_gt" | GtE -> "cmp_ge"
      | _ -> internal "line %d: %s on a u64 (the checker gives an int comparison only)" e.loc.line (cmp_text op) in
    (pre, C.Call (C.Id ("snakehead::" ^ f), [ ca; cb ]), KNone)
  | Compare (op, a, b) ->
    (* a str beside a union that may hold one (x == "n" of a str | None): compared as it is, no union is made of it *)
    let a, b = match (op, a.e, b.e) with
      | (Syntax.Ast.Eq | NotEq), ToUnion (_, ({ ty = TStr; _ } as x)), ToUnion (_, ({ ty = TStr; _ } as y)) -> (x, y)
      | (Eq | NotEq), ToUnion (_, ({ ty = TStr; _ } as x)), e when open_optional a.ty = None && not (is_to_union e) -> (x, b)
      | (Eq | NotEq), e, ToUnion (_, ({ ty = TStr; _ } as y)) when open_optional b.ty = None && not (is_to_union e) -> (a, y)
      | _ -> (a, b) in
    if op = Syntax.Ast.Eq || op = NotEq then (only_compared a b; only_compared b a);
    let pre, xs = seq_k fx sx [ (a, "", false); (b, "", false) ] in
    let (ca, ka), (cb, kb) = match xs with [ x; y ] -> (x, y) | _ -> assert false in
    let ca, cb = match (a.e, b.e) with Str _, Str _ -> (as_str_object a ca, cb) | _ -> (ca, cb) in
    (* an int against a machine integer: as words, where that one is small; one past the small ints stays a machine
       integer, whose comparison with a small int asks for no digits *)
    let (ca, ka), (cb, kb) = (unconst (ca, ka), unconst (cb, kb)) in
    let as_word x ck other = if other = KInt && past_small x = None then int_value fx.place x ck else ck in
    let ca, ka = as_word a (ca, ka) kb in
    let cb, kb = as_word b (cb, kb) ka in
    (* s[i] == "(": the code points *)
    let coded x c (lit : expr) =
      if op <> Syntax.Ast.Eq && op <> NotEq then None
      else match lit.e with
        | Str s -> (match (code_of_index x c, code_point_literal s) with Some c, Some u -> Some (c, u) | _ -> None)
        | _ -> None in
    let ca, cb = match (coded a ca b, coded b cb a) with
      | Some (c, u), _ -> (c, u)
      | _, Some (c, u) -> (u, c)
      | _ -> (ca, cb) in
    (pre, C.Bin (cmp_text op, exact_cmp fx.place a ka b ca, exact_cmp fx.place b kb a cb), KNone)
  | Chain (xs, ops)
    when List.exists Semantic.Cpp_shape.needs_pre (List.tl xs)
         || (match List.tl xs with
             | _ :: later -> List.exists (fun x -> not (An.stable x)) (List.filteri (fun i _ -> i < List.length later - 1) later)
             | [] -> false) ->
    (* a < f() <= c with statements before a later operand (a raising call, a comprehension),
       or a < f() < g() < c, whose g() is read twice and must be evaluated only if f() < g()
       is reached: a bool set step by step, each later step under an if on the steps before *)
    let h = List.hd xs in
    let h_pre, hc, hk = lexpr_k fx sx h in
    let h_pre, hc =
      if An.stable h then (h_pre, hc)
      else begin
        let t = fresh_temp fx "tmp" in
        (h_pre @ [ C.s (C.Decl (temp_ty h hk, t, C.Eq hc)) ], C.Id t)
      end in
    let r = fresh_temp fx "chain" in
    let rec steps prev_h prev_k prev_c rest ops =
      match (rest, ops) with
      | [], _ | _, [] -> []
      | x :: rest', op :: ops' ->
        let pre, cx, kx = lexpr_k fx sx x in
        let cx, pre =
          if rest' <> [] && not (An.stable x) then begin
            let t = fresh_temp fx "tmp" in
            (C.Id t, pre @ [ C.s (C.Decl (temp_ty x kx, t, C.Eq cx)) ])
          end else (cx, pre) in
        let prev_c' = match (prev_h.e, x.e) with Str _, Str _ -> as_str_object prev_h prev_c | _ -> prev_c in
        let cmp = chain_cmp op prev_h x (exact_cmp fx.place prev_h prev_k x prev_c') (exact_cmp fx.place x kx prev_h cx) in
        let tail = steps x kx cx rest' ops' in
        pre @ [ C.s (C.ExprS (C.Bin ("=", C.Id r, cmp))) ] @ (if tail = [] then [] else [ C.s (C.If (C.Id r, tail, [])) ])
    in
    (h_pre @ [ C.s (C.Decl ("bool", r, C.Eq (C.Id "false"))) ] @ steps h hk hc (List.tl xs) ops, C.Id r, KNone)
  | Chain ([ { e = Int lo; _ }; ({ e = Local _; _ } as x); { e = Int hi; _ } ], [ LtE; LtE ])
    when Syntax.Ast.in_loop_copy e.loc && lo = Int64.neg hi && bits_of hi <> None ->
    (* the tests of a loop's copy for ints within a bound (Opt.Bounds) *)
    let pre, c, _ = lexpr_k fx sx x in
    (pre, C.Call (C.Id (Printf.sprintf "snakehead::within<%d>" (Option.get (bits_of hi))), [ c ]), KNone)
  | Chain (xs, ops) ->
    (* a < b < c: b is evaluated once, c only if a < b *)
    let h = List.hd xs in
    let first_pre, first, first_k = lexpr_k fx sx h in
    (* the first operand is evaluated before a middle one that becomes a temporary *)
    let middles = match List.rev (List.tl xs) with _ :: m -> m | [] -> [] in
    let first_pre, first =
      if (not (An.stable h)) && List.exists (fun x -> not (An.stable x)) middles then begin
        let t = fresh_temp fx "tmp" in
        (first_pre @ [ C.s (C.Decl (temp_ty h first_k, t, C.Eq first)) ], C.Id t)
      end else (first_pre, first)
    in
    let rec go prev_h prev_k prev_c rest ops acc_pre conds =
      match (rest, ops) with
      | [], _ | _, [] -> (acc_pre, List.rev conds)
      | x :: rest', op :: ops' ->
        let pre, cx, kx = lexpr_k fx sx x in
        if pre <> [] then
          internal "line %d: statements before a later operand of a comparison chain (Restrictions rejects them)" x.loc.line;
        let cx, pre =
          if rest' <> [] && not (An.stable x) then begin
            let t = fresh_temp fx "tmp" in
            (C.Id t, [ C.s (C.Decl (temp_ty x kx, t, C.Eq cx)) ])
          end else (cx, [])
        in
        (* two str literals would be compared as pointers: one as a snakehead::str, as in Compare *)
        let prev_c' = match (prev_h.e, x.e) with Str _, Str _ -> as_str_object prev_h prev_c | _ -> prev_c in
        go x kx cx rest' ops' (acc_pre @ pre)
          (chain_cmp op prev_h x (exact_cmp fx.place prev_h prev_k x prev_c') (exact_cmp fx.place x kx prev_h cx) :: conds)
    in
    let pre, conds = go h first_k first (List.tl xs) ops first_pre [] in
    (pre, List.fold_left (fun acc c -> C.Bin ("&&", acc, c)) (List.hd conds) (List.tl conds), KNone)
  | And xs when List.exists static_true xs ->
    (* a HasField that needs no test is True: left out, so the C++ is what it was without it *)
    (match List.filter (fun x -> not (static_true x)) xs with
     | [] -> ([], C.Id "true", KNone)
     | [ x ] -> lexpr_k fx sx x
     | ys -> lexpr_k fx sx { e with e = And ys })
  | IfExp (c, a, _) when static_true c -> lexpr_k fx sx ~text a   (* getattr(x, "f", d) of a field always set *)
  | And xs | Or xs ->
    let op = match e.e with And _ -> "&&" | _ -> "||" in
    let lowered = List.map (lexpr fx sx) xs in
    if List.for_all (fun (p, _) -> p = []) (List.tl lowered) then
      let pre = fst (List.hd lowered) in
      (pre, List.fold_left (fun acc (_, c) -> C.Bin (op, acc, c)) (snd (List.hd lowered)) (List.tl lowered), KNone)
    else begin
      let t = fresh_temp fx (if op = "&&" then "and" else "or") in
      let p0, c0 = List.hd lowered in
      let rest = List.map (fun (p, c) ->
          let guard = if op = "&&" then C.Id t else C.Un ("!", C.Id t) in
          C.s (C.If (guard, p @ [ C.s (C.ExprS (C.Bin ("=", C.Id t, c))) ], []))) (List.tl lowered) in
      (p0 @ (C.s (C.Decl ("bool", t, C.Eq c0)) :: rest), C.Id t, KNone)
    end
  (* a byte of an Any that is a bytes or a bytearray (Typed_loops): read by one step *)
  | IfExp ({ e = Call (Builtin { bk = AnyIs TBytes; _ }, [ ({ e = Local _; _ } as x) ], _); _ },
           { e = Index (({ e = Call (Builtin { bk = AnyGet TBytes; _ }, _, _); _ } as l), i); _ },
           { e = Index ({ e = Call (Builtin { bk = AnyGet TByteArray; _ }, _, _); _ }, _); _ }) when asked fx l = None ->
    let pre, xs = seq_k fx sx [ (x, "", false); (i, "", false) ] in
    let (cx, _), (ci, _) = (List.nth xs 0, List.nth xs 1) in
    let t = fresh_temp fx "item" in
    (pre @ [ C.s (C.Decl ("snakehead::Int", t, C.Brace [])); require_stmt fx sx (C.Call (C.Dot (C.Call (C.Id "snakehead::Octets", [ cx ]), "item"), [ ci; C.Id t ])) ],
     C.Id t, KInt)
  | IfExp (c, a, b) ->
    let pc, cc = lexpr fx sx c in
    let pa, ca, ka = lexpr_k fx sx ~text a and pb, cb, kb = lexpr_k fx sx ~text b in
    (* an int conditional is a snakehead::Int: literal or std::int64_t branches are converted *)
    let as_int (x : expr) k c = if e.ty = TInt then let c, k = int_value fx.place x (c, k) in as_int_k c k else c in
    let ca = as_int a ka ca and cb = as_int b kb cb in
    (* a str conditional of two literals would be a const char*: compared by address, no methods *)
    let ca, cb = match (a.e, b.e) with
      | Str _, Str _ when e.ty = TStr && not text -> (as_str_object a ca, as_str_object b cb)
      | _ -> (ca, cb) in
    (* a member<T> field and a T* would make the conditional ambiguous: the field as a T* *)
    let as_pointer (x : expr) c = match x.e with
      | None_ -> c
      | _ when (let cls = function TClass c | TOptional (TClass c) -> Some c | _ -> None in
                match (cls x.ty, cls e.ty) with Some a, Some b -> a != b | _ -> false) ->
        (* objects of two subclasses where their base is expected: as the base's pointer *)
        C.Call (C.Id ("static_cast<" ^ cty e.ty ^ ">"), [ c ])
      | Field _ when is_member_field e.ty ->
        C.Call (C.Id ("static_cast<" ^ cty e.ty ^ ">"), [ c ])
      (* (a Protocol's value just made: its wrapper's type is another for each class) *)
      | Call (Ctor ({ ckind = CKErased _; _ }, _), _, _) -> C.Call (C.Id ("static_cast<" ^ cty e.ty ^ ">"), [ c ])
      | _ -> c in
    let ca = as_pointer a ca and cb = as_pointer b cb in
    (* a lambda or a def beside another, or None: each a function value (a C++ type of its own otherwise) *)
    let as_fn (x : expr) c = match x.e, e.ty with
      | (Closure _ | FuncRef _ | GenericRef _ | BoundMethod _), (TFunc _ | TOptional (TFunc _)) -> C.Call (C.Id (cty e.ty), [ c ])
      | _ -> c in
    let ca = as_fn a ca and cb = as_fn b cb in
    if pa = [] && pb = [] then (pc, C.Cond (cc, ca, cb), int_k e)
    else begin
      let t = fresh_temp fx "value" in
      (pc @ [ C.s (C.Decl (cty e.ty, t, unset_init e.ty));
              C.s (C.If (cc, pa @ [ C.s (C.ExprS (C.Bin ("=", C.Id t, ca))) ], pb @ [ C.s (C.ExprS (C.Bin ("=", C.Id t, cb))) ])) ],
       C.Id t, int_k e)
    end
  | Index (l, i) ->
    let pre, xs = seq_k fx sx [ (l, "", false); (i, "", false) ] in
    let (cl, _), (ci, ki) = (List.nth xs 0, List.nth xs 1) in
    let cl = as_str_object l cl in
    (pre, (match asked fx l with
         | Some own when not (unchecked_index l i) -> asked_at l own cl ci ki
         | _ -> index_at l i cl ci ki), int_k e)
  | ListLit _ when Semantic.Cpp_shape.is_table e -> ([], table fx sx e, KNone)
  | ListLit xs ->
    let pre, cs = seq fx sx (List.map (fun x -> (x, "", false)) xs) in
    (pre, (if cs = [] then (if to_fill e then C.Call (C.Id (cty e.ty ^ "::to_fill"), []) else C.Call (C.Id (cty e.ty), []))
           else C.Braced (Some (cty e.ty), cs)), KNone)
  | TupleLit xs ->
    let pre, cs = seq fx sx (List.map (fun x -> (x, "", false)) xs) in
    (pre, C.Braced (Some (cty e.ty), cs), KNone)
  | Pack items ->
    (* f(a, b, *xs): snakehead::tuple_of<T>{a, b}, or ::of(a, snakehead::spread(xs)) *)
    let pre, cs = seq fx sx (List.map (fun (x, _) -> (x, "", false)) items) in
    let cs = List.map2 (fun (_, spread) c -> if spread then C.Call (C.Id "snakehead::spread", [ c ]) else c) items cs in
    let t = cty e.ty in
    (pre, (if cs = [] then C.Call (C.Id t, [])
           else if List.exists snd items then C.Call (C.Id (t ^ "::of"), cs)
           else C.Braced (Some t, cs)), KNone)
  | Format parts ->
    let items = List.filter_map (function FLit _ -> None | FValue x | FFixed (x, _) -> Some (x, "", true)) parts in
    let pre, cs = seq fx sx items in
    let cs = ref cs in
    let args = List.map (function
        | FLit s -> C.Id (c_string s)
        | FValue { ty; _ } when is_union ty -> let c = List.hd !cs in cs := List.tl !cs; union_text "union_text_" c
        | FValue _ -> let c = List.hd !cs in cs := List.tl !cs; c
        | FFixed (_, n) -> let c = List.hd !cs in cs := List.tl !cs; C.Call (C.Id "snakehead::fixed", [ c; C.Id (string_of_int n) ])) parts in
    (* a long one in nested calls, the first parts innermost: clang folds a pack of 256 at most *)
    let rec format args =
      if List.length args <= 200 then C.Call (C.Id "snakehead::format", args)
      else
        let n = List.length args - 199 in
        let first = List.filteri (fun i _ -> i < n) args and rest = List.filteri (fun i _ -> i >= n) args in
        C.Call (C.Id "snakehead::format", format first :: rest) in
    (pre, (match args with
         (* (a number's text by its spec, as hex() is: a new str already) *)
         | [ C.Call (C.Id ("snakehead::format_int" | "snakehead::format_i64" | "snakehead::format_u64" | "snakehead::format_float" | "snakehead::format_bool"), _) as made ] -> made
         | _ -> format args), KNone)
  | ToFloat x -> (
    match x.e with
    | Int n -> ([], C.Id (Int64.to_string n ^ ".0"), KNone)
    | Widen ({ ty = TFixed k; _ } as y) when past_int k ->
      (* the u64 itself, rounded once: above 2**63 - 1 too *)
      let pre, c = lexpr fx sx y in
      (pre, C.Call (C.Id "static_cast<double>", [ c ]), KNone)
    | _ when wide_step fx.place x -> ([], C.Call (C.Id "snakehead::to_float", [ lwide fx sx x ]), KNone)
    | _ ->
      let pre, c, k = lexpr_k fx sx x in
      if k = KInt then (pre, C.Call (C.Id "snakehead::to_float", [ c ]), KNone)
      else (pre, C.Call (C.Id "static_cast<double>", [ c ]), KNone))
  | Truth x ->
    let pre, c = lexpr fx sx x in
    (pre, (match x.ty with
         | TInt -> C.Bin ("!=", c, C.Id "0")
         | TFloat -> C.Bin ("!=", c, C.Id "0.0")
         | TList _ | TTupleOf _ | TStr | TBytes | TByteArray | TArray _ | TDict _ | TDictView _ | TSet _ | TFrozenSet _ -> C.Bin ("!=", C.Call (C.Id "snakehead::len", [ c ]), C.Id "0")
         | _ -> C.Bin ("!=", c, none_pointer)), KNone)
  | HasField (x, f, opt) when has_field_static x f ->
    if opt then lexpr_k fx sx { e with e = IsNone (x, false) } else ([], C.Id "true", KNone)
  | HasField (x, f, opt) ->
    (* a field that may not be set yet (item 6): its bit *)
    let pre, c = lexpr fx sx x in
    let g, bit = match x.ty with
      | TClass k | TOptional (TClass k) -> Option.get (checked_field k f.fname)
      | _ -> assert false in
    let cn = match x.ty with (TClass k | TOptional (TClass k)) when generic_of k == g -> cls_cpp k | _ -> cls_cpp g in
    let test =
      if is_defaultable g f.fname then
        C.Call (C.Id "snakehead::field_is_readable", [ c; C.Id ("&" ^ cn ^ "::fields_set_"); C.Id (string_of_int bit); C.Id (string_of_int (default_words g)) ])
      else C.Call (C.Id "snakehead::field_is_set", [ c; C.Id ("&" ^ cn ^ "::fields_set_"); C.Id (string_of_int bit) ]) in
    (pre, (if opt then C.Bin ("&&", C.Bin ("!=", c, none_pointer), test) else test), KNone)
  | IsNone ({ ty = TUnion ts; _ } as x, is) when is_union x.ty ->
    let pre, c = lexpr fx sx x in
    (pre, C.Bin ((if is then "==" else "!="), C.Call (C.Dot (c, "index"), []), C.Lined (C.mark_none, C.Id (string_of_int (union_index ts TNone)))), KNone)
  | IsNone (({ ty = TAny; _ } as x), is) ->
    let pre, c = lexpr fx sx x in
    let none = C.Call (C.Dot (c, "is_none"), []) in
    (pre, (if is then none else C.Un ("!", none)), KNone)
  | IsNone (x, is) ->
    let pre, c = lexpr fx sx x in
    (pre, C.Bin ((if is then "==" else "!="), c, none_pointer), KNone)
  | Operator (sym, _, _, a, b) ->
    let pre, xs = seq ~copies:(may_store e) fx sx [ (a, "", false); (b, "", false) ] in
    (pre, C.Bin (sym, bulk_operand (List.nth xs 0), List.nth xs 1), int_k e)

(* A call of a function value: the callee, then the arguments. *)
and lcall_value fx sx (e : expr) =
  match e.e with
  | CallValue (c, xs, order) ->
    (* the arguments in the order they are written; the defaults not given, last *)
    let arr = Array.of_list xs in
    let order = order @ List.filter (fun i -> not (List.mem i order)) (List.mapi (fun i _ -> i) xs) in
    let pre, cs = seq_k fx sx ((c, "", false) :: List.map (fun i -> (arr.(i), "", false)) order) in
    let cc = fst (List.hd cs) in
    let by_param = Array.make (Array.length arr) (C.Id "", KNone) in
    List.iteri (fun k i -> by_param.(i) <- List.nth (List.tl cs) k) order;
    let cargs = List.map2 (fun (x : expr) (a, k) -> if x.ty = TInt && k <> KInt then C.Call (C.Id "snakehead::Int", [ a ]) else a)
        xs (Array.to_list by_param) in
    (pre, C.Call (cc, cargs), int_k e)
  | _ -> assert false

(* An int's low 64 bits, whatever its size, as a std::int64_t. *)
and lint64 fx sx (x : expr) =
  let pre, c, k = lexpr_k fx sx x in
  need "cstdint";
  (pre, if k = KInt then C.Call (C.Id "static_cast<std::int64_t>", [ C.Call (C.Dot (c, "low_bits"), []) ]) else c)

(* The low 64 bits of an int expression, as a std::uint64_t that wraps: of + - * & | ^ ~, a
   negation and a shift left by a constant from their operands' low 64 bits, of anything else from
   its value (Int::low_bits: a small int's own, a big one's read out of line). *)
and llow fx sx (x : expr) : C.stmt list * C.expr =
  let pre, c, _ = llow_k fx sx x in
  (pre, c)
and llow_k fx sx (x : expr) : C.stmt list * C.expr * ik =
  let pair op a b =
    let pre, xs = seq_by (fun ~text:_ x -> llow_k fx sx x) fx [ (a, "", false); (b, "", false) ] in
    match xs with [ (ca, _); (cb, _) ] -> (pre, C.Bin (binop_text op, ca, cb), KLow) | _ -> assert false in
  match (if Semantic.Types.int_folded x then Semantic.Types.const_big x else None) with
  | Some b -> ([], C.Id (low_literal b), KLow)
  | None -> (
    match x.e with
    (* (with -X assert-ranges, the whole value first, on an int of any size) *)
    | _ when machine64 fx.place x || not (low_step x) || !Syntax.Int_mode.assert_ranges ->
      let pre, c, k = lexpr_k fx sx x in
      need "cstdint";
      let c = match k with
        | KInt when Eager.enabled () && Eager.owned x -> C.Call (C.Id "snakehead::own::low_bits", [ c ])
        | KInt -> C.Call (C.Dot (c, "low_bits"), [])
        | _ -> C.Call (C.Id "static_cast<std::uint64_t>", [ c ]) in
      (pre, c, KLow)
    | Arith (Syntax.Ast.LShift, a, n) ->
      let pre, c = llow fx sx a in
      let k = Option.get (low_shift n) in
      if Int64.compare k 64L >= 0 then (pre, C.Bin ("*", c, C.Id "0ULL"), KLow)   (* every bit past them *)
      else (pre, C.Bin ("<<", c, C.Id (Int64.to_string k)), KLow)
    | Arith (op, a, b) -> pair op a b
    | Neg a ->
      let pre, c = llow fx sx a in
      (pre, C.Bin ("-", C.Id "0ULL", c), KLow)
    | _ -> assert false)

(* The value of an expression of [wide_step]'s operations as a snakehead::Wide: C++'s operators do them, once one operand
   of each is a Wide. Nothing in it needs a statement before it (read_only). *)
and lwide fx sx (x : expr) : C.expr =
  let operand (y : expr) =
    if wide_step fx.place y then (lwide fx sx y, true)
    else match constant64 y, lexpr_k fx sx y with
      | Some _, _ -> (lwide_constant y, false)
      | None, ([], c, k) -> (to64 c k, false)
      | _ -> internal "line %d: an operand of a wide operation that needs a statement" y.loc.line in
  let wide (c, is_wide) = if is_wide then c else C.Call (C.Id "snakehead::Wide", [ c ]) in
  match x.e with
  | Arith (Syntax.Ast.(Add | Sub | Mult) as op, a, b) ->
    let a = operand a and b = operand b in
    C.Bin (binop_text op, (if snd b then fst a else wide a), fst b)
  | Arith (op, a, b) ->
    C.Call (C.Id (if op = Syntax.Ast.Mod then "snakehead::mod" else "snakehead::floordiv"), [ wide (operand a); lwide_constant b ])
  | _ -> internal "line %d: no wide operation" x.loc.line
and lwide_constant (b : expr) = C.Id (int_literal (Option.get (constant64 b)))

(* f32(x) rounds to the nearest float, checked where it is, so that an error is reported at
   this line (CPython raises OverflowError for a finite value beyond its range); f64(x) is x.
   The integer types wrap (WrapFixed). *)
and lstore_fixed fx sx k (x : expr) =
  let cast c = C.Call (C.Id ("static_cast<" ^ fixed_cty k ^ ">"), [ c ]) in
  let named c ty base =
    match c with
    | C.Id _ -> ([], c)
    | _ ->
      let v = fresh_temp fx base in
      ([ C.s (C.Decl (ty, v, C.Eq c)) ], C.Id v) in
  (* raised, then tested at this line (fixed_overflow_ is not inlined: the error's text is cold) *)
  let overflow v =
    fixed_helper := true;
    [ C.s (C.ExprS (C.Call (C.Id "snakehead::raise_kind", [ C.Id "snakehead::FaultKind::OverflowError";
                                                        C.Call (C.Id "fixed_overflow_", [ v; C.Id (c_string (fixed_name k)); C.Line x.loc.line ]) ])));
      check_stmt fx sx ] in
  match k with
  | F64 -> let pre, c = lexpr fx sx x in (pre, c, KNone)
  | F32 -> (
    match x.e with
    | Float _ | Neg { e = Float _; _ } -> let pre, c = lexpr fx sx x in (pre, cast c, KNone)   (* checked by the compiler *)
    | _ ->
      need "cmath";
      let pre, c = lexpr fx sx x in
      let pv, v = named c "double" "value" in
      let r = fresh_temp fx "rounded" in
      (* a finite value beyond float's range rounds to infinity: CPython raises OverflowError *)
      let beyond = C.Bin ("&&", C.Call (C.Id "std::isinf", [ C.Id r ]), C.Un ("!", C.Call (C.Id "std::isinf", [ v ]))) in
      (pre @ pv @ [ C.s (C.Decl ("float", r, C.Eq (cast v))); C.s (C.If (beyond, overflow v, [])) ], C.Id r, KNone))
  | I8 | I16 | I32 | I64 | U8 | U16 | U32 | U64 ->
    internal "line %d: StoreFixed of %s (an integer width wraps: Builtins.fixed_cast gives WrapFixed)" x.loc.line (fixed_name k)

(* A read whose failure is tested where it is (Effects.op_tested, other than arithmetic): the
   runtime's test of its operand, SNK_REQUIRE, then the read itself, which the test made safe
   (COMPILER.md "Exceptions", question 1, "The forms"). The operand is read twice: a temporary
   unless its C++ may be. *)
and tested_read fx sx (e : expr) : C.stmt list * C.expr * ik =
  let operand (x : expr) =
    let pre, c, k = lexpr_k fx sx x in
    if rereadable c then (pre, c)
    else
      let t = fresh_temp fx "value" in
      (pre @ [ C.s (C.Decl (temp_ty x k, t, C.Eq c)) ], C.Id t) in
  let test pre ok = pre @ [ require_stmt fx sx ok ] in
  match e.e with
  | Widen ({ ty = TFixed k; _ } as x) when past_int k ->
    (* past the int's bits: OverflowError *)
    let pre, c = operand x in
    let whole = if k = U32 then C.Call (C.Id "static_cast<std::uint64_t>", [ c ]) else c in
    (test pre (C.Call (C.Id "snakehead::fits_int", [ whole ])), C.Call (C.Id ("static_cast<" ^ raw_int () ^ ">"), [ c ]), KRaw)
  | UnionGet (x, k) when may_change x ->
    (* a field, or a local a nested function assigns: read again, it may hold another member by now *)
    let pre, c = operand x in
    let holds = match open_optional x.ty with
      | Some t -> C.Call (C.Id ("snakehead::holds_value<" ^ cty t ^ ">"), [ c; field_where x; narrow_expected e.ty ])
      | None -> C.Call (C.Id (Printf.sprintf "snakehead::holds_member<%d>" k), [ c; field_where x; narrow_expected e.ty; union_names x.ty ]) in
    (test pre holds, held_value x.ty k c, int_k e)
  | UnionCast ({ e = Call (Func fn, _, _); _ } as x) ->
    (* an overloaded function's result as the union its chosen overload gives (Check: a call
       is cast only there) *)
    let pre, c = operand x in
    (test pre (C.Call (C.Id ("snakehead::union_holds<" ^ cty e.ty ^ ">"),
                       [ c; C.Id (c_string fn.name); narrow_expected e.ty; union_names x.ty; C.Id "snakehead::detail::NarrowForm::overload" ])),
     C.Call (C.Id ("snakehead::union_cast<" ^ cty e.ty ^ ">"), [ c ]), KNone)
  | UnionCast x ->
    (* a field read again (or a local a nested function assigns) may hold another member by now *)
    let pre, c = operand x in
    (test pre (C.Call (C.Id ("snakehead::union_holds<" ^ cty e.ty ^ ">"), [ c; field_where x; narrow_expected e.ty; union_names x.ty ])),
     C.Call (C.Id ("snakehead::union_cast<" ^ cty e.ty ^ ">"), [ c ]), KNone)
  | NotNone (x, use) ->
    (* None again: read for its attribute a or to store it, CPython's AttributeError; passed on, a TypeError *)
    let pre, c = operand x in
    let ok = match use with
      | Attr a -> C.Call (C.Id "snakehead::not_none_attr_ok", [ c; C.Id (c_string a) ])
      | AttrStore a -> C.Call (C.Id "snakehead::not_none_store_ok", [ c; C.Id (c_string a) ])
      | Passed -> C.Call (C.Id "snakehead::not_none_ok", [ c; field_where x; narrow_expected e.ty ])
      | KeyOf -> C.Call (C.Id "snakehead::not_none_key", [ c ])
      | Raises text -> C.Call (C.Id "snakehead::not_none_or", [ c; C.Id (c_string text) ]) in
    (test pre ok, C.Call (C.Id "snakehead::not_none", [ c ]), int_k e)
  | NarrowedAs (x, k, attr, use) ->
    let pre, c = operand x in
    let from = match x.ty with (TClass b | TOptional (TClass b)) when not (is_protocol b) -> desc_owner b | _ -> "snakehead::Object" in
    let object_ = object_of x.ty c in
    let targs = Printf.sprintf "<%s, %s>" (desc_owner k) from in
    let ok = match attr with
      | None ->
        (* None read for its attribute: CPython's AttributeError (a store's text for a store) *)
        let none_attr = match use with
          | Attr a -> [ C.Id (c_string a); C.Id "false" ]
          | AttrStore a -> [ C.Id (c_string a); C.Id "true" ]
          | Passed | KeyOf | Raises _ -> [] in
        C.Call (C.Id ("snakehead::narrowed_ok" ^ targs), [ object_; field_where x ] @ none_attr)
      | Some a -> C.Call (C.Id ("snakehead::attr_ok" ^ targs), [ object_; C.Id (c_string a) ]) in
    (test pre ok, C.Call (C.Id ("snakehead::narrowed_cast" ^ targs), [ object_ ]), KNone)
  | Field (obj, c, f) ->
    (* a field that may be unset: CPython's AttributeError *)
    let pre, o = operand obj in
    (test pre (field_test o obj f), field_read fx o obj f, field_k e c f)
  | Local v ->
    (* a module variable the top may leave unassigned, its flag tested; and one another thread may have made
       None since, held in a temporary *)
    let pre, c, k = lexpr_shape_ fx sx e in
    let set = match assigned_test fx v with Some ok -> [ require_stmt fx sx ok ] | None -> [] in
    if set <> [] && not (Semantic.Effects.optional_global e) then (set @ pre, c, k)
    else
      let t = fresh_temp fx v.vname in
      (set @ pre @ C.s (C.Decl (temp_ty e k, t, C.Eq c))
       :: (if Semantic.Effects.optional_global e then [ require_stmt fx sx (C.Call (C.Id "snakehead::still_object", [ C.Id t; C.Id (c_string v.vname) ])) ] else []),
       C.Id t, k)
  | Index (l, i) ->
    (* the element read into a temporary, or, where it is only compared with a character, its code
       point *)
    let key = u64_key l i in
    let pre, xs = seq_k fx sx [ (l, "", false); (Option.value key ~default:i, "", false) ] in
    let (cl, _), (ci, ki) = (List.nth xs 0, List.nth xs 1) in
    let pre_q, cl, ci = twice_for_miss fx sx l (Option.value key ~default:i) cl ci ki ~u64:(key <> None) in
    let pre = pre @ pre_q in
    let coded = An.Phys.mem compared_codes e in
    (* (the container's element: the expression's own type may be a wider one) *)
    let elem = match l.ty with TList t | TTupleOf t | TArray t | TDict (_, t) -> t | _ -> e.ty in
    let t = fresh_temp fx (if coded then "code" else "item") in
    if coded then Hashtbl.replace code_temps t ();
    let read = if coded then C.Call (C.Dot (as_str_object l cl, "code"), [ ci; C.Id t ]) else item_at fx l (as_str_object l cl) ci ki ~u64:(key <> None) (C.Id t) in
    let before, tests = item_tests fx sx l (as_str_object l cl) ci ~u64:(key <> None) (C.Id t) read in
    (pre @ before @ (if coded then C.s (C.Decl ("char32_t", t, C.Brace [])) else unfilled elem t) :: tests, C.Id t, if coded then KNone else int_k { e with ty = elem })
  | _ -> internal "line %d: a tested read of no such operation" e.loc.line

(* An operation that leaves its exception pending (Effects.result_tested): its value in a temporary, tested at once
   (SNK_CHECK). float(n) by the form that says whether a float holds n. *)
and tested_result fx sx ~text (e : expr) : C.stmt list * C.expr * ik =
  let t = fresh_temp fx "value" in
  match e.e with
  | ToFloat x -> (
    let pre, c, k = if wide_step fx.place x then ([], lwide fx sx x, KInt) else lexpr_k fx sx x in
    if k = KInt then
      (pre @ [ C.s (C.Decl ("double", t, C.Brace [])); require_stmt fx sx (C.Call (C.Id "snakehead::to_float", [ c; C.Id t ])) ], C.Id t, KNone)
    else (pre @ [ C.s (C.Decl ("double", t, C.Eq (C.Call (C.Id "static_cast<double>", [ c ])))) ], C.Id t, KNone))
  | _ ->
    let pre, c, k = lexpr_shape_ fx sx ~text ~raw:true e in
    (pre @ [ C.s (C.Decl (temp_ty e k, t, C.Eq c)); check_stmt fx sx ], C.Id t, k)

(* An operation that may raise (Effects.arith_tested), as lowered plainly ([c], an operator or
   a runtime function of two values): the runtime function that takes the result's place as its
   last argument and says whether it failed (COMPILER.md "Exceptions", question 1, "The
   forms"), into a temporary, tested at once (SNK_REQUIRE). *)
and tested_arith fx sx (e : expr) ((pre, c, k) : C.stmt list * C.expr * ik) =
  let f, args =
    match c with
    | C.Call (C.Id f, args) -> (f, args)
    | C.Bin ("%", a, b) -> ("snakehead::mod", [ a; b ])   (* Int's operator% *)
    | _ -> internal "line %d: an operation that may raise lowered as %s" e.loc.line (Cppgen.Emit.expr c) in
  let base = match String.index_opt f '<' with Some i -> String.sub f 0 i | None -> f in   (* fixed_mod<T> *)
  let base = match String.rindex_opt base ':' with Some i -> String.sub base (i + 1) (String.length base - i - 1) | None -> base in
  let ty, k =
    match base with
    | "fixed_floordiv" | "fixed_mod" | "fixed_lshift" | "fixed_rshift" -> (cty e.ty, KNone)
    | "ipow" | "lshift" | "rshift" | "lshift_masked" -> ("snakehead::Int", KInt)
    | "floordiv64" | "mod64" | "lshift64" | "rshift64" | "pow64" -> need "cstdint"; ("std::int64_t", KRaw)
    | "truediv" | "div" | "fpow" | "fsquare" | "param_truediv" -> ("double", KNone)
    | "floordiv" | "mod" -> (
      match e.ty with
      | TInt -> ("snakehead::Int", KInt)
      | TFloat | TFixed (F64 | F32) -> ("double", KNone)
      | _ -> (cty e.ty, KNone))
    | _ -> internal "line %d: %s, which says nothing of its failure" e.loc.line f in
  let t = fresh_temp fx base in
  (* by zero, where the try's clause cannot tell (Semantic.Quiet) *)
  let by_zero = match (e.e, args) with
    | Arith ((Syntax.Ast.Div | FloorDiv | Mod), { ty = TInt | TFloat; _ }, b), [ _; cb ] when rereadable cb && not (Semantic.Effects.nonzero b) ->
      Option.to_list (missed sx Semantic.Exceptions.zero_division (lazy (C.Call (C.Id "snakehead::divides", [ cb ]))))
    | _ -> [] in
  (pre @ by_zero @ [ C.s (C.Decl (ty, t, C.Brace [])); require_stmt fx sx (C.Call (C.Id f, args @ [ C.Id t ])) ], C.Id t, k)

and lexpr fx sx ?text (e : expr) : C.stmt list * C.expr =
  let pre, c, _ = lexpr_k fx sx ?text e in
  (pre, c)

(* ... a constant's, as the machine integer its declaration holds *)
and lexpr_const fx sx (e : expr) : C.stmt list * C.expr =
  let pre, c, k = lexpr_k fx sx e in
  (pre, fst (unconst (c, k)))

(* ... whose value goes where the program holds an int of any size: a result, a local, a store *)
and lexpr_int fx sx (e : expr) : C.stmt list * C.expr =
  let pre, c, k = lexpr_k fx sx e in
  (pre, fst (int_value fx.place e (c, k)))

(* Operands in Python's order: those whose evaluation could be reordered
   against another become named temporaries (specification 7.5). *)
and seq_k ?copies fx sx items = seq_by ?copies (fun ~text x -> lexpr_k fx sx ~text x) fx items

(* ... each lowered by [lower] *)
and seq_by ?(copies = false) lower fx (items : (expr * string * bool) list) : C.stmt list * (C.expr * ik) list =
  let lowered = List.map (fun (x, hint, text) -> (x, hint, lower ~text x)) items in
  let arr = Array.of_list lowered in
  let n = Array.length arr in
  (* an operand already evaluated into a temporary has no effects left *)
  let is_temp i =
    let x, _, (_, c, _) = arr.(i) in
    (* a comprehension's value is its hidden local, which nothing else writes *)
    (match x.e with Comp _ -> true | _ -> false) || residual_done fx c in
  let level i = if is_temp i then An.Pure else let x, _, _ = arr.(i) in An.expr_level x in
  let stable i = let x, _, _ = arr.(i) in is_temp i || An.stable x in
  let others i p = let r = ref false in for j = 0 to n - 1 do if j <> i && p j then r := true done; !r in
  (* an operand that can fail is ordered against operands with effects (an error
     must come after the effects Python performs first), not against other fails *)
  let fails i = let x, _, _ = arr.(i) in (not (is_temp i)) && Semantic.Effects.expr_fails x in
  (* two reads through a set bit (item 6) are ordered against each
     other: the AttributeError names the field CPython names. Other fails are not (COMPILER.md,
     Evaluation order). *)
  let checked i = let x, _, _ = arr.(i) in Semantic.Effects.has_checked_read x in
  let checked_after i = let r = ref false in for j = i + 1 to n - 1 do if checked j then r := true done; !r in
  let hoist = Array.init n (fun i ->
      (level i <> An.Pure && others i (fun j -> level j <> An.Pure || fails j))
      || (fails i && others i (fun j -> level j <> An.Pure))
      || (level i = An.Heap && others i (fun j -> not (stable j)))
      || ((not (is_temp i)) && checked i && checked_after i)) in
  (* [later]: an operand after this one is evaluated in statements before the expression;
     [effects]: among those, one with effects, which an error of this one comes before *)
  let later = ref false and effects = ref false in
  for i = n - 1 downto 0 do
    let x, _, (pre, _, _) = arr.(i) in
    if (!later && not (stable i)) || (!effects && fails i) then hoist.(i) <- true;
    if pre <> [] || hoist.(i) then begin
      later := true;
      if An.expr_level x <> An.Pure then effects := true
    end
  done;
  let pre = ref [] and out = ref [] in
  Array.iteri (fun i (x, hint, (p, c, k)) ->
      pre := !pre @ p;
      if hoist.(i) && x.ty <> TNone then begin
        (* named after the parameter it is passed to (plain), else after the callee (numbered) *)
        let t =
          if hint <> "" && not (Hashtbl.mem fx.names hint) && not (Hashtbl.mem fx.shadow hint) then fresh_plain fx hint
          else fresh fx (if hint <> "" then hint else match x.e with Call (c, _, _) -> callee_name c | _ -> "tmp") in
        Hashtbl.replace fx.temps t ();
        (* a borrowed iterator (a snakehead::Borrowed, not a pointer): the iterator is held, borrowed
           where it is passed *)
        let c, passed = match c with
          | C.Call ((C.Id "snakehead::borrow" as f), [ it ]) -> (it, C.Call (f, [ C.Id t ]))
          | _ -> (c, C.Id t) in
        pre := !pre @ [ C.s (C.Decl (temp_ty x k, t, C.Eq c)) ];
        out := (passed, k) :: !out
      end else out := ((if copies then own_value x c else c), k) :: !out) arr;
  (!pre, List.rev !out)

and seq ?copies fx sx items : C.stmt list * C.expr list =
  let pre, xs = seq_k ?copies fx sx items in
  (pre, List.map fst xs)

and lcall fx sx ~top (e : expr) callee args order : C.stmt list * C.expr =
  let e, callee, args, order = match number_operation e with
    | Some ({ e = Call (c, a, o); _ } as x) -> (x, c, a, o)
    | _ -> (e, callee, args, order) in
  let pre, c, k = lcall_k fx sx ~top e callee args order in
  (pre, if Semantic.Field_ranges.result callee <> None && not top then fst (int_value fx.place e (c, k)) else c)

(* A list, set or dict display of literals (Cpp_shape.is_table): made by the runtime from a constant table
   (snakehead::of_rows). An int has 32 bits in its row where every row's fits, 64 otherwise. *)
and table fx sx (e : expr) : C.expr =
  let xs, dict, make = match e.e with
    | ListLit xs -> (xs, false, "of_rows")
    | Call (Builtin { bk = DictLit; _ }, xs, _) -> (xs, true, "of_rows")
    | Call (Builtin { bk = SetLit; info = { bcall = CFunc "snakehead::set_constant"; _ } }, xs, _) -> (xs, false, "constant_of_rows")
    | Call (Builtin { bk = SetLit; _ }, xs, _) -> (xs, false, "of_rows")
    | _ -> internal "line %d: a table of no display" e.loc.line in
  let parts (x : expr) = match x.e with TupleLit ys -> ys | _ -> assert false in
  let tuple = function
    | [ a; b ] -> need "utility"; "std::pair<" ^ a ^ ", " ^ b ^ ">"
    | ts -> need "tuple"; "std::tuple<" ^ String.concat ", " ts ^ ">" in
  (* the C++ type of a column: of the values [xs], one from each row *)
  let rec column (xs : expr list) =
    let x = List.hd xs in
    match x.e with
    | TupleLit ys -> tuple (List.mapi (fun i _ -> column (List.map (fun x -> List.nth (parts x) i) xs)) ys)
    | Str _ -> "snakehead::TextRow"
    | _ when x.ty = TInt ->
      need "cstdint";
      let narrow x = match Semantic.Cpp_shape.literal_int x with
        | Some v -> Int64.compare v (-2147483647L) >= 0 && Int64.compare v 2147483647L <= 0 | None -> false in
      if List.for_all narrow xs then "std::int32_t" else "std::int64_t"
    | _ -> cty x.ty in
  let rec value (x : expr) = match x.e with
    | TupleLit ys -> C.Braced (None, List.map value ys)
    | _ ->
      match Semantic.Cpp_shape.literal_int x with
      | Some v -> C.Id (int_literal v)
      | None ->
        match Semantic.Cpp_shape.literal_special x with
        | Some f -> C.Id (float_literal f "")
        | None -> snd (lexpr fx sx x) in
  let rec pairs = function k :: v :: rest -> (k, v) :: pairs rest | _ -> [] in
  let row, rows =
    if dict then
      let kvs = pairs xs in
      let ks, vs = List.split kvs in
      (tuple [ column ks; column vs ], List.map (fun (k, v) -> C.Braced (None, [ value k; value v ])) kvs)
    else (column xs, List.map value xs) in
  C.Rows (Printf.sprintf "snakehead::%s<%s>" make (cty e.ty), row, rows)

(* A call: its arguments in Python's order (lcall_args), the C++ call of the callee, then
   the check of a call that can raise (checked_call). *)
(* A value boxed for a dynamic operation, of a type that a field or a parameter may have, and the value *)
and boxed_here (x : expr) = match x.e with
  | Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> (match y.ty with TInt | TFloat | TBool | TStr | TBytes -> true | TClass c | TOptional (TClass c) -> not c.value && not c.cbuiltin && c.chost = None && not (is_protocol c) | _ -> false)
  | _ -> false
and unboxed (x : expr) = match x.e with Call (_, [ y ], _) -> y | _ -> x

(* The read of an attribute by its name that is [args], its value to be of the type [t]: the operation, the object and the name *)
and attribute_read (t : ty) args = match args with
  | [ { e = Call ((Builtin { bk = Dyn spec; _ } as inner), [ o ], order); _ } ]
    when String.starts_with ~prefix:"getattr:" spec
      && (match t with TInt | TFloat | TBool | TStr | TBytes -> true | TClass c | TOptional (TClass c) -> not c.value && not c.cbuiltin && c.chost = None && not (is_protocol c) | _ -> false) ->
    Some (inner, o, order, String.sub spec 8 (String.length spec - 8))
  | _ -> None

(* A call by position whose last argument alone is spread, looked up by its name: "callmethod:name*" of the object and its arguments *)
and spread_call spec args =
  let name = if String.starts_with ~prefix:"callmethod:" spec && String.ends_with ~suffix:"/*" spec then String.sub spec 0 (String.length spec - 2) else "" in
  match args with
  | [ o; { e = Call (Builtin { bk = Dyn list; _ }, (_ :: _ as xs), _); _ }; { e = Call (Builtin { bk = Dyn "builtin:kwargs*"; _ }, [], _); _ } ]
    when name <> "" && list = "builtin:list*" ^ String.make (List.length xs - 1) '0' ^ "1" -> Some (name ^ "*", o :: xs)
  | _ -> None

(* The argument of a parameter that is a machine integer (Field_ranges.params): one that is stepped is tested *)
and machine_arg fx key ((x : expr), (c, k)) =   (* (or what a function returns) *)
  let module F = Semantic.Field_ranges in
  let r = Semantic.Ranges.of_expr (Lazy.force fx.place.ranges) x in
  if F.Named.mem key !F.stepped && F.step_of x <> None && F.needs_test r then
    let _, func, name = key in
    counted_value (Printf.sprintf "%s(%s)" (F.written_name func) name) c k
  else proven ~line:x.loc.line (F.Keys.find key !F.params) (to64 c k) (as_int_k c k)

(* ... a value that was counted, for a place that has to hold a small int *)
and counted_value name c k = C.Call (C.Id "snakehead::counted_to", [ to64 c k; C.Id (Printf.sprintf "%S" name) ])

(* The arguments of a function of the program's, each for its parameter [targets] *)
and given_args fx targets xs = match targets, xs with
  | Some k :: ks, x :: xs when Semantic.Field_ranges.(Keys.mem k !params) -> (machine_arg fx k x, KRaw) :: given_args fx ks xs
  | _ :: ks, (x, ck) :: xs -> int_value fx.place x ck :: given_args fx ks xs
  | [], xs -> List.map (fun (x, ck) -> int_value fx.place x ck) xs
  | _, [] -> []

and lcall_k fx sx ~top (e : expr) callee args order : C.stmt list * C.expr * ik =
  only_looked_for callee args;
  match callee with
  | Builtin { bk = DictLit | SetLit; _ } when Semantic.Cpp_shape.is_table e -> ([], table fx sx e, KNone)
  | Builtin { bk = EnumOf _ | EnumNamed _ | StoreFixed _ | WrapFixed _; _ } -> lexpr_k fx sx e   (* checked where they are *)
  (* (not where it is tested, as Cpp_shape.needs_pre has it: a loop's body lowered again for bounds past 64 bits has a counter of any size) *)
  | Builtin { info = { bcall = CFunc "snakehead::int_text"; _ }; _ }
    when machine64 fx.place (List.hd args) && Semantic.Effects.call_raises e = [] -> lexpr_k fx sx (List.hd args)
  (* o.name of an Any, whose value has a type (Check.read_by_name) *)
  | Builtin { bk = DynTo (t, _); _ } when attribute_read t args <> None ->
    let inner, o, order, name = Option.get (attribute_read t args) in
    let pre, _, kargs = lcall_args fx sx inner [ o ] order in
    let c, k = List.hd kargs in
    let known = match o.e with Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> y | _ -> o in
    let o = if o.ty = TAny then c else box_value o (c, k) in
    let general = match dyn_site fx name, t with
      | Some at, TClass k -> C.Call (C.Id (Printf.sprintf "snakehead::dyn::object_attr<%s>" (cls_cpp k)), [ C.Id at; o; C.Id "false" ])
      | Some at, TOptional (TClass k) -> C.Call (C.Id (Printf.sprintf "snakehead::dyn::object_attr<%s>" (cls_cpp k)), [ C.Id at; o; C.Id "true" ])
      | Some at, _ -> C.Call (C.Id (Printf.sprintf "snakehead::dyn::attr_as<%s>" (cty t)), [ C.Id at; o ])
      | None, _ -> internal "line %d: an attribute read in a constant expression" e.loc.line in
    checked_call fx sx ~top e callee pre (Known_classes.read_as ~of_:known.ty t o name general)
  (* o.name = v and o.name(v) of an Any, v of a type: held as it is where it is computed first, for a class that takes it so *)
  | Builtin { bk = Dyn spec; _ } when (String.starts_with ~prefix:"setattr:" spec || String.starts_with ~prefix:"callmethod:" spec || String.starts_with ~prefix:"callkept:" spec) && List.exists boxed_here (List.tl args) ->
    lcall_k fx sx ~top e callee (List.hd args :: List.map (fun x -> if boxed_here x then unboxed x else x) (List.tl args)) order
  (* o.name(a, *xs): the values that are spread are given from where they are *)
  | Builtin { bk = Dyn spec; _ } when spread_call spec args <> None ->
    let spec, args = Option.get (spread_call spec args) in
    (match (Semantic.Builtin_facts.call (Dyn spec) TAny e.loc args).e with
     | Call (callee, args, order) -> lcall_k fx sx ~top { e with e = Call (callee, args, order) } callee args order
     | _ -> internal "line %d: a call with values spread" e.loc.line)
  (* the length of an object below list, or its truth: of the list it holds *)
  | Builtin { bk = Dyn ("len" | "truth"); _ } when (match args with [ x ] -> boxed_here x && Known_classes.held (unboxed x).ty "__len__" (C.Id "") <> None | _ -> false) ->
    lcall_k fx sx ~top e callee [ unboxed (List.hd args) ] order
  | Builtin { bk = Print _ | StrOf | ReprOf; _ } when List.exists is_u64_read args ->
    (* a u64 printed: to_text(std::uint64_t), the whole range *)
    lcall_k fx sx ~top { e with e = Call (callee, List.map u64_unread args, order) } callee (List.map u64_unread args) order
  | _ ->
  let args = match callee, args with
    | Super m, self :: xs when m.mname = "__exit__" && not (Semantic.Cpp_shape.exit_takes_anys m) ->
      self :: List.mapi (fun i (x : expr) -> match Semantic.Cpp_shape.exit_argument i x with
          | Some (Pointer y) when (List.nth m.msig.params i).pty = TAny -> y
          | _ -> x) xs
    | _ -> args in
  let pre, recv, kargs = lcall_args fx sx callee args order in
  (* a program's exception class made with k positional arguments: they are its args as well
     (Hir.exception_sites), boxed, so each is read twice: held in a temporary unless it is a
     literal or a constant (Cpp_shape.held_twice) *)
  let pre, kargs, boxed =
    match callee with
    | Ctor (c, site) when subclass c Semantic.Exceptions.base_exc -> (
      match Hashtbl.find_opt exception_sites site with
      | Some (Leading k) when k > 0 ->
        let extra = ref [] in
        let kargs = List.mapi (fun i ((x : expr), (c, ik)) ->
            if i >= k || not (Semantic.Cpp_shape.held_twice x) then (c, ik)
            else
              let t = fresh fx "arg" in
              Hashtbl.replace fx.temps t ();
              extra := !extra @ [ C.s (C.Decl (temp_ty x ik, t, C.Eq c)) ];
              (C.Id t, ik)) (List.combine args kargs) in
        let boxed = List.filteri (fun i _ -> i < k) (List.combine args kargs) |> List.map (fun (x, ck) -> box_value x ck) in
        (pre @ !extra, kargs, boxed)
      | _ -> (pre, kargs, []))
    | _ -> (pre, kargs, []) in
  (* an int argument of a function of the program's (one of the runtime's or a host's converts
     by its own rules) *)
  let kargs = match callee with
    | Func { extern = None; _ } | Generic ({ extern = None; _ }, _) | Method { mhost = None; _ } | GenericMethod ({ mhost = None; _ }, _)
    | Super { mhost = None; _ } | Ctor ({ chost = None; _ }, _) | Builtin { info = { bcall = CMethod "append"; _ }; _ } ->
      given_args fx (Semantic.Field_ranges.called callee args) (List.combine args kargs)
    | _ -> kargs in
  (* a function value for a parameter that takes it by its type: a closure's struct as it is, or a fn *)
  let kargs = if Hashtbl.length By_type.taken = 0 then kargs else
      let first = match callee with Method _ | GenericMethod _ | Super _ -> 1 | _ -> 0 in
      List.mapi (fun i ((x : expr), (c, k)) -> match x.ty, x.e with
          | TFunc _, (Closure _ | Local _ | BoundMethod (_, { mhost = None; _ })) -> (c, k)
          | TFunc _, _ when By_type.takes callee (i - first) -> (C.Call (C.Id (cty x.ty), [ c ]), k)
          | _ -> (c, k)) (List.combine args kargs) in
  let cargs = List.map fst kargs in
  let mark = call_mark callee in
  let ce =
    match callee with
    | Func ({ extern = Some x; _ } as f) -> host_call f x args kargs
    | Func f ->
      let n = func_cpp f in
      if f.generator <> None then C.Call (C.Id ("snakehead::make<" ^ n ^ ">"), cargs)
      else C.Call (mark (C.Id n), cargs)
    | Generic (f, tys) when f.generator <> None ->
      C.Call (C.Id ("snakehead::make<" ^ func_cpp f ^ "<" ^ String.concat ", " (List.map cty tys) ^ ">>"), cargs)
    | Generic (f, tys) ->
      (* the type arguments are given: deduction would take an int literal as int, not snakehead::Int *)
      C.Call (mark (C.Id (func_cpp f ^ "<" ^ String.concat ", " (List.map cty tys) ^ ">")), cargs)
    | Method _ | GenericMethod _ ->
      let m, targs = match callee with
        | GenericMethod (m, tys) -> (m, "<" ^ String.concat ", " (List.map cty tys) ^ ">")
        | Method m -> (m, "")
        | _ -> assert false in
      let r, cr = Option.get recv in
      (match m.mhost with
       | Some x -> host_method_call m x (match r.e with Self -> self_expr fx | _ -> cr) (List.tl args) (List.tl kargs)
       | None ->
         let name = method_cpp_name m ^ targs in
         let target = match r.e with
           (* a static method no subclass overrides is a static member *)
           | Call (Builtin { bk = ClassObject c; _ }, [], _) when static_member m -> C.Id (cls_cpp c ^ "::" ^ name)
           | Self -> self_member fx name
           | _ -> (match r.ty with TClass c when c.value -> C.Dot (cr, name) | _ -> C.Arrow (cr, name))
         in
         if is_protocol m.mcls && is_property m then
           (* a Protocol's property: the class's property or its field (Protocol_cpp) *)
           C.Call (mark (C.Id (qualify m.mcls.cmod (Protocol_cpp.property_fn m.mcls m))), [ cr ])
         else C.Call (mark target, List.tl cargs))
    | Super ({ mhost = Some x; _ } as m) ->
      let r, cr = Option.get recv in
      host_method_call ~super:true m x (match r.e with Self -> self_expr fx | _ -> cr) (List.tl args) (List.tl kargs)
    | Super m ->
      (* the base's own method, named with its class: a call no override takes *)
      let r, cr = Option.get recv in
      let name = cls_cpp (seen_by r m.mcls) ^ "::" ^ method_cpp_name m in
      let cargs = if m.mname <> "__exit__" || Semantic.Cpp_shape.exit_takes_anys m then cargs else
          List.hd cargs :: List.mapi (fun i ((x : expr), c) -> match Semantic.Cpp_shape.exit_argument i x with
              | Some (Given v) when (List.nth m.msig.params i).pty = TAny -> C.Id (Semantic.Cpp_shape.exit_given v)
              | _ -> c) (List.combine (List.tl args) (List.tl cargs)) in
      (* one that uses the exception alone takes it alone: the others computed, where that does
         anything *)
      let cargs = match cargs with
        | [ self; a; b; c ] when m.mname = "__exit__" && not (Semantic.Cpp_shape.exit_takes_three m) ->
          let unused = List.filter_map (fun ((x : expr), c) -> if An.stable x then None else Some (C.Call (C.Id "static_cast<void>", [ c ])))
              [ (List.nth args 1, a); (List.nth args 3, c) ] in
          [ self; if unused = [] then b
                    else C.Call (C.Id "", [ List.fold_right (fun u rest -> C.Bin (",", u, rest)) unused b ]) ]   (* (a parenthesis) *)
        | _ -> cargs in
      C.Call (mark (match r.e with Self -> self_member fx name | _ -> C.Arrow (cr, name)), List.tl cargs)
    | Ctor (c, site) when is_typeddict c -> ctor_call fx c site (Structural.td_ctor_args c order cargs)
    (* a host class's constructor takes its arguments as a host function does (a str as
       std::string_view), also as the constructor of a script class that has no __init__ of its own *)
    | Ctor (c, site) when c.chost <> None || (match find_method c "__init__" with Some { mhost = Some _; _ } -> true | _ -> false) ->
      if Semantic.Escape.is_frame site then internal "line %d: an object of a host class in the frame" e.loc.line;
      host_make c (match c.chost with Some q -> q | None -> cls_cpp c) (host_args (Semantic.Check.ctor_params c) args kargs)
    | Ctor (c, site) when cargs <> [] && Hashtbl.find_opt exception_sites site = Some Boxed && subclass c Semantic.Exceptions.base_exc ->
      (* an exception class without an __init__ of its own: its arguments, boxed, are its args *)
      C.Call (C.Id ("snakehead::exception_with<" ^ cls_cpp c ^ ">"), cargs)
    | Ctor (c, site) -> ctor_call ~boxed fx c site cargs
    | Builtin b -> (
      let c = builtin_call ~site:(dyn_site fx) e b args cargs kargs in
      match args with
      | l :: _ when An.asked_method b l.ty -> (
        match (asked fx l, c) with
        | Some own, C.Call (C.Dot _ as f, xs) -> C.Call (f, xs @ [ asked_arg own ])
        | Some own, C.Un ("!", C.Call (C.Dot _ as f, xs)) -> C.Un ("!", C.Call (f, xs @ [ asked_arg own ]))
        | _ -> c)
      | _ when Eager.spends b args -> (
        match cargs with
        | [ C.Id t ] when Hashtbl.mem fx.temps t -> C.Call (C.Id "snakehead::own::spent", [ C.Id t; c ])
        | _ -> c)
      | _ -> c)
  in
  checked_call fx sx ~top e callee pre ce

(* A call's arguments in Python's order: the receiver of a method first (C++17 sequences it
   before the arguments), the others in source order, each named after its parameter if it
   becomes a temporary. The statements before them, the receiver (with its C++), and each
   argument's C++ and int kind by parameter. *)
and lcall_args fx sx callee (args : expr list) order =
  match Semantic.Host_spans.flatten callee args order with
  | Some (flat, flat_order, places) ->
    (* (the items evaluated as arguments of their own, then the spans made of them in the call) *)
    let names = List.map (fun _ -> "") flat in
    let names = match callee with Method _ | Super _ -> "self" :: List.tl names | _ -> names in
    let pre, recv, kargs = lcall_places fx sx callee names flat flat_order in
    let at = Array.of_list (List.combine flat kargs) in
    (pre, recv, List.map (function
         | Semantic.Host_spans.At k -> snd at.(k)
         | Span (t, ks) -> (host_span t (List.map (fun (k, spread) -> let x, c = at.(k) in ((x, spread), c)) ks), KNone)
         | Value (t, k) ->
           let _, (c, _) = at.(k) in
           (C.Call (C.Dot (C.Call (C.Id ("snakehead::host_items<" ^ host_cty t ^ ">"), [ c ]), "span"), []), KNone)) places)
  | None ->
  let params = match callee with
    | Func f | Generic (f, _) -> List.map (fun p -> p.pname) f.fsig.params
    | Method m | GenericMethod (m, _) | Super m -> "self" :: List.map (fun p -> p.pname) m.msig.params
    | Ctor (c, _) -> List.map (fun p -> p.pname) (Semantic.Check.ctor_params c)
    | Builtin _ -> List.map (fun _ -> "") args
  in
  let pre, recv, kargs = lcall_places fx sx callee params args order in
  (match callee with
   (* (a closure as it is, for a parameter that is only called: Semantic.Direct_fns; a function by its name is a function value) *)
   | Method m | Super m when List.exists Semantic.Direct_fns.is_param m.msig.params ->
     let one i ((c, k) as arg) = match (if i = 0 then None else List.nth_opt m.msig.params (i - 1)) with
       | Some p when Semantic.Direct_fns.is_param p ->
         (match (List.nth args i).e with Closure _ | Local _ | BoundMethod _ -> arg | _ -> (C.Call (C.Id (cty p.pty), [ c ]), k))
       | _ -> arg in
     (pre, recv, List.mapi one kargs)
   | _ -> (pre, recv, kargs))

and lcall_places fx sx callee params (args : expr list) order =
  let text = match callee with Builtin { bk = Print _; _ } -> true | _ -> false in
  let arr = Array.of_list args in
  let recv, rest_order = match callee with
    | Method _ when Semantic.Cpp_shape.receiver_late order -> (None, order)
    | Method _ | GenericMethod _ | Super _ -> (Some arr.(0), List.filter (( <> ) 0) order)
    | _ -> (None, order)
  in
  let items = List.map (fun i ->
      let hint = match List.nth_opt params i with Some "self" | None -> "" | Some p -> Semantic.Names.cpp p in
      (arr.(i), hint, text)) rest_order in
  let copies = may_store { e = Call (callee, args, order); ty = TNone; loc = Syntax.Ast.no_loc } in
  let pre_args, cargs_eval = seq_k ~copies fx sx items in
  let by_param = Array.make (Array.length arr) (C.Id "", KNone) in
  List.iteri (fun k i -> by_param.(i) <- List.nth cargs_eval k) rest_order;
  let pre_recv, recv = match recv with
    | None when (match callee with Method _ -> true | _ -> false) -> ([], Some (arr.(0), fst by_param.(0)))
    | None -> ([], None)
    | Some r ->
      let p, c = lexpr fx sx r in
      if (pre_args <> [] || Semantic.Cpp_shape.recv_ordered r (List.map (fun i -> arr.(i)) rest_order)) && not (An.stable r) then begin
        let t = fresh_temp fx "self" in
        (p @ [ C.s (C.Decl (cty r.ty, t, C.Eq c)) ], Some (r, C.Id t))
      end else (p, Some (r, c))
  in
  (* the object of a dict, set or str method is a snakehead::str even when it is a literal *)
  (match callee with
   | Builtin { bk = Contains _; _ } | Builtin { info = { bcall = CMethod _; _ }; _ } ->
     by_param.(0) <- (as_str_object arr.(0) (fst by_param.(0)), snd by_param.(0))
   | _ -> ());
  (pre_recv @ pre_args, recv, Array.to_list by_param)

(* An expression as the value of a declaration or assignment: value structs and
   lists keep their braces. *)
let lvalue_init fx sx (x : expr) ~decl : C.stmt list * C.init =
  let x = Option.value (number_operation x) ~default:x in
  match x.e with
  | Call ((Ctor (c, _) as ctor), args, order) when c.value ->
    let pre, ce = lcall fx sx ~top:true x ctor args order in
    (match ce with C.Braced (_, xs) when decl -> (pre, C.Brace xs) | C.Braced (_, xs) -> (pre, C.Eq (C.Braced (None, xs))) | _ -> (pre, C.Eq ce))
  | ListLit [] when decl && not (to_fill x) -> ([], C.NoInit)
  | Call (Builtin { bk = DictLit | SetLit; _ }, [], _) when decl -> ([], C.NoInit)
  | ListLit _ when decl -> (
    let pre, ce = lexpr fx sx x in
    match ce with C.Braced (_, xs) -> (pre, C.Brace xs) | _ -> (pre, C.Eq ce))
  | Call (callee, args, order) when Semantic.Field_ranges.result callee <> None ->
    let pre, c, k = lcall_k fx sx ~top:true x callee args order in
    (pre, C.Eq (fst (int_value fx.place x (c, k))))
  | Call (callee, args, order) ->
    let pre, ce = lcall fx sx ~top:true x callee args order in
    (pre, C.Eq ce)
  | _ ->
    let pre, ce = lexpr_int fx sx x in
    (pre, C.Eq ce)
