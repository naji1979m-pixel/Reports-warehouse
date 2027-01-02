-- منصة متابعة مبادرة المسح الميداني لأحياء حفر الباطن
-- شغّل هذا الملف مرة واحدة في Supabase: SQL Editor ← New query ← الصق ← Run

create table if not exists survey_members (
  id uuid primary key references auth.users(id) on delete cascade,
  email text, full_name text,
  role text not null default 'viewer' check (role in ('admin','editor','viewer')),
  approved boolean not null default false,
  created_at timestamptz default now()
);

create table if not exists survey_districts (
  id uuid primary key, governorate text not null, name text not null, created_at timestamptz default now(),
  unique (governorate, name)
);

create table if not exists survey_sites (
  id uuid primary key, governorate text default 'حفر الباطن', district text, meter_no text, account_no text, hesr_no text,
  lat double precision, lng double precision, created_at timestamptz default now()
);

create table if not exists survey_visits (
  id uuid primary key, visit_date date, governorate text default 'حفر الباطن', district text, contractor text,
  hesr_no text, meter_no text, meter_reading text, account_no text,
  lat double precision, lng double precision, location_url text, coords_ok boolean,
  valve text, meter_condition text, property text, result text, leak boolean,
  notes text, raw_text text, site_id uuid references survey_sites(id) on delete set null,
  created_by text, created_at timestamptz default now()
);

create table if not exists survey_media (
  id uuid primary key, visit_id uuid references survey_visits(id) on delete cascade,
  type text, name text, path text, created_at timestamptz default now()
);

create table if not exists survey_daily (
  id uuid primary key, report_date date, total int, inspected int, violations int, removed int,
  contractor text, raw_text text, created_at timestamptz default now()
);

-- إذا شغّلت النسخة السابقة من الملف، هذه الأسطر تضيف عمود المحافظة بدون حذف بياناتك
alter table survey_sites  add column if not exists governorate text default 'حفر الباطن';
alter table survey_visits add column if not exists governorate text default 'حفر الباطن';
alter table survey_visits add column if not exists history jsonb default '[]'::jsonb;
alter table survey_visits add column if not exists contractor_error text;

-- منع التكرار: رقم الحصر ورقم العداد لا يتكرران في أكثر من معاينة
create unique index if not exists survey_visits_hesr_uniq  on survey_visits (hesr_no)  where hesr_no  is not null and hesr_no  <> '';
create unique index if not exists survey_visits_meter_uniq on survey_visits (meter_no) where meter_no is not null and meter_no <> '';

-- دالة الصلاحية
create or replace function survey_role() returns text language sql stable security definer set search_path = public as $$
  select role from survey_members where id = auth.uid() and approved
$$;

-- إنشاء طلب العضوية تلقائياً عند التسجيل
create or replace function survey_on_signup() returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into survey_members(id, email, full_name, role, approved)
  values (new.id, new.email, coalesce(new.raw_user_meta_data->>'full_name', new.email),
          case when new.raw_user_meta_data->>'requested_role' in ('editor','viewer') then new.raw_user_meta_data->>'requested_role' else 'viewer' end,
          false)
  on conflict (id) do nothing;
  return new;
end $$;
drop trigger if exists survey_signup on auth.users;
create trigger survey_signup after insert on auth.users for each row execute function survey_on_signup();

alter table survey_members enable row level security;
alter table survey_districts enable row level security;
alter table survey_sites  enable row level security;
alter table survey_visits enable row level security;
alter table survey_media  enable row level security;
alter table survey_daily  enable row level security;

create policy m_sel on survey_members for select using (id = auth.uid() or survey_role() = 'admin');
create policy m_upd on survey_members for update using (survey_role() = 'admin');

create policy ds_sel on survey_districts for select using (survey_role() is not null);
create policy ds_all on survey_districts for all using (survey_role() = 'admin') with check (survey_role() = 'admin');

