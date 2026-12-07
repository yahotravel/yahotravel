-- =====================================================================
-- 직원 초대: 이메일로 역할을 미리 정해 두면, 그 이메일로 처음 로그인(구글 등)할 때 staff_profiles가 자동으로 생긴다.
--   - 이메일 인증이 끝난 계정에만 적용 (email_confirmed_at). 남이 같은 주소로 가입해도 인증 전에는 권한이 없다.
--   - 초대 목록은 private 스키마라 API로 보이지 않는다. SQL Editor에서만 관리.
-- =====================================================================

create table if not exists private.staff_invites (
  email        text primary key check (email = lower(email)),
  display_name text not null check (char_length(display_name) between 1 and 50),
  role         public.staff_role not null default 'staff',
  created_at   timestamptz not null default now()
);

alter table private.staff_invites enable row level security;  -- 정책 없음 = API로 접근 불가 (트리거 함수는 소유자 권한)

comment on table private.staff_invites is '직원 초대 — 이 이메일로 인증된 사용자가 생기면 staff_profiles에 자동 등록';

create or replace function private.apply_staff_invite()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.email is null or new.email_confirmed_at is null then
    return new;
  end if;
  insert into public.staff_profiles (id, display_name, role)
  select new.id, i.display_name, i.role
    from private.staff_invites i
   where i.email = lower(new.email)
  on conflict (id) do nothing;
  return new;
end;
$$;

revoke all on function private.apply_staff_invite() from public, anon, authenticated;

drop trigger if exists on_auth_user_staff_invite on auth.users;
create trigger on_auth_user_staff_invite
  after insert or update of email_confirmed_at, email on auth.users
  for each row execute function private.apply_staff_invite();

-- 관리자 2명
insert into private.staff_invites (email, display_name, role) values
  ('iseohyun@hanmail.net', 'iseohyun', 'admin'),
  ('jdaewon75@gmail.com',  '진대원', 'admin')
on conflict (email) do update set role = excluded.role;

-- 이미 가입·인증된 계정이면 바로 등록 (이미 직원이면 역할만 admin으로)
insert into public.staff_profiles (id, display_name, role)
select u.id, i.display_name, i.role
  from auth.users u
  join private.staff_invites i on i.email = lower(u.email)
 where u.email_confirmed_at is not null
on conflict (id) do update set role = excluded.role, is_active = true;
