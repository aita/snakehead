(* SPDX-License-Identifier: MIT *)
(* The names of modules in python mode whose hints typed code needs.

   A hint there is a comment (Plain_hints), and typed code tests what it gets by it. That is not enough where typed code has to know what a
   thing is: a generic class or function, a decorator, a method that it overrides. A program that does not compile without them is loaded again with
   the hints of the names that cross from such a module to typed code, and of what those hints, bases and decorators name in turn:

       # lib.py (python)                                 # app.py (typed)
       class Box[T]: ...        <- its hints bind        from lib import Box
       def helper(n: int): ...  <- a comment still

   First those of classes and of functions with type parameters, a decorator or function types alone, then those of every name that crosses. *)
module A = Ast
module W = Ast_walk

type def = { refs : string list; first : bool  (** a class, or a function that is generic or decorated, or whose hints are of functions *) }

(* By the modules' names in Python. Lifetime: one program *)
let uses : (string * string, unit) Hashtbl.t = Hashtbl.create 16   (* of typed code: (module, name), or (module, "*") *)
let defs : (string * string, def) Hashtbl.t = Hashtbl.create 16
let imports : (string * string, string * string) Hashtbl.t = Hashtbl.create 16   (* of python modules: a name there, and where it is from *)
let stars : (string, string) Hashtbl.t = Hashtbl.create 4
(* What the load at hand keeps *)
let kept : (string * string, unit) Hashtbl.t = Hashtbl.create 16

let reset () = Hashtbl.reset uses; Hashtbl.reset defs; Hashtbl.reset imports; Hashtbl.reset stars; Hashtbl.reset kept

let rec dotted (e : A.expr) = match e.desc with
  | A.Name n -> Some n
  | A.Attribute (b, n) -> Option.map (fun d -> d ^ "." ^ n) (dotted b)
  | _ -> None

(* each import of the module, in functions too: a module by the name it has here, or a name of one *)
let each_import ~absolute (m : A.module_) ~modul ~name =
  let rec stmt (s : A.stmt) = match s.s with
    | A.Import als -> List.iter (fun (a : A.alias) -> match a.asname with
        | Some n -> modul n a.aname
        | None -> modul (List.hd (String.split_on_char '.' a.aname)) (List.hd (String.split_on_char '.' a.aname))) als
    | A.ImportFrom (from, als, level) ->
      (match absolute s from level with
       | exception Diag.Error _ -> ()
       | src -> List.iter (fun (a : A.alias) -> name (Option.value a.asname ~default:a.aname) src a.aname) als)
    | A.FunctionDef f -> List.iter stmt f.body
    | A.ClassDef c -> List.iter stmt c.cbody
    | _ -> List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt m.body

(* What the typed module [m] uses of other modules *)
let note_typed ~absolute (m : A.module_) =
  let modules = Hashtbl.create 8 in
  each_import ~absolute m ~modul:(Hashtbl.replace modules)
    ~name:(fun local src n -> Hashtbl.replace uses (src, n) (); Hashtbl.replace modules local (src ^ "." ^ n));
  let read (e : A.expr) = match e.desc with
    | A.Attribute (b, n) ->
      (match Option.map (String.split_on_char '.') (dotted b) with
       | Some (first :: rest) when Hashtbl.mem modules first ->
         (* (`import a.b`, then a.b.f: of a.b; and lib.Shape.Kind: of lib) *)
         Hashtbl.replace uses (String.concat "." (Hashtbl.find modules first :: rest), n) ()
       | _ -> ());
      e
    | _ -> e in
  List.iter (fun s -> ignore (Ctxmgr.map_stmt read s)) m.body

(* What the module [md] in python mode has for others *)
let note_python ~absolute md (m : A.module_) =
  each_import ~absolute m ~modul:(fun _ _ -> ())
    ~name:(fun local src n -> if n = "*" then Hashtbl.add stars md src else Hashtbl.replace imports (md, local) (src, n));
  let type_vars = Hashtbl.create 4 in
  let note (s : A.stmt) n =
    let refs = ref [] and first = ref false in
    let rec hint (e : A.expr) =
      (match e.desc with
       | A.Name ("Callable" | "TypeIs" | "TypeGuard" | "Self") | A.Attribute (_, ("Callable" | "TypeIs" | "TypeGuard" | "Self")) -> first := true
       | A.Name x -> if Hashtbl.mem type_vars x then first := true; refs := x :: !refs
       | A.Constant (A.Str t) -> (match W.parse_string_annotation e.loc t with e -> hint e | exception Diag.Error _ -> ())
       | _ -> ());
      List.iter hint (W.children e) in
    let params ps = if ps <> [] then first := true; List.iter (fun (p : A.type_param) -> Option.iter hint p.tbound) ps in
    let rec stmt (s : A.stmt) = match s.s with
      | A.FunctionDef f ->
        if f.decorators <> [] then first := true;
        params f.type_params; List.iter hint f.decorators; Option.iter hint f.returns;
        let a = f.fargs in
        List.iter (fun (x : A.arg) -> Option.iter hint x.annotation) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg);
        List.iter stmt f.body
      | A.ClassDef c -> first := true; params c.ctype_params; List.iter hint (c.bases @ c.cdecorators); List.iter stmt c.cbody
      | A.AnnAssign (_, h, _, _) -> hint h
      | _ -> List.iter (List.iter stmt) (W.blocks s) in
    stmt s;
    let refs = match s.s with A.Assign (_, v) -> hint v; !refs | _ -> !refs in
    let before = Hashtbl.find_opt defs (md, n) in
    Hashtbl.replace defs (md, n) { refs = List.sort_uniq compare (refs @ Option.fold ~none:[] ~some:(fun d -> d.refs) before);
                                   first = !first || Option.fold ~none:false ~some:(fun d -> d.first) before } in
  let rec top (s : A.stmt) = match s.s with
    | A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Call (f, _, _); _ }) when (match dotted f with Some d -> List.mem d [ "TypeVar"; "ParamSpec"; "TypeVarTuple"; "typing.TypeVar" ] | None -> false) ->
      Hashtbl.replace type_vars n ()
    | A.FunctionDef { fname = n; _ } | A.ClassDef { cname = n; _ } | A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) | A.Assign ([ { desc = A.Name n; _ } ], _) -> note s n
    | _ -> List.iter (List.iter top) (W.blocks s) in
  List.iter top m.body

(* Keeps the names that cross, [all] or those of the first kind, with what they name; whether there is any that was not kept before *)
let keep ~all =
  let before = Hashtbl.length kept in
  let seen = Hashtbl.create 16 in
  let rec reach ~asked (md, n) =
    if not (Hashtbl.mem seen (md, n, asked)) then begin
      Hashtbl.replace seen (md, n, asked) ();
      if n = "*" then Hashtbl.iter (fun (m, x) _ -> if m = md && x.[0] <> '_' then reach ~asked (m, x)) (Hashtbl.copy defs)
      else match Hashtbl.find_opt defs (md, n), Hashtbl.find_opt imports (md, n) with
        | Some d, _ ->
          if all || d.first || not asked then begin
            Hashtbl.replace kept (md, n) ();
            List.iter (fun r -> reach ~asked:false (md, r)) d.refs
          end
        | None, Some from -> reach ~asked from
        | None, None -> List.iter (fun src -> reach ~asked (src, n)) (Hashtbl.find_all stars md)
    end in
  Hashtbl.iter (fun use () -> reach ~asked:true use) uses;
  Hashtbl.length kept > before

let keeps md n = Hashtbl.mem kept (md, n)
let keeps_any md = Hashtbl.fold (fun (m, _) () any -> any || m = md) kept false
