-- =====================================================================
-- 야호트래블 1단계: 상담 문의(견적 신청) DB 저장
-- 설계 문서: docs/admin/01-inquiry-db.md
--
-- 원칙
--  - 공개 사이트(anon)는 테이블에 직접 접근하지 못한다.
--    오직 public.submit_inquiry() 함수로만 문의를 "넣을" 수 있고, 읽을 수는 없다.
--  - 직원(staff_profiles에 등록되고 is_active인 로그인 사용자)만 문의를 조회한다.
--  - 상태 변경·담당자 배정 이력은 트리거가 inquiry_events에 자동 기록한다.
-- =====================================================================

create schema if not exists private;

-- ---------------------------------------------------------------------
-- 1. 열거형
-- ---------------------------------------------------------------------
create type public.staff_role as enum ('owner', 'manager', 'scheduler');

create type public.inquiry_status as enum (
  'new',         -- 신규 접수
  'contacted',   -- 고객과 연락됨
  'quoted',      -- 견적 발송
  'contracted',  -- 계약 확정
  'closed',      -- 종결(미계약)
  'cancelled'    -- 고객 취소
);

create type public.inquiry_purpose as enum (
  'private_family', 'corporate_incentive', 'golf_hotspring', 'other'
);

-- ---------------------------------------------------------------------
-- 2. 직원 프로필 (Supabase Auth 사용자와 1:1)
-- ---------------------------------------------------------------------
create table public.staff_profiles (
  id           uuid primary key references auth.users (id) on delete cascade,
  display_name text not null check (char_length(display_name) between 1 and 50),
  role         public.staff_role not null default 'manager',
  is_active    boolean not null default true,
  created_at   timestamptz not null default now()
);

comment on table public.staff_profiles is '야호트래블 직원. 여기에 등록된 활성 사용자만 관리자 기능 사용 가능.';

-- 현재 로그인 사용자의 직원 역할 (직원이 아니면 null)
create function private.current_staff_role()
returns public.staff_role
language sql
stable
security definer
set search_path = ''
as $$
  select sp.role
  from public.staff_profiles sp
  where sp.id = auth.uid() and sp.is_active
$$;

grant usage on schema private to authenticated;
grant execute on function private.current_staff_role() to authenticated;

-- ---------------------------------------------------------------------
-- 3. 문의
-- ---------------------------------------------------------------------
create sequence public.inquiry_no_seq;

create table public.inquiries (
  id                     uuid primary key default gen_random_uuid(),
  inquiry_no             text not null unique,            -- 고객 안내용 접수번호 (예: Y261206-0001)
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now(),

  -- 업무 처리
  status                 public.inquiry_status not null default 'new',
  assigned_to            uuid references public.staff_profiles (id) on delete set null,

  -- 고객 입력값 (InquiryForm과 1:1)
  customer_name          text not null check (char_length(customer_name) between 1 and 100),
  phone                  text check (phone ~ '^[0-9-]{9,13}$'),
  email                  text check (char_length(email) <= 254 and email ~* '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'),
  purpose                public.inquiry_purpose not null,
  region                 text not null check (region in ('fukuoka', 'matsuyama', 'honshu', 'sapporo', 'okinawa', 'custom')),
  departure_date         date not null,
  duration               text not null check (char_length(duration) <= 20),
  adult_count            integer not null check (adult_count between 1 and 100),
  child_count            integer not null default 0 check (child_count between 0 and 50),
  budget                 text check (char_length(budget) <= 100),
  custom_requests        text check (char_length(custom_requests) <= 5000),
  tour_ref               text check (char_length(tour_ref) <= 200),  -- 상품 상세에서 넘어온 코스명

  -- 개인정보 동의 증적
  privacy_agreed_at      timestamptz not null,
  privacy_policy_version text not null,

  -- 유입 정보
  source                 text not null default 'web',
  page_url               text check (char_length(page_url) <= 500),
  referrer               text check (char_length(referrer) <= 500),
  user_agent             text check (char_length(user_agent) <= 500),

  -- 보존기한: 미계약 1년, 계약 확정 시 5년으로 자동 연장 (트리거)
  retain_until           date not null default (current_date + 365),

  constraint inquiries_contact_required check (phone is not null or email is not null)
);

