(* SPDX-License-Identifier: MIT *)
(* The loader (Front): a module loaded with those that it imports, depth first, and its uses of their names rewritten
   into the names of the definitions. *)

module A = Syntax.Ast
module W = Syntax.Ast_walk
open Hir
open Front_find
open Front_scopes
open Front_units

let said_of (u : unit_) (k : kept) =
  !said ~file:u.display ~cname:u.cname ~unordered:!unordered_last
    (k.kast :: k.kparsed :: k.noted :: k.scanned :: (match k.dyn with Some (a, b) -> [ a; b ] | None -> []))

(* (SNAKEHEAD_LIBRARY_STORE=verify) [u], just made, and its file's variant *)
let compare_stored (u : unit_) =
  match Hashtbl.find_opt kept_units u.path, !file_of u with
  | Some k, Some f when Hashtbl.mem version_of u.pyname ->
    (match List.find_opt (fun s -> s.unit_.key = k.key) f.variants with
     | Some s when List.for_all (fun (n, d) -> Option.bind (Hashtbl.find_opt version_of n) (Hashtbl.find_opt stamp_of) = Some d) s.on ->
       let now : Library_store.told = said_of u k and first = not (Hashtbl.mem compared u.path) in
       Hashtbl.replace compared u.path ();
       let same = List.map fst k.kdeps = List.map fst s.on && not (!kept_differ k s.unit_) && !same_said ~first now s.said in
       if same then begin
         let version = version_for s.stamp in
         Hashtbl.replace version_of u.pyname version; Hashtbl.replace kept_units u.path { k with version }
       end
       else prerr_endline (Printf.sprintf "%s: internal error: the module %s is not loaded as its file in the library's store has it" u.display u.pyname)
     | _ -> ())
  | _ -> ()

(* The name the checker sees bound to [t]: [base], or base#2... when a name of another scope
   already stands for something else. *)
let bind_key (u : unit_) base t loc =
  let rec go k i =
    match Hashtbl.find_opt u.names k with
    | Some (t', _) when t' <> t -> go (Printf.sprintf "%s#%d" base i) (i + 1)
    | _ -> Hashtbl.replace u.names k (t, loc); k
  in
  go base 2

(* Whether [x] of module [m] is a variable of a module still being loaded when [u] is: one of
   [u]'s import cycle, whose top is still running where [u]'s runs (D6). *)
let cycle_variable (st : state) (u : unit_) m x =
  m <> u.pyname && List.mem m st.stack
  && match Hashtbl.find_opt st.units m with
  | Some v -> Hashtbl.mem v.defs x && W.with_module_body ~foreign:v.foreign v.ast.body (fun () -> W.is_module_var (Hashtbl.find v.defs x))
  | None -> false

(* The absolute name of the module `from ... import` names. *)
let from_module (u : unit_) (s : A.stmt) modname level =
  if level = 0 then Option.get modname
  else begin
    let base = match u.package with
      | Some p -> p
      | None -> error s.sloc "a relative import outside a package (run the package's __main__.py, or import by the full name)" in
    let parts = String.split_on_char '.' base in
    let keep = List.length parts - (level - 1) in
    if keep <= 0 then error s.sloc "this relative import goes beyond the top-level package";
    let base = String.concat "." (List.filteri (fun j _ -> j < keep) parts) in
    match modname with Some m -> base ^ "." ^ m | None -> base
  end

(* A name an import inside the function binds, used before the import. *)
let check_since (env : env) n (loc : A.loc) =
  match lookup env n with
  | Some { since = Some (at : A.loc); _ } when (loc.line, loc.col) < (at.line, at.col) ->
    error loc "%s is imported later in this function (line %d): CPython would raise UnboundLocalError here" n at.line
  | _ -> ()

(* Whether [x] is a name [v]'s imports bind without re-exporting it: mypy --strict
   (no_implicit_reexport) takes it as private to [v], unless it is imported as itself, by a star
   import, or listed in __all__. *)
let hidden (v : unit_) x =
  (Hashtbl.mem v.names x || Hashtbl.mem v.aliases x)
  && not (Hashtbl.mem Types.dynamic_mods v.cname)   (* (mypy reads no unhinted code so) *)
  && not (Hashtbl.mem v.exported x || (match all_names v.ast.body with Some ns -> List.mem x ns | None -> false))

(* What name [x] of module [v] stands for, as seen from [u] (which needs [v] loaded): its own
   definition, or a name its imports bind that it re-exports. [through]: one that it does not, too, for the module that gives
   the program's names to those it loads ([made]): `app.Item` is there in CPython whoever defines Item. *)
let resolve ?(through = false) (v : unit_) x =
  if Hashtbl.mem v.defs x then Some (Def (v.pyname, x))
  else if hidden v x && not through then None
  else match Hashtbl.find_opt v.names x with
    | Some (t, _) -> Some t
    | None -> Option.map (fun m -> Mod m) (Hashtbl.find_opt v.aliases x)

(* Whether [v]'s top binds [x] by a from-import (one a cycle may have left unresolved). *)
let imports_name (v : unit_) x =
  List.exists (fun (s : A.stmt) ->
      match s.s with
      | A.ImportFrom (_, names, _) -> List.exists (fun (n : A.alias) -> n.aname = "*" || Option.value n.asname ~default:n.aname = x) names
      | _ -> false) v.parsed.body

let first_of_marked (u : unit_) =
  Hashtbl.mem Types.marked_mods u.cname && Hashtbl.length Anys.some = 0 && not !Flow.solved && not (Flow.off ())

(* Whether the name [x] that [v]'s imports bind for itself alone is given to others after all: in the first load of a program with the
   marker, as in the loads after it, where [v] is dynamic code. The first is that of an ordinary program and ends for it, once the flow
   of types has had its turn ([absent_read]) *)
let let_through (v : unit_) x loc m =
  hidden v x && first_of_marked v && begin
    if !absent_read = None then absent_read := (try not_reexported loc m x with err -> Some (!Syntax.Diag.file, err));
    true
  end

(* `P = D | other.C`, a union with a class (or an alias) of another module, which its spelling alone
   does not show (it may be `other.FLAG`): written `P: TypeAlias = ...` for all that read the module,
   the annotation without a place (Decl.declare_aliases asks no import for it) *)
let imported_aliases (st : state) (u : unit_) (body : A.stmt list) =
  let imported n = match Hashtbl.find_opt u.names n with
    | Some (Def (m, x), _) -> (
      match Hashtbl.find_opt st.units m with
      | Some v -> (match Hashtbl.find_opt v.defs x with
          | Some ({ s = A.ClassDef _; _ }) -> true
          | Some d -> W.type_alias v.ast.body d <> None
          | None -> false)
      | None -> false)
    | _ -> false in
  let rec go before = function
    | [] -> List.rev before
    | (s : A.stmt) :: rest ->
      let s = match s.s with
        | A.Assign ([ ({ desc = A.Name _; _ } as t) ], ({ desc = A.BinOp (_, A.BitOr, _); _ } as v))
          when (let whole = List.rev_append before (s :: rest) in W.type_alias whole s = None && W.type_alias ~imported whole s <> None) ->
          { s with s = A.AnnAssign (t, A.mk (A.Name "TypeAlias") A.no_loc, Some v, true) }
        | _ -> s in
      go (s :: before) rest in
  go [] body

(* [u], just loaded, for the next load *)
let keep (st : state) (u : unit_) key dyn (noted, constants, scanned) =
  let ours = List.map (fun n -> (n, Hashtbl.find_opt version_of n)) u.deps in
  if not (Hashtbl.mem st.incomplete u.pyname) && u.types_only = [] && List.for_all (fun (_, v) -> v <> None) ours
     && not (Hashtbl.fold (fun (file, _, _) _ any -> any || file = u.display) Syntax.Typing_forms.declared_twice false) then begin
    incr versions;
    let k = { version = !versions; key; kdeps = List.map (fun (n, v) -> (n, Option.get v)) ours; kast = u.ast; kparsed = u.parsed;
              kdefs = Hashtbl.copy u.defs; kdefs0 = Hashtbl.copy u.defs0; knames = Hashtbl.copy u.names; kaliases = Hashtbl.copy u.aliases;
              kexported = Hashtbl.copy u.exported; ktop_lines = Hashtbl.copy u.top_lines; kforeign = Hashtbl.copy u.foreign; noted; constants; scanned;
              kreads = Option.value (Hashtbl.find_opt type_only_reads u.cname) ~default:[];
              kuses = Hashtbl.fold (fun ((c, _, _) as at) uses l -> if c = u.cname then (at, uses) :: l else l) W.top_uses [];
              told = Class_consts.told ~md:u.cname; dyn } in
    let version = match Hashtbl.find_opt kept_units u.path with
      | Some b when Lazy.force Unchanged.verified && b.key = key && b.kdeps = k.kdeps ->
        if !kept_differ b k then
          prerr_endline (Printf.sprintf "%s: internal error: the module %s is not loaded as it was in the load before" u.display u.pyname);
        b.version
      | _ -> k.version in
    Hashtbl.replace kept_units u.path { k with version };
    Hashtbl.replace version_of u.pyname version;
    if !making_units then begin
      let on = List.map (fun (n, v) -> (n, Hashtbl.find stamp_of v)) k.kdeps in
      let stamp = !stamp (Digest.file u.path) key on in
      Hashtbl.replace stamp_of version stamp;
      let made = Option.value (Hashtbl.find_opt recorded u.cname) ~default:[] in
      if not (List.exists (fun s -> s.stamp = stamp) made) then
        Hashtbl.replace recorded u.cname ({ stamp; on; unit_ = { k with version = 0; kdeps = [] }; said = said_of u k } :: made)
    end
  end

(* Whether [x] of module [m] is a variable some function of [m] rebinds (`global x`). *)
let rebound (st : state) m x =
  match Hashtbl.find_opt st.units m with
  | Some v -> Hashtbl.mem v.defs x && W.is_module_var (Hashtbl.find v.defs x) && List.mem x (W.rebound_globals v.ast.body)
  | None -> false

let arg_names (a : A.arguments) =
  List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args @ Option.to_list a.vararg @ a.kwonlyargs @ Option.to_list a.kwarg)

let inner_key (u : unit_) ((v : unit_), x) loc = if v == u then x else bind_key u (v.pyname ^ "." ^ x) (Def (v.pyname, x)) loc

(* The class of the program that a class statement of [v] names as a base *)
let base_class (st : state) (v : unit_) (e : A.expr) : (unit_ * string) option =
  match W.dotted_name e with
  | None -> None
  | Some n when Hashtbl.mem v.defs n -> Some (v, n)
  | Some n -> (
    match Hashtbl.find_opt v.names n with
    | Some (Def (m, x), _) -> Option.map (fun w -> (w, x)) (Hashtbl.find_opt st.units m)
    | Some _ -> None
    | None ->
      (* (a base not rewritten yet: m.A by the import of m) *)
      match String.rindex_opt n '.' with
      | Some i -> (
        let m = String.sub n 0 i and x = String.sub n (i + 1) (String.length n - i - 1) in
        let m = Option.value (Hashtbl.find_opt v.aliases m) ~default:m in
        match Hashtbl.find_opt st.units m with
        | Some w when Hashtbl.mem w.defs x -> Some (w, x)
        | _ -> None)
      | None -> None)

(* The class [b] of the body of class [x] of [v], or of a base's: where it is defined *)
let rec inner_of (st : state) ((v : unit_), x) b : (unit_ * string) option =
  match Hashtbl.find_opt v.defs x with
  | Some { s = A.ClassDef c; _ } ->
    let b = Syntax.Own_member.unmarked b in   (* (a class of the module by now, whose name has no mark) *)
    let full = x ^ "." ^ b in
    if Hashtbl.mem v.defs full then Some (v, full)
    else if List.exists (fun (s : A.stmt) -> W.def_name s = Some b) c.cbody then None
    else List.find_map (fun (e : A.expr) ->
        match base_class st v (match e.desc with A.Subscript (e, _) -> e | _ -> e) with
        | Some (w, y) when not (w == v && y = x) -> inner_of st (w, y) b
        | _ -> None) c.bases   (* (class C(C): the name is the class itself here) *)
  | _ -> None

(* Whether a read of [x] of module [m] by [u] is left to run: only in dynamic code, and where CPython has not the
   name either (what Snakehead lacks stays an error). *)
let absent (st : state) (u : unit_) m x =
  (Hashtbl.mem Types.dynamic_mods u.cname || first_of_marked u) && not (String.starts_with ~prefix:"__" x)
  && (match find_file st m with
      | Some (path, _) when not (Stdmods.in_dir path) -> true
      | Some _ -> Stdmods.defines m x = Ok false
      | None -> false)

(* self.B and cls.B in a method of a class, or in a function or lambda inside it: the class B defined inside that class
   or a base. It is found by the class of the text: one a subclass defines anew is refused (inner_overridden). *)
let receivers_class (st : state) (u : unit_) (env : env) (parts : string list) loc =
  match parts, !receiver with
  (* (dynamic code reads it from the object, as any class attribute) *)
  | p :: b :: rest, Some (name, x) when p = name && not (Hashtbl.mem Types.dynamic_mods u.cname) && (match lookup env p with Some { bind = BLocal; top = false; _ } -> true | _ -> false) ->
    Option.map (fun k ->
        through_object := (u.display, loc, (u, x), b) :: !through_object;
        (inner_key u k loc, rest)) (inner_of st (u, x) b)
  | _ -> None

(* A module's __name__: "__main__" in the program's first module (as CPython runs it, also a
   package's __main__.py), its dotted name in the others. A constant, as each module's is. *)
let dunder_name (st : state) pyname = if pyname = st.root_py || pyname = !main_module then "__main__" else pyname

(* [e], a read of the module [m] as a value: the object is there in the next load *)
let meet_module (st : state) (u : unit_) (e : A.expr) m : A.expr =
  let v = Hashtbl.find st.units m in
  let own = List.filter (fun n -> not (String.contains n '.')) (Hashtbl.fold (fun n _ acc -> n :: acc) v.defs []) in
  let bound = Hashtbl.fold (fun n (t, _) acc -> if String.contains n '.' then acc else (n, t) :: acc) v.names [] in
  let hidden n = String.starts_with ~prefix:"_" n || (match all_names v.ast.body with Some names -> not (List.mem n names) | None -> false) in
  let given = List.filter (fun n -> not (hidden n)) own
              @ List.filter_map (fun (n, t) -> match t with Def _ when Hashtbl.mem v.exported n && not (hidden n) -> Some n | _ -> None) bound in
  let others = List.filter (fun n -> not (List.mem n given || String.starts_with ~prefix:"_snk_" n)) (own @ List.map fst bound) in
  Module_values.meet ~path:u.path e m ~names:given ~others;
  { e with desc = A.Constant A.None_ }

(* Whether dynamic code has an object for the module [m] (Module_values) *)
let module_as_value (st : state) (u : unit_) m = Hashtbl.mem Types.dynamic_mods u.cname && not (Stdmods.in_dir u.path) && Hashtbl.mem st.units m

(* Whether an import of a built-in module or host API in [v] binding [n] re-exports it ([as_itself]:
   imported as itself). *)
let reexported_import (v : unit_) n as_itself =
  as_itself || (match all_names v.ast.body with Some ns -> List.mem n ns | None -> false)

(* The names a module statement of the top binds (a for loop's target, a with's `as`, a tuple
   assignment's names), not defined otherwise: each is a module variable, its definition the
   first such statement. A main guard's block is left out: it runs only in the first module.
   [again]: the statements as rewritten replace those first found. *)
let statement_defs ?(again = false) (u : unit_) (body : A.stmt list) =
  let found = Hashtbl.create 8 in
  List.iteri (fun i (s : A.stmt) ->
      (* (`base = (n := 3) + 1` binds n too) *)
      let walrus = List.exists (fun e -> W.walrus_in e <> []) (W.own_exprs s) in
      if (walrus || W.is_module_statement ~first:(i = 0) s) && W.main_block s = None && W.is_main_guard s = None then
        Hashtbl.iter (fun n () ->
            if not (Hashtbl.mem found n) && (again || not (Hashtbl.mem u.defs n)) then begin
              Hashtbl.replace found n ();
              match Hashtbl.find_opt u.defs n with
              | Some d when again && W.def_name d = Some n -> ()   (* defined by an assignment of its own *)
              | _ -> Hashtbl.replace u.defs n s
            end) (W.assigned_names [ s ])) body

(* The variant of [u] in its file for the state that the program has *)
let stored_variant (u : unit_) =
  match !file_of u with
  | Some { variants = _ :: _ as l; _ } -> let key = key_now u in List.find_opt (fun s -> s.unit_.key = key) l
  | _ -> None

(* The unit [u] needs module [n]: load it (depth first) unless it is loaded; a module still
   being loaded closes an import cycle, and is given as it is (partly loaded). A package's
   __init__.py naming itself (`from . import sub`, a submodule) is no cycle: [u] is what it
   finds. *)
let rec require (st : state) (u : unit_) (n : string) (loc : A.loc) : unit_ =
  let package_self = n = u.pyname && u.package = Some u.pyname in
  if not (List.mem n u.deps) && not package_self then u.deps <- u.deps @ [ n ];
  match Hashtbl.find_opt st.units n with
  | Some v when package_self -> v
  | Some _ when n = st.root_py ->
    (* D7 (provisional): CPython runs the first module as __main__, and an import of it
       by its name runs it again, as another module *)
    Syntax.Diag.file := u.display;
    error loc "%s imports %s, the program's first module, by its name: CPython would run that module a second time, as the module %s besides __main__; not supported (a compile-time difference): move what other modules import from it into a module of its own"
      u.pyname n n
  | Some v ->
    (* a module still being loaded (on the stack) is an import cycle: CPython finds it partly
       initialised in sys.modules; its names are resolved once the cycle is loaded (Defer) *)
    if List.mem n st.stack && not (List.exists (fun (a, b, _, _) -> a = u.pyname && b = n) !closing) then
      closing := !closing @ [ (u.pyname, n, u.display, loc) ];
    v
  | None ->
    let path, is_pkg = match find_file st n with
      | Some f -> f
      | None -> Syntax.Diag.file := u.display; error loc "no module %s beside the program (%s)" n (rel_path n false) in
    if List.mem (List.hd (String.split_on_char '.' n)) cpythons_own && not (Stdmods.in_dir path) then begin
      Syntax.Diag.file := u.display;
      error loc "import of %s: CPython has a module of that name built in, which it imports instead of %s: rename the file" n (rel_path n is_pkg)
    end;
    let package = if is_pkg then Some n else (match String.rindex_opt n '.' with Some k -> Some (String.sub n 0 k) | None -> None) in
    (* a module of another search directory: named from the program's directory *)
    let rel = match st.dirs with
      | _ when String.starts_with ~prefix:"<" path -> path   (* (made here: Enum_twins) *)
      | first :: _ when find_in [ first ] n = Some (path, is_pkg) -> rel_path n is_pkg
      | _ -> relative_to st.root_dir path in
    let v = new_unit ~pyname:n ~cname:(cpp_module_name n) ~path ~display:path ~rel ~package (A.{ body = [] }) in
    load_module st v;
    Syntax.Diag.file := u.display;
    v

(* What `from m import *` binds: m's __all__, or its names that do not start with _ (its
   definitions and what its own imports bind), as targets; and its imports of built-in
   modules and host APIs that bind such names, as statements to repeat. *)
and star_names (st : state) (u : unit_) (v : unit_) loc : (string * target) list * A.stmt list =
  (* a module still being loaded (an import cycle): what it binds is known once it is *)
  miss st v;
  let all = all_names v.ast.body in
  let wanted n =
    (match all with Some names -> List.mem n names | None -> n <> "" && n.[0] <> '_' && not (String.contains n '.') && not (Apart.is_temp n))
    && not (hidden v n) in
  let keys tbl = Hashtbl.fold (fun k _ acc -> k :: acc) tbl [] in
  let candidates = List.sort_uniq compare (List.filter wanted (keys v.defs @ keys v.names @ keys v.aliases @ Option.value all ~default:[])) in
  let targets = List.filter_map (fun n ->
      match resolve v n with
      | Some t -> Some (n, t)
      | None ->
        (* a submodule __all__ names, which the star import imports *)
        let sub = v.pyname ^ "." ^ n in
        if find_file st sub <> None then (ignore (require st u sub loc); Some (n, Mod sub)) else None) candidates in
  let stmts = List.filter_map (fun (s : A.stmt) ->
      match s.s with
      | A.Import aliases ->
        let kept = List.filter (fun (a : A.alias) ->
            let n = Option.value a.asname ~default:(List.hd (String.split_on_char '.' a.aname)) in
            wanted n && reexported_import v n (a.asname = Some (List.nth (String.split_on_char '.' a.aname) (List.length (String.split_on_char '.' a.aname) - 1)))) aliases in
        if kept = [] then None else Some { A.s = A.Import (List.map (fun (a : A.alias) -> { a with alias_loc = loc }) kept); sloc = loc }
      | A.ImportFrom (m, aliases, 0) ->
        let kept = List.filter (fun (a : A.alias) ->
            let n = Option.value a.asname ~default:a.aname in
            wanted n && reexported_import v n (a.asname = Some a.aname)) aliases in
        if kept = [] then None else Some { A.s = A.ImportFrom (m, List.map (fun (a : A.alias) -> { a with alias_loc = loc }) kept, 0); sloc = loc }
      | _ -> None) v.ast.body in
  (targets, stmts)

(* Parse [u], load what it imports, resolve and rewrite its uses of them. [again]: a second
   pass over a module loaded already, whose names an import cycle left unresolved (settle):
   from its parsed tree, with the modules it needs all loaded. *)
and load_module ?again (st : state) (u : unit_) =
  (* a standard module's imports are found among the standard modules only (std_importer) *)
  let saved = !std_importer in
  std_importer := Stdmods.in_dir u.path;
  Fun.protect ~finally:(fun () -> std_importer := saved) (fun () -> load_unit ?again st u)

(* The module's top with its `try: import m ... except ImportError: ...` decided: a module is there
   or not when the program is compiled. Where all are, the imports (and the else clause) stand at
   the top; where one is not, the imports before it and the clause that catches the error. So is an `if`
   after the imports whose test is hasattr() of one of them (module_test), with a raise of an ImportError in it. *)
and decided_imports (st : state) (u : unit_) (m : A.module_) : A.module_ =
  let is_import (s : A.stmt) = match s.s with A.Import _ | A.ImportFrom _ -> true | _ -> false in
  let there loc n =
    let first = List.hd (String.split_on_char '.' n) in
    let it = is_builtin st n || find_file st n <> None || is_namespace st n in
    if (not it) && List.mem first cpythons_modules then
      error loc "import %s in a try: CPython has this module and Snakehead does not, so the except clause would run here and not there; not supported" n;
    it in
  (* the name of the first module of an import that is not there *)
  let absent_of (s : A.stmt) = match s.s with
    | A.Import names -> Option.map (fun (a : A.alias) -> a.aname) (List.find_opt (fun (a : A.alias) -> not (there a.alias_loc a.aname)) names)
    | A.ImportFrom (name, _, level) -> let n = from_module u s name level in if there s.sloc n then None else Some n
    | _ -> None in
  let missing s = absent_of s <> None in
  let absent s = Option.value (absent_of s) ~default:"" in
  let catches = Syntax.Implicit_import.catches_import in
  let inert (s : A.stmt) = match s.s with
    | A.Pass | A.Expr { desc = A.Constant _; _ } -> true
    | A.Assign (ts, v) -> List.for_all (fun (t : A.expr) -> match t.desc with A.Name _ -> true | _ -> false) ts
                          && (match v.desc with A.Constant _ | A.Name _ -> true | _ -> false)
    | A.AnnAssign ({ desc = A.Name _; _ }, _, Some { desc = A.Constant _ | A.Name _; _ }, _) -> true
    | _ -> false in
  (* the modules that these imports bind *)
  let bound (imports : A.stmt list) : env =
    let entry n m = (n, { bind = BMod m; since = None; top = true }) in
    within Scope.empty @@ List.concat_map (fun (s : A.stmt) -> match s.s with
        | A.Import names -> List.concat_map (fun (a : A.alias) -> match a.asname with
            | Some n -> [ entry n a.aname ]
            | None -> if String.contains a.aname '.' then [] else [ entry a.aname a.aname ]) names
        | A.ImportFrom (name, names, level) ->
          let m = from_module u s name level in
          List.filter_map (fun (a : A.alias) ->
              let sub = m ^ "." ^ a.aname in
              if find_file st sub <> None then Some (entry (Option.value a.asname ~default:a.aname) sub) else None) names
        | _ -> []) (List.rev imports) in
  let answer before (t : A.expr) =
    if List.exists (fun (s : A.stmt) -> W.def_name s = Some "hasattr" || List.mem "hasattr" (fst (scope_names [ s ]))) m.body then None
    else begin
      let r = module_test st u (bound before) t in
      Syntax.Diag.file := u.display;   (* (the module was loaded to be asked) *)
      r
    end in
  (* the import error that the one statement of a branch raises, with nothing to run for it *)
  let raised = function
    | [ { A.s = A.Raise (Some e, None); _ } ] when not (W.exists_expr (fun x -> x != e && match x.A.desc with A.Call _ | A.NamedExpr _ -> true | _ -> false) e) -> (
      match (match e.desc with A.Call (f, _, _) -> f.desc | d -> d) with
      | A.Name ("ImportError" | "ModuleNotFoundError" as n) -> Some n
      | _ -> None)
    | _ -> None in
  let catches_raised n (h : A.handler) =
    let rec named (e : A.expr) = match e.desc with
      | A.Name x -> x = n || List.mem x [ "ImportError"; "Exception"; "BaseException" ]
      | A.Tuple xs -> List.exists named xs
      | _ -> false in
    match h.htype with None -> true | Some e -> named e in
  let rec raises (s : A.stmt) = match s.s with
    | A.Raise _ -> error s.sloc "a raise in the except clause of an import that is not there is not supported yet"
    | A.FunctionDef _ | A.ClassDef _ -> ()
    | _ -> List.iter (List.iter raises) (W.blocks s) in
  (* imports that ran, and whose names the statements after them bind anew: under names of their own *)
  let replaced after (imports : A.stmt list) =
    let binds (s : A.stmt) = match s.s with
      | A.Import names -> List.map (fun (a : A.alias) -> Option.value a.asname ~default:(List.hd (String.split_on_char '.' a.aname))) names
      | A.ImportFrom (_, names, _) -> List.map (fun (a : A.alias) -> Option.value a.asname ~default:a.aname) names
      | _ -> fst (scope_names [ s ]) in
    let anew = List.concat_map binds after in
    let alias plain (a : A.alias) =
      let n = Option.value a.asname ~default:(plain a.aname) in
      if List.mem n anew then { a with asname = Some (Printf.sprintf "%s@replaced%d" n a.alias_loc.line) } else a in
    List.map (fun (s : A.stmt) -> match s.s with
        | A.Import names -> { s with A.s = A.Import (List.map (alias (fun n -> List.hd (String.split_on_char '.' n))) names) }
        | A.ImportFrom (m, names, level) -> { s with A.s = A.ImportFrom (m, List.map (alias Fun.id) names, level) }
        | _ -> s) imports in
  let rec stmt (s : A.stmt) : A.stmt list = match s.s with
    | A.Try (body, handlers, orelse, final) when List.exists is_import body ->
      let rec split before = function
        | ({ A.s = A.If (t, x, y); _ } as c) :: rest when List.exists is_import before -> (
          match answer before t with
          | None -> `There (List.rev before, c :: rest)
          | Some v ->
            let live = if v then x else y in
            match raised live with
            | Some n when List.exists (catches_raised n) handlers -> `Raised (List.find (catches_raised n) handlers, List.rev before)
            | _ -> split before (live @ rest))
        | (x : A.stmt) :: rest when is_import x -> if missing x then `Missing (x, List.rev before) else split (x :: before) rest
        | x :: rest when inert x -> split (x :: before) rest
        | rest -> `There (List.rev before, rest) in
      (match split [] body with
       | `Missing (x, before) -> (
         match List.find_opt catches handlers with
         | None -> body   (* (the import's own error says that there is no such module) *)
         | Some h ->
           let at = (u.display, x.sloc, absent x) in
           if not (List.mem at !not_there) then not_there := at :: !not_there;
           if h.hname <> None then error x.sloc "this module is not there, and `except ... as %s` of an import decided when compiling is not supported yet: leave the name out" (Option.get h.hname);
           List.iter raises h.hbody;
           List.concat_map stmt (before @ h.hbody @ final))
       | `Raised (h, before) ->
         if h.hname <> None then error s.sloc "`except ... as %s` of an import decided when compiling is not supported yet: leave the name out" (Option.get h.hname);
         List.iter raises h.hbody;
         let after = List.concat_map stmt (h.hbody @ final) in
         replaced after before @ after
       | `There (imports, []) -> imports @ List.concat_map stmt (orelse @ final)
       | `There (imports, rest) ->
         if List.exists is_import rest then error s.sloc "an import after other code in a try is not supported yet: put the imports first";
         imports @ [ { s with s = A.Try (rest, handlers, orelse, final) } ])
    | _ -> [ s ] in
  { A.body = List.concat_map stmt m.body }

and load_unit ?(again = false) (st : state) (u : unit_) =
  let may = not again && Lazy.force Unchanged.enabled && Stdmods.in_dir u.path && !loading_types = [] && Hashtbl.length Const_params.copies = 0 in
  match if may && not (Lazy.force Unchanged.verified) then Hashtbl.find_opt kept_units u.path else None with
  | Some k when k.key = key_now u && take_kept st u k -> ()
  | _ ->
    let there = may && not !making_units in
    match if there && not (Lazy.force Library_store.verified) then stored_variant u else None with
    | Some s when take_stored st u s -> ()
    | _ ->
      load_unit_anew ~again ~may st u;
      if there && Lazy.force Library_store.verified then compare_stored u

and take_stored (st : state) (u : unit_) s =
  let k = { s.unit_ with version = version_for s.stamp; kdeps = List.map (fun (n, d) -> (n, version_for d)) s.on } in
  take_kept st u k && (!say s.said; Hashtbl.replace kept_units u.path k; true)

(* [u] as [k] has it; whether it could be: a module that it imports may be another now, and [u] is loaded then *)
and take_kept (st : state) (u : unit_) (k : kept) =
  let hoisted = st.hoisted in
  Syntax.Diag.file := u.display;
  Hashtbl.replace st.units u.pyname u;
  st.stack <- u.pyname :: st.stack;
  u.stack_at <- st.stack; u.types_at <- [];
  Hashtbl.replace st.provisional u.pyname ();
  Syntax.Dyn_protocols.forget u.cname;
  (* (a module it imports is loaded now, for the first time, or was before) *)
  List.iter (fun (n, _) -> ignore (require st u n A.no_loc)) k.kdeps;
  st.stack <- List.tl st.stack;
  if not (List.for_all (fun (n, v) -> Hashtbl.find_opt version_of n = Some v) k.kdeps) then begin
    u.deps <- []; Hashtbl.remove st.units u.pyname; Hashtbl.remove st.provisional u.pyname; st.hoisted <- hoisted;
    false
  end
  else begin
    Syntax.Diag.file := u.display;
    Hashtbl.replace Types.dialects u.cname (if k.dyn = None then Syntax.Dialect.default else Syntax.Dialect.Python);
    Dynamic.note_bases ~dynamic:(k.dyn <> None) k.noted.body;
    Whose.note ~std:u.cname k.noted.body;
    (match k.dyn with
     | None -> Class_consts.note_assignments ~standard:true k.constants
     | Some trees ->
       Anys.everything u.path;
       Hashtbl.replace Types.dynamic_mods u.cname ();
       Dynamic.own_kinds := [ "Enum" ];
       Dynamic.tell_again ~path:u.path trees);
    Class_consts.tell k.told;
    Ffi.scan ~cname:u.cname k.scanned.body;
    (* (copies, as this load may add to them) *)
    u.defs <- Hashtbl.copy k.kdefs; u.defs0 <- Hashtbl.copy k.kdefs0; u.names <- Hashtbl.copy k.knames; u.aliases <- Hashtbl.copy k.kaliases;
    u.exported <- Hashtbl.copy k.kexported; u.top_lines <- Hashtbl.copy k.ktop_lines; u.foreign <- Hashtbl.copy k.kforeign;
    u.ast <- k.kast; u.parsed <- k.kparsed;
    Hashtbl.replace type_only_reads u.cname k.kreads;
    List.iter (fun (at, uses) -> Hashtbl.replace W.top_uses at uses) k.kuses;
    st.order <- st.order @ [ u ];
    Hashtbl.remove st.provisional u.pyname;
    Hashtbl.replace version_of u.pyname k.version;
    true
  end

and load_unit_anew ~again ~may (st : state) (u : unit_) =
  let key = if may then Some (key_now u) else None in
  let typed = ref false and dyn = ref None and noted = ref A.{ body = [] } and constants = ref A.{ body = [] } and scanned = ref A.{ body = [] } in
  let saved_hoisted = st.hoisted in
  st.hoisted <- [];
  let unordered = !Dynamic.not_in_order_now in
  Dynamic.not_in_order_now := [];
  Syntax.Diag.file := u.display;
  let ast =
    if again then begin
      st.stack <- u.stack_at; loading_types := u.types_at;
      Hashtbl.reset u.defs;
      Hashtbl.iter (Hashtbl.replace u.defs) u.defs0;
      Hashtbl.filter_map_inplace (fun (c, _, _) uses -> if c = u.cname then None else Some uses) W.top_uses;
      u.ast <- u.parsed;
      u.parsed
    end
    else begin
      Hashtbl.replace st.units u.pyname u;
      st.stack <- u.pyname :: st.stack;
      u.stack_at <- st.stack; u.types_at <- !loading_types;
      Hashtbl.replace st.provisional u.pyname ();
      let source () =
        let src, parsed = match given_or_made u.path with
          | Some (src, Some tree) -> (src, tree)
          | Some (src, None) -> (src, Syntax.Parse.module_ src)
          | None -> read_tree u.path in
        if not (is_dynamic st.dialects ~name:u.pyname u.path src parsed) then Syntax.Type_comments.refuse src;
        (* what CPython 3.14 warns of when it compiles the tree: always an error here *)
        Syntax.Cpython_warnings.check parsed;
        if Project.own_module u.path then Syntax.Diag.override ~file:u.display ~name:u.pyname else Hashtbl.remove Syntax.Diag.overridden u.display;
        Syntax.Ignores.note ~file:u.display ~own:(Project.own_module u.path) src;
        Syntax.Options.note ~file:u.display ~own:(Project.own_module u.path) ~main:(u.pyname = st.root_py) src;
        Syntax.Walrus.check parsed;
        Syntax.Scope_errors.check parsed;
        type_statements ~top:true parsed.body;
        if not (Stdmods.in_dir u.path) then Stdmods.check_files parsed.body;
        (* open(), input() and sys.stdin, which every module sees, are io's *)
        let parsed = if u.pyname <> "io" && u.pyname <> "snakehead_sys" then Syntax.Implicit_import.files ~allowed:!Stdmods.files_allowed parsed else parsed in
        let parsed = if Stdmods.in_dir u.path then parsed else
            Syntax.Decided_ifs.module_ ~dynamic:(is_dynamic st.dialects ~name:u.pyname u.path src parsed) ~standard:Stdmods.has parsed in
        let parsed = if Stdmods.in_dir u.path || in_loaded u.path then parsed else Syntax.Implicit_import.on_some_systems (Syntax.Network_names.module_ parsed) in
        let parsed = if Stdmods.in_dir u.path then parsed else
            let dynamic = is_dynamic st.dialects ~name:u.pyname u.path src parsed in
            if dynamic && not (Enum_twins.is_twin u.pyname) then Syntax.Plain_hints.refuse_fixed parsed;
            (* (a typed module's Enums as dynamic code has them, Enum_twins, keep its hints) *)
            (* (and so does what the compiler writes for the modules that the program loads: Driver.Exports, Driver.Adapters) *)
            let plain = !Syntax.Plain_hints.on && dynamic && not (Enum_twins.is_twin u.pyname || made u) in
            if !Syntax.Plain_hints.on && not dynamic then Syntax.Plain_hints.typed_code := true;
            if not dynamic then Dynamic.note_typed_stores parsed;
            if !Syntax.Plain_hints.on && not (in_loaded u.path) then
              (if dynamic then Syntax.Crossing_names.note_python u.pyname else Syntax.Crossing_names.note_typed) ~absolute:(from_module u) parsed;
            if !Syntax.Plain_hints.on && dynamic && !Syntax.Plain_hints.found = None && List.exists Syntax.Diag.anywhere Syntax.Plain_hints.of_hints then raise Syntax.Plain_hints.Hints_looked_at;
            if plain && not (Stdmods.in_dir u.path) then Dropped_hints.note_said u.path parsed;
            let parsed = if plain then Syntax.Plain_hints.module_ ~keeps:(Syntax.Crossing_names.keeps u.pyname) (Syntax.Singledispatch.module_ parsed) else parsed in
            let parsed = if dynamic then Syntax.Type_aliases.module_ parsed else parsed in
            let parsed = if plain then Syntax.Plain_hints.without_unread parsed else parsed in
            if plain then Hashtbl.replace without_hints u.path parsed;
            Syntax.Complex_forms.module_ ~dynamic ~loaded:(in_loaded u.path) (Syntax.Except_star.module_ ~dynamic parsed) in
        let parsed = if Stdmods.in_dir u.path then parsed else Syntax.Std_names.module_ ~dynamic:(is_dynamic st.dialects ~name:u.pyname u.path src parsed)
            ~up:(List.length (String.split_on_char '.' u.pyname) - if Filename.basename u.path = "__init__.py" && not (String.ends_with ~suffix:"__init__" u.pyname) then 0 else 1) parsed in
        let parsed = if Stdmods.in_dir u.path then parsed else Syntax.Warn_places.module_ ~file:u.display ~name:(if u.pyname = st.root_py then "__main__" else u.pyname) ~src parsed in
        let parsed = if Stdmods.in_dir u.path then parsed else Syntax.Place.expand ~pyname:u.pyname ~path:u.path parsed in
        let parsed = if Stdmods.in_dir u.path || in_loaded u.path || not (is_dynamic st.dialects ~name:u.pyname u.path src parsed) then parsed else Syntax.Const_eval.module_ parsed in
        (* (dataclasses' functions copy() values: the program's copy) *)
        let parsed = if in_loaded u.path || (!loaded <> None && u.pyname = "_dyn_dataclasses") then
            Syntax.Loaded.module_ ~file:u.path ~twins:(in_loaded u.path && not !Syntax.Loaded.native) ~own:own_of_loaded ~standard:Stdmods.has ~given:Given_std.has ~absolute:(from_module u) (Syntax.Bare_locals.module_ ~dynamic:true (Syntax.Singledispatch.module_ parsed)) else parsed in   (* (it leaves hints out) *)
        let parsed = decided_imports st u parsed in
        if not (Stdmods.in_dir u.path) then Stdmods.check_any_size parsed.body;
        let parsed = if not (Stdmods.in_dir u.path) && (is_dynamic st.dialects ~name:u.pyname u.path src parsed)
          then Syntax.Coroutines.module_ parsed else parsed in
        let ast = Syntax.Suspend.module_ parsed in
        let ast = { A.body = strip_future ast.body } in
        let ast = { A.body = heap_imports ast.body } in
        (* the functions and classes defined more than once (Syntax.Redefined); the REPL names its definitions itself *)
        let ast = if not (Stdmods.in_dir u.path) && not (List.mem u.path !Dynamic.forced)
                     && (is_dynamic st.dialects ~name:u.pyname u.path src parsed)
          then begin
            Syntax.Local_classes.marks := true;
            Syntax.Cells.module_ (Syntax.Class_scopes.module_ (Syntax.Redefined.module_ ast))
          end else ast in
        (* the classes defined inside functions (Syntax.Local_classes), and inside classes (Syntax.Nested) *)
        Syntax.Local_classes.marks := not (Stdmods.in_dir u.path) && (is_dynamic st.dialects ~name:u.pyname u.path src parsed);
        let ast = Syntax.Nested.module_ (Syntax.Local_classes.module_ ast) in
        if not (Stdmods.in_dir u.path) && not (Pools.own_package (fun m -> find_file st m)) then begin
          (try Pools.check ~dynamic:true ast.body with Syntax.Diag.Error (l, why) -> Hashtbl.replace pool_errors u.path (l, why));
          Pools.check ~dynamic:false ast.body
        end;
        let ast = if Stdmods.in_dir u.path then ast else Pools.module_ ast in
        (* @contextmanager and nullcontext() (Syntax.Ctxmgr), before the imports are resolved:
           the rewrite imports what it uses *)
        let ast = Syntax.Ctxmgr.module_ ast in
        (* Thread(target=f, args=(...)) (Syntax.Threads), the same way *)
        (src, Syntax.Threads.module_ ast) in
      let src, ast = match Hashtbl.find_opt parsed_files u.path with
        | Some m -> m
        | None -> let m = source () in Hashtbl.replace parsed_files u.path m; m in
      (* the program's own decorators (Syntax.Decorate) *)
      let forced = List.mem u.path !Dynamic.forced in
      let dialect = dialect_of st.dialects ~name:u.pyname u.path src ast in
      Hashtbl.replace Types.dialects u.cname dialect;
      let marked = dialect = Syntax.Dialect.Python in
      (* (at the REPL's prompt nothing is inferred: what a function takes would be told from the calls typed so
         far, another thing at each chunk) *)
      if forced || (marked && (Stdmods.in_dir u.path || Enum_twins.is_twin u.pyname || !Dynamic.late_names
                                || Hashtbl.mem Syntax.Ctxmgr.unannotated !Syntax.Diag.file)) then Anys.everything u.path;
      (* (names of a standard module that the program gives other values are dynamic code's: Syntax.Module_stores) *)
      if not (Stdmods.in_dir u.path) && (Syntax.Module_stores.takes_patched ast || Syntax.Module_stores.of_module u.pyname <> []) then
        if marked then Hashtbl.replace Anys.some u.path ()
        else error A.no_loc "this module uses a module whose names another one gives other values: mark it as dynamic code (# snakehead: mode=python)";
      let whole = Hashtbl.mem Anys.whole u.path and some = Hashtbl.mem Anys.some u.path in
      let dynamic = whole || some in
      Class_consts.one_meaning ~dynamic:(dynamic || marked) ast;
      if dynamic then Option.iter (fun (l, why) -> error l "%s" why) (Hashtbl.find_opt pool_errors u.path)
      else Option.iter (fun (l, why) -> error l "%s" why) (Hashtbl.find_opt Syntax.Ctxmgr.unannotated !Syntax.Diag.file);
      if marked && not dynamic && all_hinted ast.body then Hashtbl.replace Types.hinted_mods u.cname ();
      if marked && not dynamic then (Hashtbl.replace Types.marked_mods u.cname (); Hashtbl.replace Anys.marked u.display u.path);
      (* `import typing as t` and the like (Syntax.Module_forms) *)
      let ast = Class_consts.plain_texts ~md:u.cname (Syntax.Module_forms.module_ ~dynamic (Syntax.Bare_locals.module_ ~dynamic ast)) in
      Syntax.Dyn_protocols.forget u.cname;
      (* (the solver's own load has the program as it is written, whose special methods, descriptors and the like the solver knows: Flow.own_load) *)
      let formed = dynamic && not (!Flow.own_load && not (Stdmods.in_dir u.path) && not whole) in
      let ast = if formed && not (Stdmods.in_dir u.path) then Syntax.Class_facts.module_ ast else ast in
      let ast = if Stdmods.in_dir u.path then ast else Syntax.Docs.module_ ~name:(if u.pyname = st.root_py then "__main__" else u.pyname) ~dynamic ast in
      let ast = if formed && not (Stdmods.in_dir u.path) then Syntax.Abcs.module_ ast else ast in
      let ast = if formed && (u.pyname = Syntax.Abcs.own_module || not (Stdmods.in_dir u.path)) then Syntax.Dyn_protocols.module_ ~md:u.cname ast else ast in
      let ast = if formed && not (Stdmods.in_dir u.path) then Syntax.Str_results.module_ ast else ast in
      if (marked || dynamic) && not (formed || Stdmods.in_dir u.path) then ignore (Syntax.Str_results.look ast);
      let ast = if dynamic && not (Stdmods.in_dir u.path) then Syntax.Method_forms.module_ ast else ast in
      let ast = if formed && not (Stdmods.in_dir u.path) then Syntax.Small_forms.module_ (Syntax.Attribute_hooks.module_ (Syntax.Class_forms.module_ (Syntax.Descriptors.module_ ast))) else ast in
      let ast = if formed && not (Stdmods.in_dir u.path) then Syntax.Globals_read.module_ @@ Syntax.Locals_read.module_ (Syntax.Function_attrs.module_ ~main:(u.pyname = st.root_py) ast) else ast in
      let ast = if dynamic && not (Stdmods.in_dir u.path) then Module_values.module_ ~path:u.path (Syntax.Sys_forms.module_ ast) else ast in
      let ast = if not dynamic then ast
        else if Stdmods.in_dir u.path then (match u.pyname with
            | "_dyn_re" -> Syntax.Module_stores.settable ~md:"re" ~apart:true ast
            | "warnings" -> Syntax.Module_stores.settable ~md:"warnings" ~apart:false ast
            | _ -> ast)
        else
          Syntax.Module_stores.with_flags @@ Syntax.Module_stores.calls
            ~own:(fun m -> find_file st m <> None && not (Stdmods.is_std_module m) && not (Hashtbl.mem st.units m))
            ~std:(fun m n -> m = "warnings" && not (Hashtbl.mem st.units "warnings") && List.mem n [ "showwarning"; "formatwarning"; "filters"; "defaultaction"; "onceregistry" ]
                             || m = "re" && not (Hashtbl.mem st.units "_dyn_re") && List.mem n [ "compile"; "match"; "fullmatch"; "search"; "sub"; "subn"; "split"; "findall"; "finditer"; "escape" ])
            (Syntax.Module_stores.settable ~md:u.pyname ~apart:false (Syntax.Coroutines.by_name ~names:(Syntax.Module_stores.of_module u.pyname) ast)) in
      if not dynamic then Syntax.Final_names.module_ ast;
      let ast = if dynamic || Stdmods.in_dir u.path then ast else Final_values.module_ ast in
      (* (of a module in python mode only what typed code goes by has its hints: Crossing_names) *)
      let generics = not dynamic || !Syntax.Plain_hints.on && Syntax.Crossing_names.keeps_any u.pyname in
      let ast = Syntax.New_types.module_ (if generics then Syntax.Old_generics.module_ ast else ast) in
      let ast = Syntax.Typing_forms.module_ ~dynamic ast in
      let ast = if Stdmods.in_dir u.path then ast else Syntax.Split_empties.module_ ~dynamic ast in
      let ast = if (marked || dynamic) && not (Stdmods.in_dir u.path) then Syntax.Held_ranges.module_ (Syntax.Seen_dels.module_ ast) else ast in
      if !Syntax.Plain_hints.on then
        List.iter (fun (file, (h : A.expr), f) ->
            if file = u.display then begin
              if whole || !Syntax.Plain_hints.no_guess || Hashtbl.mem Anys.names (Anys.Field f) then
                ignore (Dropped_hints.drop u.path h f "it is given a value that is not shown to be of that type")
              else Hashtbl.replace Types.inferred_anns (u.cname, h.loc) ()
            end) !Syntax.Plain_hints.guessed;
      let ast = if marked then Anys.with_type_imports u.path (if dynamic then Dropped_hints.without u.path ast else ast) else ast in
      (* collections, heapq and the like as dynamic code has them (Syntax.Twins) *)
      (* (a module that a program loads may not copy objects, as asdict() of any object does: the compiler's own there) *)
      (* (typed code's form, until something wants the other: Anys.std_other) *)
      let late m = not whole && Syntax.Module_stores.of_module m = [] && List.mem m Syntax.Twins.by_module && not (Hashtbl.mem Anys.std_modules m) in
      let twin m = match Syntax.Twins.of_std m with Some _ when late m -> None | Some t -> Some t | None -> enum_twin st m in
      let absolute ~level m = if level = 0 then m else
          (match u.package with Some _ -> Some (from_module u { A.s = A.Pass; sloc = A.no_loc } m level) | None -> None) in
      let ast = if dynamic && not (Stdmods.in_dir u.path) && not (Enum_twins.is_twin u.pyname)
        then Syntax.Twins.module_ ~twin ~absolute
            ~note:(fun m l -> Hashtbl.replace Anys.std_uses (u.path, Anys.at l) m) { A.body = Dynamic.library_names ast.body } else ast in
      let ast = if dynamic then ast else Total_ordering.take ~md:u.cname ast in
      let ast = if dynamic && not (Stdmods.in_dir u.path) then Syntax.Singledispatch.module_ (Total_ordering.written_out ast) else ast in
      let ast = Syntax.Decorate.module_ ~dynamic ~typed:(not whole && not (Stdmods.in_dir u.path)) ast in
      (* the classes with a __next__ (Syntax.Iterclass); dynamic code walks its objects itself *)
      let ast = if not dynamic then Syntax.Iterclass.module_ ast
        else if whole || Stdmods.in_dir u.path || Enum_twins.is_twin u.pyname then ast
        else Syntax.Iterclass.module_ ast in
      (* private names in class bodies: `self.__x` in class C is `self._C__x`, as CPython
         compiles it (Syntax.Mangle) *)
      let ast = Syntax.Mangle.module_ ast in
      let ast = if not (Stdmods.in_dir u.path) then Syntax.Several_bases.module_ ~dynamic ~md:u.pyname
            ~absolute:(fun m level -> match from_module u { A.s = A.Pass; sloc = A.no_loc } m level with n -> Some n | exception Syntax.Diag.Error _ -> None) ast else ast in
      (* (where every class has one base, copies too) *)
      let ast = if formed && not (Stdmods.in_dir u.path) then Syntax.New_method.module_ ast else ast in
      let ast = if Stdmods.in_dir u.path then ast else Syntax.Own_member.module_ ast in
      let ast = Syntax.Read_params.numeric ast in
      let ast = if (dynamic && not (Class_consts.is_adapter u.cname)) || Stdmods.in_dir u.path then ast else Syntax.Read_params.module_ ~md:u.cname ast in
      let ast = Syntax.Overloads.module_ ~md:u.cname ast in
      let ast = Super_args.module_ ast in
      let ast = if (marked || dynamic) && not (Stdmods.in_dir u.path) then Bare_hints.module_ ~any:((dynamic || !Flow.all_names) && !Flow.solved) ~written:(lazy (match Hashtbl.find_opt without_hints u.path, Hashtbl.find_opt parsed_files u.path with
          | Some m, _ -> m | None, Some (src, _) -> Syntax.Parse.module_ src | None, None -> ast)) u.path ast else ast in
      let ast = Class_copies.module_ ~file:u.display ast in
      let ast = if (marked || dynamic) && not (Stdmods.in_dir u.path || Enum_twins.is_twin u.pyname || Class_consts.is_adapter u.pyname || !loaded <> None && not (List.mem u.path !Dynamic.forced)) then begin
          if not (Hashtbl.mem Wider_hints.places u.cname) then Option.iter (Wider_hints.note_source u.cname) (Hashtbl.find_opt without_hints u.path);
          Wider_hints.module_ ~whole:(dynamic && whole) ~path:u.path u.cname ast end else ast in
      let ast = Apart.module_ ~file:u.display ast in
      let ast = Const_params.module_ ~file:u.display ast in
      (* dynamic code (Dynamic): a module marked `# snakehead: mode=python` has its unannotated
         names declared as Any, and its Any values used without narrowing *)
      Dynamic.adapters := Class_consts.is_adapter u.pyname;
      (* (super().$set_x(v): the setter of the class above, which Python has no name for: Driver.Adapters) *)
      let ast = if not !Dynamic.adapters then ast else
          let setter = "_snk_set_" in
          { A.body = List.map (Syntax.Ctxmgr.map_stmt (fun (e : A.expr) -> match e.desc with
                | A.Attribute (o, n) when String.starts_with ~prefix:setter n ->
                  let k = String.length setter in { e with desc = A.Attribute (o, setter_prefix ^ String.sub n k (String.length n - k)) }
                | _ -> e)) ast.body } in
      if not !Dynamic.adapters then Dynamic.note_bases ~dynamic ast.body;
      Whose.note ?std:(if Stdmods.in_dir u.path then Some u.cname else None) ast.body;
      typed := not marked || (whole && not some && not forced);
      noted := ast;
      let ast =
        if dynamic && !Flow.own_load && not (whole || Stdmods.in_dir u.path || forced) then begin
          Hashtbl.replace Types.dynamic_mods u.cname ();
          Hashtbl.replace Types.mixed_mods u.cname ();
          Dynamic.for_solver ~path:u.path ~md:u.pyname ~package:u.package ast
        end
        else if dynamic then begin
          Hashtbl.replace Types.dynamic_mods u.cname ();
          if not whole then Hashtbl.replace Types.mixed_mods u.cname ();
          let ast = if Stdmods.in_dir u.path then ast else Class_consts.slice_objects ast in
          let ast = if Stdmods.in_dir u.path || forced then ast else Before_dynamic.module_ (Class_consts.unpacked ast) in
          Dynamic.own_kinds := if Stdmods.in_dir u.path then [ "Enum" ] else Dynamic.enum_kinds;
          Dynamic.module_ ~path:u.path ~md:u.pyname ?package:u.package ~known:(if forced then !Dynamic.known else [])
            ~note:(fun tree ->
                if not (Stdmods.in_dir u.path) then Hashtbl.replace Dropped_hints.trees u.path (u.display, tree);
                if not whole then (Hashtbl.replace Anys.trees u.path (u.display, tree); ignore (Anys.start u.path)))
            (Def_defaults.module_ ~const_shape ~dynamic ~inferred:(not whole) (Class_consts.unpacked ast))
          |> fun tree -> dyn := Some !Dynamic.told_of; tree
        end
        else
          let ast = if Stdmods.in_dir u.path then ast else Syntax.Local_classes.without_hooks ast in
          let () = if not (Stdmods.in_dir u.path) then Dynamic.note_meanings ~md:u.pyname ~package:u.package ast.body in
          (* the built-in slice as a name (a parameter's type, isinstance(k, slice), slice(1, 2)): stdlib/'s class *)
          let ast = if u.pyname <> "snakehead_slice" && Syntax.Implicit_import.(reads "slice" ast.body || annotates "slice" ast.body) && not (Syntax.Implicit_import.binds "slice" ast.body) then
              { A.body = Syntax.Implicit_import.add ~m:"snakehead_slice" "slice" ast.body } else ast in
          (* the built-in memoryview, alike *)
          let ast = if u.pyname <> "snakehead_memoryview" && Syntax.Implicit_import.(reads "memoryview" ast.body || annotates "memoryview" ast.body)
                       && not (Syntax.Implicit_import.binds "memoryview" ast.body) then
              { A.body = Syntax.Implicit_import.add ~m:"snakehead_memoryview" "memoryview" ast.body } else ast in
          (* __exit__(self, *exc: object) (Syntax.Exit_args) *)
          let ast = Syntax.Exit_args.module_ ast in
          let ast = if marked || Stdmods.in_dir u.path then ast else Late_attributes.module_ ast in
          constants := ast;
          Def_defaults.module_ ~const_shape ~dynamic ~inferred:true (Class_consts.module_ ~const_shape ~md:u.cname ast) in
      (* the modules of snakehead.ffi it imports (Ffi): the checker sees their lib as a module of
         host functions *)
      Ffi.scan ~cname:u.cname ast.body;
      scanned := ast;
      let ast = { A.body = Cdata_check.callbacks ~cname:u.cname ast.body } in
      (* as parsed: a module of an import cycle may be read (its __all__, its `global`s) before
         it is loaded. An `if TYPE_CHECKING:` block's imports of the program's modules are not
         run-time imports: they are left out here too, so the import-cycle simulation below does
         not take them for ones. (The standard modules' stay: a second pass binds them again.) *)
      let type_only (s : A.stmt) =
        match s.s with
        | A.Import aliases ->
          let kept = List.filter (fun (a : A.alias) -> is_builtin st a.aname || find_file st a.aname = None) aliases in
          if kept = [] then None else Some { s with s = A.Import kept }
        | A.ImportFrom (modname, _, level) ->
          let absolute = from_module u s modname level in
          if is_builtin st absolute || find_file st absolute = None then Some s else None
        | _ -> Some s in
      let parsed = List.concat_map (fun (s : A.stmt) ->
          match s.s with
          | A.If (test, block, []) when (match test.desc with A.Name "TYPE_CHECKING" -> true | _ -> false) ->
            [ { s with s = A.If (test, List.filter_map type_only block, []) } ]
          | _ -> [ s ]) ast.body in
      u.parsed <- { A.body = parsed };
      u.ast <- ast;
      u.types_only <- Hashtbl.fold (fun n () acc -> n :: acc) (W.type_only_names ast.body) [];
      ast
    end in

  let bound_at (s : A.stmt) import n = if not (Hashtbl.mem u.top_lines n) then Hashtbl.replace u.top_lines n (s.sloc.line, import) in
  if not again then begin
    List.iter (fun (s : A.stmt) -> match W.def_name s with Some n -> Hashtbl.replace u.defs n s | None -> ()) ast.body;
    W.with_module_body ast.body (fun () ->
        List.iter (fun (s : A.stmt) -> match s.s with
            | A.FunctionDef f -> bound_at s false f.fname
            | A.ClassDef c -> bound_at s false c.cname
            | A.AnnAssign ({ desc = A.Name n; _ }, _, Some _, _) when W.is_module_constant s -> bound_at s false n
            | _ -> ()) ast.body);
    statement_defs u ast.body;
    Hashtbl.iter (Hashtbl.replace u.defs0) u.defs
  end;
  let import_stmts (s : A.stmt) =
      match s.s with
      | A.Import aliases ->
        let markers = ref [] in
        let kept = List.filter (fun (a : A.alias) ->
            if is_builtin st a.aname || (find_file st a.aname = None && not (is_namespace st a.aname)) then begin
              (* the standard library's: bound here too *)
              bound_at s true (match a.asname with Some x -> x | None -> List.hd (String.split_on_char '.' a.aname));
              true
            end
            else begin
              if find_file st a.aname <> None then begin
                (* the packages above it first: their __init__.py run before it *)
                List.iter (fun p ->
                    ignore (require st u p a.alias_loc);
                    markers := !markers @ [ marker s p ]) (parent_packages st a.aname);
                ignore (require st u a.aname a.alias_loc);
                markers := !markers @ [ marker s a.aname ]
              end;
              (match a.asname with
               | Some x ->
                 bound_at s true x;
                 Hashtbl.replace u.aliases x a.aname;
                 if x = List.nth (String.split_on_char '.' a.aname) (List.length (String.split_on_char '.' a.aname) - 1) then
                   Hashtbl.replace u.exported x ()
               | None ->
                 (* import a.b.c makes a, a.b and a.b.c usable *)
                 let parts = String.split_on_char '.' a.aname in
                 List.iteri (fun i _ ->
                     let p = String.concat "." (List.filteri (fun j _ -> j <= i) parts) in
                     bound_at s true p;
                     Hashtbl.replace u.aliases p p) parts);
              false
            end) aliases in
        (if kept = [] then [] else [ { s with s = A.Import kept } ]) @ !markers
      | A.ImportFrom (modname, names, level) ->
        let absolute = from_module u s modname level in
        let missing = find_file st absolute = None && not (is_namespace st absolute) in
        (* a module of a package beside the program that is not there: say so here *)
        let first = List.hd (String.split_on_char '.' absolute) in
        let in_package = first <> absolute && (find_file st first <> None || is_namespace st first) in
        (* a module of the program's named snakehead would hide the support package (under
           CPython too): rename it, as one named like an unsupported module (Stdmods) *)
        if level = 0 && first = "snakehead" && not !std_importer && (find_file st first <> None || is_namespace st first) then
          error s.sloc "from %s import ...: a module of the program is named snakehead (%s), the name of Snakehead's support package, which it would hide: rename it"
            absolute (rel_path first (find_file st first |> Option.map snd |> Option.value ~default:true));
        if level = 0 && (is_builtin st absolute || (missing && not in_package)) then begin
          List.iter (fun (a : A.alias) -> if a.aname <> "*" then bound_at s true (Option.value a.asname ~default:a.aname)) names;
          [ s ]
        end
        else begin
          if missing then error s.sloc "no module %s beside the program (%s)" absolute (rel_path absolute false);
          let above = List.map (fun p -> ignore (require st u p s.sloc); marker s p) (parent_packages st absolute) in
          let src = if find_file st absolute <> None && not (submodules_of_loading st u absolute names) then Some (require st u absolute s.sloc) else None in
          (* (a TypeVar that hints alone read, there and here: Plain_hints) *)
          let names = match src with
            | None -> names
            | Some v -> List.filter (fun (a : A.alias) ->
                let local = Option.value a.asname ~default:a.aname in
                not (Hashtbl.mem Syntax.Plain_hints.gone (v.display, a.aname) && Hashtbl.mem Syntax.Plain_hints.unread (u.display, local)
                     && (Hashtbl.replace Syntax.Plain_hints.gone (u.display, local) (); true))) names in
          let own = above @ if src <> None then [ marker s absolute ] else [] in
          (* the submodules it imports (from pkg import sub), each after the package *)
          let subs () = List.filter_map (fun (a : A.alias) ->
              let sub = absolute ^ "." ^ a.aname in
              (* (the name may be the submodule already: bound by the package, or, in the second pass
                 over an import cycle, by this very import) *)
              let own = match Option.bind src (fun v -> resolve v a.aname) with None -> true | Some (Mod m) -> m = sub | Some _ -> false in
              if a.aname <> "*" && own && find_file st sub <> None then Some (marker s sub)
              else None) names in
          own @
          match names with
          | [ { aname = "*"; alias_loc; _ } ] -> (
            match src with
            | None -> error alias_loc "from %s import *: %s is a namespace package, which defines nothing" absolute absolute
            | Some v ->
              let targets, stmts = deferring st u ~none:([], []) (fun () -> star_names st u v alias_loc) in
              List.iter (fun (n, t) ->
                  (match Hashtbl.find_opt u.defs n with
                   | Some d ->
                     error alias_loc "from %s import * binds %s, which this module also defines (line %d): rename one, or import names one by one"
                       absolute n d.sloc.line
                   | None -> ());
                  Hashtbl.replace u.exported n ();
                  bound_at s true n;
                  match t with
                  | Def _ -> Hashtbl.remove u.aliases n; Hashtbl.replace u.names n (t, alias_loc)
                  | Mod m -> Hashtbl.remove u.names n; Hashtbl.replace u.aliases n m) targets;
              stmts)
          | _ ->
            let copies = List.filter_map (fun (a : A.alias) ->
                let local = Option.value a.asname ~default:a.aname in
                if a.asname = Some a.aname then Hashtbl.replace u.exported local ();
                bound_at s true local;
                match deferring st u ~none:None (fun () -> Some (import_target st u absolute src a)) with
                | None -> None
                | Some (Def (m, x) as t) when rebound st m x || cycle_variable st u m x ->
                  (* a variable a function of m rebinds (`global x`), or one of a module of this
                     module's import cycle still initialising (its top may assign it again
                     D6): the import copies its value at import time, as CPython's does, into a
                     variable of this module *)
                  let key = bind_key u (m ^ "." ^ x) t a.alias_loc in
                  let l = a.alias_loc in
                  let copy = { A.s = A.Assign ([ A.mk (A.Name local) l ], A.mk (A.Name key) l); sloc = s.sloc } in
                  Hashtbl.remove u.aliases local;
                  Hashtbl.replace u.defs local copy;
                  Some copy
                | Some (Def _ as t) -> Hashtbl.remove u.aliases local; Hashtbl.replace u.names local (t, a.alias_loc); None
                | Some (Mod m) -> Hashtbl.remove u.names local; Hashtbl.replace u.aliases local m; None) names in
            subs () @ copies
        end
      | _ -> [ s ] in
  (* a name only an `if TYPE_CHECKING:` block imports is never bound when CPython runs the
     module: a read of it that runs is CPython's NameError. type_only_guards warns of
     each read and makes it raise that NameError where it runs; annotations are not run (3.14
     evaluates them lazily). *)
  let reads = W.runtime_reads (W.type_only_names ast.body) ast.body in
  Hashtbl.replace type_only_reads u.cname reads;
  (* The twins (Enum_twins) of the typed modules that the imports so far have loaded: an Enum's member
     of any of them may reach dynamic code from here, given by a function or passed to one, so their tops
     have run by then. *)
  let twins (s : A.stmt) =
    (* (a standard module of dynamic code that holds such a member in an Any: socket, http.server) *)
    if (!std_importer && not (Hashtbl.mem Types.dynamic_mods u.cname && List.exists (fun n -> List.mem n std_twins) u.deps)) || Enum_twins.is_twin u.pyname then []
    else begin
      let seen = Hashtbl.create 8 in
      let rec visit acc n =
        if Hashtbl.mem seen n then acc
        else begin
          Hashtbl.replace seen n ();
          match Hashtbl.find_opt st.units n with
          | Some v when (not (Stdmods.in_dir v.path) || List.mem n std_twins) && not (Enum_twins.is_twin n) -> List.fold_left visit (acc @ [ v ]) v.deps
          | _ -> acc
        end in
      let loaded = List.fold_left visit [] u.deps in
      let dynamic (v : unit_) = Hashtbl.mem Types.dynamic_mods v.cname in
      if not (List.exists dynamic (u :: loaded)) then []
      else List.filter_map (fun (v : unit_) ->
          if dynamic v || v == u || List.mem v.pyname st.stack then None
          else match enum_twin st v.pyname with
            | Some (n, _) when not (List.mem n u.deps) -> ignore (require st u n s.sloc); Some (marker s n)
            | _ -> None) loaded
    end in
  let body = List.concat_map (fun (s : A.stmt) ->
      match s.s with
      | A.Import _ | A.ImportFrom _ -> let own = import_stmts s in own @ twins s
      | A.If (test, block, []) when (match test.desc with A.Name "TYPE_CHECKING" -> true | _ -> false) ->
        (* `if TYPE_CHECKING:` (CPython does not run it): its imports bind their names for the
           checker but none is run, so their markers are dropped. The standard modules' imports
           move to the module's top, where the checker binds them (a typing name emits nothing);
           the block stays, with its imports taken out, for the checker to read. *)
        loading_types := u.pyname :: !loading_types;
        let hoisted = Fun.protect ~finally:(fun () -> loading_types := List.tl !loading_types) @@ fun () -> List.concat_map (fun (st : A.stmt) ->
            match st.s with
            | A.Import _ | A.ImportFrom _ ->
              List.filter (fun (r : A.stmt) -> match r.s with A.Import _ | A.ImportFrom _ -> true | _ -> false)
                (import_stmts st)
            | _ -> []) block in
        let rest = List.filter (fun (st : A.stmt) -> match st.s with A.Import _ | A.ImportFrom _ -> false | _ -> true) block in
        hoisted @ [ { s with s = A.If (test, rest, []) } ]
      | _ -> [ s ]) ast.body in
  (* `python -m pkg` imports pkg (its __init__.py, and the packages above it) before it runs
     pkg/__main__.py: the program's first module, when it is a package's __main__, runs the
     package's initialisation first, without binding a name *)
  let body = match u.package with
    | Some p when u.pyname = st.root_py && u.pyname = p ^ ".__main__" ->
      let at : A.stmt = { s = A.Pass; sloc = { Syntax.Ast.line = 1; col = 0; end_line = 1; end_col = 0 } } in
      let markers = List.map (fun q -> ignore (require st u q at.sloc); marker at q) (parent_packages st (p ^ ".__main__")) in
      (* after the docstring, which stays the module's *)
      (match body with
       | ({ s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as doc) :: rest -> doc :: markers @ rest
       | _ -> markers @ body)
    | _ -> body in
  u.ast <- { body };
  (* __name__ assigned at the top: rejected, a compile-time difference (the loader takes each
     module's __name__ as a constant, for m.__name__ and the main guard) *)
  let rec no_dunder_name (s : A.stmt) =
    let targets = match s.s with
      | A.Assign (ts, _) -> List.concat_map W.target_names ts
      | A.AnnAssign (t, _, Some _, _) | A.AugAssign (t, _, _) -> W.target_names t
      | A.For (t, _, _, _) -> W.target_names t
      | A.With (items, _) -> List.concat_map (fun (it : A.withitem) -> match it.optional_vars with Some t -> W.target_names t | None -> []) items
      | A.Import aliases -> List.map (fun (a : A.alias) -> match a.asname with Some x -> x | None -> List.hd (String.split_on_char '.' a.aname)) aliases
      | A.ImportFrom (_, aliases, _) -> List.map (fun (a : A.alias) -> Option.value a.asname ~default:a.aname) aliases
      | A.FunctionDef f -> [ f.fname ]
      | A.ClassDef c -> [ c.cname ]
      | _ -> [] in
    if List.mem "__name__" targets || List.exists (fun e -> List.mem "__name__" (W.walrus_in e)) (W.own_exprs s) then
      error s.sloc "binding __name__ at a module's top (an assignment, import, def or class) is not supported (a compile-time difference from CPython: snakehead takes each module's __name__ as a constant, for m.__name__ and the main guard); use another name";
    match s.s with
    | A.If (_, b, e) | A.While (_, b, e) | A.For (_, _, b, e) -> List.iter no_dunder_name b; List.iter no_dunder_name e
    | A.With (_, b) -> List.iter no_dunder_name b
    | A.Try (b, hs, e, f) ->
      List.iter no_dunder_name b; List.iter (fun (h : A.handler) -> List.iter no_dunder_name h.hbody) hs;
      List.iter no_dunder_name e; List.iter no_dunder_name f
    | A.Match (_, cases) -> List.iter (fun (c : A.match_case) -> List.iter no_dunder_name c.mbody) cases
    | _ -> () in
  List.iter no_dunder_name ast.body;
  (* a name the top both imports and assigns: rejected, as in a function (the imported
     module's variable and this module's would be one) *)
  List.iter (fun (s : A.stmt) ->
      let targets = match s.s with
        | A.Assign (ts, _) -> List.concat_map W.target_names ts
        | A.AnnAssign (t, _, Some _, _) | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> W.target_names t
        | A.With (items, _) -> List.concat_map (fun (it : A.withitem) -> match it.optional_vars with Some t -> W.target_names t | None -> []) items
        | _ -> [] in
      let targets = targets @ List.concat_map W.walrus_in (W.own_exprs s) in
      List.iter (fun n ->
          match Hashtbl.find_opt u.top_lines n with
          | Some (line, true) when Hashtbl.mem u.names n || Hashtbl.mem u.aliases n ->
            error s.sloc "%s is both imported (line %d) and assigned at the module's top: not supported (rename one)" n line
          | _ -> ()) targets) body;
  (* the module's own scope: its definitions hide modules of the same name *)
  let env = Hashtbl.fold (fun d _ env -> Scope.add d { bind = BLocal; since = None; top = true } env) u.defs
      (Hashtbl.fold (fun k m env -> Scope.add k { bind = BMod m; since = None; top = true } env) u.aliases Scope.empty) in
  (* m.x in expressions: the name "m.x" *)
  (* a top-level def's decorators and defaults run where the def is, its body where it is called:
     two scopes (W.def_time); the main guard, `if __name__ == "__main__": main()`, stays as
     written (its __name__ too); a guard with any other body keeps its test as written, for
     W.main_block, and has its body rewritten *)
  u.ast <- { body = List.concat_map (fun (s : A.stmt) ->
      if W.is_main_guard s <> None then [ s ]
      else if W.main_block s <> None then
        match s.s, (in_scope s.sloc (fun () -> rewrite_stmt st u env ~fn_env:env s)).s with
        | A.If (test, _, _), A.If (_, body, orelse) -> [ { s with s = A.If (test, body, orelse) } ]
        | _, r -> [ { s with s = r } ]
      else
        let scope = match s.s with A.FunctionDef _ -> W.def_time s.sloc | _ -> s.sloc in
        in_scope scope (fun () -> rewrite_stmts st u env ~fn_env:env s)) u.ast.body };
  u.ast <- { body = imported_aliases st u u.ast.body };
  (* the definitions as rewritten: what the program reaches is found from them *)
  List.iter (fun (s : A.stmt) -> match W.def_name s with
      | Some n when Hashtbl.mem u.defs n -> Hashtbl.replace u.defs n s
      | _ -> ()) u.ast.body;
  statement_defs ~again:true u u.ast.body;
  u.ast <- { body = u.ast.body @ st.hoisted };
  st.hoisted <- saved_hoisted;
  if again then (st.stack <- []; loading_types := [])
  else begin
    st.stack <- List.tl st.stack;
    st.order <- st.order @ [ u ]
  end;
  if not (Hashtbl.mem st.incomplete u.pyname) then Hashtbl.remove st.provisional u.pyname;
  unordered_last := List.rev !Dynamic.not_in_order_now;
  if !typed then Option.iter (fun key -> keep st u key !dyn (!noted, !constants, !scanned)) key;
  Dynamic.not_in_order_now := unordered

(* What `from absolute import a` binds: a definition of the module (or one it re-exports), or
   a submodule. *)
and import_target (st : state) (u : unit_) absolute (src : unit_ option) (a : A.alias) : target =
  if a.aname = "*" then error a.alias_loc "from %s import * must be the only name imported" absolute;
  let sub = absolute ^ "." ^ a.aname in
  match Option.bind src (fun v -> resolve ~through:(let_through v a.aname a.alias_loc absolute) v a.aname) with
  | Some t -> t
  | None when find_file st sub <> None -> ignore (require st u sub a.alias_loc); Mod sub
  | None when is_namespace st sub -> Mod sub
  | None ->
    Option.iter (miss st) src;
    if (match src with Some v -> hidden v a.aname | None -> false) then not_reexported a.alias_loc absolute a.aname
    else if (match src with Some v -> Hashtbl.mem st.incomplete v.pyname && imports_name v a.aname | None -> false) then
      (* the modules of an import cycle re-export it from each other, and none defines it *)
      error a.alias_loc "cannot import name %s from %s: the modules of an import cycle import it from each other, and none of them defines it" a.aname absolute
    else no_name a.alias_loc absolute a.aname

(* The bindings of an import inside a function: modules, and other modules' definitions as
   names bound for the checker; an import of a built-in module becomes one at the top of the
   module under a name of the function's own. *)
and function_import (st : state) (u : unit_) fname (s : A.stmt) : (string * entry) list =
  let since = Some s.sloc in
  let unknown (a : A.alias) n =
    error a.alias_loc "import %s: there is no such module: neither a standard one Snakehead has (docs/stdlib.md), nor a host API (stubs in snakehead.toml), nor one of the program's own (no %s.py beside it)" n n in
  match s.s with
  | A.Import aliases ->
    List.concat_map (fun (a : A.alias) ->
        if is_stub st a.aname then error a.alias_loc "import %s inside a function: import a host API at the top of the module" a.aname
        else if is_builtin st a.aname then begin
          if String.contains a.aname '.' || a.aname <> "sys" then
            error a.alias_loc "import %s inside a function is not supported: import it at the top of the module" a.aname;
          let local = Option.value a.asname ~default:a.aname in
          let key = Printf.sprintf "%s@%s" local fname in
          st.hoisted <- st.hoisted @ [ { A.s = A.Import [ { a with asname = Some key } ]; sloc = s.sloc } ];
          [ (local, { bind = BKey key; since; top = false }) ]
        end
        else begin
          if find_file st a.aname = None && not (is_namespace st a.aname) then unknown a a.aname;
          if find_file st a.aname <> None then ignore (require st u a.aname a.alias_loc);
          match a.asname with
          | Some x -> [ (x, { bind = BMod a.aname; since; top = false }) ]
          | None ->
            let parts = String.split_on_char '.' a.aname in
            List.mapi (fun i _ ->
                let p = String.concat "." (List.filteri (fun j _ -> j <= i) parts) in
                (p, { bind = BMod p; since; top = false })) parts
        end) aliases
  | A.ImportFrom (modname, names, level) ->
    let absolute = from_module u s modname level in
    if List.exists (fun (a : A.alias) -> a.aname = "*") names then
      error s.sloc "from %s import * is allowed only at the top of a module" absolute;
    if level = 0 && is_builtin st absolute then
      error s.sloc "from %s import ... inside a function is not supported: import it at the top of the module" absolute;
    if find_file st absolute = None && not (is_namespace st absolute) then
      error s.sloc "no module %s beside the program (%s)" absolute (rel_path absolute false);
    let src = if find_file st absolute <> None && not (submodules_of_loading st u absolute names) then Some (require st u absolute s.sloc) else None in
    List.concat_map (fun (a : A.alias) ->
        let local = Option.value a.asname ~default:a.aname in
        match deferring st u ~none:None (fun () -> Some (import_target st u absolute src a)) with
        | None -> []
        | Some (Def (m, x)) when rebound st m x ->
          error a.alias_loc "from %s import %s inside a function: some function of %s rebinds %s (global %s), and CPython's import copies the value it has when the import runs; not supported (a compile-time difference): read %s.%s, or import it at the module's top"
            absolute a.aname absolute x x absolute x
        | Some (Def (m, x) as t) when cycle_variable st u m x ->
          (* a variable of a module of this module's import cycle still initialising: the
             import copies its value into a local, as CPython's does (D6) *)
          let key = bind_key u (m ^ "." ^ x) t a.alias_loc in
          let k = (u.pyname, s.sloc) in
          let l = Option.value ~default:[] (Hashtbl.find_opt fn_copies k) in
          if not (List.mem_assoc local l) then Hashtbl.replace fn_copies k (l @ [ (local, key) ]);
          [ (local, { bind = BLocal; since; top = false }) ]
        | Some (Def (m, x) as t) -> [ (local, { bind = BKey (bind_key u (m ^ "." ^ x) t a.alias_loc); since; top = false }) ]
        | Some (Mod m) -> [ (local, { bind = BMod m; since; top = false }) ]) names
  | _ -> []

(* A dotted chain a.b.c... naming another module's definition: Some (the name "a.b", the
   parts after it). Errors for a module without that name, unless [quiet]. *)
and module_ref (st : state) (u : unit_) (env : env) ~quiet (parts : string list) loc =
  match parts with
  | first :: (_ :: _ as rest) when module_of env first <> None ->
    check_since env first loc;
    let rec walk m prefix = function
      | [] -> None
      | x :: tail ->
        let x = Syntax.Own_member.unmarked x in   (* (a module's name is no member) *)
        let here = prefix ^ "." ^ x in
        let found =
          match find_file st m with
          | Some _ when still_loading st u m && module_of env here <> None -> None
          | Some _ -> let v = require st u m loc in resolve ~through:(made u || (not quiet && let_through v x loc m)) v x
          | None -> None in
        match found with
        | Some (Def _ as t) -> Some (bind_key u here t loc, tail)
        | Some (Mod m') -> walk m' here tail
        | None -> (
          match module_of env here with
          | Some m' -> walk m' here tail
          | None when quiet -> None
          | None ->
            (match find_file st m with Some _ -> miss st (require st u m loc) | None -> ());
            if (match find_file st m with Some _ -> hidden (require st u m loc) x | None -> false) then not_reexported loc m x;
            if absent st u m x then raise (Absent (m, x, tail));
            no_name loc m x)
    in
    walk (Option.get (module_of env first)) first rest
  | _ -> None

(* The module that a whole dotted chain stands for: os.path, xml.etree.ElementTree *)
and module_of_chain (st : state) (u : unit_) (env : env) (parts : string list) loc =
  let rec walk m prefix = function
    | [] -> Some m
    | x :: tail ->
      let here = prefix ^ "." ^ x in
      match (if find_file st m = None || still_loading st u m then None else let v = require st u m loc in resolve ~through:(made u || let_through v x loc m) v x) with
      | Some (Mod m') -> walk m' here tail
      | Some (Def _) -> None
      | None -> Option.bind (module_of env here) (fun m' -> walk m' here tail) in
  match parts with
  | first :: (_ :: _ as rest) -> Option.bind (module_of env first) (fun m -> walk m first rest)
  | _ -> None

(* The class defined inside another (Syntax.Nested) that a dotted chain names (A.B, m.A.B, D.B where D derives
   from A): the name the checker sees it by, and the parts after it. The chain may be of a chain that module_ref
   resolved: [key] a name of [u.names]. *)
and inner_class (st : state) (u : unit_) (env : env) (parts : string list) loc : (string * string list) option =
  let start = match parts with
    | p :: rest when module_of env p = None -> (
      let imported k = Option.bind (Hashtbl.find_opt u.names k) (function (Def (m, x), _) -> Some ((Hashtbl.find st.units m, x), rest) | _ -> None) in
      match lookup env p with
      | Some { bind = BKey k; _ } -> imported k
      | Some { bind = BLocal; top = true; _ } | None -> if Hashtbl.mem u.defs p then Some ((u, p), rest) else imported p
      | _ -> None)
    | _ :: _ :: _ :: _ -> (
      match deferring st u ~none:None (fun () -> module_ref st u env ~quiet:true parts loc) with
      | Some (key, rest) -> Option.bind (Hashtbl.find_opt u.names key) (function (Def (m, x), _) -> Some ((Hashtbl.find st.units m, x), rest) | _ -> None)
      | None -> None)
    | _ -> None in
  let rec walk (at, rest) = match rest with
    | b :: tail -> (match inner_of st at b with Some found -> walk (found, tail) | None -> (at, rest))
    | [] -> (at, rest) in
  match start with
  | None -> None
  | Some ((v, x), rest) ->
    let (v', x'), rest' = walk ((v, x), rest) in
    if List.length rest' = List.length rest then None else Some (inner_key u (v', x') loc, rest')

(* The module a dotted chain a.b.c names, all its parts modules (after `import a.b.c`, `from a
   import b`...), as its Python name: for m.__name__. *)
and module_path (st : state) (u : unit_) (env : env) (parts : string list) loc =
  match parts with
  | first :: rest when module_of env first <> None ->
    check_since env first loc;
    let rec walk m prefix = function
      | [] -> Some m
      | x :: tail ->
        let here = prefix ^ "." ^ x in
        let found = match find_file st m with
          | Some _ when still_loading st u m && module_of env here <> None -> None
          | Some _ -> resolve ~through:(made u) (require st u m loc) x
          | None -> None in
        match (found, module_of env here) with
        | Some (Mod m'), _ -> walk m' here tail
        | Some (Def _), _ -> None
        | None, Some m' -> walk m' here tail
        | None, None -> None
    in
    walk (Option.get (module_of env first)) first rest
  | _ -> None

(* hasattr(m, "name") of a module: of a standard one what CPython's says, whether or not the name is supported here; of
   the program's own whether it defines the name, always and before anything can ask. *)
and module_has (st : state) (u : unit_) (env : env) m x loc =
  let unsure why = error loc "hasattr() of module %s: %s" m why in
  match find_file st m with
  | _ when module_of env (m ^ "." ^ x) <> None -> true   (* (a submodule that is imported) *)
  | Some (path, _) when not (Stdmods.in_dir path) ->
    let whole = not (still_loading st u m) || for_types_alone st u m in
    if not whole then unsure "it is being imported (an import cycle), and what it defines by then is not known when compiling";
    let v = require st u m loc in
    let rec binds (s : A.stmt) = W.def_name s = Some x || (match s.s with
        | A.Assign (ts, _) -> List.exists (fun (t : A.expr) -> List.mem x (W.target_names t)) ts
        | A.AnnAssign ({ desc = A.Name n; _ }, _, value, _) -> n = x && value <> None
        | _ -> false) in
    let dropped (s : A.stmt) = match s.s with A.Delete ts -> List.exists (fun (t : A.expr) -> t.desc = A.Name x) ts | _ -> false in
    if List.exists dropped v.ast.body then unsure (Printf.sprintf "whether %s is there still is known only when the program runs" x);
    let imports (s : A.stmt) = List.mem x (W.import_names s) in
    if List.mem x v.types_only then false
    else if List.exists binds v.ast.body || List.exists imports v.ast.body || Hashtbl.mem v.names x || Hashtbl.mem v.aliases x then true
    else if List.mem x [ "__name__"; "__file__"; "__doc__"; "__dict__"; "__spec__"; "__loader__"; "__package__"; "__builtins__" ] then true
    else if Hashtbl.mem v.defs x then unsure (Printf.sprintf "whether %s is assigned is known only when the program runs" x)
    else false
  | _ -> (match Stdmods.defines m x with Ok b -> b | Error why -> unsure why)

(* The answer of hasattr(m, "name") for a module m, where [e] is one; of a test made of them (not, and,
   or), its answer where they decide it: what it leaves out is not compiled, so that it may use the names
   that are not there, as CPython never runs it. *)
and module_test (st : state) (u : unit_) (env : env) (e : A.expr) : bool option =
  match e.desc with
  | A.Call ({ desc = A.Name "hasattr"; _ }, [ m; { desc = A.Constant (A.Str x); _ } ], [])
    when lookup env "hasattr" = None && not (Hashtbl.mem u.defs "hasattr" || Hashtbl.mem u.names "hasattr") -> (
    match W.dotted_parts m with
    | None -> None
    | Some parts -> (
      match module_path st u env parts e.loc with
      | Some path ->
        top_use u (List.hd parts);
        Some (module_has st u env path x e.loc)
      | None -> (
        (* sys and array are no files: an import at the module's top binds them *)
        let bound (s : A.stmt) = match s.s with
          | A.Import aliases ->
            List.find_map (fun (a : A.alias) ->
                if List.mem a.aname [ "sys"; "array" ] && [ Option.value a.asname ~default:a.aname ] = parts then Some a.aname else None) aliases
          | _ -> None in
        match parts, List.find_map bound u.ast.body with
        | [ n ], Some path when (match lookup env n with Some { top; _ } -> top | None -> true) -> Some (module_has st u env path x e.loc)
        | _ -> None)))
  | A.UnaryOp (A.Not, a) -> Option.map not (module_test st u env a)
  | A.BoolOp (o, xs) ->
    let stop = o = A.Or in
    let rec go = function
      | [] -> Some (not stop)
      | x :: rest -> (match module_test st u env x with
          | Some v when v = stop -> Some v
          | Some _ -> go rest
          | None -> None) in
    go xs
  | _ -> None

(* The operands of an `and` or an `or` that can run: none after one whose answer ends it, and of those that
   cannot end it only the last. *)
and live_operands (st : state) (u : unit_) (env : env) o (xs : A.expr list) =
  match xs with
  | [] | [ _ ] -> xs
  | x :: rest -> (match module_test st u env x with
      | Some v when v = (o = A.Or) -> [ x ]
      | Some _ -> live_operands st u env o rest
      | None -> x :: live_operands st u env o rest)

and rewrite_expr (st : state) (u : unit_) (env : env) (e : A.expr) : A.expr =
  let r = rewrite_expr st u env in
  match e.desc with
  | A.Call ({ desc = A.Name "hasattr"; _ }, _, _) when module_test st u env e <> None ->
    { e with desc = A.Constant (A.Bool (Option.get (module_test st u env e))) }
  | A.Attribute (b, "__name__") when (match W.dotted_parts b with Some parts -> module_path st u env parts e.loc <> None | None -> false) ->
    let m = Option.get (module_path st u env (Option.get (W.dotted_parts b)) e.loc) in
    { e with desc = A.Constant (A.Str (dunder_name st m)) }
  | A.Name "__name__" when lookup env "__name__" = None -> { e with desc = A.Constant (A.Str (dunder_name st u.pyname)) }
  | A.Attribute _ when (match W.dotted_parts e with Some parts -> receivers_class st u env parts e.loc <> None | None -> false) ->
    let key, tail = Option.get (receivers_class st u env (Option.get (W.dotted_parts e)) e.loc) in
    List.fold_left (fun (acc : A.expr) x -> { A.desc = A.Attribute (acc, x); loc = e.loc }) { A.desc = A.Name key; loc = e.loc } tail
  | A.Attribute _ when (match W.dotted_parts e with Some parts -> inner_class st u env parts e.loc <> None | None -> false) ->
    let parts = Option.get (W.dotted_parts e) in
    top_use u (List.hd parts);
    let key, tail = Option.get (inner_class st u env parts e.loc) in
    List.fold_left (fun (acc : A.expr) x -> { A.desc = A.Attribute (acc, x); loc = e.loc }) { A.desc = A.Name key; loc = e.loc } tail
  | A.Constant (A.Str s) when not !recording && String.contains s '.'
                             && (match W.parse_string_annotation e.loc s with
                                 | x -> W.exists_expr (fun x -> match W.dotted_parts x with Some (_ :: _ :: _ as p) -> inner_class st u env p e.loc <> None | _ -> false) x
                                 | exception Syntax.Diag.Error _ -> false) ->
    r (W.parse_string_annotation e.loc s)
  | A.Attribute _ when (match W.dotted_parts e with Some (p :: _ :: _) -> module_of env p <> None | _ -> false) -> (
    (match W.dotted_parts e with
     | Some (p :: _) when (match lookup env p with Some { top = true; _ } -> true | _ -> false) -> top_use u p
     | _ -> ());
    match deferring st u ~none:None (fun () -> module_ref st u env ~quiet:false (Option.get (W.dotted_parts e)) e.loc) with
    | Some (name, tail) ->
      List.fold_left (fun (acc : A.expr) x -> { A.desc = A.Attribute (acc, x); loc = e.loc }) { A.desc = A.Name name; loc = e.loc } tail
    | None -> (
      let parts = Option.get (W.dotted_parts e) in
      match deferring st u ~none:None (fun () -> module_of_chain st u env parts e.loc) with
      | Some m when module_as_value st u m -> meet_module st u e m
      | Some _ ->
        let n = String.concat "." parts in
        error e.loc "module %s is used as a value: only %s.name is supported (a module's type, types.ModuleType, says nothing of its names, so the subset cannot type it)" n n
      | None -> e)
    | exception Absent (m, x, tail) ->
      if first_of_marked u then begin
        if !absent_read = None then absent_read := (try no_name e.loc m x with err -> Some (!Syntax.Diag.file, err))
      end else
      Syntax.Diag.warn Syntax.Diag.Raises e.loc ~hint:"test hasattr() of the module first"
        "module %s has no name %s: AttributeError when it runs, as in CPython" m x;
      let at desc = { A.desc; loc = e.loc } in
      let raises = at (A.Call (at (A.Name Names.module_attribute), [ at (A.Constant (A.Str (if m = "os.path" then "posixpath" else m))); at (A.Constant (A.Str x)) ], [])) in
      List.fold_left (fun acc x -> at (A.Attribute (acc, x))) raises tail)
  (* the names that OSError had before Python 3.3, and still has *)
  | A.Name ("EnvironmentError" | "IOError") when (match lookup env (match e.desc with A.Name n -> n | _ -> "") with None -> true | Some _ -> false) ->
    { e with desc = A.Name "OSError" }
  | A.Name n -> (
    match lookup env n with
    | Some { bind = BKey k; _ } -> check_since env n e.loc; { e with desc = A.Name k }
    | Some { bind = BMod m; _ } when module_as_value st u m -> meet_module st u e m
    | Some { bind = BMod m; _ } ->
      error e.loc "module %s is used as a value: only %s.name is supported (a module's type, types.ModuleType, says nothing of its names, so the subset cannot type it)"
        (if m = n then n else n ^ " (" ^ m ^ ")") n
    | Some { bind = BLocal; top = true; _ } | None -> top_use u n; e
    | Some { bind = BLocal; _ } -> e)
  | A.Constant (A.Str s) ->
    (* a string annotation naming m.X: bind the name for the checker *)
    (try
       let x = W.parse_string_annotation e.loc s in
       let rec scan (x : A.expr) =
         (match W.dotted_parts x with Some parts -> ignore (module_ref st u env ~quiet:true parts e.loc) | None -> ());
         match x.desc with
         | A.BinOp (a, _, b) | A.Subscript (a, b) -> scan a; scan b
         | A.Tuple xs | A.List xs -> List.iter scan xs
         | _ -> ()
       in
       scan x
     with Syntax.Diag.Error _ -> ());
    e
  | A.BoolOp (o, xs) -> (
    match live_operands st u env o xs with
    | [ x ] -> r x
    | xs -> { e with desc = A.BoolOp (o, List.map r xs) })
  | A.NamedExpr (a, b) -> { e with desc = A.NamedExpr (r a, r b) }
  | A.BinOp (a, o, b) -> { e with desc = A.BinOp (r a, o, r b) }
  | A.UnaryOp (o, a) -> { e with desc = A.UnaryOp (o, r a) }
  | A.Lambda (args, b) ->
    let inner = within env (List.map (fun n -> (n, { bind = BLocal; since = None; top = false })) (arg_names args)) in
    let args = rewrite_args st u env args in
    let kept = match !receiver with Some (n, _) when List.mem n (arg_names args) -> None | r -> r in
    { e with desc = A.Lambda (args, with_receiver kept (fun () -> in_scope e.loc (fun () -> rewrite_expr st u inner b))) }
  | A.IfExp (a, b, c) -> (
    match module_test st u env a with
    | Some v -> r (if v then b else c)
    | None -> { e with desc = A.IfExp (r a, r b, r c) })
  | A.Dict (ks, vs) -> { e with desc = A.Dict (List.map (Option.map r) ks, List.map r vs) }
  | A.Set xs -> { e with desc = A.Set (List.map r xs) }
  | A.ListComp (x, cs) -> let cs, inner = rewrite_comps st u env cs in { e with desc = A.ListComp (rewrite_expr st u inner x, cs) }
  | A.SetComp (x, cs) -> let cs, inner = rewrite_comps st u env cs in { e with desc = A.SetComp (rewrite_expr st u inner x, cs) }
  | A.DictComp (k, v, cs) ->
    let cs, inner = rewrite_comps st u env cs in
    { e with desc = A.DictComp (rewrite_expr st u inner k, rewrite_expr st u inner v, cs) }
  | A.GeneratorExp (x, cs) -> let cs, inner = rewrite_comps st u env cs in { e with desc = A.GeneratorExp (rewrite_expr st u inner x, cs) }
  | A.Yield x -> { e with desc = A.Yield (Option.map r x) }
  | A.YieldFrom x -> { e with desc = A.YieldFrom (r x) }
  | A.Await x -> { e with desc = A.Await (r x) }
  | A.Compare (a, ops, cs) -> { e with desc = A.Compare (r a, ops, List.map r cs) }
  | A.Call (f, args, kws) ->
    { e with desc = A.Call (r f, List.map r args, List.map (fun (k : A.keyword) -> { k with value = r k.value }) kws) }
  | A.FormattedValue (v, c, spec) -> { e with desc = A.FormattedValue (r v, c, Option.map r spec) }
  | A.JoinedStr xs -> { e with desc = A.JoinedStr (List.map r xs) }
  | A.Attribute (b, x) -> { e with desc = A.Attribute (r b, x) }
  | A.Subscript (a, b) -> { e with desc = A.Subscript (r a, r b) }
  | A.Starred a -> { e with desc = A.Starred (r a) }
  | A.List xs -> { e with desc = A.List (List.map r xs) }
  | A.Tuple xs -> { e with desc = A.Tuple (List.map r xs) }
  | A.Slice (a, b, c) -> { e with desc = A.Slice (Option.map r a, Option.map r b, Option.map r c) }
  | A.Constant _ -> e

(* A comprehension's generators: the first iterable in the enclosing scope, the rest (and the
   element) where the targets so far are locals. *)
and rewrite_comps (st : state) (u : unit_) (env : env) (cs : A.comprehension list) =
  let inner = ref env in
  let cs = List.mapi (fun i (c : A.comprehension) ->
      let iter = rewrite_expr st u (if i = 0 then env else !inner) c.iter in
      inner := within !inner (List.map (fun n -> (n, { bind = BLocal; since = None; top = false })) (target_names c.target));
      { A.target = c.target; iter; ifs = List.map (rewrite_expr st u !inner) c.ifs }) cs in
  (cs, !inner)

and rewrite_args (st : state) (u : unit_) (env : env) (a : A.arguments) =
  let r = rewrite_expr st u env in
  let arg (x : A.arg) = { x with annotation = Option.map (fun a -> in_annotation (fun () -> r a)) x.annotation } in
  { A.posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
           kwonlyargs = List.map arg a.kwonlyargs; kw_defaults = List.map (Option.map r) a.kw_defaults;
           kwarg = Option.map arg a.kwarg; defaults = List.map r a.defaults }

(* A store into another module's name (`m.X = v`, `m.X += 1`, `for m.X in ...`, `del m.X`):
   not supported yet, rejected when compiling. A store into what the name holds (`m.X.f = v`,
   `m.X[i] = v`) is supported. *)
(* [form]: the statement as the error shows it, around the name. *)
and no_module_store (st : state) (u : unit_) (env : env) ?(form = fun n -> n ^ " = ...") (t : A.expr) =
  match t.desc with
  | A.Attribute _ when (match W.dotted_parts t with
      | Some parts -> (match inner_class st u env parts t.loc, receivers_class st u env parts t.loc with Some (_, []), _ | _, Some (_, []) -> true | _ -> false)
      | None -> false) ->
    let name = Option.get (W.dotted_name t) in
    error t.loc "%s: %s is a class defined inside a class, which cannot be given another value yet" (form name) name
  | A.Tuple xs | A.List xs -> List.iter (no_module_store st u env ~form) xs
  | A.Starred x -> no_module_store st u env ~form x
  | A.Attribute _ -> (
    match W.dotted_parts t with
    | Some (p :: (_ :: _ as rest)) when module_of env p <> None -> (
      match module_ref st u env ~quiet:true (p :: rest) t.loc with
      | Some (_, []) ->
        let name = String.concat "." (p :: rest) in
        if String.starts_with ~prefix:"del " (form name) then
          error t.loc "deleting another module's name (%s) is not supported yet: delete it in its own module" (form name)
        else error t.loc "assigning another module's name (%s) is not supported yet: assign it in its own module" (form name)
      | _ -> ())
    | _ -> ())
  | _ -> ()

(* [s] rewritten; of an `if` that a module's hasattr() decides (module_test), the statements that run. The
   other branch stays, and is compiled, where it decides what the rest means: a name of the module's that it
   makes the function's, a global, a yield.
   [env]: the scope the statement is in; [fn_env]: the scope a function defined here sees
   (in a class body, the scope around the class: a method does not see the class's names). *)
and rewrite_stmts (st : state) (u : unit_) (env : env) ~(fn_env : env) (s : A.stmt) : A.stmt list =
  let ordinary () = [ rewrite_stmt st u env ~fn_env s ] in
  match s.s with
  | A.Import _ | A.ImportFrom _ when Hashtbl.mem inside_blocks (u.pyname, s.sloc) -> import_markers st u s
  | A.If (t, x, y) when W.main_block s = None -> (
    match module_test st u env t with
    | None -> ordinary ()
    | Some v ->
      let live, dead = if v then (x, y) else (y, x) in
      let assigned, globals = scope_names dead in
      let hides n = (Hashtbl.mem u.defs n || Hashtbl.mem u.aliases n || Hashtbl.mem u.names n)
                    && (match lookup env n with Some { top; _ } -> not top | None -> false) in
      if globals <> [] || List.exists hides assigned || W.contains_yield dead then ordinary ()
      else match List.concat_map (rewrite_stmts st u env ~fn_env) live with
        | [] -> [ { s with s = A.Pass } ]
        | live -> live)
  | _ -> ordinary ()

(* An import inside a function: where the modules' initialisation runs, and the names that it copies *)
and import_markers (st : state) (u : unit_) (st' : A.stmt) : A.stmt list =
  let copies = List.map (fun (local, key) ->
      { st' with A.s = A.Assign ([ A.mk (A.Name local) st'.sloc ], A.mk (A.Name key) st'.sloc) })
      (Option.value ~default:[] (Hashtbl.find_opt fn_copies (u.pyname, st'.sloc))) in
  match function_markers st st' ~need:(fun p -> ignore (require st u p st'.sloc))
          (fun modname level -> from_module u st' modname level) with
  | [] when copies = [] -> [ { st' with s = A.Pass } ]
  | ms -> ms @ copies

and rewrite_stmt (st : state) (u : unit_) (env : env) ~(fn_env : env) (s : A.stmt) : A.stmt =
  let r = rewrite_expr st u env and b = List.concat_map (rewrite_stmts st u env ~fn_env) in
  (match s.s with
   | A.Assign (ts, _) -> List.iter (no_module_store st u env) ts
   | A.AnnAssign (t, _, _, _) -> no_module_store st u env t
   | A.Delete ts -> List.iter (no_module_store st u env ~form:(fun n -> "del " ^ n)) ts
   | A.AugAssign (t, op, _) -> no_module_store st u env ~form:(fun n -> Printf.sprintf "%s %s= ..." n (binop_text op)) t
   | A.For (t, _, _, _) -> no_module_store st u env ~form:(fun n -> "for " ^ n ^ " in ...") t
   | A.With (items, _) ->
     List.iter (fun (it : A.withitem) -> Option.iter (no_module_store st u env ~form:(fun n -> "with ... as " ^ n)) it.optional_vars) items
   | _ -> ());
  let d = match s.s with
    | A.FunctionDef f ->
      let nested = nested_imports f.body in
      List.iter (fun (s : A.stmt) -> Hashtbl.replace inside_blocks (u.pyname, s.sloc) ()) nested;
      let assigned, globals = scope_names f.body in
      let locals = List.filter (fun n -> not (List.mem n globals)) (arg_names f.fargs @ assigned) in
      let imported = List.concat_map (fun (st' : A.stmt) -> function_import st u f.fname st') (f.body @ nested) in
      List.iter (fun (n, e) ->
          if List.mem n locals then
            error (Option.value e.since ~default:s.sloc) "%s is both imported and assigned in %s: not supported (rename one)" n f.fname)
        imported;
      let inner = within fn_env (imported @ List.map (fun n -> (n, { bind = BLocal; since = None; top = false })) locals) in
      let kept = match !receiver with Some (n, _) when not !method_def && List.mem n locals -> None | r -> r in
      method_def := false;
      let body = with_receiver kept (fun () -> in_scope s.sloc (fun () -> List.concat_map (fun (st' : A.stmt) ->
          match st'.s with
          | A.Import _ | A.ImportFrom _ -> import_markers st u st'
          | _ -> rewrite_stmts st u inner ~fn_env:inner st') f.body)) in
      A.FunctionDef { f with fargs = rewrite_args st u env f.fargs; body; decorators = List.map r f.decorators;
                             returns = Option.map (fun a -> in_annotation (fun () -> r a)) f.returns }
    | A.ClassDef c ->
      let assigned, _ = scope_names c.cbody in
      let inner = within env (List.map (fun n -> (n, { bind = BLocal; since = None; top = false })) assigned) in
      let cbody = List.map (fun (st' : A.stmt) ->
          match st'.s with
          | A.Import _ | A.ImportFrom _ -> error st'.sloc "an import in a class body is not supported: import at the top of the module"
          | A.FunctionDef { fname; fargs = a; decorators; body; _ } ->
            let is n = List.exists (fun (d : A.expr) -> d.desc = A.Name n) decorators in
            let first = match a.posonlyargs @ a.args with
              | p :: _ when not (is "staticmethod") && fname <> "__new__" && not (List.mem p.name (fst (scope_names body))) -> Some (p.name, c.cname)
              | _ -> None in
            method_def := true;
            Fun.protect ~finally:(fun () -> method_def := false) (fun () -> with_receiver first (fun () -> rewrite_stmt st u inner ~fn_env st'))
          | _ -> rewrite_stmt st u inner ~fn_env st') c.cbody in
      A.ClassDef { c with bases = List.map r c.bases; keywords = List.map (fun (k : A.keyword) -> { k with value = r k.value }) c.keywords;
                          cbody; cdecorators = List.map r c.cdecorators }
    | A.Return x -> A.Return (Option.map r x)
    | A.Delete xs -> A.Delete (List.map r xs)
    | A.Assign (ts, v) -> A.Assign (List.map r ts, r v)
    | A.AugAssign (t, o, v) -> A.AugAssign (r t, o, r v)
    | A.AnnAssign (t, a, v, simple) -> A.AnnAssign (r t, in_annotation (fun () -> r a), Option.map r v, simple)
    | A.For (t, it, x, y) -> A.For (r t, r it, b x, b y)
    | A.While (t, x, y) -> A.While (r t, b x, b y)
    | A.If (t, x, y) -> A.If (r t, b x, b y)
    | A.With (items, x) ->
      A.With (List.map (fun (it : A.withitem) -> { A.context_expr = r it.context_expr; optional_vars = Option.map r it.optional_vars }) items, b x)
    | A.Raise (x, y) -> A.Raise (Option.map r x, Option.map r y)
    | A.Try (x, hs, y, z) -> A.Try (b x, List.map (fun (h : A.handler) -> { h with htype = Option.map r h.htype; hbody = b h.hbody }) hs, b y, b z)
    | A.Assert (x, y) -> A.Assert (r x, Option.map r y)
    | A.Expr x -> A.Expr (r x)
    | A.Match (x, cases) ->
      let rec rp (p : A.pattern) : A.pattern =
        let d = match p.p with
          | A.MatchValue e -> A.MatchValue (r e)
          | (A.MatchSingleton _ | A.MatchStar _) as d -> d
          | A.MatchSequence ps -> A.MatchSequence (List.map rp ps)
          | A.MatchOr ps -> A.MatchOr (List.map rp ps)
          | A.MatchMapping (ks, ps, rest) -> A.MatchMapping (List.map r ks, List.map rp ps, rest)
          | A.MatchClass (c, ps, kws, kps) -> A.MatchClass (r c, List.map rp ps, kws, List.map rp kps)
          | A.MatchAs (q, n) -> A.MatchAs (Option.map rp q, n) in
        { p with p = d } in
      A.Match (r x, List.map (fun (c : A.match_case) -> { A.pattern = rp c.pattern; guard = Option.map r c.guard; mbody = b c.mbody }) cases)
    | (A.Import _ | A.ImportFrom _ | A.Global _ | A.Nonlocal _ | A.Pass | A.Break | A.Continue) as d -> d
  in
  { s with s = d }

(* -- import cycles ---------------------------------------------------------------- *)

(* After the first module is loaded: the modules an import cycle left with names unresolved
   (a name of a module that was still being loaded, or of one left so), loaded again in a
   second pass, with every module's names now bound, until none is left; a pass that resolves
   nothing more is the last, where a name that does not resolve is an error (a name the
   cycle's modules import from each other, none defining it, or a missing one). *)
let rec settle (st : state) =
  let todo = List.filter (fun (u : unit_) -> Hashtbl.mem st.incomplete u.pyname) st.order in
  if todo <> [] then begin
    let size () = Hashtbl.fold (fun _ (u : unit_) n -> n + Hashtbl.length u.names + Hashtbl.length u.aliases) st.units 0 in
    let before = size () in
    Hashtbl.reset st.provisional;
    List.iter (fun (u : unit_) -> Hashtbl.replace st.provisional u.pyname ()) todo;
    Hashtbl.reset st.incomplete;
    List.iter (fun (u : unit_) -> load_module ~again:true st u) todo;
    let left = List.filter (fun (u : unit_) -> Hashtbl.mem st.incomplete u.pyname) st.order in
    if left <> [] && size () = before && List.length left = List.length todo then begin
      st.strict <- true;
      List.iter (fun (u : unit_) -> load_module ~again:true st u) left
    end
    else settle st
  end
