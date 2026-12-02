-- Søk i hele møtearkivet til Tor (saker, møter, dokumenter, opptaksreferater) for «Claude følger med» (Edge-funksjonen mote-vakt).
-- Kjørt 2.12.2026 med apply_migration (navn: mote_arkiv_sok).
create or replace function public.mote_arkiv_sok(ord text[], unntatt uuid default null, n int default 8)
returns table(kilde text, id text, tittel text, dato timestamptz, tekst text, rang real)
language sql stable security definer set search_path = public as $$
  with q as (
    select to_tsquery('norwegian', string_agg(quote_literal(lower(o)) || ':*', ' | ')) q
    from unnest(ord) o where length(o) >= 3
  ),
  rader as (
    select 'sak'::text kilde, s.id::text id, m.tittel || ' – sak ' || coalesce(s.nr,'') || ' ' || s.tittel tittel, m.start dato,
      concat_ws(E'\n', 'Kort: ' || s.sammendrag, 'Forslag: ' || s.forslag, 'Vedtak: ' || s.vedtak, 'Fra referatet: ' || s.utfall,
        'TORS NOTAT: ' || nullif(s.mine_notater,''), left(s.tekst_md, 4000)) tekst
    from mote_saker s join mote_moter m on m.id = s.mote_id
    where unntatt is null or s.mote_id <> unntatt
    union all
    select 'møte', m.id::text, m.tittel || ' (' || coalesce(m.organ,'') || ')', m.start,
      concat_ws(E'\n', 'Sammendrag: ' || m.sammendrag, 'TORS NOTAT: ' || nullif(m.mine_notater,''))
    from mote_moter m where unntatt is null or m.id <> unntatt
    union all
    select 'dokument', d.id::text, d.filnavn, coalesce(d.mottatt, d.opprettet),
      concat_ws(E'\n', 'Sammendrag: ' || d.sammendrag, left(d.tekst_md, 6000))
    from mote_dokumenter d where unntatt is null or d.mote_id is distinct from unntatt
    union all
    select 'opptak', r.id, coalesce(r.data->>'title','Opptak'), (r.data->>'created')::timestamptz,
      left(r.data->'summary'->>'summary', 6000)
    from referat_sessions r where not coalesce(r.deleted,false) and r.data->'summary'->>'summary' is not null
      and (unntatt is null or r.data->>'mote_id' is distinct from unntatt::text)
  )
  select r.kilde, r.id, r.tittel, r.dato,
    ts_headline('norwegian', r.tekst, q.q, 'MaxWords=60, MinWords=20, MaxFragments=3, FragmentDelimiter=" … ", StartSel="", StopSel=""'),
    ts_rank(to_tsvector('norwegian', r.tekst), q.q)
  from rader r, q
  where r.tekst is not null and to_tsvector('norwegian', r.tekst) @@ q.q
  order by 6 desc, r.dato desc nulls last
  limit n;
$$;
revoke all on function public.mote_arkiv_sok(text[], uuid, int) from public, anon;
grant execute on function public.mote_arkiv_sok(text[], uuid, int) to service_role;
