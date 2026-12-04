(* What each built-in is and does (Hir.builtin_info): how C++ calls it, whether it can fault,
   what it allocates, its side effects, whether it writes its receiver and what it does with
   its arguments. The checker attaches the facts to every call of a built-in it makes (through
   [call] and [call_]), and every later pass reads them there: the effects, the escape
   analysis, the lowering's evaluation order and the C++ it writes. Builtins includes this
   module (Builtins.info_of); it is apart only because Types makes calls of built-ins too. *)

open Hir

type info = builtin_info

let fact ?(faults = false) ?allocates ?(level = Pure) ?(writes = false) ?(escape = ArgsPassed) cpp =
  { bcall = cpp; bfaults = faults; balloc = allocates; level; writes_receiver = writes; args_escape = escape }

(* What a method of a container stores its arguments in (escape analysis) *)
let in_container = ArgsStored "stored in a container"

(* A method of a str (or of a list, set or dict) that makes a new str or list allocates it *)
let str_or_list (ret : ty) =
  match ret with TStr | TTuple _ -> Some "allocates a str" | TList _ -> Some "allocates a list" | _ -> None

(* The facts of a built-in other than [Runtime] (whose facts its maker gives), by what it is,
   the type of its result and its arguments. *)
let info_of (bk : bkind) (ret : ty) : info =
  match bk with
  | Print _ -> fact ~level:Ordered ~escape:ArgsPrinted CForm
  | Len -> fact ~escape:ArgsPrinted (CFunc "snakehead::len")
  | ParseInt -> fact ~faults:true (CFunc "snakehead::parse_int")
  | FloatToInt -> fact ~faults:true (CFunc "snakehead::to_int")
  | Abs -> fact (CFunc "snakehead::abs")
  | MathSqrt -> fact ~faults:true (CFunc "snakehead::math::sqrt")
  | MathSin -> fact (CFunc "snakehead::math::sin")
  | MathCos -> fact (CFunc "snakehead::math::cos")
  | MathFabs -> fact (CFunc "snakehead::math::fabs")
  | RandomRandom -> fact ~level:Ordered (CFunc "snakehead::random::random")
  | RandomSeed -> fact ~level:Ordered (CFunc "snakehead::random::seed")
  | PerfCounter -> fact ~level:Ordered (CFunc "snakehead::time::perf_counter")
  | ThirdPartyNotices -> fact ~allocates:"allocates a str" (CFunc "snakehead::third_party_notices")
  | Append ->
    fact ~allocates:"appends to a list, which can allocate" ~level:Heap ~writes:true
      ~escape:(ArgsStored "stored in a list") (CMethod "append")
  | DictView view -> fact ~escape:in_container (CMethod view)   (* views: nothing allocated *)
  | Contains _ -> fact ~escape:ArgsPrinted CForm
  | DictLit -> fact ~allocates:"allocates a dict" CForm
  | SetLit -> fact ~allocates:"allocates a set" CForm
  | DictSet -> fact ~allocates:"stores into a dict, which can allocate" ~level:Heap ~writes:true (CMethod "set")
  | DelItem -> fact ~faults:true ~level:Heap ~writes:true (CMethod "erase")
  | Sorted -> fact ~allocates:"allocates a list" (CMethod "sorted")
  | StrOf | ReprOf -> fact ~allocates:"allocates a str" ~escape:ArgsPrinted CForm
  | Ord -> fact ~faults:true (CFunc "snakehead::ord")
  | Chr -> fact ~faults:true ~allocates:"allocates a str" (CFunc "snakehead::chr")
  | ParseFloat -> fact ~faults:true (CFunc "snakehead::parse_float")
  | StrSlice -> fact ~allocates:"allocates a str" (CMethod "slice")
  | EnumName -> fact ~allocates:"allocates a str" CForm
  | EnumValue -> fact ?allocates:(if ret = TStr then Some "allocates a str" else None) (CFunc "enum_value_")
  | EnumOf _ | EnumNamed _ -> fact ~faults:true CForm
  | EnumAll _ -> fact CForm
  | AssertFail -> fact ~faults:true CForm
  | StoreFixed k -> fact ~faults:(k = F32) CForm   (* f32 of a finite value beyond its range: OverflowError; integers wrap (WrapFixed) *)
  | WrapFixed _ -> fact CForm
  | GenOp op ->
    let name = match op with
      | "next" -> "snakehead::next_or_stop"
      | "next_or" -> "snakehead::next_or"
      | "send" -> "snakehead::send"
      | "throw" -> "snakehead::throw_into"
      | _ -> "snakehead::close_by_hand" in
    (* runs the generator, which may fault *)
    fact ~faults:true ~allocates:"resumes a generator, which may do anything" ~level:Heap (CFunc name)
  | Round -> fact ~faults:true (CFunc "snakehead::round_float")   (* nan, an infinity, beyond 64 bits *)
  | RoundDigits TFloat -> fact ~faults:true (CFunc "snakehead::round_float_digits")   (* beyond double *)
  | RoundDigits _ -> fact ~faults:true (CFunc "snakehead::round_int_digits")   (* beyond 64 bits *)
  | DivMod TFloat -> fact ~faults:true (CFunc "snakehead::divmod_float")   (* by zero *)
  | DivMod _ -> fact ~faults:true (CFunc "snakehead::divmod_int")   (* by zero, overflow *)
  | PowMod -> fact ~faults:true (CFunc "snakehead::pow_mod")   (* mod 0, no inverse *)
  | Hash t ->
    (* a float's nan faults: CPython hashes the object's identity *)
    let rec has_float = function
      | TFloat -> true
      | TTuple ts -> List.exists has_float ts
      | TFrozenSet t -> has_float t
      | _ -> false in
    let name = match t with
      | TInt -> "snakehead::hash_int" | TFloat -> "snakehead::hash_float" | TBool -> "snakehead::hash_bool"
      | TStr -> "snakehead::hash_str" | TFrozenSet _ -> "snakehead::hash_frozenset" | _ -> "snakehead::hash_tuple" in
    fact ~faults:(has_float t) (CFunc name)
  | IterOp "borrow" -> fact (CFunc "snakehead::borrow")
  | IterOp op ->
    (* the iterator keeps its arguments (a list, a function, the sources) *)
    let name = match op with
      | "iter" -> "snakehead::iter_list" | "reversed" -> "snakehead::reversed_list" | "map" -> "snakehead::map_iter"
      | "filter" -> "snakehead::filter_iter" | "zip" -> "snakehead::zip_iter"
      | "enumerate" -> "snakehead::enumerate_iter" | _ -> "snakehead::filter_true" in
    fact ~allocates:"allocates an iterator" (CFunc name)
  | FrozenSetOf -> fact ~faults:true ~allocates:"allocates a frozenset" (CFunc "snakehead::frozenset_of")   (* a nan element *)
  | RangeLast -> fact ~faults:true (CFunc "snakehead::range_last")   (* beyond 64 bits *)
  (* the box is a value: storing a number or an object pointer in it allocates nothing (the
     escape analysis follows the object through it, Escape.flows) *)
  | AnyBox | AnyIs _ -> fact ~escape:ArgsPrinted CForm
  | AnyGet _ -> fact ~faults:true ~escape:ArgsPrinted CForm   (* another type by now: TypeError *)
  (* reflection (4.5): never realtime (it counts as allocating), may fault, raises nothing;
     every object it takes escapes (the receiver too: steps 2 and 3 run code on it) *)
  | Reflect (op, _) ->
    fact ~faults:true ~allocates:"reflects on an object by name, which may allocate" ~level:Heap
      ~writes:(op = "setattr" || op = "set") ~escape:ArgsPassed CForm
  (* a job copies its arguments (they escape no further) and runs its function on another thread;
     result() waits, adopts the job's heap, and raises what left the job *)
  | JobSubmit -> fact ~faults:true ~allocates:"submits a job, which allocates" ~level:Heap ~escape:ArgsPrinted CForm
  | JobOp "done" -> fact ~level:Heap ~escape:ArgsPrinted CForm
  | JobOp _ -> fact ~faults:true ~allocates:"waits for a job and takes in its heap" ~level:Heap ~escape:ArgsPrinted CForm
  | Runtime -> invalid_arg "Builtin_facts.info_of: a runtime call's facts come from its maker"

(* A runtime function or method: the facts its maker knows. *)
let runtime = fact

(* A runtime function calling a key function (min(xs, key=f)): it may fault, and realtime code
   cannot call it, since the key function may do anything. *)
let key_runtime name =
  runtime ~faults:true ~allocates:"calls its key function, a function value, which may do anything" (CFunc name)

(* A method of a list, dict, set or str: it writes its receiver or not, may fault, and stores
   its arguments in the receiver. *)
let method_fact ?allocates ~writes ~faults name =
  fact ~faults ?allocates ~level:(if writes then Heap else Pure) ~writes ~escape:in_container (CMethod name)

let call_ bk ty loc args order = mk (Call (Builtin { bk; info = info_of bk ty }, args, order)) ty loc

let call bk ty loc args = call_ bk ty loc args (List.init (List.length args) Fun.id)

(* A call of a runtime function or method with the facts [info]. *)
let call_rt_ info ty loc args order = mk (Call (Builtin { bk = Runtime; info }, args, order)) ty loc

let call_rt info ty loc args = call_rt_ info ty loc args (List.init (List.length args) Fun.id)
