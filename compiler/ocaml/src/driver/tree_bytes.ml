(* SPDX-License-Identifier: MIT *)
(* A value as bytes, and back, by the compiler that wrote them: Marshal and Obj, which python_of_ocaml has not. It writes in the place of a call of
   these the functions of the value's type instead (its README, "A value as bytes"); [kind] alone is of runtime/tree_bytes.py. *)

(* What tells this compiler's files from another's *)
let kind = ""

(* [v], whose strings that begin with the directory [at] are of it (the translated compiler writes them as such, and they come back as those of
   the reader's: [moved] is for these here) *)
let to_bytes ~at:(_ : string) v = Marshal.to_string v []
(* (an option, for a function that gives a value of any type is one that raises) *)
let of_bytes ~at:(_ : string) s from = Some (Marshal.from_string s from)

(* [v], a value of its own, with its strings that begin with [from] as those of [dir], in it *)
let moved ~from ~dir v =
  let n = String.length from in
  let rec go o =
    if Obj.is_block o && Obj.tag o < Obj.no_scan_tag then
      for i = 0 to Obj.size o - 1 do
        let x = Obj.field o i in
        if Obj.is_block x && Obj.tag x = Obj.string_tag then begin
          let s : string = Obj.obj x in
          if String.starts_with ~prefix:from s then Obj.set_field o i (Obj.repr (dir ^ String.sub s n (String.length s - n)))
        end
        else go x
      done in
  go (Obj.repr v)

(* What stands for [v], wherever the directory [at] is *)
let digest ~at v =
  let copy = Marshal.from_string (Marshal.to_string v [ Marshal.No_sharing ]) 0 in
  moved ~from:at ~dir:"<stdlib>" copy;
  Digest.to_hex (Digest.string (Marshal.to_string copy [ Marshal.No_sharing ]))
