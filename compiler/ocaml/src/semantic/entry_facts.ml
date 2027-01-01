(* SPDX-License-Identifier: MIT *)
(* What holds where a function starts, over the whole program (docs/design/program-ranges.md, "Lengths at a call"): how many items
   a list has at least that is given to a parameter, or that a field of `self` holds, at every call of the function; and the ranges
   of its int parameters (Field_ranges). Relations proves indexes with them that it cannot prove of a function alone: of
   `self._v[i]` in `_swap(self, i, j)` it knows neither how long the list is nor what i is.

   A question is a list that an index of a function reads and that nothing proves long enough. Its callers are walked by Relations,
   which tells what is known of the list at the call; a caller that has the list from its own is asked about in turn. A fixed point from
   above: no call met yet, then the least of the lengths at the calls, until nothing changes. A call that Relations did not come to (code
   that does not run, a body past its limits) knows nothing.

   After Field_ranges, on the bodies that are lowered. Only for functions that calls by name alone run (Field_ranges.named_only), and
   where no other thread may change a list (Relations.alone). *)

open Hir
module Rel = Relations

type question = string * Rel.held

(* The function that a call by name runs, with its parameters *)
let target = function
  | Func ({ extern = None; _ } as f) -> Some (func_key f, 0, f.fsig.params)
  | (Method ({ mhost = None; _ } as m) | Super ({ mhost = None; _ } as m)) -> Some (meth_key m, 1, m.msig.params)
  | _ -> None

let rec calls_in acc (b : stmt list) = List.fold_left (fun acc (s : stmt) ->
    let acc = List.fold_left calls_of acc (stmt_exprs s) in
    List.fold_left calls_in acc (stmt_blocks s)) acc b
and calls_of acc (x : expr) =
  let acc = match x.e with
    | Call (c, xs, _) -> (match target c with Some (k, first, ps) when Hashtbl.mem Field_ranges.named_only k -> (x, k, first, ps, xs) :: acc | _ -> acc)
    | Comp (b, _) -> calls_in acc b
    | _ -> acc in
  List.fold_left calls_of acc (children x)

let most_rounds = 12

let rec listed (t : ty) = match t with TList _ -> true | TLiteral (t, _) -> listed t | _ -> false

(* Of the list expression [l] of a function: the question of it, where the function has it from its caller *)
let from_caller (params : param list) assigned (l : expr) : (Rel.held * ty) option =
  if not (listed l.ty) then None
  else match l.e with
    | Local v when List.exists (fun (p : param) -> p.pvar == v) params && not v.boxed && not (List.mem v.vid (Lazy.force assigned)) -> Some (Rel.Parameter v.vid, l.ty)
    | Field ({ e = Self; _ }, _, f) -> Some (Rel.Own f.fname, l.ty)
    | _ -> None

(* The indexes of a body with their lists *)
let indexed (b : stmt list) =
  let out = ref [] in
  List.iter (iter_stmt (fun (s : stmt) ->
      (match s.s with SetIndex (l, _, _) | AugIndex (l, _, _, _) -> out := l :: !out | _ -> ());
      List.iter (iter_expr (fun (x : expr) -> match x.e with Index (l, _) -> out := l :: !out | _ -> ())) (stmt_exprs s))) b;
  !out

