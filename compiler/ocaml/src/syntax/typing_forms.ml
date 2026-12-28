(* SPDX-License-Identifier: MIT *)
(* Forms of typing written as others the compiler has:

       P = NamedTuple("P", [("a", int)])            class P(NamedTuple):
                                                        a: int
       D = TypedDict("D", {"a": int}, total=False)  class D(TypedDict, total=False):
                                                        a: int
       class E(D):  (D a TypedDict of the module)   class E(TypedDict):
           b: str                                       a: int
                                                        b: str
       def f(x: SupportsInt) -> int: ...            def f[SupportsInt: Numeric](x: SupportsInt) -> int: ...

   (SupportsFloat as SupportsInt; typed modules only: what a call may give there is a number, one of
   snakehead.types.Numeric's.) *)
module A = Ast

let error = Diag.error
let mk = A.mk

let supports = [ "SupportsInt"; "SupportsFloat" ]

let class_of ~name ~base ~keywords ~loc fields =
  let field ((n : string), (t : A.expr), (l : A.loc)) = { A.s = A.AnnAssign (mk (A.Name n) l, t, None, true); sloc = l } in
  let body = if fields = [] then [ { A.s = A.Pass; sloc = loc } ] else List.map field fields in
  A.ClassDef { cname = name; bases = [ mk (A.Name base) loc ]; keywords; cbody = body; cdecorators = []; ctype_params = [] }

(* A TypedDict's key that a TypedDict above has too, by the class and the place of the later one: the annotation of the other
   (Decl compares the types). Lifetime: one program (Front.load_program). *)
let declared_twice : (string * string * A.loc, A.expr) Hashtbl.t = Hashtbl.create 8

let module_ ~dynamic (m : A.module_) : A.module_ =
  let from_typing = List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.ImportFrom (Some "typing", als, 0) -> List.filter_map (fun (a : A.alias) -> if a.asname = None then Some a.aname else None) als
      | _ -> []) m.body in
  let has n = List.mem n from_typing in
  let numbers = not dynamic && List.exists has supports in
  if not (numbers || has "NamedTuple" || has "TypedDict") then m
  else begin
    let identifier (e : A.expr) what = match e.desc with
      | A.Constant (A.Str n) when n <> "" && Lexer.is_ident_start n.[0] && String.for_all Lexer.is_ident_char n && not (Lexer.is_keyword n) -> n
      | A.Constant (A.Str n) -> error e.loc "%s: '%s' is no name, which is not supported yet" what n
      | _ -> error e.loc "%s are written as str literals" what in
    let named (call : A.expr) what n (given : A.expr) =
      match given.desc with
      | A.Constant (A.Str g) when g = n -> ()
      | A.Constant (A.Str g) -> error given.loc "%s(\"%s\", ...) is assigned to %s: a type checker wants the same name" what g n
      | _ -> error call.loc "%s() takes a name as a str literal: %s = %s(\"%s\", ...)" what n what n in
    let made n (call : A.expr) what args (kws : A.keyword list) loc =
      match what, args with
      | "NamedTuple", [ name; { A.desc = A.List fs | A.Tuple fs; _ } ] when kws = [] ->
        named call what n name;
        class_of ~name:n ~base:what ~keywords:[] ~loc (List.map (fun (f : A.expr) -> match f.desc with
            | A.Tuple [ k; t ] -> (identifier k "a NamedTuple's fields", t, k.loc)
            | _ -> error f.loc "a NamedTuple's field is a name and a type: (\"x\", int)") fs)
      | "NamedTuple", _ -> error call.loc "NamedTuple() takes a name and a list of fields: %s = NamedTuple(\"%s\", [(\"x\", int)])" n n
      | _, [ name; { A.desc = A.Dict (ks, vs); _ } ] ->
        named call what n name;
        class_of ~name:n ~base:what ~keywords:kws ~loc (List.map2 (fun (k : A.expr option) t -> match k with
            | Some k -> (identifier k "a TypedDict's keys", t, k.loc)
            | None -> error call.loc "** in the keys of a TypedDict is not supported") ks vs)
      | _ -> error call.loc "TypedDict() takes a name and a dict of keys and types: %s = TypedDict(\"%s\", {\"x\": int})" n n in
    (* the TypedDicts so far, each with its keys and whether a key without Required or NotRequired is required *)
    let dicts : (string, A.stmt list * bool) Hashtbl.t = Hashtbl.create 4 in
    let wrapped = ref false in
    let total (c : A.classdef) = not (List.exists (fun (k : A.keyword) -> k.arg = Some "total" && k.value.desc = A.Constant (A.Bool false)) c.keywords) in
    let is_doc (s : A.stmt) = match s.s with A.Expr { desc = A.Constant (A.Str _); _ } | A.Pass -> true | _ -> false in
    (* the keys of a TypedDict above, in one below whose total= is another *)
    let inherited ~into (keys, tot) =
      if tot = into then keys
      else List.map (fun (s : A.stmt) -> match s.s with
          | A.AnnAssign (_, { desc = A.Subscript ({ desc = A.Name ("Required" | "NotRequired"); _ }, _); _ }, _, _) -> s
          | A.AnnAssign (t, ann, v, simple) ->
            wrapped := true;
            let w = mk (A.Name (if tot then "Required" else "NotRequired")) ann.loc in
            { s with s = A.AnnAssign (t, mk (A.Subscript (w, ann)) ann.loc, v, simple) }
          | _ -> s) keys in
    let plain (ann : A.expr) = match ann.desc with
      | A.Subscript ({ desc = A.Name ("Required" | "NotRequired"); _ }, t) -> t
      | _ -> ann in
    let typed_dict (s : A.stmt) = match s.s with
      | A.ClassDef ({ bases = { desc = A.Name _; _ } :: _ as bases; _ } as c)
        when has "TypedDict" && List.for_all (fun (b : A.expr) -> match b.desc with A.Name b -> b = "TypedDict" || Hashtbl.mem dicts b | _ -> false) bases ->
        let above = List.filter_map (fun (b : A.expr) -> match b.desc with A.Name b -> Hashtbl.find_opt dicts b | _ -> None) bases in
        if above = [] then begin Hashtbl.replace dicts c.cname (List.filter (fun s -> not (is_doc s)) c.cbody, total c); s end
        else begin
          let into = total c in
          let key (s : A.stmt) = match s.s with A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) -> Some n | _ -> None in
          let own = List.filter (fun s -> not (is_doc s)) c.cbody in
          (* (a key of two of them is one, and the type checker says whether its types agree) *)
          let keys = List.fold_left (fun ks s ->
              if key s <> None then List.iter (fun (k : A.stmt) -> match k.s, s.s with
                  | A.AnnAssign (_, a, _, _), A.AnnAssign ({ loc; _ }, b, _, _) when key k = key s && (plain a) != plain b ->
                    Hashtbl.replace declared_twice (!Diag.file, c.cname, loc) (plain a)
                  | _ -> ()) ks;
              if key s <> None && List.exists (fun k -> key k = key s) ks then List.map (fun k -> if key k = key s then s else k) ks
              else ks @ [ s ]) [] (List.concat_map (inherited ~into) above @ own) in
          Hashtbl.replace dicts c.cname (keys, into);
          let cbody = if keys = [] then c.cbody else List.filter is_doc c.cbody @ keys in
          { s with s = A.ClassDef { c with bases = [ mk (A.Name "TypedDict") s.sloc ]; cbody } }
        end
      | _ -> s in
    let parameter (s : A.stmt) = match s.s with
      | A.FunctionDef f when numbers && not (String.starts_with ~prefix:"__" f.fname && String.ends_with ~suffix:"__" f.fname) ->
        let taken = List.map (fun (p : A.type_param) -> p.tname) f.type_params in
        let made = ref [] in
        let pos = f.fargs.posonlyargs @ f.fargs.args in
        let defaulted = List.filteri (fun i _ -> i >= List.length pos - List.length f.fargs.defaults) pos
                        @ List.concat (List.map2 (fun a d -> if d = None then [] else [ a ]) f.fargs.kwonlyargs f.fargs.kw_defaults) in
        let arg (a : A.arg) = match a.annotation with
          | Some ({ desc = A.Name n; loc } as e) when List.mem n supports && has n ->
            if List.memq a defaulted then error a.aloc "a default of a parameter of %s is not supported yet: take a float, or int | float" n;
            let rec free k = let t = if k = 1 then n else n ^ string_of_int k in
              if List.mem t taken || List.exists (fun (p : A.type_param) -> p.tname = t) !made then free (k + 1) else t in
            let t = free 1 in
            made := !made @ [ { A.tname = t; tloc = loc;
                                tbound = Some (mk (A.Tuple [ mk (A.Name "int") loc; mk (A.Name Read_params.numeric_mark) loc ]) loc) } ];
            { a with annotation = Some { e with desc = A.Name t } }
          | _ -> a in
        let a = f.fargs in
        let fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; kwonlyargs = List.map arg a.kwonlyargs } in
        if !made = [] then s else { s with s = A.FunctionDef { f with fargs; type_params = f.type_params @ !made } }
      | _ -> s in
    let stmt (s : A.stmt) =
      let s = match s.s with
        | A.Assign ([ { desc = A.Name n; _ } ], ({ desc = A.Call ({ desc = A.Name (("NamedTuple" | "TypedDict") as what); _ }, args, kws); _ } as call)) when has what ->
          { s with s = made n call what args kws s.sloc }
        | _ -> s in
      match (typed_dict s).s with
      | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map parameter c.cbody } }
      | s' -> parameter { s with s = s' } in
    let body = List.map stmt m.body in
    if not !wrapped then { A.body }
    else
      { A.body = List.map (fun (s : A.stmt) -> match s.s with
            | A.ImportFrom (Some "typing", als, 0) when List.exists (fun (a : A.alias) -> a.aname = "TypedDict" && a.asname = None) als ->
              let add n = if has n then [] else [ { A.aname = n; asname = None; alias_loc = s.sloc } ] in
              { s with s = A.ImportFrom (Some "typing", als @ add "Required" @ add "NotRequired", 0) }
            | _ -> s) body }
  end
