(** Chain.v: mutants of mutants.

    A mutant of [Engine.v] is one rule applied at one position.  Applying a second rule to
    that mutant, in the SAME direction, gives a mutant of the original too: with [Up], the
    first mutant returns a super-bag of the original and the second one a super-bag of the
    first, so the second returns a super-bag of the original ([q_le_within] is transitive).
    This file states that once, for any mutator that is sound in a class of worlds:

    - [dle_q_within_trans] (and its versions in one world and in every world): two steps in
      one direction make one step in that direction;
    - [chain mut n d q]: the mutants of [q] made by 1 to [n] steps of [mut], every step in the
      direction [d]; the name of a mutant of several steps is the names of its rules,
      separated by [chain_sep];
    - [chain_sound]: [chain mut n] is sound in every class of worlds in which [mut] is, and so
      is in turn a mutator that can be given to everything built on a sound mutator;
    - [mutate_chain], [mutate_chain_sound]: the instance for the registry ([Registry.v]).

    A step in the other direction is never taken.  [Up] then [Down] gives [q <= q1] and
    [q2 <= q1], which says nothing of [q] and [q2]: no relation of the composite is proved,
    so the chain does not make such a mutant.  Directions that flip under [NOT] or in the
    right operand of [EXCEPT] are not a concern here: the engine already accounts for them in
    each step, whose direction is that of the whole query. *)

From Coq Require Import List String.
Import ListNotations.
From ValScope Require Import Bag Logic3 Syntax Semantics Approx Rule Engine Registry.

(** ---------------- transitivity in one direction ---------------- *)

Lemma q_le_within_refl : forall W q, q_le_within W q q.
Proof. intros W q db _. apply q_le_refl_at. Qed.

Lemma q_le_within_trans : forall W a b c,
  q_le_within W a b -> q_le_within W b c -> q_le_within W a c.
Proof. intros W a b c H1 H2 db HW. exact (q_le_trans_at db a b c (H1 db HW) (H2 db HW)). Qed.

Lemma p_le_within_trans : forall W a b c,
  p_le_within W a b -> p_le_within W b c -> p_le_within W a c.
Proof. intros W a b c H1 H2 db HW. exact (p_le_trans_at db a b c (H1 db HW) (H2 db HW)). Qed.

(** Two steps in the direction [d] are one step in the direction [d]. *)
Lemma dle_trans : forall {X : Type} (le : X -> X -> Prop),
  (forall a b c, le a b -> le b c -> le a c) ->
  forall d a b c, dle le d a b -> dle le d b c -> dle le d a c.
Proof. intros X le T [] a b c H1 H2; simpl in *; [exact (T _ _ _ H1 H2)|exact (T _ _ _ H2 H1)]. Qed.

Corollary dle_q_within_trans : forall W d a b c,
  dle (q_le_within W) d a b -> dle (q_le_within W) d b c -> dle (q_le_within W) d a c.
Proof. intros W. apply dle_trans. apply q_le_within_trans. Qed.

Corollary dle_p_within_trans : forall W d a b c,
  dle (p_le_within W) d a b -> dle (p_le_within W) d b c -> dle (p_le_within W) d a c.
Proof. intros W. apply dle_trans. apply p_le_within_trans. Qed.

Corollary dle_q_trans : forall d a b c, dle q_le d a b -> dle q_le d b c -> dle q_le d a c.
Proof. apply dle_trans. apply q_le_trans. Qed.

Corollary dle_p_trans : forall d a b c, dle p_le d a b -> dle p_le d b c -> dle p_le d a c.
Proof. apply dle_trans. apply p_le_trans. Qed.

(** ---------------- the mutants of several steps ---------------- *)

(** The separator of the names of the rules of a chain: [r1 > r2] is [r2] applied to a
    mutant made by [r1]. *)
Definition chain_sep : string := " > ".

Definition chain_name (first rest : string) : string := first ++ chain_sep ++ rest.

Section Chain.
Variable mut : dir -> query -> list (string * query).

(** The mutants of [q] made by 1 to [n] steps of [mut], each step in the direction [d]:
    every mutant of one step, followed by the mutants of [n - 1] further steps from it. *)
Fixpoint chain (n : nat) (d : dir) (q : query) {struct n} : list (string * query) :=
  match n with
  | O => []
  | S k =>
      flat_map (fun z => z :: map (fun w => (chain_name (fst z) (fst w), snd w)) (chain k d (snd z)))
               (mut d q)
  end.

(** One step is the mutator itself. *)
Lemma chain_one : forall d q, chain 1 d q = mut d q.
Proof.
  intros d q. simpl. induction (mut d q) as [|z l IH]; simpl; [reflexivity|].
  rewrite IH. reflexivity.
Qed.

Variable W : db_t -> Prop.
Hypothesis mut_sound : forall d q name q', In (name, q') (mut d q) -> dle (q_le_within W) d q q'.

(** Every mutant of a chain is related to the original as its direction says. *)
Theorem chain_sound : forall n d q name q',
  In (name, q') (chain n d q) -> dle (q_le_within W) d q q'.
Proof.
  induction n as [|n IH]; intros d q name q' H; simpl in H; [contradiction|].
  apply in_flat_map in H. destruct H as [[name1 q1] [H1 H]]. simpl in H.
  destruct H as [E|H].
  - injection E as <- <-. exact (mut_sound d q name1 q1 H1).
  - apply in_map_iff in H. destruct H as [[name2 q2] [E H2]]. simpl in E. injection E as _ <-.
    exact (dle_q_within_trans W d q q1 q2 (mut_sound d q name1 q1 H1) (IH d q1 name2 q2 H2)).
Qed.

End Chain.

(** In every world, for a mutator sound in every world. *)
Corollary chain_sound_all : forall (mut : dir -> query -> list (string * query)),
  (forall d q name q', In (name, q') (mut d q) -> dle q_le d q q') ->
  forall n d q name q', In (name, q') (chain mut n d q) -> dle q_le d q q'.
Proof.
  intros mut S n d q name q' H. apply dle_q_within_all.
  apply (chain_sound mut all_worlds) with (n := n) (name := name); [|exact H].
  intros d0 q0 name0 q0' H0. destruct d0; simpl; apply q_le_within_of_le; exact (S _ _ _ _ H0).
Qed.

(** ---------------- the registry ---------------- *)

(** The mutator of the framework, chained: the mutants of 1 to [n] steps of [mutate]. *)
Definition mutate_chain (n : nat) : dir -> query -> list (string * query) := chain mutate n.

Theorem mutate_chain_sound : forall n d q name q',
  In (name, q') (mutate_chain n d q) -> dle q_le d q q'.
Proof. intros n. apply chain_sound_all. exact mutate_sound. Qed.

Print Assumptions mutate_chain_sound.

(** The same for a class of worlds, with the rules of that class ([mutate_within]). *)
Theorem mutate_within_chain_sound : forall W prs qrs n d q name q',
  In (name, q') (chain (mutate_within W prs qrs) n d q) -> dle (q_le_within W) d q q'.
Proof.
  intros W prs qrs n. apply chain_sound. intros d q name q'. apply mutate_within_sound.
Qed.

Print Assumptions mutate_within_chain_sound.
