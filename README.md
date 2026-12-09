# P1 Lead Management

A production-shaped lead-intake API built on **n8n 2.50.7** and **PostgreSQL 16**: one authenticated webhook, strict validation, deduplication, idempotency, rate limiting, and an error handler that never loses a failure.

> **Scope and honesty note.** Everything here was built and measured on a **local, isolated environment**. The project is **not deployed**, does not receive real traffic, and holds no customer data. All screenshots and the demo video were captured from that local instance.

## What problem it solves

Leads arrive from web forms, landing pages and ad platforms with messy input: mixed-case emails, phone numbers written five different ways, repeated submissions, empty fields. Without a single controlled entry point you get duplicates, broken records, and silent failures nobody notices.

P1 makes one endpoint responsible for all of it, and makes every rejection explicit.

## How it works

```
POST /webhook/leads  (header auth)
        |
        v
  Rate limit (fixed 1-minute window, per IP)  -- 429 --> Respond 429
        |
        v
  Clean & Validate (libphonenumber-js/max, bounds, idempotency key)
        |
        v
  Valid? -- no --> Respond 422 (per-field errors)
        |
       yes
        v
  submit_lead()  -- one PostgreSQL transaction:
     normalise -> dedupe by email/phone -> insert -> idempotency key -> JSON
        |
        v
  201 saved / 409 duplicate / 201 replay (same idempotency key)
```

Any failure inside the workflow is captured by a second workflow wired as the **error workflow**, which writes a structured row into `error_log` (failed node, error name, message, execution link) and optionally alerts over ntfy.

## Results (measured, not claimed)

| Check | Result |
|---|---|
| Acceptance suite (original v0.3.8 cases, final database) | **49 / 49 PASS** |
| Independent webhook suite | **13 / 13 PASS** |
| Error handler with a real database failure | 500 -> `error_log` row -> 201 after restore |
| Database outage behaviour | 503 while down, 201 after restart |
| Backup / restore (separate database) | identical row counts and privileges |
| Rollback drill (pre-change backup, separate database) | pre-change state reproduced |
| PUBLIC EXECUTE on any function | 0 |
| `leads_app` privileges | `submit_lead`, `p1_rate_limit`, `INSERT` on `error_log` only |

## Screenshots

| | |
|---|---|
| ![Main workflow](screenshots/02_main_workflow.png) | ![Error handler](screenshots/03_error_handler.png) |
| ![Valid lead](screenshots/05_exec_success.png) | ![Duplicate](screenshots/06_exec_duplicate.png) |
| ![Invalid payload](screenshots/07_exec_invalid.png) | ![Database function](screenshots/08_db_function.png) |
| ![49/49](screenshots/10_tests_49.png) | ![13/13](screenshots/11_tests_13.png) |

## Demo

![Walkthrough of the local instance](demo_walkthrough.gif)

The GIF above is the 1:50 walkthrough compressed to one frame every two seconds, so it plays right here. `demo.mp4` is the full-length version. GitHub downloads it rather than playing it in the page.

The walkthrough is assembled **frame by frame from real screenshots of the local instance** (not a continuous screen recording: the environment is headless and has no capture device). Every frame is real output; nothing is mocked up.

## Repository layout

```
workflows/   final n8n workflows (main + error handler)
sql/         schema hardening, canonical hash fix, ACL, constraints, maintenance, rate limit
deploy/      docker-compose.yml, .env.example, run template (no secrets)
tests/       acceptance suite, webhook suite, apply-batch test, raw results
docs/        runbook, backup/restore, rollback, production review, test results, EQG log
screenshots/ real captures
```

## Install and run

See `docs/01_RUNBOOK_AR.md` (Arabic) for the full procedure. In short:

1. PostgreSQL 16 with a database restored from your backup.
2. Apply `sql/01` .. `sql/07` in order.
3. Start n8n 2.50.7 with `NODE_FUNCTION_ALLOW_EXTERNAL=libphonenumber-js,libphonenumber-js/max`.
4. Import the error handler first, then the main workflow; then `unpublish` + `publish` both (`--active=true` alone does not arm the error workflow).
5. Prove readiness with a real webhook call, not `/healthz`.

## Security

- No secrets, tokens, passwords, dumps or customer data are in this repository. See `docs/06_EQG_VERIFICATION_LOG_AR.md` for the verification log.
- The webhook requires a header token; the database role is least-privilege.
- Rotate the webhook token and set `N8N_ENCRYPTION_KEY` from a secret store in any real deployment.

## License

**Not set yet.** No license file is included on purpose: the usage rights are the owner's decision. Add one before publishing.

## Status

Technical work is closed and measured. Not deployed; hosting was evaluated and no free option meets the operating requirements (see `docs/07_FREE_HOSTING_EVALUATION_AR.md`).
