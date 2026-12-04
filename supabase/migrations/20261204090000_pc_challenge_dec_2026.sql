-- This squad's December 2026 PC$ challenge (configuration data, not test data).
-- Official combined squad target $143,304 (used as stored), individual minimum
-- $5,000, eligible production 1-31 December 2026. Entries open 1 Dec 00:00 and
-- close 31 Dec 23:59:59 Singapore time. Guideline amounts per member are not
-- stored or shown (owner's decision, 2026-12-04).

insert into public.pc_challenges
  (campaign_id, slug, name, eligible_from, eligible_to, target_amount, member_minimum, opens_at, closes_at)
select c.id, 'pc-dec-2026', 'December PC$ challenge', date '2026-12-01', date '2026-12-31',
       143304, 5000, timestamptz '2026-12-01 00:00:00+08', timestamptz '2027-01-01 00:00:00+08'
from public.campaigns c
where c.slug = 'q4-2026'
on conflict (slug) do nothing;
