-- Virtual classroom currency only. All money mutations run atomically under a class lock.
create schema if not exists economy_private;
revoke all on schema economy_private from public, anon, authenticated;
create table public.classrooms (
 id uuid primary key default gen_random_uuid(), owner_id uuid not null references auth.users(id),
 name text not null check(length(name) between 1 and 60), code text unique not null check(code ~ '^[a-z0-9]{8}$'),
 currency text not null default '미소' check(length(currency) between 1 and 10), treasury bigint not null default 0 check(treasury>=0),
 created_at timestamptz not null default now(), unique(owner_id)
);
create table public.members (
 user_id uuid primary key references auth.users(id) on delete cascade, class_id uuid not null references public.classrooms(id),
 username text not null check(username ~ '^[a-z0-9_]{2,24}$'), name text not null check(length(name) between 1 and 40),
 job text not null default '학급 시민' check(length(job)<=50), salary bigint not null default 100 check(salary between 0 and 1000000),
 balance bigint not null default 0 check(balance between 0 and 1000000000), active boolean not null default true,
 unique(class_id,username)
);
create table public.entries (
 id uuid primary key default gen_random_uuid(), class_id uuid not null references public.classrooms(id),
 user_id uuid not null references public.members(user_id), amount bigint not null, balance_after bigint not null,
 kind text not null, memo text not null, created_at timestamptz not null default now()
);
create index entries_member_date on public.entries(user_id,created_at desc);
create table public.products (
 id uuid primary key default gen_random_uuid(), class_id uuid not null references public.classrooms(id), name text not null check(length(name) between 1 and 70),
 description text not null default '' check(length(description)<=500), emoji text not null default '🎁' check(length(emoji)<=12),
 price bigint not null check(price between 1 and 1000000), stock integer not null check(stock between 0 and 100000), active boolean not null default true
);
create table public.orders (
 id uuid primary key default gen_random_uuid(), class_id uuid not null references public.classrooms(id), user_id uuid not null references public.members(user_id),
 product_id uuid not null references public.products(id), product_name text not null, price bigint not null, fulfilled boolean not null default false, created_at timestamptz not null default now()
);
create table public.bank_products (
 id uuid primary key default gen_random_uuid(), class_id uuid not null references public.classrooms(id), name text not null check(length(name) between 1 and 70),
 kind text not null check(kind in ('deposit','saving')), rate_bp integer not null check(rate_bp between 0 and 10000),
 duration_days integer not null check(duration_days between 1 and 365), installment bigint not null default 10 check(installment between 1 and 1000000),
 interval_days integer not null default 7 check(interval_days between 1 and 365), active boolean not null default true
);
create table public.deposits (
 id uuid primary key default gen_random_uuid(), class_id uuid not null references public.classrooms(id), user_id uuid not null references public.members(user_id),
 product_id uuid not null references public.bank_products(id), name text not null, kind text not null, rate_bp integer not null,
 installment bigint not null, interval_days integer not null, duration_days integer not null,
 principal bigint not null check(principal>0), paid_count integer not null default 1, last_payment timestamptz not null default now(),
 opened_at timestamptz not null default now(), matures_at timestamptz not null, closed_at timestamptz
);
create table public.companies (
 id uuid primary key default gen_random_uuid(), class_id uuid not null references public.classrooms(id), name text not null check(length(name) between 1 and 60),
 description text not null default '' check(length(description)<=500), emoji text not null default '🌱' check(length(emoji)<=12),
 price bigint not null check(price between 1 and 1000000), previous_price bigint not null check(previous_price>0), active boolean not null default true
);
create table public.price_history (
 id uuid primary key default gen_random_uuid(), class_id uuid not null references public.classrooms(id), company_id uuid not null references public.companies(id),
 price bigint not null, note text not null check(length(note) between 1 and 300), created_at timestamptz not null default now()
);
create table public.holdings (
 class_id uuid not null references public.classrooms(id), user_id uuid not null references public.members(user_id), company_id uuid not null references public.companies(id),
 quantity integer not null check(quantity between 0 and 1000000), cost bigint not null check(cost>=0), primary key(user_id,company_id)
);
create table public.stock_trades (
 id uuid primary key default gen_random_uuid(), class_id uuid not null references public.classrooms(id), user_id uuid not null references public.members(user_id),
 company_id uuid not null references public.companies(id), quantity integer not null, price bigint not null, reason text not null check(length(reason) between 3 and 300), created_at timestamptz not null default now()
);
create table public.announcements (
 id uuid primary key default gen_random_uuid(), class_id uuid not null references public.classrooms(id), title text not null check(length(title) between 1 and 100),
 body text not null check(length(body)<=2000), created_at timestamptz not null default now()
);
create table economy_private.requests(actor uuid not null, request_id uuid not null, result jsonb not null, primary key(actor,request_id));
create table economy_private.payroll(class_id uuid not null, user_id uuid not null, period text not null, primary key(class_id,user_id,period));

