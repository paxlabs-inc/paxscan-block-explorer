-- Copyright © 2026 Paxlabs Inc. All rights reserved.
-- SPDX-License-Identifier: LicenseRef-Paxlabs-Matrix-Protocol
--
-- ============================================================================
-- 0003_tokens_contracts — TOKENS, NFT INSTANCES, TRANSFERS, CONTRACT VERIFY
-- ============================================================================
-- Owns: token-indexer's token catalog + transfers, and the verifier's full
-- contract-verification surface (sources, statuses, proxy resolution, decoded
-- methods, audits). Token balances live in 0002_balances.
-- ============================================================================

BEGIN;

-- ── TOKENS ──────────────────────────────────────────────────────────────────
CREATE TABLE tokens (
    address         BYTEA  PRIMARY KEY,
    type            TEXT   NOT NULL,                 -- erc20 / erc721 / erc1155
    name            TEXT,
    symbol          TEXT,
    decimals        SMALLINT,
    total_supply    NUMERIC(78,0),
    holder_count    BIGINT NOT NULL DEFAULT 0,
    transfer_count  BIGINT NOT NULL DEFAULT 0,
    icon_url        TEXT,
    is_standard     BOOLEAN NOT NULL DEFAULT TRUE,   -- FALSE => non-standard balanceOf; API marks unverified
    balance_slot    SMALLINT,                         -- storage slot of _balances mapping (gRPC Storage verify)
    skip_metadata   BOOLEAN NOT NULL DEFAULT FALSE,  -- spam/broken metadata: stop refetching
    first_seen_block BIGINT,
    cataloged_at    TIMESTAMPTZ
);
CREATE INDEX tokens_symbol_trgm   ON tokens USING gin (symbol gin_trgm_ops);
CREATE INDEX tokens_name_trgm     ON tokens USING gin (name   gin_trgm_ops);
CREATE INDEX tokens_holders_idx   ON tokens (holder_count DESC);
CREATE INDEX tokens_transfers_idx ON tokens (transfer_count DESC);   -- "most active tokens" ranking

-- ── NFT INSTANCES (erc721 / erc1155 per-id) ─────────────────────────────────
CREATE TABLE token_instances (
    token       BYTEA NOT NULL,
    token_id    NUMERIC(78,0) NOT NULL,
    owner       BYTEA,                               -- current owner (erc721); NULL for erc1155 multi-owner
    token_uri   TEXT,
    metadata    JSONB,
    image_url   TEXT,
    is_unique   BOOLEAN,                             -- true when supply == 1
    minted_block BIGINT,
    PRIMARY KEY (token, token_id)
);
CREATE INDEX token_instances_owner_idx ON token_instances (owner) WHERE owner IS NOT NULL;

-- ── TOKEN TRANSFERS (partitioned by block_number) ───────────────────────────
CREATE TABLE token_transfers (
    block_number BIGINT NOT NULL,
    log_index    INT    NOT NULL,
    tx_hash      BYTEA  NOT NULL,
    token        BYTEA  NOT NULL,
    token_type   TEXT   NOT NULL,                    -- erc20 / erc721 / erc1155
    from_addr    BYTEA  NOT NULL,
    to_addr      BYTEA  NOT NULL,
    value        NUMERIC(78,0),                       -- erc20 / erc1155 amount
    token_id     NUMERIC(78,0) NOT NULL DEFAULT 0,    -- erc721/erc1155 id; 0 for erc20 (PK column => must be NOT NULL)
    PRIMARY KEY (block_number, log_index, token_id)
) PARTITION BY RANGE (block_number);
CREATE TABLE token_transfers_default PARTITION OF token_transfers DEFAULT;
CREATE INDEX token_transfers_token_idx    ON token_transfers (token,     block_number DESC);
CREATE INDEX token_transfers_from_idx     ON token_transfers (from_addr, block_number DESC);
CREATE INDEX token_transfers_to_idx       ON token_transfers (to_addr,   block_number DESC);
CREATE INDEX token_transfers_tx_idx       ON token_transfers (tx_hash);
CREATE INDEX token_transfers_token_id_idx ON token_transfers (token, token_id, block_number DESC);  -- per-NFT id transfer history

-- ── VERIFIED CONTRACTS ──────────────────────────────────────────────────────
CREATE TABLE smart_contracts (
    address           BYTEA  PRIMARY KEY,
    name              TEXT,
    compiler          TEXT,                           -- e.g. solc
    compiler_version  TEXT,
    evm_version       TEXT,
    optimization      BOOLEAN,
    optimization_runs INT,
    license           TEXT,
    source            TEXT,                           -- primary/flattened source
    abi               JSONB,
    constructor_args  BYTEA,
    is_proxy          BOOLEAN NOT NULL DEFAULT FALSE,
    implementation    BYTEA,                          -- resolved proxy target (see proxy_implementations)
    creator           BYTEA,
    creation_tx_hash  BYTEA,
    verified_via      TEXT,                           -- standard-json / multi-part / flattened / tachyon
    verified_at       TIMESTAMPTZ
);
CREATE INDEX smart_contracts_name_trgm   ON smart_contracts USING gin (name gin_trgm_ops);
CREATE INDEX smart_contracts_creator_idx ON smart_contracts (creator) WHERE creator IS NOT NULL;  -- "contracts deployed by X"

-- Multi-file verification: additional source files keyed by contract.
CREATE TABLE smart_contracts_additional_sources (
    contract  BYTEA NOT NULL REFERENCES smart_contracts(address) ON DELETE CASCADE,
    file_name TEXT  NOT NULL,
    source    TEXT  NOT NULL,
    PRIMARY KEY (contract, file_name)
);

-- Async verification job status (unifies Blockscout's contract + proxy status
-- tables via `kind`).
CREATE TABLE verification_statuses (
    uid        TEXT PRIMARY KEY,                      -- verification job id
    address    BYTEA NOT NULL,
    kind       TEXT  NOT NULL DEFAULT 'contract',     -- contract | proxy
    status     TEXT  NOT NULL,                        -- pending | pass | fail
    error      TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX verification_statuses_addr_idx    ON verification_statuses (address);
CREATE INDEX verification_statuses_pending_idx ON verification_statuses (created_at) WHERE status = 'pending';  -- verifier work queue

-- Proxy → implementation resolution (EIP-1967 / 1822 / beacon / diamond …).
CREATE TABLE proxy_implementations (
    proxy           BYTEA PRIMARY KEY,
    implementations BYTEA[] NOT NULL,                 -- 1 for most proxies, N for diamonds
    proxy_type      TEXT,                             -- eip1167 | eip1967 | eip1822 | beacon | gnosis | diamond
    updated_block   BIGINT
);
CREATE INDEX proxy_implementations_impl_idx ON proxy_implementations USING gin (implementations);  -- reverse lookup: proxies pointing at impl X

-- Decoded 4-byte function/event selectors for calldata + log decoding.
CREATE TABLE contract_methods (
    selector  BYTEA PRIMARY KEY,                      -- 4-byte function selector / 32-byte event topic0
    is_event  BOOLEAN NOT NULL DEFAULT FALSE,
    signature TEXT NOT NULL,                          -- e.g. transfer(address,uint256)
    abi       JSONB NOT NULL
);

-- Third-party audit reports surfaced on the contract page.
CREATE TABLE smart_contract_audit_reports (
    id         BIGSERIAL PRIMARY KEY,
    address    BYTEA NOT NULL,
    auditor    TEXT,
    report_url TEXT,
    audited_at DATE,
    metadata   JSONB
);
CREATE INDEX audit_reports_addr_idx ON smart_contract_audit_reports (address);

COMMIT;
