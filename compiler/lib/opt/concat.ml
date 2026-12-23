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
   whose evaluation does more than give its value, the chain is left.

   Left as it is: `s += a + b` and `s = s + a + b` of a local s, whose text goes into the object s holds
   where nothing else holds it (Lowering.Eager), without a str for a + b. *)

open Hir
open Rewrite
module A = Syntax.Ast

let plain_text (x : expr) = match x.ty with TStr | TInt | TFloat | TBool -> true | _ -> false

(* A piece, and whether it is an int's text made before the operands after it were evaluated *)
type piece = { part : fpart; early : bool }

(* The pieces of [x], and how many strs its evaluation makes to join them *)
let pieces (x : expr) : piece list * int =
  let made = ref 0 in
  let rec go ~root acc (x : expr) =   (* the last piece first *)
    match x.e with
    | Str "" -> acc
    | Str s -> { part = FLit s; early = false } :: acc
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
          | FValue y -> { part = p; early = (not root) && y.ty = TInt } :: acc
          | _ -> { part = p; early = false } :: acc) acc ps
    | Call (Builtin { bk = StrOf; _ }, [ ({ ty = TInt | TFloat | TBool; _ } as y) ], _) ->
      incr made;
      { part = FValue y; early = y.ty = TInt } :: acc
    | _ -> { part = FValue x; early = false } :: acc in
  let ps = List.rev (go ~root:true [] x) in
  (ps, !made)

(* Whether an int's text was made before an operand that does more than give its value. (An operand
   that may only fail to make an int's text too is none: the error and its message are the same.) *)
let out_of_order (ps : piece list) =
  let noisy p = match p.part with FValue y | FFixed (y, _) -> not (quiet ~texts:false y) | FLit _ -> false in
  List.exists (fun p -> p.early) ps
  && fst (List.fold_left (fun (found, early) p -> (found || (early && noisy p), early || p.early)) (false, false) ps)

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
            if out_of_order ps then refuse "an operand after an int's text runs code, and that text may be a ValueError";
            Some (merged (List.map (fun p -> p.part) ps))) in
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
