-- 0020: the locked fact sheet (2026-12-02, Santiago: "Yes" to one locked source of truth).
--
-- sales_pack_items becomes THE fact sheet for every sales email:
--   * each usable fact carries the numbers it allows (allowed_numbers) and its approved wording (say_es / say_en);
--   * 'never' rows hold claims that may never appear (forbid_pattern), e.g. SBM as an agency, AI talk, free samples;
--   * the table is locked: rows change only through fact_sheet_change(...), which needs Santiago's approval text and
--     writes fact_sheet_log;
--   * fact_sheet(client) prints the sheet; every drafting run reads it fresh;
--   * sales_pack_blockers(d) (inside autopilot_approve and the send check) now also holds a draft with a number that
--     is not on the sheet, or with a forbidden claim. Buyer answers drafted for Santiago carry the same check in
--     research.fact_check.
-- Idempotent.

-- ─────────────────────────── columns ───────────────────────────
alter table sales_pack_items add column if not exists allowed_numbers numeric[] not null default '{}';
alter table sales_pack_items add column if not exists say_es text;
alter table sales_pack_items add column if not exists say_en text;
alter table sales_pack_items add column if not exists forbid_pattern text;   -- regex (case-insensitive): wording that is never allowed
alter table sales_pack_items add column if not exists replies_only boolean not null default false;  -- numbers allowed only in answers to buyers

alter table sales_pack_items drop constraint if exists sales_pack_items_status_check;
alter table sales_pack_items add constraint sales_pack_items_status_check
  check (status in ('confirmed','client_stated','conflict','missing','retired','never'));

create table if not exists fact_sheet_log (
  id          bigint generated always as identity primary key,
  client_id   uuid not null references clients(id) on delete cascade,
  item        text not null,
  before      jsonb,
  after       jsonb,
  approved_by text not null,
  approval    text not null,                 -- Santiago's words, or where he said them
  changed_at  timestamptz not null default now()
);
alter table fact_sheet_log enable row level security;
revoke all on fact_sheet_log from anon, authenticated;

-- ─────────────────────────── the lock ───────────────────────────
create or replace function sales_pack_lock() returns trigger language plpgsql as $$
begin
  if coalesce(current_setting('sbm.fact_sheet_change', true), '') <> 'approved' then
    raise exception 'The fact sheet is locked. Change it only with fact_sheet_change(client, item, changes, approved_by, approval) after Santiago approves.';
  end if;
  return coalesce(new, old);
end $$;

drop trigger if exists sales_pack_lock on sales_pack_items;
create trigger sales_pack_lock before insert or update or delete on sales_pack_items
  for each row execute function sales_pack_lock();

-- The only way to change the sheet. p_set holds the columns to change ({"value": "...", "status": "confirmed", ...});
-- {"delete": true} removes the row. p_approval is required: Santiago's own words or where he said them.
create or replace function fact_sheet_change(p_client uuid, p_item text, p_set jsonb, p_approved_by text, p_approval text)
returns jsonb language plpgsql as $$
declare
  r   sales_pack_items;
  old jsonb;
  new_row jsonb;
