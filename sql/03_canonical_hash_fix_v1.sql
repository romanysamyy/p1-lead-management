-- =====================================================================================
-- N-09 FIX — CANONICAL HASH CONTRACT: BYTE LENGTHS, NOT CHARACTER LENGTHS
-- Romany Samy / P1 Lead Management / 2026-12-07
--
-- MEASURED DEFECT
--   p1_request_hash() hashes the UTF-8 BYTES of p1_canonical_request().
--   p1_canonical_request() prefixed each field with length(), which in PostgreSQL
--   counts CHARACTERS. The prefix therefore described the string in characters while
--   the digest was computed over bytes: two different units in one contract.
--
--   For ASCII values the two are identical, so the defect is invisible. It shows up on
--   the first non-ASCII value, and it was measured on exactly that:
--     all 8 idempotency keys whose lead has an Arabic name had a stored hash that did
--     not match the recomputed one. Every one of the 8 matched the octet_length()
--     variant bit for bit (sha256 equality, 64 hex chars), which is the proof that the
--     keys were written under the byte-length contract and that the function is what
--     drifted, not the data.
--     Example: lead 1851, name 'محمد أحمد', length()=9, octet_length()=17.
--
--   Consequence in production terms: a client retrying the SAME request with the SAME
--   Idempotency-Key for a non-ASCII name received 422 key_reuse instead of 201 replayed.
--   Idempotency was silently broken for every non-ASCII payload, and a rehash pass
--   would have overwritten correct historical hashes with wrong ones.
--
-- THE FIX
--   length() -> octet_length() in the four field prefixes. Nothing else changes:
--   same version tag 'p1req/v1', same field order, same separators, same NULL encoding.
--   This restores the contract the stored data was written under, so NO data repair is
--   needed and no stored hash is touched. Verified after the change: 0 mismatches over
--   all keys, and the 8 Arabic-name keys still return 201 replayed on a real webhook retry.
--
-- WHY NOT THE OTHER WAY (rewrite the stored hashes to character lengths)
--   It would silently change an externally observable contract, break every client that
--   cached a hash, and re-introduce the defect for any client that computes byte lengths.
--   A hash contract is append-only: the code follows the data, not the reverse.
--
-- GUARD AGAINST RECURRENCE
--   01_preflight_checks.sql carries a fixed self-test vector that contains an Arabic
--   name. Any future change to the length semantics, the collation or the canonical
--   format makes that check fail at install time.
-- =====================================================================================
\set ON_ERROR_STOP on
set search_path = pg_catalog, public;

create or replace function public.p1_canonical_request(p_email text, p_phone text, p_name text, p_source text)
returns text
language sql
immutable
parallel safe
as $$
  select 'p1req/v1'
      || '|email:'  || case when p_email  is null then 'n' else 'v' || octet_length(p_email)::text  || ':' || p_email  end
      || '|name:'   || case when p_name   is null then 'n' else 'v' || octet_length(p_name)::text   || ':' || p_name   end
      || '|phone:'  || case when p_phone  is null then 'n' else 'v' || octet_length(p_phone)::text  || ':' || p_phone  end
      || '|source:' || case when p_source is null then 'n' else 'v' || octet_length(p_source)::text || ':' || p_source end;
$$;

comment on function public.p1_canonical_request(text, text, text, text) is
  'Canonical request string for the idempotency hash. Contract p1req/v1 = field order email,name,phone,source; '
  'every value prefixed by its OCTET length (UTF-8 bytes), NULL encoded as the single character n. '
  'Byte lengths, never character lengths (N-09).';

revoke all on function public.p1_canonical_request(text, text, text, text) from public;
