# Darbitex Supra v0.2.0 — External Audit R1 Tracking

**Bundle**: `EXTERNAL-R1-BUNDLE.md` (3,303 lines, 136 KB, full source inline)
**Self-audit**: GREEN (R1-R4, all rounds, 25/25 unit tests pass, on-chain smoke + 5 bps verified)
**Mode**: Multi-LLM independent review. Target ≥6 GREEN before mainnet.

---

## Submission status

| LLM | Submitted | Response | Verdict | HIGH | MED | LOW | INFO |
|---|---|---|---|---|---|---|---|
| Gemini | 2026-04-30 | ✓ received | **GREEN** | 0 | 0 | 1 | 9 |
| Grok | 2026-04-30 | ✓ received | **GREEN** | 0 | 0 | 2 | 7 |
| Kimi | 2026-04-30 | ✓ received | **GREEN** | 0 | 0 | 0 | 5 |
| DeepSeek | 2026-04-30 | ✓ received | **GREEN** | 0 | 0 | 1 | 3 |
| Qwen | 2026-04-30 | ✓ received | **GREEN** | 0 | 0 | 1 | 6 |
| Claude (Opus 4.7) | 2026-04-30 | ✓ received | **GREEN** | 0 | 1 | 4 | 9 |
| ChatGPT (optional) | — | pending | — | — | — | — | — |
| Mistral (optional) | — | pending | — | — | — | — | — |
| Perplexity (optional) | — | pending | — | — | — | — | — |

---

## Cumulative findings

### LOW (3 — partially overlapping)

**LOW-1 [Gemini Q4]**: Treasury hardcoded — inflexibility risk if multisig keys need migration.
- Decision: KEEP HARDCODED. Sibling-chain consistency. Compatible upgrade available.

**LOW-2 [Grok]**: Treasury cut compose-path inconsistency — `swap_compose` re-derives baseline locally vs `execute_path_compose` general logic. Risk of desync in future refactors.
- **Identical to R5 Aptos deferred finding** (`darbitex_final_post_mainnet_audit.md` "swap_compose dup").
- Decision: **PROPOSED — fix in v0.2.1 patch bundle before Supra mainnet** (also backport to Aptos v0.3.0). User sign-off pending.

**LOW-3 [Grok]**: `coin_wrapper` SmartTable unbounded growth — no DoS (friend-gated) but theoretical storage scaling concern.
- Same as self-audit INFO-3.
- Decision: DOCUMENT in module header, no code change.

### NEW ACTIONABLE findings (cross-LLM)

**Kimi INFO-K1** [DOC]: `coin_wrapper::init_wrapper:52-55` says "Idempotent no-op on second call" but actually aborts with `E_ALREADY_INIT`. Comment mismatch.

**DeepSeek LOW-1** [BOUND]: `arbitrage::execute_path_compose` accepts arbitrary `vector<address>` path. Add `MAX_EXEC_PATH_LEN: u64 = 32` constant + assert. Aligns with DFS bounded philosophy. No security issue (no asset loss) but breaks bounded-execution convention.

**Qwen LOW-001** [OVERFLOW]: `pool::flash_repay:708-711` `repay_total = amount + fee` unchecked u64 add. Worst case at U64_MAX-scale reserves: amount + fee can wrap. Practically unreachable but defensive guard recommended:
```move
assert!(amount <= U64_MAX - fee, E_ARITHMETIC_OVERFLOW);
```

**Grok LOW-1** [REFACTOR]: Extract `compute_surplus_and_cut(baseline, actual): (u64, u64)` helper, deduplicate 4 surplus paths. Identical to R5 Aptos deferred finding.

All 4 ACTIONABLE in v0.2.1 patch — independent + additive, zero logic change.

### INFO (30 cumulative)

