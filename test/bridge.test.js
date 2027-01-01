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
  bridge.submit({ type: 'undo' });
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
  bridge.submit({ type: 'redo' });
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
  assert.equal(dimension(861.964415, 'row'), '≈861.964');
  assert.equal(dimension(447.0000000001, 'col'), '447.0');
  assert.equal(dimension(NaN), '0');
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
  bridge.submit({ type: 'repick', method: 'face' });
  bridge.submit({ type: 'generate', count: 2 });
  assert.equal(sent.length, 1);
  reply(1, 0);
  bridge.submit({ type: 'select', ids: ['1-1'] });
  assert.equal(sent[1].intent.type, 'select');
});

const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { widthCandidate } = require('../su_door/ui/canvas.js');

test('差宽按半毫米左右对称，保留锁和净宽，无法闭合或没有变化则不提供候选', () => {
  const thirds = [1000 / 3, 1000 / 3, 1000 / 3];
  assert.deepEqual(widthCandidate(thirds, []), [333.5, 333, 333.5]);
  assert.deepEqual(widthCandidate([300, 310.25, 309.75, 300], [true]), [300, 310, 310, 300]);
  assert.equal(widthCandidate([300, 310, 310, 300], []), null);
  assert.equal(widthCandidate([300, 310, 300.5], [true, false, true]), null);
  assert.equal(widthCandidate([300.1, 310, 300], []), null);
  assert.equal(widthCandidate([300.125, 300.125, 300.125, 300.125], []), null);
  assert.equal(widthCandidate(thirds, [true]), null);
});

const uiFile = name => fs.readFileSync(path.join(__dirname, '../su_door/ui', name), 'utf8');
const html = uiFile('dialog.html');
const ids = [...html.matchAll(/<(\w+)[^>]*\sid="([^"]+)"/g)].map(([, tag, id]) => [id, tag]);
const scripts = ['bridge.js', 'canvas.js', 'dialog.js'].map(uiFile);

