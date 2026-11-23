(* The front end as one call: load the program's modules, parse, check, definite
   assignment, effects (specification 7.2).

   A program is its first module (the file given, or a package's __main__.py) and the
   modules it imports from beside it, as CPython finds them with the first module's
   directory first on sys.path. Each becomes its own C++ module, so the modules must not
   import each other in a cycle (C++ modules cannot). The loader:

   - finds and parses each module, depth first, rejecting a cycle at the import that closes
     it;
   - resolves `from m import x` to the definition it names (through re-exports), and
     rewrites `m.x` (after `import m`, `import pkg.m`, `from pkg import m`) into the name
     "m.x", which the checker sees bound to the definition;
   - finds what the program reaches from its roots across modules: only that is checked and
     compiled, as in a program of one module;
   - checks the modules with the imported ones first, then runs the effects (raises, faults,
     realtime, escapes) over the whole program, since a subclass in an importing module can
     override a method of the imported one. *)

module A = Syntax.Ast
open Hir

let error = Syntax.Diag.error

(* The module's C++ name: the file's name made an identifier (my-prog -> my_prog,
   class -> class_). *)
let identifier base =
  let ok c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '_' in
  let s = String.map (fun c -> if ok c then c else '_') base in
  let s = if s = "" || (s.[0] >= '0' && s.[0] <= '9') then "m_" ^ s else s in
  Names.cpp s

let module_name file = identifier (Filename.remove_extension (Filename.basename file))

(* A dotted Python module name as a C++ module name: each part an identifier, without the
   double underscores C++ reserves (a package's __main__ is main_). *)
let cpp_module_name pyname =
  let part p =
    if p = "__main__" then "main_"
    else
      let s = identifier p in
      let b = Buffer.create (String.length s) in
      String.iteri (fun i c -> if not (c = '_' && i > 0 && s.[i - 1] = '_') then Buffer.add_char b c) s;
      Buffer.contents b
  in
  String.concat "." (List.map part (String.split_on_char '.' pyname))

(* -- loading ---------------------------------------------------------------------- *)

(* What a name of a module stands for: a definition (module, name) or a module. *)
type target = Def of string * string | Mod of string

type unit_ = {
  pyname : string;  (** the dotted Python name ("geometry.vec"); the first module's file name *)
  cname : string;  (** the C++ module name *)
  path : string;  (** the file *)
  display : string;  (** the file as errors name it *)
  rel : string;  (** the file as tracebacks and the source map name it *)
  package : string option;  (** the package relative imports start from *)
  mutable ast : A.module_;
  defs : (string, A.stmt) Hashtbl.t;  (** its top-level definitions *)
  names : (string, target * A.loc) Hashtbl.t;  (** names its imports bind, and "m.x" for m.x *)
  aliases : (string, string) Hashtbl.t;  (** module names its imports make usable: "geometry.vec" -> module *)
  mutable deps : string list;  (** the modules it imports (Python names) *)
}

(* Modules snakehead knows itself, and the first parts of their names. *)
let builtin_modules = [ "math"; "random"; "sys"; "time"; "typing"; "dataclasses"; "collections"; "enum"; "types"; "snakehead" ]

type state = { root_dir : string; stubs : Project.stubspec list; units : (string, unit_) Hashtbl.t;
               mutable order : unit_ list; mutable stack : string list }

let is_builtin st n =
  List.mem (List.hd (String.split_on_char '.' n)) builtin_modules
  || List.exists (fun (sp : Project.stubspec) -> sp.module_name = n) st.stubs

(* The file of a module beside the program: a package's __init__.py first, as CPython. *)
let find_file st pyname =
  let base = List.fold_left (fun d p -> d ^ "/" ^ p) st.root_dir (String.split_on_char '.' pyname) in
  let init = base ^ "/__init__.py" in
  if Sys.file_exists init then Some (init, true)
  else if Sys.file_exists (base ^ ".py") then Some (base ^ ".py", false)
  else None

(* A directory of modules without __init__.py: a namespace package, which defines nothing. *)
let is_namespace st pyname =
  let base = List.fold_left (fun d p -> d ^ "/" ^ p) st.root_dir (String.split_on_char '.' pyname) in
  Sys.file_exists base && Sys.is_directory base

let rel_path pyname is_pkg =
  let parts = String.split_on_char '.' pyname in
  String.concat "/" parts ^ if is_pkg then "/__init__.py" else ".py"

let rec dotted (e : A.expr) =
  match e.desc with
  | A.Name n -> Some [ n ]
  | A.Attribute (b, x) -> Option.map (fun d -> d @ [ x ]) (dotted b)
  | _ -> None

let new_unit ~pyname ~cname ~path ~display ~rel ~package ast =
  { pyname; cname; path; display; rel; package; ast; defs = Hashtbl.create 16; names = Hashtbl.create 16;
    aliases = Hashtbl.create 8; deps = [] }

(* The unit [u] needs module [n]: load it (depth first) unless it is loaded; a module still
   being loaded is a cycle, rejected at [loc] in [u]'s file. *)
let rec require st (u : unit_) (n : string) (loc : A.loc) : unit_ =
  if not (List.mem n u.deps) && n <> u.pyname then u.deps <- u.deps @ [ n ];
  match Hashtbl.find_opt st.units n with
  | Some v when List.mem n st.stack ->
    (* the stack holds the modules being loaded, innermost first: n ... u *)
    let rec upto acc = function [] -> acc | x :: rest -> if x = n then x :: acc else upto (x :: acc) rest in
    let chain = upto [] st.stack @ [ n ] in
    Syntax.Diag.file := u.display;
    ignore v;
    error loc "circular import: %s; C++ modules cannot import each other, so move what they share into a module both import"
      (String.concat " imports " chain)
  | Some v -> v
  | None ->
    let path, is_pkg = match find_file st n with
      | Some f -> f
      | None -> Syntax.Diag.file := u.display; error loc "no module %s beside the program (%s)" n (rel_path n false) in
    let package = if is_pkg then Some n else (match String.rindex_opt n '.' with Some k -> Some (String.sub n 0 k) | None -> None) in
    let v = new_unit ~pyname:n ~cname:(cpp_module_name n) ~path ~display:path ~rel:(rel_path n is_pkg) ~package
        (A.{ body = [] }) in
    load st v;
    Syntax.Diag.file := u.display;
    v

(* Parse [u], load what it imports, resolve and rewrite its uses of them. *)
and load st (u : unit_) =
  Hashtbl.replace st.units u.pyname u;
  st.stack <- u.pyname :: st.stack;
  Syntax.Diag.file := u.display;
  let ast = Syntax.Parse.module_ (Syntax.Parse.read_file u.path) in
  List.iter (fun (s : A.stmt) -> match Check.def_name s with Some n -> Hashtbl.replace u.defs n s | None -> ()) ast.body;
  let body = List.filter_map (fun (s : A.stmt) ->
      match s.s with
      | A.Import aliases ->
        let kept = List.filter (fun (a : A.alias) ->
            if is_builtin st a.aname || (find_file st a.aname = None && not (is_namespace st a.aname)) then true
            else begin
              if find_file st a.aname <> None then ignore (require st u a.aname a.alias_loc);
              (match a.asname with
               | Some x -> Hashtbl.replace u.aliases x a.aname
               | None ->
                 (* import a.b.c makes a, a.b and a.b.c usable *)
                 let parts = String.split_on_char '.' a.aname in
                 List.iteri (fun i _ ->
                     let p = String.concat "." (List.filteri (fun j _ -> j <= i) parts) in
                     Hashtbl.replace u.aliases p p) parts);
              false
            end) aliases in
        if kept = [] then None else Some { s with s = A.Import kept }
      | A.ImportFrom (modname, names, level) ->
        let absolute =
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
          end in
        let missing = find_file st absolute = None && not (is_namespace st absolute) in
        (* a module of a package beside the program that is not there: say so here *)
        let first = List.hd (String.split_on_char '.' absolute) in
        let in_package = first <> absolute && (find_file st first <> None || is_namespace st first) in
        if level = 0 && (is_builtin st absolute || (missing && not in_package)) then Some s
        else begin
          if missing then error s.sloc "no module %s beside the program (%s)" absolute (rel_path absolute false);
          let src = if find_file st absolute <> None then Some (require st u absolute s.sloc) else None in
          List.iter (fun (a : A.alias) ->
              if a.aname = "*" then error a.alias_loc "from %s import * is not supported" absolute;
              let local = Option.value a.asname ~default:a.aname in
              let sub = absolute ^ "." ^ a.aname in
              match Option.bind src (fun v -> resolve v a.aname) with
              | Some (Def _ as t) -> Hashtbl.replace u.names local (t, a.alias_loc)
              | Some (Mod m) -> Hashtbl.replace u.aliases local m
              | None when find_file st sub <> None ->
                ignore (require st u sub a.alias_loc);
                Hashtbl.replace u.aliases local sub
              | None when is_namespace st sub -> Hashtbl.replace u.aliases local sub
              | None -> error a.alias_loc "module %s has no name %s" absolute a.aname) names;
          None
        end
      | _ -> Some s) ast.body in
  u.ast <- { body };
  (* m.x in expressions: the name "m.x" *)
  u.ast <- { body = List.map (rewrite_stmt st u) u.ast.body };
  st.stack <- List.tl st.stack;
  st.order <- st.order @ [ u ]

(* What name [x] of module [v] stands for, as seen from [u] (which needs [v] loaded). *)
and resolve (v : unit_) x =
  if Hashtbl.mem v.defs x then Some (Def (v.pyname, x))
  else match Hashtbl.find_opt v.names x with
    | Some (t, _) -> Some t
    | None -> Option.map (fun m -> Mod m) (Hashtbl.find_opt v.aliases x)

(* A dotted chain a.b.c... naming another module's definition: Some (the name "a.b", the
   parts after it). Errors for a module without that name, unless [quiet]. *)
and module_ref st (u : unit_) ~quiet (parts : string list) loc =
  match parts with
  | first :: (_ :: _ as rest) when Hashtbl.mem u.aliases first && not (Hashtbl.mem u.defs first) ->
    let rec walk m prefix = function
      | [] -> None
      | x :: tail ->
        let here = prefix ^ "." ^ x in
        let found =
          match find_file st m with
          | Some _ -> resolve (require st u m loc) x
          | None -> None in
        match found with
        | Some (Def _ as t) -> Hashtbl.replace u.names here (t, loc); Some (here, tail)
        | Some (Mod m') -> walk m' here tail
        | None -> (
          match Hashtbl.find_opt u.aliases here with
          | Some m' -> walk m' here tail
          | None -> if quiet then None else error loc "module %s has no name %s" m x)
    in
    walk (Hashtbl.find u.aliases first) first rest
  | _ -> None

and rewrite_expr st u (e : A.expr) : A.expr =
  let r = rewrite_expr st u in
  match e.desc with
  | A.Attribute _ when (match dotted e with Some (p :: _ :: _) -> Hashtbl.mem u.aliases p && not (Hashtbl.mem u.defs p) | _ -> false) -> (
    match module_ref st u ~quiet:false (Option.get (dotted e)) e.loc with
    | Some (name, tail) ->
      List.fold_left (fun (acc : A.expr) x -> { A.desc = A.Attribute (acc, x); loc = e.loc }) { A.desc = A.Name name; loc = e.loc } tail
    | None -> e)
  | A.Constant (A.Str s) ->
    (* a string annotation naming m.X: bind the name for the checker *)
    (try
       let x = Check.parse_string_annotation e.loc s in
       let rec scan (x : A.expr) =
         (match dotted x with Some parts -> ignore (module_ref st u ~quiet:true parts e.loc) | None -> ());
         match x.desc with
         | A.BinOp (a, _, b) | A.Subscript (a, b) -> scan a; scan b
         | A.Tuple xs | A.List xs -> List.iter scan xs
         | _ -> ()
       in
       scan x
     with Syntax.Diag.Error _ -> ());
    e
  | A.BoolOp (o, xs) -> { e with desc = A.BoolOp (o, List.map r xs) }
  | A.NamedExpr (a, b) -> { e with desc = A.NamedExpr (r a, r b) }
  | A.BinOp (a, o, b) -> { e with desc = A.BinOp (r a, o, r b) }
  | A.UnaryOp (o, a) -> { e with desc = A.UnaryOp (o, r a) }
  | A.Lambda (args, b) -> { e with desc = A.Lambda (rewrite_args st u args, r b) }
  | A.IfExp (a, b, c) -> { e with desc = A.IfExp (r a, r b, r c) }
  | A.Dict (ks, vs) -> { e with desc = A.Dict (List.map (Option.map r) ks, List.map r vs) }
  | A.Set xs -> { e with desc = A.Set (List.map r xs) }
  | A.ListComp (x, cs) -> { e with desc = A.ListComp (r x, List.map (rewrite_comp st u) cs) }
  | A.SetComp (x, cs) -> { e with desc = A.SetComp (r x, List.map (rewrite_comp st u) cs) }
  | A.DictComp (k, v, cs) -> { e with desc = A.DictComp (r k, r v, List.map (rewrite_comp st u) cs) }
  | A.GeneratorExp (x, cs) -> { e with desc = A.GeneratorExp (r x, List.map (rewrite_comp st u) cs) }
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
  | A.Name _ | A.Constant _ -> e

and rewrite_comp st u (c : A.comprehension) =
  let r = rewrite_expr st u in
  { target = r c.target; iter = r c.iter; ifs = List.map r c.ifs }

and rewrite_args st u (a : A.arguments) =
  let r = rewrite_expr st u in
  let arg (x : A.arg) = { x with annotation = Option.map r x.annotation } in
  { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
           kwonlyargs = List.map arg a.kwonlyargs; kw_defaults = List.map (Option.map r) a.kw_defaults;
           kwarg = Option.map arg a.kwarg; defaults = List.map r a.defaults }

and rewrite_stmt st u (s : A.stmt) : A.stmt =
  let r = rewrite_expr st u and b = List.map (rewrite_stmt st u) in
  let d = match s.s with
    | A.FunctionDef f ->
      A.FunctionDef { f with fargs = rewrite_args st u f.fargs; body = b f.body; decorators = List.map r f.decorators;
                             returns = Option.map r f.returns }
    | A.ClassDef c ->
      A.ClassDef { c with bases = List.map r c.bases; keywords = List.map (fun (k : A.keyword) -> { k with value = r k.value }) c.keywords;
                          cbody = b c.cbody; cdecorators = List.map r c.cdecorators }
    | A.Return x -> A.Return (Option.map r x)
    | A.Delete xs -> A.Delete (List.map r xs)
    | A.Assign (ts, v) -> A.Assign (List.map r ts, r v)
    | A.AugAssign (t, o, v) -> A.AugAssign (r t, o, r v)
    | A.AnnAssign (t, a, v, simple) -> A.AnnAssign (r t, r a, Option.map r v, simple)
    | A.For (t, it, x, y) -> A.For (r t, r it, b x, b y)
    | A.While (t, x, y) -> A.While (r t, b x, b y)
    | A.If (t, x, y) -> A.If (r t, b x, b y)
    | A.With (items, x) ->
      A.With (List.map (fun (it : A.withitem) -> { A.context_expr = r it.context_expr; optional_vars = Option.map r it.optional_vars }) items, b x)
    | A.Raise (x, y) -> A.Raise (Option.map r x, Option.map r y)
    | A.Try (x, hs, y, z) -> A.Try (b x, List.map (fun (h : A.handler) -> { h with htype = Option.map r h.htype; hbody = b h.hbody }) hs, b y, b z)
    | A.Assert (x, y) -> A.Assert (r x, Option.map r y)
    | A.Expr x -> A.Expr (r x)
    | (A.Import _ | A.ImportFrom _ | A.Global _ | A.Nonlocal _ | A.Pass | A.Break | A.Continue) as d -> d
  in
  { s with s = d }

(* -- reachability across modules -------------------------------------------------- *)

let is_private_in (u : unit_) n =
  let all = List.find_map (fun (s : A.stmt) ->
      match s.s with
      | A.Assign ([ { desc = A.Name "__all__"; _ } ], { desc = A.List xs | A.Tuple xs; _ }) ->
        Some (List.filter_map (fun (x : A.expr) -> match x.desc with A.Constant (A.Str n) -> Some n | _ -> None) xs)
      | _ -> None) u.ast.body in
  match all with Some names -> not (List.mem n names) | None -> Check.is_private n

(* For each module other than the first, the names of it the program reaches (the first
   module finds its own from its main guard or its public names, as alone). *)
let reach st (root : unit_) =
  let seen : (string * string, unit) Hashtbl.t = Hashtbl.create 64 in
  let rec visit (u : unit_) n =
    if Hashtbl.mem u.defs n && not (Hashtbl.mem seen (u.pyname, n)) then begin
      Hashtbl.replace seen (u.pyname, n) ();
      let acc = Hashtbl.create 16 in
      Check.names_in_stmt acc (Hashtbl.find u.defs n);
      Hashtbl.iter (fun k () ->
          if Hashtbl.mem u.defs k then visit u k
          else match Hashtbl.find_opt u.names k with
            | Some (Def (m, x), loc) ->
              let v = Hashtbl.find st.units m in
              if is_private_in v x then begin
                Syntax.Diag.file := u.display;
                error loc "%s is private to module %s (it starts with _ or is not in __all__): it is not exported from %s's C++ module"
                  x m m
              end;
              visit v x
            | _ -> ()) acc
    end
  in
  let roots =
    match List.find_map Check.is_main_guard root.ast.body with
    | Some main -> [ main ]
    | None -> Hashtbl.fold (fun k _ acc -> if is_private_in root k then acc else k :: acc) root.defs []
  in
  List.iter (visit root) roots;
  fun (u : unit_) -> List.sort compare (Hashtbl.fold (fun (m, n) () acc -> if m = u.pyname then n :: acc else acc) seen [])

(* -- the program ------------------------------------------------------------------ *)

type program = {
  name : string;  (** the executable's and the source map's name *)
  root : module_;  (** the first module (the one with main) *)
  modules : module_ list;  (** every module, each after the ones it imports; the first module last *)
}

(* The first module of [source]: a .py file, or a package directory with __main__.py (run as
   `python -m package` from its parent). *)
let root_of source =
  if Sys.file_exists source && Sys.is_directory source then begin
    let rec strip d = if String.length d > 1 && (d.[String.length d - 1] = '/' || d.[String.length d - 1] = '\\') then strip (String.sub d 0 (String.length d - 1)) else d in
    let dir = strip source in
    let main = Filename.concat dir "__main__.py" in
    if not (Sys.file_exists main) then failwith (source ^ " is a directory without __main__.py");
    let pkg = Filename.basename dir in
    (main, Filename.dirname dir, pkg ^ ".__main__", Some pkg, identifier pkg, pkg ^ "/__main__.py")
  end else
    let pyname = Filename.remove_extension (Filename.basename source) in
    (source, Filename.dirname source, pyname, None, module_name source, Filename.basename source)

let load_program ?(project : Project.t = Project.empty) source : program =
  Hashtbl.reset mod_files;
  Hashtbl.reset mod_private;
  Hashtbl.reset mod_pynames;
  Hashtbl.reset Check.module_globals;
  Hashtbl.reset Check.stub_cache;
  let path, root_dir, pyname, package, prog_name, rel = root_of source in
  let st = { root_dir; stubs = project.stubs; units = Hashtbl.create 8; order = []; stack = [] } in
  let cname = if package = None then module_name source else cpp_module_name pyname in
  let root = new_unit ~pyname ~cname ~path ~display:path ~rel ~package (A.{ body = [] }) in
  load st root;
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
  let reached = reach st root in
  List.iter (fun (u : unit_) ->
      Hashtbl.replace mod_files u.cname u.display;
      if u != root then Hashtbl.replace mod_pynames u.cname u.pyname) st.order;
  let cname_of py = (Hashtbl.find st.units py).cname in
  let modules = List.map (fun (u : unit_) ->
      let bindings = Hashtbl.fold (fun local (t, _) acc ->
          match t with
          | Def (m, x) -> (
            match Hashtbl.find_opt Check.module_globals (cname_of m) with
            | Some g -> (match Hashtbl.find_opt g x with Some gl -> (local, gl) :: acc | None -> acc)
            | None -> acc)
          | Mod _ -> acc) u.names [] in
      let roots = if u == root then None else Some (reached u) in
      let m = Check.check_module ~mod_name:u.cname ~file:u.rel ~source:(Syntax.Parse.read_file u.path) ~stubs:project.stubs
          ~bindings ?roots ~imports:(List.map cname_of u.deps)
          ~imported:(Hashtbl.fold (fun k _ acc -> k :: acc) u.names [] @ Hashtbl.fold (fun k _ acc -> k :: acc) u.aliases []) u.ast in
      Hashtbl.replace mod_private u.cname m.private_names;
      m) st.order in
  List.iter (fun (m : module_) ->
      enter_mod m.mod_name;
      List.iter (function
          | IFunc f -> Defassign.check_func f
          | IClass c -> List.iter Defassign.check_meth c.methods
          | IConst _ | IEnum _ -> ()) m.items;
      List.iter (fun ((c : func), _) -> Defassign.check_func c) m.closures;
      List.iter (fun ((c : func), _) -> Defassign.check_func c) m.method_closures) modules;
  (* the effects of the whole program at once: an override in one module changes what a call
     of the method it overrides, in another, may do *)
  let root_m = List.nth modules (List.length modules - 1) in
  let whole = { root_m with items = List.concat_map (fun (m : module_) -> m.items) modules;
                            closures = List.concat_map (fun (m : module_) -> m.closures) modules;
                            method_closures = List.concat_map (fun (m : module_) -> m.method_closures) modules } in
  Effects.run whole;
  enter_mod root_m.mod_name;
  { name = prog_name; root = root_m; modules }

let load ?project file : module_ = (load_program ?project file).root
