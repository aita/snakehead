(* SPDX-License-Identifier: MIT *)
(* What a program gives the modules that it loads while it runs, as a file: APP.exports (docs/design/check-cache.md, 8). `build` and `vm` write
   it beside a program with modules in [exports] that loads modules, and `build --lib --vm --against APP.exports` reads it, to find in the
   module what would be an error when it runs: a name that is not there, a call with other arguments than the function takes, a constant of a
   type that the parameter never takes. The image is the same with it and without it: nothing is compiled by what the file says, which may
   come from anywhere.

   The file is JSON with a version, which this compiler reads if it is its own; the author of a module needs no compiler of the program's
   version. It has the names of the registered modules, no body and nothing private. *)

open Hir
module A = Syntax.Ast
module W = Syntax.Ast_walk
module Json = Syntax.Json

let format = "snakehead-exports"
let version = 1

(* -- writing ---------------------------------------------------------------------------------- *)

let kind = function Positional -> "positional" | PosOnly -> "positional_only" | KwOnly -> "keyword_only" | VarArgs -> "var_args" | KwArgs -> "var_keywords"

let param (p : param) : Json.t =
  Json.Assoc [ ("name", Json.String p.pname); ("kind", Json.String (kind p.pkind)); ("type", Json.String (ty_name p.pty)); ("default", Json.Bool (default_of_param p <> None)) ]

(* (one of several signatures, or generic: what it takes is not said) *)
let params ~generic key ps : Json.t =
  if generic || Hashtbl.mem Semantic.Context.overloads key then Json.Null else Json.List (List.map param ps)

let func (f : func) = [ ("kind", Json.String "function"); ("params", params ~generic:(f.fast.type_params <> []) (func_key f) f.fsig.params); ("result", Json.String (ty_name f.fsig.ret)) ]

let cls (c : cls) =
  let made = match init_source c with
    | `Own m when c.tparams = [] -> params ~generic:(m.mast.type_params <> []) (meth_key m) m.msig.params
    | `Gen d when c.tparams = [] && d.tparams = [] ->
      Json.List (List.map (fun (f : field) ->
          Json.Assoc [ ("name", Json.String f.fname); ("kind", Json.String (if f.fopts.fkw_only then "keyword_only" else "positional")); ("type", Json.String (ty_name f.fty));
                   ("default", Json.Bool (f.fdefault <> None || f.fopts.ffactory <> None)) ]) (Semantic.Decl.dc_init_fields d))
    | _ -> Json.Null in
  [ ("kind", Json.String "class"); ("params", made) ]

let export (e : Semantic.Front_units.export) : Json.t =
  let find cmod n = Option.bind (Hashtbl.find_opt Semantic.Context.pctx.module_globals cmod) (fun g -> Hashtbl.find_opt g n) in
  let name (n, target, _) =
    let what : (string * Json.t) list = match target with
      | Semantic.Front_units.Module m -> [ ("kind", Json.String "module"); ("module", Json.String m) ]
      | Defined (cmod, x) -> (
          match find cmod x with
          | Some (Semantic.Context.GFunc f) -> func f
          | Some (GClass c) -> cls c
          | Some (GVar v) -> [ ("kind", Json.String "variable"); ("type", Json.String (ty_name v.vty)) ]
          | _ -> [ ("kind", Json.String "other") ])
      | _ -> [ ("kind", Json.String "other") ] in
    Json.Assoc (("name", Json.String n) :: what) in
  Json.Assoc [ ("name", Json.String e.of_module); ("names", Json.List (List.map name e.binds)) ]

(* The text for the program that was just loaded; none for one that gives nothing *)
let text () =
  match List.filter (fun (e : Semantic.Front_units.export) -> e.shown && e.of_module <> "__main__") !Semantic.Front_units.exports with
  | [] -> None
  | shown when !Semantic.Front_units.loads ->
    Some (Json.to_lines (Json.Assoc [ ("format", Json.String format); ("version", Json.Int version); ("modules", Json.List (List.map export shown)) ]) ^ "\n")
  | _ -> None

(* -- reading ---------------------------------------------------------------------------------- *)

type arg = { name : string; akind : string; ty : string; default : bool }
type given = Callable of string * arg list option  (** "function" or "class" *) | Module of string | Other
type t = (string * (string * given) list) list

let bad file why = failwith (Printf.sprintf "%s: %s" file why)

