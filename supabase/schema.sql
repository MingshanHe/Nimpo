-- Nimpo 同步服务器的数据库结构。
-- 用法：Supabase 项目 → SQL Editor → 新建查询 → 粘贴整个文件 → Run。可以重复运行。
--
-- 设计：
--   * 每条学习记录一行：(user_id, kind, id) 唯一，json 是记录本身。
--   * 合并规则在服务器上执行（和 App 里的规则一致）：
--       - 追加类（log 作答记录 / session 学习记录 / placement 定位结果）：只插入，已存在就不改；
--       - 其他（card / report / chat / note / setting）：version 新的才覆盖（最后写入为准）。
--   * 每次写入都拿一个新的 seq，设备按 seq 增量拉取（pull: seq > 上次的游标）。
--   * 行级安全：每个人只能读写自己的行。

-- ---------------------------------------------------------------------------
-- 学习记录
-- ---------------------------------------------------------------------------

create sequence if not exists public.records_seq;

create table if not exists public.records (
    user_id        uuid             not null default auth.uid() references auth.users (id) on delete cascade,
    kind           text             not null check (kind in ('card', 'log', 'session', 'placement', 'report', 'chat', 'note', 'setting')),
    id             text             not null,
    json           text             not null,
    version        double precision not null default 0,
    deleted        boolean          not null default false,
    device_id      text,
    seq            bigint           not null default nextval('public.records_seq'),
    server_updated timestamptz      not null default now(),
    primary key (user_id, kind, id)
);

create index if not exists records_user_seq on public.records (user_id, seq);

-- 合并规则：BEFORE INSERT / UPDATE 触发器。
-- PostgREST 的 upsert（on_conflict=user_id,kind,id + merge-duplicates）会变成 INSERT ... ON CONFLICT DO UPDATE，
-- 冲突时走 UPDATE 分支；这里返回 null 就是“这一行不改”。
create or replace function public.records_merge()
returns trigger
language plpgsql
as $$
begin
    if tg_op = 'UPDATE' then
        -- 不允许把行改到别人名下
        new.user_id := old.user_id;
        -- 追加类：已经有了就不改
        if old.kind in ('log', 'session', 'placement') then
            return null;
        end if;
        -- 其他：旧版本不能覆盖新版本
        if new.version < old.version then
            return null;
        end if;
        -- 内容完全一样就不必再发给其他设备
        if new.json = old.json and new.deleted = old.deleted and new.version = old.version then
            return null;
        end if;
    end if;
    new.seq := nextval('public.records_seq');
    new.server_updated := now();
    return new;
end;
$$;

drop trigger if exists records_merge on public.records;
create trigger records_merge
    before insert or update on public.records
    for each row execute function public.records_merge();

alter table public.records enable row level security;

drop policy if exists "records_select_own" on public.records;
create policy "records_select_own" on public.records
    for select to authenticated using (user_id = auth.uid());

drop policy if exists "records_insert_own" on public.records;
create policy "records_insert_own" on public.records
    for insert to authenticated with check (user_id = auth.uid());

drop policy if exists "records_update_own" on public.records;
create policy "records_update_own" on public.records
    for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

-- 不开放 delete：删除是“软删除”（deleted = true 的新版本），这样其他设备也能收到。

revoke all on public.records from anon;
grant select, insert, update on public.records to authenticated;
grant usage, select on sequence public.records_seq to authenticated;

-- ---------------------------------------------------------------------------
-- 设备（设置页里的“已登录的设备”）
-- ---------------------------------------------------------------------------

create table if not exists public.devices (
    user_id   uuid        not null default auth.uid() references auth.users (id) on delete cascade,
    device_id text        not null,
    name      text        not null default '',
    platform  text        not null default '',
    last_sync timestamptz not null default now(),
    primary key (user_id, device_id)
);

alter table public.devices enable row level security;

drop policy if exists "devices_select_own" on public.devices;
create policy "devices_select_own" on public.devices
    for select to authenticated using (user_id = auth.uid());

drop policy if exists "devices_insert_own" on public.devices;
create policy "devices_insert_own" on public.devices
    for insert to authenticated with check (user_id = auth.uid());

drop policy if exists "devices_update_own" on public.devices;
create policy "devices_update_own" on public.devices
    for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists "devices_delete_own" on public.devices;
create policy "devices_delete_own" on public.devices
    for delete to authenticated using (user_id = auth.uid());

revoke all on public.devices from anon;
grant select, insert, update, delete on public.devices to authenticated;

-- ---------------------------------------------------------------------------
-- 删除账号：删掉自己的记录、设备和登录账号。App 设置页 → 数据 → 删除账号。
-- ---------------------------------------------------------------------------

create or replace function public.delete_my_account()
returns void
language plpgsql
security definer
set search_path = public, auth
as $$
declare
    uid uuid := auth.uid();
begin
    if uid is null then
        raise exception 'not signed in';
    end if;
    delete from public.records where user_id = uid;
    delete from public.devices where user_id = uid;
    delete from auth.users where id = uid;
end;
$$;

revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;
