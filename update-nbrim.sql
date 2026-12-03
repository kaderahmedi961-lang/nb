-- =====================================================================
--  Nb.rim — مقعدي : تحديث نفس قاعدة البيانات (بلا أي تسجيل دخول)
--  الصق الملف كاملاً في Supabase → SQL Editor → Run.
--  آمن للتكرار، ويعمل على قاعدة فارغة أو على القاعدة الحالية.
--  لا يحذف أي جدول قديم ولا يغيّر أسماءها.
--  الترتيب في اللائحة يُحسب دائماً من الرقم عند العرض، ولا يُخزَّن أي position.
-- =====================================================================

-- 1) جدول students (يُنشأ إن لم يوجد، ويُوسَّع إن وجد)
create table if not exists public.students (
  id          uuid primary key default gen_random_uuid(),
  raqm_watani text not null,
  ism         text not null,
  created_at  timestamptz not null default now()
);

alter table public.students add column if not exists exam          text;
alter table public.students add column if not exists serie         text;
alter table public.students add column if not exists wilaya        text;
alter table public.students add column if not exists markaz        text;
alter table public.students add column if not exists section       text;
alter table public.students add column if not exists numero        bigint;
alter table public.students add column if not exists reject_reason text;
alter table public.students add column if not exists decided_at    timestamptz;
alter table public.students add column if not exists istid3a_path  text;   -- صورة الاستدعاء (مسار في Storage)
alter table public.students add column if not exists selfie_path   text;   -- صورة الوجه (مسار في Storage)

-- عمود status (pending / approved / rejected) مع نقل الحالات القديمة مرة واحدة
do $$
begin
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'students' and column_name = 'status') then
    alter table public.students add column status text not null default 'pending';
    if exists (select 1 from information_schema.columns
               where table_schema = 'public' and table_name = 'students' and column_name = 'halat') then
      execute $q$update public.students set status = case halat
                   when 'maqbul' then 'approved' when 'marfoud' then 'rejected' else 'pending' end$q$;
    end if;
  end if;
end $$;

-- تخفيف قيود النموذج القديم (المقعد الثابت لم يعد مستعملاً)
do $$
declare c text;
begin
  foreach c in array array['qism','saf','tawla'] loop
    if exists (select 1 from information_schema.columns
               where table_schema = 'public' and table_name = 'students' and column_name = c) then
      execute format('alter table public.students alter column %I drop not null', c);
    end if;
  end loop;
end $$;
alter table public.students drop constraint if exists students_qism_saf_tawla_key;

alter table public.students drop constraint if exists students_status_check;
alter table public.students add  constraint students_status_check check (status in ('pending','approved','rejected'));
alter table public.students drop constraint if exists students_exam_check;
alter table public.students add  constraint students_exam_check check (exam is null or exam in ('BEM','BAC'));

create unique index if not exists students_raqm_watani_uniq on public.students (raqm_watani);
create unique index if not exists students_numero_uniq
  on public.students (exam, coalesce(serie,''), wilaya, markaz, lower(section), numero) where numero is not null;
create index if not exists students_group_idx on public.students (exam, wilaya, markaz, status);

-- 2) إغلاق الجدول: كل الوصول عبر الدوال أدناه (التلميذ لا يقرأ الجدول مباشرة)
alter table public.students enable row level security;
drop policy if exists open_all on public.students;

-- 3) حذف دوال النموذج القديم
drop function if exists public.reg_photos(text, text, text)                cascade;
drop function if exists public.assign_students(uuid, jsonb)                cascade;
drop function if exists public.student_status(text)                        cascade;
drop function if exists public.student_submit(text, text, text)            cascade;
drop function if exists public.open_request(uuid, text)                    cascade;
drop function if exists public.release_request(uuid, text)                 cascade;
drop function if exists public.decide_request(uuid, text, text, text)      cascade;
drop function if exists public.admin_stats()                               cascade;

