-- ============================================================
-- Firoza PriceBook — Supabase schema (Postgres)
-- Run this whole file in Supabase Dashboard > SQL Editor > New query.
-- Then: Authentication > Providers > Email = ON.
-- ============================================================
create extension if not exists "pgcrypto";

-- ---------- profiles ----------
create table if not exists public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  name text not null default '',
  phone text default '',
  role text not null default 'retailer'
    check (role in ('owner', 'manager', 'retailer')),
  -- Auto backup (migration 004): 'daily' | 'weekly' | 'off'.
  auto_backup_frequency text not null default 'weekly'
    check (auto_backup_frequency in ('daily', 'weekly', 'off')),
  last_auto_backup_at timestamptz,
  created_at timestamptz not null default now()
);

-- ---------- Helper: current user's role (bypasses RLS, avoids recursion) ----------
-- IMPORTANT: these functions MUST stay AFTER the profiles table above.
-- SQL-language functions are checked when created, so defining
-- app_role() before public.profiles exists fails the whole file with:
--   ERROR 42P01: relation "public.profiles" does not exist.
create or replace function public.app_role()
returns text
language sql
security definer
stable
as $$
  select role from public.profiles where id = auth.uid();
$$;

create or replace function public.is_owner()
returns boolean language sql security definer stable as $$
  select coalesce(public.app_role() = 'owner', false);
$$;

create or replace function public.is_manager_or_owner()
returns boolean language sql security definer stable as $$
  select coalesce(public.app_role() in ('owner', 'manager'), false);
$$;

-- ---------- brands ----------
create table if not exists public.brands (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  created_at timestamptz not null default now()
);

insert into public.brands (name) values
  ('Honor'), ('Infinix'), ('Itel'), ('Oppo'),
  ('Realme/Xiaomi'), ('Tecno'), ('Vivo'), ('Samsung')
on conflict (name) do nothing;

