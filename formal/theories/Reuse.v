(* SPDX-License-Identifier: MIT *)
(** * Reuse of a frame object's storage in a loop

    In a loop the compiler makes an object it places in the frame in the same storage at each
    iteration: the object of the iteration before is overwritten. That is right only when nothing
    reads the old object any more. This file checks a site for that and proves the check sound.

    The site [s] is in function [f], and its object is assigned to one local, [x] ([a = C(...)]).
    [reuse_ok] asks:
    - the escape check, for this site alone and with [f]'s own parameters not lent such an
      object (so no caller's is mixed with [f]'s own): [Escape.esc_ok];
    - no other local of [f] may hold an object of the site;
    - each assignment of one to [x] is [x = <the object made>], whose arguments do not name [x];
    - and it is under no [try] of [f], unless making the object is claimed to raise nothing: an exception while the new object is made would leave the
      old one in [x], where a handler or what follows reads it.

    The theorem ([reuse_sound]) is about every statement a run of [f] reaches, in the state it
    reaches it: at one that makes an object of the site, no object's field or list refers to an
    object of the site made before, no local but [x] does, and making the new one does not depend
    on what [x] holds ([eval_expr_reads]). So the old object may be overwritten: nothing reads
    it before [x] is given the new one.

    The semantics itself makes every object anew, as CPython does; the theorem says that a run
    cannot tell the difference. *)

From Stdlib Require Import ZArith List Bool Lia PeanoNat PrimFloat Uint63.
From Snakehead.Formal Require Import Syntax Semantics Typing Soundness Checker Raises Escape.
Import ListNotations.

(** ** What an expression reads *)

(** Whether [e] names local [x]. *)
Fixpoint names (x : nat) (e : expr) : bool :=
  match e with
  | Local y => Nat.eqb y x
  | Int _ | Bool _ | None_ | Str _ | Global _ => false
  | Arith _ a b | Compare _ a b | And a b | Or a b | Concat a b | StrCompare _ a b | Index a b | Append a b =>
    names x a || names x b
  | Neg a | Not a | Field a _ _ | IsNone a _ | NotNone a | Len a => names x a
  | IfExp c a b => names x c || names x a || names x b
  | Call _ args | Format args | ListLit _ args | X _ args => existsb (names x) args
  end.

Section Reads.

Variable p : program.
Variable opq : ty -> list exc -> list bool -> list value -> heap -> outcome (value * heap).

Lemma existsb_false_cons {A} (f : A -> bool) a l : existsb f (a :: l) = false -> f a = false /\ existsb f l = false.
Proof. simpl. apply orb_false_iff. Qed.

(** An expression that does not name [x] evaluates the same whatever [x] holds. *)
Lemma eval_reads : forall fuel,
  (forall e st h x w, names x e = false ->
     eval_expr p opq fuel (update st x w) h e = eval_expr p opq fuel st h e) /\
  (forall es st h x w, existsb (names x) es = false ->
     eval_args p opq fuel (update st x w) h es = eval_args p opq fuel st h es).
Proof.
  induction fuel as [| fuel [IHe IHa]]; [split; reflexivity |]. split.
  - intros e st h x w Hn. destruct e; simpl in Hn |- *;
      repeat match goal with H : (_ || _)%bool = false |- _ => apply orb_false_iff in H as [? ?] end;
      try reflexivity;
      repeat (rewrite IHe by assumption);
      try (rewrite IHa by assumption); try reflexivity;
      try (match goal with |- bind ?o _ = _ => destruct o as [[? ?] | | | |]; simpl; try reflexivity end;
           rewrite ?IHe by assumption; try reflexivity;
           repeat match goal with |- match ?v with _ => _ end = _ => destruct v; try reflexivity end;
           rewrite ?IHe by assumption; reflexivity).
    rewrite sget_update, Hn. reflexivity.
  - intros es st h x w Hn. destruct es as [| e es]; [reflexivity |].
    apply existsb_false_cons in Hn as [H1 H2]. simpl. rewrite IHe by assumption.
    destruct (eval_expr p opq fuel st h e) as [[v h1] | | | |]; simpl; try reflexivity.
    rewrite IHa by assumption. reflexivity.
Qed.

