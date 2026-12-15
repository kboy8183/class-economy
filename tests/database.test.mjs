import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile,readdir} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';

test('Postgres transactions, permissions and classroom economy', {skip:!process.env.PGLITE_MODULE}, async t=>{
 const {PGlite}=await import(process.env.PGLITE_MODULE);
 const db=new PGlite();
 await db.exec(`create role anon; create role authenticated; create role service_role bypassrls;
 create schema auth; create table auth.users(id uuid primary key);
 create function auth.uid() returns uuid language sql stable as $$ select (nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub')::uuid $$;
 create function auth.jwt() returns jsonb language sql stable as $$ select nullif(current_setting('request.jwt.claims',true),'')::jsonb $$;
 grant usage on schema auth to authenticated; grant execute on all functions in schema auth to authenticated;`);
 const migrationDir=new URL('../supabase/migrations/',import.meta.url);
 const legacyOwner=randomUUID();let legacyClass;
 for(const file of (await readdir(migrationDir)).filter(f=>f.endsWith('.sql')).sort()){
  if(file.includes('four_digit_extra_pay')){
   await db.query('insert into auth.users values($1)',[legacyOwner]);
   legacyClass=(await db.query("insert into public.classrooms(owner_id,name,code) values($1,'기존 학급','legacy01') returning id",[legacyOwner])).rows[0].id;
  }
  await db.exec(await readFile(new URL(file,migrationDir),'utf8'));
 }
 await t.test('four digit codes preserve existing student auth identities',async()=>{
  const legacy=(await db.query('select code,auth_prefix from public.classrooms where id=$1',[legacyClass])).rows[0];
  assert.match(legacy.code,/^[0-9]{4}$/);assert.equal(legacy.auth_prefix,'legacy01');
  await db.exec('set role anon');
  assert.equal((await db.query('select public.student_login_email($1,$2) email',[legacy.code,'Student_1'])).rows[0].email,'legacy01.student_1@students.invalid');
  await assert.rejects(db.query("select public.student_login_email('123','aa')"),/학급 코드/);
  await assert.rejects(db.query("select * from public.members"),/permission denied/);
  await db.exec('reset role');
 });
 const teacher=randomUUID(),other=randomUUID(),s1=randomUUID(),s2=randomUUID();
 for(const id of [teacher,other,s1,s2])await db.query('insert into auth.users values($1)',[id]);
 const login=async(id,email)=>{await db.exec('reset role');await db.query("select set_config('request.jwt.claims',$1,false)",[JSON.stringify({sub:id,email})]);await db.exec('set role authenticated');};
 const admin=()=>db.exec('reset role');
 await login(teacher,'teacher@example.test');
 const c=(await db.query("select public.create_class('테스트 반','미소') id")).rows[0].id;
 await login(other,'other@example.test');
 const c2=(await db.query("select public.create_class('다른 반','씨앗') id")).rows[0].id;
 await admin();
 await db.query("insert into public.members(user_id,class_id,username,name,salary) values($1,$3,'aa','학생가',100),($2,$3,'bb','학생나',120)",[s1,s2,c]);
 const rpc=async(action,data,req=randomUUID(),classId=c)=>(await db.query('select public.economy_action($1,$2,$3::jsonb,$4)',[classId,action,JSON.stringify(data),req])).rows;
 const balance=async(id)=>{await admin();return Number((await db.query('select balance from public.members where user_id=$1',[id])).rows[0].balance);};
 await t.test('student cannot read other student or change money directly',async()=>{
  await login(s1,'code.aa@students.invalid');
  assert.equal((await db.query('select * from public.members')).rows.length,1);
  await assert.rejects(db.query('update public.members set balance=1000000'),/permission denied/);
  await assert.rejects(rpc('tax',{amount:1}),/교사만/);
  await assert.rejects(rpc('buy',{id:randomUUID()},randomUUID(),c2),/접근 권한/);
  await assert.rejects(db.query("select public.create_class('탈출','미소')"),/교사 계정/);
 });
 await t.test('payroll calculates tax and prevents monthly duplicates',async()=>{
  await login(teacher,'teacher@example.test');
  await rpc('payroll',{period:'2026-12',tax_bp:1000});
  await rpc('payroll',{period:'2026-12',tax_bp:1000});
  assert.equal(await balance(s1),90);assert.equal(await balance(s2),108);
  assert.equal(Number((await db.query('select treasury from public.classrooms where id=$1',[c])).rows[0].treasury),22);
 });
 let product,company,bank;
 await t.test('teacher creates products, bank products and companies',async()=>{
  await login(teacher,'teacher@example.test');
  await rpc('product',{name:'문구',description:'연필',emoji:'✏️',price:30,stock:1});
  await rpc('bank_product',{name:'예금',kind:'deposit',rate_bp:1000,duration_days:1,interval_days:1,installment:5});
  await rpc('company',{name:'초록',description:'에너지',emoji:'🌱',price:10});
  product=(await db.query('select id from public.products')).rows[0].id;
  company=(await db.query('select id from public.companies')).rows[0].id;
  bank=(await db.query('select id from public.bank_products')).rows[0].id;
 });
 await t.test('purchase, replay and oversold stock are atomic',async()=>{
  await login(s1,'code.aa@students.invalid');const req=randomUUID();
  await rpc('buy',{id:product,expected_price:30},req);await rpc('buy',{id:product,expected_price:30},req);
  assert.equal(await balance(s1),60);
  await login(s2,'code.bb@students.invalid');await assert.rejects(rpc('buy',{id:product,expected_price:30}),/품절/);
  assert.equal(await balance(s2),108);
 });
 await t.test('deposit, stock purchase, oversell rejection and sell',async()=>{
  await login(s1,'code.aa@students.invalid');await rpc('open_deposit',{id:bank,amount:40});
  await rpc('trade',{id:company,quantity:2,expected_price:10,reason:'친환경 기술'});
  await assert.rejects(rpc('trade',{id:company,quantity:-3,expected_price:10,reason:'과도한 매도'}),/부족/);
  assert.equal(await balance(s1),0);
  await login(s1,'code.aa@students.invalid');await rpc('trade',{id:company,quantity:-1,expected_price:10,reason:'분산 투자'});
  assert.equal(await balance(s1),10);
 });
 await t.test('insufficient tax rolls back the entire class operation',async()=>{
  await login(teacher,'teacher@example.test');await assert.rejects(rpc('tax',{amount:20,memo:'테스트 징수'}),/잔액/);
  assert.equal(await balance(s1),10);assert.equal(await balance(s2),108);
 });
 await t.test('mature deposit pays integer interest once',async()=>{
  await admin();await db.query("update public.deposits set matures_at=now()-interval '1 day'");
  const id=(await db.query('select id from public.deposits')).rows[0].id;
  await login(s1,'code.aa@students.invalid');await rpc('close_deposit',{id});
  await assert.rejects(rpc('close_deposit',{id}),/계좌가 없습니다/);
  assert.equal(await balance(s1),54);
 });
 await t.test('savings schedule rejects early payment and rewards completed installments',async()=>{
  await login(teacher,'teacher@example.test');await rpc('bank_product',{name:'적금',kind:'saving',rate_bp:1000,duration_days:3,interval_days:1,installment:10});
  const b=(await db.query("select id from public.bank_products where kind='saving'")).rows[0].id;
  await login(s2,'code.bb@students.invalid');await rpc('open_deposit',{id:b});
  const d=(await db.query("select id from public.deposits where kind='saving'")).rows[0].id;
  await assert.rejects(rpc('contribute',{id:d}),/납입일/);
  for(let i=0;i<2;i++){await admin();await db.query("update public.deposits set last_payment=now()-interval '2 day' where id=$1",[d]);await login(s2,'code.bb@students.invalid');await rpc('contribute',{id:d});}
  assert.equal(await balance(s2),78);
  await admin();await db.query("update public.deposits set matures_at=now()-interval '1 day' where id=$1",[d]);
  await login(s2,'code.bb@students.invalid');await rpc('close_deposit',{id:d});assert.equal(await balance(s2),111);
  await login(s2,'code.bb@students.invalid');await rpc('open_deposit',{id:b});
  const incomplete=(await db.query('select id from public.deposits where closed_at is null')).rows[0].id;
  await admin();await db.query("update public.deposits set matures_at=now()-interval '1 day' where id=$1",[incomplete]);
  await login(s2,'code.bb@students.invalid');await rpc('close_deposit',{id:incomplete});assert.equal(await balance(s2),111);
 });
 await t.test('price changes publish news and reject stale quotes',async()=>{
  await login(teacher,'teacher@example.test');await rpc('price',{id:company,price:12,note:'새로운 기술 발표'});
  await login(s1,'code.aa@students.invalid');await assert.rejects(rpc('trade',{id:company,quantity:1,expected_price:10,reason:'오래된 가격'}),/주가가 바뀌/);
  await rpc('trade',{id:company,quantity:1,expected_price:12,reason:'기술 발표 확인'});assert.equal(await balance(s1),42);
 });
 await t.test('extra pay supports repeated bonuses, individual targets, taxes and idempotency',async()=>{
  await login(teacher,'teacher@example.test');const req=randomUUID();
  const payload={user_id:s1,kind:'bonus',amount:25,tax_bp:2000,memo:'행사 준비'};
  await rpc('extra_pay',payload,req);await rpc('extra_pay',payload,req);assert.equal(await balance(s1),62);assert.equal(await balance(s2),111);
  await login(teacher,'teacher@example.test');await rpc('extra_pay',payload);assert.equal(await balance(s1),82);
  await login(teacher,'teacher@example.test');await rpc('extra_pay',{kind:'extra_salary',amount:10,tax_bp:0,memo:'추가 역할 수행'});
  assert.equal(await balance(s1),92);assert.equal(await balance(s2),121);
  await login(s1,'code.aa@students.invalid');await assert.rejects(rpc('extra_pay',payload),/담당 교사/);
  await login(other,'other@example.test');await assert.rejects(rpc('extra_pay',payload),/담당 교사/);
  await login(teacher,'teacher@example.test');await assert.rejects(rpc('extra_pay',{...payload,amount:-5}),/금액/);
  assert.equal((await db.query('select salary from public.members where user_id=$1',[s1])).rows[0].salary,100);
 });
 await t.test('student records stay private; disabled accounts lose access',async()=>{
  await login(s2,'code.bb@students.invalid');assert.equal((await db.query("select * from public.orders")).rows.length,0);
  await login(other,'other@example.test');assert.equal((await db.query('select * from public.members')).rows.length,0);
  await admin();await db.query('update public.members set active=false where user_id=$1',[s1]);
  await login(s1,'code.aa@students.invalid');assert.equal((await db.query('select * from public.entries')).rows.length,0);
  await assert.rejects(rpc('trade',{id:company,quantity:1,expected_price:10,reason:'사용 중지 테스트'}),/접근 권한/);
 });
 await db.close();
});
