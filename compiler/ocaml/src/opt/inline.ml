(* SPDX-License-Identifier: MIT *)
(* inline: a small function that calls nothing, in the place of a call of it, before the analyses that the back end reads:
   so the test for its exception, its frame and what the caller could not know of it go, which the C++ compiler, that
   inlines it too (Semantic.Small), cannot take out.

       x = self.get(r, c)       becomes       $in_1 = <the statements of get, `return e` as $in_1 = e>; x = $in_1

   Which: one that begins no activation (Effects.leaves), of at most Small.limit expressions and statements, called by
   its name alone (no virtual method, no value), of the same module. It counts no depth, so nothing changes of where a
   RecursionError comes; the caller counts as before (Effects.leaf_as_written). Each argument is evaluated once, in
   the call's order, into a name of its own; a constant, self and a local that the function does not assign are read
   where they are used. The lines of what is put in say the function, the line in it and the call's line (Ast.take_in),
   and a traceback has both entries.

   Lemma (a call is its body). The body's statements run on names of its own with the values the parameters have; a leaf
   has no loop, no try and no nested function, so each way through it ends at its end, a `return` or a `raise`, and what
   follows an `if` with a `return` in it can be put into the other branch. Preconditions: no `return` leaves such an `if` on
   one of several ways of a branch (what follows would be there twice). *)

open Hir
open Rewrite
module A = Syntax.Ast
module E = Semantic.Effects

(* What a call names, where its code is known: the key, the parameters and the body, what it gives, its name and line, its module *)
type callee = { key : string; params : var list; self : cls option; code : stmt list; ret : ty; shown : string; at : loc; md : string }

(* [leaf] false: one that begins an activation too *)
let of_call ?(leaf = true) =
  let fits key = (not leaf) || Hashtbl.mem E.leaves key in
  function
  | Func f when f.extern = None && f.generator = None && f.mono = [] && f.fast.type_params = [] && f.captures = [] && f.captures_self = None
                && not (Semantic.Names.is_made f.name) && fits (func_key f) ->
    Some { key = func_key f; params = List.map (fun (p : param) -> p.pvar) f.fsig.params; self = None; code = f.body; ret = f.fsig.ret;
           shown = f.name; at = f.floc_; md = f.fmod }
  | (Method m | Super m) as c when (not m.mvirtual || (match c with Super _ -> true | _ -> false)) && m.mhost = None && m.mmono = [] && m.mast.type_params = [] && m.mcls.tparams = []
                                   && m.mcls.origin = None && not (is_class_level m) && not m.mcls.value && m.mcls.ckind = CKPlain
                                   && fits (meth_key m) ->
    Some { key = meth_key m; params = List.map (fun (p : param) -> p.pvar) m.msig.params; self = Some m.mcls; code = m.mbody; ret = m.msig.ret;
           shown = shown_method m; at = m.mloc; md = m.mcls.cmod }
  | _ -> None

