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
  std : bool;  (** a standard module: it may call a method of an object that it is given, and knows no function or class of the program by name *)
  given : bool;  (** ... one that some object of the program may come to (Flow.may_come) *)
  own : bool;  (** ... and the names that it computes are of its own objects (Types.own_names) *)
}

exception Open of string   (* a name may be computed: what does it, and where *)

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

let open_at what (l : A.loc) = raise (Open (Printf.sprintf "%s:%d: %s" (Filename.basename !Syntax.Diag.file) (A.written l).line what))

(* What an expression that computes a name of an attribute may give, as far as its own text says: names that begin with a text (`"visit_" + x`) *)
let rec begins (e : A.expr) = match e.desc with
  | A.Constant (A.Str t) -> t
  | A.BinOp (a, A.Add, _) -> begins a
  | A.BinOp ({ desc = A.Constant (A.Str t); _ }, A.Mod, _) -> (match String.index_opt t '%' with Some i -> String.sub t 0 i | None -> t)
  | A.JoinedStr (x :: _) -> begins x
  | A.Call ({ desc = A.Attribute ({ desc = A.Constant (A.Str t); _ }, "format"); _ }, _, _) -> (match String.index_from_opt t 0 '{' with Some i -> String.sub t 0 i | None -> t)
  | _ -> ""

(* What is done where a name is computed, by the function that computes it and its arguments; where the names of an object are listed *)
(* (setattr(o, n, v) reads nothing by the name: it may run a property's setter alone) *)
let only_stores n args = n = "setattr" && List.compare_length_with args 3 = 0 && not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) args)
let computed : (string -> A.expr list -> A.loc -> unit) ref = ref (fun n args l -> if not (only_stores n args) then open_at (n ^ "() of a name that is computed") l)
let listed : (string -> A.loc -> unit) ref = ref (fun n l -> open_at (n ^ ", which names an object's attributes") l)
let with_rules ~computed:c ~listed:l f =
  let was = (!computed, !listed) in
  computed := c; listed := l;
  Fun.protect ~finally:(fun () -> computed := fst was; listed := snd was) f