begin
  if coalesce(trim(p_approved_by), '') = '' or length(coalesce(trim(p_approval), '')) < 3 then
    raise exception 'A fact sheet change needs who approved it and their words (or where they said them).';
  end if;
  select * into r from sales_pack_items where client_id = p_client and item = p_item;
  old := case when r.id is null then null else to_jsonb(r) end;
  perform set_config('sbm.fact_sheet_change', 'approved', true);
  if coalesce((p_set->>'delete')::boolean, false) then
    delete from sales_pack_items where id = r.id;
    new_row := null;
  elsif r.id is not null then
    r := jsonb_populate_record(r, p_set - 'id' - 'client_id' - 'item' - 'updated_at');
    if to_jsonb(r) = old then
      perform set_config('sbm.fact_sheet_change', '', true);
      return old;                                   -- nothing changes, nothing is logged
    end if;
    update sales_pack_items set topic = r.topic, value = r.value, status = r.status, source = r.source, owner = r.owner,
           confirmed_by = r.confirmed_by, confirmed_on = r.confirmed_on, fresh_until = r.fresh_until,
           lint_pattern = r.lint_pattern, note = r.note, allowed_numbers = r.allowed_numbers, say_es = r.say_es,
           say_en = r.say_en, forbid_pattern = r.forbid_pattern, replies_only = r.replies_only, updated_at = now()
     where id = r.id
    returning to_jsonb(sales_pack_items.*) into new_row;
  else
    r := jsonb_populate_record(null::sales_pack_items, p_set - 'id' - 'updated_at'
                               || jsonb_build_object('client_id', p_client, 'item', p_item));
    r.id := gen_random_uuid();
    r.updated_at := now();
    r.allowed_numbers := coalesce(r.allowed_numbers, '{}');
    insert into sales_pack_items select r.* returning to_jsonb(sales_pack_items.*) into new_row;
  end if;
  perform set_config('sbm.fact_sheet_change', '', true);
  insert into fact_sheet_log (client_id, item, before, after, approved_by, approval)
  values (p_client, p_item, old, new_row, p_approved_by, p_approval);
  return new_row;
end $$;

-- ─────────────────────────── reading the sheet ───────────────────────────
create or replace function fact_sheet_version(p_client uuid) returns int language sql stable as $$
  select 1 + count(*)::int from fact_sheet_log where client_id = p_client
$$;

-- The sheet as the drafting runs read it, fresh every run.
create or replace function fact_sheet(p_client uuid) returns text language sql stable as $$
  select 'FACT SHEET v' || fact_sheet_version(p_client)
      || ' (locked: it changes only with Santiago''s OK). Use ONLY these facts and numbers, in this wording.' || E'\n'
      || E'\nUSE:\n' || coalesce((select string_agg(
            '- ' || s.item || ': ' || s.value
            || coalesce(E'\n    ES: ' || s.say_es, '') || coalesce(E'\n    EN: ' || s.say_en, '')
            || case when cardinality(s.allowed_numbers) > 0
                    then E'\n    numbers: ' || array_to_string(s.allowed_numbers, ', ') else '' end
            || case when s.replies_only then E'\n    ONLY in answers to a buyer who asked; never in first emails or follow-ups' else '' end
            || coalesce(E'\n    note: ' || s.note, ''),
            E'\n' order by s.topic, s.item)
          from sales_pack_items s where s.client_id = p_client and s.status in ('confirmed','client_stated')), '(none)')
      || E'\n\nNEVER SAY:\n' || coalesce((select string_agg('- ' || s.item || ': ' || s.value, E'\n' order by s.item)
          from sales_pack_items s where s.client_id = p_client and s.status = 'never'), '(none)')
      || E'\n\nOPEN (never state these; say Santiago will confirm on a short call):\n'
      || coalesce((select string_agg('- ' || s.item || ' [' || s.status || ']: ' || coalesce(s.note, s.value), E'\n' order by s.item)
          from sales_pack_items s where s.client_id = p_client and s.status in ('conflict','missing')), '(none)')
$$;

