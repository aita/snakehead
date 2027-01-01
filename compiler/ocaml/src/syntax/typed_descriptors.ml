(* SPDX-License-Identifier: MIT *)
(* Descriptors in ordinary (typed) code: an object in a class's body whose class has a __get__, where the program's text says which class that is.

       class Field(Generic[T]):                       class Field(Generic[T]):
           @overload                                      def _snk_descr_class(self, owner: type[Any]) -> Field[T]: return self
           def __get__(self, o: None, owner: type[Any]) -> Field[T]: ...
           @overload
           def __get__(self, o: P, owner: type[Any]) -> T: ...
           def __get__(self, o: P | None, owner: type[Any]) -> Field[T] | T:
               if o is None: return self                  def _snk_descr_get(self, o: P, owner: type[Any]) -> T: return o.raw
               return o.raw
           def __set__(self, o: P, v: T) -> None: ...     def _snk_descr_set(self, o: P, v: T) -> None: ...
       class P:                                       _snk_descr_of_P_x = Field[int](3)
           x = Field[int](3)                          class P:
                                                          @property
                                                          def x(self) -> int: return _snk_descr_of_P_x._snk_descr_get(self, type(self))
                                                          @x.setter
                                                          def x(self, value: int) -> None: _snk_descr_of_P_x._snk_descr_set(self, value)
                                                          @classmethod
                                                          def _snk_class_x(cls) -> Field[int]: return _snk_descr_of_P_x._snk_descr_class(cls)
       P.x                                            P._snk_class_x()

   What the checker then says of types it says of these. Of an overloaded __get__ each form has a body of its own, in which `o is None` is
   decided. One without __set__ is a property without a setter: what CPython would store in the object in its place is an error.
   Dynamic code's are Descriptors'. *)

module A = Ast
module W = Ast_walk

let class_form = "_snk_descr_class"
let class_read x = "_snk_class_" ^ x

(* What __get__ gives: for an object, and for None (None: it does not take that) *)
type form = { returns : A.expr option; of_none : A.expr option option }
type made = {
  tparams : string list;
  bases : (string * A.expr list) list;
  get : form option;
  set : A.expr option option;   (* the hint of the value *)
  named : bool;                 (* __set_name__ *)
  deletes : bool;
  init : A.arg list option;
}

