-- Referral rewards: free days for inviting friends who subscribe.
--
-- Builds on invites.sql (who invited whom) and member_subscriptions.sql (Orange Money plans).
-- When the owner (or a payment helper) confirms a member's FIRST payment, and that member
-- joined through someone's invite link:
--   * the inviter gets 7 free messaging days (pk_settings 'referral_reward_days'), and
--   * the new member gets 3 extra days on top of the plan they paid for
--     (pk_settings 'referral_welcome_days').
--
-- The rules that keep it fair:
--   * One level only. Nobody earns anything from their friend's friends.
--   * Rewards are free time on P.K Connect, never cash.
--   * Only a real payment the owner has confirmed counts, so fake sign-ups earn nothing.
--   * Each invited friend gives a reward once, ever (even if they pay many times).
--   * At most 5 rewards per inviter in any 30 days (pk_settings 'referral_monthly_cap').
--   * No reward when the friend paid from the same phone number as one of the inviter's own
--     payments (one person with two accounts), when the inviter is banned, or for test accounts.
--   * Members cannot create or change rewards themselves; only the trigger below does.
--
-- Apply after invites.sql and member_subscriptions.sql. Additive and safe to rerun.
-- To switch rewards off:  drop trigger if exists referral_reward_on_payment on public.member_payments;
begin;

do $preflight$
begin
  if to_regclass('public.member_payments') is null
     or to_regprocedure('public.current_member_id()') is null
     or not exists (select 1 from information_schema.columns
                    where table_schema = 'public' and table_name = 'members' and column_name = 'invited_by') then
    raise exception 'Apply invites.sql and member_subscriptions.sql first; no changes applied';
  end if;
end;
$preflight$;

insert into public.pk_settings (key, value) values
  ('referral_reward_days', '7'::jsonb),
  ('referral_welcome_days', '3'::jsonb),
  ('referral_monthly_cap', '5'::jsonb)
on conflict (key) do nothing;

