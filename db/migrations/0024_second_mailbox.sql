-- 0024_second_mailbox: santiago@sbmpartners.com.mx as a second sender (Santiago 2026-12-08).
-- Same database, queue rules and checks as .net; its own cap (mailbox_ramp), own monitor freshness,
-- own unconfirmed-send gate and own bounce guard that pauses only that inbox.
-- A first email goes from .mx only when the draft carries mailbox_id = the .mx mailbox (the morning run assigns it).
-- Replies/follow-ups go from the mailbox that sent the contact's last email.

insert into mailboxes (address, display_name, daily_cap, send_from_hour, send_until_hour, timezone, min_gap_minutes)
values ('santiago@sbmpartners.net', 'Santiago Bonilla Madrid, SBM Partners', 35, 9, 14, 'America/Mexico_City', 1),
       ('santiago@sbmpartners.com.mx', 'Santiago Bonilla Madrid, SBM Partners', 5, 9, 14, 'America/Mexico_City', 1);

create table if not exists mailbox_ramp (
  mailbox_id uuid not null references mailboxes(id) on delete cascade,
  from_date  date not null,
  daily_cap  int  not null check (daily_cap >= 0),
  primary key (mailbox_id, from_date)
);
alter table mailbox_ramp enable row level security;

insert into mailbox_ramp (mailbox_id, from_date, daily_cap)
select m.id, v.d::date, v.c from mailboxes m,
  (values ('2026-12-08', 5), ('2026-12-15', 10), ('2026-12-22', 15), ('2026-12-29', 25), ('2027-01-05', 30)) v(d, c)
 where m.address = 'santiago@sbmpartners.com.mx';

alter table mailboxes add column if not exists pause_reason text;
alter table mailboxes add column if not exists paused_at timestamptz;
alter table monitor_runs add column if not exists mailbox text;  -- null = main (.net) reply monitor

-- Helpers -------------------------------------------------------------------------------------------
create or replace function mailbox_is_secondary(p_mb uuid) returns boolean
language sql stable set search_path to 'public' as $$
  select coalesce((select lower(m.address) <> (select lower(s.mailbox) from autopilot_settings s limit 1)
                     from mailboxes m where m.id = p_mb), false)
$$;

create or replace function mailbox_id_of(p_address text) returns uuid
language sql stable set search_path to 'public' as $$
  select id from mailboxes where lower(address) = lower(trim(p_address))
$$;

-- The mailbox that last emailed this contact (null = main/.net, also for everything sent before 0024).
create or replace function contact_mailbox(p_contact uuid) returns uuid
language sql stable set search_path to 'public' as $$
  select d.mailbox_id from outreach_drafts d
   where d.contact_id = p_contact and d.channel = 'email'
     and (d.status = 'sent' or (d.status = 'approved' and d.delivery in ('attempted','uncertain')))
   order by coalesce(d.sent_at, d.attempted_at) desc nulls last limit 1
$$;

-- The mailbox a draft goes from: first emails = their own mailbox_id; replies and follow-ups = the contact's thread mailbox.
create or replace function draft_mailbox(d outreach_drafts) returns uuid
language sql stable set search_path to 'public' as $$
  select case when draft_send_kind(d) = 'first' then d.mailbox_id
              else coalesce(d.mailbox_id, contact_mailbox(d.contact_id)) end
$$;

create or replace function draft_on_secondary(d outreach_drafts) returns boolean
language sql stable set search_path to 'public' as $$
  select mailbox_is_secondary(draft_mailbox(d))
$$;

create or replace function mailbox_cap_today(p_mb uuid) returns int
language sql stable set search_path to 'public' as $$
  select coalesce((select r.daily_cap from mailbox_ramp r
                    where r.mailbox_id = p_mb and r.from_date <= (now() at time zone 'America/Mexico_City')::date
                    order by r.from_date desc limit 1), 0)
$$;

create or replace function mailbox_sent_today_kind(p_mb uuid, p_kind text) returns int
language sql stable set search_path to 'public' as $$
  select count(*)::int from outreach_drafts d
   where d.channel = 'email' and draft_send_kind(d) = p_kind and draft_mailbox(d) = p_mb
     and (   (d.status = 'sent' and draft_local_day(d.client_id, d.sent_at) = autopilot_today(d.client_id))
          or (d.status = 'approved' and d.delivery in ('attempted','uncertain')))
