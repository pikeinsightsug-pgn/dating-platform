// Zimbabwe: everyone (women and men) sends 3 free messages, then subscribes for $1 / 7 days or
// $2 / 30 days by EcoCash to Ernest Mutambashora. Ernest confirms Zimbabwe payments only;
// Oteng (Botswana helper) never sees them. Every person here is invented.
import test from "node:test";
import assert from "node:assert/strict";
import { setup, profile } from "./harness.mjs";
import { TEST_SERVICE_KEY } from "./gateway.mjs";
import { loadAdminFunction } from "./edge-runtime.mjs";

test("Zimbabwe payments by EcoCash", async (t) => {
  const env = await setup("e2e_zimbabwe");
  t.after(() => env.close());
  env.gateway.options.adminFunction = await loadAdminFunction({
    SUPABASE_URL: env.gateway.url, SUPABASE_ANON_KEY: "anon-test", SUPABASE_SERVICE_ROLE_KEY: TEST_SERVICE_KEY, ADMIN_EMAIL: "owner@test.invalid"
  });
  for (const [email, pass] of [["ernest-helper@test.invalid", "Ernest-pass-123"], ["oteng-helper@test.invalid", "Oteng-pass-123"]]) {
    await env.sql("insert into auth.users (email, email_confirmed_at) values ($1, now())", [email]);
    env.gateway.passwords.set(email, pass);
  }
  await env.sql(`update public.pk_settings set value = '{"Botswana": ["oteng-helper@test.invalid"], "Zimbabwe": ["ernest-helper@test.invalid"]}'
                 where key = 'payment_helper_countries'`);
  await env.member("rudo@test.invalid", profile("Rudo", { age: 27, gender: "Woman", location: "Zimbabwe", city: "Harare" }), { approved: true });
  await env.member("tendai@test.invalid", profile("Tendai", { age: 33, gender: "Man", location: "Zimbabwe", city: "Bulawayo" }), { approved: true });
  const ids = Object.fromEntries((await env.sql("select first_name, id from public.members")).rows.map(r => [r.first_name, r.id]));

  const rudo = await env.newPage({ mobile: true });
  await t.test("a woman in Zimbabwe sends 3 free messages, then sees the $1 / $2 EcoCash plans", async () => {
    await env.login(rudo, "rudo@test.invalid");
    await rudo.waitForURL(/discover\.html/);
    await rudo.goto(env.base + "messages.html?member=" + ids.Tendai);
    await rudo.waitForSelector("#compose:not(.hidden)");
    assert.match(await rudo.textContent("#free-note"), /3 free messages left\. Then subscribe from \$1 a week/);
    for (const [i, text] of ["Hi Tendai 😊", "How is Bulawayo?", "Nice to meet you"].entries()) {
      await rudo.fill("#body", text); await rudo.click("#compose button[type=submit]");
      await rudo.waitForFunction(n => document.querySelectorAll(".bubble.mine").length === n, i + 1);
    }
    await rudo.waitForSelector("#paywall:not(.hidden)");
    assert.match(await rudo.textContent("#paywall"), /\$1 · 7 days.*\$2 · 30 days/s);
    assert.match(await rudo.textContent("#paywall"), /EcoCash/);
  });

  await t.test("the Subscribe page shows EcoCash, Ernest's number and dollar prices", async () => {
    await rudo.click("#paywall a");
    await rudo.waitForURL(/upgrade\.html$/);
    await rudo.waitForFunction(() => /Choose a plan/.test(document.getElementById("status").textContent));
    assert.equal(await rudo.textContent("#price-weekly"), "$1");
    assert.equal(await rudo.textContent("#price-monthly"), "$2");
    assert.match(await rudo.textContent("#note-weekly"), /Premium included/);
    assert.match(await rudo.textContent(".payee"), /\+263 77 257 0410.*Ernest Mutambashora/s);
    assert.match(await rudo.textContent("#how-title"), /EcoCash/);
    assert.equal(await rudo.isVisible("#premium"), false, "no separate Premium in Zimbabwe");
    assert.equal(await rudo.textContent("#amount-text"), "$2");
    await rudo.check("input[name=plan][value=weekly]");
    assert.equal(await rudo.textContent("#amount-text"), "$1");
    await rudo.fill("#reference", "MP241206.1830.Z12345"); await rudo.fill("#phone", "+263 77 111 2222");
    await rudo.click("#pay-form button[type=submit]");
    await rudo.waitForFunction(() => /Weekly · \$1 · 7 days.*Waiting to be confirmed/s.test(document.getElementById("history").textContent));
    const row = (await env.sql("select amount::text, currency, country from public.member_payments")).rows;
    assert.deepEqual(row, [{ amount: "1.00", currency: "USD", country: "Zimbabwe" }]);
  });

  const signIn = async (email, password) => {
    const page = await env.newPage({ mobile: true });
    await page.goto(env.base + "admin/payments.html");
    await page.fill("#email", email); await page.fill("#password", password);
    await page.click("#signin-form button[type=submit]");
    await page.waitForFunction(() => /Waiting to be confirmed \(\d+\)/.test(document.getElementById("waiting-title").textContent));
    return page;
  };

  await t.test("Oteng (Botswana helper) does not see Zimbabwe payments", async () => {
    const oteng = await signIn("oteng-helper@test.invalid", "Oteng-pass-123");
    assert.match(await oteng.textContent("#waiting-title"), /\(0\)/);
    const { id } = (await env.sql("select id from public.member_payments")).rows[0];
    const status = await oteng.evaluate(async ({ url, id }) => {
      const { data } = await window.FYP.createClient().auth.getSession();
      return fetch(url + "/functions/v1/admin-members", { method: "POST",
        headers: { "Content-Type": "application/json", apikey: "x", Authorization: "Bearer " + data.session.access_token },
        body: JSON.stringify({ action: "confirm_payment", payment_id: id }) }).then(r => r.status);
    }, { url: "https://cyvkpcwjkeifpvegwhpt.supabase.co", id });
    assert.equal(status, 403, "she cannot confirm a Zimbabwe payment");
  });

  await t.test("Ernest confirms it, and Rudo can chat again", async () => {
    const ernest = await signIn("ernest-helper@test.invalid", "Ernest-pass-123");
    assert.match(await ernest.textContent("#waiting-title"), /\(1\)/);
    const card = ernest.locator("#waiting article");
    assert.match(await card.textContent(), /\$1 · 7 days.*Rudo.*MP241206\.1830\.Z12345/s);
    await card.getByRole("button", { name: /Confirm/ }).click();
    await ernest.waitForFunction(() => /can send messages now/.test(document.getElementById("status").textContent));
    await rudo.goto(env.base + "messages.html?member=" + ids.Tendai);
    await rudo.waitForSelector("#compose:not(.hidden)");
    await rudo.fill("#body", "I'm back 😊"); await rudo.click("#compose button[type=submit]");
    await rudo.waitForFunction(() => document.querySelectorAll(".bubble.mine").length === 4);
  });
});