Corollary eval_expr_reads fuel e st h x w : names x e = false ->
  eval_expr p opq fuel (update st x w) h e = eval_expr p opq fuel st h e.
Proof. apply (proj1 (eval_reads fuel)). Qed.

(** ** The statements a run reaches *)

(** [always P g fuel st h s]: [P] holds of [s] and of every statement of the same call the run of
    [s] from [st] and [h] reaches, each in the state it is reached in. [g]: whether it is inside a
    [try] ([P] is told). It follows [exec_stmt]. *)
Fixpoint always (P : bool -> store -> heap -> stmt -> Prop) (g : bool) (fuel : nat) (st : store) (h : heap) (s : stmt)
    {struct fuel} : Prop :=
  match fuel with
  | O => True
  | S k =>
    P g st h s /\
    match s with
    | If c a b =>
      match eval_expr p opq k st h c with
      | Ok (VBool true, h1) => alwayss P g k st h1 a
      | Ok (VBool false, h1) => alwayss P g k st h1 b
      | _ => True
      end
    | While c body =>
      match eval_expr p opq k st h c with
      | Ok (VBool true, h1) =>
        alwayss P g k st h1 body /\
        match exec_stmts p opq k st h1 body with
        | Ok (RNormal st' h') | Ok (RContinue st' h') => always P g k st' h' (While c body)
        | _ => True
        end
      | _ => True
      end
    | ForRange x a b step body =>
      match eval_expr p opq k st h a with
      | Ok (VInt i, h1) =>
        match eval_expr p opq k st h1 b with
        | Ok (VInt j, h2) =>
          if (negb (Z.eqb step 0) && (if Z.ltb 0 step then Z.ltb i j else Z.ltb j i))%bool then
            alwayss P g k (update st x (VInt i)) h2 body /\
            match exec_stmts p opq k (update st x (VInt i)) h2 body with
            | Ok (RNormal st' h') | Ok (RContinue st' h') =>
              always P g k st' h' (ForRange x (Int (i + step)) (Int j) step body)
            | _ => True
            end
          else True
        | _ => True
        end
      | _ => True
      end
    | ListLoop x tmp i body =>
      match sget st tmp, sget st i with
      | Some vl, Some (VInt n) =>
        match list_next h vl n with
        | Some v =>
          let st1 := update (update st i (VInt (n + 1))) x v in
          alwayss P g k st1 h body /\
          match exec_stmts p opq k st1 h body with
          | Ok (RNormal st' h') | Ok (RContinue st' h') => always P g k st' h' (ListLoop x tmp i body)
          | _ => True
          end
        | None => True
        end
      | _, _ => True
      end
    | Try body hs orelse fin =>
      alwayss P true k st h body /\
      (match exec_stmts p opq k st h body with
       | Ok (RNormal st1 h1) => alwayss P true k st1 h1 orelse
       | Ok (RRaise x st1 h1) =>
         match find_handler x hs with Some hb => alwayss P true k st1 (set_cur h1 x) hb | None => True end
       | _ => True
       end) /\
      match
        (let* r0 := exec_stmts p opq k st h body in
         match r0 with
         | RNormal st1 h1 => exec_stmts p opq k st1 h1 orelse
         | RRaise x st1 h1 =>
           match find_handler x hs with Some hb => exec_stmts p opq k st1 (set_cur h1 x) hb | None => Ok r0 end
         | _ => Ok r0
         end)
      with
      | Ok r => alwayss P true k (fst (res_state r)) (snd (res_state r)) fin
      | _ => True
      end
    | _ => True
    end
  end

with alwayss (P : bool -> store -> heap -> stmt -> Prop) (g : bool) (fuel : nat) (st : store) (h : heap) (ss : list stmt)
    {struct fuel} : Prop :=
  match fuel with
  | O => True
  | S k =>
    match ss with
    | [] => True
    | s :: ss' =>
      always P g k st h s /\
      match exec_stmt p opq k st h s with
      | Ok (RNormal st1 h1) => alwayss P g k st1 h1 ss'
      | _ => True
      end
    end
  end.

End Reads.

(** ** The check *)

Section Reuse.

