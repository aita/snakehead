(* SPDX-License-Identifier: MIT *)
(* The warnings of the tag `untyped` (docs/design/pedantic.md, 2.7): the names of dynamic code without a hint whose
   type inference leaves open, which are Anys or hold items that are. One warning for a cause, at the first of its
   names, with how many more there are.

   Run once the program is checked, and only where the tag is not off; it reads what the checker found and changes
   nothing. A name's cause is why Anys has it in its set, or, of one that is an Any because the value given to it is
   (`y = x.a`), the cause of the first name without a type that this value reads, and where it reads none the
   operation itself (`json.loads(s)`). An error that is about an Any is taken for the cause of what its statement
   reads. What follows from an Any that the program wrote is not reported: a hint is the
   way to say that an Any is meant. *)
module A = Syntax.Ast
module W = Syntax.Ast_walk
open Hir

type cause =
  | Error of string * A.loc * string   (* the checker's, in a file: the types there have no one answer *)
  | Value of string * A.loc * string * bool   (* what an operation gives, by its text; true: its items *)
  | Unseen of string   (* a function called where the compiler does not see the call *)
  | Any_method   (* getattr() of a name computed when the program runs may find the function *)
  | Unbound of Anys.key   (* a name that may have no value where it is read *)
  | Set_by_name of string   (* a field that an operation on an Any may set *)
  | Every of string   (* every name of the program's *)
  | Nothing of string * A.loc   (* no more is known; the name's own place *)

(* What a name's type is open for: a cause, an Any that the program wrote, or nothing known (a cycle of names) *)
type answer = Because of cause | Written | Unknown

type found = { key : Anys.key; n : Anys_report.name; file : string; place : A.loc; within : string }

(* One module of the program's own, as written *)
type source = { path : string; display : string; tree : A.module_; text : A.loc -> string }

(* A value that a name is given: the module, the functions around it, the expression *)
type given = { src : source; fns : Anys.fn list; value : A.expr; at : A.loc }

let params (f : A.funcdef) =
  let a = f.fargs in
  a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg

(* Whose a name is; an except clause's is its function's, as every other name bound there *)
let name_key path (fns : Anys.fn list) n =
  match fns with
  | fn :: _ when Hashtbl.mem (W.handler_names fn.f.body) n && not (Anys.global_in fn.f n) -> Anys.Local (path, Anys.at fn.sloc, n)
  | _ -> Anys.name_key path fns n

let rec every (e : A.expr) = e :: List.concat_map every (W.children e)

let sources (p : program) =
  List.filter_map (fun (m : module_) ->
      match Hashtbl.find_opt Log_calls.places m.mod_name, Hashtbl.find_opt mod_files m.mod_name with
      | Some (_, _, path), Some display when Anys_report.is_dynamic m.mod_name && Project.own_module path -> (
        match Syntax.Mangle.module_ (Syntax.Parse.module_ m.source) with
        | tree -> Some (m, { path; display; tree; text = Ranges.source_text m.source })
        | exception Syntax.Diag.Error _ -> None)   (* (a module made here, which has no such source) *)
      | _ -> None) p.modules

(* What the trees say of the names: where each is bound and the values it is given; the hints, true where one
   mentions Any; the functions *)
let read_trees (srcs : source list) =
  let given : (Anys.key, given) Hashtbl.t = Hashtbl.create 64 and places : (Anys.key, A.loc) Hashtbl.t = Hashtbl.create 64 in
  let hints : (Anys.key, bool) Hashtbl.t = Hashtbl.create 64 and functions = ref [] in
  let place k l = match Hashtbl.find_opt places k with Some (o : A.loc) when Anys.at o <= Anys.at l -> () | _ -> Hashtbl.replace places k l in
  let any_in (e : A.expr) =
    List.exists (fun (x : A.expr) -> match x.desc with
        | A.Name "Any" | A.Attribute (_, "Any") -> true
        | A.Constant (A.Str s) -> W.mentions_word "Any" s
        | _ -> false) (every e) in
  let hint k e = Hashtbl.replace hints k (any_in e || Hashtbl.find_opt hints k = Some true) in
  List.iter (fun src ->
      let give fns k value at = place k at; Option.iter (fun value -> Hashtbl.add given k { src; fns; value; at }) value in
      let rec target fns (t : A.expr) value =
        match t.desc, value with
        | (A.Tuple ts | A.List ts), Some { A.desc = (A.Tuple vs | A.List vs); _ }
          when List.length ts = List.length vs && not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) (ts @ vs)) ->
          List.iter2 (fun t v -> target fns t (Some v)) ts vs
        | (A.Tuple ts | A.List ts), _ -> List.iter (fun t -> target fns t value) ts
        | A.Starred t, _ -> target fns t value
        | (A.Name _ | A.Attribute _), _ -> List.iter (fun k -> give fns k value t.loc) (Anys.targets src.path fns t)
        | A.Subscript (o, _), Some v -> List.iter (fun k -> Hashtbl.add given k { src; fns; value = v; at = t.loc }) (Anys.targets src.path fns o)
        | _ -> () in
      let exprs fns (s : A.stmt) =
        List.iter (fun e -> List.iter (fun (e : A.expr) -> match e.desc with
            | A.NamedExpr (t, v) -> target fns t (Some v)
            | _ -> ()) (every e)) (W.own_exprs s) in
      let rec stmt cls fns (s : A.stmt) =
        exprs fns s;
        (match s.s with
         | A.Assign (ts, v) -> List.iter (fun t -> target fns t (Some v)) ts
         | A.AugAssign (t, _, v) -> target fns t (Some v)
         | A.AnnAssign (t, a, _, _) ->
           let ks = Anys.targets src.path fns t @ (if cls <> None then List.map (fun n -> Anys.Field n) (W.target_names t) else []) in
           List.iter (fun k -> hint k a) ks
         | A.For (t, it, _, _) -> target fns t (Some it)
         | A.With (items, _) -> List.iter (fun (w : A.withitem) -> Option.iter (fun t -> target fns t (Some w.context_expr)) w.optional_vars) items
         | A.Return (Some v) -> List.iter (fun (fn : Anys.fn) -> Hashtbl.add given (Anys.Result (src.path, Anys.at fn.sloc)) { src; fns; value = v; at = v.loc })
                                  (match fns with fn :: _ -> [ fn ] | [] -> [])
         | A.Match (x, _) ->
           Hashtbl.iter (fun n () -> let k = name_key src.path fns n in
                          if not (Hashtbl.mem places k) then give fns k (Some x) s.sloc) (W.assigned_names [ s ])
         | A.Try (_, hs, _, _) -> List.iter (fun (h : A.handler) -> Option.iter (fun n -> place (name_key src.path fns n) h.hloc) h.hname) hs
         | A.FunctionDef f ->
           let fn = { Anys.path = src.path; f; sloc = s.sloc; cls } in
           functions := (src, fn) :: !functions;
           List.iter (fun (x : A.arg) ->
               let k = Anys.Local (src.path, Anys.at s.sloc, x.name) in
               place k x.aloc; Option.iter (hint k) x.annotation) (params f);
           let r = Anys.Result (src.path, Anys.at s.sloc) in
           place r s.sloc; Option.iter (hint r) f.returns;
           List.iter (stmt None (fn :: fns)) f.body
         | A.ClassDef c ->
           List.iter (fun (s : A.stmt) -> match s.s with
               | A.Assign (ts, v) -> List.iter (fun t -> List.iter (fun n -> give fns (Anys.Field n) (Some v) t.A.loc) (W.target_names t)) ts
               | _ -> ()) c.cbody;
           List.iter (stmt (Some c.cname) fns) c.cbody
         | _ -> ());
        List.iter (List.iter (stmt cls fns)) (W.blocks s) in
      List.iter (stmt None []) src.tree.body) srcs;
  (given, places, hints, !functions)

(* An error's text without the advice at its end: the warning has its own *)
let short_error msg =
  (* a function as the inference names its type, and a type that it has not found (?ret12) *)
  let rec after_name s i = if i < String.length s && (match s.[i] with 'a' .. 'z' | '0' .. '9' -> true | _ -> false) then after_name s (i + 1) else i in
  let msg = String.concat "" (match String.split_on_char '?' msg with
      | [] -> []
      | first :: rest -> first :: List.map (fun s ->
          if String.starts_with ~prefix:"fn:" s then String.sub s 3 (String.length s - 3)
          else match after_name s 0 with 0 -> "?" ^ s | n -> "a type not found" ^ String.sub s n (String.length s - n)) rest) in
  let msg = match List.find_opt (fun (p, _) -> String.starts_with ~prefix:p msg) [ ("dict keys must be ", "dict"); ("set elements must be ", "set") ] with
    | Some (_, what) -> Printf.sprintf "what the %s is given as its %s has no one type that such a %s takes" what (if what = "dict" then "keys" else "elements") what
    | None -> msg in
  List.fold_left (fun msg advice ->
      let n = String.length advice in
      let rec at i = if i + n > String.length msg then msg else if String.sub msg i n = advice then String.sub msg 0 i else at (i + 1) in
      at 0) msg [ "; add a hint"; "; add hints"; ": add a hint" ]

(* The calls that find a function by a name computed while the program runs *)
let by_name (e : A.expr) = match e.desc with
  | A.Call ({ desc = (A.Name ("getattr" | "methodcaller" | "attrgetter") | A.Attribute (_, ("methodcaller" | "attrgetter"))) as f; _ }, args, _) ->
    let n = match f, args with A.Name "getattr", _ :: n :: _ -> Some n | A.Name "getattr", _ -> None | _, n :: _ -> Some n | _ -> None in
    (match n with Some { desc = A.Constant _; _ } | None -> false | Some _ -> true)
  | A.Call ({ desc = A.Name ("globals" | "locals" | "vars" | "eval" | "exec"); _ }, _, _) -> true
  | _ -> false

(* What takes the most types of the program, the worst first (add_warnings), and whether it is asked for. Lifetime: a check *)
let worst : string list ref = ref []
let asked = ref false

(* The names of dynamic code without a type, and what the program says of them (add_warnings) *)
type search = {
  own : (Hir.module_ * source) list;  (** the program's own modules *)
  given : (Anys.key, given) Hashtbl.t;  (** what is given to a name, and where *)
  hints : (Anys.key, bool) Hashtbl.t;  (** the names with a hint; whether it is an Any *)
  functions : (source * Anys.fn) list;  (** the program's functions *)
  called : (string, source * Anys.fn) Hashtbl.t;  (** the functions by the names that calls have for them: a class's __init__ by the class's *)
  receivers : (string, given) Hashtbl.t;  (** the receivers of the calls of each name *)
  open_ : (Anys.key, found) Hashtbl.t;  (** the names left open *)
  holders : (string, Anys.key) Hashtbl.t;  (** the names given a function as it is, whose calls the compiler does not see *)
  known : (Anys.key, answer) Hashtbl.t;  (** the causes found so far *)
}

(* The arguments that calls give the parameters, and the receivers of the calls of each name *)
let calls (search : search) src fns (e : A.expr) =
  let { given; called; receivers; _ } = search in
  match e.desc with
  | A.Call (f, args, kws) ->
    let name = match f.desc with
      | A.Name n -> Some n
      | A.Attribute (o, n) ->
        Hashtbl.add receivers n { src; fns; value = o; at = e.loc };
        (* what a container is given goes to the names that hold it *)
        if List.mem n [ "append"; "appendleft"; "extend"; "insert"; "add"; "update"; "setdefault" ] then
          List.iter (fun k -> List.iter (fun (v : A.expr) -> Hashtbl.add given k { src; fns; value = v; at = v.loc }) args) (Anys.targets src.path fns o);
        Some n
      | _ -> None in
    let give (fn : Anys.fn) n (v : A.expr) = Hashtbl.add given (Anys.Local (fn.path, Anys.at fn.sloc, n)) { src; fns; value = v; at = v.loc } in
    List.iter (fun ((_, fn) : source * Anys.fn) ->
        let ps = fn.f.fargs.posonlyargs @ fn.f.fargs.args in
        let ps = if fn.cls <> None && not (Anys.is_static fn.f) then (match ps with _ :: r -> r | [] -> []) else ps in
        List.iteri (fun i a -> Option.iter (fun (x : A.arg) -> give fn x.name a) (List.nth_opt ps i)) args;
        List.iter (fun (k : A.keyword) -> Option.iter (fun n -> give fn n k.value) k.arg) kws)
      (match name with Some n -> Hashtbl.find_all called n | None -> [])
  | _ -> ()

(* The function at a place *)
let function_at (search : search) path l = List.find_opt (fun ((_, fn) : source * Anys.fn) -> fn.path = path && Anys.at fn.sloc = l) search.functions

(* a function that nothing calls, not even an operation on an Any: one report for it *)
let uncalled (search : search) path l = match function_at search path l with
  | None -> false
  | Some (_, fn) ->
    let k = match Anys.params fn @ Anys.result fn with k :: _ when Anys.is path k -> Hashtbl.find_opt Anys.causes k | _ -> None in
    let n = match fn.f.fname, fn.cls with "__init__", Some c -> c | n, _ -> n in
    (match k with Some Anys.No_call_seen -> true | Some (Anys.Stopped (_, _, m)) -> m = "is never called" | _ -> false)
    && not (Anys.is_reached (Called n) || Anys.is_reached (Read n) || Anys.is_reached (Value n))

(* (what is passed to __exit__ has the types that the language gives it) *)
let exit_parameter (search : search) key = match key with
  | Anys.Local (path, l, n) -> (match function_at search path l with
      | Some (_, fn) -> List.mem fn.f.fname [ "__exit__"; "__aexit__" ] && fn.cls <> None && List.exists (fun (x : A.arg) -> x.name = n) (params fn.f)
      | None -> false)
  | _ -> false

(* what a value reads, the outermost first; not what a comprehension or a lambda in it binds *)
let reads (search : search) (g : given) =
  let { called; _ } = search in
  List.concat_map (fun (e : A.expr) -> match e.desc with
      | A.Name n -> [ name_key g.src.path g.fns n ]
      | A.Attribute (o, x) -> [ Anys.attribute g.src.path g.fns o x ]
      | A.Call ({ desc = (A.Name n | A.Attribute (_, n)); _ }, _, _) -> List.concat_map (fun (_, fn) -> Anys.result fn) (Hashtbl.find_all called n)
      | _ -> []) (every g.value)

(* Whether a name has no type *)
let is_open (search : search) k = Hashtbl.mem search.open_ k || Hashtbl.find_opt search.hints k = Some true

(* Why a name has no type: the cause, and the name's that it comes from *)
let rec answer (search : search) k =
  let { hints; known; _ } = search in
  match Hashtbl.find_opt known k with
  | Some a -> a
  | None ->
    Hashtbl.replace known k Unknown;   (* (while it is looked for: names that take each other's values) *)
    let a = if Hashtbl.find_opt hints k = Some true then Written else found_for search k in
    Hashtbl.replace known k a; a

(* The first of the names whose cause is known *)
and first (search : search) ks = List.fold_left (fun acc k -> match acc with
    | Because _ -> acc
    | _ -> match answer search k with Unknown -> acc | a -> a) Unknown ks

(* ... of values: the first name without a type that one reads *)
and of_values (search : search) gs = first search (List.concat_map (fun g -> List.filter (is_open search) (reads search g)) gs)

(* ... of a parameter whose function is called where nothing sees it *)
and unseen (search : search) fn_name =
  let { receivers; holders; _ } = search in
  match of_values search (Hashtbl.find_all receivers fn_name) with
  | Because _ | Written as a -> a
  | Unknown ->
    match first search (List.filter (is_open search) (List.sort compare (Hashtbl.find_all holders fn_name))) with
    | Unknown -> Because (Unseen fn_name)
    | a -> a

(* the names that take a name's value as it is *)
and of_copies (search : search) gs =
  of_values search (List.filter (fun (g : given) -> match g.value.desc with A.Name _ | A.Attribute _ -> true | _ -> false) gs)

(* ... of an error of the checker *)
and of_error (search : search) file l msg =
  let { own; _ } = search in
  let nothing = Because (Error (file, l, short_error msg)) in
  if not (W.mentions_word "Any" msg) then nothing else
    match List.find_opt (fun src -> src.display = file) (List.map snd own) with
    | None -> nothing
    | Some src -> match Anys.find src.path None [] src.tree.body l with
      | None | Some ({ s = A.FunctionDef _ | A.ClassDef _; _ }, _) -> nothing
      | Some (s, fns) ->
        let value e = { src; fns; value = e; at = s.sloc } in
        (match of_values search (List.map value (W.own_exprs s)) with Unknown -> nothing | a -> a)

(* ... looked for *)
and found_for (search : search) k =
  let { given; _ } = search in
  let gs = List.sort (fun a b -> compare (Anys.at a.at) (Anys.at b.at)) (Hashtbl.find_all given k) in
  let function_name () = match k with
    | Anys.Local (path, l, _) | Result (path, l) -> (match function_at search path l with
        | Some (_, { f = { fname = "__init__"; _ }; cls = Some c; _ }) -> c
        | Some (_, fn) -> fn.f.fname
        | None -> "")
    | _ -> "" in
  match Hashtbl.find_opt Anys.causes k with
  | Some (Follows k') -> (match answer search k' with Unknown -> of_operation search k gs | a -> a)
  | Some (Stopped (_, _, "is never called") | No_call_seen) -> unseen search (function_name ())
  | Some (Stopped (_, _, msg)) when String.starts_with ~prefix:"returning getattr()'s result" msg -> of_operation search k gs
  | Some (Stopped (file, l, msg)) -> (match of_copies search gs with Unknown -> of_error search file l msg | a -> a)
  | Some Unbound -> Because (Unbound k)
  | Some (By (Set n)) -> Because (Set_by_name n)
  | Some (By (Read n | Called n | Result_of n)) -> unseen search n
  | Some (By (Value n)) -> Because (Unseen n)
  | Some (By (Any_read | Class_asked)) -> Because Any_method
  | Some (By Any_set) | None when !Anys.whole_for <> "" -> (match of_values search gs with Written -> Written | _ -> Because (Every !Anys.whole_for))
  | Some (By Any_set) | None -> of_operation search k gs

(* ... of an operation on an Any *)
and of_operation (search : search) k gs =
  match of_values search gs with
  | Because _ | Written as a -> a
  | Unknown ->
    (* the value that is most likely the Any: no constant *)
    let plain (g : given) = match g.value.desc with A.Constant _ -> false | _ -> true in
    let items (g : given) = match g.value.desc with
      | A.List _ | A.Tuple _ | A.Set _ | A.Dict _ | A.ListComp _ | A.SetComp _ | A.DictComp _ -> true
      | _ -> false in
    (match List.filter plain gs @ gs with
     | g :: _ -> Because (Value (g.src.display, A.written g.value.loc, g.src.text g.value.loc, items g))
     | [] -> Unknown)

(* A text of the source, no longer than a line has room for *)
let short s =
  let s = String.concat " " (List.filter (( <> ) "") (String.split_on_char ' ' (String.map (fun c -> if c = '\n' then ' ' else c) s))) in
  if String.length s <= 60 then s else begin
    let n = ref 57 in
    while !n > 0 && Char.code s.[!n] land 0xC0 = 0x80 do decr n done;   (* (not inside a character) *)
    String.sub s 0 !n ^ "..."
  end

(* A name, as a warning says it *)
let shown f = match f.n.kind with
  | Parameter -> Printf.sprintf "the parameter %s of %s" f.n.name f.within
  | Result -> Printf.sprintf "the result of %s" f.n.name
  | Local when f.within <> "" -> Printf.sprintf "%s in %s" f.n.name f.within
  | Local | Global -> f.n.name
  | Field -> Printf.sprintf "the field %s of %s" f.n.name f.n.of_class

(* A place, as a warning about [f] says it *)
let at file (l : A.loc) f = if file = f.file then Printf.sprintf "on line %d" l.line else Printf.sprintf "at %s:%d" file l.line

(* A cause, in words *)
let why (search : search) f =
  let { own; _ } = search in
  function
  | Error (file, l, msg) -> Printf.sprintf "%s, %s" (if l = A.no_loc then "in the program" else at file l f) msg
  | Value (file, l, text, false) -> Printf.sprintf "%s, what `%s` gives has no type known when compiling" (at file l f) (short text)
  | Value (file, l, text, true) -> Printf.sprintf "%s, the items of `%s` have no one type known when compiling" (at file l f) (short text)
  | Unseen n -> Printf.sprintf "%s is called where the compiler does not see what it is given" n
  | Nothing _ -> "nothing that it is given says its type"
  | Unbound k ->
    Printf.sprintf "%s may be unbound where it is read (an except clause's name, or one that a function reads)"
      (match k with _ when k = f.key -> "it" | Local (_, _, n) | Global (_, n) | Field n -> n | _ -> "a name")
  | Set_by_name n -> Printf.sprintf "a value whose class is not known when compiling has its attribute %s set, which may be this one" n
  | (Any_method | Every _) as c -> (
    (* (Anys says that a name is computed, not where) *)
    let computed (src : source) = List.find_map (fun (e : A.expr) -> match e.desc with
        | A.Call ({ desc = A.Name ("getattr" | "setattr"); _ }, _ :: x :: _, _) when (match x.desc with A.Constant _ -> false | _ -> true) -> Some (src, e.loc)
        | _ -> None) in
    let rec exprs (s : A.stmt) =
      List.concat_map every (W.own_exprs s) @ List.concat_map (List.concat_map exprs) (W.blocks s)
      @ (match s.s with A.FunctionDef { body; _ } | A.ClassDef { cbody = body; _ } -> List.concat_map exprs body | _ -> []) in
    let place () = List.find_map (fun (_, src) -> computed src (List.concat_map exprs src.tree.body)) own in
    match c, (match c with Every why when not (String.starts_with ~prefix:"getattr()" why) -> None | _ -> place ()) with
    | Any_method, Some (src, l) -> Printf.sprintf "%s, `%s` may be of any method, so what calls it is not known" (at src.display l f) (short (src.text l))
    | Every _, Some (src, l) -> Printf.sprintf "%s, `%s` may be of any attribute, so every name without a hint is an Any" (at src.display l f) (short (src.text l))
    | Every why, None -> Printf.sprintf "every name without a hint is an Any, for: %s" (short_error why)
    | _ -> "an attribute whose name is computed may be any method, so what calls it is not known")

(* What to do about a cause *)
let hint f = function
  | Unbound (Local (_, _, n) | Global (_, n)) ->
    Printf.sprintf "use the name %s for one thing: another in the except clause, or a value given to it on every path" n
  | _ ->
    let written = match f.n.kind with
      | Result -> "-> T" | Field -> Printf.sprintf "self.%s: T" f.n.name
      | _ -> f.n.name ^ ": T" in
    Printf.sprintf "write its type, `%s`, or Any for T where any value is meant" written

(* [left_out]: the functions of dynamic modules that nothing calls and that are not compiled: file, place, name; true
   where the whole program is seen and nothing that runs has the name (Unreached) *)
let add_warnings ~left_out (p : program) =
  let own = sources p in
  let given, places, hints, functions = read_trees (List.map snd own) in
  (* the functions by the names that calls have for them: a class's __init__ by the class's *)
  let called : (string, source * Anys.fn) Hashtbl.t = Hashtbl.create 32 in
  let receivers : (string, given) Hashtbl.t = Hashtbl.create 32 in
  let open_ : (Anys.key, found) Hashtbl.t = Hashtbl.create 64 in
  let holders : (string, Anys.key) Hashtbl.t = Hashtbl.create 16 in
  let known : (Anys.key, answer) Hashtbl.t = Hashtbl.create 64 in
  let search = { own; given; hints; functions; called; receivers; open_; holders; known } in
  List.iter (fun (src, (fn : Anys.fn)) ->
      Hashtbl.add called fn.f.fname (src, fn);
      if fn.f.fname = "__init__" then Option.iter (fun c -> Hashtbl.add called c (src, fn)) fn.cls) functions;
  List.iter (fun (_, src) ->
      let rec stmt cls fns (s : A.stmt) =
        List.iter (fun e -> List.iter (calls search src fns) (every e)) (W.own_exprs s);
        match s.s with
        | A.FunctionDef f -> List.iter (stmt None ({ Anys.path = src.path; f; sloc = s.sloc; cls } :: fns)) f.body
        | A.ClassDef c -> List.iter (stmt (Some c.cname) fns) c.cbody
        | _ -> List.iter (List.iter (stmt cls fns)) (W.blocks s) in
      List.iter (stmt None []) src.tree.body) own;
  (* every expression of the program's own modules, and the names that they hold *)
  let all_exprs = lazy (
    let rec exprs (s : A.stmt) =
      List.concat_map every (W.own_exprs s) @ List.concat_map (List.concat_map exprs) (W.blocks s)
      @ (match s.s with
          | A.FunctionDef f -> List.concat_map every (f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults) @ List.concat_map exprs f.body
          | A.ClassDef c -> List.concat_map every (c.bases @ c.cdecorators) @ List.concat_map exprs c.cbody
          | _ -> []) in
    List.concat_map (fun (_, src) -> List.concat_map exprs src.tree.A.body) own) in
  let mentioned = lazy (
    let names = Hashtbl.create 64 in
    List.iter (fun (e : A.expr) -> match e.desc with
        | A.Name n | A.Attribute (_, n) | A.Constant (A.Str n) -> Hashtbl.replace names n ()
        | _ -> ()) (Lazy.force all_exprs);
    names) in
  let computed = lazy (List.exists by_name (Lazy.force all_exprs)) in
  (* whether nothing can call a function, as far as the program says: its name is nowhere *)
  let surely_uncalled (fn : Anys.fn) =
    fn.f.decorators = [] && not (Lazy.force computed) && not (Hashtbl.mem (Lazy.force mentioned) fn.f.fname)
    && not (String.starts_with ~prefix:"__" fn.f.fname) in
  List.iter (fun ((m : module_), src) ->
      List.iter (fun (n : Anys_report.name) ->
          let l = match n.owner with Some l -> Anys.at (A.written l) | None -> (0, 0) in
          let key = match n.kind with
            | Parameter | Local -> if n.owner = None then Anys.Global (src.path, n.name) else Anys.Local (src.path, l, n.name)
            | Result -> Anys.Result (src.path, l)
            | Field -> Anys.Field n.name
            | Global -> Anys.Global (src.path, n.name) in
          match Hashtbl.find_opt places key with
          | Some place when Types.mentions_any n.ty && not (Hashtbl.mem hints key) && not (n.owner <> None && uncalled search src.path l) && not (exit_parameter search key) ->
            let within = match function_at search src.path l with Some (_, fn) -> fn.f.fname | None -> "" in
            Hashtbl.replace open_ key { key; n; file = src.display; place; within }
          | _ -> ()) (Anys_report.names p m.mod_name)) own;
  Hashtbl.iter (fun k (g : given) -> match g.value.desc with
      | (A.Name n | A.Attribute (_, n)) when Hashtbl.mem called n -> Hashtbl.add holders n k
      | _ -> ()) given;
  let groups : (cause, found) Hashtbl.t = Hashtbl.create 16
  and order = ref [] in
  let all = Hashtbl.fold (fun _ f acc -> f :: acc) open_ [] in
  let by_place a b = compare (a.file, Anys.at a.place, a.key) (b.file, Anys.at b.place, b.key) in
  let all = List.sort by_place all in
  (* what was unknown while another was looked for may be known now *)
  let rec settle left =
    Hashtbl.filter_map_inplace (fun _ a -> if a = Unknown then None else Some a) known;
    let unknown = List.length (List.filter (fun f -> answer search f.key = Unknown) all) in
    if unknown > 0 && unknown < left then settle unknown in
  settle max_int;
  List.iter (fun f ->
      match answer search f.key with
      | Written -> ()
      | Unknown | Because _ as a ->
        let c = match a with
          | Because c -> c
          (* (an operator's method, a callback: what calls it is not in the trees) *)
          | _ when f.n.kind = Parameter -> Unseen f.within
          | _ -> Nothing (f.file, f.place) in
        if not (Hashtbl.mem groups c) then order := c :: !order;
        Hashtbl.add groups c f) all;
  let file = !Syntax.Diag.file in
  (* the functions that nothing calls: their types would be anyone's guess *)
  let kept = List.filter_map (fun ((src : source), (fn : Anys.fn)) ->
      if uncalled search src.path (Anys.at fn.sloc) && Anys.params fn <> [] && not (List.mem fn.f.fname [ "__exit__"; "__aexit__" ]) then
        Some (src.display, fn.sloc, (match fn.cls with Some c -> c ^ "." ^ fn.f.fname | None -> fn.f.fname), false)
      else None) functions in
  let ignored display loc = Syntax.Diag.ignores_at display Syntax.Diag.Untyped loc <> [] in
  let uncalled_ones = List.map (fun (display, loc, name, sure) ->
      let fn = Option.map snd (List.find_opt (fun ((src : source), (fn : Anys.fn)) -> src.display = display && fn.sloc = loc) functions) in
      (display, loc, name, sure || (match fn with Some fn -> surely_uncalled fn | None -> false), fn)) (left_out @ kept) in
  let uncalled_ones = List.filter (fun (d, l, _, sure, _) -> sure || not (List.exists (fun (d', l', _, sure, _) -> d = d' && l = l' && sure) uncalled_ones)) uncalled_ones in
  let uncalled_ones = List.sort_uniq (fun (d, l, n, s, _) (d', l', n', s', _) -> compare (d, l, n, s) (d', l', n', s')) uncalled_ones in
  List.iter (fun (display, loc, name, sure, fn) ->
      Syntax.Diag.file := display;
      Syntax.Diag.warn Syntax.Diag.Untyped loc ~hint:(if sure then "write its hints, or remove it" else "write its hints") "%s, so %s"
        (if sure then "nothing calls " ^ name else "the compiler does not see what calls " ^ name)
        (match fn with
         | Some fn when Anys.params fn = [] -> "its result has no type"
         | _ -> "its parameters have no type")) uncalled_ones;
  (* the names of such a function without a hint are reported with it, and so is what it alone gives other functions *)
  let of_uncalled k = match k with
    | Anys.Local (path, l, _) when Hashtbl.find_opt hints k <> Some true ->
      (match function_at search path l with
       | Some (src, fn) -> List.exists (fun (d, loc, _, _, _) -> d = src.display && loc = fn.sloc && not (ignored d loc)) uncalled_ones
       | None -> false)
    | _ -> false in
  let from_uncalled = function
    | Unseen n ->
      let fns = List.filter (fun ((_, fn) : source * Anys.fn) -> fn.f.fname = n || (fn.f.fname = "__init__" && fn.cls = Some n)) functions in
      fns <> [] && List.for_all (fun ((src : source), (fn : Anys.fn)) -> List.exists (fun (d, loc, _, _, _) -> d = src.display && loc = fn.sloc && not (ignored d loc)) uncalled_ones) fns
    | _ -> false in
  (* the causes whose report an ignore comment silences: "I know that this is an Any", so that what is done with it is
     unchecked-any's, as with a hint that says so *)
  let silenced : (cause, unit) Hashtbl.t = Hashtbl.create 4 in
  let cause_of : (Anys.key, cause) Hashtbl.t = Hashtbl.create 64 in
  List.iter (fun c ->
      let names = List.sort by_place (Hashtbl.find_all groups c) in
      List.iter (fun f -> Hashtbl.replace cause_of f.key c) names;
      (* the first of those that the cause itself opens, not of those that follow from them *)
      let direct f = match c, Hashtbl.find_opt Anys.causes f.key with
        | Error (file, l, msg), Some (Stopped (file', l', m)) -> file = file' && l = l' && short_error m = msg
        | Error _, _ -> false
        | Value (file, l, _, _), _ ->
          List.exists (fun g -> g.src.display = file && A.written g.value.loc = l) (Hashtbl.find_all given f.key)
        | Unbound k, _ -> k = f.key
        | _ -> true in
      let f = match List.find_opt direct names with Some f -> f | None -> List.hd names in
      let more = List.length names - 1 in
      (* (where nothing named is at the cause, the cause's own place) *)
      let display, place = match c with
        | (Error (file, l, _) | Value (file, l, _, _)) when l <> A.no_loc && not (List.exists direct names) -> (file, l)
        | _ -> (f.file, f.place) in
      if from_uncalled c then ()
      else begin
        if ignored display place then Hashtbl.replace silenced c ();
        Syntax.Diag.file := display;
        Syntax.Diag.warn Syntax.Diag.Untyped place
          ~hint:(hint f c)
          "%s %s%s: %s" (shown f)
          (if f.n.ty = TAny then "is an Any" else "holds Anys")
          (if more = 0 then "" else Printf.sprintf ", and %d more name%s with it" more (if more = 1 then "" else "s"))
          (why search { f with file = display } c)
      end) (List.rev !order);
  Syntax.Diag.file := file;
  (* the causes that take the most types, for `--report=types`: the line that is worth a look first *)
  let total = List.length all in
  let counted = List.map (fun c -> (List.length (Hashtbl.find_all groups c), c)) (List.rev !order) in
  let most = List.stable_sort (fun (a, _) (b, _) -> compare b a) (List.filter (fun (n, _) -> n >= 2) counted) in
  worst := List.filteri (fun i _ -> i < 3) most |> List.mapi (fun i (n, c) ->
      let names = List.sort by_place (Hashtbl.find_all groups c) in
      let f = List.hd names in
      let named f = let t = shown f in if String.starts_with ~prefix:"the " t then String.sub t 4 (String.length t - 4) else t in
      let some = String.concat ", " (List.map named (List.filteri (fun i _ -> i < 3) names)) ^ (if n > 3 then ", ..." else "") in
      let display, line, text = match c with
        | Error (file, l, msg) when l <> A.no_loc -> (file, l.line, msg)
        | Value (file, l, text, items) -> (file, l.line, if items then Printf.sprintf "the items of `%s` have no one type known when compiling" (short text)
                                                         else Printf.sprintf "what `%s` gives has no type known when compiling" (short text))
        | Every w -> (match String.split_on_char ':' w with
            | file :: line :: _ :: msg when int_of_string_opt line <> None -> (file, int_of_string line, String.trim (String.concat ":" msg))
            | _ -> (f.file, f.place.line, w))
        | c -> (f.file, f.place.line, why search f c) in
      Printf.sprintf "%s %d of the %d Anys%s: %s:%d: %s (%s)" (if i = 0 then "most types are lost here," else "then here,") n total
        (match c with Every _ -> ", every name without a hint" | _ -> "") display line text some);
  let contains (a : A.loc) (b : A.loc) = (a.line, a.col) <= (b.line, b.col) && (b.end_line, b.end_col) <= (a.end_line, a.end_col) in
  (* whether the value of the expression at a place comes from one of the names reported, or is what such a report names *)
  fun display (l : A.loc) ->
    Syntax.Diag.mode_in display Syntax.Diag.Untyped <> Off
    && match List.find_opt (fun src -> src.display = display) (List.map snd own) with
    | None -> false
    | Some src ->
      match Anys.find src.path None [] src.tree.body l with
      | None -> false
      | Some (s, fns) ->
        let own_exprs = W.own_exprs s in
        let all = List.concat_map every own_exprs in
        let here = List.find_opt (fun (e : A.expr) -> contains e.loc l) own_exprs in
        (* a comprehension's variable: from what it goes over *)
        let over = List.concat_map (fun (e : A.expr) -> match e.desc with
            | A.ListComp (_, gs) | A.SetComp (_, gs) | A.GeneratorExp (_, gs) | A.DictComp (_, _, gs) ->
              List.concat_map (fun (g : A.comprehension) -> List.map (fun n -> (n, g.iter)) (W.target_names g.target)) gs
            (* a lambda's parameters: from what it is given with (sorted(xs, key=lambda x: ...)) *)
            | A.Call (_, args, kws) ->
              List.concat_map (fun (a : A.expr) -> match a.desc with
                  | A.Lambda (ps, _) -> List.map (fun (x : A.arg) -> (x.name, e)) (ps.posonlyargs @ ps.args)
                  | _ -> []) (args @ List.map (fun (k : A.keyword) -> k.value) kws)
            | _ -> []) all in
        let is_reported k =
          of_uncalled k
          || is_open search k && (match Hashtbl.find_opt cause_of k with Some c -> not (Hashtbl.mem silenced c) | None -> answer search k <> Written) in
        let rec from depth (e : A.expr) =
          depth < 20 && match e.desc with
          | A.Name n when List.mem_assoc n over -> from (depth + 1) (List.assoc n over)
          | A.Name n -> is_reported (name_key src.path fns n) || decorated depth n
          | A.Attribute (o, x) -> is_reported (Anys.attribute src.path fns o x) || from (depth + 1) o
          | A.Subscript (o, _) -> from (depth + 1) o
          | A.Call ({ desc = (A.Name n | A.Attribute (_, n)) as f; _ }, args, _) ->
            List.exists (fun (_, fn) -> List.exists is_reported (Anys.result fn)) (Hashtbl.find_all called n)
            || decorated depth n
            || (match f with A.Attribute (o, _) -> from (depth + 1) o | _ -> not (Hashtbl.mem called n) && List.exists (from (depth + 1)) args)
          | A.Constant _ | A.Lambda _ | A.Compare _ -> false
          | _ -> List.exists (from (depth + 1)) (W.children e)
        (* a function that is what its decorator gives *)
        and decorated depth n =
          List.exists (fun ((_, fn) : source * Anys.fn) -> List.exists (from (depth + 1)) fn.f.decorators
                                                           || List.exists (fun (d : A.expr) -> match d.desc with
                                                               | A.Name n | A.Attribute (_, n) -> List.exists (fun (_, fn) -> List.exists is_reported (Anys.result fn)) (Hashtbl.find_all called n)
                                                               | _ -> false) fn.f.decorators) (Hashtbl.find_all called n) in
        (* inside the expression that a report is about *)
        Hashtbl.fold (fun c _ found -> found || match c with
            | (Value (file, at, _, _) | Error (file, at, _)) when file = display && not (Hashtbl.mem silenced c) ->
              contains at l || (match c, here with Error _, Some e -> contains e.loc at | _ -> false)
            | _ -> false) groups false
        (* what a loop goes over, where its variable is reported *)
        || (match s.s with
            | A.For (t, it, _, _) -> it.loc = l && List.exists (fun n -> is_reported (name_key src.path fns n)) (W.target_names t)
            | _ -> false)
        || match List.find_opt (fun (e : A.expr) -> e.loc = l) all with
        | Some e -> from 0 e
        | None -> false

(* What it gives says of a place whether the Any there was reported *)
let warn ~left_out p = if !asked || Syntax.Diag.anywhere Syntax.Diag.Untyped then add_warnings ~left_out p else fun _ _ -> false
