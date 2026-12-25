-- 0021: no overlap, and every contact on target (2026-12-02, Santiago: "how do we ensure that the pipeline ... A,
-- doesn't overlap, and 2, that the contacts ... are still on track with the clients that we're looking for").
--
--   * companies.merged_into: one buying organisation = one company record. Duplicates found on 2 Dec are merged
--     (contacts and history moved to the main record, the other domains kept in company_domains for reply matching).
--   * contacts.apollo_id (unique): the Apollo person id, so a person is never revealed or loaded twice.
--   * company_find(name, domain, country): the existing company for a name/domain, across www., .com/.com.mx, other
--     domains and name variants. Every load uses it before creating a company.
--   * buyer_profile: Santa Fe Rústicos' ideal buyer, locked like the fact sheet (buyer_profile_set needs Santiago's
--     words; logged in fact_sheet_log as item 'Buyer profile').
--   * screen_candidate(client, person jsonb): the gate BEFORE any Apollo reveal. 'reveal' only when the person is new,
--     the company is not already being worked, not a past customer or competitor, and inside the profile. Every
--     decision is logged in research_screen_log (overlap avoided, off-target skipped).
--   * target_blockers(d): the same profile check before a first email is queued (inside country_blockers, which
--     autopilot_approve and the send check already call).
-- Idempotent.

alter table companies add column if not exists merged_into uuid references companies(id);
alter table contacts add column if not exists apollo_id text;
create unique index if not exists contacts_apollo_id_idx on contacts(apollo_id) where apollo_id is not null;

-- ─────────────────────────── normalising names and domains ───────────────────────────
create or replace function norm_domain(t text) returns text language sql immutable set search_path = public as $$
  select nullif(lower(regexp_replace(regexp_replace(regexp_replace(trim(coalesce(t, '')), '^.*@', ''),
                '^(https?://)?(www\d?\.)?', '', 'i'), '[/?#].*$', '')), '')
$$;

-- "elcid.com.mx" and "elcid.com" -> "elcid"
create or replace function domain_root(t text) returns text language sql immutable set search_path = public as $$
  select nullif(regexp_replace(norm_domain(t), '\.(com|net|org|co|biz|info|mx|us|com\.mx|net\.mx|org\.mx|gob\.mx)(\.mx)?$', ''), '')
$$;

-- "TAFER Hotels & Resorts (formerly ...)" -> "tafer"; "Muebles Dico, S.A. de C.V." -> "dico"
create or replace function company_name_key(t text) returns text language sql immutable set search_path = public as $$
  select nullif(regexp_replace(
           regexp_replace(
             lower(translate(regexp_replace(coalesce(t, ''), '\([^)]*\)', ' ', 'g'), 'ÁÉÍÓÚÜÑáéíóúüñ’''', 'AEIOUUNaeiouun  ')),
             '\m(s\.? ?a\.?|de|del|la|las|los|el|c\.? ?v\.?|s\.? ?de ?r\.? ?l\.?|sapi|inc|llc|ltd|corp|corporation|co|company|compania|group|grupo|the|and|y|furniture|muebles|muebleria|mueblerias|home|hotels?|hoteles|resorts?|management|operadora|comercial|mexico|international|internacional)\M',
             ' ', 'g'),
           '[^a-z0-9]', '', 'g'), '')
$$;

create or replace function company_family(p_company uuid) returns uuid language sql stable set search_path = public as $$
  select coalesce((select coalesce(merged_into, id) from companies where id = p_company), p_company)
$$;

