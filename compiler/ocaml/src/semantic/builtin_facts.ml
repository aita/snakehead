(* SPDX-License-Identifier: MIT *)
(* What each built-in is and does (Hir.builtin_info): how C++ calls it, whether it can fail,
   what it allocates, its side effects, whether it writes its receiver and what it does with
   its arguments. The checker attaches the facts to every call of a built-in it makes (through
   [call] and [call_]), and every later pass reads them there: the effects, the escape
   analysis, the lowering's evaluation order and the C++ it writes. Builtins includes this
   module (Builtins.info_of); it is apart only because Types makes calls of built-ins too. *)

open Hir

type info = builtin_info

(* What a built-in allocates, as @noalloc reports it, is said of each: [nothing], or what. There is no
   default, so that one registered without a word of it does not compile: the shadow stack trusts it
   (Effects.expr_unsafe, Shadow), and a loop that calls one wrongly said to allocate nothing never collects.
   An int result that may be a big int is not to be said here (Effects.makes_int). *)
let nothing : string option = None
let fact ?(fails = false) ~allocates ?(waits = false) ?(level = Pure) ?(writes = false) ?(escape = ArgsPassed) cpp =
  { bcall = cpp; bfails = fails; balloc = allocates; bwaits = waits; level; writes_receiver = writes; args_escape = escape }

(* What a method of a container stores its arguments in (escape analysis) *)
let in_container = ArgsStored "stored in a container"

(* A method of a str (or of a list, set or dict) that makes a new str or list allocates it *)
let str_or_list (ret : ty) =
  match ret with TStr | TTuple _ -> Some "allocates a str" | TList _ -> Some "allocates a list" | _ -> None

(* The facts of a built-in other than [Runtime] (whose facts its maker gives), by what it is,
   the type of its result and its arguments. *)
