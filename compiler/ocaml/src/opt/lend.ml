(* SPDX-License-Identifier: MIT *)
(* What becomes of a list of dynamic code that typed code is given a new list of (docs/design/dynamic-speed.md, 4):
   each conversion (Hir.DynTo) gets its Hir.lent from what the code does with the new list (Semantic.Given). Where a
   function changes its parameter and does not keep it, the call becomes

       new = <DynTo back>(old)
       try: result = f(new)
       finally: <give_back>(old, new)

   and so does one of a function that only reads it but may run dynamic code meanwhile. This is no optimization:
   it is done to every program with dynamic code, once, when it is checked (Front.load_program). *)

open Hir
module G = Semantic.Given

let conversion (x : expr) = match x.e with
  | Call (Builtin { bk = DynTo (t, LKeep); _ }, [ from ], _) when G.holds_list t && t <> TList TAny -> Some (t, from)
  | _ -> None

(* a display that is made for a call, with conversions of its items in it: what becomes of those is what becomes of it *)
let rec within (x : expr) = match x.e with
  | ListLit xs | TupleLit xs -> List.exists (fun y -> conversion y <> None || within y) xs
  | _ -> false
let converts x = conversion x <> None || within x

let with_lent (x : expr) l = match x.e with
  | Call (Builtin ({ bk = DynTo (t, _); _ } as b), args, order) -> { x with e = Call (Builtin { b with bk = DynTo (t, l) }, args, order) }
  | _ -> x
let rec all_lent (x : expr) l = match x.e with
  | ListLit xs when within x -> { x with e = ListLit (List.map (fun y -> all_lent y l) xs) }
  | TupleLit xs when within x -> { x with e = TupleLit (List.map (fun y -> all_lent y l) xs) }
  | _ -> with_lent x l

(* a list no name holds: what makes one, and a display *)
let rec made_here (x : expr) = match x.e with
  | Call (Builtin { bk = Dyn ("builtin:list" | "builtin:sorted" | "boxlist" | "getslice" | "builtin:dict" | "builtin:dict_of" | "builtin:set" | "builtin:set_of" | "builtin:set_ofc"); _ }, _, _) -> true
  | Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> Semantic.Types.fresh y
  | IfExp (_, a, b) -> made_here a && made_here b
  | ListLit _ -> Semantic.Types.fresh x
  | _ -> false

