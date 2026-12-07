-- ============================================================
-- Firoza PriceBook — Migration 002: Effective Date
-- (ভবিষ্যতের দাম / কার্যকর তারিখ)
-- Run AFTER supabase/schema.sql, in Supabase Dashboard > SQL Editor.
-- schema.sql-এও একই টেবিল আছে, তাই schema.sql নতুন করে চালালে
-- এই migration আর আলাদা করে চালাতে হবে না।
-- ============================================================

-- ---------- scheduled_prices ----------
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

-- One pending schedule per model + date (a second schedule for the
-- same date would be ambiguous about which one applies).
create unique index if not exists scheduled_prices_pending_unique
  on public.scheduled_prices (model_id, effective_from)
  where (status = 'pending');
create index if not exists scheduled_prices_due_idx
  on public.scheduled_prices (effective_from, status)
  where (status = 'pending');
create index if not exists scheduled_prices_model_idx
  on public.scheduled_prices (model_id, effective_from desc);

-- ---------- Retailer view: RP + MRP only, NEVER DP ----------
-- Retailers must NOT read scheduled_prices directly (it has DP).
-- They read this view for upcoming RP/MRP changes.
create or replace view public.retailer_scheduled_prices as
select
  sp.id, sp.model_id, m.brand, m.model, m.variant,
  sp.rp, sp.mrp, sp.effective_from, sp.note, sp.status, sp.created_at
from public.scheduled_prices sp
join public.models m on m.id = sp.model_id
where sp.status = 'pending' and m.is_deleted = false;

-- ============================================================
-- Row Level Security
-- ============================================================
alter table public.scheduled_prices enable row level security;

-- Staff (owner/manager) can read all scheduled prices (DP included).
drop policy if exists "scheduled_prices select staff" on public.scheduled_prices;
create policy "scheduled_prices select staff" on public.scheduled_prices
  for select to authenticated using (public.is_manager_or_owner());

-- Owner/manager can create schedules.
drop policy if exists "scheduled_prices insert staff" on public.scheduled_prices;
create policy "scheduled_prices insert staff" on public.scheduled_prices
  for insert to authenticated
  with check (public.is_manager_or_owner());

-- Owner/manager can update (cancel / mark applied).
drop policy if exists "scheduled_prices update staff" on public.scheduled_prices;
create policy "scheduled_prices update staff" on public.scheduled_prices
  for update to authenticated
  using (public.is_manager_or_owner())
  with check (public.is_manager_or_owner());

-- Nobody deletes scheduled rows from the app (cancel = status change).
-- Owner may delete if really needed.
drop policy if exists "scheduled_prices delete owner only" on public.scheduled_prices;
create policy "scheduled_prices delete owner only" on public.scheduled_prices
  for delete to authenticated using (public.is_owner());

-- Retailer view: grant select so retailers can read upcoming RP/MRP.
grant select on public.retailer_scheduled_prices to authenticated;
