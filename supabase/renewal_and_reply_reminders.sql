-- Two reminders that keep chats (and income) going (December 2026).
-- Apply after member_subscriptions.sql and hello_reminders.sql (it reuses the Brevo and
-- OneSignal keys, the email-state table with its one-tap unsubscribe link, and each country's
-- payment plan). Additive and safe to rerun; no member row or message is changed.
--
-- 1. Renewal reminders, once a day at 07:20 UTC (09:20 in Botswana and Zimbabwe):
--    members whose subscription (or Premium) ends within the next 30 hours get
--    "Kgosi, your P.K Connect subscription ends tomorrow ⏰" with their country's prices
--    and a button to the Subscribe page. Once per subscription period.
-- 2. Reply reminders for women, once a day at 16:40 UTC (18:40, when people are free):
--    women with messages that have waited at least 12 hours for a reply (last 14 days) get
--    "Naledi, 3 people are waiting for your reply 💬", with a tip that a quick polite
--    "not interested" is kind too (one tap in the chat). At most every 3 days.
-- Both go by phone notification (members who allowed them) and by email (confirmed, not
-- unsubscribed), sharing Brevo's free 300 emails a day with the other reminders: at most 30
-- renewal and 20 reply emails a day, and fewer when the other reminders used more. Test
-- accounts, the official account and banned members are skipped. Message text and sender
-- names are never put in a reminder (privacy).
-- To switch them off:
--   select cron.unschedule('pk-renewal-reminders');  select cron.unschedule('pk-reply-reminders');
begin;

do $preflight$
begin
  if to_regclass('public.unread_email_state') is null
     or to_regprocedure('public.send_hello_reminders()') is null
     or to_regprocedure('public.pk_payment_plan(text)') is null
     or to_regprocedure('public.pk_html_escape(text)') is null then
    raise exception 'Apply member_subscriptions.sql and hello_reminders.sql first; no changes applied';
  end if;
end;
$preflight$;

alter table public.unread_email_state add column if not exists renewal_reminded_for timestamptz;
alter table public.unread_email_state add column if not exists reply_reminders_sent integer not null default 0;
alter table public.unread_email_state add column if not exists last_reply_reminder_at timestamptz;

-- Emails other reminders already used today (Brevo free plan: 300 a day; unread emails keep 140).
create or replace function public.pk_reminder_emails_used_today()
returns integer language sql stable security definer set search_path = ''
as $$
  select (select count(*)::integer from public.unread_email_state st where st.last_photo_reminder_at > now() - interval '24 hours')
       + (select count(*)::integer from public.unread_email_state st where st.last_hello_reminder_at > now() - interval '24 hours')
$$;
revoke all on function public.pk_reminder_emails_used_today() from public, anon, authenticated;

-- Sends one email and/or phone notification; returns true when something was sent.
create or replace function public.pk_send_reminder(p_member_id uuid, p_email text, p_subject text, p_html text,
                                                   p_text text, p_push text, p_url text, p_topic text, p_tag text)
returns boolean language plpgsql security definer set search_path = ''
as $$
declare
  brevo_key text;
  push_key text;
  sent boolean := false;