$$;

create or replace function mailbox_unconfirmed(p_mb uuid) returns setof outreach_drafts
language sql stable set search_path to 'public' as $$
  select d.* from outreach_drafts d join autopilot_settings s on s.client_id = d.client_id
   where d.channel = 'email' and d.status = 'approved' and draft_mailbox(d) = p_mb
     and (d.delivery = 'uncertain'
          or (d.delivery = 'attempted' and d.attempted_at < now() - make_interval(mins => s.attempt_timeout_minutes)))
$$;

create or replace function mailbox_monitor_last_run(p_mb uuid) returns timestamptz
language sql stable set search_path to 'public' as $$
  select max(r.ran_at) from monitor_runs r join mailboxes m on lower(m.address) = lower(r.mailbox) where m.id = p_mb
$$;

create or replace function mailbox_log_monitor_run(p_mb uuid, p_checked int, p_filed int, p_sent int, p_note text default null)
returns void language sql set search_path to 'public' as $$
  insert into monitor_runs (checked, filed, sent, note, mailbox)
  select p_checked, p_filed, p_sent, p_note, m.address from mailboxes m where m.id = p_mb
$$;

create or replace function mailbox_health(p_mb uuid) returns jsonb
language sql stable set search_path to 'public' as $$
  with sent as (select count(*) filter (where d.sent_at > now() - interval '7 days'
                                          and coalesce(c.email_source = 'apollo' or c.verified_at is not null, false)) n7
                  from outreach_drafts d join contacts c on c.id = d.contact_id
                 where d.channel = 'email' and d.status = 'sent' and draft_mailbox(d) = p_mb),
  bad as (select count(*) filter (where i.kind = 'bounce' and i.occurred_at > now() - interval '7 days') b7,
                 count(*) filter (where i.kind = 'bounce' and i.occurred_at > now() - interval '1 day') b1,
                 count(*) filter (where i.metadata->>'category' = 'spam_complaint') spam
            from interactions i
           where i.direction = 'inbound' and i.occurred_at > now() - interval '30 days'
             and contact_mailbox(i.contact_id) = p_mb)
  select jsonb_build_object('mailbox', (select address from mailboxes where id = p_mb),
           'paused', (select paused from mailboxes where id = p_mb), 'pause_reason', (select pause_reason from mailboxes where id = p_mb),
           'cap_today', mailbox_cap_today(p_mb), 'first_sent_today', mailbox_sent_today_kind(p_mb, 'first'),
           'verified_sent_7d', sent.n7, 'bounces_7d', bad.b7, 'bounces_24h', bad.b1,
           'bounce_rate_7d', case when sent.n7 > 0 then round(bad.b7::numeric / sent.n7, 3) else 0 end, 'spam_30d', bad.spam)
    from sent, bad
$$;

-- Same thresholds as autopilot_guard, but pauses only this mailbox. Stricter for a new domain: any bounce rate > 5 % from 10 sends.
create or replace function mailbox_guard(p_mb uuid) returns text
language plpgsql set search_path to 'public' as $$
declare h jsonb := mailbox_health(p_mb); why text; cl uuid := (select client_id from autopilot_settings limit 1);
begin
  if (h->>'bounces_24h')::int >= 3 then why := 'Three or more addresses bounced in 24 hours.';
  elsif (h->>'verified_sent_7d')::int >= 10 and (h->>'bounce_rate_7d')::numeric > 0.05 then
    why := 'Bounce rate over 5 % this week (' || (h->>'bounces_7d') || ' of ' || (h->>'verified_sent_7d') || ').';
  elsif (h->>'spam_30d')::int > 0 then why := 'A buyer reported us as spam.';
  end if;
  if why is not null then
    update mailboxes set paused = true, pause_reason = why, paused_at = now(), updated_at = now() where id = p_mb and not paused;
    if found then
      insert into alerts (client_id, severity, kind, message, refs)
      values (cl, 'urgent', 'mailbox_paused', (h->>'mailbox') || ' paused: ' || why, h);
    end if;
  end if;
  return why;
