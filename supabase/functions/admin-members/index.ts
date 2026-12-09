import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { isMemberPhotoPathOwnedByUser } from "../_shared/member-photo-path.js";
import { COUNTRIES } from "../_shared/countries.js";
import { growthStats, nudgeStats } from "../_shared/growth-stats.js";

// Bump when this function changes; the owner console compares it with the version it expects,
// so the owner can see whether the deployed function is current without opening Supabase.
const FUNCTION_VERSION = "2026-12-09a";

// Lists are read in pages so the console keeps showing everyone as the community grows
// (a single request returns at most 1000 rows). `page` builds the query for one range.
const PAGE_ROWS = 1000;
async function readAllRows<T>(page: (from: number, to: number) => PromiseLike<{ data: T[] | null; error: { message: string } | null }>) {
  const rows: T[] = [];
  for (let from = 0; ; from += PAGE_ROWS) {
    const { data, error } = await page(from, from + PAGE_ROWS - 1);
    if (error) return { data: null, error };
    rows.push(...(data || []));
    if (!data || data.length < PAGE_ROWS) return { data: rows, error: null };
  }
}

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  const json = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), {
      status,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });

  if (req.method !== "POST") return json({ error: "POST required" }, 405);

  const url = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const adminEmail = Deno.env.get("ADMIN_EMAIL")?.trim().toLowerCase();
  if (!url || !anonKey || !serviceKey || !adminEmail) {
    return json({ error: "Admin endpoint is not configured." }, 500);
  }

  const authHeader = req.headers.get("Authorization") || "";
  const token = authHeader.replace(/^Bearer\s+/i, "");
  if (!token || token === authHeader) return json({ error: "Sign in required." }, 401);

  const authClient = createClient(url, anonKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: { user }, error: authError } = await authClient.auth.getUser(token);
  if (authError || !user || !user.email || !user.email_confirmed_at) {
    return json({ error: "Not authorized for owner actions." }, 403);
  }
  const isOwner = user.email.toLowerCase() === adminEmail;

  let body: {
    action?: string; member_id?: string; user_id?: string; identity_verified?: boolean;
    status?: string; legacy_id?: string; is_test_account?: boolean; is_official?: boolean; notes?: string; photo_id?: string;
    email?: string; consent?: boolean; redirect_to?: string; profile?: Record<string, unknown>;
    payment_id?: string; note?: string; decision?: string; photo_path?: string; member_ids?: string[];
  };
  try { body = await req.json(); } catch { return json({ error: "Invalid JSON." }, 400); }

  const db = createClient(url, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // Payment helpers (for example the person who holds the Orange Money phone) may only list,
  // confirm and reject payments. The owner names them with one SQL line, see
  // supabase/member_subscriptions.sql. Everything else stays owner-only.
  // A helper may be named for all countries ('payment_helpers') or for some countries only
  // ('payment_helper_countries', e.g. {"Botswana": [...], "Zimbabwe": [...]}); a country helper
  // sees and decides only that country's payments.
  const PAYMENT_ACTIONS = ["list_payments", "confirm_payment", "reject_payment"];
  let helperCountries: Set<string> | "all" = "all";
  if (!isOwner) {
    let helper = false;
    if (PAYMENT_ACTIONS.includes(String(body.action))) {
      const me = user.email.toLowerCase();
      const emails = (v: unknown) => Array.isArray(v) ? v.map(e => String(e).trim().toLowerCase()) : [];
      const { data: settings } = await db.from("pk_settings").select("key, value").in("key", ["payment_helpers", "payment_helper_countries"]);
      const all = (settings || []).find(r => r.key === "payment_helpers");
      const byCountry = (settings || []).find(r => r.key === "payment_helper_countries");
      if (all && emails(all.value).includes(me)) helper = true;
      else if (byCountry && byCountry.value && typeof byCountry.value === "object") {
        const mine = Object.entries(byCountry.value as Record<string, unknown>).filter(([, list]) => emails(list).includes(me)).map(([c]) => c);
        if (mine.length) { helper = true; helperCountries = new Set(mine); }
      }
    }
    if (!helper) return json({ error: "Not authorized for owner actions." }, 403);
  }
  const helperMay = (country: string | null) => helperCountries === "all" || (country !== null && helperCountries.has(country));

  // Short-lived preview links for many photos, signed a few hundred per request. Paths that
  // cannot be signed are simply left out.
  async function signPhotos(paths: string[]) {
    const urls = new Map<string, string>();
    for (let i = 0; i < paths.length; i += 500) {
      try {
        const { data: signed } = await db.storage.from("profile-photos").createSignedUrls(paths.slice(i, i + 500), 300);
        (signed || []).forEach((item) => { if (item?.path && item.signedUrl && !item.error) urls.set(item.path, item.signedUrl); });
      } catch {
        // Leave this batch without previews.
      }
    }
    return urls;
  }

  if (body.action === "list") {
    const { data, error } = await readAllRows((from, to) => db.from("members")
      // "*" keeps the console working before is_test_account exists; fields are picked below.
      .select("*")
      .order("created_at", { ascending: false })
      .order("id", { ascending: true })
      .range(from, to));
    if (error) return json({ error: "Could not load registrations.", detail: error.message }, 500);
    const rows = (data || []).map((m) => ({
      id: m.id, user_id: m.user_id, first_name: m.first_name, age: m.age, gender: m.gender,
      location: m.location, city: m.city, relationship_goal: m.relationship_goal, bio: m.bio,
      interests: m.interests, partner_preference: m.partner_preference,
      profile_photo_url: m.profile_photo_url, approved: m.approved === true,
      is_test_account: m.is_test_account === true, is_official: m.is_official === true, created_at: m.created_at,
      seeking_gender: m.seeking_gender ?? null, profession: m.profession ?? null,
      preferred_age_min: m.preferred_age_min ?? null, preferred_age_max: m.preferred_age_max ?? null,
    }));
    const authUsers = new Map<string, { email: string | null; confirmed: boolean }>();
    for (let page = 1; ; page++) {
      const { data: authPage, error: authListError } = await db.auth.admin.listUsers({ page, perPage: 1000 });
      if (authListError) return json({ error: "Could not load registered account identifiers.", detail: authListError.message }, 500);
      for (const authUser of authPage.users) authUsers.set(authUser.id, { email: authUser.email ?? null, confirmed: !!authUser.email_confirmed_at });
      if (authPage.users.length < 1000) break;
    }
    // Members' extra photos, so the owner can remove an inappropriate one. Skipped quietly
    // until supabase/member_extra_photos.sql is applied.
    const extraByMember = new Map<string, Array<{ id: string; url: string | null }>>();
    const { data: extraRows, error: extraError } = await readAllRows((from, to) => db.from("member_photos")
      .select("id, member_id, storage_path").order("created_at").order("id").range(from, to));
    if (!extraError && extraRows?.length) {
      const owners = new Map(rows.map((m) => [m.id, m.user_id]));
      const owned = extraRows.filter((p) => isMemberPhotoPathOwnedByUser(owners.get(p.member_id), p.storage_path));
      // Previews are optional; the owner can still remove photos.
      const urls = await signPhotos(owned.map((p) => p.storage_path));
      for (const p of owned) {
        const list = extraByMember.get(p.member_id) || [];
        list.push({ id: p.id, url: urls.get(p.storage_path) ?? null });
        extraByMember.set(p.member_id, list);
      }
    }
    // A photo preview failure must not prevent the owner from reviewing member records.
    const profilePhotoUrls = await signPhotos(rows
      .filter((member) => isMemberPhotoPathOwnedByUser(member.user_id, member.profile_photo_url))
      .map((member) => member.profile_photo_url));
    const identifiedRows = rows.map((member) => ({
      ...member,
      account_email: member.user_id ? authUsers.get(member.user_id)?.email ?? null : null,
      account_confirmed: member.user_id ? authUsers.get(member.user_id)?.confirmed ?? false : false,
      admin_photo_signed_url: (isMemberPhotoPathOwnedByUser(member.user_id, member.profile_photo_url)
        && profilePhotoUrls.get(member.profile_photo_url)) || null,
      extra_photos: extraByMember.get(member.id) || [],
    }));
    return json({
      function_version: FUNCTION_VERSION,
      members: identifiedRows,
      metrics: {
        total: rows.length,
        approved: rows.filter((m) => m.approved === true).length,
        pending: rows.filter((m) => m.approved !== true).length,
        linked: rows.filter((m) => !!m.user_id).length,
        test_accounts: rows.filter((m) => m.is_test_account).length,
        official_accounts: rows.filter((m) => m.is_official).length,
        // Genuine members only: the owner's test accounts and the official account are excluded.
        genuine_approved: rows.filter((m) => m.approved && !m.is_test_account && !m.is_official && m.user_id && (m.age ?? 0) >= 18).length,
        unlinked: rows.filter((m) => !m.user_id).length,
      },
    });
  }

  // Growth dashboard: counts only, no names, emails or message text leave the database.
  if (body.action === "growth") {
    const { data: memberRows, error: memberError } = await readAllRows((from, to) => db.from("members")
      .select("*").order("created_at").order("id").range(from, to));
    if (memberError) return json({ error: "Could not load growth numbers.", detail: memberError.message }, 500);
    const { data: messageRows, error: messageError } = await readAllRows((from, to) => db.from("member_messages")
      .select("sender_member_id, recipient_member_id, created_at, read_at").order("created_at").order("id").range(from, to));
    if (messageError) return json({ error: "Could not load message activity.", detail: messageError.message }, 500);
    // Last visits (member_presence, from smart_discovery.sql). Optional: older databases lack it.
    const lastSeen: Record<string, string> = {};
    const { data: presenceRows } = await readAllRows((from, to) => db.from("member_presence")
      .select("member_id, last_seen_at").order("member_id").range(from, to));
    for (const row of presenceRows || []) lastSeen[row.member_id] = row.last_seen_at;
    const members = (memberRows || []).map((m) => ({
      id: m.id, invited_by: m.invited_by ?? null, gender: m.gender, location: m.location, city: m.city, created_at: m.created_at,
      approved: m.approved === true, is_test_account: m.is_test_account === true, is_official: m.is_official === true,
      profile_photo_url: m.profile_photo_url,
    }));
    // Unread nudges of the last 7 days (unread_nudge_log, from unread_message_emails.sql).
    // Optional: null until that file is rerun, and the console says so.
    const weekAgo = new Date(Date.now() - 7 * 24 * 60 * 60 * 1000).toISOString();
    const { data: nudgeRows, error: nudgeError } = await readAllRows((from, to) => db.from("unread_nudge_log")
      .select("member_id, kind, sent_at").gte("sent_at", weekAgo).order("id").range(from, to));
    const growth = growthStats(members, messageRows || [], Date.now(), lastSeen);
    const nudges = nudgeError ? null : nudgeStats(nudgeRows || [], messageRows || [], Date.now());
    return json({ function_version: FUNCTION_VERSION, growth: { ...growth, nudges } });
  }

  const uuid = /^[0-9a-f-]{36}$/i;

  // The owner registers someone who could not register themselves, or rescues someone who
  // registered but is stuck (for example their confirmation email never arrived). The owner
  // never sets or sees a password, and nobody is approved here: the owner still uses Approve.
  if (body.action === "add_member") {
    const email = String(body.email || "").trim().toLowerCase();
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 254) return json({ error: "Enter the person's email address." }, 400);
    if (body.consent !== true) return json({ error: "Tick the box to confirm this person asked you to register them." }, 400);
    const profile = memberProfileFrom(body.profile);

    let account: { id: string; email?: string; email_confirmed_at?: string | null } | null = null;
    for (let page = 1; !account; page++) {
      const { data: authPage, error: authListError } = await db.auth.admin.listUsers({ page, perPage: 1000 });
      if (authListError) return json({ error: "Could not check existing accounts.", detail: authListError.message }, 500);
      account = authPage.users.find((u) => (u.email || "").toLowerCase() === email) ?? null;
      if (authPage.users.length < 1000) break;
    }

    if (!account) {
      if (typeof profile === "string") return json({ error: profile }, 400);
      const redirectTo = typeof body.redirect_to === "string" && /^https?:\/\/[^\s]+$/.test(body.redirect_to) ? body.redirect_to : undefined;
      const { data: invited, error: inviteError } = await db.auth.admin.inviteUserByEmail(email, {
        data: { profile_type: "member_registration", ...profile },
        redirectTo,
      });
      if (inviteError || !invited?.user) {
        const limited = /rate limit|sending/i.test(inviteError?.message || "");
        return json({ error: limited
          ? "Supabase could not send the invitation email just now (email limit). Wait a few minutes and try again."
          : "Could not create the invitation.", detail: inviteError?.message }, 502);
      }
      const { data: member, error: insertError } = await db.from("members")
        .insert({ user_id: invited.user.id, ...profile, approved: false })
        .select("id, first_name, approved").single();
      if (insertError) return json({ error: "The invitation was sent, but the profile could not be saved.", detail: insertError.message }, 500);
      return json({ outcome: "invited", email, member });
    }

    let outcome = "already_registered";
    if (!account.email_confirmed_at) {
      // Their profile is created from their own signup answers by the database trigger.
      const { error: confirmError } = await db.auth.admin.updateUserById(account.id, { email_confirm: true });
      if (confirmError) return json({ error: "Could not confirm the person's email.", detail: confirmError.message }, 500);
      outcome = "confirmed";
    }
    const { data: existing, error: existingError } = await db.from("members")
      .select("id, first_name, approved").eq("user_id", account.id).maybeSingle();
    if (existingError) return json({ error: "Could not check the person's profile.", detail: existingError.message }, 500);
    if (existing) return json({ outcome, email, member: existing });
    if (typeof profile === "string") {
      return json({ outcome: outcome === "confirmed" ? "confirmed_needs_profile" : "needs_profile", email, error: profile }, outcome === "confirmed" ? 200 : 400);
    }
    const { data: member, error: insertError } = await db.from("members")
      .insert({ user_id: account.id, ...profile, approved: false })
      .select("id, first_name, approved").single();
    if (insertError) return json({ error: "Could not save the profile.", detail: insertError.message }, 500);
    return json({ outcome: outcome === "confirmed" ? "confirmed" : "profile_created", email, member });
  }

  // Removes one member's extra photo (for example an inappropriate picture): the record and
  // the file. Never touches the member's profile, main photo or approval.
  if (body.action === "remove_photo") {
    if (typeof body.photo_id !== "string" || !uuid.test(body.photo_id)) return json({ error: "A valid photo ID is required." }, 400);
    const { data, error } = await db.from("member_photos").delete().eq("id", body.photo_id)
      .select("id, storage_path").maybeSingle();
    if (error) return json({ error: "Could not remove the photo.", detail: error.message }, 500);
    if (!data) return json({ error: "Photo not found. Refresh the list." }, 404);
    const { error: fileError } = await db.storage.from("profile-photos").remove([data.storage_path]);
    return json({ removed: data.id, file_removed: !fileError });
  }

  if (body.action === "set_test_account") {
    if (typeof body.member_id !== "string" || !uuid.test(body.member_id) || typeof body.is_test_account !== "boolean") {
      return json({ error: "A valid member ID and test-account flag are required." }, 400);
    }
    const { data, error } = await db.from("members")
      .update({ is_test_account: body.is_test_account })
      .eq("id", body.member_id)
      .select("id, is_test_account")
      .maybeSingle();
    if (error) return json({ error: "Could not update the test-account flag. Apply supabase/discovery_messaging_safety.sql first.", detail: error.message }, 500);
    if (!data) return json({ error: "Member not found." }, 404);
    return json({ member: data });
  }

  // Marks the owner's own profile as the official P.K Connect account (✅ badge, kept out of
  // Discover as a dating profile, shown to members as the official contact). An official
  // account must be approved and linked, and is never a test account, so genuine members see it.
  if (body.action === "set_official_account") {
    if (typeof body.member_id !== "string" || !uuid.test(body.member_id) || typeof body.is_official !== "boolean") {
      return json({ error: "A valid member ID and official-account flag are required." }, 400);
    }
    if (body.is_official) {
      const { data: member, error: memberError } = await db.from("members")
        .select("id, user_id, approved").eq("id", body.member_id).maybeSingle();
      if (memberError) return json({ error: "Could not verify the profile." }, 500);
      if (!member) return json({ error: "Member not found." }, 404);
      if (!member.user_id || member.approved !== true) {
        return json({ error: "Approve this profile (with a linked, confirmed account) before making it the official account." }, 409);
      }
    }
    const update: Record<string, boolean> = { is_official: body.is_official };
    if (body.is_official) update.is_test_account = false;
    const { data, error } = await db.from("members")
      .update(update)
      .eq("id", body.member_id)
      .select("id, is_official, is_test_account")
      .maybeSingle();
    if (error) return json({ error: "Could not update the official-account flag. Apply supabase/official_account.sql first.", detail: error.message }, 500);
    if (!data) return json({ error: "Member not found." }, 404);
    return json({ member: data });
  }

  // Original Google Form / Airtable registrations archived by supabase/legacy_registrations.sql.
  // These actions never create, link, approve or edit member profiles.
  const LEGACY_STATUSES = ["unreviewed", "matched_profile", "needs_account", "needs_profile", "possible_duplicate", "ineligible", "incomplete", "linked", "declined"];
  if (body.action === "list_legacy") {
    const { data, error } = await readAllRows((from, to) => db.from("legacy_registrations")
      .select("id, source, submitted_at, first_name, age, country, email_normalized, phone_normalized, referral_code, reconciliation_status, matched_member_id, owner_notes")
      .order("submitted_at", { ascending: true })
      .order("id", { ascending: true })
      .range(from, to));
    if (error) return json({ error: "Original registrations are not archived yet. Apply supabase/legacy_registrations.sql and run the archive SQL first.", detail: error.message }, 500);
    return json({ registrations: data || [] });
  }

  if (body.action === "link_legacy") {
    if (typeof body.legacy_id !== "string" || !uuid.test(body.legacy_id) ||
        typeof body.member_id !== "string" || !uuid.test(body.member_id)) {
      return json({ error: "A valid original registration and member profile are required." }, 400);
    }
    if (body.identity_verified !== true) {
      return json({ error: "Confirm you verified this person (for example by WhatsApp) before linking." }, 400);
    }
    const { data: member, error: memberError } = await db.from("members").select("id").eq("id", body.member_id).maybeSingle();
    if (memberError) return json({ error: "Could not verify the member profile." }, 500);
    if (!member) return json({ error: "Member profile not found." }, 404);
    const { data, error } = await db.from("legacy_registrations")
      .update({ matched_member_id: body.member_id, reconciliation_status: "linked" })
      .eq("id", body.legacy_id)
      .is("matched_member_id", null)
      .select("id, matched_member_id, reconciliation_status")
      .maybeSingle();
    if (error) return json({ error: "Could not link the original registration.", detail: error.message }, 500);
    if (!data) return json({ error: "This original registration is already linked or no longer exists. Refresh and check." }, 409);
    return json({ registration: data });
  }

  if (body.action === "set_legacy_status") {
    if (typeof body.legacy_id !== "string" || !uuid.test(body.legacy_id) ||
        typeof body.status !== "string" || !LEGACY_STATUSES.includes(body.status) || body.status === "linked") {
      return json({ error: "A valid original registration and review status are required." }, 400);
    }
    const update: Record<string, unknown> = { reconciliation_status: body.status };
    if (typeof body.notes === "string") update.owner_notes = body.notes.slice(0, 1000);
    const { data, error } = await db.from("legacy_registrations")
      .update(update).eq("id", body.legacy_id)
      .select("id, reconciliation_status, owner_notes").maybeSingle();
    if (error) return json({ error: "Could not update the original registration.", detail: error.message }, 500);
    if (!data) return json({ error: "Original registration not found." }, 404);
    return json({ registration: data });
  }

  // Mobile-money payments members reported (supabase/member_subscriptions.sql). The owner or
  // the country's helper checks each transaction ID on the receiving phone, then decides.
  if (body.action === "list_payments") {
    const { data, error } = await db.from("member_payments")
      .select("id, plan, amount_pula, amount, currency, country, reference, payer_phone, status, owner_note, created_at, decided_at, provisional_until, pay_method, member:member_id(id, first_name, age, gender, location, city, paid_until)")
      .order("created_at", { ascending: false }).limit(200);
    if (error) return json({ error: "Payments are not switched on yet. Apply supabase/member_subscriptions.sql first.", detail: error.message }, 500);
    // Helpers see only what they need to match a payment: first name, plan, ID, phone, time.
    const payments = isOwner ? (data || []) : (data || []).filter(p => helperMay(p.country)).map(p => ({ ...p,
      member: p.member ? { first_name: (p.member as { first_name?: string }).first_name } : null }));
    if (!isOwner) return json({ function_version: FUNCTION_VERSION, role: "payment_helper", payments });

    // Owner only: money received per country (all time, last 7 and 30 days), payments waiting
    // or rejected, and members subscribed right now.
    const { data: allPayments } = await readAllRows<Record<string, unknown>>((from, to) => db.from("member_payments")
      .select("amount, amount_pula, currency, country, status, decided_at").range(from, to));
    const { data: subscribers } = await readAllRows<Record<string, unknown>>((from, to) => db.from("members")
      .select("location, paid_until, premium_until").range(from, to));
    const now = Date.now(), day = 86400000;
    type CountryTotals = { country: string; currency: string; received: number; last_7_days: number; last_30_days: number;
      confirmed: number; waiting: number; rejected: number; subscribed_now: number; premium_only_now: number };
    const byCountry = new Map<string, CountryTotals>();
    const entry = (country: string, currency: string): CountryTotals => {
      const key = country + "|" + currency;
      let totals = byCountry.get(key);
      if (!totals) {
        totals = { country, currency, received: 0, last_7_days: 0, last_30_days: 0,
          confirmed: 0, waiting: 0, rejected: 0, subscribed_now: 0, premium_only_now: 0 };
        byCountry.set(key, totals);
      }
      return totals;
    };
    for (const p of allPayments || []) {
      const country = String(p.country || "Botswana"), currency = String(p.currency || "BWP");
      const e = entry(country, currency);
      const amount = Number(p.amount ?? p.amount_pula ?? 0);
      if (p.status === "confirmed") {
        e.confirmed += 1; e.received += amount;
        const decided = p.decided_at ? Date.parse(String(p.decided_at)) : 0;
        if (decided > now - 7 * day) e.last_7_days += amount;
        if (decided > now - 30 * day) e.last_30_days += amount;
      } else if (p.status === "pending") e.waiting += 1;
      else if (p.status === "rejected") e.rejected += 1;
    }
    const currencyOf = new Map<string, string>([...byCountry.values()].map(v => [v.country, v.currency]));
    for (const m of subscribers || []) {
      const paid = m.paid_until && Date.parse(String(m.paid_until)) > now;
      const premium = m.premium_until && Date.parse(String(m.premium_until)) > now;
      if (!paid && !premium) continue;
      const country = String(m.location || "Unknown");
      const e = entry(country, currencyOf.get(country) || ({ Zimbabwe: "USD", Uganda: "UGX" } as Record<string, string>)[country] || "BWP");
      if (paid) e.subscribed_now += 1; else e.premium_only_now += 1;
    }
    return json({ function_version: FUNCTION_VERSION, role: "owner", payments,
      summary: [...byCountry.values()].sort((a, b) => a.country.localeCompare(b.country)) });
  }

  if (body.action === "confirm_payment" || body.action === "reject_payment") {
    if (typeof body.payment_id !== "string" || !uuid.test(body.payment_id)) return json({ error: "A valid payment ID is required." }, 400);
    if (!isOwner) {
      const { data: pay } = await db.from("member_payments").select("country").eq("id", body.payment_id).maybeSingle();
      if (!pay || !helperMay(pay.country)) return json({ error: "Not authorized for this payment." }, 403);
    }
    if (body.action === "confirm_payment") {
      const { data, error } = await db.rpc("pk_confirm_member_payment", { p_payment_id: body.payment_id });
      if (error) return json({ error: error.message || "Could not confirm the payment." }, 409);
      return json({ confirmed: body.payment_id, paid_until: data && data[0] ? data[0].paid_until : null });
    }
    const note = typeof body.note === "string" ? body.note.slice(0, 300) : "";
    const { error } = await db.rpc("pk_reject_member_payment", { p_payment_id: body.payment_id, p_note: note });
    if (error) return json({ error: error.message || "Could not reject the payment." }, 409);
    return json({ rejected: body.payment_id });
  }

  // "New photos to check" (supabase/photo_required.sql): profile photos the owner has not
  // accepted yet, newest members first. Accepting marks that exact photo as checked; removing
  // deletes it, asks the member for a genuine photo and tells them why from the founder account.
  if (body.action === "list_new_photos") {
    const { data: all, error: listError } = await readAllRows<Record<string, unknown>>((from, to) => db.from("members")
      .select("id, user_id, first_name, age, gender, city, location, created_at, profile_photo_url, photo_reviewed_path")
      .eq("approved", true).eq("is_official", false).not("profile_photo_url", "is", null)
      .order("created_at", { ascending: false }).range(from, to));
    if (listError) return json({ error: "Photo checks are not switched on yet. Apply supabase/photo_required.sql first.", detail: listError.message }, 500);
    const rows = all || [];
    const waiting = rows.filter(m => m.user_id && m.profile_photo_url !== m.photo_reviewed_path
      && isMemberPhotoPathOwnedByUser(String(m.user_id), String(m.profile_photo_url)));
    const page = waiting.slice(0, 30);
    const urls = await signPhotos(page.map(m => String(m.profile_photo_url)));
    return json({ total: waiting.length, photos: page.map(m => ({ member_id: m.id, first_name: m.first_name, age: m.age,
      gender: m.gender, city: m.city, location: m.location, created_at: m.created_at,
      photo_path: m.profile_photo_url, photo_url: urls.get(String(m.profile_photo_url)) || null })) });
  }

  if (body.action === "review_photo") {
    if (typeof body.member_id !== "string" || !uuid.test(body.member_id) || typeof body.photo_path !== "string"
        || !["accept", "remove"].includes(String(body.decision))) {
      return json({ error: "A member, their photo and a decision are required." }, 400);
    }
    const { data: member, error: memberError } = await db.from("members")
      .select("id, user_id, first_name, profile_photo_url").eq("id", body.member_id).maybeSingle();
    if (memberError) return json({ error: "Could not load the member." }, 500);
    if (!member || member.profile_photo_url !== body.photo_path) return json({ error: "This photo has changed since you loaded the list. Refresh." }, 409);
    if (body.decision === "accept") {
      const { error } = await db.from("members").update({ photo_reviewed_path: body.photo_path }).eq("id", member.id);
      if (error) return json({ error: "Could not save. Apply supabase/photo_required.sql first.", detail: error.message }, 500);
      return json({ accepted: member.id });
    }
    const { error } = await db.from("members")
      .update({ profile_photo_url: null, photo_reviewed_path: null, photo_removed_at: new Date().toISOString() }).eq("id", member.id);
    if (error) return json({ error: "Could not remove the photo. Apply supabase/photo_required.sql first.", detail: error.message }, 500);
    let fileRemoved = false;
    if (isMemberPhotoPathOwnedByUser(String(member.user_id), body.photo_path)) {
      const { error: fileError } = await db.storage.from("profile-photos").remove([body.photo_path]);
      fileRemoved = !fileError;
    }
    // A short, kind explanation from the founder account, so the member knows what to do.
    let told = false;
    const { data: official } = await db.from("members").select("id").eq("is_official", true).limit(1).maybeSingle();
    if (official) {
      const reason = typeof body.note === "string" && body.note.trim() ? body.note.trim().slice(0, 200) : "it does not clearly show your own face";
      const text = "Hi " + (member.first_name || "there") + " 👋 We removed your profile photo because " + reason + ". "
        + "To keep P.K CONNECT genuine, please add a clear, recent photo of yourself (no logos, flowers, cartoons or other people). "
        + "You can add it in My Profile. Thank you! 🙏 – Pike, P.K CONNECT";
      const { error: messageError } = await db.from("member_messages")
        .insert({ sender_member_id: official.id, recipient_member_id: member.id, body: text });
      told = !messageError;
    }
    return json({ removed: member.id, file_removed: fileRemoved, member_told: told });
  }

  if (body.action === "list_reports") {
    // Reports, plus (after safety_protection.sql) whether each profile is paused or banned and the
    // automatic scam alerts. Message text is never read here.
    const select = (extra: string) => db.from("member_reports")
      .select("id, reason, details, status, created_at, reporter:reporter_member_id(id, first_name), reported:reported_member_id(id, first_name, approved" + extra + ")")
      .eq("status", "open")
      .order("created_at", { ascending: false })
      .limit(200);
    let { data, error } = await select(", safety_hold, banned");
    const safetyReady = !error;
    if (error) ({ data, error } = await select(""));
    if (error) return json({ error: "Could not load member reports. Apply supabase/discovery_messaging_safety.sql first.", detail: error.message }, 500);
    let alerts: unknown[] = [];
    if (safetyReady) {
      const { data: alertRows } = await db.from("safety_alerts")
        .select("id, kind, hits, people, created_at, updated_at, member:member_id(id, first_name, approved, safety_hold, banned)")
        .eq("status", "open")
        .order("updated_at", { ascending: false })
        .limit(200);
      alerts = alertRows || [];
    }
    return json({ reports: data || [], alerts, safety_ready: safetyReady });
  }

  if (body.action === "resolve_alert") {
    const alertStatus = body.status;
    if (typeof body.member_id !== "string" || !/^[0-9a-f-]{36}$/i.test(body.member_id) ||
        (alertStatus !== "reviewed" && alertStatus !== "dismissed")) {
      return json({ error: "A valid alert ID and outcome are required." }, 400);
    }
    const { data, error } = await db.from("safety_alerts")
      .update({ status: alertStatus, updated_at: new Date().toISOString() })
      .eq("id", body.member_id)
      .select("id, status")
      .maybeSingle();
    if (error) return json({ error: "Could not update the alert. Apply supabase/safety_protection.sql first.", detail: error.message }, 500);
    if (!data) return json({ error: "Alert not found." }, 404);
    return json({ alert: data });
  }

  if (body.action === "ban_member" || body.action === "restore_member") {
    if (typeof body.member_id !== "string" || !/^[0-9a-f-]{36}$/i.test(body.member_id)) {
      return json({ error: "A valid member ID is required." }, 400);
    }
    const ban = body.action === "ban_member";
    const { data: member, error: memberError } = await db.from("members")
      .select("id, user_id, first_name, is_official, banned")
      .eq("id", body.member_id)
      .maybeSingle();
    if (memberError) return json({ error: "Could not read the member. Apply supabase/safety_protection.sql first.", detail: memberError.message }, 500);
    if (!member) return json({ error: "Member not found." }, 404);
    if (ban && member.is_official) return json({ error: "The official account cannot be banned." }, 409);

    const { error: updateError } = await db.from("members")
      .update(ban ? { approved: false, safety_hold: false, banned: true } : { approved: true, safety_hold: false, banned: false })
      .eq("id", member.id);
    if (updateError) return json({ error: "Could not update the member.", detail: updateError.message }, 500);
    await db.from("member_reports").update({ status: ban ? "reviewed" : "dismissed" })
      .eq("reported_member_id", member.id).eq("status", "open");
    await db.from("safety_alerts").update({ status: ban ? "reviewed" : "dismissed", updated_at: new Date().toISOString() })
      .eq("member_id", member.id).eq("status", "open");

    // A ban also stops the person signing in; restoring a banned member lifts it.
    let loginBlocked: boolean | null = null;
    if (member.user_id && (ban || member.banned)) {
      const { error: authBanError } = await db.auth.admin.updateUserById(member.user_id, { ban_duration: ban ? "876000h" : "none" });
      loginBlocked = authBanError ? null : ban;
    }
    return json({ member: { id: member.id, first_name: member.first_name, banned: ban }, login_blocked: loginBlocked });
  }

  if (body.action === "resolve_report") {
    const reportStatus = (body as { status?: string }).status;
    if (typeof body.member_id !== "string" || !/^[0-9a-f-]{36}$/i.test(body.member_id) ||
        (reportStatus !== "reviewed" && reportStatus !== "dismissed")) {
      return json({ error: "A valid report ID and outcome are required." }, 400);
    }
    const { data, error } = await db.from("member_reports")
      .update({ status: reportStatus })
      .eq("id", body.member_id)
      .select("id, status")
      .maybeSingle();
    if (error) return json({ error: "Could not update the report.", detail: error.message }, 500);
    if (!data) return json({ error: "Report not found." }, 404);
    return json({ report: data });
  }

  if (body.action === "list_unlinked_accounts") {
    const { data: linkedRows, error: linkedError } = await db.from("members")
      .select("user_id")
      .not("user_id", "is", null);
    if (linkedError) return json({ error: "Could not verify existing account links." }, 500);
    const linkedIds = new Set((linkedRows || []).map((row) => row.user_id));
    const accounts: Array<{ user_id: string; email: string }> = [];
    for (let page = 1; ; page++) {
      const { data: authPage, error: authListError } = await db.auth.admin.listUsers({ page, perPage: 1000 });
      if (authListError) return json({ error: "Could not load confirmed account choices." }, 500);
      for (const account of authPage.users) {
        if (account.email && account.email_confirmed_at && !linkedIds.has(account.id)) {
          accounts.push({ user_id: account.id, email: account.email });
        }
      }
      if (authPage.users.length < 1000) break;
    }
    return json({ accounts });
  }

  if (body.action === "link_verified_profile") {
    if (typeof body.member_id !== "string" || !/^[0-9a-f-]{36}$/i.test(body.member_id) ||
        typeof body.user_id !== "string" || !/^[0-9a-f-]{36}$/i.test(body.user_id)) {
      return json({ error: "A valid profile and confirmed account are required." }, 400);
    }
    if (body.identity_verified !== true) {
      return json({ error: "The owner must verify this person's identity using original registration information before linking." }, 400);
    }

    const { data: member, error: memberError } = await db.from("members")
      .select("id, user_id, age, approved")
      .eq("id", body.member_id)
      .maybeSingle();
    if (memberError) return json({ error: "Could not verify the selected profile." }, 500);
    if (!member) return json({ error: "Profile not found." }, 404);
    if (member.user_id) return json({ error: "This profile is already linked. No change was made." }, 409);

    const { data: accountResult, error: accountError } = await db.auth.admin.getUserById(body.user_id);
    if (accountError || !accountResult.user?.email || !accountResult.user.email_confirmed_at) {
      return json({ error: "Choose an existing email-confirmed account. No profile was changed." }, 409);
    }
    const { data: existingLink, error: existingLinkError } = await db.from("members")
      .select("id")
      .eq("user_id", body.user_id)
      .maybeSingle();
    if (existingLinkError) return json({ error: "Could not verify whether the account is already linked." }, 500);
    if (existingLink) return json({ error: "This account already has a member profile. No change was made." }, 409);

    const { data: linkedProfile, error: linkError } = await db.from("members")
      .update({ user_id: body.user_id })
      .eq("id", body.member_id)
      .is("user_id", null)
      .select("id, user_id, approved")
      .maybeSingle();
    if (linkError) return json({ error: "Could not link the verified profile. No other profile fields were changed.", detail: linkError.message }, 409);
    if (!linkedProfile) return json({ error: "The profile changed while you were reviewing it. Refresh and verify again." }, 409);
    return json({ member: linkedProfile, linked_email: accountResult.user.email });
  }

  if (body.action === "approve" || body.action === "reject") {
    if (typeof body.member_id !== "string" || !/^[0-9a-f-]{36}$/i.test(body.member_id)) {
      return json({ error: "A valid member ID is required." }, 400);
    }
    const approved = body.action === "approve";
    if (approved) {
      const { data: member, error: memberError } = await db.from("members")
        .select("user_id, age")
        .eq("id", body.member_id)
        .maybeSingle();
      if (memberError) return json({ error: "Could not verify the member account." }, 500);
      if (!member) return json({ error: "Member not found." }, 404);
      if (!member.user_id) {
        return json({ error: "This profile has no linked account and cannot be approved for discovery." }, 409);
      }
      if (typeof member.age !== "number" || member.age < 18) {
        return json({ error: "Only a profile verified as age 18 or older can be approved." }, 409);
      }
      const { data: linkedAccount, error: linkedAccountError } = await db.auth.admin.getUserById(member.user_id);
      if (linkedAccountError || !linkedAccount.user || !linkedAccount.user.email_confirmed_at) {
        return json({ error: "This profile has no confirmed linked account and cannot be approved for discovery." }, 409);
      }
    }
    const { data, error } = await db.from("members")
      .update({ approved })
      .eq("id", body.member_id)
      .select("id, first_name, approved")
      .maybeSingle();
    if (error) return json({ error: "Could not update member approval.", detail: error.message }, 500);
    if (!data) return json({ error: "Member not found." }, 404);
    if (approved) await db.from("members").update({ safety_hold: false }).eq("id", data.id);
    return json({ member: data });
  }

  return json({ error: "Unsupported action." }, 400);
});

