# Darbitex Supra v0.2.1 — Self-Audit

**Date**: 2026-04-30
**Verdict**: GREEN — ready for mainnet deploy
**Code state**: post-patch, 46/46 tests pass, on-chain testnet regression verified (5 bps still computes exactly)

---

## Patch verification: each of 9 R1 items

### 1. M-1 [TESTS] +21 tests covering arbitrage + coin_wrapper + 4 views

**Coverage check**:
- `arbitrage` (10 tests): `swap_compose` × 3 (direct-only, zero-input, no-path), `execute_path_compose` × 3 (long, dup, empty), `close_triangle` × 1 (no-cycle abort), `close_triangle_flash` × 1 (no-topology abort), `quote_best_*` × 2
- `coin_wrapper` (6 tests): `init_*` × 3 (success, double-call, non-admin), `wrap_unwrap_roundtrip`, `create_fungible_asset_idempotent`, `is_wrapper_view`
- Composability views (5 tests): `lp_fee_per_share` × 2 (zero start, increases after swap), `position_pool_addr`, `position_fee_debt`, `position_pending_fees`

**Friend gate for tests**: added `#[test_only] friend darbitex::tests` in `coin_wrapper.move` — production friend list (`darbitex::arbitrage`) untouched.

**Untested**: `position_pending_fees` deleted-pool branch (`if (!exists<Pool>) return (0,0)`) — defensive guard for hypothetical future evolution; pool deletion is not currently exposed. Acceptable.

**Status**: GREEN

### 2. L-1 [OVERFLOW] u128 intermediate in `pool::swap` fee math

**Code**: `pool.move:389`
```move
let fee = (((amount_in as u128) * (SWAP_FEE_BPS as u128) / (BPS_DENOM as u128)) as u64);
```
**Math bound**: `amount_in ≤ u64::MAX` (=2^64-1), SWAP_FEE_BPS=5, product ≤ 5×2^64 < 2^67 < u128::MAX (=2^128-1). Final cast safe because `fee ≤ amount_in ≤ u64::MAX` (integer floor of x×0.0005).
**Consistency**: matches `compute_flash_fee` (line 203) and `compute_amount_out` (line 192) wide-int patterns.
**Test impact**: existing tests still pass — math result identical for in-range inputs.

**Status**: GREEN

### 3. LOW-001 [OVERFLOW] `flash_repay` repay_total guard

**Code**: `pool.move:711-715`
```move
assert!(amount <= U64_MAX - fee, E_ARITHMETIC_OVERFLOW);
let repay_total = amount + fee;
```
**New error code**: `E_ARITHMETIC_OVERFLOW: u64 = 15` (next available)
**Reachability**: triggered only at adversarial `reserve_in` near u64::MAX (>1e19 raw units, ~1e11 tokens at 8-dec). Practically unreachable. Defensive.
**Test impact**: existing flash tests still pass — bounds never tripped at test scales.

**Status**: GREEN

### 4. L-1 [REFACTOR] `compute_surplus_and_cut` helper extracted

**Code**: `arbitrage.move:309-321`
```move
fun compute_surplus_and_cut(baseline: u64, actual: u64): (u64, u64) {
    if (baseline == 0 || actual <= baseline) {
        (0, 0)
    } else {
        let surplus = actual - baseline;
        let cut = (((surplus as u128) * (TREASURY_BPS as u128) / (TOTAL_BPS as u128)) as u64);
        (surplus, cut)
    }
}
```
**Sites refactored**:
- `execute_path_compose` (line ~742) ✓
- `swap_compose` (line ~876) ✓ — also wired to `compute_direct_baseline` for BASELINE_MIN_LP guard
- `close_triangle_compose` (line ~932 + ~948) ✓ — pre-check + post-execution
- `close_triangle_flash_compose` (line ~1014 + ~1037) ✓ — pre-check + post-execution

**Behavior preservation**: tested via 46/46 unit tests + on-chain regression (5 bps swap still produces exact expected fee_per_share delta of 454,954,914).

**Status**: GREEN

### 5. INFO-K1 [DOC] `init_wrapper` comment fix

**Code**: `coin_wrapper.move:60-63` — comment now says "Aborts with `E_ALREADY_INIT` if called a second time" (matches actual abort behavior).
**Test**: `coin_wrapper_init_double_call_aborts` confirms abort_code=2 ✓

