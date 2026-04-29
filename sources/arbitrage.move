/// Darbitex — arbitrage module.
///
/// Decentralized, agnostic, composable. Every capability is available
/// in three layers:
///
/// • **Entry wrappers** — `*_entry` functions callable from a wallet.
///   Handle deadline, primary-store withdraw/deposit, and call into
///   the compose layer.
///
/// • **Composable primitives** — `*_compose` functions taking raw
///   `FungibleAsset` values and returning the caller's share as a
///   `FungibleAsset`. No `&signer`, no primary-store coupling, no
///   deadline. External Move modules (Aave flash receivers, other
///   DEX satellites, custom arb bots) import these directly and
///   compose them into larger flows. Treasury cut is extracted
///   inside the compose function where applicable.
///
/// • **Quote views** — `quote_*` functions marked `#[view]` for
///   RPC-side path discovery without executing. Off-chain bots
///   precompute the best path / cycle / flash triangle, then either
///   call an entry function or pass the path to
///   `execute_path_compose` for minimum on-chain overhead.
///
/// Four execution surfaces:
///
///   1. `execute_path_compose`  — raw chained multi-hop swap; no
///      treasury cut. Pure composability primitive, mirrors
///      `pool::swap` semantics extended to a pool sequence.
///
///   2. `swap_compose`          — smart-routed single-swap: module
///      DFS-searches the best path from input to output asset,
///      executes, and splits any improvement over the canonical
///      direct-hop pool 90% to caller / 10% to treasury. If no
///      canonical direct pool exists, baseline is 0 and no service
///      charge applies (Darbitex is the only available route).
///
///   3. `close_triangle_compose` — real-capital cycle closure:
///      caller supplies a seed FA, module executes the best cycle
///      (length 3..MAX_CYCLE_LEN) starting and ending at the
///      seed's asset, splits profit 90% / 10%.
///
///   4. `close_triangle_flash_compose` — zero-capital flash cycle:
///      module finds a (borrow_pool, cycle) topology where the
///      borrow pool is disjoint from the cycle legs, flash-borrows
///      the anchor amount, runs the cycle, repays, and returns the
///      caller's 90% profit share.
///
/// All execution paths pay the 5 bps LP fee per pool touched via
/// `pool::swap`. External flash-loan providers (Aave) compose
/// trivially with `close_triangle_compose` or `swap_compose` by
/// withdrawing FA from their borrow callback and feeding it in.
/// Rebalancing across the pool graph is a natural side effect of
/// repeated cycle/routed execution; there is no "goal state" — arb
/// continues as long as profit remains.

module darbitex::arbitrage {
    use std::signer;
    use std::vector;
    use supra_framework::event;
    use supra_framework::object::{Self, Object};
    use supra_framework::fungible_asset::{Self, FungibleAsset, Metadata};
    use supra_framework::primary_fungible_store;
    use supra_framework::timestamp;

    use darbitex::pool;
    use darbitex::pool_factory;

    // ===== Constants =====

    /// Treasury cut is 10% of surplus; caller/user gets the remaining 90%.
    const TREASURY_BPS: u64 = 1_000;
    const TOTAL_BPS: u64 = 10_000;

    /// Max path length for smart routing.
    const MAX_HOPS: u64 = 4;

    /// Max cycle length for triangle closure. Minimum is 3 (enforced
    /// at match time) because canonical pairs make 2-leg cycles
    /// impossible.
    const MAX_CYCLE_LEN: u64 = 5;

    /// Per-lookup page size for the factory's reverse index.
    const PAGE: u64 = 10;

    /// Soft DFS visit budget — maximum number of sister-pool
    /// candidates the recursive search will iterate through across
    /// the entire search tree per `find_best_*` call. Once exhausted,
    /// the DFS returns the best path found so far and stops
    /// exploring. Bounds worst-case gas to a predictable O(budget)
    /// regardless of ecosystem size, preventing gas-exhaustion DoS
    /// from junk-pool spam.
    const DFS_VISIT_BUDGET: u64 = 256;

    /// Hard cap on caller-supplied path length to `execute_path_compose`.
    /// Internal DFS searches are already bounded by `MAX_HOPS` and
    /// `MAX_CYCLE_LEN`; this preserves bounded-execution semantics for
    /// the raw composability primitive that accepts an arbitrary
    /// `vector<address>` from external callers.
    const MAX_EXEC_PATH_LEN: u64 = 32;

    /// Minimum lp_supply for a canonical direct pool to be used as the
    /// baseline in `swap_compose` / `compute_direct_baseline`. Below
    /// this threshold the pool is too thin to anchor a meaningful
    /// price reference and is treated as "no baseline" — preventing
    /// adversary-seeded shallow pools from inflating the apparent
    /// surplus and over-charging the treasury cut.
    const BASELINE_MIN_LP: u64 = 1_000_000;

    /// Treasury recipient for the protocol cut on arb surplus.
    const TREASURY: address = @treasury;

    // ===== v0.2.0 entry-layer scope =====
    //
    // All `*_entry` wrappers in v0.2.0 are FA-only — they take/return
    // `Object<Metadata>` and read/write user `primary_fungible_store`.
    // Coin<T>-flavored entries (Coin/FA, FA/Coin, Coin/Coin cartesian)
    // are deferred to v0.3.0 and will route through the `coin_wrapper`
    // module's friend-only `wrap`/`unwrap` to keep wrapper FAs strictly
    // internal. Until then, users with native `Coin<T>` must migrate to
    // FA via `0x1::coin::migrate_to_fungible_store` before using these
    // entries (mainstream Supra assets — SUPRA at @0xa, dexUSDC — are
    // already FA-native).

