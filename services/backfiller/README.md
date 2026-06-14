# backfiller — Neo agent A2

Historical backfill from the Paxscan ETL source, descending from the live tip, plus
call-trace ingestion. Safe to run concurrently with the ingestor because there are
no reorgs and its write scope is disjoint.

- **Authoritative scope:** see `[services.backfiller]` in `docs/contracts/explorer.frozen.kvx`.
- **Writes:** `internal_transactions`, historical `blocks/transactions/logs` (ranges
  below the live tip), `indexer_state.backfill_cursor`, `indexer_state.backfill_done`.
- **Partition contract:** call `ensure_block_partitions` before writing into any
  historical range not yet provisioned (so nothing lands in DEFAULT).

## Node-safety
Never `eth_*` JSON-RPC. Tendermint RPC / Cosmos gRPC only.

## Layout
`cmd/backfiller/` entrypoint · `internal/` implementation · import `pkg/` only.
