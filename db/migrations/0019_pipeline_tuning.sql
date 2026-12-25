-- 0019 Pipeline tuning: more meetings from the same cap.
-- Audit 2026-12-02 ("Optimize the outreach automation pipeline" thread). Additive: no table is dropped, no rule is relaxed.
--
--  1. Referral fast lane      autopilot_referrals_open(client): every person a buyer pointed us to (wrong person,
--                             "talk to X", out-of-office "urgent matters to X") that has no first email yet.
--                             The morning run writes a referral first email for each; account_blockers already lets a
--                             draft with research.referral_from past the colleague hold (refusals still block).
--  2. Market-aware supply     autopilot_research_need(client): tomorrow's cap split by market (settings.market_mix),
--                             minus what can really go out tomorrow in that market (one first email per company,
--                             no lasting send-check reason such as unverified address or account hold; follow-ups first). The morning run researches the gap.
--  3. Mexico-first queue      autopilot_send_queue now orders: follow-ups, referral emails, then first emails
--                             interleaved by market share and fit score (instead of send date only).
--  4. Buyer-waiting alert     ops_check raises 'buyer_waiting' (urgent) when a real buyer reply has no logged answer
--                             after 24 hours; monitor_log_manual_answer() records answers Santiago sent from Gmail.
--  5. Results by segment      view outreach_results_by_segment for the daily summary and the 18 Dec review.
--  6. Second contact          (Santiago 2026-12-02: yes) a second person at a company gets a first email only after the
--                             first person's emails went unanswered for 10+ business days; at most 2 people per company
--                             in 30 days; referrals are exempt. account_blockers enforces it; autopilot_next_contacts()
--                             picks the next person.
--  7. Top-account list        (Santiago 2026-12-02: yes) autopilot_top_accounts(): up to 3 calls + 5 LinkedIn notes a day
--                             for the best accounts emailed 2+ business days ago with no answer. The phone app lists them first.
--
-- Mexico first (Santiago 2026-12-02: "let's go full in to Mexico, let's get all of them contacted"): market_mix 80/20.

alter table autopilot_settings add column if not exists market_mix jsonb not null default '{"MX": 0.8, "US": 0.2}';
comment on column autopilot_settings.market_mix is
  'Share of each day''s first emails per market (companies.country). Research and queue order aim at it; it is a target, not a cap.';

-- ---------------------------------------------------------------------------------------------------------------
-- helpers
create or replace function draft_market(d outreach_drafts) returns text language sql stable set search_path = public as $$
  select coalesce((select co.country from companies co where co.id = draft_company(d)),
                  case when draft_lang(d) = 'en' then 'US' else 'MX' end)
$$;

create or replace function autopilot_next_send_day(p_client uuid) returns date language plpgsql stable set search_path = public as $$
declare s autopilot_settings; dday date;
begin
  select * into s from autopilot_settings where client_id = p_client;
  dday := autopilot_today(p_client);
  -- the morning run (7:37) plans for today; later in the day it plans for the next send day
  if extract(hour from now() at time zone coalesce(s.timezone, 'America/Mexico_City')) >= 17 then dday := dday + 1; end if;
  while not (extract(isodow from dday)::int = any (coalesce(s.send_days, '{1,2,3,4,5}'))) loop dday := dday + 1; end loop;
  return greatest(dday, coalesce(s.sends_start_on, dday));
end $$;

create or replace function autopilot_cap_on(p_client uuid, p_day date) returns int language sql stable set search_path = public as $$
  select coalesce((select daily_cap from autopilot_ramp r where r.client_id = p_client and r.from_date <= p_day
                    order by from_date desc limit 1), 0)
$$;

create or replace function autopilot_lasting_blockers(p_draft uuid) returns text[] language sql stable set search_path = public as $$
  -- send_check reasons that will still hold tomorrow (drops time-of-day, cap, pause and one-per-company-today reasons)
  select coalesce(array_agg(r), '{}') from unnest(autopilot_send_check(p_draft)) r
   where r not like 'Outside the sending window%' and r not like 'The reply monitor has not run%'
     and r not like 'An earlier send is unconfirmed%' and r not like 'Today''s cap%'
     and r not like 'Someone at this company already got a first email today%' and r not like 'Scheduled for later%'
     and r not like 'Paused:%' and r not like 'All sending is paused%'
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- 1. referral fast lane
create or replace function autopilot_referrals_open(p_client uuid)
returns table (interaction_id uuid, received_at timestamptz, category text, company_id uuid, company_name text,
               referrer_contact_id uuid, referrer_name text, referral text, referred_email text, referred_contact_id uuid)
