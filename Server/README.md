# Ritmo Server

Ritmo polls locally installed provider clients, stores weekly quota readings in SQLite and exposes a private dashboard and a JSON API. Only the configured Tailscale owner can adjust display weights. It runs independently of the Mac. The dashboard labels are in Spanish. The only required network clients are the provider tools and Tailscale.

## Deploy on a trusted Linux Docker host

Use a machine on which you trust the host administrators. The data volume contains authenticated CLI profiles. The Docker host must have Tailscale connected, HTTPS enabled in the tailnet, and access to the providers. Do not use Funnel, publish the container to a LAN, or put a reverse proxy that blindly forwards identity headers in front of it.

From the Server directory, create a private directory on persistent local storage. The default data directory is `./data`. To place it elsewhere, define `RITMO_DATA_DIR` in a private Compose environment file and adapt the paths below.

```sh
umask 077
mkdir -p data/home data/profiles/{claude-1,codex-1,gemini}
cp -n config.example.json data/config.json
docker compose build
```

Set `tailscaleUser` to your own Tailscale login name in the private configuration. Use a short display alias for each account and a distinct profile directory and permanent ID. Remove unused accounts. Do not put an email address, key, provider ID or token in the public alias. Add another account by repeating the entry with its own ID, alias and profile. Never recycle an account ID, since it is also the history key.

The image runs as UID 1000 and GID 1000. Change ownership of **only the new private data directory** if your Docker host needs it. Make sure the files cannot be read by other users.

```sh
sudo chown -R 1000:1000 data
docker compose config -q
```

## Sign in with the provider clients

Run only the commands for the configured profiles. Each provider handles sign-in. Use only your own accounts and check the applicable provider terms. Keep codes, redirect URLs and the entire data directory private.

```sh
docker compose run --rm -e CLAUDE_CONFIG_DIR=/data/profiles/claude-1 ritmo claude auth login --claudeai
docker compose run --rm -e CODEX_HOME=/data/profiles/codex-1 ritmo codex login --device-auth
docker compose run --rm -e HOME=/data/profiles/gemini ritmo agy login --no-browser
```

The Codex device flow requires support from the account. For browser-based login, follow the official Codex instructions for forwarding the callback on a remote host. Do not expose a callback listener on a public interface.

Claude uses the experimental usage method of the Claude Agent SDK. It starts a control session without submitting a prompt, running hooks or scanning transcripts. Unsupported responses and missing limits do not count as zero usage. Codex uses the local app-server over stdio. Antigravity reads the Gemini weekly bucket through `agy usage --json`.

## Start and verify

```sh
docker compose up -d
curl --fail http://127.0.0.1:18437/healthz
tailscale serve --bg --https=8446 http://127.0.0.1:18437
tailscale serve status
```

Choose an unused HTTPS port. Open the private HTTPS address shown by Tailscale on a device with the configured identity. The port on the Docker host must stay bound to loopback. [Tailscale Serve](https://tailscale.com/docs/features/tailscale-serve) adds the authenticated login header and removes client-supplied identity headers. Never attach an untrusted container to the Compose network. Direct access to the Docker host or its private container network is a trusted boundary.

The dashboard reads the cached snapshot every minute. The refresh button rereads this snapshot. Only the server timer contacts providers. Polling is sequential and defaults to every five minutes. Changes to the configuration file require a service restart. Dashboard weight edits take effect immediately. Additions do not require a change to the client.

| GET route | Result |
| --- | --- |
| `/` | Live dashboard |
| `/healthz` | Liveness only, without account data. Check account status separately. |
| `/v1/quotas` | Aliases, detected plans, effective weights, status, last good timestamps and independent quota windows |
| `/v1/history?account=codex-1&days=7` | Successful samples for a configured account, up to 90 days |

Each window includes the percentage used and remaining, duration in minutes and the provider reset time if known. A failed poll retains the last valid sample as stale. An expired window is hidden until its replacement arrives. Forecasts use a linear estimate after 12 hours of the current cycle and stop when readings are stale.

## Plans and account weights

Open **Ajustar pesos** in the dashboard. Use 1 for a reference account and 2 for an account with twice the weekly capacity. Enter a weight for each account in the group and select **Guardar pesos**. Clear an input and save to restore its default. Edits persist in SQLite by account ID, including across plan changes. The Mac app and widgets pick them up on the next refresh.

Ritmo reads the plan from Claude’s `subscription_type` and Codex’s `rateLimits.planType` on successful quota polls. Claude can report Max without identifying the variant. The current Antigravity CLI has no structured plan field. Unknown plans still support manual weights. Ritmo does not infer a weekly limit from subscription prices or reset credits.

The available percentage and ideal marker use the same relative weights within each group. Claude and Fable are computed separately using the account’s weight. If any account lacks a weight, both calculations use equal weights for the whole group. If a reading is stale or missing, the current mean remains unavailable.

You can optionally add a `weight` number to an account in the private configuration or set `planWeights` at the top level. The following ratios are illustrative. Use values appropriate for your own subscriptions.

```json
{
  "planWeights": {
    "codex": { "plus": 1, "pro": 3 },
    "claude": { "pro": 1, "max": 4 }
  }
}
```

Priority runs from dashboard override to account setting to detected plan default. Use the provider codes in [plans.js](plans.js), including `prolite` and `promax` for Codex. All weights must be numbers from 0.001 through 1,000,000. Existing configurations need no changes.

The only write route, `PUT /v1/weights`, accepts an array such as `[{"id":"codex-1","weight":1.5},{"id":"codex-2","weight":null}]` for configured accounts. It requires the authenticated owner, JSON and the `X-Ritmo-Action: weights` header. Keep the dashboard and API on the same origin and do not enable CORS. All changes are validated before saving together. The response is a fresh v1 snapshot. The optional account fields are `plan` (display name), `weight`, `weightSource` (`manual`, `config` or `plan`) and `defaultWeight` (effective weight after clearing an override).

## Maintenance

Keep the data directory out of version control. Use a consistent SQLite backup or stop the service before copying it. Treat backups as sensitive. Removing a container doesn't revoke its provider logins.

```sh
tailscale serve --https=8446 off
docker compose down
```

To run the tests locally, use Node 22.16 or later with `npm ci --ignore-scripts --omit=optional` and `npm test`. The tests use fictional quota data.