(* The expressions and statements of a body, those of what goes into it counted in it, as Small counts them; but a raise is
   counted too, where Small has none: what goes with it is the test and the lines, not the exception's making alone *)
let most = Semantic.Small.limit and a_call = Semantic.Small.call_size and a_raise = 8
let sizes : (string, int) Hashtbl.t = Hashtbl.create 64   (* Lifetime: one program (Opt.run) *)
let rec size (c : callee) =
  match Hashtbl.find_opt sizes c.key with
  | Some n -> n
  | None ->
    let n = ref 0 in
    List.iter (iter_stmt (fun s ->
        n := !n + (match s.s with Raise _ -> a_raise | _ -> 1);
        List.iter (iter_expr (fun x ->
            n := !n + 1 + (match x.e with
                | Call (k, _, _) -> (match of_call k with Some d -> let m = size d in if m <= most then m else a_call | None -> 0)
                | _ -> 0))) (stmt_exprs s))) c.code;
    Hashtbl.replace sizes c.key !n;
    !n

(* -- a body that ends at its end ---------------------------------------------------------- *)

let rec returns (s : stmt) = match s.s with Return _ -> true | If (_, a, b) -> List.exists returns a || List.exists returns b | _ -> false

let rec ends (b : stmt list) = match List.rev b with
  | { s = Return _ | Raise _; _ } :: _ -> true
  | { s = If (_, a, b); _ } :: _ -> ends a && ends b
  | _ -> false

(* The body with [give] for each `return`; [falls]: what its end without one is *)
let rec tail ~give ~falls (b : stmt list) = match b with
  | [] -> falls ()
  | { s = Return x; sloc; _ } :: _ -> give sloc x
  | ({ s = Raise _; _ } as s) :: _ -> [ s ]
  | ({ s = If (c, a, b); _ } as s) :: rest when returns s ->
    let go = tail ~give ~falls in
    let some = function [] -> [ stmt_at s.sloc Pass ] | b -> b in
    if rest = [] || (ends a && ends b) then [ { s with s = If (c, some (go a), go b) } ]
    else if ends a then [ { s with s = If (c, some (go a), go (b @ rest)) } ]
    else if ends b then [ { s with s = If (c, some (go (a @ rest)), go b) } ]
    else refuse "it returns from one of several ways through a branch"
  | s :: rest -> s :: tail ~give ~falls rest

(* -- the names and places of what is put in ----------------------------------------------- *)

(* The number of what is put into the body at hand: its names are its own *)
let count = ref 0

let new_local (base : string) ty =
  let base = if Semantic.Names.is_hidden base then String.sub base 1 (String.length base - 1) else base in
  Semantic.Context.new_var (taken_in_name !count base) ty

(* The places of the callee's code, called from line [from] *)
let places (c : callee) from =
  let site = { A.callee = Syntax.Redefined.written_name (Option.value (Syntax.Ctxmgr.source_name c.shown c.at.line) ~default:c.shown);
               def_line = c.at.line; library = Semantic.Stdmods.is_std_module c.md; from } in
  let line = A.take_in site and inner = Hashtbl.create 4 in
  let rec go l =
    if l <= 0 then l
    else match A.taken_from l with
      | None -> if l < c.at.line || l - c.at.line >= A.lines_apart then refuse "it is too long"; line l
      | Some (t, own) ->   (* what was put into it before *)
        let known = match Hashtbl.find_opt inner t with
          | Some f -> f
          | None -> let f = A.take_in { t with from = go t.from } in Hashtbl.replace inner t f; f in
        known own in
  fun (l : loc) -> { l with line = go l.line; end_line = go l.end_line }

(* A type whose value a name may hold beside another *)
let held t = Semantic.Guards.copyable t

(* What may stand where a parameter is read. (An Enum's member or None compared with another is no code the checker makes) *)
let bare (x : expr) = match x.e with
  | Int _ | Float _ | Str _ | Bool _ -> (match x.ty with TInt | TFloat | TStr | TBool -> true | _ -> false)
  | Self -> true
  | Local v -> plain v && not (Hashtbl.mem Semantic.Defassign.maybe_unbound (v.vid, x.loc))
  | _ -> false

(* The short way of a function that calls itself: the test it begins with, whether the way is where it holds, and what runs then *)
type short = { test : expr; holds : bool; way : stmt list }

(* A function that calls itself, whose body begins with a test of its parameters, with statements before it at most that call
   nothing, and one side of it calls nothing: that side *)
let short_of ~params (body : stmt list) =
  let leaf b = E.begins_nothing ~known:(fun k -> of_call k <> None) b in
  let rec go before = function
    | { s = If (test, a, b); _ } :: rest ->
      (* (where statements stand before it, it is asked before them: it reads parameters alone, which they do not write) *)
      let reads_params = ref true in
      iter_expr (fun y -> match y.e with
          | Local v -> if not (List.memq v params) || not (plain v) || writes v before then reads_params := false
          | Int _ | Float _ | Str _ | Bool _ | None_ | Compare _ | IsNone _ | Not _ | And _ | Or _ | Truth _ -> ()
          | Self | Field _ -> if before <> [] then reads_params := false
          | _ -> reads_params := false) test;
      let way side = List.rev before @ (if ends side then side else side @ rest) in
      if not !reads_params || E.expr_raises test <> [] || E.expr_fails test then None
      else (match leaf (way a), leaf (way b) with
          | true, false -> Some { test; holds = true; way = way a }
          | false, true -> Some { test; holds = false; way = way b }
          | _ -> None)
    | s :: rest when leaf [ s ] && not (returns s) -> go (s :: before) rest
    | _ -> None in
  go [] body

(* Whether one more activation has room (snakehead::quick_room): it counts none, and where there is no room the call is made, and
   raises RecursionError as it did *)
let room loc =
  let info = { bcall = CFunc "snakehead::quick_room"; bfails = false; balloc = None; bwaits = false; level = Pure; writes_receiver = false; args_escape = ArgsPrinted } in
  mk (Call (Builtin { bk = Runtime; info }, [ mk (Int 1L) TInt loc ], [ 0 ])) TBool loc

(* The statements that a call becomes, and what gives its value, if it is asked for ([value]). [short]: only that way of the function
   is put there, and the call stays for the others *)
let expand ?short ?(inner = Fun.id) (c : callee) (x : expr) args order ~value : stmt list * expr option =
  if size c > most then refuse "%s is not small" c.shown;
  if c.md <> !cur_mod then refuse "%s is another module's" c.shown;
  if value && (x.ty = TNone || not (equal_ty x.ty c.ret) || not (held x.ty)) then refuse "its value is kept in no name";
  incr count;
  let place = places c x.loc.line in
  let args = Array.of_list args and names = Hashtbl.create 8 in
  let own = Option.map (fun k -> TClass k) c.self in
  let params = Array.of_list ((match own with Some _ -> [ None ] | None -> []) @ List.map Option.some c.params) in
  if Array.length params <> Array.length args then refuse "its arguments are not its parameters";
  let self = ref None and before = ref [] in
  let ty i = match params.(i) with Some (v : var) -> v.vty | None -> Option.get own in
  Array.iteri (fun i (a : expr) -> if a.ty = TNone || not (held (ty i)) then refuse "an argument is kept in no name") args;
  let written_by_another (v : var) i =
    let found = ref false in
    Array.iteri (fun j a -> if j <> i && writes v [ stmt_at a.loc (ExprStmt a) ] then found := true) args;
    !found in
  let positions = List.mapi (fun i _ -> i) (Array.to_list args) in
  let order = if List.sort compare order = positions then order else positions in
  (* a parameter read as another type than its own, by a test of it *)
  let narrowed (v : var) =
    let found = ref false in
    iter_exprs (fun y -> match y.e with Local w when w.vid = v.vid && not (equal_ty y.ty v.vty) -> found := true | _ -> ()) c.code;
    !found in
  let given = ref [] in   (* (one name for two parameters: `a == b` would be a test of a name with itself) *)
  let twice (a : expr) =
    let k = match a.e with Self -> 0 | Local v -> v.vid | _ -> -1 in
    let had = k >= 0 && List.mem k !given in
    given := k :: !given; had in
  List.iter (fun i ->
      let a = args.(i) in
      let kept = match params.(i) with
        | Some v -> plain v && not (writes v c.code) && not (narrowed v && (match a.e with Local _ | Self -> false | _ -> true))
        | None -> true in
      let same = equal_ty a.ty (ty i) && (match a.e with Local v -> equal_ty v.vty a.ty && not (written_by_another v i) | _ -> true) in
      let a =
        if kept && same && bare a && not (twice a) then a
        else begin
          let v = new_local (match params.(i) with Some v -> v.vname | None -> "self") (ty i) in
          before := stmt_at (if a.loc.line > 0 then a.loc else x.loc) (Assign (v, a)) :: !before;   (* (at its own line: a call's error is told there) *)
          mk (Local v) v.vty a.loc
        end in
      match params.(i) with Some v -> Hashtbl.replace names v.vid a | None -> self := Some a) order;
  let var (v : var) =
    if v.vglobal <> None then v
    else match Hashtbl.find_opt names v.vid with
      | Some { e = Local w; _ } -> w
      | Some _ -> refuse "it assigns a parameter"
      | None ->
        if not (plain v) then refuse "a name of it is shared";
        let w = new_local v.vname v.vty in
        Hashtbl.replace names v.vid (mk (Local w) w.vty x.loc);
        w in
  let rec expr (y : expr) =
    let loc = place y.loc in
    match y.e with
    | Local v when Hashtbl.mem Semantic.Defassign.maybe_unbound (v.vid, y.loc) -> refuse "a name of it may be unbound"
    | Local v when v.vglobal = None ->
      ignore (if Hashtbl.mem names v.vid then v else var v);
      let a = Hashtbl.find names v.vid in
      (match a.e with Local w -> { y with e = Local w; loc } | _ -> { a with loc })
    | Self -> { (Option.get !self) with loc }
    | Call (Ctor (k, site), xs, o) ->
      let fresh = fresh_site () in
      Option.iter (Hashtbl.replace exception_sites fresh) (Hashtbl.find_opt exception_sites site);
      { y with e = Call (Ctor (k, fresh), List.map expr xs, o); loc }
    | Comp (b, v) -> let b = block b in { y with e = Comp (b, var v); loc }
    | _ -> { (map_children expr block y) with loc }
  and block b = List.concat_map stmt b
  and stmt (s : stmt) =
    let s' = map_stmt expr block { s with sloc = place s.sloc } in
    match s'.s with
    | Assign (v, y) -> [ { s' with s = Assign (var v, y) } ]
    | AugLocal (v, op, y) -> [ { s' with s = AugLocal (var v, op, y) } ]
    | Unpack (vs, y) -> [ { s' with s = Unpack (List.map var vs, y) } ]
    | Pass -> []
    | SuperInit | BaseInit _ | While _ | ForRange _ | ForList _ | ForIter _ | Try _ | With _ | Yield _ | YieldFrom _ | Await _ -> refuse "it is no plain code"
    | _ -> [ s' ] in
  let code = inner (block c.code) in
  (* [made] where the short way is taken, and the call with the arguments' names elsewhere; [set] keeps its value *)
  let or_call made set = match short with
    | None -> made
    | Some s ->
      let test = if s.holds then expr s.test else mk (Not (expr s.test)) TBool x.loc in
      let test = { test with loc = x.loc } in
      let args = List.mapi (fun i (a : expr) ->
          let kept = match params.(i) with Some (v : var) -> Hashtbl.find names v.vid | None -> Option.get !self in
          { kept with loc = a.loc }) (Array.to_list args) in
      let call = match x.e with Call (k, _, _) -> { x with e = Call (k, args, positions) } | _ -> assert false in
      let made = if made = [] then [ stmt_at x.loc Pass ] else made in
      [ stmt_at x.loc (If (mk (And [ test; room x.loc ]) TBool x.loc, made, [ set call ])) ] in
  let none () = [] in
  let made, given =
    if value then
      match code with
      (* (what may raise keeps a statement, whose place a test after it has) *)
      | [ { s = Return (Some y); _ } ] when short = None && !before = [] && equal_ty y.ty x.ty && E.expr_raises y = [] && not (E.expr_fails y) && not (text_raises y) -> ([], Some y)
      | _ ->
        let res = new_local "result" x.ty in
        let give at = function Some y -> [ stmt_at at (Assign (res, y)) ] | None -> refuse "it ends without a value" in
        let made = tail ~give ~falls:(fun () -> refuse "it may end without a return") code in
        (* the ways that end with the value, and those that raise *)
        let rec ways b = match List.rev b with
          | { s = Raise _; _ } :: _ -> (false, true)
          | { s = If (_, a, b); _ } :: _ -> let g, r = ways a and g', r' = ways b in (g || g', r || r')
          | _ -> (true, false) in
        let set v y = stmt_at x.loc (Assign (v, y)) and read v = mk (Local v) x.ty x.loc in
        (match ways made with
         | false, _ -> refuse "it always raises"
         | true, false -> (or_call made (set res), Some (read res))
         | true, true ->
           (* (a name that one branch alone sets is that block's, unless a statement after it reads it) *)
           let out = new_local "value" x.ty in
           (or_call made (set res) @ [ set out (read res) ], Some (read out)))
    else
      let give at = function Some (y : expr) when not (bare y) -> [ stmt_at at (ExprStmt y) ] | _ -> [] in
      (or_call (tail ~give ~falls:none code) (fun call -> stmt_at x.loc (ExprStmt call)), None) in
  (List.rev !before @ made, given)

(* Whether the code reads or writes an array's item: a loop over a range that calls such a method has a copy of its own, with
   the method in place and the tests of its items before the loop (Lowering.Quick), which knows the call and not its statements *)
let of_arrays (c : callee) =
  let array (l : expr) = match l.ty with TArray _ -> true | _ -> false in
  let found = ref false in
  iter_exprs (fun x -> match x.e with Index (l, _) when array l -> found := true | _ -> ()) c.code;
  !found || List.exists (exists_stmt (fun s -> match s.s with SetIndex (l, _, _) | AugIndex (l, _, _, _) -> array l | _ -> false)) c.code

let body (cx : Rewrite.ctx) (b : stmt list) =
  count := 0;
  let owner = !Rewrite.owner in
  (* (an object whose fields its __init__ still sets: which are set is followed in __init__ alone) *)
  let making = List.exists (fun n -> String.ends_with ~suffix:n owner) [ ".__init__"; ".__post_init__"; ".__new__" ] in
  let what (c : callee) = "the call of " ^ c.shown in
  (* (a module's top: which of its variables are assigned is followed there, not in the functions it calls) *)
  let top = String.starts_with ~prefix:"f:" owner && (match String.split_on_char ':' owner with _ :: _ :: n :: _ -> Semantic.Names.is_made n | _ -> false) in
  let names_global (c : callee) =
    let found = ref false in
    let is (v : var) = if v.vglobal <> None then found := true in
    iter_exprs (fun x -> match x.e with Local v -> is v | _ -> ()) c.code;
    List.iter (iter_stmt (fun s -> List.iter is (written s))) c.code;
    !found in
  (* the short way of the function whose body this is, where it calls itself *)
  let found = ref None in
  let itself callee =
    match of_call ~leaf:false callee with
    | Some c when c.key = owner && not making && not top && not (Hashtbl.mem E.leaves owner) ->
      let s = match !found with Some s -> s | None -> let s = short_of ~params:c.params b in found := Some s; s in
      Option.map (fun (s : short) -> (s, { c with key = c.key ^ "#short"; code = s.way })) s
    | _ -> None in
  let known callee (args : expr list) = match of_call callee with
    | Some c when top && names_global c -> None
    | Some c when making && (match args with { e = Self; _ } :: _ -> true | _ -> false) -> ignore c; None
    | c -> c in
  (* what an overload's test asks of a call (Lexpr): the call itself *)
  let of_a_call f = String.starts_with ~prefix:"snakehead::overload_" f in
  let looping = ref false in
  let rec expr (x : expr) =
    match x.e with
    | Call (Builtin { info = { bcall = CFunc f; _ }; _ }, _, _) when of_a_call f -> map_children (map_children expr block) block x
    | _ -> value (map_children expr block x)
  and value (x : expr) =
    match x.e with
    | Call (callee, args, order) when x.ty <> TNone -> (
      match known callee args with
      | None -> (
        match itself callee with
        | None -> x
        | Some (short, c) ->
          candidate cx ~at:x.loc ~what:("the short way of " ^ c.shown) ~keep:x (fun () ->
              match expand ~short ~inner:block c x args order ~value:true with
              | made, Some { e = Local v; _ } -> { x with e = Comp (made, v) }
              | _ -> assert false))
      | Some c ->
        candidate cx ~at:x.loc ~what:(what c) ~keep:x (fun () ->
            if !looping && of_arrays c then refuse "the loop's quick copy has it";
            match expand c x args order ~value:true with
            | [], Some y -> expr y
            | made, Some { e = Local v; _ } -> { x with e = Comp (block made, v) }
            | _ -> assert false))
    | _ -> x
  and block b = List.concat_map stmt b
  and stmt (s : stmt) =
    match s.s with
    | ExprStmt ({ e = Call (callee, args, order); _ } as x) when known callee args <> None ->
      let c = Option.get (known callee args) in
      let args = List.map expr args in
      let x = { x with e = Call (callee, args, order) } in
      candidate cx ~at:x.loc ~what:(what c) ~keep:[ { s with s = ExprStmt x } ] (fun () ->
          if !looping && of_arrays c then refuse "the loop's quick copy has it";
          match block (fst (expand c x args order ~value:false)) with
          | [] -> [ { s with s = Pass } ]
          | made -> made)
    | ExprStmt ({ e = Call (callee, args, order); _ } as x) when itself callee <> None ->
      let short, c = Option.get (itself callee) in
      let args = List.map expr args in
      let x = { x with e = Call (callee, args, order) } in
      candidate cx ~at:x.loc ~what:("the short way of " ^ c.shown) ~keep:[ { s with s = ExprStmt x } ] (fun () ->
          fst (expand ~short ~inner:block c x args order ~value:false))
    | ForRange (v, a, b, step, inner) ->
      let a = expr a in
      let b = expr b in
      let outer = !looping in
      looping := true;
      let inner = Fun.protect ~finally:(fun () -> looping := outer) (fun () -> block inner) in
      [ { s with s = ForRange (v, a, b, step, inner) } ]
    | _ -> [ map_stmt expr block s ] in
  let after = block b in
  if cx.changed && not (Hashtbl.mem E.leaf_as_written owner) then Hashtbl.replace E.leaf_as_written owner (Hashtbl.mem E.leaves owner);
  after

let rewrite = { name = "inline"; body }
