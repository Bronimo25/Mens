// Cyklus — påmindelser som push-notifikationer.
//  GET  ?action=key              → VAPID public key (deles med Indkøb: shopping_push_config)
//  POST {action:"daily"}         → kaldes af pg_cron hver morgen (kræver x-cron-key); sender dagens påmindelser
//  POST {action:"test"}          → (med brugerens JWT) testbesked til brugerens egne telefoner
//  POST {action:"preview"}       → (med brugerens JWT) viser hvilke påmindelser der er planlagt — sender intet
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import webpush from "npm:web-push@3.6.7";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { ...CORS, "Content-Type": "application/json" } });

// ---------- Datoer (hele dage, dansk tid) ----------
const MONTHS = ["januar","februar","marts","april","maj","juni","juli","august","september","oktober","november","december"];
const WDAYS = ["søndag","mandag","tirsdag","onsdag","torsdag","fredag","lørdag"];
const dn = (s: string) => { const [y, m, d] = s.split("-").map(Number); return Math.round(Date.UTC(y, m - 1, d) / 864e5); };
const ds = (n: number) => new Date(n * 864e5).toISOString().slice(0, 10);
const todayN = () => dn(new Intl.DateTimeFormat("sv-SE", { timeZone: "Europe/Copenhagen" }).format(new Date()));
const fmt = (n: number) => { const d = new Date(n * 864e5); return `${WDAYS[d.getUTCDay()]} ${d.getUTCDate()}. ${MONTHS[d.getUTCMonth()]}`; };

const DEFAULTS = { cycle_length: 28, period_length: 5, luteal_length: 14, remind_days_before: 2, remind_on_day: true, remind_late: true, remind_fertile: false, remind_discreet: false };

// Samme beregning som i appen (index.html → analyze)
function predict(days: { day: string; flow: number }[], S: typeof DEFAULTS) {
  const flow = new Map(days.map((d) => [dn(d.day), d.flow]));
  const bleed = days.filter((d) => d.flow >= 2).map((d) => dn(d.day)).sort((a, b) => a - b);
  const periods: { start: number; end: number }[] = [];
  for (const n of bleed) {
    const cur = periods[periods.length - 1];
    if (!cur || n - cur.end > 2) periods.push({ start: n, end: n }); else cur.end = n;
  }
  for (const p of periods) while (flow.get(p.start - 1) === 1) p.start--;
  if (!periods.length) return null;
  const lens = periods.slice(1).map((p, i) => p.start - periods[i].start).filter((l) => l >= 15 && l <= 60).slice(-6);
  const avgLen = lens.length ? Math.round(lens.reduce((a, b) => a + b, 0) / lens.length) : S.cycle_length;
  const luteal = Math.min(S.luteal_length, avgLen - 5);
  const last = periods[periods.length - 1];
  const expected = last.start + avgLen;
  return { last, avgLen, expected, ovDay: expected - luteal, fertStart: expected - luteal - 5 };
}

type Msg = { title: string; body: string; tag: string };
function due(p: NonNullable<ReturnType<typeof predict>>, S: typeof DEFAULTS, T: number) {
  const out: { kind: string; ref: number; msg: Msg }[] = [];
  const until = p.expected - T, late = T - p.expected;
  if (S.remind_days_before > 0 && until === S.remind_days_before)
    out.push({ kind: "before", ref: p.expected, msg: { title: `🩸 Menstruationen ventes om ${until} ${until === 1 ? "dag" : "dage"}`, body: `Ca. ${fmt(p.expected)}. Husk at have det med, du skal bruge.`, tag: "cyklus-before" } });
  if (S.remind_on_day && until === 0)
    out.push({ kind: "day", ref: p.expected, msg: { title: "🩸 Menstruationen ventes i dag", body: "Tryk for at registrere, når den starter.", tag: "cyklus-day" } });
  if (S.remind_late && (late === 3 || late === 7))
    out.push({ kind: "late" + late, ref: p.expected, msg: { title: `Menstruationen er ${late} dage forsinket`, body: `Den var ventet ${fmt(p.expected)}. Registrér den i appen, når den starter.`, tag: "cyklus-late" } });
  if (S.remind_fertile && T === p.fertStart && p.fertStart > p.last.end)
    out.push({ kind: "fertile", ref: p.fertStart, msg: { title: "🌱 Dit frugtbare vindue starter i dag", body: `Ægløsning ventes ca. ${fmt(p.ovDay)}.`, tag: "cyklus-fertile" } });
  if (S.remind_discreet) for (const o of out) o.msg = { title: "Cyklus", body: "Du har en ny påmindelse.", tag: o.msg.tag };
  return out;
}

