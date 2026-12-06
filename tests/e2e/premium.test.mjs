// Premium (Botswana, P20 / 30 days): without it, "who liked you" shows blurred cards and how to
// unlock them; she buys Premium on the Subscribe page; after confirmation she sees who liked
// her, gets a crown and is shown first in Discover. Members elsewhere keep it free.
// Every person here is invented.
import test from "node:test";
import assert from "node:assert/strict";
import { setup, profile, ALL } from "./harness.mjs";

const FILES = [...ALL, "supabase/smart_discovery.sql", "supabase/question_of_the_day.sql", "supabase/likes_and_matches.sql", "supabase/premium.sql"];

test("Premium in Botswana", async (t) => {
  const env = await setup("e2e_premium", FILES);
  t.after(() => env.close());
  await env.member("kabelo@test.invalid", profile("Kabelo", { age: 33, gender: "Man", location: "Botswana", city: "Gaborone" }), { approved: true });
  await env.member("naledi@test.invalid", profile("Naledi", { age: 28, gender: "Woman", location: "Botswana", city: "Gaborone" }), { approved: true });
  await env.member("lesedi@test.invalid", profile("Lesedi", { age: 30, gender: "Woman", location: "Botswana", city: "Gaborone" }), { approved: true });
  await env.member("rudo@test.invalid", profile("Rudo", { age: 29, gender: "Woman", location: "Zimbabwe", city: "Harare" }), { approved: true });
  const ids = Object.fromEntries((await env.sql("select first_name, id from public.members")).rows.map(r => [r.first_name, r.id]));
  await env.sql("update public.pk_settings set value = to_jsonb(now() - interval '1 minute') where key = 'premium_from'");
  await env.sql("insert into public.member_likes (liker_id, liked_id) values ($1, $2), ($1, $3)", [ids.Kabelo, ids.Naledi, ids.Rudo]);

  const naledi = await env.newPage({ mobile: true });
  await t.test("without Premium she sees that someone likes her, but not who", async () => {
    await env.login(naledi, "naledi@test.invalid");
    await naledi.waitForURL(/discover\.html/);
    await naledi.waitForSelector("#likes-banner:not(.hidden)");
    assert.match(await naledi.textContent("#likes-banner"), /1 person likes you/);
    await naledi.click("#likes-banner button");
    await naledi.waitForSelector("#liked-you:not(.hidden) .mini.locked");
    const box = await naledi.textContent("#liked-you");
    assert.doesNotMatch(box, /Kabelo/, "the name stays hidden");
    assert.match(box, /See who with Premium/);
    await naledi.click("#liked-you .unlock a");
    await naledi.waitForURL(/upgrade\.html#premium$/);
  });

  await t.test("she buys Premium for P20 on the Subscribe page", async () => {
    await naledi.waitForSelector("#premium:not(.hidden)");
    assert.match(await naledi.textContent("#premium"), /Shown first in Discover.*See who liked you.*Premium badge/s);
    await naledi.waitForFunction(() => /Messaging is free for you/.test(document.getElementById("status").textContent));
    assert.equal(await naledi.isVisible("input[name=plan][value=weekly]"), false, "women are not offered messaging plans");
    assert.equal(await naledi.isChecked("input[name=plan][value=premium]"), true);
    assert.equal(await naledi.textContent("#amount-text"), "P20");
    await naledi.fill("#reference", "PP241201.1830.P20002"); await naledi.fill("#phone", "72444555");
    await naledi.click("#pay-form button[type=submit]");
    await naledi.waitForFunction(() => /Premium · P20.*Waiting to be confirmed/s.test(document.getElementById("history").textContent));
    const { id } = (await env.sql("select id from public.member_payments where reference = 'PP241201.1830.P20002'")).rows[0];
    await env.sql("select public.pk_confirm_member_payment($1)", [id]);
    await naledi.reload();
    await naledi.waitForFunction(() => /You have Premium until/.test(document.getElementById("premium-state").textContent));
  });

  await t.test("with Premium she sees who liked her", async () => {
    await naledi.goto(env.base + "discover.html");
    await naledi.waitForSelector("#likes-banner:not(.hidden)");
    await naledi.click("#likes-banner button");
    await naledi.waitForFunction(() => /Kabelo/.test(document.getElementById("liked-you").textContent));
    assert.equal(await naledi.locator("#liked-you .mini.locked").count(), 0);
  });

  await t.test("others see her first in Discover, with a crown", async () => {
    const kabelo = await env.newPage({ mobile: true });
    await env.login(kabelo, "kabelo@test.invalid");
    await kabelo.waitForURL(/discover\.html/);
    await kabelo.waitForSelector("#profiles .card");
    const first = kabelo.locator("#profiles .card").first();
    assert.match(await first.locator("h2").textContent(), /^Naledi, 28$/);
    assert.match(await first.textContent(), /👑 Premium/);
    assert.doesNotMatch(await kabelo.locator("#profiles .card", { hasText: "Lesedi" }).textContent(), /👑/, "no crown without Premium");
    await first.locator("button.open").click();
    await kabelo.waitForSelector("#dialog-premium:not(.hidden)");
  });

  await t.test("members outside Botswana keep who liked you free and are not offered separate Premium", async () => {
    const rudo = await env.newPage({ mobile: true });
    await env.login(rudo, "rudo@test.invalid");
    await rudo.waitForURL(/discover\.html/);
    await rudo.waitForSelector("#likes-banner:not(.hidden)");
    await rudo.click("#likes-banner button");
    await rudo.waitForFunction(() => /Kabelo/.test(document.getElementById("liked-you").textContent));
    await rudo.goto(env.base + "upgrade.html");
    await rudo.waitForFunction(() => /3 more free messages/.test(document.getElementById("status").textContent));
    assert.equal(await rudo.isVisible("#premium"), false, "no separate Premium in Zimbabwe");
    assert.equal(await rudo.textContent("#price-weekly"), "$1", "Zimbabwe prices");
  });
});
