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

(* [each]: a process for each file, where pytest has one for all *)
let run ~(t : Tests.t) ~dir ~note ~each ~go_on command =
  let dir = Driver.Toolchain.mkdir_p dir; Unix.realpath dir in   (* (a test may change the current directory) *)
  if t.conftests <> [] then Printf.printf "note: not read: %s (what they set up or choose is not so here)\n%!" (String.concat ", " t.conftests);
  let seen = ref [] in
  let planned = List.map (fun ((f : Tests.file), helpers) ->
      let where = match f.whole with
        | Some why -> Error why
        | None when (not each) && List.mem_assoc f.name !seen ->
          Error (Printf.sprintf "%s has the same name, and one process has one module of a name (rename one, or give --each-file)" (List.assoc f.name !seen))
        | None when f.syntax <> None -> Error ""
        | None -> Option.to_result ~none:"it does not compile as a module that is loaded" (compile ~project:t.project ~dir f helpers) in
      seen := (f.name, f.path) :: !seen;
      (f, where)) t.files in
  let plan = Filename.concat dir "plan.txt" and running = Filename.concat dir "running.txt" in
  let failed = ref false and interrupted = ref false in
  let go files =
    Out_channel.with_open_bin plan (fun oc -> output_string oc (Tests.plan ~go_on files));
    Out_channel.with_open_bin running ignore;
    let exe, args = command in
    let n = Driver.Toolchain.run ~program:true exe (args @ [ plan; running ]) in
    if n = 130 then exit 130;
    let at = In_channel.with_open_bin running In_channel.input_all in
    if n <> 0 || at <> "done" then begin   (* (a test may end the process with 0) *)
      failed := true;
      if n = 2 && at = "done" then interrupted := true
      else if n <> 1 || at <> "done" then
        Printf.printf "FAILED   the process ended with status %d during %s: what comes after it did not run\n%!" n (match at with "" -> "its start" | "done" -> "its end" | _ -> at)
    end in
  if each then List.iter (fun f -> go [ f ]) planned else go planned;
  Option.iter print_endline note;
  let n = List.length t.files in
  let none = List.for_all (fun ((f : Tests.file), _) -> f.whole = None && f.syntax = None && f.tests = []) t.files in
  Printf.printf "%d test file%s, %s\n%!" n (if n = 1 then "" else "s")
    (if !failed then "with failures or refusals" else if none then "no tests" else "all passed");
  (* (pytest's) *)
  exit (if !interrupted then 2 else if !failed then 1 else if none then 5 else 0)
