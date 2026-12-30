(* SPDX-License-Identifier: MIT *)
(* The functions of dynamic modules that nothing in the program can call (docs/design/dynamic-speed.md, 2).

   A function that no call reaches is checked as one that anything calls (Implicit.run_unseen), and what it
   stores then decides the types of fields and module variables. Where the whole program is seen, a function
   whose name nothing that runs mentions cannot run: it is left out of the module's tree, as an ordinary
   module leaves out a function without hints that is never called (Infer).

   A name is mentioned as a name, as an attribute, by an import, by a class pattern, or by a str that is it (or
   has it between dots: getattr(o, "x"), attrgetter("a.b")). What a function mentions counts once the function is
   itself mentioned. A program that computes such a name, or lists the names of an object, keeps every function. *)
module A = Syntax.Ast
module W = Syntax.Ast_walk

type unit_in = {
  path : string;
  ast : A.module_;
  inferred : bool;  (** a dynamic module whose types are looked for: its functions may be left out *)
  reached : string list;  (** the names of its top that the program reaches *)
  means : string -> string;  (** what a name of an import is called where it is defined: f of `from m import f as g`, of m.f *)
}

exception Open   (* a name may be computed *)

(* What gives the names an object or a module has, or takes one that is computed *)
let listing = [ "dir"; "vars"; "_dyn_vars_of"; "_dyn_vars_to_sort"; "globals"; "locals"; "eval"; "exec"; "__dict__"; "getmembers"; "find_type" ]
(* (those that are built-ins alone: as an attribute, `self.dir`, each is a name of the program's, as no module
   `builtins` can be imported) *)
let built_in_listing = [ "dir"; "vars"; "globals"; "locals"; "eval"; "exec" ]
let by_name = [ "getattr"; "setattr"; "hasattr"; "delattr"; "attrgetter"; "methodcaller" ]

