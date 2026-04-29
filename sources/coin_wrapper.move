/// Darbitex Supra — coin↔FA wrapper.
///
/// Internal-only Coin<T> ↔ FungibleAsset bridge so user-facing entry
/// functions in `arbitrage` can accept `Coin<T>` arguments while the
/// pool internals stay 100% FA-native (zero changes to `pool.move`
/// math vs Aptos source).
///
/// Adapted from Entropy-Foundation `swap` reference (Solidly fork).
/// Required because Supra mainnet has FA migration DISABLED — most
/// user wallets still hold native `Coin<T>` for established assets,
/// even though SupraFramework primitives prefer FA.
///
/// SECURITY: `wrap`/`unwrap`/`create_fungible_asset` are friend-only
/// to prevent the internal wrapper FAs from leaking into the broader
/// ecosystem (which would create conflicting FA versions of a coin).
/// All wrapper FAs live exclusively inside this package — they enter
/// pools, leave pools, get unwrapped back to `Coin<T>` at the exit
/// boundary. They never reach a user's primary store.

module darbitex::coin_wrapper {
    use std::option;
    use std::signer;
    use std::string::{Self, String};
    use aptos_std::smart_table::{Self, SmartTable};
    use aptos_std::string_utils;
    use aptos_std::type_info;
    use supra_framework::account::{Self, SignerCapability};
    use supra_framework::supra_account;
    use supra_framework::coin::{Self, Coin};
    use supra_framework::fungible_asset::{Self, BurnRef, FungibleAsset, Metadata, MintRef};
    use supra_framework::object::{Self, Object};
    use supra_framework::primary_fungible_store;

    friend darbitex::arbitrage;

    #[test_only]
    friend darbitex::tests;

    const COIN_WRAPPER_SEED: vector<u8> = b"darbitex_coin_wrapper";

    const E_NOT_ADMIN: u64 = 1;
    const E_ALREADY_INIT: u64 = 2;
    const E_NOT_INIT: u64 = 3;

    /// Per-CoinType wrapper refs. One entry per supported coin.
    struct FungibleAssetData has store {
        metadata: Object<Metadata>,
        mint_ref: MintRef,
        burn_ref: BurnRef,
    }

    /// Singleton at @darbitex. Owns a child resource account that
    /// holds all deposited `Coin<T>` balances and tracks the
    /// bidirectional CoinType ↔ FA Metadata mapping.
    struct WrapperRegistry has key {
        signer_cap: SignerCapability,
        wrapper_addr: address,
        coin_to_fa: SmartTable<String, FungibleAssetData>,
        fa_to_coin: SmartTable<Object<Metadata>, String>,
    }

    /// One-shot initializer. Called by the package publisher once,
    /// immediately after `pool_factory::init_factory`. Aborts with
    /// `E_ALREADY_INIT` if called a second time — single-init is the
    /// invariant (resource account + signer_cap created exactly once).
    public entry fun init_wrapper(deployer: &signer) {
        assert!(signer::address_of(deployer) == @darbitex, E_NOT_ADMIN);
        assert!(!exists<WrapperRegistry>(@darbitex), E_ALREADY_INIT);

        let (wrapper_signer, signer_cap) =
            account::create_resource_account(deployer, COIN_WRAPPER_SEED);
        let wrapper_addr = signer::address_of(&wrapper_signer);

        move_to(deployer, WrapperRegistry {
            signer_cap,
            wrapper_addr,
            coin_to_fa: smart_table::new(),
            fa_to_coin: smart_table::new(),
        });
    }

    // ===== Friend-only mutation =====

    /// Idempotently create the wrapper FA for `CoinType` and return its
    /// metadata object. First call mints the metadata + refs; subsequent
    /// calls return the existing metadata.
    public(friend) fun create_fungible_asset<CoinType>(): Object<Metadata> acquires WrapperRegistry {
        assert!(exists<WrapperRegistry>(@darbitex), E_NOT_INIT);
        let coin_type = type_info::type_name<CoinType>();
        let registry = borrow_global_mut<WrapperRegistry>(@darbitex);
        if (smart_table::contains(&registry.coin_to_fa, coin_type)) {
            return smart_table::borrow(&registry.coin_to_fa, coin_type).metadata
        };

        let wrapper_signer = account::create_signer_with_capability(&registry.signer_cap);
        let ctor = object::create_named_object(&wrapper_signer, *string::bytes(&coin_type));
        primary_fungible_store::create_primary_store_enabled_fungible_asset(
            &ctor,
            option::none(),
            coin::name<CoinType>(),
            coin::symbol<CoinType>(),
            coin::decimals<CoinType>(),
            string::utf8(b""),
            string::utf8(b""),
        );

        let mint_ref = fungible_asset::generate_mint_ref(&ctor);
        let burn_ref = fungible_asset::generate_burn_ref(&ctor);
        let metadata = object::object_from_constructor_ref<Metadata>(&ctor);
        smart_table::add(&mut registry.coin_to_fa, coin_type, FungibleAssetData {
            metadata,
            mint_ref,
            burn_ref,
        });
        smart_table::add(&mut registry.fa_to_coin, metadata, coin_type);
        metadata
    }

