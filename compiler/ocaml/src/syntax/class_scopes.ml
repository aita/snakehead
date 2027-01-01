(* SPDX-License-Identifier: MIT *)
(* A class defined in a function of dynamic code, of which each run of its statement would make another class: one whose methods read
   the function's variables, whose body computes a value, whose attributes something stores, which a function decorates; and one whose
   statement is in a block, or whose name is a variable of the function too. Local_classes makes a class of the module of what is the
   same in each run. The rest stays where the statement was:

       def f(n):                             $env = None; $ran = False
           with a:                           def f(n):
               @d                                global $env, $ran
               class C(B):                       class C$1(B):               (Local_classes takes it out)
                   xs = []             -->           xs = None
                   def m(self):                      def m(self):
                       return n                          return $env
           return C()                            with a:
                                                     $ran = once($ran, "C", ...)
                                                     $env = n
                                                     C$1.xs = []
                                                     C$1.$hook()              (Local_classes.hook)
                                                     C = d(C$1)
                                                 return C()

   A variable that has another value after the class statement is first put in an object that all share (Cells), which is what the
   class then has. CPython makes a class of its own in each run, with a variable of its own; here there is one, so a second run of
   such a statement is an error when it happens (stdlib/_dyn_cell.py, once()), but where the values are the same ones: never the first
   one's class with the second one's values. A class that is the same in each run has no such mark.

   Run on each module of dynamic code after Redefined, before Cells and Local_classes. *)

module A = Ast
module W = Ast_walk

exception Stays

let mk = A.mk
let is_dunder n = String.length n > 4 && String.starts_with ~prefix:"__" n && String.ends_with ~suffix:"__" n

