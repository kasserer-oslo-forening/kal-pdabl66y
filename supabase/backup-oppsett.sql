-- Angre og backup for et Supabase-prosjekt (Tor 30.11.2026: gjelder alle prosjekter).
-- Kjøres én gang i hvert nye prosjekt (apply_migration). Trygt å kjøre på nytt.
-- Dekker alle brukerskjema (public, budsjett, ...), ikke systemskjemaene.
-- Gir:
--  * endringslogg med hele raden ved sletting, på alle tabeller (også nye, automatisk)
--  * øyeblikksbilder hver 3. time (små tabeller) og daglig kl. 03:47 (alle)
--  * bilde før TRUNCATE, DROP TABLE, ALTER TABLE og DROP SCHEMA
--  * 14 dagers historikk (7 dager for store tabeller over 2 MB)
-- Angre:
--   select backup.angre_sletting('tabell', '<tidspunkt>');      -- slettede rader tilbake
--   select backup.gjenopprett_tabell('tabell', '<tidspunkt>');  -- hel tabell tilbake
--   Tabeller utenfor public skrives 'skjema.tabell', for eksempel 'budsjett.kontoer'.

create extension if not exists pg_cron;

create table if not exists public.endringslogg (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  tabell text not null,
  rad_id text,
  handling text not null,
  aktor text,
  epost text,
  endret jsonb
);
alter table public.endringslogg enable row level security;

create or replace function public.logg_endring() returns trigger
language plpgsql security definer set search_path = '' as $function$
declare
  claims jsonb := nullif(current_setting('request.jwt.claims', true), '')::jsonb;
  v_aktor text := case
    when claims is null then 'claude'
    when claims->>'role' = 'authenticated' then 'tor'
    else 'tody-skript' end;
  v_endret jsonb; v_id text;
  v_tab text := case when tg_table_schema = 'public' then tg_table_name else tg_table_schema || '.' || tg_table_name end;
begin
  if tg_op = 'UPDATE' then
    select jsonb_object_agg(n.key, jsonb_build_object('fra', o.value, 'til', n.value)) into v_endret
      from jsonb_each(to_jsonb(new)) n join jsonb_each(to_jsonb(old)) o using (key)
     where n.value is distinct from o.value and n.key not in ('updated_at');
    if v_endret is null then return null; end if;
    v_id := coalesce(to_jsonb(new)->>'id', to_jsonb(new)->>'k');
  elsif tg_op = 'INSERT' then
    v_endret := to_jsonb(new) - 'updated_at';
    v_id := coalesce(to_jsonb(new)->>'id', to_jsonb(new)->>'k');
  else
    v_endret := to_jsonb(old);
    v_id := coalesce(to_jsonb(old)->>'id', to_jsonb(old)->>'k');
  end if;
  insert into public.endringslogg (tabell, rad_id, handling, aktor, epost, endret)
  values (v_tab, v_id, tg_op, v_aktor, claims->>'email', v_endret);
  return null;
end; $function$;

create schema if not exists backup;
revoke all on schema backup from anon, authenticated;

create table if not exists backup.oyeblikk (
  id bigint generated always as identity primary key,
  tatt timestamptz not null default now(),
  grunn text not null,
  tabell text not null,
  rader jsonb not null
);
create index if not exists oyeblikk_tatt on backup.oyeblikk (tatt);
create index if not exists oyeblikk_tabell on backup.oyeblikk (tabell, tatt);

create or replace function backup.brukerskjema() returns setof name
language sql stable security definer set search_path = '' as $$
  select nspname from pg_namespace
   where nspname not like 'pg\_%' and nspname not in
     ('information_schema','backup','auth','storage','realtime','supabase_functions','extensions',
      'graphql','graphql_public','pgsodium','pgsodium_masks','vault','net','cron',
      'supabase_migrations','pgbouncer','_realtime','_analytics')
$$;

create or replace function backup.nokkel(s name, t name) returns text
language sql immutable as $$ select case when s = 'public' then t::text else s || '.' || t end $$;

create or replace function backup.del_nokkel(k text, out s text, out t text)
language sql immutable as $$
  select case when position('.' in k) > 0 then split_part(k, '.', 1) else 'public' end,
         case when position('.' in k) > 0 then split_part(k, '.', 2) else k end
$$;

