(* SPDX-License-Identifier: MIT *)
(* array.array (snakehead::array): its constructor, methods and operators, checked, with typeshed's
   types: array[int] for the integer typecodes, array[float] for 'f' and 'd'. The checker passes its
   own check of an expression, as to Bytes_check.

   Every operation is a function of the runtime named snakehead::array_NAME, the array its first
   argument: what it raises is told by that prefix (Effects.runtime_raises), and the VM's native is
   arr.NAME (Vmgen). *)

open Hir
open Types
open Builtin_facts
module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast
module SW = Syntax.Ast_walk
module Lower = H1.Lower

let error = Syntax.Diag.error

type chk = ?expected:ty -> A.expr -> expr

let prefix = "snakehead::array_"

(* The function array_[name] of the array [b]. [allocates]: why it is no @noalloc code, or
   [nothing] *)
let op ~allocates ?(writes = false) ?(fails = true) ?(targs = "") loc ret name (xs : expr list) =
  call_rt (runtime ~fails ~allocates ~level:(if writes then Heap else Pure) ~writes ~escape:in_container (CFunc (prefix ^ name ^ targs))) ret loc xs

let makes = Some "allocates an array"
let grows = Some "grows an array, which can allocate"

(* The element's type of a typecode, as typeshed types the constructor *)
let element loc = function
  | "b" | "B" | "h" | "H" | "i" | "I" | "l" | "L" | "q" | "Q" -> TInt
  | "f" | "d" -> TFloat
  | "u" | "w" as c -> error loc "array.array('%s'), of Unicode characters, is not supported: keep the text as a str, or its code points as array('I')" c
  | _ -> error loc "bad typecode (must be b, B, u, w, h, H, i, I, l, L, q, Q, f or d) (CPython raises ValueError)"

let typecode (x : expr) =
  let rec text (x : expr) = match x.e with
    | Str s -> Some s
    | Const { kvalue; _ } -> text kvalue
    | Widen x -> text x
    | _ -> None in
  match text x with
  | Some c -> c
  | None -> error x.loc "array.array() takes a constant typecode here, as array[int] or array[float] is told by it when compiling: write it as a literal, such as 'I'"

(* What gives an array its items: bytes as they are (a bytes or a bytearray), a list of the
   element's type, another array *)
type source = Items of expr | Raw of expr | Array of expr | Unknown of expr   (* (dynamic code's: an Any) *)

let source (chk : chk) what elt (a : A.expr) =
  let x = to_c_double (A.to_syntax a) (fun () -> into_ Hinted (fun () -> as_seq (chk ~expected:(TList elt) a))) in
  if not (dynamic_now ()) then no_any x ("passing it to " ^ what);
  match x.ty with
  | TBytes | TByteArray -> Raw x
  | t when dynamic_now () && not (match t with TArray t | TList t -> equal_ty t elt | _ -> false) -> Unknown (to_any a.loc x)
  | TArray t when equal_ty t elt -> Array x
  | TList t when equal_ty t elt -> Items x
  | _ -> error a.loc "%s takes an iterable of %s, not %s" what (ty_name elt) (ty_name x.ty)

(* array(typecode[, initializer]) *)
let construct (chk : chk) loc (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "array.array() takes no keyword arguments";
  let code_known (x : expr) = match x.e with Str _ | Const _ | Widen _ -> true | _ -> false in
  let make code init =
    let known = chk code in
    if dynamic_now () && not (code_known known) then dyn "builtin:array" TAny loc (List.map (to_any loc) (known :: Option.to_list (Option.map chk init))) else
    let c = typecode known in
    let elt = element code.A.loc c in
    let targs = Printf.sprintf "<%s, '%s'>" (if elt = TInt then "snakehead::Int" else "double") c in
    let mk name fails xs = op ~allocates:makes ~fails ~targs loc (TArray elt) name xs in
    match init with
    | None -> mk "new" false []
    | Some a -> (
      match source chk "array.array()" elt a with
      | Raw x -> mk "of_bytes" true [ x ]
      | Items x -> mk "of_list" true [ x ]
      | Array x -> mk "of_array" true [ x ]
      | Unknown x -> dyn_to loc ~target:(TArray elt) (dyn "builtin:array" TAny loc [ Hir.mk (Str c) TStr loc; x ])) in
  match args with
  | [ code ] -> make code None
  | [ code; init ] -> make code (Some init)
  | _ -> error loc "array.array() takes a typecode and an optional initializer"

let int_arg (chk : chk) what (a : A.expr) =
  let x = chk ~expected:TInt a in
  no_any x ("passing it to " ^ what);
  expect_ty a.loc ~target:TInt x

let value (chk : chk) elt (a : A.expr) = to_c_double (A.to_syntax a) (fun () -> into_ Hinted (fun () -> expect_ty a.loc ~target:elt (chk ~expected:elt a)))   (* (an array converts, as CPython's) *)

(* A method of an array given an Any: the runtime's own, on the array itself *)
let dynamically loc (b : expr) attr xs = { (dyn ("callmethod:" ^ attr) TAny loc (to_any loc b :: xs)) with loc }

(* A method of an array [b] of [elt]s *)
let method_call (chk : chk) loc (b : expr) elt attr (args : A.expr list) (kws : A.keyword list) =
  let what = Printf.sprintf "array.%s()" attr in
  if kws <> [] then error loc "%s takes no keyword arguments" what;
  let int = int_arg chk what and value = value chk elt in
  let call ~allocates ?writes ?fails ret xs = op ~allocates ?writes ?fails loc ret attr (b :: xs) in
  match (attr, args) with
  | "append", [ x ] -> call ~allocates:grows ~writes:true TNone [ value x ]
  | "extend", [ a ] -> (
    match source chk what elt a with
    | Items x -> call ~allocates:grows ~writes:true TNone [ x ]
    | Array x -> op ~allocates:grows ~writes:true loc TNone "extend_array" [ b; x ]
    | Unknown x -> dynamically loc b attr [ x ]
    | Raw x when elt = TInt -> op ~allocates:grows ~writes:true loc TNone "extend_ints" [ b; Bytes_check.to_list loc x ]
    | Raw _ -> error a.loc "%s of an array[float] takes an iterable of floats: frombytes() takes the bytes of the items" what)
  | "insert", [ i; x ] -> call ~allocates:grows ~writes:true TNone [ int i; value x ]
  | "pop", ([] | [ _ ]) -> call ~allocates:nothing ~writes:true elt (List.map int args)
  | "remove", [ x ] -> call ~allocates:nothing ~writes:true TNone [ value x ]
  | "index", (x :: ([] | [ _ ] | [ _; _ ] as bounds)) -> call ~allocates:nothing TInt (value x :: List.map int bounds)
  | "count", [ x ] -> call ~allocates:nothing ~fails:false TInt [ value x ]
  | ("reverse" | "byteswap"), [] -> call ~allocates:nothing ~writes:true ~fails:false TNone []
  | "clear", [] -> call ~allocates:nothing ~writes:true ~fails:(Ffi.in_use ()) TNone []
  | "tolist", [] -> call ~allocates:(Some "allocates a list") ~fails:false (TList elt) []
  | "tobytes", [] -> call ~allocates:(Some "allocates a bytes") ~fails:false TBytes []
  | "frombytes", [ a ] -> call ~allocates:grows ~writes:true TNone [ Bytes_check.byte_like chk what a ]
  | "fromlist", [ a ] -> (
    match source chk what elt a with
    | Items x -> op ~allocates:grows ~writes:true loc TNone "extend" [ b; x ]
    | Unknown x -> dynamically loc b attr [ x ]
    | _ -> error a.loc "%s takes a list" what)
  | ("append" | "extend" | "insert" | "pop" | "remove" | "index" | "count" | "reverse" | "byteswap" | "clear" | "tolist" | "tobytes" | "frombytes" | "fromlist"), _ ->
    error loc "%s does not take %d argument(s)" what (List.length args)
  | ("fromfile" | "tofile" | "buffer_info" | "fromunicode" | "tounicode"), _ -> error loc "%s is not supported" what
  | _ -> error loc "\"array[%s]\" has no attribute \"%s\"" (ty_name elt) attr

(* a.typecode, a.itemsize *)
let attribute loc (b : expr) attr =
  match attr with
  | "typecode" -> Some (op ~allocates:(Some "allocates a str") ~fails:false loc TStr "typecode" [ b ])
  | "itemsize" -> Some (op ~allocates:nothing ~fails:false loc TInt "itemsize" [ b ])
  | _ -> None

(* `x in a` *)
let contains loc ~negated (b : expr) elt (x : expr) =
  let x = if equal_ty x.ty elt then x else to_c_double (S.mk (S.Name "") x.loc) (fun () -> expect_ty x.loc ~target:elt x) in
  let has = call_rt_ (runtime ~allocates:nothing ~escape:in_container (CFunc (prefix ^ "contains"))) TBool loc [ b; x ] [ 1; 0 ] in
  if negated then mk (Not has) TBool loc else has

(* a[lo:hi], a[lo:hi:st] *)
let slice loc (v : expr) bounds = op ~allocates:makes ~fails:(List.length bounds = 3) loc v.ty "slice" (v :: bounds)

(* a[lo:hi] = b, a[lo:hi:st] = b: b first, as CPython evaluates them *)
let set_slice (chk : chk) loc (v : expr) bounds (value : A.expr) =
  let x = chk value in
  if not (equal_ty x.ty v.ty) then error value.loc "can only assign array (not \"%s\") to array slice (CPython raises TypeError)" (ty_name x.ty);
  let args = (v :: bounds) @ [ x ] in
  let n = List.length args in
  call_rt_ (runtime ~fails:true ~allocates:(Some "replaces part of an array, which can allocate") ~level:Heap ~writes:true ~escape:in_container (CFunc (prefix ^ "set_slice")))
    TNone loc args ((n - 1) :: List.init (n - 1) Fun.id)

let erase loc (v : expr) i = op ~allocates:nothing ~writes:true loc TNone "erase" [ v; i ]
let erase_slice loc (v : expr) bounds = op ~allocates:nothing ~writes:true loc TNone "erase_slice" (v :: bounds)

(* a + b, a * n, n * a; None for other operands *)
let binop loc op (a : expr) (b : expr) =
  match (op, a.ty, b.ty) with
  | A.Add, TArray t, TArray u when equal_ty t u -> Some (mk (Arith (A.Add, a, b)) a.ty loc)
  | A.Mult, TArray _, TInt -> Some (mk (Arith (A.Mult, a, b)) a.ty loc)
  | A.Mult, TInt, TArray _ -> Some (mk (Arith (A.Mult, a, b)) b.ty loc)
  | _ -> None
