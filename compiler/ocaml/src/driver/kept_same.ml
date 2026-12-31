(* SPDX-License-Identifier: MIT *)
(* The test of what a load of a module keeps for the next one (Semantic.Unchanged.verified): it is compared whole, trees and
   tables, with what the load before kept. Not in the checker itself: python_of_ocaml has no comparison of values of any type. *)

let bindings t = List.sort compare (Hashtbl.fold (fun k v l -> (k, v) :: l) t [])

let differ (a : Semantic.Front.kept) (b : Semantic.Front.kept) =
  let all (k : Semantic.Front.kept) =
    (k.kast, k.kparsed, (bindings k.kdefs, bindings k.kdefs0, bindings k.knames, bindings k.kaliases, bindings k.kexported),
     (bindings k.ktop_lines, bindings k.kforeign), (k.noted, k.constants, k.scanned, k.dyn), k.kreads, List.sort compare k.kuses, k.told) in
  compare (all a) (all b) <> 0

let on () = Semantic.Front.kept_differ := differ
