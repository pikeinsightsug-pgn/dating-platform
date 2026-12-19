-- "Ladies joined this week – say hello" reminders for men who have never sent a message
-- (December 2026). Apply after photo_reminder_emails.sql (it reuses the Brevo key, the
-- email-state table with its one-tap unsubscribe link, and pk_html_escape). Push alerts use the
-- OneSignal key from push_notifications.sql when it is set. Additive and safe to rerun; no
-- member row or message is changed.
--
-- Once a day (15:20 UTC = 17:20 in Botswana, when people are free) it reminds approved men who
-- joined at least 2 days ago and have never sent a message:
--   email  "Kgosi, 12 ladies joined this week 💕"  with a button to Discover;
--   phone  "12 ladies joined this week 💕 Say hello"  (only if they allowed notifications).
-- The number counts genuine women who joined in the last 7 days in his country (or worldwide
-- when none joined there). Nothing is sent when no women joined at all. Each man gets at most
-- 4 of these, at least 7 days apart, and none once he has sent a message. Unsubscribed
-- members, unconfirmed emails, test accounts and the official account are skipped. At most
-- 100 a day (Brevo free plan: 300 a day, shared with the other reminder emails).
-- To switch it off:  select cron.unschedule('pk-comeback-reminders');
begin;

do $preflight$
begin
  if to_regclass('public.unread_email_state') is null
     or to_regprocedure('public.send_photo_reminder_emails()') is null
     or to_regprocedure('public.pk_html_escape(text)') is null then
    raise exception 'Apply supabase/unread_message_emails.sql and supabase/photo_reminder_emails.sql first; no changes applied';
  end if;
end;
$preflight$;

alter table public.unread_email_state add column if not exists comeback_sent integer not null default 0;
alter table public.unread_email_state add column if not exists last_comeback_at timestamptz;

create or replace function public.send_comeback_reminders()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  api_key text;
  push_key text;
  r record;
  member_token uuid;
  greeting text;
  ladies integer;
  where_text text;
  unsubscribe_url text;
  html text;
  queued integer := 0;
