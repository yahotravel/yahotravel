-- =====================================================================
-- 플랜 참가자별 보기 권한
--   - 고객: 본인이 참가한 플랜만 (plan_members.email = 로그인한 계정의 인증된 이메일)
--           원가 · 명단 · TC 전용 연락처 · 내부 확인사항은 받지 않는다 (get_my_plans 가 걸러서 준다)
--   - TC  : 배정된 플랜만 (기존 can_see_plan 그대로) — 고객 명단도 배정된 플랜만 내려받을 수 있다
--   - 현장 서류 (itinerary.docs): 세관 · 입국 안내문, 초청장, 전자항공권 등
--       audience 'all' = 고객 · TC 모두, 'tc' = TC · 관리자만
--       파일은 plan-files 버킷 <plan_id>/field/<all|tc>/파일 에 둔다
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. 고객 명단에 로그인 이메일
-- ---------------------------------------------------------------------
alter table public.plan_members
  add column if not exists email text check (email is null or (char_length(email) <= 120 and email = lower(email)));

create index if not exists plan_members_email_idx on public.plan_members (email) where email is not null;

comment on column public.plan_members.email is '고객 로그인 이메일 (소문자). 이 이메일로 인증된 계정은 이 플랜의 고객 화면을 본다.';

-- ---------------------------------------------------------------------
-- 2. 권한 도우미
-- ---------------------------------------------------------------------
-- 로그인한 계정의 인증된 이메일 (인증 전이면 null)
create or replace function private.my_verified_email()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select lower(u.email) from auth.users u
   where u.id = auth.uid() and u.email_confirmed_at is not null
$$;

-- 이 플랜의 참가 고객인가
create or replace function private.is_plan_member(p_plan uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.plan_members m
     where m.plan_id = p_plan
       and m.email is not null
       and m.email = private.my_verified_email()
  )
$$;

grant execute on function private.my_verified_email(), private.is_plan_member(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 3. 고객용 플랜 자료 (공유 링크와 같은 범위 + 고객용 현장 서류)
-- ---------------------------------------------------------------------
create or replace function private.customer_plan_json(p public.plans)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', p.id,
    'code', p.code,
    'title', p.title,
    'group_name', p.group_name,
    'start_date', p.start_date,
    'end_date', p.end_date,
    'pax', p.pax,
    'status', p.status,
    'color', p.color,
    'pref_codes', p.pref_codes,
    'muni_codes', p.muni_codes,
    'itinerary', jsonb_build_object(
      'dates',      p.itinerary -> 'dates',
      'dateLabels', p.itinerary -> 'dateLabels',
      'dayPalette', p.itinerary -> 'dayPalette',
      'places',     p.itinerary -> 'places',
      'areas',      p.itinerary -> 'areas',
      'bbox',       p.itinerary -> 'bbox',
      'roads',      p.itinerary -> 'roads',
      'days',       p.itinerary -> 'days',
      'flights',    p.itinerary -> 'flights',
      'meeting',    p.itinerary -> 'meeting',
      'insurance',  p.itinerary -> 'insurance',
      'appeal',     p.itinerary -> 'appeal',
      'handout',    p.itinerary -> 'handout',
      'promo',      p.itinerary -> 'promo',
      'proofs',     p.itinerary -> 'proofs',
      'items',      coalesce((select jsonb_agg(it) from jsonb_array_elements(p.itinerary -> 'items') it
                              where coalesce(it ->> 'kind', '') not in ('task')), '[]'::jsonb),
      'contacts',   coalesce((select jsonb_agg(c) from jsonb_array_elements(p.itinerary -> 'contacts') c
                              where not coalesce((c ->> 'tc')::boolean, false)), '[]'::jsonb),
      'docs',       coalesce((select jsonb_agg(d) from jsonb_array_elements(p.itinerary -> 'docs') d
                              where coalesce(d ->> 'audience', 'tc') = 'all'), '[]'::jsonb)
    )
  )
$$;

