-- Runs just before supabase/member_subscriptions.sql is first applied in the test database:
-- 105 synthetic members who joined long before everyone else (the first 100 are the
-- "founding" members, who pay like everyone else). Odd numbers are men; 1, 101 and 102 live
-- in Botswana, 103 in Zambia. Synthetic data only.
insert into public.members (first_name, age, gender, location, city, relationship_goal, bio, approved, created_at)
select 'Seed' || i, 30, case when i % 2 = 1 then 'Man' else 'Woman' end,
       case when i in (1, 101, 102) then 'Botswana' when i = 103 then 'Zambia' else 'Uganda' end,
       'Town', 'Marriage', 'seed', true, timestamptz '2000-01-01' + i * interval '1 minute'
from generate_series(1, 105) i;