create index inquiries_status_created_idx on public.inquiries (status, created_at desc);
create index inquiries_departure_idx      on public.inquiries (departure_date);
create index inquiries_assigned_idx       on public.inquiries (assigned_to);
create index inquiries_phone_idx          on public.inquiries (phone);
create index inquiries_email_idx          on public.inquiries (email);

-- ---------------------------------------------------------------------
-- 4. 처리 이력
-- ---------------------------------------------------------------------
create table public.inquiry_events (
  id          bigint generated always as identity primary key,
  inquiry_id  uuid not null references public.inquiries (id) on delete cascade,
  actor_id    uuid references public.staff_profiles (id) on delete set null,  -- null = 시스템/고객
  event_type  text not null check (event_type in ('created', 'status_changed', 'assigned', 'note')),
  from_status public.inquiry_status,
  to_status   public.inquiry_status,
  note        text check (char_length(note) <= 5000),
  created_at  timestamptz not null default now()
);

create index inquiry_events_inquiry_idx on public.inquiry_events (inquiry_id, created_at);

-- ---------------------------------------------------------------------
-- 5. 트리거: updated_at, 보존기한 연장, 이력 자동 기록
-- ---------------------------------------------------------------------
create function private.inquiries_before_update()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  if new.status = 'contracted' and old.status is distinct from 'contracted' then
    new.retain_until := greatest(new.retain_until, current_date + 365 * 5);
  end if;
  return new;
end
$$;

create trigger inquiries_before_update
  before update on public.inquiries
  for each row execute function private.inquiries_before_update();

create function private.inquiries_after_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status is distinct from old.status then
    insert into public.inquiry_events (inquiry_id, actor_id, event_type, from_status, to_status)
    values (new.id, auth.uid(), 'status_changed', old.status, new.status);
  end if;
  if new.assigned_to is distinct from old.assigned_to then
    insert into public.inquiry_events (inquiry_id, actor_id, event_type, note)
    values (new.id, auth.uid(), 'assigned', new.assigned_to::text);
  end if;
  return null;
end
$$;

create trigger inquiries_after_update
  after update on public.inquiries
  for each row execute function private.inquiries_after_update();

-- ---------------------------------------------------------------------
-- 6. 공개 사이트용 접수 함수 (anon이 호출할 수 있는 유일한 진입점)
-- ---------------------------------------------------------------------
create function public.submit_inquiry(payload jsonb)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_phone  text := nullif(btrim(payload ->> 'phone'), '');
  v_email  text := nullif(lower(btrim(payload ->> 'email')), '');
  v_no     text;
  v_id     uuid;
