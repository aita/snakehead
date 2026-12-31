(* SPDX-License-Identifier: MIT *)
(* Closures that live in the frame of the function making them (snakehead::stack<FnImpl<..>>) instead of on the
   script heap, as Escape's objects do.

   A closure is held by locals, by parameters of the program's functions, and by other closures that captured it. It may
   live in the frame when nothing else ever holds it: every use of a local or a parameter that holds one is a call of it,
   an argument of a function of the program (whose parameter then holds it), an assignment to a plain local, or a capture
   by a closure that lives in a frame itself. Anything else (returned, stored, boxed, given to a method, a built-in or a
   host function) puts it on the heap, and so does what is not seen here at all.

   In a loop the next closure is made in the storage of the last. So there only the calls it is an argument of may hold
   it, and the local it is assigned to, which it may not capture itself and no other closure may. *)

open Hir

type holder = V of int  (** a local, or a parameter *) | C of int  (** a closure, by its number *)

(* Lifetime: one program, from [run] on; the lowering reads it. By the closure's place, then the function itself. *)
let frames : (string * int * int, func) Hashtbl.t = Hashtbl.create 64

let place (f : func) = (f.fmod, f.floc_.line, f.floc_.col)

let has table (f : func) = List.exists (fun g -> g == f) (Hashtbl.find_all table (place f))

(* ([id]: the closure's name for the facts, one that a moved line does not change) *)
let in_frame ~id (f : func) =
  let r = has frames f in
  Facts.note "closure-frame" id (fun () -> if r then "1" else "0"); r

(* A function whose parameters may hold a closure: one with a body here, that runs before the call of it ends. *)
let borrows (f : func) = f.extern = None && f.generator = None && f.mono = []

(* What the frame can hold: a C++ type with no destructor. *)
let rec plain (t : ty) = match t with
  | TTuple ts | TUnion ts -> List.for_all plain ts
  | t -> Escape.frame_field t

type site = { func : func; number : int; owner : int; in_loop : bool; binder : int option }

(* The closures of a function in its frame, and the bytes of it they take, at most. *)
let budget = 1024
let size (f : func) = 24 + (if f.captures_self <> None then 8 else 0) + List.fold_left (fun n (v : var) ->
    n + match v.vty with TTuple ts when not v.boxed -> 8 * List.length ts | TUnion _ when not v.boxed -> 16 | _ -> 8) 0 f.captures

(* The parameters that only ever lend a function value to the call they are of: every use of one is a call of it, a
   function of the program it is given to in turn, or a capture by a closure of which the same is true. So whoever
   made the value, or was given it, is below on the stack while it is called through the parameter (Effects.calls_of
   reads them, by Hir.var.vid). Lifetime: one program. *)
let lending : (int, unit) Hashtbl.t = Hashtbl.create 256

let analyse ~lent_only (p : program) =
  if not lent_only then Hashtbl.reset frames;
  let sites = ref [] and count = ref 0 in
  let into : (holder, holder) Hashtbl.t = Hashtbl.create 1024 in     (* from what is held to what holds it *)
  let params : (int, unit) Hashtbl.t = Hashtbl.create 1024 in
  let escaped : (holder, unit) Hashtbl.t = Hashtbl.create 1024 and work = Queue.create () in
  (* (the other way, to follow what an escape takes with it) *)
  let from : (holder, holder) Hashtbl.t = Hashtbl.create 1024 in
  let mark h = if not (Hashtbl.mem escaped h) then (Hashtbl.replace escaped h (); Queue.add h work) in
  let flow a b = Hashtbl.add into a b; Hashtbl.add from b a in
  let known = Hashtbl.create 1024 and owners = ref 0 in
  List.iter (fun f -> Hashtbl.add known (place f) f) (program_funcs p);
  let body ~owner ~heap (stmts : stmt list) =
    let rec closure ~in_loop ?binder (f : func) =
      incr count;
      let c = C !count in
      sites := { func = f; number = !count; owner; in_loop; binder } :: !sites;
      if heap || not (has known f) || not (List.for_all (fun (v : var) -> v.boxed || plain v.vty) f.captures) then mark c;
      List.iter (fun (v : var) -> flow (V v.vid) c) f.captures;
      c
    (* a value that may be a closure, where what then holds it is known *)
    and held loop (x : expr) : holder option = match x.e with
      | Local v when not v.boxed && v.vglobal = None -> Some (V v.vid)
      | Closure f -> Some (closure ~in_loop:loop f)
      | Widen x when (match x.ty with TFunc _ -> true | _ -> false) -> held loop x
      | _ -> None
    and ex loop (e : expr) = match e.e with
      | Local v -> mark (V v.vid)
      | Closure f -> mark (closure ~in_loop:loop f)
      | CallValue (callee, args, _) ->
        (match callee.e with Local _ -> () | _ -> ex loop callee);
        List.iter (ex loop) args
      | Call ((Func f | Generic (f, _)), args, _) when borrows f && List.length args = List.length f.fsig.params ->
        List.iter2 (fun x (q : param) -> match x.ty with
            | TFunc _ | TOptional (TFunc _) ->
              (match held loop x with Some h -> flow h (V q.pvar.vid) | None -> ex loop x)
            | _ -> ex loop x) args f.fsig.params
      | Comp (ss, v) -> mark (V v.vid); List.iter (st true) ss
      | IsNone ({ e = Local _; _ }, _) -> ()
      | _ -> List.iter (ex loop) (children e)
    and st loop (s : stmt) =
      (match s.s with
       | Assign (v, ({ e = Closure f; _ })) when not v.boxed && v.vglobal = None -> flow (closure ~in_loop:loop ~binder:v.vid f) (V v.vid)
       | Assign (v, ({ e = Local w; _ })) when not v.boxed && v.vglobal = None && not w.boxed && w.vglobal = None -> flow (V w.vid) (V v.vid)
       (* (a while's condition runs at each iteration) *)
       | While _ -> List.iter (ex true) (stmt_exprs s)
       | _ -> List.iter (ex loop) (stmt_exprs s));
      let inner = match s.s with While _ | ForRange _ | ForList _ | ForIter _ -> true | _ -> loop in
      List.iter (List.iter (st inner)) (stmt_blocks s) in
    List.iter (st false) stmts in
  let func (f : func) =
    incr owners;
    List.iter (fun (q : param) -> Hashtbl.replace params q.pvar.vid (); if not (borrows f) then mark (V q.pvar.vid)) f.fsig.params;
    body ~owner:!owners ~heap:(f.generator <> None) f.body in
  List.iter func (program_funcs p);
  List.iter (fun (f : func) -> List.iter (fun (_, g) -> func g) f.mono) (program_funcs p);
  List.iter (fun (m : meth) ->
      incr owners;
      List.iter (fun (q : param) -> Hashtbl.replace params q.pvar.vid (); mark (V q.pvar.vid)) m.msig.params;
      body ~owner:!owners ~heap:false m.mbody) (program_meths p);
  let settle () = while not (Queue.is_empty work) do
      let h = Queue.pop work in
      List.iter mark (Hashtbl.find_all from h)
    done in
  settle ();
  if lent_only then begin
    Hashtbl.reset lending;
    Hashtbl.iter (fun v () -> if not (Hashtbl.mem escaped (V v)) then Hashtbl.replace lending v ()) params
  end else
  (* the loops' rule *)
  List.iter (fun s ->
      let is_param = function V v -> Hashtbl.mem params v | C _ -> false in
      let mine = Hashtbl.find_all into (C s.number) in
      let fine = match s.binder with
        | None -> List.for_all is_param mine
        | Some b -> mine = [ V b ] && List.for_all is_param (Hashtbl.find_all into (V b)) && not (List.exists (fun (v : var) -> v.vid = b) s.func.captures) in
      if s.in_loop && not fine then mark (C s.number)) !sites;
  settle ();
  (* (one that no room is left for goes on the heap, and what it holds with it: nothing on the heap refers to a frame) *)
  let rec choose () =
    Hashtbl.reset frames;
    let used = Hashtbl.create 64 and on_heap : (string * int * int, func) Hashtbl.t = Hashtbl.create 64 and full = ref false in
    List.iter (fun s -> if Hashtbl.mem escaped (C s.number) then Hashtbl.add on_heap (place s.func) s.func) !sites;
    List.iter (fun s ->
        if not (has on_heap s.func) && (s.func.captures <> [] || s.func.captures_self <> None) && not (has frames s.func) then begin
          let n = Option.value (Hashtbl.find_opt used s.owner) ~default:0 + size s.func in
          if n <= budget then (Hashtbl.replace used s.owner n; Hashtbl.add frames (place s.func) s.func)
          else (mark (C s.number); full := true)
        end) (List.rev !sites);
    if !full then (settle (); choose ()) in
  choose ()

let run (p : program) = analyse ~lent_only:false p
let find_lending (p : program) = analyse ~lent_only:true p
