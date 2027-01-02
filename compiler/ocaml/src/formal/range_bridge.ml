(* SPDX-License-Identifier: MIT *)
(* Every match here is exhaustive but where a comment says what the rest is (warnings 4 and 8 are
   errors): a constructor added to the HIR stops the build until this file decides about it. *)
[@@@warning "@4@8@11@12"]
(* The ranges the compiler gives ints (Semantic.Ranges), against the rules proved in
   formal/theories/Ranges.v: each function's int locals and expressions in its terms, with the
   compiler's range of each local, and each int expression marked with the compiler's range of it.

   What the translation takes as given: an expression no rule looks into (a call, a field, an
   element) has a value of its type's range, or any; what the program does to an int local is one of its
   definitions here. A comprehension's loops stand before the statement that has it, and at both ends of
   a while's condition: they define their own locals alone. Those in a part that runs only after a test (the
   rest of an `and` or an `or`, a side of a conditional expression) stand under that test. An assignment expression (`x := e`) defines
   one of the function's in the middle of an expression, which no term here says: a function with one is
   not checked, and counted. *)

open Hir
open Semantic
module F = Formal_hir
module B = Syntax.Bigint
module A = Syntax.Ast

let z (b : B.t) = Z.of_string (B.to_string b)
let bound = function Ranges.NegInf -> F.NegInf | Ranges.Fin b -> F.Fin0 (z b) | Ranges.PosInf -> F.PosInf
let range (r : Ranges.range) : F.range = { F.lo = bound r.lo; hi = bound r.hi }
let point n : F.range = { F.lo = F.Fin0 n; hi = F.Fin0 n }
let none : F.range = { F.lo = F.NegInf; hi = F.PosInf }

let of_type t = match Ranges.type_range t with Some r -> range r | None -> none

(* The ranges of int fields (Semantic.Field_ranges), where the check is told of them (fields): each field of the table has a range
   that holds of every value it ever has (held), and one that holds wherever other code can look (settled). Both are
   assumed of what a body reads and shown of what it stores, body by body.

   In a body each store into a field of an object that a name stands for (self, a local) makes a local of its own, whose
   range is the rules' of the value; the field is that local until other code can look, where it goes to a local with the range
   settled, which the rules refuse if it does not fit. Two names may be of one object: a store through one gives the other
   either value. What is taken as given: that nothing but the assignments of the HIR writes a field of the table
   (Field_ranges.fields), and the test at run time that keeps a counter a small int.

   A parameter of the table is a local of its body with the parameter's range, and a call's result a value of the result's: each
   argument of each call, and what each body returns, is marked with the range of where it goes. Taken as given: that only the calls of
   the HIR give a parameter its value (Field_ranges.parameters), and the test of a stepped one. *)