create function economy_private.teacher(c uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.classrooms where id=c and owner_id=auth.uid()); $$;
create function economy_private.access(c uuid) returns boolean language sql stable security definer set search_path='' as $$
 select economy_private.teacher(c) or exists(select 1 from public.members where class_id=c and user_id=auth.uid() and active); $$;
create function economy_private.own_record(c uuid,u uuid) returns boolean language sql stable security definer set search_path='' as $$
 select economy_private.teacher(c) or (auth.uid()=u and exists(select 1 from public.members where class_id=c and user_id=u and active)); $$;
grant usage on schema economy_private to authenticated;
revoke all on all functions in schema economy_private from public,anon,authenticated;
grant execute on function economy_private.teacher(uuid),economy_private.access(uuid),economy_private.own_record(uuid,uuid) to authenticated;

alter table public.classrooms enable row level security;
create policy classroom_read on public.classrooms for select to authenticated using(economy_private.access(id));
do $$ declare t text; begin
 foreach t in array array['members','entries','orders','deposits','holdings','stock_trades'] loop
 execute format('alter table public.%I enable row level security',t);
 execute format('create policy own_read on public.%I for select to authenticated using(economy_private.own_record(class_id,user_id))',t);
 end loop;
 foreach t in array array['products','bank_products','companies','price_history','announcements'] loop
 execute format('alter table public.%I enable row level security',t);
 execute format('create policy class_read on public.%I for select to authenticated using(economy_private.access(class_id))',t);
 end loop;
end $$;
revoke all on public.classrooms,public.members,public.entries,public.products,public.orders,public.bank_products,public.deposits,public.companies,public.price_history,public.holdings,public.stock_trades,public.announcements from anon,authenticated;
grant select on public.classrooms,public.members,public.entries,public.products,public.orders,public.bank_products,public.deposits,public.companies,public.price_history,public.holdings,public.stock_trades,public.announcements to authenticated;

create function economy_private.money(c uuid,u uuid,a bigint,k text,m text) returns void language plpgsql security definer set search_path='' as $$
declare b bigint; begin
 update public.members set balance=balance+a where user_id=u and class_id=c and active returning balance into b;
 if b is null then raise exception '학생 계정을 확인해 주세요'; end if;
 insert into public.entries(class_id,user_id,amount,balance_after,kind,memo) values(c,u,a,b,k,m);
end $$;
revoke all on function economy_private.money(uuid,uuid,bigint,text,text) from public,anon,authenticated;

create function public.create_class(p_name text,p_currency text default '미소') returns uuid language plpgsql security definer set search_path='' as $$
declare c uuid; begin
 if auth.uid() is null or coalesce(auth.jwt()->>'email','')='' or auth.jwt()->>'email' like '%@students.invalid' then raise exception '교사 계정으로 로그인해 주세요'; end if;
 insert into public.classrooms(owner_id,name,code,currency) values(auth.uid(),trim(p_name),substr(replace(gen_random_uuid()::text,'-',''),1,8),trim(p_currency)) returning id into c;
 insert into public.announcements(class_id,title,body) values(c,'우리 반 경제생활에 오신 것을 환영해요!','학급 화폐로 벌고, 모으고, 함께 배우는 작은 경제를 시작해요. 모든 거래는 교육용 모의 활동입니다.');
 return c;
end $$;
revoke all on function public.create_class(text,text) from public,anon;
grant execute on function public.create_class(text,text) to authenticated;

