// Shared member-area helpers for account, dashboard, discovery and messages pages.
// Only the public publishable key belongs here; never add a service-role key.
(function (root) {
  // Refuse to run inside another website's frame, so nobody can trick members into clicking
  // buttons on a disguised copy of these pages (GitHub Pages cannot send a frame header).
  if (typeof window !== "undefined" && window.top !== window.self) {
    try { window.top.location.replace(window.self.location.href); }
    catch (error) { document.documentElement.style.display = "none"; }
  }
  "use strict";

  const SUPABASE_URL = "https://cyvkpcwjkeifpvegwhpt.supabase.co";
  const SUPABASE_PUBLISHABLE_KEY = "sb_publishable_vzGFbhe7X3CpobiHZAk9Lw_2V3O-F3V";
  // Official contact address, shown as a clickable link on every member page.
  const CONTACT_EMAIL = "pikeinsightsug@gmail.com";
  const REQUEST_TIMEOUT_MS = 60000;
  const PHOTO_TYPES = ["image/jpeg", "image/png", "image/webp"];
  const PHOTO_MAX_BYTES = 5 * 1024 * 1024;
  const GENDERS = ["Woman", "Man", "Non-binary", "Prefer not to say"];
  // Countries members can register from (stored values). Kept identical to
  // supabase/functions/_shared/countries.js and is_supported_country() in
  // supabase/worldwide_members.sql; a regression test checks this.
  const COUNTRIES = [
    "Afghanistan", "Albania", "Algeria", "Andorra", "Angola", "Antigua and Barbuda", "Argentina", "Armenia",
    "Australia", "Austria", "Azerbaijan", "Bahamas", "Bahrain", "Bangladesh", "Barbados", "Belarus",
    "Belgium", "Belize", "Benin", "Bhutan", "Bolivia", "Bosnia and Herzegovina", "Botswana", "Brazil",
    "Brunei", "Bulgaria", "Burkina Faso", "Burundi", "Cabo Verde", "Cambodia", "Cameroon", "Canada",
    "Central African Republic", "Chad", "Chile", "China", "Colombia", "Comoros", "Congo (Brazzaville)",
    "Congo (DRC)", "Costa Rica", "Côte d'Ivoire", "Croatia", "Cuba", "Cyprus", "Czechia", "Denmark",
    "Djibouti", "Dominica", "Dominican Republic", "Ecuador", "Egypt", "El Salvador", "Equatorial Guinea",
    "Eritrea", "Estonia", "Eswatini", "Ethiopia", "Fiji", "Finland", "France", "Gabon", "Gambia", "Georgia",
    "Germany", "Ghana", "Greece", "Grenada", "Guatemala", "Guinea", "Guinea-Bissau", "Guyana", "Haiti",
    "Honduras", "Hong Kong", "Hungary", "Iceland", "India", "Indonesia", "Iran", "Iraq", "Ireland", "Israel",
    "Italy", "Jamaica", "Japan", "Jordan", "Kazakhstan", "Kenya", "Kiribati", "Kosovo", "Kuwait",
    "Kyrgyzstan", "Laos", "Latvia", "Lebanon", "Lesotho", "Liberia", "Libya", "Liechtenstein", "Lithuania",
    "Luxembourg", "Madagascar", "Malawi", "Malaysia", "Maldives", "Mali", "Malta", "Marshall Islands",
    "Mauritania", "Mauritius", "Mexico", "Micronesia", "Moldova", "Monaco", "Mongolia", "Montenegro",
    "Morocco", "Mozambique", "Myanmar", "Namibia", "Nauru", "Nepal", "Netherlands", "New Zealand",
    "Nicaragua", "Niger", "Nigeria", "North Korea", "North Macedonia", "Norway", "Oman", "Pakistan", "Palau",
    "Palestine", "Panama", "Papua New Guinea", "Paraguay", "Peru", "Philippines", "Poland", "Portugal",
    "Qatar", "Romania", "Russia", "Rwanda", "Saint Kitts and Nevis", "Saint Lucia",
    "Saint Vincent and the Grenadines", "Samoa", "San Marino", "São Tomé and Príncipe", "Saudi Arabia",
    "Senegal", "Serbia", "Seychelles", "Sierra Leone", "Singapore", "Slovakia", "Slovenia",
    "Solomon Islands", "Somalia", "South Africa", "South Korea", "South Sudan", "Spain", "Sri Lanka",
    "Sudan", "Suriname", "Sweden", "Switzerland", "Syria", "Taiwan", "Tajikistan", "Tanzania", "Thailand",
    "Timor-Leste", "Togo", "Tonga", "Trinidad and Tobago", "Tunisia", "Türkiye", "Turkmenistan", "Tuvalu",
    "Uganda", "Ukraine", "United Arab Emirates", "United Kingdom", "United States", "Uruguay", "Uzbekistan",
    "Vanuatu", "Vatican City", "Venezuela", "Vietnam", "Yemen", "Zambia", "Zimbabwe"
  ];
  // Fills a <select> with every country, keeping its first (placeholder) option.
  function fillCountrySelect(select, selected) {
    if (!select) return;
    const keep = select.querySelector("option[value='']");
    select.replaceChildren(...(keep ? [keep] : []), ...COUNTRIES.map(name => {
      const option = document.createElement("option"); option.value = name; option.textContent = name; return option;
    }));
    if (selected) select.value = selected;
  }
  // Phones set a time zone named after a city in the country (Africa/Kampala), so it is a good
  // first guess for the country list. Only zones used by a single country are listed; anything
  // else returns "" and the person chooses as before.
  const TIME_ZONE_COUNTRIES = {
    "Africa/Kampala": "Uganda", "Africa/Gaborone": "Botswana", "Africa/Nairobi": "Kenya", "Africa/Dar_es_Salaam": "Tanzania",
    "Africa/Kigali": "Rwanda", "Africa/Bujumbura": "Burundi", "Africa/Juba": "South Sudan", "Africa/Addis_Ababa": "Ethiopia",
    "Africa/Mogadishu": "Somalia", "Africa/Lusaka": "Zambia", "Africa/Harare": "Zimbabwe", "Africa/Blantyre": "Malawi",
    "Africa/Maputo": "Mozambique", "Africa/Windhoek": "Namibia", "Africa/Johannesburg": "South Africa", "Africa/Maseru": "Lesotho",
    "Africa/Mbabane": "Eswatini", "Africa/Lagos": "Nigeria", "Africa/Accra": "Ghana", "Africa/Abidjan": "Côte d'Ivoire",
    "Africa/Dakar": "Senegal", "Africa/Douala": "Cameroon", "Africa/Kinshasa": "Congo (DRC)",
    "Africa/Lubumbashi": "Congo (DRC)", "Africa/Luanda": "Angola", "Africa/Khartoum": "Sudan",
    "Africa/Cairo": "Egypt", "Africa/Casablanca": "Morocco", "Africa/Freetown": "Sierra Leone", "Africa/Monrovia": "Liberia",
    "Europe/London": "United Kingdom", "Europe/Dublin": "Ireland", "Europe/Paris": "France", "Europe/Berlin": "Germany",
    "Europe/Amsterdam": "Netherlands", "Europe/Brussels": "Belgium", "Europe/Zurich": "Switzerland", "Europe/Rome": "Italy",
    "Europe/Madrid": "Spain", "Europe/Lisbon": "Portugal", "Europe/Stockholm": "Sweden", "Europe/Oslo": "Norway",
    "Europe/Copenhagen": "Denmark", "Europe/Helsinki": "Finland", "Europe/Vienna": "Austria", "Europe/Warsaw": "Poland",
    "America/New_York": "United States", "America/Chicago": "United States", "America/Denver": "United States",
    "America/Phoenix": "United States", "America/Los_Angeles": "United States", "America/Anchorage": "United States",
    "Pacific/Honolulu": "United States", "America/Toronto": "Canada", "America/Vancouver": "Canada", "America/Edmonton": "Canada",
    "America/Winnipeg": "Canada", "America/Halifax": "Canada", "Australia/Sydney": "Australia", "Australia/Melbourne": "Australia",
    "Australia/Brisbane": "Australia", "Australia/Perth": "Australia", "Australia/Adelaide": "Australia", "Pacific/Auckland": "New Zealand",
    "Asia/Dubai": "United Arab Emirates", "Asia/Qatar": "Qatar", "Asia/Riyadh": "Saudi Arabia", "Asia/Kolkata": "India",
    "Asia/Calcutta": "India", "Asia/Kathmandu": "Nepal", "Asia/Katmandu": "Nepal"
  };
  function countryFromTimeZone(timeZone) {
    let zone = timeZone;
    if (zone === undefined) { try { zone = Intl.DateTimeFormat().resolvedOptions().timeZone; } catch (error) { zone = ""; } }
    const country = TIME_ZONE_COUNTRIES[zone] || "";
    return COUNTRIES.includes(country) ? country : "";
  }
  const GOALS = ["Serious relationship", "Marriage", "Friendship", "Exploring connections"];
  // Stored values stay as above (the database checks them); these are the labels people see.
  const GOAL_LABELS = {
    "Serious relationship": "Serious relationship",
    "Marriage": "Marriage-oriented relationship",
    "Friendship": "Friendship",
    "Exploring connections": "Still exploring"
  };
  const SEEKING = ["Men", "Women", "Everyone"];
  // Columns added by supabase/discovery_messaging_safety.sql. Until that file is applied,
  // writes are retried without them so registration and profile saving keep working.
  // Optional columns added by later setup files; writes still succeed before they exist.
  const PREFERENCE_COLUMNS = ["seeking_gender", "preferred_age_min", "preferred_age_max", "profession"];

  // Bound every Supabase request so a stalled token refresh or upload can never
  // leave a button spinning forever.
  function boundedFetch(fetchImpl, baseUrl, timeoutMs) {
    const origin = new URL(baseUrl).origin;
    return function (input, init = {}) {
      const requestUrl = typeof input === "string" ? input : input.url;
      if (new URL(requestUrl, baseUrl).origin !== origin) return fetchImpl(input, init);
      const controller = new AbortController();
      const callerSignal = init.signal ||
        (typeof Request !== "undefined" && input instanceof Request ? input.signal : null);
      const abortFromCaller = () => controller.abort();
      if (callerSignal) {
        if (callerSignal.aborted) controller.abort();
        else callerSignal.addEventListener("abort", abortFromCaller, { once: true });
      }
      const timer = setTimeout(() => controller.abort(), timeoutMs);
      return fetchImpl(input, { ...init, signal: controller.signal })
        .catch(error => {
          if (controller.signal.aborted && !(callerSignal && callerSignal.aborted)) {
            const timeoutError = new Error("The Supabase request timed out.");
            timeoutError.code = "REQUEST_TIMEOUT";
            throw timeoutError;
          }
          throw error;
        })
        .finally(() => {
          clearTimeout(timer);
          if (callerSignal) callerSignal.removeEventListener("abort", abortFromCaller);
        });
    };
  }

  function createClient() {
    if (!root.supabase || typeof root.supabase.createClient !== "function") return null;
    const url = root.FYP_SUPABASE_URL || SUPABASE_URL;
    return root.supabase.createClient(url, SUPABASE_PUBLISHABLE_KEY, {
      global: { fetch: boundedFetch(root.fetch.bind(root), url, REQUEST_TIMEOUT_MS) }
    });
  }

  // The profile a person typed into account.html at signup, stored on their own Auth user.
  function profileFromMetadata(user) {
    const meta = (user && user.user_metadata) || {};
    if (meta.profile_type !== "member_registration") return null;
    const age = Number(meta.age);
    const text = value => String(value == null ? "" : value).trim();
    const profile = {
      user_id: user.id,
      first_name: text(meta.first_name),
      age,
      gender: text(meta.gender),
      location: text(meta.location),
      city: text(meta.city),
      relationship_goal: text(meta.relationship_goal),
      bio: text(meta.bio),
      interests: text(meta.interests),
      partner_preference: text(meta.partner_preference),
      approved: false
    };
    const profession = text(meta.profession);
    if (profession && profession.length <= 80) profile.profession = profession;
    const seeking = text(meta.seeking_gender);
    const ageMin = Number(meta.preferred_age_min), ageMax = Number(meta.preferred_age_max);
    if (SEEKING.includes(seeking)) profile.seeking_gender = seeking;
    if (Number.isInteger(ageMin) && Number.isInteger(ageMax) && ageMin >= 18 && ageMax <= 120 && ageMin <= ageMax) {
      profile.preferred_age_min = ageMin;
      profile.preferred_age_max = ageMax;
    }
    if (!profile.first_name || profile.first_name.length > 80 ||
        !Number.isInteger(age) || age < 18 || age > 120 ||
        !GENDERS.includes(profile.gender) || !COUNTRIES.includes(profile.location) ||
        !profile.city || profile.city.length > 100 || !GOALS.includes(profile.relationship_goal) ||
        !profile.bio || profile.bio.length > 500 ||
        profile.interests.length > 300 || profile.partner_preference.length > 500) return null;
    return profile;
  }

  // A member can only ever read their own row (RLS). "*" keeps this working whether or not
  // the optional preference columns exist yet.
  async function readOwnProfile(db, user) {
    const { data, error } = await db.from("members").select("*").eq("user_id", user.id).limit(1);
    if (error) {
      const failure = new Error("Your private profile could not be loaded. Check your connection and try again.");
      failure.cause = error;
      throw failure;
    }
    return data && data.length ? data[0] : null;
  }

  // Returns the member row linked to this Auth user. If none exists and the user signed
  // up through account.html, creates one pending profile from their own signup details
  // (the database trigger normally does this at email confirmation; this covers projects
  // where it did not run). Never links or guesses a legacy registration.
  async function ensureOwnProfile(db, user) {
    const existing = await readOwnProfile(db, user);
    if (existing) return withProfessionFromSignup(db, user, existing);
    const profile = profileFromMetadata(user);
    if (!profile) return null;
    const { error } = await withoutMissingColumns(profile, row => db.from("members").insert(row));
    if (error && error.code !== "23505") {
      // A concurrent tab or the trigger may have created it; read again before failing.
      const raced = await readOwnProfile(db, user);
      if (raced) return raced;
      const failure = new Error("Your account is signed in, but your profile could not be saved. Please email " + CONTACT_EMAIL + ".");
      failure.cause = error;
      throw failure;
    }
    return readOwnProfile(db, user);
  }

  // The database creates the profile itself when an account is confirmed, without the
  // optional profession; copy it from the person's own signup answers the first time.
  async function withProfessionFromSignup(db, user, profile) {
    const wanted = (profileFromMetadata(user) || {}).profession;
    if (!wanted || profile.profession || !("profession" in profile)) return profile;
    const { error } = await db.from("members").update({ profession: wanted }).eq("user_id", user.id);
    return error ? profile : { ...profile, profession: wanted };
  }

  // Used when a new member leaves "A little about you" empty; they can change it later.
  function starterBio(firstName, city) {
    const name = String(firstName || "").trim().slice(0, 40);
    const place = String(city || "").trim().slice(0, 60);
    return (name ? "Hello! I'm " + name : "Hello!") + (place ? " from " + place : "") + ". I'm new on P.K CONNECT. Say hi 👋";
  }

  // PGRST204: the column is not in the database yet (migration not applied).
  function isMissingColumn(error) {
    return Boolean(error) && (error.code === "PGRST204" || error.code === "42703" ||
      /column .* (does not exist|could not find)|could not find the .* column/i.test(String(error.message || "")));
  }
  async function withoutMissingColumns(row, write) {
    const result = await write(row);
    if (!isMissingColumn(result.error) || !PREFERENCE_COLUMNS.some(c => c in row)) return result;
    // Drop only the column the database named, or every optional one if it named none.
    const message = String((result.error && result.error.message) || "");
    const named = PREFERENCE_COLUMNS.filter(c => c in row && message.includes(c));
    const reduced = { ...row };
    (named.length ? named : PREFERENCE_COLUMNS).forEach(c => delete reduced[c]);
    return withoutMissingColumns(reduced, write);
  }
  async function saveOwnProfile(db, user, payload) {
    return withoutMissingColumns(payload, row => db.from("members").update(row).eq("user_id", user.id).select("id").maybeSingle());
  }

  // The single client-side gate for member features (discovery, profiles, messaging).
  // Today it is owner approval; a future paid-access check belongs here and in the
  // database's require_approved_member(), never in a page of its own.
  function canUseMemberFeatures(profile) {
    return Boolean(profile && profile.approved === true);
  }

  // Shows which account this browser is signed in to, so two test accounts are never confused.
  function showSignedIn(profile, user) {
    const node = typeof document !== "undefined" && document.getElementById("signed-in");
    if (!node) return;
    const name = profile && profile.first_name ? profile.first_name : "your account";
    node.textContent = "Signed in as " + name + (user && user.email ? " (" + user.email + ")" : "");
    node.classList.remove("hidden");
    showPhotoNudge(profile, node);
  }

  // Members without a profile photo see a clear "Add my photo" banner on every member page
  // (My Profile has its own reminder next to the upload box). It goes away once a photo is saved.
  const PHOTO_NUDGE_STYLE = `
.photo-nudge{display:flex;flex-wrap:wrap;gap:12px 16px;align-items:center;margin:14px 0;padding:14px 16px;border-radius:18px;
 background:#fff4f8;border:2px solid #f2a3c2;color:#5a1d3c;box-shadow:0 8px 22px #8f1e5114}
.photo-nudge .pn-icon{flex:none;width:52px;height:52px;border-radius:50%;display:grid;place-items:center;font-size:26px;
 background:linear-gradient(135deg,#f3a6c6,#d81b60 50%,#f6c453);box-shadow:inset 0 0 0 4px #fff}
.photo-nudge .pn-text{flex:1 1 220px;line-height:1.45}.photo-nudge strong{display:block;font-size:17px;color:#8f1e51}
.photo-nudge a{background:#b32663;color:#fff;text-decoration:none;border-radius:999px;padding:11px 20px;font-weight:900;white-space:nowrap}`;
  function showPhotoNudge(profile, anchor) {
    if (typeof document === "undefined" || !profile || profile.approved !== true || profile.is_official === true) return;
    if (profile.profile_photo_url || document.getElementById("photo-reminder") || document.getElementById("photo-nudge")) return;
    if (!document.getElementById("photo-nudge-style")) {
      const style = document.createElement("style"); style.id = "photo-nudge-style"; style.textContent = PHOTO_NUDGE_STYLE;
      document.head.append(style);
    }
    const box = document.createElement("aside"); box.id = "photo-nudge"; box.className = "photo-nudge"; box.setAttribute("role", "note");
    const icon = document.createElement("span"); icon.className = "pn-icon"; icon.setAttribute("aria-hidden", "true"); icon.textContent = "📸";
    const text = document.createElement("span"); text.className = "pn-text";
    const title = document.createElement("strong"); title.textContent = "Add your photo to get more replies";
    text.append(title, document.createTextNode("Members can't see who you are yet. Profiles with a clear photo are shown first and get many more messages. Photos are private to approved members."));
    const link = document.createElement("a"); link.href = "dashboard.html#photo-title"; link.textContent = "Add my photo";
    box.append(icon, text, link);
    anchor.after(box);
  }

  // Unread messages, impossible to miss: a red count on every "Messages" link, a bright banner
  // on Discover and My Profile, and the count in the browser tab. Refreshed every 30 seconds.
  const UNREAD_STYLE = `
a.has-unread{background:#d81b60!important;color:#fff!important;border-color:#d81b60!important;animation:fyp-pulse 1.6s ease-in-out infinite}
.unread-badge{display:inline-grid;place-items:center;min-width:24px;height:24px;margin-left:8px;padding:0 7px;border-radius:999px;
 background:#fff;color:#c2185b;font-weight:900;font-size:14px;line-height:1;box-shadow:0 0 0 2px #c2185b}
@keyframes fyp-pulse{0%,100%{box-shadow:0 0 0 0 #d81b6080}50%{box-shadow:0 0 0 9px #d81b6000}}
.unread-banner{display:flex;flex-wrap:wrap;gap:12px;align-items:center;justify-content:space-between;margin:14px 0;padding:16px 18px;
 border-radius:16px;background:linear-gradient(135deg,#d81b60,#8f1e51);color:#fff;font-weight:800;font-size:18px;box-shadow:0 10px 26px #8f1e5140}
.unread-banner a{background:#fff;color:#a0124b;text-decoration:none;border-radius:999px;padding:11px 20px;font-weight:900;font-size:16px;white-space:nowrap}
.unread-banner span{flex:1 1 220px}.unread-banner .unread-actions{display:flex;gap:8px;align-items:center}
.unread-banner button.unread-close{min-width:44px;min-height:44px;padding:0;border:2px solid #ffffff99;border-radius:999px;background:transparent;color:#fff;font-size:22px;line-height:1;cursor:pointer}
.unread-banner.waiting-banner{background:linear-gradient(135deg,#7b1fa2,#4a148c);box-shadow:0 10px 26px #4a148c40}
.unread-banner.waiting-banner a{color:#5b1590}
@media (prefers-reduced-motion:reduce){a.has-unread{animation:none}}`;
  let unreadDb = null, unreadTimer = null, unreadBanner = false, baseTitle = null;
  // Closing the banner hides it until more messages arrive or the member logs in again
  // (login.html clears this). Storage can be blocked; the banner then simply shows.
  const BANNER_CLOSED_KEY = "fyp-unread-banner-closed", BANNER_LOGGED_KEY = "fyp-unread-banner-logged";
  const WAITING_CLOSED_KEY = "fyp-waiting-banner-closed";
  function sessionValue(key, value) {
    try {
      if (value === undefined) return root.sessionStorage.getItem(key);
      if (value === null) root.sessionStorage.removeItem(key); else root.sessionStorage.setItem(key, String(value));
    } catch (error) {}
    return null;
  }
  function resetUnreadBanner() { sessionValue(BANNER_CLOSED_KEY, null); sessionValue(BANNER_LOGGED_KEY, null); sessionValue(WAITING_CLOSED_KEY, null); }
  // Counts the banner as a nudge for the owner console (at most once a day, checked by the
  // database). Older databases without record_unread_banner just ignore it.
  function logBannerNudge() {
    if (!unreadDb || sessionValue(BANNER_LOGGED_KEY)) return;
    sessionValue(BANNER_LOGGED_KEY, "1");
    try { Promise.resolve(unreadDb.rpc("record_unread_banner")).then(() => {}, () => {}); } catch (error) {}
  }
  function renderUnread(count) {
    document.querySelectorAll("a[data-messages-link]").forEach(link => {
      let badge = link.querySelector(".unread-badge");
      link.classList.toggle("has-unread", count > 0);
      if (count > 0) {
        if (!badge) { badge = document.createElement("span"); badge.className = "unread-badge"; link.append(badge); }
        badge.textContent = count > 99 ? "99+" : String(count);
        link.setAttribute("aria-label", "Messages, " + count + " unread");
      } else {
        if (badge) badge.remove();
        link.removeAttribute("aria-label");
      }
    });
    let banner = document.getElementById("unread-banner");
    const closedAt = Number(sessionValue(BANNER_CLOSED_KEY)) || 0;
    if (unreadBanner && count > 0 && count > closedAt) {
      if (!banner) {
        banner = document.createElement("div"); banner.id = "unread-banner"; banner.className = "unread-banner"; banner.setAttribute("role", "status");
        const text = document.createElement("span"); text.id = "unread-banner-text";
        const actions = document.createElement("div"); actions.className = "unread-actions";
        const go = document.createElement("a"); go.href = "messages.html"; go.textContent = "Reply now →";
        const close = document.createElement("button"); close.type = "button"; close.className = "unread-close";
        close.setAttribute("aria-label", "Close"); close.textContent = "×";
        close.addEventListener("click", () => {
          sessionValue(BANNER_CLOSED_KEY, Number(banner.dataset.count) || 0);
          banner.remove();
        });
        actions.append(go, close);
        banner.append(text, actions);
        const anchor = document.getElementById("signed-in");
        if (anchor && anchor.parentNode) anchor.parentNode.insertBefore(banner, anchor.nextSibling);
        else document.body.prepend(banner);
        logBannerNudge();
      }
      banner.dataset.count = String(count);
      document.getElementById("unread-banner-text").textContent =
        "💌 You have " + count + " unread message" + (count === 1 ? "" : "s") + "! Someone is waiting to hear from you — reply now.";
    } else if (banner) banner.remove();
    // Once everything is read, a later message brings the banner back even if it was closed.
    if (count === 0 && closedAt) sessionValue(BANNER_CLOSED_KEY, null);
    if (baseTitle === null) baseTitle = document.title;
    document.title = (count > 0 ? "(" + count + ") " : "") + baseTitle;
  }
  // Waiting for a reply: chats (last 30 days) where the other person wrote last, read or not.
  // Opening a message clears "unread", but many people then forget to answer; this banner
  // shows only when nothing is unread. The official account's messages never count.
  let officialIdsPromise = null;
  async function waitingFor(rows) {
    if (!officialIdsPromise) officialIdsPromise = listOfficialAccounts(unreadDb).then(list => new Set(list.map(a => a.id)));
    const official = await officialIdsPromise;
    const since = Date.now() - 30 * 86400000;
    return rows.filter(row => row.last_from_me === false && !official.has(row.other_member_id) &&
      new Date(row.last_at).getTime() > since);
  }
  function renderWaiting(waiting) {
    let banner = document.getElementById("waiting-banner");
    const closedAt = Number(sessionValue(WAITING_CLOSED_KEY)) || 0;
    if (!waiting.length && closedAt) sessionValue(WAITING_CLOSED_KEY, null);
    if (!unreadBanner || !waiting.length || waiting.length <= closedAt) { if (banner) banner.remove(); return; }
    if (!banner) {
      banner = document.createElement("div"); banner.id = "waiting-banner"; banner.className = "unread-banner waiting-banner"; banner.setAttribute("role", "status");
      const text = document.createElement("span"); text.id = "waiting-banner-text";
      const actions = document.createElement("div"); actions.className = "unread-actions";
      const go = document.createElement("a"); go.id = "waiting-banner-link"; go.textContent = "Reply now →";
      const close = document.createElement("button"); close.type = "button"; close.className = "unread-close";
      close.setAttribute("aria-label", "Close"); close.textContent = "×";
      close.addEventListener("click", () => {
        sessionValue(WAITING_CLOSED_KEY, Number(banner.dataset.count) || 0);
        banner.remove();
      });
      actions.append(go, close);
      banner.append(text, actions);
      const anchor = document.getElementById("signed-in");
      if (anchor && anchor.parentNode) anchor.parentNode.insertBefore(banner, anchor.nextSibling);
      else document.body.prepend(banner);
    }
    const others = waiting.length - 1;
    const first = String(waiting[0].first_name || "Someone").split(/\s/)[0];
    banner.dataset.count = String(waiting.length);
    document.getElementById("waiting-banner-text").textContent = "💬 " + first +
      (others ? " and " + others + (others === 1 ? " other person are" : " others are") : " is") +
      " waiting for your reply. A short, friendly answer makes their day!";
    document.getElementById("waiting-banner-link").href = others
      ? "messages.html" : "messages.html?member=" + encodeURIComponent(waiting[0].other_member_id);
  }
  async function refreshUnread() {
    if (!unreadDb) return 0;
    try {
      const { data, error } = await unreadDb.rpc("list_my_conversations");
      const rows = error ? [] : (data || []);
      const count = rows.reduce((sum, row) => sum + (Number(row.unread_count) || 0), 0);
      renderUnread(count);
      renderWaiting(count ? [] : await waitingFor(rows));
      return count;
    } catch (error) { return 0; }
  }
  function startUnreadAlerts(db, profile, options = {}) {
    if (typeof document === "undefined" || !db || !profile || profile.approved !== true) return;
    unreadDb = db; unreadBanner = options.banner !== false;
    // "Active today / this week" and Discover order count real visits, not only sign-ins.
    db.rpc("touch_member_presence").then(() => {}, () => {});
    if (root.FYPPush) root.FYPPush.start(profile);
    if (root.FYPInvite) root.FYPInvite.claim(db);
    if (!document.getElementById("unread-style")) {
      const style = document.createElement("style"); style.id = "unread-style"; style.textContent = UNREAD_STYLE; document.head.append(style);
    }
    refreshUnread();
    if (!unreadTimer) {
      unreadTimer = setInterval(() => { if (!document.hidden) refreshUnread(); }, root.FYP_UNREAD_INTERVAL_MS || 30000);
      document.addEventListener("visibilitychange", () => { if (!document.hidden) refreshUnread(); });
    }
  }

  function destinationFor(profile) {
    if (!profile) return "dashboard.html?profile=recovery";
    return canUseMemberFeatures(profile) ? "discover.html" : "dashboard.html";
  }

  function authErrorMessage(error, action) {
    const message = String((error && error.message) || "").toLowerCase();
    const code = String((error && error.code) || "").toLowerCase();
    const status = Number(error && error.status);
    if (error && error.code === "REQUEST_TIMEOUT") return "The request timed out. Check your connection and try again.";
    if (message.includes("failed to fetch") || message.includes("network")) return "Could not reach the account service. Check your connection and try again.";
    if (code === "email_not_confirmed" || message.includes("email not confirmed")) return "Please confirm your email address first. Use the link we emailed you, or resend it below.";
    if (code === "invalid_credentials" || message.includes("invalid login credentials")) return "That email and password do not match an account. Check them, or use “Forgot password?”.";
    if (code === "user_already_exists" || message.includes("already registered")) return "An account with this email already exists. Log in instead, or reset your password.";
    if (code === "weak_password" || message.includes("password should")) return "Choose a stronger password: at least 8 characters, mixing letters and numbers.";
    if (status === 429 || code.includes("rate_limit") || message.includes("rate limit")) return "Too many attempts. Please wait a few minutes and try again.";
    if (code === "signup_disabled" || message.includes("signups not allowed")) return "New registrations are paused right now. Please email " + CONTACT_EMAIL + ".";
    if (message.includes("database error saving new user")) return "Your account could not be created because of a server setup problem. Please email " + CONTACT_EMAIL + ".";
    return action === "signup"
      ? "Could not create the account. Check the details and try again. If the problem continues, email " + CONTACT_EMAIL + "."
      : "Could not sign in right now. Please try again. If the problem continues, email " + CONTACT_EMAIL + ".";
  }

  // Some Android pickers report an empty MIME type, so fall back to the file extension.
  // A random identifier for new photo file names. crypto.randomUUID is missing on some older
  // Android browsers and in-app browsers (such as Facebook's); fall back to getRandomValues.
  function randomId() {
    const c = root.crypto;
    if (c && typeof c.randomUUID === "function") return c.randomUUID();
    const bytes = new Uint8Array(16);
    if (c && typeof c.getRandomValues === "function") c.getRandomValues(bytes);
    else for (let i = 0; i < 16; i++) bytes[i] = Math.floor(Math.random() * 256);
    bytes[6] = (bytes[6] & 0x0f) | 0x40; bytes[8] = (bytes[8] & 0x3f) | 0x80;
    const hex = Array.from(bytes, b => b.toString(16).padStart(2, "0")).join("");
    return hex.slice(0, 8) + "-" + hex.slice(8, 12) + "-" + hex.slice(12, 16) + "-" + hex.slice(16, 20) + "-" + hex.slice(20);
  }

  // Rejects with code OPERATION_TIMEOUT if the promise has not settled in time, so a step that is
  // not an HTTP request (and so not covered by boundedFetch) can never leave a spinner running.
  function withTimeout(promise, ms) {
    let timer;
    const timeout = new Promise((_, reject) => {
      timer = setTimeout(() => reject(Object.assign(new Error("The operation took too long."), { code: "OPERATION_TIMEOUT" })), ms);
    });
    return Promise.race([promise, timeout]).finally(() => clearTimeout(timer));
  }

  function photoTypeOf(file) {
    const type = String((file && file.type) || "").toLowerCase();
    if (type) return type === "image/jpg" ? "image/jpeg" : type;
    const name = String((file && file.name) || "").toLowerCase();
    if (/\.(jpe?g|jfif)$/.test(name)) return "image/jpeg";
    if (/\.png$/.test(name)) return "image/png";
    if (/\.webp$/.test(name)) return "image/webp";
    if (/\.(heic|heif)$/.test(name)) return "image/heic";
    return "";
  }

  // Uploaded photos are kept small (about 80–120 KB) so storage, Supabase downloads (egress)
  // and members' mobile data last as the community grows; 800 px is still sharp on a phone.
  const PHOTO_MAX_EDGE = 800;
  const PHOTO_RECOMPRESS_BYTES = 150 * 1024;
  const PHOTO_JPEG_QUALITY = 0.78;

  // Phones shoot 50–108 megapixel photos; opening one at full size needs 200–430 MB and
  // low-memory phones give up ("low memory"). Photos are opened at most this size, which
  // still keeps the cropper sharp at 2x zoom.
  const DECODE_MAX_EDGE = 2400;

  function decodeImage(file) {
    return decodeScaled(file).catch(() => {
      if (typeof root.createImageBitmap === "function") {
        return root.createImageBitmap(file).catch(() => decodeWithElement(file));
      }
      return decodeWithElement(file);
    });
  }
  // The image decoder reads a JPEG straight at a reduced scale (it picks 1/8 steps to fit the
  // asked area), so the full-size photo never exists in memory. It also keeps the photo upright.
  // Browsers without it (e.g. older Safari) use the full-size path above.
  async function decodeScaled(file) {
    const type = photoTypeOf(file);
    if (typeof root.ImageDecoder !== "function" || typeof root.createImageBitmap !== "function" ||
        !(await root.ImageDecoder.isTypeSupported(type))) throw new Error("no scaled decoder");
    const decoder = new root.ImageDecoder({ data: file.stream(), type, desiredWidth: DECODE_MAX_EDGE * 2, desiredHeight: DECODE_MAX_EDGE * 1.5 });
    try {
      const { image } = await decoder.decode();
      try {
        const width = image.displayWidth, height = image.displayHeight;
        const scale = Math.min(1, DECODE_MAX_EDGE / Math.max(width, height));
        return await root.createImageBitmap(image, scale < 1
          ? { resizeWidth: Math.round(width * scale), resizeHeight: Math.round(height * scale), resizeQuality: "high" } : {});
      } finally { image.close(); }
    } finally { decoder.close(); }
  }
  function decodeWithElement(file) {
    return new Promise((resolve, reject) => {
      const url = URL.createObjectURL(file);
      const image = new Image();
      image.onload = () => { URL.revokeObjectURL(url); resolve(image); };
      image.onerror = () => { URL.revokeObjectURL(url); reject(new Error("decode failed")); };
      image.src = url;
    });
  }

  // supabase-js uploads a File/Blob as multipart and ignores the contentType option, so the
  // Blob itself must carry the right type. Android files with an empty type would otherwise
  // arrive as application/octet-stream and be refused by the bucket's allowed types.
  function typedOriginal(file, type) {
    const blob = file.type === type ? file : new Blob([file], { type });
    return { blob, type, extension: type === "image/jpeg" ? "jpg" : type.split("/")[1] };
  }

  // Phone photos are often larger than 5 MB or in HEIC. Re-encode those as a JPEG no
  // larger than 1600px on the long edge so uploads finish quickly on mobile data.
  async function preparePhoto(file) {
    const type = photoTypeOf(file);
    const supported = PHOTO_TYPES.includes(type);
    const convertible = supported || type === "image/heic" || type === "image/heif" || type.startsWith("image/");
    if (!file || !convertible) {
      throw Object.assign(new Error("Choose a photo in JPEG, PNG or WebP format."), { code: "PHOTO_TYPE" });
    }
    if (supported && file.size <= PHOTO_RECOMPRESS_BYTES) return typedOriginal(file, type);
    let image;
    try { image = await decodeImage(file); }
    catch (error) {
      if (supported && file.size <= PHOTO_MAX_BYTES) return typedOriginal(file, type);
      throw Object.assign(new Error(supported
        ? "This photo is larger than 5 MB and could not be resized on this device. Choose a smaller photo."
        : "This phone saved the photo in a format we cannot read (such as HEIC). Change the camera setting to “Most compatible”, or take a screenshot of the photo and upload that."), { code: "PHOTO_DECODE" });
    }
    const width = image.naturalWidth || image.width;
    const height = image.naturalHeight || image.height;
    const scale = Math.min(1, PHOTO_MAX_EDGE / Math.max(width, height));
    const canvas = document.createElement("canvas");
    canvas.width = Math.max(1, Math.round(width * scale));
    canvas.height = Math.max(1, Math.round(height * scale));
    canvas.getContext("2d").drawImage(image, 0, 0, canvas.width, canvas.height);
    if (typeof image.close === "function") image.close();
    const blob = await new Promise(resolve => canvas.toBlob(resolve, "image/jpeg", PHOTO_JPEG_QUALITY));
    if (!blob || blob.size > PHOTO_MAX_BYTES) {
      throw Object.assign(new Error("This photo could not be made small enough. Choose a different photo."), { code: "PHOTO_SIZE" });
    }
    return { blob, type: "image/jpeg", extension: "jpg" };
  }

  // Photo links are reused for up to a day (kept in this browser only), so a phone that has
  // already downloaded a photo shows it from its own cache instead of downloading it again on
  // every visit. New links were the main cause of the Supabase "egress" (download) usage.
  const PHOTO_URL_TTL_S = 24 * 60 * 60;
  const PHOTO_URL_KEY = "fyp-photo-urls";
  function readPhotoUrlCache() {
    try { return JSON.parse(localStorage.getItem(PHOTO_URL_KEY) || "{}") || {}; } catch (error) { return {}; }
  }
  function writePhotoUrlCache(cache) {
    const now = Date.now();
    Object.keys(cache).forEach(path => { if (!cache[path] || cache[path].until < now) delete cache[path]; });
    try { localStorage.setItem(PHOTO_URL_KEY, JSON.stringify(cache)); } catch (error) { /* storage full or blocked */ }
  }
  async function signedPhotoUrls(db, paths) {
    const unique = [...new Set(paths.filter(Boolean))];
    const urls = new Map();
    if (!unique.length) return urls;
    const cache = readPhotoUrlCache();
    // Reuse a link while it still has more than an hour left.
    const freshUntil = Date.now() + 60 * 60 * 1000;
    const missing = unique.filter(path => {
      const hit = cache[path];
      if (hit && hit.url && hit.until > freshUntil) { urls.set(path, hit.url); return false; }
      return true;
    });
    if (!missing.length) return urls;
    try {
      const { data, error } = await db.storage.from("profile-photos").createSignedUrls(missing, PHOTO_URL_TTL_S);
      if (error || !Array.isArray(data)) return urls;
      const until = Date.now() + PHOTO_URL_TTL_S * 1000;
      data.forEach(item => {
        if (item && item.signedUrl && !item.error) { urls.set(item.path, item.signedUrl); cache[item.path] = { url: item.signedUrl, until }; }
      });
      writePhotoUrlCache(cache);
    } catch (error) {
      // A missing photo must never break the page; cards fall back to a placeholder.
    }
    return urls;
  }
  function forgetPhotoUrls() { try { localStorage.removeItem(PHOTO_URL_KEY); } catch (error) { /* ignore */ } }

  // True when a database function has not been installed yet (migration not applied).
  function isMissingFunction(error) {
    const code = String((error && error.code) || "");
    const message = String((error && error.message) || "");
    return code === "PGRST202" || code === "42883" || /could not find the function/i.test(message);
  }
  // The official P.K Connect account(s) the signed-in approved member can contact
  // (supabase/official_account.sql). Never breaks a page: returns [] if the database setup is
  // not applied yet, the member is not approved, or the request fails.
  async function listOfficialAccounts(db) {
    try {
      const { data, error } = await db.rpc("list_official_accounts");
      return error || !Array.isArray(data) ? [] : data;
    } catch (error) {
      return [];
    }
  }
  // Names reserved for the official account; the database refuses them for members too.
  function isReservedName(name) {
    return /\b(official|founder|admin|administrator|moderator|support)\b|p\W*k\W*connect/i.test(String(name || ""));
  }
  const OFFICIAL_LABEL = "✅ Official";
  // A small "✅ Official" badge for names shown in pages.
  function officialBadge() {
    const badge = document.createElement("span");
    badge.className = "official-badge";
    badge.textContent = OFFICIAL_LABEL;
    badge.title = "The official P.K Connect account";
    return badge;
  }
  function isNotApproved(error) {
    return /only approved adult members/i.test(String((error && error.message) || ""));
  }

  // New members add a profile photo before using Discover and Messages
  // (supabase/photo_required.sql). Shows a friendly screen in place of the page and returns
  // true when the photo is still needed; returns false when it is not (or the rule is off).
  async function photoGate(db, profile) {
    if (!profile || profile.profile_photo_url || profile.is_official === true) return false;
    let needed = false;
    try {
      const { data, error } = await db.rpc("my_photo_required");
      needed = !error && data === true;
    } catch (error) { needed = false; }
    if (!needed || typeof document === "undefined") return needed;
    const main = document.querySelector("main") || document.body;
    Array.from(main.children).forEach(el => {
      if (!el.matches("header, .top, #signed-in, .signed-in")) el.classList.add("hidden");
    });
    const name = String(profile.first_name || "").split(/\s/)[0];
    const gate = document.createElement("section");
    gate.className = "photo-gate"; gate.setAttribute("role", "region"); gate.setAttribute("aria-label", "Add your photo");
    gate.style.cssText = "margin:22px auto;max-width:520px;padding:26px 22px;border-radius:24px;background:#fff;border:1px solid #f3c6d8;box-shadow:0 14px 34px #8f1e5118;text-align:center";
    const icon = document.createElement("div"); icon.textContent = "📸"; icon.style.cssText = "font-size:54px;line-height:1";
    const title = document.createElement("h1"); title.textContent = "Add your photo to start" + (name ? ", " + name : "");
    title.style.cssText = "margin:10px 0 8px;font-size:26px;color:#a0124b";
    const text = document.createElement("p");
    text.textContent = "To keep P.K CONNECT genuine, every new member adds a clear photo of themselves before meeting people. Your photo is private: only signed-in members can see it.";
    text.style.cssText = "margin:0 0 10px;color:#4a3640;line-height:1.5";
    const tips = document.createElement("p");
    tips.textContent = "✅ Your own face, clear and smiling   ❌ No logos, flowers, cartoons or other people";
    tips.style.cssText = "margin:0 0 18px;font-size:14px;color:#6b5560;line-height:1.5";
    const go = document.createElement("a"); go.className = "btn"; go.href = "dashboard.html?photo=required#photo-title";
    go.textContent = "📸 Add my photo";
    go.style.cssText = "display:inline-block;padding:14px 26px;border-radius:999px;background:#b32663;color:#fff;font-weight:800;text-decoration:none;font-size:17px";
    gate.append(icon, title, text, tips, go);
    main.append(gate);
    return true;
  }

  const api = {
    SUPABASE_URL, CONTACT_EMAIL, SUPABASE_PUBLISHABLE_KEY, PHOTO_TYPES, PHOTO_MAX_BYTES, GENDERS, COUNTRIES, GOALS,
    GOAL_LABELS, SEEKING, boundedFetch, createClient, profileFromMetadata, readOwnProfile, ensureOwnProfile,
    saveOwnProfile, isMissingColumn, canUseMemberFeatures, destinationFor, showSignedIn,
    authErrorMessage, photoTypeOf, preparePhoto, decodeImage, randomId, withTimeout, signedPhotoUrls, isMissingFunction, isNotApproved,
    listOfficialAccounts, forgetPhotoUrls, isReservedName, officialBadge, OFFICIAL_LABEL, fillCountrySelect, countryFromTimeZone, starterBio, startUnreadAlerts, refreshUnread, resetUnreadBanner, photoGate
  };
  root.FYP = api;
  if (typeof module === "object" && module.exports) module.exports = api;
})(typeof window !== "undefined" ? window : globalThis);
