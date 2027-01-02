(* SPDX-License-Identifier: MIT *)
(* `snakehead prebuild`: what the first builds and checks would make, made beforehand (docs/design/check-cache.md, 5): the C++ of the
   standard library that development builds share, its objects for a toolchain, and a whole check of packages, the functions that no program
   calls yet among them. A unit is checked in a process of its own, as the checker's tables are one program's, and those that are asked for
   at the same time run beside each other. *)

module Unix = Host_unix

module Front_find = Semantic.Front_find
module Front_units = Semantic.Front_units
module Front_reach = Semantic.Front_reach
module Front = Semantic.Front
module Diag = Syntax.Diag

(* -- a whole check of one package or module --------------------------------------------------- *)

(* The modules of [name], found on [dirs]: a package's with all below it *)
let modules_of ~dirs name =
  let rec files name path =
    name :: List.concat_map (fun f ->
        let p = Filename.concat path f in
        let sub n = name ^ "." ^ n in
        if Sys.is_directory p then (if Sys.file_exists (Filename.concat p "__init__.py") then files (sub f) p else [])
        else if Filename.check_suffix f ".py" && f <> "__init__.py" && f <> "__main__.py" then [ sub (Filename.chop_suffix f ".py") ] else [])
      (List.sort compare (Array.to_list (Sys.readdir path))) in
  match Front_find.find_in dirs name with
  | Some (init, true) -> files name (Filename.dirname init)
  | Some (_, false) -> [ name ]
  | None -> failwith ("prebuild: there is no module or package " ^ name ^ " on the project's paths")

let text_of names = "from __future__ import annotations\n" ^ String.concat "" (List.map (fun n -> "import " ^ n ^ "\n") names)

(* The errors of [name], each function's that does not compile where they can be told apart: a function with one is left out, and the rest
   checked again *)
let check_unit ~(project : Semantic.Project.t) ~root name =
  let names = modules_of ~dirs:(Front.search_dirs ~project root) name in
  let text = text_of names in
  let tree = Syntax.Parse.module_ text in
  Front_units.given := (fun f -> if f = root then Some (text, tree) else None);
  Semantic.Library_apart.whole := names;
  (* (nothing calls them here) *)
  Diag.command.modes <- (Diag.Never_called, Diag.Off) :: Diag.command.modes;
  let rec go failed =
    match Front.load_program ~project root with
    | _ -> List.sort compare failed
    | exception Diag.Error (l, m) ->
      let file = !Diag.file in
      let line = Diag.format ~file l (snd (Semantic.Stdmods.explain ~file l m)) in
      if List.mem line failed then List.rev failed
      else
        let inside = Hashtbl.fold (fun _ (u : Front_find.unit_) found ->
            if found <> None || u.display <> file || not (List.mem u.pyname names) then found
            else Hashtbl.fold (fun n (d : Syntax.Ast.stmt) found ->
                if d.sloc.line <= l.line && l.line <= d.sloc.end_line then Some (u.pyname, n) else found) u.defs None) !Front_reach.all_units None in
        match inside with
        | Some d when not (List.mem d !Semantic.Library_apart.excluded) ->
          Semantic.Library_apart.excluded := d :: !Semantic.Library_apart.excluded;
          go (line :: failed)
        | _ -> List.rev (line :: failed) in
  go []

(* -- many at the same time -------------------------------------------------------------------- *)

(* The first child to end. (Not waitpid (-1), whose answer the self-hosted compiler's Host_unix does not give) *)
let rec first_to_end () = try Unix.wait () with Unix.Unix_error (Unix.EINTR, _, _) -> first_to_end ()

(* Runs this compiler with each of [commands], up to [jobs] at a time; what each says is printed when it ends, in their order. The number
   that failed *)
let run_all ~jobs commands =
  let commands = Array.of_list commands in
  let n = Array.length commands in
  let logs = Array.init n (fun _ -> Filename.temp_file "snakehead-prebuild" ".log") in
  let done_ = Array.make n None and running = Hashtbl.create 8 in
  let next = ref 0 and shown = ref 0 and failed = ref 0 in
  while !shown < n do
    while !next < n && Hashtbl.length running < jobs do
      let fd = Unix.openfile logs.(!next) [ O_WRONLY; O_TRUNC; O_CLOEXEC ] 0o600 in
      let pid = Unix.create_process Sys.executable_name (Array.of_list (Sys.executable_name :: commands.(!next))) Unix.stdin fd fd in
      Unix.close fd;
      Hashtbl.replace running pid !next;
      incr next
    done;
    (* (any of them: Windows waits for one alone, the first) *)
    let pid, status = if Sys.win32 then Toolchain.waitpid (Hashtbl.fold (fun pid i best -> match best with Some (_, j) when j < i -> best | _ -> Some (pid, i)) running None |> Option.get |> fst)
      else first_to_end () in
    Option.iter (fun i -> Hashtbl.remove running pid; done_.(i) <- Some (status = Unix.WEXITED 0)) (Hashtbl.find_opt running pid);
    while !shown < n && done_.(!shown) <> None do
      print_string (try In_channel.with_open_bin logs.(!shown) In_channel.input_all with Sys_error _ -> "");
      flush stdout;
      (try Sys.remove logs.(!shown) with Sys_error _ -> ());
      if done_.(!shown) = Some false then incr failed;
      incr shown
    done
  done;
  !failed

(* -- the command ------------------------------------------------------------------------------ *)

(* The packages and modules at the top of the project's paths, not the standard library's *)
let all_names (project : Semantic.Project.t) ~root =
  let std = Semantic.Stdmods.search_dirs () in
  let own = Filename.dirname root in
  List.sort_uniq compare (List.concat_map (fun d ->
      if d = own || List.mem d std || not (Sys.file_exists d && Sys.is_directory d) then []
      else List.filter_map (fun f ->
          let p = Filename.concat d f in
          if Sys.is_directory p then (if Sys.file_exists (Filename.concat p "__init__.py") then Some f else None)
          else if Filename.check_suffix f ".py" then Some (Filename.chop_suffix f ".py") else None) (Array.to_list (Sys.readdir d)))
      (Front.search_dirs ~project root))

(* The library's modules of [k] but those that need a C library, themselves or by what they import: it may not be there. Nor those of a program
   that loads modules, which does not share *)
let programs (k : Library_files.kind) =
  let units = match Library_files.find k with Some t -> t.units | None -> [] in
  let native n = List.exists (fun (l : Native.t) -> List.mem n l.modules) Native.libraries in
  let known = Hashtbl.create 64 in
  let rec needs n = match Hashtbl.find_opt known n with
    | Some r -> r
    | None ->
      Hashtbl.replace known n false;
      let r = native n || n = "_snakehead_load" || List.exists needs (Option.value (List.assoc_opt n units) ~default:[]) in
      Hashtbl.replace known n r; r in
  List.filter (fun n -> not (native n || needs (Front_find.cpp_module_name n))) (Shared_library.modules k)

let run ~project ~root ~jobs ~objects ~out ~words names =
  let ship k = match out with
    | Some d -> Some (Filename.concat d (Library_files.kind_name k))
    | None -> Option.map (fun d -> Filename.concat d (Library_files.kind_name k)) (Library_files.cached ()) in
  let library = List.filter_map (fun k ->
      if out = None && Library_files.find k <> None then None
      else Option.map (fun d -> [ "prebuild"; "-X"; "library-cpp=" ^ Library_files.kind_name k; "-o"; d ]) (ship k)) Library_files.kinds in
  if library = [] && Library_files.cached () = None && out = None then Syntax.Diag.notice "note: there is no cache to keep the library's C++ in (SNAKEHEAD_CACHE_DIR, SNAKEHEAD_NO_CACHE)";
  let failed = run_all ~jobs library in
  if failed > 0 then failwith "prebuild: the library's C++ was not made";
  let units = if out <> None && names = [] then [] else if names = [] then all_names project ~root else names in
  let failed = run_all ~jobs (List.map (fun n -> [ "prebuild"; "-X"; "unit"; n ] @ words) units) in
  if objects then begin
    (* (a build each, which runs its compiles beside each other itself) *)
    let dir = Filename.concat (Filename.get_temp_dir_name ()) (Printf.sprintf "snakehead-prebuild-%d" (Unix.getpid ())) in
    Toolchain.mkdir_p dir;
    let bad = List.fold_left (fun bad k ->
        let file = Filename.concat dir (Library_files.kind_name k |> String.map (fun c -> if c = '-' then '_' else c)) ^ "_library.py" in
        Toolchain.write_file file (text_of (programs k));
        bad + run_all ~jobs:1 [ [ "build"; file; "--build-dir"; Filename.concat dir "build"; "-j"; string_of_int jobs ] @ words ]) 0 Library_files.kinds in
    (try Pack.remove dir with Sys_error _ | Unix.Unix_error _ -> ());
    if bad > 0 then failwith "prebuild: the library's objects were not made"
  end;
  failed