    // ===== Errors =====

    const E_DEADLINE: u64 = 1;
    const E_ZERO: u64 = 2;
    const E_WRONG_POOL: u64 = 3;
    const E_SLIPPAGE: u64 = 4;
    const E_NO_CYCLE: u64 = 5;
    const E_MIN_PROFIT: u64 = 6;

    // ===== Types =====

    /// A path through the pool graph. `pools[i]` is the pool used for
    /// hop `i`; direction at each hop is inferred from the FA metadata
    /// at execution time (see `pool::swap`). `expected_out` is the
    /// simulated output at the final hop given the entry amount at
    /// hop 0.
    struct Path has copy, drop {
        pools: vector<address>,
        expected_out: u64,
    }

    /// A flash-based triangle: `borrow_pool` is the flash source,
    /// `cycle` is the closed cycle at anchor that must not include
    /// `borrow_pool`. `borrow_pool == @0x0` signals no valid topology.
    struct FlashTriangle has copy, drop {
        borrow_pool: address,
        cycle: Path,
    }

    fun empty_path(): Path {
        Path {
            pools: vector::empty(),
            expected_out: 0,
        }
    }

    // ===== Events =====

    #[event]
    struct RoutedSwap has drop, store {
        swapper: address,
        metadata_in: address,
        metadata_out: address,
        amount_in: u64,
        direct_out: u64,
        routed_out: u64,
        hops: u64,
        improvement: u64,
        treasury_cut: u64,
        caller_received: u64,
        timestamp: u64,
    }

    #[event]
    struct TriangleClosed has drop, store {
        caller: address,
        anchor: address,
        seed: u64,
        gross_out: u64,
        profit: u64,
        treasury_cut: u64,
        caller_received: u64,
        cycle_hops: u64,
        timestamp: u64,
    }

    #[event]
    struct FlashTriangleClosed has drop, store {
        caller: address,
        anchor: address,
        borrow_pool: address,
        amount: u64,
        flash_fee: u64,
        gross_out: u64,
        profit: u64,
        treasury_cut: u64,
        caller_received: u64,
        cycle_hops: u64,
        timestamp: u64,
    }

    #[event]
    struct PathExecuted has drop, store {
        swapper: address,
        metadata_in: address,
        metadata_out: address,
        amount_in: u64,
        baseline: u64,
        actual_out: u64,
        surplus: u64,
        treasury_cut: u64,
        caller_received: u64,
        hops: u64,
        is_cycle: bool,
        timestamp: u64,
    }

    // ===== Pure helpers =====

    /// For the pool at `pool_addr`, return the "other side" asset, the
    /// direction flag, and the simulated leg output assuming `current`
    /// is the input asset and `amount_in_left` is the amount entering
    /// the leg. If the pool does not contain `current`, returns
    /// `leg_out = 0` — caller detects and skips.
    fun simulate_leg(
        pool_addr: address,
        current: address,
        amount_in_left: u64,
    ): (address, bool, u64) {
        let (ma, mb) = pool::pool_tokens(pool_addr);
        let ma_addr = object::object_address(&ma);
        let mb_addr = object::object_address(&mb);
        let (ra, rb) = pool::reserves(pool_addr);
        if (ma_addr == current) {
            (mb_addr, true, pool::compute_amount_out(ra, rb, amount_in_left))
        } else if (mb_addr == current) {
            (ma_addr, false, pool::compute_amount_out(rb, ra, amount_in_left))
        } else {
            (@0x0, false, 0)
        }
    }

    /// Given a pool and the current input asset, return the "other
    /// side" asset (what comes out of the pool). `@0x0` if the pool
    /// does not contain `current`.
    fun asset_after_leg(pool_addr: address, current: address): address {
        let (ma, mb) = pool::pool_tokens(pool_addr);
        let ma_addr = object::object_address(&ma);
        let mb_addr = object::object_address(&mb);
        if (ma_addr == current) {
            mb_addr
        } else if (mb_addr == current) {
            ma_addr
        } else {
            @0x0
        }
    }

    /// Walk `pool_path` from `start` asset and return the final
    /// asset the path ends at. Returns `@0x0` if any pool in the
    /// sequence does not contain the current-side asset.
    fun trace_path_end(pool_path: &vector<address>, start: address): address {
        let current = start;
        let n = vector::length(pool_path);
        let i = 0;
        while (i < n) {
            let pool_addr = *vector::borrow(pool_path, i);
            current = asset_after_leg(pool_addr, current);
            if (current == @0x0) return @0x0;
            i = i + 1;
        };
        current
    }

    /// Look up the direct `from` → `to` pool via the factory's
    /// deterministic canonical address derivation (O(1), no
    /// pagination scan) and return its simulated output for
    /// `amount_in`. Returns 0 if no pool exists at the derived
    /// address — caller interprets as "no baseline, no service
    /// charge applied".
    ///
    /// This avoids the pagination-miss bug where a reverse-index
    /// scan bounded by `PAGE` could fail to surface a direct pool
    /// parked at index ≥ PAGE and cause the service charge to be
    /// incorrectly skipped.
    fun compute_direct_baseline(
        from: address,
        to: address,
        amount_in: u64,
    ): u64 {
        if (from == to) return 0;
        let canonical = pool_factory::canonical_pool_address_of(from, to);
        if (!pool::pool_exists(canonical)) return 0;
        // Reject thin baselines: a shallow attacker-seeded canonical pool
        // would otherwise return a near-zero quote, inflating the apparent
        // surplus over the routed path and over-charging the treasury cut.
        // Below the threshold we treat as "no baseline".
        if (pool::lp_supply(canonical) < BASELINE_MIN_LP) return 0;
        let (_, _, leg_out) = simulate_leg(canonical, from, amount_in);
        leg_out
    }

