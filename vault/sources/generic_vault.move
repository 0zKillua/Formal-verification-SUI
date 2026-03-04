module vault::generic_vault {
    use sui::coin::{Self, Coin, TreasuryCap};
    use sui::balance::{Self, Balance};
    use sui::event;

    // --- Constants ---
    const VIRTUAL_OFFSET: u64 = 1_000_000_000;
    const BPS_SCALE: u64 = 10000;

    // --- Errors ---
    const EZeroAmount: u64 = 0;
    const EOutputLessThanMin: u64 = 1;

    const ENoSharesMinted: u64 = 3; // Added this

    // --- Structs ---

    /// One-Time Witness for the specific Vault LP (If you want unique Tickers per Vault, 
    /// you usually need a unique OTW per deployment or a generic Factory pattern. 
    /// For this example, we assume one specific LP token for a specific Vault).
    public struct GENERIC_VAULT has drop {}

    public struct AdminCap has key, store { id: UID }

    /// The Vault now accepts a generic type <T>
    public struct Vault<phantom T> has key {
        id: UID,
        assets: Balance<T>,
        /// The LP Token generic matches the Vault's asset generic for clarity, 
        /// OR you use a specific LP struct. Here we use a dedicated LP Struct.
        lp_treasury: TreasuryCap<GENERIC_VAULT>, 
        fees: Balance<T>,
        withdraw_fee_bps: u64,
    }

    // --- Events ---
    public struct DepositEvent has copy, drop {
        depositor: address,
        assets_in: u64,
        shares_out: u64,
    }

    public struct WithdrawEvent has copy, drop {
        withdrawer: address,
        shares_burned: u64,
        assets_out: u64,
        fee_taken: u64,
    }

    // --- Init ---
   // --- Init ---

    fun init(witness: GENERIC_VAULT, ctx: &mut TxContext) {
        // 1. Create the LP Token
        let (treasury, metadata) = coin::create_currency(
            witness, 
            9, 
            b"vTOKEN", 
            b"Vault LP", 
            b"Yield Vault", 
            option::none(), 
            ctx
        );
        
        // 2. Publish Metadata
        transfer::public_freeze_object(metadata);

        // 3. Send AdminCap to deployer
        transfer::public_transfer(AdminCap { id: object::new(ctx) }, tx_context::sender(ctx));

        // FIX: Send the TreasuryCap to the deployer.
        // You will use this in the next step to create the vault.
        transfer::public_transfer(treasury, tx_context::sender(ctx));
    }

    // --- Setup Function (Call this after deployment) ---

    /// Consumes the TreasuryCap to create the shared Vault object for a specific asset T.
    public fun create_vault<T>(
        treasury: TreasuryCap<GENERIC_VAULT>, 
        ctx: &mut TxContext
    ) {
        let vault = Vault<T> {
            id: object::new(ctx),
            assets: balance::zero(),
            lp_treasury: treasury, // The TreasuryCap is now safely stored here
            fees: balance::zero(),
            withdraw_fee_bps: 100,
        };
        transfer::share_object(vault);
    }
    // --- Core Logic (Balance Based - Composability Layer) ---

    /// Public function accessible by other Move modules.
    /// Returns Balance<GENERIC_VAULT> (The LP tokens).
    public fun deposit<T>(
        vault: &mut Vault<T>, 
        payment: Balance<T>, 
        min_shares_out: u64,
        ctx: &mut TxContext
    ): Balance<GENERIC_VAULT> {
        let payment_val = balance::value(&payment);
        assert!(payment_val > 0, EZeroAmount);

        let total_assets = balance::value(&vault.assets);
        let total_supply = coin::total_supply(&vault.lp_treasury);

        // Inflation Attack Mitigation
        let shares_to_mint = mul_div(
            payment_val, 
            total_supply + VIRTUAL_OFFSET, 
            total_assets + VIRTUAL_OFFSET
        );

        assert!(shares_to_mint > 0, ENoSharesMinted); // Critical Safety Check
        assert!(shares_to_mint >= min_shares_out, EOutputLessThanMin);

        balance::join(&mut vault.assets, payment);
        
        let minted_balance = coin::mint_balance(&mut vault.lp_treasury, shares_to_mint);

        event::emit(DepositEvent {
            depositor: tx_context::sender(ctx),
            assets_in: payment_val,
            shares_out: shares_to_mint,
        });

        minted_balance
    }

    /// Deposit Yield (The "Harvest" function)
    /// Increases the Total Assets without minting new shares.
    /// This effectively raises the price of all existing LP shares.
    public fun deposit_yield<T>(vault: &mut Vault<T>, reward: Coin<T>) {
        balance::join(&mut vault.assets, coin::into_balance(reward));
        // No new shares are minted. 
        // Result: (Assets / Supply) ratio increases immediately.
    }

    public fun withdraw<T>(
        vault: &mut Vault<T>, 
        shares: Balance<GENERIC_VAULT>, 
        min_assets_out: u64,
        ctx: &mut TxContext
    ): Balance<T> {
        let shares_val = balance::value(&shares);
        assert!(shares_val > 0, EZeroAmount);

        let total_assets = balance::value(&vault.assets);
        let total_supply = coin::total_supply(&vault.lp_treasury);

        let gross_assets = mul_div(
            shares_val, 
            total_assets + VIRTUAL_OFFSET, 
            total_supply + VIRTUAL_OFFSET
        );

        let fee_amt = mul_div_up(gross_assets, vault.withdraw_fee_bps, BPS_SCALE);
        let net_assets = gross_assets - fee_amt;

        assert!(net_assets >= min_assets_out, EOutputLessThanMin);

        // Burn shares via Supply (Balance API)
        let supply_mut = coin::supply_mut(&mut vault.lp_treasury);
        balance::decrease_supply(supply_mut, shares);

        if (fee_amt > 0) {
            let fee_bal = balance::split(&mut vault.assets, fee_amt);
            balance::join(&mut vault.fees, fee_bal);
        };

        let payout = balance::split(&mut vault.assets, net_assets);

        event::emit(WithdrawEvent {
            withdrawer: tx_context::sender(ctx),
            shares_burned: shares_val,
            assets_out: net_assets,
            fee_taken: fee_amt,
        });

        payout
    }

    // --- Entry Wrappers (User Interaction Layer) ---

    public fun deposit_entry<T>(
        vault: &mut Vault<T>, 
        payment: Coin<T>, 
        min_shares_out: u64, 
        ctx: &mut TxContext
    ) {
        let balance_in = coin::into_balance(payment);
        let shares_balance = deposit(vault, balance_in, min_shares_out, ctx);
        let shares_coin = coin::from_balance(shares_balance, ctx);
        transfer::public_transfer(shares_coin, tx_context::sender(ctx));
    }

    public fun withdraw_entry<T>(
        vault: &mut Vault<T>, 
        shares: Coin<GENERIC_VAULT>, 
        min_assets_out: u64, 
        ctx: &mut TxContext
    ) {
        let shares_balance = coin::into_balance(shares);
        let asset_balance = withdraw(vault, shares_balance, min_assets_out, ctx);
        let asset_coin = coin::from_balance(asset_balance, ctx);
        transfer::public_transfer(asset_coin, tx_context::sender(ctx));
    }

    // --- View Functions (Crucial for Frontend) ---
    // These allow the UI to calculate exchange rates without spending gas

    public fun total_assets<T>(vault: &Vault<T>): u64 {
        balance::value(&vault.assets)
    }

    public fun total_supply<T>(vault: &Vault<T>): u64 {
        coin::total_supply(&vault.lp_treasury)
    }

    public fun preview_deposit<T>(vault: &Vault<T>, assets: u64): u64 {
        mul_div(
            assets, 
            total_supply(vault) + VIRTUAL_OFFSET, 
            total_assets(vault) + VIRTUAL_OFFSET
        )
    }

    // --- Math Helpers (Unchanged) ---
    fun mul_div(a: u64, b: u64, c: u64): u64 {
        (((a as u128) * (b as u128)) / (c as u128)) as u64
    }

    fun mul_div_up(a: u64, b: u64, c: u64): u64 {
        let val = (a as u128) * (b as u128);
        let div = (c as u128);
        if (val % div == 0) (val / div) as u64 else ((val / div) + 1) as u64
    }

#[test_only]
public fun get_otw_for_testing(): GENERIC_VAULT {
    GENERIC_VAULT {}
}

#[test_only]
public fun test_init(ctx: &mut TxContext) {
    init(GENERIC_VAULT {}, ctx)
}

}