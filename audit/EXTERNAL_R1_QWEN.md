# External Audit R1 — Qwen 3.6

**Date received**: 2026-04-30
**Verdict**: GREEN
**Severity counts**: 0 HIGH / 0 MED / **1 LOW** / 6 INFO

---

## Verdict

**Overall: GREEN.** "The Supra port is a highly disciplined, near-1:1 translation of the battle-tested Aptos v0.2.0 lineage. Core AMM invariants, flash-loan hot-potato constraints, DFS gas bounds, and LP fee accumulator math are correctly implemented."

---

## Findings

### LOW-001: Missing defensive overflow guard on `flash_repay` repay_total (NEW, ACTIONABLE)

**File**: `pool.move:708-711`

> "`repay_total = amount + fee` performs unchecked `u64` addition. While mathematically bounded by `reserve_in < U64_MAX` (making overflow practically impossible), best practices in Move require explicit saturation guards on arithmetic involving protocol-controlled funds."

**Worst-case math**: at adversarial reserve = U64_MAX, max amount = U64_MAX - 1, fee = (U64_MAX-1) × 5 / 10000 ≈ 9.22e15. Sum = U64_MAX - 1 + 9.22e15 ≈ 1.846e19 > U64_MAX = 1.844e19. **Overflow IS theoretically possible** at extreme reserve sizes (trillions of tokens at 8-dec).

**Recommended fix**:
```move
assert!(amount <= U64_MAX - fee, E_ARITHMETIC_OVERFLOW);
let repay_total = amount + fee;
```

**Status**: NEW finding, not caught by Gemini/Grok/Kimi/DeepSeek/self-audit. Real defensive gap. **Add to v0.2.1 patch**.

---

## INFO findings (6)

- INFO-1: `coin_wrapper` friend gating sufficient ✓
- INFO-2: `compare_u8_vector` semantics preserved ✓
- INFO-3: Flash k-invariant "trivially true by reserve design" — sufficient but redundant. Safe to keep as defensive no-op.
- INFO-4: `#[view]` doesn't bypass `locked` (off-chain RPC only)
- INFO-5: `add_liquidity` overflow guard correctly placed pre-mutation
- INFO-6: LP position fee debt math correct (Uniswap v2 accumulator pattern)

Plus design notes confirming:
- INFO-7: Treasury 3/5 industry-standard for protocol revenue
- INFO-8: DFS budget 256 strictly bounded — "Adversarial spam of 10,000 junk pools will only trigger 256 iterations"
- INFO-9: 5 bps rounding — "Standard CPMM truncation. Micro-swaps paying fee=0 still execute correctly. No exploitable asymmetry."

---

## Compliance checklist

Qwen included a 15-row compliance table — ALL PASS. Highlights:
- Namespace exhaustive ✓
- Hot-potato FlashReceipt no abilities ✓
- u128 fee accumulator overflow (max ~1e31) << u128::MAX (~3.4e38) ✓
- Tests 25/25 PASS ✓
- On-chain Supra testnet verification GREEN, 5bps delta verified ✓

---

## Action items

- **LOW-001 (flash_repay overflow)**: ACTIONABLE — add to v0.2.1 patch:
  ```move
  // pool.move flash_repay
  assert!(amount <= U64_MAX - fee, E_ARITHMETIC_OVERFLOW);
  let repay_total = amount + fee;
  ```
  Plus add new error const `E_ARITHMETIC_OVERFLOW: u64 = 15` (or next available).

**Final**: GREEN. Defensive patch recommended, no functional changes required.