    /// Pure helper: given (baseline, actual) measurements of a swap output,
    /// return (surplus, treasury_cut). Surplus = max(0, actual - baseline)
    /// when `baseline > 0`. Treasury cut = `surplus * TREASURY_BPS / TOTAL_BPS`.
    /// `baseline = 0` means "no baseline pool exists" — no service-charge
    /// applies (Darbitex is the only available route or the baseline failed
    /// the lp-supply guard).
    fun compute_surplus_and_cut(baseline: u64, actual: u64): (u64, u64) {
        if (baseline == 0 || actual <= baseline) {
            (0, 0)
        } else {
            let surplus = actual - baseline;
            let cut = (((surplus as u128) * (TREASURY_BPS as u128) / (TOTAL_BPS as u128)) as u64);
            (surplus, cut)
        }
    }

    /// Copy `path_pools` and append one more leg.
    fun push_leg(
        path_pools: &vector<address>,
        pool_addr: address,
    ): vector<address> {
        let new_pools = *path_pools;
        vector::push_back(&mut new_pools, pool_addr);
        new_pools
    }

    // ===== Search: linear A → B path =====

    /// Find the best path from `from` to `to` carrying `amount_in`.
    /// DFS up to MAX_HOPS deep, pruning revisited assets and pools.
    /// Bounded by `DFS_VISIT_BUDGET` — once exhausted the search
    /// stops and returns the best path found so far. Empty Path if
    /// no path reaches `to` within the budget.
    fun find_best_path(
        from: address,
        to: address,
        amount_in: u64,
    ): Path {
        let best = empty_path();
        let visited = vector::empty<address>();
        vector::push_back(&mut visited, from);
        let pools = vector::empty<address>();
        let budget = DFS_VISIT_BUDGET;
        dfs_path(from, to, amount_in, &pools, &visited, &mut best, &mut budget);
        best
    }

    fun dfs_path(
        current: address,
        target: address,
        amount_in_left: u64,
        path_pools: &vector<address>,
        visited: &vector<address>,
        best: &mut Path,
        budget: &mut u64,
    ) {
        let depth = vector::length(path_pools);
        if (depth >= MAX_HOPS || *budget == 0) return;

        // Lazy-paginated iteration over sister pools. Fetches one
        // PAGE at a time and only requests the next page if budget
        // remains. This bounds total fetch + allocation cost to
        // O(PAGE × max_pages_touched_before_budget_exhausts), which
        // is tightly coupled to the DFS budget — an attacker with N
        // junk pools cannot force the search to allocate an
        // N-element vector upfront. Fixes the `fetch_all_sister_pools`
        // DoS vector flagged by Gemini R2 HIGH-1.
        let offset = 0;
        let exhausted = false;
        while (!exhausted && *budget > 0) {
            let batch = pool_factory::pools_containing_asset(current, offset, PAGE);
            let batch_n = vector::length(&batch);
            if (batch_n == 0) {
                exhausted = true;
            } else {
                let i = 0;
                while (i < batch_n && *budget > 0) {
                    *budget = *budget - 1;
                    let pool_addr = *vector::borrow(&batch, i);
                    if (!vector::contains(path_pools, &pool_addr)) {
                        let (other, _a_to_b, leg_out) =
                            simulate_leg(pool_addr, current, amount_in_left);
                        if (leg_out > 0) {
                            if (other == target) {
                                if (leg_out > best.expected_out) {
                                    let new_pools = push_leg(path_pools, pool_addr);
                                    best.pools = new_pools;
                                    best.expected_out = leg_out;
                                };
                            } else if (!vector::contains(visited, &other)) {
                                let new_pools = push_leg(path_pools, pool_addr);
                                let new_visited = *visited;
                                vector::push_back(&mut new_visited, other);
                                dfs_path(
                                    other,
                                    target,
                                    leg_out,
                                    &new_pools,
                                    &new_visited,
                                    best,
                                    budget,
                                );
                            };
                        };
                    };
                    i = i + 1;
                };
                if (batch_n < PAGE) {
                    exhausted = true;
                } else {
                    offset = offset + batch_n;
                };
            };
        };
    }

    // ===== Search: closed cycle A → ... → A =====

    /// Find the best cycle closed at `anchor` carrying `seed_amount`
    /// of anchor through it. Cycle length in [3, MAX_CYCLE_LEN].
    /// `exclude_pool` is skipped entirely from candidates — pass
    /// `@0x0` for no exclusion, or a flash-borrow source address to
    /// prevent its reuse as a cycle leg (that pool is locked during
    /// flash and cannot host a swap).
    ///
    /// Wraps `find_best_cycle_internal` with a fresh DFS visit budget.
    /// Callers that want to share a budget across multiple cycle
    /// searches (e.g., `find_best_flash_triangle` iterating over
    /// borrow candidates) should call `_internal` directly with
    /// their own `&mut u64`.
    fun find_best_cycle(
        anchor: address,
        seed_amount: u64,
        exclude_pool: address,
    ): Path {
        let budget = DFS_VISIT_BUDGET;
        find_best_cycle_internal(anchor, seed_amount, exclude_pool, &mut budget)
    }

    fun find_best_cycle_internal(
        anchor: address,
        seed_amount: u64,
        exclude_pool: address,
        budget: &mut u64,
    ): Path {
        let best = empty_path();
        let visited = vector::empty<address>();
        vector::push_back(&mut visited, anchor);
        let pools = vector::empty<address>();
        dfs_cycle(
            anchor,
            anchor,
            seed_amount,
            exclude_pool,
            &pools,
            &visited,
            &mut best,
            budget,
        );
        best
    }

