(* SPDX-License-Identifier: MIT *)
(* The register VM's backend (docs/design/microcontroller.md sections 3 to 8): the checked
   program (HIR) as an image of 32-bit instructions for runtime/vm. A prototype: it covers
   ints, floats, bools, strs, None, lists, dicts (int or str keys), tuples, classes (fields,
   methods, single inheritance, virtual calls, dataclasses), exceptions (raise, try/except/
   finally), functions and module variables; anything else is an error naming what is not
   supported yet. Registers are typed by the compiler: an instruction says how it reads
   them (section 4). *)

open Hir
module A = Syntax.Ast

exception Unsupported of loc * string

let unsupported loc fmt = Printf.ksprintf (fun s -> raise (Unsupported (loc, s))) fmt

(* -- opcodes (runtime/vm/opcodes.def, in its order) ------------------------------------ *)

let ops =
  [| "NOP"; "MOV"; "LOADK"; "LOADI"; "LOADNIL"; "LOADB"; "GETG"; "SETG"; "ADDI"; "SUBI"; "MULI"; "FDIVI"; "MODI";
     "POWI"; "BAND"; "BOR"; "BXOR"; "SHL"; "SHR"; "NEGI"; "INVI"; "ADDF"; "SUBF"; "MULF"; "DIVF"; "FDIVF"; "MODF";
     "POWF"; "NEGF"; "I2F"; "DIVI"; "EQI"; "NEI"; "LTI"; "LEI"; "GTI"; "GEI"; "EQF"; "NEF"; "LTF"; "LEF"; "GTF";
     "GEF"; "EQS"; "NES"; "LTS"; "LES"; "GTS"; "GES"; "CMPIF"; "EQT"; "IS"; "NOT"; "JMP"; "JT"; "JF"; "LOOP"; "CALL";
     "CALLV"; "CALLN"; "RET"; "RET0"; "NEW"; "GETF"; "SETF"; "NEWLIST"; "LGET"; "LSET"; "LAPPEND";
     "LGETI"; "LGETF"; "LGETB"; "LGETR"; "LSETI"; "LSETF"; "LSETB"; "LSETR"; "LAPPENDI"; "LAPPENDF"; "LAPPENDB";
     "LAPPENDR"; "LLEN"; "LIN";
     "LSLICE"; "NEWDICT"; "DGET"; "DSET"; "DIN"; "DLEN"; "DDEL"; "DKEYS"; "DVALUES"; "DITEMS"; "NEWTUP"; "TGET";
     "STRLEN"; "SGET"; "CONCAT"; "STRMUL"; "SLICE"; "SIN"; "JOIN"; "TOSTR"; "REPR"; "FIXED"; "PRINT"; "TRUTH";
     "RAISE"; "RERAISE"; "NEWEXC"; "EXCSTR"; "F2I"; "PARSEI"; "PARSEF"; "ABSI"; "ABSF"; "ISINST"; "ECHO"; "CHECK"; "NOTNONE";
     "GEN"; "YIELD"; "RESUME"; "FUNC"; "BIND"; "BINDV"; "CALLF";
     "JFEQI"; "JFNEI"; "JFLTI"; "JFLEI"; "JFGTI"; "JFGEI"; "JFEQF"; "JFNEF"; "JFLTF"; "JFLEF"; "JFGTF"; "JFGEF";
     "FORLT"; "FORGT"; "BOX"; "ANYIS"; "UNBOX"; "DYN"; "DYNTO"; "HALT" |]

let op_table = Hashtbl.create 128
let () = Array.iteri (fun i n -> Hashtbl.replace op_table n i) ops
let op n = match Hashtbl.find_opt op_table n with Some i -> i | None -> failwith ("vmgen: no opcode " ^ n)

(* -- the image's tables ---------------------------------------------------------------- *)

(* A table of keys, each given the next index the first time. *)
type 'a table = { idx : (string, int) Hashtbl.t; mutable items : 'a list (* reversed *); mutable n : int }

let table () = { idx = Hashtbl.create 16; items = []; n = 0 }

let intern t key item =
  match Hashtbl.find_opt t.idx key with
  | Some i -> i
  | None ->
    let i = t.n in
    Hashtbl.replace t.idx key i;
    t.items <- item () :: t.items;
    t.n <- i + 1;
    i

let items t = List.rev t.items

type const = KInt of int64 | KFloat of float | KStr of string

type tdesc = DInt | DFloat | DBool | DNone | DStr | DList of int | DDict of int * int | DClass of int | DOpt of int
           | DTuple of int list | DExc | DGen | DFn | DAny

type img = {
  consts : const table;
  types : tdesc table;
  funcrefs : string table;
  classrefs : string table;
  globals : (string * int) table;
  natives : string table;
  mutable funcs : (Buffer.t * Buffer.t) list;  (* reversed: each record's head, then its code and tables *)
  mutable nfuncs : int;
  mutable classes : Buffer.t list;  (* reversed *)
  mutable nclasses : int;
}

let new_img () =
  { consts = table (); types = table (); funcrefs = table (); classrefs = table (); globals = table (); natives = table ();
    funcs = []; nfuncs = 0; classes = []; nclasses = 0 }

let img = ref (new_img ())

let const_index k =
  let key = match k with
    | KInt n -> "i" ^ Int64.to_string n
    | KFloat f -> "f" ^ Int64.to_string (Int64.bits_of_float f)
    | KStr s -> "s" ^ s in
  intern !img.consts key (fun () -> k)

(* -- names ----------------------------------------------------------------------------- *)

let func_link (f : func) = f.fmod ^ "." ^ f.name
let meth_link (m : meth) = m.mcls.cmod ^ "." ^ (generic_of m.mcls).cname ^ "." ^ m.mname
let class_link (c : cls) = if c.cbuiltin then c.cname else c.cmod ^ "." ^ (generic_of c).cname
let global_link (v : var) = (match v.vglobal with Some m -> m | None -> "") ^ "." ^ v.vname
let dc_init_link (c : cls) = class_link c ^ ".__init__"

(* Closures may share a name (two functions may each have a helper): theirs has their place. *)
let closure_keys : (string, unit) Hashtbl.t = Hashtbl.create 16
let is_closure (f : func) = Hashtbl.mem closure_keys (func_key f)
let fn_link (f : func) = if is_closure f then Printf.sprintf "%s@%d:%d" (func_link f) f.floc_.line f.floc_.col else func_link f

(* The dynamic operations (Hir.Dyn), numbered as snakehead::dyn::Op *)
let dyn_ops = Semantic.Dynamic.ops

(* The natives runtime/vm/vm.cpp has (its native_table; tests/vm_test.py checks the two lists
   are the same): a call of another is refused here, not when the image is loaded. *)

let natives_known =
  [
    "chr"; "dict.clear"; "fixed.f32"; "fixed.op"; "dict.get"; "dict.pop"; "list.clear"; "list.copy"; "list.extend";
    "list.insert"; "list.pop"; "list.repeat"; "list.reverse"; "list.sort_by_f"; "list.sort_by_i";
    "list.sort_by_s"; "list.sort_f"; "list.sort_i"; "list.sort_s"; "max2_f"; "max2_i"; "max_by_f";
    "max_by_i"; "max_by_s"; "max_f"; "max_i"; "min2_f"; "min2_i"; "min_by_f"; "min_by_i"; "min_by_s";
    "min_f"; "min_i"; "ord"; "round"; "set.inplace"; "sorted_by_f"; "sorted_by_i"; "sorted_by_s"; "sorted_f";
    "sorted_i"; "sorted_s"; "str.capitalize"; "str.center"; "str.chars"; "str.count"; "str.endswith";
    "str.find"; "str.isalpha"; "str.isdigit"; "str.islower"; "str.isspace"; "str.isupper"; "str.join";
    "str.ljust"; "str.lower"; "str.lstrip"; "str.replace"; "str.rjust"; "str.rstrip"; "str.split";
    "str.startswith"; "str.strip"; "str.title"; "str.upper"; "str.zfill"; "sum_f"; "sum_i";
    "type.name"; "vm.collect"; "vm.live_bytes"; "exc.setargs"; "exc.with_cause"; "exc.system_exit"; "exc.value";
    "exc.repr"; "exc.cause"; "exc.context"; "exc.suppress_context"; "exc.enter"; "exc.leave"; "gen.check_sent"; "exc.handling"; "exc.reraise"; "exc.repr_or_none"; "exc.str_or_none"
  ]

let classref (c : cls) = intern !img.classrefs (class_link c) (fun () -> class_link c)
let funcref name = intern !img.funcrefs name (fun () -> name)

(* A generic function's or method's instance for these type arguments: its link, the instance
   compiled before the image is written (set below, where functions are compiled) *)
let request_func : (A.loc -> func -> ty list -> string) ref = ref (fun _ _ _ -> assert false)
let request_meth : (A.loc -> meth -> ty list -> string) ref = ref (fun _ _ _ -> assert false)
let request_closure : (A.loc -> func -> string) ref = ref (fun _ _ -> assert false)
let native name = intern !img.natives name (fun () -> name)

let is_exception_class (c : cls) =
  let rec up (c : cls) = (c.cbuiltin && c.cname = "BaseException") || match c.base with Some b -> up b | None -> false in
  up c

(* -- types ----------------------------------------------------------------------------- *)

type kind = KI | KF | KR

(* A generic function's (or method's) instance is compiled for its type arguments, as C++
   instantiates a template: while its body is, each type parameter stands for its argument
   (docs/design/microcontroller.md, 4.4). *)
let tsubst : (string * ty) list ref = ref []

