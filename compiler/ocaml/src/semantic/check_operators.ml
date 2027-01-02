(* SPDX-License-Identifier: MIT *)
(* Checking operators: + and the like, `and`, `or`, `not`, `x if c else y`, conditions, and fixed-width numbers. *)

open Hir
open Context
open Types
open Narrow
open Builtins
open Check_base
open Check_tools
open Check_names
open Check_comprehensions
open Check_inferred
open Check_dunders
open Check_text
module A = H1.Tree
module W = H1.Walk

(* Whether `a op b` may be a call of the right operand's __rop__: its class has one and is not the
   left's (CPython asks two objects of one class for __op__ alone). A str's % formats any object. *)
let has_reflected (a : expr) (b : expr) op =
  (match Dunders.reflected op with Some n -> Dunders.find b.ty n <> None | None -> false)
  && (not (equal_ty a.ty b.ty)) && a.ty <> TAny && not ((a.ty = TStr || a.ty = TBytes) && op = A.Mod)

(* In dynamic code, whether `a op b` is a call of a's method and nothing else: its class is one of the program's with the method,
   none of the methods an object of it may have says NotImplemented, and no class that b may be of has the reflected one *)
let calls_own_operator op (a : expr) (b : expr) =
  let names = match Dunders.binop op, Dunders.reflected op with Some n, Some r -> Some (n, r) | _ -> None in
  let rec below (k : cls) = k :: List.concat_map below k.subclasses in
  let declines (m : meth) =
    let found = ref false in
    let rec expr (e : A.expr) = (match e.desc with A.Name ("NotImplemented", _) -> found := true | _ -> ()); List.iter expr (W.children e) in
    let rec stmt (s : A.stmt) = List.iter expr (W.own_exprs s); List.iter (List.iter stmt) (W.blocks s) in
    List.iter stmt m.mast.body; !found in
  match a.ty, names with
  | TClass c, Some (n, r) when dynamic_now () && dyn_object a && c.ckind = CKPlain && not c.value && c.chost = None && c.tparams = [] && c.targs = []
                               && Hashtbl.mem dynamic_mods c.cmod && not (Dynamic.is_stored n || Dynamic.is_stored r) ->
    let plain (k : cls) = k.chost = None && k.ckind = CKPlain in
    let ks = below c in
    (match find_method c n with
     | Some m ->
       List.for_all plain ks
       && List.for_all (fun (k : cls) -> List.for_all (fun (x : meth) -> x.mname <> n || not (declines x)) k.methods) (m.mcls :: ks) && not (declines m)
       && not (implicit_meth m) && method_overloads c m = None && not (is_class_level m)
       (* (an Any may be the NotImplemented of a function that it calls) *)
       && not (mentions_any m.msig.ret)
       && (match m.msig.params with
           | [ { pkind = Positional; pty; _ } ] -> equal_ty pty b.ty || assignable ~target:pty b.ty || pty = TAny
           | _ -> false)
       && (match b.ty with
           | TInt | TFloat | TStr -> true
           | t when num_union t -> true
           | TClass d -> d.chost = None && List.for_all (fun (k : cls) -> plain k && find_method k r = None) (below d)
           | _ -> false)
     | None -> false)
  | _ -> false

(* An integer of a fixed width (i8 ... u64) read where an operator takes it: its kind. *)
let fixed_int_of (x : expr) =
  match (unwiden x).ty with TFixed k when not (fixed_is_float k) -> Some k | _ -> None

(* a op b with an i8 ... u64 operand: the result keeps the type and wraps
   modulo the width, as C's unsigned arithmetic does, and nothing overflows. The other operand
   is the same type or an int, converted (an int on either side, as CPython's reflected
   operators give it); a << n and a >> n take the type of a, the count an int (int << u8 is an
   int). / and ** give what the int they read as gives, a float operand a float. Two widths
   do not mix. *)
let fixed_binop loc op (a : expr) (b : expr) =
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

(* No method takes `a op b` of a host's class: the operands, as mypy names them, and what the methods
   CPython would ask take (two objects of one class: __op__ alone) *)
let host_operands_error : 'a. A.loc -> A.binop -> ty -> ty -> 'a = fun loc op a b ->
  let method_ t name other = match (t, Option.bind name (Dunders.find t)) with
    | TClass c, Some { msig = { params = [ p ]; _ }; mname; _ } -> [ Printf.sprintf "%s.%s takes %s" c.cname mname (ty_name p.pty) ]
    | TClass c, _ when c.chost <> None -> [ Printf.sprintf "%s has no %s" c.cname (Option.value name ~default:other) ]
    | _ -> [] in
  error loc "unsupported operand types %s and %s for %s: %s" (ty_name a) (ty_name b) (Dunders.op_text op)
    (String.concat ", " (method_ a (Dunders.binop op) "operator" @ (if equal_ty a b then [] else method_ b (Dunders.reflected op) "operator")))