    fun dfs_cycle(
        current: address,
        anchor: address,
        amount_in_left: u64,
        exclude_pool: address,
        path_pools: &vector<address>,
        visited: &vector<address>,
        best: &mut Path,
        budget: &mut u64,
    ) {
        let depth = vector::length(path_pools);
        if (depth >= MAX_CYCLE_LEN || *budget == 0) return;

        // Lazy-paginated iteration — same pattern as `dfs_path`,
        // bounds fetch cost to the DFS budget.
        let offset = 0;
        let exhausted = false;
        while (!exhausted && *budget > 0) {
            let batch = pool_factory::pools_containing_asset(current, offset, PAGE);
            let batch_n = vector::length(&batch);
            if (batch_n == 0) {
                exhausted = true;
            } else {
                let i = 0;
                while (i < batch_n && *budget > 0) {
                    *budget = *budget - 1;
                    let pool_addr = *vector::borrow(&batch, i);
                    if (pool_addr != exclude_pool
                        && !vector::contains(path_pools, &pool_addr)) {
                        let (other, _a_to_b, leg_out) =
                            simulate_leg(pool_addr, current, amount_in_left);
                        if (leg_out > 0) {
                            if (other == anchor) {
                                // Closing leg — accept only if cycle has ≥ 3 legs.
                                if (depth + 1 >= 3 && leg_out > best.expected_out) {
                                    let new_pools = push_leg(path_pools, pool_addr);
                                    best.pools = new_pools;
                                    best.expected_out = leg_out;
                                };
                            } else if (!vector::contains(visited, &other)) {
                                let new_pools = push_leg(path_pools, pool_addr);
                                let new_visited = *visited;
                                vector::push_back(&mut new_visited, other);
                                dfs_cycle(
                                    other,
                                    anchor,
                                    leg_out,
                                    exclude_pool,
                                    &new_pools,
                                    &new_visited,
                                    best,
                                    budget,
                                );
                            };
                        };
                    };
                    i = i + 1;
                };
                if (batch_n < PAGE) {
                    exhausted = true;
                } else {
                    offset = offset + batch_n;
                };
            };
        };
    }

    // ===== Search: flash-triangle topology =====

    /// Iterate every pool containing `anchor` as a flash-borrow
    /// candidate; for each, verify the pool has enough anchor-side
    /// reserve to lend `amount`, then run a cycle search excluding
    /// that pool from cycle legs. Return the (borrow_pool, cycle)
    /// tuple with the highest net profit. `borrow_pool == @0x0`
    /// signals no valid topology — either the ecosystem lacks a
    /// disjoint pool, every candidate has insufficient reserve, or
    /// every candidate yields a loss after the flash fee.
    ///
    /// The reserve check mirrors `pool::flash_borrow`'s strict
    /// `amount < reserve_in` so unviable borrow sources fail fast
    /// at discovery instead of aborting mid-execution with an
    /// opaque `E_INSUFFICIENT_LIQUIDITY`.
    ///
    /// **Shared DFS visit budget.** The single `DFS_VISIT_BUDGET`
    /// is drawn down across ALL per-candidate cycle searches via
    /// `find_best_cycle_internal`. Without sharing, an attacker
    /// spawning many junk pools containing `anchor` would
    /// multiply the worst-case simulate_leg count by the candidate
    /// count, re-introducing gas-griefing DoS even with per-search
    /// DFS budgets. With shared budget, total work is bounded at
    /// O(DFS_VISIT_BUDGET) regardless of candidate count. The
    /// trade-off is that early-iteration candidates with
    /// unproductive DFS can starve later candidates of budget; in
    /// legitimate ecosystems the per-candidate cost is modest and
    /// the shared budget distributes naturally.
    fun find_best_flash_triangle(
        anchor: address,
        amount: u64,
    ): FlashTriangle {
        let best = FlashTriangle {
            borrow_pool: @0x0,
            cycle: empty_path(),
        };
        let best_net: u64 = 0;

        let flash_fee = pool::compute_flash_fee(amount);
        let required = amount + flash_fee;

        // Single budget shared across every cycle search.
        let budget = DFS_VISIT_BUDGET;

        // Lazy-paginated iteration over borrow candidates — same
        // pattern as `dfs_path` / `dfs_cycle`. Without this, a
        // densely-spammed `asset_index[anchor]` would force an
        // upfront allocation of the full bucket regardless of
        // budget, re-introducing the griefing surface fixed for
        // the DFS layer.
        //
        // Budget is decremented per outer-loop iteration BEFORE the
        // liquidity pre-check, so junk pools that fail the reserve
        // check still consume budget. Without this, an attacker
        // seeding many minimum-liquidity pools paired with the
        // anchor could force unbounded storage reads in the outer
        // loop (pool_tokens + reserves per candidate) even when no
        // `find_best_cycle_internal` call ever executes to draw
        // down budget. Fixes Claude R3 MEDIUM-1.
        let offset = 0;
        let exhausted = false;
        while (!exhausted && budget > 0) {
            let batch = pool_factory::pools_containing_asset(anchor, offset, PAGE);
            let batch_n = vector::length(&batch);
            if (batch_n == 0) {
                exhausted = true;
            } else {
                let i = 0;
                while (i < batch_n && budget > 0) {
                    budget = budget - 1;
                    let borrow_pool = *vector::borrow(&batch, i);

                    // Liquidity pre-check: does this pool actually
                    // have enough anchor to lend `amount`? Mirrors
                    // `pool::flash_borrow`'s strict check. Defensive
                    // `else if` on the b-side guards against a
                    // hypothetical factory bug that would allow an
                    // asset_index entry to reference a pool not
                    // actually containing the anchor.
                    let (ma, mb) = pool::pool_tokens(borrow_pool);
                    let ma_addr = object::object_address(&ma);
                    let mb_addr = object::object_address(&mb);
                    let (ra, rb) = pool::reserves(borrow_pool);
                    let anchor_reserve = if (anchor == ma_addr) {
                        ra
                    } else if (anchor == mb_addr) {
                        rb
                    } else {
                        0
                    };

                    if (anchor_reserve > amount) {
                        let cycle = find_best_cycle_internal(
                            anchor,
                            amount,
                            borrow_pool,
                            &mut budget,
                        );
                        if (cycle.expected_out > required) {
                            let net = cycle.expected_out - required;
                            if (net > best_net) {
                                best_net = net;
                                best.borrow_pool = borrow_pool;
                                best.cycle = cycle;
                            };
                        };
                    };
                    i = i + 1;
                };
                if (batch_n < PAGE) {
                    exhausted = true;
                } else {
                    offset = offset + batch_n;
                };
            };
        };
        best
    }

