-- Brev: spamfilter for e-post som bare ligger hos Sparhell.no (Tor 3.12.2026)
-- Kjørt 3.12.2026 (tabellen via apply_migration, cron via SQL).
-- Edge-funksjonen brev-spam fyller tabellen. Én rad per e-post (Message-ID) som er sjekket.
create table if not exists public.brev_spam_logg (
  id bigint generated always as identity primary key,
  message_id text not null unique,
  fra text,
  emne text,
  mottatt timestamptz,
  kilde text not null default 'venter',      -- venter | gmail (kopi finnes i Gmail) | google_spam | haiku
  dom text,                                   -- spam | ok
  sikkerhet int,                              -- 0–100 fra modellen
  grunn text,
  modell text,
  tokens_inn int default 0,
  tokens_ut int default 0,
  flyttet boolean default false,              -- flyttet til Søppelpost hos sparhell
  kontroll_dom text,                          -- spam | ok fra den grundigere sjekken (Sonnet)
  kontroll_grunn text,
  kontroll_modell text,
  kontroll_tokens_inn int default 0,
  kontroll_tokens_ut int default 0,
  kontrollert timestamptz,
  angret boolean default false,               -- flyttet tilbake til innboksen av kontrollen
  feil text,
  opprettet timestamptz not null default now()
);
alter table public.brev_spam_logg enable row level security;
drop policy if exists owner_all on public.brev_spam_logg;
create policy owner_all on public.brev_spam_logg for all using (is_owner()) with check (is_owner());
create index if not exists brev_spam_logg_opprettet on public.brev_spam_logg (opprettet desc);

-- Cron: hvert 2. minutt (første sjekk) og hver natt (kontroll med Sonnet)
select cron.unschedule(jobname) from cron.job where jobname in ('brev-spam', 'brev-spam-kontroll');
select cron.schedule('brev-spam', '*/2 * * * *', $$
  select net.http_post(url := 'https:/'||'/oqdjxiokzjepznvhbvkn.supabase.co/functions/v1/brev-spam',
    headers := jsonb_build_object('content-type','application/json','x-brev-push',(select decrypted_secret from vault.decrypted_secrets where name='brev_push_cron')),
    body := '{}'::jsonb, timeout_milliseconds := 110000)
$$);
select cron.schedule('brev-spam-kontroll', '17 4 * * *', $$
  select net.http_post(url := 'https:/'||'/oqdjxiokzjepznvhbvkn.supabase.co/functions/v1/brev-spam?kontroll=1',
    headers := jsonb_build_object('content-type','application/json','x-brev-push',(select decrypted_secret from vault.decrypted_secrets where name='brev_push_cron')),
    body := '{}'::jsonb, timeout_milliseconds := 140000)
$$);
