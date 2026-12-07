-- ============================================================
-- Firoza PriceBook — Migration 005: Offer / Scheme Manager
-- (অফার / স্কিম — শুধু মডেলের free-text `offer` ফিল্ড নয়, আসল স্কিম)
-- Run AFTER supabase/schema.sql, in Supabase Dashboard > SQL Editor.
-- schema.sql-এও একই টেবিল আছে, তাই schema.sql নতুন করে
-- চালালে এই migration আর আলাদা করে চালাতে হবে না।
-- ============================================================

-- ---------- offers ----------
-- Scope: model_id থাকলে শুধু ওই মডেল, brand থাকলে ওই ব্র্যান্ডের
-- সব মডেল, দুটোই খালি থাকলে সব মডেলে প্রযোজ্য।
-- type: percent_discount | flat_discount | cashback | buy_x_get_y | free_gift
--   percent_discount: value = শতকরা % (1-99), RP থেকে ছাড়।
--   flat_discount:    value = টাকা ছাড় (RP থেকে কমে)।
--   cashback:         value = টাকা ফেরত (RP বদলায় না, শুধু দেখায়)।
--   buy_x_get_y:      buy_qty কিনলে get_qty ফ্রি (value ব্যবহার হয় না)।
--   free_gift:        value ব্যবহার হয় না, note-এ উপহারের নাম।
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
  -- percent হলে 1-99, তারিখ ঠিক থাকতে হবে।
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

-- ---------- Retailer view: active offers, DP-সংক্রান্ত কিছু নেই ----------
-- অফারে DP থাকে না, তবু রিটেইলার সরাসরি টেবিল পড়বে না —
-- তারা এই ভিউ পড়বে (মালিক / ম্যানেজার টেবিল পড়ে)।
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
-- Row Level Security
-- ============================================================
alter table public.offers enable row level security;

-- Retailer: শুধু চলমান (active) অফার পড়তে পারে — ভিউ দিয়ে।
-- টেবিলে সরাসরি SELECT নেই, তাই বন্ধ হয়ে যাওয়া অফার তারা দেখে না।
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

grant select on public.retailer_offers to authenticated;