-- ---------- models (price book rows) ----------
create table if not exists public.models (
  id uuid primary key default gen_random_uuid(),
  brand text not null,
  model text not null,
  code text default '',
  variant text not null default '',
  color text default '',
  dp numeric(12, 2) not null check (dp >= 0),
  rp numeric(12, 2) not null check (rp >= 0),
  mrp numeric(12, 2) not null check (mrp >= 0),
  status text not null default 'active'
    check (status in ('active', 'discontinued', 'upcoming')),
  launch_date date,
  warranty text default '',
  offer text default '',
  note text default '',
  is_deleted boolean not null default false,
  deleted_at timestamptz,
  created_by uuid references auth.users (id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint price_order check (dp <= rp and rp <= mrp)
);

-- One live row per Brand + Model + Variant (deleted rows do not block reuse).
create unique index if not exists models_live_unique
  on public.models (brand, model, variant) where (is_deleted = false);
create index if not exists models_brand_idx on public.models (brand);
create index if not exists models_updated_idx on public.models (updated_at desc);
create index if not exists models_search_idx on public.models (model);

-- ---------- price_history ----------
create table if not exists public.price_history (
  id uuid primary key default gen_random_uuid(),
  model_id uuid references public.models (id) on delete cascade,
  brand text not null,
  model text not null,
  variant text not null default '',
  old_dp numeric(12, 2),
  old_rp numeric(12, 2),
  old_mrp numeric(12, 2),
  new_dp numeric(12, 2) not null,
  new_rp numeric(12, 2) not null,
  new_mrp numeric(12, 2) not null,
  changed_by uuid references auth.users (id),
  changed_by_name text default '',
  reason text default '',
  created_at timestamptz not null default now()
);
create index if not exists price_history_model_idx
  on public.price_history (model_id, created_at desc);

-- ---------- import_logs ----------
create table if not exists public.import_logs (
  id uuid primary key default gen_random_uuid(),
  file_name text not null,
  brand text default '',
  total_rows int not null default 0,
  new_count int not null default 0,
  updated_count int not null default 0,
  error_count int not null default 0,
  errors jsonb not null default '[]'::jsonb,
  imported_by uuid references auth.users (id),
  created_at timestamptz not null default now()
);

-- ---------- scheduled_prices (migration 002: Effective Date) ----------
create table if not exists public.scheduled_prices (
  id uuid primary key default gen_random_uuid(),
  model_id uuid not null references public.models (id) on delete cascade,
  dp numeric(12, 2) not null check (dp >= 0),
  rp numeric(12, 2) not null check (rp >= 0),
  mrp numeric(12, 2) not null check (mrp >= 0),
  effective_from date not null,
  note text default '',
  status text not null default 'pending'
    check (status in ('pending', 'active', 'cancelled', 'applied')),
  created_by uuid references auth.users (id),
  created_at timestamptz not null default now(),
  constraint scheduled_price_order check (dp <= rp and rp <= mrp)
);
create unique index if not exists scheduled_prices_pending_unique
  on public.scheduled_prices (model_id, effective_from)
  where (status = 'pending');
create index if not exists scheduled_prices_due_idx
  on public.scheduled_prices (effective_from, status)
  where (status = 'pending');
create index if not exists scheduled_prices_model_idx
  on public.scheduled_prices (model_id, effective_from desc);

-- ---------- notifications (migration 003) ----------
create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references auth.users (id) on delete cascade,
  role_target text not null default 'all'
    check (role_target in ('owner', 'manager', 'retailer', 'all')),
  title text not null default '',
  body text not null default '',
  model_id uuid references public.models (id) on delete set null,
  type text not null default 'price_change',
  is_read boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists notifications_user_idx
  on public.notifications (user_id, created_at desc);
create index if not exists notifications_role_idx
  on public.notifications (role_target, created_at desc);
create index if not exists notifications_unread_idx
  on public.notifications (user_id, role_target, is_read, created_at desc);

-- ---------- backup_logs (migration 004: Auto Backup) ----------
create table if not exists public.backup_logs (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references auth.users (id) on delete set null,
  backup_type text not null default 'manual'
    check (backup_type in ('manual', 'auto')),
  file_name text not null default '',
  storage_path text default '',
  model_count int not null default 0,
  size_bytes int not null default 0,
  status text not null default 'success'
    check (status in ('success', 'failed')),
  error text default '',
  created_at timestamptz not null default now()
);
create index if not exists backup_logs_created_idx
  on public.backup_logs (created_at desc);

-- NOTE: the Supabase Storage bucket 'pricebook-backups' (private) is
-- created in Dashboard > Storage, NOT by SQL — see
-- supabase/migrations/004_auto_backup.sql for the exact steps + policies.

-- ---------- updated_at trigger ----------
create or replace function public.set_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end;
$$;
drop trigger if exists models_updated_at on public.models;
create trigger models_updated_at
  before update on public.models
  for each row execute function public.set_updated_at();

-- ---------- price history: written by the app, NOT by a trigger ----------
-- The Flutter app (PriceService) inserts one price_history row per price
-- change, with who changed it (changed_by_name) and why (reason).
-- Deliberately NO trigger here: a trigger + an app insert would write
-- the same change twice.

-- ---------- Retailer view: RP + MRP only, NEVER DP ----------
-- Postgres RLS cannot hide a column, so retailers are NOT allowed to
-- SELECT from public.models at all. They read this view instead, and the
-- app uses the view whenever the signed-in role is 'retailer'.
create or replace view public.retailer_models as
select
  id, brand, model, code, variant, color,
  rp, mrp, status, launch_date, warranty, offer, note,
  created_at, updated_at
from public.models
where is_deleted = false;

-- ============================================================
-- Row Level Security
-- ============================================================
alter table public.profiles enable row level security;
alter table public.brands enable row level security;
alter table public.models enable row level security;
alter table public.price_history enable row level security;
alter table public.import_logs enable row level security;
alter table public.scheduled_prices enable row level security;
alter table public.notifications enable row level security;
alter table public.backup_logs enable row level security;

-- profiles
drop policy if exists "profiles select own or staff" on public.profiles;
create policy "profiles select own or staff" on public.profiles
  for select to authenticated
  using (id = auth.uid() or public.is_manager_or_owner());
drop policy if exists "profiles insert own" on public.profiles;
create policy "profiles insert own" on public.profiles
  for insert to authenticated with check (id = auth.uid());
drop policy if exists "profiles update own or owner" on public.profiles;
create policy "profiles update own or owner" on public.profiles
  for update to authenticated
  using (id = auth.uid() or public.is_owner())
  with check (id = auth.uid() or public.is_owner());

-- brands: everyone signed in can read; owner/manager can manage
drop policy if exists "brands select" on public.brands;
create policy "brands select" on public.brands
  for select to authenticated using (true);
drop policy if exists "brands manage staff" on public.brands;
create policy "brands manage staff" on public.brands
  for all to authenticated
  using (public.is_manager_or_owner())
  with check (public.is_manager_or_owner());

-- models: ONLY owner/manager can read the table (it contains DP).
-- Retailers must use public.retailer_models (no DP column).
drop policy if exists "models select staff" on public.models;
create policy "models select staff" on public.models
  for select to authenticated using (public.is_manager_or_owner());
drop policy if exists "models insert staff" on public.models;
create policy "models insert staff" on public.models
  for insert to authenticated
  with check (public.is_manager_or_owner());
drop policy if exists "models update staff" on public.models;
create policy "models update staff" on public.models
  for update to authenticated
  using (public.is_manager_or_owner())
  with check (public.is_manager_or_owner());
-- Permanent delete: owner only. Manager "delete" in the app is a soft
-- delete (is_deleted = true) via UPDATE, which the policy above allows.
drop policy if exists "models delete owner only" on public.models;
create policy "models delete owner only" on public.models
  for delete to authenticated using (public.is_owner());

-- price_history: staff only
drop policy if exists "price_history select staff" on public.price_history;
create policy "price_history select staff" on public.price_history
  for select to authenticated using (public.is_manager_or_owner());
drop policy if exists "price_history insert staff" on public.price_history;
create policy "price_history insert staff" on public.price_history
  for insert to authenticated
  with check (public.is_manager_or_owner());

-- import_logs: staff only
drop policy if exists "import_logs select staff" on public.import_logs;
create policy "import_logs select staff" on public.import_logs
  for select to authenticated using (public.is_manager_or_owner());
drop policy if exists "import_logs insert staff" on public.import_logs;
create policy "import_logs insert staff" on public.import_logs
  for insert to authenticated
  with check (public.is_manager_or_owner());

-- scheduled_prices: staff only (DP inside). Retailers use the view.
drop policy if exists "scheduled_prices select staff" on public.scheduled_prices;
create policy "scheduled_prices select staff" on public.scheduled_prices
  for select to authenticated using (public.is_manager_or_owner());
drop policy if exists "scheduled_prices insert staff" on public.scheduled_prices;
create policy "scheduled_prices insert staff" on public.scheduled_prices
  for insert to authenticated
  with check (public.is_manager_or_owner());
drop policy if exists "scheduled_prices update staff" on public.scheduled_prices;
create policy "scheduled_prices update staff" on public.scheduled_prices
  for update to authenticated
  using (public.is_manager_or_owner())
  with check (public.is_manager_or_owner());
drop policy if exists "scheduled_prices delete owner only" on public.scheduled_prices;
create policy "scheduled_prices delete owner only" on public.scheduled_prices
  for delete to authenticated using (public.is_owner());

-- notifications: read own + own role's broadcasts + 'all' (owner sees all);
-- insert staff only; update (mark read) own/role rows; delete owner only.
drop policy if exists "notifications select own or role" on public.notifications;
create policy "notifications select own or role" on public.notifications
  for select to authenticated
  using (
    user_id = auth.uid()
    or role_target = 'all'
    or role_target = public.app_role()
    or public.is_owner()
  );
drop policy if exists "notifications insert staff" on public.notifications;
create policy "notifications insert staff" on public.notifications
  for insert to authenticated
  with check (public.is_manager_or_owner());
drop policy if exists "notifications update own or role" on public.notifications;
create policy "notifications update own or role" on public.notifications
  for update to authenticated
  using (
    user_id = auth.uid()
    or role_target = 'all'
    or role_target = public.app_role()
    or public.is_owner()
  )
  with check (
    user_id = auth.uid()
    or role_target = 'all'
    or role_target = public.app_role()
    or public.is_owner()
  );
drop policy if exists "notifications delete owner only" on public.notifications;
create policy "notifications delete owner only" on public.notifications
  for delete to authenticated using (public.is_owner());

-- backup_logs: staff only.
drop policy if exists "backup_logs select staff" on public.backup_logs;
create policy "backup_logs select staff" on public.backup_logs
  for select to authenticated using (public.is_manager_or_owner());
drop policy if exists "backup_logs insert staff" on public.backup_logs;
create policy "backup_logs insert staff" on public.backup_logs
  for insert to authenticated
  with check (public.is_manager_or_owner());
drop policy if exists "backup_logs delete owner only" on public.backup_logs;
create policy "backup_logs delete owner only" on public.backup_logs
  for delete to authenticated using (public.is_owner());

-- ---------- Retailer view for upcoming prices: RP + MRP only ----------
create or replace view public.retailer_scheduled_prices as
select
  sp.id, sp.model_id, m.brand, m.model, m.variant,
  sp.rp, sp.mrp, sp.effective_from, sp.note, sp.status, sp.created_at
from public.scheduled_prices sp
join public.models m on m.id = sp.model_id
where sp.status = 'pending' and m.is_deleted = false;

-- NOTE: retailer_models is a view over models; grant select so the app
-- can query it as a retailer. The view itself exposes no DP column.
grant select on public.retailer_models to authenticated;
grant select on public.retailer_scheduled_prices to authenticated;

-- ============================================================
-- Phase 2 — migration 005: Offer / Scheme Manager
-- (also in supabase/migrations/005_offers.sql)
-- ============================================================
create table if not exists public.offers (
  id uuid primary key default gen_random_uuid(),
  brand text,
  model_id uuid references public.models (id) on delete cascade,
  title text not null default '',
  type text not null default 'percent_discount'
    check (type in ('percent_discount', 'flat_discount', 'cashback',
                    'buy_x_get_y', 'free_gift')),
  value numeric(12, 2) not null default 0 check (value >= 0),
  buy_qty int not null default 0 check (buy_qty >= 0),
  get_qty int not null default 0 check (get_qty >= 0),
  valid_from date,
  valid_to date,
  is_active boolean not null default true,
  note text default '',
  created_by uuid references auth.users (id),
  created_at timestamptz not null default now(),
  constraint offer_percent_range
    check (type <> 'percent_discount' or (value >= 1 and value <= 99)),
  constraint offer_dates_ok
    check (valid_from is null or valid_to is null or valid_to >= valid_from),
  constraint offer_buy_x_get_y_qty
    check (type <> 'buy_x_get_y' or (buy_qty > 0 and get_qty > 0))
);
create index if not exists offers_active_idx
  on public.offers (is_active, valid_from, valid_to);
create index if not exists offers_model_idx on public.offers (model_id);
create index if not exists offers_brand_idx on public.offers (brand);

create or replace view public.retailer_offers as
select
  o.id, o.brand, o.model_id, m.model as model_name, m.variant,
  o.title, o.type, o.value, o.buy_qty, o.get_qty,
  o.valid_from, o.valid_to, o.note, o.created_at
from public.offers o
left join public.models m on m.id = o.model_id
where o.is_active = true
  and (o.valid_from is null or o.valid_from <= current_date)
  and (o.valid_to is null or o.valid_to >= current_date)
  and (m.id is null or m.is_deleted = false);

-- ============================================================
-- Phase 2 — migration 006: FCM Push Tokens
-- (also in supabase/migrations/006_push.sql)
-- ============================================================
create table if not exists public.push_tokens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  token text not null,
  platform text not null default 'android'
    check (platform in ('android', 'ios', 'web')),
  updated_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  constraint push_tokens_user_token_unique unique (user_id, token)
);
create index if not exists push_tokens_user_idx
  on public.push_tokens (user_id, updated_at desc);