(* (one with lists in it, which others may have: those are typed code's too) *)
let of_source t from l =
  let rec lists (t : ty) = match t with
    | TList _ -> true
    | TTuple ts | TUnion ts -> List.exists lists ts
    | TTupleOf t | TOptional t -> lists t
    | _ -> false in
  let within (t : ty) = match t with TList e | TOptional (TList e) | TUnion ([ TNone; TList e ] | [ TList e; TNone ]) -> lists e | _ -> false in
  if made_here from && not (within t) then LRead else l

(* a value whose list is one of dynamic code again after the call: a list, with those in it (and no dict or object that has one) *)
let rec flat (t : ty) = match t with
  | TList _ -> true
  | TOptional t | TUnion [ TNone; t ] | TUnion [ t; TNone ] -> flat t
  | _ -> false

(* (numbered in each body: a default argument has the place of its call) *)
let locals = ref 0
let new_local x role =
  incr locals;
  Semantic.Context.new_var (Semantic.Names.hidden (Printf.sprintf "%s%d_%d_%d" role x.loc.line x.loc.col !locals))

(* What a call's callee does with its arguments *)
let summaries callee =
  match G.callee_nodes callee with
  | Some (ns, first) -> (match List.map G.summary ns with
      | ss when List.mem None ss -> None
      | ss -> Some (List.filter_map Fun.id ss, first))
  | None -> None

(* [boxed]: the call's result is an Any at once, so that no typed name has the list that it may be (Check.given_back) *)
let of_argument ~boxed (callee : callee) i (x : expr) =
  match summaries callee with
  | None -> LKeep
  | Some (ss, first) ->
    let use = List.fold_left (fun u (s : G.summary) ->
        G.both u (if i + first < Array.length s.uses then s.uses.(i + first) else { G.nothing with kept = true; changed = true })) G.nothing ss in
    let seen = List.exists (fun (s : G.summary) -> s.seen) ss in
    if use.kept || (use.returned && not boxed) then LKeep
    else if use.changed || use.returned then (if flat x.ty then LBack else LKeep)
    else if seen then (if flat x.ty then LHold else LKeep)
    else LRead

let give_back loc from made =
  let call bk ty args = Semantic.Builtin_facts.call bk ty loc args in
  Rewrite.stmt_at loc (ExprStmt (call (Dyn "builtin:give_back") TAny [ from; call (Dyn "reflist") TAny [ made ] ]))

(* The call [x] with its lists given back: the statements before it, and the one with the call, which [last] makes *)
let lending (x : expr) callee args order lents (last : expr -> stmt) =
  let at = Rewrite.stmt_at x.loc in
  let set role (y : expr) = let v = new_local y role y.ty in (at (Assign (v, y)), mk (Local v) y.ty y.loc) in
  let plain (y : expr) = match y.e with
    | Int _ | Float _ | Str _ | Bytes _ | Bool _ | None_ | Const _ | EnumMember _ | Self | FuncRef _ | TypeRef _ -> true
    | _ -> y.ty = TNone in
  (* each argument to a local, in the order they are evaluated in (of a display its items) *)
  let given = Array.of_list args and before = ref [] and lent = ref [] in
  let local role y =
    let s, y = set role y in
    before := s :: !before;
    y in
  let rec taken l (y : expr) = match conversion y, y.e with
    | Some (_, from), Call (b, _, o) ->
      let source = local "from" from in
      let v = new_local y "list" y.ty in
      lent := (l, v, with_lent { y with e = Call (b, [ source ], o) } l, source) :: !lent;
      mk (Local v) y.ty y.loc
    | _, ListLit xs -> { y with e = ListLit (List.map (taken l) xs) }
    | _, TupleLit xs -> { y with e = TupleLit (List.map (taken l) xs) }
    | _ -> if plain y then y else local "arg" y in
  let positions = List.mapi (fun i _ -> i) args in
  let positions = if List.sort compare order = positions then order else positions in
  List.iter (fun i -> given.(i) <- (match List.nth lents i with
      | Some l -> taken l given.(i)
      | None -> if plain given.(i) then given.(i) else local "arg" given.(i))) positions;
  (* then the conversions, those that change first: another of the same list is then an error *)
  let first, rest = List.partition (fun (l, _, _, _) -> l = LBack) (List.rev !lent) in
  let rec convert = function
    | [] -> [ last { x with e = Call (callee, Array.to_list given, List.mapi (fun i _ -> i) args) } ]
    | (l, v, c, source) :: rest ->
      let s = at (Assign (v, c)) in
      let after = convert rest in
      if l = LBack || l = LHold then [ s; at (Try (after, [], [], [ give_back x.loc source (mk (Local v) c.ty c.loc) ])) ] else s :: after in
  List.rev !before @ convert (first @ rest)

(* A list that is_type(x, T) or narrow(T, x) found to be a T, in a local of their own (Context.Hidden.asked): the function has it as it has an
   argument, until it returns. Where it does not keep it,

       had = False
       try: ...; if had: give_back(from, v)
                 v = <DynTo back>(x); from = x; had = True; ...
       finally: if had: give_back(from, v) *)
let given_back_at_end (b : stmt list) =
  let asked = ref [] and steps = ref false in
  List.iter (iter_stmt (fun (s : stmt) -> match s.s with Yield _ -> steps := true | _ -> ())) b;
  let note (s : stmt) = match s.s with
    | Assign (v, x) when Semantic.Context.Hidden.is_asked v.vname && conversion x <> None && flat x.ty -> asked := (v, x) :: !asked
    | _ -> () in
  List.iter (iter_stmt note) b;
  Rewrite.iter_exprs (fun x -> match x.e with Comp (ss, _) -> List.iter (iter_stmt note) ss | _ -> ()) b;
  if !asked = [] || !steps then None
  else begin
    let uses = G.of_body b in
    let lent = List.filter_map (fun (v, x) ->
        let u = uses.of_made x in
        match (if u.returned then LKeep else G.lent ~until:true ~seen:uses.other_code u) with
        | (LBack | LHold | LRead) as l -> Some ((v : var), (x, l))
        | _ -> None) !asked in
    (* (a local that one of its conversions keeps is kept) *)
    let lent = List.filter (fun ((v : var), _) -> List.for_all (fun ((w : var), x) -> w.vid <> v.vid || List.exists (fun (_, (y, _)) -> y == x) lent) !asked) lent in
    if lent = [] then None else Some lent
  end

let body (cx : Rewrite.ctx) (b : stmt list) =
  let any = ref false in
  Rewrite.iter_exprs (fun x -> if conversion x <> None then any := true) b;
  if not !any then b
  else begin
    cx.changed <- true;
    locals := 0;
    let uses = G.of_body b in
    let changes (y : expr) = Semantic.Levels.expr_level y <> Pure || Semantic.Effects.expr_raises y <> [] in
    (* the arguments of a call as they are lent; and whether it needs statements of its own *)
    let lents ~boxed callee args = List.mapi (fun i (y : expr) -> match conversion y with
        | None -> if within y then Some (of_argument ~boxed callee i y) else None
        | Some (t, from) -> Some (of_source t from (of_argument ~boxed callee i y))) args in
    (* (one that is only read beside one that is changed may be the same list: that one is converted first, and is the typed one then) *)
    let own ~boxed callee args =
      let ls = lents ~boxed callee args in
      let rec changed_after = function
        | Some _ :: rest, _ :: ys -> List.exists changes ys || changed_after (rest, ys)
        | None :: rest, _ :: ys -> changed_after (rest, ys)
        | _ -> false in
      (ls, List.exists (function Some (LBack | LHold) -> true | _ -> false) ls || changed_after (ls, args)) in
    let user = function Builtin _ -> false | _ -> true in
    let apply ls args = List.map2 (fun l y -> match l with Some l -> all_lent y l | None -> y) ls args in
    let until_end = Option.value (given_back_at_end b) ~default:[] in
    let holders = Hashtbl.create 4 in
    List.iter (fun ((v : var), (x, l)) ->
        if l <> LRead && not (Hashtbl.mem holders v.vid) then Hashtbl.replace holders v.vid (v, new_local x "had" TBool, new_local x "from" TAny, x.loc)) until_end;
    let give ((v : var), had, from, loc) =
      Rewrite.stmt_at loc (If (mk (Local had) TBool loc, [ give_back loc (mk (Local from) TAny loc) (mk (Local v) v.vty loc) ], [])) in
    (* (the conversions themselves as they are, for [apply] and [lending]) *)
    let rec kept_children (y : expr) = match y.e with
      | ListLit xs when within y -> { y with e = ListLit (List.map kept_children xs) }
      | TupleLit xs when within y -> { y with e = TupleLit (List.map kept_children xs) }
      | _ -> if conversion y <> None then Rewrite.map_children expr block y else expr y
    and expr (x : expr) : expr = match x.e with
      | Call (Builtin { bk = AnyBox | Dyn "reflist"; _ }, [ _ ], _) -> Rewrite.map_children (call ~boxed:true) block x
      | _ -> call ~boxed:false x
    and call ~boxed (x : expr) : expr =
      match x.e with
      | Call (callee, args, order) when user callee && List.exists converts args ->
        let ls, own = own ~boxed callee args in
        let args = List.map2 (fun l y -> if l = None then expr y else kept_children y) ls args in
        if not own then { x with e = Call (callee, apply ls args, order) }
        else if x.ty = TNone then
          (* (its None is used: no place for the statements) *)
          { x with e = Call (callee, apply (List.map (Option.map (function LBack | LHold -> LKeep | l -> l)) ls) args, order) }
        else begin
          let r = new_local x "gives" x.ty in
          let ss = lending x callee args order ls (fun call -> Rewrite.stmt_at x.loc (Assign (r, call))) in
          (* (a local of its own beside the try, in whose block the result is) *)
          let out = new_local x "gave" x.ty in
          { x with e = Comp (ss @ [ Rewrite.stmt_at x.loc (Assign (out, mk (Local r) x.ty x.loc)) ], out) }
        end
      | _ ->
        let y = Rewrite.map_children expr block x in
        (match conversion x with
         | Some (t, from) -> with_lent y (of_source t from (G.lent ~until:false ~seen:false (uses.of_made x)))
         | None -> y)
    and block b = List.concat_map stmt b
    and stmt (s : stmt) = match s.s with
      | Assign (v, x) when Semantic.Context.Hidden.is_asked v.vname && conversion x <> None && not (List.exists (fun (_, (y, _)) -> y == x) until_end) ->
        [ { s with s = Assign (v, Rewrite.map_children expr block x) } ]   (* (kept) *)
      | Assign (v, x) when List.exists (fun (_, (y, l)) -> y == x && l = LRead) until_end -> [ { s with s = Assign (v, with_lent x LRead) } ]
      | Assign (v, x) when List.exists (fun (_, (y, _)) -> y == x) until_end ->
        let _, had, from, loc as h = Hashtbl.find holders v.vid in
        let l = snd (snd (List.find (fun (_, (y, _)) -> y == x) until_end)) in
        let _, source = Option.get (conversion x) in
        let at k = Rewrite.stmt_at loc k in
        [ give h; at (Assign (had, mk (Bool false) TBool loc)); { s with s = Assign (v, with_lent x l) }; at (Assign (from, source)); at (Assign (had, mk (Bool true) TBool loc)) ]
      | ExprStmt ({ e = Call (callee, args, order); ty = TNone; _ } as x) when user callee && List.exists converts args && snd (own ~boxed:true callee args) ->
        let ls = lents ~boxed:true callee args in
        let args = List.map2 (fun l y -> if l = None then expr y else kept_children y) ls args in
        lending x callee args order ls (fun call -> Rewrite.stmt_at s.sloc (ExprStmt call))
      | ExprStmt x -> [ { s with s = ExprStmt (call ~boxed:true x) } ]   (* (nobody has what it gives) *)
      | _ -> [ Rewrite.map_stmt expr block s ] in
    let b = block b in
    if Hashtbl.length holders = 0 then b
    else
      let hs = Hashtbl.fold (fun _ h l -> h :: l) holders [] in
      let hs = List.sort (fun ((v : var), _, _, _) ((w : var), _, _, _) -> compare v.vid w.vid) hs in
      let _, _, _, loc = List.hd hs in
      let none loc = Semantic.Builtin_facts.call AnyBox TAny loc [ mk None_ TNone loc ] in
      List.concat_map (fun (_, had, from, loc) -> [ Rewrite.stmt_at loc (Assign (had, mk (Bool false) TBool loc)); Rewrite.stmt_at loc (Assign (from, none loc)) ]) hs @ [ Rewrite.stmt_at loc (Try (b, [], [], List.map give hs)) ]
  end

(* -- the changes of typed code's list by dynamic code ------------------------------------------

   A list that a conversion made for typed code to keep is marked as a copy of dynamic code's (dynamic.hpp, CopyType).
   Where a dynamic module changes a typed list, or gives it to a function that does, the runtime looks at the mark first
   (own_list): the change would not reach the other list, a TypeError. Not where the list is one that the
   function made itself, nor in a program that converts no list; typed modules' code is as it was. *)

(* whether some list of the program may be such a copy; and what holds only lists that the program's code made where
   it stored them: fields, by their names, and module variables *)
let copies = ref false
let given_fields : (string, unit) Hashtbl.t = Hashtbl.create 32 and any_field = ref false
let given_vars : (int, unit) Hashtbl.t = Hashtbl.create 32
(* the attributes and the methods that take a typed list, whether a function does, and whether a typed list holds lists *)
let list_attrs : (string, unit) Hashtbl.t = Hashtbl.create 32 and list_methods : (string, unit) Hashtbl.t = Hashtbl.create 32
let list_params = ref false and nested = ref false
(* ... and whether dynamic code may have a typed dict whose values hold lists (d[k] = [x], d.setdefault(k, []).append(x)) *)
let dict_lists = ref false
let rec typed_lists (t : ty) = match t with
  | TList e -> e <> TAny
  | TOptional t | TMaybe t | TTupleOf t | TDict (_, t) -> typed_lists t
  | TUnion ts | TTuple ts -> List.exists typed_lists ts
  | _ -> false
let rec takes_list (t : ty) = match t with
  | TList TAny -> false
  | TDict (_, v) -> if typed_lists v then dict_lists := true; false
  | TList e -> if G.holds_list e then nested := true; true
  | TOptional t | TMaybe t | TTupleOf t -> takes_list t
  | TUnion ts | TTuple ts -> List.fold_left (fun found t -> takes_list t || found) false ts
  | _ -> false
let taken (p : program) =
  let params (ps : param list) = List.fold_left (fun found (p : param) -> takes_list p.pty || found) false ps in
  List.iter (fun (f : func) -> ignore (takes_list f.fsig.ret); if params f.fsig.params then list_params := true) (program_funcs p);
  List.iter (fun (m : meth) ->
      ignore (takes_list m.msig.ret);
      if params m.msig.params then begin
        list_params := true;
        Hashtbl.replace list_methods m.mname ();
        Hashtbl.replace list_attrs m.mname ()   (* (a property's setter) *)
      end) (program_meths p);
  List.iter (fun (c : cls) ->
      List.iter (fun (f : field) -> if takes_list f.fty then Hashtbl.replace list_attrs f.fname ()) c.fields;
      List.iter (fun (f : field) -> if takes_list f.fty then list_params := true) c.dfields) (program_classes p)

let prepare (p : program) =
  copies := false; any_field := false; list_params := false; nested := false; dict_lists := !Semantic.Front.loaded <> None;
  Hashtbl.reset given_fields; Hashtbl.reset given_vars; Hashtbl.reset list_attrs; Hashtbl.reset list_methods;
  if Hashtbl.length Semantic.Types.dynamic_mods > 0 then begin
    taken p;
    let look (x : expr) = match x.e with
      | Call (Builtin { bk = Dyn "reflist" | AnyBox; _ }, [ y ], _) when (match y.ty with TDict _ | TOptional (TDict _) -> true | _ -> false) -> ignore (takes_list y.ty)
      | Call (Builtin { bk = Dyn "reflist"; _ }, [ y ], _) -> ignore (takes_list y.ty)
      | Call (Builtin { bk = Dyn spec; _ }, _, _) ->
        if not (G.only_reads spec) then copies := true;
        (match String.index_opt spec ':' with
         | Some i when String.sub spec 0 i = "setattr" -> Hashtbl.replace given_fields (String.sub spec (i + 1) (String.length spec - i - 1)) ()
         | _ -> if spec = "builtin:setattr" || spec = "setattr" then any_field := true)
      | Call (Builtin { bk = Reflect _; _ }, _, _) -> any_field := true
      | _ -> if conversion x <> None then copies := true in
    let store (s : stmt) = match s.s with
      | SetField (_, _, f, x) -> if not (Semantic.Types.fresh x) then Hashtbl.replace given_fields f.fname ()
      | Assign (v, x) when Semantic.Types.fresh x -> ignore v
      | _ -> List.iter (fun (v : var) -> if v.vglobal <> None then Hashtbl.replace given_vars v.vid ()) (Rewrite.written s) in
    let body b = Rewrite.iter_exprs (fun x -> look x; match x.e with Comp (b, _) -> List.iter (iter_stmt store) b | _ -> ()) b; List.iter (iter_stmt store) b in
    List.iter (fun (f : func) -> body f.body) (program_funcs p);
    List.iter (fun (m : meth) -> body m.mbody) (program_meths p);
    (* (a dataclass's __init__ stores what it is given) *)
    List.iter (fun (c : cls) -> List.iter (fun (f : field) -> Hashtbl.replace given_fields f.fname ()) c.dfields) (program_classes p)
  end

let typed_list (x : expr) = match x.ty with TList TAny -> false | TList _ -> true | _ -> false

(* a field or a module variable that holds only lists the program's code made there *)
let made_place (x : expr) = match x.e with
  | Field (_, c, f) -> not (!any_field || Hashtbl.mem given_fields f.fname) && Hashtbl.mem Semantic.Types.dynamic_mods c.cmod
  | Local v -> v.vglobal <> None && not (Hashtbl.mem given_vars v.vid)
  | _ -> false

(* the locals of a body that hold only lists made in it *)
let made_locals (b : stmt list) =
  let from = Hashtbl.create 16 and other = Hashtbl.create 16 in
  List.iter (iter_stmt (fun (s : stmt) -> match s.s with
      | Assign (v, x) when Rewrite.plain v && (Semantic.Types.fresh x || made_place x) -> Hashtbl.replace from v.vid ()
      | _ -> List.iter (fun (v : var) -> Hashtbl.replace other v.vid ()) (Rewrite.written s))) b;
  Rewrite.iter_exprs (fun x -> match x.e with
      | Closure f -> List.iter (fun (v : var) -> Hashtbl.replace other v.vid ()) f.captures
      | _ -> ()) b;
  fun (v : var) -> Hashtbl.mem from v.vid && not (Hashtbl.mem other v.vid)

(* read again with the same value and no effect *)
let rec read_again (x : expr) = match x.e with
  | Local _ | Self -> true
  | Field (o, c, _) -> not c.value && read_again o
  | _ -> false

let owned (cx : Rewrite.ctx) (b : stmt list) =
  if not (!copies && Hashtbl.mem Semantic.Types.dynamic_mods !cur_mod) then b
  else begin
    let made = made_locals b in
    let asked (x : expr) = typed_list x && not (Semantic.Types.fresh x || made_place x) && (match x.e with Local v -> not (made v) | _ -> true) in
    let ask (x : expr) =
      cx.changed <- true;
      let info = Semantic.Builtin_facts.(runtime ~fails:true ~allocates:nothing ~level:Ordered ~escape:ArgsPrinted (CFunc "snakehead::dyn::own_list")) in
      Rewrite.stmt_at x.loc (ExprStmt (Semantic.Builtin_facts.call_rt info TNone x.loc [ x ])) in
    (* the list asked about where it is evaluated *)
    let within (x : expr) =
      if not (asked x) then x
      else begin
        let v = new_local x "own" x.ty in
        let l = mk (Local v) x.ty x.loc in
        { x with e = Comp ([ Rewrite.stmt_at x.loc (Assign (v, x)); ask l ], v) }
      end in
    let changes (b : builtin) = b.info.writes_receiver && (match b.bk with Dyn _ -> false | _ -> true) in
    let args callee xs = match summaries callee with
      | None -> xs
      | Some (ss, first) ->
        List.mapi (fun i (x : expr) ->
            if asked x && List.exists (fun (s : G.summary) -> i + first < Array.length s.uses && s.uses.(i + first).changed) ss then within x else x) xs in
    (* the locals already asked about, on every way to where the walk is, and not assigned since: a list is a copy
       from the time it is made, or never *)
    let known : (int, unit) Hashtbl.t = Hashtbl.create 8 in
    let forget ss = List.iter (iter_stmt (fun s -> List.iter (fun (v : var) -> Hashtbl.remove known v.vid) (Rewrite.written s))) ss in
    let kept_after f = let was = Hashtbl.copy known in let y = f () in Hashtbl.reset known; Hashtbl.iter (Hashtbl.replace known) was; y in
    let knows (x : expr) = match x.e with Local v -> Hashtbl.mem known v.vid | _ -> false in
    let ask_once (x : expr) =
      if knows x then []
      else begin
        (match x.e with Local v when Rewrite.plain v -> Hashtbl.replace known v.vid () | _ -> ());
        [ ask x ]
      end in
    let within x = if knows x then x else within x in
    let once l = asked l && read_again l in
    let self (v : var) at = mk (Local v) v.vty at in
    (* what a loop's body changes at each turn, of the locals it does not assign: asked about before it *)
    let every_turn (turn : var option) (b : stmt list) =
      let assigned = Hashtbl.create 8 in
      Option.iter (fun (v : var) -> Hashtbl.replace assigned v.vid ()) turn;   (* (the loop's own variable) *)
      List.iter (iter_stmt (fun s -> List.iter (fun (v : var) -> Hashtbl.replace assigned v.vid ()) (Rewrite.written s))) b;
      let rec of_block b = List.concat_map (fun (s : stmt) -> match s.s with
          | ExprStmt { e = Call (Builtin b, l :: _, _); _ } when changes b -> [ l ]
          | SetIndex (l, _, _) | AugIndex (l, _, _, _) -> [ l ]
          | ForRange (_, _, _, _, b) | ForList (_, _, b) | ForIter (_, _, b) | While (_, b) -> of_block b
          | _ -> []) b in
      List.filter (fun (l : expr) -> match l.e with Local v -> Rewrite.plain v && asked l && not (Hashtbl.mem assigned v.vid) | _ -> false) (of_block b) in
    let rec expr (x : expr) : expr =
      let y = Rewrite.map_children expr (fun b -> kept_after (fun () -> block b)) x in
      match y.e with
      | Call (Builtin b, l :: xs, order) when changes b -> { y with e = Call (Builtin b, within l :: xs, order) }
      | Call ((Func _ | Generic _ | Method _ | GenericMethod _ | Super _ | Ctor _) as c, xs, order) -> { y with e = Call (c, args c xs, order) }
      | _ -> y
    and block b = List.concat_map stmt b
    and stmt (s : stmt) =
      let plain () = [ Rewrite.map_stmt expr (fun b -> kept_after (fun () -> block b)) s ] in
      (* (a statement of its own where the list can be read twice: what is known of the list stays known) *)
      let out = match s.s with
        | ExprStmt ({ e = Call (Builtin b, l :: xs, order); _ } as x) when changes b && once l ->
          let before = ask_once l in before @ [ { s with s = ExprStmt { x with e = Call (Builtin b, l :: List.map expr xs, order) } } ]
        | SetIndex (l, i, x) when once l -> let before = ask_once l in before @ [ { s with s = SetIndex (l, expr i, expr x) } ]
        | AugIndex (l, i, op, x) when once l -> let before = ask_once l in before @ [ { s with s = AugIndex (l, expr i, op, expr x) } ]
        | SetIndex (l, i, x) when asked l -> let l = within (expr l) in let i = expr i in [ { s with s = SetIndex (l, i, expr x) } ]
        | AugIndex (l, i, op, x) when asked l -> let l = within (expr l) in let i = expr i in [ { s with s = AugIndex (l, i, op, expr x) } ]
        | AugLocal (v, _, _) when asked (self v s.sloc) -> let before = ask_once (self v s.sloc) in before @ plain ()
        | AugField (o, c, f, _, _) when once (mk (Field (o, c, f)) f.fty s.sloc) -> ask (mk (Field (o, c, f)) f.fty s.sloc) :: plain ()
        | ForRange (_, _, _, _, b) | ForList (_, _, b) | ForIter (_, _, b) | While (_, b) ->
          let turn = match s.s with ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> Some v | _ -> None in
          let before = List.concat_map (fun l -> ask_once { l with loc = s.sloc }) (every_turn turn b) in
          forget [ s ];
          before @ plain ()
        | _ -> plain () in
      forget [ s ];
      (match s.s with
       | AugLocal (v, _, _) when typed_list (self v s.sloc) && asked (self v s.sloc) && Rewrite.plain v -> Hashtbl.replace known v.vid ()   (* (the same list) *)
       | _ -> ());
      out in
    locals := 1000;   (* (apart from the names of [body]) *)
    let after = block b in
    if cx.changed then after else b
  end

(* -- a list that an operation of dynamic code is given and nobody else has ----------------------

   h.xs = [1], rows.append([2]), f([3]) of a value f: the runtime converts the list, if typed code takes one there, and
   would mark both. The operation's argument says that there is one list only (dynamic.hpp, hand), and what is around
   it that it has ended. *)

(* How many levels of lists [x] is that nobody else has: 0, it may be one that is held; 1, the list, not those in it.
   [comps]: the same of what the comprehensions of the body append. *)
let all_levels = 100
let no_list (x : expr) = match x.ty with TInt | TFloat | TBool | TStr | TBytes | TNone -> true | _ -> false
let rec levels comps (x : expr) = match x.e with
  | _ when (match x.ty with TList (TInt | TFloat | TBool | TStr | TBytes) -> Semantic.Types.fresh x | _ -> false) -> all_levels
  | Call (Builtin { bk = AnyBox | Dyn "boxlist"; _ }, [ y ], _) -> levels comps y
  | ListLit xs -> min all_levels (1 + List.fold_left (fun n y -> min n (item_levels comps y)) all_levels xs)
  | Comp (_, v) | Local v when Semantic.Context.Hidden.is_comp v.vname && (match v.vty with TList _ -> true | _ -> false) ->
    min all_levels (1 + Option.value ~default:0 (Hashtbl.find_opt comps v.vid))
  (* (the items more than once; a __rmul__ of the program that gives a list it holds is not thought of) *)
  | Call (Builtin { bk = Dyn "mul"; _ }, [ l; _ ], _) -> min 1 (levels comps l)
  | IfExp (_, a, b) -> min (levels comps a) (levels comps b)
  | Call (Builtin { bk = Dyn ("builtin:list" | "builtin:sorted"); _ }, _, _) -> 1
  | _ -> 0
and scalar (x : expr) = no_list x || match x.e with Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> scalar y | _ -> false
and item_levels comps y = if scalar y then all_levels else levels comps y
let comp_levels (b : stmt list) =
  let comps = Hashtbl.create 8 in
  Rewrite.iter_exprs (fun x -> match x.e with
      | Call (Builtin { info = { bcall = CMethod "append"; _ }; _ }, [ { e = Local v; _ }; y ], _) when Semantic.Context.Hidden.is_comp v.vname ->
        let n = item_levels comps y in
        Hashtbl.replace comps v.vid (match Hashtbl.find_opt comps v.vid with Some m -> min m n | None -> n)
      | _ -> ()) b;
  comps
(* no operation that converts a list, but in code that it calls *)
let rec no_operation (x : expr) = match x.e with
  | Local _ | Self | Int _ | Float _ | Str _ | Bytes _ | Bool _ | None_ | Const _ -> true
  | Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> no_operation y
  | Call (Builtin { bk = Dyn spec; _ }, [ y ], _) -> String.starts_with ~prefix:"getattr:" spec && no_operation y
  | _ -> false
(* The arguments of the operation that may be such lists, by their positions, and how they are given (to_dicts: only what is put in
   a dict, whatever types the program has) *)
let handed ~to_dicts comps spec (args : expr list) order =
  let op, name = match String.index_opt spec ':' with
    | Some i -> (String.sub spec 0 i, String.sub spec (i + 1) (String.length spec - i - 1))
    | None -> (spec, "") in
  let name, keys = match String.index_opt name '/' with
    | Some i -> (String.sub name 0 i, String.sub name i (String.length name - i))
    | None -> (name, "") in
  let n = List.length args in
  let from first = List.filteri (fun i _ -> i >= first) (List.mapi (fun i x -> (i, x)) args) in
  let each first = List.filter_map (fun (i, x) -> if scalar x then None else match levels comps x with 0 -> None | l -> Some (i, l)) (from first) in
  let rec before i j = function k :: rest -> k = i || (k <> j && before i j rest) | [] -> i < j in
  let before i j = before i j order in
  let whole () = match levels comps (List.nth args (n - 1)) with
    | l when l > 1 && List.for_all (fun (i, x) -> i = n - 1 || no_operation x || before i (n - 1)) (from 0) -> [ (n - 1, 1 - l) ]
    | _ -> [] in
  if String.contains keys '*' then []
  else match op with
    | "callmethod" when !dict_lists && name = "setdefault" && n = 3 -> each 2
    | "setitem" when !dict_lists -> each 2
    | _ when to_dicts -> []
    | "setattr" when Hashtbl.mem list_attrs name -> each 1
    | "builtin" when name = "setattr" && Hashtbl.length list_attrs > 0 -> each 2
    | "call" when !list_params -> each 1
    | "callmethod" when !nested && name = "extend" && n = 2 -> whole ()
    | "callmethod" when Hashtbl.mem list_methods name || (!nested && List.mem name [ "append"; "insert"; "__setitem__" ]) -> each 1
    | "setitem" when !nested -> each 2
    | ("iadd" | "setslice") when !nested -> whole ()
    | _ -> []

let handing (cx : Rewrite.ctx) (b : stmt list) =
  (* (in a module that is loaded, whose program's types are not known here, and in a typed module, which has few such operations, only what is
     put in a dict) *)
  let to_dicts = !Semantic.Front.loaded <> None || not (Hashtbl.mem Semantic.Types.dynamic_mods !cur_mod) in
  if not !copies || (to_dicts && not !dict_lists) then b
  else begin
    let call name loc args =
      let info = Semantic.Builtin_facts.(runtime ~allocates:nothing ~level:Ordered ~escape:ArgsPassed (CFunc name)) in
      Semantic.Builtin_facts.call_rt info TAny loc args in
    let comps = comp_levels b in
    let over (x : expr) = call "snakehead::dyn::handed_over" x.loc [ x ] in
    (* (beside a list that is held, each of the others: [ys, [3]]) *)
    let rec hand n (y : expr) =
      let rec items (y : expr) = match y.e with
        | Call (Builtin { bk = AnyBox; _ } as b, [ l ], o) -> { y with e = Call (b, [ items l ], o) }
        | ListLit xs -> { y with e = ListLit (List.map (fun x -> if scalar x then x else match levels comps x with 0 -> x | l -> hand l x) xs) }
        | _ -> y in
      let y = if n = 1 then items y else y in
      call "snakehead::dyn::hand" y.loc [ y; mk (Int (Int64.of_int n)) TInt y.loc ] in
    let given (x : expr) = match x.e with
      | Call (Builtin ({ bk = Dyn spec; _ } as b), args, order) -> (
        match handed ~to_dicts comps spec args order with
        | [] -> None
        | hs ->
          cx.changed <- true;
          let args = List.mapi (fun i (y : expr) -> match List.assoc_opt i hs with
              | Some levels -> hand levels y
              | None -> y) args in
          Some { x with e = Call (Builtin b, args, order) })
      | _ -> None in
    let rec expr (x : expr) : expr =
      let y = Rewrite.map_children expr block x in
      match given y with Some y when y.ty = TAny -> over y | _ -> y
    and block b = List.concat_map stmt b
    and stmt (s : stmt) = match s.s with
      | ExprStmt ({ ty = TNone; e = Call (Builtin { bk = Dyn _; _ }, _, _); _ } as x) -> (
        let y = Rewrite.map_children expr block x in
        match given y with
        | Some y ->
          let none = Semantic.Builtin_facts.call AnyBox TAny x.loc [ mk None_ TNone x.loc ] in
          [ { s with s = ExprStmt y }; Rewrite.stmt_at s.sloc (ExprStmt (over none)) ]
        | None -> [ { s with s = ExprStmt y } ])
      | _ -> [ Rewrite.map_stmt expr block s ] in
    let after = block b in
    if cx.changed then after else b
  end

let rewrite : Rewrite.t = { name = "lend"; body }
let hand : Rewrite.t = { name = "hand"; body = handing }
let own : Rewrite.t = { name = "own"; body = owned }