Variable p : program.
Variable opq : ty -> list exc -> list bool -> list value -> heap -> outcome (value * heap).
Variable s0 : nat.  (** the site *)
Variable B : list (list bool).  (** each function's parameters, borrowed or escaping *)
Variable MK : list nat.  (** the functions that make the site's object (Escape's makers) *)
Variable calm : bool.
    (** whether the site is taken to raise nothing while its object is made (the compiler's word,
        which [Raises] checks of the maker); else it may be under no [try] *)

Abbreviation sens := (sens [s0] MK).

(** Whether [e] is the object made: the constructor's call at the site, or a maker's. *)
Definition makes (e : expr) : bool :=
  match e with
  | Call (Ctor _ s) _ => Nat.eqb s s0
  | Call (Func f) _ => maker MK f
  | _ => false
  end.

(** [g]: whether the statement is under a [try]. *)
Fixpoint reuse_stmt (K : list nat) (x : nat) (g : bool) (s : stmt) : bool :=
  match s with
  | Assign y e => negb (sens K e) || (Nat.eqb y x && makes e && negb (names x e) && (negb g || calm))
  | If _ s1 s2 => forallb (reuse_stmt K x g) s1 && forallb (reuse_stmt K x g) s2
  | While _ body | ForRange _ _ _ _ body | ListLoop _ _ _ body => forallb (reuse_stmt K x g) body
  | Try body hs orelse fin =>
    forallb (reuse_stmt K x true) body && forallb (fun hd => forallb (reuse_stmt K x true) (snd hd)) hs &&
    forallb (reuse_stmt K x true) orelse && forallb (reuse_stmt K x true) fin
  | _ => true
  end.

Definition reuse_ok (f x : nat) : bool :=
  match nth_error (funcs p) f with
  | Some fn =>
    let K := kept [s0] B MK f fn in
    esc_ok p [s0] B MK && forallb (Nat.eqb x) K && forallb (reuse_stmt K x false) (fbody fn)
  | None => false
  end.

(** ** Soundness *)

Hypothesis Hesc : esc_ok p [s0] B MK = true.
Hypothesis Hopq : forall t rs bs vs h, G [s0] h ->
  (forall i v, nth_error vs i = Some v -> nth i bs false = false -> notframe [s0] h v) ->
  ok_c [s0] false h (opq t rs bs vs h).

(** [v] refers to no object made at the site. *)
Abbreviation clear := (notframe [s0]).

(** What holds of a statement reached at [st], [h]. *)
Definition reusable (K : list nat) (x : nat) (g : bool) (st : store) (h : heap) (s : stmt) : Prop :=
  match s with
  | Assign y e =>
    sens K e = true ->
    (** the only reference to an object of the site is [x]: no field, no list, no other local *)
    G [s0] h /\ (forall z v, z <> x -> sget st z = Some v -> clear h v) /\
    (** the new one is assigned to [x], made without reading [x], and no [try] of the function
        goes on after an exception while it is made *)
    y = x /\ makes e = true /\ names x e = false /\ (g = false \/ calm = true)
  | _ => True
  end.

Lemma sto_ok_only K x h st : forallb (Nat.eqb x) K = true -> sto_ok [s0] K h st -> forall z v, z <> x -> sget st z = Some v -> clear h v.
Proof.
  intros HK H z v Hz E. apply (H z v); [| exact E]. destruct (mem z K) eqn:Em; [| reflexivity].
  exfalso. apply Hz. apply mem_In in Em. rewrite forallb_forall in HK. symmetry. apply Nat.eqb_eq. exact (HK z Em).
Qed.

Lemma reuse_all K x mk : forallb (Nat.eqb x) K = true -> forall fuel,
  (forall g st h s, G [s0] h -> sto_ok [s0] K h st -> sok [s0] B MK mk K s = true ->
     reuse_stmt K x g s = true -> always p opq (reusable K x) g fuel st h s) /\
  (forall g st h ss, G [s0] h -> sto_ok [s0] K h st -> forallb (sok [s0] B MK mk K) ss = true ->
     forallb (reuse_stmt K x g) ss = true -> alwayss p opq (reusable K x) g fuel st h ss).
