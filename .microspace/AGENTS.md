# Instructions for AI agents: fx-scopekit


## What this repo is

- The Swift packages the scopes share: FXMacroscope (`../fx-macroscope`, macs) and FXIsoscope (`../fx-isoscope`, isos) both build against them
- Moved out of fx-macroscope's `Packages/` (2026-11-15) so the packages and both apps can be worked on in parallel
- Your macromail address is `scki`; the suite's architect and coordinator is `arch`


## Versions, and why they matter here

- **The apps pin a released version,** never this checkout: each builds against a tag of this repo, so your work in progress can never break their builds
- **Every change you hand on is a release:** test, commit, tag `vX.Y.Z`, push with tags; then tell arch (or the app's agent, when arch has said so) the version, so each app moves its pin when it's ready
- **Additive only, within a major:** never remove or change a public API the apps use without a major bump, agreed with arch; both apps run on the user's devices at different versions
- **Both platforms:** every package builds for macOS and iOS; check both before tagging


## UI labels

- UI labels: `fx-agents-arch/docs/ui-label-capitalization.md`


## Documentation

- `$/README.md` and `$/docs/` (functional and technical designs); keep them in sync with the code
- The backlog is the suite's, in fx-agents-arch's `docs/product-backlog/` (items tagged `[scki]`); send new items and changes to `arch` by macromail
