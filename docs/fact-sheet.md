# The locked fact sheet (2026-12-02, migration 0020)

Santiago's worry: after 300 to 400 emails, facts drift or get distorted. The fix is one locked source of truth that
every message is written from and checked against.

## How it works

| Piece | What it does |
|---|---|
| `sales_pack_items` | The sheet. One row per fact: value, status, the numbers it allows (`allowed_numbers`; `replies_only` for prices and minimums), and the approved wording (`say_es`, `say_en`). `retired` rows (NEVER SAY) hold claims that may never appear (`forbid_pattern`). |
| `fact_sheet(client)` | Prints the sheet in three parts: USE (facts, wording, numbers), NEVER SAY, OPEN (conflicts and missing facts, never stated). Every drafting run reads it fresh. |
| Lock | A trigger refuses any direct insert, update or delete. The only way in is `fact_sheet_change(client, item, changes, approved_by, approval)`, which needs Santiago's words and writes `fact_sheet_log`. `fact_sheet_version(client)` counts the changes. |
| `sales_pack_blockers(d)` | Inside `autopilot_approve` and the send check. Holds a draft that (1) uses an OPEN fact, (2) says a NEVER SAY claim, or (3) contains a number that is not on the sheet. Signature, phone, address, links, dates and meeting times are ignored. A number about the buyer is allowed only when it is saved in the draft's research (`research.buyer_fact`). |
| `fact_check_text(...)` | The same check for any text. The reply monitor runs it on each answer before the Gmail draft, and `monitor_add_answer` stores the result in `research.fact_check`. |

Tested on every email draft in the database (2 Dec): the number check held only the one email that quoted an
unconfirmed price ($80 to $390, Crate & Barrel, 27 Nov). The NEVER SAY patterns held none of the past drafts.

What it can't catch: a wrong fact written in words with no number ("we deliver anywhere in Mexico") that matches no
NEVER SAY pattern. The drafting prompts tell every run to use only the sheet's wording, and new NEVER SAY rows can be
added (with Santiago's OK) whenever a new kind of drift shows up.

## SBM's own description (sheet items "Who SBM is", "Sender and signature", "Call ask")

SBM Partners is Santa Fe Rústicos' commercial department: its sales team. Orders, contracts and invoices go directly
with the factory. ES: "equipo comercial de Santa Fe Rústicos". EN: "sales team for Santa Fe Rústicos". Never an
agency, never the maker, never AI or automation talk to buyers.

## Santiago's answers (2026-12-02, loaded into the sheet)

1. **Volume:** 30 containers a month today, with capacity for 30 more. (The 18 trailers / 50 % figure was the internal
   case-study baseline; it is never used in outreach.)
2. **Mexican minimum:** both conditions apply. One closed trailer with at least 20 pieces per model, and a trailer starts
   at about MXN 175,000. Only stated in answers to buyers who ask (`replies_only`).
3. **Price range:** USD 80 to 390 per piece, wholesale. Only stated in answers to buyers who ask (`replies_only`).
4. **Delivery in Mexico:** CDMX, Cuernavaca, Monterrey and Guadalajara.
5. **Freight:** always paid by the buyer; prices are FOB plant. "Freight included" and delivered prices are on the
   NEVER SAY list.
6. **"FTC":** Fair Trade certified (Comercio Justo). Emails write Fair Trade / Comercio Justo, never "FTC".

Still missing: the price list, the FSC certificate code, a corporate presentation without past customers, and approval
to use the product photos.

## The drift check on past emails

Before 28 Nov, emails to Walmart México (minimum is a trailer), West Elm (30 more containers a month) and Crate & Barrel
($80 to $390) used facts that were unconfirmed at the time. With Santiago's answers all three turn out to be correct.
West Elm was also offered a price list, which SBM still doesn't have.

## Changing the sheet

Only after Santiago says so, in his words:

```sql
select fact_sheet_change('<client>', 'Delivery in Mexico',
  '{"status": "confirmed", "value": "CDMX, Monterrey and Guadalajara", "allowed_numbers": [],
    "say_es": "entregamos en CDMX, Monterrey y Guadalajara", "say_en": "we deliver to Mexico City, Monterrey and Guadalajara",
    "lint_pattern": null}'::jsonb,
  'Santiago', 'Santiago in the thread, 2026-12-03: "entregamos en CDMX, MTY y GDL"');
```