-- The existing company for a name and/or domain. Exact domain first, then other domains, then the same domain root
-- in the same country, then the same name key in the same country.
create or replace function company_find(p_name text, p_domain text default null, p_country text default null)
returns table (company_id uuid, company_name text, matched_by text) language sql stable set search_path = public as $$
  with k as (select norm_domain(p_domain) dom, domain_root(p_domain) root, company_name_key(p_name) nk, upper(p_country) ctry),
  hits as (
    select company_family(co.id) id, 1 rank, 'domain' how from companies co, k
     where k.dom is not null and (norm_domain(co.domain) = k.dom or norm_domain(co.website) = k.dom)
    union all
    select company_family(cd.company_id), 2, 'other domain' from company_domains cd, k where k.dom is not null and cd.domain = k.dom
    union all
    select company_family(co.id), 3, 'same domain root' from companies co, k
     where k.root is not null and length(k.root) >= 4
       and (domain_root(co.domain) = k.root or domain_root(co.website) = k.root)
       and (k.ctry is null or co.country = k.ctry)
    union all
    select company_family(co.id), 4, 'same name' from companies co, k
     where k.nk is not null and length(k.nk) >= 4 and company_name_key(co.name) = k.nk
       and (k.ctry is null or co.country = k.ctry)
  )
  select h.id, co.name, h.how from hits h join companies co on co.id = h.id order by h.rank limit 1
$$;

-- ─────────────────────────── the buyer profile (locked) ───────────────────────────
create table if not exists buyer_profile (
  client_id  uuid primary key references clients(id) on delete cascade,
  profile    jsonb not null,
  summary    text not null,
  updated_at timestamptz not null default now()
);
alter table buyer_profile enable row level security;
revoke all on buyer_profile from anon, authenticated;
drop trigger if exists buyer_profile_lock on buyer_profile;
create trigger buyer_profile_lock before insert or update or delete on buyer_profile
  for each row execute function sales_pack_lock();      -- same lock as the fact sheet

create or replace function buyer_profile_set(p_client uuid, p_profile jsonb, p_summary text, p_approved_by text, p_approval text)
returns jsonb language plpgsql set search_path = public as $$
declare old jsonb; new_row jsonb;
begin
  if coalesce(trim(p_approved_by), '') = '' or length(coalesce(trim(p_approval), '')) < 3 then
    raise exception 'A buyer profile change needs who approved it and their words (or where they said them).';
  end if;
  select to_jsonb(b) into old from buyer_profile b where client_id = p_client;
  if old is not null and old->'profile' = p_profile and old->>'summary' = p_summary then return old; end if;
  perform set_config('sbm.fact_sheet_change', 'approved', true);
  insert into buyer_profile (client_id, profile, summary, updated_at) values (p_client, p_profile, p_summary, now())
  on conflict (client_id) do update set profile = excluded.profile, summary = excluded.summary, updated_at = now()
  returning to_jsonb(buyer_profile.*) into new_row;
  perform set_config('sbm.fact_sheet_change', '', true);
  insert into fact_sheet_log (client_id, item, before, after, approved_by, approval)
  values (p_client, 'Buyer profile', old, new_row, p_approved_by, p_approval);
  return new_row;
end $$;

create or replace function buyer_profile_text(p_client uuid) returns text language sql stable set search_path = public as $$
  select 'BUYER PROFILE (locked: it changes only with Santiago''s OK)' || E'\n' || summary from buyer_profile where client_id = p_client
$$;

-- Why a company/person is outside the profile. Unknown size or title never blocks on its own.
create or replace function profile_blockers(p_client uuid, p_country text, p_segment text, p_size int, p_title text,
                                            p_name text default null)
returns text[] language plpgsql stable set search_path = public as $$
declare
  p   jsonb := (select profile from buyer_profile where client_id = p_client);
  seg jsonb;
  out text[] := '{}';
begin
  if p is null then return out; end if;
  if p_name is not null and coalesce(p->>'exclude_names', '') <> '' and p_name ~* (p->>'exclude_names') then
    out := array_append(out, 'Outside the buyer profile: ' || p_name || ' is a furniture maker or a competitor.');
  end if;
  if p_segment is null then
    out := array_append(out, 'Company not classified yet (no segment); classify it against the buyer profile first.');
  elsif p_segment = any (array(select jsonb_array_elements_text(coalesce(p->'exclude_segments', '[]')))) then
    out := array_append(out, 'Outside the buyer profile: segment ' || p_segment || ' is excluded.');
  else
    seg := p->'segments'->p_segment;
    if seg is null then
      out := array_append(out, 'Outside the buyer profile: segment ' || p_segment || ' is not a target.');
    elsif p_size is not null and (seg->>'min_size') is not null and p_size < (seg->>'min_size')::int then
      out := array_append(out, 'Too small for the minimum order: ' || p_size || ' ' || coalesce(seg->>'size_unit', 'locations')
                               || ' (profile asks for ' || (seg->>'min_size') || '+).');
    end if;
  end if;
  if p_title is not null and coalesce(p->>'exclude_titles', '') <> '' and p_title ~* (p->>'exclude_titles')
     and not (coalesce(p->>'buyer_titles', '') <> '' and p_title ~* (p->>'buyer_titles')) then
    out := array_append(out, 'Not a buying role: ' || p_title || '.');
  end if;
  return out;
