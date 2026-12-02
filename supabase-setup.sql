-- Execute no SQL Editor do projeto Supabase existente.
-- Tabelas exclusivas do acompanhamento de leads; sem acesso anonimo.
create table if not exists public.lead_followup_members (
  user_id uuid primary key references auth.users(id) on delete cascade,
  criado_em timestamptz not null default now()
);

create table if not exists public.lead_followup_leads (
  id text primary key,
  nome text not null default '',
  whatsapp text,
  email text,
  cidade text,
  uf text,
  status text not null default 'aguardando_autorizacao' check (status in ('aguardando_autorizacao','precisa_contatar','contato_realizado','sem_resposta','nao_quis')),
  whatsapp_permissao text not null default 'sem_autorizacao' check (whatsapp_permissao in ('sem_autorizacao','autorizado','recusado')),
  email_permissao text not null default 'sem_autorizacao' check (email_permissao in ('sem_autorizacao','autorizado','recusado')),
  proximo_retorno date,
  notas text,
  ultimo_contato_canal text,
  ultimo_contato_em date,
  criado_por uuid references auth.users(id) on delete set null,
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now()
);

create table if not exists public.lead_followup_events (
  id bigint generated always as identity primary key,
  lead_id text not null references public.lead_followup_leads(id) on delete cascade,
  tipo text not null check (tipo in ('status','contato','importacao','permissao','nota')),
  status_anterior text,
  status_novo text,
  canal text,
  data_contato date,
  descricao text,
  usuario uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);

create index if not exists lead_followup_uf_idx on public.lead_followup_leads(uf);
create index if not exists lead_followup_status_idx on public.lead_followup_leads(status);
create index if not exists lead_followup_events_lead_idx on public.lead_followup_events(lead_id, created_at desc);

alter table public.lead_followup_leads enable row level security;
alter table public.lead_followup_events enable row level security;
alter table public.lead_followup_members enable row level security;

drop policy if exists lead_followup_members_self on public.lead_followup_members;
create policy lead_followup_members_self on public.lead_followup_members
  for select to authenticated using (user_id = (select auth.uid()));
drop policy if exists lead_followup_leads_members on public.lead_followup_leads;
create policy lead_followup_leads_members on public.lead_followup_leads for all to authenticated
  using (exists (select 1 from public.lead_followup_members m where m.user_id = (select auth.uid())) )
  with check (exists (select 1 from public.lead_followup_members m where m.user_id = (select auth.uid())) );
drop policy if exists lead_followup_events_members on public.lead_followup_events;
create policy lead_followup_events_members on public.lead_followup_events for all to authenticated
  using (exists (select 1 from public.lead_followup_members m where m.user_id = (select auth.uid())) )
  with check (exists (select 1 from public.lead_followup_members m where m.user_id = (select auth.uid())) );

-- Autoriza as contas que ja fazem parte deste projeto Supabase.
insert into public.lead_followup_members(user_id)
select id from auth.users where deleted_at is null
on conflict (user_id) do nothing;

grant select on public.lead_followup_members to authenticated;
grant select, insert, update on public.lead_followup_leads to authenticated;
grant select, insert on public.lead_followup_events to authenticated;
grant usage, select on sequence public.lead_followup_events_id_seq to authenticated;
revoke all on public.lead_followup_members, public.lead_followup_leads, public.lead_followup_events from anon;

create or replace function public.lead_followup_stamp_update()
returns trigger language plpgsql set search_path = '' as $$
begin new.atualizado_em := now(); return new; end $$;
drop trigger if exists lead_followup_stamp_update on public.lead_followup_leads;
create trigger lead_followup_stamp_update before update on public.lead_followup_leads
for each row execute function public.lead_followup_stamp_update();

create or replace function public.lead_followup_log_changes()
returns trigger language plpgsql security invoker set search_path = '' as $$
begin
  if old.status is distinct from new.status then
    insert into public.lead_followup_events(lead_id,tipo,status_anterior,status_novo,usuario)
    values(new.id,'status',old.status,new.status,auth.uid());
  end if;
  if old.whatsapp_permissao is distinct from new.whatsapp_permissao or old.email_permissao is distinct from new.email_permissao then
    insert into public.lead_followup_events(lead_id,tipo,descricao,usuario)
    values(new.id,'permissao','Permissão de contato atualizada',auth.uid());
  end if;
  if old.notas is distinct from new.notas then
    insert into public.lead_followup_events(lead_id,tipo,descricao,usuario)
    values(new.id,'nota',coalesce(new.notas,'Notas removidas'),auth.uid());
  end if;
  return new;
end $$;
drop trigger if exists lead_followup_log_changes on public.lead_followup_leads;
create trigger lead_followup_log_changes after update on public.lead_followup_leads
for each row execute function public.lead_followup_log_changes();
revoke all on function public.lead_followup_stamp_update() from public, anon, authenticated;
revoke all on function public.lead_followup_log_changes() from public, anon, authenticated;

create or replace function public.lead_followup_import(p_rows jsonb, p_highlight_ids text[] default '{}')
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare r jsonb; n_insert integer := 0; n_update integer := 0; did_insert boolean; leadid text; new_status text;
begin
  if jsonb_typeof(p_rows) <> 'array' then raise exception 'p_rows precisa ser uma lista'; end if;
  for r in select value from jsonb_array_elements(p_rows) loop
    leadid := coalesce(r->>'id','');
    if leadid = '' then continue; end if;
    new_status := case when leadid = any(coalesce(p_highlight_ids,'{}')) then 'contato_realizado' else coalesce(nullif(r->>'status',''),'aguardando_autorizacao') end;
    insert into public.lead_followup_leads(id,nome,whatsapp,email,cidade,uf,status,whatsapp_permissao,email_permissao,criado_por)
    values(r->>'id',coalesce(r->>'nome',''),nullif(r->>'whatsapp',''),nullif(r->>'email',''),nullif(r->>'cidade',''),nullif(upper(r->>'uf'),''),new_status,
      coalesce(nullif(r->>'whatsapp_permissao',''),'sem_autorizacao'),coalesce(nullif(r->>'email_permissao',''),'sem_autorizacao'),auth.uid())
    on conflict(id) do update set nome=excluded.nome,whatsapp=excluded.whatsapp,email=excluded.email,cidade=excluded.cidade,uf=excluded.uf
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

do $$ begin
  alter publication supabase_realtime add table public.lead_followup_leads;
exception when duplicate_object then null; when undefined_object then null; end $$;
do $$ begin
  alter publication supabase_realtime add table public.lead_followup_events;
exception when duplicate_object then null; when undefined_object then null; end $$;
