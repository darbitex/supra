# External Audit R1 — Gemini

**Date received**: 2026-04-30
**Verdict**: GREEN
**Severity counts**: 0 HIGH / 0 MED / **1 LOW** / 9 INFO

---

## Verdict

**Overall: GREEN.** "The Darbitex Supra v0.2.0 package is robust. The modular separation between pure primitives (`pool.move`) and routing/composition logic (`arbitrage.move`) ensures a tight security boundary. The implementation of `coin_wrapper.move` successfully maps `Coin<T>` to `FungibleAsset` without polluting the global framework, and the reliance on shared-budget DFS ensures that routing remains resilient against gas-griefing attacks."

**0 HIGH** and **0 MEDIUM** findings. Codebase structurally sound and ready for Supra mainnet.

---

## Findings

### LOW-1: Treasury hardcoded (inflexibility risk)
**Question**: Treasury hardcoding (Q4)

> "The risk is not immediate compromise, but inflexibility. If the multisig needs to be migrated (e.g., to a 4/7 structure or a new key set), a contract upgrade is mandatory. Given that the `upgrade_policy = "compatible"` is active, this is an acceptable operational risk, but a configurable treasury address managed by the multisig would be a more future-proof architectural pattern."

**Status**: ACKNOWLEDGED. Same pattern in Aptos darbitex Final (`0xdbce8911…`) and Sui darbitex — design consistency across chain ports. Multisig migration is rare; if needed, a compatible upgrade is feasible. **Decision: keep hardcoded** (matches sibling chains; sealing future-compatible).

### INFO findings (9)

All other 9 audit questions answered with INFO severity. Highlights:

- **Q1 — Friend gate `coin_wrapper`**: "entirely isolated from the public interface. As long as `arbitrage` ensures any wrapped FA is unwrapped before user primary store return, isolation remains absolute."
- **Q2 — Type-confusion in unwrap**: "Type confusion is securely blocked... `fungible_asset` framework inherently guarantees that `burn` will abort if the `BurnRef`'s metadata does not strictly match the `FungibleAsset`'s metadata."
- **Q3 — comparator substitution**: "perfectly preserves the canonical ordering of `vector<u8> < vector<u8>`. Two distinct addresses will never sort unpredictably."
- **Q5 — DFS visit budget**: "An attacker cannot force a path-explosion or O(N^MAX_HOPS) gas exhaustion because the shared budget strictly caps the operation globally."
- **Q6 — 5 bps math**: "Truncation favors the pool, not the user... It is mathematically impossible to drain reserves via rounding exploitation here."
- **Q7 — Flash k-invariant**: "Manipulation between borrow and repay is structurally impossible. `flash_borrow` sets `pool.locked = true`, and this lock is not released until `flash_repay`."
- **Q8 — View race conditions**: "In the Move VM, a single transaction's state mutations are atomic... There is no concurrency within a transaction that could cause a view to return stale data during an active operation."
- **Q9 — `add_liquidity` ratio overflow**: "If the ratio check fails, the transaction aborts safely with no state changes."
- **Q10 — Position fee accumulator**: Worked example correct. "The arithmetic natively distributes only the fees accrued *after* the position was opened."

---

## Action items

- **LOW-1**: Acknowledged, no change. Documented in tracking. If future operational pressure requires treasury migration flexibility, plan a v0.3.0 satellite or compatible upgrade.

No code changes required. Audit advances to next LLM round.
