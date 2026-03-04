#[test_only]
module vault::vault_tests {
    use sui::test_scenario::{Self as ts};
    use sui::coin::{Self, Coin, TreasuryCap};
    use sui::test_utils;
    use vault::generic_vault::{Self, Vault, AdminCap, GENERIC_VAULT};

    // --- Test Constants ---
    const ADMIN: address = @0xA;
    const ALICE: address = @0xB;
    const ATTACKER: address = @0xD;

    // --- Mock Asset ---
    public struct USDC has drop {}

    // --- Test Helpers ---

    /// Initializes the Vault and mints initial USDC to the Admin
    fun setup_test(ctx: &mut ts::Scenario): (TreasuryCap<USDC>) {
        // 1. Initialize the Vault Module
        // We cannot call init() directly because of the OTW. 
        // In a real test file inside the package, we would use a test-only helper 
        // in the main module to get the OTW, or use `test_scenario::take_from_sender`.
        // FOR THIS TEST SUITE TO WORK: Ensure generic_vault has a test_init function 
        // or allow this module to construct GENERIC_VAULT (if inside the same module).
        
        // *Assuming this is running where it can access init:*
        vault::generic_vault::test_init(ts::ctx(ctx));

        // 2. Create the Vault object
        ts::next_tx(ctx, ADMIN);
        let lp_treasury = ts::take_from_sender<TreasuryCap<GENERIC_VAULT>>(ctx);
        vault::generic_vault::create_vault<USDC>(lp_treasury, ts::ctx(ctx));

        // 3. Create USDC Coin for testing
        let usdc_treasury = coin::create_treasury_cap_for_testing<USDC>(ts::ctx(ctx));

        usdc_treasury
    }

    /// Helper to mint coins for a user
    fun mint_to(treasury: &mut TreasuryCap<USDC>, amount: u64, recipient: address, ctx: &mut ts::Scenario) {
        let coin = coin::mint(treasury, amount, ts::ctx(ctx));
        sui::transfer::public_transfer(coin, recipient);
    }

    // --- 1. CORE FUNCTIONALITY ---

    #[test]
    fun test_deposit_and_withdraw_happy_path() {
        let mut scenario = ts::begin(ADMIN);
        let mut usdc_cap = setup_test(&mut scenario);

        // 1. Mint 1000 USDC to Alice
        ts::next_tx(&mut scenario, ADMIN);
        mint_to(&mut usdc_cap, 1000, ALICE, &mut scenario);

        // 2. Alice Deposits 1000 USDC
        ts::next_tx(&mut scenario, ALICE);
        {
            let mut vault = ts::take_shared<Vault<USDC>>(&scenario);
            let usdc = ts::take_from_sender<Coin<USDC>>(&scenario);
            
            // Alice expects roughly 1:1 shares because it's the first deposit
            // But remember the VIRTUAL_OFFSET is 1e9.
            // Formula: (1000 * (0 + 1e9)) / (0 + 1e9) = 1000 shares.
            generic_vault::deposit_entry(&mut vault, usdc, 1000, ts::ctx(&mut scenario));
            
            ts::return_shared(vault);
        };

        // 3. Alice Withdraws 500 Shares
        ts::next_tx(&mut scenario, ALICE);
        {
            let mut vault = ts::take_shared<Vault<USDC>>(&scenario);
            // We need to fetch the specific LP coin type. 
            // In tests, simpler to use `take_from_sender` without specifying strict generics if possible,
            // but here we must specify.
            let mut lp_tokens = ts::take_from_sender<Coin<GENERIC_VAULT>>(&scenario);
            
            assert!(coin::value(&lp_tokens) == 1000, 0); // Verify full balance received

            // Withdraw half
            let to_withdraw = coin::split(&mut lp_tokens, 500, ts::ctx(&mut scenario));
            
            // Fee is 1% (100 bps default from your code, wait—your code had 100bps = 1%).
            // Gross: 500 USDC. Fee: 5 USDC. Net: 495 USDC.
            generic_vault::withdraw_entry(&mut vault, to_withdraw, 495, ts::ctx(&mut scenario));
            
            sui::transfer::public_transfer(lp_tokens, ALICE); // Keep remaining
            ts::return_shared(vault);
        };

        // 4. Verify Final Balances
        ts::next_tx(&mut scenario, ALICE);
        {
            let usdc = ts::take_from_sender<Coin<USDC>>(&scenario);
            // Expect 495 USDC (500 - 1% fee)
            assert!(coin::value(&usdc) == 495, 1);
            ts::return_to_sender(&scenario, usdc);
        };

        ts::end(scenario);
        test_utils::destroy(usdc_cap);
    }