language sql stable set search_path = public as $$
  with r as (
    select i.id, i.occurred_at, i.metadata->>'category' cat, i.company_id, co.name coname, i.contact_id,
           nullif(trim(coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, '')), '') refname,
           i.metadata->>'referral' referral
      from interactions i
      left join companies co on co.id = i.company_id
      left join contacts c on c.id = i.contact_id
     where i.client_id = p_client and i.direction = 'inbound'
       and coalesce(i.metadata->>'referral', '') <> ''
       and i.metadata->>'category' in ('wrong_person', 'out_of_office', 'other', 'not_now')
       and coalesce(i.metadata->>'identity', '') <> 'unrelated'
       and i.occurred_at > now() - interval '21 days'
  ), e as (   -- one row per address named in the referral text
    select r.*, lower(m[1]) addr
      from r cross join lateral regexp_matches(r.referral, '([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})', 'g') m
  )
  select e.id, e.occurred_at, e.cat, e.company_id, e.coname, e.contact_id, e.refname, e.referral, e.addr, c2.id
    from e
    left join contacts c2 on email_key(c2.email) = email_key(e.addr)
   where not exists (   -- nobody at that address has a first email (any status but rejected/cancelled) or was written to
           select 1 from outreach_drafts d join contacts cx on cx.id = d.contact_id
            where email_key(cx.email) = email_key(e.addr) and d.purpose in ('first', 'follow_up', 'reply')
              and d.status not in ('rejected', 'cancelled'))
     and not exists (select 1 from interactions o join contacts cx on cx.id = o.contact_id
                      where o.direction = 'outbound' and email_key(cx.email) = email_key(e.addr))
     and coalesce(c2.do_not_contact, false) = false and c2.stopped_at is null
     and not exists (select 1 from suppressions sp where lower(sp.value) in (email_key(e.addr), lower(e.addr), split_part(lower(e.addr), '@', 2)))
   order by e.occurred_at
$$;
comment on function autopilot_referrals_open(uuid) is
  'People buyers pointed us to that have no email from us yet. Morning run: create the contact (email_source ''referral''), '
  'write the referral first email with research.referral_from = <referrer name> and research.referral_interaction = <interaction id>, then autopilot_approve.';

-- ---------------------------------------------------------------------------------------------------------------
-- 2. market-aware research need
create or replace function autopilot_research_need(p_client uuid) returns jsonb
language plpgsql stable set search_path = public as $$
declare
  s autopilot_settings; dday date; cap int; fu int; ref int; firsts int; mix jsonb; k text; share numeric;
  out jsonb := '{}'; mk jsonb; supply int; target int; total_need int := 0;
begin
  select * into s from autopilot_settings where client_id = p_client;
  dday := autopilot_next_send_day(p_client);
  cap := autopilot_cap_on(p_client, dday);
  -- follow-ups already approved, or due by that day, take their slots first
  select count(*) into fu from outreach_drafts d
   where d.client_id = p_client and d.channel = 'email' and d.purpose = 'follow_up' and d.status = 'approved' and d.send_claimed_at is null;
  select fu + count(*) into fu from autopilot_due_followups(p_client);
  select count(*) into ref from outreach_drafts d
   where d.client_id = p_client and d.channel = 'email' and d.purpose = 'first' and d.status = 'approved'
     and d.send_claimed_at is null and coalesce(d.research->>'referral_from', '') <> '';
  firsts := greatest(cap - fu - ref, 0);
  mix := coalesce(s.market_mix, '{"MX": 0.8, "US": 0.2}');
  for k, share in select key, value::numeric from jsonb_each_text(mix) loop
    target := ceil(firsts * share);
    -- sendable supply: approved, unclaimed first emails in that market, at most one per company, no account hold
    select count(distinct coalesce(draft_company(d), d.contact_id)) into supply
      from outreach_drafts d
     where d.client_id = p_client and d.channel = 'email' and d.purpose = 'first' and d.status = 'approved'
       and d.send_claimed_at is null and coalesce(d.research->>'referral_from', '') = ''
       and draft_market(d) = k
       and (d.send_after is null or (d.send_after at time zone coalesce(s.timezone, 'America/Mexico_City'))::date <= dday)
       and cardinality(autopilot_lasting_blockers(d.id)) = 0;  -- unverified, lint, holds etc. are not supply
    mk := jsonb_build_object('target', target, 'supply', supply,
                             'need', greatest(target - supply, 0) + case when target > 0 then ceil(target * 0.3)::int else 0 end);
    total_need := total_need + (mk->>'need')::int;
    out := out || jsonb_build_object(k, mk);
  end loop;
  return jsonb_build_object('for_day', dday, 'cap', cap, 'followups', fu, 'referrals', ref, 'first_slots', firsts,
                            'markets', out,
                            'reveal_budget', least(total_need, coalesce(s.apollo_daily_reveals, 40)));
