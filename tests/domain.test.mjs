import test from 'node:test';
import assert from 'node:assert/strict';
import {validateLines,validateBreakdown,lineTone,canHandoff,totals,escapeHtml,staffEmail} from '../src/domain.mjs';
test('shortages, untouched lines and zeros remain distinct',()=>{
 const line={request_mode:'exact',requested_qty:6,collected_qty:5,checked:true};
 assert.equal(lineTone(line),'yellow');assert.equal(lineTone({...line,checked:false}),'');assert.equal(lineTone({...line,collected_qty:0}),'red');
});
test('variable quantity requests are not converted into invented totals',()=>{
 const lines=validateLines([{name:'Майки',size:'',request_mode:'all_available',requested_qty:'',note:'Всё'}]);
 assert.equal(lines[0].requested_qty,null);assert.equal(totals(lines).variable,true);
 assert.throws(()=>validateLines([{name:'Штаны',request_mode:'exact',size:'M',requested_qty:1.5}]));
});
test('each-size shortages and duplicate sizes are checked',()=>{
 const breakdown=validateBreakdown([{size:'m',qty:1},{size:'L',qty:2}],'per_size',2);
 assert.equal(lineTone({request_mode:'per_size',requested_qty:2,collected_qty:3,checked:true,breakdown}),'yellow');
 assert.throws(()=>validateBreakdown([{size:'m',qty:2},{size:'M',qty:1}],'per_size',2));
 assert.throws(()=>validateBreakdown([{size:'M',qty:3}],'per_size',2));
});
test('partial shipment needs manager approval and nonzero boxes',()=>{
 assert.equal(canHandoff({status:'partial',partial_approved:false,boxes:1}),false);
 assert.equal(canHandoff({status:'partial',partial_approved:true,boxes:1}),true);
 assert.equal(canHandoff({status:'ready',boxes:0}),false);
});
test('untrusted names and logins cannot inject markup or other domains',()=>{
 assert.equal(escapeHtml('<img onerror="x">'),'&lt;img onerror=&quot;x&quot;&gt;');
 assert.throws(()=>staffEmail('owner@example.com'));assert.equal(staffEmail('serj'),'serj@showroom.invalid');
});
