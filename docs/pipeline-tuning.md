# Pipeline tuning (2026-12-02, migration 0019)

The audit (live data, 2 Dec 2026) found that the warm-up cap wasn't the limit. Feeding and follow-through were:

- **Mexico was underfed.** 7 of 116 Mexican furniture chains had been emailed. 13 of 15 sends on 1 Dec were US, and every
  US company in the database had already been emailed.
- **The morning research skipped days.** "Need" subtracted every approved, unsent draft, including ones that couldn't go
  out (unverified address, send date, English cap, one per company per day). No Apollo research ran on 30 Nov or 1 Dec.
- **Warm signals waited.** Out-of-office referrals at Walmart México weren't acted on. Answers Santiago sent by hand
  weren't logged, and nothing alerted when a buyer waited.
- **Phone and LinkedIn were idle,** and 53 verified second contacts were parked with no rule.

## What changed

| Piece | What it does | Where |
|---|---|---|
| `market_mix` | Share of first emails per market. Mexico 80 / US 20 (Santiago 2026-12-02, "go full in to Mexico") | `autopilot_settings` |
| `autopilot_research_need(client)` | Tomorrow's cap minus follow-ups and referrals, split by market, minus real supply (`autopilot_lasting_blockers` empty) + 30% buffer | morning step 3 |
| Mexico-first targets | Never-emailed Mexican companies with a domain, chains and hotel groups first, then new MX searches | morning step 4b |
| `autopilot_send_queue` order | Follow-ups, then referral emails, then first emails interleaved by `market_mix` and fit score | send stage |
| `autopilot_referrals_open(client)` | Every person a buyer pointed us to (wrong person, out-of-office "urgent matters to X") without an email yet | morning step 2b |
| `second_contact_blockers(d)` in `account_blockers` | A second person at a company only after 10 business days of silence, max 2 people per 30 days, never after the company answered. Referrals exempt | send check |
| `autopilot_next_contacts(client)` | The best next person at each silent company | morning step 5b |
| `autopilot_top_accounts(client)` | Up to 3 calls (company switchboard from DENUE) and 5 LinkedIn notes a day for fit 75+ accounts emailed 2+ business days ago with no answer. Listed first in the phone app | morning step 6a, `phone_queue` |
| `buyer_replies_waiting(client)` + `ops_check` `buyer_waiting` | Urgent alert when a real buyer reply has had no logged answer for 24 hours | every stage |
| `monitor_log_manual_answer(...)` | The reply monitor logs answers Santiago sent from Gmail | reply monitor step 4b |
| `outreach_results_by_segment` | Companies emailed, replied, positive, and meetings per market, segment and playbook | summary (Fridays), 18 Dec review |

Unchanged: the ramp caps, verified addresses only, the opt-out line, the do-not-contact list, the catalogue attached by
hand (Santiago said no to a catalogue link on 2026-12-02), and no WhatsApp after an email.

## Going live

1. Apply `db/migrations/0019_pipeline_tuning.sql` outside send hours (before 9:00 or after 16:30 CDMX). It's idempotent.
2. Copy `docs/scheduled-task-prompts/*.txt` to `/mnt/project-files/growth-operation/scheduled-task-prompts/`. The live
   tasks read those files on every run.
3. Check: `select autopilot_research_need('<client>')`, `select * from autopilot_send_queue order by n` and
   `select autopilot_why_not(id)` on a few queued drafts.
