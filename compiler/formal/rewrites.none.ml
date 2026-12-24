(* SPDX-License-Identifier: MIT *)
(* The same for a compiler without lib/opt. *)
let run ~project:(_ : Semantic.Project.t) (_ : Hir.program) : int = failwith "this compiler has no rewrites (--opt)"
