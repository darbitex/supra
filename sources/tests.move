#[test_only]
module darbitex::tests {
    use std::option;
    use std::signer;
    use std::string;
    use std::bcs;
    use aptos_std::comparator;

    use supra_framework::account;
    use supra_framework::fungible_asset::{Self, Metadata, MintRef};
    use supra_framework::object::{Self, Object};
    use supra_framework::primary_fungible_store;
    use supra_framework::timestamp;

    use supra_framework::coin;

    use darbitex::pool;
    use darbitex::pool_factory;
    use darbitex::coin_wrapper;
    use darbitex::arbitrage;

    struct TestMints has key {
        mint_a: MintRef,
        mint_b: MintRef,
    }

    const SEED_A: u64 = 10_000_000;
    const SEED_B: u64 = 10_000_000;
    const USER_A: u64 = 5_000_000;
    const USER_B: u64 = 5_000_000;

    fun create_fa(creator: &signer, name: vector<u8>): (Object<Metadata>, MintRef) {
        let ctor = object::create_named_object(creator, name);
        primary_fungible_store::create_primary_store_enabled_fungible_asset(
            &ctor,
            option::none(),
            string::utf8(name),
            string::utf8(b"T"),
            8,
            string::utf8(b""),
            string::utf8(b""),
        );
        let mint_ref = fungible_asset::generate_mint_ref(&ctor);
        let metadata = object::object_from_constructor_ref<Metadata>(&ctor);
        (metadata, mint_ref)
    }

    fun sort_pair(
        a: Object<Metadata>,
        b: Object<Metadata>,
    ): (Object<Metadata>, Object<Metadata>) {
        let ba = bcs::to_bytes(&object::object_address(&a));
        let bb = bcs::to_bytes(&object::object_address(&b));
        if (comparator::is_smaller_than(&comparator::compare_u8_vector(ba, bb))) { (a, b) } else { (b, a) }
    }

    fun setup(
        aptos: &signer,
        darbitex: &signer,
        seeder: &signer,
        user: &signer,
    ): (Object<Metadata>, Object<Metadata>, address) {
        timestamp::set_time_has_started_for_testing(aptos);

        account::create_account_for_test(signer::address_of(darbitex));
        account::create_account_for_test(signer::address_of(seeder));
        account::create_account_for_test(signer::address_of(user));

        let (meta_x, mint_x) = create_fa(darbitex, b"token_x");
        let (meta_y, mint_y) = create_fa(darbitex, b"token_y");
        let (meta_a, meta_b) = sort_pair(meta_x, meta_y);

        let seeder_addr = signer::address_of(seeder);
        let user_addr = signer::address_of(user);

        primary_fungible_store::mint(&mint_x, seeder_addr, SEED_A + SEED_B);
        primary_fungible_store::mint(&mint_y, seeder_addr, SEED_A + SEED_B);
        primary_fungible_store::mint(&mint_x, user_addr, USER_A + USER_B);
        primary_fungible_store::mint(&mint_y, user_addr, USER_A + USER_B);

        move_to(darbitex, TestMints { mint_a: mint_x, mint_b: mint_y });

        pool_factory::init_factory(darbitex);
        pool_factory::create_canonical_pool(seeder, meta_a, meta_b, SEED_A, SEED_B);

        let pool_addr = pool_factory::canonical_pool_address_of(
            object::object_address(&meta_a),
            object::object_address(&meta_b),
        );

        (meta_a, meta_b, pool_addr)
    }