revoke all on function private.customer_plan_json(public.plans) from public, anon, authenticated;

-- 로그인한 고객이 참가한 플랜 목록 (취소된 플랜 제외)
create or replace function public.get_my_plans()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(private.customer_plan_json(p) order by p.start_date desc), '[]'::jsonb)
    from public.plans p
   where p.status <> 'cancelled'
     and private.is_plan_member(p.id)
$$;

revoke all on function public.get_my_plans() from public, anon;
grant execute on function public.get_my_plans() to authenticated;

-- ---------------------------------------------------------------------
-- 4. 파일 읽기: <plan_id>/field/all/… · <plan_id>/promo/… 는 고객 · TC, <plan_id>/field/tc/… 는 TC,
--    <plan_id>/proof/… (세금계산서 등 증빙) 는 이 플랜 참가 고객 · TC
--    (올리기 · 지우기는 기존 정책대로 관리자만)
-- ---------------------------------------------------------------------
create or replace function private.can_read_plan_file(p_name text)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_parts text[] := string_to_array(p_name, '/');
  v_plan  uuid;
begin
  if private.is_office() then
    return true;
  end if;
  if array_length(v_parts, 1) < 3 or v_parts[2] not in ('field', 'proof', 'promo') then
    return false;
  end if;
  if v_parts[2] = 'field' and (array_length(v_parts, 1) < 4 or v_parts[3] not in ('all', 'tc')) then
    return false;
  end if;
  if v_parts[1] !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    return false;
  end if;
  v_plan := v_parts[1]::uuid;
  if v_parts[2] = 'field' and v_parts[3] = 'tc' then
    return private.can_see_plan(v_plan);
  end if;
  return private.can_see_plan(v_plan) or private.is_plan_member(v_plan);
end;
$$;

grant execute on function private.can_read_plan_file(text) to authenticated;

drop policy if exists plan_files_select on storage.objects;
create policy plan_files_select on storage.objects for select to authenticated
  using (bucket_id = 'plan-files' and private.can_read_plan_file(name));

-- ---------------------------------------------------------------------
-- 5. 공유 링크에도 고객 안내문(A4 설명회 자료, itinerary.handout) · 홍보물 목록(itinerary.promo)을 함께 준다
--    (증빙 서류 itinerary.proofs 는 공유 링크에 주지 않는다 — 로그인한 참가 고객만)
-- ---------------------------------------------------------------------
create or replace function public.get_shared_plan(p_token text)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'code', p.code,
    'title', p.title,
    'group_name', p.group_name,
    'start_date', p.start_date,
    'end_date', p.end_date,
    'pax', p.pax,
    'color', p.color,
    'pref_codes', p.pref_codes,
    'itinerary', jsonb_build_object(
      'dates',      p.itinerary -> 'dates',
      'dateLabels', p.itinerary -> 'dateLabels',
      'dayPalette', p.itinerary -> 'dayPalette',
      'places',     p.itinerary -> 'places',
      'areas',      p.itinerary -> 'areas',
      'days',       p.itinerary -> 'days',
      'flights',    p.itinerary -> 'flights',
      'meeting',    p.itinerary -> 'meeting',
      'insurance',  p.itinerary -> 'insurance',
      'appeal',     p.itinerary -> 'appeal',
      'handout',    p.itinerary -> 'handout',
      'promo',      p.itinerary -> 'promo',
      'items',      coalesce((select jsonb_agg(it) from jsonb_array_elements(p.itinerary -> 'items') it
                              where coalesce(it ->> 'kind', '') not in ('task')), '[]'::jsonb),
      'contacts',   coalesce((select jsonb_agg(c) from jsonb_array_elements(p.itinerary -> 'contacts') c
                              where not coalesce((c ->> 'tc')::boolean, false)), '[]'::jsonb)
    )
  )
  from public.plans p
  where p.share_enabled
    and p.status <> 'cancelled'
    and char_length(p_token) >= 32
    and p.share_token = p_token
$$;
