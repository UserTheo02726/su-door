(function () {
  'use strict';

  const get = id => document.getElementById(id);
  const bridge = new DoorBridge(json => window.sketchup.dispatch(json), render);
  const fields = Array.from(document.querySelectorAll('#parameters input[inputmode]'));
  const preview = new DoorCanvas.Preview(intent => bridge.submit(intent), setInput);
  const dirty = new Set();
  let configValue = '';
  let noticeTimer;
  const labels = {
    inner_gap: '门间缝', col: '列宽', row: '行高', height: '高度', grid: '分格', door_thickness: '门厚',
    offset: '进退量', vertical_gap: '竖缝', horizontal_gap: '横缝', cols: '列数', rows: '行数',
    blank_top: '上留空', blank_bottom: '下留空',
    'gap.top': '上边缝', 'gap.bottom': '下边缝', 'gap.left': '左边缝', 'gap.right': '右边缝',
    'extension.top': '上延伸', 'extension.bottom': '下延伸',
    'extension.left': '左延伸', 'extension.right': '右延伸'
  };
  const sides = { top: '上', bottom: '下', left: '左', right: '右' };
  const basis = { outer: '柜体外框', opening: '柜口内空' };
  const drafts = new Map();
  let pressedCount = null;

  const display = DoorCanvas.precision;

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
      pair: '请选中两扇左右相邻、上下齐平的门',
      selection: '请重新选择有效门扇',
      confirm_join: '横缝和竖缝不同，请选择要保留的缝宽。',
      fixed: '外包两侧固定，无法修改此尺寸',
      door: '请检查门扇 ' + target + ' 的尺寸和开向',
      closure: where + ' 分格未闭合，请检查尺寸',
      count: '生成数量已变化，请核对后再次点击生成',
      shared: '当前正在编辑共享组件，请退出编辑层后重新拾取',
      reference: '参考几何已变化，请重新拾取',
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

  function setInput(input, value, axis) {
    const key = keyOf(input);
    const text = drafts.get(key) ?? DoorCanvas.dimension(value, axis);
    if (input.value !== text) input.value = text;
    input.setAttribute('aria-invalid', String(Boolean(bridge.current.invalid[key])));
  }

  function renderParams({ params, region, layout }) {
    get('basis').value = params.basis;
    get('region-size').textContent = display(region.width_mm) + ' × ' + display(region.height_mm) + ' mm';
    get('btn-flip').setAttribute('aria-pressed', String(region.flipped));
    for (const button of document.querySelectorAll('[data-step]')) {
      button.disabled = button.dataset.step === '-1' && params[button.dataset.field] <= 1;
    }
    for (const button of document.querySelectorAll('[data-mount]')) {
      button.setAttribute('aria-pressed', String(params.mount === button.dataset.mount));
    }
    const inset = params.mount === 'inset';
    get('extension-compass').classList.toggle('disabled', inset);
    get('extension_linked').disabled = inset;
    for (const id of ['gap_linked', 'extension_linked']) get(id).checked = params[id];
    for (const input of fields) {
      const [name, side] = keyOf(input).split('.');
      input.disabled = name === 'extension' && inset;
      const value = name === 'inner_gap' ? params.vertical_gap : side ? params[name][side] : params[name];
      setInput(input, input.disabled ? 0 : value);
    }
    get('inner_gap').hidden = get('gap-note').hidden = params.gap_split;
    get('split-gaps').hidden = !params.gap_split;
    get('toggle-gaps').textContent = params.gap_split ? '恢复共用' : '横竖缝分设';
    get('cover').hidden = !layout;
    if (layout) {
      const outer = params.basis === 'outer';
      const cover = layout.bounds.cover;
      const format = value => {
        if (!outer) return display(value) + ' mm';
        if (!value) return '齐平';
        return (value > 0 ? '外伸 ' : '内收 ') + display(Math.abs(value)) + ' mm';
      };
      get('cover-title').textContent = outer ? '相对外框' : '实际盖量';
      get('cover-value').textContent = new Set(Object.values(cover)).size === 1 ?
        '四边各' + (outer ? '' : ' ') + format(cover.left) :
        Object.keys(sides).map(side => sides[side] + ' ' + format(cover[side])).join('　');
    }
  }

  function renderConfigs(payload) {
    const select = get('config-select');
    const names = JSON.stringify([payload.presets, payload.configs]);
    if (names !== select.dataset.names) {
      select.dataset.names = names;
      select.replaceChildren(new Option('选择配置', ''));
      for (const preset of [true, false]) {
        const list = preset ? payload.presets : payload.configs;
        if (!list.length) continue;
        const group = document.createElement('optgroup');
        group.label = preset ? '内置配置' : '自定义配置';
        for (const name of list) group.append(new Option(name, (preset ? 'p:' : 'c:') + name));
        select.append(group);
      }
      get('delete-name').replaceChildren(...payload.configs.map(name => new Option(name, name)));
    }
    if (payload.selected !== undefined) {
      if (payload.selected) {
        configValue = (payload.preset ? 'p:' : 'c:') + payload.selected;
        get('config-name').value = payload.preset ? '' : payload.selected;
      } else if (![...select.options].some(option => option.value === configValue)) {
        configValue = '';
      }
    }
    select.value = configValue;
    get('more').disabled = !payload.configs.length;
    get('more').title = payload.configs.length ? '删除自定义配置' : '暂无自定义配置';
  }

  function confirmation(error, params) {
    get('confirmation').hidden = !bridge.confirming;
    get('context').hidden = bridge.confirming;
    for (const id of ['parameters', 'canvas', 'configs', 'basis', 'btn-flip', 'repick']) {
      get(id).inert = bridge.confirming;
    }
    if (!bridge.confirming) return;
    preview.closePopup();
    get('confirm-text').textContent = problem(error);
    const choices = get('decisions');
    choices.replaceChildren();
    const action = (text, intent) => {
      const button = document.createElement('button');
      button.textContent = text;
      button.onclick = () => bridge.submit(intent);
      choices.append(button);
    };
    action('取消', { type: 'dismiss' });
    if (error.code === 'confirm_join') {
      action('保留横缝 ' + display(params.horizontal_gap), { type: 'accept', keep: 'horizontal_gap' });
      action('保留竖缝 ' + display(params.vertical_gap), { type: 'accept', keep: 'vertical_gap' });
    } else {
      if (error.code === 'confirm_basis') action('重新拾取', { type: 'repick' });
      action(error.code === 'confirm_basis' ? '确认基准并应用' : '确认', { type: 'accept' });
    }
  }

  function message(text, isError) {
    const box = get('notice');
    clearTimeout(noticeTimer);
    box.classList.toggle('error', Boolean(isError));
    box.hidden = !text;
    box.textContent = text;
    if (!isError) noticeTimer = setTimeout(() => { box.hidden = true; }, 2200);
  }

  function render(payload, sent) {
    const { state, invalid, error, reference_error: referenceError } = payload;
    if (sent && ['set', 'resize'].includes(sent.type)) {
      const key = sent.field || sent.axis + '.' + sent.index;
      if (!invalid[key] && drafts.get(key) === sent.value) drafts.delete(key);
    }
    if (bridge.confirming) drafts.clear();
    const issue = error || Object.values(invalid)[0] || state.error || referenceError;
    renderParams(state);
    renderConfigs(payload);
    confirmation(error, state.params);
    preview.render(state, issue);
    message(bridge.confirming ? '' : issue ? problem(issue) : payload.notice || '', issue);
    const count = state.layout?.count || 0;
    get('total').textContent = count;
    get('statistics').querySelector('span').textContent = '，留空 ' + (state.layout?.empty_count || 0) + ' 格';
    const blocked = bridge.confirming || Object.keys(invalid).length > 0;
    get('btn-save').disabled = blocked || !count;
    get('config-select').disabled = blocked;
    get('repick').disabled = blocked;
    get('btn-confirm').disabled = blocked || !count || bridge.generating || Boolean(referenceError);
    get('generate-label').textContent = bridge.generating ? '生成中…' : '生成 ' + count + ' 扇';
    get('btn-confirm').title = issue ? problem(issue) : '整批写入当前模型';
  }

  function commit(input) {
    if (!dirty.delete(input)) return;
    const key = keyOf(input);
    const value = drafts.get(key);
    if (input.dataset.key) {
      const [axis, index] = key.split('.');
      bridge.submit({ type: 'resize', axis, index: Number(index), value });
    } else {
      bridge.submit({ type: 'set', field: key, value });
    }
  }

  function cancel() {
    if (bridge.pending?.type === 'generate') return;
    bridge.close();
    window.sketchup.cancel('{}');
  }

  const numeric = input => input.matches('input[inputmode]');
  document.addEventListener('input', ({ target }) => {
    if (!numeric(target) || target.readOnly) return;
    dirty.add(target);
    drafts.set(keyOf(target), target.value);
  });
  document.addEventListener('focusout', event => commit(event.target));
  document.addEventListener('change', ({ target }) => {
    if (numeric(target)) commit(target);
    if (target.id === 'basis' || target.type === 'checkbox') {
      const value = target.type === 'checkbox' ? target.checked : target.value;
      bridge.submit({ type: 'set', field: target.id, value });
    }
  });
  document.addEventListener('keydown', event => {
    const input = event.target;
    if (event.key === 'Enter' && numeric(input)) {
      event.preventDefault();
      input.blur();
    }
    if (event.key !== 'Escape') return;
    event.preventDefault();
    if (document.body.classList.contains('picking')) {
      window.sketchup.cancel_pick('{}');
    } else if (bridge.confirming) {
      bridge.submit({ type: 'dismiss' });
    } else if (numeric(input) && drafts.has(keyOf(input))) {
      const key = keyOf(input);
      dirty.delete(input);
      drafts.delete(key);
      bridge.submit({ type: 'discard', key });
    } else if (!get('config-pop').hidden) {
      get('config-pop').hidden = true;
    } else if (preview.popupId || !get('batch-menu').hidden) {
      preview.closePopup();
    } else if (preview.selected.length) {
      preview.choose([]);
    }
  });

  get('parameters').onclick = event => {
    const button = event.target.closest('button');
    if (!button) return;
    const { mount, field, step } = button.dataset;
    if (step) bridge.submit({ type: 'set', field, step: Number(step) });
    if (mount) bridge.submit({ type: 'set', field: 'mount', value: mount });
    if (button.id === 'toggle-gaps') {
      bridge.submit({ type: 'set', field: 'gap_split', value: !bridge.current.state.params.gap_split });
    }
  };
  get('btn-flip').onclick = () => bridge.submit({ type: 'flip' });
  get('repick').onclick = () => bridge.submit({ type: 'repick' });
  get('cancel-pick').onclick = () => window.sketchup.cancel_pick('{}');

  function configPopup(save) {
    get('config-pop').hidden = false;
    get('config-name').hidden = !save;
    get('delete-name').hidden = save;
    get('config-title').textContent = save ? '保存配置' : '删除自定义配置';
    get('config-submit').textContent = save ? '保存' : '删除所选配置';
    if (save) get('config-name').select();
  }

  get('config-select').onchange = event => {
    const value = event.target.value;
    if (!value) { configValue = ''; return; }
    event.target.value = configValue;
    bridge.submit({ type: 'load_config', name: value.slice(2), preset: value.startsWith('p:') });
  };
  get('btn-save').onclick = () => configPopup(true);
  get('more').onclick = () => configPopup(false);
  get('close-config').onclick = () => { get('config-pop').hidden = true; };
  get('config-submit').onclick = () => {
    const save = !get('config-name').hidden;
    const name = get(save ? 'config-name' : 'delete-name').value;
    if (!name.trim()) { get('config-name').focus(); return; }
    get('config-pop').hidden = true;
    bridge.submit({ type: save ? 'save_config' : 'delete_config', name });
  };
  document.addEventListener('pointerdown', event => {
    if (!event.target.closest('#configs')) get('config-pop').hidden = true;
  });
  for (const id of ['btn-cancel', 'close']) {
    get(id).onmousedown = event => event.preventDefault();
    get(id).onclick = cancel;
  }
  get('btn-confirm').onmousedown = () => { pressedCount = bridge.current?.state.layout?.count; };
  get('btn-confirm').onclick = () => {
    commit(document.activeElement);
    const count = pressedCount ?? bridge.current.state.layout.count;
    pressedCount = null;
    bridge.submit({ type: 'generate', count });
    if (bridge.generating) {
      get('btn-confirm').disabled = true;
      get('generate-label').textContent = '生成中…';
    }
  };

  window.SuDoor = {
    on_state: payload => bridge.receive(payload),
    picking(active) {
      document.body.classList.toggle('picking', active);
      get('pick-strip').hidden = !active;
      get('canvas').inert = active;
      preview.closePopup();
    }
  };
  if (window.sketchup) window.sketchup.dialog_ready('{}');
  else message('请从 SketchUp 扩展菜单打开 su-door 柜体门板。', true);
})();
