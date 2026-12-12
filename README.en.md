# CC Ledger

**A local-first, zero-backend personal ledger for Android. Your data never leaves your phone — backups go straight to your own WebDAV (tested with Nutstore / Jianguoyun).**

[![CI](https://img.shields.io/github/actions/workflow/status/FC2866/cc-ledger/ci.yml?branch=main&label=CI)](https://github.com/FC2866/cc-ledger/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Flutter](https://img.shields.io/badge/Flutter-3.50-02569B?logo=flutter)](https://flutter.dev)
[![Release](https://img.shields.io/github/v/release/FC2866/cc-ledger?label=release&color=success)](../../releases)

| Home | Add | Analytics |
|---|---|---|
| ![Home](docs/screenshots/home.png) | ![Add](docs/screenshots/add-transaction.png) | ![Analytics](docs/screenshots/analytics.png) |

More screenshots: [docs/screenshots/](docs/screenshots/README.md).

---

## Why another ledger

The one thing a ledger app must get right is letting you enter your real spending without hesitation.
Most apps put your data on their servers, or bury it behind accounts, paywalls and ads. This one goes the
other way: **no amount is ever a floating point number, no balance update happens outside a transaction,
and no backup is ever uploaded in plaintext.** You can keep the phone in airplane mode for a year and it
still works completely.

## What it does

| Capability | In one line |
|---|---|
| Multiple accounts | WeChat / Alipay / bank / cash out of the box; kind-aware (savings, credit card, e-wallet, investment) with available credit |
| Three kinds of entry | Expense, income, transfer (two accounts, atomic), with project and tag attribution |
| Budget | Monthly total plus per-category caps, one full-width progress bar with three health tiers |
| Project board | Track a side hustle: cumulative income / expense / net, three break-even flavours |
| Recurring bills | Weekly / monthly on a fixed day, post it or generate a draft to confirm later |
| Templates | Save frequent entries, load and tweak |
| Filtering and batch | Time / type / category / account / project / amount range / keyword; batch re-assign or delete with atomic reversal |
| Custom keypad | Built-in arithmetic (`1200/3+58` evaluates inline), no system keyboard |
| Reconciliation | Align book balance with reality; the delta becomes a `system_adjustment` entry |
| Review | Day / week / month / year scales, donut breakdown, four ranking dimensions, month-over-month, yearly recap |
| CSV import / export | Header-driven columns, amounts parsed to integer cents, bad rows reported separately, duplicate detection, snapshot before write |
| Snapshots | Automatic before risky operations, one-tap rollback |
| Operation log | One row per change, grouped by day, filterable; local only, **never in backups** |
| Encrypted DR | Export to WebDAV, silent background backup, restore onto a new device |
| Auto capture | Android accessibility service reads payment pages and offers a confirm card — WeChat / Alipay **payments** only |
| Voice input | Long-press, speak, text lands in the input field (never auto-sent) |
| Sample ledger | Load 33 demo entries over 3 months, one tap to remove |

Full detail and stack rationale: [docs/FEATURES.md](docs/FEATURES.md) (Chinese).

## Privacy and security

- **Zero backend.** No sign-up, no login, no telemetry, no third-party SDK. The only network call is the WebDAV endpoint you configure.
- **Integer money.** Every amount column is `INTEGER` cents in SQLite; the schema is asserted at open time — switching a column to `REAL` fails startup instead of silently drifting.
- **Encrypted backups.** `AES-256-CBC` + `PBKDF2-HMAC-SHA256` (210,000 iterations, parameters stored in the file header) + `HMAC-SHA256`, encrypt-then-MAC.
- **Backup passphrase separate from the WebDAV password.** Leaking the cloud credential loses sync access, not the plaintext.
- **Master key in Keystore / Keychain** via `flutter_secure_storage`, never in the database.
- **The operation log is excluded from backups** on purpose — it describes what happened on *this* device.

Details: [docs/DESIGN_NOTES.md](docs/DESIGN_NOTES.md) (Chinese).

## Tech stack

| Layer | Choice |
|---|---|
| UI | Flutter 3.50, Material 3, system-following dark mode |
| State | `flutter_riverpod` ^2.6.1 |
| Storage | `sqflite` ^2.4.1 (real SQLite in tests via `sqflite_common_ffi`) |
| Secrets | `flutter_secure_storage` ^11.2.0 |
| Crypto | `encrypt` + `pointycastle` + `crypto` |
| Sync | `webdav_client` ^1.2.2 |

## Quick start

Flutter 3.50.1 stable / Dart 3.14.0, Android SDK 21+. Behind the Great Firewall, set the mirrors first:

```bash
export PUB_HOSTED_URL=https://pub.flutter-io.cn
export FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn
```

```bash
flutter pub get
flutter run                      # device or emulator
flutter test                     # full suite
flutter analyze                  # must be 0 error 0 warning
```

Signed APK (the script finds the repo root itself; toolchain comes from `JAVA_HOME` / `ANDROID_HOME` /
`GRADLE_USER_HOME` / `FLUTTER_ROOT`):

```bash
bash tools/build_apk.sh            # bumps the build number, syncs five references, output in dist/
bash tools/build_apk.sh --split    # per-ABI packages
```

Screenshot gate (local only):

```bash
bash tools/shots.sh            # regenerate into artifacts/ui_shots/
bash tools/shots.sh --check    # compare only, non-zero exit on pixel diff
```

> **Screenshots are not in CI on purpose:** golden tests depend on host font rendering and device pixel
> ratio, so a Linux runner fails all of them. They are a local pre-commit check, not a pipeline gate.

## Project layout

```
lib/
├── app/         entry point, shell navigation, global providers, theme
├── core/        money, database + DDL, crypto, backup, CSV, WebDAV
├── features/    dashboard / transactions / projects / analytics / budget
│                logs / settings / auto_capture
└── shared/      reusable widgets and helpers
test/            pure functions / data / crypto+backup / network / state / UI / e2e / release integrity
tools/           packaging, screenshots, brand assets, PBKDF2 benchmark
```

## Known limits

- **Single device, single user.** No conflict resolution; the model is "one device, one dataset, overwritten by cloud restore".
- **WebDAV tested with Nutstore only.** The protocol is standard, but path conventions and overwrite policies differ per vendor.
- **iOS is untested on hardware.** The project and configuration are there; there is no macOS in the dev environment.
- **Auto capture needs the Android accessibility service**, which some OEM ROMs restrict.
- **No account system.** Uninstall without a backup and the data is gone.

## Contributing

Issues and PRs are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) first: the four local gates
(`dart format` / `flutter analyze` / `flutter test` / screenshot self-check), commit message format,
and the three PR questions. Security reports go through [SECURITY.md](SECURITY.md).

## Further reading

| Document | Content |
|---|---|
| [docs/README.md](docs/README.md) | Documentation index: maintained docs vs. historical process records |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Layers, dependency direction, data-flow sequence diagram, native-side duties |
| [docs/DESIGN.md](docs/DESIGN.md) | Data model table by table, core algorithms, backup container format |
| [docs/USER_GUIDE.md](docs/USER_GUIDE.md) | User manual (Chinese): install, daily use, auto capture, backups, FAQ |
| [CHANGELOG.md](CHANGELOG.md) | Version history |

Most docs are written in Chinese; issues and PRs in English are fine.

## License

[MIT](LICENSE) © 2026 FC2866
