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

type st = {
  found : Ranges.result;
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

(* the size of an int (--int) *)
let size () = if !Syntax.Int_mode.bigint then F.AnySize else F.Bits (Z.of_int (Syntax.Int_mode.word_bits ()))

(* a local the rules follow (Ranges.factable); any other is read as its type says *)
let followed (v : var) = Ranges.factable v && Ranges.type_range v.vty = None

let id st (v : var) =
  match Hashtbl.find_opt st.ids v.vid with
  | Some i -> i
  | None ->
    let i = Hashtbl.length st.ids in
    Hashtbl.replace st.ids v.vid i;
    st.ranges <- taken (Local_at i) (match Ranges.local st.found v with Some i -> range i.range | None -> none) :: st.ranges;
    i

let iop : A.binop -> F.iop option = function
  | A.Add -> Some F.OAdd | A.Sub -> Some F.OSub | A.Mult -> Some F.OMul | A.FloorDiv -> Some F.ODiv | A.Mod -> Some F.OMod
  | A.BitAnd -> Some F.OAnd | A.BitOr -> Some F.OOr | A.BitXor -> Some F.OXor | A.LShift -> Some F.OShl | A.RShift -> Some F.OShr
  | A.Pow | A.Div | A.MatMult -> None

let cmp : A.cmpop -> F.cmp option = function
  | A.Lt -> Some F.CLt | A.LtE -> Some F.CLe | A.Gt -> Some F.CGt | A.GtE -> Some F.CGe | A.Eq -> Some F.CEq | A.NotEq -> Some F.CNe
  | A.Is | A.IsNot | A.In | A.NotIn -> None

let is_int (x : expr) = Ranges.is_int_ty x.ty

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
  | Local v when followed v -> F.EVar (id st v)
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
  | _ -> (
    match ruled x with
    | Some (`Abs a) -> F.EUn (F.UAbs, exp st a)
    | Some (`Two (o, a, b)) -> F.EOp (o, exp st a, exp st b)
    | Some (`Bool a) -> F.EFrom (use st a, { F.lo = F.Fin0 Z.zero; hi = F.Fin0 Z.one })
    | Some (`Bytes (signed, n)) ->
      let half = Z.shift_left Z.one ((8 * n) - 1) in
      within (if signed then { F.lo = F.Fin0 (Z.neg half); hi = F.Fin0 (Z.pred half) }
              else { F.lo = F.Fin0 Z.zero; hi = F.Fin0 (Z.pred (Z.shift_left half 1)) })
    | None -> within (of_type x.ty))
[@@warning "-4"]   (* any other expression: its parts, and a value its type says *)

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

let seq (xs : F.stm list) = match List.rev xs with [] -> F.SSkip | last :: before -> List.fold_left (fun r x -> F.SSeq (x, r)) last before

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

let rec stmt st (s : stmt) : F.stm =
  let comps xs = List.concat_map (fun x -> List.map (fun (tests, b) ->
      List.fold_left (fun body (c, holds) -> let c = again st c in if holds then F.SIf (c, body, F.SSkip) else F.SIf (c, F.SSkip, body))
        (F.SIf (F.CAny, block st b, F.SSkip)) tests) (comps_after [] x)) xs in
  let used x = F.SUse (use st x) in
  (* the value an augmented assignment to anything but a followed local makes *)
  let aug op (e : expr) =
    match (Ranges.aug st.found s, iop op) with
    | Some r, Some o when st.says && is_int e ->
      F.SUse (F.CUse (F.ESay (say st r, meet (besides st (Of_aug (s.id, `New))) (F.EOp (o, meet (besides st (Of_aug (s.id, `Old))) (F.EVal none), exp st e)))))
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
  | AugField (o, _, _, op, e) -> seq (comps [ o; e ] @ [ used o; aug op e ])
  | AugIndex (l, i, op, e) -> seq (comps [ l; i; e ] @ [ used l; used i; aug op e ])
  | Unpack (vs, { e = TupleLit xs; _ }) when List.length vs = List.length xs ->
    (* `a, b = x, y`: every item has its value before a target is stored, so an int one goes to its target
       by a local of its own, whose range is the compiler's of the item *)
    let items = List.map2 (fun v x ->
        if followed v && is_int x then begin
          let t = Hashtbl.length st.ids and r = range (Ranges.of_expr st.found x) in
          Hashtbl.replace st.ids (-1 - t) t;   (* (no variable's number) *)
          st.ranges <- r :: st.ranges;
          st.temps <- t :: st.temps;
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
  | Return (Some e) -> seq (comps [ e ] @ [ used e; F.SExit F.XReturn ])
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
  | BaseInit (_, xs, _) -> seq (comps xs @ List.map used xs)
[@@warning "-4"]   (* inside an expression alone *)

and block st b = seq (List.map (stmt st) b)

(* Whether [body] has an assignment expression: a Comp that ends in an assignment (Check.check_walrus);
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

let run found body says =
  let st = { found; ids = Hashtbl.create 16; ranges = []; temps = []; marked = 0; said = []; says; given = 0 } in
  let s = block st body in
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