drop trigger if exists push_tokens_updated_at on public.push_tokens;
create trigger push_tokens_updated_at
  before update on public.push_tokens
  for each row execute function public.set_updated_at();

-- ============================================================
-- Phase 2 — migration 007: Full Audit Log
-- (also in supabase/migrations/007_audit.sql)
-- ============================================================
create table if not exists public.audit_logs (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references auth.users (id) on delete set null,
  user_name text not null default '',
  action text not null,
  entity_type text not null default '-',
  entity_id text not null default '',
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists audit_logs_created_idx
  on public.audit_logs (created_at desc);
create index if not exists audit_logs_action_idx
  on public.audit_logs (action, created_at desc);
create index if not exists audit_logs_user_idx
  on public.audit_logs (user_id, created_at desc);

-- ============================================================
-- Phase 2 RLS
-- ============================================================
alter table public.offers enable row level security;
alter table public.push_tokens enable row level security;
alter table public.audit_logs enable row level security;

drop policy if exists "offers select staff" on public.offers;
create policy "offers select staff" on public.offers
  for select to authenticated using (public.is_manager_or_owner());
drop policy if exists "offers insert staff" on public.offers;
create policy "offers insert staff" on public.offers
  for insert to authenticated
  with check (public.is_manager_or_owner());
drop policy if exists "offers update staff" on public.offers;
create policy "offers update staff" on public.offers
  for update to authenticated
  using (public.is_manager_or_owner())
  with check (public.is_manager_or_owner());
drop policy if exists "offers delete owner only" on public.offers;
create policy "offers delete owner only" on public.offers
  for delete to authenticated using (public.is_owner());

drop policy if exists "push_tokens own only" on public.push_tokens;
create policy "push_tokens own only" on public.push_tokens
  for all to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

drop policy if exists "audit_logs select owner all" on public.audit_logs;
create policy "audit_logs select owner all" on public.audit_logs
  for select to authenticated using (public.is_owner());
drop policy if exists "audit_logs select manager own or price" on public.audit_logs;
create policy "audit_logs select manager own or price" on public.audit_logs
  for select to authenticated
  using (
    public.app_role() = 'manager'
    and (
      user_id = auth.uid()
      or action in (
        'model_add', 'model_edit', 'model_delete', 'model_restore',
        'bulk_edit', 'import', 'export', 'scheduled_apply',
        'scheduled_cancel', 'offer_add', 'offer_edit', 'offer_delete'
      )
    )
  );
drop policy if exists "audit_logs insert own" on public.audit_logs;
create policy "audit_logs insert own" on public.audit_logs
  for insert to authenticated
  with check (user_id = auth.uid());
drop policy if exists "audit_logs delete owner only" on public.audit_logs;
create policy "audit_logs delete owner only" on public.audit_logs
  for delete to authenticated using (public.is_owner());

grant select on public.retailer_offers to authenticated;

-- ============================================================
-- Phase 3 — migration 008: Troyee Stock Link
-- (also in supabase/migrations/008_stock.sql)
-- Troyee-র কোনো public API নেই — লিংক মানে ফাইল Import।
-- ============================================================
create table if not exists public.stock_items (
  id uuid primary key default gen_random_uuid(),
  model_id uuid not null references public.models (id) on delete cascade,
  location text not null default 'Main Location',
  qty int not null default 0 check (qty >= 0),
  low_threshold int not null default 5 check (low_threshold >= 0),
  updated_by uuid references auth.users (id),
  updated_at timestamptz not null default now(),
  constraint stock_items_model_location_unique unique (model_id, location)
);
create index if not exists stock_items_model_idx
  on public.stock_items (model_id);
create index if not exists stock_items_low_idx
  on public.stock_items (qty, low_threshold);

create table if not exists public.stock_history (
  id uuid primary key default gen_random_uuid(),
  model_id uuid not null references public.models (id) on delete cascade,
  location text not null default 'Main Location',
  qty_before int not null default 0,
  qty_after int not null default 0,
  change int not null default 0,
  reason text not null default 'adjustment'
    check (reason in ('purchase', 'sale', 'return', 'adjustment',
                      'import', 'delivery')),
  reference text default '',
  created_by uuid references auth.users (id),
  created_at timestamptz not null default now()
);
create index if not exists stock_history_model_idx
  on public.stock_history (model_id, created_at desc);

drop trigger if exists stock_items_updated_at on public.stock_items;
create trigger stock_items_updated_at
  before update on public.stock_items
  for each row execute function public.set_updated_at();

-- ============================================================
-- Phase 3 — migration 009: Order Taking
-- (also in supabase/migrations/009_orders.sql)
-- ============================================================
create table if not exists public.retailers (
  id uuid primary key default gen_random_uuid(),
  name text not null default '',
  shop_name text not null default '',
  phone text default '',
  address text default '',
  user_id uuid references auth.users (id) on delete set null,
  opening_due numeric(12, 2) not null default 0,
  created_at timestamptz not null default now()
);
create index if not exists retailers_user_idx on public.retailers (user_id);
create index if not exists retailers_shop_idx on public.retailers (shop_name);

create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(),
  order_no text not null unique,
  retailer_id uuid not null references public.retailers (id) on delete restrict,
  status text not null default 'pending'
    check (status in ('pending', 'confirmed', 'delivered', 'cancelled')),
  total_rp numeric(12, 2) not null default 0 check (total_rp >= 0),
  total_mrp numeric(12, 2) not null default 0 check (total_mrp >= 0),
  discount numeric(12, 2) not null default 0 check (discount >= 0),
  note text default '',
  created_by uuid references auth.users (id),
  created_at timestamptz not null default now()
);
create index if not exists orders_retailer_idx
  on public.orders (retailer_id, created_at desc);