create or replace function backup.ta_oyeblikk(p_grunn text default 'planlagt', p_tabell text default null)
returns int language plpgsql security definer set search_path = '' as $$
declare r record; n int := 0; v jsonb; k text; stor boolean;
begin
  for r in select s.nspname, c.relname, c.oid from pg_class c join pg_namespace s on s.oid = c.relnamespace
           where s.nspname in (select backup.brukerskjema()) and c.relkind = 'r'
             and not (s.nspname = 'public' and c.relname = 'endringslogg')
  loop
    k := backup.nokkel(r.nspname, r.relname);
    if p_tabell is not null and k <> p_tabell then continue; end if;
    stor := pg_total_relation_size(r.oid) > 2 * 1024 * 1024;
    if stor and p_tabell is null then
      if p_grunn = 'planlagt' then continue; end if;
      if p_grunn like 'før %' and exists (select 1 from backup.oyeblikk o where o.tabell = k and o.tatt > now() - interval '6 hours') then continue; end if;
    end if;
    execute format('select coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) from %I.%I t', r.nspname, r.relname) into v;
    insert into backup.oyeblikk (grunn, tabell, rader) values (p_grunn, k, v);
    n := n + 1;
  end loop;
  if p_grunn in ('planlagt', 'daglig') then
    delete from backup.oyeblikk where tatt < now() - interval '14 days';
    delete from backup.oyeblikk o where tatt < now() - interval '7 days'
       and octet_length(o.rader::text) > 2 * 1024 * 1024;
  end if;
  return n;
end $$;

create or replace function backup.gjenopprett_tabell(p_tabell text, p_tid timestamptz)
returns int language plpgsql security definer set search_path = '' as $$
declare v jsonb; n int; d record;
begin
  select * into d from backup.del_nokkel(p_tabell);
  select rader into v from backup.oyeblikk
   where tabell = p_tabell and tatt <= p_tid order by tatt desc limit 1;
  if v is null then raise exception 'Fant ikke noe bilde av % før %', p_tabell, p_tid; end if;
  perform backup.ta_oyeblikk('før gjenoppretting', p_tabell);
  execute format('delete from %I.%I', d.s, d.t);
  execute format('insert into %I.%I select * from jsonb_populate_recordset(null::%I.%I, $1)', d.s, d.t, d.s, d.t) using v;
  get diagnostics n = row_count;
  return n;
end $$;

create or replace function backup.angre_sletting(p_tabell text, p_etter timestamptz)
returns int language plpgsql security definer set search_path = '' as $$
declare r record; n int := 0; d record;
begin
  select * into d from backup.del_nokkel(p_tabell);
  for r in select endret from public.endringslogg
            where tabell = p_tabell and handling = 'DELETE' and at >= p_etter order by id
  loop
    execute format('insert into %I.%I select * from jsonb_populate_record(null::%I.%I, $1) on conflict do nothing', d.s, d.t, d.s, d.t) using r.endret;
    n := n + 1;
  end loop;
  return n;
end $$;

create or replace function backup.foer_truncate() returns trigger
language plpgsql security definer set search_path = '' as $$
begin perform backup.ta_oyeblikk('truncate', backup.nokkel(tg_table_schema, tg_table_name)); return null; end $$;

create or replace function backup.koble_vern() returns void
language plpgsql security definer set search_path = '' as $$
declare r record;
begin
  for r in select c.oid, s.nspname, c.relname from pg_class c join pg_namespace s on s.oid = c.relnamespace
           where s.nspname in (select backup.brukerskjema()) and c.relkind = 'r'
             and not (s.nspname = 'public' and c.relname = 'endringslogg')
  loop
    if not exists (select 1 from pg_trigger t where t.tgrelid = r.oid and not t.tgisinternal
                   and t.tgfoid = 'public.logg_endring'::regproc) then
      execute format('create trigger %I after insert or update or delete on %I.%I for each row execute function public.logg_endring()', r.relname || '_logg', r.nspname, r.relname);
    end if;
    if not exists (select 1 from pg_trigger t where t.tgrelid = r.oid and t.tgname = r.relname || '_truncvern') then
      execute format('create trigger %I before truncate on %I.%I for each statement execute function backup.foer_truncate()', r.relname || '_truncvern', r.nspname, r.relname);
    end if;
  end loop;
end $$;

create or replace function backup.foer_ddl() returns event_trigger
language plpgsql security definer set search_path = '' as $$
begin perform backup.ta_oyeblikk('før ' || lower(tg_tag));
exception when others then null; end $$;

create or replace function backup.etter_ddl() returns event_trigger
language plpgsql security definer set search_path = '' as $$
begin perform backup.koble_vern();
exception when others then null; end $$;

drop event trigger if exists backup_foer_ddl;
create event trigger backup_foer_ddl on ddl_command_start
  when tag in ('DROP TABLE', 'ALTER TABLE', 'DROP SCHEMA')
  execute function backup.foer_ddl();

drop event trigger if exists backup_etter_ddl;
create event trigger backup_etter_ddl on ddl_command_end
  when tag in ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
  execute function backup.etter_ddl();

revoke all on all functions in schema backup from public, anon, authenticated;
revoke all on all tables in schema backup from anon, authenticated;

select backup.koble_vern();
select backup.ta_oyeblikk('daglig');

select cron.unschedule(jobname) from cron.job where jobname in ('backup-oyeblikk', 'backup-daglig');
select cron.schedule('backup-oyeblikk', '17 */3 * * *', $$select backup.ta_oyeblikk('planlagt')$$);
select cron.schedule('backup-daglig', '47 3 * * *', $$select backup.ta_oyeblikk('daglig')$$);