end $$;
comment on function autopilot_research_need(uuid) is
  'Morning step 3. Per market: target first emails for the next send day (cap minus follow-ups and referrals, split by '
  'market_mix), sendable supply, and need (gap + 30% buffer for drafts that fail fit or lint). reveal_budget caps Apollo reveals.';

-- ---------------------------------------------------------------------------------------------------------------
-- 3. queue order: follow-ups, referrals, then markets interleaved by share and fit
create or replace view autopilot_send_queue as
 with s as (
   select a.*, (autopilot_cap_today(a.client_id) - autopilot_sent_today(a.client_id)) as slots
     from autopilot_settings a
    where a.enabled and not a.paused and not coalesce((select ops_state.paused from ops_state limit 1), false)
 ), q as (
   select d.id, d.client_id, d.contact_id, d.step, d.purpose, d.subject, d.body, c.email as to_email,
          coalesce(nullif(trim(c.first_name || ' ' || coalesce(c.last_name, '')), ''), c.email) as to_name,
          d.gmail_thread_id, d.in_reply_to, s.slots, draft_lang(d.*) as lang, draft_market(d.*) as market,
          case when d.purpose <> 'first' then 0
               when coalesce(d.research->>'referral_from', '') <> '' then 1 else 2 end as tier,
          coalesce(c.lead_score, 0) as fit, d.send_after, d.reviewed_at,
          greatest(coalesce((s.market_mix ->> draft_market(d.*))::numeric, 0.1), 0.05) as share
     from outreach_drafts d
     join s on s.client_id = d.client_id
     join contacts c on c.id = d.contact_id
    where d.status = 'approved' and d.channel = 'email' and d.send_claimed_at is null and s.slots > 0
      and cardinality(autopilot_send_check(d.id)) = 0
 ), r as (
   select q.*, row_number() over (partition by q.client_id, q.tier, q.market
                                  order by q.fit desc, q.send_after nulls first, q.reviewed_at) as mrank
     from q
 )
 select r.id, r.client_id, r.contact_id, r.step, r.purpose, r.subject, r.body, r.to_email, r.to_name, r.gmail_thread_id,
        r.in_reply_to, r.slots,
        row_number() over (partition by r.client_id
                           order by r.tier, case when r.tier = 2 then r.mrank / r.share else 0 end,
                                    r.send_after nulls first, r.reviewed_at) as n,
        r.lang, r.market
   from r;

-- ---------------------------------------------------------------------------------------------------------------
-- 4. buyer-waiting alert + logging answers sent by hand from Gmail
create or replace function buyer_replies_waiting(p_client uuid, p_hours int default 24)
returns table (interaction_id uuid, received_at timestamptz, company text, contact text, category text, summary text)
language sql stable set search_path = public as $$
  select i.id, i.occurred_at, co.name, nullif(trim(coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, '')), ''),
         i.metadata->>'category', i.metadata->>'summary'
    from interactions i
    left join companies co on co.id = i.company_id
    left join contacts c on c.id = i.contact_id
   where i.client_id = p_client and i.direction = 'inbound' and i.kind = 'reply'
     and i.metadata->>'category' in ('interested', 'question', 'wrong_person', 'other')
     and coalesce(i.metadata->>'identity', '') <> 'unrelated'
     and i.occurred_at > now() - interval '30 days'
     and i.occurred_at < now() - make_interval(hours => p_hours)
     and not exists (select 1 from interactions o
                      where o.client_id = i.client_id and o.direction = 'outbound' and o.occurred_at > i.occurred_at
                        and (o.company_id = i.company_id or o.contact_id = i.contact_id))
     and not exists (select 1 from meeting_handoffs h where h.reply_interaction_id = i.id and h.status in ('booked', 'held'))
   order by i.occurred_at