-- 4) دوال التلميذ ------------------------------------------------------
create or replace function public.reg_submit(
  p_exam text, p_serie text, p_wilaya text, p_markaz text, p_section text,
  p_numero text, p_ism text, p_raqm text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_raqm text := regexp_replace(coalesce(p_raqm,''),   '\s', '', 'g');
  v_num  text := regexp_replace(coalesce(p_numero,''), '\s', '', 'g');
  v_sec  text := btrim(regexp_replace(coalesce(p_section,''), '\s+', ' ', 'g'));
  v_ism  text := btrim(regexp_replace(coalesce(p_ism,''),     '\s+', ' ', 'g'));
  v_ser  text := nullif(btrim(coalesce(p_serie,'')), '');
  s public.students%rowtype;
begin
  if p_exam is null or p_exam not in ('BEM','BAC')
     or v_raqm !~ '^[0-9]{10}$' or v_num !~ '^[0-9]{1,12}$' or v_sec !~ '^1[0-9]$'
     or v_ism = ''
     or btrim(coalesce(p_wilaya,'')) = '' or btrim(coalesce(p_markaz,'')) = ''
     or (p_exam = 'BAC' and v_ser is null) then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  if p_exam = 'BEM' then v_ser := null; end if;

  select * into s from public.students where raqm_watani = v_raqm;
  if found then
    if s.status <> 'rejected' then
      return jsonb_build_object('ok', true, 'status', s.status);
    end if;
    update public.students
       set exam = p_exam, serie = v_ser, wilaya = btrim(p_wilaya), markaz = btrim(p_markaz),
           section = v_sec, numero = v_num::bigint, ism = v_ism,
           status = 'pending', reject_reason = null, decided_at = null,
           istid3a_path = null, selfie_path = null
     where id = s.id;
  else
    insert into public.students (exam, serie, wilaya, markaz, section, numero, ism, raqm_watani, status)
    values (p_exam, v_ser, btrim(p_wilaya), btrim(p_markaz), v_sec, v_num::bigint, v_ism, v_raqm, 'pending');
  end if;
  return jsonb_build_object('ok', true, 'status', 'pending');
exception when unique_violation then
  return jsonb_build_object('ok', false, 'error', 'dup_numero');
end $$;

-- حالة التلميذ؛ اللائحة لا تُرجَع إلا إذا كانت حالته approved، وتُحسب مرتبة من الرقم (الأكبر أولاً)
create or replace function public.reg_status(p_raqm text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v text := regexp_replace(coalesce(p_raqm,''), '\s', '', 'g');
  s public.students%rowtype; v_list jsonb; v_rank int;
begin
  select * into s from public.students where raqm_watani = v;
  if not found then return jsonb_build_object('found', false); end if;

  if s.status is distinct from 'approved' then
    return jsonb_build_object('found', true, 'status', s.status,
      'reason', case when s.status = 'rejected' then s.reject_reason end,
      'exam', s.exam, 'serie', s.serie, 'wilaya', s.wilaya, 'markaz', s.markaz,
      'section', s.section, 'numero', s.numero, 'ism', s.ism,
      'has_photos', (s.istid3a_path is not null));
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('rank', x.rk, 'ism', x.ism, 'numero', x.numero, 'me', x.me) order by x.rk), '[]'::jsonb)
    into v_list
  from (
    select row_number() over (order by t.numero desc, t.id) as rk, t.ism, t.numero, (t.id = s.id) as me
    from public.students t
    where t.status = 'approved' and t.exam = s.exam and coalesce(t.serie,'') = coalesce(s.serie,'')
      and t.wilaya = s.wilaya and t.markaz = s.markaz and lower(t.section) = lower(s.section)
  ) x;

  select (e->>'rank')::int into v_rank from jsonb_array_elements(v_list) e where (e->>'me')::boolean limit 1;

  return jsonb_build_object('found', true, 'status', 'approved',
    'exam', s.exam, 'serie', s.serie, 'wilaya', s.wilaya, 'markaz', s.markaz,
    'section', s.section, 'numero', s.numero, 'ism', s.ism,
    'rank', v_rank, 'total', jsonb_array_length(v_list), 'list', v_list);
end $$;

-- رفع صورة الاستدعاء فقط: يُحفظ مسارها، والتلميذ يرفعها لمجلد عشوائي غير قابل للتخمين
create or replace function public.reg_photos(p_raqm text, p_istid3a text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v text := regexp_replace(coalesce(p_raqm,''), '\s', '', 'g'); s public.students%rowtype;
begin
  select * into s from public.students where raqm_watani = v;
  if not found then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  if s.status <> 'pending' then return jsonb_build_object('ok', true, 'status', s.status); end if;
  if p_istid3a is null or p_istid3a !~ '^requests/[a-f0-9]{16,64}/[a-z0-9._-]+$' then
    return jsonb_build_object('ok', false, 'error', 'bad_files');
  end if;
  update public.students set istid3a_path = p_istid3a where id = s.id;
  return jsonb_build_object('ok', true, 'status', 'pending');
end $$;

-- 5) دوال المشرف -------------------------------------------------------
create or replace function public.sup_pending()
returns jsonb language sql security definer set search_path = public as $$
  select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at), '[]'::jsonb)
  from (select id, exam, serie, wilaya, markaz, section, numero, ism, raqm_watani, created_at, istid3a_path
        from public.students where status = 'pending' and istid3a_path is not null) x
