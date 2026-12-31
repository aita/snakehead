(* SPDX-License-Identifier: MIT *)
(* The classes no object of which another thread can reach (docs/design/threads-gc.md section 9): their fields are
   read and stored as in a program without threads, and a store into one asks nothing.

   An object is shared when it is promoted, and it is promoted when it is reachable from an object that already is,
   from a module variable a started thread may touch (Thread_vars) or from what a Thread is given. So the classes
   that may be promoted are those that the types of these lead to: by the elements of a container, the
   fields of a class and of its bases, and every class below, as an object may be of one. Every other class is unshared,
   if no class below it may be promoted either.

   What the walk cannot follow makes every class one that may be promoted: an Any, a Protocol, an iterator, an
   exception (its args), a host's class, a type parameter that is not its class's own, dynamic code, reflection, a C library, a job.
   Under a host that shares objects (Handle::share, begin_sharing) nothing is said to be unshared: build(host_shares=True) says that it
   does, and one that does not say so is refused both. What it keeps otherwise it uses on the program's own thread.

   The proof is tested in every build: such a class's objects have a type whose promotion is a fatal error
   (snakehead::never_shared). *)

open Hir

exception Anything of string

(* The classes proven, by module and name (a generic class once, for all its instances). Lifetime: one program. *)
let unshared : (string * string, unit) Hashtbl.t = Hashtbl.create 16

(* Why there are none, or None *)
let nothing : string option ref = ref None

let is_unshared (c : cls) =
  let g = generic_of c in
  Syntax.Threads.marked_stores () && begin
    let r = Hashtbl.mem unshared (g.cmod, g.cname) in
    Facts.note "unshared-class" (g.cmod ^ "." ^ g.cname) (fun () -> if r then "1" else "0");
    r
  end