create or replace function public.pk_setting_int(p_key text, p_default integer)
returns integer language sql stable security definer set search_path = ''
as $$
  select coalesce((select (s.value #>> '{}')::integer from public.pk_settings s where s.key = p_key), p_default)
$$;
revoke all on function public.pk_setting_int(text, integer) from public, anon, authenticated;

-- One row per invited friend who paid. status says whether the inviter was rewarded.
create table if not exists public.referral_rewards (
  id uuid primary key default gen_random_uuid(),
  inviter_id uuid not null references public.members(id) on delete cascade,
  invited_id uuid not null references public.members(id) on delete cascade,
  payment_id uuid references public.member_payments(id) on delete set null,
  status text not null check (status in ('rewarded', 'over_cap', 'same_phone', 'not_eligible')),
  inviter_days integer not null default 0,
  welcome_days integer not null default 0,
  created_at timestamptz not null default now()
);
create unique index if not exists referral_rewards_invited_key on public.referral_rewards (invited_id);
create index if not exists referral_rewards_inviter_idx on public.referral_rewards (inviter_id, created_at desc);
alter table public.referral_rewards enable row level security;
revoke all on public.referral_rewards from public, anon, authenticated;
grant select on public.referral_rewards to service_role;

create or replace function public.pk_referral_reward_on_payment()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  friend public.members%rowtype;
  inviter jsonb;
  outcome text := 'rewarded';
  reward_days integer := greatest(0, public.pk_setting_int('referral_reward_days', 7));
  welcome_days integer := greatest(0, public.pk_setting_int('referral_welcome_days', 3));
  cap integer := greatest(0, public.pk_setting_int('referral_monthly_cap', 5));
begin
  if new.status <> 'confirmed' or old.status = 'confirmed' then
    return new;
  end if;
  select * into friend from public.members where id = new.member_id;
  if friend.id is null or friend.invited_by is null or friend.invited_by = friend.id
     or exists (select 1 from public.referral_rewards r where r.invited_id = friend.id) then
    return new;
  end if;
  -- Read the inviter as JSON so optional columns (banned, is_test_account) need not exist.
  select to_jsonb(m) into inviter from public.members m where m.id = friend.invited_by;
  if inviter is null then
    return new;
  end if;

  if coalesce((inviter->>'banned')::boolean, false) or coalesce((inviter->>'is_test_account')::boolean, false)
     or coalesce((to_jsonb(friend)->>'is_test_account')::boolean, false) then
    outcome := 'not_eligible';
  elsif exists (select 1 from public.member_payments p
                where p.member_id = friend.invited_by
                  and regexp_replace(p.payer_phone, '^\+?(267)?', '') = regexp_replace(new.payer_phone, '^\+?(267)?', '')) then
    outcome := 'same_phone';
  elsif (select count(*) from public.referral_rewards r
         where r.inviter_id = friend.invited_by and r.status = 'rewarded'
           and r.created_at > now() - interval '30 days') >= cap then
    outcome := 'over_cap';
  end if;

  insert into public.referral_rewards (inviter_id, invited_id, payment_id, status, inviter_days, welcome_days)
  values (friend.invited_by, friend.id, new.id, outcome,
          case when outcome = 'rewarded' then reward_days else 0 end,
          case when outcome in ('rewarded', 'over_cap') then welcome_days else 0 end)
  on conflict (invited_id) do nothing;
  if not found then
    return new;
  end if;

  if outcome = 'rewarded' and reward_days > 0 then
    update public.members m
       set free_until = greatest(now(), coalesce(m.free_until, now())) + make_interval(days => reward_days)
     where m.id = friend.invited_by;
  end if;
  -- The friend still gets the welcome days when the inviter is over the monthly cap.
  -- Added to paid time: pk_confirm_member_payment then adds the plan on top (P10 = 10 days).
  if outcome in ('rewarded', 'over_cap') and welcome_days > 0 then
    update public.members m
       set paid_until = greatest(now(), coalesce(m.paid_until, now())) + make_interval(days => welcome_days)
     where m.id = friend.id;
  end if;
  return new;
end;
$$;
revoke all on function public.pk_referral_reward_on_payment() from public, anon, authenticated;
drop trigger if exists referral_reward_on_payment on public.member_payments;
create trigger referral_reward_on_payment after update of status on public.member_payments
  for each row execute function public.pk_referral_reward_on_payment();

-- What the signed-in member sees on the dashboard invite card.
create or replace function public.my_referral_rewards()
returns table (friends_joined integer, friends_subscribed integer, rewards_earned integer,
               days_earned integer, reward_days integer, welcome_days integer, earns_free_days boolean)
language sql stable security definer set search_path = ''
as $$
  select (select count(*)::integer from public.members f where f.invited_by = m.id),
         (select count(*)::integer from public.referral_rewards r where r.inviter_id = m.id),
         (select count(*)::integer from public.referral_rewards r where r.inviter_id = m.id and r.status = 'rewarded'),
         (select coalesce(sum(r.inviter_days), 0)::integer from public.referral_rewards r where r.inviter_id = m.id),
         public.pk_setting_int('referral_reward_days', 7),
         public.pk_setting_int('referral_welcome_days', 3),
         m.pays_for_messages and not coalesce(m.is_official, false)
  from public.members m where m.id = public.current_member_id()
$$;
revoke all on function public.my_referral_rewards() from public, anon;
grant execute on function public.my_referral_rewards() to authenticated;

commit;

-- Owner: see every referral and its outcome (Supabase SQL Editor):
--   select r.created_at, i.first_name as inviter, f.first_name as friend, r.status, r.inviter_days, r.welcome_days
--   from public.referral_rewards r join public.members i on i.id = r.inviter_id join public.members f on f.id = r.invited_id
--   order by r.created_at desc;
-- Change the rewards (example: 14 days for the inviter):
--   update public.pk_settings set value = '14', updated_at = now() where key = 'referral_reward_days';
