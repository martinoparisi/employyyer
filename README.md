# employyyer

An iOS app for tracking work hours, absences, vacation/ROL balances, overtime bank, and expenses — built for **employees**, **freelancers**, or anyone juggling multiple jobs and clients.

Everything is stored locally on the device with **SwiftData** (no account required). An optional, zero-dependency Node.js backup server for self-hosted VPS backups is included, alongside JSON file backups (including automatic sync to an iCloud Drive folder).

> Note: the app UI and Siri shortcuts are currently localized in Italian.

## Features

### Time tracking (`Oggi` / Today)
- Start, pause, resume, and stop shifts with a live timer and haptic feedback.
- Long-press shortcuts on **Inizia** / **Fine** (*5, 15, 30 minutes ago*, *1 hour ago*, or *custom time*).
- **Reopen shift** action available for 10 minutes after stopping a shift by mistake.
- Daily and weekly summaries per active job, plus a list of recent shifts.

### Hours & absences calendar (`Ore` / Hours)
- Monthly grid showing worked hours, absence icons, and highlighted missing workdays.
- Quick fill for missing workdays by copying the last logged shift.
- Absence tracking for employees: **Vacation** (*Ferie*), **Time off / ROL** (*Permesso*), **Sick leave** (*Malattia*), **Overtime bank recovery** (*Recupero ore*), and **Other** (holidays, patron saint day, etc.).
- Copy an existing shift to another day (automatically shifting breaks) and confirmed swipe-to-delete.
- Automatic **Italian national holidays** (Easter Monday via the Gregorian algorithm, St. Francis Day starting from 2026) plus a configurable **patron saint day**.
- Contract history: changing contracted hours today does not rewrite past months.

### Expenses & receipts (`Spese` / Expenses)
- Categories: *Transport*, *Meals*, *Lodging*, *Material*, *Mileage* (`Km in auto`, with a configurable €/km rate stored on each entry), and *Other*.
- **On-device receipt scanning** using Vision (`it-IT`): automatically extracts total amount, date, merchant, and probable category.
- **To reimburse / reimbursed** tracking (individually or in bulk for the whole month) and expense duplication.
- Cross-month search by note, job, or category.