test('HTML 的 70 个唯一 ID 全部接线，脚本没有引用其他 ID', () => {
  const declared = new Set(ids.map(([id]) => id));
  assert.equal(ids.length, 70);
  assert.equal(declared.size, 70);
  const refs = new Set([...scripts.join('\n').matchAll(/\bget\('([^']+)'\)/g)].map(match => match[1]));
  assert.deepEqual(refs, declared);
});

// 用真实脚本和 HTML 的控件清单运行事件，宿主只在测试显式回包时推进会话。
function dialog({ empty = false } = {}) {
  const handlers = {};
  const sent = [];
  const calls = [];
  const document = {
    createElement: tag => new Element(tag),
    addEventListener(type, fn) { (handlers[type] ??= []).push(fn); },
    getElementById(id) { assert.ok(dom[id], '不存在的 ID ' + id); return dom[id]; },
    querySelector: selector => ({ '.app': app, '.sidebar': sidebar })[selector]
  };
  function emit(type, target, props = {}) {
    const event = { target, button: 0, preventDefault() { this.prevented = true; }, ...props };
    for (const fn of handlers[type] || []) fn(event);
    return event;
  }
  class Element {
    constructor(tag) {
      this.tag = tag;
      this.value = this.textContent = '';
      this.dataset = {};
      this.style = {};
      this.children = [];
      this.attrs = {};
      this.clientWidth = 840;
      this.clientHeight = 520;
      this.classList = {
        toggle: (name, active) => {
          const names = new Set((this.className || '').split(' ').filter(Boolean));
          if (active) names.add(name);
          else names.delete(name);
          this.className = [...names].join(' ');
        }
      };
    }
    append(...nodes) {
      for (const node of nodes) if (node instanceof Element) node.parentElement = this;
      this.children.push(...nodes);
    }
    prepend(node) { this.children.unshift(node); }
    replaceChildren(...nodes) { this.children = nodes; }
    get options() { return this.children.flatMap(n => n.tag === 'optgroup' ? n.children : [n]); }
    get firstElementChild() { return this.children[0]; }
    set innerHTML(value) {
      assert.match(value, /<polyline/);
      const svg = new Element('svg');
      svg.append(new Element('polyline'));
      this.replaceChildren(svg);
    }
    cloneNode() { return new Element(this.tag); }
    querySelector(key) { return this[key] ??= new Element('path'); }
    setAttribute(key, value) { this.attrs[key] = value; }
    getAttribute(key) { return this.attrs[key]; }
    removeAttribute(key) { delete this.attrs[key]; }
    insertBefore(node) { this.prepend(node); }
    remove() {}
    select() {}
    setPointerCapture(pointerId) { this.capture = pointerId; }
    contains(target) { return target === this; }
    matches(selector) {
      return selector === 'input[data-key]' ? this.tag === 'input' && !!this.dataset.key :
        selector.split(', ').includes(this.tag);
    }
    closest(selector) { return selector === '[data-cell-id]' && this.dataset.cellId ? this : null; }
    focus() { document.activeElement = this; }
    blur() { emit('focusout', this); document.activeElement = document.body; }
    click() { if (!this.disabled) this.onclick({ target: this }); }
    setSelectionRange(a, b) { this.caret = [a, b]; }
    getBoundingClientRect() {
      const left = parseFloat(this.style.left) || 0;
      const top = parseFloat(this.style.top) || 0;
      const width = parseFloat(this.style.width) || this.clientWidth;
      const height = parseFloat(this.style.height) || this.clientHeight;
      return { left, top, width, height, right: left + width, bottom: top + height };
    }
  }
  const dom = Object.fromEntries(ids.map(([id, tag]) => [id, new Element(tag)]));
  const app = new Element('div');
  const sidebar = new Element('aside');
  document.activeElement = document.body = new Element('body');
  dom.popWidthInput.parentElement = dom.popHeightInput.parentElement = new Element('div');
  const window = { innerWidth: 1120, sketchup: {
    dialog_ready: () => calls.push('ready'), cancel: () => calls.push('cancel'),
    close: () => calls.push('close'),
    switch_pick: json => calls.push(JSON.parse(json)), cancel_pick: () => calls.push('cancel_pick'),
    dispatch: json => sent.push(JSON.parse(json).intent)
  } };
  const context = vm.createContext({
    document, window, ResizeObserver: class { observe() {} },
    Option: class extends Element {
      constructor(text, value) { super('option'); this.textContent = text; this.value = value; }
    },
    setTimeout() {}, clearTimeout() {}
  });
  for (const script of scripts) vm.runInContext(script, context);

  const edges = n => ({ left: n, right: n, top: n, bottom: n });
  const params = {
    cols: 3, rows: 1, blank_top: 0, blank_bottom: 0, offset: 0, door_thickness: 18.123456789,
    gap: edges(2), extension: edges(0), gap_linked: true, extension_linked: true,
    gap_split: false, horizontal_gap: 2, vertical_gap: 2
  };
  const layout = {
    count: 3, widths: Array(3).fill(1000 / 3), heights: [720], locks: { col: [false, false, false], row: [false] },
    bounds: { x: 2, y: 2, w: 1004, h: 720, cover: edges(-2) },
    doors: [0, 1, 2].map(col => ({
      id: 'd' + col, col, row: 0, x: 2 + col * (1000 / 3 + 2), y: 2,
      w: 1000 / 3, h: 720, opening: 'left', mark: [[0, 0], [333, 360], [0, 720]]
    }))
  };
  const state = { params, layout, revision: 0, selection: [], can_pair: false, can_undo: true, can_redo: true,
    region: { width_mm: 1008, height_mm: 724, pick_tool: 'face' } };
  function reply(extra = {}) {
    window.SuDoor.on_state({ seq: sent.length, state: structuredClone(state), invalid: {},
      presets: ['全盖 18mm', '半盖 9mm', '内嵌门板'], configs: ['样板'], ...extra });
  }
  function edit(input, value) {
    input.focus();
    input.value = value;
    emit('input', input);
  }
  const key = (target, key, ctrlKey = false) => emit('keydown', target, { key, ctrlKey });
  const waiting = { ...state, region: null, layout: null, can_undo: false, can_redo: false };
  reply(empty ? { state: waiting } : {});
  return { dom, state, sent, calls, reply, emit, edit, key, window, waiting };
}

test('首次空态自动拾取，可切换方式，取消后重试并显示真实布局', () => {
  const { dom, sent, window, calls, key, waiting, reply } = dialog({ empty: true });
  const guide = dom.canvasStage.children.find(n => n.className === 'canvas-empty');
  assert.equal(guide.textContent, '请在 SketchUp 视口中拾取矩形面，或点击左侧三种方式切换');
  assert.equal(guide.hidden, false);
  assert.equal(dom.stagePickedBadge.hidden, true);
  assert.equal(dom.generateBtn.disabled, true);
  assert.deepEqual(sent, [{ type: 'repick', method: 'face' }]);
  window.SuDoor.picking('face', 1);
  dom.pickDiagBtn.click();
  key(dom.canvasStage, 'Escape');
  assert.deepEqual(calls, ['ready', { seq: 1, method: 'diag' }, 'cancel_pick']);
  reply({ state: waiting });
  assert.equal(sent.length, 1);
  dom.pick3PtBtn.click();
  assert.deepEqual(sent[1], { type: 'repick', method: '3pt' });
  window.SuDoor.picking('3pt', 2);
  reply();
  window.SuDoor.picking('face', 1);
  assert.equal(guide.hidden, true);
  assert.equal(dom.boardFrame.children.length, 3);
  assert.equal(dom.stagePickedBadge.hidden, false);
  assert.equal(dom.generateBtn.disabled, false);
  assert.equal(dom.canvasStage.inert, false);
  dom.pickDiagBtn.click();
  window.SuDoor.picking('diag', 3);
  assert.equal(dom.generateBtn.disabled, true);
  reply();
  assert.equal(dom.generateBtn.disabled, false);
});

test('门扇按行编号，锁徽标随行列锁更新，尺寸读数共用原型精度且失焦不回写', () => {
  const { dom, sent, state, reply } = dialog();
  const cells = dom.boardFrame.children;
  assert.deepEqual(cells.map(n => n.firstElementChild.textContent), ['A', 'B', 'C']);
  const [name, check, mark, pill, badge] = cells[0].children;
  assert.equal(name.className, 'cell-label');
  assert.equal(check.hidden, true);
  assert.equal(mark.tag, 'svg');
  assert.equal(pill.className, 'swing-pill');
  assert.equal(pill.hidden, false);
  assert.equal(badge.hidden, true);
  state.region.width_mm = 861.964415;
  state.layout.bounds.h = 700 / 3;
  state.layout.locks.col[0] = true;
  state.layout.locks.row[0] = true;
  state.selection = ['d0'];
  pill.click();
  reply();
  assert.equal(check.hidden, false);
  assert.equal(badge.hidden, false);
  assert.equal(badge.textContent, '宽锁·高锁');
  assert.equal(cells[1].children.at(-1).textContent, '高锁');
  assert.equal(dom.stagePickedBadge.textContent, '拾取面 ≈861.964 × 724 mm');
  assert.equal(dom.frameSizeBadge.textContent, '成品 1004 × ≈233.333 mm');
  assert.equal(dom.popWidthInput.value, '≈333.333');
  dom.popWidthInput.blur();
  assert.equal(sent.length, 1);
  state.layout.locks.row[0] = false;
  dom.popWidthLockBtn.click();
  reply();
  assert.equal(badge.textContent, '宽锁');
  assert.equal(cells[1].children.at(-1).hidden, true);
});

test('首次点击光标置末，四则输入在 Enter、Tab、change、失焦时仅提交一次，Esc 恢复原值', () => {
  const { dom, sent, emit, edit, key, reply } = dialog();
  const input = dom.offsetInput;
  emit('mousedown', input);
  assert.deepEqual(input.caret, [1, 1]);
  edit(input, '−(18 + 2) × 3 ÷ 4');
  assert.ok(key(input, 'Enter').prevented);
  emit('change', input);
  input.blur();
  assert.deepEqual(sent, [{ type: 'set', field: 'offset', value: '-15' }]);
  reply();
  edit(dom.topClearanceInput, '-2 + 3 * 4 / 2');
  key(dom.topClearanceInput, 'Tab');
  dom.topClearanceInput.blur();
  reply();
  assert.deepEqual(sent[1], { type: 'set', field: 'blank_top', value: '4' });
  edit(input, '12');
  key(input, 'Escape');
  input.blur();
  assert.equal(input.value, '0');
  assert.ok(key(dom.generateBtn, 'Enter').prevented);
  assert.equal(sent.length, 2);
});

test('算式错误保留草稿并阻止生成，修正后先提交输入，扇数改变须再次确认', () => {
  const { dom, state, sent, edit, reply, key } = dialog();
  edit(dom.colsInput, '1/0');
  dom.generateBtn.click();
  assert.equal(dom.colsInput.value, '1/0');
  assert.equal(dom.generateBtn.disabled, true);
  assert.equal(sent.length, 0);
  key(dom.colsInput, 'Escape');
  edit(dom.colsInput, '1+1');
  dom.generateBtn.click();
  assert.deepEqual(sent, [{ type: 'set', field: 'cols', value: '2' }]);
  state.params.cols = state.layout.count = 2;
  state.layout.widths = [501, 501];
  state.layout.doors.pop();
  reply();
  assert.equal(sent.length, 1);
  assert.match(dom.toastBar.textContent, /再次点击/);
  assert.equal(dom.statsText.children[1].textContent, '2');
  dom.generateBtn.click();
  assert.deepEqual(sent[1], { type: 'generate', count: 2 });
});

test('三种拾取、文本撤销优先、面板历史和直接退出', () => {
  const { dom, sent, calls, key, reply } = dialog();
  for (const pick of [dom.pickFaceBtn, dom.pickDiagBtn, dom.pick3PtBtn]) {
    pick.click();
    reply();
  }
  key(dom.offsetInput, 'z', true);
  key(dom.canvasStage, 'z', true);
  reply();
  key(dom.canvasStage, 'y', true);
  assert.deepEqual(sent, [
    { type: 'repick', method: 'face' }, { type: 'repick', method: 'diag' }, { type: 'repick', method: '3pt' },
    { type: 'undo' }, { type: 'redo' }
  ]);
  dom.closeBtn.click();
  assert.deepEqual(calls, ['ready', 'close']);
});

test('底栏取消丢弃草稿不关闭窗口，顶栏关闭按钮发送 close', () => {
  const { dom, sent, calls } = dialog();
  dom.cancelBtn.click();
  assert.deepEqual(sent, [{ type: 'cancel' }]);
  assert.deepEqual(calls, ['ready']);
  dom.closeBtn.click();
  assert.deepEqual(calls, ['ready', 'close']);

  const active = dialog({ empty: true });
  active.window.SuDoor.picking('face', 1);
  active.dom.cancelBtn.click();
  assert.deepEqual(active.calls, ['ready', 'cancel']);
});

test('三枚拾取按钮仅在某方式处于 picking_active 时高亮', () => {
  const { dom, reply, window } = dialog();
  for (const btn of [dom.pickFaceBtn, dom.pickDiagBtn, dom.pick3PtBtn]) {
    assert.equal(btn.getAttribute('aria-pressed'), 'false');
    assert.equal(btn.className, '');
  }
  dom.pickDiagBtn.click();
  reply({ picking_active: true, pick_tool: 'diag' });
  assert.equal(dom.pickFaceBtn.getAttribute('aria-pressed'), 'false');
  assert.equal(dom.pickDiagBtn.getAttribute('aria-pressed'), 'true');
  assert.equal(dom.pick3PtBtn.getAttribute('aria-pressed'), 'false');
  window.SuDoor.picking_state(false, 'diag', 2);
  for (const btn of [dom.pickFaceBtn, dom.pickDiagBtn, dom.pick3PtBtn]) {
    assert.equal(btn.getAttribute('aria-pressed'), 'false');
    assert.equal(btn.className, '');
  }
});


test('重新联动只改联动标记，共用缝宽必须经二选一确认', () => {
  const { dom, state, sent, reply } = dialog();
  state.params.extension.top = 9;
  state.params.gap_split = true;
  state.params.horizontal_gap = 3;
  dom.extLinkedCheck.checked = true;
  dom.extLinkedCheck.onchange();
  reply();
  assert.equal(dom.extTop.value, '9');
  assert.equal(dom.extBottom.value, '0');
  dom.toggleSplitGapBtn.click();
  reply({ error: { code: 'confirm_join' } });
  assert.equal(dom.modalBackdrop.hidden, false);
  assert.match(dom.modalFoot.children[2].textContent, /竖缝 2/);
  dom.modalFoot.children[1].click();
  assert.deepEqual(sent, [
    { type: 'set', field: 'extension_linked', value: true },
    { type: 'set', field: 'gap_split', value: false },
    { type: 'accept', keep: 'horizontal_gap' }
  ]);
  reply();
  assert.equal(dom.modalBackdrop.hidden, true);
});

test('候选须经确认才能一次提交，不增加锁动作', () => {
  const { dom, sent } = dialog();
  dom.contextBar.children.at(-1).click();
  assert.equal(sent.length, 0);
  assert.equal(dom.modalFoot.children[1].textContent, '确认应用差宽');
  dom.modalFoot.children[1].click();
  assert.deepEqual(sent, [{ type: 'set', field: 'widths', value: [333.5, 333, 333.5] }]);
});

test('双击打开浮窗，外围、内联和浮窗共用列宽锁，选开向即收起', () => {
  const { dom, state, sent, reply, edit } = dialog();
  const door = dom.boardFrame.children[0];
  dom.canvasStage.onclick({ target: door, detail: 2 });
  state.selection = ['d0'];
  reply();
  assert.equal(dom.doorPopover.hidden, false);
  edit(dom.popWidthInput, '330+3');
  dom.popWidthInput.blur();
  assert.deepEqual(sent[1], { type: 'resize', axis: 'col', index: 0, value: '333' });
  state.layout.widths = [333, 334, 333];
  reply();
  dom.popWidthLockBtn.click();
  assert.deepEqual(sent[2], { type: 'lock', axis: 'col', index: 0, value: true });
  state.layout.locks.col[0] = true;
  reply();
  const ruler = dom.boardWrap.children.find(n => n.firstElementChild?.dataset.key === 'col.0');
  for (const input of [ruler.firstElementChild, dom.popWidthInput, dom.contextBar.children[1].firstElementChild]) {
    assert.equal(input.value, '333.0');
    assert.equal(input.readOnly, true);
  }
  dom.swingCards.children[2].click();
  assert.deepEqual(sent[3], { type: 'opening', id: 'd0', opening: 'up' });
  assert.equal(dom.doorPopover.hidden, true);
});

test('完整选区恰好两扇相邻才能设为对开，整组选中只显示批量开向', () => {
  const { dom, state, sent, reply, window } = dialog();
  const action = name => dom.contextBar.children.find(n => n.textContent === name);
  dom.canvasStage.onclick({ target: dom.boardFrame.children[1], ctrlKey: true });
  assert.deepEqual(sent[0], { type: 'select', ids: ['d1'], toggle: true });
  state.selection = ['d0', 'd1'];
  state.can_pair = true;
  reply();
  action('设为对开').click();
  assert.deepEqual(sent[1], { type: 'pair' });
  reply();
  dom.selectAllBtn.click();
  state.selection = sent[2].ids;
  reply();
  assert.equal(state.selection.length, 3);
  assert.equal(action('设为对开'), undefined);
  const group = dom.contextBar.children[1];
  const menu = group.children[1];
  assert.equal(menu.children.length, 4);
  menu.getBoundingClientRect = () => ({ left: window.innerWidth - 230, right: window.innerWidth + 10 });
  group.firstElementChild.click();
  assert.equal(menu.style.transform, 'translateX(-18px)');
  group.firstElementChild.click();
  menu.getBoundingClientRect = () => ({ left: -30, right: 210 });
  group.firstElementChild.click();
  assert.equal(menu.style.transform, 'translateX(38px)');
  group.children[1].children[1].click();
  assert.deepEqual(sent[3], { type: 'batch_opening', opening: 'right' });
});

test('配置使用宿主下发名称，内置、保存和删除动作分离', () => {
  const { dom, sent, reply } = dialog();
  assert.equal(dom.presetSelect.options.length, 5);
  dom.presetSelect.value = 'p:半盖 9mm';
  dom.presetSelect.onchange();
  reply();
  dom.savePresetBtn.click();
  dom.modalBody.firstElementChild.value = '新配置';
  dom.modalFoot.children[1].click();
  reply();
  dom.morePresetBtn.click();
  dom.modalBody.firstElementChild.value = '样板';
  dom.modalFoot.children[1].click();
  assert.deepEqual(sent, [
    { type: 'load_config', name: '半盖 9mm', preset: true },
    { type: 'save_config', name: '新配置' }, { type: 'delete_config', name: '样板' }
  ]);
});

test('滚轮缩放保持指针下的投影，中键平移和适配不改会话或拾取面徽标', () => {
  const { dom, sent } = dialog();
  const stage = dom.canvasStage;
  const wrap = dom.boardWrap;
  const initial = wrap.getBoundingClientRect();
  const x = initial.left + initial.width * 0.3;
  const y = initial.top + initial.height * 0.7;
  stage.onwheel({ target: stage, clientX: x, clientY: y, deltaY: -100, preventDefault() {} });
  const next = wrap.getBoundingClientRect();
  assert.ok(Math.abs(next.left + next.width * 0.3 - x) < 1e-9);
  assert.ok(Math.abs(next.top + next.height * 0.7 - y) < 1e-9);
  assert.equal(dom.zoomVal.textContent, '110%');
  stage.onpointerdown({ target: stage, button: 1, clientX: x, clientY: y, pointerId: 1, preventDefault() {} });
  stage.onpointermove({ pointerId: 1, buttons: 4, clientX: x + 30, clientY: y - 10 });
  stage.onpointerup();
  const moved = wrap.getBoundingClientRect();
  assert.ok(Math.abs(moved.left - next.left - 30) < 1e-9);
  assert.ok(Math.abs(moved.top - next.top + 10) < 1e-9);
  dom.zoomFitBtn.click();
  assert.deepEqual(wrap.getBoundingClientRect(), initial);
  assert.equal(dom.stagePickedBadge.textContent, '拾取面 1008 × 724 mm');
  assert.equal(sent.length, 0);
});

test('拖框只选完整门扇，松开后的 click 不清选，Esc 可清选', () => {
  const { dom, state, sent, reply, key } = dialog();
  const stage = dom.canvasStage;
  const second = dom.boardFrame.children[1].getBoundingClientRect();
  stage.onpointerdown({ target: stage, button: 0, clientX: -1, clientY: -1, pointerId: 2 });
  stage.onpointermove({ pointerId: 2, buttons: 1, clientX: second.right + 1, clientY: second.bottom + 1 });
  stage.onpointerup();
  stage.onclick({ target: stage });
  assert.deepEqual(sent[0], { type: 'select', ids: ['d0', 'd1'], toggle: false });
  state.selection = sent[0].ids;
  reply();
  assert.equal(sent.length, 1);
  key(stage, 'Escape');
  assert.deepEqual(sent[1], { type: 'select', ids: [], toggle: false });
});

test('约束冲突只标红受影响的列，保留输入和差额，Esc 丢弃后恢复', () => {
  const { dom, sent, reply, edit, key } = dialog();
  const input = dom.boardWrap.children.find(n => n.firstElementChild?.dataset.key === 'col.1').firstElementChild;
  edit(input, '500+600');
  input.blur();
  const error = { code: 'space', target: 'col', index: 1, delta_mm: 100.25 };
  reply({ invalid: { 'col.1': error }, error });
  assert.equal(input.value, '500+600');
  assert.equal(dom.generateBtn.disabled, true);
  assert.match(dom.toastBar.textContent, /100\.25 mm/);
  assert.equal(dom.toastBar.style.color, '#b91c1c');
  assert.deepEqual(dom.boardFrame.children.map(node => node.className), ['cell', 'cell conflict', 'cell']);
  assert.ok(dom.boardFrame.children.every(node => !node.style.background));
  key(input, 'Escape');
  assert.deepEqual(sent[1], { type: 'discard', key: 'col.1' });
  reply();
  assert.equal(input.value, '≈333.333');
  assert.equal(dom.generateBtn.disabled, false);
});
