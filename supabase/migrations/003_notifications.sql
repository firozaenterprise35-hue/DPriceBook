-- ============================================================
-- Firoza PriceBook — Migration 003: Notifications
-- (দাম বদলের খবর — রিটেইলারকে RP/MRP শুধু, DP কখনো নয়)
-- Run AFTER supabase/schema.sql, in Supabase Dashboard > SQL Editor.
-- schema.sql-এও একই টেবিল আছে, তাই schema.sql নতুন করে চালালে
-- এই migration আর আলাদা করে চালাতে হবে না।
-- FCM (Firebase Cloud Messaging) এখানে নেই — push নোটিফিকেশন
-- পরে Firebase থেকে যোগ করতে হবে (README দেখুন)। এই টেবিল
-- অ্যাপের ভেতরের নোটিফিকেশন + লোকাল নোটিফিকেশনের জন্য।
-- ============================================================

-- ---------- notifications ----------
create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  -- NULL user_id = broadcast to a role (see role_target).
  user_id uuid references auth.users (id) on delete cascade,
  -- 'owner' | 'manager' | 'retailer' | 'all'
  role_target text not null default 'all'
    check (role_target in ('owner', 'manager', 'retailer', 'all')),
  title text not null default '',
  body text not null default '',
  model_id uuid references public.models (id) on delete set null,
  -- 'price_change' | 'scheduled_applied' | 'backup' | 'import'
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

-- ============================================================
-- Row Level Security
-- ============================================================
alter table public.notifications enable row level security;

-- Read: own rows, plus broadcast rows for my role, plus 'all'.
-- Owner sees everything (including manager-targeted rows).
drop policy if exists "notifications select own or role" on public.notifications;
create policy "notifications select own or role" on public.notifications
  for select to authenticated
  using (
    user_id = auth.uid()
    or role_target = 'all'
    or role_target = public.app_role()
    or public.is_owner()
  );

-- Insert: owner/manager only (the app creates these after a price
-- change, bulk edit, import, scheduled apply, or backup).
drop policy if exists "notifications insert staff" on public.notifications;
create policy "notifications insert staff" on public.notifications
  for insert to authenticated
  with check (public.is_manager_or_owner());

-- Update (mark read): only my own rows, or broadcast rows for my role.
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

-- Delete: owner only (old notifications are kept; the app never
-- deletes them, it only marks them read).
drop policy if exists "notifications delete owner only" on public.notifications;
create policy "notifications delete owner only" on public.notifications
  for delete to authenticated using (public.is_owner());
