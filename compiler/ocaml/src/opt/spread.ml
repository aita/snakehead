(* SPDX-License-Identifier: MIT *)
(* spread: a loop over a call of one of the standard library's generators (itertools) is written out
   as the loops the generator has, so that no element comes through a call of its next(). The body
   of the loop stands where the generator's `yield` does.

   Lemma (spreading). Let the generator's one `yield` be a statement, and let nothing else hold the
   generator. Then the caller's body runs exactly while the generator is suspended there, so running
   it in the place of the `yield` keeps the order of all that is seen: what is taken from the
   sources, and when. A `break` or a `return` of the body, or an exception of it, leaves the generator
   suspended for good; it is dropped, and where it holds nothing to close, nothing is seen of that.

   So every source is a list here, whose iterator closes nothing and which a loop over the list
   itself reads as the iterator does: by index, up to the length it has then, so an element the body
   appends is met, and one it removes is not. The sources are evaluated once, in their order, before the first
   element is taken.

   A function is known by the module it is of and its name, of the closed list below, each read for
   this. [given] says that the call is certain to run it: a program that may put another in its
   place (none can yet) is to say no here. *)

open Hir
open Rewrite
module B = Semantic.Builtins

let given (f : func) = f.fmod = "itertools" && f.generator <> None

let int_ n loc = mk (Int n) TInt loc
let local (v : var) loc = mk (Local v) v.vty loc
(* The loops written out so far in the body: a number in the names of each one's own locals, as two loops may have the
   same variable. Lifetime: the rewriting of one body ([body]). *)
let nth = ref 0
let hidden role = hidden (Printf.sprintf "%s%d" role !nth)

let hold role (v : var) (x : expr) = let h = hidden role ~of_:v x.ty in (h, stmt_at x.loc (Assign (h, x)))

(* The list a source goes over *)
let source (x : expr) =
  match x.e with
  | Call (Builtin { bk = IterOp "iter"; _ }, [ ({ ty = TList _; _ } as l) ], _) -> l
  | _ when (match x.ty with TList _ -> true | _ -> false) -> x
  | _ -> refuse "a source is not a list"

(* The loop's body with each `break` of the loop itself made to set [stop] first *)
let rec leaving (stop : var) (b : stmt list) =
  List.concat_map (fun (s : stmt) ->
      match s.s with
      | Break -> [ stmt_at s.sloc (Assign (stop, mk (Bool true) TBool s.sloc)); s ]
      | While _ | ForRange _ | ForList _ | ForIter _ -> [ s ]   (* (its breaks are its own) *)
      | _ -> [ map_stmt Fun.id (leaving stop) s ]) b

let rec breaks (b : stmt list) =
  List.exists (fun (s : stmt) ->
      match s.s with
      | Break -> true
      | While _ | ForRange _ | ForList _ | ForIter _ -> false
      | _ -> List.exists breaks (stmt_blocks s)) b

(* for v in chain(l0, l1, ...): b *)
let chain (v : var) (sources : expr list) (b : stmt list) at =
  let held = List.mapi (fun i x -> hold (Printf.sprintf "from%d_" i) v (source x)) sources in
  let before = List.map snd held in
  match List.map fst held with
  | [] -> refuse "it has no source"
  | [ l ] -> before @ [ stmt_at at (ForList (v, local l at, b)) ]
  | (first :: _) as ls ->
    let k = hidden "chain" ~of_:v TInt and part = hidden "part" ~of_:v first.vty in
    let rec pick i = function
      | [] -> assert false
      | [ (l : var) ] -> local l at
      | l :: rest -> mk (IfExp (mk (Compare (Syntax.Ast.Eq, local k at, int_ i at)) TBool at, local l at, pick (Int64.add i 1L) rest)) l.vty at in
    let loop b = [ stmt_at at (Assign (part, pick 0L ls)); stmt_at at (ForList (v, local part at, b)) ] in
    let count = int_ (Int64.of_int (List.length ls)) at in
    if breaks b then begin
      let stop = hidden "stop" ~of_:v TBool in
      before @ [ stmt_at at (Assign (stop, mk (Bool false) TBool at));
                 stmt_at at (ForRange (k, int_ 0L at, count, 1L,
                                       loop (leaving stop b) @ [ stmt_at at (If (local stop at, [ stmt_at at Break ], [])) ])) ]
    end
    else before @ [ stmt_at at (ForRange (k, int_ 0L at, count, 1L, loop b)) ]

(* for v in pairwise(l): b *)
let pairwise (v : var) (x : expr) (b : stmt list) at =
  let l, make = hold "pairs" v (source x) in
  let t = match l.vty with TList t -> t | _ -> assert false in
  let none = Fuse.some_value at t in
  let old = hidden "old" ~of_:v t and now = hidden "now" ~of_:v t and first = hidden "first" ~of_:v TBool in
  let set v x = stmt_at at (Assign (v, x)) in
  let is b = mk (Bool b) TBool at in
  [ make; set first (is true); set old none;
    stmt_at at (ForList (now, local l at, [
        stmt_at at (If (local first at,
                        [ set first (is false); set old (local now at) ],
                        (set v (mk (TupleLit [ local old at; local now at ]) v.vty at) :: set old (local now at) :: b))) ])) ]

let suspends (b : stmt list) =
  List.exists (exists_stmt (fun s -> match s.s with Yield _ | YieldFrom _ | Await _ -> true | _ -> false)) b

let body cx (b : stmt list) =
  nth := 0;
  let rec expr x = map_children expr block x   (* (a comprehension's loops) *)
  and block b = List.concat_map stmt b
  and stmt (s : stmt) =
    let s = map_stmt expr block s in
    match s.s with
    | ForIter (v, ({ e = Call ((Func f | Generic (f, _)), args, _); _ } as call), b) when given f ->
      let at = s.sloc in
      let write make = candidate cx ~at:call.loc ~what:("a loop over " ^ f.name ^ "()") ~keep:[ s ] (fun () ->
          if suspends b then refuse "its body yields or awaits";
          incr nth;
          make ()) in
      (match (f.name, args) with
       | "chain", [ { e = Pack xs; _ } ] ->
         write (fun () -> if List.exists snd xs then refuse "a source is unpacked"; chain v (List.map fst xs) b at)
       | "pairwise", [ x ] -> write (fun () -> pairwise v x b at)
       | _ -> [ s ])
    | _ -> [ s ] in
  block b

let rewrite = { name = "spread"; body }
