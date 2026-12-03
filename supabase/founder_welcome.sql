-- Automatic founder welcome message (first applied in production on 2026-11-15). Safe to rerun:
-- it only replaces this function and trigger. When a new member row is created, "Pike – Founder"
-- sends them a welcome message. Since 22 Nov 2026 it ends with [INSTALL-APP], which Messages
-- shows as an "Install P.K CONNECT" button (founder_broadcast.sql / messages.html).
-- Since 3 Dec 2026 it tells men that the ladies cannot see they are interested until they
-- write (and, for men who pay for messaging, that their first messages are free), and tells
-- women not to wait to be found. Replying to this message is always free.
-- A failure never blocks sign-up. To switch it off:
--   drop trigger if exists on_new_member_welcome on public.members;
create or replace function public.send_founder_welcome()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  founder_id uuid := '0bf5a032-1880-42d1-88eb-5a0809514e8d';
  engage text;
  free_count integer;
begin
  if new.id <> founder_id then
    begin
      -- A line that fits the new member, so nobody just browses and leaves.
      if new.gender = 'Man' then
        engage := '👋 Ladies here can''t see that you''re interested until you write to them. Don''t just browse: open Discover, '
               || 'find someone you like and say hello today. Mention something from her profile. Polite, personal messages '
               || 'get the most replies.';
        if coalesce((to_jsonb(new) ->> 'pays_for_messages')::boolean, false) and to_regclass('public.pk_settings') is not null then
          execute 'select coalesce((select (s.value #>> ''{}'')::integer from public.pk_settings s where s.key = ''free_messages''), 3)'
            into free_count;
          if free_count > 0 then
            engage := engage || E'\n\n' || '🎁 Your first ' || free_count || ' message' || case when free_count = 1 then ' is' else 's are' end
                   || ' free. Replying to me is always free.';
          end if;
        end if;
      elsif new.gender = 'Woman' then
        engage := '👋 Don''t wait to be found: many good men are shy about writing first. If you like someone''s profile, '
               || 'say hello! A short, friendly message about something on his profile is a great start.';
      else
        engage := '👋 Don''t just browse: say hello to someone whose profile you like. Personal messages get the most replies.';
      end if;
      insert into member_messages (sender_member_id, recipient_member_id, body)
      values (
        founder_id,
        new.id,
        'Hi ' || coalesce(nullif(trim(new.first_name), ''), 'there') || ', welcome to P.K Connect! 🎉' || E'\n\n' ||
        'I''m Pike, the founder. I built P.K Connect so people can meet real, genuine partners without fake profiles or scammers. Every member is reviewed to keep this a safe community.' || E'\n\n' ||
        engage || E'\n\n' ||
        'Tip: complete your profile and add a clear, recent photo. It helps you get noticed.' || E'\n\n' ||
        'Add P.K Connect to your phone so it opens in one tap like an app, and you get an alert the moment someone messages you 💌 Use the Install button at the end of this message.' || E'\n\n' ||
        'If you need any help, just reply to this message. Wishing you luck in finding your person! ❤️' || E'\n\n' ||
        '— Pike, Founder [INSTALL-APP]'
      );
    exception when others then
      raise warning 'Founder welcome message failed: %', sqlerrm;
    end;
  end if;
  return new;
end;
$$;

drop trigger if exists on_new_member_welcome on members;

create trigger on_new_member_welcome
after insert on members
for each row execute function public.send_founder_welcome();
