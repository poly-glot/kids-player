# Lessons

## 2026-12-26: do not test preview scaffolding to hold a coverage number

- **What happened:** preview fixtures (`Player/Preview/`) lowered line coverage below the 65% floor. I added tests for the preview library variants to lift it back.
- **Correction (Junaid):** tests for previews create confusion and maintenance overhead. Lower the threshold instead (now 60%).
- **Rule:** never add tests whose main purpose is to hold a coverage figure, and never test debug-only scaffolding (previews, fixtures, launch hooks). When non-shipping code moves the number, propose changing the threshold or excluding that code, and ask before adding tests.
