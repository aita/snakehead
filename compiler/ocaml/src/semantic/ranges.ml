(* SPDX-License-Identifier: MIT *)
(* The range rules of SPEC.md 3.3, as docs/design/integers.md section 2 makes them an
   algorithm over the HIR: for every int expression of a function, a range [lo, hi] of exact
   integers, or none with the reason; for every int local, one range for the whole function
   (the hull of its definitions, rules 1 to 3); whether each is held as a machine integer
   (64 or 128 bits) or as the tagged word (2.7); and the conversions of a machine integer to
   a plain int that may allocate.

   The sections of the note are followed as numbered there: bounds (2.1), what has a range by
   itself (2.2), operations (2.3), facts from comparisons (2.4), the range of a local (2.5),
   rule 3's counts (2.6), held as a machine integer (2.7). Where this file had to choose
   what the note leaves open, the choice is said where it is made. *)

open Hir
module A = Syntax.Ast
module B = Syntax.Bigint

(* -- 2.1 bounds -------------------------------------------------------------------- *)

(* A bound: an exact integer, or missing (-inf for a lower bound, +inf for an upper one). *)
type bound = NegInf | Fin of B.t | PosInf

(* A range while it is computed: an expression has a range when both bounds are present
   (is_full). [why] says why it has none (the first operand that has none, or "leaves 128
   bits"); None when it has one. *)
type range = { lo : bound; hi : bound; why : string option }

let zero = Fin B.zero
let one = Fin B.one
let minus_one = Fin B.minus_one
let fin_i n = Fin (B.of_int n)

let cap = B.pow2 127
let cap_lo = B.neg cap
let cap_hi = B.pred cap

let outside x = B.compare x cap_lo < 0 || B.compare x cap_hi > 0

(* Nothing is tracked beyond 128 bits: a bound below -2**127 or above 2**127 - 1 goes
   missing as soon as it is computed. A lower bound goes missing as -inf whichever side it
   leaves on, an upper one as +inf: the range has none either way, and a missing bound is
   then only ever the side it bounds. *)
let cut_lo = function Fin x when outside x -> NegInf | PosInf -> NegInf | b -> b
let cut_hi = function Fin x when outside x -> PosInf | NegInf -> PosInf | b -> b

let is_full r = match (r.lo, r.hi) with Fin _, Fin _ -> true | _ -> false

let leaves_128 = "leaves 128 bits"

let make ?(why = leaves_128) lo hi =
  let lo = cut_lo lo and hi = cut_hi hi in
  { lo; hi; why = (match (lo, hi) with Fin _, Fin _ -> None | _ -> Some why) }

let none why = { lo = NegInf; hi = PosInf; why = Some why }
let point x = make (Fin x) (Fin x)
let of_ints a b = make (Fin a) (Fin b)

(* the reason of the first operand that has no range *)
let result (operands : range list) lo hi =
  match List.find_map (fun r -> r.why) operands with
  | Some why -> make ~why lo hi
  | None -> make lo hi

let bcmp a b =
  match (a, b) with
  | NegInf, NegInf | PosInf, PosInf -> 0
  | NegInf, _ | _, PosInf -> -1
  | _, NegInf | PosInf, _ -> 1
  | Fin x, Fin y -> B.compare x y

let bmin a b = if bcmp a b <= 0 then a else b
let bmax a b = if bcmp a b >= 0 then a else b
let bmins = function [] -> invalid_arg "Ranges.bmins" | x :: r -> List.fold_left bmin x r
let bmaxs = function [] -> invalid_arg "Ranges.bmaxs" | x :: r -> List.fold_left bmax x r
let bneg = function NegInf -> PosInf | PosInf -> NegInf | Fin x -> Fin (B.neg x)
let bsign = function NegInf -> -1 | PosInf -> 1 | Fin x -> B.sign x
let inf_of s = if s < 0 then NegInf else PosInf

(* Arithmetic with a missing bound gives a missing bound. The sums the rules take add two
   lower bounds or two upper ones, so -inf + +inf does not arise. *)
let badd a b =
  match (a, b) with
  | Fin x, Fin y -> Fin (B.add x y)
  | (NegInf | PosInf), Fin _ -> a
  | Fin _, (NegInf | PosInf) -> b
  | NegInf, NegInf -> NegInf
  | PosInf, PosInf -> PosInf
  | _ -> invalid_arg "Ranges.badd: -inf + inf"

(* 0 times anything is 0 *)
let bmul a b =
  match (a, b) with
  | Fin x, Fin y -> Fin (B.mul x y)
  | _ ->
    let s = bsign a * bsign b in
    if s = 0 then zero else inf_of s

(* the floor quotient, b not 0; a quotient by a missing bound is 0, or -1 when the signs
   differ *)
let bfdiv a b =
  match (a, b) with
  | Fin x, Fin y -> Fin (B.fdiv x y)
  | _, (NegInf | PosInf) -> if bsign a = 0 || bsign a = bsign b then zero else minus_one
  | (NegInf | PosInf), Fin _ -> inf_of (bsign a * bsign b)

let hull a b = result [ a; b ] (bmin a.lo b.lo) (bmax a.hi b.hi)

(* What two ranges of one value say together; code that cannot run may leave nothing: the second then *)
let meet a b =
  let lo = bmax a.lo b.lo and hi = bmin a.hi b.hi in
  if bcmp lo hi > 0 then b else { lo; hi; why = (match (lo, hi) with Fin _, Fin _ -> None | _ -> if a.why <> None then a.why else b.why) }

let within lo hi r =
  match (r.lo, r.hi) with Fin l, Fin h -> B.compare l lo >= 0 && B.compare h hi <= 0 | _ -> false

let i64_lo = B.neg (B.pow2 63)
let i64_hi = B.pred (B.pow2 63)

(* The values an int of the mode's fixed size has *)
let int_lo () = if Syntax.Int_mode.narrow () then B.neg (B.pow2 31) else i64_lo
let int_hi () = if Syntax.Int_mode.narrow () then B.pred (B.pow2 31) else i64_hi

(* The result of an operation that may pass its operands' bounds. An int of a fixed size wraps
   modulo 2**N (SPEC.md 3.3): one that is not proven inside N bits may be any int, and not even
   half of what the rule says holds. *)
let wrapping r =
  if !Syntax.Int_mode.bigint || within (int_lo ()) (int_hi ()) r then r
  else none (Option.value r.why ~default:(Printf.sprintf "it may leave %d bits, where an int wraps (int = %d)" (Syntax.Int_mode.word_bits ()) (Syntax.Int_mode.word_bits ())))

(* -- 2.3 operations (rule 2) --------------------------------------------------------- *)

let add a b = result [ a; b ] (badd a.lo b.lo) (badd a.hi b.hi)
let sub a b = result [ a; b ] (badd a.lo (bneg b.hi)) (badd a.hi (bneg b.lo))

let corners f a b =
  let xs = [ f a.lo b.lo; f a.lo b.hi; f a.hi b.lo; f a.hi b.hi ] in
  result [ a; b ] (bmins xs) (bmaxs xs)

let mul a b = corners bmul a b
let neg a = wrapping (result [ a ] (bneg a.hi) (bneg a.lo))

let abs_ a =
  wrapping (
    if bsign a.lo >= 0 then a
    else if bsign a.hi <= 0 then result [ a ] (bneg a.hi) (bneg a.lo)
    else result [ a ] zero (bmax (bneg a.lo) a.hi))

(* b split into its part below 0 and its part above 0 (0 itself raises) *)
let floordiv a b =
  let parts =
    (if bcmp b.lo minus_one <= 0 then [ (b.lo, bmin b.hi minus_one) ] else [])
    @ if bcmp b.hi one >= 0 then [ (bmax b.lo one, b.hi) ] else []
  in
  match parts with
  | [] -> none "it divides by zero whenever it runs"
  | _ ->
    let qs = List.concat_map (fun (l, h) -> [ bfdiv a.lo l; bfdiv a.lo h; bfdiv a.hi l; bfdiv a.hi h ]) parts in
    result [ a; b ] (bmins qs) (bmaxs qs)

(* For %, & | ^ the formulas are the rule, not their exactness (2.3). *)
let modulo a b =
  match (a, b) with
  | { lo = Fin al; hi = Fin ah; _ }, { lo = Fin m; hi = Fin m'; _ }
    when B.equal m m' && (not (B.is_zero m)) && B.equal (B.fdiv al m) (B.fdiv ah m) ->
    make (Fin (B.fmod al m)) (Fin (B.fmod ah m))
  | _ when bsign b.lo > 0 ->
    if bsign a.lo >= 0 && bcmp a.hi b.lo < 0 then a
    else if bsign a.lo >= 0 then result [ a; b ] zero (bmin a.hi (badd b.hi minus_one))
    else result [ b ] zero (badd b.hi minus_one)
  | _ when bsign b.hi < 0 ->
    if bsign a.hi <= 0 && bcmp a.lo b.hi > 0 then a
    else if bsign a.hi <= 0 then result [ a; b ] (bmax a.lo (badd b.lo one)) zero
    else result [ b ] (badd b.lo one) zero
  | _ -> result [ b ] (bmin zero (badd b.lo one)) (bmax zero (badd b.hi minus_one))

(* P: the smallest power of two with -P <= min(lo(a), lo(b), 0) and max(hi(a), hi(b), 0) <=
   P - 1; missing when a bound is *)
let pow2_above a b =
  match (bmins [ a.lo; b.lo; zero ], bmaxs [ a.hi; b.hi; zero ]) with
  | Fin l, Fin h ->
    let m = B.max (B.neg l) (B.succ h) in
    if B.compare m B.one <= 0 then Fin B.one else Fin (B.pow2 (B.bit_length (B.pred m)))
  | _ -> PosInf

let nonneg r = bsign r.lo >= 0

let bitand a b =
  if nonneg a && nonneg b then result [ a; b ] zero (bmin a.hi b.hi)
  else if nonneg a then result [ a ] zero a.hi
  else if nonneg b then result [ b ] zero b.hi
  else if is_full a && is_full b then
    let p = pow2_above a b in
    make (bneg p) (badd p minus_one)
  else result [ a; b ] NegInf PosInf

let bitor_xor ~xor a b =
  let p = pow2_above a b in
  if nonneg a && nonneg b then result [ a; b ] (if xor then zero else bmax a.lo b.lo) (badd p minus_one)
  else if is_full a && is_full b then make (bneg p) (badd p minus_one)
  else result [ a; b ] NegInf PosInf

(* Powers of two are taken up to 2**256: beyond, a nonzero finite bound times one leaves 128
   bits anyway, and a finite bound shifted right by one is 0 or -1. *)
let shift_cap = 256

let shl_b x k =
  match (x, k) with
  | Fin x', _ when B.is_zero x' -> zero
  | (NegInf | PosInf), _ -> x
  | Fin x', Fin k' -> (
    match B.to_int k' with Some k when k <= shift_cap -> Fin (B.shift_left x' k) | _ -> inf_of (B.sign x'))
  | Fin x', _ -> inf_of (B.sign x')

(* by a missing count a bound becomes 0, or -1 if negative *)
let shr_b x k =
  match (x, k) with
  | _, PosInf -> if bsign x < 0 then minus_one else zero
  | (NegInf | PosInf), _ -> x
  | Fin x', Fin k' -> (
    match B.to_int k' with
    | Some k when k <= shift_cap -> Fin (B.shift_right x' k)
    | _ -> if B.sign x' < 0 then minus_one else zero)
  | Fin _, NegInf -> invalid_arg "Ranges.shr_b"

(* a negative count raises: the range is the cases that do not *)
let shift ~left a n =
  if bsign n.hi < 0 then none "its shift count is negative whenever it runs"
  else
    let k = bmax n.lo zero in
    let f = if left then shl_b else shr_b in
    let xs = [ f a.lo k; f a.lo n.hi; f a.hi k; f a.hi n.hi ] in
    result [ a; n ] (bmins xs) (bmaxs xs)

(* x ** n, n >= 0 *)
let pow_b x (n : int64) =
  let odd = Int64.logand n 1L = 1L in
  match x with
  | NegInf -> if odd then NegInf else PosInf
  | PosInf -> PosInf
  | Fin x' ->
    if B.is_zero x' then zero
    else if B.equal x' B.one then one
    else if B.equal x' B.minus_one then if odd then minus_one else one
    else if Int64.compare n 1_000_000L > 0 || (B.bit_length x' - 1) * Int64.to_int n > 2 * shift_cap then
      inf_of (if B.sign x' < 0 && odd then -1 else 1)
    else Fin (B.pow x' (Int64.to_int n))

let power a (n : int64) =
  if n = 0L then point B.one
  else
    let pl = pow_b a.lo n and ph = pow_b a.hi n in
    if Int64.logand n 1L = 1L then result [ a ] pl ph
    else if bsign a.lo < 0 && bsign a.hi > 0 then result [ a ] zero (bmax pl ph)
    else result [ a ] (bmin pl ph) (bmax pl ph)

let min_ a b = result [ a; b ] (bmin a.lo b.lo) (bmin a.hi b.hi)
let max_ a b = result [ a; b ] (bmax a.lo b.lo) (bmax a.hi b.hi)

let binop (op : A.binop) a b ~exponent =
  match op with
  | A.Add -> wrapping (add a b)
  | A.Sub -> wrapping (sub a b)
  | A.Mult -> wrapping (mul a b)
  | A.FloorDiv -> wrapping (floordiv a b)   (* -2**63 // -1 *)
  | A.Mod -> modulo a b
  | A.BitAnd -> bitand a b
  | A.BitOr -> bitor_xor ~xor:false a b
  | A.BitXor -> bitor_xor ~xor:true a b
  | A.LShift -> wrapping (shift ~left:true a b)
  | A.RShift -> shift ~left:false a b
  | A.Pow -> (
    match exponent with
    | Some n when Int64.compare n 0L >= 0 -> wrapping (power a n)
    | _ -> none "its exponent is not a constant")
  | A.Div | A.MatMult -> none "not an int operation"

(* -- 2.2 what has a range by itself (rule 1) -------------------------------------------- *)

let fixed_bounds (f : fixed) =
  let p k = B.pow2 k in
  match f with
  | I8 -> Some (B.neg (p 7), B.pred (p 7))
  | I16 -> Some (B.neg (p 15), B.pred (p 15))
  | I32 -> Some (B.neg (p 31), B.pred (p 31))
  | I64 -> Some (B.neg (p 63), B.pred (p 63))
  | U8 -> Some (B.zero, B.pred (p 8))
  | U16 -> Some (B.zero, B.pred (p 16))
  | U32 -> Some (B.zero, B.pred (p 32))
  | U64 -> Some (B.zero, B.pred (p 64))
  | F32 | F64 -> None

(* the range a type gives every value of it: a fixed-width integer, a bool, a Literal of ints *)
let type_range (t : ty) : range option =
  match t with
  | TBool -> Some (of_ints B.zero B.one)
  | TFixed f -> Option.map (fun (l, h) -> of_ints l h) (fixed_bounds f)
  | TLiteral (_, lits) -> (
    let vals = List.map (function LInt n -> Some (B.of_int64 n) | LBool b -> Some (if b then B.one else B.zero) | LStr _ | LEnum _ -> None) lits in
    match vals with
    | [] -> None
    | _ when List.exists Option.is_none vals -> None
    | v :: rest ->
      let v = Option.get v in
      let lo, hi = List.fold_left (fun (l, h) x -> let x = Option.get x in (B.min l x, B.max h x)) (v, v) rest in
      Some (of_ints lo hi))
  | _ -> None

let is_int_ty (t : ty) = match t with TInt -> true | TLiteral (TInt, _) -> true | _ -> false

(* 2**48: the bound of len() (point 5) and of a loop over a container (2.6). An element takes a byte of the heap at
   least, and a heap reserves less than that many (space_bytes, checked where the runtime is compiled: core.hpp), so
   that an index times what a step takes (i * 8, i * width) is still a small int. *)
let len_bound = B.pow2 Relations.len_bits

(* -- 2.7 held as a machine integer ------------------------------------------------------ *)

type held = H64 | H128 | Tagged

let small_lo = B.neg (B.pow2 62)
let small_hi = B.pred (B.pow2 62)

let width r = if not (is_full r) then Tagged else if within i64_lo i64_hi r then H64 else H128

(* the small range, -2**62 to 2**62 - 1: a machine integer inside it is encoded by a shift *)
let in_small r = within small_lo small_hi r

(* the ints that a float holds exactly *)
let in_double r = within (B.neg (B.pow2 53)) (B.pow2 53) r

(* A selection (min, max, a conditional expression, a read) gives one of its operands back:
   held as a machine integer only if every operand it can give back is. *)
let selection r hs = if List.for_all (fun h -> h <> Tagged) hs then width r else Tagged

(* -- 2.4 facts ---------------------------------------------------------------------- *)

type op = Lt | Le | Gt | Ge | Eq

(* v op e: [fv] is v's id; the bounds of e where the comparison stands; [fvars]: v and the
   locals that occur in e, any definition of which drops the fact *)
type fact = { fv : int; fop : op; flo : bound; fhi : bound; fvars : int list }

let opposite = function Lt -> Some Ge | Le -> Some Gt | Gt -> Some Le | Ge -> Some Lt | Eq -> None
let turned = function Lt -> Gt | Le -> Ge | Gt -> Lt | Ge -> Le | Eq -> Eq

let drop vid facts = List.filter (fun f -> f.fv <> vid && not (List.mem vid f.fvars)) facts
let drop_all vids facts = List.filter (fun f -> not (List.exists (fun v -> f.fv = v || List.mem v f.fvars) vids)) facts

(* the range of a read of local [vid], cut by the facts in force. A cut that leaves nothing
   (the read cannot run) leaves the range as it was. *)
let cut_by facts vid r =
  let lo, hi =
    List.fold_left (fun (lo, hi) f ->
        if f.fv <> vid then (lo, hi)
        else
          match f.fop with
          | Lt -> (lo, bmin hi (badd f.fhi minus_one))
          | Le -> (lo, bmin hi f.fhi)
          | Gt -> (bmax lo (badd f.flo one), hi)
          | Ge -> (bmax lo f.flo, hi)
          | Eq -> (bmax lo f.flo, bmin hi f.fhi)) (r.lo, r.hi) facts
  in
  if bcmp lo hi > 0 then r
  else match (lo, hi) with Fin _, Fin _ -> { lo; hi; why = None } | _ -> { lo; hi; why = r.why }

(* a local facts can be about: an int, no closure assigns it, not a module variable *)
let factable (v : var) = v.vty = TInt && (not v.boxed) && v.vglobal = None

let locals_in (x : expr) =
  fold_expr (fun acc (y : expr) -> match y.e with Local v -> v.vid :: acc | _ -> acc) [] x

(* -- statements: what a block defines, whether it leaves -------------------------------- *)

let defined_vars (b : stmt list) : var list =
  List.concat_map (fold_stmt (fun acc (s : stmt) ->
      match s.s with
      | Assign (v, _) | AugLocal (v, _, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> v :: acc
      | Unpack (vs, _) -> vs @ acc
      | With (_, Some v, _, _, _) | Yield (_, Some v) | YieldFrom (_, Some v) | Await (_, Some v) -> v :: acc
      | Try (_, hs, _, _) -> List.concat_map (fun h -> Option.to_list h.hvar @ Option.to_list h.hunbind) hs @ acc
      | _ -> acc) []) b

let defined_ids b = List.map (fun v -> v.vid) (defined_vars b)

(* a block always leaves when its last statement is a return, a raise, a break, a continue,
   a failed assert, or an if both of whose blocks do (2.4) *)
let rec leaves (b : stmt list) =
  match List.rev b with
  | [] -> false
  | s :: _ -> (
    match s.s with
    | Return _ | Raise _ | Break | Continue -> true
    | ExprStmt { e = Call (Builtin { bk = AssertFail; _ }, _, _); _ } -> true
    | If (_, a, b) -> leaves a && leaves b
    | _ -> false)

(* a break of this loop in its body (not of a loop inside it) *)
let rec has_break (b : stmt list) =
  List.exists (fun (s : stmt) ->
      match s.s with
      | Break -> true
      | While _ | ForRange _ | ForList _ | ForIter _ -> false
      | _ -> List.exists has_break (stmt_blocks s)) b

(* -- the walk ----------------------------------------------------------------------- *)

(* a definition of an analysed local (2.5's table) *)
type dkind =
  | Base
  | Aug of A.binop * range * B.t option  (** v op= e: e's range, the count (2.6; None: not finite) *)

type def = {
  dline : int;
  dtext : string;
  dkind : dkind;
  drange : range;
  dheld : bool;  (** what it stores is a machine integer *)
  dplain : bool;  (** it stores a tagged int of the small range, read from a local or from bytes, or one of two: a shift makes it one *)
  ddeps : int list;  (** 2.5's graph: the locals it depends on *)
  dvars : int list;  (** the locals its own expressions read *)
  dopaque : bool;  (** a row of 2.5's table that gives none whatever it reads (an unpacking, a with) *)
}

(* a loop around the statement being walked: its body, the position in it of the statement
   that holds the one walked, its bound (2.6; None: none), and the locals of its range()
   bounds *)
type frame = { fbody : stmt array; mutable fpos : int; fcount : B.t option; fbvars : int list }

type info = { range : range; held : held }

type st = {
  env : (int, range) Hashtbl.t;  (** the settled locals' ranges *)
  lheld : (int, unit) Hashtbl.t;  (** the locals held as machine integers *)
  locals : (int, var) Hashtbl.t;  (** the analysed locals: int, not a parameter, not boxed, not global *)
  params : (int, unit) Hashtbl.t;
  defs : (int, def list) Hashtbl.t;  (** this walk's definitions, last first *)
  mutable frames : frame list;  (** innermost first *)
  report : bool;
  exprs : (loc, (expr * info) list) Hashtbl.t;
  augs : (int, stmt * info) Hashtbl.t;
  mutable reads : (expr * info) list;  (** reads cut by facts, for the report *)
  mutable convs : (expr * range) list;
  text : loc -> string;
  mutable unsure : int list;  (** the locals a := in the statement walked binds: no facts about them *)
  fields : cls -> field -> range option;  (** a field's range over the whole program (Field_ranges), where it is asked for *)
  given : var -> range option;  (** ... and a parameter's: a machine integer then *)
  result : callee -> range option;  (** ... and a call's *)
}

let no_fields (_ : cls) (_ : field) : range option = None
let no_given (_ : var) : range option = None
let no_result (_ : callee) : range option = None

let new_st ?(report = false) ?(fields = no_fields) ?(given = no_given) ?(result = no_result) ~text () =
  { env = Hashtbl.create 16; lheld = Hashtbl.create 16; locals = Hashtbl.create 16; params = Hashtbl.create 8;
    defs = Hashtbl.create 16; frames = []; report; exprs = Hashtbl.create 64; augs = Hashtbl.create 16; reads = [];
    convs = []; text; unsure = []; fields; given; result }

let record st (x : expr) i =
  if st.report then
    Hashtbl.replace st.exprs x.loc ((x, i) :: List.filter (fun (y, _) -> y != x) (Option.value (Hashtbl.find_opt st.exprs x.loc) ~default:[]))

let quote st (x : expr) = "`" ^ st.text x.loc ^ "`"

(* a machine integer that goes where a plain int is: recorded when its range is not inside
   the small range (2.7) *)
let converts st (x : expr) (i : info) =
  if st.report && !Syntax.Int_mode.bigint && is_int_ty x.ty && i.held <> Tagged && not (in_small i.range) then st.convs <- (x, i.range) :: st.convs

let const_exponent (b : expr) =
  match Types.const_value b with Some n when Types.const_exact b -> Some n | _ -> None

let enum_int (en : enum_) i =
  match List.nth_opt en.members i with Some (_, EInt n) -> Some (B.of_int64 n) | _ -> None

(* The range [r] cut by the constant bounds relations between values give (Relations,
   docs/design/relations.md): true of the value whatever the rules here know, so the two are
   intersected; an empty one (code that cannot run) is left as it was. *)
let cut_related (lo, hi) (r : range) =
  let lo = match lo with Some n -> bmax r.lo (fin_i n) | None -> r.lo and hi = match hi with Some n -> bmin r.hi (fin_i n) | None -> r.hi in
  if bcmp lo hi > 0 then r else { lo; hi; why = (match (lo, hi) with Fin _, Fin _ -> None | _ -> r.why) }

(* the same for an augmented assignment [s]: its local's old value or its result *)
let cut_aug (s : stmt) which (r : range) =
  match Hashtbl.find_opt Relations.aug_bounds s.id with
  | None -> r
  | Some (old, new_) ->
    let cut = cut_related (match which with `Old -> old | `New -> new_) r in
    if bcmp cut.lo r.lo <> 0 || bcmp cut.hi r.hi <> 0 then Hashtbl.replace Relations.narrowed_aug (s.id, which) ();
    cut

let related st (x : expr) (i : info) =
  match Relations.Phys.find_opt Relations.expr_bounds x with
  | Some b when x.ty = TInt ->
    let r = cut_related b i.range in
    if bcmp r.lo i.range.lo = 0 && bcmp r.hi i.range.hi = 0 then i
    else begin
      Relations.Phys.replace Relations.narrowed x ();
      let held = match x.e with
        | Arith _ | Neg _ -> width r
        | _ -> if i.held = Tagged then Tagged else width r in
      let i = { range = r; held } in
      (match x.e with Local _ when st.report -> st.reads <- (x, i) :: List.filter (fun (y, _) -> y != x) st.reads | _ -> ());
      i
    end
  | _ -> i

let rec ev st facts (x : expr) : info =
  let i = related st x (ev_ st facts x) in
  if is_int_ty x.ty then record st x i;
  i

(* an operand that goes where a plain int is *)
and ev_conv st facts (x : expr) =
  let i = ev st facts x in
  converts st x i;
  i

and ev_ st facts (x : expr) : info =
  let fixed r = { range = r; held = width r } in
  let by_type () =
    match type_range x.ty with
    | Some r -> fixed r
    | None -> { range = none (no_rule st x); held = Tagged }
  in
  let runtime_name = function
    | Call (Builtin { bk = Runtime; info = { bcall = CFunc n; _ } }, args, _) -> Some (n, args)
    | _ -> None
  in
  match x.e with
  | Int n -> fixed (point (B.of_int64 n))
  | BigInt n -> fixed (point n)
  | Const { kvalue = { e = BigInt n; _ }; _ } -> fixed (point n)
  | Bool b -> fixed (point (if b then B.one else B.zero))
  | Const k when is_int_ty x.ty && k.kint <> None && k.kruntime = None ->
    (* a module constant folded to an int: its value, computed exactly *)
    let q = new_st ~text:st.text () in
    let i = ev_ q [] k.kvalue in
    if is_full i.range then fixed i.range else { range = none ("`" ^ k.kname ^ "` is not a constant of 128 bits"); held = Tagged }
  | Local v -> read st facts x v
  | (Arith _ | Neg _) when is_int_ty x.ty && (not !Syntax.Int_mode.bigint) && Types.const_value x <> None ->
    (* a constant expression, folded as it wraps *)
    List.iter (fun y -> ignore (ev st facts y)) (children x);
    fixed (point (B.of_int64 (Option.get (Types.const_value x))))
  | Arith (op, a, b) when is_int_ty x.ty ->
    let ra = ev st facts a and rb = ev st facts b in
    let r = binop op ra.range rb.range ~exponent:(if op = A.Pow then const_exponent b else None) in
    fixed r
  | Neg a when is_int_ty x.ty -> fixed (neg (ev st facts a).range)
  | Call (Builtin { bk = Len; _ }, args, _) ->
    List.iter (fun a -> ignore (ev st facts a)) args;
    fixed (of_ints B.zero len_bound)
  | Call (Builtin { bk = Ord; _ }, args, _) ->
    (* a code point: [0, 0x10FFFF] *)
    List.iter (fun a -> ignore (ev st facts a)) args;
    fixed (of_ints B.zero (B.of_int64 0x10FFFFL))
  | Call (Builtin { bk = PowMod; _ }, [ a; n; m ], _) ->
    ignore (ev st facts a);
    ignore (ev st facts n);
    (* as a % m of an a without a range *)
    fixed (modulo (none "") (ev st facts m).range)
  | Call (Builtin { bk = EnumValue; _ }, [ ({ e = EnumMember (en, i); _ } as m) ], _) when is_int_ty x.ty -> (
    ignore (ev st facts m);
    match enum_int en i with Some n -> fixed (point n) | None -> by_type ())
  | Call (Builtin { bk = WrapFixed _ | StoreFixed _; _ }, args, _) ->
    List.iter (fun a -> ignore (ev st facts a)) args;
    by_type ()
  | _ when (match runtime_name x.e with Some ("snakehead::Int", [ { ty = TBool; _ } ]) -> true | _ -> false) ->
    (* a bool as an int: [0, 1], a new int *)
    (match runtime_name x.e with Some (_, args) -> List.iter (fun a -> ignore (ev st facts a)) args | None -> ());
    fixed (of_ints B.zero B.one)
  | _ when (match runtime_name x.e with
      | Some (("snakehead::structs::read_uint" | "snakehead::structs::read_int"), [ _; _; { e = Int n; _ }; _ ]) ->
        Int64.to_int n < 8 && not (Syntax.Int_mode.narrow () && n > 2L)
      | _ -> false) -> (
    (* so many bytes read as an int *)
    match runtime_name x.e with
    | Some (name, ([ _; _; { e = Int n; _ }; _ ] as args)) ->
      List.iter (fun a -> ignore (ev st facts a)) args;
      let bits = 8 * Int64.to_int n in
      if name = "snakehead::structs::read_uint" then fixed (of_ints B.zero (B.sub (B.pow2 bits) B.one))
      else fixed (of_ints (B.neg (B.pow2 (bits - 1))) (B.sub (B.pow2 (bits - 1)) B.one))
    | _ -> assert false)
  | _ when (match runtime_name x.e with Some ("snakehead::abs_int", [ _ ]) -> true | _ -> false) -> (
    match runtime_name x.e with Some (_, [ a ]) -> fixed (abs_ (ev st facts a).range) | _ -> assert false)
  | _ when (match runtime_name x.e with
      | Some (("snakehead::min_of<snakehead::Int>" | "snakehead::max_of<snakehead::Int>"), [ _; _ ]) -> true
      | _ -> false) -> (
    match runtime_name x.e with
    | Some (n, [ a; b ]) ->
      let ia = ev st facts a and ib = ev st facts b in
      let r = (if n = "snakehead::min_of<snakehead::Int>" then min_ else max_) ia.range ib.range in
      let held = selection r [ ia.held; ib.held ] in
      if held = Tagged then (converts st a ia; converts st b ib);
      { range = r; held }
    | _ -> assert false)
  | Widen y -> (
    let i = ev st facts y in
    match type_range y.ty with
    | Some r -> fixed r
    | None when is_int_ty y.ty -> i   (* int(x) of a fixed-width x: the int read again *)
    | None -> by_type ())
  | IfExp (c, a, b) ->
    let h, f = cond st facts c in
    let ia = ev st (h @ facts) a and ib = ev st (f @ facts) b in
    if is_int_ty x.ty then begin
      let r = hull ia.range ib.range in
      let held = selection r [ ia.held; ib.held ] in
      if held = Tagged then (converts st a ia; converts st b ib);
      { range = r; held }
    end
    else by_type ()
  | Comp (b, v) ->
    ignore (walk_block st facts b);
    (* (what a comprehension's loops made; an assignment expression's is by its type) *)
    if is_int_ty x.ty && Names.is_hidden v.vname && not (Names.holds_operand v.vname) then ev st [] (mk (Local v) v.vty x.loc) else by_type ()
  | Compare _ | Chain _ | And _ | Or _ | Not _ ->
    ignore (cond st facts x);
    by_type ()
  | Index (l, i) ->
    ignore (ev st facts l);
    ignore (ev st facts i);   (* an index is read as one: no conversion *)
    (match l.ty with
     | (TBytes | TByteArray) when is_int_ty x.ty -> { range = of_ints B.zero (B.of_int 255); held = Tagged }
     | _ -> by_type ())
  | ToFloat y ->
    ignore (ev st facts y);
    by_type ()
  | Field (o, c, f) ->
    ignore (ev st facts o);
    (match (if x.ty = TInt && f.fty = TInt then st.fields c f else None) with Some r -> fixed r | None -> by_type ())
  | _ ->
    List.iter (fun y -> ignore (ev_conv st facts y)) (children x);
    (match (match x.e with Call (callee, _, _) when x.ty = TInt -> st.result callee | _ -> None) with Some r -> fixed r | None -> by_type ())

(* why an int expression that no rule covers has no range (rule 4) *)
and no_rule st (x : expr) =
  let q = quote st x in
  match x.e with
  | Field _ -> q ^ " is a field of plain int"
  | Index _ -> q ^ " is an element of plain int"
  | Call ((Func _ | Generic _ | Method _ | GenericMethod _ | Super _ | Ctor _), _, _) | CallValue _ ->
    q ^ " is a call's result of plain int"
  | Call (Builtin { bk = EnumValue; _ }, _, _) -> q ^ " is the value of an IntEnum, not of a member named"
  | Call (Builtin _, _, _) -> q ^ " is a built-in's result, which no rule gives a range"
  | Const _ -> q ^ " is a module variable of plain int"
  | UnionGet _ | UnionCast _ | NarrowedAs _ | NotNone _ -> q ^ " is an int out of a union"
  | _ -> q ^ " has no rule that gives it a range"

and read st facts (x : expr) (v : var) : info =
  match type_range v.vty with
  | Some r -> { range = r; held = width r }
  | None when not (is_int_ty x.ty) -> { range = none ""; held = Tagged }
  | None ->
    let name = "`" ^ v.vname ^ "`" in
    let base, machine =
      if v.vglobal <> None then (none (name ^ " is a module variable"), false)
      else if v.boxed then (none (name ^ " is shared with a closure that assigns it"), false)
      else if Hashtbl.mem st.params v.vid then (match st.given v with Some r -> (r, true) | None -> (none (name ^ " is a parameter of plain int"), false))
      else
        match Hashtbl.find_opt st.env v.vid with
        | Some r -> (r, Hashtbl.mem st.lheld v.vid)
        | None when Hashtbl.mem st.locals v.vid -> (none (name ^ " has no range"), false)
        | None -> (none (name ^ " is a local of the enclosing function"), false)
    in
    let r = if factable v then cut_by facts v.vid base else base in
    let i = { range = r; held = (if machine then width r else Tagged) } in
    if st.report && (bcmp r.lo base.lo <> 0 || bcmp r.hi base.hi <> 0) then st.reads <- (x, i) :: st.reads;
    i

(* The facts of a condition: those where it holds, those where it does not (2.4). Its
   operands are evaluated where they stand: the second operand of `and` under the facts of the
   first holding, of `or` under those of the first not holding. *)
and cond st facts (c : expr) : fact list * fact list =
  match c.e with
  | Compare (op, a, b) ->
    let ia = ev st facts a and ib = ev st facts b in
    pair_facts st op a ia b ib
  | Chain (xs, ops) ->
    let is = List.map (fun y -> (y, ev st facts y)) xs in
    let rec pairs acc = function
      | (a, ia) :: ((b, ib) :: _ as rest), op :: ops ->
        let h, _ = pair_facts st op a ia b ib in
        pairs (acc @ h) (rest, ops)
      | _ -> acc
    in
    (pairs [] (is, ops), [])
  | And xs ->
    let holds = List.fold_left (fun acc y -> let h, _ = cond st (acc @ facts) y in acc @ h) [] xs in
    (holds, [])
  | Or xs ->
    let fails = List.fold_left (fun acc y -> let _, f = cond st (acc @ facts) y in acc @ f) [] xs in
    ([], fails)
  | Not y ->
    let h, f = cond st facts y in
    (f, h)
  | _ ->
    ignore (ev st facts c);
    ([], [])

and pair_facts st op (a : expr) ia (b : expr) ib =
  let rel = match op with A.Lt -> Some Lt | A.LtE -> Some Le | A.Gt -> Some Gt | A.GtE -> Some Ge | A.Eq -> Some Eq | A.NotEq -> Some Eq | _ -> None in
  let side (x : expr) o (other : expr) (io : info) =
    match x.e with
    | Local v when factable v && (is_int_ty other.ty || type_range other.ty <> None) ->
      [ { fv = v.vid; fop = o; flo = io.range.lo; fhi = io.range.hi; fvars = v.vid :: locals_in other } ]
    | _ -> []
  in
  let facts o = drop_all st.unsure (side a o b ib @ side b (turned o) a ia) in
  match (op, rel) with
  | A.NotEq, Some o -> ([], facts o)
  | _, Some o -> (facts o, match opposite o with Some p -> facts p | None -> [])
  | _, None -> ([], [])

(* -- statements ---------------------------------------------------------------------- *)

and define ?(opaque = false) ?(plain = false) st facts (v : var) (s : stmt) kind (r : range) held deps =
  if Hashtbl.mem st.locals v.vid then begin
    let fdeps = List.concat_map (fun f -> f.fvars) facts in
    let d = { dline = s.sloc.line; dtext = st.text s.sloc; dkind = kind; drange = r; dheld = held; dplain = plain; ddeps = deps @ fdeps; dvars = deps; dopaque = opaque } in
    Hashtbl.replace st.defs v.vid (d :: Option.value (Hashtbl.find_opt st.defs v.vid) ~default:[])
  end

(* a definition that gives none for a plain int, the type's range for a fixed-width one *)
and define_opaque ?(deps = []) st facts (v : var) s why =
  let r = match type_range v.vty with Some r -> r | None -> none ("`" ^ v.vname ^ "` is " ^ why) in
  define ~opaque:true st facts v s Base r false deps

(* 2.6: walk outward from the statement through the loops around it *)
and count_of st (v : var) =
  let rec go acc = function
    | [] -> Some acc
    | f :: outer ->
      let reset = ref false in
      for i = 0 to f.fpos - 1 do
        match f.fbody.(i).s with Assign (w, _) when w.vid = v.vid -> reset := true | _ -> ()
      done;
      if !reset then Some acc
      else match f.fcount with None -> None | Some c -> go (B.mul acc c) outer
  in
  go B.one st.frames

and walk_block st facts (b : stmt list) = List.fold_left (walk_stmt st) facts b

and walk_loop st facts frame (b : stmt list) =
  st.frames <- frame :: st.frames;
  (* the facts flow from statement to statement, as in any block *)
  ignore (List.fold_left (fun (i, facts) s -> frame.fpos <- i; (i + 1, walk_stmt st facts s)) (0, facts) b);
  st.frames <- List.tl st.frames

(* A local that a `:=` in the statement binds: no fact about it holds in the statement or after
   it, whose operands may stand on either side of the binding. *)
and walk_stmt st facts (s : stmt) : fact list =
  let bound =
    List.concat_map (List.concat_map (fold_stmt (fun acc (s : stmt) -> match s.s with
        | Assign (v, _) when factable v -> v.vid :: acc
        | _ -> acc) [])) (List.concat_map comp_blocks (stmt_exprs s)) in
  if bound = [] then walk_stmt_ st facts s
  else begin
    let saved = st.unsure in
    st.unsure <- bound @ saved;
    let facts = Fun.protect ~finally:(fun () -> st.unsure <- saved) (fun () -> walk_stmt_ st (drop_all bound facts) s) in
    drop_all bound facts
  end

and walk_stmt_ st facts (s : stmt) : fact list =
  match s.s with
  | Assign (v, e) ->
    let i = ev st facts e in
    if not (Hashtbl.mem st.lheld v.vid) then converts st e i;
    let plain = i.held = Tagged && is_full i.range && in_small i.range && (match e.e with Local _ | Index _ | IfExp _ -> true | _ -> false) in
    define ~plain st facts v s Base i.range (i.held <> Tagged) (locals_in e);
    drop v.vid facts
  | AugLocal (v, op, e) ->
    let ie = ev st facts e in
    if Hashtbl.mem st.locals v.vid then begin
      let iv = read { st with report = false } facts { e = Local v; ty = v.vty; loc = s.sloc } v in
      let iv = { iv with range = cut_aug s `Old iv.range } in
      let r = binop op iv.range ie.range ~exponent:(if op = A.Pow then const_exponent e else None) in
      let r = cut_aug s `New r in
      let count = count_of st v in
      let bvars = List.concat_map (fun f -> f.fbvars) st.frames in
      define st facts v s (Aug (op, ie.range, count)) r true ((v.vid :: locals_in e) @ bvars);
      if st.report then begin
        (* the value it stores: the operation's, within the local's own range *)
        let r, held =
          match Hashtbl.find_opt st.env v.vid with
          | Some lr when is_full lr ->
            let lo = bmax r.lo lr.lo and hi = bmin r.hi lr.hi in
            let r = if bcmp lo hi > 0 then lr else make lo hi in
            (r, if Hashtbl.mem st.lheld v.vid then width lr else Tagged)
          | _ -> (r, Tagged)
        in
        Hashtbl.replace st.augs s.id (s, { range = r; held })
      end
    end
    else if is_int_ty v.vty then begin
      (* a parameter, a module variable, a boxed local: its operation has the operand's none *)
      let iv = read { st with report = false } facts { e = Local v; ty = v.vty; loc = s.sloc } v in
      if st.report then begin
        let r = binop op iv.range ie.range ~exponent:None in
        let r = cut_aug s `New r in
        Hashtbl.replace st.augs s.id (s, { range = r; held = Tagged })
      end
    end;
    drop v.vid facts
  | Unpack (vs, { e = TupleLit xs; _ }) when List.length vs = List.length xs ->
    (* `a, b = x, y`: each target takes its own item, evaluated before any is stored; a target
       is held tagged *)
    let is = List.map (fun x -> (x, ev st facts x)) xs in
    List.iter2 (fun (v : var) ((x : expr), i) ->
        if is_int_ty x.ty then begin converts st x i; define st facts v s Base i.range false (locals_in x) end
        else define_opaque ~deps:(locals_in x) st facts v s "a target of an unpacking") vs is;
    drop_all (List.map (fun v -> v.vid) vs) facts
  | Unpack (vs, e) ->
    ignore (ev st facts e);
    List.iter (fun v -> define_opaque ~deps:(locals_in e) st facts v s "a target of an unpacking") vs;
    drop_all (List.map (fun v -> v.vid) vs) facts
  | ExprStmt e ->
    ignore (ev st facts e);
    facts
  | If (c, a, b) ->
    let h, f = cond st facts c in
    let fa = walk_block st (h @ facts) a and fb = walk_block st (f @ facts) b in
    let la = leaves a and lb = leaves b in
    if la && not lb then fb else if lb && not la then fa else drop_all (defined_ids a @ defined_ids b) facts
  | While (c, body) ->
    let f0 = drop_all (defined_ids [ s ]) facts in
    let h, f = cond st f0 c in
    walk_loop st (h @ f0) { fbody = Array.of_list body; fpos = 0; fcount = None; fbvars = [] } body;
    if has_break body then f0 else f @ f0
  | ForRange (v, a, b, step, body) ->
    let ia = ev st facts a and ib = ev st facts b in
    let ra = ia.range and rb = ib.range in
    let rv =
      if Int64.compare step 0L > 0 then result [ ra; rb ] ra.lo (badd rb.hi minus_one)
      else result [ ra; rb ] (badd rb.lo one) ra.hi
    in
    (* a loop that never runs defines nothing: an empty range is left as its lower bound *)
    let rv = if is_full rv && bcmp rv.lo rv.hi > 0 then make rv.lo rv.lo else rv in
    let count =
      let st_ = B.of_int64 step in
      let span = if Int64.compare step 0L > 0 then (rb.hi, ra.lo, st_) else (ra.hi, rb.lo, B.neg st_) in
      match span with
      | Fin hi, Fin lo, s' ->
        let d = B.sub hi lo in
        (* ceil(d / s') = -floor(-d / s') *)
        Some (B.max B.zero (B.neg (B.fdiv (B.neg d) s')))
      | _ -> None
    in
    define st facts v s Base rv true (locals_in a @ locals_in b);
    let f0 = drop_all (defined_ids [ s ]) facts in
    walk_loop st f0 { fbody = Array.of_list body; fpos = 0; fcount = count; fbvars = locals_in a @ locals_in b } body;
    f0
  | ForList (v, xs, body) ->
    ignore (ev st facts xs);
    let elt, bounded =
      match xs.ty with
      | TList t | TSet t | TFrozenSet t | TTupleOf t -> (Some t, true)
      | TTuple (t :: ts) when List.for_all (equal_ty t) ts -> (Some t, true)
      | TDict (k, _) -> (Some k, true)
      | TDictView (w, k, vt) -> (Some (dview_elt w k vt), true)
      | TStr | TBytes | TByteArray | TArray _ | TTuple _ -> (None, true)
      | _ -> (None, false)
    in
    (match Option.bind elt type_range with
     | Some r -> define st facts v s Base r true (locals_in xs)
     | None -> define_opaque ~deps:(locals_in xs) st facts v s "an element of plain int");
    let f0 = drop_all (defined_ids [ s ]) facts in
    walk_loop st f0 { fbody = Array.of_list body; fpos = 0; fcount = (if bounded then Some len_bound else None); fbvars = [] } body;
    f0
  | ForIter (v, g, body) ->
    ignore (ev st facts g);
    define_opaque ~deps:(locals_in g) st facts v s "the variable of a for over a generator";
    let f0 = drop_all (defined_ids [ s ]) facts in
    walk_loop st f0 { fbody = Array.of_list body; fpos = 0; fcount = None; fbvars = [] } body;
    f0
  | Return (Some e) ->
    ignore (ev_conv st facts e);
    facts
  | Raise (Some e, _) ->
    ignore (ev st facts e);
    facts
  | Try (b, hs, o, fin) ->
    let f0 = drop_all (defined_ids [ s ]) facts in
    ignore (walk_block st facts b);
    List.iter (fun h -> ignore (walk_block st f0 h.hbody)) hs;
    ignore (walk_block st f0 o);
    ignore (walk_block st f0 fin);
    f0
  | With (m, v, _, _, body) ->
    ignore (ev st facts m);
    let facts' = match v with
      | Some v -> define_opaque ~deps:(locals_in m) st facts v s "the target of a with"; drop v.vid facts
      | None -> facts in
    ignore (walk_block st facts' body);
    drop_all (defined_ids [ s ]) facts
  | Yield (e, v) | YieldFrom (e, v) | Await (e, v) ->
    ignore ((match s.s with Yield _ -> ev_conv | _ -> ev) st facts e);
    (match v with
     | Some v -> define_opaque ~deps:(locals_in e) st facts v s "what a yield or an await gives"; drop v.vid facts
     | None -> facts)
  | SetField (o, _, _, e) ->
    ignore (ev st facts o);
    ignore (ev_conv st facts e);
    facts
  | SetIndex (l, i, e) ->
    ignore (ev st facts l);
    ignore (ev st facts i);
    ignore (ev_conv st facts e);
    facts
  | AugField (o, c, f, op, e) ->
    ignore (ev st facts o);
    let ie = ev st facts e in
    let known = if f.fty = TInt then st.fields c f else None in
    if is_int_ty f.fty || type_range f.fty <> None then begin
      let rf = match (type_range f.fty, known) with
        | Some r, _ | None, Some r -> r
        | None, None -> none ("`" ^ st.text o.loc ^ "." ^ f.fname ^ "` is a field of plain int") in
      if st.report && is_int_ty f.fty then
        let r = binop op rf ie.range ~exponent:None in
        (* (every value stored is inside the field's own range) *)
        Hashtbl.replace st.augs s.id (s, { range = (match known with Some k -> meet r k | None -> r); held = Tagged })
    end;
    facts
  | AugIndex (l, i, op, e) ->
    ignore (ev st facts l);
    ignore (ev st facts i);
    let ie = ev st facts e in
    (match l.ty with
     | TList TInt | TDict (_, TInt) when st.report ->
       Hashtbl.replace st.augs s.id (s, { range = binop op (none "an element of plain int") ie.range ~exponent:None; held = Tagged })
     | _ -> ());
    facts
  | BaseInit (_, xs, _) ->
    List.iter (fun x -> ignore (ev_conv st facts x)) xs;
    facts
  | Return None | Raise (None, _) | Break | Continue | Pass | SuperInit -> facts

(* -- 2.5 the range of a local ---------------------------------------------------------- *)

let run st body =
  Hashtbl.reset st.defs;
  st.frames <- [];
  st.reads <- [];
  st.convs <- [];
  Hashtbl.reset st.exprs;
  Hashtbl.reset st.augs;
  ignore (walk_block st [] body)

let defs_of st vid = List.rev (Option.value (Hashtbl.find_opt st.defs vid) ~default:[])

let hull_of (ds : def list) =
  match ds with
  | [] -> none "it is never defined"
  | d :: rest -> List.fold_left (fun r d -> hull r d.drange) d.drange rest

(* how a local was given its range, for the report *)
type how = Hull | Rounds | Rule3 | No_range of string

(* 2.6: rule 3 on an unsettled local, from a walk where it and the other unsettled locals
   have no range *)
let rule3 (ds : def list) : (range, string) result =
  (* an augmented assignment whose value has a range whatever v is (`v %= 97`, `v &= 0xFF`)
     counts as a base definition; one that moves v toward 0 (`v //= e` with e at least 1,
     `v >>= e` with e not negative) keeps v in the hull of the rest and 0 *)
  let resets = List.filter (fun d -> match d.dkind with Aug ((A.Add | A.Sub), _, _) -> false | Aug _ -> is_full d.drange | Base -> false) ds in
  let toward_zero (op, (e : range)) = match (op, e.lo) with
    | A.FloorDiv, Fin lo -> B.compare lo B.one >= 0
    | A.RShift, Fin lo -> B.compare lo B.zero >= 0
    | _ -> false in
  let shrinks = List.exists (fun d -> match d.dkind with Aug (op, e, _) -> (not (List.memq d resets)) && toward_zero (op, e) | Base -> false) ds in
  let bases = List.filter (fun d -> d.dkind = Base) ds in
  let augs = List.filter_map (fun d -> match d.dkind with
      | Aug (op, e, c) when not (List.memq d resets || toward_zero (op, e)) -> Some (d, op, e, c)
      | Aug _ | Base -> None) ds in
  match List.find_opt (fun d -> not (is_full d.drange)) bases with
  | Some d -> Error (Printf.sprintf "`%s` on line %d has none: %s" d.dtext d.dline (Option.value d.drange.why ~default:""))
  | None -> (
    if bases = [] then Error "it has no definition but augmented assignments"
    else
      let bad =
        List.find_map (fun (d, op, e, c) ->
            match (op, c) with
            | (A.Add | A.Sub), _ when not (is_full e) ->
              Some (Printf.sprintf "in `%s` on line %d, %s" d.dtext d.dline (Option.value e.why ~default:"the operand has no range"))
            | (A.Add | A.Sub), None -> Some (Printf.sprintf "`%s` on line %d is in a loop without a bound (a while, or a for over a generator)" d.dtext d.dline)
            | (A.Add | A.Sub), Some _ -> None
            | _ -> Some (Printf.sprintf "`%s` on line %d depends on itself, and only += and -= are counted (rule 3; //= and >>= only toward 0)" d.dtext d.dline)) augs
      in
      match bad with
      | Some why -> Error why
      | None ->
        let h = hull_of (bases @ resets) in
        let h = if shrinks then hull h (point B.zero) else h in
        let lo, hi =
          List.fold_left (fun (lo, hi) (_, op, e, c) ->
              let c = Fin (Option.get c) in
              let e = if op = A.Sub then neg e else e in
              (badd lo (bmin zero (bmul c e.lo)), badd hi (bmax zero (bmul c e.hi)))) (h.lo, h.hi) augs
        in
        let r = make lo hi in
        if not (is_full r) then Error "the sum its counts give leaves 128 bits"
        else if not (is_full (wrapping r)) then Error (Printf.sprintf "the sum its counts give may leave %d bits, where an int wraps (int = %d)" (Syntax.Int_mode.word_bits ()) (Syntax.Int_mode.word_bits ()))
        else Ok r)

(* 2.6: a local that only goes one way, whatever the number of rounds: every `+=` and `-=` of it moves it up (or every one
   down), so it is never below (above) what its other definitions give; its other end is what they and the facts in force at
   each step leave, from a walk where it and the other unsettled locals have no range (`i += 1` under `while i < n`) *)
let one_way (ds : def list) : range option =
  let bases, augs = List.partition (fun d -> d.dkind = Base || is_full d.drange) ds in
  let moves sign d = match d.dkind with
    | Aug (A.Add, e, _) -> if sign > 0 then bsign e.lo >= 0 else bsign e.hi <= 0
    | Aug (A.Sub, e, _) -> if sign > 0 then bsign e.hi <= 0 else bsign e.lo >= 0
    | _ -> false in
  if bases = [] || List.exists (fun d -> not (is_full d.drange)) bases then None
  else
    let b = hull_of bases and h = hull_of ds in
    let r =
      if List.for_all (moves 1) augs then make b.lo h.hi
      else if List.for_all (moves (-1)) augs then make h.lo b.hi
      else none "" in
    if is_full r && is_full (wrapping r) then Some r else None

(* Tarjan's strongly connected components, dependencies first *)
let components (nodes : int list) (succ : int -> int list) : int list list =
  let index = Hashtbl.create 16 and low = Hashtbl.create 16 and on = Hashtbl.create 16 in
  let stack = ref [] and next = ref 0 and out = ref [] in
  let rec visit v =
    Hashtbl.replace index v !next;
    Hashtbl.replace low v !next;
    incr next;
    stack := v :: !stack;
    Hashtbl.replace on v ();
    List.iter (fun w ->
        if not (Hashtbl.mem index w) then (visit w; Hashtbl.replace low v (min (Hashtbl.find low v) (Hashtbl.find low w)))
        else if Hashtbl.mem on w then Hashtbl.replace low v (min (Hashtbl.find low v) (Hashtbl.find index w))) (succ v);
    if Hashtbl.find low v = Hashtbl.find index v then begin
      let rec pop acc =
        match !stack with
        | w :: rest ->
          stack := rest;
          Hashtbl.remove on w;
          if w = v then w :: acc else pop (w :: acc)
        | [] -> acc
      in
      out := List.rev (pop []) :: !out
    end
  in
  List.iter (fun v -> if not (Hashtbl.mem index v) then visit v) nodes;
  List.rev !out

type local_info = { var : var; linfo : info; how : how; first_line : int }

type result = {
  exprs : (loc, (expr * info) list) Hashtbl.t;
  augs : (int, stmt * info) Hashtbl.t;  (** an augmented assignment's value, by statement id *)
  reads : (expr * info) list;  (** reads of a local that facts cut *)
  local_infos : local_info list;  (** in the order of their first definitions *)
  conversions : (expr * range) list;  (** 2.7's conversions that may allocate *)
}

let analyse ?(text = fun _ -> "the expression") ?fields ?given ?result ~(params : var list) (body : stmt list) : result =
  let st = new_st ?fields ?given ?result ~text () in
  List.iter (fun v -> Hashtbl.replace st.params v.vid ()) params;
  let order = ref [] in
  List.iter (fun v ->
      if v.vty = TInt && (not v.boxed) && v.vglobal = None && (not (Hashtbl.mem st.params v.vid)) && not (Hashtbl.mem st.locals v.vid) then begin
        Hashtbl.replace st.locals v.vid v;
        order := v.vid :: !order
      end) (defined_vars body);
  let order = List.rev !order in
  (* the graph, from a walk where no local has a range (which locals a definition mentions
     does not depend on ranges) *)
  run st body;
  let deps = Hashtbl.create 16 in
  List.iter (fun vid ->
      let ds = defs_of st vid in
      let ws = List.sort_uniq compare (List.concat_map (fun d -> d.ddeps) ds) in
      Hashtbl.replace deps vid (List.filter (fun w -> Hashtbl.mem st.locals w) ws)) order;
  let self_dep vid = List.mem vid (Hashtbl.find deps vid) in
  let comps = components order (fun v -> Hashtbl.find deps v) in
  let how = Hashtbl.create 16 in
  (* The walk's definitions of a local are good for it when every local it depends on was
     finished (settled or given up) before the walk: one walk serves a run of components. *)
  let finished = Hashtbl.create 16 and clock = ref 0 and walked_at = ref 0 in
  let finish vid = incr clock; Hashtbl.replace finished vid !clock in
  let fresh_walk () = run st body; walked_at := !clock in
  let good vid = List.for_all (fun w -> w = vid || match Hashtbl.find_opt finished w with Some t -> t <= !walked_at | None -> false) (Hashtbl.find deps vid) in
  List.iter (fun comp ->
      match comp with
      | [ v ] when not (self_dep v) ->
        if not (good v) then fresh_walk ();
        let r = hull_of (defs_of st v) in
        Hashtbl.replace st.env v r;
        Hashtbl.replace how v (if is_full r then Hull else No_range "");
        finish v
      | _ ->
        (* rounds: each from the state at its start *)
        let unsettled = ref comp in
        let continue = ref true in
        while !continue && !unsettled <> [] do
          fresh_walk ();
          let settled = List.filter_map (fun v ->
              let ds = defs_of st v in
              if ds <> [] && List.for_all (fun d -> is_full d.drange) ds then Some (v, hull_of ds, Rounds) else None) !unsettled in
          let settled =
            if settled <> [] then settled
            else List.filter_map (fun v ->
                let ds = defs_of st v in
                match (one_way ds, rule3 ds) with
                | Some a, Ok b -> Some (v, meet a b, Rule3)
                | Some r, _ | _, Ok r -> Some (v, r, Rule3)
                | None, Error _ -> None) !unsettled
          in
          if settled = [] then continue := false
          else begin
            List.iter (fun (v, r, h) -> Hashtbl.replace st.env v r; Hashtbl.replace how v h) settled;
            unsettled := List.filter (fun v -> not (List.exists (fun (w, _, _) -> w = v) settled)) !unsettled
          end
        done;
        (* what is left has no range (rule 4): the reason, from the last walk *)
        List.iter (fun v ->
            let ds = defs_of st v in
            let why =
              match List.find_opt (fun d -> d.dkind = Base && not (is_full d.drange)) ds with
              | Some d when List.mem v d.dvars && not d.dopaque -> Printf.sprintf "`%s` on line %d depends on itself through `=`" d.dtext d.dline
              | _ -> (match rule3 ds with Error why -> why | Ok _ -> "it depends on locals that have none")
            in
            Hashtbl.replace how v (No_range why);
            (* it keeps what the last round's walk gives its definitions, where it and the
               other unsettled locals had none: sound, and possibly one bound (`while k < 10:
               k += 1` leaves k at most 10) *)
            let h = hull_of ds in
            if h.lo <> NegInf || h.hi <> PosInf then Hashtbl.replace st.env v { h with why = Some ("`" ^ (Hashtbl.find st.locals v).vname ^ "` has no range") }) !unsettled;
        List.iter finish comp) comps;
  (* 2.7: a local is held as a machine integer when it has a range and every definition is, but for plain copies of
     small tagged ints beside one that is, or in a local of the compiler's own; clear locals until nothing changes *)
  List.iter (fun v -> match Hashtbl.find_opt st.env v with Some r when is_full r -> Hashtbl.replace st.lheld v () | _ -> ()) order;
  let changed = ref true in
  while !changed do
    changed := false;
    run st body;
    List.iter (fun v ->
        let ds = defs_of st v in
        if Hashtbl.mem st.lheld v && (List.exists (fun d -> not (d.dheld || d.dplain)) ds
                                        || not (Names.is_hidden (Hashtbl.find st.locals v).vname || List.exists (fun d -> d.dheld) ds)) then begin
          Hashtbl.remove st.lheld v;
          changed := true
        end) order
  done;
  (* the final walk, which records *)
  let fin = { st with report = true } in
  run fin body;
  let local_infos =
    List.map (fun vid ->
        let v = Hashtbl.find st.locals vid in
        let ds = defs_of fin vid in
        let r = match Hashtbl.find_opt st.env vid with Some r -> r | None -> none "" in
        let h = match Hashtbl.find_opt how vid with Some h -> h | None -> No_range "" in
        let h, r =
          match h with
          | No_range "" -> (
            (* a hull without a range: the definition that has none *)
            match List.find_opt (fun d -> not (is_full d.drange)) ds with
            | Some d -> (No_range (Printf.sprintf "`%s` on line %d has none: %s" d.dtext d.dline (Option.value d.drange.why ~default:"")), r)
            | None -> (No_range "it depends on locals that have none", r))
          | h -> (h, r)
        in
        let held = if Hashtbl.mem st.lheld vid then width r else Tagged in
        let first_line = match ds with d :: _ -> d.dline | [] -> 0 in
        { var = v; linfo = { range = r; held }; how = h; first_line }) order
  in
  { exprs = fin.exprs; augs = fin.augs; reads = List.rev fin.reads; local_infos; conversions = List.rev fin.convs }

(* -- what the compiler reads ----------------------------------------------------------- *)

(* the range of an int expression analysed in [r], or none with the reason *)
let of_expr (r : result) (x : expr) : range =
  match Option.bind (Hashtbl.find_opt r.exprs x.loc) (List.find_opt (fun (y, _) -> y == x)) with
  | Some (_, i) -> i.range
  | None -> none "not an int expression of this function"

let held (r : result) (x : expr) : held =
  match Option.bind (Hashtbl.find_opt r.exprs x.loc) (List.find_opt (fun (y, _) -> y == x)) with
  | Some (_, i) -> i.held
  | None -> Tagged

let local (r : result) (v : var) : info option =
  List.find_map (fun l -> if l.var.vid = v.vid then Some l.linfo else None) r.local_infos

let conversions (r : result) = r.conversions

(* the range of an augmented assignment's value, by its statement *)
let aug (r : result) (s : stmt) : range option = Option.map (fun (_, i) -> i.range) (Hashtbl.find_opt r.augs s.id)

(* -- snakehead check --report=ranges ----------------------------------------------------------- *)

(* a bound as written: in decimal below a million, else as a power of two give or take a
   power of two or a number far smaller where it is one (2**60, 2**31 - 1, 2**91 - 2**60) *)
let show_bound b =
  match b with
  | NegInf -> "-inf"
  | PosInf -> "inf"
  | Fin x ->
    let small = B.of_int 1_000_000 in
    let a = B.abs x in
    if B.compare a small < 0 then B.to_string x
    else
      let sign = if B.sign x < 0 then "-" else "" in
      let flip = if B.sign x < 0 then (function "+" -> "-" | _ -> "+") else Fun.id in
      let pow_of d = (* k when d is 2**k *)
        let k = B.bit_length d - 1 in
        if B.sign d > 0 && B.equal d (B.pow2 k) then Some k else None in
      let near k =
        let d = B.sub a (B.pow2 k) in
        let op = if B.sign d < 0 then "-" else "+" in
        let m = B.abs d in
        if B.is_zero d then Some (Printf.sprintf "%s2**%d" sign k)
        else if B.compare m small < 0 && B.compare m (B.pow2 (k / 2)) < 0 then Some (Printf.sprintf "%s2**%d %s %s" sign k (flip op) (B.to_string m))
        else match pow_of m with
          | Some j -> Some (Printf.sprintf "%s2**%d %s 2**%d" sign k (flip op) j)
          | None -> None
      in
      let k = B.bit_length a in
      match near (k - 1) with
      | Some s -> s
      | None -> (match near k with Some s -> s | None -> B.to_string x)

let show_held = function H64 -> "64 bits" | H128 -> "128 bits" | Tagged -> "tagged"

let show_info (i : info) =
  if is_full i.range then Printf.sprintf "[%s, %s]; %s" (show_bound i.range.lo) (show_bound i.range.hi) (show_held i.held)
  else
    let part =
      match (i.range.lo, i.range.hi) with
      | Fin _, _ -> Printf.sprintf " (at least %s)" (show_bound i.range.lo)
      | _, Fin _ -> Printf.sprintf " (at most %s)" (show_bound i.range.hi)
      | _ -> ""
    in
    Printf.sprintf "none%s; %s" part (Option.value i.range.why ~default:"")

(* what --report=ranges prints of one function: each local, then each int expression in the order of
   the source, an augmented assignment's value, a read that facts cut, and the conversions
   that may allocate *)
let func_lines ~text name ~params body =
  let r = analyse ~text ~params body in
  let lines = ref [] in
  let add (l : loc) k s = lines := ((l.line, l.col, k), Printf.sprintf "line %d, in %s: %s" l.line name s) :: !lines in
  List.iter (fun l ->
      let s = match l.how with
        | No_range why -> Printf.sprintf "local %s: %s" l.var.vname (show_info { l.linfo with range = { l.linfo.range with why = Some why } })
        | h -> Printf.sprintf "local %s: %s%s" l.var.vname (show_info l.linfo) (match h with Rule3 -> " (rule 3)" | _ -> "")
      in
      lines := ((l.first_line, -1, 0), Printf.sprintf "line %d, in %s: %s" l.first_line name s) :: !lines) r.local_infos;
  let shown (x : expr) =
    Types.const_value x = None &&
    match x.e with
    | Int _ | Bool _ | Const _ | Local _ | EnumMember _ | Widen _ -> false
    | Call (Builtin { bk = EnumValue; _ }, [ { e = EnumMember _; _ } ], _) -> false
    | _ -> true
  in
  Hashtbl.iter (fun _ xs -> List.iter (fun ((x : expr), i) -> if shown x then add x.loc 1 (text x.loc ^ ": " ^ show_info i)) xs) r.exprs;
  List.iter (fun ((x : expr), i) -> add x.loc 1 (text x.loc ^ ": " ^ show_info i ^ " (by a fact)")) r.reads;
  Hashtbl.iter (fun _ ((s : stmt), i) -> add s.sloc 1 (text s.sloc ^ ": " ^ show_info i)) r.augs;
  List.iter (fun ((x : expr), rg) ->
      add x.loc 2 (Printf.sprintf "%s: converted to a plain int, which may allocate: [%s, %s] is not inside the small range" (text x.loc) (show_bound rg.lo) (show_bound rg.hi))) r.conversions;
  List.map snd (List.sort_uniq compare !lines)

(* the text of an expression of a module's source, as the reasons quote it *)
let source_text (source : string) =
  let src = Array.of_list (String.split_on_char '\n' source) in
  fun (l : loc) ->
    let l = Syntax.Ast.written l in
    if l.line >= 1 && l.line = l.end_line && l.line <= Array.length src then
      let s = src.(l.line - 1) in
      if l.col >= 0 && l.end_col <= String.length s && l.col < l.end_col then String.sub s l.col (l.end_col - l.col)
      else Printf.sprintf "the expression on line %d" l.line
    else if l.line >= 1 && l.line < l.end_line && l.line <= Array.length src then
      let s = src.(l.line - 1) in
      let s = if l.col >= 0 && l.col < String.length s then String.sub s l.col (String.length s - l.col) else s in
      let s = String.trim s in
      if String.ends_with ~suffix:":" s then String.sub s 0 (String.length s - 1) else s
    else Printf.sprintf "the expression on line %d" l.line

(* ... of each module's, by the module's name: its source is taken apart into lines once *)
let source_texts (p : program) = List.map (fun (m : module_) -> (m.mod_name, source_text m.source)) p.modules

let report (m : module_) : string list =
  let text = source_text m.source in
  let funcs =
    List.concat_map (function
        | IFunc f -> [ (f.name, f.fsig.params, f.body) ]
        | IClass c -> List.map (fun (me : meth) -> (c.cname ^ "." ^ me.mname, me.msig.params, me.mbody)) c.methods
        | IConst _ | IEnum _ -> []) m.items
    @ List.map (fun ((c : func), _) -> (Printf.sprintf "%s (line %d)" c.name c.floc_.line, c.fsig.params, c.body)) m.closures
    @ List.map (fun ((c : func), _) -> (Printf.sprintf "%s (line %d)" c.name c.floc_.line, c.fsig.params, c.body)) m.method_closures
    @ (match m.main with
       | Some f when not (List.exists (function IFunc g -> g == f | _ -> false) m.items) -> [ (f.name, f.fsig.params, f.body) ]
       | _ -> [])
  in
  List.concat_map (fun (name, params, body) ->
      func_lines ~text name ~params:(List.map (fun (p : param) -> p.pvar) params) body) funcs
