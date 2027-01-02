(* SPDX-License-Identifier: MIT *)
(* What a module is written in: one of a closed list, by its name. The name is what a cache's key and the HIR's JSON have (build.ml,
   Hirjson), so that another one is a line here and no new flag beside the others.

   A module says its own with `# snakehead: mode=python`; for one that says nothing, the project file's [[overrides]], its [build], --mode and then
   [default] do (Front_units.dialect_of; docs/options.md). How a module of
   [Python] is taken in the load at hand, all of it as Anys or typed as far as its types are known, is Types.dynamic_mods' and its
   like's. *)

type t =
  | Snakehead  (** its hints bind *)
  | Python  (** dynamic code: as CPython has it *)

(* (the one table of them: [name] and [of_name] are made of it) *)
let table = [ ("snakehead", Snakehead); ("python", Python) ]
let default = Snakehead

(* Those to come, by the version that has them (docs/design/language-modes-plan.md): a module that asks for one is told so *)
let later = [ "system"; "kernel"; "staged" ]

let name d = fst (List.find (fun (_, x) -> x = d) table)
let of_name n = List.assoc_opt n table