-- ─────────────────────────── the number check ───────────────────────────
-- The part of a message that makes claims: no signature, opt-out, address, phone, links, quoted thread, dates or times.
create or replace function fact_core_text(t text) returns text language sql immutable as $$
  select regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(
         regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(
           coalesce(t, ''),
           -- quoted earlier messages
           E'\\n(El [^\\n]{0,200} escribi[oó]:|On [^\\n]{0,200} wrote:|-----Original Message|De: [^\\n]+\\nEnviado)[\\s\\S]*$', '', 'i'),
           E'\\n>[^\\n]*', '', 'g'),
           -- signature block: from the sign-off to the end
           E'\\n(Saludos cordiales|Saludos|Un saludo|Atentamente|Quedo atento[^\\n]*|Best regards|Kind regards|Regards|Best|Thanks|Thank you|Gracias),?\\s*\\n\\s*Santiago Bonilla[\\s\\S]*$', '', 'i'),
           E'Santiago Bonilla Madrid[\\s\\S]*$', '', 'i'),
           -- phone numbers, emails, links, Gmail draft ids
           E'\\+?\\d[\\d ()-]{7,}\\d', ' ', 'g'),
           E'\\S+@\\S+|https?://\\S+|www\\.\\S+|wa\\.me/\\S+|\\mr-?\\d{6,}', ' ', 'g'),
           -- clock times
           E'\\m\\d{1,2}(:\\d{2})\\s*(a\\.?\\s?m\\.?|p\\.?\\s?m\\.?|hrs?\\.?|h\\M)?|\\m\\d{1,2}\\s*(a\\.\\s?m\\.|p\\.\\s?m\\.|am\\M|pm\\M|hrs?\\M)|\\m(a las|a la|at)\\s+\\d{1,2}(:\\d{2})?\\M', ' ', 'gi'),
           -- dates
           E'\\m\\d{1,2}\\s+de\\s+(enero|febrero|marzo|abril|mayo|junio|julio|agosto|septiembre|setiembre|octubre|noviembre|diciembre)(\\s+de\\s+\\d{4})?', ' ', 'gi'),
           E'\\m(january|february|march|april|may|june|july|august|september|october|november|december|jan|feb|mar|apr|jun|jul|aug|sep|sept|oct|nov|dec)\\.?\\s+\\d{1,2}(st|nd|rd|th)?(,?\\s+\\d{4})?|\\m\\d{1,2}(st|nd|rd|th)?\\s+(of\\s+)?(january|february|march|april|may|june|july|august|september|october|november|december)', ' ', 'gi'),
           E'\\m(lunes|martes|mi[eé]rcoles|jueves|viernes|s[aá]bado|domingo|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\\s+\\d{1,2}(st|nd|rd|th)?\\M', ' ', 'gi'),
           E'\\m\\d{1,2}/\\d{1,2}(/\\d{2,4})?\\M', ' ', 'g')
$$;

-- Every number in a text, normalised (75,000 / 75.000 / 75 000 -> 75000; 1,5 -> 1.5).
create or replace function fact_numbers(t text) returns numeric[] language sql immutable as $$
  select coalesce(array_agg(distinct
           case when m[1] ~ '^\d{1,3}([.,]\d{3})+$' then regexp_replace(m[1], '[.,]', '', 'g')::numeric
                else replace(m[1], ',', '.')::numeric end), '{}')
    from regexp_matches(regexp_replace(coalesce(t, ''), '(\d) (\d{3})(?!\d)', '\1\2', 'g'), '(\d+(?:[.,]\d+)*)', 'g') m
$$;

-- Numbers the sheet allows, plus numbers that come from the buyer's own record (research notes, company name, title),
-- so a true fact about THEM ("sus 45 tiendas", saved in research) can be used.
create or replace function fact_number_blockers(d outreach_drafts) returns text[] language sql stable as $$
  with allowed as (
    select unnest(s.allowed_numbers) n from sales_pack_items s
     where s.client_id = d.client_id and s.status in ('confirmed','client_stated')
       and (not s.replies_only or coalesce(d.purpose, 'first') = 'reply')
    union
    select unnest(fact_numbers(coalesce(d.research::text, '') || ' ' || coalesce(co.name, '') || ' '
                               || coalesce(c.title, '') || ' ' || coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, '')))
      from (select 1) x
      left join contacts c on c.id = d.contact_id
      left join companies co on co.id = coalesce(d.company_id, c.company_id)
  ), used as (
    select unnest(fact_numbers(fact_core_text(coalesce(d.subject, '') || E'\n\n' || coalesce(d.body, '')))) n
  )
  select case when count(*) = 0 then '{}'::text[]
              else array['Uses a number that is not on the fact sheet: ' || string_agg(u.n::text, ', ' order by u.n)
                         || '. Use only fact_sheet() numbers, or save the buyer fact in research first.'] end
    from used u where not exists (select 1 from allowed a where a.n = u.n)
$$;

