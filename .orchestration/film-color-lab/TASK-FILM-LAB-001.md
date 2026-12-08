# TASK-FILM-LAB-001 — Film Color Lab foundation and pilot

**Foundation status:** added for review on `film-color-lab-agent-system`, based on `codex_master_look`.  
**Pilot status:** not yet executed.

## Goal
Establish evidence-driven agent orchestration for MORO/RSP film stock research, color science, LookSpec design, skin rendering, implementation and QA.

## Foundation delivered
- Film Color Director and specialist profiles for stock research, color science, look design and skin rendering.
- Shared skill, knowledge base and workflow.
- LookSpec proposal and Film Audit Report JSON schemas.
- Integration with existing repository agents and ownership rules.

## Pilot plan
Select one existing stock/look in the current catalog. Do not add or retune production values during the pilot.
1. Researcher writes source/provenance brief.
2. Color scientist maps claims to actual RSP domains and current LookSpec fields.
3. Designer writes a proposal only; active IDs/mappings remain unchanged.
4. Skin specialist reviews portrait implications.
5. Existing photography-film-lab provides visual critique.
6. Existing bench-qa/QA process audits current render evidence and identifies gaps.
7. Director returns prioritized implementation backlog for explicit user approval.

## Acceptance
- [ ] Local coding-agent environment loads and invokes profiles.
- [ ] JSON schemas parse and validate representative examples.
- [ ] Pilot stock has an evidence brief with grades and provenance.
- [ ] Pilot look has a source-linked design brief and valid proposal.
- [ ] Audit distinguishes visual review, tests, raw-bench, CI and device evidence.
- [ ] No production stock/look mapping changes during pilot.
- [ ] GitHub Actions CI passes.

## Out of scope
Autonomous hosted agents, automatic crawling, automatic vendor-LUT ingestion, production look tuning, stock remapping and skin algorithm implementation.
