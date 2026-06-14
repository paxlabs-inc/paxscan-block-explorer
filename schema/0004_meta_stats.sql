-- Copyright © 2026 Paxlabs Inc. All rights reserved.
-- SPDX-License-Identifier: LicenseRef-Paxlabs-Matrix-Protocol
--
-- ============================================================================
-- 0004_meta_stats — LABELS, TAGS, SAFETY, MARKET + CHAIN STATS, VALIDATORS
-- ============================================================================
-- Curation/metadata (address names, tags, Paxeer system labels, scam badges),
-- the stats service surface (market history, daily tx stats), the Cosmos-PoS
-- validator set, and a small key/value cache for counters + chain constants.
-- ============================================================================

BEGIN;

-- ── ADDRESS METADATA ────────────────────────────────────────────────────────
CREATE TABLE address_names (
    address      BYTEA NOT NULL,
    name         TEXT  NOT NULL,
    primary_name BOOLEAN NOT NULL DEFAULT FALSE,      -- the display name to prefer
    metadata     JSONB,
    PRIMARY KEY (address, name)
);
CREATE INDEX address_names_primary_idx ON address_names (address) WHERE primary_name;
CREATE INDEX address_names_name_trgm   ON address_names USING gin (name gin_trgm_ops);  -- search service: label lookup

CREATE TABLE address_tags (
    address  BYTEA NOT NULL,
    tag      TEXT  NOT NULL,
    tag_type TEXT,                                    -- protocol | generic | name | exchange …
    PRIMARY KEY (address, tag)
);
CREATE INDEX address_tags_tag_idx ON address_tags (tag);

-- Paxeer-native system labels: precompiles + core contracts (streams 0x…0906,
-- scheduler 0x…0905, oracle 0x…0903, PoFQ 0x…0904, TEEAttestor 0x…0907,
-- staking 0x…0800, bech32 0x…0400, EIP712 0x…0908, …) and the token registry.
CREATE TABLE paxeer_address_labels (
    address  BYTEA PRIMARY KEY,
    label    TEXT  NOT NULL,                          -- human label (e.g. "Payment Streams Precompile")
    category TEXT,                                    -- precompile | system | token | dex | bridge | …
    metadata JSONB
);
CREATE INDEX paxeer_address_labels_cat_idx ON paxeer_address_labels (category);

-- Scam / phishing badges shown as a warning on the address page.
CREATE TABLE scam_address_badge_mappings (
    address    BYTEA PRIMARY KEY,
    reason     TEXT,
    source     TEXT,                                  -- who flagged it
    flagged_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ── MARKET + CHAIN STATS ────────────────────────────────────────────────────
CREATE TABLE market_history (
    day        DATE PRIMARY KEY,
    opening    NUMERIC,
    closing    NUMERIC,
    high       NUMERIC,
    low        NUMERIC,
    market_cap NUMERIC,
    volume     NUMERIC
);

CREATE TABLE transaction_stats (
    day              DATE PRIMARY KEY,
    tx_count         BIGINT NOT NULL DEFAULT 0,
    gas_used         NUMERIC(78,0) NOT NULL DEFAULT 0,
    total_fee        NUMERIC(78,0) NOT NULL DEFAULT 0,   -- ahpx
    active_addresses BIGINT NOT NULL DEFAULT 0,
    new_addresses    BIGINT NOT NULL DEFAULT 0
);

-- ── VALIDATORS (Cosmos PoS set; read via Cosmos gRPC/staking, node-safe) ─────
CREATE TABLE validators (
    operator_address  TEXT PRIMARY KEY,               -- paxvaloper…
    consensus_address BYTEA,
    eth_address       BYTEA,                           -- evm-mapped account
    moniker           TEXT,
    voting_power      NUMERIC(78,0),
    commission_rate   NUMERIC,
    jailed            BOOLEAN NOT NULL DEFAULT FALSE,
    status            TEXT,                            -- bonded | unbonding | unbonded
    uptime            NUMERIC,
    updated_height    BIGINT
);
CREATE INDEX validators_power_idx ON validators (voting_power DESC);
CREATE INDEX validators_eth_idx   ON validators (eth_address) WHERE eth_address IS NOT NULL;  -- resolve validator by evm address

-- ── COUNTERS / CHAIN CONSTANTS CACHE ────────────────────────────────────────
-- Cheap key/value for cached aggregates (total_txs, total_addresses,
-- average_block_time, total_supply, gas_price_oracle, …) the API serves hot.
CREATE TABLE constants (
    key        TEXT PRIMARY KEY,
    value      TEXT NOT NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

COMMIT;
