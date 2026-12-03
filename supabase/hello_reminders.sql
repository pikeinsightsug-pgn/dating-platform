-- "Say hello" reminders for men who have not written to anyone yet (December 2026).
-- Apply after unread_message_emails.sql, photo_reminder_emails.sql, push_notifications.sql and
-- member_subscriptions.sql (it reuses the Brevo and OneSignal keys, the email-state table, the
-- one-tap unsubscribe link and the free-message allowance). Additive and safe to rerun; no
-- member row or message is changed.
--
-- Once a day (09:10 UTC = 11:10 in Botswana) it reminds approved men who joined at least a day
-- ago and have never sent a message to a member (replies to the official founder account do
-- not count): "Kabo, the ladies on P.K Connect haven't heard from you yet 👋", with the real
-- number of ladies on the site and a button to Discover. Men who pay for messaging and still
-- have free messages are told "Your first 3 messages are free 🎁".
--   * Each man gets at most one reminder a week and at most 4 in total, and none after he
--     sends his first message.
--   * By email (confirmed, not unsubscribed) and by phone notification (only reaches men who
--     allowed notifications). Test accounts, the official account and paused or banned members
--     are skipped.
--   * Emails share Brevo's free 300 a day: at most 40 of these a day, and fewer when photo
--     reminders went out that day (unread emails keep their 140). Phone notifications have no
--     daily limit.
-- To switch it off:  select cron.unschedule('pk-hello-reminders');
begin;

do $preflight$
begin
  if to_regclass('public.unread_email_state') is null
     or to_regprocedure('public.send_photo_reminder_emails()') is null
     or to_regprocedure('public.pk_free_messages_left(uuid)') is null
     or to_regprocedure('public.pk_html_escape(text)') is null then
    raise exception 'Apply unread_message_emails.sql, photo_reminder_emails.sql and member_subscriptions.sql first; no changes applied';
  end if;
end;
$preflight$;

alter table public.unread_email_state add column if not exists hello_reminders_sent integer not null default 0;
alter table public.unread_email_state add column if not exists last_hello_reminder_at timestamptz;

create or replace function public.send_hello_reminders()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  brevo_key text;
  push_key text;
  r record;
  member_token uuid;
  greeting text;
  unsubscribe_url text;
  html text;
  ladies integer;
  ladies_text text;
  gift text;
  email_budget integer;
  sent_something boolean;
  reminded integer := 0;