end $$;

create or replace function mailbox_resume(p_mb uuid, p_by text) returns jsonb
language sql set search_path to 'public' as $$
  update mailboxes set paused = false, pause_reason = null, paused_at = null, updated_at = now() where id = p_mb;
  select mailbox_health(p_mb);
$$;

-- Main (.net) counters, gates and health now leave out what goes from a secondary mailbox ------------
create or replace function autopilot_sent_today_kind(p_client uuid, p_kind text) returns integer
language sql stable set search_path to 'public' as $$
  select count(*)::int from outreach_drafts d
   where d.client_id = p_client and d.channel = 'email' and draft_send_kind(d) = p_kind and not draft_on_secondary(d)
     and (   (d.status = 'sent' and draft_local_day(p_client, d.sent_at) = autopilot_today(p_client))
          or (d.status = 'approved' and d.delivery in ('attempted','uncertain')))
$$;

create or replace function autopilot_sent_today_lang(p_client uuid, p_lang text) returns integer
language sql stable set search_path to 'public' as $$
  select count(*)::int from outreach_drafts d
   where d.client_id = p_client and d.channel = 'email' and draft_lang(d) = p_lang and not draft_on_secondary(d)
     and (   (d.status = 'sent' and draft_local_day(p_client, d.sent_at) = autopilot_today(p_client))
          or (d.status = 'approved' and d.delivery in ('attempted','uncertain')))
$$;

create or replace function autopilot_sent_today(p_client uuid) returns integer
language sql stable set search_path to 'public' as $$
  select (select count(*) from interactions i
           where i.client_id = p_client and i.channel = 'email' and i.direction = 'outbound' and i.kind = 'sent'
             and draft_local_day(p_client, i.occurred_at) = autopilot_today(p_client)
             and not exists (select 1 from outreach_drafts x where x.id::text = i.metadata->>'draft_id' and draft_on_secondary(x)))::int
       + (select count(*) from outreach_drafts d
           where d.client_id = p_client and d.channel = 'email' and d.status = 'approved'
             and d.delivery in ('attempted','uncertain') and not draft_on_secondary(d))::int
$$;

create or replace function autopilot_unconfirmed(p_client uuid) returns setof outreach_drafts
language sql stable set search_path to 'public' as $$
  select d.* from outreach_drafts d join autopilot_settings s on s.client_id = d.client_id
   where d.client_id = p_client and d.channel = 'email' and d.status = 'approved' and not draft_on_secondary(d)
     and (d.delivery = 'uncertain'
          or (d.delivery = 'attempted' and d.attempted_at < now() - make_interval(mins => s.attempt_timeout_minutes)))
$$;

create or replace function autopilot_monitor_last_run() returns timestamptz
language sql stable set search_path to 'public' as $$
  select max(ran_at) from monitor_runs where mailbox is null
$$;

