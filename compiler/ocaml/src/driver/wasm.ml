(* SPDX-License-Identifier: MIT *)
(* Running a WebAssembly build (specification 4.4): node runs the .js beside its .wasm. A
   error there has no return address; the runtime reports the generated function and its
   wasm offset from the JavaScript stack, which this turns into the C++ line (Emscripten's
   emsymbolizer reads the DWARF of the -g build) and the Python line (the source map
   beside the program), so the report reads as on the native toolchains. *)

module Unix = Host_unix

let node () =
  match Sys.getenv_opt "EMSDK_NODE" with
  | Some n when Sys.file_exists n -> n
  | _ -> (
    match Toolchain.find_on_path (try Sys.getenv "PATH" with Not_found -> "") "node" with
    | Some n -> n
    | None -> failwith "node not found (emsdk_env.sh sets EMSDK_NODE)")

(* The source map: for each generated file (one per module), the Python file and (C++ line,
   Python line, Python source) records in order. *)
let read_smap path =
  if not (Sys.file_exists path) then []
  else
    let lines = String.split_on_char '\n' (Syntax.Parse.read_file path) in
    let sections = ref [] in
    List.iter (fun raw ->
        let l = String.trim raw in
        match (String.split_on_char ' ' l, !sections) with
        | "file" :: cpp :: rest, _ -> sections := (cpp, String.concat " " rest, ref []) :: !sections
        (* a method CPython generates from this C++ line (Decls_classes.generated_method): read as the
           record before it, and passed where the report walks out to its caller *)
        | [ "g"; a ], (_, _, records) :: _ -> (
          match (int_of_string_opt a, !records) with
          | Some c, (_, p, src, _) :: _ -> records := (c, p, src, true) :: !records
          | Some c, [] -> records := (c, 0, "", true) :: !records
          | None, _ -> ())
        | a :: b :: rest, (_, _, records) :: _ -> (
          match (int_of_string_opt a, int_of_string_opt b) with
          | Some c, Some p -> records := (c, p, String.concat " " rest, false) :: !records
          | _ -> ())
        | _ -> ()) lines;
    List.rev_map (fun (cpp, py, records) -> ((cpp, py), List.rev !records)) !sections

(* The last record at or before a C++ line: the Python statement it belongs to. *)
let python_line records cpp_line =
  List.fold_left (fun acc (c, p, src, _) -> if c <= cpp_line then Some (p, src) else acc) None records

(* Whether a C++ line is in a method CPython generates (a `g` record). *)
let generated_line records cpp_line =
  List.fold_left (fun acc (c, _, _, g) -> if c <= cpp_line then g else acc) false records

