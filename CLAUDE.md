# SBM Partners: notes for Claude sessions

- **Writing any sales email** (first email, follow-up, answer to a buyer, referral, call confirmation): follow
  `docs/sales-email-playbook.md`. It holds the rules, the Spanish and English templates, and the research behind
  them. Do not ask Santiago again how to write a sales email; if the playbook is silent, follow its spirit
  (short, one idea, one ask, about the buyer, facts only from the sales pack) and say what you assumed.
- Standing rules that override everything: never name or hint at the client's past customers
  (`autopilot_settings.past_customers`); every cold email carries the opt-out line, and U.S. emails the postal address;
  Spanish for Mexico, English for the U.S.; no WhatsApp to anyone already emailed; facts only from
  `sales_pack_items` with status `client_stated` or `confirmed`.
- When the playbook changes, copy the changed rules into `docs/scheduled-task-prompts/` and `docs/autopilot-runbook.md`,
  and ask the autopilot and reply-monitor threads to update their live scheduled-task prompts (only they can).
