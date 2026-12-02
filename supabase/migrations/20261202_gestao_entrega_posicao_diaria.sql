-- Gestão da entrega (Rafael, head de entrega) — 02/12/2026, pedido do Mateus.
--   entrega_gestao    : por cliente — se o funil é gerenciado pela Reino (assessoria) e as metas
--   campanha_posicao  : posição diária da campanha de cada cliente gerenciado (o Pedro lança)
--   gestao_painel()   : tudo que o painel do Rafael mostra (fase, posição de ontem, 7 dias, alertas)
--   gestao_cobranca_* : cobrança diária no WhatsApp (pela Cris): Pedro 10h e 15h, Rafael 11h30, seg-sex

create table if not exists public.entrega_gestao (
  conversation_id uuid primary key references public.conversations(id) on delete cascade,
  gerenciado boolean not null default false,
  meta_agendamentos_semana int,
  cpl_alvo numeric,
  orcamento_diario numeric,
  obs text,
  atualizado_em timestamptz not null default now()
);

create table if not exists public.campanha_posicao (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  data date not null,
  gasto numeric,
  leads int,
  agendamentos int,
  calls_feitas int,
  vendas int,
  faturamento numeric,
  status text check (status in ('verde','amarelo','vermelho')),
  comentario text,
  proximo_passo text,
  reportado_por text,
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now(),
  unique (conversation_id, data)
);
create index if not exists campanha_posicao_data_idx on public.campanha_posicao (data desc);

alter table public.entrega_gestao enable row level security;
alter table public.campanha_posicao enable row level security;
drop policy if exists team_entrega_gestao on public.entrega_gestao;
create policy team_entrega_gestao on public.entrega_gestao for all to authenticated
  using (is_team_member() or is_staff()) with check (is_team_member() or is_staff());
drop policy if exists team_campanha_posicao on public.campanha_posicao;
create policy team_campanha_posicao on public.campanha_posicao for all to authenticated
  using (is_team_member() or is_staff()) with check (is_team_member() or is_staff());

-- clientes de assessoria em 02/12/2026 (lista do Mateus pelos grupos "Assessoria - ..." no WhatsApp).
-- Fora: Maria Ferreira (saiu). Júnior Queiroz pausado (ainda sem venda registrada no CRM).
insert into public.entrega_gestao (conversation_id, gerenciado, obs) values
  ('f11a646c-a4cf-4201-8e42-1626fa311db5', true, 'Assessoria - Alberto Nairo'),
  ('d8fc455e-1860-4ccb-8ca1-d84aff9f300b', true, 'Assessoria - Heloísa Borges'),
  ('e198a79e-eb54-4651-afe3-53bedfa794e9', true, 'Assessoria - Fabiana Parro'),
  ('f792d42f-6167-4e6a-b0e7-e784d3973213', true, 'Assessoria - Érica Brasil'),
  ('ca142d09-4685-4488-a36f-143cecba8f1b', true, 'Assessoria - Adriana Calderini'),
  ('907cfcfa-659c-427f-a19c-a4ba32eda8f6', true, 'Assessoria - Gibson Bessa'),
  ('80419605-20b2-46e5-978e-2c8f9bdd8685', true, 'Assessoria - Fernando Ghilardi')
on conflict (conversation_id) do update set gerenciado = true;

create or replace function public.gestao_hoje() returns date
language sql stable as $$ select (now() at time zone 'America/Sao_Paulo')::date $$;

