(* SPDX-License-Identifier: MIT *)
(* str(x), repr(x) and ascii(x) of an object whose __str__ or __repr__ gives an object of a class below str: in CPython that object itself.

   A method of these names is compiled as one that gives a str, which such an object is made into. So in a program that has a class below str,
   and a method of theirs that may give one of it, each of them is two, and the calls ask the one that gives what the program wrote:

       class T:                                  class T:
           def __str__(self): return X("t")          def _snk_text_str(self): return X("t")
                                                     def __str__(self): return plain(T._snk_text_str(self), "__str__")
       str(t)                                    str_of(t)

   (stdlib/_dyn_text.py). So do f"{t}", "%s" % t, format(t) and "{}".format(t), where nothing stands beside the one field: CPython gives
   what the __str__ or the __format__ gave. print(), other formats and a list's repr take the text alone, by __str__ and __repr__. A module that defines the first of these
   after another was read brings the program to be loaded again (Several_bases.found). *)

module A = Ast
module W = Ast_walk

let own_module = "_dyn_text"
let methods = [ ("__str__", "_snk_text_str"); ("__repr__", "_snk_text_repr"); ("__format__", "_snk_text_format") ]
let calls = [ ("str", "str_of"); ("repr", "repr_of"); ("ascii", "ascii_of"); ("format", "format_of") ]
let hidden n = "_snk_of_text_" ^ n

(* The classes below str, by their names; whether a method may give an object of one. Lifetime: one program *)
let below : (string, unit) Hashtbl.t = Hashtbl.create 8
let gives = ref false
let forget () = Hashtbl.reset below; gives := false

let active () = Hashtbl.length below > 0 && !gives

(* The one field that a format written out is, with nothing beside it: its value, what it is made into first, its format. `"%s" % x` is that of
   a tuple's item where x is one, as it runs *)
type field = Field of A.expr * string option * A.expr option | Percent of string * A.expr
let one_field (e : A.expr) =
  let into = [ ("s", "str_of"); ("r", "repr_of"); ("a", "ascii_of") ] in
  let named t = List.find_map (fun (c, f) -> if t c then Some f else None) into in
  match e.desc with
  | A.JoinedStr [ { desc = A.FormattedValue (x, c, spec); _ } ] ->
    Some (Field (x, (if c < 0 then None else named (fun k -> Char.code k.[0] = c)), spec))
  | A.BinOp ({ desc = A.Constant (A.Str t); _ }, A.Mod, x) ->
    (match named (fun c -> t = "%" ^ c), x.desc with
     | Some f, A.Tuple [ ({ desc; _ } as x) ] when (match desc with A.Starred _ -> false | _ -> true) -> Some (Field (x, Some f, None))
     | Some _, A.Tuple _ | None, _ -> None
     | Some f, _ -> Some (Percent (f, x)))
  | A.Call ({ desc = A.Attribute ({ desc = A.Constant (A.Str t); _ }, "format"); _ }, [ ({ desc; _ } as x) ], []) when (match desc with A.Starred _ -> false | _ -> true) ->
    if t = "{}" || t = "{0}" then Some (Field (x, None, None))
    else Option.map (fun f -> Field (x, Some f, None)) (named (fun c -> t = "{!" ^ c ^ "}" || t = "{0!" ^ c ^ "}"))
  | _ -> None

(* What is a str and no object of a class below it, seen from the text alone *)
let rec plain (e : A.expr) = match e.desc with
  | _ when one_field e <> None -> (match one_field e with Some (Field (x, _, _) | Percent (_, x)) -> never_below x | None -> false)
  | A.Constant _ | A.JoinedStr _ | A.Compare _ -> true
  | A.BinOp ({ desc = A.Constant (A.Str _) | A.JoinedStr _; _ }, _, _) -> true
  | A.BinOp (a, A.Add, b) -> plain a || plain b
  | A.IfExp (_, a, b) -> plain a && plain b
  | A.Call ({ desc = A.Attribute ({ desc = A.Constant (A.Str _); _ }, _); _ }, _, _) -> true
  | A.Call ({ desc = A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, _, _); _ }, _); _ }, _, _) -> true
  | A.Call ({ desc = A.Attribute (_, ("format" | "join" | "upper" | "lower" | "strip" | "replace" | "isoformat" | "hex" | "decode")); _ }, _, _) -> true
  | _ -> false