begin
  select ds.decrypted_secret into brevo_key from vault.decrypted_secrets ds where ds.name = 'brevo_api_key' limit 1;
  select ds.decrypted_secret into push_key from vault.decrypted_secrets ds where ds.name = 'onesignal_rest_api_key' limit 1;
  if brevo_key is not null and p_email is not null then
    perform net.http_post(
      url := 'https://api.brevo.com/v3/smtp/email',
      headers := jsonb_build_object('Content-Type', 'application/json', 'Accept', 'application/json', 'api-key', brevo_key),
      body := jsonb_build_object(
        'sender', jsonb_build_object('name', 'P.K Connect', 'email', 'no-reply@pkconnectonline.com'),
        'to', jsonb_build_array(jsonb_build_object('email', p_email)),
        'replyTo', jsonb_build_object('email', 'pikeinsightsug@gmail.com'),
        'subject', p_subject, 'htmlContent', p_html, 'textContent', p_text,
        'headers', jsonb_build_object('List-Unsubscribe', '<' || substring(p_text from 'https://pkconnectonline\.com/unsubscribe\.html\?t=[0-9a-f-]+') || '>'),
        'tags', jsonb_build_array(p_tag)));
    sent := true;
  end if;
  if push_key is not null then
    perform net.http_post(
      url := 'https://api.onesignal.com/notifications?c=push',
      headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Key ' || push_key),
      body := jsonb_build_object(
        'app_id', '8e44de4a-0ae7-4a62-b9fb-099b24a6b81c', 'target_channel', 'push',
        'include_aliases', jsonb_build_object('external_id', jsonb_build_array(p_member_id::text)),
        'headings', jsonb_build_object('en', 'P.K Connect'),
        'contents', jsonb_build_object('en', p_push), 'url', p_url, 'web_push_topic', p_topic));
    sent := true;
  end if;
  return sent;
end;
$$;
revoke all on function public.pk_send_reminder(uuid, text, text, text, text, text, text, text, text) from public, anon, authenticated;

create or replace function public.pk_reminder_email_html(p_greeting text, p_body text, p_button text, p_url text, p_unsubscribe text)
returns text language sql immutable set search_path = ''
as $$
  select '<div style="margin:0;padding:24px 12px;background:#fff8fb;font-family:Arial,Helvetica,sans-serif;color:#241b23">'
      || '<div style="max-width:480px;margin:0 auto;background:#ffffff;border-radius:20px;padding:28px 24px;border:1px solid #f0dfe7">'
      || '<p style="margin:0 0 4px;font-size:22px;font-weight:900">P.K <span style="color:#b32663">CONNECT</span> ❤️</p>'
      || '<p style="margin:0 0 22px;font-size:12px;font-weight:700;color:#75666e">Find Your Person</p>'
      || '<p style="margin:0 0 12px;font-size:17px">Hi ' || public.pk_html_escape(p_greeting) || ',</p>'
      || p_body
      || '<p style="margin:0 0 24px;text-align:center"><a href="' || p_url || '" '
      || 'style="display:inline-block;padding:14px 28px;border-radius:999px;background:#b32663;color:#ffffff;'
      || 'font-weight:800;font-size:16px;text-decoration:none">' || p_button || '</a></p>'
      || '<p style="margin:0;font-size:12px;color:#9a8a93;line-height:1.5">Don''t want reminder emails? '
      || '<a href="' || p_unsubscribe || '" style="color:#9a8a93">Unsubscribe</a>.</p>'
      || '</div></div>'
$$;
revoke all on function public.pk_reminder_email_html(text, text, text, text, text) from public, anon, authenticated;

-- 1. "Your subscription ends tomorrow"
create or replace function public.send_renewal_reminders()
returns integer language plpgsql security definer set search_path = ''
as $$
declare
  r record;
  plan jsonb;
  greeting text;
  token uuid;
  unsubscribe_url text;
  what text;
  prices text;
  email_budget integer := greatest(0, least(30, 290 - 140 - public.pk_reminder_emails_used_today()));
  use_email boolean;
  reminded integer := 0;