$$;

create or replace function monitor_log_manual_answer(p_gmail_message_id text, p_gmail_thread_id text, p_to text,
                                                     p_subject text, p_body text, p_sent_at timestamptz)
returns jsonb language plpgsql set search_path = public as $$
declare m record; iid uuid;
begin
  if coalesce(trim(p_gmail_message_id), '') = '' then raise exception 'The Gmail message id is required.'; end if;
  if exists (select 1 from interactions where channel = 'email' and external_id = 'gmail:' || p_gmail_message_id) then
    return jsonb_build_object('status', 'already_logged');
  end if;
  select * into m from monitor_match(p_to, p_gmail_thread_id);
  if m.client_id is null then return jsonb_build_object('status', 'unmatched'); end if;
  insert into interactions (client_id, campaign_id, company_id, contact_id, channel, direction, kind, actor, subject, body,
                            external_id, occurred_at, metadata)
  values (m.client_id, m.campaign_id, m.company_id, m.contact_id, 'email', 'outbound', 'sent', 'staff', p_subject, p_body,
          'gmail:' || p_gmail_message_id, coalesce(p_sent_at, now()),
          jsonb_build_object('gmail_message_id', p_gmail_message_id, 'gmail_thread_id', p_gmail_thread_id,
                             'purpose', 'reply', 'by', 'santiago (Gmail)', 'logged_by', 'reply-monitor'))
  on conflict (channel, external_id) do nothing
  returning id into iid;
  return jsonb_build_object('status', 'logged', 'interaction_id', iid, 'matched_by', m.matched_by);
end $$;
comment on function monitor_log_manual_answer(text, text, text, text, text, timestamptz) is
  'Reply monitor: log an email Santiago sent by hand in a buyer thread (in:sent, not already in interactions), so the '
  'buyer_waiting alert and the day summary see it.';

-- ops_check: same as 0016 plus the buyer_waiting alert (kept in step with the live definition of 2026-12-02)
create or replace function ops_check(p_client uuid) returns jsonb language plpgsql set search_path = public as $$
declare
  s   autopilot_settings;
  loc timestamp;
  wk  boolean;
  probs jsonb := '[]';
  n   int;
  p   jsonb;
  w   text;
  last_mon timestamptz := autopilot_monitor_last_run();
