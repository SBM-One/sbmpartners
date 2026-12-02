# Sales email playbook (v2, 2026-12-01)

**Status: APPROVED by Santiago on 2026-12-01 (02:38 UTC).** This is the single source of truth for every sales
email SBM Partners writes: first emails, follow-ups, answers to replies, and the emails that move a buyer to a call,
samples and an order. The autopilot prompts, the reply monitor prompt and any Claude session that drafts an email
must follow it. Change it here first, then copy the changed rules into `docs/scheduled-task-prompts/` and the live
scheduled tasks.

Part 1 is the rules and templates (what agents read). Part 2 is the evidence behind each rule, with sources and how
strong each one is. Part 3 is the standing business rules that override everything.

---

## Part 1. Rules and templates

### 1.1 The ten rules

1. **Short.** First email body 50 to 90 words; follow-ups 40 to 80 words. The body is everything between the
   greeting and the ask, inclusive; the opt-out line and signature are not counted. If a fact does not help THIS buyer
   decide to answer, cut it. (Evidence: A, B. See 2.1.)
2. **One idea, one ask.** One reason to talk, one question. No lists of facts in a first email. (A.)
3. **Lead with the factory, then them.** Line 1 says who we are (Santa Fe Rústicos' commercial team, maker in Chipilo,
   Puebla, since 1993). Line 2 is one true, specific sentence about their company that shows why we wrote to them.
   (B.)
4. **At most two proof points, chosen for the buyer.** Pick from the sales pack the two facts that matter most to
   this buyer type (table 1.3). Never the whole fact sheet. No m², no 75,000 pieces, no export countries, no FSC
   in a first email unless the buyer's own material makes it relevant. (B: pitching and number-heavy copy lowers
   replies.)
5. **Cold ask = interest, not a meeting.** First email and follow-ups ask whether they are interested or who the
   right person is ("¿Le interesaría conocer la línea?"). Once the buyer has replied, switch to a specific ask with
   dates and times. (B.)
6. **Always give the "right person" exit.** End the cold ask with "or who handles this category". People help more
   than senders expect, and a referral is a good result. (A.)
7. **Name them.** Their first name in the greeting, their company in the subject. (A for names; B for company.)
8. **Plain and warm.** Plain text, simple words, short sentences, no links, no images, no attachments in cold emails,
   no tracking. Positive tone. In Spanish: usted, "Estimado/Estimada", "Saludos cordiales". No hype words
   ("innovador", "líder", "solución integral", "game-changer"), no percentages or ROI claims. (A for simple language;
   B for the rest.)
9. **One cold email per person; no automatic follow-ups** (Santiago 2026-12-02: "I said no follow ups"). Each day's
   capacity goes to NEW buyers. A second person at the same company may get their own first email under the account
   rules. Replies from buyers are answered fast (rule 10). The follow-up templates below are kept for reference only.
   (Earlier rule: three messages, then stop. Source B.)
10. **After a reply: fast, direct, and always end with the next step.** Answer what they asked in the first line,
    then what helps them decide, then one concrete next step. Every later email moves the deal one step (call,
    quote, samples, visit, first order). No closing tricks, no deadlines, no pressure. (A for speed; B for structure
    and closing.)

### 1.2 Subject lines

- 3 to 6 words, about 45 characters at most. Names their company or the category. No question marks, no numbers,
  no hype, no "Re:" on a first email (it would be misleading), no all caps.
- Good: "Muebles de madera para Liverpool", "Mobiliario de habitación para Grupo Xcaret",
  "Solid-wood furniture for Ashley", "Antonio Pando me sugirió escribirle".
- Follow-ups go in the same thread ("Re: <first subject>").

### 1.3 Which two proof points (from the sales pack only)

| Buyer | Pick from |
|---|---|
| Department store / furniture chain (MX) | private label and in-house design; already meets big-retailer requirements (barcodes, audits, CFDI); samples in 30 days, first order in 2 months |
| National retailer / e-commerce (US) | private label; meets big-retailer requirements (barcoding, audits); already exports to the U.S.; samples in 30 days |
| Hotel group / developer / designer | made to the project's design (headboards, nightstands, wardrobes, consoles, common areas); samples in 30 days; plant visits welcome |
| Rustic / Mexican-style concept | rustic solid-wood line made in Puebla; private label |

