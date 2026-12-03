// The "say hello" reminder on Discover: men in Botswana who have not written yet are told their
// first 3 messages are free; men where messaging is free and women see the reminder without it.
// Every person here is invented.
import test from "node:test";
import assert from "node:assert/strict";
import { setup, profile } from "./harness.mjs";

test("the say-hello reminder mentions the free messages", async (t) => {
  const env = await setup("e2e_hello_reminder");
  t.after(() => env.close());
  await env.member("naledi@test.invalid", profile("Naledi", { gender: "Woman", location: "Botswana", city: "Gaborone" }), { approved: true });
  await env.member("kabo@test.invalid", profile("Kabo", { gender: "Man", location: "Botswana", city: "Maun" }), { approved: true });
  await env.member("juma@test.invalid", profile("Juma", { gender: "Man", location: "Kenya", city: "Nairobi" }), { approved: true });

  const nudge = async email => {
    const page = await env.newPage({ mobile: true });
    await env.login(page, email);
    await page.waitForURL(/discover\.html$/);
    await page.waitForSelector("#hello-nudge:not(.hidden)");
    await page.waitForTimeout(300);
    return { title: await page.textContent("#hello-title"), text: await page.textContent("#hello-text") };
  };

  const kabo = await nudge("kabo@test.invalid");
  assert.match(kabo.title, /Let the ladies know you're here/);
  assert.match(kabo.text, /🎁 Your first 3 messages are free\./);

  const juma = await nudge("juma@test.invalid");
  assert.match(juma.title, /Let the ladies know you're here/);
  assert.doesNotMatch(juma.text, /free/, "messaging is already free outside Botswana");

  const naledi = await nudge("naledi@test.invalid");
  assert.match(naledi.title, /Don't wait to be found/);
  assert.doesNotMatch(naledi.text, /free/);
});
