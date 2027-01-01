(* SPDX-License-Identifier: MIT *)
(* The functions and methods whose callers may be relied on to keep the arguments (Shadow's lenders; an experiment,
   SNAKEHEAD_CALLER_ROOTS, docs/design/caller-roots.md): those that only calls the lowering writes reach (Lexpr.lcall), each of which marks
   what it gives. Not one that is a value anywhere (a key function, a thread's target, a callback, a boxed method), that the runtime calls
   by name, that another overrides or a Protocol may call, a generator (its arguments are its object's fields), nor a closure. Not in a
   program with a host, with C functions, or that loads modules: what calls its functions is not seen. *)

open Hir

let closed : (string, unit) Hashtbl.t = Hashtbl.create 64

let key_of = function
  | Func f | Generic (f, _) -> Some (func_key f)
  | Method m | GenericMethod (m, _) | Super m -> Some (Printf.sprintf "m:%s:%s.%s:%d" (generic_of m.mcls).cmod (generic_of m.mcls).cname m.mname m.mloc.line)
  | Ctor _ | Builtin _ -> None

let is_closed callee = !Shadow.lending && (match key_of callee with Some k -> Hashtbl.mem closed k | None -> false)
let named callee name = if !Shadow.lending then match key_of callee with Some k -> Shadow.lent_name k name | None -> name else name

(* [tabled]: dynamic code finds the class's methods in a table (Dyn_tables), its subclasses' among them *)
let start ~whole ~(tabled : cls -> bool) ~(func_variants : func -> func list) ~(meth_variants : meth -> meth list) (p : program) =
  Hashtbl.reset closed;
  Shadow.lending := false;
  if Lazy.force Shadow.policy <> Shadow.Never && Lazy.force Shadow.mode = Shadow.Live && whole && (not !program_reflects) && not (Semantic.Ffi.program_uses ()) then begin
    let values : (string, unit) Hashtbl.t = Hashtbl.create 16 in
    let of_protocol = Hashtbl.create 16 in
    List.iter (fun (c : cls) -> if is_protocol c then List.iter (fun (m : meth) -> Hashtbl.replace of_protocol m.mname ()) c.methods) !all_classes;
    let rec expr (x : expr) =
      (match x.e with
       | FuncRef f | GenericRef (f, _) -> Option.iter (fun k -> Hashtbl.replace values k ()) (key_of (Func f))
       | BoundMethod (_, m) | Operator (_, _, m, _, _) -> Option.iter (fun k -> Hashtbl.replace values k ()) (key_of (Method m))
       | Comp (b, _) -> block b
       | _ -> ());
      List.iter expr (children x)
    and block b = List.iter expr (block_exprs b) in
    let apart = Semantic.Library_apart.apart () in
    let mine m = not (apart && Semantic.Stdmods.is_std_module m) in
    let candidates = ref [] in
    let consider callee = Option.iter (fun k -> candidates := k :: !candidates) (key_of callee) in
    List.iter (fun (m : module_) ->
        List.iter (function
            | IFunc f ->
              block f.body;
              List.iter (fun (_, (g : func)) -> block g.body) f.mono;
              List.iter (fun (q : param) -> Option.iter expr q.pdefault) f.fsig.params;
              if mine f.fmod && f.extern = None && f.generator = None && f.mono = [] && f.captures = [] && func_variants f = [] && m.main != Some f
                 && not (Semantic.Names.is_made f.name) && not (Hashtbl.mem Semantic.Types.dynamic_mods f.fmod) then consider (Func f)
            | IConst k -> expr k.kvalue
            | IEnum _ -> ()
            | IClass c ->
              List.iter (fun (f : field) -> Option.iter expr f.fdefault; Option.iter expr f.fopts.ffactory_x) c.fields;
              List.iter (fun (me : meth) ->
                  block me.mbody;
                  List.iter (fun (q : param) -> Option.iter expr q.pdefault) me.msig.params;
                  let above = match c.base with Some b -> find_method b me.mname <> None | None -> false in
                  let rec in_table (c : cls) = tabled c || List.exists (fun k -> in_table (generic_of k)) c.subclasses in
                  if (not (in_table c)) && mine c.cmod && c.chost = None && me.mhost = None && me.mmono = [] && (not me.mvirtual) && me.moverrides = [] && (not above) && not c.value
                     && not (is_property me) && not (static_member me) && not (String.starts_with ~prefix:"__" me.mname) && meth_variants me = []
                     && not (Hashtbl.mem of_protocol me.mname) && not (Hashtbl.mem Semantic.Types.dynamic_mods c.cmod)
                     && c.ckind = CKPlain && not (List.exists (fun (a, b) -> a == me || b == me) !bridges) then
                    consider (Method me)) c.methods) m.items;
        List.iter (fun ((f : func), _) -> block f.body) m.closures;
        List.iter (fun ((f : func), _) -> block f.body) m.method_closures) p.modules;
    List.iter (fun k -> if not (Hashtbl.mem values k) then Hashtbl.replace closed k ()) !candidates;
    Shadow.lending := Hashtbl.length closed > 0
  end
