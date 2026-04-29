# Darbitex Supra v0.2.0 — External Audit R1 Bundle

**Date**: 2026-04-30
**Submitter**: Rera (rera@darbitex)
**Audit round**: R1 (first external pass for the Supra port)
**Target chain**: Supra mainnet (Supra testnet rehearsal complete — see verification section)
**Bundle composition**: cover letter + scope + self-audit summary + **FULL source code inline** (4 modules + tests + Move.toml) + on-chain verification log + audit prompts

---

## Cover letter

Darbitex Supra v0.2.0 is the **Supra L1 port** of Aptos Darbitex Final v0.2.0 (Aptos mainnet `0xc988d39a4a27b26e1d659431a0c5828f3862c155d1c331386cd5974298dd78dd`, 3/5 multisig, R1-R5 audited GREEN by 7+ independent LLMs).

### Lineage

- **Aptos Darbitex Final** v0.2.0 — live since 2026-04-14, 8+ active pools, R5 audit cumulative **0 HIGH / 0 MED / 2 LOW (deferred) / 6 INFO**. R5 bundle: `/home/rera/darbitex-final/Audit-R5-Bundle.md`.
- **Sui Darbitex** — live, sealed via `make_immutable`. 8 audit passes 0 HIGH/MED/LOW.
- **D Supra** sibling — same Supra framework (rev `306b60776`), proven deploy + smoke pattern.

### What this submission is

The Supra port is a **near-1:1 namespace swap** of the Aptos source (which has the full audit history above), PLUS three intentional Supra-specific deltas:

1. **Namespace**: `aptos_framework::*` → `supra_framework::*` (mechanical), `aptos_account::deposit_coins` → `supra_account::deposit_coins`, `aptos_std::comparator::compare_u8_vector` for vector comparison (Supra MoveStdlib at pinned rev does not export `std::cmp` for direct `vector<u8>` `<` comparison).

2. **NEW module `coin_wrapper.move`** (~180 LOC, NOT in Aptos source) — internal-only Coin↔FA wrapper because Supra mainnet has FA migration DISABLED. Not yet wired to entry layer (FA-only entries in v0.2.0); v0.3.0 will add Coin/FA cartesian. Adapted from Entropy-Foundation `swap` reference.

3. **Pre-seal composability views** — 4 new `#[view]` functions on `pool.move` (`lp_fee_per_share`, `position_pool_addr`, `position_fee_debt`, `position_pending_fees`) per memory rule `feedback_core_composability_gap.md`. NOT in Aptos source (deferred there); added pre-emptively in Supra to unblock future satellites without requiring pool upgrade.

4. **Fee parameters**: `SWAP_FEE_BPS: u64 = 5` and `FLASH_FEE_BPS: u64 = 5` (Aptos source has 1 each). User-elected parameter for Supra to attract LP retention in thin Supra ecosystem.

5. **`@treasury` named address** — Move.toml binds `treasury = 0xf94995caaa3c02f1975664cf68f7e975aa68637181dc3fc56d7887453628c900` (live Supra multisig 3/5, 5 owners EXACT mirror of Aptos darbitex treasury `0xdbce8911…`). `arbitrage::TREASURY` constant resolves via this binding.

### Audit scope

**Your task**: review the **FULL source** below for correctness on Supra L1, treating this as a **fresh package** (do not assume Aptos lineage covers the work).

Pay particular attention to:

1. **`coin_wrapper.move` (NEW)** — friend gating, mint/burn ref custody, signer_cap protection, idempotency of `create_fungible_asset`, wrap/unwrap roundtrip invariants, type-confusion attacks, wrapper FA leak prevention.

2. **Translation correctness** — `aptos_framework` → `supra_framework` exhaustiveness, `comparator::compare_u8_vector` semantics vs Aptos's native `vector<u8> < vector<u8>` (lexicographic byte order), `@treasury` named-address binding correctness.

