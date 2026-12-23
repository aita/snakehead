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

(* The pieces of [x], and how many strs its evaluation makes to join them; [early]: the ints whose
   text was made before the operands after them were evaluated *)
let rec pieces ~early (x : expr) : fpart list * int =
  let pieces = pieces ~early in
  let int_text (y : expr) = if y.ty = TInt then early := y :: !early in
  match x.e with
  | Str "" -> ([], 0)
  | Str s -> ([ FLit s ], 0)
  | Arith (A.Add, a, b) when x.ty = TStr && a.ty = TStr && b.ty = TStr ->
    let pa, na = pieces a and pb, nb = pieces b in
    (pa @ pb, na + nb + 1)
  | Format ps when List.for_all (function FLit _ -> true | FValue y | FFixed (y, _) -> plain_text y) ps ->
    List.iter (function FValue y -> int_text y | FLit _ | FFixed _ -> ()) ps;
    let ps = List.map (function
        | FValue ({ ty = TStr; _ } as y) -> pieces y
        | FLit "" -> ([], 0)
        | p -> ([ p ], 0)) ps in
    (List.concat_map fst ps, List.fold_left (fun n (_, k) -> n + k) 1 ps)
  | Call (Builtin { bk = StrOf; _ }, [ ({ ty = TInt | TFloat | TBool; _ } as y) ], _) -> int_text y; ([ FValue y ], 1)
  | _ -> ([ FValue x ], 0)

(* Literals beside each other as one *)
let rec merged = function
  | FLit a :: FLit b :: rest -> merged (FLit (a ^ b) :: rest)
  | p :: rest -> p :: merged rest
  | [] -> []

let body cx (b : stmt list) =
  let rec expr (x : expr) =
    match x.e with
    | (Arith (A.Add, _, _) | Format _) when x.ty = TStr -> (
      let early = ref [] in
      match pieces ~early x with
      | ps, made when made >= 2 ->
        (* (an f-string's own ints: their text is made after all its values, as before) *)
        let early = match x.e with
          | Format own -> List.filter (fun y -> not (List.exists (function FValue z -> z == y | _ -> false) own)) !early
          | _ -> !early in
        let rec in_order = function
          | FValue y :: rest when List.memq y early ->
            List.iter (function FValue z | FFixed (z, _) when not (quiet z) ->
                refuse "an operand after an int's text runs code, and that text may be a ValueError" | _ -> ()) rest;
            in_order rest
          | _ :: rest -> in_order rest
          | [] -> () in
        let keep () = inside x in
        candidate cx ~at:x.loc ~what:(Printf.sprintf "%d strs made one" made) ~keep:None (fun () ->
            in_order ps;
            match List.map (function FLit _ as p -> p | FValue y -> FValue (inside y) | FFixed (y, n) -> FFixed (inside y, n)) (merged ps) with
            | [] -> Some { x with e = Str "" }
            | [ FLit s ] -> Some { x with e = Str s }
            | ps -> Some { x with e = Format ps })
        |> (function Some x -> x | None -> keep ())
      | _ -> inside x)
    | _ -> inside x
  (* the operands of an expression that is no chain, or a piece *)
  and inside x = map_children expr block x
  and block b = List.map stmt b
  and stmt (s : stmt) =
    let appends (v : var) (x : expr) =
      match x.e with Arith (A.Add, _, _) when v.vty = TStr && x.ty = TStr -> true | _ -> false in
    let rec chain (x : expr) =
      match x.e with
      | Arith (A.Add, a, b) when x.ty = TStr && a.ty = TStr && b.ty = TStr ->
        let a = chain a in
        { x with e = Arith (A.Add, a, chain b) }
      | _ -> expr x in
    let rec first (x : expr) = match x.e with Arith (A.Add, a, _) when x.ty = TStr -> first a | Local v -> Some v.vid | _ -> None in
    match s.s with
    | AugLocal (v, A.Add, x) when appends v x -> { s with s = AugLocal (v, A.Add, chain x) }
    | Assign (v, x) when appends v x && first x = Some v.vid -> { s with s = Assign (v, chain x) }
    | _ -> map_stmt expr block s in
  block b

let rewrite = { name = "concat"; body }