create policy s_sel on survey_sites for select using (survey_role() is not null);
create policy s_all on survey_sites for all using (survey_role() = 'admin') with check (survey_role() = 'admin');

create policy v_sel on survey_visits for select using (survey_role() is not null);
create policy v_ins on survey_visits for insert with check (survey_role() in ('admin','editor'));
create policy v_upd on survey_visits for update using (survey_role() in ('admin','editor'));
create policy v_del on survey_visits for delete using (survey_role() = 'admin');

create policy md_sel on survey_media for select using (survey_role() is not null);
create policy md_ins on survey_media for insert with check (survey_role() in ('admin','editor'));
create policy md_del on survey_media for delete using (survey_role() = 'admin');

create policy d_sel on survey_daily for select using (survey_role() is not null);
create policy d_ins on survey_daily for insert with check (survey_role() in ('admin','editor'));
create policy d_upd on survey_daily for update using (survey_role() in ('admin','editor'));
create policy d_del on survey_daily for delete using (survey_role() = 'admin');

-- صلاحيات الوصول عبر الـ API (الحماية الفعلية بسياسات RLS أعلاه)
grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on survey_members, survey_districts, survey_sites, survey_visits, survey_media, survey_daily to authenticated;
grant execute on function survey_role() to authenticated, anon;

-- مخزن الصور والفيديو (خاص)
insert into storage.buckets (id, name, public, file_size_limit)
values ('survey-media','survey-media', false, 104857600) on conflict (id) do nothing;

create policy sm_sel on storage.objects for select using (bucket_id = 'survey-media' and survey_role() is not null);
create policy sm_ins on storage.objects for insert with check (bucket_id = 'survey-media' and survey_role() in ('admin','editor'));
create policy sm_del on storage.objects for delete using (bucket_id = 'survey-media' and survey_role() = 'admin');

-- بعد ما تسجّل حسابك من شاشة «طلب حساب جديد» شغّل السطر التالي ببريدك لتصبح مدير المبادرة:
-- update survey_members set role = 'admin', approved = true where email = 'بريدك@example.com';

-- ===== التقرير الشامل (منصة مكين) وصلاحية رفعه =====
create table if not exists survey_comprehensive (
  vno text primary key, visit text, gov text, region text, vdate date, vstat text, vvisit text, amin text, decision text, dec_date text, pres text,
  fine numeric default 0, coords text, lat double precision, lng double precision, item text, prop text, sev text, officer text, explain text,
  uploaded_at timestamptz default now(), uploaded_by text
);
alter table survey_members add column if not exists can_upload boolean not null default false;
create or replace function survey_can_upload() returns boolean language sql stable security definer set search_path = public as $$
  select exists(select 1 from survey_members where id = auth.uid() and approved and (role = 'admin' or can_upload))
$$;
alter table survey_comprehensive enable row level security;
drop policy if exists cp_sel on survey_comprehensive; drop policy if exists cp_ins on survey_comprehensive;
drop policy if exists cp_upd on survey_comprehensive; drop policy if exists cp_del on survey_comprehensive;
create policy cp_sel on survey_comprehensive for select using (survey_role() is not null);
create policy cp_ins on survey_comprehensive for insert with check (survey_can_upload());
create policy cp_upd on survey_comprehensive for update using (survey_can_upload());
create policy cp_del on survey_comprehensive for delete using (survey_can_upload());
grant select, insert, update, delete on survey_comprehensive to authenticated;
grant execute on function survey_can_upload() to authenticated;

-- ===== البحث في جميع أعمدة التقرير الشامل =====
alter table survey_comprehensive add column if not exists data jsonb;

-- ===== كشف الصور المكررة =====
alter table survey_media add column if not exists phash text;
drop policy if exists md_upd on survey_media;
create policy md_upd on survey_media for update using (survey_role() in ('admin','editor'));
grant update on survey_media to authenticated;