Every fact, number and wording comes from the locked fact sheet, read fresh for each batch:
`select fact_sheet('<client>')` (USE / NEVER SAY / OPEN; migration 0020, docs/fact-sheet.md). OPEN items are never
stated: say Santiago will confirm on a short call. The send check holds any draft with a number not on the sheet, an
OPEN fact or a NEVER SAY claim. The sheet changes only with Santiago's OK. The catalogue is available since
2026-12-01 (see 1.10).

### 1.4 Templates: first email

Fill the bracketed line with one true, specific fact about their company from Apollo or Supabase (a store opening,
their private-label line, a hotel opening, their role). If you have nothing specific, write a plain line about
their category ("Sé que en <Empresa> compran muebles de comedor y recámara para sus tiendas."). Never invent.

**Spanish, retailer (México)**

```text
Asunto: Muebles de madera para <Empresa>

Estimado <Nombre>:

Le escribo del equipo comercial de Santa Fe Rústicos, fabricante de muebles de madera en Chipilo, Puebla, desde 1993.

<Una frase verdadera y específica sobre ellos.> Fabricamos comedores, recámaras y muebles de sala con la marca del cliente, y ya cumplimos con lo que piden las grandes cadenas: códigos de barras, auditorías y CFDI.

¿Le interesaría conocer la línea? Si esta categoría la ve otra persona, le agradecería mucho que me indicara con quién hablar.

Si prefiere no recibir más correos míos, basta con responder "no, gracias" y no volveré a escribirle.

Saludos cordiales,
Santiago Bonilla Madrid
SBM Partners · equipo comercial de Santa Fe Rústicos
santiago@sbmpartners.net
WhatsApp: +52 222 437 4378
Carr. Fed. Puebla-Atlixco, San Gregorio Atzompa, 74325 Chipilo de Francisco Javier Mina, Pue., México
```

**Spanish, hotel group / developer**

```text
Asunto: Mobiliario de habitación para <Empresa>

Estimada <Nombre>:

Le escribo del equipo comercial de Santa Fe Rústicos, fabricante de muebles de madera en Chipilo, Puebla, desde 1993.

<Una frase verdadera y específica sobre ellos, p. ej. una apertura o renovación.> Fabricamos mobiliario de habitación a la medida, con el diseño del proyecto: cabeceras, burós, roperos y consolas. Las muestras están listas en 30 días.

¿Le interesaría ver si encaja con sus próximos proyectos? Si lo ve otra persona de su equipo, le agradecería mucho que me indicara con quién hablar.

<opt-out y firma igual que arriba>
```

**English, US retailer**

```text
Subject: Solid-wood furniture for <Company>

Hi <Name>,

I'm with the sales team at Santa Fe Rústicos, a solid-wood furniture manufacturer in Puebla, Mexico, since 1993.

<One true, specific sentence about them.> We make dining, bedroom and occasional furniture under the retailer's own label, and we already meet big-retailer requirements like barcoding and audits.

Would that be worth a look for <Company>? If someone else covers this category, I'd be grateful for a pointer.

If you'd rather not hear from me again, just reply "unsubscribe" and I won't write again.

Best regards,
Santiago Bonilla Madrid
SBM Partners · sales team for Santa Fe Rústicos
santiago@sbmpartners.net
WhatsApp: +52 222 437 4378
Carr. Fed. Puebla-Atlixco, San Gregorio Atzompa, 74325 Chipilo de Francisco Javier Mina, Pue., Mexico
```

### 1.5 Templates: follow-ups (same thread, reply to our own last email)

Follow-up 1, 3 business days later. One NEW fact from table 1.3 that was not in the first email and fits them.

```text
Buen día, <Nombre>:

Espero que se encuentre muy bien. Un dato más que puede servirle: <un hecho nuevo, p. ej. "podemos desarrollar modelos exclusivos para <Empresa> con nuestro equipo de diseño" / "enviamos armado o desarmado (KD), según lo que prefiera su centro de distribución" / "las muestras salen en 30 días y el primer pedido en dos meses">.

Si le hace sentido, con gusto se lo platico en una llamada breve cuando le acomode.
(o bien: "¿Le envío nuestro catálogo 2026?")

<opt-out y firma>
```

```text
Hi <Name>,

Hope all is well. One more thing that may matter to you: <one new fact, e.g. "we can develop exclusive designs for <Company> with our in-house design team" / "we ship knock-down or assembled, whichever your DCs prefer" / "samples are ready in 30 days and a first order in about two months">.

If it's useful, I'm happy to walk you through it on a short call whenever suits you.
(or: "Would it help if I sent our 2026 catalog?")

<opt-out and signature>
```