create or replace function autopilot_health(p_client uuid) returns jsonb
language sql stable set search_path to 'public' as $$
  with s as (select * from autopilot_settings where client_id = p_client),
  sent as (select count(*) filter (where d.sent_at > now() - interval '7 days'
                                      and coalesce(c.email_source = 'apollo' or c.verified_at is not null, false)) n7,
                  count(*) filter (where d.sent_at > now() - interval '1 day') n1
             from outreach_drafts d join contacts c on c.id = d.contact_id
            where d.client_id = p_client and d.channel = 'email' and d.status = 'sent' and not draft_on_secondary(d)),
  bad as (select count(*) filter (where i.kind = 'bounce' and i.occurred_at > now() - interval '7 days' and v.verified) b7,
                 count(*) filter (where i.kind = 'bounce' and i.occurred_at > now() - interval '1 day' and v.verified) b1,
                 count(*) filter (where i.kind = 'bounce' and i.occurred_at > now() - interval '7 days' and not v.verified) u7,
                 count(*) filter (where i.metadata->>'category' = 'spam_complaint' and i.occurred_at > now() - interval '30 days') spam,
                 count(*) filter (where i.kind = 'unsubscribe' or i.metadata->>'category' = 'unsubscribe') unsub7
            from interactions i
            left join lateral (select coalesce(c.email_source = 'apollo' or c.verified_at is not null, false) as verified
                                 from contacts c where c.id = i.contact_id) v on true
           where i.client_id = p_client and i.direction = 'inbound' and i.occurred_at > now() - interval '30 days'
             and not mailbox_is_secondary(contact_mailbox(i.contact_id))),
  usent as (select count(*) n7 from outreach_drafts d join contacts c on c.id = d.contact_id
             where d.client_id = p_client and d.channel = 'email' and d.status = 'sent' and d.sent_at > now() - interval '7 days'
               and not coalesce(c.email_source = 'apollo' or c.verified_at is not null, false) and not draft_on_secondary(d))
  select jsonb_build_object(
    'paused', (select paused from s), 'pause_reason', (select pause_reason from s),
    'cap_today', autopilot_cap_today(p_client), 'sent_today', autopilot_sent_today(p_client),
    'verified_sent_7d', sent.n7, 'sent_24h', sent.n1, 'bounces_7d', bad.b7, 'bounces_24h', bad.b1,
    'bounce_rate_7d', case when sent.n7 > 0 then round(bad.b7::numeric / sent.n7, 3) else 0 end,
    'unverified_sent_7d', usent.n7, 'unverified_bounces_7d', bad.u7,
    'allow_unverified', (select allow_unverified from s),
    'spam_30d', bad.spam, 'unsubscribes_30d', bad.unsub7)
  from sent, bad, usent
$$;

-- Send check: one set of rules for every mailbox; pause, monitor, unconfirmed and cap are per mailbox.
create or replace function autopilot_send_check(p_draft uuid) returns text[]
language plpgsql stable set search_path to 'public' as $$
declare
  d   outreach_drafts;
  s   autopilot_settings;
  o   ops_state;
  c   contacts;
  m   mailboxes;
  mb  uuid;
  sec boolean;
  loc timestamp;
  cap int;
  n   int;
  k   text;
  lcap int;
  out text[] := '{}';
