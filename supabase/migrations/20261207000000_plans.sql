-- =====================================================================
-- 플랜(= 패키지 = 여행상품 1건) 관리
--   plans               : 일정 · 장소 · 항공 · 연락처 · 고객 안내문 (관리자 · 배정된 TC)
--   plan_finance        : 판매가 · 원가 · 환율 (관리자만)
--   plan_assignments    : 플랜별 TC 배정
--   plan_members        : 참가 고객 (관리자 · 배정된 TC) — 이름 · 연락처 · 객실 · 식이
--   plan_member_secrets : 여권번호 · 만료일 (관리자만, TC에게 보이지 않음)
--   plan_payments       : 고객 입금 · 영수증 발행 기록 (관리자만)
--   plan_documents      : 견적서 · 계약서 · 명단 · 정산서 · 영수증 · 인보이스 발행 기록 (관리자만)
--   get_shared_plan()   : 고객 공유 링크(토큰)로 고객용 정보만 돌려준다 (로그인 없음)
-- 여기서 "관리자"는 staff_role 의 admin 과 staff 를 함께 뜻한다.
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

create type public.plan_status as enum ('draft', 'confirmed', 'done', 'cancelled');
create type public.plan_doc_kind as enum (
  'quote',          -- 견적서
  'contract',       -- 여행계약서 · 확정서
  'roster_air',     -- 항공 명단
  'roster_ins',     -- 보험 명단
  'rooming',        -- 호텔 객실 배정표
  'settlement',     -- 정산서
  'receipt',        -- 영수증
  'invoice'         -- 현지 업체 인보이스
);

-- ---------------------------------------------------------------------
-- 1. 플랜
-- ---------------------------------------------------------------------
create table public.plans (
  id            uuid primary key default gen_random_uuid(),
  code          text not null unique check (char_length(code) between 1 and 40),
  title         text not null check (char_length(title) between 1 and 120),
  group_name    text check (char_length(group_name) <= 120),
  start_date    date not null,
  end_date      date not null,
  pax           smallint not null default 0 check (pax between 0 and 500),
  status        public.plan_status not null default 'draft',
  color         smallint not null default 1 check (color between 1 and 5),
  pref_codes    text[] not null default '{}',     -- 방문 도도부현 코드 (예: {01})
  muni_codes    text[] not null default '{}',     -- 방문 시정촌 코드 (예: {01230,01584})
  itinerary     jsonb not null default '{}'::jsonb,
  share_token   text not null unique default encode(extensions.gen_random_bytes(18), 'hex'),
  share_enabled boolean not null default false,
  created_by    uuid references auth.users (id) on delete set null default auth.uid(),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  check (end_date >= start_date)
);
create index plans_start_idx on public.plans (start_date desc);
comment on table public.plans is '플랜(패키지) 1건. itinerary 에는 개인정보를 넣지 않는다 (고객 명단은 plan_members).';

create table public.plan_finance (
  plan_id          uuid primary key references public.plans (id) on delete cascade,
  fx               numeric(8, 3) not null default 9.0,      -- 원 / 1엔
  price_per_person integer not null default 0 check (price_per_person >= 0),
  items            jsonb not null default '[]'::jsonb,      -- 원가 항목 (견적 · 실제 · 업체 · 인보이스)
  updated_at       timestamptz not null default now()
);

create table public.plan_assignments (
  plan_id   uuid not null references public.plans (id) on delete cascade,
  staff_id  uuid not null references public.staff_profiles (id) on delete cascade,
  primary key (plan_id, staff_id)
);

