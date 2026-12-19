#!/usr/bin/env bash
# Applies every checked-in migration to a throwaway local Postgres database and runs
# the RLS/behaviour tests as the anon and authenticated roles.
#
# Usage: PGHOST=/path/to/socket PGPORT=5432 PGUSER=postgres tests/db/run-db-tests.sh
# Needs a local PostgreSQL 15+ superuser. Never point this at the live Supabase project.
set -euo pipefail
cd "$(dirname "$0")/../.."

DB="${TEST_DB:-dating_platform_test}"
psql_q() { psql -v ON_ERROR_STOP=1 -q -X "$@"; }

psql_q -d postgres -c "drop database if exists $DB" -c "create database $DB"
psql_q -d "$DB" -c "set client_min_messages = warning" -f tests/db/supabase_stub.sql
for file in \
  supabase/registration_setup.sql \
  supabase/launch_features_secure.sql \
  supabase/member_discovery_photos.sql \
  supabase/discovery_messaging_safety.sql \
  supabase/discovery_messaging_safety.sql \
  supabase/legacy_registrations.sql \
  supabase/member_extra_photos.sql \
  supabase/official_account.sql \
  supabase/worldwide_members.sql \
  supabase/worldwide_members.sql \
  supabase/member_profession.sql \
  supabase/everyone_visible.sql \
  supabase/instant_approval.sql \
  supabase/smart_discovery.sql \
  supabase/smart_discovery.sql; do
  # The newest migration runs twice to prove it is safe to rerun.
  PGOPTIONS="-c client_min_messages=warning" psql_q -d "$DB" -f "$file"
done

PGOPTIONS="-c client_min_messages=notice" psql -v ON_ERROR_STOP=1 -X -q -d "$DB" -f tests/db/rls_tests.sql 2>&1 \
  | sed -n 's/^psql:[^ ]* NOTICE:  //p; s/^psql:.*ERROR:  /ERROR: /p'
status=${PIPESTATUS[0]}

# Unread-message emails need pg_net, Vault and pg_cron; local stand-ins replace them here.
psql_q -d "$DB" -c "set client_min_messages = warning" -f tests/db/unread_email_stub.sql
for run in 1 2; do
  sed '/^create extension if not exists pg_\(net\|cron\)/d' supabase/unread_message_emails.sql \
    | PGOPTIONS="-c client_min_messages=warning" psql_q -d "$DB"
done
PGOPTIONS="-c client_min_messages=notice" psql -v ON_ERROR_STOP=1 -X -q -d "$DB" -f tests/db/unread_email_tests.sql 2>&1 \
  | sed -n 's/^psql:[^ ]* NOTICE:  //p; s/^psql:.*ERROR:  /ERROR: /p'
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1
for run in 1 2; do
  PGOPTIONS="-c client_min_messages=warning" psql_q -d "$DB" -f supabase/photo_reminder_emails.sql
done
PGOPTIONS="-c client_min_messages=notice" psql -v ON_ERROR_STOP=1 -X -q -d "$DB" -f tests/db/photo_reminder_tests.sql 2>&1 \
  | sed -n 's/^psql:[^ ]* NOTICE:  //p; s/^psql:.*ERROR:  /ERROR: /p'
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1
for run in 1 2; do
  PGOPTIONS="-c client_min_messages=warning" psql_q -d "$DB" -f supabase/question_of_the_day.sql
done
PGOPTIONS="-c client_min_messages=notice" psql -v ON_ERROR_STOP=1 -X -q -d "$DB" -f tests/db/question_of_the_day_tests.sql 2>&1 \
  | sed -n 's/^psql:[^ ]* NOTICE:  //p; s/^psql:.*ERROR:  /ERROR: /p'
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1
PGOPTIONS="-c client_min_messages=notice" psql -v ON_ERROR_STOP=1 -X -q -d "$DB" -f tests/db/presence_tests.sql 2>&1 \
  | sed -n 's/^psql:[^ ]* NOTICE:  //p; s/^psql:.*ERROR:  /ERROR: /p'
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1
for run in 1 2; do
  PGOPTIONS="-c client_min_messages=warning" psql_q -d "$DB" -f supabase/founder_broadcast.sql