(* emsymbolizer's frames for an offset, innermost first: "file:line:column" lines. *)
let symbolize em wasm offset =
  let tool = Filename.concat (Filename.dirname em) "emsymbolizer" in
  (* Windows: emsdk's launcher, emsymbolizer.exe *)
  let tool = if Sys.win32 && not (Sys.file_exists tool) then tool ^ ".exe" else tool in
  if not (Sys.file_exists tool) then []
  else
    let out = Toolchain.capture tool [ wasm; offset ] in
    List.filter_map (fun l ->
        let l = String.trim l in
        match List.rev (String.split_on_char ':' l) with
        | col :: line :: file_rev when int_of_string_opt col <> None && int_of_string_opt line <> None ->
          Some (String.concat ":" (List.rev file_rev), int_of_string line)
        | line :: file_rev when int_of_string_opt line <> None -> Some (String.concat ":" (List.rev file_rev), int_of_string line)
        | _ -> None) (String.split_on_char '\n' out)

(* The first "  in f (wasm offset 0x..,0x..)" at [from] or after: where it is, all of it, and the offsets *)
let rec offset_line report from =
  let mark = " (wasm offset " in
  match Syntax.Find.first mark report from with
  | None -> None
  | Some k ->
    let first = k + String.length mark in
    let hex c = Syntax.Find.digit c || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F') in
    let rec offsets i =
      if not (Syntax.Find.at "0x" report i) then None
      else
        let e = Syntax.Find.run hex report (i + 2) in
        if e = i + 2 || e >= String.length report then None
        else if report.[e] = ',' then offsets (e + 1)
        else if report.[e] = ')' then Some e
        else None in
    (* the "  in " before it, on its line: the first *)
    let line = match String.rindex_from_opt report k '\n' with Some i when i + 1 > from -> i + 1 | _ -> from in
    match offsets first, Syntax.Find.first "  in " report line with
    | Some e, Some start when start + 5 <= k -> Some (start, String.sub report start (e + 1 - start), String.sub report first (e - first))
    | _ -> offset_line report (k + 1)

(* The report with each "  in f (wasm offset 0x..)" replaced by the Python and C++ lines (a
   error in a cleanup has two tracebacks: its context's, then its own). [frames] gives an
   offset's frames, innermost first (emsymbolizer's; a test passes its own); a frame in no
   generated file, or a program without a source map, leaves the line as it was. *)
let rec rewrite_with ?(from = 0) ~frames ~smap report =
  match offset_line report from with
  | None -> report
  | Some (start, whole, offset) ->
    let replacement =
      match smap with
      | [] -> None
      | sections ->
        let in_generated (f, line) =
          List.find_map (fun ((cpp, py), records) ->
              if Filename.basename f = cpp then Some (cpp, py, records, line) else None) sections in
        (* several offsets (an error reported at the caller of a method CPython generates): the
           first frame, inline frames included, in the program's own code; otherwise, and for
           one offset, the innermost frame in a generated file (inlined runtime frames first) *)
        let offsets = String.split_on_char ',' offset in
        let program =
          if List.length offsets < 2 then None
          else List.find_map (fun o ->
              List.find_map (fun fr ->
                  match in_generated fr with
                  | Some (_, _, records, line) as found when not (generated_line records line) -> found
                  | _ -> None) (frames o)) offsets in
        match (match program with Some _ -> program | None -> List.find_map in_generated (frames (List.hd offsets))) with
        | None -> None
        | Some (cpp_file, py_file, records, cpp_line) -> (
          match python_line records cpp_line with
          | Some (py_line, src) ->
            Some (Printf.sprintf "  File \"%s\", line %d\n    %s\n  (generated C++: %s, line %d)" py_file py_line src cpp_file cpp_line)
          | None -> Some (Printf.sprintf "  (generated C++: %s, line %d)" cpp_file cpp_line))
    in
    let r = Option.value replacement ~default:whole in
    let report = String.sub report 0 start ^ r ^ String.sub report (start + String.length whole)
                   (String.length report - start - String.length whole) in
    rewrite_with ~from:(start + String.length r) ~frames ~smap report

(* The program's .wasm and .snkmap beside its .js (either name may be given). *)
let program_files exe =
  let base = Filename.remove_extension exe in
  (base ^ ".wasm", base ^ ".snkmap")

(* snakehead run's rewriting, and snakehead symbolize's: a report the program printed when something
   other than `snakehead run` ran it (node directly, a browser, a host embedding it). *)
let rewrite_report ~em ~exe report =
  let wasm, smap = program_files exe in
  rewrite_with ~frames:(symbolize em wasm) ~smap:(read_smap smap) report

(* Run the program under node; an error report on stderr is rewritten line by line as it
   passes (each "  in f (wasm offset ..)" is one line), so a long-running program's report
   is not held back until it exits. *)
let run ~em exe args =
  let node = node () in
  let wasm, smap_file = program_files exe in
  let smap = read_smap smap_file in
  let frames = symbolize em wasm in
  let r, w = Unix.pipe () in
  let pid = Unix.create_process node (Array.of_list (node :: exe :: args)) Unix.stdin Unix.stdout w in
  Unix.close w;
  (* a line at a time, as it comes *)
  let show line = prerr_string (rewrite_with ~frames ~smap line); prerr_newline () in
  let part = Bytes.create 4096 in
  let rec go line = match Unix.read r part 0 4096 with
    | 0 -> if line <> "" then show line
    | n ->
      (match List.rev (String.split_on_char '\n' (line ^ Bytes.sub_string part 0 n)) with
       | rest :: whole -> List.iter show (List.rev whole); go rest
       | [] -> go "")
    | exception Unix.Unix_error (Unix.EINTR, _, _) -> go line in
  go "";
  Unix.close r;
  let _, status = Unix.waitpid [] pid in
  match status with Unix.WEXITED c -> c | Unix.WSIGNALED _ | Unix.WSTOPPED _ -> 255
