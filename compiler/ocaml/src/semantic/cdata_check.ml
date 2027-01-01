(* SPDX-License-Identifier: MIT *)
(* cdata, the C values of snakehead.ffi (docs/ffi.md, "snakehead.ffi"): the operations of a
   generated module's `ffi` (new, NULL, cast, string, buffer, sizeof) and of the values its `lib`
   gives, checked. cffi decides everything about a cdata when the program runs, from its C type;
   here the C type is known when compiling: each has a class record of the compiler's own, as a
   host class has ([class_of]), so that a cdata goes wherever an object does (a local, a field, a
   list). All of them are the runtime's one C++ class, snakehead::ffi::CData; what differs is the
   function each operation calls, by the C++ type of what it reads or writes.

   What cffi finds wrong with a cdata's type (indexing a number, a pointer of another type) is an
   error when compiling, in cffi's words where it has some; what it finds wrong with its value
   (an index, a null pointer, an integer's range) raises, as cffi does.

   The checker passes its own check of an expression ([chk]), as it does to Bytes_check. *)

open Hir
open Context
open Types
open Builtin_facts
module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast
module SW = Syntax.Ast_walk
module Lower = H1.Lower

let error = Syntax.Diag.error

type chk = ?expected:ty -> A.expr -> expr

(* -- the classes --------------------------------------------------------------------- *)

type data =
  | Data of Ffi.cmod * Cdef.ctype  (** a pointer, an array, a struct *)
  | Number of Cdef.ctype  (** what ffi.cast to a number type gives *)
  | Buffer  (** ffi.buffer(...) *)
  | Library of Ffi.cmod  (** what ffi.dlopen of a module without C source gives *)

(* The classes made so far, each with what it stands for: one per C type (a struct's name is its
   module's own). Lifetime: one program (Ffi.reset). *)
let classes : (string * cls * data) list ref = Ffi.on_reset (ref [])

let () = Types.cdata_class := (fun n -> Option.map (fun (_, c, _) -> c) (List.find_opt (fun (_, (c : cls), _) -> c.cname = n) !classes))

(* Whether the program may have any cdata (it imports a generated module): what the checker's
   hooks ask first. *)
let any () = Hashtbl.length Ffi.imports > 0

let data_of (t : ty) =
  match t with
  | TClass c when any () -> Option.map (fun (_, _, d) -> d) (List.find_opt (fun (_, k, _) -> k == c) !classes)
  | _ -> None

let is_cdata t = data_of t <> None

let make_class key name cpp data =
  let c = { (builtin_class name None) with cbuiltin = false; chost = Some cpp; frozen = true; drepr = false; deq = false } in
  (* the members the runtime's class has under CPython's names: its text, ==, and its hash *)
  let mast name = { A.fname = name; fargs = { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] };
                    body = []; decorators = []; returns = None; type_params = []; is_async = false } in
  (* (its number is of no check: the class is made once for the program, in whichever run comes to it first, and no variable of a body may be
     numbered otherwise for that) *)
  let count = pctx.var_count in
  let pvar = { (new_var "other" (TClass c)) with vid = -1 - List.length !classes } in
  pctx.var_count <- count;
  let other = { pname = "other"; pty = TClass c; pdefault = None; pkind = Positional; pvar } in
  let meth name ?(params = []) ret = { mname = name; mcls = c; msig = { params; ret }; mbody = []; mloc = A.no_loc; mdoc = None; mast = mast name;
                        mraises = []; mfails = false; mvirtual = false; moverrides = []; mnoalloc = None; mnoraise = None;
                        munsafe = None; mhost = None; mmono = [] } in
  c.methods <- [ meth "__repr__" TStr; meth "__eq__" ~params:[ other ] TBool; meth "__hash__" TInt ];
  classes := (key, c, data) :: !classes;
  c

let class_for key name cpp data =
  match List.find_opt (fun (k, _, _) -> k = key) !classes with
  | Some (_, c, _) -> c
  | None -> make_class key name cpp data

let class_of (m : Ffi.cmod) (t : Cdef.ctype) =
  let n = Cdef.show t in
  let home = Ffi.record_module t in
  class_for (Option.value home ~default:"" ^ ":" ^ n)
    ("cdata_" ^ Ffi.mangle_type n ^ (match home with Some r -> "_M" ^ Ffi.mangle_name r | None -> "")) "snakehead::ffi::CData" (Data (m, t))

let number_class (t : Cdef.ctype) =
  let n = Cdef.show t in
  class_for ("number:" ^ n) ("cdata_" ^ Ffi.mangle_type n) "snakehead::ffi::CData" (Number t)

(* Annotated[ffi.CData, "int *"]: the cdata of that C type (a number's: what ffi.cast gives) *)
let () = Types.cdata_annotation := (fun cm loc text ->
    let m = Ffi.find cm in
    let t = Cdef.parse_type m.env ~at:loc text in
    match t.d with
    | Cdef.Ptr _ | Cdef.Arr _ | Cdef.Rec _ -> TClass (class_of m t)
    | Cdef.Scalar _ -> TClass (number_class t)
    | Cdef.Void -> error loc "no cdata has the C type 'void' (a function that returns nothing is -> None; a pointer to anything is 'void *')"
    | Cdef.Fn _ -> error loc "no cdata has the C type '%s': write a pointer to the function, '%s'" (Cdef.show t) (Cdef.show (Cdef.plain (Cdef.Ptr t))))

(* Its text back, where the `ffi` of [cm] reads it as the same type (it knows the struct) *)
let () = Types.cdata_c_type := (fun cm c ->
    match List.find_opt (fun (_, k, _) -> k == c) !classes with
    | Some (_, _, (Data (_, t) | Number t)) ->
      let text = Cdef.show t in
      (match !Types.cdata_annotation cm A.no_loc text with
       | TClass k when k == c -> Some text
       | _ -> None
       | exception Syntax.Diag.Error _ -> None)
    | _ -> None)

let buffer_class () = class_for "buffer" "ffi_buffer" "snakehead::ffi::Buffer" Buffer

let library_class (m : Ffi.cmod) = class_for ("library:" ^ m.mname) ("ffi_library_M" ^ Ffi.mangle_name m.mname) "snakehead::ffi::Library" (Library m)
let () = Types.library_type := (fun cm loc ->
    let m = Ffi.find cm in
    if not (Ffi.by_dlopen m) then error loc "ffi.dlopen is of a module whose build file has set_source(\"%s\", None)" cm;
    TClass (library_class m))
let () = Types.is_library_of := (fun cm c -> match List.find_opt (fun (_, k, _) -> k == c) !classes with
    | Some (_, _, Library m) -> m.mname = cm
    | _ -> false)

(* The type of the Python value cffi reads a C value of type [t] as. *)
let ty_of m (t : Cdef.ctype) =
  match t.d with
  | Cdef.Void -> TNone
  | Cdef.Scalar (_, _, Cdef.KInt) -> TInt
  | Cdef.Scalar (_, _, Cdef.KFloat) -> TFloat
  | Cdef.Scalar (_, _, Cdef.KBool) -> TBool
  | Cdef.Scalar (_, _, Cdef.KChar) -> TBytes
  | Cdef.Ptr _ | Cdef.Arr _ | Cdef.Rec _ | Cdef.Fn _ -> TClass (class_of m t)

(* What an error calls a value: cffi's words for a cdata. *)
let describe (t : ty) =
  match data_of t with
  | Some (Data (_, t) | Number t) -> "cdata '" ^ Cdef.show t ^ "'"
  | Some Buffer -> "ffi.buffer"
  | Some (Library m) -> "a library of " ^ m.mname
  | None -> (match t with TNone -> "NoneType" | t -> ty_name t)

(* -- calls of the runtime ------------------------------------------------------------- *)

(* A C type's constant (Lower.Ffi_cpp), as a template argument *)
let type_arg (t : Cdef.ctype) = Ffi.note_type !cur_mod t; Ffi.type_cpp t

let allocates = Some ("makes a cdata, which allocates")

let rt ?(fails = false) ~allocates ?waits ?(writes = false) ?(escape = in_container) name targs ty loc args order =
  let name = "snakehead::ffi::" ^ name ^ (if targs = [] then "" else "<" ^ String.concat ", " targs ^ ">") in
  call_rt_ (runtime ~fails ~allocates ?waits ~level:(if writes then Heap else Pure) ~writes ~escape (CFunc name)) ty loc args order

let seq n = List.init n Fun.id
(* ffi.release(x), and `with x:` (Check.check_with): its test, which gives x, and its end. The destructor
   of ffi.gc's runs, which may call the program (Effects.calls_of). *)
let released loc (x : expr) =
  rt ~allocates:(Some "runs the destructor of ffi.gc, which may do anything") ~waits:true ~fails:true ~writes:true "release" [] TNone loc [ x ] [ 0 ]
(* the end of a with, a call that no source spells *)
let release_name = "_ffi release"
let entered loc (x : expr) = rt ~allocates:nothing ~fails:true "entered" [] x.ty loc [ x ] [ 0 ]
let int_lit loc n = mk (Int (Int64.of_int n)) TInt loc

(* -- pointers' types ------------------------------------------------------------------- *)

let pointer_to (t : Cdef.ctype) = Cdef.plain (Cdef.Ptr t)
let is_void (t : Cdef.ctype) = match t.d with Cdef.Void -> true | _ -> false
(* the same C type: by its name, and a struct's module *)
let same_type (a : Cdef.ctype) (b : Cdef.ctype) = Cdef.show a = Cdef.show b && Ffi.record_module a = Ffi.record_module b
(* a char, a signed char or an unsigned char: what a bytes initializes *)
let is_byte (t : Cdef.ctype) = match t.d with Cdef.Scalar (("char" | "signed char" | "unsigned char" | "int8_t" | "uint8_t"), _, _) -> true | _ -> false

(* lib.NAME as a value: an integer constant of the cdef, the value it gives or the header's; or
   a pointer to a function of extern "Python" *)
let lib_value (m : Ffi.cmod) loc attr : expr option =
  Option.map (fun (c : Cdef.const) ->
      match c.value, c.ctype with
      | Some v, _ -> mk (Int v) TInt loc
      | None, Some ({ d = Cdef.Scalar (_, cpp, k); _ } as t) ->
        rt ~allocates:(if k = Cdef.KChar then Some "allocates a bytes" else nothing) "constant_number" [ cpp; Ffi.const_c m c ] (ty_of m t) loc [] []
      | None, Some t -> rt ~allocates "constant_pointer" [ type_arg t; Ffi.const_c m c ] (ty_of m t) loc [] []
      | None, None -> rt ~allocates:nothing ~fails:(not !Syntax.Int_mode.bigint) "constant" [ Ffi.const_c m c ] TInt loc [] [])
    (List.find_opt (fun (c : Cdef.const) -> c.cname = attr) m.consts)
  |> function
  | Some x -> Some x
  | None ->
    Option.map (fun (c : Cdef.callback) ->
        let t = Ffi.fn_ptr c.cfn in
        rt ~allocates "function" [ type_arg t; "&" ^ Ffi.python_address_c m c.cfn ] (TClass (class_of m t)) loc [] [])
      (List.find_opt (fun (c : Cdef.callback) -> c.cfn.name = attr) m.callbacks)

(* A bytes literal passed to C: a constant of the program (CPython keeps it as one), so that a
   pointer into it that C gives back is good after the call. In octal: no digit after an escape is
   taken into it. *)
let literal_arg s =
  let b = Buffer.create (4 * String.length s) in
  String.iter (fun c ->
      match c with
      | 'a' .. 'z' | 'A' .. 'Z' | '_' | ' ' -> Buffer.add_char b c
      | c -> Printf.bprintf b "\\%03o" (Char.code c)) s;
  "\"" ^ Buffer.contents b ^ "\""

(* A cdata where a C pointer of type [target] is wanted: one of the same type, an array of its
   items, or a `void *` either way, as cffi takes them ([bytes]: a C function's argument, which
   may be a bytes for a `char *` or a `void *`). *)
let to_pointer ?(bytes = false) (m : Ffi.cmod) (target : Cdef.ctype) (x : expr) : expr =
  let item = match target.d with Cdef.Ptr b -> b | _ -> target in
  let name = Cdef.show target in
  match (x.ty, data_of x.ty) with
  | TBytes, _ when bytes && (is_byte item || is_void item) && (match x.e with Bytes _ -> true | _ -> false) ->
    let s = match x.e with Bytes s -> s | _ -> "" in
    rt ~allocates "of_literal" [ literal_arg s ] (ty_of m (pointer_to Cdef.char_)) x.loc [] []
  | TBytes, _ when bytes && (is_byte item || is_void item) ->
    rt ~allocates "of_bytes" [] (ty_of m (pointer_to Cdef.char_)) x.loc [ x ] [ 0 ]
  | _, Some (Data (_, { d = Cdef.Ptr b | Cdef.Arr (b, _); _ })) ->
    if is_void item || is_void b || same_type b item then x
    else error x.loc "initializer for ctype '%s' must be a pointer to same type, not %s (write ffi.cast(\"%s\", x) if it is meant)" name (describe x.ty) name
  | TList _, _ -> error x.loc "a list for a '%s' argument is not supported: pass ffi.new(\"%s[]\", xs)" name (Cdef.show item)
  | t, _ -> error x.loc "initializer for ctype '%s' must be a cdata pointer, not %s" name (describe t)

(* The object stays the one it is (under CPython nothing converts it): it knows its own C type and
   length, which its repr(), its size, the check of an index and p + n go by. Only a `void *` that
   is not null is made a pointer of the declared type. *)
let () = Types.cdata_converted := (fun target x ->
    let same = Some (rt ~allocates:nothing "as_declared" [] target x.loc [ x ] [ 0 ]) in
    match (data_of target, data_of x.ty) with
    | Some (Data (_, ({ d = Cdef.Ptr b; _ } as t))), Some (Data (_, { d = Cdef.Ptr b'; _ })) when is_void b' && not (is_void b) ->
      Some (rt ~allocates "from_void" [ type_arg t ] target x.loc [ x ] [ 0 ])
    | Some (Data (_, { d = Cdef.Ptr b; _ })), Some (Data (_, { d = Cdef.Ptr b' | Cdef.Arr (b', _); _ })) when is_void b || is_void b' || same_type b b' -> same
    | Some (Data (_, { d = Cdef.Arr (b, None); _ })), Some (Data (_, { d = Cdef.Arr (b', Some _); _ })) when same_type b b' -> same
    | _ -> None)

(* What takes both: a pointer to the items of two arrays or of a pointer and an array, an array
   of any length for two of different lengths, the other pointer for a `void *` *)
let () = Implicit.cdata_join := (fun a b ->
    match (data_of a, data_of b) with
    | Some (Data (m, ta)), Some (Data (_, tb)) -> (
      let of_items item = Some (TClass (class_of m item)) in
      match (ta.d, tb.d) with
      | Cdef.Arr (x, _), Cdef.Arr (y, _) when same_type x y -> of_items (Cdef.plain (Cdef.Arr (x, None)))
      | (Cdef.Arr (x, _), Cdef.Ptr y | Cdef.Ptr y, Cdef.Arr (x, _)) when same_type x y -> of_items (pointer_to x)
      | Cdef.Ptr x, Cdef.Ptr y when is_void x -> ignore y; Some b
      | Cdef.Ptr _, Cdef.Ptr y when is_void y -> Some a
      | _ -> None)
    | _ -> None)

(* An error's words for the classes: `cdata 'int *'` for cdata_int_P (not where the program wrote
   that name itself) *)
let () = Syntax.Diag.reword := (fun msg ->
    if not (any ()) || String.starts_with ~prefix:"unknown type " msg then msg else
      let word c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '_' in
      let n = String.length msg and b = Buffer.create 80 in
      let rec go i =
        if i < n then
          if word msg.[i] then begin
            let j = ref i in
            while !j < n && word msg.[!j] do incr j done;
            let w = String.sub msg i (!j - i) in
            Buffer.add_string b (match List.find_opt (fun (_, (c : cls), _) -> c.cname = w) !classes with
                | Some (_, c, _) -> describe (TClass c) | None -> w);
            go !j
          end else (Buffer.add_char b msg.[i]; go (i + 1)) in
      go 0; Buffer.contents b)

(* -- calls of a C function ------------------------------------------------------------- *)

let is_plain (t : Cdef.ctype) = match t.d with Cdef.Scalar _ | Cdef.Void -> true | _ -> false

(* The signature the checker keeps for [f], from the one it read (Ffi.signature_text, where
   `object` stands for a cdata). *)
let signature (m : Ffi.cmod) (f : Cdef.fn) (s : Hir.signature) : Hir.signature =
  { params = List.map2 (fun p (t : Cdef.ctype) -> let pty = ty_of m t in { p with pty; pvar = { p.pvar with vty = pty } }) s.params f.args;
    ret = ty_of m f.ret }

(* A result cffi makes an object of: the wrapper allocates it *)
let result_allocates (f : Cdef.fn) = match f.ret.d with
  | Cdef.Void -> false
  | Cdef.Scalar (_, _, k) -> k = Cdef.KChar
  | _ -> true

(* The arguments of a call of [fn] ([n] of them, by position), each checked against its C type:
   the numbers by the checker ([scalars]), as any function's, the pointers here. *)
let arguments ~by_value (chk : chk) (m : Ffi.cmod) (f : Cdef.fn) (fn : func) (args : A.expr list) (scalars : param list -> A.expr list -> expr list) : expr list =
  let all = List.combine (List.combine fn.fsig.params f.args) args in
  let plain, _ = List.partition (fun ((_, t), _) -> is_plain t) all in
  let plain = ref (scalars (List.map (fun ((p, _), _) -> p) plain) (List.map snd plain)) in
  List.map (fun ((_, (t : Cdef.ctype)), a) ->
      if is_plain t then (let x = List.hd !plain in plain := List.tl !plain; x)
      else match t.d with
        | Cdef.Rec _ -> by_value chk m t a
        | _ -> to_pointer ~bytes:true m t (chk a)) all

(* -- reading and writing C memory ------------------------------------------------------- *)

let subscript_int (chk : chk) (i : A.expr) =
  let x = chk ~expected:TInt i in
  no_any x "indexing with it";
  expect_ty i.loc ~target:TInt x

(* What an item of [t] is read by: the runtime function, its template arguments, whether it
   allocates (a cdata, a bytes). *)
let reader (t : Cdef.ctype) =
  match t.d with
  | Cdef.Scalar (_, cpp, k) -> ("item", [ cpp ], k = Cdef.KChar)
  | _ -> ("item_cdata", [ type_arg t ], true)

let opaque = Cdef.unsized

(* Where a value is in C memory: an item of a pointer or an array, a member of a struct (its
   position), or of a pointer to one. *)
type place =
  | Item of Ffi.cmod * Cdef.ctype * expr * expr
  | Member of Ffi.cmod * Cdef.record * int * expr

let member_of (r : Cdef.record) k = List.nth (Option.get r.members) k
let layout_args (r : Cdef.record) k = [ Ffi.layout_c r; string_of_int (k + 1) ]

let place_type = function
  | Item (m, t, _, _) -> (m, t)
  | Member (m, r, k, _) -> (m, (member_of r k).mty)

(* The member each read of one ([load]) reads, by the runtime function it calls: its template
   arguments name the struct and the position. Lifetime: one program (Ffi.reset). *)
let members_read : (string * (Ffi.cmod * Cdef.record * int)) list ref = Ffi.on_reset (ref [])

let runtime_name (x : expr) = match x.e with
  | Call (Builtin { bk = Runtime; info = { bcall = CFunc n; _ } }, _, _) when any () -> n
  | _ -> ""

(* The array or pointer and the index of the struct that [b] reads, b[i]: a member of it is read and
   written where it is (p[i].name), with no cdata of the struct made *)
let struct_item (b : expr) = match (runtime_name b, b.e, data_of b.ty) with
  | n, Call (_, [ c; i ], _), Some (Data (_, { d = Cdef.Rec _; _ })) when String.starts_with ~prefix:"snakehead::ffi::item_cdata" n -> Some (c, i)
  | _ -> None

(* The value at a place, as cffi reads it *)
let load loc (p : place) : expr =
  let m, t = place_type p in
  let targs, alloc = match t.d with
    | Cdef.Scalar (_, cpp, k) -> ([ cpp ], k = Cdef.KChar)
    | _ -> ([ type_arg t ], true) in
  let suffix = match t.d with Cdef.Scalar _ -> "" | _ -> "_cdata" in
  let allocates = if alloc then allocates else nothing in
  match p with
  | Item (_, _, b, i) -> rt ~fails:true ~allocates ("item" ^ suffix) targs (ty_of m t) loc [ b; i ] (seq 2)
  | Member (m, r, k, b) ->
    let fn, args = match struct_item b with Some (c, i) -> ("field_of_item", [ c; i ]) | None -> ("field", [ b ]) in
    let x = rt ~fails:true ~allocates (fn ^ suffix) (targs @ layout_args r k) (ty_of m t) loc args (seq (List.length args)) in
    let n = runtime_name x in
    if not (List.mem_assoc n !members_read) then members_read := (n, (m, r, k)) :: !members_read;
    x

(* The place [read], an assignment's target checked as a value, reads: what [load] made *)
let place_of (read : expr) : place option =
  match (runtime_name read, read.e) with
  | n, Call (_, [ b; i ], _) when String.starts_with ~prefix:"snakehead::ffi::item" n -> (
    match data_of b.ty with
    | Some (Data (m, { d = Cdef.Ptr t | Cdef.Arr (t, _); _ })) -> Some (Item (m, t, b, i))
    | _ -> None)
  | n, Call (_, [ b ], _) -> Option.map (fun (m, r, k) -> Member (m, r, k, b)) (List.assoc_opt n !members_read)
  | n, Call (_, [ c; i ], _) when String.starts_with ~prefix:"snakehead::ffi::field_of_item" n -> (
    match (List.assoc_opt n !members_read, data_of c.ty) with
    | Some (m, r, k), Some (Data (m', { d = Cdef.Ptr t | Cdef.Arr (t, _); _ })) -> Some (Member (m, r, k, load read.loc (Item (m', t, c, i))))
    | _ -> None)
  | _ -> None

(* The struct whose members a cdata of type [t] has: the struct itself, or a pointer to it *)
let record_of (t : ty) = match data_of t with
  | Some (Data (m, ({ d = Cdef.Rec r; _ } | { d = Cdef.Ptr { d = Cdef.Rec r; _ }; _ }))) -> Some (m, r)
  | _ -> None

(* lib.NAME of a library that ffi.dlopen opened: a constant of the cdef, or a pointer to the function, looked
   up when it is first read *)
let library_attribute loc (m : Ffi.cmod) (lib : expr) name : expr =
  match List.find_opt (fun (c : Cdef.const) -> c.cname = name) m.consts, List.find_index (fun (f : Cdef.fn) -> f.name = name) m.fns with
  | Some { value = Some v; _ }, _ -> (match lib.e with
      | Local _ | Self | Const _ -> mk (Int v) TInt loc
      | _ -> rt ~allocates:nothing "library_constant" [ (if v = Int64.min_int then "INT64_MIN" else Int64.to_string v) ] TInt loc [ lib ] [ 0 ])
  | _, Some k ->
    let t = Ffi.fn_ptr (List.nth m.fns k) in
    ignore (type_arg t);
    rt ~allocates ~fails:true ~writes:true "library_function" [ string_of_int k ] (TClass (class_of m t)) loc [ lib ] [ 0 ]
  | _ -> error loc "cffi library '%s' has no function, constant or global variable named '%s' (its cdef is in %s)" m.mname name (Filename.basename m.build_file)

(* The function type of a call of [f], a cdata: of a library that ffi.dlopen opened, or of a pointer of the
   type of one of such a module's functions, among the modules [ms] *)
let callee (ms : Ffi.cmod list) (f : expr) : (Ffi.cmod * Cdef.fn) option =
  match data_of f.ty with
  | Some (Data (_, ({ d = Cdef.Ptr { d = Cdef.Fn _; _ }; _ } as t))) ->
    List.find_map (fun (m : Ffi.cmod) ->
        if not (Ffi.by_dlopen m) then None
        else Option.map (fun c -> (m, c)) (List.find_opt (fun c -> same_type (Ffi.fn_ptr c) t) (Ffi.callers m))) ms
  | _ -> None

let find_member loc what (r : Cdef.record) name =
  match r.members with
  | None -> error loc "%s has no field '%s': the cdef does not declare the members of %s" what name r.rname
  | Some ms -> (
    match List.find_index (fun (f : Cdef.member) -> f.mname = name) ms with
    | Some k -> k
    | None when r.partial -> error loc "%s has no field '%s' that the cdef declares (its members end with ...;)" what name
    | None -> error loc "%s has no field '%s'" what name)

(* The bounds of p[lo:hi], a slice of a pointer or an array [t] of [b]s: cffi asks for both *)
let slice_bounds loc (t : Cdef.ctype) (b : Cdef.ctype) lo hi st =
  if st <> None then error loc "slice with step not supported";
  if opaque b then error loc "array item of unknown size: '%s'" (Cdef.show b);
  match (lo, hi) with
  | Some lo, Some hi -> (lo, hi)
  | None, _ -> error loc "slice start must be specified, of a cdata '%s'" (Cdef.show t)
  | _, None -> error loc "slice stop must be specified, of a cdata '%s'" (Cdef.show t)

(* v[i] and v[a:b] *)
let index (chk : chk) loc (v : expr) (i : A.expr) : expr =
  let bound d = function None -> mk (Int d) TInt loc | Some b -> subscript_int chk b in
  match (data_of v.ty, i.desc) with
  | Some Buffer, A.Slice (lo, hi, None) ->
    (match (lo, hi) with
     | None, None -> rt ~fails:true ~allocates:(Some "allocates a bytes") "buffer_bytes" [] TBytes loc [ v ] [ 0 ]
     | _ -> rt ~fails:true ~allocates:(Some "allocates a bytes") "buffer_slice" [] TBytes loc [ v; bound 0L lo; bound (Syntax.Int_mode.max_value ()) hi ] (seq 3))
  | Some Buffer, A.Slice _ -> error loc "an ffi.buffer's slice takes no step"
  | Some Buffer, _ -> rt ~fails:true ~allocates:(Some "allocates a bytes") "buffer_item" [] TBytes loc [ v; subscript_int chk i ] (seq 2)
  | Some (Data (m, ({ d = Cdef.Ptr b | Cdef.Arr (b, _); _ } as t))), A.Slice (lo, hi, st) ->
    let lo, hi = slice_bounds loc t b lo hi st in
    let arr = Cdef.plain (Cdef.Arr (b, None)) in
    rt ~fails:true ~allocates "slice" [ type_arg arr ] (ty_of m arr) loc [ v; subscript_int chk lo; subscript_int chk hi ] (seq 3)
  | Some (Data (m, { d = Cdef.Ptr b | Cdef.Arr (b, _); _ })), _ ->
    if opaque b then error loc "%s cannot be indexed: its items' C type, '%s', has no size here" (describe v.ty) (Cdef.show b);
    load loc (Item (m, b, v, subscript_int chk i))
  | _ -> error loc "cdata of type '%s' cannot be indexed" (match data_of v.ty with Some (Data (_, t) | Number t) -> Cdef.show t | _ -> "?")

(* v.name: a struct's member, through a pointer to it too *)
let attribute loc (v : expr) name : expr =
  match data_of v.ty with
  | Some (Library m) -> library_attribute loc m v name
  | _ ->
  match record_of v.ty with
  | Some (m, r) -> load loc (Member (m, r, find_member loc (describe v.ty) r name, v))
  | None -> error loc "%s has no attribute '%s'" (describe v.ty) name

(* Whether an assignment to [read] writes C memory ([store]) *)
let is_place (read : expr) = place_of read <> None || String.starts_with ~prefix:"snakehead::ffi::buffer_item" (runtime_name read)

(* -- initializers ------------------------------------------------------------------------- *)

(* What fills the array of items [t] from [x], a bytes or a list: the runtime function and its
   template arguments, after "set_" (an array there already) or "new_of_" (one as long as x) *)
let array_fill (m : Ffi.cmod) (t : Cdef.ctype) ~whole (x : expr) =
  match (x.ty, t.d) with
  | TBytes, _ when is_byte t -> ("bytes", [], x)
  | TBytes, _ -> error x.loc "initializer for ctype '%s' must be a list, not bytes" whole
  | TList (TFixed f), Cdef.Scalar (_, cpp, ((Cdef.KInt | Cdef.KFloat) as k)) when fixed_is_float f = (k = Cdef.KFloat) -> ("fixed", [ cpp ], x)
  | TList e, Cdef.Scalar (_, cpp, k) ->
    let want = match k with Cdef.KInt -> TInt | Cdef.KFloat -> TFloat | Cdef.KBool -> TBool | Cdef.KChar -> TBytes in
    if not (equal_ty e want) then error x.loc "initializer for ctype '%s' must be a list of %s, not %s" whole (ty_name want) (ty_name x.ty);
    ("list", [ cpp ], x)
  | TList e, Cdef.Ptr _ ->
    ignore (to_pointer m t { x with ty = e });
    ("pointers", [], x)
  | TList _, _ -> error x.loc "initializing '%s' from a list made elsewhere is not supported yet: write the list here, or assign its items" whole
  | ty, _ -> error x.loc "initializer for ctype '%s' must be a list or a bytes, not %s" whole (describe ty)

let array_value (chk : chk) (t : Cdef.ctype) (a : A.expr) =
  let expected = match t.d with
    | Cdef.Scalar (_, _, Cdef.KInt) -> Some (TList TInt) | Cdef.Scalar (_, _, Cdef.KFloat) -> Some (TList TFloat)
    | Cdef.Scalar (_, _, Cdef.KBool) -> Some (TList TBool) | _ -> None in
  (* cffi takes a tuple as a list *)
  let a = match a.desc with A.Tuple xs -> { a with desc = A.List xs } | _ -> a in
  match a.desc with A.List _ -> chk ?expected a | _ -> chk a

(* What an initializer of C memory writes, in order, and the values it writes, evaluated before
   any of it (as CPython evaluates the whole initializer first): a struct's display ({"x": 1},
   [1, 2]) and an array's of structs or of arrays are taken apart here. *)
type writes = { mutable values : stmt list; mutable stores : stmt list }

(* A hidden local of an operation at [loc]: [k] tells several apart *)
let hidden loc k ty =
  let v = new_var (Hidden.cdata k loc) ty in
  v.cname_ <- Hidden.cdata_cpp k loc;
  v

(* the locals made at each place so far. Lifetime: one program (Ffi.reset). *)
let made_at : (string * int * int, int) Hashtbl.t = Hashtbl.create 16
let () = Ffi.resets := (fun () -> Hashtbl.reset made_at) :: !Ffi.resets
let hold (out : stmt list -> unit) (loc : A.loc) (x : expr) : expr =
  let at = (!cur_mod, loc.line, loc.col) in
  let k = 1 + Option.value (Hashtbl.find_opt made_at at) ~default:0 in
  Hashtbl.replace made_at at k;
  let v = hidden loc k x.ty in
  out [ Guards.mk_stmt (Assign (v, x)) loc ];
  mk (Local v) x.ty x.loc

let is_display (a : A.expr) = match a.desc with A.Dict _ | A.List _ | A.Tuple _ -> true | _ -> false

let rec initialize (chk : chk) (w : writes) loc (p : place) (value : A.expr) =
  let m, t = place_type p in
  let whole = Cdef.show t in
  let value_first x = match x.e with
    | Int _ | Float _ | Bool _ | Bytes _ -> x
    | _ -> hold (fun s -> w.values <- w.values @ s) x.loc x in
  let store s = w.stores <- w.stores @ [ Guards.mk_stmt (ExprStmt s) loc ] in
  (* the struct or the array at the place, as a cdata of its own *)
  let sub () = hold (fun s -> w.stores <- w.stores @ s) loc (load loc p) in
  let put name targs (x : expr) =
    let x = value_first x in
    store (match p with
        | Item (_, _, b, i) -> rt ~allocates:nothing ~fails:true ~writes:true ("set_item" ^ name) targs b.ty loc [ b; i; x ] (seq 3)
        | Member (_, r, k, b) ->
          let targs = targs @ (if name = "" then [ type_arg t ] else []) in
          match struct_item b with
          | Some (c, i) -> rt ~allocates:nothing ~fails:true ~writes:true ("set_field_of_item" ^ name) (targs @ layout_args r k) c.ty loc [ c; i; x ] (seq 3)
          | None -> rt ~allocates:nothing ~fails:true ~writes:true ("set_field" ^ name) (targs @ layout_args r k) b.ty loc [ b; x ] (seq 2)) in
  let whole_cdata name targs (x : expr) =
    let x = value_first x in
    let c = load loc p in
    store (rt ~allocates:nothing ~fails:true ~writes:true name targs c.ty loc [ c; x ] (seq 2)) in
  let number cpp ty =
    let x = chk ~expected:ty value in
    no_any x "storing it into C memory";
    put "" [ cpp ] (expect_ty value.loc ~target:ty x) in
  match t.d with
  | Cdef.Scalar (_, cpp, Cdef.KInt) -> number cpp TInt
  | Cdef.Scalar (_, cpp, Cdef.KFloat) -> number cpp TFloat
  | Cdef.Scalar (_, cpp, Cdef.KBool) -> number cpp TBool
  | Cdef.Scalar (_, cpp, Cdef.KChar) ->
    let x = chk value in
    if x.ty <> TBytes then error value.loc "initializer for ctype 'char' must be a bytes of length 1, not %s" (describe x.ty);
    put "" [ cpp ] x
  | Cdef.Ptr _ -> put "_pointer" [] (to_pointer m t (chk value))
  | Cdef.Rec r when is_display value -> initialize_members chk w loc m r (sub ()) value
  | Cdef.Arr (b, n) when is_display value && (match b.d with Cdef.Rec _ | Cdef.Arr _ -> true | _ -> false) ->
    initialize_items chk w loc m b n ~whole (sub ()) value
  | Cdef.Arr _ | Cdef.Rec _ -> (
    let arr = match t.d with Cdef.Arr (b, _) -> Some b | _ -> None in
    let x = match arr with Some b -> array_value chk b value | None -> chk value in
    match (data_of x.ty, arr) with
    | Some (Data (_, u)), _ when same_type t u -> whole_cdata "copy" [] x
    | _, Some b -> let what, targs, x = array_fill m b ~whole x in whole_cdata ("set_" ^ what) targs x
    | _, None -> error value.loc "initializer for ctype '%s' must be a list or tuple or dict or struct-cdata, not %s" whole (describe x.ty))
  | Cdef.Void | Cdef.Fn _ -> error value.loc "ctype '%s' cannot be assigned" whole

(* The members of the struct [c] from {"name": v, ...} or [v, ...] *)
and initialize_members chk w loc m (r : Cdef.record) (c : expr) (value : A.expr) =
  let one k v = initialize chk w loc (Member (m, r, k, c)) v in
  if r.members = None then error loc "cannot instantiate ctype '%s' of unknown size" r.rname;
  let ms = Option.get r.members in
  match value.desc with
  | A.Dict (keys, values) ->
    List.iter2 (fun (key : A.expr option) v ->
        match key with
        | Some { desc = A.Constant (A.Str name); loc } -> one (find_member loc ("ctype '" ^ r.rname ^ "'") r name) v
        | Some k -> error k.loc "an initializer of '%s' names its members in literal strings" r.rname
        | None -> error value.loc "** in an initializer of '%s' is not supported" r.rname) keys values
  | A.List xs | A.Tuple xs ->
    let most = if r.union then 1 else List.length ms in
    if List.length xs > most then error value.loc "too many initializers for '%s' (got %d)" r.rname (List.length xs);
    List.iteri one xs
  | _ -> assert false

(* The items of the array [c] ([n] of them, if its type says) from a display *)
and initialize_items chk w loc m (t : Cdef.ctype) n ~whole (c : expr) (value : A.expr) =
  match value.desc with
  | A.List xs | A.Tuple xs ->
    (match n with
     | Some n when List.length xs > n -> error value.loc "too many initializers for '%s' (got %d)" whole (List.length xs)
     | _ -> ());
    List.iteri (fun k x -> initialize chk w loc (Item (m, t, c, int_lit loc k)) x) xs
  | _ -> error value.loc "list or tuple expected for '%s'" whole

(* A cdata [c] made here, after [fill] wrote what initializes it: the statements, then [c] *)
let made loc (c : expr) (fill : writes -> expr -> unit) : expr =
  let w = { values = []; stores = [] } in
  let first = ref [] in
  let v = hold (fun s -> first := s) loc c in
  fill w v;
  match v.e with
  | Local var -> mk (Comp (w.values @ !first @ w.stores, var)) c.ty loc
  | _ -> assert false

(* The operands of the place [read] reads that run code, held in locals first: an assignment
   whose statements read them more than once, or after the values *)
let hold_place out (p : place) : place =
  let h (x : expr) = match x.e with Local _ | Self | Int _ | Const _ -> x | _ -> hold out x.loc x in
  match p with
  | Item (m, t, b, i) -> let b = h b in Item (m, t, b, h i)
  | Member (m, r, k, b) ->
    Member (m, r, k, match struct_item b, b.e with
        | Some (c, i), Call (f, _, order) -> let c = h c in { b with e = Call (f, [ c; h i ], order) }
        | _ -> h b)

(* [read] = value, [read] being p[i] or p.name checked as a value: the value first, as CPython
   evaluates it, then the place *)
let store (chk : chk) loc (read : expr) (value : A.expr) : stmt list =
  match place_of read with
  | Some p ->
    let w = { values = []; stores = [] } in
    let places = ref [] in
    let p = hold_place (fun s -> places := !places @ s) p in
    initialize chk w loc p value;
    w.values @ !places @ w.stores
  | None -> (
    match read.e with
    | Call (_, [ b; i ], _) ->   (* an ffi.buffer's *)
      let x = chk value in
      if x.ty <> TBytes then error value.loc "must assign a bytes of length 1, not %s" (describe x.ty);
      [ Guards.mk_stmt (ExprStmt (rt ~allocates:nothing ~fails:true ~writes:true "set_buffer_item" [] TNone loc [ b; i; x ] [ 2; 0; 1 ])) loc ]
    | _ -> error loc "this cannot be assigned to")

(* b[lo:hi] = value, of an ffi.buffer *)
let store_slice (chk : chk) loc (b : expr) lo hi st (value : A.expr) : expr =
  match data_of b.ty with
  | Some Buffer ->
    if st <> None then error loc "an ffi.buffer's slice takes no step";
    let x = chk value in
    if x.ty <> TBytes && x.ty <> TByteArray then error value.loc "a slice of an ffi.buffer takes a bytes or a bytearray, not %s" (describe x.ty);
    let bound d = function None -> mk (Int d) TInt loc | Some e -> subscript_int chk e in
    rt ~allocates:nothing ~fails:true ~writes:true "set_buffer_slice" [] TNone loc [ b; bound 0L lo; bound (Syntax.Int_mode.max_value ()) hi; x ] [ 3; 0; 1; 2 ]
  | Some (Data (m, ({ d = Cdef.Ptr t | Cdef.Arr (t, _); _ } as whole))) -> (
    let lo, hi = slice_bounds loc whole t lo hi st in
    let whole = Cdef.show (Cdef.plain (Cdef.Arr (t, None))) in
    let bad (x : expr) = error value.loc "a slice of a cdata '%s' takes a list, a bytes or a bytearray of its bytes, or an array cdata of the same items, not %s" whole (describe x.ty) in
    let put name targs (x : expr) =
      rt ~allocates:nothing ~fails:true ~writes:true name targs TNone loc [ b; subscript_int chk lo; subscript_int chk hi; x ] [ 3; 0; 1; 2 ] in
    let x = array_value chk t value in
    match (x.ty, data_of x.ty, t.d) with
    | (TBytes | TByteArray), _, Cdef.Scalar (_, cpp, _) when is_byte t -> put "set_slice_bytes" [ cpp ] x
    | _, Some (Data (_, { d = Cdef.Arr (u, _); _ })), _ when same_type t u -> put "set_slice_cdata" [] x
    | TList _, _, Cdef.Scalar (_, cpp, _) ->
      (match array_fill m t ~whole x with
       | "fixed", _, _ -> error value.loc "a slice of a cdata takes a list[int] or a list[float], not %s: ffi.new(\"%s\", xs) takes it" (ty_name x.ty) whole
       | _ -> put "set_slice_list" [ cpp ] x)
    | _ -> bad x)
  | _ -> error loc "cdata of type '%s' cannot be indexed" (describe b.ty)

(* The for loop's items: whether [t] is an array, which cffi iterates *)
let is_array t = match data_of t with Some (Data (_, { d = Cdef.Arr _; _ })) -> true | _ -> false

(* -- ffi.NAME ---------------------------------------------------------------------------- *)

let null (m : Ffi.cmod) loc = rt ~allocates "null" [] (TClass (class_of m (pointer_to Cdef.void))) loc [] []

let is_null (x : expr) = match x.e with
  | Call (Builtin { info = { bcall = CFunc "snakehead::ffi::null"; _ }; _ }, [], _) -> true
  | _ -> false

let later_names = [
  ("typeof", "a C type is written as a string where it is used");
  ("callback", "the ABI mode's callbacks are not supported");
  ("new_allocator", "it comes later"); ("getctype", "it comes later");
]

let unknown loc ffi attr =
  match List.assoc_opt attr later_names with
  | Some why -> error loc "%s.%s is not supported yet: %s" ffi attr why
  | None -> error loc "%s has no attribute %s that Snakehead reads (new, NULL, cast, string, buffer, sizeof, addressof, offsetof, memmove, gc, from_buffer, unpack, new_handle, from_handle, release, dlopen, dlclose, error)" ffi attr

(* ffi.name as a value *)
let ffi_attribute (m : Ffi.cmod) loc ffi attr =
  match attr with
  | "NULL" -> null m loc
  | "new" | "cast" | "string" | "buffer" | "sizeof" | "addressof" | "offsetof" | "memmove" | "gc" | "from_buffer" | "unpack" | "new_handle" | "from_handle" | "release" | "dlopen" | "dlclose" -> error loc "%s.%s can only be called here" ffi attr
  | "error" -> error loc "%s.error is read in an except clause alone yet" ffi
  | _ -> unknown loc ffi attr

(* The C type a call names in its first argument *)
let c_type (m : Ffi.cmod) what (a : A.expr) : Cdef.ctype =
  match a.desc with
  | A.Constant (A.Str text) -> Cdef.parse_type m.env ~at:a.loc text
  | _ -> error a.loc "%s takes the C type as a literal string (its type is known when compiling)" what

let unknown_size loc (t : Cdef.ctype) = error loc "cannot instantiate ctype '%s' of unknown size" (Cdef.show t)

(* ffi.new("T *", init), ffi.new("T[n]", init), ffi.new("T[]", n or init) *)
let new_ (chk : chk) (m : Ffi.cmod) loc (a : A.expr) (init : A.expr option) : expr =
  let t = c_type m "ffi.new()" a in
  let ty = ty_of m t in
  let whole = Cdef.show t in
  let init = match init with Some { desc = A.Constant A.None_; _ } -> None | i -> i in
  let nested (b : Cdef.ctype) = match b.d with Cdef.Rec _ | Cdef.Arr _ -> true | _ -> false in
  match t.d with
  | Cdef.Ptr b ->
    if opaque b then unknown_size a.loc b;
    (match b.d with Cdef.Arr (_, None) -> unknown_size a.loc b | _ -> ());
    let c = rt ~fails:true ~allocates "new_item" [ type_arg t ] ty loc [] [] in
    (match init with
     | None -> c
     | Some v -> made loc c (fun w c -> initialize chk w loc (Item (m, b, c, int_lit loc 0)) v))
  | Cdef.Arr (b, n) -> (
    if opaque b then unknown_size a.loc b;
    let sized n = rt ~fails:true ~allocates "new_array" [ type_arg t ] ty loc [ int_lit loc n ] [ 0 ] in
    match (n, init) with
    | Some n, None -> sized n
    | _, Some ({ desc = A.List xs | A.Tuple xs; _ } as v) when nested b ->
      made loc (sized (Option.value n ~default:(List.length xs))) (fun w c -> initialize_items chk w loc m b n ~whole c v)
    | Some n, Some v ->
      let what, targs, x = array_fill m b ~whole (array_value chk b v) in
      rt ~allocates:nothing ~fails:true ~writes:true ("set_" ^ what) targs ty loc [ sized n; x ] [ 1; 0 ]
    | None, None -> error loc "ffi.new(\"%s\") needs a length or an initializer (expected new array length or list/tuple/str, not NoneType)" whole
    | None, Some v -> (
      let x = widen (array_value chk b v) in
      match x.ty with
      | TInt -> rt ~fails:true ~allocates "new_array" [ type_arg t ] ty loc [ x ] [ 0 ]
      | _ ->
        let what, targs, x = array_fill m b ~whole x in
        rt ~fails:true ~allocates ("new_of_" ^ what) (type_arg t :: targs) ty loc [ x ] [ 0 ]))
  | _ -> error a.loc "expected a pointer or array ctype, got '%s'" whole

(* ffi.cast("T", x) *)
let cast (chk : chk) (m : Ffi.cmod) loc (a : A.expr) (v : A.expr) : expr =
  let t = c_type m "ffi.cast()" a in
  let x = widen (chk v) in
  no_any x "casting it";
  let number_of (n : Cdef.ctype) = match n.d with
    | Cdef.Scalar (_, _, Cdef.KFloat) -> rt ~allocates:nothing "number_float" [] TFloat loc [ x ] [ 0 ]
    | Cdef.Scalar (_, cpp, _) -> rt ~allocates:nothing ~fails:true "number_int" [ cpp ] TInt loc [ x ] [ 0 ]
    | _ -> assert false in
  let x = match data_of x.ty with Some (Number n) -> number_of n | _ -> if x.ty = TBool then expect_ty loc ~target:TInt (Builtins.bool_int x) else x in
  match t.d with
  | Cdef.Ptr _ -> (
    let targs = [ type_arg t ] in
    match (x.ty, data_of x.ty) with
    | TInt, _ -> rt ~allocates "cast_address" targs (ty_of m t) loc [ x ] [ 0 ]
    | _, Some (Data (_, { d = Cdef.Ptr _ | Cdef.Arr _; _ })) -> rt ~allocates "cast_pointer" targs (ty_of m t) loc [ x ] [ 0 ]
    | ty, _ -> error v.loc "cannot cast to ctype '%s' from %s" (Cdef.show t) (describe ty))
  | Cdef.Scalar (_, cpp, k) -> (
    let targs = [ type_arg t; cpp ] and ty = TClass (number_class t) in
    match (x.ty, data_of x.ty) with
    (* an int past a float's range, an infinity or a nan as an integer *)
    | TInt, _ -> rt ~fails:(k = Cdef.KFloat && !Syntax.Int_mode.bigint) ~allocates "cast_int" targs ty loc [ x ] [ 0 ]
    | TFloat, _ -> rt ~fails:(k = Cdef.KInt || k = Cdef.KChar) ~allocates "cast_float" targs ty loc [ x ] [ 0 ]
    | _, Some (Data (_, { d = Cdef.Ptr _ | Cdef.Arr _; _ })) when k = Cdef.KInt -> rt ~allocates "cast_from_pointer" targs ty loc [ x ] [ 0 ]
    | ty, _ -> error v.loc "cannot cast to ctype '%s' from %s" (Cdef.show t) (describe ty))
  | _ -> error a.loc "cannot cast to ctype '%s'" (Cdef.show t)

(* ffi.addressof(x), ffi.addressof(x, "member", i, ...): a pointer to a struct, or to what is
   inside it or an array *)
let rec addressof (chk : chk) loc (x : expr) (steps : A.expr list) : expr =
  let pointer m t name targs args =
    let p = pointer_to t in
    rt ~fails:true ~allocates name (type_arg p :: targs) (ty_of m p) loc args (seq (List.length args)) in
  match (data_of x.ty, steps) with
  | Some (Data (m, ({ d = Cdef.Rec _ | Cdef.Arr _; _ } as t))), [] -> pointer m t "cast_pointer" [] [ x ]
  | Some (Data _), [] -> error loc "expected a cdata struct/union/array object, not %s" (describe x.ty)
  | Some (Data (m, { d = Cdef.Ptr t | Cdef.Arr (t, _); _ })), i :: rest when (match i.desc with A.Constant (A.Str _) -> false | _ -> true) ->
    if opaque t then error loc "ctype '%s' points to items of unknown size" (Cdef.show (pointer_to t));
    let at = subscript_int chk i in
    (match (t.d, rest) with
     | _, [] -> pointer m t "add" [] [ x; at ]
     | Cdef.Arr _, _ -> addressof chk loc (load loc (Item (m, t, x, at))) rest
     | Cdef.Rec _, { desc = A.Constant (A.Str _); _ } :: _ -> addressof chk loc (pointer m t "add" [] [ x; at ]) rest
     | _, next :: _ -> error next.loc "ffi.addressof(): '%s' has no such part" (Cdef.show t))
  | Some (Data _), ({ desc = A.Constant (A.Str n); loc = l } as f) :: rest -> (
    match record_of x.ty with
    | None -> error f.loc "with a field name argument, expected a struct or union cdata, not %s" (describe x.ty)
    | Some (m, r) ->
      let k = find_member l (describe x.ty) r n in
      let t = (member_of r k).mty in
      (match (t.d, rest) with
       | Cdef.Arr _, _ :: _ -> addressof chk loc (load loc (Member (m, r, k, x))) rest
       | _ ->
         let p = pointer m t "field_address" (layout_args r k) [ x ] in
         if rest = [] then p else addressof chk loc p rest))
  | _ -> error loc "ffi.addressof() takes a struct, a union or an array cdata, not %s" (describe x.ty)

(* A call ffi.attr(args); [lib_module]: the generated module whose `lib` a name is *)
let ffi_call (chk : chk) ~(lib_module : string -> Ffi.cmod option) ~(modules : Ffi.cmod list) (m : Ffi.cmod) loc ffi attr (args : A.expr list) (kws : A.keyword list) : expr =
  let what = ffi ^ "." ^ attr ^ "()" in
  let bind names = Bytes_check.bind loc what names args kws in
  let maxlen = function None -> mk (Int (-1L)) TInt loc | Some a -> expect_ty a.A.loc ~target:TInt (chk ~expected:TInt a) in
  match attr with
  | "new" -> (
    match bind [ "cdecl"; "init" ] with
    | [ Some a; init ] -> new_ chk m loc a init
    | _ -> error loc "%s takes a C type and an initializer" what)
  | "cast" -> (
    match bind [ "cdecl"; "ob" ] with
    | [ Some a; Some v ] -> cast chk m loc a v
    | _ -> error loc "%s takes a C type and a value" what)
  | "string" -> (
    match bind [ "cdata"; "maxlen" ] with
    | [ Some a; n ] -> (
      let x = chk a in
      match data_of x.ty with
      | Some (Data (_, { d = Cdef.Ptr b | Cdef.Arr (b, _); _ })) when is_byte b ->
        rt ~fails:true ~allocates:(Some "allocates a bytes") "string" [] TBytes loc [ x; maxlen n ] (seq 2)
      | Some _ -> error a.loc "string(): unexpected %s argument" (describe x.ty)
      | None -> error a.loc "%s takes a cdata, not %s" what (describe x.ty))
    | _ -> error loc "%s takes a cdata" what)
  | "buffer" -> (
    match bind [ "cdata"; "size" ] with
    | [ Some a; n ] -> (
      let x = chk a in
      match data_of x.ty with
      | Some (Data (_, ({ d = Cdef.Ptr _ | Cdef.Arr _; _ } as t))) ->
        (match t.d with
         | Cdef.Ptr b when opaque b && n = None -> error a.loc "don't know the size pointed to by '%s': give ffi.buffer() a size" (Cdef.show t)
         | _ -> ());
        rt ~fails:true ~allocates "buffer" [] (TClass (buffer_class ())) loc [ x; maxlen n ] (seq 2)
      | _ -> error a.loc "expected a pointer or array cdata, got %s" (describe x.ty))
    | _ -> error loc "%s takes a cdata" what)
  | "sizeof" -> (
    match bind [ "cdecl" ] with
    | [ Some ({ desc = A.Constant (A.Str _); _ } as a) ] ->
      let t = c_type m what a in
      (match t.d with
       | Cdef.Arr (_, None) -> error a.loc "ctype '%s' is of unknown size" (Cdef.show t)
       | _ when opaque t -> error a.loc "ctype '%s' is of unknown size" (Cdef.show t)
       | _ -> ());
      rt ~allocates:nothing "size_of_type" [ type_arg t ] TInt loc [] []
    | [ Some a ] -> (
      let x = chk a in
      match data_of x.ty with
      | Some (Data _) -> rt ~allocates:nothing "size_of" [] TInt loc [ x ] [ 0 ]
      | _ -> error a.loc "%s takes a C type as a literal string, or a cdata, not %s" what (describe x.ty))
    | _ -> error loc "%s takes a C type or a cdata" what)
  | "addressof" -> (
    if kws <> [] then error loc "%s takes no keyword arguments" what;
    match args with
    | a :: steps -> addressof chk loc (chk a) steps
    | [] -> error loc "%s takes a cdata" what)
  | "offsetof" -> (
    if kws <> [] then error loc "%s takes no keyword arguments" what;
    match args with
    | a :: (_ :: _ as names) ->
      let rec go (t : Cdef.ctype) = function
        | [] -> []
        | ({ A.desc = A.Constant (A.Str n); loc = l }) :: rest -> (
          match t.d with
          | Cdef.Rec r ->
            let k = find_member l ("ctype '" ^ Cdef.show t ^ "'") r n in
            rt ~allocates:nothing "offset" (layout_args r k) TInt loc [] [] :: go (member_of r k).mty rest
          | _ -> error l "with a field name argument, expected a struct or array ctype, not '%s'" (Cdef.show t))
        | (x : A.expr) :: _ -> error x.loc "%s takes members' names, as literal strings" what in
      (match go (c_type m what a) names with
       | x :: xs -> List.fold_left (fun a b -> mk (Arith (A.Add, a, b)) TInt loc) x xs
       | [] -> assert false)
    | _ -> error loc "%s takes a struct's C type and a member's name" what)
  | "from_buffer" -> (
    (* (cffi's order: the C type first, or the buffer alone, a char[]) *)
    let c, b, writable = match args, kws with
      | [ b ], [] -> (None, b, None)
      | [ c; b ], [] -> (Some c, b, None)
      | [ c; b ], [ { A.arg = Some "require_writable"; value; _ } ] -> (Some c, b, Some value)
      | _ -> error loc "%s takes a C type and a bytearray" what in
    let writable = match writable with
      | None -> false
      | Some { desc = A.Constant (A.Bool w); _ } -> w
      | Some v -> error v.loc "%s: require_writable is True or False here" what in
    let t = match c with Some c -> c_type m what c | None -> Cdef.parse_type m.env ~at:loc "char[]" in
    let x = chk b in
    (match x.ty with
     | TByteArray | TArray _ -> ()
     | TBytes when not writable -> ()
     | TBytes -> error b.loc "Object is not writable: %s of a bytes, with require_writable (CPython raises BufferError)" what
     | _ -> error b.loc "%s takes a bytes, a bytearray or an array here, whose bytes it uses in place, not %s" what (describe x.ty));
    match t.d with
    | Cdef.Arr (i, _) when opaque i -> error loc "array item of unknown size: '%s'" (Cdef.show i)
    | Cdef.Ptr _ | Cdef.Arr _ -> rt ~fails:true ~allocates "from_buffer" [ type_arg t ] (ty_of m t) loc [ x ] [ 0 ]
    | _ -> error loc "expected a pointer or array ctype, got '%s'" (Cdef.show t))
  | "unpack" -> (
    match bind [ "cdata"; "length" ] with
    | [ Some a; Some n ] -> (
      let x = chk a in
      let n = expect_ty n.A.loc ~target:TInt (chk ~expected:TInt n) in
      match data_of x.ty with
      | Some (Data (m, { d = Cdef.Ptr b | Cdef.Arr (b, _); _ })) when not (opaque b) -> (
        match b.d with
        | Cdef.Scalar (_, _, Cdef.KChar) -> rt ~fails:true ~allocates:(Some "allocates a bytes") "unpack_bytes" [] TBytes loc [ x; n ] (seq 2)
        | Cdef.Scalar (_, cpp, _) ->
          let one = (load loc (Item (m, b, x, n))).ty in
          rt ~fails:true ~allocates:(Some "allocates a list") "unpack" [ cpp ] (TList one) loc [ x; n ] (seq 2)
        | _ -> rt ~fails:true ~allocates:(Some "allocates a list") "unpack_cdata" [ type_arg b ] (TList (ty_of m b)) loc [ x; n ] (seq 2))
      | Some (Data _) -> error a.loc "cannot use unpack() on %s: its items have no size here" (describe x.ty)
      | _ -> error a.loc "%s takes a pointer or array cdata, not %s" what (describe x.ty))
    | _ -> error loc "%s takes a cdata and a length" what)
  | "new_handle" -> (
    match args, kws with
    | [ a ], [] ->
      let x = expect_ty a.loc ~target:TAny (chk ~expected:TAny a) in
      rt ~allocates ~escape:ArgsPassed "new_handle" [] (ty_of m (pointer_to Cdef.void)) loc [ x ] [ 0 ]
    | _ -> error loc "%s takes one value" what)
  | "from_handle" -> (
    match args, kws with
    | [ a ], [] -> (
      let x = chk a in
      match data_of x.ty with
      | Some (Data (_, { d = Cdef.Ptr b; _ })) when is_void b -> rt ~fails:true ~allocates:nothing "from_handle" [] TAny loc [ x ] [ 0 ]
      | _ -> error a.loc "expected a 'cdata' object with a 'void *' out of new_handle(), got %s" (describe x.ty))
    | _ -> error loc "%s takes one cdata" what)
  | "dlopen" -> (
    if not (Ffi.by_dlopen m) then
      error loc "%s: the program links the libraries of %s: for one that is opened while it runs, write set_source(\"%s\", None) in %s" what m.mname m.mname (Filename.basename m.build_file);
    let opened args = rt ~fails:true ~allocates:(Some "loads a library, whose own code may do anything") ~waits:true "dlopen" [ Ffi.library_cpp m ] (TClass (library_class m)) loc args (seq (List.length args)) in
    match args, kws with
    | [], [] -> opened []
    | [ { desc = A.Constant A.None_; _ } ], [] -> opened []
    | [ a ], [] -> (
      let x = chk a in
      match x.ty with
      | TStr | TUnion [ TStr; TNone ] | TOptional TStr -> opened [ x ]
      | TNone -> error a.loc "%s: write None itself, for what the process holds" what
      | _ -> error a.loc "%s takes a path (a str), or None for what the process holds, not %s" what (describe x.ty))
    | _ :: f :: _, _ -> error f.A.loc "%s: the flags are not supported yet (without them cffi takes RTLD_NOW)" what
    | _ -> error loc "%s takes a path, by position" what)
  | "dlclose" -> (
    match args, kws with
    | [ a ], [] -> (
      let x = chk a in
      match data_of x.ty with
      | Some (Library _) -> rt ~allocates:(Some "unloads a library, whose own code may do anything") ~waits:true ~fails:true ~writes:true "dlclose" [] TNone loc [ x ] [ 0 ]
      | _ -> error a.loc "%s takes what ffi.dlopen gave, not %s" what (describe x.ty))
    | _ -> error loc "%s takes one library" what)
  | "release" -> (
    match args, kws with
    | [ a ], [] ->
      let x = chk a in
      (match data_of x.ty with Some (Data _) -> () | _ -> error a.loc "%s takes a cdata, not %s" what (describe x.ty));
      released loc x
    | _ -> error loc "%s takes one cdata" what)
  | "memmove" -> (
    match bind [ "dest"; "src"; "n" ] with
    | [ Some d; Some s; Some n ] ->
      let side ~to_ (a : A.expr) =
        let x = chk a in
        (match (x.ty, data_of x.ty) with
         | _, Some (Data (_, { d = Cdef.Ptr _ | Cdef.Arr _; _ }) | Buffer) -> ()
         | (TByteArray | TArray _), _ -> ()
         | TBytes, _ when not to_ -> ()
         | _ -> error a.loc "%s takes a pointer or array cdata, an ffi.buffer, a bytearray or an array%s, not %s" what (if to_ then "" else " (or a bytes to read)") (describe x.ty));
        x in
      let d = side ~to_:true d in
      let s = side ~to_:false s in
      rt ~allocates:nothing ~fails:true ~writes:true "memmove" [] TNone loc [ d; s; maxlen (Some n) ] (seq 3)
    | _ -> error loc "%s takes a destination, a source and a size" what)
  | "gc" -> (
    (* ffi.gc(p, lib.f, size): a cdata of its own, with the C function that is called once it is let go of *)
    match bind [ "cdata"; "destructor"; "size" ] with
    | [ Some a; Some d; size ] -> (
      let x = chk a in
      let item = match data_of x.ty with
        | Some (Data (_, { d = Cdef.Ptr b | Cdef.Arr (b, _); _ })) -> b
        | _ -> error a.loc "%s takes a pointer or array cdata, not %s" what (describe x.ty) in
      match d.desc with
      | A.Attribute ({ desc = A.Name (l, _); _ }, name) when lib_module l <> None -> (
        let lm = Option.get (lib_module l) in
        match List.find_opt (fun (f : Cdef.fn) -> f.name = name) lm.fns with
        | None -> error d.loc "%s.%s is not a C function of the cdef" l name
        | Some { args = [ { d = Cdef.Ptr b; _ } ]; ret = { d = Cdef.Void | Cdef.Scalar _ | Cdef.Ptr _; _ }; _ } as f ->
          if not (is_void b || same_type b item) then
            error d.loc "%s.%s takes a '%s', not %s" l name (Cdef.show (pointer_to b)) (describe x.ty);
          let size = Option.map (fun (s : A.expr) -> expect_ty s.loc ~target:TInt (chk ~expected:TInt s)) size in
          let args = x :: Option.to_list size in
          rt ~allocates (Ffi.destructor_cpp lm (Option.get f)) [] x.ty loc args (seq (List.length args))
        | Some _ -> error d.loc "%s: the destructor takes one pointer and returns nothing, a number or a pointer" what)
      (* ffi.gc(p, None): p's destructor taken away *)
      | A.Constant A.None_ -> rt ~allocates:nothing ~fails:true ~writes:true "no_destructor" [] TNone loc [ x ] [ 0 ]
      | _ -> (
        let bad () = error d.loc "%s takes a C function as its destructor, lib.NAME" what in
        let f = match d.desc with A.Attribute _ | A.Name _ -> chk d | _ -> bad () in
        match callee modules f with
        | Some (fm, ({ args = [ { d = Cdef.Ptr b; _ } ]; ret = { d = Cdef.Void | Cdef.Scalar _ | Cdef.Ptr _; _ }; _ } as c)) ->
          if not (is_void b || same_type b item) then
            error d.loc "the destructor takes a '%s', not %s" (Cdef.show (pointer_to b)) (describe x.ty);
          let size = Option.map (fun (s : A.expr) -> expect_ty s.loc ~target:TInt (chk ~expected:TInt s)) size in
          let args = x :: f :: Option.to_list size in
          rt ~allocates (Ffi.destructor_cpp fm c) [] x.ty loc args (seq (List.length args))
        | Some _ -> error d.loc "%s: the destructor takes one pointer and returns nothing, a number or a pointer" what
        | None -> bad ()))
    | _ -> error loc "%s takes a cdata and a C function" what)
  | _ -> unknown loc ffi attr

(* -- operators and built-ins --------------------------------------------------------------- *)

let pointer_item t = match data_of t with
  | Some (Data (m, { d = Cdef.Ptr b | Cdef.Arr (b, _); _ })) -> Some (m, b)
  | _ -> None

(* p + n, n + p, p - n, p - q *)
let binop loc op (a : expr) (b : expr) : expr =
  let bad () = error loc "unsupported operand types %s and %s" (describe a.ty) (describe b.ty) in
  let sized (t : Cdef.ctype) =
    match t.d with
    | Cdef.Void -> ()   (* cffi counts a void as one byte *)
    | _ when opaque t -> error loc "ctype '%s' points to items of unknown size" (Cdef.show (pointer_to t))
    | _ -> () in
  match (op, pointer_item a.ty, pointer_item b.ty) with
  | (A.Add | A.Sub), Some (m, t), None when b.ty = TInt ->
    sized t;
    let p = pointer_to t in
    rt ~allocates (if op = A.Add then "add" else "subtract") [ type_arg p ] (ty_of m p) loc [ a; b ] (seq 2)
  | A.Add, None, Some (m, t) when a.ty = TInt ->
    sized t;
    let p = pointer_to t in
    rt ~allocates "add" [ type_arg p ] (ty_of m p) loc [ b; a ] [ 1; 0 ]
  | A.Sub, Some (_, t), Some (_, u) ->
    if is_array a.ty || not (same_type t u) then error loc "cannot subtract %s and %s" (describe a.ty) (describe b.ty);
    sized t;
    rt ~allocates:nothing ~fails:true "distance" [] TInt loc [ a; b ] (seq 2)
  | _ -> bad ()

(* A struct a C function takes by value: a struct cdata, or a display that makes one *)
let by_value (chk : chk) (m : Ffi.cmod) (t : Cdef.ctype) (a : A.expr) : expr =
  if is_display a then
    let p = pointer_to t in
    made a.loc (rt ~fails:true ~allocates "new_item" [ type_arg p ] (ty_of m p) a.loc [] [])
      (fun w c -> initialize chk w a.loc (Item (m, t, c, int_lit a.loc 0)) a)
  else
    let x = chk a in
    match data_of x.ty with
    | Some (Data (_, u)) when same_type t u -> x
    | _ -> error a.loc "initializer for ctype '%s' must be a list or tuple or dict or struct-cdata, not %s" (Cdef.show t) (describe x.ty)

(* p == q, p < q ...: the addresses, of pointers of any types *)
let compare loc (op : A.cmpop) (a : expr) (b : expr) : expr =
  let not_ x = mk (Not x) TBool loc in
  match (data_of a.ty, data_of b.ty) with
  | Some (Data _), Some (Data _) -> (
    let call name x y order = rt ~allocates:nothing name [] TBool loc [ x; y ] order in
    let same () =
      if is_null b then rt ~allocates:nothing "is_null" [] TBool loc [ a ] [ 0 ]
      else if is_null a then rt ~allocates:nothing "is_null" [] TBool loc [ b ] [ 0 ]
      else call "same" a b [ 0; 1 ] in
    match op with
    | A.Eq -> same ()
    | A.NotEq -> not_ (same ())
    | A.Lt -> call "less" a b [ 0; 1 ]
    | A.Gt -> call "less" b a [ 1; 0 ]
    | A.LtE -> not_ (call "less" b a [ 1; 0 ])
    | A.GtE -> not_ (call "less" a b [ 0; 1 ])
    | _ -> error loc "this comparison of %s and %s is not supported" (describe a.ty) (describe b.ty))
  | Some (Number _), _ | _, Some (Number _) -> error loc "a number cdata is compared as a number: write int(x) (or float(x)) first"
  | _ when a.ty = TNone || b.ty = TNone -> error loc "a cdata never equals None: a null pointer is ffi.NULL"
  | _ -> error loc "comparing %s and %s is not supported" (describe a.ty) (describe b.ty)

(* A cdata as a condition: a pointer that is not null; an array or a struct always is true *)
let truth loc (x : expr) : expr =
  match data_of x.ty with
  | Some (Data (_, { d = Cdef.Ptr _; _ })) -> mk (Not (rt ~allocates:nothing "is_null" [] TBool loc [ x ] [ 0 ])) TBool loc
  | _ -> error loc "a %s as a condition is not supported (a pointer is, true when it is not null)" (describe x.ty)

(* The built-in [n] of one argument that is a cdata; None for one cdata have no meaning of
   their own for (str, print...: any object's) *)
let builtin loc n (x : expr) : expr option =
  match (n, data_of x.ty) with
  | "len", Some (Data (_, { d = Cdef.Arr _; _ })) -> Some (rt ~allocates:nothing "length" [] TInt loc [ x ] [ 0 ])
  | "len", Some Buffer -> Some (rt ~allocates:nothing "buffer_length" [] TInt loc [ x ] [ 0 ])
  | "len", Some _ -> error loc "%s has no len()" (describe x.ty)
  | "bytes", Some Buffer -> Some (rt ~fails:true ~allocates:(Some "allocates a bytes") "buffer_bytes" [] TBytes loc [ x ] [ 0 ])
  | "bytes", Some _ -> error loc "bytes() of %s is not supported: write ffi.string(p) or ffi.buffer(p, n)[:]" (describe x.ty)
  | "list", Some (Data (m, { d = Cdef.Arr (b, _); _ })) ->
    let name, targs, _ = reader b in
    if opaque b then unknown_size loc b;
    Some (rt ~fails:true ~allocates:(Some "allocates a list") (if name = "item" then "to_list" else "to_list_cdata") targs (TList (ty_of m b)) loc [ x ] [ 0 ])
  | "list", Some _ -> error loc "%s does not support iteration" (describe x.ty)
  | "int", Some (Number { d = Cdef.Scalar (_, _, Cdef.KFloat); _ }) ->
    Some (call FloatToInt TInt loc [ rt ~allocates:nothing "number_float" [] TFloat loc [ x ] [ 0 ] ])
  | "int", Some (Number { d = Cdef.Scalar (_, cpp, _); _ }) -> Some (rt ~allocates:nothing ~fails:true "number_int" [ cpp ] TInt loc [ x ] [ 0 ])
  | "float", Some (Number { d = Cdef.Scalar (_, _, Cdef.KFloat); _ }) -> Some (rt ~allocates:nothing "number_float" [] TFloat loc [ x ] [ 0 ])
  | ("int" | "float"), Some _ -> error loc "%s() not supported on %s" n (describe x.ty)
  | "bool", Some _ -> Some (truth loc x)
  | _ -> None

(* -- extern "Python" ----------------------------------------------------------------------- *)

(* The module's body with each function under @ffi.def_extern() made an ordinary one: the
   decorator taken off and noted (Ffi.defined), the hints the cdef gives filled in where the
   function leaves them out (a cdata's has no other way to be written), and those it has
   compared with the cdef. The decorator's time does not matter here: C may call the function
   from the program's start (under cffi, once the module ran the def). *)
let callbacks ~cname (body : S.stmt list) : S.stmt list =
  let ffis = List.concat_map (fun (s : S.stmt) -> match s.s with
      | S.ImportFrom (Some m, names, 0) when Ffi.is_module m ->
        List.filter_map (fun (a : S.alias) -> if a.aname = "ffi" then Some (Option.value a.asname ~default:"ffi", Ffi.find m) else None) names
      | _ -> []) body in
  let def_extern (d : S.expr) = match d.desc with
    | S.Call ({ desc = S.Attribute ({ desc = S.Name n; _ }, "def_extern"); _ }, args, kws) ->
      Option.map (fun m -> (m, n, args, kws, d.loc)) (List.assoc_opt n ffis)
    | S.Attribute ({ desc = S.Name n; _ }, "def_extern") when List.mem_assoc n ffis ->
      error d.loc "write @%s.def_extern(), with the parentheses" n
    | _ -> None in
  let one (s : S.stmt) (f : S.funcdef) =
    match List.partition_map (fun d -> match def_extern d with Some x -> Left x | None -> Right d) f.decorators with
    | [], _ -> s
    | _ :: (_, _, _, _, l) :: _, _ -> error l "a function takes one def_extern()"
    | [ (m, ffi, args, kws, dl) ], decorators ->
      let name = ref f.fname and on_error = ref None in
      let what = ffi ^ ".def_extern()" in
      let literal (e : S.expr) = match e.desc with
        | S.Constant (S.Str n) -> n
        | _ -> error e.loc "%s takes the C function's name as a literal string" what in
      List.iteri (fun i (a : S.expr) -> if i = 0 then name := literal a else error a.loc "%s takes name=, error= and onerror= by keyword" what) args;
      List.iter (fun (k : S.keyword) -> match k.arg with
          | Some "name" -> name := literal k.value
          | Some "error" -> on_error := Some k.value
          | Some "onerror" -> error k.kloc "%s: onerror= is not supported yet: catch the exception in the function" what
          | _ -> error k.kloc "%s takes name= and error=" what) kws;
      let cb = match List.find_opt (fun (c : Cdef.callback) -> c.cfn.name = !name) m.callbacks with
        | Some c -> c
        | None -> error dl "%s.def_extern('%s'): no 'extern \"Python\"' function with this name in the cdef of %s" ffi !name m.mname in
      (match List.find_opt (fun (d : Ffi.defined) -> d.cmod == m && d.cb == cb) !Ffi.defined with
       | Some _ -> error dl "%s.def_extern('%s'): the function is defined twice (cffi keeps the last)" ffi !name
       | None -> ());
      (match !on_error with
       | None -> ()
       | Some e ->
         let bad () = error e.loc "%s: error= is a literal of the C result's type, '%s'" what (Cdef.show cb.cfn.ret) in
         let e' = match e.desc with S.UnaryOp (S.USub, x) -> x | _ -> e in
         (match (e'.desc, cb.cfn.ret.d) with
          | S.Constant (S.Int _), Cdef.Scalar (_, _, (Cdef.KInt | Cdef.KFloat)) | S.Constant (S.Float _), Cdef.Scalar (_, _, Cdef.KFloat) -> ()
          | S.Constant (S.Bool _), Cdef.Scalar (_, _, Cdef.KBool) when e' == e -> ()
          | _ -> bad ()));
      if f.is_async || f.type_params <> [] || SW.contains_yield f.body then
        error s.sloc "%s: C calls a plain function (not async, generic or a generator)" what;
      let a = f.fargs in
      if a.kwonlyargs <> [] || a.vararg <> None || a.kwarg <> None || a.defaults <> [] then
        error s.sloc "%s: C passes its arguments by position: plain parameters without defaults" what;
      let params = a.posonlyargs @ a.args in
      if List.length params <> List.length cb.cfn.args then
        error s.sloc "%s takes %d argument%s: %s" !name (List.length cb.cfn.args) (if List.length cb.cfn.args = 1 then "" else "s")
          (Cdef.declare_as ~cpp:false (Cdef.plain (Cdef.Fn (cb.cfn.ret, cb.cfn.args))) !name);
      let hint what (t : Cdef.ctype) (given : S.expr option) l =
        let ty = ty_of m t in
        let text = match ty with TNone -> "None" | TClass c -> c.cname | t -> ty_name t in
        (match given with
         | None -> ()
         | Some ({ desc = S.Name n; _ } | { desc = S.Constant (S.Str n); _ }) when n = text && not (is_cdata ty) -> ()
         | Some { desc = S.Constant S.None_; _ } when ty = TNone -> ()
         (* a cdata, an Any to mypy, whose C type the cdef gives; or the hint that says it *)
         | Some { desc = S.Name "Any"; _ } when is_cdata ty -> ()
         | Some { desc = S.Subscript ({ desc = S.Name "Annotated"; _ }, { desc = S.Tuple ({ desc = S.Attribute ({ desc = S.Name r; _ }, "CData"); _ } :: { desc = S.Constant (S.Str c); loc } :: _); _ }); _ }
           when is_cdata ty && List.mem_assoc r ffis ->
           if not (equal_ty (!Types.cdata_annotation (List.assoc r ffis).mname loc c) ty) then
             error loc "the cdef says %s is '%s', not '%s'" what (Cdef.show t) c
         | Some g when is_cdata ty ->
           error g.loc "the cdef says %s is a cdata '%s': write Annotated[%s.CData, \"%s\"] (or Any, or no hint)" what (Cdef.show t) ffi (Cdef.show t)
         | Some g -> error g.loc "the cdef says %s is '%s', which is %s in Python" what (Cdef.show t) text);
        let e = if ty = TNone then S.mk (S.Constant S.None_) l else S.mk (S.Name text) { l with line = 1; end_line = 1 } in
        Some e in
      let typed = List.map2 (fun (p : S.arg) t -> { p with annotation = hint p.name t p.annotation p.aloc }) params cb.cfn.args in
      let k = List.length a.posonlyargs in
      let fargs = { a with posonlyargs = List.filteri (fun i _ -> i < k) typed; args = List.filteri (fun i _ -> i >= k) typed } in
      let returns = hint "the result" cb.cfn.ret f.returns s.sloc in
      Ffi.defined := { Ffi.in_module = cname; pyname = f.fname; cmod = m; cb; on_error = !on_error } :: !Ffi.defined;
      { s with s = S.FunctionDef { f with decorators; fargs; returns } } in
  if List.for_all (fun (_, m) -> not (Ffi.defines_callbacks m)) ffis && not (List.exists (fun (s : S.stmt) -> match s.s with
      | S.FunctionDef f -> List.exists (fun d -> def_extern d <> None) f.decorators | _ -> false) body) then body
  else List.map (fun (s : S.stmt) -> match s.s with S.FunctionDef f -> one s f | _ -> s) body
