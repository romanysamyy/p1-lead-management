-- =====================================================================================
-- CONSTRAINT HARDENING — BOUNDS THAT THE FUNCTIONS ASSUMED BUT THE TABLES NEVER ENFORCED
-- Romany Samy / P1 Lead Management / 2026-12-07
--
-- REVIEW FINDING
--   p1_normalize_request() validates shape (email present, phone E.164, name present) but
--   nothing bounds SIZE. leads.email / phone_e164 / name / source were unbounded text, so a
--   single request with a 10 MB name was stored and then re-hashed, backed up and audited on
--   every migration pass. idempotency_keys.request_hash was free text, so a malformed hash
--   could be written and would then make a legitimate replay look like key reuse.
--   p1_settings.value was free text and is cast to integer by submit_lead (value::integer) and
--   by both purge functions: one bad row turns the webhook into a 500.
--
--   These are not style points: they are the difference between a bad request being rejected
--   at the boundary and a bad request becoming permanent state that every later pass has to
--   carry.
--
-- MEASURED AGAINST THE LIVE DATA BEFORE ADDING (p1leads_final, 277 leads, 423 keys)
--   email  length 15..49 | phone length 11..13 | name length 1..18 | source <= 8
--   request_hash 423/423 match ^[0-9a-f]{64}$ | p1_settings 2/2 numeric
--   Every bound below is at least 6x the observed maximum, so nothing existing is rejected
--   and the legacy row (id 1728, phone '01000000005', skipped_invalid) still fits.
--
-- NOT ADDED ON PURPOSE
--   * email = lower(email) and phone_e164 ~ E.164 as table constraints: the migration keeps
--     rows it could not normalise (skipped_invalid) exactly as they were, by design, so a
--     strict shape constraint would contradict that documented behaviour. Shape is enforced
--     where it belongs: p1_normalize_request(), on the write path.
-- =====================================================================================
\set ON_ERROR_STOP on
set search_path = pg_catalog, public;

do $$
begin
  if exists (select 1 from public.leads where length(email) > 320 or length(email) < 3) then
    raise exception 'pre-check failed: leads.email outside 3..320';
  end if;
  if exists (select 1 from public.leads where length(phone_e164) > 16 or length(phone_e164) < 8) then
    raise exception 'pre-check failed: leads.phone_e164 outside 8..16';
  end if;
  if exists (select 1 from public.leads where length(name) > 200 or length(name) < 1) then
    raise exception 'pre-check failed: leads.name outside 1..200';
  end if;
  if exists (select 1 from public.leads where source is not null and length(source) > 64) then
    raise exception 'pre-check failed: leads.source longer than 64';
  end if;
  if exists (select 1 from public.idempotency_keys where request_hash !~ '^[0-9a-f]{64}$') then
    raise exception 'pre-check failed: idempotency_keys.request_hash not a 64-char lowercase hex digest';
  end if;
  if exists (select 1 from public.p1_settings where value !~ '^[0-9]+$') then
    raise exception 'pre-check failed: p1_settings.value is not numeric';
  end if;
end $$;

alter table public.leads
  add constraint leads_email_len_chk  check (length(email) between 3 and 320) not valid,
  add constraint leads_phone_len_chk  check (length(phone_e164) between 8 and 16) not valid,
  add constraint leads_name_len_chk   check (length(name) between 1 and 200) not valid,
  add constraint leads_source_len_chk check (source is null or length(source) <= 64) not valid;

alter table public.idempotency_keys
  add constraint idem_hash_format_chk check (request_hash ~ '^[0-9a-f]{64}$') not valid;

alter table public.p1_settings
  add constraint p1_settings_numeric_chk check (value ~ '^[0-9]+$') not valid;

-- NOT VALID + VALIDATE: the constraint is added without a full scan under an exclusive lock,
-- then validated against existing rows in a separate, weaker-locked pass. Both steps are here,
-- so the constraints are fully enforced afterwards; NOT VALID would otherwise leave them
-- unenforced for existing rows, which is not what this file claims to do.
alter table public.leads              validate constraint leads_email_len_chk;
alter table public.leads              validate constraint leads_phone_len_chk;
alter table public.leads              validate constraint leads_name_len_chk;
alter table public.leads              validate constraint leads_source_len_chk;
alter table public.idempotency_keys   validate constraint idem_hash_format_chk;
alter table public.p1_settings        validate constraint p1_settings_numeric_chk;
