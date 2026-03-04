# Part 1: Why Formal Verification Matters for Move

_Testing tells you what's wrong. Formal verification proves what's right._

---

## The $100M Problem

In 2024 alone, over $1.8 billion was lost to smart contract exploits. The pattern is always the same: audited code, extensive test suites, and still—a single edge case that no one considered.

**Testing** can only explore the paths you think of.  
**Formal verification** explores _every possible path_.

This isn't theoretical. It's the difference between "we tested 1000 scenarios" and "we mathematically proved this holds for all 2^256 possible inputs."

---

## What is Formal Verification?

Formal verification (FV) uses mathematical proofs to verify that code behaves correctly under **all possible conditions**. Instead of running your code with specific inputs, FV reasons about it symbolically.

Think of it like this:

| Approach                | Coverage       | Confidence                           |
| ----------------------- | -------------- | ------------------------------------ |
| **Unit Tests**          | Specific cases | "These 47 cases pass"                |
| **Fuzz Testing**        | Random cases   | "1M random inputs didn't break it"   |
| **Formal Verification** | All cases      | "Mathematically impossible to break" |

---

## Why Move + Certora?

Move was explicitly designed for smart contracts, with formal verification built into the language DNA from day one. Unlike other languages where FV is an afterthought, Move's bytecode verifier and formal semantics make it uniquely suited for mathematical proofs.

**The Move Advantage:**

- **Native FV Support:** You write specifications in **Move itself**, not a separate language like CVL (used for Solidity).
- **Simplicity:** The language is stripped of complex, hard-to-verify features like dynamic dispatch or reentrancy.
- **Resource Safety:** Linear types ensure assets can't be copied or dropped accidentally.

**Certora Prover** takes your Move implementation and your Move-based specifications, translates them into mathematical constraints, and uses SMT solvers to prove they match.

The killer combination:

- **Move's design** makes code inherently easier to verify
- **Certora's prover** allows you to write specs in the same language you code in

---

## A Taste of What's Possible

Here's a property you might want to prove for a DeFi vault:

> "If a user deposits X tokens, the vault balance always increases by exactly X."

In formal verification, we express this as a **rule**:

```move
public fun deposit_integrity(vault: &mut Vault, amount: u64) {
    // Capture state BEFORE
    let balance_before = vault.get_balance();

    // Execute the function
    deposit_harness(vault, amount);

    // Capture state AFTER
    let balance_after = vault.get_balance();

    // PROVE this holds for ALL possible amounts
    cvlm_assert(balance_after == balance_before + amount);
}
```

When you run this through Certora, it doesn't test with specific values. It proves this holds for _every valid `amount`_—from 0 to `u64::MAX`.

If it finds even one value where this fails, you get:

1. The exact input that breaks it
2. The execution trace showing how
3. The root cause in your code

---

## The Three Pillars of Secure DeFi

Through my work verifying DeFi protocols, I've identified three properties that every project must prove:

### 1. **Integrity** (Correctness)

> "Does this function do exactly what it claims?"

For a `deposit`, this means the right number of shares are minted. For a `swap`, the correct output is calculated.

### 2. **Solvency** (Safety)

> "Can users always withdraw their funds?"

This is the "last man standing" check. If everyone redeems simultaneously, does the contract have enough assets? This catches inflation attacks, rounding exploits, and accounting bugs.

### 3. **Monotonicity** (Fairness)

> "Does this action harm existing users?"

A deposit should never decrease the share price for existing LPs. A swap should never decrease the AMM's `k` value.

---

## The Verification Workflow

Here's how I approach a new protocol:

```
┌─────────────────┐
│  Read the Code  │
└────────┬────────┘
         ▼
┌─────────────────┐
│ Identify State  │  What variables matter?
└────────┬────────┘
         ▼
┌─────────────────┐
│ Define Invariants│  What must ALWAYS be true?
└────────┬────────┘
         ▼
┌─────────────────┐
│  Write Rules    │  Express properties in CVL
└────────┬────────┘
         ▼
┌─────────────────┐
│   Run Prover    │  Let the math do its work
└────────┬────────┘
         ▼
┌─────────────────┐
│ Analyze Results │  Counterexample or proof?
└─────────────────┘
```

---

## What You'll Learn in This Series

By the end of this series, you'll be able to:

- ✅ Set up Certora Prover for Move projects
- ✅ Write integrity rules that catch accounting bugs
- ✅ Prove solvency invariants using induction
- ✅ Use parametric rules to verify entire contracts at once
- ✅ Track hidden state with ghost variables
- ✅ Apply these techniques to real DeFi protocols

---

## Prerequisites

Before diving in, you should:

1. **Know Move basics** — structs, functions, abilities
2. **Understand DeFi primitives** — vaults, LP tokens, AMMs
3. **Have Certora access** — [Sign up here](https://www.certora.com/)

---

## Coming Up Next

In **Part 2**, we'll write our first verification rule from scratch. We'll take a simple vault contract and prove that deposits work correctly—catching a bug along the way.

The concepts might seem abstract now, but by the end of Part 2, you'll have written real specs that prove real properties.

---

---

**Next: [Part 2 - Your First Verification Rule →](02_first_rule.md)**
