(* SPDX-License-Identifier: MIT *)
(* The ranges of the int fields of classes, over the whole program (docs/design/program-ranges.md): a field whose
   every value is proven to be a small int (62 bits) is a std::int64_t in the C++. Not one that needs all 64: read as an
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

   Every writer has to be known. [candidates] leaves out the fields that something but an assignment of the program
   writes, and the walk covers the assignments. *)
open Hir
module R = Ranges
module A = Syntax.Ast
module B = Syntax.Bigint

(* A field: its class's module, its class, its name *)
type key = string * string * string

module Keys = Map.Make (struct type t = key let compare = compare end)
module Vars = Map.Make (Int)

(* A field of an object that a body names: by `self` (-1), or by a local's id. Two names may be of one object *)
module Mine = Map.Make (struct type t = int * key let compare = compare end)

type place = { settled : R.range; held : R.range }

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

(* The parameters and results of plain int that are machine integers, with their ranges, by (module, function, name): proven as a field
   is, from every call of the program, or [stepped]: also given another such parameter's value and a small constant more or
   less (`self.f(n - 1)`), which has no bound to prove and is tested at the call as a counter's step is. Final with [proven] *)
let params : R.range Keys.t ref = ref Keys.empty
module Named = Set.Make (struct type t = key let compare = compare end)
let stepped : Named.t ref = ref Named.empty

(* The variables of the parameters that may be one, by id *)
let owners : (int, (var * key) list) Hashtbl.t = Hashtbl.create 64
let owner (v : var) = Option.bind (Hashtbl.find_opt owners v.vid) (List.assq_opt v)
let param (v : var) = if v.vty <> TInt then None else Option.bind (owner v) (fun k -> Keys.find_opt k !params)

(* (a function's key is no class's name) *)
let func_param (f : func) (p : param) : key = (f.fmod, func_key f, p.pname)
let meth_param (m : meth) (p : param) : key = (m.mcls.cmod, meth_key m, p.pname)

(* What a call gives, as a place beside the parameters (no parameter has the name) *)
let func_result (f : func) : key = (f.fmod, func_key f, "return")
let meth_result (m : meth) : key = (m.mcls.cmod, meth_key m, "return")
let result_key = function
  | Func ({ extern = None; _ } as f) | Generic (({ extern = None; _ } as f), _) when f.fsig.ret = TInt -> Some (func_result f)
  | Method ({ mhost = None; _ } as m) | GenericMethod (({ mhost = None; _ } as m), _) | Super ({ mhost = None; _ } as m) when m.msig.ret = TInt -> Some (meth_result m)
  | _ -> None
let result callee = if Keys.is_empty !params then None else Option.bind (result_key callee) (fun k -> Keys.find_opt k !params)

(* The bodies whose result may be such a place, by their first statement *)
let returns : (int, stmt list * key) Hashtbl.t = Hashtbl.create 64
let returned (b : stmt list) = match b with
  | s :: _ -> Option.bind (Hashtbl.find_opt returns s.id) (fun (b', k) -> if b' == b then Some k else None)
  | [] -> None

let written_name key = match String.split_on_char ':' key with _ :: _ :: f :: _ -> f | _ -> key

(* The parameters that a call's arguments go to, one for each (None: the object, or not a function of the program's) *)
let called callee (args : expr list) : key option list =
  let rec along ps xs = match ps, xs with
    | p :: ps, _ :: xs -> p :: along ps xs
    | [], _ :: xs -> None :: along [] xs
    | _, [] -> [] in
  let of_func f = List.map (fun p -> Some (func_param f p)) f.fsig.params in
  let of_meth m = List.map (fun p -> Some (meth_param m p)) m.msig.params in
  match callee with
  | Func ({ extern = None; _ } as f) | Generic (({ extern = None; _ } as f), _) -> along (of_func f) args
  | Method ({ mhost = None; _ } as m) | GenericMethod (({ mhost = None; _ } as m), _) | Super ({ mhost = None; _ } as m) -> along (None :: of_meth m) args
  | Ctor (c, _) when not c.cbuiltin && c.chost = None -> (
    match init_source c with `Own ({ mhost = None; _ } as m) -> along (of_meth m) args | _ -> [])
  | _ -> []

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

(* The names of the attributes that dynamic code stores, and the classes of the objects that it stores to by a name known only when it runs
   (setattr(o, n, v)); Any_field where such an object may be of any class *)
let stored_by_name bodies =
  let names = Hashtbl.create 16 and classes = ref [] in
  let of_object (o : expr) = match o.e with Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> y.ty | _ -> o.ty in
  let expr (x : expr) = match x.e with
    | Call (Builtin { bk = Dyn "builtin:setattr"; _ }, o :: _, _) when (match of_object o with TClass _ -> true | _ -> false) ->
      (match of_object o with TClass c -> if not (List.memq c !classes) then classes := c :: !classes | _ -> ())
    | Call (Builtin { bk = Reflect _; _ }, _, _) -> raise Any_field
    | Call (Builtin { bk = Dyn spec; _ }, _, _) ->
      if String.starts_with ~prefix:"setattr:" spec then Hashtbl.replace names (String.sub spec 8 (String.length spec - 8)) "dynamic code stores into an attribute of the name"
      else if List.exists (mentions spec) [ "setattr"; "__dict__"; "vars"; "exec"; "eval" ] then raise Any_field
    | _ -> () in
  List.iter (fun (_, b) -> List.iter (iter_stmt (fun s -> List.iter (iter_expr expr) (stmt_exprs s))) b) bodies;
  (names, !classes)

(* The classes above, as they are declared: a generic one itself, which has the methods, and not what it is with its
   arguments *)
let rec above (c : cls) = match c.base with None -> [] | Some b -> let g = generic_of b in g :: above g

let rec below (c : cls) = List.concat_map (fun d -> d :: below d) c.subclasses

(* Each int field that a class of the program declares: what it holds before the first store (zero, which the member
   holds from the start, and the default), or why something but an assignment may write it *)
let fields (p : program) bodies : (key * (R.range, string) result) list =
  let classes = program_classes p in
  let named = match stored_by_name bodies with
    | exception Any_field -> None
    | named, to_ ->
      List.iter (fun (c : cls) -> if is_protocol c then List.iter (fun (f : field) -> Hashtbl.replace named f.fname "a Protocol has an attribute of the name") c.fields) classes;
      Some (named, to_) in
  let kind (c : cls) =
    if Stdmods.is_std_module c.cmod then Some "a class of the standard library"
    else if c.cbuiltin || c.chost <> None then Some "a class of the host's, or a built-in one"
    else if c.dataclass then Some "its __init__ is generated: a dataclass or a NamedTuple"
    else if c.value then Some "a class held by value"
    else if c.ckind <> CKPlain then Some "not an ordinary class"
    else if List.exists (fun (b : cls) -> b.chost <> None || b.cbuiltin) (above c) then Some "below a class of the host's or a built-in one"
    else None in
  let declares name (c : cls) = List.exists (fun (f : field) -> f.fname = name) (generic_of c).fields
                                || List.exists (fun (f : field) -> f.fname = name) (generic_of c).dfields in
  List.concat_map (fun (c : cls) ->
      let kind = kind c in
      let kin = lazy (above c @ below c) in
      List.filter_map (fun (f : field) ->
          let first () = match f.fdefault with
            | None -> Ok (R.point B.zero)
            | Some d -> match Types.const_big d with Some n -> Ok (R.hull (R.point B.zero) (R.point n)) | None -> Error "a default that is no constant" in
          if f.fty <> TInt then None
          else Some ((c.cmod, c.cname, f.fname), match (kind, named) with
            | Some why, _ -> Error why
            | None, None -> Error "a setattr of a computed name, vars() or __dict__ in the program"
            | None, Some (named, to_) -> (
              match Hashtbl.find_opt named f.fname with
              | Some why -> Error why
              | None when List.exists (fun d -> generic_of d == c || List.memq (generic_of d) (Lazy.force kin)) to_ -> Error "a setattr of a computed name of such an object"
              | None ->
                if is_instance_attribute c f.fname || is_defaultable c f.fname then Error "a value of the class itself, which an object's own hides"
                else if List.exists (declares f.fname) (Lazy.force kin) then Error "a class above or below declares the name too"
                else first ()))) c.fields) classes

(* -- the parameters whose every value is an argument of a call ----------------------------- *)

let of_program (f : func) = f.extern = None && not (Stdmods.is_std_module f.fmod) && not (Hashtbl.mem Types.dynamic_mods f.fmod)
let special name = String.starts_with ~prefix:"__" name && String.ends_with ~suffix:"__" name

(* Each parameter of plain int that has no writer but the calls that name its function, with its default (None: it has a value
   once a call of it is met, and its function is not looked at before); and the results of these functions, each with its body,
   and with zero, as if it were given first *)
let named_only : (string, param list * stmt list) Hashtbl.t = Hashtbl.create 64   (* by key, the functions that calls by name alone run *)
let parameters (p : program) bodies : ([ `Param of var | `Result of stmt list ] * key * R.range option) list =
  let used = Hashtbl.create 64 and names = Hashtbl.create 16 in
  let whole = ref false in
  let expr (x : expr) = match x.e with
    | Closure f | FuncRef f | GenericRef (f, _) -> Hashtbl.replace used (func_key f) ()
    | BoundMethod (_, m) -> Hashtbl.replace used (meth_key m) ()
    | Call (Builtin { bk = Reflect _; _ }, _, _) -> whole := true
    | Call (Builtin { bk = Dyn spec; _ }, _, _) -> (
      match String.index_opt spec ':' with
      | Some i -> (
        match String.split_on_char '/' (String.sub spec (i + 1) (String.length spec - i - 1)) with
        | name :: _ -> Hashtbl.replace names name ()
        | [] -> ())
      | None -> if List.exists (mentions spec) [ "getattr"; "__dict__"; "vars"; "exec"; "eval" ] then whole := true)
    | _ -> () in
  List.iter (fun ((ps : param list), b) ->
      List.iter (fun (q : param) -> Option.iter (iter_expr expr) q.pdefault) ps;
      List.iter (iter_stmt (fun s -> List.iter (iter_expr expr) (stmt_exprs s))) b) bodies;
  (* (a nested generator is a function of its own that has the variables it reads as parameters: one variable, in two bodies) *)
  let shared = Hashtbl.create 16 in
  List.iter (fun (f : func) -> if f.generator <> None then List.iter (fun (q : param) -> Hashtbl.add shared q.pvar.vid q.pvar) f.fsig.params) (program_funcs p);
  let classes = program_classes p in
  List.iter (fun (c : cls) -> if is_protocol c then List.iter (fun (m : meth) -> Hashtbl.replace names m.mname ()) c.methods) classes;
  let of_body fkey key result ret (ps : param list) body =
    Hashtbl.add named_only fkey (ps, body);
    (if ret = TInt then [ (`Result body, result, Some (R.point B.zero)) ] else []) @
    let assigned = lazy (R.defined_ids body) in
    List.filter_map (fun (q : param) ->
        let v = q.pvar in
        let small = match q.pdefault with
          | None -> Some None
          | Some d -> (match Types.const_big d with Some n when B.bit_length n < 31 -> Some (Some (R.point n)) | _ -> None) in
        if q.pty <> TInt || v.vty <> TInt || v.boxed || v.vglobal <> None || v.vforward <> None || q.pkind = VarArgs || q.pkind = KwArgs
           || List.mem v.vid (Lazy.force assigned) || List.memq v (Hashtbl.find_all shared v.vid) then None
        else Option.map (fun r -> (`Param v, key q, r)) small) ps in
  let once = Hashtbl.create 64 in   (* (functions made at one place have one key) *)
  let alone places = List.filter (fun (_, k, _) -> Hashtbl.find once k = 1) places in
  if !whole then []
  else
    alone @@ (fun places -> List.iter (fun (_, k, _) -> Hashtbl.replace once k (1 + Option.value (Hashtbl.find_opt once k) ~default:0)) places; places) @@
    List.concat_map (fun (m : module_) -> List.concat_map (function
        | IFunc f when of_program f && f.generator = None && f.mono = [] && f.captures = [] && f.fast.type_params = [] && f.fast.decorators = []
                       && not (Hashtbl.mem used (func_key f)) && not (Hashtbl.mem names f.name)
                       && (match m.main with Some g -> g != f | None -> true) -> of_body (func_key f) (func_param f) (func_result f) f.fsig.ret f.fsig.params f.body
        | _ -> []) m.items) p.modules
    @ List.concat_map (fun (c : cls) ->
        if Stdmods.is_std_module c.cmod || c.cbuiltin || c.chost <> None || c.value || Hashtbl.mem Types.dynamic_mods c.cmod
           || is_protocol c || List.exists (fun (b : cls) -> b.chost <> None || b.cbuiltin) (above c)
           || Hashtbl.length Types.dynamic_mods > 0 (* (its methods are in a table for dynamic code) *) then []
        else
          List.concat_map (fun (m : meth) ->
              let overrides () = List.exists (fun (b : cls) -> List.exists (fun (n : meth) -> n.mname = m.mname) b.methods) (above c) in
              if m.mhost = None && (not m.mvirtual) && m.moverrides = [] && m.mmono = [] && m.mast.type_params = []
                 && (m.mname = "__init__" || not (special m.mname || overrides ()))
                 && (m.mast.decorators = [] || is_static_method m) && m.mbody <> []
                 && not (Hashtbl.mem used (meth_key m)) && not (Hashtbl.mem names m.mname)
              then of_body (meth_key m) (meth_param m) (meth_result m) m.msig.ret m.msig.params m.mbody else []) c.methods) classes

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

(* A place's own value, or one a small constant more or less: what a stepped place may be given, with a test *)
let longest_step = B.of_int 256
let step_of (x : expr) : key option =
  let own (y : expr) = match y.e with
    | Local v when v.vty = TInt -> owner v
    | Field (_, c, f) when f.fty = TInt -> key c f
    | Call (callee, _, _) when y.ty = TInt -> result_key callee
    | _ -> None in
  match x.e with
  | Arith (Add, a, b) when x.ty = TInt && Types.const_big a <> None -> (
    match Types.const_big a with Some n when B.compare (B.abs n) longest_step <= 0 -> own b | _ -> None)
  | Arith ((Add | Sub), a, b) when x.ty = TInt -> (
    match Types.const_big b with Some n when B.compare (B.abs n) longest_step <= 0 -> own a | _ -> None)
  | _ -> own x

let small_step (op : A.binop) x = (op = Add || op = Sub) && match Types.const_big x with Some n -> B.compare (B.abs n) longest_step <= 0 | None -> false

(* The ends that a step is tested at (runtime/include/snakehead/int.hpp, counted_least and counted_most): 61 bits, so that
   what is a little more or less, or a sum of two, is a small int without a test *)
let step_lo = B.neg (B.pow2 61)
let step_hi = B.pred (B.pow2 61)
let needs_test (r : R.range) = not (R.within step_lo step_hi r)

(* What is left of a range after the test *)
let tested (r : R.range) =
  let within b = R.bmin (R.bmax b (Fin step_lo)) (Fin step_hi) in
  R.make (within r.lo) (within r.hi)

let named_object (o : expr) = match o.e with
  | Self -> Some (-1)
  | Local v when (not v.boxed) && v.vglobal = None -> Some v.vid
  | _ -> None

(* The stores of a body being looked for (written) *)
type body_walk = {
  mark : Hir.stmt -> key -> R.range -> unit;  (** told of each store *)
  gives : Keys.key -> Hir.expr option -> R.range lazy_t -> unit;  (** told of the place, the expression, a step of the place itself, and the range, of each store and argument *)
  steps : Named.t;  (** the places that are stepped with a test *)
  awaited : Named.t;  (** the parameters that no call was met of, which take what is given here *)
  follow : bool;  (** whether nothing sees a value before the body's own next step *)
  known : place Keys.t;  (** what each place holds before the body *)
  found : R.result;  (** the ranges of the body's expressions *)
  mine_returned : key option;  (** the place that the body's result is *)
  out : place Keys.t ref;  (** what was found so far *)
}

(* The place [k] is given [r]. [settled]: where anything may see it *)
let add (walk : body_walk) k ~settled r =
  let { out; _ } = walk in
  out := Keys.update k (function
      | None -> Some { settled = (if settled then r else R.point B.zero); held = r }
      | Some p -> Some { settled = (if settled then R.hull p.settled r else p.settled); held = R.hull p.held r }) !out

(* What the objects named here hold is seen from here on *)
let settle (walk : body_walk) env = Mine.iter (fun (_, k) r -> add walk k ~settled:true r) env.mine; { env with mine = Mine.empty }

(* (the locals [ids] are given other values: what they named is so no more, and its fields are as they are) *)
let renamed (walk : body_walk) ids env =
  let gone, mine = Mine.partition (fun (o, _) _ -> List.mem o ids) env.mine in
  if Mine.is_empty gone then env else (ignore (settle walk { env with mine = gone }); { env with mine })

(* A field's place, where it is one that is looked at *)
let place (walk : body_walk) c (f : field) =
  if f.fty <> TInt then None else Option.bind (key c f) (fun k -> if Keys.mem k walk.known then Some k else None)

(* the field of an object that is not known to be one of those named, which may be any of them *)
let of_any (walk : body_walk) env k = Mine.fold (fun (_, k') r acc -> if k' = k then R.hull acc r else acc) env.mine (Keys.find k walk.known).settled

(* A field's range where it is read *)
let read (walk : body_walk) env (o : expr) k =
  match Option.bind (named_object o) (fun n -> Mine.find_opt (n, k) env.mine) with Some r -> r | None -> of_any walk env k

(* ... and where it is stored into *)
let store (walk : body_walk) env (o : expr) k r =
  let { follow; _ } = walk in
  let named = if follow then named_object o else None in
  add walk k ~settled:(named = None) r;
  let mine = Mine.mapi (fun (_, k') m -> if k' = k then R.hull m r else m) env.mine in   (* (as above) *)
  { env with mine = (match named with Some n -> Mine.add (n, k) r mine | None -> mine) }

(* What is stored by a step that is tested: past the bound it raises *)
let stepped_to (walk : body_walk) k x r = if Named.mem k walk.steps && (match step_of x with Some from -> Named.mem from walk.steps | None -> false) then tested r else r

(* An expression's range, with what the conditions around it said *)
let rec ev (walk : body_walk) env (x : expr) : R.range =
  let { found; _ } = walk in
  let r = R.of_expr found x in
  if x.ty <> TInt then (match R.type_range x.ty with Some t -> t | None -> r)
  else
    let own = match x.e with
      | Local v when R.factable v -> Vars.find_opt v.vid env.vars
      | Field (o, c, f) -> Option.map (read walk env o) (place walk c f)
      | Arith (op, a, b) when a.ty = TInt && b.ty = TInt ->
        Some (R.binop op (ev walk env a) (ev walk env b) ~exponent:(if op = A.Pow then R.const_exponent b else None))
      | Neg a when a.ty = TInt -> Some (R.neg (ev walk env a))
      | IfExp (c, a, b) ->
        let t, f = if quiet x then cuts walk env c else (env, env) in   (* (a call in a branch may store into what the test read) *)
        Some (R.hull (ev walk t a) (ev walk f b))
      | Call (Builtin { bk = Runtime; info = { bcall = CFunc "snakehead::abs_int"; _ } }, [ a ], _) -> Some (R.abs_ (ev walk env a))
      | Call (Builtin { bk = Runtime; info = { bcall = CFunc "snakehead::min_of<snakehead::Int>"; _ } }, [ a; b ], _) -> Some (R.min_ (ev walk env a) (ev walk env b))
      | Call (Builtin { bk = Runtime; info = { bcall = CFunc "snakehead::max_of<snakehead::Int>"; _ } }, [ a; b ], _) -> Some (R.max_ (ev walk env a) (ev walk env b))
      | _ -> None in
    match own with Some o -> R.meet o r | None -> r

(* what is known where the condition holds, and where it does not *)
and cuts (walk : body_walk) env (c : expr) : env * env =
  let { follow; _ } = walk in
  let into env (x : expr) (r : R.range) =
    match x.e with
    | Local v when R.factable v -> { env with vars = Vars.add v.vid r env.vars }
    | Field (o, c, f) when follow -> (
      match (named_object o, place walk c f) with
      | Some n, Some k -> { env with mine = Mine.add (n, k) r env.mine }
      | _ -> env)
    | _ -> env in
  let cut env (x : expr) (op : R.op) (other : R.range) =
    into env x (R.cut_by [ { R.fv = 0; fop = op; flo = other.lo; fhi = other.hi; fvars = [] } ] 0 (ev walk env x)) in
  (* x != n: where n is an end of what x may be, the end is the next *)
  let apart env (x : expr) (y : expr) =
    match Types.const_big y with
    | Some n when x.ty = TInt ->
      let r = ev walk env x in
      let lo = if r.lo = Fin n then R.Fin (B.add n B.one) else r.lo and hi = if r.hi = Fin n then R.Fin (B.pred n) else r.hi in
      if (lo == r.lo && hi == r.hi) || R.bcmp lo hi > 0 then env else into env x (R.make lo hi)
    | _ -> env in
  let differ env a b = if (a : expr).ty <> TInt || (b : expr).ty <> TInt then env else apart (apart env a b) b a in
  let pair env op (a : expr) (b : expr) =
    if a.ty <> TInt || b.ty <> TInt then env
    else let ra = ev walk env a and rb = ev walk env b in cut (cut env a op rb) b (R.turned op) ra in
  let rel (op : A.cmpop) = match op with Lt -> Some R.Lt | LtE -> Some R.Le | Gt -> Some R.Gt | GtE -> Some R.Ge | Eq -> Some R.Eq | _ -> None in
  if not (quiet c) then (env, env)
  else match c.e with
    | Compare (NotEq, a, b) -> (differ env a b, pair env R.Eq a b)
    | Compare (Eq, a, b) -> (pair env R.Eq a b, differ env a b)
    | Compare (op, a, b) -> (
      match rel op with
      | Some o -> (pair env o a b, match R.opposite o with Some n -> pair env n a b | None -> env)
      | None -> (env, env))
    | Chain (xs, ops) ->
      let rec go env = function
        | a :: (b :: _ as rest), op :: ops -> go (match rel op with Some o -> pair env o a b | None -> env) (rest, ops)
        | _ -> env in
      (go env (xs, ops), env)
    | And xs -> (List.fold_left (fun e y -> fst (cuts walk e y)) env xs, env)
    | Or xs -> (env, List.fold_left (fun e y -> snd (cuts walk e y)) env xs)
    | Not y -> let t, f = cuts walk env y in (f, t)
    | _ -> (env, env)

(* what the calls in the statement [s] give to parameters, whatever ran before them in it *)
let arguments (walk : body_walk) env (s : stmt) =
  let { gives; awaited; known; _ } = walk in
  let at = lazy (
    let env = settle walk env in
    match s.s with
    | Assign _ | AugLocal _ | Unpack _ | SetField _ | AugField _ | ExprStmt _ | If _ | Return _ | Raise _ | BaseInit _ -> env
    | _ -> { env with vars = (let ids = R.defined_ids [ s ] in Vars.filter (fun v _ -> not (List.mem v ids)) env.vars) }) in
  let give targets args =
    let rec go = function
      | Some k :: ks, (a : expr) :: xs ->
        (if Keys.mem k known || Named.mem k awaited then
           let r = ev walk (Lazy.force at) a in
           add walk k ~settled:true (stepped_to walk k a r));
        gives k (Some a) (lazy (ev walk (Lazy.force at) a));
        go (ks, xs)
      | None :: ks, _ :: xs -> go (ks, xs)
      | _ -> () in
    go (targets, args) in
  List.iter (iter_expr (fun (x : expr) -> match x.e with Call (callee, args, _) -> give (called callee args) args | _ -> ())) (stmt_exprs s);
  match s.s with BaseInit (m, args, _) -> give (List.map (fun p -> Some (meth_param m p)) m.msig.params) args | _ -> ()

(* Nothing is known of the locals [ids] *)
let forget ids env = { env with vars = Vars.filter (fun v _ -> not (List.mem v ids)) env.vars }

(* What [v] holds from here on *)
let give env (v : var) r = if R.factable v then { env with vars = Vars.add v.vid r env.vars } else env

(* What is known where two ways meet *)
let join (walk : body_walk) a b = match (a, b) with
  | None, e | e, None -> e
  | Some a, Some b ->
    Some { vars = Vars.merge (fun _ x y -> match (x, y) with Some x, Some y -> Some (R.hull x y) | _ -> None) a.vars b.vars;
           mine = Mine.merge (fun (_, k) x y -> match (x, y) with
               | Some x, Some y -> Some (R.hull x y)
               | Some x, None -> Some (R.hull x (of_any walk b k))
               | None, Some y -> Some (R.hull (of_any walk a k) y)
               | None, None -> None) a.mine b.mine }

(* the state after a block; None: its end is not reached *)
let rec block (walk : body_walk) env b = List.fold_left (fun env s -> match env with Some e -> stmt walk e s | None -> (* (code that does not run) *) stmt walk { vars = Vars.empty; mine = Mine.empty } s |> fun _ -> None) (Some env) b

(* A body, and what it leaves *)
and whole_body (walk : body_walk) env b = Option.iter (fun e -> ignore (settle walk e)) (block walk env b)

(* A statement: what is known after it, or None where nothing runs after it *)
and stmt (walk : body_walk) env (s : stmt) : env option =
  let { mark; gives; steps; known; found; mine_returned; _ } = walk in
  let comps = List.concat_map comp_blocks (stmt_exprs s) in
  let env = if comps = [] then env else forget (List.concat_map R.defined_ids comps) env in
  List.iter (whole_body walk { env with mine = Mine.empty }) comps;
  arguments walk env s;
  let after ok = if ok then env else settle walk env in
  match s.s with
  | Assign (v, x) -> let env = after (quiet x) in Some (renamed walk [ v.vid ] (give env v (ev walk env x)))
  | AugLocal (v, op, x) ->
    let env = after (v.vty = TInt && x.ty = TInt && whole_op op x && quiet x) in
    if v.vty <> TInt || x.ty <> TInt then Some (forget [ v.vid ] env)
    else
      let old = ev walk env { e = Local v; ty = TInt; loc = s.sloc } in
      let old = match R.local found v with Some i when not (Vars.mem v.vid env.vars) -> i.range | _ -> old in
      Some (give env v (R.binop op old (ev walk env x) ~exponent:(if op = A.Pow then R.const_exponent x else None)))
  | Unpack (vs, { e = TupleLit xs; _ }) when List.length vs = List.length xs ->
    let env = after (List.for_all quiet xs) in
    let rs = List.map (ev walk env) xs in
    Some (renamed walk (List.map (fun (v : var) -> v.vid) vs) (List.fold_left2 give env vs rs))
  | Unpack (vs, x) -> let ids = List.map (fun (v : var) -> v.vid) vs in Some (renamed walk ids (forget ids (after (quiet x))))
  | SetField (o, c, f, x) -> (
    let env = after (quiet x && quiet o && (match o.ty with TClass k -> not (is_protocol k) && k.chost = None | _ -> false)) in
    (if f.fty = TInt then Option.iter (fun k -> gives k (Some x) (lazy (ev walk env x))) (key c f));
    match place walk c f with Some k when !overlooked <> Some s.id -> let r = stepped_to walk k x (ev walk env x) in mark s k r; Some (store walk env o k r) | _ -> Some env)
  | AugField (o, c, f, op, x) -> (
    let env = after (f.fty = TInt && x.ty = TInt && whole_op op x && quiet x && quiet_field o c f) in
    (if f.fty = TInt then Option.iter (fun k -> gives k (if small_step op x then None else Some x) (lazy (R.none ""))) (key c f));
    match place walk c f with
    | Some k when !overlooked <> Some s.id ->
      let r = R.binop op (read walk env o k) (ev walk env x) ~exponent:(if op = A.Pow then R.const_exponent x else None) in
      let r = if Named.mem k steps && small_step op x then tested r else r in
      mark s k r;
      Some (store walk env o k r)
    | _ -> Some env)
  | ExprStmt x -> Some (after (quiet x))
  | If (c, a, b) ->
    let env = after (quiet c) in
    let t, f = cuts walk env c in
    join walk (block walk t a) (block walk f b)
  | Pass | SuperInit -> Some env
  | Return (Some x) ->
    let env = after (quiet x) in
    Option.iter (fun k ->
        if Keys.mem k known then add walk k ~settled:true (stepped_to walk k x (ev walk env x));
        gives k (Some x) (lazy (ev walk env x))) mine_returned;
    ignore (settle walk env);
    None
  | Return None | Raise _ | Break | Continue -> ignore (settle walk env); None
  | While (c, b) ->
    let env = forget (R.defined_ids [ s ]) (settle walk env) in
    let t, f = cuts walk env c in
    whole_body walk t b;
    Some (if R.has_break b then env else f)
  | _ ->
    let env = forget (R.defined_ids [ s ]) (settle walk env) in
    List.iter (whole_body walk env) (stmt_blocks s);
    Some env

(* The values a body gives the fields, each place's hull, when they hold what [known] says before it.
   [follow]: whether nothing sees a value before the body's own next step. [mark]: told of each store. [steps]: the places
   that are stepped with a test. [gives]: told of the place, the expression, a step of the place itself, and the range, of
   each store and argument. [awaited]: the parameters that no call was met of, which take what is given here *)
let written ?(mark = fun _ _ _ -> ()) ?(gives = fun _ _ _ -> ()) ?(steps = Named.empty) ?(awaited = Named.empty) ~follow (known : place Keys.t) ((params : param list), (body : stmt list)) : place Keys.t =
  let found = R.analyse ~params:(List.map (fun (p : param) -> p.pvar) params) body
      ~fields:(fun c f -> if f.fty <> TInt then None else Option.bind (key c f) (fun k -> Option.map (fun p -> p.held) (Keys.find_opt k known)))
      ~given:(fun v -> Option.bind (owner v) (fun k -> Option.map (fun p -> p.held) (Keys.find_opt k known)))
      ~result:(fun callee -> Option.bind (result_key callee) (fun k -> Option.map (fun p -> p.held) (Keys.find_opt k known))) in
  let mine_returned = returned body in
  let out = ref Keys.empty in
  let walk = { mark; gives; steps; awaited; follow; known; found; mine_returned; out } in
  whole_body walk { vars = Vars.empty; mine = Mine.empty } body;
  !out

(* -- the fixed point ---------------------------------------------------------------------- *)

(* Whether every value of [a] is one of [b] *)
let inside (a : R.range) (b : R.range) = R.bcmp b.lo a.lo <= 0 && R.bcmp a.hi b.hi <= 0
let fits = R.in_small

(* From the third round a bound that grows goes to the next of these, or of the constants that the place is compared with
   (compared_with), and past the last there is none. (Not to all of the program's constants, which may be thousands: what a
   clamp brings back is found again by the round down) *)
let bounds = List.sort B.compare (List.concat_map (fun k -> let n = B.pow2 k in [ B.pred n; B.neg n ]) [ 8; 16; 32; 48 ])

(* Fields may still wait for each other, one a round: a chain of them longer than this has no ranges *)
let most_rounds = 24

let widen bounds (old : R.range) (r : R.range) : R.range =
  let up b = match List.find_opt (fun n -> R.bcmp (R.Fin n) b >= 0) bounds with Some n -> R.Fin n | None -> R.PosInf in
  let down b = match List.find_opt (fun n -> R.bcmp (R.Fin n) b <= 0) (List.rev bounds) with Some n -> R.Fin n | None -> R.NegInf in
  R.make (if R.bcmp r.lo old.lo < 0 then down r.lo else old.lo) (if R.bcmp r.hi old.hi > 0 then up r.hi else old.hi)

(* The constants that a parameter or a field is compared with, and their neighbours: `if n != 1: f(n - 1)` ends at 1, which no
   round down finds, as the test takes away one value and not all that are past it. The first few *)
let compared_with all : B.t list Keys.t =
  let found = ref Keys.empty in
  let note (x : expr) (y : expr) =
    match Types.const_big y, step_of x with
    | Some n, Some k when B.bit_length n <= 48 ->
      found := Keys.update k (fun ns ->
          let ns = Option.value ns ~default:[] in
          if List.length ns >= 8 || List.exists (B.equal n) ns then Some ns else Some (n :: ns)) !found
    | _ -> () in
  let rec along = function a :: (b :: _ as rest) -> note a b; note b a; along rest | _ -> () in
  List.iter (fun ((_ : param list), b) -> List.iter (iter_stmt (fun s ->
      List.iter (iter_expr (fun (x : expr) -> match x.e with
          | Compare (_, a, b) when a.ty = TInt && b.ty = TInt -> along [ a; b ]
          | Chain (xs, _) -> along xs
          | _ -> ())) (stmt_exprs s))) b) all;
  Keys.map (fun ns -> List.concat_map (fun n -> [ B.pred n; n; B.add n B.one ]) ns) !found

(* What a body stores into and reads *)
let touched (known : place Keys.t) ((params : param list), (b : stmt list)) =
  let stores = ref [] and reads = ref [] in
  let add l c (f : field) = if f.fty = TInt then match key c f with Some k when Keys.mem k known && not (List.mem k !l) -> l := k :: !l | _ -> () in
  let give k = if Keys.mem k known && not (List.mem k !stores) then stores := k :: !stores in
  Option.iter give (returned b);
  List.iter (fun (p : param) -> Option.iter (fun k -> if Keys.mem k known then reads := k :: !reads) (owner p.pvar)) params;
  List.iter (iter_stmt (fun s ->
      (match s.s with
       | BaseInit (m, _, _) -> List.iter (fun p -> give (meth_param m p)) m.msig.params
       | SetField (_, c, f, _) -> add stores c f
       | AugField (_, c, f, _, _) -> add stores c f; add reads c f
       | _ -> ());
      List.iter (iter_expr (fun (x : expr) -> match x.e with
         | Field (_, c, f) -> add reads c f
         | Call (callee, args, _) ->
           List.iter (Option.iter give) (called callee args);
           Option.iter (fun k -> if Keys.mem k known && not (List.mem k !reads) then reads := k :: !reads) (result_key callee)
         | _ -> ())) (stmt_exprs s))) b;
  (!stores, !reads)

(* [awaited]: the parameters that have no value before a call gives them one. What no call that runs gives one is of a function
   that does not run, and is as if it were given zero: every body is looked at in the end *)
let solve ?(steps = Named.empty) ?(awaited = Named.empty) ~follow (first : place Keys.t) all : place Keys.t =
  let zero = { settled = R.point B.zero; held = R.point B.zero } in
  let writers = List.filter_map (fun body -> match touched (Named.fold (fun k known -> Keys.add k zero known) awaited first) body with [], _ -> None | stores, reads -> Some (body, stores @ reads)) all in
  (* each body's stores, as long as the places that it names say what they did *)
  let last = List.map (fun (((params, _) as body), names) ->
      (body, names, List.filter (fun k -> Named.mem k awaited) (List.filter_map (fun (p : param) -> owner p.pvar) params), ref None)) writers in
  let limits = compared_with all in
  let bounds_of k = match Keys.find_opt k limits with Some ns -> List.sort_uniq B.compare (ns @ bounds) | None -> bounds in
  let waiting = ref awaited and first = ref first in
  let collect known =
    List.fold_left (fun acc (body, names, own, memo) ->
        if List.exists (fun k -> Named.mem k !waiting && not (Keys.mem k known)) own then acc else
        let given = List.map (fun k -> (Keys.find_opt k known, Named.mem k !waiting)) names in
        let out = match !memo with
          | Some (g, out) when g = given -> out
          | _ -> let out = written ~steps ~awaited:!waiting ~follow known body in memo := Some (given, out); out in
        Keys.union (fun _ a b -> Some { settled = R.hull a.settled b.settled; held = R.hull a.held b.held }) acc out)
      (Keys.filter (fun k _ -> Keys.mem k known) !first) last in
  let holds known = Keys.for_all (fun k (p : place) -> match Keys.find_opt k known with Some q -> inside p.settled q.settled && inside p.held q.held | None -> false) (collect known) in
  let rec grow turn known =
    let found = collect known in
    let next = Keys.mapi (fun k (p : place) ->
        let q = Keys.find k found in
        let one a b = if inside b a then a else if turn < 2 then R.hull a b else widen (bounds_of k) a b in
        let settled = one p.settled q.settled in
        let next = { settled; held = R.hull settled (one p.held q.held) } in
        (* (the widening may pass the end, which no step does) *)
        if Named.mem k steps then { settled = tested next.settled; held = tested next.held } else next) known in
    let next = Keys.union (fun _ a _ -> Some a) next (Keys.filter (fun k _ -> Named.mem k !waiting && not (Keys.mem k known)) found) in
    (* (one past the small ints is an int as any other, and what is read of it has no range; not yet in the first rounds, where
       a place has too few of its values: 100 // n while n is zero alone) *)
    let early = turn < 2 && Keys.exists (fun _ p -> not (fits p.held)) next in
    let next = Keys.filter_map (fun k p -> if fits p.held then Some p else if early then Keys.find_opt k known else None) next in
    (* (a place that is out is not waited for: its function runs) *)
    waiting := Named.filter (fun k -> Keys.mem k next || not (Keys.mem k known || Keys.mem k found)) !waiting;
    let left = Named.filter (fun k -> not (Keys.mem k next)) !waiting in
    if not early && Keys.equal ( = ) next known then
      if Named.is_empty left then known
      else begin
        let zeros known = Named.fold (fun k known -> Keys.add k zero known) left known in
        waiting := Named.empty;
        first := zeros !first;
        grow (turn + 1) (zeros next)
      end
    else if turn < most_rounds then grow (turn + 1) next
    else begin
      (* what still grows is out, with all that is stored beside a read of it *)
      let out = Hashtbl.create 16 in
      let gone k = Hashtbl.mem out k || not (Keys.mem k next) in
      Keys.iter (fun k p -> if Keys.find_opt k next <> Some p then Hashtbl.replace out k ()) known;
      let rec spread () =
        let before = Hashtbl.length out in
        List.iter (fun (_, names, _, _) -> if List.exists gone names then List.iter (fun k -> Hashtbl.replace out k ()) names) last;
        if Hashtbl.length out > before then spread () in
      spread ();
      Keys.filter (fun k _ -> not (gone k)) next
    end in
  let known = grow 0 !first in
  waiting := Named.empty;
  (* once down: what the widening gave too much, where the smaller ranges hold too *)
  let less = Keys.map (fun (p : place) -> { p with held = R.hull p.settled p.held }) (collect known) in
  if holds less then less else if holds known then known else Keys.empty

(* -- counters ------------------------------------------------------------------------------ *)

(* The bits of a constant stored: nearly 2**54 steps of [longest_step] from there to the end of the small ints *)
let most_bits = 48

(* The places that may be stepped, given the ranges [known]: each value stored is within 2**48, or a step from one of them.
   (Not one that is only a small int, which may be near the end: the program would stop where nothing counted) *)
let stepping (first : place Keys.t) ~awaited known all : Named.t =
  let given = ref [] in
  let near = R.within (B.neg (B.pow2 most_bits)) (B.pow2 most_bits) in
  let gives k x r = if (Keys.mem k first || Named.mem k awaited) && not (Keys.mem k known) then
      given := (k, match x with
        | None -> `Step k
        | Some _ when near (Lazy.force r) -> `Near
        | Some x -> match step_of x with Some from -> `Step from | None -> `Other) :: !given in
  List.iter (fun body -> ignore (written ~gives ~follow:true known body)) all;
  let rec keep set =
    let next = Named.filter (fun k -> List.for_all (fun (k', how) -> k' <> k || match how with
        | `Near -> true | `Other -> false | `Step from -> Named.mem from set) !given) set in
    if Named.equal next set then set else keep next in
  keep (List.fold_left (fun set (k, _) -> if (match Keys.find_opt k first with Some p -> near p.held | None -> true) then Named.add k set else set) Named.empty !given)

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
  counters := Keys.empty;
  params := Keys.empty;
  stepped := Named.empty;
  Hashtbl.iter (fun _ all -> List.iter (fun ((v : var), _) -> v.raw <- false) all) owners;
  Hashtbl.reset owners;
  Hashtbl.reset returns;
  Hashtbl.reset named_only;
  if whole ~unseen = None then begin
    let all = bodies p in
    let alone r = { settled = r; held = r } in
    let fields = List.fold_left (fun acc (k, r) -> match r with Ok r -> Keys.add k (alone r) acc | Error _ -> acc) Keys.empty (fields p all) in
    let given = parameters p all in
    List.iter (fun (what, k, _) -> match what with
        | `Param (v : var) -> Hashtbl.replace owners v.vid ((v, k) :: Option.value (Hashtbl.find_opt owners v.vid) ~default:[])
        | `Result (s :: _ as b) -> Hashtbl.replace returns s.id (b, k)
        | `Result [] -> ()) given;
    let args = List.fold_left (fun acc (_, k, _) -> Named.add k acc) Named.empty given in
    let awaited = List.fold_left (fun acc (_, k, r) -> if r = None then Named.add k acc else acc) Named.empty given in
    let given_first = List.fold_left (fun acc (_, k, r) -> match r with Some r -> Keys.add k (alone r) acc | None -> acc) Keys.empty given in
    let first = Keys.union (fun _ a _ -> Some a) fields given_first in
    if not (Keys.is_empty first && Named.is_empty awaited) then begin
      let follow = follow () in
      (* (a place that is stepped gives others a range, and those may let another be stepped) *)
      let rec more turn steps known =
        let steps' = Named.union steps (stepping first ~awaited known all) in
        if turn = 0 || Named.equal steps' steps then (steps, known)
        else
          let known' = solve ~steps:steps' ~awaited ~follow first all in
          if Keys.cardinal known' <= Keys.cardinal known then (steps, known) else more (turn - 1) steps' known' in
      let steps, known = more 3 Named.empty (solve ~awaited ~follow first all) in
      let of_fields want = Keys.filter (fun k _ -> Keys.mem k fields && Named.mem k steps = want) known in
      proven := of_fields false;
      counters := Keys.map (fun (p : place) -> p.held) (of_fields true);
      params := Keys.filter_map (fun k (p : place) -> if Named.mem k args then Some p.held else None) known;
      stepped := Named.filter (fun k -> Keys.mem k !params) steps;
      List.iter (fun (what, k, _) -> match what with `Param (v : var) when Keys.mem k !params -> v.raw <- true | _ -> ()) given
    end;
    Option.iter (fun k -> proven := Keys.update k (Option.map (fun (p : place) ->
        match p.held.hi with Fin n -> { p with held = R.make p.held.lo (Fin (B.pred n)) } | _ -> p)) !proven) !narrowed;
  end

(* Whether a function may allocate, with these ranges (Effects.allocations_again) *)
let allocations (p : program) =
  if not (Keys.is_empty !proven && Keys.is_empty !counters && Keys.is_empty !params) then
    Effects.allocations_again { field = range; given = param; result } p

(* -- for a checker ------------------------------------------------------------------------- *)

(* What the fields of the table hold before the first store, and every store into one, once [program] has run *)
let evidence (p : program) : (key * R.range) list * store list =
  let all = bodies p in
  let first = List.filter_map (fun (k, r) -> match r with Ok r when Keys.mem k !proven -> Some (k, r) | _ -> None) (fields p all) in
  let alone ranges = Keys.map (fun r -> { settled = r; held = r }) ranges in
  let known = Keys.union (fun _ a _ -> Some a) !proven (Keys.union (fun _ a _ -> Some a) (alone !counters) (alone !params)) in
  let steps = Keys.fold (fun k _ steps -> Named.add k steps) !counters !stepped in
  let found = ref [] in
  let mark at into what = if Keys.mem into !proven then found := { at; into; what } :: !found in
  List.iter (fun body -> ignore (written ~mark ~steps ~follow:(follow ()) known body)) all;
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
