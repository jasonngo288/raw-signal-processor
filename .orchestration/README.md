# Orchestration (adapted from MoodRoll's `.orchestration/` + `.claude/agents/`)

The main agent plans and delegates; agent profiles live in `.claude/agents/`. Rules and gates: `AGENTS.md`.

| Request | Agent |
| --- | --- |
| End-to-end film stock/look work: evidence → design → implementation plan → audit | `film-color-director` |
| Film stock datasheets, provenance and scan research | `film-stock-researcher` |
| Color spaces, transforms, LUT math and measurement design | `color-scientist` |
| Film identity, scene intent and LookSpec proposal | `film-look-designer` + existing `photography-film-lab` |
| Skin rendering/protection contract | `skin-rendering-specialist` |
| RawCore / raw-bench production code | existing `raw-core-engineer` (coordinate with pipeline owner) |
| Tests, bench runs, gate numbers | existing `bench-qa` |
| CaptureKit, demo app | existing `capture-engineer` |
| Cross-ownership architecture review | existing `pipeline-tech-lead` (read-only) |
| HDR / tone mapping | existing `tone-mapping-expert` (read-only; uses `hdr-tone-mapping`) |
| General research with sources | existing `pipeline-research` |

- Film Color Lab's shared knowledge, workflow and schemas live in `.orchestration/film-color-lab/`; its shared skill is `.claude/skills/film-color-lab/SKILL.md`.
- Reuse existing agents; do not create competing owners for RawCore implementation or benchmark execution.
- One file has one writer at a time; cross-ownership work is planned and done in sequence.
- Only the orchestrator edits `AGENTS.md`, `WORK_LOG.md`, `docs/ROADMAP.md`, `Package.swift`, `.github/**`, and regenerates the xcodeproj.
- Done levels: *Built*, *Tested* (`swift test` green), *Benched* (raw-bench numbers), *CI green*, *Seen on device*. Never call a lower level "verified".
- Notes of one topic stay together in `.orchestration/<topic>/`. Agents return bounded handoffs; orchestrator summarizes for the user.
