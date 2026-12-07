-- =====================================================================
-- 직원 역할을 여행업 직무 기준으로 변경
--   owner     -> admin  (관리자: 대표, 직원·권한·전체 데이터 관리)
--   manager   -> staff  (내부직원: 상담·예약, OP(수배), 정산)
--   scheduler -> tc     (인솔자: 배정된 행사만 조회 — 행사 테이블은 이후 단계)
-- 기존 데이터의 역할 값은 이름만 바뀌고 그대로 유지된다.
-- =====================================================================

alter type public.staff_role rename value 'owner'     to 'admin';
alter type public.staff_role rename value 'manager'   to 'staff';
alter type public.staff_role rename value 'scheduler' to 'tc';

comment on type public.staff_role is
  'admin=관리자(대표), staff=내부직원(상담·OP·정산), tc=인솔자(배정된 행사만 접근)';

alter table public.staff_profiles alter column role set default 'staff';

-- ---------------------------------------------------------------------
-- 정책 재정의: 인솔자(tc)는 문의 전체에 접근하지 못한다.
-- (인솔자는 외부 프리랜서인 경우가 많아, 배정된 행사의 고객 정보만 보게 할 예정)
-- ---------------------------------------------------------------------
drop policy inquiries_select on public.inquiries;
create policy inquiries_select on public.inquiries
  for select to authenticated
  using (private.current_staff_role() in ('admin', 'staff'));

drop policy inquiries_update on public.inquiries;
create policy inquiries_update on public.inquiries
  for update to authenticated
  using (private.current_staff_role() in ('admin', 'staff'))
  with check (private.current_staff_role() in ('admin', 'staff'));

drop policy inquiry_events_select on public.inquiry_events;
create policy inquiry_events_select on public.inquiry_events
  for select to authenticated
  using (private.current_staff_role() in ('admin', 'staff'));

drop policy inquiry_events_insert_note on public.inquiry_events;
create policy inquiry_events_insert_note on public.inquiry_events
  for insert to authenticated
  with check (
    private.current_staff_role() in ('admin', 'staff')
    and actor_id = auth.uid()
    and event_type = 'note'
  );

-- 직원 목록: 관리자·내부직원은 전체, 인솔자는 본인 정보만
drop policy staff_profiles_select on public.staff_profiles;
create policy staff_profiles_select on public.staff_profiles
  for select to authenticated
  using (
    private.current_staff_role() in ('admin', 'staff')
    or (id = auth.uid() and is_active)
  );
