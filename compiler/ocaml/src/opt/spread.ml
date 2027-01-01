(* SPDX-License-Identifier: MIT *)
(* spread: a loop over a call of one of the standard library's generators (itertools, and a deque's
   iterators) is written out as the loops the generator has, so that no element comes through a call of
   its next(). The body of the loop stands where the generator's `yield` does. functools.reduce(), whose
   loop is its own, is written out where it is called, so that its function may be too.

   Lemma (spreading). Let the generator's one `yield` be a statement, and let nothing else hold the
   generator. Then the caller's body runs exactly while the generator is suspended there, so running
   it in the place of the `yield` keeps the order of all that is seen: what is taken from the
   sources, and when. A `break` or a `return` of the body, or an exception of it, leaves the generator
   suspended for good; it is dropped, and where it holds nothing to close, nothing is seen of that.

   So every source is a list here, whose iterator closes nothing and which a loop over the list
   itself reads as the iterator does: by index, up to the length it has then, so an element the body
   appends is met, and one it removes is not; or it is a call of one of these generators itself (of
   takewhile(), accumulate(), islice()), which the lemma holds of in its turn: the outer generator is the inner one's caller.
   The sources and the other arguments are evaluated once, in their order, before the first element is taken.

   A function is known by the module it is of and its name, of the closed list below, each read for
   this. [given] says that the call is certain to run it: a program that may put another in its
   place (none can yet) is to say no here. *)

open Hir
open Rewrite
module A = Syntax.Ast
module B = Semantic.Builtins

let given_of m = List.mem m [ "itertools"; "functools"; "collections"; "contextlib"; "math" ]
let given (f : func) = given_of f.fmod
let given_class (c : cls) = given_of c.cmod