done
PGOPTIONS="-c client_min_messages=notice" psql -v ON_ERROR_STOP=1 -X -q -d "$DB" -f tests/db/founder_broadcast_tests.sql 2>&1 \
  | sed -n 's/^psql:[^ ]* NOTICE:  //p; s/^psql:.*ERROR:  /ERROR: /p'
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1
for run in 1 2; do
  PGOPTIONS="-c client_min_messages=warning" psql_q -d "$DB" -f supabase/likes_and_matches.sql
done
PGOPTIONS="-c client_min_messages=notice" psql -v ON_ERROR_STOP=1 -X -q -d "$DB" -f tests/db/likes_tests.sql 2>&1 \
  | sed -n 's/^psql:[^ ]* NOTICE:  //p; s/^psql:.*ERROR:  /ERROR: /p'
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1
for run in 1 2; do
  PGOPTIONS="-c client_min_messages=warning" psql_q -d "$DB" -f supabase/safety_protection.sql
done
PGOPTIONS="-c client_min_messages=notice" psql -v ON_ERROR_STOP=1 -X -q -d "$DB" -f tests/db/safety_tests.sql 2>&1 \
  | sed -n 's/^psql:[^ ]* NOTICE:  //p; s/^psql:.*ERROR:  /ERROR: /p'
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1
for run in 1 2; do
  PGOPTIONS="-c client_min_messages=warning" psql_q -d "$DB" -f supabase/just_joined.sql
done
PGOPTIONS="-c client_min_messages=notice" psql -v ON_ERROR_STOP=1 -X -q -d "$DB" -f tests/db/just_joined_tests.sql 2>&1 \
  | sed -n 's/^psql:[^ ]* NOTICE:  //p; s/^psql:.*ERROR:  /ERROR: /p'
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1
psql_q -d "$DB" -c "set client_min_messages = warning" -f tests/db/subscription_seed.sql
for run in 1 2; do
  PGOPTIONS="-c client_min_messages=warning" psql_q -d "$DB" -f supabase/member_subscriptions.sql
done
PGOPTIONS="-c client_min_messages=notice" psql -v ON_ERROR_STOP=1 -X -q -d "$DB" -f tests/db/subscription_tests.sql 2>&1 \
  | sed -n 's/^psql:[^ ]* NOTICE:  //p; s/^psql:.*ERROR:  /ERROR: /p'
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1
for run in 1 2; do
  PGOPTIONS="-c client_min_messages=warning" psql_q -d "$DB" -f supabase/premium.sql
done
PGOPTIONS="-c client_min_messages=notice" psql -v ON_ERROR_STOP=1 -X -q -d "$DB" -f tests/db/premium_tests.sql 2>&1 \
  | sed -n 's/^psql:[^ ]* NOTICE:  //p; s/^psql:.*ERROR:  /ERROR: /p'
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1
for run in 1 2; do
  PGOPTIONS="-c client_min_messages=warning" psql_q -d "$DB" -f supabase/comeback_reminders.sql
done
PGOPTIONS="-c client_min_messages=notice" psql -v ON_ERROR_STOP=1 -X -q -d "$DB" -f tests/db/comeback_tests.sql 2>&1 \
  | sed -n 's/^psql:[^ ]* NOTICE:  //p; s/^psql:.*ERROR:  /ERROR: /p'
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1

for file in supabase/invites.sql supabase/referral_rewards.sql supabase/referral_rewards.sql; do
  PGOPTIONS="-c client_min_messages=warning" psql_q -d "$DB" -f "$file"
