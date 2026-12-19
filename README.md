![Ritmo. Your weekly AI limits at a glance.](Docs/ritmo.svg)

Ritmo is an early-stage, open-source project for checking weekly AI subscription limits from the Mac menu bar, the macOS desktop and the iPhone Home Screen.

**Available today** — a self-hosted [Ritmo Server](Server/README.md) with a private dashboard, an offline [design prototype](Docs/demo.html) with fictional accounts and a [local Mac beta](Docs/macos-build-install.md) for macOS 14 or later. The Mac app includes a menu bar panel and three desktop widget sizes. A signed build with an authorized App Group is required to verify sharing with the widgets. Public distribution and the iPhone app are still pending.

## Try it locally

Clone the project and open the demo on a Mac. The demo works offline, uses Spanish labels and never asks for credentials.

```sh
git clone https://github.com/Gelurban/ritmo-ai.git
cd ritmo-ai
open Docs/demo.html
```

Select a view, then choose a bar to see how the estimate works. The color shows the share of the allowance left. The white mark shows how much of the current window remains. When the color ends before the mark, you are consuming the allowance faster than an even pace.

## What Ritmo tracks

| Subscription | Weekly limits |
| --- | --- |
| Claude | Overall and Fable, independently when available |
| Codex | Overall for each account |
| Antigravity | Gemini models only |

Each subscription has its own reset time. An average across accounts is a display convenience, not a shared pool of credits. A 50% average can hide an exhausted account. Ritmo detects supported Claude and Codex plans. Use [Ajustar pesos](Server/README.md#plans-and-account-weights) on the dashboard to weight both the remaining quota and the ideal marker by each account’s capacity.

## Self-hosting

[Ritmo Server](Server/README.md) uses the local Claude Code, Codex and Antigravity clients. It stores account quotas in SQLite, exposes them to the configured Tailscale identity and keeps CLI profiles on the server. You can add profiles in the private configuration. The dashboard uses the same server on every device.

Use supported provider sign-in methods and check your plan terms. The repository contains no sign-in credentials, authentication files or live account data.

## Development

Run the tests with Swift 6 or later.

```sh
swift test
```

[QuotaCore](Sources/QuotaCore/Quota.swift) uses a five-percentage-point tolerance for pace. Its linear forecast waits for 12 hours of history by default. It withholds predictions when a sample is stale or a reset is unknown or has passed. A forecast assumes the current cycle's average spending rate continues.

Issues and contributions are welcome. Use fictional data in examples and screenshots. Never include a sign-in URL, bearer token, email address or raw provider response in a bug report.

## License

[MIT](LICENSE)
