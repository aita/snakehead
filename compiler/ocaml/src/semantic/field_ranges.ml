(* SPDX-License-Identifier: MIT *)
(* The ranges of the int fields of classes, and of the int parameters and results of functions, over the whole program
   (docs/design/program-ranges.md): one whose every value is proven to be a small int (62 bits) is a std::int64_t in the C++. Not one that needs all 64: read as an
   int it would be a big one, made anew at each read, where the field as it was is read without an allocation. Read by the
   lowering alone.

   A field has two ranges. [held]: every value that is ever stored in it. [settled]: what it has wherever other code
   can look. In `self.x += self.v; if self.x > 500: self.x = 500` the first is past 500 for a moment and the second is
   not, and what the next call starts from is the second. So a body is walked statement by statement with the values
   that the fields of `self`, and of an object that a local names, have in it, and what they have is settled before
   anything that may see them: a call, a loop's turn, what may raise, a return. Another thread sees every value: with
   threads each store is settled at once.

   A counter (`self.n += 1`) has no such range, and some 2**54 steps to the end of the small ints are more than a program
   takes: it is held so too, with a test at each step that stops the program there (docs/differences.md).

   A parameter is stored into by each call of its function, a result by each return; both are settled at once. The calls
   are all known where the function is only ever called by its name ([called]).

   Every writer has to be known. [candidates] leaves out the fields that something but an assignment of the program
   writes, and the walk covers the assignments. *)
open Hir
module R = Ranges
module A = Syntax.Ast
module B = Syntax.Bigint