create index if not exists orders_status_idx
  on public.orders (status, created_at desc);

create table if not exists public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders (id) on delete cascade,
  model_id uuid not null references public.models (id) on delete restrict,
  qty int not null check (qty > 0),
  rp numeric(12, 2) not null check (rp >= 0),
  mrp numeric(12, 2) not null check (mrp >= 0),
  line_total numeric(12, 2) not null default 0 check (line_total >= 0),
  created_at timestamptz not null default now()
);
create index if not exists order_items_order_idx
  on public.order_items (order_id);
create index if not exists order_items_model_idx
  on public.order_items (model_id);

-- ============================================================
-- Phase 3 — migration 010: Dues / Baki Hisab
-- (also in supabase/migrations/010_dues.sql)
-- ============================================================
create table if not exists public.payments (
  id uuid primary key default gen_random_uuid(),
  retailer_id uuid not null references public.retailers (id) on delete restrict,
  order_id uuid references public.orders (id) on delete set null,
  amount numeric(12, 2) not null check (amount > 0),
  method text not null default 'cash'
    check (method in ('cash', 'bank', 'bkash', 'nagad', 'other')),
  reference text default '',
  received_by uuid references auth.users (id),
  received_at timestamptz not null default now(),
  note text default '',
  created_at timestamptz not null default now()
);
create index if not exists payments_retailer_idx
  on public.payments (retailer_id, received_at desc);
