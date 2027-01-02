# 014.003 — Incremental uploads

The [full history](002-full-history.md) grows over time, but most of it does not change between five-minute uploads. The Mac still supplies every range so that rollups, deduplication and corrections to old rows reach the site. Only the upload is incremental. [004.004](../004-usage-history/004-shared-history-cache.md) supersedes recomputing every range on every upload. The stored version 2 snapshot and browser event format stay unchanged.

## One acknowledged base

`WebPublisher` keeps the last acknowledged snapshot and its server-issued `ETag` in memory per HTTPS origin. It sends gzip JSON to `/v1/snapshot`: a full `PUT` without a base, otherwise `PATCH` with `If-Match`. On `204` the server returns a quoted SHA-256 digest of the full snapshot JSON, excluding `receivedAt`. The server can derive it from the one private file after restart. The Mac need not reproduce Node's JSON serialization.

A missing or mismatched base returns `412` and the Mac sends the same capture once as a full `PUT`. This also repairs a lost acknowledgement. A stale or conflicting capture still returns `409`; neither path bypasses the timestamp check. A successful upload without a response tag leaves no base for the next upload.

## History changes

Plans and metadata always replace the old values. Omitted `history` clears it after a failed read. The next good read sends all six ranges. Within `history.ranges` an omitted range or series stays unchanged. A changed series lists its new rows in order: a seven-field literal or `[start, count]` copying consecutive rows from the old series at a zero-based index. Skipped rows disappear; `[]` clears a group. Positions distinguish repeated daylight-saving hours and identical model display names.

The server rejects overlapping or out-of-bounds copies, applies the full allowlist before committing, and bounds compressed, decompressed and reconstructed data separately. Comparing the tag, applying the patch and replacing the file must remain one synchronous operation.

[Upgrade the server first](../../Server/README.md#connect). Older servers cannot decode gzip uploads. The new server also accepts uncompressed version 2 snapshots.
