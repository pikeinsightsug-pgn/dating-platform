// Uganda: women message free; men send 3 free messages, then pay UGX 3,000 / 7 days or
// UGX 8,000 / 30 days by MTN MoMo Pay (merchant code 25591905). Every person here is invented.
import test from "node:test";
import assert from "node:assert/strict";
import { setup, profile, ALL } from "./harness.mjs";

test("Uganda payments by MTN MoMo Pay", async (t) => {
  const env = await setup("e2e_uganda", [...ALL, "supabase/uganda_payments.sql"]);
  t.after(() => env.close());
  await env.member("okello@test.invalid", profile("Okello", { age: 32, gender: "Man", location: "Uganda", city: "Gulu" }), { approved: true });
  await env.member("akello@test.invalid", profile("Akello", { age: 28, gender: "Woman", location: "Uganda", city: "Lira" }), { approved: true });

  await t.test("a man in Uganda sees MoMo Pay steps, the merchant code and UGX prices", async () => {
    const page = await env.newPage({ mobile: true });
    await env.login(page, "okello@test.invalid");
    await page.waitForURL(/discover\.html/);
    await page.goto(env.base + "upgrade.html");
    await page.waitForFunction(() => /3 more free messages/.test(document.getElementById("status").textContent));
    assert.equal(await page.textContent("#price-weekly"), "UGX 3,000");
    assert.equal(await page.textContent("#price-monthly"), "UGX 8,000");
    assert.match(await page.textContent("#note-monthly"), /save UGX 4,000/);
    assert.match(await page.textContent("#step-open"), /\*165#.*MoMo Pay/);
    assert.match(await page.textContent(".payee"), /Merchant code.*25591905.*JOAN/s);
    assert.equal(await page.textContent("#amount-text"), "UGX 8,000");
    await page.check("input[name=plan][value=weekly]");
    assert.equal(await page.textContent("#amount-text"), "UGX 3,000");
    await page.fill("#reference", "106027"); await page.fill("#phone", "0772 123 456");
    await page.click("#pay-form button[type=submit]");
    await page.waitForFunction(() => /Weekly · UGX 3,000 · 7 days.*Waiting to be confirmed/s.test(document.getElementById("history").textContent));
    // Chat first, check later.
    assert.match(await page.textContent("#status"), /You can chat now while we check your payment/);
    const overflow = await page.evaluate(() => document.documentElement.scrollWidth - innerWidth);
    assert.ok(overflow <= 1, "fits a phone");
  });

  await t.test("a woman in Uganda messages free", async () => {
    const page = await env.newPage({ mobile: true });
    await env.login(page, "akello@test.invalid");
    await page.waitForURL(/discover\.html/);
    await page.goto(env.base + "upgrade.html");
    await page.waitForFunction(() => /free for you/.test(document.getElementById("status").textContent));
  });
});