    // ===== Execution (internal) =====

    /// Chain-execute a pool sequence: each leg feeds its output into
    /// the next leg's input. Direction is inferred automatically by
    /// `pool::swap` from the FA's metadata. Per-leg `min_out = 0`;
    /// the overall output check is enforced by the caller.
    fun execute_pool_list(
        swapper: address,
        pool_path: &vector<address>,
        fa_in: FungibleAsset,
    ): FungibleAsset {
        let fa = fa_in;
        let n = vector::length(pool_path);
        let i = 0;
        while (i < n) {
            let pool_addr = *vector::borrow(pool_path, i);
            fa = pool::swap(pool_addr, swapper, fa, 0);
            i = i + 1;
        };
        fa
    }

    fun execute_path(
        swapper: address,
        path: &Path,
        fa_in: FungibleAsset,
    ): FungibleAsset {
        execute_pool_list(swapper, &path.pools, fa_in)
    }

    // ===== Composable: raw pool-path execution (no treasury cut) =====

    /// Execute a pre-computed multi-hop path through the specified
    /// pools. Each leg pays its 5 bps LP fee via `pool::swap`.
    /// Direction at each leg is inferred from the FA's metadata —
    /// the caller provides only the pool sequence.
    ///
    /// Service charge rule (applied uniformly across the module): if
    /// the execution produces output exceeding its baseline, 10% of
    /// the surplus goes to treasury. Baseline is computed as:
    ///
    ///   • Cycle (end_asset == start_asset): baseline = amount_in.
    ///     Surplus is the cycle profit.
    ///   • Linear (end_asset != start_asset): baseline = direct pool
    ///     output for (start, end) if such a pool exists; otherwise
    ///     baseline = 0. Surplus is the improvement over the direct
    ///     hop.
    ///
    /// If `output <= baseline` (no value added) the charge is zero —
    /// the caller receives the full output. If no direct pool exists
    /// for a linear path, baseline = 0 and the charge is also zero
    /// because there is no measurable improvement to charge against.
    public fun execute_path_compose(
        swapper: address,
        pool_path: vector<address>,
        fa_in: FungibleAsset,
        min_out: u64,
    ): FungibleAsset {
        let path_len = vector::length(&pool_path);
        assert!(path_len > 0, E_ZERO);
        // Hard cap caller-supplied path length. Internal DFS already
        // bounds at MAX_HOPS / MAX_CYCLE_LEN; this preserves bounded
        // execution for the raw composability primitive.
        assert!(path_len <= MAX_EXEC_PATH_LEN, E_WRONG_POOL);

        // Enforce pool uniqueness in the caller-supplied path. DFS
        // paths are unique by construction, but external callers
        // (Move modules building paths programmatically) could pass
        // a sequence that visits the same pool twice, breaking the
        // simulation-to-execution determinism invariant and
        // producing unexpected reserve mutations. O(n²) in path
        // length; bounded by MAX_HOPS so max 6 comparisons.
        let i = 0;
        while (i < path_len) {
            let j = i + 1;
            while (j < path_len) {
                assert!(
                    *vector::borrow(&pool_path, i) != *vector::borrow(&pool_path, j),
                    E_WRONG_POOL,
                );
                j = j + 1;
            };
            i = i + 1;
        };

        let in_metadata_obj = fungible_asset::asset_metadata(&fa_in);
        let in_addr = object::object_address(&in_metadata_obj);
        let amount_in = fungible_asset::amount(&fa_in);
        assert!(amount_in > 0, E_ZERO);

        // Pre-pass: trace the path's end asset (validates the path
        // at the same time — any pool that doesn't host the current
        // side sets end_asset to @0x0).
        let end_asset = trace_path_end(&pool_path, in_addr);
        assert!(end_asset != @0x0, E_WRONG_POOL);

        let is_cycle = end_asset == in_addr;
        let baseline = if (is_cycle) {
            amount_in
        } else {
            compute_direct_baseline(in_addr, end_asset, amount_in)
        };

        let fa_out = execute_pool_list(swapper, &pool_path, fa_in);
        let actual_out = fungible_asset::amount(&fa_out);
        assert!(actual_out >= min_out, E_SLIPPAGE);

        let (surplus, treasury_cut) = compute_surplus_and_cut(baseline, actual_out);

        if (treasury_cut > 0) {
            let fa_treasury = fungible_asset::extract(&mut fa_out, treasury_cut);
            primary_fungible_store::deposit(TREASURY, fa_treasury);
        };
        let caller_received = fungible_asset::amount(&fa_out);

        event::emit(PathExecuted {
            swapper,
            metadata_in: in_addr,
            metadata_out: end_asset,
            amount_in,
            baseline,
            actual_out,
            surplus,
            treasury_cut,
            caller_received,
            hops: vector::length(&pool_path),
            is_cycle,
            timestamp: timestamp::now_seconds(),
        });

        fa_out
    }

