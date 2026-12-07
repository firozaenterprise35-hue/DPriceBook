-- ============================================================
-- Firoza PriceBook — Migration 009: Order Taking
-- (রিটেইলার অর্ডার)
-- Run AFTER 008_stock.sql, in Supabase Dashboard > SQL Editor.
-- schema.sql-এও একই টেবিল আছে, তাই schema.sql নতুন করে
-- চালালে এই migration আর আলাদা করে চালাতে হবে না।
--
-- নিয়ম (অ্যাপেও একই নিয়ম):
--  * order_no: ORD-0001 থেকে শুরু, অ্যাপ বানায় (unique)।
--  * pending (অর্ডার নেওয়া) -> confirmed (স্টক রিজার্ভ) ->
--    delivered (স্টক কমে, stock_history-এ reason 'sale')।
--  * cancel: pending / confirmed থেকে করা যায় — confirmed
--    অর্ডার বাতিল হলে রিজার্ভ ছেড়ে যায় (স্টকে হাত পড়ে না)।
--    delivered অর্ডার বাতিল করা যায় না।
--  * Available stock = qty - confirmed অর্ডারের রিজার্ভ।
--    রিজার্ভের বেশি অর্ডার নেওয়া যায় না (অ্যাপে আটকায়)।
--  * order_items-এ DP নেই — শুধু RP / MRP-র স্ন্যাপশট থাকে,
--    তাই রিটেইলার নিজের অর্ডার দেখলেও DP পায় না।
-- ============================================================

-- ---------- retailers ----------
-- দোকানদার / রিটেইলার কাস্টমার। user_id: ঐ দোকানদারের লগইন
-- অ্যাকাউন্টের সঙ্গে জুড়ে দিলে (Settings > Users থেকে ঐ
-- অ্যাকাউন্টের role 'retailer' করা থাকলে) সে শুধু নিজের
-- সারি / অর্ডার / বাকি দেখতে পায়। user_id খালি থাকলে
-- দোকানদার অ্যাপে লগইন করে না, শুধু হিসাবের খাতা হিসেবে থাকে।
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

-- ---------- orders ----------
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

-- ---------- order_items ----------
-- rp / mrp: অর্ডারের সময়ের দামের স্ন্যাপশট (অফারের পরের RP-সহ)।
-- DP এখানে নেই — রিটেইলারের চোখে DP যাওয়ার রাস্তা বন্ধ।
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
-- Row Level Security
-- ============================================================
alter table public.retailers enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;

-- retailers: staff all; a retailer login sees only the row linked
-- to their own auth user (user_id = auth.uid()).
drop policy if exists "retailers select staff or own" on public.retailers;
create policy "retailers select staff or own" on public.retailers
  for select to authenticated
  using (public.is_manager_or_owner() or user_id = auth.uid());
drop policy if exists "retailers manage staff" on public.retailers;
create policy "retailers manage staff" on public.retailers
  for all to authenticated
  using (public.is_manager_or_owner())
  with check (public.is_manager_or_owner());

-- orders: staff all; retailer sees only orders of the retailer row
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

-- order_items: staff all; retailer sees items of their own orders.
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
