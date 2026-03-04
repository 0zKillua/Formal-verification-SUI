# Part 4: Advanced Techniques

_Parametric rules, ghost state, and the techniques that separate hobbyists from professionals_

---

## The Scaling Problem

So far, we've written rules for specific functions:

- `deposit_integrity`
- `solvency_preserved_deposit`
- `solvency_preserved_withdraw`

But what if your contract has 20 functions? Do you write 20 solvency rules?

**No.** There's a better way.

---

## Parametric Rules: Verify Everything at Once

A **parametric rule** abstracts over the function being called. Instead of:

```
For deposit: check invariant
For withdraw: check invariant
For adminMint: check invariant
...
```

We write:

```
For ANY function f: check invariant
```

The prover automatically tests every registered function.

---

## The Setup

First, we need three components:

### 1. The Native Invoker

```move
native fun invoke(target: Function, vault: &mut Vault, amount: u64);
```

This is a "magic" function that Certora replaces at verification time. It calls whichever target we're currently testing.

### 2. The Wrappers

Different functions have different signatures. We standardize them:

```move
fun wrapper_deposit(vault: &mut Vault, amount: u64) {
    let _ = deposit_harness(vault, amount);
}

fun wrapper_withdraw(vault: &mut Vault, amount: u64) {
    let _ = withdraw_harness(vault, amount);
}
```

### 3. The Manifest Registration

```move
public fun cvlm_manifest() {
    // Register the parametric rule
    rule(b"balance_monotonicity");

    // Register the invoker
    invoker(b"invoke");

    // Register targets (wrappers, not actual functions)
    target(@spec, b"rules", b"wrapper_deposit");
    target(@spec, b"rules", b"wrapper_withdraw");
}
```

---

## The Parametric Rule

Now we write _one rule_ that checks _all functions_:

```move
public fun balance_monotonicity(vault: &mut Vault, amount: u64, target: Function) {
    let balance_before = vault.get_balance();

    // This calls whichever function the prover chooses
    invoke(target, vault, amount);

    let balance_after = vault.get_balance();

    // Balance should never decrease (for deposit-only vault)
    cvlm_assert(balance_after >= balance_before);
}
```

**What happens:**

The prover runs this rule multiple times:

1. First with `target = wrapper_deposit`
2. Then with `target = wrapper_withdraw`
3. And any other registered target

If ANY function violates the property, we get a counterexample showing which one.

---

## Parametric Solvency

Here's how parametric rules shine for invariant verification:

```move
public fun parametric_invariant(
    vault: &mut Vault,
    amount: u64,
    target: Function
) {
    // Filter unreasonable inputs
    cvlm_assume_msg(amount >= 1000, b"Min amount");

    // Inductive hypothesis
    cvlm_assume_msg(
        vault.total_assets() >= vault.total_shares(),
        b"Vault must be solvent at start"
    );

    // Capture before state (with offset for safe math)
    let assets_before = (vault.total_assets() as u128) + 1_000_000_000;
    let shares_before = (vault.total_shares() as u128) + 1_000_000_000;

    // Run ANY function
    invoke(target, vault, amount);

    // Capture after state
    let assets_after = (vault.total_assets() as u128) + 1_000_000_000;
    let shares_after = (vault.total_shares() as u128) + 1_000_000_000;

    // Share price never decreases
    cvlm_assert(assets_after * shares_before >= assets_before * shares_after);
}
```

**The power:** Add a new function? Just add its wrapper to the manifest. The same rule automatically verifies it maintains the invariant.

---

## Function Summaries: Taming Complexity

Real-world contracts often have functions that are too complex for the prover to handle directly—like heavy math loops or external calls.

If you try to verify a function that calculates compound interest over 365 days, the prover might time out.

**The Solution:** Replace the complex function with a **Summary**.

A summary is a simplified model that approximates the behavior of the real function.

### 1. The Complex Target

```move
public fun calculate_interest(principal: u64, days: u64): u64 {
    // ... complex loop that chokes the solver ...
    principal + interest
}
```

### 2. The Summary Implementation

We write a spec-only function that returns a symbolic value, constrained by logic we trust.

```move
module spec::summaries {
    use cvlm::nondet::nondet;
    use cvlm::asserts::cvlm_assume;

    public fun interest_summary(principal: u64, days: u64): u64 {
        // 1. Generate a random symbolic result
        let result = nondet<u64>();

        // 2. Constrain it to be logical
        // e.g. Interest must be positive and reasonable
        cvlm_assume(result >= principal);
        cvlm_assume(result <= principal * 2);

        result
    }
}
```

### 3. Registering the Summary

In the manifest, we tell Certora: "Whenever `calculate_interest` is called, run `interest_summary` instead."

```move
public fun cvlm_manifest() {
    use spec::summaries::interest_summary;
    use cvlm::manifest::summary;

    summary(b"interest_summary", @vault_package, b"vault", b"calculate_interest");
}
```

Now, your verification runs instantly, assuming the interest calculation is correct, allowing you to focus on verifying the _rest_ of the system.

---

## Ghost State: Tracking the Invisible

