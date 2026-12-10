-- 露營分工 第一版：資料表、權限、函式
-- 貼到 Supabase → SQL Editor 執行一次即可（只新增 camp_ 開頭的表，不會動到其他資料）

create table if not exists camp_profiles (
  id uuid primary key references auth.users on delete cascade,
  name text not null,
  created_at timestamptz default now()
);

create table if not exists camp_trips (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  start_date date,
  end_date date,
  location text,
  join_code text unique not null default substr(md5(random()::text), 1, 6),
  owner uuid not null references auth.users on delete cascade,
  created_at timestamptz default now()
);

create table if not exists camp_members (
  trip_id uuid references camp_trips on delete cascade,
  user_id uuid references auth.users on delete cascade,
  joined_at timestamptz default now(),
  primary key (trip_id, user_id)
);

create table if not exists camp_items (
  id uuid primary key default gen_random_uuid(),
  trip_id uuid not null references camp_trips on delete cascade,
  category text not null default '其他',
  name text not null,
  qty text,
  where_to_buy text,
  link text,
  price integer,
  note text,
  assignee uuid references auth.users on delete set null,
  status text not null default 'open' check (status in ('open','claimed','bought','packed')),
  created_by uuid default auth.uid() references auth.users on delete set null,
  created_at timestamptz default now()
);
create index if not exists camp_items_trip_idx on camp_items (trip_id);

-- 是否為這個團的成員（security definer 避免 RLS 遞迴）
create or replace function camp_is_member(t uuid) returns boolean
language sql security definer stable set search_path = public as $$
  select exists (select 1 from camp_members where trip_id = t and user_id = auth.uid());
$$;

-- 建立露營團，同時把自己加為成員
create or replace function camp_create_trip(p_name text, p_start date, p_end date, p_location text)
returns camp_trips language plpgsql security definer set search_path = public as $$
declare t camp_trips;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  insert into camp_trips (name, start_date, end_date, location, owner)
  values (p_name, p_start, p_end, p_location, auth.uid()) returning * into t;
  insert into camp_members (trip_id, user_id) values (t.id, auth.uid());
  return t;
end $$;

-- 用邀請碼加入
create or replace function camp_join(p_code text) returns uuid
language plpgsql security definer set search_path = public as $$
declare tid uuid;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  select id into tid from camp_trips where join_code = lower(trim(p_code));
  if tid is null then raise exception 'code not found'; end if;
  insert into camp_members (trip_id, user_id) values (tid, auth.uid()) on conflict do nothing;
  return tid;
end $$;

revoke execute on function camp_is_member(uuid), camp_create_trip(text,date,date,text), camp_join(text) from public, anon;
grant execute on function camp_is_member(uuid), camp_create_trip(text,date,date,text), camp_join(text) to authenticated;

grant select, insert, update, delete on camp_profiles, camp_trips, camp_members, camp_items to authenticated;

alter table camp_profiles enable row level security;
alter table camp_trips enable row level security;
alter table camp_members enable row level security;
alter table camp_items enable row level security;

create policy "camp profiles readable" on camp_profiles for select to authenticated using (true);
create policy "camp profile insert own" on camp_profiles for insert to authenticated with check (id = auth.uid());
create policy "camp profile update own" on camp_profiles for update to authenticated using (id = auth.uid());

create policy "camp trips members read" on camp_trips for select to authenticated using (camp_is_member(id));
create policy "camp trips owner update" on camp_trips for update to authenticated using (owner = auth.uid());
create policy "camp trips owner delete" on camp_trips for delete to authenticated using (owner = auth.uid());

create policy "camp members read" on camp_members for select to authenticated using (camp_is_member(trip_id));
create policy "camp members leave" on camp_members for delete to authenticated using (user_id = auth.uid());

create policy "camp items members all" on camp_items for all to authenticated
  using (camp_is_member(trip_id)) with check (camp_is_member(trip_id));

-- 即時同步：別人改了清單，你的畫面會自動更新
alter publication supabase_realtime add table camp_items;

-- ===== v2：個人行李、分帳 =====
create table if not exists camp_personal (
  id uuid primary key default gen_random_uuid(),
  trip_id uuid not null references camp_trips on delete cascade,
  user_id uuid not null default auth.uid() references auth.users on delete cascade,
  name text not null,
  done boolean not null default false,
  created_at timestamptz default now()
);
create index if not exists camp_personal_trip_user_idx on camp_personal (trip_id, user_id);

create table if not exists camp_expenses (
  id uuid primary key default gen_random_uuid(),
  trip_id uuid not null references camp_trips on delete cascade,
  payer uuid not null references auth.users on delete cascade,
  title text not null,
  amount integer not null check (amount > 0),
  split_among uuid[] not null check (cardinality(split_among) > 0),
  kind text not null default 'expense' check (kind in ('expense','settle')),  -- settle = 還款紀錄
  item_id uuid unique references camp_items on delete set null,
  created_by uuid default auth.uid() references auth.users on delete set null,
  created_at timestamptz default now()
);
create index if not exists camp_expenses_trip_idx on camp_expenses (trip_id);

