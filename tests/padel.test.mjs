import test from 'node:test';
import assert from 'node:assert/strict';
import {tubeQuantity,validatePadelLines,formatTubes} from '../src/domain.mjs';
import {code128,cleanTracking,PATTERNS} from '../src/barcode.mjs';
test('cartons and tubes share one exact inventory unit',()=>{
 assert.equal(tubeQuantity(2,3),51);assert.equal(tubeQuantity('0','12'),12);
 assert.throws(()=>tubeQuantity(0,0));assert.throws(()=>tubeQuantity(1.5,2));
 const products=[{id:'p1',name:'7/6 Pro 033',active:true},{id:'p2',name:'Tour',active:true}];
 const lines=validatePadelLines([{product_id:'p1',cartons:1,tubes:2},{product_id:'p2',cartons:0,tubes:1}],products);
 assert.deepEqual(lines.map(l=>l.requested_qty),[26,1]);assert.equal(lines[0].name,products[0].name);
 assert.throws(()=>validatePadelLines([{product_id:'bad',cartons:1,tubes:0}],products));
 assert.throws(()=>validatePadelLines([{product_id:'p1',cartons:1,tubes:0},{product_id:'p1',cartons:0,tubes:1}],products));
 assert.equal(formatTubes(51),'2 кор. + 3 туб. (51 туб.)');
});
test('Code 128 preserves every digit including leading zeros and mixed Yandex codes',()=>{
 for(const value of ['10300000001','098000001','P05000000001','80500000000001','5130000001','00000123','AB12-CD345678']){
  const b=code128(value),symbols=b.symbols;let mode=symbols[0]===105?'C':'B',decoded='';
  for(const s of symbols.slice(1,-2)){
   if(mode==='B'&&s===99){mode='C';continue;}
   if(mode==='C'&&s===100){mode='B';continue;}
   decoded+=mode==='C'?String(s).padStart(2,'0'):String.fromCharCode(s+32);
  }
  assert.equal(decoded,value);
  assert.equal(symbols.at(-2),symbols.slice(0,-2).reduce((sum,n,i)=>sum+(i?i*n:n),0)%103);
  assert.equal(symbols.at(-1),106);assert.ok(65/b.modules>=.25);
 }
 assert.equal(PATTERNS.length,107);assert.equal(cleanTracking('p05 000\u00a0000 001'),'P05000000001');
 assert.throws(()=>code128('Р05326588343'));assert.throws(()=>code128('A'.repeat(40)));
});