begin
  for r in
    select m.id as mid, m.first_name, m.location, u.email, u.email_confirmed_at,
           coalesce(st.unsubscribed, false) as unsubscribed, st.renewal_reminded_for,
           case when m.paid_until > now() then m.paid_until else m.premium_until end as ends_at,
           m.paid_until > now() as messaging
    from public.members m
    left join auth.users u on u.id = m.user_id
    left join public.unread_email_state st on st.member_id = m.id
    where m.approved = true and m.is_official = false and coalesce(m.is_test_account, false) = false
      and coalesce(m.banned, false) = false
      and ((m.paid_until > now() and m.paid_until < now() + interval '30 hours')
           or (coalesce(m.paid_until, '-infinity') <= now() and m.premium_until > now() and m.premium_until < now() + interval '30 hours'))
    order by m.id
    limit 300
  loop
    begin
      if r.renewal_reminded_for is not distinct from r.ends_at then
        continue;
      end if;
      plan := public.pk_payment_plan(r.location);
      insert into public.unread_email_state (member_id) values (r.mid) on conflict (member_id) do nothing;
      select st.token into token from public.unread_email_state st where st.member_id = r.mid;
      greeting := coalesce(nullif(trim(r.first_name), ''), 'there');
      unsubscribe_url := 'https://pkconnectonline.com/unsubscribe.html?t=' || token::text;
      what := case when r.messaging then 'subscription' else 'Premium' end;
      prices := case
        when plan is null then 'Renew on the Subscribe page'
        when r.messaging then 'Renew for ' || (plan ->> 'symbol') || (plan ->> 'weekly') || ' for 7 days or '
                              || (plan ->> 'symbol') || (plan ->> 'monthly') || ' for 30 days'
        else 'Renew Premium for ' || (plan ->> 'symbol') || coalesce(plan ->> 'premium', '') || ' for 30 days' end;
      use_email := email_budget > 0 and r.email is not null and r.email_confirmed_at is not null and not r.unsubscribed;
      if public.pk_send_reminder(r.mid, case when use_email then r.email end,
           regexp_replace(greeting, '[\r\n]+', ' ', 'g') || ', your P.K Connect ' || what || ' ends tomorrow ⏰',
           public.pk_reminder_email_html(greeting,
             '<p style="margin:0 0 14px;font-size:17px;line-height:1.5">Your P.K Connect <b>' || what || ' ends tomorrow</b>. '
             || case when r.messaging then 'After that you can still read messages, but you won''t be able to reply.'
                     else 'After that your profile is no longer shown first and you won''t see who liked you.' end || '</p>'
             || '<p style="margin:0 0 20px;font-size:16px;line-height:1.5;color:#3d3039">' || prices || ', paid with '
             || public.pk_html_escape(coalesce(plan ->> 'method', 'mobile money')) || ' on the Subscribe page. '
             || 'Renewing early is fine: the new days are added on top.</p>',
             '⏰ Renew now', 'https://pkconnectonline.com/upgrade.html', unsubscribe_url),
           'Hi ' || greeting || ', your P.K Connect ' || what || ' ends tomorrow. ' || prices
             || ': https://pkconnectonline.com/upgrade.html' || E'\n\nUnsubscribe: ' || unsubscribe_url,
           '⏰ Your P.K Connect ' || what || ' ends tomorrow. ' || prices || '.',
           'https://pkconnectonline.com/upgrade.html', 'pk-renewal', 'renewal-reminder') then
        update public.unread_email_state set renewal_reminded_for = r.ends_at where member_id = r.mid;
        if use_email then email_budget := email_budget - 1; end if;
        reminded := reminded + 1;
      end if;
    exception when others then
      raise warning 'Renewal reminder skipped: %', sqlerrm;
    end;
  end loop;
  return reminded;
end;
$$;
revoke all on function public.send_renewal_reminders() from public, anon, authenticated;

-- 2. "3 people are waiting for your reply" (women)
create or replace function public.send_reply_reminders()
returns integer language plpgsql security definer set search_path = ''
as $$
declare
  r record;
  greeting text;
  token uuid;
  unsubscribe_url text;
  people_text text;
  email_budget integer := greatest(0, least(20, 290 - 140 - 30 - public.pk_reminder_emails_used_today()));
  use_email boolean;
  reminded integer := 0;
