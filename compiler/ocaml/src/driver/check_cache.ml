(* SPDX-License-Identifier: MIT *)
(* What `snakehead check` said of a program, kept in the user's cache: a check of what has not changed says it again, errors and
   warnings too, without one (docs/design/check-cache.md, 3 and 4). An entry is found by the command as it was given and by this compiler;
   it holds each question that the front end put to the file system (Syntax.Seen) with its answer, and counts only while all of them
   are answered so. A file that does not read back is none. *)

module S = Syntax.Seen

(* This compiler: the digest of the executable, itself kept by its size and time, as reading it takes longer than a check *)
let compiler = lazy (
  let exe = Sys.executable_name in
  let digest () = Digest.to_hex (Digest.file exe) in
  match Cache.root (), Unix.stat exe with
  | None, _ | exception Unix.Unix_error _ -> digest ()
  | Some root, st ->
    let id = Digest.to_hex (Digest.string (Printf.sprintf "%s %d %d %.9f %.9f" exe st.st_ino st.st_size st.st_mtime st.st_ctime)) in
    let file = Filename.concat (Filename.concat root "compiler") id in
    match In_channel.with_open_bin file In_channel.input_all with
    | d when String.length d = 32 -> d
    | _ | exception Sys_error _ ->
      let d = digest () in
      (try Toolchain.mkdir_p (Filename.dirname file); Toolchain.write_file_atomic file d with Sys_error _ | Unix.Unix_error _ -> ());
      d)

(* The command: its words, where it runs, and what of the environment the compiler reads *)
let key () =
  let env = List.filter (fun v -> String.starts_with ~prefix:"SNAKEHEAD" v && not (String.starts_with ~prefix:"SNAKEHEAD_CACHE_DIR=" v)) (Array.to_list (Unix.environment ())) in
  Digest.to_hex (Digest.string (String.concat "\000" (("check 1" :: Lazy.force compiler :: Sys.getcwd () :: List.tl (Array.to_list Sys.argv)) @ ("" :: List.sort compare env))))

let entry () = Option.map (fun root -> Filename.concat (Filename.concat root "check") (key ())) (Cache.root ())
let file dir = Filename.concat dir "said"

type said = { code : int; out : string; err : string }

let written { code; out; err } answers =
  let b = Buffer.create 4096 in
  Printf.bprintf b "%d %S %S %d\n" code out err (List.length answers);
  List.iter (fun (path, a) ->
      let k, v = match a with S.Read d -> ('r', d) | There t -> ('t', string_of_bool t) | Dir t -> ('d', string_of_bool t) | Listing d -> ('l', d) in
      Printf.bprintf b "%c %s %S\n" k v path) answers;
  let text = Buffer.contents b in
  Digest.to_hex (Digest.string text) ^ "\n" ^ text

let read text =
  match String.index_opt text '\n' with
  | Some 32 when (let rest = String.sub text 33 (String.length text - 33) in Digest.to_hex (Digest.string rest) = String.sub text 0 32) ->
    let ic = Scanf.Scanning.from_string (String.sub text 33 (String.length text - 33)) in
    let said, n = Scanf.bscanf ic "%d %S %S %d\n" (fun code out err n -> ({ code; out; err }, n)) in
    let answers = List.init n (fun _ -> Scanf.bscanf ic "%c %s %S\n" (fun k v path ->
        (path, match k with 'r' -> S.Read v | 't' -> There (bool_of_string v) | 'd' -> Dir (bool_of_string v) | 'l' -> Listing v | _ -> failwith "check cache"))) in
    Some (said, answers)
  | _ -> None

(* What was said, if nothing has changed: said again *)
let again () =
  match entry () with
  | None -> None
  | Some dir ->
    match read (In_channel.with_open_bin (file dir) In_channel.input_all) with
    | Some (said, answers) when List.for_all (fun (path, a) -> S.holds path a) answers ->
      Cache.mark_used dir;
      prerr_string said.err; flush stderr;
      set_binary_mode_out stdout true;
      print_string said.out;
      Some said.code
    | _ | exception (Sys_error _ | Failure _ | Scanf.Scan_failure _ | End_of_file | Invalid_argument _) -> None

(* The end of a check that is kept: its exit code. None yet: one that ended otherwise is not *)
let ended : int option ref = ref None

(* From here on what the process says goes to files, and at its end to where it was to go; and into the cache, if it [ended] *)
let start ~prune =
  match entry () with
  | None -> ()
  | Some dir ->
    let temporary what = Filename.temp_file "snakehead-check" what in
    match temporary ".out", temporary ".err" with
    | exception Sys_error _ -> ()
    | out, err ->
      let turn channel fd path =
        flush channel;
        let was = Unix.dup ~cloexec:true fd and f = Unix.openfile path [ O_WRONLY; O_TRUNC ] 0o600 in
        Unix.dup2 f fd; Unix.close f; was in
      let was_out = turn stdout Unix.stdout out and was_err = turn stderr Unix.stderr err in
      S.on := true;
      at_exit (fun () ->
          flush stdout; flush stderr;
          Unix.dup2 was_out Unix.stdout; Unix.dup2 was_err Unix.stderr;
          let text path = let s = try In_channel.with_open_bin path In_channel.input_all with Sys_error _ -> "" in (try Sys.remove path with Sys_error _ -> ()); s in
          let out = text out and err = text err in
          prerr_string err; flush stderr;
          set_binary_mode_out stdout true;
          print_string out; flush stdout;
          Option.iter (fun code ->
              let answers = List.sort compare (Hashtbl.fold (fun (path, _) a l -> (path, a) :: l) S.answers []) in
              (* (a file that changed while the check ran) *)
              if List.for_all (fun (path, a) -> S.holds path a) answers then
                try
                  Toolchain.mkdir_p dir;
                  Toolchain.write_file_atomic (file dir) (written { code; out; err } answers);
                  Cache.mark_used dir;
                  prune (Filename.dirname dir)
                with Sys_error _ | Unix.Unix_error _ -> ()) !ended)
