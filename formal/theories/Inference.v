(* SPDX-License-Identifier: MIT *)
(** * Type inference for locals and list literals

    The compiler infers the types of unannotated locals; this is a proved counterpart on the core
    HIR, for the first slice: a function's locals after its parameters may be left unannotated,
    and every list literal's element type is left to inference (Python never writes it).

    The input is an "erased" program ([eprogram]): the same HIR, but a function's other locals
    have an optional type ([eextra]) and the element types of its list literals ([ListLit]) are
    ignored. Parameters, return types and class fields stay annotated.

    Inference has three steps:
    - a flow analysis over partial types ([pty]: types with holes) gives each unannotated local
      the join of what is assigned to it, through branches (both joined) and loops (repeated to a
      fixpoint): [x = None] then [x = C()] gives [C | None]; [xs = []] then [xs.append(1)] gives
      [list[int]]; a [for] variable is an [int] or the list's element type;
    - elaboration fills the holes: the locals' types, and each list literal's element type from
      what its context expects (the local it is assigned to, the parameter it is passed to, the
      list it is appended to, ...) or else from its elements;
    - the result is handed to the verified checker ([Checker.check_program]), and inference
      succeeds only if it accepts.

    Soundness ([infer_sound]): when inference succeeds, the program it gives is well typed
    ([Typing.wt_program], so [Soundness] applies to it) and it is the input with its holes
    filled ([refines]): elaboration changes nothing but the holes. The flow analysis needs no
    proof (it is a heuristic whose result is checked), which keeps it free to grow. Completeness
    (inference succeeds on every program that has a typing) is not claimed. *)

From Stdlib Require Import ZArith List Bool PeanoNat PrimFloat Uint63.
From Snakehead.Formal Require Import Syntax Semantics Typing Checker.
Import ListNotations.

#[local] Set Warnings "-register-all".

(** ** Erased programs *)

