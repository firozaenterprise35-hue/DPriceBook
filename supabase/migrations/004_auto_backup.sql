-- ============================================================
-- Firoza PriceBook — Migration 004: Auto Backup
-- (অটো ব্যাকআপ সেটিংস + ব্যাকআপ লগ)
-- Run AFTER supabase/schema.sql, in Supabase Dashboard > SQL Editor.
-- schema.sql-এও একই টেবিল/কলাম আছে, তাই schema.sql নতুন করে
-- চালালে এই migration আর আলাদা করে চালাতে হবে না।
-- ============================================================

-- ---------- Auto-backup settings on profiles ----------
-- frequency: 'daily' | 'weekly' | 'off' (default 'weekly').
alter table public.profiles
  add column if not exists auto_backup_frequency text not null default 'weekly'
    check (auto_backup_frequency in ('daily', 'weekly', 'off'));
alter table public.profiles
  add column if not exists last_auto_backup_at timestamptz;

-- ---------- backup_logs ----------
create table if not exists public.backup_logs (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references auth.users (id) on delete set null,
  -- 'manual' | 'auto'
  backup_type text not null default 'manual'
    check (backup_type in ('manual', 'auto')),
  file_name text not null default '',
  storage_path text default '',
  model_count int not null default 0,
  size_bytes int not null default 0,
  -- 'success' | 'failed'
  status text not null default 'success'
    check (status in ('success', 'failed')),
  error text default '',
  created_at timestamptz not null default now()
);
create index if not exists backup_logs_created_idx
  on public.backup_logs (created_at desc);

-- ============================================================
-- Row Level Security (owner / manager only — retailers never
-- see backup files or logs)
-- ============================================================
alter table public.backup_logs enable row level security;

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

-- ============================================================
-- Supabase Storage bucket: pricebook-backups (PRIVATE)
-- ------------------------------------------------------------
-- IMPORTANT: a bucket is created in the Supabase Dashboard, NOT by
-- this SQL file alone. Do this after running this migration:
--
--   Dashboard > Storage > New bucket
--     Name: pricebook-backups
--     Public: OFF (private)
--
-- Then run the policy SQL below (in SQL Editor) so only
-- owner/manager can upload/read backup files, and retailers
-- get nothing:
--
--   -- Allow owner/manager to upload backup files
--   create policy "backups upload staff"
--     on storage.objects for insert to authenticated
--     with check (
--       bucket_id = 'pricebook-backups'
--       and public.is_manager_or_owner()
--     );
--   -- Allow owner/manager to read backup files
--   create policy "backups read staff"
--     on storage.objects for select to authenticated
--     using (
--       bucket_id = 'pricebook-backups'
--       and public.is_manager_or_owner()
--     );
--   -- Allow owner/manager to delete old backup files (keep last 5)
--   create policy "backups delete staff"
--     on storage.objects for delete to authenticated
--     using (
--       bucket_id = 'pricebook-backups'
--       and public.is_manager_or_owner()
--     );
--
-- If the bucket does not exist yet, the app still works: the auto
-- backup saves a local JSON copy, writes a backup_logs row with
-- status 'failed' + error 'বাকেট পাওয়া যায়নি', and notifies
-- owner/manager — no data is ever deleted by a failed backup.
-- ============================================================