(* ... and a number or the like, whose text is one *)
and never_below (x : A.expr) = match x.desc with
  | A.List _ | A.Tuple _ | A.Dict _ | A.Set _ | A.ListComp _ | A.SetComp _ | A.DictComp _ -> true
  | A.Call ({ desc = A.Name ("len" | "ord" | "hash" | "id" | "int" | "float" | "bool" | "hex" | "oct" | "bin" | "chr"); _ }, _, _) -> true
  | _ -> plain x

let one_self (f : A.funcdef) =
  f.decorators = [] && not f.is_async
  && (match f.fargs with { posonlyargs; args; vararg = None; kwonlyargs = []; kwarg = None; _ } -> List.length (posonlyargs @ args) = (if f.fname = "__format__" then 2 else 1) && f.fargs.defaults = [] | _ -> false)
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

(* What [e] is the text of, where that may be an object of a class below str: for the flow of types, which reads the program as it is written *)
let text_of (e : A.expr) = match one_field e, e.desc with
  | Some (Field (x, _, _) | Percent (_, x)), _ when not (never_below x) -> Some x
  | None, A.Call ({ desc = A.Name n; _ }, x :: _, []) when List.mem_assoc n calls && not (plain x) -> Some x
  | _ -> None

(* The classes below str of a module, and whether a method of it may give an object of one *)
let note (m : A.module_) =
  let rec note (s : A.stmt) =
    (match s.s with
     | A.ClassDef c ->
       if not (Hashtbl.mem below c.cname) && List.exists (fun b -> last b = "str" || Hashtbl.mem below (last b)) c.bases then Hashtbl.replace below c.cname ();
       List.iter (fun b -> match is_method b with Some f when not !gives && not (List.for_all plain (returned f)) -> gives := true | _ -> ()) c.cbody;
       List.iter note c.cbody
     | A.FunctionDef f -> List.iter note f.body
     | _ -> ());
    List.iter (List.iter note) (W.blocks s) in
  List.iter note m.body

let module_ (m : A.module_) : A.module_ =
  let was = active () in
  note m;
  if active () && not was then Several_bases.found := true;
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
              let got = e 2 (A.Call (e 2 (A.Attribute (e 3 (A.Name c.cname), n)), e 4 (A.Name "self") :: (if f.fname = "__format__" then [ e 6 (A.Name "spec") ] else []), [])) in
              let arg = { A.name = "self"; annotation = None; aloc = at 1 } in
              let more = if f.fname = "__format__" then [ { arg with A.name = "spec"; aloc = at 7 } ] else [] in
              [ { b with s = A.FunctionDef { f with fname = n; returns = None } };
                { A.sloc = at 0; s = A.FunctionDef { f with returns = None; type_params = [];
                                                     fargs = { f.fargs with posonlyargs = []; args = arg :: more; defaults = [] };
                                                     body = [ { A.sloc = at 2; s = A.Return (Some (call (at 4) "plain" [ got; e 5 (A.Constant (A.Str f.fname)) ])) } ] } } ]
            (* (__str__ = __repr__: this class's, whatever one below it has) *)
            | None, A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Name v; _ }) when List.mem_assoc n methods && has v && n <> "__format__" && v <> "__format__" ->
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
    let mine n = not (List.mem_assoc n own) in
    let expr (e : A.expr) = match e.desc with
      | _ when (match one_field e with Some (Field (x, _, _) | Percent (_, x)) -> not (never_below x) | None -> false) ->
        let made = match Option.get (one_field e) with
          | Field (x, into, spec) ->
            let x = match into with Some f -> call x.loc f [ x ] | None -> x in
            call e.loc "format_of" (x :: Option.to_list spec)
          | Percent (f, x) -> call e.loc "percent" [ x; A.mk (A.Constant (A.Str (String.sub f 0 1))) e.loc ] in
        { e with desc = made.desc }
      | A.Call ({ desc = A.Name "format"; _ }, [ x; spec ], []) when mine "format" && not (plain x) && not (List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) [ x; spec ]) ->
        { e with desc = (call e.loc "format_of" [ x; spec ]).desc }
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