-- Unconfirmed facts (as before), forbidden claims, and numbers not on the sheet.
create or replace function sales_pack_blockers(d outreach_drafts) returns text[] language sql stable as $$
  select coalesce((select array_agg('Uses a fact that is not confirmed (' || s.item || ': ' || s.status || ').' order by s.item)
                     from sales_pack_items s
                    where s.client_id = d.client_id and s.status in ('conflict','missing','retired') and s.lint_pattern is not null
                      and fact_core_text(coalesce(d.subject, '') || E'\n\n' || coalesce(d.body, '')) ~* s.lint_pattern), '{}')
      || coalesce((select array_agg('Says something the fact sheet forbids (' || s.item || ').' order by s.item)
                     from sales_pack_items s
                    where s.client_id = d.client_id and s.forbid_pattern is not null
                      and fact_core_text(coalesce(d.subject, '') || E'\n\n' || coalesce(d.body, '')) ~* s.forbid_pattern), '{}')
      || fact_number_blockers(d)
$$;

-- Check any text (an answer before it goes to Gmail) against the sheet.
create or replace function fact_check_text(p_client uuid, p_subject text, p_body text, p_contact uuid default null,
                                           p_research jsonb default '{}') returns text[] language sql stable as $$
  select sales_pack_blockers(jsonb_populate_record(null::outreach_drafts, jsonb_build_object(
           'id', gen_random_uuid(), 'client_id', p_client, 'contact_id', p_contact, 'channel', 'email', 'purpose', 'reply',
           'subject', p_subject, 'body', p_body, 'research', coalesce(p_research, '{}'::jsonb))))
$$;

-- Answers drafted by the reply monitor (Santiago sends them by hand) carry the check result.
create or replace function monitor_add_answer(p_interaction uuid, p_subject text, p_body text, p_gmail_draft_id text default null)
returns uuid language plpgsql as $$
declare i interactions; nid uuid; d outreach_drafts; why text[];
begin
  select * into i from interactions where id = p_interaction and direction = 'inbound' and kind = 'reply';
  if not found then raise exception 'No reply %', p_interaction; end if;
  if coalesce(i.metadata->>'category', '') in ('unsubscribe','not_interested') then
    raise exception 'The buyer said no; we do not answer.';
  end if;
  update outreach_drafts set status = 'rejected', review_note = 'Replaced by a newer answer'
   where reply_to_interaction_id in (select id from interactions where contact_id = i.contact_id and client_id = i.client_id)
     and purpose = 'reply' and status = 'pending_review';
  insert into outreach_drafts (client_id, campaign_id, contact_id, company_id, channel, step, purpose, subject, body,
                               reply_to_interaction_id, gmail_thread_id, status, research)
  values (i.client_id, i.campaign_id, i.contact_id, i.company_id, 'email', 1, 'reply', p_subject, p_body,
          i.id, i.metadata->>'gmail_thread_id', 'pending_review',
          jsonb_strip_nulls(jsonb_build_object('gmail_draft_id', p_gmail_draft_id, 'reply_to', i.metadata->>'from',
                                               'written_by', 'reply-monitor')))
  returning * into d;
  nid := d.id;
  why := sales_pack_blockers(d);
  if cardinality(why) > 0 then
    update outreach_drafts set research = research || jsonb_build_object('fact_check', to_jsonb(why)),
           review_note = left('Fact sheet check: ' || array_to_string(why, ' '), 1000)
     where id = nid;
  end if;
  return nid;
end $$;