begin
  select * into d from outreach_drafts where id = p_draft;
  if d.id is null then return array['The draft no longer exists.']; end if;
  if d.channel <> 'email' then return array['Not an email.']; end if;
  if d.status <> 'approved' then return array['Not approved (' || d.status || ').']; end if;
  if d.send_claimed_at is not null then
    return array['Already claimed at ' || d.send_claimed_at || ' (' || d.delivery || ').'];
  end if;
  select * into s from autopilot_settings where client_id = d.client_id;
  select * into o from ops_state limit 1;
  select * into c from contacts where id = d.contact_id;
  mb := draft_mailbox(d);
  sec := mailbox_is_secondary(mb);
  if sec then select * into m from mailboxes where id = mb; end if;
  k := draft_send_kind(d);
  if s.client_id is null or not s.enabled then out := array_append(out, 'Autopilot is off for this client.'); end if;
  if sec then
    if m.paused then out := array_append(out, m.address || ' is paused: ' || coalesce(m.pause_reason, 'no reason given') || '.'); end if;
  elsif s.paused then out := array_append(out, 'Paused: ' || coalesce(s.pause_reason, 'no reason given') || '.'); end if;
  if o.paused then out := array_append(out, 'All sending is paused: ' || coalesce(o.pause_reason, 'no reason given') || '.'); end if;
  if s.client_id is not null then
    loc := now() at time zone s.timezone;
    if loc::date < s.sends_start_on or not (extract(isodow from loc)::int = any (s.send_days))
       or extract(hour from loc) < s.send_from_hour or extract(hour from loc) >= s.send_until_hour then
      out := array_append(out, 'Outside the sending window.');
    end if;
    if sec then
      if coalesce(mailbox_monitor_last_run(mb) > now() - make_interval(mins => s.monitor_max_minutes), false) is not true then
        out := array_append(out, 'The ' || m.address || ' inbox has not been checked for replies in the last '
                                 || s.monitor_max_minutes || ' minutes; sending from it waits.');
      end if;
      if exists (select 1 from mailbox_unconfirmed(mb)) then
        out := array_append(out, 'An earlier send from ' || m.address || ' is unconfirmed; check its Gmail Sent first.');
      end if;
      cap := case k when 'first' then mailbox_cap_today(mb) when 'follow_up' then 0 else null end;
      if cap is not null then
        n := mailbox_sent_today_kind(mb, k);
        if n >= cap then
          out := array_append(out, case when k = 'first' then 'Today''s cap for new first emails from ' || m.address || ' is reached ('
                                        else 'No follow-ups (' end || n || ' of ' || cap || ').');
        end if;
      end if;
    else
      if not autopilot_monitor_fresh(d.client_id) then
        out := array_append(out, 'The reply monitor has not run in the last ' || s.monitor_max_minutes
                                 || ' minutes; sending waits so no reply or unsubscribe is missed.');
      end if;
      if exists (select 1 from autopilot_unconfirmed(d.client_id)) then
        out := array_append(out, 'An earlier send is unconfirmed; check Gmail Sent first (autopilot_reconcile_list).');
      end if;
      -- Santiago 2026-12-02: the ramp cap counts NEW first emails only; follow-ups have their own ceiling
      -- (followup_cap_pct of the cap); replies to buyers who wrote back are never capped.
      cap := autopilot_kind_cap_today(d.client_id, k);
      if cap is not null then
        n := autopilot_sent_today_kind(d.client_id, k);
        if n >= cap then
          out := array_append(out, case when k = 'first' then 'Today''s cap for new first emails is reached ('
                                        else 'Today''s follow-up ceiling is reached (' end || n || ' of ' || cap || ').');
        end if;
      end if;
      lcap := (s.lang_caps ->> draft_lang(d))::int;
      if lcap is not null and autopilot_sent_today_lang(d.client_id, draft_lang(d)) >= lcap then
        out := array_append(out, 'Today''s cap for ' || draft_lang(d) || ' emails is reached (' || lcap || ').');
      end if;
    end if;
    if not (s.allow_unverified or c.email_source = 'apollo' or c.verified_at is not null) then
      out := array_append(out, 'Unverified address while email to unverified addresses is off.');
    end if;
    -- One first email per company per day, across ALL mailboxes.
    if coalesce(d.purpose, 'first') = 'first' and (
         select count(*) from outreach_drafts x
          where x.client_id = d.client_id and x.id <> d.id and x.channel = 'email' and coalesce(x.purpose, 'first') = 'first'
            and draft_company(x) = draft_company(d)
            and ((x.status = 'sent' and draft_local_day(d.client_id, x.sent_at) = autopilot_today(d.client_id))
                 or (x.status = 'approved' and x.delivery in ('attempted','uncertain')))) >= s.first_touch_per_company_day then
      out := array_append(out, 'Someone at this company already got a first email today.');
    end if;
  end if;
  if d.send_after is not null and d.send_after > now() then out := array_append(out, 'Scheduled for later.'); end if;
  return out || coalesce(draft_blockers(d), '{}') || coalesce(autopilot_lint(d), '{}')
             || sales_pack_blockers(d) || account_blockers(d) || country_blockers(d);
end $$;

-- .net claim refuses drafts that go from a secondary mailbox.
create or replace function autopilot_claim(p_draft uuid) returns boolean
language plpgsql set search_path to 'public' as $$
declare cl uuid; n int; d outreach_drafts;
begin
  select * into d from outreach_drafts where id = p_draft;
  cl := d.client_id;
  if cl is null then return false; end if;
  if draft_on_secondary(d) then return false; end if;
  perform 1 from autopilot_settings where client_id = cl for update;
  perform 1 from outreach_drafts where id = p_draft for update;
  if cardinality(autopilot_send_check(p_draft)) > 0 then return false; end if;
  update outreach_drafts set send_claimed_at = now(), attempted_at = now(), delivery = 'attempted', send_error = null
   where id = p_draft and status = 'approved' and send_claimed_at is null;
  get diagnostics n = row_count;
  return n = 1;
end $$;