create index if not exists payments_order_idx
  on public.payments (order_id);

create or replace view public.retailer_dues
with (security_invoker = true) as
select
  r.id as retailer_id,
  r.name as retailer_name,
  r.shop_name,
  r.opening_due,
  coalesce((
    select sum(o.total_rp) from public.orders o
    where o.retailer_id = r.id and o.status = 'delivered'
  ), 0) as total_orders,
  coalesce((
    select sum(p.amount) from public.payments p
    where p.retailer_id = r.id
  ), 0) as total_paid,
  r.opening_due
    + coalesce((
      select sum(o.total_rp) from public.orders o
      where o.retailer_id = r.id and o.status = 'delivered'
    ), 0)
    - coalesce((
      select sum(p.amount) from public.payments p
      where p.retailer_id = r.id
    ), 0) as remaining_due,
  (select max(p.received_at) from public.payments p
    where p.retailer_id = r.id) as last_payment_at
from public.retailers r;

grant select on public.retailer_dues to authenticated;

-- ============================================================
-- Phase 3 RLS
-- ============================================================
alter table public.stock_items enable row level security;
alter table public.stock_history enable row level security;
alter table public.retailers enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;
alter table public.payments enable row level security;

-- Stock: staff only (DP value inside). Retailers get nothing.
drop policy if exists "stock_items select staff" on public.stock_items;
create policy "stock_items select staff" on public.stock_items
  for select to authenticated using (public.is_manager_or_owner());
