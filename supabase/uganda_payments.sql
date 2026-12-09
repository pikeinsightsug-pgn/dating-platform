-- Uganda payments (December 2026): MTN MoMo Pay (merchant code 25591905) or Airtel Money Pay
-- (merchant code 7336556), both collected by JOAN.
-- The owner's rules for Uganda, like Botswana:
--   * Joining, browsing and reading messages stay free.
--   * Everyone (women and men, since December 2026) sends 3 messages free, then subscribes:
--     UGX 3,000 for 7 days or UGX 8,000 for 30 days. JoJo and Flavia never pay.
--     The subscription includes Premium (there is no separate Premium price in Uganda).
--   * Members already in Uganda when this file is first applied get 7 free days first.
-- Instant access: after reporting a payment, a man may chat at once for up to 24 hours while it
-- is checked; "not found" stops it straight away.
-- Members pay on the Subscribe page: dial *165# > MoMo Pay > merchant code 25591905, then type
-- the transaction ID (or its last 6 characters). The owner, or a Uganda payment helper,
-- confirms each payment.
--
-- Apply after member_subscriptions.sql. The switch-on runs once (safe to rerun). To change the
-- prices later, for example:
--   update public.pk_settings set value = jsonb_set(value, '{Uganda,weekly}', '3000')
--   where key = 'payment_plans';
-- To add a Uganda payment helper (after they have an account):
--   update public.pk_settings set value = jsonb_set(value, '{Uganda}', '["helper@example.com"]')
--   where key = 'payment_helper_countries';
begin;

do $preflight$
begin
  if to_regprocedure('public.pk_payment_plan(text)') is null
     or to_regprocedure('public.pk_pays_for(text,text)') is null
     or not exists (select 1 from pg_proc p where p.proname = 'my_subscription'
                    and pg_get_function_result(p.oid) like '%pay_merchant%') then
    raise exception 'Apply the latest supabase/member_subscriptions.sql first; no changes applied';
  end if;
end;
$preflight$;

do $uganda$
begin
  if not exists (select 1 from public.pk_settings where key = 'uganda_payments_started_at') then
    update public.pk_settings
       set value = jsonb_set(value, '{Uganda}', '{"who": "men", "currency": "UGX", "symbol": "UGX ",
             "weekly": 3000, "monthly": 8000, "premium": null, "method": "MTN MoMo Pay",
             "payee_name": "JOAN", "payee_number": "25591905", "merchant": true}'::jsonb), updated_at = now()
     where key = 'payment_plans';
    update public.pk_settings set value = value || '["Uganda"]'::jsonb, updated_at = now()
     where key = 'payment_countries' and not (value ? 'Uganda') and not (value ? '*');
    update public.pk_settings set value = value || '{"Uganda": []}'::jsonb, updated_at = now()
     where key = 'payment_helper_countries' and not (value ? 'Uganda');
    -- Members already in Uganda: 7 free days first.
    update public.members
       set free_until = greatest(coalesce(free_until, now()), now() + interval '7 days')
     where location = 'Uganda';
    update public.members set pays_for_messages = true
     where not pays_for_messages and location = 'Uganda' and public.pk_pays_for(gender, location);
    insert into public.pk_settings (key, value) values ('uganda_payments_started_at', to_jsonb(now()));
  end if;
end;
$uganda$;

-- "Chat first, check later" in Uganda: a man who reports a MoMo payment may chat at once for up
-- to 24 hours while it is checked (see member_subscriptions.sql). Set once; to switch it off:
--   update public.pk_settings set value = jsonb_set(value, '{Uganda,instant_access}', 'false')
--   where key = 'payment_plans';
update public.pk_settings
   set value = jsonb_set(value, '{Uganda,instant_access}', 'true'), updated_at = now()
 where key = 'payment_plans' and value ? 'Uganda' and not ((value -> 'Uganda') ? 'instant_access');

-- Two ways to pay in Uganda (December 2026): MTN MoMo Pay and Airtel Money Pay, both collected by
-- JOAN. The member chooses one on the Subscribe page; the payment records which, so the helper
-- knows which SMS to check. Rerunning keeps these settings up to date.
update public.pk_settings
   set value = jsonb_set(value, '{Uganda,options}', '[
         {"method": "MTN MoMo Pay", "dial": "*165#", "menu": "MoMo Pay", "payee_number": "25591905", "payee_name": "JOAN"},
         {"method": "Airtel Money Pay", "dial": "*185#", "menu": "Airtel Money Pay", "payee_number": "7336556", "payee_name": "JOAN"}
       ]'::jsonb), updated_at = now()
 where key = 'payment_plans' and value ? 'Uganda';

-- December 2026, the owner's new rule for Uganda: everyone (women and men, new and old) sends 3
-- free messages counted from the moment this runs, then needs a subscription. The 7 free days
-- given earlier end now. JoJo and Flavia (who help run P.K CONNECT in Uganda) never pay.
-- Runs once (key 'uganda_everyone_pays_at').
do $everyone$
begin
  if not exists (select 1 from public.pk_settings where key = 'uganda_everyone_pays_at') then
    update public.pk_settings
       set value = jsonb_set(value, '{Uganda,who}', '"everyone"'), updated_at = now()
     where key = 'payment_plans' and value ? 'Uganda';
    update public.members
       set pays_for_messages = true, free_messages_from = now(),
           free_until = case when free_until > now() then now() else free_until end
     where location = 'Uganda';
    update public.members m set payment_exempt = true
      from auth.users u
     where u.id = m.user_id and lower(u.email) = 'joanadong90@gmail.com';
    update public.members set payment_exempt = true
     where location = 'Uganda' and (first_name ilike 'flavia%' or first_name ilike 'jojo%');
    insert into public.pk_settings (key, value) values ('uganda_everyone_pays_at', to_jsonb(now()));
  end if;
end;
$everyone$;

commit;
