-- SBM's own outreach (finding manufacturers as clients for SBM Partners itself).
-- Everything lives in its own schema, "sbm". It only READS Santa Fe's tables in "public" (to avoid writing to a company
-- Santa Fe is selling to); no public table, view or function is changed. Reason: several public functions assume one
-- client (mailbox_is_secondary takes the first autopilot_settings row, monitor_answers_to_send has no client filter), so
-- a second client in those tables would break Santa Fe's sends.
-- Sending is OFF until sbm.settings.sending_enabled is true AND an approved brief fingerprint is stored.

create schema sbm;
revoke all on schema sbm from public;

create table sbm.settings (
  id               boolean primary key default true check (id),
  client_id        uuid not null references public.clients (id),
  mailbox          text not null default 'santiago@sbmpartnersmx.com',
  sender_name      text not null default 'Santiago Madrid',
  whatsapp         text not null default '+52 222 437 4378',
  postal_address   text not null,
  timezone         text not null default 'America/Mexico_City',
  send_from        time not null default '07:00',
  send_until       time not null default '08:30',
  sending_enabled  boolean not null default false,
  paused           boolean not null default false,
  pause_reason     text,
  brief_path       text not null default '/mnt/project-files/outreach/daily-brief.md',
  brief_sha        text,                 -- sha256 of the brief Santiago approved
  brief_approved_by text,
  brief_approved_at timestamptz,
  min_words        int not null default 50,
  max_words        int not null default 90,
  max_subject      int not null default 60,
  allowed_numbers  numeric[] not null default '{}',   -- numbers from the approved proof points
  blocked_words    text not null default '',          -- regex of words the brief bans (company name excepted)
  subject_start    jsonb not null default '{}',       -- {"es": "...", "en": "..."}: how every subject begins
  fixed_text       jsonb not null default '{}',       -- {"es": ["..."], "en": ["..."]}: sentences every email carries unchanged
  max_line_words   int not null default 18,           -- the sentence about the company
  refused_sectors  text not null default '',          -- regex of what we do not write to (Santiago: nothing furniture related)
  ramp             int[] not null default '{5,10,15,20,25,30}',
  ramp_step        int not null default 1,
  step_since       date,
  apollo_reserve   int not null default 500,          -- stop revealing below this; Santa Fe stops at 300
  apollo_daily_max int not null default 40,
  market_mix       jsonb not null default '{"US": 1}',
  last_inbox_check timestamptz,
  updated_at       timestamptz not null default now()
);

create table sbm.country_rules (
  country text primary key,
  allowed boolean not null,
  lang    text not null check (lang in ('es', 'en')),
  note    text not null
);

create table sbm.no_send_days (day date primary key, name text not null);

create table sbm.companies (
  id          uuid primary key default gen_random_uuid(),
  name        text not null,
  domain      text not null unique,
  country     text not null,
  city        text,
  sector      text,
  employees   int,
  source      text not null check (source in ('apollo', 'denue', 'fair', 'referral', 'other')),
  source_note text,
  status      text not null default 'new' check (status in ('new', 'skipped', 'emailed', 'answered')),
  skip_reason text,
  created_at  timestamptz not null default now()
);

create table sbm.people (
  id             uuid primary key default gen_random_uuid(),
  company_id     uuid not null references sbm.companies (id),
  first_name     text not null,
  last_name      text,
  title          text,
  email          text not null unique check (email = lower(email)),
  email_status   text not null,
  apollo_id      text unique,
  linkedin_url   text,
  do_not_contact boolean not null default false,
  dnc_reason     text,
  created_at     timestamptz not null default now()
);

create table sbm.emails (
  id               uuid primary key default gen_random_uuid(),
  company_id       uuid not null references sbm.companies (id),
  person_id        uuid not null references sbm.people (id),
  lang             text not null check (lang in ('es', 'en')),
  subject          text not null,
  body             text not null,          -- without footer; the footer is always added by sbm.full_text
  personal_line    text not null,          -- the sentence about them, word for word as in the body
  fact             text not null,          -- what their page says
  fact_url         text not null,
  status           text not null default 'draft'
                   check (status in ('draft', 'held', 'ready', 'claimed', 'uncertain', 'sent', 'failed', 'cancelled')),
  held_because     text[] not null default '{}',
  brief_sha        text,
  claimed_at       timestamptz,
  sent_at          timestamptz,
  gmail_message_id text unique,
  gmail_thread_id  text,
  error            text,
  created_at       timestamptz not null default now(),
  check (status <> 'sent' or (gmail_message_id is not null and sent_at is not null))
);
-- One email per company, ever. This is also what makes a follow-up impossible.
create unique index emails_one_per_company on sbm.emails (company_id) where status not in ('failed', 'cancelled');
create index emails_thread on sbm.emails (gmail_thread_id);

