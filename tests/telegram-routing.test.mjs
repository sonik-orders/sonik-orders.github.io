import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
test('Telegram sends each shop only to its configured group',async()=>{
 const calls=[],finished=[];let handler;
 const cfg={cron_secret:'test-cron-only',telegram_bot_token:'test-showroom',telegram_chat_id:'-1001',padel_telegram_bot_token:'test-padel',padel_telegram_chat_id:'-1002',site_url:'https://sonik-orders.github.io/'};
 const row=(id,shop,tracking)=>({id,order_id:id,payload:{id,shop,tracking,carrier:'sdek',marketplace:'avito',kind:'created',status:'new',purpose:'customer',destination:'customer',lines:[{name:'Test',request_mode:'exact',size:'тубус',requested_qty:24,collected_qty:0,product_id:shop==='padel'?'p':null}]}});
 const admin={rpc:async(name,args)=>{
  if(name==='service_config')return {data:cfg};
  if(name==='service_claim_notifications')return {data:[row(1,'showroom','11111111'),row(2,'padel','22222222')]};
  if(name==='service_finish_notification'){finished.push(args);return {};}
  throw Error('Unexpected RPC');
 }};
 const source=fs.readFileSync(new URL('../supabase/functions/telegram-dispatch/index.js',import.meta.url),'utf8').replace(/^import .*?;\r?\n/,'');
 vm.runInNewContext(source,{createClient:()=>admin,crypto,TextEncoder,Request,Response,AbortSignal,console,Deno:{env:{get:()=>''},serve:fn=>handler=fn},fetch:async(url,options)=>{calls.push({url,body:JSON.parse(options.body)});return {ok:true,json:async()=>({ok:true})};}});
 const response=await handler(new Request('https://test.invalid',{method:'POST',headers:{'x-cron-secret':cfg.cron_secret}}));
 assert.equal(response.status,200);assert.equal(calls.length,2);
 assert.equal(calls[0].body.chat_id,'-1001');assert.equal(calls[1].body.chat_id,'-1002');
 assert.match(calls[0].url,/test-showroom/);assert.match(calls[1].url,/test-padel/);
 assert.match(calls[1].body.text,/Будни паделиста/);assert.match(calls[1].body.text,/22222222/);
 assert.doesNotMatch(calls[0].body.text,/22222222/);assert.equal(finished.length,2);
 assert.equal((await response.json()).sent,2);
});
