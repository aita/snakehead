(* SPDX-License-Identifier: MIT *)
(* Where one part of the checker of bodies (Check) asks another: for an expression's HIR, a condition's,
   a call's, a block's... Nothing listens in the compiler. A test (compiler/ocaml/tests/crossings) does, to write
   down each question with its answer, which the port of a part is checked against without the others
   (docs/design/self-hosting-checker.md, "The replay"). *)

open Hir
open Context
module A = H1.Tree

(* A question *)
type asked =
  | Expr of A.expr * ty option   (* the type expected *)
  | Cond of A.expr
  | Call of A.loc * A.expr * A.expr list * A.keyword list * ty option
  | Block of A.stmt list
  | Stmt of A.stmt
  | Match of A.loc * A.expr * A.match_case list
  | Fields of cls   (* a class's fields, from its __init__ *)

(* ... and what answered it *)
type gave = An_expr of expr | Stmts of stmt list | Nothing

let an_expr e = An_expr e
let stmts l = Stmts l
let nothing (_ : bool) = Nothing

(* What hears a question works its answer out, once *)
type listener = { hear : fscope -> asked -> (unit -> gave) -> unit }

let listener : listener option ref = ref None

let ask fs (what : asked) (gave : 'a -> gave) (answer : unit -> 'a) : 'a =
  match !listener with
  | None -> answer ()
  | Some l ->
    let worked_out = ref None in
    l.hear fs what (fun () ->
        let v = answer () in
        worked_out := Some v;
        gave v);
    (match !worked_out with Some v -> v | None -> failwith "a question was heard, and not answered")
