-- Paid messaging, by mobile money: Botswana (men, Orange Money) and Zimbabwe (everyone, EcoCash).
--
-- The owner's rules:
--   * Joining, a profile, browsing and reading messages stay free for everyone.
--   * Men pay to SEND messages: P10 for 7 days or P30 for 30 days. This includes the first
--     100 members (the owner's decision: they joined free; messaging is a separate service).
--     Women (and everyone who is not "Man") send messages free.
--   * Payment is only possible where the owner has a payment method: Botswana for now.
--     Men elsewhere message free until their country is added (see the end of this file).
--   * Members who joined before this file was first applied get 7 days free.
--   * Every man who pays can send his first 3 messages free (pk_settings 'free_messages').
--     Messages to the official founder account (for example replying to the welcome message,
--     or asking for help) are always free and never use up the free messages.
--   * Each payment country has its own plan (pk_settings 'payment_plans'): who pays, prices,
--     currency, mobile-money service and the person paid. Botswana: men pay P10 / 7 days or
--     P30 / 30 days by Orange Money. Zimbabwe: everyone (women and men) pays $1 / 7 days or
--     $2 / 30 days by EcoCash, after the same 3 free messages, with Premium included.
--   * Premium (P20 for 30 days) for members in the Premium countries (Botswana): shown first in Discover,
--     see who liked you, and a crown badge (the rest is in supabase/premium.sql). Men with an
--     active messaging subscription have Premium included.
--
-- How a payment works: the member sends money by mobile money to the number on the
-- website's Subscribe page, then types the transaction ID there. The owner (or that country's
-- payment helper) checks it on the receiving phone and presses "Confirm". Nothing is charged
-- automatically and no card details are ever collected.
--
-- Safety of the rules:
--   * Members cannot give themselves paid or free time: those columns are set here
--     only (no column grants; a trigger overrides them on every new profile).
--   * "Pays for messages" is recorded once and stays even if the member later edits their
--     gender or country, so it cannot be avoided by changing a profile field. Only the owner
--     can clear it (for example a woman who picked "Man" by mistake):
--       update public.members set pays_for_messages = false where id = '<member id>';
--   * The check runs on the messages table itself, so every way of sending is covered. The
--     official founder account and the owner's test accounts are never asked to pay.
--
-- Apply after the other setup files. Additive and safe to rerun: no member, message, photo,
-- like or report is deleted. To switch paid messaging off again, run:
--   drop trigger if exists require_message_subscription on public.member_messages;
begin;

do $preflight$
begin
  if to_regclass('public.members') is null
     or to_regclass('public.member_messages') is null
     or to_regprocedure('public.current_member_id()') is null
     or not exists (select 1 from information_schema.columns
                    where table_schema = 'public' and table_name = 'members' and column_name = 'is_official') then
    raise exception 'Apply the earlier checked-in setup files first (including official_account.sql); no changes applied';
  end if;
end;
$preflight$;

-- Owner settings (read by the functions below; members cannot read or change them).
create table if not exists public.pk_settings (
  key text primary key,
  value jsonb not null,
  updated_at timestamptz not null default now()
);
alter table public.pk_settings enable row level security;
revoke all on public.pk_settings from public, anon, authenticated;
insert into public.pk_settings (key, value) values ('payment_countries', '["Botswana"]'::jsonb)
  on conflict (key) do nothing;
-- Plans per country. Prices in the country's currency; "premium" null = no separate Premium
-- (it comes with the subscription). The owner can edit this setting later with SQL.
insert into public.pk_settings (key, value) values ('payment_plans', '{
  "Botswana": {"who": "men", "currency": "BWP", "symbol": "P", "weekly": 10, "monthly": 30, "premium": 20,
               "method": "Orange Money", "payee_name": "Oteng Kgomanyane", "payee_number": "72 650 984"},
  "Zimbabwe": {"who": "everyone", "currency": "USD", "symbol": "$", "weekly": 1, "monthly": 2, "premium": null,
               "method": "EcoCash", "payee_name": "Ernest Mutambashora", "payee_number": "+263 77 257 0410"}
}'::jsonb) on conflict (key) do nothing;
-- Countries where Premium extras can be bought and "who liked you" is Premium-only.
insert into public.pk_settings (key, value) values ('premium_countries', '["Botswana"]'::jsonb)
  on conflict (key) do nothing;

