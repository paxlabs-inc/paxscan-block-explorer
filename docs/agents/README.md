# Neo Agent Briefs

Each microservice is a **single, self-contained task for one Matrix Neo
build-agent**. The **authoritative, frozen** assignment — service roles, exclusive
table-WRITE ownership, node-safety rules, and the NOTIFY/API/realtime/partition
contracts — lives in the single source of truth:

> **`docs/contracts/explorer.frozen.kvx`** — sections `[services.*]`,
> `[ownership]`, `[contracts.*]`, `[node_safety]`, `[invariants]`.

This file is only a human index. Do **not** duplicate scopes here — read the `.kvx`.

## Agent → service index

| Agent | Service | One-line role |
|---|---|---|
| **A1** | `ingestor` | Tip-follow firehose: blocks/txs/logs/coin-balances + NOTIFY + partition maintenance |
| **A2** | `backfiller` | Historical Paxscan ETL + `internal_transactions` |
| **A3** | `token-indexer` | Token catalog + transfers + token balances |
| **A4** | `paxeer-indexer` | Paxeer precompile economy + ERC-4337 + EIP-7702 |
| **A5** | `verifier` | Contract verification + proxy resolution |
| **A6** | `stats` | Market/chain stats, daily rollups, validators, labels, constants |
| **A7** | `api` | Read-only Etherscan-compatible REST |
| **A8** | `realtime` | WS/SSE fanout (LISTEN) |
| **A9** | `search` | Trigram search over tokens/contracts/labels/addresses |
| **A10** | `frontend` | SolidJS explorer UI |

## Rules for every agent (full text in the `.kvx`)

- **Node-safety:** never call `eth_*` JSON-RPC; use `pkg/chain` (Tendermint RPC + Cosmos/evm gRPC). No reorgs.
- **Stay in your dir:** work only inside `services/<name>/`. Never edit other services, `pkg/`, or `schema/` (both frozen).
- **Write only your tables:** every table has exactly one writer service; everything else is read-only.
- Import `pkg/` for chain access, models, decode, config, NOTIFY payloads, logging.

Each `services/<name>/README.md` is that agent's working brief and points back to
its `[services.<name>]` section in the frozen `.kvx`.