Proof.
  intro HK. induction fuel as [| k [IHs IHss]]; [split; intros; exact I |].
  destruct (escape_all p opq [s0] B MK Hesc Hopq k) as (He & _ & Hs & Hss & _).
  split.
  - intros g st h s HG Hst Hok Hr. simpl. split.
    { destruct s; simpl; auto. intro Hse. simpl in Hr. rewrite Hse in Hr. simpl in Hr.
      apply andb_true_iff in Hr as [Hr Hg]. apply andb_true_iff in Hr as [Hr Hn].
      apply andb_true_iff in Hr as [Hx Hm]. apply Nat.eqb_eq in Hx. apply negb_true_iff in Hn.
      assert (Hg' : g = false \/ calm = true) by (destruct g; simpl in Hg; auto).
      split; [exact HG | split; [exact (sto_ok_only K x h st HK Hst) | auto]]. }
    destruct s; auto; simpl in Hok, Hr.
    + (* if *)
      apply andb_true_iff in Hok as [Hok H2]. apply andb_true_iff in Hok as [Hc H1].
      apply andb_true_iff in Hr as [Hr1 Hr2].
      pose proof (He K st h c HG Hst Hc) as E.
      destruct (eval_expr p opq k st h c) as [[vc h1] | | | |]; auto. simpl in E. destruct E as [Hk _].
      assert (Hst1 : sto_ok [s0] K h1 st) by (eapply sto_ok_grow; [apply Hk | exact Hst]).
      destruct vc as [| [] | | | | | | |]; auto; apply IHss; auto; apply Hk.
    + (* while *)
      apply andb_true_iff in Hok as [Hc H1].
      pose proof (He K st h c HG Hst Hc) as E.
      destruct (eval_expr p opq k st h c) as [[vc h1] | | | |]; auto. simpl in E. destruct E as [Hk _].
      assert (Hst1 : sto_ok [s0] K h1 st) by (eapply sto_ok_grow; [apply Hk | exact Hst]).
      destruct vc as [| [] | | | | | | |]; auto. split; [apply IHss; auto; apply Hk |].
      pose proof (Hss mk K st h1 body (proj1 Hk) Hst1 H1) as E2.
      destruct (exec_stmts p opq k st h1 body) as [[st' h' | | st' h' | |] | | | |]; auto;
        simpl in E2; destruct E2 as (Hk2 & Hst2 & _);
        (apply IHs; [apply Hk2 | exact Hst2 | simpl; rewrite Hc, H1; reflexivity | simpl; exact Hr]).
    + (* for over a range *)
      apply andb_true_iff in Hok as [Hok Hb]. apply andb_true_iff in Hok as [Ha1 Ha2].
      pose proof (He K st h a HG Hst Ha1) as E.
      destruct (eval_expr p opq k st h a) as [[va h1] | | | |]; auto. simpl in E. destruct E as [Hk _].
      assert (Hst1 : sto_ok [s0] K h1 st) by (eapply sto_ok_grow; [apply Hk | exact Hst]).
      destruct va as [i | | | | | | | |]; auto.
      pose proof (He K st h1 b (proj1 Hk) Hst1 Ha2) as E.
      destruct (eval_expr p opq k st h1 b) as [[vb h2] | | | |]; auto. simpl in E. destruct E as [Hk2 _].
      assert (Hst2 : sto_ok [s0] K h2 st) by (eapply sto_ok_grow; [apply Hk2 | exact Hst1]).
      destruct vb as [j | | | | | | | |]; auto.
      match goal with |- if ?c then _ else _ => destruct c end; auto.
      assert (Hst3 : sto_ok [s0] K h2 (update st x0 (VInt i))) by (apply sto_ok_update; [exact Hst2 | intros _; exact I]).
      split; [apply IHss; auto; apply Hk2 |].
      pose proof (Hss mk K _ h2 body (proj1 Hk2) Hst3 Hb) as E2.
      destruct (exec_stmts p opq k (update st x0 (VInt i)) h2 body) as [[st' h' | | st' h' | |] | | | |]; auto;
        simpl in E2; destruct E2 as (Hk3 & Hst4 & _);
        (apply IHs; [apply Hk3 | exact Hst4 | simpl; exact Hb | simpl; exact Hr]).
    + (* a list's loop *)
      destruct (sget st tmp) as [vl |]; auto. destruct (sget st k0) as [[n | | | | | | | |] |]; auto.
      destruct (list_next h vl n) as [v |] eqn:En; auto.
      assert (Hst1 : sto_ok [s0] K h (update (update st k0 (VInt (n + 1))) x0 v)).
      { apply sto_ok_update; [apply sto_ok_update; [exact Hst | intros _; exact I] |].
        intros _. eapply list_next_esc; eauto. }
      split; [apply IHss; auto |].
      pose proof (Hss mk K _ h body HG Hst1 Hok) as E2.
      destruct (exec_stmts p opq k _ h body) as [[st' h' | | st' h' | |] | | | |]; auto;
        simpl in E2; destruct E2 as (Hk3 & Hst4 & _);
        (apply IHs; [apply Hk3 | exact Hst4 | simpl; exact Hok | simpl; exact Hr]).
    + (* try *)
      rename handlers into hs.
      apply andb_true_iff in Hok as [Hok Hf]. apply andb_true_iff in Hok as [Hok Ho].
      apply andb_true_iff in Hok as [Hb Hh].
      apply andb_true_iff in Hr as [Hr Hrf]. apply andb_true_iff in Hr as [Hr Hro].
      apply andb_true_iff in Hr as [Hrb Hrh].
      split; [apply IHss; auto |].
      pose proof (Hss mk K st h body HG Hst Hb) as E.
      destruct (exec_stmts p opq k st h body) as [r0 | | | |]; simpl; auto.
      simpl in E. destruct E as (Hk1 & Hst1 & _).
      assert (Hfin : forall r, ok_s [s0] mk K h (Ok r) ->
                alwayss p opq (reusable K x) true k (fst (res_state r)) (snd (res_state r)) fin).
      { intros r (Hk2 & Hst2 & _). apply IHss; auto. apply Hk2. }
      destruct r0 as [st1 h1 | st1 h1 | st1 h1 | v st1 h1 | e st1 h1]; simpl in Hk1, Hst1.
      * split; [apply IHss; auto; apply Hk1 |].
        pose proof (Hss mk K st1 h1 orelse (proj1 Hk1) Hst1 Ho) as E2.
        destruct (exec_stmts p opq k st1 h1 orelse) as [r | | | |]; simpl; auto.
        apply Hfin. eapply ok_s_lift; [exact Hk1 | exact E2].
      * split; auto. simpl. apply IHss; auto. apply Hk1.
      * split; auto. simpl. apply IHss; auto. apply Hk1.
      * split; auto. simpl. apply IHss; auto. apply Hk1.
      * destruct (find_handler e hs) as [hb |] eqn:Fh.
        -- destruct (find_handler_in e hs hb Fh) as (cs & Hin).
           rewrite forallb_forall in Hh, Hrh. pose proof (Hh (cs, hb) Hin) as Hhb. pose proof (Hrh (cs, hb) Hin) as Hrhb.
           simpl in Hhb, Hrhb.
           assert (Hc : hok [s0] h1 (set_cur h1 e)) by (apply set_cur_ok; apply Hk1).
           assert (Hstc : sto_ok [s0] K (set_cur h1 e) st1) by (eapply sto_ok_grow; [apply Hc | exact Hst1]).
           split; [apply IHss; auto; apply Hc |].
           pose proof (Hss mk K st1 (set_cur h1 e) hb (proj1 Hc) Hstc Hhb) as E2.
           destruct (exec_stmts p opq k st1 (set_cur h1 e) hb) as [r | | | |]; simpl; auto.
           apply Hfin. eapply ok_s_lift; [eapply hok_trans; [exact Hk1 | exact Hc] | exact E2].
        -- split; auto. simpl. apply IHss; auto. apply Hk1.
  - intros g st h ss HG Hst Hok Hr. destruct ss as [| s ss]; [exact I |]. simpl in Hok, Hr |- *.
    apply andb_true_iff in Hok as [H1 H2]. apply andb_true_iff in Hr as [Hr1 Hr2].
    split; [apply IHs; auto |].
    pose proof (Hs mk K st h s HG Hst H1) as E.
    destruct (exec_stmt p opq k st h s) as [[st1 h1 | | | |] | | | |]; auto.
    simpl in E. destruct E as (Hk1 & Hst1 & _). apply IHss; auto. apply Hk1.
Qed.

End Reuse.

(** The theorem: a call of [f] whose arguments and heap refer to no object of the site (its own
    parameters are not lent one, and nothing keeps one: [Escape]): every statement of its body
    the run reaches is [reusable]. *)
Theorem reuse_sound p opq s0 B MK calm f x fn :
  reuse_ok p s0 B MK calm f x = true ->
  nth_error (funcs p) f = Some fn ->
  (forall t rs bs vs h, G [s0] h ->
     (forall i v, nth_error vs i = Some v -> nth i bs false = false -> notframe [s0] h v) ->
     ok_c [s0] false h (opq t rs bs vs h)) ->
  forall fuel vs h, G [s0] h -> Forall (notframe [s0] h) vs ->
  alwayss p opq (reusable s0 MK calm (kept [s0] B MK f fn) x) false fuel (bind_args 0 vs empty_store) h (fbody fn).
Proof.
  unfold reuse_ok. intros Hr Hf Hopq fuel vs h HG Hvs. rewrite Hf in Hr. cbv zeta in Hr.
  apply andb_true_iff in Hr as [Hr Hb]. apply andb_true_iff in Hr as [He HK].
  pose proof (funcs_esc_ok_nth [s0] B MK 0 (funcs p) f fn He Hf) as Hfn. simpl in Hfn.
  unfold func_esc_ok in Hfn. apply andb_true_iff in Hfn as [_ Hfn].
  apply (proj2 (reuse_all p opq s0 B MK calm He Hopq _ x (maker MK f) HK fuel)); auto.
  intros y v _ E. rewrite bind_args_at in E.
  destruct ((0 <=? y) && (y <? 0 + length vs)); [| rewrite sget_empty in E; discriminate].
  apply nth_error_In in E. rewrite Forall_forall in Hvs. auto.
Qed.

(** ** Examples: the loops the check tells apart

    The class [C] with one [int] field; [f] makes one, then another at each iteration of a loop,
    into the same local [a] (site 1 in the loop):
    <<
    def f() -> int:
        a = C(0)
        for i in range(3):
            a = C(<arg>)
        return a.v
    >> *)
Definition loop_prog (arg : expr) (wrap : stmt -> list stmt) : program :=
  {| classes := [{| cfields := [TInt] |}];
     funcs := [{| fparams := []; fextra := [TClass 0; TInt; TClass 0]; fret := TInt;
                  fbody := [Assign 0 (Call (Ctor 0 0) [Int 0]);
                            ForRange 1 (Int 0) (Int 3) 1 (wrap (Assign 0 (Call (Ctor 0 1) [arg])));
                            Return (Some (Field (Local 0) 0 0))] |}];
     meta := [];
     rt := {| float_repr := fun _ => []; float_of_z := fun _ => PrimFloat.of_uint63 0%uint63;
              float_parse := fun _ => None; float_trunc := fun _ => None;
              float_op := fun _ _ => None; str_op := fun _ _ => None; bname := fun _ => [];
              fmt_int := fun _ _ => None; fmt_float := fun _ _ => None; fmt_str := fun _ _ => None;
              codec := fun _ _ => (5, []); float_err := fun _ _ => (3, []); fmt_check := fun _ _ => (0, []) |} |}.

(** [a = C(i)]: nothing reads the old object. *)
Example reuse_fresh : reuse_ok (loop_prog (Local 1) (fun s => [s])) 1 [[]] [] false 0 0 = true.
Proof. vm_compute. reflexivity. Qed.

(** [a = C(a.v + i)]: the arguments read the old one. *)
Example reuse_accumulator :
  reuse_ok (loop_prog (Arith Add (Field (Local 0) 0 0) (Local 1)) (fun s => [s])) 1 [[]] [] false 0 0 = false.
Proof. vm_compute. reflexivity. Qed.

(** [b = a] before it: another local holds the old one. *)
Example reuse_held : reuse_ok (loop_prog (Local 1) (fun s => [Assign 2 (Local 0); s])) 1 [[]] [] false 0 0 = false.
Proof. vm_compute. reflexivity. Qed.

(** Under a [try]: an exception would leave the old one in [a]. *)
Example reuse_guarded :
  reuse_ok (loop_prog (Local 1) (fun s => [Try [s] [([Exception], [Pass])] [] []])) 1 [[]] [] false 0 0 = false.
Proof. vm_compute. reflexivity. Qed.