-- Secondary-mailbox claim: only drafts that go from p_mb.
create or replace function mailbox_claim(p_draft uuid, p_mb uuid) returns boolean
language plpgsql set search_path to 'public' as $$
declare cl uuid; n int; d outreach_drafts;
begin
  select * into d from outreach_drafts where id = p_draft;
  cl := d.client_id;
  if cl is null or draft_mailbox(d) is distinct from p_mb or not mailbox_is_secondary(p_mb) then return false; end if;
  perform 1 from autopilot_settings where client_id = cl for update;
  perform 1 from outreach_drafts where id = p_draft for update;
  if cardinality(autopilot_send_check(p_draft)) > 0 then return false; end if;
  update outreach_drafts set send_claimed_at = now(), attempted_at = now(), delivery = 'attempted', send_error = null,
         mailbox_id = p_mb
   where id = p_draft and status = 'approved' and send_claimed_at is null;
  get diagnostics n = row_count;
  return n = 1;
end $$;

-- What a secondary mailbox may send now, in order: replies, referral firsts, then firsts by fit (capped).
create or replace function mailbox_send_queue(p_mb uuid)
returns table (n bigint, id uuid, contact_id uuid, purpose text, kind text, subject text, body text, to_email text,
               to_name text, gmail_thread_id text, in_reply_to text, lang text, market text)
language sql stable set search_path to 'public' as $$
  with q as (
    select d.*, c.email as to_email,
           coalesce(nullif(trim(c.first_name || ' ' || coalesce(c.last_name, '')), ''), c.email) as to_name,
           draft_send_kind(d) as kind, coalesce(c.lead_score, 0) as fit,
           case when draft_send_kind(d) = 'reply' then 0
                when coalesce(d.research ->> 'referral_from', '') <> '' then 1 else 2 end as tier
      from outreach_drafts d join contacts c on c.id = d.contact_id
     where d.status = 'approved' and d.channel = 'email' and d.send_claimed_at is null
       and draft_mailbox(d) = p_mb and mailbox_is_secondary(p_mb)
       and cardinality(autopilot_send_check(d.id)) = 0),
  r as (select q.*, row_number() over (partition by q.kind order by q.tier, q.fit desc, q.send_after nulls first, q.reviewed_at) kr from q)
  , f as (select r.* from r
            where r.kind = 'reply' or (r.kind = 'first' and r.kr <= mailbox_cap_today(p_mb) - mailbox_sent_today_kind(p_mb, 'first')))
  select row_number() over (order by f.tier, f.fit desc, f.send_after nulls first, f.reviewed_at),
         f.id, f.contact_id, f.purpose, f.kind, f.subject, f.body, f.to_email, f.to_name, f.gmail_thread_id, f.in_reply_to,
         draft_lang(d2), draft_market(d2)
    from f join outreach_drafts d2 on d2.id = f.id
$$;

-- Answers to send: the .net monitor no longer sees answers for buyers whose thread is on a secondary mailbox.
create or replace function monitor_answers_to_send() returns jsonb
language sql stable set search_path to 'public' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'draft_id', d.id, 'gmail_thread_id', d.gmail_thread_id, 'gmail_draft_id', d.research->>'gmail_draft_id',
           'reply_to', d.research->>'reply_to', 'reply_to_gmail_message_id', i.metadata->>'gmail_message_id',
           'subject', d.subject, 'body', d.body, 'blockers', draft_blockers(d), 'approved_at', d.reviewed_at)), '[]')
    from outreach_drafts d left join interactions i on i.id = d.reply_to_interaction_id
   where d.purpose = 'reply' and d.channel = 'email' and d.status = 'approved' and not draft_on_secondary(d)
$$;

create or replace function mailbox_answers_to_send(p_mb uuid) returns jsonb
language sql stable set search_path to 'public' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'draft_id', d.id, 'gmail_thread_id', d.gmail_thread_id, 'gmail_draft_id', d.research->>'gmail_draft_id',
           'reply_to', d.research->>'reply_to', 'reply_to_gmail_message_id', i.metadata->>'gmail_message_id',
           'subject', d.subject, 'body', d.body, 'blockers', draft_blockers(d), 'approved_at', d.reviewed_at)), '[]')
    from outreach_drafts d left join interactions i on i.id = d.reply_to_interaction_id
   where d.purpose = 'reply' and d.channel = 'email' and d.status = 'approved' and draft_mailbox(d) = p_mb
$$;

