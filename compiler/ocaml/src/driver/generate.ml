(* SPDX-License-Identifier: MIT *)
(* The C++ of a program: its files' texts, from the program's own file to what Build writes. Nothing here runs a tool, asks the
   system or uses a library beside OCaml's own, so that python_of_ocaml can translate it. *)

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
  headers : (string * string * (string * string) list) list;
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
   is built in the header form, with a note (build); `snakehead emit cpp ` reports it. (Where the
   compiler merges the two, [header_hosts], a program whose host has main() is too: main's unit is no
   module's, so the header has no global module fragment there, and clang 19 does not merge.) A
   header that includes only snakehead/host.h (the C interface) builds in both forms. *)
exception Runtime_header_host of string

let runtime_include_of file =
  match open_in_bin file with
  | exception Sys_error _ -> None
  | ic ->
    let text = Fun.protect ~finally:(fun () -> close_in ic) (fun () -> really_input_string ic (in_channel_length ic)) in
    (* `# include <snakehead/x.hpp>` at the start of a line, blanks between its parts *)
    let of_line l =
      let n = String.length l in
      let rec blanks i = if i < n && (l.[i] = ' ' || l.[i] = '\t') then blanks (i + 1) else i in
      let word w i = if i + String.length w <= n && String.sub l i (String.length w) = w then Some (i + String.length w) else None in
      match word "#" (blanks 0) with
      | None -> None
      | Some i ->
        match word "include" (blanks i) with
        | None -> None
        | Some i ->
          let i = blanks i in
          if i < n && (l.[i] = '"' || l.[i] = '<') && word "snakehead/" (i + 1) <> None then begin
            let rec close k = if k >= n then None else if l.[k] = '"' || l.[k] = '>' then Some k else close (k + 1) in
            match close (i + 1) with
            | Some k when k > i + 1 + String.length "snakehead/" -> Some (String.sub l (i + 1) (k - i - 1))
            | _ -> None
          end else None in
    List.find_map (fun l -> match of_line l with Some "snakehead/host.h" -> None | found -> found) (String.split_on_char '\n' text)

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
   (Front_find.closing). *)
let cycle_error (members : Hir.module_ list) msg =
  Hir.enter_mod (List.hd members).mod_name;
  let pys = List.map (fun (m : Hir.module_) -> Option.value (Hashtbl.find_opt Hir.mod_pynames m.mod_name) ~default:m.mod_name) members in
  let loc = match List.find_opt (fun (a, b, _, _) -> List.mem a pys && List.mem b pys) !Semantic.Front_find.closing with
    | Some (_, _, display, loc) -> Syntax.Diag.file := display; loc
    | None -> Syntax.Ast.no_loc in
  Syntax.Diag.error loc "%s" msg

(* What cpp and build reject of an import cycle (Front_cycles.cycle_guards): `from m import *` of a
   module still initialising. *)
let check_cycle_reads () =
  match !Semantic.Front_cycles.cycle_rejected with
  | Some (file, loc, msg) -> Syntax.Diag.file := file; Syntax.Diag.error loc "%s" msg
  | None -> ()

(* The file of module [name]'s implementation unit (the module form). Its name cannot be another
   generated file's: a module's interface is `<module>.cppm`, the entry point `<program>_main.cpp`. *)
