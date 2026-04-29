# External Audit R1 — Claude (Anthropic), Opus 4.7

**Date received**: 2026-04-30
**Verdict**: GREEN (with one MEDIUM that blocks R2, not R1)
**Severity counts**: 0 HIGH / **1 MEDIUM** / 4 LOW / 9 INFO

**Most rigorous audit so far** — caught test-coverage gap that 5 prior LLMs + self-audit all missed.

---

## Verdict

> "Darbitex Supra v0.2.0 inherits the architectural quality of its Aptos lineage. The Aptos→Supra translation is mechanical and exhaustive. The new `coin_wrapper` is correctly designed for friend-only access and 1:1 wrap/unwrap invariant — though shipped dormant and untested in v0.2.0. The four new composability views are correctly read-only and safely bypass the `locked` flag. The arbitrage module's smart routing, cycle closure, and flash-triangle logic are correct under static analysis but lack runtime test verification."
>
> "The most important gap to close before mainnet is the M-1 test coverage. Everything else is hardening."

---

## Findings

### MEDIUM-1: Zero unit-test coverage of `arbitrage` and `coin_wrapper` (BIG MISS)

**Severity**: MEDIUM (test gap, not code defect)
**File**: `tests.move` (entire 522 LOC)

**The gap**: All 25 unit tests target `pool.move` + `pool_factory.move` only. **Zero tests** for:
- `arbitrage.move` (~750 LOC of routing/cycle/flash-triangle logic) — `swap_compose`, `close_triangle_compose`, `close_triangle_flash_compose`, `execute_path_compose`, `find_best_path`, `find_best_cycle`, `find_best_flash_triangle`, `quote_*` views
- `coin_wrapper.move` (entire 184 LOC) — `init_wrapper`, `wrap`, `unwrap`, `create_fungible_asset`, view fns
- 4 new composability views (`lp_fee_per_share`, `position_pool_addr`, `position_fee_debt`, `position_pending_fees`) — these are the DELTA from Aptos R5 audit and most need fresh validation

**Why this matters**: Cover letter explicitly says "treat as fresh package; do not assume Aptos lineage covers". For Aptos-1:1 modules (pool, factory) lineage is OK. But:
- arbitrage has Supra-specific deltas (treasury named address, fee parameters)
- `coin_wrapper` is **brand new** (highest novelty, lowest test coverage)
- Bug in `position_pending_fees` would silently produce wrong values to consumers

**Reproduction**:
```bash
grep -l "darbitex::arbitrage\|darbitex::coin_wrapper" sources/tests.move
# (no match)
```

**Recommended fix** (~18-20 tests, no new infrastructure):
- arbitrage: 11 tests covering smart-route baseline+cut, cycle math, flash-triangle, path uniqueness, DFS budget
- coin_wrapper: 5 tests covering wrap/unwrap roundtrip, type-confusion abort, idempotency, admin gate
- views: 4 tests covering each new view fn

**Status**: **APPLY in v0.2.1 patch** — non-trivial work but mandatory before mainnet.

### LOW-1: `swap` fee uses u64 multiplication; can overflow at amount_in > u64::MAX/5

**File**: `pool.move:670` (= `pool.move:389` in our line numbers)
```move
let fee = amount_in * SWAP_FEE_BPS / BPS_DENOM;  // u64 × u64 in u64
```

`compute_amount_out` uses u256 throughout, `compute_flash_fee` uses u256. Inconsistent. For amount_in > 2^64/5 ≈ 3.69e18, overflow → tx aborts. Not exploitable but inconsistent.

**Fix**: u128 intermediate matching `compute_flash_fee`:
```move
let fee = (((amount_in as u128) * (SWAP_FEE_BPS as u128) / (BPS_DENOM as u128)) as u64);
```

**Status**: ACTIONABLE in v0.2.1 patch.

### LOW-2: DFS shared budget in `find_best_flash_triangle` enables outer-loop spam DoS on cycle search

**File**: `arbitrage.move:2124-2213`

R3 fix (decrement budget per outer-loop) bounds total work, but if attacker creates ≥256 pools containing the anchor with reserves > borrow amount, outer loop drains all budget BEFORE any cycle search runs. Real triangles missed.

**NOT fund-loss** — `close_triangle_flash_compose` aborts cleanly. Caller can use `swap_compose` or `close_triangle_compose` (real-capital) as failover.

**Status**: Document trade-off. Already acknowledged in code comments (lines 2120-2123). DOCUMENT in user-facing materials. No code fix needed.

### LOW-3: Adversary-created baseline pool can inflate treasury cut

**File**: `arbitrage.move:2382-2444`