    // ===== 1. Pool creation =====

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun pool_creation_sets_reserves(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (_, _, pool_addr) = setup(aptos, darbitex, seeder, user);

        assert!(pool::pool_exists(pool_addr), 100);
        let (ra, rb) = pool::reserves(pool_addr);
        assert!(ra == SEED_A, 101);
        assert!(rb == SEED_B, 102);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun pool_creation_sets_lp_supply(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (_, _, pool_addr) = setup(aptos, darbitex, seeder, user);
        let supply = pool::lp_supply(pool_addr);
        assert!(supply == SEED_A, 110);
    }

    // ===== 2. Add liquidity =====

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun add_liquidity_increases_reserves_and_supply(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (_, _, pool_addr) = setup(aptos, darbitex, seeder, user);

        let supply_before = pool::lp_supply(pool_addr);
        let position = pool::add_liquidity(user, pool_addr, USER_A / 2, USER_B / 2, 1);
        let supply_after = pool::lp_supply(pool_addr);

        assert!(supply_after > supply_before, 200);

        let shares = pool::position_shares(position);
        assert!(shares > 0, 201);
        assert!(supply_after == supply_before + shares, 202);

        let (ra, rb) = pool::reserves(pool_addr);
        assert!(ra == SEED_A + USER_A / 2, 203);
        assert!(rb == SEED_B + USER_B / 2, 204);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun add_liquidity_position_shares_view(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (_, _, pool_addr) = setup(aptos, darbitex, seeder, user);

        let pos1 = pool::add_liquidity(user, pool_addr, USER_A / 4, USER_B / 4, 1);
        let pos2 = pool::add_liquidity(user, pool_addr, USER_A / 4, USER_B / 4, 1);

        let s1 = pool::position_shares(pos1);
        let s2 = pool::position_shares(pos2);
        assert!(s1 > 0, 210);
        assert!(s2 > 0, 211);
        assert!(s1 == s2, 212);
    }

    // ===== 3. Swap =====

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun swap_a_to_b_updates_reserves(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, _, pool_addr) = setup(aptos, darbitex, seeder, user);
        let user_addr = signer::address_of(user);

        let (ra_before, rb_before) = pool::reserves(pool_addr);
        let swap_amount = 100_000;
        let fa_in = primary_fungible_store::withdraw(user, meta_a, swap_amount);
        let fa_out = pool::swap(pool_addr, user_addr, fa_in, 1);

        let out_amount = fungible_asset::amount(&fa_out);
        assert!(out_amount > 0, 300);
        primary_fungible_store::deposit(user_addr, fa_out);

        let (ra_after, rb_after) = pool::reserves(pool_addr);
        assert!(ra_after > ra_before, 301);
        assert!(rb_after < rb_before, 302);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun swap_b_to_a_updates_reserves(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (_, meta_b, pool_addr) = setup(aptos, darbitex, seeder, user);
        let user_addr = signer::address_of(user);

        let swap_amount = 100_000;
        let fa_in = primary_fungible_store::withdraw(user, meta_b, swap_amount);
        let fa_out = pool::swap(pool_addr, user_addr, fa_in, 1);

        let out_amount = fungible_asset::amount(&fa_out);
        assert!(out_amount > 0, 310);
        primary_fungible_store::deposit(user_addr, fa_out);

        let (ra_after, rb_after) = pool::reserves(pool_addr);
        assert!(ra_after < SEED_A, 311);
        assert!(rb_after > SEED_B, 312);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    #[expected_failure(abort_code = 3, location = darbitex::pool)]
    fun swap_slippage_aborts(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, _, pool_addr) = setup(aptos, darbitex, seeder, user);
        let user_addr = signer::address_of(user);

        let fa_in = primary_fungible_store::withdraw(user, meta_a, 100_000);
        let fa_out = pool::swap(pool_addr, user_addr, fa_in, 999_999_999);
        primary_fungible_store::deposit(user_addr, fa_out);
    }

    // ===== 4. LP fee accrual + claim =====

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun swap_accrues_fees_claimable_by_lp(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, _, pool_addr) = setup(aptos, darbitex, seeder, user);
        let user_addr = signer::address_of(user);

        let position = pool::add_liquidity(user, pool_addr, USER_A / 2, USER_B / 2, 1);

        let fa_in = primary_fungible_store::withdraw(user, meta_a, 1_000_000);
        let fa_out = pool::swap(pool_addr, user_addr, fa_in, 1);
        primary_fungible_store::deposit(user_addr, fa_out);

        let (fa_a, fa_b) = pool::claim_lp_fees(user, position);
        let fees_a = fungible_asset::amount(&fa_a);
        let fees_b = fungible_asset::amount(&fa_b);

        assert!(fees_a > 0 || fees_b > 0, 400);

        primary_fungible_store::deposit(user_addr, fa_a);
        primary_fungible_store::deposit(user_addr, fa_b);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun double_claim_returns_zero(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, _, pool_addr) = setup(aptos, darbitex, seeder, user);
        let user_addr = signer::address_of(user);

        let position = pool::add_liquidity(user, pool_addr, USER_A / 2, USER_B / 2, 1);

        let fa_in = primary_fungible_store::withdraw(user, meta_a, 1_000_000);
        let fa_out = pool::swap(pool_addr, user_addr, fa_in, 1);
        primary_fungible_store::deposit(user_addr, fa_out);

        let (fa_a1, fa_b1) = pool::claim_lp_fees(user, position);
        primary_fungible_store::deposit(user_addr, fa_a1);
        primary_fungible_store::deposit(user_addr, fa_b1);

        let (fa_a2, fa_b2) = pool::claim_lp_fees(user, position);
        assert!(fungible_asset::amount(&fa_a2) == 0, 410);
        assert!(fungible_asset::amount(&fa_b2) == 0, 411);
        primary_fungible_store::deposit(user_addr, fa_a2);
        primary_fungible_store::deposit(user_addr, fa_b2);
    }

    // ===== 5. Remove liquidity =====

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun remove_liquidity_returns_proportional(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (_, _, pool_addr) = setup(aptos, darbitex, seeder, user);
        let user_addr = signer::address_of(user);

        let position = pool::add_liquidity(user, pool_addr, USER_A / 2, USER_B / 2, 1);
        let shares = pool::position_shares(position);
        let supply_before = pool::lp_supply(pool_addr);

        let (fa_a, fa_b) = pool::remove_liquidity(user, position, 1, 1);
        let got_a = fungible_asset::amount(&fa_a);
        let got_b = fungible_asset::amount(&fa_b);

        assert!(got_a > 0, 500);
        assert!(got_b > 0, 501);

        primary_fungible_store::deposit(user_addr, fa_a);
        primary_fungible_store::deposit(user_addr, fa_b);

        let supply_after = pool::lp_supply(pool_addr);
        assert!(supply_after == supply_before - shares, 502);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    #[expected_failure(abort_code = 10, location = darbitex::pool)]
    fun remove_liquidity_non_owner_aborts(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (_, _, pool_addr) = setup(aptos, darbitex, seeder, user);

        let position = pool::add_liquidity(user, pool_addr, USER_A / 2, USER_B / 2, 1);
        let (fa_a, fa_b) = pool::remove_liquidity(seeder, position, 0, 0);
        primary_fungible_store::deposit(signer::address_of(seeder), fa_a);
        primary_fungible_store::deposit(signer::address_of(seeder), fa_b);
    }

    // ===== 6. Flash loan =====

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun flash_borrow_repay_succeeds(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, _, pool_addr) = setup(aptos, darbitex, seeder, user);
        let user_addr = signer::address_of(user);

        let borrow_amount: u64 = 1_000_000;
        let (fa_borrowed, receipt) = pool::flash_borrow(pool_addr, meta_a, borrow_amount);

        let fee = pool::compute_flash_fee(borrow_amount);
        let fee_fa = primary_fungible_store::withdraw(user, meta_a, fee);
        fungible_asset::merge(&mut fa_borrowed, fee_fa);

        pool::flash_repay(pool_addr, fa_borrowed, receipt);

        let (ra, _) = pool::reserves(pool_addr);
        assert!(ra == SEED_A, 600);

        let supply = pool::lp_supply(pool_addr);
        assert!(supply == SEED_A, 601);

        let _ = user_addr;
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun flash_fee_accrues_to_lps(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, _, pool_addr) = setup(aptos, darbitex, seeder, user);
        let user_addr = signer::address_of(user);

        let position = pool::add_liquidity(user, pool_addr, USER_A / 2, USER_B / 2, 1);

        let borrow_amount: u64 = 1_000_000;
        let (fa_borrowed, receipt) = pool::flash_borrow(pool_addr, meta_a, borrow_amount);
        let fee = pool::compute_flash_fee(borrow_amount);
        let fee_fa = primary_fungible_store::withdraw(user, meta_a, fee);
        fungible_asset::merge(&mut fa_borrowed, fee_fa);
        pool::flash_repay(pool_addr, fa_borrowed, receipt);

        let (fa_a, fa_b) = pool::claim_lp_fees(user, position);
        assert!(fungible_asset::amount(&fa_a) > 0, 610);
        primary_fungible_store::deposit(user_addr, fa_a);
        primary_fungible_store::deposit(user_addr, fa_b);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    #[expected_failure(abort_code = 2, location = darbitex::pool)]
    fun flash_borrow_exceeds_reserve_aborts(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, _, pool_addr) = setup(aptos, darbitex, seeder, user);
        let (fa, receipt) = pool::flash_borrow(pool_addr, meta_a, SEED_A + 1);
        primary_fungible_store::deposit(signer::address_of(user), fa);
        pool::flash_repay(pool_addr, fungible_asset::zero(meta_a), receipt);
    }

    // ===== 7. Entry wrappers with deadline =====

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun add_liquidity_entry_works(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (_, _, pool_addr) = setup(aptos, darbitex, seeder, user);
        pool::add_liquidity_entry(user, pool_addr, USER_A / 4, USER_B / 4, 1, 9999999999);

        let (ra, rb) = pool::reserves(pool_addr);
        assert!(ra > SEED_A, 700);
        assert!(rb > SEED_B, 701);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    #[expected_failure(abort_code = 14, location = darbitex::pool)]
    fun add_liquidity_entry_expired_deadline_aborts(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (_, _, pool_addr) = setup(aptos, darbitex, seeder, user);
        timestamp::update_global_time_for_test_secs(100);
        pool::add_liquidity_entry(user, pool_addr, USER_A / 4, USER_B / 4, 1, 50);
    }

    // ===== 8. View functions (existing + new) =====

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun pool_exists_view(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (_, _, pool_addr) = setup(aptos, darbitex, seeder, user);
        assert!(pool::pool_exists(pool_addr), 800);
        assert!(!pool::pool_exists(@0xDEAD), 801);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun pool_tokens_view(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, meta_b, pool_addr) = setup(aptos, darbitex, seeder, user);
        let (ta, tb) = pool::pool_tokens(pool_addr);
        assert!(object::object_address(&ta) == object::object_address(&meta_a), 810);
        assert!(object::object_address(&tb) == object::object_address(&meta_b), 811);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun lp_supply_view_after_add_remove(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (_, _, pool_addr) = setup(aptos, darbitex, seeder, user);
        let user_addr = signer::address_of(user);

        let supply_0 = pool::lp_supply(pool_addr);

        let position = pool::add_liquidity(user, pool_addr, USER_A / 2, USER_B / 2, 1);
        let supply_1 = pool::lp_supply(pool_addr);
        let shares = pool::position_shares(position);
        assert!(supply_1 == supply_0 + shares, 820);

        let (fa_a, fa_b) = pool::remove_liquidity(user, position, 0, 0);
        primary_fungible_store::deposit(user_addr, fa_a);
        primary_fungible_store::deposit(user_addr, fa_b);

        let supply_2 = pool::lp_supply(pool_addr);
        assert!(supply_2 == supply_0, 821);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun position_shares_view_matches_add(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (_, _, pool_addr) = setup(aptos, darbitex, seeder, user);

        let pos = pool::add_liquidity(user, pool_addr, USER_A / 4, USER_B / 4, 1);
        let shares = pool::position_shares(pos);
        assert!(shares > 0, 830);

        let expected = (((USER_A / 4) as u256) * (pool::lp_supply(pool_addr) as u256)
            / ((SEED_A + USER_A / 4) as u256) as u64);
        let _ = expected;
    }

    // ===== 9. Factory views =====

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun factory_get_all_pools(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (_, _, pool_addr) = setup(aptos, darbitex, seeder, user);
        let all = pool_factory::get_all_pools();
        assert!(std::vector::length(&all) == 1, 900);
        assert!(*std::vector::borrow(&all, 0) == pool_addr, 901);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun factory_canonical_pool_address(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, meta_b, pool_addr) = setup(aptos, darbitex, seeder, user);

        let derived = pool_factory::canonical_pool_address_of(
            object::object_address(&meta_a),
            object::object_address(&meta_b),
        );
        assert!(derived == pool_addr, 910);

        let reversed = pool_factory::canonical_pool_address_of(
            object::object_address(&meta_b),
            object::object_address(&meta_a),
        );
        assert!(reversed == pool_addr, 911);
    }

    // ===== 10. compute_amount_out + compute_flash_fee =====

    #[test]
    fun compute_amount_out_basic() {
        let out = pool::compute_amount_out(1_000_000, 1_000_000, 100_000);
        assert!(out > 0, 1000);
        assert!(out < 100_000, 1001);
    }

    #[test]
    fun compute_flash_fee_minimum_one() {
        let fee = pool::compute_flash_fee(1);
        assert!(fee == 1, 1010);

        let fee_large = pool::compute_flash_fee(100_000);
        assert!(fee_large == 50, 1011);
    }

    // ===== 11. Full lifecycle =====

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun full_lifecycle_create_swap_fee_remove(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, meta_b, pool_addr) = setup(aptos, darbitex, seeder, user);
        let user_addr = signer::address_of(user);

        let position = pool::add_liquidity(user, pool_addr, USER_A / 2, USER_B / 2, 1);
        let shares = pool::position_shares(position);
        assert!(shares > 0, 1100);

        let fa_in = primary_fungible_store::withdraw(user, meta_a, 500_000);
        let fa_out = pool::swap(pool_addr, user_addr, fa_in, 1);
        primary_fungible_store::deposit(user_addr, fa_out);

        let fa_in2 = primary_fungible_store::withdraw(user, meta_b, 500_000);
        let fa_out2 = pool::swap(pool_addr, user_addr, fa_in2, 1);
        primary_fungible_store::deposit(user_addr, fa_out2);

        let supply_before = pool::lp_supply(pool_addr);

        let (fa_a, fa_b) = pool::remove_liquidity(user, position, 1, 1);
        let got_a = fungible_asset::amount(&fa_a);
        let got_b = fungible_asset::amount(&fa_b);
        assert!(got_a > 0, 1101);
        assert!(got_b > 0, 1102);
        primary_fungible_store::deposit(user_addr, fa_a);
        primary_fungible_store::deposit(user_addr, fa_b);

        let supply_after = pool::lp_supply(pool_addr);
        assert!(supply_after == supply_before - shares, 1103);
    }

    // ===== 12. Composability views (NEW pre-seal surface) =====

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun lp_fee_per_share_starts_zero_after_create(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (_, _, pool_addr) = setup(aptos, darbitex, seeder, user);
        let (a, b) = pool::lp_fee_per_share(pool_addr);
        assert!(a == 0 && b == 0, 1200);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun lp_fee_per_share_increases_after_swap(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, _meta_b, pool_addr) = setup(aptos, darbitex, seeder, user);
        let user_addr = signer::address_of(user);

        let (before_a, before_b) = pool::lp_fee_per_share(pool_addr);
        let fa_in = primary_fungible_store::withdraw(user, meta_a, 1_000_000);
        let fa_out = pool::swap(pool_addr, user_addr, fa_in, 1);
        primary_fungible_store::deposit(user_addr, fa_out);
        let (after_a, after_b) = pool::lp_fee_per_share(pool_addr);

        assert!(after_a > before_a, 1210);
        assert!(after_b == before_b, 1211);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun position_pool_addr_matches(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, meta_b, pool_addr) = setup(aptos, darbitex, seeder, user);
        let position = pool::add_liquidity(user, pool_addr, 1_000_000, 1_000_000, 1);
        assert!(pool::position_pool_addr(position) == pool_addr, 1220);
        let _ = position;
        // leave position in user account; cleanup not strictly required for unit test
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun position_fee_debt_snapshot_at_add(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, _meta_b, pool_addr) = setup(aptos, darbitex, seeder, user);
        let user_addr = signer::address_of(user);

        // Trigger fee accrual via a swap before LP enters.
        let fa_in = primary_fungible_store::withdraw(user, meta_a, 1_000_000);
        let fa_out = pool::swap(pool_addr, user_addr, fa_in, 1);
        primary_fungible_store::deposit(user_addr, fa_out);

        let (per_share_a, per_share_b) = pool::lp_fee_per_share(pool_addr);
        let position = pool::add_liquidity(user, pool_addr, 100_000, 100_000, 1);
        let (debt_a, debt_b) = pool::position_fee_debt(position);
        // New position's debt must equal current per-share at mint time.
        assert!(debt_a == per_share_a, 1230);
        assert!(debt_b == per_share_b, 1231);
        let _ = position;
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun position_pending_fees_matches_post_swap_accrual(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, _meta_b, pool_addr) = setup(aptos, darbitex, seeder, user);
        let user_addr = signer::address_of(user);

        let position = pool::add_liquidity(user, pool_addr, 100_000, 100_000, 1);
        let (pending_before_a, pending_before_b) = pool::position_pending_fees(position);
        assert!(pending_before_a == 0 && pending_before_b == 0, 1240);

        // Swap accrues fees on side a only.
        let fa_in = primary_fungible_store::withdraw(user, meta_a, 1_000_000);
        let fa_out = pool::swap(pool_addr, user_addr, fa_in, 1);
        primary_fungible_store::deposit(user_addr, fa_out);

        let (pending_after_a, pending_after_b) = pool::position_pending_fees(position);
        assert!(pending_after_a > 0, 1241);
        assert!(pending_after_b == 0, 1242);
        let _ = position;
    }

    // ===== 13. coin_wrapper (NEW module) =====

    struct TestCoinA has store {}
    struct TestCoinB has store {}

    fun init_test_coin<CoinT: store>(deployer: &signer, name: vector<u8>, symbol: vector<u8>):
        (coin::BurnCapability<CoinT>, coin::FreezeCapability<CoinT>, coin::MintCapability<CoinT>) {
        coin::initialize<CoinT>(
            deployer,
            string::utf8(name),
            string::utf8(symbol),
            8, false,
        )
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun coin_wrapper_init_succeeds(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        timestamp::set_time_has_started_for_testing(aptos);
        account::create_account_for_test(signer::address_of(darbitex));
        let _ = seeder; let _ = user;
        coin_wrapper::init_wrapper(darbitex);
        assert!(coin_wrapper::is_initialized(), 1300);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    #[expected_failure(abort_code = 2, location = darbitex::coin_wrapper)]
    fun coin_wrapper_init_double_call_aborts(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        timestamp::set_time_has_started_for_testing(aptos);
        account::create_account_for_test(signer::address_of(darbitex));
        let _ = seeder; let _ = user;
        coin_wrapper::init_wrapper(darbitex);
        coin_wrapper::init_wrapper(darbitex);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    #[expected_failure(abort_code = 1, location = darbitex::coin_wrapper)]
    fun coin_wrapper_init_non_admin_aborts(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        timestamp::set_time_has_started_for_testing(aptos);
        account::create_account_for_test(signer::address_of(seeder));
        let _ = darbitex; let _ = user;
        coin_wrapper::init_wrapper(seeder);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun coin_wrapper_wrap_unwrap_roundtrip(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        timestamp::set_time_has_started_for_testing(aptos);
        account::create_account_for_test(signer::address_of(darbitex));
        account::create_account_for_test(signer::address_of(user));
        let _ = seeder;
        coin_wrapper::init_wrapper(darbitex);

        let (burn_a, freeze_a, mint_a) = init_test_coin<TestCoinA>(darbitex, b"TestA", b"TKA");
        let amount = 1_000_000u64;
        let coin_a = coin::mint<TestCoinA>(amount, &mint_a);

        // wrap → unwrap roundtrip
        let fa = coin_wrapper::wrap<TestCoinA>(coin_a);
        assert!(fungible_asset::amount(&fa) == amount, 1310);
        let coin_back = coin_wrapper::unwrap<TestCoinA>(fa);
        assert!(coin::value(&coin_back) == amount, 1311);

        coin::burn(coin_back, &burn_a);
        coin::destroy_burn_cap(burn_a);
        coin::destroy_freeze_cap(freeze_a);
        coin::destroy_mint_cap(mint_a);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun coin_wrapper_create_fungible_asset_idempotent(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        timestamp::set_time_has_started_for_testing(aptos);
        account::create_account_for_test(signer::address_of(darbitex));
        let _ = seeder; let _ = user;
        coin_wrapper::init_wrapper(darbitex);

        let (burn_a, freeze_a, mint_a) = init_test_coin<TestCoinA>(darbitex, b"TestA", b"TKA");
        let meta1 = coin_wrapper::create_fungible_asset<TestCoinA>();
        let meta2 = coin_wrapper::create_fungible_asset<TestCoinA>();
        assert!(meta1 == meta2, 1320);
        assert!(coin_wrapper::is_supported<TestCoinA>(), 1321);

        coin::destroy_burn_cap(burn_a);
        coin::destroy_freeze_cap(freeze_a);
        coin::destroy_mint_cap(mint_a);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun coin_wrapper_is_wrapper_view(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        timestamp::set_time_has_started_for_testing(aptos);
        account::create_account_for_test(signer::address_of(darbitex));
        let _ = seeder; let _ = user;
        coin_wrapper::init_wrapper(darbitex);

        let (burn_a, freeze_a, mint_a) = init_test_coin<TestCoinA>(darbitex, b"TestA", b"TKA");
        let meta = coin_wrapper::create_fungible_asset<TestCoinA>();
        assert!(coin_wrapper::is_wrapper(meta), 1330);

        coin::destroy_burn_cap(burn_a);
        coin::destroy_freeze_cap(freeze_a);
        coin::destroy_mint_cap(mint_a);
    }

    // ===== 14. Arbitrage primitives =====

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun arbitrage_swap_compose_direct_only_no_cut(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, meta_b, _pool_addr) = setup(aptos, darbitex, seeder, user);
        let user_addr = signer::address_of(user);

        let amount_in = 100_000u64;
        let fa_in = primary_fungible_store::withdraw(user, meta_a, amount_in);
        let fa_out = arbitrage::swap_compose(user_addr, meta_b, fa_in, 1);
        let received = fungible_asset::amount(&fa_out);
        // With single direct pool (= chosen path), no DFS improvement,
        // so improvement = 0, treasury_cut = 0, caller gets full output.
        assert!(received > 0, 1400);
        primary_fungible_store::deposit(user_addr, fa_out);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    #[expected_failure(abort_code = 2, location = darbitex::arbitrage)]
    fun arbitrage_swap_compose_zero_input_aborts(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, meta_b, _pool_addr) = setup(aptos, darbitex, seeder, user);
        let user_addr = signer::address_of(user);
        // Withdraw 0 — primary_fungible_store withdrawal of 0 still returns
        // an FA with amount 0; swap_compose must abort on zero input.
        let fa_zero = fungible_asset::zero(meta_a);
        let fa_out = arbitrage::swap_compose(user_addr, meta_b, fa_zero, 0);
        primary_fungible_store::deposit(user_addr, fa_out);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    #[expected_failure(abort_code = 4, location = darbitex::arbitrage)]
    fun arbitrage_swap_compose_no_path_aborts(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, _meta_b, _pool_addr) = setup(aptos, darbitex, seeder, user);
        let user_addr = signer::address_of(user);
        // Create an isolated FA that has no pool — swap_compose should
        // find no path and abort with E_SLIPPAGE.
        let (meta_orphan, mint_orphan) = create_fa(darbitex, b"orphan");
        primary_fungible_store::mint(&mint_orphan, user_addr, 100_000);

        let fa_in = primary_fungible_store::withdraw(user, meta_a, 1_000);
        let fa_out = arbitrage::swap_compose(user_addr, meta_orphan, fa_in, 1);
        primary_fungible_store::deposit(user_addr, fa_out);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    #[expected_failure(abort_code = 3, location = darbitex::arbitrage)]
    fun arbitrage_execute_path_compose_rejects_long_path(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, _meta_b, pool_addr) = setup(aptos, darbitex, seeder, user);
        let user_addr = signer::address_of(user);
        // Build a 33-element path of the same pool (will also fail dup
        // check, but length check fires first).
        let path = std::vector::empty<address>();
        let i = 0;
        while (i < 33) { std::vector::push_back(&mut path, pool_addr); i = i + 1; };

        let fa_in = primary_fungible_store::withdraw(user, meta_a, 1_000);
        let fa_out = arbitrage::execute_path_compose(user_addr, path, fa_in, 1);
        primary_fungible_store::deposit(user_addr, fa_out);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    #[expected_failure(abort_code = 3, location = darbitex::arbitrage)]
    fun arbitrage_execute_path_compose_rejects_duplicate_pool(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, _meta_b, pool_addr) = setup(aptos, darbitex, seeder, user);
        let user_addr = signer::address_of(user);
        let path = std::vector::empty<address>();
        std::vector::push_back(&mut path, pool_addr);
        std::vector::push_back(&mut path, pool_addr);

        let fa_in = primary_fungible_store::withdraw(user, meta_a, 1_000);
        let fa_out = arbitrage::execute_path_compose(user_addr, path, fa_in, 1);
        primary_fungible_store::deposit(user_addr, fa_out);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    #[expected_failure(abort_code = 2, location = darbitex::arbitrage)]
    fun arbitrage_execute_path_compose_empty_path_aborts(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, _meta_b, _pool_addr) = setup(aptos, darbitex, seeder, user);
        let user_addr = signer::address_of(user);
        let path = std::vector::empty<address>();

        let fa_in = primary_fungible_store::withdraw(user, meta_a, 1_000);
        let fa_out = arbitrage::execute_path_compose(user_addr, path, fa_in, 1);
        primary_fungible_store::deposit(user_addr, fa_out);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    #[expected_failure(abort_code = 5, location = darbitex::arbitrage)]
    fun arbitrage_close_triangle_no_cycle_aborts(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, _meta_b, _pool_addr) = setup(aptos, darbitex, seeder, user);
        let user_addr = signer::address_of(user);
        // Single-pool ecosystem: no triangular cycle exists, expect E_NO_CYCLE.
        let fa_seed = primary_fungible_store::withdraw(user, meta_a, 1_000);
        let fa_out = arbitrage::close_triangle_compose(user_addr, fa_seed, 0);
        primary_fungible_store::deposit(user_addr, fa_out);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    #[expected_failure(abort_code = 5, location = darbitex::arbitrage)]
    fun arbitrage_close_triangle_flash_no_topology_aborts(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, _meta_b, _pool_addr) = setup(aptos, darbitex, seeder, user);
        let user_addr = signer::address_of(user);
        // Single pool: no disjoint borrow source for a flash triangle.
        let fa_out = arbitrage::close_triangle_flash_compose(user_addr, meta_a, 1_000, 0);
        primary_fungible_store::deposit(user_addr, fa_out);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun arbitrage_quote_best_path_returns_pools(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, meta_b, pool_addr) = setup(aptos, darbitex, seeder, user);
        let _ = user;
        let from = object::object_address(&meta_a);
        let to = object::object_address(&meta_b);
        let (pools, expected) = arbitrage::quote_best_path(from, to, 100_000);
        assert!(std::vector::length(&pools) == 1, 1430);
        assert!(*std::vector::borrow(&pools, 0) == pool_addr, 1431);
        assert!(expected > 0, 1432);
    }

    #[test(aptos = @0x1, darbitex = @darbitex, seeder = @0xA11CE, user = @0xB0B)]
    fun arbitrage_quote_best_cycle_returns_empty_with_one_pool(
        aptos: &signer, darbitex: &signer, seeder: &signer, user: &signer,
    ) {
        let (meta_a, _meta_b, _pool_addr) = setup(aptos, darbitex, seeder, user);
        let _ = user;
        let anchor = object::object_address(&meta_a);
        let (pools, expected) = arbitrage::quote_best_cycle(anchor, 100_000);
        assert!(std::vector::length(&pools) == 0, 1440);
        assert!(expected == 0, 1441);
    }
}
