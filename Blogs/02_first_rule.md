# Part 2: Your First Verification Rule

_From "I hope this works" to "I know this works"_

---

## The Contract We'll Verify

Let's start with a minimal DeFi vault. Users deposit SUI and receive shares representing their claim on the vault's assets.

```move
module vault::simple_vault {
    // ... imports ...

    public struct Vault has key, store {
        id: UID,
        total_sui: Balance<SUI>,
        total_shares: u64,
    }

    public fun deposit(vault: &mut Vault, payment: Coin<SUI>, _ctx: &mut TxContext): u64 {
        let amount = coin::value(&payment);
        assert!(amount > 0, EZeroAmount);

        // ... logic to add balance and mint shares ...

        shares_to_mint
    }
    // ... getters ...
}
```

Simple enough. But how do we _prove_ it works correctly?

---

## Setting Up the Specification

Certora specs live in a separate module. Here's the skeleton:

```move
module spec::rules {
    use vault::simple_vault::{Self, Vault};
    use cvlm::asserts::{cvlm_assert, cvlm_satisfy};
    use cvlm::manifest::rule;

    public fun cvlm_manifest() {
        // Register our rules here
        rule(b"deposit_integrity");
    }

    // Rules go here...
}
```

The `cvlm_manifest()` function tells Certora which rules to run. Think of it as your spec's entry point.

---

## The Harness Pattern

Before writing rules, we need a **harness**—a helper function that sets up the environment for calling our target function.

```move
fun deposit_harness(vault: &mut Vault, amount: u64) {
    let mut ctx = tx_context::dummy();

    // Create a coin from "thin air" for the proof
    let coin = coin::from_balance(
        balance::create_for_testing(amount),
        &mut ctx
    );

    vault.deposit(coin, &mut ctx);
}
```

**Why do we need this?**

Real `deposit` takes a `Coin<SUI>` object. In verification, we don't have real coins—we work with symbolic values. The harness bridges this gap by creating test resources that the prover can reason about.

---

## Rule 1: Deposit Integrity

Now for our first rule. We want to prove:

> "When a user deposits X tokens, the vault balance increases by exactly X."

```move
public fun deposit_integrity(vault: &mut Vault, amount: u64) {
    // 1. CAPTURE: Snapshot the state before
    let balance_before = vault.get_balance();

    // 2. EXECUTE: Run the function under test
    deposit_harness(vault, amount);

    // 3. CAPTURE: Snapshot the state after
    let balance_after = vault.get_balance();

    // 4. ASSERT: The property we're proving
    cvlm_assert(balance_after == balance_before + amount);
}
```

**What happens when you run this?**

Certora treats `vault` and `amount` as _symbolic_—they could be any valid value. The prover then explores all possible execution paths to check if the assertion holds.

If it finds a counterexample (a specific `vault` state and `amount` where the assertion fails), it reports it. Otherwise, it issues a mathematical proof that the property holds universally.

---

## Rule 2: Sanity Check

Before trusting complex rules, we need to verify our harness actually works. We use `cvlm_satisfy` for this:

```move
public fun deposit_is_possible(vault: &mut Vault, amount: u64) {
    deposit_harness(vault, amount);

    // If the prover reaches this line,
    // it proves the function CAN complete
    cvlm_satisfy(true);
}
```

**The difference:**

- `cvlm_assert(P)` — "Prove P is ALWAYS true"
- `cvlm_satisfy(P)` — "Prove P is SOMETIMES true"

If `deposit_is_possible` fails, your harness always reverts. You'd be "proving" properties about code that never runs—a classic verification pitfall called **vacuous truth**.

---

## Rule 3: Verifying Abort Conditions

We want to prove:

> "If deposit completes successfully, the amount must have been greater than zero."

This is an **inverse rule**—instead of "X leads to Y", we prove "not X leads to failure":

```move
public fun deposit_reverts_on_zero(vault: &mut Vault, amount: u64) {
    // Attempt to deposit
    deposit_harness(vault, amount);

    // If we reach here, deposit didn't revert
    // Therefore, amount must have been valid
    cvlm_assert(amount > 0);
}
```

If someone could deposit with `amount = 0` and the function succeeded, this rule would fail. We're proving that the `assert!(amount > 0)` in the contract actually enforces the invariant.

---

## The Complete Spec

Putting it all together:

```move
module spec::rules {
    use vault::simple_vault::{Self, Vault};
    use sui::tx_context;
    use sui::coin::{Self};
    use sui::balance;

    use cvlm::asserts::{cvlm_assert, cvlm_satisfy};
    use cvlm::manifest::rule;

    public fun cvlm_manifest() {
        rule(b"deposit_integrity");
        rule(b"deposit_is_possible");
        rule(b"deposit_reverts_on_zero");
    }

    fun deposit_harness(vault: &mut Vault, amount: u64) {
        let mut ctx = tx_context::dummy();
        let coin = coin::from_balance(
            balance::create_for_testing(amount),
            &mut ctx
        );
        vault.deposit(coin, &mut ctx);
    }

    public fun deposit_integrity(vault: &mut Vault, amount: u64) {
        let balance_before = vault.get_balance();
        deposit_harness(vault, amount);
        let balance_after = vault.get_balance();

        cvlm_assert(balance_after == balance_before + amount);
    }

    public fun deposit_is_possible(vault: &mut Vault, amount: u64) {
        deposit_harness(vault, amount);
        cvlm_satisfy(true);
    }

    public fun deposit_reverts_on_zero(vault: &mut Vault, amount: u64) {
        deposit_harness(vault, amount);
        cvlm_assert(amount > 0);
    }
}
```

---

## What Did We Actually Prove?

With these three simple rules, we've mathematically proven:

1. **Integrity**: Balance accounting is correct for _all_ deposit amounts
2. **Reachability**: The deposit logic isn't dead code
3. **Input Validation**: Zero deposits are properly rejected

This might seem basic, but consider: we didn't test 1000 values. We proved this for all 2^64 possible amounts, all possible pre-existing vault states, and every execution path through the code.

---

## Key Takeaways

| Concept           | Purpose                                             |
| ----------------- | --------------------------------------------------- |
| **Harness**       | Bridge between verification and real contract calls |
| **cvlm_assert**   | "This must ALWAYS be true"                          |
| **cvlm_satisfy**  | "This must SOMETIMES be true"                       |
| **Inverse Rules** | Prove abort conditions are properly enforced        |
| **Manifest**      | Register which rules to run                         |

---

## Coming Up Next

In **Part 3**, we'll tackle the most powerful concept in formal verification: _invariants_. We'll prove solvency—that users can always withdraw their funds—using inductive reasoning.

The stakes get higher. The proofs get stronger.

---

**Previous: [← Part 1 - Why Formal Verification](01_why_formal_verification.md)**  
**Next: [Part 3 - Invariants and Induction →](03_invariants.md)**