create table sbm.replies (
  id               uuid primary key default gen_random_uuid(),
  email_id         uuid references sbm.emails (id),
  company_id       uuid references sbm.companies (id),
  gmail_message_id text not null unique,
  gmail_thread_id  text,
  from_address     text,
  category         text not null check (category in ('interested', 'question', 'referral', 'not_now', 'no', 'unsubscribe',
                                                     'out_of_office', 'bounce', 'spam_report', 'other')),
  summary          text,
  received_at      timestamptz not null default now(),
  alerted_at       timestamptz
);

create table sbm.runs (
  id          uuid primary key default gen_random_uuid(),
  kind        text not null check (kind in ('morning', 'inbox')),
  brief_sha   text,
  started_at  timestamptz not null default now(),
  finished_at timestamptz,
  ok          boolean,
  counts      jsonb not null default '{}',
  note        text
);

alter table sbm.settings enable row level security;
alter table sbm.country_rules enable row level security;
alter table sbm.no_send_days enable row level security;
alter table sbm.companies enable row level security;
alter table sbm.people enable row level security;
alter table sbm.emails enable row level security;
alter table sbm.replies enable row level security;
alter table sbm.runs enable row level security;

create function sbm.today() returns date language sql stable as $$
  select (now() at time zone (select timezone from sbm.settings))::date
$$;

create function sbm.sent_on(p_day date) returns int language sql stable as $$
  select count(*)::int from sbm.emails e, sbm.settings s
   where (e.status = 'sent' and (e.sent_at at time zone s.timezone)::date = p_day)
      or (e.status in ('claimed', 'uncertain') and (e.claimed_at at time zone s.timezone)::date = p_day)
$$;

create function sbm.cap_today() returns int language sql stable as $$
  select ramp[least(ramp_step, cardinality(ramp))] from sbm.settings
$$;

create function sbm.is_refused(p_text text) returns boolean language sql stable as $$
  select refused_sectors <> '' and p_text ~* refused_sectors from sbm.settings
$$;

-- Why this company or address belongs to Santa Fe (null = free for SBM). Read-only on Santa Fe's data.
create function sbm.santa_fe_overlap(p_name text, p_domain text, p_country text, p_email text default null)
returns text language plpgsql stable as $$
declare
  sfr constant uuid := '7928a08f-6c84-46fe-b208-56754f71bf2e';
  dom text := public.norm_domain(p_domain);
  edom text := split_part(lower(coalesce(p_email, '')), '@', 2);
  hit record; co public.companies; touched boolean;
begin
  if coalesce(p_name, '') || ' ' || coalesce(dom, '') ~* 'santa ?fe ?r[uú]stic' then return 'It is Santa Fe Rústicos itself.'; end if;
  if public.past_customer_match(sfr, coalesce(p_name, '') || ' ' || coalesce(dom, '')) is not null then
    return 'A past or current customer of Santa Fe.';
  end if;
  if exists (select 1 from public.client_accounts a
              where public.company_name_key(a.name) = public.company_name_key(p_name)) then
    return 'A customer account of Santa Fe.';
  end if;
  if public.is_suppressed(p_email) or public.is_suppressed('x@' || dom) then return 'On the do-not-contact list.'; end if;
  if exists (select 1 from public.contacts c
              where c.email is not null and (lower(c.email) = lower(p_email)
                 or (not public.is_freemail(split_part(lower(c.email), '@', 2))
                     and split_part(lower(c.email), '@', 2) in (dom, nullif(edom, ''))))
                and (c.do_not_contact
                     or exists (select 1 from public.outreach_drafts d where d.contact_id = c.id and d.status not in ('rejected', 'cancelled'))
                     or exists (select 1 from public.interactions i where i.contact_id = c.id))) then
    return 'Santa Fe already wrote to someone there.';
  end if;
  select * into hit from public.company_find(p_name, dom, p_country);
  if hit.company_id is null then return null; end if;
  select * into co from public.companies where id = hit.company_id;
  touched := exists (select 1 from public.interactions i where public.company_family(i.company_id) = co.id)
          or exists (select 1 from public.outreach_drafts d join public.contacts c on c.id = d.contact_id
                      where public.company_family(c.company_id) = co.id and d.status not in ('rejected', 'cancelled'));
  -- Santa Fe's research set aside makers as "not a buyer". Those it never wrote to are free for SBM.
  if not touched and (co.segment in ('manufacturer', 'competitor') or co.hold_reason ~* 'manufactur|fabricante|competi') then
    return null;
  end if;
  return 'On Santa Fe''s buyer list (' || co.name || ', matched by ' || hit.matched_by || ').';
