# Acompanhamento de Leads TrackPlus

Aplicação independente para acompanhar os leads da planilha, com status compartilhados pela equipe e filtros por estado, cidade e autorização. Publicação pelo GitHub Pages; autenticação e dados ficam no Supabase.

## Status

- Aguardando autorização
- Precisa contatar
- Contato realizado
- Sem resposta
- Não quis

O estado inicial dos 34 registros destacados em amarelo é **Contato realizado**. Os demais começam em **Aguardando autorização**. Todos os estados começam como **Sem autorização**. Ao liberar um UF, todos os leads desse estado aparecem como **Autorizado** para WhatsApp e e-mail. Confirme a autorização antes de liberar um estado. A aplicação não envia mensagens.

## Preparação do Supabase

1. No projeto Supabase escolhido, abra **SQL Editor**.
2. Execute o conteúdo de `supabase-setup.sql`.
3. Execute também `supabase-state-permissions.sql` para criar o controle compartilhado de autorização por estado.
4. Em **Authentication → Users**, convide as pessoas que devem acessar o acompanhamento. Não habilite cadastro público.
5. Em **Authentication → URL Configuration**, adicione a URL final do GitHub Pages à lista de URLs permitidas. Use também essa URL como redirect para redefinição de senha.
6. Em **Project Settings → API**, confirme que `config.js` contém o project URL e a publishable key desse mesmo projeto. A chave publishable pode ficar no frontend; nunca coloque a `service_role` aqui.

Os SQLs criam tabelas exclusivas com prefixo `lead_followup_`, RLS, lista de membros autorizados, histórico de alterações e função de importação. A tabela `lead_followup_state_permissions` guarda a liberação por UF; a mudança é compartilhada com a equipe e vale para todos os leads do estado. Não altera tabelas do sistema de estoque. As contas que já existem no projeto são incluídas na lista na primeira execução do SQL base. Para autorizar uma pessoa convidada depois, use o SQL Editor: `insert into public.lead_followup_members(user_id) select id from auth.users where email = 'email-da-pessoa' on conflict do nothing;`.

## Importação inicial

1. Acesse a aplicação com um usuário convidado.
2. Abra **Importar CSV**, selecione o CSV exportado da planilha e informe os 34 IDs destacados em amarelo, separados por linha, vírgula ou ponto e vírgula.
3. A importação salva os contatos diretamente no Supabase. O arquivo não deve ser adicionado ao GitHub.

IDs amarelos devem ser conferidos na cópia atual da planilha antes da primeira importação. Novas importações preservam status, notas e histórico de leads já existentes; leads novos herdam a autorização atual do estado.

## Publicação no GitHub Pages

Os arquivos do site ficam na raiz do repositório. Em **Settings → Pages → Build and deployment**, escolha **Deploy from a branch**, branch `main` e pasta `/(root)`. A URL publicada aparecerá nessa tela.

O repositório contém apenas código e configuração pública do cliente Supabase. Não faça commit de CSV, backup ou lista de leads.
