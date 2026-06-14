-- Copyright © 2026 Paxlabs Inc. All rights reserved.
-- SPDX-License-Identifier: LicenseRef-Paxlabs-Matrix-Protocol
--
-- ============================================================================
-- PAXEER EXPLORER — CANONICAL DATABASE SCHEMA (source of truth)
-- ============================================================================
-- migration: 0001_init
--
-- This schema is THE integration contract for the Paxeer block explorer that
-- replaces Blockscout/Paxscan. Every microservice (ingestor, backfiller,
-- token-indexer, api, realtime, search, verifier, stats) codes against it.
-- The explorer is the authoritative source of truth for token + coin balances
-- consumed by the Paxport Wallet app and the Matrix agents.
--
-- ── CHAIN PARAMETERS (grounded) ─────────────────────────────────────────────
--   Native coin       : PAX, 18 decimals
--   Base denom        : ahpx  (1 PAX = 1e18 ahpx)   display: hpx
--   EVM chain id      : 125          Cosmos chain id: hyperpax_125-1
--   Client            : Evmos v18 fork (evmosd / CometBFT)
--   Bech32 prefix     : pax (pax1…)
--   Finality          : instant deterministic CometBFT  => NO reorgs
--
-- ── NODE-SAFETY RULE (non-negotiable) ───────────────────────────────────────
--   The Paxeer nodes are crashed by EVM-level JSON-RPC (eth_getBalance,
--   eth_call, eth_getLogs, filters, debug_trace). Tendermint RPC + Cosmos/evm
--   gRPC + Cosmos REST are fine. Therefore:
--     • ingest        -> Tendermint /block + /block_results (decode
--                        MsgEthereumTx + ethereum_tx/tx_log events)
--     • coin balance  -> evm-module gRPC Query/Balance(0xaddr)  (denom ahpx)
--     • token verify  -> evm-module gRPC Query/Storage (raw slot read)
--     • code/abi      -> evm-module gRPC Query/Code
--   NEVER hit eth_* JSON-RPC for balances/state/ingest.
--
-- ── BALANCE SOURCE-OF-TRUTH MODEL ───────────────────────────────────────────
--   Coin (PAX):  authoritative live value from evm/bank gRPC; cached in
--                addresses.coin_balance with coin_balance_height; refreshed for
--                every address touched per block + on-demand on stale API read.
--   Tokens:      complete log-derived running balance (genesis backfill from
--                Paxscan + live ingest; safe because there are no reorgs), with
--                a gRPC Storage reconciliation lane (token_balances.source /
--                verified_height) and non-standard-token flagging
--                (tokens.is_standard).
--
-- ── CONVENTIONS ─────────────────────────────────────────────────────────────
--   • addresses / hashes / topics / bytecode : BYTEA (raw bytes, no 0x prefix)
--   • uint256 / wei-scale values             : NUMERIC(78,0)  (uint256 max < 1e78)
--   • timestamps                             : TIMESTAMPTZ (UTC)
--   • high-volume tables are RANGE-partitioned by block_number; a maintenance
--     job pre-creates partitions (e.g. one per 1,000,000 blocks). A DEFAULT
--     partition is attached so inserts never fail if a range is missing.
-- ============================================================================

BEGIN;

CREATE EXTENSION IF NOT EXISTS pg_trgm;  -- trigram search (search service: names/symbols)

-- ============================================================================
-- BLOCKS
-- ============================================================================
CREATE TABLE blocks (
    number        BIGINT       PRIMARY KEY,
    hash          BYTEA        NOT NULL UNIQUE,
    parent_hash   BYTEA        NOT NULL,
    timestamp     TIMESTAMPTZ  NOT NULL,
    miner         BYTEA        NOT NULL,
    gas_used      NUMERIC(78,0) NOT NULL,
    gas_limit     NUMERIC(78,0) NOT NULL,
    base_fee      NUMERIC(78,0),
    tx_count      INT          NOT NULL DEFAULT 0,
    size          INT,
    cosmos_height BIGINT       NOT NULL    -- Tendermint height the block was decoded from
);
CREATE INDEX blocks_timestamp_idx ON blocks (timestamp DESC);
CREATE INDEX blocks_miner_idx     ON blocks (miner, number DESC);

