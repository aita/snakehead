(* SPDX-License-Identifier: MIT *)
(* The bodies that a run of the inference need not check again (docs/types.md, "Bodies left out of a run").

   A run of the inference (Infer.run) checks the program to settle records and to find names that are Anys; what it makes of
   a body with written types is thrown away, and the check that counts comes after the last run and leaves nothing out. So a body is
   checked in one run, and in no later one, of this load of the program or of the next, where

   - its module is settled: every def of it has its hints, no field's type is a record's, it is no dynamic module, and so with
     each module that it imports ([note]); its tree, and those before it, are those of the run that checked it (a stamp stands for them);
   - that check left nothing behind but numbers: no error, no warning, no record read, no instance, nothing asked for
     (Check.checked_once compares).

   And in typed code a body is checked in no run where nothing that it reads waits for a record, and it has nothing itself that the
   inference is for ([gaps]): the check that counts says whether it is right. What waits for one is a declaration with a gap, in its module or
   one that it imports, directly or not. A def without a hint is known by its name (Infer.gaps_in): it concerns the bodies that use
   the name; of any other gap the names are not known, and all bodies are checked. A run that ends in an error is done once more with all of
   them, as an error in one may come before it ([order_too]).

   The one thing in a run that reads the body of another function is Check.check_init_order: it asks for one left out
   ([ask]), which is checked then.

   SNAKEHEAD_CHECK_AGAIN=1: every run checks every body, the reference this is tested against (tests/check_again_test.py). =verify: every run
   checks every body, and one that would have been left out and is not as it was is told of. *)

module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast
module SW = Syntax.Ast_walk

let setting = lazy (Sys.getenv_opt "SNAKEHEAD_CHECK_AGAIN")
let enabled = lazy (match Lazy.force setting with None | Some "verify" -> true | Some _ -> false)
let verified = lazy (Lazy.force setting = Some "verify")

(* The modules settled in this run, by their C++ names: the stamp of each. Lifetime: one check of the program *)
let stamps : (string, int) Hashtbl.t = Hashtbl.create 16

(* A module as it was when it got its stamp: its tree, the modules checked before it, each with its stamp (0: it has none), and what of
   the program's state a typed body's check may go by. By the path; the newest first. Lifetime: one program *)
type seen = { tree : A.module_; before : (string * int) list; state : bool list; stamp : int }
let known : (string, seen list) Hashtbl.t = Hashtbl.create 16
let last = ref 0

(* The bodies checked that left nothing behind: the stamp, the name, the place. [counted]: how far each of the checker's counters went
   (Check.reuse_counters); [made]: the classes of C types that there were. Lifetime: one program *)
type pass = { counted : int array; made : string list }
let passed : (int * string * A.loc, pass) Hashtbl.t = Hashtbl.create 256

(* Those left out of this run, by the module, the name and the place: what checks each. Lifetime: one check of the program *)
let waiting : (string * string * A.loc, unit -> unit) Hashtbl.t = Hashtbl.create 256

(* The modules of this check so far, the last first *)
let so_far : (string * int) list ref = ref []

