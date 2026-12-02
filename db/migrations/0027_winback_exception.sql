-- 0027: win-back exception (Santiago 2026-12-02 06:06 UTC "yes", in the autopilot thread). Put live as plain SQL by the
-- autopilot thread; recorded here from the live definition. Only the two former SFR customers he named (Bernhardt,
-- Dickson; both segment 'manufacturer') skip the buyer-profile check, and only on drafts with research.winback = true.
-- Every other check (Canada, merged record, past-customer list, account rules, fact sheet) stays.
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
  -- Win-back exception, approved by Santiago 2026-12-02 06:06 UTC (cmsg_01YFAJ94C1VWdr9s52zc17kL386h4euEL844WDByQ8X7AL):
  -- only the two named former SFR customers (Bernhardt, Dickson) skip the buyer-profile check. Every other check stays.
  if c.company_id in ('04f5ac32-b099-4df0-b24e-c5a1fac2e356'::uuid, 'bef0438f-baba-4d8f-b283-f57ae956b612'::uuid)
     and coalesce((d.research->>'winback')::boolean, false) then
    return out;
  end if;
  return out || profile_blockers(d.client_id, coalesce(co.country, c.country), co.segment,
                                 coalesce(co.store_count, co.denue_branches), c.title, co.name);
end $$;
revoke execute on function target_blockers(outreach_drafts) from public, anon, authenticated;