end $$;

create or replace function past_customer_match(p_client uuid, p_text text) returns text language sql stable set search_path = public as $$
  select x from autopilot_settings s, unnest(s.past_customers) x
   where s.client_id = p_client and length(x) >= 3
     and lower(coalesce(p_text, '')) ~ ('\m' || regexp_replace(lower(x), '([.*+?^${}()|\[\]\\])', '\\\1', 'g') || '\M')
   limit 1
$$;

-- ─────────────────────────── the gate before any Apollo reveal ───────────────────────────
create table if not exists research_screen_log (
  id          bigint generated always as identity primary key,
  client_id   uuid not null references clients(id) on delete cascade,
  screened_at timestamptz not null default now(),
  person      jsonb not null,
  company_id  uuid references companies(id),
  verdict     text not null check (verdict in ('reveal','skip')),
  kind        text not null,        -- new | overlap | off_target | dnc
  reasons     text[] not null default '{}'
);
create index if not exists research_screen_log_day_idx on research_screen_log(client_id, screened_at);
alter table research_screen_log enable row level security;
revoke all on research_screen_log from anon, authenticated;

-- p_person: {"first_name","last_name","title","email","linkedin_url","apollo_id","company_name","domain","country",
--            "segment","size"}  (whatever Apollo gave before the reveal; email usually empty)
create or replace function screen_candidate(p_client uuid, p_person jsonb) returns jsonb
language plpgsql set search_path = public as $$
declare
  co_id   uuid; co_name text; how text;
  co      companies;
  dup     text;
  overlap text[] := '{}';
  target  text[] := '{}';
  dnc     text[] := '{}';
  people  int;
  last_first timestamptz;
  kind    text;
  verdict text;
  li      text := lower(rtrim(regexp_replace(coalesce(p_person->>'linkedin_url', ''), '^https?://(www\.)?', ''), '/'));