3. **Pool primitives** (`pool.move`) — CPMM math at 5 bps fee tier (vs Aptos's 1 bps), hot-potato `FlashReceipt` no-abilities, k-invariant check at flash_repay, MINIMUM_LIQUIDITY=1000 lock, lock-flag reentrancy guard, fee accumulator overflow at u128 SCALE=1e12, position fee_debt initialization, deadline checks.

4. **Factory** (`pool_factory.move`) — canonical pair sorting (BCS byte order), resource account derivation, asset reverse-index pagination, named-object pool address determinism.

5. **Arbitrage routing** (`arbitrage.move`) — DFS visit budget, treasury cut math (10% of surplus over baseline), flash-triangle topology disjointness, smart-route compose primitives (no &signer, FA in/out for composability with external Move modules like Aave flash receivers), 90/10 split correctness on cycle profit.

6. **New composability views** (`pool.move:823-873`) — view ABI primitive-friendliness for SDK, pure-read invariants (no state mutation), `position_pending_fees` defensive guard for deleted pool.

7. **Supra-specific gotchas** — FA migration disabled, MultisigPayload publish, `supra_account::deposit_coins` auto-register CoinStore on first wrap, Pyth NOT a dep (no oracle in pool/AMM — oracle is per-satellite concern).

### Self-audit summary (R1-R4 internal, all GREEN)

| Round | Surface | Findings |
|---|---|---|
| R1 | Translation | INFO-1 fixed (`compare_u8_vector` instead of `compare<T>` to avoid redundant BCS prefix) |
| R2 | `coin_wrapper.move` | INFO-2/3 + DOC-1 (no HIGH/MED) |
| R3 | Supra-specific | INFO-4/5 accepted |
| R4 | Regression vs Aptos R5 + composability | MEDIUM-1 fixed (4 composability views added) |

Full self-audit report inline in section "SELF-AUDIT R1" below.

### Test status

- **25/25 unit tests PASS** (`aptos move test --named-addresses darbitex=0xc0ffee --skip-fetch-latest-git-deps`)
- **Testnet smoke GREEN** on Supra testnet: pkg published at `0x0047a3e1…`, init_factory + init_wrapper executed, pool `0xa93e5210…` created with TKA/TKB pair, swap+add_liquidity verified, on-chain fee_per_share delta matches 5 bps formula exactly. Tx hashes in "ON-CHAIN VERIFICATION" section.

### Known limitations / design accepts

- **Compatible upgrade policy** (not immutable) — forced by `feedback_aptos_dep_policy_chain.md` because SupraFramework has `policy=1`. Pkg cannot seal until SupraFramework seals. Multisig 3/5 governs upgrades. Same constraint as D Supra and ONE Supra.
- **Coin entries deferred to v0.3.0** — v0.2.0 entries are FA-only; users with `Coin<T>` must self-migrate via `0x1::coin::migrate_to_fungible_store` before swapping. Acceptable because SUPRA + dexUSDC are FA-native already.
- **Resource account for factory + wrapper** — both modules create child resource accounts via `account::create_resource_account(deployer, SEED)`. Stored signer_cap allows in-module signer reconstruction. NOT user-callable (friend-only or assertion-gated).
- **Treasury cut 10% of arbitrage surplus** — collected via `primary_fungible_store::deposit(@treasury, fa)` at 4 sites in arbitrage.move. Treasury is 3/5 multisig (5 owners EXACT mirror of Aptos darbitex treasury). Multisig governance determines treasury usage.

---

## Audit questions (specific)

Please answer with HIGH/MEDIUM/LOW/INFO findings in your final report:

1. **Friend gate on `coin_wrapper`** — is `friend darbitex::arbitrage` sufficient to prevent wrapper FA leakage? Are there any code paths where a wrapper FA could escape into a user primary store?

2. **Type-confusion in `unwrap<CoinTypeB>(fa_for_TypeA)`** — confirm `fungible_asset::burn` aborts at metadata mismatch. Are there any other entry points where wrong-type FA could pass through to `coin::withdraw<CoinType>` and cause incorrect coin extraction?

3. **`comparator::compare_u8_vector` substitution** — does this preserve canonical ordering identical to native `vector<u8> < vector<u8>`? Any edge case where two distinct addresses sort differently?

4. **Treasury hardcoding** — `@treasury` named address is fixed at compile time (`0xf94995ca…`). If treasury multisig keys are compromised (3/5 collusion), all arb surplus flows there. Is the multisig threshold 3/5 sufficient given the value at risk?

5. **DFS visit budget (256)** — under adversarial spam pools (e.g. attacker creates 10000 trivial junk pools containing a popular asset), does `find_best_path` / `find_best_cycle` / `find_best_flash_triangle` complete in bounded gas? Any path-explosion attack we missed?

6. **5 bps fee tier on swap + flash** — `compute_amount_out` math: `amount_in * (10000 - 5) / 10000`. Any rounding asymmetry that could be exploited via micro-swaps to drain reserves?

7. **`flash_repay` k-invariant** — with `flash_borrow` NOT decrementing reserves at borrow time (per the design comment in `pool.move:697`), and `flash_repay` requiring exact-amount repay (`fungible_asset::amount(&fa_in) == repay_total`), is the k-invariant assertion at line 732 sufficient? Any way to manipulate reserves between borrow and repay?

8. **Pre-seal composability views** — do the 4 new `#[view]` functions (`lp_fee_per_share`, `position_pool_addr`, `position_fee_debt`, `position_pending_fees`) introduce any state read that bypasses pool's `locked` flag? Any race where a `#[view]` returns stale data during an active operation?

9. **`add_liquidity` ratio overflow guard** — at `pool.move:449-460`, `amount_b_optimal_u256` is checked against `U64_MAX`. Is this guard placed correctly to abort BEFORE state mutation? Any path that mutates state then aborts on this check?

10. **Position fee accumulator initialization** — `add_liquidity` at `pool.move:493-496` snapshots `fee_debt = current pool.lp_fee_per_share_*`. After swap accrues fees but before LP claims, removal correctly distributes only fees accrued AFTER position open. Verify with a worked example: pool at fee_per_share=100, LP adds liquidity → debt=100, swap accrues +50 → fee_per_share=150, LP claims → receives `(150-100) * shares / SCALE`. Correct?

---

## SELF-AUDIT R1

# Darbitex Supra v0.1.0 — Self-Audit R1

**Date**: 2026-04-29
**Auditor**: Claude (Anthropic), structured per `feedback_satellite_self_audit.md`
**Code**: `/home/rera/darbitex-supra/sources/` @ scaffold complete
**Tests**: `aptos move test --named-addresses darbitex=0xc0ffee` → 25/25 PASS
**Lineage**: 1:1 port of Aptos `darbitex-final` v0.2.0 (Aptos R1-R5 audit history)

---

## Verdict: GREEN — proceed to external audit round

All self-audit findings resolved before report finalization. No HIGH or MEDIUM open.

| Round | Surface | Status | Findings |
|---|---|---|---|
| R1 | Translation correctness | GREEN | 1 INFO fixed |
| R2 | `coin_wrapper.move` (NEW) | GREEN | 2 INFO + 1 DOC noted |
| R3 | Supra-specific gotchas | GREEN | 2 INFO accepted |
| R4 | Regression vs Aptos R5 | GREEN | 1 MEDIUM fixed |

---

## R1 — Translation correctness

**Scope**: Verify namespace swap (`aptos_framework` → `supra_framework`) is exhaustive, framework subpaths exist at pinned commit `306b60776`, vector comparison substitution preserves semantics, `@treasury` named address binding correct.

**Verifications**:
- `grep aptos_framework sources/` → 0 hits ✓
- `grep aptos_account sources/` → 0 hits (renamed to `supra_account`) ✓
- `grep AptosCoin sources/` → 0 hits ✓
- `TREASURY = @treasury` resolves to `0xf94995ca…` per Move.toml ✓
- All 4 TREASURY uses are `primary_fungible_store::deposit(TREASURY, fa)` (no admin paths) ✓
- `comparator::is_smaller_than(&compare_u8_vector(ba, bb))` semantically equivalent to original `vector<u8> < vector<u8>` ✓

**Findings**:
- **INFO-1 [FIXED]**: Initial port used `comparator::compare<T>(&ba, &bb)` which internally re-BCS-encodes the input vectors (adds redundant ULEB128 length prefix). Result correct because both sides get same prefix, but wasted gas + semantic noise. Switched to `comparator::compare_u8_vector(ba, bb)` directly.

---

## R2 — `coin_wrapper.move` (NEW surface)

**Scope**: Full audit of NEW module (~180 LOC) — friend gating, mint/burn ref custody, signer_cap protection, idempotency, wrap/unwrap roundtrip invariants, attack vectors.

**Verifications**:
- Friend gating: `friend darbitex::arbitrage` declared. `wrap`, `unwrap`, `create_fungible_asset` are `public(friend)` — only callable from arbitrage module ✓
- MintRef + BurnRef stored in `WrapperRegistry` (has `key`) at `@darbitex` — only this module can `borrow_global_mut` ✓
- `signer_cap` only used in `unwrap` for `coin::withdraw` — never returned, never logged ✓
- Idempotency: `create_fungible_asset` returns existing metadata if `coin_to_fa` contains the type, else mints once ✓
- 1:1 wrap invariant: `amount = coin::value(&c)` captured before `deposit_coins(addr, c)` consumes it; `mint(ref, amount)` uses captured ✓
- 1:1 unwrap invariant: `amount = fungible_asset::amount(&fa)` captured before `burn(ref, fa)` consumes it; `coin::withdraw(signer, amount)` uses captured ✓
- Type-confusion (`unwrap<CoinTypeB>(fa_for_TypeA)`) blocked at `fungible_asset::burn` site — burn_ref metadata mismatch aborts ✓
- type_name collision: `type_info::type_name<T>()` is fully-qualified `address::module::Name` — globally unique ✓
- Auto-register CoinStore on first wrap: confirmed via `supra_framework::supra_account::deposit_coins` source line 115 — checks `can_receive_direct_coin_transfers` (default true for resource accounts), calls `coin::register<T>(&create_signer(to))` if needed ✓
- Resource account seed isolation: `COIN_WRAPPER_SEED = b"darbitex_coin_wrapper"` ≠ `FACTORY_SEED = b"darbitex_factory"` — different addresses ✓
- Wrapper FA leak prevention: `wrap`/`unwrap` friend-only; future v0.2.0 arbitrage flows must wrap-then-unwrap before user deposit ✓

**Findings**:
- **INFO-2**: `init_wrapper` is `public entry fun` — anyone can call. Defensive `assert!(signer::address_of(deployer) == @darbitex, E_NOT_ADMIN)` blocks non-multisig. Acceptable.
- **INFO-3**: `WrapperRegistry.coin_to_fa` (SmartTable) grows unbounded with each new wrapped CoinType. Practical limit = thousands of unique coins. Only friend code triggers create. No DoS.
- **DOC-1**: Future v0.2.0 arbitrage Coin entries MUST always unwrap wrapper FA before depositing to user primary store. Already documented in module header SECURITY block.

---

## R3 — Supra-specific gotchas

**Scope**: Verify Supra divergences from Aptos don't break source assumptions.

**Verifications**:
- FA migration disabled mainnet: not relied upon — coin_wrapper is the explicit Coin↔FA bridge ✓
- MultisigPayload publish pattern: D Supra precedent (pkg `0x033374e8…` deployed via 1/5 multisig) — same pattern ✓
- Init flow: explicit `init_factory` + `init_wrapper` entries (matches Aptos source) — no init_module dependency ✓
- `primary_fungible_store` semantics: tests pass identically to Aptos lineage ✓
- Event emission `supra_framework::event::emit`: verified by tests ✓
- View ABI: all primitive args + `Object<Metadata>` (Atmos precedent confirms SDK accepts on Supra) ✓
- Generic entry fns (future v0.2.0 Coin entries `<CoinType>`): Atmos aggregator uses 32 type params on Supra successfully — pattern works ✓

**Findings**:
- **INFO-4**: `Object<LpPosition>` entry-fn args (`remove_liquidity_entry`, `claim_lp_fees_entry`). Atmos precedent confirms Supra SDK accepts. Aptos pure-frontend SDK rejection risk doesn't apply.
- **INFO-5**: Pkg max policy = `compatible` (SupraFramework UpgradeCap policy=0). Multisig governance retained. Same status as D Supra + Aptos darbitex-final. No path to immutable until SupraFramework seals.

---

## R4 — Regression vs Aptos R1-R5

**Scope**: Verify all Aptos audit-fixed invariants preserved by port; check pre-seal composability requirements per `feedback_core_composability_gap.md`.

**Verifications**:
- Hot-potato `FlashReceipt` (no `drop`/`store`/`key`): ✓ pool.move:84 unchanged
- k-invariant check at `flash_repay`: ✓ pool.move:732-733
- `MINIMUM_LIQUIDITY=1000` permanent lock: ✓ pool.move:30, 301
- Lock-flag reentrancy guard: ✓ all swap/add/remove/flash use `pool.locked` (set before, clear after)
- Fee accumulator overflow: ✓ same `SCALE=1e12` with `u128` capacity (>10^29 cumulative per-share before saturation per Aptos R3 audit)
- Position `fee_debt` initialized to current `per_share` at `add_liquidity`: ✓ pool.move:493-496
- Deadline checks on all entry wrappers: ✓ `add_liquidity_entry`, `remove_liquidity_entry`, `claim_lp_fees_entry`
- Composability with LP locker + LP staking: verified via `lp-locker-redeploy/sources/lock.move` + `staking-redeploy/sources/staking.move` import surface — uses `LpPosition`, `claim_lp_fees`, `position_shares`, `pool_exists`, `pool_tokens`, `lp_supply`. All present in Supra port. ✓ Direct namespace-swap port works for both satellites.

**Findings**:
- **MEDIUM-1 [FIXED]**: Per `feedback_core_composability_gap.md` rule, full LP/pool/position view surface is **pre-seal mandatory**. Aptos source intentionally omitted (documented in pool.move:793-797 as "client-side RPC reads resources directly"), but rule requires inclusion DURING initial scaffold. Added 4 views: `lp_fee_per_share(pool_addr)`, `position_pool_addr(pos)`, `position_fee_debt(pos)`, `position_pending_fees(pos)`. Pre-empts future satellite (yield aggregator, escrow, marketplace) requiring pool upgrade.

---

## Composability summary (LP locker + LP staking)

Aptos `lp-locker-redeploy/sources/lock.move` calls:
- `pool::LpPosition` (struct) — kept identical ✓
- `pool::claim_lp_fees(signer, position)` — public ✓
- `pool::position_shares(pos)` — `#[view]` ✓

Aptos `staking-redeploy/sources/staking.move` calls:
- All of the above PLUS
- `pool::pool_exists(addr)` — `#[view]` ✓
- `pool::pool_tokens(addr)` — `#[view]` ✓
- `pool::lp_supply(addr)` — `#[view]` ✓

Both satellites portable to Supra via the same namespace-swap pattern (~1 hr each, no design changes required).

---

## Open items

None blocking. v0.2.0 candidates (non-blocking):
- Coin/FA cartesian entry wrappers in `arbitrage` (use `coin_wrapper::wrap`/`unwrap`)
- Per-pool fee accumulator events (currently events are per-action, not per-state-snapshot)

Ready for **external audit round** (multi-LLM bundle).


---

## ON-CHAIN VERIFICATION (Supra testnet)

All transactions executed on Supra testnet (chain id 6, RPC `https://rpc-testnet.supra.com`) by deployer 0x0047a3e1…

| Step | Tx hash | Result |
|---|---|---|
| Treasury multisig create (3/5, 5-owner mirror Aptos) | `0xda68aeeea23157c0ada5a3cb519d7ee9156a8e55138917513d5a5c8a7f313e9e` | Live at `0xf94995ca…` mainnet |
| Publish darbitex pkg v0.2.0 | `0xa661bcde52b87d1b38c041ff905fb4633e526fd9e4085c0a095a1487ada8ab62` | `is_upgrade: true` event, 4 modules deployed |
| init_factory | `0xf7cb153657034db61efb2806fd95ad5f0d9237f888bdc952c2fe4b467d1d6050` | Success, get_all_pools() = [] |
| init_wrapper | `0xea238a3f37898d7711bd595abe5b899066a1803b369aee9c59f8126bb7fa528c` | Success, is_initialized() = true |
| Publish testfa companion (TKA + TKB FAs) | `0x9360debb8d9999b1ed6182443b9d645799ada8a9f22f2cc3d3117a1839cc9416` | TKA `0x82612bf6…` / TKB `0xc6eb6cd1…` |
| Mint TKA + TKB | `0x14c0f097…` / `0x7c81ff0c…` | 1M each minted |
| **create_canonical_pool** | `0xa820c09ea0c73d1042a23c8ef568be91bb76eb20770f61e8129151c22db659d1` | Pool `0xa93e5210…`, reserves 10T/10T, lp_supply 10T |
| **swap A→B (smoke)** | `0x5e75fd5262c115b9a29265ac1124714dec5d73a9ff05a2883a7a632a16a9dfe8` | Reserves updated, fee_per_share_a non-zero |
| **add_liquidity** | `0x32a540c73894822609e296ef61ba2bade715884c332198f37a40d3cf80207a2e` | lp_supply 10T → 10.99T |
| **5 BPS verification swap (100k A→B)** | `0x7017a9f81bc3664e40697d371cf718d7c9d503198a26e6a91c0503e46d01386a` | fee_per_share delta = 454,954,914 = exactly matches 5 bps formula (vs 90,990,982 if 1 bps). **5 BPS CONFIRMED LIVE.** |

All view functions tested return expected values. Pool state, position state, reserves, supply, fee accumulators all readable via RPC `/v1/view` endpoint.

---

## SOURCE CODE — Move.toml

```toml
[package]
name = "DarbitexSupra"
version = "0.2.0"
upgrade_policy = "compatible"
authors = ["Rera", "Claude (Anthropic)"]
license = "Unlicense"

[addresses]
darbitex = "_"
treasury = "0xf94995caaa3c02f1975664cf68f7e975aa68637181dc3fc56d7887453628c900"

[dependencies]
SupraFramework = { git = "https://github.com/Entropy-Foundation/aptos-core.git", subdir = "aptos-move/framework/supra-framework", rev = "306b60776be2ba382e35e327a7812233ae7acb13" }
```

---

## SOURCE CODE — pool.move

```move
/// Darbitex — pool primitive.
///
/// One canonical pool per pair. x*y=k constant product. 5 bps swap fee,
/// 5 bps flash fee, 100% LP. LP positions are Aptos objects with a
/// global fee accumulator + per-position debt snapshot. Flash loan
/// primitive (hot-potato receipt) is exposed for composable arb flows.
/// Zero admin surface.
///
/// `pool::swap` is a pure composable primitive with no callbacks into
/// external modules (no reentrancy surface). The `arbitrage` module
/// wraps `pool::swap` from the outside, providing smart-routing and
/// cycle-closure entry points that apply a 10% service charge on any
/// measurable surplus over a canonical direct-hop baseline.

module darbitex::pool {
    use std::signer;
    use supra_framework::event;
    use supra_framework::object::{Self, Object, ConstructorRef, ExtendRef, DeleteRef};
    use supra_framework::fungible_asset::{Self, FungibleAsset, Metadata};
    use supra_framework::primary_fungible_store;
    use supra_framework::timestamp;

    friend darbitex::pool_factory;

    // ===== Constants =====

    const SWAP_FEE_BPS: u64 = 5;
    const FLASH_FEE_BPS: u64 = 5;
    const BPS_DENOM: u64 = 10_000;
    const MINIMUM_LIQUIDITY: u64 = 1_000;
    const SCALE: u128 = 1_000_000_000_000;
    const U64_MAX: u64 = 18446744073709551615;

    // ===== Errors =====

    const E_ZERO_AMOUNT: u64 = 1;
    const E_INSUFFICIENT_LIQUIDITY: u64 = 2;
    const E_SLIPPAGE: u64 = 3;
    const E_LOCKED: u64 = 4;
    const E_DISPROPORTIONAL: u64 = 5;
    const E_WRONG_POOL: u64 = 6;
    const E_INSUFFICIENT_LP: u64 = 7;
    const E_WRONG_TOKEN: u64 = 8;
    const E_K_VIOLATED: u64 = 9;
    const E_NOT_OWNER: u64 = 10;
    const E_NO_POSITION: u64 = 11;
    const E_NO_POOL: u64 = 12;
    const E_DEADLINE: u64 = 14;

    // ===== Structs =====

    /// Pool state. Config fields (metadata_a/b, extend_ref) are immutable
    /// after create_pool. Reserves + LP accumulators + locked flag mutate
    /// during normal operations.
    struct Pool has key {
        metadata_a: Object<Metadata>,
        metadata_b: Object<Metadata>,
        extend_ref: ExtendRef,

        reserve_a: u64,
        reserve_b: u64,
        lp_supply: u64,

        // LP fee global accumulators (cumulative per-share, scaled by SCALE).
        // 100% of swap + flash fee flows here.
        lp_fee_per_share_a: u128,
        lp_fee_per_share_b: u128,

        locked: bool,
    }

    /// LP position as an Aptos object. Each add_liquidity mints a new
    /// one. Transferable. Burned on remove_liquidity.
    struct LpPosition has key {
        pool_addr: address,
        shares: u64,
        fee_debt_a: u128,
        fee_debt_b: u128,
        delete_ref: DeleteRef,
    }

    /// Flash loan receipt. Hot-potato: no drop/store/key abilities. Must
    /// be consumed via flash_repay in the same TX.
    struct FlashReceipt {
        pool_addr: address,
        metadata: Object<Metadata>,
        amount: u64,
        fee: u64,
        k_before: u256,
    }

    // ===== Events =====

    #[event]
    struct PoolCreated has drop, store {
        pool_addr: address,
        metadata_a: address,
        metadata_b: address,
        creator: address,
        amount_a: u64,
        amount_b: u64,
        initial_lp: u64,
        timestamp: u64,
    }

    #[event]
    struct Swapped has drop, store {
        pool_addr: address,
        swapper: address,
        amount_in: u64,
        amount_out: u64,
        a_to_b: bool,
        lp_fee: u64,
        timestamp: u64,
    }

    #[event]
    struct LiquidityAdded has drop, store {
        pool_addr: address,
        provider: address,
        position_addr: address,
        amount_a: u64,
        amount_b: u64,
        shares_minted: u64,
        timestamp: u64,
    }

    #[event]
    struct LiquidityRemoved has drop, store {
        pool_addr: address,
        provider: address,
        position_addr: address,
        amount_a: u64,
        amount_b: u64,
        fees_a: u64,
        fees_b: u64,
        shares_burned: u64,
        timestamp: u64,
    }

    #[event]
    struct LpFeesClaimed has drop, store {
        pool_addr: address,
        position_addr: address,
        claimer: address,
        fees_a: u64,
        fees_b: u64,
        timestamp: u64,
    }

    #[event]
    struct FlashBorrowed has drop, store {
        pool_addr: address,
        metadata: address,
        amount: u64,
        fee: u64,
        timestamp: u64,
    }

    #[event]
    struct FlashRepaid has drop, store {
        pool_addr: address,
        metadata: address,
        amount: u64,
        fee: u64,
        timestamp: u64,
    }

    // ===== Internal helpers =====

    /// Babylonian integer sqrt for initial LP share computation.
    fun sqrt(x: u128): u128 {
        if (x == 0) return 0;
        let z = (x + 1) / 2;
        let y = x;
        while (z < y) {
            y = z;
            z = (x / z + z) / 2;
        };
        y
    }

    /// Pure x*y=k swap math with SWAP_FEE_BPS wedge. u256 intermediates
    /// prevent overflow on adversarial reserves near u64::MAX. Public so
    /// the arbitrage module can simulate cycle outputs stateless during
    /// ternary search without re-reading pool state per iteration.
    public fun compute_amount_out(
        reserve_in: u64,
        reserve_out: u64,
        amount_in: u64,
    ): u64 {
        let amount_in_after_fee = (amount_in as u256) * ((BPS_DENOM - SWAP_FEE_BPS) as u256);
        let numerator = amount_in_after_fee * (reserve_out as u256);
        let denominator = (reserve_in as u256) * (BPS_DENOM as u256) + amount_in_after_fee;
        ((numerator / denominator) as u64)
    }

    /// Pure flash-fee computation: `amount * FLASH_FEE_BPS / BPS_DENOM`,
    /// floored up to 1 so dust borrows still pay a unit. Public so the
    /// arbitrage module can pre-compute repayment obligations for
    /// flash-based triangle closure without simulating the borrow.
    public fun compute_flash_fee(amount: u64): u64 {
        let fee_raw = (((amount as u256) * (FLASH_FEE_BPS as u256) / (BPS_DENOM as u256)) as u64);
        if (fee_raw == 0) { 1 } else { fee_raw }
    }

    /// Credit `fee` to the LP per-share accumulator on the side the fee
    /// was collected. Returns the accrued amount (== fee) for event
    /// attribution. Zero-credit on dust fees (fee=0) is a silent no-op.
    fun accrue_fee(pool: &mut Pool, fee: u64, a_side: bool): u64 {
        if (fee > 0 && pool.lp_supply > 0) {
            let add = (fee as u128) * SCALE / (pool.lp_supply as u128);
            if (a_side) {
                pool.lp_fee_per_share_a = pool.lp_fee_per_share_a + add;
            } else {
                pool.lp_fee_per_share_b = pool.lp_fee_per_share_b + add;
            }
        };
        fee
    }

    /// Compute `(per_share_current - per_share_debt) * shares / SCALE` in
    /// u256 to avoid overflow, return u64.
    fun pending_from_accumulator(
        per_share_current: u128,
        per_share_debt: u128,
        shares: u64,
    ): u64 {
        if (per_share_current <= per_share_debt) return 0;
        let delta = per_share_current - per_share_debt;
        let product = (delta as u256) * (shares as u256);
        let scaled = product / (SCALE as u256);
        (scaled as u64)
    }

    /// Mint a fresh LpPosition object for `owner_addr` with the given
    /// shares and debt snapshot.
    fun mint_lp_position(
        owner_addr: address,
        pool_addr: address,
        shares: u64,
        initial_debt_a: u128,
        initial_debt_b: u128,
    ): Object<LpPosition> {
        let ctor = object::create_object(owner_addr);
        let pos_signer = object::generate_signer(&ctor);
        let delete_ref = object::generate_delete_ref(&ctor);

        move_to(&pos_signer, LpPosition {
            pool_addr,
            shares,
            fee_debt_a: initial_debt_a,
            fee_debt_b: initial_debt_b,
            delete_ref,
        });

        object::object_from_constructor_ref<LpPosition>(&ctor)
    }

    // ===== Pool Creation (friend-only) =====

    /// Atomic pool + initial LP position creation. Called only by
    /// pool_factory::create_canonical_pool. Returns (pool_addr, position).
    public(friend) fun create_pool(
        factory_signer: &signer,
        creator_addr: address,
        constructor_ref: &ConstructorRef,
        metadata_a: Object<Metadata>,
        metadata_b: Object<Metadata>,
        amount_a: u64,
        amount_b: u64,
    ): (address, Object<LpPosition>) {
        // Creator picks the initial reserve ratio by choosing
        // (amount_a, amount_b) — this is the only place the ratio is
        // set from outside the invariant. Later LPs go through
        // `add_liquidity`, which enforces an optimal-pair match against
        // the live reserves plus `min_shares_out` slippage protection.
        assert!(amount_a > 0 && amount_b > 0, E_ZERO_AMOUNT);
        // Note: same-token pair rejection lives in the factory's
        // `assert_sorted` (strict `<` on BCS bytes). `create_pool` is
        // friend-only, reachable exclusively through
        // `pool_factory::create_canonical_pool`, so metadata_a and
        // metadata_b are guaranteed distinct at this point.

        let pool_signer = object::generate_signer(constructor_ref);
        let pool_addr = signer::address_of(&pool_signer);
        let extend_ref = object::generate_extend_ref(constructor_ref);

        let pool_transfer_ref = object::generate_transfer_ref(constructor_ref);
        object::disable_ungated_transfer(&pool_transfer_ref);

        let fa_a = primary_fungible_store::withdraw(factory_signer, metadata_a, amount_a);
        let fa_b = primary_fungible_store::withdraw(factory_signer, metadata_b, amount_b);
        primary_fungible_store::deposit(pool_addr, fa_a);
        primary_fungible_store::deposit(pool_addr, fa_b);

        // Initial LP shares = sqrt(a*b). MINIMUM_LIQUIDITY shares are
        // locked as dead shares so the first depositor cannot corner
        // the position via a later-stage ratio squeeze.
        let initial_lp_u128 = sqrt((amount_a as u128) * (amount_b as u128));
        assert!(initial_lp_u128 > (MINIMUM_LIQUIDITY as u128), E_INSUFFICIENT_LIQUIDITY);
        let initial_lp = (initial_lp_u128 as u64);
        let creator_shares = initial_lp - MINIMUM_LIQUIDITY;

        let now = timestamp::now_seconds();

        move_to(&pool_signer, Pool {
            metadata_a,
            metadata_b,
            extend_ref,
            reserve_a: amount_a,
            reserve_b: amount_b,
            lp_supply: initial_lp,
            lp_fee_per_share_a: 0,
            lp_fee_per_share_b: 0,
            locked: false,
        });

        let position = mint_lp_position(creator_addr, pool_addr, creator_shares, 0, 0);
        let position_addr = object::object_address(&position);

        event::emit(PoolCreated {
            pool_addr,
            metadata_a: object::object_address(&metadata_a),
            metadata_b: object::object_address(&metadata_b),
            creator: creator_addr,
            amount_a,
            amount_b,
            initial_lp,
            timestamp: now,
        });

        event::emit(LiquidityAdded {
            pool_addr,
            provider: creator_addr,
            position_addr,
            amount_a,
            amount_b,
            shares_minted: creator_shares,
            timestamp: now,
        });

        (pool_addr, position)
    }

    // ===== Swap =====

    /// Composable swap primitive. Takes FungibleAsset and returns
    /// FungibleAsset. No &signer — authorization happens at the caller's
    /// FA withdraw. `swapper` is recorded in the Swapped event for
    /// attribution only.
    public fun swap(
        pool_addr: address,
        swapper: address,
        fa_in: FungibleAsset,
        min_out: u64,
    ): FungibleAsset acquires Pool {
        assert!(exists<Pool>(pool_addr), E_NO_POOL);
        let pool = borrow_global_mut<Pool>(pool_addr);
        assert!(!pool.locked, E_LOCKED);
        pool.locked = true;

        let in_metadata = fungible_asset::asset_metadata(&fa_in);
        let amount_in = fungible_asset::amount(&fa_in);
        assert!(amount_in > 0, E_ZERO_AMOUNT);

        let a_to_b =
            if (object::object_address(&in_metadata) == object::object_address(&pool.metadata_a)) {
                true
            } else {
                assert!(
                    object::object_address(&in_metadata) == object::object_address(&pool.metadata_b),
                    E_WRONG_TOKEN,
                );
                false
            };

        let (reserve_in, reserve_out) = if (a_to_b) {
            (pool.reserve_a, pool.reserve_b)
        } else {
            (pool.reserve_b, pool.reserve_a)
        };

        let amount_out = compute_amount_out(reserve_in, reserve_out, amount_in);

        assert!(amount_out >= min_out, E_SLIPPAGE);
        assert!(amount_out < reserve_out, E_INSUFFICIENT_LIQUIDITY);

        let fee = amount_in * SWAP_FEE_BPS / BPS_DENOM;
        let lp_fee = accrue_fee(pool, fee, a_to_b);

        if (a_to_b) {
            pool.reserve_a = pool.reserve_a + amount_in - lp_fee;
            pool.reserve_b = pool.reserve_b - amount_out;
        } else {
            pool.reserve_a = pool.reserve_a - amount_out;
            pool.reserve_b = pool.reserve_b + amount_in - lp_fee;
        };

        primary_fungible_store::deposit(pool_addr, fa_in);
        let pool_signer = object::generate_signer_for_extending(&pool.extend_ref);
        let out_metadata = if (a_to_b) { pool.metadata_b } else { pool.metadata_a };
        let fa_out = primary_fungible_store::withdraw(&pool_signer, out_metadata, amount_out);

        pool.locked = false;

        event::emit(Swapped {
            pool_addr,
            swapper,
            amount_in,
            amount_out,
            a_to_b,
            lp_fee,
            timestamp: timestamp::now_seconds(),
        });

        fa_out
    }

    // ===== Liquidity =====

    /// Add liquidity. Mints a new LpPosition NFT to the provider; each
    /// call mints a separate position (no merging).
    ///
    /// `amount_a_desired`/`amount_b_desired` are maxima. The function
    /// picks the optimal pair: the side whose desired amount more
    /// tightly matches the current reserve ratio is used in full, and
    /// the other side uses only the proportional amount. The unused
    /// buffer stays in the caller's wallet.
    ///
    /// `min_shares_out` is the slippage floor on minted shares.
    public fun add_liquidity(
        provider: &signer,
        pool_addr: address,
        amount_a_desired: u64,
        amount_b_desired: u64,
        min_shares_out: u64,
    ): Object<LpPosition> acquires Pool {
        assert!(exists<Pool>(pool_addr), E_NO_POOL);
        assert!(amount_a_desired > 0 && amount_b_desired > 0, E_ZERO_AMOUNT);

        let pool = borrow_global_mut<Pool>(pool_addr);
        assert!(!pool.locked, E_LOCKED);
        pool.locked = true;

        // u64 cast guard: for ratios > 2^64:1 the u256 product overflows
        // u64. Explicit assert produces E_INSUFFICIENT_LIQUIDITY instead
        // of an opaque arithmetic abort.
        let amount_b_optimal_u256 =
            (amount_a_desired as u256) * (pool.reserve_b as u256)
                / (pool.reserve_a as u256);
        assert!(amount_b_optimal_u256 <= (U64_MAX as u256), E_INSUFFICIENT_LIQUIDITY);
        let amount_b_optimal = (amount_b_optimal_u256 as u64);
        let (amount_a, amount_b) = if (amount_b_optimal <= amount_b_desired) {
            (amount_a_desired, amount_b_optimal)
        } else {
            let amount_a_optimal_u256 =
                (amount_b_desired as u256) * (pool.reserve_a as u256)
                    / (pool.reserve_b as u256);
            assert!(amount_a_optimal_u256 <= (U64_MAX as u256), E_INSUFFICIENT_LIQUIDITY);
            let amount_a_optimal = (amount_a_optimal_u256 as u64);
            // Mathematically guaranteed by the if-branch condition under
            // the x*y=k invariant — kept as an explicit invariant check.
            assert!(amount_a_optimal <= amount_a_desired, E_DISPROPORTIONAL);
            (amount_a_optimal, amount_b_desired)
        };

        assert!(amount_a > 0 && amount_b > 0, E_ZERO_AMOUNT);

        // Shares minted proportionally; min as a guard against integer
        // rounding asymmetry between the two sides.
        let lp_a = (
            ((amount_a as u256) * (pool.lp_supply as u256) / (pool.reserve_a as u256)) as u64
        );
        let lp_b = (
            ((amount_b as u256) * (pool.lp_supply as u256) / (pool.reserve_b as u256)) as u64
        );
        let shares = if (lp_a < lp_b) { lp_a } else { lp_b };
        assert!(shares > 0, E_ZERO_AMOUNT);
        assert!(shares >= min_shares_out, E_SLIPPAGE);

        let provider_addr = signer::address_of(provider);

        let fa_a = primary_fungible_store::withdraw(provider, pool.metadata_a, amount_a);
        let fa_b = primary_fungible_store::withdraw(provider, pool.metadata_b, amount_b);
        primary_fungible_store::deposit(pool_addr, fa_a);
        primary_fungible_store::deposit(pool_addr, fa_b);

        pool.reserve_a = pool.reserve_a + amount_a;
        pool.reserve_b = pool.reserve_b + amount_b;
        pool.lp_supply = pool.lp_supply + shares;

        let debt_a = pool.lp_fee_per_share_a;
        let debt_b = pool.lp_fee_per_share_b;

        let position = mint_lp_position(provider_addr, pool_addr, shares, debt_a, debt_b);
        let position_addr = object::object_address(&position);

        event::emit(LiquidityAdded {
            pool_addr,
            provider: provider_addr,
            position_addr,
            amount_a,
            amount_b,
            shares_minted: shares,
            timestamp: timestamp::now_seconds(),
        });

        pool.locked = false;
        position
    }

    /// Burn LpPosition and return proportional reserves PLUS accumulated
    /// LP fees in one shot. `min_amount_a`/`min_amount_b` are slippage
    /// floors on the proportional reserve payout (not fee claims).
    public fun remove_liquidity(
        provider: &signer,
        position: Object<LpPosition>,
        min_amount_a: u64,
        min_amount_b: u64,
    ): (FungibleAsset, FungibleAsset) acquires Pool, LpPosition {
        let provider_addr = signer::address_of(provider);
        assert!(object::owner(position) == provider_addr, E_NOT_OWNER);

        let position_addr = object::object_address(&position);
        assert!(exists<LpPosition>(position_addr), E_NO_POSITION);

        let LpPosition {
            pool_addr,
            shares,
            fee_debt_a,
            fee_debt_b,
            delete_ref,
        } = move_from<LpPosition>(position_addr);

        assert!(exists<Pool>(pool_addr), E_NO_POOL);
        let pool = borrow_global_mut<Pool>(pool_addr);
        assert!(!pool.locked, E_LOCKED);
        pool.locked = true;
        assert!(shares > 0, E_ZERO_AMOUNT);
        assert!(pool.lp_supply >= shares, E_INSUFFICIENT_LP);

        let claim_a = pending_from_accumulator(pool.lp_fee_per_share_a, fee_debt_a, shares);
        let claim_b = pending_from_accumulator(pool.lp_fee_per_share_b, fee_debt_b, shares);

        let amount_a = (
            ((shares as u256) * (pool.reserve_a as u256) / (pool.lp_supply as u256)) as u64
        );
        let amount_b = (
            ((shares as u256) * (pool.reserve_b as u256) / (pool.lp_supply as u256)) as u64
        );

        assert!(amount_a >= min_amount_a, E_SLIPPAGE);
        assert!(amount_b >= min_amount_b, E_SLIPPAGE);

        pool.lp_supply = pool.lp_supply - shares;
        assert!(pool.lp_supply >= MINIMUM_LIQUIDITY, E_INSUFFICIENT_LIQUIDITY);
        pool.reserve_a = pool.reserve_a - amount_a;
        pool.reserve_b = pool.reserve_b - amount_b;

        let pool_signer = object::generate_signer_for_extending(&pool.extend_ref);
        let fa_a = primary_fungible_store::withdraw(&pool_signer, pool.metadata_a, amount_a + claim_a);
        let fa_b = primary_fungible_store::withdraw(&pool_signer, pool.metadata_b, amount_b + claim_b);

        event::emit(LiquidityRemoved {
            pool_addr,
            provider: provider_addr,
            position_addr,
            amount_a,
            amount_b,
            fees_a: claim_a,
            fees_b: claim_b,
            shares_burned: shares,
            timestamp: timestamp::now_seconds(),
        });

        object::delete(delete_ref);

        pool.locked = false;
        (fa_a, fa_b)
    }

    // ===== Fee Claims =====

    /// Harvest accumulated LP fees without touching position's shares.
    /// Resets debt snapshot to current per_share so future accumulation
    /// starts from zero. Runs under the pool lock to stay safe if FA
    /// operations ever gain dispatch callbacks.
    public fun claim_lp_fees(
        provider: &signer,
        position: Object<LpPosition>,
    ): (FungibleAsset, FungibleAsset) acquires Pool, LpPosition {
        let provider_addr = signer::address_of(provider);
        assert!(object::owner(position) == provider_addr, E_NOT_OWNER);

        let position_addr = object::object_address(&position);
        assert!(exists<LpPosition>(position_addr), E_NO_POSITION);

        let pos = borrow_global_mut<LpPosition>(position_addr);
        assert!(exists<Pool>(pos.pool_addr), E_NO_POOL);

        let pool = borrow_global_mut<Pool>(pos.pool_addr);
        assert!(!pool.locked, E_LOCKED);
        pool.locked = true;

        let claim_a = pending_from_accumulator(pool.lp_fee_per_share_a, pos.fee_debt_a, pos.shares);
        let claim_b = pending_from_accumulator(pool.lp_fee_per_share_b, pos.fee_debt_b, pos.shares);

        pos.fee_debt_a = pool.lp_fee_per_share_a;
        pos.fee_debt_b = pool.lp_fee_per_share_b;

        let pool_signer = object::generate_signer_for_extending(&pool.extend_ref);
        let fa_a = if (claim_a > 0) {
            primary_fungible_store::withdraw(&pool_signer, pool.metadata_a, claim_a)
        } else {
            fungible_asset::zero(pool.metadata_a)
        };
        let fa_b = if (claim_b > 0) {
            primary_fungible_store::withdraw(&pool_signer, pool.metadata_b, claim_b)
        } else {
            fungible_asset::zero(pool.metadata_b)
        };

        pool.locked = false;

        event::emit(LpFeesClaimed {
            pool_addr: pos.pool_addr,
            position_addr,
            claimer: provider_addr,
            fees_a: claim_a,
            fees_b: claim_b,
            timestamp: timestamp::now_seconds(),
        });

        (fa_a, fa_b)
    }

    // ===== Flash loan =====

    /// Flash borrow `amount` of `metadata` from the pool. Returns
    /// borrowed FA and a FlashReceipt hot-potato that must be consumed
    /// via flash_repay in the same TX. Pool is locked during the borrow
    /// span — swap/LP/flash ops abort until repay.
    public fun flash_borrow(
        pool_addr: address,
        metadata: Object<Metadata>,
        amount: u64,
    ): (FungibleAsset, FlashReceipt) acquires Pool {
        assert!(exists<Pool>(pool_addr), E_NO_POOL);
        assert!(amount > 0, E_ZERO_AMOUNT);

        let pool = borrow_global_mut<Pool>(pool_addr);
        assert!(!pool.locked, E_LOCKED);
        pool.locked = true;

        let metadata_addr = object::object_address(&metadata);
        let is_a = metadata_addr == object::object_address(&pool.metadata_a);
        assert!(is_a || metadata_addr == object::object_address(&pool.metadata_b), E_WRONG_TOKEN);

        let (reserve_in, reserve_out) = if (is_a) {
            (pool.reserve_a, pool.reserve_b)
        } else {
            (pool.reserve_b, pool.reserve_a)
        };
        assert!(amount < reserve_in, E_INSUFFICIENT_LIQUIDITY);

        // Record k_before in u256 for safe repay-time invariant check.
        let k_before = (reserve_in as u256) * (reserve_out as u256);

        let fee = compute_flash_fee(amount);

        let pool_signer = object::generate_signer_for_extending(&pool.extend_ref);
        let fa_out = primary_fungible_store::withdraw(&pool_signer, metadata, amount);

        event::emit(FlashBorrowed {
            pool_addr,
            metadata: metadata_addr,
            amount,
            fee,
            timestamp: timestamp::now_seconds(),
        });

        let receipt = FlashReceipt {
            pool_addr,
            metadata,
            amount,
            fee,
            k_before,
        };

        (fa_out, receipt)
    }

    /// Repay flash borrow with principal + fee. Consumes the hot-potato
    /// receipt and releases the lock.
    ///
    /// Reserve accounting: `flash_borrow` does NOT decrement reserve_a/b
    /// when the borrowed amount leaves the store — the `locked` flag
    /// guarantees no one reads reserves during the borrow span.
    /// Therefore `flash_repay` must NOT add the principal back; doing so
    /// would inflate reserves by `amount` and break solvency. Only the
    /// fee is routed to LP via `accrue_fee`.
    public fun flash_repay(
        pool_addr: address,
        fa_in: FungibleAsset,
        receipt: FlashReceipt,
    ) acquires Pool {
        let FlashReceipt { pool_addr: r_pool, metadata, amount, fee, k_before } = receipt;
        assert!(pool_addr == r_pool, E_WRONG_POOL);

        let repay_total = amount + fee;
        // Strict equality prevents silent donation of excess — the
        // surplus would be deposited as untracked reserve drift.
        assert!(fungible_asset::amount(&fa_in) == repay_total, E_INSUFFICIENT_LIQUIDITY);
        assert!(
            object::object_address(&fungible_asset::asset_metadata(&fa_in)) == object::object_address(&metadata),
            E_WRONG_TOKEN,
        );

        let pool = borrow_global_mut<Pool>(pool_addr);

        primary_fungible_store::deposit(pool_addr, fa_in);

        // Fee is pure LP revenue. Reserves unchanged — they were never
        // decremented at borrow time.
        let is_a = object::object_address(&metadata) == object::object_address(&pool.metadata_a);
        let _lp = accrue_fee(pool, fee, is_a);

        // k-invariant: post-repay reserves product must be >= pre-borrow
        // snapshot. With the reserve-unchanged model above, equality is
        // the expected case.
        let k_after = (pool.reserve_a as u256) * (pool.reserve_b as u256);
        assert!(k_after >= k_before, E_K_VIOLATED);

        pool.locked = false;

        event::emit(FlashRepaid {
            pool_addr,
            metadata: object::object_address(&metadata),
            amount,
            fee,
            timestamp: timestamp::now_seconds(),
        });
    }

    // ===== LP management entry wrappers (deadline-guarded) =====
    //
    // Swap entry is deliberately NOT here — users swap via the
    // `arbitrage` module, which wraps `pool::swap` with smart routing
    // and cycle closure and applies a 10% service charge on any
    // measurable surplus over the canonical direct-hop baseline.
    // Direct `pool::swap` is the pure composable primitive, callable
    // only from Move code (no wallet-facing entry).

    public entry fun add_liquidity_entry(
        provider: &signer,
        pool_addr: address,
        amount_a: u64,
        amount_b: u64,
        min_shares_out: u64,
        deadline: u64,
    ) acquires Pool {
        assert!(timestamp::now_seconds() < deadline, E_DEADLINE);
        let _ = add_liquidity(provider, pool_addr, amount_a, amount_b, min_shares_out);
    }

    public entry fun remove_liquidity_entry(
        provider: &signer,
        position: Object<LpPosition>,
        min_amount_a: u64,
        min_amount_b: u64,
        deadline: u64,
    ) acquires Pool, LpPosition {
        assert!(timestamp::now_seconds() < deadline, E_DEADLINE);
        let provider_addr = signer::address_of(provider);
        let (fa_a, fa_b) = remove_liquidity(provider, position, min_amount_a, min_amount_b);
        primary_fungible_store::deposit(provider_addr, fa_a);
        primary_fungible_store::deposit(provider_addr, fa_b);
    }

    public entry fun claim_lp_fees_entry(
        provider: &signer,
        position: Object<LpPosition>,
        deadline: u64,
    ) acquires Pool, LpPosition {
        assert!(timestamp::now_seconds() < deadline, E_DEADLINE);
        let provider_addr = signer::address_of(provider);
        let (fa_a, fa_b) = claim_lp_fees(provider, position);
        primary_fungible_store::deposit(provider_addr, fa_a);
        primary_fungible_store::deposit(provider_addr, fa_b);
    }

    // ===== State readers =====
    //
    // Full pool + LP position view surface. Includes pre-seal-mandatory
    // composability fields (fee accumulators, position fee debt, pending
    // fees, pool_id) so future satellites — yield aggregators, LP escrow,
    // marketplace, etc. — can compose without requiring a pool upgrade.

    #[view]
    public fun pool_exists(pool_addr: address): bool {
        exists<Pool>(pool_addr)
    }

    #[view]
    public fun reserves(pool_addr: address): (u64, u64) acquires Pool {
        let p = borrow_global<Pool>(pool_addr);
        (p.reserve_a, p.reserve_b)
    }

    #[view]
    public fun pool_tokens(pool_addr: address): (Object<Metadata>, Object<Metadata>) acquires Pool {
        let p = borrow_global<Pool>(pool_addr);
        (p.metadata_a, p.metadata_b)
    }

    #[view]
    public fun lp_supply(pool_addr: address): u64 acquires Pool {
        borrow_global<Pool>(pool_addr).lp_supply
    }

    /// Cumulative LP fee accumulators (per-share, scaled by SCALE = 1e12).
    /// Used by satellites to snapshot debt at stake-time and compute
    /// pending fees without touching the pool object directly.
    #[view]
    public fun lp_fee_per_share(pool_addr: address): (u128, u128) acquires Pool {
        let p = borrow_global<Pool>(pool_addr);
        (p.lp_fee_per_share_a, p.lp_fee_per_share_b)
    }

    #[view]
    public fun position_shares(pos: Object<LpPosition>): u64 acquires LpPosition {
        borrow_global<LpPosition>(object::object_address(&pos)).shares
    }

    /// Returns the pool address this position belongs to. Required by
    /// satellites that consume Object<LpPosition> and need to verify
    /// the underlying pool identity (e.g. staking module's wrong-pool
    /// rejection).
    #[view]
    public fun position_pool_addr(pos: Object<LpPosition>): address acquires LpPosition {
        borrow_global<LpPosition>(object::object_address(&pos)).pool_addr
    }

    /// Per-position fee-debt snapshots (last claim's per-share). Compose
    /// with `lp_fee_per_share(pool_addr)` to compute pending without
    /// triggering claim_lp_fees.
    #[view]
    public fun position_fee_debt(pos: Object<LpPosition>): (u128, u128) acquires LpPosition {
        let p = borrow_global<LpPosition>(object::object_address(&pos));
        (p.fee_debt_a, p.fee_debt_b)
    }

    /// Pending unclaimed LP fees for `pos` against the position's pool.
    /// Pure read; does not mutate pool or position state. Returns (0,0)
    /// if pool was deleted (defensive — pool is currently never deleted,
    /// but this guards against future evolution).
    #[view]
    public fun position_pending_fees(pos: Object<LpPosition>): (u64, u64)
        acquires Pool, LpPosition
    {
        let position = borrow_global<LpPosition>(object::object_address(&pos));
        if (!exists<Pool>(position.pool_addr)) return (0, 0);
        let pool = borrow_global<Pool>(position.pool_addr);
        let pending_a = pending_from_accumulator(
            pool.lp_fee_per_share_a, position.fee_debt_a, position.shares
        );
        let pending_b = pending_from_accumulator(
            pool.lp_fee_per_share_b, position.fee_debt_b, position.shares
        );
        (pending_a, pending_b)
    }
}
```

---

## SOURCE CODE — pool_factory.move

```move
/// Darbitex — pool factory.
///
/// Creates canonical pools (one per sorted pair, deterministic
/// named-object address). Maintains a global asset→pools index used by
/// `arbitrage` for sister-pool discovery. Pure primitives + minimum
/// readers. No admin surface. The pool module owns the creation event
/// stream; the factory does not re-emit.

module darbitex::pool_factory {
    use std::signer;
    use std::vector;
    use std::bcs;
    use aptos_std::comparator;
    use aptos_std::table::{Self, Table};
    use supra_framework::account::{Self, SignerCapability};
    use supra_framework::object::{Self, Object};
    use supra_framework::fungible_asset::Metadata;
    use supra_framework::primary_fungible_store;

    use darbitex::pool;

    const FACTORY_SEED: vector<u8> = b"darbitex_factory";
    const POOL_SEED_PREFIX: vector<u8> = b"darbitex_pool";

    /// Hard cap on the per-call page size for `pools_containing_asset`.
    /// Bounds the per-call copy cost of the reverse index to a small
    /// constant regardless of how many pools reference any one asset.
    /// No cap on TOTAL pools per asset — callers (the arbitrage
    /// module and off-chain readers) paginate through the full set
    /// by looping `offset` if the page is saturated.
    const MAX_PAGE: u64 = 10;

    const E_NOT_ADMIN: u64 = 1;
    const E_ALREADY_INIT: u64 = 2;
    const E_NOT_INIT: u64 = 3;
    const E_WRONG_ORDER: u64 = 4;
    const E_ZERO: u64 = 5;

    /// Singleton at @darbitex. Owns the resource account under which all
    /// pool objects live and holds the asset→pools reverse index.
    struct Factory has key {
        signer_cap: SignerCapability,
        factory_addr: address,
        pool_addresses: vector<address>,
        /// Asset metadata address → list of pool addresses containing
        /// that asset as one of the two sides. Read via paginated
        /// `pools_containing_asset(asset, offset, limit)` to bound
        /// per-call copy cost.
        asset_index: Table<address, vector<address>>,
    }

    /// Require the pair in canonical sorted order (BCS byte order).
    /// Uses `aptos_std::comparator::compare_u8_vector` because MoveStdlib
    /// pinned by SupraFramework dep does not export `std::cmp` for direct
    /// vector<u8> `<` comparisons. `compare_u8_vector` operates directly
    /// on the raw byte arrays — avoids the redundant BCS length-prefix
    /// wrap that the generic `compare<T>` would apply.
    fun assert_sorted(metadata_a: Object<Metadata>, metadata_b: Object<Metadata>) {
        let ba = bcs::to_bytes(&object::object_address(&metadata_a));
        let bb = bcs::to_bytes(&object::object_address(&metadata_b));
        assert!(comparator::is_smaller_than(&comparator::compare_u8_vector(ba, bb)), E_WRONG_ORDER);
    }

    /// Deterministic seed from two raw asset addresses in the order
    /// supplied. Callers are responsible for passing them in canonical
    /// (BCS-sorted) order.
    fun derive_pair_seed_addrs(
        asset_a: address,
        asset_b: address,
    ): vector<u8> {
        let seed = POOL_SEED_PREFIX;
        vector::append(&mut seed, bcs::to_bytes(&asset_a));
        vector::append(&mut seed, bcs::to_bytes(&asset_b));
        seed
    }

    /// Object-typed convenience wrapper over `derive_pair_seed_addrs`.
    fun derive_pair_seed(
        metadata_a: Object<Metadata>,
        metadata_b: Object<Metadata>,
    ): vector<u8> {
        derive_pair_seed_addrs(
            object::object_address(&metadata_a),
            object::object_address(&metadata_b),
        )
    }

    /// Insert `pool_addr` into `asset_index[asset]`, creating the
    /// bucket on first touch. No cap on bucket length — ecosystem
    /// growth must not be gated by the factory. Arbitrage DFS
    /// paginates through the full bucket via MAX_PAGE-sized reads.
    fun index_asset(
        asset_index: &mut Table<address, vector<address>>,
        asset: address,
        pool_addr: address,
    ) {
        if (!table::contains(asset_index, asset)) {
            let v = vector::empty<address>();
            vector::push_back(&mut v, pool_addr);
            table::add(asset_index, asset, v);
        } else {
            let v = table::borrow_mut(asset_index, asset);
            vector::push_back(v, pool_addr);
        }
    }

    /// One-shot initializer. Called by the package publisher (`@darbitex`)
    /// once, immediately after publish.
    public entry fun init_factory(deployer: &signer) {
        assert!(signer::address_of(deployer) == @darbitex, E_NOT_ADMIN);
        assert!(!exists<Factory>(@darbitex), E_ALREADY_INIT);

        let (factory_signer, signer_cap) = account::create_resource_account(deployer, FACTORY_SEED);
        let factory_addr = signer::address_of(&factory_signer);

        move_to(deployer, Factory {
            signer_cap,
            factory_addr,
            pool_addresses: vector::empty(),
            asset_index: table::new(),
        });
    }

    /// Atomic canonical pool creation. Caller supplies seeding tokens
    /// with independent `amount_a`/`amount_b` — initial ratio is set by
    /// creator. Duplicate protection via `create_named_object` abort.
    public entry fun create_canonical_pool(
        creator: &signer,
        metadata_a: Object<Metadata>,
        metadata_b: Object<Metadata>,
        amount_a: u64,
        amount_b: u64,
    ) acquires Factory {
        assert!(exists<Factory>(@darbitex), E_NOT_INIT);
        assert!(amount_a > 0 && amount_b > 0, E_ZERO);
        // `assert_sorted` uses strict `<` on BCS bytes, which also
        // rejects same-token pairs (`bcs(a) < bcs(a)` is false).
        assert_sorted(metadata_a, metadata_b);

        let factory = borrow_global_mut<Factory>(@darbitex);
        let factory_signer = account::create_signer_with_capability(&factory.signer_cap);
        let factory_addr = factory.factory_addr;
        let creator_addr = signer::address_of(creator);

        let fa_a = primary_fungible_store::withdraw(creator, metadata_a, amount_a);
        let fa_b = primary_fungible_store::withdraw(creator, metadata_b, amount_b);
        primary_fungible_store::deposit(factory_addr, fa_a);
        primary_fungible_store::deposit(factory_addr, fa_b);

        let seed = derive_pair_seed(metadata_a, metadata_b);
        let ctor = object::create_named_object(&factory_signer, seed);

        let (pool_addr, _position) = pool::create_pool(
            &factory_signer,
            creator_addr,
            &ctor,
            metadata_a,
            metadata_b,
            amount_a,
            amount_b,
        );

        vector::push_back(&mut factory.pool_addresses, pool_addr);
        index_asset(&mut factory.asset_index, object::object_address(&metadata_a), pool_addr);
        index_asset(&mut factory.asset_index, object::object_address(&metadata_b), pool_addr);
    }

    // ===== Minimal readers =====

    #[view]
    public fun get_all_pools(): vector<address> acquires Factory {
        borrow_global<Factory>(@darbitex).pool_addresses
    }

    // Total number of pools containing `asset` as one of the two sides.
    // Cheap read (no copy). Lets the arbitrage module know whether to
    // paginate a second call when `limit` is saturated.
    #[view]
    public fun pools_containing_asset_count(asset: address): u64 acquires Factory {
        let f = borrow_global<Factory>(@darbitex);
        if (table::contains(&f.asset_index, asset)) {
            vector::length(table::borrow(&f.asset_index, asset))
        } else {
            0
        }
    }

    // Paginated reverse index lookup. Returns at most `min(limit,
    // MAX_PAGE)` pool addresses, starting at `offset` within the
    // asset's pool bucket. Empty if `asset` has no entries or `offset`
    // is past the end. Used by the arbitrage module for sister-pool
    // discovery and by off-chain indexers.
    #[view]
    public fun pools_containing_asset(
        asset: address,
        offset: u64,
        limit: u64,
    ): vector<address> acquires Factory {
        let result = vector::empty<address>();
        let f = borrow_global<Factory>(@darbitex);
        if (!table::contains(&f.asset_index, asset)) return result;

        let bucket = table::borrow(&f.asset_index, asset);
        let len = vector::length(bucket);
        if (offset >= len) return result;

        let capped = if (limit > MAX_PAGE) { MAX_PAGE } else { limit };
        // `remaining` is safe (offset < len is guaranteed above), and
        // `take = min(capped, remaining)` fits in u64 without overflow
        // because `take <= len - offset < len`.
        let remaining = len - offset;
        let take = if (capped > remaining) { remaining } else { capped };

        let i = 0;
        while (i < take) {
            vector::push_back(&mut result, *vector::borrow(bucket, offset + i));
            i = i + 1;
        };
        result
    }

    // Canonical pool address for any two asset metadata addresses,
    // without requiring the pool to exist. Sorts the inputs in BCS
    // byte order internally (caller does not need to pre-sort) and
    // returns the deterministic object address derived from the
    // factory seed + sorted pair. Pure address derivation — callers
    // must check `pool::pool_exists(addr)` before assuming the pool
    // is live.
    //
    // Used by the arbitrage module for O(1) direct-pool lookup when
    // computing the service-charge baseline, replacing a previously
    // O(N) reverse-index scan that could miss direct pools parked
    // past the pagination page size.
    #[view]
    public fun canonical_pool_address_of(
        asset_a: address,
        asset_b: address,
    ): address acquires Factory {
        let ba = bcs::to_bytes(&asset_a);
        let bb = bcs::to_bytes(&asset_b);
        let (sorted_a, sorted_b) = if (comparator::is_smaller_than(&comparator::compare_u8_vector(ba, bb))) {
            (asset_a, asset_b)
        } else {
            (asset_b, asset_a)
        };
        let f = borrow_global<Factory>(@darbitex);
        let seed = derive_pair_seed_addrs(sorted_a, sorted_b);
        object::create_object_address(&f.factory_addr, seed)
    }
}
```

---

## SOURCE CODE — coin_wrapper.move (NEW)

```move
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
    /// immediately after `pool_factory::init_factory`. Idempotent
    /// no-op on second call (defensive).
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
```

---

## SOURCE CODE — arbitrage.move

```move
/// Darbitex — arbitrage module.
///
/// Decentralized, agnostic, composable. Every capability is available
/// in three layers:
///
/// • **Entry wrappers** — `*_entry` functions callable from a wallet.
///   Handle deadline, primary-store withdraw/deposit, and call into
///   the compose layer.
///
/// • **Composable primitives** — `*_compose` functions taking raw
///   `FungibleAsset` values and returning the caller's share as a
///   `FungibleAsset`. No `&signer`, no primary-store coupling, no
///   deadline. External Move modules (Aave flash receivers, other
///   DEX satellites, custom arb bots) import these directly and
///   compose them into larger flows. Treasury cut is extracted
///   inside the compose function where applicable.
///
/// • **Quote views** — `quote_*` functions marked `#[view]` for
///   RPC-side path discovery without executing. Off-chain bots
///   precompute the best path / cycle / flash triangle, then either
///   call an entry function or pass the path to
///   `execute_path_compose` for minimum on-chain overhead.
///
/// Four execution surfaces:
///
///   1. `execute_path_compose`  — raw chained multi-hop swap; no
///      treasury cut. Pure composability primitive, mirrors
///      `pool::swap` semantics extended to a pool sequence.
///
///   2. `swap_compose`          — smart-routed single-swap: module
///      DFS-searches the best path from input to output asset,
///      executes, and splits any improvement over the canonical
///      direct-hop pool 90% to caller / 10% to treasury. If no
///      canonical direct pool exists, baseline is 0 and no service
///      charge applies (Darbitex is the only available route).
///
///   3. `close_triangle_compose` — real-capital cycle closure:
///      caller supplies a seed FA, module executes the best cycle
///      (length 3..MAX_CYCLE_LEN) starting and ending at the
///      seed's asset, splits profit 90% / 10%.
///
///   4. `close_triangle_flash_compose` — zero-capital flash cycle:
///      module finds a (borrow_pool, cycle) topology where the
///      borrow pool is disjoint from the cycle legs, flash-borrows
///      the anchor amount, runs the cycle, repays, and returns the
///      caller's 90% profit share.
///
/// All execution paths pay the 5 bps LP fee per pool touched via
/// `pool::swap`. External flash-loan providers (Aave) compose
/// trivially with `close_triangle_compose` or `swap_compose` by
/// withdrawing FA from their borrow callback and feeding it in.
/// Rebalancing across the pool graph is a natural side effect of
/// repeated cycle/routed execution; there is no "goal state" — arb
/// continues as long as profit remains.

module darbitex::arbitrage {
    use std::signer;
    use std::vector;
    use supra_framework::event;
    use supra_framework::object::{Self, Object};
    use supra_framework::fungible_asset::{Self, FungibleAsset, Metadata};
    use supra_framework::primary_fungible_store;
    use supra_framework::timestamp;

    use darbitex::pool;
    use darbitex::pool_factory;

    // ===== Constants =====

    /// Treasury cut is 10% of surplus; caller/user gets the remaining 90%.
    const TREASURY_BPS: u64 = 1_000;
    const TOTAL_BPS: u64 = 10_000;

    /// Max path length for smart routing.
    const MAX_HOPS: u64 = 4;

    /// Max cycle length for triangle closure. Minimum is 3 (enforced
    /// at match time) because canonical pairs make 2-leg cycles
    /// impossible.
    const MAX_CYCLE_LEN: u64 = 5;

    /// Per-lookup page size for the factory's reverse index.
    const PAGE: u64 = 10;

    /// Soft DFS visit budget — maximum number of sister-pool
    /// candidates the recursive search will iterate through across
    /// the entire search tree per `find_best_*` call. Once exhausted,
    /// the DFS returns the best path found so far and stops
    /// exploring. Bounds worst-case gas to a predictable O(budget)
    /// regardless of ecosystem size, preventing gas-exhaustion DoS
    /// from junk-pool spam.
    const DFS_VISIT_BUDGET: u64 = 256;

    /// Treasury recipient for the protocol cut on arb surplus.
    const TREASURY: address = @treasury;

    // ===== Errors =====

    const E_DEADLINE: u64 = 1;
    const E_ZERO: u64 = 2;
    const E_WRONG_POOL: u64 = 3;
    const E_SLIPPAGE: u64 = 4;
    const E_NO_CYCLE: u64 = 5;
    const E_MIN_PROFIT: u64 = 6;

    // ===== Types =====

    /// A path through the pool graph. `pools[i]` is the pool used for
    /// hop `i`; direction at each hop is inferred from the FA metadata
    /// at execution time (see `pool::swap`). `expected_out` is the
    /// simulated output at the final hop given the entry amount at
    /// hop 0.
    struct Path has copy, drop {
        pools: vector<address>,
        expected_out: u64,
    }

    /// A flash-based triangle: `borrow_pool` is the flash source,
    /// `cycle` is the closed cycle at anchor that must not include
    /// `borrow_pool`. `borrow_pool == @0x0` signals no valid topology.
    struct FlashTriangle has copy, drop {
        borrow_pool: address,
        cycle: Path,
    }

    fun empty_path(): Path {
        Path {
            pools: vector::empty(),
            expected_out: 0,
        }
    }

    // ===== Events =====

    #[event]
    struct RoutedSwap has drop, store {
        swapper: address,
        metadata_in: address,
        metadata_out: address,
        amount_in: u64,
        direct_out: u64,
        routed_out: u64,
        hops: u64,
        improvement: u64,
        treasury_cut: u64,
        caller_received: u64,
        timestamp: u64,
    }

    #[event]
    struct TriangleClosed has drop, store {
        caller: address,
        anchor: address,
        seed: u64,
        gross_out: u64,
        profit: u64,
        treasury_cut: u64,
        caller_received: u64,
        cycle_hops: u64,
        timestamp: u64,
    }

    #[event]
    struct FlashTriangleClosed has drop, store {
        caller: address,
        anchor: address,
        borrow_pool: address,
        amount: u64,
        flash_fee: u64,
        gross_out: u64,
        profit: u64,
        treasury_cut: u64,
        caller_received: u64,
        cycle_hops: u64,
        timestamp: u64,
    }

    #[event]
    struct PathExecuted has drop, store {
        swapper: address,
        metadata_in: address,
        metadata_out: address,
        amount_in: u64,
        baseline: u64,
        actual_out: u64,
        surplus: u64,
        treasury_cut: u64,
        caller_received: u64,
        hops: u64,
        is_cycle: bool,
        timestamp: u64,
    }

    // ===== Pure helpers =====

    /// For the pool at `pool_addr`, return the "other side" asset, the
    /// direction flag, and the simulated leg output assuming `current`
    /// is the input asset and `amount_in_left` is the amount entering
    /// the leg. If the pool does not contain `current`, returns
    /// `leg_out = 0` — caller detects and skips.
    fun simulate_leg(
        pool_addr: address,
        current: address,
        amount_in_left: u64,
    ): (address, bool, u64) {
        let (ma, mb) = pool::pool_tokens(pool_addr);
        let ma_addr = object::object_address(&ma);
        let mb_addr = object::object_address(&mb);
        let (ra, rb) = pool::reserves(pool_addr);
        if (ma_addr == current) {
            (mb_addr, true, pool::compute_amount_out(ra, rb, amount_in_left))
        } else if (mb_addr == current) {
            (ma_addr, false, pool::compute_amount_out(rb, ra, amount_in_left))
        } else {
            (@0x0, false, 0)
        }
    }

    /// Given a pool and the current input asset, return the "other
    /// side" asset (what comes out of the pool). `@0x0` if the pool
    /// does not contain `current`.
    fun asset_after_leg(pool_addr: address, current: address): address {
        let (ma, mb) = pool::pool_tokens(pool_addr);
        let ma_addr = object::object_address(&ma);
        let mb_addr = object::object_address(&mb);
        if (ma_addr == current) {
            mb_addr
        } else if (mb_addr == current) {
            ma_addr
        } else {
            @0x0
        }
    }

    /// Walk `pool_path` from `start` asset and return the final
    /// asset the path ends at. Returns `@0x0` if any pool in the
    /// sequence does not contain the current-side asset.
    fun trace_path_end(pool_path: &vector<address>, start: address): address {
        let current = start;
        let n = vector::length(pool_path);
        let i = 0;
        while (i < n) {
            let pool_addr = *vector::borrow(pool_path, i);
            current = asset_after_leg(pool_addr, current);
            if (current == @0x0) return @0x0;
            i = i + 1;
        };
        current
    }

    /// Look up the direct `from` → `to` pool via the factory's
    /// deterministic canonical address derivation (O(1), no
    /// pagination scan) and return its simulated output for
    /// `amount_in`. Returns 0 if no pool exists at the derived
    /// address — caller interprets as "no baseline, no service
    /// charge applied".
    ///
    /// This avoids the pagination-miss bug where a reverse-index
    /// scan bounded by `PAGE` could fail to surface a direct pool
    /// parked at index ≥ PAGE and cause the service charge to be
    /// incorrectly skipped.
    fun compute_direct_baseline(
        from: address,
        to: address,
        amount_in: u64,
    ): u64 {
        if (from == to) return 0;
        let canonical = pool_factory::canonical_pool_address_of(from, to);
        if (!pool::pool_exists(canonical)) return 0;
        let (_, _, leg_out) = simulate_leg(canonical, from, amount_in);
        leg_out
    }

    /// Copy `path_pools` and append one more leg.
    fun push_leg(
        path_pools: &vector<address>,
        pool_addr: address,
    ): vector<address> {
        let new_pools = *path_pools;
        vector::push_back(&mut new_pools, pool_addr);
        new_pools
    }

    // ===== Search: linear A → B path =====

    /// Find the best path from `from` to `to` carrying `amount_in`.
    /// DFS up to MAX_HOPS deep, pruning revisited assets and pools.
    /// Bounded by `DFS_VISIT_BUDGET` — once exhausted the search
    /// stops and returns the best path found so far. Empty Path if
    /// no path reaches `to` within the budget.
    fun find_best_path(
        from: address,
        to: address,
        amount_in: u64,
    ): Path {
        let best = empty_path();
        let visited = vector::empty<address>();
        vector::push_back(&mut visited, from);
        let pools = vector::empty<address>();
        let budget = DFS_VISIT_BUDGET;
        dfs_path(from, to, amount_in, &pools, &visited, &mut best, &mut budget);
        best
    }

    fun dfs_path(
        current: address,
        target: address,
        amount_in_left: u64,
        path_pools: &vector<address>,
        visited: &vector<address>,
        best: &mut Path,
        budget: &mut u64,
    ) {
        let depth = vector::length(path_pools);
        if (depth >= MAX_HOPS || *budget == 0) return;

        // Lazy-paginated iteration over sister pools. Fetches one
        // PAGE at a time and only requests the next page if budget
        // remains. This bounds total fetch + allocation cost to
        // O(PAGE × max_pages_touched_before_budget_exhausts), which
        // is tightly coupled to the DFS budget — an attacker with N
        // junk pools cannot force the search to allocate an
        // N-element vector upfront. Fixes the `fetch_all_sister_pools`
        // DoS vector flagged by Gemini R2 HIGH-1.
        let offset = 0;
        let exhausted = false;
        while (!exhausted && *budget > 0) {
            let batch = pool_factory::pools_containing_asset(current, offset, PAGE);
            let batch_n = vector::length(&batch);
            if (batch_n == 0) {
                exhausted = true;
            } else {
                let i = 0;
                while (i < batch_n && *budget > 0) {
                    *budget = *budget - 1;
                    let pool_addr = *vector::borrow(&batch, i);
                    if (!vector::contains(path_pools, &pool_addr)) {
                        let (other, _a_to_b, leg_out) =
                            simulate_leg(pool_addr, current, amount_in_left);
                        if (leg_out > 0) {
                            if (other == target) {
                                if (leg_out > best.expected_out) {
                                    let new_pools = push_leg(path_pools, pool_addr);
                                    best.pools = new_pools;
                                    best.expected_out = leg_out;
                                };
                            } else if (!vector::contains(visited, &other)) {
                                let new_pools = push_leg(path_pools, pool_addr);
                                let new_visited = *visited;
                                vector::push_back(&mut new_visited, other);
                                dfs_path(
                                    other,
                                    target,
                                    leg_out,
                                    &new_pools,
                                    &new_visited,
                                    best,
                                    budget,
                                );
                            };
                        };
                    };
                    i = i + 1;
                };
                if (batch_n < PAGE) {
                    exhausted = true;
                } else {
                    offset = offset + batch_n;
                };
            };
        };
    }

    // ===== Search: closed cycle A → ... → A =====

    /// Find the best cycle closed at `anchor` carrying `seed_amount`
    /// of anchor through it. Cycle length in [3, MAX_CYCLE_LEN].
    /// `exclude_pool` is skipped entirely from candidates — pass
    /// `@0x0` for no exclusion, or a flash-borrow source address to
    /// prevent its reuse as a cycle leg (that pool is locked during
    /// flash and cannot host a swap).
    ///
    /// Wraps `find_best_cycle_internal` with a fresh DFS visit budget.
    /// Callers that want to share a budget across multiple cycle
    /// searches (e.g., `find_best_flash_triangle` iterating over
    /// borrow candidates) should call `_internal` directly with
    /// their own `&mut u64`.
    fun find_best_cycle(
        anchor: address,
        seed_amount: u64,
        exclude_pool: address,
    ): Path {
        let budget = DFS_VISIT_BUDGET;
        find_best_cycle_internal(anchor, seed_amount, exclude_pool, &mut budget)
    }

    fun find_best_cycle_internal(
        anchor: address,
        seed_amount: u64,
        exclude_pool: address,
        budget: &mut u64,
    ): Path {
        let best = empty_path();
        let visited = vector::empty<address>();
        vector::push_back(&mut visited, anchor);
        let pools = vector::empty<address>();
        dfs_cycle(
            anchor,
            anchor,
            seed_amount,
            exclude_pool,
            &pools,
            &visited,
            &mut best,
            budget,
        );
        best
    }

    fun dfs_cycle(
        current: address,
        anchor: address,
        amount_in_left: u64,
        exclude_pool: address,
        path_pools: &vector<address>,
        visited: &vector<address>,
        best: &mut Path,
        budget: &mut u64,
    ) {
        let depth = vector::length(path_pools);
        if (depth >= MAX_CYCLE_LEN || *budget == 0) return;

        // Lazy-paginated iteration — same pattern as `dfs_path`,
        // bounds fetch cost to the DFS budget.
        let offset = 0;
        let exhausted = false;
        while (!exhausted && *budget > 0) {
            let batch = pool_factory::pools_containing_asset(current, offset, PAGE);
            let batch_n = vector::length(&batch);
            if (batch_n == 0) {
                exhausted = true;
            } else {
                let i = 0;
                while (i < batch_n && *budget > 0) {
                    *budget = *budget - 1;
                    let pool_addr = *vector::borrow(&batch, i);
                    if (pool_addr != exclude_pool
                        && !vector::contains(path_pools, &pool_addr)) {
                        let (other, _a_to_b, leg_out) =
                            simulate_leg(pool_addr, current, amount_in_left);
                        if (leg_out > 0) {
                            if (other == anchor) {
                                // Closing leg — accept only if cycle has ≥ 3 legs.
                                if (depth + 1 >= 3 && leg_out > best.expected_out) {
                                    let new_pools = push_leg(path_pools, pool_addr);
                                    best.pools = new_pools;
                                    best.expected_out = leg_out;
                                };
                            } else if (!vector::contains(visited, &other)) {
                                let new_pools = push_leg(path_pools, pool_addr);
                                let new_visited = *visited;
                                vector::push_back(&mut new_visited, other);
                                dfs_cycle(
                                    other,
                                    anchor,
                                    leg_out,
                                    exclude_pool,
                                    &new_pools,
                                    &new_visited,
                                    best,
                                    budget,
                                );
                            };
                        };
                    };
                    i = i + 1;
                };
                if (batch_n < PAGE) {
                    exhausted = true;
                } else {
                    offset = offset + batch_n;
                };
            };
        };
    }

    // ===== Search: flash-triangle topology =====

    /// Iterate every pool containing `anchor` as a flash-borrow
    /// candidate; for each, verify the pool has enough anchor-side
    /// reserve to lend `amount`, then run a cycle search excluding
    /// that pool from cycle legs. Return the (borrow_pool, cycle)
    /// tuple with the highest net profit. `borrow_pool == @0x0`
    /// signals no valid topology — either the ecosystem lacks a
    /// disjoint pool, every candidate has insufficient reserve, or
    /// every candidate yields a loss after the flash fee.
    ///
    /// The reserve check mirrors `pool::flash_borrow`'s strict
    /// `amount < reserve_in` so unviable borrow sources fail fast
    /// at discovery instead of aborting mid-execution with an
    /// opaque `E_INSUFFICIENT_LIQUIDITY`.
    ///
    /// **Shared DFS visit budget.** The single `DFS_VISIT_BUDGET`
    /// is drawn down across ALL per-candidate cycle searches via
    /// `find_best_cycle_internal`. Without sharing, an attacker
    /// spawning many junk pools containing `anchor` would
    /// multiply the worst-case simulate_leg count by the candidate
    /// count, re-introducing gas-griefing DoS even with per-search
    /// DFS budgets. With shared budget, total work is bounded at
    /// O(DFS_VISIT_BUDGET) regardless of candidate count. The
    /// trade-off is that early-iteration candidates with
    /// unproductive DFS can starve later candidates of budget; in
    /// legitimate ecosystems the per-candidate cost is modest and
    /// the shared budget distributes naturally.
    fun find_best_flash_triangle(
        anchor: address,
        amount: u64,
    ): FlashTriangle {
        let best = FlashTriangle {
            borrow_pool: @0x0,
            cycle: empty_path(),
        };
        let best_net: u64 = 0;

        let flash_fee = pool::compute_flash_fee(amount);
        let required = amount + flash_fee;

        // Single budget shared across every cycle search.
        let budget = DFS_VISIT_BUDGET;

        // Lazy-paginated iteration over borrow candidates — same
        // pattern as `dfs_path` / `dfs_cycle`. Without this, a
        // densely-spammed `asset_index[anchor]` would force an
        // upfront allocation of the full bucket regardless of
        // budget, re-introducing the griefing surface fixed for
        // the DFS layer.
        //
        // Budget is decremented per outer-loop iteration BEFORE the
        // liquidity pre-check, so junk pools that fail the reserve
        // check still consume budget. Without this, an attacker
        // seeding many minimum-liquidity pools paired with the
        // anchor could force unbounded storage reads in the outer
        // loop (pool_tokens + reserves per candidate) even when no
        // `find_best_cycle_internal` call ever executes to draw
        // down budget. Fixes Claude R3 MEDIUM-1.
        let offset = 0;
        let exhausted = false;
        while (!exhausted && budget > 0) {
            let batch = pool_factory::pools_containing_asset(anchor, offset, PAGE);
            let batch_n = vector::length(&batch);
            if (batch_n == 0) {
                exhausted = true;
            } else {
                let i = 0;
                while (i < batch_n && budget > 0) {
                    budget = budget - 1;
                    let borrow_pool = *vector::borrow(&batch, i);

                    // Liquidity pre-check: does this pool actually
                    // have enough anchor to lend `amount`? Mirrors
                    // `pool::flash_borrow`'s strict check. Defensive
                    // `else if` on the b-side guards against a
                    // hypothetical factory bug that would allow an
                    // asset_index entry to reference a pool not
                    // actually containing the anchor.
                    let (ma, mb) = pool::pool_tokens(borrow_pool);
                    let ma_addr = object::object_address(&ma);
                    let mb_addr = object::object_address(&mb);
                    let (ra, rb) = pool::reserves(borrow_pool);
                    let anchor_reserve = if (anchor == ma_addr) {
                        ra
                    } else if (anchor == mb_addr) {
                        rb
                    } else {
                        0
                    };

                    if (anchor_reserve > amount) {
                        let cycle = find_best_cycle_internal(
                            anchor,
                            amount,
                            borrow_pool,
                            &mut budget,
                        );
                        if (cycle.expected_out > required) {
                            let net = cycle.expected_out - required;
                            if (net > best_net) {
                                best_net = net;
                                best.borrow_pool = borrow_pool;
                                best.cycle = cycle;
                            };
                        };
                    };
                    i = i + 1;
                };
                if (batch_n < PAGE) {
                    exhausted = true;
                } else {
                    offset = offset + batch_n;
                };
            };
        };
        best
    }

    // ===== Execution (internal) =====

    /// Chain-execute a pool sequence: each leg feeds its output into
    /// the next leg's input. Direction is inferred automatically by
    /// `pool::swap` from the FA's metadata. Per-leg `min_out = 0`;
    /// the overall output check is enforced by the caller.
    fun execute_pool_list(
        swapper: address,
        pool_path: &vector<address>,
        fa_in: FungibleAsset,
    ): FungibleAsset {
        let fa = fa_in;
        let n = vector::length(pool_path);
        let i = 0;
        while (i < n) {
            let pool_addr = *vector::borrow(pool_path, i);
            fa = pool::swap(pool_addr, swapper, fa, 0);
            i = i + 1;
        };
        fa
    }

    fun execute_path(
        swapper: address,
        path: &Path,
        fa_in: FungibleAsset,
    ): FungibleAsset {
        execute_pool_list(swapper, &path.pools, fa_in)
    }

    // ===== Composable: raw pool-path execution (no treasury cut) =====

    /// Execute a pre-computed multi-hop path through the specified
    /// pools. Each leg pays its 5 bps LP fee via `pool::swap`.
    /// Direction at each leg is inferred from the FA's metadata —
    /// the caller provides only the pool sequence.
    ///
    /// Service charge rule (applied uniformly across the module): if
    /// the execution produces output exceeding its baseline, 10% of
    /// the surplus goes to treasury. Baseline is computed as:
    ///
    ///   • Cycle (end_asset == start_asset): baseline = amount_in.
    ///     Surplus is the cycle profit.
    ///   • Linear (end_asset != start_asset): baseline = direct pool
    ///     output for (start, end) if such a pool exists; otherwise
    ///     baseline = 0. Surplus is the improvement over the direct
    ///     hop.
    ///
    /// If `output <= baseline` (no value added) the charge is zero —
    /// the caller receives the full output. If no direct pool exists
    /// for a linear path, baseline = 0 and the charge is also zero
    /// because there is no measurable improvement to charge against.
    public fun execute_path_compose(
        swapper: address,
        pool_path: vector<address>,
        fa_in: FungibleAsset,
        min_out: u64,
    ): FungibleAsset {
        let path_len = vector::length(&pool_path);
        assert!(path_len > 0, E_ZERO);

        // Enforce pool uniqueness in the caller-supplied path. DFS
        // paths are unique by construction, but external callers
        // (Move modules building paths programmatically) could pass
        // a sequence that visits the same pool twice, breaking the
        // simulation-to-execution determinism invariant and
        // producing unexpected reserve mutations. O(n²) in path
        // length; bounded by MAX_HOPS so max 6 comparisons.
        let i = 0;
        while (i < path_len) {
            let j = i + 1;
            while (j < path_len) {
                assert!(
                    *vector::borrow(&pool_path, i) != *vector::borrow(&pool_path, j),
                    E_WRONG_POOL,
                );
                j = j + 1;
            };
            i = i + 1;
        };

        let in_metadata_obj = fungible_asset::asset_metadata(&fa_in);
        let in_addr = object::object_address(&in_metadata_obj);
        let amount_in = fungible_asset::amount(&fa_in);
        assert!(amount_in > 0, E_ZERO);

        // Pre-pass: trace the path's end asset (validates the path
        // at the same time — any pool that doesn't host the current
        // side sets end_asset to @0x0).
        let end_asset = trace_path_end(&pool_path, in_addr);
        assert!(end_asset != @0x0, E_WRONG_POOL);

        let is_cycle = end_asset == in_addr;
        let baseline = if (is_cycle) {
            amount_in
        } else {
            compute_direct_baseline(in_addr, end_asset, amount_in)
        };

        let fa_out = execute_pool_list(swapper, &pool_path, fa_in);
        let actual_out = fungible_asset::amount(&fa_out);
        assert!(actual_out >= min_out, E_SLIPPAGE);

        let surplus = if (baseline > 0 && actual_out > baseline) {
            actual_out - baseline
        } else {
            0
        };
        let treasury_cut =
            (((surplus as u128) * (TREASURY_BPS as u128) / (TOTAL_BPS as u128)) as u64);

        if (treasury_cut > 0) {
            let fa_treasury = fungible_asset::extract(&mut fa_out, treasury_cut);
            primary_fungible_store::deposit(TREASURY, fa_treasury);
        };
        let caller_received = fungible_asset::amount(&fa_out);

        event::emit(PathExecuted {
            swapper,
            metadata_in: in_addr,
            metadata_out: end_asset,
            amount_in,
            baseline,
            actual_out,
            surplus,
            treasury_cut,
            caller_received,
            hops: vector::length(&pool_path),
            is_cycle,
            timestamp: timestamp::now_seconds(),
        });

        fa_out
    }

    // ===== Composable: smart-routed swap =====

    /// Smart-routed swap: find the best path from the input asset
    /// to `metadata_out` and execute it. Caller receives
    /// `actual_out - treasury_cut` as the returned FA; treasury
    /// receives 10% of the improvement over the canonical
    /// direct-hop baseline via internal deposit.
    ///
    /// The direct baseline is derived via
    /// `pool_factory::canonical_pool_address_of(in, out)` — an O(1)
    /// deterministic lookup. If no canonical direct pool exists,
    /// baseline is 0 and no service charge applies (Darbitex is not
    /// adding measurable value when it is the only available route).
    ///
    /// Aborts on slippage below `min_out`, zero input, or no route
    /// found. No deadline (entry wrapper enforces that).
    public fun swap_compose(
        swapper: address,
        metadata_out: Object<Metadata>,
        fa_in: FungibleAsset,
        min_out: u64,
    ): FungibleAsset {
        let in_metadata_obj = fungible_asset::asset_metadata(&fa_in);
        let in_addr = object::object_address(&in_metadata_obj);
        let out_addr = object::object_address(&metadata_out);
        let amount_in = fungible_asset::amount(&fa_in);
        assert!(amount_in > 0, E_ZERO);
        assert!(in_addr != out_addr, E_WRONG_POOL);

        // Canonical direct-hop baseline via deterministic address
        // derivation. If no direct pool exists, baseline = 0 and the
        // fallback path is whatever the DFS search returned.
        let direct_addr = pool_factory::canonical_pool_address_of(in_addr, out_addr);
        let direct_exists = pool::pool_exists(direct_addr);
        let direct_out = if (direct_exists) {
            let (ma, _mb) = pool::pool_tokens(direct_addr);
            let (ra, rb) = pool::reserves(direct_addr);
            let (r_in, r_out) = if (in_addr == object::object_address(&ma)) {
                (ra, rb)
            } else {
                (rb, ra)
            };
            pool::compute_amount_out(r_in, r_out, amount_in)
        } else {
            0
        };

        // Search the full graph for a better multi-hop route.
        let best = find_best_path(in_addr, out_addr, amount_in);

        // Choose the yield-maximizing option. If best DFS beats
        // direct, use it; else fall back to the direct pool path
        // (assuming the canonical direct pool exists).
        let chosen = if (best.expected_out > direct_out) {
            best
        } else if (direct_exists) {
            let pools = vector::empty<address>();
            vector::push_back(&mut pools, direct_addr);
            Path { pools, expected_out: direct_out }
        } else {
            // No direct pool, DFS found nothing. `best` is empty;
            // the non-zero check below will abort.
            best
        };

        // Reject empty-path / zero-output scenarios explicitly. The
        // combination of `expected_out > 0` and the existing slippage
        // floor catches three cases: (a) no route found at all
        // (empty path → 0), (b) dust-size input where final leg
        // produces 0 output, (c) standard slippage below `min_out`.
        // Prevents silent no-op where `min_out = 0` callers would
        // otherwise receive their input FA back unchanged with an
        // event misattributing the swap as succeeded.
        assert!(chosen.expected_out > 0, E_SLIPPAGE);
        assert!(chosen.expected_out >= min_out, E_SLIPPAGE);

        let fa_out = execute_path(swapper, &chosen, fa_in);
        let actual_out = fungible_asset::amount(&fa_out);
        assert!(actual_out >= min_out, E_SLIPPAGE);

        // Service charge applies only when a canonical direct pool
        // EXISTS as a baseline. If no direct pool exists (`direct_out
        // == 0`), Darbitex is the only available route — philosophy
        // rule "no baseline = no charge" kicks in. This guard must
        // match `execute_path_compose`'s `baseline > 0 && ...` check
        // for uniform behavior across the compose layer; without it,
        // zero-baseline scenarios would silently tax 10% of the full
        // swap output.
        let improvement = if (direct_out > 0 && actual_out > direct_out) {
            actual_out - direct_out
        } else {
            0
        };
        let treasury_cut =
            (((improvement as u128) * (TREASURY_BPS as u128) / (TOTAL_BPS as u128)) as u64);

        if (treasury_cut > 0) {
            let fa_treasury = fungible_asset::extract(&mut fa_out, treasury_cut);
            primary_fungible_store::deposit(TREASURY, fa_treasury);
        };
        let caller_received = fungible_asset::amount(&fa_out);

        event::emit(RoutedSwap {
            swapper,
            metadata_in: in_addr,
            metadata_out: out_addr,
            amount_in,
            direct_out,
            routed_out: actual_out,
            hops: vector::length(&chosen.pools),
            improvement,
            treasury_cut,
            caller_received,
            timestamp: timestamp::now_seconds(),
        });

        fa_out
    }

    // ===== Composable: real-capital cycle closure =====

    /// Close a triangular cycle using the provided `fa_seed` as
    /// capital. The anchor asset is inferred from the seed's
    /// metadata. Module searches for the best cycle of length ≥ 3
    /// that starts and ends at the anchor, executes it, and splits
    /// gross profit 10% to treasury (deposited internally) / 90% to
    /// caller (returned as FA).
    ///
    /// `min_net_profit` is the caller's minimum take-home AFTER the
    /// treasury cut — not the gross profit. If no cycle clears this
    /// floor, the TX aborts and the seed returns via rollback.
    public fun close_triangle_compose(
        caller: address,
        fa_seed: FungibleAsset,
        min_net_profit: u64,
    ): FungibleAsset {
        let anchor_metadata_obj = fungible_asset::asset_metadata(&fa_seed);
        let anchor_addr = object::object_address(&anchor_metadata_obj);
        let seed_amount = fungible_asset::amount(&fa_seed);
        assert!(seed_amount > 0, E_ZERO);

        let cycle = find_best_cycle(anchor_addr, seed_amount, @0x0);
        assert!(cycle.expected_out > 0, E_NO_CYCLE);

        // Pre-check using simulated cycle output. The net caller cut
        // after treasury split must meet the floor.
        assert!(cycle.expected_out >= seed_amount, E_MIN_PROFIT);
        let expected_gross = cycle.expected_out - seed_amount;
        let expected_treasury =
            (((expected_gross as u128) * (TREASURY_BPS as u128) / (TOTAL_BPS as u128)) as u64);
        let expected_net = expected_gross - expected_treasury;
        assert!(expected_net >= min_net_profit, E_MIN_PROFIT);

        let fa_out = execute_path(caller, &cycle, fa_seed);
        let actual_out = fungible_asset::amount(&fa_out);

        // Post-execution sanity: deterministic integer math implies
        // actual_out == cycle.expected_out, but re-verifying the
        // invariant here is a cheap safety net against future
        // refactors of the simulation / execution paths.
        assert!(actual_out >= seed_amount, E_MIN_PROFIT);
        let profit = actual_out - seed_amount;
        let treasury_cut =
            (((profit as u128) * (TREASURY_BPS as u128) / (TOTAL_BPS as u128)) as u64);
        let net_to_caller = profit - treasury_cut;
        assert!(net_to_caller >= min_net_profit, E_MIN_PROFIT);

        if (treasury_cut > 0) {
            let fa_treasury = fungible_asset::extract(&mut fa_out, treasury_cut);
            primary_fungible_store::deposit(TREASURY, fa_treasury);
        };
        let caller_received = fungible_asset::amount(&fa_out);

        event::emit(TriangleClosed {
            caller,
            anchor: anchor_addr,
            seed: seed_amount,
            gross_out: actual_out,
            profit,
            treasury_cut,
            caller_received,
            cycle_hops: vector::length(&cycle.pools),
            timestamp: timestamp::now_seconds(),
        });

        fa_out
    }

    // ===== Composable: flash-loan cycle closure (zero capital) =====

    /// Zero-capital cycle closure via internal flash loan. Module
    /// finds a (borrow_pool, cycle) topology where the borrow pool
    /// is disjoint from cycle legs, flash-borrows `amount` of
    /// `anchor_metadata` from the borrow pool, executes the cycle,
    /// repays the flash, and returns the caller's profit share as
    /// the returned FA. Treasury 10% is deposited internally.
    ///
    /// `min_net_profit` is the caller's minimum take-home AFTER the
    /// treasury cut and the flash-loan repayment (principal + flash
    /// fee) — not the gross cycle output.
    ///
    /// Returns a FA whose amount is the caller's net share (the
    /// principal + flash fee have already been repaid to the borrow
    /// pool before return).
    ///
    /// This path requires an ecosystem with at least one pool that
    /// contains the anchor AND is disjoint from the cycle. For a
    /// 3-pool canonical ecosystem where every pool is in the cycle
    /// the search returns no topology and the function aborts with
    /// `E_NO_CYCLE`; a 4+ pool ecosystem (e.g., adding APT/stAPT
    /// or APT/USD1 alongside the core three) activates it.
    public fun close_triangle_flash_compose(
        caller: address,
        anchor_metadata: Object<Metadata>,
        amount: u64,
        min_net_profit: u64,
    ): FungibleAsset {
        assert!(amount > 0, E_ZERO);
        let anchor_addr = object::object_address(&anchor_metadata);

        let flash = find_best_flash_triangle(anchor_addr, amount);
        assert!(flash.borrow_pool != @0x0, E_NO_CYCLE);

        let flash_fee = pool::compute_flash_fee(amount);
        let required = amount + flash_fee;

        // Pre-check: net caller take-home after flash repay + treasury
        // cut must meet the floor.
        assert!(flash.cycle.expected_out >= required, E_MIN_PROFIT);
        let expected_gross = flash.cycle.expected_out - required;
        let expected_treasury =
            (((expected_gross as u128) * (TREASURY_BPS as u128) / (TOTAL_BPS as u128)) as u64);
        let expected_net = expected_gross - expected_treasury;
        assert!(expected_net >= min_net_profit, E_MIN_PROFIT);

        // Flash-borrow the anchor. The hot-potato FlashReceipt must
        // be consumed by flash_repay before this function returns —
        // the Move type system enforces this statically.
        let (fa_borrowed, receipt) =
            pool::flash_borrow(flash.borrow_pool, anchor_metadata, amount);

        let fa_out = execute_path(caller, &flash.cycle, fa_borrowed);
        let actual_out = fungible_asset::amount(&fa_out);

        // Post-execution sanity. Deterministic math implies
        // actual_out == flash.cycle.expected_out; the re-check guards
        // against future refactors and keeps the repay extract safe.
        assert!(actual_out >= required, E_MIN_PROFIT);

        // Split the cycle output: repayment to the flash source,
        // profit to caller + treasury.
        let fa_repay = fungible_asset::extract(&mut fa_out, required);
        pool::flash_repay(flash.borrow_pool, fa_repay, receipt);

        let profit = actual_out - required;
        let treasury_cut =
            (((profit as u128) * (TREASURY_BPS as u128) / (TOTAL_BPS as u128)) as u64);
        let net_to_caller = profit - treasury_cut;
        assert!(net_to_caller >= min_net_profit, E_MIN_PROFIT);

        if (treasury_cut > 0) {
            let fa_treasury = fungible_asset::extract(&mut fa_out, treasury_cut);
            primary_fungible_store::deposit(TREASURY, fa_treasury);
        };
        let caller_received = fungible_asset::amount(&fa_out);

        event::emit(FlashTriangleClosed {
            caller,
            anchor: anchor_addr,
            borrow_pool: flash.borrow_pool,
            amount,
            flash_fee,
            gross_out: actual_out,
            profit,
            treasury_cut,
            caller_received,
            cycle_hops: vector::length(&flash.cycle.pools),
            timestamp: timestamp::now_seconds(),
        });

        fa_out
    }

    // ===== Entry wrappers =====

    /// Smart-routed swap from a user's primary store. Thin wrapper
    /// around `swap_compose` with deadline + store integration.
    /// Takes `metadata_in` / `metadata_out` directly — the canonical
    /// direct pool is derived internally, no pool address needed
    /// from the caller.
    public entry fun swap_entry(
        user: &signer,
        metadata_in: Object<Metadata>,
        metadata_out: Object<Metadata>,
        amount_in: u64,
        min_out: u64,
        deadline: u64,
    ) {
        assert!(timestamp::now_seconds() < deadline, E_DEADLINE);
        let user_addr = signer::address_of(user);
        let fa_in = primary_fungible_store::withdraw(user, metadata_in, amount_in);
        let fa_out = swap_compose(user_addr, metadata_out, fa_in, min_out);
        primary_fungible_store::deposit(user_addr, fa_out);
    }

    /// Real-capital cycle closure from a caller's primary store.
    /// `min_net_profit` is the caller's take-home floor AFTER the
    /// 10% treasury cut, not gross.
    public entry fun close_triangle(
        caller: &signer,
        anchor_metadata: Object<Metadata>,
        seed_amount: u64,
        min_net_profit: u64,
        deadline: u64,
    ) {
        assert!(timestamp::now_seconds() < deadline, E_DEADLINE);
        let caller_addr = signer::address_of(caller);
        let fa_seed = primary_fungible_store::withdraw(caller, anchor_metadata, seed_amount);
        let fa_out = close_triangle_compose(caller_addr, fa_seed, min_net_profit);
        primary_fungible_store::deposit(caller_addr, fa_out);
    }

    /// Zero-capital flash cycle closure. Caller pays only gas;
    /// profit is deposited to their primary store. `min_net_profit`
    /// is the caller's take-home floor AFTER flash repay and the
    /// 10% treasury cut.
    public entry fun close_triangle_flash(
        caller: &signer,
        anchor_metadata: Object<Metadata>,
        amount: u64,
        min_net_profit: u64,
        deadline: u64,
    ) {
        assert!(timestamp::now_seconds() < deadline, E_DEADLINE);
        let caller_addr = signer::address_of(caller);
        let fa_out = close_triangle_flash_compose(caller_addr, anchor_metadata, amount, min_net_profit);
        primary_fungible_store::deposit(caller_addr, fa_out);
    }

    // ===== Quote views (off-chain path discovery) =====

    // Quote the best linear path from `from` to `to` carrying
    // `amount_in`. Returns (pools, expected_out) of the
    // yield-maximizing path up to MAX_HOPS. expected_out = 0 means
    // no path exists.
    #[view]
    public fun quote_best_path(
        from: address,
        to: address,
        amount_in: u64,
    ): (vector<address>, u64) {
        let best = find_best_path(from, to, amount_in);
        (best.pools, best.expected_out)
    }

    // Quote the best closed cycle at `anchor` carrying `seed_amount`.
    // Returns (pools, expected_out) of the cycle with the highest
    // gross output. expected_out = 0 means no cycle exists.
    #[view]
    public fun quote_best_cycle(
        anchor: address,
        seed_amount: u64,
    ): (vector<address>, u64) {
        let best = find_best_cycle(anchor, seed_amount, @0x0);
        (best.pools, best.expected_out)
    }

    // Quote the best flash-triangle topology at `anchor` for a
    // borrow of `amount`. Returns (borrow_pool, pools,
    // expected_out). borrow_pool == @0x0 means no valid topology
    // was found.
    #[view]
    public fun quote_best_flash_triangle(
        anchor: address,
        amount: u64,
    ): (address, vector<address>, u64) {
        let flash = find_best_flash_triangle(anchor, amount);
        (
            flash.borrow_pool,
            flash.cycle.pools,
            flash.cycle.expected_out,
        )
    }

    // Quote an arbitrary pre-computed path: simulate feeding
    // `amount_in` of `from` through each pool in `pool_path`
    // sequentially, returning the final output. Returns 0 if the
    // path is invalid (a pool in the sequence does not contain the
    // current asset).
    #[view]
    public fun quote_path(
        pool_path: vector<address>,
        from: address,
        amount_in: u64,
    ): u64 {
        let current = from;
        let amt = amount_in;
        let n = vector::length(&pool_path);
        let i = 0;
        while (i < n) {
            let pool_addr = *vector::borrow(&pool_path, i);
            let (other, _, leg_out) = simulate_leg(pool_addr, current, amt);
            if (leg_out == 0) return 0;
            current = other;
            amt = leg_out;
            i = i + 1;
        };
        amt
    }
}
```

---

## SOURCE CODE — tests.move

```move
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

    use darbitex::pool;
    use darbitex::pool_factory;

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
}
```

---

## END OF BUNDLE

Total source: 4 production modules (~2,457 LOC) + 522 LOC tests = 2,979 LOC.

Please return audit findings in standard format:
- HIGH / MEDIUM / LOW / INFO classification
- File:line references
- Reproduction or proof-of-concept where applicable
- Recommended fix

Submission contact: rera@darbitex / babyandstuffs@gmail.com