    // ===== Composable: smart-routed swap =====

    /// Smart-routed swap: find the best path from the input asset
    /// to `metadata_out` and execute it. Caller receives
    /// `actual_out - treasury_cut` as the returned FA; treasury
    /// receives 10% of the improvement over the canonical
    /// direct-hop baseline via internal deposit.
    ///
    /// The direct baseline is derived via
    /// `pool_factory::canonical_pool_address_of(in, out)` — an O(1)
    /// deterministic lookup. If no canonical direct pool exists,
    /// baseline is 0 and no service charge applies (Darbitex is not
    /// adding measurable value when it is the only available route).
    ///
    /// Aborts on slippage below `min_out`, zero input, or no route
    /// found. No deadline (entry wrapper enforces that).
    public fun swap_compose(
        swapper: address,
        metadata_out: Object<Metadata>,
        fa_in: FungibleAsset,
        min_out: u64,
    ): FungibleAsset {
        let in_metadata_obj = fungible_asset::asset_metadata(&fa_in);
        let in_addr = object::object_address(&in_metadata_obj);
        let out_addr = object::object_address(&metadata_out);
        let amount_in = fungible_asset::amount(&fa_in);
        assert!(amount_in > 0, E_ZERO);
        assert!(in_addr != out_addr, E_WRONG_POOL);

        // Canonical direct-hop baseline via deterministic address
        // derivation. If no direct pool exists, baseline = 0 and the
        // fallback path is whatever the DFS search returned.
        let direct_addr = pool_factory::canonical_pool_address_of(in_addr, out_addr);
        let direct_exists = pool::pool_exists(direct_addr);
        let direct_out = if (direct_exists) {
            let (ma, _mb) = pool::pool_tokens(direct_addr);
            let (ra, rb) = pool::reserves(direct_addr);
            let (r_in, r_out) = if (in_addr == object::object_address(&ma)) {
                (ra, rb)
            } else {
                (rb, ra)
            };
            pool::compute_amount_out(r_in, r_out, amount_in)
        } else {
            0
        };

        // Search the full graph for a better multi-hop route.
        let best = find_best_path(in_addr, out_addr, amount_in);

        // Choose the yield-maximizing option. If best DFS beats
        // direct, use it; else fall back to the direct pool path
        // (assuming the canonical direct pool exists).
        let chosen = if (best.expected_out > direct_out) {
            best
        } else if (direct_exists) {
            let pools = vector::empty<address>();
            vector::push_back(&mut pools, direct_addr);
            Path { pools, expected_out: direct_out }
        } else {
            // No direct pool, DFS found nothing. `best` is empty;
            // the non-zero check below will abort.
            best
        };

        // Reject empty-path / zero-output scenarios explicitly. The
        // combination of `expected_out > 0` and the existing slippage
        // floor catches three cases: (a) no route found at all
        // (empty path → 0), (b) dust-size input where final leg
        // produces 0 output, (c) standard slippage below `min_out`.
        // Prevents silent no-op where `min_out = 0` callers would
        // otherwise receive their input FA back unchanged with an
        // event misattributing the swap as succeeded.
        assert!(chosen.expected_out > 0, E_SLIPPAGE);
        assert!(chosen.expected_out >= min_out, E_SLIPPAGE);

        let fa_out = execute_path(swapper, &chosen, fa_in);
        let actual_out = fungible_asset::amount(&fa_out);
        assert!(actual_out >= min_out, E_SLIPPAGE);

        // Service charge applies only when a canonical direct pool exists
        // AND has sufficient liquidity to anchor a meaningful baseline.
        // `direct_out` (used for path selection above) is the raw quote;
        // for service-charge purposes we re-derive via
        // `compute_direct_baseline` which additionally rejects thin pools
        // (lp_supply < BASELINE_MIN_LP) — preventing adversary-seeded
        // shallow direct pools from inflating apparent surplus and over-
        // charging the treasury cut. If both compose-layer baselines
        // resolve to 0 (no direct pool, or pool too thin), no service
        // charge applies — Darbitex is the only available route.
        let baseline = compute_direct_baseline(in_addr, out_addr, amount_in);
        let (improvement, treasury_cut) = compute_surplus_and_cut(baseline, actual_out);

        if (treasury_cut > 0) {
            let fa_treasury = fungible_asset::extract(&mut fa_out, treasury_cut);
            primary_fungible_store::deposit(TREASURY, fa_treasury);
        };
        let caller_received = fungible_asset::amount(&fa_out);

        event::emit(RoutedSwap {
            swapper,
            metadata_in: in_addr,
            metadata_out: out_addr,
            amount_in,
            direct_out,
            routed_out: actual_out,
            hops: vector::length(&chosen.pools),
            improvement,
            treasury_cut,
            caller_received,
            timestamp: timestamp::now_seconds(),
        });

        fa_out
    }

    // ===== Composable: real-capital cycle closure =====