drop policy if exists "stock_items insert staff" on public.stock_items;
create policy "stock_items insert staff" on public.stock_items
  for insert to authenticated
  with check (public.is_manager_or_owner());
drop policy if exists "stock_items update staff" on public.stock_items;
create policy "stock_items update staff" on public.stock_items
  for update to authenticated
  using (public.is_manager_or_owner())
  with check (public.is_manager_or_owner());
drop policy if exists "stock_items delete owner only" on public.stock_items;
create policy "stock_items delete owner only" on public.stock_items
  for delete to authenticated using (public.is_owner());

drop policy if exists "stock_history select staff" on public.stock_history;
create policy "stock_history select staff" on public.stock_history
  for select to authenticated using (public.is_manager_or_owner());
drop policy if exists "stock_history insert staff" on public.stock_history;
create policy "stock_history insert staff" on public.stock_history
  for insert to authenticated
  with check (public.is_manager_or_owner());
drop policy if exists "stock_history delete owner only" on public.stock_history;
create policy "stock_history delete owner only" on public.stock_history
  for delete to authenticated using (public.is_owner());

-- Retailers: staff all; a retailer login sees only the row linked
-- to their own auth user.
drop policy if exists "retailers select staff or own" on public.retailers;
create policy "retailers select staff or own" on public.retailers
  for select to authenticated
  using (public.is_manager_or_owner() or user_id = auth.uid());
