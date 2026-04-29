# External Audit R1 — Kimi K2.6

**Date received**: 2026-04-30
**Verdict**: GREEN
**Severity counts**: 0 HIGH / 0 MED / **0 LOW** / 5 INFO

---

## Verdict

**Overall: GREEN.** "After line-by-line review of all 2,979 LOC, the code presents **no exploitable vulnerabilities** at the HIGH, MEDIUM, or LOW severity levels. All 10 specific audit questions are answered below with detailed reasoning. The five INFO items are documentation gaps or accepted design trade-offs that do not affect correctness or safety."

**Strongest GREEN so far** — zero severity issues across all categories.

---

## Findings

### INFO-1: `init_wrapper` doc/code mismatch (ACTIONABLE)

**File**: `coin_wrapper.move:52-55`

> "The doc comment states 'Idempotent no-op on second call (defensive),' but the function aborts with `E_ALREADY_INIT` on a second call. The behavior is correct (only one initialization should succeed), but the comment should be updated to match the code."

**Status**: REAL doc bug. **Fix proposed** in v0.2.1 patch — change comment to reflect abort behavior.

### INFO-2: `MINIMUM_LIQUIDITY` locked shares accrue unclaimable fees

**File**: `pool.move:30`, `pool.move:301-302`

The 1,000 `MINIMUM_LIQUIDITY` shares are permanently locked (no `LpPosition` object holds them). Fees accruing to these phantom shares (via `lp_fee_per_share_*` denominator including full `lp_supply`) can never be claimed.

**Status**: Benign economic quirk. Trapped fees marginally benefit future LPs (slight store/reserve divergence). Same pattern as UniV2 / Aptos darbitex Final / Sui darbitex. **Accepted, no change**.

### INFO-3: `asset_index` unbounded vector growth

**File**: `pool_factory.move:82-94`

> "The factory's `asset_index` table maps an asset address to a `vector<address>` of pools. While reads are paginated (`MAX_PAGE = 10`), writes (`create_canonical_pool`) push unconditionally. For an asset paired in thousands of pools, the storage cost of `create_canonical_pool` grows linearly."

**Status**: Same as self-audit INFO-3 + Grok LOW-2 (third independent flag). **Accepted, no change**. Permissionless growth is by design (no cap on ecosystem); reads are paginated to bound per-call cost.

---

## All 10 Q&A — Verified GREEN

| Q | Topic | Verdict | Notable |
|---|---|---|---|
| Q1 | Friend gate `coin_wrapper` | INFO | "Wrapper is effectively dead code from external caller's perspective in v0.2.0" |
| Q2 | Type-confusion in `unwrap` | INFO | "Burn gate is absolute" |
| Q3 | `compare_u8_vector` semantics | INFO | "Identical semantics, no length-prefix divergence" |
| Q4 | Treasury hardcoding | INFO | "Operational governance choice, not code defect... mirrors Aptos exactly" |
| Q5 | DFS visit budget | INFO | "Worst-case gas O(DFS_VISIT_BUDGET) ≈ 256 storage reads + simulations, predictable constant" |
| Q6 | 5 bps math | INFO | "Rounding consistently favors pool, safe direction for AMM" |
| Q7 | `flash_repay` k-invariant | INFO | "k-check sufficient. Reserves intentionally unchanged during loan span; locked flag prevents all mutations" |
| Q8 | Composability views | INFO | "No lock bypass, no stale-data race. Standard eventual-consistency across blocks" |
| Q9 | `add_liquidity` overflow guard | INFO | "No irreversible state mutation before check. `pool.locked=true` rolled back on abort" |
| Q10 | Fee accumulator | INFO | Worked example traced step-by-step, retroactive claims correctly prevented |

---

## Action items

- **INFO-1 (init_wrapper doc fix)**: ACTIONABLE — fix in v0.2.1 patch (change comment line). Trivial, no logic change.
- **INFO-2 (locked shares fees)**: ACCEPTED, design quirk consistent with UniV2/Aptos/Sui siblings.
- **INFO-3 (asset_index growth)**: ACCEPTED, third independent flag confirms understanding. No code change.

**Final recommendation**: GREEN for Supra mainnet. Address INFO-1 doc fix in v0.2.1 patch (which already includes Grok LOW-1 surplus helper extraction).