let impl_file name = name ^ ".impl.cpp"
(* the header form's: the module's source, or the parts of it (Cppgen.Split.parts). No module is called 2 *)
let part_file name i = if i = 0 then name ^ ".cpp" else Printf.sprintf "%s.%d.cpp" name (i + 1)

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
  let used = List.exists (contains text) [ "int8_t"; "int16_t"; "int32_t"; "int64_t"; "intptr_t"; "intmax_t" ] in
  if used then (if List.mem "cstdint" i.includes then i else with_cstdint i)   (* a generator's field *)
  else { i with includes = List.filter (fun h -> h <> "cstdint") i.includes }

(* What a program's C++ is printed from, for who asks (Tree_dump) *)
type trees = {
  of_program : string;
  root : string;
  in_modules : bool;
  split_members : bool;
  units : string list;
  unit_cycles : (string * Hir.module_ list * string list) list;
  lowered : (Hir.module_ * Lowering.Decls.output * string list * string list) list;
}

let on_trees : (trees -> unit) option ref = ref None

(* What is built is the register VM's own library (Std_library): its unit of entries, by the root module's name *)
let vm_library : (string -> string) option ref = ref None

(* [split_members]: the header form moves member functions out of their classes (Split.split
   ~members), and both forms those of the generic classes (~templates); a release build without
   link-time optimisation keeps them inside, so that they are inlined into other modules, unless separate-methods
   (COMPILER.md "Build speed", S2, B4b). An import cycle's modules always move them, since
   another member's class a method uses may be defined after its own. [program]: [file]'s program,
   checked and analysed already (read back from its JSON, Hirjson.Read). *)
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
  Lowering.By_type.start ~whole:(!Semantic.Value_classes.enabled && !Semantic.Value_classes.off = None) ~func_variants:Lowering.Lexpr_calls.func_variants ~meth_variants:Lowering.Lexpr_calls.meth_variants p;
  Lowering.Known_classes.start ~vars_of:(fun m -> fst (Lowering.Decls.module_vars m)) p;
  (* (no class changes from here on) *)
  let lower (m : Hir.module_) =
      let root = m == p.root in
      if root && project.main = None then Semantic.Restrictions.entry_point ~has_entry:(project.entry <> None) m;
      let out = Syntax.Timing.phase ~m:m.mod_name "lower" (fun () ->
          Semantic.Settled.during @@ fun () ->
          Semantic.Runtime_calls.keeping_classes @@ fun () ->
          Lowering.Decls.lower_module ?entry:(if root then project.entry else None) ?runner:project.runner ~program_file:(if project.source_path then file else "")
            ~hand_written_main:((not root) || project.main <> None)
            ~registered:(Lowering.Register_cpp.wanted project.register m) m) in
      (* (a module importing itself: no import of its own) *)
      (* (nor, in the library compiled apart, one of the first module: with threads a module imports one whose class its Protocols meet, and
         names nothing of it, which Shared_library.make makes sure of) *)
      let left i = i = m.mod_name || (!Semantic.Library_apart.building && i = p.root.mod_name) in
      let out = { out with cppm = { out.cppm with imports = List.filter (fun i -> not (left i)) out.cppm.imports } } in
      let imports = List.filter (fun i -> List.mem i names && i <> m.mod_name) out.cppm.imports in
      (out, imports) in
  let modules_ = Array.of_list p.modules in
  (* each module's C++ in full, its parts printed: here, or by processes that share the modules (Workers) *)
  Workers.or_alone @@ fun ~alone ->
  let workers =
    let alone = alone || modules || cycles <> [] || !Syntax.Timing.enabled || Option.is_some !on_trees || project.register <> Reg_none in
    Workers.start ~alone ~count:(Jobs.default_count ()) (Array.map (fun (m : Hir.module_) -> String.length m.source) modules_) in
  let made = Hashtbl.create 64 in   (* (the modules lowered in this process) *)
  let told =
    let tell i =
      let m = modules_.(i) in
      let out, imports = lower m in
      Hashtbl.replace made i out;
      (imports, Cppgen.Spelling.module_of ~ns:(Hir.namespace_of m.mod_name) out.Lowering.Decls.cppm, out.main_cpp) in
    Workers.exchange workers (Array.length modules_) tell in
  let nothing = { Cppgen.Cpp.header = []; pragma_once = false; includes = []; local_includes = []; module_name = None; imports = []; decls = []; names = [] } in
  let lowered = List.mapi (fun i (imports, _, main_cpp) ->
      let out = match Hashtbl.find_opt made i with
        | Some out -> out
        | None -> { Lowering.Decls.cppm = nothing; main_cpp; facts = [] } in
      (modules_.(i), out, imports)) told in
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
  (* snakehead emit cpp -X dump-cpp-tree: the trees below *)
  Option.iter (fun tell ->
      tell { of_program = p.name; root = p.root.mod_name; in_modules = modules; split_members; units = order;
             unit_cycles = List.map (fun (u, ms) -> (u, ms, closure u)) cycles;
             lowered = List.map (fun ((m : Hir.module_), out, imports) -> (m, out, imports, closure m.mod_name)) lowered }) !on_trees;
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
  let spelled = List.map2 (fun ((m : Hir.module_), _, _) (_, names, _) -> (m.mod_name, names)) lowered told in
  let named (m : Hir.module_) files = Cppgen.Spelling.give (List.map snd spelled) (List.assoc m.mod_name spelled) files in
  let declared = ref [] in
  let declares n f = if Semantic.Library_apart.apart () then declared := (n, Cppgen.Declared.of_file f) :: !declared in
  (* the header, and the source's files *)
  let in_parts (m : Hir.module_) (h, c) =
    let parts = Cppgen.Split.parts c in
    let h, parts = Cppgen.Split.hide_closures h parts in
    let of_header, of_source = if owner m.mod_name = None then Cppgen.Spelling.name_unions ~large:(List.length parts > 1) h parts else ([], []) in
    let named = List.map (fun c -> named m (h, c)) parts in
    let h = with_cstdint (fst (List.hd named)) in
    let having ds (f : Cppgen.Cpp.file) = if ds = [] then f else { f with decls = Cppgen.Cpp.DNamespace (Hir.namespace_of m.mod_name, false, ds) :: f.decls } in
    let named = List.map (fun (h, c) -> (h, having of_source c)) named in
    let sources = List.mapi (fun i (_, c) -> let t, r = Cppgen.Emit.file c in (part_file m.mod_name i, t, r)) named in
    Cppgen.Spelling.forget_source_unions ();
    (having of_header h, sources) in
  let lowered_ = Array.of_list lowered in
  let print i =
      let (m : Hir.module_), (out : Lowering.Decls.output), imports = lowered_.(i) in
      declared := [];
      Syntax.Timing.phase ~m:m.mod_name "emit" @@ fun () ->
      (* the module form, or the header and the source with their own records *)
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
          Fun.protect ~finally:(fun () -> Hashtbl.reset Cppgen.Spelling.unions) @@ fun () ->
          let h, sources = in_parts m (h, c) in
          if Semantic.Stdmods.is_std_module m.mod_name then declares m.mod_name h;
          let ht, hr = Cppgen.Emit.file h in
          ((m.mod_name ^ ".hpp", ht, hr) :: sources, None)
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
          let h, sources = in_parts m (h, c) in
          (sources, Some h) in
      (* the source map's sections: the records' numbers are this process's *)
      let maps = List.map (fun (cpp_name, text, records) -> Lowering.Decls.source_map m ~cpp_name ~thunks:(Lowering.Dyn_conv.thunk_lines text) records) files in
      (List.map (fun (name, text, _) -> (name, text)) files, maps, interface, !declared) in
  let printed = Workers.results workers (Array.length modules_) print in
  declared := List.concat_map (fun (_, _, _, d) -> d) printed;
  let outs = List.map2 (fun (m, out, imports) (files, maps, interface, _) -> (m, maps, files, imports, out, interface)) lowered printed in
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
  let sections = List.concat_map (fun (_, maps, _, _, _, _) -> maps) outs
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
  let text_of files suffix = List.find_map (fun (n, t) -> if Filename.check_suffix n suffix then Some t else None) files in
  let sources_of files = List.filter_map (fun (n, t) -> if Filename.check_suffix n ".cpp" then Some (n, t) else None) files in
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
    headers = List.map (fun (n, h, c) -> (n, fused n h, List.map (fun (f, t) -> (f, fused n t)) c)) (if modules then []
               else List.map (fun n ->
                   if List.mem_assoc n cycles then (n, cycle_text n, [])
                   else match owner n with
                     | Some u -> (n, Cppgen.Cycle_unit.forwarding_header ~member:n ~unit:u ~file:(file_of n), sources_of (files_of n))
                     | None -> (n, interface n, sources_of (files_of n))) order);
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
