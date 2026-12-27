(* SPDX-License-Identifier: MIT *)
(* Implicit templates (type inference, COMPILER.md "Inference"; revision 2): the state of
   an inference run of the checker. In such a run an unannotated function is a template the
   checker checks once per tuple of its argument types, from the roots (main, functions whose
   parameters are all written), memoised on the tuple; its result type is what its returns give.
   What a run cannot settle at once (a recursive call before any return is known, a local or a
   field bound to [] or None, typed by its first use) it records here and the run starts over:
   the records live across runs; an instance does only as an entry the next run may replay
   (below, "instances reused across runs").

   This module holds that state and the joins (T | None, and a nominal base class: never
   numbers, never container elements); Check does the checking, Infer turns the instances into
   hints. *)

open Hir
module A = Syntax.Ast

(* An inference run is going on: the checker accepts unannotated functions as templates. *)
let active = ref false

(* A run must start over: a record changed. *)
exception Restart
(* In a dynamic module (Anys): the statement settled a partial type; it is left out, and the run goes on to
   settle others before it starts over *)
exception Settled
let settled_some = ref false

(* A recursive call of an instance whose result is not known yet. *)
exception Pending of string

(* A field read whose class nothing has made yet in this run: its __init__'s parameters, and so the
   field's type, are filled by a call the run has not reached (one of another module's, or main's).
   The place, the error if none comes, and its file. *)
exception Unfilled of A.loc * string * string

(* The run's roots that met one, to be checked again once every module has been: each with what
   checks it (Check.check_bodies). *)
let postponed : (unit -> unit) list ref = ref []
let in_root = ref false

