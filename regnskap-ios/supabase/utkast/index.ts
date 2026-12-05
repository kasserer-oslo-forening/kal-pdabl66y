// regnskap-utkast – påbegynte utkast i Fiken (salg og kjøp) med samme beløp som en banklinje.
// Et feilet forsøk på å registrere en banklinje kan ha flyttet bilaget inn i et utkast. Appen viser
// utkastet på banklinja og kan legge bilaget tilbake i innboksen (via Fikens nettside, med Tors innlogging).
// Bare lesing her. Nøkkelen ligger i Vault (fiken.token()).
import postgres from "npm:postgres@3.4.5";

const sql = postgres(Deno.env.get("SUPABASE_DB_URL")!, { prepare: false, max: 2 });
const SUPA = Deno.env.get("SUPABASE_URL")!;
const SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const FIKEN = "https://api.fiken.no/api/v2/companies/lokomotivpersonalets-forening-oslo";
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "content-type, authorization, apikey",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (d: unknown, status = 200) =>
  new Response(JSON.stringify(d), { status, headers: { ...cors, "content-type": "application/json; charset=utf-8" } });

async function eier(req: Request) {
  const jwt = (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!jwt) return false;
  const r = await fetch(`${SUPA}/auth/v1/user`, { headers: { Authorization: `Bearer ${jwt}`, apikey: req.headers.get("apikey") ?? SERVICE } });
  if (!r.ok) return false;
  const u = await r.json();
  return await sql.begin(async (t) => {
    await t`select set_config('request.jwt.claims', ${JSON.stringify({ sub: u.id, app_metadata: u.app_metadata ?? {} })}, true)`;
    const [x] = await t`select public.is_owner() as ok`;
    return x?.ok === true;
  });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  try {
    if (!(await eier(req))) return json({ feil: "Ikke tilgang" }, 403);
    const b = await req.json().catch(() => ({}));
    const belop = Math.round(Math.abs(Number(b.belop)) * 100);
    if (!belop) return json({ feil: "Mangler beløp" }, 400);
    const [t] = await sql`select fiken.token() as t`;
    const ut: unknown[] = [];
    for (const type of ["sales", "purchases"]) {
      const r = await fetch(`${FIKEN}/${type}/drafts?pageSize=100`, { headers: { Authorization: `Bearer ${t.t}` } });
      if (!r.ok) return json({ feil: `Fiken svarte ${r.status}` }, 502);
      for (const d of (await r.json()) as any[]) {
        const sum = (d.lines ?? []).reduce((a: number, l: any) => a + Number(l.gross ?? 0), 0);
        if (Math.abs(sum - belop) > 1) continue;
        ut.push({
          uuid: d.uuid, type: type === "sales" ? "SALG" : "KJOP",
          tekst: (d.lines ?? []).map((l: any) => l.text ?? l.description ?? "").filter(Boolean).join(", "),
          konto: d.lines?.[0]?.incomeAccount ?? d.lines?.[0]?.account ?? null,
          bilag: (d.attachments ?? []).map((a: any) => ({ navn: a.filename, url: a.downloadUrlWithFikenNormalUserCredentials })),
        });
      }
    }
    return json({ ok: true, utkast: ut });
  } catch (e) {
    return json({ feil: (e as Error).message ?? "Ukjent feil" }, 500);
  }
});