drop policy if exists "retailers manage staff" on public.retailers;
create policy "retailers manage staff" on public.retailers
  for all to authenticated
  using (public.is_manager_or_owner())
  with check (public.is_manager_or_owner());

-- Orders: staff all; retailer sees only orders of the retailer row
-- linked to their own auth user.
drop policy if exists "orders select staff or own" on public.orders;
create policy "orders select staff or own" on public.orders
  for select to authenticated
  using (
    public.is_manager_or_owner()
    or exists (
      select 1 from public.retailers r
      where r.id = orders.retailer_id and r.user_id = auth.uid()
    )
  );
drop policy if exists "orders manage staff" on public.orders;
create policy "orders manage staff" on public.orders
  for all to authenticated
  using (public.is_manager_or_owner())
  with check (public.is_manager_or_owner());

-- Order items: staff all; retailer sees items of their own orders.
drop policy if exists "order_items select staff or own" on public.order_items;
create policy "order_items select staff or own" on public.order_items
  for select to authenticated
  using (
    public.is_manager_or_owner()
    or exists (
      select 1 from public.orders o
      join public.retailers r on r.id = o.retailer_id
      where o.id = order_items.order_id and r.user_id = auth.uid()
    )
  );
drop policy if exists "order_items manage staff" on public.order_items;
create policy "order_items manage staff" on public.order_items
  for all to authenticated
  using (public.is_manager_or_owner())
  with check (public.is_manager_or_owner());

-- Payments: staff all; retailer sees only their own payments.
drop policy if exists "payments select staff or own" on public.payments;
create policy "payments select staff or own" on public.payments
  for select to authenticated
  using (
    public.is_manager_or_owner()
    or exists (
      select 1 from public.retailers r
      where r.id = payments.retailer_id and r.user_id = auth.uid()
    )
  );
drop policy if exists "payments manage staff" on public.payments;
create policy "payments manage staff" on public.payments
  for all to authenticated
  using (public.is_manager_or_owner())
  with check (public.is_manager_or_owner());

-- Audit log: managers can also SEE the new Phase 3 actions.
drop policy if exists "audit_logs select manager own or price" on public.audit_logs;
create policy "audit_logs select manager own or price" on public.audit_logs
  for select to authenticated
  using (
    public.app_role() = 'manager'
    and (
      user_id = auth.uid()
      or action in (
        'model_add', 'model_edit', 'model_delete', 'model_restore',
        'bulk_edit', 'import', 'export', 'scheduled_apply',
        'scheduled_cancel', 'offer_add', 'offer_edit', 'offer_delete',
        'stock_import', 'stock_adjust',
        'order_create', 'order_confirm', 'order_deliver', 'order_cancel',
        'retailer_add', 'retailer_edit', 'payment_add'
      )
    )
  );
