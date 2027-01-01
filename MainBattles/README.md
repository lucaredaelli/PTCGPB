# MainSoloBattles

Standalone AutoHotkey v1 tool for completing Solo Battle (`Step-Up` and `Random`) `BattleTry` secondary missions on a target account using owned-card decks only.

## Quick Start (Prebuilt Package)

1. Extract the `MainBattles\` folder directly inside your existing `PTCGPB\` directory (so `MainBattles\MainSoloBattles.ahk` sits next to `Scripts\Include\`, `Settings.ini`, and `rapidocr\`).
2. Confirm the two prebuilt binaries are in `MainBattles\bin\`:
   - `main-battle-helper` (`linux/amd64`, pushed automatically to `/data/ptcgp/main-battle-helper` on the emulator)
   - `main-battle-planner.exe` (`windows/amd64`, pure offline planner, zero secrets)
3. Run `MainBattles\MainSoloBattles.ahk`.
4. Pick your running MuMu instance and choose a mode:
   - `BattleTry Plan (Step-Up & Random)`: select categories (`Step-Up Battles`, `Random Battles`), click `Refresh & Plan`, then `Start` to complete remaining `BattleTry` missions.
   - `Farm Expert Random (Promo Drop)`: leave `Infinite wins` checked (or uncheck to set a numeric `Target`), click `Refresh Target` to inspect the active campaign drop rate and best skeleton, then `Start Farm` to repeat Expert Random Battles.
5. Leave `Only cards owned by Main` enabled to verify live RAM ownership and exact copy counts before planning or farming.
6. Local `data/` and `runs/` folders are created automatically and gitignored.
7. Click `Capture Skeleton` to record a new golden `GameRecord` at any time.

## Prerequisites

- Existing `PTCGPB\` installation with `Scripts\Include\Gdip_All.ahk`, `Scripts\Include\UiTheme.ahk`, and `rapidocr\`.
- MuMu Player instance running with **Root access enabled** in MuMu settings.
- Display resolution set to **540x960 portrait** (checked automatically before starting runs).
- AutoHotkey v1.1 (`AutoHotkeyU64.exe`).
- Non-English game clients are supported (localized battle titles and difficulty labels are read from `battles_full.json`; CJK RapidOCR models are selected automatically when present in `rapidocr\models\`).

## Optional CLI Flags

- `/instance <name>`: preselect a MuMu instance name on launch.
- `/owned <path>`: fallback owned collection JSON if live RAM has no card stock entries.
- `/mode farm` (or `/farm`): launch directly in `Farm Expert Random (Promo Drop)` mode.
- `/target <N>`: prefill `Target wins` for farming mode (`0` = infinite).
- `/speed3x` / `/speed1x`: override the saved `Enable 3x speed (Ctrl+3)` preference (`data\settings.ini`).

## Docked 3-Tier HUD & Speed Optimizations

- Clicking `Start` / `Start Farm` automatically hides the main window (just like `PTCGPB.ahk`, recoverable anytime via the `GUI` button or tray icon) and attaches a 3-tier dark HUD below MuMu:
  1. **Toolbar**: `Pause` / `Resume` / `Start`, `Stop`, `3x` / `1x` speed toggle, and `GUI` show/hide toggle.
  2. **Status Bar**: status dot + active phase + target battle/skeleton.
  3. **Metrics & Shinedust Bar**: live win/run count, promo estimate, runs/hour, average seconds/win, ETA (for finite targets), and automatic **Shinedust** forecast derived from the official 5-card Promo Pack offering rates (`12.66% ex x 720 + 15.82% 3-Diamond x 240 + 71.52% 1-Diamond x 20 = 143.4 dust/pack`).
- Farm mode updates two live rows in place (session summary + `1h / 4h / 8h` drop-rate Shinedust & `ex` forecast), appending rows only for `RETRY` / `FAIL` events.
- `Enable 3x speed (Ctrl+3)` (persisted in `data\settings.ini`, default on) sends `Ctrl+3` directly to MuMu's Qt input window (`PostMessage`, zero focus steal) at start, after game restarts, and post-resume across both `BattleTry Plan` and `Farm Expert Random`, restoring `1x` when finished or stopped.
- In farming mode, `Start Farm` reuses cached `data\status_<inst>.json` for `<1s` startup (skipping the 15-20s RAM scan); clicking `Refresh Target` always forces a fresh live RAM scan.
- Pixel polling uses fast in-memory `PrintWindow` capture on `nemudisplay` (~11 ms/frame) with automatic fallback to `adb screencap` when minimized or blank, while OCR and resolution checks remain on native `540x960` PNG captures.
- Farming mode caches the `Expert` battle card tap Y coordinate, stays in the `Prep` screen if it reopens automatically after victory, caches the pushed `.hex` skeleton on device, batches `force-stop -> inject -> am start` into a single ADB shell call, uses direct `adb input tap` calls, and defers defeat/error OCR checks until 14s into post-victory.

## Skeletons (`skeletons/`)

- 8 mono-type golden skeletons (`mono_*`) covering Grass, Fire, Water, Lightning, Psychic (100+ damage), Fighting, Darkness, and Metal.
- `heavy_hit_lugia_ex`: optional 200+ single-hit damage skeleton (auto-activates once 2x `PK_10_023310_00` are owned).
- `mixed_nonex_grimsley`: mixed non-ex fallback skeleton.
- `starter_sandslash`: guaranteed starter `Sandslash Deck` fallback (`priority: -10`).

Every `.hex` file is rewritten through `UpdateBattleGameRecord` (preserving the target account's active battle UUID and `game.meta.version`) before injection.

## Building From Source (`ptcgpb-helper-tool`, branch `feat/main-battle-tool`)

`main-battle-planner.exe` (pure offline, **no secrets, no build tags**):

```powershell
$env:GOOS="windows"; $env:GOARCH="amd64"; $env:CGO_ENABLED="0"
go build -ldflags "-s -w" -o main-battle-planner.exe ./cmd/main-battle-planner
```

`main-battle-helper` (requires your own `secrets/default_crypto_secrets.json` and `roots/default_aladin_roots.json`; do **not** commit generated `zz_embedded_*.go` files or secrets):

```powershell
go run ./internal/cmd/embedconfig -kind secrets -in ./secrets/default_crypto_secrets.json
go run ./internal/cmd/embedconfig -kind aladin-roots -in ./roots/default_aladin_roots.json
$env:GOOS="linux"; $env:GOARCH="amd64"; $env:CGO_ENABLED="0"
go build -tags "embeddedsecrets,embeddedaladinroots" -ldflags "-s -w" -o main-battle-helper ./cmd/main-battle-helper
```
