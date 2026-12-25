(* SPDX-License-Identifier: MIT *)
(* `snakehead check` compares its tree with CPython's ast for each file of the program
   (specification 7.1), when CPython and tests/parser/ast_dump.py are present. One CPython
   process dumps every file (`ast_dump.py --batch LIST`: the files' paths, one a line, in a file;
   a line of output each, empty for a file CPython could not parse), not one process a file. *)

type result = Same | Different of string | Unavailable of string

(* CPython's dumps of [files], in order, or why there are none. *)
let cpython_dumps ~root files =
  let script = Filename.concat root "tests/parser/ast_dump.py" in
  let python = Toolchain.find_on_path (try Sys.getenv "PATH" with Not_found -> "") (if Sys.win32 then "python.exe" else "python3") in
  match python with
  | None -> Error "python not found"
  | Some _ when not (Sys.file_exists script) -> Error (script ^ " not found")
  | Some py ->
    let list = Filename.temp_file "snakehead" ".files" in
    let out = Fun.protect ~finally:(fun () -> try Sys.remove list with Sys_error _ -> ()) (fun () ->
        Toolchain.write_file list (String.concat "" (List.map (fun f -> f ^ "\n") files));
        Toolchain.capture py [ "-I"; script; "--batch"; list ]) in
    (* a line is whole when its newline was written: the piece after the last newline is empty when
       the output ended whole, and what CPython wrote before it died when not (it must not be
       read as a dump that differs) *)
    let lines = match List.rev (String.split_on_char '\n' out) with _ :: whole -> Array.of_list (List.rev whole) | [] -> [||] in
    Ok (List.mapi (fun i _ -> if i < Array.length lines then String.trim lines.(i) else "") files)

(* [file]'s tree against CPython's dump of it. *)
let compare_file ~expected file =
  let ours = Syntax.Dump.module_ (Syntax.Parse.module_ (Syntax.Parse.read_file file)) in
  if expected = "" then Unavailable "CPython could not parse the file"
  else if expected = ours then Same
  else begin
    let n = min (String.length expected) (String.length ours) in
    let i = ref 0 in
    while !i < n && expected.[!i] = ours.[!i] do incr i done;
    let lo = max 0 (!i - 60) in
    let cut s = String.sub s lo (min 120 (String.length s - lo)) in
    Different (Printf.sprintf "snakehead:   ...%s\n  CPython: ...%s" (cut ours) (cut expected))
  end
