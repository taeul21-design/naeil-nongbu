-- 내일의 농부 · Supabase 스키마 초안 (v1.0.0 전환용)
-- Supabase 대시보드 > SQL Editor 에 붙여 넣고 실행합니다.
-- 모든 표는 "로그인한 본인 자료만 읽고 쓰기"(RLS)가 기본입니다.

-- 1. 회원 프로필 (auth.users 와 1:1)
create table if not exists profiles (
  id          uuid primary key references auth.users(id) on delete cascade,
  name        text,
  phone       text,
  role        text not null default 'farmer' check (role in ('farmer','inspector','admin')),
  created_at  timestamptz not null default now()
);

-- 2. 농장
create table if not exists farms (
  id          uuid primary key default gen_random_uuid(),
  owner_id    uuid not null references auth.users(id) on delete cascade,
  name        text not null,
  sido        text, sigun text, addr text,
  area_m2     numeric,
  env         text[],             -- 노지, 비가림, 비닐하우스 …
  soil        text, water text,
  method      text,               -- 일반(관행) / 친환경 / 유기 인증 준비
  color       text,
  note        text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

-- 3. 필지 (농장 안의 지번 여러 개) — 직불제·경영체·인증 신청의 기본 단위
create table if not exists parcels (
  id          uuid primary key default gen_random_uuid(),
  owner_id    uuid not null references auth.users(id) on delete cascade,
  farm_id     uuid not null references farms(id) on delete cascade,
  pnu         text,               -- 필지고유번호(19자리), 지적도 연계용
  jibun       text,
  area_m2     numeric,
  created_at  timestamptz not null default now()
);

-- 4. 인증 정보 (친환경·GAP)
create table if not exists certifications (
  id          uuid primary key default gen_random_uuid(),
  owner_id    uuid not null references auth.users(id) on delete cascade,
  farm_id     uuid references farms(id) on delete set null,
  kind        text not null,      -- 유기, 무농약, GAP
  cert_no     text,
  agency      text,               -- 인증기관
  valid_from  date, valid_to date,
  created_at  timestamptz not null default now()
);

-- 5. 내 작물 (사용자가 추가한 작물 정보)
create table if not exists custom_crops (
  id          uuid primary key default gen_random_uuid(),
  owner_id    uuid not null references auth.users(id) on delete cascade,
  name        text not null,
  data        jsonb not null,     -- 시기·간격·비료·일정 (앱의 작물 형식 그대로)
  created_at  timestamptz not null default now()
);

-- 6. 재배 현황 (심은 작물)
create table if not exists plots (
  id          uuid primary key default gen_random_uuid(),
  owner_id    uuid not null references auth.users(id) on delete cascade,
  farm_id     uuid references farms(id) on delete set null,
  parcel_id   uuid references parcels(id) on delete set null,
  crop        text not null,
  planted     date not null,
  area_m2     numeric, count int, place text, note text,
  status      text not null default 'active' check (status in ('active','done')),
  ended       date,
  created_at  timestamptz not null default now()
);

-- 7. 영농일지
create table if not exists logs (
  id          uuid primary key default gen_random_uuid(),
  owner_id    uuid not null references auth.users(id) on delete cascade,
  farm_id     uuid references farms(id) on delete set null,
  group_id    text,               -- 여러 농장에 같은 작업을 기록한 묶음
  work_date   date not null,
  weather     text, temp numeric, rain numeric,
  text        text,
  raw_text    text,               -- 음성 원문 (AI 다듬기 전)
  works       text[], crops text[],
  mat_type    text, material text,
  harvest_kg  numeric,
  pesticide   jsonb,              -- {name, dilution, phi, registered}
  sched_key   text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index if not exists logs_owner_date on logs(owner_id, work_date desc);

-- 8. 일지 사진 (파일은 Storage 'photos' 버킷, 경로: <user_id>/<파일명>)
create table if not exists log_photos (
  id          uuid primary key default gen_random_uuid(),
  owner_id    uuid not null references auth.users(id) on delete cascade,
  log_id      uuid not null references logs(id) on delete cascade,
  path        text not null,
  created_at  timestamptz not null default now()
);

-- ===== 행 단위 보안(RLS): 본인 자료만 =====
do $$
declare t text;
begin
  foreach t in array array['farms','parcels','certifications','custom_crops','plots','logs','log_photos'] loop
    execute format('alter table %I enable row level security', t);
    execute format('drop policy if exists own_all on %I', t);
    execute format('create policy own_all on %I for all using (owner_id = auth.uid()) with check (owner_id = auth.uid())', t);
  end loop;
end $$;

alter table profiles enable row level security;
drop policy if exists own_profile on profiles;
create policy own_profile on profiles for all using (id = auth.uid()) with check (id = auth.uid());

-- ===== 사진 저장소: 본인 폴더만 =====
insert into storage.buckets (id, name, public) values ('photos','photos', false)
  on conflict (id) do nothing;
drop policy if exists photos_own on storage.objects;
create policy photos_own on storage.objects for all
  using (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text);

-- 주의: service_role 키는 앱 화면 코드에 절대 넣지 않습니다. 화면에는 anon(공개) 키만 씁니다.
