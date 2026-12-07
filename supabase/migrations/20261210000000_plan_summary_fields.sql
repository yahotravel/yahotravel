-- =====================================================================
-- 플랜 요약 칸: 대표자 · 위치 · 테마 (관리 앱 지도 보기의 3줄 표시용)
--   1줄: 대표자 + 테마   (예: 순영님 가족여행)
--   2줄: 위치            (예: 오사카 · 교토 · USJ)
--   3줄: 날짜            (화면에서 start_date · end_date 로 만든다)
--
-- 대표자 이름은 실명이다. 공유 링크(get_shared_plan)는 칸을 하나하나 골라 내보내므로
-- 이 칸들은 공유 링크에 나가지 않는다. plans 의 기존 RLS(직원 · 배정 TC · 참가 고객)가 그대로 적용된다.
-- 다시 실행해도 안전하다(if not exists).
-- =====================================================================
alter table public.plans
  add column if not exists leader_name text check (char_length(leader_name) <= 50),
  add column if not exists area_label  text check (char_length(area_label) <= 120),
  add column if not exists theme       text check (char_length(theme) <= 120);

comment on column public.plans.leader_name is '대표자 이름(실명, 호칭 「님」 제외). 지도 보기 1줄. 공유 링크에는 나가지 않는다.';
comment on column public.plans.area_label  is '위치 표시(예: 오사카 · 교토 · USJ). 비면 방문 도도부현 이름으로 대신한다.';
comment on column public.plans.theme       is '테마(예: 가족여행, 온천여행, 사물놀이 공연).';
