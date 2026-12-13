alter table public.push_subscriptions
  add column if not exists reminders jsonb not null default '[]'::jsonb,
  add column if not exists reminder_notifications jsonb not null default '[]'::jsonb;

drop function if exists public.claim_due_push_notifications();

create or replace function public.claim_due_push_notifications()
returns table (
  endpoint text,
  p256dh text,
  auth text,
  title text,
  body text,
  url text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  subscription record;
  reminder record;
  today_key text;
  exact_key text;
  overdue_key text;
  reminder_time time;
  local_now timestamp;
  local_date date;
begin
  for subscription in
    select *
    from public.push_subscriptions
    where enabled
      and exists (
        select 1
        from pg_catalog.pg_timezone_names as zone
        where zone.name = push_subscriptions.timezone
      )
  loop
    local_now := now() at time zone subscription.timezone;
    local_date := local_now::date;

    if subscription.notify_time = date_trunc('minute', local_now)::time
      and (subscription.last_sent_on is null or subscription.last_sent_on < local_date)
    then
      update public.push_subscriptions
      set last_sent_on = local_date, updated_at = now()
      where push_subscriptions.endpoint = subscription.endpoint;

      endpoint := subscription.endpoint;
      p256dh := subscription.p256dh;
      auth := subscription.auth;
      title := 'منظّمة 🌸';
      body := 'حان وقت تذكيرك اليومي. خطوة صغيرة تكفي!';
      url := './';
      return next;
    end if;

    for reminder in
      select value
      from jsonb_array_elements(coalesce(subscription.reminders, '[]'::jsonb)) as value
      where coalesce((value->>'done')::boolean, false) = false
        and (value->>'time') ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
    loop
      reminder_time := (reminder.value->>'time')::time;

      exact_key := (reminder.value->>'id') || ':' || local_date::text || ':due';
      overdue_key := (reminder.value->>'id') || ':' || local_date::text || ':overdue';

      if date_trunc('minute', local_now)::time = reminder_time
        and not coalesce(subscription.reminder_notifications, '[]'::jsonb) ? exact_key
      then
        update public.push_subscriptions
        set reminder_notifications =
              coalesce(push_subscriptions.reminder_notifications, '[]'::jsonb)
              || jsonb_build_array(exact_key),
            updated_at = now()
        where push_subscriptions.endpoint = subscription.endpoint;
        subscription.reminder_notifications :=
          coalesce(subscription.reminder_notifications, '[]'::jsonb)
          || jsonb_build_array(exact_key);

        endpoint := subscription.endpoint;
        p256dh := subscription.p256dh;
        auth := subscription.auth;
        title := 'تذكير بوقت محدد';
        body := reminder.value->>'text';
        url := './';
        return next;
      elsif date_trunc('minute', local_now)::time >= (reminder_time + interval '5 minutes')
        and not coalesce(subscription.reminder_notifications, '[]'::jsonb) ? overdue_key
      then
        update public.push_subscriptions
        set reminder_notifications =
              coalesce(push_subscriptions.reminder_notifications, '[]'::jsonb)
              || jsonb_build_array(overdue_key),
            updated_at = now()
        where push_subscriptions.endpoint = subscription.endpoint;
        subscription.reminder_notifications :=
          coalesce(subscription.reminder_notifications, '[]'::jsonb)
          || jsonb_build_array(overdue_key);

        endpoint := subscription.endpoint;
        p256dh := subscription.p256dh;
        auth := subscription.auth;
        title := 'تعطلت المهمة — لماذا؟';
        body := coalesce(reminder.value->>'text', 'تذكير')
          || case when nullif(reminder.value->>'reason', '') is not null
             then ' — سبب التعطيل المحتمل: ' || (reminder.value->>'reason')
             else '' end;
        url := './';
        return next;
      end if;
    end loop;
  end loop;
end;
$$;

revoke all on function public.claim_due_push_notifications() from public, anon, authenticated;
grant execute on function public.claim_due_push_notifications() to service_role;