(* The stamps of the modules whose bodies' passes a file has ([known_bodies]), by the path and the state. Lifetime: one program *)
let from_store : (string * bool list, int) Hashtbl.t = Hashtbl.create 16

(* The order of the modules' tops (Check.check_init_order), which reads the bodies that those call and so has them checked again: a run of the
   inference in typed code leaves it to the check that counts. A run that ends in an error is done once more with it, as what
   the order is wrong in may come first ([order_too], Infer.run). *)
let order_too = ref false
let order_left_out = ref false
(* Whether a run of this inference left bodies out for having no gap. Lifetime: one inference *)
let bodies_left_out = ref false
let leaves_order ~typed = Lazy.force enabled && not (Lazy.force verified) && typed && not !order_too && (order_left_out := true; true)

(* What the inference is for in a module of typed code. [within]: where the bodies begin that it is for; [names]: of the defs without
   a hint, its own and those of the modules that it imports *)
type gaps = { within : A.loc list; names : string list }

(* ... of the modules of this run, by their C++ names; none where a gap is another than a def's, here or in what the module imports. Lifetime:
   one check of the program *)
let gaps : (string, gaps) Hashtbl.t = Hashtbl.create 16
(* ... by the module's path: its tree, and the names from the modules that it imports. Lifetime: one program *)
let gaps_of : (string, A.module_ * string list * gaps option) Hashtbl.t = Hashtbl.create 16

let leaves_out md loc =
  Lazy.force enabled && not (Lazy.force verified) && not !order_too
  && (match Hashtbl.find_opt gaps md with Some g -> not (List.mem loc g.within) && (bodies_left_out := true; order_left_out := true; true) | None -> false)

let start_check () = so_far := []; Hashtbl.reset stamps; Hashtbl.reset waiting; Hashtbl.reset gaps
let reset () = start_check (); Hashtbl.reset known; Hashtbl.reset passed; Hashtbl.reset from_store; Hashtbl.reset gaps_of

let ask md name loc =
  match Hashtbl.find_opt waiting (md, name, loc) with
  | Some check -> Hashtbl.remove waiting (md, name, loc); check ()
  | None -> ()

(* Whether what the module declares waits for a record: a def without a hint, a variable of its top or a class's that is given an empty
   container or None, or a field that an __init__ declares so. (A store of one elsewhere is into the type that the field has, and a local's
   record is found as its body is checked.) Without [defs], a def's hints are not looked at. *)
let declares_gaps ?(defs = true) ~(empty : A.expr -> bool) ~(constrained : A.classdef -> bool) (m : A.module_) =
  let hinted (a : A.arg) = a.annotation <> None in
  (* the attributes that a class's body or its methods declare with a hint *)
  let declared (c : A.classdef) =
    let out = Hashtbl.create 16 in
    let rec stmt (s : A.stmt) =
      (match s.s with
       | A.AnnAssign ({ desc = A.Name (n, _); _ }, _, _, _) | A.AnnAssign ({ desc = A.Attribute ({ desc = A.Name ("self", _); _ }, n); _ }, _, _, _) -> Hashtbl.replace out n ()
       | A.FunctionDef f -> List.iter stmt f.body
       | _ -> ());
      List.iter (List.iter stmt) (W.blocks s) in
    List.iter stmt c.cbody;
    out in
  (* [place]: the module's top or a class's body, an __init__ with its class's attributes, or another def *)
  let rec fn ~place ~is_method (f : A.funcdef) =
    let a = f.fargs in
    let own = a.posonlyargs @ a.args in
    let static = List.exists (fun (d : A.expr) -> A.is_name "staticmethod" d) f.decorators in
    let own = if is_method && not static then (match own with _ :: r -> r | [] -> []) else own in
    defs && (f.returns = None || not (List.for_all hinted (own @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg)))
    || List.exists (stmt ~place) f.body
  and stmt ~place (s : A.stmt) = match s.s with
    | A.FunctionDef f -> fn ~place:`Def ~is_method:false f
    | A.ClassDef c ->
      constrained c || List.exists (fun (m : A.stmt) -> match m.s with
          | A.FunctionDef f -> fn ~place:(if f.fname = "__init__" then `Init (declared c) else `Def) ~is_method:true f
          | _ -> stmt ~place:`Top m) c.cbody
    | A.AnnAssign (_, ann, None, _) when Late_attributes.is_mark ann -> true
    | A.Assign (ts, v) when empty v -> (
        match place with
        | `Top -> true
        | `Init known -> List.exists (fun (t : A.expr) -> match t.desc with A.Attribute (_, n) -> not (Hashtbl.mem known n) | _ -> false) ts
        | `Def -> false)
    | _ -> List.exists (List.exists (stmt ~place)) (W.blocks s) in
  List.exists (stmt ~place:`Top) m.body

(* What is known of a standard module's bodies before the program is looked at (Library_store): those that pass where the program's state is
   [in_state], in each module that has the tree and the imports that [of_stamp] stands for *)
type stored = { of_stamp : string; in_state : bool list; bodies : (string * A.loc * pass) list }

let known_bodies ~path (s : stored) =
  match Hashtbl.find_opt from_store (path, s.in_state) with
  | Some stamp -> stamp
  | None ->
    incr last;
    Hashtbl.replace from_store (path, s.in_state) !last;
    List.iter (fun (name, loc, p) -> Hashtbl.replace passed (!last, name, loc) p) s.bodies;
    !last

(* The bodies that passed in the module [cname] in this run, to be kept; None: it is not settled *)
let bodies_of cname = Option.map (fun stamp ->
    Hashtbl.fold (fun (s, name, loc) p l -> if s = stamp then (name, loc, p) :: l else l) passed []) (Hashtbl.find_opt stamps cname)

(* The module [cname] at [path] is about to be checked with [tree]; [deps]: the C++ names of those it imports; [settled]: whether it may be
   (None: it may not); [stored]: what is known of the bodies of a standard one; [gaps_in]: the gaps of a tree of typed
   code where the modules that it imports have defs of these names without a hint, None for other code *)
let note ~path ~cname ~(tree : A.module_) ~deps ~state ~stored ~gaps_in settled =
  if Lazy.force enabled then begin
    let stamp = match settled with
      | Some _ when stored <> None && List.for_all (Hashtbl.mem stamps) deps -> known_bodies ~path (Option.get stored)
      | Some settled when List.for_all (Hashtbl.mem stamps) deps ->
        let known_as = Option.value (Hashtbl.find_opt known path) ~default:[] in
        let same s = s.before = !so_far && s.state = state && (s.tree == tree || compare s.tree tree = 0) in
        (match List.find_opt same known_as with
         | Some s -> s.stamp
         | None ->
           let stamp = if settled () then (incr last; !last) else 0 in
           Hashtbl.replace known path ({ tree; before = !so_far; state; stamp } :: known_as);
           stamp)
      | _ -> 0 in
    if stamp > 0 then Hashtbl.replace stamps cname stamp;
    Option.iter (fun find ->
        if List.for_all (Hashtbl.mem gaps) deps then begin
          let names = List.sort_uniq compare (List.concat_map (fun d -> (Hashtbl.find gaps d).names) deps) in
          let found = match Hashtbl.find_opt gaps_of path with
            | Some (t, n, g) when t == tree && n = names -> g
            | _ -> let g = find names in Hashtbl.replace gaps_of path (tree, names, g); g in
          Option.iter (Hashtbl.replace gaps cname) found
        end) gaps_in;
    so_far := (cname, stamp) :: !so_far
  end