begin
  -- 봇 차단용 숨김 필드: 사람이 채울 일이 없으므로 값이 있으면 저장 없이 종료
  if coalesce(payload ->> 'website', '') <> '' then
    return null;
  end if;

  if coalesce((payload ->> 'agreed_to_privacy')::boolean, false) is not true then
    raise exception 'privacy_consent_required' using errcode = '22023';
  end if;

  -- 도배 방지: 같은 연락처 10분 내 3건, 전체 10분 내 60건 초과 시 거부
  if (select count(*) from public.inquiries i
       where i.created_at > now() - interval '10 minutes'
         and ((v_phone is not null and i.phone = v_phone)
           or (v_email is not null and i.email = v_email))) >= 3
     or (select count(*) from public.inquiries i
       where i.created_at > now() - interval '10 minutes') >= 60 then
    raise exception 'too_many_requests' using errcode = 'P0001';
  end if;

  v_no := 'Y' || to_char(now() at time zone 'Asia/Seoul', 'YYMMDD')
          || '-' || lpad(nextval('public.inquiry_no_seq')::text, 4, '0');

  insert into public.inquiries (
    inquiry_no, customer_name, phone, email, purpose, region,
    departure_date, duration, adult_count, child_count, budget,
    custom_requests, tour_ref, privacy_agreed_at, privacy_policy_version,
    page_url, referrer, user_agent
  ) values (
    v_no,
    btrim(payload ->> 'name'),
    v_phone,
    v_email,
    (payload ->> 'purpose')::public.inquiry_purpose,
    payload ->> 'region',
    (payload ->> 'departure_date')::date,
    payload ->> 'duration',
    (payload ->> 'adult_count')::integer,
    coalesce((payload ->> 'child_count')::integer, 0),
    nullif(btrim(payload ->> 'budget'), ''),
    nullif(btrim(payload ->> 'custom_requests'), ''),
    nullif(btrim(payload ->> 'tour_ref'), ''),
    now(),
    coalesce(payload ->> 'privacy_policy_version', 'unknown'),
    left(payload ->> 'page_url', 500),
    left(payload ->> 'referrer', 500),
    left(payload ->> 'user_agent', 500)
  )
  returning id into v_id;

  insert into public.inquiry_events (inquiry_id, event_type, to_status)
  values (v_id, 'created', 'new');

  return v_no;
end
$$;

revoke all on function public.submit_inquiry(jsonb) from public;
grant execute on function public.submit_inquiry(jsonb) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 7. RLS (anon 정책 없음 = anon은 테이블 직접 접근 불가)
-- ---------------------------------------------------------------------
alter table public.staff_profiles enable row level security;
alter table public.inquiries      enable row level security;
alter table public.inquiry_events enable row level security;

-- 직원 목록: 직원끼리 조회 가능. 추가/수정은 당분간 Supabase 대시보드에서 대표가 직접.
create policy staff_profiles_select on public.staff_profiles
  for select to authenticated
  using (private.current_staff_role() is not null);

-- 문의: 모든 직원 조회, 대표·담당자만 수정, 삭제는 아무도 못 함(보존기한 만료 작업만)
create policy inquiries_select on public.inquiries
  for select to authenticated
  using (private.current_staff_role() is not null);

create policy inquiries_update on public.inquiries
  for update to authenticated
  using (private.current_staff_role() in ('owner', 'manager'))
  with check (private.current_staff_role() in ('owner', 'manager'));

-- 이력: 직원 조회, 메모는 본인 이름으로만 작성
create policy inquiry_events_select on public.inquiry_events
  for select to authenticated
  using (private.current_staff_role() is not null);

create policy inquiry_events_insert_note on public.inquiry_events
  for insert to authenticated
  with check (
    private.current_staff_role() is not null
    and actor_id = auth.uid()
    and event_type = 'note'
  );

-- 테이블 권한을 명시적으로 지정한다.
-- 프로젝트 설정 "Grant API access to new tables"를 켜든 끄든 결과가 같도록
-- 먼저 전부 회수한 뒤 필요한 것만 부여한다. (실제 행 접근은 위 RLS가 다시 제한)
revoke all on public.inquiries, public.inquiry_events, public.staff_profiles from anon, authenticated;
revoke all on sequence public.inquiry_no_seq from anon, authenticated;

grant select, update on public.inquiries      to authenticated;  -- 접수(INSERT)는 submit_inquiry로만, 삭제 불가
grant select, insert on public.inquiry_events to authenticated;  -- 메모 작성만, 수정·삭제 불가
grant select         on public.staff_profiles to authenticated;

-- ---------------------------------------------------------------------
-- 8. 보존기한 만료 파기 (pg_cron 확장 활성화 후 SQL 에디터에서 1회 실행)
-- ---------------------------------------------------------------------
-- select cron.schedule(
--   'purge-expired-inquiries',
--   '0 18 * * *',  -- 매일 03:00 KST
--   $$delete from public.inquiries where retain_until < current_date$$
-- );
