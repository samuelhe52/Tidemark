# Tidemark web dashboard

Use one Mac per server. The Mac uploads every five minutes while Tidemark runs and the screen is unlocked. An open page updates on each upload. The server needs Node.js 22 or later, a writable private directory and a dedicated HTTPS origin. It needs no provider credentials, database server or npm packages.

## Run the server

Create two different random secrets. Keep them outside the checkout and the web root. The upload key must contain only printable ASCII without spaces. Use a single line for each file. For a new installation:

```sh
umask 077
mkdir "$HOME/.tidemark-dashboard" && cd "$HOME/.tidemark-dashboard" || exit 1
openssl rand -hex 32 > upload.key
openssl rand -hex 24 > view.key
export TIDEMARK_UPLOAD_KEY_FILE="$PWD/upload.key"
export TIDEMARK_VIEW_PASSWORD_FILE="$PWD/view.key"
export TIDEMARK_DATA_DIR="$PWD/data"
cd -
make serve-dashboard
```

`TIDEMARK_BIND` and `TIDEMARK_PORT` default to `127.0.0.1` and `8787`. Keep the HTTP listener on a private interface. Outside the checkout, copy `tidemark.mjs`, `snapshot.mjs` and `public/` together and run `node tidemark.mjs`. Run only one process per data directory. `make test-dashboard` uses temporary files and a loopback listener, not the configured server.

For systemd, [tidemark-dashboard.service](tidemark-dashboard.service) runs `/usr/bin/node` with the files in `/opt/tidemark-dashboard`. Install the two secrets as `/etc/tidemark/upload.key` and `/etc/tidemark/view.key`, readable only by root. The unit creates `/var/lib/tidemark` and uses systemd credentials. To change the port, put `TIDEMARK_PORT=8788` in `/etc/tidemark/dashboard.env` and change the proxy port to match. Install the unit in `/etc/systemd/system`, run `systemctl daemon-reload`, then `systemctl enable --now tidemark-dashboard`. Restart the service after replacing code or keys.

## Serve at the root of an HTTPS site

Point a hostname at the server. Use a valid TLS certificate. Forward the `Authorization` header, disable caching, and pass server-sent events through without buffering or compression. For example, inside an nginx HTTPS `server` block:

```nginx
access_log off;
client_max_body_size 1m;
location / {
    proxy_pass http://127.0.0.1:8787;
    proxy_http_version 1.1;
    proxy_set_header Connection "";
    proxy_buffering off;
    proxy_cache off;
    gzip off;
    proxy_read_timeout 75s;
}
```

Do not add a second Basic Auth challenge in front of uploads. Do not log authorization headers or request bodies. If a CDN terminates TLS, it can read credentials and usage; use only a proxy you trust.

## Connect

1. Open the HTTPS site. Enter username `viewer` and the password from `view.key`. The server requires this password for all reads, including `GET /v1/events`.
2. On the Mac, open **Tidemark → Settings → Web**. Enter the HTTPS origin without a path, for example `https://usage.example.com`. Paste the contents of `upload.key`, not the site password. Turn on **Upload usage**. Tidemark saves the key in Keychain for this origin and refuses redirects.
3. The page shows the latest snapshot and marks it late after 15 minutes. Quota freshness uses the time of the original reading, not the upload. Usage history needs CC Switch. A missing history is different from zero usage. Hours and dates are the Mac's, wherever you open the page.

The Mac starts with a full `PUT /v1/snapshot` after each launch. Subsequent `PATCH` uploads send current plans and only the changes to history. Both use gzip and require the separate bearer key. If the server loses its copy or the versions disagree, the Mac resends the full snapshot automatically. The server limits the request, decompressed data and reconstructed snapshot to 1 MB each.

The server keeps one `snapshot.json` (mode `0600`). A snapshot includes plan usage for all visible accounts, numbered per provider, and the usage history of **all** accounts: token, cost and request totals by app and by model for today, the last 24 hours, 7, 14 and 30 days, and all time. App and model names are sent as CC Switch records them. It excludes account identifiers, email addresses, provider credentials and individual requests. See [the data contract](../docs-ai/014-web-dashboard/002-full-history.md).

**Upgrade the server first.** Replace `tidemark.mjs`, `snapshot.mjs` and `public/` together, restart the service, then update the Mac app. Existing version 2 snapshots and uncompressed uploads still work. Allow `PUT` and `PATCH` through the proxy, pass `Content-Encoding`, `If-Match` and the response `ETag` unchanged, and allow 1 MB request bodies.

Turn off uploads to change the server or key. A refused key stops uploads; a network failure waits for the next interval. Turning uploads off does not remove the last snapshot. To erase it, stop uploads, stop the server, remove `snapshot.json` from the private data directory, then start the server again.
