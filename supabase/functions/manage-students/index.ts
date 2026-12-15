// No client-supplied role is trusted. Authentication is verified with Auth /user.
const cors={'Access-Control-Allow-Origin':'*','Access-Control-Allow-Headers':'authorization, apikey, content-type, x-client-info','Access-Control-Allow-Methods':'POST, OPTIONS'};
const respond=(status:number,value:unknown)=>new Response(JSON.stringify(value),{status,headers:{...cors,'Content-Type':'application/json'}});
Deno.serve(async(req:Request)=>{
 if(req.method==='OPTIONS')return new Response('ok',{headers:cors});
 if(req.method!=='POST')return respond(405,{error:'POST only'});
 const url=Deno.env.get('SUPABASE_URL')!,secret=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
 const adminHeaders={apikey:secret,Authorization:`Bearer ${secret}`,'Content-Type':'application/json'};
 const rest=async(path:string,init:RequestInit={})=>{const r=await fetch(url+path,{...init,headers:{...adminHeaders,...init.headers}});const body=await r.json().catch(()=>null);if(!r.ok)throw Error(body?.msg||body?.message||'요청을 처리하지 못했습니다');return body;};
 try{
  const auth=req.headers.get('Authorization');if(!auth?.startsWith('Bearer '))return respond(401,{error:'로그인이 필요합니다'});
  const identity=await fetch(url+'/auth/v1/user',{headers:{apikey:secret,Authorization:auth}});
  if(!identity.ok)return respond(401,{error:'로그인을 다시 해 주세요'});
  const user=await identity.json();
  const data=await req.json();
  const classes=await rest(`/rest/v1/classrooms?id=eq.${encodeURIComponent(data.class_id)}&owner_id=eq.${user.id}&select=id,code,auth_prefix`);
  if(classes.length!==1)return respond(403,{error:'담당 교사만 계정을 관리할 수 있습니다'});
  const cls=classes[0];
  if(data.action==='create'){
   const username=String(data.username||'').trim().toLowerCase(),name=String(data.name||'').trim(),password=String(data.password||'');
   if(!/^[a-z0-9_]{2,24}$/.test(username)||name.length<1||name.length>40||password.length<10||password.length>128)return respond(400,{error:'아이디는 영문 소문자·숫자·밑줄 2~24자, 비밀번호는 10자 이상입니다'});
   const salary=Number(data.salary);if(!Number.isInteger(salary)||salary<0||salary>1000000)return respond(400,{error:'월급을 확인해 주세요'});
   const created=await rest('/auth/v1/admin/users',{method:'POST',body:JSON.stringify({email:`${cls.auth_prefix||cls.code}.${username}@students.invalid`,password,email_confirm:true,user_metadata:{display_name:name}})});
   try{await rest('/rest/v1/members',{method:'POST',body:JSON.stringify({user_id:created.id,class_id:cls.id,username,name,salary,job:String(data.job||'학급 시민').slice(0,50)})});}
   catch(e){await rest(`/auth/v1/admin/users/${created.id}`,{method:'DELETE'});throw e;}
   return respond(200,{ok:true,username,class_code:cls.code});
  }
  if(data.action==='reset'){
   const members=await rest(`/rest/v1/members?class_id=eq.${cls.id}&user_id=eq.${encodeURIComponent(data.user_id)}&select=user_id`);
   if(members.length!==1)return respond(404,{error:'학생을 찾을 수 없습니다'});
   const password=String(data.password||'');if(password.length<10||password.length>128)return respond(400,{error:'비밀번호는 10~128자입니다'});
   await rest(`/auth/v1/admin/users/${members[0].user_id}`,{method:'PUT',body:JSON.stringify({password})});
   return respond(200,{ok:true});
  }
  return respond(400,{error:'알 수 없는 작업입니다'});
 }catch(e){console.error('Student management failed:',e instanceof Error?e.message:'unknown');return respond(400,{error:e instanceof Error?e.message:'처리 실패'});}
});