-- ─────────────────────────── access ───────────────────────────
revoke execute on function sales_pack_lock() from public, anon, authenticated;
revoke execute on function fact_sheet_change(uuid, text, jsonb, text, text) from public, anon, authenticated;
revoke execute on function fact_sheet_version(uuid) from public, anon, authenticated;
revoke execute on function fact_sheet(uuid) from public, anon, authenticated;
revoke execute on function fact_core_text(text) from public, anon, authenticated;
revoke execute on function fact_numbers(text) from public, anon, authenticated;
revoke execute on function fact_number_blockers(outreach_drafts) from public, anon, authenticated;
revoke execute on function sales_pack_blockers(outreach_drafts) from public, anon, authenticated;
revoke execute on function fact_check_text(uuid, text, text, uuid, jsonb) from public, anon, authenticated;
revoke execute on function monitor_add_answer(uuid, text, text, text) from public, anon, authenticated;
alter function sales_pack_lock() set search_path = public;
alter function fact_sheet_change(uuid, text, jsonb, text, text) set search_path = public;
alter function fact_sheet_version(uuid) set search_path = public;
alter function fact_sheet(uuid) set search_path = public;
alter function fact_core_text(text) set search_path = public;
alter function fact_numbers(text) set search_path = public;
alter function fact_number_blockers(outreach_drafts) set search_path = public;
alter function sales_pack_blockers(outreach_drafts) set search_path = public;
alter function fact_check_text(uuid, text, text, uuid, jsonb) set search_path = public;
alter function monitor_add_answer(uuid, text, text, text) set search_path = public;