(* Whether an operation of the program is proven now that was not: the analyses are to be made again (Passes.analyse_again) *)
let program (p : program) : bool =
  Rel.forget_starts ();
  if not !Rel.alone || !Rel.off || !Certificates.file <> None || Hashtbl.length Field_ranges.named_only = 0 then false
  else begin
    let bodies = Field_ranges.bodies p in
    let body_key = Hashtbl.create 64 in
    Hashtbl.iter (fun k (_, (b : stmt list)) -> match b with s :: _ -> Hashtbl.add body_key s.id (b, k) | [] -> ()) Field_ranges.named_only;
    let key_of (b : stmt list) = match b with
      | s :: _ -> Option.map snd (List.find_opt (fun (b', _) -> b' == b) (Hashtbl.find_all body_key s.id))
      | [] -> None in
    let bodies = List.map (fun (ps, b) -> (ps, b, key_of b, lazy (Ranges.defined_ids b), lazy (calls_in [] b))) bodies in
    (* -- the questions *)
    let types : (question, ty) Hashtbl.t = Hashtbl.create 16 in
    let least : (question, int) Hashtbl.t = Hashtbl.create 16 in
    let ask k held ty more = let q = (k, held) in
      (* (a new object has no field yet) *)
      if Hashtbl.mem least q || (match held with Rel.Own _ -> String.ends_with ~suffix:"__init__" (Field_ranges.written_name k) | _ -> false) then more
      else (Hashtbl.replace least q max_int; Hashtbl.replace types q ty; q :: more) in
    let first = List.fold_left (fun acc (ps, b, key, assigned, _) -> match key with
        | None -> acc
        | Some k -> List.fold_left (fun acc (l : expr) -> match Rel.index l with
            | Rel.Inside -> acc
            | _ -> (match from_caller ps assigned l with Some (h, t) -> ask k h t acc | None -> acc)) acc (indexed b)) [] bodies in
    (* (what the caller itself has from its caller) *)
    let place (h : Rel.held) first (ps : param list) = match h with
      | Rel.Parameter v ->
        let rec go i = function (q : param) :: rest -> if q.pvar.vid = v then Some i else go (i + 1) rest | [] -> None in
        go first ps
      | Rel.Own _ -> if first = 1 then Some 0 else None in
    let passed h first ps (xs : expr list) = Option.bind (place h first ps) (List.nth_opt xs) in
    let rec spread = function
      | [] -> ()
      | (k, h) :: rest ->
        let t = Hashtbl.find types (k, h) in
        let more = List.fold_left (fun acc (ps, _, key, assigned, calls) -> match key with
            | None -> acc
            | Some caller -> List.fold_left (fun acc (_, k', first, ps', xs) ->
                if k' <> k || xs = [] then acc
                else match h, passed h first ps' xs with
                  | Rel.Own f, Some { e = Self; _ } -> ask caller (Rel.Own f) t acc
                  | Rel.Parameter _, Some x -> (match from_caller ps assigned x with Some (h, t) -> ask caller h t acc | None -> acc)
                  | _ -> acc) acc (Lazy.force calls)) [] bodies in
        spread (more @ rest) in
    spread first;
    let asked_by = Hashtbl.create 16 in
    Hashtbl.iter (fun (k, h) _ -> Hashtbl.add asked_by k h) least;
    let texts = Hashtbl.create 8 in
    List.iter (fun (m : module_) -> Hashtbl.replace texts m.mod_name (Ranges.source_text m.source)) p.modules;
    let text (_ : loc) = "a list" in
    let vars (ps : param list) = List.map (fun (q : param) -> q.pvar) ps in
    let small b = match b with Ranges.Fin n -> Option.map Int64.to_int (Syntax.Bigint.to_int64 n) | _ -> None in
    Rel.start_ints := (fun v -> match Field_ranges.param v with
        | Some r -> Some (small r.lo, small r.hi)
        | None -> None);
    let state () =
      Hashtbl.reset Rel.starts;
      let by = Hashtbl.create 16 in
      Hashtbl.iter (fun ((k, h) as q) n -> if n > 0 && n < max_int then Hashtbl.replace by k ((h, Hashtbl.find types q, n) :: Option.value (Hashtbl.find_opt by k) ~default:[])) least;
      Hashtbl.iter (Hashtbl.replace Rel.starts) by in
    let callers = List.filter (fun (_, _, _, _, calls) -> List.exists (fun (_, k, _, _, _) -> Hashtbl.mem asked_by k) (Lazy.force calls)) bodies in
    let unreached = ref true in   (* (a function that no call was met of is not looked at) *)
    let round () =
      state ();
      let found = Hashtbl.create 16 in
      let give q n = Hashtbl.replace found q (min n (Option.value (Hashtbl.find_opt found q) ~default:max_int)) in
      List.iter (fun (ps, b, key, _, calls) ->
          let waits = !unreached && match key with Some k -> List.exists (fun h -> Hashtbl.find least (k, h) = max_int) (Hashtbl.find_all asked_by k) | None -> false in
          if not waits then begin
            let met = Rel.Phys.create 16 in
            Rel.on_call := Some (fun x c ~length ->
                match target c, x.e with
                | Some (k, first, ps'), Call (_, xs, _) when Hashtbl.mem asked_by k ->
                  Rel.Phys.replace met x ();
                  List.iter (fun h -> give (k, h) (match place h first ps' with
                      | Some i when i < List.length xs -> length i (match h with Rel.Own f -> Some f | Rel.Parameter _ -> None)
                      | _ -> 0)) (Hashtbl.find_all asked_by k)
                | _ -> ());
            Rel.again_of ~key:(Option.value key ~default:"") ~name:"" ~text ~params:(vars ps) b;
            Rel.on_call := None;
            List.iter (fun (x, k, _, _, _) -> if not (Rel.Phys.mem met x) then List.iter (fun h -> give (k, h) 0) (Hashtbl.find_all asked_by k)) (Lazy.force calls)
          end) callers;
      let changed = ref false in
      Hashtbl.iter (fun q n -> if n < Hashtbl.find least q then (changed := true; Hashtbl.replace least q n)) found;
      !changed in
    let saved = !Rel.asked_of_call in
    Rel.asked_of_call := (fun c xs -> match target c with
        | Some (k, first, ps) when Hashtbl.mem asked_by k ->
          List.fold_left (fun (args, names) h -> match h with
              | Rel.Own f -> (args, f :: names)
              | Rel.Parameter _ -> ((match passed h first ps xs with Some x -> x :: args | None -> args), names)) ([], []) (Hashtbl.find_all asked_by k)
        | _ -> ([], []));
    Fun.protect ~finally:(fun () -> Rel.asked_of_call := saved; Rel.on_call := None) (fun () ->
        if Hashtbl.length least > 0 then begin
          let rec settle n = if round () then (if n = 0 then Hashtbl.filter_map_inplace (fun _ _ -> Some 0) least else settle (n - 1)) in
          settle most_rounds;
          (* what no call gives: a function that does not run, looked at with nothing known *)
          if Hashtbl.fold (fun _ n any -> any || n = max_int) least false then begin
            unreached := false;
            Hashtbl.filter_map_inplace (fun _ n -> Some (if n = max_int then 0 else n)) least;
            settle most_rounds
          end
        end;
        state ());
    (* -- whether anything is proven by it: the functions that something is known of, again *)
    let answers b = List.fold_left (fun n l -> match Rel.index l with Rel.Inside -> n + 2 | Safe -> n + 1 | Kept _ -> n) 0 (indexed b) in
    List.fold_left (fun better (ps, b, key, _, _) -> match key with
        | Some k when (Hashtbl.mem Rel.starts k || List.exists (fun (q : param) -> Field_ranges.param q.pvar <> None) ps) && indexed b <> [] ->
          let before = answers b in
          Rel.again_of ~key:k ~name:"" ~text ~params:(vars ps) b;
          answers b > before || better
        | _ -> better) false bodies
  end
