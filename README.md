![Ritmo. Your weekly AI limits at a glance.](Docs/ritmo.svg)

Ritmo is an early-stage, open-source project for checking weekly AI subscription limits from the Mac menu bar, the macOS desktop and the iPhone Home Screen.

**Available today** — an interactive [design prototype](Docs/demo.html) with fictional accounts and a Swift package that calculates pace and forecasts. Native apps, widgets and the live server connector are still in development.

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

Each subscription has its own reset time. An average across accounts is a display convenience, not a shared pool of credits. A 50% average can hide an exhausted account.

## Planned architecture

A self-hosted service will discover accounts through CLIProxyAPI and read provider-reported limits. Mac and iPhone will receive the same read-only snapshot with opaque account IDs, aliases, remaining fractions, window durations, reset times and sample timestamps. New accounts should appear without a client update. The service must keep management credentials and provider tokens off the clients.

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