end $$;

-- Add one company the finder came across. Returns whether to go on with it.
create function sbm.add_company(p jsonb) returns jsonb language plpgsql as $$
declare dom text := public.norm_domain(p->>'domain'); why text; cid uuid; r sbm.country_rules; old sbm.companies;
begin
  if dom is null or public.is_freemail(dom) then return jsonb_build_object('go', false, 'why', 'No company website.'); end if;
  if length(trim(coalesce(p->>'sector', ''))) < 3 then return jsonb_build_object('go', false, 'why', 'Say in "sector" what it makes.'); end if;
  select * into old from sbm.companies where domain = dom;
  if old.id is not null then
    return jsonb_build_object('go', false, 'company_id', old.id, 'why', 'Already in SBM''s list (' || old.status || ').');
  end if;
  if exists (select 1 from sbm.companies c where c.country = upper(p->>'country')
               and public.company_name_key(c.name) = public.company_name_key(p->>'name')) then
    return jsonb_build_object('go', false, 'why', 'Already in SBM''s list under another website.');
  end if;
  select * into r from sbm.country_rules where country = upper(p->>'country');
  if r.country is null then why := 'Country not checked yet for cold email.';
  elsif not r.allowed then why := r.note;
  elsif sbm.is_refused(concat_ws(' ', p->>'name', dom, p->>'sector')) then
    why := 'Furniture related.';
  else why := sbm.santa_fe_overlap(p->>'name', dom, upper(p->>'country')); end if;
  insert into sbm.companies (name, domain, country, city, sector, employees, source, source_note, status, skip_reason)
  values (p->>'name', dom, upper(p->>'country'), p->>'city', p->>'sector', nullif(p->>'employees', '')::int,
          coalesce(p->>'source', 'other'), p->>'source_note', case when why is null then 'new' else 'skipped' end, why)
  returning id into cid;
  return jsonb_strip_nulls(jsonb_build_object('go', why is null, 'company_id', cid, 'lang', r.lang, 'why', why));
end $$;

create function sbm.footer(p_lang text) returns text language sql stable as $$
  select case when p_lang = 'es'
              then 'Si prefiere no recibir más correos míos, responda "no, gracias" y no le volveré a escribir.' || E'\n\nSaludos cordiales,\n'
              else 'If you do not want more emails from me, reply "no, thank you" and I will not write again.' || E'\n\nRegards,\n' end
         || sender_name || E'\nSBM Partners\n' || mailbox || E'\nWhatsApp: ' || whatsapp || E'\n'
         || case when p_lang = 'es' then postal_address else replace(postal_address, 'México', 'Mexico') end
    from sbm.settings
$$;

create function sbm.full_text(p_email uuid) returns text language sql stable as $$
  select trim(body) || E'\n\n' || sbm.footer(lang) from sbm.emails where id = p_email
$$;

-- Everything that must be true of the text and the recipient, whatever the day.
create function sbm.blockers(p_email uuid) returns text[] language plpgsql stable as $$
declare e sbm.emails; p sbm.people; c sbm.companies; s sbm.settings; r sbm.country_rules;
        t text; b text; w int; x text; bad text; out text[] := '{}';
