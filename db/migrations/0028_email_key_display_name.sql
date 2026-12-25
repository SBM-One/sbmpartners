-- 0028 (2026-12-08): Gmail gives the sender as "Name <addr>". email_key compared the whole string, so a reply from the
-- exact address we emailed (Costco México, Menards) matched as 'thread_other_sender' and went to identity review.
-- email_key now uses the address inside <...> when present. No index uses email_key. Applied live 2026-12-08 ~15:10 UTC.
create or replace function email_key(p text) returns text language sql immutable set search_path = public as $$
  with a as (select lower(trim(coalesce(substring(p from '<\s*([^<>\s]+@[^<>\s]+)\s*>'), p))) as v)
  select case when a.v is null or position('@' in a.v) = 0 then a.v
              else replace(split_part(split_part(a.v, '@', 1), '+', 1), '.', '') || '@' || split_part(a.v, '@', 2)
         end
    from a
$$;
