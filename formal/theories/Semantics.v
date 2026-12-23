(* SPDX-License-Identifier: MIT *)
(** * The HIR interpreter

    A definitional interpreter with fuel: it is the dynamic semantics the proofs are about.
    [Timeout] means the fuel ran out; [Stuck] means the program did something no Python
    program of these types can do (adding a [bool] to [None], reading a field of [None],
    calling a missing function): the type-soundness theorem says a well-typed program never
    gets [Stuck].

    Integer arithmetic follows CPython: [//] rounds toward minus infinity and [%] takes the
    divisor's sign, which is what [Z.div] and [Z.modulo] do.

    Objects live in a heap that only grows (the collector is not modelled: an unreachable
    object simply stays).

    An exception carries the heap as it was raised: what ran before it stays done. A statement
    that raises ends with [RRaise], keeping the frame too, which is what a handler and a
    [finally] start from. *)

From Stdlib Require Import String ZArith List Bool PrimFloat.
Open Scope list_scope.
From Snakehead.Formal Require Import Syntax.
From Snakehead.Formal Require Export Values Prims.
Import ListNotations.
Local Open Scope string_scope.
Local Open Scope list_scope.
#[local] Set Warnings "-register-all".

Definition vkind (v : value) : kind :=
  match v with
  | VInt _ => VKInt | VBool _ => VKBool | VNone => VKNone | VStr _ => VKStr | VFloat _ => VKFloat
  | VTuple _ => VKTuple | VRef _ => VKRef | VFun _ _ | VBytes _ => VKOther
  end.

Section Interp.

Variable p : program.

(** What a construct outside the checked part ([XOpaque]) does: the theorems hold for every
    [opq] that keeps their invariants (a value of the type, a well-typed heap, only exceptions
    its raise set covers, no reference to an object it was only lent). *)
Variable opq : ty -> list exc -> list bool -> list value -> heap -> outcome (value * heap).

Fixpoint eval_expr (fuel : nat) (st : store) (h : heap) (e : expr) {struct fuel}
  : outcome (value * heap) :=
  match fuel with
  | O => Timeout
  | S fuel' =>
    match e with
    | Int n => Ok (VInt n, h)
    | Bool b => Ok (VBool b, h)
    | None_ => Ok (VNone, h)
    | Local x =>
      match st x with
      | Some v => Ok (v, h)
      | None => Exn UnboundLocalError h
      end
    | Arith op a b =>
      let* (va, h1) := eval_expr fuel' st h a in
      let* (vb, h2) := eval_expr fuel' st h1 b in
      match va, vb with
      | VInt na, VInt nb => let* v := eval_arith h2 op na nb in Ok (v, h2)
      | _, _ => Stuck
      end
    | Neg a =>
      let* (va, h1) := eval_expr fuel' st h a in
      match va with
      | VInt n => Ok (VInt (- n), h1)
      | _ => Stuck
      end
    | Not a =>
      let* (va, h1) := eval_expr fuel' st h a in
      match va with
      | VBool b => Ok (VBool (negb b), h1)
      | _ => Stuck
      end
    | Compare op a b =>
      let* (va, h1) := eval_expr fuel' st h a in
      let* (vb, h2) := eval_expr fuel' st h1 b in
      match va, vb with
      | VInt na, VInt nb => Ok (VBool (eval_compare op na nb), h2)
      | _, _ => Stuck
      end
    | And a b =>
      let* (va, h1) := eval_expr fuel' st h a in
      match va with
      | VBool true => eval_expr fuel' st h1 b
      | VBool false => Ok (VBool false, h1)
      | _ => Stuck
      end
    | Or a b =>
      let* (va, h1) := eval_expr fuel' st h a in
      match va with
      | VBool true => Ok (VBool true, h1)
      | VBool false => eval_expr fuel' st h1 b
      | _ => Stuck
      end
    | IfExp c a b =>
      let* (vc, h1) := eval_expr fuel' st h c in
      match vc with
      | VBool true => eval_expr fuel' st h1 a
      | VBool false => eval_expr fuel' st h1 b
      | _ => Stuck
      end
    | Call (Func f) args =>
      let* (vs, h1) := eval_args fuel' st h args in
      call fuel' f vs h1
    | Call (Virt tbl _) args =>
      let* (vs, h1) := eval_args fuel' st h args in
      match vs with
      | VRef l :: _ =>
        match oget h1 l with
        | Some (OClass c, _) => match vlookup tbl c with Some f => call fuel' f vs h1 | None => Stuck end
        | _ => Stuck
        end
      | _ => Stuck
      end
    | Call (Ctor c s) args =>
      let* (vs, h1) := eval_args fuel' st h args in
      match nth_error (classes p) c with
      | Some k =>
        if Nat.eqb (length vs) (length (cfields k)) then Ok (VRef (olen h1), alloc h1 (OClass c, vs) (Some s))
        else Stuck
      | None => Stuck
      end
    | Field o _ i =>
      let* (vo, h1) := eval_expr fuel' st h o in
      let* v := read_field h1 vo i in
      Ok (v, h1)
    | IsNone a is_ =>
      let* (va, h1) := eval_expr fuel' st h a in
      match va with
      | VNone => Ok (VBool is_, h1)
      | _ => Ok (VBool (negb is_), h1)
      end
    | NotNone a =>
      let* (va, h1) := eval_expr fuel' st h a in
      match va with
      | VNone => Exn TypeError h1
      | VRef _ => Ok (va, h1)
      | _ => Stuck
      end
    | Str s => Ok (VStr s, h)
    | Concat a b =>
      let* (va, h1) := eval_expr fuel' st h a in
      let* (vb, h2) := eval_expr fuel' st h1 b in
      match va, vb with
      | VStr x, VStr y => Ok (VStr (x ++ y), h2)
      | _, _ => Stuck
      end
    | StrCompare op a b =>
      let* (va, h1) := eval_expr fuel' st h a in
      let* (vb, h2) := eval_expr fuel' st h1 b in
      match va, vb with
      | VStr x, VStr y => Ok (VBool (eval_str_compare op x y), h2)
      | _, _ => Stuck
      end
    | Len a =>
      let* (va, h1) := eval_expr fuel' st h a in
      let* n := len_of h1 va in
      Ok (VInt n, h1)
    | Format parts =>
      let* (vs, h1) := eval_args fuel' st h parts in
      match texts vs with
      | Some ss => Ok (VStr (concat ss), h1)
      | None => Stuck
      end
    | ListLit t es =>
      let* (vs, h1) := eval_args fuel' st h es in
      Ok (VRef (olen h1), alloc h1 (OList t, vs) None)
    | Index a b =>
      let* (va, h1) := eval_expr fuel' st h a in
      let* (vb, h2) := eval_expr fuel' st h1 b in
      match vb with
      | VInt n => let* v := list_get h2 va n in Ok (v, h2)
      | _ => Stuck
      end
    | Append a b =>
      let* (va, h1) := eval_expr fuel' st h a in
      let* (vb, h2) := eval_expr fuel' st h1 b in
      let* h3 := list_append h2 va vb in
      Ok (VNone, h3)
    | Global g =>
      match gget h g with
      | Some v => Ok (v, h)
      | None => Exn NameError h
      end
    | X op args =>
      let* (vs, h1) := eval_args fuel' st h args in
      match op with
      | XFloat f => Ok (VFloat f, h1)
      | XTuple => Ok (VTuple vs, h1)
      | XIsKind k => match vs with [v] => Ok (VBool (kind_eqb (vkind v) k), h1) | _ => Stuck end
      | XDictNew kt vt => Ok (VRef (olen h1), alloc h1 (OMap kt vt, kbuild [] vs) None)
      | XDictGet =>
        match vs with
        | [VRef l; k] =>
          match oget h1 l with
          | Some (OMap _ _, kvs) => match kget k kvs with Some v => Ok (v, h1) | None => Exn KeyError h1 end
          | _ => Stuck
          end
        | _ => Stuck
        end
      | XDictSet =>
        match vs with
        | [VRef l; k; v] =>
          match oget h1 l with
          | Some (OMap kt vt, kvs) =>
            Ok (VNone, mkheap (oset h1 l (OMap kt vt, kput k v kvs)) (out h1) (sites h1) (gs h1) (cur h1))
          | _ => Stuck
          end
        | _ => Stuck
        end
      | XDictHas =>
        match vs with
        | [VRef l; k] =>
          match oget h1 l with
          | Some (OMap _ _, kvs) => Ok (VBool (match kget k kvs with Some _ => true | None => false end), h1)
          | _ => Stuck
          end
        | _ => Stuck
        end
      | XDictLen =>
        match vs with
        | [VRef l] =>
          match oget h1 l with
          | Some (OMap _ _, kvs) => Ok (VInt (Z.of_nat (Nat.div2 (length kvs))), h1)
          | _ => Stuck
          end
        | _ => Stuck
        end
      | XDictKeys =>
        match vs with
        | [VRef l] =>
          match oget h1 l with
          | Some (OMap kt _, kvs) => Ok (VRef (olen h1), alloc h1 (OList kt, kkeys kvs) None)
          | _ => Stuck
          end
        | _ => Stuck
        end
      | XAnyGet k =>
        match vs with [v] => if kind_eqb (vkind v) k then Ok (v, h1) else Exn TypeError h1 | _ => Stuck end
      | XTupleGet i =>
        match vs with
        | [VTuple xs] => match nth_error xs i with Some v => Ok (v, h1) | None => Stuck end
        | _ => Stuck
        end
      | XPrim q => eval_prim p q vs h1
      | XInvoke m =>
        match vs with
        | VRef l :: _ =>
          match oget h1 l with
          | Some (OClass c, _) =>
            match method_of p c m with
            | Some f => call fuel' f vs h1
            | None => err AttributeError "object has no such attribute" h1
            end
          | _ => Stuck
          end
        | _ => Stuck
        end
      | XCurExc =>
        match cur h1 with
        | Some x => Ok (exc_value x h1)
        | None => err RuntimeError "No active exception to reraise" h1
        end
      | XFn f => Ok (VFun f vs, h1)
      | XCallV =>
        match vs with
        | VFun f env :: rest => call fuel' f (env ++ rest) h1
        | _ => Stuck
        end
      | XShow r =>
        match vs with
        | [v] => let* (s, h2) := show fuel' r v h1 in Ok (VStr s, h2)
        | _ => Stuck
        end
      | XRaise =>
        match vs with
        | [v] => match raise_of p h1 v with
                 | Some x => Exn x h1
                 | None => err TypeError "exceptions must derive from BaseException" h1
                 end
        | _ => Stuck
        end
      | XExc b => Ok (new_obj h1 (OExc b, [VTuple vs; VNone]))
      | XOpaque t _ rs bs => opq t rs bs vs h1
      end
    end
  end

with eval_args (fuel : nat) (st : store) (h : heap) (es : list expr) {struct fuel}
  : outcome (list value * heap) :=
  match fuel with
  | O => Timeout
  | S fuel' =>
    match es with
    | [] => Ok ([], h)
    | e :: es' =>
      let* (v, h1) := eval_expr fuel' st h e in
      let* (vs, h2) := eval_args fuel' st h1 es' in
      Ok (v :: vs, h2)
    end
  end

with exec_stmt (fuel : nat) (st : store) (h : heap) (s : stmt) {struct fuel} : outcome result :=
  match fuel with
  | O => Timeout
  | S fuel' =>
    match s with
    | Assign x e =>
      bind_s st (eval_expr fuel' st h e) (fun '(v, h1) =>
      Ok (RNormal (update st x v) h1))
    | SetField o _ i e =>
      bind_s st (eval_expr fuel' st h o) (fun '(vo, h1) =>
      bind_s st (eval_expr fuel' st h1 e) (fun '(v, h2) =>
      let* h3 := write_field h2 vo i v in
      Ok (RNormal st h3)))
    | ExprStmt e =>
      bind_s st (eval_expr fuel' st h e) (fun '(_, h1) =>
      Ok (RNormal st h1))
    | If c s1 s2 =>
      bind_s st (eval_expr fuel' st h c) (fun '(vc, h1) =>
      match vc with
      | VBool true => exec_stmts fuel' st h1 s1
      | VBool false => exec_stmts fuel' st h1 s2
      | _ => Stuck
      end)
    | While c body =>
      bind_s st (eval_expr fuel' st h c) (fun '(vc, h1) =>
      match vc with
      | VBool false => Ok (RNormal st h1)
      | VBool true =>
        let* r := exec_stmts fuel' st h1 body in
        match r with
        | RNormal st' h' | RContinue st' h' => exec_stmt fuel' st' h' (While c body)
        | RBreak st' h' => Ok (RNormal st' h')
        | RReturn v st' h' => Ok (RReturn v st' h')
        | RRaise x st' h' => Ok (RRaise x st' h')
        end
      | _ => Stuck
      end)
    | ForRange x a b step body =>
      bind_s st (eval_expr fuel' st h a) (fun '(va, h1) =>
      bind_s st (eval_expr fuel' st h1 b) (fun '(vb, h2) =>
      match va, vb with
      | VInt i, VInt j =>
        if Z.eqb step 0 then Ok (RRaise ValueError st h2)  (** range() arg 3 must not be zero *)
        else if (if Z.ltb 0 step then Z.ltb i j else Z.ltb j i) then
          let* r := exec_stmts fuel' (update st x (VInt i)) h2 body in
          match r with
          | RNormal st' h' | RContinue st' h' =>
            (** the next value: the bounds are values now, so evaluating them again is idle *)
            exec_stmt fuel' st' h' (ForRange x (Int (i + step)) (Int j) step body)
          | RBreak st' h' => Ok (RNormal st' h')
          | RReturn v st' h' => Ok (RReturn v st' h')
          | RRaise x' st' h' => Ok (RRaise x' st' h')
          end
        else Ok (RNormal st h2)
      | _, _ => Stuck
      end))
    | SetIndex a b e =>
      bind_s st (eval_expr fuel' st h e) (fun '(v, h1) =>
      bind_s st (eval_expr fuel' st h1 a) (fun '(va, h2) =>
      bind_s st (eval_expr fuel' st h2 b) (fun '(vb, h3) =>
      match vb with
      | VInt n => bind_s st (list_set h3 va n v) (fun h4 => Ok (RNormal st h4))
      | _ => Stuck
      end)))
    | SetGlobal g e =>
      bind_s st (eval_expr fuel' st h e) (fun '(v, h1) => Ok (RNormal st (set_global h1 g v)))
    | ListLoop x tmp k body =>
      match st tmp, st k with
      | Some vl, Some (VInt n) =>
        match list_next h vl n with
        | Some v =>
          let* r := exec_stmts fuel' (update (update st k (VInt (n + 1))) x v) h body in
          match r with
          | RNormal st' h' | RContinue st' h' => exec_stmt fuel' st' h' (ListLoop x tmp k body)
          | RBreak st' h' => Ok (RNormal st' h')
          | RReturn v st' h' => Ok (RReturn v st' h')
          | RRaise x' st' h' => Ok (RRaise x' st' h')
          end
        | None => Ok (RNormal st h)
        end
      | None, _ | _, None => Ok (RRaise UnboundLocalError st h)
      | _, _ => Stuck
      end
    | Print args =>
      bind_s st (eval_args fuel' st h args) (fun '(vs, h1) =>
      Ok (RNormal st (emit h1 vs)))
    | Return None => Ok (RReturn VNone st h)
    | Return (Some e) =>
      bind_s st (eval_expr fuel' st h e) (fun '(v, h1) =>
      Ok (RReturn v st h1))
    | Raise x => Ok (RRaise x st h)
    | Try body hs orelse fin =>
      let* r :=
        (let* r0 := exec_stmts fuel' st h body in
         match r0 with
         | RNormal st1 h1 => exec_stmts fuel' st1 h1 orelse
         | RRaise x st1 h1 =>
           match find_handler x hs with
           | Some hb => exec_stmts fuel' st1 (set_cur h1 x) hb
           | None => Ok r0
           end
         | _ => Ok r0
         end) in
      let '(st1, h1) := res_state r in
      let* rf := exec_stmts fuel' st1 h1 fin in
      match rf with
      | RNormal st2 h2 => Ok (with_state r st2 h2)  (** the [try]'s own ending goes on *)
      | _ => Ok rf  (** a [finally] that returns, breaks or raises overrides it *)
      end
    | Break => Ok (RBreak st h)
    | Continue => Ok (RContinue st h)
    | Pass => Ok (RNormal st h)
    end
  end

with exec_stmts (fuel : nat) (st : store) (h : heap) (ss : list stmt) {struct fuel}
  : outcome result :=
  match fuel with
  | O => Timeout
  | S fuel' =>
    match ss with
    | [] => Ok (RNormal st h)
    | s :: ss' =>
      let* r := exec_stmt fuel' st h s in
      match r with
      | RNormal st' h' => exec_stmts fuel' st' h' ss'
      | _ => Ok r
      end
    end
  end

with call (fuel : nat) (f : nat) (vs : list value) (h : heap) {struct fuel}
  : outcome (value * heap) :=
  match fuel with
  | O => Timeout
  | S fuel' =>
    match nth_error (funcs p) f with
    | None => Stuck
    | Some fn =>
      if Nat.eqb (length vs) (length (fparams fn)) then
        let* r := exec_stmts fuel' (bind_args 0 vs empty_store) h (fbody fn) in
        match r with
        | RReturn v _ h' => Ok (v, h')
        | RNormal _ h' => Ok (VNone, h')  (** falling off the end returns None *)
        | RRaise x _ h' => Exn x h'
        | RBreak _ _ | RContinue _ _ => Stuck
        end
      else Stuck
    end
  end

