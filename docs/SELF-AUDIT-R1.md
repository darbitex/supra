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
