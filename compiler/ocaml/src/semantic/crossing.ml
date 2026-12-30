(* SPDX-License-Identifier: MIT *)
(* Where one part of the checker of bodies (Check) asks another: for an expression's HIR, a condition's,
   a call's, a block's... Nothing listens in the compiler. A test (compiler/ocaml/tests/crossings) does, to write
   down each question with its answer, which the port of a part is checked against without the others
   (docs/design/self-hosting-checker.md, "The replay"). *)

open Hir
open Context

(* A question, and in its type what answers it. *)
type _ asked =
  | Expr : A.expr * ty option -> expr asked   (* the type expected *)
  | Cond : A.expr -> expr asked
  | Call : A.loc * A.expr * A.expr list * A.keyword list * ty option -> expr asked
  | Block : A.stmt list -> stmt list asked
  | Stmt : A.stmt -> stmt list asked
  | Match : A.loc * A.expr * A.match_case list -> stmt list asked
  | Fields : cls -> unit asked   (* a class's fields, from its __init__ *)

type listener = { hear : 'a. fscope -> 'a asked -> (unit -> 'a) -> 'a }

let listener : listener option ref = ref None

let ask (type a) fs (what : a asked) (answer : unit -> a) : a =
  match !listener with
  | None -> answer ()
  | Some l -> l.hear fs what answer

(* TRIAL (docs/design/hir-check.md): who checks a function's body in Check.check_function's place *)
let function_ : (menv -> func -> stmt list) option ref = ref None