-- ============================================================================
-- TRANSACTIONS  (partitioned by block_number)
-- ============================================================================
CREATE TABLE transactions (
    hash           BYTEA        NOT NULL,
    block_number   BIGINT       NOT NULL,
    block_index    INT          NOT NULL,         -- position within the block
    from_addr      BYTEA        NOT NULL,
    to_addr        BYTEA,                          -- NULL = contract creation
    value          NUMERIC(78,0) NOT NULL,         -- ahpx
    nonce          BIGINT       NOT NULL,
    gas            NUMERIC(78,0) NOT NULL,
    gas_used       NUMERIC(78,0),
    gas_price      NUMERIC(78,0),
    max_fee        NUMERIC(78,0),
    max_priority   NUMERIC(78,0),
    input          BYTEA,
    status         SMALLINT,                       -- 1 success / 0 fail (ethereum_tx event)
    contract_addr  BYTEA,                          -- set on contract creation
    tx_type        SMALLINT,                       -- 0 legacy / 1 access-list / 2 dynamic-fee
    cosmos_tx_hash BYTEA,                           -- wrapping MsgEthereumTx hash (forensics)
    revert_reason  TEXT,                             -- decoded revert reason (Paxscan transaction_errors)
    PRIMARY KEY (block_number, block_index)
) PARTITION BY RANGE (block_number);

CREATE TABLE transactions_default PARTITION OF transactions DEFAULT;

-- A unique index on a partitioned table MUST include the partition key, so a
-- standalone UNIQUE (hash) is illegal here; a plain per-partition hash index
-- would also force a probe of EVERY partition (the block_number is unknown on a
-- /tx/0x… read). Both are avoided: tx-by-hash resolves through the unpartitioned
-- transaction_lookups table (one B-tree probe) into the exact (block_number,
-- block_index), then the row is fetched by PK from the single pruned partition.
CREATE INDEX transactions_from_idx     ON transactions (from_addr, block_number DESC);
CREATE INDEX transactions_to_idx       ON transactions (to_addr,   block_number DESC);
CREATE INDEX transactions_contract_idx ON transactions (contract_addr) WHERE contract_addr IS NOT NULL;

-- Global hash -> location resolver (unpartitioned; no reorgs => append-only,
-- stable). The ingestor/backfiller MUST upsert this in lockstep with every
-- transactions row. This is the sole node for the hottest read path (/tx/0x…).
CREATE TABLE transaction_lookups (
    hash         BYTEA  PRIMARY KEY,
    block_number BIGINT NOT NULL,
    block_index  INT    NOT NULL
);

-- ============================================================================
-- LOGS  (partitioned by block_number)
-- ============================================================================
CREATE TABLE logs (
    block_number BIGINT NOT NULL,
    tx_hash      BYTEA  NOT NULL,
    log_index    INT    NOT NULL,                  -- global index within the block
    address      BYTEA  NOT NULL,
    topic0       BYTEA,
    topic1       BYTEA,
    topic2       BYTEA,
    topic3       BYTEA,
    data         BYTEA,
    PRIMARY KEY (block_number, log_index)
) PARTITION BY RANGE (block_number);

CREATE TABLE logs_default PARTITION OF logs DEFAULT;

CREATE INDEX logs_address_idx     ON logs (address, block_number DESC);
CREATE INDEX logs_topic0_idx      ON logs (topic0,  block_number DESC);
CREATE INDEX logs_addr_topic0_idx ON logs (address, topic0, block_number DESC);  -- contract event tab (e.g. Transfer of token X)
CREATE INDEX logs_tx_idx          ON logs (tx_hash);

