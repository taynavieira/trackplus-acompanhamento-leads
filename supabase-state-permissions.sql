-- Permissões de contato controladas por UF.
create table if not exists public.lead_followup_state_permissions (
  uf text primary key check (uf in (
    'AC','AL','AP','AM','BA','CE','DF','ES','GO','MA','MT','MS','MG',
    'PA','PB','PR','PE','PI','RJ','RN','RS','RO','RR','SC','SP','SE','TO'
  )),
  autorizado boolean not null default false,
  atualizado_em timestamptz not null default now(),
  atualizado_por uuid references auth.users(id) on delete set null
);

insert into public.lead_followup_state_permissions(uf)
select unnest(array[
  'AC','AL','AP','AM','BA','CE','DF','ES','GO','MA','MT','MS','MG',
  'PA','PB','PR','PE','PI','RJ','RN','RS','RO','RR','SC','SP','SE','TO'
]) on conflict (uf) do nothing;

alter table public.lead_followup_state_permissions enable row level security;
drop policy if exists lead_followup_state_permissions_members on public.lead_followup_state_permissions;
create policy lead_followup_state_permissions_members on public.lead_followup_state_permissions
  for all to authenticated
  using (exists (select 1 from public.lead_followup_members m where m.user_id = (select auth.uid())))
  with check (exists (select 1 from public.lead_followup_members m where m.user_id = (select auth.uid())));
grant select, insert, update on public.lead_followup_state_permissions to authenticated;
revoke all on public.lead_followup_state_permissions from anon;

create or replace function public.lead_followup_set_state_permission(p_uf text, p_autorizado boolean)
returns public.lead_followup_state_permissions
language plpgsql security invoker set search_path = '' as $$
declare result public.lead_followup_state_permissions;
begin
  insert into public.lead_followup_state_permissions(uf, autorizado, atualizado_em, atualizado_por)
  values (upper(trim(p_uf)), p_autorizado, now(), auth.uid())
  on conflict (uf) do update
    set autorizado = excluded.autorizado,
        atualizado_em = now(),
        atualizado_por = auth.uid()
  returning * into result;
  update public.lead_followup_leads
    set whatsapp_permissao = case when p_autorizado then 'autorizado' else 'sem_autorizacao' end,
        email_permissao = case when p_autorizado then 'autorizado' else 'sem_autorizacao' end
    where upper(uf) = result.uf;
  return result;
end $$;
revoke all on function public.lead_followup_set_state_permission(text, boolean) from public, anon;
grant execute on function public.lead_followup_set_state_permission(text, boolean) to authenticated;

do $$ begin
  alter publication supabase_realtime add table public.lead_followup_state_permissions;
exception when duplicate_object then null; when undefined_object then null; end $$;

-- Novos leads herdam a permissão vigente do estado durante futuras importações.
create or replace function public.lead_followup_import(p_rows jsonb, p_highlight_ids text[] default '{}')
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  r jsonb;
  n_insert integer := 0;
  n_update integer := 0;
  did_insert boolean;
  leadid text;
  lead_uf text;
  new_status text;
  permission_value text;
begin
  if jsonb_typeof(p_rows) <> 'array' then raise exception 'p_rows precisa ser uma lista'; end if;
  for r in select value from jsonb_array_elements(p_rows) loop
    leadid := coalesce(r->>'id','');
    if leadid = '' then continue; end if;
    lead_uf := upper(nullif(trim(r->>'uf'),''));
    new_status := case
      when leadid = any(coalesce(p_highlight_ids,'{}')) then 'contato_realizado'
      else coalesce(nullif(r->>'status',''),'aguardando_autorizacao')
    end;
    select case when sp.autorizado then 'autorizado' else 'sem_autorizacao' end
      into permission_value
      from public.lead_followup_state_permissions sp where sp.uf = lead_uf;
    permission_value := coalesce(permission_value, 'sem_autorizacao');
    insert into public.lead_followup_leads(
      id,nome,whatsapp,email,cidade,uf,status,whatsapp_permissao,email_permissao,criado_por
    ) values (
      r->>'id',coalesce(r->>'nome',''),nullif(r->>'whatsapp',''),nullif(r->>'email',''),
      nullif(r->>'cidade',''),lead_uf,new_status,permission_value,permission_value,auth.uid()
    )
    on conflict(id) do update set
      nome=excluded.nome,whatsapp=excluded.whatsapp,email=excluded.email,
      cidade=excluded.cidade,uf=excluded.uf
    returning (xmax = 0) into did_insert;
    if did_insert then
      n_insert := n_insert + 1;
      insert into public.lead_followup_events(lead_id,tipo,status_novo,descricao,usuario)
      values(leadid,'importacao',new_status,'Importado da planilha',auth.uid());
    else
      n_update := n_update + 1;
    end if;
  end loop;
  return jsonb_build_object('inseridos',n_insert,'atualizados',n_update);
end $$;
revoke all on function public.lead_followup_import(jsonb,text[]) from public, anon;
grant execute on function public.lead_followup_import(jsonb,text[]) to authenticated;
