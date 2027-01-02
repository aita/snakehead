(* SPDX-License-Identifier: MIT *)
(* The classes that a module loaded while the program runs may derive from (docs/design/loading.md, 11).

   What the compiler works out of a class counts with every class below it, so one that comes later has to be there already. For
   each class of the modules that the program gives there is one more, below it, that asks for each method whether the
   class of the object has one of its own:

       class Shape(_m.Shape):
           def __init__(self, name: str, size: int = 1) -> None:
               super().__init__(name, size)

           def area(self) -> float:
               _f = _over(self, "area")
               if _f is None:
                   return super().area()
               return _f()

   They are in a module for each of the program's, of dynamic code, whose hints convert what goes in and out. It is imported when a
   loaded module first derives from a class of that module's. The class that a loaded module writes is one below, which the
   runtime makes (runtime/vm/derived.inc): an object of it is an object of this one to all compiled code.

   A line of [facts] for each class, and for what it has, tells the runtime what a class below may have:
     c NAME          a class to derive from; what follows is its
     i               an __init__ that has to run
     a NAME          a method without an implementation
     m NAME          a method, p NAME a property: asked for
     d NAME AT VALUE the default of the method's parameter AT (its place, or =ITS NAME), as derived.inc writes a value
     v NAME          a class attribute (Check_names.const_getter asks for its value)
     x NAME WHY      none that a class below may have of its own
     n NAME WHY      a class that none can derive from *)
module A = H1.Tree
open Hir

type made = { python : string; name : string; path : string; text : string; facts : string; classes : string list; lines : ((string * string) * string) list; said : (string * string) list }

let module_name i = Printf.sprintf "%s%d" Semantic.Class_consts.adapter_prefix i

exception Cannot of string
let cannot fmt = Printf.ksprintf (fun s -> raise (Cannot s)) fmt

let is_name n = n <> "" && String.for_all (function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false) n

(* A type as the made module writes it. [other]: the name there of a module whose class it is *)
let rec hint other (t : ty) =
  let h = hint other in
  let many ts = String.concat ", " (List.map h ts) in
  let of_module cmod n =
    let there = match Option.bind (Hashtbl.find_opt Semantic.Context.pctx.module_globals cmod) (fun g -> Hashtbl.find_opt g n) with
      | Some (GClass _ | GEnum _) -> is_name n
      | _ -> false in
    match Hashtbl.find_opt mod_pynames cmod with
    | Some py when there -> other py ^ "." ^ n
    | _ -> cannot "of type %s" (ty_name t) in
  match t with
  | TInt -> "int" | TFloat -> "float" | TBool -> "bool" | TStr -> "str" | TBytes -> "bytes" | TByteArray -> "bytearray"
  | TNone -> "None" | TAny -> "Any"
  | TList e -> "list[" ^ h e ^ "]"
  | TSet e -> "set[" ^ h e ^ "]"
  | TFrozenSet e -> "frozenset[" ^ h e ^ "]"
  | TDict (k, v) -> "dict[" ^ many [ k; v ] ^ "]"
  | TTuple [] -> "tuple[()]"
  | TTuple ts -> "tuple[" ^ many ts ^ "]"
  | TTupleOf e -> "tuple[" ^ h e ^ ", ...]"
  | TOptional e -> h e ^ " | None"
  | TUnion ts -> String.concat " | " (List.map h ts)
  | TIter e -> "Iterator[" ^ h e ^ "]"
  | TGen (a, b, c) -> "Generator[" ^ many [ a; b; c ] ^ "]"
  | TFunc (ps, r) -> "Callable[[" ^ many ps ^ "], " ^ h r ^ "]"
  | TClass { cbuiltin = true; cname; _ } when is_name cname -> cname
  | TClass { cself = false; origin = None; targs = []; tparams = []; chost = None; cmod; cname; _ } -> of_module cmod cname
  | TEnum e -> of_module e.emod e.ename
  | TLiteral (b, _) | TMaybe b when b = TStr || b = TInt || b = TBool -> cannot "of type %s" (ty_name t)
  | _ -> cannot "of type %s" (ty_name t)

