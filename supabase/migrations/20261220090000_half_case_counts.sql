-- Half cases (owner's request, 2026-12-20): every - / + tap moves a member's
-- count by 0.5, so counts and their history are numbers in steps of 0.5
-- (0 to 1000). Monthly targets and milestone thresholds stay whole numbers.
-- Existing whole counts are unchanged. Everything else (conflict-safe saves,
-- history trigger, RLS, grants) behaves as before.

-- 1. Counts and history: numeric in steps of 0.5. The view depends on the
--    column, so it is rebuilt around the change.
drop view public.squad_monthly_progress;
-- The history trigger watches the column (update of case_count): rebuilt as is.
drop trigger member_case_counts_record_history on public.member_case_counts;

alter table public.member_case_counts
  drop constraint member_case_counts_case_count_check,
  alter column case_count type numeric(6,1),
  add constraint member_case_counts_case_count_check
    check (case_count between 0 and 1000 and case_count * 2 = trunc(case_count * 2));

create trigger member_case_counts_record_history
  after insert or update of case_count on public.member_case_counts
  for each row execute function private.record_case_count_change();

alter table public.case_update_history
  drop constraint case_update_history_old_count_check,
  drop constraint case_update_history_new_count_check,
  alter column old_count type numeric(6,1),
  alter column new_count type numeric(6,1),
  add constraint case_update_history_old_count_check check (old_count >= 0),
  add constraint case_update_history_new_count_check check (new_count >= 0);

-- Derived squad progress (single source of truth = member_case_counts).
-- security_invoker makes the view obey the caller's RLS.
create view public.squad_monthly_progress
with (security_invoker = true) as
select
  s.id as squad_id,
  s.name as squad_name,
  t.campaign_id,
  t.month,
  t.target_cases,
  coalesce(sum(c.case_count), 0)::numeric(7,1) as total_cases
from public.squads s
cross join public.monthly_targets t
left join public.squad_members sm on sm.squad_id = s.id
left join public.member_case_counts c
  on c.squad_member_id = sm.id and c.campaign_id = t.campaign_id and c.month = t.month
group by s.id, s.name, t.campaign_id, t.month, t.target_cases;

revoke all on public.squad_monthly_progress from public;
grant select on public.squad_monthly_progress to anon, authenticated, service_role;

-- 2. The only write: same rules and conflict handling, half steps allowed.
drop function public.submit_case_count(uuid, integer, integer);
CREATE OR REPLACE FUNCTION public.submit_case_count(p_squad_member_id uuid, p_case_count numeric, p_expected_count numeric DEFAULT NULL::numeric)
 RETURNS TABLE(status text, month date, case_count numeric, previous_count numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_found uuid;
  v_campaign uuid;
  v_month date;
  v_current numeric;
begin
  if p_case_count is null then
    raise exception 'case count is required' using errcode = '22004';
  end if;
  if p_case_count < 0 or p_case_count > 1000 then
    raise exception 'case count must be between 0 and 1000' using errcode = '23514';
  end if;
  if p_case_count * 2 <> trunc(p_case_count * 2) then
    raise exception 'case count must be a whole or half number' using errcode = '23514';
  end if;
  if p_expected_count is not null and (p_expected_count < 0 or p_expected_count * 2 <> trunc(p_expected_count * 2)) then
    raise exception 'expected count must be a whole or half number, not negative' using errcode = '22023';
  end if;

  -- Lock the member row: serialises concurrent saves (double taps, two phones).
  select sm.id into v_found
  from public.squad_members sm
  where sm.id = p_squad_member_id
  for update;
  if v_found is null then
    raise exception 'unknown squad member' using errcode = '42704';
  end if;

  select cm.campaign_id, cm.month into v_campaign, v_month
  from private.current_campaign_month() cm;
  if v_month is null then
    raise exception 'no campaign month is open' using errcode = 'P0002';
  end if;

  select mcc.case_count into v_current
  from public.member_case_counts mcc
  where mcc.squad_member_id = v_found
    and mcc.campaign_id = v_campaign
    and mcc.month = v_month;
  v_current := coalesce(v_current, 0);

  if p_case_count = v_current then
    return query select 'unchanged'::text, v_month, v_current, v_current;
    return;
  end if;

  if p_expected_count is not null and p_expected_count <> v_current then
    return query select 'conflict'::text, v_month, v_current, v_current;
    return;
  end if;

  insert into public.member_case_counts
    (squad_member_id, campaign_id, month, case_count)
  values (v_found, v_campaign, v_month, p_case_count)
  -- Constraint name, not a column list: `month` is also an output column here.
  on conflict on constraint member_case_counts_one_per_month
    do update set case_count = excluded.case_count;

  return query select 'saved'::text, v_month, p_case_count, v_current;
end;
$function$;
revoke all on function public.submit_case_count(uuid, numeric, numeric) from public;
grant execute on function public.submit_case_count(uuid, numeric, numeric) to anon, authenticated, service_role;

-- 3. Reads that return counts or changes now return numbers with halves.
drop function public.squad_momentum(uuid);
CREATE OR REPLACE FUNCTION public.squad_momentum(p_squad_id uuid)
 RETURNS TABLE(today numeric, this_week numeric, last_change_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tz text;
  v_local timestamp;
begin
  select c.time_zone into v_tz
  from public.campaigns c
  order by (current_date between c.starts_on and c.ends_on) desc, c.starts_on desc
  limit 1;
  v_tz := coalesce(v_tz, 'UTC');
  v_local := now() at time zone v_tz;

  return query
  select
    coalesce(sum(h.new_count - h.old_count)
      filter (where h.changed_at >= date_trunc('day', v_local) at time zone v_tz), 0)::numeric,
    coalesce(sum(h.new_count - h.old_count)
      filter (where h.changed_at >= date_trunc('week', v_local) at time zone v_tz), 0)::numeric,
    max(h.changed_at)
  from public.case_update_history h
  join public.squad_members sm on sm.id = h.squad_member_id
  where sm.squad_id = p_squad_id;
end;
$function$;
revoke all on function public.squad_momentum(uuid) from public;
grant execute on function public.squad_momentum(uuid) to anon, authenticated, service_role;

drop function public.squad_member_momentum(uuid);
CREATE OR REPLACE FUNCTION public.squad_member_momentum(p_squad_id uuid)
 RETURNS TABLE(squad_member_id uuid, today numeric, this_week numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tz text;
  v_local timestamp;
begin
  select c.time_zone into v_tz
  from public.campaigns c
  order by (current_date between c.starts_on and c.ends_on) desc, c.starts_on desc
  limit 1;
  v_tz := coalesce(v_tz, 'UTC');
  v_local := now() at time zone v_tz;

  return query
  select
    sm.id,
    coalesce(sum(h.new_count - h.old_count)
      filter (where h.changed_at >= date_trunc('day', v_local) at time zone v_tz), 0)::numeric,
    coalesce(sum(h.new_count - h.old_count)
      filter (where h.changed_at >= date_trunc('week', v_local) at time zone v_tz), 0)::numeric
  from public.squad_members sm
  left join public.case_update_history h on h.squad_member_id = sm.id
  where sm.squad_id = p_squad_id
  group by sm.id;
end;
$function$;
revoke all on function public.squad_member_momentum(uuid) from public;
grant execute on function public.squad_member_momentum(uuid) to anon, authenticated, service_role;

drop function public.squad_recap_history(uuid, uuid, timestamptz);
CREATE OR REPLACE FUNCTION public.squad_recap_history(p_squad_id uuid, p_campaign_id uuid, p_until timestamp with time zone)
 RETURNS TABLE(changed_at timestamp with time zone, month date, delta numeric, squad_member_id uuid)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select h.changed_at, h.month, (h.new_count - h.old_count)::numeric, h.squad_member_id
  from public.case_update_history h
  join public.squad_members sm on sm.id = h.squad_member_id
  where sm.squad_id = p_squad_id
    and h.campaign_id = p_campaign_id
    and h.new_count <> h.old_count
    and h.changed_at < least(coalesce(p_until, now()), now())
  order by h.changed_at, h.id
  limit 5000;
$function$;
revoke all on function public.squad_recap_history(uuid, uuid, timestamptz) from public;
grant execute on function public.squad_recap_history(uuid, uuid, timestamptz) to anon, authenticated, service_role;

drop function public.member_recent_updates(uuid, integer);
CREATE OR REPLACE FUNCTION public.member_recent_updates(p_squad_member_id uuid, p_limit integer DEFAULT 5)
 RETURNS TABLE(month date, old_count numeric, new_count numeric, changed_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select h.month, h.old_count, h.new_count, h.changed_at
  from public.case_update_history h
  where h.squad_member_id = p_squad_member_id
  order by h.changed_at desc, h.id desc
  limit least(greatest(coalesce(p_limit, 5), 1), 20);
$function$;
revoke all on function public.member_recent_updates(uuid, integer) from public;
grant execute on function public.member_recent_updates(uuid, integer) to anon, authenticated, service_role;

-- 4. Notification planner: squad totals and net changes may be halves
--    (milestone thresholds stay whole numbers). Bodies otherwise unchanged.
CREATE OR REPLACE FUNCTION private.close_activity_batch(p_squad uuid, p_campaign uuid, p_month date, p_open boolean, p_now timestamp with time zone)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_ids bigint[];
  v_net numeric;
  v_total numeric;
  v_before numeric;
  v_target integer;
  v_names text[];
  v_at timestamptz := private.notify_next_allowed(p_now);
  t record;
  v_best_key text;
  v_best_threshold integer;
  v_best_rank integer := 0;
  v_rally boolean := false;
  v_rally_threshold integer;
  v_job bigint;
  v_activity bigint;
  v_payload jsonb;
begin
  -- ONE statement = one snapshot, so the batch rows and the squad total agree
  -- even while other saves are committing.
  with batch as (
    select h.id, h.new_count - h.old_count as delta, h.changed_at
    from public.case_update_history h
    join public.squad_members sm on sm.id = h.squad_member_id
    where sm.squad_id = p_squad and h.campaign_id = p_campaign and h.month = p_month
      and not exists (select 1 from private.notification_activity_items i where i.history_id = h.id)
  )
  select
    array_agg(b.id order by b.changed_at, b.id),
    coalesce(sum(b.delta), 0)::numeric,
    (select coalesce(sum(c.case_count), 0)::numeric
       from public.member_case_counts c
       join public.squad_members sm on sm.id = c.squad_member_id
      where sm.squad_id = p_squad and c.campaign_id = p_campaign and c.month = p_month)
  into v_ids, v_net, v_total
  from batch b;

  if v_ids is null then
    return 'none';
  end if;
  insert into private.notification_activity_items (history_id, processed_at)
  select unnest(v_ids), p_now;

  v_before := v_total - v_net;
  select mt.target_cases into v_target
  from public.monthly_targets mt where mt.campaign_id = p_campaign and mt.month = p_month;

  -- Who added (net) cases in this batch, A-Z. Names only, never their totals.
  select array_agg(m.display_name order by lower(m.display_name), m.display_name)
  into v_names
  from (
    select h.squad_member_id, sum(h.new_count - h.old_count) as d
    from public.case_update_history h where h.id = any (v_ids)
    group by h.squad_member_id
  ) x
  join public.squad_members sm on sm.id = x.squad_member_id
  join public.members m on m.id = sm.member_id
  where x.d > 0;

  -- Milestones and rally, each recorded once (primary key).
  for t in
    select th.key, th.threshold, th.rank, th.is_rally, hit.id as hit_id, hit.changed_at as hit_at
    from private.milestone_thresholds(coalesce(v_target, 0)) th
    left join lateral (
      select r.id, r.changed_at
      from (
        select h.id, h.changed_at,
          v_before + sum(h.new_count - h.old_count) over (order by h.changed_at, h.id) as running
        from public.case_update_history h where h.id = any (v_ids)
      ) r
      where r.running >= th.threshold
      order by r.changed_at, r.id
      limit 1
    ) hit on true
    where not exists (
      select 1 from private.notification_milestones nm
      where nm.squad_id = p_squad and nm.campaign_id = p_campaign and nm.month = p_month and nm.key = th.key
    )
    order by th.rank
  loop
    if v_before >= t.threshold then
      -- Already there before this batch (e.g. the target was lowered): never announced.
      insert into private.notification_milestones (squad_id, campaign_id, month, key, threshold, status, recorded_at)
      values (p_squad, p_campaign, p_month, t.key, t.threshold, 'silent', p_now)
      on conflict do nothing;
    elsif t.hit_id is not null then
      insert into private.notification_milestones
        (squad_id, campaign_id, month, key, threshold, status, crossed_at, history_id, recorded_at)
      values (p_squad, p_campaign, p_month, t.key, t.threshold,
              case when p_open then 'covered' else 'stale' end, t.hit_at, t.hit_id, p_now)
      on conflict do nothing;
      if t.is_rally then
        v_rally := true;
        v_rally_threshold := t.threshold;
      elsif t.rank > v_best_rank then
        v_best_rank := t.rank;
        v_best_key := t.key;
        v_best_threshold := t.threshold;
      end if;
    end if;
  end loop;

  -- A milestone beats a rally from the same batch; a closed month still gets
  -- its milestone (e.g. "October cleared" just before midnight), not a rally.
  if v_best_key is not null then
    v_payload := jsonb_build_object(
      'month', p_month, 'key', v_best_key, 'threshold', v_best_threshold,
      'total', v_total, 'target', v_target, 'names', coalesce(to_jsonb(v_names), '[]'::jsonb));
    v_job := private.notify_enqueue('milestone',
      format('milestone:%s:%s:%s:%s', p_squad, p_campaign, p_month, v_best_key),
      1::smallint, v_at, p_campaign, p_month, null, v_payload, p_now);
    update private.notification_milestones
       set status = 'notified', job_id = v_job
     where squad_id = p_squad and campaign_id = p_campaign and month = p_month and key = v_best_key;
  elsif v_rally and p_open then
    v_payload := jsonb_build_object(
      'month', p_month, 'threshold', v_rally_threshold,
      'total', v_total, 'target', v_target, 'names', coalesce(to_jsonb(v_names), '[]'::jsonb));
    v_job := private.notify_enqueue('rally',
      format('rally:%s:%s:%s', p_squad, p_campaign, p_month),
      0::smallint, v_at, p_campaign, p_month, null, v_payload, p_now);
    update private.notification_milestones
       set status = 'notified', job_id = v_job
     where squad_id = p_squad and campaign_id = p_campaign and month = p_month and key = 'rally';
  end if;

  -- Routine activity (open month, someone added cases). When a milestone or
  -- rally covers this batch, the activity job only goes to phones that turned
  -- milestone alerts off, so every phone hears about the batch at most once.
  if p_open and v_names is not null then
    v_activity := private.notify_enqueue('activity',
      format('activity:%s:%s', p_squad, v_ids[1]),
      0::smallint, v_at, p_campaign, p_month, null,
      jsonb_build_object(
        'month', p_month, 'total', v_total, 'target', v_target,
        'names', to_jsonb(v_names), 'covered', v_job is not null),
      p_now);
  end if;

  update private.notification_activity_items
     set job_id = coalesce(v_job, v_activity)
   where history_id = any (v_ids);

  return case
    when v_best_key is not null then 'milestone'
    when v_job is not null then 'rally'
    when v_activity is not null then 'activity'
    else 'none'
  end;
end;
$function$;

CREATE OR REPLACE FUNCTION private.plan_notifications(p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  pol private.notify_policy;
  v_squad uuid;
  v_quiet boolean;
  cm record;
  g record;
  r record;
  v_last record;
  v_open boolean;
  v_batches integer := 0;
  v_reminders integer := 0;
  v_recap text;
  v_month_start timestamptz;
  v_month_end timestamptz;
  v_due timestamptz;
  v_seq integer;
  v_at timestamptz;
  v_job bigint;
  v_local timestamp;
  v_week timestamp;
  v_send timestamp;
  v_from timestamptz;
  v_to timestamptz;
  v_key text;
  v_net numeric;
  v_total numeric;
  v_milestones jsonb;
begin
  -- One planner at a time; the unique keys are the second line of defence.
  perform pg_advisory_xact_lock(hashtext('cjo:notify:plan'));
  select * into pol from private.notify_policy where id;
  v_squad := private.notify_squad();
  if v_squad is null then
    return jsonb_build_object('squad', false);
  end if;
  v_quiet := private.notify_in_quiet(p_now);
  select * into cm from private.campaign_month_at(p_now);

  -- 1. Activity batches (never closed during quiet hours: overnight activity
  --    becomes one morning update). History from other squads is skipped.
  insert into private.notification_activity_items (history_id, processed_at)
  select h.id, p_now
  from public.case_update_history h
  join public.squad_members sm on sm.id = h.squad_member_id
  where sm.squad_id <> v_squad
    and not exists (select 1 from private.notification_activity_items i where i.history_id = h.id);

  if not v_quiet then
    for g in
      select h.campaign_id, h.month, min(h.changed_at) as first_at
      from public.case_update_history h
      join public.squad_members sm on sm.id = h.squad_member_id
      where sm.squad_id = v_squad
        and not exists (select 1 from private.notification_activity_items i where i.history_id = h.id)
      group by h.campaign_id, h.month
    loop
      v_open := cm.month is not null and g.campaign_id = cm.campaign_id and g.month = cm.month;
      -- The open month waits for its consolidation window; a closed month is
      -- wrapped up straight away.
      continue when v_open and g.first_at > p_now - pol.activity_window;
      if private.close_activity_batch(v_squad, g.campaign_id, g.month, v_open, p_now) <> 'none' then
        v_batches := v_batches + 1;
      end if;
    end loop;
  end if;

  -- 2. Private check-in reminders (one slot at a time, so an outage never
  --    releases a burst of missed reminders).
  if cm.month is not null and pol.reminder_cap > 0 and cm.month >= pol.reminders_from then
    v_month_start := cm.month::timestamp at time zone cm.time_zone;
    v_month_end := (cm.month + interval '1 month')::timestamp at time zone cm.time_zone;
    for r in
      select sm.id as member_id, m.display_name
      from public.squad_members sm
      join public.members m on m.id = sm.member_id
      where sm.squad_id = v_squad
        and not exists (
          select 1 from public.member_checkins mc
          where mc.squad_member_id = sm.id and mc.campaign_id = cm.campaign_id and mc.month = cm.month)
        and exists (
          select 1 from public.push_subscriptions ps
          where ps.squad_member_id = sm.id and ps.pref_reminders
            and ps.linked_at <= p_now - pol.reminder_link_grace)
      order by sm.id
    loop
      select cr.seq, coalesce(cr.sent_at, j.scheduled_for, cr.due_at) as anchor, j.status
      into v_last
      from private.checkin_reminders cr
      left join private.notification_jobs j on j.id = cr.job_id
      where cr.squad_member_id = r.member_id and cr.campaign_id = cm.campaign_id and cr.month = cm.month
      order by cr.seq desc
      limit 1;

      if v_last.seq is null then
        v_seq := 1;
        v_due := v_month_start + pol.reminder_first_after;
      else
        continue when v_last.status in ('pending', 'claimed');
        v_seq := v_last.seq + 1;
        v_due := v_last.anchor + pol.reminder_every;
      end if;
      continue when v_seq > pol.reminder_cap or p_now < v_due;
      v_at := private.notify_next_allowed(p_now);
      continue when v_at >= v_month_end; -- would land in the next month: not useful

      insert into private.checkin_reminders (squad_member_id, campaign_id, month, seq, due_at, created_at)
      values (r.member_id, cm.campaign_id, cm.month, v_seq, v_due, p_now)
      on conflict do nothing;
      continue when not found;
      v_job := private.notify_enqueue('reminder',
        format('reminder:%s:%s:%s:%s', r.member_id, cm.campaign_id, cm.month, v_seq),
        0::smallint, v_at, cm.campaign_id, cm.month, r.member_id,
        jsonb_build_object('month', cm.month, 'name', r.display_name, 'seq', v_seq), p_now);
      update private.checkin_reminders set job_id = v_job
       where squad_member_id = r.member_id and campaign_id = cm.campaign_id
         and month = cm.month and seq = v_seq;
      v_reminders := v_reminders + 1;
    end loop;
  end if;

  -- 3. Weekly recap of the previous Monday-Sunday (policy day/time, local).
  v_local := p_now at time zone pol.time_zone;
  v_week := date_trunc('week', v_local); -- this Monday 00:00 local
  v_send := v_week + (pol.recap_dow - 1) * interval '1 day' + pol.recap_time;
  if v_local >= v_send then
    v_key := format('recap:%s:%s', v_squad, (v_week - interval '7 days')::date);
    if not exists (select 1 from private.notification_jobs j where j.dedupe_key = v_key) then
      v_from := (v_week - interval '7 days') at time zone pol.time_zone;
      v_to := v_week at time zone pol.time_zone;
      -- One statement: the week's net change and the month's total agree.
      select
        coalesce(sum(h.new_count - h.old_count), 0)::numeric,
        (select coalesce(sum(c.case_count), 0)::numeric
           from public.member_case_counts c
           join public.squad_members sm2 on sm2.id = c.squad_member_id
          where sm2.squad_id = v_squad and c.campaign_id = cm.campaign_id and c.month = cm.month)
      into v_net, v_total
      from public.case_update_history h
      join public.squad_members sm on sm.id = h.squad_member_id
      where sm.squad_id = v_squad and h.changed_at >= v_from and h.changed_at < v_to;

      select coalesce(jsonb_agg(jsonb_build_object('key', nm.key, 'month', nm.month)
                                order by nm.crossed_at, nm.threshold), '[]'::jsonb)
      into v_milestones
      from private.notification_milestones nm
      where nm.squad_id = v_squad and nm.status in ('notified', 'covered', 'stale')
        and nm.key <> 'rally' and nm.crossed_at >= v_from and nm.crossed_at < v_to;

      v_recap := case
        when v_local >= v_send + pol.stale_other then 'stale'   -- missed by a day: skip
        when cm.month is null then 'no_campaign'
        when v_net <= 0 and jsonb_array_length(v_milestones) = 0 then 'empty'
        else 'pending'
      end;
      v_job := private.notify_enqueue('recap', v_key, 0::smallint,
        private.notify_next_allowed(p_now), cm.campaign_id, cm.month, null,
        jsonb_build_object(
          'week_start', (v_week - interval '7 days')::date, 'week_end', (v_week - interval '1 day')::date,
          'net', v_net, 'milestones', v_milestones,
          'month', cm.month, 'total', v_total, 'target', cm.target),
        p_now);
      if v_recap <> 'pending' then
        update private.notification_jobs
           set status = 'cancelled', reason = v_recap, finished_at = p_now
         where id = v_job;
      end if;
    end if;
  end if;

  -- 4. Retention.
  delete from private.notification_jobs
   where status in ('done', 'failed', 'cancelled') and created_at < p_now - pol.job_retention;
  delete from public.squad_cheers where created_at < p_now - pol.cheer_retention;
  delete from private.cheer_log where created_at < p_now - interval '1 hour';

  return jsonb_build_object('squad', true, 'quiet', v_quiet, 'batches', v_batches,
                            'reminders', v_reminders, 'recap', v_recap);
end;
$function$;