let read file : t =
  let j = try Json.of_string (Syntax.Parse.read_file file) with Json.Error m -> bad file ("not JSON: " ^ m) in
  let fields keys = function
    | Json.Assoc fs ->
      List.iter (fun (k, _) -> if not (List.mem k keys) then bad file (Printf.sprintf "unknown key %S" k)) fs;
      fun k -> (match List.assoc_opt k fs with Some v -> v | None -> bad file (Printf.sprintf "no key %S" k))
    | _ -> bad file "not what a program gives out" in
  let text = function Json.String s -> s | _ -> bad file "a string is expected" in
  let list f = function Json.List l -> List.map f l | _ -> bad file "a list is expected" in
  let bool = function Json.Bool b -> b | _ -> bad file "true or false is expected" in
  let top = fields [ "format"; "version"; "modules" ] j in
  if top "format" <> Json.String format then bad file "not what a program gives out (snakehead build writes APP.exports)";
  (match top "version" with
   | Json.Int v when v = version -> ()
   | Json.Int v -> bad file (Printf.sprintf "version %d of this format: this compiler reads version %d" v version)
   | _ -> bad file "no version");
  let arg j = let f = fields [ "name"; "kind"; "type"; "default" ] j in { name = text (f "name"); akind = text (f "kind"); ty = text (f "type"); default = bool (f "default") } in
  let params = function Json.Null -> None | l -> Some (list arg l) in
  let name j =
    let what = match j with Json.Assoc fs -> (match List.assoc_opt "kind" fs with Some k -> text k | None -> bad file "no key \"kind\"") | _ -> bad file "not a name" in
    match what with
    | "function" -> let f = fields [ "name"; "kind"; "params"; "result" ] j in ignore (text (f "result")); (text (f "name"), Callable (what, params (f "params")))
    | "class" -> let f = fields [ "name"; "kind"; "params" ] j in (text (f "name"), Callable (what, params (f "params")))
    | "module" -> let f = fields [ "name"; "kind"; "module" ] j in (text (f "name"), Module (text (f "module")))
    | "variable" -> let f = fields [ "name"; "kind"; "type" ] j in ignore (text (f "type")); (text (f "name"), Other)
    | "other" -> (text (fields [ "name"; "kind" ] j "name"), Other)
    | k -> bad file (Printf.sprintf "unknown kind %S" k) in
  list (fun j -> let f = fields [ "name"; "names" ] j in (text (f "name"), list name (f "names"))) (top "modules")

(* -- a module against it ---------------------------------------------------------------------- *)

let error = Syntax.Diag.error

(* What the constant [e] is, where a parameter of a plain type never takes it (True is an int, an int is taken for a float) *)
let misfit ty (e : A.expr) =
  let is = match e.desc with
    | A.Constant (A.Int _) -> Some "int" | A.Constant (A.Float _) -> Some "float" | A.Constant (A.Str _) | A.JoinedStr _ -> Some "str"
    | A.Constant (A.Bool _) -> Some "bool" | A.Constant (A.Bytes _) -> Some "bytes" | A.Constant A.None_ -> Some "None" | _ -> None in
  match ty, is with
  | ("int" | "float" | "str" | "bool" | "bytes"), Some k when k <> ty && not (List.mem (k, ty) [ ("bool", "int"); ("bool", "float"); ("int", "float") ]) -> Some k
  | _ -> None