// The same rules the signup form and database use. Returns the profile, or a message saying
// what is missing.
function memberProfileFrom(input: unknown): Record<string, string | number | null> | string {
  const p = (input && typeof input === "object" ? input : {}) as Record<string, unknown>;
  const text = (key: string) => String(p[key] ?? "").trim();
  const age = Number(text("age"));
  const profile = {
    first_name: text("first_name"), age, gender: text("gender"), location: text("location"), city: text("city"),
    relationship_goal: text("relationship_goal"), bio: text("bio"),
    seeking_gender: ["Men", "Women", "Everyone"].includes(text("seeking_gender")) ? text("seeking_gender") : null,
  };
  if (!profile.first_name || profile.first_name.length > 80) return "Enter the person's first name.";
  if (!Number.isInteger(age) || age < 18 || age > 120) return "Enter an age of 18 or over.";
  if (!["Woman", "Man", "Non-binary", "Prefer not to say"].includes(profile.gender)) return "Choose the person's gender.";
  if (!COUNTRIES.includes(profile.location)) return "Choose the country the person lives in.";
  if (!profile.city || profile.city.length > 100) return "Enter the person's city or town.";
  if (!["Serious relationship", "Marriage", "Friendship", "Exploring connections"].includes(profile.relationship_goal)) return "Choose what the person is looking for.";
  if (!profile.bio || profile.bio.length > 500) return "Write a short bio (up to 500 characters).";
  return profile;
}
