(* SPDX-License-Identifier: MIT *)
(* A name of another module given another value, in dynamic code:

       import helper                         helper.py:      def _dyn_def_work(x): ...
       helper.work = new             -->                     work = _dyn_def_work
                                                             def work$set(value):
       helper.work$set(new)                                 global work
                                                                 work = value

   so that every read of helper.work, helper's own too, finds what it has by then. Of the program's modules, and of re among the standard ones, whose
   own functions call each other by names that no program replaces, as CPython's do (stdlib/_dyn_re.py). What is stored is known when
   the module that stores is read, which has to be before the other is loaded: the module that imports it. A module that takes the name by
   `from helper import work` would keep the first value in CPython, and is refused. *)

module A = Ast
module W = Ast_walk

let error = Diag.error

(* The names given values from outside, by their module (as an import names it), with where. Lifetime: a compilation. *)
let stored : (string * string, string * A.loc) Hashtbl.t = Hashtbl.create 4
let reset () = Hashtbl.reset stored

(* (no private name of the module's: another module calls it) *)
let setter n = n ^ "$set"
let is_setter n = String.ends_with ~suffix:"$set" n
let first n = "_dyn_def_" ^ n

(* re's flags as objects that an Any holds (stdlib/_re_flags.py), and what reads one of them in a module whose re has other functions *)
let re_flags = "_re_flags"
let flags = [ "ASCII"; "IGNORECASE"; "LOCALE"; "UNICODE"; "MULTILINE"; "DOTALL"; "VERBOSE"; "DEBUG"; "NOFLAG"; "A"; "I"; "L"; "U"; "M"; "S"; "X"; "RegexFlag" ]

let of_module md = List.sort compare (Hashtbl.fold (fun (m, n) _ ns -> if m = md then n :: ns else ns) stored [])
let any () = Hashtbl.length stored > 0

(* Whether the tree imports a standard module some names of which have other values: it has to be dynamic code, whose re that is *)
let takes_patched (m : A.module_) =
  let rec stmt (s : A.stmt) = match s.s with
    | A.Import als -> List.exists (fun (a : A.alias) -> a.aname = "re" && of_module "re" <> []) als
    | A.ImportFrom (Some "re", _, 0) -> of_module "re" <> []
    | A.FunctionDef f -> List.exists stmt f.body
    | A.ClassDef c -> List.exists stmt c.cbody
    | _ -> List.exists (List.exists stmt) (W.blocks s) in
  any () && List.exists stmt m.body

let with_flags (m : A.module_) : A.module_ =
  if of_module "re" = [] then m
  else begin
    let res = Hashtbl.create 2 and read = ref false in
    let rec imports (s : A.stmt) : A.stmt list = match s.s with
      | A.Import als -> List.iter (fun (a : A.alias) -> if a.aname = "re" then Hashtbl.replace res (Option.value a.asname ~default:"re") ()) als; [ s ]
      | A.ImportFrom (Some "re", als, 0) ->
        let ours, rest = List.partition (fun (a : A.alias) -> List.mem a.aname flags) als in
        (if rest = [] then [] else [ { s with s = A.ImportFrom (Some "re", rest, 0) } ]) @ (if ours = [] then [] else [ { s with s = A.ImportFrom (Some re_flags, ours, 0) } ])
      | _ -> [ s ] in
    let body = List.concat_map imports m.body in
    let expr (e : A.expr) = match e.desc with
      | A.Attribute (({ desc = A.Name n; _ } as b), f) when Hashtbl.mem res n && List.mem f flags -> read := true; { e with desc = A.Attribute ({ b with desc = A.Name re_flags }, f) }
      | _ -> e in
    let body = List.map (Ctxmgr.map_stmt expr) body in
    let import = { A.s = A.Import [ { A.aname = re_flags; asname = None; alias_loc = A.no_loc } ]; sloc = { A.no_loc with line = 0 } } in
    let rec put = function
      | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as s) :: rest -> s :: put rest
      | rest -> import :: rest in
    { A.body = (if !read then put body else body) }
  end

(* The module's stores of others' names, as calls. [own]: whether a module is the program's; [std]: the names of a standard one that may be stored *)
let calls ~own ~std (m : A.module_) : A.module_ =
  let mods = Hashtbl.create 4 in
  List.iter (fun (s : A.stmt) -> match s.s with
      | A.Import als -> List.iter (fun (a : A.alias) -> match a.asname with
          | Some n -> Hashtbl.replace mods n a.aname
          | None -> if not (String.contains a.aname '.') then Hashtbl.replace mods a.aname a.aname) als
      | A.ImportFrom (Some md, als, 0) when any () ->
        List.iter (fun (a : A.alias) -> if Hashtbl.mem stored (md, a.aname) then
                      error a.alias_loc "from %s import %s of a name that %s gives another value is not supported yet: write %s.%s" md a.aname
                        (fst (Hashtbl.find stored (md, a.aname))) md a.aname) als
      | _ -> ()) m.body;
  (* (a name that another statement of the module binds too) *)
  let bound = W.import_class_names m.body in
  Hashtbl.filter_map_inplace (fun n of_ -> if List.length (List.filter (( = ) n) bound) = 1 then Some of_ else None) mods;
  if Hashtbl.length mods = 0 then m
  else
    let assigned = W.assigned_names m.body in
    let rec stmt hidden (s : A.stmt) : A.stmt =
      match s.s with
      | A.Assign ([ { desc = A.Attribute (({ desc = A.Name a; _ } as md), n); _ } ], v)
        when Hashtbl.mem mods a && not (Hashtbl.mem assigned a || List.exists (fun b -> Hashtbl.mem b a) hidden)
             && (let of_ = Hashtbl.find mods a in own of_ || std of_ n) ->
        let of_ = Hashtbl.find mods a in
        if not (Hashtbl.mem stored (of_, n)) then Hashtbl.replace stored (of_, n) (!Diag.file, s.sloc);
        { s with s = A.Expr (A.mk (A.Call (A.mk (A.Attribute (md, setter n)) s.sloc, [ v ], [])) s.sloc) }
      | A.FunctionDef f -> { s with s = A.FunctionDef { f with body = List.map (stmt (W.own_names f :: hidden)) f.body } }
      | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map (stmt hidden) c.cbody } }
      | _ -> W.map_blocks (List.map (stmt hidden)) s in
    { A.body = List.map (stmt []) m.body }

(* The module [md] with a setter for each of its names that others give values. [apart]: its own functions go on with the first ones *)
let settable ~md ~apart (m : A.module_) : A.module_ =
  match of_module md with
  | [] -> m
  | names ->
    let at n = snd (Hashtbl.find stored (md, n)) and from n = fst (Hashtbl.find stored (md, n)) in
    let defs n = List.filter (fun (s : A.stmt) -> match s.s with A.FunctionDef { fname = d; _ } | A.ClassDef { cname = d; _ } -> d = n | _ -> false) m.body in
    let assigned = W.assigned_names m.body in
    List.iter (fun n ->
        match defs n with
        | [ { s = A.FunctionDef _; _ } ] when W.binding_sites m.body n = 1 -> ()
        | [] when Hashtbl.mem assigned n -> ()
        | _ ->
          Diag.file := from n;
          error (at n) "%s.%s = ...: only a function that the module %s defines once and a variable of it can be given another value from outside yet" md n md) names;
    let is_def n = defs n <> [] in
    let body = List.concat_map (fun (s : A.stmt) ->
        match s.s with
        | A.FunctionDef f when List.mem f.fname names ->
          let e desc = A.mk desc s.sloc in
          Ctxmgr.name_source (first f.fname) s.sloc.line f.fname;   (* (its __name__, and a traceback's) *)
          [ { s with s = A.FunctionDef { f with fname = first f.fname } };
            { s with s = A.Assign ([ e (A.Name f.fname) ], e (A.Name (first f.fname))) } ]
        | _ -> [ s ]) m.body in
    (* (the standard module's own calls) *)
    let body = if not apart then body else
        List.map (fun (s : A.stmt) -> match s.s with
            | A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Name f; _ }) when f = first n -> s
            | _ -> Ctxmgr.map_stmt (fun (e : A.expr) -> match e.desc with A.Name n when List.mem n names && is_def n -> { e with desc = A.Name (first n) } | _ -> e) s) body in
    let last = List.fold_left (fun _ (s : A.stmt) -> s.sloc) A.no_loc body in
    let setters = List.mapi (fun i n ->
        let loc = { last with A.line = last.end_line; col = 300_000 + (10 * i) } in
        let e k desc = A.mk desc { loc with A.col = loc.col + k } in
        { A.sloc = loc; s = A.FunctionDef {
              A.fname = setter n; type_params = []; decorators = []; returns = None; is_async = false;
              fargs = { A.posonlyargs = []; args = [ { A.name = "_dyn_value"; annotation = None; aloc = loc } ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] };
              body = [ { A.s = A.Global [ n ]; sloc = loc }; { A.s = A.Assign ([ e 1 (A.Name n) ], e 2 (A.Name "_dyn_value")); sloc = loc } ] } }) names in
    { A.body = body @ setters }