$$;

create or replace function public.sup_decide(p_id uuid, p_status text, p_reason text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if p_status not in ('approved','rejected') then raise exception 'قرار غير صالح'; end if;
  update public.students
     set status = p_status, decided_at = now(),
         reject_reason = case when p_status = 'rejected' then nullif(btrim(coalesce(p_reason,'')), '') end
   where id = p_id and status = 'pending';
  if not found then return jsonb_build_object('ok', false, 'error', 'already'); end if;
  return jsonb_build_object('ok', true);
end $$;

-- 6) دوال الأدمن والمراقب ---------------------------------------------
create or replace function public.adm_stats()
returns jsonb language sql security definer set search_path = public as $$
  select jsonb_build_object(
    'total',    (select count(*) from public.students),
    'pending',  (select count(*) from public.students where status = 'pending'),
    'approved', (select count(*) from public.students where status = 'approved'),
    'rejected', (select count(*) from public.students where status = 'rejected'),
    'bem',      (select count(*) from public.students where exam = 'BEM'),
    'bac',      (select count(*) from public.students where exam = 'BAC'),
    'par_wilaya', (select coalesce(jsonb_agg(jsonb_build_object('wilaya', w, 'total', t, 'approved', a) order by w), '[]'::jsonb)
                   from (select wilaya as w, count(*) as t, count(*) filter (where status = 'approved') as a
                         from public.students where wilaya is not null group by wilaya) q)
  )
$$;

create or replace function public.adm_students(
  p_exam text default null, p_serie text default null, p_wilaya text default null, p_markaz text default null,
  p_section text default null, p_status text default null, p_q text default null)
returns jsonb language sql security definer set search_path = public as $$
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb)
  from (
    select id, exam, serie, wilaya, markaz, section, numero, ism, raqm_watani, status, reject_reason, created_at
    from public.students
    where (nullif(p_exam,'')    is null or exam = p_exam)
      and (nullif(p_serie,'')   is null or serie = p_serie)
      and (nullif(p_wilaya,'')  is null or wilaya = p_wilaya)
      and (nullif(p_markaz,'')  is null or markaz = p_markaz)
      and (nullif(p_section,'') is null or lower(section) = lower(p_section))
      and (nullif(p_status,'')  is null or status = p_status)
      and (nullif(btrim(coalesce(p_q,'')),'') is null
           or ism ilike '%' || btrim(p_q) || '%' or raqm_watani like '%' || btrim(p_q) || '%' or numero::text = btrim(p_q))
    order by exam, wilaya, markaz, lower(section), numero desc, id
    limit 3000
  ) x
$$;

create or replace function public.adm_sections(
  p_exam text default null, p_serie text default null, p_wilaya text default null, p_markaz text default null)
returns jsonb language sql security definer set search_path = public as $$
  select coalesce(jsonb_agg(s order by s), '[]'::jsonb)
  from (select distinct lower(section) as s from public.students
        where section is not null
          and (nullif(p_exam,'')   is null or exam = p_exam)
          and (nullif(p_serie,'')  is null or serie = p_serie)
          and (nullif(p_wilaya,'') is null or wilaya = p_wilaya)
          and (nullif(p_markaz,'') is null or markaz = p_markaz)) q
$$;

