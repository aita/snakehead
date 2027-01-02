(* SPDX-License-Identifier: MIT *)
(* Expressions (specification 4.2, 7.5): each lowered to the statements that must run first
   and its C++ value, operands with effects in Python's order, calls that can raise checked.

   Its parts are the files that it opens below, each of which uses only those before it. *)

open Hir
open Cnames
open Lctx
open Temps
open Lexpr_values
open Lexpr_calls
module C = Cppgen.Cpp
module An = Analysis

(* [], which is appended to soon: list<T>::to_fill *)
let to_fill (e : expr) = e.e = ListLit [] && (match e.ty with TList _ -> true | _ -> false)

(* The read of an attribute by its name that is [args], its value to be of the type [t]: the operation, the object and the name *)
let attribute_read (t : ty) args = match args with
  | [ { e = Call ((Builtin { bk = Dyn spec; _ } as inner), [ o ], order); _ } ]
    when String.starts_with ~prefix:"getattr:" spec
      && (match t with TInt | TFloat | TBool | TStr | TBytes -> true | TClass c | TOptional (TClass c) -> not c.value && not c.cbuiltin && c.chost = None && not (is_protocol c) | _ -> false) ->
    Some (inner, o, order, String.sub spec 8 (String.length spec - 8))
  | _ -> None

(* A value boxed for a dynamic operation, of a type that a field or a parameter may have, and the value *)
let boxed_here (x : expr) = match x.e with
  | Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> (match y.ty with TInt | TFloat | TBool | TStr | TBytes -> true | TClass c | TOptional (TClass c) -> not c.value && not c.cbuiltin && c.chost = None && not (is_protocol c) | _ -> false)
  | _ -> false

(* ... a value that was counted, for a place that has to hold a small int *)
let counted_value name c k = C.Call (C.Id "snakehead::counted_to", [ to64 c k; C.Id (Printf.sprintf "%S" name) ])

(* The argument of a parameter that is a machine integer (Field_ranges.params): one that is stepped is tested *)
let machine_arg fx key ((x : expr), (c, k)) =   (* (or what a function returns) *)
  let module F = Semantic.Field_ranges in
  let r = Semantic.Ranges.of_expr (Lazy.force fx.place.ranges) x in
  if F.Named.mem key !F.stepped && F.step_of x <> None && F.needs_test r then
    let _, func, name = key in
    counted_value (Printf.sprintf "%s(%s)" (F.written_name func) name) c k
  else proven ~line:x.loc.line (F.Keys.find key !F.params) (to64 c k) (as_int_k c k)

