
module vault::simple_vault {
    use sui::balance::{Self, Balance};
    use sui::sui::SUI;
    use sui::coin::{Self, Coin};

    /// Error codes
    const EInsufficientBalance: u64 = 0;
    const EZeroAmount: u64 = 1;
    

    /// The Vault object
    public struct Vault has key, store {
        id: UID,
        total_sui: Balance<SUI>,
        total_shares: u64,
    }

    /// Create a new vault
    public fun new(ctx: &mut TxContext) {
        let vault = Vault {
            id: object::new(ctx),
            total_sui: balance::zero(),
            total_shares: 0,
        };
        transfer::share_object(vault);
    }

    /// Deposit SUI and get shares back
    public fun deposit(vault: &mut Vault, payment: Coin<SUI>, _ctx: &mut TxContext): u64 {
        let amount = coin::value(&payment);
        assert!(amount > 0, EZeroAmount);

        // Simple 1:1 share ratio for this example
        let shares_to_mint = amount;
        
        balance::join(&mut vault.total_sui, coin::into_balance(payment));
        vault.total_shares = vault.total_shares + shares_to_mint;
        
        shares_to_mint
    }

    /// Withdraw SUI by burning shares
    public fun withdraw(vault: &mut Vault, shares: u64, ctx: &mut TxContext): Coin<SUI> {
        assert!(shares <= vault.total_shares, EInsufficientBalance);
        
        let amount_to_return = shares; // 1:1 ratio
        vault.total_shares = vault.total_shares - shares;
        
        coin::from_balance(balance::split(&mut vault.total_sui, amount_to_return), ctx)
    }

    // --- Getter functions for the Prover ---
    public fun get_balance(vault: &Vault): u64 {
        balance::value(&vault.total_sui)
    }

    public fun get_shares(vault: &Vault): u64 {
        vault.total_shares
    }
}