Sometimes you need to verify properties involving data that _isn't stored on-chain_.

Examples:

- "Sum of all user balances equals total supply"
- "No hidden mint operations occurred"
- "Fee revenue exactly matches fee events"

**Ghost variables** exist only in the verification layer. They shadow on-chain state.

---

## Ghost State Setup

### 1. Define the Ghost Structure

```move
public struct VaultGhost has copy, drop, store {
    expected_shares: u64
}
```

### 2. Create the Accessor

```move
// Native function - Certora provides the implementation
public native fun ghost_state(id: &ID): &mut VaultGhost;
```

### 3. Register in Manifest

```move
public fun cvlm_manifest() {
    shadow(b"ghost_state");
    rule(b"deposit_correctly_updates_ghost");
}
```

---

## Using Ghost State

Now we can track state we expect to change, and compare it to reality:

```move
public fun deposit_correctly_updates_ghost(vault: &mut Vault, amount: u64) {
    cvlm_assume_msg(amount > 0, b"Non-zero deposit");

    let vault_id = object::id(vault);

    // 1. Sync ghost with current state
    {
        let g = ghost_state(&vault_id);
        g.expected_shares = vault.get_shares();
    };

    // 2. Update ghost with expected change
    {
        let g = ghost_state(&vault_id);
        g.expected_shares = g.expected_shares + amount;
    };

    // 3. Run actual code
    deposit_harness(vault, amount);

    // 4. Verify reality matches expectation
    let g = ghost_state(&vault_id);
    cvlm_assert(vault.get_shares() == g.expected_shares);
}
```

**Why this matters:**

If there's a hidden code path that modifies shares without going through `deposit` or `withdraw`, this will catch it. The ghost tracks only legitimate changes; the assertion catches illegitimate ones.

---

## Advanced Pattern: AMM K-Invariant

Let's apply these techniques to an AMM. The core invariant:

> "For any swap, k = x \* y must never decrease."

```move
public fun amm_swap_a_integrity(pool: &mut Pool<T1, T2>, amount_in: u64) {
    cvlm_assume_msg(amount_in > 1000, b"Input > dust");
    cvlm_assume_msg(pool_fees(pool) < 1000, b"Reasonable fees");

    // Snapshot before
    let (a_before, b_before, _) = pool_balances(pool);
    let k_before = (a_before as u128) * (b_before as u128);

    // Execute swap
    let (_, _, _) = swap_a_harness(pool, amount_in);

    // Snapshot after
    let (a_after, b_after, _) = pool_balances(pool);
    let k_after = (a_after as u128) * (b_after as u128);

    // K never decreases (actually increases due to fees)
    cvlm_assert(k_after >= k_before);
}
```

This rule mathematically proves that no swap can drain value from liquidity providers.

---

## Putting It All Together

A production-grade spec combines all these techniques:

```move
module spec::production_rules {
    // === Ghost State ===
    public struct ProtocolGhost has copy, drop, store { ... }
    public native fun ghost(id: &ID): &mut ProtocolGhost;

    // === Invoker ===
    native fun invoke(target: Function, ...);

    // === Wrappers ===
    fun wrapper_deposit(...) { ... }
    fun wrapper_withdraw(...) { ... }
    fun wrapper_swap(...) { ... }

    // === Manifest ===
    public fun cvlm_manifest() {
        // Ghost
        shadow(b"ghost");

        // Invoker & targets
        invoker(b"invoke");
        target(@spec, b"rules", b"wrapper_deposit");
        target(@spec, b"rules", b"wrapper_withdraw");
        target(@spec, b"rules", b"wrapper_swap");

        // Rules
        rule(b"solvency_invariant");
        rule(b"no_dilution_invariant");
        rule(b"fee_bounds_check");
    }

    // === Parametric Invariant ===
    public fun solvency_invariant(..., target: Function) {
        // Assume valid start
        // Invoke any function
        // Assert still valid
    }
}
```

---

## When to Use Each Technique

| Technique               | Use Case                          |
| ----------------------- | --------------------------------- |
| **Simple Rule**         | Single function, single property  |
| **Inverse Rule**        | Verify abort conditions           |
| **Inductive Invariant** | System-wide safety properties     |
| **Parametric Rule**     | Same property, multiple functions |
| **Ghost State**         | Track data not stored on-chain    |
| **Summaries**           | Handle complex math/loops         |

---

## Key Takeaways

1. **Parametric rules scale** — One rule covers N functions
2. **Wrappers standardize** — Different signatures, same interface
3. **Ghost state reveals** — Hidden mutations are caught
4. **Combine techniques** — Real specs use all of the above

---

## What's Next?

This concludes the core techniques of formal verification in Move. You now have the tools to:

- Verify any DeFi protocol mathematically
- Catch bugs before they become $100M exploits
- Provide verification-backed security guarantees

The next step? Pick a real protocol and verify it.

---

**Previous: [← Part 3 - Invariants](03_invariants.md)**

---

_Questions or war stories? Share them on Twitter or the Certora Discord. Let's build a more secure DeFi ecosystem together._