(* Methods that the runtime calls on an object it is given (print(file=o), dict(o)), or CPython's classes on theirs *)
let called_by_runtime = [ "keys"; "write"; "flush"; "close"; "read"; "readline"; "readlines"; "fileno"; "send"; "throw"; "run"; "mro" ]

let special n = String.length n > 2 && n.[0] = '_' && n.[String.length n - 1] = '_'
(* ... and those that a call of the class and `del o.x` run without a name of them in the module (Syntax.New_method, Small_forms) *)
let unnamed n = special n || n = Syntax.New_method.make || n = Syntax.Small_forms.hash_marker || String.starts_with ~prefix:Syntax.Small_forms.deleter_prefix n

let words s =
  let word w = w <> "" && not (w.[0] >= '0' && w.[0] <= '9')
               && String.for_all (fun c -> (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '_' || Char.code c >= 128) w in
  let parts = String.split_on_char '.' s in
  if List.for_all word parts then parts else []

let rec expr use (e : A.expr) =
  (match e.desc with
   | A.Name n when List.mem n listing -> raise Open
   | A.Attribute (_, n) when List.mem n listing && not (List.mem n built_in_listing) -> raise Open
   | A.Name n | A.Attribute (_, n) -> use n
   | A.Constant (A.Str s) -> List.iter use (words s)
   | A.Call (f, args, _) when (match f.desc with A.Name n | A.Attribute (_, n) -> List.mem n by_name | _ -> false) ->
     let n = match f.desc with A.Name n | A.Attribute (_, n) -> n | _ -> "" in
     let named = match n, args with
       | ("attrgetter" | "methodcaller"), xs -> xs
       | _, _ :: x :: _ -> [ x ]
       | _ -> raise Open in
     if not (List.for_all (fun (x : A.expr) -> match x.desc with A.Constant _ -> true | _ -> n = "methodcaller" && x != List.hd args) named) then raise Open
   | _ -> ());
  List.iter (expr use) (W.children e)

let rec pattern use (p : A.pattern) = match p.p with
  | A.MatchClass (_, ps, names, qs) -> List.iter use names; List.iter (pattern use) (ps @ qs)
  | A.MatchSequence ps | A.MatchOr ps -> List.iter (pattern use) ps
  | A.MatchMapping (_, ps, _) -> List.iter (pattern use) ps
  | A.MatchAs (Some p, _) -> pattern use p
  | A.MatchValue _ | A.MatchSingleton _ | A.MatchStar _ | A.MatchAs (None, _) -> ()

let defaults (f : A.funcdef) = f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults

type fn = { place : string * A.loc; name : string; cls : string option; body : A.stmt list; use : string -> unit }

(* The names that [body] mentions, those of the functions [own] takes left out: [own s f] says whether it does *)
let rec stmts use own cls (body : A.stmt list) = List.iter (stmt use own cls) body
and stmt use own cls (s : A.stmt) =
  match s.s with
  | A.Expr { desc = A.Constant (A.Str _); _ } -> ()   (* (a docstring) *)
  | A.Expr { desc = A.Call ({ desc = A.Name n; _ }, _, _); _ } when n = Names.copied -> ()
  | A.FunctionDef f ->
    List.iter (expr use) (f.decorators @ defaults f);
    if not (own cls s f) then stmts use (fun _ _ _ -> false) None f.body
  | A.ClassDef c ->
    List.iter (expr use) (c.bases @ List.map (fun (k : A.keyword) -> k.value) c.keywords @ c.cdecorators);
    stmts use own (Some c.cname) c.cbody
  | A.ImportFrom (_, names, _) -> List.iter (fun (a : A.alias) -> use a.aname) names
  | _ ->
    (match s.s with
     | A.Match (_, cases) -> List.iter (fun (c : A.match_case) -> pattern use c.pattern) cases
     | A.Delete ts -> List.iter (expr use) ts   (* (not among own_exprs) *)
     | _ -> ());
    List.iter (expr use) (W.own_exprs s);
    List.iter (stmts use own cls) (W.blocks s)

(* Whether a decorator leaves a function to be called by its own name alone *)
let plain_decorator (d : A.expr) = match d.desc with
  | A.Name ("staticmethod" | "classmethod" | "property") | A.Attribute (_, ("setter" | "getter" | "deleter")) -> true
  | _ -> false

let unhinted ~is_method (f : A.funcdef) =
  let a = f.fargs in
  let ps = a.posonlyargs @ a.args in
  let static = List.exists (fun (d : A.expr) -> d.desc = A.Name "staticmethod") f.decorators in
  let ps = if is_method && not static then (match ps with _ :: r -> r | [] -> []) else ps in
  (f.returns = None && f.fname <> "__init__")
  || List.exists (fun (x : A.arg) -> x.annotation = None) (ps @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg)

(* The places of those functions, by file; none of a program that is not seen whole *)
let find (units : unit_in list) : (string * A.loc, unit) Hashtbl.t =
  let out = Hashtbl.create 16 in
  let live = Hashtbl.create 256 and todo = Queue.create () in
  let use n = if not (Hashtbl.mem live n) then (Hashtbl.replace live n (); Queue.add n todo) in
  let fns = ref [] in
  let nothing _ _ _ = false in
  try
    List.iter (fun u ->
        let use n = use n; let m = u.means n in if m <> n then use m in
        if not u.inferred then
          (* another module: all that it may run, and the methods its classes have, which another's may override *)
          List.iter (fun (s : A.stmt) ->
              let there = match s.s with A.FunctionDef { fname = n; _ } | A.ClassDef { cname = n; _ } -> List.mem n u.reached | _ -> true in
              if there then begin
                stmt use nothing None s;
                match s.s with
                | A.ClassDef c -> List.iter (fun (m : A.stmt) -> match m.s with A.FunctionDef f -> use f.fname | _ -> ()) c.cbody
                | _ -> ()
              end) u.ast.body
        else begin
          let own protocol cls (s : A.stmt) (f : A.funcdef) =
            if protocol || special f.fname && f.fname <> "__init__" && cls = None || List.mem f.fname called_by_runtime
               || not (List.for_all plain_decorator f.decorators) then (use f.fname; false)
            else (fns := { place = (u.path, s.sloc); name = f.fname; cls; body = f.body; use } :: !fns; true) in
          List.iter (fun (s : A.stmt) ->
              let protocol = match s.s with
                | A.ClassDef c -> List.exists (fun (b : A.expr) -> W.exists_expr (fun (e : A.expr) -> match e.desc with
                    | A.Name "Protocol" | A.Attribute (_, "Protocol") -> true | _ -> false) b) c.bases
                | _ -> false in
              stmt use (own protocol) None s) u.ast.body
        end) units;
    (* (a special method is its class's: called without its name) *)
    let by = Hashtbl.create 64 in
    List.iter (fun fn -> Hashtbl.add by (match fn.cls with Some c when unnamed fn.name -> c | _ -> fn.name) fn) !fns;
    while not (Queue.is_empty todo) do
      let n = Queue.pop todo in
      List.iter (fun fn -> stmts fn.use nothing None fn.body) (Hashtbl.find_all by n)
    done;
    let functions = Hashtbl.create 16 in
    List.iter (fun fn ->
        if not (Hashtbl.mem live (match fn.cls with Some c when unnamed fn.name -> c | _ -> fn.name)) then Hashtbl.replace functions fn.place ()) !fns;
    functions
  with Open -> out

(* The functions that [without] leaves out of a module's tree, with their names *)
let left_out found path (ast : A.module_) =
  let rec stmts cls body = List.concat_map (stmt cls) body
  and stmt cls (s : A.stmt) = match s.s with
    | A.FunctionDef f when Hashtbl.mem found (path, s.sloc) && unhinted ~is_method:(cls <> None) f ->
      [ (s.sloc, match cls with Some c -> c ^ "." ^ f.fname | None -> f.fname) ]
    | A.ClassDef c -> stmts (Some c.cname) c.cbody
    | A.FunctionDef _ -> []
    | _ -> List.concat_map (stmts cls) (W.blocks s) in
  stmts None ast.body

(* [ast] of [path] without those functions that lack a hint: one with all of them has nothing to look for *)
let without found path (ast : A.module_) : A.module_ =
  if Hashtbl.length found = 0 then ast
  else begin
    let rec stmts cls body = List.filter_map (stmt cls) body
    and stmt cls (s : A.stmt) = match s.s with
      | A.FunctionDef f when Hashtbl.mem found (path, s.sloc) && unhinted ~is_method:(cls <> None) f -> None
      | A.ClassDef c ->
        let cbody = stmts (Some c.cname) c.cbody in
        Some (if List.length cbody = List.length c.cbody then s
              else { s with s = A.ClassDef { c with cbody = (if cbody = [] then [ { s with s = A.Pass } ] else cbody) } })
      | A.FunctionDef _ -> Some s
      | _ -> Some (W.map_blocks (fun b -> match stmts cls b with [] when b <> [] -> [ { s with s = A.Pass } ] | b -> b) s) in
    { A.body = stmts None ast.body }
  end
