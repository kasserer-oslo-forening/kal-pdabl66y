-- Angre og backup for et Supabase-prosjekt.
-- Kjøres én gang i hvert nye prosjekt (apply_migration). Trygt å kjøre på nytt.
-- Gir: endringslogg med hele raden ved sletting, automatisk logg på alle tabeller
-- (også nye), øyeblikksbilder hver 3. time og før TRUNCATE/DROP/ALTER, 14 dagers historikk.
-- Angre: select backup.angre_sletting('tabell', '<tidspunkt>');
--        select backup.gjenopprett_tabell('tabell', '<tidspunkt>');

create extension if not exists pg_cron;

-- Endringslogg (finnes allerede i gjoreliste)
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

do $do$
begin
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 where n.nspname = 'public' and p.proname = 'logg_endring') then
    execute $f$
    create function public.logg_endring() returns trigger
    language plpgsql security definer set search_path = '' as $b$
    declare
      claims jsonb := nullif(current_setting('request.jwt.claims', true), '')::jsonb;
      v_aktor text := case when claims is null then 'claude'
                           when claims->>'role' = 'authenticated' then 'tor'
                           else 'annet' end;
      v_endret jsonb; v_id text;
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
      values (tg_table_name, v_id, tg_op, v_aktor, claims->>'email', v_endret);
      return null;
    end $b$;
    $f$;
  end if;
end $do$;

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

create or replace function backup.ta_oyeblikk(p_grunn text default 'planlagt', p_tabell text default null)
returns int language plpgsql security definer set search_path = '' as $$
declare r record; n int := 0; v jsonb;
begin
  for r in select c.relname from pg_class c join pg_namespace s on s.oid = c.relnamespace
           where s.nspname = 'public' and c.relkind = 'r'
             and c.relname <> 'endringslogg'
             and (p_tabell is null or c.relname = p_tabell)
  loop
    execute format('select coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) from public.%I t', r.relname) into v;
    insert into backup.oyeblikk (grunn, tabell, rader) values (p_grunn, r.relname, v);
    n := n + 1;
  end loop;
  if p_grunn = 'planlagt' then
    delete from backup.oyeblikk where tatt < now() - interval '14 days';
  end if;
  return n;
end $$;

create or replace function backup.gjenopprett_tabell(p_tabell text, p_tid timestamptz)
returns int language plpgsql security definer set search_path = '' as $$
declare v jsonb; n int;
begin
  select rader into v from backup.oyeblikk
   where tabell = p_tabell and tatt <= p_tid order by tatt desc limit 1;
  if v is null then raise exception 'Fant ikke noe bilde av % før %', p_tabell, p_tid; end if;
  perform backup.ta_oyeblikk('før gjenoppretting', p_tabell);
  execute format('delete from public.%I', p_tabell);
  execute format('insert into public.%I select * from jsonb_populate_recordset(null::public.%I, $1)', p_tabell, p_tabell) using v;
  get diagnostics n = row_count;
  return n;
end $$;

create or replace function backup.angre_sletting(p_tabell text, p_etter timestamptz)
returns int language plpgsql security definer set search_path = '' as $$
declare r record; n int := 0;
begin
  for r in select endret from public.endringslogg
            where tabell = p_tabell and handling = 'DELETE' and at >= p_etter order by id
  loop
    execute format('insert into public.%I select * from jsonb_populate_record(null::public.%I, $1) on conflict do nothing', p_tabell, p_tabell) using r.endret;
    n := n + 1;
  end loop;
  return n;
end $$;

create or replace function backup.foer_truncate() returns trigger
language plpgsql security definer set search_path = '' as $$
begin perform backup.ta_oyeblikk('truncate', tg_table_name); return null; end $$;

create or replace function backup.koble_vern() returns void
language plpgsql security definer set search_path = '' as $$
declare r record;
begin
  for r in select c.oid, c.relname from pg_class c join pg_namespace s on s.oid = c.relnamespace
           where s.nspname = 'public' and c.relkind = 'r' and c.relname not in ('endringslogg')
  loop
    if not exists (select 1 from pg_trigger t where t.tgrelid = r.oid and not t.tgisinternal
                   and t.tgfoid = 'public.logg_endring'::regproc) then
      execute format('create trigger %I after insert or update or delete on public.%I for each row execute function public.logg_endring()', r.relname || '_logg', r.relname);
    end if;
    if not exists (select 1 from pg_trigger t where t.tgrelid = r.oid and t.tgname = r.relname || '_truncvern') then
      execute format('create trigger %I before truncate on public.%I for each statement execute function backup.foer_truncate()', r.relname || '_truncvern', r.relname);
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

select backup.koble_vern();
select backup.ta_oyeblikk('første');

revoke all on all functions in schema backup from public, anon, authenticated;
revoke all on all tables in schema backup from anon, authenticated;

select cron.unschedule('backup-oyeblikk') where exists (select 1 from cron.job where jobname = 'backup-oyeblikk');
select cron.schedule('backup-oyeblikk', '17 */3 * * *', $$select backup.ta_oyeblikk('planlagt')$$);
