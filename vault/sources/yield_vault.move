module vault::vault {
    use sui::sui::SUI;
    use sui::coin::{Self, Coin, TreasuryCap};
    use sui::balance::{Self, Balance};
    use sui::object::{Self, UID};
    use sui::transfer;
    use sui::tx_context::{Self, TxContext};

    // --- Constants ---

    /// Virtual offset to prevent inflation attacks (1e9)
    const VIRTUAL_OFFSET: u64 = 1_000_000_000;
    /// 100% in Basis Points (10000 bps)
    const BPS_SCALE: u64 = 10000;
    /// Minimum liquidity required to prevent dust issues
    const MIN_LIQUIDITY: u64 = 1000;

    // --- Errors ---

    const EZeroAmount: u64 = 0;
    const EInsufficientBalance: u64 = 1;
    const EAmountTooLow: u64 = 2; // New error for min amount

    // --- Structs ---

    /// The One-Time Witness for the Vault LP Token
    public struct VAULT has drop {}

    /// Admin Capability (required for fees and yield)
    public struct AdminCap has key, store { id: UID }

    public struct Vault has key {
        id: UID,
        /// The underlying SUI assets
        total_sui: Balance<SUI>,
        /// The capability to mint/burn LP shares
        lp_treasury: TreasuryCap<VAULT>,
        /// Accumulated fees (separated from user funds)
        fees: Balance<SUI>,
        /// Withdrawal/Redeem fee in basis points (e.g., 50 = 0.5%)
        fee_bps: u64,
    }

    // --- Init ---

    fun init(witness: VAULT, ctx: &mut TxContext) {
        // Create the LP Token
        let (treasury, metadata) = coin::create_currency(
            witness, 9, b"vSUI", b"Vault SUI", b"Yield SUI", option::none(), ctx
        );
        transfer::public_freeze_object(metadata);

        // Send AdminCap to deployer
        transfer::public_transfer(AdminCap { id: object::new(ctx) }, tx_context::sender(ctx));

        // Share the Vault
        let vault = Vault {
            id: object::new(ctx),
            total_sui: balance::zero(),
            lp_treasury: treasury,
            fees: balance::zero(),
            fee_bps: 100, // Default 1%
        };
        transfer::share_object(vault);
    }

    // --- Core Logic ---

    /// Deposit SUI -> Get LP Shares
    /// Uses the standard exchange rate formula.
    public fun deposit(
        vault: &mut Vault, 
        payment: Coin<SUI>, 
        ctx: &mut TxContext
    ): Coin<VAULT> {
        let amount = coin::value(&payment);
        assert!(amount >= MIN_LIQUIDITY, EAmountTooLow);

        let total_assets = balance::value(&vault.total_sui);
        let total_supply = coin::total_supply(&vault.lp_treasury);

        // Formula: (amount * (supply + offset)) / (assets + offset)
        let shares_to_mint = mul_div(
            amount, 
            total_supply + VIRTUAL_OFFSET, 
            total_assets + VIRTUAL_OFFSET
        );

        assert!(shares_to_mint > 0, EZeroAmount);

        balance::join(&mut vault.total_sui, coin::into_balance(payment));
        coin::mint(&mut vault.lp_treasury, shares_to_mint, ctx)
    }

    /// Redeem LP Shares -> Get SUI (minus fee)
    public fun redeem(
        vault: &mut Vault, 
        shares: Coin<VAULT>, 
        ctx: &mut TxContext
    ): Coin<SUI> {
        let shares_val = coin::value(&shares);
        assert!(shares_val > 0, EZeroAmount);

        let total_assets = balance::value(&vault.total_sui);//;sui 
        let total_supply = coin::total_supply(&vault.lp_treasury); //;shares

        // Formula: (shares * (assets + offset)) / (supply + offset)
        // Round DOWN to favor the vault/protocol
        let gross_assets = mul_div(
            shares_val, 
            total_assets + VIRTUAL_OFFSET, 
            total_supply + VIRTUAL_OFFSET
        );

        // Calculate Fee
        let fee_amt = mul_div_up(gross_assets, vault.fee_bps, BPS_SCALE);
        let net_assets = gross_assets - fee_amt;

        assert!(net_assets >= MIN_LIQUIDITY, EAmountTooLow);

        // Burn shares
        coin::burn(&mut vault.lp_treasury, shares);

        // Take Fee
        if (fee_amt > 0) {
            let fee_bal = balance::split(&mut vault.total_sui, fee_amt);
            balance::join(&mut vault.fees, fee_bal);
        };

        // Return Net Assets
        coin::take(&mut vault.total_sui, net_assets, ctx)
    }

    // --- Admin Functions ---

    /// Deposit rewards/yield into the vault without minting new shares.
    /// Only Admin can do this to prevent random users from messing with the ratio unexpectedly,
    /// though in some designs this is public (permissionless rewards).
    #[allow(lint(public_entry))]
    public entry fun deposit_yield(
        _: &AdminCap, 
        vault: &mut Vault, 
        reward: Coin<SUI>
    ) {
        balance::join(&mut vault.total_sui, coin::into_balance(reward));
    }

    /// Withdraw accumulated fees
    #[allow(lint(public_entry))]
    public entry fun claim_fees(
        _: &AdminCap, 
        vault: &mut Vault, 
        ctx: &mut TxContext
    ) {
        let amount = balance::value(&vault.fees);
        if (amount > 0) {
            let fees = coin::take(&mut vault.fees, amount, ctx);
            transfer::public_transfer(fees, tx_context::sender(ctx));
        }
    }

    // --- View Functions (For Prover & Frontend) ---

    public fun total_assets(vault: &Vault): u64 {
        balance::value(&vault.total_sui)
    }

    public fun total_shares(vault: &Vault): u64 {
        coin::total_supply(&vault.lp_treasury)
    }

    public fun get_fee_bps(vault: &Vault): u64 {
        vault.fee_bps
    }

    // --- Math Helpers ---

    fun mul_div(a: u64, b: u64, c: u64): u64 {
        (((a as u128) * (b as u128)) / (c as u128)) as u64
    }

    fun mul_div_up(a: u64, b: u64, c: u64): u64 {
        let val = (a as u128) * (b as u128);
        let div = (c as u128);
        if (val % div == 0) (val / div) as u64 else ((val / div) + 1) as u64
    }
}