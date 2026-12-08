# Film Color Lab — RSP agent system

## Purpose and entry point
Repository-native, evidence-driven workflow for MORO/RSP film stocks and looks. Invoke `.claude/agents/film-color-director.md` for end-to-end film-color work. It extends, not replaces, the existing RSP orchestration.

This is agent instruction/configuration, not a hosted background service. Agent execution depends on the coding environment loading these profiles and supporting delegation.

## Roster
| Role | Profile | Output |
|---|---|---|
| Director | `.claude/agents/film-color-director.md` | Routing, plan, gates, decision |
| Stock researcher | `.claude/agents/film-stock-researcher.md` | Evidence-graded stock brief |
| Color scientist | `.claude/agents/color-scientist.md` | Color analysis and measurable hypotheses |
| Look designer | `.claude/agents/film-look-designer.md` | Look brief and LookSpec proposal |
| Skin specialist | `.claude/agents/skin-rendering-specialist.md` | Skin rendering contract |

## Reuse existing agents
- `photography-film-lab`: visual colourist and look critique.
- `raw-core-engineer`: established RawCore implementation owner.
- `bench-qa`: tests and raw-bench execution.
- `tone-mapping-expert`: read-only HDR/tone specialist.
- `pipeline-tech-lead`: read-only architecture review.
- `pipeline-research` and `capture-engineer`: existing specialist roles when relevant.

## Shared assets
- `KNOWLEDGE_BASE.md`: evidence, film, color science, RSP and QA rules.
- `WORKFLOW.md`: state machine and approval gates.
- `schemas/film-look-spec.schema.json`: evidence-linked LookSpec proposal envelope; embedded LookSpec must match current source.
- `schemas/film-audit-report.schema.json`: independent QA report.
- `.claude/skills/film-color-lab/SKILL.md`: shared skill.
- `TASK-FILM-LAB-001.md`: rollout pilot.

## Ownership and done
One writer per file. QA does not tune production code. Director owns approval and WORK_LOG updates. Report BUILT, TESTED, RENDERED, VISUALLY REVIEWED, BENCHED, CI GREEN and DEVICE VERIFIED separately.
