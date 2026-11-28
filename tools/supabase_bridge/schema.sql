-- Flow Mode Supabase Cloud Inbox Schema
-- Run this script in the Supabase SQL Editor for your project.

create extension if not exists pgcrypto;

create table if not exists public.incoming_tasks (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(trim(title)) > 0),
  description text,
  priority text not null default 'medium' check (priority in ('high', 'medium', 'low')),
  category_id text,
  due_date text check (due_date is null or due_date ~ '^\d{4}-\d{2}-\d{2}$'),
  scheduled_time integer check (scheduled_time is null or (scheduled_time >= 0 and scheduled_time < 1440)),
  estimated_minutes integer check (estimated_minutes is null or estimated_minutes > 0),
  synced boolean not null default false,
  created_at timestamptz not null default now()
);

create index if not exists idx_incoming_tasks_unsynced
  on public.incoming_tasks (synced, created_at)
  where synced = false;

alter table public.incoming_tasks enable row level security;

-- Single-user mobile bridge policies:
-- Allows the webhook server (service_role or anon key) to insert incoming tasks
-- and allows Flow Mode's Flutter client (anon key) to read unsynced tasks and
-- mark them synced = true.
drop policy if exists "Allow bridge read unsynced tasks" on public.incoming_tasks;
create policy "Allow bridge read unsynced tasks"
  on public.incoming_tasks
  for select
  to anon, authenticated
  using (true);

drop policy if exists "Allow bridge insert incoming tasks" on public.incoming_tasks;
create policy "Allow bridge insert incoming tasks"
  on public.incoming_tasks
  for insert
  to anon, authenticated
  with check (length(trim(title)) > 0);

drop policy if exists "Allow bridge mark tasks synced" on public.incoming_tasks;
create policy "Allow bridge mark tasks synced"
  on public.incoming_tasks
  for update
  to anon, authenticated
  using (true)
  with check (true);
