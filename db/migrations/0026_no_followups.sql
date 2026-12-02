-- 0026: NO automatic follow-ups (Santiago 2026-12-02 05:44 UTC: "but I said no follow ups, how many times did i tell you").
-- Put live as plain SQL by the autopilot thread; recorded here.
--   * max_steps = 1: autopilot_due_followups returns nothing (ls.step < max_steps never holds).
--   * followup_cap_pct = 0: autopilot_kind_cap_today(.., 'follow_up') = 0, so autopilot_send_check holds any follow-up
--     email and autopilot_send_queue never lists one, even if a draft is written by hand.
--   * Open follow-up email drafts were cancelled (9 on 2026-12-02).
-- Still allowed: second contacts at a company (a first email to a NEW person, under the ramp cap), referral first
-- emails, answers to buyers who wrote back (uncapped), and the by-hand call/LinkedIn list for top accounts.
alter table autopilot_settings alter column followup_cap_pct set default 0;
update autopilot_settings set max_steps = 1, followup_cap_pct = 0;
update outreach_drafts set status = 'cancelled'
 where channel = 'email' and purpose = 'follow_up' and status in ('approved', 'pending_review') and send_claimed_at is null;
