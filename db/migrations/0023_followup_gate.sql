-- 0023: follow-up gate (2026-12-02, after Santiago asked why auto-replies would be re-messaged). Applied live ~04:25 UTC.
-- Reply monitor: set metadata.resume_on (YYYY-MM-DD) and metadata.not_buyer = true on out_of_office notes when known.
-- Why a follow-up to this contact must not go out (today). Santiago 2026-12-02: "did you read the responses from them?
-- ... many said they are out of office ... why would you re-message those?"
--   * the buyer profile and the past-customer list apply to follow-ups too;
--   * out-of-office: wait until the return date + 1 business day, or 7 days after the auto-reply when it gives no date;
--   * an auto-reply that says the inbox is not a buyer (reservations, help desk...) ends the sequence;
--   * an auto-reply that names someone else: that person gets the referral email (morning step 2b), not a follow-up.
create or replace function followup_blockers(p_client uuid, p_contact uuid) returns text[]
language plpgsql stable set search_path = public as $$
declare c contacts; co companies; o interactions; out text[] := '{}'; pc text; until_day date; summ text;
begin
  select * into c from contacts where id = p_contact;
  select * into co from companies where id = company_family(c.company_id);
  pc := past_customer_match(p_client, coalesce(co.name, '') || ' ' || coalesce(co.domain, '') || ' ' || coalesce(c.email, ''));
  if pc is not null then out := array_append(out, 'A past customer of the factory (' || pc || '): never contacted.'); end if;
  out := out || profile_blockers(p_client, coalesce(co.country, c.country), co.segment,
                                 coalesce(co.store_count, co.denue_branches), c.title, co.name);
  select * into o from interactions i
   where i.client_id = p_client and i.contact_id = p_contact and i.direction = 'inbound'
     and i.metadata->>'category' = 'out_of_office' and coalesce(i.metadata->>'identity', '') <> 'unrelated'
   order by i.occurred_at desc limit 1;
  if o.id is not null then
    summ := coalesce(o.metadata->>'summary', '');
    if coalesce(o.metadata->>'not_buyer', '') = 'true'
       or summ ~* '(not a buyer(?! referral)|reservations? (inbox|desk)|reservaciones|help ?desk|front desk|customer service|servicio al cliente|atenci[oó]n a clientes)' then
      out := array_append(out, 'Their auto-reply says this inbox is not a buyer (' || left(summ, 90) || '); no more follow-ups.');
    elsif coalesce(o.metadata->>'referral', '') <> '' then
      out := array_append(out, 'Away, and the auto-reply names ' || (o.metadata->>'referral')
                               || ': that person gets the referral email; no follow-up to the absent buyer.');
    else
      until_day := case when (o.metadata->>'resume_on') ~ '^\d{4}-\d{2}-\d{2}$'
                        then autopilot_add_business_days((o.metadata->>'resume_on')::date, 1)
                        else (o.occurred_at + interval '7 days')::date end;
      if until_day > autopilot_today(p_client) then
        out := array_append(out, 'Out of office: next follow-up from ' || to_char(until_day, 'DD Mon') || '.');
      end if;
    end if;
  end if;
  return out;
end $$;
revoke execute on function followup_blockers(uuid, uuid) from public, anon, authenticated;

create or replace function target_blockers(d outreach_drafts) returns text[] language plpgsql stable set search_path = public as $$
declare c contacts; co companies; out text[] := '{}'; pc text;
begin
  if d.channel <> 'email' then return out; end if;
  out := canada_blockers(d);
  if d.purpose = 'follow_up' then return out || followup_blockers(d.client_id, d.contact_id); end if;
  if coalesce(d.purpose, 'first') <> 'first' or coalesce(d.research->>'referral_from', '') <> '' then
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
revoke execute on function target_blockers(outreach_drafts) from public, anon, authenticated;

create or replace function autopilot_due_followups(p_client uuid) returns table (
  contact_id uuid, company_id uuid, next_step int, first_sent_on date, first_subject text, first_body text,
  last_body text, gmail_thread_id text, message_id text, to_email text, first_name text, company text)
language sql stable set search_path = public as $$
  with s as (select * from autopilot_settings where client_id = p_client),
  firsts as (
    select distinct on (d.contact_id) d.*
      from outreach_drafts d
     where d.client_id = p_client and d.channel = 'email' and d.status = 'sent' and coalesce(d.purpose, 'first') = 'first'
     order by d.contact_id, d.sent_at),
  last_sent as (
    select distinct on (d.contact_id) d.contact_id, d.step, d.body
      from outreach_drafts d
     where d.client_id = p_client and d.channel = 'email' and d.status = 'sent' and coalesce(d.purpose, 'first') in ('first','follow_up')
     order by d.contact_id, d.step desc, d.sent_at desc)
  select f.contact_id, coalesce(f.company_id, c.company_id), ls.step + 1, (f.sent_at at time zone s.timezone)::date,
         f.subject, f.body, ls.body, f.gmail_thread_id, f.message_id, c.email, c.first_name, co.name
    from firsts f
    join s on true
    join last_sent ls on ls.contact_id = f.contact_id
    join contacts c on c.id = f.contact_id
    left join companies co on co.id = coalesce(f.company_id, c.company_id)
   where ls.step < s.max_steps
     and autopilot_add_business_days((f.sent_at at time zone s.timezone)::date, s.followup_days[ls.step]) <= autopilot_today(p_client)
     and not c.do_not_contact and c.stopped_at is null and coalesce(c.email_status, '') <> 'invalid'
     and not is_suppressed(c.email)
     and (c.snoozed_until is null or c.snoozed_until <= now())
     and not exists (select 1 from interactions i where i.contact_id = f.contact_id and i.direction = 'inbound'
                       and i.kind in ('reply','bounce','unsubscribe'))
     and not exists (select 1 from meeting_handoffs h where h.contact_id = f.contact_id and h.client_id = p_client)
     and not exists (select 1 from outreach_drafts x where x.contact_id = f.contact_id and x.client_id = p_client
                       and x.channel = 'email' and x.step = ls.step + 1 and x.status <> 'rejected')
     and cardinality(followup_blockers(p_client, f.contact_id)) = 0
$$;