create or replace function public.adm_update(
  p_id uuid, p_ism text default null, p_numero text default null, p_section text default null, p_status text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if p_status is not null and p_status not in ('pending','approved','rejected') then raise exception 'حالة غير صالحة'; end if;
  if p_numero is not null and p_numero !~ '^[0-9]{1,12}$' then return jsonb_build_object('ok', false, 'error', 'invalid'); end if;
  if nullif(btrim(p_section),'') is not null and btrim(p_section) !~ '^1[0-9]$' then return jsonb_build_object('ok', false, 'error', 'invalid'); end if;
  update public.students set
    ism     = coalesce(nullif(btrim(p_ism),''), ism),
    numero  = coalesce(p_numero::bigint, numero),
    section = coalesce(nullif(btrim(p_section),''), section),
    status  = coalesce(p_status, status),
    decided_at = case when p_status is not null then now() else decided_at end
  where id = p_id;
  return jsonb_build_object('ok', found);
exception when unique_violation then
  return jsonb_build_object('ok', false, 'error', 'dup_numero');
end $$;

create or replace function public.adm_delete(p_id uuid)
returns void language sql security definer set search_path = public as $$
  delete from public.students where id = p_id
$$;

-- 6b) دردشة القاعة: لأعضاء نفس القاعة المقبولين فقط (بلا أي خدمة خارجية)
create table if not exists public.section_messages (
  id         bigint generated always as identity primary key,
  group_key  text not null,
  student_id uuid references public.students(id) on delete cascade,
  ism        text not null,
  body       text not null check (char_length(body) between 1 and 500),
  created_at timestamptz not null default now()
);
create index if not exists section_messages_grp_idx on public.section_messages (group_key, id);
alter table public.section_messages enable row level security;

create or replace function public.chat_key(s public.students)
returns text language sql immutable as $$
  select md5(coalesce(s.exam,'') || '|' || coalesce(s.serie,'') || '|' || coalesce(s.wilaya,'') || '|' ||
             coalesce(s.markaz,'') || '|' || lower(coalesce(s.section,'')))
$$;

create or replace function public.chat_list(p_raqm text, p_after bigint default 0)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v text := regexp_replace(coalesce(p_raqm,''), '\s', '', 'g'); s public.students%rowtype; r jsonb;
begin
  select * into s from public.students where raqm_watani = v;
  if not found or s.status <> 'approved' then return jsonb_build_object('ok', false, 'error', 'denied'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'ism', m.ism, 'body', m.body, 'at', m.created_at, 'mine', (m.student_id = s.id)) order by m.id), '[]'::jsonb)
    into r
  from (select * from public.section_messages
        where group_key = public.chat_key(s) and id > coalesce(p_after, 0)
        order by id desc limit 100) m;
  return jsonb_build_object('ok', true, 'messages', r);
end $$;

create or replace function public.chat_send(p_raqm text, p_body text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v text := regexp_replace(coalesce(p_raqm,''), '\s', '', 'g'); s public.students%rowtype; b text := btrim(coalesce(p_body,''));
begin
  select * into s from public.students where raqm_watani = v;
  if not found or s.status <> 'approved' then return jsonb_build_object('ok', false, 'error', 'denied'); end if;
  if char_length(b) < 1 or char_length(b) > 500 then return jsonb_build_object('ok', false, 'error', 'invalid'); end if;
  if exists (select 1 from public.section_messages where student_id = s.id and created_at > now() - interval '1 second') then
    return jsonb_build_object('ok', false, 'error', 'slow');
  end if;
  insert into public.section_messages (group_key, student_id, ism, body) values (public.chat_key(s), s.id, s.ism, b);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.adm_chat_recent(p_limit integer default 100)
returns jsonb language sql security definer set search_path = public as $$
  select coalesce(jsonb_agg(to_jsonb(x) order by x.id desc), '[]'::jsonb)
  from (select m.id, m.ism, m.body, m.created_at, st.exam, st.serie, st.wilaya, st.markaz, st.section
        from public.section_messages m left join public.students st on st.id = m.student_id
        order by m.id desc limit least(greatest(coalesce(p_limit,100),1), 500)) x
$$;

create or replace function public.adm_chat_delete(p_id bigint)
returns void language sql security definer set search_path = public as $$
  delete from public.section_messages where id = p_id
$$;

-- 7) الصور: حاوية Storage خاصة (التلميذ يرفع، والمشرف يقرأ بروابط موقّعة مؤقتة)
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('documents', 'documents', false, 5242880, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public = false, file_size_limit = 5242880,
  allowed_mime_types = array['image/jpeg','image/png','image/webp'];
drop policy if exists docs_open_all   on storage.objects;
drop policy if exists docs_open_read  on storage.objects;
drop policy if exists docs_up_anon    on storage.objects;
drop policy if exists docs_read_open  on storage.objects;
create policy docs_up_anon   on storage.objects for insert to anon, authenticated
  with check (bucket_id = 'documents' and name like 'requests/%');
create policy docs_read_open on storage.objects for select to anon, authenticated
  using (bucket_id = 'documents');

notify pgrst, 'reload schema';