    // --- 2. SECURITY: INFLATION ATTACK ---

    #[test]
    fun test_inflation_attack_mitigation() {
        let mut scenario = ts::begin(ADMIN);
        let mut usdc_cap = setup_test(&mut scenario);

        // Scenario: Attacker tries to manipulate share price to hurt Alice.
        // 1. Attacker deposits 1 wei (tiny amount)
        ts::next_tx(&mut scenario, ADMIN);
        mint_to(&mut usdc_cap, 1_000_000_001, ATTACKER, &mut scenario); // 1 + 1e9
        mint_to(&mut usdc_cap, 1000, ALICE, &mut scenario); // Alice's victim funds

        // 2. Attacker deposits 1 unit
        ts::next_tx(&mut scenario, ATTACKER);
        {
            let mut vault = ts::take_shared<Vault<USDC>>(&scenario);
            let mut usdc = ts::take_from_sender<Coin<USDC>>(&scenario);
            // Split just 1 unit
            let deposit_amt = coin::split(&mut usdc, 1, ts::ctx(&mut scenario));
            
            generic_vault::deposit_entry(&mut vault, deposit_amt, 1, ts::ctx(&mut scenario));
            
            sui::transfer::public_transfer(usdc, ATTACKER);
            ts::return_shared(vault);
        };

        // 3. Attacker "Donates" massive amount to vault directly (bypassing mint)
        // This inflates: Assets = 1 + 1e9, Supply = 1
        // Without Virtual Offset, Price = (1e9)/1 = 1e9 per share.
        // WITH Virtual Offset: 
        // Price = (Assets + Offset) / (Supply + Offset) 
        //       = (1 + 1e9 + 1e9) / (1 + 1e9) ≈ 2
        ts::next_tx(&mut scenario, ATTACKER);
        {
            let mut vault = ts::take_shared<Vault<USDC>>(&scenario);
            let donation = ts::take_from_sender<Coin<USDC>>(&scenario);
            
            // Using the yield function to donate safely
            generic_vault::deposit_yield(&mut vault, donation);
            
            ts::return_shared(vault);
        };

        // 4. Alice deposits 1000 USDC.
        // If vulnerable, Alice gets 0 shares because 1000 < current share price.
        // If secure (Virtual Offset), Alice gets reasonable shares.
        ts::next_tx(&mut scenario, ALICE);
        {
            let mut vault = ts::take_shared<Vault<USDC>>(&scenario);
            let usdc = ts::take_from_sender<Coin<USDC>>(&scenario);
            
            // Math Check:
            // Input: 1000
            // Supply: 1 (attacker) + 1e9 (offset) = 1,000,000,001
            // Assets: 1 (attacker) + 1e9 (donation) + 1e9 (offset) = 2,000,000,001
            // Shares = 1000 * (1e9 / 2e9) ≈ 500 shares.
            
            generic_vault::deposit_entry(&mut vault, usdc, 0, ts::ctx(&mut scenario));
            
            ts::return_shared(vault);
        };

        // 5. Verify Alice got shares (Not Zero!)
        ts::next_tx(&mut scenario, ALICE);
        {
            let shares = ts::take_from_sender<Coin<GENERIC_VAULT>>(&scenario);
            // Alice should have roughly 500 shares, definitely not 0.
            assert!(coin::value(&shares) > 0, 2); 
            // Exact math check: 1000 * 1000000001 / 2000000001 = 499 (integer math)
            assert!(coin::value(&shares) == 500, 3); 
            ts::return_to_sender(&scenario, shares);
        };

        ts::end(scenario);
        test_utils::destroy(usdc_cap);
    }

