import { createClient } from 'npm:@supabase/supabase-js@2.120.0';
const headers={'Access-Control-Allow-Origin':'*','Access-Control-Allow-Headers':'authorization, apikey, content-type, x-client-info, x-bootstrap-key','Access-Control-Allow-Methods':'POST, OPTIONS','Content-Type':'application/json','Cache-Control':'no-store'};
const json=(value,status=200)=>new Response(JSON.stringify(value),{status,headers});
const admin=createClient(Deno.env.get('SUPABASE_URL'),Deno.env.get('SUPABASE_SERVICE_ROLE_KEY'),{auth:{persistSession:false,autoRefreshToken:false}});
const fail=(message,status=400)=>{throw Object.assign(new Error(message),{status})};
Deno.serve(async request=>{
 if(request.method==='OPTIONS')return new Response(null,{headers});
 if(request.method!=='POST')return json({error:'Метод не поддерживается.'},405);
 try{
  if(Number(request.headers.get('content-length')||0)>10000)fail('Слишком большой запрос.');
  const body=await request.json();let actor=null;
  if(body.action==='create'||body.action==='bootstrap'){
   if(!/^[a-z0-9][a-z0-9._-]{2,31}$/.test(body.login)||typeof body.name!=='string'||!body.name.trim()||body.name.length>80||!['manager','warehouse'].includes(body.role)||typeof body.password!=='string'||body.password.length<12||body.password.length>128)fail('Проверьте имя, логин, роль и пароль (не менее 12 символов).');
   if(body.action==='bootstrap'&&body.role!=='manager')fail('Первым создаётся менеджер.');
  }
  if(body.action==='bootstrap'){
   const key=request.headers.get('x-bootstrap-key')||'';
   if(key.length<32)fail('Нет доступа.',403);
   const {data:allowed,error}=await admin.rpc('service_bootstrap',{p_key:key});
   if(error||!allowed)fail('Первичная настройка недоступна.',403);
  }else{
   const bearer=request.headers.get('authorization')?.replace(/^Bearer\s+/i,'')||'';
   const {data:{user},error}=await admin.auth.getUser(bearer);
   if(error||!user)fail('Войдите в систему.',401);
   const {data:profile}=await admin.from('profiles').select('role,active,shop_access').eq('id',user.id).single();
   if(profile?.role!=='manager'||!profile.active||profile.shop_access!=='all')fail('Действие доступно менеджеру.',403);
   actor=user.id;
  }
  if(body.action==='create'||body.action==='bootstrap'){
   const {login,name,role,password}=body;
   const shop_access=role==='warehouse'?'all':body.action==='bootstrap'?'all':body.shop_access;
   if(!['all','showroom','padel'].includes(shop_access))fail('Выберите доступ к магазину.');
   if(!/^[a-z0-9][a-z0-9._-]{2,31}$/.test(login)||typeof name!=='string'||!name.trim()||name.length>80||!['manager','warehouse'].includes(role)||typeof password!=='string'||password.length<12||password.length>128)fail('Проверьте имя, логин, роль и пароль (не менее 12 символов).');
   if(body.action==='bootstrap'&&role!=='manager')fail('Первым создаётся менеджер.');
   const {data,error}=await admin.auth.admin.createUser({email:`${login}@showroom.invalid`,password,email_confirm:true,app_metadata:{staff_login:login,staff_name:name.trim(),staff_role:role,shop_access}});
   if(error){console.error(JSON.stringify({event:'staff_create_failed',code:error.code,status:error.status}));if(body.action==='bootstrap')await admin.rpc('service_restore_bootstrap',{p_key:request.headers.get('x-bootstrap-key')});fail(error.code==='email_exists'?'Этот логин уже занят.':`Не удалось создать сотрудника (${error.code||'auth_error'}). Проверьте логин и требования к паролю.`);}
   const {error:profileError}=await admin.from('profiles').upsert({id:data.user.id,login,name:name.trim(),role,shop_access,active:true});
   if(profileError){
    await admin.auth.admin.deleteUser(data.user.id);
    if(body.action==='bootstrap')await admin.rpc('service_restore_bootstrap',{p_key:request.headers.get('x-bootstrap-key')});
    fail('Не удалось создать профиль сотрудника. Повторите позже.');
   }
   return json({id:data.user.id,login,name,role});
  }
  if(body.action==='set_active'){
   if(typeof body.active!=='boolean')fail('Проверьте действие.');
   const {error}=await admin.rpc('service_set_staff_active',{p_id:body.id,p_active:body.active,p_actor:actor});
   if(error)fail(error.message);return json({ok:true});
  }
  if(body.action==='reset_password'){
   if(typeof body.password!=='string'||body.password.length<12||body.password.length>128)fail('Пароль: от 12 до 128 символов.');
   const {data:target}=await admin.from('profiles').select('id').eq('id',body.id).single();
   if(!target)fail('Сотрудник не найден.');
   const {error}=await admin.auth.admin.updateUserById(body.id,{password:body.password});
   if(error)fail('Не удалось изменить пароль.');return json({ok:true});
  }
  fail('Неизвестное действие.');
 }catch(error){return json({error:error.status?error.message:'Ошибка сервера. Повторите позже.'},error.status||500);}
});
