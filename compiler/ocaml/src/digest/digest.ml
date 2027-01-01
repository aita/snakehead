(* SPDX-License-Identifier: MIT *)
(* digest FILE...: an OCaml module whose [value] is a digest of the files' names and texts and of the OCaml that compiles them *)
let () =
  let files = List.sort compare (List.tl (Array.to_list Sys.argv)) in
  let text = String.concat "\n" (Sys.ocaml_version :: List.map (fun f -> Filename.basename f ^ " " ^ Digest.to_hex (Digest.file f)) files) in
  Printf.printf "let value = \"%s\"\n" (Digest.to_hex (Digest.string text))