    /// Close a triangular cycle using the provided `fa_seed` as
    /// capital. The anchor asset is inferred from the seed's
    /// metadata. Module searches for the best cycle of length ≥ 3
    /// that starts and ends at the anchor, executes it, and splits
    /// gross profit 10% to treasury (deposited internally) / 90% to
    /// caller (returned as FA).
    ///
    /// `min_net_profit` is the caller's minimum take-home AFTER the
    /// treasury cut — not the gross profit. If no cycle clears this
    /// floor, the TX aborts and the seed returns via rollback.
    public fun close_triangle_compose(
        caller: address,
        fa_seed: FungibleAsset,
        min_net_profit: u64,
    ): FungibleAsset {
        let anchor_metadata_obj = fungible_asset::asset_metadata(&fa_seed);
        let anchor_addr = object::object_address(&anchor_metadata_obj);
        let seed_amount = fungible_asset::amount(&fa_seed);
        assert!(seed_amount > 0, E_ZERO);

        let cycle = find_best_cycle(anchor_addr, seed_amount, @0x0);
        assert!(cycle.expected_out > 0, E_NO_CYCLE);

        // Pre-check using simulated cycle output. The net caller cut
        // after treasury split must meet the floor. Cycle baseline is
        // implicit = `seed_amount` (cycles return capital + profit, so
        // any output above seed is the surplus).
        assert!(cycle.expected_out >= seed_amount, E_MIN_PROFIT);
        let (expected_gross, expected_treasury) =
            compute_surplus_and_cut(seed_amount, cycle.expected_out);
        let expected_net = expected_gross - expected_treasury;
        assert!(expected_net >= min_net_profit, E_MIN_PROFIT);

        let fa_out = execute_path(caller, &cycle, fa_seed);
        let actual_out = fungible_asset::amount(&fa_out);

        // Post-execution sanity: deterministic integer math implies
        // actual_out == cycle.expected_out, but re-verifying the
        // invariant here is a cheap safety net against future
        // refactors of the simulation / execution paths.
        assert!(actual_out >= seed_amount, E_MIN_PROFIT);
        let (profit, treasury_cut) = compute_surplus_and_cut(seed_amount, actual_out);
        let net_to_caller = profit - treasury_cut;
        assert!(net_to_caller >= min_net_profit, E_MIN_PROFIT);

        if (treasury_cut > 0) {
            let fa_treasury = fungible_asset::extract(&mut fa_out, treasury_cut);
            primary_fungible_store::deposit(TREASURY, fa_treasury);
        };
        let caller_received = fungible_asset::amount(&fa_out);

        event::emit(TriangleClosed {
            caller,
            anchor: anchor_addr,
            seed: seed_amount,
            gross_out: actual_out,
            profit,
            treasury_cut,
            caller_received,
            cycle_hops: vector::length(&cycle.pools),
            timestamp: timestamp::now_seconds(),
        });

        fa_out
    }

    // ===== Composable: flash-loan cycle closure (zero capital) =====

    /// Zero-capital cycle closure via internal flash loan. Module
    /// finds a (borrow_pool, cycle) topology where the borrow pool
    /// is disjoint from cycle legs, flash-borrows `amount` of
    /// `anchor_metadata` from the borrow pool, executes the cycle,
    /// repays the flash, and returns the caller's profit share as
    /// the returned FA. Treasury 10% is deposited internally.
    ///
    /// `min_net_profit` is the caller's minimum take-home AFTER the
    /// treasury cut and the flash-loan repayment (principal + flash
    /// fee) — not the gross cycle output.
    ///
    /// Returns a FA whose amount is the caller's net share (the
    /// principal + flash fee have already been repaid to the borrow
    /// pool before return).
    ///
    /// This path requires an ecosystem with at least one pool that
    /// contains the anchor AND is disjoint from the cycle. For a
    /// 3-pool canonical ecosystem where every pool is in the cycle
    /// the search returns no topology and the function aborts with
    /// `E_NO_CYCLE`; a 4+ pool ecosystem (e.g., adding APT/stAPT
    /// or APT/USD1 alongside the core three) activates it.
    public fun close_triangle_flash_compose(
        caller: address,
        anchor_metadata: Object<Metadata>,
        amount: u64,
        min_net_profit: u64,
    ): FungibleAsset {
        assert!(amount > 0, E_ZERO);
        let anchor_addr = object::object_address(&anchor_metadata);

        let flash = find_best_flash_triangle(anchor_addr, amount);
        assert!(flash.borrow_pool != @0x0, E_NO_CYCLE);

        let flash_fee = pool::compute_flash_fee(amount);
        let required = amount + flash_fee;

        // Pre-check: net caller take-home after flash repay + treasury
        // cut must meet the floor. Flash-cycle baseline is implicit
        // = `required` (principal + flash fee — anything above is profit).
        assert!(flash.cycle.expected_out >= required, E_MIN_PROFIT);
        let (expected_gross, expected_treasury) =
            compute_surplus_and_cut(required, flash.cycle.expected_out);
        let expected_net = expected_gross - expected_treasury;
        assert!(expected_net >= min_net_profit, E_MIN_PROFIT);

        // Flash-borrow the anchor. The hot-potato FlashReceipt must
        // be consumed by flash_repay before this function returns —
        // the Move type system enforces this statically.
        let (fa_borrowed, receipt) =
            pool::flash_borrow(flash.borrow_pool, anchor_metadata, amount);

        let fa_out = execute_path(caller, &flash.cycle, fa_borrowed);
        let actual_out = fungible_asset::amount(&fa_out);

        // Post-execution sanity. Deterministic math implies
        // actual_out == flash.cycle.expected_out; the re-check guards
        // against future refactors and keeps the repay extract safe.
        assert!(actual_out >= required, E_MIN_PROFIT);

        // Split the cycle output: repayment to the flash source,
        // profit to caller + treasury.
        let fa_repay = fungible_asset::extract(&mut fa_out, required);
        pool::flash_repay(flash.borrow_pool, fa_repay, receipt);

        let (profit, treasury_cut) = compute_surplus_and_cut(required, actual_out);
        let net_to_caller = profit - treasury_cut;
        assert!(net_to_caller >= min_net_profit, E_MIN_PROFIT);

        if (treasury_cut > 0) {
            let fa_treasury = fungible_asset::extract(&mut fa_out, treasury_cut);
            primary_fungible_store::deposit(TREASURY, fa_treasury);
        };
        let caller_received = fungible_asset::amount(&fa_out);

        event::emit(FlashTriangleClosed {
            caller,
            anchor: anchor_addr,
            borrow_pool: flash.borrow_pool,
            amount,
            flash_fee,
            gross_out: actual_out,
            profit,
            treasury_cut,
            caller_received,
            cycle_hops: vector::length(&flash.cycle.pools),
            timestamp: timestamp::now_seconds(),
        });

        fa_out
    }

