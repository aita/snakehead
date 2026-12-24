(* SPDX-License-Identifier: MIT *)
(* The whole-program facts a function's lowering reads (B6, the disk cache of checked
   state).

   Lowering is not a function of a module's own checked HIR alone: it also reads facts the
   checker and the whole-program analyses left on other modules and in global tables — whether a
   callee may raise and what (Semantic.Effects.callee_raises), whether it counts its depth or its
   entry is a safe point (counts_func, polls_at_entry_func, the recursive set), whether a class's
   fields may be read before they are set (Semantic.Unset), whether a statement's loop polls, and
   the type-to-raises map a function value is called through (Effects.value_raises). A cache that
   skips lowering a module whose own HIR is unchanged is sound only if the facts its lowering
   read are unchanged too, so the cache's key is the module's HIR digest *and* this record.

   The record is a list of (kind, id, value) reads, grouped by the function, method or class
   whose lowering made them (the owner). [kind] names the fact ("raises", "counts", "recursive",
   "polls", "fails", "value-raises", "unset-order", ...); [id] identifies the entity by a name
   that does not move (a function's module and C++ name, a Hir.meth_key, a class's qualified
   name, a statement id) and [value] is the fact as the lowering read it, so that two records can
   be compared for equality. The values are
   the lowering's own: a record read on one build can be re-derived on another by reading the
   same facts from the freshly checked program (that re-derivation, and the cache format, are the
   next part of B6; this module only records).

   Recording is off unless [start] is called (Lowering.Decls does so when --timings is on), so an
   ordinary build pays a flag test per accessor and nothing else. *)

open Hir

(* Whether a lowering is recording now. *)
let enabled = ref false

(* The owners whose lowering is running, innermost first: a function's, method's or class's
   stable key, or "module" at a module's top level (outside a function or class). *)
let owners : string list ref = ref []

(* (owner, kind, id) -> value, and the order the reads first came in, so a record is stable
   whatever order lowering visits the entities in. *)
let values : (string * string * string, string) Hashtbl.t = Hashtbl.create 256
let order : (string * string * string) list ref = ref []

let reset () =
  Hashtbl.reset values;
  order := [];
  owners := []

(* Begin recording a module's lowering. *)
let start () =
  enabled := true;
  reset ()

(* End it; [take] must have been called first. *)
let stop () = enabled := false

let current_owner () = match !owners with o :: _ -> o | [] -> "module"

(* The facts read before the lowering, by a rewrite of the HIR (Opt), for the body they decided on
   (its Hir.func_key or meth_key): its lowering's record holds them too. Kept only where the build
   is timed, as the record is. Lifetime: one program (forget_carried). *)
let carried : (string, (string * string * string) list) Hashtbl.t = Hashtbl.create 16
let forget_carried () = Hashtbl.reset carried

(* A function, method or class whose lowering is about to run; [body]: the key of its body, whose
   carried facts are its first reads. *)
let enter ?body owner =
  if !enabled then begin
    owners := owner :: !owners;
    List.iter (fun (kind, id, value) ->
        let key = (owner, kind, id) in
        if not (Hashtbl.mem values key) then begin
          Hashtbl.replace values key value;
          order := key :: !order
        end) (Option.value (Option.bind body (Hashtbl.find_opt carried)) ~default:[])
  end
let leave () = match !owners with _ :: t -> owners := t | [] -> ()

(* Lowering read the fact [kind] of entity [id]: it is [value ()], computed only when recording
   (the notes sit in hot accessors the checker and the analyses also call). The first read of one
   fact under one owner is kept; a later one (the same fact, read again) does not change it. *)
let note kind id value =
  if !enabled then begin
    let key = (current_owner (), kind, id) in
    if not (Hashtbl.mem values key) then begin
      Hashtbl.replace values key (value ());
      order := key :: !order
    end
  end

(* The module's record, in a deterministic order: by owner, then kind and id, so a digest of it
   is independent of the order lowering happened to read the facts in. *)
let take () : (string * (string * string) list) list =
  let sorted =
    List.sort compare
      (List.rev_map (fun ((o, k, i) as key) -> (o, k, i, Hashtbl.find values key)) !order) in
  let owners = List.sort_uniq compare (List.map (fun (o, _, _, _) -> o) sorted) in
  List.map (fun o ->
      let reads = List.filter_map (fun (o', k, i, v) -> if o' = o then Some (k ^ ":" ^ i, v) else None) sorted in
      (o, List.sort compare reads)) owners

(* Run [f], keeping the facts it reads for the lowering of the body [key] names. *)
let carrying key f =
  if not !Syntax.Timing.enabled then f ()
  else begin
    start ();
    owners := [ key ];
    Fun.protect f ~finally:(fun () ->
        let reads = List.rev_map (fun ((_, kind, id) as k) -> (kind, id, Hashtbl.find values k)) !order in
        (* (the instances of a constrained generic function have its key: all their reads) *)
        if reads <> [] then Hashtbl.replace carried key (Option.value (Hashtbl.find_opt carried key) ~default:[] @ reads);
        stop ())
  end