begin
  select * into e from sbm.emails where id = p_email;
  if e.id is null then return array['No such email.']; end if;
  select * into p from sbm.people where id = e.person_id;
  select * into c from sbm.companies where id = e.company_id;
  select * into s from sbm.settings;
  select * into r from sbm.country_rules where country = c.country;
  b := trim(e.body); t := e.subject || E'\n' || b;
  w := cardinality(regexp_split_to_array(b, '\s+'));
  if p.company_id <> c.id then out := out || 'The person is not at this company.'::text; end if;
  if c.status <> 'new' then out := out || ('The company is ' || c.status || '.'); end if;
  if p.do_not_contact then out := out || 'This person asked not to be contacted.'::text; end if;
  if p.email_status <> 'verified' then out := out || 'The address is not verified.'::text; end if;
  if split_part(p.email, '@', 1) ~ '^(info|contacto|contact|ventas|sales|hola|hello|admin|office|compras|recepcion)$' then
    out := out || 'A general inbox, not a person.'::text;
  end if;
  if public.domain_root(p.email) is distinct from public.domain_root(c.domain) then
    out := out || 'The address is on a different domain from the company website.'::text;
  end if;
  if r.country is null or not r.allowed then out := out || ('Cold email to ' || c.country || ' is not allowed.'); 
  elsif e.lang <> r.lang then out := out || ('Must be written in ' || r.lang || '.'); end if;
  x := sbm.santa_fe_overlap(c.name, c.domain, c.country, p.email);
  if x is not null then out := out || x; end if;
  if sbm.is_refused(concat_ws(' ', c.name, c.domain, c.sector, e.personal_line, e.fact)) then
    out := out || 'Furniture related.'::text;
  end if;
  if cardinality(regexp_split_to_array(trim(e.personal_line), '\s+')) > s.max_line_words then
    out := out || ('The sentence about them has more than ' || s.max_line_words || ' words.');
  end if;
  if w < s.min_words or w > s.max_words then
    out := out || (w || ' words; it must be ' || s.min_words || ' to ' || s.max_words || '.');
  end if;
  if length(trim(e.subject)) not between 3 and s.max_subject then out := out || ('Subject missing or over ' || s.max_subject || ' characters.'); end if;
  if position(coalesce(s.subject_start->>e.lang, '') in e.subject) <> 1 or e.subject like '%?%' then
    out := out || 'The subject is not in the approved form.'::text;
  end if;
  select string_agg(f, ' / ') into x from jsonb_array_elements_text(coalesce(s.fixed_text->e.lang, '[]')) f where position(f in b) = 0;
  if x is not null then out := out || ('A fixed sentence was changed or left out: ' || x); end if;
  if position(lower(p.first_name) in lower(b)) = 0 then out := out || 'Does not greet the person by first name.'::text; end if;
  if length(trim(e.personal_line)) < 20 or position(trim(e.personal_line) in b) = 0 then
    out := out || 'The personal line is missing from the body.'::text;
  end if;
  if length(trim(e.fact)) < 20 or e.fact_url !~* '^https?://' then out := out || 'No source for the personal line.'::text; end if;
  if c.source <> 'fair' and public.domain_root(e.fact_url) is distinct from public.domain_root(c.domain) then
    out := out || 'The personal line must come from the company''s own website.'::text;
  end if;
  if t ~* '(https?://|www\.|\m[a-z0-9-]+\.(com|mx|net|org)\M)' then out := out || 'Has a link.'::text; end if;
  if t ~ '(\{|\}|\[|\]|<|>|XXX)' then out := out || 'Has an unfilled placeholder.'::text; end if;
  if t ~* '\d+\s*-?\s*(min\M|minut)' or t ~* '\m(quince|veinte|treinta|fifteen|twenty|thirty)[ -]minut' then
    out := out || 'Gives the length of a call.'::text;
  end if;
  if t ~* '\m(agend|program|reserv|schedul|book)\w*\M[^.?!]{0,30}\m(llamada|reuni[oó]n|call|meeting)\M' then
    out := out || 'Pushes for a call.'::text;
  end if;
  if t ~* '(\$|\mUSD\M|\mMXN\M|\m(pesos|d[oó]lares|dollars)\M)' then out := out || 'Mentions a price.'::text; end if;
  if t ~ '\m(IA|AI)\M' or t ~* '(inteligencia artificial|artificial intelligence|chatgpt)' then out := out || 'Mentions AI.'::text; end if;
  if t ~* '(mi (padre|pap[aá])|my (father|dad))\M' then out := out || 'Mentions the family tie.'::text; end if;
  if t ~* '(following up|follow-up|dando seguimiento|(le|te) escrib[ií] (la semana|hace|antes)|my last email|mi (correo )?anterior)' or t ~* '^\s*re:' then
    out := out || 'Reads like a follow-up.'::text;
  end if;
  if s.blocked_words <> '' and replace(lower(t), lower(c.name), '') ~* s.blocked_words then out := out || 'Uses a word the playbook bans.'::text; end if;
  bad := public.past_customer_match('7928a08f-6c84-46fe-b208-56754f71bf2e', t);
  if bad is not null then out := out || ('Names a customer of Santa Fe (' || bad || ').'); end if;
  select string_agg(n::text, ', ') into bad from unnest(public.fact_numbers(t)) n
   where n <> all (s.allowed_numbers) and n <> all (public.fact_numbers(e.fact || ' ' || c.name));
  if bad is not null then out := out || ('Uses a number that is not approved: ' || bad || '.'); end if;
  return out;
