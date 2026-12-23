(* SPDX-License-Identifier: MIT *)
(* snakehead vm and snakehead repl: the register VM's commands (docs/design/microcontroller.md
   sections 3 to 8). `vm FILE` writes the program's image (FILE.shbc, -o PATH); `vm FILE --run`
   runs it with shvm. `repl` is the tethered REPL: each chunk typed is compiled here, with the
   chunks before it as its context, and runs on the device, which keeps the definitions and the
   globals: shvm --repl by default, or any command that speaks the same protocol on its stdin and
   stdout (--device CMD: a QEMU board, a serial port bridge). *)

let runtime_root ?runtime () = Filename.dirname (Driver.Build.find_runtime ?runtime ())

(* The VM's options the project file asks for (build(vm_profile=..., vm_options=[...])), as
   runtime/vm/build.py takes them. *)
let vm_option_args (project : Semantic.Project.t) =
  (match project.vm_profile with Some p -> [ "--profile"; p ] | None -> [])
  @ List.concat_map (fun o ->
      match String.index_opt o '=' with
      | Some k -> [ "--" ^ String.map (fun c -> if c = '_' then '-' else c) (String.sub o 0 k);
                    String.sub o (k + 1) (String.length o - k - 1) ]
      | None -> []) project.vm_options

(* shvm: SNAKEHEAD_SHVM, or built from the runtime (runtime/vm/build.py) into build/vm (with
   the project's VM options, build/vm-PROFILE...). *)
let shvm ?runtime ?(project = Semantic.Project.empty) () =
  match Sys.getenv_opt "SNAKEHEAD_SHVM" with
  | Some p -> p
  | None ->
    let root = runtime_root ?runtime () in
    let script = Filename.concat root "runtime/vm/build.py" in
    let opts = vm_option_args project in
    let out = Filename.concat root (match opts with
        | [] -> "build/vm"
        | _ ->
          (* build/vm-PROFILE-NAME-VALUE... *)
          "build/vm-" ^ String.concat "-" ((match project.vm_profile with Some p -> p | None -> "desktop")
                                           :: List.map (String.map (fun c -> if c = '=' || c = '_' then '-' else c)) project.vm_options)) in
    let python = match Sys.getenv_opt "PYTHON" with Some p -> p | None -> "python3" in
    let cmd = Filename.quote_command python ([ script; "-o"; out ] @ opts) in
    let ic = Unix.open_process_in cmd in
    let path = try String.trim (input_line ic) with End_of_file -> "" in
    (match Unix.close_process_in ic with
     | Unix.WEXITED 0 when path <> "" -> ()
     | _ -> failwith "building shvm failed (runtime/vm/build.py)");
    path

let absolute f = if Filename.is_relative f then Filename.concat (Sys.getcwd ()) f else f

(* The program's image, and the C++ glue of the host functions it calls with whether the glue
   imports the runtime as a C++ module (none where it calls none: the plain shvm runs it).
   [program]: [file]'s program, read back from its HIR's JSON. *)
let compile_file ?program ~(project : Semantic.Project.t) file =
  let p = match program with Some p -> p | None -> Semantic.Front.load_program ~project file in
  if !Syntax.Threads.on then failwith "import of threading: the register VM runs one thread";
  let image = Vmgen.compile p in
  let glue = match !Vmgen.host_calls with
    | [] when project.main = None && project.runner = None -> None
    | calls ->
      (* build(runner=...): the host's function runs the image (with the first module's source
         file where build(source_path=True) asks for it, as the C++ path's main gives it) *)
      let runner = Option.map (fun r ->
          (r, if project.source_path then Some (String.map (fun c -> if c = '\\' then '/' else c) (absolute file)) else None))
          project.runner in
      let text, modules = Vmgen.Host_glue.text ~force_modules:(project.main <> None) ?runner ~abs:absolute p calls in
      (* a host's own driver (build(main=...)): the image linked in, and the program's first
         module as the C++ module the driver imports *)
      if project.main = None then Some ((text, modules), p)
      else Some ((text ^ Vmgen.Host_glue.program_text image, modules), p) in
  (image, glue)

(* shvm with a program's host glue and its hosts' sources (runtime/vm/build.py --host-glue), built
   into DIR. *)
let shvm_with_host ?runtime ?entry ~(project : Semantic.Project.t) ~(program : Hir.program) ~glue ~modules dir =
  let root = runtime_root ?runtime () in
  let script = Filename.concat root "runtime/vm/build.py" in
  let python = match Sys.getenv_opt "PYTHON" with Some p -> p | None -> "python3" in
  let header_dirs = List.concat_map (fun (m : Hir.module_) ->
      List.filter_map (function Hir.HostHeader h -> Some (Filename.dirname (absolute h)) | Hir.HostModule _ -> None) m.host_imports)
      program.modules in
  (* the hosts' sources: the project's, and the trace functions and descriptors stubgen writes *)
  let traces = List.filter_map (fun (sp : Semantic.Project.stubspec) -> sp.trace_output) project.stubs in
  let dirs = List.sort_uniq compare (header_dirs @ List.map (fun t -> Filename.dirname (absolute t)) traces
                                     @ List.map absolute project.include_dirs) in
  let args = [ script; "-o"; dir; "--host-glue"; glue ]
             @ List.concat_map (fun s -> [ "--host-source"; absolute s ]) (project.sources @ traces)
             @ List.concat_map (fun d -> [ "--include"; d ]) dirs
             @ List.concat_map (fun d -> [ "--define"; d ]) project.defines
             @ (match entry with Some e -> [ "--host-source"; e ] | None -> [])
             @ (match project.main with Some m -> [ "--host-main"; absolute m ] | None -> [])
             @ (if modules then [ "--modules" ] else [])
             @ vm_option_args project in
  let ic = Unix.open_process_in (Filename.quote_command python args) in
  let path = try String.trim (input_line ic) with End_of_file -> "" in
  (match Unix.close_process_in ic with
   | Unix.WEXITED 0 when path <> "" -> ()
   | _ -> failwith "building shvm with the host glue failed (runtime/vm/build.py)");
  path

let report_unsupported file (l : Syntax.Ast.loc) msg =
  prerr_endline (Syntax.Diag.format ~file l ("not supported by the VM yet: " ^ msg))

let vm ?program ~project ?runtime ~out ~run ~args file =
  match compile_file ?program ~project file with
  | exception Vmgen.Unsupported (l, msg) -> report_unsupported file l msg; exit 1
  | image, glue ->
    let out = match out with Some o -> o | None -> Filename.remove_extension file ^ ".shbc" in
    Out_channel.with_open_bin out (fun oc -> output_string oc image);
    (* the host glue beside the image (IMAGE.host.cpp), which shvm is built with *)
    let glue_file = Filename.remove_extension out ^ ".host.cpp" in
    (match glue with
     | Some ((text, _), _) -> Out_channel.with_open_bin glue_file (fun oc -> output_string oc text)
     | None -> ());
    (* with a host's own driver, the module it imports (IMAGE.entry.cppm) *)
    let entry_file = Filename.remove_extension out ^ ".entry.cppm" in
    let entry = match glue, project.main with
      | Some (_, program), Some _ ->
        Out_channel.with_open_bin entry_file (fun oc -> output_string oc (Vmgen.Host_glue.entry_module ~abs:absolute program program.root));
        Some (absolute entry_file)
      | _ -> None in
    if not run then begin
      print_endline out;
      if glue <> None then print_endline glue_file;
      if entry <> None then print_endline entry_file;
      exit 0
    end
    else begin
      let exe = match glue with
        | None -> shvm ?runtime ~project ()
        | Some ((_, modules), program) ->
          shvm_with_host ?runtime ?entry ~project ~program ~glue:(absolute glue_file) ~modules (Filename.remove_extension out ^ ".shvm") in
      (* (the host's driver runs the image linked into it: no image argument) *)
      let argv = if project.main <> None then exe :: args else exe :: out :: args in
      let pid = Unix.create_process exe (Array.of_list argv) Unix.stdin Unix.stdout Unix.stderr in
      match Unix.waitpid [] pid with
      | _, Unix.WEXITED n -> exit n
      | _ -> exit 1
    end

(* -- the REPL -------------------------------------------------------------------------- *)

(* A chunk as typed: one line, or a block (a line ending with ':' and the indented lines after
   it, ended by an empty line). None at the end of the input. *)
let read_chunk () =
  let prompt p = print_string p; flush stdout in
  prompt ">>> ";
  match In_channel.input_line stdin with
  | None -> None
  | Some first ->
    let first = String.trim (String.concat "" [ first ]) |> fun _ -> first in
    if String.trim first = "" then Some ""
    else if String.length (String.trim first) > 0
         && (let t = String.trim first in t.[String.length t - 1] = ':' || String.length t > 0 && t.[0] = '@') then begin
      let lines = ref [ first ] in
      let rec more () =
        prompt "... ";
        match In_channel.input_line stdin with
        | None | Some "" -> ()
        | Some l when String.trim l = "" -> ()
        | Some l -> lines := l :: !lines; more () in
      more ();
      Some (String.concat "\n" (List.rev !lines))
    end
    else Some first

(* The names a chunk defines at its top (def NAME, class NAME): their earlier definitions are
   taken out of the program's text, as a later def rebinds the name. *)
let defined_names chunk =
  List.filter_map (fun l ->
      let words = String.split_on_char ' ' l in
      match words with
      | ("def" | "class") :: n :: _ when l <> "" && l.[0] <> ' ' ->
        let n = String.split_on_char '(' n |> List.hd in
        let n = String.split_on_char ':' n |> List.hd in
        Some n
      | _ -> None) (String.split_on_char '\n' chunk)

let drop_definitions names (lines : string list) =
  let starts_def l = List.exists (fun n ->
      let p1 = "def " ^ n and p2 = "class " ^ n in
      let pre p = String.length l >= String.length p && String.sub l 0 (String.length p) = p in
      (pre (p1 ^ "(") || pre (p2 ^ "(") || pre (p2 ^ ":"))) names in
  let rec go acc skipping = function
    | [] -> List.rev acc
    | l :: rest ->
      if starts_def l then go acc true rest
      else if skipping && (l = "" || l.[0] = ' ' || l.[0] = '\t') then go acc true rest
      else go (l :: acc) false rest in
  go [] false lines

let repl ~project ?runtime ~device ~dynamic () =
  let dir = Filename.concat (Filename.get_temp_dir_name ()) (Printf.sprintf "snakehead-repl-%d" (Unix.getpid ())) in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error (Unix.EEXIST, _, _) -> ());
  let file = Filename.concat dir "repl.py" in
  (* dynamic code (docs/design/microcontroller.md, 9.8) unless --typed *)
  if dynamic then Semantic.Dynamic.forced := [ file ];
  Semantic.Class_consts.open_ended := true;
  let cmd = match device with Some d -> "exec " ^ d | None -> Filename.quote_command (shvm ?runtime ~project ()) [ "--repl" ] in
  let dev_out, dev_in = Unix.open_process cmd in
  set_binary_mode_out dev_in true;
  (* the lines so far: the definitions (def, class, import), then the statements, so that a
     definition typed again goes before the statements that ran with the one it replaces *)
  let defs = ref [] and stmts = ref [] in
  let chunk_no = ref 0 in
  let send image =
    output_string dev_in "SHRP";
    let n = String.length image in
    output_string dev_in (String.init 4 (fun i -> Char.chr ((n lsr (8 * i)) land 0xff)));
    output_string dev_in image;
    flush dev_in;
    (* the device's output until its end mark: "\x1e" and the status *)
    let rec wait () =
      match In_channel.input_line dev_out with
      | None -> prerr_endline "repl: the device closed the connection"; exit 1
      | Some l when String.length l >= 2 && l.[0] = '\x1e' -> int_of_string_opt (String.sub l 1 (String.length l - 1))
      | Some l ->
        (* a line may end with the mark (print(..., end="")) *)
        (match String.index_opt l '\x1e' with
         | Some i -> print_string (String.sub l 0 i); print_newline (); int_of_string_opt (String.sub l (i + 1) (String.length l - i - 1))
         | None -> print_endline l; wait ()) in
    wait () in
  print_endline "Snakehead REPL (the register VM; an empty line ends a block, Ctrl-D quits)";
  let rec loop () =
    match read_chunk () with
    | None -> print_newline ()
    | Some "" -> loop ()
    | Some chunk ->
      let lines = String.split_on_char '\n' chunk in
      let is_def = defined_names chunk <> [] || List.exists (fun p -> String.starts_with ~prefix:p chunk) [ "import "; "from "; "@" ] in
      let defs' = drop_definitions (defined_names chunk) !defs in
      let before, after = if is_def then (defs', !stmts) else (defs' @ !stmts, []) in
      let from_line = List.length before + 1 in
      let to_line = from_line + List.length lines - 1 in
      let text = String.concat "\n" (before @ lines @ after) ^ "\n" in
      Out_channel.with_open_bin file (fun oc -> output_string oc text);
      let shift (l : Syntax.Ast.loc) = { l with Syntax.Ast.line = l.line - from_line + 1; end_line = l.end_line - from_line + 1 } in
      Syntax.Diag.warning_view := (fun w ->
          if w.wloc.line >= from_line && w.wloc.line <= to_line then Some { w with wfile = "<stdin>"; wloc = shift w.wloc } else None);
      (match
         incr chunk_no;
         let p = Semantic.Front.load_program ~project file in
         Vmgen.compile_chunk p ~from_line ~to_line ~chunk:!chunk_no
       with
       | exception Syntax.Diag.Error (l, msg) -> prerr_endline (Syntax.Diag.format ~file:"<stdin>" (shift l) msg)
       | exception Vmgen.Unsupported (l, msg) ->
         prerr_endline (Syntax.Diag.format ~file:"<stdin>" (shift l) ("not supported by the VM yet: " ^ msg))
       | image -> (
         match send image with
         | Some (0 | 1) -> if is_def then defs := defs' @ lines else (defs := defs'; stmts := !stmts @ lines)
         | _ -> ()));
      flush stderr;
      loop () in
  loop ();
  close_out dev_in;
  (* a board's serial line has no end of input: the device stops when it is told to *)
  (try Unix.kill (Unix.process_pid (dev_out, dev_in)) Sys.sigterm with Unix.Unix_error _ -> ());
  ignore (Unix.close_process (dev_out, dev_in));
  (try Sys.remove file; Unix.rmdir dir with _ -> ());
  exit 0