begin
  select f.company_id, f.company_name, f.matched_by into co_id, co_name, how
    from company_find(p_person->>'company_name', p_person->>'domain', p_person->>'country') f;
  if co_id is not null then select * into co from companies where id = co_id; end if;

  -- 1. the same person already in Supabase
  select 'already a contact (' || case
           when nullif(p_person->>'apollo_id', '') is not null and c.apollo_id = p_person->>'apollo_id' then 'Apollo id'
           when nullif(p_person->>'email', '') is not null and lower(c.email) = lower(p_person->>'email') then 'email'
           when li <> '' and lower(rtrim(regexp_replace(coalesce(c.linkedin_url, ''), '^https?://(www\.)?', ''), '/')) = li then 'LinkedIn'
           else 'same name at the same company' end || ': ' || coalesce(c.email, c.first_name || ' ' || c.last_name) || ')'
    into dup
    from contacts c
   where (nullif(p_person->>'apollo_id', '') is not null and c.apollo_id = p_person->>'apollo_id')
      or (nullif(p_person->>'email', '') is not null and lower(c.email) = lower(p_person->>'email'))
      or (li <> '' and lower(rtrim(regexp_replace(coalesce(c.linkedin_url, ''), '^https?://(www\.)?', ''), '/')) = li)
      or (co_id is not null and company_family(c.company_id) = co_id
          and lower(c.first_name) = lower(p_person->>'first_name') and lower(c.last_name) = lower(p_person->>'last_name'))
   limit 1;
  if dup is not null then overlap := array_append(overlap, 'Already in Supabase: ' || dup || '.'); end if;

  -- 2. the company is already being worked
  if co_id is not null then
    select max(d.sent_at), count(distinct d.contact_id) filter (where d.sent_at > now() - interval '30 days')
      into last_first, people
      from outreach_drafts d join contacts c on c.id = d.contact_id
     where d.client_id = p_client and d.channel = 'email' and coalesce(d.purpose, 'first') = 'first' and d.status = 'sent'
       and company_family(c.company_id) = co_id;
    if exists (select 1 from interactions i where i.client_id = p_client and company_family(i.company_id) = co_id
                 and i.direction = 'inbound' and i.kind in ('reply', 'unsubscribe')
                 and coalesce(i.metadata->>'identity', '') <> 'unrelated') then
      overlap := array_append(overlap, co_name || ' has answered us; Santiago decides who we write to there next.');
    elsif people >= 2 then
      overlap := array_append(overlap, 'Two people at ' || co_name || ' were already emailed in the last 30 days.');
    elsif last_first is not null
          and (now() at time zone 'America/Mexico_City')::date < autopilot_add_business_days((last_first at time zone 'America/Mexico_City')::date, 10) then
      overlap := array_append(overlap, co_name || ' got a first email on ' || to_char(last_first, 'DD Mon')
                                       || '; a second person only after 10 business days of silence.');
    end if;
    if exists (select 1 from outreach_drafts d join contacts c on c.id = d.contact_id
                where d.client_id = p_client and d.channel = 'email' and d.status in ('approved', 'pending_review')
                  and coalesce(d.purpose, 'first') = 'first' and company_family(c.company_id) = co_id) then
      overlap := array_append(overlap, 'A first email to someone at ' || co_name || ' is already queued.');
    end if;
    if co.hold_reason ~* '^\s*(drop|low fit|mall/real-estate|probably a brand or manufacturer|duplicate of)' then
      target := array_append(target, 'Earlier research ruled ' || co_name || ' out: ' || left(co.hold_reason, 120));
    end if;
  end if;

  -- 3. never contact
  if past_customer_match(p_client, coalesce(p_person->>'company_name', '') || ' ' || coalesce(co.name, '') || ' '
                                    || coalesce(p_person->>'domain', '')) is not null then
    dnc := array_append(dnc, 'A past customer of the factory (do-not-contact list).');
  end if;
  if exists (select 1 from contacts c where c.do_not_contact and (
               (nullif(p_person->>'email', '') is not null and lower(c.email) = lower(p_person->>'email'))
               or (nullif(p_person->>'apollo_id', '') is not null and c.apollo_id = p_person->>'apollo_id'))) then
    dnc := array_append(dnc, 'This person asked not to be contacted.');
  end if;

  -- 4. inside the buyer profile
  target := target || profile_blockers(p_client, coalesce(p_person->>'country', co.country),
                             coalesce(nullif(p_person->>'segment', ''), co.segment),
                             coalesce(nullif(p_person->>'size', '')::int, co.store_count, co.denue_branches),
                             nullif(p_person->>'title', ''),
                             coalesce(p_person->>'company_name', co.name));

  kind := case when cardinality(dnc) > 0 then 'dnc' when cardinality(overlap) > 0 then 'overlap'
               when cardinality(target) > 0 then 'off_target' else 'new' end;
  verdict := case when kind = 'new' then 'reveal' else 'skip' end;
  insert into research_screen_log (client_id, person, company_id, verdict, kind, reasons)
  values (p_client, p_person, co_id, verdict, kind, dnc || overlap || target);
  return jsonb_build_object('verdict', verdict, 'kind', kind, 'reasons', to_jsonb(dnc || overlap || target),
                            'company_id', co_id, 'company_name', co_name, 'company_matched_by', how);
end $$;

-- The account rules (one first email per company, a second person only after 10 business days) look at the whole
-- company family, so a merged duplicate counts as the main company.
create or replace function draft_company(d outreach_drafts) returns uuid language sql stable set search_path = public as $$
  select company_family(coalesce(d.company_id, (select company_id from contacts where id = d.contact_id)))
