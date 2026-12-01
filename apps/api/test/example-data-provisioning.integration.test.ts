import {execFile} from 'node:child_process';
import {randomBytes,randomUUID} from 'node:crypto';
import {readFile,readdir} from 'node:fs/promises';
import {createServer,type IncomingMessage,type Server} from 'node:http';
import type {AddressInfo} from 'node:net';
import {fileURLToPath,pathToFileURL} from 'node:url';
import {promisify} from 'node:util';
import {Pool} from 'pg';
import {createLocalJWKSet,exportJWK,generateKeyPair,SignJWT} from 'jose';
import {afterAll,beforeAll,describe,expect,it} from 'vitest';
import {buildApp} from '../src/app.js';
import {createTokenVerifier} from '../src/auth.js';
import {migrate} from '../scripts/migrations.js';

/**
 * Issue #500 : les scripts de données fictives d'infra/deploy rejoués dans l'ordre de la remise à zéro
 * (docs/implementation/donnees-fictives-remise-a-zero.md) sur une base neuve à la tête des migrations.
 * La base porte le nom et le propriétaire de production (drivy_refonte / drivy_refonte_owner non privilégié),
 * le fournisseur d'identité est simulé avec les règles de infra/deploy/drivy-realm.json.
 * Une dérive de schéma ou de realm casse ce test au lieu de casser la prochaine remise à zéro.
 */
const deploy=new URL('../../../infra/deploy/',import.meta.url);
type Json=Record<string,any>;
type Admin={connect():Promise<void>;prepareProfile():Promise<void>;find(email:string):Promise<Json|null>;
 createAccount(account:Json):Promise<string>;create(state:Json):Promise<string>};
type SchoolModule={issuer:string;marker:string;parseArguments(args:string[]):Json;newOperation(input:Json):Json;validateOperation(state:Json,input:Json):Json;
 keycloakAdmin(base:string,username:string,secret:string):Admin;ensureIdentity(state:Json,admin:Admin,save:(state:Json)=>Promise<void>):Promise<void>;
 provisionDatabase(pool:Pool,state:Json):Promise<string>};
type ExampleModule={exampleAccounts:readonly Json[];newExampleOperation(schoolId:string):Json;validateExampleOperation(state:Json,schoolId:string):Json;
 ensureExampleAccounts(state:Json,admin:Admin,save:(state:Json)=>Promise<void>):Promise<void>;provisionExampleData(pool:Pool,state:Json):Promise<Json>};

/** Keycloak simulé : seules les routes d'administration utilisées par les scripts, avec les règles du realm de production. */
async function fakeKeycloak(realm:Json,issuer:string,adminSecret:string){
 const profile={attributes:[{name:'username'},{name:'email',required:{roles:['user']}},{name:'firstName',required:{roles:['user']}},{name:'lastName',required:{roles:['user']}}] as Json[]};
 const users:Json[]=[];const adminToken=randomBytes(24).toString('base64url');
 const body=async(request:IncomingMessage)=>{let text='';for await(const chunk of request)text+=chunk;return text;};
 const server:Server=createServer(async(request,response)=>{
  const send=(status:number,value?:unknown,headers:Record<string,string>={})=>{response.writeHead(status,{'content-type':'application/json',...headers});response.end(value===undefined?'':JSON.stringify(value));};
  const url=new URL(request.url??'/','http://kc.invalid');const path=url.pathname.replace(/^\/identity/,'');
  if(path==='/realms/drivy/.well-known/openid-configuration')return send(200,{issuer});
  if(path==='/realms/master/protocol/openid-connect/token'&&request.method==='POST'){
   const form=new URLSearchParams(await body(request));
   return form.get('client_id')==='admin-cli'&&form.get('username')==='refonte-bootstrap'&&form.get('password')===adminSecret?send(200,{access_token:adminToken}):send(401,{error:'invalid_grant'});
  }
  if(request.headers.authorization!==`Bearer ${adminToken}`)return send(401);
  if(path==='/admin/realms/drivy/users/profile'){
   if(request.method==='PUT'){profile.attributes=JSON.parse(await body(request)).attributes;return send(200,profile);}
   return send(200,profile);
  }
  if(path==='/admin/realms/drivy/users'&&request.method==='GET'){
   const username=url.searchParams.get('username'),email=url.searchParams.get('email');
   return send(200,users.filter(user=>(username===null||user.username===username.toLowerCase())&&(email===null||user.email===email.toLowerCase())));
  }
  if(path==='/admin/realms/drivy/users'&&request.method==='POST'){
   const input=JSON.parse(await body(request));
   // Règles du realm : connexion par e-mail (l'identifiant devient l'e-mail), e-mail unique, attributs non déclarés ignorés.
   const email=typeof input.email==='string'?input.email.toLowerCase():undefined;
   if(realm.registrationEmailAsUsername&&!email)return send(400,{errorMessage:'error-user-attribute-required',field:'email'});
   if(!realm.duplicateEmailsAllowed&&users.some(user=>user.email===email))return send(409,{errorMessage:'User exists with same email'});
   const username=realm.registrationEmailAsUsername?email:String(input.username).toLowerCase();
   if(users.some(user=>user.username===username))return send(409,{errorMessage:'User exists with same username'});
   const declared=new Set(profile.attributes.map(attribute=>attribute.name));
   const attributes=Object.fromEntries(Object.entries(input.attributes??{}).filter(([name])=>declared.has(name)));
   const id=randomUUID();
   users.push({id,username,email,emailVerified:input.emailVerified===true,firstName:input.firstName,lastName:input.lastName,enabled:input.enabled===true,
    requiredActions:input.requiredActions??[],attributes,temporary:input.credentials?.[0]?.temporary===true});
   return send(201,undefined,{location:`http://kc.invalid/admin/realms/drivy/users/${id}`});
  }
  return send(404);
 });
 await new Promise<void>(resolve=>server.listen(0,'127.0.0.1',resolve));
 return {server,users,base:`http://127.0.0.1:${(server.address() as AddressInfo).port}/identity`};
}