Follow-up 2, 7 business days after the first email. The referral question and a graceful close. This is the last
automatic email to this person.

```text
<Nombre>, no quiero insistir de más. ¿Es usted quien ve la compra de muebles de madera en <Empresa>, o hay alguien más con quien deba hablar? Si por ahora no es prioridad, lo entiendo perfectamente y no le vuelvo a escribir sobre esto.

<opt-out y firma>
```

```text
Hi <Name>, I don't want to crowd your inbox. Are you the right person for wood furniture sourcing at <Company>, or is there someone else I should talk to? If it's not a priority right now, no problem at all, and I won't follow up on this again.

<opt-out and signature>
```

### 1.6 Answering replies

**Speed.** Reply the same working hour when possible. The reply monitor drafts within the hour; Santiago approves in
the app. Interested buyers get call times automatically from the autopilot.

**Shape of every answer** (Santiago's rule, 2026-11-30, from the Ashley reply):

1. One line of thanks, using their name.
2. The direct answer to their question, in one or two sentences. If we don't know (for example U.S. warehousing),
   say so honestly and say when we will confirm. Never guess.
3. Our strengths for THEM, as 3 or 4 short bullets.
4. Terms, only from the sales pack (payment 30 % deposit / 70 % at shipment or a confirmed sight LC; export minimum
   one closed trailer with at least 20 pieces per model; samples priced per selection, paid upfront, ready in
   30 days). Leave out any term they didn't ask about if it would read as a hard sell.
5. The catalogue in their language (1.10), or what they asked for.
6. One specific next step: 2 or 3 dates and times, or the one thing we need from them.

Keep answers under 150 words before the signature. Answer every person on the thread (reply-all when they copied
colleagues).

**By type of reply**

| Reply | What we send |
|---|---|
| Interested ("let's talk") | Thanks in one line, 3 call slots inside Santiago's availability, phone/WhatsApp/video (autopilot does this). |
| Question | The 6-part shape above. |
| Asks for catalogue / presentation / project examples | Send exactly what they asked, in the same thread, to everyone copied. 3 bullets fit to them. Offer invoices as references (client names hidden) and a plant visit. Soft next step: "Una vez que lo revisen, con gusto agendamos una llamada para conocer el proyecto." Three business days later, if silent, propose 2 specific slots. Never name past customers in project examples. |
| Wrong person / referral | Same day: one-line thanks to the person who referred us. Then a new, short email to the person they named (template below). |
| Not now | Thank them, ask when it would make sense to check back, and check back then (default 60 days). |
| Not interested / unsubscribe | No reply beyond what the system does. Never argue. |
| Objection | See 1.7. |

**Referral email** (Santiago's own version, 2026-11-30; keep it about this length):

```text
Asunto: <Nombre del referente> me sugirió escribirle

Estimada <Nombre>:

<Nombre del referente> me sugirió escribirle. Somos el equipo comercial de Santa Fe Rústicos, fabricante de muebles de madera en Puebla desde 1993, y fabricamos con marca propia del cliente.

Me encantaría conocer qué buscan en muebles de madera y ver si podemos ayudar. ¿Le parece una llamada breve cuando le acomode?

<opt-out y firma>
```

```text
Subject: <Referrer's name> suggested I reach out

Hi <Name>,

<Referrer's name> suggested I get in touch. We're the sales team for Santa Fe Rústicos, a solid-wood furniture manufacturer in Puebla, Mexico, since 1993, and we make furniture under the retailer's own label.

I'd love to hear what you're looking for in wood furniture and see if we can help. Would a short call work, whenever suits you?

<opt-out and signature>
```

**Answer to a question** (pattern, from the Ashley case):

```text
Hi Zach,

Thanks for the quick reply. <Direct answer: "Santa Fe Rústicos ships from its plant in Puebla and doesn't hold U.S. inventory today; I'm confirming with the factory whether a U.S. dropship partner is possible and will come back to you by Friday.">

Why retailers work with Santa Fe Rústicos:
- Solid pine and poplar, modern and contemporary lines plus a rustic line
- Private label and in-house design
- Already meets big-retailer requirements: barcoding, audits
- Samples in 30 days, first order in about two months

Terms: 30% deposit and 70% at shipment, or a confirmed sight letter of credit. Minimum order: one closed trailer with at least 20 pieces per model.

Our 2026 catalog is attached.

Would Tuesday 8 or Wednesday 9 December at 11:00 ET work for a 20-minute call?
```

### 1.7 Objections (by email)

Method: acknowledge in one line, ask one clarifying question, give one fact from the sales pack, propose the next
step. Never argue, never discount by email, never invent.

| They say | We answer |
|---|---|
| "We already have suppliers." | That makes sense. Ask what would make a second source worth it for them (a category, a lead time, a price point). Offer samples of one model as a low-risk test. |
| "What are your prices?" | Prices depend on model, finish and volume. Ask which categories and target price points they have in mind; offer to send a quote for those models (prices come from Santiago, never from the agent). Negotiation happens on a call, not by email. |
| "Your minimum is too high." | Export minimum is one closed trailer with at least 20 pieces per model; models can be mixed. Ask their typical order and which models. Mexican minimum is a `conflict` item: say Santiago will confirm on a call. |
| "Do you have U.S. inventory / dropship?" | Honest: ships from the plant in Puebla; confirm options before promising anything. |
| "How do we know the quality?" | Defects about 1 %, claims resolved within 15 days, 90-day warranty, paid samples in 30 days, plant visits welcome, invoices as references with client names hidden. |
| "Who is SBM? You're new." | SBM Partners is Santa Fe Rústicos' commercial team; orders, contracts and invoices go directly with the factory, which has made furniture since 1993. |
| "Send me information and I'll look." | Send it, then ask one question that tells us what to send next ("¿Qué categorías les interesan más?"). |
| A soft no ("lo revisamos", "we'll see") | In Mexico this can be a polite no. Don't push. Ask one easy question about timing or the right person, then wait. |

### 1.8 From reply to order (advances, not closes)

Every email after a reply proposes the next concrete step the buyer can say yes to. Steps, in order:

1. **Call** (20 to 30 minutes): their categories, price points, volumes, timeline, delivery point, who decides,
   how they choose suppliers.
2. **Same day: written summary** of the call with the agreed next step and its date (in Mexico especially, confirm
   in writing).
3. **Catalogue and quote** for the models they chose (prices from Santiago; quote Mexican buyers in MXN).
4. **Paid samples** (priced per selection, paid upfront, not credited to the order, ready in 30 days).
5. **Plant visit** in Chipilo (optional, often decisive for hotel groups and large retailers).
6. **First order** (one closed trailer, at least 20 pieces per model; 30 % deposit / 70 % at shipment or a
   confirmed sight LC).
7. **Reorders** (30 days after the first order).

Rules: propose the highest step they can realistically agree to now; never use deadlines, "only this week" offers
or other closing tricks; send prices in writing once models are known but negotiate on the phone; keep momentum
once a buyer is engaged (answer within the day, confirm meetings in writing a week before and the day before);
avoid proposing calls between 14:00 and 16:00 Mexico City time; get a written confirmation of anything agreed.

### 1.10 Attachments: which file goes to whom

Files are in the project files folder `sales-materials/` (see its README). Attach them only in replies to buyers who
engaged, never in cold emails (first email or automatic follow-ups).

| File | Language | Send to |
|---|---|---|
| `SFR-catalogo-2026-ES-email.pdf` | Spanish (intro, index, back page "Subdirector General") | Mexican buyers |
| `SFR-catalog-2026-EN-email.pdf` | English (intro, index, back page "Deputy General Manager") | U.S. buyers |
| `SFR-presentacion-corporativa-ES-v20.pdf`, `SFR-corporate-presentation-EN-v21.pdf` | Spanish / English | **Nobody.** Both name past customers (Nebraska Furniture Mart, Rooms To Go, Furniture Source International) on slides 3, 9, 11 and 12. Not sendable until Santiago supplies clean versions. |

The `-email` versions (about 5.5 MB) fit Gmail's limit; the full-resolution originals (19 MB) do not. The catalogue
has no prices; the price list is still `missing`. When a buyer asks for a "presentación corporativa", send the
catalogue and offer a call or a plant visit instead, and tell Santiago.

How the file gets attached (Santiago's choice, 2026-12-01): **Santiago attaches it himself in Gmail.** The Gmail
connector can't attach these files from cloud sessions: it refuses paths under `/mnt/project-files`, and each call
is capped at about 4.2 MB, while the catalogues are 5.5 MB. So the answer text says the catalogue is attached, the
Gmail draft goes without the file, and the subject of the app copy starts with `[ADJUNTAR CATÁLOGO ES]` or
`[ATTACH CATALOG EN]` so he knows which PDF to add. Answers flagged this way are never sent automatically.

### 1.9 Checklist before any email goes out

- [ ] Right language (Spanish for Mexico, English for the US) and the right opt-out line; US emails carry the postal
      address.
- [ ] First email body 50 to 90 words; follow-up 40 to 80; answer under 150.
- [ ] One ask. Cold: interest or right person. After a reply: specific dates or one specific request.
- [ ] One true line about them. Their name in the greeting, their company in the subject.
- [ ] At most two proof points, all from the fact sheet's USE section, in its wording.
- [ ] No past customer named or hinted at. No prices, minimums for Mexico, freight or capacity numbers.
- [ ] No links, images or attachments in cold emails. No "Re:" on a first email.
- [ ] In replies, the catalogue in the buyer's language (ES for Mexico, EN for the U.S.); never the corporate presentation.
- [ ] No WhatsApp to anyone already emailed (or anyone at their company).

---

## Part 2. What the research says (and how strong it is)

Evidence grades: **A** = randomized experiment, published or by academic researchers. **B** = large observational
data set (vendor or consultancy): useful for direction, correlational, possible vendor bias. **C** = expert or
practitioner research and books. **D** = opinion or cultural generalisation. Our own numbers so far: 65 first emails
sent 26 to 30 November, 3 real replies (Grupo Xcaret, interested, 13 minutes after sending; Liverpool, a referral;
Ashley, a question): about 4.6 %, in line with the 3 to 4.5 % sales averages below. Too few to test variants yet.

### 2.1 Length and simplicity

- **A.** Rogers and Lasky-Fink (Harvard Kennedy School / UC Berkeley), field experiment with 7,002 school district
  leaders: a 49-word email got 4.8 % responses vs 2.7 % for the same email at 127 words (about 80 % more). 67 % of
  148 people predicted the longer one would win. A truancy letter rewritten from 10th-grade to 5th-grade reading
  level was about 40 % more effective (130,000 families). Their rules: fewer words, fewer ideas, fewer requests;
  "the more actions a message asks of readers, the less likely readers are to do any one of them." Caveat: not a
  sales context; the outcome was a survey click. Sources: HKS "Write shorter messages" (2020); Behavioral Scientist
  excerpt of *Writing for Busy Readers* (2023); Harvard Gazette interview (2023).
- **B.** Boomerang, 40 million emails (2016, replies only): 50 to 125 words was the sweet spot (about 50 % reply,
  all email, not cold); 3rd-grade reading level beat college level by 36 %; 1 to 3 questions beat none by 50 %;
  subject lines of 3 to 4 words did best; slightly positive emails beat neutral ones by 10 to 15 %.
- **B.** Gong / Outbound Squad, 28 million cold emails (2025): best reply rates at 100 words or fewer, 3 to 4
  sentences; pitching cut replies by up to 57 %; buzzwords and numbers cut opens by up to 17.9 %. Gong, executives
  (2026): C-level executives reply 30.2 % less; 50 to 100 words performs best; replies drop sharply above 100 words.
- **B, contradicting.** Gong 2021-2022 (304,174 emails): "longer" cold emails (30 to 150 words) booked more
  meetings than very short ones. Hunter, 34 million cold emails (2024): reply rates barely change with length
  (3.4 % to 4.5 % across all buckets; best 20 to 39 words). Reading: the very short "bump" email is bad, anything
  past about 150 words is worse, and the evidence clusters around 50 to 100 words. Hence rule 1.

### 2.2 Personalization

- **A.** Sahni, Wheeler and Chintagunta (Stanford / Chicago Booth), randomized field experiments with millions of
  emails at three organizations: adding the recipient's name to the subject raised opens by 20 %, sales leads by 31 %,
  and cut unsubscribes by 17 %. Personalization made people pay more attention to the rest of the message. Caveat:
  consumer and student settings, not B2B.
- **B.** Gong (30,000 prospecting emails, 250 companies): company-based personalization (news, initiatives) tripled
  reply rates for directors and above; personal details helped junior buyers more. Hunter (31 million emails, 2025):
  two personalized details 5.6 % vs none 3.6 %; manually edited emails 5.2 % vs fully automated 4.4 %. Backlinko /
  Pitchbox (12 million link-building emails, 2019): personalized body +32.7 %, personalized subject +30.5 %.
  Hence rules 3 and 7: one specific line about their company, their name, their company in the subject.

### 2.3 The ask

- **B.** Gong (304,174 emails, success = meeting booked within 10 days): in cold emails, asking about interest
  ("Are you interested in…?") beat asking for a specific time; once a deal is active, the specific ask wins
  (37 % vs 25 % for interest). Hunter's survey of decision makers: they prefer open asks ("Open to learning more?")
  over meeting requests. Santiago's own edits point the same way (softened the Xcaret call ask; "¿Le parece una
  llamada breve cuando le acomode?" to Liverpool). Hence rule 5.
- **A.** Flynn and Lake (Columbia, *Journal of Personality and Social Psychology*, 2008, six studies): people
  underestimate by up to 50 % how many others will agree to a direct request for help, because saying no feels
  awkward. Hence rule 6: asking "who handles this?" is a request most people grant. Our own sample agrees: Liverpool
  answered with a referral the same morning.

### 2.4 Follow-ups

- **B.** Hunter (31 million emails, 2025): three messages in total did best (6.8 % vs 3.3 % for one email); more
  than three averaged lower. Backlinko: one follow-up raised replies by 65.8 %. Woodpecker: 2 to 3 follow-ups
  optimal, spaced at least 2 to 3 days. Gong (304,174 follow-ups): reply rates fall with every touch (31 % of
  replies at follow-up 2 down to 14 % by follow-up 8); short "bubbling this up" follow-ups were 15 times less likely
  to book a meeting; "thoughts?" (-20 % meetings), "never heard back" (-14 %) and "following up" (-5 %) hurt;
  a personalized "hope all is well" correlated with +24 % meetings. Hence rule 9 and the follow-up templates.
- **B.** Hunter: contacting 1 to 2 people per company did better than 3 or more (5.1 % vs 3.5 %); small batches
  (21 to 50) beat big ones (6.2 % vs 2.4 % for 500+); 20 to 49 sends per mailbox per day did best. Our current
  rules (one first email per company per day, account holds, a daily cap of 28 to 40) fit this.

### 2.5 Responding to replies

- **A (audit).** Oldroyd, McElheran and Elkington, *Harvard Business Review* (2011): an audit of 2,241 U.S.
  companies found only 37 % answered a web lead within an hour (average 42 hours). In 1.25 million leads at
  42 companies, firms that answered within an hour were nearly 7 times more likely to reach a decision maker than
  those that waited one more hour, and 60 times more than those that waited 24 hours. Caveat: inbound web leads,
  not replies to cold email, but the direction is clear. Hence "reply the same working hour".
- **B.** Gartner (B2B buying research, survey): B2B buyers spend only 17 % of their buying time with suppliers;
  buying groups have 6 to 10 people; buyers who got helpful information were 2.8 times more likely to have an easy
  purchase. Hence: send exactly what they ask (catalogue, presentation, project examples) to everyone copied, and
  make it easy for them to sell us internally.

### 2.6 Objections and closing

- **C.** Neil Rackham / Huthwaite, *SPIN Selling* (35,000 sales calls over 12 years): closing techniques help in
  small sales but hurt in large ones. As reported by Charles Green, salespeople trained in closing sold small items
  slightly better (76 % vs 72 %) but large ones worse (33 % vs 42 %). Successful large-account sellers aim each
  contact at an "advance" (a concrete buyer action that moves the sale) and propose the highest realistic
  commitment instead of "asking for the order". Fewer than 10 % of calls in complex sales end in an order or a
  clear no. Caveat: decades-old data, secondhand reports. Hence 1.8.
- **B.** Gong (67,149 recorded sales meetings): top performers answered objections with a question 54.3 % of the
  time vs 31 % for average reps, paused longer, and confirmed the concern was resolved; they discussed price later
  in the call. Gong (email data): sharing price by email correlated with higher win rates, negotiating price by email
  with lower ones; won deals had about 8 emails a week vs about 2 for lost deals. Caveat: software demos,
  correlational. Hence 1.7 and the momentum rule.
- **B.** McKinsey (2019, 175 organizations, 23,000 reps): top solution sellers stand out at understanding customer
  needs and at negotiating and closing; they spend more time with customers. Indirect support for the discovery call.

### 2.7 Mexico and the U.S.

- **D (consistent across four sources).** U.S. Commercial Service (trade.gov, 2026), Cultural Atlas (2025),
  Babbel for Business (2025), Mexico News Daily (2024): business email in Mexico is more formal than in the U.S.
  and it is courteous to mirror that formality; relationships and trust come before business; third-party
  introductions help; people often avoid a direct "no" ("lo revisamos", "we'll see" can mean no); pressure and
  aggressive negotiation are seen as rude; decisions take longer and involve hierarchy; meetings get confirmed in
  writing; avoid 14:00 to 16:00 for calls; "Saludos cordiales" for senior people; quote Mexican buyers in pesos.
  Mexico News Daily says to use the title and surname until invited to use the first name; Santiago's own practice
  ("Estimada Jessica:") uses the first name with "Estimado/a", which is common in Mexican business email, so we keep
  it.
- **Law (U.S.).** FTC, *CAN-SPAM Act: A Compliance Guide for Business*: no exception for business-to-business email;
  accurate headers and subject; a valid physical postal address; a clear way to opt out by reply, honored within
  10 business days; each violating email can cost up to $53,088. The guide also requires commercial email to be
  identified as an advertisement, with leeway in how; our English emails are plainly a sales offer from a named
  company, which is how most B2B senders meet this. Confirm with a lawyer if U.S. volume grows.
- **Deliverability.** Google's sender FAQ: bulk senders (about 5,000 a day to personal Gmail) need SPF, DKIM,
  DMARC and one-click unsubscribe; spam complaints must stay under 0.3 % (aim for under 0.1 %). We are far below the
  bulk threshold, but at 28 emails a day one spam report is over 3 %, so relevance and the opt-out line matter more
  than any trick.

### 2.8 What we keep from the old emails

They got replies from Xcaret, Liverpool and Ashley, so these parts stay: leading with Santa Fe Rústicos as the maker
and SBM as its commercial team; one line about their company; private label and big-retailer requirements as the
main proof; one question at the end; the "or who handles this" exit (in the Xcaret and Ashley emails). What changes:
the fact list (m², 75,000 pieces, 150 people, export countries, FSC, KD, lead times) moves out of the first email
and into follow-ups and answers, one fact at a time; the ask changes from "15 minutos esta semana o la próxima" to an
interest question.

### 2.9 Sources (all read in full unless marked)

- Rogers & Lasky-Fink, "Write shorter messages", HKS (2020): https://www.hks.harvard.edu/sites/default/files/HKSEE/HKSEE%20PDFs/Write%20shorter%20messages.pdf
- Rogers & Lasky-Fink, "When Writing for Busy Readers, Less Is More", Behavioral Scientist (2023): https://behavioralscientist.org/when-writing-for-busy-readers-less-is-more/
- Harvard Gazette, interview with Todd Rogers (2023): https://news.harvard.edu/gazette/story/2023/10/tips-on-how-to-connect-with-people-who-dont-have-time-to-read
- Sahni, Wheeler & Chintagunta, Chicago Booth Review summary: https://www.chicagobooth.edu/review/open-name-why-personalized-email-subject-lines-work and Stanford GSB working paper page (abstract only; PDF blocked): https://gsb.stanford.edu/faculty-research/working-papers/personalization-email-marketing-role-non-informative-advertising
- Flynn & Lake, "If You Need Help, Just Ask", JPSP (2008), full PDF: https://ecommons.cornell.edu/bitstream/handle/1813/75652/Bohns14_If_You_Need_Help_Just_Ask.pdf and Stanford GSB summary: https://www.gsb.stanford.edu/insights/francis-flynn-if-you-want-something-ask-it
- Oldroyd, McElheran & Elkington, "The Short Life of Online Sales Leads", HBR (2011): https://www.researchgate.net/publication/298137032_The_short_life_of_online_sales_leads
- Gartner, "The B2B Buying Journey" (landing page; full report gated): https://www.gartner.com/en/sales/insights/b2b-buying-journey
- McKinsey, "What's wrong with solutions selling" (2019): https://www.mckinsey.com/business-functions/marketing-and-sales/our-insights/whats-wrong-with-solutions-selling-and-how-to-put-it-right
- Adamson, Dixon & Toman, "The End of Solution Sales", HBR (2012): paywalled, only the opening read; not used.
- Rackham / SPIN: Saylor open textbook *The Power of Selling* §10.4: https://saylordotorg.github.io/text_the-power-of-selling/s13-04-how-to-use-spin-selling-in-you.html ; Charles H. Green, "Closing the Book on Closing": https://trustedadvisor.com/trustmatters/closing-the-book-on-closing ; CIENCE on Rackham (vendor): https://www.cience.com/programmable-revenue/issue-18/neil-rackham-spin-selling/ ; SPIN closing chapter summary: https://summarist.pages.dev/summary/spin-selling/obtaining-commitment-closing-the-sale ; Top Sales World (truncated, not used for figures).
- Gong: https://www.gong.io/blog/this-surprising-cold-email-cta-will-help-you-book-a-lot-more-meetings , https://www.gong.io/blog/cold-email-stats , https://www.gong.io/blog/does-cold-email-even-work-any-more-heres-what-the-data-says , https://www.gong.io/blog/do-execs-really-reply-to-cold-email-here-s-what-the-data-says , https://www.gong.io/blog/7-tips-for-writing-the-perfect-follow-up-sales-email-according-to-science , https://www.gong.io/blog/4-data-backed-ways-to-increase-your-email-reply-rate-and-book-that-meeting , https://www.gong.io/blog/sales-email-statistics , https://www.gong.io/blog/how-to-write-a-sales-email , https://www.gong.io/blog/handling-sales-objections , https://www.gong.io/blog/here-are-the-7-best-objection-handling-techniques-youll-read-this-year , https://www.gong.io/blog/objection-handling-techniques
- Boomerang (2016): https://blog.boomerangapp.com/2016/02/7-tips-for-getting-more-responses-to-your-emails-with-data/ ; HubSpot on Boomerang data: https://blog.hubspot.com/sales/ideal-length-sales-email
- Hunter: https://hunter.io/the-state-of-cold-email , https://hunter.io/blog/cold-email-word-count
- Woodpecker: https://woodpecker.co/blog/cold-email-statistics/ , https://woodpecker.co/blog/follow-up-statistics/
- Backlinko / Pitchbox (2019): https://backlinko.com/email-outreach-study ; LinkedIn summary of it: https://business.linkedin.com/sales-solutions/cx/19/11/6-key-findings-about-sales-outreach-emails
- Lavender benchmark (2026; tables did not render): https://lavender.ai/blog/the-cold-email-benchmark-report
- FTC CAN-SPAM guide: https://www.ftc.gov/business-guidance/resources/CAN-SPAM-act-compliance-guide-business
- Google sender guidelines FAQ: https://support.google.com/a/answer/14229414
- trade.gov Mexico etiquette: https://www.trade.gov/country-commercial-guides/mexico-business-travel-and-etiquette ; Cultural Atlas: https://theculturalatlas.org/mexican-culture/mexican-culture-business-culture ; Babbel for Business: https://www.babbelforbusiness.com/us/blog/understanding-mexican-business-customs/ ; Mexico News Daily: https://mexiconewsdaily.com/culture/doing-business-in-mexico-dont-get-lost-in-translation/

Gaps: no source covers Mexican anti-spam law (our Mexico rule was confirmed separately on 2026-11-26); almost all
email data is U.S. and English, mostly software sales; no study compares Spanish cold emails.

### 2.10 How we keep learning

Every draft written from this playbook carries `"playbook-v2"` in `playbook_used`. At the 18 December review compare
reply rate and positive-reply rate for v2 against the earlier emails, by segment (MX retail, MX hospitality, US).
With about 30 emails a day a difference of a few points needs several hundred emails per group, so treat early
numbers as hints. Update this file when the data says something; record the date and the reason.

---

## Part 3. Standing rules (override everything above)

- Never name or hint at the factory's past or current customers (list in `autopilot_settings.past_customers`:
  Rooms To Go, Nebraska Furniture Mart, Furniture Stores International, Bob's Discount Furniture, HomeGoods, and any
  added later). This includes project examples and invoices: hide client names.
- Every cold email (first, follow-ups, referral emails) carries the opt-out line. Spanish: `Si prefiere no recibir más
  correos míos, basta con responder "no, gracias" y no volveré a escribirle.` English: `If you'd rather not hear from
  me again, just reply "unsubscribe" and I won't write again.` U.S. emails carry the postal address (CAN-SPAM);
  we include it in Mexican cold emails too.
- Spanish for Mexico, English for the U.S.
- No WhatsApp to anyone already emailed, nor to anyone at a company we emailed; WhatsApp only with a recorded opt-in.
- Facts only from the locked fact sheet (`fact_sheet(client)`, USE section). Never invent numbers, clients,
  certifications or prices. The sheet changes only with Santiago's OK.
- SBM Partners is Santa Fe Rústicos' commercial team; never present SBM as the maker or as an agency, and never talk
  about AI or automation to buyers.
- Sender: Santiago Bonilla Madrid, SBM Partners, from santiago@sbmpartners.net.
