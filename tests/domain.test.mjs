import test from 'node:test';import assert from 'node:assert/strict';
import {escapeHtml,studentEmail,integer,bankQuote,stockValue} from '../public/domain.js';
test('user content is escaped before HTML rendering',()=>{assert.equal(escapeHtml('<img src=x onerror="x">'), '&lt;img src=x onerror=&quot;x&quot;&gt;');});
test('student identities are scoped to classes',()=>{assert.equal(studentEmail('abcd1234','Student_1'),'abcd1234.student_1@students.invalid');assert.throws(()=>studentEmail('../','x'));assert.notEqual(studentEmail('abcd1234','aa'),studentEmail('abcd5678','aa'));});
test('amounts reject decimals, negative and non finite values',()=>{for(const n of [-1,1.2,Infinity,'x',1000001])assert.throws(()=>integer(n));assert.equal(integer('100'),100);});
test('bank interest requires maturity and full savings payments',()=>{const d={duration_days:28,interval_days:7,kind:'saving',paid_count:4,principal:400,rate_bp:500,matures_at:'2026-12-01'};assert.equal(bankQuote(d,Date.parse('2026-12-02')).interest,20);assert.equal(bankQuote({...d,paid_count:3},Date.parse('2026-12-02')).interest,0);assert.equal(bankQuote(d,Date.parse('2026-11-30')).interest,0);});
test('portfolio uses latest prices without counting cost twice',()=>assert.equal(stockValue([{company_id:'a',quantity:3,cost:300}],[{id:'a',price:120}]),360));