(* A field: its class's module, its class, its name *)
type key = string * string * string

module Keys = Map.Make (struct type t = key let compare = compare end)

(* What the program stores ints into: a field, a parameter (its function's key, its place among the parameters), a function's
   result. A method and those that override it share their places *)
type slot = Of_field of key | Param of string * int | Result of string

module Slots = Map.Make (struct type t = slot let compare = compare end)
module Vars = Map.Make (Int)

(* A field of an object that a body names: by `self` (-1), or by a local's id. Two names may be of one object *)
module Mine = Map.Make (struct type t = int * slot let compare = compare end)

type place = { settled : R.range; held : R.range }

(* What a parameter holds before a call of its function is seen: nothing *)
let nothing : R.range = { lo = PosInf; hi = NegInf; why = None }
let is_nothing (r : R.range) = R.bcmp r.lo r.hi > 0
let hull a b = if is_nothing a then b else if is_nothing b then a else R.hull a b

(* The fields proven, with their ranges; an int field that is neither here nor in [counters] may hold any int. Final from the end of [program]
   (after the program's rewrites and before the lowering); each key names the class that declares the field, a generic's
   own. Lifetime: one program *)
let proven : place Keys.t ref = ref Keys.empty

(* What a checker is given beside the table (docs/design/program-ranges.md, "For a checker"): every store of the program into a field of it. [what]: the
   values that the statement stores, a part of the field's [held]; of an `x.f += v` those of the sum *)
type store = { at : stmt; into : key; what : R.range }

(* Controls, for the tests of a checker: the field whose [held] says one less at its upper end than was proven, and the
   statement, by its id, whose store the walk does not see. No program is to be compiled with one *)
let narrowed : key option ref = ref None
let overlooked : int option ref = ref None

(* The fields that only count: each store is a constant, or += or -= of a small one. No range is proven of them: the
   program stops where one leaves the small ints (snakehead::counted), so that is the range they have *)
let counters : R.range Keys.t ref = ref Keys.empty

(* The parameters and the results proven. Final as [proven] is *)
let calls : place Slots.t ref = ref Slots.empty

let key (c : cls) (f : field) : key option =
  Option.map (fun (g : cls) -> (g.cmod, g.cname, f.fname)) (field_owner c f.fname)

let find known (c : cls) (f : field) = if Keys.is_empty known || f.fty <> TInt then None else Option.bind (key c f) (fun k -> Keys.find_opt k known)

let is_counter c f = find !counters c f <> None

(* The range of every value of the field, where it is held as a machine integer *)
let range (c : cls) (f : field) : R.range option =
  let r = match find !proven c f with Some p -> Some p.held | None -> find !counters c f in
  Facts.note "field-range" (c.cmod ^ "." ^ c.cname ^ "." ^ f.fname) (fun () ->
      match r with Some r -> R.show_bound r.lo ^ " " ^ R.show_bound r.hi | None -> "");
  r

let is_machine c f = range c f <> None

(* A parameter's range, where it is held so (Hir.var.raw) *)
let given_ranges : (int, R.range) Hashtbl.t = Hashtbl.create 64
let given (v : var) = Hashtbl.find_opt given_ranges v.vid

(* -- the fields whose every writer is an assignment ------------------------------------ *)

let bodies (p : program) : (param list * stmt list) list =
  let func (f : func) = (f.fsig.params, f.body) :: List.map (fun (_, (g : func)) -> (g.fsig.params, g.body)) f.mono in
  let meth (m : meth) = (m.msig.params, m.mbody) :: List.map (fun (_, (g : meth)) -> (g.msig.params, g.mbody)) m.mmono in
  let funcs = program_funcs p in
  (* (the entry may be one of them) *)
  let mains = List.filter_map (fun (m : module_) -> match m.main with Some f when not (List.memq f funcs) -> Some f | _ -> None) p.modules in
  List.filter (fun (_, b) -> b <> []) (List.concat_map func (funcs @ mains) @ List.concat_map meth (program_meths p))

let mentions text part =
  let n = String.length part in
  let rec at i = i + n <= String.length text && (String.sub text i n = part || at (i + 1)) in
  at 0

exception Any_field

(* The names of the attributes that dynamic code stores; Any_field where the name is known only when it runs *)
let stored_by_name bodies =
  let names = Hashtbl.create 16 in
  let expr (x : expr) = match x.e with
    | Call (Builtin { bk = Reflect _; _ }, _, _) -> raise Any_field
    | Call (Builtin { bk = Dyn spec; _ }, _, _) ->
      if String.starts_with ~prefix:"setattr:" spec then Hashtbl.replace names (String.sub spec 8 (String.length spec - 8)) "dynamic code stores into an attribute of the name"
      else if List.exists (mentions spec) [ "setattr"; "__dict__"; "vars"; "exec"; "eval" ] then raise Any_field
    | _ -> () in
  List.iter (fun (_, b) -> List.iter (iter_stmt (fun s -> List.iter (iter_expr expr) (stmt_exprs s))) b) bodies;
  names

let rec below (c : cls) = List.concat_map (fun d -> d :: below d) c.subclasses

(* Each int field that a class of the program declares: what it holds before the first store (zero, which the member
   holds from the start, and the default), or why something but an assignment may write it *)
let fields (p : program) bodies : (key * (R.range, string) result) list =
  let classes = program_classes p in
  let named = match stored_by_name bodies with
    | exception Any_field -> None
    | named ->
      List.iter (fun (c : cls) -> if is_protocol c then List.iter (fun (f : field) -> Hashtbl.replace named f.fname "a Protocol has an attribute of the name") c.fields) classes;
      Some named in
  let kind (c : cls) =
    if Stdmods.is_std_module c.cmod then Some "a class of the standard library"
    else if c.cbuiltin || c.chost <> None then Some "a class of the host's, or a built-in one"
    else if c.dataclass then Some "its __init__ is generated: a dataclass or a NamedTuple"
    else if c.value then Some "a class held by value"
    else if c.tparams <> [] || c.targs <> [] || c.origin <> None then Some "a generic class"
    else if c.ckind <> CKPlain then Some "not an ordinary class"
    else if List.exists (fun (b : cls) -> b.chost <> None || b.cbuiltin) (strict_ancestors c) then Some "below a class of the host's or a built-in one"
    else None in
  let declares name (c : cls) = List.exists (fun (f : field) -> f.fname = name) (generic_of c).fields
                                || List.exists (fun (f : field) -> f.fname = name) (generic_of c).dfields in
  List.concat_map (fun (c : cls) ->
      let kind = kind c in
      let kin = lazy (strict_ancestors c @ below c) in
      List.filter_map (fun (f : field) ->
          let first () = match f.fdefault with
            | None -> Ok (R.point B.zero)
            | Some d -> match Types.const_big d with Some n -> Ok (R.hull (R.point B.zero) (R.point n)) | None -> Error "a default that is no constant" in
          if f.fty <> TInt then None
          else Some ((c.cmod, c.cname, f.fname), match (kind, named) with
            | Some why, _ -> Error why
            | None, None -> Error "a setattr of a computed name, vars() or __dict__ in the program"
            | None, Some named -> (
              match Hashtbl.find_opt named f.fname with
              | Some why -> Error why
              | None ->
                if is_instance_attribute c f.fname || is_defaultable c f.fname then Error "a value of the class itself, which an object's own hides"
                else if List.exists (declares f.fname) (Lazy.force kin) then Error "a class above or below declares the name too"
                else first ()))) c.fields) classes

(* -- the functions whose every call is known ---------------------------------------------- *)

(* The places of the callee's parameters and result: its key, its parameters, and how many arguments come before theirs
   (the receiver). Lifetime: one run of [program] *)
let functions : (string, param list) Hashtbl.t = Hashtbl.create 64   (* those whose every call is known *)
let families : (string, string) Hashtbl.t = Hashtbl.create 64        (* a method's key: its family's *)
let owners : (stmt list * string) list ref = ref []

let cls_key (c : cls) = c.cmod ^ "." ^ c.cname
let family (m : meth) = let k = meth_key { m with mcls = generic_of m.mcls } in Option.value (Hashtbl.find_opt families k) ~default:k

let callee (c : callee) =
  let known k skip = if Hashtbl.mem functions k then Some (k, Hashtbl.find functions k, skip) else None in
  match c with
  | Func f -> known (func_key f) 0
  | Method m | Super m -> known (family m) 1
  | Ctor (c, _) -> Option.bind (find_method c "__init__") (fun m -> known (family m) 0)
  | Generic _ | GenericMethod _ | Builtin _ -> None

let owner body = Option.map (fun k -> (k, Hashtbl.find functions k)) (List.assq_opt body !owners)

(* What the program does with functions beside calling them by name: the keys of those it mentions as values, the names
   by which dynamic code asks for a method, and whether it asks for any *)
type mentions = { values : (string, unit) Hashtbl.t; classes : (string, unit) Hashtbl.t; names : (string, unit) Hashtbl.t;
                  mutable any_method : bool; mutable any_init : bool; mutable any_function : bool }

let mentioned bodies : mentions =
  let m = { values = Hashtbl.create 16; classes = Hashtbl.create 16; names = Hashtbl.create 16; any_method = false; any_init = false; any_function = false } in
  let value k = Hashtbl.replace m.values k () in
  let typed = ref false and called = ref false in
  let rec expr (x : expr) = match x.e with
    (* (C.f(3) of a static method makes no C) *)
    | Call (Method f, { e = Call (Builtin { bk = ClassObject _; _ }, _, _); _ } :: args, _) when is_static_method f -> List.iter expr args
    | _ -> asks x; List.iter expr (children x)
  and asks (x : expr) = match x.e with
    | Closure f | FuncRef f | GenericRef (f, _) -> value (func_key f); List.iter (fun (_, g) -> value (func_key g)) f.mono
    | BoundMethod (_, b) -> value (family b)
    (* (o.__init__(3) runs that of o's class) *)
    | Call (Method b, _, _) when b.mname = "__init__" -> m.any_init <- true
    | TypeRef (TClass c) | Call (Builtin { bk = ClassObject c; _ }, _, _) -> Hashtbl.replace m.classes (cls_key (generic_of c)) ()
    | TypeOf _ -> typed := true
    | CallValue _ -> called := true
    | Call (Builtin { bk = Dyn spec; _ }, _, _) -> (
      let op, rest = match String.index_opt spec ':' with
        | Some i -> (String.sub spec 0 i, String.sub spec (i + 1) (String.length spec - i - 1)) | None -> (spec, "") in
      let name = List.hd (String.split_on_char '/' (List.hd (String.split_on_char ',' rest))) in
      match op with
      | "getattr" | "callmethod" -> if name = "" then m.any_method <- true else Hashtbl.replace m.names name ()
      | "call" -> called := true
      | "builtin" when List.mem name [ "getattr"; "method_held"; "vars"; "globals"; "locals"; "dir"; "module_attribute"; "delegates" ] ->
        m.any_method <- true; m.any_function <- true
      | "builtin" when String.starts_with ~prefix:"type" name -> typed := true
      | _ -> ())
    | _ -> () in
  List.iter (fun (_, b) -> List.iter (iter_stmt (fun s -> List.iter expr (stmt_exprs s))) b) bodies;
  (* (type(o)(3): a class made of any object) *)
  if !typed && !called then m.any_init <- true;
  m

(* Finds [functions], [families] and [owners] *)
let find_functions (p : program) bodies =
  Hashtbl.reset functions; Hashtbl.reset families; owners := [];
  let meths = program_meths p and funcs = program_funcs p in
  (* a family: a method, and those of its name in the classes above and below. (Each __init__ is one alone: a class's own runs, and
     the one above by super()) *)
  let above = Hashtbl.create 64 in
  let rec top k = match Hashtbl.find_opt above k with Some u when u <> k -> top u | _ -> k in
  let own_key (m : meth) = meth_key { m with mcls = generic_of m.mcls } in
  let by_class = Hashtbl.create 64 in
  List.iter (fun (m : meth) -> Hashtbl.replace by_class (cls_key (generic_of m.mcls), m.mname) (own_key m)) meths;
  List.iter (fun (m : meth) ->
      if m.mname <> "__init__" then
      let join k = let a = top (own_key m) and b = top k in if a <> b then Hashtbl.replace above a b in
      List.iter (fun (c : cls) -> Option.iter join (Hashtbl.find_opt by_class (cls_key (generic_of c), m.mname))) (strict_ancestors m.mcls);
      List.iter (fun o -> join (own_key o)) m.moverrides) meths;
  List.iter (fun m -> Hashtbl.replace families (own_key m) (top (own_key m))) meths;
  let said = mentioned bodies in
  let protocol = Hashtbl.create 16 in
  List.iter (fun (c : cls) -> if is_protocol c then List.iter (fun (m : meth) -> Hashtbl.replace protocol m.mname ()) c.methods) (program_classes p);
  let setters = List.filter_map property_setter meths in
  let captured = Hashtbl.create 16 in
  List.iter (fun (f : func) -> List.iter (fun (v : var) -> Hashtbl.replace captured v.vid ()) f.captures) funcs;
  let plain_params ps body =
    List.for_all (fun (p : param) -> p.pkind <> VarArgs && p.pkind <> KwArgs) ps
    && not (List.exists (fun (p : param) -> Hashtbl.mem captured p.pvar.vid) ps) && body <> [] in
  let func_ok (f : func) =
    f.extern = None && f.generator = None && f.mono = [] && f.captures = [] && f.captures_self = None && f.fast.type_params = [] && not said.any_function
    && not (Stdmods.is_std_module f.fmod) && (not (Hashtbl.mem said.values (func_key f))) && plain_params f.fsig.params f.body in
  let class_ok (c : cls) = c.ckind = CKPlain && not (c.value || c.dataclass || c.cbuiltin) && c.chost = None && c.tparams = [] && c.targs = [] && c.origin = None
                           && not (Stdmods.is_std_module c.cmod) && not (subclass c Exceptions.base_exc)
                           && List.for_all (fun (b : cls) -> b.chost = None && not b.cbuiltin) (strict_ancestors c) in
  let init_ok (c : cls) = not said.any_init && not (List.exists (fun (d : cls) -> Hashtbl.mem said.classes (cls_key (generic_of d))) (c :: strict_ancestors c @ below c)) in
  let meth_ok (m : meth) =
    m.mhost = None && m.mmono = [] && m.mast.type_params = [] && not (is_user_property m || List.memq m setters) && class_ok m.mcls && not (Decl.is_bridge m)
    && shown_own m.mname = m.mname && not (Hashtbl.mem said.values (family m)) && not (Hashtbl.mem protocol m.mname)
    && (if m.mname = "__init__" then init_ok m.mcls else not (String.starts_with ~prefix:"__" m.mname) && not said.any_method && not (Hashtbl.mem said.names m.mname))
    && plain_params m.msig.params m.mbody in
  List.iter (fun (f : func) -> if func_ok f then begin Hashtbl.replace functions (func_key f) f.fsig.params; owners := (f.body, func_key f) :: !owners end) funcs;
  let groups = Hashtbl.create 64 in
  List.iter (fun (m : meth) -> let k = family m in Hashtbl.replace groups k (m :: Option.value (Hashtbl.find_opt groups k) ~default:[])) meths;
  Hashtbl.iter (fun k (ms : meth list) ->
      let shape (m : meth) = (List.map (fun (p : param) -> p.pty = TInt) m.msig.params, m.msig.ret = TInt) in
      if List.for_all (fun m -> meth_ok m && shape m = shape (List.hd ms)) ms then begin
        Hashtbl.replace functions k (List.hd ms).msig.params;
        List.iter (fun (m : meth) -> owners := (m.mbody, k) :: !owners) ms
      end) groups

(* The parameters that may be held as machine integers: plain ints that no body of the family assigns *)
let slots (p : program) : place Slots.t =
  let none = { settled = nothing; held = nothing } in
  let bodies = Hashtbl.create 64 in
  let add k (ps : param list) body = if Hashtbl.mem functions k then Hashtbl.replace bodies k ((ps, body) :: Option.value (Hashtbl.find_opt bodies k) ~default:[]) in
  List.iter (fun (f : func) -> add (func_key f) f.fsig.params f.body) (program_funcs p);
  List.iter (fun (m : meth) -> add (family m) m.msig.params m.mbody) (program_meths p);
  let rets = Hashtbl.create 64 in
  List.iter (fun (f : func) -> Hashtbl.replace rets (func_key f) f.fsig.ret) (program_funcs p);
  List.iter (fun (m : meth) -> Hashtbl.replace rets (family m) m.msig.ret) (program_meths p);
  Hashtbl.fold (fun k both acc ->
      let assigned = List.map (fun (ps, body) -> (ps, R.defined_ids body)) both in
      let free i = List.for_all (fun ((ps : param list), ids) ->
          let v = (List.nth ps i).pvar in v.vty = TInt && (not v.boxed) && v.vforward = None && not (List.mem v.vid ids)) assigned in
      let acc = List.fold_left (fun acc i -> if (List.nth (fst (List.hd both)) i).pty = TInt && free i then Slots.add (Param (k, i)) none acc else acc)
          acc (List.init (List.length (fst (List.hd both))) Fun.id) in
      if Hashtbl.find rets k = TInt then Slots.add (Result k) none acc else acc) bodies Slots.empty

(* -- what runs nothing of the program's and cannot raise --------------------------------- *)

let number = function TInt | TFloat | TBool -> true | _ -> false

let whole_op (op : A.binop) (b : expr) =
  let count ok = match Types.const_big b with Some n -> ok n | None -> false in
  match op with
  | Add | Sub | Mult | BitAnd | BitOr | BitXor -> true
  | FloorDiv | Mod -> count (fun n -> not (B.is_zero n))
  | LShift | RShift -> count (fun n -> B.sign n >= 0 && B.bit_length n < 16)
  | Pow -> count (fun n -> B.sign n >= 0 && B.bit_length n < 7)
  | Div | MatMult -> false

let rec quiet (x : expr) =
  match x.e with
  | _ when x.ty = TInt && Types.int_folded x -> true
  | Int _ | BigInt _ | Float _ | Bool _ | Str _ | Bytes _ | None_ | Self | EnumMember _ -> true
  | Local v -> v.vforward = None && not v.vmaybe
  | Const k -> k.kty = TInt || k.kty = TFloat || k.kty = TBool
  | Field (o, c, f) -> quiet_field o c f
  | Arith (op, a, b) when x.ty = TInt && a.ty = TInt && b.ty = TInt -> whole_op op b && quiet a && quiet b
  | Arith ((Add | Sub | Mult), a, b) when x.ty = TFloat -> number a.ty && number b.ty && quiet a && quiet b
  | Neg a -> number a.ty && quiet a
  | Compare (_, a, b) -> number a.ty && number b.ty && quiet a && quiet b
  | Chain (xs, _) -> List.for_all (fun (y : expr) -> number y.ty && quiet y) xs
  | And xs | Or xs -> List.for_all quiet xs
  | Not y | IsNone (y, _) -> quiet y
  | Truth y -> number y.ty && quiet y
  | IfExp (c, a, b) -> quiet c && quiet a && quiet b
  | Widen y -> (match y.ty with TBool | TFixed (I8 | I16 | I32 | I64 | U8 | U16 | U32) | TLiteral ((TInt | TBool), _) -> quiet y | _ -> false)
  | Call (Builtin { bk = Runtime; info = { bcall = CFunc ("snakehead::abs_int" | "snakehead::min_of<snakehead::Int>" | "snakehead::max_of<snakehead::Int>" | "snakehead::Int"); _ } }, xs, _) ->
    List.for_all (fun (y : expr) -> number y.ty && quiet y) xs
  | _ -> false

and quiet_field o (c : cls) f = (match o.ty with TClass k -> not (is_protocol k) && k.chost = None | _ -> false) && not (is_protocol c) && quiet o && not (Effects.checked o f)

(* -- a body ----------------------------------------------------------------------------- *)

(* What is known at a place of a body: of locals, and of the fields of the objects it names (one that is not here is
   settled) *)
type env = { vars : R.range Vars.t; mine : R.range Mine.t }

let named_object (o : expr) = match o.e with
  | Self -> Some (-1)
  | Local v when (not v.boxed) && v.vglobal = None -> Some v.vid
  | _ -> None

let held known k = Option.map (fun p -> p.held) (Slots.find_opt k known)

(* The values a body gives the fields, each place's hull, when they hold what [known] says before it.
   [follow]: whether nothing sees a value before the body's own next step. [mark]: told of each store *)
let written ?(mark = fun _ _ _ -> ()) ~follow (known : place Slots.t) ((params : param list), (body : stmt list)) : place Slots.t =
  let whose = owner body in
  let given = match whose with
    | None -> Vars.empty
    | Some (k, _) ->
      List.fold_left (fun (i, vars) (p : param) -> (i + 1, match held known (Param (k, i)) with Some r -> Vars.add p.pvar.vid r vars | None -> vars)) (0, Vars.empty) params |> snd in
  let found = R.analyse ~params:(List.map (fun (p : param) -> p.pvar) params) body
      ~fields:(fun c f -> if f.fty <> TInt then None else Option.bind (key c f) (fun k -> held known (Of_field k)))
      ~given:(fun v -> Vars.find_opt v.vid given) ~gives:(fun c -> Option.bind (callee c) (fun (k, _, _) ->
          (* (no return is seen yet: what follows the call does not run, whatever its value) *)
          Option.map (fun r -> if is_nothing r then R.point B.zero else r) (held known (Result k)))) in
  let out = ref Slots.empty in
  let add k ~settled r =
    out := Slots.update k (function
        | None -> Some { settled = (if settled then r else R.point B.zero); held = r }
        | Some p -> Some { settled = (if settled then hull p.settled r else p.settled); held = hull p.held r }) !out in
  let settle env = Mine.iter (fun (_, k) r -> add k ~settled:true r) env.mine; { env with mine = Mine.empty } in
  (* (the locals [ids] are given other values: what they named is so no more, and its fields are as they are) *)
  let renamed ids env =
    let gone, mine = Mine.partition (fun (o, _) _ -> List.mem o ids) env.mine in
    if Mine.is_empty gone then env else (ignore (settle { env with mine = gone }); { env with mine }) in
  let place c (f : field) =
    if f.fty <> TInt then None else Option.bind (key c f) (fun k -> if Slots.mem (Of_field k) known then Some (Of_field k) else None) in
  (* the field of an object that is not known to be one of those named, which may be any of them *)
  let of_any env k = Mine.fold (fun (_, k') r acc -> if k' = k then hull acc r else acc) env.mine (Slots.find k known).settled in
  let read env (o : expr) k =
    match Option.bind (named_object o) (fun n -> Mine.find_opt (n, k) env.mine) with Some r -> r | None -> of_any env k in
  let store env (o : expr) k r =
    let named = if follow then named_object o else None in
    add k ~settled:(named = None) r;
    let mine = Mine.mapi (fun (_, k') m -> if k' = k then hull m r else m) env.mine in   (* (as above) *)
    { env with mine = (match named with Some n -> Mine.add (n, k) r mine | None -> mine) } in
  let rec ev env (x : expr) : R.range =
    let r = R.of_expr found x in
    if x.ty <> TInt then (match R.type_range x.ty with Some t -> t | None -> r)
    else
      let own = match x.e with
        | Local v when R.factable v -> Vars.find_opt v.vid env.vars
        | Field (o, c, f) -> Option.map (read env o) (place c f)
        | Arith (op, a, b) when a.ty = TInt && b.ty = TInt ->
          Some (R.binop op (ev env a) (ev env b) ~exponent:(if op = A.Pow then R.const_exponent b else None))
        | Neg a when a.ty = TInt -> Some (R.neg (ev env a))
        | IfExp (c, a, b) ->
          let t, f = if quiet x then cuts env c else (env, env) in   (* (a call in a branch may store into what the test read) *)
          Some (hull (ev t a) (ev f b))
        | Call (Builtin { bk = Runtime; info = { bcall = CFunc "snakehead::abs_int"; _ } }, [ a ], _) -> Some (R.abs_ (ev env a))
        | Call (Builtin { bk = Runtime; info = { bcall = CFunc "snakehead::min_of<snakehead::Int>"; _ } }, [ a; b ], _) -> Some (R.min_ (ev env a) (ev env b))
        | Call (Builtin { bk = Runtime; info = { bcall = CFunc "snakehead::max_of<snakehead::Int>"; _ } }, [ a; b ], _) -> Some (R.max_ (ev env a) (ev env b))
        | _ -> None in
      match own with Some o -> R.meet o r | None -> r
  (* what is known where the condition holds, and where it does not *)
  and cuts env (c : expr) : env * env =
    let cut env (x : expr) (op : R.op) (other : R.range) =
      let r = R.cut_by [ { R.fv = 0; fop = op; flo = other.lo; fhi = other.hi; fvars = [] } ] 0 (ev env x) in
      match x.e with
      | Local v when R.factable v -> { env with vars = Vars.add v.vid r env.vars }
      | Field (o, c, f) when follow -> (
        match (named_object o, place c f) with
        | Some n, Some k -> { env with mine = Mine.add (n, k) r env.mine }
        | _ -> env)
      | _ -> env in
    let pair env op (a : expr) (b : expr) =
      if a.ty <> TInt || b.ty <> TInt then env
      else let ra = ev env a and rb = ev env b in cut (cut env a op rb) b (R.turned op) ra in
    (* a local that is not [n], the one value of [other]: past it, where it is an end of the local's range *)
    let other_than env (x : expr) (other : R.range) = match (x.e, other.lo, other.hi) with
      | Local v, Fin n, Fin m when x.ty = TInt && R.factable v && B.compare n m = 0 ->
        let r = ev env x in
        let lo = if R.bcmp r.lo other.lo = 0 then R.Fin (B.succ n) else r.lo and hi = if R.bcmp r.hi other.lo = 0 then R.Fin (B.pred n) else r.hi in
        (* (n alone: the code does not run, and any range does) *)
        { env with vars = Vars.add v.vid (if R.bcmp lo hi > 0 then r else R.make lo hi) env.vars }
      | _ -> env in
    let rel (op : A.cmpop) = match op with Lt -> Some R.Lt | LtE -> Some R.Le | Gt -> Some R.Gt | GtE -> Some R.Ge | Eq -> Some R.Eq | _ -> None in
    if not (quiet c) then (env, env)
    else match c.e with
      | Compare (NotEq, a, b) -> (other_than (other_than env a (ev env b)) b (ev env a), pair env R.Eq a b)
      | Compare (Eq, a, b) -> (pair env R.Eq a b, other_than (other_than env a (ev env b)) b (ev env a))
      | Compare (op, a, b) -> (
        match rel op with
        | Some o -> (pair env o a b, match R.opposite o with Some n -> pair env n a b | None -> env)
        | None -> (env, env))
      | Chain (xs, ops) ->
        let rec go env = function
          | a :: (b :: _ as rest), op :: ops -> go (match rel op with Some o -> pair env o a b | None -> env) (rest, ops)
          | _ -> env in
        (go env (xs, ops), env)
      | And xs -> (List.fold_left (fun e y -> fst (cuts e y)) env xs, env)
      | Or xs -> (env, List.fold_left (fun e y -> snd (cuts e y)) env xs)
      | Not y -> let t, f = cuts env y in (f, t)
      | _ -> (env, env) in
  let forget ids env = { env with vars = Vars.filter (fun v _ -> not (List.mem v ids)) env.vars } in
  let give env (v : var) r = if R.factable v then { env with vars = Vars.add v.vid r env.vars } else env in
  let join a b = match (a, b) with
    | None, e | e, None -> e
    | Some a, Some b ->
      Some { vars = Vars.merge (fun _ x y -> match (x, y) with Some x, Some y -> Some (hull x y) | _ -> None) a.vars b.vars;
             mine = Mine.merge (fun (_, k) x y -> match (x, y) with
                 | Some x, Some y -> Some (hull x y)
                 | Some x, None -> Some (hull x (of_any b k))
                 | None, Some y -> Some (hull (of_any a k) y)
                 | None, None -> None) a.mine b.mine } in
  (* the state after a block; None: its end is not reached *)
  let rec block env b = List.fold_left (fun env s -> match env with Some e -> stmt e s | None -> (* (code that does not run) *) stmt { vars = Vars.empty; mine = Mine.empty } s |> fun _ -> None) (Some env) b
  and whole env b = Option.iter (fun e -> ignore (settle e)) (block env b)
  and stmt env (s : stmt) : env option =
    let comps = List.concat_map comp_blocks (stmt_exprs s) in
    let env = if comps = [] then env else forget (List.concat_map R.defined_ids comps) env in
    List.iter (whole { env with mine = Mine.empty }) comps;
    (* what the calls store into the parameters. (The fields are as they are settled: an argument may be a call) *)
    let before = lazy (forget (R.defined_ids [ s ]) { env with mine = Mine.empty }) in
    let pass env c args = match callee c with
      | None -> ()
      | Some (k, ps, skip) ->
        let complete = List.length args = List.length ps + skip in
        List.iteri (fun i _ -> if Slots.mem (Param (k, i)) known then
                       let r = if not complete then R.none "" else match List.nth args (i + skip) with
                           | (a : expr) when a.ty = TInt || R.type_range a.ty <> None -> ev env a
                           | _ -> R.none "" in
                       add (Param (k, i)) ~settled:true r) ps in
    (* ([env]: what is known of the locals there, in a branch of a conditional expression, after an `and`) *)
    let rec passed env (x : expr) =
      let in_branch (e : env) = { e with mine = Mine.empty } in
      match x.e with
      | IfExp (c, a, b) -> passed env c; let t, f = cuts env c in passed (in_branch t) a; passed (in_branch f) b
      | And xs -> ignore (List.fold_left (fun e y -> passed e y; in_branch (fst (cuts e y))) env xs)
      | Or xs -> ignore (List.fold_left (fun e y -> passed e y; in_branch (snd (cuts e y))) env xs)
      | _ -> (match x.e with Call (c, args, _) -> pass env c args | _ -> ()); List.iter (passed env) (children x) in
    List.iter (fun x -> passed (Lazy.force before) x) (stmt_exprs s);
    (match (s.s, whose) with
     | BaseInit (m, args, _), _ -> pass (Lazy.force before) (Super m) (match callee (Super m) with Some (_, ps, 1) when List.length ps = List.length args -> { e = Self; ty = TNone; loc = s.sloc } :: args | _ -> args)
     | Return (Some x), Some (k, _) when Slots.mem (Result k) known ->
       add (Result k) ~settled:true (if x.ty = TInt || R.type_range x.ty <> None then ev (Lazy.force before) x else R.none "")
     | _ -> ());
    let after ok = if ok then env else settle env in
    match s.s with
    | Assign (v, x) -> let env = after (quiet x) in Some (renamed [ v.vid ] (give env v (ev env x)))
    | AugLocal (v, op, x) ->
      let env = after (v.vty = TInt && x.ty = TInt && whole_op op x && quiet x) in
      if v.vty <> TInt || x.ty <> TInt then Some (forget [ v.vid ] env)
      else
        let old = ev env { e = Local v; ty = TInt; loc = s.sloc } in
        let old = match R.local found v with Some i when not (Vars.mem v.vid env.vars) -> i.range | _ -> old in
        Some (give env v (R.binop op old (ev env x) ~exponent:(if op = A.Pow then R.const_exponent x else None)))
    | Unpack (vs, { e = TupleLit xs; _ }) when List.length vs = List.length xs ->
      let env = after (List.for_all quiet xs) in
      let rs = List.map (ev env) xs in
      Some (renamed (List.map (fun (v : var) -> v.vid) vs) (List.fold_left2 give env vs rs))
    | Unpack (vs, x) -> let ids = List.map (fun (v : var) -> v.vid) vs in Some (renamed ids (forget ids (after (quiet x))))
    | SetField (o, c, f, x) -> (
      let env = after (quiet x && quiet o && (match o.ty with TClass k -> not (is_protocol k) && k.chost = None | _ -> false)) in
      match place c f with Some k when !overlooked <> Some s.id -> let r = ev env x in mark s k r; Some (store env o k r) | _ -> Some env)
    | AugField (o, c, f, op, x) -> (
      let env = after (f.fty = TInt && x.ty = TInt && whole_op op x && quiet x && quiet_field o c f) in
      match place c f with
      | Some k when !overlooked <> Some s.id ->
        let r = R.binop op (read env o k) (ev env x) ~exponent:(if op = A.Pow then R.const_exponent x else None) in
        mark s k r;
        Some (store env o k r)
      | _ -> Some env)
    | ExprStmt x -> Some (after (quiet x))
    | If (c, a, b) ->
      let env = after (quiet c) in
      let t, f = cuts env c in
      join (block t a) (block f b)
    | Pass | SuperInit -> Some env
    | Return _ | Raise _ | Break | Continue -> ignore (settle env); None
    | While (c, b) ->
      let env = forget (R.defined_ids [ s ]) (settle env) in
      let t, f = cuts env c in
      whole t b;
      Some (if R.has_break b then env else f)
    | _ ->
      let env = forget (R.defined_ids [ s ]) (settle env) in
      List.iter (whole env) (stmt_blocks s);
      Some env in
  whole { vars = Vars.filter (fun v _ -> List.exists (fun (p : param) -> p.pvar.vid = v && R.factable p.pvar) params) given; mine = Mine.empty } body;
  !out

(* -- the fixed point ---------------------------------------------------------------------- *)

(* Whether every value of [a] is one of [b] *)
let inside (a : R.range) (b : R.range) = R.bcmp b.lo a.lo <= 0 && R.bcmp a.hi b.hi <= 0
let fits = R.in_small

(* From the third round a bound that grows goes to the next of these, and past the last there is none. (Not to the
   program's constants, which may be thousands: what a clamp brings back is found again by the round down) *)
let steps = [ B.zero; B.one ] @ List.concat_map (fun k -> let n = B.pow2 k in [ B.pred n; B.neg n ]) [ 8; 16; 32; 48 ]

(* ... and the first few constants that a local is compared with by == or !=, where a recursion ends:
   `if n != 1: f(n - 1)` *)
let most_ends = 16
let ends bodies =
  let found = ref [] in
  let note y = match Types.const_big y with
    | Some n when List.length !found < most_ends && not (List.exists (fun m -> B.compare m n = 0) !found) -> found := n :: !found
    | _ -> () in
  let expr (x : expr) = match x.e with
    | Compare ((Eq | NotEq), { e = Local _; ty = TInt; _ }, y) -> note y
    | Compare ((Eq | NotEq), y, { e = Local _; ty = TInt; _ }) -> note y
    | _ -> () in
  List.iter (fun (_, b) -> List.iter (iter_stmt (fun s -> List.iter (iter_expr expr) (stmt_exprs s))) b) bodies;
  !found

(* Fields may still wait for each other, one a round: a chain of them longer than this has no ranges *)
let most_rounds = 24

let widen steps (old : R.range) (r : R.range) : R.range =
  let up b = match List.find_opt (fun n -> R.bcmp (R.Fin n) b >= 0) steps with Some n -> R.Fin n | None -> R.PosInf in
  let down b = match List.find_opt (fun n -> R.bcmp (R.Fin n) b <= 0) (List.rev steps) with Some n -> R.Fin n | None -> R.NegInf in
  R.make (if R.bcmp r.lo old.lo < 0 then down r.lo else old.lo) (if R.bcmp r.hi old.hi > 0 then up r.hi else old.hi)

(* What a body stores into and reads *)
let touched (known : place Slots.t) (b : stmt list) =
  let stores = ref [] and reads = ref [] in
  let note l k = if Slots.mem k known && not (List.mem k !l) then l := k :: !l in
  let add l c (f : field) = if f.fty = TInt then Option.iter (fun k -> note l (Of_field k)) (key c f) in
  let call c = Option.iter (fun (k, ps, _) -> List.iteri (fun i _ -> note stores (Param (k, i))) ps; note reads (Result k)) (callee c) in
  Option.iter (fun (k, ps) -> List.iteri (fun i _ -> note reads (Param (k, i))) ps; note stores (Result k)) (owner b);
  List.iter (iter_stmt (fun s ->
      (match s.s with
       | SetField (_, c, f, _) -> add stores c f
       | AugField (_, c, f, _, _) -> add stores c f; add reads c f
       | BaseInit (m, _, _) -> call (Super m)
       | _ -> ());
      List.iter (iter_expr (fun (x : expr) -> match x.e with Field (_, c, f) -> add reads c f | Call (c, _, _) -> call c | _ -> ())) (stmt_exprs s))) b;
  (!stores, !reads)

let solve ~follow (first : place Slots.t) all : place Slots.t =
  let steps = List.sort_uniq B.compare (ends all @ steps) in
  let writers = List.filter_map (fun ((_, b) as body) -> match touched first b with [], _ -> None | stores, reads -> Some (body, stores @ reads)) all in
  (* each body's stores, as long as the places that it names say what they did *)
  let last = List.map (fun (body, names) -> (body, names, ref None)) writers in
  let collect known =
    List.fold_left (fun acc (body, names, memo) ->
        let given = List.map (fun k -> Slots.find_opt k known) names in
        (* (a function that no call is seen of does nothing) *)
        let idle = match owner (snd body) with
          | Some (k, ps) -> List.exists Fun.id (List.mapi (fun i _ -> match Slots.find_opt (Param (k, i)) known with Some p -> is_nothing p.held | None -> false) ps)
          | None -> false in
        let out = if idle then Slots.empty else match !memo with
          | Some (g, out) when g = given -> out
          | _ -> let out = written ~follow known body in memo := Some (given, out); out in
        Slots.union (fun _ a b -> Some { settled = hull a.settled b.settled; held = hull a.held b.held }) acc out)
      (Slots.filter (fun k _ -> Slots.mem k known) first) last in
  let holds known = Slots.for_all (fun k (p : place) -> let q = Slots.find k known in inside p.settled q.settled && inside p.held q.held) (collect known) in
  let rec grow turn known =
    let found = collect known in
    let next = Slots.mapi (fun k (p : place) ->
        let q = Slots.find k found in
        let one a b = if inside b a then a else if turn < 2 then hull a b else widen steps a b in
        let settled = one p.settled q.settled in
        { settled; held = hull settled (one p.held q.held) }) known in
    (* (one past the small ints is an int as any other, and what is read of it has no range) *)
    let next = Slots.filter (fun _ p -> is_nothing p.held || fits p.held) next in
    if Slots.equal ( = ) next known then known
    else if turn < most_rounds then grow (turn + 1) next
    else begin
      (* what still grows is out, with all that is stored beside a read of it *)
      let out = Hashtbl.create 16 in
      let gone k = Hashtbl.mem out k || not (Slots.mem k next) in
      Slots.iter (fun k p -> if Slots.find_opt k next <> Some p then Hashtbl.replace out k ()) known;
      let rec spread () =
        let before = Hashtbl.length out in
        List.iter (fun (_, names, _) -> if List.exists gone names then List.iter (fun k -> Hashtbl.replace out k ()) names) last;
        if Hashtbl.length out > before then spread () in
      spread ();
      Slots.filter (fun k _ -> not (gone k)) next
    end in
  let known = grow 0 first in
  (* once down: what the widening gave too much, where the smaller ranges hold too *)
  let less = Slots.map (fun (p : place) -> { p with held = hull p.settled p.held }) (collect known) in
  if holds less then less else if holds known then known else Slots.empty

(* -- counters ------------------------------------------------------------------------------ *)

(* The longest step, and the bits of a constant stored: nearly 2**54 steps from there to the end of the small ints *)
let longest_step = B.of_int 256
let most_bits = 48

let counting (first : place Keys.t) bodies : R.range Keys.t =
  let constant x = match Types.const_big x with Some n when B.bit_length n <= most_bits -> Some n | _ -> None in
  let store known (c : cls) (f : field) change =
    match if f.fty = TInt then key c f else None with
    | Some k when Keys.mem k known -> (match change (Keys.find k known) with Some r -> Keys.add k r known | None -> Keys.remove k known)
    | _ -> known in
  let stmt known (s : stmt) =
    match s.s with
    | SetField (_, c, f, x) -> store known c f (fun r -> Option.map (fun n -> R.hull r (R.point n)) (constant x))
    | AugField (_, c, f, ((Add | Sub) as op), x) ->
      store known c f (fun r ->
          match constant x with
          | Some n when B.compare (B.abs n) longest_step <= 0 ->
            let up = B.sign n >= 0 = (op = A.Add) in
            Some (if up then R.make r.lo (Fin R.small_hi) else R.make (Fin R.small_lo) r.hi)
          | _ -> None)
    | AugField (_, c, f, _, _) -> store known c f (fun _ -> None)
    | _ -> known in
  let first = Keys.filter_map (fun _ (p : place) -> if R.within (B.neg (B.pow2 most_bits)) (B.pow2 most_bits) p.held then Some p.held else None) first in
  List.fold_left (fun known (_, b) -> List.fold_left (fold_stmt stmt) known b) first bodies

(* Why no field of the program has a range, where none has *)
let whole ~unseen =
  if not !Syntax.Int_mode.bigint then Some "an int of a fixed size wraps: each field is a machine integer already"
  else if unseen then Some "a host, or a module registered with one"
  else if !program_reflects then Some "reflection"
  else if !Class_consts.open_ended then Some "modules loaded while it runs"
  else if !Hold.unseen_classes then Some "classes that are not seen here"
  else None

let follow () = (not !Syntax.Threads.on) || !Syntax.Threads.alone

let program ~unseen (p : program) =
  proven := Keys.empty;
  calls := Slots.empty;
  Hashtbl.reset given_ranges;
  counters := Keys.empty;
  if whole ~unseen = None then begin
    let all = bodies p in
    let first = List.fold_left (fun acc (k, r) -> match r with Ok r -> Keys.add k { settled = r; held = r } acc | Error _ -> acc) Keys.empty (fields p all) in
    find_functions p all;
    let start = Keys.fold (fun k p acc -> Slots.add (Of_field k) p acc) first (slots p) in
    if not (Slots.is_empty start) then begin
      let found = solve ~follow:(follow ()) start all in
      Slots.iter (fun k (p : place) -> match k with
          | Of_field k -> proven := Keys.add k p !proven
          | Param _ | Result _ -> if not (is_nothing p.held) then calls := Slots.add k p !calls) found;
      List.iter (fun (ps, body) ->
          Option.iter (fun (k, _) -> List.iteri (fun i (p : param) ->
              Option.iter (fun r -> p.pvar.raw <- true; Hashtbl.replace given_ranges p.pvar.vid r) (held !calls (Param (k, i)))) ps) (owner body)) all;
      counters := counting (Keys.filter (fun k _ -> not (Keys.mem k !proven)) first) all
    end;
    Option.iter (fun k -> proven := Keys.update k (Option.map (fun (p : place) ->
        match p.held.hi with Fin n -> { p with held = R.make p.held.lo (Fin (B.pred n)) } | _ -> p)) !proven) !narrowed
  end

(* The range of a result held as a machine integer: of a body's function, and of a call *)
let result_of body = Option.bind (owner body) (fun (k, _) -> held !calls (Result k))
let gives c = if Slots.is_empty !calls then None else Option.bind (callee c) (fun (k, _, _) -> held !calls (Result k))

(* The ranges of a call's arguments, for those that go to a machine integer: by the argument's place, the receiver counted *)
let takes c i =
  if Slots.is_empty !calls then None
  else Option.bind (callee c) (fun (k, _, skip) -> if i < skip then None else held !calls (Param (k, i - skip)))

(* -- for a checker ------------------------------------------------------------------------- *)

(* What the fields of the table hold before the first store, and every store into one, once [program] has run *)
let evidence (p : program) : (key * R.range) list * store list =
  let all = bodies p in
  let first = List.filter_map (fun (k, r) -> match r with Ok r when Keys.mem k !proven -> Some (k, r) | _ -> None) (fields p all) in
  let found = ref [] in
  let mark at slot what = match slot with Of_field into -> found := { at; into; what } :: !found | Param _ | Result _ -> () in
  let known = Keys.fold (fun k p acc -> Slots.add (Of_field k) p acc) !proven !calls in
  List.iter (fun body -> ignore (written ~mark ~follow:(follow ()) known body)) all;
  (first, List.rev !found)

(* Each int field without a range, and why *)
let left_out ~unseen (p : program) : (key * string) list =
  let fields = fields p (bodies p) in
  match whole ~unseen with
  | Some why -> List.map (fun (k, _) -> (k, why)) fields
  | None ->
    List.filter_map (fun (k, r) ->
        if Keys.mem k !proven then None
        else Some (k, match r with Error why -> why | Ok _ when Keys.mem k !counters -> "it only counts: a small int by the test at each step" | Ok _ -> "a value stored in it is not proven to be a small int")) fields