begin
  select ds.decrypted_secret into api_key
  from vault.decrypted_secrets ds where ds.name = 'brevo_api_key' limit 1;
  if api_key is null then
    return 0;
  end if;
  select ds.decrypted_secret into push_key
  from vault.decrypted_secrets ds where ds.name = 'onesignal_rest_api_key' limit 1;

  for r in
    select m.id as mid, m.first_name, m.location, u.email,
           nullif(trim(coalesce(m.profile_photo_url, '')), '') is null as no_photo
    from public.members m
    join auth.users u on u.id = m.user_id
    left join public.unread_email_state st on st.member_id = m.id
    where m.approved = true
      and m.gender = 'Man'
      and m.is_official = false
      and coalesce(m.is_test_account, false) = false
      and m.created_at < now() - interval '2 days'
      and not exists (select 1 from public.member_messages mm where mm.sender_member_id = m.id)
      and u.email is not null
      and u.email_confirmed_at is not null
      and coalesce(st.unsubscribed, false) = false
      and coalesce(st.comeback_sent, 0) < 4
      and (st.last_comeback_at is null or st.last_comeback_at < now() - interval '7 days')
    order by m.created_at desc
    limit 100
  loop
    begin
      select count(*) into ladies from public.members w
      where w.approved and w.gender = 'Woman' and w.user_id is not null
        and w.is_official = false and coalesce(w.is_test_account, false) = false
        and w.created_at > now() - interval '7 days' and w.location = r.location;
      where_text := 'near you';
      if ladies = 0 then
        select count(*) into ladies from public.members w
        where w.approved and w.gender = 'Woman' and w.user_id is not null
          and w.is_official = false and coalesce(w.is_test_account, false) = false
          and w.created_at > now() - interval '7 days';
        where_text := 'from around the world';
      end if;
      if ladies = 0 then
        continue;
      end if;

      insert into public.unread_email_state (member_id) values (r.mid) on conflict (member_id) do nothing;
      select st.token into member_token from public.unread_email_state st where st.member_id = r.mid;
      greeting := coalesce(nullif(trim(r.first_name), ''), 'there');
      unsubscribe_url := 'https://pkconnectonline.com/unsubscribe.html?t=' || member_token::text;

      html :=
        '<div style="margin:0;padding:24px 12px;background:#fff8fb;font-family:Arial,Helvetica,sans-serif;color:#241b23">'
        || '<div style="max-width:480px;margin:0 auto;background:#ffffff;border-radius:20px;padding:28px 24px;border:1px solid #f0dfe7">'
        || '<p style="margin:0 0 4px;font-size:22px;font-weight:900">P.K <span style="color:#b32663">CONNECT</span> ❤️</p>'
        || '<p style="margin:0 0 22px;font-size:12px;font-weight:700;color:#75666e">Find Your Person</p>'
        || '<p style="margin:0 0 12px;font-size:17px">Hi ' || public.pk_html_escape(greeting) || ',</p>'
        || '<p style="margin:0 0 14px;font-size:17px;line-height:1.5"><b>' || ladies || ' new '
        || case when ladies = 1 then 'lady' else 'ladies' end || ' joined P.K Connect this week</b> '
        || where_text || ' 💕</p>'
        || '<p style="margin:0 0 20px;font-size:16px;line-height:1.5;color:#3d3039">Many members are waiting for a first '
        || 'message. Open Discover, tap <b>👋 Say hello</b> on a profile you like and choose a friendly first message. '
        || 'It takes a few seconds, and your first messages are free.</p>'
        || '<p style="margin:0 0 24px;text-align:center"><a href="https://pkconnectonline.com/discover.html" '
        || 'style="display:inline-block;padding:14px 28px;border-radius:999px;background:#b32663;color:#ffffff;'
        || 'font-weight:800;font-size:16px;text-decoration:none">👋 Say hello</a></p>'
        || case when r.no_photo then '<p style="margin:0 0 14px;font-size:15px;line-height:1.5">📸 <b>Tip:</b> ladies reply much more '
             || 'to men with a photo. <a href="https://pkconnectonline.com/dashboard.html#photo-title" style="color:#b32663">Add yours</a>.</p>'
           else '' end
        || '<p style="margin:0;font-size:12px;color:#9a8a93;line-height:1.5">Don''t want reminder emails? '
        || '<a href="' || unsubscribe_url || '" style="color:#9a8a93">Unsubscribe</a>.</p>'
        || '</div></div>';

      perform net.http_post(
        url := 'https://api.brevo.com/v3/smtp/email',
        headers := jsonb_build_object('Content-Type', 'application/json', 'Accept', 'application/json', 'api-key', api_key),
        body := jsonb_build_object(
          'sender', jsonb_build_object('name', 'P.K Connect', 'email', 'no-reply@pkconnectonline.com'),
          'to', jsonb_build_array(jsonb_build_object('email', r.email)),
          'replyTo', jsonb_build_object('email', 'pikeinsightsug@gmail.com'),
          'subject', regexp_replace(greeting, '[\r\n]+', ' ', 'g') || ', ' || ladies || ' new '
                     || case when ladies = 1 then 'lady' else 'ladies' end || ' joined this week 💕',
          'htmlContent', html,
          'textContent', 'Hi ' || greeting || ', ' || ladies || ' new ' || case when ladies = 1 then 'lady' else 'ladies' end
                  || ' joined P.K Connect this week ' || where_text || '. Tap "Say hello" on a profile you like: '
                  || 'https://pkconnectonline.com/discover.html' || E'\n\nUnsubscribe: ' || unsubscribe_url,
          'headers', jsonb_build_object('List-Unsubscribe', '<' || unsubscribe_url || '>'),
          'tags', jsonb_build_array('comeback-reminder')
        )
      );

      if push_key is not null then
        perform net.http_post(
          url := 'https://api.onesignal.com/notifications?c=push',
          headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Key ' || push_key),
          body := jsonb_build_object(
            'app_id', '8e44de4a-0ae7-4a62-b9fb-099b24a6b81c',
            'target_channel', 'push',
            'include_aliases', jsonb_build_object('external_id', jsonb_build_array(r.mid::text)),
            'headings', jsonb_build_object('en', 'P.K Connect'),
            'contents', jsonb_build_object('en', ladies || ' new ' || case when ladies = 1 then 'lady' else 'ladies' end
                                                 || ' joined this week 💕 Say hello'),
            'url', 'https://pkconnectonline.com/discover.html',
            'web_push_topic', 'pk-comeback'
          )
        );
      end if;

      update public.unread_email_state
         set comeback_sent = comeback_sent + 1, last_comeback_at = now()
       where member_id = r.mid;
      queued := queued + 1;
    exception when others then
      raise warning 'Come-back reminder skipped: %', sqlerrm;
    end;
  end loop;
  return queued;
end;
$$;
revoke all on function public.send_comeback_reminders() from public, anon, authenticated;

-- Once a day at 15:20 UTC (17:20 in Botswana). Rerunning this file just updates the same job.
select cron.schedule('pk-comeback-reminders', '20 15 * * *', 'select public.send_comeback_reminders()');

commit;
