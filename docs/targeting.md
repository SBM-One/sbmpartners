# No overlap, and every contact on target (2026-12-02, migration 0021)

Santiago asked how to make sure the daily research (1) never overlaps and (2) stays on the buyers SFR wants.

## What the live data showed (2 Dec)

- 260 companies and 303 contacts; 69 companies and 78 people have had a first email.
- No person was emailed twice, and there are no duplicate person records.
- One real overlap: TAFER Hotels & Resorts, The Villa Group and Tafer Resorts Management are the same group, held as
  three company records. Pilar Reza (TAFER, 26 Nov) and D. Pérez (villagroup.com, 30 Nov) were both emailed four days
  apart, which the 10-business-day rule would have stopped if the system had known they were one company.
- Six more duplicate company records had not been emailed yet but could have been researched again: El Cid
  (.com/.com.mx), Fibra H Boutique, Gala Muebles, Hospitalidad Latina, Super Colchones / Grupo Nacional Colchonero,
  El Nuevo Mundo. Costco and The Home Depot (U.S. vs Mexico) are separate buying offices and stay separate.
- On target: all 78 people emailed are in buying roles (compras, buyer, merchandising, sourcing, FF&E); none in
  marketing, HR or finance; no past customers; no single stores. Five hotel companies had no segment (Barceló, Misión,
  Iberostar, Playa, Royalton); they are classified as hotel groups.
- Weak spots: duplicates were caught only by exact domain or email, and only by instructions in the prompt; Apollo
  person ids weren't stored; there was no written buyer profile the system could check.

## What 0021 adds

| Piece | What it does |
|---|---|
| `companies.merged_into` | One buying organisation = one company record. Duplicates are merged (contacts and history move to the main record; other domains go to `company_domains`). |
| `contacts.apollo_id` (unique) | A person is never revealed or loaded twice. |
| `company_find(name, domain, country)` | Finds the existing company across www., .com/.com.mx, other domains and name variants. Every load uses it before creating a company. |
| `buyer_profile` | SFR's ideal buyer, locked like the fact sheet (`buyer_profile_set` needs Santiago's words; logged). `buyer_profile_text(client)` prints it. |
| `screen_candidate(client, person)` | The gate before any Apollo reveal: reveal only if the person is new, the company isn't already being worked (answered, 2 people in 30 days, someone emailed in the last 10 business days, or a first email already queued), it isn't a past customer, and it's inside the profile. Every decision is logged in `research_screen_log`. |
| `target_blockers(d)` | The same profile check before a first email is queued (inside `country_blockers`, which approve and the send check already call). |
| `research_screen_daily` | Daily counts: screened, revealed, overlap skipped, off-target skipped, do-not-contact skipped. In the end-of-day summary. |