done
PGOPTIONS="-c client_min_messages=notice" psql -v ON_ERROR_STOP=1 -X -q -d "$DB" -f tests/db/referral_tests.sql 2>&1 \
  | sed -n 's/^psql:[^ ]* NOTICE:  //p; s/^psql:.*ERROR:  /ERROR: /p'
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1
for run in 1 2; do
  PGOPTIONS="-c client_min_messages=warning" psql_q -d "$DB" -f supabase/hello_reminders.sql
done
PGOPTIONS="-c client_min_messages=notice" psql -v ON_ERROR_STOP=1 -X -q -d "$DB" -f tests/db/hello_reminder_tests.sql 2>&1 \
  | sed -n 's/^psql:[^ ]* NOTICE:  //p; s/^psql:.*ERROR:  /ERROR: /p'
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1
for file in supabase/member_subscriptions.sql supabase/founder_welcome.sql supabase/founder_welcome.sql; do
  PGOPTIONS="-c client_min_messages=warning" psql_q -d "$DB" -f "$file"
done
PGOPTIONS="-c client_min_messages=notice" psql -v ON_ERROR_STOP=1 -X -q -d "$DB" -f tests/db/welcome_tests.sql 2>&1 \
  | sed -n 's/^psql:[^ ]* NOTICE:  //p; s/^psql:.*ERROR:  /ERROR: /p'
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1
for run in 1 2; do
  PGOPTIONS="-c client_min_messages=warning" psql_q -d "$DB" -f supabase/photo_required.sql
done
PGOPTIONS="-c client_min_messages=notice" psql -v ON_ERROR_STOP=1 -X -q -d "$DB" -f tests/db/photo_required_tests.sql 2>&1 \
  | sed -n 's/^psql:[^ ]* NOTICE:  //p; s/^psql:.*ERROR:  /ERROR: /p'
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1
for run in 1 2; do
  PGOPTIONS="-c client_min_messages=warning" psql_q -d "$DB" -f supabase/renewal_and_reply_reminders.sql
done
PGOPTIONS="-c client_min_messages=notice" psql -v ON_ERROR_STOP=1 -X -q -d "$DB" -f tests/db/renewal_reply_tests.sql 2>&1 \
  | sed -n 's/^psql:[^ ]* NOTICE:  //p; s/^psql:.*ERROR:  /ERROR: /p'
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1
for run in 1 2; do
  PGOPTIONS="-c client_min_messages=warning" psql_q -d "$DB" -f supabase/member_subscriptions.sql
  PGOPTIONS="-c client_min_messages=warning" psql_q -d "$DB" -f supabase/uganda_payments.sql
done
PGOPTIONS="-c client_min_messages=notice" psql -v ON_ERROR_STOP=1 -X -q -d "$DB" -f tests/db/uganda_payment_tests.sql 2>&1 \
  | sed -n 's/^psql:[^ ]* NOTICE:  //p; s/^psql:.*ERROR:  /ERROR: /p'
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1
PGOPTIONS="-c client_min_messages=notice" psql -v ON_ERROR_STOP=1 -X -q -d "$DB" -f tests/db/zimbabwe_free_tests.sql 2>&1 \
  | sed -n 's/^psql:[^ ]* NOTICE:  //p; s/^psql:.*ERROR:  /ERROR: /p'
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1

# The read-only diagnostics must run on the fully migrated database and on one where
# none of the setup files were applied.
psql_q -d "$DB" -f supabase/diagnostics_readonly.sql > /dev/null && echo "PASS: diagnostics run on the migrated database" || status=1
psql_q -d postgres -c "drop database if exists ${DB}_bare" -c "create database ${DB}_bare"
psql_q -d "${DB}_bare" -c "set client_min_messages = warning" -f tests/db/supabase_stub.sql
psql_q -d "${DB}_bare" -f supabase/diagnostics_readonly.sql > /dev/null && echo "PASS: diagnostics run before any setup file is applied" || status=1
psql_q -d postgres -c "drop database if exists ${DB}_bare"
psql_q -d postgres -c "drop database if exists $DB"
exit "$status"
