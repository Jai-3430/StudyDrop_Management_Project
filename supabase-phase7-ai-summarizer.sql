-- StudyDrop Phase 7: AI Summarizer usage protection.
-- Run once in Supabase Dashboard -> SQL Editor.
-- This migration does not read or modify documents, Storage objects, or user profiles.

create table if not exists public.ai_summary_usage (
  user_id uuid primary key references auth.users(id) on delete cascade,
  window_started_at timestamptz not null default now(),
  request_count integer not null default 0 check (request_count >= 0)
);

alter table public.ai_summary_usage enable row level security;
revoke all on table public.ai_summary_usage from public, anon, authenticated;

create or replace function public.consume_ai_summary_quota()
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  current_user_id uuid := auth.uid();
  current_count integer;
begin
  if current_user_id is null then
    return false;
  end if;

  insert into public.ai_summary_usage (user_id, window_started_at, request_count)
  values (current_user_id, now(), 1)
  on conflict (user_id) do update
    set request_count = case
      when public.ai_summary_usage.window_started_at <= now() - interval '1 hour' then 1
      else public.ai_summary_usage.request_count + 1
    end,
    window_started_at = case
      when public.ai_summary_usage.window_started_at <= now() - interval '1 hour' then now()
      else public.ai_summary_usage.window_started_at
    end
  returning request_count into current_count;

  return current_count <= 10;
end;
$$;

revoke all on function public.consume_ai_summary_quota() from public, anon;
grant execute on function public.consume_ai_summary_quota() to authenticated;