-- ================================================================ painel
create or replace function public.gestao_painel()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_ontem date := gestao_hoje() - 1;
begin
  -- time logado no CRM, ou o próprio banco (cron roda como postgres)
  if not (is_team_member() or is_staff() or session_user = 'postgres') then
    raise exception 'sem acesso';
  end if;
  return coalesce((
    select jsonb_agg(x order by x.gerenciado desc, x.alerta_n desc, x.nome) from (
      select c.id, coalesce(nullif(regexp_replace(coalesce(g.obs,''),'^Assessoria - ',''),''), ct.full_name, '(sem nome)') as nome,
             case when coalesce(g.gerenciado,false) then 'Assessoria' else c.produto end as produto,
             coalesce(g.gerenciado,false) as gerenciado,
             g.meta_agendamentos_semana, g.cpl_alvo, g.orcamento_diario, g.obs,
             ca.call_atual, ca.calls_feitas, ca.calls_total,
             up.ult_posicao,
             (p_ontem.id is not null) as tem_ontem,
             d7.d7,
             al.alertas, coalesce(jsonb_array_length(al.alertas),0) as alerta_n
        from conversations c
        left join contacts ct on ct.id = c.contact_id
        left join entrega_gestao g on g.conversation_id = c.id
        left join lateral (
          select (select jsonb_build_object('ordem',e.ordem,'titulo',e.titulo,'responsavel',e.responsavel,
                         'status',coalesce(e.status,'pendente'),'inicio',e.inicio,
                         'dias', (gestao_hoje() - coalesce((select max(p.feita_em) from entrega_calls p
                                    where p.conversation_id=c.id and p.ordem < e.ordem), c.venda_em, e.criado_em)::date))
                    from entrega_calls e where e.conversation_id=c.id and e.feita_em is null
                   order by e.ordem limit 1) as call_atual,
                 count(*) filter (where e2.feita_em is not null) as calls_feitas,
                 count(*) as calls_total
            from entrega_calls e2 where e2.conversation_id = c.id
        ) ca on true
        left join lateral (
          select jsonb_build_object('data',p.data,'status',p.status,'comentario',p.comentario,
                                    'proximo_passo',p.proximo_passo,'reportado_por',p.reportado_por) as ult_posicao
            from campanha_posicao p where p.conversation_id = c.id order by p.data desc limit 1
        ) up on true
        left join campanha_posicao p_ontem on p_ontem.conversation_id = c.id and p_ontem.data = v_ontem
        left join lateral (
          select jsonb_build_object(
                   'dias', count(*), 'gasto', coalesce(sum(gasto),0), 'leads', coalesce(sum(leads),0),
                   'agendamentos', coalesce(sum(agendamentos),0), 'calls', coalesce(sum(calls_feitas),0),
                   'vendas', coalesce(sum(vendas),0), 'faturamento', coalesce(sum(faturamento),0),
                   'cpl', case when coalesce(sum(leads),0) > 0 then round(sum(gasto)/sum(leads),2) end,
                   'cpa', case when coalesce(sum(agendamentos),0) > 0 then round(sum(gasto)/sum(agendamentos),2) end
                 ) as d7
            from campanha_posicao p where p.conversation_id = c.id and p.data > gestao_hoje() - 8
        ) d7 on true
        left join lateral (
          select coalesce(jsonb_agg(a) filter (where a is not null), '[]'::jsonb) as alertas from (values
            (case when coalesce(g.gerenciado,false) and p_ontem.id is null then 'Sem posição de ontem' end),
            (case when coalesce(g.gerenciado,false) and (up.ult_posicao->>'status') = 'vermelho' then 'Última posição vermelha' end),
            (case when coalesce(g.gerenciado,false) and (d7.d7->>'dias')::int >= 3 and (d7.d7->>'gasto')::numeric > 0
                       and (d7.d7->>'agendamentos')::int = 0 then 'Gastando sem agendamento (7 dias)' end),
            (case when coalesce(g.gerenciado,false) and g.cpl_alvo is not null and (d7.d7->>'cpl')::numeric > g.cpl_alvo * 1.3
                  then 'CPL acima do alvo' end),
            (case when coalesce(g.gerenciado,false) and g.meta_agendamentos_semana is not null and (d7.d7->>'dias')::int >= 5
                       and (d7.d7->>'agendamentos')::int < g.meta_agendamentos_semana then 'Abaixo da meta de agendamentos' end),
            (case when (ca.call_atual->>'status') = 'pendente' and (ca.call_atual->>'dias')::int > 7
                  then 'Call ' || (ca.call_atual->>'ordem') || ' sem agendar há ' || (ca.call_atual->>'dias') || ' dias' end),
            (case when (ca.call_atual->>'status') = 'confirmar' then 'Call ' || (ca.call_atual->>'ordem') || ' aguardando confirmação' end)
          ) v(a)
        ) al on true
       where c.produto is not null
         and (coalesce(g.gerenciado,false)
              or (coalesce(c.is_archived,false) = false and exists (select 1 from entrega_calls e where e.conversation_id = c.id)))
    ) x), '[]'::jsonb);
end $$;
revoke execute on function public.gestao_painel() from public, anon;
grant execute on function public.gestao_painel() to authenticated;

