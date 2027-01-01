(* SPDX-License-Identifier: MIT *)
(* snakehead build --timings: the report of what Syntax.Timing recorded during one build. A table
   on stderr (stdout is the build's: --explain's lines and the executable), and the same numbers
   with more detail in <dir>/<program>.timings.json ("version": 1; written whole or not at all,
   and removed when a timed build begins, so a failed build leaves none):

   - "program": the program's name; "unchanged": whether the build found nothing changed;
     "total": the build's seconds (below);
   - "context": what was built: the toolchain, the compiler, the profile, debug information,
     LTO, the form (modules or headers);
   - "stages": seconds per stage, in the order they ran: inputs (is anything changed?), parse,
     infer, check, analyses, lower, emit (each module's files), digests, program (the whole
     program's part: main, the source map, the interface summaries), write, plan (the keys, what
     is up to date), compile (the jobs, run in parallel), link, record (the inputs of the next
     build), then other (the rest of the total: the runtime found, the lock, the notices), so
     the stages add up to the total;
   - "modules": seconds per module of the stages that run module by module (lower, emit);
   - "jobs": each compile job: its line, when it started (seconds after the build's start), how
     long it ran, its exit status;
   - "functions": each module's functions (namespace-scope and member functions, by qualified C++
     name) with a digest of their C++, comment lines dropped (Cppgen.Emit.function_digests). Two
     builds' files say which functions an edit changed: the per-function grain B6's cache is to
     keep. Empty when the build found nothing changed and generated nothing: such a build
     overwrites the file too.
   - "facts": each lowering's record of the whole-program facts it read (B6,
     Semantic.Facts), by module and owner (a function's, method's or class's stable key): the
     size of the record and a digest of it (sorted, so independent of read order). A lowering
     cache's key is the module's own digest and this one; two builds' files say which records an
     edit changed. Empty unless the build lowered (as "functions").

   The total is the build's wall-clock time from its start to the notices written. *)

module Json = Syntax.Json

let json_float f = Json.Float (Float.round (f *. 1e6) /. 1e6)

let report ~dir ~program ~unchanged ~functions ~facts ~context =
  let total = Syntax.Timing.now () -. !Syntax.Timing.start in
  let stages = List.map (fun (n, r) -> (n, !r)) !Syntax.Timing.phases in
  let stages = stages @ [ ("other", Float.max 0.0 (total -. List.fold_left (fun acc (_, s) -> acc +. s) 0.0 stages)) ] in
  let jobs = List.rev !Syntax.Timing.jobs in
  let details = List.rev !Syntax.Timing.details in
  let file = Filename.concat dir (program ^ ".timings.json") in
  let json = Json.Assoc [
      ("version", Json.Int 1);
      ("program", Json.String program);
      ("context", Json.Assoc (List.map (fun (k, v) -> (k, Json.String v)) context));
      ("unchanged", Json.Bool unchanged);
      ("total", json_float total);
      ("stages", Json.List (List.map (fun (n, s) -> Json.Assoc [ ("stage", Json.String n); ("seconds", json_float s) ]) stages));
      ("modules", Json.List (List.map (fun (st, m, s) -> Json.Assoc [ ("stage", Json.String st); ("module", Json.String m); ("seconds", json_float s) ]) details));
      ("jobs", Json.List (List.map (fun (l, start, s, status) ->
           Json.Assoc [ ("job", Json.String l); ("start", json_float start); ("seconds", json_float s); ("status", Json.Int status) ]) jobs));
      ("functions", Json.Assoc (List.map (fun (m, fs) ->
           (m, Json.List (List.map (fun (n, d) -> Json.Assoc [ ("name", Json.String n); ("digest", Json.String d) ]) fs))) functions));
      (* B6: the whole-program facts each function's, method's or class's lowering read, by
         owner, with the size of the record and a digest of it (sorted, so independent of the
         order lowering read them in). Two builds' files say which lowering would have to run
         again were the lowered C++ cached. *)
      ("facts", Json.Assoc (List.map (fun (m, fs) ->
           (m, Json.List (List.map (fun (owner, count, d) ->
                Json.Assoc [ ("owner", Json.String owner); ("count", Json.Int count); ("digest", Json.String d) ]) fs))) facts)) ] in
  Toolchain.write_file_atomic file (Json.to_lines json ^ "\n");
  let line name s extra = prerr_endline (Printf.sprintf "  %-10s %8.3f%s" name s extra) in
  prerr_endline ("timings (seconds)" ^ if unchanged then ", nothing changed:" else ":");
  List.iter (fun (n, s) ->
      let extra =
        if n = "compile" && jobs <> [] then
          let l, _, longest, _ = List.fold_left (fun ((_, _, b, _) as best) ((_, _, s, _) as j) -> if s > b then j else best) (List.hd jobs) jobs in
          let busy = List.fold_left (fun acc (_, _, s, _) -> acc +. s) 0.0 jobs in
          let k = List.length jobs in
          Printf.sprintf "  (%d %s, %.3f s in all; the longest %.3f s: %s)" k (if k = 1 then "job" else "jobs") busy longest l
        else if (n = "lower" || n = "emit") && details <> [] then
          let ms = List.filter (fun (st, _, _) -> st = n) details in
          if ms = [] then ""
          else
            let _, m, worst = List.fold_left (fun ((_, _, b) as best) ((_, _, s) as d) -> if s > b then d else best) (List.hd ms) ms in
            let k = List.length ms in
            Printf.sprintf "  (%d %s; the longest %.3f s: %s)" k (if k = 1 then "module" else "modules") worst m
        else "" in
      line n s extra) stages;
  line "total" total "";
  prerr_endline ("  (" ^ file ^ ")")
