// "New photos to check" in the owner console: accept a genuine photo, remove one that is not
// (the member is told why by the founder account and asked for a genuine photo), and accept
// all shown. Every person here is invented.
import test from "node:test";
import assert from "node:assert/strict";
import { setup, profile, ALL, SUPABASE } from "./harness.mjs";
import { TEST_SERVICE_KEY } from "./gateway.mjs";
import { loadAdminFunction } from "./edge-runtime.mjs";

const OWNER = "owner@test.invalid";

test("owner checks new photos", async (t) => {
  const env = await setup("e2e_photo_review", [...ALL, "supabase/photo_required.sql"]);
  t.after(() => env.close());
  env.gateway.options.adminFunction = await loadAdminFunction({
    SUPABASE_URL: env.gateway.url, SUPABASE_ANON_KEY: "anon-test", SUPABASE_SERVICE_ROLE_KEY: TEST_SERVICE_KEY, ADMIN_EMAIL: OWNER
  });
  await env.sql("insert into auth.users (email, email_confirmed_at) values ($1, now())", [OWNER]);
  env.gateway.passwords.set(OWNER, "Owner-pass-123");
  await env.member("pike@test.invalid", profile("Pike", { age: 40, gender: "Man", location: "Botswana" }), { approved: true });
  await env.sql("update public.members set is_official = true where first_name = 'Pike'");
  for (const [name, gender] of [["Lerato", "Woman"], ["Fakey", "Man"], ["Thandi", "Woman"]]) {
    await env.member(name.toLowerCase() + "@test.invalid", profile(name, { age: 29, gender, location: "Uganda", city: "Kampala" }), { approved: true });
  }
  // Set up as if each member had uploaded it (the database only lets members set their own photo).
  const setPhoto = (id, path) => env.sql(`begin; set local session_replication_role = replica;
    update public.members set profile_photo_url = '${path}' where id = '${id}'; commit;`);
  // Each of them has a profile photo (in their own private folder).
  const members = (await env.sql("select id, user_id, first_name from public.members where not is_official")).rows;
  for (const m of members) {
    const path = m.user_id + "/profile.jpg";
    await env.sql("insert into storage.objects (bucket_id, name, owner) values ('profile-photos', $1, $2)", [path, m.user_id]);
    await setPhoto(m.id, path);
  }

  const owner = await env.newPage();
  await owner.goto(env.base + "admin/");
  await owner.fill("#project", SUPABASE); await owner.fill("#anon", "sb_publishable_test");
  await owner.fill("#email", OWNER); await owner.fill("#password", "Owner-pass-123");
  await owner.click("#signin");
  await owner.waitForFunction(() => /Loaded \d+ profiles/.test(document.getElementById("status").textContent));
  assert.match(await owner.textContent("#function-version"), /up to date/);
  const card = name => owner.locator("#photos article").filter({ has: owner.locator("h3", { hasText: name }) });

  await t.test("every new photo is listed once, newest members first", async () => {
    await owner.waitForFunction(() => /New photos to check \(3\)/.test(document.getElementById("photos-title").textContent));
    assert.equal(await owner.locator("#photos article").count(), 3);
    assert.equal(await card("Pike").count(), 0, "the founder account is not listed");
  });

  await t.test("accepting a genuine photo takes it off the list", async () => {
    await card("Lerato").getByRole("button", { name: /Looks genuine/ }).click();
    await owner.waitForFunction(() => /New photos to check \(2\)/.test(document.getElementById("photos-title").textContent));
    const row = (await env.sql("select photo_reviewed_path = profile_photo_url as ok from public.members where first_name = 'Lerato'")).rows[0];
    assert.equal(row.ok, true);
  });

  await t.test("removing a photo that is not genuine asks the member for a real one", async () => {
    await card("Fakey").getByRole("button", { name: /Remove photo/ }).click();
    await owner.waitForFunction(() => /asked for a genuine photo/.test(document.getElementById("status").textContent));
    const row = (await env.sql("select profile_photo_url, photo_removed_at is not null as removed from public.members where first_name = 'Fakey'")).rows[0];
    assert.deepEqual(row, { profile_photo_url: null, removed: true });
    assert.equal((await env.sql("select count(*)::int n from storage.objects o join public.members m on o.name like m.user_id::text || '/%' where m.first_name = 'Fakey'")).rows[0].n, 0, "the file is deleted");
    const note = (await env.sql("select mm.body from public.member_messages mm join public.members m on m.id = mm.recipient_member_id where m.first_name = 'Fakey'")).rows;
    assert.equal(note.length, 1);
    assert.match(note[0].body, /removed your profile photo because it does not clearly show your own face.*– Pike/s);

    // He now sees the photo screen, even though he joined before.
    const fakey = await env.newPage({ mobile: true });
    await env.login(fakey, "fakey@test.invalid");
    await fakey.waitForURL(/discover\.html/);
    await fakey.waitForSelector(".photo-gate");
  });

  await t.test("accept all shown, and a changed photo comes back to the list", async () => {
    await owner.click("#photos-accept-all");
    await owner.waitForFunction(() => /No new photos to check/.test(document.getElementById("photos").textContent));
    const thandi = (await env.sql("select id, user_id from public.members where first_name = 'Thandi'")).rows[0];
    const path = thandi.user_id + "/new.jpg";
    await env.sql("insert into storage.objects (bucket_id, name, owner) values ('profile-photos', $1, $2)", [path, thandi.user_id]);
    await setPhoto(thandi.id, path);
    await owner.click("#photos-refresh");
    await owner.waitForFunction(() => /New photos to check \(1\)/.test(document.getElementById("photos-title").textContent));
  });
});