type key = Field_ranges.key
let int_local : key = ("", "", "")
type flow = {
  place : cls -> field -> key option;  (** a field of the table *)
  settled : key -> F.range;
  held : key -> F.range;
  counter : cls -> field -> F.range option;
  given : key -> F.range option;  (** of a parameter or a result of the table *)
  mutable own : key option;  (** the result of the body *)
  follow : bool;  (** whether nothing sees a store before the body's own next step: not with threads *)
  mutable mine : ((int * key) * int) list;
      (** by an object's name (self: -1) and field, the local that has its value; an int local's too (int_local), whose value past a
          test that gives it another the rules say less of *)
  read_only : (int, unit) Hashtbl.t;
      (** the locals that hold what a test read and nothing stored: settled as it is, and forgotten where another name stores into the
          field *)
  mutable precise : bool;  (** read an int local by that: for what is stored in a field *)
  mutable facts : F.fact0 list;  (** what the rules know here (F.walk) *)
  shown : (key * bool, int) Hashtbl.t;  (** the locals with the ranges held ([false]) and settled *)
  mutable stores : int;
  mutable gifts : int;  (** the arguments and results shown *)
}

type st = {
  found : Ranges.result;
  flow : flow option;
  ids : (int, int) Hashtbl.t;  (** the followed locals' numbers, by vid *)
  mutable ranges : F.range list;  (** theirs, last first *)
  mutable marked : int;
  mutable temps : int list;  (** the numbers that are no local of the program's (Unpack) *)
  mutable said : F.range list;  (** the marked expressions' ranges, last first *)
  mutable says : bool;  (** mark the expressions *)
  mutable given : int;  (** the bounds taken from relations between values that the walk does not prove (given) *)
}

(* What rests on relations between values (Semantic.Relations): the bound of an expression, or of what an augmented assignment
   finds in its target or gives it; an operation that cannot raise, by its container, divisor or count. *)
type bounded = Of_expr of expr | Of_aug of int * [ `Old | `New ] | Of_place of expr

(* Whether the verified walk proves it (Relations_bridge, which sets this); without it none is.
   Lifetime: a program (Relations_bridge.check) *)
let proven : (bounded -> bool) ref = ref (fun _ -> false)

(* A copy of an expression (a generic function's in an instance's body, Bridge.sub_expr): the compiler's answers about the
   operation it is an operand of, and the walk's, are those of the one it was made of *)
let copies : expr Relations.Phys.t = Relations.Phys.create 64
let copied ~(from : expr) (x : expr) =
  let open Relations in
  let carry : 'a. 'a Phys.t -> unit = fun t -> Option.iter (Phys.replace t x) (Phys.find_opt t from) in
  if List.exists Fun.id [ Phys.mem indexes from; Phys.mem nonzeros from; Phys.mem counts from; Phys.mem filled from ] then begin
    carry indexes; carry nonzeros; carry counts; carry filled;
    Phys.replace copies x (Option.value (Phys.find_opt copies from) ~default:from)
  end

(* whether they keep any operation of the program from raising *)
let any_place () =
  let open Relations in
  let some (t : bool Phys.t) = Phys.fold (fun _ b found -> found || b) t false in
  Phys.fold (fun _ v found -> found || match v with Inside | Safe -> true | Kept _ -> false) indexes false || some nonzeros || some counts || some filled

let place_proven (x : expr) = !proven (Of_place (Option.value (Relations.Phys.find_opt copies x) ~default:x))

(* Such a bound, where the compiler's range rests on it: known besides the rules (F.EMeet), proven or given *)
let besides st (b : bounded) : F.range option =
  let found = match b with
    | Of_place _ -> None
    | Of_expr x -> if Relations.Phys.mem Relations.narrowed x then Relations.Phys.find_opt Relations.expr_bounds x else None
    | Of_aug (id, which) ->
      if not (Hashtbl.mem Relations.narrowed_aug (id, which)) then None
      else Option.map (fun (old, made) -> match which with `Old -> old | `New -> made) (Hashtbl.find_opt Relations.aug_bounds id) in
  Option.map (fun (lo, hi) ->
      if st.says && not (!proven b) then st.given <- st.given + 1;
      { F.lo = (match lo with Some n -> F.Fin0 (Z.of_int n) | None -> F.NegInf); hi = (match hi with Some n -> F.Fin0 (Z.of_int n) | None -> F.PosInf) }) found

let meet r e = match r with Some r -> F.EMeet (r, e) | None -> e

(* the program's own locals' ranges, by number; a temporary's as if it had none *)
let locals st = List.mapi (fun i r -> if List.mem i st.temps then none else r) (List.rev st.ranges)

(* For the check's own control: one of the compiler's ranges, a local's or a marked expression's, by
   its number, taken narrower by one at one end. The check must then refuse the function where the
   range was the rules' own. *)
type at = Local_at of int | Marked_at of int
let narrow : (at * [ `Lo | `Hi ]) option ref = ref None

let narrower (r : F.range) fin : F.range = match fin, r with
  | `Lo, { F.lo = F.Fin0 n; _ } -> { r with F.lo = F.Fin0 (Z.succ n) }
  | `Hi, { F.hi = F.Fin0 n; _ } -> { r with F.hi = F.Fin0 (Z.pred n) }
  | _, r -> r
[@@warning "-4"]   (* an end with no bound stays *)

let taken at r = match !narrow with Some (a, fin) when a = at -> narrower r fin | Some _ | None -> r

(* The compiler's range [r] of an expression, marked *)
let say st r =
  st.marked <- st.marked + 1;
  st.said <- range r :: st.said;
  taken (Marked_at (st.marked - 1)) (range r)

(* the size of an int (int in [build]) *)
let size () = if !Syntax.Int_mode.bigint then F.AnySize else F.Bits (Z.of_int (Syntax.Int_mode.word_bits ()))

(* a local the rules follow (Ranges.factable); any other is read as its type says *)
let followed (v : var) = Ranges.factable v && Ranges.type_range v.vty = None

let id st (v : var) =
  match Hashtbl.find_opt st.ids v.vid with
  | Some i -> i
  | None ->
    let i = Hashtbl.length st.ids in
    Hashtbl.replace st.ids v.vid i;
    st.ranges <- taken (Local_at i) (match Ranges.local st.found v, st.flow with
        | Some i, _ -> range i.range
        | None, Some fl -> Option.value (Option.bind (Field_ranges.owner v) fl.given) ~default:none
        | None, None -> none) :: st.ranges;
    i

let iop : A.binop -> F.iop option = function
  | A.Add -> Some F.OAdd | A.Sub -> Some F.OSub | A.Mult -> Some F.OMul | A.FloorDiv -> Some F.ODiv | A.Mod -> Some F.OMod
  | A.BitAnd -> Some F.OAnd | A.BitOr -> Some F.OOr | A.BitXor -> Some F.OXor | A.LShift -> Some F.OShl | A.RShift -> Some F.OShr
  | A.Pow | A.Div | A.MatMult -> None

let cmp : A.cmpop -> F.cmp option = function
  | A.Lt -> Some F.CLt | A.LtE -> Some F.CLe | A.Gt -> Some F.CGt | A.GtE -> Some F.CGe | A.Eq -> Some F.CEq | A.NotEq -> Some F.CNe
  | A.Is | A.IsNot | A.In | A.NotIn -> None

let is_int (x : expr) = Ranges.is_int_ty x.ty

(* a local of the check's own, with this range *)
let temporary st r =
  let t = Hashtbl.length st.ids in
  Hashtbl.replace st.ids (-1 - t) t;   (* (no variable's number) *)
  st.ranges <- r :: st.ranges;
  st.temps <- t :: st.temps;
  t

(* the rules' range of [e] here *)
let ruled_range st (fl : flow) e = Option.value (F.rng (size ()) (F.range_of (List.rev st.ranges)) fl.facts e) ~default:none

(* the name of an object, whose fields a body follows *)
let object_name (o : expr) = match o.e with
  | Self -> Some (-1)
  | Local v when (not v.boxed) && v.vglobal = None -> Some v.vid
  | _ -> None
[@@warning "-4"]   (* any other expression names none *)

(* so many bytes, signed or not, are an int of the program's size *)
let read_whole n = Int64.compare n 1L >= 0 && Int64.compare n (if Syntax.Int_mode.narrow () then 2L else 7L) <= 0

(* the runtime's functions a rule looks into *)
let ruled (x : expr) =
  match x.e with
  | Call (Builtin { bk = Runtime; info = { bcall = CFunc n; _ } }, args, _) -> (
    match (n, args) with
    | "snakehead::abs_int", [ a ] -> Some (`Abs a)
    | "snakehead::min_of<snakehead::Int>", [ a; b ] -> Some (`Two (F.OMin, a, b))
    | "snakehead::max_of<snakehead::Int>", [ a; b ] -> Some (`Two (F.OMax, a, b))
    | "snakehead::Int", [ ({ ty = TBool; _ } as a) ] -> Some (`Bool a)
    (* [n] bytes read as an int; more than an int of the program's size holds are left alone *)
    | "snakehead::structs::read_uint", [ _; _; { e = Int n; _ }; _ ] when read_whole n -> Some (`Bytes (false, Int64.to_int n))
    | "snakehead::structs::read_int", [ _; _; { e = Int n; _ }; _ ] when read_whole n -> Some (`Bytes (true, Int64.to_int n))
    | _ -> None)
  | _ -> None
[@@warning "-4"]   (* any other expression: no rule *)

let rec exp st (x : expr) : F.exp =
  let e = meet (if is_int x then besides st (Of_expr x) else None) (exp_ st x) in
  if st.says && is_int x then F.ESay (say st (Ranges.of_expr st.found x), e) else e

and exp_ st (x : expr) : F.exp =
  let within r = F.EFrom (parts st (children x), r) in
  match x.e with
  | (Arith _ | Neg _) when is_int x && (not !Syntax.Int_mode.bigint) && Types.const_value x <> None ->
    (* folded as an int of a fixed size wraps: `2**63 - 1` *)
    F.EVal (point (Z.of_int64 (Option.get (Types.const_value x))))
  | Int n -> F.EVal (point (Z.of_int64 n))
  | BigInt n -> F.EVal (point (z n))
  | Bool b -> F.EVal (point (if b then Z.one else Z.zero))
  | Const _ when is_int x -> (
    (* a module's constant: its value, where the compiler computes it (Types.const_big) *)
    match (Types.const_value x, Types.const_big x) with
    | Some n, _ -> F.EVal (point (Z.of_int64 n))
    | None, Some n -> F.EVal (point (z n))
    | None, None -> F.EVal none)
  | Local v when followed v -> (
    match st.flow with
    | Some fl when fl.precise -> F.EVar (match List.assoc_opt (v.vid, int_local) fl.mine with Some w -> w | None -> id st v)
    | Some _ | None -> F.EVar (id st v))
  | Local v -> F.EVal (of_type v.vty)
  (* a comprehension's value is its hidden local, which its loop, before the statement, set *)
  | Comp (_, v) when followed v && is_int x -> F.EVar (id st v)
  | Arith (A.Pow, a, b) when is_int x -> (
    match Ranges.const_exponent b with
    | Some n when Int64.compare n 0L >= 0 -> F.EUn (F.UPow (Z.of_int64 n), exp st a)
    | _ -> within none)
  | Arith (op, a, b) when is_int x -> (
    match iop op with
    | Some o when is_int a && is_int b -> F.EOp (o, exp st a, exp st b)
    | _ -> within none)
  | Neg a when is_int x -> F.EUn (F.UNeg, exp st a)
  | Call (Builtin { bk = Len; _ }, _, _) -> within { F.lo = F.Fin0 Z.zero; hi = F.Fin0 (z Ranges.len_bound) }
  | Call (Builtin { bk = Ord; _ }, _, _) -> within { F.lo = F.Fin0 Z.zero; hi = F.Fin0 (Z.of_int 0x10FFFF) }
  | Index ({ ty = TBytes | TByteArray; _ }, _) when is_int x -> within { F.lo = F.Fin0 Z.zero; hi = F.Fin0 (Z.of_int 255) }
  | Call (Builtin { bk = PowMod; _ }, [ a; n; m ], _) ->
    (* the remainder of some int by m *)
    let r = F.EOp (F.OMod, F.EFrom (parts st [ a; n ], none), exp st m) in
    r
  | Call (Builtin { bk = EnumValue; _ }, [ { e = EnumMember (en, i); _ } ], _) when is_int x -> (
    match Ranges.enum_int en i with Some n -> F.EVal (point (z n)) | None -> F.EVal none)
  | Widen y when Ranges.type_range y.ty <> None -> F.EFrom (use st y, of_type y.ty)
  | Widen y when is_int y -> exp st y
  | IfExp (c, a, b) when is_int x -> F.EIf (cond st c, exp st a, exp st b)
  | Field (o, c, f) when st.flow <> None && is_int x -> (
    let fl = Option.get st.flow in
    match fl.place c f with
    | None -> within (Option.value (fl.counter c f) ~default:none)
    | Some k ->
      match Option.bind (object_name o) (fun n -> List.assoc_opt (n, k) fl.mine) with
      | Some v -> F.EVar v
      | None ->
        (* of an object that may be any of those named *)
        List.fold_left (fun e ((_, k'), v) -> if k' = k then F.EIf (F.CAny, F.EVar v, e) else e) (within (fl.settled k)) fl.mine)
  | _ -> (
    match ruled x with
    | Some (`Abs a) -> F.EUn (F.UAbs, exp st a)
    | Some (`Two (o, a, b)) -> F.EOp (o, exp st a, exp st b)
    | Some (`Bool a) -> F.EFrom (use st a, { F.lo = F.Fin0 Z.zero; hi = F.Fin0 Z.one })
    | Some (`Bytes (signed, n)) ->
      let half = Z.shift_left Z.one ((8 * n) - 1) in
      within (if signed then { F.lo = F.Fin0 (Z.neg half); hi = F.Fin0 (Z.pred half) }
              else { F.lo = F.Fin0 Z.zero; hi = F.Fin0 (Z.pred (Z.shift_left half 1)) })
    | None ->
      match x.e, st.flow with
      | Call (callee, args, _), Some fl ->
        let r = match Option.bind (if x.ty = TInt then Field_ranges.result_key callee else None) fl.given with Some r -> r | None -> of_type x.ty in
        F.EFrom (gifts st fl callee args, r)
      | _ -> within (of_type x.ty))
[@@warning "-4"]   (* any other expression: its parts, and a value its type says *)

(* each argument to its place *)
and gifts st fl callee args = List.fold_right2 (fun k a rest -> F.CThen (gift st fl k a, rest)) (targets callee args) args F.CAny

and targets callee args =
  let rec along ks xs = match ks, xs with
    | _, [] -> []
    | k :: ks, _ :: xs -> k :: along ks xs
    | [], _ :: xs -> None :: along [] xs in
  along (Field_ranges.called callee args) args

(* [x] goes to the parameter, or the result, [k]: computed, and within its range *)
and gift st (fl : flow) (k : key option) (x : expr) : F.cnd =
  match Option.bind k fl.given with
  | Some r when is_int x ->
    fl.gifts <- fl.gifts + 1;
    let small : F.range = { F.lo = F.Fin0 (z Field_ranges.step_lo); hi = F.Fin0 (z Field_ranges.step_hi) } in
    let tested k = Field_ranges.Named.mem k !Field_ranges.stepped || Field_ranges.Keys.mem k !Field_ranges.counters in
    let e e = if tested (Option.get k) && (match Field_ranges.step_of x with Some from -> tested from | None -> false) then F.EMeet (small, e) else e in
    (* (its locals read precisely where that says enough: not where a test inside the expression says more) *)
    let says = st.says and precise = fl.precise and count = fl.gifts in
    st.says <- false;
    fl.precise <- true;
    let p = Fun.protect ~finally:(fun () -> st.says <- says; fl.precise <- precise; fl.gifts <- count) (fun () -> e (exp st x)) in
    let inside = match ruled_range st fl p with { F.lo = F.Fin0 a; hi = F.Fin0 b } -> (match r with { F.lo = F.Fin0 c; hi = F.Fin0 d } -> Z.leq c a && Z.leq b d | _ -> false) | _ -> false in
    if inside then F.CThen (use st x, F.CUse (F.ESay (r, p))) else F.CUse (F.ESay (r, e (exp st x)))
  | _ -> use st x
[@@warning "-4"]

(* an expression computed for what is in it *)
and use st (x : expr) : F.cnd =
  if is_int x then F.CUse (exp st x)
  else
    match x.e with
    | Compare _ | Chain _ | And _ | Or _ | Not _ -> cond st x
    | IfExp (c, a, b) ->
      (* each side under what the test says; which was taken is forgotten *)
      let c = cond st c in
      F.CThen (F.CAnd (c, use st a), F.COr (c, use st b))
    | Comp _ -> F.CAny   (* its loops: comps *)
    | Call (callee, args, _) when st.flow <> None -> gifts st (Option.get st.flow) callee args
    | _ -> parts st (children x)
[@@warning "-4"]   (* any other: its parts *)

and parts st xs = List.fold_right (fun x rest -> F.CThen (use st x, rest)) xs F.CAny

(* an operand of a comparison: an int, or what is of a type with a range *)
and operand st (x : expr) =
  if is_int x then Some (exp st x)
  else if Ranges.type_range x.ty <> None then Some (F.EFrom (use st x, of_type x.ty))
  else None

and cond st (c : expr) : F.cnd =
  match c.e with
  | Compare (op, a, b) -> compared st op a b
  | Chain (xs, ops) ->
    let rec go = function
      | a :: (b :: _ as rest), op :: ops -> let c = compared st op a b in if ops = [] then c else F.CAnd (c, go (rest, ops))
      | _ -> F.CAny in
    go (xs, ops)
  | And xs -> (match List.rev_map (cond st) xs with [] -> F.CAny | last :: before -> List.fold_left (fun r c -> F.CAnd (c, r)) last before)
  | Or xs -> (match List.rev_map (cond st) xs with [] -> F.CAny | last :: before -> List.fold_left (fun r c -> F.COr (c, r)) last before)
  | Not y -> F.CNot (cond st y)
  | _ -> use st c
[@@warning "-4"]   (* any other test says nothing of a local *)

and compared st op a b =
  let x = operand st a in
  let y = operand st b in
  match (cmp op, x, y) with
  | Some o, Some x, Some y -> F.CCmp (o, x, y)
  (* (an operand is translated once, so that it is marked once) *)
  | _ ->
    let alone e = function Some x -> F.CUse x | None -> use st e in
    let a = alone a x in
    F.CThen (a, alone b y)

(* what a `for` over a container gives, where its type says it; and whether it is one *)
let element = function
  | TList t | TSet t | TFrozenSet t | TTupleOf t -> Some t
  | TTuple (t :: ts) when List.for_all (equal_ty t) ts -> Some t
  | TDict (k, _) -> Some k
  | TDictView (w, k, vt) -> Some (dview_elt w k vt)
  | _ -> None
[@@warning "-4"]   (* any other type: nothing is known of what it gives *)

let sized = function
  | TList _ | TSet _ | TFrozenSet _ | TTupleOf _ | TTuple _ | TDict _ | TDictView _ | TStr | TBytes | TByteArray | TArray _ -> true
  | _ -> false
[@@warning "-4"]

let seq (xs : F.stm list) =
  (* (F.leaves looks at the last) *)
  match List.rev (List.filter (function F.SSkip -> false | _ -> true) xs) with [] -> F.SSkip | last :: before -> List.fold_left (fun r x -> F.SSeq (x, r)) last before
[@@warning "-4"]

let given st (v : var) r = if followed v then F.SAny (id st v, r) else F.SSkip

(* a test said of once more, for what runs after it: what is in it is marked where it stands itself *)
let again st (c : expr) =
  let says = st.says in
  st.says <- false;
  Fun.protect ~finally:(fun () -> st.says <- says) (fun () -> cond st c)

(* the comprehensions' blocks in [x] (Hir.comp_blocks), each with the tests it runs after, the last
   first, and what each of them gave *)
let rec comps_after tests (x : expr) =
  let one_by_one holds xs =
    snd (List.fold_left (fun (tests, found) y -> ((y, holds) :: tests, found @ comps_after tests y)) (tests, []) xs) in
  match x.e with
  | Comp (b, _) -> [ (tests, b) ]
  | And xs -> one_by_one true xs
  | Or xs -> one_by_one false xs
  | IfExp (c, a, b) -> comps_after tests c @ comps_after ((c, true) :: tests) a @ comps_after ((c, false) :: tests) b
  | _ -> List.concat_map (comps_after tests) (children x)
[@@warning "-4"]   (* any other: its parts, all of which run *)

(* -- what other code cannot look into: no call of the program's, nothing that raises -------- *)

let number = function TInt | TFloat | TBool -> true | _ -> false
[@@warning "-4"]

let constant ok (b : expr) = match Types.const_big b with Some n -> ok (z n) | None -> false

(* an operation of ints that cannot raise, by its second operand *)
let total (op : A.binop) (b : expr) = match op with
  | Add | Sub | Mult | BitAnd | BitOr | BitXor -> true
  | FloorDiv | Mod -> constant (fun n -> Z.sign n <> 0) b
  | LShift | RShift -> constant (fun n -> Z.sign n >= 0 && Z.numbits n < 16) b
  | Pow -> constant (fun n -> Z.sign n >= 0 && Z.numbits n < 7) b
  | Div | MatMult -> false

let own_object (o : expr) (c : cls) = (match o.ty with TClass k -> not (is_protocol k) && k.chost = None | _ -> false) && not (is_protocol c)
[@@warning "-4"]

let rec quiet (x : expr) = match x.e with
  | Int _ | BigInt _ | Float _ | Bool _ | Str _ | Bytes _ | None_ | Self | EnumMember _ -> true
  | Local v -> v.vforward = None && not v.vmaybe
  | Const k -> number k.kty
  | Field (o, c, f) -> own_object o c && quiet o && not (Effects.checked o f)
  | Arith (_, a, b) when is_int x && constant (fun _ -> true) x -> is_int a && is_int b
  | Arith (op, a, b) when is_int x -> is_int a && is_int b && total op b && quiet a && quiet b
  | Arith ((Add | Sub | Mult), a, b) when x.ty = TFloat -> number a.ty && number b.ty && quiet a && quiet b
  | Neg a -> number a.ty && quiet a
  | Compare (_, a, b) -> number a.ty && number b.ty && quiet a && quiet b
  | Chain (xs, _) -> List.for_all (fun (y : expr) -> number y.ty && quiet y) xs
  | And xs | Or xs -> List.for_all quiet xs
  | Not y | IsNone (y, _) -> quiet y
  | Truth y -> number y.ty && quiet y
  | IfExp (c, a, b) -> quiet c && quiet a && quiet b
  | Widen y -> Ranges.type_range y.ty <> None && quiet y
  | _ -> (match ruled x with
      | Some (`Abs a) | Some (`Bool a) -> quiet a
      | Some (`Two (_, a, b)) -> quiet a && quiet b
      | Some (`Bytes _) | None -> false)
[@@warning "-4"]   (* any other: a call, or what may raise *)

(* A statement without blocks that no other code can look into before its end *)
let quiet_stmt (s : stmt) = match s.s with
  | Assign (_, x) | ExprStmt x | Unpack (_, x) | Return (Some x) ->
    (match x.e with TupleLit xs -> List.for_all quiet xs | _ -> quiet x)
  | AugLocal (v, op, x) -> Ranges.is_int_ty v.vty && is_int x && total op x && quiet x
  | SetField (o, c, _, x) -> own_object o c && quiet o && quiet x
  | AugField (o, c, f, op, x) -> own_object o c && quiet o && (not (Effects.checked o f)) && Ranges.is_int_ty f.fty && is_int x && total op x && quiet x
  | Pass | SuperInit | Break | Continue | Return None -> true
  | _ -> false
[@@warning "-4"]

(* [v] shown to be in the range held, or settled, of the field *)
let show st (fl : flow) k ~settled v =
  let t = match Hashtbl.find_opt fl.shown (k, settled) with
    | Some t -> t
    | None -> let t = temporary st ((if settled then fl.settled else fl.held) k) in Hashtbl.replace fl.shown (k, settled) t; t in
  F.SAssign (t, F.EVar v)

(* a local for the value of [e], with the rules' range of it *)
let hold st fl e = let v = temporary st (ruled_range st fl e) in (v, F.SAssign (v, e))

(* The fields of the objects named so ([None]: of all) are what other code may see from here *)
let settle ?names st (fl : flow) =
  let gone, mine = List.partition (fun ((n, k), _) -> k <> int_local && match names with None -> true | Some ns -> List.mem n ns) fl.mine in
  fl.mine <- mine;
  List.filter_map (fun ((_, k), v) -> if Hashtbl.mem fl.read_only v then None else Some (show st fl k ~settled:true v)) gone

(* The value [e] is stored into the field [k] of [o] *)
let store st (fl : flow) (o : expr) k e =
  fl.stores <- fl.stores + 1;
  let v, set = hold st fl e in
  fl.mine <- List.filter (fun ((n, k'), w) -> not (k' = k && Some n <> object_name o && Hashtbl.mem fl.read_only w)) fl.mine;
  let others = List.map (fun ((n, k'), w) ->
      if k' <> k || Some n = object_name o then (((n, k'), w), F.SSkip)
      else let w', set = hold st fl (F.EIf (F.CAny, F.EVar w, F.EVar v)) in (((n, k'), w'), set)) fl.mine in
  fl.mine <- List.map fst others;
  let mine = match object_name o with
    | Some n when fl.follow -> fl.mine <- ((n, k), v) :: List.remove_assoc (n, k) fl.mine; F.SSkip
    | Some _ | None -> show st fl k ~settled:true v in
  seq (set :: show st fl k ~settled:false v :: List.map snd others @ [ mine ])

(* The fields that the quiet test [c] reads of objects that a name stands for, each held by a local, so that what the test
   says is said of it *)
let hold_read st (fl : flow) (c : expr) =
  let sets = ref [] in
  if fl.follow && quiet c then
    iter_expr (fun (x : expr) -> match x.e with
        | Field (o, c, f) when is_int x -> (
          match object_name o, fl.place c f with
          | Some n, Some k when not (List.mem_assoc (n, k) fl.mine) ->
            let v, set = hold st fl (exp_ st x) in
            fl.mine <- ((n, k), v) :: fl.mine;
            (* (another name's store that is not settled yet may be this one's: then it is no settled value) *)
            if not (List.exists (fun ((_, k'), w) -> k' = k && w <> v && not (Hashtbl.mem fl.read_only w)) fl.mine) then Hashtbl.replace fl.read_only v ();
            sets := set :: !sets
          | _ -> ())
        | _ -> ()) c;
  List.rev !sets
[@@warning "-4"]

(* [x] read precisely, and marked nowhere *)
let precisely st (fl : flow) f =
  let says = st.says in
  st.says <- false;
  fl.precise <- true;
  Fun.protect ~finally:(fun () -> st.says <- says; fl.precise <- false) f

(* The locals that the statements define are other values from there on *)
let forget_locals (fl : flow) ss =
  let ids = Ranges.defined_ids ss in
  fl.mine <- List.filter (fun ((n, k), _) -> not (k = int_local && List.mem n ids)) fl.mine

let known st (fl : flow) s =
  match F.walk (size ()) (F.range_of (List.rev st.ranges)) fl.facts s with Some (facts, _) -> facts | None -> []

let rec stmt st (s : stmt) : F.stm = match st.flow with
  | None -> plain st s
  | Some fl ->
    let before = fl.facts in
    let t = flowing st fl s in
    fl.facts <- before;
    fl.facts <- known st fl t;
    t

(* A statement where the fields of the table are followed *)
and flowing st (fl : flow) (s : stmt) : F.stm =
  let looping = List.exists (fun x -> comp_blocks x <> []) (stmt_exprs s) in
  let test c = Option.value (F.cfacts (size ()) (F.range_of (List.rev st.ranges)) fl.facts c) ~default:([], []) in
  (* a block that starts where all is settled, and ends so *)
  let whole ?(facts = []) b =
    let mine = fl.mine in
    fl.facts <- facts;
    let t = block st b in
    let last = settle st fl in
    fl.mine <- mine;
    seq (t :: last) in
  match s.s with
  | If (c, a, b) when not looping ->
    let first = (if quiet c then [] else settle st fl) @ hold_read st fl c in
    let c' = cond st c in
    let yes, no = test c' in
    (* the same test of the locals read precisely *)
    let c2 = if quiet c && List.exists (fun ((_, k), _) -> k = int_local) fl.mine then Some (precisely st fl (fun () -> cond st c)) else None in
    let yes2, no2 = match c2 with Some c -> test c | None -> ([], []) in
    let yes = yes2 @ yes and no = no2 @ no in
    let mine = fl.mine and facts = fl.facts in
    let branch more b = fl.mine <- mine; fl.facts <- more @ facts; let t = block st b in (t, fl.mine, fl.facts) in
    let ta, ma, fa = branch yes a in
    let tb, mb, fb = branch no b in
    let ta, tb =
      if F.leaves ta then (fl.mine <- mb; (ta, tb))
      else if F.leaves tb then (fl.mine <- ma; (ta, tb))
      else begin
        (* where the two meet: a local for each field that either has *)
        let names = List.sort_uniq compare (List.map fst (ma @ mb)) in
        let of_ m facts (n, k) =
          fl.mine <- m; fl.facts <- facts;
          match List.assoc_opt (n, k) m with
          | Some v -> F.EVar v
          | None when k = int_local -> F.EVar (Hashtbl.find st.ids n)
          | None -> List.fold_left (fun e ((_, k'), v) -> if k' = k then F.EIf (F.CAny, F.EVar v, e) else e) (F.EVal (fl.settled k)) m in
        let joined = List.filter_map (fun ((_, _) as nk) ->
            match List.assoc_opt nk ma, List.assoc_opt nk mb with
            | Some v, Some w when v = w -> Some (nk, v, F.SSkip, F.SSkip)
            | (Some v, None | None, Some v) when Hashtbl.mem fl.read_only v -> None
            | _ ->
              let read = List.for_all (fun m -> match List.assoc_opt nk m with Some v -> Hashtbl.mem fl.read_only v | None -> false) [ ma; mb ] in
              let ea = of_ ma fa nk in
              let ra = ruled_range st fl ea in
              let eb = of_ mb fb nk in
              let rb = ruled_range st fl eb in
              let v = temporary st (F.hull ra rb) in
              if read then Hashtbl.replace fl.read_only v ();
              Some (nk, v, F.SAssign (v, ea), F.SAssign (v, eb))) names in
        fl.mine <- List.map (fun (nk, v, _, _) -> (nk, v)) joined;
        (seq (ta :: List.map (fun (_, _, x, _) -> x) joined), seq (tb :: List.map (fun (_, _, _, x) -> x) joined))
      end in
    let ta, tb = match c2 with
      | None -> (ta, tb)
      | Some c -> (F.SIf (c, ta, F.SExit F.XReturn), F.SIf (c, F.SExit F.XReturn, tb)) in   (* (it holds where it did) *)
    seq (first @ [ F.SIf (c', ta, tb) ])
  | While (c, body) when (not looping) && quiet c && fl.follow && hold_reads fl c ->
    let first = settle st fl in
    forget_locals fl [ s ];
    let kept = fl.mine in
    fl.facts <- [];
    let reads = hold_read st fl c in
    fl.facts <- known st fl (seq reads);
    let c' = cond st c in
    let yes, _ = test c' in
    fl.facts <- yes @ fl.facts;
    let t = block st body in
    let last = settle st fl in
    let loop = F.SWhile (F.CAny, seq (reads @ [ F.SIf (c', seq (t :: last), F.SExit F.XBreak) ])) in
    (* (past it the test is false, unless a `break` is in it) *)
    fl.mine <- kept;
    seq (first @ [ loop ] @ (if Ranges.has_break body then [] else [ F.SIf (again st c, F.SExit F.XReturn, F.SSkip) ]))
  | If _ | While _ | ForRange _ | ForList _ | ForIter _ | Try _ | With _ ->
    let first = settle st fl in
    forget_locals fl [ s ];
    fl.facts <- [];
    let t = plain ~block:(fun b -> whole b) st s in
    seq (first @ [ t ])
  | _ when looping || not (quiet_stmt s) ->
    (* all is settled before it; and what it stores itself is stored at its end *)
    let first = settle st fl in
    let set, after = defined st fl s in
    let t = seq [ set; plain ~block:(fun b -> let facts = fl.facts in let t = whole b in fl.facts <- facts; t) st s ] in
    forget_locals fl [ s ];
    after ();
    seq (first @ [ t; stored st fl s ])
  | Return _ | Break | Continue ->
    (* (what it gives back is read first; seen from here on) *)
    let value = match s.s with Return (Some x) -> [ F.SUse (gift st fl fl.own x) ] | _ -> [] in
    let last = settle st fl in
    seq (value @ last @ [ plain st { s with s = (match s.s with Return _ -> Return None | k -> k) } ])
  | Assign (v, _) ->
    let set, after = defined st fl s in
    let t = plain st s in
    let last = settle ~names:[ v.vid ] st fl in
    forget_locals fl [ s ];
    after ();
    seq (set :: t :: last)
  | AugLocal _ -> let set, after = defined st fl s in let t = plain st s in forget_locals fl [ s ]; after (); seq [ set; t ]
  | Unpack (vs, _) ->
    let set, after = defined st fl s in
    let t = plain st s in
    forget_locals fl [ s ];
    after ();
    seq (set :: t :: settle ~names:(List.map (fun (v : var) -> v.vid) vs) st fl)
  | _ -> let t = plain st s in seq [ t; stored st fl s ]
[@@warning "-4"]   (* every other statement has no block and stores into no field *)

(* the value that the statement gives an int local, held before it runs; and what is known by it after *)
and defined st (fl : flow) (s : stmt) =
  let one (v : var) e =
    let w, set = precisely st fl (fun () -> hold st fl (e ())) in
    ignore (id st v);
    (set, fun () -> fl.mine <- ((v.vid, int_local), w) :: List.remove_assoc (v.vid, int_local) fl.mine) in
  match s.s with
  | Assign (v, x) when followed v && is_int x && comp_blocks x = [] -> one v (fun () -> exp st x)
  | AugLocal (v, op, x) when followed v && is_int x && comp_blocks x = [] && iop op <> None ->
    one v (fun () -> F.EOp (Option.get (iop op), exp st { e = Local v; ty = v.vty; loc = s.sloc }, exp st x))
  | Unpack (vs, { e = TupleLit xs; _ }) when List.length vs = List.length xs && List.for_all (fun x -> comp_blocks x = []) xs ->
    let each = List.map2 (fun v x -> if followed v && is_int x then one v (fun () -> exp st x) else (F.SSkip, fun () -> ())) vs xs in
    (seq (List.map fst each), fun () -> List.iter (fun (_, after) -> after ()) each)
  | _ -> (F.SSkip, fun () -> ())
[@@warning "-4"]

(* whether the test reads a field that a body follows *)
and hold_reads (fl : flow) c =
  let found = ref false in
  iter_expr (fun (x : expr) -> match x.e with Field (o, c, f) when object_name o <> None && fl.place c f <> None -> found := true | _ -> ()) c;
  !found
[@@warning "-4"]

(* what a store into a field of the table, or into a counter, does to it *)
and stored st (fl : flow) (s : stmt) =
  precisely st fl @@ fun () ->   (* (marked in the statement) *)
  match s.s with
  | SetField (o, c, f, x) when is_int x -> (
    match fl.place c f, fl.counter c f with
    | Some k, _ -> store st fl o k (exp st x)
    | None, Some r ->
      fl.stores <- fl.stores + 1;
      let e = if Field_ranges.step_of x <> None then F.EMeet (r, exp st x) else exp st x in   (* (tested, as a counter's own step) *)
      F.SAssign (temporary st r, e)
    | None, None -> F.SSkip)
  | SetField (o, c, f, _) -> (match fl.place c f with Some k -> store st fl o k (F.EVal none) | None -> F.SSkip)
  | AugField (o, c, f, op, x) -> (
    match fl.place c f with
    | None -> F.SSkip
    | Some k ->
      let old = exp_ st { e = Field (o, c, f); ty = f.fty; loc = s.sloc } in
      let e = match op, Ranges.const_exponent x with
        | A.Pow, Some n when Int64.compare n 0L >= 0 -> F.EUn (F.UPow (Z.of_int64 n), old)
        | _ -> (match iop op with Some i when is_int x -> F.EOp (i, old, exp st x) | _ -> F.EVal none) in
      store st fl o k e)
  | _ -> F.SSkip
[@@warning "-4"]

and plain ?block:in_block st (s : stmt) : F.stm =
  let block st b = match in_block with Some f -> f b | None -> block st b in
  let comps xs = List.concat_map (fun x -> List.map (fun (tests, b) ->
      List.fold_left (fun body (c, holds) -> let c = again st c in if holds then F.SIf (c, body, F.SSkip) else F.SIf (c, F.SSkip, body))
        (F.SIf (F.CAny, block st b, F.SSkip)) tests) (comps_after [] x)) xs in
  let used x = F.SUse (use st x) in
  (* the value an augmented assignment to anything but a followed local makes *)
  let aug ?(old = F.EVal none) ?made op (e : expr) =
    match (Ranges.aug st.found s, iop op) with
    | Some r, Some o when st.says && is_int e ->
      F.SUse (F.CUse (F.ESay (say st r, meet made @@ meet (besides st (Of_aug (s.id, `New))) (F.EOp (o, meet (besides st (Of_aug (s.id, `Old))) old, exp st e)))))
    | _ -> used e in
  let anys vs = List.map (fun v -> given st v none) vs in
  match s.s with
  | Assign (v, e) when followed v && is_int e -> seq (comps [ e ] @ [ F.SAssign (id st v, exp st e) ])
  | Assign (v, e) -> seq (comps [ e ] @ [ used e; given st v (of_type e.ty) ])
  | AugLocal (v, op, e) when followed v ->
    let i = id st v in
    let told which = besides st (Of_aug (s.id, which)) in
    let value = match iop op with
      | Some o when is_int e ->
        let says = match Ranges.aug st.found s with Some r when st.says -> say st r | _ -> none in
        let known which = Option.value (told which) ~default:none in
        F.SAug (i, o, exp st e, known `Old, known `New, says)
      | _ -> (
        match (op, Ranges.const_exponent e) with
        | A.Pow, Some n when Int64.compare n 0L >= 0 -> F.SAssign (i, meet (told `New) (F.EUn (F.UPow (Z.of_int64 n), meet (told `Old) (F.EVar i))))
        | _ -> F.SAssign (i, F.EFrom (use st e, none))) in
    seq (comps [ e ] @ [ value ])
  | AugLocal (_, op, e) -> seq (comps [ e ] @ [ aug op e ])
  | AugField (o, c, f, op, e) ->
    let old = if st.flow <> None && Ranges.is_int_ty f.fty then exp_ st { e = Field (o, c, f); ty = f.fty; loc = s.sloc } else F.EVal none in
    (* (a counter's: the program stops where it is no small int) *)
    let made = Option.bind st.flow (fun fl -> match fl.place c f with
        | Some k -> Some (fl.held k)   (* (which is shown of the value: stored) *)
        | None -> fl.counter c f) in
    seq (comps [ o; e ] @ [ used o; aug ~old ?made op e ])
  | AugIndex (l, i, op, e) -> seq (comps [ l; i; e ] @ [ used l; used i; aug op e ])
  | Unpack (vs, { e = TupleLit xs; _ }) when List.length vs = List.length xs ->
    (* `a, b = x, y`: every item has its value before a target is stored, so an int one goes to its target
       by a local of its own, whose range is the compiler's of the item *)
    let items = List.map2 (fun v x ->
        if followed v && is_int x then begin
          let t = temporary st (range (Ranges.of_expr st.found x)) in
          (F.SAssign (t, exp st x), F.SAssign (id st v, F.EVar t))
        end
        else (used x, given st v none)) vs xs in
    seq (comps xs @ List.map fst items @ List.map snd items)
  | Unpack (vs, e) -> seq (comps [ e ] @ (used e :: anys vs))
  | ExprStmt ({ e = Call (Builtin { bk = AssertFail; _ }, _, _); _ } as e) -> seq (comps [ e ] @ [ used e; F.SExit F.XRaise0 ])
  | ExprStmt e -> seq (comps [ e ] @ [ used e ])
  | If (c, a, b) -> seq (comps [ c ] @ [ F.SIf (cond st c, block st a, block st b) ])
  | While (c, body) ->
    let cs = comps [ c ] in
    if cs = [] then F.SWhile (cond st c, block st body) else seq (cs @ [ F.SWhile (cond st c, seq (cs @ [ block st body; seq cs ])) ])
  | ForRange (v, a, b, step, body) when followed v ->
    seq (comps [ a; b ] @ [ F.SFor (id st v, exp st a, exp st b, Z.of_int64 step, block st body) ])
  | ForRange (_, a, b, _, body) -> seq (comps [ a; b ] @ [ used a; used b; F.SEach (None, block st body) ])
  | ForList (v, xs, body) ->
    let r = match element xs.ty with Some t -> of_type t | None -> none in
    (* a container has no more elements than len() can say; anything else, any number *)
    let n = if sized xs.ty then Some (z Ranges.len_bound) else None in
    seq (comps [ xs ] @ [ used xs; F.SEach (n, seq [ given st v r; block st body ]) ])
  | ForIter (v, g, body) -> seq (comps [ g ] @ [ used g; F.SEach (None, seq [ given st v none; block st body ]) ])
  | Return (Some e) -> seq (comps [ e ] @ [ (match st.flow with Some fl -> F.SUse (gift st fl fl.own e) | None -> used e); F.SExit F.XReturn ])
  | Return None -> F.SExit F.XReturn
  | Raise (e, _) -> seq (comps (Option.to_list e) @ List.map used (Option.to_list e) @ [ F.SExit F.XRaise0 ])
  | Break -> F.SExit F.XBreak
  | Continue -> F.SExit F.XContinue
  | Pass | SuperInit -> F.SSkip
  | Try (b, hs, o, f) ->
    (* (a clause's end unbinds its name and assigns nothing: Defassign rejects a read after it) *)
    let handlers = List.fold_right (fun (h : handler) rest ->
        F.SIf (F.CAny, seq (anys (Option.to_list h.hvar) @ [ block st h.hbody ]), rest)) hs F.SSkip in
    F.STry (block st b, handlers, block st o, block st f)
  | With (m, v, _, _, body) ->
    (* its __exit__ may end an exception there *)
    seq (comps [ m ] @ [ used m ] @ anys (Option.to_list v) @ [ F.STry (block st body, F.SSkip, F.SSkip, F.SSkip) ])
  | Yield (e, v) | YieldFrom (e, v) | Await (e, v) -> seq (comps [ e ] @ (used e :: anys (Option.to_list v)))
  | SetField (o, _, _, e) -> seq (comps [ o; e ] @ [ used o; used e ])
  | SetIndex (l, i, e) -> seq (comps [ l; i; e ] @ [ used l; used i; used e ])
  | BaseInit (m, xs, _) -> seq (comps xs @ match st.flow with
      | Some fl when List.length xs <= List.length m.msig.params ->
        List.mapi (fun i x -> F.SUse (gift st fl (Some (Field_ranges.meth_param m (List.nth m.msig.params i))) x)) xs
      | _ -> List.map used xs)
[@@warning "-4"]   (* inside an expression alone *)

and block st b = seq (List.map (stmt st) b)

(* Whether [body] has an assignment expression: a Comp that ends in an assignment (Check_names.check_walrus);
   any other ends in its loop *)
let assigns_inside body =
  let found = ref false in
  List.iter (iter_expr (fun (x : expr) -> match[@warning "-4"] x.e with
      | Comp (b, _) -> (match[@warning "-4"] List.rev b with { s = Assign _; _ } :: _ -> found := true | _ -> ())
      | _ -> ())) (block_exprs body);
  !found

type verdict =
  | Verified of int * int * int  (** its int locals with a range, its int expressions; the bounds given (besides) *)
  | Narrower  (** the locals' ranges hold; an expression's is narrower than the rules give *)
  | Not_verified
  | Assigns_inside  (** not checked: it has a `:=` *)

let run ?flow found body says =
  let st = { found; flow; ids = Hashtbl.create 16; ranges = []; temps = []; marked = 0; said = []; says; given = 0 } in
  let s = block st body in
  (* (its end, where the caller looks) *)
  let s = match flow with Some fl -> let last = settle st fl in seq (s :: last) | None -> s in
  (st, F.ranges_ok (size ()) (List.rev st.ranges) s)

let analysed ~(params : param list) body = Ranges.analyse ~params:(List.map (fun (p : param) -> p.pvar) params) body

let func ~(params : param list) (body : stmt list) =
  if assigns_inside body then Some Assigns_inside else
  let go = run (analysed ~params body) body in
  match go true with
  | st, true -> if st.marked = 0 then None else Some (Verified (List.length (List.filter (fun (r : F.range) -> r <> none) (locals st)), st.marked, st.given))
  | _ -> Some (if snd (go false) then Narrower else Not_verified)

(* Every function and method of the program with an int in it *)
let bodies (p : program) : (string * string * param list * stmt list) list =
  List.concat_map (fun (f : func) ->
      if f.extern <> None then []
      else List.map (fun (g : func) -> (func_key f, g.name, g.fsig.params, g.body)) (f :: List.map snd f.mono)) (program_funcs p)
  @ List.filter_map (fun (m : meth) -> if m.mhost <> None then None else Some (meth_key m, m.mcls.cname ^ "." ^ m.mname, m.msig.params, m.mbody)) (program_meths p)

let each (f : params:param list -> stmt list -> 'a option) (p : program) : (string * 'a) list =
  List.filter_map (fun (_, name, params, body) -> Option.map (fun v -> (name, v)) (f ~params body)) (bodies p)

let check : program -> (string * verdict) list = each func

let report p : string list * bool =
  let vs = check p in
  let funcs, locals, exprs = List.fold_left (fun (f, l, e) (_, v) -> match v with
      | Verified (l', e', _) -> (f + 1, l + l', e + e')
      | Narrower | Not_verified | Assigns_inside -> (f, l, e)) (0, 0, 0) vs in
  let resting, given = List.fold_left (fun (f, n) (_, v) -> match v with Verified (_, _, k) when k > 0 -> (f + 1, n + k) | Verified _ | Narrower | Not_verified | Assigns_inside -> (f, n)) (0, 0) vs in
  let inside = List.length (List.filter (fun (_, v) -> v = Assigns_inside) vs) in
  let failed = List.filter_map (fun (n, v) -> match v with
      | Verified _ | Assigns_inside -> None
      | Narrower -> Some (n ^ ": AN INT EXPRESSION'S RANGE IS NARROWER THAN THE RULES GIVE")
      | Not_verified -> Some (n ^ ": AN INT LOCAL MAY LEAVE ITS RANGE")) vs in
  let s n = if n = 1 then "" else "s" in
  ((if vs = [] then []
    else [ Printf.sprintf "int ranges: %d function%s verified (%d local%s with a range, %d expression%s)" funcs (s funcs) locals (s locals) exprs (s exprs) ])
   @ (if given = 0 then [] else [ Printf.sprintf "int ranges: %d of them given %d bound%s by relations between values, not proven" resting given (s given) ])
   @ (if inside = 0 then [] else [ Printf.sprintf "int ranges: %d function%s with an assignment expression not checked" inside (s inside) ])
   @ failed, failed = [])

(* The control: how many of the program's ranges the check refuses taken narrower by one, at an end
   that has a bound; the others are wider than the rules give *)
let control p : string list =
  let func ~params body =
    if assigns_inside body then None else
    let found = analysed ~params body in
    let st, ok = run found body true in
    if not ok then None
    else begin
      let tried at fin =
        narrow := Some (at, fin);
        let refused = not (snd (run found body true)) in
        narrow := None;
        refused in
      let count at ranges =
        fst (List.fold_left (fun (acc, k) (r : F.range) ->
            (List.fold_left (fun (c, m) fin ->
                 if narrower r fin = r then (c, m) else ((if tried (at k) fin then c + 1 else c), m + 1)) acc [ `Lo; `Hi ], k + 1)) ((0, 0), 0) ranges) in
      Some (count (fun k -> Local_at k) (locals st), count (fun k -> Marked_at k) (List.rev st.said))
    end in
  let l = each func p in
  let sum f = List.fold_left (fun (a, b) (_, v) -> let c, d = f v in (a + c, b + d)) (0, 0) l in
  let lc, ln = sum fst and mc, mn = sum snd in
  [ Printf.sprintf "ranges narrower by one: %d of %d ends of locals refused, %d of %d ends of expressions" lc ln mc mn ]

(* -- the fields ------------------------------------------------------------------------------- *)

(* The controls: a field's range held, or settled ([true]), taken narrower by one at one end; a statement, by its id, whose store
   is taken for one of any int *)
let field_narrow : (key * bool * [ `Lo | `Hi ]) option ref = ref None

let flow_of () : flow =
  let find (c : cls) (f : field) = if f.fty <> TInt then None else Option.map (fun (g : cls) -> (g.cmod, g.cname, f.fname)) (field_owner c f.fname) in
  let of_ settled k =
    let p = Field_ranges.Keys.find k !Field_ranges.proven in
    let r = range (if settled then p.settled else p.held) in
    match !field_narrow with Some (k', s, fin) when k' = k && s = settled -> narrower r fin | Some _ | None -> r in
  { place = (fun c f -> match find c f with Some k when Field_ranges.Keys.mem k !Field_ranges.proven -> Some k | _ -> None);
    counter = (fun c f -> Option.bind (find c f) (fun k -> Option.map range (Field_ranges.Keys.find_opt k !Field_ranges.counters)));
    given = (fun k -> Option.map (fun r -> match !field_narrow with Some (k', _, fin) when k' = k -> narrower (range r) fin | _ -> range r) (Field_ranges.Keys.find_opt k !Field_ranges.params));
    own = None; gifts = 0;
    settled = of_ true; held = of_ false; follow = (not !Syntax.Threads.on) || !Syntax.Threads.alone; mine = []; read_only = Hashtbl.create 8; precise = false; facts = []; shown = Hashtbl.create 8; stores = 0 }
[@@warning "-4"]

(* what the fields of the table hold before any store: zero, and the default *)
let firsts (p : program) =
  let fl = flow_of () in
  let st = { found = Ranges.analyse ~params:[] []; flow = Some fl; ids = Hashtbl.create 16; ranges = []; temps = []; marked = 0; said = []; says = false; given = 0 } in
  let seen = ref [] in
  let one (c : cls) (f : field) = match fl.place c f with
    | Some k when not (List.mem k !seen) ->
      seen := k :: !seen;
      let of_ e = let v, set = hold st fl e in seq [ set; show st fl k ~settled:false v; show st fl k ~settled:true v ] in
      seq (of_ (F.EVal (point Z.zero)) :: (match f.fdefault with None -> [] | Some d -> [ of_ (exp st d) ]))
    | _ -> F.SSkip in
  let s = seq (List.concat_map (fun (c : cls) -> List.map (one c) c.fields) (program_classes p)) in
  let missing = List.filter (fun (k, _) -> not (List.mem k !seen)) (Field_ranges.Keys.bindings !Field_ranges.proven) in
  (* a parameter's default *)
  let default key (q : param) = match fl.given (key q), q.pdefault with
    | Some r, Some d -> F.SAssign (temporary st r, exp st d)
    | _ -> F.SSkip in
  let s = seq (s :: List.concat_map (fun (f : func) -> List.map (default (Field_ranges.func_param f)) f.fsig.params) (program_funcs p)
               @ List.concat_map (fun (m : meth) -> List.map (default (Field_ranges.meth_param m)) m.msig.params) (program_meths p)) in
  F.ranges_ok (size ()) (List.rev st.ranges) s && missing = []
[@@warning "-4"]

let touches (fl : flow) (params : param list) (body : stmt list) =
  let found = ref (Field_ranges.returned body <> None || List.exists (fun (q : param) -> Field_ranges.param q.pvar <> None) params) in
  let given k = if fl.given k <> None then found := true in
  List.iter (iter_stmt (fun s ->
      (match s.s with SetField (_, c, f, _) | AugField (_, c, f, _, _) -> if fl.place c f <> None || fl.counter c f <> None then found := true | _ -> ());
      (match s.s with BaseInit (m, _, _) -> List.iter (fun q -> given (Field_ranges.meth_param m q)) m.msig.params | _ -> ());
      List.iter (iter_expr (fun x -> match x.e with
          | Field (_, c, f) -> if fl.place c f <> None || fl.counter c f <> None then found := true
          | Call (callee, args, _) -> List.iter (Option.iter given) (Field_ranges.called callee args); Option.iter given (Field_ranges.result_key callee)
          | _ -> ())) (stmt_exprs s))) body;
  !found
[@@warning "-4"]

(* The bodies that read or store such a field: whether the rules hold in each, and its stores *)
type body = Holds of int * int  (** with so many stores, and arguments and results *) | Leaves | Not_checked  (** it has a `:=`, and stores into none *)

let field_bodies (p : program) : (string * body) list =
  List.filter_map (fun (name, (params : param list), body) ->
      let fl = flow_of () in
      if not (touches fl params body) then None
      else if assigns_inside body then
        Some (name, if List.exists (fun k -> k) (List.map (exists_stmt (fun s -> match s.s with
            | SetField (_, c, f, _) | AugField (_, c, f, _, _) -> fl.place c f <> None || fl.counter c f <> None
            | _ -> false)) body) then Leaves else Not_checked)
      else
        let () = fl.own <- Field_ranges.returned body in
        let found = Ranges.analyse ~fields:Field_ranges.range ~given:Field_ranges.param ~result:Field_ranges.result ~params:(List.map (fun (p : param) -> p.pvar) params) body in
        let _, ok = run ~flow:fl found body true in
        Some (name, if ok then Holds (fl.stores, fl.gifts) else Leaves))
    (let named = List.map (fun (_, name, params, body) -> (name, params, body)) (bodies p) in
     named @ List.filter_map (fun (params, body) -> if List.exists (fun (_, _, b) -> b == body) named then None else Some ("(another body)", params, body)) (Field_ranges.bodies p))
[@@warning "-4"]

let field_report (p : program) : string list * bool =
  let fields = Field_ranges.Keys.cardinal !Field_ranges.proven and counters = Field_ranges.Keys.cardinal !Field_ranges.counters in
  let places = Field_ranges.Keys.cardinal !Field_ranges.params in
  if fields + counters + places = 0 then ([], true)
  else
    let vs = field_bodies p in
    let start = firsts p in
    let bad = List.filter_map (fun (n, v) -> match v with Leaves -> Some (n ^ (if places = 0 then ": A FIELD MAY LEAVE ITS RANGE" else ": A FIELD, A PARAMETER OR A RESULT MAY LEAVE ITS RANGE")) | Holds _ | Not_checked -> None) vs in
    let unseen = List.length (List.filter (fun (_, v) -> v = Not_checked) vs) in
    let s n = if n = 1 then "" else "s" in
    let stores, gifts = List.fold_left (fun (a, b) (_, v) -> match v with Holds (k, n) -> (a + k, b + n) | Leaves | Not_checked -> (a, b)) (0, 0) vs in
    ( Printf.sprintf "int fields: %d with a range, %d counter%s; %d function%s with %d store%s" fields counters (s counters) (List.length vs) (s (List.length vs)) stores (s stores)
      :: (if places = 0 then [] else [ Printf.sprintf "int parameters and results: %d with a range (%d stepped), %d value%s given" places (Field_ranges.Named.cardinal !Field_ranges.stepped) gifts (s gifts) ])
      @ (if unseen = 0 then [] else [ Printf.sprintf "int fields: %d function%s that read%s one with an assignment expression not checked" unseen (s unseen) (if unseen = 1 then "s" else "") ])
      @ (if start then [] else [ "the fields before any store: A FIELD MAY LEAVE ITS RANGE" ]) @ bad,
      start && bad = [] )

(* The control: how many of the fields' ranges, held and settled, the check refuses narrower by one at an end *)
let field_control (p : program) : string list =
  let holds () = snd (field_report p) in
  let try_ settled =
    List.concat_map (fun (((_, c, f) as k), (pl : Field_ranges.place)) ->
        List.filter_map (fun fin ->
            let r = range (if settled then pl.settled else pl.held) in
            if narrower r fin = r then None
            else begin
              field_narrow := Some (k, settled, fin);
              let refused = Fun.protect ~finally:(fun () -> field_narrow := None) (fun () -> not (holds ())) in
              Some (refused, Printf.sprintf "%s.%s %s %s" c f (if settled then "settled" else "held") (match fin with `Lo -> "low" | `Hi -> "high"))
            end) [ `Lo; `Hi ]) (Field_ranges.Keys.bindings !Field_ranges.proven) in
  if not (holds ()) then []
  else
    let places = List.concat_map (fun (((_, f, n) as k), r) ->
        List.filter_map (fun fin ->
            if narrower (range r) fin = range r then None
            else begin
              field_narrow := Some (k, false, fin);
              let refused = Fun.protect ~finally:(fun () -> field_narrow := None) (fun () -> not (holds ())) in
              Some (refused, Printf.sprintf "%s(%s) %s" (Field_ranges.written_name f) n (match fin with `Lo -> "low" | `Hi -> "high"))
            end) [ `Lo; `Hi ]) (Field_ranges.Keys.bindings !Field_ranges.params) in
    let all = try_ false @ try_ true @ places in
    Printf.sprintf "field ranges narrower by one: %d of %d ends refused" (List.length (List.filter fst all)) (List.length all)
    :: List.filter_map (fun (refused, what) -> if refused then None else Some ("passes: " ^ what)) all

