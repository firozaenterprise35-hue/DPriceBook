-- ============================================================
-- Firoza PriceBook — Migration 007: Full Audit Log
-- (লগইন, ডিলিট, Export, ব্যাকআপ/Restore, রোল বদল, কার্যকর
-- তারিখে চালু — price_history + import_logs-এর বাইরে যা যা
-- হয়, সব এখানে জমা হয়)
-- Run AFTER supabase/schema.sql, in Supabase Dashboard > SQL Editor.
-- schema.sql-এও একই টেবিল আছে, তাই schema.sql নতুন করে
-- চালালে এই migration আর আলাদা করে চালাতে হবে না।
-- ============================================================

-- ---------- audit_logs ----------
-- action: login | logout | signup | role_change | model_add |
--   model_edit | model_delete | model_restore | model_permanent_delete |
--   bulk_edit | import | export | backup | restore | scheduled_apply |
--   scheduled_cancel | offer_add | offer_edit | offer_delete |
--   pin_change | push_token
-- entity_type: model | user | file | offer | scheduled_price | backup | -
-- details: jsonb — যেমন {"old_rp": 20500, "new_rp": 21000}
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
-- Row Level Security
-- owner: সব দেখে। manager: নিজের + দাম-সংক্রান্ত (model/import/
-- export/scheduled/offer) দেখে। retailer: কিছু দেখে না।
-- Insert: সাইন ইন করা যেকোনো ব্যবহারকারী নিজের নামে লিখতে পারে
-- (অ্যাপের AuditService সবসময় নিজের user_id দিয়ে লেখে)।
-- ============================================================
alter table public.audit_logs enable row level security;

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