(* Lifetime of all: one program. By a module (Descriptors.stem) and a name there *)
let classes : (string * string, made) Hashtbl.t = Hashtbl.create 16
let imports : (string * string, string option * int * string) Hashtbl.t = Hashtbl.create 32
(* the classes with descriptors in their bodies, each with the names that the class may be asked for, and its bases *)
let owners : (string * string, string list * string list) Hashtbl.t = Hashtbl.create 16
(* the functions that give one, by the hints of their results *)
let makers : (string * string, A.expr) Hashtbl.t = Hashtbl.create 8
(* whether the program has a descriptor's class: where it has none, nothing that is noted asks for another load *)
let any = ref false
(* the attributes whose objects are told their names, by the class's *)
let told : (string * string, unit) Hashtbl.t = Hashtbl.create 8
let forget () = any := false; Hashtbl.reset told; Hashtbl.reset makers; Hashtbl.reset classes; Hashtbl.reset imports; Hashtbl.reset owners

let replace t k v = if Hashtbl.find_opt t k <> Some v then begin Hashtbl.replace t k v; if !any then Several_bases.found := true end

(* The place where the module [md] has the name [n] from, in [t] *)
let rec find ?(depth = 0) t md n =
  if depth > 20 then None
  else match Hashtbl.find_opt t (md, n) with
    | Some v -> Some (md, n, v)
    | None -> match Hashtbl.find_opt imports (md, n) with
      | Some (Some m, _, k) -> find ~depth:(depth + 1) t (Descriptors.last_part m) k
      | _ -> None

(* (a hint in quotes: what it says) *)
let unquoted = Ctxmgr.map_expr (fun (x : A.expr) -> match x.desc with A.Constant (A.Str t) -> W.parse_string_annotation x.loc t | _ -> x)
let subst (by : (string * A.expr) list) (e : A.expr) : A.expr =
  Ctxmgr.map_expr (fun (x : A.expr) -> match x.desc with
      | A.Name n when List.mem_assoc n by -> { x with desc = (List.assoc n by).desc }
      | _ -> x) (unquoted e)

(* The descriptor's methods, with the types that its class gives the parameters of those above it *)
let rec methods_of ?(depth = 0) md n (args : A.expr list) : (string * made * (string * A.expr) list) list =
  if depth > 20 then []
  else match find classes md n with
    | None -> []
    | Some (md, _, c) ->
      let by = if List.length c.tparams = List.length args then List.combine c.tparams args else [] in
      (md, c, by) :: List.concat_map (fun (b, xs) -> methods_of ~depth:(depth + 1) md b (List.map (subst by) xs)) c.bases

let is_none (e : A.expr) = e.desc = A.Constant A.None_
let rec members (e : A.expr) = match e.desc with
  | A.BinOp (a, A.BitOr, b) -> members a @ members b
  | A.Subscript ({ desc = A.Name "Optional"; _ } as o, t) -> members t @ [ { o with desc = A.Constant A.None_ } ]
  | A.Subscript ({ desc = A.Name "Union"; _ }, { desc = A.Tuple ts; _ }) -> List.concat_map members ts
  | _ -> [ e ]
let takes_none (h : A.expr option) = match h with
  | None -> true
  | Some h -> List.exists (fun (m : A.expr) -> is_none m || (match m.desc with A.Name ("object" | "Any") -> true | _ -> false)) (members h)

let decorated n (f : A.funcdef) = List.exists (fun (d : A.expr) -> match d.desc with A.Name k | A.Attribute ({ desc = A.Name _; _ }, k) -> k = n | _ -> false) f.decorators
let object_arg (f : A.funcdef) = match f.fargs.posonlyargs @ f.fargs.args with _ :: o :: _ -> Some o | _ -> None

(* [body] where the name [o] is None ([none]) or is not *)
let decided o ~none (body : A.stmt list) : A.stmt list =
  let rec test (e : A.expr) = match e.desc with
    (* (o itself is None by then, in an expression) *)
    | A.Compare ({ desc = (A.Name _ | A.Constant A.None_) as l; _ }, [ op ], [ r ]) when (l = A.Name o || (none && l = A.Constant A.None_)) && is_none r -> (match op with A.Is | A.Eq -> Some none | A.IsNot | A.NotEq -> Some (not none) | _ -> None)
    | A.UnaryOp (A.Not, x) -> Option.map not (test x)
    | _ -> None in
  let expr = Ctxmgr.map_expr (fun (e : A.expr) -> match e.desc with
      | A.IfExp (t, a, b) -> (match test t with Some true -> a | Some false -> b | None -> e)
      | A.Name n when none && n = o -> { e with desc = A.Constant A.None_ }
      | _ -> e) in
  let ends (s : A.stmt) = match s.s with A.Return _ | A.Raise _ -> true | _ -> false in
  let rec block (ss : A.stmt list) = match ss with
    | [] -> []
    | s :: rest ->
      let mine = match s.s with
        | A.If (t, a, b) -> (match test t with
            | Some true -> block a | Some false -> block b
            | None -> [ { s with s = A.If (t, block a, block b) } ])
        | A.Assert (t, _) when test t = Some true -> []
        | _ -> [ s ] in
      if List.exists ends mine then mine else mine @ block rest in
  List.map (Ctxmgr.map_stmt expr) (block body)

let params (f : A.funcdef) = f.fargs.posonlyargs @ f.fargs.args
let forms = List.map fst Descriptors.methods

(* What the class's body says of it as a descriptor *)
let read_class (c : A.classdef) : made =
  let defs n = List.filter_map (fun (b : A.stmt) -> match b.s with A.FunctionDef f when f.fname = n -> Some (b, f) | _ -> None) c.cbody in
  let gets = defs "__get__" in
  let overloads = List.filter (fun (_, f) -> decorated "overload" f) gets in
  let hint f = Option.bind (object_arg f) (fun (a : A.arg) -> Option.map unquoted a.annotation) in
  let get = match gets, overloads with
    | [], _ -> None
    | [ (_, f) ], [] -> Some { returns = Option.map unquoted f.returns; of_none = (if takes_none (hint f) then Some (Option.map unquoted f.returns) else None) }
    | _, _ :: _ ->
      let of_none, rest = List.partition (fun (_, f) -> match hint f with Some h -> is_none h | None -> false) overloads in
      (match rest with
       | [ (_, f) ] -> Some { returns = Option.map unquoted f.returns; of_none = (match of_none with (_, g) :: _ -> Some (Option.map unquoted g.returns) | [] -> None) }
       | (b, _) :: _ -> Diag.error b.sloc "a __get__ with several overloads for objects is not supported yet: one for None and one for an object"
       | [] -> Diag.error (fst (List.hd overloads)).sloc "a __get__ whose overloads are all for None is not supported: one for an object is needed")
    | (b, _) :: _, [] -> Diag.error b.sloc "__get__ is defined twice" in
  { tparams = List.map (fun (t : A.type_param) -> t.tname) c.ctype_params;
    bases = List.filter_map (fun (b : A.expr) -> match b.desc with
        | A.Name n -> Some (n, [])
        | A.Subscript ({ desc = A.Name n; _ }, { desc = A.Tuple ts; _ }) -> Some (n, ts)
        | A.Subscript ({ desc = A.Name n; _ }, t) -> Some (n, [ t ])
        | _ -> None) c.bases;
    get;
    set = (match defs "__set__" with
        | [ (_, f) ] when f.decorators = [] -> (match params f with [ _; _; v ] -> Some (Option.map unquoted v.annotation) | _ -> Some None)
        | [] -> None
        | (b, _) :: _ -> Diag.error b.sloc "a __set__ with overloads or a decorator is not supported yet");
    named = defs "__set_name__" <> [];
    deletes = defs "__delete__" <> [];
    init = (match defs "__init__" with [ (_, f) ] when not (decorated "overload" f) -> Some (match params f with _ :: ps -> ps | [] -> []) | _ -> None) }

(* The class itself with its methods under the names that the property's functions call them by *)
let descriptor_class (c : A.classdef) : A.stmt list =
  let overloaded = List.exists (fun (b : A.stmt) -> match b.s with A.FunctionDef f -> f.fname = "__get__" && decorated "overload" f | _ -> false) c.cbody in
  let shown (b : A.stmt) n of_ = Hashtbl.replace Diag.shown_names n of_; Ctxmgr.name_source n b.sloc.line of_ in
  (* (owner: type, which is a hint for a class of any kind) *)
  let owner_hint (a : A.arg) =
    let some e = match e.A.desc with A.Name "type" -> { e with A.desc = A.Subscript (e, { e with desc = A.Name "object" }) } | _ -> e in
    let rec go (e : A.expr) = match e.desc with A.BinOp (x, A.BitOr, y) -> { e with desc = A.BinOp (go x, A.BitOr, go y) } | A.Subscript ({ desc = A.Name "Optional"; _ } as o, t) -> { e with desc = A.Subscript (o, go t) } | _ -> some e in
    { a with annotation = Option.map go a.annotation } in
  let owners_hinted (f : A.funcdef) =
    let n = List.length f.fargs.posonlyargs in
    let third k a = if k = 2 then owner_hint a else a in
    { f with fargs = { f.fargs with posonlyargs = List.mapi third f.fargs.posonlyargs; args = List.mapi (fun i a -> third (n + i) a) f.fargs.args } } in
  let hinted o h (f : A.funcdef) =
    let give (a : A.arg) = if a.name = o then { a with annotation = Some h } else a in
    { f with fargs = { f.fargs with posonlyargs = List.map give f.fargs.posonlyargs; args = List.map give f.fargs.args } } in
  let overload ~none = List.find_map (fun (b : A.stmt) -> match b.s with
      | A.FunctionDef f when f.fname = "__get__" && decorated "overload" f ->
        let h = Option.bind (object_arg f) (fun (a : A.arg) -> Option.map unquoted a.annotation) in
        if (match h with Some h -> is_none h | None -> false) = none then Some (f, h) else None
      | _ -> None) c.cbody in
  List.concat_map (fun (b : A.stmt) -> match b.s with
      | A.FunctionDef f when f.fname = "__get__" && decorated "overload" f -> []
      | A.FunctionDef f when f.fname = "__get__" ->
        let n = List.assoc "__get__" Descriptors.methods in
        shown b n f.fname;
        if f.decorators <> [] then Diag.error b.sloc "a __get__ with a decorator is not supported yet";
        let f = owners_hinted f in
        let get f = { b with s = A.FunctionDef { f with A.fname = n } } in
        if not overloaded then [ get f ]
        else begin
          let o = match object_arg f with Some o -> o.name | None -> Diag.error b.sloc "__get__ takes self, an object and its class" in
          let for_object = match overload ~none:false with
            | Some (g, Some h) -> get { (hinted o h f) with returns = g.returns; body = decided o ~none:false f.body }
            | _ -> Diag.error b.sloc "the overload of __get__ for an object needs a hint for it" in
          for_object :: (match overload ~none:true with
              | None -> []
              | Some (g, _) ->
                shown b class_form f.fname;
                let without (l : A.arg list) = List.filter (fun (a : A.arg) -> a.name <> o) l in
                let body = List.map (Ctxmgr.map_stmt (fun (e : A.expr) -> match e.desc with
                    | A.Call (({ desc = A.Attribute (({ desc = A.Call ({ desc = A.Name "super"; _ }, _, _); _ } as s), "__get__"); _ } as h), _ :: args, kws) ->
                      { e with desc = A.Call ({ h with desc = A.Attribute (s, class_form) }, args, kws) }
                    | _ -> e)) (decided o ~none:true f.body) in
                (* (beside the other, at a place of its own) *)
                [ { A.sloc = { b.sloc with col = b.sloc.col + 1 }; s = A.FunctionDef { f with fname = class_form; returns = g.returns; body;
                                                                      fargs = { f.fargs with posonlyargs = without f.fargs.posonlyargs; args = without f.fargs.args } } } ])
        end
      | A.FunctionDef f when List.mem f.fname forms ->
        let n = List.assoc f.fname Descriptors.methods in
        shown b n f.fname;
        [ { b with s = A.FunctionDef { (if f.fname = "__set_name__" then { f with fargs = { f.fargs with args = List.mapi (fun i a -> if i = 1 then owner_hint a else a) f.fargs.args } } else f) with fname = n } } ]
      | _ -> [ b ]) c.cbody

(* The types that the call [f](args) gives the class's type parameters: written (Field[int](...), x: Field[int] = ...), or by an argument that is a
   literal or a class where the __init__ has the parameter itself, or type[T] *)
let types_given ?returns (made : made) (written : A.expr option) args (kws : A.keyword list) : (string * A.expr) list =
  let ts = match written with Some { A.desc = A.Tuple ts; _ } -> ts | Some t -> [ t ] | None -> [] in
  if made.tparams = [] then []
  else if List.length ts = List.length made.tparams then List.combine made.tparams (List.map unquoted ts)
  else
    let literal (e : A.expr) = match e.desc with
      | A.Constant (A.Int _) -> Some "int" | A.Constant (A.Float _) -> Some "float" | A.Constant (A.Str _) -> Some "str" | A.Constant (A.Bytes _) -> Some "bytes"
      | A.Constant (A.Bool _) -> Some "bool"
      | _ -> None in
    let ps = Option.value made.init ~default:[] in
    let given = List.mapi (fun i e -> (Option.map (fun (p : A.arg) -> p.name) (List.nth_opt ps i), e)) args @ List.map (fun (k : A.keyword) -> (k.arg, k.value)) kws in
    List.filter_map (fun (p : A.arg) ->
        match Option.map unquoted p.annotation, List.assoc_opt (Some p.name) given with
        | Some { desc = A.Name t; _ }, Some e when List.mem t made.tparams -> Option.map (fun k -> (t, { e with A.desc = A.Name k })) (literal e)
        | Some { desc = A.Subscript ({ desc = A.Name "type"; _ }, { desc = A.Name t; _ }); _ }, Some ({ desc = A.Name _; _ } as e) when List.mem t made.tparams -> Some (t, e)
        (* (the function under the decorator: what it gives) *)
        | Some { desc = A.Subscript ({ desc = A.Name "Callable"; _ }, { desc = A.Tuple [ _; { desc = A.Name t; _ } ]; _ }); _ }, Some _ when returns <> None && List.mem t made.tparams ->
          Option.map (fun r -> (t, unquoted r)) returns
        | _ -> None) ps

(* The function of a method under a descriptor's class as its decorator: @Lazy def v(self) -> int *)
let plain c x = "_snk_descr_function_" ^ c ^ "_" ^ x

(* The module that is read is dynamic code's from now on (one with the marker is taken as typed code first): what was noted of it goes *)
let drop () =
  let md = Descriptors.stem !Diag.file in
  let clear t = Hashtbl.filter_map_inplace (fun (m, _) v -> if m = md then None else Some v) t in
  clear classes; clear owners; clear makers

let module_ (m : A.module_) : A.module_ =
  let md = Descriptors.stem !Diag.file in
  List.iter (fun (s : A.stmt) -> match s.s with
      | A.ImportFrom (from, als, level) ->
        List.iter (fun (a : A.alias) -> replace imports (md, Option.value a.asname ~default:a.aname) (from, level, a.aname)) als
      | A.ClassDef c when Hashtbl.length classes > 0 || List.exists (fun (b : A.stmt) -> match b.s with A.FunctionDef f -> List.mem f.fname forms | _ -> false) c.cbody
                          || c.bases <> [] ->
        let made = read_class c in
        if not !any && (made.get <> None || made.set <> None || made.named || made.deletes) then begin any := true; Several_bases.found := true end;
        replace classes (md, c.cname) made;
        (* (for dynamic code that has one in a class's body: Descriptors) *)
        let all = List.sort_uniq compare (List.concat_map (fun (_, c, _) ->
            List.filter_map (fun (is, n) -> if is then Some n else None) [ (c.get <> None, "__get__"); (c.set <> None, "__set__"); (c.deletes, "__delete__"); (c.named, "__set_name__") ]) (methods_of md c.cname [])) in
        let all = List.sort_uniq compare (all @ Option.value (Hashtbl.find_opt Descriptors.known c.cname) ~default:[]) in
        if all <> [] then replace Descriptors.known c.cname all
      | A.FunctionDef { fname; decorators = []; returns = Some r; type_params = []; is_async = false; _ } when Hashtbl.length classes > 0 ->
        (match (unquoted r).desc with
         | (A.Name n | A.Subscript ({ desc = A.Name n; _ }, _)) when find classes md n <> None -> replace makers (md, fname) (unquoted r)
         | _ -> ())
      | _ -> ()) m.body;
  let is_descriptor n = List.exists (fun (_, c, _) -> c.get <> None || c.set <> None) (methods_of md n []) in
  let holders = ref false in
  let attribute (c : A.classdef) (b : A.stmt) : (string * A.expr option * string * A.expr option * A.expr list * A.keyword list * A.expr) option =
    let call hint (v : A.expr) x = match v.desc with
      | A.Call ({ desc = A.Name d; _ }, args, kws) when is_descriptor d -> Some (x, hint, d, None, args, kws, v)
      | A.Call ({ desc = A.Subscript ({ desc = A.Name d; _ }, t); _ }, args, kws) when is_descriptor d -> Some (x, hint, d, Some t, args, kws, v)
      (* (a function of this module or of another: the class by the name that this one has for it) *)
      | A.Call ({ desc = A.Name f; _ }, args, kws) -> (match find makers md f with
          | Some (_, _, { desc = A.Name d; _ }) when is_descriptor d -> Some (x, hint, d, None, args, kws, v)
          | Some (_, _, { desc = A.Subscript ({ desc = A.Name d; _ }, t); _ }) when is_descriptor d -> Some (x, hint, d, Some t, args, kws, v)
          | _ -> None)
      | _ -> None in
    match b.s with
    | A.Assign ([ { desc = A.Name x; _ } ], v) -> call None v x
    | A.AnnAssign ({ desc = A.Name x; _ }, h, Some v, _) -> call (Some h) v x
    | A.FunctionDef { fname = x; decorators = [ d ]; _ } -> call None (A.mk (A.Call (d, [ A.mk (A.Name (plain c.cname x)) d.loc ], [])) d.loc) x
    | _ -> None in
  let class_ ~top (s : A.stmt) (c : A.classdef) : A.stmt list =
    let own = List.filter_map (fun (b : A.stmt) -> Option.map (fun a -> (b, a)) (attribute c b)) c.cbody in
    let before = ref [] and after = ref [] and asked = ref [] and k = ref 0 in
    let cbody = descriptor_class c in
    let cbody = List.concat_map (fun (b : A.stmt) -> match List.find_opt (fun (b', _) -> b' == b) own with
        | None ->
          (* (one whose class has a __set_name__ alone: an attribute, which is told its name) *)
          (match b.s with
           | (A.Assign ([ { desc = A.Name x; _ } ], { desc = A.Call ({ desc = (A.Name d | A.Subscript ({ desc = A.Name d; _ }, _)); _ }, _, _); _ })
             | A.AnnAssign ({ desc = A.Name x; _ }, _, Some { desc = A.Call ({ desc = (A.Name d | A.Subscript ({ desc = A.Name d; _ }, _)); _ }, _, _); _ }, _))
             when List.exists (fun (_, c, _) -> c.named || c.deletes) (methods_of md d []) ->
             if not top || List.exists (fun (_, c, _) -> c.deletes) (methods_of md d []) then
               Diag.error b.sloc "%s, an object whose class has a %s, is not supported here yet" x (if top then "__delete__ but no __get__" else "__set_name__, in a class inside a function or another class");
             incr k;
             Hashtbl.replace told (c.cname, x) ();
             let l = { s.sloc with line = s.sloc.end_line; col = s.sloc.end_col + 60 + !k } in
             let e d = A.mk d l in
             after := !after @ [ { A.sloc = l; s = A.Expr (e (A.Call (e (A.Attribute (e (A.Attribute (e (A.Name c.cname), x)), List.assoc "__set_name__" Descriptors.methods)),
                                                                     [ e (A.Name c.cname); e (A.Constant (A.Str x)) ], []))) } ]
           | _ -> ());
          [ b ]
        | Some (_, (x, hint, d, written, args, kws, value)) ->
          holders := true;
          let no fmt = Printf.ksprintf (fun t -> Diag.error b.sloc "%s" (x ^ ", a descriptor, " ^ t)) fmt in
          if not top then no "in a class inside a function or another class is not supported yet";
          if c.cdecorators <> [] then no "in a class under a decorator is not supported yet";
          if c.ctype_params <> [] then no "in a generic class is not supported yet";
          if List.length (List.filter (fun (b : A.stmt) -> Hashtbl.mem (W.assigned_names [ b ]) x || W.def_name b = Some x) c.cbody) > 1 then no "given another value in the class's body is not supported yet";
          let local = List.concat_map (fun (b : A.stmt) -> Hashtbl.fold (fun n () l -> n :: l) (W.assigned_names [ b ]) (Option.to_list (W.def_name b))) c.cbody in
          if W.exists_expr (fun e -> match e.desc with A.Name n -> List.mem n local | _ -> false) value then no "made with another name of the class's body is not supported yet";
          let chain = methods_of md d [] in
          let _, made, _ = List.hd chain in
          let written = match written, Option.map unquoted hint with
            | Some _, _ -> written
            | None, Some { desc = A.Subscript ({ desc = A.Name h; _ }, t); _ } when h = d -> Some t
            | None, _ -> None in
          let by = types_given ?returns:(match b.s with A.FunctionDef f -> f.returns | _ -> None) made written args kws in
          let chain = methods_of md d (if List.length by = List.length made.tparams then List.map (fun t -> List.assoc t by) made.tparams else []) in
          let first f = List.find_map (fun (md, c, by) -> Option.map (fun v -> (md, v, by)) (f c)) chain in
          let own_type (e : A.expr) =
            let self = A.mk (A.Name d) b.sloc in
            if by = [] then self else A.mk (A.Subscript (self, match by with [ (_, t) ] -> t | l -> A.mk (A.Tuple (List.map snd l)) b.sloc)) e.loc in
          (* a hint of the descriptor's class, as this module writes it; None: left to inference *)
          let here where by (h : A.expr option) = Option.bind h (fun h ->
              let h = subst (("Self", own_type h) :: by) h in
              let free = List.concat_map (fun (_, (c : made), _) -> c.tparams) chain in
              let given = List.map snd by in
              if W.exists_expr (fun e -> match e.desc with A.Name n -> List.mem n free && not (List.exists (fun (g : A.expr) -> W.exists_expr (fun e -> e.desc = A.Name n) g) given) | _ -> false) h then
                no "of the generic class %s needs its type here: %s[...](...)" d d;
              if where = md then Some h
              else
                let known = [ "int"; "str"; "float"; "bool"; "bytes"; "bytearray"; "list"; "dict"; "set"; "frozenset"; "tuple"; "type"; "object"; "None" ] in
                let of_args n = List.exists (fun (g : A.expr) -> W.exists_expr (fun e -> e.desc = A.Name n) g) (given @ [ own_type h ]) in
                if W.exists_expr (fun e -> match e.desc with A.Name n -> not (List.mem n known || of_args n) | _ -> false) h then None else Some h) in
          let get = first (fun c -> c.get) and set = first (fun c -> c.set) in
          let var = Descriptors.holder_prefix ^ c.cname ^ "_" ^ x in
          incr k;
          let base = { b.sloc with line = b.sloc.end_line; col = b.sloc.end_col + (20 * !k) } in
          let at j = { base with A.col = base.col + j } in
          let e j d = A.mk d (at j) in
          let method_ j n args = e j (A.Call (e j (A.Attribute (e j (A.Name var), n)), args, [])) in
          let arg ?annotation j p = { A.name = p; annotation; aloc = at j } in
          let def j ?returns decorator args body = { A.sloc = at j; s = A.FunctionDef { A.fname = fst decorator; decorators = [ snd decorator ]; returns; type_params = []; is_async = false;
                fargs = { posonlyargs = []; args; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] }; body = [ { A.sloc = at (j + 1); s = body } ] } } in
          List.iter (fun n -> Ctxmgr.name_source n base.line Descriptors.no_frame) [ x; "$set_" ^ x; class_read x ];
          let methods = List.to_seq Descriptors.methods |> Hashtbl.of_seq in
          let named n = Hashtbl.find methods n in
          let given_any = ref false in
          (match b.s with
           | A.FunctionDef f ->
             if f.is_async then no "made of an async method is not supported yet";
             let calls_super = ref false in
             List.iter (fun b -> ignore (Ctxmgr.map_stmt (fun (e : A.expr) -> (match e.desc with A.Name ("super" | "__class__") -> calls_super := true | _ -> ()); e) b)) f.body;
             if !calls_super then no "made of a method that calls super() is not supported yet";
             let first = function (a : A.arg) :: rest when a.annotation = None -> { a with annotation = Some (A.mk (A.Name c.cname) a.aloc) } :: rest | l -> l in
             let fargs = if f.fargs.posonlyargs <> [] then { f.fargs with posonlyargs = first f.fargs.posonlyargs } else { f.fargs with args = first f.fargs.args } in
             let n = plain c.cname x in
             Ctxmgr.name_source n b.sloc.line f.fname; Hashtbl.replace Diag.shown_names n f.fname;
             before := !before @ [ { b with s = A.FunctionDef { f with fname = n; decorators = []; fargs } } ];
             (* (one that takes a Callable[[Any], T]: a function of any object) *)
             let of_any = match Option.bind made.init (fun ps -> List.nth_opt ps 0) with
               | Some { annotation = Some h; _ } -> (match (unquoted h).desc with
                   | A.Subscript ({ desc = A.Name "Callable"; _ }, { desc = A.Tuple [ { desc = A.List [ { desc = A.Name ("Any" | "object"); _ } as any ]; _ }; _ ]; _ }) -> Some any
                   | _ -> None)
               | _ -> None in
             Option.iter (fun any ->
                 let l = { b.sloc with A.col = b.sloc.col + 3 } in
                 let e d = A.mk d l and st s = { A.sloc = l; s } in
                 let o = e (A.Name "o") in
                 Ctxmgr.name_source (n ^ "_any") l.line Descriptors.no_frame;
                 before := !before @ [ st (A.FunctionDef { f with fname = n ^ "_any"; decorators = []; fargs = { f.fargs with posonlyargs = []; args = [ { A.name = "o"; annotation = Some any; aloc = l } ] };
                     body = [ st (A.Assert (e (A.Call (e (A.Name "isinstance"), [ o; e (A.Name c.cname) ], [])), None));
                              st (A.Return (Some (e (A.Call (e (A.Name n), [ o ], []))))) ] }) ]) of_any;
             if of_any <> None then given_any := true
           | _ -> ());
          let value = match value.desc with
            | A.Call (d, [ { desc = A.Name n; loc } ], []) when !given_any -> { value with desc = A.Call (d, [ A.mk (A.Name (n ^ "_any")) loc ], []) } | _ -> value in
          before := !before @ [ { b with s = (match hint with
              | Some h when (match (unquoted h).desc with A.Subscript ({ desc = A.Name "ClassVar"; _ }, _) -> false | _ -> true) -> A.AnnAssign (A.mk (A.Name var) b.sloc, h, Some value, true)
              | _ -> A.Assign ([ A.mk (A.Name var) b.sloc ], value)) } ];
          if List.exists (fun (_, c, _) -> c.named) chain then
            after := !after @ [ (let l = { s.sloc with line = s.sloc.end_line; col = s.sloc.end_col + 60 + !k } in
                                 let e d = A.mk d l in
                                 { A.sloc = l; s = A.Expr (e (A.Call (e (A.Attribute (e (A.Name var), named "__set_name__")), [ e (A.Name c.cname); e (A.Constant (A.Str x)) ], []))) }) ];
          match get with
          | None -> no "whose class has no __get__ is not supported yet"
          | Some (gm, get, gby) ->
            let self = e 2 (A.Name "self") in
            def 1 ?returns:(here gm gby get.returns) (x, e 1 (A.Name "property")) [ arg 1 "self" ]
              (A.Return (Some (method_ 2 (named "__get__") [ self; e 2 (A.Call (e 2 (A.Name "type"), [ self ], [])) ])))
            :: (match set with
                | None -> []
                | Some (sm, h, sby) ->
                  let annotation = match here sm sby h with Some h -> h | None -> no "whose __set__ has a value of a type that this module does not know is not supported yet: %s has to be imported from the module that the type is in, or the value be of a built-in type" d in
                  [ def 6 ~returns:(e 6 (A.Constant A.None_)) (x, e 6 (A.Attribute (e 6 (A.Name x), "setter"))) [ arg 6 "self"; arg ~annotation 7 "value" ]
                      (A.Expr (method_ 7 (named "__set__") [ e 7 (A.Name "self"); e 8 (A.Name "value") ])) ])
            @ (match get.of_none with
                | None -> []
                | Some r ->
                  asked := x :: !asked;
                  let split = List.exists (fun (_, c, _) -> match c.get with Some g -> g == get && g.of_none <> Some g.returns | None -> false) chain in
                  let cls = e 12 (A.Name "cls") in
                  [ def 11 ?returns:(here gm gby r) (class_read x, e 11 (A.Name "classmethod")) [ arg 11 "cls" ]
                      (A.Return (Some (if split then method_ 12 class_form [ cls ] else method_ 12 (named "__get__") [ e 12 (A.Constant A.None_); cls ]))) ])) cbody in
    if top then replace owners (md, c.cname) (!asked, List.filter_map (fun (b : A.expr) -> match b.desc with A.Name n | A.Subscript ({ desc = A.Name n; _ }, _) -> Some n | _ -> None) c.bases);
    !before @ ({ s with s = A.ClassDef { c with cbody } } :: !after) in
  (* a descriptor's class of dynamic code, whose methods have no types *)
  let of_dynamic n = match Hashtbl.find_opt imports (md, n) with
    | Some (Some from, _, k) -> Hashtbl.mem Descriptors.known k && Hashtbl.mem Descriptors.classes_of (Descriptors.last_part from, k) && find classes md n = None
    | _ -> false in
  let rec stmt ~top (s : A.stmt) : A.stmt list = match s.s with
    | A.ClassDef c ->
      List.iter (fun (b : A.stmt) -> match b.s with
          | A.Assign (_, { desc = A.Call ({ desc = A.Name d; _ }, _, _); _ }) | A.AnnAssign (_, _, Some { desc = A.Call ({ desc = A.Name d; _ }, _, _); _ }, _)
          | A.FunctionDef { decorators = { desc = A.Name d; _ } :: _; _ } when of_dynamic d ->
            Diag.error b.sloc "%s is a descriptor's class of dynamic code: one in a class of typed code is not supported, as its methods have no types" d
          | _ -> ()) c.cbody; class_ ~top s { c with cbody = List.concat_map (stmt ~top:false) c.cbody }
    | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with body = List.concat_map (stmt ~top:false) f.body } } ]
    | _ -> [ W.map_blocks (List.concat_map (stmt ~top:false)) s ] in
  (* (nothing of a program without descriptors is touched) *)
  if not (!any || Hashtbl.length Descriptors.known > 0) then m
  else begin
    let body = List.concat_map (stmt ~top:true) m.body in
    let rec has ?(depth = 0) md n x = depth < 20 && match find owners md n with
      | Some (md, _, (xs, bases)) -> List.mem x xs || List.exists (fun b -> has ~depth:(depth + 1) md b x) bases
      | None -> false in
    let expr (e : A.expr) = match e.desc with
      | A.Attribute (({ desc = A.Name c; _ } as o), x) when has md c x -> { e with desc = A.Call ({ e with desc = A.Attribute (o, class_read x) }, [], []) }
      | A.Call (({ desc = A.Attribute (o, n); _ } as f), args, kws) when List.mem n forms -> { e with desc = A.Call ({ f with desc = A.Attribute (o, List.assoc n Descriptors.methods) }, args, kws) }
      | _ -> e in
    ignore !holders;
    { A.body = List.map (Ctxmgr.map_stmt expr) body }
  end
