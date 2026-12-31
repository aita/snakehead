(* SPDX-License-Identifier: MIT *)
(* Function values given by their C++ type (docs/design/hir-opt.md, "Functions given by their type").

       template <class T> template <class F_fn> void Vector<T>::for_each(F_fn fn)

   A function value is a snakehead::fn: an object on the heap that holds the closure's struct, called through a pointer. A function that only calls its parameter,
   `for_each(self, f)`, needs neither: it is a template of the parameter's type, a call gives it the closure's struct as it is, and the C++ compiler sees
   which code is called. A fn is one of the types it takes, so every call stays right. What a program prints, a traceback included, is
   the same: both functions are there as they were.

   Which: a parameter with a function's type and no default that the body only calls, or passes on to such a parameter; of a function or method
   that is no generator, that nothing overrides, that is never a value itself, and that is not large, as there is a copy of it
   for each type given. In optimised builds of a program that is seen whole and has no dynamic code. *)

open Hir

(* Set for a build (Driver.Build). SNAKEHEAD_BY_TYPE: 1 in every native build, 0 in none *)
let enabled = ref false

(* The parameters, by their function's or method's key and their index; those of the program being lowered *)
let taken : (string * int, unit) Hashtbl.t = Hashtbl.create 16
(* Their variables, and the locals that hold a closure's struct as it is, by their ids *)
let params : (int, unit) Hashtbl.t = Hashtbl.create 16
let locals : (int, unit) Hashtbl.t = Hashtbl.create 16

let is_param (v : var) = Hashtbl.length params > 0 && Hashtbl.mem params v.vid
let is_local (v : var) = Hashtbl.length locals > 0 && Hashtbl.mem locals v.vid
let type_name (v : var) = "F_" ^ v.cname_

let key_of = function
  | Func f | Generic (f, _) -> Some ("f " ^ f.fmod ^ " " ^ func_key f)
  | Method m | GenericMethod (m, _) | Super m -> Some ("m " ^ (generic_of m.mcls).cmod ^ " " ^ (generic_of m.mcls).cname ^ "." ^ m.mname ^ " " ^ string_of_int m.mloc.line)
  | Ctor _ | Builtin _ -> None

(* Whether the [i]-th parameter of what is called is one (a method's receiver is none) *)
let takes callee i =
  Hashtbl.length taken > 0
  && match key_of callee with
  | None -> false
  | Some k ->
    let r = Hashtbl.mem taken (k, i) in
    Semantic.Facts.note "by-type" (k ^ " " ^ string_of_int i) (fun () -> if r then "1" else "0"); r

(* The names of the types of a function's parameters, for its template's head *)
let heads (ps : param list) = List.filter_map (fun (p : param) -> if is_param p.pvar then Some (type_name p.pvar) else None) ps

(* A body is copied for each type: up to this many expressions *)
let most = 150

let start ~whole ~(func_variants : func -> func list) ~(meth_variants : meth -> meth list) (p : program) =
  List.iter Hashtbl.reset [ params; locals ]; Hashtbl.reset taken;
  if !enabled && whole && not !program_reflects then begin
    let values : (string, unit) Hashtbl.t = Hashtbl.create 16 in
    let mine f = f.extern = None && not (Semantic.Stdmods.is_std_module f.fmod) in
    (* every use of a local that has a function's type, and how: the callee of a call, an argument of the callee's [i]-th parameter, or else *)
    let uses : (int, [ `Called | `Given of string * int | `Other ]) Hashtbl.t = Hashtbl.create 64 in
    let assigned : (int, expr option) Hashtbl.t = Hashtbl.create 64 in
    let is_fn t = match t with TFunc _ -> true | _ -> false in
    let rec expr (x : expr) =
      let rest = match x.e with
        | CallValue ({ e = Local v; _ }, xs, _) -> Hashtbl.add uses v.vid `Called; xs
        | Call (callee, xs, _) ->
          let first = match callee with Method _ | GenericMethod _ | Super _ -> 1 | _ -> 0 in
          (match key_of callee with
           | None -> xs
           | Some k -> List.filteri (fun i (a : expr) -> match a.e with
               | Local v when is_fn v.vty -> Hashtbl.add uses v.vid (`Given (k, i - first)); false
               | _ -> true) xs)
        | _ -> children x in
      (match x.e with
       | Local v when is_fn v.vty -> Hashtbl.add uses v.vid `Other
       | Closure f -> List.iter (fun (v : var) -> if is_fn v.vty then Hashtbl.add uses v.vid `Other) f.captures
       | FuncRef f | GenericRef (f, _) -> Option.iter (fun k -> Hashtbl.replace values k ()) (key_of (Func f))
       | BoundMethod (_, m) | Operator (_, _, m, _, _) -> Option.iter (fun k -> Hashtbl.replace values k ()) (key_of (Method m))
       | Comp (b, _) -> block b
       | _ -> ());
      List.iter expr rest
    and block b =
      List.iter expr (own_exprs b);
      List.iter (iter_own_stmt (fun s -> match s.s with
          | Assign (v, x) when is_fn v.vty -> Hashtbl.add assigned v.vid (match x.e with Closure _ -> Some x | _ -> None)
          | s -> List.iter (fun (v : var) -> if is_fn v.vty then Hashtbl.add assigned v.vid None) (match s with
              | ForList (v, _, _) | ForIter (v, _, _) | AugLocal (v, _, _) -> [ v ]
              | Unpack (vs, _) -> vs
              | _ -> []))) b in
    let candidates = ref [] in
    let size b = let n = ref 0 in List.iter (iter_expr (fun _ -> incr n)) (block_exprs b); !n in
    let consider callee (g : signature) body =
      if List.exists (fun q -> is_fn q.pty) g.params && size body <= most then
        Option.iter (fun k -> candidates := (k, g) :: !candidates) (key_of callee) in
    List.iter (fun (m : module_) ->
        List.iter (function
            | IFunc f -> block f.body;
              if mine f && f.generator = None && f.mono = [] && f.captures = [] && func_variants f = [] && m.main != Some f then consider (Func f) f.fsig f.body
            | IConst k -> expr k.kvalue
            | IEnum _ -> ()
            | IClass c ->
              List.iter (fun (f : field) -> Option.iter expr f.fdefault; Option.iter expr f.fopts.ffactory_x) c.fields;
              List.iter (fun (me : meth) ->
                  block me.mbody;
                  let above = match c.base with Some b -> find_method b me.mname <> None | None -> false in
                  if c.chost = None && me.mhost = None && me.mmono = [] && (not me.mvirtual) && me.moverrides = [] && (not above) && not c.value
                     && not (Semantic.Stdmods.is_std_module c.cmod) && not (is_property me) && not (String.starts_with ~prefix:"__" me.mname) && meth_variants me = []
                     && c.ckind = CKPlain && not (List.exists (fun (a, b) -> a == me || b == me) !bridges) then
                    consider (Method me) me.msig me.mbody) c.methods) m.items;
        List.iter (fun ((f : func), _) -> block f.body) m.closures;
        List.iter (fun ((f : func), _) -> block f.body) m.method_closures) p.modules;
    let fit = Hashtbl.create 16 in
    List.iter (fun (k, (g : signature)) ->
        if not (Hashtbl.mem values k) then
          List.iteri (fun i q ->
              if is_fn q.pty && q.pdefault = None && q.pkind <> VarArgs && q.pkind <> KwArgs && not q.pvar.boxed && not (Semantic.Direct_fns.is_param q) && not (Hashtbl.mem assigned q.pvar.vid)
                 && Hashtbl.mem uses q.pvar.vid then Hashtbl.replace fit (k, i) q.pvar) g.params) !candidates;
    let fits v = List.for_all (function `Called -> true | `Given k -> Hashtbl.mem fit k | `Other -> false) (Hashtbl.find_all uses v) in
    let rec settle () =
      let n = Hashtbl.length fit in
      Hashtbl.filter_map_inplace (fun _ (v : var) -> if fits v.vid then Some v else None) fit;
      if Hashtbl.length fit < n then settle () in
    settle ();
    Hashtbl.iter (fun k (v : var) -> Hashtbl.replace taken k (); Hashtbl.replace params v.vid ()) fit;
    Hashtbl.iter (fun v x -> if x <> None && List.length (Hashtbl.find_all assigned v) = 1 && Hashtbl.mem uses v && fits v then Hashtbl.replace locals v ()) assigned
  end
