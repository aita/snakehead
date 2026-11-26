(* Running a WebAssembly build (specification 4.4): node runs the .js beside its .wasm. A
   fault there has no return address; the runtime reports the generated function and its
   wasm offset from the JavaScript stack, which this turns into the C++ line (Emscripten's
   emsymbolizer reads the DWARF of the -g build) and the Python line (the source map
   beside the program), so the report reads as on the native toolchains. *)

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
        | "file" :: cpp :: py :: _, _ -> sections := (cpp, py, ref []) :: !sections
        | a :: b :: rest, (_, _, records) :: _ -> (
          match (int_of_string_opt a, int_of_string_opt b) with
          | Some c, Some p -> records := (c, p, String.concat " " rest) :: !records
          | _ -> ())
        | _ -> ()) lines;
    List.rev_map (fun (cpp, py, records) -> ((cpp, py), List.rev !records)) !sections

(* The last record at or before a C++ line: the Python statement it belongs to. *)
let python_line records cpp_line =
  List.fold_left (fun acc (c, p, src) -> if c <= cpp_line then Some (p, src) else acc) None records

(* emsymbolizer's frames for an offset, innermost first: "file:line:column" lines. *)
let symbolize em wasm offset =
  let tool = Filename.concat (Filename.dirname em) "emsymbolizer" in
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

(* The report with each "  in f (wasm offset 0x..)" replaced by the Python and C++ lines (a
   fault in a cleanup has two tracebacks: its context's, then its own). [frames] gives an
   offset's frames, innermost first (emsymbolizer's; a test passes its own); a frame in no
   generated file, or a program without a source map, leaves the line as it was. *)
let rec rewrite_with ?(from = 0) ~frames ~smap report =
  let re = Str.regexp "  in \\(.*\\) (wasm offset \\(0x[0-9a-fA-F]+\\))" in
  match Str.search_forward re report from with
  | exception Not_found -> report
  | start ->
    let whole = Str.matched_string report and offset = Str.matched_group 2 report in
    let replacement =
      match smap with
      | [] -> None
      | sections ->
        (* the innermost frame in a generated file: inlined runtime frames come first *)
        match List.find_map (fun (f, line) ->
            List.find_map (fun ((cpp, py), records) ->
                if Filename.basename f = cpp then Some (cpp, py, records, line) else None) sections) (frames offset) with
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

(* Run the program under node; a fault report on stderr is rewritten line by line as it
   passes (each "  in f (wasm offset ..)" is one line), so a long-running program's report
   is not held back until it exits. *)
let run ~em exe args =
  let node = node () in
  let wasm, smap_file = program_files exe in
  let smap = read_smap smap_file in
  let frames = symbolize em wasm in
  let r, w = Unix.pipe ~cloexec:true () in
  let pid = Unix.create_process node (Array.of_list (node :: exe :: args)) Unix.stdin Unix.stdout w in
  Unix.close w;
  let ic = Unix.in_channel_of_descr r in
  (try
     while true do
       let line = input_line ic in
       prerr_string (rewrite_with ~frames ~smap line);
       prerr_newline ()
     done
   with End_of_file -> ());
  close_in ic;
  let _, status = Unix.waitpid [] pid in
  match status with Unix.WEXITED c -> c | Unix.WSIGNALED _ | Unix.WSTOPPED _ -> 255