$$;

-- ─────────────────────────── the same check before a first email is queued ───────────────────────────
create or replace function target_blockers(d outreach_drafts) returns text[] language plpgsql stable set search_path = public as $$
declare c contacts; co companies; out text[] := '{}'; pc text;
begin
  if d.channel <> 'email' or coalesce(d.purpose, 'first') <> 'first' or coalesce(d.research->>'referral_from', '') <> '' then
    return out;
  end if;
  select * into c from contacts where id = d.contact_id;
  select * into co from companies where id = c.company_id;
  if co.merged_into is not null then
    out := array_append(out, 'The contact sits on a duplicate company record (merged into another); move the contact first.');
  end if;
  pc := past_customer_match(d.client_id, coalesce(co.name, '') || ' ' || coalesce(co.domain, '') || ' ' || coalesce(c.email, ''));
  if pc is not null then out := array_append(out, 'A past customer of the factory (' || pc || '): never contacted.'); end if;
  return out || profile_blockers(d.client_id, coalesce(co.country, c.country), co.segment,
                                 coalesce(co.store_count, co.denue_branches), c.title, co.name);
end $$;

-- country_blockers (called by autopilot_approve and the send check) now also runs the targeting check.
create or replace function country_blockers(d outreach_drafts) returns text[] language plpgsql stable set search_path = public as $$
declare c contacts; ctry text; r email_country_rules;
begin
  if d.channel <> 'email' or d.purpose = 'reply' then return '{}'; end if;   -- answering someone who wrote to us
  select * into c from contacts where id = d.contact_id;
  ctry := coalesce(c.country, (select country from companies where id = draft_company(d)));
  select * into r from email_country_rules where country = ctry;
  if r.review_due is not null and r.review_due < current_date then
    return array['The email rule for ' || r.name || ' was due for review on ' || r.review_due || '; Santiago re-confirms it first.']
           || target_blockers(d);
  end if;
  return target_blockers(d);
end $$;

-- Daily numbers for the summary: how much overlap and off-target research the gate stopped.
create or replace view research_screen_daily as
select client_id, (screened_at at time zone 'America/Mexico_City')::date as day,
       count(*) as screened,
       count(*) filter (where verdict = 'reveal') as revealed,
       count(*) filter (where kind = 'overlap') as overlap_skipped,
       count(*) filter (where kind = 'off_target') as off_target_skipped,
       count(*) filter (where kind = 'dnc') as dnc_skipped
  from research_screen_log group by 1, 2;
revoke all on research_screen_daily from anon, authenticated;

revoke execute on function norm_domain(text) from public, anon, authenticated;
revoke execute on function domain_root(text) from public, anon, authenticated;
revoke execute on function company_name_key(text) from public, anon, authenticated;
revoke execute on function company_family(uuid) from public, anon, authenticated;
revoke execute on function company_find(text, text, text) from public, anon, authenticated;
revoke execute on function buyer_profile_set(uuid, jsonb, text, text, text) from public, anon, authenticated;
revoke execute on function buyer_profile_text(uuid) from public, anon, authenticated;
revoke execute on function profile_blockers(uuid, text, text, int, text, text) from public, anon, authenticated;
revoke execute on function past_customer_match(uuid, text) from public, anon, authenticated;
revoke execute on function screen_candidate(uuid, jsonb) from public, anon, authenticated;
revoke execute on function target_blockers(outreach_drafts) from public, anon, authenticated;
revoke execute on function country_blockers(outreach_drafts) from public, anon, authenticated;

