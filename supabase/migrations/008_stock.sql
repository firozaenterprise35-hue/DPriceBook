-- ============================================================
-- Firoza PriceBook — Migration 008: Troyee Stock Link
-- (স্টক / গুদাম হিসাব)
-- Run AFTER supabase/schema.sql, in Supabase Dashboard > SQL Editor.
-- schema.sql-এও একই টেবিল আছে, তাই schema.sql নতুন করে
-- চালালে এই migration আর আলাদা করে চালাতে হবে না.
--
-- সৎ কথা: Troyee Enterprise-এর কোনো public API নেই, তাই "লাইভ
-- সিঙ্ক" সম্ভব নয়। লিংক মানে ফাইল Import: Troyee থেকে
-- Stock Summary (Closing) রিপোর্ট .xlsx / CSV হিসেবে নিয়ে
-- অ্যাপে Import করা হয়; নাম + ভ্যারিয়েন্ট মিলিয়ে PriceBook-এর
-- মডেলের সঙ্গে মেলানো হয়। Troyee-র আসল ফাইল .xls (পুরনো
-- ফরম্যাট) — Flutter-এর excel প্যাকেজ .xls পড়তে পারে না, তাই
-- .xls ফাইল Excel-এ খুলে .xlsx হিসেবে Save করে নিতে হয়
-- (অ্যাপে .xls বেছে নিলে এই বার্তাই দেখাবে)।
-- ============================================================

-- ---------- stock_items ----------
-- One row per model + location. Qty is the Closing stock on hand.
-- low_threshold: এই সংখ্যার নিচে গেলে "কম স্টক" ব্যাজ দেখায়
-- (ডিফল্ট 5, মডেলপ্রতি বদলানো যায়)।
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

-- ---------- stock_history ----------
-- Every stock change: qty_before -> qty_after, with a reason.
-- reason: purchase | sale | return | adjustment | import | delivery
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

-- ---------- updated_at trigger ----------
drop trigger if exists stock_items_updated_at on public.stock_items;
create trigger stock_items_updated_at
  before update on public.stock_items
  for each row execute function public.set_updated_at();

-- ============================================================
-- Row Level Security
-- Stock contains DP value (qty x DP), so retailers get NO access
-- at all — no select, no view. Owner / manager only.
-- ============================================================
alter table public.stock_items enable row level security;
alter table public.stock_history enable row level security;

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

-- ============================================================
-- Audit log: let managers SEE the new Phase 3 actions too.
-- (The manager policy in migration 007 lists actions explicitly,
-- so the new actions are added here.)
-- ============================================================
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