let rec constant (e : expr) = match e.e with
  | Int n -> if Int64.compare n 0L < 0 then Printf.sprintf "(%Ld)" n else Int64.to_string n
  | Float (_, s) when s <> "" -> s
  | Bool b -> if b then "True" else "False"
  | Str s when String.for_all (fun c -> c >= ' ' && c < '\127' && c <> '"' && c <> '\\') s -> "\"" ^ s ^ "\""
  | None_ -> "None"
  | Const k -> constant k.kvalue
  | Widen e | WidenUnion e | Call (Builtin { bk = AnyBox; _ }, [ e ], _) -> constant e
  | _ -> raise Not_found

(* ... and as the runtime writes the value to compare it (default_text in derived.inc) *)
let rec shown_constant (e : expr) = match e.e with
  | Int n -> "i" ^ Int64.to_string n
  | Float (f, _) -> Printf.sprintf "f%.17g" f
  | Bool b -> if b then "True" else "False"
  | Str s -> "s" ^ s
  | Const k -> shown_constant k.kvalue
  | Widen e | WidenUnion e | Call (Builtin { bk = AnyBox; _ }, [ e ], _) -> shown_constant e
  | _ -> "None"

(* Whether the def [f] writes None as the default of its parameter [n] (of a T | None, as [constant] does not read it) *)
let none_default (f : A.funcdef) n =
  let a = f.fargs in
  let rec last k xs = if List.length xs <= k then xs else last k (List.tl xs) in
  let none (e : A.expr) = e.desc = A.Constant A.None_ in
  let from (ps : A.arg list) ds = List.exists2 (fun (p : A.arg) d -> p.name = n && Option.fold ~none:false ~some:none d) ps ds in
  from (last (List.length a.defaults) (a.posonlyargs @ a.args)) (List.map Option.some a.defaults) || from a.kwonlyargs a.kw_defaults

(* ... of a parameter of Iterable, Sequence or Mapping, whose method there is once for each type that it takes: so is the one below (Syntax.Read_params) *)
let rec read_hint other kind (t : ty) = match t with
  | TList e -> kind ^ "[" ^ hint other e ^ "]"
  | TDict (k, v) -> kind ^ "[" ^ hint other k ^ ", " ^ hint other v ^ "]"
  | TOptional t -> read_hint other kind t ^ " | None"
  | t -> hint other t

