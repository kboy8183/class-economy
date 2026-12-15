import test from 'node:test';import assert from 'node:assert/strict';
test('student account endpoint verifies teacher identity and rolls back failed provisioning',async()=>{
 const originalFetch=globalThis.fetch;let handler;let authUser='teacher',failInsert=false,memberExists=true;const calls=[];
 globalThis.Deno={env:{get:name=>name==='SUPABASE_URL'?'https://unit-test.invalid':'test-server-secret'},serve:fn=>{handler=fn;}};
 globalThis.fetch=async(url,init={})=>{calls.push({url,init});const u=new URL(url);let value={};let status=200;
  if(u.pathname==='/auth/v1/user')value={id:authUser};
  else if(u.pathname==='/rest/v1/classrooms')value=authUser==='teacher'?[{id:'class',code:'1234',auth_prefix:'legacy01'}]:[];
  else if(u.pathname==='/auth/v1/admin/users')value={id:'new-student'};
  else if(u.pathname==='/rest/v1/members'&&init.method==='POST'){if(failInsert){value={message:'member insert failed'};status=400;}else value={};}
  else if(u.pathname==='/rest/v1/members')value=memberExists?[{user_id:'new-student'}]:[];
  return new Response(JSON.stringify(value),{status,headers:{'Content-Type':'application/json'}});
 };
 try{
  await import('../supabase/functions/manage-students/index.ts');
  const send=(body,token=true)=>handler(new Request('https://unit-test.invalid/functions/v1/manage-students',{method:'POST',headers:{'Content-Type':'application/json',...(token?{Authorization:'Bearer verified-in-auth'}:{})},body:JSON.stringify(body)}));
  assert.equal((await send({},false)).status,401);
  authUser='student';assert.equal((await send({class_id:'class',action:'create'})).status,403);
  authUser='teacher';const payload={class_id:'class',action:'create',username:'student01',name:'테스트 학생',salary:100,password:'Test-Password-123'};
  const success=await send(payload);assert.equal(success.status,200);
  const result=await success.json();assert.equal(result.class_code,'1234');assert.equal(JSON.stringify(result).includes(payload.password),false);
  const create=calls.find(c=>c.url.endsWith('/auth/v1/admin/users'));assert.equal(JSON.parse(create.init.body).email,'legacy01.student01@students.invalid');
  assert.equal((await send({...payload,username:'../escape'})).status,400);
  assert.equal((await send({...payload,password:'short'})).status,400);
  memberExists=false;assert.equal((await send({class_id:'class',action:'reset',user_id:'outside-class',password:'Long-Test-Password'})).status,404);
  failInsert=true;assert.equal((await send(payload)).status,400);
  assert.ok(calls.some(c=>c.url.endsWith('/auth/v1/admin/users/new-student')&&c.init.method==='DELETE'));
 }finally{globalThis.fetch=originalFetch;delete globalThis.Deno;}
});
