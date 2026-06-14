# Paxscan Block Explorer

Greenfield block explorer for the **Paxeer** network (EVM chain `125` / Cosmos
`hyperpax_125-1`, Evmos v18 fork on CometBFT). Replaces Blockscout/Paxscan and is
the **authoritative source of truth** for coin + token balances consumed by the
Paxport Wallet app and the Matrix agents.

## Core principle

> The node is a **write-once, tip-following firehose — never a query backend.**

All user queries hit Postgres. Balances are computed in-DB from logs +
node-safe gRPC. **`eth_*` JSON-RPC is forbidden everywhere** (concurrent
EVM-level archive queries are the sole cause of the Paxeer node heap-OOM +
AppHash crashes). Ingest uses Tendermint RPC; state/balances/code use
Cosmos + evm-module gRPC.

## Architecture

Microservices, **one service per build-agent, truly conflict-free**. Each service
owns its own `services/<name>/` tree and a strict, non-overlapping set of tables
it is allowed to write. The only shared coupling points are:

1. **`schema/`** — the canonical Postgres schema (the integration contract).
2. **`pkg/`** — the frozen shared contract layer (chain clients, models, decode,
   NOTIFY payloads, config). Services *import* it; they do not modify it.

```
schema/            canonical SQL migrations (source of truth) — APPLIED & VALIDATED on PG18
pkg/               frozen shared contract layer (imported by every service)
  chain/           node-safe clients: tendermint/ (RPC), cosmos/ (gRPC), evm/ (evm-module gRPC)
  models/          Go structs mirroring the schema (the data contract)
  decode/          EVM tx/log/event ABI decoding
  notify/          LISTEN/NOTIFY channel payload types (new_block/new_tx/new_log)
  db/              pgx pool + query helpers       migrate/ migration runner
  config/          env config loader              logging/ structured logging
  types/           shared primitives (Address, Hash, Uint256)
services/          one independent service per Neo build-agent (see docs/agents)
  ingestor/        tip-follow firehose: blocks/txs/logs/coin-balances + NOTIFY
  backfiller/      historical Paxscan ETL + internal_transactions
  token-indexer/   token catalog + transfers + token balances
  paxeer-indexer/  Paxeer precompile economy + ERC-4337 + EIP-7702
  verifier/        contract source verification + proxy resolution
  stats/           market/chain stats, daily rollups, validator set, constants
  api/             read-only REST (Etherscan-compatible) query API
  realtime/        WS/SSE fanout (LISTEN; no node polling)
  search/          trigram search over tokens/contracts/labels/addresses
frontend/          SolidJS app (fine-grained reactive realtime UI)
deploy/            per-service deploy configs (one dir per service)
docs/
  contracts/       FROZEN specs (.kvx) — explorer.frozen.kvx is the source of truth
  agents/          per-agent task briefs (human index over the frozen .kvx)
```

**Frozen specs are written in `.kvx`** (sectioned KV, the Matrix convention). The
authoritative architecture + microservice split + table-write-ownership matrix +
inter-service contracts live in `docs/contracts/explorer.frozen.kvx`. The
`schema/` and `pkg/` layers are frozen alongside it; service agents import them
and never modify them.

## Layout convention (per Go service)

```
services/<name>/
  cmd/<name>/      main entrypoint
  internal/        private implementation (not importable by other services)
  README.md        the Neo agent brief: responsibility + WRITE scope + contracts
```

## Build model

Go workspace monorepo (`go.work`): `pkg/` is one module; each `services/<name>/`
is its own module so agents build/test in isolation without touching a shared
`go.mod`. See `docs/agents/README.md` for the agent assignment + write-ownership
matrix.

## Chain parameters

| | |
|---|---|
| Native coin | PAX, 18 decimals |
| Base denom | `ahpx` (1 PAX = 1e18 ahpx), display `hpx` |
| EVM chain id | `125` (Cosmos `hyperpax_125-1`) |
| Bech32 prefix | `pax` (`pax1…`) |
| Finality | instant deterministic CometBFT — **no reorgs** |
