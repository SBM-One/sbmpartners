-- 0024: NEW outreach first (Santiago 2026-12-02 04:15 UTC: "everyday our main task is NEW outreach, if we get replies
-- that should just alert us"). Put live as plain SQL by the autopilot thread; recorded here so a later CREATE OR REPLACE
-- does not revert it.
--   * autopilot_send_queue: replies/other 0, referral first emails 1, first emails 2 (market mix), follow-ups 3 (last,
--     also mixed by market).
--   * autopilot_research_need: first_slots = cap - referrals; follow-ups no longer reserve slots.

create or replace view autopilot_send_queue as
 with s as (
   select a.*, (autopilot_cap_today(a.client_id) - autopilot_sent_today(a.client_id)) as slots
     from autopilot_settings a
    where a.enabled and not a.paused and not coalesce((select ops_state.paused from ops_state limit 1), false)
 ), q as (
   select d.id, d.client_id, d.contact_id, d.step, d.purpose, d.subject, d.body, c.email as to_email,
          coalesce(nullif(trim(c.first_name || ' ' || coalesce(c.last_name, '')), ''), c.email) as to_name,
          d.gmail_thread_id, d.in_reply_to, s.slots, draft_lang(d.*) as lang, draft_market(d.*) as market,
          case when d.purpose not in ('first', 'follow_up') then 0
               when d.purpose = 'first' and coalesce(d.research->>'referral_from', '') <> '' then 1
               when d.purpose = 'first' then 2
               else 3 end as tier,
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
                           order by r.tier, case when r.tier in (2, 3) then r.mrank / r.share else 0 end,
                                    r.send_after nulls first, r.reviewed_at) as n,
        r.lang, r.market
   from r;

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
  -- Santiago 2026-12-02: new outreach fills the whole cap; follow-ups only use what is left, so they no longer reserve slots.
  firsts := greatest(cap - ref, 0);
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