(* t with the type parameters in it replaced (a class's own type arguments are left: the VM's
   objects of a generic class are its generic's) *)
let rec resolve (t : ty) =
  match t with
  | TVar n -> (match List.assoc_opt n !tsubst with Some u -> u | None -> t)
  | TClass _ -> t
  | t -> Semantic.Types.map_ty resolve t

let rec base_ty (t : ty) =
  match t with
  | TVar n when (match List.assoc_opt n !tsubst with Some (TVar _) | None -> false | Some _ -> true) -> base_ty (List.assoc n !tsubst)
  | TLiteral (b, _) -> base_ty b
  | TFixed f -> if fixed_is_float f then TFloat else TInt
  | TSet _ -> TAny   (* a set of dynamic code (runtime/vm/dynamic.inc), its elements Anys *)
  | TEnum _ -> TInt
  | t -> t

let kind_of t = match base_ty t with TInt | TBool -> KI | TFloat -> KF | _ -> KR

(* a set[T]: a set of dynamic code, its elements boxed (any_box) on the way in *)
let is_set (t : ty) = match t with TSet _ -> true | _ -> false
let any_box (x : expr) = match base_ty x.ty with TAny -> x | _ -> Semantic.Builtin_facts.call AnyBox TAny x.loc [ x ]

(* How a list keeps elements of type t (runtime/vm/opcodes.def): 0 W (an 8-byte word), 1 I (int),
   2 F (float), 3 B (bool, a byte), 4 R (a reference, pointer-wide). *)
let list_kind t =
  match base_ty t with
  | TInt -> 1
  | TFloat -> 2
  | TBool -> 3
  | TStr | TList _ | TDict _ | TTuple _ | TClass _ | TDictView _ | TIter _ | TGen _ | TFunc _ -> 4
  | TOptional e when kind_of e = KR -> 4
  | _ -> 0

let dict_kind loc which t =
  match base_ty t with
  | TDict (k, v) -> list_kind (match which with `Key -> k | `Value -> v)
  | t -> unsupported loc "the keys or values of a %s in the VM" (ty_name t)

(* get, set and append for a list of elements of type t *)
let list_op name t = name ^ [| ""; "I"; "F"; "B"; "R" |].(list_kind t)
let elt_of loc t =
  match base_ty t with
  | TList e -> e
  | TDictView (VKeys, k, _) -> k
  | TDictView (VValues, _, v) -> v
  | TDictView (VItems, k, v) -> TTuple [ k; v ]
  | t -> unsupported loc "elements of a %s in the VM" (ty_name t)

(* a type's name as CPython names it *)
let rec py_name (t : ty) =
  match base_ty t with
  | TInt -> "int" | TFloat -> "float" | TBool -> "bool" | TStr -> "str" | TNone -> "NoneType"
  | TList _ -> "list" | TDict _ -> "dict" | TTuple _ -> "tuple" | TFunc _ -> "function"
  | TClass c -> c.cname
  | TOptional t -> py_name t ^ " | NoneType"
  | t -> ty_name t

(* A union (int | None, int | str) is held as an Any (docs/design/microcontroller.md, 4.4): one
   word, each member boxed as dynamic code boxes it, so that None, an int and a float stay
   apart without a tag of their own. Members an Any cannot tell apart from another (an enum's
   int, a fixed-width int, a type variable) or holds converted (a tuple) are not yet. *)
let union_member_ok (t : ty) =
  match t with
  | TInt | TFloat | TBool | TNone | TStr | TList _ | TDict _ | TAny -> true
  | TClass c -> c.chost = None && not c.value
  | _ -> false

let union_ok (t : ty) = match t with TUnion ts -> List.for_all union_member_ok ts | _ -> false

let rec type_index loc (t : ty) : int =
  let t = base_ty t in
  let d = match t with
    | TInt -> DInt
    | TFloat -> DFloat
    | TBool -> DBool
    | TNone -> DNone
    | TStr -> DStr
    | TList e -> DList (type_index loc e)
    | TDict (k, v) -> DDict (type_index loc k, type_index loc v)
    | TTuple ts -> DTuple (List.map (type_index loc) ts)
    | TOptional e -> DOpt (type_index loc e)
    | TClass c when c.cbuiltin -> DExc
    | TClass c -> DClass (classref c)
    | TDictView (VKeys, k, _) -> DList (type_index loc k)
    | TDictView (VValues, _, v) -> DList (type_index loc v)
    | TDictView (VItems, k, v) -> DList (type_index loc (TTuple [ k; v ]))
    | TIter _ | TGen _ -> DGen
    | TFunc _ -> DFn
    | TAny -> DAny
    | TUnion _ when union_ok t -> DAny
    | t -> unsupported loc "values of type %s in the VM" (ty_name t) in
  let key = match d with
    | DInt -> "i" | DFloat -> "f" | DBool -> "b" | DNone -> "n" | DStr -> "s" | DExc -> "e" | DGen -> "g" | DFn -> "F" | DAny -> "a"
    | DList e -> Printf.sprintf "l%d" e
    | DDict (k, v) -> Printf.sprintf "d%d,%d" k v
    | DClass c -> Printf.sprintf "c%d" c
    | DOpt e -> Printf.sprintf "o%d" e
    | DTuple ts -> "t" ^ String.concat "," (List.map string_of_int ts) in
  intern !img.types key (fun () -> d)

(* a tuple's type, for the collector (NEWTUP, DITEMS): none (all ones, its fields traced
   conservatively) for one the table cannot hold *)
let tuple_type loc t = try type_index loc t with Unsupported _ -> 0xffffffff

(* the type of a dict's items: DITEMS gives it to the tuples it makes *)
let items_type loc t =
  match base_ty t with
  | TDict (k, v) -> tuple_type loc (TTuple [ k; v ])
  | t -> unsupported loc "the items of a %s in the VM" (ty_name t)

(* the modules the image is compiled from: a global of any other (sys.argv) is not in the VM *)
let own_modules : (string, unit) Hashtbl.t = Hashtbl.create 4

let global_index loc (v : var) =
  (match v.vglobal with
   | Some m when Hashtbl.length own_modules > 0 && not (Hashtbl.mem own_modules m) ->
     unsupported loc "%s of the module %s in the VM" v.vname m
   | _ -> ());
  let ty = type_index loc v.vty in
  intern !img.globals (global_link v) (fun () -> (global_link v, ty))

(* -- classes --------------------------------------------------------------------------- *)

(* A script class's fields, its bases' first (the object's layout). *)
let rec all_fields (c : cls) : field list =
  let c = generic_of c in
  (match c.base with Some b when not b.cbuiltin -> all_fields b | _ -> []) @ c.fields

let field_index loc (c : cls) name =
  let rec find i = function
    | [] -> unsupported loc "the field %s of %s" name c.cname
    | (f : field) :: _ when f.fname = name -> i
    | _ :: rest -> find (i + 1) rest in
  find 0 (all_fields c)

(* Its methods' names, its bases' slots first: the vtable. *)
let rec vtable_names (c : cls) : string list =
  let c = generic_of c in
  let up = match c.base with Some b when not b.cbuiltin -> vtable_names b | _ -> [] in
  (* (a generic method has none: each call names its instance) *)
  up @ List.filter_map (fun (m : meth) -> if List.mem m.mname up || m.mast.type_params <> [] then None else Some m.mname) c.methods

let vslot loc (m : meth) =
  let rec find i = function
    | [] -> unsupported loc "the method %s" m.mname
    | n :: _ when n = m.mname -> i
    | _ :: rest -> find (i + 1) rest in
  find 0 (vtable_names m.mcls)

(* -- the function being compiled ------------------------------------------------------- *)

type handler = { hstart : int; hend : int; htarget : int; hcls : int; hreg : int }

type loop = {
  mutable breaks : int list;  (* the jumps to patch to the loop's end *)
  mutable conts : int list;  (* the jumps to patch to its continue point *)
  finally_depth : int;  (* how many finally bodies are open outside it *)
}

(* What a return, break or continue leaving a region runs first: a finally body, or the close()
   of the generator a for loop runs over (in that register). *)
type cleanup =
  | Fin of stmt list
  | Close of int
  | Exit of int * meth * (int * int) list ref
      (** a with's __exit__(None, None, None) on its manager (in that register); the code ranges
          it was copied to, which the with's handler leaves out (what that __exit__ raises is
          not given to it again) *)
  | Handled of int
      (** an except clause's body (or a finally run with an exception): the exception handled
          before it (in that register) is the one being handled again (exc.leave) *)

type fc = {
  mutable code : int array;
  mutable pc : int;
  vars : (int, int) Hashtbl.t;
  mutable top : int;
  mutable maxreg : int;
  mutable lines : (int * int) list;  (* reversed *)
  mutable line : int;
  mutable handlers : handler list;  (* in order *)
  mutable loops : loop list;
  mutable finallies : cleanup list;  (* the cleanups of the statements around, innermost first *)
  echo : bool;  (* the REPL's chunk: echo an expression statement's value *)
  mutable self_reg : int;  (* where self is: 0 in a method, after the captures in a closure *)
  mutable yields : ty;  (** a generator function's: what it yields (TNone otherwise) *)
  mutable rtypes : (int * ty) list;
      (** the registers that only ever hold one variable's values (given before the code), with
          its type: the collector traces them by it (docs/design/moving_gc.md, 4.5) *)
}

let new_fc ~echo = { code = Array.make 64 0; pc = 0; vars = Hashtbl.create 16; top = 0; maxreg = 0; lines = []; line = 0;
                     handlers = []; loops = []; finallies = []; echo; self_reg = 0; yields = TNone; rtypes = [] }

let word fc w =
  if fc.pc >= Array.length fc.code then begin
    let c = Array.make (2 * Array.length fc.code) 0 in
    Array.blit fc.code 0 c 0 fc.pc;
    fc.code <- c
  end;
  fc.code.(fc.pc) <- w land 0xffffffff;
  fc.pc <- fc.pc + 1

let reg_check loc r = if r > 255 then unsupported loc "a function that needs more than 256 registers"

let abc fc o a b c = word fc (op o lor (a lsl 8) lor (b lsl 16) lor (c lsl 24))
let abx fc o a bx = word fc (op o lor (a lsl 8) lor ((bx land 0xffff) lsl 16))

(* a jump to patch: its position *)
let jump fc o a =
  let at = fc.pc in
  abx fc o a 0;
  at

(* the jumps whose offset is the word after them (32 bits, from the instruction after it) *)
let wide_jump o = String.length o > 2 && (String.sub o 0 2 = "JF" && String.length o = 5 || o = "FORLT" || o = "FORGT")

let patch fc at target =
  if wide_jump ops.(fc.code.(at) land 0xff) then fc.code.(at + 1) <- (target - (at + 2)) land 0xffffffff
  else
  let off = target - (at + 1) in
  if off < -32768 || off > 32767 then failwith "vmgen: a jump too long";
  fc.code.(at) <- (fc.code.(at) land 0xffff) lor (((off + 32768) land 0xffff) lsl 16)

let jump_to fc o a target =
  let at = jump fc o a in
  patch fc at target

let here fc = fc.pc

let temp loc fc =
  let r = fc.top in
  reg_check loc r;
  fc.top <- r + 1;
  if fc.top > fc.maxreg then fc.maxreg <- fc.top;
  r

let temps loc fc n =
  let r = fc.top in
  reg_check loc (r + n);
  fc.top <- r + n;
  if fc.top > fc.maxreg then fc.maxreg <- fc.top;
  r

(* a REPL chunk: a later chunk may override any method in a subclass, so every method call
   goes through the vtable *)
let late_bind = ref false

(* what the line numbers the image records start from: a REPL chunk's are its own *)
let line_base = ref 0

let at_line fc (l : loc) =
  if l.line > 0 && l.line <> fc.line then begin
    fc.line <- l.line;
    fc.lines <- (fc.pc, l.line - !line_base) :: fc.lines
  end

let reg_of loc fc (v : var) =
  match Hashtbl.find_opt fc.vars v.vid with
  | Some r -> r
  | None ->
    if v.vforward <> None then unsupported loc "a closure reading %s before it is assigned in the VM" v.vname;
    let r = temp loc fc in
    Hashtbl.replace fc.vars v.vid r;
    r

(* -- the locals: given registers before the code --------------------------------------- *)

let rec vars_of_stmts acc (ss : stmt list) = List.fold_left vars_of_stmt acc ss

and vars_of_stmt acc (s : stmt) =
  let v acc (x : var) = if x.vglobal = None && not (List.memq x acc) then x :: acc else acc in
  let e = vars_of_expr in
  match s.s with
  | Assign (x, ex) -> e (v acc x) ex
  | AugLocal (x, _, ex) -> e (v acc x) ex
  | Unpack (xs, ex) -> e (List.fold_left v acc xs) ex
  | ForRange (x, a, b, _, body) -> vars_of_stmts (e (e (v acc x) a) b) body
  | ForList (x, ex, body) | ForIter (x, ex, body) -> vars_of_stmts (e (v acc x) ex) body
  | Yield (ex, x) | YieldFrom (ex, x) -> e (match x with Some x -> v acc x | None -> acc) ex
  | If (c, a, b) -> vars_of_stmts (vars_of_stmts (e acc c) a) b
  | While (c, body) -> vars_of_stmts (e acc c) body
  | Try (body, hs, orelse, fin) ->
    let acc = vars_of_stmts acc body in
    let acc = List.fold_left (fun acc h -> vars_of_stmts (match h.hvar with Some x -> v acc x | None -> acc) h.hbody) acc hs in
    vars_of_stmts (vars_of_stmts acc orelse) fin
  | With (m, x, _, _, body) -> vars_of_stmts (e (match x with Some x -> v acc x | None -> acc) m) body
  | ExprStmt ex | Return (Some ex) -> e acc ex
  | SetField (a, _, _, b) -> e (e acc a) b
  | SetIndex (a, b, c) | AugIndex (a, b, _, c) -> e (e (e acc a) b) c
  | AugField (a, _, _, _, b) -> e (e acc a) b
  | Raise (Some ex, _) -> e acc ex
  | BaseInit (_, xs, _) -> List.fold_left e acc xs
  | _ -> acc

and vars_of_expr acc (x : expr) =
  let e = vars_of_expr in
  let es acc xs = List.fold_left e acc xs in
  match x.e with
  | Comp (ss, v) -> vars_of_stmts (if List.memq v acc then acc else v :: acc) ss
  | Field (a, _, _) | Neg a | Not a | ToFloat a | Widen a | Truth a | IsNone (a, _) | NotNone (a, _)
  | InstanceOf (a, _) | NarrowedAs (a, _, _, _) | TypeOf a -> e acc a
  | Call (_, xs, _) | ListLit xs | TupleLit xs | And xs | Or xs -> es acc xs
  | CallValue (c, xs, _) -> es acc (c :: xs)
  | BoundMethod (a, _) -> e acc a
  | Arith (_, a, b) | Compare (_, a, b) | Index (a, b) -> e (e acc a) b
  | Chain (xs, _) -> es acc xs
  | IfExp (a, b, c) -> e (e (e acc a) b) c
  | Format ps -> List.fold_left (fun acc p -> match p with FValue a | FFixed (a, _) -> e acc a | FLit _ -> acc) acc ps
  | _ -> acc

(* -- expressions ----------------------------------------------------------------------- *)

(* The order a call's n arguments are evaluated in: as written (the indices given), then the
   defaults the call leaves out. *)
let full_order n order =
  let order = List.filter (fun i -> i < n) order in
  order @ List.filter (fun i -> not (List.mem i order)) (List.init n Fun.id)

let fits16 n = Int64.compare n (-32768L) >= 0 && Int64.compare n 32767L <= 0

let arith_op loc k (o : A.binop) =
  match (k, o) with
  | KI, A.Add -> "ADDI" | KI, A.Sub -> "SUBI" | KI, A.Mult -> "MULI" | KI, A.FloorDiv -> "FDIVI" | KI, A.Mod -> "MODI"
  | KI, A.Pow -> "POWI" | KI, A.BitAnd -> "BAND" | KI, A.BitOr -> "BOR" | KI, A.BitXor -> "BXOR"
  | KI, A.LShift -> "SHL" | KI, A.RShift -> "SHR" | KI, A.Div -> "DIVI"
  | KF, A.Add -> "ADDF" | KF, A.Sub -> "SUBF" | KF, A.Mult -> "MULF" | KF, A.Div -> "DIVF"
  | KF, A.FloorDiv -> "FDIVF" | KF, A.Mod -> "MODF" | KF, A.Pow -> "POWF"
  | _ -> unsupported loc "this operator here"

(* A fixed-width integer (i8 ... u32; i64 too) and its code for the native fixed.op (vm.cpp's
   fixed_op): the operation times 16 plus the width. A u64 above 2**63 - 1 would need its own
   reads, prints and comparisons: refused. *)
let fixed_width loc (t : ty) =
  match t with
  | TFixed k when not (fixed_is_float k) -> (
    match k with
    | I8 -> Some 0 | I16 -> Some 1 | I32 -> Some 2 | I64 -> Some 3 | U8 -> Some 4 | U16 -> Some 5 | U32 -> Some 6
    | _ -> unsupported loc "the u64 type in the VM")
  | _ -> None

let fixed_opcode loc (o : A.binop) =
  match o with
  | A.Add -> 0 | A.Sub -> 1 | A.Mult -> 2 | A.FloorDiv -> 3 | A.Mod -> 4 | A.BitAnd -> 5 | A.BitOr -> 6
  | A.BitXor -> 7 | A.LShift -> 8 | A.RShift -> 9
  | _ -> unsupported loc "this operator on a fixed-width integer in the VM"

let cmp_suffix (o : A.cmpop) = match o with
  | A.Eq -> "EQ" | A.NotEq -> "NE" | A.Lt -> "LT" | A.LtE -> "LE" | A.Gt -> "GT" | A.GtE -> "GE" | _ -> ""

(* A read of a local of dynamic code that may come before its first assignment (Defassign): the
   value checked, UnboundLocalError where it is still "unbound". The read inside is placed on
   line -1, a place no read is recorded at. *)
let unbound_check (x : expr) (v : var) =
  match x.e with
  | Local _ when Hashtbl.mem Semantic.Defassign.maybe_unbound (v.vid, x.loc) ->
    Some (Semantic.Builtin_facts.call (Dyn "builtin:bound") TAny x.loc
            [ { x with loc = { x.loc with line = -1 } }; { e = Str v.vname; ty = TStr; loc = x.loc } ])
  | _ -> None

let rec expr fc (x : expr) : int =
  match x.e with
  | Local v when unbound_check x v <> None -> let t = temp x.loc fc in into fc (Option.get (unbound_check x v)) t; t
  | Local v when v.vglobal = None && not v.boxed -> reg_of x.loc fc v
  | Self -> fc.self_reg
  | _ ->
    let t = temp x.loc fc in
    into fc x t;
    t

(* An expression's value into register d. *)
and into fc (x : expr) d =
  let loc = x.loc in
  let saved = fc.top in
  (match x.e with
   | Int n -> if fits16 n then abx fc "LOADI" d (Int64.to_int n + 32768) else abx fc "LOADK" d (const_index (KInt n))
   | Float (f, _) -> abx fc "LOADK" d (const_index (KFloat f))
   | Bool b -> abc fc "LOADB" d (if b then 1 else 0) 0
   | Str s -> abx fc "LOADK" d (const_index (KStr s))
   | None_ -> abc fc "LOADNIL" d 0 0
   | Local v when unbound_check x v <> None -> into fc (Option.get (unbound_check x v)) d
   | Local v when v.vglobal = None && v.boxed -> abc fc "GETF" d (reg_of loc fc v) 0   (* its cell *)
   | Local v when v.vglobal = None -> let r = reg_of loc fc v in if r <> d then abc fc "MOV" d r 0
   | Local v -> abx fc "GETG" d (global_index loc v)
   | Const { kruntime = Some SysArgv; _ } -> unsupported loc "sys.argv in the VM"
   | Const { kruntime = Some (HostValue n); _ } -> unsupported loc "the host value %s in the VM" n
   | Const k -> into fc k.kvalue d
   | Self -> if d <> fc.self_reg then abc fc "MOV" d fc.self_reg 0
   | Closure f ->
     (* its captures: the values of the outer locals it reads, the cells of those that change *)
     let caps = List.length f.captures + (if f.captures_self <> None then 1 else 0) in
     let base = temps loc fc caps in
     List.iteri (fun i (v : var) -> abc fc "MOV" (base + i) (reg_of loc fc v) 0) f.captures;
     if f.captures_self <> None then abc fc "MOV" (base + caps - 1) fc.self_reg 0;
     abc fc "FUNC" d base caps;
     (* in a generic function's instance: the closure's instance for the same type arguments *)
     word fc (funcref (if !tsubst = [] then fn_link f else !request_closure loc f))
   | FuncRef f ->
     if f.extern <> None then unsupported loc "a host function as a value in the VM";
     abc fc "FUNC" d 0 0; word fc (funcref (fn_link f))
   | GenericRef (f, tys) when f.extern = None && f.captures = [] ->
     abc fc "FUNC" d 0 0; word fc (funcref (!request_func loc f (List.map resolve tys)))
   | BoundMethod (o, m) ->
     let r = expr fc o in
     if m.mvirtual || !late_bind then (abc fc "BINDV" d r 0; word fc (vslot loc m))
     else (abc fc "BIND" d r 0; word fc (funcref (meth_link m)))
   | CallValue (c, args, order) ->
     let base = temps loc fc (1 + List.length args) in
     into fc c base;
     let arr = Array.of_list args in
     let order = full_order (Array.length arr) order in
     List.iter (fun i -> into fc arr.(i) (base + 1 + i)) order;
     abc fc "CALLF" base (List.length args) 0;
     if base <> d then abc fc "MOV" d base 0
   | Field (o, c, f) -> let r = expr fc o in abc fc "GETF" d r (field_index loc c f.fname)
   | NotNone (a, use) ->
     into fc a d;
     let kind, text = match use with
       | Attr n -> (1, n)
       | AttrStore n -> (2, n)
       | Passed ->
         let where = match a.e with Field (_, c, f) -> Printf.sprintf "field '%s' of '%s'" f.fname c.cname | _ -> "a value" in
         (0, where ^ "|" ^ py_name x.ty) in
     abc fc "NOTNONE" d kind 0;
     word fc (const_index (KStr text))
   | NarrowedAs _ -> unsupported loc "a field narrowed by isinstance() read again in the VM"
   | Widen a | WidenUnion a | UnionCast a -> into fc a d
   (* a union's member: boxed into it, read out of it (where the narrowing made sure of it), tested *)
   | ToUnion (_, a) when union_ok x.ty -> let r = expr fc a in box_reg fc loc a.ty r d
   | UnionGet (a, i) when union_ok a.ty -> (
     let m = match a.ty with TUnion ts -> List.nth ts i | _ -> assert false in
     match m with
     | TInt | TFloat | TBool ->
       let r = expr fc a in
       abc fc "UNBOX" d r 2; word fc (type_index loc m); word fc 0
     | TNone -> abc fc "LOADNIL" d 0 0
     | _ -> into fc a d)
   | IsInstance (a, i) when union_ok a.ty ->
     let m = match a.ty with TUnion ts -> List.nth ts i | _ -> assert false in
     let r = expr fc a in
     (match m with
      | TClass c -> abc fc "ANYIS" d r 1; word fc (classref c)
      | _ -> abc fc "ANYIS" d r 0; word fc (type_index loc m))
   | Arith (o, a, b) -> arith fc loc x.ty o a b d
   | Neg a when fixed_width loc x.ty <> None -> fixed_call fc loc (Option.get (fixed_width loc x.ty)) 10 a None d
   | Neg a -> let r = expr fc a in abc fc (if kind_of x.ty = KF then "NEGF" else "NEGI") d r 0
   | Not a -> let r = cond fc a in abc fc "NOT" d r 0
   | ToFloat a -> let r = expr fc a in abc fc "I2F" d r 0
   | Truth a -> let r = expr fc a in abc fc "TRUTH" d r 0; word fc (type_index loc a.ty)
   | Compare (o, a, b) -> compare fc loc o a b d
   | Chain (xs, os) ->
     (* a < b < c: each operand evaluated once, the next only while the comparisons hold *)
     let ends = ref [] in
     let held (e : expr) =
       let r = temp loc fc in
       into fc e r;
       let v = { vname = "$c"; vty = e.ty; vid = -100000 - r; raw = false; boxed = false; cname_ = ""; vglobal = None;
                 vmaybe = false; vforward = None } in
       Hashtbl.replace fc.vars v.vid r;
       { e with e = Local v } in
     let rec go (a : expr) xs os =
       match (xs, os) with
       | b :: rest, o :: os' ->
         let b' = held b in
         compare fc loc o a b' d;
         if os' <> [] then (ends := jump fc "JF" d :: !ends; go b' rest os')
       | _ -> () in
     (match xs with a :: rest -> go (held a) rest os | [] -> ());
     List.iter (fun j -> patch fc j (here fc)) !ends
   | And xs | Or xs ->
     let is_and = match x.e with And _ -> true | _ -> false in
     let ends = ref [] in
     List.iteri (fun i (a : expr) ->
         into fc a d;
         if i < List.length xs - 1 then begin
           let t = if base_ty a.ty = TBool then d else (let t = temp loc fc in abc fc "TRUTH" t d 0; word fc (type_index loc a.ty); t) in
           ends := jump fc (if is_and then "JF" else "JT") t :: !ends
         end) xs;
     List.iter (fun j -> patch fc j (here fc)) !ends
   | IfExp (c, a, b) ->
     let jf = jump_unless fc c in
     into fc a d;
     let j = jump fc "JMP" 0 in
     patch fc jf (here fc);
     into fc b d;
     patch fc j (here fc)
   | Index (a, i) -> index fc loc a i d
   | ListLit xs ->
     let base = temps loc fc (List.length xs) in
     List.iteri (fun i e -> into fc e (base + i)) xs;
     abc fc "NEWLIST" d base (List.length xs);
     word fc (list_kind (elt_of loc x.ty))
   | TupleLit xs ->
     let base = temps loc fc (List.length xs) in
     List.iteri (fun i e -> into fc e (base + i)) xs;
     abc fc "NEWTUP" d base (List.length xs);
     word fc (tuple_type loc x.ty)
   | Format parts ->
     let base = temps loc fc (List.length parts) in
     List.iteri (fun i p ->
         match p with
         | FLit s -> abx fc "LOADK" (base + i) (const_index (KStr s))
         | FValue e -> to_str fc e (base + i)
         | FFixed (e, n) ->
           let r = expr fc e in
           let r = if kind_of e.ty = KI then (let t = temp loc fc in abc fc "I2F" t r 0; t) else r in
           abc fc "FIXED" (base + i) r n) parts;
     if List.length parts = 1 then abc fc "MOV" d base 0 else abc fc "JOIN" d base (List.length parts)
   | IsNone (a, yes) ->
     let r = expr fc a in
     let t = temp loc fc in
     abc fc "LOADNIL" t 0 0;
     abc fc "IS" d r t;
     if not yes then abc fc "NOT" d d 0
   | InstanceOf (a, c) -> let r = expr fc a in abc fc "ISINST" d r 0; word fc (classref c)
   | Comp (ss, v) -> stmts fc ss; let r = reg_of loc fc v in if r <> d then abc fc "MOV" d r 0
   | Call (callee, args, order) -> call fc loc x.ty callee args order d
   | EnumMember (_, i) -> abx fc "LOADI" d (i + 32768)
   | _ -> unsupported loc "this expression in the VM");
  fc.top <- saved

(* s op= t of sets: in place (set.inplace), s still the same set *)
and set_inplace fc loc o (cur : expr) (v : expr) =
  let code = match o with A.BitOr -> 0 | A.BitAnd -> 1 | A.Sub -> 2 | A.BitXor -> 3 | _ -> unsupported loc "this set operator in the VM" in
  let base = temps loc fc 3 in
  into fc cur base;
  into fc v (base + 1);
  abx fc "LOADI" (base + 2) (code + 32768);
  abx fc "CALLN" base 3;
  word fc (native "set.inplace")

(* fixed.op of a and b (an int 0 where b is None): the width w, the operation op *)
and fixed_call fc loc w op (a : expr) (b : expr option) d =
  let base = temps loc fc 3 in
  into fc a base;
  (match b with Some b -> into fc b (base + 1) | None -> abx fc "LOADI" (base + 1) 32768);
  abx fc "LOADI" (base + 2) (op * 16 + w + 32768);
  abx fc "CALLN" base 3;
  word fc (native "fixed.op");
  if base <> d then abc fc "MOV" d base 0

and arith fc loc ty o (a : expr) (b : expr) d =
  match (base_ty ty, o) with
  | _ when is_set ty ->
    let name = match o with A.BitOr -> "or" | A.BitAnd -> "and" | A.Sub -> "sub" | A.BitXor -> "xor" | _ -> unsupported loc "this set operator in the VM" in
    into fc (Semantic.Builtin_facts.call (Dyn name) TAny loc [ a; b ]) d
  | _ when fixed_width loc ty <> None -> fixed_call fc loc (Option.get (fixed_width loc ty)) (fixed_opcode loc o) a (Some b) d
  | TStr, A.Add -> let ra = expr fc a in let rb = expr fc b in abc fc "CONCAT" d ra rb
  | TStr, A.Mult ->
    let s, n = if base_ty a.ty = TStr then (a, b) else (b, a) in
    let ra = expr fc s in let rb = expr fc n in abc fc "STRMUL" d ra rb
  | TList _, A.Add ->
    let ra = expr fc a in let rb = expr fc b in
    let base = temps loc fc 2 in
    abc fc "MOV" base ra 0;
    abx fc "CALLN" base 1;
    word fc (native "list.copy");
    abc fc "MOV" (base + 1) rb 0;
    let t = temp loc fc in
    abc fc "MOV" t base 0;
    abx fc "CALLN" base 2;
    word fc (native "list.extend");
    abc fc "MOV" d t 0
  | TList _, A.Mult ->
    let l, n = match base_ty a.ty with TList _ -> (a, b) | _ -> (b, a) in
    let base = temps loc fc 2 in
    into fc l base;
    into fc n (base + 1);
    abx fc "CALLN" base 2;
    word fc (native "list.repeat");
    if base <> d then abc fc "MOV" d base 0
  | TFloat, _ when kind_of a.ty = KI && kind_of b.ty = KI && o = A.Div ->
    let ra = expr fc a in let rb = expr fc b in abc fc "DIVI" d ra rb
  | (TInt | TBool | TFloat), _ ->
    let k = kind_of ty in
    let ra = expr fc a in
    let rb = expr fc b in
    abc fc (arith_op loc k o) d ra rb
  | t, _ -> unsupported loc "%s arithmetic in the VM" (ty_name t)

and compare fc loc (o : A.cmpop) (a : expr) (b : expr) d =
  if (a.ty = TAny && b.ty = TAny) || is_set b.ty || (is_set a.ty && o <> A.In && o <> A.NotIn) then
    let a = if is_set b.ty && (o = A.In || o = A.NotIn) then any_box a else a in
    (* a pair of a chain of dynamic code (a < b < c of Anys) *)
    into fc (Semantic.Builtin_facts.call (Dyn (Semantic.Types.dyn_cmpop o)) TBool loc [ a; b ]) d
  else
  match o with
  | A.In | A.NotIn ->
    let rx = expr fc a in
    let rc = expr fc b in
    (match base_ty b.ty with
     | TList t -> abc fc "LIN" d rx rc; word fc (type_index loc t)
     | TDict _ -> abc fc "DIN" d rx rc
     | TStr -> abc fc "SIN" d rx rc
     | t -> unsupported loc "`in` of a %s in the VM" (ty_name t));
    if o = A.NotIn then abc fc "NOT" d d 0
  | A.Is | A.IsNot ->
    let ra = expr fc a in
    let rb = expr fc b in
    abc fc "IS" d ra rb;
    if o = A.IsNot then abc fc "NOT" d d 0
  | _ when (kind_of a.ty = KF) <> (kind_of b.ty = KF) && kind_of a.ty <> KR && kind_of b.ty <> KR ->
    (* an int (or a bool) against a float: compared exactly, as CPython does *)
    let ra = expr fc a in
    let rb = expr fc b in
    let code = match o with A.Eq -> 0 | A.NotEq -> 1 | A.Lt -> 2 | A.LtE -> 3 | A.Gt -> 4 | _ -> 5 in
    abc fc "CMPIF" d ra rb;
    word fc (code lor if kind_of a.ty = KF then 8 else 0)
  | _ -> (
    let ra = expr fc a in
    let rb = expr fc b in
    match base_ty a.ty with
    | TInt | TBool -> abc fc (cmp_suffix o ^ "I") d ra rb
    | TFloat -> abc fc (cmp_suffix o ^ "F") d ra rb
    | TStr -> abc fc (cmp_suffix o ^ "S") d ra rb
    | TClass c when not (generic_of c).dataclass && (find_method c "__eq__" <> None || find_method c "__ne__" <> None) ->
      unsupported loc "== of a class with its own __eq__ or __ne__ in the VM"
    | _ when o = A.Eq || o = A.NotEq ->
      abc fc "EQT" d ra rb;
      word fc (type_index loc a.ty);
      if o = A.NotEq then abc fc "NOT" d d 0
    | t -> unsupported loc "comparing %s values in the VM" (ty_name t))

(* A condition's register: a bool (one that is not tested for its truth). *)
and cond fc (c : expr) =
  let r = expr fc c in
  if base_ty c.ty = TBool then r
  else begin
    let t = temp c.loc fc in
    abc fc "TRUTH" t r 0;
    word fc (type_index c.loc c.ty);
    t
  end

(* A jump taken when the condition is false, to patch: for a comparison of two ints or two
   floats, one instruction (JFLTI a b: compare and jump); otherwise the condition's bool, then JF. *)
and jump_unless fc (c : expr) =
  match c.e with
  | Compare (((A.Eq | A.NotEq | A.Lt | A.LtE | A.Gt | A.GtE) as o), a, b)
    when (kind_of a.ty = KI && kind_of b.ty = KI) || (kind_of a.ty = KF && kind_of b.ty = KF) ->
    let ra = expr fc a in
    let rb = expr fc b in
    let at = here fc in
    abc fc ("JF" ^ cmp_suffix o ^ (if kind_of a.ty = KF then "F" else "I")) ra rb 0;
    word fc 0;
    at
  | _ -> let r = cond fc c in jump fc "JF" r

and to_str fc (e : expr) d =
  let r = expr fc e in
  if base_ty e.ty = TStr then (if r <> d then abc fc "MOV" d r 0)
  else (abc fc "TOSTR" d r 0; word fc (type_index e.loc e.ty))

and index fc loc (a : expr) (i : expr) d =
  match base_ty a.ty with
  | TList e -> let ra = expr fc a in let ri = expr fc i in abc fc (list_op "LGET" e) d ra ri
  | TStr -> let ra = expr fc a in let ri = expr fc i in abc fc "SGET" d ra ri
  | TDict _ -> let ra = expr fc a in let ri = expr fc i in abc fc "DGET" d ra ri
  | TTuple _ -> (
    match i.e with
    | Int n -> let ra = expr fc a in abc fc "TGET" d ra (Int64.to_int n)
    | _ -> unsupported loc "a tuple indexed by a variable in the VM")
  | t -> unsupported loc "indexing a %s in the VM" (ty_name t)

(* A call's arguments into a window of registers at the top, in their evaluation order. *)
and window fc loc (args : expr list) (order : int list) =
  let n = List.length args in
  let base = temps loc fc n in
  let arr = Array.of_list args in
  let order = full_order n order in
  List.iter (fun i -> into fc arr.(i) (base + i)) order;
  base

and call fc loc ty callee args order d =
  match callee with
  | Func f ->
    if f.extern <> None then unsupported loc "a host function in the VM";
    let base = window fc loc args order in
    abc fc "CALL" base (List.length args) 0;
    word fc (funcref (func_link f));
    if base <> d then abc fc "MOV" d base 0
  | Method m when is_default_text m && m.mname = "__str__" ->
    (* the __str__ a class with a __repr__ gets: the object's text, which the VM finds itself *)
    let r = expr fc (List.hd args) in
    abc fc "TOSTR" d r 0; word fc (type_index loc (List.hd args).ty)
  | Method m when is_default_text m -> unsupported loc "a format spec on an object in the VM"
  | Method m | Super m ->
    let base = window fc loc args order in
    (match callee with
     | Method m when m.mvirtual || (!late_bind && not m.mcls.cbuiltin) -> abc fc "CALLV" base (List.length args) 0; word fc (vslot loc m)
     | _ -> abc fc "CALL" base (List.length args) 0; word fc (funcref (meth_link m)));
    if base <> d then abc fc "MOV" d base 0
  | Generic (f, tys) ->
    if f.extern <> None then unsupported loc "a host function in the VM";
    let link = !request_func loc f (List.map resolve tys) in
    let base = window fc loc args order in
    abc fc "CALL" base (List.length args) 0;
    word fc (funcref link);
    if base <> d then abc fc "MOV" d base 0
  | GenericMethod (m, tys) ->
    if m.mvirtual || !late_bind then unsupported loc "a generic method that a subclass overrides in the VM";
    let link = !request_meth loc m (List.map resolve tys) in
    let base = window fc loc args order in
    abc fc "CALL" base (List.length args) 0;
    word fc (funcref link);
    if base <> d then abc fc "MOV" d base 0
  | Ctor ({ ckind = CKErased _; _ }, _) -> unsupported loc "a Protocol value kept as one (its wrapper object) in the VM"
  | Ctor (c, site) -> ctor ~site fc loc c args order d
  | Builtin b -> builtin fc loc ty b args order d

and ctor ?(site = -1) fc loc (c : cls) args order d =
  if is_exception_class c && (c.cbuiltin || find_method c "__init__" = None) then begin
    (* a built-in exception, or a script one without an __init__: made from its message *)
    let unbox (e : expr) = match e.e with Call (Builtin { bk = AnyBox; _ }, [ x ], _) -> x | _ -> e in
    match List.map unbox args with
    | [] -> abc fc "NEWEXC" d 0 0; word fc (classref c)
    | [ m ] when base_ty m.ty = TStr -> let r = expr fc m in abc fc "NEWEXC" d r 1; word fc (classref c)
    | _ ->
      (* its args as Anys (str(e) and repr(e) show each as CPython does): made with none, then
         set (exc.setargs) from a window of the exception and its arguments, boxed *)
      let arr = Array.of_list (List.map any_box args) in
      let n = Array.length arr in
      let vals = temps loc fc n in
      List.iter (fun i -> into fc arr.(i) (vals + i)) (full_order n order);
      let e = temp loc fc in
      abc fc "NEWEXC" e 0 0; word fc (classref c);
      set_args fc loc e (List.init n (fun i -> vals + i));
      abc fc "MOV" d e 0
  end
  else begin
    if c.chost <> None || c.value then unsupported loc "objects of %s in the VM" c.cname;
    let o = temp loc fc in
    abx fc "NEW" o (classref c);
    (* a plain class's fields with a value in the class body *)
    if not (generic_of c).dataclass then
      List.iter (fun (f : field) ->
          match f.fdefault with
          | Some v -> let r = expr fc v in abc fc "SETF" o (field_index loc c f.fname) r
          | None -> ()) (all_fields c);
    let init_call link =
      let base = temps loc fc (1 + List.length args) in
      abc fc "MOV" base o 0;
      let arr = Array.of_list args in
      let order = full_order (Array.length arr) order in
      List.iter (fun i -> into fc arr.(i) (base + 1 + i)) order;
      (* a program's exception class: its first k (positional) arguments are its args as well,
         boxed, set before its __init__ runs (BaseException.__new__, Hir.exception_sites) *)
      (match Hashtbl.find_opt Hir.exception_sites site with
       | Some (Leading k) when k > 0 && is_exception_class c ->
         let anys = List.init k (fun i ->
             let t = temp loc fc in
             box_reg fc loc arr.(i).ty (base + 1 + i) t;
             t) in
         set_args fc loc o anys
       | _ -> ());
      abc fc "CALL" base (1 + List.length args) 0;
      word fc (funcref link) in
    (match init_source c with
     | `Own m when m.mast.type_params <> [] ->
       (* a generic __init__ (a Protocol's wrapper over an object): its instance for the
          arguments' types, where a parameter's type is a type parameter *)
       let tys = List.map (fun (tp : A.type_param) ->
           match List.find_opt (fun ((p : param), _) -> p.pty = TVar tp.tname) (List.combine m.msig.params args) with
           | Some (_, (x : expr)) -> resolve x.ty
           | None -> unsupported loc "a generic __init__ whose type parameter no argument gives in the VM") m.mast.type_params in
       init_call (!request_meth loc m tys)
     | `Own m -> init_call (meth_link m)
     | `Gen dc -> init_call (dc_init_link dc)
     | `None -> if args <> [] then unsupported loc "arguments to a class without __init__");
    abc fc "MOV" d o 0
  end

(* register r's value of type ty, boxed as an Any into register d *)
and box_reg fc loc ty r d =
  match base_ty ty with
  | TInt | TFloat | TBool | TTuple _ -> abc fc "BOX" d r 0; word fc (type_index loc ty)
  | TNone -> abc fc "LOADNIL" d 0 0
  | TUnion _ when union_ok ty -> abc fc "MOV" d r 0
  | TUnion _ | TVar _ -> unsupported loc "a %s boxed as an Any in the VM" (ty_name ty)
  | TOptional e when kind_of e <> KR -> unsupported loc "a %s boxed as an Any in the VM" (ty_name ty)
  | _ -> abc fc "MOV" d r 0

(* exception e's args set from registers [anys], each holding an Any (exc.setargs) *)
and set_args fc loc e anys =
  let n = List.length anys in
  let w = temps loc fc (1 + n) in
  abc fc "MOV" w e 0;
  List.iteri (fun i r -> abc fc "MOV" (w + 1 + i) r 0) anys;
  abx fc "CALLN" w (1 + n);
  word fc (native "exc.setargs")

and builtin fc loc ty (b : builtin) (args : expr list) order d =
  let arg i = List.nth args i in
  let one name = let r = expr fc (arg 0) in abc fc name d r 0 in
  let native_call name =
    if not (List.mem name natives_known) then unsupported loc "the built-in %s in the VM" name;
    let base = window fc loc args order in
    abx fc "CALLN" base (List.length args);
    word fc (native name);
    if base <> d then abc fc "MOV" d base 0 in
  let suffix t = match kind_of t with KI -> "_i" | KF -> "_f" | KR -> if base_ty t = TStr then "_s" else unsupported loc "this element type" in
  (* an Any's test or read: a type of the table (C = 0) or a classref (C = 1) *)
  let any_what t = match base_ty t with
    | TClass c -> (1, classref c)
    | TInt | TFloat | TBool | TStr | TList _ | TDict _ | TNone -> (0, type_index loc t)
    | t -> unsupported loc "an Any narrowed to a %s in the VM" (ty_name t) in
  let dyn name rt xs = into fc (Semantic.Builtin_facts.call (Dyn name) rt loc xs) d in
  match b.bk with
  | SetLit when is_set ty ->
    if args = [] then dyn "builtin:set" ty [] else dyn "builtin:set_of" ty (List.map any_box args)
  | Len when is_set (arg 0).ty -> dyn "len" TInt [ arg 0 ]
  | Sorted when is_set (arg 0).ty ->
    into fc (Semantic.Builtin_facts.call (DynTo ty) ty loc [ Semantic.Builtin_facts.call (Dyn "builtin:sorted") TAny loc [ arg 0 ] ]) d
  | Runtime when (match b.info.bcall with CFunc "snakehead::set_of" -> true | _ -> false) -> dyn "builtin:set" ty [ arg 0 ]
  | Runtime when (match b.info.bcall with CMethod _ -> is_set (arg 0).ty | _ -> false) -> (
    let name = match b.info.bcall with CMethod n -> n | _ -> assert false in
    let call = Semantic.Builtin_facts.call (Dyn ("callmethod:" ^ name)) TAny loc (arg 0 :: List.map any_box (List.tl args)) in
    match base_ty ty with
    | TNone | TAny -> into fc call d
    | TBool | TInt -> into fc (Semantic.Builtin_facts.call (DynTo ty) ty loc [ call ]) d
    | t -> unsupported loc "the method %s of a set giving a %s in the VM" name (ty_name t))
  | AnyBox -> (
    let x = arg 0 in
    match base_ty x.ty with
    | TInt | TFloat | TBool | TTuple _ -> let r = expr fc x in abc fc "BOX" d r 0; word fc (type_index loc x.ty)
    | TNone -> abc fc "LOADNIL" d 0 0
    | TUnion _ when union_ok x.ty -> into fc x d
    | TUnion _ | TVar _ -> unsupported loc "a %s boxed as an Any in the VM" (ty_name x.ty)
    | TOptional e when kind_of e <> KR -> unsupported loc "a %s boxed as an Any in the VM" (ty_name x.ty)
    | _ -> into fc x d)
  | AnyIs t ->
    let c, w = any_what t in
    let r = expr fc (arg 0) in
    abc fc "ANYIS" d r c; word fc w
  | AnyGet t ->
    let c, w = any_what t in
    let x = arg 0 in
    let where = match x.e with
      | Field (_, cl, f) -> 1 + const_index (KStr (Printf.sprintf "field '%s' of '%s'" f.fname cl.cname))
      | _ -> 0 in
    let r = expr fc x in
    abc fc "UNBOX" d r c; word fc w; word fc where
  | Dyn op ->
    (* a dynamic operation (runtime/vm/dynamic.inc): its arguments (Anys) in a window *)
    let name, rest = match String.index_opt op ':' with
      | Some i -> (String.sub op 0 i, Some (String.sub op (i + 1) (String.length op - i - 1)))
      | None -> (op, None) in
    let id = match List.assoc_opt name dyn_ops with Some id -> id | None -> unsupported loc "the dynamic operation %s in the VM" name in
    let k = match rest with Some s -> 1 + const_index (KStr s) | None -> 0 in
    let base = window fc loc args order in
    abc fc "DYN" d base (List.length args);
    word fc (id lor (k lsl 8))
  | DynTo t ->
    let r = expr fc (arg 0) in
    abc fc "DYNTO" d r 0; word fc (type_index loc t)
  | Narrow t when base_ty (arg 0).ty = TAny ->
    let c, w = any_what t in
    let r = expr fc (arg 0) in
    abc fc "UNBOX" d r (c lor 2); word fc w; word fc 0
  | Print (to_err, sep_end) ->
    let values = if sep_end then List.tl (List.tl args) else args in
    let n = List.length values in
    let base = temps loc fc (n + if sep_end then 2 else 0) in
    (* all the arguments first, then their text: print(xs, xs.pop()) shows xs after the pop *)
    List.iteri (fun i e -> into fc e (base + i)) values;
    List.iteri (fun i (e : expr) ->
        if base_ty e.ty <> TStr then (abc fc "TOSTR" (base + i) (base + i) 0; word fc (type_index e.loc e.ty))) values;
    if sep_end then begin
      into fc (arg 0) (base + n);
      into fc (arg 1) (base + n + 1)
    end;
    abc fc "PRINT" base n ((if to_err then 1 else 0) lor if sep_end then 2 else 0)
  | Len -> (
    match base_ty (arg 0).ty with
    | TList _ -> one "LLEN"
    | TStr -> one "STRLEN"
    | TDict _ -> one "DLEN"
    | TTuple ts -> abx fc "LOADI" d (List.length ts + 32768)
    | t -> unsupported loc "len() of a %s in the VM" (ty_name t))
  | ParseInt -> one "PARSEI"
  | ParseFloat -> one "PARSEF"
  | FloatToInt -> one "F2I"
  | Abs -> one (if kind_of (arg 0).ty = KF then "ABSF" else "ABSI")
  | Round -> native_call "round"
  | WrapFixed I64 when fixed_width loc (arg 0).ty = None -> into fc (arg 0) d   (* an int is an i64 *)
  | WrapFixed k -> fixed_call fc loc (Option.get (fixed_width loc (TFixed k))) 11 (arg 0) None d
  | StoreFixed F32 -> native_call "fixed.f32"
  | StoreFixed _ -> into fc (arg 0) d
  | Ord -> native_call "ord"
  | Chr -> native_call "chr"
  | Append -> let rl = expr fc (arg 0) in let rx = expr fc (arg 1) in abc fc (list_op "LAPPEND" (elt_of loc (arg 0).ty)) rl rx 0
  | Contains neg -> compare fc loc (if neg then A.NotIn else A.In) (arg 1) (arg 0) d
  | DictLit ->
    let key_kind = match base_ty ty with TDict (k, _) when base_ty k = TStr -> 1 | TDict (k, _) when kind_of k = KI -> 0
                                         | _ -> unsupported loc "a dict whose keys are not ints or strs in the VM" in
    let t = temp loc fc in
    (* C: the values' kind plus 1, so that the collector traces them by it *)
    let value_kind = match base_ty ty with TDict (_, v) -> list_kind v + 1 | _ -> 0 in
    abc fc "NEWDICT" t key_kind value_kind;
    let rec go = function
      | k :: v :: rest -> let rk = expr fc k in let rv = expr fc v in abc fc "DSET" t rk rv; go rest
      | _ -> () in
    go args;
    abc fc "MOV" d t 0
  | DictSet -> let rv = expr fc (arg 2) in let rd = expr fc (arg 0) in let rk = expr fc (arg 1) in abc fc "DSET" rd rk rv
  | DelItem -> (
    let rd = expr fc (arg 0) in
    let rk = expr fc (arg 1) in
    match base_ty (arg 0).ty with
    | TDict _ -> abc fc "DDEL" rd rk 0
    | TList _ ->
      let base = temps loc fc 2 in
      abc fc "MOV" base rd 0;
      abc fc "MOV" (base + 1) rk 0;
      abx fc "CALLN" base 2;
      word fc (native "list.pop")
    | t -> unsupported loc "del of a %s item in the VM" (ty_name t))
  | StrOf -> to_str fc (arg 0) d
  | ReprOf -> let r = expr fc (arg 0) in abc fc "REPR" d r 0; word fc (type_index loc (arg 0).ty)
  | StrSlice -> (
    let rs = expr fc (arg 0) in
    let base = temps loc fc 2 in
    into fc (arg 1) base;
    into fc (arg 2) (base + 1);
    match base_ty (arg 0).ty with
    | TStr -> abc fc "SLICE" d rs base
    | _ -> abc fc "LSLICE" d rs base)
  | AssertFail -> (
    let t = temp loc fc in
    abc fc "LOADB" t 0 0;
    match args with
    | [ m ] -> let r = expr fc m in abc fc "CHECK" t r 1
    | _ -> abc fc "CHECK" t 0 0)
  | DictView view -> (
    let r = expr fc (arg 0) in
    match view with
    | "keys" | "keys_view" -> abc fc "DKEYS" d r (dict_kind loc `Key (arg 0).ty)
    | "values" | "values_view" -> abc fc "DVALUES" d r (dict_kind loc `Value (arg 0).ty)
    | _ -> abc fc "DITEMS" d r 0; word fc (items_type loc (arg 0).ty))
  | Runtime when (match b.info.bcall with CFunc ("snakehead::sorted_by" | "snakehead::list_min_by" | "snakehead::list_max_by") | CMethod "sort_by" -> true | _ -> false) ->
    (* key=: the native calls the function value; it compares the keys by their type *)
    let key_suffix = match base_ty (arg 1).ty with
      | TFunc (_, r) when base_ty r = TBool -> "_i"
      | TFunc (_, r) -> suffix r
      | t -> unsupported loc "a key of type %s in the VM" (ty_name t) in
    native_call ((match b.info.bcall with
        | CFunc "snakehead::sorted_by" -> "sorted_by"
        | CFunc "snakehead::list_min_by" -> "min_by"
        | CFunc "snakehead::list_max_by" -> "max_by"
        | _ -> "list.sort_by") ^ key_suffix)
  | Runtime when List.exists (fun (a : expr) -> match base_ty a.ty with TFunc _ -> true | _ -> false) args ->
    unsupported loc "a built-in taking a function (key=...) in the VM"
  | Runtime -> (
    match b.info.bcall with
    | CMethod name -> (
      let recv = (arg 0).ty in
      match (base_ty recv, name) with
      | TStr, n -> native_call ("str." ^ (if String.length n > 1 && n.[String.length n - 1] = '_' then String.sub n 0 (String.length n - 1) else n))
      | TList t, "sort" -> native_call ("list.sort" ^ suffix t)
      | TList _, "slice" when List.length args = 3 ->
        let rl = expr fc (arg 0) in
        let base = temps loc fc 2 in
        into fc (arg 1) base;
        into fc (arg 2) (base + 1);
        abc fc "LSLICE" d rl base
      | TDictView _, "list" -> native_call "list.copy"
      | TList _, n -> native_call ("list." ^ n)
      | TDict _, ("get_or_none" | "get") -> native_call "dict.get"
      | TDict _, ("keys" | "keys_view") -> let r = expr fc (arg 0) in abc fc "DKEYS" d r (dict_kind loc `Key (arg 0).ty)
      | TDict _, ("values" | "values_view") -> let r = expr fc (arg 0) in abc fc "DVALUES" d r (dict_kind loc `Value (arg 0).ty)
      | TDict _, ("items" | "items_view") -> let r = expr fc (arg 0) in abc fc "DITEMS" d r 0; word fc (items_type loc (arg 0).ty)
      | TDict _, n -> native_call ("dict." ^ n)
      | t, n -> unsupported loc "the method %s of %s in the VM" n (ty_name t))
    | CFunc "snakehead::Int" -> into fc (arg 0) d
    | CFunc "snakehead::abs_int" -> one "ABSI"
    | CFunc "snakehead::type_attr_name" when (match (arg 0).e with TypeOf x -> (match base_ty x.ty with TClass _ -> true | _ -> false) | _ -> false) ->
      (* type(x).__name__ of an object: its class's name *)
      (match (arg 0).e with
       | TypeOf x ->
         let base = window fc loc [ x ] [ 0 ] in
         abx fc "CALLN" base 1;
         word fc (native "type.name");
         if base <> d then abc fc "MOV" d base 0
       | _ -> assert false)
    | CFunc ("snakehead::any_is" | "snakehead::same_object") ->
      (* x is obj of an Any (one word) and an object or None: the same word *)
      let ra = expr fc (arg 0) in
      let rb = expr fc (arg 1) in
      abc fc "IS" d ra rb
    | CFunc "snakehead::exception_str" -> one "EXCSTR"
    (* exceptions' args, kept as the C++ path keeps them (a tuple of the shared runtime's Anys) *)
    | CFunc "snakehead::set_exception_args" -> native_call "exc.setargs"
    | CFunc "snakehead::system_exit" -> native_call "exc.system_exit"
    | CFunc "snakehead::with_cause" -> native_call "exc.with_cause"
    | CFunc "snakehead::exception_value" -> native_call "exc.value"
    | CFunc "snakehead::exception_cause" -> native_call "exc.cause"
    | CFunc "snakehead::exception_context" -> native_call "exc.context"
    | CFunc "snakehead::exception_suppress_context" -> native_call "exc.suppress_context"
    | CFunc "snakehead::exception_repr" -> native_call "exc.repr"
    | CFunc "snakehead::exception_repr_or_none" -> native_call "exc.repr_or_none"
    | CFunc "snakehead::exception_str_or_none" -> native_call "exc.str_or_none"
    | CFunc "snakehead::handling" -> native_call "exc.handling"
    | CFunc ("snakehead::sum" | "snakehead::sum_list" | "snakehead::list_sum" | "snakehead::list_fsum") -> native_call ("sum" ^ suffix (match base_ty (arg 0).ty with TList t -> t | t -> t))
    | CFunc (("snakehead::min" | "snakehead::max" | "snakehead::list_min" | "snakehead::list_max") as n) when List.length args = 1 ->
      native_call ((if n = "snakehead::min" || n = "snakehead::list_min" then "min" else "max") ^ suffix (match base_ty (arg 0).ty with TList t -> t | t -> t))
    | CFunc (("snakehead::min" | "snakehead::max") as n) when List.length args = 2 ->
      native_call ((if n = "snakehead::min" then "min2" else "max2") ^ suffix ty)
    | CFunc ("snakehead::sorted" | "snakehead::sorted_list") ->
      native_call ("sorted" ^ suffix (match base_ty (arg 0).ty with TList t -> t | t -> t))
    | CFunc n when String.starts_with ~prefix:"snakehead::exception_with<" n -> (
      (* a built-in exception made from its arguments, ValueError("bad") *)
      match base_ty ty with TClass c -> ctor fc loc c args order d | _ -> unsupported loc "this exception in the VM")
    | CFunc n -> unsupported loc "the runtime function %s in the VM" n
    | CForm -> unsupported loc "this built-in in the VM")
  | GenOp o -> (
    let g = expr fc (arg 0) in
    let base = temps loc fc 2 in
    let sent = temp loc fc in
    let resume mode = abc fc "RESUME" base g sent; word fc mode in
    (match o with
     | "next" -> abc fc "LOADNIL" sent 0 0; resume 0
     | "next_or" ->
       abc fc "LOADNIL" sent 0 0;
       resume 1;
       let j = jump fc "JF" (base + 1) in
       into fc (arg 1) base;
       let over = jump fc "JMP" 0 in
       patch fc j (here fc);
       (* next(g, d) of a union of what g yields and d's type: the value yielded boxed *)
       let y = match base_ty (arg 0).ty with TIter y | TGen (y, _, _) -> y | _ -> TAny in
       if union_ok ty && not (union_ok y) then box_reg fc loc y base base;
       patch fc over (here fc)
     | "send" -> into fc (arg 1) sent; resume 2
     | "throw" -> into fc (arg 1) sent; resume 3
     | "close" -> resume 4
     | o -> unsupported loc "the generator operation %s in the VM" o);
    if base <> d then abc fc "MOV" d base 0)
  | IterOp "borrow" -> into fc (arg 0) d
  | _ -> unsupported loc "this built-in in the VM"

(* -- statements ------------------------------------------------------------------------ *)

and stmts fc ss = List.iter (stmt fc) ss

and assign fc loc (v : var) (e : expr) =
  match v.vglobal with
  | None when v.boxed -> let r = expr fc e in abc fc "SETF" (reg_of loc fc v) 0 r
  | None -> into fc e (reg_of loc fc v)
  | Some _ -> let r = expr fc e in abx fc "SETG" r (global_index loc v)

and stmt fc (s : stmt) =
  let loc = s.sloc in
  at_line fc loc;
  let saved = fc.top in
  (match s.s with
   | Assign (v, e) -> assign fc loc v e
   | AugLocal (v, o, e) when is_set v.vty -> set_inplace fc loc o { e = Local v; ty = v.vty; loc } e
   | AugField (o, c, f, op, v) when is_set f.fty -> set_inplace fc loc op { e = Field (o, c, f); ty = f.fty; loc } v
   | AugIndex (c, i, op, v) when (match base_ty c.ty with TList t | TDict (_, t) -> is_set t | _ -> false) ->
     let elt = match base_ty c.ty with TList t | TDict (_, t) -> t | _ -> assert false in
     set_inplace fc loc op { e = Index (c, i); ty = elt; loc } v
   | AugLocal (v, o, e) -> assign fc loc v { e = Arith (o, { e = Local v; ty = v.vty; loc }, e); ty = v.vty; loc }
   | SetField (o, c, f, v) ->
     let rv = expr fc v in
     let ro = expr fc o in
     abc fc "SETF" ro (field_index loc c f.fname) rv
   | AugField (o, c, f, op, v) ->
     let ro = expr fc o in
     let t = temp loc fc in
     abc fc "GETF" t ro (field_index loc c f.fname);
     let cur = { e = Local { vname = "$t"; vty = f.fty; vid = -1 - t; raw = false; boxed = false; cname_ = ""; vglobal = None;
                                vmaybe = false; vforward = None }; ty = f.fty; loc } in
     (match cur.e with Local tv -> Hashtbl.replace fc.vars tv.vid t | _ -> ());
     let r = temp loc fc in
     into fc { e = Arith (op, cur, v); ty = f.fty; loc } r;
     abc fc "SETF" ro (field_index loc c f.fname) r
   | SetIndex (c, i, v) -> (
     let rv = expr fc v in
     let rc = expr fc c in
     let ri = expr fc i in
     match base_ty c.ty with
     | TList e -> abc fc (list_op "LSET" e) rc ri rv
     | TDict _ -> abc fc "DSET" rc ri rv
     | t -> unsupported loc "storing into a %s in the VM" (ty_name t))
   | AugIndex (c, i, op, v) ->
     let rc = expr fc c in
     let ri = expr fc i in
     let elt = match base_ty c.ty with TList t -> t | TDict (_, t) -> t | t -> unsupported loc "%s[...] op= in the VM" (ty_name t) in
     let t = temp loc fc in
     abc fc (match base_ty c.ty with TList e -> list_op "LGET" e | _ -> "DGET") t rc ri;
     let tv = { vname = "$t"; vty = elt; vid = -1000 - t; raw = false; boxed = false; cname_ = ""; vglobal = None; vmaybe = false; vforward = None } in
     Hashtbl.replace fc.vars tv.vid t;
     let r = temp loc fc in
     into fc { e = Arith (op, { e = Local tv; ty = elt; loc }, v); ty = elt; loc } r;
     abc fc (match base_ty c.ty with TList e -> list_op "LSET" e | _ -> "DSET") rc ri r
   | Unpack (vs, e) ->
     let r = expr fc e in
     let tmp = temp loc fc in
     abc fc "MOV" tmp r 0;
     List.iteri (fun i (v : var) ->
         let t = temp loc fc in
         (match base_ty e.ty with
          | TTuple _ -> abc fc "TGET" t tmp i
          | TList el -> let k = temp loc fc in abx fc "LOADI" k (i + 32768); abc fc (list_op "LGET" el) t tmp k
          | ty -> unsupported loc "unpacking a %s in the VM" (ty_name ty));
         match v.vglobal with
         | None -> abc fc "MOV" (reg_of loc fc v) t 0
         | Some _ -> abx fc "SETG" t (global_index loc v)) vs
   | ExprStmt e ->
     let r = temp loc fc in
     into fc e r;
     if fc.echo && base_ty e.ty <> TNone then (abc fc "ECHO" r 0 0; word fc (type_index loc e.ty))
   | If (c, a, b) ->
     let jf = jump_unless fc c in
     fc.top <- saved;
     stmts fc a;
     if b = [] then patch fc jf (here fc)
     else begin
       let j = jump fc "JMP" 0 in
       patch fc jf (here fc);
       stmts fc b;
       patch fc j (here fc)
     end
   | While (c, body) ->
     let top = here fc in
     let jf = jump_unless fc c in
     fc.top <- saved;
     let lp = { breaks = []; conts = []; finally_depth = List.length fc.finallies } in
     fc.loops <- lp :: fc.loops;
     stmts fc body;
     fc.loops <- List.tl fc.loops;
     List.iter (fun j -> patch fc j top) lp.conts;
     jump_to fc "LOOP" 0 top;
     patch fc jf (here fc);
     List.iter (fun j -> patch fc j (here fc)) lp.breaks
   | ForRange (v, start, stop, step, body) ->
     let i = temp loc fc in
     into fc start i;
     let n = temp loc fc in
     into fc stop n;
     let k = temp loc fc in
     if fits16 step then abx fc "LOADI" k (Int64.to_int step + 32768) else abx fc "LOADK" k (const_index (KInt step));
     (* tested once before the loop; then FORLT steps the counter and jumps back while it is
        below the stop: one instruction an iteration *)
     let up = Int64.compare step 0L > 0 in
     let jf = here fc in
     abc fc (if up then "JFLTI" else "JFGTI") i n 0;
     word fc 0;
     let top = here fc in
     (match v.vglobal with None -> abc fc "MOV" (reg_of loc fc v) i 0 | Some _ -> abx fc "SETG" i (global_index loc v));
     let lp = { breaks = []; conts = []; finally_depth = List.length fc.finallies } in
     fc.loops <- lp :: fc.loops;
     stmts fc body;
     List.iter (fun j -> patch fc j (here fc)) lp.conts;
     let back = here fc in
     abc fc (if up then "FORLT" else "FORGT") i n k;
     word fc 0;
     patch fc back top;
     fc.loops <- List.tl fc.loops;
     patch fc jf (here fc);
     List.iter (fun j -> patch fc j (here fc)) lp.breaks
   | ForList (v, e, body) -> (
     let seq = temp loc fc in
     (match base_ty e.ty with
      | TList _ | TStr -> into fc e seq
      | TDict _ -> let r = expr fc e in abc fc "DKEYS" seq r (dict_kind loc `Key e.ty)
      | TDictView _ -> into fc e seq
      | ty -> unsupported loc "a for loop over a %s in the VM" (ty_name ty));
     let is_str = base_ty e.ty = TStr in
     let get = if is_str then "SGET"
       else match base_ty e.ty with TDict (k, _) -> list_op "LGET" k | _ -> list_op "LGET" (elt_of loc e.ty) in
     let i = temp loc fc in
     abx fc "LOADI" i 32768;
     let one = temp loc fc in
     abx fc "LOADI" one (1 + 32768);
     let n = temp loc fc and t = temp loc fc in
     let top = here fc in
     abc fc (if is_str then "STRLEN" else "LLEN") n seq 0;
     let jf = here fc in
     abc fc "JFLTI" i n 0;
     word fc 0;
     (match v.vglobal with
      | None -> abc fc get (reg_of loc fc v) seq i
      | Some _ -> abc fc get t seq i; abx fc "SETG" t (global_index loc v));
     loop_body fc body ~cont:(fun () -> abc fc "ADDI" i i one) ~top;
     patch fc jf (here fc);
     patch_breaks fc)
   | ForIter (v, e, body) ->
     (* over a generator: a generator call (closed when the loop is left early, as CPython
        closes the one the loop held), or one held elsewhere (left open) *)
     let e, owned = match e.e with
       | Call (Builtin { bk = IterOp "borrow"; _ }, [ g ], _) -> (g, false)
       | Call _ | CallValue _ -> (e, true)
       | _ -> (e, false) in
     let g = temp loc fc in
     into fc e g;
     let sent = temp loc fc in
     abc fc "LOADNIL" sent 0 0;
     let t = temps loc fc 2 in
     if owned then fc.finallies <- Close g :: fc.finallies;
     let top = here fc in
     abc fc "RESUME" t g sent;
     word fc 1;
     let jt = jump fc "JT" (t + 1) in
     (match v.vglobal with None -> abc fc "MOV" (reg_of loc fc v) t 0 | Some _ -> abx fc "SETG" t (global_index loc v));
     loop_body fc body ~cont:(fun () -> ()) ~top;
     patch fc jt (here fc);
     let region_end = here fc in
     if owned then fc.finallies <- List.tl fc.finallies;
     patch_breaks fc;
     (* a break lands here too: let go of it (nothing to do when it ended); what its close
        raises is reported as ignored, as CPython reports it *)
     if owned then begin
       abc fc "RESUME" t g sent;
       word fc 5;
       (* an exception leaving the loop lets go of it too, then goes on *)
       let over = jump fc "JMP" 0 in
       let e = temp loc fc in
       fc.handlers <- fc.handlers @ [ { hstart = top; hend = region_end; htarget = here fc; hcls = -1; hreg = e } ];
       abc fc "RESUME" t g sent;
       word fc 5;
       abc fc "RERAISE" e 0 0;
       patch fc over (here fc)
     end
   | Return e ->
     let r = match e with Some e -> Some (expr fc e) | None -> None in
     (* the finally bodies around run first; the value is kept in its register *)
     let keep = match r with Some r -> let t = temp loc fc in abc fc "MOV" t r 0; Some t | None -> None in
     run_finallies fc (List.length fc.finallies);
     (match keep with Some t -> abc fc "RET" t 0 0 | None -> abc fc "RET0" 0 0 0)
   | Break -> (
     match fc.loops with
     | lp :: _ -> run_finallies fc (List.length fc.finallies - lp.finally_depth); lp.breaks <- jump fc "JMP" 0 :: lp.breaks
     | [] -> unsupported loc "break outside a loop")
   | Continue -> (
     match fc.loops with
     | lp :: _ -> run_finallies fc (List.length fc.finallies - lp.finally_depth); lp.conts <- jump fc "JMP" 0 :: lp.conts
     | [] -> unsupported loc "continue outside a loop")
   | Pass | SuperInit -> ()
   | Raise (Some e, _) -> let r = expr fc e in abc fc "RAISE" r 0 0
   | Raise (None, Some v) -> abc fc "RERAISE" (reg_of loc fc v) 0 0
   | Raise (None, None) ->
     (* the exception being handled (an except clause's, or the one in flight in a finally),
        raised on; RuntimeError where none is *)
     let w = temp loc fc in
     abx fc "CALLN" w 0; word fc (native "exc.reraise");
     abc fc "RERAISE" w 0 0
   | Try (body, hs, orelse, fin) -> try_ fc loc body hs orelse fin
   | BaseInit (m, args, order) ->
     let link = if is_dinit m then dc_init_link m.mcls else meth_link m in
     let base = temps loc fc (1 + List.length args) in
     abc fc "MOV" base 0 0;
     let arr = Array.of_list args in
     let order = full_order (Array.length arr) order in
     List.iter (fun i -> into fc arr.(i) (base + 1 + i)) order;
     abc fc "CALL" base (1 + List.length args) 0;
     word fc (funcref link)
   | With (m, v, enter, exit_, body) -> with_ fc loc m v enter exit_ body
   | Yield (e, x) -> (
     let r = expr fc e in
     match x with
     | Some x when x.vglobal = None && not x.boxed ->
       abc fc "YIELD" r (reg_of loc fc x) 1;
       (* a send type that cannot hold None: next() or a for loop resuming it is a TypeError *)
       let holds_none = match base_ty x.vty with
         | TNone | TOptional _ | TAny -> true
         | TUnion ts -> List.mem TNone ts
         | _ -> false in
       if not holds_none then begin
         let w = temp loc fc in
         abx fc "LOADK" w (const_index (KStr (ty_name (resolve x.vty))));
         abx fc "CALLN" w 1; word fc (native "gen.check_sent")
       end
     | Some _ -> unsupported loc "a global taking a yield's value in the VM"
     | None -> abc fc "YIELD" r 0 0)
   | YieldFrom (e, x) ->
     (* each value the generator yields is yielded on, what is sent passed on; its return
        value is x's *)
     let g = temp loc fc in
     into fc e g;
     let sent = temp loc fc in
     abc fc "LOADNIL" sent 0 0;
     let t = temps loc fc 2 in
     let top = here fc in
     abc fc "RESUME" t g sent;
     word fc (1 lor 0x80);   (* what was sent to this generator, None or not, sent on *)
     let check = here fc in
     let jt = jump fc "JT" (t + 1) in
     let ystart = here fc in
     (* into the union this generator yields, each value of a generator of one of its members *)
     let inner = match base_ty e.ty with TIter y | TGen (y, _, _) -> y | _ -> TAny in
     (if union_ok fc.yields && not (union_ok inner) then begin
        let b = temp loc fc in
        box_reg fc loc inner t b;
        abc fc "YIELD" b sent 1
      end
      else abc fc "YIELD" t sent 1);
     let yend = here fc in
     jump_to fc "LOOP" 0 top;
     (* closed while it waits here (close(), or dropped): the generator it delegates to is
        closed first, then GeneratorExit goes on, as CPython's yield from does *)
     let e = temp loc fc in
     fc.handlers <- fc.handlers @ [ { hstart = ystart; hend = yend; htarget = here fc;
                                      hcls = classref Semantic.Exceptions.generator_exit; hreg = e } ];
     let c = temps loc fc 2 in
     abc fc "RESUME" c g g;
     word fc 4;
     abc fc "RERAISE" e 0 0;
     (* another exception thrown in while it waits here: thrown into the generator it delegates
        to (M_FORTHROW), and on as its next value, or its end, says *)
     let thrown = temp loc fc in
     fc.handlers <- fc.handlers @ [ { hstart = ystart; hend = yend; htarget = here fc; hcls = -1; hreg = thrown } ];
     abc fc "RESUME" t g thrown;
     word fc 7;
     jump_to fc "LOOP" 0 check;
     patch fc jt (here fc);
     (match x with
      | Some x when x.vglobal = None -> abc fc "MOV" (reg_of loc fc x) t 0
      | Some _ -> unsupported loc "a global taking a yield from's value in the VM"
      | None -> ())
   | Await _ -> unsupported loc "coroutines in the VM");
  fc.top <- saved

(* A loop's body, its continue point (cont, then the back edge to top). *)
and loop_body fc body ~cont ~top =
  let lp = { breaks = []; conts = []; finally_depth = List.length fc.finallies } in
  fc.loops <- lp :: fc.loops;
  stmts fc body;
  let c = here fc in
  List.iter (fun j -> patch fc j c) lp.conts;
  cont ();
  jump_to fc "LOOP" 0 top;
  fc.loops <- List.tl fc.loops;
  fc.loops <- { lp with conts = [] } :: fc.loops   (* its breaks, for patch_breaks *)

and patch_breaks fc =
  match fc.loops with
  | lp :: rest -> List.iter (fun j -> patch fc j (here fc)) lp.breaks; fc.loops <- rest
  | [] -> ()

(* The innermost n finally bodies, innermost first (a return, break or continue leaving them). *)
and run_finallies fc n =
  let rec go k fs =
    if k > 0 then match fs with
      | c :: rest ->
        let saved = fc.finallies in
        fc.finallies <- rest;
        (match c with
         | Fin f -> stmts fc f
         | Close g ->
           let t = temps A.no_loc fc 2 in
           abc fc "RESUME" t g g;
           word fc 5
         | Exit (m, exit_, holes) ->
           let from = here fc in
           with_exit fc A.no_loc m exit_ None;
           holes := (from, here fc) :: !holes
         | Handled prev -> handling_leave fc A.no_loc prev);
        fc.finallies <- saved;
        go (k - 1) rest
      | [] -> () in
  go n fc.finallies

(* The exception in register e is the one being handled while [body] runs (an except clause's
   body, a finally or an __exit__ run with it in flight: sys.exception(), a bare raise, a later
   exception's __context__), and what was handled before is again after it, however it is left:
   at its end, by a return, break or continue (a cleanup), or by an exception (a handler around
   it, which raises that one on). *)
and handling fc loc e body =
  let prev = temp loc fc in
  let w = temp loc fc in
  abc fc "MOV" w e 0;
  abx fc "CALLN" w 1; word fc (native "exc.enter");
  abc fc "MOV" prev w 0;
  fc.finallies <- Handled prev :: fc.finallies;
  let start = here fc in
  body ();
  let stop = here fc in
  fc.finallies <- List.tl fc.finallies;
  handling_leave fc loc prev;
  if stop > start then begin
    let over = jump fc "JMP" 0 in
    let e2 = temp loc fc in
    fc.handlers <- fc.handlers @ [ { hstart = start; hend = stop; htarget = here fc; hcls = -1; hreg = e2 } ];
    handling_leave fc loc prev;
    abc fc "RERAISE" e2 0 0;
    patch fc over (here fc)
  end

and handling_leave fc loc prev =
  let w = temp loc fc in
  abc fc "MOV" w prev 0;
  abx fc "CALLN" w 1; word fc (native "exc.leave")

(* A register read as a local of type ty (in an expression the compiler builds). *)
and reg_local fc r ty loc =
  let v = { vname = "$t"; vty = ty; vid = -1 - r; raw = false; boxed = false; cname_ = ""; vglobal = None;
            vmaybe = false; vforward = None } in
  Hashtbl.replace fc.vars v.vid r;
  { e = Local v; ty; loc }

(* __exit__ on the manager in register m: with the exception in register e as its type, value
   and traceback (the VM has no type or traceback objects: an __exit__ may only test those for
   None, which with_ checks), or with None for all three. Its result into a new register. *)
and with_exit fc loc m (exit_ : meth) (e : int option) =
  let saved = fc.top in
  let recv = reg_local fc m (TClass exit_.mcls) loc in
  let arg (p : param) = match e with
    | Some r -> reg_local fc r p.pvar.vty loc
    | None -> { e = None_; ty = p.pvar.vty; loc } in
  let args = recv :: List.map arg exit_.msig.params in
  let d = temp loc fc in
  call fc loc exit_.msig.ret (Method exit_) args (List.init (List.length args) Fun.id) d;
  fc.top <- saved;
  ignore d

(* with m as v: body (CPython's: the manager's __enter__, then the body; __exit__ with the
   exception that leaves the body, which a true result swallows, or with three Nones when it
   ends, returns, breaks or continues) *)
and with_ fc loc m v (enter : meth) (exit_ : meth) body =
  (* the type and the traceback the VM passes as the exception itself: only `is None` reads them *)
  List.iteri (fun i (p : param) ->
      if i <> 1 then begin
        let all = ref 0 and tested = ref 0 in
        List.iter (iter_expr (fun (x : expr) ->
            match x.e with
            | Local u when u == p.pvar -> incr all
            | IsNone ({ e = Local u; _ }, _) when u == p.pvar -> incr tested
            | _ -> ())) (block_exprs exit_.mbody);
        if !all > !tested then
          unsupported exit_.mloc "an __exit__ that reads its %s other than for None in the VM"
            (if i = 0 then "exception's type" else "traceback")
      end) exit_.msig.params;
  let mreg = temp loc fc in
  into fc m mreg;
  let entered = temp loc fc in
  call fc loc enter.msig.ret (Method enter) [ reg_local fc mreg m.ty loc ] [ 0 ] entered;
  (match v with Some v -> assign fc loc v (reg_local fc entered enter.msig.ret loc) | None -> ());
  let holes = ref [] in
  fc.finallies <- Exit (mreg, exit_, holes) :: fc.finallies;
  let start = here fc in
  stmts fc body;
  let stop = here fc in
  fc.finallies <- List.tl fc.finallies;
  with_exit fc loc mreg exit_ None;
  let over = jump fc "JMP" 0 in
  (* an exception leaving the body (not one an __exit__ copied for a jump raises) *)
  let e = temp loc fc in
  let target = here fc in
  let rec ranges from = function
    | (a, b) :: rest -> (from, a) :: ranges b rest
    | [] -> [ (from, stop) ] in
  List.iter (fun (a, b) ->
      if b > a then fc.handlers <- fc.handlers @ [ { hstart = a; hend = b; htarget = target; hcls = -1; hreg = e } ])
    (ranges start (List.sort Stdlib.compare !holes));
  let saved = fc.top in
  let recv = reg_local fc mreg (TClass exit_.mcls) loc in
  let args = recv :: List.map (fun (p : param) -> reg_local fc e p.pvar.vty loc) exit_.msig.params in
  let r = temp loc fc in
  handling fc loc e (fun () -> call fc loc exit_.msig.ret (Method exit_) args (List.init (List.length args) Fun.id) r);
  (* a true result swallows it: on after the with *)
  (match base_ty exit_.msig.ret with
   | TBool -> let j = jump fc "JT" r in abc fc "RERAISE" e 0 0; patch fc j (here fc)
   | _ -> abc fc "RERAISE" e 0 0);
  fc.top <- saved;
  patch fc over (here fc)

and try_ fc loc body hs orelse fin =
  let start = here fc in
  if fin <> [] then fc.finallies <- Fin fin :: fc.finallies;
  let inner_start = here fc in
  stmts fc body;
  let inner_end = here fc in
  let to_else = jump fc "JMP" 0 in
  let ends = ref [] in
  List.iter (fun h ->
      let target = here fc in
      let reg = match h.hvar with Some v -> reg_of loc fc v | None -> temp loc fc in
      List.iter (fun c ->
          let cls = if c.cbuiltin && c.cname = "BaseException" then -1 else classref c in
          fc.handlers <- fc.handlers @ [ { hstart = inner_start; hend = inner_end; htarget = target; hcls = cls; hreg = reg } ])
        h.hclasses;
      handling fc loc reg (fun () -> stmts fc h.hbody);
      ends := jump fc "JMP" 0 :: !ends) hs;
  patch fc to_else (here fc);
  stmts fc orelse;
  List.iter (fun j -> patch fc j (here fc)) !ends;
  if fin <> [] then begin
    fc.finallies <- List.tl fc.finallies;
    let region_end = here fc in
    (* normal completion: the finally, then on *)
    stmts fc fin;
    let over = jump fc "JMP" 0 in
    (* any exception in the body, the handlers or else: the finally, then raised again *)
    let e = temp loc fc in
    fc.handlers <- fc.handlers @ [ { hstart = start; hend = region_end; htarget = here fc; hcls = -1; hreg = e } ];
    handling fc loc e (fun () -> stmts fc fin);
    abc fc "RERAISE" e 0 0;
    patch fc over (here fc)
  end

(* -- functions ------------------------------------------------------------------------- *)

let u32 b n = Buffer.add_int32_le b (Int32.of_int (n land 0xffffffff))
let u16 b n = Buffer.add_uint16_le b (n land 0xffff)
let str b s = u32 b (String.length s); Buffer.add_string b s

(* A function's record in the image: its code and tables. *)
(* A parameter's default as the image keeps it, for a call of a function value from dynamic code:
   0 none (required), 1 None, 2 False, 3 True, 4 an int, 5 a float, 6 a str, 7 another expression
   (such a call that leaves it out is refused). *)
let rec default_word b (d : expr option) =
  match d with
  | None -> Buffer.add_uint8 b 0
  | Some { e = Call (Builtin { bk = AnyBox; _ }, [ x ], _); _ } -> default_word b (Some x)
  | Some { e = None_; _ } -> Buffer.add_uint8 b 1
  | Some { e = Bool v; _ } -> Buffer.add_uint8 b (if v then 3 else 2)
  | Some { e = Int n; _ } -> Buffer.add_uint8 b 4; Buffer.add_int64_le b n
  | Some { e = Neg { e = Int n; _ }; _ } -> Buffer.add_uint8 b 4; Buffer.add_int64_le b (Int64.neg n)
  | Some { e = Float (f, _); _ } -> Buffer.add_uint8 b 5; Buffer.add_int64_le b (Int64.bits_of_float f)
  | Some { e = Neg { e = Float (f, _); _ }; _ } -> Buffer.add_uint8 b 5; Buffer.add_int64_le b (Int64.bits_of_float (-.f))
  | Some { e = Str x; _ } -> Buffer.add_uint8 b 6; u32 b (String.length x); Buffer.add_string b x
  | Some _ -> Buffer.add_uint8 b 7

let emit_func ~link ~shown ?qual ~file ~(defloc : loc) ~nparams ?(ptys = []) ?(params = []) ?ret fc =
  let b = Buffer.create 256 in
  str b link;
  str b shown;
  str b (Option.value qual ~default:shown);   (* as a value's repr and errors name it (CPython's __qualname__) *)
  str b file;
  u32 b (max 0 (defloc.line - !line_base));
  u16 b nparams;
  u16 b (max fc.maxreg (max nparams 1));
  (* the parameters' and the result's types, for dynamic code's calls (each 1 + its index; 0:
     none, a method's self or a type dynamic code cannot pass) *)
  let ty_word = function
    | None -> 0
    | Some t -> (try 1 + type_index defloc t with Unsupported _ -> 0) in
  let ptys = List.map Option.some ptys in
  let ptys = List.init (nparams - List.length ptys) (fun _ -> None) @ ptys in
  List.iter (fun t -> u32 b (ty_word t)) ptys;
  u32 b (ty_word ret);
  (* a generator function's: what it yields *)
  u32 b (ty_word (match ret with Some (TIter t | TGen (t, _, _)) -> Some t | _ -> None));
  (* the parameters' names, kinds (0 by position or keyword, 1 by position only, 2 by keyword
     only, 3 *args) and defaults, for dynamic code's calls with keywords; a method's self first *)
  let params = List.map Option.some params in
  let params = List.init (nparams - List.length params) (fun _ -> None) @ params in
  List.iter (function
      | None -> u32 b 0; Buffer.add_uint8 b 1; Buffer.add_uint8 b 0
      | Some (p : param) ->
        u32 b (String.length p.pname); Buffer.add_string b p.pname;
        Buffer.add_uint8 b (match p.pkind with Positional -> 0 | PosOnly -> 1 | KwOnly -> 2 | VarArgs -> 3);
        default_word b p.pdefault) params;
  u32 b fc.pc;
  (* the code starts on a 4-byte boundary of the image (write_image pads before it): the VM reads
     it in place, and a Cortex-M0+ has no unaligned loads *)
  let hd = b in
  let b = Buffer.create 256 in
  for i = 0 to fc.pc - 1 do u32 b fc.code.(i) done;
  let lines = List.rev fc.lines in
  u32 b (List.length lines);
  List.iter (fun (pc, l) -> u32 b pc; u32 b l) lines;
  u32 b (List.length fc.handlers);
  List.iter (fun h -> u32 b h.hstart; u32 b h.hend; u32 b h.htarget; u32 b h.hcls; u16 b h.hreg; u16 b 0) fc.handlers;
  (* the typed registers: each its number and 1 + its type's index (a type the table cannot
     hold: left out, the register traced conservatively) *)
  let typed = List.filter_map (fun (r, t) -> match type_index defloc t with
      | i -> Some (r, i + 1)
      | exception Unsupported _ -> None) (List.sort (fun (a, _) (b, _) -> Int.compare a b) fc.rtypes) in
  u32 b (List.length typed);
  List.iter (fun (r, i) -> u16 b r; u16 b 0; u32 b i) typed;
  !img.funcs <- (hd, b) :: !img.funcs;
  !img.nfuncs <- !img.nfuncs + 1

(* A function body: its parameters in registers 0.. (self first for a method). *)
let rec has_yield (ss : stmt list) =
  List.exists (fun (s : stmt) ->
      match s.s with
      | Yield _ | YieldFrom _ -> true
      | If (_, a, b) -> has_yield a || has_yield b
      | While (_, b) | ForRange (_, _, _, _, b) | ForList (_, _, b) | ForIter (_, _, b) | With (_, _, _, _, b) -> has_yield b
      | Try (b, hs, o, f) -> has_yield b || List.exists (fun h -> has_yield h.hbody) hs || has_yield o || has_yield f
      | _ -> false) ss

let compile_body ?(echo = false) ?(captures = []) ?(captures_self = false) ?self_ty ?(ret = TNone) ~self ~(params : param list) (body : stmt list) =
  let fc = new_fc ~echo in
  fc.yields <- (match ret with TIter t | TGen (t, _, _) -> t | _ -> TNone);
  (* a generator's call makes the generator, its arguments in its registers *)
  if has_yield body then abc fc "GEN" 0 0 0;
  let n0 = if self then 1 else 0 in
  if self then ignore (temp A.no_loc fc);
  List.iter (fun (p : param) ->
      let r = temp A.no_loc fc in
      Hashtbl.replace fc.vars p.pvar.vid r) params;
  (* a closure's captures, then self if it reads it: copied there by the call *)
  List.iter (fun (v : var) -> Hashtbl.replace fc.vars v.vid (temp A.no_loc fc)) captures;
  if captures_self then fc.self_reg <- temp A.no_loc fc;
  let own = List.filter (fun (v : var) -> not (List.memq v captures)) (List.rev (vars_of_stmts [] body)) in
  List.iter (fun v -> ignore (reg_of A.no_loc fc v)) own;
  (* the registers given so far are the variables' for the whole call (a temporary is above
     them): each holds its variable's values (a cell, a 1-tuple, for one a closure shares and
     changes), or the 0 the call clears it to *)
  (* (a parameter a closure shares and changes holds the argument until its cell is made, below:
     left untyped) *)
  let var_ty (v : var) = if v.boxed then TTuple [ v.vty ] else v.vty in
  let pvars = List.map (fun (p : param) -> p.pvar) params in
  let vars = List.fold_left (fun acc (v : var) -> if List.memq v acc then acc else v :: acc) [] (pvars @ captures @ own) in
  fc.rtypes <- Hashtbl.fold (fun vid r acc -> if vid >= 0 then r :: acc else acc) fc.vars []
               |> List.sort_uniq Int.compare
               |> List.filter_map (fun r ->
                   match List.filter (fun (v : var) -> v.vglobal = None && Hashtbl.find_opt fc.vars v.vid = Some r) vars with
                   | [ v ] when v.boxed && List.memq v pvars -> None
                   | [ v ] -> Some (r, var_ty v)
                   | _ -> None);
  (match (self, self_ty) with true, Some t -> fc.rtypes <- (0, t) :: fc.rtypes | _ -> ());
  (* the variables a closure shares and that change live in cells (1-tuples), made here *)
  List.iter (fun (p : param) ->
      if p.pvar.boxed then (let r = Hashtbl.find fc.vars p.pvar.vid in abc fc "NEWTUP" r r 1; word fc (tuple_type A.no_loc (TTuple [ p.pvar.vty ])))) params;
  List.iter (fun (v : var) ->
      if v.boxed && not (List.exists (fun (p : param) -> p.pvar == v) params) then begin
        let r = reg_of A.no_loc fc v in
        abc fc "LOADNIL" r 0 0;
        abc fc "NEWTUP" r r 1;
        word fc (tuple_type A.no_loc (TTuple [ v.vty ]))
      end) own;
  stmts fc body;
  abc fc "RET0" 0 0 0;
  (fc, n0 + List.length params)

(* the closures' qualified names (Hir.closure_qualnames), set by register_closures *)
let qualnames : (func * string) list ref = ref []

let shown_name (f : func) =
  if f.name = "$init" || f.name = "$start" then "<module>" else if f.name = "lambda" then "<lambda>" else f.name

(* the file of what is being compiled, for the instances it asks for *)
let cur_file = ref ""

let compile_func file (f : func) =
  cur_file := file;
  if f.extern <> None || f.fast.type_params <> [] then ()   (* a generic one: its instances *)
  else begin
    let fc, n = compile_body ~captures:f.captures ~captures_self:(f.captures_self <> None) ~ret:f.fsig.ret ~self:false ~params:f.fsig.params f.body in
    emit_func ~link:(fn_link f) ~shown:(shown_name f) ?qual:(List.assq_opt f !qualnames) ~file ~defloc:f.floc_ ~nparams:n
      ~ptys:(List.map (fun (p : param) -> p.pvar.vty) f.fsig.params) ~params:f.fsig.params ~ret:f.fsig.ret fc
  end

let compile_meth file (m : meth) =
  cur_file := file;
  if m.mhost <> None || m.mast.type_params <> [] then ()
  else begin
    let fc, n = compile_body ~self:true ~self_ty:(TClass m.mcls) ~ret:m.msig.ret ~params:m.msig.params m.mbody in
    emit_func ~link:(meth_link m) ~shown:m.mname ~qual:((generic_of m.mcls).cname ^ "." ^ m.mname) ~file ~defloc:m.mloc ~nparams:n
      ~ptys:(List.map (fun (p : param) -> p.pvar.vty) m.msig.params) ~params:m.msig.params ~ret:m.msig.ret fc
  end

(* -- generic instances -------------------------------------------------------------------- *)

let pending_instances : (unit -> unit) Queue.t = Queue.create ()
let requested_instances : (string, unit) Hashtbl.t = Hashtbl.create 8

let inst_link base tys = base ^ "[" ^ String.concat ", " (List.map ty_name tys) ^ "]"

(* the type parameters bound to the arguments while k runs (an instance's own: nothing of the
   instance that asked for it) *)
let rec has_tvar (t : ty) =
  match t with
  | TVar _ -> true
  | TClass _ -> false
  | t -> let found = ref false in ignore (Semantic.Types.map_ty (fun u -> if has_tvar u then found := true; u) t); !found

let with_subst loc (tps : A.type_param list) tys k =
  if List.length tps <> List.length tys then unsupported loc "this generic function's type arguments in the VM";
  if List.exists has_tvar tys then unsupported loc "a generic function called with a type parameter of a generic class in the VM";
  let saved = !tsubst in
  tsubst := List.combine (List.map (fun (p : A.type_param) -> p.tname) tps) tys;
  Fun.protect ~finally:(fun () -> tsubst := saved) k

(* a constrained generic's combination for these arguments (Hir.func.mono), checked again with them *)
let mono_of loc mono tys =
  match List.find_opt (fun (k, _) -> List.length k = List.length tys && List.for_all2 equal_ty k tys) mono with
  | Some (_, g) -> g
  | None -> unsupported loc "this combination of a constrained generic's type arguments in the VM"

let () =
  request_func := fun loc f tys ->
    let link = inst_link (fn_link f) tys in
    if not (Hashtbl.mem requested_instances link) then begin
      Hashtbl.replace requested_instances link ();
      let g = if f.mono = [] then f else mono_of loc f.mono tys in
      let file = !cur_file in
      Queue.push (fun () ->
          with_subst loc f.fast.type_params tys (fun () ->
              cur_file := file;
              let fc, n = compile_body ~captures:g.captures ~captures_self:(g.captures_self <> None) ~ret:g.fsig.ret ~self:false ~params:g.fsig.params g.body in
              emit_func ~link ~shown:(shown_name f) ?qual:(List.assq_opt f !qualnames) ~file ~defloc:f.floc_ ~nparams:n
                ~ptys:(List.map (fun (p : param) -> p.pvar.vty) g.fsig.params) ~params:g.fsig.params ~ret:g.fsig.ret fc))
        pending_instances
    end;
    link

let () =
  request_meth := fun loc m tys ->
    let link = inst_link (meth_link m) tys in
    if not (Hashtbl.mem requested_instances link) then begin
      Hashtbl.replace requested_instances link ();
      let g = if m.mmono = [] then m else mono_of loc m.mmono tys in
      let file = !cur_file in
      Queue.push (fun () ->
          with_subst loc m.mast.type_params tys (fun () ->
              cur_file := file;
              let fc, n = compile_body ~self:true ~self_ty:(TClass m.mcls) ~ret:g.msig.ret ~params:g.msig.params g.mbody in
              emit_func ~link ~shown:m.mname ~qual:((generic_of m.mcls).cname ^ "." ^ m.mname) ~file ~defloc:m.mloc ~nparams:n
                ~ptys:(List.map (fun (p : param) -> p.pvar.vty) g.msig.params) ~params:g.msig.params ~ret:g.msig.ret fc))
        pending_instances
    end;
    link

let () =
  request_closure := fun _loc f ->
    let subst = !tsubst in
    let link = inst_link (fn_link f) (List.map snd subst) in
    if not (Hashtbl.mem requested_instances link) then begin
      Hashtbl.replace requested_instances link ();
      let file = !cur_file in
      Queue.push (fun () ->
          let saved = !tsubst in
          tsubst := subst;
          Fun.protect ~finally:(fun () -> tsubst := saved) (fun () ->
              cur_file := file;
              let fc, n = compile_body ~captures:f.captures ~captures_self:(f.captures_self <> None) ~ret:f.fsig.ret ~self:false ~params:f.fsig.params f.body in
              emit_func ~link ~shown:(shown_name f) ?qual:(List.assq_opt f !qualnames) ~file ~defloc:f.floc_ ~nparams:n
                ~ptys:(List.map (fun (p : param) -> p.pvar.vty) f.fsig.params) ~params:f.fsig.params ~ret:f.fsig.ret fc))
        pending_instances
    end;
    link

let compile_instances () =
  while not (Queue.is_empty pending_instances) do
    (Queue.pop pending_instances) ()
  done

(* The __init__ a dataclass generates: its fields from the parameters, the others from their
   defaults, then __post_init__. *)
let compile_dc_init file (c : cls) =
  let fc = new_fc ~echo:false in
  ignore (temp c.cloc fc);
  let inits = Semantic.Decl.dc_init_fields c in
  List.iter (fun (f : field) -> let r = temp c.cloc fc in Hashtbl.replace fc.vars (- (Hashtbl.hash f.fname) - 1) r) inits;
  List.iteri (fun i (f : field) ->
      if not f.fopts.finitvar then abc fc "SETF" 0 (field_index c.cloc c f.fname) (1 + i)) inits;
  List.iter (fun (f : field) ->
      if not f.fopts.finit then
        match (f.fopts.ffactory_x, f.fdefault) with
        | Some e, _ | None, Some e -> let r = expr fc e in abc fc "SETF" 0 (field_index c.cloc c f.fname) r
        | None, None -> ()) (generic_of c).dfields;
  (match find_method c "__post_init__" with
   | Some m ->
     let base = temps c.cloc fc 1 in
     abc fc "MOV" base 0 0;
     abc fc "CALL" base 1 0;
     word fc (funcref (meth_link m))
   | None -> ());
  abc fc "RET0" 0 0 0;
  emit_func ~link:(dc_init_link c) ~shown:"__init__" ~qual:((generic_of c).cname ^ ".__init__") ~file ~defloc:c.cloc ~nparams:(1 + List.length inits)
    ~ptys:(List.map (fun (f : field) -> f.fty) inits) ~ret:TNone fc

(* An object of a plain class of dynamic code carries the attributes set after __init__ (`p.y = 5`)
   in one more field, "<attrs>": an Any, a dict of them once one is set. *)
let rec carries_attrs (c : cls) =
  let rec plain (c : cls) = match c.base with None -> true | Some b -> not b.cbuiltin && plain b in
  (match c.base with Some b when not b.cbuiltin -> carries_attrs b | _ -> false)
  || (Hashtbl.mem Semantic.Types.dynamic_mods c.cmod && plain c && not (generic_of c).dataclass)

let emit_class (c : cls) =
  let g = generic_of c in
  if g.maybe_unset <> [] || g.init_skipped then
    unsupported c.cloc "fields of %s that may be read before they are set (CPython's AttributeError) in the VM" c.cname;
  (* a method the C++ path writes itself (a dataclass's __str__) is not in the image *)
  (* (a generic method has no slot: each call names its instance) *)
  let find_method c n = match find_method c n with
    | Some m when m.mhost = None && not (is_default_text m) && m.mast.type_params = [] -> Some m
    | _ -> None in
  let b = Buffer.create 128 in
  str b (class_link c);
  str b g.cname;
  str b (match Hashtbl.find_opt mod_pynames c.cmod with Some p -> p | None -> "__main__");
  str b (exc_type_name c);
  str b (match c.base with Some bc -> class_link bc | None -> "");
  let fields = List.map (fun (f : field) -> (f.fname, type_index f.floc f.fty)) (all_fields c)
               @ (if carries_attrs c then [ ("<attrs>", type_index c.cloc TAny) ] else []) in
  u32 b (List.length fields);
  List.iter (fun (n, t) -> str b n; u32 b t) fields;
  Buffer.add_uint8 b (if g.dataclass && g.drepr && find_method c "__repr__" = None then 1 else 0);
  let names = vtable_names c in
  u32 b (List.length names);
  List.iter (fun n -> match find_method c n with Some m -> str b (meth_link m) | None -> str b "") names;
  str b (match find_method c "__repr__" with Some m -> meth_link m | None -> "");
  str b (match find_method c "__str__" with Some m -> meth_link m | None -> "");
  !img.classes <- b :: !img.classes;
  !img.nclasses <- !img.nclasses + 1

(* -- the image ------------------------------------------------------------------------- *)

let write_image ~entry =
  let im = !img in
  let b = Buffer.create 4096 in
  u32 b 0x43424853;
  u16 b 10;
  u16 b 0;
  let consts = items im.consts in
  u32 b (List.length consts);
  List.iter (function
      | KInt n -> Buffer.add_uint8 b 0; Buffer.add_int64_le b n
      | KFloat f -> Buffer.add_uint8 b 1; Buffer.add_int64_le b (Int64.bits_of_float f)
      | KStr s -> Buffer.add_uint8 b 2; str b s) consts;
  let types = items im.types in
  u32 b (List.length types);
  List.iter (fun d ->
      match d with
      | DInt -> Buffer.add_uint8 b 0 | DFloat -> Buffer.add_uint8 b 1 | DBool -> Buffer.add_uint8 b 2
      | DNone -> Buffer.add_uint8 b 3 | DStr -> Buffer.add_uint8 b 4
      | DList e -> Buffer.add_uint8 b 5; u32 b e
      | DDict (k, v) -> Buffer.add_uint8 b 6; u32 b k; u32 b v
      | DClass c -> Buffer.add_uint8 b 7; u32 b c
      | DOpt e -> Buffer.add_uint8 b 8; u32 b e
      | DTuple ts -> Buffer.add_uint8 b 9; u32 b (List.length ts); List.iter (u32 b) ts
      | DExc -> Buffer.add_uint8 b 10 | DGen -> Buffer.add_uint8 b 11 | DFn -> Buffer.add_uint8 b 12
      | DAny -> Buffer.add_uint8 b 13) types;
  u32 b im.nfuncs;
  List.iter (fun (hd, rest) ->
      Buffer.add_buffer b hd;
      while Buffer.length b land 3 <> 0 do Buffer.add_uint8 b 0 done;
      Buffer.add_buffer b rest) (List.rev im.funcs);
  u32 b im.nclasses;
  List.iter (Buffer.add_buffer b) (List.rev im.classes);
  let refs t = let xs = items t in u32 b (List.length xs); List.iter (str b) xs in
  refs im.funcrefs;
  refs im.classrefs;
  let gs = items im.globals in
  u32 b (List.length gs);
  List.iter (fun (n, t) -> str b n; u32 b t) gs;
  refs im.natives;
  str b entry;
  Buffer.contents b

(* Classes in an order where each comes after its base. *)
let ordered_classes (cs : cls list) =
  let seen = ref [] in
  let rec visit (c : cls) =
    if not (List.memq c !seen) then begin
      (match c.base with Some b when List.memq b cs -> visit b | _ -> ());
      seen := c :: !seen
    end in
  List.iter visit cs;
  List.rev !seen

(* The whole program as an image whose entry is the first module's start. *)
let register_closures (p : program) =
  qualnames := List.concat_map closure_qualnames p.modules;
  Hashtbl.reset own_modules;
  List.iter (fun (m : module_) -> Hashtbl.replace own_modules m.mod_name ()) p.modules;
  Hashtbl.reset closure_keys;
  List.iter (fun (m : module_) ->
      List.iter (fun ((f : func), _) -> Hashtbl.replace closure_keys (func_key f) ()) m.closures;
      List.iter (fun ((f : func), _) -> Hashtbl.replace closure_keys (func_key f) ()) m.method_closures) p.modules

let compile (p : program) : string =
  img := new_img ();
  Queue.clear pending_instances;
  Hashtbl.reset requested_instances;
  register_closures p;
  let file_of (m : module_) = if m == p.root then Filename.basename m.file else m.file in
  let classes = List.concat_map (fun (m : module_) -> List.filter_map (function IClass c when c.chost = None -> Some (m, c) | _ -> None) m.items) p.modules in
  List.iter (fun (m, c) ->
      let file = file_of m in
      List.iter (compile_meth file) (generic_of c).methods;
      if (generic_of c).dataclass && (generic_of c).dinit <> None then compile_dc_init file c) classes;
  List.iter (fun (m : module_) ->
      List.iter (function IFunc f -> compile_func (file_of m) f | _ -> ()) m.items;
      (* (a closure in a generic function: an instance with each of its instances) *)
      List.iter (fun ((f : func), (outer : func)) -> if outer.fast.type_params = [] then compile_func (file_of m) f) m.closures;
      List.iter (fun ((f : func), _) -> compile_func (file_of m) f) m.method_closures) p.modules;
  compile_instances ();
  List.iter (fun (_, c) -> emit_class c) (List.map (fun c -> (c, c)) (ordered_classes (List.map snd classes)));
  (* the first module's start, or with no initialisation the function its main guard calls *)
  let has_start = List.exists (function IFunc f -> f.name = "$start" | _ -> false) p.root.items in
  let entry = match p.root.main with
    | Some f when not has_start -> fn_link f
    | _ -> p.root.mod_name ^ ".$start" in
  write_image ~entry

(* A REPL chunk: what the program's last [from_line..] lines define and do. The definitions
   before them are on the device already (linked by name); the chunk's top-level statements
   become its entry, which echoes an expression statement's value. *)
let compile_chunk (p : program) ~from_line ~to_line ~chunk : string =
  img := new_img ();
  Queue.clear pending_instances;
  Hashtbl.reset requested_instances;
  register_closures p;
  let m = p.root in
  let file = "<stdin>" in
  let fresh (l : loc) = l.line >= from_line && l.line <= to_line in
  line_base := from_line - 1;
  late_bind := true;
  Fun.protect ~finally:(fun () -> line_base := 0; late_bind := false) @@ fun () ->
  let classes = List.filter_map (function IClass c when c.chost = None && fresh c.cloc -> Some c | _ -> None) m.items in
  List.iter (fun c ->
      List.iter (compile_meth file) (generic_of c).methods;
      if (generic_of c).dataclass && (generic_of c).dinit <> None then compile_dc_init file c) classes;
  List.iter (function IFunc f when fresh f.floc_ && f.name <> "$init" && f.name <> "$start" -> compile_func file f | _ -> ()) m.items;
  List.iter (fun ((f : func), _) -> if fresh f.floc_ then compile_func file f) (m.closures @ List.map (fun (f, _) -> (f, f)) m.method_closures);
  List.iter (fun c -> emit_class c) (ordered_classes classes);
  let top = List.find_map (function IFunc f when f.name = "$init" -> Some f | _ -> None) m.items in
  let body = match top with Some f -> List.filter (fun (s : stmt) -> fresh s.sloc) f.body | None -> [] in
  let fc, n = compile_body ~echo:true ~self:false ~params:[] body in
  let name = Printf.sprintf "%s.$chunk%d" m.mod_name chunk in
  emit_func ~link:name ~shown:"<module>" ~file ~defloc:{ A.no_loc with line = from_line } ~nparams:n fc;
  compile_instances ();
  write_image ~entry:name