begin
  select * into s from autopilot_settings where client_id = p_client;
  if s.client_id is null then return '[]'; end if;
  loc := now() at time zone s.timezone;
  wk := extract(isodow from loc)::int = any (s.send_days) and loc::date >= s.sends_start_on;
  if wk and extract(hour from loc) between 9 and 20 and (last_mon is null or last_mon < now() - make_interval(mins => s.monitor_max_minutes)) then
    probs := probs || jsonb_build_object('kind', 'reply_monitor_stale', 'severity', 'urgent',
      'message', 'The reply monitor has not run since ' || coalesce(to_char(last_mon at time zone s.timezone, 'DD Mon HH24:MI'), 'ever')
                 || '. Automatic sending is held until it runs again.');
  end if;
  select count(*) into n from autopilot_unconfirmed(p_client);
  if n > 0 then
    probs := probs || jsonb_build_object('kind', 'unconfirmed_sends', 'severity', 'warning',
      'message', n || ' email(s) may or may not have gone out. Nothing more is sent until they are checked in Gmail Sent.');
  end if;
  if autopilot_sent_today(p_client) > autopilot_cap_today(p_client) then
    probs := probs || jsonb_build_object('kind', 'cap_exceeded', 'severity', 'urgent',
      'message', 'Today ' || autopilot_sent_today(p_client) || ' emails left the mailbox; the cap is ' || autopilot_cap_today(p_client) || '.');
  end if;
  select count(*) into n from outreach_drafts d
   where d.client_id = p_client and d.channel = 'email' and d.status = 'sent' and d.sent_at > now() - interval '7 days'
     and d.interaction_id is null
     and not exists (select 1 from interactions i where i.metadata->>'draft_id' = d.id::text and i.direction = 'outbound');
  if n > 0 then
    probs := probs || jsonb_build_object('kind', 'send_not_logged', 'severity', 'warning',
      'message', n || ' sent email(s) have no activity record.');
  end if;
  if wk and extract(hour from loc) >= 9 and not exists (
       select 1 from autopilot_runs r where r.client_id = p_client and draft_local_day(p_client, r.started_at) = loc::date
          and r.stage in ('research','draft','followup','guard')) then
    probs := probs || jsonb_build_object('kind', 'morning_run_missing', 'severity', 'warning',
      'message', 'The morning outreach run has not logged anything today.');
  end if;
  if wk and (extract(hour from loc) * 60 + extract(minute from loc)) >= 600 and not exists (
       select 1 from autopilot_runs r where r.client_id = p_client and draft_local_day(p_client, r.started_at) = loc::date
          and r.stage = 'send') then
    probs := probs || jsonb_build_object('kind', 'send_run_missing', 'severity', 'warning',
      'message', 'No send run has logged anything today (first one is due at 9:20).');
  end if;
  if wk and (extract(hour from loc) * 60 + extract(minute from loc)) >= 1170 and not exists (
       select 1 from autopilot_runs r where r.client_id = p_client and draft_local_day(p_client, r.started_at) = loc::date
          and r.stage = 'summary') then
    probs := probs || jsonb_build_object('kind', 'summary_missing', 'severity', 'info',
      'message', 'The end-of-day summary has not run today.');
  end if;
  select count(*) into n from autopilot_runs r
   where r.client_id = p_client and r.started_at > now() - interval '24 hours'
     and (r.ok = false or (r.finished_at is null and r.started_at < now() - interval '1 hour'));
  if n > 0 then
    probs := probs || jsonb_build_object('kind', 'run_failed', 'severity', 'warning',
      'message', n || ' scheduled run(s) in the last 24 hours failed or never finished.');
  end if;
  -- new in 0019: a buyer has been waiting more than a day for an answer
  select count(*), string_agg(coalesce(company, '?') || coalesce(' (' || contact || ')', ''), ', ')
    into n, w from buyer_replies_waiting(p_client, 24);
  if n > 0 then
    probs := probs || jsonb_build_object('kind', 'buyer_waiting', 'severity', 'urgent',
      'message', n || ' buyer repl' || case when n = 1 then 'y has' else 'ies have' end
                 || ' had no answer for more than a day: ' || w || '.');
  end if;
  for p in select * from jsonb_array_elements(probs) loop
    if not exists (select 1 from alerts a where a.client_id = p_client and a.kind = p->>'kind' and a.status <> 'resolved'
                     and draft_local_day(p_client, a.created_at) = loc::date) then
      insert into alerts (client_id, severity, kind, message, refs)
      values (p_client, (p->>'severity')::severity, p->>'kind', p->>'message', jsonb_build_object('by', 'ops_check'));
    end if;
  end loop;
  update alerts a set status = 'resolved'
   where a.client_id = p_client and a.status <> 'resolved' and a.refs->>'by' = 'ops_check'
     and a.kind not in (select x->>'kind' from jsonb_array_elements(probs) x);
  return probs;
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- 5. results by market and segment
create or replace view outreach_results_by_segment as
  with sent as (
    select d.client_id, draft_market(d) market, coalesce(co.segment, '(none)') segment, draft_company(d) company_id, d.contact_id,
           case when d.playbook_used ? 'playbook-v2' then 'v2' else 'v1' end playbook
      from outreach_drafts d left join companies co on co.id = draft_company(d)
     where d.channel = 'email' and d.purpose = 'first' and d.status = 'sent'
  ), inb as (
    select i.client_id, i.company_id, i.metadata->>'category' cat
      from interactions i where i.direction = 'inbound' and i.kind = 'reply'
  )
  select s.client_id, s.market, s.segment, s.playbook,
         count(distinct s.company_id) companies_emailed,
         count(distinct s.contact_id) people_emailed,
         count(distinct s.company_id) filter (where exists (select 1 from inb where inb.company_id = s.company_id)) companies_replied,
         count(distinct s.company_id) filter (where exists (select 1 from inb where inb.company_id = s.company_id
                                                     and inb.cat in ('interested', 'question', 'wrong_person'))) companies_positive,
         count(distinct s.company_id) filter (where exists (select 1 from meeting_handoffs h where h.company_id = s.company_id
                                                     and h.status in ('booked', 'held'))) companies_meeting
    from sent s
   group by 1, 2, 3, 4;

