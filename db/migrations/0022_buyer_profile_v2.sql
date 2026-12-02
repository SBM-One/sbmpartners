-- 0022: buyer profile v2 (2026-12-02, Santiago 02:28 UTC: "it's not like they have to fit us, it's rather like they just
-- have to buy furniture"; "yes" 02:32 UTC to the tiered draft, /mnt/project-files/growth-operation/buyer-profile-v2-draft.md).
--   * Tiers instead of limits: tier 1 corporate giants (MX, US, CA), tier 2 hotels/parks/franchises/universities/
--     distributors/mattress stores, tier 3 smaller chains. No minimum-size or MOQ filter; size only ranks.
--   * segment_tier(client, segment) orders research.
--   * Canada: canada_blockers(d) holds any email to a Canadian address that was not published by the person or company
--     (CASL implied consent); run inside target_blockers, so autopilot_approve and the send check apply it.
--   * Data (run with execute_sql): buyer_profile_set v2, UDLAP added to past_customers, email_country_rules row 'CA'.
-- Applied live 2026-12-02 ~02:50 UTC as 0022a + data. 0 open drafts held at switch-on.
-- Tier of a segment in the locked buyer profile (1 = corporate giants, swept first). Unknown = 9.
create or replace function segment_tier(p_client uuid, p_segment text) returns int language sql stable set search_path = public as $$
  select coalesce((select (profile->'segments'->p_segment->>'tier')::int from buyer_profile where client_id = p_client), 9)
$$;

-- Canada (CASL): a cold email only to an address the person or company published, or after a referral.
create or replace function canada_blockers(d outreach_drafts) returns text[] language plpgsql stable set search_path = public as $$
declare c contacts; ctry text;
begin
  if d.channel <> 'email' or d.purpose = 'reply' then return '{}'; end if;
  select * into c from contacts where id = d.contact_id;
  ctry := coalesce(c.country, (select country from companies where id = draft_company(d)));
  if ctry = 'CA' and coalesce(c.email_source, '') !~* '^\s*(published|referral)'
     and coalesce(d.research->>'referral_from', '') = '' then
    return array['Canada (CASL): we email only addresses the person or company published; this one came from '
                 || coalesce(nullif(c.email_source, ''), 'an unknown source') || '. Use LinkedIn or a call instead.'];
  end if;
  return '{}';
end $$;

create or replace function target_blockers(d outreach_drafts) returns text[] language plpgsql stable set search_path = public as $$
declare c contacts; co companies; out text[] := '{}'; pc text;
begin
  if d.channel <> 'email' then return out; end if;
  out := canada_blockers(d);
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
revoke execute on function segment_tier(uuid, text) from public, anon, authenticated;
revoke execute on function canada_blockers(outreach_drafts) from public, anon, authenticated;
revoke execute on function target_blockers(outreach_drafts) from public, anon, authenticated;

-- data
select buyer_profile_set('7928a08f-6c84-46fe-b208-56754f71bf2e', '{"version": 2, "markets": ["MX", "US", "CA"], "later_markets": ["South America", "Europe"], "segments": {"furniture_chain": {"tier": 1, "market": "MX/US/CA", "note": "furniture chains; biggest first"}, "department_store": {"tier": 1, "market": "MX/US/CA"}, "big_box": {"tier": 1, "market": "MX/US/CA"}, "club": {"tier": 1, "market": "MX/US/CA"}, "home_improvement": {"tier": 1, "market": "MX/US/CA"}, "mx_retail_chain": {"tier": 1, "market": "MX"}, "ecommerce": {"tier": 1, "market": "MX/US/CA", "note": "big online sellers of furniture"}, "us_furniture_chain": {"tier": 1, "market": "US"}, "us_national_retailer": {"tier": 1, "market": "US"}, "us_mass_retailer": {"tier": 1, "market": "US"}, "us_department_store": {"tier": 1, "market": "US"}, "us_specialty_retailer": {"tier": 1, "market": "US"}, "hotel_group": {"tier": 2, "market": "MX/US/CA", "note": "hotel chains, FF&E"}, "mx_hotel_group": {"tier": 2, "market": "MX"}, "resort": {"tier": 2, "market": "MX/US/CA", "note": "resort groups, FF&E"}, "park": {"tier": 2, "market": "MX/US/CA", "note": "theme and water parks"}, "franchise": {"tier": 2, "market": "MX/US/CA", "note": "franchise systems that furnish their units"}, "university": {"tier": 2, "market": "MX/US/CA", "note": "universities: procurement, facilities, housing"}, "distributor": {"tier": 2, "market": "MX/US/CA", "note": "furniture wholesale distributors and wholesale buyers"}, "mattress_specialist": {"tier": 2, "market": "MX/US/CA", "note": "mattress and bedroom stores (bases, bedroom sets)"}, "design_firm": {"tier": 2, "market": "MX/US/CA", "note": "hospitality FF&E and contract projects"}, "small_chain": {"tier": 3, "market": "MX/US/CA", "note": "smaller chains and single stores, only after tiers 1-2"}}, "exclude_segments": ["manufacturer", "competitor", "real_estate", "other"], "exclude_names": "\\m(fabricante|manufacturer|manufacturing|carpinter[ií]a)\\M", "buyer_titles": "(compra|comprador|purchas|procure|buyer|buying|merchan|categor|sourcing|vendor|ff ?& ?e|abasto|abastecimiento|adquisicion|suministro|supply|director(a)? (comercial|general|de operaciones)|gerente general|general manager|owner|due[nñ]|propietari|socio|founder|fundador|presidente|president|ceo|\\mcoo\\M|proyecto|project|arquitect|architect|interior|dise[nñ]o|design|mobiliario|furniture|mueble|home|hogar|facilities|servicios generales|auxiliary services|residence life|housing|inbox|published contact)", "exclude_titles": "(marketing|mercadotecnia|recursos humanos|\\mrrhh\\M|human resources|talent|reclutamiento|finanzas|finance|contab|accounting|contralor|controller|legal|jur[ií]dic|sistemas|\\mIT\\M|tecnolog|recepci|reservaci|front desk|revenue|\\mspa\\M|chef|cocina|alimentos|\\mF&B\\M|ama de llaves|housekeeping|seguridad|security|mantenimiento|maintenance)", "canada_email": "only addresses published by the person or company (email_source starting ''published'' or ''referral''); else LinkedIn/phone (CASL)"}'::jsonb, 'Who we look for (Santiago 2026-12-02: a target does not have to fit the factory''s limits; it just has to buy furniture in volume). Markets: Mexico, United States, Canada (South America and Europe later, own pipeline).
- Tier 1, swept first: the biggest corporate furniture buyers in all three countries: furniture chains, department stores, mass retail and big-box, clubs, home improvement, big online sellers. Biggest first.
- Tier 2: hotel chains and resort groups (FF&E), theme and water parks, franchise systems, universities (procurement, facilities, housing), furniture wholesale distributors and wholesale buyers, mattress and bedroom stores, hospitality design firms.
- Tier 3: smaller chains and single stores, only when tiers 1 and 2 run out.
- No size or minimum-order filter: size only ranks the list.
- The person: whoever buys furniture or home (compras, comprador, category manager, merchandising, sourcing, procurement/FF&E, university procurement or facilities); for small companies the owner or director general/comercial.
- Never: the do-not-contact list (past customers, now also UDLAP), anyone who asked us to stop, furniture makers (competitors), mall and real-estate owners, marketing/HR/finance/IT/front-desk roles.
- Canada: English; cold email only to addresses the person or company published (CASL); everyone else by LinkedIn or phone.
- No overlap: one buying organisation = one company record; a person is revealed once; max 2 people per company in 30 days, the second only after 10 business days of silence, never after the company answered.', 'Santiago', 'Santiago 2026-12-02 02:32 UTC, project chat: "yes" to the tiered profile v2 (draft buyer-profile-v2-draft.md), after his 02:28 UTC message: "it''s not like they have to fit us, it''s rather like they just have to buy furniture". Includes the Canada published-address rule and UDLAP on the do-not-contact list.') is not null as ok;
update autopilot_settings set past_customers = past_customers || array['UDLAP','Universidad de las Américas Puebla','Universidad de las Americas Puebla']
 where client_id = '7928a08f-6c84-46fe-b208-56754f71bf2e' and not ('UDLAP' = any(past_customers));
insert into email_country_rules (country, name, cold_email, law, note, confirmed_by, confirmed_at, basis, scope, reviewer, reviewed_on, review_due, legal_review)
values ('CA', 'Canada', 'allowed', 'CASL (Canada''s Anti-Spam Legislation)',
 'Cold B2B email only under implied consent: the address was conspicuously published by the person or company, with no statement refusing commercial email, and the message is about their role. Sender, postal address and a working unsubscribe in every email, honoured within 10 business days. Apollo-only addresses are not sent: LinkedIn or phone instead.',
 'Santiago Bonilla Madrid (project chat "yes" 2026-12-02 02:32 UTC)', now(),
 'CASL s.10(9)(b) implied consent for conspicuously published addresses',
 'B2B email to published work addresses of buyers at Canadian companies. Not consumers.',
 'Santiago Bonilla Madrid', current_date, date '2027-06-02', 'not_reviewed')
on conflict (country) do nothing;
