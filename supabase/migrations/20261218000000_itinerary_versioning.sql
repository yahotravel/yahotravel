-- =====================================================================
-- 일정 항목 고정 번호 · 일정 판 번호 · 일정 변경 이력 · 직원용 읽기 주소
--   다른 시스템(plans.iseohyun.com)이 플랜의 일정을 복사해 가고, 원본이 바뀌면 바뀐 것만 더 가져가게 준비한다.
--   (설계: 「일정 통합 설계안」 16-3의 1 · 2 · 3 · 5. 사용자 결정 2026-12-18 — 번호는 플랜 안 일련번호,
--    판 번호 · 이력은 일정 범위만, 이력은 플랜이 있는 동안 모두, 읽기 주소는 플랜 · 직원마다 하나)
--
--   일정 범위 = itinerary 의 dates · dateLabels · items · places · days · flights · meeting   (private.itin_schedule)
--     서류 체크(kit) · 현장 서류(docs) · 홍보물 · 증빙 · 안내문 · 상품 소개 · 연락처 · 확인 사항 · 지도 칸은 들지 않는다.
--
--   1. 일정 항목 고정 번호: itinerary.items[] 마다 "id": 플랜 안 일련번호(1, 2, 3 …).
--      - 번호가 없는 항목은 저장할 때(트리거) 붙인다. 한 번 붙은 번호는 바뀌지 않고, 지운 번호는 다시 쓰지 않는다(plans.itin_next_id).
--      - 같은 번호가 둘 이상이면(일정을 복사해 붙임) 예전 그 번호의 내용과 같은 쪽이 번호를 지키고(없으면 앞의 것) 나머지는 새 번호.
--      - 번호가 빠진 항목이 이번에 쓰이지 않은 예전 항목과 내용이 똑같으면 그 번호를 되찾는다(글상자에서 번호 줄을 실수로 지운 경우).
--      - 번호는 1 이상의 정수다. "12" 처럼 숫자 글자는 12 로 고쳐 두고, 그 밖의 값은 없는 것으로 보고 새 번호를 붙인다.
--   2. 일정 판 번호: plans.itin_version — 일정 범위가 바뀔 때만 1씩 오른다(결제 · 명단 · 서류 체크를 고쳐도 그대로).
--      plans.itin_changed_at = 일정 범위가 마지막으로 바뀐 때. 두 칸 · itin_next_id 는 트리거만 정한다(보낸 값은 무시).
--   3. 변경 이력: 일정 범위가 바뀔 때마다 트리거가 plan_itin_history 에 이전 · 이후(일정 범위 통째) · 고친 사람 · 때 · 근거를 남긴다.
--      화면 · 스크립트 · SQL 어느 길로 고쳐도 남는다. 근거는 저장할 때 plans.itin_note 에 함께 적으면 트리거가 이력으로 옮기고
--      비운다(itin_note 는 늘 비어 보인다). 이력은 플랜이 있는 동안 모두 두고, 플랜을 지우면 함께 지워진다.
--   4. 직원용 읽기 주소: plan_staff_links — 플랜 · 직원마다 하나. 관리자 화면에서 만들고 끊는다(issue_staff_link · revoke_staff_link).
--      get_staff_plan(토큰) 은 일정 범위 전체(내부 일정 task 포함)와 판 번호를 준다. 그 플랜에 배정된(plan_assignments)
--      활동 중인 직원의 끊지 않은 주소만 읽히고, 아니면 null 이다. 개인정보는 없다(일정 칸 규칙, 대표자 이름 leader_name 은 주지 않음).
--      주소: https://<프로젝트>.supabase.co/rest/v1/rpc/get_staff_plan?p_token=<토큰>&apikey=<publishable 키>   (GET 으로 바로 JSON)
--            &p_since=<가진 판 번호> 를 붙이면, 판이 그대로일 때 { version, changed_at, unchanged: true } 만 준다.
--
-- 처음 적용할 때 모든 플랜의 일정 항목에 번호를 붙이므로 모든 플랜의 updated_at 이 한 번 바뀐다
--   (그때 관리자 화면을 열어 두고 있던 사람은 새로 고친 뒤 저장해야 한다 — 저장 충돌 검사가 막아 준다).
-- 다시 실행해도 안전하다(if not exists · or replace). 이미 붙은 번호는 바뀌지 않는다.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. 플랜 칸
-- ---------------------------------------------------------------------
alter table public.plans
  add column if not exists itin_version    integer not null default 1,
  add column if not exists itin_next_id    integer not null default 1,
  add column if not exists itin_changed_at timestamptz,
  add column if not exists itin_note       text;

