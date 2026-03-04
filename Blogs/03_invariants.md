# Part 3: Invariants and Inductive Proofs

_The secret weapon that catches bugs testing never finds_

---

## The Limitation of Transition Rules

In Part 2, we verified that individual functions work correctly. But here's the problem:

**Verifying functions in isolation doesn't guarantee system safety.**

Consider a vault where:

- `deposit()` correctly adds shares ✅
- `withdraw()` correctly removes shares ✅
- But somehow, the vault ends up with more shares than assets 💥

How? Maybe there's a hidden admin function. Maybe arithmetic rounds in an unexpected direction. Maybe state changes interleave in ways you didn't anticipate.

**Invariants** solve this. Instead of asking "does this function work?", we ask:

> "What property must ALWAYS be true, regardless of how we got here?"

---

## The Solvency Invariant

For any financial vault, the most critical invariant is **solvency**:

> "The vault must always have enough assets to pay out all shares."

In a 1:1 vault (like our simple vault), this means:

```
total_assets >= total_shares
```

If this is ever false, users can't withdraw. Game over.

---

## Inductive Verification

To prove an invariant holds forever, we use **mathematical induction**:

1. **Base Case**: Prove the invariant holds at initialization
2. **Inductive Step**: Prove that _if_ the invariant holds before a transaction, it holds after

If both hold, the invariant is mathematically guaranteed for the lifetime of the contract.

```
       Base Case          Inductive Step
          │                     │
          ▼                     ▼
    ┌──────────┐          ┌──────────┐
    │  init()  │ ───────▶ │ State 1  │
    │invariant │          │invariant │
    │  holds   │          │  holds   │
    └──────────┘          └────┬─────┘
                               │
                    any function (deposit, withdraw)
                               │
                               ▼
                          ┌──────────┐
                          │ State 2  │
                          │invariant │
                          │  holds   │
                          └──────────┘
```

---

## Implementing the Inductive Step

Let's prove solvency is preserved across deposits. We use `cvlm_assume_msg` to establish preconditions:

```move
public fun solvency_preserved_deposit(vault: &mut Vault, amount: u64) {
    // ASSUME: Invariant holds BEFORE the transaction
    cvlm_assume_msg(
        vault.get_balance() >= vault.get_shares(),
        b"Precondition: Vault must be solvent"
    );

    // EXECUTE: Run the function
    deposit_harness(vault, amount);

    // ASSERT: Invariant still holds AFTER
    cvlm_assert(vault.get_balance() >= vault.get_shares());
}
```

**The key insight:**

`cvlm_assume(P)` tells the prover: "Only consider execution paths where P is true."

This isn't cheating—it's the inductive hypothesis. We're saying: "Given that the system was valid before, prove it's valid after."

---

## The Withdrawal Case

Withdrawals are trickier—they reduce both assets and shares. We need additional preconditions:

```move
public fun solvency_preserved_withdraw(vault: &mut Vault, shares: u64) {
    // Inductive hypothesis
    cvlm_assume_msg(
        vault.get_balance() >= vault.get_shares(),
        b"Precondition: Vault must be solvent"
    );

    // Validity constraint: can't withdraw more than exists
    cvlm_assume_msg(
        shares <= vault.get_shares(),
        b"Precondition: Valid withdrawal amount"
    );

    // Execute
    withdraw_harness(vault, shares);

    // Assert invariant preserved
    cvlm_assert(vault.get_balance() >= vault.get_shares());
}
```

Without the second assumption, the prover would explore impossible scenarios (withdrawing 1000 shares from a vault with 10) and report false violations.

---

## Why This Is Powerful

Consider what we've just proven:

```
For ALL possible vault states,
For ALL possible deposit amounts,
For ALL possible withdrawal amounts,
For ALL possible orderings of operations:

The vault will NEVER become insolvent.
```

No test suite can make this claim. We haven't tested a million scenarios—we've proven it for _uncountably infinite_ scenarios.

---

## The ERC-4626 Challenge

Real vaults aren't 1:1. They use complex formulas with virtual offsets to prevent inflation attacks:

```move
// Deposit formula (ERC-4626 style)
let shares_to_mint = mul_div(
    amount,
    total_supply + VIRTUAL_OFFSET,
    total_assets + VIRTUAL_OFFSET
);
```

The solvency invariant becomes more nuanced:

```move
public fun solvency_check(vault: &mut Vault) {
    let total_supply = vault.total_shares();
    let total_assets = vault.total_assets();

    // Calculate: if everyone redeems, can the vault pay?
    let offset = 1_000_000_000u128; // Virtual offset

    let numerator = (total_supply as u128) * ((total_assets as u128) + offset);
    let denominator = (total_supply as u128) + offset;
    let required_assets = (numerator / denominator) as u64;

    // The vault MUST have enough to pay everyone
    cvlm_assert(required_assets <= total_assets);
}
```

This formula mirrors the withdrawal calculation. If `required_assets > total_assets`, the last users can't withdraw. Our rule catches this before deployment.

---

## Share Price Monotonicity

Here's another invariant that catches dilution attacks:

> "A deposit must never decrease the share price."

If violated, new depositors steal value from existing LPs.

```move
// Share price = assets / shares
// After deposit: new_price >= old_price
// Which means: assets_after * shares_before >= assets_before * shares_after

public fun deposit_doesnt_dilute(vault: &mut Vault, amount: u64) {
    cvlm_assume_msg(amount >= 1000, b"Min deposit amount");

    let assets_before = vault.total_assets() + OFFSET;
    let shares_before = vault.total_shares() + OFFSET;

    deposit_harness(vault, amount);

    let assets_after = vault.total_assets() + OFFSET;
    let shares_after = vault.total_shares() + OFFSET;

    // Cross-multiply to avoid division
    cvlm_assert(
        (assets_after as u128) * (shares_before as u128) >=
        (assets_before as u128) * (shares_after as u128)
    );
}
```

We use `u128` arithmetic to prevent overflow, and cross-multiplication to avoid precision loss from division.

---

## The Complete Invariant Suite

A production vault should prove:

| Invariant               | What It Catches                  |
| ----------------------- | -------------------------------- |
| **Solvency**            | Insolvency from accounting bugs  |
| **No Dilution**         | Value theft from existing LPs    |
| **Fee Bounds**          | Fees never exceed principal      |
| **Supply Conservation** | Shares only change via mint/burn |

Each requires both a base case (initialization) and inductive step (per-function preservation).

---

## Key Takeaways

| Concept                  | Description                                    |
| ------------------------ | ---------------------------------------------- |
| **Invariant**            | Property that must ALWAYS be true              |
| **Base Case**            | Prove invariant holds at init                  |
| **Inductive Step**       | Prove invariant preserved by each function     |
| **cvlm_assume**          | Establish preconditions (inductive hypothesis) |
| **Cross-multiplication** | Avoid division precision loss                  |

---

## Coming Up Next

In **Part 4**, we'll unlock the most powerful technique: **parametric rules**. Instead of writing a rule for each function, we'll write _one rule that verifies all functions_.

We'll also explore **ghost state**—tracking variables that don't exist on-chain but are essential for verification.

---

**Previous: [← Part 2 - Your First Rule](02_first_rule.md)**  
**Next: [Part 4 - Advanced Techniques →](04_advanced_techniques.md)**
