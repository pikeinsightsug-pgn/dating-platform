-- Zimbabwe: messaging is free again, and Ernest is no longer the Zimbabwe payment helper
-- (December 2026, the owner's choice until a new person takes payments there).
-- Safe to run more than once. Run AFTER supabase/member_subscriptions.sql.
--   * Zimbabwe is taken off the payment countries: new members there message free.
--   * Every member in Zimbabwe stops paying for messages. Anyone who already paid keeps
--     their paid days and Premium; nothing is deleted, payments stay in the console.
--   * The Zimbabwe helper list is emptied, so Ernest sees no payments.
-- To take payments in Zimbabwe again later, with a new helper:
--   update public.pk_settings set value = value || '["Zimbabwe"]'::jsonb where key = 'payment_countries';
--   update public.pk_settings set value = jsonb_set(value, '{Zimbabwe}', '["new-helper@example.com"]')
--    where key = 'payment_helper_countries';
--   update public.members set pays_for_messages = true where location = 'Zimbabwe';
begin;

update public.pk_settings set value = value - 'Zimbabwe', updated_at = now()
 where key = 'payment_countries' and value ? 'Zimbabwe';

update public.pk_settings set value = jsonb_set(value, '{Zimbabwe}', '[]'::jsonb), updated_at = now()
 where key = 'payment_helper_countries' and value -> 'Zimbabwe' is distinct from '[]'::jsonb;

update public.members set pays_for_messages = false
 where location = 'Zimbabwe' and pays_for_messages;

commit;
