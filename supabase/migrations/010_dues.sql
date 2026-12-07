-- ============================================================
-- Firoza PriceBook — Migration 010: Dues / Baki Hisab
-- (রিটেইলার বাকি হিসাব — খাতা)
-- Run AFTER 009_orders.sql, in Supabase Dashboard > SQL Editor.
-- schema.sql-এও একই টেবিল আছে, তাই schema.sql নতুন করে
-- চালালে এই migration আর আলাদা করে চালাতে হবে না।
--
-- হিসাবের নিয়ম (অ্যাপেও একই নিয়ম):
--  * বাকি = opening_due
--          + ডেলিভারি হওয়া (delivered) অর্ডারের মোট RP
--          - জমা হওয়া সব পেমেন্ট।
--  * pending / confirmed অর্ডার এখনো বাকি নয় — সেগুলো
--    খাতায় আলাদাভাবে "চলমান অর্ডার" হিসেবে দেখায়, কিন্তু
--    ব্যালেন্সে যোগ হয় না।
--  * সব টাকা (টাকা) — অ্যাপে সংখ্যা ইংরেজি ডিজিটে দেখায়।
-- ============================================================

-- ---------- payments ----------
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

-- ---------- retailer_dues view ----------
-- One row per retailer: opening_due + delivered orders - payments.
-- security_invoker = true (Postgres 15): the view runs with the
-- caller's rights, so the RLS of orders / payments / retailers
-- below still applies — a retailer login only ever sees their
-- own row through this view.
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
-- Row Level Security
-- payments: staff all; retailer sees only payments of the
-- retailer row linked to their own auth user.
-- ============================================================
alter table public.payments enable row level security;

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
