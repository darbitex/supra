# External Audit R1 — DeepSeek

**Date received**: 2026-04-30
**Verdict**: GREEN
**Severity counts**: 0 HIGH / 0 MED / **1 LOW** / 3 INFO

---

## Verdict

**Overall: GREEN.** "The codebase is well-structured, correctly translates the audited Aptos lineage, and introduces the new `coin_wrapper` module with robust friend-gating and type-safety. The CPMM math, reentrancy guards, fee accumulators, flash-loan invariants, and arbitrage search bounds are all correctly implemented."

"Package is ready for mainnet deployment."

---

## Findings

### LOW-1: `execute_path_compose` lacks max path length guard (NEW, ACTIONABLE)

**File**: `arbitrage.move::execute_path_compose`

> "Internal DFS searches are bounded (`MAX_HOPS=4`, `MAX_CYCLE_LEN=5`), but this *composable* primitive has no ceiling. A caller (or a buggy/malicious external module) could supply a path with hundreds of pools, causing high gas consumption. There is no direct asset loss, but it breaks the convention of bounded execution and could lead to unexpected out-of-gas errors."

**Recommendation**: Add `MAX_EXEC_PATH_LEN: u64 = 32` constant + `assert!(vector::length(&pool_path) <= MAX_EXEC_PATH_LEN, E_PATH_TOO_LONG)` at the top of `execute_path_compose`.

**Status**: Real bound-convention gap. **NEW finding** not caught by Gemini/Grok/Kimi/self-audit. **Add to v0.2.1 patch** — trivial, no logic change, defensive.

### INFO-1: Wrapper FA metadata mirroring Coin<T>

> "The wrapper FA copies the `Coin<T>` name, symbol, and decimals. This may cause confusion if off-chain indexers inspect the FA's on-chain identity (e.g., searching by symbol)."

**Status**: No security impact — wrapper FA is strictly internal, friend-gated, never exposed. Off-chain indexers should reference `coin_wrapper::is_wrapper(metadata)` and `get_original(fa)` views to canonicalize. **Documented behavior, no change**.

### INFO-2: `assert_sorted` BCS encoding

> "Fixed-size addresses (32 bytes) are BCS-encoded without a length prefix, so the comparison is byte-exact. This is safe and deterministic."

**Status**: Confirmation, not a finding.

### INFO-3: Dust-input swaps abort by design

> "Because `compute_amount_out` can return 0 for dust inputs, `swap_compose` and related functions correctly abort with `E_SLIPPAGE` by requiring `chosen.expected_out > 0`. This is a deliberate and safe design choice."

**Status**: Confirmation, not a finding.

---

## Q&A confirmations (all matched expected)

All 10 audit questions answered INFO-level (= verified safe). No new concerns vs Gemini/Grok/Kimi.

---

## Action items

- **LOW-1 (path length guard)**: ACTIONABLE — add to v0.2.1 patch:
  ```move
  const MAX_EXEC_PATH_LEN: u64 = 32;
  const E_PATH_TOO_LONG: u64 = 7;  // new error code
  
  // in execute_path_compose:
  assert!(vector::length(&pool_path) <= MAX_EXEC_PATH_LEN, E_PATH_TOO_LONG);
  ```
- INFO findings — no code change.

**Final**: GREEN for Supra mainnet. LOW-1 fix recommended for clean state before sealing.