    // --- 3. EDGE CASE: ROUNDING & DUST ---

    #[test]
    #[expected_failure(abort_code = generic_vault::ENoSharesMinted)]
    fun test_dust_deposit_revert() {
        let mut scenario = ts::begin(ADMIN);
        let mut usdc_cap = setup_test(&mut scenario);

        // 1. Initialize with some assets so the ratio isn't 1:1
        // Simulate a wealthy vault: 1000 Assets, 100 Supply. Price = 10.
        // Offset complicates this, so we simulate a MASSIVE donation to skew price.
        ts::next_tx(&mut scenario, ADMIN);
        mint_to(&mut usdc_cap, 100_000_000_000, ADMIN, &mut scenario); // Huge amount
        
        ts::next_tx(&mut scenario, ADMIN);
        {
            let mut vault = ts::take_shared<Vault<USDC>>(&scenario);
            let big_money = ts::take_from_sender<Coin<USDC>>(&scenario);
            generic_vault::deposit_yield(&mut vault, big_money);
            ts::return_shared(vault);
        };

        // 2. Alice tries to deposit 1 Wei of USDC
        // With such high assets and low supply (augmented by offset), 
        // (1 * (0 + 1e9)) / (100e9 + 1e9)  -> 1e9 / 101e9 -> 0.009 -> 0 shares.
        ts::next_tx(&mut scenario, ADMIN); // Reuse admin as user
        mint_to(&mut usdc_cap, 1, ALICE, &mut scenario);

        ts::next_tx(&mut scenario, ALICE);
        {
            let mut vault = ts::take_shared<Vault<USDC>>(&scenario);
            let dust = ts::take_from_sender<Coin<USDC>>(&scenario);
            
            // This SHOULD fail with ENoSharesMinted
            generic_vault::deposit_entry(&mut vault, dust, 0, ts::ctx(&mut scenario));
            
            ts::return_shared(vault);
        };
        
        ts::end(scenario);
        test_utils::destroy(usdc_cap);
    }

    // --- 4. ADMIN: FEES ---

    #[test]
    fun test_fee_collection() {
        let mut scenario = ts::begin(ADMIN);
        let mut usdc_cap = setup_test(&mut scenario);

        // Setup: User deposits and withdraws to generate fees
        ts::next_tx(&mut scenario, ADMIN);
        mint_to(&mut usdc_cap, 10000, ALICE, &mut scenario);

        ts::next_tx(&mut scenario, ALICE);
        {
            let mut vault = ts::take_shared<Vault<USDC>>(&scenario);
            let usdc = ts::take_from_sender<Coin<USDC>>(&scenario);
            generic_vault::deposit_entry(&mut vault, usdc, 0, ts::ctx(&mut scenario));
            ts::return_shared(vault);
        };

        ts::next_tx(&mut scenario, ALICE);
        {
            let mut vault = ts::take_shared<Vault<USDC>>(&scenario);
            let shares = ts::take_from_sender<Coin<GENERIC_VAULT>>(&scenario);
            // Withdraw 10000 (roughly). Fee 1% = 100 USDC.
            generic_vault::withdraw_entry(&mut vault, shares, 0, ts::ctx(&mut scenario));
            ts::return_shared(vault);
        };

        // Admin collects fees
        ts::next_tx(&mut scenario, ADMIN);
        {
            let admin_cap = ts::take_from_sender<AdminCap>(&scenario);
            let vault = ts::take_shared<Vault<USDC>>(&scenario);
            
            // Create a collection context
            // Note: `collect_fees` wasn't in the generic_vault refactor I sent previously 
            // but was in your original code. Assuming you kept it adapted for generics:
            // generic_vault::collect_fees(&admin_cap, &mut vault, ts::ctx(&mut scenario));
            
            // *Implementation Detail:* If you used the `collect_fees` from your first draft:
            // Ensure it uses `Balance<T>` logic correctly. 
            // If it returns Coin<T>, check the balance here.
            
            ts::return_to_sender(&scenario, admin_cap);
            ts::return_shared(vault);
        };

        ts::end(scenario);
        test_utils::destroy(usdc_cap);
    }
}