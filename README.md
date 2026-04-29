# Darbitex Supra

Decentralized AMM + flash loans + smart-routed arbitrage on Supra L1. Move 1:1 port of Aptos [`darbitex/final`](https://github.com/darbitex/final) with Supra-specific deltas (FA-only entries via internal `coin_wrapper`, 5 bps fee tier, pre-seal composability views).

## Mainnet — LIVE

- **Package** (`@darbitex`): `0x7599baa7163c9a7ed764979c14ea4731180cae919adec75af4a4f44975117807`
- **Publisher multisig**: same address, 3/5 threshold, 5 owners (mirror Aptos darbitex publisher)
- **Treasury multisig**: `0xf94995caaa3c02f1975664cf68f7e975aa68637181dc3fc56d7887453628c900`, 3/5 (mirror Aptos darbitex treasury)
- **Upgrade policy**: `compatible` (forced by SupraFramework dep policy chain)

Modules: `pool`, `pool_factory`, `coin_wrapper`, `arbitrage`.

## Architecture

| Module | LOC | Role |
|---|---|---|
| `pool.move` | ~875 | CPMM x*y=k, 5 bps swap + 5 bps flash fees (100% LP), hot-potato `FlashReceipt`, 9 view fns |
| `pool_factory.move` | ~250 | Canonical-pair pool creation, asset reverse-index, deterministic addressing |
| `coin_wrapper.move` | ~185 | Friend-only `Coin<T>` ↔ `FungibleAsset` bridge (FA migration disabled on Supra) |
| `arbitrage.move` | ~1175 | DFS smart router (4 hops), triangle closure (3..5 cycles), flash-triangle, 90/10 surplus split |

3-layer surface per module: **entry wrappers** (deadline + primary store) → **compose primitives** (FA in/out for external composers) → **quote views** (RPC path discovery).

## Audit history

### R1 external (multi-LLM, 2026-04-30) — 6/6 GREEN

| LLM | Verdict | HIGH | MED | LOW | INFO |
|---|---|---|---|---|---|
| Gemini 3 | GREEN | 0 | 0 | 1 | 9 |
| Grok 4 (xAI) | GREEN | 0 | 0 | 2 | 7 |
| Kimi K2.6 | GREEN | 0 | 0 | 0 | 5 |
| DeepSeek | GREEN | 0 | 0 | 1 | 3 |
| Qwen 3.6 | GREEN | 0 | 0 | 1 | 6 |
| Claude Opus 4.7 | GREEN | 0 | 1 | 4 | 9 |

Cumulative: **0 HIGH × 6 / 1 MEDIUM × 1 / multiple LOW + INFO**.

All R1 actionable findings (M-1 test gap, 4 LOW, 3 INFO) bundled into v0.2.1 patch and applied pre-mainnet. See `audit/AUDIT_R1_TRACKING.md`.

### v0.2.1 patch (applied 2026-04-30, all GREEN)

| Source | Type | Change |
|---|---|---|
| Claude M-1 | TESTS | +21 unit tests for arbitrage / coin_wrapper / 4 composability views |
| Claude L-1 | OVERFLOW | u128 intermediate in `pool::swap` fee math |
| Qwen LOW-001 | OVERFLOW | `flash_repay` repay_total guard |
| Grok L-1 | REFACTOR | Extract `compute_surplus_and_cut` helper, dedupe 4 surplus paths |
| DeepSeek L-1 | BOUND | `MAX_EXEC_PATH_LEN = 32` in `execute_path_compose` |
| Claude L-3 | GUARD | `BASELINE_MIN_LP = 1_000_000` in `compute_direct_baseline` |
| Kimi K1 + Claude L-4 + Grok I-4 | DOC | Comment fixes |

**46/46 unit tests pass**. **5 bps fee verified on-chain** (testnet tx `0x7017a9f8…`, fee_per_share delta = 454,954,914 = exact match for formula).

### Self-audit

- `docs/SELF-AUDIT-R1.md` — R1-R4 internal review (translation correctness, coin_wrapper NEW surface, Supra-specific gotchas, regression vs Aptos R5)
- `docs/SELF-AUDIT-v0.2.1.md` — verification of all 9 patch items + cross-cutting checks

### Pending (post-mainnet)

R2 external audit + post-mainnet audit will run in parallel on hardened v0.2.1. See `audit/EXTERNAL-R1-BUNDLE.md` for the audit-submission template — same format applies for R2.

## Deploy / verify

### Build

```bash
aptos move build-publish-payload \
  --named-addresses darbitex=<publisher_multisig_or_address> \
  --skip-fetch-latest-git-deps \
  --bytecode-version 6 --language-version 1 \
  --json-output-file /tmp/darbitex-supra-publish.json
```

> **Important**: `--bytecode-version 6 --language-version 1` is required for Supra (rev `306b60776`). Default Aptos CLI 9.1.0 emits Move 2 + bytecode v9 which Supra rejects.

> **CLI gotcha**: if `/tmp/<output>.json` already exists, Aptos CLI 9.1.0 prompts "overwrite?" via stdin and hangs forever in non-interactive context. Always `rm -f /tmp/<output>.json` or pipe `yes |` before re-running.

### Test

```bash
aptos move test --named-addresses darbitex=0xc0ffee --skip-fetch-latest-git-deps
# 46/46 PASS
```

### Mainnet deploy via multisig (1/5 → 3/5 SOP)

See `deploy-scripts/`:

| # | Script | Purpose |
|---|---|---|
| `00_fund_creator.js` | Fund treasury creator account (one-time) |
| `01_create_treasury_multisig.js` | Treasury 3/5 multisig (mirror Aptos owners) |
| `10_create_publisher_multisig_mainnet.js` | Publisher 1/5 multisig (mirror Aptos owners) |
| `11_publish_mainnet.js` | Publish via 1/5 multisig MultisigPayload |
| `14_init_via_full_payload.js` | `init_factory` + `init_wrapper` via full-payload variant |
| `15_raise_threshold.js` | Raise multisig 1/5 → 3/5 |

> **Important multisig gotcha**: SDK helper `createSerializedRawTxObjectToCreateMultisigTx` (hash variant) produces stored hash that does NOT match `createSerializedMultisigPayloadRawTxObject` execute payload for non-`0x1` module addresses. Always use `create_transaction` (full-payload variant) for any multisig call to a custom-deployed package — see `14_init_via_full_payload.js` for the working pattern.

## Treasury cut

Smart-routed swaps and triangle/flash closures pay 10% of measurable surplus over the canonical-direct baseline to the treasury multisig. If no canonical baseline exists (or baseline pool LP < `BASELINE_MIN_LP = 1e6`), no service charge applies — Darbitex is the only available route. Raw `pool::swap` is `public` so expert users can hop manually leg-by-leg without paying the cut, by design.

## Lineage

- [`darbitex/final`](https://github.com/darbitex/final) — Aptos darbitex (R1-R5 audited, mainnet 2026-04-14)
- [`darbitex/darbitex-sui`](https://github.com/darbitex/darbitex-sui) — Sui port (mainnet, sealed via `make_immutable`)
- [`darbitex/D`](https://github.com/darbitex/D) — D Supra stablecoin (testnet-live, sibling Supra deploy)

## License

[The Unlicense](LICENSE) — public domain dedication.
