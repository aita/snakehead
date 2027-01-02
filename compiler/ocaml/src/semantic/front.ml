(* SPDX-License-Identifier: MIT *)
(* The front end as one call: load the program's modules, parse, check, definite assignment, effects, escapes and
   levels (Passes.analyse; specification 7.2).

   A program is its first module (the file given, or a package's __main__.py) and the modules it imports from beside
   it, as CPython finds them with the first module's directory first on sys.path. Each becomes its own C++ module.
   Modules may import each other in a cycle: a cycle's modules share one C++ unit (Cppgen.Cycle_unit), and a read of a
   name of a module still initialising is checked where it runs (Front_cycles.cycle_guards). The loader:

   - finds (Front_find) and parses each module, depth first (Front_load); an import of a module still being loaded
     closes a cycle, and a name of it that is not bound yet is resolved once the cycle is loaded (Defer, settle);
   - resolves `from m import x` to the definition it names (through re-exports), and rewrites `m.x` (after `import m`,
     `import pkg.m`, `from pkg import m`) into the name "m.x", which the checker sees bound to the definition;
   - finds what the program reaches from its roots across modules (Front_reach): only that is checked and compiled, as
     in a program of one module;
   - checks the modules with the imported ones first (a cycle's modules together, phase by phase: Check.check_cycle),
     then runs the effects (raises, fails, allocation, escapes) over the whole program, since a subclass in an
     importing module can override a method of the imported one.

   This file has the last: the loads of a program, one after another until the types found no longer change. *)

module A = Syntax.Ast
module W = Syntax.Ast_walk
open Hir
open Front_find
open Front_scopes
open Front_units
open Front_load
open Front_reach
open Front_cycles

(* -- the program ------------------------------------------------------------------ *)

(* The first module of [source]: a .py file, or a package directory with __main__.py (run as
   `python -m package` from its parent). *)
let root_of source =
  if Syntax.Seen.file_exists source && Syntax.Seen.is_directory source then begin
    let rec strip d = if String.length d > 1 && (d.[String.length d - 1] = '/' || d.[String.length d - 1] = '\\') then strip (String.sub d 0 (String.length d - 1)) else d in
    let dir = strip source in
    let main = Filename.concat dir "__main__.py" in
    if not (Syntax.Seen.file_exists main) then failwith (source ^ " is a directory without __main__.py");
    let pkg = Filename.basename dir in
    (main, Filename.dirname dir, pkg ^ ".__main__", Some pkg, identifier pkg, pkg ^ "/__main__.py")
  end else
    let pyname = Filename.remove_extension (Filename.basename source) in
    (source, Filename.dirname source, pyname, None, module_name source, Filename.basename source)

(* The names of Snakehead's standard modules: those it knows itself and those of stdlib/. *)
let std_module_names () =
  let files = match Lazy.force Stdmods.dir with
    | Some d when Syntax.Seen.file_exists d && Syntax.Seen.is_directory d ->
      List.filter_map (fun f ->
          if Filename.check_suffix f ".py" then Some (Filename.chop_suffix f ".py")
          else if Syntax.Seen.file_exists (Filename.concat (Filename.concat d f) "__init__.py") then Some f
          else None) (Array.to_list (Syntax.Seen.readdir d))
    | _ -> [] in
  List.filter (fun n -> n <> "snakehead") builtin_modules @ files

(* A top-level module of the program (not its first one, which runs as __main__) named like a
   standard module shadows it for the program's imports, as CPython's sys.path[0] does: a
   warning with CPython 3.13's hint. The standard modules' own imports
   still find theirs (std_importer), where CPython's would find this file. *)
let shadow_warnings (st : state) =
  let std = std_module_names () in
  List.iter (fun (u : unit_) ->
      if u.pyname <> st.root_py && not (String.contains u.pyname '.') && List.mem u.pyname std
         && not (Stdmods.in_dir u.path) then begin
        let saved = !Syntax.Diag.file in
        (* a module of the user's paths is found by an absolute path: named from the current
           directory where it is below it *)
        let shown = relative_to (Sys.getcwd ()) u.display in
        Syntax.Diag.file := if Filename.is_relative u.display || String.starts_with ~prefix:".." shown then u.display else shown;
        Syntax.Diag.warn Syntax.Diag.May_diff A.no_loc
          ~hint:(Printf.sprintf "consider renaming '%s' since it has the same name as the standard library module named '%s'" u.rel u.pyname)
          "this module has the same name as the standard module %s and shadows it for the program's imports, as a module on CPython's sys.path does; Snakehead's standard modules still import their own %s (CPython's would import this file)"
          u.pyname u.pyname;
        Syntax.Diag.file := saved
      end) st.order

(* The search path: the program's directory, paths in [build] of snakehead.toml, then SNAKEHEADPATH's
   directories (separated as PYTHONPATH's are). *)
let search_dirs ~(project : Project.t) source =
  let _, root_dir, _, _, _, _ = root_of source in
  let env_paths = match Sys.getenv_opt "SNAKEHEADPATH" with
    | Some v -> List.filter (fun d -> d <> "") (String.split_on_char (if Sys.win32 then ';' else ':') v)
    | None -> [] in
  (* the program's directory, the user's paths (paths in [build] of snakehead.toml, then SNAKEHEADPATH),
     the standard modules' last *)
  let std = Stdmods.search_dirs () in
  (root_dir :: List.filter (fun d -> not (List.mem d std)) project.paths) @ env_paths @ std

(* self.B, where a subclass of the method's class has a B of its own: the object's class decides in CPython which it is,
   and here the method's did. *)
let inner_overridden (st : state) =
  let binds (c : A.classdef) b = List.exists (fun (s : A.stmt) -> W.def_name s = Some b) c.cbody in
  List.iter (fun (file, loc, ((u : unit_), x), b) ->
      let owner = inner_of st (u, x) b in
      let rec derives ((v : unit_), y) = match Hashtbl.find_opt v.defs y with
        | Some { s = A.ClassDef c; _ } ->
          List.exists (fun e -> match base_class st v e with Some (w, z) -> (w == u && z = x) || derives (w, z) | None -> false) c.bases
        | _ -> false in
      List.iter (fun (v : unit_) ->
          Hashtbl.iter (fun y (d : A.stmt) -> match d.s with
              | A.ClassDef c when derives (v, y) && (binds c b || Hashtbl.mem v.defs (y ^ "." ^ b) || inner_of st (v, y) b <> owner) ->
                Syntax.Diag.file := file;
                error loc "%s here is a class that %s, a subclass, has another of: which one an object has is decided when the program runs, which is not supported yet (write %s.%s, or a method that subclasses override)" b y x b
              | _ -> ()) v.defs) st.order) !through_object
(* Whether all that runs of the program is in it: no host, no modules loaded as it runs, a main that runs *)
let whole_program ~(project : Project.t) (st : state) (root : unit_) reached =
  let loads = List.exists (fun (u : unit_) ->
      List.exists (fun (m, name) -> u.pyname = m && List.mem name (reached u)) [ ("importlib", "_import_module"); ("importlib", "_provide"); ("_snakehead_path", "_search_path") ]) st.order in
  let runs = W.main_guard root.ast.body <> None
             || W.with_module_body ~foreign:root.foreign root.ast.body (fun () ->
                 List.exists (fun (s : A.stmt) -> W.main_block s <> None || match s.s with
                   | A.Expr { desc = A.Call ({ desc = A.Name "$import"; _ }, _, _); _ } | A.Pass -> false
                   | A.Assign (_, v) -> W.exists_expr (fun (e : A.expr) -> match e.desc with A.Call _ -> true | _ -> false) v
                   | _ -> W.is_module_statement ~first:(s == List.hd root.ast.body) s) root.ast.body) in
  not (loads || not runs || Project.has_host project || project.register <> Project.Reg_none || !loaded <> None || !Ffi.defined <> [] || !Dynamic.late_names)

(* What the program's own modules have that no run of it comes to, by [find], in another form ([without]): in modules whose types are
   looked for, of a program that is seen whole *)
let simplify find without ~(project : Project.t) (st : state) =
  let looked_for (u : unit_) = Hashtbl.mem Types.mixed_mods u.cname in
  let own = List.filter (fun (u : unit_) -> not (Stdmods.in_dir u.path)) st.order in
  if List.exists looked_for own && not !Flow.own_load && not (!Class_consts.open_ended || Project.has_host project || project.register <> Project.Reg_none || !loaded <> None
                                        || !Dynamic.late_names || !Context.test_names <> None || Hashtbl.mem st.units "importlib") then begin
    let found = find (List.map (fun (u : unit_) -> (u.path, u.ast.body)) own) in
    if Hashtbl.length found > 0 then begin
      List.iter (fun (u : unit_) -> if looked_for u then begin
          let was = u.ast.body in
          u.ast <- { A.body = without found u.path was };
          List.iter2 (fun (old : A.stmt) (s : A.stmt) -> match W.def_name s with Some n when s != old -> Hashtbl.replace u.defs n s | _ -> ()) was u.ast.body
        end) own;
      Anys.map_trees (fun path (m : A.module_) -> { A.body = without found path m.body })
    end
  end
(* The tables that nothing reads: None in their place. The methods that every class below replaces: they raise *)
let drop_tables ~project (st : state) = simplify Unreached.tables Unreached.without_tables ~project st
let replace_methods ~project (st : state) = simplify Unreached.replaced Unreached.without_replaced ~project st

(* The functions of the dynamic modules that nothing in the program can call (Unreached): of a program seen whole,
   that runs something when it is started *)
let unreached_functions ~(project : Project.t) ~looked_for (st : state) (root : unit_) reached =
  if not (whole_program ~project st root reached) then Hashtbl.create 1
  else
    let given = List.exists (fun (u : unit_) -> not (Stdmods.in_dir u.path) && Flow_solve.gives_namespace u.ast) st.order in
    Unreached.find ~never_run:Flow.never_reached (List.map (fun (u : unit_) ->
      let std = Stdmods.in_dir u.path in
      { Unreached.path = u.path; ast = u.ast; inferred = looked_for u; reached = reached u; std; given = std && Flow.may_come u.cname;
        own = std && List.mem u.pyname Types.own_names && not (u.pyname = "argparse" && given);
        means = (fun n -> match Hashtbl.find_opt u.names n with
            | Some (Def (_, x), _) -> x
            | _ -> match String.rindex_opt n '.' with Some i -> String.sub n (i + 1) (String.length n - i - 1) | None -> n) }) st.order)

(* The copies of functions for the constants that calls pass them (Const_params): whether there are more to make *)
let constants_passed ~(project : Project.t) (st : state) =
  let looked_for (u : unit_) = Hashtbl.mem Types.mixed_mods u.cname || Hashtbl.mem Types.marked_mods u.cname in
  Hashtbl.reset Const_params.struct_fields;
  if !Class_consts.open_ended || Project.has_host project || project.register <> Project.Reg_none || !loaded <> None || !Dynamic.late_names
     || not (List.exists looked_for st.order) then false
  else
    let cyclic (u : unit_) =
      let seen = Hashtbl.create 8 in
      let rec leads n = n = u.pyname || (not (Hashtbl.mem seen n) && (Hashtbl.replace seen n (); match Hashtbl.find_opt st.units n with
          | Some v when not (Stdmods.in_dir v.path) -> List.exists leads v.deps
          | _ -> false)) in
      List.exists leads u.deps in
    let units = List.filter_map (fun (u : unit_) ->
      if Stdmods.in_dir u.path then None else
        let imported n =
          match Hashtbl.find_opt u.names n with
          | Some (Def (m, x), _) -> Some (m, x)
          | Some (Mod _, _) -> None
          | None -> Option.bind (String.rindex_opt n '.') (fun i ->
              Option.map (fun m -> (m, String.sub n (i + 1) (String.length n - i - 1))) (Hashtbl.find_opt u.aliases (String.sub n 0 i))) in
        let by_from n = List.exists (fun (s : A.stmt) -> match s.s with
            | A.ImportFrom (_, names, _) -> List.exists (fun (a : A.alias) -> Option.value a.asname ~default:a.aname = n) names
            | _ -> false) u.parsed.body in
        Some { Const_params.name = u.pyname; file = u.display; ast = u.ast; takes_part = looked_for u; defs = u.defs; imported; by_from; cyclic = cyclic u }) st.order in
    Const_params.find_stores units;
    if Hashtbl.mem st.units "struct" then Const_params.find_struct_fields units;
    let cname n = match Hashtbl.find_opt st.units n with Some u -> u.cname | None -> n in
    let constants = not (!Const_params.off || !Anys.trial) && (let d = Const_params.find_defaults units in Const_params.find units || d) in
    (!Flow.solved && not !Anys.trial && Type_copies.find ~cname units) || constants

(* ... those for types (Type_copies), after a program's last load, which sets it *)
let more_copies : (unit -> bool) ref = ref (fun () -> false)

(* What becomes of the lists that dynamic code passes to typed code, written into a checked program (Opt.Lend, which
   sets it) *)
let lend : (program -> unit) ref = ref ignore

(* What is read from the files once for a program, which may be loaded several times *)
let forget_sources () =
  Hashtbl.reset found_in;
  Hashtbl.reset Given.fixed;
  Hashtbl.reset read_trees; Hashtbl.reset parsed_files; Hashtbl.reset without_hints; Hashtbl.reset pool_errors;
  not_there := []; Syntax.Place.named := []; Syntax.Implicit_import.unclosed := []; Syntax.Implicit_import.uncaught := []

(* The ignore comments of the program's own modules in code that was checked: not in a function that nothing
   reaches, as what an ignore there would silence is not known *)
let judged_ignores (p : program) =
  let checked = Hashtbl.create 64 in
  let at m (l : A.loc) = Hashtbl.replace checked (Hashtbl.find_opt mod_files m, (A.written l).line) () in
  List.iter (fun f -> at f.fmod f.floc_) (program_funcs p);
  List.iter (fun (m : module_) ->
      List.iter (function
          | IClass c -> at m.mod_name c.cloc; List.iter (fun (x : meth) -> at m.mod_name x.mloc) c.methods
          | _ -> ()) m.items) p.modules;
  List.concat_map (fun (m : module_) ->
      match Hashtbl.find_opt mod_files m.mod_name with
      | None -> []
      | Some file ->
        List.filter_map (fun (i : Syntax.Diag.ignore_) ->
            let known = match i.within with
              | None -> true
              | Some (first, last) -> List.exists (fun l -> Hashtbl.mem checked (Some file, l)) (List.init (last - first + 1) (fun k -> first + k)) in
            if i.own && known then Some (file, i) else None)
          (Option.value (Hashtbl.find_opt Syntax.Diag.ignores file) ~default:[])) p.modules

(* What is known of a variable or a statement by its id: ids start again *)
let reset_by_id () =
  Hashtbl.reset Context.pctx.stmt_ids; Hashtbl.reset Defassign.covering; Hashtbl.reset Check_base.default_locals;
  Hashtbl.reset Check.flags; Hashtbl.reset Check_base.typed_lambdas; Hashtbl.reset Check_base.first_met; Hashtbl.reset Narrow.shared_vars; Hashtbl.reset Narrow.walrus_ends;
  Hashtbl.reset Narrow.held_reads; Hashtbl.reset Narrow.subjects; Hashtbl.reset Narrow.by_assignment

(* The tables of a load that name its classes: the instances of generic Protocols, the Protocols among bases, TypeIs *)
let reset_generic_tables () =
  Types.protocol_instances := []; Decl.named_protocols := []; Decl.made_of_named := []; Hashtbl.reset Stdmods.left_out; Hashtbl.reset Types.protocols_ready;
  Narrow.told_by := []; Narrow.told_of := []; Hashtbl.reset Decl.type_is

(* What the file of the standard module [u] knows of its bodies, where the program has the module as the file does *)
let bodies_known (u : unit_) ~state =
  if !making_units || Lazy.force Unchanged.verified || Lazy.force Library_store.verified || not (Stdmods.in_dir u.path) then None
  else match Option.bind (Hashtbl.find_opt version_of u.pyname) (Hashtbl.find_opt stamp_of), Hashtbl.find_opt kept_units u.path with
    | Some stamp, Some k when k.kast == u.ast ->
      Option.bind (!file_of u) (fun f -> List.find_opt (fun (b : Unchanged.stored) -> b.of_stamp = stamp && b.in_state = state) f.bodies)
    | _ -> None

let record_bodies ~state (u : unit_) =
  match Option.bind (Hashtbl.find_opt version_of u.pyname) (Hashtbl.find_opt stamp_of), Unchanged.bodies_of u.cname with
  | Some of_stamp, Some bodies when Stdmods.in_dir u.path -> Hashtbl.replace recorded_bodies (u.cname, state) { Unchanged.of_stamp; in_state = state; bodies }
  | _ -> ()

(* Called when a load has read all modules, before anything is made of them: what a test looks at (compiler/ocaml/tests/program_state) *)
let on_loaded : (unit -> unit) ref = ref ignore

(* The order with the solver first (Flow.first) did not do for the program, which is loaded in the present one;
   the loads it took already, for SNAKEHEAD_FLOW_STATS *)
exception Turned_gave_up
let extra_loads = ref 0

(* In dynamic code, `class Nodes(Set)` of a `class Set[T]` of the program: `class Nodes[T_of_Set](Set[T_of_Set])`, whose T is found
   for each object as that of a Set is. (A type checker reads the base as a Set[Any], where the items would be boxes.) *)
let bare_bases (st : state) =
  List.iter (fun (u : unit_) ->
      if Hashtbl.mem Types.dynamic_mods u.cname || Hashtbl.mem Types.marked_mods u.cname then begin
        let generic (v : unit_) n = if Stdmods.in_dir v.path then None else
            List.find_map (fun (s : A.stmt) -> match s.s with
                | A.ClassDef c when c.cname = n && c.ctype_params <> [] && List.for_all (fun (t : A.type_param) -> t.tbound = None) c.ctype_params -> Some c
                | _ -> None) v.ast.body in
        let base n = match Hashtbl.find_opt u.names n with
          | Some (Def (m, x), _) -> Option.bind (Hashtbl.find_opt st.units m) (fun v -> generic v x)
          | Some (Mod _, _) -> None
          | None -> generic u n in
        (* (a class may derive from one above it in the module that is made generic here) *)
        List.iter (fun (s : A.stmt) -> match s.s with
            | A.ClassDef ({ ctype_params = []; bases = [ ({ desc = A.Name b; loc } as at) ]; _ } as c) -> (
              match base b with
              | None -> ()
              | Some g ->
                let own = List.map (fun (t : A.type_param) -> { t with tname = t.tname ^ "_of_" ^ b }) g.ctype_params in
                let args = match List.map (fun (t : A.type_param) -> A.mk (A.Name t.tname) loc) own with [ x ] -> x | xs -> A.mk (A.Tuple xs) loc in
                let made = { s with s = A.ClassDef { c with ctype_params = own; bases = [ A.mk (A.Subscript (at, args)) loc ] } } in
                u.ast <- { A.body = List.map (fun x -> if x == s then made else x) u.ast.body };
                Hashtbl.replace u.defs c.cname made)
            | _ -> ()) u.ast.body
      end) st.order

(* What the loads of a program in the order with the solver first came to, name by name: the Anys with their causes, the names without their
   hint, those that no hint was taken for, and the attributes that are declared (Late_fields). A program that is loaded from the start for its
   copies for types (Type_copies) goes on from there: it is the same but for the copies, whose names are new, and a load for each step to
   the same names would take as long again as the whole program did. A name that is an Any or lost its hint is that again where the solver
   has the same hint for it; one that has another, now that calls are of the copies, has it tried. A few names may be Anys so that would be none
   if all were looked for anew, so that is done for a program that took fewer than [many_loads], and where this comes to nothing. Lifetime: from the end of the program
   without the copies to that of the one with them *)
type settled = { s_some : string list; s_names : (Anys.key * Anys.cause option) list; s_postponed : Anys.key list;
                 s_untaken : (Anys.key * string list) list; s_late : unit -> unit;
                 s_left : Anys.key list;  (** the names that were Anys from the start (Anys.start) and are none at the end *)
                 s_fell_back : bool  (** the tries at the end were given up for the load before them (typed_more) *) }
let settled : settled option ref = ref None
let many_loads = 16
let note_settled ~fell_back =
  let keys t = Hashtbl.fold (fun k () acc -> k :: acc) t [] in
  let names = keys Anys.names in
  settled := Some { s_some = keys Anys.some; s_names = List.map (fun k -> (k, Hashtbl.find_opt Anys.causes k)) names;
                    (* (one that the last tries typed has its hint) *)
                    s_postponed = List.filter (fun k -> Hashtbl.mem Anys.names k || not (Hashtbl.mem Flow.live k)) (keys Flow.postponed);
                    s_untaken = List.map (fun k -> (k, Flow.texts_of k)) (List.sort_uniq compare (names @ keys Flow.rejected));
                    s_late = Late_fields.kept ();
                    s_left = List.filter (fun k -> not (Hashtbl.mem Anys.names k)) (keys Anys.from_start); s_fell_back = fell_back }
let go_on_from s =
  List.iter (fun p -> Hashtbl.replace Anys.some p ()) s.s_some;
  List.iter (fun k -> Hashtbl.replace Anys.not_at_start k ()) s.s_left;
  let still = Hashtbl.create 64 in
  List.iter (fun (k, texts) -> if Flow.texts_of k = texts then (Hashtbl.replace still k (); Hashtbl.replace Flow.rejected k ())) s.s_untaken;
  List.iter (fun (k, cause) -> if Hashtbl.mem still k then (Hashtbl.replace Anys.names k (); Option.iter (Hashtbl.replace Anys.causes k) cause)) s.s_names;
  List.iter (fun k -> Hashtbl.replace Flow.postponed k ()) s.s_postponed
(* The first load of such a program ends when it is solved: that it is no ordinary one is known *)
exception Goes_on
(* So does always the load that is made for the solver alone (Flow.own_load), whose trees are no program to check *)
exception Solver_done

(* The types of what the program gives by name to the modules that it loads (build(register=...)); and a module's path, by its C++ name *)
let exported_types () =
  List.concat_map (fun (e : export) -> if not e.shown then [] else List.concat_map (fun (_, (t : export_target), _) -> match t with
        | Defined (m, x) -> (match Option.bind (Hashtbl.find_opt Context.pctx.module_globals m) (fun g -> Hashtbl.find_opt g x) with
            | Some (Context.GVar v) -> [ v.vty ]
            | Some (GConst c) -> [ c.kty ]
            | Some (GFunc f) -> [ f.fsig.ret ]
            | Some (GClass c) -> [ TClass c ]
            | _ -> [])
        | _ -> []) e.binds) !exports
let exported_places () =
  let named = List.concat_map (fun (e : export) -> if not e.shown then [] else List.filter_map (fun (_, (t : export_target), _) -> match t with
        | Defined (m, x) -> Option.bind (Hashtbl.find_opt Context.pctx.module_globals m) (fun g -> Hashtbl.find_opt g x)
        | _ -> None) e.binds) !exports in
  (List.filter_map (function Context.GVar v -> Some v | _ -> None) named, List.filter_map (function Context.GFunc f -> Some f | _ -> None) named)
let path_of_module md = Option.map (fun (_, _, path) -> path) (Hashtbl.find_opt Log_calls.places md)

(* Fields and results an Any reaches whose value would be copied to become one, or cannot: Anys *)
let dynamic_copies () =
  (* (a run that failed may not know a type yet) *)
  (* (a tuple would be another object each time) *)
  let tuple = function Hir.TTuple _ | TTupleOf _ | TOptional (TTuple _ | TTupleOf _) -> true | _ -> false in
  let hidden t = not (Implicit.mentions_placeholder t) && (Types.copied t || tuple t || Types.unboxable t <> None) in
  let path_of cmod = Hashtbl.fold (fun _ (u : unit_) p -> if u.cname = cmod then u.path else p) !all_units "" in
  List.iter (fun (c : cls) ->
      (* (a module with every name an Any, as the standard library's dynamic code is, has nothing more to give up) *)
      if Hashtbl.mem Types.mixed_mods c.cmod && not (Hashtbl.mem Anys.whole (path_of c.cmod)) then begin
        (* (by a name that is computed) *)
        let by r = Anys.reached_of r (path_of c.cmod) c.cname in
        let set_by_any = List.filter (fun origin -> Anys.reaches_by ~origin Anys.Any_set (path_of c.cmod) c.cname) (Anys.from Anys.Any_set) in
        let known origin = Flow.names_known ~origin (path_of c.cmod) c.cname in
        let set_any n = List.exists (fun origin -> not (known origin) || !Dynamic.stores_so ~cname:(Syntax.Nested.own_name c.cname) n) set_by_any in
        let read_any = by Anys.Any_read in
        let reached n = by (Anys.Called n) || by (Anys.Read n) in
        let stored_by_std n = List.exists (fun o -> o <> "" && Anys.reaches_by ~origin:o (Anys.Set n) (path_of c.cmod) c.cname) (Anys.from (Anys.Set n)) in
        (* (copy.deepcopy stores lists and dicts of its own making into the copy: a typed list made of one would refuse a change) *)
        let deep_copied = !Anys.reaches ~origin:Flow_places.deep_copied ~computed:None (path_of c.cmod) c.cname in
        (* (a field with a hint keeps its type: a list goes by reference) *)
        List.iter (fun (f : field) -> if not (Types.hinted_field c f) && (set_any f.fname && not (List.for_all known set_by_any && Flow.holds_only (path_of c.cmod) c.cname f.fname f.fty) || stored_by_std f.fname || hidden f.fty && (read_any || deep_copied || reached f.fname)) then
                      begin
                        (* (and `o.t is o.t`, where the program asks, would say False: its hint goes too) *)
                        if tuple f.fty then (if !Types.identity_asked then Hashtbl.replace Anys.remade f.fname () else Types.tuples_made := true);
                        Anys.reach ~by:"" (Anys.Set f.fname)
                      end) c.fields;
        List.iter (fun (m : meth) -> if hidden m.msig.ret && (read_any || reached m.mname) then
                      Anys.reach ~by:"" (Anys.Result_of m.mname)) c.methods
      end) !all_classes

(* In a program that loads modules: the fields without a hint that hold typed lists, of objects that a loaded module may come to have, which it may give
   a list of its own (`b.xs = xs`), or put one into the dict there; and the methods that it may call with one. Anys (Dropped_hints, "the lists of a
   program that loads modules") *)
let lists_handed_out (p : program) =
  let added = ref false in
  let reach r = Dropped_hints.lists_dropped := true; Anys.reach r in
  if !loads && !loaded = None && not !Dropped_hints.keep_lists then begin
    let own c = Hashtbl.mem Types.mixed_mods c.cmod in
    let given = exported_types () in
    (* (what it imports: a variable that it sets, a function that it calls) *)
    let imported (e : export) =
      if e.shown then List.iter (fun (_, (t : export_target), _) -> match t with
          | Defined (m, x) when Hashtbl.mem Types.mixed_mods m -> (
            match Option.bind (Hashtbl.find_opt Context.pctx.module_globals m) (fun g -> Hashtbl.find_opt g x), Hashtbl.find_opt Log_calls.places m with
            | Some (Context.GVar v), Some (_, _, path) when not (Types.hinted_var v) && Dropped_hints.holds_list v.vty ->
              Dropped_hints.lists_dropped := true;
              if Anys.add [ Anys.Global (path, x) ] then added := true
            | Some (GFunc f), _ when List.exists (fun (p : param) -> Dropped_hints.holds_list p.pty) f.fsig.params -> reach (Anys.Value f.name)
            | _ -> ())
          | _ -> ()) e.binds in
    if Hashtbl.length Types.mixed_mods > 0 then begin
      List.iter imported !exports;
      List.iter (fun (c : cls) ->
          if own c then begin
            List.iter (fun (f : field) -> if not (Types.hinted_field c f) && Dropped_hints.holds_list f.fty then reach (Anys.Set f.fname)) c.fields;
            List.iter (fun (m : meth) ->
                if List.exists (fun (p : param) -> Dropped_hints.holds_list p.pty) m.msig.params then reach (Anys.Called m.mname)) c.methods
          end) (Dropped_hints.handed_out ~given p)
    end
  end;
  !added

(* What the load before this one left in the tables of the checker and of the loader. [first], [again]: as load_program_once has them *)
let forget_last_load ~first ~again (project : Project.t) =
  incr Syntax.Check_counts.loads;
  Passes.given := None;   (* (an earlier load's program is not the one that an error of this is about) *)
  Dynamic.forget_stored (); Whose.reset ();
  Bare_hints.reset (); Hashtbl.reset Types.dynamic_mods; Hashtbl.reset Types.dialects; Hashtbl.reset Types.opened;
  Hashtbl.reset Types.mixed_mods; Hashtbl.reset Anys.trees; Hashtbl.reset Types.marked_mods; Hashtbl.reset Types.hinted_mods;
  Hashtbl.reset Anys.marked; Hashtbl.reset Types.inferred_anns;
  Class_consts.reset ~again ~first; Dynamic.hooks_found := false;
  Def_defaults.reset ~again ~standard:(fun file -> not first && Stdmods.in_dir file);
  Hashtbl.reset mod_files;
  Log_calls.reset ();
  Syntax.Own_member.found := false;
  Syntax.Several_bases.found := false;
  Syntax.Place.project_dir := Option.map Filename.dirname project.pfile;
  through_object := [];
  closing := []; loading_types := [];
  cycle_rejected := None;
  Guards.reset ();
  Hashtbl.reset fn_copies;
  Hashtbl.reset mod_private;
  Hashtbl.reset rebound_vars;
  Hashtbl.reset mod_pynames;
  Hashtbl.reset W.top_uses; Hashtbl.reset version_of;
  Hashtbl.reset nt_order_used;
  Hashtbl.reset protocol_tvars;
  reset_generic_tables ();
  Hashtbl.reset pattern_fields;
  Hashtbl.reset Context.erased;
  Hashtbl.reset Context.mod_inits;
  W.var_cache := [];
  Hashtbl.reset Context.overloads;
  Hashtbl.reset Context.pctx.module_globals;
  Hashtbl.reset Stubs.cache;
  Enum_twins.reset ();
  (* snakehead.ffi's build files, read once for the program; each set_source library key
     resolved for the build's target (a WebAssembly build takes only web= entries) *)
  Ffi.reset ();
  Ffi.std_build_file := Stdmods.build_file;
  Ffi.of_std := (fun () -> !std_importer || Stdmods.in_std_module ());
  Stdmods.files_allowed := Project.has_files project;
  List.iter (fun f ->
      let m = Ffi.read_build_file f in
      if Ffi.is_module m.mname then failwith (Printf.sprintf "snakehead.toml: two build files generate the module %s" m.mname);
      Hashtbl.replace Ffi.modules m.mname m) project.cffi_modules;
  Ffi.library_of := (fun key ->
      let system = if !Ffi.web then "web" else Project.ffi_system () in
      let entry = if !Ffi.web then
          Option.map (fun _ -> List.assoc_opt "web" (fst (List.assoc key project.ffi_libraries))) (List.assoc_opt key project.ffi_libraries)
        else Project.ffi_library_for project ~system key in
      Option.map (Option.map (fun path -> { Ffi.key; path; beside = Ffi.is_file path })) entry);
  all_classes := [];
  attr_checks := [];
  Check_base.reflect_checks := [];
  H1.Walk.var_cache := [];
  program_reflects := false; Effects.runtime_text := [];
  ne_defaults := [];
  Type_args.reset (); Numeric_args.reset (); Decl.protocol_calls := []; Eq_object.reset (); Closed_world.reset ()

(* One load of the program: its modules read, resolved, checked and analysed. [first]: no load of it was before this one; [again]: this one is made
   as a load asked for it (Load_again and the like), and what that load found out about the program stays known *)
let load_program_once ~first ~again ~(project : Project.t) source : program =
  forget_last_load ~first ~again project;
  let path, root_dir, pyname, package, prog_name, rel = root_of source in
  Hashtbl.reset found_in;
  let st = { root_dir; root_py = pyname; dirs = search_dirs ~project source; stubs = project.stubs; dialects = project.dialects; units = Hashtbl.create 8;
             order = []; stack = []; hoisted = []; provisional = Hashtbl.create 8; incomplete = Hashtbl.create 8; strict = false } in
  all_units := st.units;
  let cname = if package = None then top_level (module_name source) else cpp_module_name pyname in
  let root = new_unit ~pyname ~cname ~path ~display:path ~rel ~package (A.{ body = [] }) in
  (* parsing every module and resolving the imports (snakehead build --timings: "parse") *)
  Syntax.Timing.phase "parse" (fun () -> load_module st root; settle st);
  !on_loaded ();
  (* (before anything is told of the names whose value is not there yet) *)
  if !Syntax.Several_bases.found && Hashtbl.fold (fun _ (u : unit_) n -> if Stdmods.in_dir u.path then n else n + 1) st.units 0 > 1 then raise Syntax.Several_bases.Load_again;
  if Module_values.again () then raise Module_values.Load_again;
  (* a program that imports threading (T7): how its units are lowered and built *)
  Syntax.Threads.on := !Syntax.Threads.always || Hashtbl.mem st.units "threading";
  Syntax.Threads.alone := false;
  inner_overridden st;
  bare_bases st;
  if !Syntax.Threads.on then Hashtbl.iter (fun _ (u : unit_) -> u.ast <- Syntax.Memo.for_threads u.ast) st.units;
  (* a class attribute some module assigns: a variable where the class is (Class_consts) *)
  if Class_consts.found_assigned () || (!Syntax.Docs.asked && not !Syntax.Docs.asked_at_load) then raise Class_consts.Load_again;
  let path_of m = Option.map (fun (v : unit_) -> v.path) (Hashtbl.find_opt st.units m) in
  Hashtbl.reset Anys.bound;
  List.iter (fun (u : unit_) ->
      if Hashtbl.mem Anys.trees u.path then begin
        Hashtbl.iter (fun n (t, _) -> match t with
            | Def (m, x) -> Option.iter (fun p -> Hashtbl.replace Anys.bound (u.path, n) (Anys.Name_of (p, x))) (path_of m)
            | Mod m -> Option.iter (fun p -> Hashtbl.replace Anys.bound (u.path, n) (Anys.Module p)) (path_of m)) u.names;
        Hashtbl.iter (fun n m -> Option.iter (fun p -> Hashtbl.replace Anys.bound (u.path, n) (Anys.Module p)) (path_of m)) u.aliases
      end) st.order;
  numbers_first st;
  let cycles = cycles st.order in
  (* a package's name and its submodule's would be one C++ namespace *)
  List.iter (fun (u : unit_) ->
      match String.rindex_opt u.pyname '.' with
      | Some k -> (
        let parent = String.sub u.pyname 0 k and last = String.sub u.pyname (k + 1) (String.length u.pyname - k - 1) in
        match Hashtbl.find_opt st.units parent with
        | Some p when Hashtbl.mem p.defs last ->
          Syntax.Diag.file := p.display;
          error (Hashtbl.find p.defs last).sloc
            "%s defines %s, which is also its submodule %s: they would be one C++ namespace (rename one)" parent last u.pyname
        | _ -> ())
      | None -> ()) st.order;
  (* the names each module's imports bind to other modules' variables, the imported modules
     first (a Final of such a name is a variable, and so is a Final naming that one) *)
  List.iter (fun (u : unit_) ->
      Hashtbl.iter (fun k (t, _) ->
          match t with
          | Def (m, x) -> (
            let v = Hashtbl.find st.units m in
            match Hashtbl.find_opt v.defs x with
            | Some d when W.with_module_body ~foreign:v.foreign v.ast.body (fun () -> W.is_module_var d || W.is_module_statement ~first:false d) ->
              Hashtbl.replace u.foreign k ()
            | _ -> ())
          | Mod _ -> ()) u.names) st.order;
  check_register project.register st root;
  drop_tables ~project st;
  let typed_functions = Hashtbl.length Syntax.Twins.wanted in
  let reached = match if !reach_of = typed_functions then !last_reach else None with
    | Some names when !Anys.trial -> fun (u : unit_) -> Option.value (Hashtbl.find_opt names u.pyname) ~default:[]
    | _ ->
      let reached = reach ~register:project.register st root in
      let names = Hashtbl.create 8 in
      List.iter (fun (u : unit_) -> Hashtbl.replace names u.pyname (reached u)) st.order;
      last_reach := (if !Anys.trial then Some names else None); reach_of := typed_functions;
      reached in
  let imports_of (u : unit_) = Hashtbl.fold (fun n (t, _) acc -> match t with Def (m, x) -> (n, (m, x)) :: acc | Mod _ -> acc) u.names [] in
  let flow_units (tree : unit_ -> A.module_) =
    List.map (fun (u : unit_) -> { Flow_base.cname = u.cname; py = u.pyname; path = u.path; display = u.display; ast = tree u; imports = imports_of u;
                                   reachable = reached u; deps = u.deps; root = u == root; std = Stdmods.in_dir u.path || (Enum_twins.is_twin u.pyname && Stdmods.is_std_module (Enum_twins.python_name u.pyname)) }) st.order in
  Flow.loaded := lazy (flow_units (fun u -> u.ast));
  unreached_now := None;
  if constants_passed ~project st then raise Class_consts.Load_again;
  let copied = Hashtbl.length Const_params.copies > 0 in   (* (a function whose calls all call copies of it is no longer called) *)
  let looked_for (u : unit_) = (not !Flow.own_load && Hashtbl.mem Types.mixed_mods u.cname) || (copied && Hashtbl.mem Types.marked_mods u.cname) in
  if List.exists looked_for st.order then begin
    let found = match !last_unreached with
      | Some found when !Anys.trial -> found
      | _ -> unreached_functions ~project ~looked_for st root reached in
    last_unreached := (if !Anys.trial then Some found else None);
    unreached_now := Some found;
    let without = Unreached.without found in
    List.iter (fun (u : unit_) -> if looked_for u then u.ast <- without u.path u.ast) st.order;
    Anys.map_trees without
    ;
    replace_methods ~project st
  end;
  List.iter (fun (u : unit_) ->
      Hashtbl.replace mod_files u.cname u.display;
      Hashtbl.replace Log_calls.places u.cname (u.pyname, u.rel, u.path);
      if u != root && u.pyname <> !main_module then Hashtbl.replace mod_pynames u.cname (Enum_twins.python_name (Syntax.Twins.python_name u.pyname))) st.order;
  let cname_of py = (Hashtbl.find st.units py).cname in
  loads := List.exists (fun (u : unit_) ->
      List.exists (fun (m, name) -> u.pyname = m && List.mem name (reached u)) [ ("importlib", "_import_module"); ("importlib", "_provide"); ("_snakehead_path", "_search_path") ]) st.order;
  Hashtbl.reset Early_reads.open_to_loaded;
  (let rec reach (u : unit_) =
     if not (Hashtbl.mem Early_reads.open_to_loaded u.cname) then begin
       Hashtbl.replace Early_reads.open_to_loaded u.cname ();
       List.iter (fun m -> Option.iter reach (Hashtbl.find_opt st.units m)) u.deps
     end in
   if !loads then List.iter (fun (u : unit_) -> if not (Stdmods.in_dir u.path) && registered project.register u then reach u) st.order);
  shares := List.filter (fun m -> Given_std.has m && not (List.mem m Syntax.Loaded.compiled) && not (List.mem m project.Project.refuse))
      (Given_std.with_kin (List.concat_map (fun (u : unit_) -> if Stdmods.in_dir u.path || made u then [] else u.deps) st.order));
  exports := List.filter_map (fun (u : unit_) ->
      if Stdmods.in_dir u.path || (!loaded <> None && not (in_loaded u.path)) then None
      else
        let shown = in_loaded u.path || registered project.register u in
        let plain n = not (String.exists (fun c -> c = '.' || c = '$') n || String.starts_with ~prefix:"_snk_" n || String.starts_with ~prefix:"_dyncls_" n)
                      && not (!Syntax.Loaded.native && W.is_private n && not (Syntax.Loaded.kept n)) in
        let own = Hashtbl.fold (fun n (d : A.stmt) acc -> if plain n && (in_loaded u.path || not (is_private_in u n)) then (n, Defined (u.cname, n), d.sloc.line) :: acc else acc) u.defs [] in
        let own = if !Context.test_names = None then own
          else Hashtbl.fold (fun n (d : A.stmt) acc -> if plain n && is_private_in u n then (n, Unnamed, d.sloc.line) :: acc else acc) u.defs own in
        let bound = Hashtbl.fold (fun n (t, (l : A.loc)) acc ->
            if not (plain n) || List.exists (fun (k, _, _) -> k = n) own then acc
            else match t with
              | Def (m, x) -> (n, Defined ((Hashtbl.find st.units m).cname, x), l.line) :: acc
              | Mod m -> (n, Module m, l.line) :: acc) u.names [] in
        (* (CPython's module has every name that its top binds, whatever it stands for) *)
        let rest =
          if !Context.test_names = None || !loaded <> None then [] else
            let there = own @ bound and out = ref [] in
            let add n (l : A.loc) = if plain n && not (List.exists (fun (k, _, _) -> k = n) there || List.exists (fun (k, _, _) -> k = n) !out) then out := (n, Unseen, l.line) :: !out in
            let rec target (e : A.expr) = match e.desc with
              | A.Name n -> add n e.loc
              | A.Tuple es | A.List es -> List.iter target es
              | A.Starred e -> target e
              | _ -> () in
            let rec stmt (s : A.stmt) =
              (match s.s with
               | A.Import l -> List.iter (fun (a : A.alias) -> add (Option.value a.asname ~default:(List.hd (String.split_on_char '.' a.aname))) s.sloc) l
               | A.ImportFrom (m, l, _) -> if m <> Some "__future__" then List.iter (fun (a : A.alias) -> if a.aname <> "*" then add (Option.value a.asname ~default:a.aname) s.sloc) l
                 else List.iter (fun (a : A.alias) -> add a.aname s.sloc) l
               | A.FunctionDef f -> add f.fname s.sloc
               | A.ClassDef c -> add c.cname s.sloc
               | A.Assign (ts, _) -> List.iter target ts
               | A.AnnAssign (t, _, Some _, _) | A.For (t, _, _, _) -> target t
               | A.With (items, _) -> List.iter (fun (i : A.withitem) -> Option.iter target i.optional_vars) items
               | _ -> ());
              match s.s with A.FunctionDef _ | A.ClassDef _ -> () | _ -> List.iter (List.iter stmt) (W.blocks s) in
            List.iter stmt u.parsed.body;
            !out in
        let bound = bound @ rest in
        Some { of_module = (if u == root && !loaded = None then "__main__" else u.pyname); in_cpp = u.cname; shown; binds = if shown then List.sort compare (own @ bound) else [] }) st.order;
  (* type inference fills the hints the program leaves out (Infer); the checker then checks the
     filled trees as if the hints were written *)
  Implicit.join_any := Hashtbl.length Types.mixed_mods > 0;
  let snapshot = ref (!next_id, !next_site, Context.pctx.var_count, Context.pctx.generic_count) in
  let fresh = ref true in
  let reset_check () =
    (* each run of the checker starts from the state a first run starts from *)
    if not !fresh then begin
      let id, site, vars, gens = !snapshot in
      next_id := id; next_site := site; Context.pctx.var_count <- vars; Context.pctx.generic_count <- gens;
      reset_by_id (); Effects.runtime_text := [];
      Context.pctx.instances <- []; Hashtbl.reset Types.instance_table; Hashtbl.reset Types.read_only; Hashtbl.reset Syntax.Typing_forms.declared_twice; Hashtbl.reset Context.pctx.module_globals;
      Hashtbl.reset mod_private; Hashtbl.reset nt_order_used; Hashtbl.reset protocol_tvars; Hashtbl.reset pattern_fields; Hashtbl.reset Context.erased; Hashtbl.reset Context.mod_inits;
      Hashtbl.reset Context.overloads; Hashtbl.reset Stubs.cache; Hir.bridges := [];
      Context.match_narrowing := []; Narrow.always_so := []; reset_generic_tables (); Decl.dc_unsafe_hash := []; Decl.dc_kw_only := []; Decl.dc_no_match_args := [];
      Hashtbl.reset Decl.final_methods; Hashtbl.reset Decl.override_methods; Hashtbl.reset Decl.final_classes;
      all_classes := []; ne_defaults := []; attr_checks := []; Check_base.reflect_checks := []; Check_base.field_defaults := []; program_reflects := false; Type_args.reset (); Numeric_args.reset (); Decl.protocol_calls := []; Eq_object.reset (); Closed_world.reset (); Hashtbl.reset exception_sites
    end;
    fresh := false in
  (* each module's source, read once: every run of the checker takes it *)
  let sources = Hashtbl.create 8 in
  let source_of (u : unit_) =
    match Hashtbl.find_opt sources u.path with
    | Some s -> s
    | None ->
      let s = match given_or_made u.path with Some (s, _) -> s | None -> Syntax.Parse.read_file u.path in
      Hashtbl.replace sources u.path s; s in
  let check_all ~(dropped : string list) (asts : H1.Tree.module_ list) =
    incr Syntax.Check_counts.checks;
    if !Anys.imports_asked then raise Anys.Widened;
    reset_check ();
    Anys.start_run ();
    Hashtbl.reset Types.any_defs; Hashtbl.reset Types.hinted_defs; Hashtbl.reset Types.def_params; Hashtbl.reset Types.var_hints; Hashtbl.reset Types.ret_hints; Hashtbl.reset Types.Later_none.sites; Hashtbl.reset Types.hinted_vars; Hashtbl.reset Types.hinted_temps; Types.tuples_made := false;
    (* (the first load with the flow of types asks anew, of what it has not seen to be no tuple) *)
    if !Flow.solved && not !Types.identity_solved then (Types.identity_solved := true; Types.identity_asked := false);
    Hashtbl.reset Types.hinted_rets; Hashtbl.reset Types.hinted_fields;
    Syntax.Diag.reset_warnings ();
    shadow_warnings st;
    Syntax.Implicit_import.warn_unclosed ();
    Syntax.Implicit_import.warn_uncaught ();
    List.iter (fun (file, loc, n) ->
        let saved = !Syntax.Diag.file in
        Syntax.Diag.file := file;
        Syntax.Diag.warn Syntax.Diag.May_diff loc ~hint:"add the module to the program, or its directory to snakehead.toml's paths, to take the import"
          "there is no module %s when the program is compiled, so its except clause runs; CPython runs it only where the module is not installed" n;
        Syntax.Diag.file := saved) !not_there;
    List.iter2 (fun (u : unit_) h1 -> u.h1 <- h1) st.order asts;
    let reachable (u : unit_) = List.filter (fun n -> not (List.mem (u.pyname ^ "." ^ n) dropped)) (reached u) @ Value_classes.added u.cname in
    let imported (u : unit_) = Hashtbl.fold (fun k _ acc -> k :: acc) u.names [] @ Hashtbl.fold (fun k _ acc -> k :: acc) u.aliases [] in
    let checked : (string, module_) Hashtbl.t = Hashtbl.create 8 in
    (* (what a run of the inference need not check again: Unchanged) *)
    let program = lazy (List.map (fun (u : unit_) -> u.h1) st.order) in
    let waiting = lazy (
      let imported = List.concat_map (fun (u : unit_) ->
          Hashtbl.fold (fun local (t, _) acc -> match t with Def (_, n) when n <> local -> (local, n) :: acc | _ -> acc) u.names []) st.order in
      Infer.waiting ~imported (Lazy.force program)) in
    Unchanged.start_check ();
    Init_facts.start_check ();
    let state = [ Hashtbl.length Types.mixed_mods > 0; Hashtbl.length Types.dynamic_mods > 0; Hashtbl.length Types.marked_mods > 0; !Types.identity_asked;
                  !Types.typed_rules; !Syntax.Threads.on; !Implicit.join_any; !Dynamic.late_names; !Anys.upgrading; !Anys.flow_first; !loads ] in
    let dynamic (u : unit_) = List.exists (fun t -> Hashtbl.mem t u.cname) [ Types.mixed_mods; Types.dynamic_mods; Types.marked_mods ] in
    List.iter (fun (u : unit_) ->
        match List.find_opt (List.memq u) cycles with
        | None ->
          Syntax.Diag.file := u.display;
          let bindings = Hashtbl.fold (fun local (t, _) acc ->
              match t with
              | Def (m, x) -> (
                match Hashtbl.find_opt Context.pctx.module_globals (cname_of m) with
                | Some g -> (match Hashtbl.find_opt g x with Some gl -> (local, gl) :: acc | None -> acc)
                | None -> acc)
              | Mod _ -> acc) u.names [] in
          if !Implicit.active then
            Unchanged.note ~path:u.path ~cname:u.cname ~tree:u.h1 ~deps:(List.map cname_of u.deps) ~state ~stored:(bodies_known u ~state)
              ~bodies:(if Hashtbl.length Types.mixed_mods = 0 && Hashtbl.length Types.marked_mods = 0 && Hashtbl.length Types.dynamic_mods = 0 then
                         Some (Lazy.force waiting, Infer.complete (Lazy.force program) u.h1) else None)
              (if dynamic u then None else Some (fun () -> Infer.is_settled (List.map (fun (u : unit_) -> u.h1) st.order) u.h1));
          let m = Check.check_module ~mod_name:u.cname ~file:u.rel ~source:(source_of u) ~stubs:project.stubs
              ~bindings ~reachable:(reachable u) ~root:(u == root) ~imports:(List.map cname_of u.deps) ~imported:(imported u) u.h1 in
          Hashtbl.replace mod_private u.cname m.private_names;
          (match List.assoc_opt u.pyname number_classes with
           | Some n when Stdmods.in_dir u.path ->
             Option.iter (function Context.GClass c -> Types.numeric := !Types.numeric @ [ TClass c ] | _ -> ())
               (Option.bind (Hashtbl.find_opt Context.pctx.module_globals u.cname) (fun g -> Hashtbl.find_opt g n))
           | _ -> ());
          Hashtbl.replace checked u.pyname m
        | Some members when List.memq u members && u == List.nth members (List.length members - 1) ->
          (* an import cycle, once its last module is loaded (every module it imports from
             outside the cycle is checked by then): its modules' phases together *)
          let member (v : unit_) =
            { Check.cm_mod = v.cname; cm_py = v.pyname; cm_file = v.rel; cm_display = v.display; cm_source = source_of v;
              cm_imports_of = Hashtbl.fold (fun local (t, _) acc ->
                  match t with
                  | Def (m, x) ->
                    let final = match Hashtbl.find_opt (Hashtbl.find st.units m).defs x with
                      | Some { s = A.AnnAssign (_, { desc = A.Name "Final"; _ }, _, _); _ } -> true
                      | _ -> false in
                    (local, (cname_of m, m, x, final)) :: acc
                  | Mod _ -> acc) v.names [];
              cm_foreign = Hashtbl.fold (fun k () acc -> k :: acc) v.foreign []; cm_reachable = reachable v; cm_root = v == root;
              cm_imports = List.map cname_of v.deps; cm_imported = imported v; cm_ast = v.h1 } in
          let ms = Check.check_cycle ~stubs:project.stubs (List.map member members) in
          List.iter2 (fun (v : unit_) (m : module_) ->
              Hashtbl.replace mod_private v.cname m.private_names;
              Hashtbl.replace checked v.pyname m) members ms
        | Some _ -> ()) st.order;
    let modules = List.map (fun (u : unit_) -> Hashtbl.find checked u.pyname) st.order in
    (* the instances of generic Protocols, each before what its module defines *)
    let modules = List.map (fun (m : module_) ->
        match List.filter_map (fun (i : Types.protocol_instance) ->
            if i.pcls.cmod = m.mod_name && not (List.exists has_type_var i.pargs) then Some (IClass i.pcls) else None) !Types.protocol_instances with
        | [] -> m
        | is -> { m with items = is @ m.items }) modules in
    if !Implicit.active then begin
      (* (with the solver's hints beside other errors too, which would take a load of their own) *)
      if Hashtbl.length Anys.added = 0 || !Anys.flow_first then Implicit.run_unseen ();
      Implicit.run_postponed ~go_on:(Hashtbl.length Types.mixed_mods > 0) ()
    end;
    Check.recheck_attributes ();
    Decl.check_protocol_calls ();
    Check.recheck_closed_world ();
    Check.check_type_ids ();
    if not (!Implicit.active && !Implicit.settled_some) then Std_uses.check modules;
    if not (!Implicit.active && !Implicit.settled_some) || Hashtbl.length Anys.added > 0 then Anys.finish_run ();
    if !making_units && !Implicit.active then List.iter (record_bodies ~state) st.order;
    modules in
  (* the flow of types over the program (Flow, by flow_units above): its sets are found in the first load, on the trees of ordinary
     modules; its hints go to the inference in the loads that try them (load_program). Not where functions are kept
     that nothing reaches (a host, register=, loaded modules: whole_program) *)
  let as_loaded (u : unit_) = u.ast in
  let own_all p = List.for_all (fun (u : unit_) -> Stdmods.in_dir u.path || Enum_twins.is_twin u.pyname || p u.cname) st.order in
  if Flow.always_late && not !Flow.had_turn && Hashtbl.length Anys.some = 0 && Hashtbl.length Types.marked_mods > 0 then error A.no_loc "SNAKEHEAD_FLOW_LATE";
  let whole () = whole_program ~project st root reached || begin
      if !Dynamic.why then prerr_endline "flow: not solved: the program is not seen whole";
      Flow.had_turn := true;
      false
    end in
  if not !Flow.solved
     && (if !Flow.own_load then own_all (fun c -> Hashtbl.mem Types.mixed_mods c || not (Hashtbl.mem Types.dynamic_mods c))
         else Hashtbl.length Anys.some = 0 && Hashtbl.length Types.marked_mods > 0 && own_all (fun c -> not (Hashtbl.mem Types.dynamic_mods c)))
     && whole () then begin
    Flow.had_turn := true;
    Syntax.Timing.phase "flow" (fun () -> Flow.solve_once (flow_units as_loaded));
    if !Dynamic.why && not !Flow.solved then prerr_endline ("flow: not solved: " ^ Option.value !Flow_solve.why_open ~default:"off");
    if !Type_copies.on && constants_passed ~project st then (Flow.reset (); raise Class_consts.Load_again);
    if Class_copies.found () then (Flow.reset (); raise Class_consts.Load_again);
    if Apart.found (flow_units as_loaded) then (Flow.reset (); raise Class_consts.Load_again);
    if !Type_copies.on && Option.is_some !settled && Flow.first () && !Flow.solved && Flow.worth () then raise Goes_on;
  end;
  if !Flow.own_load && Sys.getenv_opt "SNAKEHEAD_FLOW_SHOW" = None then raise Solver_done;
  Option.iter (fun (file, e) -> absent_read := None; absent_ended := true; Syntax.Diag.file := file; raise e) !absent_read;
  incr Flow.every_load; Types.converted := 0;
  (match Sys.getenv_opt "SNAKEHEAD_FLOW_SHOW" with
   | Some "tree" -> List.iter (fun (u : unit_) -> if not (Stdmods.in_dir u.path) then (print_endline ("# " ^ u.path); List.iter (fun x -> print_endline (Syntax.Dump.stmt x)) u.ast.body)) st.order; exit 0
   | Some _ when not !Anys.trial ->
     (* (the sets, for the tests: tests/flow_test.py) *)
     let units = flow_units as_loaded in
     if not (whole_program ~project st root reached) then prerr_endline "flow: not solved: the program is not seen whole"
     else if !Flow.had_turn && not !Flow.own_load && Hashtbl.length Types.mixed_mods > 0 then prerr_endline "flow: not solved: the load that is made for it ended before it"
     else if Flow_solve.names_computed units then prerr_endline ("flow: not solved: " ^ Option.value !Flow_solve.why_open ~default:"a name may be computed")
     else (match Flow_solve.solve units with () -> Flow_solve.show () | exception Unreached.Open what -> prerr_endline ("flow: not solved: " ^ what));
     exit 0
   | _ -> ());
  let record_path = match !Infer.record_file with
    | Some f -> f
    | None -> Infer.default_record ~pfile:project.pfile ~root_dir:(let _, d, _, _, _, _ = root_of source in d) in
  Infer.record_used := Some record_path;
  Infer.record_written := Some (match !Infer.record_file with Some f -> f | None -> Infer.written_record record_path);
  let record = Infer.Record.read record_path in
  (* the trees without the hints that are inferred again; the inference and the checker have H1 of them, made once for a load, and the
     flow of types reads them as they are *)
  let source_trees = Hashtbl.create 8 in
  List.iter (fun (u : unit_) -> Hashtbl.replace source_trees u.cname (Infer.Record.strip record u.path u.ast)) st.order;
  let source_tree (u : unit_) = Hashtbl.find source_trees u.cname in
  let units = List.map (fun (u : unit_) ->
      { Infer.py = u.pyname; cname = u.cname; display = u.display; path = u.path; ast = H1.Lower.module_ (source_tree u); reachable = reached u; root = u == root; registered = (if registered project.register u then List.filter (fun n -> not (is_private_in u n)) (reached u) else []);
        imports = imports_of u }) st.order in
  let flow () =
    if not (!Anys.upgrading || !Flow.all_names) then ([], [])
    else begin
      let fns, vars = Flow.hints (flow_units source_tree) in
      (List.map (fun (h : Flow.fn_hint) -> (h.fu, h.floc, h.params, h.ret)) fns, List.map (fun (h : Flow.var_hint) -> (h.vu, h.vloc, h.target, h.hint)) vars)
    end in
  Value_classes.current := Value_classes.nothing;
  let inferred, units = Syntax.Timing.phase "infer" (fun () ->
      Infer.run ~stubs:project.stubs ~flow ~check:(fun asts -> ignore (check_all ~dropped:[] asts)) units) in
  Infer.last := Some inferred;
  more_copies := (fun () -> Type_copies.note_wanted inferred; Hashtbl.length Type_copies.wanted > 0 && begin
      (* (Const_params reads the syntax tree: of what was checked, with its hints) *)
      List.iter (fun (u : unit_) -> u.ast <- H1.Lower.back_module u.h1) st.order;
      constants_passed ~project st
    end);
  if Infer.keep_cached inferred || Syntax.Memo.refuse_asked () then raise Class_consts.Load_again;
  (* the unannotated functions never called (D7) are not compiled *)
  let dropped = List.concat_map (fun (u : Infer.unit_in) ->
      List.filter_map (fun (s : H1.Tree.stmt) -> match s.s with
          | H1.Tree.FunctionDef f when List.mem (u.cname, s.sloc) inferred.dropped -> Some (u.py ^ "." ^ f.fname)
          | _ -> None) u.ast.body) units in
  (* the ordinary classes held by value: none in the first check, which finds them (Value_classes) *)
  let by_value = Value_classes.current in
  let split = ref Split_objects.nothing in
  let tree (u : Infer.unit_in) = Value_classes.rewrite !by_value (Split_objects.rewrite !split { cname = u.cname; ast = Infer.apply inferred u }) in
  (* a function whose hints have several forms is written in its first; where the checker
     rejects it inside the function, in the next *)
  let rec attempt () =
    let moved = ref [] in
    Anys.next_form := Infer.retry_later inferred moved;
    try check_all ~dropped (List.map tree units) with
    | Anys.Another_form -> attempt ()
    | Syntax.Diag.Error (l, _) as ex ->
      if !moved <> [] || Infer.retry_at inferred ~file:!Syntax.Diag.file l then attempt () else raise ex in
  let checked () =
    let modules = Syntax.Timing.phase "check" attempt in
    type_only_guards (List.combine st.order modules);
    if cycles <> [] then Syntax.Timing.phase "cycle guards" (fun () -> cycle_guards st cycles (List.combine st.order modules));
    let p = Real_loops.settle { name = prog_name; root = List.nth modules (List.length modules - 1); modules } in
    Check_base.check_field_defaults ();
    Hold.unseen_classes := !loaded <> None || !loads || !Library_apart.building;
    Hold.program p;
    if !Library_apart.building then Library_apart.all_traits ();
    Syntax.Timing.phase "analyses" (fun () -> Passes.analyse ~trial:!Anys.trial p);
    p in
  let p = checked () in
  (* why the compiler does not see all that may be done with an object *)
  let module V = Value_classes in
  let unseen =
    let dynamic = Hashtbl.fold (fun m () acc -> Option.value (Hashtbl.find_opt mod_pynames m) ~default:m :: acc) Types.dynamic_mods []
                  @ Hashtbl.fold (fun m _ acc -> Option.value (Hashtbl.find_opt mod_pynames m) ~default:m :: acc) Types.mixed_mods [] in
    let shown = List.filter (fun m -> m.[0] <> '_') (List.sort_uniq compare dynamic) in
    if V.setting () = Some "off" then Some "SNAKEHEAD_VALUE_CLASSES=off"
    else if Project.has_host project || project.register <> Project.Reg_none then Some "the program has a host"
    else if dynamic <> [] then Some ("the program has dynamic code (" ^ String.concat ", " shown ^ ")")
    else None in
  let seen_whole = !V.enabled && (not !Anys.trial) && unseen = None in
  V.off := unseen;
  V.report := [];
  let p =
    if not seen_whole then p
    else begin
      let trees = List.map (fun (u : unit_) -> { Value_classes.cname = u.cname; ast = u.h1 }) st.order in
      let choose based = Syntax.Timing.phase "value classes" (fun () ->
          Value_classes.choose ~based p trees) in
      let plan = choose true in
      let apart (plan : Value_classes.plan) = if Sys.getenv_opt "SNAKEHEAD_SPLIT_OBJECTS" = Some "off" then Split_objects.nothing else Split_objects.choose p trees plan.names in
      let parts = apart plan in
      if Sys.getenv_opt "SNAKEHEAD_SPLIT_OBJECTS" = Some "show" then List.iter prerr_endline (Split_objects.lines parts);
      if plan.names = [] && Split_objects.is_empty parts then p
      else begin
        (* checked again with them; what the program is warned for is the first check's *)
        let warnings = !Syntax.Diag.warnings and file = !Syntax.Diag.file in
        let checked_with ?(parts = Split_objects.nothing) plan =
          by_value := plan;
          split := parts;
          (* (numbered on from the check before: the analyses keep tables by these numbers) *)
          let _, _, _, gens = !snapshot in
          snapshot := (!next_id, !next_site, Context.pctx.var_count, gens);
          checked () in
        (* (one that fails: without the objects taken apart, without the classes that have a base, then without any) *)
        let rec tried ?(parts = Split_objects.nothing) (plan : Value_classes.plan) = match checked_with ~parts plan with
          | p -> p
          | exception ((Syntax.Diag.Error _ | Failure _) as e) when Value_classes.setting () <> Some "check" ->
            Syntax.Diag.file := file;
            if not (Split_objects.is_empty parts) then tried plan else
            let rest = if plan.based = [] then Value_classes.nothing else choose false in
            if rest.names <> [] then tried rest
            else begin
              Value_classes.gave_up (match e with Syntax.Diag.Error (_, m) | Failure m -> m | _ -> "");
              checked_with Value_classes.nothing
            end in
        let p = tried ~parts plan in
        Syntax.Diag.warnings := warnings;
        p
      end
    end in
  let root_m = p.root in
  Anys.finish_run ();
  enter_mod root_m.mod_name;
  p

(* In a program that loads modules, the hints that say the items of a list, in its own dynamic code (Dropped_hints.without_lists). Asked after each
   load: whether it loads any is known then *)
let drop_lists (passed : (program, exn) result) =
  let own (u : unit_) =
    not (Stdmods.in_dir u.path) && not (made u) && (List.mem u.path !Dynamic.forced || Hashtbl.mem Anys.some u.path || Hashtbl.mem Anys.whole u.path || Hashtbl.mem Types.marked_mods u.cname) in
  let ask goes =
    Hashtbl.fold (fun _ (u : unit_) any ->
        if not (Stdmods.in_dir u.path) then Dropped_hints.note_properties u.parsed;
        (own u && begin
            let globals = Hashtbl.find_opt Context.pctx.module_globals u.cname in
            let alias n = match Option.bind globals (fun g -> Hashtbl.find_opt g n) with Some (Context.GAlias t) -> Some t | _ -> None in
            Dropped_hints.without_lists u.path ~alias ~goes u.parsed
          end) || any) !all_units false in
  not !Dropped_hints.keep_lists && !loaded = None && (match passed with Ok _ -> !loads | Error _ -> may_load ())
  && begin
    Dropped_hints.any_lists := false;
    (* (asked first for whether there are such hints, and whose they are) *)
    let gone = ask (fun _ -> false) in
    (* (those that python mode left out: what they say of lists is used from now on) *)
    let said = Result.is_ok passed && not !Dropped_hints.expecting && Hashtbl.length Dropped_hints.said > 0 in
    if said then (Dropped_hints.expecting := true; Dropped_hints.lists_dropped := true);
    said || gone || !Dropped_hints.any_lists && (match passed with
        | _ when !Dropped_hints.all_lists -> ask (fun _ -> true)
        | Error e ->
          let at = (match e with Syntax.Diag.Error (l, m) -> [ (!Syntax.Diag.file, l, m) ] | _ -> []) @ List.map (fun (f, l, m, _) -> (f, l, m)) !Anys.failures in
          List.fold_left (fun any (f, l, m) -> Dropped_hints.drop_at f l m || any) false at
        | Ok p -> ask (Dropped_hints.shown ~file_of:path_of_module ~given:(exported_types ()) ~named:(exported_places ()) p))
  end
  && begin
    (* (a module that passed as an ordinary one is dynamic code from now on, where hints are left out) *)
    Hashtbl.iter (fun _ path -> if Hashtbl.fold (fun (p, _) _ any -> any || p = path) Dropped_hints.dropped false then Hashtbl.replace Anys.some path ()) Anys.marked;
    true
  end

(* What the program before this one left. Gives the next numbers of a statement, of a site and of a variable *)
let forget_last_program (project : Project.t) source =
  Wider_hints.told := false;
  Hashtbl.reset Whose.no_proof; Types.Later_none.reset (); Types.param_asked := false;
  Anys.reset (); Hashtbl.reset Context.wanted_names; Hashtbl.reset Types.wanted_bridges; Late_fields.reset (); Dropped_hints.reset ();
  Module_values.reset (); Syntax.Memo.reset (); Syntax.Module_stores.reset (); Typed_loops.reset (); Types.typed_rules := false;
  Types.typed_takes := false; Types.identity_asked := false; Types.identity_solved := false;
  Check.same_name := None;
  Flow.reset (); Anys.upgrading := false; Flow.every_load := !extra_loads; extra_loads := 0;
  Flow.all_names := false; Anys.flow_first := false; Flow.own_load := false; Flow.had_turn := false;
  Project.main_path := (let path, _, _, _, _, _ = root_of source in path);
  Hashtbl.reset Dynamic.gives_more; Syntax.Docs.asked := false; Hashtbl.reset Class_consts.stored_hinted; Dynamic.forget_given ();
  Hashtbl.reset Dynamic.hooked; Hashtbl.reset Dynamic.hook_facts; Dynamic.found_more := false; Const_params.reset (); Type_copies.reset ();
  Apart.reset (); if not !Class_copies.barred then Class_copies.reset (); Hashtbl.reset Dynamic.unordered;
  let ids = (!next_id, !next_site, Context.pctx.var_count) in
  if not !Type_copies.on then settled := None;
  Pools.on := false;
  Library_store.start ~files:(Project.has_files project)
    ~ordinary:(!loaded = None && not !Dynamic.late_names && !Dynamic.forced = [] && !Context.test_names = None
               && not !Class_consts.all_plain && not !Class_consts.open_ended && not !Library_apart.building && !Library_apart.whole = []);
  forget_sources (); Unchanged.reset (); Hashtbl.reset kept_units; last_reach := None; last_unreached := None;
  Hashtbl.reset Types.hinted_sites; Hashtbl.reset Types.field_hints;
  Syntax.Str_results.forget (); Hashtbl.reset Syntax.Own_member.names; Hashtbl.reset Syntax.Own_member.sought;
  Hashtbl.reset Syntax.Several_bases.exported; Syntax.Class_facts.asked := false; Syntax.Class_facts.at_prompt := !Dynamic.late_names;
  Hashtbl.reset Syntax.Descriptors.known; Hashtbl.reset Syntax.Descriptors.makers; Syntax.Attribute_hooks.forget ();
  Hashtbl.reset Syntax.Descriptors.stored; Hashtbl.reset Syntax.Several_bases.unions;
  ids

(* The loads of a program, one after another (load_until_settled) *)
type rounds = {
  project : Project.t;  (** the program's snakehead.toml *)
  source : string;  (** the program's file *)
  runs : int ref;  (** how many there were *)
  late_known : bool ref;  (** whether the names that are assigned late are known *)
  turned_order : bool ref;  (** whether the program is loaded in the turned order: the solver of the flow of types first, then the inference *)
  fell_back : bool ref;  (** whether what the solver says was given up *)
  hints_wait : bool ref;  (** whether the solver's hints come into the next load: the first is that of an ordinary program, which is the same with the marker as without where it passes (SPEC.md 3.2) *)
  laid_back : int ref;  (** how many names lost the hint that the solver gave them *)
  waves : int ref;  (** ... in how many loads *)
}

(* A loop that cannot be written twice (Typed_loops), told where it is asked why *)
let loop_refused (rounds : rounds) (l : A.loc) m = if !Dynamic.why then prerr_endline (Printf.sprintf "%d line %d: this loop is written once, for: %s" !(rounds.runs) l.line m)

(* Whether the hint that a failure is about is dropped, as its type cannot be made *)
let drop_hint (rounds : rounds) ((file, (l : A.loc), m, (_ : Anys.blamed option)) as f) =
  let { runs; _ } = rounds in
  let any = Dropped_hints.unmade f || Dropped_hints.unreadable f in
  if any && !Dynamic.why then prerr_endline (Printf.sprintf "%d %s:%d:%d: a hint dropped, for: %s" !runs file l.line (l.col + 1) m);
  any

(* ... and those of them that a name has which gives its list to typed code, which would make a copy of a list of dynamic code *)
let lists_back p =
  let back = Dropped_hints.given_to_typed ~file_of:path_of_module p in
  back && !Dropped_hints.lists_dropped

(* whether the statement of a failure, or its message, speaks of an attribute `.f` *)
let speaks (file, (l : A.loc), m, _) f =
  let l = A.written l in
  Late_fields.text_speaks m f || Hashtbl.fold (fun _ (d, (t : A.module_)) any -> any || (d = file && Late_fields.statement_speaks t l f)) Anys.trees false

(* In the turned order: whether the names with the solver's hint that the error [e] is about have lost it *)
let lay_back (rounds : rounds) e =
  let { laid_back; waves; _ } = rounds in
  !Flow.all_names && begin
    let blamed = List.sort_uniq compare (List.filter (Hashtbl.mem Flow.live) !Anys.flow_blamed) in
    if !Dynamic.why && blamed <> [] then
      prerr_endline (Printf.sprintf "flow first: %s; without their hint: %s"
                       (match e with Some (Syntax.Diag.Error (l, m)) -> Printf.sprintf "%s:%d: %s" !Syntax.Diag.file l.line m | Some e -> Printexc.to_string e | None -> "the load passed")
                       (String.concat ", " (List.map Anys.text blamed)));
    List.iter (fun k -> Hashtbl.replace Flow.rejected k (); Hashtbl.remove Flow.live k; incr laid_back) blamed;
    let later = List.sort_uniq compare (List.filter (Hashtbl.mem Flow.live) !Anys.flow_postponed) in
    if !Dynamic.why && later <> [] then prerr_endline ("flow first: an Any reaches them, tried again at the end: " ^ String.concat ", " (List.map Anys.text later));
    List.iter (fun k -> Hashtbl.replace Flow.postponed k (); Hashtbl.remove Flow.live k) later;
    if blamed <> [] || later <> [] then (incr waves; if !waves > Flow.waves then raise Turned_gave_up);
    blamed <> [] || later <> []
  end

(* Whether the last load asks for what type parameters stand for to be Anys *)
let param_asked () = !Types.param_asked && begin
    Types.param_asked := false;
    Hashtbl.length Anys.marked > 0 && (Hashtbl.iter (fun _ path -> Hashtbl.replace Anys.some path ()) Anys.marked; true)
  end

(* Whether the last load asks for another, in which a None is known to come *)
let later_none () =
  let some = !Types.Later_none.asked || !Wider_hints.asked in
  if !Dynamic.why && !Wider_hints.asked then prerr_endline (Printf.sprintf "%d hints that None comes to" (Hashtbl.length Wider_hints.known));
  Types.Later_none.asked := false; Wider_hints.asked := false; some

(* A load, and those that it asks for, until the program passes or fails for good *)
let rec go (rounds : rounds) again =
  let { project; source; runs; late_known; hints_wait; _ } = rounds in
  (* (another form of a standard module: other functions are reached) *)
  if Hashtbl.length Anys.std_added > 0 then (last_reach := None; last_unreached := None);
  Infer.notes := []; Infer.dynamic_notes := []; Anys.failures := []; Anys.start_round (); Anys.imports_asked := false;
  Anys.flow_blamed := []; Anys.flow_failed := false; Anys.flow_postponed := [];
  incr runs;
  (* (with the solver's hints an error seldom spreads further than its own names) *)
  Anys.coarse := !runs > (if !Flow.all_names then 60 else 30);
  Typed_loops.dropped := false; Module_values.start_load ();
  Late_fields.start_run (); absent_read := None; absent_ended := false;
  let as_before = Anys.kept () in
  let once_more () = as_before (); last_reach := None; last_unreached := None in
  match load_program_once ~first:(!runs = 1) ~again ~project source with
  (* (the solver's own load ended before it: it is done without) *)
  | exception ((Syntax.Diag.Error _ | Failure _ | Anys.Widened | Not_found | Invalid_argument _) as e) when !Flow.own_load ->
    if !Dynamic.why then
      prerr_endline ("flow: not solved, its own load ended before it: " ^ (match e with Syntax.Diag.Error (l, m) -> Printf.sprintf "%s:%d: %s" !Syntax.Diag.file l.line m | e -> Printexc.to_string e));
    Flow.own_load := false;
    once_more ();
    go rounds false
  | exception (Syntax.Diag.Error _ | Failure _ | Anys.Widened) when Syntax.Memo.refuse_asked () -> go rounds true
  (* (a standard module is dynamic code's from now on: what this load found of names was of the other form) *)
  | exception (Syntax.Diag.Error _ | Failure _ | Anys.Widened) when Hashtbl.length Anys.std_added > 0 -> once_more (); go rounds false
  | p when drop_lists (Ok p) -> once_more (); go rounds false
  | exception ((Syntax.Diag.Error _ | Failure _ | Anys.Widened) as e) when drop_lists (Error e) -> once_more (); go rounds false
  | p when !Dropped_hints.lists_dropped && lists_back p -> once_more (); go rounds false
  | _ when lay_back rounds None -> go rounds false
  | exception ((Syntax.Diag.Error _ | Failure _ | Anys.Widened) as e) when lay_back rounds (Some e) -> go rounds false
  | exception Goes_on ->
    hints_wait := false; Flow.all_names := true; Anys.flow_first := true;
    once_more ();
    Option.iter go_on_from !settled;
    Anys.trial := true;
    go rounds false
  | exception Solver_done ->
    Flow.own_load := false;
    if !hints_wait && !Flow.solved then begin
      hints_wait := false;
      if Flow.worth () then (Flow.all_names := true; Anys.flow_first := true)
      else if Apart.any () then raise Turned_gave_up
      else Flow.gave_up := true
    end;
    once_more ();
    go rounds false
  (* (what was one name for a field and a method are two in the next) *)
  (* (a class of several bases that another module may read: Syntax.Several_bases) *)
  | exception Syntax.Several_bases.Load_again -> go rounds again
  | _ when !Syntax.Own_member.found -> Check.same_name := None; go rounds true
  | exception (Syntax.Diag.Error _ | Failure _) when !Syntax.Own_member.found -> Check.same_name := None; go rounds true
  | exception (Module_values.Load_again | Syntax.Diag.Error _ | Failure _ | Anys.Widened) when Module_values.again () -> go rounds true
  | exception Syntax.Diag.Error (l, m) when Module_values.refuse l m -> go rounds true
  | exception Anys.Widened when List.fold_left (fun any (_, l, m, _) -> Module_values.refuse l m || any) false !Anys.failures -> go rounds true
  | _ when !Typed_loops.dropped -> go rounds again
  (* (what the load found of other names may be of a local's type that is too narrow: Types.Later_none) *)
  | _ when later_none () -> once_more (); go rounds again
  | exception (Syntax.Diag.Error _ | Failure _ | Anys.Widened) when later_none () -> once_more (); go rounds again
  | exception (Syntax.Diag.Error _ | Failure _ | Anys.Widened) when param_asked () -> once_more (); go rounds false
  | _ when Late_fields.more Anys.trees ->
    (* (all of those that the program without the copies had. Not sooner: a load that ends early sees no call of a method of an object in one) *)
    if !Type_copies.on && not !late_known then (late_known := true; Option.iter (fun s -> s.s_late ()) !settled);
    once_more (); go rounds false
  | p ->
    if Hashtbl.length Anys.some > 0 && (dynamic_copies (); let given = lists_handed_out p in Anys.close () || given) then (Anys.trial := true; go rounds false)
    else if later_none () then (once_more (); go rounds again)
    (* (... and the parameters with the solver's hint that a call by name reaches, which does not convert to their type. A field
       set by its name tests the value) *)
    else if (Anys.flow_postponed := List.filter (function Anys.Local _ -> true | Anys.Field x -> Hashtbl.mem Anys.remade x | _ -> false) !Anys.flow_postponed; lay_back rounds None) then go rounds false
    else if !Anys.trial then (Anys.trial := false; go rounds false)
    else if !Anys.imports_asked then go rounds false   (* (the program asks for an identity: Types.note_identity) *)
    else if Whose.disproved () then go rounds false
    else p
  | exception Class_consts.Load_again ->
    (* (with fewer copies other functions are called: what was reached is asked again) *)
    if !Const_params.forgotten then (Const_params.forgotten := false; Anys.trial := false; last_reach := None; last_unreached := None);
    (* (what makes slice objects is reached from now on) *)
    if Class_consts.slices_asked () then (last_reach := None; last_unreached := None);
    go rounds true
  (* (every copy with an error goes at once) *)
  | exception Anys.Widened when List.fold_left (fun any (_, l, m, _) -> (Typed_loops.refuse l && (loop_refused rounds l m; true)) || any) false !Anys.failures -> go rounds again
  | exception Syntax.Diag.Error (l, m) when Typed_loops.refuse l -> loop_refused rounds l m; go rounds again
  | exception (Syntax.Diag.Error _ | Failure _ | Anys.Widened) when !Typed_loops.dropped -> go rounds again
  | exception Anys.Widened when !Anys.imports_asked && !Anys.failures = [] && Hashtbl.length Anys.added = 0 -> go rounds false
  | exception Pools.Load_again -> forget_sources (); Hashtbl.reset kept_units; go rounds again
  | exception ((Syntax.Diag.Error _ | Failure _ | Anys.Widened) as e)
    when not !Types.typed_rules && (Hashtbl.length Types.marked_mods > 0 || Hashtbl.fold (fun p () any -> any || not (Hashtbl.mem Anys.whole p)) Anys.some false) ->
    (match e with
     | Syntax.Diag.Error (l, m) -> Anys.fail !Syntax.Diag.file l m
     | Failure m -> Anys.fail "" A.no_loc m
     | _ -> ());
    if Const_params.failures (List.map (fun (f, l, m, _) -> (f, l, m)) !Anys.failures) then begin
      Const_params.forgotten := false; last_reach := None; last_unreached := None;
      go rounds true
    end else
    if Late_fields.rejects speaks (List.rev !Anys.failures)
       (* (an error that is about none of them would only come again: it is looked at now, and they are declared in the next load) *)
       || (Late_fields.more Anys.trees && (e = Anys.Widened || List.compare_length_with !Anys.failures 1 <> 0 || List.exists (fun f -> List.exists (fun x -> speaks x f) !Anys.failures) !Late_fields.found_now)) then begin
      once_more ();
      go rounds false
    end else
    (* (an error before the flow of types had its turn: it has it in a load of its own, of dynamic code's trees as they are written) *)
    if Hashtbl.length Anys.some = 0 && Hashtbl.length Anys.marked > 0 && not (!Flow.solved || !Flow.open_ || !Flow.had_turn || Flow.off ()) then begin
      if !Dynamic.why then
        List.iter (fun (f, (l : A.loc), m, _) -> prerr_endline (Printf.sprintf "flow: asked in the next load, this one ended before it: %s:%d:%d: %s" f l.line (l.col + 1) m)) (List.rev !Anys.failures);
      Flow.had_turn := true; Flow.own_load := true;
      Hashtbl.iter (fun _ path -> Hashtbl.replace Anys.some path ()) Anys.marked;
      once_more ();
      go rounds false
    end else
    (* (where the solver has few hints the present order goes on from here: its first load is this one) *)
    let turned = !hints_wait && !Flow.solved && begin
        hints_wait := false;
        if !Dynamic.why then
          List.iter (fun (f, (l : A.loc), m, _) -> prerr_endline (Printf.sprintf "%s:%d:%d: not an ordinary program: %s" f l.line (l.col + 1) m)) (List.rev !Anys.failures);
        Flow.worth () || begin
          if Apart.any () then raise Turned_gave_up;
          Flow.gave_up := true;
          false
        end
      end in
    if turned then begin
      Flow.all_names := true; Anys.flow_first := true;
      (* (it reads a name that is not there, which only dynamic code may) *)
      if !absent_ended then Hashtbl.iter (fun _ path -> Hashtbl.replace Anys.some path ()) Anys.marked;
      once_more ();
      go rounds false
    end else
    let failures = Anys.first (List.rev !Anys.failures) in
    if List.fold_left (fun any f -> drop_hint rounds f || any) false failures then go rounds false else begin
    if !Dynamic.why then
      List.iter (fun (f, (l : A.loc), m, _) -> prerr_endline (Printf.sprintf "%d %s:%d:%d: Anys, for: %s" !runs f l.line (l.col + 1) m)) failures;
    (* (all of them at once: an Any of one reaches the others) *)
    let ordinary = Hashtbl.length Anys.marked > 0 in
    Hashtbl.iter (fun _ path -> Hashtbl.replace Anys.some path ()) Anys.marked;
    let widened = Hashtbl.length Anys.added > 0 || Hashtbl.length Anys.std_added > 0 || !Anys.imports_asked in
    let widened = List.fold_left (fun any f -> Anys.widen f || any) widened failures in
    if Hashtbl.length Anys.std_added > 0 then (once_more (); go rounds false) else begin
    if e = Anys.Widened then (dynamic_copies (); ignore (Anys.close ()));
    (* (what fails is of an ordinary module, or known no better) *)
    if not (ordinary || widened) || !runs > 200 then ignore (Anys.all_of_them "(no name to add)");
    (* (the order with the solver first is given up for that: now, and not after the loads that it still takes) *)
    if !Flow.all_names && Hashtbl.fold (fun path () any -> any || not (Stdmods.in_dir path)) Anys.whole false then raise Turned_gave_up;
    Anys.trial := Hashtbl.length Anys.some > Hashtbl.length Anys.whole;
    ignore (lay_back rounds None);
    go rounds false
    end
    end
  (* (with every name an Any, a hint that cannot be made is left: without it types are looked for again) *)
  | exception (Syntax.Diag.Error (l, m) as e) when not !Types.typed_rules && Hashtbl.length Anys.whole > 0 ->
    let f = (!Syntax.Diag.file, l, m, None) in
    if drop_hint rounds f || (!Dropped_hints.any_lists && not !Dropped_hints.keep_lists && Dropped_hints.drop_at ~any:true !Syntax.Diag.file l m) then begin
      let paths = Hashtbl.fold (fun p () acc -> p :: acc) Anys.whole [] in
      Anys.reset_names ();
      List.iter (fun p -> if not (Stdmods.in_dir p) then Hashtbl.replace Anys.some p ()) paths;
      go rounds false
    end else raise e

(* the functions without hints that nothing calls (D7) *)
let never_called () =
  let file = !Syntax.Diag.file in
  List.iter (fun (display, loc, name) ->
      Syntax.Diag.file := display;
      Syntax.Diag.warn Syntax.Diag.Never_called loc ~hint:"add hints to its parameters, or call it"
        "nothing in the program calls %s, so its types are not inferred and it is not compiled" name) !Infer.notes;
  Infer.notes := [];
  Syntax.Diag.file := file

(* What a program that passed is warned of, and the reports that are asked for *)
let report (rounds : rounds) ?(kept = true) p =
  let { source; _ } = rounds in
  if Sys.getenv_opt "SNAKEHEAD_FLOW_STATS" <> None then prerr_endline (Printf.sprintf "loads: %d, names that are Anys: %d, Anys read as proved: %d" !Flow.every_load (Hashtbl.length Anys.names) !Types.converted);
  never_called ();
  let left_out = List.map (fun (display, loc, name) -> (display, loc, name, false)) !Infer.dynamic_notes @ (match !unreached_now with
      | None -> []
      | Some found -> List.concat_map (fun (m : module_) ->
          match Hashtbl.find_opt Log_calls.places m.mod_name, Hashtbl.find_opt mod_files m.mod_name with
          | Some (_, _, path), Some display when Project.own_module path ->
            List.map (fun (loc, name) -> (display, loc, name, true)) (Unreached.left_out found path (Syntax.Mangle.module_ (Syntax.Parse.module_ m.source)))
          | _ -> []) p.modules) in
  let of_hints tag = List.mem tag Syntax.Plain_hints.of_hints in
  let look () = let reported = Untyped.warn ~left_out p in Hint_conflicts.check p; Unchecked.warn ~reported p in
  if !Syntax.Plain_hints.looking then begin
    look ();
    (* (one that was loaded before has had its say: load_as_hinted) *)
    if not !Syntax.Diag.said then Syntax.Plain_hints.found := Some (List.filter (fun (w : Syntax.Diag.warning) -> of_hints w.wtag) !Syntax.Diag.warnings,
                                      List.filter (fun (_, (i : Syntax.Diag.ignore_)) -> of_hints i.itag) (judged_ignores p))
  end else begin
    let judged = match !Syntax.Plain_hints.found with
      | Some (ws, ignores) when !Syntax.Plain_hints.on ->
        Hint_conflicts.check p;
        Syntax.Diag.warnings := ws @ !Syntax.Diag.warnings;
        ignores @ List.filter (fun (_, (i : Syntax.Diag.ignore_)) -> not (of_hints i.itag)) (judged_ignores p)
      | _ -> look (); judged_ignores p in
    Wider_hints.told := true;
    Syntax.Diag.flush_warnings ~judged ~default:source ();
    Wider_hints.told := false   (* (a try that passed may be given up for another: together) *)
  end;
  if kept && Hashtbl.length Types.dynamic_mods > 0 then !lend p;
  if Lazy.force Syntax.Check_counts.enabled then Syntax.Check_counts.report ();
  p

(* (one name for a field and a method stays an error with every name an Any, which may fail for that sooner) *)
let fail e = match !Check.same_name with
  | Some (file, loc, msg) -> Syntax.Diag.file := file; raise (Syntax.Diag.Error (loc, msg))
  | None -> raise e

(* The names that are Anys now and for which the flow of types has one type are tried without their Any, in
   loads of their own: one that passes with nothing new in the set keeps them typed. A name that an error of such
   a load is about is an Any again in the next; an error about none of them makes all of them Anys again, as
   they were (Flow; docs/design/flow-types.md, 4). *)
(* (in the turned order the load before the tries had the solver's hints) *)
let as_it_was (rounds : rounds) () =
  let { fell_back; _ } = rounds in
  fell_back := true;
  if not (Flow.first ()) || Flow.off () then go rounds false
  else (Flow.all_names := true; Anys.flow_first := true;
        Fun.protect ~finally:(fun () -> Flow.all_names := false; Anys.flow_first := false) (fun () -> go rounds false))

(* Whether a module of the program's own has an Any for every name *)
let whole_any () = Hashtbl.fold (fun path () any -> any || not (Stdmods.in_dir path)) Anys.whole false

(* Loads with the names that are Anys typed as the solver has them, up to [tries] *)
let rec try_typed (rounds : rounds) tries p =
  let { project; source; runs; _ } = rounds in
  (* (not after so many loads: few names are left that it could type) *)
  let tried = if tries > Flow.rounds || !runs > 30 then [] else Hashtbl.fold (fun k () acc -> if Hashtbl.mem Flow.live k || Flow.candidate k then k :: acc else acc)
        (let t = Hashtbl.copy Anys.names in Hashtbl.iter (fun k () -> Hashtbl.replace t k ()) Flow.live; t) [] in
  let tried = if tries > Flow.rounds || !runs > 30 then tried else tried @ List.filter (fun k -> not (List.mem k tried)) (Flow.tuple_fields ()) in
  let tried = List.filter (fun k -> not (Hashtbl.mem Flow.support k) || Hashtbl.mem Flow.live k) tried in
  let tried = List.filter (fun k -> not (Hashtbl.mem Flow.rejected k)) tried in
  (* (with them, the parameters of the classes' __init__ that have no hint: Flow.supporting) *)
  let tried = if List.for_all (Hashtbl.mem Flow.support) tried then [] else begin
      let more = List.filter (fun k -> not (List.mem k tried)) (Flow.supporting ()) in
      List.iter (fun k -> Hashtbl.replace Flow.support k ()) more;
      tried @ more
    end in
  Hashtbl.reset Flow.live;
  if !Dynamic.why && tries = 0 then
    prerr_endline ("flow: no type for: " ^ String.concat ", " (Hashtbl.fold (fun k () acc -> if List.mem k tried then acc else Anys.text k :: acc) Anys.names []));
  (* (none is left: the load that counts is the one before the tries, done again) *)
  if tried = [] then (if tries = 0 then p else as_it_was rounds ())
  else begin
    let stats = Sys.getenv_opt "SNAKEHEAD_FLOW_STATS" <> None in
    List.iter (fun k -> Hashtbl.replace Flow.live k (); Hashtbl.remove Anys.names k) tried;
    let back ks = List.iter (fun k ->
        if not (Hashtbl.mem Flow.support k) then Hashtbl.replace Anys.names k ();
        Hashtbl.replace Flow.rejected k (); Hashtbl.remove Flow.live k) ks in
    Infer.notes := []; Infer.dynamic_notes := []; Anys.failures := []; Anys.start_round (); Anys.imports_asked := false;
    Anys.flow_blamed := []; Anys.flow_failed := false; Typed_loops.dropped := false;
    Anys.upgrading := true; incr Flow.loads;
    let rec load again n =
      match load_program_once ~first:false ~again ~project source with
      | p ->
        if Hashtbl.length Anys.some > 0 then (dynamic_copies (); ignore (Anys.close ()));
        if later_none () && n < 12 then load false (n + 1) else
        if !Typed_loops.dropped || !Anys.flow_failed || !Anys.flow_blamed <> [] then None
        (* (the program asks for an identity, a proof of who has an attribute fell: the same load again, as go has it) *)
        else if n < 4 && (!Anys.imports_asked || Whose.disproved ()) then (Anys.imports_asked := false; load false (n + 1))
        else if !Anys.imports_asked || Whose.disproved () then None
        else Some p
      | exception (Syntax.Diag.Error _ | Failure _ | Anys.Widened) when n < 12 && later_none () ->
        Anys.failures := []; Anys.flow_blamed := []; Anys.flow_failed := false;
        load false (n + 1)
      (* (a class that a hint names is imported for the types alone, and a class's constant is moved: the same load again) *)
      | exception Anys.Widened when n < 4 && !Anys.imports_asked && !Anys.failures = [] && not !Anys.flow_failed && !Anys.flow_blamed = [] ->
        Anys.imports_asked := false; load false (n + 1)
      | exception Class_consts.Load_again when n < 4 ->
        if !Const_params.forgotten || Class_consts.slices_asked () then (Const_params.forgotten := false; last_reach := None; last_unreached := None);
        load true (n + 1)
      | exception ((Syntax.Diag.Error _ | Failure _ | Anys.Widened | Class_consts.Load_again | Pools.Load_again | Anys.Another_form | Not_found | Invalid_argument _) as e) ->
        if !Dynamic.why then prerr_endline ("flow: the try ended with: " ^ (match e with Syntax.Diag.Error (l, m) -> Printf.sprintf "%s:%d: %s" !Syntax.Diag.file l.line m | e -> Printexc.to_string e));
        (match e with Syntax.Diag.Error (l, m) -> Anys.fail !Syntax.Diag.file l m | _ -> ());
        (* (an error in a copy of a function for a constant is the copy's: loaded again without it) *)
        if n < 4 && Const_params.failures (List.map (fun (f, l, m, _) -> (f, l, m)) !Anys.failures) then begin
          Const_params.forgotten := false; last_reach := None; last_unreached := None;
          Anys.failures := []; Anys.flow_blamed := []; Anys.flow_failed := false;
          load true (n + 1)
        end
        else None in
    let result = load false 0 in
    Anys.upgrading := false;
    match result with
    (* (a name that is typed now and only ever made an Any of: it was better off as one) *)
    | Some p when Flow.only_boxed p tried <> [] && tries < Flow.rounds ->
      let boxed = Flow.only_boxed p tried in
      if !Dynamic.why then prerr_endline ("flow: only used as Anys, so Anys again: " ^ String.concat ", " (List.map Anys.text boxed));
      back boxed;
      try_typed rounds (tries + 1) p
    | Some p ->
      if stats then prerr_endline (Printf.sprintf "flow: %d names are typed that were Anys, %d stay Anys, in %d loads more; the solver took %.3f s"
                                     (List.length (List.filter (fun k -> not (Hashtbl.mem Flow.support k)) tried))
                                     (Hashtbl.fold (fun k () n -> if Hashtbl.mem Flow.support k then n else n + 1) Flow.rejected 0) !Flow.loads !Flow_solve.seconds);
      p
    | None ->
      let blamed = List.sort_uniq compare (List.filter (Hashtbl.mem Flow.live) (!Anys.flow_blamed @ List.concat_map (fun f -> !Anys.flow_blame (Anys.involved f)) !Anys.failures)) in
      if !Dynamic.why then
        List.iter (fun ((f, (l : A.loc), m, _) as failure) ->
            prerr_endline (Printf.sprintf "flow: %s:%d:%d: not taken: %s (for: %s)" f l.line (l.col + 1) m
                             (String.concat ", " (List.map Anys.text (!Anys.flow_blame (Anys.involved failure))))))
          (List.rev !Anys.failures);
      (* (an error that is about none of them: those of one kind go back, the likeliest first) *)
      let blamed = if blamed <> [] && not !Anys.flow_failed then blamed else begin
          let rest = List.filter (fun k -> not (List.mem k blamed)) tried in
          let first = List.fold_left (fun r k -> min r (Flow.rank k)) max_int rest in
          blamed @ List.filter (fun k -> Flow.rank k = first) rest
        end in
      if !Dynamic.why then prerr_endline ("flow: Anys again: " ^ String.concat ", " (List.map Anys.text blamed));
      back blamed;
      if List.length blamed = List.length tried then begin
        (* (as it was: the load that counts is the one before the tries) *)
        if stats then prerr_endline (Printf.sprintf "flow: none of %d names is typed, in %d loads more" (Hashtbl.length Flow.rejected) (!Flow.loads + 1));
        as_it_was rounds ()
      end
      else try_typed rounds (tries + 1) p
  end

(* ... where the solver has a type for any *)
let with_typed_names (rounds : rounds) p =
  let { turned_order; _ } = rounds in
  if Sys.getenv_opt "SNAKEHEAD_FLOW_STATS" <> None then
    prerr_endline (Printf.sprintf "flow: solved %b, %d names are Anys, %d modules with every name an Any" !Flow.solved (Hashtbl.length Anys.names) (Hashtbl.length Anys.whole));
  if !Flow.solved && (Hashtbl.length Anys.names > 0 || not !turned_order && Flow.tuple_fields () <> []) then try_typed rounds 0 p else p

(* The program [p] with fewer names that are Anys, where the flow of types knows more than the inference (Flow) *)
let typed_more (rounds : rounds) p =
  let { runs; turned_order; laid_back; _ } = rounds in
  if not !Flow.all_names then with_typed_names rounds p
  else begin
    if Sys.getenv_opt "SNAKEHEAD_FLOW_STATS" <> None then
      prerr_endline (Printf.sprintf "flow first: solved %b, %d names have the solver's hint, %d lost it, %d names are Anys, %d loads; the solver took %.3f s"
                       !Flow.solved (Hashtbl.length Flow.live) !laid_back (Hashtbl.length Anys.names) !runs !Flow_solve.seconds);
    Flow.all_names := false; Anys.flow_first := false;
    turned_order := not !Flow.gave_up;
    (* (it ended with every name of a module an Any, which the present order may do better than: that order, from
       the start. The solver's sets stay) *)
    if Hashtbl.fold (fun path () any -> any || not (Stdmods.in_dir path)) Anys.whole false && !Flow.solved then raise Turned_gave_up
    else
    (* (the names that an Any reached, and are Anys now: tried without it, as in the present order) *)
    if !Flow.solved && Hashtbl.fold (fun k () any -> any || Flow.candidate k) Anys.names false
       && not (match !settled with Some s -> !Type_copies.on && s.s_fell_back | None -> false) then with_typed_names rounds p else p
  end

(* The program of [source], loaded until the names taken as Anys and the hints found no longer change. The marker of
   dynamic code is a permission (SPEC.md 3.2): a module with it is checked as an ordinary one first, its types
   inferred; one that does not pass is taken again with the names concerned as Anys, more of them until it does, at
   last all of them (Anys). The error of a program that does not pass so either is that of all of them taken as Anys. *)
let rec load_until_settled ?(project : Project.t = Project.empty) source : program =
  let first_id, first_site, first_var = forget_last_program project source in
  let runs = ref 0
  and late_known = ref false
  and turned_order = ref false
  and fell_back = ref false in
  (* (the first load is that of an ordinary program: one that passes is the same with the marker as without, SPEC.md 3.2.
     Where it does not, the solver's hints come into the next) *)
  let hints_wait = ref (Flow.first () && not (Flow.off ())) in
  (* (the order turned round: the names with the solver's hint that an error of the load is about lose it) *)
  let laid_back = ref 0
  and waves = ref 0 in
  let rounds = { project; source; runs; late_known; turned_order; fell_back; hints_wait; laid_back; waves } in
  (* (from the start, in the order that a program is first loaded in) *)
  let together () =
    let place = match !Apart.failed with
      | Some p when Hashtbl.mem Apart.calls p && not (Hashtbl.mem Apart.refused p) && Hashtbl.length Apart.refused < Apart.retries -> Some p
      | _ -> None in
    Apart.failed := None;
    if !Dynamic.why then prerr_endline (match place with
        | Some (f, l) -> Printf.sprintf "apart: %s:%d:%d: the object's type is not known here, its classes stay as they are" f l.line (l.col + 1)
        | None -> "apart: given up, the program does not pass so or an object's type is not known where its index is");
    let loads = !Flow.every_load and was = !Flow.gave_up in
    next_id := first_id; next_site := first_site; Context.pctx.var_count <- first_var; reset_by_id ();
    (match place with Some p -> Hashtbl.replace Apart.refused p () | None -> Apart.barred := true);
    Flow.gave_up := false;
    Fun.protect ~finally:(fun () -> (match place with Some p -> Hashtbl.remove Apart.refused p | None -> Apart.barred := false); Flow.gave_up := was) (fun () -> extra_loads := loads; load_until_settled ~project source) in
  let present_order () =
    if Class_copies.any () then begin
      if !Dynamic.why then prerr_endline "class copies: given up, the program does not pass so";
      let loads = !Flow.every_load and was = !Flow.gave_up in
      next_id := first_id; next_site := first_site; Context.pctx.var_count <- first_var; reset_by_id ();
      Class_copies.reset (); Class_copies.barred := true; Flow.gave_up := false;
      Fun.protect ~finally:(fun () -> Class_copies.barred := false; Flow.gave_up := was) (fun () -> extra_loads := loads; load_until_settled ~project source)
    end else
    if Apart.any () then together () else begin
    if Sys.getenv_opt "SNAKEHEAD_FLOW_STATS" <> None || !Dynamic.why then prerr_endline "flow first: given up, the present order instead";
    let loads = !Flow.every_load in
    Flow.gave_up := true;
    next_id := first_id; next_site := first_site; Context.pctx.var_count <- first_var; reset_by_id ();
    Fun.protect ~finally:(fun () -> Flow.gave_up := false) (fun () -> extra_loads := loads; load_until_settled ~project source) end in
  (* (from the start, with the copies of functions for the types that calls pass: Type_copies. A program that does not pass so, or
     only with more Anys, is loaded without them. Not one that passed as an ordinary program, which is the same
     without the marker) *)
  let finish p =
    if !Type_copies.on then (if whole_any () || Type_copies.worse () then raise Type_copies.Gave_up else report rounds p)
    else if !hints_wait || Type_copies.off () || !Types.typed_rules || whole_any () || not (!more_copies ()) then report rounds p
    else begin
      let was = !Flow.gave_up in
      let again flag =
        let loads = !Flow.every_load in
        next_id := first_id; next_site := first_site; Context.pctx.var_count <- first_var; reset_by_id ();
        Flow.gave_up := false; flag := true;
        Fun.protect ~finally:(fun () -> flag := false; Const_params.keep := false; Flow.gave_up := was) (fun () -> extra_loads := loads; load_until_settled ~project source) in
      Type_copies.note_anys ();
      if !turned_order && !runs >= many_loads then note_settled ~fell_back:!fell_back;
      (* (what is told is of the program as it is written) *)
      ignore (report rounds ~kept:false p);
      Const_params.keep := true;
      Syntax.Diag.already_said (fun () ->
          let with_copies () = try again Type_copies.on with
            | (Syntax.Diag.Error _ | Failure _ | Type_copies.Gave_up | Not_found | Invalid_argument _) when Option.is_some !settled ->
              if !Dynamic.why then prerr_endline "copies for types: looked for anew";
              settled := None; Const_params.keep := true; again Type_copies.on in
          try with_copies () with Syntax.Diag.Error _ | Failure _ | Type_copies.Gave_up | Not_found | Invalid_argument _ as e ->
            if !Dynamic.why then prerr_endline ("copies for types: given up, for: " ^ (match e with Syntax.Diag.Error (l, m) -> Printf.sprintf "%d: %s" l.line m | e -> Printexc.to_string e));
            again Type_copies.barred)
    end in
  match go rounds false with
  | exception Class_consts.Together -> together ()
  | p ->
    (* (every name of a module may be an Any only after the last tries, too) *)
    let turned = !Flow.all_names in
    (match typed_more rounds p with
     | _ when turned && Hashtbl.fold (fun path () any -> any || not (Stdmods.in_dir path)) Anys.whole false -> present_order ()
     | p -> finish p
     | exception Class_consts.Together -> together ()
     | exception Turned_gave_up -> present_order ())
  | exception Turned_gave_up -> present_order ()
  (* (a program is refused for what the present order says of it) *)
  | exception (Syntax.Diag.Error _ | Failure _) when !Flow.all_names -> present_order ()
  | exception ((Syntax.Diag.Error _ | Failure _) as e) when !Types.typed_takes && not !Syntax.Plain_hints.on ->
    (* (what compiles without the marker compiles with it) *)
    let file = !Syntax.Diag.file in
    Anys.reset (); Dropped_hints.reset (); Wider_hints.reset (); Wider_hints.level := Off;
    Types.typed_rules := true;
    next_id := first_id; next_site := first_site; Context.pctx.var_count <- first_var; reset_by_id ();
    (match go rounds false with
     | p -> finish p
     | exception _ -> Syntax.Diag.file := file; fail e)
  | exception e when !Type_copies.on -> raise e
  | exception e -> Syntax.Diag.warn_before_error ~default:source never_called; fail e

(* The program as it is written, and once more without its Any hints where it has such and the solver sees it whole (Bare_hints): what
   compiles, and what is warned of, is what the first load says *)
let load_as_hinted ?(project : Project.t = Project.empty) source : program =
  let ids = !next_id, !next_site, Context.pctx.var_count in
  let from_start () = let a, b, c = ids in next_id := a; next_site := b; Context.pctx.var_count <- c; reset_by_id () in
  let load_program ~project source =
    let load () = Flow.gave_up := false; load_until_settled ~project source in
    Dropped_hints.keep_lists := false; Dropped_hints.all_lists := false; Dropped_hints.lists_dropped := false; Dropped_hints.any_lists := false;
    let again flag =
      flag := true;
      from_start ();
      Fun.protect ~finally:(fun () -> flag := false) load in
    match load () with
    | p -> p
    (* (a program that loads modules and does not compile with the hints of the lists that stay, or with none of them: Dropped_hints, "the lists of a
       program that loads modules") *)
    | exception ((Syntax.Diag.Error _ | Failure _) as e) when !Dropped_hints.any_lists ->
      if !Dynamic.why then
        prerr_endline ("without all hints of lists, for: " ^ (match e with Syntax.Diag.Error (l, m) -> Printf.sprintf "%s:%d: %s" !Syntax.Diag.file l.line m | e -> Printexc.to_string e));
      let file = !Syntax.Diag.file in
      (match again Dropped_hints.all_lists with
       | p -> p
       | exception (Syntax.Diag.Error _ | Failure _) ->
         (match again Dropped_hints.keep_lists with
          | p -> p
          | exception (Syntax.Diag.Error _ | Failure _) -> Syntax.Diag.file := file; raise e)) in
  (* (a program that does not pass with None where its hints say T, or only with every name of a module an Any, has the None let through where
     one is known to come alone, and then nowhere: Wider_hints. In a module that a program loads only the second; at the prompt none, where
     the code of earlier lines stays as it is: Dynamic.erase_hints) *)
  let load_program ~project source =
    let at level = Wider_hints.reset (); Wider_hints.ever := false; Wider_hints.level := level; load_program ~project source in
    let whole () = Hashtbl.fold (fun path () any -> any || not (Stdmods.in_dir path)) Anys.whole false in
    (* (the VM has no class default of a field of such a type, for the objects that may lack the field: Vmgen) *)
    let lacks_default () = List.exists (fun (c : cls) ->
        Hashtbl.mem Types.dynamic_mods c.cmod && List.exists (fun (k : cls) -> k.maybe_unset <> []) (Unset.chain c)
        && List.exists (fun (f : field) -> match class_default_of c f.fname with
            | Some { fdefault = Some { e = None_ | Int _ | Float _ | Bool _ | Str _ | ToFloat _; _ }; _ } | None -> false
            | Some _ -> (match Types.field_hint c f with Some h -> Wider_hints.is_known h | None -> false)) (List.concat_map (fun (k : cls) -> k.fields) (Unset.chain c))) !all_classes in
    let forced = !loaded <> None in   (* (every name is an Any there from the start) *)
    let unfit () = if whole () && not forced then Some ("every name of a module would be an Any: " ^ !Anys.whole_for) else if lacks_default () then Some "the class default of a field" else None in
    let tell why = if !Dynamic.why then prerr_endline (Printf.sprintf "the hints stay as they are written%s, for: %s" (if !Wider_hints.level = All then " but where a None is seen to come" else "") why) in
    (* (one that does not pass so either is refused for what it was first: a None that is written there is no error of it) *)
    let rec go ?refused ~passed = function
      | [] ->
        (match at Off with
         | p -> p
         | exception (Syntax.Diag.Error (_, m) as e) ->
           (match refused with
            | Some (file, first) when not passed && String.ends_with ~suffix:", got None" m -> Syntax.Diag.file := file; raise first
            | _ -> raise e))
      | level :: less ->
        let stays _ = not !Wider_hints.ever || unfit () = None in
        match Syntax.Diag.said_if stays (fun () -> at level) with
        | p when stays p -> p
        | p ->
          tell (Option.get (unfit ()));
          let said = !Syntax.Diag.warnings in
          from_start ();
          let q = Syntax.Diag.said_if (fun _ -> passed || unfit () = None) (fun () -> go ~passed:true less) in
          (* (it is so anyway) *)
          if passed || unfit () = None then q else (ignore p; from_start (); Syntax.Diag.warnings := said; at level)
        (* (a report that counts as an error is of a program that passed) *)
        | exception (Syntax.Diag.Error (l, m) as e) when !Wider_hints.ever && not !Wider_hints.told ->
          let file = !Syntax.Diag.file in
          tell (Printf.sprintf "%s:%d: %s" !Syntax.Diag.file l.line m);
          from_start (); go ~refused:(Option.value refused ~default:(file, e)) ~passed less in
    Fun.protect ~finally:(fun () -> Wider_hints.level := All) (fun () ->
        Syntax.Diag.held_back ~again:(fun _ -> false) @@ fun () -> go ~passed:false (if !Dynamic.late_names then [] else if forced then [ Known ] else [ All; Known ])) in
  let as_written () = Bare_hints.keep_any := true; Fun.protect ~finally:(fun () -> Bare_hints.keep_any := false) (fun () -> load_program ~project source) in
  Bare_hints.any_seen := false;
  let p = as_written () in
  if not !Bare_hints.any_seen then p
  else
    Syntax.Diag.already_said (fun () ->
        from_start ();
        match load_program ~project source with
        | p -> p
        | exception (Syntax.Diag.Error _ | Failure _) -> from_start (); as_written ())

(* ... and without the hints of its modules, where all of them are in python mode and nothing but they calls them (Syntax.Plain_hints) *)
let load_program ?(project : Project.t = Project.empty) source : program =
  if !loaded = None then Hashtbl.reset Dynamic.typed_stores;
  let alone = Syntax.Plain_hints.allowed && not (Project.has_host project) && !loaded = None
              && not !making_units
              && Filename.basename source <> "<standard>.py" (* (the library's modules for a program that loads: what it writes itself has the hints it needs) *) in
  if not alone then load_as_hinted ~project source
  else
    let warnings = !Syntax.Diag.warnings in
    let module P = Syntax.Plain_hints in
    Syntax.Crossing_names.reset ();
    Hashtbl.reset P.unread; Hashtbl.reset P.gone; P.found := None; P.guessed := []; P.no_guess := false; P.typed_code := false; P.python_code := false;
    let plain () =
      Hashtbl.reset P.shown; Hashtbl.reset P.origins; Hashtbl.reset P.functions;
      Fun.protect ~finally:(fun () -> P.on := false) (fun () -> P.on := true; load_as_hinted ~project source) in
    let ids = !next_id, !next_site, Context.pctx.var_count in
    let again () = let a, b, c = ids in next_id := a; next_site := b; Context.pctx.var_count <- c; reset_by_id (); Syntax.Diag.warnings := warnings in
    let without_types _ = !P.guessed <> [] && not !P.no_guess && Hashtbl.fold (fun path () any -> any || not (Stdmods.in_dir path)) Anys.whole false in
    let rec loaded () = match Syntax.Diag.said_if (fun p -> not (without_types p)) plain with
    (* (a guess that is no field's fault leaves a program without any type: once more without the guesses) *)
    | p when without_types p ->
      again ();
      P.no_guess := true;
      ignore p;
      if !Dynamic.why then prerr_endline "once more without the hints of fields";
      plain ()
    | p -> p
    | exception P.Hints_looked_at -> looked ()
    (* (what its hints leave open, as its hints have it; where that is an error, so is a hint that the program contradicts) *)
    and looked () =
      let strict = List.exists (fun t -> Syntax.Diag.mode_of t = As_error || Hashtbl.fold (fun file _ any -> any || Syntax.Diag.mode_in file t = As_error) Syntax.Diag.own false) P.of_hints in
      Syntax.Diag.warnings := warnings;
      P.looking := true;
      (match Fun.protect ~finally:(fun () -> P.looking := false) (fun () -> load_as_hinted ~project source) with
       | _ -> ()
       | exception (Syntax.Diag.Error _ | Failure _) when not strict -> ());
      if !P.found = None then P.found := Some ([], []);
      again ();
      loaded () in
    (* (at the prompt never: a hint typed there would bind in some chunks and not in others) *)
    let both = function Syntax.Diag.Error _ | Failure _ -> not !Dynamic.late_names && !P.typed_code && !P.python_code | _ -> false in
    match Syntax.Diag.held_back ~again:both loaded with
    | p -> p
    (* (with typed code in it: what goes between the two may need hints still, as a generic class of dynamic code that typed code names with its
       type arguments does. Those of the names that cross are kept: Syntax.Crossing_names. One that does not compile so either has the first error) *)
    | exception e when both e ->
      let file = !Syntax.Diag.file in
      let rec kept = function
        | [] -> Syntax.Diag.file := file; raise e
        | all :: rest ->
          if not (Syntax.Crossing_names.keep ~all) then kept rest
          else begin
            if !Dynamic.why then prerr_endline (Printf.sprintf "%s: the hints of %s bind, for: %s" file
                                                  (String.concat ", " (List.sort compare (Hashtbl.fold (fun (m, n) () l -> (m ^ "." ^ n) :: l) Syntax.Crossing_names.kept [])))
                                                  (match e with Syntax.Diag.Error (l, m) -> Printf.sprintf "%d:%d: %s" l.line (l.col + 1) m | e -> Printexc.to_string e));
            again ();
            match Syntax.Diag.held_back ~again:(fun e -> rest <> [] && both e) loaded with
            | p -> p
            | exception again_ when both again_ -> if !Dynamic.why then (match again_ with Syntax.Diag.Error (l, m) -> prerr_endline (Printf.sprintf "%s: still %d:%d: %s" !Syntax.Diag.file l.line (l.col + 1) m) | _ -> ()); kept rest
          end in
      kept [ false; true ]

(* `snakehead library-unit NAME`: the standard module [name] and those that it imports, loaded by a program that does nothing else, and
   checked whole, in typed code and in dynamic code: gives the file of each, by its C++ name *)
let library_unit ~project name : (string * (stored, Unchanged.stored) Library_store.file) list =
  making_units := true;
  let units = Hashtbl.create 16 in
  let program = Filename.concat (Filename.concat "." "<library>") "unit.py" in
  (* (its function without hints is there for the inference to run) *)
  let text = Printf.sprintf "import %s\n\n\ndef same(x):\n    return x\n\n\nsame(1)\n" name in
  let load marker =
    let src = marker ^ text in
    given := (fun path -> if path = program then Some (src, Syntax.Parse.module_ src) else None);
    let note () = Hashtbl.iter (fun _ (u : unit_) -> if Stdmods.in_dir u.path then Hashtbl.replace units u.cname u.path) !all_units in
    match load_program ~project program with
    | _ -> note ()
    | exception (Syntax.Diag.Error _ | Failure _ | Not_found | Invalid_argument _) -> note () in
  List.iter load [ ""; "# snakehead: mode=python\n" ];
  Hashtbl.fold (fun cname path l ->
      let bodies = Hashtbl.fold (fun (c, _) b l -> if c = cname then b :: l else l) recorded_bodies [] in
      (cname, { Library_store.source = Digest.file path; dir = Option.value (Lazy.force Stdmods.dir) ~default:"";
                variants = Option.value (Hashtbl.find_opt recorded cname) ~default:[]; bodies }) :: l) units []

let load ?project file : module_ = (load_program ?project file).root
