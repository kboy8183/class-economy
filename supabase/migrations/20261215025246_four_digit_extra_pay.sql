-- Preserve existing auth email prefixes while simplifying the visible class code.
alter table public.classrooms add column auth_prefix text;
update public.classrooms set auth_prefix=code;
alter table public.classrooms alter column auth_prefix set not null;
alter table public.classrooms drop constraint classrooms_code_check;
do $body$ declare r record; new_code text; begin
 for r in select id from public.classrooms where code !~ '^[0-9]{4}$' loop
  select n::text into new_code from generate_series(1000,9999) n where not exists(select 1 from public.classrooms c where c.code=n::text) order by random() limit 1;
  if new_code is null then raise exception '사용 가능한 학급 코드가 없습니다'; end if;
  update public.classrooms set code=new_code where id=r.id;
 end loop;
end $body$;
alter table public.classrooms add constraint classrooms_code_check check(code ~ '^[0-9]{4}$');
create or replace function economy_private.create_class(p_name text,p_currency text default '미소') returns uuid language plpgsql security definer set search_path='' as $body$
declare c uuid; new_code text; begin
 if auth.uid() is null or coalesce(auth.jwt()->>'email','')='' or auth.jwt()->>'email' like '%@students.invalid' then raise exception '교사 계정으로 로그인해 주세요'; end if;
 perform pg_advisory_xact_lock(1920238174);
 select n::text into new_code from generate_series(1000,9999) n where not exists(select 1 from public.classrooms cl where cl.code=n::text) order by random() limit 1;
 if new_code is null then raise exception '사용 가능한 학급 코드가 없습니다'; end if;
 insert into public.classrooms(owner_id,name,code,auth_prefix,currency) values(auth.uid(),trim(p_name),new_code,new_code,trim(p_currency)) returning id into c;
 insert into public.announcements(class_id,title,body) values(c,'우리 반 경제생활에 오신 것을 환영해요!','학급 화폐로 벌고, 모으고, 함께 배우는 작은 경제를 시작해요. 모든 거래는 교육용 모의 활동입니다.');
 return c;
end $body$;
-- This lookup returns a synthetic login address, never a student's actual email or existence.
create function economy_private.student_login_email(p_code text,p_username text) returns text language plpgsql stable security definer set search_path='' as $body$
declare prefix text; begin
 if p_code !~ '^[0-9]{4}$' or lower(p_username) !~ '^[a-z0-9_]{2,24}$' then raise exception '학급 코드와 아이디를 확인해 주세요'; end if;
 select auth_prefix into prefix from public.classrooms where code=p_code;
 if prefix is null then raise exception '학급 코드와 아이디를 확인해 주세요'; end if;
 return prefix||'.'||lower(p_username)||'@students.invalid';
end $body$;
create function public.student_login_email(p_code text,p_username text) returns text language sql stable security invoker set search_path='' as $body$ select economy_private.student_login_email(p_code,p_username); $body$;
grant usage on schema economy_private to anon;
revoke all on function economy_private.student_login_email(text,text),public.student_login_email(text,text) from public;
grant execute on function economy_private.student_login_email(text,text),public.student_login_email(text,text) to anon,authenticated;

alter function economy_private.economy_action(uuid,text,jsonb,uuid) rename to base_economy_action;
revoke all on function economy_private.base_economy_action(uuid,text,jsonb,uuid) from public,anon,authenticated;
create function economy_private.economy_action(p_class uuid,p_action text,p_data jsonb,p_request uuid) returns jsonb language plpgsql security definer set search_path='' as $body$
declare v_actor uuid:=auth.uid(); v_result jsonb; m public.members%rowtype; v_amount bigint; v_tax_bp bigint; v_tax bigint; v_kind text; v_memo text; v_count integer:=0;
begin
 if p_action<>'extra_pay' then return economy_private.base_economy_action(p_class,p_action,p_data,p_request); end if;
 if v_actor is null or not economy_private.teacher(p_class) then raise exception '담당 교사만 지급할 수 있습니다'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_class::text,0));
 select r.result into v_result from economy_private.requests r where r.actor=v_actor and request_id=p_request;
 if found then return v_result; end if;
 v_amount:=(p_data->>'amount')::bigint; v_tax_bp:=(p_data->>'tax_bp')::bigint;
 v_kind:=p_data->>'kind'; v_memo:=trim(p_data->>'memo');
 if v_amount is null or v_amount not between 1 and 1000000 or v_tax_bp is null or v_tax_bp not between 0 and 10000 or v_kind is null or v_kind not in ('bonus','extra_salary') or v_memo is null or length(v_memo) not between 1 and 100 then raise exception '지급 종류, 금액, 세율과 지급 이유를 확인해 주세요'; end if;
 v_tax:=v_amount*v_tax_bp/10000;
 for m in select * from public.members where class_id=p_class and active and (nullif(p_data->>'user_id','') is null or user_id=(p_data->>'user_id')::uuid) loop
  perform economy_private.money(p_class,m.user_id,v_amount,v_kind,(case when v_kind='bonus' then '보너스 · ' else '수시 급여 · ' end)||v_memo);
  if v_tax>0 then perform economy_private.money(p_class,m.user_id,-v_tax,'tax','수시 급여 원천징수 · '||v_memo); end if;
  update public.classrooms set treasury=treasury+v_tax where id=p_class;
  v_count:=v_count+1;
 end loop;
 if v_count=0 then raise exception '지급할 활동 학생이 없습니다'; end if;
 v_result:=jsonb_build_object('ok',true,'paid_count',v_count,'amount_per_student',v_amount,'tax_per_student',v_tax);
 insert into economy_private.requests values(v_actor,p_request,v_result);
 return v_result;
end $body$;
revoke all on function economy_private.economy_action(uuid,text,jsonb,uuid) from public,anon;
grant execute on function economy_private.economy_action(uuid,text,jsonb,uuid) to authenticated;
