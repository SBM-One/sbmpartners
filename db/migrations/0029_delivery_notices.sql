-- 0029 (2026-12-08): Gmail delivery-delay notices (Weir's 2 and 3 Dec) and a size bounce (Walmart 2 Dec) were filed as
-- buyer replies, so buyer_waiting kept telling Santiago Weir's was waiting on him. Applied live ~16:45 UTC.
--   * The old function is renamed monitor_file_email_core; monitor_file_email is now a wrapper. Mail-system notices
--     (mailer-daemon/postmaster or DSN subjects) that are delays, or are not a real address bounce, are filed as kind
--     'note', actor 'system', category delivery_delay / delivery_notice: no buyer_replied alert, no identity review,
--     never in buyer_replies_waiting. Non-delay notices raise an info alert 'delivery_notice'. Real bounces still go
--     through the core path (address marked invalid, unsent emails cancelled).
--   * Data: the 3 false replies were reclassified and their alerts (and the Weir's buyer_waiting alert) resolved.
alter function monitor_file_email(jsonb) rename to monitor_file_email_core;

create or replace function monitor_file_email(p jsonb) returns jsonb language plpgsql set search_path = public as $$
declare
  frm  text := email_key(p->>'from');
  subj text := coalesce(p->>'subject', '');
  summ text := coalesce(p->>'summary', '');
  cat  text := coalesce(nullif(p->>'category', ''), 'other');
  ext  text := 'gmail:' || (p->>'gmail_message_id');
  delay boolean;
  m record; iid uuid;
begin
  if coalesce(p->>'gmail_message_id', '') = '' then raise exception 'gmail_message_id is required'; end if;
  delay := subj ~* '(\(delay\)|delayed|delivery delay|not yet been delivered|will retry|temporar)'
        or summ ~* '(delivery delay|temporary delivery|still retrying|not a (final )?bounce)';
  if not (frm ~ '^(mailer-?daemon|postmaster)@' or subj ~* '^(delivery status notification|undeliverable|mail delivery (failed|subsystem)|returned mail)')
     or (cat = 'bounce' and not delay) then
    return monitor_file_email_core(p);
  end if;
  if exists (select 1 from interactions where channel = 'email' and external_id = ext) then
    return jsonb_build_object('status', 'duplicate');
  end if;
  select * into m from monitor_match(null, p->>'gmail_thread_id');
  if m.client_id is null then
    return jsonb_build_object('status', 'unmatched', 'why', 'mail-system notice for a thread we did not start');
  end if;
  insert into interactions (client_id, campaign_id, company_id, contact_id, channel, direction, kind, actor,
                            subject, body, external_id, occurred_at, metadata)
  values (m.client_id, m.campaign_id, m.company_id, m.contact_id, 'email', 'inbound', 'note', 'system',
          p->>'subject', left(p->>'body', 20000), ext, coalesce((p->>'received_at')::timestamptz, now()),
          jsonb_strip_nulls(jsonb_build_object('category', case when delay then 'delivery_delay' else 'delivery_notice' end,
            'summary', nullif(summ, ''), 'from', frm, 'gmail_thread_id', p->>'gmail_thread_id',
            'gmail_message_id', p->>'gmail_message_id', 'draft_id', m.draft_id, 'by', 'reply-monitor', 'identity', 'system')))
  on conflict (channel, external_id) do nothing
  returning id into iid;
  if iid is null then return jsonb_build_object('status', 'duplicate'); end if;
  if not delay then
    insert into alerts (client_id, severity, kind, message, refs)
    values (m.client_id, 'info', 'delivery_notice', 'Mail system notice (not a buyer reply): ' || coalesce(nullif(summ, ''), subj),
            jsonb_build_object('interaction_id', iid, 'contact_id', m.contact_id));
  end if;
  return jsonb_build_object('status', 'filed', 'result', case when delay then 'delivery_delay' else 'delivery_notice' end,
                            'interaction_id', iid, 'client_id', m.client_id, 'contact_id', m.contact_id);
end $$;
revoke execute on function monitor_file_email(jsonb) from public, anon, authenticated;
revoke execute on function monitor_file_email_core(jsonb) from public, anon, authenticated;