-- Handoffs (call booking) whose buyer thread lives on a mailbox; null = main.
create or replace function handoff_mailbox(p_handoff uuid) returns uuid
language sql stable set search_path to 'public' as $$
  select contact_mailbox(h.contact_id) from meeting_handoffs h where h.id = p_handoff
$$;

-- .net queue: same as before, plus: never a draft that goes from a secondary mailbox.
create or replace view autopilot_send_queue as
 WITH s AS (
         SELECT a.client_id, a.market_mix,
            autopilot_kind_cap_today(a.client_id, 'first'::text) - autopilot_sent_today_kind(a.client_id, 'first'::text) AS first_left,
            autopilot_kind_cap_today(a.client_id, 'follow_up'::text) - autopilot_sent_today_kind(a.client_id, 'follow_up'::text) AS fu_left
           FROM autopilot_settings a
          WHERE a.enabled AND NOT a.paused AND NOT COALESCE(( SELECT ops_state.paused FROM ops_state LIMIT 1), false)
        ), q AS (
         SELECT d.id, d.client_id, d.contact_id, d.step, d.purpose, d.subject, d.body,
            c.email AS to_email,
            COALESCE(NULLIF(TRIM(BOTH FROM (c.first_name || ' '::text) || COALESCE(c.last_name, ''::text)), ''::text), c.email) AS to_name,
            d.gmail_thread_id, d.in_reply_to,
            draft_lang(d.*) AS lang, draft_market(d.*) AS market, draft_send_kind(d.*) AS kind,
            s.first_left, s.fu_left,
                CASE
                    WHEN draft_send_kind(d.*) = 'reply'::text THEN 0
                    WHEN draft_send_kind(d.*) = 'first'::text AND COALESCE(d.research ->> 'referral_from'::text, ''::text) <> ''::text THEN 1
                    WHEN draft_send_kind(d.*) = 'first'::text THEN 2
                    ELSE 3
                END AS tier,
            COALESCE(c.lead_score, 0) AS fit, d.send_after, d.reviewed_at,
            GREATEST(COALESCE((s.market_mix ->> draft_market(d.*))::numeric, 0.1), 0.05) AS share
           FROM outreach_drafts d
             JOIN s ON s.client_id = d.client_id
             JOIN contacts c ON c.id = d.contact_id
          WHERE d.status = 'approved'::draft_status AND d.channel = 'email'::channel AND d.send_claimed_at IS NULL
            AND NOT draft_on_secondary(d.*)
            AND cardinality(autopilot_send_check(d.id)) = 0
        ), r AS (
         SELECT q.*, row_number() OVER (PARTITION BY q.client_id, q.tier, q.market ORDER BY q.fit DESC, q.send_after NULLS FIRST, q.reviewed_at) AS mrank
           FROM q
        ), o AS (
         SELECT r.*, row_number() OVER (PARTITION BY r.client_id ORDER BY r.tier, (
                CASE WHEN r.tier = ANY (ARRAY[2, 3]) THEN r.mrank::numeric / r.share ELSE 0::numeric END),
                r.send_after NULLS FIRST, r.reviewed_at) AS n0
           FROM r
        ), k AS (
         SELECT o.*, row_number() OVER (PARTITION BY o.client_id, o.kind ORDER BY o.n0) AS krank
           FROM o
        ), f AS (
         SELECT k.* FROM k
          WHERE k.kind = 'reply'::text OR k.kind = 'first'::text AND k.krank <= k.first_left OR k.kind = 'follow_up'::text AND k.krank <= k.fu_left
        )
 SELECT id, client_id, contact_id, step, purpose, subject, body, to_email, to_name, gmail_thread_id, in_reply_to,
    count(*) OVER (PARTITION BY client_id)::integer AS slots,
    row_number() OVER (PARTITION BY client_id ORDER BY n0) AS n,
    lang, market
   FROM f;

-- .mx scheduled runs log as stage 'mx' (added live 2026-12-08 14:46 UTC).
alter table autopilot_runs drop constraint autopilot_runs_stage_check;
alter table autopilot_runs add constraint autopilot_runs_stage_check
  check (stage = any (array['research','draft','send','followup','replies','booking','summary','guard','mx']));
