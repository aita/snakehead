(* SPDX-License-Identifier: MIT *)
(* The files of the standard modules (Semantic.Library_store): where they are, and how one that is missing is made.

   They are looked for by the compiler, as a package of Snakehead brings them: in library-checked/ beside it, or in lib/ beside the directory that it is
   in (bin/snakehead, lib/library-checked/), whether it was started by its own name or by a link to it; then in the user's cache, where one
   that is missing is made at its first use, by a process of its own: `snakehead library-unit OPTIONS DIR NAME` writes the files
   of the module and of those that it imports. `snakehead library-units [-o DIR]` makes all of them. *)

module Store = Semantic.Library_store

let name = "library-checked"
let beside = Filename.concat (Filename.dirname Sys.executable_name) name
let shipped () =
  let exe = Sys.executable_name in
  let real = try Unix.realpath exe with Unix.Unix_error _ | Invalid_argument _ -> exe in
  List.filter Sys.file_exists (List.concat_map (fun e ->
      let d = Filename.dirname e in
      [ Filename.concat d name; Filename.concat (Filename.concat (Filename.dirname d) "lib") name ]) (List.sort_uniq compare [ exe; real ]))

(* The files of the module [name] and of those it imports, into [root] *)
let write (o : Store.options) root name =
  Store.set_options o;
  Semantic.Relations.standard := false;
  let project = { Semantic.Project.empty with files = Some o.files } in
  let name_of_dir = Store.dir_name o in
  Toolchain.mkdir_p (Filename.concat root name_of_dir);
  List.iter (fun (cname, (f : _ Store.file)) ->
      let path = Store.path_in root name_of_dir cname in
      (* (another process may have made it of the same source: the same) *)
      match Store.read path with
      | Some (there : _ Store.file) when there.source = f.source -> ()
      | _ -> Store.write ~path f) (Semantic.Front.library_unit ~project name)

let command root o name = [| Sys.executable_name; "library-unit"; Store.options_text o; root; name |]

let start root o name =
  let null = Unix.openfile Filename.null [ Unix.O_RDWR ] 0 in
  Fun.protect ~finally:(fun () -> Unix.close null) (fun () -> Unix.create_process Sys.executable_name (command root o name) null null null)

(* What was read is kept: said once a day, and what nobody read for long goes (Build.prune_cache) *)
let used root dir =
  if Filename.dirname dir = root then
    match Unix.stat (Filename.concat dir "used") with
    | { Unix.st_mtime; _ } when Unix.gettimeofday () -. st_mtime < 86400.0 -> ()
    | _ | exception Unix.Unix_error _ -> Cache.mark_used dir; Build.prune_cache root

(* Where the compiler looks, and makes what is missing. Without a cache (SNAKEHEAD_NO_CACHE) only what is beside it is read. *)
let use ~compiler =
  Store.compiler := compiler;
  let own = Option.map (fun r -> Filename.concat r "library") (Cache.root ()) in
  Store.roots := shipped () @ Option.to_list own;
  Option.iter (fun root -> Store.used := used root) own;
  Store.make := (fun o name -> match own with
      | None -> false
      | Some root ->
        match Unix.waitpid [] (start root o name) with
        | _, Unix.WEXITED 0 -> true
        | _ -> false
        | exception Unix.Unix_error _ -> false)

(* The modules of stdlib/, by their Python names *)
let modules () =
  match Lazy.force Semantic.Stdmods.dir with
  | None -> failwith "the standard library was not found"
  | Some dir ->
    let rec under d prefix =
      List.concat_map (fun f ->
          let p = Filename.concat d f in
          if Filename.check_suffix f ".py" then
            (match Filename.chop_suffix f ".py" with
             | "__init__" -> []
             | "snakehead_system_build" when prefix = "" -> []   (* (what a build reads: Stdmods.build_file) *)
             | m -> [ prefix ^ m ])
          else if Sys.is_directory p && Sys.file_exists (Filename.concat p "__init__.py") then (prefix ^ f) :: under p (prefix ^ f ^ ".")
          else []) (List.sort compare (Array.to_list (Sys.readdir d))) in
    under dir ""

(* The files of the whole library, into [root], for `check` and for a build, which has its loops written twice (Typed_loops), by [jobs]
   processes at once. A module of an import cycle has a file that says so. Gives how many modules there are and those that failed *)
let write_all ~jobs root =
  let given = Store.options ~files:true in
  let names = modules () in
  let work = List.concat_map (fun loops -> List.map (fun m -> ({ given with Store.loops }, m)) names) [ true; false ] in
  let running = Hashtbl.create 8 and failed = ref [] in
  let wait () =
    (* (Windows waits for a process alone, not for any: one of those that run) *)
    let pid, status = if Sys.win32 then Toolchain.waitpid (Option.get (Hashtbl.fold (fun pid _ _ -> Some pid) running None)) else Toolchain.waitpid (-1) in
    match Hashtbl.find_opt running pid with
    | Some m -> Hashtbl.remove running pid; if status <> Unix.WEXITED 0 then failed := m :: !failed
    | None -> () in
  List.iter (fun ((o : Store.options), m) ->
      if Hashtbl.length running >= jobs then wait ();
      if not (Sys.file_exists (Store.path_in root (Store.dir_name o) (Semantic.Front.cpp_module_name m))) then Hashtbl.replace running (start root o m) m) work;
  while Hashtbl.length running > 0 do wait () done;
  (List.length names, List.sort_uniq compare !failed)
