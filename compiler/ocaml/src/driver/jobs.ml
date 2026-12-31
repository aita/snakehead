(* SPDX-License-Identifier: MIT *)
(* The build's jobs (COMPILER.md "Build speed", S3): the compiler processes of a build, run by
   up to N at a time, each as soon as the jobs it waits for have succeeded. A worker is a system
   thread blocked in waitpid, which OCaml's Unix supports on Windows too.

   The output reads as a serial build's: each job's output (stdout and stderr) is kept in a file
   and printed whole, in the order the jobs are listed (a topological order), once the jobs
   before it have been printed; --explain's line of a job is printed with it. When a job fails,
   no job listed after it starts, the ones listed before it still run (as a serial build would
   have run them), and the build fails with the first failure in the list's order, printed
   last. A job's [on_success] that raises is that job's failure: no later job starts, the jobs
   running are waited for, and the exception is raised when they are done.

   A signal that ends this process (Toolchain.stoppable) ends the jobs running: each is sent
   SIGTERM and waited for, its output file is removed, no [on_success] runs (so no key is written
   for what it was making), and then the process ends by the signal. A compiler's own children
   are its own to end: GCC's cc1plus may run on for a moment. *)

type t = {
  provides : string list;  (** the names other jobs wait for *)
  waits : string list;  (** the names this job waits for (a name no job in the list provides is ready) *)
  label : string option;  (** the line --explain prints for it *)
  name : string option;  (** what --timings calls it (default: its label, else its program) *)
  step : Toolchain.step;
  weight : int;  (** how long it is likely to take, as the bytes of a source: the longest ones start first *)
  on_success : unit -> unit;  (** run in the scheduling thread when the job succeeded *)
}

let job ?(provides = []) ?(waits = []) ?label ?name ?(weight = 0) ?(on_success = fun () -> ()) step =
  { provides; waits; label; name; step; weight; on_success }

(* The default number of jobs: SNAKEHEAD_JOBS, or the machine's cores. *)
let default_count () =
  match Option.bind (Sys.getenv_opt "SNAKEHEAD_JOBS") int_of_string_opt with
  | Some n when n > 0 -> n
  | _ -> max 1 (Domain.recommended_domain_count ())

type state = Pending | Running | Done of int * string  (** exit status, output *)

let read_and_remove f =
  let text = try In_channel.with_open_bin f In_channel.input_all with Sys_error _ -> "" in
  (try Sys.remove f with Sys_error _ -> ());
  text

(* Run [jobs] with at most [count] processes at a time. *)
let run ?(count = default_count ()) ~explain (jobs : t list) =
  let js = Array.of_list jobs in
  let n = Array.length js in
  let provider = Hashtbl.create 64 in
  Array.iteri (fun i j -> List.iter (fun name -> Hashtbl.replace provider name i) j.provides) js;
  let waits = Array.mapi (fun i j ->
      let ds = List.sort_uniq compare (List.filter_map (Hashtbl.find_opt provider) j.waits) in
      List.iter (fun d -> if d >= i then invalid_arg "Jobs.run: a job waits for one listed after it") ds;
      ds) js in
  (* the priority: the longest chain of jobs waiting on this one, by their weights (the critical path first; a long job
     begun last would run alone at the end), then the list's order. A job that is short costs a process all the same *)
  let own i = 20_000 + js.(i).weight in
  let height = Array.init n own in
  for i = n - 1 downto 0 do
    List.iter (fun d -> height.(d) <- max height.(d) (height.(i) + own d)) waits.(i)
  done;
  let state = Array.make n Pending in
  let m = Mutex.create () in
  let finished = Queue.create () in
  let running = ref 0 in
  (* what the scheduling thread sleeps on: a byte per job finished and per signal. A pipe and not
     a condition: a signal's handler may write to it. The handler's write never blocks (POSIX): a
     full pipe wakes the reader already. It is closed once no job runs, as a thread that waits
     for one writes to it. *)
  let wake_r, wake_w = Unix.pipe ~cloexec:true () in
  if not Sys.win32 then Unix.set_nonblock wake_w;
  let wake () = try ignore (Unix.write wake_w (Bytes.make 1 '.') 0 1) with Unix.Unix_error _ -> () in
  Fun.protect ~finally:(fun () -> if !running = 0 then (Unix.close wake_r; Unix.close wake_w)) @@ fun () ->
  Toolchain.stoppable ~wake @@ fun got ->
  let pids = Array.make n None in
  let first_failed = ref n and printed = ref 0 in
  (* the exception an [on_success] raised, and the job it was of *)
  let raised : (int * exn * Printexc.raw_backtrace) option ref = ref None in
  (* the jobs waiting for each job, and how many of its waits each job still has *)
  let dependents = Array.make n [] in
  Array.iteri (fun i ds -> List.iter (fun d -> dependents.(d) <- i :: dependents.(d)) ds) waits;
  let remaining = Array.map List.length waits in
  (* each job's start and run time (snakehead build --timings) *)
  let started = Array.make n 0.0 and seconds = Array.make n 0.0 in
  let launch i =
    let s = js.(i).step in
    let log = Filename.temp_file "snakehead" ".log" in
    let fd = Unix.openfile log [ Unix.O_WRONLY; Unix.O_TRUNC; Unix.O_CLOEXEC ] 0o600 in
    let env = match s.env with Some e -> e | None -> Unix.environment () in
    state.(i) <- Running;
    incr running;
    started.(i) <- Unix.gettimeofday ();
    match Unix.create_process_env s.prog (Array.of_list (s.prog :: s.args)) env Unix.stdin fd fd with
    | pid ->
      Unix.close fd;
      pids.(i) <- Some pid;
      ignore (Thread.create (fun () ->
          let code = match snd (Toolchain.waitpid pid) with Unix.WEXITED c -> c | Unix.WSIGNALED _ | Unix.WSTOPPED _ -> 255 in
          let ended = Unix.gettimeofday () in
          Mutex.lock m;
          seconds.(i) <- ended -. started.(i);
          Queue.push (i, code, log) finished;
          (* (with the lock: the job is taken from the queue, and the pipe closed, after this) *)
          wake ();
          Mutex.unlock m) ())
    | exception Unix.Unix_error (e, _, _) ->
      Unix.close fd;
      Out_channel.with_open_bin log (fun oc -> output_string oc (s.prog ^ ": " ^ Unix.error_message e ^ "\n"));
      Mutex.lock m;
      Queue.push (i, 127, log) finished;
      wake ();
      Mutex.unlock m in
  (* print the jobs done, in the list's order, up to the first one not done (or the failure) *)
  let print_done () =
    let continue = ref true in
    while !continue && !printed < n && !printed <= !first_failed do
      match state.(!printed) with
      | Done (code, out) ->
        let j = js.(!printed) in
        if explain then Option.iter (fun l -> print_endline l; flush stdout) j.label;
        if out <> "" && ((not j.step.quiet) || code <> 0) then (prerr_string out; flush stderr);
        incr printed
      | Pending | Running -> continue := false
    done in
  (* the jobs finished, waiting for one at least; [] when a signal came. The pipe is read first,
     so that it never holds more than a few bytes; one of a job already taken only goes round
     again. *)
  let buf = Bytes.create 64 in
  let rec take ~stopping =
    (try ignore (Unix.read wake_r buf 0 64) with Unix.Unix_error (Unix.EINTR, _, _) -> ());
    Mutex.lock m;
    let items = List.of_seq (Queue.to_seq finished) in
    Queue.clear finished;
    Mutex.unlock m;
    if items <> [] || (got () <> None && not stopping) then items else take ~stopping in
  let forget (i, _, log) =
    decr running;
    pids.(i) <- None;
    try Sys.remove log with Sys_error _ -> () in
  let rec stop () =
    if !running > 0 then begin
      List.iter forget (take ~stopping:true);
      stop ()
    end in
  let rec loop () =
    let ready = List.filter (fun i -> state.(i) = Pending && i < !first_failed && remaining.(i) = 0) (List.init n Fun.id) in
    let ready = List.stable_sort (fun a b -> compare height.(b) height.(a)) ready in
    let slots = count - !running in
    List.iteri (fun k i -> if k < slots then launch i) ready;
    if !running > 0 then begin
      let items = take ~stopping:false in
      if got () <> None then begin
        List.iter forget items;
        Array.iter (Option.iter Toolchain.stop_child) pids;
        stop ();
        failwith "interrupted"   (* (not seen: the signal ends the process first) *)
      end;
      List.iter (fun (i, code, log) ->
          decr running;
          pids.(i) <- None;
          Syntax.Timing.job
            ~label:(match js.(i).name, js.(i).label with Some l, _ | None, Some l -> l | None, None -> Filename.basename js.(i).step.prog)
            ~started:started.(i) ~seconds:seconds.(i) ~status:code;
          state.(i) <- Done (code, read_and_remove log);
          if code = 0 then begin
            List.iter (fun d -> remaining.(d) <- remaining.(d) - 1) dependents.(i);
            (try js.(i).on_success ()
             with e ->
               let bt = Printexc.get_raw_backtrace () in
               if Option.is_none !raised then raised := Some (i, e, bt);
               first_failed := min !first_failed i)
          end
          else first_failed := min !first_failed i) items;
      print_done ();
      loop ()
    end in
  loop ();
  print_done ();
  (match !raised with
   | Some (i, e, bt) when i = !first_failed -> Printexc.raise_with_backtrace e bt
   | Some _ | None -> ());
  if !first_failed < n then
    match state.(!first_failed) with
    | Done (code, _) -> failwith (Printf.sprintf "%s failed (exit status %d)" (Filename.basename js.(!first_failed).step.prog) code)
    | Pending | Running -> assert false
