(* SPDX-License-Identifier: MIT *)
(* The image of a chunk of the REPL: what [Vmgen.compile] is for a whole program. *)

open Hir
open Vmgen
open Vmgen.Chunk

(* What the device has of the functions that give modules' names to their objects (Semantic.Module_values). A module loaded
   again (%reload) has other code by the same names: they are compiled anew. Lifetime: the process *)
let of_values : string list ref = ref []
let forget_values () = List.iter (Hashtbl.remove on_device) !of_values; of_values := []

(* A REPL chunk: an image of what the device does not have yet. The program is all that is still
   defined of what was typed; of its first module, [fresh] says which places the chunk itself is
   at, and [again] which earlier definitions are compiled again, because a name in them was bound
   anew: the device replaces their code by the links they have (vm.cpp, relink). Of the other
   modules, which the chunk or an earlier one imports, what [on_device] does not name: all of a
   module at first, later what a chunk is the first to reach. The chunk's top-level statements
   become the image's entry, which shows the value of an expression statement at a place of
   [shows]. [place]: the file and the line a traceback shows for a line of the first module's;
   [lines]: each of those files' text, whose lines the image carries ([]: no source lines, which take
   room on a board). [first]: the chunk's first line. The image, the links it adds to [on_device],
   and what the code takes the device's words for, by the names the device has: the types of the first
   module's variables, and each class's fields and method slots. *)