(** [str()] ([r] false) or [repr()] ([r] true) of a value: a class's [__str__] / [__repr__] runs. *)
with show (fuel : nat) (r : bool) (v : value) (h : heap) {struct fuel} : outcome (list nat * heap) :=
  match fuel with
  | O => Timeout
  | S fuel' =>
    let fix shows (ws : list value) (h : heap) : outcome (list (list nat) * heap) :=
        match ws with
        | [] => Ok ([], h)
        | w :: ws' =>
          let* (s, h1) := show fuel' true w h in
          let* (ss, h2) := shows ws' h1 in
          Ok (s :: ss, h2)
        end in
    let exc_text (key : bool) (name : list nat) (args : list value) : outcome (list nat * heap) :=
        if r then let* (ss, h1) := shows args h in Ok (name ++ msg "(" ++ join_with (msg ", ") ss ++ msg ")", h1)
        else match args with
             | [] => Ok ([], h)
             | [a] => show fuel' key a h  (** a [KeyError]'s key: its [repr()] *)
             | _ => show fuel' true (VTuple args) h
             end in
    match v with
    | VTuple ws =>
      let* (ss, h1) := shows ws h in
      Ok (msg "(" ++ join_with (msg ", ") ss ++ (match ws with [_] => msg "," | _ => [] end) ++ msg ")", h1)
    | VRef l =>
      match oget h l with
      | Some (OList _, ws) => let* (ss, h1) := shows ws h in Ok (msg "[" ++ join_with (msg ", ") ss ++ msg "]", h1)
      | Some (OBytes, ws) =>
        match byte_vals ws with
        | Some bs => Ok (msg "bytearray(" ++ bytes_repr bs ++ msg ")", h)
        | None => Stuck
        end
      | Some (OSet, ws) =>
        match ws with
        | [] => Ok (msg "set()", h)
        | _ => let* (ss, h1) := shows ws h in Ok (msg "{" ++ join_with (msg ", ") ss ++ msg "}", h1)
        end
      | Some (ODict _, ws) => let* (ss, h1) := shows ws h in Ok (msg "{" ++ join_with (msg ", ") (kv_texts ss) ++ msg "}", h1)
      | Some (OExc b, ws) =>
        exc_text (existsb (exc_beq KeyError) (exc_mro b)) (match b with XB n => bname (rt p) n | _ => [] end)
                 (match ws with VTuple a :: _ => a | _ => [] end)
      | Some (OClass c, ws) =>
        let own := method_of p c (if r then m_repr else m_str) in
        (** [str()] falls back to [__repr__], except for an exception: [BaseException.__str__] *)
        let is_exc := match meta_of p c with Some k => match m_xbase k with Some _ => true | None => false end | None => false end in
        let m := match own with Some f => Some f | None => if r || is_exc then None else method_of p c m_repr end in
        match m with
        | Some f =>
          let* (s, h1) := call fuel' f [v] h in
          match s with
          | VStr t => Ok (t, h1)
          | _ => err TypeError "__str__ returned non-string" h1
          end
        | None =>
          match meta_of p c with
          | Some k =>
            match m_xbase k with
            | Some b => exc_text (existsb (exc_beq KeyError) (exc_mro b)) (m_name k) (match ws with VTuple a :: _ => a | _ => [] end)
            | None =>
              if m_data k then
                let* (ss, h1) := shows ws h in
                Ok (m_name k ++ msg "(" ++
                    join_with (msg ", ") (map (fun fs => fst fs ++ msg "=" ++ snd fs)
                                             (filter (fun fs => match fst fs with [] => false | _ => true end) (combine (m_fields k) ss))) ++
                    msg ")", h1)
              else Ok (msg "<__main__." ++ m_name k ++ msg " object>", h)
            end
          | None => Stuck
          end
        end
      | _ => Stuck
      end
    | _ => Ok (basic_text p r v, h)
    end
  end.

End Interp.

(** The interpreter's [opq]: a program it runs has no [XOpaque] (were there one, it would end as if out of fuel, which every theorem allows). *)
Definition no_opq (t : ty) (rs : list exc) (bs : list bool) (vs : list value) (h : heap) : outcome (value * heap) := Timeout.
