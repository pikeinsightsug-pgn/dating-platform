-- Behavioural tests for supabase/renewal_and_reply_reminders.sql (synthetic data only).
\set ON_ERROR_STOP 1
\set QUIET 1
delete from net.sent;
insert into vault.decrypted_secrets (name, decrypted_secret) values ('brevo_api_key', 'test-brevo-key'), ('onesignal_rest_api_key', 'test-push-key')
  on conflict (name) do nothing;
-- Only these people take part.
update members set paid_until = null, premium_until = null;
insert into unread_email_state (member_id, last_reply_reminder_at) select id, now() from members
  on conflict (member_id) do update set last_reply_reminder_at = now();
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
 ('afafafaf-0000-4000-8000-000000000001', 'rr-kgosi@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Kgosi","age":31,"gender":"Man","location":"Botswana","city":"Gaborone","relationship_goal":"Marriage","bio":"x"}'),
 ('afafafaf-0000-4000-8000-000000000002', 'rr-rudo@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Rudo","age":27,"gender":"Woman","location":"Zimbabwe","city":"Harare","relationship_goal":"Marriage","bio":"x"}'),
 ('afafafaf-0000-4000-8000-000000000003', 'rr-naledi@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Naledi","age":28,"gender":"Woman","location":"Botswana","city":"Gaborone","relationship_goal":"Marriage","bio":"x"}'),
 ('afafafaf-0000-4000-8000-000000000004', 'rr-tendai@test.invalid', now(), '{"profile_type":"member_registration","first_name":"Tendai","age":33,"gender":"Man","location":"Zimbabwe","city":"Bulawayo","relationship_goal":"Marriage","bio":"x"}');
update members set approved = true where user_id::text like 'afafafaf-%';
\set kgosi `echo "(select id from members where user_id = 'afafafaf-0000-4000-8000-000000000001')"`
\set rudo `echo "(select id from members where user_id = 'afafafaf-0000-4000-8000-000000000002')"`
\set naledi `echo "(select id from members where user_id = 'afafafaf-0000-4000-8000-000000000003')"`
\set tendai `echo "(select id from members where user_id = 'afafafaf-0000-4000-8000-000000000004')"`

-- Renewal: Kgosi (Botswana) ends in 10 hours, Rudo (Zimbabwe) in 20 hours, Tendai in 5 days.
update members set paid_until = now() + interval '10 hours' where id = :kgosi;
update members set paid_until = now() + interval '20 hours' where id = :rudo;
update members set paid_until = now() + interval '5 days' where id = :tendai;
select t_assert(send_renewal_reminders() = 2, 'RENEWAL: the two members whose subscription ends within a day are reminded');
select t_assert((select count(*) = 1 from net.sent where url like '%brevo%' and body->'to'->0->>'email' = 'rr-kgosi@test.invalid'
                   and body->>'subject' = 'Kgosi, your P.K Connect subscription ends tomorrow ⏰'
                   and body->>'htmlContent' like '%P10 for 7 days or P30 for 30 days%' and body->>'htmlContent' like '%Orange Money%'),
  'RENEWAL: Kgosi is told the Botswana prices and Orange Money');
select t_assert((select count(*) = 1 from net.sent where url like '%brevo%' and body->'to'->0->>'email' = 'rr-rudo@test.invalid'
                   and body->>'htmlContent' like '%$1 for 7 days or $2 for 30 days%' and body->>'htmlContent' like '%EcoCash%'),
  'RENEWAL: Rudo is told the Zimbabwe prices and EcoCash');
select t_assert((select count(*) = 2 from net.sent where url like '%onesignal%' and body->>'url' like '%upgrade.html'), 'RENEWAL: and both get a phone notification');
select t_assert(send_renewal_reminders() = 0, 'RENEWAL: only once per subscription period');
update members set paid_until = now() + interval '7 days 5 hours' where id = :kgosi;
update members set paid_until = now() + interval '5 hours' where id = :kgosi;
select t_assert(send_renewal_reminders() = 1, 'RENEWAL: after he renews, the next period gets its own reminder');
update members set paid_until = null, premium_until = now() + interval '8 hours' where id = :naledi;
select t_assert(send_renewal_reminders() = 1, 'RENEWAL: a Premium-only member whose Premium ends tomorrow is reminded');
select t_assert((select body->>'subject' like '%your P.K Connect Premium ends tomorrow%' and body->>'htmlContent' like '%Renew Premium for P20 for 30 days%'
                 from net.sent where body->'to'->0->>'email' = 'rr-naledi@test.invalid'),
  'RENEWAL: about Premium, with the Premium price');

-- Reply reminders: men wrote to Naledi and Rudo; Naledi answered Tendai but not Kgosi.
delete from net.sent;
update members set paid_until = now() + interval '30 days' where user_id::text like 'afafafaf-%';
update unread_email_state set last_reply_reminder_at = null where member_id in (:naledi, :rudo, :kgosi, :tendai);
-- Written as if sent at those times (skipping the live checks on new messages).
set session_replication_role = replica;
insert into member_messages (sender_member_id, recipient_member_id, body, created_at) values
  (:kgosi, :naledi, 'Hello Naledi', now() - interval '2 days'),
  (:tendai, :naledi, 'Hi Naledi', now() - interval '2 days'),
  (:naledi, :tendai, 'Hi Tendai!', now() - interval '1 day'),
  (:kgosi, :rudo, 'Hello Rudo', now() - interval '20 hours'),
  (:tendai, :rudo, 'Hi Rudo', now() - interval '3 hours');
set session_replication_role = origin;
select t_assert(send_reply_reminders() = 2, 'REPLY: women with a message waiting over 12 hours are reminded');
select t_assert((select body->>'subject' = 'Naledi, 1 person is waiting for your reply 💬' from net.sent where body->'to'->0->>'email' = 'rr-naledi@test.invalid'),
  'REPLY: Naledi is told 1 person is waiting (she already answered the other)');
select t_assert((select body->>'subject' = 'Rudo, 1 person is waiting for your reply 💬' from net.sent where body->'to'->0->>'email' = 'rr-rudo@test.invalid'),
  'REPLY: a message from 3 hours ago is not counted yet');
select t_assert((select bool_and(body->>'htmlContent' not like '%Hello%' and body->>'htmlContent' not like '%Kgosi%') from net.sent where url like '%brevo%'),
  'REPLY: no message text or sender names in the email');
select t_assert(not exists (select 1 from net.sent where body->'to'->0->>'email' in ('rr-kgosi@test.invalid', 'rr-tendai@test.invalid')), 'REPLY: men are not sent reply reminders');
select t_assert(send_reply_reminders() = 0, 'REPLY: at most every 3 days');
update unread_email_state set last_reply_reminder_at = now() - interval '4 days' where member_id = :naledi;
insert into member_blocks (blocker_member_id, blocked_member_id) values (:naledi, :kgosi) on conflict do nothing;
select t_assert(send_reply_reminders() = 0, 'REPLY: people she blocked do not count');
set role anon;
select t_denied('select public.send_reply_reminders()', 'REPLY: visitors cannot trigger reminders');
select t_denied('select public.send_renewal_reminders()', 'RENEWAL: visitors cannot trigger reminders');
reset role;
select t_assert((select count(*) = 2 from cron.job where jobname in ('pk-renewal-reminders', 'pk-reply-reminders')), 'REMINDERS: two daily jobs, even after rerunning the file');
