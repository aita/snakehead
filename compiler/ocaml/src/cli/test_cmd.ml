(* SPDX-License-Identifier: MIT *)
(* snakehead test PROGRAM [TESTS...]: the test files on the register VM, and what they test on it too, or with --native the
   release build's compiled C++ (docs/design/test-native.md; Driver.Tests). *)
module Tests = Driver.Tests

(* The test files compiled into [dir], each directory's apart: its path, or None where one does not compile (said on stderr) *)
let compile ~(project : Semantic.Project.t) ~dir (f : Tests.file) helpers =
  let out = Filename.concat dir (Filename.concat "modules" (String.sub (Digest.to_hex (Digest.string (Filename.dirname f.path))) 0 8)) in
  Driver.Toolchain.mkdir_p out;
  let one (h : Tests.file) =
    let options = match project.pfile with Some p -> [ "--project"; p ] | None -> [] in
    let null = Unix.openfile (if Sys.win32 then "NUL" else "/dev/null") [ Unix.O_WRONLY ] 0 in
    let argv = Array.of_list ([ Sys.executable_name; "vm"; "--module"; h.path; "-o"; Filename.concat out (h.name ^ ".shbc") ] @ options) in
    let pid = Unix.create_process argv.(0) argv Unix.stdin null Unix.stderr in
    Unix.close null;
    snd (Unix.waitpid [] pid) = Unix.WEXITED 0 in
  if List.for_all one (f :: helpers) then Some out else None

let run ~(t : Tests.t) ~dir ~note command =
  let failed = ref 0 in
  if t.conftests <> [] then Printf.printf "note: not read: %s (its fixtures and hooks do not run)\n%!" (String.concat ", " t.conftests);
  List.iter (fun ((f : Tests.file), helpers) ->
      print_endline f.path;
      flush stdout;
      let refused why = incr failed; Printf.printf "refused  %s (the file): %s\n%!" f.name why in
      match f.whole with
      | Some why -> refused why
      | None when f.tests = [] -> refused "it has no function test_*"
      | None ->
        match compile ~project:t.project ~dir f helpers with
        | None -> refused "it does not compile as a module that is loaded"
        | Some modules ->
          let exe, args = command in
          match Driver.Toolchain.run ~program:true exe (args @ [ modules; f.name ] @ List.map Tests.argument f.tests) with
          | 0 -> ()
          | 130 -> exit 130
          | 1 -> incr failed
          | n -> incr failed; Printf.printf "FAILED   %s (the file): the process ended with status %d while its tests ran\n%!" f.name n) t.files;
  let n = List.length t.files in
  Option.iter print_endline note;
  Printf.printf "%d test file%s, %s\n%!" n (if n = 1 then "" else "s") (if !failed = 0 then "all passed" else Printf.sprintf "%d with failures or refusals" !failed);
  exit (if !failed = 0 then 0 else 1)
