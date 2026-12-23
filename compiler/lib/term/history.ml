(* SPDX-License-Identifier: MIT *)
(* What was typed in earlier sessions: a file of the user's state, an entry a line, each a JSON
   string, so that an entry of several lines is one. An entry is added as it is made: two sessions at
   once lose none of each other's. *)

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

let write_file p flags entries =
  let oc = open_out_gen flags 0o600 p in
  Fun.protect ~finally:(fun () -> close_out_noerr oc) (fun () -> List.iter (fun e -> output_string oc (encode e ^ "\n")) entries)

(* The entries, the last first. A history that cannot be read or written is none: no error stops a
   session for it. *)
let load file =
  match In_channel.with_open_bin file In_channel.input_all with
  | exception Sys_error _ -> []
  | text ->
    let entries = List.fold_left (fun acc l -> match decode l with Some e -> e :: acc | None -> acc) [] (String.split_on_char '\n' text) in
    let count = List.length entries in
    if count <= limit then entries
    else begin
      let kept = List.filteri (fun i _ -> i < limit) entries in
      (* (rewritten only when it is well past the limit, beside the file and moved over it) *)
      if count > limit + (limit / 5) then begin
        let tmp = Printf.sprintf "%s.%d" file (Unix.getpid ()) in
        try write_file tmp [ Open_wronly; Open_creat; Open_trunc; Open_binary ] (List.rev kept); Sys.rename tmp file
        with Sys_error _ | Unix.Unix_error _ -> ()
      end;
      kept
    end

let add file entry =
  try
    make_dir (Filename.dirname file);
    write_file file [ Open_wronly; Open_creat; Open_append; Open_binary ] [ entry ]
  with Sys_error _ | Unix.Unix_error _ -> ()
