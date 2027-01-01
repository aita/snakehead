(* SPDX-License-Identifier: MIT *)
(* str(x), repr(x) and ascii(x) of an object whose __str__ or __repr__ gives an object of a class below str: in CPython that object itself.

   A method of these names is compiled as one that gives a str, which such an object is made into. So in a program that has a class below str,
   and a method of theirs that may give one of it, each of them is two, and the calls ask the one that gives what the program wrote:

       class T:                                  class T:
           def __str__(self): return X("t")          def _snk_text_str(self): return X("t")
                                                     def __str__(self): return plain(T._snk_text_str(self), "__str__")
       str(t)                                    str_of(t)

   (stdlib/_dyn_text.py). print(), a format and a list's repr take the text alone, by __str__ and __repr__. A module that defines the first of these
   after another was read brings the program to be loaded again (Several_bases.found). *)

module A = Ast
module W = Ast_walk

let own_module = "_dyn_text"
let methods = [ ("__str__", "_snk_text_str"); ("__repr__", "_snk_text_repr") ]
let calls = [ ("str", "str_of"); ("repr", "repr_of"); ("ascii", "ascii_of") ]
let hidden n = "_snk_of_text_" ^ n

(* The classes below str, by their names; whether a method may give an object of one. Lifetime: one program *)
let below : (string, unit) Hashtbl.t = Hashtbl.create 8
let gives = ref false
let forget () = Hashtbl.reset below; gives := false

let active () = Hashtbl.length below > 0 && !gives

(* What is a str and no object of a class below it, seen from the text alone *)
let rec plain (e : A.expr) = match e.desc with
  | A.Constant _ | A.JoinedStr _ | A.Compare _ -> true
  | A.BinOp ({ desc = A.Constant (A.Str _) | A.JoinedStr _; _ }, _, _) -> true
  | A.BinOp (a, A.Add, b) -> plain a || plain b
  | A.IfExp (_, a, b) -> plain a && plain b
  | A.Call ({ desc = A.Attribute ({ desc = A.Constant (A.Str _); _ }, _); _ }, _, _) -> true
  | A.Call ({ desc = A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, _, _); _ }, _); _ }, _, _) -> true
  | A.Call ({ desc = A.Attribute (_, ("format" | "join" | "upper" | "lower" | "strip" | "replace" | "isoformat" | "hex" | "decode")); _ }, _, _) -> true
  | _ -> false

let one_self (f : A.funcdef) =
  f.decorators = [] && not f.is_async
  && (match f.fargs with { posonlyargs; args; vararg = None; kwonlyargs = []; kwarg = None; _ } -> List.length (posonlyargs @ args) = 1 | _ -> false)
let is_method (b : A.stmt) = match b.s with A.FunctionDef f when List.mem_assoc f.fname methods && one_self f -> Some f | _ -> None

let returned (f : A.funcdef) =
  let found = ref [] in
  let rec stmt (s : A.stmt) = match s.s with
    | A.Return (Some e) -> found := e :: !found
    | A.FunctionDef _ | A.ClassDef _ -> ()
    | _ -> List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt f.body;
  !found

let last (e : A.expr) = match e.desc with A.Name n | A.Attribute (_, n) -> n | _ -> ""

(* What of it [m] has, which the solver of the flow of types asks too (Flow.builtin) *)
let look (m : A.module_) =
  let was = active () in
  let rec note (s : A.stmt) =
    (match s.s with
     | A.ClassDef c ->
       if not (Hashtbl.mem below c.cname) && List.exists (fun b -> last b = "str" || Hashtbl.mem below (last b)) c.bases then Hashtbl.replace below c.cname ();
       List.iter (fun b -> match is_method b with Some f when not !gives && not (List.for_all plain (returned f)) -> gives := true | _ -> ()) c.cbody;
       List.iter note c.cbody
     | A.FunctionDef f -> List.iter note f.body
     | _ -> ());
    List.iter (List.iter note) (W.blocks s) in
  List.iter note m.body;
  active () && not was

