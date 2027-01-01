(* SPDX-License-Identifier: MIT *)
(* The classes that an Any may be of, at a place of dynamic code that calls a method or reads an attribute by its name
   (docs/design/dynamic-speed.md, 4): where few classes of the program have the name, the place asks for each, with a
   constant that the C++ compiler knows, and calls the method or reads the field itself; any other value goes the general way. What is taken here is what
   the runtime's own look-up would find (dynamic.cpp, make_answer), so a wrong guess costs a comparison and never a result. *)
open Hir
open Cnames
module C = Cppgen.Cpp

(* The program, the module being lowered, and the class attributes (a class's name, the attribute's). Lifetime: a build *)
let program : module_ list ref = ref []
let here = ref ""
let attrs : (string * string * string, unit) Hashtbl.t = Hashtbl.create 16

let start ~(vars_of : module_ -> var list) (p : program) =
  program := p.modules;
  Hashtbl.reset attrs;
  if Hashtbl.length Semantic.Types.dynamic_mods > 0 then
    List.iter (fun (m : module_) ->
        List.iter (fun (v : var) -> match Syntax.Made.parts v.vname with
            | Some (kind, [ c; n ]) when kind = Syntax.Made.class_attr -> Hashtbl.replace attrs (m.mod_name, c, n) ()
            | _ -> ()) (vars_of m)) p.modules

(* Where more families of classes than this have the name, the place asks for none. Of an object whose class is known, only the
   families that it may be of count, and one more is asked for: another object has not the name at all, or is of a class set aside below *)
let most = 3
(* ... whose methods of the name are called: a class's few kinds each have their own *)
let most_called = 6

let rec above (c : cls) = match c.base with Some b -> b :: above b | None -> []
let rec below (c : cls) = List.concat_map (fun (d : cls) -> d :: below d) c.subclasses

let own_field (c : cls) name = List.find_opt (fun (f : field) -> f.fname = name) c.fields
let own_method (c : cls) name = List.find_opt (fun (me : meth) -> me.mname = name) c.methods
let own_attr (c : cls) name = Hashtbl.mem attrs (c.cmod, c.cname, name) || List.exists (fun (x : const) -> x.kname = name) c.classvars
(* (a standard module's private one that CPython's class has not is found by no name of the program's: Syntax.Own_member) *)
let has (c : cls) name =
  (own_field c name <> None || own_method c name <> None || own_attr c name) && not (!Syntax.Own_member.is_ours c.cmod c.cname name)

(* [may_be]: which classes it may be of, where that is known.
   The classes of the program that are the first of their line to have the name: what is asked is whether a value's class is one of
   them or below it. Those this module's C++ may name; None: more have it than are asked for *)
let families ?(most = most) ?may_be name =
  let all = List.concat_map (fun (m : module_) -> List.filter_map (function IClass c -> Some (m, c) | _ -> None) m.items) !program in
  let first = List.filter (fun (_, c) -> has c name && not (List.exists (fun b -> has b name) (above c))) all in
  let first = match may_be with None -> first | Some may_be -> List.filter (fun (_, c) -> may_be c) first in
  if List.length first > (if Option.is_none may_be then most else most + 1) then None
  else
    match List.find_opt (fun (m : module_) -> m.mod_name = !here) !program with
    | None -> None
    | Some mine ->
      Some (List.filter_map (fun ((m : module_), (c : cls)) ->
          let ordinary (c : cls) = Dyn_conv.reached c && not c.value && not (value_boxes c) && c.targs = [] && c.ckind = CKPlain in
          if (m == mine || (List.mem m.mod_name mine.imports && not (Syntax.Ast_walk.is_private c.cname))) && List.for_all ordinary (c :: below c)
          then Some c else None) first)

(* An argument that was boxed for the call by name: its type, and itself *)
type typed = (ty * C.expr) option
(* Whether a value of the type [t] goes as it is where one of [target] does: of one type, or an object of a class below *)
let goes ~(target : ty) (t : ty) =
  equal_ty target t
  || (match target, t with
      | (TClass _ | TOptional (TClass _)), (TClass _ | TOptional (TClass _)) -> Semantic.Types.assignable ~target t
      | _ -> false)

(* The class that an argument held as an Any, or of a type parameter, is asked for before it goes where its parameter's hint says so *)
let tested (t : ty) = match t with
  | (TClass c | TOptional (TClass c)) when c.ckind = CKPlain && c.chost = None && not c.value && not c.cbuiltin && c.targs = [] && c.tparams = [] && Dyn_conv.reached c -> Some c
  | _ -> None

(* a method that takes its arguments as they come, by position: each an Any, [typed] of the parameter's type, or asked for its class *)
let plain (typed : typed list) (me : meth) =
  (* (@abstractmethod alone changes nothing of how the method is called: a class below has the one that runs) *)
  let undecorated = match me.mast.decorators with
    | [] -> true
    | [ _ ] -> Hashtbl.mem Semantic.Stdmods.abstract (Semantic.Stdmods.abstract_key me.mcls me.mname)
    | _ -> false in
  me.mhost = None && me.mmono = [] && undecorated && me.mast.type_params = [] && shown_own me.mname = me.mname
  && not (Semantic.Decl.is_bridge me) && List.length me.msig.params = List.length typed
  && List.for_all2 (fun (p : param) (l, x) -> (p.pkind = Positional || p.pkind = PosOnly) && match p.pty, x with
      | TAny, _ -> Dyn_conv.lent_text l TAny "x" = Some "x"
      | t, Some (u, _) when goes ~target:t u -> true
      | t, _ -> tested t <> None && (match x with Some ((TVar _ | TOptional (TVar _) | TUnion [ TVar _; TNone ]), _) | None -> true | _ -> false))
    me.msig.params (List.combine (Semantic.Given.meth_lents me) typed)

(* a value read twice with nothing of the program's between *)
let rec settled (o : C.expr) = match o with
  | C.Id s -> not (String.contains s '(')
  | C.Arrow (b, _) | C.Call (C.Id "snakehead::box", [ b ]) -> settled b
  | _ -> false

let asks (o : C.expr) = Hashtbl.length Semantic.Types.dynamic_mods > 0 && not (Syntax.Threads.atomic_fields ()) && settled o

(* [x] boxed, as a tree: a temporary in it may be given another name later (Temps) *)
let boxed ?field (t : ty) (x : C.expr) =
  match t with
  | TNone -> Some (C.Bin (",", x, C.Id "snakehead::Any()"))
  | _ -> Option.bind (Dyn_conv.box_text ?field t "\001") (fun text ->
      (* f(g(x)), each of one argument *)
      let at = String.index text '\001' in
      let depth = String.length text - at - 1 in
      if String.sub text (at + 1) depth <> String.make depth ')' then None
      else
        let rec wrap x text depth =
          if depth = 0 then if text = "" then Some x else None
          else
            let text = String.sub text 0 (String.length text - 1) in   (* (its "(") *)
            if depth = 1 then Some (C.Call (C.Id text, [ x ]))
            else
              let start = String.rindex text '(' + 1 in
              wrap (C.Call (C.Id (String.sub text start (String.length text - start)), [ x ])) (String.sub text 0 start) (depth - 1) in
        wrap x (String.sub text 0 at) depth)

(* [of_]: the type of the object, where it was boxed for the look-up *)
let as_class ~(of_ : ty) (c : cls) (o : C.expr) = match o with
  | C.Call (C.Id "snakehead::box", [ (C.Id p as x) ]) when p <> "this" && (match of_ with TClass _ | TOptional (TClass _) -> true | _ -> false) -> C.Call (C.Id (Printf.sprintf "static_cast<%s*>" (cls_cpp c)), [ x ])   (* (an object of a class above) *)
  | _ -> C.Call (C.Id (Printf.sprintf "snakehead::dyn::as_a<%s>" (cls_cpp c)), [ o ])

(* what [does] gives for each family, asked for in turn, those of one class first; [general] for any other value *)
let choose ?most ~of_ ~plainly (o : C.expr) name (general : C.expr) (does : cls -> C.expr -> C.expr option) =
  (* (of an object whose class is known, those that it may be of) *)
  let may_be = match of_ with
    | TClass k | TOptional (TClass k) -> Some (fun (c : cls) -> k == c || List.memq k (above c) || List.memq c (above k))
    | _ -> None in
  match if asks o then families ?most ?may_be name else None with
  | None -> general
  | Some cs ->
    let alone, more = List.partition (fun (c : cls) -> c.subclasses = []) cs in
    List.fold_right (fun (c : cls) rest -> match does c (as_class ~of_ c o) with
        | None -> rest
        | Some x ->
          let test = (if c.subclasses = [] then "is_exactly" else "is_a") ^ (if plainly then "_plainly" else "") in
          C.Cond (C.Call (C.Id (Printf.sprintf "snakehead::dyn::%s<%s>" test (cls_cpp c)), [ o ]), x, rest)) (alone @ more) general

(* The method of no arguments that a method asks first of all, where it does nothing more if the answer is no:
   `if self.on(): ...`, its whole body *)
let asks_first (c : cls) (me : meth) =
  let rec asked (x : expr) = match x.e with
    | Truth y -> asked y
    | Call (Method m, [ { e = Self; _ } ], _) when m.mcls == c && m.msig.params = [] && m.msig.ret = TBool && not m.mvirtual && m.mhost = None && m.mmono = [] -> Some m
    | _ -> None in
  match me.mbody with
  | [ { s = If (x, _, ([] | [ { s = Pass; _ } ])); _ } ] when me.msig.ret = TNone -> asked x
  | _ -> None

(* Whether so many arguments by position are bound without an error: the parameters after `self`, *args among them *)
let binds_plainly (me : meth) n =
  let open_ = List.exists (fun (p : param) -> p.pkind = VarArgs) me.msig.params in
  let own = List.filter (fun (p : param) -> p.pkind = Positional || p.pkind = PosOnly) me.msig.params in
  let needed = List.length (List.filter (fun (p : param) -> p.pdefault = None) own) in
  n >= needed && (open_ || n <= List.length own)
  && List.for_all (fun (p : param) -> p.pty = TAny || p.pkind = VarArgs || p.pkind = KwArgs) me.msig.params

(* o.name(args) of a method that asks first: nothing where the answer is no (an error in the answer is pending then) *)
let skipped ~of_ (o : C.expr) name n (general : C.expr) =
  let quiet (c : cls) = match own_method c name with
    | Some me when me.mhost = None && me.mmono = [] && me.mast.decorators = [] && own_field c name = None && not (own_attr c name) && binds_plainly me n ->
      asks_first c me
    | _ -> None in
  match if asks o then families name else None with
  | None -> general
  | Some cs ->
    List.fold_left (fun rest (c : cls) -> match quiet c with
        | None -> rest
        | Some m ->
          let test = C.Bin ("&&", C.Call (C.Id (Printf.sprintf "snakehead::dyn::is_exactly_plainly<%s>" (cls_cpp c)), [ o ]),
                            C.Un ("!", C.Call (C.Arrow (as_class ~of_ c o, Semantic.Names.cpp m.mname), []))) in
          C.Cond (test, C.Id "snakehead::Any()", rest)) general cs

(* Whether [name] is a method of [c] and of every class below it, and nothing else there *)
let method_alone (c : cls) name =
  let as_method (d : cls) = own_field d name = None && not (own_attr d name) && List.for_all (fun (me : meth) -> me.mhost = None && not (Hir.is_property me)) (Option.to_list (own_method d name)) in
  own_method c name <> None && as_method c && List.for_all (fun d -> not (has d name) || as_method d) (below c)

(* o.name of a call o.name(...) whose arguments are still to run: the object itself where the call is of its class's method, which nothing that
   they do changes; [general] tells it of any other (dynamic.hpp, method_kept) *)
let keep ~of_ (o : C.expr) name (general : C.expr) =
  if String.starts_with ~prefix:"__" name then general
  else choose ~most:most_called ~of_ ~plainly:true o name general (fun c _ ->
      if method_alone c name && (List.exists Dyn_conv.carries_extras (c :: above c) || not (List.exists Dyn_conv.carries_extras (below c))) then Some o else None)

(* o.name(args): [general] is the call by name *)
let call ?(of_ = TAny) ?(kept = false) (o : C.expr) name (args : (C.expr * typed) list) (general : C.expr) =
  let typed = List.map snd args in
  if String.starts_with ~prefix:"__" name then general
  else
    let general = skipped ~of_ o name (List.length args) general in
    choose ~most:most_called ~of_ ~plainly:(not kept) o name general (fun c self ->
      match own_method c name with
      (* (typed code's class, of whose subclasses' objects some keep attributes set later: [plainly] does not see those) *)
      | Some _ when not (List.exists Dyn_conv.carries_extras (c :: above c)) && List.exists Dyn_conv.carries_extras (below c) -> None
      | Some me when plain typed me && own_field c name = None && not (own_attr c name)
                     && List.for_all (fun (d : cls) -> match own_method d name with
                         | None -> not (has d name)
                         | Some below -> me.mvirtual && plain typed below && List.for_all2 (fun (p : param) (q : param) -> equal_ty p.pty q.pty) me.msig.params below.msig.params && equal_ty below.msig.ret me.msig.ret && own_field d name = None && not (own_attr d name)) (below c) ->
        let asked = ref [] in
        let given = List.map2 (fun (p : param) (x, typed) -> match p.pty, typed with
            | TAny, _ -> x
            | t, Some (u, y) when goes ~target:t u -> y
            | t, _ -> let k = Option.get (tested t) in
              asked := x :: !asked;
              let as_ n = C.Id (Printf.sprintf "snakehead::dyn::%s<%s>" n (cls_cpp k)) in
              C.Call (as_ "as_a", [ x ])) me.msig.params args in
        if not (List.for_all settled !asked) then None else
        let classes = List.filter_map (fun ((p : param), (x, _)) -> if List.memq x !asked then Option.map (fun k ->
            C.Call (C.Id (Printf.sprintf "snakehead::dyn::%s<%s>" (if k.subclasses = [] then "is_exactly" else "is_a") (cls_cpp k)), [ x ])) (tested p.pty) else None)
            (List.combine me.msig.params args) in
        Option.map (fun made -> List.fold_right (fun test made -> C.Cond (test, made, general)) classes made)
          (boxed me.msig.ret (C.Call (C.Arrow (self, Semantic.Names.cpp name), given)))
      | _ -> None)

(* a field that is always there, and that no class below has another meaning for *)
let field_of (c : cls) name =
  match own_field c name with
  | Some f when own_method c name = None && not (own_attr c name) && not (List.exists (fun d -> has d name) (below c)) ->
    (match bit_field c name with Some (g, _) when not (is_defaultable g name) -> None | _ -> Some f)
  | _ -> None

let member (self : C.expr) (f : field) = C.Arrow (self, Semantic.Names.cpp f.fname)

(* its value: a field of machine ints as an int *)
let value (c : cls) self (f : field) =
  if Semantic.Field_ranges.is_machine c f then C.Call (C.Id "snakehead::Int", [ member self f ]) else member self f

(* o.name *)
let read ?(of_ = TAny) (o : C.expr) name (general : C.expr) =
  choose ~of_ ~plainly:false o name general (fun c self ->
      Option.bind (field_of c name) (fun (f : field) ->
          boxed ~field:true f.fty (value c self f)))

(* o.name where every field of the name is of the type [t]: the value as it is; [general] gives one of that type too *)
let read_as ?(of_ = TAny) (t : ty) (o : C.expr) name (general : C.expr) =
  choose ~of_ ~plainly:false o name general (fun c self ->
      Option.bind (field_of c name) (fun (f : field) -> if not (equal_ty f.fty t) then None
        else match t with
          | TClass _ | TOptional _ -> Some (C.Call (C.Id (Printf.sprintf "static_cast<%s>" (cty t)), [ member self f ]))
          | _ -> Some (value c self f)))

(* o.name = v, of a field that takes any value, or of [typed] v's type *)
let store ?(of_ = TAny) ?(typed : typed) (o : C.expr) name (v : C.expr) (general : C.expr) =
  choose ~of_ ~plainly:false o name general (fun c self ->
      let frozen = c.frozen || List.exists (fun (d : cls) -> d.frozen) (below c) in
      let set (f : field) x =
        Some (C.Call (C.Id "static_cast<void>",
                      [ C.Bin ("=", member self f, C.Call (C.Id (Printf.sprintf "snakehead::stored<%s>" (cty f.fty)), [ self; x ])) ])) in
      match field_of c name, typed with
      | Some ({ fty = TAny; _ } as f), _ when not frozen -> set f v
      (* (None) *)
      | Some { fty = TOptional (TClass k); _ }, _ when not frozen && v = C.Call (C.Id "snakehead::Any", []) ->
        set (Option.get (field_of c name)) (C.Call (C.Id (Printf.sprintf "static_cast<%s*>" (cls_cpp k)), [ C.Id "nullptr" ]))
      | Some f, Some (t, x) when not frozen && not (Semantic.Field_ranges.is_machine c f) && goes ~target:f.fty t -> set f x
      | _ -> None)

(* o[k] += v, of a class of the library that has a method for it: _snk_bump (Counter) *)
let bump (o : C.expr) (k : C.expr) (v : C.expr) (general : C.expr) =
  match List.find_opt (fun (m : module_) -> m.mod_name = !here) !program with
  | Some mine when asks o ->
    List.fold_left (fun rest (m : module_) ->
        if not (List.mem m.mod_name mine.imports) then rest
        else List.fold_left (fun rest item -> match item with
            | IClass c when own_method c "_snk_bump" <> None && not (own_attr c "__getitem__" || own_attr c "__setitem__") ->
              C.Cond (C.Call (C.Id (Printf.sprintf "snakehead::dyn::is_exactly_plainly<%s>" (cls_cpp c)), [ o ]),
                      C.Call (C.Arrow (as_class ~of_:TAny c o, Semantic.Names.cpp "_snk_bump"), [ k; v ]), rest)
            | _ -> rest) rest m.items) general !program
  | _ -> general

(* Of an object below list (stdlib/_dyn_bases.py), where no class it may be of has the special method [name] of its own: the list it
   holds, which that method asks *)
let held (t : ty) name (x : C.expr) =
  match t with
  | TClass c when Hashtbl.length Semantic.Types.dynamic_mods > 0 && not (Syntax.Threads.atomic_fields ()) ->
    let is_base (b : cls) = b.cmod = "_dyn_bases" && b.cname = "ListObject" in
    let own (d : cls) = is_base d || not (has d name) in
    if List.exists is_base (c :: above c) && List.for_all own ((c :: above c) @ below c) then Some (C.Call (C.Arrow (x, Semantic.Names.cpp "_snk_held"), []))
    else None
  | _ -> None
