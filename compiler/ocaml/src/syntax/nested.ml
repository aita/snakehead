(* SPDX-License-Identifier: MIT *)
(* A class defined in the body of another (class A: class B: ...): the inner one becomes a class of the module, right
   before the outer one, by its qualified name:

       class A:                          class A.B:
           class B:                          ...
               ...                       class A:
           b: B                              b: A.B

   No name of a program has a dot, and "A.B" is what CPython calls the class (__qualname__). A class body is no scope
   for what is inside its functions and its inner classes, so the bare B is A's only in A's own body: in its bases,
   its statements, and its methods' hints, decorators and defaults. What reads it from outside (A.B, m.A.B, and self.B
   and cls.B in A's methods) is resolved where the module's names are (Semantic.Front_load.inner_class).

   Run on each module before the passes that look at its classes. *)

module A = Ast
module W = Ast_walk

let error = Diag.error

(* Whether [n] is an inner class's name, and its own name *)
let is_inner n = String.contains n '.'
let own_name n = match String.rindex_opt n '.' with Some i -> String.sub n (i + 1) (String.length n - i - 1) | None -> n

(* ... without the functions around it (`f.<locals>.A.B` is A.B), for the names that the compiler makes of it *)
let in_function n = match String.rindex_opt n '>' with Some i -> String.sub n (i + 2) (String.length n - i - 2) | None -> n

let outer n = Option.map (fun i -> String.sub n 0 i) (String.rindex_opt n '.')

(* The kinds of class whose bodies the compiler reads itself: no class in them yet *)
let special = [ "Enum"; "IntEnum"; "StrEnum"; "Flag"; "IntFlag"; "NamedTuple"; "TypedDict"; "Protocol" ]
let kind (c : A.classdef) =
  List.find_map (fun (b : A.expr) ->
      let b = match b.desc with A.Subscript (b, _) -> b | _ -> b in
      match b.desc with A.Name n | A.Attribute (_, n) when List.mem n special -> Some n | _ -> None) c.bases

let calls (s : A.stmt) = List.exists (W.exists_expr (fun (e : A.expr) -> match e.desc with A.Call _ -> true | _ -> false)) (W.stmt_exprs s)

(* [e] with the inner classes' names [names] in full; what a lambda or a comprehension holds is a scope of its own *)
let rec expr names (e : A.expr) : A.expr =
  let x = expr names in
  let xo = Option.map x and xs = List.map x in
  let desc = match e.desc with
    | A.Name n -> (match List.assoc_opt n names with Some full -> A.Name full | None -> A.Name n)
    | A.BoolOp (o, vs) -> A.BoolOp (o, xs vs)
    | A.BinOp (a, o, b) -> A.BinOp (x a, o, x b)
    | A.UnaryOp (o, a) -> A.UnaryOp (o, x a)
    | A.IfExp (a, b, c) -> A.IfExp (x a, x b, x c)
    | A.Dict (ks, vs) -> A.Dict (List.map xo ks, xs vs)
    | A.Set vs -> A.Set (xs vs)
    | A.Compare (a, os, bs) -> A.Compare (x a, os, xs bs)
    | A.Call (f, args, kws) -> A.Call (x f, xs args, List.map (fun (k : A.keyword) -> { k with value = x k.value }) kws)
    | A.FormattedValue (v, c, s) -> A.FormattedValue (x v, c, xo s)
    | A.JoinedStr vs -> A.JoinedStr (xs vs)
    | A.Attribute (v, a) -> A.Attribute (x v, a)
    | A.Subscript (v, i) -> A.Subscript (x v, x i)
    | A.Starred v -> A.Starred (x v)
    | A.List vs -> A.List (xs vs)
    | A.Tuple vs -> A.Tuple (xs vs)
    | A.Slice (a, b, c) -> A.Slice (xo a, xo b, xo c)
    | d -> d in
  { e with desc }

(* The same in a hint, where a string is code *)
let rec hint names (e : A.expr) : A.expr =
  match e.desc with
  | A.Constant (A.Str s) when List.exists (fun (n, _) -> W.mentions_word n s) names -> expr names (hint names (W.parse_string_annotation e.loc s))
  | A.Subscript ({ desc = A.Name "Literal" | A.Attribute (_, "Literal"); _ }, _) -> e
  | A.Subscript (a, b) -> { e with desc = A.Subscript (hint names a, hint names b) }
  | A.BinOp (a, o, b) -> { e with desc = A.BinOp (hint names a, o, hint names b) }
  | A.Tuple xs -> { e with desc = A.Tuple (List.map (hint names) xs) }
  | A.List xs -> { e with desc = A.List (List.map (hint names) xs) }
  | _ -> expr names e

let is_class (s : A.stmt) = match s.s with A.ClassDef _ -> true | _ -> false

(* What the inner class [c] evaluates as it is defined reads the outermost class around it, [root], which is bound only
   when its own statement ends *)
let before_its_end ~root (c : A.classdef) =
  let rec reads (e : A.expr) = match e.desc with
    | A.Name n -> if n = root then error e.loc "%s is bound only when its class statement ends: CPython raises NameError here (read it in a method's body)" root
    | A.Lambda _ -> ()
    | _ -> List.iter reads (W.children e) in
  List.iter reads (c.bases @ c.cdecorators @ List.map (fun (k : A.keyword) -> k.value) c.keywords);
  List.iter (fun (s : A.stmt) -> match s.s with
      | A.Assign (_, v) | A.AnnAssign (_, _, Some v, _) -> reads v
      | A.FunctionDef f -> List.iter reads (f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults)
      | _ -> ()) c.cbody

(* The class [s], named [full], as the inner classes to put before it, and itself *)
let rec class_ ~full (s : A.stmt) (c : A.classdef) : A.stmt list * A.stmt =
  if not (List.exists is_class c.cbody) then ([], { s with s = A.ClassDef { c with cname = full } })
  else begin
    let inner = List.filter_map (fun (s : A.stmt) -> match s.s with A.ClassDef k -> Some (s.sloc, k.cname) | _ -> None) c.cbody in
    Option.iter (fun k -> error (fst (List.hd inner)) "a class defined inside the body of %s is not supported yet: define it in the module" (match k with "TypedDict" | "Protocol" | "NamedTuple" -> "a " ^ k | _ -> "an Enum")) (kind c);
    (* (one that reads none of the type parameters is a class as any other) *)
    List.iter (fun (s : A.stmt) -> if is_class s && List.exists (fun (t : A.type_param) -> let names = Hashtbl.create 8 in W.names_in_stmt names s; Hashtbl.mem names t.tname) c.ctype_params then
                  error s.sloc "a class defined inside a generic class, which reads its type parameter, is not supported yet: define it in the module") c.cbody;
    List.iter (fun (l, n) ->
        if String.length n > 2 && String.sub n 0 2 = "__" then error l "a class defined inside a class with a private name (%s) is not supported yet: name it _%s" n (String.sub n 2 (String.length n - 2));
        let binds (s : A.stmt) = List.mem n (match s.s with
            | A.Assign (ts, _) -> List.concat_map W.target_names ts
            | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) -> W.target_names t
            | A.Delete ts -> List.concat_map W.target_names ts
            | A.FunctionDef f -> [ f.fname ] | A.ClassDef k -> [ k.cname ] | _ -> []) in
        match List.find_opt (fun (s : A.stmt) -> binds s && s.sloc <> l) c.cbody with
        | Some s -> error l "%s names the class defined here and something else in the body of %s (line %d): not supported (rename one)" n c.cname s.sloc.line
        | None -> ()) inner;
    let all = List.map (fun (_, n) -> (n, full ^ "." ^ n)) inner in
    let before = ref [] in
    (* what is evaluated where it stands: the classes defined above it *)
    let known = ref [] and ran = ref false in
    let value e =
      let early = List.filter (fun (n, _) -> not (List.mem_assoc n !known)) all in
      let e' = expr !known e in
      if early <> [] then
        ignore (W.exists_expr (fun (x : A.expr) -> match x.desc with
            | A.Name n when List.mem_assoc n early && expr early x <> x && not (List.mem_assoc n !known) ->
              (* (a name of the module's until the class is defined, as CPython reads it) *)
              error x.loc "%s is read before the class %s is defined in the body of %s: not supported (rename one)" n n c.cname
            | _ -> false) e');
      e' in
    let arg (a : A.arg) = { a with annotation = Option.map (hint all) a.annotation } in
    let body = List.concat_map (fun (s : A.stmt) ->
        match s.s with
        | A.ClassDef k ->
          let k = { k with bases = List.map value k.bases; cdecorators = List.map value k.cdecorators;
                           keywords = List.map (fun (w : A.keyword) -> { w with value = value w.value }) k.keywords } in
          before_its_end ~root:(List.hd (String.split_on_char '.' full)) k;
          if !ran && List.exists calls k.cbody then
            error s.sloc "the bodies of %s and of the class %s inside it both call functions, and the inner one's would run first here: not supported (define %s in the module)" c.cname k.cname k.cname;
          let above, k' = class_ ~full:(full ^ "." ^ k.cname) s k in
          before := !before @ above @ [ k' ];
          known := (k.cname, full ^ "." ^ k.cname) :: !known;
          []
        | A.FunctionDef f ->
          let a = f.fargs in
          let fargs = { A.posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                        kwonlyargs = List.map arg a.kwonlyargs; kw_defaults = List.map (Option.map value) a.kw_defaults;
                        kwarg = Option.map arg a.kwarg; defaults = List.map value a.defaults } in
          [ { s with s = A.FunctionDef { f with fargs; decorators = List.map value f.decorators; returns = Option.map (hint all) f.returns } } ]
        | A.AnnAssign (t, h, v, simple) -> if calls s then ran := true; [ { s with s = A.AnnAssign (t, hint all h, Option.map value v, simple) } ]
        | A.Assign (ts, v) -> if calls s then ran := true; 
          let v = value v in
          [ { s with s = A.Assign (List.map (fun (t : A.expr) -> match t.desc with A.Attribute _ | A.Subscript _ -> value t | _ -> t) ts, v) } ]
        | _ -> if calls s then ran := true; [ W.map_own_exprs value s ]) c.cbody in
    let body = if body = [] then [ { A.s = A.Pass; sloc = s.sloc } ] else body in
    (!before, { s with s = A.ClassDef { c with cname = full; cbody = body } })
  end

let module_ (m : A.module_) : A.module_ =
  if not (List.exists (fun (s : A.stmt) -> match s.s with A.ClassDef c -> List.exists is_class c.cbody | _ -> false) m.body) then m
  else
    { A.body = List.concat_map (fun (s : A.stmt) -> match s.s with
          | A.ClassDef c -> let before, c' = class_ ~full:c.cname s c in before @ [ c' ]
          | _ -> [ s ]) m.body }