-- ================================================================ cobrança diária
create or replace function public.gestao_cobranca_texto(p_para text)
returns table(numero text, texto text) language plpgsql stable security definer set search_path = public as $$
declare v_ontem date := gestao_hoje() - 1; v_num text; v_lista text; v_alertas text; v_qtd int; v_pend int; v_outros int;
begin
  if p_para = 'pedro' then
    select whatsapp into v_num from team_members where full_name = 'Pedro';
    select string_agg('• ' || coalesce(nullif(regexp_replace(coalesce(g.obs,''),'^Assessoria - ',''),''), ct.full_name, '(sem nome)'), E'\n' order by g.obs), count(*)
      into v_lista, v_qtd
      from entrega_gestao g join conversations c on c.id = g.conversation_id
      left join contacts ct on ct.id = c.contact_id
     where g.gerenciado
       and not exists (select 1 from campanha_posicao p where p.conversation_id = g.conversation_id and p.data = v_ontem);
    if coalesce(v_qtd,0) = 0 or v_num is null then return; end if;
    numero := v_num;
    texto := 'Pedro, posição das campanhas de ontem (' || to_char(v_ontem,'DD/MM') || ') 📊' || E'\n\n'
          || 'Falta lançar ' || v_qtd || ' cliente(s):' || E'\n' || v_lista || E'\n\n'
          || 'Lança no CRM: Clientes → 🎯 Gestão → Lançar posição (gasto, leads, agendamentos, status e próximo passo).';
    return next;
  elsif p_para = 'rafael' then
    select whatsapp into v_num from team_members where full_name = 'Rafael';
    if v_num is null then return; end if;
    select count(*) filter (where (x->>'gerenciado')::boolean),
           count(*) filter (where (x->>'gerenciado')::boolean and not (x->>'tem_ontem')::boolean)
      into v_qtd, v_pend from jsonb_array_elements(gestao_painel()) x;
    select string_agg('• ' || (x->>'nome') || ': ' ||
             (select string_agg(a, '; ') from jsonb_array_elements_text(x->'alertas') a), E'\n')
      into v_alertas
      from jsonb_array_elements(gestao_painel()) x
     where jsonb_array_length(x->'alertas') > 0 and (x->>'gerenciado')::boolean;
    select count(*) into v_outros from jsonb_array_elements(gestao_painel()) x
     where not (x->>'gerenciado')::boolean and (x->'alertas')::text like '%Call%';
    numero := v_num;
    texto := 'Rafael, resumo da entrega de hoje 🎯' || E'\n\n'
          || 'Clientes gerenciados: ' || coalesce(v_qtd,0) || E'\n'
          || 'Posição de ontem lançada: ' || (coalesce(v_qtd,0) - coalesce(v_pend,0)) || ' de ' || coalesce(v_qtd,0)
          || case when coalesce(v_pend,0) > 0 then ' ⚠️ cobra o Pedro' else ' ✅' end || E'\n\n'
          || coalesce('Atenção na assessoria:' || E'\n' || v_alertas, 'Assessoria sem alertas hoje. ✅') || E'\n\n'
          || case when coalesce(v_outros,0) > 0 then 'Mentorias com call parada ou a confirmar: ' || v_outros || E'\n\n' else '' end
          || 'Detalhes no CRM: Clientes → 🎯 Gestão.';
    return next;
  end if;
end $$;

create or replace function public.gestao_cobranca_enviar(p_para text)
returns int language plpgsql security definer set search_path = public as $$
declare r record; n int := 0;
begin
  if extract(isodow from (now() at time zone 'America/Sao_Paulo')) > 5 then return 0; end if;
  for r in select * from gestao_cobranca_texto(p_para) loop
    perform net.http_post(
      url := 'https://scarycrocodile-n8n.cloudfy.live/webhook/aviso-lead-agendado',
      headers := '{"Content-Type":"application/json"}'::jsonb,
      body := jsonb_build_object('number', r.numero, 'text', r.texto));
    n := n + 1;
  end loop;
  return n;
end $$;
revoke execute on function public.gestao_cobranca_enviar(text) from public, anon, authenticated;
revoke execute on function public.gestao_cobranca_texto(text) from public, anon, authenticated;

-- horários em UTC (São Paulo = UTC-3): Pedro 10h e 15h, Rafael 11h30, seg a sex
select cron.unschedule(jobname) from cron.job where jobname in ('gestao-cobra-pedro-10h','gestao-cobra-pedro-15h','gestao-resumo-rafael');
select cron.schedule('gestao-cobra-pedro-10h', '0 13 * * 1-5', $$select public.gestao_cobranca_enviar('pedro')$$);
select cron.schedule('gestao-cobra-pedro-15h', '0 18 * * 1-5', $$select public.gestao_cobranca_enviar('pedro')$$);
select cron.schedule('gestao-resumo-rafael',  '30 14 * * 1-5', $$select public.gestao_cobranca_enviar('rafael')$$);
