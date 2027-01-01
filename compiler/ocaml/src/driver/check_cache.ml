(* SPDX-License-Identifier: MIT *)
(* What `snakehead check` said of a program, kept in the user's cache: a check of what has not changed says it again, errors and
   warnings too, without one (docs/design/check-cache.md, 3 and 4). An entry is found by the command as it was given and by this compiler;
   it holds each question that the front end put to the file system (Syntax.Seen) with its answer, and counts only while all of them
   are answered so. A file that does not read back is none. *)

module Unix = Host_unix

module S = Syntax.Seen

(* The command: its words, where it runs, and what of the environment the compiler reads *)
let key () =
  let env = List.filter (fun v -> String.starts_with ~prefix:"SNAKEHEAD" v && not (String.starts_with ~prefix:"SNAKEHEAD_CACHE_DIR=" v)) (Array.to_list (Unix.environment ())) in
  Digest.to_hex (Digest.string (String.concat "\000" (("check 1" :: Lazy.force Cache.compiler :: Sys.getcwd () :: List.tl (Array.to_list Sys.argv)) @ [ string_of_bool !Syntax.Diag.painted ] @ ("" :: List.sort compare env))))

let entry () = Option.map (fun root -> Filename.concat (Filename.concat root "check") (key ())) (Cache.root ())
let file dir = Filename.concat dir "said"

type said = { code : int; out : string; err : string }

module J = Syntax.Json

let written { code; out; err } answers =
  let answer (path, a) =
    let k, v = match a with S.Read d -> ("r", d) | There t -> ("t", string_of_bool t) | Dir t -> ("d", string_of_bool t) | Listing d -> ("l", d) in
    J.List [ J.String k; J.String path; J.String v ] in
  let text = J.to_string (J.List [ J.Int code; J.String out; J.String err; J.List (List.map answer answers) ]) in
  Digest.to_hex (Digest.string text) ^ "\n" ^ text

let read text =
  match String.index_opt text '\n' with
  | Some 32 when (let rest = String.sub text 33 (String.length text - 33) in Digest.to_hex (Digest.string rest) = String.sub text 0 32) ->
    (match J.of_string (String.sub text 33 (String.length text - 33)) with
     | J.List [ J.Int code; J.String out; J.String err; J.List answers ] ->
       let answers = List.map (function
           | J.List [ J.String k; J.String path; J.String v ] ->
             (path, match k with "r" -> S.Read v | "t" -> There (bool_of_string v) | "d" -> Dir (bool_of_string v) | "l" -> Listing v | _ -> failwith "check cache")
           | _ -> failwith "check cache") answers in
       Some ({ code; out; err }, answers)
     | _ -> None)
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
    | _ | exception (Sys_error _ | Failure _ | Invalid_argument _ | J.Error _) -> None

(* What was written into a file, with the lines' ends that a program gives: on Windows the translated compiler's streams write "\r\n" there
   too, which would be made "\r\r\n" where it is said again *)
let lines text =
  if not Sys.win32 then text
  else String.concat "\n" (List.map (fun l -> if String.ends_with ~suffix:"\r" l then String.sub l 0 (String.length l - 1) else l) (String.split_on_char '\n' text))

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
      flush stdout; flush stderr;
      let turn fd path =
        let was = Unix.dup fd and f = Unix.openfile path [ O_WRONLY; O_TRUNC ] 0o600 in
        Unix.dup2 f fd; Unix.close f; was in
      let was_out = turn Unix.stdout out and was_err = turn Unix.stderr err in
      S.on := true;
      at_exit (fun () ->
          flush stdout; flush stderr;
          Unix.dup2 was_out Unix.stdout; Unix.dup2 was_err Unix.stderr;
          let text path = let s = try In_channel.with_open_bin path In_channel.input_all with Sys_error _ -> "" in (try Sys.remove path with Sys_error _ -> ()); s in
          let out = lines (text out) and err = lines (text err) in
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