(* -- a class's body ------------------------------------------------------------------ *)

(* dataclasses' field, for a computed default value: whether the module may have the name, and has to; and how many there are *)
let field_free = ref false
let needs_field = ref false
let checks_field = ref false
let defaults = ref 0

(* What a class's body has, as the class of the module, and the statements that give the rest when the class statement runs, each
   over the attributes of [self], the class. Stays: the body is Local_classes's as it is, which says what it does not take. *)
let rec split ~self (c : A.classdef) : A.classdef * A.stmt list =
  let kind = Nested.kind c in
  let count = Hashtbl.create 8 in
  let add n = Hashtbl.replace count n (1 + Option.value (Hashtbl.find_opt count n) ~default:0) in
  List.iter (fun (b : A.stmt) -> match b.s with
      | A.ClassDef k -> add k.cname
      | A.AnnAssign (_, _, None, _) -> ()
      | _ -> Hashtbl.iter (fun n () -> add n) (W.assigned_names [ b ])) c.cbody;
  let once n = Hashtbl.find_opt count n = Some 1 in
  let same = ref [] and seen = ref [] and moved = ref [] in
  (* (what leaves the body has its private names as the body had them: Mangle) *)
  let mangle = Mangle.mangle (Mangle.class_name c.cname) in
  let attr n loc = mk (A.Attribute (self, mangle n)) loc in
  let placed names e = Mangle.expr mangle (W.replace_names (fun n l -> if List.mem n names then Some (attr n l) else None) e) in
  let place (b : A.stmt) n = { b with A.s = A.Assign ([ mk (A.Name n) b.sloc ], mk (A.Constant A.None_) b.sloc) } in
  let methods = List.filter_map (fun (b : A.stmt) -> match b.s with A.FunctionDef m -> Some m.fname | _ -> None) c.cbody in
  let method_value v =
    let rec go (e : A.expr) = match e.desc with
      | A.Name n -> List.mem n methods
      | A.Call ({ desc = A.Name _; _ }, xs, kws) -> List.exists go xs || List.exists (fun (k : A.keyword) -> go k.value) kws
      | _ -> List.exists go (W.children e) in
    go v in
  let value (b : A.stmt) (t : A.expr) n v =
    if Local_classes.static ~kind ~names:!same v && once n then begin
      same := n :: !same;
      seen := n :: !seen;
      [ b ]
    end
    else begin
      if kind <> None || is_dunder n then raise Stays;
      let first = not (List.mem n !seen) in
      (* (a function of the class as a value, which the class would have to make a method of again) *)
      if method_value v then raise Stays;
      (* (CPython looks for a name that the body binds further down among the module's, not the function's) *)
      if first && List.mem n (Local_classes.reads v) then raise Stays;
      moved := { b with s = A.Assign ([ attr n t.loc ], placed !seen v) } :: !moved;
      seen := n :: !seen;
      if first then [ place b n ] else []
    end in
  (* a variable of the function for the value [v], which the class then reads: given before what the class reads is known, but where the
     value needs the class's own *)
  let variable v =
    incr defaults;
    let own = List.exists (fun n -> List.mem n !seen) (Local_classes.reads v) in
    let var loc = mk (A.Name (Printf.sprintf (if own then "_snk_default_%d" else "_snk_early_%d") !defaults)) loc in
    moved := { A.sloc = v.loc; s = A.Assign ([ var v.loc ], placed !seen v) } :: !moved;
    var in
  let default_values (b : A.stmt) (m : A.funcdef) =
    let filled = ref [] in
    let one (a : A.arg) (v : A.expr) =
      if Local_classes.static ~kind ~names:!same v then None
      else begin
        if method_value v then raise Stays;
        let var = variable v in
        let name = mk (A.Name a.name) v.loc in
        filled := { A.sloc = v.loc; s = A.If (mk (A.Compare (name, [ A.Is ], [ mk (A.Name Local_classes.omitted) v.loc ])) v.loc,
                                              [ { A.sloc = { v.loc with col = v.loc.end_col; line = v.loc.end_line }; s = A.Assign ([ name ], var v.loc) } ], []) } :: !filled;
        Some (mk (A.Name Local_classes.omitted) v.loc)
      end in
    let a = m.fargs in
    let bare = Hashtbl.create 4 in
    let given (x : A.arg) v = match one x v with Some v -> Hashtbl.replace bare x.name (); v | None -> v in
    let positional = a.posonlyargs @ a.args in
    let skip = List.length positional - List.length a.defaults in
    let defaults = List.mapi (fun i v -> given (List.nth positional (skip + i)) v) a.defaults in
    let kw_defaults = List.map2 (fun x v -> Option.map (given x) v) a.kwonlyargs a.kw_defaults in
    if !filled = [] then b
    else begin
      let arg (x : A.arg) = if Hashtbl.mem bare x.name then { x with annotation = None } else x in
      let doc, rest = match m.body with
        | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as d) :: rest -> ([ d ], rest)
        | b -> ([], b) in
      { b with s = A.FunctionDef { m with fargs = { a with defaults; kw_defaults; posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; kwonlyargs = List.map arg a.kwonlyargs };
                                          body = doc @ List.rev !filled @ rest } }
    end in
  (* (dataclasses looks at the values when the body has run) *)
  let checks = ref [] in
  let factory n v =
    needs_field := true;
    checks_field := true;
    let var = variable v in
    let at = match c.cdecorators with d :: _ -> (d : A.expr).loc | [] -> v.loc in
    checks := { A.sloc = at; s = A.Expr (mk (A.Call (mk (A.Name "_snk_field_value") at, [ mk (A.Constant (A.Str n)) at; var at ], [])) at) } :: !checks;
    let made = mk (A.Lambda ({ posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] }, var v.loc)) v.loc in
    { A.arg = Some "default_factory"; value = made; kloc = v.loc } in
  let cbody = List.concat_map (fun (b : A.stmt) -> match b.s with
      | A.Pass | A.Expr { desc = A.Constant _; _ } | A.AnnAssign (_, _, None, _) -> [ b ]
      | A.FunctionDef m ->
        let b = default_values b m in
        if once m.fname then same := m.fname :: !same;
        seen := m.fname :: !seen;
        [ b ]
      (* (another name of a method: Dynamic.special_def) *)
      | A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Name m; _ }) when is_dunder n && once n && List.mem m !same && List.mem m methods -> [ b ]
      | A.ClassDef k ->
        let k', later = split ~self:(mk (A.Attribute (self, k.cname)) b.sloc) k in
        moved := List.rev_append later !moved;
        seen := k.cname :: !seen;
        [ { b with s = A.ClassDef k' } ]
      | A.Assign ([ ({ desc = A.Name n; _ } as t) ], v) -> value b t n v
      | A.AnnAssign (({ desc = A.Name n; _ } as t), _, Some v, _) when c.cdecorators = [] || Local_classes.static ~kind ~names:!same v ->
        value b t n v
      (* (a dataclass's field: each object has the one value, as Dynamic.defaults gives a module's) *)
      | A.AnnAssign (({ desc = A.Name n; _ } as t), ann, Some v, simple)
        when kind = None && !field_free && (match v.desc with A.List _ | A.Dict _ | A.Set _ | A.Call ({ desc = A.Name "field" | A.Attribute (_, "field"); _ }, _, _) -> false | _ -> true)
             && not (method_value v) && (match ann.desc with A.Subscript ({ desc = A.Name "ClassVar" | A.Attribute (_, "ClassVar"); _ }, _) | A.Name "ClassVar" -> false | _ -> true) ->
        [ { b with s = A.AnnAssign (t, ann, Some (mk (A.Call (mk (A.Name "field") v.loc, [], [ factory n v ])) v.loc), simple) } ]
      | A.AnnAssign (({ desc = A.Name n; _ } as t), ann, Some ({ desc = A.Call (({ desc = A.Name "field" | A.Attribute (_, "field"); _ } as g), [], kws); _ } as v), simple)
        when kind = None && !field_free && List.for_all (fun (k : A.keyword) -> k.arg = Some "default_factory" || (k.arg = Some "default" && not (method_value k.value)) || Local_classes.constant k.value) kws ->
        [ { b with s = A.AnnAssign (t, ann, Some { v with desc = A.Call (g, [], List.map (fun (k : A.keyword) ->
              if k.arg = Some "default" && not (Local_classes.constant k.value) then factory n k.value else k) kws) }, simple) } ]
      | A.For _ | A.While _ | A.If _ | A.With _ | A.Try _ | A.AugAssign _ | A.Assign _ | A.Expr _ | A.Assert _ when kind = None ->
        let rec takes (x : A.stmt) = match x.s with
          | A.FunctionDef _ | A.ClassDef _ | A.Import _ | A.ImportFrom _ | A.Delete _ | A.Match _ | A.AnnAssign _ | A.Global _ | A.Nonlocal _ -> false
          | _ -> List.for_all (List.for_all takes) (W.blocks x) in
        if not (takes b) || Hashtbl.length (W.handler_names [ b ]) > 0 then raise Stays;
        let names = List.sort compare (Hashtbl.fold (fun n () l -> n :: l) (W.assigned_names [ b ]) []) in
        List.iter (fun n -> if is_dunder n || List.mem n !same || not (Several_bases.always n c.cbody) then raise Stays) names;
        let fresh = List.filter (fun n -> not (List.mem n !seen)) names in
        moved := W.map_own_exprs (placed (names @ !seen)) b :: !moved;
        seen := fresh @ !seen;
        List.mapi (fun i n -> place { b with sloc = { b.sloc with col = b.sloc.col + i; end_line = b.sloc.line; end_col = b.sloc.col + i } } n) fresh
      | _ -> raise Stays) c.cbody in
  (* (the class's own name is bound when its statement ends) *)
  let own = Hashtbl.mem count c.cname in
  if not own && List.exists (fun m -> List.exists (W.exists_expr (fun (e : A.expr) -> e.desc = A.Name c.cname && e.loc <> (match self.desc with A.Name _ -> self.loc | _ -> A.no_loc))) (W.stmt_exprs m)) !moved then raise Stays;
  (* (a method, or a value that is no other in each run, given another value further down) *)
  List.iter (fun (b : A.stmt) -> match b.s with
      | A.FunctionDef m when not (once m.fname) && !moved <> [] && List.exists (fun (t : A.stmt) -> match t.s with
          | A.Assign ([ { desc = A.Attribute (o, n); _ } ], _) -> o == self && n = m.fname | _ -> false) !moved -> raise Stays
      | _ -> ()) c.cbody;
  ({ c with cbody }, List.rev (!checks @ !moved))

(* -- the names of the scopes around -------------------------------------------------- *)

(* The names that the class reads when its methods run, or what its body keeps does *)
let method_reads (c : A.classdef) = Local_classes.free { A.sloc = A.no_loc; s = A.ClassDef { c with keywords = []; cdecorators = []; bases = [] } }

let own_classes (body : A.stmt list) =
  let rec stmt ~top (s : A.stmt) = match s.s with
    | A.ClassDef c -> [ (s, c, top) ]
    | A.FunctionDef _ -> []
    | _ -> List.concat_map (List.concat_map (stmt ~top:false)) (W.blocks s) in
  List.concat_map (stmt ~top:true) body

(* Whether a class of the statement reads [x] of the function that the statement is in *)
let rec in_class x (s : A.stmt) = match s.s with
  | A.ClassDef c -> List.mem x (method_reads c)
  | A.FunctionDef g -> not (Cells.binds_own g x) && List.exists (in_class x) g.body
  | _ -> List.exists (List.exists (in_class x)) (W.blocks s)

let renames names = List.map (fun (n, full) -> (n, fun loc -> mk (A.Name full) loc)) names

(* The class with the names [names] read as others; a hint that has one says nothing *)
let rec with_names (names : (string * (A.loc -> A.expr)) list) (s : A.stmt) : A.stmt =
  let look names n loc = Option.map (fun put -> put loc) (List.assoc_opt n names) in
  let expr names e = if names = [] then e else W.replace_names (look names) e in
  let any loc = mk (A.Name Decorate.any_name) loc in
  let hint names (h : A.expr) = if List.exists (fun n -> List.mem_assoc n names) (Local_classes.reads h) then any h.loc else h in
  let without bound = List.filter (fun (n, _) -> not (bound n)) names in
  match s.s with
  | A.FunctionDef g ->
    let arg (a : A.arg) = { a with annotation = Option.map (hint names) a.annotation } in
    let a = g.fargs in
    let fargs = { A.posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg; kwonlyargs = List.map arg a.kwonlyargs;
                  kwarg = Option.map arg a.kwarg; defaults = List.map (expr names) a.defaults; kw_defaults = List.map (Option.map (expr names)) a.kw_defaults } in
    let inner = without (Cells.binds_own g) in
    { s with s = A.FunctionDef { g with decorators = List.map (expr names) g.decorators; fargs; returns = Option.map (hint names) g.returns;
                                        body = List.map (with_names inner) g.body } }
  | A.ClassDef c ->
    let bound = W.assigned_names c.cbody in
    let own = without (Hashtbl.mem bound) in
    let cbody = List.map (fun (b : A.stmt) -> match b.s with
        | A.FunctionDef g ->
          (* (its default values and decorators are the class body's; its body is not) *)
          (match (with_names names b).s, (with_names own { b with s = A.FunctionDef { g with body = [] } }).s with
           | A.FunctionDef all, A.FunctionDef head -> { b with s = A.FunctionDef { head with body = all.body } }
           | _ -> b)
        | A.ClassDef _ -> with_names names b
        | _ -> with_names own b) c.cbody in
    { s with s = A.ClassDef { c with cbody; bases = List.map (expr names) c.bases; cdecorators = List.map (expr names) c.cdecorators;
                                     keywords = List.map (fun (k : A.keyword) -> { k with value = expr names k.value }) c.keywords } }
  | A.AnnAssign (t, h, v, simple) -> { s with s = A.AnnAssign (expr names t, hint names h, Option.map (expr names) v, simple) }
  | _ ->
    let rec defs (b : A.stmt) = match b.s with A.FunctionDef _ | A.ClassDef _ -> with_names names b | _ -> W.map_blocks (List.map defs) b in
    defs (W.map_own_exprs (expr names) s)

(* -- a function ---------------------------------------------------------------------- *)

type made = {
  loc : A.loc;  (** of the class statement *)
  name : string;  (** what the class of the module is called *)
  written : string;
  var : string option;  (** the variable that has it, where that is always this class *)
  mark : string;  (** the statement that stands for what the class reads, until that is known *)
  mutable always_other : bool;  (** each run of the statement makes another one *)
}

(* The class statements whose reads are not known yet, by their marks; and whether the module needs once() and cell() *)
let waiting : (string, made) Hashtbl.t = Hashtbl.create 8
let once_used = ref false
let cell_used = ref false

let env_used = ref false

type state = {
  above : string -> A.classdef option;  (** the module's class of the name, where the name is that alone *)
  plain : string -> bool;  (** whether the module has a class of the name whose objects are made as any other's *)
  known : string -> [ `Known | `Other ];
  mutable count : int;
  mutable globals : (string * A.expr_desc * A.loc) list;  (** the module's variables made here, the last first *)
}

let at (l : A.loc) i = { l with A.end_line = l.line; col = l.col + i; end_col = l.col + i }

(* Whether the variable [x] of [f] has one value from the statement on that is at [line] *)
let direct (f : A.funcdef) x ~line =
  let n, looped, first = Cells.bindings f x in
  let param = List.exists (fun (a : A.arg) -> a.name = x) (Cells.args_of f.fargs) in
  String.starts_with ~prefix:"_snk_cell_" x || String.starts_with ~prefix:"_snk_early_" x
  || n = 1 && not looped && first < line
  && (param || Several_bases.always x f.body || List.exists (fun (s : A.stmt) -> match s.s with A.FunctionDef g -> g.fname = x | _ -> false) f.body)
  && not (List.mem x (W.deleted_names f.body)) && not (Hashtbl.mem (W.handler_names f.body) x) && not (List.exists (Cells.sets x) f.body)

(* the first line of a statement of [f] with a class that reads [x] *)
let read_in (f : A.funcdef) x = List.fold_left (fun l (s : A.stmt) -> if in_class x s then min l s.sloc.line else l) max_int f.body

(* ... or, of those that the objects of its classes have, of the first such class: [from] *)
let read_at ~from f x = match read_in f x with l when l = max_int -> l | l -> min l from

let top_classes (f : A.funcdef) = List.filter_map (fun (s : A.stmt) -> match s.s with A.ClassDef c -> Some c.cname | _ -> None) f.body

(* [around]: the variables of the functions around, each with whether a class may take it as it is *)
let rec func st ~around (f : A.funcdef) : A.funcdef =
  let around = Hashtbl.copy around in
  Hashtbl.iter (fun n () -> Hashtbl.replace around n true) (W.own_names f);
  let f = match own_classes f.body with
    | [] -> f
    | classes -> (match one st ~around f classes with Some f -> f | None -> f) in
  Hashtbl.iter (fun n () -> Hashtbl.replace around n true) (W.own_names f);   (* (those made just now too) *)
  List.iter (Hashtbl.remove around) (top_classes f);
  let having = carriers st ~around f in
  let from = List.fold_left (fun l ((s : A.stmt), _, _) -> min l s.sloc.line) max_int having in
  let f : A.funcdef = shared ~from f in
  let own = W.own_names f in
  Hashtbl.iter (fun n () -> Hashtbl.replace around n (let line = read_at ~from f n in line = max_int || direct f n ~line)) own;
  List.iter (Hashtbl.remove around) (top_classes f);
  let f : A.funcdef = carried st ~around f having in
  let f : A.funcdef = given st ~around f in
  { f with body = List.map (inside st ~around) f.body }

and inside st ~around (s : A.stmt) : A.stmt = match s.s with
  | A.FunctionDef g -> { s with s = A.FunctionDef (func st ~around g) }
  | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map (inside st ~around) c.cbody } }
  | _ -> W.map_blocks (List.map (inside st ~around)) s

(* The classes of [f] taken to its top, and what is left where each was; None where they are Local_classes's as they are *)
and one st ~around (f : A.funcdef) classes =
  let assigned = W.assigned_names f.body and handled = W.handler_names f.body in
  let imported = W.import_class_names (List.map (fun s -> let rec no (s : A.stmt) = match s.A.s with A.ClassDef _ -> { s with s = A.Pass } | _ -> W.map_blocks (List.map no) s in no s) f.body) in
  let elsewhere = List.map fst (W.global_decls f.body) @ W.nonlocal_names f.body in
  (* (the decorators nearest the class that say no more than what the class has, and the others) *)
  let decorators (c : A.classdef) =
    let plain (d : A.expr) = Local_classes.known_decorator st.known d in
    let rec go = function d :: rest when plain d -> let k, o = go rest in (d :: k, o) | rest -> ([], rest) in
    let known, others = go (List.rev c.cdecorators) in
    (List.rev known, others) in
  let once n = not (Hashtbl.mem assigned n || Hashtbl.mem handled n || List.mem n imported || List.mem n elsewhere)
               && not (List.exists (fun (a : A.arg) -> a.name = n) (Cells.args_of f.fargs))
               && List.length (List.filter (fun (_, (c : A.classdef), _) -> c.cname = n) classes) = 1 in
  let settled (c : A.classdef) = once c.cname && snd (decorators c) = [] in
  (* (a hook of a class above gives it attributes) *)
  let hooked (c : A.classdef) =
    let rec above ~seen (c : A.classdef) = List.exists (fun (b : A.expr) -> match b.desc with
        | A.Name n when not (List.mem n seen) ->
          let seen = n :: seen in
          List.exists (fun d -> gives d || above ~seen d) (List.filter_map (fun (_, (d : A.classdef), _) -> if d.cname = n then Some d else None) classes @ Option.to_list (st.above n))
        | _ -> false) c.bases
    and gives (c : A.classdef) = List.exists (fun (b : A.stmt) -> match b.s with
        | A.FunctionDef m -> m.fname = "__init_subclass__" && (List.exists (Local_classes.stores_in "cls") m.body || List.exists (Local_classes.mentions "setattr") m.body)
        | _ -> false) c.cbody in
    above ~seen:[] c in
  let early (s : A.stmt) n =
    let rec go = function (t : A.stmt) :: rest when t != s -> Local_classes.mentions n t || go rest | _ -> false in
    go f.body in
  let plan = List.map (fun ((s : A.stmt), (c : A.classdef), top) ->
      let known, others = decorators c in
      let kept, moved = match split ~self:(mk (A.Name c.cname) s.sloc) { c with cdecorators = known } with
        | r -> r
        | exception Stays -> ({ c with cdecorators = known }, []) in
      let own = top && settled c && not (early s c.cname) && not (Local_classes.shadowed c.cname f.body) in
      let stored = List.exists (Local_classes.stores_in c.cname) f.body || (c.bases <> [] && hooked c) in
      (s, c, kept, moved, others, own, stored)) classes in
  let sibling n = List.exists (fun (_, (c : A.classdef), _) -> c.cname = n && settled c) classes in
  let reads (c : A.classdef) = List.exists (fun n -> Hashtbl.mem around n && not (sibling n)) (method_reads c) in
  if List.for_all (fun (_, _, kept, moved, others, own, stored) -> own && moved = [] && others = [] && not stored && not (reads kept)) plan then None
  else begin
    let names = List.filter_map (fun (_, (c : A.classdef), _, _, _, own, _) ->
        if own then None
        else begin
          st.count <- st.count + 1;
          let full = Printf.sprintf "%s$%d" (Made.written_name c.cname) (300_000 + st.count) in
          Hashtbl.replace Diag.shown_names full (Made.written_name c.cname);
          Some (c.cname, full, c)
        end) plan in
    let full_of (c : A.classdef) = match List.find_opt (fun (_, _, k) -> k == c) names with Some (_, full, _) -> full | None -> c.cname in
    (* (a class whose name stands for it alone is read by the class's own name where a class or a hint is) *)
    let certain = List.filter_map (fun (n, full, c) -> if settled c then Some (n, full) else None) names in
    let hoisted = ref [] and places = Hashtbl.create 8 in
    List.iter (fun ((s : A.stmt), (c : A.classdef), (kept : A.classdef), moved, others, own, stored) ->
        let l = s.sloc and full = full_of c in
        let e i d = mk d (at l i) in
        let self i = e i (A.Name full) in
        st.count <- st.count + 1;
        let mark = Printf.sprintf "$env:%d" st.count in
        let renamed = Local_classes.hinted certain { s with s = A.ClassDef { kept with cname = full } } in
        let renamed = with_names (renames certain) renamed in
        hoisted := renamed :: !hoisted;
        let decorated = List.mapi (fun i (d : A.expr) -> match d.desc with
            | A.Name _ -> (d, [])
            | _ ->
              let n = Printf.sprintf "_snk_decorator_%d_%d" st.count i in
              (mk (A.Name n) d.loc, [ { A.sloc = d.loc; s = A.Assign ([ mk (A.Name n) d.loc ], d) } ])) others in
        let moved = List.map (fun (m : A.stmt) ->
            W.map_own_exprs (W.replace_names (fun n loc -> if n = c.cname && not own then Some (mk (A.Name full) loc) else None)) m) moved in
        let gives prefix (m : A.stmt) = match m.s with A.Assign ([ { desc = A.Name n; _ } ], _) -> String.starts_with ~prefix n | _ -> false in
        let early, moved = List.partition (gives "_snk_early_") moved in
        let last = { l with A.line = l.end_line; col = l.end_col } in
        let value = List.fold_left (fun v ((d : A.expr), _) -> mk (A.Call (d, [ v ], [])) d.loc) (mk (A.Name full) last) decorated in
        let made = { loc = l; name = full; written = Made.written_name c.cname; mark; var = (if settled c then Some c.cname else None); always_other = List.exists (fun m -> not (gives "_snk_default_" m)) moved || others <> [] || stored } in
        Hashtbl.replace waiting mark made;
        Hashtbl.replace Local_classes.placed (!Diag.file, l) made.always_other;
        Hashtbl.replace places (l.line, l.col)
          (List.concat_map snd (List.rev decorated)
           @ early
           @ [ { A.sloc = at l 1; s = A.Expr (e 1 (A.Name mark)) } ]
           @ moved
           @ (if c.bases = [] || Nested.kind c <> None then [] else [ { A.sloc = at l 2; s = A.Expr (e 2 (A.Call (e 2 (A.Attribute (self 2, Local_classes.hook)), [], c.keywords))) } ])
           @ (if own then [] else [ { A.sloc = last; s = A.Assign ([ mk (A.Name c.cname) last ], value) } ]))) plan;
    let rec stmt (s : A.stmt) = match s.s with
      | A.ClassDef _ -> Hashtbl.find places (s.sloc.line, s.sloc.col)
      | A.FunctionDef _ -> [ Local_classes.hinted certain s ]
      | _ -> [ W.map_blocks (List.concat_map stmt) (match s.s with A.AnnAssign (t, h, v, x) -> { s with s = A.AnnAssign (t, Nested.hint certain h, v, x) } | _ -> s) ] in
    let body = List.concat_map stmt f.body in
    let doc, rest = match body with
      | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as d) :: rest -> ([ d ], rest)
      | b -> ([], b) in
    Some { f with body = doc @ List.rev !hoisted @ rest }
  end

(* The variables of [f] that a class reads and that have another value once it has it: each in an object that they share *)
and shared ~from (f : A.funcdef) =
  let classes = top_classes f in
  List.fold_left (fun f x ->
      let line = read_at ~from f x in   (* (a class that was taken to the function's top has the place of its statement) *)
      if line = max_int || direct f x ~line then f
      else let n, _, _ = Cells.bindings f x in
        if n = 0 then f else match Cells.convert ~classes:true x f with g -> cell_used := true; g | exception Cells.Stays -> f) f
    (List.sort compare (Hashtbl.fold (fun n () l -> if List.mem n classes then l else n :: l) (W.own_names f) []))

(* x of type(x) and x.__class__ *)
and type_of (e : A.expr) = match e.desc with
  | A.Call ({ desc = A.Name "type"; _ }, [ x ], []) | A.Attribute (x, "__class__") -> Some x
  | _ -> None

(* The classes of [f] whose objects can have what the class reads of the functions around: they are made and named in [f] alone, so
   each run's have their own variables, as CPython's do. Each with its statement and what is known of it. *)
and carriers st ~around (f : A.funcdef) =
  let classes = List.filter_map (fun (s : A.stmt) -> match s.s with
      | A.ClassDef c -> Hashtbl.fold (fun _ (w : made) found -> if w.name = c.cname && w.loc = s.sloc then Some (s, c, w) else found) waiting None
      | _ -> None) f.body in
  let find n = List.find_opt (fun (_, (c : A.classdef), _) -> c.cname = n) classes in
  let names (w : made) = w.name :: Option.to_list w.var in
  let outer names = List.exists (Hashtbl.mem around) names in
  let base (c : A.classdef) = match c.bases with [ { desc = A.Name b; _ } ] when b <> "object" -> Some b | _ -> None in
  let makes_one of_ (s : A.stmt) =
    let found = ref false in
    ignore (Ctxmgr.map_stmt (fun e -> (match e.desc with A.Call ({ desc = A.Name n; _ }, _, _) when List.mem n of_ -> found := true | _ -> ()); e) s);
    !found in
  let rec grow need =
    let of_ = List.concat_map (fun (_, _, w) -> names w) need in
    let more = List.filter (fun ((s, c, _) as k) -> not (List.memq k need)
                                                     && (makes_one of_ s || List.exists (fun (b : A.expr) -> match b.desc with A.Name b -> List.exists (fun (_, (d : A.classdef), _) -> d.cname = b) need | _ -> false) c.bases)) classes in
    if more = [] then need else grow (more @ need) in
  let need = grow (List.filter (fun (_, c, _) -> outer (method_reads c)) classes) in
  let of_need = List.concat_map (fun (_, _, w) -> names w) need in
  let rec plain_base (c : A.classdef) = match c.bases with
    | [] | [ { desc = A.Name "object"; _ } ] -> true
    | [ { desc = A.Name b; _ } ] -> (match find b with Some (_, d, _) -> Nested.kind d = None && d.ctype_params = [] && plain_base d && not (defines "__new__" d) | None -> st.plain b)
    | _ -> false
  and defines n (c : A.classdef) = List.exists (fun (b : A.stmt) -> match b.s with
      | A.FunctionDef m -> m.fname = n | _ -> Hashtbl.mem (W.assigned_names [ b ]) n) c.cbody in
  let shape (c : A.classdef) =
    c.cdecorators = [] && c.ctype_params = [] && Nested.kind c = None && plain_base c
    && not (List.exists (fun n -> defines n c) [ "__new__"; "__slots__"; "__getattribute__" ])
    && List.for_all (fun (b : A.stmt) -> match b.s with
        | A.ClassDef _ -> false
        | A.FunctionDef m ->
          let first = match m.fargs.posonlyargs @ m.fargs.args with a :: _ -> Some a.name | [] -> None in
          let kind = List.exists (fun (d : A.expr) -> match d.desc with A.Name ("staticmethod" | "classmethod") -> true | _ -> false) m.decorators in
          let odd = ref false in
          let rec look (s : A.stmt) = match s.s with
            | A.ClassDef _ -> ()
            | _ ->
              List.iter (fun e -> ignore (W.exists_expr (fun (e : A.expr) -> (match e.desc with
                  | A.Call ({ desc = A.Call ({ desc = A.Name "type"; _ }, [ x ], []) | A.Attribute (x, "__class__"); _ }, _, _) ->
                    if kind || (match x.desc with A.Name n -> Some n <> first | _ -> true) then odd := true
                  | A.Call ({ desc = A.Name "super"; _ }, _ :: _, _) -> odd := true
                  | A.Call ({ desc = A.Name n; _ }, _, _) when kind && Some n = first -> odd := true
                  | _ -> ()); false) e)) (W.own_exprs s);
              (match s.s with A.FunctionDef g -> List.iter look g.body | _ -> List.iter (List.iter look) (W.blocks s)) in
          List.iter look m.body;
          let reading = { b with s = A.FunctionDef { m with decorators = []; returns = None; fargs = Local_classes.no_hints m.fargs } } in
          not !odd
          && not (outer (Local_classes.free { b with s = A.FunctionDef { m with body = []; returns = None } }))
          && (not (outer (Local_classes.free reading) || makes_one of_need b) || (first <> None && not kind))
          && (m.fname <> "__init__" || (m.decorators = [] && first <> None))
        | _ -> not (outer (Local_classes.free b))) c.cbody in
  (* whether the name is never a value: what it stands for is made, asked for or read by it *)
  let named (w : made) =
    let is (e : A.expr) = match e.desc with A.Name n -> List.mem n (names w) | _ -> false in
    let all = ref 0 and known = ref 0 in
    let add n = known := !known + n in
    let count es = List.length (List.filter is es) in
    let expr (e : A.expr) =
      if is e then incr all;
      (match e.desc with
       | A.Call (g, _, _) when is g -> add 1
       | A.Call ({ desc = A.Name ("isinstance" | "issubclass"); _ }, [ x; k ], []) -> add (count [ x ]); add (match k.desc with A.Tuple xs -> count xs | _ -> count [ k ])
       | A.Compare (a, [ (A.Is | A.IsNot | A.Eq | A.NotEq) ], [ b ]) when type_of a <> None || type_of b <> None ->
         (* (whose object it is can be asked of a name alone) *)
         if List.for_all (fun x -> match type_of x with Some { A.desc = A.Name _; _ } | None -> true | _ -> false) [ a; b ] then add (count [ a; b ])
       | A.Compare (a, os, bs) when List.for_all (function A.Is | A.IsNot | A.Eq | A.NotEq -> true | _ -> false) os -> add (count (a :: bs))
       | A.Attribute (x, a) when not (List.mem a [ "__init__"; "__new__"; "__class__"; "__dict__"; "__subclasses__"; "__call__" ]) -> add (count [ x ])
       | _ -> ()); e in
    let rec stmt (s : A.stmt) =
      (match s.s with
       | A.ClassDef c when List.exists (fun ((t : A.stmt), _, _) -> t.sloc = s.sloc) classes -> add (count c.bases); List.iter stmt c.cbody
       | A.ClassDef c -> List.iter stmt c.cbody
       | A.FunctionDef g -> List.iter stmt g.body
       | A.Assign ([ t ], v) when is t && is v -> add 2
       | A.Try (_, hs, _, _) ->
         List.iter (fun (h : A.handler) -> match h.htype with Some { desc = A.Tuple xs; _ } -> add (count xs) | Some t -> add (count [ t ]) | None -> ()) hs
       | _ -> ());
      List.iter (List.iter stmt) (W.blocks s) in
    List.iter (fun s -> ignore (Ctxmgr.map_stmt expr s); stmt s) f.body;
    !all = !known && not (List.exists (fun n -> Local_classes.shadowed n f.body) (names w)) in
  let can = List.filter (fun (_, c, (w : made)) -> w.var <> None && not w.always_other && shape c && named w) need in
  let rec settle can =
    let is b = List.exists (fun (_, (c : A.classdef), _) -> c.cname = b) can in
    let good = List.filter (fun (_, (c : A.classdef), _) ->
        (match base c with Some b when find b <> None -> is b || not (List.exists (fun (_, (d : A.classdef), _) -> d.cname = b) need) | _ -> true)
        && List.for_all (fun (_, (d : A.classdef), _) -> is d.cname || not (List.exists (fun (b : A.expr) -> W.exists_expr (fun (e : A.expr) -> e.desc = A.Name c.cname) b) d.bases)) classes) can in
    if List.length good = List.length can then can else settle good in
  settle can

(* [f] with what the classes [having] read in their objects: each is made with it, before the arguments that it takes *)
and carried st ~around (f : A.funcdef) having =
  let classes = List.map (fun (_, (c : A.classdef), _) -> c.cname) having in
  let siblings = top_classes f in
  let own c = List.sort_uniq compare (List.filter (fun n -> Hashtbl.mem around n && not (List.mem n siblings)) (method_reads c)) in
  let now = List.filter_map (fun (s : A.stmt) -> match s.s with A.ClassDef c when List.mem c.cname classes -> Some c | _ -> None) f.body in
  let read = List.sort_uniq compare (List.concat_map own now) in
  if having = [] || not (List.for_all (Hashtbl.find around) read) then f
  else begin
    env_used := true;
    st.count <- st.count + 1;
    let env = Printf.sprintf "_snk_env_%d" st.count in
    let name n l = mk (A.Name n) l in
    let made = List.concat_map (fun (_, _, (w : made)) -> w.name :: Option.to_list w.var) having in
    let run = Printf.sprintf "_snk_run_%d" st.count in
    let ours (e : A.expr) = match e.desc with A.Name n -> List.mem n made | _ -> false in
    let with_env (e : A.expr) = match e.desc with
      | A.Call (({ desc = A.Name n; _ } as g), xs, kws) when List.mem n made -> { e with desc = A.Call (g, name env e.loc :: xs, kws) }
      (* (an object of another run's class is none of this one's) *)
      | A.Call ({ desc = A.Name "isinstance"; _ }, [ x; k ], []) when List.exists ours (match k.desc with A.Tuple ks -> ks | _ -> [ k ]) ->
        let mine, others = List.partition ours (match k.desc with A.Tuple ks -> ks | _ -> [ k ]) in
        let tuple ks = mk (A.Tuple ks) k.loc in
        { e with desc = A.Call (name "_snk_of_run" e.loc, [ x; tuple others; tuple mine; name env e.loc ], []) }
      | A.Compare (a, [ ((A.Is | A.IsNot | A.Eq | A.NotEq) as o) ], [ b ]) when (ours b && type_of a <> None) || (ours a && type_of b <> None) ->
        let t, k = if ours b then (a, b) else (b, a) in
        let x = Option.get (type_of t) in
        let is = mk (A.BoolOp (A.And, [ mk (A.Compare (t, [ A.Is ], [ k ])) e.loc;
                                        mk (A.Call (name "_snk_of_run" e.loc, [ x; mk (A.Tuple []) e.loc; mk (A.Tuple [ k ]) e.loc; name env e.loc ], [])) e.loc ])) e.loc in
        if o = A.Is || o = A.Eq then is else mk (A.UnaryOp (A.Not, is)) e.loc
      | _ -> e in
    let values = List.mapi (fun i n -> (n, fun l -> mk (A.Subscript (mk (A.Attribute (name env l, "v")) l, mk (A.Constant (A.Int (string_of_int i))) l)) l)) read in
    let class_ (s : A.stmt) (c : A.classdef) =
      let above = match c.bases with [ { desc = A.Name b; _ } ] -> List.mem b classes | _ -> false in
      let method_ (b : A.stmt) (m : A.funcdef) =
        let first = match m.fargs.posonlyargs @ m.fargs.args with a :: _ -> a.name | [] -> "" in
        let x (e : A.expr) = match e.desc with
          | A.Call (({ desc = A.Call ({ desc = A.Name "type"; _ }, [ _ ], []) | A.Attribute (_, "__class__"); _ } as g), xs, kws) -> { e with desc = A.Call (g, name env e.loc :: xs, kws) }
          | A.Call (({ desc = A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, [], []); _ }, "__init__"); _ } as g), xs, kws) when above ->
            { e with desc = A.Call (g, name env e.loc :: xs, kws) }
          | _ -> e in
        let rec st (s : A.stmt) = match s.s with
          | A.ClassDef _ -> s
          | A.FunctionDef g -> { s with s = A.FunctionDef { g with body = List.map st g.body } }
          | _ -> defs (W.map_own_exprs (Ctxmgr.map_expr x) s)
        and defs (s : A.stmt) = match s.s with A.FunctionDef _ | A.ClassDef _ -> st s | _ -> W.map_blocks (List.map defs) s in
        let body = List.map st m.body in
        let at = let l = (List.hd m.body).sloc in { l with A.end_line = l.line; end_col = l.col } in
        let put s = { A.sloc = at; s } in
        let attr = mk (A.Attribute (name first at, "_snk_env")) at in
        let doc, rest = match body with
          | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as d) :: rest -> ([ d ], rest)
          | b -> ([], b) in
        if m.fname = "__init__" then begin
          let arg = { A.name = env; annotation = None; aloc = at } in
          let fargs = match m.fargs.posonlyargs with
            | self :: rest -> { m.fargs with posonlyargs = self :: arg :: rest }
            | [] -> { m.fargs with args = List.hd m.fargs.args :: arg :: List.tl m.fargs.args } in
          (* (left out, as type(x)() does, it is given() that says what is wrong; a parameter without a default value after it allows none) *)
          let positional = List.length (m.fargs.posonlyargs @ m.fargs.args) - 1 in
          let fargs = if List.length fargs.defaults = positional then { fargs with defaults = mk (A.Constant A.None_) at :: fargs.defaults } else fargs in
          let set = put (A.Assign ([ attr ], mk (A.Call (name "_snk_given" at, [ name env at ], [])) at)) in
          { b with s = A.FunctionDef { m with fargs; body = doc @ (set :: rest) } }
        end
        else if List.exists (Local_classes.mentions env) body then
          { b with s = A.FunctionDef { m with body = doc @ (put (A.Assign ([ name env at ], attr)) :: rest) } }
        else { b with s = A.FunctionDef { m with body } } in
      let cbody = List.map (fun (b : A.stmt) -> match b.s with A.FunctionDef m -> method_ b m | _ -> b) c.cbody in
      let has_init = List.exists (fun (b : A.stmt) -> match b.s with A.FunctionDef m -> m.fname = "__init__" | _ -> false) cbody in
      let init =
        if has_init || above then []
        else begin
          let l = at s.sloc 4 in
          let arg n = { A.name = n; annotation = None; aloc = l } in
          let e d = mk d l in
          let based = match c.bases with [] | [ { desc = A.Name "object"; _ } ] -> false | _ -> true in
          let star = { A.arg = None; value = e (A.Name "kwargs"); kloc = l } in
          let super = { A.sloc = at s.sloc 5; s = A.Expr (e (A.Call (e (A.Attribute (e (A.Call (e (A.Name "super"), [], [])), "__init__")), [ e (A.Starred (e (A.Name "args"))) ], [ star ]))) } in
          let some n = if based then Some (arg n) else None in
          [ { A.sloc = l; s = A.FunctionDef { fname = "__init__"; decorators = []; returns = None; type_params = []; is_async = false;
              fargs = { posonlyargs = []; args = [ arg "self"; arg env ]; vararg = some "args"; kwonlyargs = []; kw_defaults = []; kwarg = some "kwargs"; defaults = [ e (A.Constant A.None_) ] };
              body = { A.sloc = l; s = A.Assign ([ e (A.Attribute (e (A.Name "self"), "_snk_env")) ], e (A.Call (e (A.Name "_snk_given"), [ e (A.Name env) ], []))) }
                     :: (if based then [ super ] else []) } } ]
        end in
      { s with s = A.ClassDef { c with cbody = cbody @ init } } in
    let marks = List.map (fun (s, _, (w : made)) -> (w.mark, s)) having in
    let rec place (s : A.stmt) = match s.s with
      | A.Expr { desc = A.Name m; _ } when List.mem_assoc m marks ->
        let l = at (List.assoc m marks : A.stmt).sloc 3 in
        { A.sloc = l; s = A.Assign ([ name env l ], mk (A.Call (name "_snk_env" l, name run l :: List.map (fun n -> name n l) read, [])) l) }
      | A.FunctionDef _ | A.ClassDef _ -> s
      | _ -> W.map_blocks (List.map place) s in
    let body = List.map (fun (s : A.stmt) ->
        let s = Ctxmgr.map_stmt with_env s in
        match s.s with
        | A.ClassDef c when List.mem c.cname classes ->
          (match with_names values s with { s = A.ClassDef c; _ } as s -> class_ s c | s -> s)
        | _ -> place s) f.body in
    let body =
      let l = at (List.hd f.body).sloc 0 in
      let first = { A.sloc = l; s = A.Assign ([ name run l ], mk (A.Call (name "_snk_cell" l, [ mk (A.Constant (A.Str "")) l ], [])) l) } in
      match body with
      | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as d) :: rest -> d :: first :: rest
      | b -> first :: b in
    cell_used := true;
    Hashtbl.replace around env true;
    List.iter (fun (_, _, (w : made)) -> Hashtbl.remove waiting w.mark) having;
    { f with body }
  end

(* What each class of [f] reads of the scopes around it, in variables of the module *)
and given st ~around (f : A.funcdef) =
  let marks = Hashtbl.create 4 and globals = ref [] in
  let body = List.map (fun (s : A.stmt) -> match s.s with
      | A.ClassDef c ->
        (match Hashtbl.fold (fun m (w : made) found -> if w.name = c.cname && w.loc = s.sloc then Some (m, w) else found) waiting None with
         | None -> s
         | Some (mark, w) ->
           let read = List.sort_uniq compare (List.filter (Hashtbl.mem around) (method_reads c)) in
           if not (List.for_all (Hashtbl.find around) read) then s
           else begin
             let l = s.sloc in
             let global i what d = let n = Printf.sprintf "_snk_%s_%d" what st.count in
               st.count <- st.count + 1;
               st.globals <- (n, d, at l i) :: st.globals;
               Local_classes.lifts (at l i);
               globals := n :: !globals;
               n in
             let envs = List.mapi (fun i n -> (n, global (3 + i) "env" (A.Constant A.None_))) read in
             let e i d = mk d (at l i) in
             let given = List.mapi (fun i (n, env) -> { A.sloc = at l (3 + i); s = A.Assign ([ e (3 + i) (A.Name env) ], e (3 + i) (A.Name n)) }) envs in
             let ran = if envs <> [] || w.always_other then begin
                 once_used := true;
                 let none = e 1 (A.Constant A.None_) in
                 let values = if w.always_other || List.exists (String.starts_with ~prefix:"_snk_cell_") read then [ none; none ]
                   else [ e 1 (A.Tuple (List.map (fun (_, env) -> e 1 (A.Name env)) envs)); e 1 (A.Tuple (List.map (fun (n, _) -> e 1 (A.Name n)) envs)) ] in
                 let ran = global 1 "ran" (A.Constant (A.Bool false)) in
                 [ { A.sloc = at l 1; s = A.Assign ([ e 1 (A.Name ran) ], e 1 (A.Call (e 1 (A.Name "_snk_once"), e 1 (A.Name ran) :: e 1 (A.Constant (A.Str w.written)) :: values, []))) } ]
               end else [] in
             Hashtbl.replace marks mark (ran @ given);
             with_names (renames envs) s
           end)
      | _ -> s) f.body in
  let rec stmt (s : A.stmt) = match s.s with
    | A.Expr { desc = A.Name m; _ } when String.starts_with ~prefix:"$env:" m -> Option.value (Hashtbl.find_opt marks m) ~default:[]
    | A.FunctionDef _ | A.ClassDef _ -> [ s ]
    | _ -> [ W.map_blocks (fun b -> match List.concat_map stmt b with [] when b <> [] -> [ { (List.hd b) with s = A.Pass } ] | b -> b) s ] in
  let body = List.concat_map stmt body in
  let first = (List.hd f.body).sloc in
  let global = if !globals = [] then [] else [ { A.sloc = at first 0; s = A.Global (List.rev !globals) } ] in
  match body with
  | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as d) :: rest -> { f with body = d :: global @ rest }
  | b -> { f with body = global @ b }

(* A class of the module whose body and that of a class inside it both call functions: Nested puts the inner one before it, so what that one
   computes stays in the outer one's body, as statements over the inner class, in the order that CPython runs them *)
let in_order (s : A.stmt) = match s.s with
  | A.ClassDef c when c.cdecorators = [] && Nested.kind c = None && List.exists Nested.is_class c.cbody && List.exists Nested.calls c.cbody ->
    let ran = ref false in
    let cbody = List.concat_map (fun (b : A.stmt) -> match b.s with
        | A.ClassDef k when !ran && List.exists Nested.calls k.cbody ->
          (match split ~self:(mk (A.Name k.cname) b.sloc) k with
           | k, moved when List.for_all (fun (m : A.stmt) -> match m.s with A.Assign ([ { desc = A.Attribute _; _ } ], _) -> true | _ -> false) moved -> { b with s = A.ClassDef k } :: moved
           | _ -> [ b ]
           | exception Stays -> [ b ])
        | A.ClassDef k -> if List.exists Nested.calls k.cbody then ran := true; [ b ]
        | A.FunctionDef _ -> [ b ]
        | _ -> if Nested.calls b then ran := true; [ b ]) c.cbody in
    { s with s = A.ClassDef { c with cbody } }
  | _ -> s

let module_ (m : A.module_) : A.module_ =
  let m = { A.body = List.map in_order m.body } in
  if not (List.exists (Local_classes.has_local ~inside:false) m.body) then m
  else begin
    let above = Hashtbl.create 16 in
    List.iter (fun (s : A.stmt) ->
        List.iter (fun n -> Hashtbl.replace above n (if Hashtbl.mem above n then None else match s.s with A.ClassDef c -> Some c | _ -> None)) (List.sort_uniq compare (Local_classes.bound s))) m.body;
    let rec plain n = n = "object" || match Hashtbl.find_opt above n with
        | Some (Some (c : A.classdef)) ->
          c.cdecorators = [] && c.ctype_params = [] && c.keywords = [] && Nested.kind c = None
          && not (List.exists (fun (b : A.stmt) -> match b.s with A.FunctionDef f -> f.fname = "__new__" | _ -> Hashtbl.mem (W.assigned_names [ b ]) "__slots__") c.cbody)
          && (match c.bases with [] -> true | [ { desc = A.Name b; _ } ] -> plain b | _ -> false)
        | _ -> false in
    let st = { above = (fun n -> Option.join (Hashtbl.find_opt above n)); plain; known = Local_classes.known_names m.body; count = 0; globals = [] } in
    Hashtbl.reset waiting;
    once_used := false;
    env_used := false;
    cell_used := false;
    needs_field := false;
    checks_field := false;
    defaults := 0;
    let imported = List.exists (fun (s : A.stmt) -> match s.s with
        | A.ImportFrom (Some "dataclasses", als, 0) -> List.exists (fun (a : A.alias) -> a.aname = "field" && a.asname = None) als | _ -> false) m.body in
    let binds = List.length (List.filter (fun s -> List.mem "field" (Local_classes.bound s)) m.body) in
    (* (a program that asks what the default of a field is sees the difference) *)
    let asks = List.exists (fun s -> let names = Hashtbl.create 8 in
        let rec attrs (s : A.stmt) = List.iter (fun e -> ignore (W.exists_expr (fun (e : A.expr) -> (match e.desc with A.Attribute (_, (("default" | "default_factory") as n)) -> Hashtbl.replace names n () | _ -> ()); false) e)) (W.own_exprs s);
          (match s.s with A.FunctionDef f -> List.iter attrs f.body | A.ClassDef c -> List.iter attrs c.cbody | _ -> List.iter (List.iter attrs) (W.blocks s)) in
        attrs s; Hashtbl.length names > 0) m.body in
    field_free := binds = (if imported then 1 else 0) && not asks;
    let body = List.concat_map (fun s ->
        st.globals <- [];
        let s = inside st ~around:(Hashtbl.create 1) s in
        List.rev_map (fun (n, d, l) -> { A.sloc = l; s = A.Assign ([ mk (A.Name n) l ], mk d l) }) st.globals @ [ s ]) m.body in
    let import used name body = if used then Implicit_import.add ~m:"_dyn_cell" ~as_:("_snk_" ^ name) name body else body in
    let body = if !needs_field && not imported then Implicit_import.add ~m:"dataclasses" "field" body else body in
    let body = import !checks_field "field_value" body in
    let body = import !env_used "env" (import !env_used "given" (import !env_used "of_run" body)) in
    { A.body = import !cell_used "cell" (import !once_used "once" body) }
  end
