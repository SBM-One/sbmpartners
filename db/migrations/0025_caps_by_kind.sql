-- 0025: the daily cap counts NEW first emails only (Santiago 2026-12-02 04:17 UTC: "the cap rate should acknowledge the
-- assumption that they are all NEW"). Put live as plain SQL by the autopilot thread; recorded here (from the live
-- definitions) so a later CREATE OR REPLACE does not revert it.
--   * autopilot_settings.followup_cap_pct (default 0.5): follow-ups get their own ceiling = ceil(cap * pct).
--   * draft_send_kind(d): first | follow_up | reply. Replies to buyers who wrote back are never capped.
--   * autopilot_send_check: per-kind cap check. autopilot_send_queue: each kind filtered to what is left today;
--     slots = rows sendable now. ops_check cap_exceeded compares per kind.

alter table autopilot_settings add column if not exists followup_cap_pct numeric default 0.5;

create or replace function draft_send_kind(d outreach_drafts) returns text language sql immutable as $$
  select case when coalesce(d.purpose, 'first') = 'first' then 'first'
              when d.purpose = 'follow_up' then 'follow_up'
              else 'reply' end
$$;

create or replace function autopilot_sent_today_kind(p_client uuid, p_kind text) returns integer
language sql stable set search_path = public as $$
  select count(*)::int from outreach_drafts d
   where d.client_id = p_client and d.channel = 'email' and draft_send_kind(d) = p_kind
     and (   (d.status = 'sent' and draft_local_day(p_client, d.sent_at) = autopilot_today(p_client))
          or (d.status = 'approved' and d.delivery in ('attempted','uncertain')))
$$;

create or replace function autopilot_kind_cap_today(p_client uuid, p_kind text) returns integer
language sql stable set search_path = public as $$
  select case p_kind
           when 'first' then autopilot_cap_today(p_client)
           when 'follow_up' then ceil(autopilot_cap_today(p_client)
                                      * coalesce((select followup_cap_pct from autopilot_settings where client_id = p_client), 0.5))::int
           else null end
$$;

create or replace function autopilot_send_check(p_draft uuid) returns text[]
language plpgsql stable set search_path = public as $$
declare
  d   outreach_drafts;
  s   autopilot_settings;
  o   ops_state;
  c   contacts;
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
  if s.client_id is null or not s.enabled then out := array_append(out, 'Autopilot is off for this client.'); end if;
  if s.paused then out := array_append(out, 'Paused: ' || coalesce(s.pause_reason, 'no reason given') || '.'); end if;
  if o.paused then out := array_append(out, 'All sending is paused: ' || coalesce(o.pause_reason, 'no reason given') || '.'); end if;
  if s.client_id is not null then
    loc := now() at time zone s.timezone;
    if loc::date < s.sends_start_on or not (extract(isodow from loc)::int = any (s.send_days))
       or extract(hour from loc) < s.send_from_hour or extract(hour from loc) >= s.send_until_hour then
      out := array_append(out, 'Outside the sending window.');
    end if;
    if not autopilot_monitor_fresh(d.client_id) then
      out := array_append(out, 'The reply monitor has not run in the last ' || s.monitor_max_minutes
                               || ' minutes; sending waits so no reply or unsubscribe is missed.');
    end if;
    if exists (select 1 from autopilot_unconfirmed(d.client_id)) then
      out := array_append(out, 'An earlier send is unconfirmed; check Gmail Sent first (autopilot_reconcile_list).');
    end if;
    -- Santiago 2026-12-02: the ramp cap counts NEW first emails only; follow-ups have their own ceiling
    -- (followup_cap_pct of the cap); replies to buyers who wrote back are never capped.
    k := draft_send_kind(d);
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
    if not (s.allow_unverified or c.email_source = 'apollo' or c.verified_at is not null) then
      out := array_append(out, 'Unverified address while email to unverified addresses is off.');
    end if;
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

create or replace view autopilot_send_queue as
 with s as (
   select a.client_id, a.market_mix,
          autopilot_kind_cap_today(a.client_id, 'first') - autopilot_sent_today_kind(a.client_id, 'first') as first_left,
          autopilot_kind_cap_today(a.client_id, 'follow_up') - autopilot_sent_today_kind(a.client_id, 'follow_up') as fu_left
     from autopilot_settings a
    where a.enabled and not a.paused and not coalesce((select ops_state.paused from ops_state limit 1), false)
 ), q as (
   select d.id, d.client_id, d.contact_id, d.step, d.purpose, d.subject, d.body, c.email as to_email,
          coalesce(nullif(trim(c.first_name || ' ' || coalesce(c.last_name, '')), ''), c.email) as to_name,
          d.gmail_thread_id, d.in_reply_to, draft_lang(d.*) as lang, draft_market(d.*) as market,
          draft_send_kind(d.*) as kind, s.first_left, s.fu_left,
          case when draft_send_kind(d.*) = 'reply' then 0
               when draft_send_kind(d.*) = 'first' and coalesce(d.research->>'referral_from', '') <> '' then 1
               when draft_send_kind(d.*) = 'first' then 2
               else 3 end as tier,
          coalesce(c.lead_score, 0) as fit, d.send_after, d.reviewed_at,
          greatest(coalesce((s.market_mix ->> draft_market(d.*))::numeric, 0.1), 0.05) as share
     from outreach_drafts d
     join s on s.client_id = d.client_id
     join contacts c on c.id = d.contact_id
    where d.status = 'approved' and d.channel = 'email' and d.send_claimed_at is null
      and cardinality(autopilot_send_check(d.id)) = 0
 ), r as (
   select q.*, row_number() over (partition by q.client_id, q.tier, q.market
                                  order by q.fit desc, q.send_after nulls first, q.reviewed_at) as mrank
     from q
 ), o as (
   select r.*, row_number() over (partition by r.client_id
                                  order by r.tier, case when r.tier in (2, 3) then r.mrank::numeric / r.share else 0 end,
                                           r.send_after nulls first, r.reviewed_at) as n0
     from r
 ), k as (
   select o.*, row_number() over (partition by o.client_id, o.kind order by o.n0) as krank from o
 ), f as (
   select k.* from k
    where k.kind = 'reply' or (k.kind = 'first' and k.krank <= k.first_left) or (k.kind = 'follow_up' and k.krank <= k.fu_left)
 )
 select f.id, f.client_id, f.contact_id, f.step, f.purpose, f.subject, f.body, f.to_email, f.to_name, f.gmail_thread_id,
        f.in_reply_to, (count(*) over (partition by f.client_id))::integer as slots,
        row_number() over (partition by f.client_id order by f.n0) as n,
        f.lang, f.market
   from f;

-- ops_check: cap_exceeded compares per kind (identical to the live function, md5 of body checked 2026-12-02).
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
  -- Santiago 2026-12-02: the ramp cap counts new first emails; follow-ups have their own ceiling; replies are uncapped.
  if autopilot_sent_today_kind(p_client, 'first') > autopilot_kind_cap_today(p_client, 'first')
     or autopilot_sent_today_kind(p_client, 'follow_up') > autopilot_kind_cap_today(p_client, 'follow_up') then
    probs := probs || jsonb_build_object('kind', 'cap_exceeded', 'severity', 'urgent',
      'message', 'Today ' || autopilot_sent_today_kind(p_client, 'first') || ' new first emails (cap ' || autopilot_kind_cap_today(p_client, 'first')
                 || ') and ' || autopilot_sent_today_kind(p_client, 'follow_up') || ' follow-ups (ceiling ' || autopilot_kind_cap_today(p_client, 'follow_up')
                 || ') left the mailbox.');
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
