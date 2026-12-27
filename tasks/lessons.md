# Lessons

## 2026-12-26: do not test preview scaffolding to hold a coverage number

- **What happened:** preview fixtures (`Player/Preview/`) lowered line coverage below the 65% floor. I added tests for the preview library variants to lift it back.
- **Correction (Junaid):** tests for previews create confusion and maintenance overhead. Lower the threshold instead (now 60%).
- **Rule:** never add tests whose main purpose is to hold a coverage figure, and never test debug-only scaffolding (previews, fixtures, launch hooks). When non-shipping code moves the number, propose changing the threshold or excluding that code, and ask before adding tests.

## 2026-12-27: when a platform limit blocks one direction, fix both

- **What happened:** Cloud Run's 32 MB limit blocked uploads, so I moved uploads straight to the bucket and called it working. The limit applies to responses too, so the uploaded videos could not be downloaded by the phone or shown in the panel. I then started on chunked streaming through Cloud Run.
- **Correction (Junaid):** give the app a signed URL to download from the bucket instead.
- **Rule:** when a size or time limit forces data around a service, check the read path as well as the write path before reporting it done, and prefer taking the service out of the data path in both directions over working around the limit inside it.
