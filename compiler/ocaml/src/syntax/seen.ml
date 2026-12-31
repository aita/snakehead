(* SPDX-License-Identifier: MIT *)
(* What a check asked of the file system, and what it was told: by it a later check of the same program knows that nothing it rests on
   has changed (Driver.Check_cache). The front end asks through this module alone, for the files that are not there too: a new one may come
   before another on the path, or make an import that failed one that does not. Lifetime: the process, once [on] is set. *)

type answer =
  | Read of string  (** the digest of what a file holds *)
  | There of bool
  | Dir of bool  (** whether it is a directory *)
  | Listing of string  (** the digest of a directory's names *)

let on = ref false
let answers : (string * int, answer) Hashtbl.t = Hashtbl.create 64

(* (one answer of each kind for a path: the first, as all of the check was to see the same) *)
let note path answer =
  if !on then begin
    let k = (path, match answer with Read _ -> 0 | There _ -> 1 | Dir _ -> 2 | Listing _ -> 3) in
    if not (Hashtbl.mem answers k) then Hashtbl.replace answers k answer
  end

let file_exists path = let r = Sys.file_exists path in note path (There r); r
let is_directory path = let r = Sys.is_directory path in note path (Dir r); r

let digest_of_names names = Digest.to_hex (Digest.string (String.concat "\n" (List.sort compare (Array.to_list names))))
let readdir path = let names = Sys.readdir path in note path (Listing (digest_of_names names)); names

let read_file path =
  let s = In_channel.with_open_bin path In_channel.input_all in
  if !on then note path (Read (Digest.to_hex (Digest.string s)));
  s

(* Whether the file system would answer so now *)
let holds path = function
  | Read d -> (try Digest.to_hex (Digest.file path) = d with Sys_error _ -> false)
  | There b -> Sys.file_exists path = b
  | Dir b -> (try Sys.is_directory path = b with Sys_error _ -> false)
  | Listing d -> (try digest_of_names (Sys.readdir path) = d with Sys_error _ -> false)