async function vapid() {
  const { data } = await db.from("shopping_push_config").select("*").eq("id", 1).maybeSingle();
  if (data) return data;
  const k = webpush.generateVAPIDKeys();
  await db.from("shopping_push_config").insert({ id: 1, vapid_public: k.publicKey, vapid_private: k.privateKey });
  const { data: again } = await db.from("shopping_push_config").select("*").eq("id", 1).single();
  return again;
}

async function sendTo(subs: any[], msg: Msg) {
  const cfg = await vapid();
  webpush.setVapidDetails("mailto:noreply@bronimo.dk", cfg.vapid_public, cfg.vapid_private);
  let sent = 0;
  for (const s of subs) {
    try {
      await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } },
        JSON.stringify({ ...msg, url: "./" }), { TTL: 60 * 60 * 12, urgency: "normal" });
      sent++;
    } catch (e: any) {
      if (e?.statusCode === 404 || e?.statusCode === 410) await db.from("cycle_push_subscriptions").delete().eq("id", s.id);
      else console.error("push fejl", e?.statusCode, e?.body || e?.message);
    }
  }
  return sent;
}

async function loadUser(userId: string) {
  const [{ data: s }, { data: days }] = await Promise.all([
    db.from("cycle_settings").select("*").eq("user_id", userId).maybeSingle(),
    db.from("cycle_days").select("day,flow").eq("user_id", userId).gte("flow", 1).gte("day", ds(todayN() - 400)),
  ]);
  const S = { ...DEFAULTS, ...(s || {}) };
  return { S, p: predict(days || [], S) };
}

async function daily() {
  const T = todayN();
  const { data: subs } = await db.from("cycle_push_subscriptions").select("*");
  const byUser = new Map<string, any[]>();
  for (const s of subs || []) byUser.set(s.user_id, [...(byUser.get(s.user_id) || []), s]);
  let sent = 0, users = 0;
  for (const [userId, list] of byUser) {
    const { S, p } = await loadUser(userId);
    if (!p) continue;
    for (const d of due(p, S, T)) {
      // Registrér først (unik nøgle) — så sendes samme påmindelse aldrig to gange
      const { data: claimed } = await db.from("cycle_push_log").upsert({ user_id: userId, kind: d.kind, ref_date: ds(d.ref) }, { onConflict: "user_id,kind,ref_date", ignoreDuplicates: true }).select("kind");
      if (!claimed?.length) continue;
      sent += await sendTo(list, d.msg);
    }
    users++;
  }
  return { users, sent, today: ds(T) };
}

async function userFromReq(req: Request) {
  const token = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
  const { data } = await db.auth.getUser(token);
  const u = data?.user;
  if (!u?.email) return null;
  // Kun familiens konti (samme liste som RLS bruger)
  const { data: ok } = await db.from("allowed_users").select("email").eq("email", u.email).maybeSingle();
  return ok ? u.id : null;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  try {
    const url = new URL(req.url);
    if (req.method === "GET" && url.searchParams.get("action") === "key") return json({ publicKey: (await vapid()).vapid_public });
    const body = await req.json().catch(() => ({}));
    if (body.action === "daily") {
      const { data: c } = await db.from("cycle_push_cron").select("key").eq("id", 1).single();
      if (!c || req.headers.get("x-cron-key") !== c.key) return json({ error: "forbidden" }, 403);
      return json(await daily());
    }
    if (body.action === "test" || body.action === "preview") {
      const uid = await userFromReq(req);
      if (!uid) return json({ error: "not_logged_in" }, 401);
      if (body.action === "preview") {
        const { S, p } = await loadUser(uid);
        if (!p) return json({ upcoming: [] });
        const T = todayN(), upcoming: any[] = [];
        for (let d = T; d <= T + 60; d++) for (const x of due(p, S, d)) upcoming.push({ date: ds(d), kind: x.kind, title: x.msg.title });
        return json({ upcoming });
      }
      const { data: subs } = await db.from("cycle_push_subscriptions").select("*").eq("user_id", uid);
      return json({ sent: await sendTo(subs || [], { title: "🔔 Påmindelser virker", body: "Sådan ser en påmindelse fra Cyklus ud.", tag: "cyklus-test" }) });
    }
    return json({ error: "bad_request" }, 400);
  } catch (e: any) {
    console.error(e);
    return json({ error: String(e?.message || e) }, 500);
  }
});