begin
  select ds.decrypted_secret into brevo_key from vault.decrypted_secrets ds where ds.name = 'brevo_api_key' limit 1;
  select ds.decrypted_secret into push_key from vault.decrypted_secrets ds where ds.name = 'onesignal_rest_api_key' limit 1;
  if brevo_key is null and push_key is null then
    return 0;
  end if;

  -- Brevo free plan: 300 a day. Unread emails may use 140, photo reminders what they used today.
  email_budget := greatest(0, least(40, 290 - 140 - (
    select count(*)::integer from public.unread_email_state st
    where st.last_photo_reminder_at > now() - interval '24 hours')));

  select count(*)::integer into ladies from public.members w
  where w.approved = true and w.gender = 'Woman'
    and w.is_official = false and coalesce(w.is_test_account, false) = false;
  ladies_text := case when ladies >= 10 then ladies::text || ' ladies' else 'Ladies' end;

  for r in
    select m.id as mid, m.first_name, u.email, u.email_confirmed_at,
           coalesce(st.unsubscribed, false) as unsubscribed,
           case when m.pays_for_messages then public.pk_free_messages_left(m.id) else 0 end as free_left
    from public.members m
    left join auth.users u on u.id = m.user_id
    left join public.unread_email_state st on st.member_id = m.id
    where m.approved = true
      and m.gender = 'Man'
      and m.is_official = false
      and coalesce(m.is_test_account, false) = false
      and m.created_at < now() - interval '1 day'
      and not exists (
        select 1 from public.member_messages mm
        join public.members them on them.id = mm.recipient_member_id
        where mm.sender_member_id = m.id and them.is_official = false)
      and coalesce(st.hello_reminders_sent, 0) < 4
      and (st.last_hello_reminder_at is null or st.last_hello_reminder_at < now() - interval '7 days')
    order by m.created_at desc
    limit 200
  loop
    begin
      sent_something := false;
      insert into public.unread_email_state (member_id) values (r.mid) on conflict (member_id) do nothing;
      select st.token into member_token from public.unread_email_state st where st.member_id = r.mid;
      greeting := coalesce(nullif(trim(r.first_name), ''), 'there');
      unsubscribe_url := 'https://pkconnectonline.com/unsubscribe.html?t=' || member_token::text;
      gift := case when r.free_left > 0
                   then 'Your first ' || r.free_left || ' message' || case when r.free_left = 1 then ' is' else 's are' end || ' free 🎁'
                   else null end;

      if brevo_key is not null and email_budget > 0 and r.email is not null
         and r.email_confirmed_at is not null and not r.unsubscribed then
        html :=
          '<div style="margin:0;padding:24px 12px;background:#fff8fb;font-family:Arial,Helvetica,sans-serif;color:#241b23">'
          || '<div style="max-width:480px;margin:0 auto;background:#ffffff;border-radius:20px;padding:28px 24px;border:1px solid #f0dfe7">'
          || '<p style="margin:0 0 4px;font-size:22px;font-weight:900">P.K <span style="color:#b32663">CONNECT</span> ❤️</p>'
          || '<p style="margin:0 0 22px;font-size:12px;font-weight:700;color:#75666e">Find Your Person</p>'
          || '<p style="margin:0 0 12px;font-size:17px">Hi ' || public.pk_html_escape(greeting) || ',</p>'
          || '<p style="margin:0 0 14px;font-size:17px;line-height:1.5">You joined P.K Connect, but you <b>haven''t said hello to anyone yet</b>. '
          || ladies_text || ' are on P.K Connect, and they can''t know you''re interested until you write. 👋</p>'
          || case when gift is not null
               then '<p style="margin:0 0 14px;padding:12px 14px;border-radius:14px;background:#fff8e6;border:1px solid #f6c453;'
                    || 'font-size:17px;font-weight:700;color:#7a4b00">' || gift || '</p>'
               else '' end
          || '<p style="margin:0 0 20px;font-size:16px;line-height:1.5;color:#3d3039">Tip: mention something from her profile. '
          || 'Polite, personal messages get <b>many more replies</b> than just "Hi".</p>'
          || '<p style="margin:0 0 24px;text-align:center"><a href="https://pkconnectonline.com/discover.html" '
          || 'style="display:inline-block;padding:14px 28px;border-radius:999px;background:#b32663;color:#ffffff;'
          || 'font-weight:800;font-size:16px;text-decoration:none">👋 Find someone to say hello to</a></p>'
          || '<p style="margin:0;font-size:12px;color:#9a8a93;line-height:1.5">Don''t want reminder emails? '
          || '<a href="' || unsubscribe_url || '" style="color:#9a8a93">Unsubscribe</a>.</p>'
          || '</div></div>';

        perform net.http_post(
          url := 'https://api.brevo.com/v3/smtp/email',
          headers := jsonb_build_object('Content-Type', 'application/json', 'Accept', 'application/json', 'api-key', brevo_key),
          body := jsonb_build_object(
            'sender', jsonb_build_object('name', 'P.K Connect', 'email', 'no-reply@pkconnectonline.com'),
            'to', jsonb_build_array(jsonb_build_object('email', r.email)),
            'replyTo', jsonb_build_object('email', 'pikeinsightsug@gmail.com'),
            'subject', regexp_replace(greeting, '[\r\n]+', ' ', 'g') || ', the ladies on P.K Connect haven''t heard from you yet 👋',
            'htmlContent', html,
            'textContent', 'Hi ' || greeting || ', you joined P.K Connect but haven''t said hello to anyone yet. '
                    || ladies_text || ' are on P.K Connect, and they can''t know you''re interested until you write. '
                    || coalesce(gift || '. ', '')
                    || 'Find someone to say hello to: https://pkconnectonline.com/discover.html'
                    || E'\n\nUnsubscribe: ' || unsubscribe_url,
            'headers', jsonb_build_object('List-Unsubscribe', '<' || unsubscribe_url || '>'),
            'tags', jsonb_build_array('hello-reminder')
          )
        );
        email_budget := email_budget - 1;
        sent_something := true;
      end if;

      if push_key is not null then
        perform net.http_post(
          url := 'https://api.onesignal.com/notifications?c=push',
          headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Key ' || push_key),
          body := jsonb_build_object(
            'app_id', '8e44de4a-0ae7-4a62-b9fb-099b24a6b81c',
            'target_channel', 'push',
            'include_aliases', jsonb_build_object('external_id', jsonb_build_array(r.mid::text)),
            'headings', jsonb_build_object('en', 'P.K Connect'),
            'contents', jsonb_build_object('en', '👋 ' || ladies_text || ' haven''t heard from you yet. Say hello to someone you like!'
                                                  || coalesce(' ' || gift, '')),
            'url', 'https://pkconnectonline.com/discover.html',
            'web_push_topic', 'pk-hello'
          )
        );
        sent_something := true;
      end if;

      if sent_something then
        update public.unread_email_state
           set hello_reminders_sent = hello_reminders_sent + 1, last_hello_reminder_at = now()
         where member_id = r.mid;
        reminded := reminded + 1;
      end if;
    exception when others then
      raise warning 'Hello reminder skipped: %', sqlerrm;
    end;
  end loop;
  return reminded;
end;
$$;
revoke all on function public.send_hello_reminders() from public, anon, authenticated;

-- Once a day at 09:10 UTC (11:10 in Botswana), after the photo reminders. Rerunning this file
-- just updates the same job.
select cron.schedule('pk-hello-reminders', '10 9 * * *', 'select public.send_hello_reminders()');

commit;
