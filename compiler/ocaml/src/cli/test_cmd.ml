(* SPDX-License-Identifier: MIT *)
(* snakehead test PROGRAM [TESTS...]: the test files on the register VM, and what they test on it too, or with --native the
   release build's compiled C++ (docs/design/test-native.md; Driver.Tests). *)
module Tests = Driver.Tests

(* A file compiled to a module that is loaded, into the directory [out]; whether it compiled (what does not is said on stderr) *)
let compile_module ?(quiet = false) ~(project : Semantic.Project.t) ~out (h : Tests.file) =
  Driver.Toolchain.mkdir_p out;
  let options = match project.pfile with Some p -> [ "--project"; p ] | None -> [] in
  let null = Unix.openfile (if Sys.win32 then "NUL" else "/dev/null") [ Unix.O_WRONLY ] 0 in
  let argv = Array.of_list ([ Sys.executable_name; "vm"; "--module"; "--for-tests"; h.path; "-o"; Filename.concat out (h.name ^ ".shbc") ] @ options) in
  let pid = Unix.create_process argv.(0) argv Unix.stdin null (if quiet then null else Unix.stderr) in
  Unix.close null;
  snd (Unix.waitpid [] pid) = Unix.WEXITED 0

let short text = String.sub (Digest.to_hex (Digest.string text)) 0 8

(* The test files compiled into [dir], each directory's apart: its path, or None where one does not compile *)
let compile ~project ~dir (f : Tests.file) helpers =
  let out (f : Tests.file) = Filename.concat dir (Filename.concat "modules" (short (Filename.dirname f.path))) in
  if List.for_all (fun h -> compile_module ~project ~out:(out h) h) (f :: helpers) then Some (out f) else None

let copy source path =
  let text = In_channel.with_open_bin source In_channel.input_all in
  Out_channel.with_open_bin path (fun oc -> output_string oc text)

(* A conftest.py, as a module of another name: a process has one of a name, and each directory may have a conftest.py *)
let compile_conftest ~project ~dir (c : Tests.file) helpers =
  let name = "conftest_" ^ short (Filename.dirname c.path) in
  let out = Filename.concat dir (Filename.concat "modules" (short (Filename.dirname c.path))) in
  Driver.Toolchain.mkdir_p out;
  let path = Filename.concat out (name ^ ".py") in
  copy c.path path;
  if compile_module ~project ~out (Tests.nothing ~name path) && List.for_all (fun (h : Tests.file) -> compile ~project ~dir h [] <> None) helpers then Some (out, name) else None

(* What tmp_path gives is in a directory of the run's own, which is removed after it if all went well. (A link in it is removed, not
   what it leads to) *)
let rec remove path =
  try
    if (Unix.lstat path).st_kind = Unix.S_DIR then begin
      Array.iter (fun n -> remove (Filename.concat path n)) (Sys.readdir path);
      Unix.rmdir path
    end else Unix.unlink path
  with Unix.Unix_error _ | Sys_error _ -> ()

(* What has `pytest` and runs the tests: its directory *)
let compile_pytest ~project ~dir =
  let source = List.find_map (fun d -> let f = Filename.concat (Filename.concat d "snakehead_test") "pytest.py" in if Sys.file_exists f then Some f else None)
      (Semantic.Stdmods.search_dirs ()) in
  let out = Filename.concat dir "pytest" in
  (* (compiled from a copy: what is in stdlib/ is a standard module, which no loaded one is) *)
  let taken f =
    Driver.Toolchain.mkdir_p out;
    let path = Filename.concat out "pytest.py" in
    copy f path;
    path in
  match Option.map taken source with
  | Some path when compile_module ~quiet:true ~project ~out (Tests.nothing ~name:"pytest" path) -> out
  | _ -> failwith "stdlib/snakehead_test/pytest.py is not there, or does not compile"

(* [each]: a process for each file, where pytest has one for all *)
let run ~(t : Tests.t) ~dir ~note ~each ~options command =
  let dir = Driver.Toolchain.mkdir_p dir; Unix.realpath dir in   (* (a test may change the current directory) *)
  if t.settings <> [] then Printf.printf "note: not read: %s (what they set up or choose is not so here)\n%!" (String.concat ", " t.settings);
  let pytest = compile_pytest ~project:t.project ~dir in
  let conftests = List.filter_map (fun ((c : Tests.file), helpers, first) ->
      if c.whole <> None then None else Some (c, first, compile_conftest ~project:t.project ~dir c helpers)) t.conftests in
  let failed = List.filter_map (fun ((c : Tests.file), _, made) -> if made = None then Some c.path else None) conftests in
  let conftests = List.filter_map (fun (c, first, made) -> Option.map (fun (out, name) -> (c, first, out, name)) made) conftests in
  let temporary = if List.mem "tmp_path" t.needs then Unix.realpath (Filename.temp_dir "snakehead-test-" "") else "" in
  let seen = ref [] in
  let planned = List.map (fun ((f : Tests.file), helpers) ->
      let where = match f.whole with
        | Some why -> Error why
        | None when (not each) && List.mem_assoc f.name !seen ->
          Error (Printf.sprintf "%s has the same name, and one process has one module of a name (rename one, or give --each-file)" (List.assoc f.name !seen))
        | None when f.syntax <> None -> Error ""
        | None when List.exists (fun c -> List.mem c failed) f.conftests ->
          Error (List.find (fun c -> List.mem c failed) f.conftests ^ " does not compile as a module that is loaded")
        | None -> Option.to_result ~none:"it does not compile as a module that is loaded" (compile ~project:t.project ~dir f helpers) in
      seen := (f.name, f.path) :: !seen;
      (f, where)) t.files in
  let plan = Filename.concat dir "plan.txt" and running = Filename.concat dir "running.txt" in
  let runs = ref 0 in
  let go files =
    incr runs;
    let temporary = if temporary = "" then "" else let d = Filename.concat temporary (string_of_int !runs) in Unix.mkdir d 0o700; d in
    Out_channel.with_open_bin plan (fun oc -> output_string oc (Tests.plan options ~runs:t.runs ~conftests files));
    Out_channel.with_open_bin running ignore;
    let exe, args = command in
    let n = Driver.Toolchain.run ~program:true exe (args @ [ plan; running; pytest; temporary ]) in
    if n = 130 then exit 130;
    let at = In_channel.with_open_bin running In_channel.input_all in
    if at = "done" && List.mem n [ 0; 1; 2; 4; 5 ] then n   (* (a test may end the process with 0) *)
    else begin
      Printf.printf "FAILED   the process ended with status %d during %s: what comes after it did not run\n%!" n (match at with "" -> "its start" | "done" -> "its end" | _ -> at);
      1
    end in
  let results = if each then List.map (fun f -> go [ f ]) planned else [ go planned ] in
  Option.iter print_endline note;
  let n = List.length t.files in
  if temporary <> "" then
    let empty = Array.for_all (fun d -> Sys.readdir (Filename.concat temporary d) = [||]) (Sys.readdir temporary) in
    if empty || List.for_all (fun s -> s = 0 || s = 5) results then remove temporary else Printf.printf "note: what the tests left in tmp_path is in %s\n%!" temporary;
  (* (pytest's; of many processes the worst) *)
  let status = Option.value (List.find_opt (fun s -> List.mem s results) [ 4; 2; 1; 0 ]) ~default:5 in
  Printf.printf "%d test file%s, %s\n%!" n (if n = 1 then "" else "s")
    (match status with 0 -> "all passed" | 5 -> "no tests" | 4 -> "no test ran, for the error above" | _ -> "with failures or refusals");
  exit status
