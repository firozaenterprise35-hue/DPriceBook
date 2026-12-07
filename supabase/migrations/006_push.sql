-- ============================================================
-- Firoza PriceBook — Migration 006: FCM Push Tokens
-- (FCM push-এর জন্য প্রতিটা ডিভাইসের token সংরক্ষণ)
-- Run AFTER supabase/schema.sql, in Supabase Dashboard > SQL Editor.
-- schema.sql-এও একই টেবিল আছে, তাই schema.sql নতুন করে
-- চালালে এই migration আর আলাদা করে চালাতে হবে না।
--
-- IMPORTANT: এই migration-এ শুধু token টেবিল তৈরি হয়।
-- আসল push পাঠায় supabase/functions/send-price-notification/
-- Edge Function — সেটা deploy করতে হবে, আর Firebase-এর
-- service-account key `FCM_SERVICE_ACCOUNT` secret হিসেবে
-- বসাতে হবে (README-এর "FCM push" অংশ দেখুন)। এই SQL-এ
-- কোনো Firebase key নেই, থাকবেও না।
-- ============================================================

-- ---------- push_tokens ----------
-- এক ব্যবহারকারীর একাধিক ডিভাইস থাকতে পারে — তাই (user_id, token)
-- একসাথে unique। token বদলালে অ্যাপ upsert করে।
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

-- ---------- updated_at trigger (schema.sql-এর ফাংশন ব্যবহার করে) ----------
drop trigger if exists push_tokens_updated_at on public.push_tokens;
create trigger push_tokens_updated_at
  before update on public.push_tokens
  for each row execute function public.set_updated_at();

-- ============================================================
-- Row Level Security — নিজের token ছাড়া কেউ কিছু দেখে না
-- ============================================================
alter table public.push_tokens enable row level security;

drop policy if exists "push_tokens own only" on public.push_tokens;
create policy "push_tokens own only" on public.push_tokens
  for all to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());
