// Paid messaging for men in Botswana (Orange Money): he can read but not reply, reports his
// Orange Money payment, the owner confirms it in the console, and then he can chat. Women are
// never asked to pay.
// Every person here is invented.
import test from "node:test";
import assert from "node:assert/strict";
import { setup, profile, SUPABASE } from "./harness.mjs";
import { TEST_SERVICE_KEY } from "./gateway.mjs";
import { loadAdminFunction } from "./edge-runtime.mjs";

const OWNER = "owner@test.invalid";

test("men in Botswana subscribe to send messages", async (t) => {
  const env = await setup("e2e_subscriptions");
  t.after(() => env.close());
  env.gateway.options.adminFunction = await loadAdminFunction({
    SUPABASE_URL: env.gateway.url, SUPABASE_ANON_KEY: "anon-test", SUPABASE_SERVICE_ROLE_KEY: TEST_SERVICE_KEY, ADMIN_EMAIL: OWNER
  });
  await env.sql("insert into auth.users (email, email_confirmed_at) values ($1, now())", [OWNER]);
  env.gateway.passwords.set(OWNER, "Owner-pass-123");
  const naledi = await env.member("naledi@test.invalid", profile("Naledi", { age: 28, gender: "Woman", location: "Botswana", city: "Gaborone" }), { approved: true });
  await env.member("kgosi@test.invalid", profile("Kgosi", { age: 31, gender: "Man", location: "Botswana", city: "Gaborone" }), { approved: true });
  const ids = Object.fromEntries((await env.sql("select first_name, id from public.members where user_id is not null")).rows.map(r => [r.first_name, r.id]));
  await env.sql("insert into public.member_messages (sender_member_id, recipient_member_id, body) values ($1, $2, 'Hello Kgosi, nice profile!')", [ids.Naledi, ids.Kgosi]);
  assert.ok(naledi);

  const kgosi = await env.newPage({ mobile: true });
  await t.test("a new man sends 3 free messages, then sees a friendly subscribe panel instead of the reply box", async () => {
    await env.login(kgosi, "kgosi@test.invalid");
    await kgosi.waitForURL(/discover\.html$/);
    await kgosi.goto(env.base + "messages.html?member=" + ids.Naledi);
    await kgosi.waitForFunction(() => /Hello Kgosi/.test(document.getElementById("thread").textContent));
    await kgosi.waitForSelector("#compose:not(.hidden)");
    assert.match(await kgosi.textContent("#free-note"), /3 free messages left/);
    for (const [i, text] of ["Hello Naledi!", "How was your day?", "Would you like to chat more?"].entries()) {
      await kgosi.fill("#body", text);
      await kgosi.click("#compose button[type=submit]");
      await kgosi.waitForFunction(n => document.querySelectorAll(".bubble.mine").length === n, i + 1);
      if (i === 1) await kgosi.waitForFunction(() => /1 free message left/.test(document.getElementById("free-note").textContent));
    }
    await kgosi.waitForSelector("#paywall:not(.hidden)");
    assert.equal(await kgosi.isVisible("#compose"), false, "no reply box after the free messages");
    assert.equal(await kgosi.isVisible("#free-note"), false);
    assert.match(await kgosi.textContent("#paywall"), /P10 · 7 days.*P30 · 30 days/s);
    // Reopening the chat later shows the same.
    await kgosi.reload();
    await kgosi.waitForSelector("#paywall:not(.hidden)");
  });

  await t.test("after his free messages he can still write to the founder for help", async () => {
    await env.member("pike@test.invalid", profile("Pike", { age: 40, gender: "Man", location: "Uganda", city: "Gulu" }), { approved: true });
    await env.sql("update public.members set is_official = true, pays_for_messages = false where first_name = 'Pike'");
    const pike = (await env.sql("select id from public.members where first_name = 'Pike'")).rows[0].id;
    await kgosi.goto(env.base + "messages.html?member=" + pike);
    await kgosi.waitForSelector("#compose:not(.hidden)");
    assert.equal(await kgosi.isVisible("#paywall"), false, "no paywall in the founder chat");
    await kgosi.fill("#body", "Pike, how do I pay?");
    await kgosi.click("#compose button[type=submit]");
    await kgosi.waitForSelector(".bubble.mine");
    assert.equal((await env.sql("select count(*)::int n from public.member_messages where recipient_member_id = $1", [pike])).rows[0].n, 1);
    await kgosi.goto(env.base + "messages.html?member=" + ids.Naledi);
    await kgosi.waitForSelector("#paywall:not(.hidden)");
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
    // The owner's totals above the payments.
    await owner.waitForFunction(() => /1 confirmed payment/.test(document.getElementById("pay-summary").textContent));
    const summary = await owner.textContent("#pay-summary");
    assert.match(summary, /🇧🇼 Botswana\s*P10\s*received in total \(1 confirmed payment\)/);
    assert.match(summary, /Last 7 daysP10/);
    assert.match(summary, /Subscribed now1/);
    assert.match(summary, /Waiting to confirm0/);
    // Uganda (JoJo) has a card before its first payment.
    assert.match(summary, /🇺🇬 Uganda\s*UGX 0\s*received in total \(0 confirmed payments\)/);
    assert.match(summary, /Collected by JoJo · MTN MoMo Pay 25591905 · Airtel Money Pay 7336556/);
    assert.match(summary, /Collected by Oteng/);
  });

  await t.test("Oteng, a payment helper, confirms payments on her own page and can do nothing else", async () => {
    await env.sql("insert into auth.users (email, email_confirmed_at) values ('oteng@test.invalid', now())");
    env.gateway.passwords.set("oteng@test.invalid", "Oteng-pass-123");
    await env.sql(`insert into public.pk_settings (key, value) values ('payment_helpers', '["OTENG@test.invalid"]')
                   on conflict (key) do update set value = excluded.value`);
    // Kgosi renews early with a monthly payment.
    await kgosi.goto(env.base + "upgrade.html");
    await kgosi.waitForFunction(() => /active until/.test(document.getElementById("status").textContent));
    await kgosi.fill("#reference", "PP241129.0900.C88888"); await kgosi.fill("#phone", "72111222");
    await kgosi.click("#pay-form button[type=submit]");
    await kgosi.waitForFunction(() => /Waiting to be confirmed/.test(document.getElementById("history").textContent));

    const oteng = await env.newPage({ mobile: true });
    await oteng.goto(env.base + "admin/payments.html");
    await oteng.fill("#email", "oteng@test.invalid"); await oteng.fill("#password", "Oteng-pass-123");
    await oteng.click("#signin-form button[type=submit]");
    await oteng.waitForFunction(() => /Waiting to be confirmed \(1\)/.test(document.getElementById("waiting-title").textContent));
    const card = oteng.locator("#waiting article");
    assert.match(await card.textContent(), /Kgosi.*72111222.*PP241129\.0900\.C88888/s);
    assert.doesNotMatch(await card.textContent(), /Botswana|Gaborone|Man\b/, "she sees only what she needs to match the payment");
    const before = (await env.sql("select paid_until from public.members where first_name = 'Kgosi'")).rows[0].paid_until;
    await card.getByRole("button", { name: /Confirm/ }).click();
    await oteng.waitForFunction(() => /can send messages now/.test(document.getElementById("status").textContent));
    const after = (await env.sql("select paid_until from public.members where first_name = 'Kgosi'")).rows[0].paid_until;
    assert.ok(Math.abs((new Date(after) - new Date(before)) / 86400000 - 30) < 0.01, "30 more days on top of the time left");
    const overflow = await oteng.evaluate(() => document.documentElement.scrollWidth - innerWidth);
    assert.ok(overflow <= 1, "her page fits a phone");

    // She cannot use any owner action, and ordinary members cannot see payments at all.
    const statuses = await oteng.evaluate(async url => {
      const db = window.FYP.createClient();
      const { data } = await db.auth.getSession();
      const call = (action, extra = {}) => fetch(url + "/functions/v1/admin-members", { method: "POST",
        headers: { "Content-Type": "application/json", apikey: "x", Authorization: "Bearer " + data.session.access_token },
        body: JSON.stringify({ action, ...extra }) }).then(r => r.status);
      return { list: await call("list"), approve: await call("approve", { member_id: "00000000-0000-4000-8000-000000000000" }), growth: await call("growth") };
    }, SUPABASE);
    assert.deepEqual(statuses, { list: 403, approve: 403, growth: 403 });
    const member = await kgosi.evaluate(async url => {
      const { data } = await window.FYP.createClient().auth.getSession();
      return fetch(url + "/functions/v1/admin-members", { method: "POST",
        headers: { "Content-Type": "application/json", apikey: "x", Authorization: "Bearer " + data.session.access_token },
        body: JSON.stringify({ action: "list_payments" }) }).then(r => r.status);
    }, SUPABASE);
    assert.equal(member, 403, "a member who is not a helper is refused");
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
    assert.equal(await page.isVisible("input[name=plan][value=weekly]"), false, "no messaging plans for her");
    assert.equal(await page.isVisible("input[name=plan][value=monthly]"), false);
    assert.equal(await page.isVisible("#premium"), true, "she is offered Premium instead");
  });

});
