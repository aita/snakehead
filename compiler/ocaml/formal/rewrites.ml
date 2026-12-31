(* SPDX-License-Identifier: MIT *)
(* The rewrites of the HIR (src/opt), as a build runs them before its back end; without two that the checks do not read yet: a call's
   function put in its place (inline) and a library's generators written into their loops (spread). *)

(* Rewrites [p], and says how many places it rewrote *)
let run ~(project : Semantic.Project.t) (p : Hir.program) : int =
  Opt.configure ~inline:false ~small:project.small ~command:None ~project:project.opt;
  Opt.off := Opt.Spread.rewrite.name :: !Opt.off;
  List.fold_left (fun n (_, vs) -> n + List.length (List.filter (fun (v : Opt.Rewrite.verdict) -> v.refused = None) vs)) 0 (Opt.run p)
