(* SPDX-License-Identifier: MIT *)
(* The images `snakehead vm --run` keeps, so that a program that has not changed is not compiled again, as CPython keeps
   .pyc files (docs/build.md, "The image cache"). One file a program in the shared cache, <root>/vm/<key>/image.key: what
   the compile read and looked for, what it printed, what the run needs to know of the program, and the image. The key is
   the command (the compiler's path, the directory, the file as it was named, the options and the SNAKEHEAD variables); the rest is in the
   entry and held against the files as they are. A file is taken as unchanged by its size and time, and read only where
   the time differs. Anything that is wrong with an entry makes it a miss. *)

(* A file that was read: its size and time then, and the digest of what was read *)
type file = { size : int; mtime : float; digest : string }

type entry = {
  files : (string * file) list;
  seen : Syntax.Inputs.seen list;
  printed : string list;  (** the warnings, in the order they were printed *)
  loads : bool;  (** the program loads modules (importlib.import_module): shvm must *)
  natives : string list;  (** the C libraries of its standard modules (Driver.Native) *)
  image : string;
}

type t = { dir : string }

let magic = "snakehead vm image 1\n"

let absolute f = if Filename.is_relative f then Filename.concat (Sys.getcwd ()) f else f

(* The entry's place for a command: [words] are all of it that changes what a compile makes, beyond the files. None where
   there is no shared cache (SNAKEHEAD_NO_CACHE). *)
let at words =
  Option.map (fun root ->
      let environment =
        List.sort compare
          (List.filter (fun v -> String.starts_with ~prefix:"SNAKEHEAD" v && not (String.starts_with ~prefix:"SNAKEHEAD_CACHE_DIR=" v))
             (Array.to_list (Unix.environment ()))) in
      let key = Digest.to_hex (Digest.string (String.concat "\000" ((Sys.executable_name :: Sys.getcwd () :: words) @ environment))) in
      { dir = Filename.concat (Filename.concat root "vm") key })
    (Driver.Build.cache_root ())

(* -- watching a compile ------------------------------------------------------------- *)

let files : (string, file) Hashtbl.t = Hashtbl.create 64
let looked : (Syntax.Inputs.seen, unit) Hashtbl.t = Hashtbl.create 256
let warned : string list ref = ref []

(* A file that changed between two reads of one compile: what was made is no one state's, and is not kept *)
let torn = ref false

let stat path =
  let s = Unix.stat path in
  (s.Unix.st_size, s.Unix.st_mtime)

let note path digest (size, mtime) =
  let path = absolute path in
  match Hashtbl.find_opt files path with
  | Some f -> if f.digest <> digest then torn := true
  | None -> Hashtbl.replace files path { size; mtime; digest }

(* The compiler's executable as it was when the command began: one built anew while it compiles made another image *)
let exe_then = ref None

(* From here on: what is read and looked for is the entry's. Before anything of the program is read, its snakehead.build
   and its comment included. *)
let watch () =
  exe_then := (try Some (stat Sys.executable_name) with Unix.Unix_error _ -> None);
  Syntax.Inputs.watch
    ~on_seen:(fun s -> Hashtbl.replace looked s ())
    ~on_read:(fun path contents ->
        let before = stat path in   (* (before the read: a write during it is seen by the next run) *)
        let text = contents () in
        note path (Digest.string text) before;
        text)

(* From here on: the warnings printed are the entry's. From where the compile starts: what is said of the comment or of
   snakehead.build is said at every run, which reads them itself. *)
let listen () = Syntax.Diag.shown := fun line -> warned := line :: !warned

(* -- the entry's file ----------------------------------------------------------------- *)

let text_of e =
  let b = Buffer.create (String.length e.image + 4096) in
  Buffer.add_string b magic;
  List.iter (fun (p, f) -> Printf.bprintf b "file %S %d %h %s\n" p f.size f.mtime (Digest.to_hex f.digest)) e.files;
  List.iter (function
    | Syntax.Inputs.Exists (p, there) -> Printf.bprintf b "exists %S %B\n" p there
    | Syntax.Inputs.Directory (p, there) -> Printf.bprintf b "directory %S %B\n" p there
    | Syntax.Inputs.Listing (p, names) -> Printf.bprintf b "listing %S %s\n" p (Digest.to_hex (Digest.string (String.concat "\000" names)))) e.seen;
  List.iter (Printf.bprintf b "printed %S\n") e.printed;
  if e.loads then Buffer.add_string b "loads\n";
  List.iter (Printf.bprintf b "native %S\n") e.natives;
  Printf.bprintf b "image %d %s\n" (String.length e.image) (Digest.to_hex (Digest.string e.image));
  Buffer.add_string b e.image;
  Buffer.contents b

exception Stale

(* The entry [text] holds, where each thing it says of the file system still holds. A listing is held as its digest, so
   [seen] of an entry read back has none: [refreshed] is its text with the files' times as they are now, where one
   changed and its contents did not. *)
let check text =
  if not (String.starts_with ~prefix:magic text) then raise Stale;
  let refreshed = Buffer.create 4096 and touched = ref false in
  Buffer.add_string refreshed magic;
  let printed = ref [] and loads = ref false and natives = ref [] in
  let rec go at =
    let stop = match String.index_from_opt text at '\n' with Some k -> k | None -> raise Stale in
    let line = String.sub text at (stop - at) in
    let keep () = Buffer.add_string refreshed line; Buffer.add_char refreshed '\n' in
    let hold b = if not b then raise Stale in
    match String.sub line 0 (match String.index_opt line ' ' with Some k -> k | None -> String.length line) with
    | "file" ->
      Scanf.sscanf line "file %S %d %h %s" (fun p size mtime digest ->
          let size', mtime' = stat p in
          hold (size' = size);
          if mtime' = mtime then keep ()
          else begin
            hold (Digest.to_hex (Digest.file p) = digest);
            touched := true;
            Printf.bprintf refreshed "file %S %d %h %s\n" p size mtime' digest
          end);
      go (stop + 1)
    | "exists" -> Scanf.sscanf line "exists %S %B" (fun p there -> hold (Sys.file_exists p = there)); keep (); go (stop + 1)
    | "directory" ->
      Scanf.sscanf line "directory %S %B" (fun p there -> hold ((Sys.file_exists p && Sys.is_directory p) = there));
      keep (); go (stop + 1)
    | "listing" ->
      Scanf.sscanf line "listing %S %s" (fun p digest ->
          let names = List.sort compare (Array.to_list (Sys.readdir p)) in
          hold (Digest.to_hex (Digest.string (String.concat "\000" names)) = digest));
      keep (); go (stop + 1)
    | "printed" -> Scanf.sscanf line "printed %S" (fun s -> printed := s :: !printed); keep (); go (stop + 1)
    | "loads" -> loads := true; keep (); go (stop + 1)
    | "native" -> Scanf.sscanf line "native %S" (fun s -> natives := s :: !natives); keep (); go (stop + 1)
    | "image" ->
      Scanf.sscanf line "image %d %s" (fun length digest ->
          hold (String.length text - stop - 1 = length);
          let image = String.sub text (stop + 1) length in
          hold (Digest.to_hex (Digest.string image) = digest);
          keep ();
          Buffer.add_string refreshed image;
          ({ files = []; seen = []; printed = List.rev !printed; loads = !loads; natives = List.rev !natives; image },
           if !touched then Some (Buffer.contents refreshed) else None))
    | _ -> raise Stale in
  go (String.length magic)

let file_of t = Filename.concat t.dir "image.key"

let write t text = Driver.Toolchain.write_file_atomic (file_of t) text

(* The kept image of the command, if it is still what a compile would make *)
let find t =
  match check (In_channel.with_open_bin (file_of t) In_channel.input_all) with
  | entry, refreshed ->
    (try Option.iter (write t) refreshed with Sys_error _ | Unix.Unix_error _ -> ());
    Driver.Build.mark_used t.dir;
    Some entry
  | exception (Stale | Sys_error _ | Unix.Unix_error _ | Scanf.Scan_failure _ | Failure _ | End_of_file | Invalid_argument _ | Not_found) -> None

(* Keeps [image], which the compile watched since [watch] made; a cache that cannot be written is left as it is *)
let store t ~loads ~natives image =
  try
    (* the compiler itself: a development build changes it and not its version *)
    let exe = Sys.executable_name in
    let now = stat exe in
    note exe (Digest.file exe) now;
    if not !torn && !exe_then = Some now then begin
      let sorted table = List.sort compare (Hashtbl.fold (fun k v acc -> (k, v) :: acc) table []) in
      Driver.Toolchain.mkdir_p t.dir;
      write t (text_of { files = sorted files; seen = List.map fst (sorted looked); printed = List.rev !warned; loads; natives; image });
      Driver.Build.prune_cache (Filename.dirname t.dir)
    end
  with Sys_error _ | Unix.Unix_error _ -> ()
