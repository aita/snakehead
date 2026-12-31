(* SPDX-License-Identifier: MIT *)
(* simplify: conditions that are constants, and statements no path reaches.

   Lemma (constant condition). `if True: A else: B` runs A and nothing else, `while False: A` nothing:
   the constant reads nothing and raises nothing. Precondition: what is dropped holds no yield
   (a generator is suspended where its yields are) and no nested function (its definition is listed
   with the module's, and lowered with what it captures).

   Lemma (dead statement). After a return, raise, break or continue no statement of the same block
   runs. The same precondition. A comprehension's own block is left whole: its last statements may
   be all that declares the local it gives.

   Lemma (a test of bytes that are there). The test the checker writes before a word of bytes is read or
   written (Semantic.Struct_expand) compares ints with `<=`. Where their ranges show each comparison to
   hold, the branch it guards runs always. The operands compute on locals, constants and lengths: they
   have no effect and raise nothing.

   Lemma (names never read). `a, b = x` of dynamic code, where each name is assigned again, or the function ends, before it
   is read, is the test that x has two values. The names are the function's own, in no closure and unbound at no read.
   Precondition: no yield in the function, and the statement is in no `try` or `with`, whose handlers a raise may reach
   between two statements.

   With threads: what is dropped never ran, and what is left reads what it read. *)

open Hir
open Rewrite

let removable (b : stmt list) =
  if Semantic.Cpp_shape.has_yield b then refuse "what it drops holds a yield";
  let closure = ref false in
  iter_exprs (fun x -> match x.e with Closure _ -> closure := true | _ -> ()) b;
  if !closure then refuse "what it drops holds a nested function"

(* The module variables [b] assigns stay declared: the C++ declares one, and its flag, by the assignments of the
   module's top (Decls.module_vars), and a function may read it. [all]: also one the top leaves assigned at its end,
   which another statement assigns unless the end is never reached. *)
let keeps_variables ~all (b : stmt list) =
  let check (v : var) = if v.vglobal <> None && (all || v.vmaybe) then refuse "what it drops assigns a module variable" in
  List.iter (iter_stmt (fun (s : stmt) -> List.iter check (binds s))) b

let leaves (s : stmt) = match s.s with Return _ | Raise _ | Break | Continue -> true | _ -> false

let body cx (b : stmt list) =
  let holding x = [ stmt_at x.loc (ExprStmt x) ] in
  let rec expr (x : expr) =
    let x = map_children expr (block ~comp:true) x in
    let drops ys = List.iter (fun y -> removable (holding y)) ys in
    match x.e with
    | Not { e = Bool b; _ } -> candidate cx ~at:x.loc ~what:"a constant condition" ~keep:x (fun () -> { x with e = Bool (not b) })
    | Truth ({ e = Bool _; _ } as y) -> candidate cx ~at:x.loc ~what:"a constant condition" ~keep:x (fun () -> y)
    | IfExp ({ e = Bool c; _ }, a, b) when equal_ty a.ty x.ty && equal_ty b.ty x.ty ->
      candidate cx ~at:x.loc ~what:"a constant condition" ~keep:x (fun () -> drops [ (if c then b else a) ]; if c then a else b)
    | (And ys | Or ys) when x.ty = TBool && List.exists (fun (y : expr) -> match y.e with Bool _ -> true | _ -> false) ys ->
      (* a constant that decides ends the test; one that does not is no test *)
      let decides = match x.e with Or _ -> true | _ -> false in
      let rec go = function
        | [] -> ([], [])
        | ({ e = Bool b; _ } as y) :: rest -> if b = decides then ([ y ], rest) else go rest
        | y :: rest -> let kept, dropped = go rest in (y :: kept, dropped) in
      let kept, dropped = go ys in
      if List.length kept = List.length ys then x
      else
        candidate cx ~at:x.loc ~what:"a constant condition" ~keep:x (fun () ->
            drops dropped;
            match kept with
            | [] -> { x with e = Bool (not decides) }
            | [ y ] -> y
            | ys -> { x with e = (match x.e with Or _ -> Or ys | _ -> And ys) })
    | _ -> x
  and block ?(comp = false) (b : stmt list) =
    let after = List.concat_map stmt b in
    let after = if comp || !Fuse_prints.for_vm then after else items after in
    let after = if comp then after else live after in
    if after = [] && b <> [] then [ stmt_at (List.hd b).sloc Pass ] else after
  (* `o[k] op= v` of dynamic code, which the checker writes as three statements, by a v that is there already *)
  and items = function
    | ({ s = Assign (item, { e = Call (Builtin { bk = Dyn "getitem"; _ }, [ o; k ], _); _ }); _ } as s)
      :: ({ s = Assign (item', { e = Call (Builtin { bk = Dyn op; _ }, [ { e = Local i1; _ }; v ], _); _ }); _ } as s2)
      :: ({ s = ExprStmt { e = Call (Builtin { bk = Dyn "setitem"; _ }, [ o'; k'; { e = Local i2; _ } ], _); _ }; _ } as s3) :: rest
      when item.vid = item'.vid && item.vid = i1.vid && item.vid = i2.vid && Semantic.Names.is_hidden item.vname && plain item
           && same_place o o' && same_place k k' && there v
           && (match List.assoc_opt op Semantic.Dynamic.ops with Some n -> n >= List.assoc "iadd" Semantic.Dynamic.ops | None -> false)
           && not (List.exists (exists_stmt (fun s -> mentions item [ s ] > 0)) rest) ->
      let n = List.assoc op Semantic.Dynamic.ops in
      candidate cx ~at:s.sloc ~what:"an item changed by a value" ~keep:(s :: s2 :: s3 :: items rest) (fun () ->
          { s with s = ExprStmt (Semantic.Builtin_facts.call (Dyn (Printf.sprintf "builtin:aug_item+%d" n)) TNone s.sloc [ o; k; v ]) } :: items rest)
    (* ... of an object whose type is known, of a class of the library that has a method for it: Counter *)
    | ({ s = Assign (item, { e = Call (Method m, [ ({ e = Local _; ty = TClass c; _ } as o); k ], _); _ }); _ } as s)
      :: ({ s = Assign (item', { e = Call (Builtin { bk = Dyn "iadd"; _ }, [ { e = Local i1; _ }; v ], _); _ }); _ } as s2)
      :: ({ s = ExprStmt { e = Call (Method m', [ o'; k'; { e = Local i2; _ } ], _); _ }; _ } as s3) :: rest
      when m.mname = "__getitem__" && m'.mname = "__setitem__" && find_method c "_snk_bump" <> None
           && item.vid = item'.vid && item.vid = i1.vid && item.vid = i2.vid && Semantic.Names.is_hidden item.vname && plain item
           && same_place o o' && same_place k k' && there v
           && not (List.exists (exists_stmt (fun s -> mentions item [ s ] > 0)) rest) ->
      candidate cx ~at:s.sloc ~what:"an item changed by a value" ~keep:(s :: s2 :: s3 :: items rest) (fun () ->
          let spec = Printf.sprintf "builtin:aug_item+%d" (List.assoc "iadd" Semantic.Dynamic.ops) in
          { s with s = ExprStmt (Semantic.Builtin_facts.call (Dyn spec) TNone s.sloc [ Semantic.Builtin_facts.call AnyBox TAny o.loc [ o ]; k; v ]) } :: items rest)
    | s :: rest -> s :: items rest
    | [] -> []
  (* the same local or constant, which nothing between two reads changes; a value that is there: reading it runs nothing *)
  and same_place (x : expr) (y : expr) = match x.e, y.e with
    | Local v, Local w -> v.vid = w.vid && (plain v || v.boxed)
    | Call (Builtin { bk = AnyBox; _ }, [ x ], _), Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> there x && same_place x y
    | Int a, Int b -> a = b
    | Str a, Str b -> a = b
    | Bool a, Bool b -> a = b
    | None_, None_ -> true
    | _ -> false
  and there (x : expr) = match x.e with
    | Local v -> plain v
    | Int _ | Str _ | Bool _ | None_ | Float _ -> true
    | Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> there y
    | _ -> false
  (* the statements of a block some path reaches *)
  and live = function
    | s :: (next :: _ as rest) when leaves s ->
      candidate cx ~at:next.sloc ~what:"statements after a jump" ~keep:(s :: rest) (fun () -> removable rest; keeps_variables ~all:true rest; [ s ])
    | s :: rest -> s :: live rest
    | [] -> []
  and stmt (s : stmt) =
    match s.s with
    | If ({ e = And cs; _ }, a, b) when Semantic.Struct_expand.slow_path b && List.for_all holds cs ->
      candidate cx ~at:s.sloc ~what:"a test of bytes that are there" ~keep:(plainly s) (fun () -> removable b; block a)
    | _ -> plainly s
  (* a comparison the ranges of its sides answer *)
  and holds (c : expr) =
    match c.e with
    | Compare (Syntax.Ast.LtE, x, y) when x.ty = TInt && y.ty = TInt -> Semantic.Effects.always_le x y
    | _ -> false
  and plainly (s : stmt) =
    let s = map_stmt expr (fun b -> block b) s in
    match s.s with
    | If ({ e = Bool c; _ }, a, b) ->
      candidate cx ~at:s.sloc ~what:"a constant condition" ~keep:[ s ] (fun () ->
          let dropped = if c then b else a in
          removable dropped;
          keeps_variables ~all:false dropped;
          if c then a else b)
    | While ({ e = Bool false; _ }, b) -> candidate cx ~at:s.sloc ~what:"a constant condition" ~keep:[ s ] (fun () -> removable b; keeps_variables ~all:false b; [])
    | _ -> [ s ] in
  block b

module Vars = Set.Make (Int)

(* The unpackings whose names nothing reads (the last lemma): what is read later, from the end of the body on *)
let unread cx (b : stmt list) =
  let unpacks (s : stmt) = match s.s with
    | Unpack (_, { e = Call (Builtin { bk = Dyn op; _ }, _, _); _ }) -> String.starts_with ~prefix:"unpack:" op && not (String.contains op '*')
    | _ -> false in
  if not (List.exists (exists_stmt unpacks) b) || Semantic.Cpp_shape.has_yield b then b
  else begin
    let captured = ref Vars.empty in
    iter_exprs (fun x -> match x.e with Closure f -> List.iter (fun (v : var) -> captured := Vars.add v.vid !captured) f.captures | _ -> ()) b;
    let of_vars vs = Vars.of_list (List.map (fun (v : var) -> v.vid) vs) in
    (* (a comprehension's own names among them: more than is read, never less) *)
    let reads_in (b : stmt list) =
      let out = ref Vars.empty in
      let add (v : var) = out := Vars.add v.vid !out in
      iter_exprs (fun x -> match x.e with
          | Local v | Comp (_, v) -> add v
          | Closure f -> List.iter add f.captures
          | _ -> ()) b;
      List.iter (iter_stmt (fun (s : stmt) -> match s.s with
          | AugLocal (v, _, _) | Raise (_, Some v) -> add v
          | Try (_, hs, _, _) -> List.iter (fun h -> Option.iter add h.hvar; Option.iter add h.hunbind) hs
          | _ -> ())) b;
      !out in
    let reads xs = reads_in (List.map (fun (x : expr) -> stmt_at x.loc (ExprStmt x)) xs) in
    (* the block rewritten where [write], and what it reads of what came before it; [after]: what is read after it, [out] after
       the loop around it, [again] at that loop's next round *)
    let rec block ~write ~out ~again (b : stmt list) after =
      List.fold_right (fun s (rest, after) ->
          let s, before = stmt ~write ~out ~again s after in
          (s :: rest, before)) b ([], after)
    and stmt ~write ~out ~again (s : stmt) after =
      let ( + ) = Vars.union in
      let loop target xs body =
        let into round = Vars.diff (snd (block ~write:false ~out:after ~again:round body round)) target in
        let rec settle round = let next = round + into round in if Vars.equal next round then round else settle next in
        let round = settle after in
        (fst (block ~write ~out:after ~again:round body round), round + reads xs) in
      match s.s with
      | Unpack (vs, x) ->
        let own = List.for_all (fun (v : var) -> plain v && not (Vars.mem v.vid !captured) && not (Vars.mem v.vid after)) vs in
        let s = if write && own && unpacks s
          then candidate cx ~at:s.sloc ~what:"names never read" ~keep:s (fun () -> { s with s = ExprStmt { x with ty = TAny } }) else s in
        (s, Vars.diff after (of_vars vs) + reads [ x ])
      | Assign (v, x) -> (s, Vars.remove v.vid after + reads [ x ])
      | If (c, a, b) ->
        let a, x = block ~write ~out ~again a after in
        let b, y = block ~write ~out ~again b after in
        ({ s with s = If (c, a, b) }, x + y + reads [ c ])
      | While (c, b) -> let b, before = loop Vars.empty [ c ] ([ stmt_at c.loc (ExprStmt c) ] @ b) in
        ({ s with s = While (c, List.tl b) }, before)
      | ForRange (v, x, y, step, b) -> let b, before = loop (of_vars [ v ]) [ x; y ] b in ({ s with s = ForRange (v, x, y, step, b) }, before)
      | ForList (v, x, b) -> let b, before = loop (of_vars [ v ]) [ x ] b in ({ s with s = ForList (v, x, b) }, before)
      | ForIter (v, x, b) -> let b, before = loop (of_vars [ v ]) [ x ] b in ({ s with s = ForIter (v, x, b) }, before)
      | Break -> (s, out)
      | Continue -> (s, again)
      | Return x | Raise (x, None) -> (s, reads (Option.to_list x))
      | _ -> (s, after + out + again + reads_in [ s ]) in
    fst (block ~write:true ~out:Vars.empty ~again:Vars.empty b Vars.empty)
  end

(* `for pair in zip(a[:-1], a[1:]): d[pair] op= v` of dynamic code, where the pair is read for its items or as the key of a changed item
   alone, and the loop does nothing more: it is lent one pair again and again, and reads the lists where they are (snakehead::dyn::loop_pairs).
   Lemma: no other place has the pair, so nobody sees its items change; and code of the program's runs in the loop only within the change of an
   item, which copies the key and what is left of the lists before it (before_own_code). *)
let lent_pairs cx (b : stmt list) =
  let rec there (x : expr) = match x.e with
    | Local v -> plain v
    | Int _ | Float _ | Str _ | Bool _ | None_ -> true
    | Neg y | Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> there y
    | _ -> false in
  let none loc = Semantic.Builtin_facts.call AnyBox TAny loc [ { e = None_; ty = TNone; loc } ] in
  let left_out (x : expr) = match x.e with Call (Builtin { bk = AnyBox; _ }, [ { e = None_; _ } ], _) -> true | _ -> false in
  let part (x : expr) = match x.e with
    | Call (Builtin { bk = Dyn "getslice"; _ }, [ _; lo; hi; _ ], _) when left_out lo && left_out hi -> None   (* (a copy of the whole) *)
    | Call (Builtin { bk = Dyn "getslice"; _ }, [ o; lo; hi; step ], _) when there o && there lo && there hi
                                                                         && left_out step -> Some [ o; lo; hi ]
    | _ when there x -> Some [ x; none x.loc; none x.loc ]
    | _ -> None in
  let rec lent (x : expr) = match x.e with
    | Call (Builtin { bk = Dyn "builtin:zip"; _ }, [ x1; x2 ], _) ->
      (match part x1, part x2 with
       | Some a, Some b -> Some (Semantic.Builtin_facts.call (Dyn "builtin:loop_pairs") x.ty x.loc (a @ b))
       | _ -> None)
    | Call ((Builtin { bk = IterOp "borrow" | Dyn "iter"; _ } as c), [ y ], order) -> Option.map (fun y -> { x with e = Call (c, [ y ], order) }) (lent y)
    | _ -> None in
  (* (... of lists that have a type, whose items the pair then has: they are lent as the Anys that the key is made of) *)
  let typed_part (x : expr) =
    let any (y : expr) = Semantic.Builtin_facts.call AnyBox TAny y.loc [ y ] and held (y : expr) = Semantic.Builtin_facts.call (Dyn "reflist") TAny y.loc [ y ] in
    let list (y : expr) = match y.ty with TList (TInt | TStr | TBytes | TFloat) -> there y | _ -> false in
    let bound (y : expr) = match y.e with Int n when Int64.equal n Int64.max_int -> none y.loc | _ -> any y in
    match x.e with
    | Call (Builtin { bk = IterOp "iter"; _ }, [ { e = Call (Builtin { bk = Runtime; info = { bcall = CMethod "slice"; _ } }, [ o; lo; hi ], _); _ } ], _)
      when list o && there lo && there hi && lo.ty = TInt && hi.ty = TInt -> Some [ held o; any lo; bound hi ]
    | Call (Builtin { bk = IterOp "iter"; _ }, [ o ], _) when list o -> Some [ held o; none x.loc; none x.loc ]
    | _ -> None in
  let typed_lent (v : var) (x : expr) = match v.vty, x.e with
    | TTuple [ _; _ ], Call (Builtin { bk = IterOp "zip"; _ }, [ x1; x2 ], _) ->
      (match typed_part x1, typed_part x2 with
       | Some a, Some b ->
         let pairs = Semantic.Builtin_facts.call (Dyn "builtin:loop_pairs") TAny x.loc (a @ b) in
         let iterator = Semantic.Builtin_facts.call (Dyn "iter") (TIter TAny) x.loc [ pairs ] in
         Some (Semantic.Builtin_facts.call (IterOp "borrow") (TIter TAny) x.loc [ iterator ])
       | _ -> None)
    | _ -> None in
  let is_boxed (v : var) (x : expr) = match x.e with Call (Builtin { bk = AnyBox; _ }, [ { e = Local w; _ } ], _) -> w.vid = v.vid | _ -> false in
  let only (body : stmt list) = List.for_all (fun (s : stmt) -> match s.s with
      | ExprStmt { e = Call (Builtin { bk = Dyn op; _ }, args, _); _ } ->
        String.starts_with ~prefix:"builtin:aug_item+" op
        && List.for_all (fun (x : expr) -> there x || (match x.e with Local v -> v.boxed && v.vglobal = None && not v.vmaybe && v.vforward = None | _ -> false)) args
      | _ -> false) body in
  let pairs (s : stmt) = match s.s with
    | ForIter (v, x, body) when plain v && only body -> Option.map (fun x -> (v, x, body)) (lent x)
    | _ -> None in
  let typed_pairs (s : stmt) = match s.s with
    | ForIter (v, x, body) when plain v && only body -> Option.map (fun x -> (v, x, body)) (typed_lent v x)
    | _ -> None in
  let pairs_at s = pairs s <> None || typed_pairs s <> None in
  if !Fuse_prints.for_vm || !Syntax.Threads.on || not (List.exists (exists_stmt pairs_at) b) || Semantic.Cpp_shape.has_yield b then b
  else
    let is (v : var) (x : expr) = match x.e with Local w -> w.vid = v.vid | _ -> false in
    (* the places that only look at it, or give it a value of its own *)
    let looks (v : var) =
      let n = ref 0 in
      List.iter (iter_stmt (fun s -> List.iter (fun (w : var) -> if w.vid = v.vid then incr n) (written s))) b;
      iter_exprs (fun x -> match x.e with
          | Call (Builtin { bk = Dyn "getitem"; _ }, [ o; { e = Call (Builtin { bk = AnyBox; _ }, [ { e = Int _; _ } ], _); _ } ], _) when is v o -> incr n
          | Call (Builtin { bk = Dyn op; _ }, [ _; k; _ ], _) when String.starts_with ~prefix:"builtin:aug_item+" op && is v k -> incr n
          | Call (Builtin { bk = Dyn "unpack:2"; _ }, [ o ], _) when is v o -> incr n
          | _ -> ()) b;
      !n in
    let rec stmt (s : stmt) =
      let s = map_stmt Fun.id (List.map stmt) s in
      match pairs s with
      | Some (v, x, body) ->
        candidate cx ~at:s.sloc ~what:"a loop over pairs" ~keep:s (fun () ->
            if mentions v b <> looks v then refuse "the pair is read in another way";
            { s with s = ForIter (v, x, body) })
      | None ->
        match typed_pairs s with
        | None -> s
        | Some (v, x, body) ->
          candidate cx ~at:s.sloc ~what:"a loop over pairs" ~keep:s (fun () ->
              let boxed = ref 0 in
              iter_exprs (fun x -> if is_boxed v x then incr boxed) body;
              if mentions v b <> !boxed + 1 then refuse "the pair is read in another way";
              let lent = hidden "lent" ~of_:v TAny in
              let rec expr (x : expr) = if is_boxed v x then { x with e = Local lent } else map_children expr Fun.id x in
              { s with s = ForIter (lent, x, List.map (map_stmt expr Fun.id) body) }) in
    List.map stmt b

(* The question that a method asks first of all, where it does nothing more if the answer is no: `if self.on(): ...`, its whole body *)
let asks_first (me : meth) =
  let rec asked (x : expr) = match x.e with
    | Truth y -> asked y
    | Call (Method m, [ { e = Self; _ } ], _) when m.mcls == me.mcls && m.msig.params = [] && m.msig.ret = TBool && not m.mvirtual && m.mhost = None && m.mmono = [] -> Some m
    | _ -> None in
  match me.mbody with
  | [ { s = If (x, _, ([] | [ { s = Pass; _ } ])); _ } ] when me.msig.ret = TNone -> asked x
  | _ -> None

(* `log.debug("...", x)`, a statement: `if log.on(): log.debug("...", x)`, so that a call that is to do nothing makes no tuple of *args and
   no dict of **kwargs for it (stdlib/logging; the lowering has the same of an Any, Known_classes.skipped).
   Lemma: the arguments are locals, constants and displays of those, whose evaluation runs nothing and raises nothing, so it is not missed; the
   question has no parameters and is the first thing that the call does, on the same object; asked twice, it has the same answer, as nothing runs between. *)
let asked_first cx (b : stmt list) =
  let rec there (x : expr) = match x.e with
    | Local v -> (not v.boxed) && not v.vmaybe && v.vforward = None
    | Self | Int _ | Float _ | Str _ | Bool _ | None_ | Const _ -> true
    | TupleLit xs | ListLit xs | Call (Builtin { bk = AnyBox | DictLit; _ }, xs, _) -> List.for_all there xs
    | Widen y -> there y
    | Pack xs -> List.for_all (fun (x, spread) -> not spread && there x) xs
    | _ -> false in
  (* (something is made for the call: without that there is nothing to save, only a second question) *)
  let made (x : expr) = match x.e with TupleLit _ | Pack _ | Call (Builtin { bk = DictLit; _ }, _, _) -> true | _ -> false in
  let question (s : stmt) = match s.s with
    | ExprStmt { e = Call (Method me, (({ e = Local _ | Self; ty = TClass c; _ } as o) :: args), _); _ }
      when List.exists made args && Semantic.Stdmods.is_std_module me.mcls.cmod && not me.mvirtual && me.mmono = [] && me.mhost = None && not c.value ->
      Option.map (fun m -> (o, me, m)) (asks_first me)
    | _ -> None in
  if !Fuse_prints.for_vm || not (List.exists (exists_stmt (fun s -> question s <> None)) b) || Semantic.Cpp_shape.has_yield b then b
  else
    let rec stmt (s : stmt) = match question s, s.s with
      | Some (o, me, m), ExprStmt ({ e = Call (_, args, _); _ } as call) ->
        candidate cx ~at:s.sloc ~what:("a call of " ^ me.mname ^ "()") ~keep:s (fun () ->
            if not (List.for_all there args) then refuse "an argument may do something";
            { s with s = If (mk (Call (Method m, [ o ], [ 0 ])) TBool call.loc, [ s ], []) })
      | _ -> map_stmt Fun.id (List.map stmt) s in
    List.map stmt b

let rewrite = { name = "simplify"; body = (fun cx b -> asked_first cx (lent_pairs cx (unread cx (body cx b)))) }
