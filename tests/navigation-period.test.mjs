import test from 'node:test';
import assert from 'node:assert/strict';
import { resolveNavigationPeriod } from '../src/lib/navigationPeriod.ts';

const oldStart = new Date(2026, 9, 1);
const oldEnd = new Date(2026, 9, 10);
const viewingDay = new Date(2026, 10, 16, 17, 4);
const date = d => [d.getFullYear(), d.getMonth() + 1, d.getDate()];

for (const [preset, start] of [['7', [2026, 11, 10]], ['15', [2026, 11, 2]], ['30', [2026, 10, 18]]]) {
  test(`${preset} day window includes the viewing day despite stale saved endpoints`, () => {
    const range = resolveNavigationPeriod(preset, oldStart, oldEnd, viewingDay);
    assert.deepEqual(date(range.start), start);
    assert.deepEqual(date(range.end), [2026, 11, 16]);
    assert.equal(range.start.getHours(), 0);
    assert.equal(range.end.getHours(), 23);
    assert.equal(range.end.getMilliseconds(), 999);
  });
}
test('metrics defaults run from the current month start through today', () => {
  const range = resolveNavigationPeriod('month-to-date', oldStart, oldEnd, viewingDay);
  assert.deepEqual(date(range.start), [2026, 11, 1]);
  assert.deepEqual(date(range.end), [2026, 11, 16]);
});
test('sales history defaults roll into the new month, including year boundaries', () => {
  const range = resolveNavigationPeriod('month', oldStart, oldEnd, new Date(2027, 0, 2));
  assert.deepEqual(date(range.start), [2027, 1, 1]);
  assert.deepEqual(date(range.end), [2027, 1, 31]);
});
test('explicit custom endpoints remain unchanged on later visits', () => {
  const range = resolveNavigationPeriod('custom', oldStart, oldEnd, viewingDay);
  assert.equal(range.start.getTime(), oldStart.getTime());
  assert.equal(range.end.getTime(), oldEnd.getTime());
});
test('a still-open rolling report advances at the next viewing day', () => {
  const range = resolveNavigationPeriod('30', oldStart, oldEnd, new Date(2026, 10, 17));
  assert.deepEqual(date(range.start), [2026, 10, 19]);
  assert.deepEqual(date(range.end), [2026, 11, 17]);
});