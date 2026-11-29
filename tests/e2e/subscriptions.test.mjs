// Paid messaging for men who join after the first 100 founding members (Botswana, Orange Money):
// he can read but not reply, reports his Orange Money payment, the owner confirms it in the
// console, and then he can chat. Women and founding members are never asked to pay.
// Every person here is invented.
import test from "node:test";
import assert from "node:assert/strict";
import { setup, profile, SUPABASE } from "./harness.mjs";
import { TEST_SERVICE_KEY } from "./gateway.mjs";
import { loadAdminFunction } from "./edge-runtime.mjs";

const OWNER = "owner@test.invalid";

test("men who join after the first 100 subscribe to send messages", async (t) => {
  const env = await setup("e2e_subscriptions");
  t.after(() => env.close());
  env.gateway.options.adminFunction = await loadAdminFunction({
    SUPABASE_URL: env.gateway.url, SUPABASE_ANON_KEY: "anon-test", SUPABASE_SERVICE_ROLE_KEY: TEST_SERVICE_KEY, ADMIN_EMAIL: OWNER
  });
  await env.sql("insert into auth.users (email, email_confirmed_at) values ($1, now())", [OWNER]);
  env.gateway.passwords.set(OWNER, "Owner-pass-123");
  // The first 100 founding members (records without a login), then the people in this story.
  await env.sql(`insert into public.members (first_name, age, gender, location, city, relationship_goal, bio, approved, created_at)
                 select 'Founder' || i, 30, 'Woman', 'Uganda', 'Kampala', 'Marriage', 'x', false, now() - interval '30 days'
                 from generate_series(1, 100) i`);
  const naledi = await env.member("naledi@test.invalid", profile("Naledi", { age: 28, gender: "Woman", location: "Botswana", city: "Gaborone" }), { approved: true });
  await env.member("kgosi@test.invalid", profile("Kgosi", { age: 31, gender: "Man", location: "Botswana", city: "Gaborone" }), { approved: true });
  const ids = Object.fromEntries((await env.sql("select first_name, id from public.members where user_id is not null")).rows.map(r => [r.first_name, r.id]));
  await env.sql("insert into public.member_messages (sender_member_id, recipient_member_id, body) values ($1, $2, 'Hello Kgosi, nice profile!')", [ids.Naledi, ids.Kgosi]);
  assert.ok(naledi);

  const kgosi = await env.newPage({ mobile: true });
  await t.test("he can read her message, but sees a friendly subscribe panel instead of the reply box", async () => {
    await env.login(kgosi, "kgosi@test.invalid");
    await kgosi.waitForURL(/discover\.html$/);
    await kgosi.goto(env.base + "messages.html?member=" + ids.Naledi);
    await kgosi.waitForFunction(() => /Hello Kgosi/.test(document.getElementById("thread").textContent));
    await kgosi.waitForSelector("#paywall:not(.hidden)");
    assert.equal(await kgosi.isVisible("#compose"), false, "no reply box");
    assert.match(await kgosi.textContent("#paywall"), /P10 · 7 days.*P30 · 30 days/s);
  });

  await t.test("the Subscribe page shows the plans and the Orange Money number, and takes his transaction ID", async () => {
    await kgosi.click("#paywall a");
    await kgosi.waitForURL(/upgrade\.html$/);
    await kgosi.waitForFunction(() => /Choose a plan/.test(document.getElementById("status").textContent));
    assert.match(await kgosi.textContent(".payee"), /72 650 984.*Oteng Kgomanyane/s);
    assert.equal(await kgosi.textContent("#amount-text"), "P30", "monthly is chosen by default");
    await kgosi.check("input[name=plan][value=weekly]");
    assert.equal(await kgosi.textContent("#amount-text"), "P10");
    await kgosi.click("#pay-form button[type=submit]");
    assert.match(await kgosi.textContent("#form-error"), /transaction ID/, "the ID is required");
    await kgosi.fill("#reference", "PP241129.0815.B77777");
    await kgosi.fill("#phone", "72 111 222");
    await kgosi.click("#pay-form button[type=submit]");
    await kgosi.waitForFunction(() => /received your payment details/.test(document.getElementById("status").textContent));
    assert.match(await kgosi.textContent("#history"), /Weekly · P10.*Waiting to be confirmed/s);
    const row = (await env.sql("select plan, amount_pula, reference, payer_phone, status from public.member_payments")).rows;
    assert.deepEqual(row, [{ plan: "weekly", amount_pula: 10, reference: "PP241129.0815.B77777", payer_phone: "72111222", status: "pending" }]);
    const overflow = await kgosi.evaluate(() => document.documentElement.scrollWidth - innerWidth);
    assert.ok(overflow <= 1, "the Subscribe page fits a phone");
  });

  await t.test("the owner confirms the payment in the console", async () => {
    const owner = await env.newPage();
    await owner.goto(env.base + "admin/");
    await owner.fill("#project", SUPABASE); await owner.fill("#anon", "sb_publishable_test");
    await owner.fill("#email", OWNER); await owner.fill("#password", "Owner-pass-123");
    await owner.click("#signin");
    await owner.waitForFunction(() => /Loaded \d+ profiles/.test(document.getElementById("status").textContent));
    assert.match(await owner.textContent("#function-version"), /up to date/);
    await owner.waitForFunction(() => /1 to confirm/.test(document.getElementById("payments-title").textContent));
    const card = owner.locator("#payments article").filter({ hasText: "Kgosi" });
    assert.match(await card.textContent(), /PP241129\.0815\.B77777.*72111222/s);
    await card.getByRole("button", { name: /Confirm/ }).click();
    await owner.waitForFunction(() => /Payment confirmed/.test(document.getElementById("status").textContent));
    const { paid_until } = (await env.sql("select paid_until from public.members where first_name = 'Kgosi'")).rows[0];
    const days = (new Date(paid_until) - Date.now()) / 86400000;
    assert.ok(days > 6.9 && days <= 7.01, "7 days of messaging");
  });

  await t.test("after the owner confirms, he can reply", async () => {
    await kgosi.goto(env.base + "messages.html?member=" + ids.Naledi);
    await kgosi.waitForSelector("#compose:not(.hidden)");
    assert.equal(await kgosi.isVisible("#paywall"), false);
    await kgosi.fill("#body", "Hello Naledi, thank you!");
    await kgosi.click("#compose button[type=submit]");
    await kgosi.waitForSelector(".bubble.mine");
    await kgosi.goto(env.base + "upgrade.html");
    await kgosi.waitForFunction(() => /active until/.test(document.getElementById("status").textContent));
    assert.match(await kgosi.textContent("#history"), /Confirmed/);
  });

  await t.test("women message free and are told so on the Subscribe page", async () => {
    const page = await env.newPage();
    await env.login(page, "naledi@test.invalid");
    await page.waitForURL(/discover\.html$/);
    await page.goto(env.base + "messages.html?member=" + ids.Kgosi);
    await page.waitForSelector("#compose:not(.hidden)");
    assert.equal(await page.isVisible("#paywall"), false);
    await page.goto(env.base + "upgrade.html");
    await page.waitForFunction(() => /free for you/.test(document.getElementById("status").textContent));
    assert.equal(await page.isVisible("#buy"), false, "no payment form for her");
  });

  await t.test("a founding member is thanked and never asked to pay", async () => {
    await env.sql("update public.members set founding_member = true, pays_for_messages = false, paid_until = null where first_name = 'Kgosi'");
    await kgosi.goto(env.base + "upgrade.html");
    await kgosi.waitForFunction(() => /founding members/.test(document.getElementById("status").textContent));
  });
});
