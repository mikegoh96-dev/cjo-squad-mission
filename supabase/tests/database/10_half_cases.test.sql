-- Half cases (20261220090000_half_case_counts): counts move in steps of 0.5.
-- Fixture (rolled back): a campaign covering the CURRENT month, one squad with
-- Ana and Ben.
begin;
create extension if not exists pgtap with schema extensions;
select plan(20);

delete from public.campaigns;  -- isolate from real campaigns (rolled back)
insert into public.campaigns (id, slug, name, starts_on, ends_on) values (
  'dddddddd-0000-0000-0000-0000000000a5', 'test-half', 'Half Campaign',
  date_trunc('month', now() at time zone 'Asia/Singapore')::date,
  (date_trunc('month', now() at time zone 'Asia/Singapore') + interval '1 month - 1 day')::date
);
insert into public.monthly_targets (campaign_id, month, target_cases) values (
  'dddddddd-0000-0000-0000-0000000000a5', date_trunc('month', now() at time zone 'Asia/Singapore')::date, 4
);
insert into public.members (id, display_name) values
  ('00000000-0000-0000-0000-0000000000a1', 'Ana'),
  ('00000000-0000-0000-0000-0000000000b2', 'Ben');
insert into public.squads (id, name, created_at) values ('10000000-0000-0000-0000-0000000000a5', 'Halves', '2000-01-01');
insert into public.squad_members (id, squad_id, member_id) values
  ('20000000-0000-0000-0000-0000000000a1', '10000000-0000-0000-0000-0000000000a5', '00000000-0000-0000-0000-0000000000a1'),
  ('20000000-0000-0000-0000-0000000000b2', '10000000-0000-0000-0000-0000000000a5', '00000000-0000-0000-0000-0000000000b2');

set local role anon;

-- Saving halves (each tap is 0.5; a card sends its new total).
select results_eq(
  $$select status, case_count, previous_count from public.submit_case_count('20000000-0000-0000-0000-0000000000a1', 0.5, 0)$$,
  $$values ('saved'::text, 0.5::numeric, 0::numeric)$$, 'half a case saves');
select results_eq(
  $$select status, case_count from public.submit_case_count('20000000-0000-0000-0000-0000000000a1', 0.5, 0)$$,
  $$values ('unchanged'::text, 0.5::numeric)$$, 'a retried half-case save reports unchanged (never counted twice)');
select results_eq(
  $$select status, case_count from public.submit_case_count('20000000-0000-0000-0000-0000000000a1', 1.5, 0.5)$$,
  $$values ('saved'::text, 1.5::numeric)$$, 'two more taps: 0.5 -> 1.5');
select results_eq(
  $$select status, case_count from public.submit_case_count('20000000-0000-0000-0000-0000000000a1', 2, 0.5)$$,
  $$values ('conflict'::text, 1.5::numeric)$$, 'a stale half expected count is a conflict and writes nothing');
select results_eq(
  $$select status, case_count from public.submit_case_count('20000000-0000-0000-0000-0000000000a1', 1, 1.5)$$,
  $$values ('saved'::text, 1::numeric)$$, 'a correction down by half a case');
select results_eq(
  $$select status, case_count from public.submit_case_count('20000000-0000-0000-0000-0000000000b2', 999.5, 0)$$,
  $$values ('saved'::text, 999.5::numeric)$$, 'halves work up to the maximum');
select results_eq(
  $$select status, case_count from public.submit_case_count('20000000-0000-0000-0000-0000000000b2', 1.5, 999.5)$$,
  $$values ('saved'::text, 1.5::numeric)$$, 'and can be corrected back');
select results_eq(
  $$select status, case_count from public.submit_case_count('20000000-0000-0000-0000-0000000000b2', 1.50, 1.5)$$,
  $$values ('unchanged'::text, 1.5::numeric)$$, '1.50 is the same as 1.5');

-- Anything that is not a whole or half number is refused.
select throws_ok($$select public.submit_case_count('20000000-0000-0000-0000-0000000000a1', 0.3)$$, '23514', null, '0.3 is refused');
select throws_ok($$select public.submit_case_count('20000000-0000-0000-0000-0000000000a1', 2.25)$$, '23514', null, '2.25 is refused');
select throws_ok($$select public.submit_case_count('20000000-0000-0000-0000-0000000000a1', 1000.5)$$, '23514', null, 'above the maximum is refused');
select throws_ok($$select public.submit_case_count('20000000-0000-0000-0000-0000000000a1', -0.5)$$, '23514', null, 'negative halves are refused');
select throws_ok($$select public.submit_case_count('20000000-0000-0000-0000-0000000000a1', 2, 0.25)$$, '22023', null, 'an expected count of 0.25 is refused');

-- Totals, momentum and recap history carry the halves. (Recaps read changes
-- before "now", so the fixture's changes are dated a minute earlier.)
reset role;
update public.case_update_history set changed_at = changed_at - interval '1 minute';
set local role anon;
select results_eq(
  $$select total_cases from public.squad_monthly_progress where squad_name = 'Halves'$$,
  $$values (2.5::numeric)$$, 'the squad total is 1 + 1.5 = 2.5');
select results_eq(
  $$select today, this_week from public.squad_momentum('10000000-0000-0000-0000-0000000000a5')$$,
  $$values (2.5::numeric, 2.5::numeric)$$, 'momentum is the net change, halves included');
select results_eq(
  $$select squad_member_id, this_week from public.squad_member_momentum('10000000-0000-0000-0000-0000000000a5') order by squad_member_id$$,
  $$values ('20000000-0000-0000-0000-0000000000a1'::uuid, 1::numeric), ('20000000-0000-0000-0000-0000000000b2'::uuid, 1.5::numeric)$$,
  'per-member momentum: Ana +1, Ben +1.5');
select results_eq(
  $$select delta from public.squad_recap_history('10000000-0000-0000-0000-0000000000a5', 'dddddddd-0000-0000-0000-0000000000a5', null)
    where squad_member_id = '20000000-0000-0000-0000-0000000000a1'$$,
  $$values (0.5::numeric), (1::numeric), (-0.5::numeric)$$, 'recap history: +0.5, +1, -0.5 for Ana');

reset role;

-- Even the table itself refuses non-half values (admin edits included).
select throws_ok(
  $$update public.member_case_counts set case_count = 2.3 where squad_member_id = '20000000-0000-0000-0000-0000000000a1'$$,
  '23514', null, 'the table refuses 2.3 directly');

-- The notification batch reports the half total, and "Mission started" is
-- reached at 1 case, never at 0.5.
select private.close_activity_batch('10000000-0000-0000-0000-0000000000a5', 'dddddddd-0000-0000-0000-0000000000a5',
  date_trunc('month', now() at time zone 'Asia/Singapore')::date, true, now());
select is(
  (select (payload ->> 'total')::numeric from private.notification_jobs
    where campaign_id = 'dddddddd-0000-0000-0000-0000000000a5' order by id desc limit 1),
  2.5::numeric, 'the notification carries the squad total 2.5');
select is(
  (select h.new_count from private.notification_milestones nm
     join public.case_update_history h on h.id = nm.history_id
    where nm.squad_id = '10000000-0000-0000-0000-0000000000a5' and nm.key = 'started'),
  1.5::numeric, '"Mission started" is credited to the save that reached 1 case (0.5 -> 1.5), not to the first 0.5');

select * from finish();
rollback;
