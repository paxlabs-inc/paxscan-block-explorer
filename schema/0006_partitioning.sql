-- Copyright © 2026 Paxlabs Inc. All rights reserved.
-- SPDX-License-Identifier: LicenseRef-Paxlabs-Matrix-Protocol
--
-- ============================================================================
-- 0006_partitioning — RANGE-PARTITION MAINTENANCE (makes partitioning real)
-- ============================================================================
-- Migrations 0001-0003 declare the high-volume tables PARTITION BY RANGE
-- (block_number) but ship only a DEFAULT partition. If rows land in DEFAULT the
-- planner cannot prune, vacuum/retention cannot target ranges, and — critically —
-- Postgres then REFUSES to create the matching range partition (it would overlap
-- rows already in DEFAULT). So real, pre-created range partitions are mandatory;
-- the DEFAULT partitions exist only as a never-should-be-hit safety net.
--
-- Contract for the services:
--   • The ingestor (and backfiller) MUST call
--         SELECT ensure_block_partitions(<current_tip>);
--     periodically (e.g. every ~10k blocks or once a minute, NOT every block).
--   • p_ahead keeps a forward buffer so a fast-moving tip never out-runs the
--     partitions and spills into DEFAULT. With the defaults below there are
--     always ≥ 2,000,000 blocks of headroom.
--   • If DEFAULT ever becomes non-empty (maintenance lapsed), move those rows
--     into their range partition before the gap can be re-created.
--
-- Sizing: 1,000,000 blocks per partition keeps both pruning granularity and the
-- total partition count low (100M blocks => ~100 partitions per table, cheap for
-- MergeAppend on the recent-first feed queries).
-- ============================================================================

BEGIN;

-- The six tables declared PARTITION BY RANGE (block_number) across 0001-0003.
CREATE OR REPLACE FUNCTION _paxeer_partitioned_tables()
RETURNS TEXT[] LANGUAGE sql IMMUTABLE AS $$
    SELECT ARRAY[
        'transactions',
        'logs',
        'internal_transactions',
        'token_transfers',
        'address_coin_balances',
        'address_token_balances'
    ];
$$;

-- Ensure block_number range partitions exist for every partitioned table from 0
-- up to (tip rounded up by p_size) + p_ahead buffer windows. Idempotent: existing
-- partitions are skipped via to_regclass, so it is safe to call on every tick.
CREATE OR REPLACE FUNCTION ensure_block_partitions(
    p_upto  BIGINT,
    p_size  BIGINT DEFAULT 1000000,
    p_ahead INT    DEFAULT 2
) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    t    TEXT;
    hi   BIGINT := ((p_upto / p_size) + p_ahead) * p_size;  -- exclusive upper bound to provision through
    lo   BIGINT;
    part TEXT;
BEGIN
    IF p_size <= 0 THEN
        RAISE EXCEPTION 'p_size must be positive (got %)', p_size;
    END IF;

    FOREACH t IN ARRAY _paxeer_partitioned_tables() LOOP
        lo := 0;
        WHILE lo < hi LOOP
            part := format('%s_p%s', t, lo / p_size);   -- e.g. transactions_p0 = [0, 1e6)
            IF to_regclass(part) IS NULL THEN
                EXECUTE format(
                    'CREATE TABLE %I PARTITION OF %I FOR VALUES FROM (%s) TO (%s)',
                    part, t, lo, lo + p_size
                );
            END IF;
            lo := lo + p_size;
        END LOOP;
    END LOOP;
END;
$$;

-- Provision the initial partitions so the very first ingested blocks never touch
-- DEFAULT. p_upto=0 with p_ahead=2 creates [0,1e6) and [1e6,2e6) for each table.
SELECT ensure_block_partitions(0);

COMMIT;
