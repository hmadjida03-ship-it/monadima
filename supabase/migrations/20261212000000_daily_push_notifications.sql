create table if not exists public.push_subscriptions (
  endpoint text primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  p256dh text not null,
  auth text not null,
  timezone text not null,
  notify_time time not null,
  enabled boolean not null default true,
  last_sent_on date,
  updated_at timestamptz not null default now()
);

alter table public.push_subscriptions enable row level security;

grant select, insert, update on public.push_subscriptions to authenticated;

create policy "Users manage their own push subscriptions"
  on public.push_subscriptions
  for all
  to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

create table if not exists public.webpush_vapid_keys (
  id integer primary key check (id = 1),
  public_key text not null,
  private_key text not null
);

alter table public.webpush_vapid_keys enable row level security;
revoke all on public.webpush_vapid_keys from anon, authenticated;
grant all on public.webpush_vapid_keys to service_role;

create or replace function public.claim_due_push_notifications()
returns setof public.push_subscriptions
language sql
security definer
set search_path = ''
as $$
  with due as (
    update public.push_subscriptions as subscription
    set last_sent_on = (now() at time zone subscription.timezone)::date,
        updated_at = now()
    where subscription.enabled
      and exists (
        select 1
        from pg_catalog.pg_timezone_names as zone
        where zone.name = subscription.timezone
      )
      and subscription.notify_time =
        date_trunc('minute', now() at time zone subscription.timezone)::time
      and (
        subscription.last_sent_on is null
        or subscription.last_sent_on < (now() at time zone subscription.timezone)::date
      )
    returning subscription.*
  )
  select * from due;
$$;

revoke all on function public.claim_due_push_notifications() from public, anon, authenticated;
grant execute on function public.claim_due_push_notifications() to service_role;