Record efunc : Type := {
  eparams : list ty;
  eextra : list (option ty);  (** the other locals: [None] for one left to inference *)
  eret : ty;
  ebody : list stmt;  (** its list literals' element types are ignored *)
}.

Record eprogram : Type := {
  eclasses : list cls;
  efuncs : list efunc;
  emeta : list cmeta;
  ert : runtime;
}.

(** The signatures calls are typed by: the erased program's, which inference keeps. *)
Definition esigs (ep : eprogram) : list sig := map (fun ef => (eparams ef, eret ef)) (efuncs ep).

(** A program with its holes erased: every list literal's element type made [TNone]. *)
Fixpoint erase_expr (e : expr) : expr :=
  match e with
  | Int _ | Bool _ | None_ | Local _ | Str _ | Global _ => e
  | Arith op a b => Arith op (erase_expr a) (erase_expr b)
  | Neg a => Neg (erase_expr a)
  | Not a => Not (erase_expr a)
  | Compare op a b => Compare op (erase_expr a) (erase_expr b)
  | And a b => And (erase_expr a) (erase_expr b)
  | Or a b => Or (erase_expr a) (erase_expr b)
  | IfExp c a b => IfExp (erase_expr c) (erase_expr a) (erase_expr b)
  | Call f args => Call f (map erase_expr args)
  | Field o c i => Field (erase_expr o) c i
  | IsNone a is_ => IsNone (erase_expr a) is_
  | NotNone a => NotNone (erase_expr a)
  | Concat a b => Concat (erase_expr a) (erase_expr b)
  | StrCompare op a b => StrCompare op (erase_expr a) (erase_expr b)
  | Len a => Len (erase_expr a)
  | Format parts => Format (map erase_expr parts)
  | ListLit _ es => ListLit TNone (map erase_expr es)
  | Index a b => Index (erase_expr a) (erase_expr b)
  | Append a b => Append (erase_expr a) (erase_expr b)
  | X (XDictNew _ _) args => X (XDictNew TNone TNone) (map erase_expr args)
  | X op args => X op (map erase_expr args)
  end.

Fixpoint erase_stmt (s : stmt) : stmt :=
  match s with
  | Assign x e => Assign x (erase_expr e)
  | SetField o c i e => SetField (erase_expr o) c i (erase_expr e)
  | ExprStmt e => ExprStmt (erase_expr e)
  | If c s1 s2 => If (erase_expr c) (map erase_stmt s1) (map erase_stmt s2)
  | While c body => While (erase_expr c) (map erase_stmt body)
  | ForRange x a b step body => ForRange x (erase_expr a) (erase_expr b) step (map erase_stmt body)
  | SetIndex l i e => SetIndex (erase_expr l) (erase_expr i) (erase_expr e)
  | ListLoop x tmp k body => ListLoop x tmp k (map erase_stmt body)
  | SetGlobal g e => SetGlobal g (erase_expr e)
  | Print args => Print (map erase_expr args)
  | Return e => Return (option_map erase_expr e)
  | Raise x => Raise x
  | Try body hs orelse fin =>
    Try (map erase_stmt body) (map (fun h => match h with (cs, b) => (cs, map erase_stmt b) end) hs)
        (map erase_stmt orelse) (map erase_stmt fin)
  | Break => Break
  | Continue => Continue
  | Pass => Pass
  end.

(** [t] fills the hole or matches the annotation [o]. *)
Definition fills (o : option ty) (t : ty) : Prop :=
  match o with Some t' => t = t' | None => True end.

(** [f] is [ef] with its holes filled. *)
Definition refines_func (f : func) (ef : efunc) : Prop :=
  fparams f = eparams ef /\ fret f = eret ef /\
  Forall2 (fun t o => fills o t) (fextra f) (eextra ef) /\
  map erase_stmt (fbody f) = map erase_stmt (ebody ef).

Definition refines (p : program) (ep : eprogram) : Prop :=
  classes p = eclasses ep /\ meta p = emeta ep /\ rt p = ert ep /\
  Forall2 refines_func (funcs p) (efuncs ep).

(** ** Partial types *)

(** A type with holes ([PAny]): what the flow analysis knows of a local so far. *)
Inductive pty : Type :=
| PAny
| PInt
| PBool
| PNone
| PStr
| PFloat
| PClass (c : nat)
| POpt (c : nat)
| PList (a : pty)
| PTuple (ps : list pty)
| PDict (a b : pty)
| PFixed (t : ty).  (** a type the inference takes whole: a union *)

Fixpoint of_ty (t : ty) : pty :=
  match t with
  | TInt => PInt | TBool => PBool | TNone => PNone | TStr => PStr | TFloat => PFloat
  | TClass c => PClass c | TOptional c => POpt c | TList a => PList (of_ty a)
  | TTuple ts => PTuple (map of_ty ts)
  | TUnion [] => PAny  (** no value's type: a part not known yet ([known_ty]) *)
  | TUnion ts => PFixed (TUnion ts)
  | TAny => PFixed TAny
  | TDict a b => PDict (of_ty a) (of_ty b)
  | TParam i => PFixed (TParam i)
  end.

(** The type, if it has no hole. *)
Fixpoint to_ty (p : pty) : option ty :=
  match p with
  | PAny => None
  | PInt => Some TInt | PBool => Some TBool | PNone => Some TNone | PStr => Some TStr | PFloat => Some TFloat
  | PClass c => Some (TClass c) | POpt c => Some (TOptional c)
  | PList a => option_map TList (to_ty a)
  | PTuple ps =>
    option_map TTuple
      ((fix go (ps : list pty) : option (list ty) :=
          match ps with
          | [] => Some []
          | q :: ps' => match to_ty q, go ps' with Some t, Some ts => Some (t :: ts) | _, _ => None end
          end) ps)
  | PDict a b => match to_ty a, to_ty b with Some k, Some v => Some (TDict k v) | _, _ => None end
  | PFixed t => Some t
  end.

(** The type, a hole made [int] (a list literal nothing constrains). *)
Fixpoint default_ty (p : pty) : ty :=
  match p with
  | PAny | PInt => TInt | PBool => TBool | PNone => TNone | PStr => TStr | PFloat => TFloat
  | PClass c => TClass c | POpt c => TOptional c
  | PList a => TList (default_ty a)
  | PTuple ps => TTuple (map default_ty ps)
  | PDict a b => TDict (default_ty a) (default_ty b)
  | PFixed t => t
  end.

(** The type as far as it is known: a hole stays one ([of_ty] gives it back). *)
Fixpoint known_ty (p : pty) : ty :=
  match p with
  | PAny => TUnion []
  | PInt => TInt | PBool => TBool | PNone => TNone | PStr => TStr | PFloat => TFloat
  | PClass c => TClass c | POpt c => TOptional c
  | PList a => TList (known_ty a)
  | PTuple ps => TTuple (map known_ty ps)
  | PDict a b => TDict (known_ty a) (known_ty b)
  | PFixed t => t
  end.

Fixpoint pty_eqb (a b : pty) : bool :=
  match a, b with
  | PAny, PAny | PInt, PInt | PBool, PBool | PNone, PNone | PStr, PStr | PFloat, PFloat => true
  | PClass c, PClass d | POpt c, POpt d => Nat.eqb c d
  | PList a', PList b' => pty_eqb a' b'
  | PDict a1 a2, PDict b1 b2 => (pty_eqb a1 b1 && pty_eqb a2 b2)%bool
  | PFixed a', PFixed b' => ty_eqb a' b'
  | PTuple xs, PTuple ys =>
    (fix go (xs ys : list pty) : bool :=
       match xs, ys with
       | [], [] => true
       | x :: xs', y :: ys' => pty_eqb x y && go xs' ys'
       | _, _ => false
       end) xs ys
  | _, _ => false
  end.

Definition ptys_eqb (a b : list pty) : bool :=
  (Nat.eqb (length a) (length b) && forallb (fun ab => pty_eqb (fst ab) (snd ab)) (combine a b))%bool.

(** Both, holes filled from the other: list elements are invariant. *)
Fixpoint punify (a b : pty) : option pty :=
  match a, b with
  | PAny, _ => Some b
  | _, PAny => Some a
  | PList a', PList b' => option_map PList (punify a' b')
  | PDict a1 a2, PDict b1 b2 =>
    match punify a1 b1, punify a2 b2 with Some k, Some v => Some (PDict k v) | _, _ => None end
  | PTuple xs, PTuple ys =>
    option_map PTuple
      ((fix go (xs ys : list pty) : option (list pty) :=
          match xs, ys with
          | [], [] => Some []
          | x :: xs', y :: ys' => match punify x y, go xs' ys' with Some z, Some zs => Some (z :: zs) | _, _ => None end
          | _, _ => None
          end) xs ys)
  | _, _ => if pty_eqb a b then Some a else None
  end.

(** A type [None] joins into a union with: not a class (whose join is [POpt]), not [None]. *)
Definition scalar_ty (p : pty) : option ty :=
  match p with PAny | PNone | PClass _ | POpt _ | PFixed TAny | PFixed (TUnion _) => None | _ => to_ty p end.

(** A union that has [p]'s type already. *)
Definition union_has (ts : list ty) (p : pty) : option pty :=
  match to_ty p with
  | Some t => if existsb (ty_eqb t) ts then Some (PFixed (TUnion ts)) else None
  | None => None
  end.

(** The least type of both, as [Checker.join], holes filled; a scalar and [None] their union
    ([int | None], as the compiler writes it). *)
Definition pjoin (a b : pty) : option pty :=
  match a, b with
  | PFixed TAny, _ | _, PFixed TAny => Some (PFixed TAny)
  | PClass c, PNone | PNone, PClass c | PNone, POpt c | POpt c, PNone => Some (POpt c)
  | PClass c, POpt d | POpt d, PClass c => if Nat.eqb c d then Some (POpt d) else None
  | PFixed (TUnion ts), PNone | PNone, PFixed (TUnion ts) =>
    Some (PFixed (TUnion (if existsb (ty_eqb TNone) ts then ts else ts ++ [TNone])))
  | PFixed (TUnion ts), PFixed (TUnion us) => if ty_eqb (TUnion ts) (TUnion us) then Some a else None
  | PFixed (TUnion ts), _ => match b with PAny => Some a | _ => union_has ts b end
  | _, PFixed (TUnion ts) => match a with PAny => Some b | _ => union_has ts a end
  | _, PNone => match scalar_ty a with Some t => Some (PFixed (TUnion [t; TNone])) | None => punify a b end
  | PNone, _ => match scalar_ty b with Some t => Some (PFixed (TUnion [t; TNone])) | None => punify a b end
  | _, _ => punify a b
  end.

(** The classes a type holds, and whether [None] too: a class, an optional class, [None], or a
    union of them. *)
Definition classes_in (p : pty) : option (list nat * bool) :=
  match p with
  | PClass c => Some ([c], false)
  | POpt c => Some ([c], true)
  | PNone => Some ([], true)
  | PFixed (TUnion ts) =>
    fold_right (fun t acc => match t, acc with
                             | TClass c, Some (cs, n) => Some (c :: cs, n)
                             | TNone, Some (cs, n) => Some (cs, true)
                             | _, _ => None
                             end) (Some ([], false)) ts
  | _ => None
  end.

(** What inference is told of the classes: the unions of classes a type may be, smallest
    first, each with the class it is the type of, if any (a base class's: the classes below it;
    a function value's kind's: the kinds of its [Callable] type). Any list is sound, the
    checker judging what it leads to. *)
Definition hierarchy : Type := list (option nat * list nat).

(** The type of an object made of class [c], as the source names it: [c] or a class below it. *)
Definition nominal (hier : hierarchy) (c : nat) : pty :=
  match find (fun h => match fst h with Some d => Nat.eqb c d | None => false end) hier with
  | Some h => PFixed (TUnion (map TClass (snd h)))
  | None => PClass c
  end.

(** [pjoin], and where it finds none, objects of different classes joined as the compiler
    joins them: the smallest union with them all (the type of their nearest common base). *)
Definition pjoin_h (hier : hierarchy) (a b : pty) : option pty :=
  match pjoin a b with
  | Some p => Some p
  | None =>
    match classes_in a, classes_in b with
    | Some (xs, m), Some (ys, n) =>
      let cs := xs ++ ys in
      match cs, find (fun h => forallb (fun c => existsb (Nat.eqb c) (snd h)) cs) hier with
      | _ :: _, Some h => Some (PFixed (TUnion (map TClass (snd h) ++ (if (m || n)%bool then [TNone] else []))))
      | _, _ => None
      end
    | _, _ => None
    end
  end.

Definition set_nth {A} (l : list A) (x : nat) (v : A) : list A :=
  firstn x l ++ (match skipn x l with [] => [] | _ :: r => v :: r end).

(** ** Places: a container in a local or in a field, and what a store into it says of its type *)

Inductive step : Type := SElem | SVal | SItem (i : nat).
Inductive base : Type := BLocal (x : nat) | BField (c i : nat).

(** The place an expression reads: [xs], [xs[i]], [self.d[k]], ... *)
Fixpoint place (e : expr) : option (base * list step) :=
  match e with
  | Local x => Some (BLocal x, [])
  | Field _ c i => Some (BField c i, [])
  | Index a _ => match place a with Some (b, p) => Some (b, p ++ [SElem]) | None => None end
  | X XDictGet (d :: _) => match place d with Some (b, p) => Some (b, p ++ [SVal]) | None => None end
  | X (XTupleGet i) [a] => match place a with Some (b, p) => Some (b, p ++ [SItem i]) | None => None end
  | NotNone a => place a
  | _ => None
  end.

(** [p] with what is at [path] in it a [t]. *)
Fixpoint refine (path : list step) (t p : pty) : option pty :=
  match path with
  | [] => punify p t
  | SElem :: r =>
    match p with
    | PList a => option_map PList (refine r t a)
    | PAny => option_map PList (refine r t PAny)
    | _ => None
    end
  | SVal :: r =>
    match p with
    | PDict k v => option_map (PDict k) (refine r t v)
    | PAny => option_map (PDict PAny) (refine r t PAny)
    | _ => None
    end
  | SItem i :: r =>
    match p with
    | PTuple ps =>
      match nth_error ps i with
      | Some q => match refine r t q with Some q' => Some (PTuple (set_nth ps i q')) | None => None end
      | None => None
      end
    | _ => None
    end
  end.

(** ** The flow analysis

    Untrusted: what it computes is checked. An expression it cannot type yet (a hole, or an
    error the checker will report) adds no constraint. *)

Section Flow.

Variable cl : list cls.
Variable rets : list pty.  (** what each function gives back, as far as known *)
Variable parts : list (list pty).  (** what each function takes, as far as known *)
Variable free : list bool.  (** the locals left to inference *)
Variable grows : list bool.
    (** the locals whose containers' holes the body may fill: those left to inference, and the
        parameters left to it (which only calls type, but [def note(log, m): log.append(m)] says
        what [log] holds) *)
Variable hier : hierarchy.  (** the class unions objects of different classes join to *)

Definition is_free (x : nat) : bool := nth x free false.

(** What [x] is known to hold, joined with [t]; an annotated local, or a join that fails, is left
    as it is (the checker judges it). *)
Definition constrain (G : list pty) (x : nat) (t : pty) : list pty :=
  if is_free x then
    match nth_error G x with
    | Some p => match pjoin_h hier p t with Some p' => set_nth G x p' | None => G end
    | None => G
    end
  else G.

(** The object at [path] in [x] is a [t]: fills the holes there ([xs.append(1)]: [xs] is a
    [list[int]]; [groups[k].append(w)]: [groups] is a dict of lists of [w]'s type). *)
Definition constrain_at (G : list pty) (x : nat) (path : list step) (t : pty) : list pty :=
  if nth x grows false then
    match nth_error G x with
    | Some p => match refine path t p with Some p' => set_nth G x p' | None => G end
    | None => G
    end
  else G.

Fixpoint iexpr (G : list pty) (n : list fact) (e : expr) : option pty :=
  let fix elems (es : list expr) : option pty :=
      match es with
      | [] => Some PAny
      | e' :: es' =>
        match iexpr G n e', elems es' with
        | Some a, Some b => pjoin_h hier a b
        | _, _ => None
        end
      end in
  match e with
  | Int _ | Arith _ _ _ | Neg _ | Len _ => Some PInt
  | Bool _ | Not _ | Compare _ _ _ | And _ _ | Or _ _ | IsNone _ _ | StrCompare _ _ _ => Some PBool
  | None_ | Append _ _ => Some PNone
  | Str _ | Concat _ _ | Format _ => Some PStr
  | Local x =>
    match nth_error G x with
    | Some (POpt c) => if fmem (FIsNot x VKNone) n then Some (PClass c) else Some (POpt c)
    | Some (PFixed (TUnion ts)) =>
      match filter (compat (live (tkinds (TUnion ts)) x n) x) ts with [t] => Some (of_ty t) | [] => Some (PFixed (TUnion ts)) | l => Some (PFixed (TUnion l)) end
    | p => p
    end
  | IfExp c a b =>
    match iexpr G (narrow true c ++ n) a, iexpr G (narrow false c ++ n) b with
    | Some ta, Some tb => pjoin_h hier ta tb
    (** a call of what is still being inferred: what the other arm gives, but None says too little of [d.get(k)] *)
    | Some t, None | None, Some t => match t with PNone => None | _ => Some t end
    | None, None => None
    end
  | Call (Func f) _ => match nth_error rets f with Some PAny | None => None | r => r end
  | Call (Ctor c _) _ => Some (nominal hier c)
  | Call (Virt _ r) _ => Some (of_ty r)
  | Field _ c i => option_map of_ty (field_ty cl c i)
  | NotNone a =>
    match iexpr G n a with
    | Some (POpt c | PClass c) => Some (PClass c)
    | _ => None
    end
  | ListLit _ es => option_map PList (elems es)
  | Index a _ => match iexpr G n a with Some (PList t) => Some t | _ => None end
  | X (XOpaque t _ _ _) _ => Some (of_ty t)  (** a part the slice leaves out: its type *)
  | X (XFloat _) [] => Some PFloat
  | X XTuple args =>
    option_map PTuple
      ((fix items (es : list expr) : option (list pty) :=
          match es with
          | [] => Some []
          | e' :: es' => match iexpr G n e', items es' with Some a, Some b => Some (a :: b) | _, _ => None end
          end) args)
  | X (XTupleGet i) [a] => match iexpr G n a with Some (PTuple ps) => nth_error ps i | _ => None end
  | X (XIsKind _) [a] => match iexpr G n a with Some _ => Some PBool | None => None end
  | X (XDictNew _ _) args =>
    (fix items (es : list expr) : option pty :=
       match es with
       | k :: v :: r =>
         match iexpr G n k, iexpr G n v, items r with
         | Some a, Some b, Some (PDict c d) =>
           match pjoin_h hier a c, pjoin_h hier b d with Some k', Some v' => Some (PDict k' v') | _, _ => None end
         | _, _, _ => None
         end
       | _ => Some (PDict PAny PAny)
       end) args
  | X XDictGet [d; _] => match iexpr G n d with Some (PDict _ v) => Some v | _ => None end
  | X XDictKeys [d] => match iexpr G n d with Some (PDict k _) => Some (PList k) | _ => None end
  | X XDictSet _ => Some PNone
  | X XDictHas _ => Some PBool
  | X XDictLen _ => Some PInt
  | X (XAnyGet k) [a] =>
    match iexpr G n a with Some (PFixed TAny) => option_map of_ty (kind_ty k) | _ => None end
  | Global _ | X _ _ => None
  end.

(** A value given where [q] is expected: a container in a local (or in one) that has holes takes
    [q]'s types there (a list filled by the function it is passed to). *)
Definition expect (G : list pty) (e : expr) (q : pty) : list pty :=
  match place e, q with
  | Some (BLocal x, p), (PList _ | PDict _ _) => constrain_at G x p q
  | _, _ => G
  end.

Fixpoint expects (G : list pty) (es : list expr) (qs : list pty) : list pty :=
  match es, qs with
  | e :: es', q :: qs' => expects (expect G e q) es' qs'
  | _, _ => G
  end.

(** What the calls in an expression say of the locals they are given. *)
Fixpoint back (G : list pty) (e : expr) : list pty :=
  let fix all (G : list pty) (es : list expr) : list pty :=
      match es with [] => G | e' :: es' => all (back G e') es' end in
  match e with
  | Int _ | Bool _ | None_ | Local _ | Str _ | Global _ => G
  | Arith _ a b | Compare _ a b | And a b | Or a b | Concat a b | StrCompare _ a b | Index a b | Append a b => back (back G a) b
  | Neg a | Not a | IsNone a _ | NotNone a | Len a | Field a _ _ => back G a
  | IfExp c a b => back (back (back G c) a) b
  | Call (Func f) args => expects (all G args) args (nth f parts [])
  | Call (Virt tbl _) args => expects (all G args) args (match tbl with (_, f) :: _ => nth f parts [] | [] => [] end)
  | Call (Ctor c _) args => expects (all G args) args (match nth_error cl c with Some k => map of_ty (cfields k) | None => [] end)
  | X (XOpaque _ ts _ _) args => expects (all G args) args (map of_ty ts)
  | Format args | ListLit _ args | X _ args => all G args
  end.

Definition stmt_back (ret : pty) (G : list pty) (s : stmt) : list pty :=
  match s with
  | Assign _ e | ExprStmt e | SetGlobal _ e | If e _ _ | While e _ => back G e
  | SetField _ c i e => match field_ty cl c i with Some t => expect (back G e) e (of_ty t) | None => back G e end
  | SetIndex l i e => back (back (back G l) i) e
  | ForRange _ a b _ _ => back (back G a) b
  | Return (Some e) => expect (back G e) e ret
  | Print es => fold_left back es G
  | _ => G
  end.

Definition passign_narrow (G : list pty) (x : nat) (t : pty) (n : list fact) : list fact :=
  match nth_error G x with
  | Some (PInt | PBool | PNone | PStr | PFloat | PClass _ | PList _ | PTuple _ | PDict _ _) => []
  | _ =>
  match t with
  | PClass _ => [FIsNot x VKNone]
  | PInt => [FIs x VKInt] | PBool => [FIs x VKBool] | PNone => [FIs x VKNone]
  | PStr => [FIs x VKStr] | PFloat => [FIs x VKFloat]
  | PList _ | PDict _ _ => [FIs x VKRef] | PTuple _ => [FIs x VKTuple]
  | _ => []
  end end ++ forget x n.

Definition pelem (G : list pty) (x : nat) : pty :=
  match nth_error G x with Some (PList a) => a | _ => PAny end.

(** One pass over a statement: the locals' knowledge grown, and the narrowing and abruptness
    after it (as the checker's, for [y = x] after [x is not None]). *)
Fixpoint istmt (ret : pty) (G0 : list pty) (n : list fact) (s : stmt) : list pty * (list fact * bool) :=
  let fix go (G : list pty) (n : list fact) (l : list stmt) : list pty * (list fact * bool) :=
      match l with
      | [] => (G, (n, false))
      | x :: l' =>
        let '(G1, (n1, a1)) := istmt ret G n x in
        let '(G2, (n2, a2)) := go G1 n1 l' in
        (G2, (n2, a1 || a2))
      end in
  let fix goh (G : list pty) (n0 : list fact) (l : list (list exc * list stmt))
      : list pty * list (list fact * bool) :=
      match l with
      | [] => (G, [])
      | (_, b) :: l' =>
        let '(G1, r) := go G n0 b in
        let '(G2, rs) := goh G1 n0 l' in
        (G2, r :: rs)
      end in
  let G := stmt_back ret G0 s in
  match s with
  | Assign x e =>
    match iexpr G n e with
    | Some t => (constrain G x t, (passign_narrow G x t n, false))
    | None => (G, (forget x n, false))
    end
  | ExprStmt (Append l e) | SetIndex l _ e =>
    match place l, iexpr G n e with
    | Some (BLocal x, p), Some t => (constrain_at G x p (PList t), (n, false))
    | _, _ => (G, (n, false))
    end
  | ExprStmt (X XDictSet [d; k; e]) =>
    match place d, iexpr G n k, iexpr G n e with
    | Some (BLocal x, p), Some tk, Some t => (constrain_at G x p (PDict tk t), (n, false))
    | _, _, _ => (G, (n, false))
    end
  | If c s1 s2 =>
    let '(G1, (n1, a1)) := go G (narrow true c ++ n) s1 in
    let '(G2, (n2, a2)) := go G1 (narrow false c ++ n) s2 in
    (G2, (join_narrow n1 a1 n2 a2, a1 && a2))
  | While c body =>
    let inv := loop_inv n body in
    let '(G1, _) := go G (narrow true c ++ inv) body in
    (G1, (while_out c body inv, false))
  | ForRange x _ _ _ body =>
    let inv := range_inv n x body in
    let '(G1, _) := go (constrain G x PInt) inv body in
    (G1, (inv, false))
  | ListLoop x tmp k body =>
    let inv := list_inv n x k body in
    let '(G1, _) := go (constrain (constrain G k PInt) x (pelem G tmp)) inv body in
    (G1, (inv, false))
  | Return _ | Raise _ | Break | Continue => (G, (n, true))
  | Try body hs orelse fin =>
    let '(G1, (nb, ab)) := go G n body in
    let '(G2, rs) := goh G1 (loop_inv n body) hs in
    let '(G3, (no, ao)) := go G2 nb orelse in
    let nj := join_all ((no, ao) :: rs) in
    let '(G4, (nf, af)) := go G3 nj fin in
    (G4, (nf, af || ((ab || ao) && forallb snd rs)))
  | _ => (G, (n, false))
  end.

Fixpoint istmts (ret : pty) (G : list pty) (n : list fact) (l : list stmt) : list pty * (list fact * bool) :=
  match l with
  | [] => (G, (n, false))
  | x :: l' =>
    let '(G1, (n1, a1)) := istmt ret G n x in
    let '(G2, (n2, a2)) := istmts ret G1 n1 l' in
    (G2, (n2, a1 || a2))
  end.

(** Passes until nothing changes: the knowledge only grows, and each local's type can grow only
    a few times, so a little fuel suffices (running out fails). *)
Fixpoint iterate (ret : pty) (fuel : nat) (body : list stmt) (G : list pty) : option (list pty) :=
  match fuel with
  | 0 => None
  | S k =>
    let G' := fst (istmts ret G [] body) in
    if ptys_eqb G G' then Some G else iterate ret k body G'
  end.

End Flow.

(** ** Elaboration

    The holes filled from the locals' types: a list literal's element type is what its context
    expects, or else what its elements give. Total; the checker judges the result. *)

(** The arguments, each with what its position expects. *)
Fixpoint elabs (f : option ty -> expr -> expr) (ts : list (option ty)) (es : list expr) : list expr :=
  match es with
  | [] => []
  | e :: es' => f (hd None ts) e :: elabs f (tl ts) es'
  end.

Section Elab.

Variable cl : list cls.
Variable hier : hierarchy.
Variable sg : list sig.
Variable locals : list ty.

Definition elem_of (t : option ty) : option ty :=
  match t with
  | Some (TList a) => Some a
  | Some (TUnion ts) =>
    match find (fun t => match t with TList _ => true | _ => false end) ts with Some (TList a) => Some a | _ => None end
  | _ => None
  end.

(** The same for a dict's keys and values. *)
Definition items_of (t : option ty) : option (ty * ty) :=
  match t with
  | Some (TDict k v) => Some (k, v)
  | Some (TUnion ts) =>
    match find (fun t => match t with TDict _ _ => true | _ => false end) ts with Some (TDict k v) => Some (k, v) | _ => None end
  | _ => None
  end.

Definition dict_default (es : list expr) : ty * ty :=
  match iexpr cl (map (fun s => of_ty (snd s)) sg) hier (map of_ty locals) [] (X (XDictNew TNone TNone) es) with
  | Some (PDict a b) => (default_ty a, default_ty b)
  | _ => (TInt, TInt)
  end.

(** A list literal's element type with nothing expected: what its elements give. *)
Definition lit_default (es : list expr) : ty :=
  match iexpr cl (map (fun s => of_ty (snd s)) sg) hier (map of_ty locals) [] (ListLit TNone es) with
  | Some (PList a) => default_ty a
  | _ => TInt
  end.

Fixpoint elab (ex : option ty) (e : expr) : expr :=
  match e with
  | X (XOpaque t ts rs bs) args => X (XOpaque t ts rs bs) (elabs elab (map Some ts) args)
  | X XTuple args =>
    X XTuple (elabs elab (match ex with Some (TTuple ts) => map Some ts | _ => [] end) args)
  | X (XTupleGet i) args => X (XTupleGet i) (elabs elab [] args)
  | X (XDictNew _ _) args =>
    let '(kt, vt) := match ex with Some TAny => (TStr, TAny) | _ => match items_of ex with Some kv => kv | None => dict_default args end end in
    X (XDictNew kt vt) (elabs elab (map Some (alt kt vt (length args))) args)
  | X XDictSet args =>
    let ts := match args with
              | d :: _ => match check_expr cl sg locals [] (elab None d) with Some (TDict k v) => [None; Some k; Some v] | _ => [] end
              | [] => []
              end in
    X XDictSet (elabs elab ts args)
  | Int _ | Bool _ | None_ | Local _ | Str _ | Global _ => e
  | X op args => X op (elabs elab [] args)
  | Arith op a b => Arith op (elab None a) (elab None b)
  | Neg a => Neg (elab None a)
  | Not a => Not (elab None a)
  | Compare op a b => Compare op (elab None a) (elab None b)
  | And a b => And (elab None a) (elab None b)
  | Or a b => Or (elab None a) (elab None b)
  | IfExp c a b => IfExp (elab None c) (elab ex a) (elab ex b)
  | Call (Func f) args =>
    let ps := match nth_error sg f with Some (ps, _) => map Some ps | None => [] end in
    Call (Func f) (elabs elab ps args)
  | Call (Ctor c s) args =>
    let fs := match nth_error cl c with Some k => map Some (cfields k) | None => [] end in
    Call (Ctor c s) (elabs elab fs args)
  | Call (Virt tbl r) args =>
    (* the receiver as itself, the rest as the first entry's function takes them *)
    let ps := match tbl with
              | (_, f) :: _ => match nth_error sg f with Some (_ :: ps, _) => None :: map Some ps | _ => [] end
              | [] => []
              end in
    Call (Virt tbl r) (elabs elab ps args)
  | Field o c i => Field (elab None o) c i
  | IsNone a is_ => IsNone (elab None a) is_
  | NotNone a => NotNone (elab None a)
  | Concat a b => Concat (elab None a) (elab None b)
  | StrCompare op a b => StrCompare op (elab None a) (elab None b)
  | Len a => Len (elab None a)
  | Format parts => Format (elabs elab [] parts)
  | ListLit _ es =>
    (* where an Any is expected, a list[Any] (the list an Any can hold, as the compiler's) *)
    let t := match ex with Some TAny => TAny | _ => match elem_of ex with Some t => t | None => lit_default es end end in
    ListLit t (elabs elab (repeat (Some t) (length es)) es)
  | Index a b => Index (elab None a) (elab None b)
  | Append a b =>
    let a' := elab None a in
    Append a' (elab (elem_of (check_expr cl sg locals [] a')) b)
  end.

Variable ret : ty.

Fixpoint elab_stmt (s : stmt) : stmt :=
  match s with
  | Assign x e => Assign x (elab (nth_error locals x) e)
  | SetField o c i e => SetField (elab None o) c i (elab (field_ty cl c i) e)
  | ExprStmt e => ExprStmt (elab None e)
  | If c s1 s2 => If (elab None c) (map elab_stmt s1) (map elab_stmt s2)
  | While c body => While (elab None c) (map elab_stmt body)
  | ForRange x a b step body => ForRange x (elab None a) (elab None b) step (map elab_stmt body)
  | SetIndex l i e =>
    let l' := elab None l in
    SetIndex l' (elab None i) (elab (elem_of (check_expr cl sg locals [] l')) e)
  | ListLoop x tmp k body => ListLoop x tmp k (map elab_stmt body)
  | SetGlobal g e => SetGlobal g (elab None e)
  | Print args => Print (elabs elab [] args)
  | Return e => Return (option_map (elab (Some ret)) e)
  | Raise x => Raise x
  | Try body hs orelse fin =>
    Try (map elab_stmt body) (map (fun h => match h with (cs, b) => (cs, map elab_stmt b) end) hs)
        (map elab_stmt orelse) (map elab_stmt fin)
  | Break => Break
  | Continue => Continue
  | Pass => Pass
  end.

End Elab.

(** ** Inference *)

(** The other locals' types: an annotation kept, a hole from the analysis (one it left a hole,
    such as an empty list nothing appends to, fails: Python would need an annotation). *)
Fixpoint complete (ex : list (option ty)) (G : list pty) : option (list ty) :=
  match ex with
  | [] => Some []
  | o :: ex' =>
    let t := match o with
             | Some t => Some t
             | None => match G with g :: _ => to_ty g | [] => None end
             end in
    match t, complete ex' (tl G) with
    | Some t, Some ts => Some (t :: ts)
    | _, _ => None
    end
  end.

Definition infer_func (hier : hierarchy) (cl : list cls) (sg : list sig) (ef : efunc) : option func :=
  let free := map (fun _ => false) (eparams ef) ++ map (fun o => match o with None => true | Some _ => false end) (eextra ef) in
  let G0 := map of_ty (eparams ef) ++ map (fun o => match o with Some t => of_ty t | None => PAny end) (eextra ef) in
  let fuel := 3 * length (eextra ef) + 2 in
  match iterate cl (map (fun s => of_ty (snd s)) sg) (map (fun s => map of_ty (fst s)) sg) free free hier (of_ty (eret ef)) fuel (ebody ef) G0 with
  | Some G =>
    match complete (eextra ef) (skipn (length (eparams ef)) G) with
    | Some extra =>
      let locals := eparams ef ++ extra in
      Some {| fparams := eparams ef; fextra := extra; fret := eret ef;
              fbody := map (elab_stmt cl hier sg locals (eret ef)) (ebody ef) |}
    | None => None
    end
  | None => None
  end.

Fixpoint infer_funcs (cl : list cls) (sg : list sig) (efs : list efunc) : option (list func) :=
  match efs with
  | [] => Some []
  | ef :: efs' =>
    match infer_func [] cl sg ef, infer_funcs cl sg efs' with
    | Some f, Some fs => Some (f :: fs)
    | _, _ => None
    end
  end.

(** Inference: the holes filled, then the verified checker's verdict. *)
Definition infer (ep : eprogram) : option program :=
  match infer_funcs (eclasses ep) (esigs ep) (efuncs ep) with
  | Some fs =>
    let p := {| classes := eclasses ep; funcs := fs; meta := emeta ep; rt := ert ep |} in
    if check_program p then Some p else None
  | None => None
  end.

(** ** Soundness *)

Lemma elabs_erase (f : option ty -> expr -> expr) es :
  Forall (fun e => forall o, erase_expr (f o e) = erase_expr e) es ->
  forall ts, map erase_expr (elabs f ts es) = map erase_expr es.
Proof.
  induction 1 as [| e es He _ IH]; intro ts; simpl; [reflexivity |].
  rewrite He, IH. reflexivity.
Qed.

(** Elaboration changes nothing but the holes. *)
Theorem elab_erase cl hier sg locals e : forall ex, erase_expr (elab cl hier sg locals ex e) = erase_expr e.
Proof.
  induction e using expr_ind'; intro ex; simpl;
    try reflexivity; try (f_equal; auto; fail).
  all: first
    [ solve [ destruct f; simpl; f_equal; apply elabs_erase; exact H ]
    | solve [ f_equal; apply elabs_erase; exact H ]
    | solve [ destruct op; simpl; try reflexivity;
              repeat match goal with |- context [match ?x with pair _ _ => _ end] => destruct x end;
              simpl; f_equal; apply elabs_erase; exact H ] ].
Qed.

Lemma map_erase_stmt (f : stmt -> stmt) l :
  Forall (fun s => erase_stmt (f s) = erase_stmt s) l ->
  map erase_stmt (map f l) = map erase_stmt l.
Proof. induction 1; simpl; f_equal; auto. Qed.

Theorem elab_stmt_erase cl hier sg locals ret s :
  erase_stmt (elab_stmt cl hier sg locals ret s) = erase_stmt s.
Proof.
  induction s using stmt_ind'; simpl; rewrite ?elab_erase; try reflexivity;
    f_equal; try (apply map_erase_stmt; assumption).
  - apply elabs_erase. apply Forall_forall. intros. apply elab_erase.
  - destruct e; simpl; rewrite ?elab_erase; reflexivity.
  - match goal with H : Forall (fun hd => Forall _ (snd hd)) hs |- _ =>
      induction H as [| [cs b] hs Hb _ IH] end; simpl; [reflexivity |].
    f_equal; [f_equal; apply map_erase_stmt; exact Hb | exact IH].
Qed.


Lemma complete_fills ex G ts :
  complete ex G = Some ts -> Forall2 (fun t o => fills o t) ts ex.
Proof.
  revert G ts. induction ex as [| o ex IH]; intros G ts H; simpl in H.
  - inversion H. constructor.
  - destruct (complete ex (tl G)) as [ts' |] eqn:Hr;
      [| destruct o; [discriminate | destruct G; try discriminate; destruct (to_ty p); discriminate]].
    destruct o as [t |].
    + inversion H. subst. constructor; [reflexivity | eauto].
    + destruct G as [| g G]; [discriminate |].
      destruct (to_ty g); inversion H. subst. constructor; [exact I | eauto].
Qed.

Lemma infer_func_refines hier cl sg ef f : infer_func hier cl sg ef = Some f -> refines_func f ef.
Proof.
  unfold infer_func.
  destruct (iterate _ _ _ _ _ _ _ _ _ _) as [G |]; [| discriminate].
  destruct (complete (eextra ef) _) as [extra |] eqn:Hc; [| discriminate].
  intro H. inversion H. subst. clear H.
  unfold refines_func. simpl. repeat split.
  - eapply complete_fills. exact Hc.
  - apply map_erase_stmt. apply Forall_forall. intros. apply elab_stmt_erase.
Qed.

Lemma infer_funcs_refines cl sg efs fs :
  infer_funcs cl sg efs = Some fs -> Forall2 refines_func fs efs.
Proof.
  revert fs. induction efs as [| ef efs IH]; intros fs H; simpl in H.
  - inversion H. constructor.
  - destruct (infer_func [] cl sg ef) as [f |] eqn:Hf; [| discriminate].
    destruct (infer_funcs cl sg efs) as [fs' |]; [| discriminate].
    inversion H. subst. constructor; [apply (infer_func_refines [] cl sg); exact Hf | auto].
Qed.

(** The headline result: a program inference gives is well typed, and it is the input with its
    holes filled. *)
Theorem infer_sound ep p : infer ep = Some p -> wt_program p /\ refines p ep.
Proof.
  unfold infer.
  destruct (infer_funcs _ _ _) as [fs |] eqn:Hfs; [| discriminate].
  destruct (check_program _) eqn:Hc; [| discriminate].
  intro H. inversion H. subst. clear H. split.
  - apply check_program_sound. exact Hc.
  - unfold refines. simpl. repeat split. eapply infer_funcs_refines. exact Hfs.
Qed.

(** Calls are typed by the signatures the input declares. *)
Corollary infer_sigs ep p : infer ep = Some p -> sigs p = esigs ep.
Proof.
  intro H. apply infer_sound in H as [_ (_ & _ & _ & Hf)].
  unfold sigs, esigs. induction Hf as [| f ef fs efs (Hp & Hr & _) _ IH]; simpl; [reflexivity |].
  rewrite IH. unfold fsig. rewrite Hp, Hr. reflexivity.
Qed.

(** One function, as the compiler's HIR gives them (the bridge, compiler/ocaml/src/formal): its holes
    filled, then the verified checker's verdict on it alone, the other functions typed by their
    signatures. *)
Definition infer_check_func (hier : hierarchy) (cl : list cls) (sg : list sig) (ef : efunc) : option func :=
  match infer_func hier cl sg ef with
  | Some f => if check_func cl sg f then Some f else None
  | None => None
  end.

Theorem infer_check_func_sound hier cl sg ef f :
  infer_check_func hier cl sg ef = Some f -> wt_func cl sg f /\ refines_func f ef.
Proof.
  unfold infer_check_func.
  destruct (infer_func hier cl sg ef) as [g |] eqn:Hg; [| discriminate].
  destruct (check_func cl sg g) eqn:Hc; [| discriminate].
  intro H. inversion H. subst. split.
  - apply check_func_sound. exact Hc.
  - eapply infer_func_refines. exact Hg.
Qed.

(** ** Signatures from the calls

    A program whose functions may leave parameters and return types unannotated, as Python
    lets them: each parameter takes the join of what its calls pass, each return type the join
    of what its [return]s give ([None] where the body may end without one); a parameter no call
    in the program constrains is a type parameter, used only as itself (the bare [T] the
    compiler's generalisation writes). Untrusted, as the locals' inference: the signatures it
    finds are only a guess each function is then checked against, by the verified checker. *)

Record pfunc : Type := {
  pparams : list (option ty);  (** [None] for a parameter left to inference *)
  pextra : list (option ty);
  pret : option ty;
  pbody : list stmt;
}.

Inductive event : Type :=
| ECall (f : nat) (args : list (option pty))  (** a call, with what it passes *)
| ERet (t : option pty)  (** a [return] (or the end of the body), with what it gives *)
| EField (c i : nat) (t : option pty).  (** a store into field [i] of a [c] object (made or set) *)

(** A store of a [t] at a place in a field, as a store into the field. *)
Definition field_store (l : expr) (t : option pty) : list event :=
  match place l, t with
  | Some (BField c i, p), Some t => [EField c i (refine p t PAny)]
  | _, _ => []
  end.

Section Calls.

Variable cl : list cls.
Variable rets : list pty.
Variable hier : hierarchy.
Variable G : list pty.  (** the locals, as the flow analysis left them *)

Fixpoint ecalls (n : list fact) (e : expr) : list event :=
  let fix all (es : list expr) : list event :=
      match es with [] => [] | e' :: es' => ecalls n e' ++ all es' end in
  match e with
  | Int _ | Bool _ | None_ | Local _ | Str _ | Global _ => []
  (* an append to a list in a field: a store of a list of the value's type, joined into the
     field's *)
  | Append a b => field_store a (option_map PList (iexpr cl rets hier G n b)) ++ ecalls n a ++ ecalls n b
  | X XDictSet (d :: k :: v :: _ as args) =>
    field_store d (match iexpr cl rets hier G n k, iexpr cl rets hier G n v with Some a, Some b => Some (PDict a b) | _, _ => None end)
    ++ all args
  | Arith _ a b | Compare _ a b | And a b | Or a b | Concat a b | StrCompare _ a b
  | Index a b => ecalls n a ++ ecalls n b
  | Neg a | Not a | IsNone a _ | NotNone a | Len a | Field a _ _ => ecalls n a
  | IfExp c a b => ecalls n c ++ ecalls (narrow true c ++ n) a ++ ecalls (narrow false c ++ n) b
  | Call (Func f) args => ECall f (map (iexpr cl rets hier G n) args) :: all args
  | Call (Virt tbl _) args => map (fun p => ECall (snd p) (map (iexpr cl rets hier G n) args)) tbl ++ all args
  | Call (Ctor c _) args =>
    (fix fields (i : nat) (es : list expr) : list event :=
       match es with [] => [] | e' :: es' => EField c i (iexpr cl rets hier G n e') :: fields (S i) es' end) 0 args
    ++ all args
  | Format args | ListLit _ args | X _ args => all args
  end.

Fixpoint cstmt (n : list fact) (s : stmt) : list event * (list fact * bool) :=
  let fix go (n : list fact) (l : list stmt) : list event * (list fact * bool) :=
      match l with
      | [] => ([], (n, false))
      | x :: l' =>
        let '(e1, (n1, a1)) := cstmt n x in
        let '(e2, (n2, a2)) := go n1 l' in
        (e1 ++ e2, (n2, a1 || a2))
      end in
  let fix goh (n0 : list fact) (l : list (list exc * list stmt)) : list event * list (list fact * bool) :=
      match l with
      | [] => ([], [])
      | (_, b) :: l' =>
        let '(e1, r) := go n0 b in
        let '(e2, rs) := goh n0 l' in
        (e1 ++ e2, r :: rs)
      end in
  match s with
  | Assign x e =>
    (ecalls n e, (match iexpr cl rets hier G n e with Some t => passign_narrow G x t n | None => forget x n end, false))
  | SetField o c i e => (EField c i (iexpr cl rets hier G n e) :: ecalls n o ++ ecalls n e, (n, false))
  | ExprStmt e | SetGlobal _ e => (ecalls n e, (n, false))
  | SetIndex l i e =>
    (field_store l (option_map PList (iexpr cl rets hier G n e)) ++ ecalls n e ++ ecalls n l ++ ecalls n i, (n, false))
  | Print args => (flat_map (ecalls n) args, (n, false))
  | If c s1 s2 =>
    let '(e1, (n1, a1)) := go (narrow true c ++ n) s1 in
    let '(e2, (n2, a2)) := go (narrow false c ++ n) s2 in
    (ecalls n c ++ e1 ++ e2, (join_narrow n1 a1 n2 a2, a1 && a2))
  | While c body =>
    let inv := loop_inv n body in
    (ecalls inv c ++ fst (go (narrow true c ++ inv) body), (while_out c body inv, false))
  | ForRange x a b _ body =>
    let inv := range_inv n x body in
    (ecalls n a ++ ecalls n b ++ fst (go inv body), (inv, false))
  | ListLoop x _ k body =>
    let inv := list_inv n x k body in
    (fst (go inv body), (inv, false))
  | Return (Some e) => (ecalls n e ++ [ERet (iexpr cl rets hier G n e)], (n, true))
  | Return None => ([ERet (Some PNone)], (n, true))
  | Raise _ | Break | Continue => ([], (n, true))
  | Try body hs orelse fin =>
    let '(e1, (nb, ab)) := go n body in
    let '(e2, rs) := goh (loop_inv n body) hs in
    let '(e3, (no, ao)) := go nb orelse in
    let nj := join_all ((no, ao) :: rs) in
    let '(e4, (nf, af)) := go nj fin in
    (e1 ++ e2 ++ e3 ++ e4, (nf, af || ((ab || ao) && forallb snd rs)))
  | Pass => ([], (n, false))
  end.

Fixpoint cstmts (n : list fact) (l : list stmt) : list event * (list fact * bool) :=
  match l with
  | [] => ([], (n, false))
  | x :: l' =>
    let '(e1, (n1, a1)) := cstmt n x in
    let '(e2, (n2, a2)) := cstmts n1 l' in
    (e1 ++ e2, (n2, a1 || a2))
  end.

Definition is_ret (ev : event) : bool := match ev with ERet _ => true | ECall _ _ | EField _ _ _ => false end.

(** The body's events: an end it may reach without a [return] gives [None], unless a [return]
    gives something (mypy's "missing return statement", which the checker judges). *)
Definition cbody (body : list stmt) : list event :=
  let '(es, (_, a)) := cstmts [] body in
  if a || existsb is_ret es then es else es ++ [ERet (Some PNone)].

End Calls.

Section Sigs.

Variable hier : hierarchy.  (** the class unions objects of different classes join to *)

Definition opt_pty (o : option ty) : pty := match o with Some t => of_ty t | None => PAny end.
Definition is_hole (o : option ty) : bool := match o with None => true | Some _ => false end.

(** [p] joined with what [o] gives, where the slot is left to inference; a join that fails
    leaves it (the checker judges the call). *)
Definition pconstrain (free : bool) (p : pty) (o : option pty) : pty :=
  if free then match o with Some t => match pjoin_h hier p t with Some p' => p' | None => p end | None => p end
  else p.

Fixpoint add_args (os : list (option ty)) (ps : list pty) (args : list (option pty)) : list pty :=
  match os, ps with
  | o :: os', p :: ps' => pconstrain (is_hole o) p (hd None args) :: add_args os' ps' (tl args)
  | _, _ => ps
  end.

Fixpoint map2 {A B C} (f : A -> B -> C) (l1 : list A) (l2 : list B) : list C :=
  match l1, l2 with
  | a :: l1', b :: l2' => f a b :: map2 f l1' l2'
  | _, _ => []
  end.

(** What the program knows of each function's parameters and return type. *)
Definition sig_state : Type := list (list pty * pty).

(** One function's events, its locals inferred under what is known, and its parameters with the
    holes its body fills. *)
Definition fn_events (cl : list cls) (st : sig_state) (pf : pfunc) (ps : list pty) (r : pty) : list event * list pty :=
  let rets := map snd st in
  let free := map (fun _ => false) (pparams pf) ++ map is_hole (pextra pf) in
  let grows := map is_hole (pparams pf) ++ map is_hole (pextra pf) in
  let G0 := ps ++ map opt_pty (pextra pf) in
  match iterate cl rets (map fst st) free grows hier r (4 * (length (pparams pf) + length (pextra pf)) + 2) (pbody pf) G0 with
  | Some G => (cbody cl rets hier G (pbody pf), firstn (length ps) G)
  | None => ([], ps)
  end.

Fixpoint fold_calls (i : nat) (os : list (option ty)) (ps : list pty) (evs : list event) : list pty :=
  match evs with
  | [] => ps
  | ECall f args :: evs' => fold_calls i os (if Nat.eqb f i then add_args os ps args else ps) evs'
  | (ERet _ | EField _ _ _) :: evs' => fold_calls i os ps evs'
  end.

Fixpoint fold_rets (free : bool) (r : pty) (evs : list event) : pty :=
  match evs with
  | [] => r
  | ERet t :: evs' => fold_rets free (pconstrain free r t) evs'
  | (ECall _ _ | EField _ _ _) :: evs' => fold_rets free r evs'
  end.

Fixpoint index_from {A} (i : nat) (l : list A) : list (nat * A) :=
  match l with [] => [] | x :: l' => (i, x) :: index_from (S i) l' end.

(** One pass over the program: every call joined into its callee's parameters, every function's
    [return]s into its return type. [given]: calls the program makes outside what inference
    sees (the bridge's, from functions outside the slice, typed by the compiler): guesses as
    good as any, the checker judging what they lead to. *)
Definition round (cl : list cls) (given : list event) (pfs : list pfunc) (st : sig_state) : sig_state :=
  let evss := map2 (fun pf s => fn_events cl st pf (fst s) (snd s)) pfs st in
  let calls := given ++ concat (map fst evss) in
  map2 (fun ipf es =>
          let '(i, pf) := ipf in
          let '(s, (evs, ps)) := es in
          (fold_calls i (pparams pf) ps calls, fold_rets (is_hole (pret pf)) (snd s) evs))
       (index_from 0 pfs) (combine st evss).

Definition state_eqb (a b : sig_state) : bool :=
  (Nat.eqb (length a) (length b) &&
   forallb (fun xy => ptys_eqb (fst (fst xy)) (fst (snd xy)) && pty_eqb (snd (fst xy)) (snd (snd xy))) (combine a b))%bool.

Fixpoint sig_iterate (cl : list cls) (given : list event) (pfs : list pfunc) (fuel : nat) (st : sig_state) : sig_state :=
  match fuel with
  | 0 => st
  | S k => let st' := round cl given pfs st in if state_eqb st st' then st else sig_iterate cl given pfs k st'
  end.

(** A slot's type: its annotation, else what inference found (a parameter nothing constrains a
    type parameter, numbered by its position; a return type nothing gives [None]). *)
Fixpoint fill_params (j : nat) (os : list (option ty)) (ps : list pty) : list ty :=
  match os with
  | [] => []
  | Some t :: os' => t :: fill_params (S j) os' (tl ps)
  | None :: os' =>
    (match hd PAny ps with PAny => TParam j | p => default_ty p end) :: fill_params (S j) os' (tl ps)
  end.

Definition fill_ret (o : option ty) (r : pty) : ty :=
  match o with Some t => t | None => match r with PAny => TNone | _ => default_ty r end end.

Definition holes_count (pfs : list pfunc) : nat :=
  fold_right (fun pf k => length (filter is_hole (pparams pf)) + (if is_hole (pret pf) then 1 else 0) + k) 0 pfs.

Definition call_sigs (cl : list cls) (given : list event) (pfs : list pfunc) : list sig :=
  let st0 := map (fun pf => (map opt_pty (pparams pf), opt_pty (pret pf))) pfs in
  let st := sig_iterate cl given pfs (3 * holes_count pfs + 2) st0 in
  map2 (fun pf s => (fill_params 0 (pparams pf) (fst s), fill_ret (pret pf) (snd s))) pfs st.

Definition ef_of (pf : pfunc) (s : sig) : efunc :=
  {| eparams := fst s; eextra := pextra pf; eret := snd s; ebody := pbody pf |}.

(** Each function with the signatures found, its locals inferred, checked by the verified
    checker against all the signatures. *)
Definition infer_program (cl : list cls) (given : list event) (pfs : list pfunc) : list (option func) :=
  let sg := call_sigs cl given pfs in
  map2 (fun pf s => infer_check_func hier cl sg (ef_of pf s)) pfs sg.

(** [f] is [pf] with its holes filled. *)
Definition refines_pfunc (f : func) (pf : pfunc) : Prop :=
  Forall2 (fun t o => fills o t) (fparams f) (pparams pf) /\ fills (pret pf) (fret f) /\
  Forall2 (fun t o => fills o t) (fextra f) (pextra pf) /\
  map erase_stmt (fbody f) = map erase_stmt (pbody pf).

Lemma fill_params_fills j os ps : Forall2 (fun t o => fills o t) (fill_params j os ps) os.
Proof.
  revert j ps. induction os as [| [t |] os IH]; intros j ps; simpl; constructor; simpl; auto.
Qed.

Lemma fill_ret_fills o r : fills o (fill_ret o r).
Proof. destruct o; simpl; auto. Qed.

Lemma nth_map2 {A B C} (f : A -> B -> C) l1 l2 i c :
  nth_error (map2 f l1 l2) i = Some c ->
  exists a b, nth_error l1 i = Some a /\ nth_error l2 i = Some b /\ c = f a b.
Proof.
  revert l2 i. induction l1 as [| a l1 IH]; intros [| b l2] [| i] H; simpl in *; try discriminate.
  - inversion H. eauto.
  - eauto.
Qed.

(** Soundness: a function inference gives back is well typed under the signatures found, its
    own signature among them, and it is its source with the holes filled. *)
Theorem infer_program_sound cl given pfs i f :
  nth_error (infer_program cl given pfs) i = Some (Some f) ->
  exists pf, nth_error pfs i = Some pf /\
    wt_func cl (call_sigs cl given pfs) f /\
    nth_error (call_sigs cl given pfs) i = Some (fparams f, fret f) /\
    refines_pfunc f pf.
Proof.
  unfold infer_program. intro H.
  destruct (nth_map2 _ _ _ _ _ H) as (pf & s & Hpf & Hs & Hf).
  symmetry in Hf. destruct (infer_check_func_sound _ _ _ _ _ Hf) as [Hwt (Hp & Hr & Hx & Hb)].
  exists pf. split; [exact Hpf |]. split; [exact Hwt |].
  pose proof Hs as Hs2. unfold call_sigs in Hs2.
  destruct (nth_map2 _ _ _ _ _ Hs2) as (pf' & s' & Hpf' & _ & Hss).
  rewrite Hpf in Hpf'. inversion Hpf'. subst pf'.
  simpl in Hp, Hr, Hx, Hb. split.
  - rewrite Hs. destruct s as [ps r]. simpl in Hp, Hr. subst. reflexivity.
  - rewrite Hss in Hp, Hr. simpl in Hp, Hr. repeat split.
    + rewrite Hp. apply fill_params_fills.
    + rewrite Hr. apply fill_ret_fills.
    + exact Hx.
    + exact Hb.
Qed.

(** *** Class fields

    A field the source leaves unannotated (the compiler's inference writes a hint for it) is
    inferred too: every store into it (an object made, a field set) joined, with the
    signatures, until nothing changes. The classes found are again only a guess: the program is
    inferred and checked under them, so soundness is [infer_program_sound] at those classes. *)

Definition fields_state : Type := list (list pty).

(** The class that declares each field of each class ([decl]: a subclass's objects have its base's
    fields, at the same places): one type for it, whatever class's object a store is into. A
    class not listed declares its own. *)
Definition owner (decl : list (list nat)) (c i : nat) : nat := nth i (nth c decl []) c.

Fixpoint fold_fields (decl : list (list nat)) (c : nat) (os : list (option ty)) (ps : list pty) (evs : list event) : list pty :=
  match evs with
  | [] => ps
  | EField c' i t :: evs' =>
    fold_fields decl c os
      (if Nat.eqb c (owner decl c' i) then set_nth ps i (pconstrain (is_hole (nth i os (Some TAny))) (nth i ps PAny) t) else ps) evs'
  | (ECall _ _ | ERet _) :: evs' => fold_fields decl c os ps evs'
  end.

Fixpoint fill_fields (os : list (option ty)) (ps : list pty) : list ty :=
  match os with [] => [] | o :: os' => fill_ret o (hd PAny ps) :: fill_fields os' (tl ps) end.

Definition cl_of (decl : list (list nat)) (pcl : list (list (option ty))) (fs : fields_state) : list cls :=
  map (fun ic => {| cfields := fill_fields (snd ic)
                                 (map (fun i => nth i (nth (owner decl (fst ic) i) fs []) PAny) (seq 0 (length (snd ic)))) |})
      (index_from 0 pcl).

(** The same while the rounds go on: a field no store is known of yet says nothing where it is
    read (a [None] there would come back by [c.f = c.f] as a store of [None]). *)
Definition cl_known (decl : list (list nat)) (pcl : list (list (option ty))) (fs : fields_state) : list cls :=
  map (fun ic => {| cfields := map (fun io => match snd io with
                                              | Some t => t
                                              | None => known_ty (nth (fst io) (nth (owner decl (fst ic) (fst io)) fs []) PAny)
                                              end) (index_from 0 (snd ic)) |})
      (index_from 0 pcl).

Definition round_cl (decl : list (list nat)) (pcl : list (list (option ty))) (given : list event) (pfs : list pfunc)
    (stf : sig_state * fields_state) : sig_state * fields_state :=
  let '(st, fs) := stf in
  let cl := cl_known decl pcl fs in
  let evss := map2 (fun pf s => fn_events cl st pf (fst s) (snd s)) pfs st in
  let calls := given ++ concat (map fst evss) in
  (map2 (fun ipf es =>
           let '(i, pf) := ipf in
           let '(s, (evs, ps)) := es in
           (fold_calls i (pparams pf) ps calls, fold_rets (is_hole (pret pf)) (snd s) evs))
        (index_from 0 pfs) (combine st evss),
   map2 (fun ic ps => let '(c, os) := ic in fold_fields decl c os ps calls) (index_from 0 pcl) fs).

Definition fields_eqb (a b : fields_state) : bool :=
  (Nat.eqb (length a) (length b) && forallb (fun xy => ptys_eqb (fst xy) (snd xy)) (combine a b))%bool.

Fixpoint cl_iterate (decl : list (list nat)) (pcl : list (list (option ty))) (given : list event) (pfs : list pfunc) (fuel : nat)
    (stf : sig_state * fields_state) : sig_state * fields_state :=
  match fuel with
  | 0 => stf
  | S k =>
    let stf' := round_cl decl pcl given pfs stf in
    if (state_eqb (fst stf) (fst stf') && fields_eqb (snd stf) (snd stf'))%bool then stf
    else cl_iterate decl pcl given pfs k stf'
  end.

Definition field_holes (pcl : list (list (option ty))) : nat :=
  fold_right (fun os k => length (filter is_hole os) + k) 0 pcl.

(** The classes, their unannotated fields inferred. *)
Definition infer_classes (decl : list (list nat)) (pcl : list (list (option ty))) (given : list event) (pfs : list pfunc) : list cls :=
  let st0 := map (fun pf => (map opt_pty (pparams pf), opt_pty (pret pf))) pfs in
  let fs0 := map (map opt_pty) pcl in
  let stf := cl_iterate decl pcl given pfs (3 * (holes_count pfs + field_holes pcl) + 2) (st0, fs0) in
  cl_of decl pcl (snd stf).

Lemma fill_fields_fills os ps : Forall2 (fun t o => fills o t) (fill_fields os ps) os.
Proof. revert ps. induction os as [| o os IH]; intros ps; simpl; constructor; auto. apply fill_ret_fills. Qed.

(** The classes found are the source's, their unannotated fields filled. *)
Lemma cl_of_refines decl pcl fs :
  Forall2 (fun c os => Forall2 (fun t o => fills o t) (cfields c) os) (cl_of decl pcl fs) pcl.
Proof.
  unfold cl_of. generalize 0 at 2. intro j. revert j.
  induction pcl as [| os pcl IH]; intro j; simpl; constructor; [apply fill_fields_fills | apply IH].
Qed.

Lemma infer_classes_refines decl pcl given pfs :
  Forall2 (fun c os => Forall2 (fun t o => fills o t) (cfields c) os) (infer_classes decl pcl given pfs) pcl.
Proof. apply cl_of_refines. Qed.

(** Soundness: under the classes found, each function inference gives back is well typed, as
    [infer_program_sound] says. *)
Theorem infer_classes_sound decl pcl given pfs i f :
  let cl := infer_classes decl pcl given pfs in
  nth_error (infer_program cl given pfs) i = Some (Some f) ->
  exists pf, nth_error pfs i = Some pf /\
    wt_func cl (call_sigs cl given pfs) f /\
    nth_error (call_sigs cl given pfs) i = Some (fparams f, fret f) /\
    refines_pfunc f pf.
Proof. intros cl H. exact (infer_program_sound cl given pfs i f H). Qed.

End Sigs.

(** ** Examples *)

Definition inf_rt : runtime := {|
  float_repr := fun _ => []; float_of_z := fun _ => PrimFloat.of_uint63 0%uint63;
  float_parse := fun _ => None; float_trunc := fun _ => None;
  float_op := fun _ _ => None; str_op := fun _ _ => None; bname := fun _ => [];
  fmt_int := fun _ _ => None; fmt_float := fun _ _ => None; fmt_str := fun _ _ => None;
  codec := fun _ _ => (5, []); float_err := fun _ _ => (3, []); fmt_check := fun _ _ => (0, []) |}.

Definition one_func (cs : list cls) (ef : efunc) : eprogram :=
  {| eclasses := cs; efuncs := [ef]; emeta := []; ert := inf_rt |}.

Definition inferred_locals (ep : eprogram) : option (list (list ty)) :=
  option_map (fun p => map flocals (funcs p)) (infer ep).

(** <<
    def total(n: int) -> int:
        acc = 1
        xs = []
        for i in range(0, n):
            xs.append(i)
            acc = acc * 2
        return acc + len(xs)
    >>
    [acc] is an [int] by its assignments, [xs] a [list[int]] by what is appended to it (and the
    literal [[]] a [list[int]] by the local it is assigned to), [i] an [int] by the loop. *)
Definition total : efunc := {|
  eparams := [TInt];
  eextra := [None; None; None];
  eret := TInt;
  ebody := [
    Assign 1 (Int 1);
    Assign 2 (ListLit TNone []);
    ForRange 3 (Int 0) (Local 0) 1 [
      ExprStmt (Append (Local 2) (Local 3));
      Assign 1 (Arith Mult (Local 1) (Int 2))
    ];
    Return (Some (Arith Add (Local 1) (Len (Local 2))))
  ];
|}.

Example total_inferred :
  inferred_locals (one_func [] total) = Some [[TInt; TInt; TList TInt; TInt]].
Proof. vm_compute. reflexivity. Qed.

(** <<
    @dataclass
    class Box:
        v: int

    def pick(b: bool) -> int:
        x = None
        if b:
            x = Box(1)
        y = 0
        if x is not None:
            y = x.v
        return y
    >>
    The branches join: [x] is a [Box | None]. *)
Definition box : cls := {| cfields := [TInt] |}.

Definition pick : efunc := {|
  eparams := [TBool];
  eextra := [None; None];
  eret := TInt;
  ebody := [
    Assign 1 None_;
    If (Local 0) [Assign 1 (Call (Ctor 0 0) [Int 1])] [];
    Assign 2 (Int 0);
    If (IsNone (Local 1) false) [Assign 2 (Field (Local 1) 0 0)] [];
    Return (Some (Local 2))
  ];
|}.

Example pick_inferred :
  inferred_locals (one_func [box] pick) = Some [[TBool; TOptional 0; TInt]].
Proof. vm_compute. reflexivity. Qed.

(** <<
    def last() -> Box | None:
        cur = None
        i = 0
        while i < 3:
            cur = Box(i)
            i = i + 1
        return cur
    >>
    A loop: [cur] widens from [None] to [Box | None] across the passes. *)
Definition last : efunc := {|
  eparams := [];
  eextra := [None; None];
  eret := TOptional 0;
  ebody := [
    Assign 0 None_;
    Assign 1 (Int 0);
    While (Compare Lt (Local 1) (Int 3)) [
      Assign 0 (Call (Ctor 0 0) [Local 1]);
      Assign 1 (Arith Add (Local 1) (Int 1))
    ];
    Return (Some (Local 0))
  ];
|}.

Example last_inferred :
  inferred_locals (one_func [box] last) = Some [[TOptional 0; TInt]].
Proof. vm_compute. reflexivity. Qed.

(** <<
    def bad() -> int:
        x = 1
        x = "a"
        return x
    >>
    No type of [x] takes both: inference fails (the checker rejects what it would give). *)
Definition bad : efunc := {|
  eparams := [];
  eextra := [None];
  eret := TInt;
  ebody := [Assign 0 (Int 1); Assign 0 (Str [97]); Return (Some (Local 0))];
|}.

Example bad_rejected : infer (one_func [] bad) = None.
Proof. vm_compute. reflexivity. Qed.

(** <<
    def empty() -> int:
        xs = []
        return len(xs)
    >>
    Nothing says what [xs] holds: inference fails, as Python asks for an annotation. With one
    ([xs: list[str] = []]) it succeeds. *)
Definition empty (o : option ty) : efunc := {|
  eparams := [];
  eextra := [o];
  eret := TInt;
  ebody := [Assign 0 (ListLit TNone []); Return (Some (Len (Local 0)))];
|}.

Example empty_rejected : infer (one_func [] (empty None)) = None.
Proof. vm_compute. reflexivity. Qed.

Example empty_annotated :
  inferred_locals (one_func [] (empty (Some (TList TStr)))) = Some [[TList TStr]].
Proof. vm_compute. reflexivity. Qed.