    /// Wrap `Coin<CoinType>` into the internal FA. Coin is deposited
    /// into the wrapper resource account; equivalent FA amount is
    /// minted and returned. Auto-creates wrapper on first call.
    public(friend) fun wrap<CoinType>(c: Coin<CoinType>): FungibleAsset acquires WrapperRegistry {
        let _ = create_fungible_asset<CoinType>();
        let amount = coin::value(&c);
        let registry = borrow_global<WrapperRegistry>(@darbitex);
        supra_account::deposit_coins(registry.wrapper_addr, c);
        let mint_ref = &smart_table::borrow(&registry.coin_to_fa, type_info::type_name<CoinType>()).mint_ref;
        fungible_asset::mint(mint_ref, amount)
    }

    /// Unwrap an internal FA back to `Coin<CoinType>`. Burns the FA,
    /// withdraws the equivalent Coin from the wrapper resource account.
    /// Aborts if the FA is not the matching wrapper for `CoinType`.
    public(friend) fun unwrap<CoinType>(fa: FungibleAsset): Coin<CoinType> acquires WrapperRegistry {
        let amount = fungible_asset::amount(&fa);
        let registry = borrow_global<WrapperRegistry>(@darbitex);
        let burn_ref = &smart_table::borrow(&registry.coin_to_fa, type_info::type_name<CoinType>()).burn_ref;
        fungible_asset::burn(burn_ref, fa);
        let wrapper_signer = account::create_signer_with_capability(&registry.signer_cap);
        coin::withdraw<CoinType>(&wrapper_signer, amount)
    }

    // ===== View functions =====

    #[view]
    public fun is_initialized(): bool {
        exists<WrapperRegistry>(@darbitex)
    }

    #[view]
    public fun wrapper_address(): address acquires WrapperRegistry {
        borrow_global<WrapperRegistry>(@darbitex).wrapper_addr
    }

    #[view]
    public fun is_supported<CoinType>(): bool acquires WrapperRegistry {
        let coin_type = type_info::type_name<CoinType>();
        smart_table::contains(&borrow_global<WrapperRegistry>(@darbitex).coin_to_fa, coin_type)
    }

    #[view]
    public fun is_wrapper(metadata: Object<Metadata>): bool acquires WrapperRegistry {
        smart_table::contains(&borrow_global<WrapperRegistry>(@darbitex).fa_to_coin, metadata)
    }

    #[view]
    /// Returns the wrapper FA metadata for `CoinType`. Aborts if no
    /// wrap call has ever been made for this type (no wrapper exists).
    public fun get_wrapper<CoinType>(): Object<Metadata> acquires WrapperRegistry {
        let coin_type = type_info::type_name<CoinType>();
        smart_table::borrow(&borrow_global<WrapperRegistry>(@darbitex).coin_to_fa, coin_type).metadata
    }

    #[view]
    /// Address-string for either a wrapper FA (returns underlying CoinType
    /// e.g. "0x1::supra_coin::SupraCoin") or a native FA (returns its
    /// metadata address). Used by external indexers to canonicalize
    /// pool-asset identity across the Coin/FA divide.
    public fun get_original(fa: Object<Metadata>): String acquires WrapperRegistry {
        let registry = borrow_global<WrapperRegistry>(@darbitex);
        if (smart_table::contains(&registry.fa_to_coin, fa)) {
            *smart_table::borrow(&registry.fa_to_coin, fa)
        } else {
            let addr_str = string_utils::to_string(&object::object_address(&fa));
            string::sub_string(&addr_str, 1, string::length(&addr_str))
        }
    }
}
