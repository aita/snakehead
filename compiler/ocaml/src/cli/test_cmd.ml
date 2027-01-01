(* SPDX-License-Identifier: MIT *)
(* snakehead test PROGRAM [TESTS...]: the test files on the register VM, and what they test on it too, or with --native the
   release build's compiled C++ (docs/design/test-native.md; Driver.Tests). *)

module Unix = Host_unix

module Tests = Driver.Tests

(* A file compiled to a module that is loaded, into the directory [out]; whether it compiled (what does not is said on stderr) *)
let compile_module ?(quiet = false) ~(project : Semantic.Project.t) ~out (h : Tests.file) =
  Driver.Toolchain.mkdir_p out;
  let options = (match project.pfile with Some p -> [ "--manifest-path"; p ] | None -> []) @ List.concat_map (fun (text, _) -> [ "--config"; text ]) !Semantic.Project.config in
  let null = Unix.openfile (if Sys.win32 then "NUL" else "/dev/null") [ Unix.O_WRONLY ] 0 in
  let argv = Array.of_list ([ Sys.executable_name; "build"; "--lib"; "--vm"; "-X"; "for-tests"; h.path; "-o"; Filename.concat out (h.name ^ ".shbc") ] @ options) in
  let pid = Unix.create_process argv.(0) argv Unix.stdin null (if quiet then null else Unix.stderr) in
  Unix.close null;
  snd (Unix.waitpid [] pid) = Unix.WEXITED 0

(* The test files compiled into [dir], each directory's apart: its path, or None where one does not compile *)
let compile ~project ~dir (f : Tests.file) helpers =
  let out = Filename.concat dir (Filename.concat "modules" (String.sub (Digest.to_hex (Digest.string (Filename.dirname f.path))) 0 8)) in
  if List.for_all (compile_module ~project ~out) (f :: helpers) then Some out else None

(* What has `pytest` and runs the tests: its directory *)
let compile_pytest ~project ~dir =
  let source = List.find_map (fun d -> let f = Filename.concat (Filename.concat d "snakehead_test") "pytest.py" in if Sys.file_exists f then Some f else None)
      (Semantic.Stdmods.search_dirs ()) in
  let out = Filename.concat dir "pytest" in
  (* (compiled from a copy: what is in stdlib/ is a standard module, which no loaded one is) *)
  let copy f =
    Driver.Toolchain.mkdir_p out;
    let path = Filename.concat out "pytest.py" in
    let text = In_channel.with_open_bin f In_channel.input_all in
    Out_channel.with_open_bin path (fun oc -> output_string oc text);
    path in
  match Option.map copy source with
  | Some path when compile_module ~quiet:true ~project ~out { Tests.path; name = "pytest"; tests = []; whole = None; syntax = None; around = []; derived = []; imports = []; mentions = []; sets = []; binds = []; hooks = None } -> out
  | _ -> failwith "stdlib/snakehead_test/pytest.py is not there, or does not compile"

(* [each]: a process for each file, where pytest has one for all *)
let run ~(t : Tests.t) ~dir ~note ~each ~options command =
  let dir = Driver.Toolchain.mkdir_p dir; Unix.realpath dir in   (* (a test may change the current directory) *)
  if t.settings <> [] then Printf.printf "note: not read: %s (what they set up or choose is not so here)\n%!" (String.concat ", " t.settings);
  let pytest = compile_pytest ~project:t.project ~dir in
  (* each conftest.py: the directory of its image, or why none of the tests below it can run *)
  let conftests = List.map (fun ((c : Tests.file), helpers) ->
      let where = match c.syntax, c.whole, c.hooks with
        | Some why, _, _ | None, Some why, _ -> Error why
        | None, None, Some hook -> Error (Printf.sprintf "%s has %s, and pytest's hooks and settings are not supported by Snakehead's pytest yet" (Filename.basename c.path) hook)
        | None, None, None ->
          Option.to_result ~none:(c.path ^ " does not compile as a module that is loaded") (compile ~project:t.project ~dir c helpers) in
      (c.path, (c, where))) t.conftests in
  let tmp = Filename.concat dir "tmp" in
  (* (what the last run's tests wrote into their tmp_path) *)
  let rec remove p =
    match (Unix.lstat p).st_kind with
    | Unix.S_DIR -> Array.iter (fun f -> remove (Filename.concat p f)) (Sys.readdir p); Unix.rmdir p
    | _ -> Sys.remove p
    | exception Unix.Unix_error _ -> () in
  (try remove tmp with Unix.Unix_error _ | Sys_error _ -> ());
  let seen = ref [] in
  let planned = List.map (fun ((f : Tests.file), helpers) ->
      let uses = Option.value (List.assoc_opt f.path t.uses) ~default:[] in
      let broken = List.find_map (fun p -> match snd (List.assoc p conftests) with Error why -> Some why | Ok _ -> None) uses in
      let where = match if f.whole <> None then f.whole else if f.hooks = Some "pytest_plugins" then Some "pytest_plugins: plugins are not supported by Snakehead's pytest yet" else broken with
        | Some why -> Error why
        | None when (not each) && List.mem_assoc f.name !seen ->
          Error (Printf.sprintf "%s has the same name, and one process has one module of a name (rename one, or write each-file = true in [test] of snakehead.toml)" (List.assoc f.name !seen))
        | None when f.syntax <> None -> Error ""
        | None -> Option.to_result ~none:"it does not compile as a module that is loaded" (compile ~project:t.project ~dir f helpers) in
      seen := (f.name, f.path) :: !seen;
      (f, where, uses)) t.files in
  let plan = Filename.concat dir "plan.txt" and running = Filename.concat dir "running.txt" in
  let go files =
    let made = List.filter_map (fun (_, (c, where)) -> match where with Ok d -> Some (c, d) | Error _ -> None) conftests in
    Out_channel.with_open_bin plan (fun oc -> output_string oc (Tests.plan options ~runs:t.runs ~tmp ~initial:t.initial ~conftests:made files));
    Out_channel.with_open_bin running (fun oc -> output_string oc "");
    let exe, args = command in
    let n = Driver.Toolchain.run ~program:true exe (args @ [ plan; running; pytest ]) in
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
  (* (pytest's; of many processes the worst) *)
  let status = Option.value (List.find_opt (fun s -> List.mem s results) [ 4; 2; 1; 0 ]) ~default:5 in
  Printf.printf "%d test file%s, %s\n%!" n (if n = 1 then "" else "s")
    (match status with 0 -> "all passed" | 5 -> "no tests" | 4 -> "no test ran, for the error above" | _ -> "with failures or refusals");
  exit status