(* The arguments of a function of the program's, each for its parameter [targets] *)
let rec given_args fx targets xs = match targets, xs with
  | Some k :: ks, x :: xs when Semantic.Field_ranges.(Keys.mem k !params) -> (machine_arg fx k x, KRaw) :: given_args fx ks xs
  | _ :: ks, (x, ck) :: xs -> int_value fx.place x ck :: given_args fx ks xs
  | [], xs -> List.map (fun (x, ck) -> int_value fx.place x ck) xs
  | _, [] -> []

(* ... each lowered by [lower] *)
let seq_by ?(copies = false) lower fx (items : (expr * string * bool) list) : C.stmt list * (C.expr * ik) list =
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

(* A call by position whose last argument alone is spread, looked up by its name: "callmethod:name*" of the object and its arguments *)
let spread_call spec args =
  let name = if String.starts_with ~prefix:"callmethod:" spec && String.ends_with ~suffix:"/*" spec then String.sub spec 0 (String.length spec - 2) else "" in
  match args with
  | [ o; { e = Call (Builtin { bk = Dyn list; _ }, (_ :: _ as xs), _); _ }; { e = Call (Builtin { bk = Dyn "builtin:kwargs*"; _ }, [], _); _ } ]
    when name <> "" && list = "builtin:list*" ^ String.make (List.length xs - 1) '0' ^ "1" -> Some (name ^ "*", o :: xs)
  | _ -> None

let unboxed (x : expr) = match x.e with Call (_, [ y ], _) -> y | _ -> x

let lwide_constant (b : expr) = C.Id (int_literal (Option.get (constant64 b)))

(* An operation that may raise (Effects.arith_tested), as lowered plainly ([c], an operator or
   a runtime function of two values): the runtime function that takes the result's place as its
   last argument and says whether it failed (COMPILER.md "Exceptions", question 1, "The
   forms"), into a temporary, tested at once (SNK_REQUIRE). *)
let tested_arith fx sx (e : expr) ((pre, c, k) : C.stmt list * C.expr * ik) =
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

(* An expression inside another: the statements that must run first, its C++ and its int kind.
   Whether there are statements is Semantic.Cpp_shape.needs_pre, which the restrictions read:
   the two must agree. *)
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
      Semantic.Types.const_value x = None
    | Arith ((Syntax.Ast.Div | Syntax.Ast.FloorDiv | Syntax.Ast.Mod), _, b) -> (
      (* a division by a constant other than zero cannot fail *)
      match (b.e, Semantic.Types.const_value b) with
      | Float (f, _), _ -> f = 0.0
      | _, Some v -> v = 0L
      | _ -> true)
    | Arith (Syntax.Ast.Pow, a, b) ->
      (* only zero to a negative power fails *)
      let rec const (x : expr) = match (x.e, Semantic.Types.const_value x) with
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
  | Call (Builtin { bk = WrapFixed k; _ }, [ x ], _) when Semantic.Types.const_value x <> None ->
    (* a constant: wrapped here, its value as written in the width (u64(-1) is 2**64 - 1) *)
    let v = Option.get (Semantic.Types.const_value x) in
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
    when e.ty = TInt && a.ty = TInt && Semantic.Types.const_value e = None && machine64 fx.place e && machine64 fx.place a ->
    let pre, x, k = lexpr_k fx sx a in
    (pre, proven ~line:e.loc.line (Semantic.Ranges.of_expr (Lazy.force fx.place.ranges) e) (C.Call (C.Id "snakehead::abs64", [ to64 x k ]))
            (C.Call (C.Id "snakehead::abs_int", [ as_int_k x k ])), KRaw)
  | Call (callee, args, order) -> lcall_k fx sx ~top:false e callee args order
  | Arith (op, a, b) when fixed_int_ty e.ty ->
    (* wraps modulo the width (Check_operators.fixed_binop) *)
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
      match Semantic.Types.const_value e with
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
          let small = match Semantic.Types.const_value b with Some v -> small_int v | None -> false in
          let call f = C.Call (C.Id ("snakehead::" ^ f), [ ia; to64 ib ikb ]) in
          if op = FloorDiv then (pre, C.Call (C.Id "snakehead::Int", [ call "floordiv64" ]), KInt)
          else (pre, C.Call (C.Id (if small then "snakehead::small" else "snakehead::Int"), [ call "mod64" ]), KInt)
        | Syntax.Ast.FloorDiv ->
          (* Int operands: raw ones would pick the double overload *)
          (pre, C.Call (C.Id "snakehead::floordiv", [ as_int ia ika; as_int ib ikb ]), KInt)
        | Syntax.Ast.Pow when Semantic.Types.const_value b <> None ->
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
  | Neg _ when e.ty = TInt && Semantic.Types.const_value e <> None && not (Semantic.Types.const_exact e) ->
    let v = Option.get (Semantic.Types.const_value e) in   (* -(-2**63): wraps to itself *)
    ([], C.Id (int_literal v), if small_int v then KLit else KRaw)
  | Neg a ->
    let pre, x, k = lexpr_k fx sx a in
    let x, k = if Semantic.Types.const_value e <> None then unconst (x, k) else (x, k) in
    (* a std::int64_t that is not a constant (a range counter, a host function's result): negated
       as a snakehead::Int, which wraps, not as a C++ integer, whose overflow is undefined *)
    if e.ty = TInt && Semantic.Types.const_value a = None && machine64 fx.place e && machine64 fx.place a then
      (pre, proven ~line:e.loc.line (Semantic.Ranges.of_expr (Lazy.force fx.place.ranges) e) (C.Un ("-", to64 x k)) (C.Un ("-", as_int_k x k)), KRaw)
    else if e.ty = TInt && k = KRaw && Semantic.Types.const_value a = None then (pre, C.Un ("-", C.Call (C.Id "snakehead::Int", [ x ])), KInt)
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

and lexpr fx sx ?text (e : expr) : C.stmt list * C.expr =
  let pre, c, _ = lexpr_k fx sx ?text e in
  (pre, c)

(* Operands in Python's order: those whose evaluation could be reordered
   against another become named temporaries (specification 7.5). *)
and seq_k ?copies fx sx items = seq_by ?copies (fun ~text x -> lexpr_k fx sx ~text x) fx items

and seq ?copies fx sx items : C.stmt list * C.expr list =
  let pre, xs = seq_k ?copies fx sx items in
  (pre, List.map fst xs)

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

and lcall_k fx sx ~top (e : expr) callee args order : C.stmt list * C.expr * ik =
  only_looked_for callee args;
  match callee with
  | Builtin { bk = DictLit | SetLit; _ } when Semantic.Cpp_shape.is_table e -> ([], table fx sx e, KNone)
  | Builtin { bk = EnumOf _ | EnumNamed _ | StoreFixed _ | WrapFixed _; _ } -> lexpr_k fx sx e   (* checked where they are *)
  (* (not where it is tested, as Cpp_shape.needs_pre has it: a loop's body lowered again for bounds past 64 bits has a counter of any size) *)
  | Builtin { info = { bcall = CFunc "snakehead::int_text"; _ }; _ }
    when machine64 fx.place (List.hd args) && Semantic.Effects.call_raises e = [] -> lexpr_k fx sx (List.hd args)
  (* o.name of an Any, whose value has a type (Check_attributes.read_by_name) *)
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
      host_make c (match c.chost with Some q -> q | None -> cls_cpp c) (host_args (Semantic.Decl.ctor_params c) args kargs)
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
    | Ctor (c, _) -> List.map (fun p -> p.pname) (Semantic.Decl.ctor_params c)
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

(* ... a constant's, as the machine integer its declaration holds *)
let lexpr_const fx sx (e : expr) : C.stmt list * C.expr =
  let pre, c, k = lexpr_k fx sx e in
  (pre, fst (unconst (c, k)))

(* ... whose value goes where the program holds an int of any size: a result, a local, a store *)
let lexpr_int fx sx (e : expr) : C.stmt list * C.expr =
  let pre, c, k = lexpr_k fx sx e in
  (pre, fst (int_value fx.place e (c, k)))

(* A call: its arguments in Python's order (lcall_args), the C++ call of the callee, then
   the check of a call that can raise (checked_call). *)
let lcall fx sx ~top (e : expr) callee args order : C.stmt list * C.expr =
  let e, callee, args, order = match number_operation e with
    | Some ({ e = Call (c, a, o); _ } as x) -> (x, c, a, o)
    | _ -> (e, callee, args, order) in
  let pre, c, k = lcall_k fx sx ~top e callee args order in
  (pre, if Semantic.Field_ranges.result callee <> None && not top then fst (int_value fx.place e (c, k)) else c)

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
