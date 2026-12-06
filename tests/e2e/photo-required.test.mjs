// New members add a photo before meeting people: joining stays quick, then Discover and
// Messages show "Add your photo to start" until they upload one. Members who joined before
// the rule are not affected. Every person here is invented.
import test from "node:test";
import assert from "node:assert/strict";
import { setup, profile, ALL, PNG, confirmCrop } from "./harness.mjs";

test("new members add a photo before meeting people", async (t) => {
  const env = await setup("e2e_photo_required", [...ALL, "supabase/photo_required.sql"]);
  t.after(() => env.close());
  await env.member("akello@test.invalid", profile("Akello", { age: 30, gender: "Woman", location: "Uganda", city: "Gulu" }), { approved: true });
  await env.sql("update public.members set created_at = now() - interval '30 days' where first_name = 'Akello'");
  const ids = Object.fromEntries((await env.sql("select first_name, id from public.members")).rows.map(r => [r.first_name, r.id]));

  const page = await env.newPage({ mobile: true });
  await t.test("a new member joins without a photo and is asked to add one before meeting people", async () => {
    await env.fillRegistration(page, { name: "Okello", email: "okello@test.invalid", gender: "Man", seeking: "Women", location: "Uganda", city: "Lira" });
    await page.click("#register-form button[type=submit]");
    await page.waitForURL(/discover\.html/);
    await page.waitForSelector(".photo-gate");
    assert.match(await page.textContent(".photo-gate"), /Add your photo to start, Okello/);
    assert.equal(await page.locator("#profiles .card").count(), 0, "no profiles behind the photo screen");
    await page.goto(env.base + "messages.html?member=" + ids.Akello);
    await page.waitForSelector(".photo-gate");
    assert.equal(await page.isVisible("#compose"), false, "no chatting without a photo");
  });

  await t.test("after adding a photo he goes straight back to meeting people", async () => {
    await page.click(".photo-gate a");
    await page.waitForURL(/dashboard\.html\?photo=required/);
    await page.waitForSelector("#profile-panel:not(.hidden)");
    await page.setInputFiles("#photo-file", { name: "me.png", mimeType: "image/png", buffer: PNG });
    await confirmCrop(page);
    await page.click("#upload-photo");
    await page.waitForSelector("#photo-next");
    await page.click("#photo-next");
    await page.waitForURL(/discover\.html/);
    await page.waitForSelector("#profiles .card");
    assert.equal(await page.locator(".photo-gate").count(), 0);
    await page.goto(env.base + "messages.html?member=" + ids.Akello);
    await page.waitForSelector("#compose:not(.hidden)");
  });

  await t.test("members who joined before the rule carry on without a photo", async () => {
    const old = await env.newPage({ mobile: true });
    await env.login(old, "akello@test.invalid");
    await old.waitForURL(/discover\.html/);
    await old.waitForSelector("#profiles .card");
    assert.equal(await old.locator(".photo-gate").count(), 0);
  });
});
