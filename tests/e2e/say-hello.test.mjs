// "Say hello" in one tap: a man who has never written opens Discover, taps 👋 Say hello on a
// profile, picks a ready-made first message and sends it. Every person here is invented.
import test from "node:test";
import assert from "node:assert/strict";
import { setup, profile } from "./harness.mjs";

test("say hello in one tap", async (t) => {
  const env = await setup("e2e_say_hello");
  t.after(() => env.close());
  await env.member("mutale@test.invalid", profile("Mutale", { age: 34, gender: "Man", location: "Zambia", city: "Lusaka" }), { approved: true });
  await env.member("chileshe@test.invalid", profile("Chileshe", { age: 27, gender: "Woman", location: "Zambia", city: "Ndola", relationship_goal: "Marriage" }), { approved: true });

  const page = await env.newPage({ mobile: true });
  await t.test("every profile card has a Say hello button with friendly first messages", async () => {
    await env.login(page, "mutale@test.invalid");
    await page.waitForURL(/discover\.html/);
    await page.waitForSelector("#profiles .card");
    const card = page.locator("#profiles .card", { hasText: "Chileshe" });
    await card.getByRole("button", { name: "Say hello to Chileshe" }).click();
    await page.waitForSelector(".hello-pop .opener");
    const openers = await page.locator(".hello-pop .opener").allTextContents();
    assert.ok(openers.length >= 3, "several openers to choose from");
    assert.ok(openers.every(o => o.includes("Chileshe")), "each one uses her name");
    assert.ok(openers.some(o => /looking for marriage/.test(o)), "one mentions what she is looking for");
    assert.ok(openers.some(o => /Ndola/.test(o)), "one mentions her city");
    const overflow = await page.evaluate(() => document.documentElement.scrollWidth - innerWidth);
    assert.ok(overflow <= 1, "fits a phone");
    await page.click(".hello-pop .close");
    assert.equal(await page.locator(".hello-pop").count(), 0, "Not now closes it");
  });

  await t.test("choosing a message opens the chat with it ready to send", async () => {
    await page.locator("#profiles .card", { hasText: "Chileshe" }).getByRole("button", { name: "Say hello to Chileshe" }).click();
    const first = await page.locator(".hello-pop .opener").first().textContent();
    await page.locator(".hello-pop .opener").first().click();
    await page.waitForURL(/messages\.html\?member=/);
    await page.waitForFunction(text => document.getElementById("body").value === text, first);
    await page.click("#compose button[type=submit]");
    await page.waitForSelector(".bubble.mine");
    const sent = (await env.sql("select body from public.member_messages")).rows.map(r => r.body);
    assert.deepEqual(sent, [first]);
  });
});
