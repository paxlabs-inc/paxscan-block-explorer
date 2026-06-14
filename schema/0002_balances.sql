-- Copyright © 2026 Paxlabs Inc. All rights reserved.
-- SPDX-License-Identifier: LicenseRef-Paxlabs-Matrix-Protocol
--
-- ============================================================================
-- 0002_balances — BALANCE SURFACE (SOURCE OF TRUTH)
-- ============================================================================
-- The Paxport Wallet app and the Matrix agents treat these tables as the
-- authoritative balance source. Coin (PAX) values come from evm/bank gRPC
-- (denom ahpx); token values are log-derived running balances with a gRPC
-- Storage reconciliation lane. NO eth_* JSON-RPC is ever used to populate them.
--
-- Mirrors Blockscout's split (current vs. historical vs. daily) so the
-- Etherscan-compatible API and the balance-history charts both work, but the
-- population path is node-safe gRPC, not eth_getBalance.
-- ============================================================================

BEGIN;

-- ── COIN (PAX) BALANCE HISTORY ──────────────────────────────────────────────
-- One row per (address, block) where the native balance changed. value is the
-- exact ahpx balance read from evm-module gRPC Query/Balance at that height.
-- addresses.coin_balance (0001) holds the hot "current" value; this is history.
-- Highest-growth table on the chain (one row per address per balance-changing
-- block; ~2 rows per native-value tx). RANGE-partitioned by block_number so it
-- stays prunable and vacuum/retention stay bounded. The PK (address,
-- block_number) already serves the per-address history scan ordered by height.
CREATE TABLE address_coin_balances (
    address      BYTEA  NOT NULL,
    block_number BIGINT NOT NULL,
    value        NUMERIC(78,0) NOT NULL,   -- ahpx at this height (gRPC-verified)
    delta        NUMERIC(78,0),            -- change vs. previous record (nullable)
    PRIMARY KEY (address, block_number)
) PARTITION BY RANGE (block_number);
CREATE TABLE address_coin_balances_default PARTITION OF address_coin_balances DEFAULT;
CREATE INDEX address_coin_balances_block_idx ON address_coin_balances (block_number DESC);

-- Daily end-of-day coin balance per address (drives the balance-history chart).
CREATE TABLE address_coin_balances_daily (
    address BYTEA NOT NULL,
    day     DATE  NOT NULL,
    value   NUMERIC(78,0) NOT NULL,        -- end-of-day ahpx balance
    PRIMARY KEY (address, day)
);
CREATE INDEX address_coin_balances_daily_day_idx ON address_coin_balances_daily (day);

-- ── TOKEN BALANCES — CURRENT (hot path; authoritative reads) ────────────────
-- The fast lookup used by account/tokenbalance + addresstokenbalance and by
-- Paxport/Matrix. value is the log-derived running balance; source +
-- verified_height record whether it has been reconciled against raw chain
-- storage via gRPC.
CREATE TABLE address_current_token_balances (
    address         BYTEA  NOT NULL,
    token           BYTEA  NOT NULL,
    token_id        NUMERIC(78,0) NOT NULL DEFAULT 0,   -- 0 for fungible (erc20)
    value           NUMERIC(78,0) NOT NULL,             -- current balance
    block_number    BIGINT NOT NULL,                    -- height of last delta applied
    verified_height BIGINT,                              -- last gRPC Storage reconcile (NULL = log-only)
    source          SMALLINT NOT NULL DEFAULT 0,         -- 0 log_derived, 1 storage_verified
    PRIMARY KEY (address, token, token_id)
) WITH (fillfactor = 90);   -- value/block_number rewritten on every transfer; HOT-update headroom
CREATE INDEX actb_holders_idx ON address_current_token_balances (token, value DESC) WHERE value > 0;  -- top holders (skips zeroed-out churn)
CREATE INDEX actb_address_idx ON address_current_token_balances (address);
CREATE INDEX actb_stale_idx   ON address_current_token_balances (verified_height ASC NULLS FIRST);    -- reconcile sweep: log-only first

-- ── TOKEN BALANCES — HISTORICAL (per-block snapshots) ───────────────────────
-- Per-block token-balance snapshots: also unbounded growth, so partitioned by
-- block_number like the coin history above.
CREATE TABLE address_token_balances (
    address      BYTEA  NOT NULL,
    token        BYTEA  NOT NULL,
    token_id     NUMERIC(78,0) NOT NULL DEFAULT 0,
    block_number BIGINT NOT NULL,
    value        NUMERIC(78,0) NOT NULL,
    PRIMARY KEY (address, token, token_id, block_number)
) PARTITION BY RANGE (block_number);
CREATE TABLE address_token_balances_default PARTITION OF address_token_balances DEFAULT;
CREATE INDEX atb_token_block_idx ON address_token_balances (token, block_number DESC);
CREATE INDEX atb_address_idx     ON address_token_balances (address, block_number DESC);

COMMIT;