-- ---------------------------------------------------------------------------------------------------------------
-- 6. second contact at a company: only after a silent first person
create or replace function second_contact_blockers(d outreach_drafts) returns text[] language plpgsql stable set search_path = public as $$
declare co uuid := draft_company(d); last_first timestamptz; people int; out text[] := '{}';
begin
  if coalesce(d.purpose, 'first') <> 'first' or co is null or coalesce(d.research->>'referral_from', '') <> ''
     or coalesce((d.research->>'second_contact_ok')::boolean, false) then return out; end if;
  select max(x.sent_at), count(distinct x.contact_id) filter (where x.sent_at > now() - interval '30 days')
    into last_first, people
    from outreach_drafts x
   where x.client_id = d.client_id and x.id <> d.id and x.contact_id <> d.contact_id and x.channel = 'email'
     and coalesce(x.purpose, 'first') = 'first' and x.status = 'sent' and draft_company(x) = co;
  if last_first is null then return out; end if;
  if (now() at time zone 'America/Mexico_City')::date < autopilot_add_business_days((last_first at time zone 'America/Mexico_City')::date, 10) then
    out := array_append(out, 'Someone else at this company got a first email on ' || to_char(last_first, 'DD Mon')
                             || '; a second person is written to only after 10 business days without an answer ('
                             || to_char(autopilot_add_business_days((last_first at time zone 'America/Mexico_City')::date, 10), 'DD Mon') || ').');
  end if;
  if people >= 2 then
    out := array_append(out, 'Two people at this company were already emailed in the last 30 days.');
  end if;
  if exists (select 1 from interactions i where i.client_id = d.client_id and i.company_id = co and i.direction = 'inbound'
               and i.kind in ('reply', 'unsubscribe') and coalesce(i.metadata->>'identity', '') <> 'unrelated') then
    out := array_append(out, 'This company has answered us before; Santiago decides who we write to there next.');
  end if;
  return out;
end $$;

-- account_blockers: live definition of 2026-12-02 plus the second-contact rule
create or replace function account_blockers(d outreach_drafts) returns text[] language plpgsql stable set search_path = public as $$
declare
  s   autopilot_settings;
  c   contacts;
  co  uuid := draft_company(d);
  i   record;
  out text[] := '{}';
begin
  if d.purpose = 'reply' then return '{}'; end if;
  select * into s from autopilot_settings where client_id = d.client_id;
  select * into c from contacts where id = d.contact_id;
  if c.snoozed_until is not null and c.snoozed_until > now() then
    out := array_append(out, 'Snoozed until ' || to_char(c.snoozed_until at time zone coalesce(s.timezone, 'America/Mexico_City'), 'DD Mon YYYY')
                             || coalesce(' (' || c.snooze_reason || ')', '') || '.');
  end if;
  if co is null then return out; end if;
  select x.occurred_at into i from interactions x
   where x.client_id = d.client_id and x.company_id = co and x.direction = 'inbound'
     and (x.kind = 'unsubscribe' or x.metadata->>'category' in ('not_interested','unsubscribe'))
     and coalesce(x.metadata->>'identity', '') <> 'unrelated'
     and x.occurred_at > now() - make_interval(days => coalesce(s.refusal_cooldown_days, 180))
   order by x.occurred_at desc limit 1;
  if found then
    out := array_append(out, 'Someone at this company said no on ' || to_char(i.occurred_at, 'DD Mon YYYY')
                             || '; nobody there is contacted until ' || to_char(i.occurred_at + make_interval(days => coalesce(s.refusal_cooldown_days, 180)), 'DD Mon YYYY') || '.');
  end if;
  if coalesce(d.research->>'referral_from', '') = '' then
    select x.occurred_at into i from interactions x
     where x.client_id = d.client_id and x.company_id = co and x.direction = 'inbound' and x.kind = 'reply'
       and (x.contact_id is null or x.contact_id <> d.contact_id)
       and coalesce(x.metadata->>'identity', '') <> 'unrelated'
       and coalesce(x.metadata->>'category', '') not in ('not_interested','unsubscribe')
       and x.occurred_at > now() - make_interval(days => coalesce(s.colleague_hold_days, 30))
     order by x.occurred_at desc limit 1;
    if found then
      out := array_append(out, 'Someone else at this company replied on ' || to_char(i.occurred_at, 'DD Mon YYYY')
                               || '; Santiago decides who we write to there next.');
    end if;
  end if;
  if exists (select 1 from identity_reviews r where r.client_id = d.client_id and r.company_id = co and r.status = 'open') then
    out := array_append(out, 'A reply from this company is waiting for identity review.');
  end if;
  return out || second_contact_blockers(d);
