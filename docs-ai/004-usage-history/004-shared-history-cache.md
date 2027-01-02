# 004.004 — Share unchanged history between refreshes

[Web uploads](../014-web-dashboard/003-incremental-uploads.md) made repeated reads expensive: preparing a full upload took 391 ms in Release on the maintainer's Mac, of which 390 ms went to the six history reads. Sending a delta saved less than 1 ms of preparation. This supersedes the [original decision](000-plan.md#alternatives--decisions) to query on every refresh. History still lives only in memory.

`UsageHistoryReader` owns one read-only connection and at most one result per range. Both dashboards use the same actor. Compare [`PRAGMA data_version`](https://sqlite.org/pragma.html#pragma_data_version) only on that connection. A commit to any table invalidates every range. This accepts extra reads after unrelated writes rather than missing corrections, deletions, model renames or rollups that leave the newest request timestamp unchanged. The version check and the requested ranges share one short read transaction; leaving the transaction open between refreshes would retain an old snapshot and interfere with WAL checkpoints.

A changed device or inode means a new database, not a new version of the same connection. A missing database or failed read discards the session. The companion can still show the last good result with an issue; the publisher omits history rather than uploading stale or partial figures.

Time can change the answer without a commit. Check the calendar, local day, range start (including the rolling hour), clock reversal and the 23:59 rollup rule. Do not reuse a reading with future-dated detail rows. Otherwise only the interval end advances. Quotas, forecast times, upload cadence and acknowledged server snapshots remain independent of this cache.
