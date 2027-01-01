(* SPDX-License-Identifier: MIT *)
(* The stage of rewrites of the HIR (docs/design/hir-opt.md): each rewrite, in this fixed order,
   over every body of the program, the standard modules' too, for both back ends. The program was
   judged before (Semantic.Passes.analyse); where a body changed, the analyses run again, so that
   what the back ends read is of the code they compile. *)

open Hir
module Rewrite = Rewrite
module Spread = Spread

let rewrites : Rewrite.t list = [ Inline.rewrite; Simplify.rewrite; Literals.rewrite; Spread.rewrite; Fuse_prints.rewrite; Concat.rewrite; Probe.rewrite; Bounds.rewrite ]

(* -- the switches ------------------------------------------------------------------ *)

(* The rewrites left out, by name. Lifetime: the process; the command sets it (configure). *)
let off : string list ref = ref []

(* What a development build leaves out that says nothing of it *)
let in_development = [ Inline.rewrite.name ]

(* (the quick copies of loops are made by the lowering: Lowering.Quick) *)
let quick = "quick"
(* (what fails into a clause that cannot tell is a jump: made by the back ends, Semantic.Quiet) *)
let branch = Semantic.Quiet.name
let all = List.map (fun (r : Rewrite.t) -> r.name) rewrites @ [ quick; branch ]
let quick_loops () = not (List.mem quick !off)
let branches () = not (List.mem branch !off)

let check_name ~where n =
  if not (List.mem n all) then failwith (Printf.sprintf "%s: there is no rewrite %S (%s)" where n (String.concat ", " all))

let names ~where text =
  let ns = List.filter (fun n -> n <> "") (List.map String.trim (String.split_on_char ',' text)) in
  List.iter (check_name ~where) ns;
  if ns = [] then failwith (where ^ " names no rewrite");
  ns