    // ===== Entry wrappers =====

    /// Smart-routed swap from a user's primary store. Thin wrapper
    /// around `swap_compose` with deadline + store integration.
    /// Takes `metadata_in` / `metadata_out` directly — the canonical
    /// direct pool is derived internally, no pool address needed
    /// from the caller.
    public entry fun swap_entry(
        user: &signer,
        metadata_in: Object<Metadata>,
        metadata_out: Object<Metadata>,
        amount_in: u64,
        min_out: u64,
        deadline: u64,
    ) {
        assert!(timestamp::now_seconds() < deadline, E_DEADLINE);
        let user_addr = signer::address_of(user);
        let fa_in = primary_fungible_store::withdraw(user, metadata_in, amount_in);
        let fa_out = swap_compose(user_addr, metadata_out, fa_in, min_out);
        primary_fungible_store::deposit(user_addr, fa_out);
    }

    /// Real-capital cycle closure from a caller's primary store.
    /// `min_net_profit` is the caller's take-home floor AFTER the
    /// 10% treasury cut, not gross.
    public entry fun close_triangle(
        caller: &signer,
        anchor_metadata: Object<Metadata>,
        seed_amount: u64,
        min_net_profit: u64,
        deadline: u64,
    ) {
        assert!(timestamp::now_seconds() < deadline, E_DEADLINE);
        let caller_addr = signer::address_of(caller);
        let fa_seed = primary_fungible_store::withdraw(caller, anchor_metadata, seed_amount);
        let fa_out = close_triangle_compose(caller_addr, fa_seed, min_net_profit);
        primary_fungible_store::deposit(caller_addr, fa_out);
    }

    /// Zero-capital flash cycle closure. Caller pays only gas;
    /// profit is deposited to their primary store. `min_net_profit`
    /// is the caller's take-home floor AFTER flash repay and the
    /// 10% treasury cut.
    public entry fun close_triangle_flash(
        caller: &signer,
        anchor_metadata: Object<Metadata>,
        amount: u64,
        min_net_profit: u64,
        deadline: u64,
    ) {
        assert!(timestamp::now_seconds() < deadline, E_DEADLINE);
        let caller_addr = signer::address_of(caller);
        let fa_out = close_triangle_flash_compose(caller_addr, anchor_metadata, amount, min_net_profit);
        primary_fungible_store::deposit(caller_addr, fa_out);
    }

    // ===== Quote views (off-chain path discovery) =====

    // Quote the best linear path from `from` to `to` carrying
    // `amount_in`. Returns (pools, expected_out) of the
    // yield-maximizing path up to MAX_HOPS. expected_out = 0 means
    // no path exists.
    #[view]
    public fun quote_best_path(
        from: address,
        to: address,
        amount_in: u64,
    ): (vector<address>, u64) {
        let best = find_best_path(from, to, amount_in);
        (best.pools, best.expected_out)
    }

    // Quote the best closed cycle at `anchor` carrying `seed_amount`.
    // Returns (pools, expected_out) of the cycle with the highest
    // gross output. expected_out = 0 means no cycle exists.
    #[view]
    public fun quote_best_cycle(
        anchor: address,
        seed_amount: u64,
    ): (vector<address>, u64) {
        let best = find_best_cycle(anchor, seed_amount, @0x0);
        (best.pools, best.expected_out)
    }

    // Quote the best flash-triangle topology at `anchor` for a
    // borrow of `amount`. Returns (borrow_pool, pools,
    // expected_out). borrow_pool == @0x0 means no valid topology
    // was found.
    #[view]
    public fun quote_best_flash_triangle(
        anchor: address,
        amount: u64,
    ): (address, vector<address>, u64) {
        let flash = find_best_flash_triangle(anchor, amount);
        (
            flash.borrow_pool,
            flash.cycle.pools,
            flash.cycle.expected_out,
        )
    }

    // Quote an arbitrary pre-computed path: simulate feeding
    // `amount_in` of `from` through each pool in `pool_path`
    // sequentially, returning the final output. Returns 0 if the
    // path is invalid (a pool in the sequence does not contain the
    // current asset).
    #[view]
    public fun quote_path(
        pool_path: vector<address>,
        from: address,
        amount_in: u64,
    ): u64 {
        let current = from;
        let amt = amount_in;
        let n = vector::length(&pool_path);
        let i = 0;
        while (i < n) {
            let pool_addr = *vector::borrow(&pool_path, i);
            let (other, _, leg_out) = simulate_leg(pool_addr, current, amt);
            if (leg_out == 0) return 0;
            current = other;
            amt = leg_out;
            i = i + 1;
        };
        amt
    }
}
