-- Rafael (head de entrega) gerencia as tarefas do dia a dia do Pedro (implantador: tráfego/IA/automação)
-- e da Cris (CS). Pedido do Mateus, 02/12/2026.
-- team_members.gestor_id = quem gerencia a pessoa. gerencia(uid) = o usuário logado gerencia essa pessoa.

alter table public.team_members add column if not exists gestor_id uuid references public.team_members(id);
alter table public.team_members add column if not exists funcao text;

update public.team_members set gestor_id = 'a6395a25-a468-479f-bc1f-2c6be2bc4275', funcao = 'Implantador · tráfego, IA e automação'
 where id = '2ed89756-0199-4d08-9956-3700a009f4c5';  -- Pedro
update public.team_members set gestor_id = 'a6395a25-a468-479f-bc1f-2c6be2bc4275', funcao = 'CS'
 where id = 'a708f79b-5154-4232-ad03-c85099d8704c';  -- Cris

create or replace function public.gerencia(p_uid uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from team_members where id = p_uid and gestor_id = auth.uid());
$$;

-- tarefas avulsas: o gestor vê, cria, edita e apaga as do time dele
drop policy if exists av_gestor on public.tarefas_avulsas;
create policy av_gestor on public.tarefas_avulsas for all to authenticated
  using (gerencia(user_id)) with check (gerencia(user_id));
-- rotina fixa: idem
drop policy if exists ri_gestor on public.rotina_itens;
create policy ri_gestor on public.rotina_itens for all to authenticated
  using (gerencia(user_id)) with check (gerencia(user_id));
-- checks da rotina: o gestor só lê
drop policy if exists rc_gestor_read on public.rotina_check;
create policy rc_gestor_read on public.rotina_check for select to authenticated
  using (gerencia(user_id));
