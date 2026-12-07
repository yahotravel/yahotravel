-- 팀별 요금: 한 플랜 안에서 팀마다 1인 요금이 다를 때 (예: 1208 애광원 2박3일팀 · 4박5일팀)
-- [{ "label": "2박3일팀", "price": 1660000, "pax": 4 }, ...] — 비어 있으면 price_per_person × pax 로 계산한다.
alter table public.plan_finance
  add column if not exists tiers jsonb;

comment on column public.plan_finance.tiers is '팀별 요금 [{label, price, pax}] — 있으면 판매 총액은 그 합';
