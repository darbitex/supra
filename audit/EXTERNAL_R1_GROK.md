# External Audit R1 — Grok (xAI)

**Date received**: 2026-04-30
**Verdict**: GREEN
**Severity counts**: 0 HIGH / 0 MED / **2 LOW** / 7 INFO

---

## Verdict

**Overall: GREEN with minor improvements.** "The port is high-quality, translation is mostly exhaustive, new `coin_wrapper` is defensively implemented, and Supra-specific changes... are handled cleanly. Tests (25/25) + on-chain smoke (including exact 5 bps verification) provide strong evidence of correctness. The package is ready for mainnet deployment under 3/5 multisig governance."

---

## Findings

### LOW-1: Treasury cut compose-path inconsistency (arbitrage.move)

**Auditor quote**: "In `execute_path_compose` the baseline/surplus logic is general (cycle vs linear, `baseline > 0 && actual > baseline`). In `swap_compose` there is a duplicated but slightly different guard (`direct_out > 0 && actual_out > direct_out`). The `direct_out` computation in `swap_compose` re-derives reserves (redundant but correct). While behavior matches in practice, future refactors could desync the 'no baseline = no charge' rule."

**Recommendation**: Extract a pure helper `compute_surplus_and_cut(baseline: u64, actual: u64): (u64, u64)` and use uniformly across all 4 surplus paths.

**Status**: Identical to R5 Aptos audit deferred finding (`darbitex_final_post_mainnet_audit.md` "LOW: swap_compose dup"). For Supra v0.2.0 pre-mainnet, **good opportunity to fix in this round** since we're not yet sealed and this is a clean refactor (no logic change, just deduplication).

**Decision**: PROPOSE TO USER — fix in v0.2.1 bundle before mainnet (with same fix backported to Aptos in the v0.3.0 upgrade per `todo_aptos_darbitex_final_upgrade.md`).

### LOW-2: coin_wrapper SmartTable unbounded growth

**Auditor quote**: "`coin_to_fa` / `fa_to_coin` grow with every new wrapped `CoinType`. Practical for thousands of assets, but in a long-lived chain with many legacy Coins, storage could become non-trivial (though only triggered by friend `arbitrage` flows). No DoS (friend-gated), but unbounded in theory."

**Status**: Same as self-audit INFO-3. Acceptable for v0.2.0. Friend gating limits creation rate. Decision: **DOCUMENT, no code change**.

### INFO findings (7)

- **INFO-1**: Namespace translation exhaustive. `supra_account::deposit_coins` auto-register confirmed. `aptos_std::comparator` retention correct.
- **INFO-2**: Upgrade policy + governance — `compatible` forced by SupraFramework, 3/5 multisig governs. No backdoor entry surface.
- **INFO-3**: Gas + complexity — "DFS + pagination + budget = solid DoS resistance. u256 everywhere for math. View functions cheap. Entry functions include deadline guards. No obvious gas bombs."
- **INFO-4**: Documentation excellent throughout. Minor suggestion: add explicit comment in `arbitrage.move` that v0.2.0 entries are FA-only.
- **INFO-5**: Test coverage strong. No `coin_wrapper` tests in `tests.move` (expected for v0.2.0 FA-only entries; friend usage exercised indirectly).
- **INFO-6**: Composability — pre-seal views + `LpPosition` object + public `claim_lp_fees` make LP locker/staking satellites portable. `execute_path_compose` + flash primitives support external (Aave-style) callers.
- **INFO-7**: Minor code style — `U64_MAX` defensive, `FlashReceipt` hot-potato textbook, MINIMUM_LIQUIDITY lock prevents first-depositor attack. Optional event for fee accumulator snapshots if satellites need them.

---

## Specific Q&A confirmations (all matched expected)

- Q1 friend gate sufficient ✓
- Q2 type-confusion blocked at burn-ref metadata check ✓
- Q3 comparator preserves canonical order ✓
- Q4 treasury hardcode acceptable (10% of *surplus only*, not principal) ✓
- Q5 DFS budget bounded — "Junk-pool spam cannot force O(N) work or gas exhaustion: outer loops and recursion stop when budget hits 0" ✓
- Q6 5 bps math correct, "no obvious asymmetry" ✓
- Q7 flash repay k-invariant sufficient under documented design ✓
- Q8 views safe, no race conditions ✓
- Q9 ratio overflow guard correctly placed pre-mutation ✓
- Q10 fee accumulator math worked-example correct ✓

---

## Action items

- **LOW-1 (compose surplus helper extraction)**: PROPOSE — fix in v0.2.1 bundle for Supra mainnet + backport to Aptos v0.3.0 upgrade.
- **LOW-2 (SmartTable growth)**: ACKNOWLEDGED, documented in module header.
- **INFO-4**: Add comment in `arbitrage.move` clarifying v0.2.0 is FA-only.

Recommendations to user: **proceed with v0.2.1 patch bundling LOW-1 fix + INFO-4 comment**, then continue audit round.