create table public.plan_members (
  id                uuid primary key default gen_random_uuid(),
  plan_id           uuid not null references public.plans (id) on delete cascade,
  seq               smallint not null default 0,
  name_ko           text not null check (char_length(name_ko) between 1 and 50),
  name_en           text check (char_length(name_en) <= 80),          -- 여권 영문 표기
  gender            text check (gender in ('M', 'F')),
  birth_date        date,
  phone             text check (char_length(phone) <= 30),
  emergency_contact text check (char_length(emergency_contact) <= 80), -- 국내 비상연락 (이름 · 관계 · 번호)
  room_label        text check (char_length(room_label) <= 40),        -- 객실 묶음 (예: A, B ...)
  diet_note         text check (char_length(diet_note) <= 200),        -- 알레르기 · 식이
  note              text check (char_length(note) <= 500),
  is_leader         boolean not null default false,                    -- 단체 대표 (총무)
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now()
);
create index plan_members_plan_idx on public.plan_members (plan_id, seq);

create table public.plan_member_secrets (
  member_id        uuid primary key references public.plan_members (id) on delete cascade,
  passport_no      text check (char_length(passport_no) <= 20),
  passport_expiry  date,
  updated_at       timestamptz not null default now()
);

create table public.plan_payments (
  id          uuid primary key default gen_random_uuid(),
  plan_id     uuid not null references public.plans (id) on delete cascade,
  member_id   uuid references public.plan_members (id) on delete set null,
  payer       text not null check (char_length(payer) between 1 and 80),
  amount      integer not null check (amount <> 0),           -- 환불은 음수
  paid_on     date not null default current_date,
  method      text not null default '계좌이체' check (char_length(method) <= 20),
  receipt_no  text unique check (char_length(receipt_no) <= 30),
  note        text check (char_length(note) <= 200),
  created_at  timestamptz not null default now()
);
create index plan_payments_plan_idx on public.plan_payments (plan_id, paid_on);

create table public.plan_documents (
  id         uuid primary key default gen_random_uuid(),
  plan_id    uuid not null references public.plans (id) on delete cascade,
  kind       public.plan_doc_kind not null,
  doc_no     text not null unique check (char_length(doc_no) <= 30),
  issued_on  date not null default current_date,
  title      text check (char_length(title) <= 120),
  payload    jsonb not null default '{}'::jsonb,   -- 발행 당시 숫자 · 문구 스냅숏
  file_path  text check (char_length(file_path) <= 300),  -- storage plan-files 경로 (인보이스 증빙 등)
  created_by uuid references auth.users (id) on delete set null default auth.uid(),
  created_at timestamptz not null default now()
);
create index plan_documents_plan_idx on public.plan_documents (plan_id, kind, issued_on);

-- ---------------------------------------------------------------------
-- 2. updated_at 자동 갱신
-- ---------------------------------------------------------------------
create function private.touch_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

create trigger plans_touch            before update on public.plans               for each row execute function private.touch_updated_at();
create trigger plan_finance_touch     before update on public.plan_finance        for each row execute function private.touch_updated_at();
create trigger plan_members_touch     before update on public.plan_members        for each row execute function private.touch_updated_at();
create trigger plan_member_sec_touch  before update on public.plan_member_secrets for each row execute function private.touch_updated_at();

-- ---------------------------------------------------------------------
-- 3. 권한 도우미
-- ---------------------------------------------------------------------
create function private.is_office()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(private.current_staff_role() in ('admin', 'staff'), false)
$$;

