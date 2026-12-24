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

let with_lent (x : expr) l = match x.e with
  | Call (Builtin ({ bk = DynTo (t, _); _ } as b), args, order) -> { x with e = Call (Builtin { b with bk = DynTo (t, l) }, args, order) }
  | _ -> x

(* a list no name holds: what makes one, and a display *)
let rec made_here (x : expr) = match x.e with
  | Call (Builtin { bk = Dyn ("builtin:list" | "builtin:sorted" | "boxlist" | "getslice"); _ }, _, _) -> true
  | Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> Semantic.Types.fresh y
  | IfExp (_, a, b) -> made_here a && made_here b
  | ListLit _ -> Semantic.Types.fresh x
  | _ -> false

(* The result of a call: a list that dynamic code made for the caller, or one that it holds. A change of the new one
   does not reach that one, and no error says so (docs/differences.md); a later change of it by dynamic code is one. *)
let result (x : expr) = match x.e with
  | Call (Builtin { bk = Dyn spec; _ }, _, _) -> String.starts_with ~prefix:"call" spec
  | Call ((Func _ | Generic _ | Method _ | GenericMethod _ | Super _), _, _) | CallValue _ -> true
  | _ -> false
let of_source from l =
  if made_here from then LRead else match l with (LRefuse | LBack) when result from -> LKeep | l -> l

(* a value whose list goes back into the one it was made of: its items are no lists themselves *)
let rec flat (t : ty) = match t with
  | TList e -> not (G.holds_list e)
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

let of_argument (callee : callee) i (x : expr) =
  match summaries callee with
  | None -> LRefuse
  | Some (ss, first) ->
    let use = List.fold_left (fun u (s : G.summary) ->
        G.both u (if i + first < Array.length s.uses then s.uses.(i + first) else { kept = true; changed = true })) G.nothing ss in
    let seen = List.exists (fun (s : G.summary) -> s.seen) ss and anys = List.exists (fun (s : G.summary) -> s.anys) ss in
    if use.changed then (if use.kept || seen || anys || not (flat x.ty) then LRefuse else LBack)
    else if use.kept then LKeep
    else if seen then (if flat x.ty then LHold else LKeep)
    else LRead

(* The same for a dict, which has no such mark: the places where typed code changes the copy it is given, for a
   warning each: the file, the place, what is called and the parameter *)
let changed_dicts : (string * loc * string * string) list ref = ref []

let rec is_dict (t : ty) = match t with
  | TDict _ -> true
  | TOptional t | TUnion [ TNone; t ] | TUnion [ t; TNone ] -> is_dict t
  | _ -> false
let rec dict_made_here (x : expr) = match x.e with
  | Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> dict_made_here y
  | Call (Builtin { bk = Dyn ("builtin:dict" | "callmethod:copy") | DictLit; _ }, _, _) -> true
  | IfExp (_, a, b) -> dict_made_here a && dict_made_here b
  | _ -> result x

let note_dicts (callee : callee) args =
  let name = match callee with
    | Func f | Generic (f, _) -> f.name
    | Method m | GenericMethod (m, _) | Super m -> m.mcls.cname ^ "." ^ m.mname
    | Ctor (c, _) -> c.cname
    | _ -> "" in
  match summaries callee with
  | None -> ()
  | Some (ss, first) ->
    List.iteri (fun i (x : expr) -> match x.e with
        | Call (Builtin { bk = DynTo (t, _); _ }, [ from ], _)
          when is_dict t && not (dict_made_here from)
            && List.exists (fun (s : G.summary) -> i + first < Array.length s.uses && s.uses.(i + first).changed) ss ->
          let at = (!Syntax.Diag.file, x.loc, name, ty_name t) in
          if not (List.mem at !changed_dicts) then changed_dicts := at :: !changed_dicts
        | _ -> ()) args

