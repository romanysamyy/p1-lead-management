# Architecture

## Components
- **n8n 2.50.7** (Node 24.23.0): the webhook entry point and the workflow runtime.
- **PostgreSQL 16**: system of record. All business rules that must survive a workflow bug live here, in `SECURITY DEFINER` functions, not in node code.
- **Two workflows**: `main` (intake) and `error handler` (wired via `errorWorkflow`).

## Request path
1. **Webhook** `POST /webhook/leads`, header auth (`X-P1-Token`).
2. **Rate limit**: `p1_rate_limit(bucket)` — fixed 1-minute window, limit from `p1_settings.rate_limit_per_minute` (default 30). Returns 429 with a JSON body.
3. **Clean & Validate**: trims and lowercases email, parses phone with `libphonenumber-js/max` (default country `EG`), enforces length bounds, validates the idempotency key (`Idempotency-Key` header or `idempotency_key` field, 8–128 chars of `[A-Za-z0-9_-]`).
4. **submit_lead()**: one transaction — dedupe by email and phone, insert, record the idempotency key and a request hash, return `{result, leadId, replayed}`.
5. **Responses**: 201 saved, 409 duplicate, 201 replay, 422 rejected with a per-field error list.

## Data model (core tables)
`leads`, `idempotency_keys`, `error_log`, `migration_runs`, `migration_audit`, `p1_settings`, plus `webhook_rate_limit` and a backup table created by the migration path.

## Correctness details worth knowing
- **Canonical hashing uses byte length.** `p1_canonical_request()` prefixes each field with `octet_length()`, matching the UTF-8 byte contract of `p1_request_hash()`. Character length broke every non-ASCII name (N-09); after the fix the mismatch count is 0 and no stored hash had to be rewritten.
- **`verify_apply_batch` v3f returns 13 checks.** The v1 body returns 9 and silently omits exactly the four that police an apply (`changes_outside_permitted_rows`, `excluded_rows_changed`, `updated_rows_match_audit`, `original_ids_missing`).
- **Least privilege is enforced in SQL**: `PUBLIC` has no `EXECUTE` on any function; the webhook role cannot read or write `leads` directly.

## Failure behaviour
- A failure inside a node triggers the error workflow, which writes to `error_log` through the least-privilege role.
- If PostgreSQL is down entirely, n8n answers **503 "Database is not ready!"** before running the workflow; nothing can be logged because the log lives in the same database. That is a documented limit, not a bug.
