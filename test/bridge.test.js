'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const DoorBridge = require('../su_door/ui/bridge.js');

function panel() {
  const sent = [];
  const received = [];
  const bridge = new DoorBridge(json => sent.push(JSON.parse(json)), payload => received.push(payload));
  function reply(seq, revision, error) {
    bridge.receive({
      seq,
      state: { revision, params: { door_thickness: 18.123456789 }, layout: { count: 2 } },
      error
    });
  }
  reply(0, 0);
  return { bridge, sent, received, reply };
}

test('仅提交这次编辑，未编辑的高精度字段不会被写回', () => {
  const { bridge, sent, reply } = panel();
  bridge.submit({ type: 'set', field: 'offset', value: '2' });
  bridge.submit({ type: 'generate', count: 2 });
  assert.equal(sent.length, 1);
  assert.deepEqual(sent[0].intent, { type: 'set', field: 'offset', value: '2' });
  reply(1, 1);
  assert.deepEqual(sent[1], { seq: 2, revision: 1, intent: { type: 'generate', count: 2 } });
  assert.equal(bridge.current.state.params.door_thickness, 18.123456789);
});

test('回调只生效一次，过期或未发出请求的响应丢弃', () => {
  const { bridge, received, reply } = panel();
  bridge.submit({ type: 'flip' });
  reply(1, 1);
  reply(1, 0);
  reply(0, 0);
  reply(5, 9);
  assert.equal(received.length, 2);
  assert.equal(bridge.current.state.revision, 1);
});

test('连续点击生成只发送一次，失败后可以主动重试', () => {
  const { bridge, sent, reply } = panel();
  const intent = { type: 'generate', count: 2 };
  bridge.submit(intent);
  bridge.submit(intent);
  assert.equal(sent.length, 1);
  reply(1, 0, { code: 'host' });
  assert.equal(bridge.generating, false);
  bridge.submit(intent);
  assert.equal(sent.length, 2);
});

test('编辑失败清除已排队的生成请求', () => {
  const { bridge, sent, reply } = panel();
  bridge.submit({ type: 'set', field: 'cols', value: '1.4' });
  bridge.submit({ type: 'generate', count: 2 });
  reply(1, 0, { code: 'integer' });
  assert.equal(sent.length, 1);
  assert.equal(bridge.generating, false);
});

test('待确认操作阻断生成，取消后可继续编辑', () => {
  const { bridge, sent, reply } = panel();
  bridge.submit({ type: 'set', field: 'cols', value: '3' });
  reply(1, 0, { code: 'confirm_grid' });
  bridge.submit({ type: 'generate', count: 2 });
  bridge.submit({ type: 'dismiss' });
  assert.deepEqual(sent.map(item => item.intent.type), ['set', 'dismiss']);
  reply(2, 0);
  assert.equal(bridge.confirming, false);
});

test('关闭后不接收迟到响应，也不再生成', () => {
  const { bridge, sent, received, reply } = panel();
  bridge.submit({ type: 'flip' });
  bridge.close();
  reply(1, 1);
  bridge.submit({ type: 'generate', count: 2 });
  assert.equal(sent.length, 1);
  assert.equal(received.length, 1);
});

const { contained, visibleTicks, popupPosition, dimension } = require('../su_door/ui/canvas.js');

test('框选必须完整包含门扇，边界相等可以选中', () => {
  const frame = { left: 12, right: 90, top: 30, bottom: 120 };
  assert.ok(contained(frame, frame));
  for (const edge of [{ left: 11 }, { right: 91 }, { top: 29 }, { bottom: 121 }]) {
    assert.equal(contained(frame, { ...frame, ...edge }), false);
  }
});

test('标注拥挤时优先显示选中位置，保留足够间距', () => {
  assert.deepEqual([...visibleTicks([24, 53, 77, 150], 82, new Set([1]))], [1, 3]);
  assert.equal(dimension(447, 'col'), '447.0');
  assert.equal(dimension(184.2125, 'col'), '184.2125');
  assert.equal(dimension(716, 'row'), '716');
});

test('浮窗靠右换侧，靠下时限制在画布里', () => {
  const popup = { width: 320, height: 240 };
  const right = popupPosition(830, 470, popup, { left: 680, right: 740, top: 410, bottom: 445 });
  assert.ok(right.reverse && right.left + 320 < 680 && right.top + 240 < 470);
  const left = popupPosition(830, 470, popup, { left: 10, right: 70, top: 4, bottom: 34 });
  assert.ok(!left.reverse && left.left > 70 && left.top >= 8);
});

test('重新拾取独占当前请求，取消返回后可继续编辑', () => {
  const { bridge, sent, reply } = panel();
  bridge.submit({ type: 'repick' });
  bridge.submit({ type: 'generate', count: 2 });
  assert.equal(sent.length, 1);
  reply(1, 0);
  bridge.submit({ type: 'select', ids: ['1-1'] });
  assert.equal(sent[1].intent.type, 'select');
});