-- ===== السماح لمدخل البيانات بحذف الصور (يُسجَّل الحذف في سجل التحديثات) =====
drop policy if exists md_del on survey_media;
create policy md_del on survey_media for delete using (survey_role() in ('admin','editor'));
drop policy if exists sm_del on storage.objects;
create policy sm_del on storage.objects for delete using (bucket_id = 'survey-media' and survey_role() in ('admin','editor'));

-- ===== المعاينات الواردة: طلبات فردية وبيانات =====
create table if not exists survey_requests (
  id uuid primary key, kind text not null default 'single', ref_no text, source text, party text, letter_no text,
  received date, due date, subject text, notes text, file_name text, file_path text,
  sent_at date, sent_by text, created_by text, created_at timestamptz default now()
);
create table if not exists survey_request_items (
  id uuid primary key, request_id uuid references survey_requests(id) on delete cascade, seq int,
  hesr_no text, meter_no text, account_no text, district text, governorate text, lat double precision, lng double precision,
  extra jsonb, visit_id uuid references survey_visits(id) on delete set null, status text default 'pending', note text,
  done_at timestamptz, created_at timestamptz default now()
);
create index if not exists survey_request_items_req on survey_request_items(request_id);
alter table survey_requests enable row level security;
alter table survey_request_items enable row level security;
drop policy if exists rq_sel on survey_requests; drop policy if exists rq_ins on survey_requests; drop policy if exists rq_upd on survey_requests; drop policy if exists rq_del on survey_requests;
create policy rq_sel on survey_requests for select using (survey_role() is not null);
create policy rq_ins on survey_requests for insert with check (survey_role() in ('admin','editor'));
create policy rq_upd on survey_requests for update using (survey_role() in ('admin','editor'));
create policy rq_del on survey_requests for delete using (survey_role() = 'admin');
drop policy if exists ri_sel on survey_request_items; drop policy if exists ri_ins on survey_request_items; drop policy if exists ri_upd on survey_request_items; drop policy if exists ri_del on survey_request_items;
create policy ri_sel on survey_request_items for select using (survey_role() is not null);
create policy ri_ins on survey_request_items for insert with check (survey_role() in ('admin','editor'));
create policy ri_upd on survey_request_items for update using (survey_role() in ('admin','editor'));
create policy ri_del on survey_request_items for delete using (survey_role() in ('admin','editor'));
grant select, insert, update, delete on survey_requests, survey_request_items to authenticated;

-- ===== حماية المستخلص من التزوير: سجل المستخلصات + التحقق برمز QR =====
create table if not exists survey_statements (
  id bigserial primary key,
  serial text unique not null,
  hash text not null,
  issued_by uuid default auth.uid(),
  issued_by_name text,
  issued_at timestamptz default now(),
  title text, period text, scope text, contractor text, contract_no text,
  visits_count int, sums jsonb, rows jsonb,
  status text not null default 'valid',
  cancelled_at timestamptz, cancelled_by_name text, cancel_reason text
);
alter table survey_statements enable row level security;
drop policy if exists st_sel on survey_statements;
create policy st_sel on survey_statements for select using (survey_role() is not null);
-- لا إضافة ولا تعديل ولا حذف مباشر: كل شيء عبر الدوال أدناه فقط
revoke insert, update, delete on survey_statements from authenticated, anon;
grant select on survey_statements to authenticated;

