(* SPDX-License-Identifier: MIT *)
(* Functions that a method is given and only calls: `for_each(self, fn)`, whose body has `fn(x)` and nothing else of fn.

   A function value is an object of the heap that is called through its table. A method of this kind is a C++ template of its
   parameter's type instead (Lower.Decls), so a call that gives it a lambda, a nested def or a method of an object gives it the
   closure itself: no object is made, and the C++ compiler sees the body in the loop that calls it. What the method does, and
   what a traceback says of it, stays.

   Which method: one that C++ calls by its name alone (no override of it, no value made of it, no host's or generic one), of a class
   that is none; which parameter: of a function type, without a default, that the body reads only to call it, outside any closure. A local
   that holds a closure for such calls alone (`def each(x): ...`, then `xs.for_each(each)`) is the closure too.

   In optimised builds of programs with dynamic code: elsewhere every such call would be compiled once more for little. *)
open Hir

let on = ref false   (* Lifetime: the process (the command line) *)

(* By the variable's id: the C++ type of such a parameter; the closure that such a local is. Lifetime: one program *)
let params : (int, string) Hashtbl.t = Hashtbl.create 16
let locals : (int, func) Hashtbl.t = Hashtbl.create 16
let reset () = Hashtbl.reset params; Hashtbl.reset locals

(* Whether a local is the closure f itself, of its own type *)
let is_local (f : func) = Hashtbl.fold (fun _ g found -> found || g == f) locals false

let is_param (p : param) = Hashtbl.mem params p.pvar.vid

(* The names of their types, for the template's head *)
let types (ps : param list) = List.filter_map (fun (p : param) -> Hashtbl.find_opt params p.pvar.vid) ps

(* What each expression of a body is told of: every read of a local but where [skip] says that it is one of these uses *)
let reads (visit : var -> unit) ~(skip : expr -> expr list option) (b : stmt list) =
  let rec go (x : expr) = match skip x with
    | Some rest -> List.iter go rest
    | None ->
      (match x.e with
       | Local v -> visit v
       | Closure f -> List.iter visit f.captures
       | _ -> ());
      List.iter go (Hir.children x) in
  List.iter (iter_stmt (fun s -> List.iter go (stmt_exprs s))) b

let assigned (b : stmt list) =
  let found = Hashtbl.create 8 in
  let note (v : var) = Hashtbl.replace found v.vid (1 + Option.value (Hashtbl.find_opt found v.vid) ~default:0) in
  List.iter (iter_stmt (fun s -> List.iter note (binds s))) b;
  found

let program (p : program) =
  reset ();
  if !on && Hashtbl.length Types.dynamic_mods > 0 then begin
    let bodies = List.concat_map (fun (f : func) -> f.body :: List.map (fun (_, (g : func)) -> g.body) f.mono) (program_funcs p)
                 @ List.concat_map (fun (m : meth) -> m.mbody :: List.map (fun (_, (g : meth)) -> g.mbody) m.mmono) (program_meths p) in
    let values = Hashtbl.create 16 in   (* the methods that are values somewhere, or stand for one above *)
    List.iter (List.iter (iter_stmt (fun s -> List.iter (iter_expr (fun (x : expr) -> match x.e with
        | BoundMethod (_, m) -> Hashtbl.replace values (meth_key m) ()
        | _ -> ())) (stmt_exprs s)))) bodies;
    List.iter (fun (m : meth) -> List.iter (fun o -> Hashtbl.replace values (meth_key o) ()) m.moverrides) (program_meths p);
    let fits (m : meth) =
      let c = m.mcls in
      not m.mvirtual && m.moverrides = [] && m.mhost = None && m.mmono = [] && m.mast.type_params = [] && c.tparams = [] && c.targs = [] && c.chost = None
      && not c.value && c.ckind = CKPlain && not (is_class_level m) && not (String.starts_with ~prefix:"__" m.mname) && not (Names.is_hidden m.mname)
      && not (Hashtbl.mem values (meth_key m)) && not (Stdmods.is_std_module c.cmod)
      && m.mast.decorators = [] in
    List.iter (fun (m : meth) ->
        let own = List.filter (fun (q : param) -> (match q.pty with TFunc _ -> true | _ -> false) && q.pkind = Positional && q.pdefault = None && not q.pvar.boxed) m.msig.params in
        if own <> [] && fits m then begin
          let bad = Hashtbl.create 4 and written = assigned m.mbody in
          reads (fun v -> Hashtbl.replace bad v.vid ()) m.mbody
            ~skip:(fun x -> match x.e with CallValue ({ e = Local _; _ }, args, _) -> Some args | _ -> None);
          List.iteri (fun i (q : param) ->
              if not (Hashtbl.mem bad q.pvar.vid || Hashtbl.mem written q.pvar.vid) then Hashtbl.replace params q.pvar.vid (Printf.sprintf "SnkFn%d" (i + 1))) own
        end) (program_meths p);
    if Hashtbl.length params > 0 then
      List.iter (fun body ->
          let written = assigned body in
          (* (an argument for such a parameter) *)
          let skip (x : expr) = match x.e with
            | Call ((Method m | Super m), args, _) when List.exists is_param m.msig.params ->
              Some (List.concat (List.mapi (fun i (a : expr) -> match a.e, (if i = 0 then None else List.nth_opt m.msig.params (i - 1)) with
                  | Local _, Some q when is_param q -> []
                  | _ -> [ a ]) args))
            | _ -> None in
          let otherwise = Hashtbl.create 4 and all = Hashtbl.create 4 in
          let count t (v : var) = Hashtbl.replace t v.vid (1 + Option.value (Hashtbl.find_opt t v.vid) ~default:0) in
          reads (count otherwise) ~skip body;
          reads (count all) ~skip:(fun _ -> None) body;
          (* (its reads all stand after it in its own block, where it is declared) *)
          let rec block = function
            | [] -> ()
            | { s = Assign (v, { e = Closure f; _ }); _ } :: rest ->
              if not v.boxed && v.vglobal = None && Hashtbl.find_opt written v.vid = Some 1 && not (Hashtbl.mem otherwise v.vid) && f.captures_self = None
                 && f.fast.type_params = [] then begin
                let here = Hashtbl.create 4 in
                reads (count here) ~skip:(fun _ -> None) rest;
                if Hashtbl.find_opt here v.vid = Hashtbl.find_opt all v.vid && Hashtbl.mem all v.vid then Hashtbl.replace locals v.vid f
              end;
              block rest
            | s :: rest -> List.iter block (sub_blocks s); block rest in
          block body) bodies
  end
