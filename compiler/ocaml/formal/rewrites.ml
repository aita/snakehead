(* SPDX-License-Identifier: MIT *)
(* The rewrites of the HIR (src/opt), as a build runs them before its back end. *)

(* Rewrites [p], and says how many places it rewrote *)
let run ~(project : Semantic.Project.t) (p : Hir.program) : int =
  Opt.configure ~inline:false ~small:project.small ~command:None ~project:project.opt;
  List.fold_left (fun n (_, vs) -> n + List.length (List.filter (fun (v : Opt.Rewrite.verdict) -> v.refused = None) vs)) 0 (Opt.run p)