end $$;

create or replace function autopilot_next_contacts(p_client uuid)
returns table (contact_id uuid, company_id uuid, company text, market text, name text, title text, email text, fit int, first_emailed text)
language sql stable set search_path = public as $$
  with done as (   -- companies whose first person went silent for 10+ business days
    select draft_company(x) co, max(x.sent_at) last_first,
           string_agg(distinct coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, ''), ', ') who
      from outreach_drafts x join contacts c on c.id = x.contact_id
     where x.client_id = p_client and x.channel = 'email' and coalesce(x.purpose, 'first') = 'first' and x.status = 'sent'
     group by 1
    having count(distinct x.contact_id) filter (where x.sent_at > now() - interval '30 days') < 2
       and (now() at time zone 'America/Mexico_City')::date
           >= autopilot_add_business_days((max(x.sent_at) at time zone 'America/Mexico_City')::date, 10)
  ), cand as (
    select c.id, c.company_id, co.name, co.country, trim(coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, '')) nm,
           c.title, c.email, coalesce(c.lead_score, 0) fit, done.who,
           row_number() over (partition by c.company_id order by coalesce(c.lead_score, 0) desc, c.email_source = 'apollo' desc) rk
      from contacts c join done on done.co = c.company_id join companies co on co.id = c.company_id
     where c.email is not null and c.email_status = 'valid' and not coalesce(c.do_not_contact, false) and c.stopped_at is null
       and not exists (select 1 from outreach_drafts d where d.contact_id = c.id and d.status not in ('rejected', 'cancelled'))
       and not exists (select 1 from interactions i where i.company_id = c.company_id and i.direction = 'inbound'
                         and i.kind in ('reply', 'unsubscribe'))
  )
  select id, company_id, name, country, nm, title, email, fit, who from cand where rk = 1
   order by (country = 'MX') desc, fit desc
$$;
comment on function autopilot_next_contacts(uuid) is
  'Morning run: companies whose first person got no answer for 10+ business days, with the best next person. '
  'Write a normal first email to them (do not mention the colleague), then autopilot_approve; account_blockers re-checks the rule.';

-- ---------------------------------------------------------------------------------------------------------------
-- 7. top-account calls and LinkedIn notes (by hand, in the phone app)
create or replace function autopilot_top_accounts(p_client uuid)
returns table (contact_id uuid, company_id uuid, company text, market text, name text, title text, fit int,
               first_sent date, call_number text, linkedin_url text, suggest text)
