-- Checks SBM's outreach rules. Uses only made-up companies and rolls everything back; safe on a live database.
begin;
do $$
declare c uuid; p uuid; e uuid; why text[]; j jsonb; loc timestamp; sfr_before bigint; r record;
  good text := 'Estimado Prueba:

Leí en su sitio que fabrican envases de lámina para la industria de alimentos en Toluca.

Soy Santiago Madrid, de SBM Partners. Trabajamos como departamento comercial externo para fabricantes. Buscamos compradores nuevos, los contactamos y respondemos sus preguntas. Usted se dedica a la fábrica y firma los contratos.

Hoy hacemos este trabajo para Santa Fe Rústicos, fábrica de muebles en Puebla y empresa relacionada con SBM.

¿Le interesaría recibir más información? Si otra persona ve este tema, ¿me podría decir quién?';
begin
  -- Now: United States only, nothing furniture related, and what it makes must be stated
  assert not (sbm.add_company('{"name":"Zz Mexico","domain":"zzmexico.mx","country":"MX","sector":"packaging","source":"apollo"}')->>'go')::boolean, 'Mexico waits';
  assert (sbm.add_company('{"name":"Zz Foods","domain":"zzfoods.com","country":"US","sector":"sauces","source":"apollo"}')->>'go')::boolean, 'a US food maker passes';
  assert not (sbm.add_company('{"name":"Zz Nosector","domain":"zznosector.com","country":"US","source":"apollo"}')->>'go')::boolean, 'sector is required';
  for r in select * from (values ('Zz Kitchen','zzk1.com','kitchen cabinets'), ('Zz Sleep','zzk2.com','mattresses'), ('Zz Office Furniture','zzk3.com','metal parts'),
                                 ('Zz','zzkfurniture.com','metal parts'), ('Zz Shop','zzk4.com','store fixtures')) v(n, d, s) loop
    j := sbm.add_company(jsonb_build_object('name', r.n, 'domain', r.d, 'country', 'US', 'sector', r.s));
    assert not (j->>'go')::boolean and j->>'why' = 'Furniture related.', 'furniture related must be refused: ' || r.n || j::text;
  end loop;
  -- The rest runs on a Mexican company, as if Mexico had started
  update sbm.country_rules set allowed = true where country = 'MX';
  -- Finder
  j := sbm.add_company('{"name":"Zzprueba Envases","domain":"https://www.zzprueba-envases.mx/","country":"MX","sector":"metal packaging","source":"apollo"}');
  assert (j->>'go')::boolean, 'a new Mexican maker should pass: ' || j; c := (j->>'company_id')::uuid;
  assert not (sbm.add_company('{"name":"Zzprueba Envases","domain":"zzprueba-envases.mx","country":"MX","sector":"metal packaging","source":"apollo"}')->>'go')::boolean, 'no duplicates';
  assert not (sbm.add_company('{"name":"Zz Kanada","domain":"zzkanada.ca","country":"CA","sector":"metal packaging","source":"apollo"}')->>'go')::boolean, 'Canada is blocked';
  assert not (sbm.add_company('{"name":"Zz Japan","domain":"zzjapan.jp","country":"JP","sector":"metal packaging","source":"apollo"}')->>'go')::boolean, 'unchecked country is blocked';
  assert not (sbm.add_company('{"name":"Zz Madera","domain":"zzmadera.mx","country":"MX","sector":"wood furniture","source":"apollo"}')->>'go')::boolean, 'furniture makers are refused';
  -- Every company Santa Fe has emailed is refused
  for r in select co.name, coalesce(co.domain, co.website) dom, co.country from public.companies co
            where coalesce(co.domain, co.website) is not null and exists (select 1 from public.outreach_drafts d join public.contacts k on k.id = d.contact_id
                          where k.company_id = co.id and d.status = 'sent') loop
    assert sbm.santa_fe_overlap(r.name, r.dom, r.country) is not null, 'Santa Fe overlap missed: ' || r.name;
  end loop;

  insert into sbm.people (company_id, first_name, email, email_status) values (c, 'Prueba', 'prueba@zzprueba-envases.mx', 'verified') returning id into p;
  insert into sbm.emails (company_id, person_id, lang, subject, body, personal_line, fact, fact_url)
  values (c, p, 'es', 'Departamento comercial para Zzprueba', good, 'Leí en su sitio que fabrican envases de lámina para la industria de alimentos en Toluca.',
          'Fabricamos envases de lámina para la industria de alimentos en Toluca', 'https://zzprueba-envases.mx/nosotros') returning id into e;
  why := sbm.approve(e); assert why = '{}', 'the approved form should pass: ' || why::text;
  assert sbm.full_text(e) like '%no, gracias%Santiago Madrid%74325%', 'footer';

  -- The functions the runs write with
  j := sbm.add_company('{"name":"Zz Foods Two","domain":"zzfoods-two.com","country":"US","sector":"sauces","source":"apollo"}');
  j := sbm.write_email(jsonb_build_object('company_id', j->>'company_id', 'lang', 'en', 'subject', 'Commercial department for Zz Foods Two', 'body', 'Too short',
         'person_id', sbm.add_person(jsonb_build_object('company_id', j->>'company_id', 'first_name', 'Test', 'email', 'Test@zzfoods-two.com', 'email_status', 'verified')),
         'personal_line', 'x', 'fact', 'We make sauces and dressings for retail brands', 'fact_url', 'https://zzfoods-two.com/'));
  assert jsonb_array_length(j->'held_because') > 0, 'a bad text is held';
  j := sbm.write_email(jsonb_build_object('id', j->>'id', 'personal_line', 'I read on your website that you make sauces and dressings for retail brands.', 'body', 'Hello Test,

I read on your website that you make sauces and dressings for retail brands.

I am Santiago Madrid, from SBM Partners in Puebla, Mexico. We work as an outside commercial department for manufacturers. We find new buyers, contact them and answer their questions. You run the factory and sign the contracts.

We do this work today for Santa Fe Rústicos, a furniture factory and related company of SBM.

Are you interested in more information? If another person handles this, who is it?'));
  assert j->'held_because' = '[]', 'the corrected text is ready: ' || j::text;

  -- Each broken rule is caught
  for r in select * from (values
      ('Has a link',        good || ' Vea sbmpartners.net'),
      ('length of a call',  replace(good, 'Usted se dedica', 'Son 15 minutos. Usted se dedica')),
      ('Pushes for a call', replace(good, 'Usted se dedica', 'Agendemos una llamada. Usted se dedica')),
      ('price',             replace(good, 'Usted se dedica', 'Cuesta poco, en pesos. Usted se dedica')),
      ('Mentions AI',       replace(good, 'Usted se dedica', 'Usamos IA. Usted se dedica')),
      ('not approved: 450', replace(good, 'Usted se dedica', 'Vendimos 450. Usted se dedica')),
      ('follow-up',         replace(good, 'Usted se dedica', 'Le escribí hace días. Usted se dedica')),
      ('bans',              replace(good, 'Usted se dedica', 'Damos una solución. Usted se dedica')),
      ('fixed sentence',    replace(good, ' y empresa relacionada con SBM', '')),
      ('first name',        replace(good, 'Estimado Prueba', 'Estimado señor')),
      ('personal line',     replace(good, 'en Toluca', 'en León')),
      ('words; it must',    good || repeat(' palabra', 40))) v(want, body) loop
    update sbm.emails set body = r.body where id = e;
    why := sbm.blockers(e);
    assert why::text like '%' || r.want || '%', 'not caught: ' || r.want || ' got ' || why::text;
  end loop;
  update sbm.emails set body = good, fact_url = 'https://otra.mx/x' where id = e;
  assert sbm.blockers(e)::text like '%own website%', 'fact from elsewhere';
  update sbm.emails set fact_url = 'https://zzprueba-envases.mx/nosotros' where id = e;

  update sbm.emails set personal_line = 'Leí en su sitio que fabrican envases de lámina para la industria de alimentos y de bebidas en su planta de Toluca.' where id = e;
  assert sbm.blockers(e)::text like '%more than 18 words%', 'long sentence about them';
  update sbm.emails set personal_line = 'Leí en su sitio que fabrican envases de lámina para la industria de alimentos en Toluca.',
         fact = 'Fabricamos muebles y envases de lámina en Toluca' where id = e;
  assert sbm.blockers(e)::text like '%Furniture related%', 'furniture in the fact';
  update sbm.emails set fact = 'Fabricamos envases de lámina para la industria de alimentos en Toluca' where id = e;

  -- Off means off
  assert not (select sending_enabled from sbm.settings) and sbm.claim(e, 'x') is null, 'nothing goes while sending is off';
  loc := now() at time zone 'America/Mexico_City';
  update sbm.settings set sending_enabled = true, brief_sha = 'ok', last_inbox_check = now(), paused = false,
         send_from = '00:00', send_until = '23:59:59';
  delete from sbm.no_send_days;
  assert sbm.claim(e, 'edited') is null, 'an unapproved brief cannot send';
  if extract(isodow from loc) <= 5 and not exists (select 1 from public.ops_state where paused) then
    update sbm.settings set send_until = '00:00'; assert sbm.claim(e, 'ok') is null, 'outside hours';
    update sbm.settings set send_until = '23:59:59', last_inbox_check = now() - interval '3 hours'; assert sbm.claim(e, 'ok') is null, 'inbox not read';
    update sbm.settings set last_inbox_check = now();
    j := sbm.claim(e, 'ok'); assert j->>'to' = 'prueba@zzprueba-envases.mx', 'claim should work: ' || sbm.send_stops('ok')::text;
    assert sbm.claim(e, 'ok') is null, 'never twice';
    perform sbm.mark_sent(e, 'zz-m1', 'zz-t1');
    begin
      insert into sbm.emails (company_id, person_id, lang, subject, body, personal_line, fact, fact_url) values (c, p, 'es', 'x', 'x', 'x', 'x', 'x');
      raise exception 'a second email to the same company was accepted';
    exception when unique_violation then null; end;
    j := sbm.file_reply('{"message_id":"zz-r1","thread_id":"zz-t1","from":"prueba@zzprueba-envases.mx","category":"question","summary":"Pide información"}');
    assert (j->>'matched')::boolean and (j->>'alert')::boolean, 'reply is matched and alerts';
    j := sbm.file_reply('{"message_id":"zz-r2","thread_id":"zz-t1","from":"prueba@zzprueba-envases.mx","category":"spam_report"}');
    assert (j->>'paused')::boolean, 'a spam report pauses sending';
    -- Weekly increase, and the stop when emails bounce
    update sbm.settings set paused = false, ramp = '{1,2,3}', ramp_step = 1, step_since = sbm.today() - 7;
    insert into sbm.companies (id, name, domain, country, source) select gen_random_uuid(), 'zz' || g, 'zz' || g || '.zz', 'MX', 'other' from generate_series(1, 3) g;
    insert into sbm.people (company_id, first_name, email, email_status) select id, 'z', 'z@' || domain, 'verified' from sbm.companies where domain like 'zz_.zz';
    insert into sbm.emails (company_id, person_id, lang, subject, body, personal_line, fact, fact_url, status, sent_at, gmail_message_id)
      select company_id, id, 'es', 'x', 'x', 'x', 'x', 'x', 'sent', now() - interval '2 days', email from sbm.people where email like 'z@zz_.zz';
    insert into sbm.replies (gmail_message_id, category) values ('zz-b1', 'bounce'), ('zz-b2', 'bounce');
    j := sbm.start_run('morning', 'ok'); assert (j->>'limit_today')::int = 1 and (j->>'increase_on_hold')::boolean, 'bounces hold the limit';
    delete from sbm.replies where category = 'bounce';
    j := sbm.start_run('morning', 'ok'); assert (j->>'limit_today')::int = 2, 'the limit rises after a clean week';
  else
    raise notice 'weekend or paused: the claim part was not tested';
  end if;
  raise notice 'SBM outreach rules: all checks passed';
end $$;
rollback;