(* a op b of dynamic code where one is an int | float and the other a number: with a float it is a float, / gives one
   too, and the others what the two are when it runs. None where the result has another type (a power, whose exponent
   may be negative) *)
let number_binop loc op (a : expr) (b : expr) =
  let union = TUnion [ TFloat; TInt ] in
  let maybe = not (number a.ty && number b.ty) in   (* one of them may be None: the operation is dynamic code's, whose error says so *)
  let as_float (e : expr) = if num_union e.ty then known_as TFloat (for_dynamic (fun () -> to_any e.loc e)) else to_float e in
  match op with
  | (A.Add | A.Sub | A.Mult | A.Mod | A.FloorDiv) when maybe && (a.ty = TFloat || b.ty = TFloat) -> Some (known_as TFloat (dyn (dyn_binop op) TAny loc [ a; b ]))
  | (A.Add | A.Sub | A.Mult | A.Mod | A.FloorDiv | A.Div) when not maybe && (a.ty = TFloat || b.ty = TFloat) -> Some (mk (Arith (op, as_float a, as_float b)) TFloat loc)
  | A.Div -> Some (known_as TFloat (dyn_number (dyn_binop op) TAny loc [ a; b ]))
  | A.Add | A.Sub | A.Mult | A.Mod | A.FloorDiv -> Some (known_as union (dyn_number (dyn_binop op) TAny loc [ a; b ]))
  | A.Pow when (match b.e with Int n -> n >= 0L | _ -> false) -> Some (known_as union (dyn_number (dyn_binop op) TAny loc [ a; b ]))
  | _ -> None

(* An operand of an operator with a tuple[T, ...] (+, ==, <): a tuple[T, ...] itself, or a fixed tuple
   whose items are all Ts, converted (a tuple of another item type is rejected, as the operator's
   result type would be a tuple of a union) *)
let tuple_of_operand loc target (x : expr) =
  match (target, x.ty) with
  | TTupleOf _, TTupleOf _ when equal_ty target x.ty -> x
  | TTupleOf t, TTuple us when List.for_all (equal_ty t) us -> expect_ty loc ~target x
  | _ -> error loc "unsupported operand types %s and %s: a tuple[T, ...] combines with a tuple of Ts here" (ty_name target) (ty_name x.ty)

(* What `isinstance(v, int)` left of an Any, as an operand of arithmetic or a comparison: True is 1 there, in code whose hints say nothing
   (elsewhere the value would lose its type, which is refused as it is read) *)
let counted (x : expr) =
  match x.e, x.ty with
  | Call (Builtin { bk = AnyGet TInt; _ }, [ ({ e = Local _; _ } as y) ], _), TInt when !Syntax.Plain_hints.on && dynamic_now () ->
    mk (IfExp (call_builtin (AnyIs TBool) TBool x.loc [ y ], bool_int (call_builtin (AnyGet TBool) TBool x.loc [ y ]), x)) TInt x.loc
  | _ -> x

(* [k] of the operands [a] and [b] of dynamic code, one or both a `T | None`: Ts by then, None raising [left], [right]
   or [both] once both operands are evaluated, as CPython does. Of the built-in types alone: a class's own method may
   take the None, so that such operands stay as they are. *)
let none_checked fs loc ~texts (a : expr) (b : expr) k =
  let na = may_be_none a and nb = may_be_none b in
  let own t = Option.value (but_none t) ~default:t in
  let rec builtin t = match own t with
    | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TList _ | TDict _ | TSet _ | TFrozenSet _ | TTuple _ | TTupleOf _ -> true
    | TLiteral (t, _) -> builtin t
    | _ -> false in
  let class_ t = match own t with TClass _ -> true | _ -> false in
  if not ((na || nb) && builtin b.ty && (builtin a.ty || (class_ a.ty && not nb))) then k a b
  else begin
    let left, right, both = texts (type_word (own a.ty)) (type_word (own b.ty)) in
    let left x = settle (Raises left) x and right x = settle (Raises right) x in
    (* evaluated again, or not at all, it changes nothing and raises nothing *)
    let quiet (x : expr) = match x.e with
      | Local _ | Self | Int _ | Float _ | Str _ | Bytes _ | Bool _ | Const _ | EnumMember _ -> true
      | _ -> false in
    if not na then k a (right b)
    else if not nb && quiet b then k (left a) b
    else
      bind_first ~always:true fs "none_left" loc a (fun a ->
          bind_first ~always:true fs "none_right" loc b (fun b ->
              if not nb then k (left a) b
              else
                let twice = mk (IfExp (mk (IsNone ({ b with ty = b.ty }, true)) TBool loc, settle (Raises both) { a with ty = a.ty }, left a)) (own a.ty) loc in
                k twice (right b)))
  end

(* CPython's text for `a op b` ([aug]: `a op= b`) of types [wa] and [wb], where a is None, b is, or both are *)
let none_texts ~aug op wa wb =
    let sign = match op with
      | A.Add -> "+" | A.Sub -> "-" | A.Mult -> "*" | A.Div -> "/" | A.FloorDiv -> "//" | A.Mod -> "%" | A.Pow -> if aug then "**" else "** or pow()"
      | A.LShift -> "<<" | A.RShift -> ">>" | A.BitAnd -> "&" | A.BitOr -> "|" | A.BitXor -> "^" | A.MatMult -> "@" in
    let sign = if aug then sign ^ "=" else sign in
    let unsupported = Printf.sprintf "unsupported operand type(s) for %s: '%s' and '%s'" sign in
    let left = if op = A.Mult && List.mem wb [ "str"; "list"; "tuple"; "bytes" ] then "can't multiply sequence by non-int of type 'NoneType'"
      else unsupported "NoneType" wb in
    let right = match op, wa with
      | A.Add, ("str" | "list" | "tuple") -> Printf.sprintf "can only concatenate %s (not \"NoneType\") to %s" wa wa
      | A.Add, ("bytes" | "bytearray") -> "can't concat NoneType to " ^ wa
      | A.Mult, ("str" | "list" | "tuple" | "bytes") -> "can't multiply sequence by non-int of type 'NoneType'"
      | _ -> unsupported wa "NoneType" in
    (left, right, unsupported "NoneType" "NoneType")

(* The operands of a binary operator where they are of a type `T | Any` (Hir.TMaybe): Ts, None
   raising CPython's TypeError *)
let none_operands op (a : expr) (b : expr) =
  if not (maybe_none a || maybe_none b) || (op = A.Mod && a.ty = TStr && not (maybe_none a)) then (a, b)
  else
    let word (x : expr) = match x.e with Widen { ty = TMaybe t; _ } -> type_word t | _ -> type_word x.ty in
    let left, right, _ = none_texts ~aug:false op (word a) (word b) in
    (settle (Raises left) a, settle (Raises right) b)

(* `a op b` where b's class [cb] has __rop__: the method CPython and mypy choose. a's __op__ where
   it has one that takes b, else b's __rop__ of a; a is evaluated first in both. (A class derived
   from a's with a __rop__ of its own goes first in CPython: check_reflected_first refuses it.) *)
let rec reflected_binop fs loc op (a : expr) (b : expr) (cb : cls) =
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
        (* (a standard module's class: CPython's declines what the types of this one do not take) *)
        if not (Stdmods.is_std_module k.cmod) then
        error loc "CPython calls %s.%s first, which does not take this %s nor return NotImplemented: return NotImplemented there for other types" k.cname n (ty_name b.ty) in
      (match own with Some m when not (Dunders.declines_type b.ty m) -> refuse m.mcls | _ -> ());
      (match a.ty with
       | TClass c when script ->
         Closed_world.check (Printf.sprintf "%s:%s:%s" n c.cmod (ty_name a.ty)) (fun () ->
             List.iter (fun (k, m) -> if not (Dunders.declines_type b.ty m) then refuse k) (Dunders.own_below c n))
       | _ -> ());
      r)

and check_binop ?(direct = false) ?(aug = false) fs loc op (a : expr) (b : expr) =
  let a, b = match op with A.BitAnd | A.BitOr | A.BitXor -> (a, b) | _ -> (counted a, counted b) in
  if (not aug) && calls_own_operator op a b then
    let c = match a.ty with TClass c -> c | _ -> assert false in
    dunder_of fs loc a c (Option.get (Dunders.binop op)) [ (b.loc, b) ] ~order:[ 0; 1 ]
  else
  let a, b = none_operands op a b in
  (* (str % None is its text; a list's += takes any iterable) *)
  if (op = A.Mod && (a.ty = TStr || a.ty = TBytes)) || (aug && not (may_be_none a) && match a.ty with TList _ | TByteArray -> true | _ -> false) then check_operands ~direct fs loc op a b
  else none_checked fs loc ~texts:(none_texts ~aug op) a b (check_operands ~direct fs loc op)

and check_operands ~direct fs loc op (a : expr) (b : expr) =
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
    | A.Pow when b.ty = TFloat && not (Hashtbl.mem Syntax.Complex_forms.real_powers (!Syntax.Diag.file, Syntax.Complex_forms.place loc))
                 && (match Builtins.const_float a with Some x -> x < 0.0 | None -> true)
                 && known_when_run ~hinted:(Builtins.const_float (to_float a) = None && hinted_number a && hinted_number b) loc "whether ** of floats gives a float or a complex number" ->
      dyn (dyn_binop op) TAny loc [ a; b ]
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
        mk (Call (Method m, [ a; b ], [ 0; 1 ])) (instantiate_method fs loc m [ b.ty ]) loc
      | Some m when method_overloads c m <> None ->
        method_overload_call fs loc c m (Option.get (method_overloads c m)) [ unwiden b ] [] (fun xs _ ->
            mk (Call (Method m, [ a; List.hd xs ], [ 0; 1 ])))
      | Some m ->
        let p = List.hd m.msig.params in
        let b = expect_ty loc ~target:(member_ty c p.pty) b in
        mk (Call (Method m, [ a; b ], [ 0; 1 ])) (member_ty c m.msig.ret) loc))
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
    | Str s when not (dyn_boxable [ a; b ]) -> percent_format fs loc s b
    | _ when dyn_boxable [ a; b ] -> dyn "mod" TAny loc [ a; b ]   (* dynamic code: formatted when it runs *)
    | _ -> error loc "%% formatting needs a literal format string here")
  (* a container whose type its first use settles (`seen | {n}` of an empty seen): the other's *)
  | (TSet x, TSet y | TDict (x, _), TDict (y, _) | TList x, TList y) when !Implicit.active && op = (match a.ty with TList _ -> A.Add | _ -> A.BitOr) && Implicit.mentions_placeholder x <> Implicit.mentions_placeholder y ->
    if Implicit.mentions_placeholder x then mk (Arith (op, a, b)) (expect_ty loc ~target:a.ty b).ty loc
    else mk (Arith (op, a, b)) (expect_ty loc ~target:b.ty a).ty loc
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
  | _ when dynamic_now () && not (number a.ty && number b.ty) && number_or_none a.ty && number_or_none b.ty && number_binop loc op a b <> None ->
    Option.get (number_binop loc op a b)
  | _ when dynamic_now () && (num_union a.ty || num_union b.ty) && number a.ty && number b.ty && number_binop loc op a b <> None ->
    Option.get (number_binop loc op a b)
  | (TUnion _, _ | _, TUnion _)
    when not (dynamic_now ()) && List.for_all (fun t -> match t with TUnion us -> List.for_all (fun u -> u = TInt || u = TFloat || u = TBool) us | TInt | TFloat | TBool -> true | _ -> false) [ a.ty; b.ty ] ->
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

(* [out] = type(v).__name__ of the local [v], of type [t]: of a union, by the member it holds *)
let member_type_name fs loc ~refuse (v : var) (t : ty) out : stmt list =
  let kept = fs.narrowed in
  let set value = check_stmt fs (a_assign out value loc) in
  let str s = set (A.mk (A.Constant (A.Str s)) loc) in
  let name () = set (A.mk (A.Attribute (a_call (own_builtin fs "type") [ a_name v.vname loc ] loc, "__name__")) loc) in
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
let union_type_name fs loc (x : expr) =
  let v, hold = hold_hidden fs loc "typed" x.loc x in
  let out = Hidden.part "type_name" x.loc in
  Hashtbl.replace fs.local_names out ();
  let named = member_type_name fs loc v v.vty out ~refuse:(fun t -> error loc "type() of a %s, a member of %s, is not supported yet" (ty_name t) (ty_name x.ty)) in
  mk (Comp (hold :: named, Option.get (lookup_local fs out))) TStr loc

(* `return NotImplemented` in the method [m] of an operator or of < <= > >=: no other method is left
   to ask (reflected_binop refuses an operation where one is; of an order, the other operand's
   mirrored method is taken to decline too), so CPython's TypeError, which names the classes of the
   operands *)
let operator_declined fs loc (m : meth) (before, reflected) =
  let other = match m.msig.params with [ p ] -> p.pvar | _ -> error loc "%s returns NotImplemented and does not take one operand" m.mname in
  let kept = fs.narrowed in
  let hidden k = Hidden.part (Printf.sprintf "operand_%d" k) loc in
  let set n v = a_assign n v loc in
  let str s = A.mk (A.Constant (A.Str s)) loc in
  let name_of (x : string) =
    A.mk (A.Attribute (a_call (own_builtin fs "type") [ a_name x loc ] loc, "__name__")) loc in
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

(* [x], what [e] gives beside [other], the other operand: a display beside an Any of dynamic code is one too, as it is
   made *)
let beside_any fs (other : expr) (e : A.expr) (x : expr) =
  match e.desc with
  | (A.List _ | A.Tuple _ | A.Set _ | A.Dict _ | A.Comp ((`List | `Set | `Dict), _, _)) when mixed_now () && other.ty = TAny && x.ty <> TAny -> as_bound (check_any fs e)
  | _ -> x

(* a list display, or a choice between two *)
let rec list_display (e : A.expr) =
  match e.desc with
  | A.List _ -> true
  | A.IfExp (_, a, b) -> list_display a && list_display b
  | _ -> false

(* ... or one repeated, [None] * n *)
let rec repeated_display (e : A.expr) =
  match e.desc with
  | A.BinOp (a, A.Mult, b) -> repeated_display a || repeated_display b
  | _ -> list_display e

(* a op b: Flag values combine; other operands as check_binop has them *)
let check_binop_expr fs ?expected loc (a : A.expr) op (b : A.expr) =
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
  (* ([0] * n where a list[int] is expected: dynamic code's display is else one of Anys; [None] * n where a list[T | None] or a list[Any]
     is, or a union of one such list and others) *)
  let wanted = match expected with
    | Some (TOptional (TList _ as l)) -> Some l
    | Some (TUnion ts) when op = A.Mult -> (match List.filter (function TList _ -> true | _ -> false) ts with [ l ] -> Some l | _ -> expected)
    | _ -> expected in
  (* ([v] + [f() for f in fs] likewise: each makes a list, and none of them is another name's) *)
  let rec makes_list (e : A.expr) = match e.desc with
    | A.Comp (`List, _, _) -> true
    | A.BinOp (a, A.Add, b) -> makes_list a && makes_list b
    | _ -> list_display e in
  let both_made = op = A.Add && dynamic_now () && makes_list a && makes_list b in
  let held e = match wanted with Some (TList t) when both_made && t <> TAny -> wanted | Some (TList t) when op = A.Mult && repeated_display e && (if t = TAny then not (dynamic_now ()) else dynamic_now () || takes_none t) -> wanted | _ -> None in
  let y = check_expr fs ?expected:(held b) b in
  let x = check_expr fs ?expected:(held a) a in
  let y = beside_any fs x b y in
  let x = beside_any fs y a x in
  let flag = match (x.ty, y.ty) with TEnum en, _ | _, TEnum en -> is_flag en | _ -> false in
  match op with
  | A.BitOr | A.BitAnd | A.BitXor when flag -> flag_binop loc op x y
  | _ -> check_binop fs loc op (enum_as_value (as_bound x)) (enum_as_value (as_bound y))

(* The type expected of a list: of a union with one list type (`list[int] | None`), that one *)
let one_list = function
  | Some (TUnion ts) as expected -> (match List.filter (function TList _ -> true | _ -> false) ts with [ l ] -> Some l | _ -> expected)
  | Some (TOptional (TList _ as l)) -> Some l
  | expected -> expected

(* The types of [ts] as isinstance() names them for a value declared a [ty], those it may be of; []: it is not tested *)
let type_is_tests fs loc ty ts =
  let name n = Some (a_name n loc) in
  let of_class n global =
    if lookup_local fs n = None && (match global_of fs n, global with Some (GClass c), GClass d -> c == d | Some (GEnum a), GEnum b -> a == b | _ -> false) then name n
    else begin
      let n = Hidden.part ("is_" ^ n) loc in
      Hashtbl.replace fs.menv.globals n global;
      name n
    end in
  let test t = match t with
    | TInt -> name "int" | TFloat -> name "float" | TBool -> name "bool" | TStr -> name "str" | TBytes -> name "bytes"
    | TByteArray -> name "bytearray" | TList _ -> name "list" | TDict _ -> name "dict"
    | TNone -> Some (A.mk (A.Constant A.None_) loc)
    | TClass c -> of_class c.cname (GClass c)
    | TEnum en -> of_class en.ename (GEnum en)
    | _ -> None in
  let related (c : cls) (d : cls) = subclass (generic_of c) (generic_of d) || subclass (generic_of d) (generic_of c) in
  let plain (c : cls) = not (is_protocol c || is_typeddict c || c.value) in
  let may_be t m = match t, m with
    | TList _, TList _ | TDict _, TDict _ -> true
    | TClass c, TClass d -> related c d
    | _ -> equal_ty t m in
  let built_in = function TClass _ | TEnum _ | TNone -> false | _ -> true in
  let possible = match ty with
    | TAny -> if List.exists (function TEnum _ -> true | TClass _ as t -> unboxable t <> None | _ -> false) ts then [] else ts
    | TUnion ms ->
      (* (an Enum's member may be an int, a Literal is a str: isinstance() asks the union which member it has) *)
      if List.for_all (function
          | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TNone | TList _ | TDict _ | TSet _ | TFrozenSet _ | TTuple _ | TTupleOf _ -> true
          | TClass c -> (plain c || c.value) && not (c.cbuiltin && List.exists built_in ts)
          | TEnum _ -> not (List.exists built_in ts)
          | _ -> false) ms
      then List.filter (fun t -> List.exists (may_be t) ms) ts else []
    | TClass c when plain c -> List.filter (function TClass d -> related c d | _ -> false) ts
    | TOptional (TClass c) when plain c -> List.filter (function TClass d -> related c d | TNone -> true | _ -> false) ts
    | _ -> [] in
  let names = List.map (fun t -> if built_in t && not (match test t with Some { A.desc = A.Name (n, _); _ } -> builtin_name fs n | _ -> false) then None else test t) possible in
  if List.exists Option.is_none names then [] else List.filter_map Fun.id names

(* The condition [e], checked to [x]: where it is a call of a function whose result is a TypeIs[T], with a name or a path of names
   as the first argument, that one is a T where it holds and none where it does not. The function is not believed alone, since
   what it says is how the value is read: where its body is that very test, the test stands for the call; otherwise the test
   follows, and where the two differ, a TypeError. Dynamic code is told only by a body that is the test: nothing is tested there. *)
let told fs (e : A.expr) (x : expr) : expr =
  let rec place (a : A.expr) = match a.desc with A.Name _ -> true | A.Attribute (o, _) -> place o | _ -> false in
  if Hashtbl.length Decl.type_is = 0 || x.ty <> TBool then x else
  (* (a marked module is told where its program compiles as typed code alone: Types.as_typed) *)
  let dynamic () = dynamic_now () || ((!typed_only || Hashtbl.mem marked_mods !cur_mod) && not (as_typed ())) in
  match e.desc, x.e with
  | A.Call (callee, a :: rest, kws), Call ((Func _ | Method _) as f, _, _) when place a ->
    let key, name, of_object = match f with
      | Func f -> ((f.fmod, f.name, f.floc_), f.name, true)
      | Method m ->
        let class_named = match callee.desc with
          | A.Attribute ({ desc = A.Name (n, _); _ }, _) -> lookup_local fs n = None && (match global_of fs n with Some (GClass _) -> true | _ -> false)
          | _ -> false in
        ((m.mcls.cmod, m.mname, m.mloc), m.mcls.cname ^ "." ^ m.mname, is_static_method m || is_class_method m || not class_named)
      | _ -> assert false in
    (match Hashtbl.find_opt Decl.type_is key with
     | Some (ts, bare) when of_object && (bare || not (dynamic ())) && builtin_name fs "isinstance"
                             && lookup_local fs "TypeError" = None && (match global_of fs "TypeError" with Some (GClass c) -> c == Exceptions.find "TypeError" | _ -> false) ->
       let v = check_expr fs a in
       (match type_is_tests fs e.loc (whole v).ty ts with
        | [] -> x
        | names ->
          let test = check_expr fs (A.mk (A.Call (a_name "isinstance" e.loc, [ a; (match names with [ n ] -> n | ns -> A.mk (A.Tuple ns) e.loc) ], [])) e.loc) in
          let tested () = Narrow.told_of := whole v :: !Narrow.told_of in
          if (match narrowings_of fs test with [], [] -> true | _ -> false) then x
          else if bare && rest = [] && kws = [] then (tested (); test)
          else if dynamic () then x
          else begin
            tested ();
            let loc = e.loc in
            let hidden n (value : expr) =
              let v = new_var (Hidden.part n loc) TBool in
              Hashtbl.replace fs.vars v.vname v;
              (mk (Local v) TBool loc, mk_stmt (Assign (v, value)) loc, v) in
            let said, call, _ = hidden "said" x and is, asked, answer = hidden "is" test in
            let t = match ts with [ t ] -> t | ts -> TUnion ts in
            let wrong gave =
              mk_stmt (Raise (Some (check_expr fs (A.mk (A.Call (a_name "TypeError" loc, [ A.mk (A.Constant (A.Str (Printf.sprintf "%s() gave %s TypeIs[%s]" name gave (ty_name t)))) loc ], [])) loc)), None)) loc in
            let c = mk (Comp ([ call; asked;
                                mk_stmt (If (mk (And [ said; mk (Not is) TBool loc ]) TBool loc, [ wrong "True for a value that is not of its" ], [])) loc;
                                mk_stmt (If (mk (And [ is; mk (Not said) TBool loc ]) TBool loc, [ wrong "False for a value of its" ], [])) loc ],
                              answer)) TBool loc in
            Narrow.told_by := (c, test) :: !Narrow.told_by;
            c
          end)
     | _ -> x)
  | _ -> x

(* A condition: any value Python takes as true or false. *)
let rec check_cond fs (e : A.expr) : expr = Crossing.ask fs (Cond e) Crossing.an_expr (fun () -> check_cond_ fs e)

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
    let x = told fs e (as_bound (check_any fs e)) in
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
    | t when num_union t && dynamic_now () -> dyn_number "truth" TBool e.loc [ x ]
    | TUnion _ when operand_union x -> dyn "truth" TBool e.loc [ to_any e.loc x ]
    | TUnion _ as t ->
      error e.loc "a union (%s) as a condition is not supported yet: test isinstance() or `is None` first" (ty_name t)
    | TAny when dynamic_now () -> dyn "truth" TBool e.loc [ x ]
    | TAny -> any_use e.loc "using it as a condition (or test `x is not None`)"
    | _ when dyn_boxable [ x ] -> dyn "truth" TBool e.loc [ x ]
    | t -> error e.loc "a %s as a condition is not supported yet" (ty_name t))

(* -a, +a, not a, ~a *)
let check_unary fs loc op (a : A.expr) =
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
      let a = counted a in
      let e = mk (Neg a) TInt loc in
      warn_wrapped e [ a ];   (* -(-2**63) wraps *)
      e
    | TFloat -> mk (Neg a) a.ty loc
    | TBool -> mk (Neg (bool_int a)) TInt loc   (* -True is the int -1 *)
    | t when num_union t && dynamic_now () -> known_as t (dyn_number "neg" TAny loc [ a ])
    | TVar n when (match bound_of n with Some (TConstraints cs) -> List.for_all (fun c -> c = TInt || c = TFloat) cs | _ -> false) ->
      mk (Neg a) a.ty loc   (* a constrained type parameter of int and float *)
    | _ -> error loc "unary - on %s is not supported" (ty_name a.ty))
  | A.UAdd ->
    let a = enum_as_value (as_bound (settle (Raises "bad operand type for unary +: 'NoneType'") (check_any fs a))) in
    if dyn_any [ a ] || dyn_object a then dyn "pos" TAny loc [ a ] else
    if fixed_int_of a <> None then unwiden a   (* +x keeps the type *)
    else if a.ty = TFloat || (num_union a.ty && dynamic_now ()) then a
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

(* The type of two values one of which is of a type `T | Any` (Hir.TMaybe), the other of that
   type, of T or None: that type *)
let maybe_joined (a : expr) (b : expr) =
  let one (x : expr) (y : expr) = match x.e with
    | Widen { ty = TMaybe t as m; _ } when equal_ty t y.ty || y.ty = TNone || equal_ty (or_none t) y.ty -> Some m
    | _ -> None in
  match one a b with Some m -> Some m | None -> one b a

(* b if t else o *)
let check_ifexp fs ?expected loc (t : A.expr) (b : A.expr) (o : A.expr) =
  let t = check_cond fs t in
  (* each branch sees what the condition narrows, as an if statement's do:
     `x.n if x is not None else 0` *)
  let then_n, else_n = narrowings fs t in
  let saved = fs.narrowed in
  let branch narrowed ?expected x = fs.narrowed <- narrowed @ saved; drop_rebound fs [ x ]; check_expr fs ?expected x in
  (* `[n] if n else []`: an empty literal takes the other branch's type, as mypy gives it *)
  let empty (x : A.expr) = match x.desc with
    | A.List [] | A.Dict ([], []) -> true
    | A.Call ({ desc = A.Name (("set" | "dict"), _); _ }, [], []) -> true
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
  | Some (TClass p as e) when is_protocol p && not (equal_ty b.ty o.ty) ->
    (* `A() if c else B()` where a Protocol is expected: each a value of it *)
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
  | _ when not (equal_ty b.ty o.ty) && (match protocol_of b.ty, protocol_of o.ty with Some p, Some q -> p == q | _ -> false) ->
    (* two parameters of one Protocol, each an object of a class of its own: a value of the Protocol *)
    let p = TClass (Option.get (protocol_of b.ty)) in
    mk (IfExp (t, expect_ty b.loc ~target:p b, expect_ty o.loc ~target:p o)) p loc
  | _ when joined_classes b.ty o.ty <> None ->
    (* `Circle() if c else Square()`: the nearest base of both, as mypy joins them *)
    let u = Option.get (joined_classes b.ty o.ty) in
    mk (IfExp (t, expect_ty b.loc ~target:u b, expect_ty o.loc ~target:u o)) u loc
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

(* `a or b` and `a and b` as a value, where [a] is no bool: a if its truth decides, else b, as the
   conditional expression that says so (whose types join as its branches'); an [a] that is more than
   a read is held first *)
let operand_value fs ?expected loc op (a : A.expr) (x : expr) (b : A.expr) =
  let choice (a : A.expr) =
    let may_be_none = match x.ty with TOptional _ -> true | TUnion ts -> List.mem TNone ts | _ -> false in
    let test = if may_be_none then a_and [ a_cmp a A.IsNot (A.mk (A.Constant A.None_) a.loc) a.loc; a ] a.loc else a in
    let a, b = if op = A.Or then (a, b) else (b, a) in
    check_ifexp fs ?expected loc test a b in
  (* what nothing else may assign between the reads: a constant, or a local no other function and
     no thread has *)
  let rec settled (y : expr) = match y.e with
    | Local v -> own_local fs v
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

(* -2147483648 with an int of 32 bits, -2**63 written out with 64: the most negative int, whose digits alone an
   int does not hold *)
let least_literal s = (not !Syntax.Int_mode.bigint) && Int64.of_string_opt s = None && Int64.of_string_opt ("-" ^ s) = Some Int64.min_int && not (Syntax.Int_mode.narrow ())
                      || (Syntax.Int_mode.narrow () && Int64.of_string_opt s = Some 2147483648L)

(* u32(0xFFFFFFFF), i64(10**10 written out): a literal an int of 32 bits does not hold, in a width: held as the
   width's own value *)
let wide_literal s = Syntax.Int_mode.narrow () && (match Int64.of_string_opt s with Some v -> not (Syntax.Int_mode.fits v) | None -> false)
let fixed_name_is_int n = match fixed_of_name n, wrap_of_name n with
  | Some k, _ | None, Some k -> not (fixed_is_float k)
  | None, None -> false
let fixed_literal loc n v =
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
let expect_read loc ~target (x : expr) =
  match (target, x.e) with
  | TInt, Widen { ty = TFixed k; _ } when not (fixed_is_float k) -> x
  | _ -> expect_ty loc ~target x

(* A u64 (with an int of 32 bits an i64 or a u32 too: past_int) read as an int (where ints are compared:
   expect_read), not one of a u64 container *)
let u64_as_int (x : expr) = match x.e with Widen { ty = TFixed k; _ } -> x.ty = TInt && past_int k | _ -> false

(* A value of a constrained type parameter of int and float, while a generic class's fields are
   found: an operator or builtin with it keeps a symbolic type there, and the body is
   checked once per combination. *)
let soft_number (x : expr) =
  match x.ty with
  | TVar n when !soft_ops
                && (match bound_of n with Some (TConstraints cs) -> List.for_all (fun c -> c = TInt || c = TFloat) cs | _ -> false) -> Some n
  | _ -> None

(* Whether min() and max() of [xs] in dynamic code give a value of a type known here: of two or more ints, floats or
   strs, or of a list of one of them *)
let one_order_type (xs : expr list) =
  let plain t = t = TInt || t = TFloat || t = TStr in
  match xs with
  | [ { ty = TList t; _ } ] -> plain t
  | first :: _ :: _ -> plain first.ty && List.for_all (fun (x : expr) -> equal_ty x.ty first.ty) xs
  | _ -> false

(* What bytes() and int.from_bytes() take: a tuple display or a range() of ints as their list (the runtime
   takes a list of ints) *)
let ints_source fs (e : A.expr) = match e.desc with
  | A.Comp (`Gen, _, _) -> genexp_as_list e
  | A.Tuple xs -> { e with desc = A.List xs }
  | A.Call ({ desc = A.Name ("range", _); _ }, _, []) when builtin_name fs "range" ->
    let v = A.mk (A.Name (Hidden.elt, A.Made)) e.loc in
    { e with desc = A.Comp (`List, [ v ], [ { A.target = v; iter = e; ifs = [] } ]) }
  (* (a memoryview gives its bytes, which are not its items where it is cast) *)
  | _ when Dunders.may_iterate ~builtin:(builtin_name fs) e && Bytes_check.is_view (check_expr fs e).ty -> e
  | _ -> as_list_arg fs e

(* The append of any() or all(): the first true element ends the loops with True; for all(),
   the first false one with False *)
let comp_answer fs (cs : comp_state) loc (elt : A.expr) =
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