-- 이 플랜을 볼 수 있는가: 관리자 전체, TC 는 배정된 플랜만
create function private.can_see_plan(p_plan uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.is_office()
      or (private.current_staff_role() = 'tc'
          and exists (select 1 from public.plan_assignments a where a.plan_id = p_plan and a.staff_id = auth.uid()))
$$;

grant execute on function private.is_office(), private.can_see_plan(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 4. RLS
-- ---------------------------------------------------------------------
alter table public.plans               enable row level security;
alter table public.plan_finance        enable row level security;
alter table public.plan_assignments    enable row level security;
alter table public.plan_members        enable row level security;
alter table public.plan_member_secrets enable row level security;
alter table public.plan_payments       enable row level security;
alter table public.plan_documents      enable row level security;

revoke all on public.plans, public.plan_finance, public.plan_assignments, public.plan_members,
              public.plan_member_secrets, public.plan_payments, public.plan_documents from anon, authenticated;

grant select, insert, update, delete on public.plans, public.plan_finance, public.plan_assignments, public.plan_members,
              public.plan_member_secrets, public.plan_payments, public.plan_documents to authenticated;

-- 플랜: 보기 = 관리자 · 배정 TC, 쓰기 = 관리자, 삭제 = admin
create policy plans_select on public.plans for select to authenticated using (private.can_see_plan(id));
create policy plans_insert on public.plans for insert to authenticated with check (private.is_office());
create policy plans_update on public.plans for update to authenticated using (private.is_office()) with check (private.is_office());
create policy plans_delete on public.plans for delete to authenticated using (private.current_staff_role() = 'admin');

-- 비용 · 여권 · 입금 · 서류: 관리자만
create policy plan_finance_all on public.plan_finance        for all to authenticated using (private.is_office()) with check (private.is_office());
create policy plan_member_sec_all on public.plan_member_secrets for all to authenticated using (private.is_office()) with check (private.is_office());
create policy plan_payments_all on public.plan_payments      for all to authenticated using (private.is_office()) with check (private.is_office());
create policy plan_documents_all on public.plan_documents    for all to authenticated using (private.is_office()) with check (private.is_office());

-- TC 배정: 관리자 전체, TC 는 자기 배정만 보기
create policy plan_assign_select on public.plan_assignments for select to authenticated
  using (private.is_office() or staff_id = auth.uid());
create policy plan_assign_write on public.plan_assignments for all to authenticated
  using (private.is_office()) with check (private.is_office());

-- 고객 명단: 보기 = 관리자 · 배정 TC, 쓰기 = 관리자
create policy plan_members_select on public.plan_members for select to authenticated using (private.can_see_plan(plan_id));
create policy plan_members_insert on public.plan_members for insert to authenticated with check (private.is_office());
create policy plan_members_update on public.plan_members for update to authenticated using (private.is_office()) with check (private.is_office());
create policy plan_members_delete on public.plan_members for delete to authenticated using (private.is_office());

-- ---------------------------------------------------------------------
-- 5. 고객 공유 링크: 토큰이 맞고 공유가 켜진 플랜의 고객용 정보만
--    원가 · 명단 · TC 전용 연락처 · 내부 확인사항은 돌려주지 않는다.
-- ---------------------------------------------------------------------
create function public.get_shared_plan(p_token text)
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

revoke all on function public.get_shared_plan(text) from public;
grant execute on function public.get_shared_plan(text) to anon, authenticated;

-- 공유 링크 새로 만들기 (예전 링크는 바로 못 쓰게 됨)
create function public.rotate_plan_share_token(p_plan uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_token text;
begin
  if not private.is_office() then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  update public.plans
     set share_token = encode(extensions.gen_random_bytes(18), 'hex')
   where id = p_plan
   returning share_token into v_token;
  return v_token;
end;
$$;

revoke all on function public.rotate_plan_share_token(uuid) from public;
grant execute on function public.rotate_plan_share_token(uuid) to authenticated;

-- 직원 목록에서 TC 배정 대상 고르기 (관리자만 전체가 보임 — staff_profiles 정책 그대로)

-- ---------------------------------------------------------------------
-- 6. 증빙 파일 (인보이스 · 영수증 스캔) — 비공개 버킷, 관리자만
-- ---------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('plan-files', 'plan-files', false, 10485760,
        array['application/pdf', 'image/jpeg', 'image/png', 'image/webp', 'image/heic'])
on conflict (id) do nothing;

create policy plan_files_select on storage.objects for select to authenticated
  using (bucket_id = 'plan-files' and private.is_office());
create policy plan_files_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'plan-files' and private.is_office());
create policy plan_files_delete on storage.objects for delete to authenticated
  using (bucket_id = 'plan-files' and private.is_office());