-- ─────────────────────────── initial buyer profile ───────────────────────────
select buyer_profile_set('7928a08f-6c84-46fe-b208-56754f71bf2e', '{"segments": {"furniture_chain": {"market": "MX", "min_size": 3, "size_unit": "stores"}, "department_store": {"market": "MX"}, "big_box": {"market": "MX"}, "club": {"market": "MX"}, "home_improvement": {"market": "MX"}, "mx_retail_chain": {"market": "MX"}, "ecommerce": {"market": "MX/US", "note": "big online sellers of furniture"}, "hotel_group": {"market": "MX", "min_size": 3, "size_unit": "hotels"}, "mx_hotel_group": {"market": "MX", "min_size": 3, "size_unit": "hotels"}, "resort": {"market": "MX", "min_size": 2, "size_unit": "resorts"}, "design_firm": {"market": "MX", "note": "only hospitality FF&E projects"}, "us_furniture_chain": {"market": "US"}, "us_national_retailer": {"market": "US"}, "us_mass_retailer": {"market": "US"}, "us_department_store": {"market": "US"}, "us_specialty_retailer": {"market": "US"}}, "exclude_segments": ["manufacturer", "competitor", "mattress_specialist", "real_estate", "other"], "exclude_names": "\\m(fabricante|manufacturer|manufacturing|carpinter[ií]a)\\M", "buyer_titles": "(compra|comprador|purchas|procure|buyer|buying|merchan|categor|sourcing|vendor|ff ?& ?e|abasto|abastecimiento|adquisicion|suministro|supply|director(a)? (comercial|general|de operaciones)|gerente general|general manager|owner|due[nñ]|propietari|socio|founder|fundador|presidente|president|ceo|\\mcoo\\M|proyecto|project|arquitect|architect|interior|dise[nñ]o|design|mobiliario|furniture|mueble|home|hogar|inbox|published contact)", "exclude_titles": "(marketing|mercadotecnia|recursos humanos|\\mrrhh\\M|human resources|talent|reclutamiento|finanzas|finance|contab|accounting|contralor|controller|legal|jur[ií]dic|sistemas|\\mIT\\M|tecnolog|recepci|reservaci|front desk|revenue|\\mspa\\M|chef|cocina|alimentos|\\mF&B\\M|ama de llaves|housekeeping|seguridad|security|mantenimiento|maintenance)"}'::jsonb, 'Who we look for (Santa Fe Rústicos, solid-wood furniture, minimum one closed trailer with 20 pieces per model):
- Mexico first (80 % of first emails): furniture chains with 3+ stores; department stores; big-box, clubs and home improvement; hotel groups with 3+ hotels and resort groups with 2+ resorts (FF&E); interior design firms only for hotel projects; big online furniture sellers.
- United States (20 %): national and regional furniture chains, mass retailers, department stores, specialty and big online retailers (Wayfair-type). Never the factory''s past customers.
- The person: whoever buys furniture or home (compras, comprador, category manager, merchandising, sourcing, FF&E/procurement for hotels); for small chains the owner or director general/comercial; a general inbox only when no buyer is findable.
- Never: furniture makers (competitors), mattress specialists, mall/real-estate owners, single stores or chains under 3 stores, hotels under 3 properties, marketing/HR/finance/IT/front-desk roles, the do-not-contact list, anyone who asked us to stop.
- No overlap: one buying organisation = one company record; a person is revealed once (Apollo id, email, LinkedIn or name at the company); max 2 people per company in 30 days, the second only after 10 business days of silence, never after the company answered.', 'Santiago', 'Santiago 2026-12-02 02:13 UTC asked to keep research on target ("that the contacts and everything is still on track with the clients that we''re looking for"). Profile built from his standing decisions (chains most; US big chains and online; Mexico all-in: chains and hotel groups; MOQ one trailer). Pending his confirmation.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');

-- Applied live on 2026-12-02 (~02:40 UTC) as 0021a-e, after Santiago's "Sí, actívalo esta noche". Data steps run by
-- hand with execute_sql (not part of this file): the 7 merges listed in docs/targeting.md (contacts and interactions
-- moved, other domains added to company_domains, duplicates marked "Duplicate of ..."); segment classification
-- (hotel chains -> hotel_group, mall owners -> real_estate, GNC -> mattress_specialist, Ashley MX -> furniture_chain,
-- IKEA MX -> big_box); 17 contacts.apollo_id backfilled. At switch-on 0 sent or approved drafts were held.