alter table public.members add column if not exists founding_member boolean not null default false;
alter table public.members add column if not exists pays_for_messages boolean not null default false;
alter table public.members add column if not exists paid_until timestamptz;
alter table public.members add column if not exists free_until timestamptz;
alter table public.members add column if not exists premium_until timestamptz;
-- Owner-only: members who never pay (for example the people who collect payments), and the
-- moment from which a member's free messages are counted (null = all their messages count).
alter table public.members add column if not exists payment_exempt boolean not null default false;
alter table public.members add column if not exists free_messages_from timestamptz;
revoke update (founding_member, pays_for_messages, paid_until, free_until, premium_until, payment_exempt, free_messages_from)
  on public.members from public, anon, authenticated;

-- Countries where men from member 101 pay. ["*"] means everywhere.
create or replace function public.pk_payment_country(p_location text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select coalesce((select s.value ? '*' or s.value ? coalesce(p_location, '')
                   from public.pk_settings s where s.key = 'payment_countries'), false)
$$;
revoke all on function public.pk_payment_country(text) from public, anon, authenticated;

-- The plan for a member's country (null when payments are not taken there).
create or replace function public.pk_payment_plan(p_location text)
returns jsonb language sql stable security definer set search_path = ''
as $$
  select case when public.pk_payment_country(p_location)
              then (select s.value -> coalesce(p_location, '') from public.pk_settings s where s.key = 'payment_plans') end
$$;
revoke all on function public.pk_payment_plan(text) from public, anon, authenticated;

-- Who pays to send messages: in a payment country, men, or everyone where the plan says so.
create or replace function public.pk_pays_for(p_gender text, p_location text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select public.pk_payment_country(p_location)
     and (coalesce(public.pk_payment_plan(p_location) ->> 'who', 'men') = 'everyone' or p_gender = 'Man')
$$;
revoke all on function public.pk_pays_for(text, text) from public, anon, authenticated;

create or replace function public.pk_premium_country(p_location text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select coalesce((select s.value ? coalesce(p_location, '') from public.pk_settings s where s.key = 'premium_countries'), false)
$$;
revoke all on function public.pk_premium_country(text) from public, anon, authenticated;

-- Founding status and "pays for messages" for new profiles; members cannot set them.
create or replace function public.pk_member_billing_on_insert()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  -- founding_member comes from an earlier version of this file and no longer exempts anyone.
  new.founding_member := false;
  new.paid_until := null;
  new.free_until := null;
  new.pays_for_messages := public.pk_pays_for(new.gender, new.location);
  return new;
end;
$$;
revoke all on function public.pk_member_billing_on_insert() from public, anon, authenticated;
drop trigger if exists member_billing_on_insert on public.members;
create trigger member_billing_on_insert before insert on public.members
  for each row execute function public.pk_member_billing_on_insert();

-- Becoming a man in a payment country later (by editing the profile) also
-- records "pays for messages". Editing it away again never clears it.
create or replace function public.pk_member_billing_on_update()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if not new.pays_for_messages
     and public.pk_pays_for(new.gender, new.location)
     and (new.gender is distinct from old.gender or new.location is distinct from old.location) then
    new.pays_for_messages := true;
  end if;
  return new;
end;
$$;
revoke all on function public.pk_member_billing_on_update() from public, anon, authenticated;
drop trigger if exists member_billing_on_update on public.members;
create trigger member_billing_on_update before update of gender, location on public.members
  for each row execute function public.pk_member_billing_on_update();

-- First apply only: who pays, and 7 free days for everyone already here.
do $first_apply$
begin
  if not exists (select 1 from public.pk_settings where key = 'payments_started_at') then
    update public.members set pays_for_messages = true
    where public.pk_pays_for(gender, location);
    update public.members set free_until = now() + interval '7 days'
    where free_until is null;
    insert into public.pk_settings (key, value) values ('payments_started_at', to_jsonb(now()));
  end if;
end;
$first_apply$;

-- If an earlier version of this file (which let the first 100 members message free) was
-- already applied: those founding men now pay too, after 7 free days from today. Runs once.
do $founding_men_pay$
begin
  if not exists (select 1 from public.pk_settings where key = 'founding_members_pay') then
    update public.members
       set free_until = greatest(coalesce(free_until, now()), now() + interval '7 days')
     where founding_member and not pays_for_messages
       and gender = 'Man' and public.pk_payment_country(location);
    update public.members set pays_for_messages = true
     where not pays_for_messages and gender = 'Man' and public.pk_payment_country(location);
    insert into public.pk_settings (key, value) values ('founding_members_pay', to_jsonb(now()));
  end if;
end;
$founding_men_pay$;

-- Zimbabwe (December 2026): added to the payment countries once. Everyone there, women and men,
-- pays to send messages after their 3 free messages; no extra free days (the owner's choice).
do $zimbabwe$
begin
  if not exists (select 1 from public.pk_settings where key = 'zimbabwe_payments_started_at') then
    update public.pk_settings set value = value || '["Zimbabwe"]'::jsonb, updated_at = now()
     where key = 'payment_countries' and not (value ? 'Zimbabwe') and not (value ? '*');
    update public.members set pays_for_messages = true
     where not pays_for_messages and location = 'Zimbabwe' and public.pk_pays_for(gender, location);
    insert into public.pk_settings (key, value) values ('zimbabwe_payments_started_at', to_jsonb(now()));
  end if;
end;
$zimbabwe$;

-- Every man who pays can first send a few messages free (3 unless the owner changes
-- pk_settings 'free_messages'), so he can see that women reply before he subscribes.
-- Every message he has ever sent to a member counts, so the allowance is used once; messages
-- to the official founder account do not count.
insert into public.pk_settings (key, value) values ('free_messages', '3'::jsonb)
  on conflict (key) do nothing;
create or replace function public.pk_free_messages_left(p_member_id uuid)
returns integer language sql stable security definer set search_path = ''
as $$
  select greatest(0,
    coalesce((select (s.value #>> '{}')::integer from public.pk_settings s where s.key = 'free_messages'), 3)
    - (select count(*)::integer from public.member_messages mm
       join public.members them on them.id = mm.recipient_member_id
       where mm.sender_member_id = p_member_id and not coalesce(them.is_official, false)
         and mm.created_at >= coalesce((select me.free_messages_from from public.members me where me.id = p_member_id), '-infinity')))
$$;
revoke all on function public.pk_free_messages_left(uuid) from public, anon, authenticated;


create or replace function public.pk_require_message_subscription()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  -- Writing to the official founder account (thanks, questions, help) is always free.
  if exists (select 1 from public.members o where o.id = new.recipient_member_id and coalesce(o.is_official, false)) then
    return new;
  end if;
  if public.pk_must_pay(new.sender_member_id) then
    raise exception 'Subscribe to send messages. Open the Subscribe page to choose a weekly or monthly plan.'
      using errcode = 'PK402';
  end if;
  return new;
end;
$$;
revoke all on function public.pk_require_message_subscription() from public, anon, authenticated;
drop trigger if exists require_message_subscription on public.member_messages;
create trigger require_message_subscription before insert on public.member_messages
  for each row execute function public.pk_require_message_subscription();

-- Payments members report, for the owner to confirm.
create table if not exists public.member_payments (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references public.members(id) on delete cascade,
  plan text not null check (plan in ('weekly', 'monthly', 'premium')),
  amount_pula integer,
  amount numeric(10, 2),
  currency text,
  country text,
  reference text not null check (length(reference) between 4 and 40),
  payer_phone text not null check (payer_phone ~ '^\+?[0-9]{7,15}$'),
  status text not null default 'pending' check (status in ('pending', 'confirmed', 'rejected')),
  owner_note text check (owner_note is null or length(owner_note) <= 300),
  created_at timestamptz not null default now(),
  decided_at timestamptz
);
-- Tables made by an earlier version of this file accept the Premium plan too.
alter table public.member_payments drop constraint if exists member_payments_plan_check;
alter table public.member_payments add constraint member_payments_plan_check check (plan in ('weekly', 'monthly', 'premium'));
alter table public.member_payments drop constraint if exists member_payments_amount_pula_check;
-- Amounts in any country's currency (amount_pula is kept for Botswana payments made earlier).
alter table public.member_payments add column if not exists amount numeric(10, 2);
alter table public.member_payments add column if not exists currency text;
alter table public.member_payments add column if not exists country text;
alter table public.member_payments alter column amount_pula drop not null;
update public.member_payments set amount = amount_pula, currency = 'BWP', country = 'Botswana'
 where amount is null and amount_pula is not null;
-- Members may type just the last 6 characters of a long transaction ID, so the same short code
-- can (rarely) belong to two different payments: the duplicate check in submit_member_payment
-- compares it with the phone number too, instead of a unique index.
drop index if exists public.member_payments_reference_key;
create index if not exists member_payments_reference_tail_idx on public.member_payments (right(upper(reference), 6));
create index if not exists member_payments_member_idx on public.member_payments (member_id, created_at desc);
alter table public.member_payments enable row level security;
revoke all on public.member_payments from public, anon, authenticated;
grant select on public.member_payments to authenticated;
-- The signed-in member's own profile id, for the read rule below (reveals nothing else).
create or replace function public.pk_my_member_id()
returns uuid language sql stable security definer set search_path = ''
as $$ select public.current_member_id() $$;
revoke all on function public.pk_my_member_id() from public, anon;
grant execute on function public.pk_my_member_id() to authenticated;
drop policy if exists "members read their own payments" on public.member_payments;
create policy "members read their own payments" on public.member_payments
  for select to authenticated using (member_id = public.pk_my_member_id());

-- Instant access ("chat first, check later"): in countries whose plan has "instant_access",
-- a member who reports a payment may chat at once for up to 24 hours while the payment is
-- checked. Confirming gives the full plan; "not found" stops it straight away. Members with a
-- payment marked "not found" in the last 30 days wait for confirmation instead.
alter table public.member_payments add column if not exists provisional_until timestamptz;

-- True when this member must have a subscription to send a message right now.
create or replace function public.pk_must_pay(p_member_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
  select coalesce((
    select m.pays_for_messages and not m.payment_exempt
       and not coalesce(m.is_official, false) and not coalesce(m.is_test_account, false)
       and coalesce(m.paid_until, '-infinity') <= now()
       and coalesce(m.free_until, '-infinity') <= now()
       and public.pk_free_messages_left(m.id) = 0
       and not exists (select 1 from public.member_payments p
                       where p.member_id = m.id and p.status = 'pending' and p.provisional_until > now())
    from public.members m where m.id = p_member_id), false)
$$;
revoke all on function public.pk_must_pay(uuid) from public, anon, authenticated;

-- Which mobile-money service a payment was made with (a country can offer several, listed in
-- its plan's "options"), so the person confirming knows which SMS to look for.
alter table public.member_payments add column if not exists pay_method text;

-- A member reports a mobile-money payment (the owner or a payment helper confirms it later).
drop function if exists public.submit_member_payment(text, text, text);
create or replace function public.submit_member_payment(p_plan text, p_reference text, p_payer_phone text,
                                                        p_pay_method text default null)
returns uuid language plpgsql volatile security definer set search_path = ''
as $$
declare
  me uuid := public.current_member_id();
  my_location text := (select m.location from public.members m where m.id = public.current_member_id());
  plan jsonb := public.pk_payment_plan(my_location);
  price numeric;
  ref text := upper(regexp_replace(coalesce(p_reference, ''), '\s+', '', 'g'));
  phone text := regexp_replace(coalesce(p_payer_phone, ''), '[\s()-]+', '', 'g');
  method text;
  new_id uuid;
begin
  if me is null then
    raise exception 'Sign in first.' using errcode = '42501';
  end if;
  if plan is null then
    raise exception 'Payments are not available in your country yet.' using errcode = '22023';
  end if;
  if p_plan not in ('weekly', 'monthly', 'premium') then
    raise exception 'Choose the weekly or monthly plan.' using errcode = '22023';
  end if;
  price := nullif(plan ->> p_plan, '')::numeric;
  if price is null then
    raise exception 'That plan is not available in your country.' using errcode = '22023';
  end if;
  -- The service used: one of the plan's options when it has several, otherwise its only one.
  if jsonb_typeof(plan -> 'options') = 'array' then
    select o ->> 'method' into method from jsonb_array_elements(plan -> 'options') o
     where o ->> 'method' = coalesce(p_pay_method, plan -> 'options' -> 0 ->> 'method');
    if method is null then
      raise exception 'Choose how you paid.' using errcode = '22023';
    end if;
  else
    method := plan ->> 'method';
  end if;
  if ref !~ '^[A-Z0-9.\-]{4,40}$' then
    raise exception 'Enter the transaction ID from your payment SMS (the last 6 characters are enough).' using errcode = '22023';
  end if;
  if phone !~ '^\+?[0-9]{7,15}$' then
    raise exception 'Enter the phone number you paid from.' using errcode = '22023';
  end if;
  if (select count(*) from public.member_payments p where p.member_id = me and p.status = 'pending') >= 3 then
    raise exception 'You already have payments waiting to be confirmed. We will check them soon.' using errcode = '54000';
  end if;
  -- The same payment cannot be reported twice: the same full ID, or the same last 6 characters
  -- from the same phone. A payment that was marked "not found" may be reported again.
  if exists (select 1 from public.member_payments p
             where p.status <> 'rejected'
               and ((length(ref) > 8 and upper(p.reference) = ref)
                    or (p.payer_phone = phone and right(upper(p.reference), 6) = right(ref, 6)))) then
    raise exception 'This transaction ID has already been submitted.' using errcode = '23505';
  end if;
  insert into public.member_payments (member_id, plan, amount_pula, amount, currency, country, reference, payer_phone, pay_method, provisional_until)
  values (me, p_plan, case when plan ->> 'currency' = 'BWP' then price::integer end, price, plan ->> 'currency', my_location, ref, phone, method,
          case when coalesce((plan ->> 'instant_access')::boolean, false) and p_plan <> 'premium'
                    and not exists (select 1 from public.member_payments old
                                    where old.member_id = me and old.status = 'rejected'
                                      and old.decided_at > now() - interval '30 days')
               then now() + interval '24 hours' end)
  returning id into new_id;
  return new_id;
end;
$$;
revoke all on function public.submit_member_payment(text, text, text, text) from public, anon;
grant execute on function public.submit_member_payment(text, text, text, text) to authenticated;

-- Premium starts when men in Botswana start paying (the end of the 7 free days), unless the
-- owner sets pk_settings 'premium_from'. Before that, nobody is asked for Premium.
insert into public.pk_settings (key, value)
select 'premium_from', to_jsonb((s.value #>> '{}')::timestamptz + interval '7 days')
from public.pk_settings s where s.key = 'payments_started_at'
on conflict (key) do nothing;

-- Premium: bought (premium_until) or included with an active messaging subscription.
create or replace function public.pk_is_premium(p_member_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
  select coalesce((select coalesce(m.premium_until, '-infinity') > now() or coalesce(m.paid_until, '-infinity') > now()
                   from public.members m where m.id = p_member_id), false)
$$;
revoke all on function public.pk_is_premium(uuid) from public, anon, authenticated;

-- True when Premium-only extras are locked for this member: Premium has started, the member
-- lives where Premium can be bought, and has not got it. Everyone else keeps them free.
create or replace function public.pk_premium_locked(p_member_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
  select coalesce((
    select now() >= coalesce((select (s.value #>> '{}')::timestamptz from public.pk_settings s where s.key = 'premium_from'), 'infinity')
       and public.pk_premium_country(m.location)
       and not coalesce(m.is_official, false) and not coalesce(m.is_test_account, false)
       and not public.pk_is_premium(m.id)
    from public.members m where m.id = p_member_id), false)
$$;
revoke all on function public.pk_premium_locked(uuid) from public, anon, authenticated;

-- What the signed-in member needs to know: whether they must pay, until when they can send.
drop function if exists public.my_subscription();
create or replace function public.my_subscription()
returns table (must_pay boolean, pays_for_messages boolean,
               paid_until timestamptz, free_until timestamptz, pending_payments integer,
               free_messages_left integer, is_premium boolean, premium_until timestamptz,
               premium_available boolean, premium_from timestamptz,
               pay_country text, pay_symbol text, price_weekly numeric, price_monthly numeric,
               price_premium numeric, pay_method text, payee_name text, payee_number text,
               pay_merchant boolean, instant_until timestamptz, pay_options jsonb)
language sql stable security definer set search_path = ''
as $$
  select public.pk_must_pay(m.id), m.pays_for_messages and not m.payment_exempt and not coalesce(m.is_official, false)
           and not coalesce(m.is_test_account, false),
         m.paid_until, m.free_until,
         (select count(*)::integer from public.member_payments p where p.member_id = m.id and p.status = 'pending'),
         public.pk_free_messages_left(m.id),
         public.pk_is_premium(m.id), m.premium_until,
         public.pk_premium_country(m.location) and nullif(public.pk_payment_plan(m.location) ->> 'premium', '') is not null
           and not coalesce(m.is_official, false) and not coalesce(m.is_test_account, false),
         (select (s.value #>> '{}')::timestamptz from public.pk_settings s where s.key = 'premium_from'),
         case when public.pk_payment_plan(m.location) is not null then m.location end,
         public.pk_payment_plan(m.location) ->> 'symbol',
         nullif(public.pk_payment_plan(m.location) ->> 'weekly', '')::numeric,
         nullif(public.pk_payment_plan(m.location) ->> 'monthly', '')::numeric,
         nullif(public.pk_payment_plan(m.location) ->> 'premium', '')::numeric,
         public.pk_payment_plan(m.location) ->> 'method',
         public.pk_payment_plan(m.location) ->> 'payee_name',
         public.pk_payment_plan(m.location) ->> 'payee_number',
         coalesce((public.pk_payment_plan(m.location) ->> 'merchant')::boolean, false),
         (select max(p.provisional_until) from public.member_payments p
           where p.member_id = m.id and p.status = 'pending' and p.provisional_until > now()),
         public.pk_payment_plan(m.location) -> 'options'
  from public.members m where m.id = public.current_member_id()
$$;
revoke all on function public.my_subscription() from public, anon;
grant execute on function public.my_subscription() to authenticated;

-- Owner actions (called only by the admin-members Edge Function with the service key).
create or replace function public.pk_confirm_member_payment(p_payment_id uuid)
returns table (member_id uuid, paid_until timestamptz)
language plpgsql volatile security definer set search_path = ''
as $$
declare
  pay public.member_payments;
begin
  select * into pay from public.member_payments p where p.id = p_payment_id for update;
  if pay.id is null then
    raise exception 'Payment not found.' using errcode = 'P0002';
  end if;
  if pay.status <> 'pending' then
    raise exception 'This payment was already %.', pay.status using errcode = '22023';
  end if;
  update public.member_payments p set status = 'confirmed', decided_at = now() where p.id = pay.id;
  if pay.plan = 'premium' then
    return query
    update public.members m
       set premium_until = greatest(now(), coalesce(m.premium_until, now())) + interval '30 days'
     where m.id = pay.member_id
    returning m.id, m.premium_until;
    return;
  end if;
  return query
  update public.members m
     set paid_until = greatest(now(), coalesce(m.paid_until, now()))
                      + case pay.plan when 'weekly' then interval '7 days' else interval '30 days' end
   where m.id = pay.member_id
  returning m.id, m.paid_until;
end;
$$;
revoke all on function public.pk_confirm_member_payment(uuid) from public, anon, authenticated;
grant execute on function public.pk_confirm_member_payment(uuid) to service_role;

create or replace function public.pk_reject_member_payment(p_payment_id uuid, p_note text)
returns void language plpgsql volatile security definer set search_path = ''
as $$
begin
  update public.member_payments p
     set status = 'rejected', decided_at = now(), owner_note = left(nullif(trim(coalesce(p_note, '')), ''), 300)
   where p.id = p_payment_id and p.status = 'pending';
  if not found then
    raise exception 'Payment not found or already decided.' using errcode = 'P0002';
  end if;
end;
$$;
revoke all on function public.pk_reject_member_payment(uuid, text) from public, anon, authenticated;
grant execute on function public.pk_reject_member_payment(uuid, text) to service_role;
grant select on public.member_payments to service_role;
grant select, update on public.pk_settings to service_role;

-- Payment helpers per country. The helper named earlier for all payments (Oteng, Orange Money
-- in Botswana) becomes the Botswana helper, so she sees only Botswana payments. Runs once.
do $helpers$
begin
  if not exists (select 1 from public.pk_settings where key = 'payment_helper_countries') then
    insert into public.pk_settings (key, value)
    select 'payment_helper_countries', jsonb_build_object('Botswana', coalesce(
      (select s.value from public.pk_settings s where s.key = 'payment_helpers'), '[]'::jsonb), 'Zimbabwe', '[]'::jsonb);
    delete from public.pk_settings where key = 'payment_helpers';
  end if;
end;
$helpers$;

commit;

-- To take payments in another country, add its plan to 'payment_plans' and its name to
-- 'payment_countries', then mark who pays (new members are covered automatically):
--   update public.members set pays_for_messages = true where public.pk_pays_for(gender, location);

-- Payment helpers: people (for example the holder of the Orange Money phone) who may confirm
-- or reject payments on pkconnectonline.com/admin/payments.html, and nothing else. They sign
-- in with their own account (Supabase > Authentication > Users > Invite user). To set them:
--   insert into public.pk_settings (key, value) values ('payment_helpers', '["helper@example.com"]')
--   on conflict (key) do update set value = excluded.value, updated_at = now();
-- To remove all helpers:  delete from public.pk_settings where key = 'payment_helpers';
-- Helpers for ONE country see and confirm only that country's payments:
--   update public.pk_settings set value = jsonb_set(value, '{Zimbabwe}', '["ernest@example.com"]')
--   where key = 'payment_helper_countries';
