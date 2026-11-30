// Referral rewards: Mpho shares his invite link, Kgosi joins through it and subscribes, and
// once the payment is confirmed Mpho gets 7 free days and Kgosi 3 extra days.
// Every person here is invented.
import test from "node:test";
import assert from "node:assert/strict";
import { setup, profile, ALL } from "./harness.mjs";

test("members earn free days when friends they invited subscribe", async (t) => {
  const env = await setup("e2e_referrals", [...ALL, "supabase/invites.sql", "supabase/referral_rewards.sql"]);
  t.after(() => env.close());
  await env.member("mpho@test.invalid", profile("Mpho", { age: 33, gender: "Man", location: "Botswana", city: "Gaborone" }), { approved: true });
  await env.member("naledi@test.invalid", profile("Naledi", { age: 28, gender: "Woman", location: "Botswana", city: "Gaborone" }), { approved: true });
  const code = (await env.sql("select invite_code from public.members where first_name = 'Mpho'")).rows[0].invite_code;
  const days = ts => (new Date(ts) - Date.now()) / 86400000;

  const mpho = await env.newPage({ mobile: true });
  await t.test("the dashboard tells a paying member what he earns per friend", async () => {
    await env.login(mpho, "mpho@test.invalid");
    await mpho.waitForURL(/discover\.html$/);
    await mpho.goto(env.base + "dashboard.html");
    await mpho.waitForSelector("#invite-reward:not(.hidden)");
    assert.equal(await mpho.textContent("#invite-reward"), "🎁 Get 7 days of free messaging for every friend who subscribes. They get 3 days extra too.");
    assert.equal(await mpho.inputValue("#invite-link"), "https://pkconnectonline.com/?invite=" + code);
    const overflow = await mpho.evaluate(() => document.documentElement.scrollWidth - innerWidth);
    assert.ok(overflow <= 1, "the invite card fits a phone");
  });

  await t.test("a friend who opens the link and joins is linked to Mpho", async () => {
    await env.member("kgosi@test.invalid", profile("Kgosi", { age: 31, gender: "Man", location: "Botswana", city: "Maun" }), { approved: true });
    const kgosi = await env.newPage({ mobile: true });
    await kgosi.goto(env.base + "?invite=" + code);
    await env.login(kgosi, "kgosi@test.invalid");
    await kgosi.waitForURL(/discover\.html$/);
    for (let i = 0; i < 50; i++) {
      const row = (await env.sql("select i.first_name from public.members f join public.members i on i.id = f.invited_by where f.first_name = 'Kgosi'")).rows[0];
      if (row) { assert.equal(row.first_name, "Mpho"); break; }
      assert.ok(i < 49, "the invite was claimed");
      await kgosi.waitForTimeout(100);
    }

    await kgosi.goto(env.base + "upgrade.html");
    await kgosi.waitForFunction(() => /Earn free days/.test(document.body.textContent));
    await kgosi.check("input[name=plan][value=weekly]");
    await kgosi.fill("#reference", "PP241130.1000.R11111");
    await kgosi.fill("#phone", "72 333 444");
    await kgosi.click("#pay-form button[type=submit]");
    await kgosi.waitForFunction(() => /received your payment details/.test(document.getElementById("status").textContent));
    assert.equal((await env.sql("select count(*)::int as n from public.referral_rewards")).rows[0].n, 0, "nothing is earned before the payment is confirmed");
  });

  await t.test("when the owner confirms the payment, both get their days", async () => {
    const { id } = (await env.sql("select id from public.member_payments where reference = 'PP241130.1000.R11111'")).rows[0];
    await env.sql("select public.pk_confirm_member_payment($1)", [id]);
    const rows = Object.fromEntries((await env.sql("select first_name, paid_until, free_until from public.members where first_name in ('Mpho', 'Kgosi')")).rows.map(r => [r.first_name, r]));
    assert.ok(Math.abs(days(rows.Mpho.free_until) - 7) < 0.01, "Mpho gets 7 free days");
    assert.ok(Math.abs(days(rows.Kgosi.paid_until) - 10) < 0.01, "Kgosi gets the weekly plan plus 3 days");

    await mpho.reload();
    await mpho.waitForFunction(() => /subscribed/.test(document.getElementById("invite-count").textContent));
    assert.equal(await mpho.textContent("#invite-count"), "🎉 1 friend joined · 1 subscribed · 7 days free earned");
    await mpho.goto(env.base + "upgrade.html");
    await mpho.waitForFunction(() => /Messaging is free for you until/.test(document.getElementById("status").textContent));
  });

  await t.test("a member who messages free is told what her friends get", async () => {
    const naledi = await env.newPage({ mobile: true });
    await env.login(naledi, "naledi@test.invalid");
    await naledi.waitForURL(/discover\.html$/);
    await naledi.goto(env.base + "dashboard.html");
    await naledi.waitForSelector("#invite-reward:not(.hidden)");
    assert.equal(await naledi.textContent("#invite-reward"), "🎁 Friends who join with your link get 3 days extra when they subscribe.");
  });
});