let warn_dicts () =
  let file = !Syntax.Diag.file in
  List.iter (fun (f, loc, name, ty) ->
      Syntax.Diag.file := f;
      Syntax.Diag.warn Syntax.Diag.May_diff loc
        ~hint:"change the dict in dynamic code, or give typed code a dict of its own (dict(d))"
        "%s() may change this dict, and is given a copy of it as a %s: the change does not reach the dict of dynamic code" name ty)
    !changed_dicts;
  Syntax.Diag.file := file;
  changed_dicts := []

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
  (* each argument to a local, in the order they are evaluated in *)
  let given = Array.of_list args and before = ref [] in
  let positions = List.mapi (fun i _ -> i) args in
  let positions = if List.sort compare order = positions then order else positions in
  let from = Array.make (Array.length given) None in
  List.iter (fun i ->
      match List.nth lents i with
      | Some _ ->
        let _, y = Option.get (conversion given.(i)) in
        let s, y = set "from" y in
        before := s :: !before;
        from.(i) <- Some y
      | None -> if not (plain given.(i)) then begin
          let s, y = set "arg" given.(i) in
          before := s :: !before;
          given.(i) <- y
        end) positions;
  (* then the conversions, those that change first: another of the same list is then an error *)
  let lent = List.filter_map (fun i -> Option.map (fun l -> (i, l)) (List.nth lents i)) (List.mapi (fun i _ -> i) args) in
  let first, rest = List.partition (fun (_, l) -> l = LBack) lent in
  let rec convert = function
    | [] -> [ last { x with e = Call (callee, Array.to_list given, List.mapi (fun i _ -> i) args) } ]
    | (i, l) :: rest ->
      let source = Option.get from.(i) in
      let c = match given.(i).e with
        | Call (b, _, o) -> with_lent { (given.(i)) with e = Call (b, [ source ], o) } l
        | _ -> assert false in
      let s, y = set "list" c in
      given.(i) <- y;
      let after = convert rest in
      if l = LBack || l = LHold then [ s; at (Try (after, [], [], [ give_back x.loc source y ])) ] else s :: after in
  List.rev !before @ convert (first @ rest)

let body (cx : Rewrite.ctx) (b : stmt list) =
  Rewrite.iter_exprs (fun x -> match x.e with Call (c, args, _) -> note_dicts c args | _ -> ()) b;
  let any = ref false in
  Rewrite.iter_exprs (fun x -> if conversion x <> None then any := true) b;
  if not !any then b
  else begin
    cx.changed <- true;
    locals := 0;
    let uses = G.of_body b in
    let changes (y : expr) = Semantic.Levels.expr_level y <> Pure || Semantic.Effects.expr_raises y <> [] in
    (* the arguments of a call as they are lent; and whether it needs statements of its own *)
    let lents callee args = List.mapi (fun i (y : expr) -> match conversion y with
        | None -> None
        | Some (_, from) -> Some (of_source from (of_argument callee i y))) args in
    (* (beside a list that is changed: one that is only read must not be the same) *)
    let lents callee args =
      let ls = lents callee args in
      if List.mem (Some LBack) ls then
        List.map2 (fun l (y : expr) -> if l = Some LRead then Some (if flat y.ty then LHold else LKeep) else l) ls args
      else ls in
    let own callee args =
      let ls = lents callee args in
      let rec changed_after = function
        | Some _ :: rest, _ :: ys -> List.exists changes ys || changed_after (rest, ys)
        | None :: rest, _ :: ys -> changed_after (rest, ys)
        | _ -> false in
      (ls, List.exists (function Some (LBack | LHold) -> true | _ -> false) ls || changed_after (ls, args)) in
    let user = function Builtin _ -> false | _ -> true in
    let apply ls args = List.map2 (fun l y -> match l with Some l -> with_lent y l | None -> y) ls args in
    let rec expr (x : expr) : expr =
      match x.e with
      | Call (callee, args, order) when user callee && List.exists (fun y -> conversion y <> None) args ->
        let ls, own = own callee args in
        let args = List.map2 (fun l y -> if l = None then expr y else Rewrite.map_children expr block y) ls args in
        if not own then { x with e = Call (callee, apply ls args, order) }
        else if x.ty = TNone then
          (* (its None is used: no place for the statements) *)
          { x with e = Call (callee, apply (List.map (Option.map (function LBack -> LRefuse | LHold -> LKeep | l -> l)) ls) args, order) }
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
         | Some (_, from) -> with_lent y (of_source from (G.lent ~seen:false (uses.of_made x)))
         | None -> y)
    and block b = List.concat_map stmt b
    and stmt (s : stmt) = match s.s with
      | ExprStmt ({ e = Call (callee, args, order); ty = TNone; _ } as x) when user callee && List.exists (fun y -> conversion y <> None) args && snd (own callee args) ->
        let ls = lents callee args in
        let args = List.map2 (fun l y -> if l = None then expr y else Rewrite.map_children expr block y) ls args in
        lending x callee args order ls (fun call -> Rewrite.stmt_at s.sloc (ExprStmt call))
      | _ -> [ Rewrite.map_stmt expr block s ] in
    block b
  end

let rewrite : Rewrite.t = { name = "lend"; body }