comment on column public.plans.itin_version    is '일정 판 번호. 일정 범위(private.itin_schedule)가 바뀔 때만 1씩 오른다 — 트리거만 정한다';
comment on column public.plans.itin_next_id    is '다음에 붙일 일정 항목 번호(itinerary.items[].id). 줄지 않는다 — 지운 번호를 다시 쓰지 않으려고. 트리거만 정한다';
comment on column public.plans.itin_changed_at is '일정 범위가 마지막으로 바뀐 때 — 트리거만 정한다';
comment on column public.plans.itin_note       is '이번 일정 저장의 근거(선택, 500자까지). 저장할 때 함께 적으면 트리거가 일정 변경 이력으로 옮기고 비운다';

-- ---------------------------------------------------------------------
-- 2. 일정 도우미
-- ---------------------------------------------------------------------
-- 일정 범위: 판 번호 · 이력 · 직원용 읽기 주소가 보는 칸. 없는 칸은 빼고 모은다
create or replace function private.itin_schedule(p jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select coalesce(jsonb_object_agg(k, p -> k), '{}'::jsonb)
    from unnest(array['dates', 'dateLabels', 'items', 'places', 'days', 'flights', 'meeting']) k
   where jsonb_typeof(p) = 'object' and p ? k
$$;

-- 일정 항목 번호 읽기: 1 이상의 정수(숫자 또는 숫자 글자)만 번호로 본다
create or replace function private.itin_item_id(p jsonb)
returns integer
language sql
immutable
set search_path = ''
as $$
  select case
    when jsonb_typeof(p) = 'number' and p::text ~ '^[1-9][0-9]{0,8}$' then p::text::integer
    when jsonb_typeof(p) = 'string' and (p #>> '{}') ~ '^[1-9][0-9]{0,8}$' then (p #>> '{}')::integer
  end
$$;

-- 일정 항목에 번호 붙이기 (머리글의 1번 규칙). p_new · p_old 는 itinerary 통째, p_next 는 다음에 붙일 번호.
-- items: 번호를 붙인 항목 배열(순서 그대로, { } 가 아닌 항목은 그대로 둔다) — p_new 에 items 배열이 없으면 null
-- next_id: 다음에 붙일 번호(줄지 않는다)
create or replace function private.itin_with_ids(p_new jsonb, p_old jsonb, p_next integer, out items jsonb, out next_id integer)
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_new   jsonb := case when jsonb_typeof(p_new -> 'items') = 'array' then p_new -> 'items' end;
  v_old   jsonb := case when jsonb_typeof(p_old -> 'items') = 'array' then p_old -> 'items' end;
  n       integer;
  e       jsonb;
  v_id    integer;
  raw     integer[];   -- 새 항목에 적힌 번호 (자리마다, 없으면 null)
  ids     integer[];   -- 정해진 번호 (자리마다)
  old_ids integer[] := '{}';
  old_bod jsonb[]   := '{}';   -- 예전 항목 내용(번호 뺀 것), old_ids 와 같은 순서
  pos     integer[];
  keeper  integer;
  k       integer;
begin
  next_id := greatest(coalesce(p_next, 1), 1);
  items := null;
  if v_new is null then
    return;
  end if;
  n := jsonb_array_length(v_new);
  raw := array_fill(null::integer, array[n]);
  ids := array_fill(null::integer, array[n]);

  -- 예전 항목: 번호 → 내용. 같은 번호가 둘이면 앞의 것
  if v_old is not null then
    for e in select x from jsonb_array_elements(v_old) x loop
      if jsonb_typeof(e) = 'object' then
        v_id := private.itin_item_id(e -> 'id');
        if v_id is not null and array_position(old_ids, v_id) is null then
          old_ids := old_ids || v_id;
          old_bod := old_bod || (e - 'id');
          next_id := greatest(next_id, v_id + 1);
        end if;
      end if;
    end loop;
  end if;

  -- 새 항목에 적힌 번호
  for i in 1 .. n loop
    e := v_new -> (i - 1);
    if jsonb_typeof(e) = 'object' then
      raw[i] := private.itin_item_id(e -> 'id');
      if raw[i] is not null then
        next_id := greatest(next_id, raw[i] + 1);
      end if;
    end if;
  end loop;

  -- 적힌 번호는 번호마다 한 항목만 지킨다: 예전 그 번호의 내용과 같은 항목, 없으면 앞의 항목
  for i in 1 .. n loop
    v_id := raw[i];
    continue when v_id is null or array_position(ids, v_id) is not null;
    select array_agg(s order by s) into pos from generate_subscripts(raw, 1) as s where raw[s] = v_id;
    keeper := pos[1];
    k := array_position(old_ids, v_id);
    if array_length(pos, 1) > 1 and k is not null then
      for q in 1 .. array_length(pos, 1) loop
        if (v_new -> (pos[q] - 1)) - 'id' = old_bod[k] then
          keeper := pos[q];
          exit;
        end if;
      end loop;
    end if;
    ids[keeper] := v_id;
  end loop;

  -- 번호가 없거나 겹쳐서 못 지킨 항목: 이번에 쓰이지 않은 예전 항목과 내용이 똑같으면 그 번호, 아니면 새 번호
  for i in 1 .. n loop
    e := v_new -> (i - 1);
    continue when jsonb_typeof(e) <> 'object' or ids[i] is not null;
    for m in 1 .. coalesce(array_length(old_ids, 1), 0) loop
      if array_position(ids, old_ids[m]) is null and old_bod[m] = e - 'id' then
        ids[i] := old_ids[m];
        exit;
      end if;
    end loop;
    if ids[i] is null then
      ids[i] := next_id;
      next_id := next_id + 1;
    end if;
  end loop;

  select coalesce(jsonb_agg(case when jsonb_typeof(x.e) = 'object' then x.e || jsonb_build_object('id', ids[x.o::integer]) else x.e end
                            order by x.o), '[]'::jsonb)
    into items
    from jsonb_array_elements(v_new) with ordinality as x(e, o);
end;
$$;

revoke all on function private.itin_schedule(jsonb), private.itin_item_id(jsonb), private.itin_with_ids(jsonb, jsonb, integer)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 3. 지금 있는 플랜의 일정 항목에 번호 붙이기 (번호가 빠진 항목이 있는 플랜만)
--    itin_changed_at 은 알 수 없어 마지막으로 고친 때(updated_at)로 둔다
-- ---------------------------------------------------------------------
update public.plans p
   set (itinerary, itin_next_id) = (
         select case when x.items is null then p.itinerary else jsonb_set(p.itinerary, '{items}', x.items) end, x.next_id
           from private.itin_with_ids(p.itinerary, null, p.itin_next_id) x),
       itin_changed_at = coalesce(p.itin_changed_at, p.updated_at)
 where p.itin_changed_at is null
    or exists (select 1
                 from jsonb_array_elements(case when jsonb_typeof(p.itinerary -> 'items') = 'array' then p.itinerary -> 'items' else '[]'::jsonb end) it
                where jsonb_typeof(it) = 'object' and private.itin_item_id(it -> 'id') is null);

alter table public.plans
  alter column itin_changed_at set default now(),
  alter column itin_changed_at set not null;

-- ---------------------------------------------------------------------
-- 4. 일정 변경 이력 (관리자만 읽는다. 쓰는 것은 트리거뿐)
-- ---------------------------------------------------------------------
create table if not exists public.plan_itin_history (
  id           bigint generated always as identity primary key,
  plan_id      uuid not null references public.plans (id) on delete cascade,
  version      integer not null,                      -- 이 변경으로 된 판 번호
  before       jsonb not null,                        -- 바뀌기 전 일정 범위 통째
  after        jsonb not null,                        -- 바뀐 뒤 일정 범위 통째
  note         text check (char_length(note) <= 500), -- 근거(적었으면)
  changed_by   uuid references auth.users (id) on delete set null,
  changed_name text,                                  -- 고친 때의 직원 이름 (계정이 없어져도 남게)
  changed_via  text not null,                         -- authenticated = 화면 로그인, service_role = 서버 작업, sql = SQL 직접
  changed_at   timestamptz not null default now(),
  unique (plan_id, version)
);
comment on table public.plan_itin_history is '플랜 일정(일정 범위)이 바뀔 때마다 트리거가 남기는 이력. 플랜이 있는 동안 모두 둔다(플랜을 지우면 함께 지워짐)';

alter table public.plan_itin_history enable row level security;
revoke all on public.plan_itin_history from anon, authenticated;
grant select on public.plan_itin_history to authenticated;
-- Supabase 기본 권한이 새 시퀀스에도 anon · authenticated 사용 권한을 주므로 거둔다 (문의 번호 시퀀스와 같게)
revoke all on sequence public.plan_itin_history_id_seq from anon, authenticated;
drop policy if exists plan_itin_history_select on public.plan_itin_history;
create policy plan_itin_history_select on public.plan_itin_history
  for select to authenticated using (private.is_office());

-- ---------------------------------------------------------------------
-- 5. 트리거: 번호 붙이기 · 판 번호 · 이력
-- ---------------------------------------------------------------------
create or replace function private.plans_itin_track()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  r        record;
  v_old    jsonb;
  v_before jsonb;
  v_after  jsonb;
  v_uid    uuid;
  v_claims jsonb;
begin
  if tg_op = 'INSERT' then
    new.itin_version := 1;
    new.itin_changed_at := now();
    new.itin_next_id := 1;
    v_old := null;
  else
    new.itin_version := old.itin_version;
    new.itin_changed_at := old.itin_changed_at;
    new.itin_next_id := old.itin_next_id;
    v_old := old.itinerary;
  end if;

  if tg_op = 'INSERT' or new.itinerary is distinct from v_old then
    select * into r from private.itin_with_ids(new.itinerary, v_old, new.itin_next_id);
    if r.items is not null then
      new.itinerary := jsonb_set(new.itinerary, '{items}', r.items);
    end if;
    new.itin_next_id := r.next_id;

    if tg_op = 'UPDATE' then
      v_before := private.itin_schedule(v_old);
      v_after := private.itin_schedule(new.itinerary);
      if v_before is distinct from v_after then
        v_uid := auth.uid();
        v_claims := nullif(current_setting('request.jwt.claims', true), '')::jsonb;
        new.itin_version := old.itin_version + 1;
        new.itin_changed_at := now();
        insert into public.plan_itin_history (plan_id, version, before, after, note, changed_by, changed_name, changed_via)
        values (new.id, new.itin_version, v_before, v_after,
                left(nullif(btrim(new.itin_note), ''), 500),
                v_uid,
                (select s.display_name from public.staff_profiles s where s.id = v_uid),
                coalesce(v_claims ->> 'role', 'sql'));
      end if;
    end if;
  end if;

  new.itin_note := null;
  return new;
end;
$$;

revoke all on function private.plans_itin_track() from public, anon, authenticated;

drop trigger if exists plans_itin_track on public.plans;
create trigger plans_itin_track
  before insert or update on public.plans
  for each row execute function private.plans_itin_track();

-- ---------------------------------------------------------------------
-- 6. 직원용 읽기 주소 (플랜 · 직원마다 하나)
-- ---------------------------------------------------------------------
create table if not exists public.plan_staff_links (
  id          uuid primary key default gen_random_uuid(),
  plan_id     uuid not null references public.plans (id) on delete cascade,
  staff_id    uuid not null references public.staff_profiles (id) on delete cascade,
  token       text not null unique default encode(extensions.gen_random_bytes(18), 'hex'),
  created_by  uuid references auth.users (id) on delete set null default auth.uid(),
  created_at  timestamptz not null default now(),
  revoked_at  timestamptz,                             -- 끊은 때 (끊은 주소는 되살리지 않는다 — 새로 만든다)
  revoked_by  uuid references auth.users (id) on delete set null
);
create unique index if not exists plan_staff_links_live_idx on public.plan_staff_links (plan_id, staff_id) where revoked_at is null;
comment on table public.plan_staff_links is '직원용 읽기 주소(get_staff_plan 토큰). 플랜 · 직원마다 살아 있는 주소는 하나. 관리자가 만들고 끊는다';

alter table public.plan_staff_links enable row level security;
revoke all on public.plan_staff_links from anon, authenticated;
grant select on public.plan_staff_links to authenticated;
drop policy if exists plan_staff_links_select on public.plan_staff_links;
create policy plan_staff_links_select on public.plan_staff_links
  for select to authenticated using (private.is_office());

-- 주소 만들기: 그 플랜에 배정된 활동 중인 직원만. 이미 살아 있는 주소가 있으면 그것을 돌려준다
create or replace function public.issue_staff_link(p_plan uuid, p_staff uuid)
returns public.plan_staff_links
language plpgsql
security definer
set search_path = ''
as $$
declare
  v public.plan_staff_links;
begin
  if not private.is_office() then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if not exists (select 1
                   from public.plan_assignments a
                   join public.staff_profiles s on s.id = a.staff_id
                  where a.plan_id = p_plan and a.staff_id = p_staff and s.is_active) then
    raise exception '이 플랜에 배정된 직원이 아닙니다' using errcode = '22023';
  end if;
  insert into public.plan_staff_links (plan_id, staff_id, created_by)
  values (p_plan, p_staff, auth.uid())
  on conflict (plan_id, staff_id) where revoked_at is null do nothing;
  select * into v from public.plan_staff_links l
   where l.plan_id = p_plan and l.staff_id = p_staff and l.revoked_at is null;
  return v;
end;
$$;

-- 주소 끊기: 끊은 주소는 바로 읽히지 않는다. 끊었으면 true (이미 끊겼거나 없으면 false)
create or replace function public.revoke_staff_link(p_link uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.is_office() then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  update public.plan_staff_links
     set revoked_at = now(), revoked_by = auth.uid()
   where id = p_link and revoked_at is null;
  return found;
end;
$$;

revoke all on function public.issue_staff_link(uuid, uuid), public.revoke_staff_link(uuid) from public, anon;
grant execute on function public.issue_staff_link(uuid, uuid), public.revoke_staff_link(uuid) to authenticated;

-- 직원용 읽기: 로그인 없이 토큰으로. 일정 범위 전체(내부 일정 포함) · 판 번호. 읽을 수 없으면 null
--   p_since: 가진 판 번호. 판이 그대로면 { version, changed_at, unchanged: true } 만 준다
create or replace function public.get_staff_plan(p_token text, p_since integer default null)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when p_since is not null and p_since = p.itin_version then
      jsonb_build_object('version', p.itin_version, 'changed_at', p.itin_changed_at, 'unchanged', true)
    else
      jsonb_build_object(
        'source', 'admin.yahotravel.co.kr',
        'id', p.id,
        'code', p.code,
        'title', p.title,
        'group_name', p.group_name,
        'start_date', p.start_date,
        'end_date', p.end_date,
        'pax', p.pax,
        'status', p.status,
        'version', p.itin_version,
        'changed_at', p.itin_changed_at,
        'itinerary', private.itin_schedule(p.itinerary))
    end
  from public.plan_staff_links l
  join public.plans p on p.id = l.plan_id
  join public.staff_profiles s on s.id = l.staff_id and s.is_active
  join public.plan_assignments a on a.plan_id = l.plan_id and a.staff_id = l.staff_id
 where char_length(p_token) >= 32
   and l.token = p_token
   and l.revoked_at is null
$$;

revoke all on function public.get_staff_plan(text, integer) from public;
grant execute on function public.get_staff_plan(text, integer) to anon, authenticated;