Attacker creates canonical `(in, out)` pool first with skewed reserves (e.g., 1:1B). `compute_direct_baseline` returns near-zero. Routed path through legit pools shows huge "improvement" → user pays larger treasury cut.

**Worked example** (Claude's): real fair price 1:1, attacker pool 1B:1, baseline ≈ 0, routed_out ≈ 100, surplus ≈ 100, treasury_cut ≈ 10. User receives ~90 instead of ~100. **Treasury (Rera-controlled) gains; attacker gains nothing**.

**Fix**: Add `BASELINE_MIN_LP` guard in `compute_direct_baseline`:
```move
fun compute_direct_baseline(...) {
    if (pool::lp_supply(canonical) < BASELINE_MIN_LP) return 0;
    ...
}
```

**Status**: Tier-2 design defense. PROPOSE — value depends on whether ecosystem has scammy pools intentionally trying to grief our users. Probably worth applying.

### LOW-4: flash_repay k-invariant tautological under design

**File**: `pool.move:1010-1014`

Reserves never change between borrow and repay (by design). `k_after == k_before` always. Assertion is defense-in-depth no-op.

Real security guards are: strict-equality on repay amount, asset-type match, hot-potato no-abilities.

**Status**: Add comment clarifying this is defense-in-depth against future refactors. KEEP assertion. Trivial doc fix.

### INFO findings (9)

- I-1: coin_wrapper dead code in v0.2.0 (consistent with our self-audit DOC-1; also surfaced by 3 LLMs)
- I-2: No `is_wrapper` reject in `create_canonical_pool` — latent v0.3.0 risk, plan ahead
- I-3: Sub-2000 swap fee=0 with wedge applied — LP-favorable, k strictly increases
- I-4: `flash_borrow` strict-< reserve check — no security need (not a defect)
- I-5: `accrue_fee` dust rounding — standard Bancor pattern
- I-6: `pool::swap` public, expert users bypass 10% cut — by design (composability)
- I-7: @treasury hardcoded — typo risk at deploy, mitigated by verifying multisig live
- I-8: Dispatchable FA hooks — Aptos framework feature, not yet a concern on Supra; plan v0.3.0 reject for `is_dispatchable`
- I-9: create_canonical_pool frontrunning — standard DEX pattern, accept

### Note on testnet 5 bps verification

Claude attempted to verify the 5 bps math from testnet log and got `50 * 1e12 / 1.099e13 ≈ 4.55`, not 454,954,914. Off by ~1e8.

**Resolution**: Claude misread `SWAP_AMT = 100_000_00000000n` — the comment says "100k tokens (8 dec)" so raw = 100,000 × 10^8 = 1e13, not 100,000. Math:
- fee_raw = 1e13 × 5 / 10000 = 5e9
- per-share delta = 5e9 × 1e12 / lp_supply (~1.099e13) = 4.55e8 = **454,954,914 ✓**

The on-chain delta DOES match 5 bps formula exactly. Suggestion taken: include explicit raw-units derivation in future verification logs.

---

## All 10 Q&A — comprehensive answers

All answered with detailed reasoning. Highlights:
- Q1: Friend gate trivially sufficient in v0.2.0 (dead code), needs (a) + I-2 fix in v0.3.0
- Q2: type-confusion blocked at burn metadata check
- Q3: comparator semantics equivalent
- Q4: 3/5 defensible; consider time-lock for high-value treasury
- Q5: gas BOUNDED ✓ but route quality DEGRADED by spam (L-2)
- Q6: no exploit found; L-1 inconsistency is availability-only
- Q7: k-invariant tautological under design (L-4); real guards are strict-equality + asset-match + hot-potato
- Q8: views cannot execute mid-swap (Move borrow checker), no race
- Q9: ratio overflow guard correctly placed pre-mutation
- Q10: accumulator math worked example traced step-by-step ✓

---

## Action items prioritized (Claude's R1→R2 list)

1. **M-1** (highest priority, blocks mainnet): Add ~18-20 tests for arbitrage + coin_wrapper + new views
2. **L-1**: Switch swap fee to u128 intermediate
3. **L-3**: Add BASELINE_MIN_LP guard in compute_direct_baseline
4. **L-2**: Document spam-DoS trade-off in user-facing materials
5. **I-1**: Decide ship vs defer coin_wrapper (recommend defer to v0.3.0 OR test heavily)
6. **I-2**: Plan is_wrapper reject for v0.3.0
7. **I-7**: Re-verify @treasury vs live multisig before mainnet (already done — `0xf94995ca…` confirmed live 3/5 with 5 mirror owners)

**Final**: GREEN, but M-1 + L-1 + L-3 should land in v0.2.1 patch before Supra mainnet publish.
