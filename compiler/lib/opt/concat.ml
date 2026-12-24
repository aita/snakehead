(* SPDX-License-Identifier: MIT *)
(* concat: a chain of str additions, with the str() of numbers and the f-strings among its operands,
   makes one str instead of one for each step: it becomes the f-string of its pieces.

   Lemma (concatenation). a + b + c of strs is f"{a}{b}{c}": both evaluate a, b and c in that
   order and give the text of one after the other's. An operand that is itself such a chain, an
   f-string or the str() of a number may give its pieces where it stands, if making their text runs
   none of the program's code: text is made of values that no longer change (a str, a number), so
   it does not matter that an operand after it is evaluated first. That holds by the pieces' types:
   str, int, float and bool; an f-string holding anything else stays one operand. The text of an
   int past 4300 digits is a ValueError, though: where an int's text was made before an operand
   whose evaluation does more than give its value, that int is tested in its place
   (snakehead::int_text), as the checker has it in an f-string: the first error wins, and nothing
   after it runs.

   With threads: each operand is evaluated once and in its order, as before; a text is made later than
   it was, of a value read already.

   Left as it is: `s += a + b` and `s = s + a + b` of a local s, whose text goes into the object s holds
   where nothing else holds it (Lowering.Eager), without a str for a + b. *)

open Hir
open Rewrite
module A = Syntax.Ast

let plain_text (x : expr) = match x.ty with TStr | TInt | TFloat | TBool -> true | _ -> false

(* A piece, and the place where the text of an int that may be an error was made before the operands
   after it were evaluated *)
type piece = { part : fpart; early : loc option }

let text_of (y : expr) = mk (Format [ FValue y ]) TStr y.loc

(* The pieces of [x], and how many strs its evaluation makes to join them *)
let pieces (x : expr) : piece list * int =
  let made = ref 0 in
  let rec go ~root acc (x : expr) =   (* the last piece first *)
    match x.e with
    | Str "" -> acc
    | Str s -> { part = FLit s; early = None } :: acc
    | Arith (A.Add, a, b) when x.ty = TStr && a.ty = TStr && b.ty = TStr ->
      incr made;
      go ~root:false (go ~root:false acc a) b
    | Format ps when List.for_all (function FLit _ -> true | FValue y | FFixed (y, _) -> plain_text y) ps ->
      incr made;
      List.fold_left (fun acc p ->
          match p with
          | FValue ({ ty = TStr; _ } as y) -> go ~root:false acc y
          | FLit "" -> acc
          (* (an f-string's own ints: their text is made after all its values, as before) *)
          | FValue y -> { part = p; early = (if (not root) && y.ty = TInt && text_raises (text_of y) then Some y.loc else None) } :: acc
          | _ -> { part = p; early = None } :: acc) acc ps
    | Call (Builtin { bk = StrOf; _ }, [ ({ ty = TInt | TFloat | TBool; _ } as y) ], _) ->
      incr made;
      { part = FValue y; early = (if y.ty = TInt && text_raises x then Some x.loc else None) } :: acc
    | _ -> { part = FValue x; early = None } :: acc in
  let ps = List.rev (go ~root:true [] x) in
  (ps, !made)

(* An int as an f-string's piece, tested where it stands *)
let tested (y : expr) at =
  Semantic.Builtins.call_rt (Semantic.Builtins.runtime ~allocates:None ~fails:true (CFunc "snakehead::int_text")) TInt at [ y ]

(* The pieces' parts, with the ints tested whose text was made before an operand that does more than give
   its value, or on a later line than the chain's [first], which a traceback names. (An operand that may only
   fail to make an int's text too does not count: the error and its message are the same.) *)
let in_order ~(first : loc) (ps : piece list) =
  if not (List.exists (fun p -> p.early <> None) ps) then List.map (fun p -> p.part) ps
  else
    let noisy p = match p.part with FValue y | FFixed (y, _) -> not (quiet ~texts:false y) | FLit _ -> false in
    fst (List.fold_right (fun p (parts, after) ->
        let part = match (p.part, p.early) with
          | FValue y, Some at when after || at.line > first.line -> FValue (tested y at)
          | part, _ -> part in
        (part :: parts, after || noisy p)) ps ([], false))

(* Literals beside each other as one *)
let rec merged = function
  | FLit a :: FLit b :: rest -> merged (FLit (a ^ b) :: rest)
  | p :: rest -> p :: merged rest
  | [] -> []

(* The most pieces of one f-string: the VM holds each in a register, of which a function has 256.
   A longer chain is the sum of such f-strings, left to right: a str more for each 32 pieces. *)
let most_pieces = 32

let rec parts ps =
  if List.length ps <= most_pieces then [ ps ]
  else List.filteri (fun i _ -> i < most_pieces) ps :: parts (List.filteri (fun i _ -> i >= most_pieces) ps)

let body cx (b : stmt list) =
  let rec expr (x : expr) =
    match x.e with
    | (Arith (A.Add, _, _) | Format _) when x.ty = TStr -> (
      match pieces x with
      | ps, made when made >= 2 -> (
        let whole = candidate cx ~at:x.loc ~what:(Printf.sprintf "%d strs made one" made) ~keep:None (fun () ->
            Some (merged (in_order ~first:x.loc ps))) in
        match whole with
        | Some [] -> { x with e = Str "" }
        | Some [ FLit s ] -> { x with e = Str s }
        | Some ps -> (
          let ps = List.map (function FLit _ as p -> p | FValue y -> FValue (inside y) | FFixed (y, n) -> FFixed (inside y, n)) ps in
          match List.map (fun ps -> { x with e = Format ps }) (parts ps) with
          | first :: rest -> List.fold_left (fun a b -> { x with e = Arith (A.Add, a, b) }) first rest
          | [] -> assert false)
        | None -> chain x)
      | _ -> chain x)
    | _ -> inside x
  (* a chain left as one: its operands *)
  and chain (x : expr) =
    match x.e with
    | Arith (A.Add, a, b) when x.ty = TStr && a.ty = TStr && b.ty = TStr ->
      let a = chain a in
      { x with e = Arith (A.Add, a, chain b) }
    | Arith (A.Add, _, _) | Format _ -> inside x
    | _ -> expr x
  (* the operands of an expression that is no chain, or a piece *)
  and inside x = map_children expr block x
  and block b = List.map stmt b
  and stmt (s : stmt) =
    let appends (v : var) (x : expr) =
      match x.e with Arith (A.Add, _, _) when v.vty = TStr && x.ty = TStr -> true | _ -> false in
    let rec first (x : expr) = match x.e with Arith (A.Add, a, _) when x.ty = TStr -> first a | Local v -> Some v.vid | _ -> None in
    match s.s with
    | AugLocal (v, A.Add, x) when appends v x -> { s with s = AugLocal (v, A.Add, chain x) }
    | Assign (v, x) when appends v x && first x = Some v.vid -> { s with s = Assign (v, chain x) }
    | _ -> map_stmt expr block s in
  block b

let rewrite = { name = "concat"; body }