(* A type's text without the numbers of its placeholders: ?p12 as ?p *)
let unnumbered text =
  let b = Buffer.create (String.length text) and inside = ref false in
  String.iter (fun c ->
      if c = '?' then inside := true
      else if not (c >= 'a' && c <= 'z' || c >= '0' && c <= '9') then inside := false;
      if not (!inside && c >= '0' && c <= '9') then Buffer.add_char b c) text;
  Buffer.contents b

(* One instance of an implicit template: its function, its argument types (by parameter), its
   result once checked. *)
type inst = {
  key : string;  (** function key | argument types *)
  serial : int;  (** its place in [order]: a later one's is larger *)
  shape : string Lazy.t;  (** ... without the numbers of the types not known yet *)
  fkey : string;  (** the function: module.name, module.Class.name, or a nested one's place *)
  args : (string * ty) list;
  call_line : int;
  mutable binding : ty option;  (** what its returns gave so far *)
  mutable ret : ty option;  (** its result, once checked *)
  mutable done_ : bool;
  mutable skipped : bool;  (** a statement was left out (a pending call, an unresolved partial type) *)
  mutable yields : ty option;  (** a generator's element type so far *)
  partials : (string, ty) Hashtbl.t;  (** the hints its locals need: "line:col name" -> type *)
  before : int;  (** [left_out] where its check started *)
  mutable left : bool;  (** done, with a statement left out in it ([left_out]) *)
  mutable given_up : bool;  (** its check was left for one of a function around it, or of itself, to start again *)
  mutable callers : inst list;  (** those whose check asked for it (below, "records settled within a run") *)
}

(* The statements left out so far in this run for an error that a record not known yet may be the cause of *)
let left_out = ref 0

(* A record changed that [target]'s check read, the outermost instance (or root) that did and is under way:
   that one is checked again from its start, now, and the run goes on ("records settled within a run") *)
exception Again of inst

(* A run settles without end: the whole is done again by starting over at each record (Infer.run) *)
exception Endless

(* What a root's checks count as: an instance of no function *)
let root_inst () = { key = ""; serial = 0; shape = lazy ""; fkey = ""; args = []; call_line = 0; binding = None; ret = None; done_ = false; skipped = false; yields = None;
                     partials = Hashtbl.create 1; before = !left_out; left = false; given_up = false; callers = [] }
(* ... of the root checked now; and of what is no root (a module's top): it is never checked again within a run *)
let no_root = root_inst ()
let cur_root = ref no_root
(* Whether records are settled within a run; how often that was done in this run, and in all *)
let local = ref false
let again = ref 0
let again_total = ref 0

(* With dynamic modules whose types are inferred, an error of one of them that no statement caught is noted
   (Anys), and the run goes on *)
let noting f =
  try f () with
  | Syntax.Diag.Error (l, m) when Hashtbl.length Anys.trees > 0 && Anys.ours !Syntax.Diag.file -> Anys.fail !Syntax.Diag.file l m
  | Unfilled (l, m, file) when Hashtbl.length Anys.trees > 0 && Anys.ours file -> Anys.fail file l m

let starting : (unit -> unit -> unit) ref = ref (fun () () -> ())   (* (start, and then start_again: below) *)
(* A root checked, or put off. *)
let root f =
  let was = !in_root in
  in_root := true;
  let root_was = !cur_root in
  let from = !starting () in
  let rec attempt () =
    let mine = if !local then root_inst () else no_root in
    cur_root := mine;
    try f () with Again t when t == mine -> mine.given_up <- true; from (); attempt () in
  Fun.protect ~finally:(fun () -> in_root := was; cur_root := root_was) (fun () -> noting (fun () -> try attempt () with Unfilled _ -> postponed := f :: !postponed))

(* How many classes of the program name a class of this name as a base, and whether each module's are declared:
   a method that says nothing of its result waits for those that do (Check.given_by_family) *)
let based_on : (string, int) Hashtbl.t = Hashtbl.create 16
let all_declared = ref false

(* The roots put off, until none is left or none gets further: then the first one's error, or with dynamic
   modules ([go_on]) each one's, noted where it is met (Check.check_stmt_counted). *)
let last_chance = ref false
(* Whether what is checked now is put off by an Unfilled, and not an error with it *)
let may_wait () = !in_root && not !last_chance
let rec run_postponed ?(last = true) ~go_on () =
  all_declared := true;
  match List.rev !postponed with
  | [] -> ()
  | fs ->
    postponed := [];
    List.iter root fs;
    if List.length !postponed < List.length fs then run_postponed ~last ~go_on ()
    else if last then begin
      let first = List.hd fs in
      postponed := [];
      if go_on then begin
        last_chance := true;
        Fun.protect ~finally:(fun () -> last_chance := false) (fun () -> List.iter noting fs)
      end
      else first ()
    end

(* In dynamic modules, the functions a call has to fill whose types: each by its key, with what makes its
   names Anys and checks it as one that anything calls (Check.check_bodies); in the modules' order *)
let unseen : (string * (unit -> unit)) list ref = ref []

(* -- records that live across runs ------------------------------------------------------- *)

(* A recursive instance's result, from its returns that did not wait on it: key -> type text *)
let ret_guess : (string, string) Hashtbl.t = Hashtbl.create 8

(* ... and what a part of one that waits gives, in this run: key -> type *)
let parts : (string, ty) Hashtbl.t = Hashtbl.create 8

(* A local's or a field's partial type, settled by its first use: key -> type text *)
let partial_res : (string, string) Hashtbl.t = Hashtbl.create 8

(* -- state of one run ------------------------------------------------------------------- *)

let instances : (string, inst) Hashtbl.t = Hashtbl.create 32
let order : inst list ref = ref []  (* newest first *)
let serials = ref 0
let serial () = incr serials; !serials
(* Those done of each function, in the same order (one done before the one around it comes before that) *)
let done_of : (string, inst list) Hashtbl.t = Hashtbl.create 32
let note_done_of (i : inst) =
  let rec put l = match l with j :: rest when j.serial > i.serial -> j :: put rest | _ -> i :: l in
  Hashtbl.replace done_of i.fkey (put (Option.value (Hashtbl.find_opt done_of i.fkey) ~default:[]))

(* The instances being checked, innermost first. *)
let stack : inst list ref = ref []

(* Placeholder type variables: a result being inferred, a partial type, a function value. *)
type placeholder =
  | PRet of inst
  | PYield of inst
  | PPartial of string * string  (** its record's key, and what it is (an element, a key, None) *)
  | PFunc of string  (** a function value: the function's key *)

let placeholders : (string, placeholder) Hashtbl.t = Hashtbl.create 16
let next = ref 0

(* Function values by key: what calling one does (set by the checker). *)
type fvalue = { fv_call : A.loc -> ty list -> ty; fv_sig : unit -> ty option; fv_name : string }

let fvalues : (string, fvalue) Hashtbl.t = Hashtbl.create 8

(* Functions that one field, parameter or list holds, in dynamic modules: a group, of one type. A call of the value may be of
   any of them, so each gets what it is given, and it gives the join of their results. Each function's group by one of
   them, across runs; the group's functions seen in this run, newest first, and the types of its calls. *)
let grouped_with : (string, string) Hashtbl.t = Hashtbl.create 8
let rec group k = match Hashtbl.find_opt grouped_with k with Some g -> group g | None -> k
let functions : (string * fvalue) list ref = ref []
let group_calls : (string, A.loc * ty list) Hashtbl.t = Hashtbl.create 8

(* The unannotated functions called at least once (their keys), and those warned about. *)
let called : (string, unit) Hashtbl.t = Hashtbl.create 16

(* Partial types not settled yet in this run, and the first error a statement left out while
   any was (reported if the run ends without settling them). *)
let unresolved = ref 0
let swallowed : (A.loc * string * string) option ref = ref None

(* The hints of locals and fields the run settled: (module, statement, target text, type). *)
let hints : (string * A.loc * string * ty * string) list ref = ref []  (* ..., the instance key ("" outside one) *)

(* Empty containers passed to an implicit template's parameter, waiting for a call that gives
   the parameter a type: (function key, parameter index) -> record key. *)
let wanted : (string * int, string) Hashtbl.t = Hashtbl.create 4

(* -- instances reused across runs (dependency tracking) ------------------------------------

   A run is a deterministic function of the records: run n+1 does exactly what run n did until
   it first reads a record that run n wrote (the run diverges there). So an instance that run
   n checked, and that run n+1 reaches before diverging, is checked again exactly as before
   unless it reads a record run n wrote. Each instance therefore records the records it read
   (with those of the instances it checked or reused inside it), and what it left behind for
   the code after it: the instances it made, the functions it called, the fields it declared,
   the classes it finished, and the counters the checker numbers things with. Run n+1 reuses
   such an instance by replaying that, instead of checking its body again; an instance that
   changed anything else (a generic class's instance, a closure, a function value, a class's
   flags...) is not recorded, and is checked again. The instances that read the record are
   checked again, and so is everything their results reach, as it is no longer reused once
   the run has diverged.

   A run that reused anything and ends without settling a record is run once more reusing
   nothing, and that run's instances are the result: the hints come from a run that checked
   every instance, as with SNAKEHEAD_INFER_RESTART=1, where every run checks the whole program. *)

(* Whether inference reuses instances across runs (SNAKEHEAD_INFER_RESTART=1: every run checks the
   whole program, the reference the reuse is tested against; =records: instances are reused, but a run ends at each
   record that it settles, the reference for "records settled within a run"). *)
let reuse_enabled () = match Sys.getenv_opt "SNAKEHEAD_INFER_RESTART" with None | Some "records" -> true | Some _ -> false

(* This run may reuse instances of the run before, and records its own for the run after. *)
let reuse = ref false
let recording = ref false

(* This inference starts over at each record: settling them within a run came to no end (Infer.run) *)
let starts_over = ref false

(* Bumped by whatever changes the checker's state in a way an instance's record does not
   replay: an instance during which it changes is not recorded. *)
let impure = ref 0
let touch () = incr impure

(* The records read and the effects replayed, of the instances being checked, innermost first. *)
type frame = {
  reads : (string, unit) Hashtbl.t;
  mutable fcalled : string list;  (** newest first *)
  mutable ffields : (cls * field) list;  (** fields declared, newest first *)
  mutable fdone : cls list;  (** classes whose fields became done, newest first *)
}

let frames : frame list ref = ref []

(* An instance as run n left it, for run n+1 to replay. *)
type entry = {
  e_reads : string list;
  e_insts : (inst * bool) list;  (** the instances made in it, oldest first (itself first); whether each stayed in the table *)
  e_called : string list;  (** oldest first *)
  e_fields : (cls * field) list;  (** oldest first *)
  e_done : cls list;  (** oldest first *)
  e_counters : int array;  (** the checker's counters after it *)
  e_ret : ty;
}

let prev_entries : (string, entry) Hashtbl.t = Hashtbl.create 64
let entries : (string, entry) Hashtbl.t = Hashtbl.create 64

(* The records the run before wrote (r:key for a result, p:key for a partial type), and those
   this run writes. *)
let prev_writes : (string, unit) Hashtbl.t = Hashtbl.create 8
let writes : (string, unit) Hashtbl.t = Hashtbl.create 8

(* This run read a record the run before wrote: from here on it may differ from that run. *)
let diverged = ref false

(* Instances reused, in this run and in all runs. *)
let reused = ref 0
let reused_total = ref 0

(* -- records settled within a run ----------------------------------------------------------

   A record that a run settles is one that something read before, when it was not known: the function whose
   local it is, or those that read the field. Only they, and what called them and is done, may be other than they
   would be with the record. So those that are done are forgotten (a call checks them again), and of those under way the
   outermost is checked again from its start (Again; Check.template_instance): what comes before it
   does not depend on the record. A program of N functions that settle a record each takes a few runs so, not N.
   What cannot be placed so (a module's top read it, or a root that is done) starts the run over as before, and so does one
   settled after a statement elsewhere was left out for an error (left_out): the next run stops at it if it is one.

   What such a check made goes with it (start_again): the functions it defined, the fields that __init__s declared in it, and
   the instances with a statement left out. The rest (a class's flags) stays, so such a run's
   instances are not the result: a run that settled anything so is followed by one that checks the whole program with the
   records, and settles what is left. The records are those that starting over at each gives, which
   SNAKEHEAD_INFER_RESTART=1 still does (tests/reuse_test.py compares the two). *)

(* Whose checks read a record: "p:" and "r:" as those of the runs, "u:" a field whose type waits for it *)
let readers : (string, inst list) Hashtbl.t = Hashtbl.create 64

(* The placeholders of partial types made in this run, newest first: record, what it is of, name. Those of a check that
   was given up are [kept] for the one in its place, whose types, and so whose calls' instances, are the same then
   but for what was settled *)
let waiting_made : (string * string * string) list ref = ref []
let kept : (string * string, string) Hashtbl.t = Hashtbl.create 16   (* (record and what it is of -> names, the first made on top) *)

let here () = match !stack with i :: _ -> i | [] -> !cur_root

(* What [unresolved] counts: each place that met a type its record does not say yet, newest first *)
type wait = { mutable waits : bool; of_ : string; by : inst }
let waiting : wait list ref = ref []
let waits_for : (string, wait) Hashtbl.t = Hashtbl.create 16
let wait key =
  let w = { waits = true; of_ = key; by = here () } in
  incr unresolved;
  waiting := w :: !waiting;
  Hashtbl.add waits_for key w
(* The record [key] is settled: a run that starts over would count none of those *)
let wait_ends key =
  List.iter (fun w -> if w.waits then (w.waits <- false; decr unresolved)) (Hashtbl.find_all waits_for key)

(* Whether an error may be of a type not known yet (a trial: from the load SNAKEHEAD_ERRORS_AFTER on; before it, any while there is one). Of a
   local's only in the function that has it, in those that called it (its result may hold the type) and in those given
   such a type; of any other's, a field's or a parameter's, everywhere *)
let after = Option.value (Option.bind (Sys.getenv_opt "SNAKEHEAD_ERRORS_AFTER") int_of_string_opt) ~default:24
let by_function () = !Anys.loads > after && Hashtbl.length Anys.trees > 0
let mentions_waiting : (ty -> bool) ref = ref (fun _ -> true)
let may_be_of_unknown () =
  !unresolved > 0 && (not (by_function ()) || begin
      let i = here () in
      List.exists (fun (_, t) -> !mentions_waiting t) i.args
      || begin
        let seen = Hashtbl.create 16 in
        let rec calls (c : inst) = c == i || (not (Hashtbl.mem seen c.key) && (Hashtbl.replace seen c.key (); List.exists calls c.callers)) in
        List.exists (fun w -> w.waits && (not (String.starts_with ~prefix:"local@" w.of_) || calls w.by)) !waiting
      end
    end)

(* How often each has changed in this run *)
let changes : (string, int) Hashtbl.t = Hashtbl.create 64


let note_reader ?(by = here ()) k =
  if !local then
    match Hashtbl.find_opt readers k with
    | Some (i :: _) when i == by -> ()
    | found -> Hashtbl.replace readers k (by :: Option.value found ~default:[])

(* The instances checked, those given up among them, in this run and in all of this inference's runs ([runs_checked]: from its
   start, and again from Endless). Many more than the functions call for is a circle, whatever its cause (a call that
   fails is checked again wherever it is met, and one in it as often each time). Settling within a run ends then, and
   the whole is done by starting over; that ends too, with the error of runs that do not settle. ([key]: one of large
   types counts for several, and so does one deep in others, as it takes as long) *)
let checked = ref 0
let runs_checked = ref 0
let checks_one key =
  let cost = 1 + String.length key / 100 + List.length !stack / 100 in
  checked := !checked + cost;
  runs_checked := !runs_checked + cost;
  let many = 100 * Hashtbl.length called in
  let long = !runs_checked > 50_000 + 50 * many in
  if !local then (if !checked > 5_000 + many || long then raise Endless)
  else if !checked > 20_000 + many || !starts_over && long then begin
    incr Syntax.Check_counts.unsettled;
    failwith "type inference did not settle"
  end

let note_caller (i : inst) =
  if !local || by_function () then begin
    let c = here () in
    match i.callers with d :: _ when d == c -> () | l -> i.callers <- c :: l
  end

let note_read ?by k =
  if (not !diverged) && Hashtbl.mem prev_writes k then diverged := true;
  note_reader ?by k;
  match !frames with f :: _ -> Hashtbl.replace f.reads k () | [] -> ()

(* The record [key] ("local@...", without its kind of reading) has changed: raises Again, or Restart. [here]: the check that
   goes on is concerned too (it uses what the record is of); [stack]: the instances under way *)
let changed ?(use = true) ?(also = []) ?stack:(under_way = !stack) key =
  (* (one that changes on and on: a result whose type holds itself, larger each time) *)
  let times = 1 + Option.value (Hashtbl.find_opt changes key) ~default:0 in
  Hashtbl.replace changes key times;
  if not !local then raise Restart;
  if times > 8 then raise Endless;
  wait_ends key;
  let at = Hashtbl.create 8 in   (* (those found, by their keys) *)
  let found i = List.memq i (Hashtbl.find_all at i.key) in
  let under i = i == !cur_root && i != no_root || List.memq i under_way in
  let rec reach i =
    (* (what a check that was given up read, the one in its place reads again) *)
    if not i.given_up && not (found i) then begin
      Hashtbl.add at i.key i;
      if under i then ()
      else if i.key = "" then raise Restart
      else begin
        (match Hashtbl.find_opt instances i.key with Some j when j == i -> Hashtbl.remove instances i.key | _ -> ());
        i.done_ <- false;
        List.iter reach i.callers
      end
    end in
  let read p = List.iter reach (Option.value (Hashtbl.find_opt readers (p ^ key)) ~default:[]) in
  (* (a field's record is read where the field is declared too, which its type is put right in: Check, settled_fields) *)
  if not (String.starts_with ~prefix:"field@" key) then (read "p:"; read "r:");
  read "u:";
  List.iter (fun k -> List.iter reach (Option.value (Hashtbl.find_opt readers k) ~default:[])) also;
  if use then reach (match under_way with i :: _ -> i | [] -> !cur_root);
  match (if found !cur_root then Some !cur_root else List.find_opt found (List.rev under_way)) with
  | None -> raise Restart
  (* (a statement left out before it: starting over tells whether that is an error with the record known, and stops there) *)
  | Some i when i.before > 0 -> raise Restart
  | Some i ->
    (* (a record is settled once, or a few times: many more than the functions have is a circle) *)
    if !again > 1000 + 50 * Hashtbl.length called then raise Endless;
    incr again; incr again_total; touch (); raise (Again i)

let rec since old l = match l with x :: rest when l != old -> x :: since old rest | _ -> []

let map_ty : ((ty -> ty) -> ty -> ty) ref = ref (fun _ t -> t)

(* The instances of function values, those given one or a type that waits for a record, and those with a statement left out,
   which may be an error once more is known (newest first): checked again where what is around them is *)
let passing : inst list ref = ref []
let finished (i : inst) = if !left_out > i.before then (i.left <- true; passing := i :: !passing)

(* The fields that __init__s declared in this run, newest first, each with the instance that did *)
let declared : (cls * string * inst) list ref = ref []

(* The instance that each function value's function is defined in, of a nested one or a lambda *)
let defined_by : (string, inst) Hashtbl.t = Hashtbl.create 16

(* An instance or root starts, and is checked again: the functions that it defines are others then, with the variables of
   that check, so those of the check given up go, with what was checked with them. The function values are found by
   their place, the first of a run (Check.function_value): those of an instance that is done and stays, stay *)
let start () = (!functions, !passing, !left_out, !waiting, !waiting_made, !declared)
let start_again (values, passed, left, waited, made, fields) =
  List.iter (fun (k, what, n) -> Hashtbl.add kept (k, what) n) (since made !waiting_made); waiting_made := made;
  left_out := left;
  waiting := waited; unresolved := List.fold_left (fun n w -> if w.waits then n + 1 else n) 0 waited;
  let stays (i : inst) = i.done_ && (match Hashtbl.find_opt instances i.key with Some j -> j == i | None -> false) in
  let defined k = match Hashtbl.find_opt defined_by k with Some i -> stays i | None -> true in
  (* (a type that names a function value whose function went, or that waits for a record) *)
  let rec lost t = match t with
    | TVar n when String.starts_with ~prefix:"?fn:" n -> not (defined (String.sub n 4 (String.length n - 4)))
    | TVar n -> String.length n > 0 && n.[0] = '?'
    | _ -> let any = ref false in ignore (!map_ty (fun u -> if lost u then any := true; u) t); !any in
  let go i = Hashtbl.remove instances i.key; i.done_ <- false in
  (* (the first call of a class's __init__ declares its fields, with its types: which is first may be another now, so
     those that declared some go, with what called them) *)
  let rec with_callers i = if stays i then (go i; List.iter with_callers i.callers) in
  let undeclared = since fields !declared in
  List.iter (fun (_, _, i) -> with_callers i) undeclared;
  (* (one that goes takes the functions that it defines with it) *)
  let rec forget () =
    let gone = List.filter (fun i -> stays i && (i.left || not (defined i.fkey) || List.exists (fun (_, t) -> lost t) i.args)) (since passed !passing) in
    List.iter go gone;
    if gone <> [] then forget () in
  forget ();
  let kept_values = List.filter (fun (k, _) ->
      defined k || begin
        let g = group k in
        List.iter (fun k -> Hashtbl.remove fvalues k; while Hashtbl.mem group_calls k do Hashtbl.remove group_calls k done) [ k; g ];
        false
      end) (since values !functions) in
  functions := kept_values @ values;
  passing := List.filter stays (since passed !passing) @ passed;
  List.iter (fun ((c : cls), name, _) ->
      c.fields <- List.filter (fun f -> f.fname <> name) c.fields;
      c.fields_done <- false) undeclared;
  declared := fields

let () = starting := (fun () -> let from = start () in fun () -> start_again from)

(* The fields declared with a type that waits for a record *)
let waiting_fields : (cls * string) list ref = ref []

let waits_on (t : ty) =
  let found = ref [] in
  let rec go t = (match t with
      | TVar n -> (match Hashtbl.find_opt placeholders n with Some (PPartial (k, _)) -> found := k :: !found | _ -> ())
      | _ -> ()); ignore (!map_ty (fun u -> go u; u) t) in
  go t; !found

(* (a trial, SNAKEHEAD_JOINS=1: who read each field, for one whose type becomes the join of two) *)
let joins = Sys.getenv_opt "SNAKEHEAD_JOINS" <> None
let tops = Sys.getenv_opt "SNAKEHEAD_TOPS" <> None
let field_key (f : field) = Printf.sprintf "j:%s:%d:%d" f.fname f.floc.line f.floc.col
let field_read (f : field) =
  if joins && !active then note_reader (field_key f);
  if !active && !waiting_fields <> [] then List.iter (fun k -> note_read ("u:" ^ k)) (waits_on f.fty)

(* ... have it: [t] *)
let settled_fields key (t : ty) =
  let rec put u = match u with
    | TVar n -> (match Hashtbl.find_opt placeholders n with Some (PPartial (k, _)) when k = key -> t | _ -> u)
    | _ -> !map_ty put u in
  waiting_fields := List.filter (fun ((c : cls), name) ->
      match List.find_opt (fun f -> f.fname = name) c.fields with
      | None -> false
      | Some f ->
        let now = put f.fty in
        c.fields <- List.map (fun g -> if g == f then { f with fty = now } else g) c.fields;
        waits_on now <> []) !waiting_fields

(* The records, read and written through these so that the reads are tracked. *)
(* What a record is given: a type with no end, one that holds itself and is larger in each run, stops here *)
let unending text =
  let depth = ref 0 and deepest = ref 0 in
  String.iter (fun c -> if c = '[' then (incr depth; deepest := max !deepest !depth) else if c = ']' then decr depth) text;
  if !deepest > 50 || String.length text > 100_000 then
    if !local then raise Endless
    else (incr Syntax.Check_counts.unsettled; failwith "type inference did not settle")
let find_guess ?by k = note_read ?by ("r:" ^ k); Hashtbl.find_opt ret_guess k
let set_guess k v = unending v; Hashtbl.replace writes ("r:" ^ k) (); Hashtbl.replace ret_guess k v
let find_partial k = note_read ("p:" ^ k); Hashtbl.find_opt partial_res k
let mem_partial k = note_read ("p:" ^ k); Hashtbl.mem partial_res k
let set_partial k v = unending v; Hashtbl.replace writes ("p:" ^ k) (); Hashtbl.replace partial_res k v

(* The first partial type that nothing settled in a run *)
let unsettled () =
  let number n = Option.value (int_of_string_opt (String.sub n 2 (String.length n - 2))) ~default:max_int in
  let first = Hashtbl.fold (fun n p acc -> match p with
      | PPartial (k, _) when not (Hashtbl.mem partial_res k) && String.length n > 2 -> (
          match acc with Some (m, _) when m <= number n -> acc | _ -> Some (number n, k))
      | _ -> acc) placeholders None in
  Option.map snd first

(* ... of each function: what one waits for is seldom another's, and a program has many *)
let unsettled_each () =
  let number n = Option.value (int_of_string_opt (String.sub n 2 (String.length n - 2))) ~default:max_int in
  (* ("param@m.f#1:y", "local@m.f(int)@4:8:xs#elt") *)
  let owner k = match String.split_on_char '@' k with
    | _ :: f :: _ -> List.hd (String.split_on_char '(' (List.hd (String.split_on_char '#' f)))
    | _ -> k in
  let firsts = Hashtbl.create 16 in
  Hashtbl.iter (fun n p -> match p with
      | PPartial (k, _) when not (Hashtbl.mem partial_res k) && String.length n > 2 ->
        (match Hashtbl.find_opt firsts (owner k) with Some (m, _) when m <= number n -> () | _ -> Hashtbl.replace firsts (owner k) (number n, k))
      | _ -> ()) placeholders;
  Hashtbl.fold (fun _ (_, k) acc -> k :: acc) firsts []

let note_called k =
  Hashtbl.replace called k ();
  match !frames with f :: _ -> f.fcalled <- k :: f.fcalled | [] -> ()

let note_field (c : cls) (f : field) =
  if !local then declared := (generic_of c, f.fname, here ()) :: !declared;
  if !local && waits_on f.fty <> [] then waiting_fields := (generic_of c, f.fname) :: !waiting_fields;
  match !frames with fr :: _ -> fr.ffields <- (c, f) :: fr.ffields | [] -> ()
let note_done (c : cls) = match !frames with fr :: _ -> fr.fdone <- c :: fr.fdone | [] -> ()

let push_frame () =
  let f = { reads = Hashtbl.create 8; fcalled = []; ffields = []; fdone = [] } in
  frames := f :: !frames;
  f

(* The frame [f] ends: what it read and did is its parent's too. *)
let pop_frame (f : frame) =
  (match !frames with g :: rest when g == f -> frames := rest | _ -> ());
  match !frames with
  | p :: _ ->
    Hashtbl.iter (fun k () -> Hashtbl.replace p.reads k ()) f.reads;
    p.fcalled <- f.fcalled @ p.fcalled;
    p.ffields <- f.ffields @ p.ffields;
    p.fdone <- f.fdone @ p.fdone
  | [] -> ()

(* The entry run n left for the instance [key], if run n+1 may replay it here. *)
let reusable key =
  if not (!reuse && not !diverged) then None
  else
    match Hashtbl.find_opt prev_entries key with
    | Some e when not (List.exists (fun k -> Hashtbl.mem prev_writes k) e.e_reads) -> Some e
    | _ -> None

(* The entry [e] replayed: its reads and effects are the enclosing instance's too. *)
let replayed key (e : entry) ~(fields : (cls * field) list) ~(done_ : cls list) =
  incr reused; incr reused_total;
  Hashtbl.replace entries key e;
  if !local then List.iter (fun ((i : inst), _) ->
      Option.iter (fun j -> List.iter (fun k -> note_reader ~by:j k) e.e_reads) (Hashtbl.find_opt instances i.key)) e.e_insts;
  Option.iter note_caller (Hashtbl.find_opt instances key);
  (* (which of its instances declared a field the entry does not say: all of them go with it) *)
  if !local then List.iter (fun ((c : cls), (f : field)) ->
      List.iter (fun ((i : inst), _) -> Option.iter (fun j -> declared := (generic_of c, f.fname, j) :: !declared) (Hashtbl.find_opt instances i.key)) e.e_insts) fields;
  match !frames with
  | p :: _ ->
    List.iter (fun k -> Hashtbl.replace p.reads k ()) e.e_reads;
    p.fcalled <- List.rev_append e.e_called p.fcalled;
    p.ffields <- List.rev_append fields p.ffields;
    p.fdone <- List.rev_append done_ p.fdone
  | [] -> ()

(* -- the functions no call reached, several in a run (a trial) ------------------------------

   A statement that failed or settled a record is checked again later, and may then call, with types, a function that no
   call has reached: such a function waits for another run. Which they are is told by names alone: those the
   statement mentions, those that functions, methods and constructors of such names mention, and so on. *)
let several = Sys.getenv_opt "SNAKEHEAD_SEVERAL_UNSEEN" <> None
let mentioned : (string, (string, unit) Hashtbl.t) Hashtbl.t = Hashtbl.create 64   (* by a function's name (a class's: its __init__'s) *)
let mentioned_in : A.module_ list ref = ref []
let waits : (string, unit) Hashtbl.t = Hashtbl.create 64   (* the names that a statement left out may yet call *)
let mentions into (s : A.stmt) =
  let module W = Syntax.Ast_walk in
  let rec expr (e : A.expr) =
    (match e.desc with A.Name n | A.Attribute (_, n) -> Hashtbl.replace into n () | _ -> ());
    List.iter expr (W.children e) in
  let rec stmt (s : A.stmt) =
    List.iter expr (W.own_exprs s);
    List.iter (List.iter stmt) (W.blocks s);
    match s.s with A.FunctionDef f -> List.iter stmt f.body | A.ClassDef c -> List.iter stmt c.cbody | _ -> () in
  stmt s
let left_statement (s : A.stmt) =
  if several && !active then begin
    let trees = Hashtbl.fold (fun _ (_, m) acc -> m :: acc) Anys.trees [] in
    if not (List.compare_lengths trees !mentioned_in = 0 && List.for_all2 ( == ) trees !mentioned_in) then begin
      mentioned_in := trees;
      Hashtbl.reset mentioned;
      List.iter (fun (fn : Anys.fn) ->
          let name = match fn.cls with Some c when fn.f.fname = "__init__" -> c | _ -> fn.f.fname in
          let into = match Hashtbl.find_opt mentioned name with Some t -> t | None -> let t = Hashtbl.create 16 in Hashtbl.replace mentioned name t; t in
          List.iter (mentions into) fn.f.body) (Anys.functions ())
    end;
    let own = Hashtbl.create 16 in
    mentions own s;
    let rec reach n = if not (Hashtbl.mem waits n) then begin
        Hashtbl.replace waits n ();
        Option.iter (Hashtbl.iter (fun m () -> reach m)) (Hashtbl.find_opt mentioned n)
      end in
    Hashtbl.iter (fun n () -> reach n) own
  end

(* Those no call reached: one after the other, as each may call others with types *)
let rec run_unseen () =
  run_postponed ~last:false ~go_on:true ();
  if several || !Anys.failures = [] && not !settled_some then
    match List.partition (fun (k, _) -> Hashtbl.mem called k) (List.rev !unseen) with
    | _, [] -> ()
    | _, rest ->
      let may_wait k = match List.rev (String.split_on_char '.' k) with
        | "__init__" :: c :: _ -> Hashtbl.mem waits c
        | n :: _ -> Hashtbl.mem waits n
        | [] -> false in
      match List.partition (fun (k, _) -> several && may_wait k) rest with
      | _, [] -> ()
      | waiting, (_, f) :: rest -> unseen := List.rev (waiting @ rest); root f; run_unseen ()

let partial_vars : (string, ty) Hashtbl.t = Hashtbl.create 8   (* (partial_var's) *)

(* What is appended to a list (added to a set) with items of no type yet, where the value itself waits for that type and says a
   part of it (Check.appended_part): record -> type. Taken where a run ends and nothing else settled the record (Infer.run) *)
let appended : (string, ty) Hashtbl.t = Hashtbl.create 8

(* Those of them that are to be assumed, now written: the next run checks each, as it does any record *)
let assume_appended () =
  let found = Hashtbl.fold (fun k t acc -> if Hashtbl.mem partial_res k then acc else (k, t) :: acc) appended [] in
  List.iter (fun (k, t) -> set_partial k (ty_name t)) found;
  found <> []

(* What each partial type was settled as in this run: record -> type. In dynamic code a run goes on past what it settles
   (Settled), and may come to another use of the same one *)
let settled_as : (string, ty) Hashtbl.t = Hashtbl.create 8

let reset_run () =
  Hashtbl.reset waits; unseen := []; all_declared := false; Hashtbl.reset partial_vars;
  Hashtbl.reset settled_as;
  Hashtbl.reset wanted;
  Hashtbl.reset instances; Hashtbl.reset done_of; Hashtbl.reset parts; Hashtbl.reset appended; order := []; stack := []; Hashtbl.reset placeholders; next := 0; Hashtbl.reset fvalues; functions := []; Hashtbl.reset group_calls;
  Hashtbl.reset readers; Hashtbl.reset changes; checked := 0; waiting_made := []; Hashtbl.reset kept; Hashtbl.reset defined_by; declared := []; waiting := []; Hashtbl.reset waits_for; left_out := 0; passing := []; waiting_fields := []; again := 0; cur_root := no_root;
  Hashtbl.reset called; postponed := []; unresolved := 0; swallowed := None; hints := []

(* A run starts: what the run before recorded is what this one may reuse. *)
let start_run ~reuse:r =
  reset_run ();
  settled_some := false;
  Hashtbl.reset prev_entries; Hashtbl.iter (Hashtbl.replace prev_entries) entries; Hashtbl.reset entries;
  Hashtbl.reset prev_writes; Hashtbl.iter (Hashtbl.replace prev_writes) writes; Hashtbl.reset writes;
  diverged := false; reused := 0; frames := [];
  reuse := r;
  recording := reuse_enabled ();
  (* (in a dynamic module that has Anys a run goes on past what it settles: Settled) *)
  local := Sys.getenv_opt "SNAKEHEAD_INFER_RESTART" = None && not !starts_over && Hashtbl.length Anys.trees = 0;
  Hir.field_read := if !local then Some field_read else None

(* [keep]: but the records *)
let reset_all ?(keep = false) () =
  reset_run ();
  if not keep then (Hashtbl.reset ret_guess; Hashtbl.reset partial_res; Hashtbl.reset grouped_with);
  Hashtbl.reset prev_entries; Hashtbl.reset entries; Hashtbl.reset prev_writes; Hashtbl.reset writes;
  diverged := false; reused := 0; reused_total := 0; again_total := 0; frames := []; reuse := false; recording := false

let fresh_var kind p =
  let made = match p with
    | PPartial (k, what) when !local -> (
        match Hashtbl.find_opt kept (k, what) with
        | Some n -> Hashtbl.remove kept (k, what); waiting_made := (k, what, n) :: !waiting_made; Some n
        | None -> None)
    | _ -> None in
  let n = match made with
    | Some n -> n
    | None ->
      incr next;
      let n = Printf.sprintf "?%s%d" kind !next in
      (match p with PPartial (k, what) when !local -> waiting_made := (k, what, n) :: !waiting_made | _ -> ());
      n in
  Hashtbl.replace placeholders n p;
  TVar n

(* The placeholder of a partial type that is a parameter's (its record's key [k]): one a run, so that a function that
   passes the parameter on to itself is the same instance, not one of a new type at every call *)
let partial_var k kind =
  match Hashtbl.find_opt partial_vars k with
  | Some v -> v
  | None -> let v = fresh_var "p" (PPartial (k, kind)) in Hashtbl.replace partial_vars k v; v

let is_placeholder = function TVar n -> String.length n > 0 && n.[0] = '?' | _ -> false

let rec mentions_placeholder (t : ty) =
  match t with
  | TVar n -> String.length n > 0 && n.[0] = '?'
  | TList t | TSet t | TFrozenSet t | TOptional t | TIter t | TTupleOf t | TCoro t | TJob t | TType t | TMaybe t -> mentions_placeholder t
  | TDict (a, b) | TDictView (_, a, b) -> mentions_placeholder a || mentions_placeholder b
  | TTuple ts | TUnion ts -> List.exists mentions_placeholder ts
  | TFunc (ps, r) -> List.exists mentions_placeholder (r :: ps)
  | TGen (a, b, c) -> List.exists mentions_placeholder [ a; b; c ]
  | _ -> false

let () = mentions_waiting := mentions_placeholder

(* The parameter placeholder an unannotated parameter is declared with, outside an instance. *)
let param_placeholder = TVar "?param"

(* -- joins ------------------------------------------------------------------------------- *)

let equal_hook : (ty -> ty -> bool) ref = ref equal_ty
let union_hook : (ty list -> ty) ref = ref (fun ts -> TUnion ts)

(* Two cdata of different C types as one that takes both (Cdata_check) *)
let cdata_join : (ty -> ty -> ty option) ref = ref (fun _ _ -> None)

let rec bases (c : cls) = c :: (match c.base with Some b -> bases b | None -> [])

(* The joins of the revised design: T | None, and the nearest common user base class; an array of
   C's and a pointer to its items. Numbers and container elements never join. *)
let join_any = ref false   (* with dynamic modules whose types are inferred, an Any and another type are an Any *)
let joins_functions = ref (fun () -> false)   (* (Types.mixed_now) *)
(* Two functions' placeholders in one place: one group from now on *)
let grouped (a : string) (b : string) =
  match Hashtbl.find_opt placeholders a, Hashtbl.find_opt placeholders b with
  | Some (PFunc k), Some (PFunc l) when !joins_functions () ->
    let k = group k and l = group l in
    if k <> l then (Hashtbl.replace grouped_with (max k l) (min k l); touch (); settled_some := true);
    Some (TVar ("?fn:" ^ min k l))
  | _ -> None
let join (a : ty) (b : ty) : ty option =
  let eq = !equal_hook in
  if eq a b then Some a
  else
    let strip = function TOptional t -> (t, true) | TUnion ts when List.exists (( = ) TNone) ts ->
      (match List.filter (( <> ) TNone) ts with [ t ] -> (t, true) | ts -> (!union_hook ts, true)) | t -> (t, false) in
    let (a', an), (b', bn) = (strip a, strip b) in
    let opt t n = if n then !union_hook [ t; TNone ] else t in
    match (a', b') with
    | TAny, _ | _, TAny when !join_any -> Some TAny
    | TNone, t | t, TNone -> Some (opt t true)
    | TVar f, TVar g when f <> g && grouped f g <> None -> Option.map (fun t -> opt t (an || bn)) (grouped f g)
    | _ when eq a' b' -> Some (opt a' (an || bn))
    | _ when !cdata_join a' b' <> None -> Some (opt (Option.get (!cdata_join a' b')) (an || bn))
    | TClass c, TClass d when c.cbuiltin = false && d.cbuiltin = false && c.tparams = [] && d.tparams = [] -> (
      match List.find_opt (fun k -> List.memq k (bases d)) (bases c) with
      | Some k when not k.cbuiltin -> Some (opt (TClass k) (an || bn))
      | _ -> None)
    | _ -> None

(* A function key as messages name it: without its module. *)
let short k =
  if String.length k > 4 && (String.sub k 0 4 = "def@" || String.sub k 0 4 = "lamb") then k
  else match String.index_opt k '.' with Some i -> String.sub k (i + 1) (String.length k - i - 1) | None -> k

(* What a placeholder stands for, as an error names it: a local, a field, a parameter (of
   default None), the elements of one, a result. *)
let describe_placeholder n =
  let starts p k = String.starts_with ~prefix:p k in
  let after c k = match String.rindex_opt k c with Some i -> String.sub k (i + 1) (String.length k - i - 1) | None -> k in
  let before c k = match String.rindex_opt k c with Some i -> String.sub k 0 i | None -> k in
  match Hashtbl.find_opt placeholders n with
  | Some (PPartial (k, kind)) when starts "param@" k ->
    (* param@FKEY#i:NAME *)
    let fkey = before '#' (String.sub k 6 (String.length k - 6)) in
    Printf.sprintf "parameter %s of %s (None where a call leaves it out)" (after ':' k) (short fkey)
  | Some (PPartial (k, kind)) ->
    let k = before '#' k in
    let what =
      if starts "local@" k then after ':' k
      else if starts "field@" k then "self." ^ after '.' k
      else "a value" in
    (match kind with
     | "elt" -> "the elements of " ^ what
     | "key" -> "the keys of " ^ what
     | "value" -> "the values of " ^ what
     | _ -> what)
  | Some (PRet i) -> "the result of " ^ short i.fkey
  | Some (PYield i) -> "what " ^ short i.fkey ^ " yields"
  | Some (PFunc k) -> "the function " ^ short k
  | None -> "a value"

(* An error's message without the placeholders of an inference run (?p2): each written as
   <unknown>, and what the first stands for named, with an annotation to add. *)
let reword msg =
  let b = Buffer.create (String.length msg) and first = ref None in
  let n = String.length msg in
  let is_lower c = c >= 'a' && c <= 'z' and is_digit c = c >= '0' && c <= '9' in
  let rec go i =
    if i >= n then ()
    else if msg.[i] = '?' && i + 1 < n && is_lower msg.[i + 1] then begin
      let j = ref (i + 1) in
      while !j < n && is_lower msg.[!j] do incr j done;
      while !j < n && is_digit msg.[!j] do incr j done;
      if !j < n && msg.[!j] = '\'' then incr j;
      if !first = None then first := Some (String.sub msg i (!j - i));
      Buffer.add_string b "<unknown>";
      go !j
    end else (Buffer.add_char b msg.[i]; go (i + 1)) in
  go 0;
  match !first with
  | None -> msg
  | Some t ->
    Printf.sprintf "%s: the type of %s could not be determined; add a type annotation" (Buffer.contents b) (describe_placeholder t)

(* The instance innermost on the stack. *)
let current () = match !stack with i :: _ -> Some i | [] -> None
