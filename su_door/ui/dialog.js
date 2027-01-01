(function () {
  'use strict';

  const get = id => document.getElementById(id);
  const { fmtDim: display, show, button } = DoorCanvas;
  const bridge = new DoorBridge(json => window.sketchup.dispatch(json), render);
  const preview = new DoorCanvas.Preview(intent => bridge.submit(intent), setInput, optimize);
  const fields = {
    cols: get('colsInput'), rows: get('rowsInput'),
    blank_top: get('topClearanceInput'), blank_bottom: get('bottomClearanceInput'),
    door_thickness: get('thicknessInput'), offset: get('offsetInput'),
    'extension.top': get('extTop'), 'extension.left': get('extLeft'),
    'extension.right': get('extRight'), 'extension.bottom': get('extBottom'),
    'gap.top': get('gapTop'), 'gap.left': get('gapLeft'),
    'gap.right': get('gapRight'), 'gap.bottom': get('gapBottom'),
    inner_gap: get('innerGapInput'), horizontal_gap: get('hGapInput'), vertical_gap: get('vGapInput')
  };
  const picks = { face: get('pickFaceBtn'), diag: get('pickDiagBtn'), '3pt': get('pick3PtBtn') };
  const links = { extension_linked: get('extLinkedCheck'), gap_linked: get('gapLinkedCheck') };
  const sides = { top: '上', bottom: '下', left: '左', right: '右' };
  const drafts = new Map();
  const dirty = new Set();
  const backdrop = get('modalBackdrop');
  const generate = get('generateBtn');
  const presets = get('presetSelect');
  let configValue = '';
  let noticeTimer;
  let pickSeq = null;
  let pickingActive = false;
  let pickTool = 'face';
  generate.disabled = true;

  // 仅解析数字、括号和四则运算。未编辑字段始终保留宿主原始精度。
  function calculate(text) {
    const source = text.replace(/^≈/, '').replace(/−/g, '-').replace(/×/g, '*').replace(/÷/g, '/');
    let pos = 0;
    const peek = () => {
      while (pos < source.length && /\s/.test(source[pos])) pos++;
      return source[pos];
    };
    function factor() {
      const ch = peek();
      if (ch === '+' || ch === '-') {
        pos++;
        return (ch === '-' ? -1 : 1) * factor();
      }
      if (ch === '(') {
        pos++;
        const value = sum();
        if (peek() !== ')') return NaN;
        pos++;
        return value;
      }
      const number = /^(?:\d+(?:\.\d*)?|\.\d+)/.exec(source.slice(pos));
      if (!number) return NaN;
      pos += number[0].length;
      return Number(number[0]);
    }
    function product() {
      let value = factor();
      while (peek() === '*' || peek() === '/') {
        const op = source[pos++];
        const right = factor();
        value = op === '*' ? value * right : value / right;
        if (!Number.isFinite(value)) return NaN;
      }
      return value;
    }
    function sum() {
      let value = product();
      while (peek() === '+' || peek() === '-') {
        const op = source[pos++];
        value += (op === '+' ? 1 : -1) * product();
      }
      return value;
    }
    if (source.length > 512) return null;
    const result = sum();
    return peek() === undefined && Number.isFinite(result) ? String(result) : null;
  }

  function problem(error) {
    const target = error.target || '';
    const labels = {
      inner_gap: '门间缝', col: '列宽', row: '行高', height: '高度', grid: '分格', door_thickness: '门厚',
      offset: '进退量', vertical_gap: '竖缝', horizontal_gap: '横缝', cols: '列数', rows: '行数',
      blank_top: '上留空', blank_bottom: '下留空', widths: '列宽', heights: '行高'
    };
    const where = labels[target] || fields[target]?.getAttribute('aria-label') || target;
    const index = error.index == null ? '' : '第 ' + (error.index + 1) + ' 项';
    const delta = error.delta_mm ? '，相差 ' + display(Math.abs(error.delta_mm)) + ' mm' : '';
    const ids = error.ids?.length ? '（' + error.ids.join('、') + '）' : '';
    const messages = {
      number: where + '请输入有效数字或四则算式',
      integer: where + '须为正整数',
      choice: '请选择有效的开向',
      limit: '最多支持 ' + error.limit + ' 格',
      positive: where + '须大于 0',
      negative: where + '不能为负数',
      blank: '上下留空之和须小于拾取高度',
      space: where + index + ' 扣除留缝及定尺后须大于 0',
      pair: '请选中同一行左右相邻的两扇门',
      selection: '请重新选择有效门扇',
      confirm_join: '横缝和竖缝不同，请选择要保留的缝宽。',
      fixed: '外包两侧固定，无法修改此尺寸',
      locked: where + index + ' 已锁定，请检查尺寸',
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
      confirm_grid: '重排为 ' + error.count + ' 扇将重置以下门扇的手动设置',
      confirm_save: '覆盖已有配置「' + target + '」？',
      confirm_delete: '删除配置「' + target + '」？'
    };
    return (error.message || messages[error.code] || where + index + ' 操作失败，请核对输入') + ids + delta;
  }

  function message(text, isError) {
    const toast = get('toastBar');
    clearTimeout(noticeTimer);
    toast.classList.toggle('error', !!isError);
    toast.style.color = isError ? '#b91c1c' : '';
    toast.textContent = text;
    show(toast, !!text);
    if (text && !isError) noticeTimer = setTimeout(() => show(toast, false), 2200);
  }

  function setInput(input, value, axis) {
    const key = input.dataset.key;
    const draft = drafts.get(key);
    const text = draft?.text ?? DoorCanvas.dimension(value, axis);
    if (input.value !== text) input.value = text;
    input.setAttribute('aria-invalid', String(!!(draft?.error || bridge.current.invalid?.[key])));
  }

  function highlightPick(current) {
    for (const [method, btn] of Object.entries(picks)) {
      const active = method === current;
      btn.classList.toggle('active', active);
      btn.setAttribute('aria-pressed', String(active));
    }
  }

  function renderParams({ params, region, layout }) {
    get('colsDecBtn').disabled = params.cols <= 1;
    get('rowsDecBtn').disabled = params.rows <= 1;
    for (const [key, check] of Object.entries(links)) check.checked = params[key];
    get('extLinkLabel').title = '联动从下次编辑延伸值时生效';
    for (const [key, input] of Object.entries(fields)) {
      const [name, side] = key.split('.');
      const value = name === 'inner_gap' ? params.vertical_gap : side ? params[name][side] : params[name];
      setInput(input, value);
    }
    const split = params.gap_split;
    fields.inner_gap.style.display = split ? 'none' : '';
    get('gapLegendRow').style.display = split ? 'none' : '';
    get('splitGapBox').style.display = split ? 'grid' : 'none';
    get('toggleSplitGapBtn').textContent = split ? '恢复共用' : '横竖缝分设';
    const cover = layout?.bounds.cover;
    get('coverSummary').style.display = cover ? '' : 'none';
    if (!cover) return;
    const signed = n => (n < 0 ? '−' : n > 0 ? '+' : '') + display(Math.abs(n));
    get('coverSummaryText').textContent = '相对拾取面：' + (new Set(Object.values(cover)).size === 1 ?
      '四边各 ' + signed(cover.left) : Object.keys(sides).map(k => sides[k] + ' ' + signed(cover[k])).join('　')) + ' mm';
  }

  function renderConfigs({ presets: builtins = [], configs = [], selected, preset }) {
    const names = JSON.stringify([builtins, configs]);
    if (names !== presets.dataset.names) {
      presets.dataset.names = names;
      presets.replaceChildren(new Option('选择配置', ''));
      for (const [prefix, list, title] of [['p:', builtins, '内置配置'], ['c:', configs, '自定义配置']]) {
        if (!list.length) continue;
        const group = document.createElement('optgroup');
        group.label = title;
        for (const name of list) group.append(new Option(name, prefix + name));
        presets.append(group);
      }
    }
    if (selected !== undefined) configValue = selected ? (preset ? 'p:' : 'c:') + selected : '';
    if (![...presets.options].some(option => option.value === configValue)) configValue = '';
    presets.value = configValue;
    get('morePresetBtn').disabled = !configs.length;
  }

  function closeModal() {
    show(backdrop, false);
    document.querySelector('.app').inert = false;
  }

  function dismiss() {
    closeModal();
    if (bridge.confirming) bridge.submit({ type: 'dismiss' });
  }

  function modal(title, body, actions) {
    preview.closePopup();
    get('modalTitle').textContent = title;
    get('modalBody').replaceChildren(body);
    const cancel = button('取消', dismiss);
    const buttons = actions.map(([text, run]) => button(text, () => {
      if (run() !== false && !bridge.confirming) closeModal();
    }, 'btn btn-primary'));
    get('modalFoot').replaceChildren(cancel, ...buttons);
    document.querySelector('.app').inert = true;
    show(backdrop, true, 'flex');
    if (typeof body === 'string') cancel.focus();
    else body.focus();
  }

  function confirmation(error, params) {
    const accept = keep => bridge.submit({ type: 'accept', keep });
    const join = error.code === 'confirm_join';
    modal(join ? '恢复共用' : '请确认', problem(error), join ? [
      ['保留横缝 ' + display(params.horizontal_gap) + ' mm', () => accept('horizontal_gap')],
      ['保留竖缝 ' + display(params.vertical_gap) + ' mm', () => accept('vertical_gap')]
    ] : [['确认', () => accept()]]);
  }

  function optimize(widths) {
    const revision = bridge.current.state.revision;
    modal('优化门宽', '从左至右的列宽（mm）为 ' + widths.map(w => display(w, true)).join('、') + '。保持总净宽和现有锁。', [
      ['确认应用差宽', () => {
        if (bridge.pending || bridge.current.state.revision !== revision) return message(problem({ code: 'stale' }), true);
        bridge.submit({ type: 'set', field: 'widths', value: widths });
      }]
    ]);
  }

  function configPopup(save) {
    const field = document.createElement(save ? 'input' : 'select');
    field.setAttribute('aria-label', '配置名称');
    if (save) {
      field.placeholder = '请输入配置名称';
      if (configValue.startsWith('c:')) field.value = configValue.slice(2);
    } else {
      for (const name of bridge.current.configs) field.append(new Option(name, name));
      if (configValue.startsWith('c:')) field.value = configValue.slice(2);
    }
    modal(save ? '保存配置' : '删除自定义配置', field, [[save ? '保存' : '删除所选配置', () => {
      const name = field.value.trim();
      if (!name) { field.focus(); return false; }
      bridge.submit({ type: save ? 'save_config' : 'delete_config', name });
    }]]);
    if (save) field.select();
  }

  function restrictEditing(restricted) {
    get('canvasStage').inert = restricted;
    for (const control of [...Object.values(fields), ...Object.values(links), get('colsDecBtn'), get('rowsDecBtn'),
      get('colsIncBtn'), get('rowsIncBtn'), get('toggleSplitGapBtn'), get('contextBar'), get('undoBtn'),
      get('redoBtn'), get('equalizeBtn'), get('savePresetBtn'), get('morePresetBtn'), presets]) {
      control.inert = restricted;
    }
  }

  function render(payload, sent) {
    const { state, invalid = {}, error, reference_error: referenceError } = payload;
    if (sent?.type === 'repick' || sent?.type === 'cancel') pickSeq = null;
    pickingActive = !!payload.picking_active;
    if (payload.pick_tool) pickTool = payload.pick_tool;
    if (!pickingActive) pickSeq = null;
    restrictEditing(!state.region || pickSeq !== null);
    if (sent && ['accept', 'dismiss'].includes(sent.type)) closeModal();
    for (const [key, draft] of drafts) {
      if (sent && draft.intent === sent) {
        if (bridge.confirming || (!invalid[key] && !error)) drafts.delete(key);
        else draft.error = invalid[key] || error;
      }
    }
    const draftError = [...drafts.values()].find(d => d.error)?.error;
    const issue = error || draftError || Object.values(invalid)[0] || state.error || referenceError || payload.generation_error;
    renderParams(state);
    highlightPick(pickingActive ? pickTool : null);
    renderConfigs(payload);
    preview.render(state, issue, sent);
    if (bridge.confirming) confirmation(error, state.params);
    message(bridge.confirming ? '' : issue ? problem(issue) : payload.notice || '', issue);
    const count = state.layout?.count ?? 0;
    const total = document.createElement('strong');
    total.textContent = String(count);
    get('statsText').replaceChildren('已布置 ', total, ' 扇');
    const blocked = bridge.confirming || !!draftError || Object.keys(invalid).length > 0;
    get('undoBtn').disabled = blocked || !(state.can_undo ?? payload.can_undo);
    get('redoBtn').disabled = blocked || !(state.can_redo ?? payload.can_redo);
    get('savePresetBtn').disabled = blocked || !state.layout;
    presets.disabled = blocked;
    get('equalizeBtn').disabled = blocked || !state.layout;
    for (const btn of Object.values(picks)) btn.disabled = blocked;
    generate.disabled = blocked || !state.layout || pickSeq !== null || bridge.generating || !!referenceError || !!state.error;
    generate.textContent = bridge.generating ? '生成中…' : '生成 ' + count + ' 扇';
    generate.title = issue ? problem(issue) : state.region ? '整批写入当前模型' : '请先拾取矩形面';
  }

  function commit(input) {
    if (!dirty.delete(input)) return;
    const key = input.dataset.key;
    const draft = drafts.get(key);
    const value = calculate(draft.text);
    const [axis, index] = key.split('.');
    if (value === null) {
      draft.error = { code: 'number', target: axis === 'col' || axis === 'row' ? axis : key,
        index: axis === 'col' || axis === 'row' ? Number(index) : undefined };
      render(bridge.current);
      return;
    }
    draft.intent = axis === 'col' || axis === 'row' ?
      { type: 'resize', axis, index: Number(index), value } : { type: 'set', field: key, value };
    bridge.submit(draft.intent);
  }

  function cancelDraft() {
    if (bridge.pending?.type === 'generate') return;
    drafts.clear();
    dirty.clear();
    preview.closePopup();
    if (bridge.pending) window.sketchup.cancel('{}');
    else bridge.submit({ type: 'cancel' });
  }

  function closePanel() {
    if (bridge.pending?.type === 'generate') return;
    bridge.close();
    window.sketchup.close('{}');
  }

  for (const [key, input] of Object.entries(fields)) {
    input.dataset.key = key;
    input.inputMode = 'decimal';
  }
  const numeric = input => input.matches('input[data-key]');
  document.addEventListener('mousedown', event => {
    const input = event.target;
    if (event.button !== 0 || !numeric(input) || document.activeElement === input) return;
    event.preventDefault();
    input.focus();
    input.setSelectionRange(input.value.length, input.value.length);
  });
  document.addEventListener('input', ({ target }) => {
    if (!numeric(target) || target.readOnly) return;
    dirty.add(target);
    drafts.set(target.dataset.key, { text: target.value });
  });
  document.addEventListener('focusout', event => commit(event.target));
  document.addEventListener('change', event => {
    if (numeric(event.target)) commit(event.target);
  });
  document.addEventListener('keydown', event => {
    const input = event.target;
    if (event.isComposing) return;
    if (event.key === 'Enter' && (numeric(input) || input === generate)) {
      event.preventDefault();
      if (numeric(input)) {
        commit(input);
        input.blur();
      }
      return;
    }
    if (event.key === 'Tab' && numeric(input)) commit(input);
    if (event.ctrlKey && !input.matches('input, textarea, select') && backdrop.hidden && pickSeq === null) {
      const key = event.key.toLowerCase();
      if (key === 'z' || key === 'y') {
        event.preventDefault();
        get(key === 'z' ? 'undoBtn' : 'redoBtn').click();
      }
    }
    if (event.key !== 'Escape') return;
    event.preventDefault();
    if (pickSeq !== null) window.sketchup.cancel_pick('{}');
    else if (!backdrop.hidden) dismiss();
    else if (numeric(input) && drafts.has(input.dataset.key)) {
      const key = input.dataset.key;
      dirty.delete(input);
      drafts.delete(key);
      if (bridge.current.invalid?.[key]) bridge.submit({ type: 'discard', key });
      render({ ...bridge.current, error: null });
    } else if (!preview.popup.hidden || (preview.batchMenu && !preview.batchMenu.hidden)) {
      preview.closePopup();
    } else if (preview.selected.length) preview.choose([]);
  });

  for (const [method, btn] of Object.entries(picks)) {
    btn.onclick = () => {
      if (pickSeq !== null) window.sketchup.switch_pick(JSON.stringify({ seq: pickSeq, method }));
      else bridge.submit({ type: 'repick', method });
    };
  }
  for (const [field, check] of Object.entries(links)) {
    check.onchange = () => bridge.submit({ type: 'set', field, value: check.checked });
  }
  for (const [field, dec, inc] of [
    ['cols', get('colsDecBtn'), get('colsIncBtn')], ['rows', get('rowsDecBtn'), get('rowsIncBtn')]
  ]) {
    dec.onclick = () => bridge.submit({ type: 'set', field, step: -1 });
    inc.onclick = () => bridge.submit({ type: 'set', field, step: 1 });
  }
  get('equalizeBtn').onclick = () => bridge.submit({ type: 'equalize' });
  get('toggleSplitGapBtn').onclick = () => bridge.submit({
    type: 'set', field: 'gap_split', value: !bridge.current.state.params.gap_split
  });
  get('undoBtn').onclick = () => bridge.submit({ type: 'undo' });
  get('redoBtn').onclick = () => bridge.submit({ type: 'redo' });
  presets.onchange = () => {
    const value = presets.value;
    if (!value) { configValue = ''; return; }
    presets.value = configValue;
    bridge.submit({ type: 'load_config', name: value.slice(2), preset: value.startsWith('p:') });
  };
  get('savePresetBtn').onclick = () => configPopup(true);
  get('morePresetBtn').onclick = () => configPopup(false);
  get('modalCloseBtn').onclick = dismiss;
  backdrop.onclick = event => { if (event.target === backdrop) dismiss(); };
  closeModal();
  for (const btn of [get('cancelBtn'), get('closeBtn')]) {
    btn.onmousedown = event => event.preventDefault();
  }
  get('cancelBtn').onclick = cancelDraft;
  get('closeBtn').onclick = closePanel;
  // 保持数字框焦点到 click，统一收口，避免失焦回包抢先改写按钮扇数。
  generate.onmousedown = event => event.preventDefault();
  generate.onclick = () => {
    const count = bridge.current?.state.layout?.count;
    if (!count) return;
    commit(document.activeElement);
    if (generate.disabled || [...drafts.values()].some(draft => draft.error)) return;
    if (count !== bridge.current.state.layout?.count) return message(problem({ code: 'count' }), true);
    bridge.submit({ type: 'generate', count });
    if (bridge.generating) {
      generate.disabled = true;
      generate.textContent = '生成中…';
    }
  };

  window.SuDoor = {
    on_state(payload) {
      const initial = !bridge.current && payload.seq === 0;
      bridge.receive(payload);
      // 首拾和重拾共用请求序号，取消后留在空态，等待用户主动重试。
      if (initial && !bridge.current?.state.region) bridge.submit({ type: 'repick', method: 'face' });
      else if (payload.waiting_pick) bridge.submit({ type: 'repick', method: payload.waiting_pick });
    },
    picking(method, seq) {
      if (bridge.pending?.type !== 'repick' || seq <= bridge.current.seq) return;
      window.SuDoor.picking_state(true, method, seq);
      if (bridge.current.state.region) message('请在模型中拾取，Esc 取消', false);
    },
    picking_state(active, method, seq) {
      pickingActive = !!active;
      if (method) pickTool = method;
      if (pickingActive) {
        if (seq != null) pickSeq = seq;
        highlightPick(pickTool);
        restrictEditing(true);
        generate.disabled = true;
        preview.closePopup();
      } else {
        pickSeq = null;
        highlightPick(null);
        const state = bridge.current?.state;
        if (state) {
          restrictEditing(!state.region);
          const issue = bridge.current.error || state.error || bridge.current.reference_error;
          const blocked = bridge.confirming || Object.keys(bridge.current.invalid || {}).length > 0;
          generate.disabled = blocked || !state.layout || bridge.generating || !!issue;
        }
      }
    }
  };
  if (window.sketchup) window.sketchup.dialog_ready('{}');
  else message('请从 SketchUp 扩展菜单打开 su-door 柜门生成。', true);
})();
