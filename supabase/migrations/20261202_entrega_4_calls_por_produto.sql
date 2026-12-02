-- Entrega volta para 4 calls, agora por produto (decisão Mateus 02/12/2026):
--   1 Diagnóstico          (Rafael)
--   2 Campanha de teste    (Pedro)
--   3 Construção do funil  (Pedro)
--   4 Comercial            (Thiago)
-- Ativação e Start: só as calls 1 e 2 (depois o cliente segue sozinho).
-- Aceleração, Assessoria e demais: as 4 calls.
-- Seguro: em 02/12 nenhum entregável marcado e nenhuma call 2/3 agendada ou feita.

create or replace function public.entrega_qtd_calls(p_produto text)
returns int language sql immutable as $$
  select case when p_produto in ('Ativação','Start') then 2 else 4 end
$$;

create or replace function public.seed_entrega_calls(p_conv uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_prod text; v_qtd int;
begin
  select produto into v_prod from conversations where id = p_conv;
  v_qtd := entrega_qtd_calls(v_prod);
  insert into entrega_calls(conversation_id,ordem,titulo,responsavel,calendar_id)
  select p_conv, t.ordem, t.titulo, t.resp, t.cal from (values
    (1,'Diagnóstico','Rafael','contato.rafaellimads@gmail.com'),
    (2,'Campanha de teste','Pedro','pedrohsarcanjoo@gmail.com'),
    (3,'Construção do funil','Pedro','pedrohsarcanjoo@gmail.com'),
    (4,'Comercial','Thiago','thiagocorporativo12@gmail.com')
  ) t(ordem,titulo,resp,cal)
  where t.ordem <= v_qtd
  on conflict (conversation_id,ordem) do nothing;
end; $$;

create or replace function public.entrega_itens_modelo(p_ordem integer)
returns table(ordem integer, item text) language sql immutable as $$
  select m.ordem, m.item from (values
    (1,1,'Briefing lido antes da call'),
    (1,2,'Diagnóstico e plano de ação apresentados e entregues'),
    (1,3,'Primeiros passos registrados com prazo (1 a 3)'),
    (1,4,'Temas do teste definidos com o cliente'),
    (1,5,'Acessos pedidos (BM, conta de anúncios, pixel, Instagram)'),
    (1,6,'Call 2 (Campanha de teste) agendada'),
    (2,1,'Acessos conferidos (BM, conta de anúncios, pixel)'),
    (2,2,'Criativos do teste de temas aprovados'),
    (2,3,'Campanha de teste no ar'),
    (2,4,'Meta do teste combinada (custo por lead e agendamento)'),
    (2,5,'Cliente avisado: o resultado é analisado na próxima call'),
    (2,6,'Call 3 (Construção do funil) agendada'),
    (3,1,'Resultado do teste de temas analisado com o cliente'),
    (3,2,'Tema campeão definido'),
    (3,3,'Página com pixel, webhook e captura'),
    (3,4,'Banco de dados (Supabase) recebendo leads'),
    (3,5,'Automação rodando'),
    (3,6,'Campanha do funil rodando'),
    (3,7,'Roteiro de novos criativos entregue'),
    (3,8,'Combinado: 5 criativos novos de vídeo por semana'),
    (3,9,'Call 4 (Comercial) agendada'),
    (4,1,'Resultado da campanha revisado com o cliente'),
    (4,2,'Scripts entregues (ligação, social selling, confirmação, call 1x1)'),
    (4,3,'Modelo de proposta entregue'),
    (4,4,'Rotina comercial combinada'),
    (4,5,'Plano comercial entregue'),
    (4,6,'Próximo acompanhamento agendado')
  ) m(call_ordem, ordem, item) where m.call_ordem = p_ordem
$$;

-- ===== dados atuais =====
-- 1) tira os entregáveis não marcados (são todos) para ressemear pelo modelo novo
delete from entrega_call_itens where feito = false;

-- 2) renumera: 3 (Comercial) -> 4, 2 (Criação de funil) -> 3. Faz em duas etapas por causa do unique.
update entrega_calls set ordem = ordem + 10 where ordem in (2,3) and feita_em is null and inicio is null;
update entrega_calls set ordem = 4, titulo = 'Comercial', responsavel = 'Thiago', calendar_id = 'thiagocorporativo12@gmail.com' where ordem = 13;
update entrega_calls set ordem = 3, titulo = 'Construção do funil', responsavel = 'Pedro', calendar_id = 'pedrohsarcanjoo@gmail.com' where ordem = 12;

-- 3) call 1 passa a se chamar Diagnóstico
update entrega_calls set titulo = 'Diagnóstico' where ordem = 1;

-- 4) cria a call 2 (Campanha de teste) e o que faltar, respeitando o produto
select seed_entrega_calls(id) from conversations
 where produto is not null and id in (select conversation_id from entrega_calls);

-- 5) Ativação/Start: remove as calls 3 e 4 que nunca foram mexidas
delete from entrega_calls c using conversations v
 where v.id = c.conversation_id and entrega_qtd_calls(v.produto) = 2 and c.ordem > 2
   and c.feita_em is null and c.inicio is null and coalesce(c.status,'pendente') = 'pendente';

-- 6) ressemeia os entregáveis de todas as calls
insert into entrega_call_itens(call_id, ordem, item)
select c.id, m.ordem, m.item from entrega_calls c, lateral entrega_itens_modelo(c.ordem) m
on conflict (call_id, ordem) do nothing;

-- 7) checklist do cliente: textos das 4 calls e fase "Funil e comercial" com calls 2, 3 e 4
do $do$
declare d text;
begin
  d := pg_get_functiondef('public.checklist_jornada'::regproc);
  d := replace(d,
    $a$when 1 then 'Monta seu plano de ação e já sobe o teste de temas. O resultado do teste é analisado na próxima call.'
        when 2 then 'Analisamos o resultado do teste de temas e construímos seu funil com o tema campeão.'
        when 3 then 'Scripts, proposta e rotina comercial para converter os leads que o funil traz.' end$a$,
    $b$when 1 then 'Diagnóstico do seu negócio e plano de ação. Já saímos com os temas do teste definidos.'
        when 2 then 'Criamos e subimos a campanha de teste de temas com você.'
        when 3 then 'Analisamos o resultado do teste e construímos seu funil com o tema campeão.'
        when 4 then 'Scripts, proposta e rotina comercial para converter os leads que o funil traz.' end$b$);
  d := replace(d, 'A 1ª call (Estratégia)', 'A 1ª call (Diagnóstico)');
  d := replace(d, 'Definidos com você na call de Estratégia.', 'Definidos com você na call de Diagnóstico.');
  d := replace(d,
    $a$if calls ? '3' then f3 := f3 || jsonb_build_array(calls->'3'); end if;$a$,
    $b$if calls ? '3' then f3 := f3 || jsonb_build_array(calls->'3'); end if;
  if calls ? '4' then f3 := f3 || jsonb_build_array(calls->'4'); end if;$b$);
  if position('when 4 then' in d) = 0 or position($x$calls->'4'$x$ in d) = 0 then
    raise exception 'checklist_jornada: texto esperado não encontrado';
  end if;
  execute d;
end $do$;
