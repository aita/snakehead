(* SPDX-License-Identifier: MIT *)
(* The test of what a load of a module keeps for the next one (Semantic.Unchanged.verified): it is compared whole, trees and
   tables, with what the load before kept. Not in the checker itself: python_of_ocaml has no comparison of values of any type. *)

let bindings t = List.sort compare (Hashtbl.fold (fun k v l -> (k, v) :: l) t [])

let differ (a : Semantic.Front_units.kept) (b : Semantic.Front_units.kept) =
  let all (k : Semantic.Front_units.kept) =
    (k.kast, k.kparsed, (bindings k.kdefs, bindings k.kdefs0, bindings k.knames, bindings k.kaliases, bindings k.kexported),
     (bindings k.ktop_lines, bindings k.kforeign), (k.noted, k.constants, k.scanned, k.dyn), k.kreads, List.sort compare k.kuses, k.told) in
  compare (all a) (all b) <> 0

(* Whether what a module tells now is what its file has ([first]: and no more) *)
let same_told ~first (now : Semantic.Library_store.told) (kept : Semantic.Library_store.told) =
  let same now kept =
    List.for_all (fun e -> List.exists (fun x -> compare x e = 0) now) kept && (not first || List.compare_lengths now kept = 0) in
  let a = now.entries and b = kept.entries in
  now.unordered = kept.unordered && now.walrus = kept.walrus
  && same a.ignores b.ignores && same a.own b.own && same a.words b.words && same a.shown_names b.shown_names && same a.constant_of b.constant_of
  && same a.of_methods b.of_methods && same a.none_params b.none_params && same a.of_def b.of_def && same a.unhinted b.unhinted
  && same a.generated b.generated && same a.passes_on b.passes_on && same a.source_names b.source_names && same a.alone b.alone
  && same a.attr_places b.attr_places && same a.attr_values b.attr_values && same a.loops_made b.loops_made && same a.own_enums b.own_enums && same a.flag_enums b.flag_enums && same a.enum_values b.enum_values
  && same a.protocol_names b.protocol_names

let on () =
  Semantic.Front_units.kept_differ := differ;
  Semantic.Front_units.same_said := same_told
