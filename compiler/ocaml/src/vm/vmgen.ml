(* SPDX-License-Identifier: MIT *)
(* The register VM's backend (docs/design/microcontroller.md sections 3 to 8): the checked
   program (HIR) as an image of 32-bit instructions for runtime/vm. A prototype: it covers
   ints, floats, bools, strs, None, lists, dicts (int or str keys), tuples, classes (fields,
   methods, single inheritance, virtual calls, dataclasses), exceptions (raise, try/except/
   finally), functions and module variables; anything else is an error naming what is not
   supported yet. Registers are typed by the compiler: an instruction says how it reads
   them (section 4). *)

open Hir
open Chunk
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
     "FORLT"; "FORGT"; "BOX"; "ANYIS"; "UNBOX"; "DYN"; "DYNTO"; "ORD"; "LFIND"; "SETFS"; "GETFC"; "CALLM"; "DYN2"; "QDYN"; "LGETV"; "LSETV"; "LAPPENDV"; "FIX"; "APPEND"; "SHARE"; "HALT" |]

let op_table = Hashtbl.create 128
let () = Array.iteri (fun i n -> Hashtbl.replace op_table n i) ops
(* the ones the image has, for a firmware with no others (uses) *)
let used_ops : (string, unit) Hashtbl.t = Hashtbl.create 128
let op n = match Hashtbl.find_opt op_table n with
  | Some i -> Hashtbl.replace used_ops n (); i
  | None -> failwith ("vmgen: no opcode " ^ n)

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

type const = KInt of int64 | KFloat of float | KStr of string | KBytes of string | KRaw of int64  (* KRaw: a word's bits (an Any's) *)

type tdesc = DInt | DFloat | DBool | DNone | DStr | DList of int * int | DDict of int * int | DClass of int | DOpt of int
           | DTuple of int list | DExc | DGen | DSteps of int  (* (a parameter: an iterator, and of what) *) | DFn | DFnOf of int list * int   (* (a program that loads modules) its parameters' types and its result's *) | DAny | DAnyOf of int list | DTupleOf of int
           | DView of int * int   (* a typed dict's view: the dict's type, 0 keys 1 values 2 items *)
           | DKind of int   (* isinstance's: any dict (0), set (1) or frozenset (2) *)
           | DShared of int * int   (* (Vmgen.shared_dicts) a dict that dynamic code has too, held as an Any, by its keys' and values' types *)
           | DUnion of int list   (* a parameter's: a union, by its members' types *)
           | DProtocol of int * int list   (* a parameter's: a Protocol, its name and its members (member_words) *)
           | DType   (* a type object: its descriptor's address *)
           | DBytes of int   (* an Any word that holds a bytes (1), a bytearray (2), an array of ints (3) or of floats (4) *)
           | DEnum of int * int * (int * int) list * int * int * int   (* (.., what its members are known by to dynamic code + 1: Enum_twins) *)
               (* its name, kind, members' (name, value) consts, its own __str__'s and __repr__'s funcrefs + 1 (0 none) *)

type img = {
  consts : const table;
  types : tdesc table;
  funcrefs : string table;
  classrefs : string table;
  globals : (string * int) table;
  natives : string table;
  mutable funcs : (Buffer.t * int * Image_inline.raw) list;  (* reversed: each record's head, where in it the number of its registers stands, and the function *)
  mutable nfuncs : int;
  mutable classes : (string * string * Buffer.t) list;  (* reversed: each class's link, its base's and its record *)
  mutable nclasses : int;
}

let new_img () =
  { consts = table (); types = table (); funcrefs = table (); classrefs = table (); globals = table (); natives = table ();
    funcs = []; nfuncs = 0; classes = []; nclasses = 0 }

let img = ref (new_img ())

(* whether the program lists fields (reflect.fields(), dataclasses.fields()): their records' classes are in the image *)
let reflect_records = ref false

let const_index k =
  let k = match k with KStr s -> KStr (Syntax.Own_member.written s) | k -> k in
  let key = match k with
    | KInt n -> "i" ^ Int64.to_string n
    | KFloat f -> "f" ^ Int64.to_string (Int64.bits_of_float f)
    | KStr s -> "s" ^ s
    | KBytes s -> "b" ^ s
    | KRaw n -> "r" ^ Int64.to_string n in
  intern !img.consts key (fun () -> k)

(* -- names ----------------------------------------------------------------------------- *)

let func_link (f : func) = device_module f.fmod ^ "." ^ device_name f.fmod f.name
(* A method's name in the link by which the machine finds it: a standard module's private one that CPython's class has not is found by
   no text that a program has *)
let link_name (m : meth) =
  let g = generic_of m.mcls in
  if !Syntax.Own_member.is_ours g.cmod g.cname m.mname then "<" ^ m.mname ^ ">" else m.mname
let meth_link (m : meth) = device_module m.mcls.cmod ^ "." ^ device_name m.mcls.cmod (generic_of m.mcls).cname ^ "." ^ link_name m
(* a class's; a generic class's instance (Box[int]) is a class of its own, its name with its type
   arguments *)
(* a host's exception class (its stub's): made and known by the glue's table *)
let is_host_exception (c : cls) =
  let rec up (c : cls) = (c.cbuiltin && c.cname = "BaseException") || match c.base with Some b -> up b | None -> false in
  c.chost <> None && not c.cbuiltin && up c

let class_link (c : cls) =
  if c.cbuiltin then c.cname
  else if c.chost <> None && not (Semantic.Reflect_types.is_runtime_class c) then "host:" ^ Option.get c.chost
  else match c.origin with
    | Some g when c.targs = [] -> device_module g.cmod ^ "." ^ device_name g.cmod g.cname   (* a class's Self *)
    | Some g -> device_module g.cmod ^ "." ^ device_name g.cmod g.cname ^ "[" ^ String.concat ", " (List.map link_ty c.targs) ^ "]"
    | None -> device_module c.cmod ^ "." ^ device_name c.cmod c.cname
let global_link (v : var) = match v.vglobal with Some m -> device_module m ^ "." ^ device_name m v.vname | None -> "." ^ v.vname
let dc_init_link (c : cls) = class_link c ^ ".__init__"

(* Closures may share a name (two functions may each have a helper): theirs has their place. *)
let closure_keys : (string, unit) Hashtbl.t = Hashtbl.create 16
let is_closure (f : func) = Hashtbl.mem closure_keys (func_key f)
let fn_link (f : func) = if is_closure f then Printf.sprintf "%s@%d:%d" (func_link f) f.floc_.line f.floc_.col else func_link f

(* The dynamic operations (Hir.Dyn), numbered as snakehead::dyn::Op *)
let dyn_ops = Semantic.Dynamic.ops

(* The dynamic operations of two operands that DYN2 does (none that pushes a frame on its
   operands' window: a call) *)
let dyn2_ops =
  [ "add"; "sub"; "mul"; "matmul"; "truediv"; "floordiv"; "mod"; "pow"; "lshift"; "rshift"; "and"; "or"; "xor";
    "eq"; "ne"; "lt"; "le"; "gt"; "ge"; "contains"; "notcontains"; "is"; "isnot"; "getitem"; "setattr";
    "iadd"; "isub"; "imul"; "imatmul"; "itruediv"; "ifloordiv"; "imod"; "ipow"; "ilshift"; "irshift"; "iand"; "ior"; "ixor" ]

(* The names of what a loaded module has of its own that is no part of the module: the standard modules' code
   in its image, the generated iterators. Each gets the module's name before it, so that nothing of it is taken
   for the program's ([compile_loaded]); a program's names are as they are. *)
let private_link : (string -> string) ref = ref Fun.id

(* Whether the image is a loaded module's, which is verified (runtime/vm/verify.cpp): its code then says what an
   instruction alone does not. [typed]: the type of the new list or dict in register r, in a NOP after it;
   [set]: that a variable or a field of an object holds one, as it does once the module's code has set it. *)
let verified = ref false

(* Whether the iterator of dynamic code being compiled is the one a for loop walks itself (Dyn "iter") *)
let walked_here = ref false
let emitted : (string, unit) Hashtbl.t = Hashtbl.create 64   (* the functions such an image has *)

let funcref name = let name = !private_link name in intern !img.funcrefs name (fun () -> name)

(* A generic function's or method's instance for these type arguments: its link, the instance
   compiled before the image is written (set below, where functions are compiled) *)
let request_func : (A.loc -> func -> ty list -> string) ref = ref (fun _ _ _ -> assert false)
let request_meth : (A.loc -> cls option -> meth -> ty list -> string) ref = ref (fun _ _ _ _ -> assert false)
let request_closure : (A.loc -> func -> string) ref = ref (fun _ _ -> assert false)
(* the generator an iterator built-in (iter(), reversed(), map(), zip(), enumerate(), filter())
   is: its operation, its arguments' types and what it yields; its link *)
let request_iter : (A.loc -> string -> ty list -> bool list -> ty -> string) ref = ref (fun _ _ _ _ _ -> assert false)
(* The natives that go by the type of the list object that they are given (vm.cpp, visit_list), where that is not always what the code has it as: each
   call of one says what it is first (list_words, which sets [words_told]) *)
let goes_by_type name =
  List.exists (fun p -> String.starts_with ~prefix:p name) [ "list."; "sorted"; "min_"; "max_"; "sum_"; "slice3" ]
  && not (List.mem name [ "list.words"; "list.own"; "list.boxed_t"; "list.as_floats"; "list.fill" ])
let words_told = ref false
let native name =
  if goes_by_type name then (if not !words_told then failwith ("vmgen: " ^ name ^ " is not told whether its list is one of Anys"); words_told := false);
  intern !img.natives name (fun () -> name)

(* The instructions and the natives of the image just compiled, as the header a firmware for this
   image alone is built with (vm.cpp, SNAKEHEAD_VM_USES). An array of none is no C++: "" is no name. *)
let uses () =
  let row kind names =
    Printf.sprintf "inline constexpr std::string_view used_%s[] = {%s};\n" kind
      (String.concat ", " (List.map (Printf.sprintf "%S") ("" :: names))) in
  let used = List.filter (Hashtbl.mem used_ops) (Array.to_list ops) in
  "// SPDX-License-Identifier: MIT\n// what the program's image uses (snakehead build --vm -X uses)\n#include <string_view>\n"
  ^ row "ops" used ^ row "natives" (List.sort compare (items !img.natives))

(* The host functions, methods, constructors and fields the program uses (the glue's natives,
   Host_glue), in the order first met. *)
let host_calls : Host_glue.call list ref = ref []

(* What the C++ names of the wrappers of stdlib/'s own C functions start with (Ffi.wrapper_cpp) *)
let system_wrapper = "ffi_fn_snakehead_system_"

(* the native of host call c, the glue's *)
let host_native (c : Host_glue.call) =
  match c with
  | Fn (_, { cpp; _ }) | Meth (_, { cpp; _ }) when Std_so.is_name cpp -> cpp
  | New k when Std_so.is_class k -> Std_so.member k "__init__"
  | Get (k, f) when Std_so.is_class k -> Std_so.member k f.fname
  | Set (k, f) when Std_so.is_class k -> Std_so.member k f.fname ^ "="
  | _ ->
  if not (List.exists (Host_glue.same c) !host_calls) then host_calls := !host_calls @ [ c ];
  Host_glue.native_name c

(* an item of a tuple crossing the boundary (std::pair, std::tuple): a value the glue converts
   item by item *)
let host_tuple_item = function TInt | TFloat | TBool | TStr -> true | _ -> false

(* a host class's field the glue reads and writes: of a value type *)
let host_field loc (c : cls) (f : field) =
  match f.fty with
  | TInt | TFloat | TBool | TStr | TFixed _ -> ()
  | t when Std_so.is_class c && Std_so.crosses t -> ()
  | TTuple ts when List.for_all host_tuple_item ts -> ()
  | t -> unsupported loc "a host field of type %s (%s.%s) in the VM" (ty_name t) c.cname f.fname

(* A type a host function's argument or result has, which the glue converts (vm_host.hpp): an int,
   a float, a bool, a str, a fixed-width number, a host object (or None), `X | None` of an int, a
   float, a bool or a str. *)
let rec host_type_ok ~result (t : ty) =
  match t with
  | TInt | TFloat | TBool | TStr | TFixed _ -> true
  | TNone -> result
  | TClass { chost = Some _; _ } | TOptional (TClass { chost = Some _; _ }) -> true
  | TCoro _ -> not result   (* (a coroutine the host runs: vm_host.hpp's VmCoroutine) *)
  | TUnion [ (TInt | TFloat | TBool | TStr); TNone ] -> true   (* (an Any word: vm_host.hpp's union_from_word) *)
  | TTuple ts -> List.for_all host_tuple_item ts   (* (a tuple of the VM's, made with its type: tuple_args) *)
  (* a list, a dict or a set: shared where the VM's has the host's layout, else copied in and
     written back (vm_host.hpp's crossing) *)
  | TList e -> host_item_ok e
  (* (a set's elements, and a dict's of keys other than strs and ints, are Anys: of a type an
     Any holds as the host's, no container) *)
  | TSet e -> host_any_ok e
  | TDict (k, v) when (match k with TStr | TInt | TBool -> true | TFixed f -> not (Hir.fixed_is_float f) | _ -> false) ->
    host_item_ok k && host_item_ok v
  | TDict (k, v) -> host_any_ok k && host_any_ok v
  (* a function value the host calls (not one it gives) *)
  | TFunc (ps, r) -> not result && List.for_all host_item_ok ps && (r = TNone || host_item_ok r)
  | _ -> false

and host_any_ok (t : ty) = match t with TList _ | TDict _ | TSet _ -> false | t -> host_item_ok t

(* a type inside a container or a function type that crosses *)
and host_item_ok (t : ty) =
  match t with
  | TInt | TFloat | TBool | TStr | TFixed _ -> true
  | TClass { chost = Some _; _ } -> true
  | TUnion [ (TInt | TFloat | TBool | TStr); TNone ] -> true
  | TTuple ts -> List.for_all host_tuple_item ts
  | TList _ | TDict _ | TSet _ -> host_type_ok ~result:true t
  | _ -> false

let std_check loc name (params : param list) ret =
  List.iter (fun t -> if not (Std_so.crosses t) then unsupported loc "%s of the VM's own library, with a %s" name (ty_name t)) (ret :: List.map (fun (p : param) -> p.pty) params)

let host_check_sig loc what (params : param list) ret =
  List.iter (fun (p : param) ->
      let p = Semantic.Host_spans.wire p in
      if not (host_type_ok ~result:false p.pty) then
        unsupported loc "%s taking a %s in the VM" what (ty_name p.pty)) params;
  if not (host_type_ok ~result:true ret) then
    unsupported loc "%s returning a %s in the VM" what (ty_name ret)

let host_check loc (f : func) = match f.extern with
  | Some { cpp; _ } when Std_so.is_name cpp -> std_check loc cpp f.fsig.params f.fsig.ret
  | _ -> host_check_sig loc "a host function" f.fsig.params f.fsig.ret

let is_exception_class (c : cls) =
  let rec up (c : cls) = (c.cbuiltin && c.cname = "BaseException") || match c.base with Some b -> up b | None -> false in
  up c

(* a host's class the glue makes and reads (not the runtime's own record classes, which the VM
   makes itself, nor a host's exception class) *)
let is_host_class (c : cls) =
  c.chost <> None && not (Semantic.Reflect_types.is_runtime_class c) && not (is_exception_class c)

(* the host class a script class derives from, if any (its objects are then the glue's) *)
let host_ancestor (c : cls) =
  if c.chost <> None then None
  else
    let rec up (k : cls) = match k.base with Some b when is_host_class b -> Some b | Some b -> up b | None -> None in
    up c

(* -- types ----------------------------------------------------------------------------- *)

type kind = KI | KF | KR

(* A generic function's (or method's) instance is compiled for its type arguments, as C++
   instantiates a template: while its body is, each type parameter stands for its argument
   (docs/design/microcontroller.md, 4.4). *)
let tsubst : (string * ty) list ref = ref []

(* A generic class's instance (Box[int]) is a class of its own, its methods compiled for its
   type arguments as a generic function's instance is (docs/design/microcontroller.md, 4.4): the
   instances an image names, its classes and methods compiled before it is written (set below) *)
let request_class : (cls -> unit) ref = ref (fun _ -> ())

let is_generic_cls (c : cls) = not c.cbuiltin && (generic_of c).tparams <> []

let rec has_tvar (t : ty) =
  match t with
  | TVar _ -> true
  | TClass c -> (match c.origin with Some _ -> List.exists has_tvar c.targs | None -> c.tparams <> [])
  | t -> let found = ref false in ignore (Semantic.Types.map_ty (fun u -> if has_tvar u then found := true; u) t); !found

(* how deep the types in t nest (list[list[int]]: 2), a class's type arguments too *)
let rec type_depth (t : ty) =
  match t with
  | TClass c -> List.fold_left (fun d u -> max d (1 + type_depth u)) 0 c.targs
  | t -> let d = ref 0 in ignore (Semantic.Types.map_ty (fun u -> d := max !d (1 + type_depth u); u) t); !d

(* t with the type parameters in it replaced, a generic class's instance by its instance for
   the arguments *)
let rec resolve (t : ty) =
  match t with
  | TVar n -> (match List.assoc_opt n !tsubst with Some u -> u | None -> t)
  | TClass c when is_generic_cls c -> TClass (inst c)
  | TClass _ -> t
  | t -> Semantic.Types.map_ty resolve t

(* the instance a class (or the generic class itself, in its own methods) names here: its type
   arguments resolved *)
and inst (c : cls) : cls =
  if not (is_generic_cls c) then c
  else begin
    let g = generic_of c in
    let args = match c.origin with
      | Some _ -> List.map resolve c.targs
      | None -> List.map (fun (p : A.type_param) -> resolve (TVar p.tname)) g.tparams in
    if List.exists has_tvar args then
      raise (Unsupported (c.cloc, Printf.sprintf "not supported by the VM yet: objects of the generic class %s outside its instances" g.cname));
    (* every method of an instance is compiled, called or not: one that names a larger instance
       (def wrap(self) -> Box[list[T]]) asks for them with no end *)
    if List.exists (fun t -> type_depth t > 10) args then
      raise (Unsupported (c.cloc, Printf.sprintf "the generic class %s, a method of which names an instance of a larger type" g.cname));
    let i = Semantic.Types.instantiate g args in
    !request_class i;
    i
  end

(* k with the type parameters of instance i's generic bound to its arguments *)
let in_instance (i : cls) k =
  match i.origin with
  | Some g ->
    let saved = !tsubst in
    tsubst := List.combine (List.map (fun (p : A.type_param) -> p.tname) g.tparams) i.targs;
    Fun.protect ~finally:(fun () -> tsubst := saved) k
  | None -> k ()

(* a class's base: of an instance, the base its generic names, in the instance's arguments *)
let base_of (c : cls) : cls option =
  match c.base with
  | Some b when is_generic_cls b && c.origin <> None -> Some (in_instance c (fun () -> inst b))
  | Some b when is_generic_cls b -> Some (inst b)
  | b -> b

let classref (c : cls) =
  let c = inst c in
  if is_host_exception c then ignore (host_native (Host_glue.Exc c));
  let link = if c.cbuiltin || is_host_exception c then class_link c else !private_link (class_link c) in
  intern !img.classrefs link (fun () -> link)

(* the link of method m called on an object of class recv: of a generic class's method, its
   instance's in recv's chain *)
let mlink (recv : cls) (m : meth) =
  if not (is_generic_cls m.mcls) then meth_link m
  else begin
    let g = generic_of m.mcls in
    let rec up (c : cls) = if generic_of c == g then Some c else match base_of c with Some b -> up b | None -> None in
    let owner = match up (inst recv) with Some c -> c | None -> inst m.mcls in
    class_link owner ^ "." ^ link_name m
  end

(* the link of method m called on x *)
let link_on (x : expr) (m : meth) =
  match x.ty with TClass c | TOptional (TClass c) -> mlink c m | _ -> meth_link m

(* the __init__ a dataclass dc (in class c's chain) generates, on an object of class c *)
let dc_link (c : cls) (dc : cls) =
  if not (is_generic_cls dc) then dc_init_link dc
  else begin
    let g = generic_of dc in
    let rec up (x : cls) = if generic_of x == g then Some x else match base_of x with Some b -> up b | None -> None in
    class_link (match up (inst c) with Some x -> x | None -> inst dc) ^ ".__init__"
  end

(* the class of the method being compiled (its self's), for super().__init__() *)
let cur_self : cls option ref = ref None

(* The dicts of strs or of ints that dynamic code holds too, by their types: each is a dict of dynamic code, as one of other keys, in
   the whole image, since the words of a typed one have no tags for it to read. Lifetime: one image (compile) *)
let shared_types : ty list ref = ref []
(* Whether the program loads modules: a dict then crosses to dynamic code that is not there yet, whatever its types *)
let shared_dicts = ref false
(* ... and a function's signature is in its type, by which one of a loaded module becomes a function of typed code's as it crosses *)
let signatures = ref false
(* ... and in a program with dynamic code: a function of another signature that such code gives typed code goes in through one that
   converts (emit_typed_functions) *)
let signatures_told = ref false
(* The Callable types of the image being written, last first: each one's index, its parameters and its result *)
let callables : (int * ty list * ty) list ref = ref []

let rec base_ty (t : ty) =
  match t with
  | TVar n when (match List.assoc_opt n !tsubst with Some (TVar _) | None -> false | Some _ -> true) -> base_ty (List.assoc n !tsubst)
  | TLiteral (b, _) -> base_ty b
  | TMaybe t -> base_ty (or_none t)
  | TFixed f -> if fixed_is_float f then TFloat else TInt
  | TSet _ | TFrozenSet _ -> TAny   (* a set of dynamic code (runtime/vm/dynamic.inc), its elements Anys *)
  | TDict (k, v) when not (dict_typed k v) -> TAny   (* a dict of dynamic code: its keys and values Anys *)
  | TEnum _ -> TInt
  | t -> t

(* the keys a typed dict holds as they are (a dict of strs or of ints); a dict of other keys
   (tuples, floats, objects) is dynamic code's, its keys hashed and compared as CPython's *)
and dict_key_ok (k : ty) = match base_ty k with TStr | TInt | TBool -> true | _ -> false

(* whether typed code has a dict of its own of these types. In a program that loads modules only a dict[str, Any] is one:
   every other is a dict of dynamic code, which both sides then have as the one object that it is. In another those that dynamic
   code holds too (shared_types) are *)
and dict_typed (k : ty) (v : ty) = dict_key_ok k && (if !shared_dicts then base_ty k = TStr && any_itself v else !shared_types = [] || (
    let t = resolve (TDict (k, v)) in not (List.exists (fun d -> equal_ty d t) !shared_types)))
and any_itself t = match t with TAny -> true | TVar n -> (match List.assoc_opt n !tsubst with Some (TVar _) | None -> false | Some u -> any_itself u) | _ -> false

let is_adict (t : ty) = match t with TDict (k, v) -> not (dict_typed k v) | _ -> false
let adict_kv (t : ty) = match t with TDict (k, v) -> (k, v) | _ -> (TAny, TAny)

let kind_of t = match base_ty t with TInt | TBool -> KI | TFloat -> KF | _ -> KR

(* a set[T]: a set of dynamic code, its elements boxed (any_box) on the way in *)
let is_set (t : ty) = match t with TSet _ | TFrozenSet _ -> true | _ -> false
(* (a list of typed tuples as it is, in dynamic code too: the set's or the dict's type says what the list holds) *)
let as_it_is = "vm:as_it_is"
let boxed_any (x : expr) = match base_ty x.ty with TAny -> x | _ -> Semantic.Builtin_facts.call AnyBox TAny x.loc [ x ]
let rec holds_list t = match base_ty t with TList _ -> true | TTupleOf e | TOptional e -> holds_list e | TTuple ts -> List.exists holds_list ts | _ -> false
let rec holds_dict t = match t with TDict _ -> true | TList e | TTupleOf e | TOptional e -> holds_dict e | TTuple ts | TUnion ts -> List.exists holds_dict ts | _ -> false
(* x[i] of an Any x by an int of typed code, where the program's lists may be a loaded module's (LGETV and LSETV of an Any; image version 37: the
   dynamic operation with no Any made of the int and of the item, for the lists that hints were dropped of) *)
let any_list_item (x : expr) = match x.e with
  | Call (Builtin { bk = Dyn "getitem"; _ }, [ o; { e = Call (Builtin { bk = AnyBox; _ }, [ i ], _); _ } ], ([] | [ 0; 1 ])) when o.ty = TAny && i.ty = TInt -> Some (o, i)
  | _ -> None
(* `T | None` of an int, a float, a bool or a str *)
let scalar_union = function [ (TInt | TFloat | TBool | TStr); TNone ] | [ TNone; (TInt | TFloat | TBool | TStr) ] -> true | _ -> false
let any_list_set op args =
  let at_hand (x : expr) = match x.e with Local _ | Int _ | Float _ -> true | _ -> false in
  match op, args with
  | "setitem", [ o; { e = Call (Builtin { bk = AnyBox; _ }, [ i ], _); _ }; { e = Call (Builtin { bk = AnyBox; _ }, [ v ], _); _ } ]
    when o.ty = TAny && i.ty = TInt && (v.ty = TInt || v.ty = TFloat) && at_hand i && at_hand v -> Some (o, i, v)
  | _ -> None
let any_box (x : expr) = match base_ty x.ty with
  (* (a tuple's lists by reference: they stay the lists that they are) *)
  | TTuple _ | TTupleOf _ when holds_list x.ty && (!shared_dicts || not (holds_dict x.ty)) -> Semantic.Builtin_facts.call (Dyn "reflist") TAny x.loc [ x ]
  | TAny when not (!shared_dicts && is_adict x.ty) -> x
  | TList (TTuple _ | TTupleOf _) when not !shared_dicts -> Semantic.Builtin_facts.call (Dyn as_it_is) TAny x.loc [ x ]
  (* (dynamic code that finds it in a dict has the list itself, and changes it by the types of its items) *)
  | _ when !shared_dicts && is_adict x.ty || (!shared_dicts || Hashtbl.length Semantic.Types.dynamic_mods > 0) && (match base_ty x.ty with TList _ -> true | _ -> false) -> Semantic.Builtin_facts.call (Dyn "reflist") TAny x.loc [ x ]
  | _ -> Semantic.Builtin_facts.call AnyBox TAny x.loc [ x ]

(* The key of an operation on a dict of dynamic code where that is a tuple of typed code, of 8 items at most, and the native
   that looks it up as it is (vm/dynamic.inc, TupleKey) *)
let tuple_key op (args : expr list) =
  let of_ (d : expr) (k : expr) name =
    match k.e with
    | Call (Builtin { bk = AnyBox; _ }, [ x ], _) when is_adict d.ty ->
      (match base_ty x.ty with TTuple ts when ts <> [] && List.length ts <= 8 -> Some (x, name) | _ -> None)
    | _ -> None in
  match op, args with
  | ("contains" | "notcontains"), [ k; d ] -> of_ d k "dict.tuple_in"
  | "getitem", [ d; k ] -> of_ d k "dict.tuple_item"
  | "callmethod:get", (d :: k :: ([] | [ _ ])) -> of_ d k "dict.tuple_get"
  | "setitem", [ d; k; _ ] -> of_ d k "dict.tuple_set"
  | "delitem", [ d; k ] -> of_ d k "dict.tuple_del"
  | _ -> None

(* reflect.Kind's position of a field's type (Semantic.Reflect_types.kind_names, as
   Reflect_tables.field_type gives it), and whether it may be None *)
let rec reflect_kind (t : ty) : int * bool * bool =
  (* (the third: opaque, a field reflection reads by name from step 2 on) *)
  let k n = (Semantic.Reflect_types.kind_index n, false, false) in
  let opaque n = (Semantic.Reflect_types.kind_index n, false, true) in
  match t with
  | TNone -> k "NONE"
  | TBool -> k "BOOL"
  | TInt -> k "INT"
  | TFloat -> k "FLOAT"
  | TStr -> k "STR"
  | TFixed _ -> k "FIXED"
  | TEnum _ -> k "ENUM"
  | TLiteral (b, _) -> reflect_kind b
  | TMaybe t -> reflect_kind (or_none t)
  | TClass c when c.value -> opaque "VALUE"
  | TClass c when is_typeddict c -> opaque "DICT"
  | TClass c when is_protocol c || c.chost <> None || is_instance_cls c || c.cbuiltin || Semantic.Reflect_types.is_runtime_class c -> opaque "CLASS"
  | TClass _ -> k "CLASS"
  | TOptional e -> let n, _, o = reflect_kind e in (n, true, o)
  | TList TAny -> k "LIST"
  | TList _ -> opaque "LIST"
  | TDict (TStr, TAny) -> k "DICT"
  | TDict _ -> opaque "DICT"
  | TSet _ | TFrozenSet _ -> opaque "SET"
  | TTuple _ | TTupleOf _ -> opaque "TUPLE"
  | TFunc _ -> opaque "FUNCTION"
  | TType _ -> opaque "TYPE"
  | TAny -> k "ANY"
  | TUnion [ a; TNone ] | TUnion [ TNone; a ] -> let n, _, _ = reflect_kind a in (n, true, true)
  | _ -> opaque "ANY"

(* How a list keeps elements of type t (runtime/vm/opcodes.def): 0 W (an 8-byte word), 1 I (int),
   2 F (float), 3 B (bool, a byte), 4 R (a reference, pointer-wide). *)
let list_kind t =
  match base_ty t with
  | TInt -> 1
  | TFloat -> 2
  | TBool -> 3
  | TStr | TList _ | TTupleOf _ | TDict _ | TTuple _ | TClass _ | TDictView _ | TIter _ | TGen _ | TFunc _ -> 4
  | TOptional e when kind_of e = KR -> 4
  | _ -> 0

let dict_kind loc which t =
  match base_ty t with
  | TDict (k, v) -> list_kind (match which with `Key -> k | `Value -> v)
  | t -> unsupported loc "the keys or values of a %s in the VM" (ty_name t)

(* How a list keeps elements of a fixed-width type narrower than an int or a float: at its
   width (vm.cpp's ListKind, 5 i8 ... 11 f32), or None *)
let rec narrow_kind (t : ty) =
  match t with
  | TLiteral (b, _) -> narrow_kind b
  | TVar n when (match List.assoc_opt n !tsubst with Some (TVar _) | None -> false | Some _ -> true) -> narrow_kind (List.assoc n !tsubst)
  | TFixed k -> (match k with I8 -> Some 5 | U8 -> Some 6 | I16 -> Some 7 | U16 -> Some 8 | I32 -> Some 9 | U32 -> Some 10 | F32 -> Some 11 | _ -> None)
  | _ -> None

(* the kind a new list of elements of type t is made with (NEWLIST) *)
let storage_kind t = match narrow_kind t with Some k -> k | None -> list_kind t

(* get, set and append for a list of elements of type t (of a narrow one: its kind is the word that follows, list_abc) *)
let list_op name t = if narrow_kind t <> None then name ^ "V" else name ^ [| ""; "I"; "F"; "B"; "R" |].(list_kind t)
let elt_of loc t =
  match base_ty t with
  | TList e | TTupleOf e -> e
  | TDictView (VKeys, k, _) -> k
  | TDictView (VValues, _, v) -> v
  | TDictView (VItems, k, v) -> TTuple [ k; v ]
  | t -> unsupported loc "elements of a %s in the VM" (ty_name t)

(* a type's name as CPython names it *)
let rec py_name (t : ty) =
  match base_ty t with
  | TInt -> "int" | TFloat -> "float" | TBool -> "bool" | TStr -> "str" | TNone -> "NoneType"
  | TList _ -> "list" | TDict _ -> "dict" | TTuple _ | TTupleOf _ -> "tuple" | TFunc _ -> "function"
  | TClass c -> c.cname
  | TOptional t -> py_name t ^ " | NoneType"
  | t -> ty_name t

(* A union (int | None, int | str) is held as an Any (docs/design/microcontroller.md, 4.4): one
   word, each member boxed as dynamic code boxes it, so that None, an int and a float stay
   apart without a tag of their own. Members an Any cannot tell apart from another (an enum's
   int, a fixed-width int, a type variable) or holds converted (a tuple) are not yet. *)
let rec union_member_ok (t : ty) =
  match t with
  | TVar n when (match List.assoc_opt n !tsubst with Some (TVar _) | None -> false | Some _ -> true) ->
    union_member_ok (List.assoc n !tsubst)   (* a generic instance's type argument *)
  | TLiteral (b, _) -> union_member_ok b   (* (a NewType's, as its base) *)
  | TUnion ts -> List.for_all union_member_ok ts   (* (a type argument that is a union: one flat Any) *)
  | TOptional e -> kind_of e = KR && union_member_ok e   (* (a reference or None: an Any as it is) *)
  | TInt | TFloat | TBool | TNone | TStr | TBytes | TByteArray | TList _ | TDict _ | TAny | TFunc _ -> true
  | TSet _ | TFrozenSet _ -> true   (* (a set of Anys, an Any as it is) *)
  | TClass c -> c.chost = None
  | TMaybe t -> union_member_ok (or_none t)
  | TEnum e -> (match e.ekind with EPlain | EIntEnum | EStrEnum -> true | EFlag | EIntFlag -> false)   (* (its member boxed) *)
  | TTuple ts -> List.for_all union_member_ok ts   (* (a tuple of Anys, a typed copy read out) *)
  | TTupleOf e -> union_member_ok e
  | _ -> false

(* a type as type() and a type object see it: base_ty's but an enum, a set and a dict as they are *)
let type_ty (t : ty) =
  match base_ty t with
  | TInt | TAny -> (match t with TEnum _ | TSet _ | TFrozenSet _ | TDict _ -> t | TLiteral (b, _) -> (match b with TEnum _ -> b | _ -> base_ty b) | _ -> base_ty t)
  | b -> b

(* Whether a union holds its member [t] as another word than a [t]'s own: a scalar's Any, a tuple of
   Anys *)
let union_boxes (t : ty) = kind_of t <> KR || (match base_ty t with TTuple _ | TTupleOf _ -> true | _ -> false)

let union_ok (t : ty) = match Hir.base_ty (match t with TVar _ -> resolve t | t -> t) with TUnion ts -> List.for_all union_member_ok ts | _ -> false

(* an enum the VM shows by its members (Enum, IntEnum, StrEnum: not a Flag, an int) *)
let rec enum_of (t : ty) =
  match t with
  | TEnum e when (match e.ekind with EPlain | EIntEnum | EStrEnum -> true | EFlag | EIntFlag -> false) -> Some e
  | TVar n -> (match List.assoc_opt n !tsubst with Some u when not (equal_ty u t) -> enum_of u | _ -> None)
  | TLiteral (b, _) -> enum_of b
  | _ -> None

(* a Flag (an int in registers, its bits): shown by its members' names *)
let rec flag_of (t : ty) =
  match t with
  | TEnum e when Hir.is_flag e -> Some e
  | TVar n -> (match List.assoc_opt n !tsubst with Some u when not (equal_ty u t) -> flag_of u | _ -> None)
  | TLiteral (b, _) -> flag_of b
  | _ -> None

(* an enum's own __str__ or __repr__ (a function taking the member): its funcref + 1, 0 for none *)
let enum_dunder (f : func option) = match f with Some f -> funcref (func_link f) + 1 | None -> 0

(* the modules the image is compiled from: a global of any other (sys.argv) is not in the VM *)
let own_modules : (string, unit) Hashtbl.t = Hashtbl.create 4

(* What dynamic code's members of a typed module's Enum are known by in the runtime, as a constant's
   index + 1; 0: it has no twin (Semantic.Enum_twins) *)
let enum_twin (e : enum_) =
  if Hashtbl.mem own_modules (Semantic.Enum_twins.twin_cname e.emod) then const_index (KStr (device_module e.emod ^ "." ^ e.ename)) + 1 else 0

(* whether a value of type t holds words that only their type explains, where nothing says it: held
   as an Any (a union's member, a dict of dynamic code's value), a list or a dict keeps its elements
   as typed code has them, so an enum's member is an int there, a tuple's fields and a typed dict's
   values are words. Such an Any names its members' types (DAnyOf), for == and its text. An
   object's fields have their class's types. *)
let rec typed_inside (t : ty) =
  match t with
  | TVar n when List.mem_assoc n !tsubst && not (equal_ty (resolve t) t) -> typed_inside (resolve t)
  | TDict (_, v) when is_adict t -> typed_inside v
  | TDict _ -> true
  | TList e -> typed_word e || typed_inside e
  | TTupleOf e | TOptional e -> typed_inside e
  | TTuple ts | TUnion ts -> List.exists typed_inside ts
  | _ -> false

(* whether an element of type t is such a word itself *)
and typed_word (t : ty) =
  enum_of t <> None || flag_of t <> None
  || (match base_ty t with TTuple _ | TTupleOf _ | TType _ | TExcType -> true | TOptional e -> typed_word e | _ -> false)

(* A dict in a value of type t whose words have no tags, which dynamic code cannot read here yet: a TypeError when it runs (docs/design/typed-tables.md); one of
   keys that are no strs and no ints is a dict of dynamic code already, as every set is *)
let rec untagged_dict (t : ty) =
  match t with
  | TDict (TStr, TAny) -> false
  | TDict (_, v) when is_adict t -> typed_inside v || typed_word v
  | TDict _ -> true
  | TList e | TTupleOf e | TOptional e | TSet e | TFrozenSet e -> untagged_dict e
  | TTuple ts | TUnion ts -> List.exists untagged_dict ts
  | _ -> false

(* DYNTO's C, and a parameter's: what becomes of the list a typed one is made of (image version 31) *)
let lent_number = function LKeep -> 0 | LRead -> 1 | LHold -> 2 | LBack -> 3 | LRefuse -> 4 | LBytes -> 5 | LLoop -> 6

let param_type_ref : (A.loc -> ty -> int) ref = ref (fun _ _ -> 0)

let rec type_index loc (t : ty) : int =
  let raw = t in
  let callable = ref None in
  let t = base_ty t in
  let d = match t with
    | _ when !shared_dicts && is_adict raw ->
      let k, v = adict_kv raw in
      if any_itself k && any_itself v then DAny
      else (match type_index loc k, read_type loc v with
          | k, v -> DShared (k, v)
          | exception Unsupported _ -> DAny)
    | _ when is_adict raw && typed_inside raw -> any_of loc [ raw ]
    | _ when flag_of raw <> None ->
      let e = Option.get (flag_of raw) in
      DEnum (const_index (KStr e.ename), 32 lor (if e.ekind = EIntFlag then 64 else 0),
             List.map (fun (n, v) -> (const_index (KStr n), const_index (match v with EInt i -> KInt i | EStr s -> KStr s))) e.members,
             enum_dunder e.estr, enum_dunder e.erepr, 0)
    | _ when enum_of raw <> None ->
      let e = Option.get (enum_of raw) in
      let strs = List.exists (fun (_, v) -> match v with EStr _ -> true | EInt _ -> false) e.members in
      if strs && List.exists (fun (_, v) -> match v with EInt _ -> true | EStr _ -> false) e.members then
        unsupported loc "an enum of int and str values in the VM";
      let kind = (match e.ekind with EIntEnum -> 1 | EStrEnum -> 2 | _ -> 0) lor (if strs then 16 else 0) in
      DEnum (const_index (KStr e.ename), kind,
             List.map (fun (n, v) -> (const_index (KStr n), const_index (match v with EInt i -> KInt i | EStr s -> KStr s))) e.members,
             enum_dunder e.estr, enum_dunder e.erepr, enum_twin e)
    | TInt -> DInt
    | TFloat -> DFloat
    | TBool -> DBool
    | TNone -> DNone
    | TStr -> DStr
    | TList e -> DList (type_index loc e, Option.value (narrow_kind e) ~default:0)
    | TTupleOf e -> DTupleOf (type_index loc e)
    | TDict (k, v) -> DDict (type_index loc k, type_index loc v)
    | TTuple ts -> DTuple (List.map (type_index loc) ts)
    | TOptional e -> DOpt (type_index loc e)
    | TClass c when c.cbuiltin -> DExc
    | TClass c when is_host_class c -> DAny   (* (a host's object, which an Any word holds as it is) *)
    | TClass c -> DClass (classref c)
    | TType _ | TExcType -> DType
    | TDictView (m, k, v) when not (is_adict (TDict (k, v))) -> DView (type_index loc (TDict (k, v)), match m with VKeys -> 0 | VValues -> 1 | VItems -> 2)
    | TDictView _ -> DAny   (* (of a dict of dynamic code: the view that it has there) *)
    | TIter _ | TGen _ | TCoro _ -> DGen
    | TFunc (ps, r) when !signatures || !signatures_told ->
      (match List.map (read_type loc) ps, read_type loc r with
       | is, i ->
         callable := Some (List.map resolve ps, resolve r);
         DFnOf (is, i)
       | exception Unsupported _ -> DFn)
    | TFunc _ -> DFn
    | TAny -> DAny
    | TJob _ | TExecutor -> DAny
    | TTraceback -> DAny   (* (the shared runtime's entry, an object an Any word holds as it is) *)
    | TBytes -> DBytes 1 | TByteArray -> DBytes 2   (* (its object, which an Any word holds as it is: vm.cpp's any_text...) *)
    | TArray t -> DBytes (if t = TInt then 3 else 4)
    | TUnion ts when union_ok t -> any_of loc ts
    | t -> unsupported loc "values of type %s in the VM" (ty_name t) in
  let key = match d with
    | DType -> "y" | DInt -> "i" | DFloat -> "f" | DBool -> "b" | DNone -> "n" | DStr -> "s" | DExc -> "e" | DGen -> "g" | DSteps y -> Printf.sprintf "g%d" y | DFn -> "F" | DFnOf (ps, r) -> Printf.sprintf "F%d(%s)" r (String.concat "," (List.map string_of_int ps)) | DAny -> "a"
    | DKind k -> Printf.sprintf "k%d" k
    | DUnion ts -> "U" ^ String.concat "," (List.map string_of_int ts)
    | DProtocol (n, ms) -> Printf.sprintf "P%d:%s" n (String.concat "," (List.map string_of_int ms))
    | DBytes k -> Printf.sprintf "B%d" k
    | DAnyOf ts -> "A" ^ String.concat "," (List.map string_of_int ts)
    | DList (e, 0) -> Printf.sprintf "l%d" e
    | DList (e, k) -> Printf.sprintf "l%d/%d" e k
    | DTupleOf e -> Printf.sprintf "T%d" e
    | DEnum (n, k, ms, sf, rf, tw) -> Printf.sprintf "E%d,%d,%d,%d,%d:%s" n k sf rf tw (String.concat "," (List.map (fun (a, b) -> Printf.sprintf "%d/%d" a b) ms))
    | DDict (k, v) -> Printf.sprintf "d%d,%d" k v
    | DShared (k, v) -> Printf.sprintf "D%d,%d" k v
    | DView (t, m) -> Printf.sprintf "v%d,%d" t m
    | DClass c -> Printf.sprintf "c%d" c
    | DOpt e -> Printf.sprintf "o%d" e
    | DTuple ts -> "t" ^ String.concat "," (List.map string_of_int ts) in
  let made = !img.types.n in
  let i = intern !img.types key (fun () -> d) in
  (match !callable with Some (ps, r) when i = made -> callables := (i, ps, r) :: !callables | _ -> ());
  i

(* an Any that holds one of [ts]: the types of its lists, dicts and tuples (held as ones of Anys)
   where one has something typed inside or is a typed list, which dynamic code holds by its type; else any Any *)
(* ... of what typed code reads out of an Any: a value of a Protocol by its members, as a parameter's *)
and read_type loc (t : ty) =
  let rec has t = match base_ty t with TClass c -> is_protocol c | TIter _ | TGen _ -> !signatures | TOptional e -> has e | TList e | TTupleOf e -> inside e | TTuple ts -> List.exists inside ts | _ -> false
  (* (an item of a union's type: the list may take no other value) *)
  and inside t = has t || (match base_ty t with TUnion _ -> union_ok t | _ -> false) in
  let rec go t =
    if not (inside t) then type_index loc t
    else match base_ty t with
      | TOptional e -> let i = go e in intern !img.types (Printf.sprintf "o%d" i) (fun () -> DOpt i)
      | TList e -> let i = go e in intern !img.types (Printf.sprintf "l%d" i) (fun () -> DList (i, 0))
      | TTupleOf e -> let i = go e in intern !img.types (Printf.sprintf "T%d" i) (fun () -> DTupleOf i)
      | TTuple ts -> let is = List.map go ts in intern !img.types ("t" ^ String.concat "," (List.map string_of_int is)) (fun () -> DTuple is)
      | t -> !param_type_ref loc t in
  if has t then go t else type_index loc t

and any_of loc (ts : ty list) =
  let rec flat t = match t with
    | TUnion us -> List.concat_map flat us
    | TOptional u -> flat u
    | TVar n when List.mem_assoc n !tsubst && not (equal_ty (resolve t) t) -> flat (resolve t)
    | t -> [ t ] in
  let ts = List.concat_map flat ts in
  if not (List.exists (fun t -> typed_inside t || (match t with TList e -> base_ty e <> TAny | _ -> false)) ts) then DAny
  else begin
    let item t = let d = any_of loc [ t ] in intern_any d in
    DAnyOf (List.filter_map (fun t ->
        match t with
        | TTuple us -> let us = List.map item us in Some (intern !img.types ("t" ^ String.concat "," (List.map string_of_int us)) (fun () -> DTuple us))
        | TTupleOf u -> let u = item u in Some (intern !img.types (Printf.sprintf "T%d" u) (fun () -> DTupleOf u))
        | TDict (k, v) when is_adict t -> let k = item k in let v = item v in Some (intern !img.types (Printf.sprintf "d%d,%d" k v) (fun () -> DDict (k, v)))
        | TList _ | TDict _ -> Some (type_index loc t)
        | _ -> None) ts)
  end

and intern_any d =
  let key = match d with DAnyOf ts -> "A" ^ String.concat "," (List.map string_of_int ts) | _ -> "a" in
  intern !img.types key (fun () -> d)

(* the type that ANYIS tests for a union's member m: a dict and a set held as Anys, whose own type
   is any Any's, by their kind *)
let member_kind loc (m : ty) =
  let m = match m with TVar n -> Option.value (List.assoc_opt n !tsubst) ~default:m | _ -> m in
  let kind k = intern !img.types (Printf.sprintf "k%d" k) (fun () -> DKind k) in
  match m with
  | TDict _ when is_adict m -> kind 0
  | TSet _ -> kind 1
  | TFrozenSet _ -> kind 2
  | _ -> type_index loc m

(* The type that is_type(x, T) asks for (ANYIS's third form). Typed code's dicts of dynamic code and its sets are Anys, whose types say nothing
   of what is in them: here they are a tuple of their kind and the types in them, which no other tuple looks like. *)
let rec test_type loc (t : ty) =
  let it f = let d, key = f () in intern !img.types key (fun () -> d) in
  let tuple is = it (fun () -> (DTuple is, "t" ^ String.concat "," (List.map string_of_int is))) in
  let kind k = it (fun () -> (DKind k, Printf.sprintf "k%d" k)) in
  let rec told t = match t with   (* (whether the type in the table says it all) *)
    | TList e | TTupleOf e | TOptional e | TMaybe e -> told e
    | TTuple ts -> List.for_all told ts
    | TDict _ | TSet _ | TFrozenSet _ | TUnion _ -> false
    | _ -> true in
  let t = match t with TVar n -> Option.value (List.assoc_opt n !tsubst) ~default:t | _ -> t in
  if told t then type_index loc t
  else match t with
    | TDict (k, v) -> let d = kind 0 in let k = test_type loc k in let v = test_type loc v in tuple [ d; k; v ]
    | TSet e -> let s = kind 1 in let e = test_type loc e in tuple [ s; e ]
    | TFrozenSet e -> let s = kind 2 in let e = test_type loc e in tuple [ s; e ]
    | TList e -> let i = test_type loc e in it (fun () -> (DList (i, 0), Printf.sprintf "l%d" i))
    | TTupleOf e -> let i = test_type loc e in it (fun () -> (DTupleOf i, Printf.sprintf "T%d" i))
    | TTuple ts -> tuple (List.map (test_type loc) ts)
    | TOptional e | TMaybe e -> let e = test_type loc e in let is = [ e; type_index loc TNone ] in it (fun () -> (DUnion is, "U" ^ String.concat "," (List.map string_of_int is)))
    | TUnion ts -> let is = List.map (test_type loc) ts in it (fun () -> (DUnion is, "U" ^ String.concat "," (List.map string_of_int is)))
    | t -> type_index loc t

(* The type of a function's parameter, which a call from dynamic code checks its argument against
   (dynamic.inc's dyn_to): of a union every member, where a register holds any Any, and of a
   Protocol its members, which no class of the image's tells *)
let rec param_type loc (t : ty) =
  let steps y = base_ty y <> TAny && Hashtbl.length Semantic.Types.dynamic_mods > 0 in
  let special t = match base_ty t with TUnion _ -> true | TClass c -> is_protocol c | TIter y | TGen (y, _, _) -> steps y | _ -> false in
  let rec deep t = special t || match base_ty t with TList e | TTupleOf e | TOptional e -> deep e | TTuple ts -> List.exists deep ts | _ -> false in
  let rec flat t = match t with
    | TUnion us -> List.concat_map flat us
    | TOptional u -> flat u @ [ TNone ]
    | TVar n when List.mem_assoc n !tsubst && not (equal_ty (resolve t) t) -> flat (resolve t)
    | t -> [ t ] in
  (* (a host's object, or any value: nothing to check) *)
  let shared t = !shared_dicts && is_adict t in
  let opaque t = match base_ty t with
    | TAny when shared t -> false
    | TAny | TJob _ | TExecutor | TTraceback | TArray _ -> true
    | TClass c -> is_host_class c
    | _ -> false in
  match base_ty t with
  | TUnion _ when union_ok t ->
    let ts = flat (base_ty t) in
    if List.exists opaque ts then type_index loc t
    else begin
      (* (a dict of a program that loads modules has its type there, by which one of a module compiled to C++ comes over: dynamic.inc, shared_dict_to) *)
      let member m = match base_ty m with TClass c when is_protocol c -> param_type loc m | _ when shared m -> type_index loc m | _ -> member_kind loc m in
      let ms = List.map member ts in
      intern !img.types ("U" ^ String.concat "," (List.map string_of_int ms)) (fun () -> DUnion ms)
    end
  | TClass c when is_protocol c ->
    let c = inst c in
    let word t = try 1 + type_index loc t with Unsupported _ -> 0 in
    let n = const_index (KStr c.cname) in
    (* a field: its name, 0, its type; a method: its name, how many parameters and 1, its result's
       type, theirs (each as emit_func writes it, so equal words are equal types) *)
    let fields = List.concat_map (fun (f : field) ->
        let name = const_index (KStr f.fname) in
        [ name; 0; word f.fty ]) c.fields in
    let methods = List.concat_map (fun (m : meth) ->
        let name = const_index (KStr m.mname) in
        let ret = word m.msig.ret in
        let ps = List.map (fun (p : param) -> try 1 + param_type loc p.pty with Unsupported _ -> 0) m.msig.params in
        (* (a property, which a field gives too: 2^31) *)
        name :: (if is_property m then 1 lsl 31 else List.length ps + 1) :: ret :: ps) c.methods in
    let ms = fields @ methods in
    intern !img.types (Printf.sprintf "P%d:%s" n (String.concat "," (List.map string_of_int ms))) (fun () -> DProtocol (n, ms))
  | TOptional e when deep e -> let i = param_type loc e in intern !img.types (Printf.sprintf "o%d" i) (fun () -> DOpt i)
  (* (a generator says what it yields, which has to be what typed code takes its values for) *)
  | TIter y | TGen (y, _, _) when steps y -> let i = type_index loc y in intern !img.types (Printf.sprintf "g%d" i) (fun () -> DSteps i)
  (* (in a list or a tuple as well: the list is one of both, and dynamic code may put into it only what the hint says) *)
  | TTupleOf e when deep e -> let i = param_type loc e in intern !img.types (Printf.sprintf "T%d" i) (fun () -> DTupleOf i)
  | TList e when deep e -> let i = param_type loc e in intern !img.types (Printf.sprintf "l%d" i) (fun () -> DList (i, 0))
  | TTuple ts when List.exists deep ts -> let is = List.map (param_type loc) ts in intern !img.types ("t" ^ String.concat "," (List.map string_of_int is)) (fun () -> DTuple is)
  | _ -> type_index loc t
let () = param_type_ref := param_type

(* The type by which the VM takes a dict of dynamic code that is given to a function that changes or keeps what it is given: the lists in it, which the function's
   hint gives a type, are typed code's too from then on (dynamic.inc, lists_in), as in a program compiled to C++. A dict of typed code's own is none: its lists are
   what typed code has. In a program that loads modules every such dict has its type already *)
let taking_type loc lent (t : ty) =
  let rec lists t = match resolve t with
    | TList e -> base_ty e <> TAny || lists e
    | TTuple ts | TUnion ts -> List.exists lists ts
    | TTupleOf t | TOptional t | TDict (_, t) -> lists t
    | _ -> false in
  (* (any value: nothing to check) *)
  let opaque t = match base_ty t with
    | TAny -> not (is_adict (resolve t) && lists t)
    | TJob _ | TExecutor | TTraceback | TArray _ | TUnion _ | TOptional _ -> true
    | TClass c -> is_host_class c || is_protocol c
    | _ -> false in
  let rec go t = match resolve t with
    | TOptional t when lists t -> let i = go t in intern !img.types (Printf.sprintf "o%d" i) (fun () -> DOpt i)
    | TUnion ts when List.exists (fun t -> is_adict (resolve t) && lists t) ts && not (List.exists opaque ts) ->
      let ms = List.map (fun t -> if is_adict (resolve t) && lists t then go t else member_kind loc t) ts in
      intern !img.types ("U" ^ String.concat "," (List.map string_of_int ms)) (fun () -> DUnion ms)
    | TDict (k, v) as t when is_adict t && lists v ->
      let k = type_index loc k in
      let v = go v in
      intern !img.types (Printf.sprintf "D%d,%d" k v) (fun () -> DShared (k, v))
    | t -> read_type loc t in
  let held = match resolve t with
    | TUnion ts -> List.exists (fun t -> is_adict (resolve t) && lists t) ts && not (List.exists opaque ts)
    | TOptional t | t -> is_adict t && lists t in
  if (match lent with LRefuse | LKeep | LBack -> false | _ -> true) || !shared_dicts || not held then None
  else match go t with i -> Some i | exception Unsupported _ -> None

(* whether a tuple holds a typed list, which dynamic code changes where it is, and no typed dict, which it does not read *)
let shares_lists (t : ty) =
  let rec has f t = f t || match t with TTuple ts -> List.exists (has f) ts | TTupleOf t | TOptional t | TList t -> has f t | _ -> false in
  has (function TList TAny -> false | TList _ -> true | _ -> false) t && not (has (function TDict _ -> true | _ -> false) t)

(* a list whose items typed code does not keep as Anys do, and the list does not say so: tuples and enums' members *)
let rec typed_items (t : ty) = match base_ty t with
  | TList e -> enum_of e <> None || (match base_ty e with TTuple _ | TTupleOf _ -> true | _ -> typed_items e)
  | _ -> false

(* a tuple with a list in it, in a tuple of its own too *)
let rec lists_in_tuple (t : ty) =
  let lists u = match base_ty u with TList _ -> true | TTuple _ | TTupleOf _ -> lists_in_tuple u | _ -> false in
  match base_ty t with TTuple ts -> List.exists lists ts | TTupleOf e -> lists e | _ -> false

(* a tuple's type, for the collector (NEWTUP, DITEMS): none (all ones, its fields traced
   conservatively) for one the table cannot hold *)
let tuple_type loc t = try type_index loc t with Unsupported _ -> 0xffffffff

(* the type of a dict's items: DITEMS gives it to the tuples it makes *)
let items_type loc t =
  match base_ty t with
  | TDict (k, v) -> tuple_type loc (TTuple [ k; v ])
  | t -> unsupported loc "the items of a %s in the VM" (ty_name t)


let global_index loc (v : var) =
  (match v.vglobal with
   | Some m when Hashtbl.length own_modules > 0 && not (Hashtbl.mem own_modules m) ->
     unsupported loc "%s of the module %s in the VM" v.vname m
   | _ -> ());
  let ty = type_index loc v.vty in
  let link = !private_link (global_link v) in
  intern !img.globals link (fun () -> (link, ty))

(* -- classes --------------------------------------------------------------------------- *)

(* A script class's fields, its bases' first (the object's layout); a host base's are the host's
   object's, which the glue reads and writes (host_field_owner), not the VM's words. *)
let rec all_fields (c : cls) : field list =
  let c = generic_of c in
  (match c.base with Some b when not b.cbuiltin && b.chost = None -> all_fields b | _ -> []) @ c.fields

(* the host class whose field f is, read through an object of class c: c itself, or the host
   class a script class derives from *)
let host_field_owner (c : cls) (f : field) =
  let rec has (h : cls) = List.exists (fun (g : field) -> g.fname = f.fname) h.fields
                          || (match h.base with Some b when b.chost <> None -> has b | _ -> false) in
  if is_host_class c then Some c
  else match host_ancestor c with
    | Some h when has h -> Some h
    | _ -> None

let field_index loc (c : cls) name =
  let rec find i = function
    | [] -> unsupported loc "the field %s of %s" name c.cname
    | (f : field) :: _ when f.fname = name -> i
    | _ :: rest -> find (i + 1) rest in
  find 0 (all_fields c)

(* Its methods' names, its bases' slots first: the vtable (none of a host base: its methods are
   called through their natives, and the C++ virtual reaches a script override). *)
let rec vtable_names (c : cls) : string list =
  let c = generic_of c in
  let up = match c.base with Some b when not b.cbuiltin && b.chost = None -> vtable_names b | _ -> [] in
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
  | Exit of int * ty * meth * A.loc
      (** a with's __exit__(None, None, None) on its manager (in that register) *)
  | Handled of int
      (** an except clause's body (or a finally run with an exception): the exception handled
          before it (in that register) is the one being handled again (exc.leave) *)
  | Nothing  (** a try body with except clauses: only left *)

(* A statement around whose code handlers cover: its cleanup, and the ranges of that code which
   are outside it all the same. A jump leaving it copies its cleanup, and those of the statements
   around it, to where the jump is: what they raise is not this statement's to handle. *)
type region = { cleanup : cleanup; holes : (int * int) list ref }

type fc = {
  mutable code : int array;
  mutable pc : int;
  vars : (int, int) Hashtbl.t;
  mutable top : int;
  mutable maxreg : int;
  mutable nparams : int;   (* its parameters and captures, the first registers *)
  mutable rebound : int list;  (* the variables that several of its statements assign (where the image is verified) *)
  mutable fresh : int;  (* a register that holds nothing yet: the next [into] may use it (chain_operand); -1: none *)
  mutable lines : (int * int) list;  (* reversed *)
  mutable line : int;
  mutable place : A.loc;   (* the expression, or the statement, whose code is being made *)
  mutable places : (int * A.loc) list;   (* reversed: by pc, where a table of places is asked for (Places) *)
  mutable handlers : handler list;  (* in order *)
  mutable loops : loop list;
  mutable finallies : region list;  (* the regions of the statements around, innermost first *)
  echo : bool;  (* the REPL's chunk: echo an expression statement's value *)
  mutable quiet : (region list * (expr -> Hir.handler option) * (Hir.handler * int) list ref) option;
      (** a try's body: the regions around it, the clause that takes a `raise` unseen (Semantic.Quiet), the jumps there *)
  mutable self_reg : int;  (* where self is: 0 in a method, after the captures in a closure *)
  mutable yields : ty;  (** a generator function's: what it yields (TNone otherwise) *)
  mutable rtypes : (int * ty) list;
      (** the registers that only ever hold one variable's values (given before the code), with
          its type: the collector traces them by it (docs/design/moving_gc.md, 4.5) *)
  mutable taken : (int * cls option) list;
      (** by a variable's number: the class below its declared one whose fields it is asked for (taken_for); None: of several *)
}

let new_fc ~echo = { code = Array.make 64 0; pc = 0; vars = Hashtbl.create 16; top = 0; maxreg = 0; nparams = 0; rebound = []; fresh = -1; lines = []; line = 0; place = A.no_loc; places = [];
                     handlers = []; loops = []; finallies = []; quiet = None; echo; self_reg = 0; yields = TNone; rtypes = []; taken = [] }

let word fc w =
  if fc.pc >= Array.length fc.code then begin
    let c = Array.make (2 * Array.length fc.code) 0 in
    Array.blit fc.code 0 c 0 fc.pc;
    fc.code <- c
  end;
  fc.code.(fc.pc) <- w land 0xffffffff;
  fc.pc <- fc.pc + 1

let enter_region fc cleanup =
  let holes = ref [] in
  fc.finallies <- { cleanup; holes } :: fc.finallies;
  holes

let leave_region fc = fc.finallies <- List.tl fc.finallies

(* The handler of a region's code from [start] to [stop], its holes left out. *)
let add_handler fc ~start ~stop holes ~cls ~target ~reg =
  let rec ranges from = function
    | (a, b) :: rest -> (from, a) :: ranges b rest
    | [] -> [ (from, stop) ] in
  List.iter (fun (a, b) ->
      if b > a then fc.handlers <- fc.handlers @ [ { hstart = a; hend = b; htarget = target; hcls = cls; hreg = reg } ])
    (ranges start (List.filter (fun (a, b) -> a >= start && b <= stop) (List.sort Stdlib.compare holes)))

(* `raise e` that goes to a clause of the try right around, which cannot tell: that clause, and where its jumps are kept *)
let unseen fc e =
  match fc.quiet with
  | Some (around, clause, jumps) when around == fc.finallies -> Option.map (fun h -> (h, jumps)) (clause e)
  | _ -> None

let reg_check loc r = if r > 255 then unsupported loc "a function that needs more than 256 registers"

(* (a call without arguments at the top of the registers gives its result there: a register of the function's
   too, as the collector may run where the call returns) *)
let placed fc = if !Places.wanted then fc.places <- (fc.pc, fc.place) :: fc.places
let abc fc o a b c = if a >= fc.maxreg then fc.maxreg <- a + 1; placed fc; word fc (op o lor (a lsl 8) lor (b lsl 16) lor (c lsl 24))
let abx fc o a bx = if a >= fc.maxreg then fc.maxreg <- a + 1; placed fc; word fc (op o lor (a lsl 8) lor ((bx land 0xffff) lsl 16))

(* operations of fixed-width ints by an instruction of their own: an experiment (docs/design/typed-ops.md) *)
let typed_ops = Sys.getenv_opt "SNAKEHEAD_VM_TYPED" <> None

(* a list's get, set or append (list_op), with its registers *)
let list_abc fc name t a b c =
  abc fc (list_op name t) a b c;
  Option.iter (word fc) (narrow_kind t)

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

(* The module whose function is compiled, and whether it is its initialisation *)
let here_mod = ref "" and in_init = ref false

let at_line fc (l : loc) =
  if l.line > 0 && l.line <> fc.line then begin
    fc.line <- l.line;
    fc.lines <- (fc.pc, image_line !here_mod l.line) :: fc.lines
  end

let reg_of loc fc (v : var) =
  match Hashtbl.find_opt fc.vars v.vid with
  | Some r -> r
  | None ->
    let r = temp loc fc in
    Hashtbl.replace fc.vars v.vid r;
    r

(* -- the locals: given registers before the code --------------------------------------- *)

(* What a `yield from` takes the values sent into, for its generator: a variable of the send type, not a temporary, so that a value
   that dynamic code sends is read as that type (sent_as in the VM). By the statement; lifetime: the process *)
let sent_vars : (stmt * var) list ref = ref []
let sent_count = ref 0
let sent_var (s : stmt) : var option =
  match s.s with
  | YieldFrom ({ ty; _ }, _) -> (
    match base_ty ty with
    | TGen (_, t, _) when t <> TAny && t <> TNone -> (
      match List.assq_opt s !sent_vars with
      | Some v -> Some v
      | None ->
        incr sent_count;
        let v = { vname = "$sent"; vty = t; vid = 0x3000_0000 + !sent_count; raw = false; boxed = false; cname_ = ""; vglobal = None; vmaybe = false; vforward = None } in
        sent_vars := (s, v) :: !sent_vars;
        Some v)
    | _ -> None)
  | _ -> None

let rec vars_of_stmts acc (ss : stmt list) = List.fold_left vars_of_stmt acc ss

and vars_of_stmt acc (s : stmt) =
  let acc = match sent_var s with Some v -> v :: acc | None -> acc in
  let v acc (x : var) = if x.vglobal = None && not (List.memq x acc) then x :: acc else acc in
  let e = vars_of_expr in
  match s.s with
  | Assign (x, ex) -> e (v acc x) ex
  | AugLocal (x, _, ex) -> e (v acc x) ex
  | Unpack (xs, ex) -> e (List.fold_left v acc xs) ex
  | ForRange (x, a, b, _, body) -> vars_of_stmts (e (e (v acc x) a) b) body
  | ForList (x, ex, body) | ForIter (x, ex, body) -> vars_of_stmts (e (v acc x) ex) body
  | Yield (ex, x) | YieldFrom (ex, x) | Await (ex, x) -> e (match x with Some x -> v acc x | None -> acc) ex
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
  | _ -> es acc (children x)   (* (a comprehension inside any other: its variables kept too) *)

(* -- expressions ----------------------------------------------------------------------- *)

(* the items of a display put in registers at once; a longer one is filled item by item *)
let max_display = 64

(* a built-in's name, for the errors that refuse it *)
let bk_name (b : bkind) =
  match b with
  | Print _ -> "print" | Len -> "len" | ParseInt -> "int" | ParseIntBase -> "int(s, base)" | FloatToInt -> "int"
  | Abs -> "abs" | RandomRandom -> "random.random" | RandomSeed -> "random.seed" | ThirdPartyNotices -> "third_party_notices"
  | Append -> "list.append" | DictView v -> "dict." ^ v | Contains _ -> "in" | DictLit -> "a dict display"
  | DictMerge -> "a dict display's **" | SetLit -> "a set display" | DictSet -> "d[k] = v" | DelItem -> "del"
  | Sorted -> "sorted" | StrOf -> "str" | ReprOf -> "repr" | Ord -> "ord" | Chr -> "chr" | ParseFloat -> "float"
  | StrSlice -> "a slice" | EnumName -> "an enum's name" | EnumValue -> "an enum's value" | EnumOf _ -> "an enum of a value"
  | EnumNamed _ -> "an enum by name" | EnumAll _ -> "an enum's members" | ClassObject _ -> "a class" | Runtime -> "a runtime function"
  | AssertFail -> "assert" | StoreFixed _ -> "a fixed-width float" | WrapFixed _ -> "a fixed-width wrap"
  | GenOp o -> "the generator's " ^ o | Round -> "round" | RoundDigits _ -> "round(x, n)" | DivMod _ -> "divmod"
  | PowMod -> "pow(b, e, m)" | Hash _ -> "hash" | IterOp o -> "the iterator " ^ o | FrozenSetOf -> "frozenset"
  | RangeLast -> "reversed(range)" | Dyn o -> "the dynamic operation " ^ o | DynTo _ -> "a dynamic value's conversion"
  | AnyBox -> "an Any's box" | AnyIs _ -> "isinstance of an Any" | IsType _ -> "is_type()" | AnyGet _ -> "an Any's value" | Narrow _ -> "narrow"
  | JobSubmit -> "submit" | JobOp o -> "the job operation " ^ o | ExecutorNew -> "an executor"
  | Reflect (n, _) -> "reflect." ^ n

(* The math natives' parameters: f a float, i an int (runtime/include/snakehead/modules.hpp) *)
let math_sigs = [ ("c_hypot", "ff"); ("math_1", "ffii"); ("log_of", "ff"); ("whole", "f"); ("nextafter_steps", "ffi"); ("sqrt", "f"); ("exp", "f"); ("exp2", "f"); ("expm1", "f"); ("log", "f"); ("log2", "f"); ("log10", "f"); ("log1p", "f"); ("sin", "f"); ("cos", "f"); ("tan", "f"); ("asin", "f"); ("acos", "f"); ("atan", "f"); ("sinh", "f"); ("cosh", "f"); ("tanh", "f"); ("asinh", "f"); ("acosh", "f"); ("atanh", "f"); ("cbrt", "f"); ("erf", "f"); ("erfc", "f"); ("fabs", "f"); ("atan2", "ff"); ("copysign", "ff"); ("gamma", "f"); ("lgamma", "f"); ("fmod", "ff"); ("remainder", "ff"); ("pow", "ff"); ("fma", "fff"); ("hypot2", "ff"); ("hypot3", "fff"); ("ldexp", "fi"); ("frexp_mantissa", "f"); ("frexp_exponent", "f"); ("modf_fraction", "f"); ("modf_integer", "f"); ("floor", "f"); ("ceil", "f"); ("trunc", "f"); ("isnan", "f"); ("isinf", "f"); ("isfinite", "f"); ("nextafter", "ff"); ("nextafter_steps", "ffi"); ("ulp", "f"); ("gcd2", "ii") ]

(* Each class of the program, with its file *)
let class_files : (cls * string) list ref = ref []

(* An object that records which of its fields are set and in which order they were first set
   (item 6): of a class with fields that may be read before they are set, or below one
   (Semantic.Unset). Its objects carry two more fields: "<set>" (ints of 60 bits, by field index; as many as it needs)
   and "<order>" (a list[int] of field indices, as first set: vars()'s order, CPython's __dict__'s). *)
let tracked (c : cls) = List.exists (fun (k : cls) -> k.maybe_unset <> []) (Semantic.Unset.chain c)

(* whether a write of a field of a [c] may be of such an object: c or a class below it is one
   (SETFS records the write) *)
let family_tracked (c : cls) =
  let g = generic_of c in
  List.exists (fun ((k : cls), _) -> tracked k && List.memq g (Semantic.Unset.chain k)) !class_files

(* Whether an expression's own operation, no call, may raise: a traceback names its line *)
let may_fail (x : expr) =
  match x.e with
  | Index _ | NotNone _ | ToFloat _ | Arith ((Div | FloorDiv | Mod | Pow | LShift | RShift), _, _) -> true
  | Field (_, c, _) -> family_tracked c
  | _ -> false

let setf_op (c : cls) = if family_tracked c then "SETFS" else "SETF"

(* The type here of [o], which the checker types as a type parameter's bound where it is a name of
   that parameter's type: a class the parameter stands for. Another expression typed as a Protocol
   may be a Protocol's value, of any class. *)
let here_ty (o : expr) =
  let is_protocol_ty t = match base_ty t with TClass c -> is_protocol c | _ -> false in
  match o.e with
  | Local v when not (is_protocol_ty (resolve v.vty)) -> resolve v.vty
  | _ -> resolve o.ty

(* The class whose field a read or write of [o]'s names: a Protocol's, through the class its
   type parameter is bound to here (the receiver typed as the Protocol). Also [o] typed so. None:
   a Protocol's value (an object of any class that conforms), its field read by name. *)
let rec field_cls_opt loc (c : cls) (o : expr) =
  try let c, o = field_cls loc c o in (Some c, o)
  with Unsupported _ when is_protocol c -> (None, o)

and field_cls loc (c : cls) (o : expr) =
  if not (is_protocol c) then (c, o)
  else match here_ty o with
    | TClass k when not (is_protocol k) -> (k, { o with ty = TClass k })
    | TOptional (TClass k) when not (is_protocol k) -> (k, { o with ty = TOptional (TClass k) })
    | _ -> unsupported loc "a Protocol's attribute of a value not of a class in the VM"

(* A variable declared for objects of a class (in dynamic code: whose values' classes have it above
   them), and asked for a field of one below it: that the image says of its register, for MIR's JIT,
   which has the fields' types from the class (docs/design/mir-functions.md, 12). Not where the
   verifier looks at what a register is given: its images say it another way (typed, below). *)
let taken_for fc (c : cls) (o : expr) =
  match o.e with
  | Local v when not !verified && v.vglobal = None && not v.boxed ->
    (match base_ty v.vty with
     | TClass d ->
       let d = generic_of d in
       if c != d && generic_of c == c && List.memq d (Semantic.Unset.chain c) then begin
         let now = match List.assoc_opt v.vid fc.taken with
           | None -> Some c
           | Some (Some k) when List.memq c (Semantic.Unset.chain k) -> Some k
           | Some (Some k) when List.memq k (Semantic.Unset.chain c) -> Some c
           | Some _ -> None in
         fc.taken <- (v.vid, now) :: List.remove_assoc v.vid fc.taken
       end
     | _ -> ())
  | _ -> ()

let typed fc loc d (t : ty) = if !verified then abx fc "NOP" d (type_index loc t)
let set fc d (t : ty) =
  if !verified && (match base_ty t with TBytes | TByteArray -> true | _ -> false) then begin
    abc fc "UNBOX" d d 0;
    word fc (type_index A.no_loc t);
    word fc 0
  end
  (* (an Any may well be None) *)
  else if !verified && kind_of t = KR && (match base_ty t with TOptional _ | TAny -> false | _ -> true) then begin
    abc fc "NOTNONE" d 3 0;
    word fc (const_index (KStr "it is used before the module has set it"))
  end

(* the type of the cell of a variable that a closure shares and changes: a 1-tuple, empty at first *)
let cell_ty (v : var) = TTuple [ if !verified && kind_of v.vty = KR then (match base_ty v.vty with TOptional _ -> v.vty | _ -> TOptional v.vty) else v.vty ]

(* whether the call of a function's value is one of a function that its own code says (verify.cpp's V_FN) *)
let known_function fc (e : expr) =
  match e.e with
  | Closure _ | FuncRef _ | GenericRef _ -> true
  | Local _ when not !verified -> false   (* (of a program that loads modules: a variable may hold one of a module's) *)
  | Local v when List.mem v.vid fc.rebound -> false   (* (a def in each branch: which one is not known) *)
  | Local v -> v.vglobal = None && not v.boxed && (match Hashtbl.find_opt fc.vars v.vid with Some r -> r >= fc.nparams | None -> false)
  | _ -> false

(* Whether what the generator [e] yields is an Any for the code here, in an image that is verified: the generator itself says what it
   yields then (RESUME's mode 6), as where [e] comes from may not be known there (a parameter, iter() of one) *)
let yields_any (e : expr) =
  !verified && (match e.e with Call (Func _, _, _) -> false | _ -> true) && (match base_ty e.ty with TIter y | TGen (y, _, _) -> base_ty y = TAny | _ -> false)

(* whether a value of the type becomes an Any and an Any one, in a call that dynamic code could make *)
let passes (t : ty) = t = TNone || (Semantic.Types.unboxable t = None && match base_ty t with TFunc _ | TGen _ | TIter _ | TSet _ | TFrozenSet _ -> false | _ -> true)

(* a read of field [name] of [o]: checked (GETFC) where it may not be set *)
let getf_op loc (o : expr) name =
  if not (Hir.checked_read o name) then "GETF"
  else begin
    (match o.ty with
     | TClass _ | TOptional (TClass _) -> ()
     | _ -> unsupported loc "a Protocol's attribute that may not be set in the VM");
    "GETFC"
  end

let edesc_name (e : edesc) =
  match e with
  | Pack _ -> "*args" | HasField _ -> "hasattr" | ToUnion _ -> "a union's member" | UnionGet _ -> "a union's member read"
  | IsInstance _ -> "isinstance of a union" | UnionCast _ -> "a union narrowed" | WidenUnion _ -> "a union widened"
  | TypeOf _ -> "type()" | TypeRef _ -> "a type as a value" | GenericRef _ -> "a generic function as a value"
  | Operator _ -> "a user operator" | Bytes _ -> "bytes" | BigInt _ -> "a big int literal" | Index _ -> "indexing"
  | _ -> "this expression"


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

(* A fixed-width integer (i8 ... u64) and its code for the native fixed.op (vm.cpp's
   fixed_op): the operation times 16 plus the width. A u64 is an int (a big one above
   2**63 - 1), so it reads, prints and compares as one. *)
let fixed_width loc (t : ty) =
  match t with
  | TFixed k when not (fixed_is_float k) -> (
    match k with
    | I8 -> Some 0 | I16 -> Some 1 | I32 -> Some 2 | I64 -> Some 3 | U8 -> Some 4 | U16 -> Some 5 | U32 -> Some 6
    | U64 -> Some 7
    | _ -> unsupported loc "this fixed-width type in the VM")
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
(* the REPL's variables that may not be bound where the chunk's code reads them *)
let maybe_undefined : (string -> loc -> bool) ref = ref (fun _ _ -> false)

let unbound_check (x : expr) (v : var) =
  match x.e with
  | Local { vglobal = Some md; _ } when x.loc.line >= 0 && md = !chunk_mod && !maybe_undefined v.vname x.loc ->
    Some (Semantic.Builtin_facts.call (Dyn "builtin:defined") TAny x.loc
            [ { x with loc = { x.loc with line = -1 } }; { e = Str v.vname; ty = TStr; loc = x.loc } ])
  (* a module variable the top may leave unassigned (Hir.var.vmaybe), read outside the top: its flag
     tested, CPython's NameError, or another module's AttributeError *)
  (* (the REPL's module's were set by the chunks before this one) *)
  | Local { vmaybe = true; vglobal = Some md; _ } when x.loc.line >= 0 && md <> !chunk_mod && not (!in_init && md = !here_mod) ->
    let loc = x.loc in
    let str s = { e = Str s; ty = TStr; loc } in
    let flag = { e = Local (Semantic.Check.flag_var v); ty = TBool; loc } in
    let read = { x with loc = { loc with line = -1 } } in
    let rt n xs = Semantic.Builtin_facts.(call_rt (runtime ~allocates:nothing ~fails:true (CFunc n))) x.ty loc xs in
    Some (if md = !here_mod then rt "snakehead::free_var" [ read; flag; str v.vname; { e = Bool true; ty = TBool; loc } ]
          else rt "snakehead::module_var" [ read; flag; str v.vname; str (Option.value (Hashtbl.find_opt mod_pynames md) ~default:md) ])
  | Local _ when Hashtbl.mem Semantic.Defassign.maybe_unbound (v.vid, x.loc) ->
    let free = Hashtbl.find Semantic.Defassign.maybe_unbound (v.vid, x.loc) in
    Some (Semantic.Builtin_facts.call (Dyn (if v.vglobal <> None then "builtin:defined" else if free then "builtin:free" else "builtin:bound")) TAny x.loc
            [ { x with loc = { x.loc with line = -1 } }; { e = Str v.vname; ty = TStr; loc = x.loc } ])
  | _ -> None

(* The host's __eq__ of a class (snakehead_operators) *)
let host_eq (c : cls) = match find_method c "__eq__" with Some m when is_host_special m -> Some m | _ -> None

(* The VM's own lists, dicts and sets compare and hash objects by its records of the program's classes,
   which a host's eq() and hash() are not in yet: refused, not compared by identity *)
let no_host_eq (x : expr) =
  let first t = List.find_opt (fun c -> host_eq c <> None) (Semantic.Runtime_calls.classes_in t) in
  let refuse (t : ty) what =
    match first t with
    | Some c -> unsupported x.loc "%s, whose objects a host's __eq__ compares, %s (== of two objects is)" c.cname what
    | None -> () in
  (match base_ty x.ty with
   | TDict (k, _) | TDictView (_, k, _) -> refuse k "as a dict's keys"
   | TSet t | TFrozenSet t -> refuse t "as a set's elements"
   | _ -> ());
  match x.e with
  | Compare (_, { ty = TClass c; _ }, _) when host_eq c <> None -> ()
  | Compare ((A.Eq | A.NotEq), a, _) -> refuse a.ty "inside values compared by =="
  | Chain (xs, ops) when List.exists (fun o -> o = A.Eq || o = A.NotEq) ops -> List.iter (fun (y : expr) -> refuse y.ty "in a chained comparison") xs
  | Call (Builtin { bk = Contains _; _ }, xs, _) -> List.iter (fun (y : expr) -> refuse y.ty "searched for by `in`") xs
  | Call (Builtin { info = { bcall = CFunc ("snakehead::py_contains" | "snakehead::py_remove" | "snakehead::py_index" | "snakehead::py_count"); _ }; _ }, xs, _) ->
    List.iter (fun (y : expr) -> refuse y.ty "searched for in a list or a tuple") xs
  | _ -> ()

let rec expr fc (x : expr) : int =
  match x.e with
  | Local v when unbound_check x v <> None -> let t = temp x.loc fc in into fc (Option.get (unbound_check x v)) t; t
  | Local v when v.vglobal = None && not v.boxed -> reg_of x.loc fc v
  | Self -> fc.self_reg
  | _ ->
    let t = temp x.loc fc in
    fc.fresh <- t;
    into fc x t;
    t

(* The left operand of an operator whose value goes to register d. In a chain, a + b + c + ..., it
   is the chain before it, whose value may be made in d too where nothing is in d yet ([fresh]: a
   temporary, no variable the operands read), so that a chain of any length needs one register. *)
and chain_operand fc ~fresh (a : expr) d =
  match a.e with
  | Arith _ when fresh -> fc.fresh <- d; into fc a d; d
  | _ -> expr fc a

(* An expression's value into register d. *)
(* A literal's Any word (the VM's NaN-boxing, docs/design/microcontroller.md 9.7): an int of 48
   bits, a float, a bool; None for others. *)
(* (a, b) as an Any, of numbers, strs, None and such tuples: a tuple of Anys at once, not a typed one that BOX copies *)
and plain_tuple (x : expr) =
  match x.e, base_ty x.ty with
  | TupleLit xs, TTuple _ ->
    List.for_all (fun (y : expr) -> plain_tuple y || (enum_of y.ty = None && match base_ty y.ty with TInt | TFloat | TBool | TStr | TNone | TAny -> true | _ -> false)) xs
  | _ -> false

and boxed_items (x : expr) =
  match x.e with
  | TupleLit xs when plain_tuple x -> { x with e = TupleLit (List.map boxed_items xs); ty = TTuple (List.map (fun _ -> TAny) xs) }
  | _ when base_ty x.ty = TAny -> x
  | _ -> Semantic.Builtin_facts.call AnyBox TAny x.loc [ x ]

and boxed_literal (x : expr) =
  match (base_ty x.ty, x.e) with
  | TInt, Int n when Int64.compare n (Int64.neg (Int64.shift_left 1L 47)) >= 0 && Int64.compare n (Int64.sub (Int64.shift_left 1L 47) 1L) <= 0 ->
    Some (Int64.logor (Int64.shift_left 0xFFFFL 48) (Int64.logand n (Int64.sub (Int64.shift_left 1L 48) 1L)))
  | TFloat, Float (f, _) ->
    let bits = if Float.is_nan f then 0x7ff8000000000000L else Int64.bits_of_float f in
    Some (Int64.add bits (Int64.shift_left 1L 49))
  | TBool, Bool b -> Some (if b then 7L else 6L)
  | _ -> None

(* Whether register d may hold a part's value while [xs], the parts after it, are evaluated: not a
   variable's register that one of them reads (p = q and p), or that keeps its value where one
   raises. *)
and keeps fc d (xs : expr list) =
  let variable = Hashtbl.fold (fun vid r found -> found || (r = d && vid >= 0)) fc.vars false in
  let rec quiet (x : expr) = match x.e with
    | Int _ | Float _ | Bool _ | Str _ | None_ -> true
    | Local v -> v.vglobal = None && (not v.boxed) && unbound_check x v = None && Hashtbl.find_opt fc.vars v.vid <> Some d
    | Not a | IsNone (a, _) -> quiet a
    | And xs | Or xs -> List.for_all quiet xs
    | Compare ((A.Eq | A.NotEq | A.Lt | A.LtE | A.Gt | A.GtE), a, b) ->
      let plain (e : expr) = match base_ty e.ty with TInt | TFloat | TBool | TStr -> true | _ -> false in
      plain a && plain b && quiet a && quiet b
    | _ -> false in
  (not variable) || List.for_all quiet xs

and into fc (x : expr) d =
  let loc = x.loc in
  let around = fc.place in
  if loc.line >= 0 then fc.place <- loc;   (* (-1: a read that [unbound_check] put in the place of itself) *)
  no_host_eq x;
  let fresh = fc.fresh = d in
  fc.fresh <- -1;
  let saved = fc.top in
  (* an operation that may fail on a later line of its statement: on its own line, as a call is (below) *)
  let line = fc.line in
  let later = loc.line > line && line > 0 && may_fail x in
  if later then at_line fc loc;
  (match x.e with
   | Int n when Int64.compare n 0L < 0 && (match x.ty with TFixed U64 | TLiteral (TFixed U64, _) -> true | _ -> false) ->
     (* a u64 above 2**63 - 1 (its bits as an int64 here): the int it is, parsed from its text *)
     let t = temp loc fc in
     abx fc "LOADK" t (const_index (KStr (Printf.sprintf "%Lu" n)));
     abc fc "PARSEI" d t 0
   | Int n -> if fits16 n then abx fc "LOADI" d (Int64.to_int n + 32768) else abx fc "LOADK" d (const_index (KInt n))
   | BigInt b ->
     (* past 64 bits: its decimal text in the constant pool, parsed as int() parses it *)
     let t = temp loc fc in
     abx fc "LOADK" t (const_index (KStr (Syntax.Bigint.to_string b)));
     abc fc "PARSEI" d t 0
   | Float (f, _) -> abx fc "LOADK" d (const_index (KFloat f))
   | Bool b -> abc fc "LOADB" d (if b then 1 else 0) 0
   | Str s -> abx fc "LOADK" d (const_index (KStr s))
   | Bytes s ->
     abx fc "LOADK" d (const_index (KBytes s))   (* made once, as the image is loaded *)
   | None_ -> abc fc "LOADNIL" d 0 0
   | Local v when unbound_check x v <> None -> into fc (Option.get (unbound_check x v)) d
   | Local v when v.vglobal = None && v.boxed -> (abc fc "GETF" d (reg_of loc fc v) 0; set fc d v.vty)   (* its cell *)
   | Local v when v.vglobal = None -> let r = reg_of loc fc v in if r <> d then abc fc "MOV" d r 0
   | Local v -> abx fc "GETG" d (global_index loc v); set fc d v.vty
   | Const { kruntime = Some SysArgv; _ } -> abx fc "CALLN" d 0; word fc (native "sys.argv")
   | Const { kruntime = Some (HostValue n); kty; _ } ->
     (* a host's module variable (made by its runner, say): read through the glue at each use *)
     (match kty with
      | TInt | TFloat | TBool | TClass { chost = Some _; _ } | TOptional (TClass { chost = Some _; _ }) -> ()
      | t -> unsupported loc "the host value %s of type %s in the VM" n (ty_name t));
     abx fc "CALLN" d 0;
     word fc (native (host_native (Host_glue.Var (n, kty))))
   | Const k -> into fc k.kvalue d
   | Self -> if d <> fc.self_reg then abc fc "MOV" d fc.self_reg 0
   | Closure f ->
     (* its captures: the values of the outer locals it reads, the cells of those that change *)
     let caps = List.length f.captures + (if f.captures_self <> None then 1 else 0) in
     let base = temps loc fc caps in
     List.iteri (fun i (v : var) -> abc fc "MOV" (base + i) (reg_of loc fc v) 0) f.captures;
     if f.captures_self <> None then abc fc "MOV" (base + caps - 1) fc.self_reg 0;
     abc fc "FUNC" d (if caps = 0 then 0 else base) caps;
     (* in a generic function's instance: the closure's instance for the same type arguments *)
     word fc (funcref (if !tsubst = [] then fn_link f else !request_closure loc f))
   | FuncRef f ->
     (* (a host function as a value is a lambda calling it: Check's host_value_lambda) *)
     if f.extern <> None then unsupported loc "a host function as a value in the VM";
     abc fc "FUNC" d 1 0; word fc (funcref (fn_link f))   (* (1, 0: its one object) *)
   | GenericRef (f, tys) when f.extern = None && f.captures = [] ->
     abc fc "FUNC" d 1 0; word fc (funcref (!request_func loc f (List.map resolve tys)))
   | BoundMethod (o, m) ->
     let o, m = if not (is_protocol m.mcls) then (o, m) else match base_ty (here_ty o) with
         | TClass c when not (is_protocol c) && not c.cbuiltin ->
           ({ o with ty = TClass c }, match find_method c m.mname with Some m' -> m' | None -> m)
         | _ -> unsupported loc "a method of a %s value bound as a value (which class's it is is not known)" m.mcls.cname in
     let r = expr fc o in
     if m.mvirtual || !late_bind then (abc fc "BINDV" d r 0; word fc (vslot loc m))
     else (abc fc "BIND" d r 0; word fc (funcref (link_on o m)))
   | CallValue (c, args, order) when (!verified || (!Semantic.Front.loads && not !signatures && List.for_all (fun t -> passes (resolve t)) (x.ty :: List.map (fun (a : expr) -> a.ty) args))) && not (known_function fc c) ->
     (* (what signature the value has is not known where the image is verified, nor where it may be a loaded module's:
        called as dynamic code calls it) *)
     let base = temps loc fc (1 + List.length args) in
     into fc c base;
     let arr = Array.of_list args in
     List.iter (fun i -> into fc arr.(i) (base + 1 + i); box_reg fc loc arr.(i).ty (base + 1 + i) (base + 1 + i)) (full_order (Array.length arr) order);
     abc fc "DYN" d base (1 + List.length args);
     word fc (List.assoc "call" dyn_ops);
     (match base_ty x.ty with
      | TAny -> ()
      | TNone -> abc fc "LOADNIL" d 0 0
      | _ -> abc fc "DYNTO" d d 0; word fc (type_index loc x.ty))
   | CallValue (c, args, order) ->
     let base = temps loc fc (1 + List.length args) in
     into fc c base;
     let arr = Array.of_list args in
     let order = full_order (Array.length arr) order in
     List.iter (fun i -> into fc arr.(i) (base + 1 + i)) order;
     if !Semantic.Front.loads && not !signatures && not (known_function fc c) then begin
       let saved = fc.top in
       let t = temp loc fc in
       abc fc "MOV" t base 0;
       abx fc "CALLN" t 1;
       word fc (native "fn.typed");
       fc.top <- saved
     end;
     abc fc "CALLF" base (List.length args) 0;
     if base <> d then abc fc "MOV" d base 0
   | Field (o, c, f) when host_field_owner c f <> None ->
     let c = Option.get (host_field_owner c f) in
     host_field loc c f;
     let base = temps loc fc 1 in
     into fc o base;
     abx fc "CALLN" base (1 + tuple_arg fc loc base 1 f.fty);
     word fc (native (host_native (Host_glue.Get (c, f))));
     if base <> d then abc fc "MOV" d base 0
   | Field (o, c, f) ->
     (match field_cls_opt loc c o with
      | Some c, ({ e = Local { vty = TClass k; _ }; _ } as o) when !verified && k != c && is_exception_class k ->
        (* (an exception that isinstance() has told: the check of the image follows no such test) *)
        let r = expr fc o in
        let t = temp loc fc in
        abc fc "UNBOX" t r 3; word fc (classref c); word fc 0;
        abc fc (getf_op loc o f.fname) d t (field_index loc c f.fname); set fc d x.ty
      | Some c, o -> let r = expr fc o in abc fc (getf_op loc o f.fname) d r (field_index loc c f.fname); set fc d x.ty
      | None, o -> attr_native fc loc "attr.get" [ o; { e = Str f.fname; ty = TStr; loc } ] [ 0; 1 ] d)
   | HasField (a, f, opt) when Hir.has_field_static a f ->
     if opt then into fc { x with e = IsNone (a, false) } d else abc fc "LOADB" d 1 0
   | HasField (a, f, _) ->
     (* its "<set>" bit (None: False) *)
     let k = match a.ty with TClass k | TOptional (TClass k) -> k | t -> unsupported loc "hasattr of a %s in the VM" (ty_name t) in
     let w = temps loc fc 2 in
     into fc a w;
     abx fc "LOADI" (w + 1) (field_index loc k f.fname + 32768);
     abx fc "CALLN" w 2;
     word fc (native "object.field_set");
     if w <> d then abc fc "MOV" d w 0
   | NotNone (a, use) ->
     let into_d = d in
     (* (a union's word in a register of its own: d is of the member's kind) *)
     let union = union_ok (base_ty a.ty) in
     let d = if keeps fc d [ x ] && not union then d else temp loc fc in
     into fc a d;
     let kind, text = match use with
       | Attr n -> (1, n)
       | AttrStore n -> (2, n)
       | Passed ->
         let where = match a.e with Field (_, c, f) -> Printf.sprintf "field '%s' of '%s'" f.fname c.cname | _ -> "a value" in
         (0, where ^ "|" ^ py_name x.ty)
       | Raises s -> (3, s)
       | KeyOf -> (4, "") in
     abc fc "NOTNONE" d kind 0;
     word fc (const_index (KStr text));
     (* (the union's own member: a tuple's is read as the list of its items in some places, Check.as_seq) *)
     let member = match base_ty a.ty with TUnion ts -> (match List.filter (fun u -> u <> TNone) ts with [ m ] -> m | _ -> x.ty) | _ -> x.ty in
     if union then member_of_reg fc loc d member into_d
     else if d <> into_d then abc fc "MOV" into_d d 0
   | NarrowedAs (a, c, attr, use) ->
     (* the object if it is a c still; otherwise TypeError, or for None read for an attribute
        (or an attribute only c has) CPython's AttributeError (native "narrowed") *)
     let base = temps loc fc 5 in
     into fc a base;
     abx fc "LOADI" (base + 1) (classref c + 32768);
     let mode, name = match attr, use with
       | Some n, _ -> (3, n)
       | None, Attr n -> (1, n)
       | None, AttrStore n -> (2, n)
       | None, (Passed | KeyOf | Raises _) -> (0, "") in
     abx fc "LOADI" (base + 2) (mode + 32768);
     let where = match a.e with Field (_, c, f) -> Printf.sprintf "field '%s' of '%s'" f.fname c.cname | _ -> "" in
     abx fc "LOADK" (base + 3) (const_index (KStr where));
     abx fc "LOADK" (base + 4) (const_index (KStr name));
     abx fc "CALLN" base 5;
     word fc (native "narrowed");
     abc fc "MOV" d base 0
   | UnionCast a when union_ok a.ty && not (union_ok x.ty) -> union_member fc loc a x.ty d
   | Widen a | WidenUnion a | UnionCast a -> into fc a d
   (* a union's member: boxed into it, read out of it (where the narrowing made sure of it), tested *)
   (* (a list of tuples or of enums' members, and one in a tuple, as typed code keeps it, whose union it may
      be: dynamic code that reads it has it boxed there, AnyBox) *)
   | ToUnion (_, a) when union_ok x.ty && typed_items a.ty -> into fc a d
   | ToUnion (_, a) when union_ok x.ty && lists_in_tuple a.ty -> let r = expr fc a in abc fc "BOX" d r 1; word fc (type_index loc a.ty)
   | ToUnion (_, a) when union_ok x.ty -> let r = expr fc a in box_reg fc loc a.ty r d
   | UnionGet (a, i) when union_ok a.ty -> (
     let m = match a.ty with TUnion ts -> List.nth ts i | _ -> assert false in
     union_member fc loc a m d)
   | IsInstance (a, i) when union_ok a.ty ->
     let m = match a.ty with TUnion ts -> List.nth ts i | _ -> assert false in
     let r = expr fc a in
     (match m with
      | TClass c -> abc fc "ANYIS" d r 1; word fc (classref c)
      | _ -> abc fc "ANYIS" d r 0; word fc (member_kind loc m))
   | Arith (A.BitOr, a, b) when is_adict x.ty -> into fc (Semantic.Builtin_facts.call (Dyn "or") x.ty loc [ a; b ]) d
   | Arith (o, a, b) -> arith fc ~fresh loc x.ty o a b d
   | Neg a when fixed_width loc x.ty <> None -> fixed_call fc loc (Option.get (fixed_width loc x.ty)) 10 a None d
   | Neg a -> let r = expr fc a in abc fc (if kind_of x.ty = KF then "NEGF" else "NEGI") d r 0
   | Not a -> let r = cond fc a in abc fc "NOT" d r 0
   | ToFloat a -> let r = expr fc a in abc fc "I2F" d r 0
   | Truth a -> let r = expr fc a in abc fc "TRUTH" d r 0; word fc (type_index loc a.ty)
   | Compare (((A.Eq | A.NotEq) as o), ({ ty = TClass c; _ } as a), b) when host_eq c <> None ->
     (* a host's eq(), called as a method is *)
     let eq = { x with e = Call (Method (Option.get (host_eq c)), [ a; b ], [ 0; 1 ]) } in
     into fc (if o = A.Eq then eq else { x with e = Not eq }) d
   | Compare (((A.Lt | A.LtE | A.Gt | A.GtE) as o), a, b) when (match base_ty a.ty with TClass c -> not (ordered_by_fields c) | _ -> false) ->
     (* two of a type parameter that stands for a class here: its method, the right one's mirrored first
        where its class derives from the left's (Check.object_order_of) *)
     let c = match base_ty a.ty with TClass c -> c | _ -> assert false in
     let meth op = Option.get (find_method c (Semantic.Dunders.order op)) in
     let held name (y : expr) = Semantic.Context.new_var (Semantic.Names.hidden (Printf.sprintf "%s%d_%d" name loc.line loc.col)) y.ty in
     let read (v : var) = { e = Local v; ty = v.vty; loc } in
     let va = held "ordered" a and vb = held "ordered_with" b in
     let call op p q = { e = Call (Method (meth op), [ read p; read q ], [ 0; 1 ]); ty = TBool; loc } in
     let asked = if (generic_of c).subclasses = [] then call o va vb
       else { e = IfExp (Semantic.Builtin_facts.(call_rt (runtime ~allocates:nothing (CFunc Semantic.Dunders.reflected_first)) TBool loc [ read va; read vb ]),
                         call (Semantic.Dunders.mirrored o) vb va, call o va vb); ty = TBool; loc } in
     (* (registers of this operation: the function's locals had theirs before the code) *)
     let place v y = let r = temp loc fc in into fc y r; Hashtbl.replace fc.vars v.vid r in
     place va a;
     place vb b;
     into fc asked d
   | Compare (o, a, b) -> compare fc loc o a b d
   | Chain (xs, os) ->
     (* a < b < c: each operand evaluated once, the next only while the comparisons hold *)
     let ends = ref [] in
     let into_d = d in
     let d = if keeps fc d xs then d else temp loc fc in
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
     List.iter (fun j -> patch fc j (here fc)) !ends;
     if d <> into_d then abc fc "MOV" into_d d 0
   | And xs | Or xs ->
     let is_and = match x.e with And _ -> true | _ -> false in
     let ends = ref [] in
     let into_d = d in
     let d = if keeps fc d (List.tl xs) then d else temp loc fc in
     List.iteri (fun i (a : expr) ->
         into fc a d;
         if i < List.length xs - 1 then begin
           let t = if base_ty a.ty = TBool then d else (let t = temp loc fc in abc fc "TRUTH" t d 0; word fc (type_index loc a.ty); t) in
           ends := jump fc (if is_and then "JF" else "JT") t :: !ends
         end) xs;
     List.iter (fun j -> patch fc j (here fc)) !ends;
     if d <> into_d then abc fc "MOV" into_d d 0
   | IfExp (c, a, b) ->
     let jf = jump_unless fc c in
     into fc a d;
     let j = jump fc "JMP" 0 in
     patch fc jf (here fc);
     into fc b d;
     patch fc j (here fc)
   | Index (a, i) -> index fc loc a i d
   | ListLit xs when List.length xs > max_display ->
     (* a long one is appended to item by item: a function has 256 registers *)
     let elt = elt_of loc x.ty in
     let l = temp loc fc in
     abc fc "NEWLIST" l l 0;
     word fc (storage_kind elt);
     typed fc loc l x.ty;
     List.iter (fun (p : expr) ->
         let saved = fc.top in
         let r = expr fc p in
         list_abc fc "LAPPEND" elt l r 0;
         fc.top <- saved) xs;
     abc fc "MOV" d l 0
   | ListLit xs ->
     let base = temps loc fc (List.length xs) in
     List.iteri (fun i e -> into fc e (base + i)) xs;
     abc fc "NEWLIST" d base (List.length xs);
     word fc (storage_kind (elt_of loc x.ty));
     typed fc loc d x.ty
   | TupleLit xs ->
     let base = temps loc fc (List.length xs) in
     List.iteri (fun i e -> into fc e (base + i)) xs;
     abc fc "NEWTUP" d base (List.length xs);
     word fc (tuple_type loc x.ty)
   | Pack parts ->
     (* *args: a tuple[T, ...], a list of the values, each spread one's items extended by *)
     let elt = elt_of loc x.ty in
     let l = temp loc fc in
     abc fc "NEWLIST" l l 0;
     word fc (storage_kind elt);
     typed fc loc l x.ty;
     List.iter (fun ((p : expr), spread) ->
         let saved = fc.top in
         if not spread then (let r = expr fc p in list_abc fc "LAPPEND" elt l r 0)
         else (match base_ty p.ty with
             | TTuple ts ->
               let r = expr fc p in
               List.iteri (fun i _ -> let t = temp loc fc in abc fc "TGET" t r i; list_abc fc "LAPPEND" elt l t 0) ts
             | _ ->
               let base = temps loc fc 2 in
               abc fc "MOV" base l 0;
               into fc p (base + 1);
               list_words fc p.ty (base + 1);
               abx fc "CALLN" base 2;
               word fc (native "list.extend"));
         fc.top <- saved) parts;
     abc fc "MOV" d l 0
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
   | InstanceOf (a, c) when c.tparams <> [] ->
     (* a generic class: its instances are classes of its name and module *)
     let base = temps loc fc 3 in
     into fc a base;
     abx fc "LOADK" (base + 1) (const_index (KStr c.cname));
     abx fc "LOADK" (base + 2) (const_index (KStr (Hir.py_module_of c)));
     abx fc "CALLN" base 3;
     word fc (native "type.generic");
     if base <> d then abc fc "MOV" d base 0
   | InstanceOf (a, c) -> let r = expr fc a in abc fc "ISINST" d r 0; word fc (classref c)
   (* (a print() or a log call with statements before it: its local, of any type, is no value of it) *)
   | Comp (ss, v) when x.ty = TNone && v.vty <> TNone -> stmts fc ss; abc fc "LOADNIL" d 0 0
   | Comp (ss, v) -> stmts fc ss; let r = reg_of loc fc v in if r <> d then abc fc "MOV" d r 0
   | Call (callee, args, order) ->
     (* a call on a later line of its statement (a continuation line): on its own line while it
        runs, as CPython's traceback reports it; the statement's line again after it *)
     let line = fc.line in
     if loc.line > line && line > 0 then at_line fc loc;
     call fc loc x.ty callee args order d;
     if fc.line <> line && line > 0 then at_line fc { loc with line }
   (* a value dataclass's operator (p + q): its method called, a the receiver *)
   | Operator (_, _, m, a, b) -> call fc loc x.ty (Method m) [ a; b ] [] d
   | EnumMember (e, i) when Hir.is_flag e ->
     (* a Flag's member: its value (its bits), not its position *)
     (match snd (List.nth e.members i) with
      | EInt k -> abx fc "LOADK" d (const_index (KInt k))
      | EStr _ -> unsupported loc "a Flag of str values in the VM")
   | EnumMember (_, i) -> abx fc "LOADI" d (i + 32768)
   | TypeRef t -> type_ref fc loc (type_ty t) d
   | TypeOf a ->
     (match type_ty a.ty with
      | TClass c when not c.value -> type_of_obj fc loc a d
      | TOptional (TClass _) -> type_of_obj fc loc a d
      | t -> type_ref fc loc t d)   (* (known when compiling: the checker reads no effect away) *)
   | e -> unsupported loc "%s in the VM" (edesc_name e));
  if later then at_line fc { loc with line };
  fc.place <- around;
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

(* union a's member m (where the narrowing made sure of it) into d: a scalar unboxed, an
   object's word as it is (UNBOX: its register a reference) *)
and union_member fc loc (a : expr) m d =
  match base_ty m with
  | TNone -> abc fc "LOADNIL" d 0 0
  | TUnion _ -> into fc a d   (* a member that is a union itself: the same Any *)
  | TClass c when is_protocol c -> into fc a d   (* the object itself, of any class that conforms *)
  | _ -> member_of_reg fc loc (expr fc a) m d

(* ... out of a union in a register *)
and member_of_reg fc loc r m d =
  match base_ty m with
  | TUnion _ -> if r <> d then abc fc "MOV" d r 0
  | TClass c | TOptional (TClass c) when is_protocol c -> if r <> d then abc fc "MOV" d r 0
  | TOptional e ->   (* (T | None of a T that is an X | None: None, or the X, a reference) *)
    let saved = fc.top in
    let t = temp loc fc in
    abc fc "ANYIS" t r 0; word fc (type_index loc TNone);
    let some = jump fc "JF" t in
    fc.top <- saved;
    abc fc "LOADNIL" d 0 0;
    let after = jump fc "JMP" 0 in
    patch fc some (here fc);
    member_of_reg fc loc r e d;
    patch fc after (here fc)
  | TClass c when not c.cbuiltin -> abc fc "UNBOX" d r 3; word fc (classref c); word fc 0
  | TInt -> abc fc "UNBOX" d r 6; word fc (type_index loc m); word fc 0   (* (a bool that dynamic code gave: the int it is) *)
  | _ -> abc fc "UNBOX" d r 2; word fc (type_index loc m); word fc 0

(* xs += ys and xs *= n of a list: the list itself extended or repeated, as list.__iadd__ and
   list.__imul__ (an alias sees it) *)
and list_inplace fc loc o (cur : expr) (v : expr) =
  let name = match o, base_ty cur.ty with
    | A.BitOr, TDict _ -> "dict.update"   (* d |= e: dict.__ior__ *)
    | A.Add, _ -> "list.extend" | A.Mult, _ -> "list.irepeat" | _ -> unsupported loc "this list operator in the VM" in
  let base = temps loc fc 2 in
  into fc cur base;
  into fc v (base + 1);
  list_words fc cur.ty base;
  if name = "list.extend" then list_words fc v.ty (base + 1);
  abx fc "CALLN" base 2;
  word fc (native name)

(* fixed.op of a and b (an int 0 where b is None): the width w, the operation op *)
and fixed_call fc loc w op (a : expr) (b : expr option) d =
  if typed_ops && w < 7 && w <> 3 && (op <= 2 || (op >= 5 && op <= 7) || op = 11) then begin
    let ra = expr fc a in
    let rb = match b with Some b -> expr fc b | None -> ra in
    abc fc "FIX" d ra rb;
    word fc (op * 16 + w)
  end
  else
  let base = temps loc fc 3 in
  into fc a base;
  (match b with Some b -> into fc b (base + 1) | None -> abx fc "LOADI" (base + 1) 32768);
  abx fc "LOADI" (base + 2) (op * 16 + w + 32768);
  abx fc "CALLN" base 3;
  word fc (native "fixed.op");
  if base <> d then abc fc "MOV" d base 0

and arith fc ~fresh loc ty o (a : expr) (b : expr) d =
  match (base_ty ty, o) with
  | _ when is_set ty && (live_view a.ty || live_view b.ty) -> arith fc ~fresh loc ty o (view_set loc a) (view_set loc b) d
  | _ when is_set ty ->
    let name = match o with A.BitOr -> "or" | A.BitAnd -> "and" | A.Sub -> "sub" | A.BitXor -> "xor" | _ -> unsupported loc "this set operator in the VM" in
    into fc (Semantic.Builtin_facts.call (Dyn name) TAny loc [ a; b ]) d
  | (TBytes | TByteArray), A.Add -> bytes_native fc loc "b.add" [ a; b ] [ 0; 1 ] d
  | TArray _, A.Add -> bytes_native fc loc "arr.add" [ a; b ] [ 0; 1 ] d
  | TArray _, A.Mult ->
    if base_ty a.ty = TInt then bytes_native fc loc "arr.mul" [ b; a ] [ 1; 0 ] d
    else bytes_native fc loc "arr.mul" [ a; b ] [ 0; 1 ] d
  | (TBytes | TByteArray), A.Mult ->
    (* b * n or n * b: each evaluated in turn, the bytes first to the native *)
    if base_ty a.ty = TInt then bytes_native fc loc "b.mul" [ b; a ] [ 1; 0 ] d
    else bytes_native fc loc "b.mul" [ a; b ] [ 0; 1 ] d
  | TDict (k, v), A.BitOr when dict_typed k v ->
    (* d | e: a copy of d, e merged into it *)
    let ra = expr fc a in
    let base = temps loc fc 2 in
    abc fc "MOV" base ra 0;
    abx fc "CALLN" base 1;
    word fc (native "dict.copy");
    into fc b (base + 1);
    abx fc "CALLN" base 2;
    word fc (native "dict.merge");
    if base <> d then abc fc "MOV" d base 0
  | _ when fixed_width loc ty <> None -> fixed_call fc loc (Option.get (fixed_width loc ty)) (fixed_opcode loc o) a (Some b) d
  | TStr, A.Add -> let ra = chain_operand fc ~fresh a d in let rb = expr fc b in abc fc "CONCAT" d ra rb
  | TStr, A.Mult ->
    (* (n * s: each evaluated in turn) *)
    let ra = expr fc a in let rb = expr fc b in
    if base_ty a.ty = TStr then abc fc "STRMUL" d ra rb else abc fc "STRMUL" d rb ra
  | TTuple _, A.Add ->
    (* t + u of fixed tuples: a tuple of their items *)
    let ra = expr fc a in let rb = expr fc b in
    let n = match base_ty a.ty with TTuple ts -> List.length ts | _ -> 0 in
    let m = match base_ty b.ty with TTuple ts -> List.length ts | _ -> 0 in
    let base = temps loc fc (n + m) in
    for i = 0 to n - 1 do abc fc "TGET" (base + i) ra i done;
    for i = 0 to m - 1 do abc fc "TGET" (base + n + i) rb i done;
    abc fc "NEWTUP" d base (n + m);
    word fc (tuple_type loc ty)
  | (TList _ | TTupleOf _), A.Add ->
    let ra = expr fc a in let rb = expr fc b in
    let base = temps loc fc 2 in
    abc fc "MOV" base ra 0;
    list_words fc a.ty base;
    abx fc "CALLN" base 1;
    word fc (native "list.copy");
    abc fc "MOV" (base + 1) rb 0;
    list_words fc b.ty (base + 1);
    let t = temp loc fc in
    abc fc "MOV" t base 0;
    abx fc "CALLN" base 2;
    word fc (native "list.extend");
    abc fc "MOV" d t 0
  | TList _, A.Mult when (match a.e, b.e with ListLit [ _ ], _ | _, ListLit [ _ ] -> true | _ -> false) ->
    (* [x] * n: one list, x n times in it *)
    let base = temps loc fc 3 in
    (match a.e with
     | ListLit [ y ] -> into fc y (base + 1); into fc b (base + 2)
     | _ -> into fc a (base + 2); (match b.e with ListLit [ y ] -> into fc y (base + 1) | _ -> ()));
    let lit = match a.e with ListLit _ -> a | _ -> b in
    abc fc "NEWLIST" base base 0;
    word fc (storage_kind (elt_of loc lit.ty));
    typed fc loc base lit.ty;
    let made = temp loc fc in
    abc fc "MOV" made base 0;
    abx fc "CALLN" base 3;
    word fc (native "list.fill");
    abc fc "MOV" d made 0
  | (TList _ | TTupleOf _), A.Mult ->
    let base = temps loc fc 2 in
    (match base_ty a.ty with
     | TList _ | TTupleOf _ -> into fc a base; into fc b (base + 1)
     | _ -> into fc a (base + 1); into fc b base);
    list_words fc ty base;
    abx fc "CALLN" base 2;
    word fc (native "list.repeat");
    if base <> d then abc fc "MOV" d base 0
  | TFloat, _ when kind_of a.ty = KI && kind_of b.ty = KI && o = A.Div ->
    let ra = expr fc a in let rb = expr fc b in abc fc "DIVI" d ra rb
  | (TInt | TBool | TFloat), _ ->
    let k = kind_of ty in
    let ra = chain_operand fc ~fresh a d in
    let rb = expr fc b in
    abc fc (arith_op loc k o) d ra rb
  | t, _ -> unsupported loc "%s arithmetic in the VM" (ty_name t)

and compare fc loc (o : A.cmpop) (a : expr) (b : expr) d =
  if (o = A.In || o = A.NotIn) && live_view b.ty then
    compare fc loc o a (match base_ty b.ty with TDictView (VKeys, _, _) -> view_dict b | _ -> view_list b) d
  else if (o = A.Eq || o = A.NotEq) && (live_view a.ty || live_view b.ty) then
    (match base_ty a.ty, base_ty b.ty with
     | TDictView (VValues, _, _), _ | _, TDictView (VValues, _, _) ->
       (* a values view equals only itself *)
       compare fc loc (if o = A.Eq then A.Is else A.IsNot) a b d
     | _ -> compare fc loc o (view_set loc a) (view_set loc b) d)
  else
  if (a.ty = TAny && b.ty = TAny) || is_set b.ty || (is_adict b.ty && not ((o = A.Eq || o = A.NotEq) && Hir.equal_ty a.ty b.ty && typed_inside b.ty)) || (is_set a.ty && o <> A.In && o <> A.NotIn) then
    let a = if (is_set b.ty || is_adict b.ty) && (o = A.In || o = A.NotIn) then any_box a else a in
    (* a pair of a chain of dynamic code (a < b < c of Anys) *)
    into fc (Semantic.Builtin_facts.call (Dyn (Semantic.Types.dyn_cmpop o)) TBool loc [ a; b ]) d
  else
  match o with
  | A.In | A.NotIn ->
    let rx = expr fc a in
    let rc = expr fc b in
    (match base_ty b.ty with
     | TList t | TTupleOf t -> abc fc "LIN" d rx rc; word fc (type_index loc t)
     | TDict _ -> abc fc "DIN" d rx rc
     | TStr -> abc fc "SIN" d rx rc
     | TTuple ts when List.for_all (fun t -> Hir.equal_ty (base_ty t) (base_ty a.ty)) ts ->
       (* in a fixed tuple: == with each item in turn (itself first: EQT's bit), the first equal one ending it *)
       let t = temp loc fc in
       let ends = List.mapi (fun i _ ->
           abc fc "TGET" t rc i;
           abc fc "EQT" t t rx;
           word fc (type_index loc a.ty lor (1 lsl 30));
           let jf = jump fc "JF" t in
           abc fc "LOADB" d 1 0;
           let j = jump fc "JMP" 0 in
           patch fc jf (here fc);
           j) ts in
       abc fc "LOADB" d 0 0;
       List.iter (fun j -> patch fc j (here fc)) ends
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
    | TClass c when o <> A.Eq && o <> A.NotEq && ordered_by_fields c ->
      (* an ordered dataclass's or a NamedTuple's: its compared fields in order (ORD's) *)
      abc fc "ORD" d ra rb; word fc (type_index loc a.ty lor (ord_code o lsl 29))
    | (TBytes | TByteArray) when o <> A.Eq && o <> A.NotEq ->
      (* bytes in order (b.cmp's -1, 0 or 1 against 0) *)
      let base = temps loc fc 2 in
      abc fc "MOV" base ra 0;
      abc fc "MOV" (base + 1) rb 0;
      abx fc "CALLN" base 2;
      word fc (native "b.cmp");
      abx fc "LOADI" (base + 1) 32768;
      abc fc (cmp_suffix o ^ "I") d base (base + 1)
    | TArray _ ->
      (* by the first items that differ, a nan's order false whatever the operator; equal to itself no
         more than its items are *)
      let base = temps loc fc 2 in
      abc fc "MOV" base ra 0;
      abc fc "MOV" (base + 1) rb 0;
      abx fc "CALLN" base 2;
      word fc (native (match o with A.Eq -> "arr.eq" | NotEq -> "arr.ne" | Lt -> "arr.lt" | LtE -> "arr.le" | Gt -> "arr.gt" | _ -> "arr.ge"));
      abc fc "MOV" d base 0
    | (TList _ | TTupleOf _ | TTuple _) when o <> A.Eq && o <> A.NotEq ->
      (* in order item by item, then by length (ORD's -1, 0 or 1 against 0) *)
      abc fc "ORD" d ra rb; word fc (type_index loc a.ty lor (ord_code o lsl 29))
    | _ when o = A.Eq || o = A.NotEq ->
      (* (of objects: the class's __eq__ or __ne__ where it has one, vm.cpp's user_compare) *)
      abc fc "EQT" d ra rb;
      word fc (type_index loc a.ty lor if o = A.NotEq then 1 lsl 31 else 0)
    | t -> unsupported loc "comparing %s values in the VM" (ty_name t))

(* ORD's comparison (its word's top bits): 1 <, 2 <=, 3 >, 4 >= *)
and ord_code (o : A.cmpop) = match o with A.Lt -> 1 | A.LtE -> 2 | A.Gt -> 3 | _ -> 4

(* whether c's < (and <=, >, >=) are its fields' compared in order: an ordered dataclass's
   generated ones (with its generated __eq__'s fields), or a NamedTuple's *)
and ordered_by_fields (c : cls) =
  let rec nearest (x : cls) =
    if (generic_of x).dataclass then Some x else match x.base with Some b when not b.cbuiltin -> nearest b | _ -> None in
  let own n = match find_method c n with Some m -> not (generic_of m.mcls).dataclass || m.mname <> n | None -> false in
  is_namedtuple c
  || (match nearest c with
      | Some x -> (generic_of x).dorder && (generic_of x).deq
                  && not (List.exists own [ "__lt__"; "__le__"; "__gt__"; "__ge__"; "__eq__" ])
      | None -> false)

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

(* a for loop's or iter()'s dict walked by position: the
   dict and what each step gives (0 its key, 1 its value, 2 the pair), for a dict or a view *)
and dict_walked (e : expr) =
  let typed (d : expr) = is_adict d.ty || (match base_ty d.ty with TDict _ -> true | _ -> false) in
  let mode_of = function "keys" | "keys_view" | "$keys" -> 0 | "values" | "values_view" | "$values" -> 1 | _ -> 2 in
  match e.e with
  | _ when typed e -> Some (e, 0)
  | Call (Builtin { bk = DictView view; _ }, [ d ], _) when typed d -> Some (d, mode_of view)
  | Call (Builtin { bk = Runtime; info = { bcall = CMethod n; _ } }, [ d ], _)
    when typed d && List.mem n [ "keys"; "values"; "items"; "keys_view"; "values_view"; "items_view" ] -> Some (d, mode_of n)
  | _ when live_view e.ty -> Some (view_dict e, match base_ty e.ty with TDictView (VKeys, _, _) -> 0 | TDictView (VValues, _, _) -> 1 | _ -> 2)
  | _ -> None

(* A view of a typed dict as a value is live: an object of one word, the dict (vm.cpp's T_VIEW).
   One of a dict of dynamic code is dynamic code's view, an object of that one word too. *)
and live_view (t : ty) = match base_ty t with TDictView _ -> true | _ -> false
and any_view (t : ty) = match base_ty t with TDictView (_, k, v) -> is_adict (TDict (k, v)) | _ -> false

(* the dict a live view reads: d itself for d.keys() written there *)
and view_dict (e : expr) =
  match e.e, base_ty e.ty with
  | Call (Builtin { bk = DictView _; _ }, [ d ], _), _ when not (is_adict d.ty) -> d
  | Call (Builtin { bk = Runtime; info = { bcall = CMethod n; _ } }, [ d ], _), _
    when (match base_ty d.ty with TDict _ -> not (is_adict d.ty) | _ -> false)
         && List.mem n [ "keys"; "values"; "items"; "keys_view"; "values_view"; "items_view" ] -> d
  | _, TDictView (_, k, v) -> Semantic.Builtin_facts.call (DictView "$dict") (TDict (k, v)) e.loc [ e ]
  | _ -> e

(* a live view's elements now, as a list (what a function of an iterable takes) *)
and view_list (e : expr) =
  match base_ty e.ty with
  | TDictView (m, k, v) ->
    let name, elt = match m with VKeys -> "$keys", k | VValues -> "$values", v | VItems -> "$items", TTuple [ k; v ] in
    if not (live_view e.ty) then { e with ty = TList elt }   (* (of a dict of dynamic code: a list already) *)
    else Semantic.Builtin_facts.call (DictView name) (TList elt) e.loc [ view_dict e ]
  | _ -> e

(* a live view as a set of dynamic code (its == and set operators: keys and items as sets) *)
and view_set loc (e : expr) =
  if not (live_view e.ty) then e
  else
    let l = view_list e in
    let elt = match l.ty with TList t -> t | t -> t in
    Semantic.Builtin_facts.call (Dyn "builtin:set") (TSet elt) loc [ boxed_elements loc l ]

(* The head of a walk over the dict in register w + 4, of the seven from w on: what a step says (w: whether there was an entry),
   the walk's state, set here (w + 1 .. w + 3: the position, the entries left and the size), and what it gives (w + 5 the key,
   w + 6 the value): the loop's top, the jump out at its end (to patch), and the register of the step's item: one, or with
   [apart] the key's, the value's after it, with no tuple made. *)
and dict_walk_head ?size ?(apart = false) fc loc w mode (dty : ty) =
  (match size with
   | Some r -> abc fc "MOV" (w + 3) r 0   (* its size when iter() made the iterator *)
   | None -> abc fc "DLEN" (w + 3) (w + 4) 0);
  abx fc "LOADI" (w + 1) 32768;
  abc fc "MOV" (w + 2) (w + 3) 0;
  let zero = temp loc fc in
  abx fc "LOADI" zero 32768;
  let top = here fc in
  abx fc "CALLN" w 7;
  word fc (native "dict.walk");
  let jf = here fc in
  abc fc "JFNEI" w zero 0;
  word fc 0;
  let item = w + 5 in
  if mode <> 1 then walked_item fc loc 0 dty item;
  if mode <> 0 then walked_item fc loc 1 dty (item + 1);
  let item = match mode with
    | 2 when apart -> item
    | 2 ->
      let c = temp loc fc in
      abc fc "NEWTUP" c item 2;
      word fc (type_index loc (match base_ty dty with TDict (k, v) -> TTuple [ k; v ] | _ -> TTuple [ TAny; TAny ]));
      c
    | m -> item + m in
  (top, jf, item)

(* What a walk or dict.item_at gives of a dict of dynamic code's keys, Anys, in register c: as its static type *)
and walked_item fc loc mode dty c =
  if is_adict dty then begin
    let k, v = adict_kv dty in
    let elt = match mode with 0 -> k | 1 -> v | _ -> TTuple [ k; v ] in
    if base_ty elt <> TAny then (abc fc "DYNTO" c c 0; word fc (read_type loc elt))
  end

(* iter() or reversed() of a dict's view ([op]: "dictiter" or "dictrev"): the generator the
   compiler writes, given the dict, its size now, which each step compares, and for reversed()
   the end of its entries now: both are the iterator's from its making, as CPython's, not from
   its first step (a generator runs nothing before that). *)
and dict_iterator fc loc op (dct : expr) mode y d =
  let rev = op = "dictrev" in
  let n = if rev then 3 else 2 in
  let link = !request_iter loc (op ^ string_of_int mode) (resolve dct.ty :: List.init (n - 1) (fun _ -> TInt)) (List.init n (fun _ -> false)) y in
  let base = temps loc fc n in
  into fc dct base;
  if rev then begin
    abc fc "MOV" (base + 1) base 0;
    abx fc "CALLN" (base + 1) 1;
    word fc (native "dict.end_pos");
    abc fc "MOV" (base + 2) (base + 1) 0
  end;
  abc fc "DLEN" (base + 1) base 0;
  abc fc "CALL" base n 0;
  word fc (funcref link);
  if base <> d then abc fc "MOV" d base 0

(* a bytes or bytearray native (vm.cpp's "b." ones): the arguments in their order, then a word
   flagging those omitted (None, bit i for argument i) *)
(* The native of an array (arr.NAME) or of a bytes or a bytearray (b.NAME) *)
and raw_native (t : ty) name = (match base_ty t with TArray _ -> "arr." | _ -> "b.") ^ name

and bytes_native fc loc name (args : expr list) order d =
  if not (Natives.known name) then unsupported loc "the built-in %s in the VM" name;
  let n = List.length args in
  let base = temps loc fc (n + 1) in
  let arr = Array.of_list args in
  let flags = ref 0 in
  List.iter (fun i ->
      match arr.(i).e with
      | None_ -> flags := !flags lor (1 lsl i); abx fc "LOADI" (base + i) 32768
      | _ -> into fc arr.(i) (base + i)) (full_order n order);
  abx fc "LOADI" (base + n) (!flags + 32768);
  abx fc "CALLN" base (n + 1);
  word fc (native name);
  if base <> d then abc fc "MOV" d base 0

(* [e] whose text is wanted: an exception that may be of a class that is not seen here, a __str__ of its own with it, as an Any's *)
and shown_whole (e : expr) =
  match base_ty e.ty with
  | TClass c when !Semantic.Hold.unseen_classes && is_exception_class c -> any_box e
  | _ -> e

and to_str fc (e : expr) d =
  (* (an int whose text is tested in its place: made here, on its own line, as a call's) *)
  let line = fc.line in
  let later = match e.e with
    | Call (Builtin { info = { bcall = CFunc "snakehead::int_text"; _ }; _ }, _, _) -> e.loc.line > line && line > 0
    | _ -> false in
  if later then at_line fc e.loc;
  let e = shown_whole e in
  let r = expr fc e in
  if base_ty e.ty = TStr then (if r <> d then abc fc "MOV" d r 0)
  else (abc fc "TOSTR" d r 0; word fc (type_index e.loc e.ty));
  if later then at_line fc { e.loc with line }

and index fc loc (a : expr) (i : expr) d =
  if (match base_ty a.ty with TBytes | TByteArray | TArray _ -> true | _ -> false) then
    bytes_native fc loc (raw_native a.ty "get") [ a; i ] [ 0; 1 ] d
  else
  if is_adict a.ty then
    let _, v = adict_kv a.ty in
    into fc (dyn_to loc v (Semantic.Builtin_facts.call (Dyn "getitem") TAny loc [ a; any_box i ])) d
  else
  match a.e with
  (* an item of an Any narrowed to a tuple: read there, as a tuple[Any, ...] of it is a copy *)
  | Call (Builtin { bk = AnyGet (TTupleOf TAny); _ }, [ ({ e = Local _; _ } as x) ], _) ->
    into fc (Semantic.Builtin_facts.call (Dyn "getitem") TAny loc [ x; any_box i ]) d
  | _ ->
  match base_ty a.ty with
  | TList e -> let ra = expr fc a in let ri = expr fc i in list_abc fc "LGET" e d ra ri
  | TTupleOf _ ->
    let base = temps loc fc 2 in
    into fc a base;
    into fc i (base + 1);
    abx fc "CALLN" base 2;
    word fc (native "tupleof.get");
    if base <> d then abc fc "MOV" d base 0
  | TStr -> let ra = expr fc a in let ri = expr fc i in abc fc "SGET" d ra ri
  | TDict _ -> let ra = expr fc a in let ri = expr fc i in key_there fc loc a.ty ra ri; abc fc "DGET" d ra ri
  | TTuple _ -> (
    match i.e with
    | Int n -> let ra = expr fc a in abc fc "TGET" d ra (Int64.to_int n)
    | _ -> unsupported loc "a tuple indexed by a variable in the VM")
  | t -> unsupported loc "indexing a %s in the VM" (ty_name t)

(* A call's arguments into a window of registers at the top, in their evaluation order. *)
(* a host call giving a tuple (a result, a field read): its type in the image, which the glue
   makes it with, as one more argument after the n in the window at base; 1, or 0 for another
   result *)
(* the image's types of the tuples a host call's signature names (Host_glue.tuple_types), in
   the registers after its n arguments: how many *)
(* Before a native that goes by the type of the list it is given (vm.cpp, visit_list): a list whose items are words of Anys (a list[Any], and where the
   types are inferred a list[int | None]) in register r may be one that typed code took, a typed list for that code, and is given as one of Anys *)
and list_words fc (ty : ty) r =
  (match base_ty ty with
   | TList t when storage_kind t = 0 -> abx fc "CALLN" r 1; word fc (native "list.words")
   | _ -> ());
  words_told := true

and lslice fc loc ty d r base =
  match base_ty ty with
  | TList e when storage_kind e = 0 ->
    let t = temp loc fc in
    abc fc "MOV" t r 0;
    list_words fc ty t;
    abc fc "LSLICE" d t base
  | _ -> abc fc "LSLICE" d r base

and tuple_args fc loc base n (ts : ty list) =
  let tts = Host_glue.tuple_types ts in
  List.iteri (fun i t ->
      let r = temp loc fc in
      if r <> base + n + i then unsupported loc "a host call naming a tuple type here in the VM";
      into fc { e = Int (Int64.of_int (tuple_type loc t)); ty = TInt; loc } r) tts;
  List.length tts

and tuple_arg fc loc base n (t : ty) = tuple_args fc loc base n [ t ]

and window fc loc (args : expr list) (order : int list) =
  let n = List.length args in
  let arr = Array.of_list args in
  let order = full_order n order in
  if order = List.init n Fun.id then begin
    (* in their order: each register taken as its argument comes, so that a chain of calls,
       a.f(x).g(y)..., takes one more for each, not a window *)
    let base = fc.top in
    List.iter (fun x -> let r = temp loc fc in into fc x r) args;
    base
  end else begin
    let base = temps loc fc n in
    List.iter (fun i -> into fc arr.(i) (base + i)) order;
    base
  end

and call fc loc ty callee args order d =
  (* a Protocol's method on a type parameter bound by it (the checker types the receiver as the
     bound): the method of the class the parameter stands for here *)
  let callee, args = match callee, args with
    | Method m, recv :: others when is_protocol m.mcls ->
      let stands = match base_ty (here_ty recv) with
        | TClass c when not (is_protocol c) && not c.cbuiltin -> Some c
        | _ -> None in
      (match stands with
       (* (the receiver as that class: a method of a generic class above it is its instance's) *)
       | Some c -> (match find_method c m.mname with Some m' -> (Method m', { recv with ty = TClass c } :: others) | None -> (callee, { recv with ty = TClass c } :: others))
       | None -> (callee, args))
    | _ -> (callee, args) in
  let args = Semantic.Host_spans.as_lists callee args in
  match callee, args with
  (* a Protocol's property that a field of the class gives *)
  | Method m, [ ({ ty = TClass c; _ } as o) ] when is_protocol m.mcls && is_property m && not (is_protocol c) && find_field c m.mname <> None ->
    let f = Option.get (find_field c m.mname) in
    into fc { e = Field (o, c, f); ty; loc } d
  | _ ->
  match callee with
  | Func ({ extern = Some { cpp; _ }; _ } as f) when String.starts_with ~prefix:system_wrapper cpp ->
    (* a function of the system that stdlib/ calls (snakehead_system): a native of a desktop's shvm
       (runtime/vm/system.py) *)
    let base = window fc loc args order in
    abx fc "CALLN" base (List.length args);
    word fc (native ("sys:" ^ f.name));
    if base <> d then abc fc "MOV" d base 0
  | Func ({ extern = Some x; _ } as f) ->
    (* (a C function of snakehead.ffi: its wrapper is not in the glue; docs/design/ffi.md) *)
    if Semantic.Ffi.is_wrapper_cpp x.cpp then unsupported loc "the C function %s of snakehead.ffi in the VM" f.name;
    (* a host function: the glue's native (Host_glue), its arguments' words in a window *)
    host_check loc f;
    if List.length args <> List.length f.fsig.params then unsupported loc "this call of a host function in the VM";
    let base = window fc loc args order in
    abx fc "CALLN" base (List.length args + tuple_args fc loc base (List.length args) (Host_glue.param_types f.fsig.params @ [ f.fsig.ret ]));
    word fc (native (host_native (Host_glue.Fn (f, x))));
    if base <> d then abc fc "MOV" d base 0
  | Method ({ mhost = Some x; _ } as m) ->
    (* a host class's method (a property's getter and setter too): the glue's native, the
       receiver first *)
    if Std_so.is_name x.cpp then std_check loc x.cpp m.msig.params m.msig.ret else host_check_sig loc "a host method" m.msig.params m.msig.ret;
    if List.length args <> 1 + List.length m.msig.params then unsupported loc "this call of a host method in the VM";
    let base = window fc loc args order in
    abx fc "CALLN" base (List.length args + tuple_args fc loc base (List.length args) (Host_glue.param_types m.msig.params @ [ m.msig.ret ]));
    word fc (native (host_native (Host_glue.Meth (m, x))));
    if base <> d then abc fc "MOV" d base 0
  | Super ({ mhost = Some x; _ } as m) ->
    (* super().m(...) of a host method: the host's own (the glue's native names its class) *)
    host_check_sig loc "a host method" m.msig.params m.msig.ret;
    if List.length args <> 1 + List.length m.msig.params then unsupported loc "this call of a host method in the VM";
    let base = window fc loc args order in
    abx fc "CALLN" base (List.length args + tuple_args fc loc base (List.length args) (Host_glue.param_types m.msig.params @ [ m.msig.ret ]));
    word fc (native (host_native (Host_glue.SuperMeth (m, x))));
    if base <> d then abc fc "MOV" d base 0
  | Ctor (c, _) when is_host_class c ->
    (* a host class's object, made with its constructor (the glue's native) *)
    let params = Semantic.Check.ctor_params c in
    if Std_so.is_class c then std_check loc (Option.get c.chost) params TNone else host_check_sig loc ("a constructor of " ^ c.cname) params TNone;
    if List.length args <> List.length params then unsupported loc "this construction of %s in the VM" c.cname;
    let base = window fc loc args order in
    abx fc "CALLN" base (List.length args + tuple_args fc loc base (List.length args) (Host_glue.param_types params @ [ TClass c ]));
    word fc (native (host_native (Host_glue.New c)));
    if base <> d then abc fc "MOV" d base 0
  | Func f ->
    let base = window fc loc args order in
    abc fc "CALL" base (List.length args) 0;
    word fc (funcref (func_link f));
    if base <> d then abc fc "MOV" d base 0
  | Method m when is_default_text m && m.mname = "__str__" ->
    (* the __str__ a class with a __repr__ gets: the object's text, which the VM finds itself *)
    let r = expr fc (List.hd args) in
    abc fc "TOSTR" d r 0; word fc (type_index loc (List.hd args).ty)
  | Method m when is_default_text m && List.length args = 2 ->
    (* object.__format__(self, spec): str(self), or TypeError for a spec that is not empty *)
    let base = temps loc fc 3 in
    let r = expr fc (List.hd args) in
    abc fc "TOSTR" base r 0; word fc (type_index loc (List.hd args).ty);
    into fc (List.nth args 1) (base + 1);
    abc fc "MOV" (base + 2) r 0;
    abx fc "CALLN" base 3;
    word fc (native "object.format");
    if base <> d then abc fc "MOV" d base 0
  | Method m when is_default_text m -> unsupported loc "a format spec on an object in the VM"
  | Method m when is_protocol m.mcls && is_property m ->
    attr_native fc loc "attr.get" [ List.hd args; { e = Str m.mname; ty = TStr; loc } ] [ 0; 1 ] d
  | Method m when is_protocol m.mcls ->
    (* on a Protocol's value: the method its class has by that name *)
    let base = window fc loc args order in
    abc fc "CALLM" base (List.length args) 0;
    word fc (const_index (KStr m.mname));
    if base <> d then abc fc "MOV" d base 0
  | Method m | Super m ->
    let base = window fc loc args order in
    (match callee with
     | Method m when m.mvirtual || (!late_bind && not m.mcls.cbuiltin) -> abc fc "CALLV" base (List.length args) 0; word fc (vslot loc m)
     | _ -> abc fc "CALL" base (List.length args) 0; word fc (funcref (link_on (List.hd args) m)));
    if base <> d then abc fc "MOV" d base 0
  | Generic (f, tys) ->
    if f.extern <> None then unsupported loc "a host function in the VM";
    let link = !request_func loc f (List.map resolve tys) in
    let base = window fc loc args order in
    abc fc "CALL" base (List.length args) 0;
    word fc (funcref link);
    if base <> d then abc fc "MOV" d base 0
  | GenericMethod (m, tys) ->
    (* (a REPL's later class may override one; a standard module calls its own only to make the instance that dynamic code
       finds by name, Decl.dynamic_instances) *)
    if m.mvirtual || (!late_bind && not (Semantic.Stdmods.is_std_module m.mcls.cmod)) then unsupported loc "a generic method that a subclass overrides in the VM";
    (* (of a generic class: the method of the receiver's instance, in its arguments too) *)
    let owner = if not (is_generic_cls m.mcls) then None else begin
        let g = generic_of m.mcls in
        let recv = match (List.hd args).ty with TClass c | TOptional (TClass c) -> inst c | _ -> inst m.mcls in
        let rec up (c : cls) = if generic_of c == g then Some c else match base_of c with Some b -> up b | None -> None in
        Some (match up recv with Some c -> c | None -> inst m.mcls)
      end in
    let link = !request_meth loc owner m (List.map resolve tys) in
    let base = window fc loc args order in
    abc fc "CALL" base (List.length args) 0;
    word fc (funcref link);
    if base <> d then abc fc "MOV" d base 0
  | Ctor ({ ckind = CKErased _; _ }, _) ->
    (* a value stored as a Protocol: the object itself (its methods and fields found by name) *)
    (match args with [ a ] -> into fc a d | _ -> unsupported loc "a Protocol's wrapper of these arguments in the VM")
  | Ctor (c, site) -> ctor ~site fc loc c args order d
  | Builtin b -> builtin fc loc ty b args order d

and ctor ?(site = -1) fc loc (c : cls) args order d =
  if is_exception_class c && (c.cbuiltin || init_source c = `None) then begin
    (* a built-in exception, or a script one without an __init__: made from its message *)
    let unbox (e : expr) = match e.e with Call (Builtin { bk = AnyBox; _ }, [ x ], _) -> x | _ -> e in
    match List.map unbox args with
    | [] -> abc fc "NEWEXC" d 0 0; word fc (classref c)
    | [ m ] when base_ty m.ty = TStr -> let r = expr fc m in abc fc "NEWEXC" d r 1; word fc (classref c)
    | _ ->
      (* its args as Anys (str(e) and repr(e) show each as CPython does): made with none, then
         set (exc.setargs) from a window of the exception and its arguments, boxed *)
      let arr = Array.of_list (List.map boxed_any args) in
      let n = Array.length arr in
      let vals = temps loc fc n in
      List.iter (fun i -> into fc arr.(i) (vals + i)) (full_order n order);
      let e = temp loc fc in
      abc fc "NEWEXC" e 0 0; word fc (classref c);
      abc fc "MOV" d (set_args fc loc e (List.init n (fun i -> vals + i))) 0
  end
  else begin
    if c.chost <> None then unsupported loc "objects of %s in the VM" c.cname;
    let o = temp loc fc in
    let host = host_ancestor c in
    let script_init = match init_source c with `Own m -> m.mhost = None && m.mcls.chost = None | `Gen _ -> true | `None -> false in
    (match host with
     | Some h when not script_init ->
       (* made by the glue with the host class's constructor *)
       let params = Semantic.Check.ctor_params c in
       host_check_sig loc ("a constructor of " ^ c.cname) params TNone;
       if List.length args <> List.length params then unsupported loc "this construction of %s in the VM" c.cname;
       let base = window fc loc args order in
       abx fc "CALLN" base (List.length args);
       word fc (native (host_native (Host_glue.NewSub (c, h, class_link c, params))));
       abc fc "MOV" o base 0
     | Some h ->
       (* made by the glue with the host class's default constructor; its __init__ runs after *)
       let base = temp loc fc in
       abx fc "CALLN" base 0;
       word fc (native (host_native (Host_glue.NewSub (c, h, class_link c, []))));
       abc fc "MOV" o base 0
     | None -> abx fc "NEW" o (classref c));
    if host <> None && not script_init then abc fc "MOV" d o 0 else begin
    (* a TypedDict's keys: those given, in the order given *)
    if is_typeddict c then begin
      let base = temps loc fc (1 + List.length order) in
      abc fc "MOV" base o 0;
      List.iteri (fun j k -> abx fc "LOADI" (base + 1 + j) (k + 32768)) order;
      abx fc "CALLN" base (1 + List.length order);
      word fc (native "td.init")
    end;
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
         ignore (set_args fc loc o anys)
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
       init_call (!request_meth loc (if is_generic_cls m.mcls then Some (inst c) else None) m tys)
     | `Own m -> init_call (mlink c m)
     | `Gen dc -> init_call (dc_link c dc)
     | `None -> if args <> [] then unsupported loc "arguments to a class without __init__");
    abc fc "MOV" d o 0
    end
  end

(* an Any (of dynamic code's dict) read as a t *)
and dyn_to loc t (x : expr) = match base_ty t with TAny -> x | _ -> Semantic.Builtin_facts.call (DynTo (t, LRead)) t loc [ x ]

(* a dict of dynamic code's keys, values or items, as the list a view is in the VM *)
and adict_view loc view (d : expr) =
  let k, v = adict_kv d.ty in
  let elt = match view with "keys" -> k | "values" -> v | _ -> TTuple [ k; v ] in
  let call = Semantic.Builtin_facts.call (Dyn ("callmethod:" ^ view)) TAny loc [ d ] in
  dyn_to loc (TList elt) (Semantic.Builtin_facts.call (Dyn "builtin:list") TAny loc [ call ])

(* xs.index(x), xs.count(x), xs.remove(x) (mode 0, 1, 2): LFIND, the elements compared by
   their type's == *)
and lfind fc loc mode args order d =
  let base = window fc loc args order in
  let elt = elt_of loc (List.hd args).ty in
  abc fc "LFIND" d (base + 1) base;
  word fc (type_index loc elt lor (mode lsl 30))

(* register r's value of type ty, boxed as an Any into register d *)
and box_reg fc loc ty r d =
  (* (typed code keeps a tuple's lists as they are; dynamic code reads lists of Anys) *)
  let member = if Hashtbl.mem Semantic.Types.dynamic_mods !cur_mod then 0 else 1 in
  match base_ty ty with
  | _ when enum_of ty <> None -> abc fc "BOX" d r member; word fc (type_index loc ty)   (* (an object of its type and position) *)
  | TInt | TFloat | TBool | TTuple _ | TTupleOf _ | TType _ | TExcType | TOptional (TType _ | TExcType) -> abc fc "BOX" d r member; word fc (type_index loc ty)
  | TList (TTuple _ | TTupleOf _) when member = 0 -> abc fc "BOX" d r 0; word fc (type_index loc ty)
  | TNone -> abc fc "LOADNIL" d 0 0
  | TFunc _ | TOptional (TFunc _) when !signatures || !signatures_told -> abc fc "BOX" d r 2; word fc (type_index loc ty)   (* (the module's own function again) *)
  | TUnion _ when union_ok ty -> abc fc "MOV" d r 0
  | TUnion _ | TVar _ -> unsupported loc "a %s boxed as an Any in the VM" (ty_name ty)
  | TOptional e when kind_of e <> KR -> unsupported loc "a %s boxed as an Any in the VM" (ty_name ty)
  | _ -> abc fc "MOV" d r 0

(* a Flag's members of one bit (Hir.canonical_members), a list of their values *)
and flag_members fc loc (e : enum_) d =
  let vs = List.filter_map (fun (_, v) -> match v with EInt k -> Some k | EStr _ -> None) (Hir.canonical_members e) in
  let n = List.length vs in
  let base = temps loc fc (max n 1) in
  List.iteri (fun i k -> abx fc "LOADK" (base + i) (const_index (KInt k))) vs;
  abc fc "NEWLIST" d base n;
  word fc 1;
  typed fc loc d (TList TInt)

(* Before an operation that raises KeyError where dict rd (of type [ty]) lacks the key rk: an enum's
   member or a bool is an int in the dict, so the error is raised here, where the key's type is
   known (dict.no_key), and names the key as CPython does. *)
and key_there fc loc (ty : ty) rd rk =
  match base_ty ty with
  | TDict (k, _) when named_key k && not (is_adict ty) ->
    let saved = fc.top in
    let t = temp loc fc in
    abc fc "DIN" t rk rd;
    let there = jump fc "JT" t in
    box_reg fc loc k rk t;
    abx fc "CALLN" t 1;
    word fc (native "dict.no_key");
    patch fc there (here fc);
    fc.top <- saved
  | _ -> ()

and named_key k = enum_of k <> None || base_ty k = TBool

(* a list whose elements dynamic code reads as Anys: a typed list of tuples (or of other
   values a word does not box by itself) as a new list of them boxed (list.boxed_t) *)
and boxed_elements loc (x : expr) =
  match x.ty with
  | TList t when (match base_ty t with TTuple _ | TTupleOf _ | TOptional _ | TList _ -> true | _ -> enum_of t <> None) ->
    Semantic.Builtin_facts.(call_rt (runtime ~allocates:(Some "allocates a list") (CFunc "snakehead::list_boxed"))) (TList TAny) loc
      [ x; { x with e = Int (Int64.of_int (type_index loc t)); ty = TInt } ]
  | _ -> x

(* hash(x): CPython's, of x boxed (an int, float, bool, str, None or a tuple of them) *)
and hash_of fc loc (x : expr) t d =
  let rec ok t = match t with TFrozenSet _ | TBytes -> true | _ -> match base_ty t with
    | TInt | TFloat | TBool | TStr | TNone -> enum_of t = None
    | TTuple ts -> List.for_all ok ts
    | TFixed _ -> true
    | _ -> false in
  if not (ok t) then unsupported loc "hash() of a %s in the VM" (ty_name t);
  let r = expr fc x in
  let w = temp loc fc in
  box_reg fc loc t r w;
  abx fc "CALLN" w 1;
  word fc (native "hash");
  if w <> d then abc fc "MOV" d w 0

(* exception e's args set from registers [anys], each holding an Any (exc.setargs); gives the
   register of the exception, which for an OSError made from an errno is another object *)
and set_args fc loc e anys =
  let n = List.length anys in
  let w = temps loc fc (1 + n) in
  abc fc "MOV" w e 0;
  List.iteri (fun i r -> abc fc "MOV" (w + 1 + i) r 0) anys;
  abx fc "CALLN" w (1 + n);
  word fc (native "exc.setargs");
  w

(* a native of a Protocol's value's attribute (attr.get, attr.set): by name *)
and attr_native fc loc name args order d =
  let base = window fc loc args order in
  abx fc "CALLN" base (List.length args); word fc (native name);
  if base <> d then abc fc "MOV" d base 0

(* A type object (T_TYPE: its descriptor's address) of a type named when compiling *)
and type_ref fc loc (t : ty) d =
  (* (a variable's register, whose type a loaded image is held to, takes no number) *)
  let at = if Hashtbl.fold (fun _ r any -> any || r = d) fc.vars false then temps loc fc 1 else d in
  let builtin n = abx fc "LOADI" at (32768 - n) in
  let call name n =
    abx fc "CALLN" at n; word fc (native name);
    if at <> d then abc fc "MOV" d at 0 in
  match t with
  | TInt | TFixed _ -> builtin 1; call "type.ref" 1
  | TFloat -> builtin 2; call "type.ref" 1
  | TBool -> builtin 3; call "type.ref" 1
  | TStr -> builtin 4; call "type.ref" 1
  | TNone -> builtin 5; call "type.ref" 1
  | TList _ -> builtin 6; call "type.ref" 1
  | TDict _ -> builtin 7; call "type.ref" 1
  | TSet _ | TFrozenSet _ -> builtin 8; call "type.ref" 1
  | TTuple _ -> builtin 9; call "type.ref" 1
  | TBytes -> builtin 10; call "type.ref" 1
  | TByteArray -> builtin 11; call "type.ref" 1
  | TClass c when not (is_generic_cls c) -> abx fc "LOADI" at (classref c + 32768); call "type.ref" 1
  | TEnum en ->
    let base = temps loc fc 2 in
    abx fc "LOADI" base (type_index loc t + 32768);
    abx fc "LOADK" (base + 1) (const_index (KStr (Option.value (Hashtbl.find_opt Hir.mod_pynames en.emod) ~default:"__main__")));
    abx fc "CALLN" base 2; word fc (native "type.enum");
    if base <> d then abc fc "MOV" d base 0
  | t -> unsupported loc "the type %s as a value in the VM" (ty_name t)

(* type(x) of an object (or None): its descriptor *)
and type_of_obj fc loc (a : expr) d =
  let base = temps loc fc 1 in
  into fc a base;
  abx fc "CALLN" base 1; word fc (native "type.of");
  if base <> d then abc fc "MOV" d base 0

(* a dict or a set display of more than max_display items (of type ty, or dynamic code's): a function
   has 256 registers *)
and long_dict fc loc ty args d =
  (* in CPython's groups of 17 items, each after the first a dict merged into the first (dict::display) *)
  let t = temp loc fc in
  let group xs r = into fc (Semantic.Builtin_facts.call (Dyn "builtin:dict_of") ty loc (List.map any_box xs)) r in
  let rec go first xs =
    if xs <> [] then begin
      let part = List.filteri (fun i _ -> i < 34) xs and rest = List.filteri (fun i _ -> i >= 34) xs in
      let saved = fc.top in
      if first then group part t
      else begin
        let p = temp loc fc in
        group part p;
        into fc (Semantic.Builtin_facts.call (Dyn "ior") ty loc [ reg_local fc t ty loc; reg_local fc p ty loc ]) (temp loc fc)
      end;
      fc.top <- saved;
      go false rest
    end in
  go true args;
  abc fc "MOV" d t 0

and long_set fc loc ty args d =
  let items = mk (ListLit (List.map any_box args)) (TList TAny) loc in
  into fc (Semantic.Builtin_facts.call (Dyn "builtin:set") ty loc [ items ]) d

and builtin fc loc ty (b : builtin) (args : expr list) order d =
  let keeps_view = match b.bk with
    | Len | Contains _ | Print _ | StrOf | ReprOf | DictView _ | AnyBox -> true
    | IterOp "iter" -> true
    | Runtime -> (match b.info.bcall with CMethod ("mapping" | "contains") | CFunc ("snakehead::view_eq" | "snakehead::reversed_view" | "snakehead::iter_view") -> true | _ -> false)
    | _ -> false in
  let args = if keeps_view then args else List.map (fun (a : expr) -> if live_view a.ty then view_list a else a) args in
  let arg i = List.nth args i in
  let one name = let r = expr fc (arg 0) in abc fc name d r 0 in
  (* (the element type of a native ending in _t: its type index the last argument) *)
  let ord_elt = ref None in
  let words base name =
    if goes_by_type name then list_words fc (arg 0).ty base;
    if name = "list.extend" then list_words fc (arg 1).ty (base + 1) in
  let native_call name =
    if not (Natives.known name) then unsupported loc "the built-in %s in the VM" name;
    match !ord_elt with
    | Some t when String.ends_with ~suffix:"_t" name ->
      let n = List.length args in
      let base = temps loc fc (n + 1) in
      let arr = Array.of_list args in
      List.iter (fun i -> into fc arr.(i) (base + i)) (full_order n order);
      words base name;
      abx fc "LOADI" (base + n) (type_index loc t + 32768);
      abx fc "CALLN" base (n + 1);
      word fc (native name);
      if base <> d then abc fc "MOV" d base 0
    | _ ->
      let base = window fc loc args order in
      words base name;
      abx fc "CALLN" base (List.length args);
      word fc (native name);
      if base <> d then abc fc "MOV" d base 0 in
  let rec orderable t = match base_ty t with
    | TInt | TFloat | TBool | TStr -> true
    | TTuple ts -> List.for_all orderable ts
    | TList e | TTupleOf e -> orderable e
    | _ -> false in
  let suffix t = match kind_of t with
    | KI -> "_i" | KF -> "_f"
    | KR when base_ty t = TStr -> "_s"
    | KR when orderable t -> ord_elt := Some t; "_t"
    | KR -> unsupported loc "this element type (%s) in the VM" (ty_name t) in
  (* an Any's test or read: a type of the table (C = 0) or a classref (C = 1) *)
  let any_what t = match base_ty t with
    | TClass c -> (1, classref c)
    | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TList _ | TDict _ | TTupleOf _ | TNone -> (0, type_index loc t)
    | t -> unsupported loc "an Any narrowed to a %s in the VM" (ty_name t) in
  let dyn name rt xs = into fc (Semantic.Builtin_facts.call (Dyn name) rt loc xs) d in
  match b.bk with
  | DictLit when is_adict ty && List.length args > max_display -> long_dict fc loc ty args d
  | DictMerge when is_adict ty -> dyn "ior" ty args   (* {**d, ...}: d's entries into the dict being made *)
  | DictLit when is_adict ty -> dyn "builtin:dict_of" ty (List.map any_box args)
  | DictSet when is_adict (arg 0).ty && List.nth_opt order 0 = Some 0 -> dyn "setitem" TNone [ arg 0; any_box (arg 1); any_box (arg 2) ]
  | DictSet when is_adict (arg 0).ty ->
    if order = [ 0; 1; 2 ] then dyn "setitem" TNone (List.map2 (fun i x -> if i = 0 then x else any_box x) [ 0; 1; 2 ] args)
    else
      (* the value first, as CPython evaluates d[k] = v *)
      let rv = expr fc (arg 2) in
      let v = reg_local fc rv (arg 2).ty loc in
      dyn "setitem" TNone [ arg 0; any_box (arg 1); any_box v ]
  | DelItem when is_adict (arg 0).ty -> dyn "delitem" TNone [ arg 0; any_box (arg 1) ]
  | Len when is_adict (arg 0).ty -> dyn "len" TInt [ arg 0 ]
  | Runtime when (match b.info.bcall with CMethod "mapping" -> true | _ -> false) && live_view (arg 0).ty -> into fc (view_dict (arg 0)) d
  | Runtime when (match b.info.bcall, args with CMethod "mapping", [ a ] -> (match dict_walked a with Some (dct, 0) -> is_adict dct.ty | _ -> false) | _ -> false) ->
    into fc (fst (Option.get (dict_walked (arg 0)))) d
  | Runtime when (match b.info.bcall with CFunc "snakehead::view_eq" -> true | _ -> false) -> compare fc loc A.Eq (arg 0) (arg 1) d
  | Runtime when (match b.info.bcall with CFunc "snakehead::reversed_view" -> true | _ -> false) && live_view (arg 0).ty ->
    (* reversed() of a view: from the dict's last entry, live, as CPython's reverse iterator *)
    let dct = view_dict (arg 0) in
    let mode = match base_ty (arg 0).ty with TDictView (VKeys, _, _) -> 0 | TDictView (VValues, _, _) -> 1 | _ -> 2 in
    dict_iterator fc loc "dictrev" dct mode (match base_ty ty with TIter t -> resolve t | t -> t) d
  | Runtime when (match b.info.bcall with CFunc "snakehead::reversed_view" -> true | _ -> false) ->
    (* a view of a dict the VM keeps as an Any (its keys tuples, say): a list there *)
    let elt = match base_ty ty with TIter t -> t | t -> t in
    let mode n = match n with "keys" | "keys_view" -> Some 0 | "values" | "values_view" -> Some 1 | "items" | "items_view" -> Some 2 | _ -> None in
    (match (arg 0).e with
     | Call (Builtin { bk = DictView n; _ }, [ dct ], _) when is_adict dct.ty && mode n <> None -> dict_iterator fc loc "dictrev" dct (Option.get (mode n)) (resolve elt) d
     | Call (Builtin { info = { bcall = CMethod n; _ }; _ }, [ dct ], _) when is_adict dct.ty && mode n <> None -> dict_iterator fc loc "dictrev" dct (Option.get (mode n)) (resolve elt) d
     | _ ->
    into fc (Semantic.Builtin_facts.call (IterOp "reversed") ty loc [ { (arg 0) with ty = TList elt } ]) d)
  | Runtime when (match b.info.bcall, List.map (fun (x : expr) -> base_ty x.ty) args with CMethod "contains", TDictView (VItems, _, _) :: _ -> true | _ -> false) ->
    (* (k, v) in d.items(): of a dict of dynamic code's keys, k looked up; of another, whose keys run
       no code of the program, the list of its items searched *)
    (match dict_walked (arg 0) with
     | Some (dct, 2) when is_adict dct.ty ->
       let items = Semantic.Builtin_facts.call (Dyn "callmethod:items") TAny loc [ dct ] in
       dyn "contains" TBool [ any_box (arg 1); items ]
     | _ -> compare fc loc A.In (arg 1) (view_list (arg 0)) d)
  | Len when live_view (arg 0).ty -> let r = expr fc (view_dict (arg 0)) in abc fc "DLEN" d r 0
  | DictView view when is_adict (arg 0).ty ->
    (match view with
     | "$keys" | "$values" | "$items" -> into fc (adict_view loc (String.sub view 1 (String.length view - 1)) (arg 0)) d
     | _ -> dyn ("callmethod:" ^ (match view with "keys" | "keys_view" -> "keys" | "values" | "values_view" -> "values" | _ -> "items")) ty [ arg 0 ])
  | Runtime when (match b.info.bcall with CMethod n -> is_adict (arg 0).ty && List.mem n [ "keys"; "values"; "items"; "keys_view"; "values_view"; "items_view" ] | _ -> false) ->
    let view = match b.info.bcall with CMethod n -> (match n with "keys" | "keys_view" -> "keys" | "values" | "values_view" -> "values" | _ -> "items") | _ -> "" in
    dyn ("callmethod:" ^ view) ty [ arg 0 ]
  | AnyBox when any_view (arg 0).ty -> into fc (arg 0) d
  | SetLit when is_set ty ->
    if args = [] then dyn "builtin:set" ty []
    else if List.length args > max_display then long_set fc loc ty args d
    else dyn (if b.info.bcall = CFunc "snakehead::set_constant" then "builtin:set_ofc" else "builtin:set_of") ty (List.map any_box args)
  | Len when is_set (arg 0).ty -> dyn "len" TInt [ arg 0 ]
  | Sorted when is_set (arg 0).ty ->
    into fc (Semantic.Builtin_facts.call (DynTo (ty, LRead)) ty loc [ Semantic.Builtin_facts.call (Dyn "builtin:sorted") TAny loc [ arg 0 ] ]) d
  | Runtime when b.info.bcall = CMethod "items" && is_set (arg 0).ty ->   (* (its elements in no order that anything depends on) *)
    into fc (Semantic.Builtin_facts.call (DynTo (ty, LRead)) ty loc [ Semantic.Builtin_facts.call (Dyn "builtin:list") TAny loc [ arg 0 ] ]) d
  | Runtime when (match b.info.bcall with CFunc "snakehead::set_of" -> true | _ -> false) -> dyn "builtin:set" ty [ boxed_elements loc (arg 0) ]
  | Runtime when (match b.info.bcall with CFunc "snakehead::set_of_keys" -> true | _ -> false) -> dyn "builtin:set_keys" ty [ boxed_elements loc (arg 0) ]
  | FrozenSetOf -> dyn "builtin:frozenset" ty [ boxed_elements loc (arg 0) ]
  (* jobs (SPEC.md 5.3), each run at its submit on the caller's thread (the deterministic mode):
     its value or the exception that left it kept in its Future *)
  | ExecutorNew -> native_call "exec.new"
  | JobOp "result" -> native_call "job.result"
  | JobOp "done" -> native_call "job.done"
  | JobOp "shutdown" -> native_call "exec.shutdown"
  | JobSubmit ->
    let fn = match (arg 1).e with FuncRef f when f.extern = None -> f | _ -> unsupported loc "this job in the VM" in
    let rest = List.tl (List.tl args) in
    (* (the call's window last: the function's frame starts there) *)
    let rex = expr fc (arg 0) in
    let fut = temps loc fc 2 in
    abc fc "MOV" fut rex 0;
    let n = List.length rest in
    let base = temps loc fc (max n 1) in
    List.iteri (fun i a -> into fc a (base + i)) rest;
    abx fc "CALLN" fut 1;
    word fc (native "job.new");
    let start = here fc in
    abc fc "CALL" base n 0;
    word fc (funcref (func_link fn));
    let stop = here fc in
    abc fc "MOV" (fut + 1) base 0;
    let w = temps loc fc 2 in
    abc fc "MOV" w fut 0;
    abc fc "MOV" (w + 1) (fut + 1) 0;
    abx fc "CALLN" w 2;
    word fc (native "job.set");
    let over = jump fc "JMP" 0 in
    let e = temp loc fc in
    fc.handlers <- fc.handlers @ [ { hstart = start; hend = stop; htarget = here fc; hcls = -1; hreg = e } ];
    let w = temps loc fc 2 in
    abc fc "MOV" w fut 0;
    abc fc "MOV" (w + 1) e 0;
    abx fc "CALLN" w 2;
    word fc (native "job.fail");
    patch fc over (here fc);
    if fut <> d then abc fc "MOV" d fut 0
  | Runtime when (match b.info.bcall with CMethod "add_or" -> true | _ -> false) ->
    (* (Opt's probe: one lookup in C++; here the store it stands for, of a dict of any kind) *)
    let v = (arg 2).ty in
    let got = Semantic.Builtins.(call_rt (method_fact ~allocates:None ~writes:false ~fails:false "get") v loc [ arg 0; arg 1; arg 2 ]) in
    into fc (Semantic.Builtins.call DictSet TNone loc [ arg 0; arg 1; mk (Arith (Syntax.Ast.Add, got, arg 3)) v loc ]) d
  | Runtime when (match b.info.bcall with CMethod _ -> is_set (arg 0).ty || is_adict (arg 0).ty | _ -> false) -> (
    let name = match b.info.bcall with CMethod n -> n | _ -> assert false in
    let name = match name with "get_or_none" -> "get" | n -> n in
    let name, args = if name = "pop_or_none" then ("pop", args @ [ { (arg 0) with e = None_; ty = TNone } ]) else (name, args) in
    let call = Semantic.Builtin_facts.call (Dyn ("callmethod:" ^ name)) TAny loc (arg 0 :: List.map any_box (List.tl args)) in
    match base_ty ty with
    | TNone | TAny -> into fc call d
    | _ -> into fc (Semantic.Builtin_facts.call (DynTo (ty, LRead)) ty loc [ call ]) d)
  | Dyn op when op = as_it_is -> into fc (arg 0) d
  | AnyBox -> (
    let x = arg 0 in
    match (base_ty x.ty, x.e) with
    | _, _ when enum_of x.ty <> None -> let r = expr fc x in abc fc "BOX" d r 0; word fc (type_index loc x.ty)
    | (TInt | TFloat | TBool), (Int _ | Float _ | Bool _) when boxed_literal x <> None ->
      (* a literal: its Any word made here, a constant (no BOX each time it is met) *)
      abx fc "LOADK" d (const_index (KRaw (Option.get (boxed_literal x))))
    | _ ->
    match base_ty x.ty with
    | _ when enum_of x.ty <> None -> let r = expr fc x in abc fc "BOX" d r 0; word fc (type_index loc x.ty)
    | TTuple _ when plain_tuple x -> into fc (boxed_items x) d
    (* (a tuple's lists by reference: BOX's third form) *)
    | TTuple _ | TTupleOf _ when shares_lists x.ty && Hashtbl.mem Semantic.Types.dynamic_mods !cur_mod -> let r = expr fc x in abc fc "BOX" d r 2; word fc (type_index loc x.ty)
    | TInt | TFloat | TBool | TTuple _ | TTupleOf _ | TType _ | TExcType | TOptional (TType _ | TExcType) -> let r = expr fc x in abc fc "BOX" d r 0; word fc (type_index loc x.ty)
    | TList (TTuple _ | TTupleOf _) -> let r = expr fc x in abc fc "BOX" d r 0; word fc (type_index loc x.ty)
    | TNone -> abc fc "LOADNIL" d 0 0
    | TUnion ts when union_ok x.ty && List.exists (fun t -> typed_items t || lists_in_tuple t) ts && Hashtbl.mem Semantic.Types.dynamic_mods !cur_mod ->
      let r = expr fc x in abc fc "BOX" d r 2; word fc (type_index loc x.ty)
    | TUnion _ when union_ok x.ty -> into fc x d
    | TUnion _ | TVar _ -> unsupported loc "a %s boxed as an Any in the VM" (ty_name x.ty)
    | TOptional e when kind_of e <> KR -> unsupported loc "a %s boxed as an Any in the VM" (ty_name x.ty)
    | _ -> into fc x d)
  (* type(x) is int, as [isinstance] and no bool where the program has no Enum whose members are ints *)
  | AnyIs (TLiteral (TInt, [])) when Semantic.Types.objects_as_prims () ->
    dyn "builtin:typeis" TBool [ arg 0; mk (Str "int") TStr loc ]
  | AnyIs (TLiteral (TInt, [])) ->
    let is t = Semantic.Builtin_facts.call (AnyIs t) TBool loc [ arg 0 ] in
    into fc (mk (And [ is TInt; mk (Not (is TBool)) TBool loc ]) TBool loc) d
  | AnyIs t ->
    let c, w = any_what t in
    let r = expr fc (arg 0) in
    abc fc "ANYIS" d r c; word fc w
  (* snakehead.types.is_type(x, T): ANYIS's third form (image version 39) *)
  | IsType (TClass c) -> let r = expr fc (arg 0) in abc fc "ANYIS" d r 1; word fc (classref c)
  | IsType t -> let r = expr fc (arg 0) in abc fc "ANYIS" d r 2; word fc (test_type loc t)
  | AnyGet t ->
    let c, w = any_what t in
    let x = arg 0 in
    let where = match x.e with
      | Field (_, cl, f) -> 1 + const_index (KStr (Printf.sprintf "field '%s' of '%s'" f.fname cl.cname))
      | _ -> 0 in
    let r = expr fc x in
    abc fc "UNBOX" d r c; word fc w; word fc where
  (* a list of an Enum's members, positions there (Enum_twins), or of tuples, whose items are typed words: by its type *)
  | Dyn "boxlist" when (match (arg 0).ty with TList _ as t -> typed_inside t | _ -> false) ->
    let r = expr fc (arg 0) in abc fc "BOX" d r 0; word fc (type_index loc (arg 0).ty)
  | Dyn "builtin:dict_of" when List.length args > max_display -> long_dict fc loc ty args d
  | Dyn "builtin:set_of" when List.length args > max_display -> long_set fc loc ty args d   (* (set_ofc's are 30 at most) *)
  (* a typed list that something holds, as an Any: by reference (BOX's third form; image version 30) *)
  | Dyn "reflist" when not (!shared_dicts && is_adict (arg 0).ty) && (match (arg 0).ty with TSet _ | TFrozenSet _ | TDict _ -> not (untagged_dict (arg 0).ty) | _ -> false) -> into fc (arg 0) d
  | Dyn "iter" when !verified && not !walked_here && base_ty ty = TIter TAny ->
    (* given to typed code, in an image that is verified: a generator that walks it (an iterator of dynamic code is none there) *)
    walked_here := true;
    let base = temp loc fc in
    into fc { e = Call (Builtin b, args, order); ty; loc } base;
    let link = !request_iter loc "each" [ TAny ] [ false ] TAny in
    abc fc "CALL" base 1 0;
    word fc (funcref link);
    if base <> d then abc fc "MOV" d base 0
  | Dyn "reflist" ->
    let r = expr fc (arg 0) in
    abc fc "BOX" d r 2; word fc (type_index loc (arg 0).ty)
  | Dyn (("getitem" | "setitem" | "delitem" | "contains" | "notcontains" | "callmethod:get") as op)
    when not !verified && full_order (List.length args) order = List.mapi (fun i _ -> i) args && tuple_key op args <> None ->
    (* a dict of dynamic code by a tuple of typed code: no tuple of Anys is made to look it up *)
    let k, name = Option.get (tuple_key op args) in
    let args = List.map (fun (x : expr) -> match x.e with Call (Builtin { bk = AnyBox; _ }, [ y ], _) when y == k -> k | _ -> x) args in
    let args = if op = "callmethod:get" && List.length args = 2 then args @ [ { (arg 0) with e = None_; ty = TNone } ] else args in
    let n = List.length args in
    let base = temps loc fc (n + 1) in
    List.iteri (fun i x -> into fc x (base + i)) args;
    abx fc "LOADI" (base + n) (type_index loc k.ty + 32768);
    abx fc "CALLN" base (n + 1);
    word fc (native name);
    if op = "notcontains" then abc fc "NOT" d base 0 else if base <> d then abc fc "MOV" d base 0
  | Dyn op when !Semantic.Dropped_hints.lists_dropped && any_list_set op args <> None ->
    let o, i, v = Option.get (any_list_set op args) in
    let ro = expr fc o in
    let ri = expr fc i in
    let rv = expr fc v in
    abc fc "LSETV" ro ri rv; word fc (0x80000000 lor read_type loc v.ty);
    abc fc "LOADNIL" d 0 0
  | Dyn op ->
    walked_here := false;
    (* a dynamic operation (runtime/vm/dynamic.inc): its arguments (Anys) in a window *)
    let args = match op, args with
      | "builtin:enum_twin", ({ e = Call (f, [ ({ e = Str md; _ } as s) ], o); _ } as x) :: rest ->
        { x with e = Call (f, [ { s with e = Str (device_module md) } ], o) } :: rest   (* (of a module loaded again: as [enum_twin]) *)
      | _ -> args in
    let name, rest = match String.index_opt op ':' with
      | Some i -> (String.sub op 0 i, Some (String.sub op (i + 1) (String.length op - i - 1)))
      | None -> (op, None) in
    let id = match List.assoc_opt name dyn_ops with Some id -> id | None -> unsupported loc "the dynamic operation %s in the VM" name in
    let k = match rest with Some s -> 1 + const_index (KStr s) | None -> 0 in
    (match args with
     | [ x; y ] when List.mem name dyn2_ops && full_order 2 order = [ 0; 1 ] ->
       (* two operands read where they are (a variable's register), as a typed operation's *)
       let rx = expr fc x in
       let ry = expr fc y in
       abc fc "DYN2" d rx ry
     | _ ->
       let base = window fc loc args order in
       abc fc "DYN" d base (List.length args));
    word fc (id lor (k lsl 8))
  | DynTo ((TTraceback | TOptional TTraceback) as t, _) ->
    let base = temps loc fc 2 in
    into fc (arg 0) base;
    abc fc "LOADB" (base + 1) (if t = TTraceback then 0 else 1) 0;
    abx fc "CALLN" base 2;
    word fc (native "tb.of");
    if base <> d then abc fc "MOV" d base 0
  (* (a float, as it mostly is, without the call) *)
  | DynTo (TFloat, _) when (match args with [ { e = Call (Builtin { bk = Dyn "builtin:real"; _ }, [ { e = Local _; _ } ], _); _ } ] -> true | _ -> false) ->
    let x = match args with [ { e = Call (_, [ x ], _); _ } ] -> x | _ -> assert false in
    let call bk t xs = Semantic.Builtin_facts.call bk t loc xs in
    into fc (mk (IfExp (call (AnyIs TFloat) TBool [ x ], call (AnyGet TFloat) TFloat [ x ], call (DynTo (TFloat, LRead)) TFloat [ call (Dyn "builtin:real") TAny [ call AnyBox TAny [ x ] ] ])) TFloat loc) d
  | DynTo ((TInt | TFloat) as t, _) when !Semantic.Dropped_hints.lists_dropped && any_list_item (arg 0) <> None ->
    let o, i = Option.get (any_list_item (arg 0)) in
    let ro = expr fc o in
    let ri = expr fc i in
    abc fc "LGETV" d ro ri; word fc (0x80000000 lor read_type loc t)
  (* (a union of a number or a bool and None: DYNTO asks the kind of the value as builtin:union does, without an object for each of the types) *)
  | DynTo (TUnion ts as t, lent) when scalar_union ts && (match (arg 0).e with Call (Builtin { bk = Dyn "builtin:union"; _ }, _ :: _, _) -> true | _ -> false) ->
    let x = match (arg 0).e with Call (_, x :: _, _) -> x | _ -> assert false in
    (match if !Semantic.Dropped_hints.lists_dropped && List.mem TInt ts then any_list_item x else None with
     | Some (o, i) ->
       let ro = expr fc o in
       let ri = expr fc i in
       abc fc "LGETV" d ro ri; word fc (0x80000000 lor param_type loc t)
     | None ->
       let r = expr fc x in
       abc fc "DYNTO" d r (lent_number lent); word fc (param_type loc t))
  | DynTo (t, lent) ->
    let r = expr fc (arg 0) in
    abc fc "DYNTO" d r (lent_number lent); word fc (match taking_type loc lent t with Some i -> i | None -> read_type loc t)
  | Narrow t when base_ty (arg 0).ty = TAny || union_ok (arg 0).ty || (match base_ty (arg 0).ty, base_ty t with (TClass _ | TOptional (TClass _)), TClass k -> not (is_protocol k) | _ -> false) ->
    (* (an Any, a union's Any word, or an object narrowed to a subclass: one check, UNBOX's) *)
    let c, w = any_what t in
    let r = expr fc (arg 0) in
    abc fc "UNBOX" d r (c lor 2); word fc w; word fc 0
  | Print (to_err, sep_end) ->
    let values = List.map shown_whole (if sep_end then List.tl (List.tl args) else args) in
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
    match (arg 0).e with
    | Call (Builtin { bk = AnyGet (TTupleOf TAny); _ }, [ ({ e = Local _; _ } as x) ], _) -> dyn "len" TInt [ x ]
    | _ ->
    match base_ty (arg 0).ty with
    | TList _ | TTupleOf _ -> one "LLEN"
    | TStr -> one "STRLEN"
    | TBytes | TByteArray | TArray _ -> bytes_native fc loc (raw_native (arg 0).ty "len") [ arg 0 ] [ 0 ] d
    | TDict _ -> one "DLEN"
    | TTuple ts -> abx fc "LOADI" d (List.length ts + 32768)
    | t -> unsupported loc "len() of a %s in the VM" (ty_name t))
  | (EnumName | EnumValue) when enum_of (arg 0).ty <> None ->
    ord_elt := Some (arg 0).ty;
    native_call (match b.bk with EnumName -> "enum.name_t" | _ -> "enum.value_t")
  (* (made for the call: no __init__ runs on it) *)
  | ClassObject c when is_exception_class c -> abc fc "NEWEXC" d 0 0; word fc (classref c)
  | ClassObject c -> abx fc "NEW" d (classref c)
  | EnumAll e when Hir.is_flag e -> flag_members fc loc e d
  | EnumValue when (match (arg 0).ty with TEnum e -> Hir.is_flag e | _ -> false) -> into fc (arg 0) d   (* (a Flag is its value) *)
  | EnumOf e when (match e.ekind with EFlag | EIntFlag -> true | _ -> false) ->
    (* a Flag of a value: the value, when its bits are members' (any of an IntFlag's not negative) *)
    let mask = List.fold_left (fun acc (_, v) -> match v with EInt k -> Int64.logor acc k | EStr _ -> acc) 0L e.members in
    let base = temps loc fc 4 in
    into fc (arg 0) base;
    abx fc "LOADK" (base + 1) (const_index (KInt mask));
    abc fc "LOADB" (base + 2) (if e.ekind = EIntFlag then 1 else 0) 0;
    abx fc "LOADK" (base + 3) (const_index (KStr e.ename));
    abx fc "CALLN" base 4;
    word fc (native "flag.of");
    if base <> d then abc fc "MOV" d base 0
  | (EnumOf e | EnumNamed e | EnumAll e) when enum_of (TEnum e) <> None ->
    ord_elt := Some (TEnum e);
    native_call (match b.bk with EnumOf _ -> "enum.of_t" | EnumNamed _ -> "enum.named_t" | _ -> "enum.all_t")
  | ParseInt -> one "PARSEI"
  | ParseIntBase -> native_call "int_base"
  | ParseFloat -> one "PARSEF"
  | FloatToInt -> one "F2I"
  | Abs -> one (if kind_of (arg 0).ty = KF then "ABSF" else "ABSI")
  | Round -> native_call "round"
  (* the int of a float inside a fixed-width conversion (Builtins.float_bits): whole, then wrapped *)
  | WrapFixed k when (match (arg 0).e with Call (Builtin { info = { bcall = CFunc ("snakehead::floor_bits" | "snakehead::ceil_bits" | "snakehead::trunc_bits" | "snakehead::round_bits"); _ }; _ }, _, _) -> true | _ -> false) ->
    let x = arg 0 in
    let name, y = match x.e with Call (Builtin { info = { bcall = CFunc n; _ }; _ }, [ y ], _) -> (n, y) | _ -> assert false in
    let whole = Semantic.Builtin_facts.(match name with
        | "snakehead::trunc_bits" -> call FloatToInt TInt x.loc [ y ]
        | "snakehead::round_bits" -> call Round TInt x.loc [ y ]
        | _ -> call_rt (runtime ~allocates:nothing ~fails:true (CFunc (if name = "snakehead::floor_bits" then "snakehead::math::floor" else "snakehead::math::ceil"))) TInt x.loc [ y ]) in
    builtin fc loc ty { b with bk = WrapFixed k } [ whole ] [ 0 ] d
  | WrapFixed I64 when (match (arg 0).e with Int _ -> true | _ -> false)   (* a literal of 64 bits: itself *)
                      || (fixed_width loc (arg 0).ty = None && not !Syntax.Int_mode.bigint) -> into fc (arg 0) d   (* an int is an i64 *)
  | WrapFixed k -> fixed_call fc loc (Option.get (fixed_width loc (TFixed k))) 11 (arg 0) None d
  | StoreFixed F32 -> native_call "fixed.f32"
  | StoreFixed _ -> into fc (arg 0) d
  | Ord -> native_call "ord"
  | Chr -> native_call "chr"
  | Append -> let rl = expr fc (arg 0) in let rx = expr fc (arg 1) in list_abc fc "LAPPEND" (elt_of loc (arg 0).ty) rl rx 0
  | Contains neg -> compare fc loc (if neg then A.NotIn else A.In) (arg 1) (arg 0) d
  | DictLit ->
    let key_kind = match base_ty ty with TDict (k, _) when base_ty k = TStr -> 1 | TDict (k, _) when kind_of k = KI -> 0
                                         | _ -> unsupported loc "a dict whose keys are not ints or strs in the VM" in
    let t = temp loc fc in
    (* C: the values' kind plus 1, so that the collector traces them by it *)
    let value_kind = match base_ty ty with TDict (_, v) -> list_kind v + 1 | _ -> 0 in
    (* as CPython makes it, where its entries move later depending on it (dict.hpp's display): up to
       15 items in a table sized for them (B: 2 or 4 more for one of 16 or 32 slots); more, in groups
       of 17, each after the first a dict of its own merged in *)
    let items = List.length args / 2 in
    let made t n = abc fc "NEWDICT" t (key_kind + if n < 6 || n > 15 then 0 else if n < 11 then 2 else 4) value_kind; typed fc loc t ty in
    let rec go t left = function
      | k :: v :: rest when left > 0 ->
        let saved = fc.top in
        let rk = expr fc k in
        let rv = expr fc v in
        abc fc "DSET" t rk rv;
        fc.top <- saved;
        go t (left - 1) rest
      | rest -> rest in
    made t items;
    let rec groups = function
      | [] -> ()
      | rest ->
        let saved = fc.top in
        let base = temps loc fc 2 in
        made (base + 1) (List.length rest / 2);
        let rest = go (base + 1) 17 rest in
        abc fc "MOV" base t 0;
        abx fc "CALLN" base 2;
        word fc (native "dict.update");
        fc.top <- saved;
        groups rest in
    groups (go t (if items <= 15 then items else 17) args);
    abc fc "MOV" d t 0
  | DictSet when List.nth_opt order 0 = Some 0 ->   (* a comprehension's: the key first *)
    let rd = expr fc (arg 0) in
    let k = reg_local fc (expr fc (arg 1)) (arg 1).ty loc in
    let rk = expr fc k in
    let rv = expr fc (arg 2) in
    abc fc "DSET" rd rk rv
  | DictSet -> let rv = expr fc (arg 2) in let rd = expr fc (arg 0) in let rk = expr fc (arg 1) in abc fc "DSET" rd rk rv
  | DelItem when base_ty (arg 0).ty = TByteArray -> bytes_native fc loc "b.erase" [ arg 0; arg 1 ] [ 0; 1 ] d
  | DelItem -> (
    let rd = expr fc (arg 0) in
    let rk = expr fc (arg 1) in
    match base_ty (arg 0).ty with
    | TDict _ -> key_there fc loc (arg 0).ty rd rk; abc fc "DDEL" rd rk 0
    | TList _ ->
      let base = temps loc fc 2 in
      abc fc "MOV" base rd 0;
      abc fc "MOV" (base + 1) rk 0;
      list_words fc (arg 0).ty base;
      abx fc "CALLN" base 2;
      word fc (native "list.erase")
    | t -> unsupported loc "del of a %s item in the VM" (ty_name t))
  | StrOf -> to_str fc (arg 0) d
  | ReprOf -> let e = shown_whole (arg 0) in let r = expr fc e in abc fc "REPR" d r 0; word fc (type_index loc e.ty)
  | StrSlice -> (
    let rs = expr fc (arg 0) in
    let base = temps loc fc 2 in
    into fc (arg 1) base;
    into fc (arg 2) (base + 1);
    match base_ty (arg 0).ty with
    | TStr -> abc fc "SLICE" d rs base
    | _ -> lslice fc loc (arg 0).ty d rs base)
  | AssertFail -> (
    let t = temp loc fc in
    abc fc "LOADB" t 0 0;
    match args with
    | [ m ] -> let r = expr fc m in abc fc "CHECK" t r 1
    | _ -> abc fc "CHECK" t 0 0)
  | DictView "$dict" -> native_call "view.dict"
  | DictView v when live_view ty && v.[0] <> '$' -> native_call "view.new"
  | DictView view -> (
    let r = expr fc (arg 0) in
    let view = if view.[0] = '$' then String.sub view 1 (String.length view - 1) else view in
    match view with
    | "keys" | "keys_view" -> abc fc "DKEYS" d r (dict_kind loc `Key (arg 0).ty)
    | "values" | "values_view" -> abc fc "DVALUES" d r (dict_kind loc `Value (arg 0).ty)
    | _ -> abc fc "DITEMS" d r 0; word fc (items_type loc (arg 0).ty))
  | Runtime when (match b.info.bcall with CFunc ("snakehead::min_by" | "snakehead::max_by") -> true | _ -> false) ->
    (* min(a, b, ..., key=f): as min([a, b, ...], key=f), the values first (C++'s order), then f *)
    let n = match b.info.bcall with CFunc "snakehead::min_by" -> "snakehead::list_min_by" | _ -> "snakehead::list_max_by" in
    let xs = List.tl args in
    let l = { (List.hd xs) with e = ListLit xs; ty = TList ty } in
    builtin fc loc ty { b with info = { b.info with bcall = CFunc n } } [ l; arg 0 ] [ 0; 1 ] d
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
  | Runtime when (match b.info.bcall with CFunc ("snakehead::sorted_less" | "snakehead::list_min_less" | "snakehead::list_max_less") | CMethod "sort_less" -> true | _ -> false) ->
    native_call (match b.info.bcall with
        | CFunc "snakehead::sorted_less" -> "sorted_less"
        | CFunc "snakehead::list_min_less" -> "min_less"
        | CFunc "snakehead::list_max_less" -> "max_less"
        | _ -> "list.sort_less")
  | Runtime when (match b.info.bcall with CFunc ("snakehead::log::emit" | "snakehead::log::emit_bound" | "snakehead::log::converted") -> true | _ -> false) ->
    (* a record's values, each followed by its type's index *)
    let what = match b.info.bcall with CFunc n -> String.sub n 16 (String.length n - 16) | _ -> "" in
    let fixed = match what with "emit" -> 7 | "emit_bound" -> 8 | _ -> 1 in
    let n = 2 * List.length args - fixed in
    let base = temps loc fc n in
    let next = ref base in
    let put x = into fc x !next; incr next in
    List.iteri (fun i (a : expr) ->
        put a;
        if i >= fixed then put { a with e = Int (Int64.of_int (type_index a.loc a.ty)); ty = TInt }) args;
    abx fc "CALLN" base n;
    word fc (native ("log." ^ what));
    if base <> d then abc fc "MOV" d base 0
  | Runtime when (match b.info.bcall with CFunc ("snakehead::log::same_function" | "snakehead::log::set_deliver") -> true | _ -> false) ->
    native_call (match b.info.bcall with CFunc n -> "log." ^ String.sub n 16 (String.length n - 16) | _ -> "")
  (* (a C library's module may call it: vm_natives.hpp makes a snakehead::fn of it) *)
  | Runtime when (match b.info.bcall with CFunc n -> not (List.mem n [ "snakehead::free_var"; "snakehead::at_exit"; "snakehead::py_contains"; "snakehead::py_remove"; "snakehead::py_index"; "snakehead::py_count"; "snakehead::threading::thread_start"; "snakehead::threading::at_end" ]) && Semantic.Stdmods.native_function n = None
                                                                 | CMethod n when args <> [] -> n = "sort" || (match base_ty (arg 0).ty with TList _ | TDict _ -> false | _ -> true)   (* (a function as an item) *)
                                                                 | _ -> true) && List.exists (fun (a : expr) -> match base_ty a.ty with TFunc _ -> true | _ -> false) args ->
    unsupported loc "a built-in taking a function (key=...) in the VM"
  | Runtime -> (
    match b.info.bcall with
    | CMethod name -> (
      let recv = (arg 0).ty in
      match (base_ty recv, name) with
      | (TBytes | TByteArray), n ->
        (* (a byte given as an int: its own native; extend() of a list of ints) *)
        let int_part = List.length args > 1 && base_ty (arg 1).ty = TInt in
        let n = match n with
          | ("find" | "index" | "count" | "contains") when int_part -> n ^ "_i"
          | "extend" when (match base_ty (arg 1).ty with TList _ -> true | _ -> false) -> "extend_ints"
          | n -> n in
        bytes_native fc loc ("b." ^ n) args order d
      | (TStr | TList _ | TTupleOf _), "slice" when List.length args = 4 ->
        (* xs[lo:hi:step]: an omitted bound (None) flagged *)
        let base = temps loc fc 5 in
        into fc (arg 0) base;
        let flags = ref 0 in
        List.iteri (fun i (x : expr) ->
            match x.e with
            | None_ -> flags := !flags lor (1 lsl i); abx fc "LOADI" (base + 1 + i) 32768
            | _ -> into fc x (base + 1 + i)) [ arg 1; arg 2 ];
        into fc (arg 3) (base + 3);
        abx fc "LOADI" (base + 4) (!flags + 32768);
        list_words fc recv base;
        abx fc "CALLN" base 5;
        word fc (native "slice3");
        if base <> d then abc fc "MOV" d base 0
      | TList _, (("set_slice" | "erase_slice") as n) ->
        (* xs[lo:hi(:step)] = ys (ys first, as CPython evaluates it) and del xs[lo:hi(:step)]: an
           omitted bound (None) flagged, as slice3's *)
        let set = n = "set_slice" in
        let bounds = List.filteri (fun i _ -> i >= 1 && i < (if set then List.length args - 1 else List.length args)) args in
        let base = temps loc fc 6 in
        if set then into fc (List.nth args (List.length args - 1)) (base + 4) else abc fc "LOADNIL" (base + 4) 0 0;
        into fc (arg 0) base;
        let flags = ref 0 in
        List.iteri (fun i (x : expr) ->
            if i < 2 then
              match x.e with
              | None_ -> flags := !flags lor (1 lsl i); abx fc "LOADI" (base + 1 + i) 32768
              | _ -> into fc x (base + 1 + i)) bounds;
        (match bounds with [ _; _; st ] -> into fc st (base + 3) | _ -> abx fc "LOADI" (base + 3) (1 + 32768));
        abx fc "LOADI" (base + 5) (!flags + 32768);
        list_words fc recv base;
        if set then list_words fc (List.nth args (List.length args - 1)).ty (base + 4);
        abx fc "CALLN" base 6;
        word fc (native ("list." ^ n));
        if base <> d then abc fc "MOV" d base 0
      | TStr, (("find" | "rfind" | "count" | "startswith" | "endswith" | "index" | "rindex") as n) when List.length args > 2 ->
        (* s.find(x, start[, end]): an omitted or None bound flagged (bit 0 start, bit 1 end) *)
        let base = temps loc fc 5 in
        into fc (arg 0) base;
        into fc (arg 1) (base + 1);
        let flags = ref 0 in
        List.iteri (fun i (x : expr option) ->
            match x with
            | None | Some { e = None_; _ } -> flags := !flags lor (1 lsl i); abx fc "LOADI" (base + 2 + i) 32768
            | Some x when base_ty x.ty = TInt -> into fc x (base + 2 + i)
            | Some _ -> unsupported loc "an optional bound of str.%s in the VM" n) [ Some (arg 2); List.nth_opt args 3 ];
        abx fc "LOADI" (base + 4) (!flags + 32768);
        abx fc "CALLN" base 5;
        word fc (native ("str." ^ n ^ "_at"));
        if base <> d then abc fc "MOV" d base 0
      | TStr, ("partition" | "rpartition") when List.length args = 2 ->
        builtin fc loc ty b (args @ [ { (arg 1) with e = Int (Int64.of_int (type_index loc ty)); ty = TInt } ]) (full_order 2 order @ [ 2 ]) d
      | TStr, (("startswith_any" | "endswith_any") as n) when List.length args = 2 ->
        (* s.startswith((a, b)): the tuple's items counted for the native *)
        let k = match base_ty (arg 1).ty with TTuple ts -> List.length ts | _ -> unsupported loc "%s of this in the VM" n in
        builtin fc loc ty b (args @ [ { (arg 1) with e = Int (Int64.of_int k); ty = TInt } ]) (full_order 2 order @ [ 2 ]) d
      | TStr, n -> native_call ("str." ^ (if String.length n > 1 && n.[String.length n - 1] = '_' then String.sub n 0 (String.length n - 1) else n))
      | TList t, "sort" -> native_call ("list.sort" ^ suffix t)
      | (TList _ | TTupleOf _), "slice" when List.length args = 3 ->
        let rl = expr fc (arg 0) in
        let base = temps loc fc 2 in
        into fc (arg 1) base;
        into fc (arg 2) (base + 1);
        lslice fc loc (arg 0).ty d rl base
      | TDictView _, "list" -> native_call "list.copy"
      | TList _, "list" when (match (arg 0).e with Call (Builtin { bk = DictView _; _ }, _, _) -> true | _ -> false) -> into fc (arg 0) d
      | TDict _, ("keys" | "keys_view" | "values" | "values_view" | "items" | "items_view") when live_view ty -> native_call "view.new"
      | (TList _ | TTupleOf _), ("index" | "count" | "remove") when List.length args = 2 ->
        lfind fc loc (match name with "index" -> 0 | "count" -> 1 | _ -> 2) args order d
      | TList _, n -> native_call ("list." ^ n)
      | TDict (_, v), ("get_or_none" | "get") when List.length args = 2 && union_boxes v
                                                 && not (Hir.equal_ty (base_ty ty) (base_ty v)) ->
        (* an int | None (an Any word), a tuple | None (a tuple of Anys): the value found boxed, else None *)
        ord_elt := Some v;
        native_call "dict.get_t"
      | TDict _, ("get_or_none" | "get") -> native_call "dict.get"
      | TDict (_, v), "pop_or_none" when union_boxes v && not (Hir.equal_ty (base_ty ty) (base_ty v)) ->
        ord_elt := Some v;
        native_call "dict.pop_t"
      | TDict _, "pop_or_none" -> native_call "dict.pop_none"
      | TDict _, ("keys" | "keys_view") -> let r = expr fc (arg 0) in abc fc "DKEYS" d r (dict_kind loc `Key (arg 0).ty)
      | TDict _, ("values" | "values_view") -> let r = expr fc (arg 0) in abc fc "DVALUES" d r (dict_kind loc `Value (arg 0).ty)
      | TDict _, ("items" | "items_view") -> let r = expr fc (arg 0) in abc fc "DITEMS" d r 0; word fc (items_type loc (arg 0).ty)
      | TDict _, "pop" when List.length args = 2 ->
        let base = window fc loc args order in
        key_there fc loc (arg 0).ty base (base + 1);
        abx fc "CALLN" base 2;
        word fc (native "dict.pop");
        if base <> d then abc fc "MOV" d base 0
      | TDict _, "popitem" ->
        let base = temps loc fc 2 in
        into fc (arg 0) base;
        abx fc "LOADI" (base + 1) (type_index loc ty + 32768);
        abx fc "CALLN" base 2;
        word fc (native "dict.popitem");
        if base <> d then abc fc "MOV" d base 0
      | TDict _, n -> native_call ("dict." ^ n)
      | t, n -> unsupported loc "the method %s of %s in the VM" n (ty_name t))
    | CFunc n when Semantic.Effects.exception_texts { e = Call (Builtin b, args, order); ty; loc } <> []
                   || !Semantic.Hold.unseen_classes && Semantic.Effects.is_exception_text b.info.bcall ->
      native_call (match b.info.bcall with
          | CFunc ("snakehead::exception_str" | "snakehead::exception_str_or_none") -> "exc.own_str"
          | _ -> "exc.own_repr")
    (* those that are a native whatever their arguments (natives.def) *)
    | CFunc n when Natives.of_function n <> None -> native_call (Option.get (Natives.of_function n))
    | CFunc "snakehead::Int" -> into fc (arg 0) d
    | CFunc "snakehead::abs_int" -> one "ABSI"
    | CFunc n when String.starts_with ~prefix:"snakehead::math::" n
                   && Natives.known ("math." ^ String.sub n 17 (String.length n - 17))
                   && (let sg = match List.assoc_opt (String.sub n 17 (String.length n - 17)) math_sigs with Some sg -> sg | None -> "" in
                       String.length sg = List.length args
                       && List.for_all2 (fun c (x : expr) -> (c = 'f' && base_ty x.ty = TFloat) || (c = 'i' && base_ty x.ty = TInt))
                            (List.init (String.length sg) (String.get sg)) args) ->
      native_call ("math." ^ String.sub n 17 (String.length n - 17))
    | CFunc n when String.starts_with ~prefix:"snakehead::re::" n -> native_call ("re." ^ String.sub n 15 (String.length n - 15))
    (* a standard module over a C library: its natives are in a shvm built with it ("zlib:crc32") *)
    | CFunc n when Semantic.Stdmods.native_function n <> None ->
      let m, f = Option.get (Semantic.Stdmods.native_function n) in
      let base = window fc loc args order in
      abx fc "CALLN" base (List.length args);
      word fc (native (m ^ ":" ^ f));
      if base <> d then abc fc "MOV" d base 0
    | CFunc n when String.starts_with ~prefix:Semantic.Array_check.prefix n -> (
      (* an array's operation: its native, a constructor's typecode first *)
      let k = String.length Semantic.Array_check.prefix in
      let n = String.sub n k (String.length n - k) in
      match String.index_opt n '<' with
      | None -> bytes_native fc loc ("arr." ^ n) args order d
      | Some i ->
        let code = Char.code n.[String.index n '\'' + 1] in
        bytes_native fc loc ("arr." ^ String.sub n 0 i) ({ e = Int (Int64.of_int code); ty = TInt; loc } :: args) [] d)
    | CFunc n when String.starts_with ~prefix:"snakehead::unicode_error_" n -> native_call ("ue." ^ String.sub n 25 (String.length n - 25))
    | CFunc n when String.starts_with ~prefix:"snakehead::os_error_" n -> native_call ("ose." ^ String.sub n 20 (String.length n - 20))
    (* the operations of cdata that stdlib/ uses with its own C functions *)
    | CFunc n when String.starts_with ~prefix:("snakehead::ffi::Destructor{&" ^ system_wrapper) n ->
      (* (the wrapper's name: the function's and a _) *)
      let k = String.length ("snakehead::ffi::Destructor{&" ^ system_wrapper) in
      native_call ("sys:$gc_" ^ String.sub n k (String.index_from n k '}' - 1 - k))
    | CFunc n when String.starts_with ~prefix:"snakehead::ffi::" n -> unsupported loc "snakehead.ffi in the VM"
    (* (a program without threads has no other that could have the file) *)
    | CFunc ("snakehead::threading::claim" | "snakehead::threading::claim_now" | "snakehead::threading::unclaim" | "snakehead::threading::unclaim_now" as n) when !Syntax.Threads.on ->
      native_call ("threading." ^ String.sub n 22 (String.length n - 22))
    | CFunc ("snakehead::threading::claim" | "snakehead::threading::claim_now") -> abc fc "LOADB" d 1 0
    | CFunc ("snakehead::threading::unclaim" | "snakehead::threading::unclaim_now") -> ()
    | CFunc n when String.starts_with ~prefix:"snakehead::bytes::" n || String.starts_with ~prefix:"snakehead::bytearray::" n ->
      native_call (String.sub n 11 (String.length n - 11) |> String.split_on_char ':' |> List.filter (( <> ) "") |> String.concat ".")
    | CFunc "snakehead::frozenset_isdisjoint" ->
      builtin fc loc ty { b with info = { b.info with bcall = CMethod "isdisjoint" } } args order d
    (* a TypedDict's keys (its "<keys>" list) *)
    (* ~ of a Flag (its members' bits; an IntFlag's up to its highest bit) and len() of one (its bits) *)
    | CFunc "enum_invert_" when List.length args = 1 ->
      let en = match (arg 0).ty with TEnum en -> en | t -> unsupported loc "~ of a %s in the VM" (ty_name t) in
      let mask = List.fold_left (fun acc (_, v) -> match v with EInt k -> Int64.logor acc k | EStr _ -> acc) 0L en.members in
      let base = temps loc fc 3 in
      into fc (arg 0) base;
      abx fc "LOADK" (base + 1) (const_index (KInt mask));
      abc fc "LOADB" (base + 2) (if en.ekind = EIntFlag then 1 else 0) 0;
      abx fc "CALLN" base 3;
      word fc (native "flag.invert");
      if base <> d then abc fc "MOV" d base 0
    | CFunc "enum_name_or_none_" -> ord_elt := Some (arg 0).ty; native_call "flag.name_t"
    | CFunc "enum_value_members_" ->
      (* the members of one bit a Flag value has, in definition order *)
      let e = match (arg 0).ty with TEnum e -> e | t -> unsupported loc "the members of a %s in the VM" (ty_name t) in
      let base = temps loc fc 2 in
      into fc (arg 0) base;
      flag_members fc loc e (base + 1);
      abx fc "CALLN" base 2;
      word fc (native "flag.members");
      if base <> d then abc fc "MOV" d base 0
    | CFunc "snakehead::tuple_index" when List.length args = 2 ->
      (* t[i] of a tuple of one item type, i known when it runs: its length a third argument *)
      let k = match base_ty (arg 0).ty with TTuple ts -> List.length ts | _ -> unsupported loc "this tuple's index in the VM" in
      builtin fc loc ty b (args @ [ { (arg 1) with e = Int (Int64.of_int k); ty = TInt } ]) (full_order 2 order @ [ 2 ]) d
    | CFunc "snakehead::tuple_index" -> native_call "tuple.at"
    (* (a table that dynamic code has too: made and read there) *)
    | CFunc "snakehead::str_maketrans" when is_adict ty ->
      into fc (Semantic.Builtin_facts.call (Dyn "callmethod:maketrans") TAny loc (any_box { (arg 0) with e = Str ""; ty = TStr } :: List.map any_box args)) d
    | CFunc "snakehead::str_translate" when is_adict (arg 1).ty ->
      into fc (dyn_to loc TStr (Semantic.Builtin_facts.call (Dyn "callmethod:translate") TAny loc [ any_box (arg 0); any_box (arg 1) ])) d
    | CFunc "snakehead::str_maketrans" when base_ty (arg 0).ty = TStr -> native_call "str.maketrans"
    | CFunc "snakehead::str_maketrans" when List.length args = 1 ->
      (* maketrans(d): the result's values kept as d's are (its list kind) *)
      let k = match base_ty (arg 0).ty with TDict (_, v) -> list_kind v | _ -> unsupported loc "maketrans of this in the VM" in
      builtin fc loc ty b (args @ [ { (arg 0) with e = Int (Int64.of_int k); ty = TInt } ]) [ 0; 1 ] d
    | CFunc "snakehead::str_maketrans" -> native_call "str.maketrans_d"
    | CFunc "snakehead::str_translate" when List.length args = 2 ->
      let vk = match base_ty (arg 1).ty with TDict (_, v) -> (match base_ty v with TInt -> 0 | TStr -> 1 | _ -> 2) | _ -> 2 in
      builtin fc loc ty b (args @ [ { (arg 0) with e = Int (Int64.of_int vk); ty = TInt } ]) (full_order 2 order @ [ 2 ]) d
    | CFunc "snakehead::str_translate" -> native_call "str.translate"
    (* a closure's read of a local assigned after it was made: its flag tested (NameError), then the cell's value *)
    | CFunc "snakehead::module_var" ->
      (* another module's variable: its flag, its name and the module's *)
      let base = temps loc fc 3 in
      List.iteri (fun i k -> into fc (arg k) (base + i)) [ 1; 2; 3 ];
      abx fc "CALLN" base 3;
      word fc (native "module_var");
      into fc (arg 0) d
    | CFunc "snakehead::int_text" -> into fc (arg 0) d   (* the VM makes each piece's text in its turn *)
    | CFunc "snakehead::free_var" ->
      let base = temps loc fc 3 in
      into fc (arg 1) base;
      into fc (arg 2) (base + 1);
      (match List.nth_opt args 3 with Some g -> into fc g (base + 2) | None -> abc fc "LOADB" (base + 2) 0 0);
      abx fc "CALLN" base 3;
      word fc (native "free_var");
      into fc (arg 0) d
    (* tracebacks (SPEC.md 4.2): the shared runtime's entries, which the VM adds as frames pass *)
    | CFunc "snakehead::id_of" when List.length args = 1 && kind_of (arg 0).ty = KR -> native_call "id"
    | CFunc "snakehead::unreachable" -> ()
    | CFunc "snakehead::hash_u64" -> hash_of fc loc (arg 0) TInt d
    (* a u64 in a container's operations: an int, compared by its value *)
    | CFunc "snakehead::contains_u64" -> builtin fc loc ty { bk = Contains false; info = { b.info with bcall = CForm } } args order d
    | CFunc "snakehead::delitem_u64" -> builtin fc loc ty { bk = DelItem; info = { b.info with bcall = CForm } } args order d
    | CFunc n when String.starts_with ~prefix:"snakehead::" n && String.ends_with ~suffix:"_u64" n
                   && List.mem (String.sub n 11 (String.length n - 15)) [ "remove"; "index"; "count"; "get"; "pop"; "discard" ] ->
      builtin fc loc ty { b with info = { b.info with bcall = CMethod (String.sub n 11 (String.length n - 15)) } } args order d
    (* a u64 is an int in the VM: its true division is an int's *)
    | CFunc ("snakehead::truediv_u64" | "snakehead::truediv_u64_int" | "snakehead::truediv_int_u64") ->
      let ra = expr fc (arg 0) in
      let rb = expr fc (arg 1) in
      abc fc "DIVI" d ra rb
    | CFunc (("snakehead::min_of" | "snakehead::max_of") as n) when List.length args >= 2 ->
      (* min(a, b, c, ...): its arguments, then folded pairwise, left to right (the first extreme
         wins, as CPython's) *)
      let nm = (if n = "snakehead::min_of" then "min2" else "max2") ^ suffix ty in
      if not (Natives.known nm) then unsupported loc "min()/max() of these in the VM";
      (* (of lists or tuples: compared in order, by their type, the type index a third argument) *)
      let typed = String.ends_with ~suffix:"_t" nm in
      let k = List.length args in
      let base = temps loc fc k in
      let arr = Array.of_list args in
      List.iter (fun i -> into fc arr.(i) (base + i)) (full_order k order);
      let w = temps loc fc 3 in
      abc fc "MOV" w base 0;
      for i = 1 to k - 1 do
        abc fc "MOV" (w + 1) (base + i) 0;
        if typed then abx fc "LOADI" (w + 2) (type_index loc ty + 32768);
        abx fc "CALLN" w (if typed then 3 else 2);
        word fc (native nm)
      done;
      if w <> d then abc fc "MOV" d w 0
    | CFunc n when String.starts_with ~prefix:"snakehead::min_of<" n -> native_call ("min2" ^ suffix ty)
    | CFunc n when String.starts_with ~prefix:"snakehead::max_of<" n -> native_call ("max2" ^ suffix ty)
    | CFunc "snakehead::type_attr_name" when (match (arg 0).e with TypeOf x -> (match type_ty x.ty with TInt | TFloat | TBool | TStr | TNone -> true | _ -> false) | _ -> false) ->
      (* type(x).__name__ of a value whose type is known *)
      (match (arg 0).e with
       | TypeOf x -> abx fc "LOADK" d (const_index (KStr (py_name x.ty)))
       | _ -> assert false)
    | CFunc "snakehead::type_attr_name" when (match (arg 0).e with TypeOf x -> (match base_ty x.ty with TClass _ | TOptional (TClass _) -> true | _ -> false) | _ -> false) ->
      (* type(x).__name__ of an object: its class's name *)
      (match (arg 0).e with
       | TypeOf x ->
         let base = window fc loc [ x ] [ 0 ] in
         abx fc "CALLN" base 1;
         word fc (native "type.name");
         if base <> d then abc fc "MOV" d base 0
       | _ -> assert false)
    | CFunc "snakehead::type_attr_name" -> native_call "tdesc.name"
    | CFunc ("snakehead::any_is" | "snakehead::same_object") ->
      (* x is obj of an Any (one word) and an object or None: the same word *)
      let ra = expr fc (arg 0) in
      let rb = expr fc (arg 1) in
      abc fc "IS" d ra rb
    | CFunc "snakehead::exception_str" -> one "EXCSTR"
    | CFunc "snakehead::py_contains" -> compare fc loc A.In (arg 1) (arg 0) d
    | CFunc ("snakehead::py_index" | "snakehead::py_count" | "snakehead::py_remove" as n) ->
      lfind fc loc (match n with "snakehead::py_index" -> 0 | "snakehead::py_count" -> 1 | _ -> 2) args order d
    | CFunc "snakehead::iter_view" when dict_walked (arg 0) <> None ->
      (* a view of a typed dict, made here: the dict walked by position, live as CPython's *)
      let dct, mode = Option.get (dict_walked (arg 0)) in
      dict_iterator fc loc "dictiter" dct mode (match base_ty ty with TIter t -> resolve t | t -> t) d
    | CFunc "snakehead::iter_view" ->
      (* a dict view (a list of its keys, values or items) walked *)
      let t = match base_ty ty with TIter t -> resolve t | t -> t in
      let link = !request_iter loc "iter" [ TList t ] [ false ] t in
      let base = window fc loc args order in
      abc fc "CALL" base 1 0;
      word fc (funcref link);
      if base <> d then abc fc "MOV" d base 0
    | CFunc n when String.starts_with ~prefix:"std::get<" n && (match base_ty (arg 0).ty with TTuple _ -> true | _ -> false) ->
      let k = int_of_string (String.sub n 9 (String.length n - 10)) in
      let r = expr fc (arg 0) in
      abc fc "TGET" d r k
    (* exceptions' args, kept as the C++ path keeps them (a tuple of the shared runtime's Anys) *)
    | CFunc n when String.starts_with ~prefix:"snakehead::overload_member<" n && union_ok (arg 0).ty ->
      (* an overloaded function's result (its union) as the overload chosen gives it: UNBOX's check *)
      union_member fc loc (arg 0) ty d
    | CFunc "snakehead::overload_not_none" ->
      (* its object where the implementation's result may be None: narrowed (None a TypeError) *)
      into fc (Semantic.Builtin_facts.call (Narrow ty) ty loc [ arg 0 ]) d
    | CFunc "as_tuple_" -> (
      (* a NamedTuple's fields as a tuple *)
      match (arg 0).ty with
      | TClass c ->
        let ro = expr fc (arg 0) in
        let fs = (generic_of c).fields in
        let n = List.length fs in
        let base = temps loc fc (max n 1) in
        List.iteri (fun i (f : field) -> abc fc "GETF" (base + i) ro (field_index loc c f.fname); set fc (base + i) f.fty) fs;
        abc fc "NEWTUP" d base n;
        word fc (tuple_type loc ty)
      | t -> unsupported loc "as_tuple_ of a %s in the VM" (ty_name t))
    | CFunc ("snakehead::sum" | "snakehead::sum_list" | "snakehead::list_sum" | "snakehead::list_fsum") -> native_call ("sum" ^ suffix (match base_ty (arg 0).ty with TList t -> t | t -> t))
    | CFunc (("snakehead::min" | "snakehead::max" | "snakehead::list_min" | "snakehead::list_max") as n) when List.length args = 1 ->
      native_call ((if n = "snakehead::min" || n = "snakehead::list_min" then "min" else "max") ^ suffix (match base_ty (arg 0).ty with TList t -> t | t -> t))
    | CFunc (("snakehead::list_min_or" | "snakehead::list_max_or") as n) when List.length args = 2 ->
      native_call ((if n = "snakehead::list_min_or" then "min_or" else "max_or") ^ suffix (match base_ty (arg 0).ty with TList t -> t | t -> t))
    | CFunc (("snakehead::min" | "snakehead::max") as n) when List.length args = 2 ->
      native_call ((if n = "snakehead::min" then "min2" else "max2") ^ suffix ty)
    | CFunc ("snakehead::sorted" | "snakehead::sorted_list") ->
      native_call ("sorted" ^ suffix (match base_ty (arg 0).ty with TList t -> t | t -> t))
    | CFunc n when String.starts_with ~prefix:"snakehead::exception_with<" n -> (
      (* a built-in exception made from its arguments, ValueError("bad") *)
      match base_ty ty with TClass c -> ctor fc loc c args order d | _ -> unsupported loc "this exception in the VM")
    | CFunc n -> unsupported loc "the runtime function %s in the VM" n
    | CForm -> unsupported loc "the built-in %s in the VM" (bk_name b.bk))
  | GenOp "copy" -> native_call "gen.copy"
  | GenOp o -> (
    let g = expr fc (arg 0) in
    let base = temps loc fc 2 in
    let sent = temp loc fc in
    let resume mode = abc fc "RESUME" base g sent; word fc mode in
    (match o with
     | "next" when yields_any (arg 0) -> abc fc "MOV" base g 0; abc fc "DYN" base base 1; word fc (List.assoc "next" dyn_ops)
     | "next" -> abc fc "LOADNIL" sent 0 0; resume 0
     | "next_or" ->
       (* the default is evaluated first, as any argument *)
       let dflt = temp loc fc in
       into fc (arg 1) dflt;
       abc fc "LOADNIL" sent 0 0;
       resume (if yields_any (arg 0) then 6 else 1);
       let j = jump fc "JF" (base + 1) in
       abc fc "MOV" base dflt 0;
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
  | IterOp op ->
    (* a generator the compiler writes (iter_generator), called with the arguments *)
    (* the generators it reads that it owns (closed with it), not one held elsewhere (borrowed) *)
    let owned = List.map (fun (a : expr) ->
        match a.e, base_ty a.ty with
        | Call (Builtin { bk = IterOp "borrow"; _ }, _, _), _ -> false
        | _, (TIter _ | TGen _) -> Semantic.Let_go.made a
        | _ -> false) args in
    (* (reversed() of a list: its length now, the second argument) *)
    let rev_list = op = "reversed" && (match args with [ a ] -> (match base_ty a.ty with TList _ -> true | _ -> false) | _ -> false) in
    (* iter() of a typed dict or a view of one: walked by position, as a for loop's *)
    let walked = if op = "iter" then (match args with [ a ] -> dict_walked a | _ -> None) else None in
    (match walked with
    | Some (dct, mode) -> dict_iterator fc loc "dictiter" dct mode (match base_ty ty with TIter t -> resolve t | t -> t) d
    | None ->
    let link = !request_iter loc op (List.map (fun (a : expr) -> resolve a.ty) args @ (if rev_list then [ TInt ] else []))
        (owned @ (if rev_list then [ false ] else [])) (match base_ty ty with TIter t -> resolve t | t -> t) in
    let base = if rev_list then (let b = temps loc fc 2 in into fc (arg 0) b; abc fc "LLEN" (b + 1) b 0; b) else window fc loc args order in
    abc fc "CALL" base (List.length args + (if rev_list then 1 else 0)) 0;
    word fc (funcref link);
    if base <> d then abc fc "MOV" d base 0)
  | RangeLast -> native_call "range_last"
  | DivMod t ->
    (* divmod(a, b): (a // b, a % b), each operand evaluated once *)
    let ra = expr fc (arg 0) and rb = expr fc (arg 1) in
    let base = temps loc fc 2 in
    if kind_of t = KF then begin
      let fa = if kind_of (arg 0).ty = KI then (let x = temp loc fc in abc fc "I2F" x ra 0; x) else ra in
      let fb = if kind_of (arg 1).ty = KI then (let x = temp loc fc in abc fc "I2F" x rb 0; x) else rb in
      let w = temps loc fc 2 in
      abc fc "MOV" w fa 0; abc fc "MOV" (w + 1) fb 0;
      abx fc "CALLN" w 2; word fc (native "divmod_f");
      abc fc "MOV" base w 0;
      abc fc "MODF" (base + 1) fa fb
    end else begin
      abc fc "FDIVI" base ra rb;
      abc fc "MODI" (base + 1) ra rb
    end;
    abc fc "NEWTUP" d base 2;
    word fc (tuple_type loc ty)
  | Reflect (("vars" | "hasattr" | "getattr" | "getattr_or" | "setattr" | "set") as n, _) ->
    native_call ("reflect." ^ n)
  | Reflect (("fields" | "fields_of" | "dc_fields" | "dc_fields_of") as n, _) ->
    (* a new list of reflect.FieldInfo or dataclasses.Field records: their class, and which *)
    reflect_records := true;
    let rc = if n = "fields" || n = "fields_of" then Semantic.Reflect_types.field_info else Semantic.Reflect_types.dc_field in
    let mode = match n with "fields" -> 0 | "fields_of" -> 1 | "dc_fields" -> 2 | _ -> 3 in
    let w = temps loc fc 3 in
    into fc (arg 0) w;
    abx fc "LOADI" (w + 1) (classref rc + 32768);
    abx fc "LOADI" (w + 2) (mode + 32768);
    abx fc "CALLN" w 3; word fc (native "reflect.fields");
    if w <> d then abc fc "MOV" d w 0
  | Reflect ((("get_list" | "get_dict") as n), Some t) ->
    (* the object, the name and the container's text (what the field's declared type is compared
       with, and the error's) *)
    let t = resolve t in
    let w = temps loc fc 3 in
    List.iteri (fun i a -> into fc a (w + i)) args;
    abx fc "LOADK" (w + 2) (const_index (KStr (ty_name t)));
    abx fc "CALLN" w 3; word fc (native ("reflect." ^ n));
    if w <> d then abc fc "MOV" d w 0
  | Reflect ((("tag" | "tags" | "get" | "get_optional") as n), Some t) ->
    (* the record (or the object and the name), T's type, and what reflect.get() wants (its
       Kind's position, a fixed width, None allowed); an Any converted to the result's type,
       or (tags) a list of T *)
    let t = resolve t in
    let wants = match base_ty t with TFixed k -> (Semantic.Reflect_types.kind_index "FIXED", (match k with I8 -> 0 | I16 -> 1 | I32 -> 2 | I64 -> 3 | U8 -> 4 | U16 -> 5 | U32 -> 6 | U64 -> 7 | F32 -> 8 | F64 -> 9)) | _ -> (let n, _, _ = reflect_kind t in n, 255) in
    let nargs = List.length args in
    let w = temps loc fc (nargs + 4) in
    List.iteri (fun i a -> into fc a (w + i)) args;
    abx fc "LOADI" (w + nargs) (type_index loc t + 32768);
    abx fc "LOADI" (w + nargs + 1) (fst wants + 32768);
    abx fc "LOADI" (w + nargs + 2) (snd wants + 32768);
    abx fc "LOADI" (w + nargs + 3) ((if n = "tags" then list_kind t else if n = "get_optional" then 1 else 0) + 32768);
    abx fc "CALLN" w (nargs + 4); word fc (native ("reflect." ^ n));
    (match n, base_ty ty with
     | "tags", _ | _, TAny -> if w <> d then abc fc "MOV" d w 0
     | _ when union_ok ty -> if w <> d then abc fc "MOV" d w 0
     | _ -> abc fc "DYNTO" d w 0; word fc (type_index loc ty))
  | RandomSeed -> native_call "random.seed"
  | RandomRandom -> native_call "random.random"
  | ThirdPartyNotices -> native_call "third_party_notices"
  | Hash (TVar _) when (match base_ty (arg 0).ty with TClass _ -> true | _ -> false) ->
    (* a type parameter that stands for a class here: its __hash__, -1 made -2 *)
    let c = match base_ty (arg 0).ty with TClass c -> c | _ -> assert false in
    let h = { e = Call (Method (Option.get (find_method c "__hash__")), [ arg 0 ], [ 0 ]); ty = TInt; loc } in
    into fc Semantic.Builtin_facts.(call_rt (runtime ~allocates:nothing (CFunc "snakehead::hash_result")) TInt loc [ h ]) d
  | Hash t -> hash_of fc loc (arg 0) t d
  | RoundDigits t when kind_of t = KF -> native_call "round_f_digits"
  | RoundDigits t when kind_of t = KI -> native_call "round_i_digits"
  | PowMod -> native_call "pow_mod"
  | DictMerge when not (is_adict ty) -> native_call "dict.merge"
  | k -> unsupported loc "the built-in %s in the VM" (bk_name k)

(* -- statements ------------------------------------------------------------------------ *)

and stmts fc ss = List.iter (stmt fc) ss

and assign fc loc (v : var) (e : expr) =
  match v.vglobal with
  | None when v.boxed -> let r = expr fc e in abc fc "SETF" (reg_of loc fc v) 0 r
  | None -> into fc e (reg_of loc fc v)
  | Some _ -> let r = expr fc e in abx fc "SETG" r (global_index loc v)

(* register r's value stored into variable v (a register, a captured variable's cell, a global) *)
and store_reg fc loc (v : var) r =
  match v.vglobal with
  | None when v.boxed -> abc fc "SETF" (reg_of loc fc v) 0 r
  | None -> if reg_of loc fc v <> r then abc fc "MOV" (reg_of loc fc v) r 0
  | Some _ -> abx fc "SETG" r (global_index loc v)

(* The value that `place op= v` stores back, into r: cur (in register t) is what was read of it. A
   set's, a list's, a dict's and a bytearray's own in-place operator changes the object read, which
   is stored back, as CPython's, even where v changes the place. *)
(* x op= v that changes the set, list or dict x is, by the natives of set_inplace and list_inplace *)
and changed_in_place (t : ty) op =
  match t, base_ty t, op with
  | TSet _, _, _ | _, TList _, (A.Add | A.Mult) -> true
  | _, TDict (k, v), A.BitOr -> dict_typed k v
  | _ -> false

and aug_value fc loc op (cur : expr) v t r =
  match cur.ty, base_ty cur.ty, op with
  | TDict _, _, A.BitOr when is_adict cur.ty -> into fc (Semantic.Builtin_facts.call (Dyn "ior") cur.ty loc [ cur; v ]) r
  | TSet _, _, _ -> set_inplace fc loc op cur v; abc fc "MOV" r t 0
  | _, TList _, (A.Add | A.Mult) -> list_inplace fc loc op cur v; abc fc "MOV" r t 0
  | _, TDict (k, x), A.BitOr when dict_typed k x -> list_inplace fc loc op cur v; abc fc "MOV" r t 0
  | _, (TByteArray | TArray _), (A.Add | A.Mult) -> bytes_native fc loc (raw_native cur.ty (if op = A.Add then "iadd" else "imul")) [ cur; v ] [ 0; 1 ] r
  | _ -> into fc { e = Arith (op, cur, v); ty = cur.ty; loc } r

and stmt fc (s : stmt) =
  let loc = s.sloc in
  let around = fc.place in
  fc.place <- loc;
  at_line fc loc;
  let saved = fc.top in
  (match s.s with
   | Assign (v, e) -> assign fc loc v e
   | AugLocal (v, o, e) when (v.vglobal <> None || v.boxed) && changed_in_place v.vty o ->
     (* read once, and the same object stored back, as CPython: code of the program (an __eq__) may
        give the variable another meanwhile *)
     let t = temp loc fc in
     into fc { e = Local v; ty = v.vty; loc } t;
     let cur = reg_local fc t v.vty loc in
     (match v.vty with TSet _ -> set_inplace fc loc o cur e | _ -> list_inplace fc loc o cur e);
     assign fc loc v cur
   | AugLocal (v, o, e) when (match v.vty with TSet _ -> true | _ -> false) -> set_inplace fc loc o { e = Local v; ty = v.vty; loc } e
   | AugLocal (v, ((A.Add | A.Mult) as o), e) when base_ty v.vty = TByteArray ->
     (* b += x, b *= n: the bytearray itself changed (an alias sees it) *)
     assign fc loc v (Semantic.Builtin_facts.(call_rt (runtime ~allocates:(Some "grows a bytearray, which can allocate") (CMethod (if o = A.Add then "iadd" else "imul")))) TByteArray loc
                        [ { e = Local v; ty = v.vty; loc }; e ])
   | AugLocal (v, ((A.Add | A.Mult) as o), e) when (match base_ty v.vty with TArray _ -> true | _ -> false) ->
     let r = temp loc fc in
     aug_value fc loc o { e = Local v; ty = v.vty; loc } e r r;
     assign fc loc v (reg_local fc r v.vty loc)
   | AugLocal (v, ((A.Add | A.Mult) as o), e) when (match base_ty v.vty with TList _ -> true | _ -> false) ->
     list_inplace fc loc o { e = Local v; ty = v.vty; loc } e
   | AugLocal (v, (A.BitOr as o), e) when (match v.vty with TDict (k, x) -> dict_typed k x | _ -> false) ->
     list_inplace fc loc o { e = Local v; ty = v.vty; loc } e
   | AugLocal (v, A.BitOr, e) when is_adict v.vty ->
     assign fc loc v (Semantic.Builtin_facts.call (Dyn "ior") v.vty loc [ { e = Local v; ty = v.vty; loc }; e ])
   | AugLocal (v, o, e) -> assign fc loc v { e = Arith (o, { e = Local v; ty = v.vty; loc }, e); ty = v.vty; loc }
   | SetField (o, c, f, v) when host_field_owner c f <> None ->
     (* (the value, then the object: CPython's order) *)
     let c = Option.get (host_field_owner c f) in
     host_field loc c f;
     let base = temps loc fc 2 in
     into fc v (base + 1);
     into fc o base;
     abx fc "CALLN" base 2;
     word fc (native (host_native (Host_glue.Set (c, f))))
   | AugField (o, c, f, op, v) when host_field_owner c f <> None ->
     let c = Option.get (host_field_owner c f) in
     host_field loc c f;
     let ro = expr fc o in
     let o' = reg_local fc ro o.ty loc in
     stmt fc { s with s = SetField (o', c, f, { e = Arith (op, { e = Field (o', c, f); ty = f.fty; loc }, v); ty = f.fty; loc }) }
   | SetField (o, c, f, v) when fst (field_cls_opt loc c o) = None ->
     attr_native fc loc "attr.set" [ o; { e = Str f.fname; ty = TStr; loc }; v ] [ 2; 0; 1 ] (temp loc fc)
   | SetField (o, c, f, v) ->
     let c, o = field_cls loc c o in
     taken_for fc c o;
     let rv = expr fc v in
     let ro = expr fc o in
     abc fc (setf_op c) ro (field_index loc c f.fname) rv
   | AugField (o, c, f, op, v) ->
     let c, o = field_cls_opt loc c o in
     Option.iter (fun c -> taken_for fc c o) c;
     let ro = expr fc o in
     let t = temp loc fc in
     let name = { e = Str f.fname; ty = TStr; loc } in
     let o' = reg_local fc ro o.ty loc in
     (match c with
      | Some c -> abc fc (getf_op loc o f.fname) t ro (field_index loc c f.fname)
      | None -> attr_native fc loc "attr.get" [ o'; name ] [ 0; 1 ] t);
     let cur = { e = Local { vname = "$t"; vty = f.fty; vid = -1 - t; raw = false; boxed = false; cname_ = ""; vglobal = None;
                                vmaybe = false; vforward = None }; ty = f.fty; loc } in
     (match cur.e with Local tv -> Hashtbl.replace fc.vars tv.vid t | _ -> ());
     let r = temp loc fc in
     aug_value fc loc op cur v t r;
     (match c with
      | Some c -> abc fc (setf_op c) ro (field_index loc c f.fname) r
      | None -> attr_native fc loc "attr.set" [ o'; name; reg_local fc r f.fty loc ] [ 0; 1; 2 ] (temp loc fc))
   | SetIndex (c, i, v) when is_adict c.ty ->
     let rv = expr fc v in
     let v = reg_local fc rv v.ty loc in
     into fc (Semantic.Builtin_facts.call (Dyn "setitem") TNone loc [ c; any_box i; any_box v ]) (temp loc fc)
   | AugIndex (c, i, op, v) when is_adict c.ty ->
     (* d[k] op= v: d and k once, the item read, changed and stored *)
     let rc = expr fc c and ri = expr fc i in
     let c' = reg_local fc rc c.ty loc and i' = reg_local fc ri i.ty loc in
     let _, vt = adict_kv c.ty in
     let t = temp loc fc in
     into fc { e = Index (c', i'); ty = vt; loc } t;
     let r = temp loc fc in
     aug_value fc loc op (reg_local fc t vt loc) v t r;
     let nv = reg_local fc r vt loc in
     into fc (Semantic.Builtin_facts.call (Dyn "setitem") TNone loc [ c'; any_box i'; any_box nv ]) (temp loc fc)
   | AugIndex (c, i, op, v) when (match base_ty c.ty with TByteArray | TArray _ -> true | _ -> false) ->
     (* b[k] op= v: b and k once, the byte read, changed and stored (b.set checks its range) *)
     let rc = expr fc c and ri = expr fc i in
     let c' = reg_local fc rc c.ty loc and i' = reg_local fc ri i.ty loc in
     let elt = match base_ty c.ty with TArray t -> t | _ -> TInt in
     let cur = { e = Index (c', i'); ty = elt; loc } in
     let r = temp loc fc in
     into fc { e = Arith (op, cur, v); ty = elt; loc } r;
     let nv = reg_local fc r elt loc in
     bytes_native fc loc (raw_native c.ty "set") [ c'; i'; nv ] [ 2; 0; 1 ] (temp loc fc)
   | SetIndex (c, i, v) when (match base_ty c.ty with TByteArray | TArray _ -> true | _ -> false) -> bytes_native fc loc (raw_native c.ty "set") [ c; i; v ] [ 2; 0; 1 ] (temp loc fc)
   | SetIndex (c, i, v) -> (
     let rv = expr fc v in
     let rc = expr fc c in
     let ri = expr fc i in
     match base_ty c.ty with
     | TList e -> list_abc fc "LSET" e rc ri rv
     | TDict _ -> abc fc "DSET" rc ri rv
     | t -> unsupported loc "storing into a %s in the VM" (ty_name t))
   | AugIndex (c, i, op, v) ->
     let rc = expr fc c in
     let ri = expr fc i in
     let elt = match base_ty c.ty with TList t -> t | TDict (_, t) -> t | t -> unsupported loc "%s[...] op= in the VM" (ty_name t) in
     key_there fc loc c.ty rc ri;
     let t = temp loc fc in
     (match base_ty c.ty with TList e -> list_abc fc "LGET" e t rc ri | _ -> abc fc "DGET" t rc ri);
     let tv = { vname = "$t"; vty = elt; vid = -1000 - t; raw = false; boxed = false; cname_ = ""; vglobal = None; vmaybe = false; vforward = None } in
     Hashtbl.replace fc.vars tv.vid t;
     let r = temp loc fc in
     aug_value fc loc op { e = Local tv; ty = elt; loc } v t r;
     (match base_ty c.ty with TList e -> list_abc fc "LSET" e rc ri r | _ -> abc fc "DSET" rc ri r)
   | Unpack (vs, { e = TupleLit xs; _ }) when List.length xs = List.length vs ->
     (* a, b = b, a + b: the values in registers, and no tuple made *)
     let base = temps loc fc (List.length xs) in
     List.iteri (fun i e -> into fc e (base + i)) xs;
     List.iteri (fun i (v : var) ->
         match v.vglobal with
         | None -> abc fc "MOV" (reg_of loc fc v) (base + i) 0
         | Some _ -> abx fc "SETG" (base + i) (global_index loc v)) vs
   | Unpack (vs, e) ->
     let r = expr fc e in
     let tmp = temp loc fc in
     abc fc "MOV" tmp r 0;
     List.iteri (fun i (v : var) ->
         let t = temp loc fc in
         (match base_ty e.ty with
          | TTuple _ -> abc fc "TGET" t tmp i
          | TList el | TTupleOf el -> let k = temp loc fc in abx fc "LOADI" k (i + 32768); list_abc fc "LGET" el t tmp k
          | ty -> unsupported loc "unpacking a %s in the VM" (ty_name ty));
         match v.vglobal with
         | None -> abc fc "MOV" (reg_of loc fc v) t 0
         | Some _ -> abx fc "SETG" t (global_index loc v)) vs
   | ExprStmt e ->
     let r = temp loc fc in
     into fc e r;
     if fc.echo && !echoes s.sloc && base_ty e.ty <> TNone then (abc fc "ECHO" r 0 0; word fc (type_index loc e.ty))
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
   | ForRange (v, ({ e = Call (Builtin { bk = RangeLast; _ }, [ a; z; k ], _); _ } as first), _, step, body) ->
     (* reversed(range(a, z, k)): counted down by its number of values, the variable stepped only
        while one is left, so that it never passes the range's last value (a range at either
        end of the 64-bit span runs as CPython's) *)
     let w = temps loc fc 3 in
     into fc a w; into fc z (w + 1); into fc k (w + 2);
     let c = temp loc fc in
     let cw = temps loc fc 3 in
     abc fc "MOV" cw w 0; abc fc "MOV" (cw + 1) (w + 1) 0; abc fc "MOV" (cw + 2) (w + 2) 0;
     abx fc "CALLN" cw 3; word fc (native "range_count");
     abc fc "MOV" c cw 0;
     let i = temp loc fc in
     abc fc "MOV" cw w 0; abc fc "MOV" (cw + 1) (w + 1) 0; abc fc "MOV" (cw + 2) (w + 2) 0;
     abx fc "CALLN" cw 3; word fc (native "range_last");
     abc fc "MOV" i cw 0;
     ignore first;
     ignore step;   (* (-k, which may not fit: the variable steps by - k) *)
     let zero = temp loc fc and one = temp loc fc in
     abx fc "LOADI" zero 32768;
     abx fc "LOADI" one (1 + 32768);
     let jf = here fc in
     abc fc "JFGTI" c zero 0; word fc 0;
     let top = here fc in
     (match v.vglobal with None -> abc fc "MOV" (reg_of loc fc v) i 0 | Some _ -> abx fc "SETG" i (global_index loc v));
     let lp = { breaks = []; conts = []; finally_depth = List.length fc.finallies } in
     fc.loops <- lp :: fc.loops;
     stmts fc body;
     List.iter (fun j -> patch fc j (here fc)) lp.conts;
     abc fc "SUBI" c c one;
     let jdone = here fc in
     abc fc "JFGTI" c zero 0; word fc 0;
     abc fc "SUBI" i i (w + 2);
     jump_to fc "LOOP" 0 top;
     fc.loops <- List.tl fc.loops;
     patch fc jf (here fc);
     patch fc jdone (here fc);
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
   | ForList (v, e, body) when (match base_ty e.ty with TByteArray | TArray _ -> true | _ -> false) ->
     (* by position, the length read again at each step: the body may change the bytearray or the array *)
     let seq = temp loc fc in
     into fc e seq;
     let i = temp loc fc in
     abx fc "LOADI" i 32768;
     let one = temp loc fc in
     abx fc "LOADI" one (1 + 32768);
     let w = temps loc fc 2 in
     let top = here fc in
     abc fc "MOV" w seq 0;
     abx fc "CALLN" w 1;
     word fc (native (raw_native e.ty "len"));
     let jf = here fc in
     abc fc "JFLTI" i w 0;
     word fc 0;
     abc fc "MOV" w seq 0;
     abc fc "MOV" (w + 1) i 0;
     abx fc "CALLN" w 2;
     word fc (native (raw_native e.ty "get"));
     (match v.vglobal with
      | None -> abc fc "MOV" (reg_of loc fc v) w 0
      | Some _ -> abx fc "SETG" w (global_index loc v));
     loop_body fc body ~cont:(fun () -> abc fc "ADDI" i i one) ~top;
     patch fc jf (here fc);
     patch_breaks fc
   | ForList (v, e, body) when base_ty e.ty = TBytes ->
     (* each byte as an int: over list(b) *)
     let l = Semantic.Builtin_facts.(call_rt (runtime ~allocates:(Some "allocates a list") (CMethod "to_list"))) (TList TInt) e.loc [ e ] in
     stmt fc { s with s = ForList (v, l, body) }
   | ForList (v, e, body) when dict_walked e <> None ->
     (* over a dict (its keys) or a view of one, by position in its entries as CPython's dictiter
        (dict.walk): a key deleted and another added go on; its size checked at each step *)
     let d, mode = Option.get (dict_walked e) in
     let w = temps loc fc 7 in
     into fc d (w + 4);
     let step_var (v : var) item =
       match v.vglobal with
       | None -> abc fc "MOV" (reg_of loc fc v) item 0
       | Some _ -> abx fc "SETG" item (global_index loc v) in
     (* (for k, v in d.items(): the pair has a name of the compiler's own, which nothing else reads) *)
     let pair, body = match body with
       | { s = Unpack ([ a; b ], { e = Local x; _ }); _ } :: rest when mode = 2 && x.vid = v.vid && String.starts_with ~prefix:"$item" v.vname -> (Some (a, b), rest)
       | _ -> (None, body) in
     let top, jf, item = dict_walk_head ~apart:(pair <> None) fc loc w mode d.ty in
     (match pair with
      | Some (a, b) -> step_var a item; step_var b (item + 1)
      | None -> step_var v item);
     loop_body fc body ~cont:(fun () -> ()) ~top;
     patch fc jf (here fc);
     patch_breaks fc
   | ForList (v, e, body) -> (
     let seq = temp loc fc in
     (* a dict's: the dict, whose size each step checks (CPython's "changed size") *)
     let dict_reg = ref None in
     (match base_ty e.ty with
      | TList _ | TTupleOf _ | TStr -> into fc e seq
      | _ when is_adict e.ty ->
        let w = temps loc fc 2 in
        into fc e w;
        dict_reg := Some w;
        into fc (adict_view loc "keys" (reg_local fc w e.ty loc)) seq
      | TDict _ ->
        let r = expr fc e in
        let w = temps loc fc 2 in
        abc fc "MOV" w r 0;
        dict_reg := Some w;
        abc fc "DKEYS" seq r (dict_kind loc `Key e.ty)
      | TDictView _ -> into fc (view_list e) seq
      | ty -> unsupported loc "a for loop over a %s in the VM" (ty_name ty));
     let is_str = base_ty e.ty = TStr in
     let get d = if is_str then abc fc "SGET" d seq
       else if is_adict e.ty then list_abc fc "LGET" (fst (adict_kv e.ty)) d seq
       else list_abc fc "LGET" (match base_ty e.ty with TDict (k, _) -> k | _ -> elt_of loc e.ty) d seq in
     let i = temp loc fc in
     abx fc "LOADI" i 32768;
     let one = temp loc fc in
     abx fc "LOADI" one (1 + 32768);
     let n = temp loc fc and t = temp loc fc in
     let top = here fc in
     abc fc (if is_str then "STRLEN" else "LLEN") n seq 0;
     (match !dict_reg with
      | Some w ->
        abc fc "MOV" (w + 1) n 0;
        abx fc "CALLN" w 2;
        word fc (native "dict.iter_check")   (* (its result, in w: the dict again) *)
      | None -> ());
     let jf = here fc in
     abc fc "JFLTI" i n 0;
     word fc 0;
     (match v.vglobal with
      | None -> get (reg_of loc fc v) i
      | Some _ -> get t i; abx fc "SETG" t (global_index loc v));
     loop_body fc body ~cont:(fun () -> abc fc "ADDI" i i one) ~top;
     patch fc jf (here fc);
     patch_breaks fc)
   | ForIter (v, e, body) ->
     (* over a generator: one made for the loop (closed when the loop is left early, as CPython
        closes the one the loop held), or one that may be held elsewhere (left open) *)
     let e, owned = match e.e with
       | Call (Builtin { bk = IterOp "borrow"; _ }, [ g ], _) -> (g, false)
       | _ -> (e, Semantic.Let_go.made e) in
     let g = temp loc fc in
     walked_here := (match e.e with Call (Builtin { bk = Dyn "iter"; _ }, _, _) -> true | _ -> false);
     into fc e g;
     let sent = temp loc fc in
     abc fc "LOADNIL" sent 0 0;
     let t = temps loc fc 2 in
     let holes = if owned then enter_region fc (Close g) else ref [] in
     let top = here fc in
     (* (what a generator that comes from elsewhere yields is not known where the image is verified: read as an Any) *)
     let unknown = yields_any e || !verified && (match e.e with Local _ -> not (known_function fc e) | Field _ | Index _ -> true | _ -> false) in
     abc fc "RESUME" t g sent;
     (* (for a, b in x: the item has a name of the compiler's own, which only the unpacking after it reads) *)
     let rec item (e : expr) = match e.e with Local x -> x.vid = v.vid | Call (_, [ y ], _) -> item y | _ -> false in
     let apart = String.starts_with ~prefix:"$item" v.vname && (match body with { s = Unpack (_, e); _ } :: _ -> item e | _ -> false) in
     word fc ((if unknown then 6 else 1) lor (if apart then 0x200 else 0));
     let jt = jump fc "JT" (t + 1) in
     (match base_ty e.ty with
      | (TIter y | TGen (y, _, _)) when unknown && base_ty y <> TAny -> abc fc "DYNTO" t t 0; word fc (type_index loc y)
      | _ -> ());
     (match v.vglobal with None -> abc fc "MOV" (reg_of loc fc v) t 0 | Some _ -> abx fc "SETG" t (global_index loc v));
     loop_body fc body ~cont:(fun () -> ()) ~top;
     patch fc jt (here fc);
     let region_end = here fc in
     if owned then leave_region fc;
     patch_breaks fc;
     (* a break lands here too: let go of it (nothing to do when it ended); what its close
        raises is reported as ignored, as CPython reports it *)
     if owned then begin
       abc fc "RESUME" t g sent;
       word fc 5;
       (* an exception leaving the loop lets go of it too, then goes on *)
       let over = jump fc "JMP" 0 in
       let e = temp loc fc in
       add_handler fc ~start:top ~stop:region_end !holes ~cls:(-1) ~target:(here fc) ~reg:e;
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
   | Raise (Some e, None) when unseen fc e <> None ->
     let h, jumps = Option.get (unseen fc e) in
     jumps := (h, jump fc "JMP" 0) :: !jumps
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
     let link = match !cur_self with
       | Some sc -> if is_dinit m then dc_link sc m.mcls else mlink sc m
       | None -> if is_dinit m then dc_init_link m.mcls else meth_link m in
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
     | Some x ->
       (* (a global's or a captured variable's: the value sent into a temporary, then stored) *)
       let direct = x.vglobal = None && not x.boxed in
       let into_reg = if direct then reg_of loc fc x else temp loc fc in
       abc fc "YIELD" r into_reg (if x.vty = TAny then 2 else 1);
       (* a send type that cannot hold None: next() or a for loop resuming it is a TypeError *)
       let holds_none = match base_ty x.vty with
         | TNone | TOptional _ | TAny -> true
         | TUnion ts -> List.mem TNone ts
         | _ -> false in
       if not holds_none then begin
         let w = temp loc fc in
         abx fc "LOADK" w (const_index (KStr (ty_name (resolve x.vty))));
         abx fc "CALLN" w 1; word fc (native "gen.check_sent")
       end;
       if not direct then store_reg fc loc x into_reg
     | None -> abc fc "YIELD" r 0 0)
   | YieldFrom (e, x) ->
     (* each value the generator yields is yielded on, what is sent passed on; its return
        value is x's *)
     let g = temp loc fc in
     into fc e g;
     let sent = match sent_var s with Some v -> reg_of loc fc v | None -> temp loc fc in
     abc fc "LOADNIL" sent 0 0;
     let t = temps loc fc 2 in
     let top = here fc in
     abc fc "RESUME" t g sent;
     let sends = match base_ty e.ty with TGen (_, TAny, _) -> 2 | _ -> 1 in
     word fc (1 lor 0x80 lor (if sends = 2 then 0x100 else 0));   (* what was sent to this generator, None or not, sent on *)
     let check = here fc in
     let jt = jump fc "JT" (t + 1) in
     let ystart = here fc in
     (* into the union this generator yields, each value of a generator of one of its members *)
     let inner = match base_ty e.ty with TIter y | TGen (y, _, _) -> y | _ -> TAny in
     (* (2: what is sent is an Any, passed on as it is; the inner one converts it where its own is not: RESUME's bit 8) *)
     (if union_ok fc.yields && not (union_ok inner) then begin
        let b = temp loc fc in
        box_reg fc loc inner t b;
        abc fc "YIELD" b sent sends
      end
      else abc fc "YIELD" t sent sends);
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
      | Some x -> store_reg fc loc x t
      | None -> ())
   | Await (e, x) when (match e.ty with TCoro _ -> true | _ -> false) ->
     (* a coroutine awaited: run inside this one, as yield from *)
     stmt fc { s with s = YieldFrom (e, x) }
   | Await (e, x) ->
     (* a host awaitable: if it is not ready, yielded to the task (the host resumes this
        coroutine once it is, or throws a cancel in); then its error raised or its result read
        (the glue's natives) *)
     let c = match e.ty with
       | TClass c when is_host_class c -> c
       | t -> unsupported loc "awaiting a %s in the VM" (ty_name t) in
     let rty = match x with Some v -> v.vty | None -> TNone in
     if not (host_type_ok ~result:true rty) then unsupported loc "an awaitable's result of type %s in the VM" (ty_name rty);
     let w = temps loc fc 2 in
     into fc e w;
     abc fc "MOV" (w + 1) w 0;
     abx fc "CALLN" (w + 1) 1;
     word fc (native (host_native (Host_glue.Ready c)));
     let ready = jump fc "JT" (w + 1) in
     abc fc "YIELD" w 0 0;
     patch fc ready (here fc);
     let r = temp loc fc in
     abc fc "MOV" r w 0;
     abx fc "CALLN" r 1;
     word fc (native (host_native (Host_glue.Result (c, rty))));
     (match x with Some v -> store_reg fc loc v r | None -> ()));
  fc.place <- around;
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
        let from = here fc in
        fc.finallies <- rest;
        (match c.cleanup with
         | Fin f -> stmts fc f
         | Close g ->
           let t = temps A.no_loc fc 2 in
           abc fc "RESUME" t g g;
           word fc 5
         | Exit (m, mty, exit_, wloc) -> with_exit fc wloc m mty exit_ None
         | Handled prev -> handling_leave fc A.no_loc prev
         | Nothing -> ());
        fc.finallies <- saved;
        go (k - 1) rest;
        c.holes := (from, here fc) :: !(c.holes)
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
  let holes = enter_region fc (Handled prev) in
  let start = here fc in
  body ();
  let stop = here fc in
  leave_region fc;
  handling_leave fc loc prev;
  if stop > start then begin
    let over = jump fc "JMP" 0 in
    let e2 = temp loc fc in
    add_handler fc ~start ~stop !holes ~cls:(-1) ~target:(here fc) ~reg:e2;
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

(* the class of the exception in register r, as __exit__'s first parameter takes it: an object of
   the class where it is hinted object *)
and exit_class fc loc r (p : param) =
  let cls ty = { e = TypeOf (reg_local fc r (TClass Semantic.Exceptions.base_exc) loc); ty; loc } in
  if base_ty p.pvar.vty = TAny then boxed_any (cls TExcType) else cls p.pvar.vty

(* __exit__ on the manager in register m: with the exception in register e as its value, and its
   type and traceback, or with None for all three. Its result into a new register. *)
and with_exit fc loc m mty (exit_ : meth) (e : int option) =
  let saved = fc.top in
  let recv = reg_local fc m mty loc in
  let arg i (p : param) = match e with
    | Some r when i = 2 ->
      (* its traceback: the exception's (the runtime's entries, as e.__traceback__ reads them) *)
      Semantic.Builtin_facts.(call_rt (runtime ~allocates:(Some "resolves the traceback's entries at its first read, which allocates") (CFunc "snakehead::exception_traceback_read"))) p.pvar.vty loc [ reg_local fc r p.pvar.vty loc ]
    | Some r when i = 0 -> exit_class fc loc r p
    | Some r -> reg_local fc r p.pvar.vty loc
    | None -> { e = None_; ty = p.pvar.vty; loc } in
  let args = recv :: List.mapi arg exit_.msig.params in
  let d = temp loc fc in
  (* (on the with's line, as CPython reports an __exit__'s error) *)
  at_line fc loc;
  call fc loc exit_.msig.ret (Method exit_) args (List.init (List.length args) Fun.id) d;
  fc.top <- saved;
  ignore d

(* with m as v: body (CPython's: the manager's __enter__, then the body; __exit__ with the
   exception that leaves the body, which a true result swallows, or with three Nones when it
   ends, returns, breaks or continues) *)
and with_ fc loc m v (enter : meth) (exit_ : meth) body =
  let mreg = temp loc fc in
  into fc m mreg;
  let entered = temp loc fc in
  (* (of a generic class's instance: __enter__'s type in its arguments) *)
  let ety = match m.ty with
    | TClass c when mentions_self enter.msig.ret && generic_of c != generic_of enter.mcls ->
      resolve (Semantic.Types.member_ty (as_seen_from c enter.mcls) enter.msig.ret)
    | TClass c when is_generic_cls c -> let i = inst c in in_instance i (fun () -> resolve enter.msig.ret)
    | _ -> enter.msig.ret in
  call fc loc ety (Method enter) [ reg_local fc mreg m.ty loc ] [ 0 ] entered;
  (match v with Some v -> assign fc loc v (reg_local fc entered ety loc) | None -> ());
  let holes = enter_region fc (Exit (mreg, m.ty, exit_, loc)) in
  let start = here fc in
  stmts fc body;
  let stop = here fc in
  leave_region fc;
  with_exit fc loc mreg m.ty exit_ None;
  let over = jump fc "JMP" 0 in
  (* an exception leaving the body (not one an __exit__ copied for a jump raises) *)
  let e = temp loc fc in
  add_handler fc ~start ~stop !holes ~cls:(-1) ~target:(here fc) ~reg:e;
  let saved = fc.top in
  let recv = reg_local fc mreg m.ty loc in
  let args = recv :: List.mapi (fun i (p : param) ->
      if i = 2 then Semantic.Builtin_facts.(call_rt (runtime ~allocates:(Some "resolves the traceback's entries at its first read, which allocates") (CFunc "snakehead::exception_traceback_read"))) p.pvar.vty loc [ reg_local fc e p.pvar.vty loc ]
      else if i = 0 then exit_class fc loc e p
      else reg_local fc e p.pvar.vty loc) exit_.msig.params in
  let r = temp loc fc in
  at_line fc loc;
  (* dynamic code's: whatever it returned, by its truth (asked while the exception is still handled) *)
  let returned = base_ty exit_.msig.ret in
  let t = match returned with TBool | TNone -> r | _ -> temp loc fc in
  handling fc loc e (fun () ->
      call fc loc exit_.msig.ret (Method exit_) args (List.init (List.length args) Fun.id) r;
      if t <> r then
        into fc (if returned = TAny then Semantic.Builtin_facts.call (Dyn "truth") TBool loc [ reg_local fc r TAny loc ]
                 else Semantic.Builtins.bool_of loc (reg_local fc r returned loc)) t);
  (* a true result swallows it: on after the with *)
  (match returned with
   | _ when Hir.exit_returns_truth exit_ -> let j = jump fc "JT" t in abc fc "RERAISE" e 0 0; patch fc j (here fc)
   | _ -> abc fc "RERAISE" e 0 0);
  fc.top <- saved;
  patch fc over (here fc)

and try_ fc loc body hs orelse fin =
  let start = here fc in
  let holes = if fin <> [] then enter_region fc (Fin fin) else ref [] in
  let inner_start = here fc in
  let inner_holes = enter_region fc Nothing in
  let clause = Semantic.Quiet.clause { s = Try (body, hs, orelse, fin); id = 0; sloc = loc } in
  let jumps = ref [] and around = fc.quiet in
  fc.quiet <- Some (fc.finallies, Semantic.Quiet.raise_unseen clause, jumps);
  stmts fc body;
  fc.quiet <- around;
  leave_region fc;
  let inner_end = here fc in
  let to_else = jump fc "JMP" 0 in
  let ends = ref [] in
  List.iter (fun h ->
      let target = here fc in
      let quiet = List.exists (fun c -> match clause c with Some k -> k == h | None -> false) h.hclasses in
      let reg = match h.hvar with Some v -> reg_of loc fc v | None when quiet -> Image_inline.dropped | None -> temp loc fc in
      List.iter (fun (k, j) -> if k == h then patch fc j target) !jumps;
      List.iter (fun c ->
          let cls = if c.cbuiltin && c.cname = "BaseException" then -1 else classref c in
          add_handler fc ~start:inner_start ~stop:inner_end !inner_holes ~cls ~target ~reg)
        h.hclasses;
      if quiet then stmts fc h.hbody else handling fc loc reg (fun () -> stmts fc h.hbody);
      ends := jump fc "JMP" 0 :: !ends) hs;
  patch fc to_else (here fc);
  stmts fc orelse;
  List.iter (fun j -> patch fc j (here fc)) !ends;
  if fin <> [] then begin
    leave_region fc;
    let region_end = here fc in
    (* normal completion: the finally, then on *)
    stmts fc fin;
    let over = jump fc "JMP" 0 in
    (* any exception in the body, the handlers or else: the finally, then raised again *)
    let e = temp loc fc in
    add_handler fc ~start ~stop:region_end !holes ~cls:(-1) ~target:(here fc) ~reg:e;
    handling fc loc e (fun () -> stmts fc fin);
    abc fc "RERAISE" e 0 0;
    patch fc over (here fc)
  end

(* -- functions ------------------------------------------------------------------------- *)

let u32 b n = Buffer.add_int32_le b (Int32.of_int (n land 0xffffffff))
let u16 b n = Buffer.add_uint16_le b (n land 0xffff)
let str b s = let s = Syntax.Own_member.written s in u32 b (String.length s); Buffer.add_string b s

(* A function's record in the image: its code and tables. *)
(* A parameter's default as the image keeps it, for a call of a function value from dynamic code:
   0 none (required), 1 None, 2 False, 3 True, 4 an int, 5 a float, 6 a str, 9 a global that holds it
   and its type (image version 25), 7 another expression
   (which the function F.$make_PARAMETER of the image gives). *)
let rec default_word b (d : expr option) =
  match d with
  | None -> Buffer.add_uint8 b 0
  | Some { e = Call (Builtin { bk = AnyBox; _ }, [ x ], _); _ } -> default_word b (Some x)
  | Some { e = ToUnion (_, x) | WidenUnion x; _ } -> default_word b (Some x)
  | Some { e = None_; _ } -> Buffer.add_uint8 b 1
  | Some { e = Bool v; _ } -> Buffer.add_uint8 b (if v then 3 else 2)
  | Some { e = Int n; _ } -> Buffer.add_uint8 b 4; Buffer.add_int64_le b n
  | Some { e = Neg { e = Int n; _ }; _ } -> Buffer.add_uint8 b 4; Buffer.add_int64_le b (Int64.neg n)
  | Some { e = Float (f, _); _ } -> Buffer.add_uint8 b 5; Buffer.add_int64_le b (Int64.bits_of_float f)
  | Some { e = ToFloat { e = Int n; _ }; _ } -> Buffer.add_uint8 b 5; Buffer.add_int64_le b (Int64.bits_of_float (Int64.to_float n))
  | Some { e = Neg { e = Float (f, _); _ }; _ } -> Buffer.add_uint8 b 5; Buffer.add_int64_le b (Int64.bits_of_float (-.f))
  | Some { e = Str x; _ } -> Buffer.add_uint8 b 6; u32 b (String.length x); Buffer.add_string b x
  | Some { e = Call (Builtin { bk = Dyn "builtin:omitted"; _ }, [], _); _ } -> Buffer.add_uint8 b 8
  | Some { e = Local ({ vglobal = Some _; _ } as v); loc; _ } ->   (* computed where the def ran (Def_defaults) *)
    Buffer.add_uint8 b 9; u32 b (global_index loc v); u32 b (type_index loc v.vty)
  | Some _ -> Buffer.add_uint8 b 7

(* The source lines a traceback shows (the traceback module's line, an uncaught exception's
   report): each line the code names, of its module's source (shown name -> the source), stripped. *)
let file_paths : (string, string) Hashtbl.t = Hashtbl.create 8
let file_lines : (string, string array) Hashtbl.t = Hashtbl.create 8
let src_lines : (string * int, string) Hashtbl.t = Hashtbl.create 64
let source_line file line =
  let lines = match Hashtbl.find_opt file_lines file with
    | Some a -> a
    | None ->
      let a = match Hashtbl.find_opt file_paths file with
        | Some source -> Array.of_list (String.split_on_char '\n' source)
        | None -> [||] in
      Hashtbl.replace file_lines file a;
      a in
  if line >= 1 && line <= Array.length lines then String.trim lines.(line - 1) else ""

let rec emit_func ~link ~shown ?qual ~file ~(defloc : loc) ~nparams ?(ptys = []) ?(params = []) ?(lents = []) ?(makes = true) ?ret fc =
  (* (a comprehension's function may be compiled with each copy of the code around it: the first is linked) *)
  if not (!verified && Hashtbl.mem emitted link) then begin
    if !verified then Hashtbl.replace emitted link ();
    write_func ~link ~shown ?qual ~file ~defloc ~nparams ~ptys ~params ~lents ?ret fc;
    if makes && Hashtbl.length Semantic.Types.dynamic_mods > 0 then List.iter (made_default ~link ~file ~defloc) params
  end

(* The function that makes the default of [p], which is no constant of the image's: a tuple, a member of an Enum *)
and made_default ~link ~file ~defloc (p : param) =
  (* (one of the function around, a def in a loop's `x=k`: only a call that names the def passes it) *)
  let reads_locals e =
    let found = ref false in
    iter_expr (fun x -> match x.e with Local { vglobal = None; _ } -> found := true | _ -> ()) e;
    !found in
  let b = Buffer.create 16 in
  default_word b p.pdefault;
  match p.pdefault with
  | Some e when Buffer.length b = 1 && Buffer.nth b 0 = '\007' && not (Semantic.Decl.is_factory_default p.pdefault) && not (reads_locals e) ->
    let mk = new_fc ~echo:false in
    let r = expr mk e in
    abc mk "RET" r 0 0;
    write_func ~link:(link ^ ".$make_" ^ p.pname) ~shown:(Semantic.Names.hidden "make") ~file ~defloc ~nparams:0 ~ptys:[] ~params:[] ~lents:[] ~ret:e.ty mk
  | _ -> ()

and write_func ~link ~shown ?qual ~file ~(defloc : loc) ~nparams ~ptys ~params ~lents ?ret fc =
  let file = if file = "" then file else image_file !here_mod file defloc.line in
  let b = Buffer.create 256 in
  (* (each with a NUL after it, not counted: the loader reads them where the image is, as C
     strings; image version 20) *)
  let zstr b s = str b s; Buffer.add_char b '\000' in
  zstr b (!private_link link);
  zstr b shown;
  zstr b (Option.value qual ~default:shown);   (* as a value's repr and errors name it (CPython's __qualname__) *)
  zstr b (if Semantic.Names.is_hidden shown then "" else file);   (* (without one: in no traceback) *)
  u32 b (max 0 (image_line !here_mod defloc.line));
  u16 b nparams;
  let regs_at = Buffer.length b in
  u16 b (max fc.maxreg (max nparams 1));
  (* the parameters' and the result's types, for dynamic code's calls (each 1 + its index; 0:
     none, a method's self or a type dynamic code cannot pass) *)
  let ty_word = function
    | None -> 0
    | Some t -> (try 1 + type_index defloc t with Unsupported _ -> 0) in
  let param_word = function
    | None -> 0
    | Some t -> (try 1 + param_type defloc t with Unsupported _ -> 0) in
  let n = List.length lents - List.length ptys in   (* (a method's self has no type) *)
  let words = List.mapi (fun i t ->
      match Option.bind (if i + n < 0 then None else List.nth_opt lents (i + n)) (fun l -> taking_type defloc l t) with
      | Some i -> 1 + i
      | None -> param_word (Some t)) ptys in
  List.iter (u32 b) (List.init (nparams - List.length words) (fun _ -> 0) @ words);
  u32 b (ty_word ret);
  (* a generator function's: what it yields *)
  u32 b (ty_word (match ret with Some (TIter t | TGen (t, _, _)) -> Some t | _ -> None));
  (* and what it returns *)
  u32 b (ty_word (match ret with Some (TGen (_, _, r)) -> Some r | _ -> None));
  (* the parameters' names, kinds (0 by position or keyword, 1 by position only, 2 by keyword
     only, 3 *args, 4 **kwargs) and defaults, for dynamic code's calls with keywords; a method's self first *)
  let params = List.map Option.some params in
  let params = List.init (nparams - List.length params) (fun _ -> None) @ params in
  let lents = List.map lent_number lents in
  let lents = List.init (List.length params - List.length lents) (fun _ -> 0) @ lents in
  List.iter2 (fun lent -> function
      | None -> u32 b 0; Buffer.add_uint8 b 1; Buffer.add_uint8 b 0
      | Some (p : param) ->
        u32 b (String.length p.pname); Buffer.add_string b p.pname;
        Buffer.add_uint8 b ((match p.pkind with Positional -> 0 | PosOnly -> 1 | KwOnly -> 2 | VarArgs -> 3 | KwArgs -> 4) lor (lent lsl 4));
        default_word b p.pdefault) lents params;
  (* the code, which follows, starts on a 4-byte boundary of the image (write_image pads before it): the VM reads
     it in place, and a Cortex-M0+ has no unaligned loads *)
  let lines = List.rev fc.lines in
  List.iter (fun (_, l) ->
      if file <> "" && not (Hashtbl.mem src_lines (file, l)) then
        (match source_line file l with "" -> () | t -> Hashtbl.replace src_lines (file, l) t)) lines;
  (* the typed registers: each its number and 1 + its type's index (a type the table cannot
     hold: left out, the register traced conservatively) *)
  let taken r t = match List.find_map (fun (vid, c) -> if Hashtbl.find_opt fc.vars vid = Some r then c else None) fc.taken, t with
    | Some c, TClass _ -> TClass c
    | Some c, TOptional (TClass _) -> TOptional (TClass c)
    | _ -> t in
  let types = List.filter_map (fun (r, t) -> match type_index defloc (taken r t) with
      | i -> Some (r, i + 1)
      | exception Unsupported _ -> None) (List.sort (fun (a, _) (b, _) -> Int.compare a b) fc.rtypes) in
  let raw = { Image_inline.name = !private_link link; params = nparams; count = max fc.maxreg (max nparams 1); def_line = max 0 (image_line !here_mod defloc.line);
              words = Array.sub fc.code 0 fc.pc; lines; types;
              catches = List.map (fun h -> (h.hstart, h.hend, h.htarget, h.hcls, h.hreg)) fc.handlers;
              places = (if not !Places.wanted then [||]
                        else begin
                          Places.add ~link:(!private_link link) ~md:!here_mod ~qual:(Option.value qual ~default:shown) ~hidden:(Semantic.Names.is_hidden shown) defloc;
                          let places = Array.make fc.pc Image_inline.no_place in
                          List.iter (fun (pc, (l : A.loc)) -> if l.line > 0 then places.(pc) <- { Image_inline.no_place with line = l.line; col = l.col }) fc.places;
                          places
                        end) } in
  !img.funcs <- (b, regs_at, raw) :: !img.funcs;
  !img.nfuncs <- !img.nfuncs + 1

(* A function body: its parameters in registers 0.. (self first for a method). *)
let rec has_yield (ss : stmt list) =
  List.exists (fun (s : stmt) ->
      match s.s with
      | Yield _ | YieldFrom _ | Await _ -> true
      | If (_, a, b) -> has_yield a || has_yield b
      | While (_, b) | ForRange (_, _, _, _, b) | ForList (_, _, b) | ForIter (_, _, b) | With (_, _, _, _, b) -> has_yield b
      | Try (b, hs, o, f) -> has_yield b || List.exists (fun h -> has_yield h.hbody) hs || has_yield o || has_yield f
      | _ -> false) ss

(* The variables of [own] that can share registers, each with its place among those shared: the registers of a body with many
   variables (a [match] of a hundred cases, each with some of its own), of which a function has 256.

   A variable's home is the innermost block that has all of it. One that a statement of its home itself binds before
   anything reads it is of use from there to the end of that block, in each turn of a loop anew: two whose homes are apart,
   neither in the other, are never both. So a block's come after those of the blocks around it, and blocks apart begin alike.
   A cell that a closure shares keeps its register, and so does a variable that may be unbound. *)
let many_variables = Option.value (Option.bind (Sys.getenv_opt "SNAKEHEAD_VM_MANY_VARIABLES") int_of_string_opt) ~default:150   (* (0: for tests) *)
let shared_places (own : var list) (body : stmt list) : (int, int) Hashtbl.t =
  let places = Hashtbl.create 64 in
  (* (a block: its number and those around it, itself first) *)
  let count = ref 0 and homes = Hashtbl.create 64 and first = Hashtbl.create 64 and blocks = ref [] in
  let rec common a b = match a, b with
    | x :: _, y :: _ when x = y -> a
    | x :: rest, y :: _ when x > y -> common rest b
    | _, _ :: rest -> common a rest
    | _, [] -> [] in
  let met ~bound at (v : var) =
    if not (Hashtbl.mem first v.vid) then Hashtbl.replace first v.vid (bound, List.hd at);
    Hashtbl.replace homes v.vid (match Hashtbl.find_opt homes v.vid with Some h -> common h at | None -> at) in
  let rec expr at (x : expr) =
    match x.e with
    | Local v -> met ~bound:false at v
    | Comp (b, v) -> block at b; met ~bound:false at v
    | Closure f -> List.iter (met ~bound:false at) f.captures; List.iter (expr at) (children x)
    | _ -> List.iter (expr at) (children x)
  and block around (b : stmt list) =
    incr count;
    let at = !count :: around in
    blocks := at :: !blocks;
    List.iter (fun (s : stmt) ->
        List.iter (expr at) (stmt_exprs s);
        (match s.s with
         | Assign (v, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> met ~bound:true at v
         | Unpack (vs, _) -> List.iter (met ~bound:true at) vs
         | Raise (_, Some v) -> met ~bound:false at v
         | _ -> List.iter (met ~bound:false at) (binds s));
        Option.iter (met ~bound:false at) (sent_var s);
        List.iter (block at) (stmt_blocks s)) b in
  block [] body;
  let of_block = Hashtbl.create 64 in
  List.iter (fun (v : var) ->
      match Hashtbl.find_opt homes v.vid, Hashtbl.find_opt first v.vid with
      | Some (home :: _), Some (true, at) when home = at && not v.boxed && not v.vmaybe && v.vforward = None -> Hashtbl.add of_block home v.vid
      | _ -> ()) (List.rev own);
  let ends = Hashtbl.create 64 in
  List.iter (fun at ->
      let start = match at with _ :: around :: _ -> Hashtbl.find ends around | _ -> 0 in
      let last = List.fold_left (fun k vid -> Hashtbl.replace places vid k; k + 1) start (Hashtbl.find_all of_block (List.hd at)) in
      Hashtbl.replace ends (List.hd at) last) (List.rev !blocks);
  places

let compile_body ?(echo = false) ?(coro = false) ?(captures = []) ?(captures_self = false) ?captured_self ?self_ty ?(ret = TNone) ~self ~(params : param list) (body : stmt list) =
  cur_self := (match self_ty with Some (TClass c) -> Some c | _ -> None);
  let fc = new_fc ~echo in
  fc.yields <- (match ret with TIter t | TGen (t, _, _) -> t | _ -> TNone);
  (* a generator's call makes the generator, its arguments in its registers *)
  (* (an async def's too, whether it awaits or not: its call makes the coroutine; an async
     method's own body only calls its generator function, so it is no generator) *)
  if has_yield body || coro then abc fc "GEN" 0 0 0;
  let n0 = if self then 1 else 0 in
  if self then ignore (temp A.no_loc fc);
  List.iter (fun (p : param) ->
      let r = temp A.no_loc fc in
      Hashtbl.replace fc.vars p.pvar.vid r) params;
  (* a closure's captures, then self if it reads it: copied there by the call *)
  List.iter (fun (v : var) -> Hashtbl.replace fc.vars v.vid (temp A.no_loc fc)) captures;
  if captures_self then fc.self_reg <- temp A.no_loc fc;
  fc.nparams <- fc.top;
  if !verified then begin
    let once = Hashtbl.create 8 in
    List.iter (iter_stmt (fun s ->
        match s.s with
        | Assign (v, _) -> if Hashtbl.mem once v.vid then fc.rebound <- v.vid :: fc.rebound else Hashtbl.replace once v.vid ()
        | _ -> ())) body
  end;
  let own = List.filter (fun (v : var) -> not (List.memq v captures)) (List.rev (vars_of_stmts [] body)) in
  if fc.top + List.length own <= many_variables then List.iter (fun v -> ignore (reg_of A.no_loc fc v)) own
  else begin
    let places = shared_places own body in
    let shared, alone = List.partition (fun (v : var) -> Hashtbl.mem places v.vid) own in
    List.iter (fun v -> ignore (reg_of A.no_loc fc v)) alone;
    let most = List.fold_left (fun n (v : var) -> max n (Hashtbl.find places v.vid + 1)) 0 shared in
    if most > 0 then begin
      let base = temps A.no_loc fc most in
      List.iter (fun (v : var) -> Hashtbl.replace fc.vars v.vid (base + Hashtbl.find places v.vid)) shared
    end
  end;
  (* the registers given so far are the variables' for the whole call (a temporary is above
     them): each holds its variable's values (a cell, a 1-tuple, for one a closure shares and
     changes), or the 0 the call clears it to *)
  (* (a parameter a closure shares and changes holds the argument until its cell is made, below:
     left untyped) *)
  let var_ty (v : var) = if v.boxed then cell_ty v else v.vty in
  let pvars = List.map (fun (p : param) -> p.pvar) params in
  let vars = List.fold_left (fun acc (v : var) -> if List.memq v acc then acc else v :: acc) [] (pvars @ captures @ own) in
  fc.rtypes <- Hashtbl.fold (fun vid r acc -> if vid >= 0 then r :: acc else acc) fc.vars []
               |> List.sort_uniq Int.compare
               |> List.filter_map (fun r ->
                   match List.filter (fun (v : var) -> v.vglobal = None && Hashtbl.find_opt fc.vars v.vid = Some r) vars with
                   | [ v ] when v.boxed && List.memq v pvars -> None
                   | [ v ] -> Some (r, var_ty v)
                   | _ -> None);
  (match captured_self with Some (Some c) when !verified -> fc.rtypes <- (fc.self_reg, TClass c) :: fc.rtypes | _ -> ());
  (match (self, self_ty) with true, Some t -> fc.rtypes <- (0, t) :: fc.rtypes | _ -> ());
  (* the variables a closure shares and that change live in cells (1-tuples), made here *)
  List.iter (fun (p : param) ->
      if p.pvar.boxed then (let r = Hashtbl.find fc.vars p.pvar.vid in abc fc "NEWTUP" r r 1; word fc (tuple_type A.no_loc (cell_ty p.pvar)))) params;
  List.iter (fun (v : var) ->
      if v.boxed && not (List.exists (fun (p : param) -> p.pvar == v) params) then begin
        let r = reg_of A.no_loc fc v in
        abc fc "LOADNIL" r 0 0;
        abc fc "NEWTUP" r r 1;
        word fc (tuple_type A.no_loc (cell_ty v))
      end) own;
  stmts fc body;
  abc fc "RET0" 0 0 0;
  (fc, n0 + List.length params)

(* the closures' qualified names (Hir.closure_qualnames), set by register_closures *)
let qualnames : (func * string) list ref = ref []

(* (no file: a method the compiler made, whose frame no traceback shows) *)
let meth_file (m : meth) file = if Semantic.Decl.hidden_frame m then "" else file

let shown_name (f : func) =
  if f.name = "$init" || f.name = "$start" then "<module>" else if f.name = "lambda" then "<lambda>"
  else Option.value (Syntax.Ctxmgr.source_name ?file:(Hashtbl.find_opt mod_files f.fmod) f.name f.floc_.line) ~default:(written_name (func_shown f))

(* a decorated method and its wrapper go by their own names, as functions do (Syntax.Decorate) *)
let shown_meth (m : meth) =
  Option.value (Syntax.Ctxmgr.source_name ?file:(Hashtbl.find_opt mod_files m.mcls.cmod) m.mname m.mloc.line) ~default:(shown_method m)

(* the file of what is being compiled, for the instances it asks for *)
let cur_file = ref ""
(* each module's file (an instance's lines are its definition's) *)
(* A module's file as a traceback names it; none for one of stdlib/, whose frames a traceback does not
   show, as the C++ path's does not (SPEC.md 4.8): its path is one of the machine that compiles *)
let shown_file (m : module_) =
  if Semantic.Stdmods.is_std_module m.mod_name then ""
  else if !Syntax.Place.moved && not (Filename.is_relative m.file) then
    (* (a program built to be moved has no path of this machine) *)
    Syntax.Place.name ~pyname:(Option.value (Hashtbl.find_opt mod_pynames m.mod_name) ~default:m.mod_name) m.file
  else m.file
let module_files : (string, string) Hashtbl.t = Hashtbl.create 8
let file_of_module m = match Hashtbl.find_opt module_files m with Some f -> f | None -> !cur_file

(* A module's initialisation runs once, as the C++ path's (Lower.Decls.lower_init): the first
   import runs the top, a later one (a diamond of imports, or a member of an import cycle
   importing the module whose top is running) nothing; marked as started before the top runs,
   unmarked again when it raises, as CPython imports a module whose top raised again. In a program with
   threads it is marked at its end, and another thread that imports it meanwhile waits for that
   (runtime/vm/threads.inc). *)
let init_once (f : func) =
  let loc = f.floc_ in
  let done_ = { vname = "$done"; vty = TBool; vid = -900000; raw = false; boxed = false; cname_ = ""; vglobal = Some f.fmod;
                vmaybe = false; vforward = None } in
  let st s = { s; id = -1; sloc = loc } in
  let reset = { htype = Semantic.Exceptions.base_exc; hclasses = [ Semantic.Exceptions.base_exc ]; hvar = None; hunbind = None;
                hbody = [ st (Assign (done_, mk (Bool false) TBool loc)); st (Raise (None, None)) ]; hloc = loc } in
  if !Syntax.Threads.on then begin
    let call name ty args = Semantic.Builtin_facts.(call_rt (runtime ~fails:true ~allocates:None (CFunc ("snakehead::threading::" ^ name)))) ty loc args in
    let text = mk (Str f.fmod) TStr loc in
    let ends ran = st (ExprStmt (call "import_end" TNone [ text; mk (Bool ran) TBool loc ])) in
    let reset = { reset with hbody = [ ends false; st (Raise (None, None)) ] } in
    [ st (If (mk (Local done_) TBool loc, [ st (Return None) ], []));
      st (If (call "import_begin" TBool [ text ], [], [ st (Return None) ]));
      st (Try (f.body, [ reset ], [], []));
      st (Assign (done_, mk (Bool true) TBool loc)); ends true ]
  end else
  [ st (If (mk (Local done_) TBool loc, [ st (Return None) ], []));
    st (Assign (done_, mk (Bool true) TBool loc));
    st (Try (f.body, [ reset ], [], [])) ]

let compile_func file (f : func) =
  cur_file := file;
  here_mod := f.fmod;
  in_init := f.name = Semantic.Names.hidden "init";
  if f.extern <> None || f.fast.type_params <> [] then ()   (* a generic one: its instances *)
  else begin
    let body = if f.name = "$init" then init_once f else f.body in
    let fc, n = compile_body ~coro:f.fast.is_async ~captures:f.captures ~captures_self:(f.captures_self <> None) ~captured_self:f.captures_self ~ret:f.fsig.ret ~self:false ~params:f.fsig.params body in
    let file = if f.name = "_snk_call" || String.starts_with ~prefix:"_snk_steps" f.name then "" else file in   (* (Exports.steps: no frame of the program's) *)
    emit_func ~link:(fn_link f) ~shown:(shown_name f) ?qual:(List.assq_opt f !qualnames) ~file ~defloc:f.floc_ ~nparams:n
      ~ptys:(List.map (fun (p : param) -> p.pvar.vty) f.fsig.params) ~params:f.fsig.params ~lents:(Semantic.Given.written (fun () -> Semantic.Given.func_lents f) f.fsig.params) ~ret:f.fsig.ret fc
  end

(* (of a generic class: the method of its instance cls, in its type arguments) *)
let compile_meth ?cls file (m : meth) =
  here_mod := m.mcls.cmod;
  in_init := false;
  cur_file := file;
  if m.mhost <> None || m.mast.type_params <> [] then ()
  else begin
    let owner = match cls with Some c -> c | None -> m.mcls in
    let link = match cls with Some c -> class_link c ^ "." ^ link_name m | None -> meth_link m in
    (* (of a constrained generic class: the combination of its instance's arguments) *)
    let m = match cls with
      | Some c when m.mmono <> [] ->
        let g = generic_of c in
        let key = List.concat (List.map2 (fun (p : A.type_param) t ->
            match p.tbound with Some { desc = A.Tuple _; _ } -> [ t ] | _ -> []) g.tparams c.targs) in
        (match List.find_opt (fun (k, _) -> List.length k = List.length key && List.for_all2 equal_ty k key) m.mmono with
         | Some (_, s) -> s
         | None -> unsupported m.mloc "this combination of a constrained generic's type arguments in the VM")
      | _ -> m in
    let fc, n = compile_body ~self:true ~self_ty:(TClass owner) ~ret:m.msig.ret ~params:m.msig.params m.mbody in
    emit_func ~link ~shown:(shown_meth m) ~qual:(written_name (generic_of m.mcls).cname ^ "." ^ shown_meth m) ~file:(meth_file m file) ~defloc:m.mloc ~nparams:n
      ~ptys:(List.map (fun (p : param) -> p.pvar.vty) m.msig.params) ~params:m.msig.params ~lents:(Semantic.Given.written (fun () -> Semantic.Given.meth_lents m) m.msig.params) ~ret:m.msig.ret fc
  end

(* -- generic instances -------------------------------------------------------------------- *)

let pending_instances : (unit -> unit) Queue.t = Queue.create ()
let requested_instances : (string, unit) Hashtbl.t = Hashtbl.create 8

let inst_link base tys = base ^ "[" ^ String.concat ", " (List.map link_ty tys) ^ "]"

let needs_instance link loc =
  not (Hashtbl.mem requested_instances link) && (!compiled_again loc || not (Hashtbl.mem on_device link))

(* the type parameters bound to the arguments while k runs (an instance's own: nothing of the
   instance that asked for it) *)
let with_subst loc (tps : A.type_param list) tys k =
  if List.length tps <> List.length tys then unsupported loc "this generic function's type arguments in the VM";
  if List.exists has_tvar tys then unsupported loc "a generic function called with a type parameter of a generic class in the VM";
  let saved = !tsubst in
  tsubst := List.combine (List.map (fun (p : A.type_param) -> p.tname) tps) tys;
  Fun.protect ~finally:(fun () -> tsubst := saved) k

(* the arguments of the constrained type parameters among tps (a combination's key: Check's
   monomorphise, whose unconstrained ones stay type parameters of the combination) *)
let constrained_args (tps : A.type_param list) tys =
  List.concat (List.map2 (fun (p : A.type_param) t ->
      match p.tbound with Some { desc = A.Tuple _; _ } -> [ t ] | _ -> []) tps tys)

(* a constrained generic's combination for these arguments (Hir.func.mono), checked again with them *)
let mono_of loc mono tys =
  match List.find_opt (fun (k, _) -> List.length k = List.length tys && List.for_all2 equal_ty k tys) mono with
  | Some (_, g) -> g
  | None -> unsupported loc "this combination of a constrained generic's type arguments in the VM"

let () =
  request_func := fun loc f tys ->
    let link = inst_link (fn_link f) tys in
    if needs_instance link f.floc_ then begin
      Hashtbl.replace requested_instances link ();
      let g = if f.mono = [] then f else mono_of loc f.mono (constrained_args f.fast.type_params tys) in
      let file = file_of_module f.fmod in
      Queue.push (fun () ->
          with_subst loc f.fast.type_params tys (fun () ->
              cur_file := file;
              here_mod := g.fmod; in_init := false;
              let fc, n = compile_body ~coro:g.fast.is_async ~captures:g.captures ~captures_self:(g.captures_self <> None) ~captured_self:g.captures_self ~ret:g.fsig.ret ~self:false ~params:g.fsig.params g.body in
              emit_func ~link ~shown:(shown_name f) ?qual:(List.assq_opt f !qualnames) ~file ~defloc:f.floc_ ~nparams:n
                ~ptys:(List.map (fun (p : param) -> p.pvar.vty) g.fsig.params) ~params:g.fsig.params ~lents:(Semantic.Given.written (fun () -> Semantic.Given.func_lents g) g.fsig.params) ~ret:g.fsig.ret fc))
        pending_instances
    end;
    link

let () =
  request_meth := fun loc owner m tys ->
    let link = inst_link (match owner with Some i -> class_link i ^ "." ^ link_name m | None -> meth_link m) tys in
    if needs_instance link m.mloc then begin
      Hashtbl.replace requested_instances link ();
      (* (the key: a constrained class's arguments, then the method's own constrained ones) *)
      let class_key = match owner with
        | Some i when m.mmono <> [] ->
          let gc = generic_of i in
          if List.length gc.tparams = List.length i.targs then constrained_args gc.tparams i.targs else []
        | _ -> [] in
      let g = if m.mmono = [] then m else mono_of loc m.mmono (class_key @ constrained_args m.mast.type_params tys) in
      let file = file_of_module m.mcls.cmod in
      let self_cls = match owner with Some i -> i | None -> m.mcls in
      Queue.push (fun () ->
          in_instance self_cls (fun () ->
          let outer = !tsubst in
          with_subst loc m.mast.type_params tys (fun () ->
              tsubst := !tsubst @ outer;
              cur_file := file;
              here_mod := g.mcls.cmod; in_init := false;
              let fc, n = compile_body ~self:true ~self_ty:(TClass self_cls) ~ret:g.msig.ret ~params:g.msig.params g.mbody in
              emit_func ~link ~shown:(shown_meth m) ~qual:(written_name (generic_of m.mcls).cname ^ "." ^ shown_meth m) ~file:(meth_file m file) ~defloc:m.mloc ~nparams:n
                ~ptys:(List.map (fun (p : param) -> p.pvar.vty) g.msig.params) ~params:g.msig.params ~lents:(Semantic.Given.written (fun () -> Semantic.Given.meth_lents g) g.msig.params) ~ret:g.msig.ret fc)))
        pending_instances
    end;
    link

let () =
  request_closure := fun _loc f ->
    let subst = !tsubst in
    let link = inst_link (fn_link f) (List.map snd subst) in
    if needs_instance link f.floc_ then begin
      Hashtbl.replace requested_instances link ();
      let file = !cur_file in
      Queue.push (fun () ->
          let saved = !tsubst in
          tsubst := subst;
          Fun.protect ~finally:(fun () -> tsubst := saved) (fun () ->
              cur_file := file;
              here_mod := f.fmod; in_init := false;
              let fc, n = compile_body ~coro:f.fast.is_async ~captures:f.captures ~captures_self:(f.captures_self <> None) ~captured_self:f.captures_self ~ret:f.fsig.ret ~self:false ~params:f.fsig.params f.body in
              emit_func ~link ~shown:(shown_name f) ?qual:(List.assq_opt f !qualnames) ~file ~defloc:f.floc_ ~nparams:n
                ~ptys:(List.map (fun (p : param) -> p.pvar.vty) f.fsig.params) ~params:f.fsig.params ~lents:(Semantic.Given.written (fun () -> Semantic.Given.func_lents f) f.fsig.params) ~ret:f.fsig.ret fc))
        pending_instances
    end;
    link

(* An iterator built-in's generator (request_iter): its code written here, its parameters the
   built-in's arguments. It has no lines (a traceback leaves it out, as CPython's shows no frame
   of the C code of map()...); its registers are traced conservatively. *)
let iter_generator loc op (tys : ty list) (owned : bool list) (y : ty) =
  let fc = new_fc ~echo:false in
  abc fc "GEN" 0 0 0;
  let n = List.length tys in
  let ps = List.init n (fun _ -> temp loc fc) in
  let p i = List.nth ps i in
  let one = temp loc fc in
  abx fc "LOADI" one (1 + 32768);
  let sent = temp loc fc in
  abc fc "LOADNIL" sent 0 0;
  let ends = ref [] in
  let calls = ref [] in
  (* where the program's code runs: an exception from it does not end the iterator, as CPython's
     (a handler of class -2, vm.cpp's goes_on; image version 29) *)
  let go_on call =
    let start = here fc in
    call ();
    calls := (start, here fc) :: !calls in
  (* the next value of the generator in register g into t (its end: to the generator's end) *)
  let next_of g =
    let t = temps loc fc 2 in
    go_on (fun () -> abc fc "RESUME" t g sent; word fc 1);
    ends := jump fc "JT" (t + 1) :: !ends;
    t in
  (* (a function of a loaded module takes and gives Anys: refused, as sort()'s: CallValue) *)
  if (op = "map" || op = "filter") && !Semantic.Front.loads then begin
    let t = temp loc fc in
    abc fc "MOV" t (p 0) 0;
    abx fc "CALLN" t 1;
    word fc (native "fn.typed")
  end;
  if op = "each" then (abc fc "DYN" (p 0) (p 0) 1; word fc (List.assoc "iter" dyn_ops));
  let top = here fc in
  (match op, tys with
   | "each", _ ->
     let t = next_of (p 0) in
     abc fc "YIELD" t 0 0;
     jump_to fc "LOOP" 0 top
   | ("dictiter0" | "dictiter1" | "dictiter2"), [ dt; TInt ] ->
     let w = temps loc fc 7 in
     abc fc "MOV" (w + 4) (p 0) 0;
     let top, jf, item = dict_walk_head ~size:(p 1) fc loc w (Char.code op.[8] - 48) dt in
     ends := jf :: !ends;
     abc fc "YIELD" item 0 0;
     jump_to fc "LOOP" 0 top
   | ("dictrev0" | "dictrev1" | "dictrev2"), [ dt; TInt; TInt ] ->
     (* w the dict, w + 1 the position, w + 2 its size when reversed() began *)
     let w = temps loc fc 3 in
     abc fc "MOV" w (p 0) 0;
     abc fc "MOV" (w + 2) (p 1) 0;
     let zero = temp loc fc in
     abx fc "LOADI" zero 32768;
     let c = temps loc fc 4 in
     abc fc "MOV" (w + 1) (p 2) 0;
     let top = here fc in
     for k = 0 to 2 do abc fc "MOV" (c + k) (w + k) 0 done;
     abx fc "CALLN" c 3;
     word fc (native "dict.prev_pos");
     abc fc "MOV" (w + 1) c 0;
     let jf = here fc in
     abc fc "JFGEI" (w + 1) zero 0;
     word fc 0;
     ends := jf :: !ends;
     let mode = Char.code op.[7] - 48 in
     abc fc "MOV" c w 0;
     abc fc "MOV" (c + 1) (w + 1) 0;
     abx fc "LOADI" (c + 2) (mode + 32768);
     (match base_ty dt, mode with
      | TDict (k, v), 2 -> abx fc "LOADI" (c + 3) (type_index loc (TTuple [ k; v ]) + 32768)
      | _ -> abx fc "LOADI" (c + 3) 32768);
     abx fc "CALLN" c 4;
     word fc (native "dict.item_at");
     walked_item fc loc mode dt c;
     abc fc "YIELD" c 0 0;
     jump_to fc "LOOP" 0 top
   | "iter", [ TList e ] ->
     let i = temp loc fc and len = temp loc fc and x = temp loc fc in
     abx fc "LOADI" i 32768;
     let top = here fc in
     abc fc "LLEN" len (p 0) 0;
     let j = here fc in
     abc fc "JFLTI" i len 0; word fc 0;
     ends := j :: !ends;
     list_abc fc "LGET" e x (p 0) i;
     abc fc "ADDI" i i one;
     abc fc "YIELD" x 0 0;
     jump_to fc "LOOP" 0 top
   | "reversed", [ TList e; TInt ] ->
     (* from the last item as reversed() found it (its length the second parameter); each step
        reads the list again, as CPython's reverse iterator *)
     let i = temp loc fc and len = temp loc fc and zero = temp loc fc and x = temp loc fc in
     abc fc "SUBI" i (p 1) one;
     abx fc "LOADI" zero 32768;
     let top = here fc in
     let j = here fc in
     abc fc "JFGEI" i zero 0; word fc 0;
     ends := j :: !ends;
     abc fc "LLEN" len (p 0) 0;
     let j = here fc in
     abc fc "JFLTI" i len 0; word fc 0;
     ends := j :: !ends;
     list_abc fc "LGET" e x (p 0) i;
     abc fc "SUBI" i i one;
     abc fc "YIELD" x 0 0;
     jump_to fc "LOOP" 0 top
   | "map", _ :: _ ->
     let base = temps loc fc n in
     List.iteri (fun i _ -> if i > 0 then (let t = next_of (p i) in abc fc "MOV" (base + i) t 0)) tys;
     abc fc "MOV" base (p 0) 0;
     go_on (fun () -> abc fc "CALLF" base (n - 1) 0);
     abc fc "YIELD" base 0 0;
     jump_to fc "LOOP" 0 top
   | "zip", _ ->
     let base = temps loc fc n in
     List.iteri (fun i _ -> let t = next_of (p i) in abc fc "MOV" (base + i) t 0) tys;
     let x = temp loc fc in
     abc fc "NEWTUP" x base n;
     word fc (tuple_type loc y);
     abc fc "YIELD" x 0 0;
     jump_to fc "LOOP" 0 top
   | "enumerate", [ _; _ ] ->
     let base = temps loc fc 2 in
     let t = next_of (p 0) in
     abc fc "MOV" (base + 1) t 0;
     abc fc "MOV" base (p 1) 0;
     abc fc "ADDI" (p 1) (p 1) one;
     let x = temp loc fc in
     abc fc "NEWTUP" x base 2;
     word fc (tuple_type loc y);
     abc fc "YIELD" x 0 0;
     jump_to fc "LOOP" 0 top
   | ("filter" | "filter_true"), _ ->
     let g = if op = "filter" then p 1 else p 0 in
     let t = next_of g in
     let x = temp loc fc in
     abc fc "MOV" x t 0;
     let c = temps loc fc 2 in
     if op = "filter" then begin
       abc fc "MOV" c (p 0) 0;
       abc fc "MOV" (c + 1) x 0;
       go_on (fun () -> abc fc "CALLF" c 1 0)
     end else abc fc "MOV" c x 0;
     let r = match op, List.hd tys with "filter", TFunc (_, r) -> r | _ -> y in
     if base_ty r <> TBool then (abc fc "TRUTH" c c 0; word fc (type_index loc r));
     let skip = jump fc "JF" c in
     abc fc "YIELD" x 0 0;
     patch fc skip (here fc);
     jump_to fc "LOOP" 0 top
   | _ -> unsupported loc "the iterator %s of %s in the VM" op (String.concat ", " (List.map ty_name tys)));
  let stop = here fc in
  fc.handlers <- fc.handlers @ List.rev_map (fun (a, b) -> { hstart = a; hend = b; htarget = top; hcls = -2; hreg = 0 }) !calls;
  (* its end, its close and an exception leaving it let go of the generators it owns, as
     CPython's drop of the iterator closes them *)
  let let_go () =
    List.iteri (fun i o -> if o then (let t = temps loc fc 2 in abc fc "RESUME" t (p i) (p i); word fc 5)) owned in
  List.iter (fun j -> patch fc j (here fc)) !ends;
  let_go ();
  abc fc "RET0" 0 0 0;
  if List.mem true owned then begin
    let e = temp loc fc in
    (* (from the instruction before the loop: where a close finds one that went on) *)
    fc.handlers <- fc.handlers @ [ { hstart = top - 1; hend = stop; htarget = here fc; hcls = -1; hreg = e } ];
    let_go ();
    abc fc "RERAISE" e 0 0
  end;
  fc

let () =
  request_iter := fun loc op tys owned y ->
    let link = inst_link ("$" ^ op ^ String.concat "" (List.map (fun o -> if o then "+" else "-") owned)) (tys @ [ y ]) in
    if not (Hashtbl.mem requested_instances link) then begin
      Hashtbl.replace requested_instances link ();
      let fc = iter_generator loc op tys owned y in
      emit_func ~link ~shown:op ~file:"" ~defloc:A.no_loc ~nparams:(List.length tys) ~ptys:(if !verified then tys else []) ~ret:(TIter y) fc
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
      if not f.fopts.finitvar then abc fc (setf_op c) 0 (field_index c.cloc c f.fname) (1 + i)) inits;
  List.iter (fun (f : field) ->
      if not f.fopts.finit then
        match (f.fopts.ffactory_x, f.fdefault) with
        | Some e, _ -> let r = expr fc e in abc fc (setf_op c) 0 (field_index c.cloc c f.fname) r
        (* a default without init: CPython's class attribute, which __init__ leaves; stored, but
           not recorded as set where the object records it (a read finds it as the default) *)
        | None, Some e -> let r = expr fc e in abc fc "SETF" 0 (field_index c.cloc c f.fname) r
        | None, None -> ()) (generic_of c).dfields;
  (match find_method c "__post_init__" with
   | Some m ->
     (* __post_init__(self, *the InitVars) *)
     let ivs = List.filteri (fun _ (f : field) -> f.fopts.finitvar) inits in
     let base = temps c.cloc fc (1 + List.length ivs) in
     abc fc "MOV" base 0 0;
     List.iteri (fun j (f : field) ->
         let i = let rec go k = function g :: r -> if g == f then k else go (k + 1) r | [] -> assert false in go 0 inits in
         abc fc "MOV" (base + 1 + j) (1 + i) 0) ivs;
     abc fc "CALL" base (1 + List.length ivs) 0;
     word fc (funcref (mlink c m))
   | None -> ());
  abc fc "RET0" 0 0 0;
  (* its parameters' names and defaults, for dynamic code's calls of the class (a default_factory's
     value is none of the image's constants: such a call must pass it) *)
  let params = if Hashtbl.length Semantic.Types.dynamic_mods = 0 then [] else
      List.map (fun (p : param) ->
          if not (Semantic.Decl.is_factory_default p.pdefault) then p
          else { p with pdefault = Option.bind (List.find_opt (fun (f : field) -> Syntax.Own_member.unmarked f.fname = p.pname) inits) (fun f -> f.fopts.ffactory_x) })
        (Semantic.Decl.dc_init_params c) in
  (* (... which this function of the image makes, a new one each call) *)
  if params <> [] then
    List.iter (fun (f : field) -> match f.fopts.ffactory_x with
        | Some e ->
          let mk = new_fc ~echo:false in
          let r = expr mk e in
          abc mk "RET" r 0 0;
          emit_func ~link:(dc_init_link c ^ ".$make_" ^ f.fname) ~shown:(Semantic.Names.hidden "make") ~file ~defloc:c.cloc ~nparams:0 ~ret:f.fty mk
        | None -> ()) inits;
  emit_func ~makes:false ~params ~link:(dc_init_link c) ~shown:"__init__" ~qual:(written_name (generic_of c).cname ^ ".__init__") ~file ~defloc:c.cloc ~nparams:(1 + List.length inits)
    ~ptys:(List.map (fun (f : field) -> f.fty) inits) ~ret:TNone fc

(* An object of a plain class of dynamic code carries the attributes set after __init__ (`p.y = 5`)
   in one more field, "<attrs>": an Any, a dict of them once one is set. *)
let rec carries_attrs (c : cls) =
  let rec plain (c : cls) = match c.base with None -> true | Some b -> if b.cbuiltin then subclass b Semantic.Exceptions.base_exc else plain b in
  (match c.base with Some b when not b.cbuiltin -> carries_attrs b | _ -> false)
  || (Hashtbl.mem Semantic.Types.dynamic_mods c.cmod && plain c && Semantic.Decl.has_dict c
      && (let g = generic_of c in not (g.dataclass && (g.frozen || g.dslots))))

(* A tag or a metadata value (N5) in the image: 0, then its constant (1 + its index; 0 for None)
   and its type; or 1, a value struct's classref, its type and its fields' values in order *)
let rec tag_value b loc (v : tagv) =
  let scalar k t = Buffer.add_uint8 b 0; u32 b k; u32 b (type_index loc t) in
  match v with
  | TagInt n -> scalar (1 + const_index (KInt n)) TInt
  | TagFloat (f, _) -> scalar (1 + const_index (KFloat f)) TFloat
  | TagBool x -> scalar (1 + const_index (KInt (if x then 1L else 0L))) TBool
  | TagStr s -> scalar (1 + const_index (KStr s)) TStr
  | TagNone -> scalar 0 TNone
  | TagEnum (en, i) ->
    let w = if Hir.is_flag en then (match snd (List.nth en.members i) with EInt n -> n | EStr _ -> unsupported loc "a Flag of str values in the VM") else Int64.of_int i in
    scalar (1 + const_index (KInt w)) (TEnum en)
  | TagValue (c, vs) ->
    Buffer.add_uint8 b 1; u32 b (classref c); u32 b (type_index loc (TClass c));
    u32 b (List.length vs); List.iter (tag_value b loc) vs

(* a class default getattr reads (a ClassVar's, an InitVar's): its constant (1 + its index; 0 for
   None) and its type; None where it is no constant *)
let rec member_const (x : expr) =
  match x.e, base_ty x.ty with
  | (ToUnion (_, a) | Widen a | Call (Builtin { bk = AnyBox; _ }, [ a ], _)), _ -> member_const a
  | Int i, TFloat -> Some (1 + const_index (KFloat (Int64.to_float i)), TFloat)
  | ToFloat { e = Int i; _ }, _ -> Some (1 + const_index (KFloat (Int64.to_float i)), TFloat)
  | Int i, _ -> Some (1 + const_index (KInt i), TInt)
  | Float (f, _), _ -> Some (1 + const_index (KFloat f), TFloat)
  | Str t, _ -> Some (1 + const_index (KStr t), TStr)
  | Bool v, _ -> Some (1 + const_index (KInt (if v then 1L else 0L)), TBool)
  | None_, _ -> Some (0, TNone)
  | _ -> None

(* The fields of c's objects as the image records them: its own and its bases' (each in its type
   arguments), then the hidden ones (its attributes' dict, its fields' order, its "<set>" bits,
   a TypedDict's keys, a FieldInfo's entry), each with its type. *)
let class_fields (c : cls) =
  let rec typed_fields (x : cls) =
    (match base_of x with Some bx when not bx.cbuiltin && bx.chost = None -> typed_fields bx | _ -> [])
    @ in_instance x (fun () -> List.map (fun (f : field) -> (Semantic.Stdmods.name_in_dynamic_code (generic_of x) f.fname, type_index f.floc (resolve f.fty))) (generic_of x).fields) in
  let fields = typed_fields c
               @ (if carries_attrs c then [ ("<attrs>", type_index c.cloc TAny) ] else [])
               @ (if tracked c then [ ("<order>", type_index c.cloc (TList TInt)) ] else [])
               (* (a TypedDict's keys, in the order they were added: its repr and == are a dict's) *)
               @ (if is_typeddict c then [ ("<keys>", type_index c.cloc (TList TInt)) ] else [])
               (* (a reflect.FieldInfo's entry in its class's fields() list, for tag() and tags()) *)
               @ (if c == Semantic.Reflect_types.field_info then [ ("<field>", type_index c.cloc TInt) ] else []) in
  (* (its "<set>" bits: 60 to an int word, as many words as it has fields) *)
  if tracked c then fields @ List.init ((List.length fields + 59) / 60) (fun _ -> ("<set>", type_index c.cloc TInt)) else fields

(* What the class [c] has of the field [f], its default: as member_const has it. One that is no constant: the name of the
   __init__ that has it as its parameter's, with no type; None: there is none *)
let class_value_of (c : cls) (f : field) =
  match Option.bind f.fdefault member_const with
  | Some (k, t) -> Some (k, Some t)
  | None ->
    Option.map (fun (k : cls) -> (1 + const_index (KStr (!private_link (dc_link c k))), None))
      (List.find_opt (fun (k : cls) ->
           let g = generic_of k in
           g.dataclass && g.dinit <> None && List.memq f (Semantic.Decl.dc_init_fields g)) (Semantic.Unset.chain c))

let emit_class (c : cls) =
  let g = generic_of c in
  if tracked c && List.exists (fun (k : cls) -> (not k.dataclass) && List.exists (fun (f : field) -> f.fdefault <> None) k.fields) (Semantic.Unset.chain c) then
    unsupported c.cloc "a class attribute of a class whose fields may not be set in the VM";
  (* a method the C++ path writes itself (a dataclass's __str__) is not in the image *)
  (* (a generic method has no slot: each call names its instance) *)
  let find_method c n = match find_method c n with
    | Some m when m.mhost = None && not (is_default_text m) && m.mast.type_params = [] -> Some m
    | _ -> None in
  let b = Buffer.create 128 in
  str b (!private_link (class_link c));
  str b (written_name g.cname);
  str b (match Hir.class_module c with Some p -> p | None -> "__main__");
  str b (written_name (exc_type_name c));
  let base_link = match base_of c with Some bc -> class_link bc | None -> "" in
  str b (match base_of c with Some bc when not (bc.cbuiltin || bc.chost <> None) -> !private_link base_link | _ -> base_link);
  let fields = class_fields c in
  u32 b (List.length fields);
  (* (each name with a NUL after it: read where the image is; image version 20) *)
  (* (a standard module's private one that CPython's class has not is not found by name) *)
  let beside n = Hir.own_beside c n || Hir.has_ours c n in
  List.iter (fun (n, t) -> str b (if beside n then "<" ^ n ^ ">" else n); Buffer.add_char b '\000'; u32 b t) fields;
  (* the generated __repr__ and __eq__ (the nearest dataclass's, unless a class below it has its
     own): the fields they show and compare, as indices of the object's *)
  let rec nearest_dc (x : cls) =
    if (generic_of x).dataclass then Some x
    else match x.base with Some b when not b.cbuiltin -> nearest_dc b | _ -> None in
  let index_of name =
    let rec go i = function (n, _) :: _ when n = name -> i | _ :: r -> go (i + 1) r | [] -> unsupported c.cloc "the field %s of %s" name c.cname in
    go 0 fields in
  (* (a class's own __repr__ or __eq__ wins when it is the dataclass's or below it; one made with
     repr=False or eq=False inherits what the dataclass above it generated) *)
  let generated flag n =
    let rec nearest (x : cls) =
      let g = generic_of x in
      if List.exists (fun (m : meth) -> m.mname = n) g.methods && Option.is_some (find_method x n) then None
      else if g.dataclass && flag g then Some x
      else match x.base with Some b when not b.cbuiltin -> nearest b | _ -> None in
    nearest c in
  let gen_fields dc keep =
    List.filter_map (fun (f : field) -> if keep f && not f.fopts.finitvar then Some (index_of f.fname) else None) (generic_of dc).dfields in
  let repr_gen = generated (fun g -> g.drepr) "__repr__" in
  let eq_gen = generated (fun g -> g.deq) "__eq__" in
  (* a NamedTuple with an __eq__ of its own, or one below it: a tuple of its fields all the same *)
  let own_eq_tuple =
    let rec nearest (x : cls) = if is_namedtuple x then Some x else match x.base with Some b when not b.cbuiltin -> nearest b | _ -> None in
    if eq_gen = None then nearest c else None in
  (* the generated __hash__ (eq and frozen, or unsafe_hash): its eq fields' as a tuple's *)
  let hash_gen = match eq_gen with
    | Some x -> ((generic_of x).dhash || Hir.is_namedtuple x) && generated (fun g -> g.deq) "__hash__" <> None
    | None -> false in
  (* reflection's facts (Semantic.Unset): closed (an absent name is CPython's answer), slots
     (vars() is a TypeError), and vars()'s order where every object has every field *)
  let closed = Semantic.Unset.closed g in
  let rec field_facts (x : cls) =
    (match base_of x with Some bx when not bx.cbuiltin && bx.chost = None -> field_facts bx | _ -> [])
    @ in_instance x (fun () ->
        let gx = generic_of x in
        List.map (fun (f : field) ->
            let w = match resolve f.fty with
              | TFixed k -> (match k with I8 -> 0 | I16 -> 1 | I32 -> 2 | I64 -> 3 | U8 -> 4 | U16 -> 5 | U32 -> 6 | U64 -> 7 | F32 -> 8 | F64 -> 9)
              | _ -> 255 in
            let kind, opt, opaque = reflect_kind (resolve f.fty) in
            let opt = (if opt then 1 else 0) lor (if opaque then 2 else 0) in
            (* (its declared type without `| None`, as its text: reflect.get_list() and get_dict()
               compare it, where the VM's types would take an Enum or an i32 for an int) *)
            let decl = match resolve f.fty with
              | TOptional a | TUnion [ a; TNone ] | TUnion [ TNone; a ] -> a
              | t -> t in
            let decl = match decl with TList _ | TDict _ -> const_index (KStr (ty_name decl)) | _ -> 0xffffffff in
            (w, gx.dataclass && List.exists (fun (d : field) -> d.fname = f.fname) gx.dfields, kind, opt, decl)) gx.fields) in
  let facts = field_facts c in
  (* (of a class of a module that programs load: its dataclass's fields alone, which either side's dataclasses functions ask for) *)
  let in_loaded = !Semantic.Front.loaded <> None in
  let facts_needed = (nearest_dc c <> None && (in_loaded || !Semantic.Front.loads || Hashtbl.mem Semantic.Types.dynamic_mods "_dyn_dataclasses"))
                     || not in_loaded && !Hir.program_reflects && (List.exists (fun (w, a, _, _, _) -> w <> 255 || a) facts || nearest_dc c <> None) in
  let rec slots (k : cls) = (generic_of k).dslots || (Semantic.Decl.declared_slots k <> None && not (Semantic.Decl.has_dict k)) || (match k.base with Some b when not b.cbuiltin -> slots b | _ -> false) in
  let order =
    let names = Semantic.Unset.vars_order g in
    let all = List.filter (fun (n, _) -> n.[0] <> '<') fields in
    if List.sort Stdlib.compare names = List.sort Stdlib.compare (List.map fst all) then Some (List.map index_of names) else None in
  Buffer.add_uint8 b ((if repr_gen <> None then 1 else 0) lor (if eq_gen <> None || own_eq_tuple <> None then 2 else 0) lor (if closed then 4 else 0)
                      lor (if slots c then 8 else 0) lor (if order <> None then 16 else 0) lor (if hash_gen then 32 else 0)
                      lor (if List.exists (fun (k : cls) -> k.dataclass && k.frozen) (Semantic.Unset.chain c) then 64 else 0)
                      lor (if facts_needed then 128 else 0));
  let write_fields dc bits keep = Option.iter (fun dc -> let l = gen_fields dc keep in u32 b (List.length l lor bits dc); List.iter (u32 b) l) dc in
  write_fields repr_gen (fun _ -> 0) (fun f -> f.fopts.frepr);
  (* (the count's bit 30: @dataclass(order=True), for a comparison of dynamic code; image version 23;
     bit 29: a NamedTuple, which dynamic code takes as a tuple too; bit 28: one whose == is its class's own,
     so that these are its fields only; image version 26) *)
  write_fields eq_gen (fun x -> (if (generic_of x).dorder then 1 lsl 30 else 0) lor (if is_namedtuple x then 1 lsl 29 else 0)) (fun f -> f.fopts.fcompare);
  write_fields own_eq_tuple (fun _ -> 3 lsl 28) (fun _ -> true);
  (match order with Some l -> u32 b (List.length l); List.iter (u32 b) l | None -> ());
  (* reflect.set()'s facts of each field: its fixed width (0 i8 ... 7 u64, 8 f32, 9 f64; 255
     none) and whether its class body annotates it (a dataclass's field) *)
  if facts_needed then begin
    u32 b (List.length fields);
    List.iteri (fun i _ ->
        let w, a, k, o, t = if i < List.length facts && not in_loaded then List.nth facts i else (255, false, Semantic.Reflect_types.kind_index "ANY", 0, 0xffffffff) in
        Buffer.add_uint8 b w; Buffer.add_uint8 b (if a then 1 else 0); Buffer.add_uint8 b k; Buffer.add_uint8 b o; u32 b t) fields;
    (* fields()' list (the nearest dataclass's fields, as reflect.fields() and
       dataclasses.fields() give them): each its index in the object, its field() options (1
       init, 2 repr, 4 compare, 8 hash, 16 hash None, 32 kw_only, 64 a default or what makes it), its Annotated extras and its
       metadata *)
    let listed = match nearest_dc c with Some x -> List.map (fun (f : field) -> f.fname) (Hir.dc_fields x) | None -> [] in
    let rec record (k : cls) name =
      let g = generic_of k in
      match List.find_opt (fun (f : field) -> f.fname = name && not f.fopts.finitvar) (g.dfields @ g.fields) with
      | Some f -> f
      | None -> (match k.base with Some bk when not bk.cbuiltin -> record bk name | _ -> unsupported c.cloc "the field %s of %s" name c.cname) in
    Buffer.add_uint8 b (if nearest_dc c <> None then 1 else 0);
    u32 b (List.length listed);
    List.iter (fun name ->
        let f = record c name in
        let o = f.fopts in
        u32 b (index_of name);
        Buffer.add_uint8 b ((if o.finit then 1 else 0) lor (if o.frepr then 2 else 0) lor (if o.fcompare then 4 else 0)
                            lor (if o.fhash = Some true then 8 else 0) lor (if o.fhash = None then 16 else 0) lor (if o.fkw_only then 32 else 0) lor (if (in_loaded || !Semantic.Front.loads) && (f.fdefault <> None || o.ffactory <> None) then 64 else 0));
        let o = if in_loaded then { o with ftags = []; fmeta = [] } else o in
        u32 b (List.length o.ftags); List.iter (tag_value b f.floc) o.ftags;
        u32 b (List.length o.fmeta); List.iter (fun (key, v) -> str b key; tag_value b f.floc v) o.fmeta) listed
  end;
  (* the names of its other members (methods, class variables, InitVars), each with its kind:
     1 a method, 2 a ClassVar, 3 an InitVar with a class default, 4 one without, 5 a property, 6 a static or class method,
     7 a class's variable that the program sets, in a build for tests (dynamic.inc, dyn_setattr), 8 there too `__slots__` and the
     names in it (refused_slot), 9 a field that an object may lack, in a program that imports pickle *)
  let members =
    let rec up (k : cls) acc =
      let g = generic_of k in
      let own = List.filter_map (fun (m : meth) -> if m.mname.[0] = '_' && String.length m.mname > 1 && m.mname.[1] = '_' || Semantic.Names.is_hidden m.mname then None
                                    else Some (m.mname, if is_user_property m then 5 else if is_class_level m then 6 else 1)) g.methods
                @ List.filter_map (fun (f : field) -> if f.fopts.finitvar then Some (f.fname, if f.fdefault <> None then 3 else 4) else None) g.dfields
                @ List.map (fun (k : Hir.const) -> (k.Hir.kname, 2)) g.classvars @ List.map (fun (n, h) -> (n, if !Semantic.Context.test_names <> None && Hashtbl.mem Hir.rebound_vars (g.cmod, h) then 7 else 2)) g.moved
                @ (if !Semantic.Context.test_names <> None then List.map (fun n -> (n, 8)) (Semantic.Decl.slot_names g) else []) in
      let own = List.map (fun (n, k) ->
          (* a ClassVar's or an InitVar's class default: a constant and its type, as getattr reads it *)
          let value = match k with
            | 2 -> Option.map (fun (x : Hir.const) -> x.kvalue) (List.find_opt (fun (x : Hir.const) -> x.Hir.kname = n) g.classvars)
            | 3 -> Option.join (Option.map (fun (f : field) -> f.fdefault) (List.find_opt (fun (f : field) -> f.fname = n) g.dfields))
            | _ -> None in
          (n, k, Option.map (fun (k, t) -> (k, Some t)) (Option.bind value member_const))) own in
      let acc = List.fold_left (fun a ((n, _, _) as m) -> if List.exists (fun (x, _, _) -> x = n) a then a else a @ [ m ]) acc own in
      match g.base with Some b when not b.cbuiltin && b.chost = None -> up b acc | _ -> acc in
    up c [] in
  let members = List.filter (fun (n, _, _) -> not (beside n)) members in
  (* ... and in a program with dynamic code each field that the class itself has a default of (Hir.class_field_of): 3 too *)
  let members = if Hashtbl.length Semantic.Types.dynamic_mods = 0 then members else
      members @ List.filter_map (fun (n, _) ->
          if n.[0] = '<' || beside n || List.exists (fun (x, _, _) -> x = n) members then None
          else Option.map (fun (f : field) -> (n, 3, class_value_of c f)) (Hir.class_field_of c n)) fields in
  (* ... and for pickle each that an object may lack (Hir.cls.maybe_unset): 9 *)
  let members = if not (Hashtbl.mem Semantic.Types.dynamic_mods "pickle") then members else
      let lacking = List.concat_map (fun (k : cls) -> k.maybe_unset) (Semantic.Unset.chain c) in
      members @ List.filter_map (fun (n, _) -> if List.mem n lacking then Some (n, 9, None) else None) fields in
  u32 b (List.length members);
  List.iter (fun (n, k, v) ->
      str b n; Buffer.add_uint8 b k;
      if k = 2 || k = 3 then
        match v with
        | Some (ki, t) -> u32 b ki; u32 b (match t with Some t -> type_index c.cloc t | None -> 0xffffffff)
        | None -> u32 b 0; u32 b 0xffffffff) members;
  (* the class defaults a read of a field not set finds (Hir.class_default_of): the field's
     index and its constant (1 + its index; 0 for None) *)
  let defaults =
    if not (tracked c) then []
    else List.filter_map (fun (n, _) ->
        if n.[0] = '<' then None
        else match Hir.class_default_of c n with
          | None -> None
          | Some f ->
            (* (the constant that an Any field's box is made of has its type beside it) *)
            let boxed = match f.fdefault, base_ty f.fty with
              | Some { e = Call (Builtin { bk = AnyBox; _ }, [ { e = (Int _ | Float _ | Bool _ | Str _); _ } as x ], _); _ }, TAny -> Some x
              | _ -> None in
            let k = match (match boxed with Some _ -> boxed | None -> f.fdefault), (match boxed with Some x -> x.ty | None -> base_ty f.fty) with
              | Some { e = (Int x | ToFloat { e = Int x; _ }); _ }, TFloat -> 1 + const_index (KFloat (Int64.to_float x))
              | Some { e = Int x; _ }, _ -> 1 + const_index (KInt x)
              | Some { e = Float (x, _); _ }, _ -> 1 + const_index (KFloat x)
              | Some { e = Bool x; _ }, _ -> 1 + const_index (KInt (if x then 1L else 0L))
              | Some { e = Str x; _ }, _ -> 1 + const_index (KStr x)
              | Some { e = None_; _ }, _ -> 0
              | _ -> unsupported c.cloc "the class default of %s.%s (not a constant) in the VM" c.cname n in
            Some (index_of n, k, match boxed with Some x -> type_index c.cloc x.ty | None -> 0xffffffff)) fields in
  u32 b (List.length defaults);
  List.iter (fun (i, k, t) -> u32 b i; u32 b k; u32 b t) defaults;
  let names = vtable_names c in
  u32 b (List.length names);
  List.iter (fun n -> match plain_method c n with Some m -> str b (!private_link (mlink c m)) | None -> str b "") names;
  str b (match find_method c "__repr__" with Some m -> !private_link (mlink c m) | None -> "");
  str b (match find_method c "__str__" with Some m -> !private_link (mlink c m) | None -> "");
  !img.classes <- (class_link c, base_link, b) :: !img.classes;
  !img.nclasses <- !img.nclasses + 1

(* -- the image ------------------------------------------------------------------------- *)

(* What tells the images of one compiler and VM from another's of the same version: a hash (FNV-1a) of the
   instructions' names in order (runtime/vm/loading.inc has the same) *)
let instructions_hash () =
  Array.fold_left (fun h name -> String.fold_left (fun h c -> ((h lxor Char.code c) * 16777619) land 0xffffffff) h (name ^ " ")) 2166136261 ops

(* Whether the program or the module written imports modules while it runs *)
let loads_modules () = List.exists (String.starts_with ~prefix:"import.") (items !img.natives)

(* The end of a loaded module's image, and of a program's that loads some: each module's names and what they stand
   for (Front.exports), for importlib.import_module. A name: its kind (0 a variable, of the table of globals; 1 a function
   and 2 a class, by their references; 3 a module, its name a constant; 4 a constant, its type where the others have their line; 5 something of the
   program's that only its own code can use), its place, and the line that binds it. Interned before the image is written. *)
(* Whether a module that the program loads may set the variable of one of its modules (Driver.Settable) *)
let settable : (string -> string -> bool) ref = ref (fun _ _ -> false)
(* What a loaded module has of a generic function: its instance of Any, or why it has none (Driver.Exports.offer); the instances' links *)
let offer : (Semantic.Front.export_target -> [ `Instance of func | `Refused of string | `Plain ]) ref = ref (fun _ -> `Plain)
let offered : (string * string, string) Hashtbl.t = Hashtbl.create 4
let request_offered () =
  Hashtbl.reset offered;
  List.iter (fun (e : Semantic.Front.export) ->
      if e.shown then List.iter (fun (_, t, _) -> match t, !offer t with
          | Semantic.Front.Defined (m, x), `Instance f when not (Hashtbl.mem offered (m, x)) ->
            Hashtbl.replace offered (m, x) (!request_func A.no_loc f (List.map (fun _ -> TAny) f.fast.type_params))
          | _ -> ()) e.binds) !Semantic.Front.exports

let exports_table ~name (p : program) =
  let b = Buffer.create 256 in
  let shown = !Semantic.Front.exports in
  u32 b (instructions_hash ());
  str b name;
  str b (if name = "" || !Syntax.Loaded.source = "" then "" else "snakehead-source " ^ !Syntax.Loaded.source ^ "\n");   (* (found in the file by that) *)
  u32 b (List.length shown);
  List.iter (fun (e : Semantic.Front.export) ->
      str b e.of_module;
      let items_of cname = match List.find_opt (fun (m : module_) -> m.mod_name = cname) p.modules with Some m -> m.items | None -> [] in
      let start = List.find_map (function IFunc f when f.name = "$init" -> Some f | _ -> None) (items_of e.in_cpp) in
      u32 b (match start with Some f when e.shown -> 1 + funcref (fn_link f) | _ -> 0);
      Buffer.add_uint8 b (if e.shown then 1 else 0);
      let word (kind, at, ty) = Buffer.add_uint8 b kind; u32 b at; u32 b ty in
      u32 b (List.length e.binds);
      List.iter (fun (n, target, line) ->
          str b n;
          word (match target with
              | Semantic.Front.Module m -> (3, const_index (KStr m), line)
              | Unnamed | Unseen -> (5, 0, 0)
              | Defined (cname, x) ->
                (* (an Enum of typed code: the form that dynamic code has of it) *)
                let cname = if Hashtbl.mem Semantic.Enum_twins.has (cname, x) then Semantic.Enum_twins.twin_cname cname else cname in
                let link = !private_link (device_module cname ^ "." ^ device_name cname x) in
                match Hashtbl.find_opt !img.globals.idx link with
                | Some g -> ((if !verified || !settable e.of_module n then 0 else 9), g, line)
                | None ->
                  let found = List.find_map (function
                      | IFunc f when f.name = x && f.fast.type_params = [] && f.extern = None -> Some (1, funcref (fn_link f), line)
                      | IClass c when c.cname = x && c.chost = None && not (is_generic_cls c) -> Some (2, classref c, line)
                      | IConst { kname; kvalue; kty; _ } when kname = x -> (
                        let ty () = type_index A.no_loc kty in
                        match kvalue.e with
                        | Int n -> Some (4, const_index (KInt n), ty ())
                        | Float (f, _) -> Some (4, const_index (KFloat f), ty ())
                        | Str s -> Some (4, const_index (KStr s), ty ())
                        | _ -> None)
                      | _ -> None) (items_of cname) in
                  match found, Hashtbl.find_opt offered (cname, x) with
                  | Some w, _ -> w
                  | None, Some link -> (1, funcref link, line)
                  | None, None -> (match !offer target with `Refused why -> (5, 1 + const_index (KStr why), 0) | _ -> (5, 0, 0)))) e.binds) shown;
  b

(* A function's code and tables, after its record's head *)
let put_code b (r : Image_inline.raw) =
  u32 b (Array.length r.words);
  while Buffer.length b land 3 <> 0 do Buffer.add_uint8 b 0 done;
  Array.iter (u32 b) r.words;
  u32 b (List.length r.lines);
  List.iter (fun (pc, l) -> u32 b pc; u32 b l) r.lines;
  u32 b (List.length r.catches);
  List.iter (fun (s, e, t, c, reg) -> u32 b s; u32 b e; u32 b t; u32 b c; u16 b reg; u16 b 0) r.catches;
  u32 b (List.length r.types);
  List.iter (fun (r, i) -> u16 b r; u16 b 0; u32 b i) r.types

(* The image is for a board's firmware (--uses): its flash is small *)
let for_board = ref false

(* Small functions in the place of their calls (inline.ml), but where SNAKEHEAD_VM_INLINE is 0. `small`, and on a board: only
   those that take about as much room as their call *)
let inline_small ~calls how =
  let im = !img in
  let call = List.assoc "call" dyn_ops and meth = List.assoc "callmethod" dyn_ops in
  Image_inline.dyn_call := (fun w -> w land 255 = call || w land 255 = meth);
  let types = Array.of_list (items im.types) in
  Image_inline.plain_type := (fun t -> match types.(t) with DInt | DFloat | DBool | DStr -> true | _ -> false);
  let natives = Array.of_list (items im.natives) in
  let calm = [ "math."; "str."; "int."; "float."; "random."; "b."; "arr."; "time." ] in
  let plain t = t < Array.length types && !Image_inline.plain_type t in
  Image_inline.quiet := (fun o words ->
      let w = match words with w :: _ -> w | [] -> 0 in
      match o with
      | "CALLN" -> List.exists (fun p -> String.starts_with ~prefix:p natives.(w)) calm || List.mem natives.(w) [ "exc.setargs"; "dict.get"; "dict.len"; "list.pop"; "chr"; "ord"; "round"; "divmod_f"; "max2_i"; "min2_i"; "max2_f"; "min2_f" ]
      | "EQT" | "ORD" | "LIN" | "LFIND" -> plain (w land 0x3fffffff)
      | _ -> false);
  Image_inline.limit := (if how = "small" || !for_board then 6 else 60);
  let looks = [ "str.count"; "str.endswith"; "str.find"; "str.index"; "str.is"; "str.rfind"; "str.rindex"; "str.startswith" ] in
  Image_inline.looks_native := (fun w -> List.exists (fun p -> String.starts_with ~prefix:p natives.(w)) looks);
  let funcs = Image_inline.run ~calls ~ops ~op_of:op ~refs:(Array.of_list (items im.funcrefs)) (List.map (fun (_, _, r) -> r) im.funcs) in
  im.funcs <- List.map2 (fun (hd, at, _) r -> (hd, at, r)) im.funcs funcs
(* What a program gives the modules that it loads beside its own (Semantic.Given_std): the image of the standard modules that it
   does not import itself (none: ""), their names, and the modules that it refuses *)
type beside = { image : string; names : string list; refused : string list }
let beside = ref { image = ""; names = []; refused = [] }

let add_beside b =
  let { image; names; refused } = !beside in
  str b (String.concat " " names);
  str b (String.concat " " refused);
  u32 b (String.length image);
  (* (loaded where it is: on 4 bytes) *)
  while Buffer.length b mod 4 <> 0 do Buffer.add_uint8 b 0 done;
  Buffer.add_string b image

(* The last image's table of places, where one is wanted (Places) *)
let places = ref ""

let write_image ?exports ~entry () =
  let how = Option.value (Sys.getenv_opt "SNAKEHEAD_VM_INLINE") ~default:"" in
  (* (a module loaded can put another function in one's place; what a loaded module's own code does is proved before it runs, but for a str that grows) *)
  let calls = how <> "0" && exports = None && not (loads_modules ()) in
  if calls || not !verified then inline_small ~calls how;
  let im = !img in
  let b = Buffer.create 4096 in
  u32 b 0x43424853;
  u16 b 39;
  u16 b (match exports with None -> 0 | Some _ -> if !verified then 1 else 2);   (* (1 a module's, 2 a program's with its table of modules) *)
  let consts = items im.consts in
  u32 b (List.length consts);
  List.iter (function
      | KInt n -> Buffer.add_uint8 b 0; Buffer.add_int64_le b n
      | KFloat f -> Buffer.add_uint8 b 1; Buffer.add_int64_le b (Int64.bits_of_float f)
      | KRaw n -> Buffer.add_uint8 b 1; Buffer.add_int64_le b n
      | KStr s -> Buffer.add_uint8 b 2; str b s
      | KBytes s -> Buffer.add_uint8 b 3; str b s) consts;
  let types = items im.types in
  u32 b (List.length types);
  List.iter (fun d ->
      match d with
      | DInt -> Buffer.add_uint8 b 0 | DFloat -> Buffer.add_uint8 b 1 | DBool -> Buffer.add_uint8 b 2
      | DNone -> Buffer.add_uint8 b 3 | DStr -> Buffer.add_uint8 b 4
      | DList (e, k) -> Buffer.add_uint8 b 5; u32 b e; Buffer.add_uint8 b k
      | DDict (k, v) -> Buffer.add_uint8 b 6; u32 b k; u32 b v
      | DClass c -> Buffer.add_uint8 b 7; u32 b c
      | DOpt e -> Buffer.add_uint8 b 8; u32 b e
      | DTuple ts -> Buffer.add_uint8 b 9; u32 b (List.length ts); List.iter (u32 b) ts
      | DExc -> Buffer.add_uint8 b 10 | DGen -> Buffer.add_uint8 b 11 | DFn -> Buffer.add_uint8 b 12
      | DAny -> Buffer.add_uint8 b 13
      | DAnyOf ts -> Buffer.add_uint8 b 18; u32 b (List.length ts); List.iter (u32 b) ts
      | DTupleOf e -> Buffer.add_uint8 b 14; u32 b e
      | DView (t, m) -> Buffer.add_uint8 b 16; u32 b t; u32 b m
      | DType -> Buffer.add_uint8 b 17
      | DKind k -> Buffer.add_uint8 b 19; Buffer.add_uint8 b k
      | DUnion ts -> Buffer.add_uint8 b 21; u32 b (List.length ts); List.iter (u32 b) ts
      | DProtocol (n, ms) -> Buffer.add_uint8 b 22; u32 b n; u32 b (List.length ms); List.iter (u32 b) ms
      | DBytes k -> Buffer.add_uint8 b 20; Buffer.add_uint8 b k
      | DSteps y -> Buffer.add_uint8 b 23; u32 b y
      | DShared (k, v) -> Buffer.add_uint8 b 24; u32 b k; u32 b v
      | DFnOf (ps, r) -> Buffer.add_uint8 b 25; u32 b r; u32 b (List.length ps); List.iter (u32 b) ps
      | DEnum (n, k, ms, sf, rf, tw) ->
        Buffer.add_uint8 b 15; u32 b n; u32 b k; u32 b (List.length ms); List.iter (fun (a, v) -> u32 b a; u32 b v) ms; u32 b sf; u32 b rf; u32 b tw) types;
  u32 b im.nfuncs;
  List.iter (fun (hd, regs_at, (r : Image_inline.raw)) ->
      let hd = Buffer.to_bytes hd in
      Bytes.set_uint16_le hd regs_at r.count;
      Buffer.add_bytes b hd;
      put_code b r) (List.rev im.funcs);
  u32 b im.nclasses;
  (* each class after its base (a generic class's instance is made when something names it) *)
  let classes = List.rev im.classes in
  let written = Hashtbl.create 16 in
  let rec put (link, base, cb) =
    if not (Hashtbl.mem written link) then begin
      Hashtbl.replace written link ();
      (match List.find_opt (fun (l, _, _) -> l = base) classes with Some bc -> put bc | None -> ());
      Buffer.add_buffer b cb
    end in
  List.iter put classes;
  let refs t = let xs = items t in u32 b (List.length xs); List.iter (str b) xs in
  refs im.funcrefs;
  refs im.classrefs;
  let gs = items im.globals in
  u32 b (List.length gs);
  List.iter (fun (n, t) -> str b n; u32 b t) gs;
  refs im.natives;
  str b entry;
  (* the source lines (image version 15) *)
  let srcs = List.sort Stdlib.compare (Hashtbl.fold (fun (f, l) t acc -> (f, l, t) :: acc) src_lines []) in
  u32 b (List.length srcs);
  List.iter (fun (f, l, t) -> str b f; u32 b l; str b t) srcs;
  Option.iter (fun table -> Buffer.add_buffer b table; if not !verified then add_beside b) exports;
  let image = Buffer.contents b in
  if !Places.wanted then begin
    let names = Array.of_list (items im.funcrefs) and consts = Array.of_list consts in
    let dyn n = match List.find_opt (fun (_, k) -> k = n) dyn_ops with Some (name, _) -> name | None -> string_of_int n in
    let const i = match consts.(i) with KStr s -> s | _ -> "?" in
    places := Places.text ~ops ~dyn ~const ~funcref:(fun r -> names.(r)) ~image (List.rev_map (fun (_, _, r) -> r) im.funcs)
  end;
  image

(* the file each generic class is in (its instances' methods are compiled from it) *)

let () =
  request_class := fun i ->
    let link = class_link i in
    if needs_instance link (generic_of i).cloc then begin
      Hashtbl.replace requested_instances link ();
      Queue.push (fun () ->
          let g = generic_of i in
          let file = match List.assq_opt g !class_files with Some f -> f | None -> "" in
          let saved = !cur_self in
          Fun.protect ~finally:(fun () -> cur_self := saved) (fun () ->
              in_instance i (fun () ->
                  List.iter (compile_meth ~cls:i file) g.methods;
                  if g.dataclass && g.dinit <> None then compile_dc_init file i;
                  emit_class i)))
        pending_instances
    end

let is_generic_def (c : cls) = c.tparams <> [] && c.origin = None

(* A script class deriving from a host class: its C++ class is a subclass of the host's (the
   C++ path's), which the VM has no form of. *)
let refuse_host_bases (cs : cls list) =
  List.iter (fun (c : cls) ->
      let rec up (k : cls) = match k.base with Some b when b.chost <> None -> Some b | Some b -> up b | None -> None in
      (* (a host exception class it derives from: in the glue's table, where the loader finds it) *)
      let rec excs (k : cls) = match k.base with
        | Some b -> if is_host_exception b then ignore (host_native (Host_glue.Exc b)); excs b
        | None -> () in
      excs c;
      match up c with
      | Some h when is_host_class h ->
        (* the glue's class of its objects: the host's, its overrides of the host's virtual
           methods, its fields after them; its base's descriptor in the glue's table *)
        (match c.base with Some b when b.chost <> None -> ignore (host_native (Host_glue.Desc b)) | _ -> ());
        if is_generic_cls c then unsupported c.cloc "a generic class deriving from the host class %s in the VM" h.cname;
        let rec host_methods (k : cls) =
          if k.chost = None then [] else k.methods @ (match k.base with Some b -> host_methods b | None -> []) in
        let overrides = List.fold_left (fun acc (hm : meth) ->
            if not hm.mvirtual || List.exists (fun ((x : meth), _) -> x.mname = hm.mname) acc then acc
            else match find_method c hm.mname with
              | Some sm when sm.mhost = None && sm.mcls.chost = None ->
                host_check_sig sm.mloc ("an override of the host method " ^ hm.mname) hm.msig.params hm.msig.ret;
                acc @ [ (hm, sm) ]
              | _ -> acc) [] (host_methods h) in
        ignore (host_native (Host_glue.Sub (c, h, class_link c, List.length (class_fields c), overrides)));
        (* (one made by the glue with the host's default constructor, its script __init__ to run
           after: for a driver's snakehead::make<T>() too, Host_glue.entry_module) *)
        (match init_source c with
         | `Own m when m.mhost = None && m.mcls.chost = None ->
           ignore (host_native (Host_glue.NewSub (c, h, class_link c, [])))
         | _ -> ())
      | _ -> ()) cs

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
  qualnames := List.concat_map (fun m -> List.map (fun (f, q) -> (f, written_name q)) (closure_qualnames m)) p.modules;
  Hashtbl.reset own_modules;
  List.iter (fun (m : module_) -> Hashtbl.replace own_modules m.mod_name ()) p.modules;
  Hashtbl.reset closure_keys;
  List.iter (fun (m : module_) ->
      List.iter (fun ((f : func), _) -> Hashtbl.replace closure_keys (func_key f) ()) m.closures;
      List.iter (fun ((f : func), _) -> Hashtbl.replace closure_keys (func_key f) ()) m.method_closures) p.modules

(* For each Callable[[A, B], R] of the image, what dynamic.inc's typed_function makes of another callable that dynamic code gives as one:

       def _snk_typed(f: Any) -> Callable[[A, B], R]:
           def _snk_call(x0: A, x1: B) -> R:
               return f(x0, x1)
           return _snk_call

   (a program that loads modules has them of its source: Driver.Exports.steps). None of a type with values that dynamic code
   does not hold. *)
let emit_typed_functions () =
  if !signatures_told && not (!signatures || !verified) then begin
    let was = !cur_mod and loc = A.no_loc in
    let rec go done_ = match List.filter (fun (i, _, _) -> not (List.mem i done_)) !callables with
      | [] -> ()
      | left ->
        List.iter (fun (i, ps, r) ->
            let f = Semantic.Context.new_var "f" TAny in
            let params = List.mapi (fun k t -> let n = Printf.sprintf "x%d" k in
                                     { pname = n; pty = t; pdefault = None; pvar = Semantic.Context.new_var n t; pkind = Positional }) ps in
            let link = Printf.sprintf "_snk_typed%d" i in
            let link = "$image." ^ link and call = "$image." ^ link ^ "._snk_call@" in
            match
              let x = Semantic.Types.dyn "call" TAny loc (mk (Local f) TAny loc :: List.map (fun p -> mk (Local p.pvar) p.pty loc) params) in
              let x = if r = TAny || r = TNone then x else Semantic.Builtin_facts.call (DynTo (r, LKeep)) r loc [ x ] in
              compile_body ~captures:[ f ] ~ret:r ~self:false ~params [ { s = (if r = TNone then ExprStmt x else Return (Some x)); sloc = loc; id = -1 } ]
            with
            | exception (Unsupported _ | Syntax.Diag.Error _) -> ()
            | inner, n ->
              emit_func ~link:call ~shown:"_snk_call" ~file:"" ~defloc:loc ~nparams:n ~ptys:ps ~params ~ret:r inner;
              let fc = new_fc ~echo:false in
              ignore (temp loc fc);
              fc.nparams <- 1;
              let d = temp loc fc in
              abc fc "FUNC" d 0 1; word fc (funcref call);
              abc fc "RET" d 0 0;
              emit_func ~link ~shown:"_snk_typed" ~file:"" ~defloc:loc ~nparams:1 ~ptys:[ TAny ] ~ret:(TFunc (ps, r)) fc) left;
        go (List.map (fun (i, _, _) -> i) left @ done_) in
    (* (as the code of a dynamic module, which no typed one is part of) *)
    let own = "$image" in
    Fun.protect ~finally:(fun () -> cur_mod := was; Hashtbl.remove Semantic.Types.dynamic_mods own) (fun () ->
        Hashtbl.replace Semantic.Types.dynamic_mods own ();
        cur_mod := own;
        go [])
  end

let compile_program ~(leave_out : module_ -> bool) ~entry:(entry_of : unit -> string option) (p : program) : string =
  img := new_img ();
  callables := [];
  reflect_records := false;
  host_calls := [];
  Queue.clear pending_instances;
  Hashtbl.reset requested_instances;
  Std_so.mark p;
  register_closures p;
  (* the first module by its name alone; a package's __main__.py with the package's, as its other modules *)
  let file_of (m : module_) =
    let last = Filename.basename m.file in
    if m != p.root then shown_file m
    else if last = "__main__.py" && String.contains m.file '/' then Filename.basename (Filename.dirname m.file) ^ "/" ^ last
    else last in
  Hashtbl.reset file_paths;
  Hashtbl.reset file_lines;
  Hashtbl.reset src_lines;
  if !Places.wanted then Places.start (List.map (fun (m : module_) -> (m.mod_name, m.source)) p.modules);
  List.iter (fun (m : module_) -> Hashtbl.replace file_paths (file_of m) m.source) p.modules;
  Hashtbl.reset module_files;
  List.iter (fun (m : module_) -> Hashtbl.replace module_files m.mod_name (file_of m)) p.modules;
  let classes = List.concat_map (fun (m : module_) -> List.filter_map (function IClass c when c.chost = None -> Some (m, c) | _ -> None) m.items) (List.filter (fun m -> not (leave_out m)) p.modules) in
  refuse_host_bases (List.map snd classes);
  class_files := List.map (fun (m, c) -> (c, file_of m)) classes;
  let classes = List.filter (fun (_, c) -> not (is_generic_def c)) classes in
  List.iter (fun (m, c) ->
      let file = file_of m in
      List.iter (compile_meth file) (generic_of c).methods;
      if (generic_of c).dataclass && (generic_of c).dinit <> None then compile_dc_init file c) classes;
  List.iter (fun (m : module_) ->
      List.iter (function IFunc f -> compile_func (file_of m) f | _ -> ()) m.items;
      (* (a closure in a generic function: an instance with each of its instances) *)
      List.iter (fun ((f : func), (outer : func)) -> if outer.fast.type_params = [] then compile_func (file_of m) f) m.closures;
      List.iter (fun ((f : func), _) -> compile_func (file_of m) f) m.method_closures) (List.filter (fun m -> not (leave_out m)) p.modules);
  List.iter emit_class (ordered_classes (List.map snd classes));
  if entry_of () = None && loads_modules () then request_offered ();
  compile_instances ();
  emit_typed_functions ();
  (* (what the image's part of the standard library that is compiled to C++ was made of) *)
  List.iter (fun md -> Option.iter (fun d -> ignore (native (Std_so.source_name (md, d)))) (List.assoc_opt md !Std_so.sources))
    (List.sort_uniq String.compare (List.filter_map (fun n -> if Std_so.is_name n then Std_so.module_of n else None) (items !img.natives)));
  (* reflect.FieldInfo and dataclasses.Field, where reflection lists fields *)
  if !reflect_records then List.iter emit_class [ Semantic.Reflect_types.field_info; Semantic.Reflect_types.dc_field ];
  (* (of a loaded module: Compile_loaded) *)
  match entry_of () with Some name -> write_image ~exports:(exports_table ~name p) ~entry:"" () | None ->
  (* the first module's start, or with no initialisation the function its main guard calls *)
  let has_start = List.exists (function IFunc f -> f.name = "$start" | _ -> false) p.root.items in
  let entry = match p.root.main with
    | Some f when not has_start -> fn_link f
    | _ -> !private_link (p.root.mod_name ^ ".$start") in
  write_image ?exports:(if loads_modules () then Some (exports_table ~name:"" p) else None) ~entry ()

(* The types of dicts that an Any is made of somewhere in the program (Types.to_any) *)
let dicts_shared (p : program) =
  let found = ref [] in
  let rec inside t = match t with
    | TDict (TStr, TAny) -> ()
    | TDict (k, v) -> (if dict_key_ok k && not (List.exists (equal_ty t) !found) then found := t :: !found); inside v
    | TList t | TSet t | TFrozenSet t | TOptional t | TMaybe t | TTupleOf t -> inside t
    | TTuple ts | TUnion ts -> List.iter inside ts
    | _ -> () in
  let body b = List.iter (iter_expr (fun x -> match x.e with
      | Call (Builtin { bk = Dyn "reflist"; _ }, [ y ], _) -> inside y.ty
      (* (one of dynamic code that typed code takes) *)
      | Call (Builtin { bk = DynTo (t, _); _ }, _, _) -> inside t
      | _ -> ())) (block_exprs b) in
  List.iter (fun (f : func) -> body f.body) (program_funcs p);
  List.iter (fun (m : module_) -> Option.iter (fun (f : func) -> body f.body) m.main) p.modules;
  List.iter (fun (m : meth) -> body m.mbody) (program_meths p);
  !found

let compile ?shared p =
  shared_dicts := Sys.getenv_opt "SNAKEHEAD_SHARED_DICTS" <> None || Option.value shared ~default:!Semantic.Front.loads;
  signatures := !shared_dicts || !Semantic.Front.loads;
  signatures_told := Hashtbl.length Semantic.Types.dynamic_mods > 0;
  let image () = compile_program ~leave_out:(fun _ -> false) ~entry:(fun () -> None) p in
  (* (at the prompt and with the images of other modules, each dict is as its type alone says) *)
  let by_types () =
    shared_types := if !Semantic.Class_consts.open_ended then [] else dicts_shared p;
    let alone () = shared_types := []; image () in
    Fun.protect ~finally:(fun () -> shared_types := []) (fun () ->
        match image () with
        | _ when !shared_types <> [] && loads_modules () -> alone ()
        | i -> i
        | exception Unsupported _ when !shared_types <> [] -> alone ()) in
  if not !shared_dicts then by_types ()
  else
    let made = image () in
    (* (a host has the dicts that cross to it as typed code has them) *)
    if !host_calls <> [] then (shared_dicts := false; by_types ()) else made

(* The image of the module or the package [name] alone, for a program to load while it runs. [p]'s first module is
   one the compiler made, which only imports it: it is not in the image. *)
let compile_loaded ~name (p : program) : string =
  let own = name ^ "." and apart = name ^ ":" in
  private_link := (fun l -> if String.starts_with ~prefix:own l || String.starts_with ~prefix:apart l then l else apart ^ l);
  verified := true;
  Hashtbl.reset emitted;
  Fun.protect ~finally:(fun () -> private_link := Fun.id; verified := false) (fun () ->
      compile_program ~leave_out:(fun m -> m == p.root) ~entry:(fun () -> Some name) p)

(* The image of the standard modules for loaded ones (Semantic.Given_std): what it defines is not the program's of the same name *)
let compile_standard (p : program) : string =
  let std l = if String.starts_with ~prefix:"std:" l then l else "std:" ^ l in
  private_link := std;
  Hashtbl.reset emitted;
  Fun.protect ~finally:(fun () -> private_link := Fun.id) (fun () -> compile ~shared:true p)

(* Whether the image just made calls the VM's own library of standard modules (Std_so) *)
let uses_std () = List.exists Std_so.is_name (items !img.natives)
let natives_used () = items !img.natives

(* the host glue (Host_glue), for the vm command *)
module Host_glue = Host_glue

(* the table of places (Places), for the vm command *)
module Places = Places

(* the profile made of it (Seen), for run --pgo-generate and merge-pgo *)
module Types_seen = Types_seen

(* what a chunk of the REPL changes in the code (Chunk), for the REPL *)
module Chunk = Chunk

(* the standard modules that the VM has compiled to C++ *)
module Std_so = Std_so
