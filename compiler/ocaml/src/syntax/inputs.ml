(* SPDX-License-Identifier: MIT *)
(* What a compile reads of the file system: the files it read, and the names it looked for, there or not. A cache of what a
   compile made (the CLI's Vm_cache) watches them: a later run may take it while each of these still holds. Every read of
   a source goes through Parse.read_file, and every look for one through [exists], [is_directory] and [readdir]. Nobody
   watches unless [watch] says so. *)

type seen =
  | Exists of string * bool  (** whether a file or a directory is there *)
  | Directory of string * bool  (** whether a directory is there *)
  | Listing of string * string list  (** the names in a directory *)

let seen : (seen -> unit) ref = ref ignore

(* Around the read of a file: what watches sees the file as it is before the read, and what was read of it *)
let read : (string -> (unit -> string) -> string) ref = ref (fun _ contents -> contents ())

let watch ~on_seen ~on_read =
  seen := on_seen;
  read := on_read

let exists path =
  let b = Sys.file_exists path in
  !seen (Exists (path, b));
  b

let is_directory path =
  let b = Sys.file_exists path && Sys.is_directory path in
  !seen (Directory (path, b));
  b

let readdir path =
  let names = List.sort compare (Array.to_list (Sys.readdir path)) in
  !seen (Listing (path, names));
  names
