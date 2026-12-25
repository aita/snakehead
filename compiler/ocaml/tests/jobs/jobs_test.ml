(* SPDX-License-Identifier: MIT *)
(* Jobs.run when a job's [on_success] raises: the job is a failure, so no job listed after
   it starts, but the jobs already running are waited for (their output files are read and
   removed, and no process is left behind) before the exception is raised.

   A signal sent to the process that runs jobs, or one program, alone: what it runs is ended,
   its output files are removed, and it ends by that signal (POSIX).

   The jobs are this very program, run with `child SECONDS FILE`: it sleeps and then writes FILE.
   `sleeper FILE` writes its process id to FILE and sleeps; `jobs DIR` and `one DIR` run two
   sleepers as jobs and one through Toolchain.run. *)

let () =
  match Array.to_list Sys.argv with
  | [ _; "child"; seconds; file ] ->
    Unix.sleepf (float_of_string seconds);
    Out_channel.with_open_bin file (fun oc -> output_string oc "done");
    exit 0
  | [ _; "sleeper"; file ] ->
    Out_channel.with_open_bin (file ^ ".part") (fun oc -> output_string oc (string_of_int (Unix.getpid ())));
    Sys.rename (file ^ ".part") file;
    Unix.sleepf 60.0;
    exit 0
  | [ _; "jobs"; dir ] ->
    let sleeper n = Driver.Jobs.job ~on_success:(fun () -> print_endline "on_success ran")
        { Driver.Toolchain.prog = Sys.executable_name; args = [ "sleeper"; Filename.concat dir n ]; env = None; quiet = true } in
    Driver.Jobs.run ~count:2 ~explain:false [ sleeper "p0"; sleeper "p1"; sleeper "p2" ];
    exit 0
  | [ _; "one"; dir ] -> exit (Driver.Toolchain.run ~quiet:true Sys.executable_name [ "sleeper"; Filename.concat dir "p0" ])
  | _ -> ()

let failures = ref 0

let check what ok =
  if not ok then begin
    incr failures;
    print_endline ("FAIL " ^ what)
  end

let child ?(on_success = fun () -> ()) seconds file =
  Driver.Jobs.job ~on_success { Driver.Toolchain.prog = Sys.executable_name; args = [ "child"; string_of_float seconds; file ]; env = None; quiet = true }

(* [mode] (jobs or one, with [count] sleepers running), sent [signal] once they run *)
let signalled mode count (name, signal) =
  let check what = check (Printf.sprintf "%s, %s: %s" mode name what) in
  let dir = Filename.temp_dir "snakehead_jobs" "" in
  let logs = Filename.concat dir "tmp" in
  Unix.mkdir logs 0o700;
  let env = Array.append [| "TMPDIR=" ^ logs |]
      (Array.of_list (List.filter (fun v -> not (String.starts_with ~prefix:"TMPDIR=" v)) (Array.to_list (Unix.environment ())))) in
  let pid = Unix.create_process_env Sys.executable_name [| Sys.executable_name; mode; dir |] env Unix.stdin Unix.stdout Unix.stderr in
  let files = List.init count (fun i -> Filename.concat dir ("p" ^ string_of_int i)) in
  let rec wait_for tries ok = ok () || (tries > 0 && (Unix.sleepf 0.02; wait_for (tries - 1) ok)) in
  check "the sleepers started" (wait_for 1500 (fun () -> List.for_all Sys.file_exists files));
  let sleepers = List.filter_map (fun f -> int_of_string_opt (In_channel.with_open_bin f In_channel.input_all)) files in
  check "their output files exist" (Array.length (Sys.readdir logs) = count);
  Unix.kill pid signal;
  let status = ref None in
  check "it ended" (wait_for 1000 (fun () ->
      match Unix.waitpid [ Unix.WNOHANG ] pid with
      | 0, _ -> false
      | _, s -> status := Some s; true));
  check "by the signal" (!status = Some (Unix.WSIGNALED signal));
  check "nothing it ran is left" (List.for_all (fun p -> match Unix.kill p 0 with
      | () -> Unix.kill p Sys.sigkill; false
      | exception Unix.Unix_error (Unix.ESRCH, _, _) -> true) sleepers);
  check "no other job started" (not (Sys.file_exists (Filename.concat dir "p2")));
  check "no output file is left" (Sys.readdir logs = [||]);
  Array.iter (fun f -> Sys.remove (Filename.concat logs f)) (Sys.readdir logs);
  Sys.rmdir logs;
  Array.iter (fun f -> Sys.remove (Filename.concat dir f)) (Sys.readdir dir);
  Sys.rmdir dir

let () =
  if not Sys.win32 then
    List.iter (fun s -> signalled "jobs" 2 s; signalled "one" 1 s) [ ("SIGTERM", Sys.sigterm); ("SIGHUP", Sys.sighup); ("SIGINT", Sys.sigint) ]

let () =
  let dir = Filename.temp_dir "snakehead_jobs" "" in
  let marker n = Filename.concat dir n in
  let exists n = Sys.file_exists (marker n) in
  Fun.protect ~finally:(fun () -> Array.iter (fun f -> Sys.remove (Filename.concat dir f)) (Sys.readdir dir); Sys.rmdir dir) (fun () ->
      (* a (quick) succeeds and its on_success raises while b (slow) is running; c is listed after a
         and waits for it: it never starts *)
      let a = Driver.Jobs.job ~provides:[ "a" ] ~on_success:(fun () -> failwith "boom")
          { Driver.Toolchain.prog = Sys.executable_name; args = [ "child"; "0.1"; marker "a" ]; env = None; quiet = true } in
      let b = child 1.5 (marker "b") in
      let c = Driver.Jobs.job ~waits:[ "a" ]
          { Driver.Toolchain.prog = Sys.executable_name; args = [ "child"; "0.1"; marker "c" ]; env = None; quiet = true } in
      let raised = match Driver.Jobs.run ~count:2 ~explain:false [ a; b; c ] with
        | () -> None
        | exception Failure m -> Some m in
      check "the exception of on_success is raised" (raised = Some "boom");
      check "the job running was waited for" (exists "b");
      check "a job waiting for the failed one did not start" (not (exists "c"));
      (* without an exception, as before *)
      let ran = ref 0 in
      Driver.Jobs.run ~count:2 ~explain:false [ child ~on_success:(fun () -> incr ran) 0.05 (marker "d"); child ~on_success:(fun () -> incr ran) 0.05 (marker "e") ];
      check "on_success of each job that succeeded runs" (!ran = 2 && exists "d" && exists "e"));
  if !failures > 0 then exit 1;
  print_endline "jobs: ok"