let module_ (m : A.module_) : A.module_ =
  if look m then Several_bases.found := true;
  if not (active ()) then m
  else begin
    let used = Hashtbl.create 4 in
    let call at f args = Hashtbl.replace used f (); A.mk (A.Call (A.mk (A.Name (hidden f)) at, args, [])) at in
    let class_ (c : A.classdef) : A.classdef =
      let has n = List.exists (fun b -> match is_method b with Some f -> f.fname = n | None -> false) c.cbody in
      { c with cbody = List.concat_map (fun (b : A.stmt) -> match is_method b, b.s with
            | Some f, _ ->
              let n = List.assoc f.fname methods in
              Hashtbl.replace Diag.shown_names n f.fname;
              Ctxmgr.name_source n b.sloc.line f.fname;
              let at j = { b.sloc with A.col = b.sloc.end_col + 40 + j; line = b.sloc.end_line } in
              let e j d = A.mk d (at j) in
              (* (this class's, which a super().__str__() of one below means) *)
              let got = e 2 (A.Call (e 2 (A.Attribute (e 3 (A.Name c.cname), n)), [ e 4 (A.Name "self") ], [])) in
              let arg = { A.name = "self"; annotation = None; aloc = at 1 } in
              [ { b with s = A.FunctionDef { f with fname = n; returns = None } };
                { A.sloc = at 0; s = A.FunctionDef { f with returns = None; type_params = [];
                                                     fargs = { f.fargs with posonlyargs = []; args = [ arg ]; defaults = [] };
                                                     body = [ { A.sloc = at 2; s = A.Return (Some (call (at 4) "plain" [ got; e 5 (A.Constant (A.Str f.fname)) ])) } ] } } ]
            (* (__str__ = __repr__: this class's, whatever one below it has) *)
            | None, A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Name v; _ }) when List.mem_assoc n methods && has v ->
              let at j = { b.sloc with A.col = b.sloc.end_col + 40 + j; line = b.sloc.end_line } in
              let e j d = A.mk d (at j) in
              let arg = { A.name = "self"; annotation = None; aloc = at 1 } in
              let got = e 2 (A.Call (e 2 (A.Attribute (e 3 (A.Name c.cname), List.assoc v methods)), [ e 4 (A.Name "self") ], [])) in
              Hashtbl.replace Diag.shown_names (List.assoc n methods) n;
              [ b; { A.sloc = at 0; s = A.FunctionDef { A.fname = List.assoc n methods; decorators = []; returns = None; type_params = []; is_async = false;
                                                        fargs = { posonlyargs = []; args = [ arg ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] };
                                                        body = [ { A.sloc = at 2; s = A.Return (Some got) } ] } } ]
            | _ -> [ b ]) c.cbody } in
    let rec stmt (s : A.stmt) : A.stmt = match s.s with
      | A.ClassDef c -> let c = class_ c in { s with s = A.ClassDef { c with cbody = List.map stmt c.cbody } }
      | A.FunctionDef f -> { s with s = A.FunctionDef { f with body = List.map stmt f.body } }
      | _ -> W.map_blocks (List.map stmt) s in
    let own = List.filter (fun (n, _) -> Implicit_import.binds n m.body) calls in
    let expr (e : A.expr) = match e.desc with
      | A.Call ({ desc = A.Name n; _ }, [ ({ desc; _ } as x) ], []) when List.mem_assoc n calls && not (List.mem_assoc n own) && (match desc with A.Starred _ -> false | _ -> not (plain x)) ->
        { e with desc = (call e.loc (List.assoc n calls) [ x ]).desc }
      | A.Call (({ desc = A.Name "map"; _ } as g), (({ desc = A.Name n; _ } as f) :: (_ :: _ as xs)), kws) when List.mem_assoc n calls && not (List.mem_assoc n own) ->
        let h = List.assoc n calls in
        Hashtbl.replace used h ();
        { e with desc = A.Call (g, { f with desc = A.Name (hidden h) } :: xs, kws) }
      | _ -> e in
    let body = List.map (Ctxmgr.map_stmt expr) (List.map stmt m.body) in
    { A.body = Hashtbl.fold (fun f () body -> Implicit_import.add ~m:own_module ~as_:(hidden f) f body) used body }
  end