-- ============================================================================
-- INTERNAL TRANSACTIONS  (call traces; ETL'd from Paxscan, partitioned)
-- ============================================================================
CREATE TABLE internal_transactions (
    block_number          BIGINT NOT NULL,
    tx_index              INT    NOT NULL,          -- parent tx position in block
    index                 INT    NOT NULL,          -- internal-tx position within the trace
    tx_hash               BYTEA  NOT NULL,
    type                  TEXT,                      -- call / create / selfdestruct / reward
    call_type             TEXT,                      -- call / delegatecall / staticcall / callcode
    from_addr             BYTEA,
    to_addr               BYTEA,
    value                 NUMERIC(78,0),             -- ahpx
    gas                   NUMERIC(78,0),
    gas_used              NUMERIC(78,0),
    input                 BYTEA,
    output                BYTEA,
    error                 TEXT,                      -- non-null => reverted internal call
    created_contract_addr BYTEA,                     -- for type=create
    trace_address         INT[],                     -- path within the call tree
    PRIMARY KEY (block_number, tx_index, index)
) PARTITION BY RANGE (block_number);

CREATE TABLE internal_transactions_default PARTITION OF internal_transactions DEFAULT;

CREATE INDEX internal_tx_hash_idx ON internal_transactions (tx_hash);
CREATE INDEX internal_tx_from_idx ON internal_transactions (from_addr, block_number DESC) WHERE from_addr IS NOT NULL;
CREATE INDEX internal_tx_to_idx   ON internal_transactions (to_addr,   block_number DESC) WHERE to_addr   IS NOT NULL;

-- ============================================================================
-- ADDRESSES  +  COIN (PAX) BALANCE — SOURCE OF TRUTH
-- ============================================================================
CREATE TABLE addresses (
    address             BYTEA  PRIMARY KEY,         -- 0x… (20 bytes)
    bech32              TEXT,                         -- pax1… (deterministically derived; stored for API)
    is_contract         BOOLEAN NOT NULL DEFAULT FALSE,
    coin_balance        NUMERIC(78,0) NOT NULL DEFAULT 0,  -- ahpx, from evm/bank gRPC Balance
    coin_balance_height BIGINT,                       -- chain height the balance was verified at
    nonce               BIGINT NOT NULL DEFAULT 0,
    tx_count            BIGINT NOT NULL DEFAULT 0,
    first_seen_block    BIGINT,
    bytecode_hash       BYTEA
) WITH (fillfactor = 90);   -- coin_balance / nonce / tx_count churn per block; leave HOT-update headroom
CREATE UNIQUE INDEX addresses_bech32_idx  ON addresses (bech32) WHERE bech32 IS NOT NULL;     -- 1:1 with eth addr
CREATE INDEX addresses_coin_balance_idx   ON addresses (coin_balance DESC) WHERE coin_balance > 0;  -- rich list (skips zero-balance churn)
CREATE INDEX addresses_stale_idx          ON addresses (coin_balance_height ASC NULLS FIRST);       -- refresh sweep: unverified first

-- Tokens, transfers, NFT instances and the balance surface (current /
-- historical / daily, coin + token) live in 0002_balances + 0003_tokens_contracts.
-- The full contract-verification surface is in 0003_tokens_contracts. Labels,
-- stats, market history and validators are in 0004_meta_stats. The Paxeer
-- precompile economy tables (streams, scheduler, oracle, TEE) plus ERC-4337
-- user_operations and EIP-7702 signed_authorizations are in 0005_paxeer.

-- ============================================================================
-- INDEXER BOOKKEEPING
-- ============================================================================
CREATE TABLE indexer_state (
    id              SMALLINT PRIMARY KEY DEFAULT 1 CHECK (id = 1),  -- singleton row
    last_block      BIGINT  NOT NULL DEFAULT 0,        -- tip-follow cursor (ingestor)
    backfill_done   BOOLEAN NOT NULL DEFAULT FALSE,    -- Paxscan ETL complete
    backfill_cursor BIGINT,                             -- backfiller progress (descending from tip)
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
INSERT INTO indexer_state (id) VALUES (1) ON CONFLICT DO NOTHING;

COMMIT;

-- ============================================================================
-- LISTEN/NOTIFY CHANNELS  (ingestor -> realtime; documented here as the seam)
-- ============================================================================
--   new_block : payload {"number":<int>,"hash":"0x…","tx_count":<int>}
--   new_tx    : payload {"hash":"0x…","block":<int>,"from":"0x…","to":"0x…"}
--   new_log   : payload {"address":"0x…","topic0":"0x…","block":<int>}
-- The ingestor emits NOTIFY on commit of each block; the realtime service
-- LISTENs and fans out to WS/SSE subscribers. No node polling on the read path.