const run=promisify(execFile);
/** Les scripts SQL sont faits pour psql (méta-commandes \set, \if) : ils sont joués tels quels, comme sur CT113. */
async function psql(url:string,file:string,variables:string[]=[]){
 const target=new URL(url);
 const {stdout}=await run('psql',['-X','-q','-v','ON_ERROR_STOP=1',...variables.flatMap(variable=>['-v',variable]),'-f',fileURLToPath(new URL(file,deploy))],
  {env:{...process.env,PGHOST:target.hostname,PGPORT:target.port||'5432',PGUSER:decodeURIComponent(target.username),PGPASSWORD:decodeURIComponent(target.password),
   PGDATABASE:target.pathname.slice(1),PGSSLMODE:'disable'},maxBuffer:4*1024*1024});
 return stdout;
}

describe('données fictives sur base neuve (issue #500)',()=>{
 const testUrl=process.env.TEST_DATABASE_URL;
 let operator:Pool,owner:Pool,superuser:Pool,app:ReturnType<typeof buildApp>,kc:Awaited<ReturnType<typeof fakeKeycloak>>;
 let school:SchoolModule,examples:ExampleModule,refonteUrl:string,adminSecret:string,realm:Json;
 let sign:(subject:string)=>Promise<string>;
 const state:{school?:Json;examples?:Json}={};
 const call=async(method:'GET'|'POST'|'PUT',route:string,subject:string,payload?:Json,headers:Record<string,string>={})=>
  app.inject({method,url:route,headers:{authorization:`Bearer ${await sign(subject)}`,...(payload?{'idempotency-key':String(payload.operationId)}:{}),...headers},...(payload?{payload}:{})});

 beforeAll(async()=>{
  if(!testUrl||new URL(testUrl).pathname!=='/drivy_test')throw new Error('Base de recette drivy_test requise.');
  school=await import(pathToFileURL(fileURLToPath(new URL('provision-school.mjs',deploy))).href) as SchoolModule;
  examples=await import(pathToFileURL(fileURLToPath(new URL('provision-example-data.mjs',deploy))).href) as ExampleModule;
  realm=JSON.parse(await readFile(new URL('drivy-realm.json',deploy),'utf8'));
  operator=new Pool({connectionString:testUrl,max:1});
  // Rôles de production, sans connexion ni mot de passe : la recette agit par SET ROLE depuis le superutilisateur de test.
  for(const role of ['drivy_refonte_owner','drivy_app','drivy_invitation_mailer','drivy_course_worker','drivy_billing_worker','drivy_billing_mailer'])
   await operator.query(`DO $$ BEGIN IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='${role}') THEN CREATE ROLE ${role} NOLOGIN NOSUPERUSER NOBYPASSRLS NOCREATEROLE NOCREATEDB NOINHERIT; END IF; END $$`);
  await operator.query('GRANT drivy_app,drivy_invitation_mailer,drivy_course_worker,drivy_billing_worker,drivy_billing_mailer TO drivy_refonte_owner WITH ADMIN OPTION');
  await operator.query('DROP DATABASE IF EXISTS drivy_refonte WITH (FORCE)');
  await operator.query('CREATE DATABASE drivy_refonte OWNER drivy_refonte_owner');
  const target=new URL(testUrl);target.pathname='/drivy_refonte';refonteUrl=target.toString();
  owner=new Pool({connectionString:refonteUrl,max:1,options:'-c role=drivy_refonte_owner'});
  superuser=new Pool({connectionString:refonteUrl,max:2});
  await migrate(owner);
  adminSecret=randomBytes(32).toString('base64url');
  kc=await fakeKeycloak(realm,school.issuer,adminSecret);
  const keys=await generateKeyPair('RS256'),key=await exportJWK(keys.publicKey);
  app=buildApp({pool:superuser,cursorSecret:randomBytes(24).toString('base64url'),verifyToken:createTokenVerifier(
   {OIDC_ISSUER:school.issuer,OIDC_AUDIENCE:'drivy-api',OIDC_JWKS_URL:`${school.issuer}/protocol/openid-connect/certs`},createLocalJWKSet({keys:[{...key,kid:'kc',alg:'RS256'}]}))});
  sign=subject=>new SignJWT({auth_time:Math.floor(Date.now()/1000)}).setProtectedHeader({alg:'RS256',kid:'kc'}).setIssuer(school.issuer).setSubject(subject)
   .setAudience('drivy-api').setIssuedAt().setExpirationTime('5m').sign(keys.privateKey);
 },120_000);
 afterAll(async()=>{
  await app?.close();await owner?.end();await superuser?.end();
  await new Promise<void>(resolve=>kc?.server.close(()=>resolve())??resolve());
  if(operator){await operator.query('DROP DATABASE IF EXISTS drivy_refonte WITH (FORCE)');await operator.end();}
 },60_000);

 it('la base neuve est à la tête des migrations du dépôt',async()=>{
  const expected=(await readdir(new URL('../migrations/',import.meta.url))).filter(name=>/^\d+[a-z]?_[a-z0-9_]+\.sql$/.test(name)).length;
  expect((await superuser.query('SELECT count(*)::int AS n FROM public.drivy_migrations')).rows[0].n).toBe(expected);
  expect(realm.registrationEmailAsUsername).toBe(true);
 });

 it('le realm refuse un compte sans e-mail, comme le faisait l’ancien provision-school',async()=>{
  const admin=school.keycloakAdmin(kc.base,'refonte-bootstrap',adminSecret);await admin.connect();
  await expect(admin.createAccount({email:undefined,attributes:{},password:randomBytes(32).toString('base64url'),temporary:true})).rejects.toThrow(/Création du compte non confirmée/);
  expect(kc.users).toHaveLength(0);
  expect(()=>school.parseArguments(['--apply','--username','luc','--school-name','Luc auto école','--contact-email','ecole@example.invalid',
   '--operator','recette','--authorization-reference','issue 500'])).toThrow(/Usage/);
 });

 it('provision-school : compte e-mail, école DRAFT et administrateur luc',async()=>{
  const input=school.parseArguments(['--apply','--username','luc','--email','Luc@Example.com','--school-name','Luc auto école','--contact-email','ecole@example.invalid',
   '--operator','recette','--authorization-reference','issue 500']);
  expect(input.email).toBe('luc@example.com');
  const saved:Json[]=[];const save=async(current:Json)=>{saved.push(structuredClone(current));};
  const current=school.newOperation(input);state.school=current;
  await school.ensureIdentity(current,school.keycloakAdmin(kc.base,'refonte-bootstrap',adminSecret),save);
  const account=kc.users.find(user=>user.id===current.subject)!;
  expect(account).toMatchObject({username:'luc@example.com',email:'luc@example.com',enabled:true,requiredActions:['UPDATE_PASSWORD'],temporary:true,
   attributes:{[school.marker]:[current.operationId]}});
  expect(saved.map(entry=>entry.phase)).toEqual(['PROFILE_READY','PASSWORD_SAVED','IDENTITY_READY']);
  expect(school.validateOperation(JSON.parse(JSON.stringify(current)),input)).toMatchObject({schemaVersion:2,email:'luc@example.com'});
  expect(await school.provisionDatabase(owner,current)).toBe('created');
  // Reprise : même état, aucune nouvelle ligne ni nouveau compte.
  await school.ensureIdentity(current,school.keycloakAdmin(kc.base,'refonte-bootstrap',adminSecret),save);
  expect(await school.provisionDatabase(owner,current)).toBe('already-committed');
  expect(kc.users).toHaveLength(1);
  const row=(await superuser.query("SELECT s.status,p.display_name FROM drivy.school s JOIN drivy.membership m ON m.school_id=s.id JOIN drivy.person p ON p.id=m.person_id WHERE s.id=$1",[current.schoolId])).rows;
  expect(row).toEqual([{status:'DRAFT',display_name:'luc'}]);
 },60_000);

 it('luc adopte les textes proposés et active son école par l’API, comme depuis le web',async()=>{
  const current=state.school!,id=current.schoolId,subject=current.subject;
  const me=await call('GET','/v1/me',subject);expect(me.statusCode,me.body).toBe(200);
  expect(me.json().data.memberships.map((member:Json)=>member.schoolId)).toContain(id);
  const proposals=await call('GET',`/v1/schools/${id}/text-proposals`,subject);expect(proposals.statusCode,proposals.body).toBe(200);
  const proposed=proposals.json().data.dataPolicy;
  const policy=await call('GET',`/v1/schools/${id}/data-policy`,subject);expect(policy.statusCode,policy.body).toBe(200);
  let operationId=randomUUID();
  const adopted=await call('PUT',`/v1/schools/${id}/data-policy`,subject,{operationId,noticeText:proposed.noticeText,retentionText:proposed.retentionText,
   contactEmail:proposed.contactEmail,reviewAcknowledged:true,publishProposedFields:true},{'if-match':String(policy.headers.etag)});
  expect(adopted.statusCode,adopted.body).toBeLessThan(300);
  const view=await call('GET',`/v1/schools/${id}`,subject);expect(view.statusCode,view.body).toBe(200);
  operationId=randomUUID();
  const activated=await call('POST',`/v1/schools/${id}/activate`,subject,{operationId,expectedConfigurationVersion:view.json().data.configurationVersion,reviewAcknowledged:true},
   {'if-match':String(view.headers.etag)});
  expect(activated.statusCode,activated.body).toBeLessThan(300);
  expect(activated.json().data.status).toBe('ACTIVE');
 },60_000);

 it('provision-example-data : comptes moniteur et élève par e-mail, six élèves sur le schéma 041',async()=>{
  const current=examples.newExampleOperation(state.school!.schoolId);state.examples=current;
  const save=async()=>{};
  await examples.ensureExampleAccounts(current,school.keycloakAdmin(kc.base,'refonte-bootstrap',adminSecret),save);
  for(const account of current.accounts)expect(kc.users.find(user=>user.id===account.subject)).toMatchObject({username:account.email,email:account.email,
   enabled:true,requiredActions:[],temporary:false,attributes:{[school.marker]:[current.operationId]}});
  expect(examples.validateExampleOperation(JSON.parse(JSON.stringify(current)),state.school!.schoolId)).toBeTruthy();
  expect(await examples.provisionExampleData(owner,current)).toMatchObject({learners:6,trainings:6,outcome:'created'});
  // Reprise après coupure : rien de recréé, ni compte ni ligne.
  await examples.ensureExampleAccounts(current,school.keycloakAdmin(kc.base,'refonte-bootstrap',adminSecret),save);
  expect(await examples.provisionExampleData(owner,current)).toMatchObject({learners:6,outcome:'already-committed'});
  expect(kc.users).toHaveLength(3);
  const people=(await superuser.query(`SELECT p.display_name,p.first_name,p.last_name,p.contact_email FROM drivy.learner_profile l JOIN drivy.person p ON p.id=l.person_id
   WHERE l.school_id=$1`,[current.schoolId])).rows;
  expect(people.map(person=>person.display_name).sort()).toEqual(['Emma Rochat · exemple','Hugo Girard · exemple','Léa Morel · exemple','Lucas Perrin · exemple','Noé Favre · exemple','Sofia Blanc · exemple'].sort());
  expect(people.every(person=>person.first_name&&person.last_name&&person.contact_email.endsWith('@example.invalid'))).toBe(true);
 },60_000);

 it('provision-example-lessons : 21 leçons d’essai',async()=>{
  await psql(refonteUrl,'provision-example-lessons.sql');
  expect((await superuser.query('SELECT count(*)::int AS n FROM drivy.lesson')).rows[0].n).toBe(21);
 },120_000);

 it('provision-volume-data : essai annulé puis 80 élèves de plus',async()=>{
  const before=(await superuser.query('SELECT count(*)::int AS n FROM drivy.learner_profile')).rows[0].n;
  expect(await psql(refonteUrl,'provision-volume-data.sql',['dry_run=1'])).toContain('volume seed: dry run, transaction rolled back');
  expect((await superuser.query('SELECT count(*)::int AS n FROM drivy.learner_profile')).rows[0].n).toBe(before);
  await psql(refonteUrl,'provision-volume-data.sql');
  expect((await superuser.query('SELECT count(*)::int AS n FROM drivy.learner_profile')).rows[0].n).toBe(before+80);
  const lea=(await superuser.query("SELECT birth_date IS NOT NULL AND postal_address IS NOT NULL AND contact_phone IS NOT NULL AS complete FROM drivy.person WHERE display_name='Léa Morel · exemple'")).rows;
  expect(lea).toEqual([{complete:true}]);
  await expect(psql(refonteUrl,'provision-volume-data.sql')).rejects.toThrow(/already provisioned/);
 },300_000);

 it('provision-realistic-labels : plus aucun libellé « exemple », seconde exécution refusée',async()=>{
  await psql(refonteUrl,'provision-realistic-labels.sql');
  expect((await superuser.query("SELECT count(*)::int AS n FROM drivy.person WHERE display_name ~* 'exemple'")).rows[0].n).toBe(0);
  expect((await superuser.query("SELECT count(*)::int AS n FROM drivy.person WHERE postal_address->>'line1' ~* 'exemple|essais|recette|jeu-de-test|modèle|fictive'")).rows[0].n).toBe(0);
  await expect(psql(refonteUrl,'provision-realistic-labels.sql')).rejects.toThrow(/already applied/);
 },120_000);

 it('le jeu se relit par l’API et les tables gardent FORCE RLS',async()=>{
  const id=state.school!.schoolId;
  const unprotected=(await superuser.query(`SELECT c.relname FROM pg_class c WHERE c.relnamespace='drivy'::regnamespace AND c.relkind='r' AND c.relrowsecurity AND NOT c.relforcerowsecurity`)).rows;
  expect(unprotected).toEqual([]);
  const names:string[]=[];let cursor:string|null=null;
  do{
   const page=await call('GET',`/v1/schools/${id}/learners?limit=50${cursor?`&cursor=${encodeURIComponent(cursor)}`:''}`,state.school!.subject);
   expect(page.statusCode,page.body).toBe(200);names.push(...page.json().data.items.map((item:Json)=>item.displayName));cursor=page.json().data.nextCursor;
  }while(cursor);
  expect(names).toContain('Léa Morel');
  expect(names.some(name=>/exemple/i.test(name))).toBe(false);
  const student=state.examples!.accounts.find((account:Json)=>account.username==='eleve').subject;
  const me=await call('GET','/v1/me',student);expect(me.statusCode,me.body).toBe(200);
  expect(me.json().data.memberships).toEqual(expect.arrayContaining([expect.objectContaining({schoolId:id,roles:['LEARNER']})]));
  const instructor=state.examples!.accounts.find((account:Json)=>account.username==='moniteur').subject;
  const lessons=(await superuser.query(`SELECT l.id FROM drivy.lesson l JOIN drivy.person p ON p.id=l.learner_person_id WHERE p.display_name='Léa Morel' ORDER BY l.planned_start LIMIT 1`)).rows;
  expect(lessons).toHaveLength(1);
  for(const subject of [student,instructor,state.school!.subject]){
   const lesson=await call('GET',`/v1/schools/${id}/lessons/${lessons[0].id}`,subject);expect(lesson.statusCode,lesson.body).toBe(200);
  }
 },60_000);
});