-- إصدار مستخلص: يعطي رقماً تسلسلياً، ويعيد نفس الرقم إذا صدر نفس المستخلص (نفس البصمة) من قبل ولم يُلغَ
create or replace function survey_issue_statement(p jsonb) returns text
language plpgsql security definer set search_path = public as $$
declare s text; n int; nm text;
begin
  if coalesce(survey_role(),'') not in ('admin','editor') then raise exception 'not allowed'; end if;
  select serial into s from survey_statements where hash = p->>'hash' and status = 'valid' limit 1;
  if s is not null then return s; end if;
  perform pg_advisory_xact_lock(778899);
  select coalesce(max(split_part(serial,'-',3)::int),0)+1 into n from survey_statements where split_part(serial,'-',2) = to_char(now(),'YYYY');
  s := 'M-' || to_char(now(),'YYYY') || '-' || lpad(n::text, 4, '0');
  select coalesce(full_name, email) into nm from survey_members where id = auth.uid();
  insert into survey_statements(serial, hash, issued_by_name, title, period, scope, contractor, contract_no, visits_count, sums, rows)
  values (s, p->>'hash', nm, p->>'title', p->>'period', p->>'scope', p->>'contractor', p->>'contract_no',
          (p->>'visits_count')::int, p->'sums', p->'rows');
  return s;
end $$;
revoke execute on function survey_issue_statement(jsonb) from public, anon;
grant execute on function survey_issue_statement(jsonb) to authenticated;

-- إلغاء مستخلص (المدير فقط)
create or replace function survey_cancel_statement(p_serial text, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(survey_role(),'') <> 'admin' then raise exception 'not allowed'; end if;
  update survey_statements set status = 'cancelled', cancelled_at = now(), cancel_reason = p_reason,
    cancelled_by_name = (select coalesce(full_name, email) from survey_members where id = auth.uid())
  where serial = p_serial and status = 'valid';
end $$;
revoke execute on function survey_cancel_statement(text, text) from public, anon;
grant execute on function survey_cancel_statement(text, text) to authenticated;

-- التحقق (متاح لأي شخص يمسح الرمز، بدون تسجيل دخول): يعرض الملخص فقط بدون الأسطر
create or replace function survey_verify_statement(p_serial text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('serial', serial, 'hash', hash, 'issued_by', issued_by_name, 'issued_at', issued_at,
    'title', title, 'period', period, 'scope', scope, 'contractor', contractor, 'contract_no', contract_no,
    'visits_count', visits_count, 'sums', sums, 'status', status, 'cancelled_at', cancelled_at, 'cancel_reason', cancel_reason)
  from survey_statements where serial = upper(trim(p_serial))
$$;
grant execute on function survey_verify_statement(text) to anon, authenticated;

-- ===== تسريع تحميل البيانات (حل خطأ statement timeout) =====
-- 1) فهارس للربط والترتيب
create index if not exists survey_media_visit_idx on survey_media(visit_id);
create index if not exists survey_media_created_idx on survey_media(created_at, id);
create index if not exists survey_visits_created_idx on survey_visits(created_at, id);
create index if not exists survey_sites_created_idx on survey_sites(created_at, id);
-- 2) صلاحية القراءة تُحسب مرة وحدة لكل طلب بدل مرة لكل سطر
drop policy if exists v_sel on survey_visits;   create policy v_sel on survey_visits for select using ((select survey_role()) is not null);
drop policy if exists md_sel on survey_media;   create policy md_sel on survey_media for select using ((select survey_role()) is not null);
drop policy if exists s_sel on survey_sites;    create policy s_sel on survey_sites for select using ((select survey_role()) is not null);
drop policy if exists ds_sel on survey_districts; create policy ds_sel on survey_districts for select using ((select survey_role()) is not null);
drop policy if exists d_sel on survey_daily;    create policy d_sel on survey_daily for select using ((select survey_role()) is not null);
drop policy if exists cp_sel on survey_comprehensive; create policy cp_sel on survey_comprehensive for select using ((select survey_role()) is not null);
drop policy if exists rq_sel on survey_requests; create policy rq_sel on survey_requests for select using ((select survey_role()) is not null);
drop policy if exists ri_sel on survey_request_items; create policy ri_sel on survey_request_items for select using ((select survey_role()) is not null);
analyze survey_media; analyze survey_visits;

