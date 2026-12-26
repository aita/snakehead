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
  (* (a function as the inference names its type) *)
  let msg = String.concat "" (match String.split_on_char '?' msg with
      | [] -> []
      | first :: rest -> first :: List.map (fun s -> if String.starts_with ~prefix:"fn:" s then String.sub s 3 (String.length s - 3) else "?" ^ s) rest) in
  List.fold_left (fun msg advice ->
      let n = String.length advice in
      let rec at i = if i + n > String.length msg then msg else if String.sub msg i n = advice then String.sub msg 0 i else at (i + 1) in
      at 0) msg [ "; add a hint"; "; add hints"; ": add a hint" ]

(* [left_out]: the functions of dynamic modules that nothing calls and that are not compiled: file, place, name *)
let add_warnings ~left_out (p : program) =
  let own = sources p in
  let given, places, hints, functions = read_trees (List.map snd own) in
  (* the functions by the names that calls have for them: a class's __init__ by the class's *)
  let called : (string, source * Anys.fn) Hashtbl.t = Hashtbl.create 32 in
  List.iter (fun (src, (fn : Anys.fn)) ->
      Hashtbl.add called fn.f.fname (src, fn);
      if fn.f.fname = "__init__" then Option.iter (fun c -> Hashtbl.add called c (src, fn)) fn.cls) functions;
  (* the arguments that calls give the parameters, and the receivers of the calls of each name *)
  let receivers : (string, given) Hashtbl.t = Hashtbl.create 32 in
  let calls src fns (e : A.expr) =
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
    | _ -> () in
  List.iter (fun (_, src) ->
      let rec stmt cls fns (s : A.stmt) =
        List.iter (fun e -> List.iter (calls src fns) (every e)) (W.own_exprs s);
        match s.s with
        | A.FunctionDef f -> List.iter (stmt None ({ Anys.path = src.path; f; sloc = s.sloc; cls } :: fns)) f.body
        | A.ClassDef c -> List.iter (stmt (Some c.cname) fns) c.cbody
        | _ -> List.iter (List.iter (stmt cls fns)) (W.blocks s) in
      List.iter (stmt None []) src.tree.body) own;
  let function_at path l = List.find_opt (fun ((_, fn) : source * Anys.fn) -> fn.path = path && Anys.at fn.sloc = l) functions in
  let mem r = Hashtbl.mem Anys.reached r in
  (* a function that nothing calls, not even an operation on an Any: one report for it *)
  let uncalled path l = match function_at path l with
    | None -> false
    | Some (_, fn) ->
      let k = match Anys.params fn @ Anys.result fn with k :: _ -> Hashtbl.find_opt Anys.causes k | [] -> None in
      let n = match fn.f.fname, fn.cls with "__init__", Some c -> c | n, _ -> n in
      (match k with Some Anys.No_call_seen -> true | Some (Anys.Stopped (_, _, m)) -> m = "is never called" | _ -> false)
      && not (mem (Called n) || mem (Read n) || mem (Value n) || mem Everything) in
  let open_ : (Anys.key, found) Hashtbl.t = Hashtbl.create 64 in
  List.iter (fun ((m : module_), src) ->
      List.iter (fun (n : Anys_report.name) ->
          let l = match n.owner with Some l -> Anys.at (A.written l) | None -> (0, 0) in
          let key = match n.kind with
            | Parameter | Local -> if n.owner = None then Anys.Global (src.path, n.name) else Anys.Local (src.path, l, n.name)
            | Result -> Anys.Result (src.path, l)
            | Field -> Anys.Field n.name
            | Global -> Anys.Global (src.path, n.name) in
          match Hashtbl.find_opt places key with
          | Some place when Types.mentions_any n.ty && not (Hashtbl.mem hints key) && not (n.owner <> None && uncalled src.path l) ->
            let within = match function_at src.path l with Some (_, fn) -> fn.f.fname | None -> "" in
            Hashtbl.replace open_ key { key; n; file = src.display; place; within }
          | _ -> ()) (Anys_report.names p m.mod_name)) own;
  (* what a value reads, the outermost first; not what a comprehension or a lambda in it binds *)
  let reads (g : given) =
    List.concat_map (fun (e : A.expr) -> match e.desc with
        | A.Name n -> [ name_key g.src.path g.fns n ]
        | A.Attribute (o, x) -> [ Anys.attribute g.src.path g.fns o x ]
        | A.Call ({ desc = (A.Name n | A.Attribute (_, n)); _ }, _, _) -> List.concat_map (fun (_, fn) -> Anys.result fn) (Hashtbl.find_all called n)
        | _ -> []) (every g.value) in
  let is_open k = Hashtbl.mem open_ k || Hashtbl.find_opt hints k = Some true in
  (* the names given a function as it is, whose calls the compiler does not see *)
  let holders : (string, Anys.key) Hashtbl.t = Hashtbl.create 16 in
  Hashtbl.iter (fun k (g : given) -> match g.value.desc with
      | (A.Name n | A.Attribute (_, n)) when Hashtbl.mem called n -> Hashtbl.add holders n k
      | _ -> ()) given;
  let known : (Anys.key, answer) Hashtbl.t = Hashtbl.create 64 in
  let rec answer k =
    match Hashtbl.find_opt known k with
    | Some a -> a
    | None ->
      Hashtbl.replace known k Unknown;   (* (while it is looked for: names that take each other's values) *)
      let a = if Hashtbl.find_opt hints k = Some true then Written else found_for k in
      Hashtbl.replace known k a; a
  and first ks = List.fold_left (fun acc k -> match acc with
      | Because _ -> acc
      | _ -> match answer k with Unknown -> acc | a -> a) Unknown ks
  and of_values gs = first (List.concat_map (fun g -> List.filter is_open (reads g)) gs)
  and unseen fn_name =
    match of_values (Hashtbl.find_all receivers fn_name) with
    | Because _ | Written as a -> a
    | Unknown ->
      match first (List.filter is_open (List.sort compare (Hashtbl.find_all holders fn_name))) with
      | Unknown -> Because (Unseen fn_name)
      | a -> a
  (* the names that take a name's value as it is *)
  and of_copies gs =
    of_values (List.filter (fun (g : given) -> match g.value.desc with A.Name _ | A.Attribute _ -> true | _ -> false) gs)
  and of_error file l msg =
    let nothing = Because (Error (file, l, short_error msg)) in
    if not (W.mentions_word "Any" msg) then nothing else
      match List.find_opt (fun src -> src.display = file) (List.map snd own) with
      | None -> nothing
      | Some src -> match Anys.find src.path None [] src.tree.body l with
        | None | Some ({ s = A.FunctionDef _ | A.ClassDef _; _ }, _) -> nothing
        | Some (s, fns) ->
          let value e = { src; fns; value = e; at = s.sloc } in
          (match of_values (List.map value (W.own_exprs s)) with Unknown -> nothing | a -> a)
  and found_for k =
    let gs = List.sort (fun a b -> compare (Anys.at a.at) (Anys.at b.at)) (Hashtbl.find_all given k) in
    let function_name () = match k with
      | Anys.Local (path, l, _) | Result (path, l) -> (match function_at path l with
          | Some (_, { f = { fname = "__init__"; _ }; cls = Some c; _ }) -> c
          | Some (_, fn) -> fn.f.fname
          | None -> "")
      | _ -> "" in
    match Hashtbl.find_opt Anys.causes k with
    | Some (Follows k') -> (match answer k' with Unknown -> of_operation k gs | a -> a)
    | Some (Stopped (_, _, "is never called") | No_call_seen) -> unseen (function_name ())
    | Some (Stopped (file, l, msg)) -> (match of_copies gs with Unknown -> of_error file l msg | a -> a)
    | Some Unbound -> Because (Unbound k)
    | Some (By (Set n)) -> Because (Set_by_name n)
    | Some (By (Read n | Called n | Result_of n)) -> unseen n
    | Some (By (Value n)) -> Because (Unseen n)
    | Some (By Everything) | None when !Anys.whole_for <> "" -> (match of_values gs with Written -> Written | _ -> Because (Every !Anys.whole_for))
    | Some (By Everything) | None -> of_operation k gs
  and of_operation k gs =
    match of_values gs with
    | Because _ | Written as a -> a
    | Unknown ->
      (* the value that is most likely the Any: no constant *)
      let plain (g : given) = match g.value.desc with A.Constant _ -> false | _ -> true in
      let items (g : given) = match g.value.desc with
        | A.List _ | A.Tuple _ | A.Set _ | A.Dict _ | A.ListComp _ | A.SetComp _ | A.DictComp _ -> true
        | _ -> false in
      (match List.filter plain gs @ gs with
       | g :: _ -> Because (Value (g.src.display, A.written g.value.loc, g.src.text g.value.loc, items g))
       | [] -> Unknown) in
  let groups : (cause, found) Hashtbl.t = Hashtbl.create 16 and order = ref [] in
  let all = Hashtbl.fold (fun _ f acc -> f :: acc) open_ [] in
  let by_place a b = compare (a.file, Anys.at a.place, a.key) (b.file, Anys.at b.place, b.key) in
  let all = List.sort by_place all in
  (* what was unknown while another was looked for may be known now *)
  let rec settle left =
    Hashtbl.filter_map_inplace (fun _ a -> if a = Unknown then None else Some a) known;
    let unknown = List.length (List.filter (fun f -> answer f.key = Unknown) all) in
    if unknown > 0 && unknown < left then settle unknown in
  settle max_int;
  List.iter (fun f ->
      match answer f.key with
      | Written -> ()
      | Unknown | Because _ as a ->
        let c = match a with
          | Because c -> c
          (* (an operator's method, a callback: what calls it is not in the trees) *)
          | _ when f.n.kind = Parameter -> Unseen f.within
          | _ -> Nothing (f.file, f.place) in
        if not (Hashtbl.mem groups c) then order := c :: !order;
        Hashtbl.add groups c f) all;
  let short s =
    let s = String.concat " " (List.filter (( <> ) "") (String.split_on_char ' ' (String.map (fun c -> if c = '\n' then ' ' else c) s))) in
    if String.length s <= 60 then s else begin
      let n = ref 57 in
      while !n > 0 && Char.code s.[!n] land 0xC0 = 0x80 do decr n done;   (* (not inside a character) *)
      String.sub s 0 !n ^ "..."
    end in
  let shown f = match f.n.kind with
    | Parameter -> Printf.sprintf "the parameter %s of %s" f.n.name f.within
    | Result -> Printf.sprintf "the result of %s" f.n.name
    | Local when f.within <> "" -> Printf.sprintf "%s in %s" f.n.name f.within
    | Local | Global -> f.n.name
    | Field -> Printf.sprintf "the field %s of %s" f.n.name f.n.of_class in
  let at file (l : A.loc) f = if file = f.file then Printf.sprintf "on line %d" l.line else Printf.sprintf "at %s:%d" file l.line in
  let why f = function
    | Error (file, l, msg) -> Printf.sprintf "%s, %s" (if l = A.no_loc then "in the program" else at file l f) msg
    | Value (file, l, text, false) -> Printf.sprintf "%s, what `%s` gives has no type known when compiling" (at file l f) (short text)
    | Value (file, l, text, true) -> Printf.sprintf "%s, the items of `%s` have no one type known when compiling" (at file l f) (short text)
    | Unseen n -> Printf.sprintf "%s is called where the compiler does not see what it is given" n
    | Nothing _ -> "nothing that it is given says its type"
    | Unbound k ->
      Printf.sprintf "%s may be unbound where it is read (an except clause's name, or one that a function reads)"
        (match k with _ when k = f.key -> "it" | Local (_, _, n) | Global (_, n) | Field n -> n | _ -> "a name")
    | Set_by_name n -> Printf.sprintf "a value whose class is not known when compiling has its attribute %s set, which may be this one" n
    | Every why -> (
      (* (Anys.close says that a name is computed, not where) *)
      let computed (src : source) = List.find_map (fun (e : A.expr) -> match e.desc with
          | A.Call ({ desc = A.Name ("getattr" | "setattr"); _ }, _ :: x :: _, _) when (match x.desc with A.Constant _ -> false | _ -> true) -> Some (src, e.loc)
          | _ -> None) in
      let rec exprs (s : A.stmt) =
        List.concat_map every (W.own_exprs s) @ List.concat_map (List.concat_map exprs) (W.blocks s)
        @ (match s.s with A.FunctionDef { body; _ } | A.ClassDef { cbody = body; _ } -> List.concat_map exprs body | _ -> []) in
      match if String.starts_with ~prefix:"getattr()" why then List.find_map (fun (_, src) -> computed src (List.concat_map exprs src.tree.body)) own else None with
      | Some (src, l) -> Printf.sprintf "%s, `%s` may be of any attribute, so every name without a hint is an Any" (at src.display l f) (short (src.text l))
      | None -> Printf.sprintf "every name without a hint is an Any, for: %s" (short_error why)) in
  let hint f = function
    | Unbound (Local (_, _, n) | Global (_, n)) ->
      Printf.sprintf "use the name %s for one thing: another in the except clause, or a value given to it on every path" n
    | _ ->
      let written = match f.n.kind with
        | Result -> "-> T" | Field -> Printf.sprintf "self.%s: T" f.n.name
        | _ -> f.n.name ^ ": T" in
      Printf.sprintf "write its type, `%s`, or Any for T where any value is meant" written in
  let file = !Syntax.Diag.file in
  List.iter (fun c ->
      let names = List.sort by_place (Hashtbl.find_all groups c) in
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
      Syntax.Diag.file := f.file;
      Syntax.Diag.warn Syntax.Diag.Untyped f.place
        ~hint:(hint f c)
        "%s %s%s: %s" (shown f)
        (if f.n.ty = TAny then "is an Any" else "holds Anys")
        (if more = 0 then "" else Printf.sprintf ", and %d more name%s with it" more (if more = 1 then "" else "s"))
        (why f c)) (List.rev !order);
  (* the functions that nothing calls: their types would be anyone's guess *)
  let kept = List.filter_map (fun ((src : source), (fn : Anys.fn)) ->
      if uncalled src.path (Anys.at fn.sloc) && Anys.params fn <> [] then
        Some (src.display, fn.sloc, match fn.cls with Some c -> c ^ "." ^ fn.f.fname | None -> fn.f.fname)
      else None) functions in
  List.iter (fun (display, loc, name) ->
      Syntax.Diag.file := display;
      Syntax.Diag.warn Syntax.Diag.Untyped loc ~hint:"write its hints, or remove it" "nothing calls %s, so %s" name
        (match List.find_opt (fun ((src : source), (fn : Anys.fn)) -> src.display = display && fn.sloc = loc) functions with
         | Some (_, fn) when Anys.params fn = [] -> "its result has no type"
         | _ -> "its parameters have no type"))
    (List.sort_uniq compare (left_out @ kept));
  Syntax.Diag.file := file;
  (* whether the value of the expression at a place comes from one of the names reported, or is what such a report names *)
  fun display (l : A.loc) ->
    Syntax.Diag.mode_in display Syntax.Diag.Untyped <> Off && begin
    Hashtbl.fold (fun c _ found -> found || match c with Value (file, at, _, _) -> file = display && at = l | _ -> false) groups false
    || match List.find_opt (fun src -> src.display = display) (List.map snd own) with
    | None -> false
    | Some src ->
      match Anys.find src.path None [] src.tree.body l with
      | None -> false
      | Some (s, fns) ->
        let all = List.concat_map every (W.own_exprs s) in
        (* a comprehension's variable: from what it goes over *)
        let over = List.concat_map (fun (e : A.expr) -> match e.desc with
            | A.ListComp (_, gs) | A.SetComp (_, gs) | A.GeneratorExp (_, gs) | A.DictComp (_, _, gs) ->
              List.concat_map (fun (g : A.comprehension) -> List.map (fun n -> (n, g.iter)) (W.target_names g.target)) gs
            | _ -> []) all in
        let is_reported k = is_open k && (match answer k with Written -> false | _ -> true) in
        let rec from depth (e : A.expr) =
          depth < 20 && match e.desc with
          | A.Name n when List.mem_assoc n over -> from (depth + 1) (List.assoc n over)
          | A.Name n -> is_reported (name_key src.path fns n)
          | A.Attribute (o, x) -> is_reported (Anys.attribute src.path fns o x) || from (depth + 1) o
          | A.Subscript (o, _) -> from (depth + 1) o
          | A.Call ({ desc = (A.Name n | A.Attribute (_, n)) as f; _ }, args, _) ->
            List.exists (fun (_, fn) -> List.exists is_reported (Anys.result fn)) (Hashtbl.find_all called n)
            || (match f with A.Attribute (o, _) -> from (depth + 1) o | _ -> not (Hashtbl.mem called n) && List.exists (from (depth + 1)) args)
          | A.Constant _ | A.Lambda _ | A.Compare _ -> false
          | _ -> List.exists (from (depth + 1)) (W.children e) in
        match List.find_opt (fun (e : A.expr) -> e.loc = l) all with
        | Some e -> from 0 e
        | None -> false
    end

(* What it gives says of a place whether the Any there was reported *)
let warn ~left_out p = if Syntax.Diag.anywhere Syntax.Diag.Untyped then add_warnings ~left_out p else fun _ _ -> false
