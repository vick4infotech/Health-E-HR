import {PGlite} from '@electric-sql/pglite'
import fs from 'node:fs'
let db=new PGlite()
try{
await db.exec(`create role anon;create role authenticated;create role service_role bypassrls;create schema auth;create table auth.users(id uuid primary key);create function auth.uid() returns uuid language sql as $$ select current_setting('request.jwt.claim.sub',true)::uuid $$;grant usage on schema auth to authenticated;`)
for(let f of fs.readdirSync('supabase/migrations').sort()){await db.exec(fs.readFileSync('supabase/migrations/'+f,'utf8'));console.log(f,'OK')}
let ids=[1,2,3].map(n=>'00000000-0000-4000-8000-00000000000'+n)
await db.exec("insert into auth.users values "+ids.map(id=>"('"+id+"')").join(',')+';'+fs.readFileSync('supabase/setup.sql.example','utf8').replaceAll('<ADMIN_AUTH_UUID>',ids[0]).replaceAll('<MANAGER_AUTH_UUID>',ids[1]).replaceAll('<STAFF_AUTH_UUID>',ids[2]))
await db.exec("set role authenticated; set request.jwt.claim.sub='"+ids[2]+"'")
const {default:assert}=await import('node:assert/strict')
assert.deepEqual((await db.query("select role from public.profiles")).rows,[{role:'staff'}])
await db.exec("select public.punch('in')")
await assert.rejects(db.exec("select public.punch('in')"),/Already clocked in/)
await db.exec("select public.punch('start_break');select public.punch('end_break');select public.punch('out')")
assert.equal((await db.query("select * from public.attendance where clock_out is not null")).rows.length,1)
await db.exec("select public.add_task('Demo','Check',auth.uid(),null,'Medium',array['First item'])")
assert.equal((await db.query("select * from public.checklist_items")).rows.length,1)
await db.exec("set request.jwt.claim.sub='"+ids[1]+"'")
assert.equal((await db.query('select * from public.attendance')).rows.length,1)
await db.exec("set request.jwt.claim.sub='"+ids[0]+"'")
assert.equal((await db.query('select * from public.profiles')).rows.length,3)
console.log('Profile, attendance, team and checklist checks passed')
await db.exec(`
  reset role;
  insert into auth.users values ('00000000-0000-4000-8000-000000000004');
  set role service_role;
  insert into public.profiles(id,name,role,team_id,active)
  values ('00000000-0000-4000-8000-000000000004','Test invite','staff',(select id from public.teams limit 1),true);
  insert into public.audit_log(actor,action,target)
  values ('00000000-0000-4000-8000-000000000001','person.invited','00000000-0000-4000-8000-000000000004');
  reset role;
  set role anon;
`)
await assert.rejects(db.exec('select * from public.profiles'), /permission denied/)
console.log('Invitation writes and anonymous profile restriction passed')
}finally{await db.close()}