grant select, insert, update, delete on camp_personal, camp_expenses to authenticated;
alter table camp_personal enable row level security;
alter table camp_expenses enable row level security;

create policy "camp personal own" on camp_personal for all to authenticated
  using (user_id = auth.uid() and camp_is_member(trip_id))
  with check (user_id = auth.uid() and camp_is_member(trip_id));
create policy "camp expenses members all" on camp_expenses for all to authenticated
  using (camp_is_member(trip_id)) with check (camp_is_member(trip_id));

alter publication supabase_realtime add table camp_expenses;

-- ===== v3：每人都帶 =====
alter table camp_items add column if not exists mode text not null default 'one' check (mode in ('one','each'));

create table if not exists camp_each_done (
  item_id uuid not null references camp_items on delete cascade,
  user_id uuid not null default auth.uid() references auth.users on delete cascade,
  trip_id uuid not null references camp_trips on delete cascade,
  created_at timestamptz default now(),
  primary key (item_id, user_id)
);
create index if not exists camp_each_done_trip_idx on camp_each_done (trip_id);

grant select, insert, delete on camp_each_done to authenticated;
alter table camp_each_done enable row level security;
create policy "camp each read" on camp_each_done for select to authenticated using (camp_is_member(trip_id));
create policy "camp each insert own" on camp_each_done for insert to authenticated
  with check (user_id = auth.uid() and camp_is_member(trip_id)
    and exists (select 1 from camp_items i where i.id = item_id and i.trip_id = camp_each_done.trip_id));
create policy "camp each delete own" on camp_each_done for delete to authenticated using (user_id = auth.uid());

alter publication supabase_realtime add table camp_each_done;

-- ===== v4：指定誰要帶、成員即時同步 =====
alter table camp_items add column if not exists bringers uuid[];  -- null = 全員（含之後加入的人）
alter publication supabase_realtime add table camp_members;

-- ===== v5：營地資訊、出發路線 =====
alter table camp_trips
  add column if not exists address text,
  add column if not exists site_no text,
  add column if not exists checkin text,
  add column if not exists checkout text,
  add column if not exists phone text,
  add column if not exists info_note text,
  add column if not exists stops jsonb not null default '[]'::jsonb;  -- [{name, q}] q = 導航用地址
drop policy if exists "camp trips owner update" on camp_trips;
create policy "camp trips members update" on camp_trips for update to authenticated
  using (camp_is_member(id)) with check (camp_is_member(id));
alter publication supabase_realtime add table camp_trips;

-- ===== v6：個人頭像 =====
alter table camp_profiles add column if not exists avatar_url text;
-- 公開的圖片空間：大家都看得到頭像；每個人只能動自己資料夾（user id）裡的檔案
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('camp-avatars', 'camp-avatars', true, 1048576, array['image/jpeg','image/png','image/webp'])
on conflict (id) do nothing;
create policy "camp avatars read own" on storage.objects for select to authenticated
  using (bucket_id = 'camp-avatars' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "camp avatars insert own" on storage.objects for insert to authenticated
  with check (bucket_id = 'camp-avatars' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "camp avatars update own" on storage.objects for update to authenticated
  using (bucket_id = 'camp-avatars' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "camp avatars delete own" on storage.objects for delete to authenticated
  using (bucket_id = 'camp-avatars' and (storage.foldername(name))[1] = auth.uid()::text);

-- ===== v7：成員不能更改團主 =====
-- RLS 只管哪幾列，不管欄位；所以只開放可編輯的欄位，owner、join_code、id、created_at 都不能改
-- 以後 camp_trips 新增可編輯的欄位時，要在這裡補 grant update (欄位)
revoke update on camp_trips from authenticated;
grant update (name, start_date, end_date, location, address, site_no, checkin, checkout, phone, info_note, stops)
  on camp_trips to authenticated;

-- ===== v8：個人資料只給同團的人看、收回多餘權限 =====
-- 我和這個人是否同團（security definer：避免查成員表時又觸發 RLS）
create or replace function camp_shares_trip(u uuid) returns boolean
language sql security definer stable set search_path = public as $$
  select exists (
    select 1 from camp_members a join camp_members b on b.trip_id = a.trip_id
    where a.user_id = auth.uid() and b.user_id = u);
$$;
revoke execute on function camp_shares_trip(uuid) from public, anon;
grant execute on function camp_shares_trip(uuid) to authenticated;

-- 問題 1：只有自己和同團的人看得到
drop policy if exists "camp profiles readable" on camp_profiles;
drop policy if exists "camp profiles read same trip" on camp_profiles;
create policy "camp profiles read same trip" on camp_profiles for select to authenticated
  using (id = auth.uid() or camp_shares_trip(id));

-- 問題 2：沒登入的人全部收回；登入的人收回用不到的
revoke all on camp_profiles, camp_trips, camp_members, camp_items, camp_personal, camp_expenses, camp_each_done from anon;
revoke truncate, references, trigger on camp_profiles, camp_trips, camp_members, camp_items, camp_personal, camp_expenses, camp_each_done from authenticated;

-- 問題 3：補上 with check
drop policy if exists "camp profile update own" on camp_profiles;
create policy "camp profile update own" on camp_profiles for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());