(* The parameters as a def writes them, and as a call passes them on. [take]: whether an Any carries a value of a type on. [kinds]: the
   parameters of Iterable, Sequence and Mapping. [factory]: what makes the default of a dataclass's parameter, a call *)
let parameters ?def ?(kinds = []) ?(factory = fun _ -> None) other ~take (ps : param list) =
  let one (p : param) =
    if not (is_name p.pname) then cannot "whose parameter %s has no name that can be written" p.pname;
    if not (take p.pty) then cannot "whose parameter %s is of type %s" p.pname (ty_name p.pty);
    let made = factory p in
    let dflt = match p.pdefault with
      | _ when made <> None -> " | None = None"
      | Some d when p.pkind <> VarArgs && p.pkind <> KwArgs -> (try " = " ^ (if Option.fold ~none:false ~some:(fun f -> none_default f p.pname) def then "None" else constant d) with Not_found -> cannot "whose parameter %s has a default that is no constant" p.pname)
      | _ -> "" in
    let t = try (match List.assoc_opt p.pname kinds with Some k -> read_hint other k | None -> hint other) (match p.pkind, p.pty with VarArgs, TTupleOf t -> t | KwArgs, TDict (_, t) -> t | _, t -> t)
      with Cannot _ -> cannot "whose parameter %s is of type %s" p.pname (ty_name p.pty) in
    p.pname ^ ": " ^ t ^ dflt in
  let of_kind k = List.filter (fun (p : param) -> p.pkind = k) ps in
  let pos = of_kind PosOnly and both = of_kind Positional and star = of_kind VarArgs and kw = of_kind KwOnly and rest = of_kind KwArgs in
  let def = List.map one pos @ (if pos = [] then [] else [ "/" ]) @ List.map one both
            @ (match star with p :: _ -> [ "*" ^ one p ] | [] -> if kw = [] then [] else [ "*" ]) @ List.map one kw @ List.map (fun p -> "**" ^ one p) rest in
  let n (p : param) = p.pname in
  let given p = if factory p = None then n p else "made_" ^ n p in
  let pass = List.map given (pos @ both) @ List.map (fun p -> "*list_" ^ n p) star @ List.map (fun p -> n p ^ "=" ^ given p) kw @ List.map (fun p -> "**" ^ n p) rest in
  (String.concat "" (List.map (fun s -> ", " ^ s) def), String.concat ", " pass,
   (* (dynamic code spreads a list or a tuple, by its type) *)
   List.filter_map (fun (p : param) -> Option.map (fun f -> Printf.sprintf "    made_%s: %s = %s if %s is None else %s" (n p) (hint other p.pty) f (n p) (n p)) (factory p)) (pos @ both @ kw)
   @ List.map (fun (p : param) -> match p.pty with TTupleOf t -> Printf.sprintf "    list_%s: list[%s] = list(%s)" (n p) (hint other t) (n p) | _ -> cannot "whose parameter %s is of type %s" p.pname (ty_name p.pty)) star)

(* Why no class derives from [c]; None: one may *)
let why_none (c : cls) =
  if c.tparams <> [] || c.origin <> None then Some "it is generic"
  else if c.chost <> None then Some "it is a class of the host's"
  else if Hashtbl.mem Semantic.Decl.final_classes (Semantic.Stdmods.abstract_key c "") then Some "it is final"
  else match c.ckind with
    | CKNamedTuple -> Some "it is a NamedTuple"
    | CKTypedDict _ -> Some "it is a TypedDict"
    | CKProtocol | CKErased _ -> Some "it is a Protocol"
    | CKPlain ->
      if c.value then Some "it is a frozen dataclass, whose objects are values"
      else if List.exists (fun (k : cls) -> k.origin <> None || k.chost <> None) (strict_ancestors c) then Some "its base is generic or the host's"
      else if not (is_name c.cname) then Some "it is defined in another class or in a function"
      else None

let methods_of (c : cls) =
  let seen = Hashtbl.create 16 in
  List.concat_map (fun (k : cls) ->
      if k.cbuiltin then [] else
        List.filter (fun (m : meth) -> if Hashtbl.mem seen m.mname then false else (Hashtbl.replace seen m.mname (); true)) k.methods) (c :: strict_ancestors c)

let flat = String.map (fun ch -> if ch = '\n' then ' ' else ch)

(* The class below [c]: its lines, each with the member that it is of, and its facts *)
let class_ other (c : cls) =
  let lines = ref [] and facts = ref [] in
  let fact fmt = Printf.ksprintf (fun s -> facts := flat s :: !facts) fmt in
  let line who fmt = Printf.ksprintf (fun s -> lines := (who, s) :: !lines) fmt in
  let boxes t = t = TNone || (Lowering.Dyn_conv.box_text t "x" <> None && Semantic.Types.boxed_in_dynamic t) in
  let reads t = Lowering.Dyn_conv.to_text t "x" <> None in
  let body = ref 0 in
  let put name ls = if ls <> [] then (incr body; line name ""; List.iter (fun l -> line name "    %s" l) ls) in
  let all = methods_of c in
  let has n = List.exists (fun (m : meth) -> m.mname = n) all in
  let exception_ = subclass c Semantic.Exceptions.base_exc in
  fact "c %s" c.cname;
  (* (its own: a class that @dataclass gives one has it nowhere else, nor has an exception's compiled to C++) *)
  let init = init_source c in
  let own = match init with `Own m -> Some m | `Gen _ | `None -> None in
  (match init with
   | `None -> ()
   | `Own _ | `Gen _ ->
     fact "i";
     let factory (p : param) =
       if not (Semantic.Decl.is_factory_default p.pdefault) then None
       else match List.find_opt (fun (f : field) -> Syntax.Own_member.unmarked f.fname = p.pname)
                    (List.concat_map (fun (k : cls) -> if k.dataclass then dc_fields k else []) (c :: strict_ancestors c)) with
         | Some { fopts = { ffactory = Some e; _ }; _ } ->
           let no () = cannot "whose parameter %s has a default_factory that is no name" p.pname in
           (match e.desc with
            | A.List [] -> Some "[]" | A.Dict ([], []) -> Some "{}" | A.Call ({ desc = A.Name ("set", _); _ }, [], []) -> Some "set()"
            | A.Call ({ desc = A.Name (n, _); _ }, [], []) when is_name n ->
              (match Option.bind (Hashtbl.find_opt Semantic.Context.pctx.module_globals c.cmod) (fun g -> Hashtbl.find_opt g n) with
               | Some (GClass _ | GFunc _) -> Some ("_m." ^ n ^ "()")
               | _ -> no ())
            | _ -> no ())
         | None | Some _ -> cannot "whose parameter %s has a default that is not known" p.pname in
     (match parameters ~factory ?def:(Option.map (fun (m : meth) -> m.mast) own) other ~take:reads (Semantic.Decl.ctor_params c) with
      | def, pass, lists -> put "__init__" ([ Printf.sprintf "def __init__(self%s) -> None:" def ] @ lists @ [ Printf.sprintf "    super().__init__(%s)" pass ])
      | exception Cannot why -> (if own <> None && not exception_ then () else cannot "it has an __init__ %s" why)));
  let asked ?(prop = false) ?(level = false) ?(lists = []) n def ret first rest =
    if prop then fact "p %s" n else fact "m %s" n;
    (* (a static one too has the class here: what is called on the class, or on an object, runs on one of that class) *)
    let self = if level then "cls" else "self" in
    if level then fact "s %s" n;
    if prop then
      put n [ "@property"; Printf.sprintf "def %s(self) -> %s:" n ret; Printf.sprintf "    _v = _over_value(self, %S, _none)" n; "    if _v is _none:"; "        " ^ first; "    return _v" ]
    else put n ((if level then [ "@classmethod" ] else []) @ [ Printf.sprintf "def %s(%s%s) -> %s:" n self def ret ] @ lists @ [ Printf.sprintf "    _f = _over(%s, %S)" self n; "    if _f is None:"; "        " ^ first ] @ rest) in
  List.iter (fun (m : meth) ->
      let n = m.mname in
      let key = Semantic.Stdmods.abstract_key m.mcls n in
      let own = is_name n && not (String.starts_with ~prefix:"_snk" n) && not (String.starts_with ~prefix:("_" ^ m.mcls.cname ^ "__") n) in
      if own && not (List.mem n [ "__init__"; "__new__"; "__post_init__"; "__init_subclass__"; "__class_getitem__"; "__set_name__" ]) then
        match
          (* (argparse's formatters are changed by those that they have for that) *)
          if String.starts_with ~prefix:"_" n && not (String.starts_with ~prefix:"__" n) && Semantic.Stdmods.is_std_module m.mcls.cmod && not (String.ends_with ~suffix:"HelpFormatter" m.mcls.cname) then
            cannot "it is private to the standard library";
          if m.mcls.cmod = "struct" && n = "iter_unpack" then cannot "its result is an iterator";   (* (known here, or the library is compiled twice for it) *)
          if Hashtbl.mem Semantic.Decl.final_methods key then cannot "it is final";
          if m.mnoalloc <> None || m.mnoraise <> None then cannot "it is claimed @noalloc or @noraise";
          if m.mast.is_async then cannot "it is a coroutine method";
          if m.mast.type_params <> [] || m.mmono <> [] || Semantic.Decl.is_bridge m || Semantic.Check_tools.method_overloads c m <> None then cannot "it is generic or overloaded";
          if m.mhost <> None then cannot "it is the host's";
          let prop = is_user_property m in
          (* (typed code's `other: object` is the class: Decl) *)
          let ps = match n, m.msig.params with "__eq__", [ { pty = TClass _; _ } as p ] -> [ { p with pty = TAny } ] | _, ps -> ps in
          let def, pass, lists = parameters ~def:m.mast ~kinds:(match Hashtbl.find_opt Syntax.Read_params.of_def (m.mcls.cmod, m.mloc) with Some d -> d.params | None -> []) other ~take:boxes ps in
          let def = if ps == m.msig.params then def else Printf.sprintf ", %s: object" (List.hd ps).pname in
          let steps = match m.msig.ret with TIter t | TGen (t, TNone, TNone) | TGen (t, TAny, TAny) -> reads t | _ -> false in
          if m.msig.ret <> TNone && not (steps || reads m.msig.ret) then cannot "its result is of type %s" (ty_name m.msig.ret);
          let ret = try hint other m.msig.ret with Cannot _ -> cannot "its result is of type %s" (ty_name m.msig.ret) in
          (prop, def, pass, lists, ret, steps)
        with
        | prop, def, pass, lists, ret, steps ->
          if Hashtbl.mem Semantic.Stdmods.abstract key then fact "a %s" n;
          List.iteri (fun i (p : param) -> match p.pdefault with
              | Some d when p.pkind <> VarArgs && p.pkind <> KwArgs ->
                let text = if none_default m.mast p.pname then "None" else shown_constant d in
                if p.pkind = KwOnly then fact "d %s =%s %s" n p.pname text else fact "d %s %d %s" n i text
              | _ -> ()) m.msig.params;
          let up = if prop then Printf.sprintf "super().%s" n else Printf.sprintf "super().%s(%s)" n pass in
          let call = Printf.sprintf "_f(%s)" pass in
          let asked = asked ~level:(is_class_level m) in
          if steps && not prop then asked ~lists n def ret ("for _x in " ^ up ^ ":") [ "            yield _x"; "    else:"; "        for _y in " ^ call ^ ":"; "            yield _y" ]   (* (a generator, of the values of either) *)
          else if List.mem n [ "__eq__"; "__ne__" ] then
            asked ~lists n def ret ("return " ^ up) [ "    _r: Any = " ^ call; "    if _r is NotImplemented:"; "        return NotImplemented"; "    return _r" ]
          else if m.msig.ret = TNone then asked ~prop ~lists n def ret up [ "        return"; "    " ^ call ]
          else begin
            asked ~prop ~lists n def ret ("return " ^ up) [ "    return " ^ call ];
            if prop && property_setter m <> None then
              put n [ Printf.sprintf "@%s.setter" n; Printf.sprintf "def %s(self, value: %s) -> None:" n ret; Printf.sprintf "    _f = _over(self, \"$set_%s\")" n; "    if _f is None:";
                      Printf.sprintf "        super()._snk_set_%s(value)" n; "        return"; "    _f(value)" ]
          end
        | exception Cannot why ->
          if Hashtbl.mem Semantic.Stdmods.abstract key then fact "a %s" n;
          fact "x %s %s" n (if String.starts_with ~prefix:"whose " why then "it is a method " ^ why else why)) all;
  (* the texts that print() and an f-string of compiled code ask for *)
  let text n first =
    if not (has n) then asked n "" "str" first [ "    return _f()" ] in
  if not exception_ then begin
    let rec generated (k : cls) = (k.dataclass && k.drepr) || (match k.base with Some b -> generated b | None -> false) in
    (* (what @dataclass wrote for the class, of an object of a class below that has none of its own) *)
    let shown on = List.filter_map (fun (f : field) -> if on f && is_name f.fname then Some f.fname else None) (if c.dataclass then dc_fields c else []) in
    if generated c && not (has "__repr__") then begin
      if not c.dataclass then fact "x __repr__ @dataclass wrote the class's"
      else asked "__repr__" "" "str" (Printf.sprintf "return f\"{type(self).__qualname__}(%s)\"" (String.concat ", " (List.map (fun n -> n ^ "={self." ^ n ^ "!r}") (shown (fun f -> f.fopts.frepr)))))
          [ "    return _f()" ]
    end else text "__repr__" "return _plain_repr(self)";
    text "__str__" "return repr(self)"
  end;
  (* (what the __init__ of a dataclass below runs is the program's own, which sets its fields) *)
  if c.dataclass then begin
    let written n = List.exists (fun (k : cls) -> List.exists (fun (m : meth) -> m.mname = n) k.methods) (c :: strict_ancestors c) in
    let no why = fact "x _snk_own_fields %s" why in
    if written "__init__" || c.dnoinit then no "its __init__ is not the one that @dataclass writes"
    else if c.frozen then no "it is a frozen dataclass"
    else if written "__post_init__" then no "it has a __post_init__"
    else if List.exists (fun (f : field) -> f.fopts.finitvar) (List.concat_map (fun (k : cls) -> k.dfields) (c :: strict_ancestors c)) then no "it has an InitVar"
  end;
  if c.dataclass && c.deq && not c.dhash && not exception_ && not (has "__eq__") then begin
    let own side = "(" ^ String.concat "" (List.filter_map (fun (f : field) -> if f.fopts.fcompare && is_name f.fname then Some (side ^ "." ^ f.fname ^ ", ") else None) (dc_fields c)) ^ ")" in
    asked "__eq__" ", other: object" "bool" (Printf.sprintf "return isinstance(other, _m.%s) and type(other) is type(self) and %s == %s" c.cname (own "self") (own "other"))
      (* (the program's own, on the other side, has no other answer) *)
      [ "    _r: Any = _f(other)"; "    return self is other if _r is NotImplemented else bool(_r)" ]
  end;
  let fields = List.concat_map (fun (k : cls) -> k.fields) (c :: strict_ancestors c) in
  List.iter (fun (k : cls) ->
      List.iter (fun n ->
          if is_name n && not (String.starts_with ~prefix:"_" n) then
            let ty = match List.find_opt (fun (x : const) -> x.kname = n) k.classvars, List.assoc_opt n k.moved with
              | Some x, _ -> Some x.kty
              | None, Some h -> (match Option.bind (Hashtbl.find_opt Semantic.Context.pctx.module_globals k.cmod) (fun g -> Hashtbl.find_opt g h) with
                  | Some (GConst x) -> Some x.kty
                  | Some (GVar v) -> Some v.vty
                  | _ -> None)
              | None, None -> None in
            if List.mem n k.finals then fact "x %s it is a Final" n
            else match ty with
              | Some t when not (Semantic.Types.dyn_reads_as t && reads t) -> fact "x %s it is of type %s" n (ty_name t)
              | _ -> fact "v %s" n)
        (List.sort_uniq compare (List.map (fun (x : const) -> x.kname) k.classvars @ List.map fst k.moved))) (c :: strict_ancestors c);
  List.iter (fun (f : field) -> if is_name f.fname && not (has_class_value c f.fname) then fact "f %s" f.fname) fields;
  let head = ("", Printf.sprintf "class %s(_m.%s):" c.cname c.cname) in
  let rest = if !body = 0 then [ ("", "    pass") ] else List.rev !lines in
  (("", "") :: ("", "") :: head :: rest, List.rev !facts)

let written m = { m with text = String.concat "\n" (List.map snd m.lines) ^ "\n"; facts = String.concat "" (List.map (fun (_, f) -> f ^ "\n") m.said) }

(* The made module of the classes [cs] of the module [python]; the [i]-th *)
let module_ i python (cs : cls list) =
  let others = ref [] in
  let other py =
    if py = python then "_m"
    else match List.assoc_opt py !others with
      | Some n -> n
      | None -> let n = Printf.sprintf "_t%d" (List.length !others) in others := !others @ [ (py, n) ]; n in
  let said = ref [] in
  let say (c : cls) fs = said := !said @ List.map (fun f -> (c.cname, f)) fs in
  let made = List.filter_map (fun (c : cls) ->
      match
        (match why_none c with Some why -> raise (Cannot why) | None -> ());
        class_ other c
      with
      | lines, fs -> say c fs; Some (c, lines)
      | exception Cannot why -> say c [ Printf.sprintf "n %s %s" c.cname why ]; None) cs in
  let head = [ "# snakehead: mode=python"; "from __future__ import annotations"; "from collections.abc import Callable, Generator, Iterable, Iterator, Mapping, Sequence"; "from typing import TYPE_CHECKING, Any";
               "from _snakehead_derive import over as _over, over_value as _over_value, plain_repr as _plain_repr"; Printf.sprintf "import %s as _m" python ]
             @ (if !others = [] then [] else "if TYPE_CHECKING:" :: List.map (fun (py, n) -> Printf.sprintf "    import %s as %s" py n) !others)
             (* (so that the function is there for Check_names.asked_constant) *)
             @ [ ""; "_none = [0]"; ""; ""; "def asked(o):"; "    return _over_value(o, \"\", None)" ] in
  let lines = List.map (fun l -> (("", ""), l)) head @ List.concat_map (fun ((c : cls), ls) -> List.map (fun (who, l) -> ((c.cname, who), l)) ls) made in
  written { python; name = module_name i; path = Printf.sprintf "<adapters %s>.py" python; text = ""; facts = ""; classes = List.map (fun ((c : cls), _) -> c.cname) made; lines; said = !said }

(* The classes of the modules [ms], by the Python name of the module that defines each: [(python, c)] *)
let modules (cs : (string * cls) list) =
  let names = List.sort_uniq compare (List.map fst cs) in
  List.mapi (fun i py -> module_ i py (List.sort_uniq (fun (a : cls) (b : cls) -> compare a.cname b.cname) (List.filter_map (fun (p, c) -> if p = py then Some c else None) cs))) names

let quoted s = String.concat "" (List.map (function '"' -> "\\\"" | '\\' -> "\\\\" | '\n' -> "\\n" | c -> String.make 1 c) (List.of_seq (String.to_seq s)))

(* What the module that the program's first one imports says of them (importlib._derivable) *)
let given (ms : made list) =
  let b = Buffer.create 1024 in
  let line fmt = Printf.ksprintf (fun s -> Buffer.add_string b s; Buffer.add_char b '\n') fmt in
  List.iteri (fun i m ->
      line ""; line "";
      line "def _sub%d(n):" i;
      if m.classes <> [] then (line "    import %s as _s" m.name; line "    if n == \"\":"; line "        return _s.asked");
      List.iter (fun c -> line "    if n == %S:" c; line "        return _s.%s" c) m.classes;
      line "    return None";
      line ""; line "";
      line "_derivable(%S, \"%s\", _sub%d)" m.python (quoted m.facts) i) ms;
  Buffer.contents b

(* [ms] without the member, or the class, that an error at [line] of the file [path] is of; None: it is of none *)
let without (ms : made list) path line why =
  let at m = if m.path = path || Filename.basename path = m.name ^ ".py" then List.nth_opt (List.map fst m.lines) (line - 1) else None in
  match List.find_map (fun m -> Option.map (fun who -> (m, who)) (at m)) ms with
  | None | Some (_, ("", _)) -> None
  | Some (m, (c, member)) ->
    let why = flat why in
    (* (for who works on the compiler: what it refuses of its own text) *)
    if Sys.getenv_opt "SNAKEHEAD_SHOW_ADAPTERS" <> None then Printf.eprintf "%s:%d: %s.%s: %s\n%!" path line c member why;
    let mine f = f = "m " ^ member || f = "p " ^ member in
    let lines, said =
      if member = "" || member = "__init__" then
        (List.filter (fun ((k, _), _) -> k <> c) m.lines, List.filter (fun (k, _) -> k <> c) m.said @ [ (c, Printf.sprintf "n %s the compiler has no class below it: %s" c why) ])
      else
        (* (a class whose last member went has a body still) *)
        let kept = List.filter (fun (who, _) -> who <> (c, member)) m.lines in
        let kept = if List.exists (fun ((k, x), _) -> k = c && x <> "") kept then kept
          else List.concat_map (fun ((who, l) as line) -> if who = (c, "") && String.starts_with ~prefix:"class " l then [ line; (who, "    pass") ] else [ line ]) kept in
        (kept, List.map (fun (k, f) -> if k = c && mine f then (k, Printf.sprintf "x %s the compiler has no method below it: %s" member why) else (k, f)) m.said) in
    let classes = List.filter (fun k -> List.exists (fun ((x, _), _) -> x = k) lines) m.classes in
    Some (List.map (fun o -> if o == m then written { m with lines; said; classes } else o) ms)
