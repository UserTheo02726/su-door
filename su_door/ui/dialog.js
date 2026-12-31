(function () {
  'use strict';

  const get = id => document.getElementById(id);
  const bridge = new DoorBridge(json => window.sketchup.dispatch(json), render);
  const fields = Array.from(document.querySelectorAll('.left-panel input[inputmode]'));
  const openings = { left: ['左开', '←'], right: ['右开', '→'], up: ['上翻', '↑'], down: ['下翻', '↓'] };
  const labels = {
    col: '列宽', row: '行高', height: '高度', grid: '分格', door_thickness: '门厚',
    offset: '进退量', vertical_gap: '竖缝', horizontal_gap: '横缝', cols: '列数', rows: '行数',
    blank_top: '上留空', blank_bottom: '下留空',
    'gap.top': '上边缝', 'gap.bottom': '下边缝', 'gap.left': '左边缝', 'gap.right': '右边缝',
    'extension.top': '上延伸', 'extension.bottom': '下延伸',
    'extension.left': '左延伸', 'extension.right': '右延伸'
  };
  const modes = { face: '选面', two_points: '两点', three_points: '三点' };
  const basis = { outer: '柜体外框', opening: '柜口内空' };
  const drafts = new Map();
  let pressedCount = null;

  function display(value) {
    return String(Number(value.toFixed(6)));
  }

  function keyOf(input) {
    return input.dataset.key || input.id.replace(/^(extension|gap)_/, '$1.');
  }

  function problem(error) {
    const target = error.target || '';
    const where = labels[target] || target;
    const index = error.index === undefined ? '' : '第 ' + (error.index + 1) + ' 项';
    const delta = error.delta_mm > 0 ? '，相差 ' + display(error.delta_mm) + ' mm' : '';
    const messages = {
      number: where + '请输入有效数字',
      integer: where + '须为正整数',
      choice: '请选择有效的安装方式或开向',
      limit: '最多支持 ' + error.limit + ' 格',
      inset_basis: '内嵌须选择柜口内空，柜体外框仅支持外盖',
      positive: where + '须大于 0',
      negative: where + '不能为负数',
      blank: '上下留空之和须小于拾取高度',
      space: where + index + ' 扣除留缝及定尺后须大于 0',
      fixed: '外包两侧固定，无法修改此尺寸',
      door: '请检查门扇 ' + target + ' 的尺寸和开向',
      closure: where + ' 分格未闭合，请检查尺寸',
      count: '生成数量已变化，请核对后再次点击生成',
      shared: '当前正在编辑共享组件，请退出编辑层后重新拾取',
      reference: '参考几何已变化，请关闭面板后重新拾取',
      context: '模型或编辑层已变化，请返回原编辑层或重新拾取',
      pending: '请先完成或取消当前操作',
      invalid: '请先修正无效输入',
      invalid_config: '配置数据无效，请检查所选配置',
      stale: '布局已经更新，请核对后重试',
      confirm_basis: '本次配置将按「' + basis[target] + '」解释拾取范围，请核对后应用。',
      confirm_grid: '重排将重置 ' + (error.ids || []).slice(0, 6).join('、') +
        (error.ids?.length > 6 ? ' 等门扇' : '') + ' 的手动设置，重新排布为 ' + error.count + ' 扇。',
      confirm_save: '覆盖已有配置「' + target + '」？',
      confirm_delete: '删除配置「' + target + '」？'
    };
    return (messages[error.code] || error.message || '操作失败，请核对输入') + delta;
  }

  function setInput(input, value, invalid) {
    const key = keyOf(input);
    const text = drafts.has(key) ? drafts.get(key) : display(value);
    if (input.value !== text) input.value = text;
    input.setAttribute('aria-invalid', String(Boolean(invalid[key])));
  }

  function render(payload, sent) {
    const { state, invalid, configs, error, notice, selected } = payload;
    const { region, params, layout } = state;
    if (sent && ['set', 'resize'].includes(sent.type)) {
      const key = sent.field || sent.axis + '.' + sent.index;
      if (!invalid[key] && drafts.get(key) === sent.value) drafts.delete(key);
    }
    if (bridge.confirming) drafts.clear();

    for (const input of fields) {
      const [name, side] = keyOf(input).split('.');
      const disabled = name === 'extension' && params.mount === 'inset';
      input.disabled = disabled;
      setInput(input, disabled ? 0 : side ? params[name][side] : params[name], invalid);
    }
    get('basis').value = params.basis;
    get('mount_' + params.mount).checked = true;
    const size = display(region.width_mm) + ' × ' + display(region.height_mm) + ' mm';
    get('version-tag').textContent = 'su-door v' + payload.version;
    get('area-chip-text').textContent = basis[params.basis] + ' · ' + size;
    get('space-summary').innerHTML = '<dt>拾取尺寸</dt><dd>' + size + '</dd><dt>方式</dt><dd>' +
      modes[region.mode] + '</dd>';
    get('orientation-info').textContent = region.flipped ? '已翻转' : '与拾取时一致';
    get('btn-flip').textContent = region.flipped ? '恢复原朝向' : '翻转安装面';
    renderPlan(state);
    renderLengths('col', layout?.widths || [], invalid);
    renderLengths('row', layout?.heights || [], invalid);

    const select = get('config-select');
    const previous = selected ?? select.value;
    select.replaceChildren(new Option('选择已保存配置', ''));
    configs.forEach(name => select.add(new Option(name, name)));
    select.value = configs.includes(previous) ? previous : '';
    if (selected !== undefined) get('config-name').value = selected;
    const issue = error || Object.values(invalid)[0] || state.error;
    const message = get('message-panel');
    message.hidden = bridge.confirming || (!issue && !notice);
    message.className = issue ? 'message-panel msg msg-error' : 'message-panel msg msg-success';
    message.textContent = issue ? problem(issue) : notice || '';
    get('confirm-change').hidden = !bridge.confirming;
    get('confirm-text').textContent = bridge.confirming ? problem(error) : '';
    document.querySelectorAll('.left-panel, .right-panel, .plan-stage, .editor-block').forEach(section => {
      section.inert = bridge.confirming;
    });
    updateButtons();
  }

  function renderPlan({ region, layout, params }) {
    const canvas = get('plan-canvas');
    canvas.innerHTML = '';
    get('layout-summary').innerHTML = '';
    if (!layout) return;

    const box = layout.bounds;
    const count = layout.count;
    get('layout-summary').innerHTML = '<dt>安装方式</dt><dd>' +
      (params.mount === 'overlay' ? '外盖' : '内嵌') + '</dd><dt>成品外包</dt><dd>' +
      display(box.w) + ' × ' + display(box.h) + ' mm</dd><dt>门板厚度</dt><dd>' +
      display(params.door_thickness) + ' mm</dd><dt>门板数量</dt><dd class="strong">' + count + ' 扇</dd>';

    // 这里只做局部毫米坐标到屏幕坐标的映射。
    const left = Math.min(box.x, 0);
    const bottom = Math.min(box.y, 0);
    const width = Math.max(region.width_mm, box.x + box.w) - left;
    const height = Math.max(region.height_mm, box.y + box.h) - bottom;
    canvas.style.setProperty('--ratio', String(width / height));
    const rect = (x, y, w, h) => 'left:' + (x - left) / width * 100 + '%;bottom:' +
      (y - bottom) / height * 100 + '%;width:' + w / width * 100 + '%;height:' + h / height * 100 + '%';
    const frame = '<div class="zone zone-wall" style="' + rect(0, 0, region.width_mm, region.height_mm) + '"></div>';
    canvas.innerHTML = frame + layout.doors.map(door => {
      const [label, arrow] = openings[door.opening];
      const size = display(door.w) + ' × ' + display(door.h);
      const compact = door.w / width < 0.15 || door.h / height < 0.14;
      return '<button type="button" class="door-chip' + (compact ? ' compact' : '') +
        '" data-door="' + door.id + '" data-opening="' + door.opening + '" title="门板 ' +
        door.id + ' · ' + label + ' · ' + size + ' mm" style="' + rect(door.x, door.y, door.w, door.h) + '">' +
        '<span class="door-arrow">' + arrow + '</span>' +
        (compact ? '' : '<span class="door-index">' + door.id + '</span><span class="door-size">' +
          label + ' · ' + size + ' mm</span>') + '</button>';
    }).join('');
  }

  function renderLengths(axis, lengths, invalid) {
    const row = get(axis + '-size-row');
    if (row.childElementCount !== lengths.length + 1) {
      row.innerHTML = '<span class="editor-title">' + labels[axis] + '</span>' +
        lengths.map((_, index) => '<label class="size-field"><span>' + (index + 1) +
          '</span><span class="size-input-wrap"><input type="text" inputmode="decimal" class="size-input" ' +
          'data-key="' + axis + '.' + index + '" aria-label="第 ' + (index + 1) + ' ' + labels[axis] +
          '"><em>mm</em></span></label>').join('');
    }
    row.querySelectorAll('input').forEach((input, index) => {
      input.disabled = lengths.length === 1;
      setInput(input, lengths[index], invalid);
    });
  }

  function updateButtons() {
    if (!bridge.current) return;
    const { state, invalid } = bridge.current;
    const count = state.layout?.count || 0;
    const blocked = bridge.confirming || bridge.generating || Object.keys(invalid).length > 0;
    get('btn-confirm').disabled = blocked || !count;
    get('btn-confirm').textContent = bridge.generating ? '生成中…' : '生成 ' + count + ' 扇';
    get('btn-save').disabled = blocked || !count;
    get('btn-load').disabled = get('btn-delete').disabled = blocked || !get('config-select').value;
  }

  function edit(input) {
    const key = keyOf(input);
    if (!drafts.has(key)) return;
    const value = drafts.get(key);
    if (input.dataset.key) {
      const [axis, index] = key.split('.');
      bridge.submit({ type: 'resize', axis, index: Number(index), value });
    } else {
      bridge.submit({ type: 'set', field: key, value });
    }
  }

  const isLength = input => input.matches('input[inputmode]');
  document.addEventListener('input', event => {
    if (isLength(event.target)) drafts.set(keyOf(event.target), event.target.value);
  });
  document.addEventListener('change', ({ target }) => {
    if (isLength(target)) edit(target);
    if (target.name === 'mount' || target.id === 'basis') {
      bridge.submit({ type: 'set', field: target.name || target.id, value: target.value });
    }
  });
  document.addEventListener('keydown', event => {
    const input = event.target;
    if (event.key === 'Enter' && isLength(input)) {
      event.preventDefault();
      input.blur();
    }
    if (event.key !== 'Escape') return;
    event.preventDefault();
    if (bridge.confirming) bridge.submit({ type: 'dismiss' });
    else if (isLength(input) && drafts.has(keyOf(input))) {
      const key = keyOf(input);
      drafts.delete(key);
      bridge.submit({ type: 'discard', key });
    } else cancel();
  });

  get('plan-canvas').addEventListener('click', event => {
    const button = event.target.closest('[data-door]');
    if (!button) return;
    const order = Object.keys(openings);
    const opening = order[(order.indexOf(button.dataset.opening) + 1) % order.length];
    bridge.submit({ type: 'opening', id: button.dataset.door, opening });
  });
  get('btn-flip').onclick = () => bridge.submit({ type: 'flip' });
  get('config-select').onchange = updateButtons;
  get('btn-save').onclick = () => bridge.submit({ type: 'save_config', name: get('config-name').value });
  get('btn-load').onclick = () => bridge.submit({ type: 'load_config', name: get('config-select').value });
  get('btn-delete').onclick = () => bridge.submit({ type: 'delete_config', name: get('config-select').value });
  get('accept').onclick = () => bridge.submit({ type: 'accept' });
  get('dismiss').onclick = () => bridge.submit({ type: 'dismiss' });

  function cancel() {
    if (bridge.pending?.type === 'generate') return;
    bridge.close();
    window.sketchup.cancel('{}');
  }

  get('btn-cancel').onmousedown = event => event.preventDefault();
  get('btn-cancel').onclick = cancel;
  get('btn-confirm').onmousedown = () => {
    pressedCount = bridge.current?.state.layout?.count;
  };
  get('btn-confirm').onclick = () => {
    const count = pressedCount ?? bridge.current?.state.layout?.count;
    pressedCount = null;
    bridge.submit({ type: 'generate', count });
    updateButtons();
  };

  window.SuDoor = { on_state: payload => bridge.receive(payload) };
  if (window.sketchup) {
    window.sketchup.dialog_ready('{}');
  } else {
    get('boot-error').hidden = false;
    get('boot-error').textContent = '请通过 SketchUp 的 su-door 柜门生成命令打开面板。';
  }
})();
