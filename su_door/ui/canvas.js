'use strict';

// 成品尺寸和开向折线来自会话，优化候选仅供用户确认。
const DoorCanvas = (() => {
  const get = id => document.getElementById(id);
  const label = { left: '左开', right: '右开', up: '上翻', down: '下翻' };
  const px = value => value + 'px';
  function fmtDim(value, isWidth = false) {
    if (!Number.isFinite(value)) return '0';
    const rounded4 = Math.round(value * 10000) / 10000;
    if (Math.abs(value * 1000 - Math.round(value * 1000)) > 1e-3 &&
        Math.abs(value * 10000 - Math.round(value * 10000)) > 1e-2) return '≈' + value.toFixed(3);
    return isWidth && Number.isInteger(rounded4) ? rounded4.toFixed(1) : String(rounded4);
  }

  const dimension = (value, axis) => fmtDim(value, axis === 'col');

  function indexToLabel(index) {
    let text = '';
    for (let i = index + 1; i > 0; i = Math.floor((i - 1) / 26)) {
      text = String.fromCharCode(65 + (i - 1) % 26) + text;
    }
    return text;
  }

  function contained(box, rect) {
    return rect.left >= box.left && rect.top >= box.top && rect.right <= box.right && rect.bottom <= box.bottom;
  }

  function popupPosition(width, height, popup, anchor) {
    const clamp = (n, max) => Math.max(8, Math.min(n, max - 8));
    const reverse = anchor.right + 14 + popup.width > width - 8;
    const midY = (anchor.top + anchor.bottom) / 2;
    const top = clamp(midY - popup.height / 2, height - popup.height);
    const x = reverse ? anchor.left - popup.width - 14 : anchor.right + 14;
    return { reverse, left: clamp(x, width - popup.width), top, tip: clamp(midY - top - 6, popup.height - 12) };
  }

  // 标注拥挤时优先保留当前选中位置，再按实际屏幕间距避让。
  function visibleTicks(centers, gap, priority) {
    const used = new Map();
    const indices = new Set();
    const add = i => {
      const bucket = Math.floor(centers[i] / gap);
      for (const neighbor of [bucket - 1, bucket, bucket + 1]) {
        if (used.has(neighbor) && Math.abs(centers[i] - used.get(neighbor)) < gap) return;
      }
      used.set(bucket, centers[i]);
      indices.add(i);
    };
    priority.forEach(add);
    centers.forEach((_, i) => add(i));
    return indices;
  }

  // 半毫米为一格，成对分配余量。锁定列的镜像也必须保持同宽。
  function widthCandidate(widths, locks) {
    if (widths.length < 3) return null;
    const whole = n => Math.abs(n - Math.round(n)) < 1e-7;
    if (widths.every((w, i) => whole(w * 2) && w === widths[widths.length - 1 - i])) return null;
    const total = widths.reduce((sum, width) => sum + width * 2, 0);
    if (!whole(total)) return null;
    let remaining = Math.round(total);
    const result = [];
    const pairs = [];
    let center = null;
    for (let left = 0, right = widths.length - 1; left <= right; left++, right--) {
      if (locks[left] || locks[right]) {
        const fixed = widths[locks[left] ? left : right];
        if (!whole(fixed * 2) || (locks[left] && locks[right] && widths[left] !== widths[right])) return null;
        result[left] = result[right] = fixed;
        remaining -= Math.round(fixed * 2) * (left === right ? 1 : 2);
      } else if (left === right) center = left;
      else pairs.push([left, right]);
    }
    const free = pairs.length * 2 + Number(center !== null);
    if (!free || remaining < free) return null;
    const base = Math.floor(remaining / free);
    let extra = remaining % free;
    if (center !== null) {
      result[center] = (base + extra % 2) / 2;
      extra -= extra % 2;
    }
    if (extra % 2) return null;
    pairs.forEach(([left, right], i) => {
      result[left] = result[right] = (base + Number(i < extra / 2)) / 2;
    });
    return widths.some((w, i) => Math.abs(w - result[i]) > 1e-7) ? result : null;
  }

  function affected(door, issue) {
    if (!issue) return false;
    if (issue.ids?.includes(door.id) || issue.target === door.id) return true;
    const axis = issue.axis || ({ widths: 'col', heights: 'row' })[issue.target] || issue.target;
    return (axis === 'col' || axis === 'row') && (issue.index == null || door[axis] === issue.index);
  }

  function element(tag, className, styles = {}) {
    const node = document.createElement(tag);
    node.className = className;
    Object.assign(node.style, styles);
    return node;
  }

  function button(text, action, className = 'btn') {
    const node = element('button', className);
    node.type = 'button';
    node.textContent = text;
    node.onclick = action;
    return node;
  }

  function place(node, x, y, width, height) {
    Object.assign(node.style, { position: 'absolute', left: px(x), top: px(y) });
    if (width != null) node.style.width = px(width);
    if (height != null) node.style.height = px(height);
  }

  function show(node, visible, display = 'block') {
    node.hidden = !visible;
    node.classList.toggle('show', visible);
    node.style.display = visible ? display : 'none';
    node.style.visibility = visible ? 'visible' : 'hidden';
    node.style.opacity = visible ? '1' : '0';
  }

  function cards(container, choose) {
    for (const [opening, text] of Object.entries(label)) {
      const card = button(text, () => choose(opening), 'swing-card');
      const hinge = { left: 'Left', right: 'Right', up: 'Top', down: 'Bottom' }[opening];
      const icon = element('span', 'hinge', {
        display: 'inline-block', width: '18px', height: '22px', border: '1px solid #7dd3fc',
        ['border' + hinge]: '4px solid #0369a1', background: '#e0f2fe', margin: '3px'
      });
      card.dataset.opening = opening;
      card.prepend(icon);
      container.append(card);
    }
  }

  class Preview {
    constructor(submit, setInput, optimize) {
      this.submit = submit;
      this.setInput = setInput;
      this.optimize = optimize;
      this.stage = get('canvasStage');
      this.wrap = get('boardWrap');
      this.plan = get('boardFrame');
      this.popup = get('doorPopover');
      this.context = get('contextBar');
      this.empty = element('div', 'canvas-empty');
      this.empty.textContent = '请在 SketchUp 视口中拾取矩形面，或点击左侧三种方式切换';
      this.empty.hidden = true;
      this.stage.append(this.empty);
      this.nodes = new Map();
      this.selected = [];
      this.rules = [];
      this.resetView();
      Object.assign(this.stage.style, { position: 'relative', overflow: 'hidden', touchAction: 'none' });
      Object.assign(get('stagePickedBadge').style, {
        position: 'absolute', right: '12px', bottom: '10px', pointerEvents: 'none', zIndex: '5'
      });
      Object.assign(this.wrap.style, { position: 'absolute', transform: 'none', margin: '0', padding: '0' });
      Object.assign(this.plan.style, { overflow: 'visible', border: 'none', background: 'none', boxShadow: 'none' });
      this.picked = element('div', 'picked-frame', {
        boxSizing: 'border-box', border: '2px dashed #ec4899', background: '#ec489910', pointerEvents: 'none'
      });
      for (const x of ['left', 'right']) for (const y of ['top', 'bottom']) {
        this.picked.append(element('i', '', {
          position: 'absolute', [x]: '-5px', [y]: '-5px', background: '#ec4899', width: '8px', height: '8px'
        }));
      }
      this.wrap.insertBefore(this.picked, this.plan);
      this.popDims = {
        col: [get('popWidthInput'), get('popWidthLockBtn'), get('popWidthLabel')],
        row: [get('popHeightInput'), get('popHeightLockBtn'), get('popHeightLabel')]
      };
      cards(get('swingCards'), opening => {
        this.submit({ type: 'opening', id: this.popupId, opening });
        this.closePopup();
      });
      this.closePopup();
      this.bind();
      new ResizeObserver(() => this.arrange()).observe(this.stage);
    }

    resetView() {
      this.zoom = 1;
      this.panX = this.panY = 0;
    }

    render(state, issue, sent) {
      const old = this.state;
      this.state = state;
      const { params, region, layout, selection } = state;
      get('layoutModePill').textContent = params.cols + ' 列 × ' + params.rows + ' 行';
      const size = (w, h) => fmtDim(w) + ' × ' + fmtDim(h) + ' mm';
      this.empty.hidden = !!region;
      get('stagePickedBadge').hidden = !region;
      get('stagePickedBadge').textContent = region ? '拾取面 ' + size(region.width_mm, region.height_mm) : '';
      get('frameSizeBadge').textContent = layout ? '成品 ' + size(layout.bounds.w, layout.bounds.h) : '';
      const ids = new Set(selection);
      this.selected = layout?.doors.filter(d => ids.has(d.id)) || [];
      const changed = !old?.layout || !layout || old.params.cols !== params.cols ||
        old.params.rows !== params.rows || layout.doors.some(d => !this.nodes.has(d.id));
      if (changed || sent?.type === 'repick') {
        this.closePopup();
        this.resetView();
      }
      if (changed) {
        this.plan.replaceChildren();
        this.nodes.clear();
        for (const { group, number } of this.rules) { group.remove(); number.remove(); }
        this.rules = [];
        if (layout) this.buildGrid(layout);
      }
      if (sent?.type === 'select' && !ids.has(this.popupId) && sent.ids.includes(this.popupId)) this.closePopup();
      this.wrap.style.display = layout ? 'block' : 'none';
      get('selectAllBtn').disabled = !layout;
      for (const door of layout?.doors || []) {
        const { node, mark, pill, badge } = this.nodes.get(door.id);
        const selected = ids.has(door.id);
        const conflict = affected(door, issue);
        node.classList.toggle('selected', selected);
        node.classList.toggle('conflict', conflict);
        node.setAttribute('aria-selected', String(selected));
        badge.textContent = [layout.locks.col[door.col] ? '宽锁' : '', layout.locks.row[door.row] ? '高锁' : '']
          .filter(Boolean).join('·');
        node.title = '第 ' + (door.row + 1) + ' 行 · 第 ' + (door.col + 1) + ' 列 · ' +
          label[door.opening] + ' · ' + size(door.w, door.h);
        mark.setAttribute('viewBox', '0 0 ' + door.w + ' ' + door.h);
        mark.firstElementChild.setAttribute('points', door.mark.map(point => point.join(',')).join(' '));
        pill.textContent = label[door.opening] + ' ▾';
      }
      this.renderContext();
      this.arrange();
    }

    buildGrid(layout) {
      for (const door of layout.doors) {
        const node = element('div', 'cell');
        node.tabIndex = 0;
        node.dataset.cellId = door.id;
        node.setAttribute('role', 'option');
        const name = element('span', 'cell-label');
        name.textContent = indexToLabel(door.row * layout.widths.length + door.col);
        const check = element('span', 'cell-check');
        check.innerHTML = '<svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" ' +
          'stroke-width="3" aria-hidden="true"><polyline points="20 6 9 17 4 12"/></svg>';
        node.innerHTML = '<svg class="cell-svg" preserveAspectRatio="none" aria-hidden="true">' +
          '<polyline stroke-width="1.5" vector-effect="non-scaling-stroke"/></svg>';
        const mark = node.firstElementChild;
        const pill = button('', () => this.choose([door.id], false, door.id), 'swing-pill');
        pill.dataset.openPopover = door.id;
        const badge = element('span', 'cell-lock-badge');
        node.prepend(check);
        node.prepend(name);
        node.append(pill, badge);
        this.plan.append(node);
        this.nodes.set(door.id, { node, check, mark, pill, badge });
      }
      for (const axis of ['col', 'row']) {
        const col = axis === 'col';
        const values = col ? layout.widths : layout.heights;
        values.forEach((_, index) => {
          const { group, input, lock } = this.createDimension(axis);
          const name = '第 ' + (index + 1) + (col ? ' 列' : ' 行');
          input.setAttribute('aria-label', name + (col ? '宽度' : '高度'));
          const number = button(index + 1, event => {
            const doors = this.state.layout.doors.filter(d => d[axis] === index);
            this.choose(doors.map(d => d.id), event.ctrlKey);
          }, 'axis-number');
          number.title = '选中' + name;
          Object.assign(number.style, { borderRadius: '5px', border: '0', cursor: 'pointer', padding: '0' });
          this.wrap.append(group, number);
          this.rules.push({ axis, index, group, input, lock, number });
        });
      }
    }

    createDimension(axis) {
      const group = element('div', 'dim-chip', { width: '96px' });
      const input = element('input', 'num', { width: '72px' });
      input.type = 'text';
      const lock = this.popDims[axis][1].cloneNode(true);
      lock.removeAttribute('id');
      group.append(input, lock);
      return { group, input, lock };
    }

    dimension(axis, index, input, lock) {
      const layout = this.state.layout;
      const values = axis === 'col' ? layout.widths : layout.heights;
      const locked = Boolean(layout.locks[axis][index]);
      input.dataset.key = axis + '.' + index;
      input.inputMode = 'decimal';
      input.readOnly = values.length === 1 || locked;
      this.setInput(input, values[index], axis);
      input.parentElement.classList.toggle('locked', locked);
      lock.classList.toggle('locked', locked);
      lock.setAttribute('aria-pressed', String(locked));
      lock.title = (locked ? '解锁' : '锁定') + (axis === 'col' ? '列宽' : '行高');
      lock.setAttribute('aria-label', lock.title);
      lock.querySelector('.shackle-open').style.display = locked ? 'none' : 'block';
      lock.querySelector('.shackle-closed').style.display = locked ? 'block' : 'none';
      lock.onclick = () => this.submit({ type: 'lock', axis, index, value: !locked });
    }

    arrange() {
      const layout = this.state?.layout;
      if (!layout) return;
      const { bounds, doors } = layout;
      const { width_mm: width, height_mm: height } = this.state.region;
      const w = this.stage.clientWidth;
      const h = this.stage.clientHeight;
      if (!w || !h) return;
      // 世界坐标原点在拾取面左下，屏幕坐标 Y 轴向下。两种矩形共用一个变换。
      const minX = Math.min(0, bounds.x);
      const maxY = Math.max(height, bounds.y + bounds.h);
      const spanX = Math.max(width, bounds.x + bounds.w) - minX;
      const spanY = maxY - Math.min(0, bounds.y);
      const scale = Math.min(Math.max(1, w - 180) / spanX, Math.max(1, h - 130) / spanY) * this.zoom;
      const left = (w - spanX * scale) / 2 + 60 + this.panX;
      const top = (h - spanY * scale) / 2 + 20 + this.panY;
      place(this.wrap, left, top, spanX * scale, spanY * scale);
      place(this.picked, -minX * scale, (maxY - height) * scale, width * scale, height * scale);
      const dx = (bounds.x - minX) * scale;
      const dy = (maxY - bounds.y - bounds.h) * scale;
      place(this.plan, dx, dy, bounds.w * scale, bounds.h * scale);
      const centers = { row: [], col: [] };
      for (const door of doors) {
        const { node, check, pill, badge } = this.nodes.get(door.id);
        const x = (door.x - bounds.x) * scale;
        const y = (bounds.y + bounds.h - door.y - door.h) * scale;
        const dw = door.w * scale;
        const dh = door.h * scale;
        place(node, x, y, dw, dh);
        check.hidden = node.getAttribute('aria-selected') !== 'true' || dw <= 46 || dh <= 46;
        pill.hidden = dw < 68 || dh < 48;
        badge.hidden = !badge.textContent || dw < 95 || dh < 56;
        centers.col[door.col] = dx + x + dw / 2;
        centers.row[door.row] = dy + y + dh / 2;
      }
      this.renderRulers(centers);
      get('zoomVal').textContent = Math.round(this.zoom * 100) + '%';
      get('zoomInBtn').disabled = this.zoom >= 6;
      get('zoomOutBtn').disabled = this.zoom <= 0.25;
      this.refreshPopup();
      this.positionBatchMenu();
    }

    renderRulers(centers) {
      const all = get('selectAllBtn');
      place(all, -131, -50, 100, 28);
      all.setAttribute('aria-pressed', String(this.selected.length === this.state.layout.count));
      for (const axis of ['col', 'row']) {
        const col = axis === 'col';
        const counts = new Map();
        for (const d of this.selected) counts.set(d[axis], (counts.get(d[axis]) || 0) + 1);
        const priority = new Set(counts.keys());
        const visible = visibleTicks(centers[axis], col ? 102 : 34, priority);
        const numbers = visibleTicks(centers[axis], 25, priority);
        for (const rule of this.rules) {
          if (rule.axis !== axis) continue;
          const { group, input, lock, index, number } = rule;
          const center = centers[axis][index];
          this.dimension(axis, index, input, lock);
          group.style.display = visible.has(index) ? 'flex' : 'none';
          number.style.display = numbers.has(index) ? 'block' : 'none';
          const full = counts.get(index) === (col ? this.state.params.rows : this.state.params.cols);
          number.setAttribute('aria-pressed', String(full));
          number.style.background = full ? '#7dd3fc' : '#e2e8f0';
          place(group, col ? center - 48 : -132, col ? -61 : center - 14, 96, 28);
          place(number, col ? center - 11 : -28, col ? -28 : center - 11, 22, 22);
        }
      }
    }

    renderContext() {
      const { layout, can_pair: canPair } = this.state;
      const [first, second] = this.selected;
      const count = this.selected.length;
      const pair = count === 2 && canPair && first.row === second.row && Math.abs(first.col - second.col) === 1;
      this.candidate = layout && widthCandidate(layout.widths, layout.locks.col);
      const key = JSON.stringify([!!this.state.region, !!layout, count, first?.id, pair, !!this.candidate]);
      if (key !== this.contextKey) {
        this.contextKey = key;
        this.context.replaceChildren();
        this.batchMenu = null;
        this.inline = [];
        if (!layout) {
          this.context.append(this.state.region ? '请调整参数' : '等待拾取');
        } else if (!count) {
          this.context.append('单击选门 · Ctrl 多选 · 拖框选择 · 中键拖动平移 · 双击设置');
        } else if (count === 1) {
          for (const axis of ['col', 'row']) {
            const dim = this.createDimension(axis);
            const text = axis === 'col' ? '宽' : '高';
            dim.input.setAttribute('aria-label', text);
            this.context.append(text, dim.group);
            this.inline.push({ ...dim, axis });
          }
          this.context.append(button('开向', () => {
            this.popupId = first.id;
            this.refreshPopup();
          }));
        } else {
          this.context.append('已选 ' + count + ' 扇');
          if (pair) this.context.append(button('设为对开', () => this.submit({ type: 'pair' })));
          const group = element('div', 'split-btn-group');
          const menu = this.batchMenu = element('div', 'inline-menu swing-cards');
          show(menu, false);
          cards(menu, opening => {
            this.submit({ type: 'batch_opening', opening });
            this.closePopup();
          });
          group.append(button('批量开向 ▾', () => {
            show(menu, menu.hidden, 'grid');
            this.positionBatchMenu();
          }), menu);
          this.context.append(group);
        }
        if (this.candidate) this.context.append(button('优化门宽', () => this.optimize(this.candidate)));
      }
      for (const { axis, input, lock } of this.inline) this.dimension(axis, first[axis], input, lock);
    }

    positionBatchMenu() {
      const menu = this.batchMenu;
      if (!menu || menu.hidden) return;
      menu.style.transform = '';
      const { left, right } = menu.getBoundingClientRect();
      const shift = Math.max(8 - left, Math.min(0, window.innerWidth - 8 - right));
      if (shift) menu.style.transform = 'translateX(' + px(shift) + ')';
    }

    choose(ids, toggle = false, popupId = null) {
      this.closePopup();
      this.popupId = popupId;
      this.submit({ type: 'select', ids, toggle });
    }

    closePopup() {
      this.popupId = null;
      show(this.popup, false);
      if (this.batchMenu) show(this.batchMenu, false);
    }

    refreshPopup() {
      const door = this.selected.find(d => d.id === this.popupId);
      if (!door) return;
      get('popoverSub').textContent = '第 ' + (door.row + 1) + ' 行 · 第 ' + (door.col + 1) + ' 列';
      for (const [axis, [input, lock, title]] of Object.entries(this.popDims)) {
        title.textContent = '第 ' + (door[axis] + 1) + (axis === 'col' ? ' 列宽度' : ' 行高度') + ' (mm)';
        this.dimension(axis, door[axis], input, lock);
      }
      for (const card of get('swingCards').children) {
        const active = card.dataset.opening === door.opening;
        card.classList.toggle('active', active);
        card.setAttribute('aria-pressed', String(active));
      }
      show(this.popup, true);
      const { node, pill } = this.nodes.get(door.id);
      const area = this.stage.getBoundingClientRect();
      const r = (pill.hidden ? node : pill).getBoundingClientRect();
      const box = { left: r.left - area.left, right: r.right - area.left, top: r.top - area.top, bottom: r.bottom - area.top };
      this.popup.style.maxHeight = px(area.height - 16);
      this.popup.style.overflowY = 'auto';
      const pos = popupPosition(area.width, area.height, this.popup.getBoundingClientRect(), box);
      place(this.popup, pos.left, pos.top);
    }

    zoomTo(zoom, event) {
      const rect = this.stage.getBoundingClientRect();
      const x = event ? event.clientX - rect.left : rect.width / 2;
      const y = event ? event.clientY - rect.top : rect.height / 2;
      const next = Math.max(0.25, Math.min(6, zoom));
      const ratio = next / this.zoom;
      this.panX += (x - rect.width / 2 - 60 - this.panX) * (1 - ratio);
      this.panY += (y - rect.height / 2 - 20 - this.panY) * (1 - ratio);
      this.zoom = next;
      this.arrange();
    }

    bind() {
      get('zoomInBtn').onclick = () => this.zoomTo(this.zoom * 1.2);
      get('zoomOutBtn').onclick = () => this.zoomTo(this.zoom / 1.2);
      get('zoomFitBtn').onclick = get('zoomVal').onclick = () => {
        this.resetView();
        this.arrange();
      };
      this.stage.onwheel = event => {
        if (this.popup.contains(event.target)) return;
        event.preventDefault();
        this.zoomTo(event.deltaY < 0 ? this.zoom * 1.1 : this.zoom / 1.1, event);
      };
      get('selectAllBtn').onclick = () => this.choose(this.state.layout.doors.map(d => d.id));
      get('popoverCloseBtn').onclick = () => this.closePopup();
      this.stage.onclick = event => {
        if (this.dragged || !this.state?.layout || event.target.closest('button, input, #doorPopover')) return;
        const id = event.target.closest('[data-cell-id]')?.dataset.cellId;
        if (!id) return this.choose([]);
        const open = event.detail === 2;
        this.choose([id], !open && event.ctrlKey, open ? id : null);
      };
      this.plan.onkeydown = event => {
        const id = event.target.dataset.cellId;
        if (id && ['Enter', ' '].includes(event.key)) {
          event.preventDefault();
          this.choose([id], event.ctrlKey, event.key === 'Enter' ? id : null);
        }
      };
      document.addEventListener('pointerdown', event => {
        if (!this.popup.contains(event.target) && !this.context.contains(event.target)) this.closePopup();
      });
      this.bindDrag();
    }

    bindDrag() {
      let start;
      const box = element('div', 'selection-box', {
        pointerEvents: 'none', border: '1px dashed #0284c7', background: '#38bdf82b', zIndex: '4'
      });
      box.hidden = true;
      this.stage.append(box);
      this.stage.onpointerdown = event => {
        this.dragged = false;
        if (event.button > 1 || event.target.closest('button, input, #doorPopover') || !this.state?.layout) return;
        const pan = event.button === 1 || event.altKey;
        if (pan) event.preventDefault();
        start = { x: event.clientX, y: event.clientY, pan, toggle: event.ctrlKey, id: event.pointerId,
          panX: this.panX, panY: this.panY };
      };
      this.stage.onpointermove = event => {
        if (!start || event.pointerId !== start.id || !event.buttons) return;
        const dx = event.clientX - start.x;
        const dy = event.clientY - start.y;
        if (!this.dragged && Math.hypot(dx, dy) < 4) return;
        if (!this.dragged) this.stage.setPointerCapture(event.pointerId);
        this.dragged = true;
        if (start.pan) {
          this.panX = start.panX + dx;
          this.panY = start.panY + dy;
          this.arrange();
          return;
        }
        const area = this.stage.getBoundingClientRect();
        const left = Math.min(start.x, event.clientX);
        const top = Math.min(start.y, event.clientY);
        const rect = { left, top, right: left + Math.abs(dx), bottom: top + Math.abs(dy) };
        place(box, left - area.left, top - area.top, Math.abs(dx), Math.abs(dy));
        box.hidden = false;
        start.ids = [];
        for (const [id, { node }] of this.nodes) {
          const inside = contained(rect, node.getBoundingClientRect());
          node.style.outline = inside ? '2px solid #0284c7' : '';
          if (inside) start.ids.push(id);
        }
      };
      const finish = commit => {
        if (!start) return;
        if (commit && start.ids) this.choose(start.ids, start.toggle);
        for (const { node } of this.nodes.values()) node.style.outline = '';
        box.hidden = true;
        start = null;
      };
      this.stage.onpointerup = () => finish(true);
      this.stage.onpointercancel = () => finish(false);
    }
  }

  return { Preview, contained, popupPosition, visibleTicks, dimension, fmtDim, widthCandidate, affected, show, button };
})();

if (typeof module !== 'undefined') module.exports = DoorCanvas;