let info_of (bk : bkind) (ret : ty) : info =
  match bk with
  | Print _ -> fact ~allocates:nothing ~waits:true ~level:Ordered ~escape:ArgsPrinted CForm
  | Len -> fact ~allocates:nothing ~escape:ArgsPrinted (CFunc "snakehead::len")
  | ParseInt -> fact ~allocates:nothing ~fails:true (CFunc "snakehead::parse_int")
  | ParseIntBase -> fact ~allocates:nothing ~fails:true (CFunc "snakehead::parse_int_base")
  | FloatToInt -> fact ~allocates:nothing ~fails:true (CFunc "snakehead::to_int")
  | Abs -> fact ~allocates:nothing (CFunc "snakehead::abs")
  | RandomRandom -> fact ~allocates:nothing ~level:Ordered (CFunc "snakehead::random::random")
  | RandomSeed -> fact ~allocates:nothing ~level:Ordered (CFunc "snakehead::random::seed")
  | ThirdPartyNotices -> fact ~allocates:(Some "allocates a str") (CFunc "snakehead::third_party_notices")
  | Append ->
    fact ~allocates:(Some "appends to a list, which can allocate") ~level:Heap ~writes:true
      ~escape:(ArgsStored "stored in a list") (CMethod "append")
  | DictView view -> fact ~allocates:nothing ~escape:in_container (CMethod view)   (* views: nothing allocated *)
  | Contains _ -> fact ~allocates:nothing ~escape:ArgsPrinted CForm
  | DictLit -> fact ~allocates:(Some "allocates a dict") CForm
  | DictMerge -> fact ~allocates:(Some "merges into a dict, which can allocate") ~level:Heap ~writes:true ~escape:in_container (CFunc "snakehead::dict_merged")
  | SetLit -> fact ~allocates:(Some "allocates a set") CForm
  | DictSet -> fact ~allocates:(Some "stores into a dict, which can allocate") ~level:Heap ~writes:true (CMethod "set")
  | DelItem -> fact ~allocates:nothing ~fails:true ~level:Heap ~writes:true (CMethod "erase")
  | Sorted -> fact ~allocates:(Some "allocates a list") (CMethod "sorted")
  | StrOf | ReprOf -> fact ~allocates:(Some "allocates a str") ~escape:ArgsPrinted CForm
  | Ord -> fact ~allocates:nothing ~fails:true (CFunc "snakehead::ord")
  | Chr -> fact ~fails:true ~allocates:(Some "allocates a str") (CFunc "snakehead::chr")
  | ParseFloat -> fact ~allocates:nothing ~fails:true (CFunc "snakehead::parse_float")
  | StrSlice -> fact ~allocates:(Some "allocates a str") (CMethod "slice")
  | EnumName -> fact ~allocates:(Some "allocates a str") CForm
  | EnumValue -> fact ~allocates:(if ret = TStr then Some "allocates a str" else None) (CFunc "enum_value_")
  | EnumOf _ | EnumNamed _ -> fact ~allocates:nothing ~fails:true CForm
  | EnumAll _ | ClassObject _ -> fact ~allocates:nothing CForm
  | AssertFail -> fact ~allocates:nothing ~fails:true CForm
  | StoreFixed k -> fact ~allocates:nothing ~fails:(k = F32) CForm   (* f32 of a finite value beyond its range: OverflowError; integers wrap (WrapFixed) *)
  | WrapFixed _ -> fact ~allocates:nothing CForm
  | GenOp op ->
    let name = match op with
      | "next" -> "snakehead::next_or_stop"
      | "next_or" -> "snakehead::next_or"
      | "send" -> "snakehead::send"
      | "throw" -> "snakehead::throw_into"
      | "copy" -> "snakehead::copy_generator"
      | _ -> "snakehead::close_by_hand" in
    (* runs the generator, which may fail *)
    fact ~fails:true ~allocates:(Some "resumes a generator, which may do anything") ~level:Heap (CFunc name)
  | Round -> fact ~allocates:nothing ~fails:true (CFunc "snakehead::round_float")   (* nan, an infinity, beyond 64 bits *)
  | RoundDigits TFloat -> fact ~allocates:nothing ~fails:true (CFunc "snakehead::round_float_digits")   (* beyond double *)
  | RoundDigits _ -> fact ~allocates:nothing (CFunc "snakehead::round_int_digits")   (* wraps beyond 64 bits *)
  | DivMod TFloat -> fact ~allocates:nothing ~fails:true (CFunc "snakehead::divmod_float")   (* by zero *)
  | DivMod _ -> fact ~allocates:nothing ~fails:true (CFunc "snakehead::divmod_int")   (* by zero *)
  | PowMod -> fact ~allocates:nothing ~fails:true (CFunc "snakehead::pow_mod")   (* mod 0, no inverse *)
  | Hash t ->
    (* an object's __hash__ may raise *)
    let rec has_param = function
      | TTuple ts -> List.exists has_param ts
      | TFrozenSet t -> has_param t
      | TVar _ -> true
      | _ -> false in
    let name = match t with
      | TInt -> "snakehead::hash_int" | TFloat -> "snakehead::hash_float" | TBool -> "snakehead::hash_bool"
      | TStr -> "snakehead::hash_str" | TBytes -> "snakehead::hash_bytes" | TFrozenSet _ -> "snakehead::hash_frozenset" | TVar _ -> "snakehead::hash_param" | _ -> "snakehead::hash_tuple" in
    fact ~allocates:nothing ~fails:(has_param t) (CFunc name)
  | IterOp "borrow" -> fact ~allocates:nothing (CFunc "snakehead::borrow")
  | IterOp op ->
    (* the iterator keeps its arguments (a list, a function, the sources) *)
    let name = match op with
      | "iter" -> "snakehead::iter_list" | "reversed" -> "snakehead::reversed_list" | "map" -> "snakehead::map_iter"
      | "filter" -> "snakehead::filter_iter" | "zip" -> "snakehead::zip_iter"
      | "enumerate" -> "snakehead::enumerate_iter" | _ -> "snakehead::filter_true" in
    fact ~allocates:(Some "allocates an iterator") (CFunc name)
  | FrozenSetOf -> fact ~allocates:(Some "allocates a frozenset") (CFunc "snakehead::frozenset_of")
  | RangeLast -> fact ~allocates:nothing (CFunc "snakehead::range_last")
  (* the box is a value: storing a number or an object pointer in it allocates nothing (the
     escape analysis follows the object through it, Escape.flows) *)
  (* dynamic code (only the VM runs it): may raise anything, allocate, call script code *)
   | Dyn "builtin:unbound" -> fact ~allocates:nothing CForm   (* (a constant) *)
  | Dyn "builtin:omitted" -> fact ~allocates:nothing CForm   (* a constant *)
  | Dyn _ -> fact ~fails:true ~allocates:(Some "runs a dynamic operation, which may do anything") ~level:Heap ~writes:true ~escape:ArgsPassed CForm
  | DynTo _ -> fact ~allocates:nothing ~fails:true ~escape:ArgsPrinted CForm   (* another type: TypeError *)
  | AnyBox | AnyIs _ | IsType _ -> fact ~allocates:nothing ~escape:ArgsPrinted CForm
  | AnyGet (TTupleOf _) -> fact ~allocates:(Some "makes a NamedTuple's tuple of an object") ~fails:true ~escape:ArgsPrinted CForm
  | AnyGet _ -> fact ~allocates:nothing ~fails:true ~escape:ArgsPrinted CForm   (* another type by now: TypeError *)
  | Narrow _ -> fact ~allocates:nothing ~fails:true ~escape:ArgsPrinted CForm   (* another type: TypeError *)
  (* reflection (4.5): never @noalloc (it counts as allocating), may fail, raises nothing;
     every object it takes escapes (the receiver too: steps 2 and 3 run code on it) *)
  | Reflect (op, _) ->
    fact ~fails:true ~allocates:(Some "reflects on an object by name, which may allocate") ~level:Heap
      ~writes:(op = "setattr" || op = "set") ~escape:ArgsPassed CForm
  (* a job copies its arguments (they escape no further) and runs its function on another thread;
     result() waits, adopts the job's heap, and raises what left the job *)
  | JobSubmit -> fact ~fails:true ~allocates:(Some "submits a job, which allocates") ~waits:true ~level:Heap ~escape:ArgsPrinted CForm
  | JobOp ("done" | "shutdown" as op) -> fact ~allocates:nothing ~waits:(op = "shutdown") ~level:Heap ~escape:ArgsPrinted CForm
  (* max_workers <= 0 is CPython's ValueError *)
  | ExecutorNew -> fact ~fails:true ~allocates:(Some "makes an executor, which allocates") ~level:Heap ~escape:ArgsPrinted CForm
  | JobOp op -> fact ~fails:true ~allocates:(Some "waits for a job and takes in its heap") ~waits:(op = "result") ~level:Heap ~escape:ArgsPrinted CForm
  | Runtime -> invalid_arg "Builtin_facts.info_of: a runtime call's facts come from its maker"

(* A record's values given to the runtime (Check.log_call): what their __repr__ raises stays in the record *)
let logs (b : builtin) = match b.info.bcall with CFunc n -> String.starts_with ~prefix:"snakehead::log::" n | _ -> false

(* Whether a built-in makes the text of its arguments, by their __str__ or __repr__ *)
let shows (b : builtin) = match b.bk with Print _ | StrOf | ReprOf -> true | _ -> logs b

(* A runtime function or method: the facts its maker knows. *)
let runtime = fact

(* A runtime function calling a key function (min(xs, key=f)): it may fail, and @noalloc code
   cannot call it, since the key function may do anything. *)
let key_runtime name =
  runtime ~fails:true ~allocates:(Some "calls its key function, a function value, which may do anything") (CFunc name)

(* A method of a list, dict, set or str: it writes its receiver or not, may fail, and stores
   its arguments in the receiver. *)
let method_fact ~allocates ~writes ~fails name =
  fact ~fails ~allocates ~level:(if writes then Heap else Pure) ~writes ~escape:in_container (CMethod name)

let call_ bk ty loc args order = mk (Call (Builtin { bk; info = info_of bk ty }, args, order)) ty loc

let call bk ty loc args = call_ bk ty loc args (List.init (List.length args) Fun.id)

(* A call of a runtime function or method with the facts [info]. *)
let call_rt_ info ty loc args order = mk (Call (Builtin { bk = Runtime; info }, args, order)) ty loc

let call_rt info ty loc args = call_rt_ info ty loc args (List.init (List.length args) Fun.id)

(* The memoryview of typed code (stdlib/snakehead_memoryview.py) *)
let is_view = function TClass c -> c.cname = "memoryview" && c.cmod = "snakehead_memoryview" && Stdmods.is_std_module c.cmod | _ -> false
