-- Status escolhido na mão (passa por cima do automático). ref_id = conversation.id ou mentorado.id
create table if not exists public.cliente_status_manual (
  ref_id uuid primary key,
  status text not null,
  atualizado_por text,
  atualizado_em timestamptz not null default now()
);
alter table public.cliente_status_manual enable row level security;
drop policy if exists csm_time on public.cliente_status_manual;
create policy csm_time on public.cliente_status_manual for all to authenticated
  using (is_team_member() or is_staff()) with check (is_team_member() or is_staff());
grant select, insert, update, delete on public.cliente_status_manual to authenticated;

-- Lista de TODOS os clientes da base (aba Clientes > Lista), 1 linha por cliente.
-- Cliente = contato com card que tem produto ou ficou em Venda/Alunos, ou que virou mentorado.
-- Inclui cards arquivados depois da venda e mentorados sem card (legado).
create or replace function public.clientes_base()
returns jsonb
language plpgsql stable security definer
set search_path to 'public'
as $function$
begin
  if not (is_team_member() or is_staff() or session_user = 'postgres') then
    raise exception 'sem acesso';
  end if;
  return coalesce((
    with cli as (
      select c.contact_id from conversations c left join kanban_stages s on s.id = c.stage_id
       where c.produto is not null or s.name in ('Alunos','Venda')
      union
      select c.contact_id from mentorados m join conversations c on c.id = m.source_conversation_id
    ),
    melhor as (  -- o card "principal" de cada cliente
      select distinct on (c.contact_id) c.*
        from conversations c join cli on cli.contact_id = c.contact_id
       order by c.contact_id, (c.produto is not null) desc, c.is_archived asc,
                c.venda_em desc nulls last, c.created_at desc
    ),
    linhas as (
      select c.id, 'conv' as tipo,
             coalesce(nullif(regexp_replace(coalesce(g.obs,''),'^Assessoria - ',''),''), ct.full_name, m.nome, '(sem nome)') as nome,
             ct.username, coalesce(ct.phone, m.whatsapp) as phone,
             case when coalesce(g.gerenciado,false) then 'Assessoria' else coalesce(c.produto, 'Sem produto') end as produto,
             c.venda_em, s.name as etapa_crm, c.is_archived as arquivado, c.closer,
             m.status_cs, m.jornada_etapa,
             coalesce(c.planilha_cliente_url, '') as planilha_url,
             coalesce(c.drive_folder_url, m.pasta_drive, '') as pasta_url,
             coalesce(c.grupo_link, m.grupo_link, '') as grupo_link,
             ca.calls_feitas, ca.calls_total, ca.call_atual,
             case
               when ca.calls_total > 0 and ca.calls_feitas = ca.calls_total then 'Rodando'
               when ca.calls_total > 0 then 'Onboarding'
               when m.status_cs in ('FORM_ENVIADO','CONTRATO_ENVIADO') or c.contrato_assinado_em is null and c.form_contrato_enviado_em is not null then 'Contrato'
               else 'Sem jornada'
             end as fase
        from melhor c
        left join contacts ct on ct.id = c.contact_id
        left join kanban_stages s on s.id = c.stage_id
        left join entrega_gestao g on g.conversation_id = c.id
        left join lateral (
          select m.* from mentorados m
           where m.source_conversation_id in (select x.id from conversations x where x.contact_id = c.contact_id)
           order by m.atualizado_em desc nulls last limit 1
        ) m on true
        left join lateral (
          select (select jsonb_build_object('ordem',e.ordem,'titulo',e.titulo,'responsavel',e.responsavel,
                         'status',coalesce(e.status,'pendente'),'inicio',e.inicio)
                    from entrega_calls e where e.conversation_id = c.id and e.feita_em is null
                   order by e.ordem limit 1) as call_atual,
                 count(*) filter (where e2.feita_em is not null) as calls_feitas,
                 count(*) as calls_total
            from entrega_calls e2 where e2.conversation_id = c.id
        ) ca on true
      union all
      select m.id, 'mentorado', coalesce(m.nome,'(sem nome)'), m.instagram, m.whatsapp,
             coalesce(nullif(m.plano,''), 'Sem produto'), m.criado_em, null, false, null,
             m.status_cs, m.jornada_etapa, '', coalesce(m.pasta_drive,''), coalesce(m.grupo_link,''),
             0, 0, null,
             case when m.status_cs in ('FORM_ENVIADO','CONTRATO_ENVIADO') then 'Contrato' else 'Sem jornada' end
        from mentorados m where m.source_conversation_id is null
    )
    select jsonb_agg(to_jsonb(l) || jsonb_build_object('fase_auto', l.fase, 'fase', coalesce(sm.status, l.fase),
                     'status_manual', sm.status, 'status_por', sm.atualizado_por, 'status_em', sm.atualizado_em) order by l.nome)
      from linhas l left join cliente_status_manual sm on sm.ref_id = l.id
  ), '[]'::jsonb);
end $function$;
grant execute on function public.clientes_base() to authenticated;
