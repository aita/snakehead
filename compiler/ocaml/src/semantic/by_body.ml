(* SPDX-License-Identifier: MIT *)
(* What is known of each body of a program, by the body itself: two that are written alike are two. *)

module Table = Hashtbl.Make (struct
    type t = Hir.stmt list
    let equal = ( == )
    let hash = Hashtbl.hash
  end)
