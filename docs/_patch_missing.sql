-- 补建缺失的 4 张表（v6 schema），仅执行 if not exists 部分
create table if not exists public.life_schedule_runtime (
  user_id text not null,
  scene_id text not null,
  character_id text not null,
  schedule_version text not null default '',
  state_version bigint not null default 0,
  activity text not null default '',
  location_id text not null default '',
  player_activity text not null default '',
  player_location_id text not null default '',
  player_location_name text not null default '',
  location_name text not null default '',
  next_transition_at timestamptz,
  next_run_at timestamptz,
  last_status text not null default 'unknown',
  last_error text,
  updated_at timestamptz not null default now(),
  primary key (user_id, scene_id, character_id)
);
create index if not exists life_schedule_runtime_updated_idx
  on public.life_schedule_runtime (user_id, updated_at desc);
alter table public.life_schedule_runtime add column if not exists schedule_version text not null default '';
alter table public.life_schedule_runtime add column if not exists player_activity text not null default '';
alter table public.life_schedule_runtime add column if not exists player_location_id text not null default '';
alter table public.life_schedule_runtime add column if not exists player_location_name text not null default '';

-- One current diagnostic per cloud scheduler failure. Resolved rows are retained
-- for inspection and overwritten on the next failure instead of growing forever.
create table if not exists public.life_schedule_diagnostics (
  id text primary key,
  user_id text not null,
  severity text not null default 'error',
  code text not null,
  detail text not null,
  repair_hint text not null default '',
  updated_at timestamptz not null default now(),
  resolved_at timestamptz
);
alter table public.life_schedule_diagnostics add column if not exists trace_id text not null default '';
create index if not exists life_schedule_diagnostics_user_idx
  on public.life_schedule_diagnostics (user_id, updated_at desc);

-- Append-only lifecycle events make a single job traceable from schedule evaluation
-- through generation, outbox persistence, notification delivery and final result.
create table if not exists public.life_schedule_diagnostic_events (
  id text primary key,
  trace_id text not null,
  user_id text not null,
  stage text not null,
  severity text not null default 'info',
  code text not null,
  detail text not null default '',
  actor_id text,
  session_id text,
  job_id text,
  created_at timestamptz not null default now()
);
create index if not exists life_schedule_diagnostic_events_user_trace_idx
  on public.life_schedule_diagnostic_events (user_id, trace_id, created_at desc);
create index if not exists life_schedule_diagnostic_events_user_time_idx
  on public.life_schedule_diagnostic_events (user_id, created_at desc);

-- v2 的 push_screen_sessions 是按时间切分的第二套聊天记录，还会持久化原始截图。
-- 屏幕速聊现在只是小手机唯一聊天窗口的远程入口，因此升级时移除这份临时缓存。
drop table if exists public.push_screen_sessions;

create table if not exists public.push_screen_threads (
  user_id text not null,
  character_id text not null,
  session_id text not null,
  pending_turns jsonb not null default '[]'::jsonb,
  next_sequence integer not null default 0,
  lock_token text,
  lock_expires_at timestamptz,
  usage_day date not null default ((now() at time zone 'utc')::date),
  usage_count integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, character_id),
  constraint push_screen_threads_pending_array check (jsonb_typeof(pending_turns) = 'array')
);

-- 原子取得每个角色的生成锁并扣减日额度。不同悬浮球请求不会同时覆盖上下文。