language sql stable set search_path = public as $$
  with f as (
    select distinct on (x.contact_id) x.contact_id, draft_company(x) co, x.sent_at
      from outreach_drafts x
     where x.client_id = p_client and x.channel = 'email' and coalesce(x.purpose, 'first') = 'first' and x.status = 'sent'
       and x.sent_at > now() - interval '30 days'
       and (now() at time zone 'America/Mexico_City')::date
           >= autopilot_add_business_days((x.sent_at at time zone 'America/Mexico_City')::date, 2)
     order by x.contact_id, x.sent_at
  )
  select c.id, co.id, co.name, co.country, trim(coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, '')), c.title,
         greatest(coalesce(c.lead_score, 0), coalesce(co.lead_score, 0)), (f.sent_at at time zone 'America/Mexico_City')::date,
         nullif(regexp_replace(coalesce(nullif(c.phone, ''), co.phone, ''), '[^0-9+]', '', 'g'), ''), c.linkedin_url,
         case when coalesce(c.phone, co.phone) is not null and co.country = 'MX' then 'call'
              when c.linkedin_url is not null then 'linkedin' else 'none' end
    from f join contacts c on c.id = f.contact_id join companies co on co.id = f.co
   where greatest(coalesce(c.lead_score, 0), coalesce(co.lead_score, 0)) >= 75
     and not exists (select 1 from interactions i where i.company_id = co.id and i.direction = 'inbound'
                       and i.kind in ('reply', 'unsubscribe', 'bounce'))
     and not exists (select 1 from interactions i where i.company_id = co.id and i.direction = 'outbound' and i.channel in ('call', 'linkedin'))
     and not exists (select 1 from outreach_drafts d join contacts c3 on c3.id = d.contact_id
                      where c3.company_id = co.id and d.channel in ('call', 'linkedin') and d.status not in ('rejected', 'cancelled')
                        and d.created_at > now() - interval '30 days')
     and not coalesce(c.do_not_contact, false) and c.stopped_at is null
   order by (co.country = 'MX') desc, greatest(coalesce(c.lead_score, 0), coalesce(co.lead_score, 0)) desc, f.sent_at
$$;
comment on function autopilot_top_accounts(uuid) is
  'Morning run: pick up to 3 with suggest=call (draft channel call, subject ''Llamada <call_number>'', research.top_account true) '
  'and up to 5 with a linkedin_url (channel linkedin, note <= 200 characters, research.top_account true), status pending_review. '
  'Santiago works them in the phone app, where top-account items are listed first.';

-- phone app: top-account calls and notes first (live definition of 2026-12-02, sort changed only)
create or replace function phone_queue() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me staff := phone_staff();
begin
  return coalesce((select jsonb_agg(q order by q.sort, q.created_at) from (
    select d.id, phone_kind(d) as kind, d.status::text as status, d.subject, d.body, d.step, d.purpose, d.score,
           d.grade_feedback, d.created_at, d.reviewed_at, cl.name as client,
           nullif(trim(coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, '')), '') as contact,
           c.title, co.name as company, c.email, c.linkedin_url, phone_number(d, c) as number,
           phone_blockers(d) as blockers, d.delivery, d.prepared_at, c.id as contact_id,
           (c.whatsapp_opt_in_at is not null and c.whatsapp_opt_out_at is null) as whatsapp_opt_in,
           case when d.delivery = 'prepared' then 0
                when phone_kind(d) <> 'email' and coalesce((d.research->>'top_account')::boolean, false) then 1
                when phone_kind(d) = 'email' then 3 else 2 end as sort
    from outreach_drafts d
    join contacts c on c.id = d.contact_id
    join clients cl on cl.id = d.client_id
    left join companies co on co.id = coalesce(d.company_id, c.company_id)
    where not cl.is_demo and (d.status = 'pending_review' or (d.status = 'approved' and phone_kind(d) <> 'email'))
    limit 200) q), '[]');
end $$;

update autopilot_settings set market_mix = '{"MX": 0.8, "US": 0.2}';

-- Drafts approved before this rule keep their approval (Santiago approved the US wave-2 pairs on 2026-11-27).
update outreach_drafts set research = coalesce(research, '{}') || '{"second_contact_ok": true}'
 where status = 'approved' and channel = 'email' and coalesce(purpose, 'first') = 'first'
   and coalesce(research->>'referral_from', '') = '';
-- Alyery Rojas was named in Israel Ramírez's out-of-office (Walmart México, 2026-12-01): a referral, not a second contact.
update outreach_drafts d set research = coalesce(d.research, '{}') || '{"referral_from": "Israel Ramírez"}'
  from contacts c
 where c.id = d.contact_id and lower(c.email) = 'alyery.ischuan.rojas@walmart.com'
   and d.status in ('approved', 'pending_review') and coalesce(d.purpose, 'first') = 'first';
