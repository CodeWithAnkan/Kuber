<div align="center">

<img src="assets/kuber-wordmark.png" alt="Kuber" width="520">

### Your money. Your device. Your control.

A local-first personal finance companion for Android.<br>
Scan invoices, manage bills, plan budgets and understand your spending — without a cloud ledger.

[![Release](https://img.shields.io/github/v/release/CodeWithAnkan/Kuber?style=flat-square&color=BAA77E)](https://github.com/CodeWithAnkan/Kuber/releases/latest)
![Android](https://img.shields.io/badge/Android-ARM64-3DDC84?style=flat-square&logo=android&logoColor=white)
![Flutter](https://img.shields.io/badge/Flutter-02569B?style=flat-square&logo=flutter&logoColor=white)
![Offline first](https://img.shields.io/badge/Architecture-Offline%20first-252525?style=flat-square)

[**Download Kuber**](https://github.com/CodeWithAnkan/Kuber/releases/latest) · [Features](#features) · [Architecture](#architecture) · [Build from source](#build-from-source)

</div>

---

## About Kuber

Kuber brings everyday financial management into one thoughtfully designed space. Rather than requiring a remote database to manage personal transactions, it keeps the financial ledger on the device and uses on-device text recognition to make recording bills less tedious.

Built with Flutter, Kuber combines a dark **Carbon & Ice** liquid-glass interface with an offline SQLite ledger, editable invoice extraction and a dependable bill-payment workflow. It is designed around Indian rupees (INR).

## Features

| | Feature | Description |
| :-- | :-- | :-- |
| 🏠 | **Home** | See outstanding bills, actual monthly spending and payment status at a glance. |
| 📷 | **Invoice scanner** | Import camera photos, gallery images and PDFs. Extract vendor, amount and date suggestions locally. |
| 🧾 | **Bill management** | Create, edit, delete and mark bills as paid, with confirmation and preserved payment history. |
| 🔁 | **Recurring bills** | Set monthly or yearly schedules, edit individual or future bills, and stop future generation without deleting past payments. |
| 📅 | **Calendar** | Explore recorded transactions by date and navigate across months. |
| 💳 | **Spending** | Record manual expenses, categorize transactions using tags and review payment history. |
| 🎯 | **Budgets & limits** | Set monthly budgets and category-level limits, and monitor spending against them. |
| 📊 | **Analytics** | Explore category-wise spending through animated visualizations. |
| 💾 | **Backup & restore** | Manage local data backups from Settings. |
| 🔄 | **In-app updates** | Discover and download official APK updates without manually revisiting the repository. |

### Designed to feel effortless

Five main destinations — **Home, Calendar, Scan, Budgets and Analytics** — are connected by a floating navigation bar. Dark glass surfaces, restrained typography, animated totals and payment confirmations provide a consistent experience. Reduced-motion preferences are respected by supported animations.

<!-- Add actual application screenshots here when available. Use relative paths to committed image files. -->

## Intelligent invoice capture

```mermaid
flowchart LR
    A[Camera / Gallery / PDF] --> B{Input type}
    B -->|Image or scanned page| C[On-device ML Kit OCR]
    B -->|Text PDF| D[Embedded text extraction]
    C --> E[Invoice field extraction]
    D --> E
    E --> F[Review and correct]
    F --> G[(Local ledger)]
```

Kuber combines OCR with invoice-specific keyword and layout heuristics. It recognizes common vendor and total labels, considers text positions, and avoids treating identifiers, taxes or subtotals as payable amounts. Uncertain fields can be left blank rather than inventing a value.

The review step remains essential: users can correct suggested values before saving. Duplicate receipt warnings and private attachment handling help make imports more dependable. OCR is not a guarantee of perfect invoice interpretation.

## Architecture

```mermaid
flowchart TD
    UI[Flutter UI] --> State[Riverpod state management]
    State --> Ledger[Ledger and planning logic]
    State --> Capture[Receipt capture and review]
    Capture --> Native[ML Kit / Android PDF processing]
    Capture --> Ledger
    Ledger --> DB[(Drift / SQLite)]
    Capture --> Files[Private local attachments]
    UI --> Update[App update checker]
    Update --> Releases[GitHub Releases over HTTPS]
```

### Engineering principles

- **Local-first persistence:** the mobile ledger uses SQLite rather than a hosted database; core financial workflows operate locally.
- **Exact monetary representation:** amounts are stored as integer paise to avoid floating-point rounding errors.
- **Retry safety:** replayed submissions and recurring bill generation are protected against duplicate records.
- **Transactional consistency:** payment recording is designed to create one expense per bill; deleting a paid bill preserves its recorded expense.
- **Concurrency and migration safety:** database tests cover competing writes, stale budget edits, rollback and schema upgrades.
- **Human-reviewed extraction:** OCR suggestions are editable before entering the ledger.

### Technology stack

| Layer | Technology |
| :-- | :-- |
| Mobile application | Flutter / Dart |
| State management | Riverpod |
| Local persistence | Drift / SQLite |
| Text recognition | Google ML Kit |
| PDF processing | Android PDF processing / PDFBox |
| Native integration | Kotlin / Flutter platform channels |
| Interface | Flutter animations and liquid-glass styling |
| Android release | Gradle, R8, signed ARM64 APKs |
| Distribution | GitHub Releases |

## Privacy and release security

Kuber's financial ledger and receipt processing are designed to stay on the device. Internet connectivity is used for update discovery and APK downloads; it is not required for the core offline ledger and verified offline OCR workflows.

Official APKs are digitally signed using an **RSA-2048 signing key**. The updater retrieves release metadata over HTTPS and checks the downloaded APK against its published **SHA-256 checksum** before invoking Android's installer. Android verifies the signing identity when replacing an existing installation.

These measures protect the update workflow; they do not constitute an independent security certification or a claim that all local data is encrypted at rest.

## Download & installation

1. Visit the [latest GitHub release](https://github.com/CodeWithAnkan/Kuber/releases/latest).
2. Download the `kuber-arm64-*.apk` release asset to a compatible ARM64 Android device.
3. Open the APK and, if prompted, allow installation from the selected source.
4. Launch Kuber and start recording bills or expenses.

Existing users can check for updates in **Settings → App updates**. Kuber also checks for updates on launch when configured. Back up important data before updating, and install only official release assets.

## Build from source

### Prerequisites

- Flutter SDK (development baseline: 3.50.3)
- Dart SDK supplied with Flutter
- Android SDK and a compatible Android build environment
- Android device or emulator

```bash
git clone https://github.com/CodeWithAnkan/Kuber.git
cd Kuber/mobile
flutter pub get
flutter analyze
flutter test
flutter run
```

### Release builds

Configure your own Android release signing credentials locally before building. Never commit keystores, passwords or `key.properties`.

```bash
flutter build apk --release --split-per-abi --target-platform android-arm64 --dart-define=UPDATE_CHECK_URL=https://github.com/CodeWithAnkan/Kuber/releases/latest/download/latest.json
```

The ARM64 output is normally located at `mobile/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` (relative to the repository root).

For independent forks, use your own update endpoint and signing identity. A build signed with a different key cannot ordinarily replace an official Kuber installation.

### Testing and reliability

The project includes automated tests for ledger behavior, database migrations, duplicate prevention, invoice extraction, recurring bills, UI workflows and update handling. Run `flutter test` before shipping changes, and verify native OCR on a physical device using a signed release build — debug success alone is not sufficient.

## Latest release · v0.2.2

- Fixed release-mode OCR failures affecting camera, gallery and scanned PDF imports.
- Preserved ML Kit and required Google Play services classes through R8 keep rules.
- Resolved minor white flashes during UI transitions.
- Verified offline OCR, existing bill preservation and the update workflow on a physical Android device.

See the [release history](https://github.com/CodeWithAnkan/Kuber/releases) for APKs and subsequent changes.

## Feedback

Found a bug or have an idea? Open an [issue](https://github.com/CodeWithAnkan/Kuber/issues) with your app version, Android version and reproduction steps. Please redact financial information, receipt contents and other personal data from screenshots and logs.

---

<div align="center">

**K U B E R**<br>
Built by [Ankan Chatterjee](https://github.com/CodeWithAnkan)

*Personal finance should remain personal.*

</div>
