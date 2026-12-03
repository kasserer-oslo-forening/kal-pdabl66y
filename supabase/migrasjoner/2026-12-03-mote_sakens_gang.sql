-- En sak som utsettes eller sendes videre til et senere møte får en ny sak der, som peker tilbake hit (Tor 3.12.2026)
alter table public.mote_saker add column if not exists fra_sak uuid references public.mote_saker(id) on delete set null;
create index if not exists mote_saker_fra_sak on public.mote_saker(fra_sak);

-- Hele saksgangen (alle møtene saken har vært oppe i), eldst først, uansett hvilken av sakene du starter fra
create or replace function public.mote_sakens_gang(p_sak uuid)
returns table(sak_id uuid, mote_id uuid, mote_tittel text, mote_start timestamptz, nr text, tittel text, vedtak text, utfall text, status text)
language sql stable security invoker set search_path = public as $$
  with recursive bak as (
    select s.id, s.fra_sak, 0 as d from mote_saker s where s.id = p_sak
    union all
    select s.id, s.fra_sak, b.d + 1 from mote_saker s join bak b on s.id = b.fra_sak where b.d < 20
  ), rot as (select id from bak order by d desc limit 1),
  fram as (
    select s.id, 0 as d from mote_saker s where s.id = (select id from rot)
    union all
    select s.id, f.d + 1 from mote_saker s join fram f on s.fra_sak = f.id where f.d < 20
  )
  select s.id, m.id, m.tittel, m.start, s.nr, s.tittel, s.vedtak, s.utfall, s.status
  from fram f join mote_saker s on s.id = f.id join mote_moter m on m.id = s.mote_id
  order by m.start nulls last, f.d
$$;
grant execute on function public.mote_sakens_gang(uuid) to authenticated;