-- ===== تطبيق الرصد الميداني (مراقبو الشركة والمقاول) =====
-- 1) أدوار جديدة: مراقب ميداني (الشركة) ومراقب المقاول
alter table survey_members drop constraint if exists survey_members_role_check;
alter table survey_members add constraint survey_members_role_check check (role in ('admin','editor','viewer','inspector','contractor'));
create or replace function survey_on_signup() returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into survey_members(id, email, full_name, role, approved)
  values (new.id, new.email, coalesce(new.raw_user_meta_data->>'full_name', new.email),
          case when new.raw_user_meta_data->>'requested_role' in ('editor','viewer','inspector','contractor') then new.raw_user_meta_data->>'requested_role' else 'viewer' end,
          false)
  on conflict (id) do nothing;
  return new;
end $$;
-- 2) حقول الرصد الميداني في المعاينات
alter table survey_visits add column if not exists source text;
alter table survey_visits add column if not exists rec_kind text;
alter table survey_visits add column if not exists viol jsonb;
alter table survey_visits add column if not exists gps_acc real;
alter table survey_visits add column if not exists owner uuid;
create index if not exists survey_visits_owner_idx on survey_visits(owner);
-- 3) الصلاحيات: المراقب يضيف رصداته ويشوف رصداته فقط؛ إدارة المنصة تشوف الكل
drop policy if exists v_sel on survey_visits;
create policy v_sel on survey_visits for select using ((select survey_role()) in ('admin','editor','viewer') or owner = (select auth.uid()));
drop policy if exists v_ins on survey_visits;
create policy v_ins on survey_visits for insert with check ((select survey_role()) in ('admin','editor') or ((select survey_role()) in ('inspector','contractor') and owner = (select auth.uid()) and source = 'field'));
drop policy if exists md_sel on survey_media;
create policy md_sel on survey_media for select using ((select survey_role()) in ('admin','editor','viewer') or exists (select 1 from survey_visits v where v.id = visit_id and v.owner = (select auth.uid())));
drop policy if exists md_ins on survey_media;
create policy md_ins on survey_media for insert with check ((select survey_role()) in ('admin','editor') or ((select survey_role()) in ('inspector','contractor') and exists (select 1 from survey_visits v where v.id = visit_id and v.owner = (select auth.uid()))));
drop policy if exists sm_sel on storage.objects;
create policy sm_sel on storage.objects for select using (bucket_id = 'survey-media' and ((select survey_role()) in ('admin','editor','viewer') or exists (select 1 from survey_visits v where v.id::text = (storage.foldername(name))[1] and v.owner = (select auth.uid()))));
drop policy if exists sm_ins on storage.objects;
create policy sm_ins on storage.objects for insert with check (bucket_id = 'survey-media' and ((select survey_role()) in ('admin','editor') or ((select survey_role()) in ('inspector','contractor') and exists (select 1 from survey_visits v where v.id::text = (storage.foldername(name))[1] and v.owner = (select auth.uid())))));
-- 4) بيانات الإدارة (التقرير الشامل، الطلبات، التقارير اليومية) لا تظهر لمراقبي الميدان
drop policy if exists cp_sel on survey_comprehensive; create policy cp_sel on survey_comprehensive for select using ((select survey_role()) in ('admin','editor','viewer'));
drop policy if exists rq_sel on survey_requests; create policy rq_sel on survey_requests for select using ((select survey_role()) in ('admin','editor','viewer'));
drop policy if exists ri_sel on survey_request_items; create policy ri_sel on survey_request_items for select using ((select survey_role()) in ('admin','editor','viewer'));
drop policy if exists d_sel on survey_daily; create policy d_sel on survey_daily for select using ((select survey_role()) in ('admin','editor','viewer'));
drop policy if exists st_sel on survey_statements; create policy st_sel on survey_statements for select using ((select survey_role()) in ('admin','editor','viewer'));

