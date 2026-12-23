# MainSoloBattles

Standalone AutoHotkey v1 tool for completing Solo Battle (`Step-Up` and `Random`) `BattleTry` secondary missions on a target account using owned-card decks only.

## Quick Start (Prebuilt Package)

1. Extract the `MainBattles\` folder directly inside your existing `PTCGPB\` directory (so `MainBattles\MainSoloBattles.ahk` sits next to `Scripts\Include\`, `Settings.ini`, and `rapidocr\`).
2. Confirm the two prebuilt binaries are in `MainBattles\bin\`:
   - `main-battle-helper` (`linux/amd64`, pushed automatically to `/data/ptcgp/main-battle-helper` on the emulator)
   - `main-battle-planner.exe` (`windows/amd64`, pure offline planner, zero secrets)
3. Run `MainBattles\MainSoloBattles.ahk`.
4. Pick your running MuMu instance and categories (`Step-Up Battles`, `Random Battles`).
5. Leave `Only cards owned by Main` enabled to verify live RAM ownership and exact copy counts before planning.
6. Click `Refresh & Plan` to pull live catalog/status data and compute the minimal run plan (`data/` and `runs/` are created locally and gitignored).
7. Click `Start` to execute the planned runs via `SoloBattleResumeUserPrefs`, or `Capture Skeleton` to record a new golden `GameRecord`.

## Prerequisites

- Existing `PTCGPB\` installation with `Scripts\Include\Gdip_All.ahk`, `Scripts\Include\UiTheme.ahk`, and `rapidocr\`.
- MuMu Player instance running with **Root access enabled** in MuMu settings.
- Display resolution set to **540x960 portrait** (checked automatically before starting runs).
- AutoHotkey v1.1 (`AutoHotkeyU64.exe`).
- Non-English game clients are supported (localized battle titles and difficulty labels are read from `battles_full.json`; CJK RapidOCR models are selected automatically when present in `rapidocr\models\`).

## Optional CLI Flags

- `/instance <name>`: preselect a MuMu instance name on launch.
- `/owned <path>`: fallback owned collection JSON if live RAM has no card stock entries.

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