(* A call of [f] of the program's, which takes [ps] *)
let call what f (ps : arg list) loc (args : A.expr list) (kws : A.keyword list) =
  let starred = List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args || List.exists (fun (k : A.keyword) -> k.arg = None) kws in
  let positional = List.filter (fun p -> p.akind = "positional" || p.akind = "positional_only") ps in
  let fits (p : arg) (e : A.expr) = match misfit p.ty e with
    | Some k -> error e.loc "%s takes %s for %s in the program, not %s" f p.ty p.name k
    | None -> () in
  if not starred then begin
    let n = List.length args and most = List.length positional in
    if n > most && not (List.exists (fun p -> p.akind = "var_args") ps) then
      error loc "%s, a %s of the program's, takes %d positional argument%s and this call gives %d" f what most (if most = 1 then "" else "s") n;
    List.iteri (fun i e -> match List.nth_opt positional i with Some p -> fits p e | None -> ()) args;
    let by_name = List.filter_map (fun (k : A.keyword) -> Option.map (fun n -> (n, k.value)) k.arg) kws in
    List.iter (fun (k, (e : A.expr)) ->
        match List.find_opt (fun p -> p.name = k && (p.akind = "positional" || p.akind = "keyword_only")) ps with
        | Some p ->
          (match List.find_index (fun q -> q == p) positional with
           | Some i when i < n -> error e.loc "%s: %s is given twice, by its place and by its name" f k
           | _ -> fits p e)
        | None -> if not (List.exists (fun p -> p.akind = "var_keywords") ps) then error e.loc "%s, a %s of the program's, has no parameter %s" f what k) by_name;
    List.iteri (fun i p -> if i >= n && not (p.default || List.mem_assoc p.name by_name) then
                   error loc "%s, a %s of the program's, needs an argument for %s" f what p.name) positional;
    List.iter (fun p -> if p.akind = "keyword_only" && not (p.default || List.mem_assoc p.name by_name) then
                  error loc "%s, a %s of the program's, needs the argument %s=" f what p.name) ps
  end

(* The module [tree] against what the program gives. A name counts for what its import gives it only where nothing else in the module binds
   it, in any scope: what it is elsewhere is not looked for *)
let check (given : t) (tree : A.module_) =
  let bound = Hashtbl.create 16 and others = Hashtbl.create 16 in   (* (by an import of the top; by anything else) *)
  let other n = Hashtbl.replace others n () in
  let the m x loc = match List.assoc_opt m given with
    | None -> None
    | Some names -> match List.assoc_opt x names with
      | Some g -> Some g
      | None when List.mem_assoc (m ^ "." ^ x) given -> Some (Module (m ^ "." ^ x))
      | None when String.starts_with ~prefix:"__" x -> Some Other   (* (__name__, __doc__) *)
      | None -> error loc "the program gives no %s in %s" x m in
  let import ~top n g = if (not top) || Hashtbl.mem bound n then other n else Hashtbl.replace bound n g in
  (* first what each name stands for *)
  let rec binds ~top (s : A.stmt) =
    (match s.s with
     | A.Import names -> List.iter (fun (a : A.alias) ->
         let first = List.hd (String.split_on_char '.' a.aname) in
         match a.asname with
         | Some n -> import ~top n (if List.mem_assoc a.aname given then Module a.aname else Other)
         | None -> import ~top first (if List.mem_assoc first given then Module first else Other)) names
     | A.ImportFrom (Some m, names, 0) when List.mem_assoc m given ->
       List.iter (fun (a : A.alias) -> if a.aname <> "*" then import ~top (Option.value a.asname ~default:a.aname) (Option.value (the m a.aname a.alias_loc) ~default:Other)) names
     | A.FunctionDef f ->
       let a = f.fargs in
       List.iter (fun (x : A.arg) -> other x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg);
       List.iter (binds ~top:false) f.body
     | A.ClassDef c -> List.iter (binds ~top:false) c.cbody
     | A.Global ns | A.Nonlocal ns -> List.iter other ns
     | _ -> ());
    (match s.s with
     | A.Import _ | A.ImportFrom _ -> ()
     | _ -> Hashtbl.iter (fun n () -> other n) (W.assigned_names [ s ]); List.iter other (W.other_bindings [ s ]));
    Option.iter other (match s.s with A.FunctionDef _ | A.ClassDef _ -> W.def_name s | _ -> None);
    List.iter (fun e -> ignore (W.exists_expr (fun (x : A.expr) -> (match x.desc with
        | A.Lambda (a, _) -> List.iter (fun (x : A.arg) -> other x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg)
        | A.ListComp (_, cs) | A.SetComp (_, cs) | A.GeneratorExp (_, cs) -> List.iter (fun (c : A.comprehension) -> List.iter other (W.target_names c.target)) cs
        | A.DictComp (_, _, cs) -> List.iter (fun (c : A.comprehension) -> List.iter other (W.target_names c.target)) cs
        | A.NamedExpr ({ desc = A.Name n; _ }, _) -> other n
        | _ -> ()); false) e)) (W.stmt_exprs s);
    List.iter (List.iter (binds ~top:false)) (W.blocks s) in
  List.iter (binds ~top:true) tree.body;
  let rec of_expr (e : A.expr) = match e.desc with
    | A.Name n when not (Hashtbl.mem others n) -> Hashtbl.find_opt bound n
    | A.Attribute (x, n) -> (match of_expr x with Some (Module m) -> the m n e.loc | _ -> None)
    | _ -> None in
  let look (e : A.expr) =
    (match e.desc with
     | A.Call (f, args, kws) -> (
         match of_expr f with
         | Some (Callable (what, Some ps)) ->
           let name = match f.desc with A.Attribute (_, n) | A.Name n -> n | _ -> "" in
           call what name ps e.loc args kws
         | _ -> ())
     | A.Attribute _ -> ignore (of_expr e)
     | _ -> ());
    false in
  let rec stmt (s : A.stmt) =
    (* (a name that the module sets is there from then on, or an error of its own: `api.LIMIT = 5`) *)
    let stores = match s.s with A.Assign (ts, _) -> ts | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) -> [ t ] | A.Delete ts -> ts | _ -> [] in
    List.iter (fun x -> if not (List.memq x stores) then ignore (W.exists_expr look x)) (W.stmt_exprs s);
    (match s.s with A.FunctionDef f -> List.iter stmt f.body | A.ClassDef c -> List.iter stmt c.cbody | _ -> ());
    List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt tree.body
