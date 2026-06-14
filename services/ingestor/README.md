# ingestor — Neo agent A1

Tip-follow firehose. Decodes each new block from **Tendermint RPC** (`/block` +
`/block_results`) and persists it, refreshes coin balances for touched addresses
via **evm-module gRPC** (`Query/Balance`, denom `ahpx`), and emits `NOTIFY` on
commit. Also owns periodic partition maintenance.

- **Authoritative scope (writes / reads / contracts):** see `[services.ingestor]`,
  `[contracts.notify]`, `[contracts.partition]` in `docs/contracts/explorer.frozen.kvx`.
- **Writes:** `blocks`, `transactions`, `transaction_lookups`, `logs`, `addresses`,
  `address_coin_balances`, `indexer_state.last_block`.
- **Produces:** `NOTIFY new_block / new_tx / new_log`.
- **Partition contract:** call `SELECT ensure_block_partitions(<tip>)` periodically
  (~every 10k blocks or once a minute) so partitions stay ahead of the tip.

## Node-safety
Never `eth_*` JSON-RPC. Tendermint RPC for ingest, evm/Cosmos gRPC for balances.
No reorgs — single-pass, no rollback logic.

## Layout
`cmd/ingestor/` entrypoint · `internal/` implementation · import `pkg/` only.
