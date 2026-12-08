# Film Color Lab — operating workflow

State machine: INTAKE → RESEARCHED → ANALYZED → DESIGNED → APPROVED_FOR_IMPLEMENTATION → IMPLEMENTED → AUDITED → ACCEPTED. Any failed gate may move work backward.

1. **Intake:** record stock/look IDs, intent, base/working branch, protected catalog entries, references and expected output.
2. **Research:** researcher writes evidence-graded brief. If evidence is weak, label work exploratory rather than stock recreation.
3. **Analysis:** color scientist maps evidence to actual RSP domains and writes measurable hypotheses/unknowns.
4. **Design:** designer writes Look Design Brief and schema-valid candidate; existing photography-film-lab provides visual critique.
5. **Approval:** Director specifies exact files, owner, pipeline stage, tests, risks and rollback. Tech lead reviews cross-cutting changes.
6. **Implementation:** coordinate raw-core-engineer; one writer per file; preserve DecodeRecipe/plugin contracts and tests.
7. **Audit:** film QA reviews actual images; bench-qa runs tests/raw-bench. Tuning and holdout data remain separate.
8. **Decision:** PASS / REWORK / REJECT with evidence, owner and next action.

Parallelize research and read-only inspection only. Never parallelize edits to the same file or implement while the LookSpec/contract is unsettled.

Record objective, IDs, source grades, design decisions, files/owners, exact commands/results, render artifacts, metrics, CI/device status and unknowns.

Evidence labels are distinct: BUILT, TESTED, RENDERED, VISUALLY REVIEWED, BENCHED, CI GREEN, DEVICE VERIFIED. Do not use these interchangeably. PASS requires evidence, design, architecture, actual visual review, relevant tests/bench and explicit CI status.