### Summaries & export (`Mese` / Month & `Anno` / Year)
- Monthly chart per job and yearly overview with totals, days worked, and daily averages.
- For **employees**: expected hours, overtime, and overtime bank (calculated up to yesterday so an in-progress day doesn't skew results), plus year-end vacation and ROL balances.
- For **freelancers**: hourly rate snapshotted per shift, billable totals, and monthly **Billed / Paid** toggles.
- Export for the full month or a single job/client:
  - **Plain text** summary ready to paste into a message.
  - **PDF (A4)** with shifts/absences table, expenses, and appended receipt photo pages.
  - **CSV** with `;` delimiter and UTF-8 BOM (optimized for Italian Excel).

### iOS integrations
- **Live Activity & Dynamic Island** with a live timer and *Pause / Resume / Stop* buttons.
- **Home & Lock Screen widgets** (`systemSmall`, `systemMedium`, `accessoryRectangular`, `accessoryInline`, `accessoryCircular`).
- **Control Widget** (`Timbra`) for Control Center, Lock Screen, or the Action Button.
- **Siri & Shortcuts**: start work, pause, resume, stop shift, and today's hours (also usable in automations).
- **Local notifications** with quick actions: missed clock-in reminder (skips holidays, absences, and already-logged days), long shift alert, long pause alert, and month-end summary reminder.
- **Face ID / passcode lock** (widgets and Live Activities remain visible).
- Supported deep links: `employyyer://oggi`, `employyyer://ore`, `employyyer://spese`, `employyyer://mese`.

## Install

Each [release](https://github.com/martinoparisi/employyyer/releases) ships an **unsigned** `.ipa` with server backup disabled. It has to be signed with your own Apple ID before it can be installed, e.g. with a sideloading tool; widgets need the App Group to be kept when re-signing. To use server backup, build from source.

## Project structure

```text
employyyer/
├── App/                  # SwiftUI app, SwiftData, backup, Vision OCR, PDF/CSV export, reminders, Siri
│   └── Views/            # Today, Hours, Expenses, Month, Year, Settings, job forms, charts
├── Shared/               # SwiftData models, pure logic (Logic.swift), shared intents, WorkSummary
├── Widgets/              # WidgetKit extension: TodayWidget, WorkLiveActivity, ClockControl
├── Tests/                # XCTest unit tests (LogicTests, ReceiptTests)
├── server/               # Self-hosted Node.js backup server (server.js, Dockerfile, docker-compose.yml)
├── tools/                # make-icon.swift: generates 1024×1024 icons (default, dark, tinted)
├── .github/workflows/    # CI: tests, unsigned .ipa, draft release on `v*` tags
├── project.yml           # XcodeGen spec (iOS 26+, Swift 5)
└── Secrets.example.xcconfig
```

The widget extension never opens the SwiftData database directly: the app writes a lightweight snapshot (`WorkSummary`) to the shared App Group (`group.it.mar7yyy.employyyer`), and Live Activity buttons use `LiveActivityIntent` so they execute inside the main app process.

## Requirements & setup

- macOS with an Xcode version supporting **iOS 26.0+**
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`.xcodeproj`, `Info.plist`, and `.entitlements` files are generated from `project.yml` and git-ignored)
- An Apple Developer account to sign the app, App Group, and Live Activities on a physical device

```bash
# 1. Configure signing team and backup secrets (leave the backup ones empty to disable server backup)
cp Secrets.example.xcconfig Secrets.xcconfig

# 2. Generate the Xcode project
xcodegen generate

# 3. Open in Xcode
open employyyer.xcodeproj
```

> **Note:** to sign with your own team, replace `it.mar7yyy` with your own prefix in `project.yml` (bundle IDs and App Group) and `Shared/Summary.swift` (App Group).

In `Secrets.xcconfig`:

```xcconfig
DEVELOPMENT_TEAM = ABCDE12345
BACKUP_HOST = backup.example.com
BACKUP_TOKEN = a-token-at-least-32-characters-long
```

> Do **not** include `https://` in `BACKUP_HOST` — in `.xcconfig` files, `//` starts a comment. The app uses `https://` by default and `http://` only for `localhost`.
>
> `BACKUP_TOKEN` ends up inside the built app: never share an `.ipa` built with your own secrets.

## App icon

To regenerate the icon variants (`icon.png`, `icon-dark.png`, `icon-tinted.png`) in `App/Assets.xcassets/AppIcon.appiconset/`:

```bash
swift tools/make-icon.swift
```

## Tests

Unit tests cover the pure business logic (`LogicTests`: shifts, breaks, closing rules, holidays, patron saint day, contract history, vacation/ROL balances, overtime bank, freelance billing, reminders) and receipt parsing (`ReceiptTests`).

Press `⌘U` in Xcode, or run from the terminal (adjusting the simulator name):

```bash
xcodebuild test -scheme employyyer -destination 'platform=iOS Simulator,name=iPhone 17'
```

## Backup server (optional)

`server/server.js` is a single-file HTTP server in Node.js (zero external dependencies, `node:22-alpine` image) designed to run behind an HTTPS reverse proxy (e.g., on a Docker `proxy-net` network).

### Endpoints

All endpoints require `Authorization: Bearer <BACKUP_TOKEN>`.

- `PUT /backup` / `GET /backup` — upload or download the JSON data snapshot (`max 20 MB`). Keeps one daily snapshot for the last **30 days** under `data/history/`.
- `PUT /photos/<uuid>.jpg` / `GET /photos/<uuid>.jpg` — upload or download a receipt photo (`max 5 MB`, validated via JPEG magic bytes).

Writes are atomic (`.tmp` + `rename`). `BACKUP_TOKEN` must be at least **32 characters** long.

### Running with Docker Compose

```bash
cd server
mkdir -p data
sudo chown 1000:1000 data   # the `node` user in the container runs as UID 1000

cat > .env <<'EOF'
BACKUP_TOKEN=generate-a-random-token-at-least-32-chars
EOF

docker compose up -d --build
```

You can generate a strong token with `openssl rand -hex 32`. If you are not using an external `proxy-net` network, update the network or port mapping in `server/docker-compose.yml`.

### Backup & restore behavior

- **VPS server**: uploads automatically when the app enters the background (skipped if the SHA-256 hash is unchanged). Receipt photos are uploaded once before the JSON snapshot. On launch with an empty database, if a backup exists on the server, the app prompts to restore it.
- **Local file / iCloud Drive**: from *Settings → File backup*, you can export or restore a single self-contained JSON (including receipt photos), or enable automatic updates to `employyyer-backup.json` in a folder of your choice.

## Releasing

1. Update `MARKETING_VERSION` (and `CURRENT_PROJECT_VERSION`) in `project.yml` and add a section to `CHANGELOG.md`.
2. Push a matching tag, e.g. `git tag v1.0.0 && git push origin v1.0.0`: CI runs the tests, builds the unsigned `.ipa`, and opens a **draft** release to review and publish.

## License

[PolyForm Noncommercial 1.0.0](LICENSE.md): you may use, modify, and share this software for any **noncommercial** purpose. Commercial use requires a separate license from the author.