let compile_chunk (p : program) ~fresh ~again ~shows ~place ~lines ~first ~chunk : string * string list * (string * string) list =
  img := new_img ();
  reflect_records := false;
  host_calls := [];
  Queue.clear pending_instances;
  Hashtbl.reset requested_instances;
  register_closures p;
  let m = p.root in
  let file_of (k : module_) = if k == m then "<stdin>" else shown_file k in   (* (a function's is its chunk's: emit_func) *)
  Hashtbl.reset file_paths;
  Hashtbl.reset file_lines;
  Hashtbl.reset src_lines;
  Hashtbl.reset module_files;
  List.iter (fun (k : module_) ->
      if k != m && lines <> [] then Hashtbl.replace file_paths (file_of k) k.source;
      Hashtbl.replace module_files k.mod_name (file_of k)) p.modules;
  List.iter (fun (file, text) -> Hashtbl.replace file_paths file text) lines;
  chunk_mod := m.mod_name;
  chunk_place := place;
  echoes := shows;
  compiled_again := (fun l -> again l);
  late_bind := true;
  Fun.protect ~finally:(fun () -> late_bind := false; chunk_mod := ""; chunk_place := (fun l -> ("", l)); compiled_again := (fun _ -> false)) @@ fun () ->
  let added = ref [] and more_names = ref false in
  (* whether the image has what [link] names: a definition of the first module by its place *)
  let wanted (k : module_) link (l : loc) =
    if k == m then fresh l || again l
    else not (Hashtbl.mem on_device link) && (added := link :: !added; true) in
  let own_classes (k : module_) = List.filter_map (function IClass c when c.chost = None -> Some (k, c) | _ -> None) k.items in
  let all_classes = List.concat_map own_classes p.modules in
  class_files := List.map (fun (k, c) -> (c, file_of k)) all_classes;
  let classes = List.filter (fun ((k : module_), c) -> wanted k (class_link c) c.cloc) all_classes in
  refuse_host_bases (List.map snd classes);
  let classes = List.filter (fun (_, c) -> not (is_generic_def c)) classes in
  List.iter (fun ((k : module_), c) ->
      let file = file_of k in
      List.iter (compile_meth file) (generic_of c).methods;
      here_mod := k.mod_name;
      if (generic_of c).dataclass && (generic_of c).dinit <> None then compile_dc_init file c) classes;
  List.iter (fun (k : module_) ->
      let file = file_of k in
      let func (f : func) =
        let link = fn_link f in
        (* (what gives a module's names to its object is at no place of the chunk's, and gets more names: again on the
           device where its text is another: Module_values) *)
        let wanted = match Hashtbl.find_opt Semantic.Module_values.texts f.name with
          | Some text when k == m ->
            let this = Printf.sprintf "%s %s" link (Digest.to_hex (Digest.string text)) in
            not (Hashtbl.mem on_device this) && (of_values := this :: !of_values; added := this :: link :: !added; more_names := true; true)
          (* (made for what one of those reads: `return _snk_m.floor`) *)
          | _ when k == m && f.floc_.line >= Semantic.Module_values.first_line ->
            not (Hashtbl.mem on_device link) && (of_values := link :: !of_values; added := link :: !added; true)
          | _ -> wanted k link f.floc_ in
        if wanted then compile_func file f in
      List.iter (function
          | IFunc f when k == m && (f.name = "$init" || f.name = "$start") -> ()
          | IFunc f -> func f
          | _ -> ()) k.items;
      List.iter (fun ((f : func), (outer : func)) -> if outer.fast.type_params = [] then func f) k.closures;
      List.iter (fun ((f : func), _) -> func f) k.method_closures) p.modules;
  (* (a class compiled again is the one the device has: its methods only) *)
  List.iter emit_class (ordered_classes (List.filter_map (fun ((k : module_), (c : cls)) -> if k == m && again c.cloc then None else Some c) classes));
  if !reflect_records then List.iter emit_class [ Semantic.Reflect_types.field_info; Semantic.Reflect_types.dc_field ];
  let top = List.find_map (function IFunc f when f.name = "$init" -> Some f | _ -> None) m.items in
  (* What makes a module of the standard library ready that a pass imports, not the chunk: it runs once, and has no place in a chunk. And the
     tops too of the modules that come to the device with this chunk, though the lines of their imports ran before it, or the compiler takes
     them for itself (slice's: Implicit_import) *)
  let starts (s : stmt) = match s.s with
    | ExprStmt { e = Call (Func f, [], _); _ } when f.name = "$init" ->
      f.extern = None && (List.mem (fn_link f) !added || (f.fmod <> m.mod_name && String.starts_with ~prefix:"_dyn_" f.fmod))
    (* (what an earlier chunk defines, which none had asked about until now) *)
    | ExprStmt { e = Call (Func f, _, _); _ } -> (f.fmod = "_dyn_classes" && f.name = "noted") || (f.fmod = "_dyn_docs" && f.name = "note")
    | _ -> false in
  let own (s : stmt) = fresh s.sloc || (!more_names && s.sloc.line = Semantic.Module_values.first_line) in
  let body = match top with Some f -> List.filter starts f.body @ List.filter (fun (s : stmt) -> own s && not (starts s)) f.body | None -> [] in
  here_mod := m.mod_name;
  cur_file := "<stdin>";
  let fc, n = compile_body ~echo:true ~self:false ~params:[] body in
  let name = Printf.sprintf "%s.$chunk%d" m.mod_name chunk in
  emit_func ~link:name ~shown:"<module>" ~file:"<stdin>" ~defloc:{ A.no_loc with line = first } ~nparams:n fc;
  compile_instances ();
  (* (those that the chunk brings something of: the device has the others') *)
  let modules = List.filter (fun (k : module_) -> k == m || List.exists (String.starts_with ~prefix:(k.mod_name ^ ".")) !added) p.modules in
  let image = write_image ~modules ~entry:name () in
  let variables = match Hashtbl.find_opt Semantic.Context.pctx.module_globals m.mod_name with
    | Some globals -> Hashtbl.fold (fun _ g acc -> match g with
        | Semantic.Context.GVar v when v.vglobal = Some m.mod_name -> (global_link v, link_ty v.vty) :: acc
        | _ -> acc) globals []
    | None -> [] in
  let layouts = List.filter_map (fun (_, (c : cls)) ->
      if is_generic_def c then None
      else
        let own = List.map (fun (f : field) -> f.fname ^ ": " ^ link_ty f.fty) (all_fields c) in
        let hidden = if tracked c then [ "(fields that may not be set)" ] else [] in
        Some (class_link c, Printf.sprintf "class of %s; %s" (String.concat ", " (own @ hidden)) (String.concat " " (vtable_names c)))) all_classes in
  (image, Hashtbl.fold (fun l () acc -> l :: acc) requested_instances !added, variables @ layouts)