end $$;

create function sbm.approve(p_email uuid) returns text[] language plpgsql as $$
declare why text[] := sbm.blockers(p_email);
begin
  update sbm.emails set status = case when cardinality(why) = 0 then 'ready' else 'held' end, held_because = why
   where id = p_email and status in ('draft', 'held', 'ready');
  return why;
end $$;

-- Reasons nothing may be sent right now.
create function sbm.send_stops(p_brief_sha text) returns text[] language plpgsql stable as $$
declare s sbm.settings; loc timestamp; out text[] := '{}';
begin
  select * into s from sbm.settings;
  loc := now() at time zone s.timezone;
  if not s.sending_enabled then out := out || 'Sending is switched off.'::text; end if;
  if s.paused then out := out || ('Paused: ' || coalesce(s.pause_reason, '')); end if;
  if exists (select 1 from public.ops_state where paused) then out := out || 'Santiago paused all sending in the phone app.'::text; end if;
  if s.brief_sha is null or p_brief_sha is distinct from s.brief_sha then
    out := out || 'The brief is not the version Santiago approved.'::text;
  end if;
  if extract(isodow from loc) > 5 then out := out || 'Weekend.'::text; end if;
  if exists (select 1 from sbm.no_send_days where day = loc::date) then out := out || 'Holiday.'::text; end if;
  if loc::time < s.send_from or loc::time >= s.send_until then
    out := out || ('Outside ' || to_char(s.send_from, 'HH24:MI') || ' to ' || to_char(s.send_until, 'HH24:MI') || ' Mexico City time.');
  end if;
  if s.last_inbox_check is null or s.last_inbox_check < now() - interval '2 hours' then
    out := out || 'The inbox has not been read in the last two hours.'::text;
  end if;
  if exists (select 1 from sbm.emails where status = 'uncertain' or (status = 'claimed' and claimed_at < now() - interval '15 minutes')) then
    out := out || 'An earlier send is unconfirmed; check Gmail Sent first.'::text;
  end if;
  if sbm.sent_on(loc::date) >= sbm.cap_today() then out := out || ('Today''s limit of ' || sbm.cap_today() || ' is reached.'); end if;
  return out;
end $$;

-- Take one email for sending. Send only when this returns the text; null means do not send it.
create function sbm.claim(p_email uuid, p_brief_sha text) returns jsonb language plpgsql as $$
declare out jsonb;
begin
  perform 1 from sbm.settings for update;
  perform 1 from sbm.emails where id = p_email and status = 'ready' for update;
  if not found or cardinality(sbm.send_stops(p_brief_sha)) > 0 then return null; end if;
  if cardinality(sbm.approve(p_email)) > 0 then return null; end if;
  update sbm.emails set status = 'claimed', claimed_at = now(), brief_sha = p_brief_sha where id = p_email;
  select jsonb_build_object('to', p.email, 'subject', e.subject, 'body', sbm.full_text(e.id)) into out
    from sbm.emails e join sbm.people p on p.id = e.person_id where e.id = p_email;
  return out;
