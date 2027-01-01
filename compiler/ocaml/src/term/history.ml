(* SPDX-License-Identifier: MIT *)
(* What was typed in earlier sessions: a file of the user's state, an entry a line, each a JSON
   string, so that an entry of several lines is one. An entry is added as it is made: two sessions at
   once lose none of each other's. *)

module Unix = Host_unix

let limit = 10_000

(* The file, by the environment [getenv]: SNAKEHEAD_HISTORY ("" for none), else in the user's state directory *)
let path ?(getenv = Sys.getenv_opt) () =
  let set n = match getenv n with Some "" | None -> None | some -> some in
  match getenv "SNAKEHEAD_HISTORY" with
  | Some "" -> None
  | Some p -> Some p
  | None ->
    let under d = Filename.concat (Filename.concat d "snakehead") "repl_history" in
    if Sys.win32 then Option.map under (set "LOCALAPPDATA")
    else match set "XDG_STATE_HOME" with
      | Some d when not (Filename.is_relative d) -> Some (under d)
      | _ -> Option.map (fun h -> under (Filename.concat (Filename.concat h ".local") "state")) (set "HOME")

let encode s =
  let b = Buffer.create (String.length s + 8) in
  Buffer.add_char b '"';
  String.iter (fun c -> match c with
      | '"' -> Buffer.add_string b "\\\""
      | '\\' -> Buffer.add_string b "\\\\"
      | '\n' -> Buffer.add_string b "\\n"
      | '\t' -> Buffer.add_string b "\\t"
      | c when Char.code c < 32 -> Buffer.add_string b (Printf.sprintf "\\u%04x" (Char.code c))
      | c -> Buffer.add_char b c) s;
  Buffer.add_char b '"';
  Buffer.contents b

(* None: no JSON string (a line cut by a crash, or not this program's) *)
let decode line =
  let n = String.length line in
  let b = Buffer.create n in
  let rec go i =
    if i = n - 1 then if line.[i] = '"' then Some (Buffer.contents b) else None
    else if i >= n then None
    else match line.[i] with
      | '"' -> None
      | '\\' when i + 2 < n -> (
        let simple c = Buffer.add_char b c; go (i + 2) in
        match line.[i + 1] with
        | 'n' -> simple '\n' | 't' -> simple '\t' | 'r' -> simple '\r' | 'b' -> simple '\b' | 'f' -> simple '\012'
        | ('"' | '\\' | '/') as c -> simple c
        | 'u' when i + 6 < n -> (
          match int_of_string_opt ("0x" ^ String.sub line (i + 2) 4) with
          | Some c when Uchar.is_valid c -> Buffer.add_utf_8_uchar b (Uchar.of_int c); go (i + 6)
          | _ -> None)
        | _ -> None)
      | c -> Buffer.add_char b c; go (i + 1) in
  if n >= 2 && line.[0] = '"' then go 1 else None

let rec make_dir d =
  if not (Sys.file_exists d) then begin
    make_dir (Filename.dirname d);
    try Unix.mkdir d 0o700 with Unix.Unix_error (Unix.EEXIST, _, _) -> ()
  end

(* [f fd] with the file open and to itself among the sessions, which each take the same lock: an entry
   added while another session writes the file anew would go to the one that is replaced. All is read
   and written by [fd], since the lock goes with the first descriptor of the file that is closed.
   [f] may close it (a system may replace no open file). *)
let rec locked file f =
  let fd = Unix.openfile file [ Unix.O_RDWR; Unix.O_CREAT; Unix.O_APPEND; Unix.O_CLOEXEC ] 0o600 in
  let close () = try Unix.close fd with Unix.Unix_error _ -> () in
  let same () =
    let a = Unix.fstat fd in
    match Unix.stat file with
    | b -> a.st_ino = b.st_ino && a.st_dev = b.st_dev
    | exception Unix.Unix_error _ -> false in
  let rec lock () = try Unix.lockf fd Unix.F_LOCK 0 with Unix.Unix_error (Unix.EINTR, _, _) -> lock () in
  match lock (); if Sys.win32 || same () then Some (f fd) else None with   (* (replaced while this one waited) *)
  | Some r -> close (); r
  | None -> close (); locked file f
  | exception e -> close (); raise e

let write_all fd s =
  let rec go i = if i < String.length s then go (i + Unix.write_substring fd s i (String.length s - i)) in
  go 0

let read_all fd =
  let b = Buffer.create 65536 and part = Bytes.create 65536 in
  let rec go () = match Unix.read fd part 0 (Bytes.length part) with 0 -> Buffer.contents b | n -> Buffer.add_subbytes b part 0 n; go () in
  go ()

let entries_of text = List.fold_left (fun acc l -> match decode l with Some e -> e :: acc | None -> acc) [] (String.split_on_char '\n' text)

let newest entries = List.filteri (fun i _ -> i < limit) entries

(* The entries, the last first. A history that cannot be read or written is none: no error stops a
   session for it. *)
let load file =
  match In_channel.with_open_bin file In_channel.input_all with
  | exception Sys_error _ -> []
  | text ->
    let entries = entries_of text in
    (* written anew only when it is well past the limit, beside the file and moved over it once all of
       it is on the disk *)
    if List.length entries > limit + (limit / 5) then
      (try
         locked file (fun fd ->
             let tmp = Printf.sprintf "%s.%d" file (Unix.getpid ()) in
             let kept = List.rev (newest (entries_of (read_all fd))) in
             let out = Unix.openfile tmp [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC; Unix.O_CLOEXEC ] 0o600 in
             match write_all out (String.concat "" (List.map (fun e -> encode e ^ "\n") kept)); Unix.fsync out; Unix.close out with
             | () -> if Sys.win32 then Unix.close fd; Sys.rename tmp file
             | exception e -> (try Unix.close out with Unix.Unix_error _ -> ()); (try Sys.remove tmp with Sys_error _ -> ()); raise e)
       with Sys_error _ | Unix.Unix_error _ -> ());
    newest entries

let add file entry =
  try
    make_dir (Filename.dirname file);
    locked file (fun fd -> write_all fd (encode entry ^ "\n"))
  with Sys_error _ | Unix.Unix_error _ -> ()
