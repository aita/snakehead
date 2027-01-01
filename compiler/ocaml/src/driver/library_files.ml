(* SPDX-License-Identifier: MIT *)
(* The C++ of the standard modules that all development builds share (docs/design/check-cache.md, 7), as files: four texts, each made
   once by this compiler (Shared_library.make) and kept in the user's cache, or shipped beside the compiler. *)

module Unix = Host_unix

(* Of a program with dynamic code, whose classes have tables for it, and of one that imports threading, whose shared objects have a lock *)
type kind = { dynamic : bool; threads : bool }

let kinds = [ { dynamic = false; threads = false }; { dynamic = false; threads = true }; { dynamic = true; threads = false }; { dynamic = true; threads = true } ]
let kind_name k = (if k.dynamic then "dynamic" else "typed") ^ if k.threads then "-threads" else ""
let kind_of_name n = List.find_opt (fun k -> kind_name k = n) kinds

(* What the text is made of: the compiler, stdlib/ and the system it is for (Syntax.Implicit_import.target; the sources read sys.platform) *)
let key = lazy (Standard.key () ^ "-" ^ (if Sys.win32 then "win32" else "unix"))

type t = {
  dir : string;
  units : (string * string list) list;  (** each after those that it imports, with them; an import cycle's too *)
  members : (string * string) list;  (** the modules of the import cycles, each with its cycle's unit *)
}

let read path = In_channel.with_open_bin path In_channel.input_all
let words s = List.filter (( <> ) "") (String.split_on_char ' ' s)
let lines s = List.filter (( <> ) "") (String.split_on_char '\n' s)

(* The file that is written last, and says that the others are whole and what they were made of *)
let made_file = "made"

(* [trusted]: a release's, which came with this compiler *)
let read_dir ?(trusted = false) dir =
  match read (Filename.concat dir made_file) with
  | exception Sys_error _ -> None
  | text -> (
      match lines text with
      | k :: rest when trusted || k = Lazy.force key ->
        let units = List.filter_map (fun l -> match words l with "unit" :: n :: imports -> Some (n, imports) | _ -> None) rest in
        let members = List.filter_map (fun l -> match words l with [ "member"; m; u ] -> Some (m, u) | _ -> None) rest in
        Some { dir; units; members }
      | _ -> None)

let file t n ext = match read (Filename.concat t.dir (n ^ ext)) with s -> Some s | exception Sys_error _ -> None

(* Where they are: SNAKEHEAD_LIBRARY_CPP, what is shipped beside the compiler, the cache. Those of another compiler or library are as none *)
let shipped () = match Sys.getenv_opt "SNAKEHEAD_LIBRARY_CPP" with
  | Some d when d <> "" -> [ d ]
  | _ -> let here = Filename.dirname Sys.executable_name in [ Filename.concat here "library-cpp"; Filename.concat (Filename.dirname here) "library-cpp" ]

let cached () = Option.map (fun root -> Filename.concat (Filename.concat root "library") (Lazy.force key)) (Cache.root ())

(* A release's own (tools/dist.py) *)
let of_release () = if Sys.getenv_opt "SNAKEHEAD_LIBRARY_CPP" <> None then None else Standard.in_release "lib/library-cpp"

let find k =
  let place d = Filename.concat d (kind_name k) in
  match Option.bind (of_release ()) (fun d -> read_dir ~trusted:true (place d)) with
  | Some t -> Some t
  | None -> List.find_map (fun d -> read_dir (place d)) (shipped () @ Option.to_list (cached ()))

(* The text of [k], made if there is none, in a process of its own: the compiler's tables are one program's *)
let get ?(quiet = false) k =
  match find k, cached () with
  (* (the cache's own alone: a release is not written to) *)
  | Some t, own -> if own = Some (Filename.dirname t.dir) then Cache.mark_used (Filename.dirname t.dir); Some t
  | None, None -> None
  | None, Some root ->
    let dir = Filename.concat root (kind_name k) in
    Toolchain.mkdir_p dir;
    Toolchain.with_lock dir (fun () ->
        match read_dir dir with
        | Some t -> Some t
        | None ->
          if not quiet then Syntax.Diag.notice "note: compiling the standard library to the C++ that all development builds share, once";
          let argv = [| Sys.executable_name; "prebuild"; "-X"; "library-cpp=" ^ kind_name k; "-o"; dir |] in
          let pid = Unix.create_process Sys.executable_name argv Unix.stdin Unix.stderr Unix.stderr in
          (match Unix.waitpid [] pid with
           | _, Unix.WEXITED 0 -> Cache.mark_used root; read_dir dir
           | _ -> Syntax.Diag.notice "note: that failed: the program's own C++ of the library is compiled"; None))
