(* The lowering (specification 4.2, 7.5): HIR to the C++-shaped tree.

   - Python's int is snakehead::Int; range()-proven counters and folded constants
     are std::int64_t, wrapped in snakehead::Int(...) where arithmetic on them must
     be checked.
   - Evaluation order: C++ leaves the order of operands and arguments open, so
     operands with side effects become named temporaries in Python's order;
     calls that can raise become temporaries followed by a check.
   - try/except/else/finally is snakehead::try_, with is snakehead::with_; leaving them
     by return, break or continue sets a flag acted on after the guard.
   - Generators are switch-based state machines; frozen value dataclasses are
     value structs. *)

open Hir
module C = Cppgen.Cpp
module An = Analysis

let error = Syntax.Diag.error

(* -- standard headers the module needs -------------------------------------------- *)

let includes : (string, unit) Hashtbl.t = Hashtbl.create 8
let need h = Hashtbl.replace includes h ()

(* whether the module calls fixed_overflow_ (i32(x) and the like) *)
let fixed_helper = ref false

(* whether the module calls union_text_ and union_repr_ (printing a union) *)
let union_helper = ref false

let union_text name c = union_helper := true; C.Call (C.Id name, [ c ])

(* A closure's C++ struct: its name and line make it unique in the module. *)
let closure_struct (f : func) = Printf.sprintf "%s_closure_%d_%d" (Semantic.Names.cpp f.name) f.floc_.line f.floc_.col

(* `<T, U>` after the name of a template made inside a generic function (its parameters) *)
let template_args (tps : Syntax.Ast.type_param list) =
  match tps with
  | [] -> ""
  | _ -> "<" ^ String.concat ", " (List.map (fun (t : Syntax.Ast.type_param) -> Semantic.Names.cpp t.tname) tps) ^ ">"

let union_index ts t = let rec f i = function [] -> assert false | m :: r -> if equal_ty m t then i else f (i + 1) r in f 0 ts

(* -- names of other modules ----------------------------------------------------- *)

(* The program's other modules this module's C++ names: it imports them. *)
let used_modules : (string, unit) Hashtbl.t = Hashtbl.create 8

(* A name defined by module [md] as this module (Hir.cur_mod) writes it: another module's
   fully qualified (::geometry::vec::Vec), since a local or a namespace of this module may
   have the same name. Only exported names can be named from another module. *)
let qualify md name =
  if md = "" || md = !cur_mod then name
  else begin
    let base = match String.index_opt name '<' with Some k -> String.sub name 0 k | None -> name in
    (match Hashtbl.find_opt mod_private md with
     | Some ps when List.exists (fun p -> Semantic.Names.cpp p = base) ps ->
       error Syntax.Ast.no_loc
         "module %s uses %s of module %s, which is private there (it starts with _ or is not in __all__) and so not exported from its C++ module"
         !cur_mod base md
     | _ -> ());
    Hashtbl.replace used_modules md ();
    "::" ^ namespace_of md ^ "::" ^ name
  end

(* A class's name as an identifier: its definition's, without type arguments *)
let cls_name (c : cls) = qualify c.cmod (Semantic.Names.cpp c.cname)
let enum_cpp (en : enum_) = qualify en.emod (Semantic.Names.cpp en.ename)
let func_cpp (f : func) = qualify f.fmod (Semantic.Names.cpp f.name)

(* -- C++ types -------------------------------------------------------------------- *)

(* A class as a C++ type: a generic class with its own parameters (Box<T>), an instance with
   its type arguments (Box<snakehead::Int>). *)
let rec cls_cpp (c : cls) =
  match c.origin with
  | Some g -> cls_name g ^ "<" ^ String.concat ", " (List.map (fun t -> cty t) c.targs) ^ ">"
  | None -> cls_name c ^ template_args c.tparams

and cty ?(q = "") (t : ty) =
  match t with
  | TInt -> "snakehead::Int"
  | TFloat -> "double"
  | TBool -> "bool"
  | TStr -> "snakehead::str"
  | TNone -> "void"
  | TList t -> "snakehead::list<" ^ cty ~q t ^ ">"
  | TTuple [ a; b ] -> need "utility"; "std::pair<" ^ cty ~q a ^ ", " ^ cty ~q b ^ ">"
  | TTuple ts -> need "tuple"; "std::tuple<" ^ String.concat ", " (List.map (cty ~q) ts) ^ ">"
  | TClass { chost = Some q; _ } -> q ^ "*"
  | TClass c when c.cbuiltin -> "snakehead::" ^ c.cname ^ "*"
  | TClass c -> q ^ cls_cpp c ^ if c.value then "" else "*"
  | TOptional t -> cty ~q t
  | TIter t -> "snakehead::Iterator<" ^ targ ~q t ^ ">*"
  | TGen (y, s, r) -> "snakehead::Generator<" ^ targ ~q y ^ ", " ^ targ ~q s ^ ", " ^ targ ~q r ^ ">*"
  | TCoro t -> "snakehead::Coroutine<" ^ targ ~q t ^ ">*"
  | TDict (k, v) -> "snakehead::dict<" ^ cty ~q k ^ ", " ^ cty ~q v ^ ">"
  | TSet t -> "snakehead::set<" ^ cty ~q t ^ ">"
  | TExcType | TTraceback -> "void*"
  | TEnum en -> q ^ enum_cpp en
  | TFixed k -> fixed_cty k
  | TVar n -> Semantic.Names.cpp n
  | TFunc (ps, r) ->
    "snakehead::fn<" ^ (if r = TNone then "void" else cty ~q r) ^ "(" ^ String.concat ", " (List.map (cty ~q) ps) ^ ")>"
  | TUnion ts ->
    need "variant";
    "std::variant<" ^ String.concat ", " (List.map (function TNone -> "std::monostate" | t -> cty ~q t) ts) ^ ">"

(* A type as a template argument: None is snakehead::NoneType there. *)
and targ ?(q = "") (t : ty) = if t = TNone then "snakehead::NoneType" else cty ~q t

and fixed_cty k =
  match k with
  | F32 -> "float"
  | F64 -> "double"
  | I8 -> need "cstdint"; "std::int8_t"
  | I16 -> need "cstdint"; "std::int16_t"
  | I32 -> need "cstdint"; "std::int32_t"
  | I64 -> need "cstdint"; "std::int64_t"
  | U8 -> need "cstdint"; "std::uint8_t"
  | U16 -> need "cstdint"; "std::uint16_t"
  | U32 -> need "cstdint"; "std::uint32_t"
  | U64 -> need "cstdint"; "std::uint64_t"

let param_ty ?(q = "") (t : ty) =
  match t with TClass c when c.value -> "const " ^ q ^ cls_cpp c ^ "&" | _ -> cty ~q t

let field_ty (t : ty) =
  match t with
  | TClass ({ chost = Some q; _ }) | TOptional (TClass ({ chost = Some q; _ })) -> "snakehead::member<" ^ q ^ ">"
  | TClass c | TOptional (TClass c) when (not c.value) && not c.cbuiltin -> "snakehead::member<" ^ cls_cpp c ^ ">"
  | _ -> cty t

let var_ty (v : var) =
  if v.raw then (need "cstdint"; "std::int64_t")
  else if v.boxed then "snakehead::Cell<" ^ cty v.vty ^ ">*"   (* shared with a closure *)
  else cty v.vty

let error_value (t : ty) : C.expr option =
  match t with
  | TNone -> None
  | TInt -> Some (C.Id "0")
  | TFloat -> Some (C.Id "0.0")
  | TBool -> Some (C.Id "false")
  | TClass c when not c.value -> Some (C.Id "nullptr")
  | TOptional _ -> Some (C.Id "nullptr")
  | _ -> Some (C.Braced (None, []))

(* -- literals --------------------------------------------------------------------- *)

let c_string s =
  let b = Buffer.create (String.length s + 2) in
  Buffer.add_char b '"';
  String.iter (fun c ->
      match c with
      | '"' -> Buffer.add_string b "\\\""
      | '\\' -> Buffer.add_string b "\\\\"
      | '\n' -> Buffer.add_string b "\\n"
      | '\t' -> Buffer.add_string b "\\t"
      | '\r' -> Buffer.add_string b "\\r"
      | c when Char.code c < 0x20 || Char.code c = 0x7F -> Buffer.add_string b (Printf.sprintf "\\%03o" (Char.code c))
      | c -> Buffer.add_char b c) s;
  Buffer.add_char b '"';
  Buffer.contents b

(* A literal with a NUL inside, which a C string literal would end at: UTF-8 with its length. *)
let text_with_nul s =
  need "string_view";
  C.Call (C.Id "std::string_view", [ C.Id (c_string s); C.Id (string_of_int (String.length s)) ])

let int_literal n =
  if Int64.compare n 2147483647L <= 0 && Int64.compare n (-2147483647L) >= 0 then Int64.to_string n
  else (need "cstdint"; "std::int64_t{" ^ Int64.to_string n ^ "}")

let float_literal f text =
  let text = String.concat "" (String.split_on_char '_' text) in
  if text <> "" then text
  else
    let rec find p = let s = Printf.sprintf "%.*g" p f in if p >= 17 || float_of_string s = f then s else find (p + 1) in
    let s = find 1 in
    if String.contains s '.' || String.contains s 'e' || String.contains s 'n' || String.contains s 'i' then s else s ^ ".0"

(* -- Python source for comments --------------------------------------------------- *)

type source = { lines : string array }

let source_of (m : module_) = { lines = Array.of_list (String.split_on_char '\n' m.source) }

let src_line src n =
  if n >= 1 && n <= Array.length src.lines then
    let l = src.lines.(n - 1) in
    if String.length l > 0 && l.[String.length l - 1] = '\r' then String.sub l 0 (String.length l - 1) else l
  else ""

(* The statement's source as comment lines: `L12: first line`, continuation
   lines kept in place under it. *)
let stmt_comment src (loc : Syntax.Ast.loc) =
  let prefix = Printf.sprintf "L%d: " loc.line in
  List.init (loc.end_line - loc.line + 1) (fun k ->
      let n = loc.line + k in
      let l = src_line src n in
      if k = 0 then prefix ^ String.sub l (min loc.col (String.length l)) (String.length l - min loc.col (String.length l))
      else
        let drop = min loc.col (String.length l - String.length (String.trim l |> fun t -> t) |> max 0) in
        let rest = if String.length l > drop then String.sub l drop (String.length l - drop) else "" in
        String.make (String.length prefix) ' ' ^ rest)
  |> List.map (fun l -> let n = String.length l in let k = ref n in while !k > 0 && l.[!k - 1] = ' ' do decr k done; String.sub l 0 !k)

(* A definition's header (decorators, `def ...:` up to its colon) as comment lines. *)
let header_comment src ~(decorators : Syntax.Ast.loc list) (loc : Syntax.Ast.loc) =
  let deco = List.map (fun (d : Syntax.Ast.loc) -> Printf.sprintf "L%d: %s" d.line (String.trim (src_line src d.line))) decorators in
  (* scan from the definition for the colon at depth 0 *)
  let buf = Buffer.create 80 in
  let depth = ref 0 and fin = ref false and line = ref loc.line and col = ref loc.col in
  let quote = ref None in
  while not !fin && !line <= Array.length src.lines do
    let l = src_line src !line in
    while not !fin && !col < String.length l do
      let c = l.[!col] in
      (match !quote with
       | Some q -> if c = q then quote := None; Buffer.add_char buf c
       | None -> (
         match c with
         | '\'' | '"' -> quote := Some c; Buffer.add_char buf c
         | '(' | '[' | '{' -> incr depth; Buffer.add_char buf c
         (* a function the compiler wrote for an argument (key=len): the argument's text *)
         | ')' | ']' | '}' when !depth = 0 -> fin := true
         | ',' when !depth = 0 && not (String.starts_with ~prefix:"lambda" (Buffer.contents buf)) -> fin := true
         | ')' | ']' | '}' -> decr depth; Buffer.add_char buf c
         | ':' when !depth = 0 -> Buffer.add_char buf c; fin := true
         | '#' -> col := String.length l
         | _ -> Buffer.add_char buf c));
      incr col
    done;
    if not !fin then (Buffer.add_char buf ' '; incr line; col := 0)
  done;
  let text = Buffer.contents buf in
  (* collapse runs of spaces (from line breaks), but not after an opening bracket *)
  let out = Buffer.create (String.length text) in
  let prev = ref ' ' in
  String.iter (fun c ->
      if c = ' ' && (!prev = ' ' || !prev = '(' || !prev = '[') then ()
      else begin
        if (c = ')' || c = ']') && !prev = ' ' then Buffer.truncate out (Buffer.length out - 1);
        Buffer.add_char out c
      end;
      prev := c) text;
  deco @ [ Printf.sprintf "L%d: %s" loc.line (String.trim (Buffer.contents out)) ]

let doc_comment = function
  | None -> []
  | Some d ->
    let ls = String.split_on_char '\n' d in
    let ls = List.map (fun l -> let t = String.trim l in t) ls in
    let rec trim_end = function "" :: rest -> trim_end rest | l -> l in
    List.rev (trim_end (List.rev (trim_end ls)))

(* A value that can refer to a heap object: storing it into the heap needs the write barrier. *)
let rec holds_references = function
  | TInt | TFloat | TBool | TNone | TEnum _ | TFixed _ | TExcType | TTraceback -> false
  | TClass c when c.value -> List.exists (fun (f : field) -> holds_references f.fty) c.fields
  | TTuple ts | TUnion ts -> List.exists holds_references ts
  | _ -> true

(* -- contexts --------------------------------------------------------------------- *)

type loop = { mutable break_flag : string option; mutable cont_flag : string option }

(* What the machines of one generator share. A region (a try, a with, or a for loop
   over a generator that closes, whose body has a yield) has its body in a machine of
   its own, the member function body_k; [members] collects those and their fields,
   each with its region's number (they are emitted in that order) and whether its body
   is a machine (whose locals must become fields). *)
type gen_shared = {
  mutable regions : int;
  mutable members : (int * Cppgen.Cpp.member * bool) list;
  closes : bool;  (** closing it can run code (a finally, __exit__): loops over it close it *)
  sends : bool;  (** its send type is not None: each yield takes what send() passed *)
  elt_ty : string;  (** the C++ type of the yielded values *)
}

(* A generator's state machine: [state_var] picks where to resume; leaving it
   (finished, or an exception) sets it to [exit_value]. [top]: next() itself, not a
   region's body. *)
type gen = {
  mutable next_state : int;
  state_var : string;
  exit_value : string;
  top : bool;
  shared : gen_shared;
}

type fctx = {
  m : module_;
  src : source;
  ret : ty;
  self_cls : cls option;
  names : (string, unit) Hashtbl.t;  (** C++ names in use *)
  shadow : (string, unit) Hashtbl.t;  (** member names a local or parameter hides *)
  temps : (string, unit) Hashtbl.t;
  place : An.placement;
  gen : gen option;
  is_exit : bool;  (** __exit__: returns bool *)
  mutable need_result : bool;
  mutable need_returning : bool;
  result_name : string;
  returning_name : string;
  mutable tail_guard : int option;
  self_via : string option;  (** in a closure in a method: the field holding the captured self *)
  frames : (int * int, string) Hashtbl.t;  (** an object in the frame: its site -> its storage *)
  frame_decls : Cppgen.Cpp.stmt list ref;  (** the storage, declared first in the body *)
}

type sctx = {
  in_lambda : bool;
  loop : loop option;
  crossed : bool;  (** a lambda boundary lies between here and the innermost loop *)
  guard_depth : int;  (** guards entered since the function's tail guard *)
  in_tail : bool;  (** inside the tail guard *)
}

let fresh fx base =
  let base = if base = "" then "tmp" else base in
  let rec go k =
    let n = Printf.sprintf "%s_%d" base k in
    if Hashtbl.mem fx.names n then go (k + 1) else n
  in
  let n = go 1 in
  Hashtbl.replace fx.names n ();
  n

let fresh_plain fx base =
  if Hashtbl.mem fx.names base then fresh fx base else (Hashtbl.replace fx.names base (); base)

let raised = C.Call (C.Id "snakehead::raised", [])

(* What to do after a call that raised, in this context. *)
let exit_stmt fx sx : C.stmt list =
  if sx.in_lambda then [ C.s (C.Return None) ]
  else
    match fx.gen with
    | Some g -> [ C.s (C.ExprS (C.Bin ("=", C.Id g.state_var, C.Id g.exit_value))); C.s (C.Return (Some (C.Id "false"))) ]
    | None ->
      if fx.is_exit then [ C.s (C.Return (Some (C.Id "false"))) ]
      else [ C.s (C.Return (error_value fx.ret)) ]

(* A generator finishing: next() says there is nothing more. *)
let gen_finish src = [ C.s ?src (C.ExprS (C.Bin ("=", C.Id "state", C.Id "-1"))); C.s ?src (C.Return (Some (C.Id "false"))) ]

(* if (c) stmts: one statement without braces *)
let when_ c (stmts : C.stmt list) : C.stmt =
  match stmts with
  | [ one ] -> C.s (C.Check (c, one))
  | many -> C.s (C.If (c, many, []))

let check_stmt fx sx : C.stmt = when_ raised (exit_stmt fx sx)

(* -- integers --------------------------------------------------------------------- *)

(* Literal-only and constant int arithmetic (the lowering folds the first and
   prints the second with std::int64_t). *)
let rec mentions_const (x : expr) =
  match x.e with
  | Const _ -> true
  | Neg a -> mentions_const a
  | Arith (_, a, b) -> mentions_const a || mentions_const b
  | _ -> false

(* Literal arithmetic whose every intermediate value fits in C++'s int, so it can
   be printed as written. *)
let rec fits_int (x : expr) =
  let small v = Int64.compare v 2147483647L <= 0 && Int64.compare v (-2147483647L) >= 0 in
  match (x.e, Semantic.Check.const_value x) with
  | Int n, _ -> small n
  | Neg a, Some v -> small v && fits_int a
  | Arith (_, a, b), Some v -> small v && fits_int a && fits_int b
  | _ -> false

let binop_text = function
  | Syntax.Ast.Add -> "+" | Sub -> "-" | Mult -> "*" | Div -> "/" | Mod -> "%" | BitOr -> "|" | BitAnd -> "&" | BitXor -> "^"
  | _ -> "?"

let cmp_text = function
  | Syntax.Ast.Eq -> "==" | NotEq -> "!=" | Lt -> "<" | LtE -> "<=" | Gt -> ">" | GtE -> ">=" | _ -> "?"

(* -- expressions ------------------------------------------------------------------ *)

let member_name fx (n : string) = if Hashtbl.mem fx.shadow n then C.Arrow (C.Id "this", n) else C.Id n

let self_expr fx =
  match (fx.self_via, fx.self_cls) with
  | Some n, _ -> C.Id n
  | None, Some c when c.value -> C.Un ("*", C.Id "this")
  | None, _ -> C.Id "this"

(* a member of self: the member itself, or through a closure's captured self *)
let self_member fx n =
  match (fx.self_via, fx.self_cls) with
  | Some v, Some c when c.value -> C.Dot (C.Id v, n)
  | Some v, _ -> C.Arrow (C.Id v, n)
  | None, _ -> if Hashtbl.mem fx.shadow n then C.Arrow (C.Id "this", n) else C.Id n

let field_cpp fx (obj : C.expr) (objh : expr) (f : field) =
  let n = Semantic.Names.cpp f.fname in
  match objh.e with
  | Self -> self_member fx n
  | _ -> (match objh.ty with TClass c when c.value -> C.Dot (obj, n) | _ -> C.Arrow (obj, n))

(* The C++ type an int expression was printed with: it decides where
   snakehead::Int(...), .value() or static_cast<double> is needed, and the type of a
   temporary that holds it. Each lowering returns the kind of what it emitted. *)
type ik =
  | KLit  (** a literal of C++ int (or literal arithmetic that fits it) *)
  | KRaw  (** std::int64_t: a range() counter, a constant, a host function's result *)
  | KInt  (** snakehead::Int *)
  | KNone  (** not an int *)

let int_k (e : expr) = if e.ty = TInt then KInt else KNone

let small_int v = Int64.compare v 2147483647L <= 0 && Int64.compare v (-2147483647L) >= 0

(* The C++ type of a temporary holding an expression of this kind. *)
let temp_ty (e : expr) k = match k with KRaw | KLit when e.ty = TInt -> need "cstdint"; "std::int64_t" | _ -> cty e.ty

(* The statements' lowering, for a comprehension inside an expression (set below). *)
let lblock_ref : (fctx -> sctx -> stmt list -> C.stmt list) ref = ref (fun _ _ _ -> [])

let rec lexpr_k fx sx ?(text = false) (e : expr) : C.stmt list * C.expr * ik =
  match e.e with
  | Comp (b, v) ->
    (* its loops come first, in Python's order with the operands around it (seq_k); its
       variables are declared in them *)
    (!lblock_ref fx sx b, C.Id v.cname_, KNone)
  | Int n -> ([], C.Id (int_literal n), if small_int n then KLit else KRaw)
  | EnumMember (en, i) ->
    ([], C.Id (enum_cpp en ^ "::" ^ Semantic.Names.cpp (fst (List.nth en.members i))), KNone)
  | Float (f, t) -> ([], C.Id (float_literal f t), KNone)
  | Bool b -> ([], C.Id (if b then "true" else "false"), KNone)
  | Str s when String.contains s '\000' ->
    (* a C string literal would end at the NUL: give the length *)
    ([], C.Call (C.Id "snakehead::str", [ text_with_nul s ]), KNone)
  | Str s -> ignore text; ([], C.Id (c_string s), KNone)
  | None_ -> ([], C.Id "nullptr", KNone)
  | Local v when v.boxed -> ([], C.Arrow (C.Id v.cname_, "value"), int_k e)   (* in its cell *)
  | Local v -> ([], C.Id v.cname_, if v.raw then KRaw else int_k e)
  | Const k -> (
    match k.kname with
    | "math.pi" -> ([], C.Id "snakehead::math::pi", KNone)
    | "sys.argv" -> ([], C.Id "snakehead::sys::argv", KNone)
    | n -> ([], C.Id (qualify k.kmod (Semantic.Names.cpp n)), if e.ty = TInt then KRaw else KNone))   (* constexpr std::int64_t *)
  | Self -> ([], self_expr fx, KNone)
  | Field (obj, _, f) ->
    let pre, o = lexpr fx sx obj in
    (pre, field_cpp fx o obj f, int_k e)
  | Call (Builtin ((EnumOf en | EnumNamed en) as b), [ x ], _) ->
    (* Color(value), Color[name]: the fault is raised here, so that it is reported at this line *)
    let by_name = (match b with EnumNamed _ -> true | _ -> false) in
    let px, cx = lexpr fx sx x in
    let n = enum_cpp en in
    let pv, cv = match cx with
      | C.Id _ -> ([], cx)
      | _ ->
        let v = fresh fx "value" in
        Hashtbl.replace fx.temps v ();
        ([ C.s (C.Decl (cty x.ty, v, C.Eq cx)) ], C.Id v) in
    let at = fresh fx "member" in
    Hashtbl.replace fx.temps at ();
    (* enum_missing_ is not inlined, so the fault's return address lies on this line; the
       line number argument keeps the C++ compiler from merging the fault calls of two lines *)
    let fault = [ C.s (C.ExprS (C.Call (C.Id "snakehead::fault",
                                        [ C.Id (if by_name then "snakehead::FaultKind::KeyError" else "snakehead::FaultKind::ValueError");
                                          C.Call (C.Id (if by_name then "enum_missing_name_" else "enum_missing_"),
                                                  [ C.Id (n ^ "{}"); cv; C.Id (string_of_int e.loc.line) ]) ]))) ] in
    (* a Flag's helpers give the value itself (-1 for none), others the member's position *)
    let at_ty = if is_flag en then (need "cstdint"; "std::int64_t") else "int" in
    (px @ pv @ [ C.s (C.Decl (at_ty, at, C.Eq (C.Call (C.Id (if by_name then "enum_name_index_" else "enum_index_"), [ C.Id (n ^ "{}"); cv ]))));
                 C.s (C.If (C.Bin ("<", C.Id at, C.Id "0"), fault, [])) ],
     C.Call (C.Id ("static_cast<" ^ n ^ ">"), [ C.Id at ]), KNone)
  | Call (Builtin (StoreFixed k), [ x ], _) -> lstore_fixed fx sx k x
  | Call (Builtin (WrapFixed k), [ x ], _) ->
    let px, cx = lint64 fx sx x in
    let unsigned = match k with I8 -> "std::uint8_t" | I16 -> "std::uint16_t" | I32 -> "std::uint32_t" | _ -> "" in
    (* modulo 2**N; the conversion to a signed type keeps the bits (C++20) *)
    let c = match k with
      | I64 -> cx
      | U8 | U16 | U32 | U64 -> C.Call (C.Id ("static_cast<" ^ fixed_cty k ^ ">"), [ cx ])
      | _ -> C.Call (C.Id ("static_cast<" ^ fixed_cty k ^ ">"), [ C.Call (C.Id ("static_cast<" ^ unsigned ^ ">"), [ cx ]) ]) in
    (px, c, KNone)
  | FuncRef f -> ([], C.Id (func_cpp f), KNone)
  | GenericRef (f, tys) -> ([], C.Id (func_cpp f ^ "<" ^ String.concat ", " (List.map cty tys) ^ ">"), KNone)
  | BoundMethod (x, m) ->
    (* the object read now, the method called through its pointer (virtual, as in Python) *)
    let pre, c = lexpr fx sx x in
    (pre, C.Call (C.Id "snakehead::bind_method", [ c; C.Id ("&" ^ cls_cpp m.mcls ^ "::" ^ method_cpp_name m) ]), KNone)
  | Closure f ->
    (* its struct with the captured values, read now (self first, in a method) *)
    let self_ = if f.captures_self <> None then [ self_expr fx ] else [] in
    ([], C.Braced (Some (closure_struct f ^ template_args f.fast.type_params), self_ @ List.map (fun (v : var) -> C.Id v.cname_) f.captures), KNone)
  | CallValue (c, _) when Semantic.Effects.value_raises c.ty <> [] ->
    (* it may raise: its value in a temporary, then the check *)
    if e.ty = TNone then error e.loc "a call that can raise and returns nothing must be a statement";
    let pre, call, k = lcall_value fx sx e in
    let t = fresh fx "result" in
    Hashtbl.replace fx.temps t ();
    (pre @ [ C.s (C.Decl (temp_ty e k, t, C.Eq call)); check_stmt fx sx ], C.Id t, k)
  | CallValue _ -> lcall_value fx sx e
  | ToUnion (-2, x) ->
    (* a union narrowed to some of its members, as the union of those *)
    let pre, c = lexpr fx sx x in
    (pre, C.Call (C.Id ("snakehead::union_cast<" ^ cty e.ty ^ ">"), [ c ]), KNone)
  | ToUnion (_, ({ ty = TUnion _; _ } as x)) ->
    (* from a union of some of the members: the member it holds (C++ types of members differ) *)
    let pre, c = lexpr fx sx x in
    let t = cty e.ty in
    need "type_traits";
    (pre, C.Call (C.Id "std::visit", [ C.Id (Printf.sprintf "[](const auto& x) { return %s{std::in_place_type<std::decay_t<decltype(x)>>, x}; }" t); c ]), KNone)
  | ToUnion (k, x) ->
    let pre, c = lexpr fx sx x in
    let tag = C.Id (Printf.sprintf "std::in_place_index<%d>" k) in
    (pre, C.Braced (Some (cty e.ty), (if x.ty = TNone then [ tag ] else [ tag; c ])), KNone)
  | NotNone x ->
    let pre, c = lexpr fx sx x in
    (pre, C.Call (C.Id "snakehead::not_none", [ c ]), KNone)
  | UnionGet (({ e = Field _; _ } as x), k) ->
    (* a field: read again, it may hold another member by now *)
    let pre, c = lexpr fx sx x in
    (pre, C.Call (C.Id (Printf.sprintf "snakehead::narrowed_member<%d>" k), [ c ]), int_k e)
  | UnionGet (x, k) ->
    (* narrowed by a test of this member: it is there *)
    let pre, c = lexpr fx sx x in
    (pre, C.Un ("*", C.Call (C.Id (Printf.sprintf "std::get_if<%d>" k), [ C.Un ("&", c) ])), int_k e)
  | IsInstance (x, k) ->
    let pre, c = lexpr fx sx x in
    (pre, C.Bin ("==", C.Call (C.Dot (c, "index"), []), C.Id (string_of_int k)), KNone)
  | Widen x -> (
    let pre, c = lexpr fx sx x in
    match x.ty with
    | TFixed (I64) -> (pre, c, KRaw)
    | TFixed F64 -> (pre, c, KNone)
    | TFixed F32 -> (pre, C.Call (C.Id "static_cast<double>", [ c ]), KNone)
    | TFixed U64 -> (pre, C.Call (C.Id "snakehead::widen_u64", [ c ]), KRaw)   (* above 2**63 - 1: OverflowError *)
    | _ -> need "cstdint"; (pre, C.Call (C.Id "static_cast<std::int64_t>", [ c ]), KRaw))
  | Call (callee, args, order) -> lcall_k fx sx ~top:false e callee args order
  | Arith (op, a, b) -> (
    let pre, xs = seq_k fx sx [ (a, "", false); (b, "", false) ] in
    let (ca, ka), (cb, kb) = match xs with [ x; y ] -> (x, y) | _ -> assert false in
    if e.ty = TInt then begin
      match Semantic.Check.const_value e with
      | Some v when ((not (mentions_const e)) && not (fits_int e)) || op = FloorDiv || op = Mod ->
        (* folded at compile time (and proven not to overflow 64 bits): the value itself *)
        ([], C.Id (int_literal v), if small_int v then KLit else KRaw)
      | Some _ when not (mentions_const e) -> (pre, C.Bin (binop_text op, ca, cb), KLit)   (* 3 * 4: fits C++'s int *)
      | Some _ -> (pre, C.Bin (binop_text op, ca, cb), KRaw)   (* on constants: std::int64_t, proven *)
      | None -> (
        let as_int c k = if k = KInt then c else C.Call (C.Id "snakehead::Int", [ c ]) in
        match op with
        | Syntax.Ast.FloorDiv ->
          (* Int operands: raw ones would pick the double overload *)
          (pre, C.Call (C.Id "snakehead::floordiv", [ as_int ca ka; as_int cb kb ]), KInt)
        | Syntax.Ast.Pow when Semantic.Check.const_value b <> None ->
          (pre, C.Call (C.Id "snakehead::ipow", [ as_int ca ka; cb ]), KInt)   (* a constant exponent *)
        | Syntax.Ast.Pow -> (pre, C.Call (C.Id "snakehead::ipow", [ as_int ca ka; as_int cb kb ]), KInt)
        | Syntax.Ast.LShift -> (pre, C.Call (C.Id "snakehead::lshift", [ as_int ca ka; as_int cb kb ]), KInt)
        | Syntax.Ast.RShift -> (pre, C.Call (C.Id "snakehead::rshift", [ as_int ca ka; as_int cb kb ]), KInt)
        | _ ->
          (* checked arithmetic needs a snakehead::Int operand *)
          if ka = KInt || kb = KInt then (pre, C.Bin (binop_text op, ca, cb), KInt)
          else (pre, C.Bin (binop_text op, C.Call (C.Id "snakehead::Int", [ ca ]), cb), KInt))
    end
    else if op = Div && a.ty = TInt then
      (* int / int: the exact quotient rounded, as CPython does; zero faults *)
      (pre, C.Call (C.Id "snakehead::truediv", [ ca; cb ]), KNone)
    else if op = Div && not (Semantic.Effects.nonzero b) then
      (* a float division whose divisor may be zero: checked (ZeroDivisionError) *)
      (pre, C.Call (C.Id "snakehead::div", [ ca; cb ]), KNone)
    else if e.ty = TFloat && (op = Mod || op = FloorDiv || op = Pow) then
      (* CPython's float %, // and **: snakehead::mod, floordiv and fpow *)
      (pre, C.Call (C.Id (match op with Mod -> "snakehead::mod" | FloorDiv -> "snakehead::floordiv" | _ -> "snakehead::fpow"), [ ca; cb ]), KNone)
    else if a.ty = TStr || b.ty = TStr then begin
      (* "a" + "b": at least one side a snakehead::str *)
      let both = (match (a.e, b.e) with (Str _ | Int _), (Str _ | Int _) -> true | _ -> false) in
      (pre, C.Bin (binop_text op, (if both then as_str_object a ca else ca), (if both then as_str_object b cb else cb)), KNone)
    end
    else (pre, C.Bin (binop_text op, ca, cb), KNone))
  | Neg a ->
    let pre, x, k = lexpr_k fx sx a in
    (pre, C.Un ("-", x), k)
  | Not { e = Truth x; _ } when (match x.ty with TList _ | TStr | TDict _ | TSet _ -> true | _ -> false) ->
    let pre, c = lexpr fx sx x in
    (pre, C.Bin ("==", C.Call (C.Id "snakehead::len", [ c ]), C.Id "0"), KNone)
  | Not a ->
    let pre, x = lexpr fx sx a in
    (pre, C.Un ("!", x), KNone)
  | Compare (op, ({ ty = TClass c; _ } as a), b) when c.dataclass || find_method c "__eq__" <> None ->
    (* the __eq__ @dataclass makes: eq_, field by field *)
    let pre, xs = seq fx sx [ (a, "", false); (b, "", false) ] in
    let ca, cb = match xs with [ x; y ] -> (x, y) | _ -> assert false in
    let eq = C.Call ((if c.value then C.Dot (ca, "eq_") else C.Arrow (ca, "eq_")), [ cb ]) in
    (pre, (if op = NotEq then C.Un ("!", eq) else eq), KNone)
  | Compare (op, a, b) ->
    let pre, xs = seq_k fx sx [ (a, "", false); (b, "", false) ] in
    let (ca, ka), (cb, kb) = match xs with [ x; y ] -> (x, y) | _ -> assert false in
    let ca, cb = match (a.e, b.e) with Str _, Str _ -> (as_str_object a ca, cb) | _ -> (ca, cb) in
    (pre, C.Bin (cmp_text op, exact_cmp a ka b ca, exact_cmp b kb a cb), KNone)
  | Chain (xs, ops) ->
    (* a < b < c: b is evaluated once, c only if a < b *)
    let h = List.hd xs in
    let first_pre, first, first_k = lexpr_k fx sx h in
    (* the first operand is evaluated before a middle one that becomes a temporary *)
    let middles = match List.rev (List.tl xs) with _ :: m -> m | [] -> [] in
    let first_pre, first =
      if (not (An.stable h)) && List.exists (fun x -> not (An.stable x)) middles then begin
        let t = fresh fx "tmp" in
        Hashtbl.replace fx.temps t ();
        (first_pre @ [ C.s (C.Decl (temp_ty h first_k, t, C.Eq first)) ], C.Id t)
      end else (first_pre, first)
    in
    let rec go prev_h prev_k prev_c rest ops acc_pre conds =
      match (rest, ops) with
      | [], _ | _, [] -> (acc_pre, List.rev conds)
      | x :: rest', op :: ops' ->
        let pre, cx, kx = lexpr_k fx sx x in
        if pre <> [] then error x.loc "a raising call in a comparison chain is not supported yet";
        let cx, pre =
          if rest' <> [] && not (An.stable x) then begin
            let t = fresh fx "tmp" in
            Hashtbl.replace fx.temps t ();
            (C.Id t, [ C.s (C.Decl (temp_ty x kx, t, C.Eq cx)) ])
          end else (cx, [])
        in
        go x kx cx rest' ops' (acc_pre @ pre)
          (C.Bin (cmp_text op, exact_cmp prev_h prev_k x prev_c, exact_cmp x kx prev_h cx) :: conds)
    in
    let pre, conds = go h first_k first (List.tl xs) ops first_pre [] in
    (pre, List.fold_left (fun acc c -> C.Bin ("&&", acc, c)) (List.hd conds) (List.tl conds), KNone)
  | And xs | Or xs ->
    let op = match e.e with And _ -> "&&" | _ -> "||" in
    let lowered = List.map (lexpr fx sx) xs in
    if List.for_all (fun (p, _) -> p = []) (List.tl lowered) then
      let pre = fst (List.hd lowered) in
      (pre, List.fold_left (fun acc (_, c) -> C.Bin (op, acc, c)) (snd (List.hd lowered)) (List.tl lowered), KNone)
    else begin
      let t = fresh fx (if op = "&&" then "and" else "or") in
      Hashtbl.replace fx.temps t ();
      let p0, c0 = List.hd lowered in
      let rest = List.map (fun (p, c) ->
          let guard = if op = "&&" then C.Id t else C.Un ("!", C.Id t) in
          C.s (C.If (guard, p @ [ C.s (C.ExprS (C.Bin ("=", C.Id t, c))) ], []))) (List.tl lowered) in
      (p0 @ (C.s (C.Decl ("bool", t, C.Eq c0)) :: rest), C.Id t, KNone)
    end
  | IfExp (c, a, b) ->
    let pc, cc = lexpr fx sx c in
    let pa, ca, ka = lexpr_k fx sx ~text a and pb, cb, kb = lexpr_k fx sx ~text b in
    (* an int conditional is a snakehead::Int: literal or std::int64_t branches are converted *)
    let as_int k c = if e.ty = TInt && k <> KInt then C.Call (C.Id "snakehead::Int", [ c ]) else c in
    let ca = as_int ka ca and cb = as_int kb cb in
    (* a str conditional of two literals would be a const char*: compared by address, no methods *)
    let ca, cb = match (a.e, b.e) with
      | Str _, Str _ when e.ty = TStr && not text -> (as_str_object a ca, as_str_object b cb)
      | _ -> (ca, cb) in
    (* a member<T> field and a T* would make the conditional ambiguous: the field as a T* *)
    let as_pointer (x : expr) c = match (e.ty, x.e) with
      | (TClass k | TOptional (TClass k)), Field _ when (not k.value) && not k.cbuiltin ->
        C.Call (C.Id ("static_cast<" ^ cty e.ty ^ ">"), [ c ])
      | _ -> c in
    let ca = as_pointer a ca and cb = as_pointer b cb in
    if pa = [] && pb = [] then (pc, C.Cond (cc, ca, cb), int_k e)
    else begin
      let t = fresh fx "value" in
      Hashtbl.replace fx.temps t ();
      (pc @ [ C.s (C.Decl (cty e.ty, t, C.NoInit));
              C.s (C.If (cc, pa @ [ C.s (C.ExprS (C.Bin ("=", C.Id t, ca))) ], pb @ [ C.s (C.ExprS (C.Bin ("=", C.Id t, cb))) ])) ],
       C.Id t, int_k e)
    end
  | Index (l, i) ->
    let pre, xs = seq fx sx [ (l, "", false); (i, "", false) ] in
    let cl, ci = (List.nth xs 0, List.nth xs 1) in
    let cl = as_str_object l cl in
    (pre, (if unchecked_index l i then C.Call (C.Dot (cl, "unchecked"), [ ci ]) else C.Index (cl, ci)), int_k e)
  | ListLit xs ->
    let pre, cs = seq fx sx (List.map (fun x -> (x, "", false)) xs) in
    (pre, (if cs = [] then C.Call (C.Id (cty e.ty), []) else C.Braced (Some (cty e.ty), cs)), KNone)
  | TupleLit xs ->
    let pre, cs = seq fx sx (List.map (fun x -> (x, "", false)) xs) in
    (pre, C.Braced (Some (cty e.ty), cs), KNone)
  | Format parts ->
    let items = List.filter_map (function FLit _ -> None | FValue x | FFixed (x, _) -> Some (x, "", true)) parts in
    let pre, cs = seq fx sx items in
    let cs = ref cs in
    let args = List.map (function
        | FLit s -> C.Id (c_string s)
        | FValue { ty = TUnion _; _ } -> let c = List.hd !cs in cs := List.tl !cs; union_text "union_text_" c
        | FValue _ -> let c = List.hd !cs in cs := List.tl !cs; c
        | FFixed (_, n) -> let c = List.hd !cs in cs := List.tl !cs; C.Call (C.Id "snakehead::fixed", [ c; C.Id (string_of_int n) ])) parts in
    (pre, C.Call (C.Id "snakehead::format", args), KNone)
  | ToFloat x -> (
    match x.e with
    | Int n -> ([], C.Id (Int64.to_string n ^ ".0"), KNone)
    | _ ->
      let pre, c, k = lexpr_k fx sx x in
      if k = KInt then (pre, C.Call (C.Id "snakehead::to_float", [ c ]), KNone)
      else (pre, C.Call (C.Id "static_cast<double>", [ c ]), KNone))
  | Truth x ->
    let pre, c = lexpr fx sx x in
    (pre, (match x.ty with
         | TInt -> C.Bin ("!=", c, C.Id "0")
         | TFloat -> C.Bin ("!=", c, C.Id "0.0")
         | TList _ | TStr | TDict _ | TSet _ -> C.Bin ("!=", C.Call (C.Id "snakehead::len", [ c ]), C.Id "0")
         | _ -> C.Bin ("!=", c, C.Id "nullptr")), KNone)
  | IsNone ({ ty = TUnion ts; _ } as x, is) ->
    let pre, c = lexpr fx sx x in
    (pre, C.Bin ((if is then "==" else "!="), C.Call (C.Dot (c, "index"), []), C.Id (string_of_int (union_index ts TNone))), KNone)
  | IsNone (x, is) ->
    let pre, c = lexpr fx sx x in
    (pre, C.Bin ((if is then "==" else "!="), c, C.Id "nullptr"), KNone)
  | Operator (sym, _, _, a, b) ->
    let pre, xs = seq fx sx [ (a, "", false); (b, "", false) ] in
    (pre, C.Bin (sym, List.nth xs 0, List.nth xs 1), int_k e)

(* A call of a function value: the callee, then the arguments. *)
and lcall_value fx sx (e : expr) =
  match e.e with
  | CallValue (c, xs) ->
    let pre, cs = seq_k fx sx ((c, "", false) :: List.map (fun x -> (x, "", false)) xs) in
    let cc = fst (List.hd cs) in
    let cargs = List.map2 (fun (x : expr) (a, k) -> if x.ty = TInt && k <> KInt then C.Call (C.Id "snakehead::Int", [ a ]) else a)
        xs (List.tl cs) in
    (pre, C.Call (cc, cargs), int_k e)
  | _ -> assert false

(* An int as a std::int64_t. *)
and lint64 fx sx (x : expr) =
  let pre, c, k = lexpr_k fx sx x in
  need "cstdint";
  (pre, if k = KInt then C.Call (C.Dot (c, "value"), []) else c)

(* i32(x): x stored in the width, checked where it is, so that a fault is reported at this
   line (CPython raises OverflowError); f32 rounds to the nearest float. A constant was
   checked by the compiler and needs no check. *)
and lstore_fixed fx sx k (x : expr) =
  let cast c = C.Call (C.Id ("static_cast<" ^ fixed_cty k ^ ">"), [ c ]) in
  let named c ty base =
    match c with
    | C.Id _ -> ([], c)
    | _ ->
      let v = fresh fx base in
      Hashtbl.replace fx.temps v ();
      ([ C.s (C.Decl (ty, v, C.Eq c)) ], C.Id v) in
  (* fixed_overflow_ is not inlined, so the fault's return address lies on this line; the
     line number argument keeps the C++ compiler from merging the fault calls of two lines *)
  let overflow v =
    fixed_helper := true;
    [ C.s (C.ExprS (C.Call (C.Id "snakehead::fault", [ C.Id "snakehead::FaultKind::OverflowError";
                                                   C.Call (C.Id "fixed_overflow_", [ v; C.Id (c_string (fixed_name k)); C.Id (string_of_int x.loc.line) ]) ]))) ] in
  match k with
  | F64 -> let pre, c = lexpr fx sx x in (pre, c, KNone)
  | I64 -> let pre, c = lint64 fx sx x in (pre, c, KNone)
  | F32 -> (
    match x.e with
    | Float _ | Neg { e = Float _; _ } -> let pre, c = lexpr fx sx x in (pre, cast c, KNone)   (* checked by the compiler *)
    | _ ->
      need "cmath";
      let pre, c = lexpr fx sx x in
      let pv, v = named c "double" "value" in
      let r = fresh fx "rounded" in
      Hashtbl.replace fx.temps r ();
      (* a finite value beyond float's range rounds to infinity: CPython raises OverflowError *)
      let beyond = C.Bin ("&&", C.Call (C.Id "std::isinf", [ C.Id r ]), C.Un ("!", C.Call (C.Id "std::isinf", [ v ]))) in
      (pre @ pv @ [ C.s (C.Decl ("float", r, C.Eq (cast v))); C.s (C.If (beyond, overflow v, [])) ], C.Id r, KNone))
  | _ when Semantic.Check.const_value x <> None ->
    (* in range: checked by the compiler *)
    ([], cast (C.Id (Int64.to_string (Option.get (Semantic.Check.const_value x)))), KNone)
  | _ ->
    let pre, c = lint64 fx sx x in
    let pv, v = named c "std::int64_t" "value" in
    let lo, hi = fixed_range k in
    let bound n = if Int64.compare n 0L < 0 then "(" ^ Int64.to_string n ^ ")" else Int64.to_string n in
    let out = if Int64.equal lo 0L then C.Bin ("<", v, C.Id "0") else C.Bin ("<", v, C.Id (bound lo)) in
    let out = if k = U64 then out else C.Bin ("||", out, C.Bin (">", v, C.Id (bound hi))) in
    (pre @ pv @ [ C.s (C.If (out, overflow v, [])) ], cast v, KNone)

(* A str literal where a C++ string literal would mean something else: as the
   object of a method or an index, or with another literal across an operator. *)
and as_str_object (h : expr) (c : C.expr) =
  match h.e with Str s when not (String.contains s '\000') -> C.Call (C.Id "snakehead::str", [ c ]) | _ -> c

and lexpr fx sx ?text (e : expr) : C.stmt list * C.expr =
  let pre, c, _ = lexpr_k fx sx ?text e in
  (pre, c)

(* An int compared with a float: as a snakehead::Int, which the runtime compares with a
   double exactly (C++ would convert a std::int64_t to double, inexactly past 2^53);
   a small literal converts exactly and stays as it is. *)
and exact_cmp (x : expr) k (other : expr) (c : C.expr) =
  if x.ty = TInt && other.ty = TFloat && k <> KInt then
    match x.e with
    | Int n when Int64.abs n <= 9007199254740992L -> c
    | _ -> C.Call (C.Id "snakehead::Int", [ c ])
  else c

(* Operands in Python's order: those whose evaluation could be reordered
   against another become named temporaries (specification 7.5). *)
and seq_k fx sx (items : (expr * string * bool) list) : C.stmt list * (C.expr * ik) list =
  let lowered = List.map (fun (x, hint, text) -> (x, hint, lexpr_k fx sx ~text x)) items in
  let arr = Array.of_list lowered in
  let n = Array.length arr in
  (* an operand already evaluated into a temporary has no effects left *)
  let is_temp i =
    let x, _, (_, c, _) = arr.(i) in
    (* a comprehension's value is its hidden local, which nothing else writes *)
    (match x.e with Comp _ -> true | _ -> false) || residual_done fx c in
  let level i = if is_temp i then An.Pure else let x, _, _ = arr.(i) in An.expr_level x in
  let stable i = let x, _, _ = arr.(i) in is_temp i || An.stable x in
  let others i p = let r = ref false in for j = 0 to n - 1 do if j <> i && p j then r := true done; !r in
  (* an operand that can fault is ordered against operands with effects (a fault
     must come after the effects Python performs first), not against other faults *)
  let faults i = let x, _, _ = arr.(i) in (not (is_temp i)) && Semantic.Effects.expr_faults x in
  let hoist = Array.init n (fun i ->
      (level i <> An.Pure && others i (fun j -> level j <> An.Pure || faults j))
      || (faults i && others i (fun j -> level j <> An.Pure))
      || (level i = An.Heap && others i (fun j -> not (stable j)))) in
  let later = ref false in
  for i = n - 1 downto 0 do
    let _, _, (pre, _, _) = arr.(i) in
    if !later && not (stable i) then hoist.(i) <- true;
    if pre <> [] || hoist.(i) then later := true
  done;
  let pre = ref [] and out = ref [] in
  Array.iteri (fun i (x, hint, (p, c, k)) ->
      pre := !pre @ p;
      if hoist.(i) && x.ty <> TNone then begin
        (* named after the parameter it is passed to (plain), else after the callee (numbered) *)
        let t =
          if hint <> "" && not (Hashtbl.mem fx.names hint) && not (Hashtbl.mem fx.shadow hint) then fresh_plain fx hint
          else fresh fx (if hint <> "" then hint else match x.e with Call (c, _, _) -> callee_name c | _ -> "tmp") in
        Hashtbl.replace fx.temps t ();
        pre := !pre @ [ C.s (C.Decl (temp_ty x k, t, C.Eq c)) ];
        out := (C.Id t, k) :: !out
      end else out := (c, k) :: !out) arr;
  (!pre, List.rev !out)

and seq fx sx items : C.stmt list * C.expr list =
  let pre, xs = seq_k fx sx items in
  (pre, List.map fst xs)

(* A lowered operand made only of temporaries and literals under pure
   operators: its effects have all been evaluated already. *)
and residual_done fx (c : C.expr) =
  match c with
  | C.Id t -> Hashtbl.mem fx.temps t || (String.length t > 0 && (match t.[0] with '0' .. '9' | '"' -> true | _ -> false))
  | C.Bin (op, a, b) when op <> "=" && not (String.ends_with ~suffix:"=" op && String.length op = 2 && op <> "==" && op <> "!=" && op <> "<=" && op <> ">=") ->
    residual_done fx a && residual_done fx b
  | C.Un (_, a) -> residual_done fx a
  | C.Call (C.Id ("snakehead::Int" | "snakehead::floordiv" | "snakehead::to_float" | "static_cast<double>"), xs) -> List.for_all (residual_done fx) xs
  | _ -> false

(* xs[i] inside `for i in range(len(xs))` with xs unchanged by the loop. *)
and unchecked_index (l : expr) (i : expr) =
  match (l.e, i.e) with
  | Local xs, Local iv -> List.exists (fun (v, xs') -> v.vid = iv.vid && xs'.vid = xs.vid) !proven_ranges
  | _ -> false

and proven_ranges : (var * var) list ref = ref []

and callee_name = function
  | Func f | Generic (f, _) -> f.name
  | Method m | GenericMethod (m, _) -> m.mname
  | Ctor c -> String.lowercase_ascii c.cname
  | Builtin _ -> "tmp"

and lcall fx sx ~top (e : expr) callee args order : C.stmt list * C.expr =
  let pre, c, _ = lcall_k fx sx ~top e callee args order in
  (pre, c)

and lcall_k fx sx ~top (e : expr) callee args order : C.stmt list * C.expr * ik =
  match callee with
  | Builtin (EnumOf _ | EnumNamed _ | StoreFixed _ | WrapFixed _) -> lexpr_k fx sx e   (* checked where they are *)
  | _ ->
  let params = match callee with
    | Func f | Generic (f, _) -> List.map (fun p -> p.pname) f.fsig.params
    | Method m | GenericMethod (m, _) -> "self" :: List.map (fun p -> p.pname) m.msig.params
    | Ctor c -> List.map (fun p -> p.pname) (Semantic.Check.ctor_params c)
    | Builtin _ -> List.map (fun _ -> "") args
  in
  let text = match callee with Builtin (Print _) -> true | _ -> false in
  let arr = Array.of_list args in
  (* the receiver of a method is evaluated first (C++17 sequences it before the arguments) *)
  let recv, rest_order = match callee with
    | Method _ | GenericMethod _ -> (Some arr.(0), List.filter (( <> ) 0) order)
    | _ -> (None, order)
  in
  let items = List.map (fun i ->
      let hint = match List.nth_opt params i with Some "self" | None -> "" | Some p -> Semantic.Names.cpp p in
      (arr.(i), hint, text)) rest_order in
  let pre_args, cargs_eval = seq_k fx sx items in
  let by_param = Array.make (Array.length arr) (C.Id "", KNone) in
  List.iteri (fun k i -> by_param.(i) <- List.nth cargs_eval k) rest_order;
  let pre_recv, crecv = match recv with
    | None -> ([], None)
    | Some r ->
      let p, c = lexpr fx sx r in
      if pre_args <> [] && not (An.stable r) then begin
        let t = fresh fx "self" in
        Hashtbl.replace fx.temps t ();
        (p @ [ C.s (C.Decl (cty r.ty, t, C.Eq c)) ], Some (C.Id t))
      end else (p, Some c)
  in
  (* the object of a dict, set or str method is a snakehead::str even when it is a literal *)
  (match callee with
   | Builtin (BMethod _ | Contains _ | Sorted | StrSlice) -> by_param.(0) <- (as_str_object arr.(0) (fst by_param.(0)), snd by_param.(0))
   | Builtin (RuntimeFn (name, _, _)) when name.[0] = '.' -> by_param.(0) <- (as_str_object arr.(0) (fst by_param.(0)), snd by_param.(0))
   | _ -> ());
  let kargs = Array.to_list by_param in
  let cargs = List.map fst kargs in
  (* a union printed: its text is chosen by the member it holds *)
  let cargs = match callee with
    | Builtin (Print _) ->
      List.map2 (fun (a : expr) c -> match a.ty with TUnion _ -> union_text "union_text_" c | _ -> c) args cargs
    | _ -> cargs in
  let ce =
    match callee with
    | Func f -> (
      match f.extern with
      | Some x ->
        (* a str crosses as UTF-8 text (std::string_view), valid for the call; a returned one
           is copied into a snakehead::str (SPEC.md 5.2 B8). A list or a function value crosses as
           itself: the host keeps it only through a Handle, a root tracer or a traced field. *)
        let cargs = List.map2 (fun ((p : param), (h : expr)) (a, k) ->
            match (p.pty, h.e) with
            | TStr, Str s when String.contains s '\000' -> text_with_nul s
            (* a function made into a snakehead::fn here, before the host call: making it allocates *)
            | TFunc _, Local _ -> a
            | TFunc _, _ -> C.Call (C.Id (cty p.pty), [ a ])
            | TStr, Str s -> C.Id (c_string s)              (* a literal is already UTF-8 text *)
            | TStr, _ -> C.Call (C.Dot (a, "view"), [])
            | TInt, _ when k = KInt -> C.Call (C.Dot (a, "value"), [])   (* snakehead::Int -> std::int64_t *)
            | _ -> a) (List.combine f.fsig.params args) kargs in
        (* through snakehead::host_call: a fault in script code the host function calls must not
           jump over the host's frames, which unwind() checks (specification 4.3) *)
        let via = if x.reenters || x.allocates then "snakehead::host_call_allocating" else "snakehead::host_call" in
        let call = C.Call (C.Id via, C.Id x.cpp :: cargs) in
        if f.fsig.ret = TStr && not x.reenters then C.Call (C.Id "snakehead::str", [ call ])
        else call
      | None ->
        let n = func_cpp f in
        if f.generator <> None then C.Call (C.Id ("snakehead::make<" ^ n ^ ">"), cargs)
        else C.Call (C.Id n, cargs))
    | Generic (f, tys) ->
      (* the type arguments are given: deduction would take an int literal as int, not snakehead::Int *)
      C.Call (C.Id (func_cpp f ^ "<" ^ String.concat ", " (List.map cty tys) ^ ">"), cargs)
    | Method _ | GenericMethod _ ->
      let m, targs = match callee with
        | GenericMethod (m, tys) -> (m, "<" ^ String.concat ", " (List.map cty tys) ^ ">")
        | Method m -> (m, "")
        | _ -> assert false in
      let r = Option.get recv and cr = Option.get crecv in
      let name = method_cpp_name m ^ targs in
      let target = match r.e with
        | Self -> self_member fx name
        | _ -> (match r.ty with TClass c when c.value -> C.Dot (cr, name) | _ -> C.Arrow (cr, name))
      in
      C.Call (target, List.tl cargs)
    | Ctor c ->
      (* a host class by its C++ name (host::Resource) *)
      let n = match c.chost with Some q -> q | None -> cls_cpp c in
      (* made in two phases: allocated, then its init_ (the caller checks raised() after) *)
      let two_phase = match ctor_meth c with Some me -> me.mcls.two_phase | None -> false in
      let cargs, wrap = if two_phase then ([], fun made -> C.Call (C.Id "snakehead::init", made :: cargs)) else (cargs, fun made -> made) in
      if c.value then C.Braced (Some n, cargs)
      else wrap @@ if Semantic.Escape.is_frame e.loc then begin
        (* in the frame: storage declared first in the body, built in place here *)
        let k = (e.loc.line, e.loc.col) in
        let store = match Hashtbl.find_opt fx.frames k with
          | Some s -> s
          | None ->
            let s = fresh_plain fx (String.lowercase_ascii c.cname ^ "_obj") in
            Hashtbl.replace fx.frames k s;
            fx.frame_decls := !(fx.frame_decls) @ [ C.s (C.Decl ("snakehead::stack<" ^ n ^ ">", s, C.NoInit)) ];
            s in
        C.Call (C.Dot (C.Id store, "make"), cargs)
      end
      else C.Call (C.Id ("snakehead::make<" ^ n ^ ">"), cargs)
    | Builtin b -> (
      let call n = C.Call (C.Id n, cargs) in
      match b with
      | Print false -> call "snakehead::print"
      | Print true -> call "snakehead::print_stderr"
      | Len -> call "snakehead::len"
      | ParseInt -> call "snakehead::parse_int"
      | FloatToInt -> call "snakehead::to_int"
      | Abs -> call "snakehead::abs"
      | MathSqrt -> call "snakehead::math::sqrt"
      | MathSin -> call "snakehead::math::sin"
      | MathCos -> call "snakehead::math::cos"
      | MathFabs -> call "snakehead::math::fabs"
      | RandomRandom -> call "snakehead::random::random"
      | RandomSeed -> call "snakehead::random::seed"
      | PerfCounter -> call "snakehead::time::perf_counter"
      | Append -> C.Call (C.Dot (List.hd cargs, "append"), List.tl cargs)
      | BMethod (name, _, _) ->
        (* str.isdigit() and the like: isdigit_ (the C library may define the names as macros) *)
        let name = match args with
          | { ty = TStr; _ } :: _ when String.length name > 2 && String.sub name 0 2 = "is" -> name ^ "_"
          | _ -> name in
        C.Call (C.Dot (List.hd cargs, name), List.tl cargs)
      | Contains neg ->
        let c = C.Call (C.Dot (List.nth cargs 0, "contains"), [ List.nth cargs 1 ]) in
        if neg then C.Un ("!", c) else c
      | DictLit ->
        let rec pairs = function k :: v :: rest -> C.Braced (None, [ k; v ]) :: pairs rest | _ -> [] in
        if cargs = [] then C.Call (C.Id (cty e.ty), []) else C.Braced (Some (cty e.ty), pairs cargs)
      | SetLit -> if cargs = [] then C.Call (C.Id (cty e.ty), []) else C.Braced (Some (cty e.ty), cargs)
      | DictSet -> C.Call (C.Dot (List.nth cargs 0, "set"), [ List.nth cargs 1; List.nth cargs 2 ])
      | DelItem -> C.Call (C.Dot (List.nth cargs 0, "erase"), [ List.nth cargs 1 ])
      | Sorted -> C.Call (C.Dot (List.hd cargs, "sorted"), [])
      | StrOf when (match (List.hd args).ty with TUnion _ -> true | _ -> false) ->
        C.Call (C.Id "snakehead::str", [ union_text "union_text_" (List.hd cargs) ])
      | ReprOf when (match (List.hd args).ty with TUnion _ -> true | _ -> false) ->
        C.Call (C.Id "snakehead::str", [ union_text "union_repr_" (List.hd cargs) ])
      | StrOf when (match (List.hd args).ty with TEnum _ -> true | _ -> false) ->
        C.Call (C.Id "snakehead::str", [ C.Call (C.Id "to_text", cargs) ])
      | StrOf ->
        (* to_str has Int, double and bool overloads: an int literal or std::int64_t is passed as a snakehead::Int *)
        let a, k = List.hd kargs in
        C.Call (C.Id "snakehead::to_str", [ (if (List.hd args).ty = TInt && k <> KInt then C.Call (C.Id "snakehead::Int", [ a ]) else a) ])
      | ReprOf when (match (List.hd args).ty with TTuple _ -> true | _ -> false) ->
        (* a tuple: the runtime's (argument-dependent lookup would look in std only) *)
        C.Call (C.Id "snakehead::str", [ C.Call (C.Id "snakehead::repr_text", cargs) ])
      | ReprOf when (match (List.hd args).ty with TClass c -> c.value | _ -> false) ->
        (* a frozen value dataclass: not an Object, so the runtime's is not found by argument-dependent lookup *)
        C.Call (C.Id "snakehead::str", [ C.Call (C.Id "snakehead::repr_text", cargs) ])
      | ReprOf when (List.hd args).ty <> TStr ->
        (* an Enum member: its repr_text, found next to it; an object: its repr_ *)
        C.Call (C.Id "snakehead::str", [ C.Call (C.Id "repr_text", cargs) ])
      | ReprOf -> call "snakehead::repr"
      | Ord -> call "snakehead::ord"
      | Chr -> call "snakehead::chr"
      | ParseFloat -> call "snakehead::parse_float"
      | StrSlice -> C.Call (C.Dot (List.nth cargs 0, "slice"), [ List.nth cargs 1; List.nth cargs 2 ])
      (* an Enum's helpers take the enum type: Color{} picks the overload *)
      | EnumName -> C.Call (C.Id "snakehead::str", [ call "enum_name_" ])
      | EnumValue -> call "enum_value_"
      | RuntimeFn ("slice", _, _) -> C.Call (C.Dot (List.hd cargs, "slice"), List.tl cargs)
      | RuntimeFn (name, _, _) when name.[0] = '.' ->
        (* a method of the first argument *)
        C.Call (C.Dot (List.hd cargs, String.sub name 1 (String.length name - 1)), List.tl cargs)
      | RuntimeFn (name, _, _) -> C.Call (C.Id name, cargs)
      | AssertFail ->
        (* the text from a helper that is not inlined, so the fault is reported at this line *)
        let line = C.Id (string_of_int e.loc.line) in
        let text = match cargs with
          | [ m ] -> C.Call (C.Id "snakehead::assertion_text", [ C.Call (C.Id "snakehead::str", [ m ]); line ])
          | _ -> C.Call (C.Id "snakehead::assertion_text", [ line ]) in
        C.Call (C.Id "snakehead::fault", [ C.Id "snakehead::FaultKind::AssertionError"; text ])
      | EnumOf _ | EnumNamed _ | StoreFixed _ | WrapFixed _ -> assert false   (* lowered by lexpr_k *)
      | EnumAll en -> C.Call (C.Id "enum_members_", [ C.Id (enum_cpp en ^ "{}") ])
      | GenOp op ->
        call (match op with
            | "next" -> "snakehead::next_or_stop"
            | "next_or" -> "snakehead::next_or"
            | "send" -> "snakehead::send"
            | "throw" -> "snakehead::throw_into"
            | _ -> "snakehead::close_by_hand"))
  in
  let pre = pre_recv @ pre_args in
  (match callee with
   | Func { extern = Some { reenters = true; _ }; _ } when not top ->
     error e.loc "a host call that can re-enter script code must be a statement of its own"
   | _ -> ());
  (* a host function returns a plain std::int64_t; the compiled ones a snakehead::Int *)
  let k = match callee with Func { extern = Some _; _ } when e.ty = TInt -> KRaw | _ -> int_k e in
  if (not top) && An.callee_raises callee <> [] && e.ty <> TNone then begin
    let t = fresh fx (callee_name callee) in
    Hashtbl.replace fx.temps t ();
    (pre @ [ C.s (C.Decl (temp_ty e k, t, C.Eq ce)); check_stmt fx sx ], C.Id t, k)
  end else if (not top) && An.callee_raises callee <> [] then
    error e.loc "a call that can raise and returns nothing must be a statement"
  else (pre, ce, k)

and method_cpp_name (m : meth) =
  match m.mname with
  | "__enter__" -> "enter_"
  | "__exit__" -> "exit_"
  | "__repr__" -> "repr_"
  | "__str__" -> "str_"
  | "__eq__" -> "eq_"
  | "__hash__" -> "hash_"
  | "__post_init__" -> "post_init_"
  | "__init__" -> "init_"   (* two-phase construction's second phase *)
  | "__add__" -> "operator+"
  | "__sub__" -> "operator-"
  | "__mul__" -> "operator*"
  | "__truediv__" -> "operator/"
  | n -> Semantic.Names.cpp n

(* An expression as the value of a declaration or assignment: value structs and
   lists keep their braces. *)
let lvalue_init fx sx (x : expr) ~decl : C.stmt list * C.init =
  match x.e with
  | Call (Ctor c, args, order) when c.value ->
    let pre, ce = lcall fx sx ~top:true x (Ctor c) args order in
    (match ce with C.Braced (_, xs) when decl -> (pre, C.Brace xs) | C.Braced (_, xs) -> (pre, C.Eq (C.Braced (None, xs))) | _ -> (pre, C.Eq ce))
  | ListLit [] when decl -> ([], C.NoInit)
  | Call (Builtin (DictLit | SetLit), [], _) when decl -> ([], C.NoInit)
  | ListLit _ when decl -> (
    let pre, ce = lexpr fx sx x in
    match ce with C.Braced (_, xs) -> (pre, C.Brace xs) | _ -> (pre, C.Eq ce))
  | Call (callee, args, order) ->
    let pre, ce = lcall fx sx ~top:true x callee args order in
    (pre, C.Eq ce)
  | _ ->
    let pre, ce = lexpr fx sx x in
    (pre, C.Eq ce)

(* -- statements ------------------------------------------------------------------- *)

let raises_call (x : expr) = match x.e with Call (c, _, _) -> An.callee_raises c <> [] | _ -> false

(* Does a statement list contain a return, or a break/continue leaving it? *)
let rec escapes (body : stmt list) ~in_loop =
  List.fold_left (fun (r, b, c) (s : stmt) ->
      let r', b', c' =
        match s.s with
        | Return _ -> (true, false, false)
        | Break -> (false, not in_loop, false)
        | Continue -> (false, false, not in_loop)
        | While (_, x) | ForRange (_, _, _, _, x) | ForList (_, _, x) | ForIter (_, _, x) ->
          let r, _, _ = escapes x ~in_loop:true in
          (r, false, false)
        | _ ->
          List.fold_left (fun (r, b, c) blk ->
              let r', b', c' = escapes blk ~in_loop in
              (r || r', b || b', c || c')) (false, false, false) (An.blocks_of s)
      in
      (r || r', b || b', c || c')) (false, false, false) body

let rec lstmt fx sx (s : stmt) : C.stmt list =
  let src = Some s.id in
  let mark (xs : C.stmt list) = List.map (fun (x : C.stmt) -> if x.src = None then { x with C.src } else x) xs in
  let comment () = C.s (C.Comment (stmt_comment fx.src s.sloc)) in
  (* statements split into several get the Python line above them *)
  let split pre body =
    let out = mark (pre @ body) in
    let out = if pre <> [] then comment () :: out else out in
    if fx.gen <> None && List.exists (fun (x : C.stmt) -> match x.st with C.Decl _ -> true | _ -> false) pre
    then [ { C.st = C.Block out; src } ] else out
  in
  let decls_before = before_decls fx s in
  decls_before
  @
  match s.s with
  | BaseInit (bm, xs, order) when bm.mcls.two_phase ->
    (* the base made in two phases: its init_, where super().__init__ is *)
    let arr = Array.of_list xs in
    let pre, cs = seq fx sx (List.map (fun i -> (arr.(i), "", false)) order) in
    let by_param = Array.make (Array.length arr) (C.Id "") in
    List.iteri (fun k i -> by_param.(i) <- List.nth cs k) order;
    let call = C.Call (C.Id (cls_cpp bm.mcls ^ "::init_"), Array.to_list by_param) in
    split pre (C.s (C.ExprS call) :: (if bm.mraises <> [] then [ check_stmt fx sx ] else []))
  | Pass | SuperInit | BaseInit _ -> []   (* BaseInit: the constructor's base initialiser *)
  | Assign (v, x) when v.boxed ->
    (* into the cell the function and its closures share *)
    let pre, cx = lexpr fx sx x in
    let cx = if holds_references v.vty then C.Call (C.Id "snakehead::shaded", [ cx ]) else cx in
    split pre (C.s (C.ExprS (C.Bin ("=", C.Arrow (C.Id v.cname_, "value"), cx))) :: (if raises_call x then [ check_stmt fx sx ] else []))
  | Assign (v, x) ->
    let decl = (Hashtbl.find_opt fx.place.decisions v.vid = Some (An.Init s.id)) && fx.gen = None in
    let pre, init = lvalue_init fx sx x ~decl in
    let main =
      if decl then C.s (C.Decl (var_ty v, v.cname_, init))
      else match init with
        | C.Eq e -> C.s (C.ExprS (C.Bin ("=", C.Id v.cname_, e)))
        | C.Brace xs -> C.s (C.ExprS (C.Bin ("=", C.Id v.cname_, C.Braced (None, xs))))
        | C.NoInit -> C.s (C.ExprS (C.Bin ("=", C.Id v.cname_, C.Call (C.Id (cty v.vty), []))))
    in
    split pre (main :: (if raises_call x then [ check_stmt fx sx ] else []))
  | SetField (obj, _, f, x) ->
    let pre, xs = seq fx sx [ (x, "", false); (obj, "", false) ] in
    let cx, co = (List.nth xs 0, List.nth xs 1) in
    (* the write barrier for a reference not in a member<T> (which shades by itself) *)
    let member_field = match f.fty with TClass c | TOptional (TClass c) -> not c.value && not c.cbuiltin | _ -> false in
    let cx = if (not member_field) && holds_references f.fty then C.Call (C.Id "snakehead::shaded", [ cx ]) else cx in
    split pre [ C.s (C.ExprS (C.Bin ("=", field_cpp fx co obj f, cx))) ]
  | SetIndex (l, i, x) ->
    let pre, xs = seq fx sx [ (x, "", false); (l, "", false); (i, "", false) ] in
    let cx = if holds_references x.ty then C.Call (C.Id "snakehead::shaded", [ List.nth xs 0 ]) else List.nth xs 0 in
    split pre [ C.s (C.ExprS (C.Bin ("=", C.Index (List.nth xs 1, List.nth xs 2), cx))) ]
  | AugLocal (v, op, x) ->
    aug fx sx s (if v.boxed then C.Arrow (C.Id v.cname_, "value") else C.Id v.cname_) (mk (Local v) v.vty s.sloc) op x [] split
  | AugField (obj, c, f, op, x) ->
    let target_h = mk (Field (obj, c, f)) f.fty s.sloc in
    let pre, co, ko = lexpr_k fx sx obj in
    (* a target written as `t = t op v` names its object twice: evaluate it once *)
    let pre', co = if aug_twice op target_h x then once fx obj ko co else ([], co) in
    aug fx sx s (field_cpp fx co obj f) target_h op x (pre @ pre') split
  | AugIndex (l, i, op, x) ->
    let target_h = mk (Index (l, i)) x.ty s.sloc in
    let pre, xs = seq_k fx sx [ (l, "", false); (i, "", false) ] in
    let (cl, kl), (ci, ki) = (List.nth xs 0, List.nth xs 1) in
    let pre', cl, ci =
      if aug_twice op target_h x then begin
        let p1, cl = once fx l kl cl in
        let p2, ci = once fx i ki ci in
        (p1 @ p2, cl, ci)
      end else ([], cl, ci)
    in
    let target = if unchecked_index l i then C.Call (C.Dot (cl, "unchecked"), [ ci ]) else C.Index (cl, ci) in
    aug fx sx s target target_h op x (pre @ pre') split
  | Unpack (vs, x) ->
    let all_init = List.for_all (fun v -> Hashtbl.find_opt fx.place.decisions v.vid = Some (An.Init s.id)) vs && fx.gen = None in
    let pre, cx = match x.e with Call (c, a, o) -> lcall fx sx ~top:true x c a o | _ -> lexpr fx sx x in
    let check = if raises_call x then [ check_stmt fx sx ] else [] in
    if all_init then
      split pre (C.s (C.Decl ("auto", "[" ^ String.concat ", " (List.map (fun v -> v.cname_) vs) ^ "]", C.Eq cx)) :: check)
    else begin
      let t = fresh fx "values" in
      let n = List.length vs in
      let get k = if n = 2 then C.Dot (C.Id t, if k = 0 then "first" else "second")
        else C.Call (C.Id (Printf.sprintf "std::get<%d>" k), [ C.Id t ]) in
      (* in a generator the temporary becomes a field: it needs its type *)
      let tt = if fx.gen <> None then cty x.ty else "auto" in
      split (pre @ [ C.s (C.Decl (tt, t, C.Eq cx)) ] @ check)
        (List.mapi (fun k v ->
             if Hashtbl.find_opt fx.place.decisions v.vid = Some (An.Init s.id) && fx.gen = None
             then C.s (C.Decl (var_ty v, v.cname_, C.Eq (get k)))
             else C.s (C.ExprS (C.Bin ("=", C.Id v.cname_, get k)))) vs)
    end
  | ExprStmt x -> (
    match x.e with
    | Call ((Func { extern = Some { cpp; reenters = true; _ }; _ } as callee), args, order) ->
      let pre, ce = lcall fx sx ~top:true x callee args order in
      comment () :: mark (pre @ [ C.s (C.Check (ce, C.s (C.ExprS (C.Call (C.Id "snakehead::refault", []))))) ])
    | Call (callee, args, order) ->
      let pre, ce = lcall fx sx ~top:true x callee args order in
      split pre (C.s (C.ExprS ce) :: (if raises_call x then [ check_stmt fx sx ] else []))
    | CallValue (c, _) when Semantic.Effects.value_raises c.ty <> [] ->
      let pre, ce, _ = lcall_value fx sx x in
      split pre [ C.s (C.ExprS ce); check_stmt fx sx ]
    | _ ->
      let pre, ce = lexpr fx sx x in
      split pre [ C.s (C.ExprS ce) ])
  | If (c, b, o) ->
    let pre, cc = lexpr fx sx c in
    let cb = lblock fx sx b and co = lblock fx sx o in
    split pre [ C.s (C.If (cc, cb, co)) ]
  | While (c, b) ->
    let lp = { break_flag = None; cont_flag = None } in
    let sx' = { sx with loop = Some lp; crossed = false } in
    let pre, cc = lexpr fx sx' c in
    let body = lblock fx sx' b in
    let body = loop_flags lp body in
    if pre = [] then mark [ C.s (C.While (cc, body)) ]
    else comment () :: mark [ C.s (C.While (C.Id "true", pre @ [ C.s (C.Check (C.Un ("!", cc), C.s C.Break)) ] @ body)) ]
  | ForRange (v, start, stop, step, b) -> lfor_range fx sx s v start stop step b
  | ForList (v, l, b) -> (
    let lp = { break_flag = None; cont_flag = None } in
    let sx' = { sx with loop = Some lp; crossed = false } in
    let pre, cl = lexpr fx sx l in
    let header = Hashtbl.find_opt fx.place.decisions v.vid = Some (An.Header s.id) in
    if fx.gen <> None then begin
      (* the container and its iterator are fields: next() resumes inside the loop *)
      let seq = fresh fx (v.cname_ ^ "_seq") and it = fresh fx (v.cname_ ^ "_it") in
      let body = loop_flags lp (lblock fx sx' b) in
      (* d.keys(), d.values(), d.items(): the dict's view *)
      let t = match l.e with
        | Call (Builtin (BMethod (("keys" | "values" | "items") as view, _, _)), [ d ], _) ->
          let dt = cty d.ty in
          Printf.sprintf "%s::view<%s::%s>" dt dt
            (match view with "keys" -> "Key" | "values" -> "Value" | _ -> "Item")
        | _ -> cty l.ty in
      split pre
        [ C.s (C.Decl (t, seq, C.Eq cl));
          C.s (C.Decl ("snakehead::iterator_of<" ^ t ^ ">", it, C.Eq (C.Call (C.Dot (C.Id seq, "begin"), []))));
          C.s (C.While (C.Bin ("!=", C.Id it, C.Call (C.Dot (C.Id seq, "end"), [])),
                        C.s (C.ExprS (C.Bin ("=", C.Id v.cname_, C.Un ("*", C.Id it))))
                        :: C.s (C.ExprS (C.Un ("++", C.Id it))) :: body)) ]
    end else
    (* `for k, v in ...`: the hidden loop variable unpacked first becomes a structured binding *)
    let unpacked = match b with
      | { s = Unpack (vs, { e = Local h; _ }); id; _ } :: rest
        when h.vid = v.vid && header
             && List.for_all (fun (x : var) -> Hashtbl.find_opt fx.place.decisions x.vid = Some (An.Init id)) vs ->
        Some (vs, rest)
      | _ -> None
    in
    match unpacked with
    | Some (vs, rest) ->
      let body = loop_flags lp (lblock fx sx' rest) in
      split pre [ C.s (C.ForEach ("auto", "[" ^ String.concat ", " (List.map (fun (x : var) -> x.cname_) vs) ^ "]", cl, body)) ]
    | None ->
      let body = loop_flags lp (lblock fx sx' b) in
      let elem_ty = match v.vty with
        | TClass c when c.value && not (Analysis.assigns_var b v) -> "const " ^ cls_cpp c ^ "&"
        | t -> cty t in
      if header then split pre [ C.s (C.ForEach (elem_ty, v.cname_, cl, body)) ]
      else begin
        let it = fresh fx (v.cname_ ^ "_item") in
        split pre [ C.s (C.ForEach (cty v.vty, it, cl, C.s (C.ExprS (C.Bin ("=", C.Id v.cname_, C.Id it))) :: body)) ]
      end)
  | ForIter (v, g, b) when direct_gen g = None -> lfor_value fx sx s v g b
  | ForIter (v, g, b) when fx.gen <> None && has_yield b && gen_closes (iterated g) -> lgen_for_closing fx sx s v (snd (Option.get (direct_gen g))) b
  | ForIter (v, g0, b) ->
    let g = snd (Option.get (direct_gen g0)) in
    let lp = { break_flag = None; cont_flag = None } in
    let sx' = { sx with loop = Some lp; crossed = false } in
    let fn = iterated g in
    (* the generator object: creating it cannot raise (its next() can) *)
    let pre, cg = match g.e with Call (c, a, o) -> lcall fx sx ~top:true g c a o | _ -> lexpr fx sx g in
    let gv = fresh fx fn.name in
    let decl = C.s (C.Decl (func_cpp fn ^ "*", gv, C.Eq cg)) in
    let loop sx'' = C.s (C.While (C.Call (C.Arrow (C.Id gv, "next"), [ C.Id v.cname_ ]), loop_flags lp (lblock fx sx'' b))) in
    if not (gen_closes fn) then begin
      let w = loop sx' in
      let after = if fn.raises <> [] then [ check_stmt fx sx ] else [] in
      split pre ([ decl; w ] @ after)
    end else begin
      (* CPython closes a generator when the loop lets go of it (break, return,
         an exception, a fault): a generator suspended inside a try then runs its
         finally. The loop runs in a guard whose finally closes it (a no-op once
         the generator has finished). *)
      let inner = { in_lambda = true; crossed = false; loop = Some lp; guard_depth = sx.guard_depth + 1; in_tail = false } in
      let w = loop inner in
      let has_return, _, _ = escapes b ~in_loop:true in
      let after =
        (if Semantic.Effects.stmt_raises s <> [] then [ check_stmt fx sx ] else [])
        @ (if has_return then (fx.need_returning <- true; [ when_ (C.Id fx.returning_name) (return_exit fx sx) ]) else [])
      in
      split pre
        ([ decl;
           C.s ~src:s.id (C.TryGuard ([ w ], [], None, Some [ C.s (C.ExprS (C.Call (C.Id "snakehead::close_generator", [ C.Id gv ]))) ])) ]
         @ after)
    end
  | Return x -> lreturn fx sx s x split
  | Break -> (
    match sx.loop with
    | Some lp when sx.crossed ->
      let f = match lp.break_flag with Some f -> f | None -> let f = fresh_plain fx "breaking" in lp.break_flag <- Some f; f in
      mark (C.s (C.ExprS (C.Bin ("=", C.Id f, C.Id "true"))) :: exit_stmt fx sx)
    | _ -> mark [ C.s C.Break ])
  | Continue -> (
    match sx.loop with
    | Some lp when sx.crossed ->
      let f = match lp.cont_flag with Some f -> f | None -> let f = fresh_plain fx "continuing" in lp.cont_flag <- Some f; f in
      mark (C.s (C.ExprS (C.Bin ("=", C.Id f, C.Id "true"))) :: exit_stmt fx sx)
    | _ -> mark [ C.s C.Continue ])
  | Raise (x, v) ->
    let pre, ce = match (x, v) with
      | Some x, _ -> lexpr fx sx x
      | None, Some v -> ([], C.Id v.cname_)
      | None, None -> assert false
    in
    comment () :: mark (pre @ (C.s (C.ExprS (C.Call (C.Id "snakehead::raise", [ ce ])))) :: exit_stmt fx sx)
  | Yield (x, v) -> (
    let pre, cx = if x.ty = TNone then ([], C.Id "snakehead::NoneType{}") else lexpr fx sx x in
    match fx.gen with
    | None ->
      (* a finally with a yield run by a fault's cleanup (finally_k): it goes on to its
         end without suspending, since a fault cannot be held at a yield *)
      let keep = match x.e with
        | Local _ | Int _ | Float _ | Bool _ | Str _ | None_ | Const _ -> []
        | _ -> [ C.s (C.ExprS (C.Call (C.Id "static_cast<void>", [ cx ]))) ] in
      C.s (C.Comment (stmt_comment fx.src s.sloc @ [ "(a fault is unwinding: not suspended here)" ])) :: mark (pre @ keep)
    | Some g ->
      g.next_state <- g.next_state + 1;
      let k = g.next_state in
      let body = [ C.s (C.ExprS (C.Bin ("=", C.Id "out", cx))); C.s (C.ExprS (C.Bin ("=", C.Id g.state_var, C.Id (string_of_int k))));
                   C.s (C.Return (Some (C.Id "true"))) ] in
      (* throw() and close() resume the generator with an exception pending *)
      let pending = [ { (check_stmt fx sx) with C.src = Some s.id } ] in
      (* what send() passed: the yield's value, taken (a later next() sends nothing) *)
      let take = if not g.shared.sends then []
        else (match v with Some v -> [ C.s (C.ExprS (C.Bin ("=", C.Id v.cname_, C.Id "sent"))) ] | None -> [])
             @ [ C.s (C.ExprS (C.Bin ("=", C.Id "sent", C.Braced (None, [])))) ] in
      comment () :: mark (pre @ body) @ [ C.s (C.Case (Printf.sprintf "case %d:;" k)) ] @ pending @ mark take)
  | YieldFrom (x, v) -> ldelegate fx sx s x v ~what:"inner"
  | Await (x, v) when (match x.ty with TCoro _ -> true | _ -> false) -> ldelegate fx sx s x v ~what:"awaited"
  | Await (x, v) -> (
    (* a host awaitable: suspended on it (the task's wait) until it is ready, then its error
       raised or its result read *)
    let g = match fx.gen with Some g -> g | None -> error s.sloc "await inside a finally clause is not supported yet" in
    let pre, cx = lexpr fx sx x in
    let w = fresh fx "awaiting" in
    add_member fx g.shared.regions (C.MField (cty x.ty, w, C.Eq (C.Id "nullptr")));
    g.next_state <- g.next_state + 1;
    let k = g.next_state in
    let suspend = [ C.s (C.ExprS (C.Bin ("=", C.Id "out", C.Id w))); C.s (C.ExprS (C.Bin ("=", C.Id g.state_var, C.Id (string_of_int k))));
                    C.s (C.Return (Some (C.Id "true"))) ] in
    let result = match v with
      | Some v ->
        let r = C.Call (C.Arrow (C.Id w, "result"), []) in
        (* a str result is the host's text (std::string_view), copied into a snakehead::str *)
        let r = if v.vty = TStr then C.Call (C.Id "snakehead::str", [ r ]) else r in
        [ C.s (C.ExprS (C.Bin ("=", C.Id v.cname_, r))) ]
      | None -> [] in
    comment ()
    :: mark (pre @ [ C.s (C.ExprS (C.Bin ("=", C.Id w, cx)));
                     C.s (C.If (C.Un ("!", C.Call (C.Arrow (C.Id w, "ready"), [])), suspend, [])) ])
    @ [ C.s (C.Case (Printf.sprintf "case %d:;" k)) ]
    @ mark ([ check_stmt fx sx; when_ (C.Call (C.Id "snakehead::await_failed", [ C.Id w ])) (exit_stmt fx sx) ] @ result))
  | Try (b, hs, o, f) when fx.gen <> None && List.exists has_yield (b :: o :: f :: List.map (fun h -> h.hbody) hs) ->
    lgen_try fx sx s b hs o f
  | Try _ -> lguard fx sx s
  | With (m, v, enter, exit_, b) when fx.gen <> None && has_yield b -> lgen_with fx sx s m v enter exit_ b
  | With _ -> lguard fx sx s

(* What leaves the function after a guard whose body returned. *)
and return_action fx sx : C.sdesc =
  fx.need_returning <- true;
  if sx.in_lambda then C.Return None
  else if fx.ret = TNone && not fx.is_exit then C.Return None
  else if fx.is_exit && fx.ret = TNone then C.Return (Some (C.Id "false"))
  else (fx.need_result <- true; C.Return (Some (C.Id fx.result_name)))

(* What leaves the function once a return has been flagged (in a lambda, or in a
   region's body: the flag stays set for the code after it). *)
and return_exit fx sx : C.stmt list =
  if sx.in_lambda then [ C.s (C.Return None) ]
  else
    match fx.gen with
    | Some g when g.top -> gen_finish None
    | Some _ -> exit_stmt fx sx
    | None -> [ C.s (return_action fx sx) ]

(* A call that makes a generator whose function is known: of a generator function, or of a
   generator method no subclass overrides (the call of its generator function Class_method,
   the receiver first). *)
and direct_gen (g : expr) : (func * expr) option =
  match g.e with
  | Call (Func f, _, _) when f.generator <> None -> Some (f, g)
  | Call (Method { moverrides = []; mbody = [ { s = Return (Some { e = Call (Func f, _, _); _ }); _ } ]; _ }, args, order)
    when f.generator <> None ->
    Some (f, { g with e = Call (Func f, args, order) })
  | _ -> None

(* The generator a for loop iterates. *)
and iterated (g : expr) = match direct_gen g with Some (f, _) -> f | None -> assert false

(* for over a generator known only by its type (a generator value, or an overridden generator
   method's): its next() through the base class. A loop over a call's generator closes it when
   the loop ends, as CPython drops it; one held in a variable stays open. *)
and lfor_value fx sx (s : stmt) (v : var) (g : expr) (b : stmt list) =
  let lp = { break_flag = None; cont_flag = None } in
  let pre, cg = lexpr fx sx g in
  let gv = fresh fx "generator" in
  let held = match g.e with Local _ | Field _ | Self -> true | _ -> false in
  let src = Some s.id in
  let mark = List.map (fun (y : C.stmt) -> if y.src = None then { y with C.src } else y) in
  if fx.gen <> None && has_yield b then begin
    (* a region: the loop is body_k, which a fault or the loop's end closes *)
    let k = next_region fx in
    add_member fx k (C.MField (cty g.ty, gv, C.Eq (C.Id "nullptr")));
    let lower_body fx' sx' =
      let sx'' = { sx' with loop = Some lp; crossed = false } in
      let body = loop_flags lp (lblock fx' sx'' b) in
      [ C.s (C.While (C.Call (C.Arrow (C.Id gv, "next"), [ C.Id v.cname_ ]), body)); check_stmt fx' sx' ]
    in
    let resume = region_resume fx sx s k ~what:"for:" ?on_fault:(if held then None else Some ("snakehead::close_generator(" ^ gv ^ ")")) lower_body in
    [ header_comment_of fx s ]
    @ mark (pre @ [ C.s (C.ExprS (C.Bin ("=", C.Id gv, cg))) ])
    @ resume
    @ (if held then [] else mark [ C.s (C.ExprS (C.Call (C.Id "snakehead::close_generator", [ C.Id gv ]))) ])
    @ [ { (check_stmt fx sx) with src } ]
    @ after_jumps fx sx [ s ]
  end
  else begin
    let decl = C.s (C.Decl (cty g.ty, gv, C.Eq cg)) in
    let comment = C.s (C.Comment (stmt_comment fx.src s.sloc)) in
    if held then begin
      let sx' = { sx with loop = Some lp; crossed = false } in
      let w = C.s (C.While (C.Call (C.Arrow (C.Id gv, "next"), [ C.Id v.cname_ ]), loop_flags lp (lblock fx sx' b))) in
      comment :: mark (pre @ [ decl; w; check_stmt fx sx ])
    end else begin
      let inner = { in_lambda = true; crossed = false; loop = Some lp; guard_depth = sx.guard_depth + 1; in_tail = false } in
      let w = C.s (C.While (C.Call (C.Arrow (C.Id gv, "next"), [ C.Id v.cname_ ]), loop_flags lp (lblock fx inner b))) in
      let has_return, _, _ = escapes b ~in_loop:true in
      let after =
        [ check_stmt fx sx ]
        @ (if has_return then (fx.need_returning <- true; [ when_ (C.Id fx.returning_name) (return_exit fx sx) ]) else [])
      in
      comment :: mark (pre
        @ [ decl;
            C.s ~src:s.id (C.TryGuard ([ w ], [], None, Some [ C.s (C.ExprS (C.Call (C.Id "snakehead::close_generator", [ C.Id gv ]))) ])) ]
        @ after)
    end
  end

(* yield from g, and await of a coroutine: g runs inside this generator, its values handed
   on, what this one is sent or thrown passed to it; its return value is the statement's. *)
and ldelegate fx sx (s : stmt) (x : expr) (v : var option) ~what =
  let src = Some s.id in
  let mark = List.map (fun (y : C.stmt) -> if y.src = None then { y with C.src } else y) in
  let g = match fx.gen with Some g -> g | None -> error s.sloc "yield from or await inside a finally clause is not supported yet" in
  let x, ty = match direct_gen x with Some (f, x') -> (x', func_cpp f ^ "*") | None -> (x, cty x.ty) in
  let pre, cx = match x.e with Call (c, a, o) -> lcall fx sx ~top:true x c a o | _ -> lexpr fx sx x in
  let sub = fresh fx what in
  add_member fx g.shared.regions (C.MField (ty, sub, C.Eq (C.Id "nullptr")));
  g.next_state <- g.next_state + 1;
  let k = g.next_state in
  (* what this generator was sent goes on to the inner one *)
  let pass = match x.ty with
    | TGen (_, sty, _) when g.shared.sends && sty <> TNone ->
      [ C.s (C.ExprS (C.Bin ("=", C.Arrow (C.Id sub, "sent"), C.Id "sent"))); C.s (C.ExprS (C.Bin ("=", C.Id "sent", C.Braced (None, [])))) ]
    | _ -> [] in
  let result = match v with
    | Some v -> [ C.s (C.ExprS (C.Bin ("=", C.Id v.cname_, C.Arrow (C.Id sub, "returned")))) ]
    | None -> [] in
  C.s (C.Comment (stmt_comment fx.src s.sloc))
  :: mark (pre @ [ C.s (C.ExprS (C.Bin ("=", C.Id sub, cx))) ])
  @ [ C.s (C.Case (Printf.sprintf "case %d:;" k)) ]
  @ mark (pass
          @ [ C.s (C.If (C.Call (C.Id "snakehead::delegate", [ C.Id sub; C.Id "out" ]),
                         [ C.s (C.ExprS (C.Bin ("=", C.Id g.state_var, C.Id (string_of_int k)))); C.s (C.Return (Some (C.Id "true"))) ], []));
              check_stmt fx sx ]
          @ result)

(* A generator that closing can make run code: a finally, an `except BaseException`
   or a with around a yield, or a loop over such a generator with a yield in it. *)
and gen_closes (f : func) =
  let seen = Hashtbl.create 4 in
  let rec closes (f : func) =
    f.generator <> None && not (Hashtbl.mem seen (func_key f))
    && (Hashtbl.replace seen (func_key f) (); List.exists region (all_stmts f.body))
  and region (s : stmt) =
    match s.s with
    | Try (b, hs, o, fin) ->
      (fin <> [] || List.exists (fun h -> h.htype.cbuiltin && List.mem h.htype.cname [ "BaseException"; "GeneratorExit" ]) hs)
      && List.exists has_yield (b :: o :: fin :: List.map (fun h -> h.hbody) hs)
    | With (_, _, _, _, b) -> has_yield b
    | ForIter (_, g, b) -> has_yield b && (match direct_gen g with Some (f, _) -> closes f | None -> true)
    | YieldFrom (g, _) | Await (({ ty = TCoro _; _ } as g), _) -> (match direct_gen g with Some (f, _) -> closes f | None -> true)
    | _ -> false
  in
  closes f

and all_stmts (b : stmt list) = List.concat_map (fun (s : stmt) -> s :: List.concat_map all_stmts (An.blocks_of s)) b

and has_yield (b : stmt list) =
  List.exists (fun (s : stmt) -> match s.s with Yield _ | YieldFrom _ | Await _ -> true | _ -> false) (all_stmts b)

(* -- regions of a generator ----------------------------------------------------------

   A try, a with, or a for loop over a generator that closes, with a yield inside, is a
   region. Its body is a machine of its own: the member function body_k, with its own
   state tstate_k, false when the body has ended (normally, by return, break or continue,
   which set a flag, or with an exception pending). The enclosing machine resumes it, under
   snakehead::cleanup_on_fault where a fault must run a cleanup (the finally, __exit__, the
   inner generator's close()), and acts after it on how the body ended. Regions nest:
   body_k may resume body_j. Clauses with yields (except, else, finally) are code of the
   enclosing machine; a try with both except clauses and a finally is a try/finally around
   a try/except. *)

and next_region fx =
  let sh = (Option.get fx.gen).shared in
  sh.regions <- sh.regions + 1;
  sh.regions

and add_member fx k ?(machine = false) (m : C.member) =
  let sh = (Option.get fx.gen).shared in
  sh.members <- sh.members @ [ (k, m, machine) ]

(* fx with another generator machine, or none; the flags it sets go back to fx. *)
and in_ctx fx (fx' : fctx) f =
  let r = f fx' in
  if fx'.need_returning then fx.need_returning <- true;
  if fx'.need_result then fx.need_result <- true;
  r

(* A member function of the generator running code without suspending (the finally a
   fault's cleanup runs): the locals are fields already. *)
and field_ctx fx =
  let decisions = Hashtbl.create 4 in
  Hashtbl.iter (fun v d -> match d with An.Param _ -> Hashtbl.replace decisions v d | _ -> ()) fx.place.decisions;
  { fx with gen = None; place = { fx.place with An.decisions }; ret = TNone; is_exit = false }

(* Region k: its body (lowered by [lower_body] in its own machine) becomes body_k, and the
   enclosing machine resumes it here (cleanup_on_fault running [on_fault] if a fault
   unwinds it). *)
and region_resume fx sx (s : stmt) k ~what ?on_fault (lower_body : fctx -> sctx -> C.stmt list) : C.stmt list =
  let g = Option.get fx.gen in
  let fn = Printf.sprintf "body_%d" k and tstate = Printf.sprintf "tstate_%d" k in
  let sub = { next_state = 0; state_var = tstate; exit_value = "0"; top = false; shared = g.shared } in
  let sx_body = { in_lambda = false; loop = sx.loop; crossed = sx.loop <> None; guard_depth = 0; in_tail = false } in
  let body = in_ctx fx { fx with gen = Some sub } (fun fx' -> lower_body fx' sx_body) in
  add_member fx k (C.MField ("int", tstate, C.Eq (C.Id "0")));
  add_member fx k ~machine:true
    (C.MFunc { comment = [ Printf.sprintf "L%d: %s the body, to its next yield (false when it ends)" s.sloc.line what ];
               ret = "bool"; name = fn; params = [ g.shared.elt_ty ^ "& out" ]; qual = ""; inits = []; prefix = ""; fsrc = None;
               body = [ C.s (C.Switch (C.Id tstate, C.s (C.Case "case 0:") :: body));
                        C.s (C.ExprS (C.Bin ("=", C.Id tstate, C.Id "0")));
                        C.s (C.Return (Some (C.Id "false"))) ] });
  g.next_state <- g.next_state + 1;
  let kk = g.next_state in
  let call = Printf.sprintf "%s(out)" fn in
  let cond = match on_fault with
    | None -> C.Id call
    | Some cleanup -> C.Call (C.Id "snakehead::cleanup_on_fault", [ C.Id (Printf.sprintf "[&] { return %s; }" call); C.Id (Printf.sprintf "[&] { %s; }" cleanup) ])
  in
  [ C.s (C.Case (Printf.sprintf "case %d:;" kk));
    { C.st = C.If (cond, [ C.s (C.ExprS (C.Bin ("=", C.Id g.state_var, C.Id (string_of_int kk)))); C.s (C.Return (Some (C.Id "true"))) ], []);
      src = Some s.id } ]

(* After a region whose body [b] (the part in body_k) may have left by return, break or
   continue: act on the flag it set. *)
and after_jumps fx sx (b : stmt list) : C.stmt list =
  let has_return, has_break, has_cont = escapes b ~in_loop:false in
  (if has_return then (fx.need_returning <- true; [ when_ (C.Id fx.returning_name) (return_exit fx sx) ]) else [])
  @ (match sx.loop with
      | Some lp -> (if has_break then Option.to_list (Option.map (fun f -> loop_exit fx sx f ~brk:true) lp.break_flag) else [])
                   @ (if has_cont then Option.to_list (Option.map (fun f -> loop_exit fx sx f ~brk:false) lp.cont_flag) else [])
      | None -> [])

(* if (flag) break; (or continue), or leave this lambda or machine where it lies between
   here and the loop *)
and loop_exit fx sx flag ~brk =
  if sx.crossed then when_ (C.Id flag) (exit_stmt fx sx)
  else C.s (C.Check (C.Id flag, C.s (if brk then C.Break else C.Continue)))

(* The flags a jump out of [b] sets: the else clause runs only when none is set. *)
and jump_flags fx sx (b : stmt list) =
  let r, brk, cnt = escapes b ~in_loop:false in
  (if r then (fx.need_returning <- true; [ fx.returning_name ]) else [])
  @ (match sx.loop with
      | Some lp -> (if brk then Option.to_list lp.break_flag else []) @ (if cnt then Option.to_list lp.cont_flag else [])
      | None -> [])

(* An except clause taking an exception: a return, break or continue the try's body [b]
   had flagged was cancelled by it (a finally raised on the way out), so its flags are
   cleared. *)
and cancel_jumps fx sx (b : stmt list) =
  List.map (fun f -> C.s (C.ExprS (C.Bin ("=", C.Id f, C.Id "false")))) (jump_flags fx sx b)

and header_comment_of fx (s : stmt) = C.s (C.Comment [ List.hd (stmt_comment fx.src s.sloc) ])

and lgen_try fx sx (s : stmt) (b : stmt list) hs o (f : stmt list) =
  if f = [] then lgen_except fx sx s b hs o ~comment:true
  else if hs = [] && o = [] then lgen_finally fx sx s b f (fun fx' sx' -> lblock fx' sx' b)
  else begin
    let inner = { s with s = Try (b, hs, o, []) } in
    let lower_inner fx' sx' =
      if List.exists has_yield (b :: o :: List.map (fun h -> h.hbody) hs) then lgen_except fx' sx' inner b hs o ~comment:false
      else lstmt fx' sx' inner in
    lgen_finally fx sx s [ inner ] f lower_inner
  end

(* try/except/else with a yield: the body is region k; the clauses are code of this
   machine, run on the exception the body left pending (an except clause matching it
   takes it, otherwise it goes on), or else when the body ran to its end. *)
and lgen_except fx sx (s : stmt) (b : stmt list) hs o ~comment =
  let k = next_region fx in
  let resume = region_resume fx sx s k ~what:"try (except):" (fun fx' sx' -> lblock fx' sx' b) in
  let handler (h : handler) =
    let t = match h.htype with c when c.cbuiltin -> "snakehead::" ^ c.cname | c -> cls_cpp c in
    let take = match h.hvar with
      | Some v -> C.ExprS (C.Bin ("=", C.Id v.cname_, C.Call (C.Id ("snakehead::take_raised<" ^ t ^ ">"), [])))
      | None -> C.ExprS (C.Call (C.Id "snakehead::take_raised", [])) in
    let head = Printf.sprintf "L%d: %s" h.hloc.line (String.trim (src_line fx.src h.hloc.line)) in
    (C.Call (C.Id ("snakehead::raised_is<" ^ t ^ ">"), []),
     C.s (C.Comment [ head ]) :: { C.st = take; src = Some s.id } :: cancel_jumps fx sx b @ lblock fx sx h.hbody)
  in
  let handlers = List.map handler hs in
  let otherwise =
    if o = [] then None
    else
      let flags = jump_flags fx sx b in
      let body = C.s (C.Comment [ "else:" ]) :: lblock fx sx o in
      Some (match flags with
          | [] -> body
          | f :: rest ->
            let none = List.fold_left (fun acc g -> C.Bin ("&&", acc, C.Un ("!", C.Id g))) (C.Un ("!", C.Id f)) rest in
            [ C.s (C.If (none, body, [])) ])
  in
  let rec chain = function
    | [] -> [ { C.st = C.If (raised, exit_stmt fx sx, Option.value otherwise ~default:[]); src = Some s.id } ]
    | (c, body) :: rest -> [ { C.st = C.If (c, body, chain rest); src = Some s.id } ]
  in
  (if comment then [ header_comment_of fx s ] else [])
  @ resume @ chain handlers @ after_jumps fx sx b

(* try/finally with a yield: the body is region k, resumed under cleanup_on_fault so that
   a fault runs the finally (finally_k, where a yield does not suspend). When the body has
   ended, the exception it left pending is held while the finally runs as code of this
   machine (finally_k() when it has no yield), then pending again. *)
and lgen_finally fx sx (s : stmt) (b : stmt list) (f : stmt list) lower_body =
  let k = next_region fx in
  let fin = Printf.sprintf "finally_%d" k and held = Printf.sprintf "held_%d" k in
  let resume = region_resume fx sx s k ~what:"try (finally):" ~on_fault:(fin ^ "()") lower_body in
  let fbody = in_ctx fx (field_ctx fx) (fun fx' -> lblock fx' { sx with in_lambda = false; loop = None; crossed = false } f) in
  add_member fx k (C.MField ("snakehead::BaseException*", held, C.Eq (C.Id "nullptr")));
  add_member fx k (C.MFunc { comment = [ Printf.sprintf "L%d: finally: (when a fault unwinds the try%s)" s.sloc.line
                                           (if has_yield f then ", without suspending at its yields" else "") ];
                             ret = "void"; name = fin; params = []; qual = ""; inits = []; prefix = ""; fsrc = None; body = fbody });
  let src = Some s.id in
  let run_finally =
    if has_yield f then C.s (C.Comment [ "finally:" ]) :: lblock fx sx f
    else [ { C.st = C.ExprS (C.Call (C.Id fin, [])); src } ] in
  [ header_comment_of fx s ] @ resume
  @ [ { C.st = C.ExprS (C.Bin ("=", C.Id held, C.Call (C.Id "snakehead::take_raised", []))); src } ]
  @ run_finally
  @ [ { (when_ (C.Call (C.Id "snakehead::after_finally", [ C.Id held ])) (exit_stmt fx sx)) with src } ]
  @ after_jumps fx sx b

(* with around a yield: the manager is a field (with_k); its body is region k, resumed
   under cleanup_on_fault so that a fault calls __exit__(nullptr). When the body has
   ended, exit_with gives __exit__ the exception it left pending, which it may suppress. *)
and lgen_with fx sx (s : stmt) (m : expr) (v : var option) (enter : meth) (exit_ : meth) (b : stmt list) =
  let k = next_region fx in
  let mgr = Printf.sprintf "with_%d" k in
  add_member fx k (C.MField (cty m.ty, mgr, C.NoInit));
  let pre, cm = lexpr fx sx m in
  let src = Some s.id in
  let call_enter = C.Call (C.Arrow (C.Id mgr, "enter_"), []) in
  let enter_stmt = match v with
    | Some v -> C.ExprS (C.Bin ("=", C.Id v.cname_, call_enter))
    | None -> C.ExprS call_enter in
  let resume = region_resume fx sx s k ~what:"with:" ~on_fault:(mgr ^ "->exit_(nullptr)") (fun fx' sx' -> lblock fx' sx' b) in
  let mark = List.map (fun (x : C.stmt) -> if x.src = None then { x with C.src } else x) in
  (* __exit__ suppressing what a finally raised cancels the jump the finally interrupted *)
  let cancel = if exit_.msig.ret = TBool then cancel_jumps fx sx b else [] in
  let flag = if cancel = [] then None else Some (fresh fx "suppressed") in
  let exit_call = match flag with
    | None -> C.Call (C.Id "snakehead::exit_with", [ C.Id mgr ])
    | Some f -> C.Call (C.Id "snakehead::exit_with", [ C.Id mgr; C.Id f ]) in
  let flag_decl = match flag with Some f -> [ C.s ~src:s.id (C.Decl ("bool", f, C.Eq (C.Id "false"))) ] | None -> [] in
  let cancel_stmts = match flag with Some f -> [ { (when_ (C.Id f) cancel) with src } ] | None -> [] in
  [ header_comment_of fx s ]
  @ mark (pre @ [ C.s (C.ExprS (C.Bin ("=", C.Id mgr, cm))); C.s enter_stmt ] @ (if enter.mraises <> [] then [ check_stmt fx sx ] else []))
  @ resume
  @ flag_decl
  @ [ { (when_ exit_call (exit_stmt fx sx)) with src } ]
  @ cancel_stmts
  @ after_jumps fx sx b

(* for over a generator that closes, with a yield in the loop: the loop is region k,
   resumed under cleanup_on_fault so that a fault closes the inner generator; when the loop
   has ended it is closed too (nothing happens if it finished), as CPython drops it. *)
and lgen_for_closing fx sx (s : stmt) (v : var) (g : expr) (b : stmt list) =
  let fn = iterated g in
  let k = next_region fx in
  let pre, cg = match g.e with Call (c, a, o) -> lcall fx sx ~top:true g c a o | _ -> lexpr fx sx g in
  let gv = fresh fx fn.name in
  add_member fx k (C.MField (func_cpp fn ^ "*", gv, C.NoInit));
  let lower_body fx' sx' =
    let lp = { break_flag = None; cont_flag = None } in
    let sx'' = { sx' with loop = Some lp; crossed = false } in
    let body = loop_flags lp (lblock fx' sx'' b) in
    C.s (C.While (C.Call (C.Arrow (C.Id gv, "next"), [ C.Id v.cname_ ]), body))
    :: (if fn.raises <> [] then [ check_stmt fx' sx' ] else [])
  in
  let src = Some s.id in
  let resume = region_resume fx sx s k ~what:"for:" ~on_fault:("snakehead::close_generator(" ^ gv ^ ")") lower_body in
  let mark = List.map (fun (x : C.stmt) -> if x.src = None then { x with C.src } else x) in
  [ header_comment_of fx s ]
  @ mark (pre @ [ C.s (C.ExprS (C.Bin ("=", C.Id gv, cg))) ])
  @ resume
  @ mark ([ C.s (C.ExprS (C.Call (C.Id "snakehead::close_generator", [ C.Id gv ]))) ]
          @ (if Semantic.Effects.stmt_raises s <> [] then [ check_stmt fx sx ] else []))
  @ after_jumps fx sx [ s ]

(* x op= v, keeping Python's order: the target is read before the value is
   evaluated, which matters when the value writes the heap. *)
and aug fx sx (s : stmt) (target : C.expr) (target_h : expr) op (x : expr) pre_target split =
  let pre_v, cx =
    match x.e with
    | Call (c, args, order) when raises_call x ->
      let pre, cx = lcall fx sx ~top:true x c args order in
      let t = fresh fx (callee_name c) in
      Hashtbl.replace fx.temps t ();
      (pre @ [ C.s (C.Decl (cty x.ty, t, C.Eq cx)); check_stmt fx sx ], C.Id t)
    | _ -> lexpr fx sx x
  in
  let reorder = aug_reorder target_h x in
  let float = target_h.ty = TFloat in
  let combine a b =
    match op with
    | Syntax.Ast.FloorDiv when float -> C.Call (C.Id "snakehead::floordiv", [ a; b ])
    | Syntax.Ast.FloorDiv -> C.Call (C.Id "snakehead::floordiv", [ a; C.Call (C.Id "snakehead::Int", [ b ]) ])
    | Mod when float -> C.Call (C.Id "snakehead::mod", [ a; b ])
    | Mod -> C.Bin ("%", a, b)
    | Pow when float -> C.Call (C.Id "snakehead::fpow", [ a; b ])
    | Pow -> C.Call (C.Id "snakehead::ipow", [ a; b ])
    | LShift -> C.Call (C.Id "snakehead::lshift", [ a; C.Call (C.Id "snakehead::Int", [ b ]) ])
    | RShift -> C.Call (C.Id "snakehead::rshift", [ a; C.Call (C.Id "snakehead::Int", [ b ]) ])
    | BitAnd | BitOr | BitXor -> C.Bin (binop_text op, a, C.Call (C.Id "snakehead::Int", [ b ]))
    | _ -> C.Bin (binop_text op, a, b)
  in
  if reorder then begin
    let old = fresh fx "old" in
    split (pre_target @ [ C.s (C.Decl (cty target_h.ty, old, C.Eq target)) ] @ pre_v)
      [ C.s (C.ExprS (C.Bin ("=", target, combine (C.Id old) cx))) ]
  end else begin
    match op with
    | Syntax.Ast.Div when not (Semantic.Effects.nonzero x) ->
      split (pre_target @ pre_v) [ C.s (C.ExprS (C.Bin ("=", target, C.Call (C.Id "snakehead::div", [ target; cx ])))) ]
    | Syntax.Ast.Add | Sub | Mult | Div when not (op = Div && target_h.ty = TInt) ->
      split (pre_target @ pre_v) [ C.s (C.ExprS (C.Bin (binop_text op ^ "=", target, cx))) ]
    | _ -> split (pre_target @ pre_v) [ C.s (C.ExprS (C.Bin ("=", target, combine target cx))) ]
  end

(* Python reads the target before it evaluates the value: read it first where
   the value could change it (it writes the heap) or where reading the target can
   fault after the value has had effects. *)
and aug_reorder (target_h : expr) (x : expr) =
  let level = An.expr_level x in
  (level = An.Heap && not (An.stable target_h))
  || (level <> An.Pure && (match target_h.e with Index _ -> true | _ -> false))

(* The target appears twice in the C++ (`t = t // v`, or read first). *)
and aug_twice op (target_h : expr) (x : expr) =
  (match op with Syntax.Ast.Add | Sub | Mult | Div -> false | _ -> true) || aug_reorder target_h x

(* An operand evaluated once, into a temporary unless it is stable. *)
and once fx (h : expr) k (c : C.expr) =
  if An.stable h then ([], c)
  else begin
    let t = fresh fx "target" in
    Hashtbl.replace fx.temps t ();
    ([ C.s (C.Decl (temp_ty h k, t, C.Eq c)) ], C.Id t)
  end

and lblock fx sx (b : stmt list) = List.concat_map (lstmt fx sx) b

(* Declarations placed before a statement (locals used across blocks). *)
and before_decls fx (s : stmt) =
  if fx.gen <> None then []
  else
    Hashtbl.fold (fun vid d acc ->
        match d with
        | An.Before id when id = s.id -> vid :: acc
        | _ -> acc) fx.place.decisions []
    |> List.sort compare
    |> List.filter_map (fun vid -> Hashtbl.find_opt var_table vid)
    |> List.filter (fun (v : var) -> not v.boxed)   (* its cell is made first in the body *)
    |> List.map (fun v -> C.s (C.Decl (var_ty v, v.cname_, C.NoInit)))

and var_table : (int, var) Hashtbl.t = Hashtbl.create 64

and loop_flags lp body =
  let flag f = C.s (C.Decl ("bool", f, C.Eq (C.Id "false"))) in
  (match lp.break_flag with Some f -> [ flag f ] | None -> [])
  @ (match lp.cont_flag with Some f -> [ flag f ] | None -> [])
  @ body

and lfor_range fx sx (s : stmt) v start stop step b =
  let lp = { break_flag = None; cont_flag = None } in
  let sx' = { sx with loop = Some lp; crossed = false } in
  let raw = Hashtbl.mem fx.place.raw_loops s.id in
  let proven = match (start.e, stop.e) with
    | Int n, Call (Builtin Len, [ { e = Local xs; _ } ], _) when n >= 0L && raw && step = 1L && An.stop_is_stable stop b -> Some xs
    | _ -> None
  in
  let saved = !proven_ranges in
  (match proven with Some xs -> proven_ranges := (v, xs) :: saved | None -> ());
  let body = loop_flags lp (lblock fx sx' b) in
  proven_ranges := saved;
  let pre_a, ca, ka = lexpr_k fx sx start in
  (* the counter is a std::int64_t: a snakehead::Int start gives its value (no implicit conversion back) *)
  let ca = if ka = KInt then C.Call (C.Dot (ca, "value"), []) else ca in
  let pre_b, cb, kb = lexpr_k fx sx stop in
  let stop_pre, ca, cb =
    if An.stop_is_stable stop b then ([], ca, cb)
    else begin
      (* in a generator these temporaries become fields *)
      (* the stop is evaluated once, before the loop; so is the start, which Python evaluates first *)
      let start_pre, ca =
        if An.stable start then ([], ca)
        else begin
          let t = fresh fx (v.cname_ ^ "_start") in
          ([ C.s (C.Decl ("std::int64_t", t, C.Eq ca)) ], C.Id t)
        end
      in
      let t = fresh fx (v.cname_ ^ "_stop") in
      (start_pre @ [ C.s (C.Decl (temp_ty stop kb, t, C.Eq cb)) ], ca, C.Id t)
    end
  in
  let e = Cppgen.Emit.expr in
  let cmp = if step > 0L then "<" else ">" in
  (* a step other than 1 or -1 could carry the counter past the 64-bit range when
     the stop is near it: plain `i += step` where the stop is known to be far from
     it (a constant, a length), a checked step (an overflow fault, as for any int)
     elsewhere *)
  let far =
    match (stop.e, Semantic.Check.const_value stop) with
    | _, Some v -> if step > 0L then Int64.compare v (Int64.sub Int64.max_int step) <= 0 else Int64.compare v (Int64.sub Int64.min_int step) >= 0
    | Call (Builtin Len, _, _), _ -> true
    | _ -> false
  in
  let incr n =
    let lit v = C.Id (Int64.to_string v) in
    if step = 1L then C.Post ("++", C.Id n)
    else if step = -1L then C.Post ("--", C.Id n)
    else if far then (if step > 0L then C.Bin ("+=", C.Id n, lit step) else C.Bin ("-=", C.Id n, lit (Int64.neg step)))
    else C.Bin ("=", C.Id n, C.Call (C.Dot (C.Bin ("+", C.Call (C.Id "snakehead::Int", [ C.Id n ]), lit step), "value"), []))
  in
  let head ~ty n = { C.ftype = ty; fvar = n; fstart = ca; fcond = C.Bin (cmp, C.Id n, cb); fstep = incr n } in
  need "cstdint";
  if raw then begin
    let ty = if fx.gen <> None then None else Some "std::int64_t" in   (* a generator's counter is a field *)
    let out = stop_pre @ [ C.s (C.For (head ~ty v.cname_, body)) ] in
    let pre = pre_a @ pre_b in
    (if pre <> [] || stop_pre <> [] then C.s (C.Comment (stmt_comment fx.src s.sloc)) :: [] else [])
    @ List.map (fun (x : C.stmt) -> if x.src = None then { x with C.src = Some s.id } else x) (pre @ out)
  end else begin
    let counter = fresh fx (v.cname_ ^ "_i") in
    let set =
      if Hashtbl.find_opt fx.place.decisions v.vid = Some (An.Header s.id) && fx.gen = None
      then C.s (C.Decl ("snakehead::Int", v.cname_, C.Eq (C.Id counter)))
      else C.s (C.ExprS (C.Bin ("=", C.Id v.cname_, C.Id counter)))
    in
    (* a generator's counter is a field (declared here, hoisted) *)
    let counter_decl, ty =
      if fx.gen <> None then ([ C.s (C.Decl ("std::int64_t", counter, C.NoInit)) ], None) else ([], Some "std::int64_t") in
    List.map (fun (x : C.stmt) -> if x.src = None then { x with C.src = Some s.id } else x)
      (pre_a @ pre_b @ stop_pre @ counter_decl @ [ C.s (C.For (head ~ty counter, set :: body)) ])
  end

and lreturn fx sx (s : stmt) (x : expr option) split =
  match (fx.gen, x) with
  | Some _, Some v ->
    (* a generator's return value (yield from, await read it): kept in `returned` *)
    let pre, cv = lexpr fx sx v in
    split (pre @ [ C.s (C.ExprS (C.Bin ("=", C.Id "returned", cv))) ]) [] @ lreturn fx sx s None split
  | _ ->
  match fx.gen with
  | Some g when not sx.in_lambda ->
    if g.top then gen_finish (Some s.id)
    else begin
      (* in a region's body: the code after the region acts on the flag *)
      fx.need_returning <- true;
      List.map (fun (x : C.stmt) -> { x with C.src = Some s.id })
        (C.s (C.ExprS (C.Bin ("=", C.Id fx.returning_name, C.Id "true"))) :: exit_stmt fx sx)
    end
  | _ ->
  if not sx.in_lambda then begin
    match x with
    | None -> [ C.s ~src:s.id (C.Return (if fx.is_exit then Some (C.Id "false") else None)) ]
    | Some x ->
      let pre, init =
        match x.e with
        | Call (Ctor c, _, _) when c.value -> (
          let pre, i = lvalue_init fx sx x ~decl:true in
          match i with C.Brace xs -> (pre, C.Braced (None, xs)) | C.Eq e -> (pre, e) | C.NoInit -> (pre, C.Id ""))
        | TupleLit _ -> (
          let pre, e = lexpr fx sx x in
          match e with C.Braced (_, xs) -> (pre, C.Braced (None, xs)) | e -> (pre, e))
        | Call (c, a, o) -> lcall fx sx ~top:true x c a o
        | _ -> lexpr fx sx x
      in
      split pre [ C.s (C.Return (Some init)) ]
  end else begin
    (* inside a guard's lambda: keep the value, leave the lambda *)
    let pre, value = match x with
      | None -> ([], None)
      | Some x -> let p, e = lexpr fx sx x in (p, Some e)
    in
    let set_result = match value with
      | Some v -> fx.need_result <- true; [ C.s (C.ExprS (C.Bin ("=", C.Id fx.result_name, v))) ]
      | None -> []
    in
    let set_flag = if sx.in_tail && sx.guard_depth = 1 then [] else (fx.need_returning <- true; [ C.s (C.ExprS (C.Bin ("=", C.Id fx.returning_name, C.Id "true"))) ]) in
    split pre (set_result @ set_flag @ [ C.s (C.Return None) ])
  end

(* try/except/else/finally and with: guards whose bodies are lambdas. *)
and lguard fx sx (s : stmt) =
  let is_tail = fx.tail_guard = Some s.id && (match s.s with Try (_, _, o, _) -> o = [] | _ -> true) in
  let inner = { sx with in_lambda = true; crossed = (sx.loop <> None); guard_depth = (if is_tail then 1 else sx.guard_depth + 1);
                        in_tail = (is_tail || sx.in_tail) } in
  let has_return, has_break, has_cont = escapes [ s ] ~in_loop:false in
  let body_of b = drop_trailing_return (lblock fx inner b) in
  let guard, pre =
    match s.s with
    | Try (b, hs, o, f) ->
      let body = body_of b in
      (* a tail guard returns after it anyway: its return flag needs no clearing *)
      let cancel = if is_tail then [] else cancel_jumps fx sx b in
      let excepts = List.map (fun h ->
          let t = match h.htype with c when c.cbuiltin -> "snakehead::" ^ c.cname | c -> cls_cpp c in
          (t, Option.map (fun v -> v.cname_) h.hvar, cancel @ body_of h.hbody)) hs in
      (* `else` runs only when the body ran to its end: not after it left by
         return, break or continue (each of which set a flag in the body) *)
      let otherwise =
        if o = [] then None
        else begin
          let r, brk, cnt = escapes b ~in_loop:false in
          let flags =
            (if r then [ fx.returning_name ] else [])
            @ (match sx.loop with
                | Some lp -> (if brk then Option.to_list lp.break_flag else []) @ (if cnt then Option.to_list lp.cont_flag else [])
                | None -> [])
          in
          let skip = match flags with
            | [] -> []
            | f :: rest -> [ C.s (C.Check (List.fold_left (fun acc g -> C.Bin ("||", acc, C.Id g)) (C.Id f) (List.map (fun g -> g) rest), C.s (C.Return None))) ]
          in
          Some (skip @ body_of o)
        end
      in
      (C.s ~src:s.id (C.TryGuard (body, excepts, otherwise, (if f = [] then None else Some (body_of f)))), [])
    | With (m, v, enter, exit_, b) ->
      let pre, cm = lexpr fx sx m in
      let t = cty enter.msig.ret in
      let name = match v with
        | Some v -> (match Hashtbl.find_opt fx.place.decisions v.vid with
            | Some (An.Param id) when id = s.id -> Some v.cname_
            | _ -> error s.sloc "using the with target after the block is not supported yet")
        | None -> None
      in
      let body = body_of b in
      (* __exit__ suppressing what a finally raised cancels the jump the finally interrupted *)
      let suppressed = if exit_.msig.ret = TBool && not is_tail then cancel_jumps fx sx b else [] in
      (C.s ~src:s.id (C.WithGuard (cm, t, name, body, suppressed)), pre)
    | _ -> assert false
  in
  let escaping = Semantic.Effects.stmt_raises s <> [] in
  let after = ref [] in
  if escaping then after := !after @ [ check_stmt fx sx ];
  if has_return && not (is_tail && not sx.in_lambda) then begin
    fx.need_returning <- true;
    after := !after @ [ when_ (C.Id fx.returning_name) (return_exit fx sx) ]
  end;
  if is_tail && not sx.in_lambda then begin
    if fx.ret <> TNone then (fx.need_result <- true; after := !after @ [ C.s (C.Return (Some (C.Id fx.result_name))) ])
  end;
  (match sx.loop with
   | Some lp ->
     if has_break then (match lp.break_flag with Some f -> after := !after @ [ loop_exit fx sx f ~brk:true ] | None -> ());
     if has_cont then (match lp.cont_flag with Some f -> after := !after @ [ loop_exit fx sx f ~brk:false ] | None -> ())
   | None -> ());
  let pre = if pre <> [] then C.s (C.Comment (stmt_comment fx.src s.sloc)) :: pre else pre in
  List.map (fun (x : C.stmt) -> if x.src = None then { x with C.src = Some s.id } else x) (pre @ (guard :: !after))

and drop_trailing_return (b : C.stmt list) =
  match List.rev b with
  | { st = C.Return None; _ } :: rest -> List.rev rest
  | _ -> b

(* -- temporaries numbered in order of appearance ----------------------------------- *)

let () = lblock_ref := lblock

let rec map_expr f (e : C.expr) : C.expr =
  let m = map_expr f in
  match e with
  | C.Id s -> C.Id (f s)
  | C.Call (g, xs) -> C.Call (m g, List.map m xs)
  | C.Bin (op, a, b) -> C.Bin (op, m a, m b)
  | C.Un (op, a) -> C.Un (op, m a)
  | C.Dot (a, n) -> C.Dot (m a, n)
  | C.Arrow (a, n) -> C.Arrow (m a, n)
  | C.Index (a, b) -> C.Index (m a, m b)
  | C.Cond (a, b, c) -> C.Cond (m a, m b, m c)
  | C.Braced (t, xs) -> C.Braced (t, List.map m xs)
  | C.Post (op, a) -> C.Post (op, m a)

let rec map_stmt f (x : C.stmt) : C.stmt =
  let e = map_expr f and b = List.map (map_stmt f) in
  let init = function C.NoInit -> C.NoInit | C.Eq x -> C.Eq (e x) | C.Brace xs -> C.Brace (List.map e xs) in
  let st =
    match x.st with
    | C.Decl (t, n, i) -> C.Decl (t, f n, init i)
    | C.ExprS x -> C.ExprS (e x)
    | C.Return x -> C.Return (Option.map e x)
    | C.If (c, a, d) -> C.If (e c, b a, b d)
    | C.Check (c, s) -> C.Check (e c, map_stmt f s)
    | C.While (c, a) -> C.While (e c, b a)
    | C.For (h, a) -> C.For ({ h with fvar = f h.fvar; fstart = e h.fstart; fcond = e h.fcond; fstep = e h.fstep }, b a)
    | C.ForEach (t, n, r, a) -> C.ForEach (t, n, e r, b a)
    | C.Block a -> C.Block (b a)
    | C.Switch (c, a) -> C.Switch (e c, b a)
    | C.TryGuard (a, hs, o, fin) ->
      C.TryGuard (b a, List.map (fun (t, v, h) -> (t, v, b h)) hs, Option.map b o, Option.map b fin)
    | C.WithGuard (m, t, v, a, c) -> C.WithGuard (e m, t, v, b a, b c)
    | s -> s
  in
  { x with st }

let rec decl_names acc (xs : C.stmt list) =
  List.fold_left (fun acc (x : C.stmt) ->
      let acc = match x.st with C.Decl (_, n, _) -> n :: acc | _ -> acc in
      match x.st with
      | C.If (_, a, d) -> decl_names (decl_names acc a) d
      | C.While (_, a) | C.For (_, a) | C.ForEach (_, _, _, a) | C.Block a | C.Switch (_, a) -> decl_names acc a
      | C.TryGuard (a, hs, o, fin) ->
        let acc = decl_names acc a in
        let acc = List.fold_left (fun acc (_, _, h) -> decl_names acc h) acc hs in
        let acc = match o with Some o -> decl_names acc o | None -> acc in
        (match fin with Some f -> decl_names acc f | None -> acc)
      | C.WithGuard (_, _, _, a, c) -> decl_names (decl_names acc a) c
      | _ -> acc) acc xs

let renumber_temps fx (body : C.stmt list) =
  let order = List.rev (decl_names [] body) |> List.filter (fun n -> Hashtbl.mem fx.temps n) in
  let split n = match String.rindex_opt n '_' with
    | Some k when k > 0 && k < String.length n - 1 && String.for_all (fun c -> c >= '0' && c <= '9') (String.sub n (k + 1) (String.length n - k - 1)) ->
      Some (String.sub n 0 k, int_of_string (String.sub n (k + 1) (String.length n - k - 1)))
    | _ -> None in
  let by_base = Hashtbl.create 8 in
  List.iter (fun n -> match split n with
      | Some (b, k) -> Hashtbl.replace by_base b ((n, k) :: Option.value (Hashtbl.find_opt by_base b) ~default:[])
      | None -> ()) order;
  let mapping = Hashtbl.create 8 in
  Hashtbl.iter (fun b items ->
      let items = List.rev items in
      let nums = List.sort compare (List.map snd items) in
      List.iter2 (fun (n, _) k -> Hashtbl.replace mapping n (Printf.sprintf "%s_%d" b k)) items nums) by_base;
  if Hashtbl.length mapping = 0 then body
  else List.map (map_stmt (fun s -> Option.value (Hashtbl.find_opt mapping s) ~default:s)) body
