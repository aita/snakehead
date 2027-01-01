(* SPDX-License-Identifier: MIT *)
(* snakehead emit cpp / build: the generated files, the runtime module (built once per
   toolchain and reused while the runtime is unchanged), the program. *)

type generated = {
  program : string;  (** the executable's, the entry point's and the source map's name *)
  modules : bool;  (** C++20 modules (the default), or the header form (Cppgen.Split) *)
  cppms : (string * string) list;
      (** each interface unit's C++ module name and text, each after the ones it imports: a
          module's, an import cycle's (Cppgen.Cycle_unit), and a member's forwarding module
          after its cycle's (modules) *)
  impls : (string * string) list;  (** each module's C++ name and module implementation unit (modules: Cppgen.Split.split_module) *)
  owners : (string * string) list;
      (** each module of an import cycle and its cycle's unit, which its implementation unit (or
          source) belongs to and reads *)
  headers : (string * string * string option) list;
      (** each unit's C++ name, header and source, each after the ones it includes (the header
          form): a module's; an import cycle's header, without a source; a member's forwarding
          header, with the member's source *)
  main_cpp : string option;  (** none when snakehead.toml names a hand-written main *)
  register_cpp : string option;  (** the record of functions and classes for a host (modules in [exports]) *)
  smap : string;
  header_dirs : string list;  (** directories of the host headers the modules include *)
  summaries : (string * string) list;  (** each module's interface summary (Summary) *)
  imports : (string * string list) list;
      (** each unit's imports among the program's units: a module's (by the modules' names), an
          import cycle's (those of its members outside it), a member's (its cycle's unit) *)
  interface_imports : (string * string list) list;
      (** each module interface unit's imports among the program's units: only those its
          declarations name. A name from another module is written fully qualified
          (Cnames.qualify), so an import a module's bodies alone use is left to its
          implementation unit, which imports [imports] as before (#build speed). The interfaces
          of an import chain then need each other's BMIs only where a declaration does, so they
          compile in parallel. *)
  root_name : string;  (** the first module's C++ name *)
  declared : (string * string list) list;
      (** what each standard module's header declares (Cppgen.Declared), and an import cycle's of them, where the library's C++ is
          made apart (Semantic.Library_apart) or may be taken from there; else none *)
  shared : string list;  (** the units whose C++ is the one that all development builds share (take_shared) *)
  functions : (string * (string * string) list) list;
      (** with --timings, each module's functions and their digests (Cppgen.Emit.function_digests); else none *)
  facts : (string * (string * int * string) list) list;
      (** with --timings, each module's recorded fact reads by owner: its count and a digest of
          the sorted record (Semantic.Facts, B6); else none *)
}

let contains text part =
  let n = String.length part in
  let rec from i = match String.index_from_opt text i part.[0] with
    | Some i when i + n <= String.length text -> String.sub text i n = part || from (i + 1)
    | _ -> false in
  from 0

let is_module_interface f = Filename.check_suffix f ".cppm" || Filename.check_suffix f ".ixx"

(* The header form includes the runtime and the hosts as headers: a host given as a C++ module
   (__cpp_module__, or a module interface in sources in [host]) needs the module build. *)
let check_no_module_hosts (project : Semantic.Project.t) (p : Hir.program) =
  let fail what = failwith (what ^ " is a C++ module: the header form (the default, cxx-modules = false in [build], \
                            or --cc gcc) needs its host API as a header (__cpp_header__)") in
  List.iter (fun (m : Hir.module_) ->
      List.iter (function Hir.HostModule n -> fail ("the host API " ^ n ^ " that " ^ m.file ^ " imports") | Hir.HostHeader _ -> ())
        m.host_imports) p.modules;
  List.iter (fun src -> if is_module_interface src then fail ("the host source " ^ src)) project.sources

(* The module form imports the runtime as the module `snakehead`, whose entities are attached to
   it: a host header that includes the runtime's C++ headers (snakehead/snakehead.hpp and the
   like, for host classes deriving snakehead::Object) would declare them again in the global
   module, which clang refuses ("different definitions in different modules"). Such a program
   is built in the header form, with a note (build); `snakehead emit cpp` reports it. (Where the
   compiler merges the two, [header_hosts], a program whose host has main() is too: main's unit is no
   module's, so the header has no global module fragment there, and clang 19 does not merge.) A
   header that includes only snakehead/host.h (the C interface) builds in both forms. *)
exception Runtime_header_host of string

let runtime_include_of file =
  match open_in_bin file with
  | exception Sys_error _ -> None
  | ic ->
    let text = Fun.protect ~finally:(fun () -> close_in ic) (fun () -> really_input_string ic (in_channel_length ic)) in
    let re = Str.regexp "^[ \t]*#[ \t]*include[ \t]*[\"<]\\(snakehead/[^\">]*\\)[\">]" in
    let rec find pos =
      match Str.search_forward re text pos with
      | exception Not_found -> None
      | _ ->
        let h = Str.matched_group 1 text in
        if h = "snakehead/host.h" then find (Str.match_end ()) else Some h in
    find 0

let check_header_hosts_in_modules (p : Hir.program) =
  List.iter (fun (m : Hir.module_) ->
      List.iter (function
          | Hir.HostHeader h ->
            (match runtime_include_of h with
             | Some inc ->
               raise (Runtime_header_host (Printf.sprintf "the host header %s that %s imports includes the runtime's %s"
                                             (Filename.basename h) m.file inc))
             | None -> ())
          | Hir.HostModule _ -> ())
        m.host_imports) p.modules

(* The import cycles of [p]: the strongly connected components of the modules' imports
   that hold more than one module, each a list of its modules in the program's order (a module
   importing itself needs no unit of its own). *)
let cycles_of (p : Hir.program) =
  let mods = Array.of_list p.modules in
  let index = Hashtbl.create 16 in
  Array.iteri (fun i (m : Hir.module_) -> Hashtbl.replace index m.mod_name i) mods;
  let succ = Array.map (fun (m : Hir.module_) -> Array.of_list (List.filter_map (Hashtbl.find_opt index) m.imports)) mods in
  List.filter_map (fun comp ->
      match List.sort compare comp with
      | _ :: _ :: _ as comp -> Some (List.map (fun i -> mods.(i)) comp)
      | _ -> None) (Semantic.Callgraph.sccs_of succ)

(* An error on an import cycle: at the import that closed it, where the loader met one
   (Front.closing). *)
let cycle_error (members : Hir.module_ list) msg =
  Hir.enter_mod (List.hd members).mod_name;
  let pys = List.map (fun (m : Hir.module_) -> Option.value (Hashtbl.find_opt Hir.mod_pynames m.mod_name) ~default:m.mod_name) members in
  let loc = match List.find_opt (fun (a, b, _, _) -> List.mem a pys && List.mem b pys) !Semantic.Front.closing with
    | Some (_, _, display, loc) -> Syntax.Diag.file := display; loc
    | None -> Syntax.Ast.no_loc in
  Syntax.Diag.error loc "%s" msg

(* What cpp and build reject of an import cycle (Front.cycle_guards): `from m import *` of a
   module still initialising. *)
let check_cycle_reads () =
  match !Semantic.Front.cycle_rejected with
  | Some (file, loc, msg) -> Syntax.Diag.file := file; Syntax.Diag.error loc "%s" msg
  | None -> ()

(* The file of module [name]'s implementation unit (the module form). Its name cannot be another
   generated file's: a module's interface is `<module>.cppm`, the entry point `<program>_main.cpp`. *)
let impl_file name = name ^ ".impl.cpp"

(* The headers of unit [name]'s import closure in the header form, each after the ones it
   includes ([order]: the program's units, each after the ones it imports). *)
let closure_headers ~order ~imports name =
  let rec go acc n =
    List.fold_left (fun acc d -> if List.mem d acc then acc else go (d :: acc) d) acc
      (Option.value (List.assoc_opt n imports) ~default:[]) in
  let all = go [] name in
  List.filter_map (fun n -> if n <> name && List.mem n all then Some (n ^ ".hpp") else None) order

(* The header form's header always includes <cstdint>: a body's machine integers
   (std::int64_t, C9b) need it, and an include a body's edit adds would change the header, which
   its importers read (tests/cache_test.py). The module form includes it where it is used (in
   every module's global module fragment, clang 18 loses names of host modules): the interface
   unit only where its own text names such a type, not for a body's, which is in the
   implementation unit with an include of its own (interface_cstdint). *)
let with_cstdint (h : Cppgen.Cpp.file) = { h with includes = List.sort_uniq compare ("cstdint" :: h.includes) }

let interface_cstdint (i : Cppgen.Cpp.file) text =
  let used = try ignore (Str.search_forward (Str.regexp "int\\(8\\|16\\|32\\|64\\|ptr\\|max\\)_t") text 0); true with Not_found -> false in
  if used then (if List.mem "cstdint" i.includes then i else with_cstdint i)   (* a generator's field *)
  else { i with includes = List.filter (fun h -> h <> "cstdint") i.includes }

(* [split_members]: the header form moves member functions out of their classes (Split.split
   ~members), and both forms those of the generic classes (~templates); a release build without
   link-time optimisation keeps them inside, so that they are inlined into other modules, unless separate-methods
   (COMPILER.md "Build speed", S2, B4b). An import cycle's modules always move them, since
   another member's class a method uses may be defined after its own. [program]: [file]'s program,
   checked and analysed already (read back from its JSON, Hirjson.Read). *)
(* What is built is the register VM's own library (Std_library): its unit of entries, by the root module's name *)
let vm_library : (string -> string) option ref = ref None

let generate ?program ?(loadable = false) ?(project = Semantic.Project.empty) ?(modules = false) ?(header_hosts = false) ?(split_members = true) file : generated =
  let p = match program with
    | Some (p : Hir.program) when List.exists (fun (m : Hir.module_) -> List.mem m.mod_name [ "importlib"; "_snakehead_path" ]) p.modules ->
      failwith "a program that loads modules (importlib.import_module) is compiled from its source: its HIR does not say what its modules export"
    | Some p -> p
    | None -> if loadable && !vm_library = None then Exports.load_module ~project file else Exports.load ~project file in
  check_cycle_reads ();
  ignore (Opt.run p);
  Syntax.Timing.phase "field ranges" (fun () ->
      Semantic.Field_ranges.program ~unseen:(Semantic.Project.has_host project || project.register <> Reg_none) p);
  (* (an index that is proven with what holds at the calls raises nothing: what may raise is found again) *)
  if Syntax.Timing.phase "entry facts" (fun () -> Semantic.Entry_facts.program p) then
    Syntax.Timing.phase "analyses" (fun () -> Semantic.Passes.analyse_again p);
  Syntax.Timing.phase "field ranges" (fun () -> Semantic.Field_ranges.allocations p);
  if not modules then check_no_module_hosts project p else if not header_hosts || project.runner <> None || project.main <> None then check_header_hosts_in_modules p;
  let names = List.map (fun (m : Hir.module_) -> m.mod_name) p.modules in
  if not modules && List.mem (p.name ^ "_main") names then
    failwith (Printf.sprintf "the module %s_main would share its file with the entry point of the program %s in a build \
                              without C++ modules: rename it" p.name p.name);
  Lowering.Cnames.registers := project.register <> Reg_none;
  if not modules && project.register <> Reg_none && List.mem (p.name ^ "_register") names then
    failwith (Printf.sprintf "the module %s_register would share its file with the record of the program %s for a host: rename it" p.name p.name);
  (* the import cycles, each with its unit's name (D4: forwarding modules keep the members') *)
  let cycles = List.map (fun (ms : Hir.module_ list) ->
      let uname = Cppgen.Cycle_unit.unit_name (List.hd ms).mod_name in
      if List.mem uname names then
        cycle_error ms (Printf.sprintf "the module %s would have the C++ name of the unit of the import cycle (%s): rename it"
                          uname (String.concat ", " (List.map (fun (m : Hir.module_) -> m.file) ms)));
      (uname, ms)) (cycles_of p) in
  let owner name = List.find_map (fun (u, ms) -> if List.exists (fun (m : Hir.module_) -> m.mod_name = name) ms then Some u else None) cycles in
  let members_of u = List.map (fun (m : Hir.module_) -> m.mod_name) (List.assoc u cycles) in
  Lowering.Cnames.note_hidden_types ~host:(project.main <> None || project.entry <> None) p;
  Lowering.Shadow.note_finalized !Hir.all_classes;
  Lowering.By_type.start ~whole:(!Semantic.Value_classes.enabled && !Semantic.Value_classes.off = None) ~func_variants:Lowering.Lexpr.func_variants ~meth_variants:Lowering.Lexpr.meth_variants p;
  Lowering.Known_classes.start ~vars_of:(fun m -> fst (Lowering.Decls.module_vars m)) p;
  let lowered = List.map (fun (m : Hir.module_) ->
      let root = m == p.root in
      if root && project.main = None then Semantic.Restrictions.entry_point ~has_entry:(project.entry <> None) m;
      let out = Syntax.Timing.phase ~m:m.mod_name "lower" (fun () ->
          Semantic.Settled.during @@ fun () ->
          Lowering.Decls.lower_module ?entry:(if root then project.entry else None) ?runner:project.runner ~program_file:(if project.source_path then file else "")
            ~hand_written_main:((not root) || project.main <> None)
            ~registered:(Lowering.Register_cpp.wanted project.register m) m) in
      (* (a module importing itself: no import of its own) *)
      (* (nor, in the library compiled apart, one of the first module: with threads a module imports one whose class its Protocols meet, and
         names nothing of it, which Shared_library.make makes sure of) *)
      let left i = i = m.mod_name || (!Semantic.Library_apart.building && i = p.root.mod_name) in
      let out = { out with cppm = { out.cppm with imports = List.filter (fun i -> not (left i)) out.cppm.imports } } in
      let imports = List.filter (fun i -> List.mem i names && i <> m.mod_name) out.cppm.imports in
      (m, out, imports)) p.modules in
  let module_imports = List.map (fun ((m : Hir.module_), _, imports) -> (m.mod_name, imports)) lowered in
  (* the units: each module's, each cycle's after its members' imports from outside it (where
     its last module is, in the program's order) and its members' forwarding units after it *)
  let order = List.concat_map (fun n ->
      match owner n with
      | None -> [ n ]
      | Some u -> let ms = members_of u in if n = List.nth ms (List.length ms - 1) then u :: ms else []) names in
  let unit_imports = List.map (fun n ->
      if List.mem_assoc n cycles then
        let ms = members_of n in
        (n, List.sort_uniq compare (List.concat_map (fun m -> List.filter (fun i -> not (List.mem i ms)) (List.assoc m module_imports)) ms))
      else match owner n with
        | Some u -> (n, [ u ])
        | None -> (n, List.assoc n module_imports)) order in
  let closure name = closure_headers ~order ~imports:unit_imports name in
  (* snakehead emit cpp -X dump-cpp-tree: the trees below, as JSON *)
  Option.iter (fun path ->
      Tree_dump.write path
        (Tree_dump.program ~program:p.name ~root:p.root.mod_name ~modules ~split_members ~order
           ~cycles:(List.map (fun (u, ms) -> (u, ms, closure u)) cycles)
           (List.map (fun ((m : Hir.module_), out, imports) -> (m, out, imports, closure m.mod_name)) lowered))) !Tree_dump.path;
  (* What an interface unit's declarations read: every name from another module is written fully
     qualified (Cnames.qualify, "::snk::m::"; a package's own shorter, Cppgen.Spelling), so an
     import whose namespace the interface's text does not name is one only its bodies use. Leaving it to the implementation unit is safe by
     construction and breaks the serial chain of interface BMIs (COMPILER.md "Build speed"). The
     module is still initialised in the same order: the generated code calls each imported
     module's snk_h_init itself; C++ import declarations only carry names. *)
  let unit_namespaces n =
    match List.assoc_opt n cycles with
    | Some ms -> List.map (fun (m : Hir.module_) -> Hir.namespace_of m.mod_name) ms
    | None -> [ Hir.namespace_of n ] in
  let interface_imports ~unit ~text imports =
    List.filter (fun n ->
        (not (List.mem n names)) || n = unit
        || List.exists (Cppgen.Spelling.mentions ~within:(unit_namespaces unit) text) (unit_namespaces n)) imports in
  let interface_imports_of : (string, string list) Hashtbl.t = Hashtbl.create 64 in
  let record_interface_imports unit imports =
    Hashtbl.replace interface_imports_of unit (List.filter (fun n -> List.mem n names) imports) in
  (* each module's short names, in its header and in its source (Cppgen.Spelling) *)
  let spelled = List.map (fun ((m : Hir.module_), (out : Lowering.Decls.output), _) ->
      (m.mod_name, Cppgen.Spelling.module_of ~ns:(Hir.namespace_of m.mod_name) out.cppm)) lowered in
  let named (m : Hir.module_) files = Cppgen.Spelling.give (List.map snd spelled) (List.assoc m.mod_name spelled) files in
  let declared = ref [] in
  let declares n f = if Semantic.Library_apart.apart () then declared := (n, Cppgen.Declared.of_file f) :: !declared in
  let outs = List.map (fun ((m : Hir.module_), (out : Lowering.Decls.output), imports) ->
      Syntax.Timing.phase ~m:m.mod_name "emit" @@ fun () ->
      (* the module form, or the header and the source with their own records *)
      let text, records = Cppgen.Emit.file out.cppm in
      let files, interface =
        match owner m.mod_name with
        | None when modules ->
          (* the interface unit (the declarations) and the implementation unit (the bodies): an
             edit of a body changes the implementation unit alone, which no importer reads *)
          let i, c = named m (Cppgen.Split.split_module ~templates:split_members out.cppm) in
          let it0, ir0 = Cppgen.Emit.file i in
          let needed = interface_imports ~unit:m.mod_name ~text:it0 i.imports in
          let slim = interface_cstdint { i with imports = needed } it0 in
          let i, it, ir =
            if slim = i then (i, it0, ir0)
            else (let i = slim in let t, r = Cppgen.Emit.file i in (i, t, r)) in
          record_interface_imports m.mod_name i.imports;
          let ct, cr = Cppgen.Emit.file ~implementation:true c in
          ([ (m.mod_name ^ ".cppm", it, ir); (impl_file m.mod_name, ct, cr) ], None)
        | None ->
          let h, c = Cppgen.Split.split ~members:split_members out.cppm ~header_name:(m.mod_name ^ ".hpp")
              ~imports:(List.map (fun i -> i ^ ".hpp") imports) ~closure:(closure m.mod_name) in
          let h, c = match Cppgen.Split.hide_closures h [ c ] with h, [ c ] -> (h, c) | _ -> (h, c) in
          let h, c = named m (h, c) in
          let h = with_cstdint h in
          if Semantic.Stdmods.is_std_module m.mod_name then declares m.mod_name h;
          let ht, hr = Cppgen.Emit.file h and ct, cr = Cppgen.Emit.file c in
          ([ (m.mod_name ^ ".hpp", ht, hr); (m.mod_name ^ ".cpp", ct, cr) ], None)
        | Some u when modules ->
          (* a module of an import cycle: its declarations go to the cycle's unit, its
             implementation unit belongs to that unit *)
          let ms = members_of u in
          let i, c = named m (Cppgen.Split.split_module ~templates:true out.cppm) in
          let c = { c with module_name = Some u; imports = List.filter (fun x -> not (List.mem x ms) && x <> u) c.imports } in
          let ct, cr = Cppgen.Emit.file ~implementation:true c in
          ([ (impl_file m.mod_name, ct, cr) ], Some i)
        | Some u ->
          let ms = members_of u in
          let h, c = Cppgen.Split.split ~members:true out.cppm ~header_name:(u ^ ".hpp")
              ~imports:(List.filter_map (fun i -> if List.mem i ms then None else Some (i ^ ".hpp")) imports) ~closure:(closure u) in
          let h, c = named m (h, c) in
          let h = with_cstdint h in
          let ct, cr = Cppgen.Emit.file c in
          ([ (m.mod_name ^ ".cpp", ct, cr) ], Some h) in
      (m, text, files, imports, out, interface)) lowered in
  (* each cycle's unit: its members' interfaces (or headers) merged (Cppgen.Cycle_unit) *)
  let cycle_units = List.map (fun (u, (ms : Hir.module_ list)) ->
      let mnames = List.map (fun (m : Hir.module_) -> m.mod_name) ms in
      let parts = List.map (fun (m : Hir.module_) ->
          let _, _, _, _, _, i = List.find (fun ((m' : Hir.module_), _, _, _, _, _) -> m' == m) outs in
          (m.mod_name, Hir.namespace_of m.mod_name, Option.get i)) ms in
      let files = String.concat ", " (List.map (fun (m : Hir.module_) -> m.file) ms) in
      let header = [ "Snakehead source: " ^ files; "";
                     "Generated by Snakehead: the C++ of the import cycle of the modules " ^ String.concat ", " mnames ^ ",";
                     "one unit for them all (each in its own namespace), since C++ cannot import in a cycle. Each module";
                     "keeps its name through a forwarding " ^ (if modules then "module" else "header") ^ ", and its bodies in its own "
                     ^ (if modules then "implementation unit." else "source.") ] in
      let drop = u :: (u ^ ".hpp") :: mnames @ List.map (fun n -> n ^ ".hpp") mnames in
      let f = try Cppgen.Cycle_unit.merge ~unit:u ~header ~names:files ~drop parts
        with Cppgen.Cycle_unit.Order msg -> cycle_error ms msg in
      if (not modules) && List.for_all (fun (m : Hir.module_) -> Semantic.Stdmods.is_std_module m.mod_name) ms then declares u f;
      let text0, records0 = Cppgen.Emit.file f in
      (* as a module's interface: the program's modules its declarations name; a header form's
         includes are the Split's, untouched *)
      let f, text, records =
        if not modules then (f, text0, records0)
        else
          let needed = interface_imports ~unit:u ~text:text0 f.imports in
          let slim = interface_cstdint { f with imports = needed } text0 in
          if slim = f then (f, text0, records0)
          else (let f = slim in let t, r = Cppgen.Emit.file f in (f, t, r)) in
      record_interface_imports u f.imports;
      (u, ms, text, records)) cycles in
  (* snakehead build --timings: each function's digest, per module, and the facts its lowering
     read (B6) *)
  let functions, facts = if not !Syntax.Timing.enabled then ([], [])
    else Syntax.Timing.phase "digests" (fun () ->
        (List.map (fun ((m : Hir.module_), (out : Lowering.Decls.output), _) -> (m.mod_name, Cppgen.Emit.function_digests out.cppm)) lowered,
         List.map (fun ((m : Hir.module_), (out : Lowering.Decls.output), _) ->
             (m.mod_name, List.map (fun (owner, reads) ->
                 (owner, List.length reads,
                  Summary.digest (String.concat "\n" (List.map (fun (k, v) -> k ^ "=" ^ v) reads)))) out.facts)) lowered)) in
  (* the whole program's part: main, the source map, the interface summaries *)
  Syntax.Timing.phase "program" @@ fun () ->
  let main_text = List.find_map (fun (_, _, _, _, (o : Lowering.Decls.output), _) ->
      Option.map (fun f ->
          let f = if modules then f else Cppgen.Split.entry_point f ~header_name:(p.root.mod_name ^ ".hpp") ~closure:(closure p.root.mod_name) in
          fst (Cppgen.Emit.file f)) o.main_cpp) outs in
  let register_text =
    if project.register = Reg_none then None
    else begin
      let f = Lowering.Register_cpp.program_file ~root:p.root (List.filter (Lowering.Register_cpp.wanted project.register) p.modules) in
      let f = if modules then f else Cppgen.Split.entry_point f ~header_name:(p.root.mod_name ^ ".hpp") ~closure:(closure p.root.mod_name) in
      Some (fst (Cppgen.Emit.file f))
    end in
  (* one source map: a `file` section per generated file; a cycle's unit, of several modules,
     has a section per module *)
  let sections = List.concat_map (fun ((m : Hir.module_), _, files, _, _, _) ->
      List.map (fun (cpp_name, text, records) -> Lowering.Decls.source_map m ~cpp_name ~thunks:(Lowering.Dyn_conv.thunk_lines text) records) files) outs
    @ List.concat_map (fun (u, ms, text, records) ->
        let ns = Cppgen.Cycle_unit.line_namespaces text in
        let in_ns (m : Hir.module_) (line, _) = line < Array.length ns && ns.(line) = Hir.namespace_of m.mod_name in
        let thunks = List.map (fun n -> (n, 0)) (Lowering.Dyn_conv.thunk_lines text) in
        List.map (fun m -> Lowering.Decls.source_map m ~cpp_name:(u ^ if modules then ".cppm" else ".hpp")
                     ~thunks:(List.map fst (List.filter (in_ns m) thunks)) (List.filter (in_ns m) records)) ms)
        cycle_units in
  let smap = String.concat "" (List.mapi (fun i s ->
      if i = 0 then s else (match String.index_opt s '\n' with Some k -> String.sub s (k + 1) (String.length s - k - 1) | None -> s)) sections) in
  let header_dirs = List.concat_map (fun (m : Hir.module_) ->
      List.filter_map (function Hir.HostHeader h -> Some (Filename.dirname h) | Hir.HostModule _ -> None) m.host_imports) p.modules in
  let text_of files suffix = List.find_map (fun (n, t, _) -> if Filename.check_suffix n suffix then Some t else None) files in
  let out_of n = List.find (fun ((m : Hir.module_), _, _, _, _, _) -> m.mod_name = n) outs in
  let files_of n = let _, _, files, _, _, _ = out_of n in files in
  let cycle_text u = let _, _, t, _ = List.find (fun (u', _, _, _) -> u' = u) cycle_units in t in
  let file_of n = match List.find_opt (fun (m : Hir.module_) -> m.mod_name = n) p.modules with Some m -> m.file | None -> n in
  (* a module's interface: its own, or its cycle's *)
  let interface n = match owner n with
    | Some u -> cycle_text u
    | None -> Option.get (text_of (files_of n) (if modules then ".cppm" else ".hpp")) in
  (* fma = true in [build]: the compiler may fuse in the text of the program's own modules, and in nothing of the runtime's or the
     standard modules', some of which count on each rounding (math.fsum). On the same line, which the source map counts *)
  let fused n text =
    if not project.fma || Semantic.Stdmods.is_std_module n then text
    else
      let opens l = String.starts_with ~prefix:"namespace snk" l && String.ends_with ~suffix:" {" l in
      let lines = String.split_on_char '\n' text in
      if not (List.exists opens lines) then text
      else String.concat "\n" (List.map (fun l -> if opens l then l ^ "  SNK_FMA_ON" else l) lines) ^ "SNK_FMA_OFF\n" in
  { program = p.name; modules;
    cppms = List.map (fun (n, t) -> (n, fused n t)) (if not modules then []
             else List.map (fun n ->
                 if List.mem_assoc n cycles then (n, cycle_text n)
                 else match owner n with
                   | Some u -> (n, Cppgen.Cycle_unit.forwarding_module ~member:n ~unit:u ~file:(file_of n))
                   | None -> (n, interface n)) order);
    impls = List.map (fun (n, t) -> (n, fused n t)) (if modules then List.map (fun n -> (n, Option.get (text_of (files_of n) ".impl.cpp"))) names else []);
    owners = List.concat_map (fun (u, ms) -> List.map (fun (m : Hir.module_) -> (m.mod_name, u)) ms) cycles;
    headers = List.map (fun (n, h, c) -> (n, fused n h, Option.map (fused n) c)) (if modules then []
               else List.map (fun n ->
                   if List.mem_assoc n cycles then (n, cycle_text n, None)
                   else match owner n with
                     | Some u -> (n, Cppgen.Cycle_unit.forwarding_header ~member:n ~unit:u ~file:(file_of n), text_of (files_of n) ".cpp")
                     | None -> (n, interface n, text_of (files_of n) ".cpp")) order);
    main_cpp = main_text; register_cpp = register_text; smap;
    header_dirs = List.sort_uniq compare header_dirs;
    summaries = List.map (fun ((m : Hir.module_), _, _, _, _, _) -> (m.mod_name, Summary.make ~interface:(interface m.mod_name) m)) outs;
    imports = unit_imports;
    interface_imports = (if not modules then []
                         else List.map (fun n ->
                             match owner n with
                             (* a member's forwarding module is `export module n; export import u;` *)
                             | Some u when not (List.mem_assoc n cycles) -> (n, [ u ])
                             | Some _ | None -> (n, Option.value (Hashtbl.find_opt interface_imports_of n) ~default:[])) order);
    root_name = p.root.mod_name; functions; facts; declared = !declared; shared = [] }

(* The sections of the source map [smap] of the files of unit [n], without the first line *)
let map_of smap n =
  let b = Buffer.create 4096 and on = ref false in
  List.iter (fun l ->
      if String.starts_with ~prefix:"file " l then
        (on := match String.split_on_char ' ' l with _ :: f :: _ -> f = n ^ ".hpp" || f = n ^ ".cpp" | _ -> false);
      if !on then (Buffer.add_string b l; Buffer.add_char b '\n')) (String.split_on_char '\n' smap);
  Buffer.contents b

let generic_containers = [ "heapq"; "bisect"; "collections" ]

(* [g], a development build's, with the C++ of its standard modules that every program shares (Library_files) in place of its own,
   wherever that has all that this program's would have: whatever is not declared there, or declared otherwise, a method that a
   class of the program's overrides among them, keeps the module's C++ for this program, and with it that of each module that
   imports it. *)
let take_shared ~root_dir (lib : Library_files.t) (g : generated) =
  let std = Hashtbl.create 64 in
  List.iter (fun (n, _) -> Hashtbl.replace std n ()) g.declared;
  List.iter (fun (m, u) -> if Hashtbl.mem std u then Hashtbl.replace std m ()) g.owners;
  let imports_in is n = Option.value (List.assoc_opt n is) ~default:[] in
  let natives n = List.exists (fun (l : Native.t) -> List.mem n l.modules) Native.libraries in
  (* (a C library, or C functions of the system's, which a build has only for the modules that the program itself has) *)
  let needs_c n = natives n || contains (Option.value (Library_files.file lib n ".cpp") ~default:"") "snakehead_ffi_" in
  let own = Hashtbl.create 16 in   (* those that keep it, and why *)
  let keep n why = if not (Hashtbl.mem own n) then (Hashtbl.replace own n why; true) else false in
  Hashtbl.iter (fun n () ->
      match List.assoc_opt n lib.units with
      | None -> ignore (keep n "it is written for each program")
      | Some _ ->
        Option.iter (fun here ->
            let there = Hashtbl.create 512 in
            List.iter (fun l -> Hashtbl.replace there l ()) (Library_files.lines (Option.value (Library_files.file lib n ".declared") ~default:""));
            Option.iter (fun l -> ignore (keep n l)) (List.find_opt (fun l -> not (Hashtbl.mem there l)) here)) (List.assoc_opt n g.declared);
        if List.assoc_opt n lib.members <> List.assoc_opt n g.owners then ignore (keep n "its import cycle is another")) std;
  (* (containers of items of any type, whose loops are 13 to 37% slower in the shared text: where the program itself imports them) *)
  List.iter (fun (m, imports) ->
      if not (Hashtbl.mem std m) then List.iter (fun n -> if List.mem n generic_containers && Hashtbl.mem std n then ignore (keep n "the program uses it, and its own is faster")) imports) g.imports;
  let rec spread () =
    let more = Hashtbl.fold (fun n () more ->
        (* (and what a module that the shared text alone imports comes to: it would be taken with it) *)
        let seen = Hashtbl.create 8 in
        let rec bad d =
          Hashtbl.mem own d
          || (not (Hashtbl.mem std d || Hashtbl.mem seen d)
              && (Hashtbl.replace seen d (); needs_c d || List.exists bad (imports_in lib.units d @ List.filter_map (fun (m, u) -> if u = d then Some m else None) lib.members))) in
        let unit = match List.assoc_opt n g.owners with
          | Some u -> u :: List.filter_map (fun (m, u') -> if u' = u then Some m else None) g.owners
          | None -> List.filter_map (fun (m, u) -> if u = n then Some m else None) g.owners in
        match List.find_opt bad (unit @ imports_in g.imports n @ imports_in lib.units n) with
        | Some d -> keep n ("it goes with " ^ d) || more
        | None -> more) std false in
    if more then spread () in
  spread ();
  let taken = Hashtbl.create 64 in
  let rec take n =
    if not (Hashtbl.mem taken n) then begin
      Hashtbl.replace taken n ();
      List.iter take (imports_in lib.units n);
      List.iter (fun (m, u) -> if u = n then take m) lib.members
    end in
  Hashtbl.iter (fun n () -> if not (Hashtbl.mem own n) then take n) std;
  (* (one that only the shared text imports may come to one that keeps its own) *)
  if Hashtbl.fold (fun n () bad -> bad || Hashtbl.mem own n || (not (Hashtbl.mem std n) && needs_c n)) taken false then (g, own)
  else begin
    let is_taken n = Hashtbl.mem taken n in
    let units = List.filter (fun (n, _) -> is_taken n) lib.units in
    let text n ext = match Library_files.file lib n ext with Some t -> t | None -> failwith ("the shared C++ of the library lacks " ^ n ^ ext ^ ": delete " ^ lib.dir) in
    let rest smap = match String.index_opt smap '\n' with
      | None -> smap
      | Some k ->
        let b = Buffer.create (String.length smap) and on = ref true in
        List.iter (fun l ->
            if String.starts_with ~prefix:"file " l then
              (on := match String.split_on_char ' ' l with _ :: f :: _ -> not (is_taken (Filename.remove_extension f)) | _ -> true);
            if !on && l <> "" then (Buffer.add_string b l; Buffer.add_char b '\n')) (String.split_on_char '\n' (String.sub smap (k + 1) (String.length smap - k - 1)));
        (* (each file of the library named from the program's directory, as this program's own text does) *)
        let above = match Lazy.force Semantic.Stdmods.dir with Some d -> Filename.dirname d | None -> "" in
        let placed l = match String.split_on_char ' ' l with
          | "file" :: f :: (_ :: _ as path) -> String.concat " " [ "file"; f; Semantic.Front.relative_to root_dir (Filename.concat above (String.concat " " path)) ]
          | _ -> l in
        String.sub smap 0 (k + 1)
        ^ String.concat "" (List.map (fun (n, _) -> String.concat "\n" (List.map placed (String.split_on_char '\n' (text n ".map")))) units) ^ Buffer.contents b in
    ({ g with
       headers = List.map (fun (n, _) -> (n, text n ".hpp", Library_files.file lib n ".cpp")) units @ List.filter (fun (n, _, _) -> not (is_taken n)) g.headers;
       imports = units @ List.filter (fun (n, _) -> not (is_taken n)) g.imports;
       owners = List.filter (fun (m, _) -> is_taken m) lib.members @ List.filter (fun (m, _) -> not (is_taken m)) g.owners;
       smap = rest g.smap; shared = List.map fst units }, own)
  end

(* SNAKEHEAD_LIBRARY_SHARED=0: a development build has its own C++ of the library's too; =1: `snakehead emit cpp` writes the shared one as well *)
let library_setting () = Sys.getenv_opt "SNAKEHEAD_LIBRARY_SHARED"

(* Whether the program of [project] may take the shared C++ of the library: one that stands alone, with the options that the library was
   compiled with. (A host may drive or derive from any class; with ints of a fixed size the text is another.) *)
let may_share ~modules (project : Semantic.Project.t) =
  library_setting () <> Some "0" && not modules && project.main = None && project.runner = None && project.entry = None && project.register = Reg_none
  && !Syntax.Int_mode.bigint && !Syntax.Int_mode.eager_free && not !Syntax.Int_mode.assert_ranges && not !Semantic.Relations.host_threads
  && !Semantic.Context.test_names = None && !Opt.off = Opt.in_development && (match Semantic.Value_classes.setting () with None | Some "check" -> true | Some _ -> false)
  && Sys.getenv_opt "SNAKEHEAD_SHADOW_STACK" = None && not !Semantic.Ffi.web && not (Semantic.Project.has_host project) && Semantic.Project.has_files project

(* What --explain says of a program that may not *)
let explain_unshared (g : generated) =
  let std text = match String.index_opt text '\n' with Some k -> contains (String.sub text 0 k) "stdlib/" | None -> false in
  List.iter (fun (n, hpp, _) -> if std hpp then print_endline (n ^ ": C++ of this program's own: the program's options are not those of the shared text"))
    (List.sort compare g.headers)

(* [generate] for such a program: its own C++, the library's shared *)
let generate_shared ?(explain = false) ~file make =
  let used = Semantic.Library_apart.used in
  Fun.protect ~finally:(fun () -> used := false) @@ fun () ->
  used := true;
  let g : generated = make () in
  if g.declared = [] || !Semantic.Front.loads then g
  else
    let some t = Hashtbl.length t > 0 in
    let kind = { Library_files.dynamic = some Semantic.Types.dynamic_mods || some Semantic.Types.mixed_mods; threads = !Syntax.Threads.on } in
    match Library_files.get kind with
    | None -> g
    | Some lib ->
      let g, own = take_shared ~root_dir:(let _, d, _, _, _, _ = Semantic.Front.root_of file in d) lib g in
      if explain then
        List.iter print_endline (List.sort compare (Hashtbl.fold (fun n why l -> Printf.sprintf "%s: C++ of this program's own: %s" n why :: l) own []));
      g

(* Write [text] to [path] unless it holds it already (its time then stays). *)
let write_if_changed path text =
  if not (Sys.file_exists path && Syntax.Parse.read_file path = text) then Toolchain.write_file path text

(* The number of a source map: of its text, by which the runtime knows a <program>.snkmap of another build, or a damaged
   one (snakehead::detail::source_map_text, which counts it the same way; 62 bits, which an OCaml int holds) *)
let map_number text =
  let h = ref 0xbf29ce484222325 in
  String.iter (fun c -> h := (!h lxor Char.code c) * 0x100000001b3 land 0x3fffffffffffffff) text;
  !h

let map_suffix = "_map.cpp"
let map_text g =
  Printf.sprintf "// Which %s.snkmap is this build's (generated by Snakehead)\nextern \"C\" void snakehead_source_map_is(unsigned long long number);\n\
                  namespace {\nconst struct Map {\n    Map() { snakehead_source_map_is(%dULL); }\n} map;\n}\n" g.program (map_number g.smap)

(* The files: each unit's .cppm (and each module's .impl.cpp after it), or each unit's .hpp
   and .cpp, <program>_main.cpp, <program>.snkmap, and for a program of several modules each
   module's interface summary (<module>.snki). The module files come as (unit, file) pairs, each
   unit's in order. With [prune] (a build's directory), the C++ files the last build of the
   program wrote (<program>.generated) that this one does not are removed: an import cycle's
   unit once the cycle is broken, so that it is never compiled or imported again. *)
let write_generated ?(summaries = false) ?(prune = false) dir (g : generated) =
  Toolchain.mkdir_p dir;
  let p name = Filename.concat dir name in
  let put name text = let f = p name in write_if_changed f text; f in
  let module_files =
    List.concat_map (fun (name, text) ->
        (name, put (name ^ ".cppm") text)
        :: (match List.assoc_opt name g.impls with Some t -> [ (name, put (impl_file name) t) ] | None -> [])) g.cppms
    @ List.concat_map (fun (name, h, c) ->
        (name, put (name ^ ".hpp") h) :: (match c with Some c -> [ (name, put (name ^ ".cpp") c) ] | None -> [])) g.headers in
  let main_cpp = Option.map (fun text -> put (g.program ^ "_main.cpp") text) g.main_cpp in
  let register_cpp = Option.map (fun text -> put (g.program ^ "_register.cpp") text) g.register_cpp in
  write_if_changed (p (g.program ^ ".snkmap")) g.smap;
  let spis =
    if summaries || List.length g.summaries > 1 then
      List.map (fun (name, text) -> put (name ^ ".snki") (Syntax.Own_member.written text)) g.summaries
    else [] in
  if prune then begin
    let record = p (g.program ^ ".generated") in
    let now = List.map (fun (_, f) -> Filename.basename f) module_files in
    if Sys.file_exists record then
      List.iter (fun f ->
          if f <> "" && not (List.mem f now) && Sys.file_exists (p f) then Sys.remove (p f))
        (String.split_on_char '\n' (Syntax.Parse.read_file record));
    write_if_changed record (String.concat "\n" now ^ "\n")
  end;
  (module_files, main_cpp, register_cpp, p (g.program ^ ".snkmap"), spis)

(* The runtime directory: --runtime, or found upward from the executable or the
   current directory (Semantic.Place_of_compiler). *)
let find_runtime ?runtime () =
  match runtime with
  | Some r -> r
  | None ->
    match Semantic.Place_of_compiler.find "runtime" ~has:"modules/snakehead.cppm" with
    | Some r -> r
    | None -> failwith "the snakehead runtime was not found: pass -X runtime=DIR"

(* (not __pycache__: Python writes there when a debugger loads runtime/debug's views, or the VM is
   built, and no build reads it) *)
let rec newest_mtime dir =
  Array.fold_left (fun acc name ->
      let p = Filename.concat dir name in
      if name = "__pycache__" then acc
      else if Sys.is_directory p then max acc (newest_mtime p) else max acc (Unix.stat p).Unix.st_mtime) 0.0 (Sys.readdir dir)

(* The collector the runtime is built on: snakehead::gc (plain C++ on the standard library), part
   of the runtime's tree: its headers are in the runtime's include directory (snakehead/gc/gc.hpp,
   an include directory of every build already) and its source is src/gc/gc.cpp. *)
let gc_source runtime =
  (* the mini collector (src/gc/mini.cpp, docs/design/microcontroller.md) when the build defines
     SNAKEHEAD_GC_MINI: `gc = "mini"`, or SNAKEHEAD_CLANG_FLAGS="-DSNAKEHEAD_GC_MINI" *)
  let file = if List.mem "-DSNAKEHEAD_GC_MINI" (Toolchain.extra_clang_flags ()) then "mini.cpp" else "gc.cpp" in
  Filename.concat runtime (Filename.concat "src" (Filename.concat "gc" file))

(* What the runtime's files hold, by their names in it: read once in a process ([newest]: runtime_mtime, which a later build of the
   same process may find changed) *)
let runtime_digests : (string, string) Hashtbl.t = Hashtbl.create 2

let runtime_digest ~newest runtime =
  let asked = Printf.sprintf "%.6f %s" newest runtime in
  match Hashtbl.find_opt runtime_digests asked with
  | Some d -> d
  | None ->
    let rec files below =
      List.concat_map (fun name ->
          let rel = if below = "" then name else below ^ "/" ^ name in
          if name = "__pycache__" then []
          else if Sys.is_directory (Filename.concat runtime rel) then files rel
          else [ rel ^ " " ^ Digest.to_hex (Digest.file (Filename.concat runtime rel)) ])
        (List.sort compare (Array.to_list (Sys.readdir (Filename.concat runtime below)))) in
    let d = Summary.digest (String.concat "\n" (files "")) in
    Hashtbl.replace runtime_digests asked d;
    d

(* Commands as a key holds them: what this compiler tells the C++ compiler, whichever compiler it is *)
let commands_digest (steps : Toolchain.step list list) =
  Summary.digest (String.concat "\n" (List.concat_map (List.map (fun (s : Toolchain.step) -> String.concat "\000" (s.prog :: s.args))) steps))

(* The newest file of the runtime (which holds the collector, and snakehead/class/class.hpp, the
   header on the standard library that host C++ may include on its own): a runtime object older
   than it is rebuilt. *)
let runtime_mtime runtime = newest_mtime runtime

(* A unit's compile as jobs: one, or with clang a module interface's two (Toolchain.two_phase),
   the BMI's under [bmi_name] (what importers wait for) and the object's after it. *)
let unit_jobs ?label ?bmi_name ~waits ~on_success (steps : Toolchain.step list) =
  match steps with
  | [ s ] -> [ Jobs.job ?label ~provides:(Option.to_list bmi_name) ~waits ~on_success s ]
  | [ precompile; codegen ] ->
    let name = match bmi_name with Some b -> b | None -> invalid_arg "unit_jobs: a two-step compile without a BMI" in
    [ Jobs.job ?label ~provides:[ name ] ~waits precompile;
      Jobs.job ?name:(Option.map (fun l -> l ^ " (object)") label) ~waits:[ name ] ~on_success codegen ]
  | _ -> invalid_arg "unit_jobs"

(* What the runtime module's BMI is waited for as. *)
let runtime_bmi = "bmi (runtime) snakehead"

(* Whether [obj]'s module interface [src] has its BMI (clang's; MSVC's IFC is not looked for). *)
let bmi_present (t : Toolchain.t) ~dir ~interface ~modules src =
  (not (interface && modules)) || (match Toolchain.bmi_file t ~bmi:dir src with Some b -> Sys.file_exists b | None -> true)

let first_line s = match String.index_opt s '\n' with Some k -> String.sub s 0 k | None -> s

(* -- the shared runtime cache ------------------------------------------------------ *)

(* A clean build of a program would otherwise compile the runtime (4-8 s of C++) into its own
   build directory; another program, or the same one built again from scratch, does not need to.
   The runtime's objects and BMIs are kept under a user cache directory, keyed by everything
   they are built from (the toolchain and its flags, the runtime's path and contents, the commands;
   the module form's by the newest file's time and this Snakehead's own digest), and copied into a
   build directory that has none. *)

let cache_root = Cache.root

(* ThinLTO's cache in the shared cache, for the links of every build directory; None where there is
   no shared cache, or none that can be written (the link then keeps one beside the executable) *)
let lto_cache_dir () =
  Option.bind (cache_root ()) (fun root ->
      let dir = Filename.concat root "thinlto" in
      match Toolchain.mkdir_p dir; Unix.access dir [ Unix.W_OK; Unix.X_OK ] with
      | () -> Some dir
      | exception (Unix.Unix_error _ | Sys_error _) -> None)

(* The limits of each of the shared cache's directories runtime/, pch/ and std/, whose entries are
   directories: when something is put into one, at most once a day, what no build used for 14
   days goes, then the least recently used past 1 GB, but never what was used within a day, which a
   build may be reading. An entry goes as a whole; a build that finds none makes it again. *)
let cache_days = 14.0 and cache_bytes = 1 lsl 30

(* An entry is used: said by a file of its own, as the time of a precompiled header's source counts *)
let mark_used = Cache.mark_used

let mtime f = try Some (Unix.stat f).Unix.st_mtime with Unix.Unix_error _ -> None

let prune_cache root =
  let stamp = Filename.concat root "pruned" in
  let now = Unix.gettimeofday () in
  let day = 86400.0 in
  match mtime stamp with
  | Some t when now -. t < day -> ()
  | _ ->
    (try
       Toolchain.write_file_atomic stamp "";
       let files d = List.map (Filename.concat d) (Array.to_list (Sys.readdir d)) in
       let remove d =
         (* (first what makes an entry one that can be used) *)
         let first, rest = List.partition (fun f -> Filename.check_suffix f ".key" || Filename.check_suffix f ".pch") (files d) in
         List.iter Sys.remove (first @ rest); Unix.rmdir d in
       let entries = List.filter_map (fun d ->
           if not (Sys.is_directory d) then None
           else
             let fs = files d in
             let used = List.fold_left (fun acc f -> max acc (Option.value (mtime f) ~default:0.0)) 0.0 fs in
             let size = List.fold_left (fun acc f -> acc + (try (Unix.stat f).Unix.st_size with Unix.Unix_error _ -> 0)) 0 fs in
             Some (used, size, d)) (files root) in
       ignore (List.fold_left (fun total (used, size, d) ->
           let total = total + size in
           let unused = now -. used in
           (* (another build may take it away at the same time) *)
           if unused > day && (unused > cache_days *. day || total > cache_bytes) then
             (try remove d with Sys_error _ | Unix.Unix_error _ -> ());
           total) 0 (List.sort (fun (a, _, _) (b, _, _) -> compare b a) entries))
     with Sys_error _ | Unix.Unix_error _ -> ())

(* Whether a build's objects are made for one program's profile (--pgo), which no other build can use: they stay out
   of the shared cache *)
let own_profile (t : Toolchain.t) = match t.pgo with Profile _ -> true | No_profile | Counting -> false

(* The objects of standard modules in the shared cache: <root>/std/<module>-<key>/, each with the
   C++ it was made from, which it was compiled from there (so that its debug information names files
   that stay, not one program's build directory, and it is the same for every program). The C++
   of most standard modules is the same in every program; the key holds all of it, and what every object
   is keyed by. The header form. *)
let std_cache_root (t : Toolchain.t) ~modules =
  if modules || own_profile t then None else Option.map (fun root -> Filename.concat root "std") (cache_root ())

let digest_file f =
  if Sys.file_exists f && not (Sys.is_directory f) then Digest.to_hex (Digest.file f) else "-"

let norm_path p = String.lowercase_ascii (String.map (fun c -> if c = '\\' then '/' else c) p)

(* The runtime's cache directory for this build, or None (the module form with MSVC, whose IFC has no name this
   enumerates; with no cache directory). *)
let runtime_cache_dir (t : Toolchain.t) ~key ~newest ~modules =
  match (t.kind, cache_root ()) with
  | Msvc _, _ when modules -> None
  | _ when own_profile t -> None
  | _, None -> None
  | _, Some root ->
    (* (the header form's key has the runtime's contents and the commands: neither its files' times, which a checkout changes,
       nor this compiler, of which the objects have nothing else) *)
    let identity = if modules then String.concat "\n" [ key; Printf.sprintf "newest %.6f" newest; "snakehead " ^ digest_file Sys.executable_name ] else key in
    let key = String.sub (Summary.digest identity) 0 24 in
    Some (Filename.concat (Filename.concat root "runtime") key)

(* The lock of who makes the runtime for a toolchain and its flags, in the shared cache: held from before it is looked for again until
   it is there, or the build has failed. (Its precompiled header goes with it.) *)
let runtime_lock = ref None

let runtime_made () = Option.iter (fun fd -> runtime_lock := None; Unix.close fd) !runtime_lock

let wait_for_runtime (t : Toolchain.t) ~runtime ~newest =
  Option.iter (fun root ->
      let key = Summary.digest (Toolchain.flags_key t ^ " " ^ norm_path runtime ^ " " ^ runtime_digest ~newest runtime) in
      try
        let d = Filename.concat root "locks" in
        Toolchain.mkdir_p d;
        let fd = Unix.openfile (Filename.concat d ("runtime-" ^ String.sub key 0 24)) [ Unix.O_RDWR; Unix.O_CREAT; Unix.O_CLOEXEC ] 0o644 in
        runtime_lock := Some fd;
        Unix.lockf fd Unix.F_LOCK 0
      with Unix.Unix_error _ | Sys_error _ -> runtime_made ()   (* (no locks there: each makes its own) *)) (cache_root ())

(* [src] copied to [dst], whole or not at all (the directory made first); a file system that
   refuses fails quietly, and the build compiles again. *)
let copy_file_atomic src dst =
  Toolchain.mkdir_p (Filename.dirname dst);
  match In_channel.with_open_bin src In_channel.input_all with
  | data -> (try Toolchain.write_file_atomic dst data with Sys_error _ -> ())
  | exception Sys_error _ -> ()

(* The job that makes the runtime's headers one precompiled header (runtime_pch, below) *)
let pch_name = "pch (runtime) snakehead"

(* Whether a source of the runtime's may be compiled with it: it reads the headers that hold most of the runtime
   (the core's, host.h and os.hpp are small, and take less than the precompiled header does), and sets nothing for
   them before (jobs.cpp) *)
let reads_headers src =
  let prefix = "#include \"snakehead/" in
  let small l = List.exists (fun p -> String.starts_with ~prefix:(prefix ^ p) l) [ "core/"; "host.h\""; "os.hpp\"" ] in
  let rec go = function
    | [] -> false
    | l :: _ when String.starts_with ~prefix:"#define SNAKEHEAD_" l -> false
    | l :: _ when String.starts_with ~prefix l && not (small l) -> true
    | _ :: rest -> go rest in
  go (String.split_on_char '\n' (Syntax.Parse.read_file src))

(* The register VM's units in a program that holds it (docs/design/vm-in-programs.md) *)
let vm_sources = [ "vm.cpp"; "verify.cpp"; "linked.cpp"; "standard.cpp" ]
let vm_flags = [ "-DSNAKEHEAD_VM_BORDER=1"; "-DSNAKEHEAD_VM_LOADING=1"; "-DSNAKEHEAD_GC_CONSERVATIVE=1" ]
(* (vm.cpp's own: the desktop's profile, runtime/vm/profiles.py) *)
let vm_options = [ "-DSNAKEHEAD_VM_IMAGE_RAM=1"; "-DSNAKEHEAD_VM_QUICKEN=1"; "-DSNAKEHEAD_VM_CACHES=1"; "-DSNAKEHEAD_VM_NARROW_LISTS=1" ]

(* The image of the standard modules (Standard), which runtime/vm/standard.cpp puts into the program *)
let standard_image () =
  let path = Lazy.force Standard.path in
  let flag = Printf.sprintf "-DSNAKEHEAD_STANDARD_IMAGE=\"%s\"" (String.map (fun c -> if c = '\\' then '/' else c) path) in
  (* (the flags say what an object was made of, and the file that SNAKEHEAD_STANDARD_IMAGE names may be another later) *)
  [ flag; "-DSNAKEHEAD_STANDARD_IMAGE_IS=" ^ Digest.to_hex (Digest.file path) ]

(* The flags of vm.cpp for its JIT, whose stencils clang makes (Stencils; docs/design/jit.md), once for each
   clang: none where the JIT is not for the system, or where they cannot be made, which is said. *)
let jit_flags (t : Toolchain.t) ~runtime ~dir =
  let out prog args = match Toolchain.capture prog args with
    | text -> String.trim text
    | exception (Failure _ | Sys_error _ | Unix.Unix_error _) -> "" in
  let processor clang = match String.split_on_char '-' (out clang [ "-dumpmachine" ]) with
    | machine :: rest ->
      let linux = List.mem "linux" rest && not (List.exists (String.starts_with ~prefix:"android") rest) in
      let mac = List.exists (fun s -> String.starts_with ~prefix:"darwin" s || String.starts_with ~prefix:"macos" s) rest in
      (match machine with
       | "x86_64" when linux -> Some Stencils.x86_64
       | "aarch64" | "arm64" when linux || mac -> Some Stencils.aarch64
       | _ -> None)
    | [] -> None in
  match (match t.kind with Clang clang -> Option.map (fun p -> (clang, p)) (processor clang) | _ -> None) with
  | Some (clang, processor) ->
    let jit = Filename.concat runtime "vm/jit" in
    let key = Summary.digest (String.concat "\n" (processor.triple :: out clang [ "--version" ] :: List.map digest_file [ Sys.executable_name; Filename.concat jit "stencils.cpp"; Filename.concat jit "abi.hpp" ])) in
    let place = Filename.concat (match cache_root () with Some root -> Filename.concat root "stencils" | None -> Filename.concat dir "stencils") (String.sub key 0 24) in
    let header = Filename.concat place "jit_stencils.h" in
    if not (Sys.file_exists header) then begin
      Toolchain.mkdir_p place;
      (* (Xcode's clang has refused them, LLVM's own takes them: Homebrew's, where it is; runtime/vm/build.py has the same list) *)
      let homebrew = List.filter Sys.file_exists (List.map (fun v -> "/opt/homebrew/opt/llvm" ^ v ^ "/bin/clang++") [ ""; "@20"; "@19"; "@18"; "@17"; "@16" ]) in
      let rec made_by clang others =
        try Stencils.make processor ~clang ~jit ~dir:place
        with (Failure _ | Sys_error _) as e -> (match others with next :: rest -> made_by next rest | [] -> raise e) in
      match made_by clang homebrew with
      | text ->
        let made = Printf.sprintf "%s.%d" header (Unix.getpid ()) in
        Out_channel.with_open_bin made (fun oc -> output_string oc text);
        Sys.rename made header
      | exception (Failure why | Sys_error why) ->
        Syntax.Diag.notice ("note: the register VM that runs loaded modules is built without its JIT, so it only interprets: its stencils were not made (docs/design/jit.md): " ^ why)
    end;
    if Sys.file_exists header then [ "-DSNAKEHEAD_VM_JIT=1"; "-I" ^ place ] else []
  | None -> []

(* The functions of the system that the standard modules' image calls, as natives of the VM: the C unit and the C++ one, written into [dir] *)
let system_natives ~runtime ~dir =
  let stdlib = match Lazy.force Semantic.Stdmods.dir with Some d -> d | None -> failwith "stdlib/ is not found" in
  Vm_system.write ~build_file:(Filename.concat stdlib "snakehead_system_build.py") ~vm:(Filename.concat runtime "vm") ~dir

(* What the VM in a program needs of the build *)
let check_loads (t : Toolchain.t) ~modules =
  let no fmt = Printf.ksprintf (fun s -> failwith ("importlib.import_module: a program compiled to C++ holds the register VM for it, which " ^ s)) fmt in
  (match t.kind with
   | Msvc _ -> no "MSVC does not compile (--cc clang)"
   | Emscripten _ -> no "a WebAssembly build cannot have yet: build it with --vm"
   | Clang _ | Gcc _ -> ());
  if modules then no "is not built as C++ modules yet (cxx-modules = false)";
  if List.mem "-DSNAKEHEAD_GC_MINI" (Toolchain.extra_clang_flags ()) then no "needs the incremental collector (not gc = \"mini\")"

(* The runtime: the module `snakehead` (its interface and implementation unit), or in the header
   form its sources (runtime/src) as ordinary translation units, each runtime object defined
   once, in them; and the collector's source (runtime/src/gc/gc.cpp), an ordinary translation unit
   in both forms (the module's global module fragment includes its headers). Returns each
   object with its stamp (what its <object>.key will hold: the key, and when it was built, a
   line that changes at each compile, so that the program's objects, keyed by it, are compiled
   again against a new BMI) and the jobs that compile those not up to date.
   [pch]: its headers precompiled, for the sources that read them: each would parse them otherwise.
   [vm]: the register VM too, for a program that loads modules (runtime/vm), and the flags of vm.cpp alone. *)
let runtime_jobs ?(modules = true) ?vm ?runtime_time ?pch (t : Toolchain.t) ~runtime ~dir =
  let include_dir = Filename.concat runtime "include" in
  (* [runtime_time], when a build has it already: runtime_mtime walks the runtime's tree (the collector's and Class's
     files among them), and the build's keys and its objects want the same value *)
  let newest = match runtime_time with Some t -> t | None -> runtime_mtime runtime in
  let units =
    if modules then [ ("modules/snakehead.cppm", true, [], ""); ("modules/snakehead_impl.cpp", false, [ runtime_bmi ], "") ]
    else
      List.map (fun n -> (Filename.concat "src" n, false, [], "snakehead_rt_"))
        (List.sort compare (List.filter (fun n -> Filename.check_suffix n ".cpp") (Array.to_list (Sys.readdir (Filename.concat runtime "src"))))) in
  let units = units @ (if vm <> None then List.map (fun n -> ("vm/" ^ n, false, [], "snakehead_vm_")) vm_sources else []) in
  let units = List.map (fun (src, interface, waits, prefix) -> (Filename.concat runtime src, interface, waits, prefix)) units
              @ [ (gc_source runtime, false, [], "snakehead_") ] in
  (* a runtime object is rebuilt when the runtime changed (its newest file) or when it was built
     with other flags (<object>.key: the profile, link-time optimisation, the debug information,
     the debug checks, SNAKEHEAD_CLANG_FLAGS): a bitcode runtime is no use to a link without lld, and an object built
     without SNAKEHEAD_DEBUG is not one the program's may be linked with. Another runtime's (a
     build directory used from two checkouts) is not this one's either, however new *)
  let vm_key = match vm with Some flags -> " vm " ^ String.concat " " flags | None -> "" in
  (* (the VM is optimised in every profile; the check of an image ends by an exception) *)
  let of_vm src = Filename.basename (Filename.dirname src) = "vm" in
  let cflags src = if not (of_vm src) then [] else
      (if t.profile = Toolchain.Dev then [ "-O2" ] else [])
      @ (match Filename.basename src with "verify.cpp" -> [ "-fexceptions" ] | "linked.cpp" -> [ "-DSNAKEHEAD_VM_LINKED_SYSTEM" ] | "vm.cpp" | "standard.cpp" -> Option.value vm ~default:[] | _ -> []) in
  let steps ~dir ?pch (src, interface, _, _) obj =
    Toolchain.compile_steps t ~include_dir ~bmi:dir ~bmi_dirs:[ dir ] ~interface ~modules ~engine:(of_vm src) ~cflags:(cflags src) ?pch src obj in
  let key = Toolchain.flags_key t ^ " modules " ^ string_of_bool modules ^ " runtime " ^ norm_path runtime ^ vm_key
            ^ if modules then "" else
              " contents " ^ runtime_digest ~newest runtime
              ^ " commands " ^ commands_digest (List.map (fun u -> steps ~dir:"<dir>" u "<object>") units) in
  let obj_of (src, _, _, prefix) =
    Filename.concat dir (prefix ^ Filename.remove_extension (Filename.basename src) ^ Toolchain.obj_ext t) in
  (* each unit's files: its object, its key, and a clang module interface's BMI *)
  let files_of u =
    let obj = obj_of u in
    obj :: (obj ^ ".key")
    :: (match (u, modules) with
        | (src, true, _, _), true -> Option.to_list (Toolchain.bmi_file t ~bmi:dir src)
        | _ -> []) in
  let all_files = List.concat_map files_of units in
  let cache = runtime_cache_dir t ~key ~newest ~modules in
  let complete c =
    List.for_all (fun f ->
        let cf = Filename.concat c (Filename.basename f) in
        Sys.file_exists cf && (not (Filename.check_suffix f ".key") || first_line (Syntax.Parse.read_file cf) = key))
      all_files in
  (* a complete cache entry: every file there, its keys this build's -- copied into the build
     directory unless it holds this key already *)
  let from_cache () =
    match cache with
    | None -> None
    | Some c ->
      let cached f = Filename.concat c (Filename.basename f) in
      if not (complete c) then None
      else begin
        mark_used c;
        (* the build directory holds this entry's objects: each stamp the entry's own (its key
           alone, the flags, is the same for an object built from an older runtime) *)
        let same = List.for_all (fun u ->
            let kf = obj_of u ^ ".key" in
            Sys.file_exists kf && Syntax.Parse.read_file kf = Syntax.Parse.read_file (cached kf)) units in
        List.iter (fun f -> if (not same && Sys.file_exists (cached f)) || not (Sys.file_exists f)
                    then copy_file_atomic (cached f) f) all_files;
        if List.for_all Sys.file_exists all_files then
          Some (List.map obj_of units, List.map (fun u -> Syntax.Parse.read_file (obj_of u ^ ".key")) units)
        else None
      end in
  match from_cache () with
  | Some (objs, stamps) -> (objs, stamps, [], fun () -> ())
  | None ->
    let units = List.map (fun ((src, interface, waits, _) as u) ->   (* (its key says all that the header form's object is of) *)
        let obj = obj_of u in
        let kf = obj ^ ".key" in
        let old = if Sys.file_exists kf then Some (Syntax.Parse.read_file kf) else None in
        let current = Sys.file_exists obj && (not modules || (Unix.stat obj).Unix.st_mtime >= newest) && bmi_present t ~dir ~interface ~modules src
                      && (match old with Some k -> first_line k = key | None -> false) in
        match old with
        | Some stamp when current -> (obj, stamp, [])
        | _ ->
          (* the key goes first: a build stopped before the object is written leaves none *)
          if Sys.file_exists kf then Sys.remove kf;
          let stamp = if modules then Printf.sprintf "%s\nbuilt %.6f %d" key (Unix.gettimeofday ()) (Unix.getpid ()) else key in
          let pch = if Option.is_some pch && not (of_vm src) && reads_headers src then pch else None in
          let waits = if Option.is_some pch then pch_name :: waits else waits in
          let steps = steps ~dir ?pch u obj in
          (obj, stamp, unit_jobs ~label:("compile (runtime) " ^ Filename.basename src) ?bmi_name:(if interface then Some runtime_bmi else None)
             ~waits ~on_success:(fun () ->
                 (* (a runtime edited meanwhile: what the object is of is not known) *)
                 if modules || runtime_mtime runtime = newest then Toolchain.write_file_atomic kf stamp) steps)) units in
    (* after the compiles: what was built goes into the cache as a whole, a directory renamed to the entry's name. Two
       builds that miss it at once both compile, and the first one's stays: file by file the entry would have
       stamps of both, which is another key for the program's and the standard modules' objects than either's *)
    let publish () =
      match cache with
      | None -> ()
      | Some c ->
        let copy_to d = List.iter (fun f -> if Sys.file_exists f then copy_file_atomic f (Filename.concat d (Filename.basename f))) all_files in
        let whole = Printf.sprintf "%s.%d" c (Unix.getpid ()) in
        copy_to whole;
        (match Sys.rename whole c with
         | () -> ()
         | exception Sys_error _ ->   (* (there is one already: another build's, or one that lacks a file) *)
           (try Array.iter (fun f -> Sys.remove (Filename.concat whole f)) (Sys.readdir whole); Unix.rmdir whole
            with Sys_error _ | Unix.Unix_error _ -> ());
           if not (complete c) then copy_to c);
        prune_cache (Filename.dirname c) in
    (List.map (fun (o, _, _) -> o) units, List.map (fun (_, s, _) -> s) units, List.concat_map (fun (_, _, j) -> j) units, publish)

(* The runtime's headers as one precompiled header (clang's -include-pch, MSVC's /Yu), built once per
   toolchain, profile and flags in the shared cache and used by every unit of the header form:
   the units would each parse the runtime's ~9,000 lines otherwise (COMPILER.md "Build speed").
   Returns it (when one is used), the job that compiles it into the build directory, and what the key of a unit
   that uses it must hold of it ("" but for MSVC). *)

(* The time and the size of each header a precompiled header read: clang refuses it once one is another,
   and the system's headers (a package's update) are in no key. *)
let headers_text t deps =
  String.concat "" (List.filter_map (fun f ->
      match Unix.stat f with
      | st -> Some (Printf.sprintf "%.6f %d %s\n" st.Unix.st_mtime st.Unix.st_size f)
      | exception Unix.Unix_error _ -> None) (Toolchain.read_deps ~system:true t deps))

let headers_current file =
  match Syntax.Parse.read_file file with
  | exception Sys_error _ -> false
  | text ->
    text <> "" && List.for_all (fun l ->
        l = "" || match String.split_on_char ' ' l with
        | time :: size :: path ->
          (match Unix.stat (String.concat " " path) with
           | st -> Printf.sprintf "%.6f" st.Unix.st_mtime = time && string_of_int st.Unix.st_size = size
           | exception Unix.Unix_error _ -> false)
        | _ -> false) (String.split_on_char '\n' text)

let runtime_pch ?runtime_time (t : Toolchain.t) ~runtime ~defines ~dir =
  match t.kind with
  | Toolchain.Clang _ | Toolchain.Msvc _ ->
    let newest = match runtime_time with Some x -> x | None -> runtime_mtime runtime in
    (* the headers every generated unit of the header form includes (its .hpp) *)
    let preamble =
      "// Snakehead's runtime headers, precompiled by snakehead build (COMPILER.md \"Build speed\").\n\
       #pragma once\n\
       #include \"snakehead/snakehead.hpp\"\n\
       #include \"snakehead/check.hpp\"\n\
       #include \"snakehead/class/class.hpp\"\n" in
    let pch = Filename.concat dir "snakehead-pch.pch" in
    let key = Summary.digest (String.concat "\n"
        [ "pch 2"; Toolchain.flags_key t; "runtime " ^ norm_path runtime;
          "contents " ^ runtime_digest ~newest runtime; "defines " ^ String.concat " " defines;
          "preamble " ^ Summary.digest preamble;
          "commands " ^ commands_digest [ Toolchain.pch_steps ~shown:true t ~include_dir:(Filename.concat runtime "include") ~extra_includes:[]
                                            ~defines:("SNAKEHEAD_NO_MODULES" :: defines) "<source>" "<header>" ] ]) in
    let kf = pch ^ ".key" and headers = pch ^ ".headers" in
    let object_ = Toolchain.pch_object t pch in
    (* MSVC: which compile made it. The linker takes the debug information of a unit that used the header from the
       object of that very compile, so the units' keys hold this *)
    let signature = if object_ = None then None else Some (pch ^ ".made") in
    (* what one is *)
    let parts = Option.to_list object_ @ Option.to_list signature @ [ pch ] in
    let cache = match cache_root () with
      | Some _ when own_profile t -> None
      | Some r -> Some (Filename.concat (Filename.concat r "pch") (String.sub key 0 24))
      | None -> None in
    (* the header the PCH is compiled from stays where the PCH is cached: a PCH records the path of its
       source and clang refuses it once that file is gone, which a build directory (or a temporary one)
       does not survive (nor one that was written again since: its key holds the file's time). MSVC looks at
       neither: there it is in the build directory *)
    let src = match cache with
      | Some c -> Toolchain.mkdir_p c; Filename.concat (if object_ = None then c else dir) Toolchain.pch_header
      | None -> Filename.concat dir Toolchain.pch_header in
    write_if_changed src preamble;
    Option.iter mark_used cache;
    let made = if object_ = None then Option.value (mtime src) ~default:0.0 else 0.0 in
    let stamp = Printf.sprintf "%s\nheader %.6f" key made in
    let usable () = List.for_all Sys.file_exists parts && Sys.file_exists kf && Syntax.Parse.read_file kf = stamp && headers_current headers in
    (* (MSVC's parts are of one compile, also where two builds put theirs into the cache at once) *)
    let locked c f = if object_ = None then f () else Toolchain.with_lock ~quiet:true c f in
    (* (the list after what it is of: a build that reads between the two compiles its own) *)
    let publish () =
      match cache with
      | Some c ->
        locked c (fun () -> List.iter (fun f -> copy_file_atomic f (Filename.concat c (Filename.basename f))) (parts @ [ headers ]));
        prune_cache (Filename.dirname c)
      | None -> () in
    if not (usable ()) then begin
      (match cache with
       | Some c ->
         let cached f = Filename.concat c (Filename.basename f) in
         locked c (fun () ->
             if (match mtime (cached pch) with Some t -> t >= made | None -> false)
             && List.for_all (fun f -> Sys.file_exists (cached f)) parts && headers_current (cached headers) then begin
               copy_file_atomic (cached headers) headers;
               List.iter (fun f -> copy_file_atomic (cached f) f) parts;
               if List.for_all Sys.file_exists parts then Toolchain.write_file_atomic kf stamp
             end)
       | None -> ());
      if not (usable ()) && Sys.file_exists kf then Sys.remove kf
    end;
    if usable () then (Some pch, [], Option.fold ~none:"" ~some:Syntax.Parse.read_file signature)
    else
      let made_by = if signature = None then "" else Printf.sprintf "pch made %.6f %d" (Unix.gettimeofday ()) (Unix.getpid ()) in
      let steps = Toolchain.pch_steps t ~include_dir:(Filename.concat runtime "include")
          ~extra_includes:[]
          ~defines:("SNAKEHEAD_NO_MODULES" :: defines) src pch in
      (match steps with
       | step :: _ ->
         (Some pch, [ Jobs.job ~label:"compile (runtime) snakehead-pch.hpp" ~provides:[ pch_name ]
                        ~on_success:(fun () ->
                            Toolchain.write_file_atomic headers (headers_text t (pch ^ ".d"));
                            Option.iter (fun f -> Toolchain.write_file_atomic f made_by) signature;
                            Toolchain.write_file_atomic kf stamp; publish ()) step ], made_by)
       | [] -> (None, [], ""))
  | Toolchain.Gcc _ | Toolchain.Emscripten _ -> (None, [], "")

(* snakehead stubgen: each NAME.stubgen.py's stub, generated with clang (module interfaces
   importing `snakehead` read the runtime module built for that clang), with the project's
   include directories ([include_dirs]: the headers its C++ is compiled with). *)
let stubgen (t : Toolchain.t) ?runtime ?(include_dirs = []) ~build_dir ~check (specs : Semantic.Project.stubspec list) =
  let clang = match t.kind with Toolchain.Clang c -> c | Toolchain.Gcc _ | Toolchain.Msvc _ | Toolchain.Emscripten _ -> failwith "stubgen needs clang (--cc clang)" in
  let runtime = find_runtime ?runtime () in
  let dir = Filename.concat build_dir (Toolchain.dir_name t) in
  Toolchain.mkdir_p dir;
  (* the lock is held to the end: clang reads the runtime's module (snakehead.pcm) below, which a
     build with the other profile's flags may be writing again *)
  Toolchain.with_lock dir @@ fun () ->
  (let _, _, jobs, publish = runtime_jobs t ~runtime ~dir in Jobs.run ~explain:false jobs; publish ());
  let extra = [ "-fprebuilt-module-path=" ^ dir; "-I" ^ Filename.concat runtime "include" ]
              @ List.map (fun d -> "-I" ^ d) include_dirs in
  (* line endings are not compared: a checkout may turn the stub's LF into CRLF *)
  let lf s = String.concat "" (String.split_on_char (Char.chr 13) s) in
  let one ~check file text stale =
    let old = if Sys.file_exists file then Some (lf (Syntax.Parse.read_file file)) else None in
    if check then begin
      if old <> Some text then (prerr_endline (file ^ ": out of date (run snakehead stubgen)"); stale + 1) else stale
    end else begin
      if old <> Some text then Toolchain.write_file file text;
      print_endline file;
      stale
    end in
  List.fold_left (fun stale (spec : Semantic.Project.stubspec) ->
      let text, trace = Stubgen.generate spec ~clang ~extra_args:extra in
      let stale = one ~check spec.output text stale in
      match (spec.trace_output, trace) with
      | Some f, Some t -> one ~check f t stale
      | _ -> stale) 0 specs

(* A stub older than the C++ it was generated from. *)
let stale_stubs (project : Semantic.Project.t) =
  List.filter (fun (sp : Semantic.Project.stubspec) ->
      let src = match (sp.header, sp.module_interface) with Some h, _ -> h | _, Some m -> m | _ -> sp.spfile in
      let mtime f = (Unix.stat f).Unix.st_mtime in
      List.exists (fun out -> (not (Sys.file_exists out)) || mtime src > mtime out || mtime sp.spfile > mtime out)
        (sp.output :: Option.to_list sp.trace_output)) project.stubs

(* -- the build cache (specification 7.6) ------------------------------------------- *)

(* A file's digest, kept for the build: the headers many units read (the runtime's, the
   collector's, Class's) are read once, not once per unit, in the "what is up to date" check
   that is most of the plan at 400 modules (B6). A build reads its inputs and its headers
   and does not change them, so one value for the build is exact; [reset_file_digests] runs at
   its start. *)
let file_digest_cache : (string, string) Hashtbl.t = Hashtbl.create 256

let reset_file_digests () = Hashtbl.reset file_digest_cache

let file_digest f =
  match Hashtbl.find_opt file_digest_cache f with
  | Some d -> d
  | None ->
    if Sys.file_exists f && not (Sys.is_directory f) then begin
      let d = Digest.to_hex (Digest.file f) in
      Hashtbl.replace file_digest_cache f d;
      d
    end
    else "-"   (* (not kept: the build writes the precompiled header's source again where the shared cache is gone) *)

(* A directory's entries, and the contents of the C++ files in it that a source may include. *)
let dir_digest d =
  if not (Sys.file_exists d && Sys.is_directory d) then "-"
  else
    let names = List.sort compare (Array.to_list (Sys.readdir d)) in
    let cxx n = List.exists (fun e -> Filename.check_suffix n e) [ ".h"; ".hpp"; ".hh"; ".inl"; ".cppm"; ".ixx"; ".cpp" ] in
    Summary.digest (String.concat "\n" (List.map (fun n -> if cxx n then n ^ " " ^ file_digest (Filename.concat d n) else n) names))

(* An object is rebuilt when its key differs from the one it was built with (kept beside it
   in <object>.key). The key is removed before the compile and written (whole, renamed into
   place) only after the compiler succeeded, so an object without its key is never taken as
   built: a build stopped between the two compiles it again. *)
let up_to_date obj key =
  let kf = obj ^ ".key" in
  Sys.file_exists obj && Sys.file_exists kf && Syntax.Parse.read_file kf = key

let unmark obj = let kf = obj ^ ".key" in if Sys.file_exists kf then Sys.remove kf

let mark_built obj key = Toolchain.write_file_atomic (obj ^ ".key") key

(* A module interface's BMI is found by the module's name, and an object by the program's or the
   module's: two programs of one directory, each with a module of the same name, write one BMI and
   may have an object each. So <module>.bmi.key says whose BMI is there: the object and its key.
   It is removed before the BMI is written, and written once the object is there. *)
let bmi_key_file ~dir src = Filename.concat dir (Filename.remove_extension (Filename.basename src) ^ ".bmi.key")
let bmi_stamp obj key = Filename.basename obj ^ "\n" ^ key
let bmi_is_of ~dir src obj key =
  let kf = bmi_key_file ~dir src in
  Sys.file_exists kf && Syntax.Parse.read_file kf = bmi_stamp obj key

(* The headers a unit read (the compiler's dependency file, beside the object), kept as
   "DIGEST PATH" lines in <object>.deps: an object is also rebuilt when one of them changed
   (a header in a subdirectory of an include directory is in no directory listing). *)
let deps_file obj = obj ^ ".deps"

(* [obj]'s directory is the build directory: what it holds (the modules' BMIs, the generated
   headers of the header form) is keyed by deps_of, not here. *)
let write_deps ?(apart = []) t obj =
  let norm p =
    let p = if Filename.is_relative p then Filename.concat (Sys.getcwd ()) p else p in
    String.lowercase_ascii (String.map (fun c -> if c = Char.chr 92 then '/' else c) p) in
  (* the directory as given and by its real path: cl prints long names where the build was given
     a short one (C:\Users\RUNNER~1\...) *)
  let given = Filename.dirname obj in
  let real = try Unix.realpath given with Unix.Unix_error _ -> given in
  let build_dirs = List.map (fun d -> norm d ^ "/") (given :: real :: apart) in
  let files = List.sort_uniq compare
      (List.filter (fun f -> let f = norm f in not (List.exists (fun d -> String.starts_with ~prefix:d f) build_dirs))
         (Toolchain.read_deps t (obj ^ ".d"))) in
  Toolchain.write_file (deps_file obj) (String.concat "\n" (List.map (fun f -> file_digest f ^ " " ^ f) files))

let dep_files obj =
  if not (Sys.file_exists (deps_file obj)) then []
  else
    List.filter_map (fun l ->
        if String.length l > 33 then Some (String.sub l 33 (String.length l - 33), String.sub l 0 32) else None)
      (String.split_on_char '\n' (Syntax.Parse.read_file (deps_file obj)))

let deps_current obj = Sys.file_exists (deps_file obj) && List.for_all (fun (f, d) -> file_digest f = d) (dep_files obj)

(* What a build of the program read: its modules' files, the project's files and the
   listings of the directories modules are found in (a new file there may shadow one), with
   the build's options (each on a line). A build whose inputs are all as the last one recorded
   them skips the front end too. *)
let inputs_text ~files ~dirs ~opts =
  String.concat "\n"
    (List.map (fun o -> "opt " ^ o) opts
     @ List.map (fun f -> "file " ^ f ^ " " ^ file_digest f) files
     @ List.map (fun d -> "dir " ^ d ^ " " ^ dir_digest d) dirs)
  ^ "\n"

let previous_inputs path =
  if not (Sys.file_exists path) then None
  else
    let text = Syntax.Parse.read_file path in
    let lines = String.split_on_char '\n' text in
    let field k l =
      if String.starts_with ~prefix:(k ^ " ") l then Some (String.sub l (String.length k + 1) (String.length l - String.length k - 1))
      else None in
    (* "file PATH DIGEST": the path is everything before the last space *)
    let path_of l = match String.rindex_opt l ' ' with Some k -> String.sub l 0 k | None -> l in
    Some (List.map path_of (List.filter_map (field "file") lines), List.map path_of (List.filter_map (field "dir") lines),
          List.filter_map (field "opt") lines, text)

(* THIRD-PARTY-NOTICES.txt beside the program: the runtime's (runtime/THIRD-PARTY-NOTICES.txt:
   the notices of the runtime and the standard modules, which every
   program contains), then those of the C libraries whose code is in the program ([natives]: Native),
   then each of the project's notices in [host] files, a host's own.
   The same text as snakehead.third_party_notices() in the program when each host adds its file
   with add_third_party_notices. Written on every build, so that it is never missing. *)
let notices_text ~runtime ~natives ~(project : Semantic.Project.t) =
  (* a file's text with \n line ends, ending in one *)
  let file f =
    let t = String.concat "" (String.split_on_char '\r' (Syntax.Parse.read_file f)) in
    if t = "" || t.[String.length t - 1] = '\n' then t else t ^ "\n" in
  let base = Filename.concat runtime "THIRD-PARTY-NOTICES.txt" in
  let first =
    if Sys.file_exists base then file base
    else begin
      (* a runtime tree without its notices (one copied by hand): the program still builds, but
         the file beside it lacks the notices the runtime's code needs *)
      prerr_endline (Printf.sprintf "%s: warning: no THIRD-PARTY-NOTICES.txt: the program's notices file lacks the runtime's notices" runtime);
      ""
    end in
  let first = List.fold_left (fun acc l -> acc ^ "\n" ^ Native.notice ~runtime l) first natives in
  List.fold_left (fun acc f -> acc ^ "\n" ^ file f) first project.notices

let write_notices ~runtime ~natives ~project dir =
  write_if_changed (Filename.concat dir "THIRD-PARTY-NOTICES.txt") (notices_text ~runtime ~natives ~project)

(* snakehead.ffi's library files on desktop ([ffi.libraries] of snakehead.toml entries that are
   files, of the generated modules the program imports), copied next to the executable, where the
   program opens them by their absolute path (the library is a build input). Copied when
   changed; two files of one name would be one file there. A WebAssembly build links them. *)
let copy_ffi_libraries dir =
  let files = if !Semantic.Ffi.web then [] else Semantic.Ffi.files () in
  List.iter (fun f ->
      if not (Sys.file_exists f) then
        failwith (Printf.sprintf "snakehead.ffi: the library %s ([ffi.libraries] of snakehead.toml) does not exist" f);
      match List.find_opt (fun g -> g <> f && Filename.basename g = Filename.basename f) files with
      | Some g -> failwith (Printf.sprintf "snakehead.ffi: the libraries %s and %s would both be %s next to the executable" f g (Filename.basename f))
      | None ->
        let data = In_channel.with_open_bin f In_channel.input_all in
        let dest = Filename.concat dir (Filename.basename f) in
        let same = Sys.file_exists dest && In_channel.with_open_bin dest In_channel.input_all = data in
        if not same then Out_channel.with_open_bin dest (fun oc -> Out_channel.output_string oc data)) files

(* The project's data files (data in [application]) laid in [dir], each with its path from the project
   file's directory, and the directories of the modules that ask for their __file__, which a path such as
   `dirname(__file__) + "/../images"` goes through. Copied when changed. *)
let lay_data ~(project : Semantic.Project.t) dir =
  let data = match project.application with Some a -> a.data | None -> [] in
  if data <> [] then begin
    let from = Filename.dirname (Option.get project.pfile) in
    let rec lay name =
      let src = Filename.concat from name and dst = Filename.concat dir name in
      if Sys.is_directory src then begin
        Toolchain.mkdir_p dst;
        Array.iter (fun f -> lay (Filename.concat name f)) (Sys.readdir src)
      end
      else begin
        Toolchain.mkdir_p (Filename.dirname dst);
        let text = In_channel.with_open_bin src In_channel.input_all in
        let same = Sys.file_exists dst && In_channel.with_open_bin dst In_channel.input_all = text in
        if not same then Out_channel.with_open_bin dst (fun oc -> output_string oc text)
      end in
    List.iter lay data;
    List.iter (fun n -> Toolchain.mkdir_p (Filename.dirname (Filename.concat dir n))) !Syntax.Place.named
  end

(* Build FILE into DIR/<toolchain>/<program>.exe, with the source map beside it:
   the runtime module, the host's module interfaces, the program's modules (each interface
   after the ones it imports, each implementation unit after its interface), the other host
   sources, then main. Only what changed is compiled again: an object is keyed by its unit's
   text and the interface units (or headers) of the modules it imports, directly or not
   (deps_of); with [explain], each compile and the link are printed. [shipping]: the shipping
   kind of a build under a host (SPEC.md 4.6), whose program carries no interrupt checks:
   every unit compiled for the program (its modules, the host's sources and main) is compiled
   with SNAKEHEAD_NO_INTERRUPT_CHECKS (snakehead/check.hpp's macros then compile the safe points
   away), a define like the project's, so it keys their objects; it builds in its own directory
   (<toolchain>-<profile>-shipping); the generated C++, the analyses and the runtime are those of
   every other kind. [loadable]: FILE is what Cli.Vm_cmd.build_module makes of the module of that name, and the result is
   its shared library, for a program that loads it (Loadable). *)
let rec build (t : Toolchain.t) ?loadable ?(project = Semantic.Project.empty) ?runtime ?(explain = false) ?(modules = false) ?(shipping = false) ?(libs = Native.Auto) ?jobs ~build_dir file =
  try build_form t ?loadable ~project ?runtime ~explain ~modules ~shipping ~libs ?jobs ~build_dir file
  with Runtime_header_host why when modules ->
    (* the module form imports the runtime as the module snakehead, whose entities such a header
       would declare again outside it: the program is built in the header form, as --cc gcc's is *)
    Syntax.Diag.notice ("note: " ^ why ^ ": the module form imports the runtime as a module, so the program is built in the header form");
    build t ?loadable ~project ?runtime ~explain ~modules:false ~shipping ~libs ?jobs ~build_dir file

and build_form (t : Toolchain.t) ?loadable ?(project = Semantic.Project.empty) ?runtime ?(explain = false) ?(modules = false) ?(shipping = false) ~libs ?jobs ~build_dir file =
  if !Syntax.Timing.enabled then Syntax.Timing.reset ();
  reset_file_digests ();
  if shipping && project.main = None && project.runner = None then
    failwith "interrupt-checks = false in [build] is of a program under a host (main or runner in [host] of snakehead.toml): a stand-alone program keeps its interrupt checks (SPEC.md 4.6)";
  (match t.kind with
   | Toolchain.Gcc _ when project.fma -> failwith "fma = true in [build]: GCC has no such switch for the program's own modules alone: compile with clang or MSVC"
   | _ -> ());
  let project = if shipping then { project with defines = project.defines @ [ "SNAKEHEAD_NO_INTERRUPT_CHECKS" ] } else project in
  (* GCC builds the header form only: --cc gcc chooses it *)
  let modules = modules && Toolchain.modules_supported t in
  (match stale_stubs project with
   | [] -> ()
   | sps ->
     (* file times say only "maybe" (a fresh checkout sets them arbitrarily); snakehead stubgen --check is exact *)
     List.iter (fun (sp : Semantic.Project.stubspec) ->
         Syntax.Diag.notice ("note: " ^ sp.output ^ " may be older than what it describes (snakehead stubgen --check)")) sps);
  let runtime = find_runtime ?runtime () in
  (* the runtime's newest file: a key of every object, and the runtime's own; it walks three
     trees, so one build reads it once *)
  let runtime_time = runtime_mtime runtime in
  (* a shipping build has a directory of its own, so that switching throws neither cache away *)
  let dir = Filename.concat build_dir (Toolchain.dir_name t ^ if shipping then "-shipping" else "") in
  (* (each module has its own: what is made for all has the same names in each) *)
  let dir = match loadable with Some name -> Filename.concat (dir ^ "-modules") name | None -> dir in
  (* snakehead.ffi: a WebAssembly build links the C functions, a desktop build may look them up *)
  Semantic.Ffi.web := (match t.kind with Toolchain.Emscripten _ -> true | Toolchain.Clang _ | Toolchain.Gcc _ | Toolchain.Msvc _ -> false);
  Toolchain.mkdir_p dir;
  Toolchain.with_lock dir @@ fun () ->
  Fun.protect ~finally:runtime_made @@ fun () ->
  let _, _, _, _, prog_name, _ = Semantic.Front.root_of file in
  let exe = Filename.concat dir (match loadable with Some name -> Loadable.file_name name | None -> prog_name ^ Toolchain.exe_ext t) in
  let inputs_file = Filename.concat dir (prog_name ^ ".inputs") in
  (* the C libraries whose code is in the program, one a line, for its notices *)
  let natives_file = Filename.concat dir (prog_name ^ ".natives") in
  (* --timings: the previous report goes first, so a build that fails leaves none *)
  if !Syntax.Timing.enabled then (try Sys.remove (Filename.concat dir (prog_name ^ ".timings.json")) with Sys_error _ -> ());
  let compiler = match t.kind with Toolchain.Clang c | Toolchain.Gcc c -> c | Toolchain.Emscripten e -> e | Toolchain.Msvc { cl; _ } -> cl in
  (* what every object is keyed by: the compiler, the profile and the linker (their flags, and
     whether an object is LLVM bitcode for ThinLTO), the form and the project's options *)
  Toolchain.vm_flags := [];   (* (known once the program is loaded) *)
  if loadable <> None || project.load_native = Some true then Loadable.check t ~modules;
  let object_opts = [ "toolchain " ^ t.name ^ " " ^ compiler; "debug " ^ string_of_bool t.debug; "checks " ^ string_of_bool t.checks; "int " ^ (if !Syntax.Int_mode.bigint then "big" else string_of_int !Syntax.Int_mode.bits); "racy " ^ string_of_bool !Syntax.Threads.racy;
               "hash_seed " ^ (match !Toolchain.hash_seed with Some n -> string_of_int n | None -> "none");
               "profile " ^ Toolchain.profile_name t.profile ^ " lto " ^ string_of_bool (Toolchain.lto t)
               ^ " lld " ^ Option.value t.lld ~default:"-" ^ " " ^ String.concat " " (Toolchain.opt_flags t @ Toolchain.cpu_key t);
               "flags " ^ String.concat " " (Toolchain.extra_clang_flags ());
               "modules " ^ string_of_bool modules;
               "loadable " ^ (if loadable = None then "no" else String.concat " " Loadable.flags);
               "include_dirs " ^ String.concat " " project.include_dirs;
               "defines " ^ String.concat " " project.defines ] in
  (* function values by their C++ type, a copy of code for each: where the C++ compiler optimises for speed *)
  let by_type = match Sys.getenv_opt "SNAKEHEAD_BY_TYPE" with
    | Some "0" -> false | Some "1" -> true
    | _ -> t.profile <> Toolchain.Dev && (match t.kind with Emscripten _ -> false | Clang _ | Gcc _ | Msvc _ -> true) in
  (* the whole build's: these, and what only the link and the generated C++ depend on *)
  let opts = object_opts @
             [ (* (a setting of --config is in no file that is looked at) *)
               "config " ^ String.concat " " (List.map fst !Semantic.Project.config);
               "load_native " ^ (match project.load_native with None -> "-" | Some b -> string_of_bool b);
               "host_threads " ^ string_of_bool !Semantic.Relations.host_threads;
               "host_keeps " ^ string_of_bool (Semantic.Project.host_keeps project);
               "host_enters " ^ string_of_bool (Semantic.Project.enters project);
               "libs " ^ Native.mode_name libs;
               "libraries " ^ String.concat " " project.libraries;
               "link " ^ Toolchain.link_flags_key t ~libraries:project.libraries ~undefined:[];
               "dialects " ^ Semantic.Project.dialects_key project.dialects;
               "snakeheadpath " ^ Option.value (Sys.getenv_opt "SNAKEHEADPATH") ~default:"";
               "assert_ranges " ^ string_of_bool !Syntax.Int_mode.assert_ranges;
               "eager_free " ^ string_of_bool !Syntax.Int_mode.eager_free;
               "warnings " ^ String.concat " " (List.map (fun (k : Syntax.Diag.kind) -> Syntax.Diag.(mode_name (mode_of k.tag))) Syntax.Diag.kinds);
               "record " ^ Option.value !Semantic.Infer.record_file ~default:"";
               "stdlib " ^ String.concat " " (Semantic.Stdmods.search_dirs ());
               "shadow_stack " ^ Option.value (Sys.getenv_opt "SNAKEHEAD_SHADOW_STACK") ~default:"";
               "by_type " ^ string_of_bool by_type;
               "value_classes " ^ Option.value (Semantic.Value_classes.setting ()) ~default:"";
               "snakehead " ^ Lazy.force Cache.compiler;
               (* which runtime, not its newest file alone: another checkout's may be as new to the second *)
               Printf.sprintf "runtime %s newest %.6f" (norm_path runtime) runtime_time;
               (* (what __file__ is: Syntax.Place) *)
               "place " ^ (if !Syntax.Place.moved then "moved" else Sys.getcwd ());
               "source " ^ file;
               (* (what a runner of tests is, which is in no file, and the private names that it keeps: Tests) *)
               "tests " ^ (match !Semantic.Context.test_names with
                   | None -> ""
                   | Some names -> String.concat " " (Digest.to_hex (Digest.string (Option.fold ~none:"" ~some:fst (!Semantic.Front.given file))) :: List.sort_uniq compare names));
               "library " ^ (if t.profile = Toolchain.Dev && may_share ~modules project then Lazy.force Library_files.key else "its own");
               Opt.key () ] in
  let opts = List.map (fun o -> String.concat "\\n" (String.split_on_char '\n' o)) opts in   (* (link_flags_key's has several) *)
  let keyed = Sys.getenv_opt "SNAKEHEAD_GENERATED_KEY" <> None in   (* (below, before the compiles) *)
  let unchanged = Syntax.Timing.phase "inputs" (fun () ->
      match previous_inputs inputs_file with
      | Some (files, dirs, old_opts, text) -> not keyed && old_opts = opts && Sys.file_exists exe && inputs_text ~files ~dirs ~opts = text
      | None -> false) in
  let functions = ref [] in
  let facts = ref [] in
  (* the modules that ask for their __file__, for lay_data when the front end does not run *)
  let places_file = Filename.concat dir (prog_name ^ ".places") in
  if unchanged then
    Syntax.Place.named := (if Sys.file_exists places_file then List.filter (( <> ) "") (String.split_on_char '\n' (Syntax.Parse.read_file places_file)) else []);
  let exe = if unchanged then exe
  else begin
    if Sys.file_exists inputs_file then Sys.remove inputs_file;
    (* a dev build splits them in every toolchain, generic classes' too: MSVC's /Od /Ob1 inlines
       a member defined in its class and writes no inline-frame record for it, so an error in it
       was reported at the line of its call (COMPILER.md "Build profiles") *)
    let share = t.profile = Toolchain.Dev && loadable = None && may_share ~modules project in
    (* (objects that one thread alone has are of the whole program, the library's code too) *)
    Syntax.Threads.whole := not (Semantic.Project.has_host project || share);
    Syntax.Threads.host_keeps := Semantic.Project.host_keeps project;
    Syntax.Threads.host_enters := Semantic.Project.enters project;
    Semantic.Value_classes.enabled := true;
    Lowering.By_type.enabled := by_type;
    Semantic.Escape.through_closures := by_type;
    let g = Fun.protect ~finally:(fun () -> Syntax.Threads.whole := false; Semantic.Value_classes.enabled := false; Lowering.By_type.enabled := false; Semantic.Escape.through_closures := false) @@ fun () -> (if share then generate_shared ~explain ~file else fun make -> make ()) @@ fun () -> generate ~loadable:(loadable <> None) ~project ~modules ~header_hosts:(Toolchain.runtime_global t) ~split_members:(Toolchain.methods_apart t) file in
    if explain then List.iter print_endline (Semantic.Value_classes.lines ());
    let loads = !Semantic.Front.loads && loadable = None in
    if loads || loadable <> None then check_loads t ~modules;
    if project.load_native = Some true && loadable = None && not loads then
      failwith "native = true in [load] of snakehead.toml is of a program that loads modules (importlib.import_module)";
    if loadable = None then Option.iter (write_if_changed (Filename.concat dir (prog_name ^ ".exports"))) (Given_out.text ());
    let vm_flags = if !vm_library <> None then Std_library.flags @ [ "-I" ^ Filename.concat runtime "vm" ] else vm_flags in
    Toolchain.vm_flags := (if loads || loadable <> None then vm_flags else []);
    (* what the program and a compiled module that it loads must have the same of (of the flags without those that the module has beside) *)
    (* (the runner of the program's tests loads its own files alone) *)
    let loads_native = loads && (match project.load_native with
        | Some b -> b
        | None -> !Semantic.Context.test_names = None && Loadable.supported t ~modules) in
    let native_key = if loadable <> None || loads_native then Loadable.key t ~checks:t.checks ~runtime else "" in
    let g = match loadable with
      | None -> g
      | Some name ->
        Toolchain.vm_flags := vm_flags @ Loadable.flags;
        { g with register_cpp = None; main_cpp = Some (match !vm_library with Some unit -> unit g.root_name | None -> Loadable.entry ~name ~key:native_key ~root:g.root_name ~sources:(Hashtbl.fold (fun _ (_, file, path) all ->
            if Semantic.Front.in_loaded path then (file, Syntax.Parse.read_file path) :: all else all) Semantic.Log_calls.places [])) } in
    if !Syntax.Threads.on then begin
      (match t.kind with
       | Toolchain.Emscripten _ ->
         failwith "import of threading: a WebAssembly build has no threads (its main thread cannot wait: SPEC.md 5.3)"
       | _ -> ());
      if List.mem "-DSNAKEHEAD_GC_MINI" (Toolchain.extra_clang_flags ()) then
        failwith "import of threading: the mini collector (gc = \"mini\") has one heap and no threads"
    end;
    Toolchain.write_file places_file (String.concat "\n" !Syntax.Place.named);
    let module_files, main_cpp, register_cpp, _, _ = Syntax.Timing.phase "write" (fun () -> write_generated ~summaries:true ~prune:true dir g) in
    (* the keys and what is up to date: --timings's "plan" *)
    let plan_start = Syntax.Timing.now () in
    (* the C libraries of the standard modules the program imports (Native) *)
    let natives = List.map (Native.find t ~runtime ~mode:libs ~cache:(cache_root ()) ~dir) (Native.needed ()) in
    write_if_changed natives_file (String.concat "" (List.filter_map (fun (n : Native.found) -> if n.inside then Some (n.lib.name ^ "\n") else None) natives));
    (* the header form (the default): the runtime's headers precompiled, once per build *)
    let runtime_parts () =
      let pch, pch_jobs, pch_made =
        if modules then (None, [], "")
        else runtime_pch ~runtime_time t ~runtime ~defines:project.defines ~dir in
      (* (not on Windows, where some of the runtime's sources read windows.h before its headers; nor with defines of the
         project's, which the runtime is not compiled with) *)
      let runtime_objs, runtime_stamps, runtime_jobs, publish_runtime =
        if loadable <> None then ([ "runtime" ], [ native_key ], [], fun () -> ()) else   (* (the program's, by its key) *)
        runtime_jobs ~modules ?vm:(if loads then Some (vm_options @ standard_image () @ (if !Syntax.Int_mode.bigint then jit_flags t ~runtime ~dir else [])) else None) ~runtime_time ?pch:(if Sys.win32 || project.defines <> [] then None else pch) t ~runtime ~dir in
      ((pch, pch_jobs, pch_made), (runtime_objs, runtime_stamps, runtime_jobs, publish_runtime)) in
    let (pch, pch_jobs, pch_made), (runtime_objs, runtime_stamps, runtime_jobs, publish_runtime) =
      match runtime_parts () with
      | ((_, [], _), (_, _, [], _)) as there -> there
      | mine when modules || cache_root () = None || own_profile t -> mine
      | _ ->
        (* (of several builds that miss it at once the first makes it, with all processors, and the others take that) *)
        wait_for_runtime t ~runtime ~newest:runtime_time;
        let parts = runtime_parts () in
        (match parts with ((_, [], _), (_, _, [], _)) -> runtime_made () | _ -> ());
        parts in
    (* (the runtime's stamps say when it was built: not a program's own) *)
    let runtime_stamps = if keyed then List.map (fun _ -> "") runtime_stamps else runtime_stamps and pch_made = if keyed then "" else pch_made in
    let include_dir = Filename.concat runtime "include" in
    let host_includes = List.sort_uniq compare (g.header_dirs @ List.map Filename.dirname project.sources
                                                 @ List.filter_map (fun (sp : Semantic.Project.stubspec) ->
                                                     Option.map Filename.dirname sp.trace_output) project.stubs) in
    (* the project's include directories are not listed here: the headers a unit read are tracked
       one by one (<object>.deps) *)
    let extra_includes = host_includes @ List.filter (fun d -> not (List.mem d host_includes)) project.include_dirs in
    (* the header form: the generated headers too (keyed by deps_of, not as host C++) *)
    let extra_includes = if modules then extra_includes else dir :: extra_includes in
    let o name = Filename.concat dir (name ^ Toolchain.obj_ext t) in
    let obj_of src = o (g.program ^ "_" ^ Filename.remove_extension (Filename.basename src)) in
    let compiled = ref false in
    let all_objs = ref [] in
    let given = ref [] in   (* (each object with its key and what is its alone of the compiler's options: SNAKEHEAD_GENERATED_KEY) *)
    (* the compiles, as jobs (Jobs: run in parallel, printed in this order); a module interface's
       BMI is provided as [bmi_name], which the units importing it wait for *)
    let jobs_rev = ref [] in
    (* [shared]: the object's directory in the shared cache (std_cache_root), which holds [src]'s
       C++ and the headers it includes: taken from there, or put there *)
    let compile ~key ?(interface = false) ?(generated = true) ?(engine = false) ?cflags ?bmi_name ?pch ?shared ~waits src obj =
      all_objs := obj :: !all_objs;
      given := (obj, String.concat " " (string_of_bool engine :: Option.value cflags ~default:[]) ^ "\n" ^ key) :: !given;
      let has_bmi = interface && modules in
      if not (up_to_date obj key && deps_current obj && bmi_present t ~dir ~interface ~modules src
              && (not has_bmi || bmi_is_of ~dir src obj key)) then begin
        unmark obj;
        if has_bmi then (let kf = bmi_key_file ~dir src in if Sys.file_exists kf then Sys.remove kf);
        compiled := true;
        let kept = Option.map (fun d -> Filename.concat d (Filename.basename obj)) shared in
        let taken = match kept with
          | Some k when Sys.file_exists (k ^ ".key") && deps_current k ->
            (try
               copy_file_atomic k obj; copy_file_atomic (deps_file k) (deps_file obj);
               mark_used (Filename.dirname k);
               Sys.file_exists obj && Sys.file_exists (deps_file obj)
             with Sys_error _ -> false)
          | _ -> false in
        if taken then mark_built obj key
        else begin
        let src = match shared with Some d -> Filename.concat d (Filename.basename src) | None -> src in
        let extra_includes = match shared with Some d -> d :: List.filter (fun i -> i <> dir) extra_includes | None -> extra_includes in
        let publish () = match kept, shared with
          | Some k, Some d ->
            copy_file_atomic obj k; copy_file_atomic (deps_file obj) (deps_file k);
            (try Toolchain.write_file_atomic (k ^ ".key") "" with Sys_error _ -> ());
            prune_cache (Filename.dirname d)
          | _ -> () in
        let steps = Toolchain.compile_steps t ~include_dir ~extra_includes ~defines:project.defines ~deps:(obj ^ ".d") ~bmi:dir ?pch ?cflags ~interface ~modules ~generated ~engine src obj in
        let waits = if modules then waits else (if Option.is_some pch then [ pch_name ] else []) in
        jobs_rev := List.rev_append (unit_jobs ~label:("compile " ^ Filename.basename src) ?bmi_name:(if modules then bmi_name else None)
                                       ~waits ~on_success:(fun () ->
                                           write_deps ~apart:(Option.to_list shared) t obj; mark_built obj key; publish ();
                                           if has_bmi then Toolchain.write_file_atomic (bmi_key_file ~dir src) (bmi_stamp obj key)) steps) !jobs_rev
        end
      end;
      obj in
    (* what every object depends on: the toolchain and its profile, the build's form, the runtime and the host's
       C++ (its sources, the headers beside them and the hand-written main) *)
    (* (the program's own objects are this compiler's too: the runtime's stamps do not say it) *)
    let env_key = String.concat "\n" (object_opts @ (if keyed then [] else [ "snakehead " ^ Lazy.force Cache.compiler ]) @ (if pch_made = "" then [] else [ pch_made ]) @ List.map2 (fun r s -> r ^ " " ^ s) runtime_objs runtime_stamps) in
    let traces = List.filter_map (fun (sp : Semantic.Project.stubspec) -> sp.trace_output) project.stubs in
    (* two units must not write one object: the linker would drop one (the header form rejects
       the file-name collision of a <program>_main module; the module form names the files apart
       but not the objects) *)
    let objects = ref [] in
    let note obj what =
      match List.assoc_opt obj !objects with
      | Some other -> failwith (Printf.sprintf "two units would write the same object file %s: %s and %s" obj other what)
      | None -> objects := (obj, what) :: !objects in
    List.iter (fun (name, file) ->
        if modules then
          if Filename.check_suffix file ".cppm" then note (o name) ("the interface of module " ^ name)
          else note (o (name ^ "-impl")) ("the implementation of module " ^ name)
        else if Filename.check_suffix file ".cpp" then note (o name) ("module " ^ name)) module_files;
    (match main_cpp, project.main with
     | Some _, _ -> note (o (g.program ^ "_main")) "the entry point"
     | None, Some m -> note (obj_of m) ("the main " ^ m)
     | None, None -> ());
    if register_cpp <> None then note (o (g.program ^ "_register")) "the record for a host";
    List.iter (fun src -> note (obj_of src) ("the host source " ^ src)) (project.sources @ traces);
    let host_key = Summary.digest (String.concat "\n"
        (List.map file_digest (project.sources @ traces @ Option.to_list project.main) @ List.map dir_digest host_includes)) in
    (* (SNAKEHEAD_GENERATED_KEY: the same whatever the build directory is called) *)
    let plain text = if keyed then Str.global_replace (Str.regexp_string dir) "<dir>" text else text in
    let key parts = Summary.digest (plain (String.concat "\n" (env_key :: host_key :: parts))) in
    (* The modules each unit depends on (what it imports, directly or not) and each interface
       unit's digest, computed once per build: both are pure functions of the generated units.
       Recomputing a unit's whole closure for every unit and every interface digest for every
       (unit, imported unit) pair made the plan O(N^2) at 400 modules, its largest part after
       the runtime's time (B6). The units' import graph is acyclic (import cycles are
       merged into one unit), so a memo is safe; [visiting] guards a cycle anyway. *)
    let closure_cache : (string, string list) Hashtbl.t = Hashtbl.create 64 in
    let visiting : (string, unit) Hashtbl.t = Hashtbl.create 8 in
    let rec closure n =
      match Hashtbl.find_opt closure_cache n with
      | Some l -> l
      | None ->
        Hashtbl.replace visiting n ();
        let acc = List.concat_map (fun d ->
            (* a back edge (no unit's import graph has one: cycles are merged into one unit)
               keeps [d] itself, as the unmemoized walk did: a superset of the deps, never a
               stale object *)
            if Hashtbl.mem visiting d then [ d ] else d :: closure d)
            (Option.value (List.assoc_opt n g.imports) ~default:[]) in
        Hashtbl.remove visiting n;
        let acc = List.sort_uniq compare acc in
        Hashtbl.replace closure_cache n acc;
        acc in
    (* The BMIs an interface unit's BMI needs: its interface's imports (generate's
       interface_imports: the program's modules its declarations name) and theirs, directly or
       not. An interface whose bodies alone use another module does not wait for its BMI, so a
       chain's interfaces compile in parallel. *)
    let interface_closure_cache : (string, string list) Hashtbl.t = Hashtbl.create 64 in
    let rec interface_closure n =
      match Hashtbl.find_opt interface_closure_cache n with
      | Some l -> l
      | None ->
        Hashtbl.replace visiting n ();
        let direct = Option.value (List.assoc_opt n g.interface_imports) ~default:[] in
        let acc = List.concat_map (fun d ->
            if Hashtbl.mem visiting d then [ d ] else d :: interface_closure d) direct in
        Hashtbl.remove visiting n;
        let acc = List.sort_uniq compare acc in
        Hashtbl.replace interface_closure_cache n acc;
        acc in
    (* what an object reads of the modules it imports: their interface units, or in the header
       form their headers (comments blanked, Summary.interface_digest). An object is a function
       of its own text and of what it reads; a fact of the whole program that changes an
       importer's code changes its text, every build generating every module's C++ again, so the
       summaries' facts are not part of the key *)
    let interface_of d =
      if modules then List.assoc d g.cppms else (let _, h, _ = List.find (fun (n, _, _) -> n = d) g.headers in h) in
    let interface_digest_cache : (string, string) Hashtbl.t = Hashtbl.create 64 in
    let interface_digest_of d =
      match Hashtbl.find_opt interface_digest_cache d with
      | Some x -> x
      | None -> let x = Summary.interface_digest (interface_of d) in Hashtbl.replace interface_digest_cache d x; x in
    let deps_of names = List.map (fun d -> d ^ " " ^ interface_digest_of d) (List.sort_uniq compare names) in
    (* the trace functions stubgen generated for host classes (SPEC.md 5.2 B3): module
       implementation units or ordinary sources, after the interfaces *)
    let interfaces, others = List.partition is_module_interface project.sources in
    let others = others @ traces in
    (* the BMIs: the runtime's, each host interface's (after the ones listed before it), each
       module's (after those of its import closure) *)
    let host_bmi src = "bmi (host) " ^ src and module_bmi name = "bmi " ^ name in
    let host_bmis = List.map host_bmi interfaces in
    let host_interfaces = List.mapi (fun i src ->
        compile ~key:(key [ src ]) ~interface:true ~generated:false ~bmi_name:(host_bmi src)
          ~waits:(runtime_bmi :: List.filteri (fun k _ -> k < i) host_bmis) src (obj_of src)) interfaces in
    let all_bmis = runtime_bmi :: host_bmis @ List.map (fun (name, _) -> module_bmi name) g.cppms in
    (* the program's modules, each after the ones it imports: a module's objects are keyed by
       their C++ (the interface unit, the implementation unit; or the header and the source)
       and what they read of the modules they import (deps_of); a module's implementation unit
       reads its own interface too, and waits for its BMI *)
    let scripts =
      if modules then
        List.map (fun (name, file) ->
            let imported = closure name in
            if Filename.check_suffix file ".cppm" then
              (* the interface needs the BMIs of what its declarations name, not of everything
                 the Python module imports (a body-only import is the implementation unit's) *)
              let needed = interface_closure name in
              compile ~key:(key (Summary.digest (List.assoc name g.cppms) :: deps_of needed)) ~interface:true ~bmi_name:(module_bmi name)
                ~waits:((runtime_bmi :: host_bmis) @ List.map module_bmi needed) file (o name)
            else
              (* the implementation unit of its module, or of its import cycle's unit *)
              let owner = Option.value (List.assoc_opt name g.owners) ~default:name in
              let imported = if owner = name then imported else closure owner in
              let engine = Semantic.Stdmods.is_engine name in
              compile ~engine ~key:(key (Summary.digest (List.assoc name g.impls) :: Printf.sprintf "engine %b" engine :: deps_of (owner :: imported)))
                ~waits:((runtime_bmi :: host_bmis) @ List.map module_bmi (owner :: imported)) file (o (name ^ "-impl"))) module_files
      else
        List.filter_map (fun (name, file) ->
            if not (Filename.check_suffix file ".cpp") then None
            else
              let h, c = List.find_map (fun (n, h, c) -> if n = name then Option.map (fun c -> (h, c)) c else None) g.headers |> Option.get in
              (* (clang takes a precompiled header only at the optimisation it was made with) *)
              let engine = Semantic.Stdmods.is_engine name in
              let pch = if engine && t.profile = Toolchain.Dev then None else pch in
              (* a standard module: its object from the shared cache, or compiled there *)
              let shared = match std_cache_root t ~modules with
                | Some root when Semantic.Stdmods.is_std_module name || List.mem name g.shared ->
                  let text d = match List.find_opt (fun (n, _, _) -> n = d) g.headers with Some (_, h, c) -> (d, h, c) | None -> failwith ("internal error: " ^ name ^ " includes " ^ d ^ ", which the program has not") in
                  let hs = List.map text (List.sort_uniq compare (closure name)) in
                  let id = Summary.digest (String.concat "\n"
                      ("std 2" :: object_opts @ runtime_stamps
                       @ [ "commands " ^ commands_digest [ Toolchain.compile_steps t ~include_dir ~extra_includes:[ "<dir>" ] ~defines:project.defines ~deps:"<deps>" ~bmi:"<dir>"
                                                             ~modules ~generated:true ~engine "<source>" "<object>" ] ]
                       @ [ Printf.sprintf "engine %b" engine; Summary.digest h; Summary.digest c ]
                       @ List.map (fun (d, h, _) -> d ^ " " ^ Summary.digest h) hs)) in
                  let d = Filename.concat root (name ^ "-" ^ String.sub id 0 24) in
                  (try
                     Toolchain.mkdir_p d;
                     let put n text = let f = Filename.concat d n in if not (Sys.file_exists f) then Toolchain.write_file_atomic f text in
                     put (Filename.basename file) c;
                     List.iter (fun (n, h, _) -> put (n ^ ".hpp") h) ((name, h, None) :: hs);
                     Some d
                   with Sys_error _ | Unix.Unix_error _ -> None)
                | _ -> None in
              (* (an object that other programs link has no debug information in this build's precompiled header) *)
              let pch = if shared <> None && Toolchain.pch_object t "" <> None then None else pch in
              Some (compile ?shared ~engine ~key:(key (Summary.digest h :: Summary.digest c :: Printf.sprintf "engine %b" engine :: deps_of (closure name))) ?pch ~waits:[] file (o name))) module_files in
    let host_others = List.map (fun src -> compile ~key:(key [ src ]) ~generated:false ~waits:all_bmis src (obj_of src)) others in
    (* snakehead.ffi: the C translation unit of each generated module the program imports
       (Semantic.Ffi.c_unit), compiled as C with set_source's include directories and the
       project's; keyed by its text and the headers it read *)
    let c_object base src text includes =
        let obj = o base in
        let k = key [ "ffi"; Summary.digest text; String.concat " " includes ] in
        all_objs := obj :: !all_objs;
        given := (obj, k) :: !given;
        if not (up_to_date obj k && deps_current obj) then begin
          unmark obj;
          compiled := true;
          let steps = Toolchain.c_compile_steps t ~includes ~deps:(obj ^ ".d") src obj in
          jobs_rev := List.rev_append (unit_jobs ~label:("compile " ^ Filename.basename src) ~waits:[]
                                         ~on_success:(fun () -> write_deps t obj; mark_built obj k) steps) !jobs_rev
        end;
        obj in
    let ffi_objs = List.map (fun (m : Semantic.Ffi.cmod) ->
        let base = g.program ^ "_ffi_" ^ Semantic.Ffi.mangle m in
        let src = Filename.concat dir (base ^ ".c") in
        let text = Semantic.Ffi.c_unit m in
        write_if_changed src text;
        c_object base src text (m.include_dirs @ project.include_dirs)) (Semantic.Ffi.used ()) in
    let ffi_objs = if not loads then ffi_objs else begin
        let unit, natives = system_natives ~runtime ~dir in
        note (o "snakehead_system_natives") "the system's functions for loaded modules";
        ffi_objs @ [ c_object "snakehead_system_unit" unit (Syntax.Parse.read_file unit) [];
                     compile ~key:(key [ "system"; file_digest natives ]) ~generated:false ?pch ~waits:[ runtime_bmi ] natives (o "snakehead_system_natives") ]
      end in
    (* the bindings of the standard modules' C libraries: units of the runtime's, each compiled for a
       program that needs it alone, and keyed by the library found too *)
    let native_objs = List.concat_map (fun (n : Native.found) ->
        let name = n.lib.name in
        let src = Filename.concat runtime (if modules then "modules/snakehead_" ^ name ^ ".cpp" else "native/" ^ name ^ ".cpp") in
        let obj = o ("snakehead_native_" ^ name) in
        note obj ("the binding of " ^ name);
        let d = match t.kind with Toolchain.Msvc _ -> "/D" | _ -> "-D" in
        let cflags = n.cflags @ (if n.inside then [ d ^ "SNAKEHEAD_NATIVE_INSIDE" ] else []) in
        compile ~key:(key [ "native"; n.identity; String.concat " " cflags; file_digest src; file_digest (Filename.concat runtime ("native/" ^ name ^ ".cpp")) ])
          ~generated:false ~cflags ?pch ~waits:[ runtime_bmi ] src obj
        :: (if not (loads && name = "hashlib") then [] else
              (* (the VM's natives over it, for the standard modules' image) *)
              let src = Filename.concat runtime ("native/" ^ name ^ "_vm.cpp") in
              [ compile ~key:(key [ "native vm"; n.identity; String.concat " " cflags; file_digest src ]) ~generated:false
                  ~cflags:(cflags @ [ "-I" ^ Filename.concat runtime "vm" ]) ?pch ~waits:[ runtime_bmi ] src (o ("snakehead_native_" ^ name ^ "_vm")) ])
        @ n.objects) natives in
    let native_jobs = List.concat_map (fun (n : Native.found) -> n.jobs) natives in
    if loadable <> None && (natives <> [] || Semantic.Ffi.used () <> []) then
      failwith "build --lib: the module needs a C library, which a program gives to the modules that it loads";
    let output = match loadable with
      | Some _ ->
        let script = Filename.concat dir "names.map" in
        write_if_changed script Loadable.version_script;
        Toolchain.Library script
      | None -> if loads_native then Exporting else Program in
    (* what opens a compiled module (runtime/vm/native.cpp), and the program's key *)
    let loader_objs = if not loads_native then [] else begin
        let src = Filename.concat dir (g.program ^ "_native_key.cpp") and loader = Filename.concat runtime "vm/native.cpp" in
        note (o (g.program ^ "_native_key")) "the key for compiled modules";
        note (o "snakehead_vm_native") "the loader of compiled modules";
        write_if_changed src (Loadable.program_key native_key);
        [ compile ~key:(key [ "native key"; native_key ]) ~generated:false ~waits:[] src (o (g.program ^ "_native_key"));
          compile ~key:(key [ "native loader"; file_digest loader ]) ~generated:false ?pch ~waits:[] loader (o "snakehead_vm_native") ]
      end in
    (* a WebAssembly build links the libraries of snakehead.ffi statically (their web= entries) *)
    let libraries = project.libraries @ List.concat_map (fun (n : Native.found) -> n.libs) natives @ (if !Semantic.Ffi.web then Semantic.Ffi.files () else []) in
    (* the archives found by -l, which another version may replace *)
    let archives = List.concat_map (fun (n : Native.found) -> n.archives) natives in
    (* a program with files (stdlib/'s functions of the system, snakehead.log's File) has node's own file system, which the
       C library's calls reach through this; it does not start in a browser (docs/design/files.md) *)
    let logs_to_file = lazy (List.exists (fun (n, t) -> n <> Semantic.Log_calls.log_module && contains t (Semantic.Log_calls.log_module ^ "::File"))
        (g.cppms @ g.impls @ List.concat_map (fun (n, h, c) -> (n, h) :: Option.to_list (Option.map (fun c -> (n, c)) c)) g.headers)) in
    (* (the VM's own library takes the C++ library's functions from the VM, which may have it linked in: on such a machine there may be none) *)
    let libraries = libraries @ (if !vm_library <> None && loadable <> None then [ "-nostdlib++"; "-static-libgcc" ] else []) in
    let libraries = libraries @ (if !Semantic.Ffi.web && (Semantic.Ffi.std_files () <> [] || Lazy.force logs_to_file) then [ "-sNODERAWFS=1" ] else []) in
    (* the looked-up functions, pulled from a static archive of the project's libraries when one
       defines them (Toolchain.link ~undefined) *)
    let undefined = List.sort_uniq compare (List.concat_map (fun (m : Semantic.Ffi.cmod) ->
        if Semantic.Ffi.looked_up m then List.map (fun (f : Semantic.Cdef.fn) -> f.name) m.fns else []) (Semantic.Ffi.used ())) in
    (* and the libraries themselves, for what the C translation units call by name (a macro of the
       header's, set_source's own code): the program needs one only if something does *)
    let as_needed = if !Semantic.Ffi.web then [] else
        List.sort_uniq compare (List.concat_map (fun (m : Semantic.Ffi.cmod) ->
            List.map (fun (l : Semantic.Ffi.lib) -> (l.beside, l.path)) (Semantic.Ffi.libs m)) (Semantic.Ffi.used ())) in
    let root_deps = deps_of (g.root_name :: closure g.root_name) in
    let main_pch = if modules then None else pch in
    let main_obj = match (main_cpp, project.main) with
      | Some m, _ -> compile ~key:(key (Summary.digest (Option.get g.main_cpp) :: root_deps)) ?pch:main_pch ~waits:all_bmis m (o (g.program ^ "_main"))
      | None, Some m -> compile ~key:(key (m :: root_deps)) ~generated:false ?pch:main_pch ~waits:all_bmis m (obj_of m)
      | None, None -> failwith "no main"
    in
    let register_objs = List.map (fun f ->
        compile ~key:(key (Summary.digest (Option.get g.register_cpp) :: root_deps)) ?pch:main_pch ~waits:all_bmis f (o (g.program ^ "_register")))
        (Option.to_list register_cpp) in
    (* which <program>.snkmap is this build's: the runtime reads no other (report.cpp) *)
    let map_obj =
      let file = Filename.concat dir (g.program ^ map_suffix) and text = map_text g in
      write_if_changed file text;
      note (o (g.program ^ "_map")) "the source map's number";
      compile ~key:(key [ Summary.digest (if keyed then plain g.smap else text) ]) ~waits:[] file (o (g.program ^ "_map")) in
    Syntax.Timing.since "plan" plan_start;
    (* SNAKEHEAD_GENERATED_KEY: prints a digest of what the C++ compiler and the linker would be given of this program, and
       compiles nothing: corpus_test tells by it a program that has passed already (--passed). The runtime, a host's own files
       and this executable are not in it, so that the digest is the same for two compilers that generate the same: the test adds them *)
    if keyed then begin
      let units = List.map (fun (obj, k) -> plain obj ^ " " ^ plain k) !given in
      let of_exe o = List.exists (fun prefix -> String.starts_with ~prefix o) [ "snakehead "; "runtime " ] in
      print_endline ("generated " ^ Summary.digest (String.concat "\n"
          (List.map plain (List.filter (fun o -> not (of_exe o)) opts) @ List.rev units @ libraries @ undefined
           @ List.map (fun (beside, path) -> plain (string_of_bool beside ^ " " ^ path)) as_needed)));
      exit 0
    end;
    Syntax.Timing.phase "compile" (fun () -> Jobs.run ?count:jobs ~explain (pch_jobs @ runtime_jobs @ native_jobs @ List.rev !jobs_rev));
    publish_runtime ();
    runtime_made ();
    let compiled = !compiled || runtime_jobs <> [] || native_jobs <> [] in
    let objs = scripts @ (main_obj :: (if loadable = None then [ map_obj ] else []) @ register_objs) @ host_interfaces @ host_others @ ffi_objs @ native_objs @ loader_objs @ (if loadable = None then runtime_objs else [])
               @ Option.to_list (Option.bind pch (Toolchain.pch_object t)) in
    Syntax.Timing.phase "link" (fun () ->
        let link_key = Summary.digest (String.concat "\n" (Toolchain.link_flags_key ~output t ~libraries ~undefined ~as_needed :: String.concat " " undefined
                                                             :: List.map (fun ob -> ob ^ " " ^ file_digest (ob ^ ".key")) objs
                                                             @ List.map (fun l -> l ^ " " ^ file_digest l) (libraries @ archives))) in
        if compiled || not (up_to_date exe link_key) then begin
          if explain then print_endline ("link " ^ Filename.basename exe);
          unmark exe;
          Toolchain.link ?cache:(lto_cache_dir ()) ~output t ~libraries ~undefined ~as_needed objs exe;
          mark_built exe link_key
        end);
    let record_start = Syntax.Timing.now () in
    (* what this build read, for the next one *)
    let module_files = Hashtbl.fold (fun _ f acc -> f :: acc) Hir.mod_files [] in
    let files = List.sort_uniq compare
        (module_files @ Option.to_list project.pfile @ project.sources @ traces @ Option.to_list project.main
         @ List.concat_map (fun (sp : Semantic.Project.stubspec) -> [ sp.output; sp.spfile ]) project.stubs
         (* the record of written hints: which of them are inferred again *)
         @ List.filter Sys.file_exists project.libraries @ archives
         (* snakehead.ffi's build files and library files *)
         @ project.cffi_modules @ Semantic.Ffi.std_files () @ List.filter Sys.file_exists (Semantic.Ffi.files ())
         @ List.concat_map (fun o -> List.map fst (dep_files o)) !all_objs
         @ Option.to_list !Semantic.Infer.record_used) in
    let dirs = List.sort_uniq compare (Semantic.Front.search_dirs ~project file @ List.map Filename.dirname module_files) in
    if not !Syntax.Diag.warned then Toolchain.write_file inputs_file (inputs_text ~files ~dirs ~opts);
    Syntax.Timing.since "record" record_start;
    functions := g.functions;
    facts := g.facts;
    exe
  end in
  (* the libraries of every program of this directory: the notices file is one for all of them *)
  let natives = List.sort_uniq compare (List.concat_map (fun f ->
      if Filename.check_suffix f ".natives" then Native.words (String.concat " " (String.split_on_char '\n' (Syntax.Parse.read_file (Filename.concat dir f)))) else [])
      (Array.to_list (Sys.readdir dir))) in
  write_notices ~runtime ~natives ~project dir;
  copy_ffi_libraries dir;
  if !Syntax.Timing.enabled then
    Timings.report ~dir ~program:prog_name ~unchanged ~functions:!functions ~facts:!facts
      ~context:[ ("toolchain", t.name); ("compiler", compiler); ("profile", Toolchain.profile_name t.profile);
                 ("debug", string_of_bool t.debug); ("debug_checks", string_of_bool t.checks); ("lto", string_of_bool (Toolchain.lto t));
                 ("form", if modules then "modules" else "headers") ];
  exe

(* snakehead build --pgo FILE -- ARGS: the program is built so that it counts what it does, run with ARGS, and built
   again with the counts ([build]: the build of a toolchain, giving the executable). The run is in the current
   directory, its output on standard error, so that the command's own still is the executable's path. *)
let with_profile (t : Toolchain.t) ~build_dir ~args build =
  let absolute p = if Filename.is_relative p then Filename.concat (Sys.getcwd ()) p else p in
  let dir = absolute (Filename.concat build_dir (Toolchain.dir_name { t with pgo = Counting } ^ "-counts")) in
  let tool = Toolchain.profdata t ~dir in
  let files ext = List.filter_map (fun f -> if Filename.check_suffix f ext then Some (Filename.concat dir f) else None) (Array.to_list (Sys.readdir dir)) in
  let exe = build { t with pgo = Counting } in
  List.iter Sys.remove (files ".profraw");
  Syntax.Diag.notice ("note: --pgo: the training run: " ^ String.concat " " (exe :: args));
  (* (%p, %m: a file for each process and each program, where it starts others) *)
  let env = Array.append [| "LLVM_PROFILE_FILE=" ^ Filename.concat dir "%p-%m.profraw" |]
      (Array.of_list (List.filter (fun v -> not (String.starts_with ~prefix:"LLVM_PROFILE_FILE=" v)) (Array.to_list (Unix.environment ())))) in
  (match Toolchain.run ~env ~program:true ~stdout:Unix.stderr exe args with
   | 0 -> ()
   | n -> failwith (Printf.sprintf "--pgo: the training run ended with exit status %d: nothing is built from its profile" n));
  match files ".profraw" with
  | [] -> failwith "--pgo: the training run left no profile: the program must end by itself, not by os._exit() or a signal"
  | raw ->
    let merged = Filename.concat dir "merged" in
    Toolchain.run_exn tool ([ "merge"; "-o"; merged ] @ raw);
    List.iter Sys.remove raw;
    (* (named by what it says: the objects' keys hold the name) *)
    let profile = Filename.concat dir (Digest.to_hex (Digest.file merged) ^ ".profdata") in
    List.iter Sys.remove (files ".profdata");
    Sys.rename merged profile;
    build { t with pgo = Profile profile }