let int_ n loc = mk (Int n) TInt loc
let bool_ b loc = mk (Bool b) TBool loc
let local (v : var) loc = mk (Local v) v.vty loc
let compare_ op a b = mk (Compare (op, a, b)) TBool a.loc
let not_ (x : expr) = mk (Not x) TBool x.loc
let plus (a : expr) b = mk (Arith (A.Add, a, b)) a.ty a.loc
let len (l : expr) = B.call Len TInt l.loc [ l ]
let set v (x : expr) = stmt_at x.loc (Assign (v, x))
let if_ (c : expr) a b = stmt_at c.loc (If (c, a, b))
let most () = Syntax.Int_mode.max_value ()
(* More than a list holds, and an int that is no big one: where a loop ends that a list's length ends before *)
let past_any () = min (most ()) 0x0FFF_FFFF_FFFF_FFFFL

(* The loops written out so far in the body: a number in the names of each one's own locals, as two loops may have the
   same variable. Lifetime: the rewriting of one body ([body]). *)
let nth = ref 0

(* A maker of the hidden locals of one more generator, for a loop whose variable is [of_] *)
let names (of_ : var) =
  incr nth;
  let n = !nth in
  fun role ty -> hidden (Printf.sprintf "%s%d" role n) ~of_ ty

(* A generator's loop: what is evaluated where it is called, and the loop itself, given the local that takes each
   element, the statements run at its `yield`, and the place. [quiet]: to take an element is seen by nothing, so one
   more may be taken than the program asks for. *)
type loop = { before : stmt list; over : var -> stmt list -> stmt list; quiet : bool }

(* The arguments are evaluated from left to right, as they are held *)
let in_order order = if order <> List.init (List.length order) Fun.id then refuse "its arguments are evaluated in another order"

(* The list a source goes over *)
let list_of (x : expr) =
  match x.e with
  | Call (Builtin { bk = IterOp "iter"; _ }, [ ({ ty = TList _; _ } as l) ], _) -> Some l
  | _ -> (match x.ty with TList _ -> Some x | _ -> None)

(* (with threads: another may make the list shorter between the test of its length and the read of the element, which the
   iterator does as one) *)
let source (x : expr) = match list_of x with
  | Some _ when !Syntax.Threads.on -> refuse "another thread may change the list"
  | Some l -> l
  | None -> refuse "a source is not a list"
let element (l : expr) = match l.ty with TList t -> t | _ -> assert false
let item (l : expr) i = mk (Index (l, i)) (element l) l.loc

(* An `int | None` argument, where its text says which it is *)
let int_or_none (x : expr) =
  match x.e with
  | None_ | ToUnion (_, { e = None_; _ }) -> None
  | ToUnion (_, ({ ty = TInt; _ } as y)) -> Some y
  | _ when x.ty = TInt -> Some x
  | _ -> refuse "an argument may be an int or None"

(* ... and it with another value *)
let with_int (x : expr) (y : expr) = match x.e with ToUnion (i, _) -> { x with e = ToUnion (i, y) } | _ -> y

(* -- the loop's body ---------------------------------------------------------------- *)

(* The loop's body with each `break` of the loop itself made to set [stop] first *)
let rec leaving (stop : var) (b : stmt list) =
  List.concat_map (fun (s : stmt) ->
      match s.s with
      | Break -> [ stmt_at s.sloc (Assign (stop, bool_ true s.sloc)); s ]
      | While _ | ForRange _ | ForList _ | ForIter _ -> [ s ]   (* (its breaks are its own) *)
      | _ -> [ map_stmt Fun.id (leaving stop) s ]) b

let rec breaks (b : stmt list) =
  List.exists (fun (s : stmt) ->
      match s.s with
      | Break -> true
      | While _ | ForRange _ | ForList _ | ForIter _ -> false
      | _ -> List.exists breaks (stmt_blocks s)) b

(* The body [b] in a loop that is in another: what goes before both, [b], and what goes after the inner one, so that
   a `break` of [b] leaves both *)
let both name (b : stmt list) at =
  if breaks b then
    let stop = name "stop" TBool in
    ([ set stop (bool_ false at) ], leaving stop b, [ if_ (local stop at) [ stmt_at at Break ] [] ])
  else ([], b, [])

(* -- the functions given ------------------------------------------------------------ *)

(* A function's call on the values of locals: what holds the function, the call, and the function's value again. A lambda
   whose result is an expression that raises nothing is that expression: nothing sees that it is not called. *)
let calling name role (f : expr) : stmt list * (expr list -> expr) * expr =
  let at = f.loc and result = match f.ty with TFunc (_, r) -> r | _ -> refuse "its function is no function's value" in
  let ordered xs = List.init (List.length xs) Fun.id in
  let positional (g : func) = List.for_all (fun (p : param) -> p.pkind = Positional || p.pkind = PosOnly) g.fsig.params in
  let simple (x : expr) = not (exists_expr (fun x -> match x.e with Comp _ | Closure _ -> true | _ -> false) x) in
  match f.e with
  | Closure ({ body = [ { s = Return (Some x); _ } ]; generator = None; captures_self = None; _ } as g)
    when positional g && List.for_all (fun (p : param) -> plain p.pvar) g.fsig.params && List.for_all plain g.captures && simple x && quiet x ->
    ([], (fun xs ->
         let given = List.map2 (fun (p : param) y -> (p.pvar.vid, y)) g.fsig.params xs in
         let rec here (y : expr) =
           match y.e with
           | Local v when List.mem_assoc v.vid given -> List.assoc v.vid given
           | _ -> { (map_children here Fun.id y) with loc = at } in
         here x), f)
  | FuncRef g when positional g && g.extern = None && List.length g.fsig.params = (match f.ty with TFunc (ps, _) -> List.length ps | _ -> -1) ->
    ([], (fun xs -> mk (Call (Func g, xs, ordered xs)) result at), f)
  | _ ->
    let held = name role f.ty in
    ([ set held f ], (fun xs -> mk (CallValue (local held at, xs, ordered xs)) result at), local held at)

(* Whether a function never raises a StopIteration, by what the analyses found that it raises *)
let never_stops (f : expr) =
  let stop = Semantic.Exceptions.find "StopIteration" in
  match f.e with
  | Closure g | FuncRef g -> g.extern = None && not (List.exists (fun c -> subclass c stop || subclass stop c) g.raises)
  | _ -> false

(* The value of a call that a generator of C makes: a StopIteration it raises is that generator's own end, which a loop
   over it sees as its last element taken. The statements that hold the value, and the value. *)
let asked name (f : expr) (value : expr) at =
  if never_stops f then ([], value)
  else begin
    let held = name "asked" value.ty and stop = Semantic.Exceptions.find "StopIteration" in
    let handler = { htype = stop; hclasses = [ stop ]; hvar = None; hunbind = None; hbody = [ stmt_at at Break ]; hloc = at } in
    ([ stmt_at at (Try ([ set held value ], [ handler ], [], [])) ], local held at)
  end

(* Whether what a test gives is true *)
let truth (x : expr) =
  match x.ty with
  | TBool -> x
  | TInt | TFloat | TStr | TBytes | TList _ -> mk (Truth x) TBool x.loc
  | _ -> refuse "its function gives no bool, number, text or list"

(* -- the generators ----------------------------------------------------------------- *)

(* A list as a source *)
let list name (x : expr) =
  let l = source x in
  let held = name "from" l.ty in
  ({ before = [ stmt_at x.loc (Assign (held, l)) ]; quiet = true;
     over = fun v b -> [ stmt_at x.loc (ForList (v, local held x.loc, b)) ] }, held)

(* chain(l0, l1, ...) *)
let chain name (sources : expr list) at =
  let held = List.mapi (fun i x -> let l = source x in let h = name (Printf.sprintf "from%d_" i) l.ty in (h, set h l)) sources in
  let over v b =
    match List.map fst held with
    | [] -> []
    | [ l ] -> [ stmt_at at (ForList (v, local l at, b)) ]
    | (first :: _) as ls ->
      let k = name "chain" TInt and part = name "part" first.vty in
      let rec pick i = function
        | [] -> assert false
        | [ (l : var) ] -> local l at
        | l :: rest -> mk (IfExp (compare_ A.Eq (local k at) (int_ i at), local l at, pick (Int64.add i 1L) rest)) l.vty at in
      let first, b, last = both name b at in
      first @ [ stmt_at at (ForRange (k, int_ 0L at, int_ (Int64.of_int (List.length ls)) at, 1L,
                                      [ set part (pick 0L ls); stmt_at at (ForList (v, local part at, b)) ] @ last)) ] in
  if held = [] then refuse "it has no source";
  { before = List.map snd held; over; quiet = true }

(* pairwise(l) *)
let pairwise name (x : expr) at =
  let from, l = list name x in
  let t = match l.vty with TList t -> t | _ -> assert false in
  let none = Fuse_prints.some_value at t in
  let over (v : var) b =
    let old = name "old" t and now = name "now" t and first = name "first" TBool in
    [ set first (bool_ true at); set old none ]
    @ from.over now [
      if_ (local first at)
        [ set first (bool_ false at); set old (local now at) ]
        (set v (mk (TupleLit [ local old at; local now at ]) v.vty at) :: set old (local now at) :: b) ] in
  { from with over }

(* count(start, step) *)
let count name start step at =
  let from = name "from" TInt and by = name "by" TInt and n = name "count" TInt in
  let by, held = match step.e with Int _ -> (step, []) | _ -> (local by at, [ set by step ]) in
  { before = set from start :: held; quiet = true;
    over = fun v b ->
      [ set n (local from at);
        stmt_at at (While (bool_ true at, set v (local n at) :: stmt_at at (AugLocal (n, A.Add, by)) :: b)) ] }

(* repeat(x, times). [again]: the call with the values held, which raises where a C integer does not hold the times *)
let repeat name (x : expr) times ~again at =
  let it = name "from" x.ty in
  let one = set it x in
  match int_or_none times with
  | None -> { before = [ one ]; quiet = true; over = fun v b -> [ stmt_at at (While (bool_ true at, set v (local it at) :: b)) ] }
  | Some n ->
    let held = name "times" TInt and k = name "k" TInt in
    let raises = match n.e with
      | Int _ -> []
      | _ ->
        let fits = mk (Chain ([ int_ (Syntax.Int_mode.min_value ()) at; local held at; int_ (most ()) at ], [ A.LtE; A.LtE ])) TBool at in
        [ if_ (not_ fits) [ stmt_at at (ForIter (name "never" x.ty, again [ local it at; with_int times (local held at) ], [])) ] [] ] in
    { before = one :: set held n :: raises; quiet = true;
      over = fun v b -> [ stmt_at at (ForRange (k, int_ 0L at, local held at, 1L, set v (local it at) :: b)) ] }

(* cycle(l): the elements are kept as they are met first, for l may change meanwhile *)
let cycle name (x : expr) at =
  let from, l = list name x in
  let over v b =
    let saved = name "saved" l.vty and first = name "first" TBool and part = name "part" l.vty in
    let before, b, last = both name b at in
    let keep = if_ (local first at) [ stmt_at at (ExprStmt (B.call Append TNone at [ local saved at; local v at ])) ] [] in
    before
    @ [ set saved (mk (ListLit []) l.vty at); set first (bool_ true at); set part (local l at);
        stmt_at at (While (bool_ true at,
                           [ stmt_at at (ForList (v, local part at, keep :: b)) ] @ last
                           @ [ set first (bool_ false at); set part (local saved at);
                               if_ (compare_ A.Eq (len (local saved at)) (int_ 0L at)) [ stmt_at at Break ] [] ])) ] in
  { from with over }

(* takewhile(f, xs) *)
let takewhile name (f : expr) (from : loop) t at =
  let held, call, _ = calling name "test" f in
  let over v b =
    let now = name "now" t in
    let ask, yes = asked name f (call [ local now at ]) at in
    from.over now (ask @ [ if_ (not_ (truth yes)) [ stmt_at at Break ] []; set v (local now at) ] @ b) in
  { before = held @ from.before; over; quiet = false }

(* filter(f, xs) and map(f, xs), whose iterators are the runtime's *)
let filter name (f : expr) (from : loop) t at =
  let held, call, _ = calling name "test" f in
  let over v b =
    let now = name "now" t in
    let ask, yes = asked name f (call [ local now at ]) at in
    from.over now (ask @ [ if_ (truth yes) (set v (local now at) :: b) [] ]) in
  { before = held @ from.before; over; quiet = false }

let map_ name (f : expr) (from : loop) t at =
  let held, call, _ = calling name "made" f in
  let over v b =
    let now = name "now" t in
    let ask, made = asked name f (call [ local now at ]) at in
    from.over now (ask @ (set v made :: b)) in
  { before = held @ from.before; over; quiet = false }

(* zip(l0, l1, ...): each round takes of the lists in their order, and the first that has no more ends it *)
let zip name (sources : expr list) at =
  if sources = [] then refuse "it has no source";
  let held = List.mapi (fun i x -> let l = source x in let h = name (Printf.sprintf "from%d_" i) l.ty in (h, set h l)) sources in
  let over (v : var) b =
    let k = name "k" TInt in
    let taken = List.mapi (fun i ((l : var), _) ->
        let l = local l at in
        let now = name (Printf.sprintf "now%d_" i) (element l) in
        (now, [ if_ (compare_ A.GtE (local k at) (len l)) [ stmt_at at Break ] []; set now (item l (local k at)) ])) held in
    [ stmt_at at (ForRange (k, int_ 0L at, int_ (past_any ()) at, 1L,
                            List.concat_map snd taken @ (set v (mk (TupleLit (List.map (fun (w, _) -> local w at) taken)) v.vty at) :: b))) ] in
  { before = List.map snd held; over; quiet = true }

(* reversed(l): from the length it has where it is made, as long as the place is one of the list's *)
let reversed name (x : expr) at =
  let from, l = list name x in
  let n = name "n" TInt in
  let over v b =
    let k = name "k" TInt and i = name "i" TInt in
    let minus a b = mk (Arith (A.Sub, a, b)) TInt at in
    [ stmt_at at (ForRange (k, int_ 0L at, local n at, 1L,
                            [ set i (minus (minus (local n at) (int_ 1L at)) (local k at));
                              if_ (compare_ A.GtE (local i at) (len (local l at))) [ stmt_at at Break ] [];
                              set v (item (local l at) (local i at)) ] @ b)) ] in
  { before = from.before @ [ set n (len (local l at)) ]; over; quiet = true }

(* The statements that make the total one with one more element *)
let adding name (f : expr) t at =
  match f.e with
  | None_ ->
    (match t with TInt | TFloat -> () | _ -> refuse "its elements are not added as numbers");
    ([], fun total x -> [ set total (plus (local total at) x) ])
  | _ ->
    let held, call, _ = calling name "step" f in
    (held, fun total x -> let ask, made = asked name f (call [ local total at; x ]) at in ask @ [ set total made ])

(* accumulate(xs, f) *)
let accumulate name (from : loop) (f : expr) t at =
  let held, step = adding name f t at in
  let none = Fuse_prints.some_value at t in
  let over v b =
    let total = name "total" t and first = name "first" TBool and now = name "now" t in
    [ set total none; set first (bool_ true at) ]
    @ from.over now
      (if_ (local first at)
         [ set first (bool_ false at); set total (local now at) ]
         (step total (local now at))
       :: set v (local total at) :: b) in
  { before = from.before @ held; over; quiet = from.quiet && f.e = None_ }

(* accumulate(l, f, initial=x): the initial value, then one for each element *)
let accumulate_from name (x : expr) (f : expr) (initial : expr) t at =
  let from, l = list name x in
  let held, step = adding name f t at in
  let start = name "start" t in
  let over v b =
    let total = name "total" t and k = name "k" TInt and now = name "now" t in
    let i = mk (Arith (A.Sub, local k at, int_ 1L at)) TInt at in
    [ set total (local start at);
      stmt_at at (ForRange (k, int_ 0L at, int_ (past_any ()) at, 1L,
                            if_ (compare_ A.Gt (local k at) (int_ 0L at))
                              ([ if_ (compare_ A.Gt (local k at) (len (local l at))) [ stmt_at at Break ] [];
                                 set now (item (local l at) i) ] @ step total (local now at)) []
                            :: set v (local total at) :: b)) ] in
  { before = from.before @ held @ [ set start initial ]; over; quiet = false }

(* islice(xs, start, stop, step). [again]: the call with these limits, which raises where they are none of a slice *)
let islice name (xs : [ `List of expr | `Loop of loop * ty ]) (args : expr list) ~again at =
  let start, stop, step = match List.map int_or_none args with
    | [ stop ] -> (None, stop, None)
    | [ start; stop ] -> (start, stop, None)
    | [ start; stop; step ] -> (start, stop, step)
    | _ -> refuse "it has not one to three limits" in
  let by = match step with
    | None -> 1L
    | Some { e = Int n; _ } when Int64.compare n 1L >= 0 && Int64.compare n 0x7FFF_FFFFL <= 0 -> n
    | Some _ -> refuse "its step is not a small constant" in
  let hold role = function
    | None -> (None, [], [])
    | Some ({ e = Int n; _ } as x) when Int64.compare n 0L >= 0 -> (Some x, [], [])
    | Some x ->
      let h = name role TInt in
      (Some (local h at), [ set h x ], [ mk (Chain ([ int_ 0L at; local h at; int_ (most ()) at ], [ A.LtE; A.LtE ])) TBool at ]) in
  let start, h0, ok0 = hold "start" start in
  let stop, h1, ok1 = hold "stop" stop in
  let from, taken = match xs with
    | `List x -> let from, l = list name x in (from, `List l)
    | `Loop (from, t) -> if not from.quiet then refuse "what its source does is seen"; (from, `Loop t) in
  let held = match args with
    | [ z ] -> [ (z, stop) ]
    | a :: z :: rest -> (a, start) :: (z, stop) :: List.map (fun x -> (x, None)) rest
    | [] -> [] in
  let wrong = again (List.map (fun (x, h) -> Option.fold ~none:x ~some:(with_int x) h) held) in
  let raises = List.map (fun ok -> if_ (not_ ok) [ stmt_at at (ExprStmt wrong) ] []) (ok0 @ ok1) in
  let first = Option.value start ~default:(int_ 0L at) in
  let over v b =
    match taken with
    | `List l ->
      let k = name "k" TInt in
      [ stmt_at at (ForRange (k, first, Option.value stop ~default:(int_ (past_any ()) at), by,
                              if_ (compare_ A.GtE (local k at) (len (local l at))) [ stmt_at at Break ] []
                              :: set v (item (local l at) (local k at)) :: b)) ]
    | `Loop t ->
      let k = name "k" TInt and now = name "now" t and next = name "next" TInt in
      let more n x = stmt_at at (AugLocal (n, A.Add, x)) in
      let limit = match stop with
        | None -> []
        | Some z -> [ if_ (compare_ A.GtE (local k at) z) [ stmt_at at Break ] [] ] in
      let here = set v (local now at) :: b in
      if by = 1L && first.e = Int 0L then set k (int_ 0L at) :: from.over now (limit @ (more k (int_ 1L at) :: here))
      else
        [ set k (int_ 0L at); set next first ]
        @ from.over now (limit @ [ if_ (compare_ A.Eq (local k at) (local next at))
                                     (more k (int_ 1L at) :: more next (int_ by at) :: here)
                                     [ more k (int_ 1L at) ] ]) in
  { before = from.before @ h0 @ h1 @ raises; over; quiet = true }

(* A deque's own iterators, _deque_items and _deque_items_reversed: the state is compared before each element and,
   by the first alone, after the last, and the lists are read anew for each, as reverse() exchanges them and changes no state *)
let deque name (me : meth) (d : expr) ~reversed at =
  let c = match d.ty with TClass c -> c | _ -> refuse "it is not a deque" in
  if me.moverrides <> [] then refuse "a class of the program's has another";
  let field o n =
    match find_field c n with
    | Some f -> mk (Field (o, c, f)) (Semantic.Types.member_ty c f.fty) at
    | None -> refuse "it is not a deque" in
  (* (the statement that raises, as the module has it) *)
  let raises =
    let found = ref None in
    let rec at_ (x : expr) = { (map_children at_ Fun.id x) with loc = at } in
    let within (f : func) = List.iter (iter_stmt (fun (s : stmt) ->
        match s.s with Raise (Some x, None) when !found = None -> found := Some (stmt_at at (Raise (Some (at_ x), None))) | _ -> ())) f.body in
    iter_exprs (fun x -> match x.e with Call ((Func f | Generic (f, _)), _, _) when f.generator <> None -> within f | _ -> ()) me.mbody;
    match !found with Some s -> s | None -> refuse "its iterator is another" in
  let held = name "from" d.ty and state = name "state" TInt in
  let me_ = local held at in
  let over v b =
    let k = name "k" TInt and n = name "n" TInt and i = name "i" TInt and left = name "left" TInt in
    let minus a b = mk (Arith (A.Sub, a, b)) TInt at in
    let l = field me_ "_left" and r = field me_ "_right" in
    let moved = if_ (compare_ A.NotEq (field me_ "_state") (local state at)) [ raises ] [] in
    let ended = if_ (compare_ A.Eq (local k at) (local n at)) [ stmt_at at Break ] [] in
    let place = if reversed then minus (minus (local n at) (int_ 1L at)) (local k at) else local k at in
    [ set n (plus (len l) (len r));
      stmt_at at (ForRange (k, int_ 0L at, plus (local n at) (int_ 1L at), 1L,
                            (if reversed then [ ended; moved ] else [ moved; ended ])
                            @ [ set i place; set left (len l);
                              if_ (compare_ A.Lt (local i at) (local left at))
                                [ set v (item l (minus (minus (local left at) (int_ 1L at)) (local i at))) ]
                                [ set v (item r (minus (local i at) (local left at))) ] ] @ b)) ] in
  { before = [ set held d; set state (field me_ "_state") ]; over; quiet = false }

(* -- which call it is --------------------------------------------------------------- *)

let known = [ "chain"; "pairwise"; "count"; "repeat"; "cycle"; "takewhile"; "accumulate"; "islice" ]

(* The name of the generator a call makes, one of those above *)
let generator (x : expr) =
  match x.e with
  | Call ((Func f | Generic (f, _)), _, _) when given f && f.fmod = "itertools" && List.mem f.name known -> Some f.name
  | Call (Builtin { bk = IterOp ("map" | "filter" as op); _ }, [ _; _ ], _) -> Some op
  | Call (Builtin { bk = IterOp "zip"; _ }, _, _) -> Some "zip"
  | Call (Builtin { bk = IterOp "reversed"; _ }, [ { ty = TList _; _ } ], _) -> Some "reversed"
  | Call (Method { mname = "__iter__" | "__reversed__"; mcls; _ }, [ _ ], _) when given_class mcls && mcls.cname = "deque" -> Some "deque"
  | _ -> None

let item_ty (x : expr) = match x.ty with TIter t | TList t -> t | _ -> refuse "its elements have no one type"

(* The loop of the generator's call [x], for the loop's variable [v] *)
let rec loop (v : var) (x : expr) : loop =
  let name = names v and at = x.loc in
  match x.e with
  | Call (Builtin { bk = IterOp "zip"; _ }, xs, order) -> in_order order; zip name xs at
  | Call (Builtin { bk = IterOp "reversed"; _ }, [ y ], _) -> reversed name y at
  | Call (Builtin { bk = IterOp op; _ }, [ g; y ], order) ->
    in_order order;
    (if op = "map" then map_ else filter) name g (within v y) (item_ty y) at
  | Call (Method me, [ d ], _) -> deque name me d ~reversed:(me.mname = "__reversed__") at
  | Call (((Func f | Generic (f, _)) as callee), args, order) -> (
    in_order order;
    let again xs = mk (Call (callee, xs, order)) x.ty at in
    match (f.name, args) with
    | "chain", [ { e = Pack xs; _ } ] ->
      if List.exists snd xs then refuse "a source is unpacked";
      chain name (List.map fst xs) at
    | "pairwise", [ y ] -> pairwise name y at
    | "count", [ start; step ] -> count name start step at
    | "repeat", [ y; times ] -> repeat name y times ~again at
    | "cycle", [ y ] -> cycle name y at
    | "takewhile", [ g; y ] -> takewhile name g (within v y) (item_ty y) at
    | "accumulate", [ y; g; ({ e = None_ | ToUnion (_, { e = None_; _ }); _ }) ] -> accumulate name (within v y) g (item_ty y) at
    | "accumulate", [ y; g; { e = ToUnion (_, initial); _ } ] when equal_ty initial.ty (item_ty y) -> accumulate_from name y g initial (item_ty y) at
    | "islice", [ y; ({ e = Pack limits; _ } as pack) ] ->
      if List.exists snd limits then refuse "a limit is unpacked";
      let t = item_ty y in
      let none = B.call (IterOp "iter") (TIter t) at [ mk (ListLit []) (TList t) at ] in
      let again xs = again [ none; { pack with e = Pack (List.map (fun x -> (x, false)) xs) } ] in
      islice name (if list_of y <> None then `List y else `Loop (within v y, t)) (List.map fst limits) ~again at
    | _ -> refuse "its arguments are of another form")
  | _ -> refuse "it is no generator's call"

(* A source that is a list, or a generator of these *)
and within v (x : expr) = if list_of x <> None then fst (list (names v) x) else if generator x <> None then loop v x else refuse "a source is not a list"

(* -- reduce ------------------------------------------------------------------------ *)

(* reduce(f, xs, initial): of a list alone the total begins with its first element, or the call raises what it does of none *)
let reduce (x : expr) callee (f : expr) (xs : expr) (args : expr) order =
  in_order order;
  let at = x.loc and t = x.ty in
  let seed = Semantic.Context.new_var (Semantic.Names.hidden "reduced") t in
  let name = names seed in
  let held, call, f = calling name "step" f in
  let total = name "total" t and now = name "now" t in
  let step = set total (call [ local total at; local now at ]) in
  if not (equal_ty (item_ty xs) t) then refuse "its elements are of another type than its result";
  let body = match args.e with
    | Pack [ (initial, false) ] ->
      let from = within seed xs in
      from.before @ [ set total initial ] @ from.over now [ step ]
    | Pack [] ->
      let from, l = list name xs in
      let first = name "first" TBool and l = local l at in
      let none = B.call (IterOp "iter") (TIter t) at [ mk (ListLit []) l.ty at ] in
      let begins = mk (IfExp (compare_ A.Eq (len l) (int_ 0L at), mk (Call (callee, [ f; none; args ], order)) t at, item l (int_ 0L at))) t at in
      from.before
      @ [ set total begins; set first (bool_ true at) ]
      @ from.over now [ if_ (local first at) [ set first (bool_ false at) ] [ step ] ]
    | _ -> refuse "it has more than one initial value" in
  mk (Comp (held @ body, total)) t at

(* -- suppress ---------------------------------------------------------------------- *)

(* with suppress(E, ...): b, each E a class by its name. Its __exit__ does nothing but say whether the exception that
   leaves [b] is one of these, as an `except` clause of them does, whose block is empty. *)
let suppress (classes : (expr * bool) list) (b : stmt list) at =
  (* (of a group it lets go those alone that are none of these: contextlib.suppress) *)
  if Hashtbl.mem mod_files "snakehead_groups" then refuse "the program has exception groups";
  let classes = List.map (function
      | ({ e = TypeRef (TClass c); _ }, false) -> c
      | _ -> refuse "what it suppresses is not named") classes in
  match classes with
  | [] -> b
  | c :: _ ->
    let htype = if List.for_all (( == ) c) classes then c else List.fold_left common_base c classes in
    let handler = { htype; hclasses = classes; hvar = None; hunbind = None; hbody = [ stmt_at at Pass ]; hloc = at } in
    [ stmt_at at (Try (b, [ handler ], [], [])) ]

(* math.prod(xs, start=s) of ints or floats: the start is evaluated where it stands, the elements after it *)
let prod (x : expr) (xs : expr) (start : expr) order =
  in_order order;
  let at = x.loc and t = x.ty in
  (match t with TInt | TFloat -> () | _ -> refuse "its elements are not ints or floats");
  if not (equal_ty (item_ty xs) t && equal_ty start.ty t) then refuse "its elements are of another type than its start";
  let seed = Semantic.Context.new_var (Semantic.Names.hidden "product") t in
  let name = names seed in
  let from = within seed xs in
  let total = name "total" t and now = name "now" t in
  mk (Comp (from.before @ [ set total start ] @ from.over now [ set total (mk (Arith (A.Mult, local total at, local now at)) t at) ], total)) t at

let suspends (b : stmt list) =
  List.exists (exists_stmt (fun s -> match s.s with Yield _ | YieldFrom _ | Await _ -> true | _ -> false)) b

let body cx (b : stmt list) =
  nth := 0;
  let rec expr x =   (* (a comprehension's loops, too) *)
    let x = map_children expr block x in
    match x.e with
    | Call (((Func f | Generic (f, _)) as callee), [ g; xs; args ], order) when given f && f.fmod = "functools" && f.name = "reduce" ->
      candidate cx ~at:x.loc ~what:"reduce()" ~keep:x (fun () -> reduce x callee g xs args order)
    | Call ((Func f | Generic (f, _)), [ xs; start ], order) when given f && f.fmod = "math" && f.name = "prod" ->
      candidate cx ~at:x.loc ~what:"math.prod()" ~keep:x (fun () -> prod x xs start order)
    | _ -> x
  and block b = List.concat_map stmt b
  and stmt (s : stmt) =
    let s = map_stmt expr block s in
    match s.s with
    | ForIter (v, call, b) -> (
      match generator call with
      | None -> [ s ]
      | Some name ->
        let what = if name = "deque" then "a loop over a deque" else "a loop over " ^ name ^ "()" in
        candidate cx ~at:call.loc ~what ~keep:[ s ] (fun () ->
            if suspends b then refuse "its body yields or awaits";
            if not (equal_ty v.vty (item_ty call)) then refuse "its variable is of another type than the elements";
            let made = loop v call in
            made.before @ made.over v b))
    | With ({ e = Call (Ctor (c, _), [ { e = Pack classes; _ } ], _); _ } as m, None, _, _, b) when given_class c && c.cname = "suppress" ->
      candidate cx ~at:m.loc ~what:"with suppress()" ~keep:[ s ] (fun () -> suppress classes b s.sloc)
    | _ -> [ s ] in
  block b

let rewrite = { name = "spread"; body }
