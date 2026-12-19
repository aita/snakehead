(* SPDX-License-Identifier: MIT *)
(* Eager freeing of big integers (docs/design/integers.md section 7): which values nothing holds
   any more, decided when compiling. Two kinds, and nothing else:

   - an owned temporary: the result of + - * & | ^ or unary - on ints (each makes a new integer,
     never returns an operand's cell: bigint.cpp) standing directly as an operand of another of
     these operations, which gives it back once its own result is made (snakehead::own);
   - an exclusive local: its old value is given back where it is assigned again, after the new
     value is stored (snakehead::replace). It is a tagged int local of an ordinary function (not
     a generator, not shared with a closure, not a parameter or a module variable), every
     definition an operation's result as above or a literal (a small word or a constant outside
     the heap, which release leaves alone), every read an operand of those operations, of a
     comparison or a truth test, or `return v` in a function with no finally and no with
     (whose clean-up would run after the return took the value).

   Never at a return and never at a declaration (a fresh C++ variable, which holds nothing). *)
open Hir

let enabled () = !Syntax.Int_mode.bigint && !Syntax.Int_mode.eager_free

let safe_op = function Syntax.Ast.(Add | Sub | Mult | BitAnd | BitOr | BitXor) -> true | _ -> false

(* snakehead::own's function for one of them *)
let own_fn = function
  | Syntax.Ast.Add -> "add" | Sub -> "sub" | Mult -> "mul" | BitAnd -> "and_" | BitOr -> "or_" | BitXor -> "xor_"
  | _ -> invalid_arg "Eager.own_fn"

(* An int operation: none keeps an operand or returns an operand's own cell (bigint.cpp: each
   ends in make() or a small word, and int.hpp's fast paths return small words only). *)
let int_op = function
  | Syntax.Ast.(Add | Sub | Mult | BitAnd | BitOr | BitXor | FloorDiv | Mod | Pow | LShift | RShift) -> true
  | _ -> false

(* An expression whose value is a new integer no one else holds: an int operation's result
   (one that raises gives a small word, which nothing needs to give back). *)
let owned (x : expr) =
  x.ty = TInt && (not (Semantic.Types.int_folded x))
  && match x.e with
  | Arith (op, a, b) ->
    int_op op && a.ty = TInt && b.ty = TInt && Semantic.Types.masked_shift x a b = None
  | Neg a -> a.ty = TInt
  | _ -> false

let literal (x : expr) =
  x.ty = TInt && (match x.e with Int _ | BigInt _ -> true | _ -> Semantic.Types.int_folded x)

(* The exclusive locals, by vid (vids are unique in the program). *)
let exclusive_vars : (int, unit) Hashtbl.t = Hashtbl.create 64

let exclusive (v : var) = Hashtbl.mem exclusive_vars v.vid

let compute ~(params : var list) ~generator (body : stmt list) =
  if enabled () && not generator then begin
    let cands = Hashtbl.create 16 and bad = Hashtbl.create 16 in
    let no v = Hashtbl.replace bad v.vid () in
    let cand (v : var) = Hashtbl.replace cands v.vid v in
    let cleanup = List.exists (exists_stmt (fun s -> match s.s with
        | Try (_, _, _, f) -> f <> []
        | With _ -> true
        | _ -> false)) body in
    (* the reads: a local anywhere but where [ok] says is not exclusive *)
    let rec scan ok (x : expr) =
      (match x.e with
       | Local v -> if not ok then no v
       | Closure f -> List.iter no f.captures
       | _ -> ());
      let child_ok = match x.e with
        | Arith (op, _, _) -> (int_op op || op = Syntax.Ast.Div) && (x.ty = TInt || x.ty = TFloat)
        | Neg _ -> x.ty = TInt
        | Compare _ | Truth _ -> true
        | _ -> false in
      List.iter (scan child_ok) (children x)
    in
    List.iter (iter_stmt (fun (s : stmt) ->
        match s.s with
        | Assign (v, x) ->
          if owned x || literal x then cand v else no v;
          scan false x
        | AugLocal (v, op, x) ->
          if int_op op && x.ty = TInt then cand v else no v;
          scan (int_op op) x
        | Return (Some ({ e = Local _; _ } as x)) when not cleanup -> scan true x
        | Unpack (vs, _) -> List.iter no vs; List.iter (scan false) (stmt_exprs s)
        | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) | With (_, Some v, _, _, _)
        | Yield (_, Some v) | YieldFrom (_, Some v) | Await (_, Some v) | Raise (_, Some v) ->
          no v; List.iter (scan false) (stmt_exprs s)
        | If (c, _, _) | While (c, _) -> scan true c   (* a condition: a truth test *)
        | _ -> List.iter (scan false) (stmt_exprs s))) body;
    Hashtbl.iter (fun vid (v : var) ->
        if v.vty = TInt && (not v.raw) && (not v.boxed) && v.vglobal = None && v.vforward = None
           && (not (Hashtbl.mem bad vid)) && not (List.exists (fun (p : var) -> p.vid = vid) params)
        then Hashtbl.replace exclusive_vars vid ()) cands
  end