(* The class of [c]'s chain that declares the field [f]: every access of it, through whichever class, asks about this one *)
let declares (c : cls) (f : field) =
  let rec up (c : cls) =
    let g = generic_of c in
    if List.exists (fun (d : field) -> d.fname = f.fname) g.fields then
      match (match g.base with Some b -> up b | None -> None) with Some d -> Some d | None -> Some g
    else match g.base with Some b -> up b | None -> None in
  Option.value (up c) ~default:(generic_of c)

(* Whether the field [f] of an object of type [t] is one no other thread comes to *)
let own_field (t : ty) (f : field) =
  match t with
  | TClass c -> (not c.value) && is_unshared (declares c f)
  | _ -> false

(* Whether the class of an argument for the type parameter [n] is reached with a [t]. One that only a function type
   names is not, class Fn[U](Base[Callable[[U], int]]): a U that the object holds is nowhere in the types of what is shared. *)
let rec holds_param n (t : ty) = match t with
  | TVar m -> m = n
  | TList t | TTupleOf t | TSet t | TFrozenSet t | TOptional t | TMaybe t -> holds_param n t
  | TDict (k, v) | TDictView (_, k, v) -> holds_param n k || holds_param n v
  | TTuple ts | TUnion ts -> List.exists (holds_param n) ts
  | TClass c -> List.exists (holds_param n) c.targs
  | _ -> false

let program (p : program) =
  Hashtbl.reset unshared;
  nothing := None;
  let anything what = raise (Anything what) in
  if Syntax.Threads.marked_stores () then try
    if !Syntax.Threads.always then anything "every program is built as one with threads";
    if not (!Syntax.Threads.whole || !Syntax.Threads.host_keeps) then anything "a host may share any object (build(host_shares=True), or no `snakehead build`)";
    if Hashtbl.length Ffi.modules > 0 then anything "a C library may keep an object";
    let funcs = program_funcs p and classes = program_classes p in
    let bodies = List.map (fun (f : func) -> f.body) funcs @ List.map (fun (m : meth) -> m.mbody) (program_meths p)
      @ List.filter_map (fun (m : module_) -> Option.map (fun (f : func) -> f.body) m.main) p.modules in
    let everywhere f = List.iter (List.iter (iter_stmt (fun s -> List.iter (iter_expr f) (stmt_exprs s)))) bodies in
    let reached : (string * string, unit) Hashtbl.t = Hashtbl.create 16 in
    let seen = ref [] and functions_seen = ref false in
    (* [own]: in a class's own fields, whose type parameters are its instances' arguments, reached beside it *)
    let rec ty ~own (t : ty) =
      match t with
      | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TNone | TFixed _ | TEnum _ | TLiteral _ | TArray _ | TType _ | TExcType -> ()
      | TList t | TTupleOf t | TSet t | TFrozenSet t | TOptional t | TMaybe t -> ty ~own t
      | TDict (k, v) | TDictView (_, k, v) -> ty ~own k; ty ~own v
      | TTuple ts | TUnion ts -> List.iter (ty ~own) ts
      | TVar n -> if not own then anything ("the type parameter " ^ n)
      | TFunc _ -> functions ()
      | TClass c -> cls ~own c
      | TAny -> anything "an Any"
      | TTraceback -> anything "a traceback"
      | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor -> anything "an iterator, a coroutine or a job"
    and cls ~own (c : cls) =
      List.iter (ty ~own) c.targs;
      let g = generic_of c in
      if not (List.memq g !seen) then begin
        seen := g :: !seen;
        if g.cbuiltin then anything ("the built-in class " ^ g.cname);
        if g.chost <> None then anything ("the host's class " ^ g.cname);
        if is_protocol g then anything ("the Protocol " ^ g.cname);
        Hashtbl.replace reached (g.cmod, g.cname) ();
        let threads = Stdmods.is_std_module g.cmod && g.cmod = "threading" && g.cname = "Thread" in
        List.iter (fun (f : field) ->
            (* (a Thread's target: what it is given is looked at where it is given, below) *)
            match f.fty with
            | (TFunc _ | TOptional (TFunc _)) when threads -> ()
            | t -> ty ~own:true t) (g.fields @ g.dfields);
        (* (its base's arguments are types in its own parameters) *)
        Option.iter (cls ~own:true) g.base;
        List.iter (fun (k : cls) ->
            (* (an object of static type Base[int] may be of a class below it with a type parameter that the base's arguments
               do not have, class Sub[T, U](Base[T]): of an argument nobody named here) *)
            let k' = generic_of k in
            let args = match k'.base with Some b -> b.targs | None -> [] in
            if List.exists (fun (n : Syntax.Ast.type_param) -> not (List.exists (holds_param n.tname) args)) k'.tparams then anything ("the generic class " ^ k.cname ^ " below " ^ g.cname);
            cls ~own:true k) g.subclasses
      end
    (* a function value: any that the program makes, with what it holds *)
    and functions () =
      if not !functions_seen then begin
        functions_seen := true;
        everywhere (fun x -> match x.e with
            (* (threading's own bind a target's arguments, which are looked at where the Thread is made) *)
            | Closure f -> if f.fmod <> "threading" then captured f
            | BoundMethod (o, _) -> ty ~own:false o.ty
            | _ -> ())
      end
    and captured (f : func) =
      List.iter (fun (v : var) -> ty ~own:false v.vty) f.captures;
      Option.iter (cls ~own:false) f.captures_self in
    (* what a Thread is given: the function values named there with what they hold, and the types of the rest *)
    let rec given (x : expr) =
      match x.e with
      | Closure f -> captured f
      | FuncRef _ | GenericRef _ | None_ -> ()
      | BoundMethod (o, _) -> ty ~own:false o.ty
      | Call ((Func f | Generic (f, _)), xs, _) when f.fmod = "threading" -> List.iter given xs
      | _ -> ty ~own:false x.ty in
    let rec names_thread (t : ty) = match t with
      | TClass c -> Thread_vars.is_thread c
      | TType t | TOptional t | TMaybe t -> names_thread t
      | TUnion ts -> List.exists names_thread ts
      | _ -> false in
    let global (v : var) = if v.vglobal <> None && not (Thread_vars.is_own v) then ty ~own:false v.vty in
    let expr (x : expr) = match x.e with
      | Local v -> global v
      | Call (Ctor (c, _), xs, _) when Thread_vars.is_thread c -> cls ~own:false c; List.iter given xs
      | TypeRef t when names_thread t -> anything "the class Thread as a value"
      | Call (Builtin { bk = Dyn _; _ }, _, _) -> anything "dynamic code"
      | Call (Builtin { bk = Reflect _; _ }, _, _) -> anything "reflection"
      | Call (Builtin { bk = ExecutorNew; _ }, _, _) -> anything "an executor"
      (* (a C++ function that may keep what it is given: threading's own takes the Thread) *)
      | Call ((Func f | Generic (f, _)), xs, _) when f.extern <> None && f.fmod <> "threading" && Stdmods.is_std_module f.fmod ->
        List.iter (fun (y : expr) -> match y.ty with TFunc _ | TOptional (TFunc _) | TClass _ | TAny -> given y | _ -> ()) xs
      | _ -> () in
    let stmt (s : stmt) =
      (match s.s with
       | Assign (v, _) | AugLocal (v, _, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> global v
       | Unpack (vs, _) -> List.iter global vs
       | With (_, Some v, _, _, _) | Yield (_, Some v) | YieldFrom (_, Some v) | Await (_, Some v) -> global v
       | BaseInit (m, xs, _) when Thread_vars.is_thread m.mcls -> List.iter given xs
       | SetField (_, c, _, x) when Thread_vars.is_thread c && c.cmod <> "threading" -> given x
       | _ -> ());
      List.iter (iter_expr expr) (stmt_exprs s) in
    List.iter (List.iter (iter_stmt stmt)) bodies;
    (* the classes left: not reached, nor any class below *)
    let rec clear (c : cls) =
      let g = generic_of c in
      not (Hashtbl.mem reached (g.cmod, g.cname)) && List.for_all clear g.subclasses in
    let names = Hashtbl.create 16 in
    List.iter (fun (c : cls) -> let k = (c.cmod, c.cname) in Hashtbl.replace names k (1 + Option.value (Hashtbl.find_opt names k) ~default:0)) classes;
    List.iter (fun (c : cls) ->
        if (not c.value) && (not c.cbuiltin) && c.chost = None && c.ckind = CKPlain && Hashtbl.find names (c.cmod, c.cname) = 1 && clear c then
          Hashtbl.replace unshared (c.cmod, c.cname) ()) classes
  with Anything what -> Hashtbl.reset unshared; nothing := Some what

(* `snakehead check --report=rewrites` *)
let report () =
  if not (Syntax.Threads.marked_stores ()) then []
  else match !nothing with
    | Some what -> [ "threads: an object of any class may be shared: " ^ what ]
    | None ->
      List.sort compare (Hashtbl.fold (fun (m, c) () acc ->
          if Stdmods.is_std_module m then acc else Printf.sprintf "threads: %s.%s: no other thread reaches an object of it" m c :: acc) unshared [])