(* The names that the functions, lambdas and comprehensions around bind: `for dir in DIRS` is no built-in's dir *)
let scopes : (string -> bool) list ref = ref []
let inside own f =
  let was = !scopes in
  scopes := own :: was;
  Fun.protect ~finally:(fun () -> scopes := was) f
let all_args (a : A.arguments) = a.posonlyargs @ a.args @ Option.to_list a.vararg @ a.kwonlyargs @ Option.to_list a.kwarg
let of_args (a : A.arguments) n = List.exists (fun (x : A.arg) -> x.name = n) (all_args a)
let in_function (f : A.funcdef) body =
  let assigned = lazy (W.assigned_names f.body) in
  inside (fun n -> (of_args f.fargs n || Hashtbl.mem (Lazy.force assigned) n) && not (List.mem_assoc n (W.global_decls f.body))) body

let rec expr use (e : A.expr) =
  (match e.desc with
   | A.Name n when List.mem n listing && not (List.exists (fun own -> own n) !scopes) -> use n; !listed n e.loc
   | A.Attribute (_, n) when List.mem n listing && not (List.mem n built_in_listing) -> use n; !listed n e.loc
   (* (a copy of a method, for a constant or for a type, is called by the method's own name on an object whose class is not known) *)
   | A.Attribute (_, n) when Names.is_hidden n -> use n; Option.iter use (Hashtbl.find_opt Syntax.Diag.shown_names n)
   | A.Name n | A.Attribute (_, n) -> use n
   | A.Constant (A.Str s) -> List.iter use (words s)
   (* (what isinstance() looks for in a Protocol, by names that the statement after its class has in a text) *)
   | A.Call ({ desc = A.Name n; _ }, args, _) when n = Syntax.Dyn_protocols.noted ->
     List.iter (fun (x : A.expr) -> match x.desc with A.Constant (A.Str s) -> List.iter use (String.split_on_char ' ' s) | _ -> ()) args
   | A.Call (f, args, _) when (match f.desc with A.Name n | A.Attribute (_, n) -> List.mem n by_name | _ -> false) ->
     let n = match f.desc with A.Name n | A.Attribute (_, n) -> n | _ -> "" in
     let named = match n, args with
       | ("attrgetter" | "methodcaller"), xs -> Some xs
       | _, _ :: x :: _ when not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) args) -> Some [ x ]
       | _ -> None in
     (* (the dict of an object's attributes, by its name: `getattr(o, "__dict__")["n"] = 1` is `o.__dict__["n"] = 1`) *)
     let lists (x : A.expr) = match x.desc with A.Constant (A.Str s) -> List.mem "__dict__" (String.split_on_char '.' s) | _ -> false in
     (match named with
      | None -> !computed n args e.loc
      | Some named ->
        if n <> "hasattr" && List.exists lists named then !listed "__dict__" e.loc;
        if not (List.for_all (fun (x : A.expr) -> match x.desc with A.Constant _ -> true | _ -> n = "methodcaller" && x != List.hd args) named) then !computed n args e.loc)
   | _ -> ());
  match e.desc with
  | A.Lambda (a, body) ->
    List.iter (expr use) (a.defaults @ List.filter_map Fun.id a.kw_defaults);
    inside (of_args a) (fun () -> expr use body)
  | A.ListComp (_, gs) | A.SetComp (_, gs) | A.GeneratorExp (_, gs) | A.DictComp (_, _, gs) ->
    (match gs with g :: _ -> expr use g.iter | [] -> ());
    let first = match gs with g :: _ -> Some g.iter | [] -> None in
    inside (fun n -> List.exists (fun (g : A.comprehension) -> List.mem n (W.target_names g.target)) gs) (fun () ->
        List.iter (fun x -> if not (match first with Some y -> x == y | None -> false) then expr use x) (W.children e))
  | _ -> List.iter (expr use) (W.children e)

let rec pattern use (p : A.pattern) = match p.p with
  | A.MatchClass (_, ps, names, qs) -> List.iter use names; List.iter (pattern use) (ps @ qs)
  | A.MatchSequence ps | A.MatchOr ps -> List.iter (pattern use) ps
  | A.MatchMapping (_, ps, _) -> List.iter (pattern use) ps
  | A.MatchAs (Some p, _) -> pattern use p
  | A.MatchValue _ | A.MatchSingleton _ | A.MatchStar _ | A.MatchAs (None, _) -> ()

let defaults (f : A.funcdef) = f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults

type fn = { place : string * A.loc; name : string; cls : string option; body : A.stmt list; use : string -> unit; std : bool; rules : (unit -> unit) -> unit }

(* The names that [body] mentions, those of the functions [own] takes left out: [own s f] says whether it does *)
let rec stmts use own cls (body : A.stmt list) = List.iter (stmt use own cls) body
and stmt use own cls (s : A.stmt) =
  match s.s with
  | A.Expr { desc = A.Constant (A.Str _); _ } -> ()   (* (a docstring) *)
  | A.Expr { desc = A.Call ({ desc = A.Name n; _ }, _, _); _ } when n = Names.copied -> ()
  | A.FunctionDef f ->
    List.iter (expr use) (f.decorators @ defaults f);
    if not (own cls s f) then in_function f (fun () -> stmts use (fun _ _ _ -> false) None f.body)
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

(* The places of those functions, by file; none of a program that is not seen whole. [never_run]: a function by its module's path and its place
   that the flow of types came to from nowhere, in an earlier load *)
let find ?(never_run = fun _ _ -> false) (units : unit_in list) : (string * A.loc, unit) Hashtbl.t =
  let out = Hashtbl.create 16 in
  let live = Hashtbl.create 256 and todo = Queue.create () in
  let use n = if not (Hashtbl.mem live n) then (Hashtbl.replace live n (); Queue.add n todo) in
  (* (what the standard modules name: methods. One that computes a name may call any, and so may `getattr(o, "visit_" + n)` each that begins so) *)
  let any_method = ref false and prefixes = ref [] and any_setter = ref false and setters = Hashtbl.create 4 in
  let live_lib = Hashtbl.create 256 and live_std = Hashtbl.create 256 in
  let use_lib ~given n =
    if not (Hashtbl.mem live_std n) then (Hashtbl.replace live_std n (); Queue.add n todo);
    if given && not (Hashtbl.mem live_lib n) then (Hashtbl.replace live_lib n (); Queue.add n todo) in
  let fns = ref [] in
  let nothing _ _ _ = false in
  (* (the classes of a module that computes names of its own objects, and the program's below them: it may compute any method's) *)
  let computing = Hashtbl.create 16 in
  let classes f (b : A.stmt list) = List.iter (fun (s : A.stmt) -> match s.s with A.ClassDef c -> f c | _ -> ()) b in
  List.iter (fun (u : unit_in) -> if u.own then classes (fun c -> Hashtbl.replace computing c.cname ()) u.ast.body) units;
  let below (u : unit_in) (c : A.classdef) = Hashtbl.length computing > 0 && List.exists (fun b -> W.exists_expr (fun (e : A.expr) -> match e.desc with
      | A.Name n | A.Attribute (_, n) -> Hashtbl.mem computing n || Hashtbl.mem computing (u.means n) | _ -> false) b) c.bases in
  let rec close () =
    let n = Hashtbl.length computing in
    List.iter (fun (u : unit_in) -> classes (fun c -> if below u c then Hashtbl.replace computing c.cname ()) u.ast.body) units;
    if Hashtbl.length computing > n then close () in
  if Hashtbl.length computing > 0 then close ();
  let again () = Queue.add "" todo in
  let rule u n args l =
    if u.own then ()
    else if u.std then (if u.given && not !any_method then (any_method := true; again ()))
    else match args with
      | _ when only_stores n args -> if not !any_setter then (any_setter := true; again ())
      | [ _; x ] | [ _; x; _ ] when begins x <> "" -> if not (List.mem (begins x) !prefixes) then (prefixes := begins x :: !prefixes; again ())
      | _ -> open_at (n ^ "() of a name that is computed") l in
  let list u n l = if u.own then () else if u.std && not (List.mem n [ "globals"; "locals"; "eval"; "exec"; "find_type" ]) then (if u.given && not !any_method then (any_method := true; again ()))
    else open_at n l in
  try
    List.iter (fun (u : unit_in) ->
        let use = if u.std then use_lib ~given:u.given else use in
        let use n = use n; let m = u.means n in if m <> n then use m in
        with_rules ~computed:(rule u) ~listed:(list u) @@ fun () ->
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
            if List.exists (fun (d : A.expr) -> match d.desc with A.Attribute (_, "setter") -> true | _ -> false) f.decorators then Hashtbl.replace setters f.fname ();
            if protocol || f.fname = Syntax.Iterclass.iterate_name || special f.fname && f.fname <> "__init__" && cls = None || List.mem f.fname called_by_runtime
               || not (List.for_all plain_decorator f.decorators) then (use f.fname; false)
            else if u.own || (match cls with Some c -> Hashtbl.mem computing c | None -> false) then (use f.fname; false)
            else (fns := { place = (u.path, s.sloc); name = f.fname; cls; body = f.body; use; std = u.std; rules = (fun g -> in_function f (fun () -> with_rules ~computed:(rule u) ~listed:(list u) g)) } :: !fns; true) in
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
    (* (a method that only a standard module names: what is given to one says whether any calls it, where that is known) *)
    let by_lib fn = (!any_method || Hashtbl.mem live_lib fn.name) && not fn.std && not (never_run (fst fn.place) (snd fn.place)) in
    let lives fn = fn.cls <> None && not (unnamed fn.name) && by_lib fn || List.exists (fun prefix -> String.starts_with ~prefix fn.name) !prefixes
                   || !any_setter && fn.cls <> None && Hashtbl.mem setters fn.name || match fn.cls with
      | Some c when unnamed fn.name -> Hashtbl.mem live c || fn.std && Hashtbl.mem live_std c
      | None when not fn.std -> Hashtbl.mem live fn.name
      | _ -> Hashtbl.mem live fn.name || fn.std && Hashtbl.mem live_std fn.name in
    let looked = Hashtbl.create 64 in
    while not (Queue.is_empty todo) do
      let n = Queue.pop todo in
      let look fn = if lives fn && not (Hashtbl.mem looked fn.place) then (Hashtbl.replace looked fn.place (); fn.rules (fun () -> stmts fn.use nothing None fn.body)) in
      if n = "" then List.iter look !fns else List.iter look (Hashtbl.find_all by n)
    done;
    let functions = Hashtbl.create 16 in
    List.iter (fun fn ->
        if not (lives fn) then Hashtbl.replace functions fn.place ()) !fns;
    functions
  with Open _ -> out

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

(* -- methods that every class below replaces -- *)

(* The methods of a class that is only ever a base, where each class below it has a def of its own in the way: no object has them, and
   what they do with the fields would decide the fields' types. So a base over an array whose `__getitem__`, `__setitem__` and
   `copy_data_from` a class over a list of arrays writes anew, in a program that makes objects of the second alone.

   A class is only a base where no name, attribute, import or text says its name but the bases of others, and nothing walks from one class
   to another ([walks]). `super().m()` keeps the methods m. `__init__` stays, which says what fields there are. *)
let walks = [ "__subclasses__"; "__mro__"; "mro"; "__bases__"; "__base__"; "__class__"; "getmro"; "__orig_bases__" ]

let replaced (bodies : (string * A.stmt list) list) : (string * A.loc, unit) Hashtbl.t =
  let out = Hashtbl.create 4 in
  let mentioned = Hashtbl.create 256 and by_super = Hashtbl.create 8 in
  let use n = Hashtbl.replace mentioned n () in
  let classes = List.concat_map (fun (path, body) -> List.filter_map (fun (s : A.stmt) -> match s.s with
      | A.ClassDef c -> Some (path, c) | _ -> None) body) bodies in
  if List.exists (fun (_, (c : A.classdef)) -> c.bases <> []) classes then begin
    let supers = ref 0 and asked = ref 0 in
    let see (e : A.expr) = ignore (W.exists_expr (fun (e : A.expr) -> (match e.desc with
        | A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, [], []); _ }, n) -> incr asked; Hashtbl.replace by_super n ()
        | A.Name "super" -> incr supers
        | _ -> ()); false) e) in
    (* (the classes of the top without their bases, and every class with its bases where one is anywhere else) *)
    let bare top (s : A.stmt) = match s.s with
      | A.ClassDef c when top -> { s with s = A.ClassDef { c with bases = List.filter (fun (b : A.expr) -> match b.desc with A.Name _ -> false | _ -> true) c.bases } }
      | _ -> s in
    let rec supers_in (s : A.stmt) =
      List.iter see (W.own_exprs s); List.iter (List.iter supers_in) (W.blocks s);
      match s.s with A.FunctionDef f -> List.iter see (f.decorators @ defaults f); List.iter supers_in f.body | A.ClassDef c -> List.iter supers_in c.cbody | _ -> () in
    try
      List.iter (fun (_, body) -> List.iter supers_in body; stmts use (fun _ _ _ -> false) None (List.map (bare true) body)) bodies;
      if !supers = !asked && not (List.exists (Hashtbl.mem mentioned) ("*" :: walks)) then begin
        let named n = List.filter (fun (_, (c : A.classdef)) -> c.cname = n) classes in
        let one n = match named n with [ _ ] -> true | _ -> false in
        let base (c : A.classdef) = match c.bases with [ { desc = A.Name b; _ } ] -> Some b | _ -> None in
        let has (c : A.classdef) n = List.exists (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> f.fname = n && f.decorators = [] | _ -> false) c.cbody in
        let above (c : A.classdef) n = List.exists (fun (b : A.expr) -> W.exists_expr (fun e -> e.A.desc = A.Name n) b) c.bases in
        List.iter (fun (path, (c : A.classdef)) ->
            let below n = List.filter (fun (_, d) -> above d n) classes in
            if one c.cname && c.cdecorators = [] && c.keywords = [] && below c.cname <> [] && not (Hashtbl.mem mentioned c.cname) then
              (* whether every class below [n] finds a def of [m] before it comes to [n] *)
              let rec hidden depth n m =
                depth < 20 && List.for_all (fun (_, (d : A.classdef)) ->
                    one d.cname && base d = Some n && d.keywords = []
                    && (has d m || not (Hashtbl.mem mentioned d.cname) && below d.cname <> [] && hidden (depth + 1) d.cname m)) (below n) in
              List.iter (fun (s : A.stmt) -> match s.s with
                  | A.FunctionDef f when f.fname <> "__init__" && f.fname <> "__new__" && f.decorators = [] && not f.is_async && not (W.contains_yield f.body)
                                         && not (Hashtbl.mem by_super f.fname) && W.binding_sites c.cbody f.fname = 1 && hidden 0 c.cname f.fname ->
                    Hashtbl.replace out (path, s.sloc) ()
                  | _ -> ()) c.cbody) classes
      end;
      out
    with Open _ -> Hashtbl.create 1
  end
  else out

(* What such a method is then: one that raises, as an abstract one does *)
let without_replaced found path (body : A.stmt list) =
  if Hashtbl.length found = 0 then body
  else List.map (fun (s : A.stmt) -> match s.s with
      | A.ClassDef c ->
        let cbody = List.map (fun (m : A.stmt) -> match m.s with
            | A.FunctionDef ({ body = first :: _; _ } as f) when Hashtbl.mem found (path, m.sloc) ->
              (* (one that does nothing with an attribute says nothing of a field) *)
              let rec attribute (s : A.stmt) = List.exists (W.exists_expr (fun e -> match e.A.desc with A.Attribute _ -> true | _ -> false)) (W.stmt_exprs s) || List.exists (List.exists attribute) (W.blocks s) in
              if not (List.exists attribute f.body) then m
              else { m with s = A.FunctionDef { f with body = [ { first with s = A.Raise (Some (A.mk (A.Name "NotImplementedError") first.sloc), None) } ] } }
            | _ -> m) c.cbody in
        if List.for_all2 ( == ) cbody c.cbody then s else { s with s = A.ClassDef { c with cbody } }
      | _ -> s) body

(* -- tables that nothing reads -- *)

(* A table that a module's top makes of the functions and classes defined above it and of constants, and whose name nothing in the program
   mentions (`BENCHMARKS = {"sor": (bench_sor, 100)}` in a program that calls bench_sor itself): None in its place, so that what it
   names is reached, and taken for a value that anything may call, only where the program does so. Its making does nothing else.

   [bodies]: the trees of the program's own modules, by their files. The places of such tables; none where a name may be computed. *)
let tables (bodies : (string * A.stmt list) list) : (string * A.loc, unit) Hashtbl.t =
  let out = Hashtbl.create 4 in
  let rec number (e : A.expr) = match e.desc with
    | A.Constant (A.Int _ | A.Float _) -> true
    | A.UnaryOp (A.USub, x) -> number x
    | A.BinOp (a, (A.Add | A.Sub | A.Mult), b) -> number a && number b
    | _ -> false in
  let candidates (path, body) =
    let defined = Hashtbl.create 16 in
    let rec plain (e : A.expr) = match e.desc with
      | A.Constant _ -> true
      | A.UnaryOp _ | A.BinOp _ -> number e
      (* (binding_sites does not count classes) *)
      | A.Name n -> Hashtbl.find_opt defined n = Some 1 && W.binding_sites body n <= 1
      | A.Tuple es | A.List es -> List.for_all plain es
      | A.Dict (ks, vs) -> List.for_all (function Some { A.desc = A.Constant _; _ } -> true | _ -> false) ks && List.for_all plain vs
      | _ -> false in
    List.filter_map (fun (s : A.stmt) -> match s.s with
        | A.FunctionDef { fname = n; _ } | A.ClassDef { cname = n; _ } ->
          Hashtbl.replace defined n (1 + Option.value (Hashtbl.find_opt defined n) ~default:0); None
        | A.Assign ([ { desc = A.Name n; _ } ], ({ desc = A.Tuple _ | A.List _ | A.Dict _; _ } as v))
          when not (special n) && W.binding_sites body n = 1 && plain v && W.exists_expr (fun e -> match e.A.desc with A.Name _ -> true | _ -> false) v ->
          Some (s, (path, n))
        | _ -> None) body in
  match List.concat_map candidates bodies with
  | [] -> out
  | found ->
    let mentioned = Hashtbl.create 256 in
    let use n = Hashtbl.replace mentioned n () in
    let global (s : A.stmt) = match s.s with A.Global ns | A.Nonlocal ns -> List.iter use ns | _ -> () in
    let rec globals b = List.iter (fun (s : A.stmt) -> global s; List.iter globals (W.blocks s);
                                    match s.s with A.FunctionDef f -> globals f.body | A.ClassDef c -> globals c.cbody | _ -> ()) b in
    (try
       List.iter (fun (_, body) ->
           let body = List.filter (fun s -> not (List.mem_assq s found)) body in
           globals body;
           stmts use (fun _ _ _ -> false) None body) bodies;
       if not (Hashtbl.mem mentioned "*") then
         List.iter (fun ((s : A.stmt), (path, n)) -> if not (Hashtbl.mem mentioned n) then Hashtbl.replace out (path, s.sloc) ()) found
     with Open _ -> ());
    out

let without_tables found path (body : A.stmt list) =
  if Hashtbl.length found = 0 then body
  else List.map (fun (s : A.stmt) -> match s.s with
      | A.Assign (t, v) when Hashtbl.mem found (path, s.sloc) -> { s with s = A.Assign (t, { v with desc = A.Constant A.None_ }) }
      | _ -> s) body