(* [inline]: whether functions go into the places of their calls, which is for the speed of an optimised native build: not
   for a build for size, nor the dev profile, whose functions a debugger steps into as written, nor WebAssembly, whose
   fatal errors read the functions from the engine's stack. SNAKEHEAD_INLINE=1 has it in every build, for a test *)
let inlines ~inline = match Sys.getenv_opt "SNAKEHEAD_INLINE" with Some "1" -> true | Some "0" -> false | _ -> inline

(* What to leave out: the command line's -X no-opt[=NAMES] ([Some ""]: all), then the environment's
   SNAKEHEAD_NO_OPT (1: all; 0 or empty: not set), then the project's opt in [build]. [small]: a build for size
   (opt-level = "s"), which has no loop twice. *)
let configure ~inline ~small ~(command : string option) ~(project : Semantic.Project.opt) =
  off := (if inlines ~inline then [] else [ Inline.rewrite.name ]) @ (if small then [ Bounds.rewrite.name; quick ] else []) @ (match (command, Sys.getenv_opt "SNAKEHEAD_NO_OPT", project) with
      | Some "", _, _ -> all
      | Some text, _, _ -> names ~where:"-X no-opt" text
      | None, Some "1", _ -> all
      | None, Some text, _ when text <> "" && text <> "0" -> names ~where:"SNAKEHEAD_NO_OPT" text
      | None, _, Semantic.Project.Opt_all -> []
      | None, _, Opt_none -> all
      | None, _, Opt_only ns ->
        List.iter (check_name ~where:"opt in [build]") ns;
        List.filter (fun n -> not (List.mem n ns)) all)

(* The setting as a key of a build's inputs *)
let key () = "opt " ^ String.concat "," (List.filter (fun n -> not (List.mem n !off)) all)

(* -- running them ------------------------------------------------------------------ *)

(* What the rewrites found in one module, in the order of the source *)
type report = (string * Rewrite.verdict list) list

(* A body's rewrites, one after another: the body, whether any changed it, and what they met. The
   facts a rewrite reads are kept for the lowering of the function they are of ([owner],
   Semantic.Facts.carry). *)
let rewrite_body ~owner ~params active (body : stmt list) =
  Rewrite.owner := owner;
  Semantic.Facts.carrying owner @@ fun () ->
  Semantic.Effects.with_ranges params body @@ fun () ->
  List.fold_left (fun (b, changed, met) (r : Rewrite.t) ->
      let cx = { Rewrite.rule_ = r.name; changed = false; verdicts = [] } in
      let after = r.body cx b in
      ((if cx.changed then after else b), changed || cx.changed, met @ List.rev cx.verdicts)) (body, false, []) active

(* A function of the VM's has 256 registers: each local has one, and an expression holds the operands
   evaluated before the one it is at. A body that rewritten may come near that is left as it is written: it
   is accepted, or not, as without the rewrites. *)
let most_registers = 200

let registers (params : param list) (body : stmt list) =
  (* (a comprehension's block at the comprehension alone: asked of each expression around it as well, nested ones never end) *)
  let rec held (x : expr) =
    match x.e with
    | Comp (b, _) -> max 1 (block b)
    | _ -> List.fold_left max 1 (List.mapi (fun i y -> i + held y) (children x))
  and block b = List.fold_left max 0 (List.map held (own_exprs b)) in
  let vars = List.fold_left (fun acc (p : param) -> if List.memq p.pvar acc then acc else p.pvar :: acc)
      (Semantic.Cpp_shape.collect_vars [] body) params in
  List.length vars + block body

let run_all ~vm active (p : program) : report =
  if active = [] then []
  else Syntax.Timing.phase "opt" @@ fun () ->
    let any = ref false in
    Semantic.Facts.forget_carried ();
    let modules = List.map (fun (m : module_) -> (m.mod_name, (m, ref []))) p.modules in
    let one ~md ~owner ~params ~set body =
      match List.assoc_opt md modules with
      | None -> false
      | Some (m, met) ->
        enter_mod md;
        let after, changed, found = rewrite_body ~owner ~params active body in
        let changed = changed && not (vm && registers params after > most_registers) in
        met := !met @ found;
        if changed then (any := true; set (Rewrite.renumber m.stmt_locs after));
        changed in
    (* a constrained generic function: its instances alone, then its body of theirs *)
    let instances = Semantic.Hold.of_instances in
    (* each function once: an instance of a constrained generic function is beside it *)
    let seen = Hashtbl.create 64 in
    let rec func (f : func) =
      let key = func_key f in
      if not (List.memq f (Hashtbl.find_all seen key)) then begin
        Hashtbl.add seen key f;
        body_of f
      end
    and body_of (f : func) =
      if f.mono = [] then ignore (one ~md:f.fmod ~owner:(func_key f) ~params:f.fsig.params ~set:(fun b -> f.body <- b) f.body)
      else begin
        let before = List.map (fun (_, (g : func)) -> g.body) f.mono in
        List.iter (fun (_, g) -> func g) f.mono;
        if not (List.for_all2 (fun b (_, (g : func)) -> b == g.body) before f.mono) then
          f.body <- instances ~at:f.floc_ f.fsig.params (List.map (fun (_, (g : func)) -> (g.fsig.params, g.body)) f.mono)
      end in
    let meth_body (me : meth) =
      one ~md:me.mcls.cmod ~owner:(meth_key me) ~params:me.msig.params ~set:(fun b -> me.mbody <- b) me.mbody in
    let meth (me : meth) =
      if me.mmono = [] then ignore (meth_body me)
      else if List.fold_left (fun any (_, g) -> meth_body g || any) false me.mmono then
        me.mbody <- instances ~at:me.mloc me.msig.params (List.map (fun (_, (g : meth)) -> (g.msig.params, g.mbody)) me.mmono) in
    List.iter func (program_funcs p);
    List.iter meth (program_meths p);
    if !any then begin
      try Semantic.Passes.analyse_again ~rewritten:true p
      with Syntax.Diag.Error (l, why) ->
        failwith (Printf.sprintf "internal error: a rewrite of the HIR made what the checker refuses (-X no-opt compiles the program): %s"
                    (Syntax.Diag.format ~file:!Syntax.Diag.file l why))
    end;
    enter_mod p.root.mod_name;
    List.map (fun (md, (_, met)) ->
        let place (v : Rewrite.verdict) = (v.at.line, v.at.col) in
        (* (an instance of a constrained generic function meets what the others do: once) *)
        let once = List.fold_left (fun acc v -> if List.mem v acc then acc else v :: acc) [] !met in
        (md, List.stable_sort (fun a b -> compare (place a) (place b)) (List.rev once))) modules

(* [vm]: for the register VM, whose instructions weigh otherwise: a rewrite may leave what is
   cheaper there as it is *)
let run ?(vm = false) (p : program) : report =
  Fuse_prints.for_vm := vm;
  Literals.for_vm := vm;
  Hashtbl.reset Inline.sizes;
  (* (the VM's code has calls taken in of its own: Vm.Inline) *)
  run_all ~vm (List.filter (fun (r : Rewrite.t) -> not (List.mem r.name !off || (vm && r == Inline.rewrite))) rewrites) p

(* What a program with dynamic code is, checked, whatever the switches say (Lend) *)
let () = Semantic.Front.lend := fun p -> Semantic.Given.fix p; Lend.prepare p; ignore (run_all ~vm:false [ Lend.rewrite; Lend.own; Lend.hand ] p)

(* snakehead check --report=rewrites: a line for each candidate *)
let lines (vs : Rewrite.verdict list) =
  List.map (fun (v : Rewrite.verdict) ->
      Printf.sprintf "%d: %s: %s%s" v.at.line v.rule v.what (match v.refused with None -> "" | Some why -> ": not rewritten: " ^ why)) vs