create function public.economy_action(p_class uuid,p_action text,p_data jsonb,p_request uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare
 v_actor uuid:=auth.uid(); teacher boolean; result jsonb; target uuid; n bigint; tax bigint; qty integer; total bigint; expected bigint;
 m public.members%rowtype; pr public.products%rowtype; bp public.bank_products%rowtype; dp public.deposits%rowtype; co public.companies%rowtype; ho public.holdings%rowtype;
begin
 if v_actor is null then raise exception '로그인이 필요합니다'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_class::text,0));
 if not economy_private.access(p_class) then raise exception '학급 접근 권한이 없습니다'; end if;
 select r.result into result from economy_private.requests r where r.actor=v_actor and request_id=p_request;
 if found then return result; end if;
 teacher:=economy_private.teacher(p_class);
 if p_action in ('member','payroll','tax','product','bank_product','company','price','fulfill','announcement') and not teacher then raise exception '교사만 실행할 수 있습니다'; end if;
 if p_action in ('buy','open_deposit','contribute','close_deposit','trade') and teacher then raise exception '학생 계정에서 이용해 주세요'; end if;
 if p_action='member' then
  update public.members set name=trim(p_data->>'name'),job=trim(p_data->>'job'),salary=(p_data->>'salary')::bigint,active=(p_data->>'active')::boolean where class_id=p_class and user_id=(p_data->>'user_id')::uuid;
  if not found then raise exception '학생이 없습니다'; end if;
 elsif p_action='payroll' then
  if coalesce(p_data->>'period','') !~ '^\d{4}-\d{2}$' then raise exception '급여 월을 확인해 주세요'; end if;
  tax:=(p_data->>'tax_bp')::bigint;
  if tax is null or tax not between 0 and 10000 then raise exception '세율은 0~100%%입니다'; end if;
  for m in select * from public.members where class_id=p_class and active and (nullif(p_data->>'user_id','') is null or user_id=(p_data->>'user_id')::uuid) loop
   insert into economy_private.payroll values(p_class,m.user_id,p_data->>'period') on conflict do nothing;
   if found then
    n:=m.salary*tax/10000;
    perform economy_private.money(p_class,m.user_id,m.salary,'salary',(p_data->>'period')||' 월급');
    if n>0 then perform economy_private.money(p_class,m.user_id,-n,'tax','월급 원천징수'); end if;
    update public.classrooms set treasury=treasury+n where id=p_class;
   end if;
  end loop;
 elsif p_action='tax' then
  n:=(p_data->>'amount')::bigint;
  if n is null or n not between 1 and 1000000 then raise exception '세금 금액을 확인해 주세요'; end if;
  for m in select * from public.members where class_id=p_class and active and (nullif(p_data->>'user_id','') is null or user_id=(p_data->>'user_id')::uuid) loop
   if m.balance<n then raise exception '잔액이 부족한 학생이 있어 징수하지 않았습니다'; end if;
   perform economy_private.money(p_class,m.user_id,-n,'tax',coalesce(nullif(trim(p_data->>'memo'),''),'학급 세금'));
   update public.classrooms set treasury=treasury+n where id=p_class;
  end loop;
 elsif p_action='product' then
  if nullif(p_data->>'id','') is null then
   insert into public.products(class_id,name,description,emoji,price,stock) values(p_class,trim(p_data->>'name'),p_data->>'description',p_data->>'emoji',(p_data->>'price')::bigint,(p_data->>'stock')::integer);
  else
   update public.products set name=trim(p_data->>'name'),description=p_data->>'description',emoji=p_data->>'emoji',price=(p_data->>'price')::bigint,stock=(p_data->>'stock')::integer,active=(p_data->>'active')::boolean where id=(p_data->>'id')::uuid and class_id=p_class;
  end if;
 elsif p_action='buy' then
  select * into pr from public.products where id=(p_data->>'id')::uuid and class_id=p_class and active and stock>0;
  if not found then raise exception '상품이 품절되었거나 판매 중이 아닙니다'; end if;
  if pr.price<>(p_data->>'expected_price')::bigint then raise exception '가격이 변경되었습니다. 새로 확인해 주세요'; end if;
  perform economy_private.money(p_class,v_actor,-pr.price,'purchase',pr.name||' 구매');
  update public.products set stock=stock-1 where id=pr.id;
  insert into public.orders(class_id,user_id,product_id,product_name,price) values(p_class,v_actor,pr.id,pr.name,pr.price);
 elsif p_action='fulfill' then
  update public.orders set fulfilled=true where id=(p_data->>'id')::uuid and class_id=p_class;
 elsif p_action='bank_product' then
  if nullif(p_data->>'id','') is null then
   insert into public.bank_products(class_id,name,kind,rate_bp,duration_days,installment,interval_days) values(p_class,trim(p_data->>'name'),p_data->>'kind',(p_data->>'rate_bp')::integer,(p_data->>'duration_days')::integer,(p_data->>'installment')::bigint,(p_data->>'interval_days')::integer);
  else update public.bank_products set active=(p_data->>'active')::boolean where id=(p_data->>'id')::uuid and class_id=p_class; end if;
 elsif p_action='open_deposit' then
  select * into bp from public.bank_products where id=(p_data->>'id')::uuid and class_id=p_class and active;
  if not found then raise exception '판매 중인 상품이 아닙니다'; end if;
  n:=case when bp.kind='saving' then bp.installment else (p_data->>'amount')::bigint end;
  if n is null or n not between 1 and 1000000 then raise exception '가입 금액을 확인해 주세요'; end if;
  perform economy_private.money(p_class,v_actor,-n,'deposit',bp.name||' 가입');
  insert into public.deposits(class_id,user_id,product_id,name,kind,rate_bp,installment,interval_days,duration_days,principal,matures_at)
  values(p_class,v_actor,bp.id,bp.name,bp.kind,bp.rate_bp,bp.installment,bp.interval_days,bp.duration_days,n,now()+make_interval(days=>bp.duration_days));
 elsif p_action in ('contribute','close_deposit') then
  select * into dp from public.deposits where id=(p_data->>'id')::uuid and class_id=p_class and user_id=v_actor and closed_at is null;
  if not found then raise exception '진행 중인 계좌가 없습니다'; end if;
  expected:=ceil(dp.duration_days::numeric/dp.interval_days);
  if p_action='contribute' then
   if dp.kind<>'saving' or now()>=dp.matures_at or dp.paid_count>=expected or now()<dp.last_payment+make_interval(days=>dp.interval_days) then raise exception '아직 납입일이 아니거나 납입이 끝났습니다'; end if;
   perform economy_private.money(p_class,v_actor,-dp.installment,'deposit',dp.name||' 적금 납입');
   update public.deposits set principal=principal+dp.installment,paid_count=paid_count+1,last_payment=now() where id=dp.id;
  else
   n:=case when now()>=dp.matures_at and (dp.kind='deposit' or dp.paid_count>=expected) then dp.principal*dp.rate_bp/10000 else 0 end;
   perform economy_private.money(p_class,v_actor,dp.principal+n,'withdrawal',dp.name||case when n>0 then ' 만기 수령' else ' 해지 (이자 없음)' end);
   update public.deposits set closed_at=now() where id=dp.id;
  end if;
 elsif p_action='company' then
  insert into public.companies(class_id,name,description,emoji,price,previous_price) values(p_class,trim(p_data->>'name'),p_data->>'description',p_data->>'emoji',(p_data->>'price')::bigint,(p_data->>'price')::bigint) returning * into co;
  insert into public.price_history(class_id,company_id,price,note) values(p_class,co.id,co.price,'우리 반 시장에 상장했어요');
 elsif p_action='price' then
  update public.companies set previous_price=price,price=(p_data->>'price')::bigint where id=(p_data->>'id')::uuid and class_id=p_class returning * into co;
  if not found then raise exception '회사를 찾을 수 없습니다'; end if;
  insert into public.price_history(class_id,company_id,price,note) values(p_class,co.id,co.price,trim(p_data->>'note'));
 elsif p_action='trade' then
  select * into co from public.companies where id=(p_data->>'id')::uuid and class_id=p_class and active;
  if not found then raise exception '거래 가능한 회사가 아닙니다'; end if;
  if co.price<>(p_data->>'expected_price')::bigint then raise exception '주가가 바뀌었어요. 다시 확인해 주세요'; end if;
  qty:=(p_data->>'quantity')::integer;
  if qty is null or qty=0 or abs(qty)>10000 then raise exception '수량은 1~10,000주입니다'; end if;
  total:=co.price*qty;
  select * into ho from public.holdings where user_id=v_actor and company_id=co.id;
  if qty<0 and (ho.quantity is null or ho.quantity < -qty) then raise exception '보유 주식이 부족합니다'; end if;
  perform economy_private.money(p_class,v_actor,-total,'stock',co.name||case when qty>0 then ' 매수 ' else ' 매도 ' end||abs(qty)||'주');
  if qty>0 then
   insert into public.holdings(class_id,user_id,company_id,quantity,cost) values(p_class,v_actor,co.id,qty,total) on conflict(user_id,company_id) do update set quantity=public.holdings.quantity+qty,cost=public.holdings.cost+total;
  else update public.holdings set cost=case when quantity+qty=0 then 0 else cost*(quantity+qty)/quantity end,quantity=quantity+qty where user_id=v_actor and company_id=co.id; end if;
  insert into public.stock_trades(class_id,user_id,company_id,quantity,price,reason) values(p_class,v_actor,co.id,qty,co.price,trim(p_data->>'reason'));
 elsif p_action='announcement' then
  insert into public.announcements(class_id,title,body) values(p_class,trim(p_data->>'title'),trim(p_data->>'body'));
 else raise exception '지원하지 않는 작업입니다'; end if;
 result:=jsonb_build_object('ok',true);
 insert into economy_private.requests values(v_actor,p_request,result);
 return result;
exception when check_violation then raise exception '잔액이 부족하거나 입력값이 허용 범위를 벗어났습니다';
end $$;
revoke all on function public.economy_action(uuid,text,jsonb,uuid) from public,anon;
grant execute on function public.economy_action(uuid,text,jsonb,uuid) to authenticated;

-- No direct table writes for browsers. The verified Edge Function alone creates students.
create index members_class on public.members(class_id);
create index products_class on public.products(class_id);
create index bank_products_class on public.bank_products(class_id);
create index companies_class on public.companies(class_id);
create index orders_class_date on public.orders(class_id,created_at desc);
create index deposits_user on public.deposits(user_id);
create index holdings_company on public.holdings(company_id);
create index trades_user on public.stock_trades(user_id,created_at desc);
create index history_class_date on public.price_history(class_id,created_at desc);
create index announcements_class_date on public.announcements(class_id,created_at desc);
