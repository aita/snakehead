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
   fault in a cleanup has two tracebacks: its context's, then its own). *)
let rec rewrite_report ?(from = 0) ~em ~exe report =
  let re = Str.regexp "  in \\(.*\\) (wasm offset \\(0x[0-9a-fA-F]+\\))" in
  match Str.search_forward re report from with
  | exception Not_found -> report
  | start ->
    let whole = Str.matched_string report and offset = Str.matched_group 2 report in
    let base = Filename.remove_extension exe in
    let replacement =
      match read_smap (base ^ ".snkmap") with
      | [] -> None
      | sections ->
        (* the innermost frame in a generated file: inlined runtime frames come first *)
        let frames = symbolize em (base ^ ".wasm") offset in
        match List.find_map (fun (f, line) ->
            List.find_map (fun ((cpp, py), records) ->
                if Filename.basename f = cpp then Some (cpp, py, records, line) else None) sections) frames with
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
    rewrite_report ~from:(start + String.length r) ~em ~exe report

(* Run the program under node; a fault report on stderr is rewritten as it passes. *)
let run ~em exe args =
  let node = node () in
  let tmp = Filename.temp_file "snakehead" ".err" in
  let fd = Unix.openfile tmp [ Unix.O_WRONLY; Unix.O_TRUNC ] 0o644 in
  let pid = Unix.create_process node (Array.of_list (node :: exe :: args)) Unix.stdin Unix.stdout fd in
  let _, status = Unix.waitpid [] pid in
  Unix.close fd;
  let err = Syntax.Parse.read_file tmp in
  Sys.remove tmp;
  prerr_string (rewrite_report ~em ~exe err);
  match status with Unix.WEXITED c -> c | Unix.WSIGNALED _ | Unix.WSTOPPED _ -> 255
