import {createClient} from 'npm:@supabase/supabase-js@2';
const cors={'Access-Control-Allow-Origin':Deno.env.get('APP_ORIGIN')||'http://localhost:5173','Access-Control-Allow-Headers':'authorization, x-client-info, apikey, content-type','Access-Control-Allow-Methods':'POST, OPTIONS'};
const reply=(body:object,status=200)=>new Response(JSON.stringify(body),{status,headers:{...cors,'Content-Type':'application/json'}});
Deno.serve(async(req)=>{
 if(req.method==='OPTIONS')return new Response(null,{headers:cors});
 if(req.method!=='POST')return reply({error:'Method not allowed'},405);
 const authorization=req.headers.get('Authorization');if(!authorization)return reply({error:'Unauthorized'},401);
 const url=Deno.env.get('SUPABASE_URL')!,anon=Deno.env.get('SUPABASE_ANON_KEY')!,secret=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
 const caller=createClient(url,anon,{global:{headers:{Authorization:authorization}},auth:{persistSession:false}});
 const {data:{user},error:authError}=await caller.auth.getUser();if(authError||!user)return reply({error:'Unauthorized'},401);
 const {data:profile}=await caller.from('profiles').select('role,active').eq('id',user.id).single();if(!profile?.active||profile.role!=='admin')return reply({error:'Forbidden'},403);
 let body;try{body=await req.json()}catch{return reply({error:'Invalid JSON'},400)}
 const {name,email,role,team_id}=body;
 if(typeof name!=='string'||name.trim().length<1||name.length>150||typeof email!=='string'||email.length>254||!/^\S+@\S+\.\S+$/.test(email)||!['staff','manager','admin'].includes(role)||(team_id!==null&&(typeof team_id!=='string'||!/^[0-9a-f-]{36}$/i.test(team_id))))return reply({error:'Invalid invitation'},400);
 const admin=createClient(url,secret,{auth:{persistSession:false,autoRefreshToken:false}});
 if(team_id){const {data}=await admin.from('teams').select('id').eq('id',team_id).maybeSingle();if(!data)return reply({error:'Unknown team'},400)}
 const {data,error}=await admin.auth.admin.inviteUserByEmail(email.trim().toLowerCase(),{redirectTo:Deno.env.get('APP_ORIGIN')});if(error||!data.user)return reply({error:'Invitation could not be sent; verify email and SMTP settings.'},400);
 const {error:insertError}=await admin.from('profiles').insert({id:data.user.id,name:name.trim(),role,team_id,active:true});
 if(insertError){await admin.auth.admin.deleteUser(data.user.id);return reply({error:'Profile setup failed; invitation revoked.'},500)}
 await admin.from('audit_log').insert({actor:user.id,action:'person.invited',target:data.user.id});
 return reply({ok:true});
});