end $$;

create function sbm.mark_sent(p_email uuid, p_message_id text, p_thread_id text, p_at timestamptz default now())
returns void language plpgsql as $$
begin
  update sbm.emails set status = 'sent', sent_at = p_at, gmail_message_id = p_message_id, gmail_thread_id = p_thread_id, error = null
   where id = p_email and status in ('claimed', 'uncertain');
  if not found then raise exception 'Email % was not claimed.', p_email; end if;
  update sbm.companies set status = 'emailed' where id = (select company_id from sbm.emails where id = p_email);
  update sbm.settings set step_since = coalesce(step_since, sbm.today());
end $$;

-- p_certain: Gmail refused it, or Gmail Sent was checked and it is not there. Otherwise it stays unconfirmed and blocks sending.
create function sbm.mark_failed(p_email uuid, p_error text, p_certain boolean) returns void language sql as $$
  update sbm.emails set status = case when p_certain then 'failed' else 'uncertain' end, error = p_error
   where id = p_email and status in ('claimed', 'uncertain')
$$;

create function sbm.file_reply(p jsonb) returns jsonb language plpgsql as $$
declare e sbm.emails; rid uuid; cat text := p->>'category'; frm text := lower(p->>'from'); n int; sent int;
begin
  select * into e from sbm.emails where gmail_thread_id = p->>'thread_id' and status = 'sent' limit 1;
  if e.id is null then
    select x.* into e from sbm.emails x join sbm.companies c on c.id = x.company_id
     where x.status = 'sent' and public.norm_domain(frm) = c.domain order by x.sent_at desc limit 1;
  end if;
  insert into sbm.replies (email_id, company_id, gmail_message_id, gmail_thread_id, from_address, category, summary, received_at)
  values (e.id, e.company_id, p->>'message_id', p->>'thread_id', frm, cat, p->>'summary', coalesce((p->>'received_at')::timestamptz, now()))
  on conflict (gmail_message_id) do nothing returning id into rid;
  if rid is null then return jsonb_build_object('filed', false, 'why', 'Already filed.'); end if;
  if e.id is not null and cat <> 'bounce' and cat <> 'out_of_office' then
    update sbm.companies set status = 'answered' where id = e.company_id;
  end if;
  if cat in ('no', 'unsubscribe', 'spam_report', 'bounce') then
    update sbm.people set do_not_contact = true, dnc_reason = cat where id = e.person_id;
  end if;
  -- Bounces: three in a week above 5 %, or any spam report, stops sending until Santiago says go.
  select count(*) into n from sbm.replies where category = 'bounce' and received_at > now() - interval '7 days';
  select count(*) into sent from sbm.emails where status = 'sent' and sent_at > now() - interval '7 days';
  if cat = 'spam_report' or (cat = 'bounce' and n >= 3 and n > sent * 0.05) then
    update sbm.settings set paused = true, pause_reason = case when cat = 'bounce'
      then n || ' of ' || sent || ' emails bounced this week.' else 'Someone reported an email as spam.' end where not paused;
  end if;
  return jsonb_build_object('filed', true, 'reply_id', rid, 'matched', e.id is not null,
                            'alert', cat not in ('bounce', 'out_of_office'), 'paused', (select paused from sbm.settings));
end $$;

