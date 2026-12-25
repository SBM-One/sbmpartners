-- SBM Partners as its own client, with sending off.
-- Status 'paused' here only keeps Santa Fe's pause alerts from being duplicated for SBM; SBM's own switch is sbm.settings.
insert into public.clients (name, industry, status, sender_name, sender_company, postal_address)
select 'SBM Partners', 'commercial_services', 'paused', 'Santiago Madrid', 'SBM Partners',
       'Km. 13.8 Carr. Fed. Puebla-Atlixco, San Gregorio Atzompa, 74325 Chipilo de Francisco Javier Mina, Pue., México'
 where not exists (select 1 from public.clients where name = 'SBM Partners');

insert into sbm.settings (client_id, postal_address)
select id, postal_address from public.clients where name = 'SBM Partners';

insert into sbm.country_rules (country, allowed, lang, note) values
  ('MX', false, 'es', 'Mexico comes later; Santiago says when. (Work email is legal with real sender, postal address and opt-out.)'),
  ('US', true,  'en', 'CAN-SPAM: real sender, postal address and opt-out.'),
  ('CA', false, 'en', 'Canada needs consent first (CASL).'),
  ('DE', false, 'en', 'Germany needs consent first.'),
  ('ES', false, 'es', 'Spain needs consent first.'),
  ('IT', false, 'en', 'Italy needs consent first.'),
  ('NL', false, 'en', 'The Netherlands needs consent first.'),
  ('DK', false, 'en', 'Denmark needs consent first.');

-- United States holidays, because that is where the emails go. Add the Mexican ones when Mexico starts.
insert into sbm.no_send_days (day, name) values
  ('2026-12-25', 'Christmas'), ('2027-01-01', 'New Year'), ('2027-01-18', 'Martin Luther King Day'), ('2027-02-15', 'Presidents Day'),
  ('2027-05-31', 'Memorial Day'), ('2027-06-18', 'Juneteenth (observed)'), ('2027-07-05', 'Independence Day (observed)'),
  ('2027-09-06', 'Labor Day'), ('2027-11-25', 'Thanksgiving'), ('2027-11-26', 'Day after Thanksgiving'),
  ('2027-12-24', 'Christmas (observed)'), ('2027-12-31', 'New Year (observed)');

-- From /mnt/project-files/outreach/daily-brief.md. The brief is not approved here: brief_sha stays null, so nothing can be sent.
update sbm.settings set
  refused_sectors = '(furniture|mueble|cabinet|mattress|colch[oó]n|upholster|tapicer|casegoods|millwork|(store|office|shop|retail) fixtures?|seating|sofas?\M|home d[eé]cor|wood d[eé]cor|carpinter)',
  subject_start = '{"es": "Departamento comercial para ", "en": "Commercial department for "}',
  fixed_text = '{
    "es": ["Soy Santiago Madrid, de SBM Partners. Trabajamos como departamento comercial externo para fabricantes.",
           "los contactamos y respondemos sus preguntas.",
           "Hoy hacemos este trabajo para Santa Fe Rústicos, fábrica de muebles en Puebla y empresa relacionada con SBM.",
           "¿Le interesaría recibir más información? Si otra persona ve este tema, ¿me podría decir quién?"],
    "en": ["I am Santiago Madrid, from SBM Partners in Puebla, Mexico. We work as an outside commercial department for manufacturers.",
           "contact them and answer their questions.",
           "We do this work today for Santa Fe Rústicos, a furniture factory and related company of SBM.",
           "Are you interested in more information? If another person handles this, who is it?"]}',
  blocked_words = '(\m(innovador(a|es|as)?|l[ií]der(es)?|soluci[oó]n(es)?|integral(es)?|potenciar|impulsar|estrategias?|sinergias?|oportunidad [uú]nica|garantizad[oa]s?|resultados|crecer|innovative|leading|solutions?|leverage|boost|scale|growth|unlock|game-changer|guaranteed|results|opportunity|synergy|streamline|quick question|just checking in)\M|espero que se encuentre bien|i hope this finds you well|me impresion|!)';