-- ─────────────────────────── initial load (Santiago's "Yes", 2026-12-02) ───────────────────────────
-- Numbers and approved wording for the existing facts, plus SBM's self-description and the never-say list.
-- Only touches the live client; re-running changes nothing and logs nothing.
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Founded', '{"allowed_numbers": [1993], "say_es": "fabricante de muebles de madera maciza en Chipilo, Puebla, desde 1993", "say_en": "a solid-wood furniture manufacturer in Puebla, Mexico, since 1993"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Plant and team', '{"allowed_numbers": [20000, 150], "say_es": "una planta de 20,000 m² en Chipilo con 150 colaboradores", "say_en": "a 20,000 m² plant in Chipilo with 150 people"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Annual output', '{"allowed_numbers": [75000], "say_es": "alrededor de 75,000 piezas al año", "say_en": "about 75,000 pieces a year"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Lead times', '{"allowed_numbers": [30, 2], "say_es": "muestras en 30 días, primer pedido en dos meses y resurtidos 30 días después", "say_en": "samples in 30 days, a first order in about two months, reorders 30 days after"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Payment terms', '{"allowed_numbers": [30, 70], "say_es": "30 % de anticipo y 70 % contra embarque, o carta de crédito irrevocable y confirmada a la vista", "say_en": "30% deposit and 70% at shipment, or an irrevocable confirmed sight letter of credit"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Minimum order (export)', '{"allowed_numbers": [1, 20], "say_es": "(solo exportación) un tráiler cerrado, con al menos 20 piezas por modelo", "say_en": "one closed trailer, with at least 20 pieces per model"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Samples', '{"allowed_numbers": [30], "lint_pattern": null, "say_es": "las muestras tienen costo según la selección, se pagan por adelantado, no se descuentan del pedido y están listas en unos 30 días", "say_en": "samples are priced per selection, paid upfront, not credited to the order, and ready in about 30 days"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Defects and claims', '{"allowed_numbers": [1, 15], "say_es": "alrededor de 1 % de defectos; las reclamaciones se resuelven en 15 días", "say_en": "about 1% defects; claims resolved within 15 days"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Warranty', '{"allowed_numbers": [90], "say_es": "garantía de 90 días", "say_en": "a 90-day warranty"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Exports', '{"allowed_numbers": [98], "say_es": "exporta a Estados Unidos, España, Alemania e Israel", "say_en": "exports to the U.S., Spain, Germany and Israel"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Styles and lines', '{"allowed_numbers": [4], "say_es": "principalmente línea moderna y contemporánea, y una línea rústica", "say_en": "mainly modern and contemporary, plus a rustic line"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Catalogue (Catálogo general 2026)', '{"allowed_numbers": [2026, 44], "say_es": "Le adjunto nuestro catálogo 2026.", "say_en": "Our 2026 catalog is attached."}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Categories', '{"say_es": "comedores, sillas, mesas de centro y laterales, consolas, cómodas, vitrinas, roperos, recámaras, centros de entretenimiento y bares", "say_en": "dining tables, chairs, coffee and side tables, consoles, dressers, display cabinets, wardrobes, bedroom sets, entertainment centers and bars"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Packing', '{"say_es": "enviamos armado o desarmado (KD)", "say_en": "we ship knock-down or assembled"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Private label and design', '{"say_es": "fabricamos con la marca propia del cliente y tenemos equipo de diseño propio", "say_en": "we make under the retailer''s own label and have an in-house design team"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Woods and fabric', '{"say_es": "pino y álamo; el cliente puede poner su propia tela", "say_en": "pine and poplar; buyers can supply their own fabric"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Big-retailer requirements', '{"say_es": "cumplimos requisitos de grandes cadenas: códigos de barras, auditorías y CFDI", "say_en": "we meet big-retailer requirements such as barcoding and audits"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'FSC certification', '{"say_es": "certificación FSC", "say_en": "FSC certified"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Factory visits', '{"say_es": "con gusto recibimos visitas a la planta", "say_en": "plant visits are welcome"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Who SBM is', '{"topic": "sbm", "status": "confirmed", "value": "SBM Partners is Santa Fe Rústicos'' commercial department: its sales team. Orders, contracts and invoices go directly with the factory, which has made furniture since 1993. SBM is never presented as an agency, as the maker, or as a new company asking for trust, and never talks about AI or automation to buyers.", "say_es": "equipo comercial de Santa Fe Rústicos (\"le escribo del equipo comercial de Santa Fe Rústicos\")", "say_en": "sales team for Santa Fe Rústicos (\"I''m with the sales team at Santa Fe Rústicos\")", "source": "Santiago, corporate mandate 2026-12-01; playbook v2 approved 2026-12-01", "owner": "Santiago"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Sender and signature', '{"topic": "sbm", "status": "confirmed", "value": "Santiago Bonilla Madrid, SBM Partners; santiago@sbmpartners.net; WhatsApp +52 222 437 4378. U.S. emails also carry the Chipilo postal address; every cold email carries the opt-out line.", "source": "Santiago 2026-11-26", "owner": "Santiago"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Call ask', '{"topic": "sbm", "status": "confirmed", "value": "One short call (15 minutes) or a plant visit", "allowed_numbers": [15], "say_es": "una llamada breve (15 minutos)", "say_en": "a short 15-minute call", "source": "Playbook v2 approved 2026-12-01", "owner": "Santiago"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Never: SBM as an agency', '{"topic": "sbm", "status": "never", "value": "Never call SBM an agency or talk about leads or lead generation.", "forbid_pattern": "\\m(agencia|agency|agencies)\\M|generaci[oó]n de (leads|prospectos)|lead generation|lead-gen", "source": "Santiago, corporate mandate 2026-12-01"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Never: AI or automation talk', '{"topic": "sbm", "status": "never", "value": "Never mention AI, automation, bots or algorithms to buyers.", "forbid_pattern": "inteligencia artificial|artificial intelligence|\\m(IA|AI)\\M|automatizad|automated|\\mbots?\\M|algoritm|algorithm|chatgpt|\\mGPT|machine learning", "source": "Santiago, corporate mandate 2026-12-01"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Never: free samples or sample credit', '{"topic": "commercial", "status": "never", "value": "Samples are never free and never credited to the order.", "forbid_pattern": "(muestras?|samples?)[^.]{0,40}(gratis|sin costo|free|cr[eé]dit|bonific|reembols|refund)", "source": "Santiago, call prep 2026-11-26"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Never: discounts or special prices', '{"topic": "commercial", "status": "never", "value": "Never offer discounts, special prices or promotions.", "forbid_pattern": "descuento|discount|precio especial|special pric|promoci[oó]n|\\mpromo\\M|rebaja", "source": "Playbook v2 (never discount)"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Never: other certifications', '{"topic": "quality", "status": "never", "value": "Only FSC may be named. No ISO, BIFMA, CARB, Fair Trade or other certification until Santiago confirms it.", "forbid_pattern": "\\m(ISO ?\\d+|BIFMA|CARB|TSCA|GREENGUARD|SEDEX|SMETA|BSCI|fair ?trade|comercio justo)\\M", "source": "Fact sheet 2026-11-23 (FSC only; FTC unexplained)"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Never: U.S. stock or warehouse', '{"topic": "logistics", "status": "never", "value": "Santa Fe Rústicos ships from its plant in Puebla and holds no U.S. inventory.", "forbid_pattern": "(inventario|bodega|almac[eé]n|existencias?) en (estados unidos|ee\\.? ?uu|usa|texas|california)|(u\\.?s\\.?|american|domestic) (warehouse|inventory|stock)|\\min stock\\M|en existencia", "source": "Playbook v2 answer to Ashley, 2026-12-01"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Never: superlatives', '{"topic": "company", "status": "never", "value": "Never claim to be the largest, leading or number one.", "forbid_pattern": "(el|la|los) (m[aá]s grande|mayor fabricante|l[ií]der)|(largest|leading|biggest|top) (furniture )?(manufacturer|maker|supplier|factory)|n[uú]mero uno|number one|#1", "source": "Playbook v2 (facts only)"}'::jsonb, 'Santiago', 'Santiago 2026-12-02 01:50 UTC: "Yes" to one locked fact sheet. Initial load = the existing sales pack, with numbers and wording taken from it; no fact changed.')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');

-- Santiago's answers to the six open questions (2026-12-02 02:04 UTC).
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Monthly volume and spare capacity', '{"status": "confirmed", "value": "30 containers a month today, with capacity for 30 more", "allowed_numbers": [30], "lint_pattern": null, "say_es": "hoy producimos 30 contenedores al mes y tenemos capacidad para 30 más", "say_en": "we ship 30 containers a month today and have capacity for 30 more", "source": "Santiago 2026-12-02", "confirmed_by": "Santiago", "confirmed_on": "2026-12-02", "note": "The 18 trailers / 50 % figure was the internal case-study baseline; never use it in outreach."}'::jsonb, 'Santiago', 'Santiago in the thread, 2026-12-02 02:04 UTC: "1. son 30 contenedores al mes con capacidad 30 mas. 2. ambas son requisitos el trailer empieza en 175mil pesos. 3. en dolares. 4 entregamos en todos esos. 5. el flete siempre lo paga cliente, FOB planta free on board. 6. Comercio justo"')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Minimum order (Mexico)', '{"status": "confirmed", "value": "One closed trailer with at least 20 pieces per model; a trailer starts at about MXN 175,000", "allowed_numbers": [1, 20, 175000], "replies_only": true, "lint_pattern": null, "say_es": "el pedido mínimo es un tráiler cerrado con al menos 20 piezas por modelo; un tráiler parte de unos 175,000 pesos", "say_en": "the minimum is one closed trailer with at least 20 pieces per model; a trailer starts at about MXN 175,000", "source": "Santiago 2026-12-02", "confirmed_by": "Santiago", "confirmed_on": "2026-12-02", "note": "Only in answers to buyers who ask about volume or minimums; never in a first email. The MXN 450,000 figure is no longer used."}'::jsonb, 'Santiago', 'Santiago in the thread, 2026-12-02 02:04 UTC: "1. son 30 contenedores al mes con capacidad 30 mas. 2. ambas son requisitos el trailer empieza en 175mil pesos. 3. en dolares. 4 entregamos en todos esos. 5. el flete siempre lo paga cliente, FOB planta free on board. 6. Comercio justo"')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Wholesale price range', '{"status": "confirmed", "value": "USD 80 to 390 per piece (wholesale)", "allowed_numbers": [80, 390], "replies_only": true, "lint_pattern": null, "say_es": "precios de mayoreo de 80 a 390 dólares por pieza", "say_en": "wholesale prices from USD 80 to 390 a piece", "source": "Santiago 2026-12-02 (currency: USD)", "confirmed_by": "Santiago", "confirmed_on": "2026-12-02", "note": "Only in answers to buyers who ask about price; never in a cold email or follow-up. Exact prices come from Santiago."}'::jsonb, 'Santiago', 'Santiago in the thread, 2026-12-02 02:04 UTC: "1. son 30 contenedores al mes con capacidad 30 mas. 2. ambas son requisitos el trailer empieza en 175mil pesos. 3. en dolares. 4 entregamos en todos esos. 5. el flete siempre lo paga cliente, FOB planta free on board. 6. Comercio justo"')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Delivery in Mexico', '{"status": "confirmed", "value": "Deliveries to CDMX, Cuernavaca, Monterrey and Guadalajara; freight is paid by the buyer", "lint_pattern": null, "say_es": "entregamos en CDMX, Cuernavaca, Monterrey y Guadalajara; el flete corre por cuenta del cliente", "say_en": "we deliver to Mexico City, Cuernavaca, Monterrey and Guadalajara; freight is paid by the buyer", "source": "Santiago 2026-12-02", "confirmed_by": "Santiago", "confirmed_on": "2026-12-02"}'::jsonb, 'Santiago', 'Santiago in the thread, 2026-12-02 02:04 UTC: "1. son 30 contenedores al mes con capacidad 30 mas. 2. ambas son requisitos el trailer empieza en 175mil pesos. 3. en dolares. 4 entregamos en todos esos. 5. el flete siempre lo paga cliente, FOB planta free on board. 6. Comercio justo"')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Incoterm and freight', '{"status": "confirmed", "value": "FOB plant (free on board, Chipilo). Freight is always paid by the buyer.", "lint_pattern": null, "forbid_pattern": "(flete incluido|freight included|incluye (el )?flete|includes freight|env[ií]o (gratis|incluido)|free (shipping|freight|delivery)|flete (gratis|sin costo)|\\mLAB destino|delivered price|precio puesto en)", "say_es": "precios LAB planta (FOB); el flete siempre corre por cuenta del cliente", "say_en": "prices are FOB plant; freight is always paid by the buyer", "source": "Santiago 2026-12-02", "confirmed_by": "Santiago", "confirmed_on": "2026-12-02", "note": "Never say freight is included or quote a delivered price."}'::jsonb, 'Santiago', 'Santiago in the thread, 2026-12-02 02:04 UTC: "1. son 30 contenedores al mes con capacidad 30 mas. 2. ambas son requisitos el trailer empieza en 175mil pesos. 3. en dolares. 4 entregamos en todos esos. 5. el flete siempre lo paga cliente, FOB planta free on board. 6. Comercio justo"')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', '"FTC" certification', '{"status": "confirmed", "value": "Fair Trade certified (Comercio Justo); \"FTC\" on the fact sheet means Fair Trade Certified", "lint_pattern": null, "forbid_pattern": "\\mFTC\\M", "say_es": "certificación de Comercio Justo (Fair Trade)", "say_en": "Fair Trade certified", "source": "Santiago 2026-12-02; catalogue back page logo", "confirmed_by": "Santiago", "confirmed_on": "2026-12-02", "note": "Write Fair Trade / Comercio Justo, never the abbreviation FTC."}'::jsonb, 'Santiago', 'Santiago in the thread, 2026-12-02 02:04 UTC: "1. son 30 contenedores al mes con capacidad 30 mas. 2. ambas son requisitos el trailer empieza en 175mil pesos. 3. en dolares. 4 entregamos en todos esos. 5. el flete siempre lo paga cliente, FOB planta free on board. 6. Comercio justo"')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
select fact_sheet_change('7928a08f-6c84-46fe-b208-56754f71bf2e', 'Never: other certifications', '{"value": "Only FSC and Fair Trade (Comercio Justo) may be named. No ISO, BIFMA, CARB or other certification until Santiago confirms it.", "forbid_pattern": "\\m(ISO ?\\d+|BIFMA|CARB|TSCA|GREENGUARD|SEDEX|SMETA|BSCI)\\M"}'::jsonb, 'Santiago', 'Santiago in the thread, 2026-12-02 02:04 UTC: "1. son 30 contenedores al mes con capacidad 30 mas. 2. ambas son requisitos el trailer empieza en 175mil pesos. 3. en dolares. 4 entregamos en todos esos. 5. el flete siempre lo paga cliente, FOB planta free on board. 6. Comercio justo"')
 where exists (select 1 from clients where id = '7928a08f-6c84-46fe-b208-56754f71bf2e');