-- Starts a run, moves the weekly limit up when it is safe, and says exactly what to do today.
create function sbm.start_run(p_kind text, p_brief_sha text) returns jsonb language plpgsql as $$
declare s sbm.settings; rid uuid; bounced int; sent14 int; rdy int; need int; hold boolean;
begin
  insert into sbm.runs (kind, brief_sha) values (p_kind, p_brief_sha) returning id into rid;
  if p_kind = 'inbox' then return jsonb_build_object('run_id', rid); end if;
  select * into s from sbm.settings for update;
  select count(*) into bounced from sbm.replies where category = 'bounce' and received_at > now() - interval '14 days';
  select count(*) into sent14 from sbm.emails where status = 'sent' and sent_at > now() - interval '14 days';
  hold := bounced > 1 and bounced > sent14 * 0.03;
  if s.sending_enabled and not s.paused and not hold and s.step_since is not null and sbm.today() >= s.step_since + 7
     and s.ramp_step < cardinality(s.ramp)
     and (select count(*) from sbm.emails where status = 'sent' and (sent_at at time zone s.timezone)::date >= s.step_since)
         >= 3 * s.ramp[s.ramp_step] then
    update sbm.settings set ramp_step = ramp_step + 1, step_since = sbm.today() returning * into s;
  end if;
  select count(*) into rdy from sbm.emails where status = 'ready';
  need := greatest(sbm.cap_today() - sbm.sent_on(sbm.today()) - rdy, 0);
  return jsonb_build_object('run_id', rid, 'limit_today', sbm.cap_today(), 'ready', rdy, 'write_today', need,
    'max_reveals', least(ceil(need * 1.4)::int, s.apollo_daily_max), 'apollo_reserve', s.apollo_reserve,
    'market_mix', s.market_mix, 'increase_on_hold', hold,
    'brief_ok', s.brief_sha is not null and p_brief_sha is not distinct from s.brief_sha,
    'send_stops', to_jsonb(sbm.send_stops(p_brief_sha)));
end $$;

create function sbm.finish_run(p_run uuid, p_ok boolean, p_counts jsonb, p_note text) returns void language sql as $$
  update sbm.runs set finished_at = now(), ok = p_ok, counts = coalesce(p_counts, '{}'), note = p_note where id = p_run
$$;

create function sbm.inbox_checked() returns void language sql as $$
  update sbm.settings set last_inbox_check = now()
$$;

-- The scheduled runs write only through functions like these, so that a run never waits on a confirmation nobody is there to give.
create function sbm.skip_company(p_company uuid, p_why text) returns void language sql as $$
  update sbm.companies set status = 'skipped', skip_reason = p_why where id = p_company and status = 'new'
$$;

create function sbm.add_person(p jsonb) returns uuid language sql as $$
  insert into sbm.people (company_id, first_name, last_name, title, email, email_status, apollo_id, linkedin_url)
  values ((p->>'company_id')::uuid, p->>'first_name', p->>'last_name', p->>'title', lower(p->>'email'), p->>'email_status',
          p->>'apollo_id', p->>'linkedin_url')
  returning id
$$;

-- Saves an email and checks it. With "id" it rewrites one that is not sent yet. An empty held_because means ready.
create function sbm.write_email(p jsonb) returns jsonb language plpgsql as $$
declare eid uuid := (p->>'id')::uuid;
begin
  if eid is null then
    insert into sbm.emails (company_id, person_id, lang, subject, body, personal_line, fact, fact_url)
    values ((p->>'company_id')::uuid, (p->>'person_id')::uuid, p->>'lang', p->>'subject', p->>'body', p->>'personal_line', p->>'fact', p->>'fact_url')
    returning id into eid;
  else
    update sbm.emails set subject = coalesce(p->>'subject', subject), body = coalesce(p->>'body', body),
           personal_line = coalesce(p->>'personal_line', personal_line), fact = coalesce(p->>'fact', fact), fact_url = coalesce(p->>'fact_url', fact_url)
     where id = eid and status in ('draft', 'held', 'ready');
    if not found then raise exception 'Email % cannot be changed any more.', eid; end if;
  end if;
  return jsonb_build_object('id', eid, 'held_because', to_jsonb(sbm.approve(eid)));
end $$;

create function sbm.reply_alerted(p_reply uuid) returns void language sql as $$
  update sbm.replies set alerted_at = now() where id = p_reply
$$;

create view sbm.daily with (security_invoker = true) as
  select (e.sent_at at time zone 'America/Mexico_City')::date as day, count(*) as sent,
         count(*) filter (where c.country = 'MX') as mexico,
         count(*) filter (where exists (select 1 from sbm.replies r where r.email_id = e.id and r.category = 'bounce')) as bounced,
         count(*) filter (where exists (select 1 from sbm.replies r where r.email_id = e.id
                                         and r.category not in ('bounce', 'out_of_office'))) as answered
    from sbm.emails e join sbm.companies c on c.id = e.company_id
   where e.status = 'sent' group by 1;

revoke all on all tables in schema sbm from public;
revoke all on all functions in schema sbm from public;