**Status**: GREEN

### 6. L-1 [BOUND] `MAX_EXEC_PATH_LEN = 32` in `execute_path_compose`

**Code**: `arbitrage.move:93-98` constant + assertion at line ~715
```move
const MAX_EXEC_PATH_LEN: u64 = 32;
assert!(path_len <= MAX_EXEC_PATH_LEN, E_WRONG_POOL);
```
**Test**: `arbitrage_execute_path_compose_rejects_long_path` builds 33-element path, expects abort_code=3 (E_WRONG_POOL) ✓
**Note**: shares E_WRONG_POOL with duplicate-pool check (defensive — both are caller-supplied path errors). Length check fires first (line 716 vs dup loop at 722).

**Status**: GREEN

### 7. L-4 [DOC] `flash_repay` k-invariant defense-in-depth comment

**Code**: `pool.move:738-746` — comment now clarifies that `k_after == k_before` is expected under reserve-unchanged design; assertion is defense-in-depth against future refactors.
**Real security guards**: hot-potato no-abilities, strict-equality repay amount, asset-type match.

**Status**: GREEN

### 8. INFO-4 [DOC] FA-only entries comment in arbitrage

**Code**: `arbitrage.move:103-114` — module-level comment block clarifies v0.2.0 entry layer is FA-only, Coin entries deferred to v0.3.0 via `coin_wrapper::wrap`/`unwrap`.

**Status**: GREEN

### 9. L-3 [GUARD] `BASELINE_MIN_LP = 1_000_000` guard

**Code**: `arbitrage.move:100-105` constant + check in `compute_direct_baseline` at line ~298.
**Behavior**: rejects thin canonical baseline pools (lp_supply < 1M) from anchoring service-charge surplus comparison.
**Trade-off accepted**: thin legitimate pools won't generate treasury cut until LP grows past 1M. Mainstream pools (SUPRA/dexUSDC etc.) will easily exceed 1M raw units.
**Defensive correctness**: separates path-selection `direct_out` (raw quote, used for routing) from service-charge `baseline` (LP-guarded, used for cut math). Thin pools are still usable for swaps; just don't anchor cuts.

**Status**: GREEN

---

## Cross-cutting checks

### Compile + tests
- `aptos move test` → 46/46 PASS (was 25/25)
- All new tests use `#[expected_failure(abort_code = N, location = ...)]` with explicit error codes
- No state leak between tests (each test calls `setup` independently with fresh signers)

### On-chain regression
- Testnet upgrade tx `0xc7c1ff2e1617abe5366eb9239463d15909a8e4c473f0bfbe0a7d3e5082da5a11` Success, gas 757
- 5 bps verification swap post-upgrade tx `0xad337ceaf40bc0dc7ee16ca405eeb2c2feba3ccc198061359cff978990ea0caf`
- fee_per_share delta = 454,954,914 = exact match for 5 bps formula (vs 90,990,982 if 1 bps was somehow restored)
- v0.2.0 → v0.2.1 transition is bytecode-compatible: same struct layouts, same public fn signatures

### No regression in audited surfaces
- Hot-potato `FlashReceipt` no-abilities ✓
- k-invariant check still present (commented as defense-in-depth) ✓
- MINIMUM_LIQUIDITY=1000 lock ✓
- Lock-flag reentrancy guard ✓
- Position fee_debt initialization ✓
- Deadline checks on all entry wrappers ✓
- Composability ABI to LP locker + LP staking unchanged ✓

### v0.2.1 surface deltas vs v0.2.0
- 1 new fn: `compute_surplus_and_cut` (private)
- 2 new constants: `MAX_EXEC_PATH_LEN`, `BASELINE_MIN_LP`
- 1 new error code: `E_ARITHMETIC_OVERFLOW`
- 0 new public entries
- 0 new public functions exposed to satellites
- 0 struct field changes
- 0 ABI changes for `pool::*` (locker/staking compatibility preserved)

---

## Verdict

**GREEN — proceed to mainnet deploy.**

R2 external audit will run **post-mainnet** in parallel with normal monitoring. Compatible upgrade policy means any future findings can be patched via 3/5 multisig vote without redeploy.
