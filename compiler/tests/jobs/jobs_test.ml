(* SPDX-License-Identifier: MIT *)
(* Jobs.run when a job's [on_success] raises: the job is a failure, so no job listed after
   it starts, but the jobs already running are waited for (their output files are read and
   removed, and no process is left behind) before the exception is raised.

   The jobs are this very program, run with `child SECONDS FILE`: it sleeps and then writes FILE. *)

let () =
  match Array.to_list Sys.argv with
  | [ _; "child"; seconds; file ] ->
    Unix.sleepf (float_of_string seconds);
    Out_channel.with_open_bin file (fun oc -> output_string oc "done");
    exit 0
  | _ -> ()

let failures = ref 0

let check what ok =
  if not ok then begin
    incr failures;
    print_endline ("FAIL " ^ what)
  end

let child ?(on_success = fun () -> ()) seconds file =
  Driver.Jobs.job ~on_success { Driver.Toolchain.prog = Sys.executable_name; args = [ "child"; string_of_float seconds; file ]; env = None; quiet = true }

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