-- حذف الرصدات الميدانية: المراقب يحذف رصدته خلال 24 ساعة، والمدير في أي وقت
drop policy if exists v_del on survey_visits;
create policy v_del on survey_visits for delete using ((select survey_role()) = 'admin' or ((select survey_role()) in ('inspector','contractor') and owner = (select auth.uid()) and source = 'field' and created_at > now() - interval '24 hours'));
drop policy if exists md_del on survey_media;
create policy md_del on survey_media for delete using ((select survey_role()) in ('admin','editor') or exists (select 1 from survey_visits v where v.id = visit_id and v.owner = (select auth.uid()) and v.source = 'field'));
drop policy if exists sm_del on storage.objects;
create policy sm_del on storage.objects for delete using (bucket_id = 'survey-media' and ((select survey_role()) in ('admin','editor') or exists (select 1 from survey_visits v where v.id::text = (storage.foldername(name))[1] and v.owner = (select auth.uid()) and v.source = 'field')));

-- رفع حد حجم الملف في مخزن الصور والفيديو إلى 5 جيجا (لازم كمان رفع الحد العام من إعدادات التخزين في لوحة Supabase)
update storage.buckets set file_size_limit = 5368709120 where id = 'survey-media';

-- ===== المهام الميدانية =====
create table if not exists survey_tasks (id text primary key, src text, src_id uuid, title text, governorate text, district text, hesr_no text, meter_no text, account_no text, lat double precision, lng double precision, info text, status text default 'open', claimed_by uuid, claimed_name text, claimed_role text, claimed_at timestamptz, done_by uuid, done_name text, done_role text, done_at timestamptz, visit_id uuid, result text, closed_note text, created_at timestamptz default now(), updated_at timestamptz default now());
create index if not exists survey_tasks_status_idx on survey_tasks(status);
alter table survey_visits add column if not exists task_id text;
alter table survey_tasks enable row level security;
drop policy if exists tk_sel on survey_tasks; create policy tk_sel on survey_tasks for select using ((select survey_role()) is not null);
drop policy if exists tk_ins on survey_tasks; create policy tk_ins on survey_tasks for insert with check ((select survey_role()) in ('admin','editor'));
drop policy if exists tk_upd on survey_tasks; create policy tk_upd on survey_tasks for update using ((select survey_role()) in ('admin','editor'));
drop policy if exists tk_del on survey_tasks; create policy tk_del on survey_tasks for delete using ((select survey_role()) = 'admin');
create or replace function survey_task_act(p_id text, p_act text, p_visit uuid default null, p_result text default null) returns survey_tasks language plpgsql security definer set search_path = public as $$
declare me survey_members; t survey_tasks;
begin
select * into me from survey_members where id = auth.uid() and approved;
if me.id is null then raise exception 'not allowed'; end if;
if p_act = 'claim' then
update survey_tasks set status='claimed', claimed_by=me.id, claimed_name=me.full_name, claimed_role=me.role, claimed_at=now(), updated_at=now() where id=p_id and status='open' returning * into t;
if t.id is null then raise exception 'taken'; end if;
elsif p_act = 'release' then
update survey_tasks set status='open', claimed_by=null, claimed_name=null, claimed_role=null, claimed_at=null, updated_at=now() where id=p_id and status='claimed' and (claimed_by=me.id or me.role='admin') returning * into t;
elsif p_act = 'done' then
if not exists (select 1 from survey_visits where id=p_visit and (owner=me.id or me.role in ('admin','editor'))) then raise exception 'no visit'; end if;
update survey_tasks set status='done', done_by=me.id, done_name=me.full_name, done_role=me.role, done_at=now(), visit_id=p_visit, result=p_result, updated_at=now() where id=p_id and status<>'done' returning * into t;
if t.src = 'req' then update survey_request_items set visit_id=p_visit, status='done', done_at=now() where id=t.src_id and status='pending'; end if;
end if;
return t;
end $$;
grant execute on function survey_task_act(text, text, uuid, text) to authenticated;
