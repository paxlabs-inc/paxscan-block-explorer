-- Copyright © 2026 Paxlabs Inc. All rights reserved.
-- SPDX-License-Identifier: LicenseRef-Paxlabs-Matrix-Protocol
--
-- ============================================================================
-- 0005_paxeer — PAXEER-NATIVE ECONOMY (precompiles) + AA/7702
-- ============================================================================
-- These are the explorer's differentiators over a vanilla EVM scanner. They
-- index the Paxeer machine-economy precompiles by decoding their emitted logs
-- (node-safe; no eth_call), plus ERC-4337 user operations and EIP-7702
-- delegations that a wallet/agent stack depends on.
--
-- Precompile map (low bytes of the 0x…09xx system range):
--   payment streams 0x…0906 · scheduler 0x…0905 · oracle 0x…0903
--   PoFQ/reputation 0x…0904 · TEEAttestor 0x…0907 · EIP712 0x…0908
-- ============================================================================

BEGIN;

-- ── PAYMENT STREAMS (0x…0906) ───────────────────────────────────────────────
CREATE TABLE paxeer_payment_streams (
    stream_id       NUMERIC(78,0) PRIMARY KEY,
    payer           BYTEA NOT NULL,
    payee           BYTEA NOT NULL,
    token           BYTEA,                            -- NULL / 0x00… = native PAX
    deposit         NUMERIC(78,0) NOT NULL,
    rate_per_second NUMERIC(78,0),
    start_time      TIMESTAMPTZ,
    stop_time       TIMESTAMPTZ,
    withdrawn       NUMERIC(78,0) NOT NULL DEFAULT 0,
    remaining       NUMERIC(78,0),
    status          TEXT,                             -- active | settled | cancelled
    created_block   BIGINT,
    created_tx      BYTEA
);
CREATE INDEX paxeer_streams_payer_idx ON paxeer_payment_streams (payer);
CREATE INDEX paxeer_streams_payee_idx ON paxeer_payment_streams (payee);
CREATE INDEX paxeer_streams_status_idx ON paxeer_payment_streams (status);

CREATE TABLE paxeer_stream_settlements (
    id           BIGSERIAL PRIMARY KEY,
    stream_id    NUMERIC(78,0) NOT NULL,
    amount       NUMERIC(78,0) NOT NULL,
    recipient    BYTEA NOT NULL,
    block_number BIGINT NOT NULL,
    tx_hash      BYTEA NOT NULL,
    settled_at   TIMESTAMPTZ
);
CREATE INDEX paxeer_settlements_stream_idx    ON paxeer_stream_settlements (stream_id, block_number DESC);
CREATE INDEX paxeer_settlements_recipient_idx ON paxeer_stream_settlements (recipient, block_number DESC);  -- "settlements paid to me"

-- ── SCHEDULER JOBS (0x…0905) ────────────────────────────────────────────────
CREATE TABLE paxeer_scheduler_jobs (
    job_id           NUMERIC(78,0) PRIMARY KEY,
    owner            BYTEA NOT NULL,
    target           BYTEA,
    call_data        BYTEA,
    interval_seconds BIGINT,
    next_run         TIMESTAMPTZ,
    last_run         TIMESTAMPTZ,
    run_count        BIGINT NOT NULL DEFAULT 0,
    status           TEXT,                            -- active | paused | cancelled
    created_block    BIGINT,
    created_tx       BYTEA
);
CREATE INDEX paxeer_jobs_owner_idx ON paxeer_scheduler_jobs (owner);
CREATE INDEX paxeer_jobs_next_idx  ON paxeer_scheduler_jobs (next_run) WHERE status = 'active';

-- ── ORACLE SUBMISSIONS (0x…0903) ────────────────────────────────────────────
CREATE TABLE paxeer_oracle_submissions (
    id           BIGSERIAL PRIMARY KEY,
    feed_id      TEXT NOT NULL,                       -- feed key / pair
    reporter     BYTEA NOT NULL,
    value        NUMERIC(78,0) NOT NULL,
    decimals     SMALLINT,
    block_number BIGINT NOT NULL,
    tx_hash      BYTEA NOT NULL,
    submitted_at TIMESTAMPTZ
);
CREATE INDEX paxeer_oracle_feed_idx     ON paxeer_oracle_submissions (feed_id, block_number DESC);
CREATE INDEX paxeer_oracle_reporter_idx ON paxeer_oracle_submissions (reporter, block_number DESC);

-- ── TEE ATTESTATIONS (0x…0907, verifiable compute) ──────────────────────────
CREATE TABLE paxeer_tee_attestations (
    id           BIGSERIAL PRIMARY KEY,
    attestor     BYTEA NOT NULL,
    subject      BYTEA,                               -- attested address/contract/agent
    report_hash  BYTEA NOT NULL,
    quote        BYTEA,                               -- raw attestation quote
    verified     BOOLEAN NOT NULL DEFAULT FALSE,
    block_number BIGINT NOT NULL,
    tx_hash      BYTEA NOT NULL,
    attested_at  TIMESTAMPTZ
);
CREATE INDEX paxeer_tee_subject_idx  ON paxeer_tee_attestations (subject)  WHERE subject IS NOT NULL;
CREATE INDEX paxeer_tee_attestor_idx ON paxeer_tee_attestations (attestor);

-- ── ERC-4337 USER OPERATIONS ────────────────────────────────────────────────
CREATE TABLE user_operations (
    hash                     BYTEA PRIMARY KEY,        -- userOpHash
    sender                   BYTEA NOT NULL,
    nonce                    NUMERIC(78,0),
    entry_point              BYTEA NOT NULL,
    bundler                  BYTEA,
    bundle_tx_hash           BYTEA,                    -- the wrapping on-chain tx
    bundle_index             INT,                      -- position within the bundle
    paymaster                BYTEA,
    factory                  BYTEA,                    -- account-factory on first deploy
    call_data                BYTEA,
    call_gas_limit           NUMERIC(78,0),
    verification_gas_limit   NUMERIC(78,0),
    pre_verification_gas     NUMERIC(78,0),
    max_fee_per_gas          NUMERIC(78,0),
    max_priority_fee_per_gas NUMERIC(78,0),
    actual_gas_cost          NUMERIC(78,0),
    actual_gas_used          NUMERIC(78,0),
    status                   SMALLINT,                 -- 1 ok / 0 fail
    block_number             BIGINT
);
CREATE INDEX user_ops_sender_idx    ON user_operations (sender, block_number DESC);
CREATE INDEX user_ops_bundle_idx    ON user_operations (bundle_tx_hash);
CREATE INDEX user_ops_ep_idx        ON user_operations (entry_point);
CREATE INDEX user_ops_paymaster_idx ON user_operations (paymaster) WHERE paymaster IS NOT NULL;  -- userops sponsored by paymaster X

-- ── EIP-7702 SIGNED AUTHORIZATIONS (set-code delegations) ────────────────────
CREATE TABLE signed_authorizations (
    tx_hash           BYTEA NOT NULL,
    index             INT   NOT NULL,
    authority         BYTEA NOT NULL,                 -- EOA being delegated
    delegated_address BYTEA NOT NULL,                 -- code the EOA points to
    chain_id          BIGINT,
    nonce             BIGINT,
    block_number      BIGINT NOT NULL,
    PRIMARY KEY (tx_hash, index)
);
CREATE INDEX signed_auth_authority_idx ON signed_authorizations (authority);
CREATE INDEX signed_auth_delegate_idx  ON signed_authorizations (delegated_address);

COMMIT;