Gemini 9 + Grok 7 + Kimi 5 + DeepSeek 3 + Qwen 6. All 10 audit questions verified consistently. Multiple independent confirmations of: friend gating, type-confusion blocking, comparator semantics, k-invariant sufficiency, view atomicity, fee accumulator math.

Three flags on `asset_index` unbounded growth (Grok LOW-2 / Kimi INFO-3 / self-audit INFO-3) — accepted.

Each LLM contributed at least one finding the others missed:
- Kimi: doc/code mismatch on `init_wrapper`
- DeepSeek: missing path-length bound on composability primitive
- Qwen: theoretical overflow in `flash_repay` at adversarial reserve scale

---

## R1 closure criteria — MET

- ✓ 6 LLM responses received (Gemini, Grok, Kimi, DeepSeek, Qwen, Claude)
- ✓ 0 HIGH across all 6
- ✓ 1 MEDIUM (Claude M-1 test gap) → addressed in v0.2.1 patch
- ✓ LOW + INFO documented + bundled into v0.2.1

**R1 GREEN. Move to v0.2.1 patch + R2 audit round on patched code.**

## R1 CLOSURE: **6/6 responses received**

**Aggregate verdict**: 0 HIGH × 6 / **1 MEDIUM** × 1 (Claude only) / multiple LOW + INFO.

R1 advisory: GREEN with M-1 (test gap) blocker before mainnet. Per Claude: "M-1 + L-1 + L-3 should land in v0.2.1 patch before Supra mainnet publish."

## v0.2.1 patch bundle (consolidated from all 6 audits)

### Tier-1 SAFETY / TESTING (apply per `feedback_auditor_rec_signoff.md`)
1. **Claude M-1** [TESTS] — Add ~18-20 tests covering `arbitrage`, `coin_wrapper`, and 4 new composability views. Mandatory before mainnet.
2. **Claude L-1** [OVERFLOW] — Switch `pool::swap` fee math to u128 intermediate, matches `compute_flash_fee` pattern. Trivial.
3. **Qwen LOW-001** [OVERFLOW] — Add `assert!(amount <= U64_MAX - fee, E_ARITHMETIC_OVERFLOW)` in `pool::flash_repay`. Defensive.

### Tier-1.5 CODE QUALITY (auto-apply, no logic change)
4. **Grok LOW-1** [REFACTOR] — Extract `compute_surplus_and_cut(baseline, actual)` helper, dedupe 4 surplus paths in `arbitrage.move`.
5. **Kimi INFO-K1** [DOC] — Fix `coin_wrapper.move:52-55` doc comment ("idempotent no-op" → "aborts on second call").
6. **DeepSeek LOW-1** [BOUND] — Add `MAX_EXEC_PATH_LEN = 32` + path length assert in `arbitrage::execute_path_compose`.
7. **Claude L-4** [DOC] — Comment on `flash_repay` k-invariant noting it's defense-in-depth tautology.
8. **Grok INFO-4** [DOC] — Comment in `arbitrage.move` clarifying v0.2.0 entries are FA-only.

### Tier-2 DESIGN DEFENSE (proposed, awaits user sign-off)
9. **Claude L-3** [GUARD] — Add `BASELINE_MIN_LP` guard in `compute_direct_baseline` to prevent treasury-cut inflation via attacker-seeded baseline pools. **Recommend apply** — low cost, clean defense.

### Documented, no code change
10. **Claude L-2** — Document `close_triangle_flash` spam-DoS trade-off in user-facing materials.
11. **Claude I-2** — Plan `is_wrapper` reject for v0.3.0 (latent risk only after Coin entries wire up).
12. **Claude I-8** — Plan `is_dispatchable` reject for v0.3.0 (Supra mainnet currently has no dispatchable FAs).

## Backport to Aptos v0.3.0

Per `todo_aptos_darbitex_final_upgrade.md`, the Aptos upgrade should also bundle items 2, 3, 4, 9 from above (overflow + helper extraction + baseline guard) — clean safety/quality fixes, no logic change.