begin
  for r in
    with last_messages as (
      select distinct on (least(mm.sender_member_id, mm.recipient_member_id), greatest(mm.sender_member_id, mm.recipient_member_id))
             mm.sender_member_id, mm.recipient_member_id, mm.created_at
      from public.member_messages mm
      where mm.created_at > now() - interval '14 days'
      order by least(mm.sender_member_id, mm.recipient_member_id), greatest(mm.sender_member_id, mm.recipient_member_id), mm.created_at desc
    ),
    waiting as (
      select lm.recipient_member_id as mid, count(*)::integer as people
      from last_messages lm
      join public.members them on them.id = lm.sender_member_id
      where lm.created_at < now() - interval '12 hours'
        and them.is_official = false and coalesce(them.banned, false) = false
        and not public.members_are_blocked(lm.recipient_member_id, lm.sender_member_id)
      group by lm.recipient_member_id
    )
    select m.id, m.first_name, u.email, u.email_confirmed_at, w.people,
           coalesce(st.unsubscribed, false) as unsubscribed
    from waiting w
    join public.members m on m.id = w.mid
    left join auth.users u on u.id = m.user_id
    left join public.unread_email_state st on st.member_id = m.id
    where m.approved = true and m.gender = 'Woman' and m.is_official = false
      and coalesce(m.is_test_account, false) = false and coalesce(m.banned, false) = false
      and (st.last_reply_reminder_at is null or st.last_reply_reminder_at < now() - interval '3 days')
    order by w.people desc
    limit 300
  loop
    begin
      insert into public.unread_email_state (member_id) values (r.id) on conflict (member_id) do nothing;
      select st.token into token from public.unread_email_state st where st.member_id = r.id;
      greeting := coalesce(nullif(trim(r.first_name), ''), 'there');
      unsubscribe_url := 'https://pkconnectonline.com/unsubscribe.html?t=' || token::text;
      people_text := r.people || case when r.people = 1 then ' person is' else ' people are' end;
      use_email := email_budget > 0 and r.email is not null and r.email_confirmed_at is not null and not r.unsubscribed;
      if public.pk_send_reminder(r.id, case when use_email then r.email end,
           regexp_replace(greeting, '[\r\n]+', ' ', 'g') || ', ' || people_text || ' waiting for your reply 💬',
           public.pk_reminder_email_html(greeting,
             '<p style="margin:0 0 14px;font-size:17px;line-height:1.5"><b>' || people_text || ' waiting for your reply</b> on P.K Connect. 💬</p>'
             || '<p style="margin:0 0 20px;font-size:16px;line-height:1.5;color:#3d3039">A short reply makes their day. '
             || 'Not interested? That''s fine: tap <b>🙏 Polite no</b> in the chat to send a kind "thank you, but no" in one tap.</p>',
             '💬 Open my messages', 'https://pkconnectonline.com/messages.html', unsubscribe_url),
           'Hi ' || greeting || ', ' || people_text || ' waiting for your reply on P.K Connect. '
             || 'Not interested? Tap "Polite no" in the chat. https://pkconnectonline.com/messages.html'
             || E'\n\nUnsubscribe: ' || unsubscribe_url,
           '💬 ' || people_text || ' waiting for your reply. A quick hello, or a polite no, makes their day.',
           'https://pkconnectonline.com/messages.html', 'pk-reply', 'reply-reminder') then
        update public.unread_email_state
           set reply_reminders_sent = reply_reminders_sent + 1, last_reply_reminder_at = now()
         where member_id = r.id;
        if use_email then email_budget := email_budget - 1; end if;
        reminded := reminded + 1;
      end if;
    exception when others then
      raise warning 'Reply reminder skipped: %', sqlerrm;
    end;
  end loop;
  return reminded;
end;
$$;
revoke all on function public.send_reply_reminders() from public, anon, authenticated;

-- Rerunning this file just updates the same jobs.
select cron.schedule('pk-renewal-reminders', '20 7 * * *', 'select public.send_renewal_reminders()');
select cron.schedule('pk-reply-reminders', '40 16 * * *', 'select public.send_reply_reminders()');

commit;
