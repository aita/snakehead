(* SPDX-License-Identifier: MIT *)
(* snakehead build --timings (COMPILER.md "Build speed", step 0): wall-clock seconds per stage
   of a build, per module for the stages that work module by module, and per compile job. Off
   unless [enabled]: then [phase] is a call of its function and nothing is recorded.

   The stages are recorded where they run (the front end in Semantic.Front, the lowering and the
   emission in Driver.Build, the jobs in Driver.Jobs) and reported by Driver.Build at the end of
   the build. *)

let enabled = ref false

let now () = Unix.gettimeofday ()

(* each stage's total, in the order the stages first ran *)
let phases : (string * float ref) list ref = ref []

(* (stage, module, seconds) of the stages that run per module, in the order they ran *)
let details : (string * string * float) list ref = ref []

(* (label, start since [start], seconds, exit status) of each compile job, in the order they ended *)
let jobs : (string * float * float * int) list ref = ref []

let start = ref 0.0

let reset () =
  phases := [];
  details := [];
  jobs := [];
  start := now ()

let add name seconds =
  match List.assoc_opt name !phases with
  | Some r -> r := !r +. seconds
  | None -> phases := !phases @ [ (name, ref seconds) ]

(* Run [f] as (part of) stage [name], for module [m] when it is given. *)
let phase ?m name f =
  if not !enabled then f ()
  else begin
    let t = now () in
    Fun.protect f ~finally:(fun () ->
        let d = now () -. t in
        add name d;
        Option.iter (fun m -> details := (name, m, d) :: !details) m)
  end

(* Add the time since [t] (a [now ()]) to stage [name]: for a stage made of several bindings. *)
let since name t = if !enabled then add name (now () -. t)

let job ~label ~started ~seconds ~status =
  if !enabled then jobs := (label, started -. !start, seconds, status) :: !jobs
