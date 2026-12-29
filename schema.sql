-- ============================================================
-- Papercopy Print — ERP: banco de dados (Supabase / PostgreSQL)
-- Como usar: no painel do Supabase, abra "SQL Editor", cole
-- TODO este arquivo e clique em "Run". Só precisa rodar 1 vez
-- (pode rodar de novo sem apagar dados: ele só cria o que falta,
-- ex.: a tabela de orçamentos em projetos já existentes).
-- ============================================================

-- Catálogo de serviços e produtos
create table if not exists public.items (
  id uuid primary key,
  name text not null,
  kind text not null default 'servico' check (kind in ('servico','produto')),
  price numeric(12,2) not null default 0,
  stock integer,                 -- null = sem controle de estoque
  min_stock integer,             -- alerta de estoque baixo
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Clientes
alter table public.items add column if not exists cost numeric(12,2); -- custo do material (orçamento)

create table if not exists public.clients (
  id uuid primary key,
  name text not null,
  phone text,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Vendas (itens guardados em jsonb: [{item_id,name,price,qty}])
create table if not exists public.sales (
  id uuid primary key,
  client_id uuid references public.clients(id) on delete set null,
  client_name text,
  items jsonb not null default '[]',
  subtotal numeric(12,2) not null default 0,
  discount numeric(12,2) not null default 0,
  total numeric(12,2) not null default 0,
  payment_method text not null default 'Pix',
  paid boolean not null default true,      -- false = fiado em aberto
  received numeric(12,2),
  change numeric(12,2) default 0,
  seller text,                            -- e-mail de quem vendeu
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Orçamentos (itens e variáveis de cálculo guardados em jsonb)
-- items:     [{item_id,name,kind:'material'|'servico',qty,unit_cost}]
-- variables: {labor_fixed,labor_hours,labor_rate,extra_costs:[{name,amount}],
--             margin_percent,discount_percent,manual_price}
create table if not exists public.quotes (
  id uuid primary key,
  code text,
  client_id uuid references public.clients(id) on delete set null,
  client_name text,
  client_phone text,
  title text,
  items jsonb not null default '[]',
  variables jsonb not null default '{}',
  items_cost numeric(12,2) not null default 0,      -- materiais/serviços
  labor_total numeric(12,2) not null default 0,     -- mão de obra
  extra_total numeric(12,2) not null default 0,     -- custos extras
  cost_total numeric(12,2) not null default 0,      -- custo total
  suggested_price numeric(12,2) not null default 0, -- preço ideal (custo + margem)
  final_price numeric(12,2) not null default 0,     -- preço final cobrado
  estimated_profit numeric(12,2) not null default 0,
  status text not null default 'rascunho'
    check (status in ('rascunho','enviado','confirmado','recusado','em_producao','concluido')),
  valid_until date,
  notes text,
  seller text,                            -- e-mail de quem fez o orçamento
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Painel de pedidos: colunas extras nos orçamentos (prazo, tempo na coluna, venda registrada)
alter table public.quotes add column if not exists due_date date;
alter table public.quotes add column if not exists status_since timestamptz;
alter table public.quotes add column if not exists sale_registered boolean not null default false;

-- Pedidos diretos do painel administrativo (Kanban), sem passar por orçamento
create table if not exists public.orders (
  id uuid primary key,
  code text,
  client_id uuid references public.clients(id) on delete set null,
  client_name text,
  client_phone text,
  title text,                             -- descrição / serviço
  amount numeric(12,2) not null default 0,
  due_date date,                          -- prazo / entrega
  notes text,
  status text not null default 'aguardando'
    check (status in ('aguardando','andamento','finalizado')),
  status_since timestamptz,               -- desde quando está nesta coluna
  sale_registered boolean not null default false,
  seller text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Movimentações de caixa (sangria, suprimento, despesa)
create table if not exists public.cash_movements (
  id uuid primary key,
  kind text not null check (kind in ('sangria','suprimento','despesa')),
  amount numeric(12,2) not null default 0,
  description text,
  seller text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Fechamentos de caixa
create table if not exists public.cash_closings (
  id uuid primary key,
  revenue numeric(12,2) not null default 0,
  sales_count integer not null default 0,
  expected_cash numeric(12,2),
  counted_cash numeric(12,2),
  difference numeric(12,2),
  seller text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Perfis da equipe (opcional: nome/cargo de cada usuário)
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  name text,
  role text not null default 'atendente',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Índices para consultas rápidas
create index if not exists idx_sales_created on public.sales (created_at desc);
create index if not exists idx_sales_client on public.sales (client_id);
create index if not exists idx_quotes_created on public.quotes (created_at desc);
create index if not exists idx_quotes_status on public.quotes (status);
create index if not exists idx_orders_created on public.orders (created_at desc);
create index if not exists idx_orders_status on public.orders (status);
create index if not exists idx_movements_created on public.cash_movements (created_at desc);
create index if not exists idx_closings_created on public.cash_closings (created_at desc);

-- ============================================================
-- Segurança (RLS): só usuários LOGADOS acessam os dados.
-- Quem não tem login não lê nem escreve nada.
-- ============================================================
alter table public.items          enable row level security;
alter table public.clients        enable row level security;
alter table public.sales          enable row level security;
alter table public.quotes         enable row level security;
alter table public.orders         enable row level security;
alter table public.cash_movements enable row level security;
alter table public.cash_closings  enable row level security;
alter table public.profiles       enable row level security;

do $$
declare t text;
begin
  foreach t in array array['items','clients','sales','quotes','orders','cash_movements','cash_closings','profiles']
  loop
    execute format('drop policy if exists "equipe logada acessa tudo" on public.%I', t);
    execute format(
      'create policy "equipe logada acessa tudo" on public.%I
         for all to authenticated using (true) with check (true)', t);
  end loop;
end $$;

-- Marca do último zerar (anti-ressurreição): fila offline antiga de
-- outro aparelho, anterior a esta marca, é descartada ao sincronizar.
create table if not exists public.app_state (
  key text primary key,
  value text,
  updated_at timestamptz not null default now()
);
alter table public.app_state enable row level security;
drop policy if exists "equipe logada acessa tudo" on public.app_state;
create policy "equipe logada acessa tudo" on public.app_state
  for all to authenticated using (true) with check (true);

-- Permissões explícitas da API (sem grant, delete/insert podem falhar
-- mesmo com RLS correta). Rodar de novo é seguro.
grant select, insert, update, delete
  on public.items, public.clients, public.sales, public.quotes,
     public.orders, public.cash_movements, public.cash_closings,
     public.profiles, public.app_state
  to authenticated;
